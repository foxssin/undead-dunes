extends "res://scripts/ultimates/effects/ultimate_effect.gd"

# ---------------------------------------------------------------------------
# DRAGON BREATH (second Scattergunner Ultimate). An 8 s burning-shell window.
#
# IGNITION (once per REGULAR trigger, never per pellet)
#   A trigger fired inside the window (Player trigger_fired) opens a bounded
#   per-trigger ledger keyed by the Player's unique attack id (the Double
#   Blast follow-up shares the id, so it is the SAME trigger). Real direct
#   pellet hits (bullet.gd -> CombatController.note_direct_hit) ignite at
#   most ignites_per_trigger = 3 DIFFERENT surviving targets of that trigger.
#   Triggers fired before the window are never tracked. The ledger keeps the
#   latest max_trigger_ledger ids (older ones are forgotten).
#
# BURN (one record per enemy, never a stack)
#   3 s, a tick every 0.5 s of 0.15 D (D = the shotgun's TOTAL trigger budget
#   frozen at activation). A STRONGER application replaces the record (new
#   strength, full duration), an EQUAL one only renews the remaining duration
#   (tick phase kept), a weaker one is refused. Ticks are silent periodic
#   damage of kind ULTIMATE_BURN (never weapon bleed, no knockback, no
#   stagger, no proc); immune phases skip due damage but the burn still ages
#   (no delayed burst or unbounded recharge lock). Bosses and
#   elites burn normally. At most max_burns = 32 live burns: a new burn
#   beyond that is refused (counted), existing burns are never evicted.
#
# SPREAD (exactly one generation, deterministic)
#   Only a NEW primary burn queues ONE spread (snapshot of its position and
#   source id; bounded queue max_spread_queue, overflow counted). At most
#   max_spread_queries_per_step spreads resolve per physics step, each with
#   ONE cylinder query (radius 2.5 m, spread_query_results candidates) and a
#   world ray per tried candidate: the 2 NEAREST other targets (ties by
#   instance id, no randomness) receive an INHERITED burn of 0.075 D per
#   tick that never spreads again. No chain, no explosion.
#
# Burns outlive the 8 s window by at most burn_seconds (is_busy() stays true
# until they ended, so recharging starts after the last burn). Travel, the
# secured finale, a result and Restart/Title clear every burn without damage.
# ---------------------------------------------------------------------------

const APPLY_NEW := 1
const APPLY_RENEWED := 2
const APPLY_REPLACED := 3
const APPLY_REFUSED := 0
const BURN_KIND := &"dragon_burn"
const INHERITED_MESH := &"dragon_burn_inherited"
const BURN_SFX := &"ultimate_burn"

var primary_tick: float = 0.0
var inherited_tick: float = 0.0
var _triggers: Dictionary = {}
var _trigger_order: int = 0
var _burns: Dictionary = {}
var _spread_queue: Array[Dictionary] = []
# Diagnostics.
var triggers_tracked: int = 0
var untracked_hits: int = 0
var trigger_cap_hits: int = 0
var ignitions: int = 0
var renewals: int = 0
var replacements: int = 0
var refused_weaker: int = 0
var burns_overflowed: int = 0
var burn_ticks: int = 0
var burn_ticks_skipped: int = 0
var burn_damage: float = 0.0
var spreads_queued: int = 0
var spreads_resolved: int = 0
var spread_overflowed: int = 0
var spread_applied: int = 0
var max_burns_seen: int = 0
var max_spread_queries_step: int = 0


func _init() -> void:
	super(Catalog.DRAGON_BREATH)


func begin(ctx: UltimateContext) -> void:
	super.begin(ctx)
	primary_tick = float(tuning["burn_tick_d"]) * reference_damage
	inherited_tick = float(tuning["inherited_tick_d"]) * reference_damage
	_triggers.clear()
	ctx.play(Catalog.sfx(id))


func is_busy() -> bool:
	return active or not _burns.is_empty() or not _spread_queue.is_empty()


func on_trigger(_origin: Vector3, _aim: Vector3, payload: AttackPayload, _ctx: UltimateContext) -> void:
	if not active or payload == null or payload.attack_id <= 0 or payload.is_follow_up:
		return
	if _triggers.has(payload.attack_id):
		return
	while _triggers.size() >= int(tuning["max_trigger_ledger"]):
		_forget_oldest_trigger()
	_trigger_order += 1
	var targets: Array[int] = []
	_triggers[payload.attack_id] = {"count": 0, "targets": targets, "order": _trigger_order}
	triggers_tracked += 1


func on_direct_hit(enemy: Node3D, payload: AttackPayload, killed: bool, ctx: UltimateContext) -> void:
	if not active or killed or payload == null or enemy == null or not ctx.is_live():
		return
	var entry: Variant = _triggers.get(payload.attack_id, null)
	if not (entry is Dictionary):
		untracked_hits += 1
		return
	var ledger: Dictionary = entry
	var targets: Array[int] = ledger["targets"]
	var key := enemy.get_instance_id()
	if targets.has(key):
		return
	if int(ledger["count"]) >= int(tuning["ignites_per_trigger"]):
		trigger_cap_hits += 1
		return
	ledger["count"] = int(ledger["count"]) + 1
	targets.append(key)
	if apply_burn(enemy, primary_tick, false, ctx) == APPLY_NEW:
		_queue_spread(enemy)
		# One throttled crackle group (never per tick; GameAudio drops extra).
		ctx.play(BURN_SFX)


func apply_burn(enemy: Node3D, per_tick: float, inherited: bool, ctx: UltimateContext) -> int:
	# See BURN. Returns APPLY_*.
	if enemy == null or not is_instance_valid(enemy) or not (per_tick > 0.0):
		return APPLY_REFUSED
	if enemy.get("is_dead") == true or not enemy.has_method("can_take_damage") or not bool(enemy.call("can_take_damage")):
		return APPLY_REFUSED
	var key := enemy.get_instance_id()
	var full := maxi(1, roundi(float(tuning["burn_seconds"]) / float(tuning["burn_tick"])))
	if _burns.has(key):
		var burn: Dictionary = _burns[key]
		var current := float(burn["per_tick"])
		if per_tick > current + 0.000001:
			burn["per_tick"] = per_tick
			burn["ticks_left"] = full
			burn["timer"] = float(tuning["burn_tick"])
			burn["inherited"] = inherited
			_restyle(burn, ctx)
			replacements += 1
			return APPLY_REPLACED
		if absf(per_tick - current) <= 0.000001:
			burn["ticks_left"] = full
			renewals += 1
			return APPLY_RENEWED
		refused_weaker += 1
		return APPLY_REFUSED
	if _burns.size() >= int(tuning["max_burns"]):
		burns_overflowed += 1
		return APPLY_REFUSED
	_burns[key] = {"per_tick": per_tick, "ticks_left": full, "timer": float(tuning["burn_tick"]),
		"inherited": inherited, "node": null}
	_restyle(_burns[key], ctx)
	ignitions += 1
	max_burns_seen = maxi(max_burns_seen, _burns.size())
	return APPLY_NEW


func _queue_spread(source: Node3D) -> void:
	if _spread_queue.size() >= int(tuning["max_spread_queue"]):
		spread_overflowed += 1
		return
	_spread_queue.append({"position": source.global_position, "source": source.get_instance_id()})
	spreads_queued += 1


func advance(delta: float, ctx: UltimateContext) -> void:
	if active:
		remaining -= delta
		if remaining <= 0.000001:
			# The ignition window ends; burns and queued spreads finish below.
			finish(ctx)
	_resolve_spreads(ctx)
	if ctx.is_live():
		_tick_burns(delta, ctx)
	_update_visuals()


func _resolve_spreads(ctx: UltimateContext) -> void:
	var space := ctx.space()
	var done := 0
	while not _spread_queue.is_empty() and done < int(tuning["max_spread_queries_per_step"]):
		if not ctx.is_live():
			break
		var spread: Dictionary = _spread_queue.pop_front()
		done += 1
		spreads_resolved += 1
		if space == null:
			continue
		var center: Vector3 = spread["position"]
		var radius := float(tuning["spread_radius"])
		var candidates := ctx.queries.enemies_in_cylinder(space, center + Vector3.DOWN * 0.5, radius, 3.0,
			int(tuning["spread_query_results"]))
		queries_issued += 1
		var ordered: Array[Dictionary] = []
		for enemy in candidates:
			if enemy.get_instance_id() == int(spread["source"]) or not usable(enemy, center.y):
				continue
			var offset := Vector3(enemy.global_position.x - center.x, 0.0, enemy.global_position.z - center.z)
			var body := float(enemy.call("get_body_radius")) if enemy.has_method("get_body_radius") else 0.4
			if offset.length() > radius + body:
				continue
			ordered.append({"enemy": enemy, "distance": offset.length(), "key": enemy.get_instance_id()})
		ordered.sort_custom(_nearer)
		var applied := 0
		var eye := center + Vector3.UP * EYE_HEIGHT
		for entry in ordered:
			if applied >= int(tuning["spread_targets"]):
				break
			var target: Node3D = entry["enemy"]
			if not ctx.queries.line_clear(space, eye, target.global_position + Vector3.UP * EYE_HEIGHT):
				continue
			if apply_burn(target, inherited_tick, true, ctx) != APPLY_REFUSED:
				applied += 1
				spread_applied += 1
	max_spread_queries_step = maxi(max_spread_queries_step, done)


func _nearer(a: Dictionary, b: Dictionary) -> bool:
	var da := float(a["distance"])
	var db := float(b["distance"])
	if not is_equal_approx(da, db):
		return da < db
	return int(a["key"]) < int(b["key"])


func _tick_burns(delta: float, ctx: UltimateContext) -> void:
	var interval := float(tuning["burn_tick"])
	for key: int in _burns.keys():
		var burn: Dictionary = _burns[key]
		var enemy := live_enemy(key)
		if enemy == null:
			_drop(key)
			continue
		burn["timer"] = float(burn["timer"]) - delta
		var guard := 0
		while float(burn["timer"]) <= 0.000001 and int(burn["ticks_left"]) > 0 and guard < 4:
			guard += 1
			burn["timer"] = float(burn["timer"]) + interval
			burn["ticks_left"] = int(burn["ticks_left"]) - 1
			if not bool(enemy.call("can_take_damage")):
				burn_ticks_skipped += 1
				continue
			burn_ticks += 1
			burn_damage += float(burn["per_tick"])
			if ctx.strike(enemy, float(burn["per_tick"]), DamageSource.ULTIMATE_BURN):
				break
			if not ctx.is_live():
				return
		if int(burn["ticks_left"]) <= 0 or live_enemy(key) == null:
			_drop(key)
		if not ctx.is_live():
			return


func _drop(key: int) -> void:
	if not _burns.has(key):
		return
	Visuals.release((_burns[key] as Dictionary).get("node", null))
	_burns.erase(key)


func _restyle(burn: Dictionary, ctx: UltimateContext) -> void:
	# One flame marker per burn; inherited burns use the smaller, paler one.
	Visuals.release(burn.get("node", null))
	var mesh_kind := INHERITED_MESH if bool(burn["inherited"]) else Visuals.KIND_FLAME
	burn["node"] = Visuals.make(ctx.effects, BURN_KIND, mesh_kind, _next_order())


func _update_visuals() -> void:
	for key: int in _burns.keys():
		var node: Variant = (_burns[key] as Dictionary).get("node", null)
		var enemy := live_enemy(key)
		if enemy != null and Visuals.alive(node):
			var definition: Variant = enemy.get("definition")
			var height := (definition as EnemyDefinition).height + 0.25 if definition is EnemyDefinition else 2.0
			(node as Node3D).global_position = enemy.global_position + Vector3.UP * height


func burn_of(enemy: Object) -> Dictionary:
	# Tests: a copy of the burn record of one enemy ({} without a burn).
	if enemy == null or not is_instance_valid(enemy) or not _burns.has(enemy.get_instance_id()):
		return {}
	var copy: Dictionary = (_burns[enemy.get_instance_id()] as Dictionary).duplicate()
	copy.erase("node")
	return copy


func burn_count() -> int:
	return _burns.size()


func pending_spreads() -> int:
	return _spread_queue.size()


func cancel(ctx: UltimateContext) -> void:
	super.cancel(ctx)
	_clear_visuals()


func _clear_visuals() -> void:
	for key: int in _burns.keys():
		Visuals.release((_burns[key] as Dictionary).get("node", null))
	_burns.clear()
	_spread_queue.clear()
	_triggers.clear()


func _forget_oldest_trigger() -> void:
	var oldest := -1
	var oldest_order := 0
	for key: int in _triggers.keys():
		var order := int((_triggers[key] as Dictionary)["order"])
		if oldest < 0 or order < oldest_order:
			oldest = key
			oldest_order = order
	if oldest >= 0:
		_triggers.erase(oldest)
	else:
		_triggers.clear()


func owned_visuals() -> Array[MeshInstance3D]:
	var nodes: Array = []
	for key: int in _burns.keys():
		nodes.append((_burns[key] as Dictionary).get("node", null))
	return collect_visuals(nodes)


func snapshot() -> Dictionary:
	var data := super.snapshot()
	data.merge({"burns": _burns.size(), "spread_queue": _spread_queue.size(), "triggers_tracked": triggers_tracked,
		"untracked_hits": untracked_hits, "trigger_cap_hits": trigger_cap_hits, "ignitions": ignitions,
		"renewals": renewals, "replacements": replacements, "refused_weaker": refused_weaker,
		"burns_overflowed": burns_overflowed, "burn_ticks": burn_ticks, "burn_damage": burn_damage,
		"spreads_queued": spreads_queued, "spreads_resolved": spreads_resolved, "spread_overflowed": spread_overflowed,
		"spread_applied": spread_applied, "max_burns_seen": max_burns_seen,
		"max_spread_queries_step": max_spread_queries_step, "primary_tick": primary_tick,
		"inherited_tick": inherited_tick})
	return data
