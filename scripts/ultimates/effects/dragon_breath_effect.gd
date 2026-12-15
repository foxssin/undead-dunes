extends "res://scripts/ultimates/effects/ultimate_effect.gd"

# ---------------------------------------------------------------------------
# DRAGON BREATH (second Scattergunner Ultimate). An 8 s burning-shell window
# (user-authorised design: an immediate spread, a once-only DEATH BURST,
# readable flames, a distinct per-trigger firing report).
#
# SHOT STYLE (Player.set_ultimate_shot_style, see player.gd ULTIMATE HOOKS)
#   For the window every accepted trigger's ONE report is SHOT_SFX (a heavy
#   blast + incendiary whoosh/roar + crackle) REPLACING the normal shotgun
#   report (never layered, never per pellet or per burned target), and every
#   pellet of the trigger wears a flame shell and fire trail (bullet.gd,
#   AttackPayload.incendiary). Both are restored at the window's end (finish)
#   and on every cancellation, so the very next trigger is normal again.
#
# IGNITION (once per REGULAR trigger, never per pellet)
#   A trigger fired inside the window (Player trigger_fired) opens a bounded
#   per-trigger ledger keyed by the Player's unique attack id (the Double
#   Blast follow-up shares the id, so it is the SAME trigger). Real direct
#   pellet hits (bullet.gd -> CombatController.note_direct_hit) ignite at
#   most ignites_per_trigger = 3 DIFFERENT targets of that trigger.
#   LETHAL FIRST HIT: a pellet that kills its target outright still uses one
#   of the three slots when the Arena ACCEPTED that death (the death
#   snapshot below); the target becomes a primary that never burned and
#   bursts at once (death burst only: it has no burn to spread immediately).
#   Triggers fired before the window are never tracked; the ledger keeps the
#   latest max_trigger_ledger ids.
#
# BURN (one record per enemy, never a stack)
#   3 s, a tick every 0.5 s of 0.15 D (primary) or 0.075 D (inherited; D =
#   the shotgun's TOTAL trigger budget frozen at activation). A STRONGER
#   application replaces the record (new strength, full duration), an EQUAL
#   one only renews the remaining duration (tick phase kept), a weaker one is
#   refused. Ticks are silent periodic damage of kind ULTIMATE_BURN (never
#   weapon bleed, no knockback, no stagger, no proc); immune phases skip due
#   damage but the burn still ages. At most max_burns = 32 live burns: a new
#   burn beyond that is refused (counted), existing burns are never evicted.
#
# SPREADS (exactly one generation, deterministic, two SEPARATE ledgers)
#   IMMEDIATE  a NEW primary ignition (or a primary replacing an inherited
#              burn) queues ONE immediate spread per enemy (ledger
#              _immediate_done): the 2 NEAREST other targets within 2.5 m
#              (ties by instance id) receive an inherited burn.
#   DEATH      a PRIMARY burning enemy (or a lethal first-hit primary) whose
#              death the Arena's ONE kill pipeline ACCEPTED queues ONE death
#              burst per enemy (ledger _death_done; a duplicate notification
#              is refused and counted). The position is SNAPSHOTTED from the
#              still-valid corpse inside the pipeline (before removal). Up to
#              3 targets within 3.0 m receive an inherited burn, FRESH
#              (unburned) targets first, then the nearest already-burning
#              ones (a primary-burning neighbour refuses the weaker burn and
#              does not use a slot). Burn kills, kills by ANY other damage
#              source (weapon, other skill, Ultimate) and same-frame lethal
#              hits all arrive through the same accepted-kill hook
#              (UltimateController.on_kill_accepted); a rejected/removed
#              death (travel clean-up, distance cleanup, result) never bursts.
#   Inherited burns from EITHER route never spread again (neither
#   immediately nor on death): no chain, no recursion, no ordinary proc.
#   Resolution: one bounded FIFO queue (max_spread_queue entries, overflow
#   counted), at most max_spread_queries_per_step entries per physics step,
#   each ONE cylinder query (spread_query_results / death_query_results
#   candidates) plus a world ray per tried candidate (no spread through
#   walls). The ledgers are bounded (max_spread_ledger ids; refusals
#   counted) and cleared with the effect.
#
# WINDOW EXPIRY
#   Ignitions stop at the window's end. Existing burns finish (at most
#   burn_seconds), queued spreads resolve, and a primary that dies while its
#   burn still runs still bursts once; secondary burns then finish too.
#   is_busy() stays true until all of it ended (no recharge meanwhile).
#   Travel, the secured finale, a result and Restart/Title clear every burn,
#   queue, ledger and visual without damage.
#
# VISUALS (Ultimate pixel effects; UltimatePixelFx, bounded, presentation only)
#   SHOT    per tracked trigger ONE broad white-hot muzzle wedge that turns
#           into a gold spark fan, darker embers left in the cone and two brief
#           smoke puffs (never a continuous flamethrower, no cone damage)
#   BURN    one compact pixel flame per live burn on its enemy (PRIMARY 8 x 12
#           texels, INHERITED 6 x 9 and paler), stepped on the effect's clock.
#           Its foot is on the body's axis; the quad is drawn on the camera
#           side of the body's REAL capsule (radius / height of its definition)
#           so the body cannot swallow it; depth tested like everything else
#   BURST   a small burst flipbook at the death point (drawn in front of the
#           still-flashing corpse, from its snapshotted capsule), embers ON the real death
#           radius and detached ember links to every neighbour it ignited (at
#           most max_bursts live bursts; extra ones are counted and skipped,
#           the damage is never skipped)
#   PELLETS (user playtest: the fireballs must read clearly as Dragon shots)
#   SHOT    the flash above is joined by a fan of gold spark streaks that
#           steps outward (UltimatePixelFx.spawn_dragon_shot)
#   PELLETS every REAL incendiary pellet of the window (on_shot_spawned, the
#           CombatController sink) is handed to UltimatePixelFx.
#           track_dragon_shot: a slim white-hot / gold / orange projectile
#           with trailing embers, drawn at the bullet's LIVE position and never
#           behind its real spawn point. The bullet hides its old round sphere,
#           flame shell and particle trail (bullet.gd hand_over_presentation),
#           so nothing is drawn twice. Motion, count, damage, ignition and
#           spread are untouched; death bursts are unchanged.
#   BODY FIRE (user request "the complete enemy models enflamed"; supersedes
#           the compact chest flame as the whole burn look) every live burn
#           keeps its core FLAME and adds PixelFx.BLAZE_TONGUES stepped BLAZE
#           tongues laid out in the body's SCREEN silhouette (its REAL capsule
#           seen by the live camera; PixelFx BODY FIRE LAYOUT): two foot tongues
#           on the silhouette's lowest point, two stacked tongues straddling
#           each edge from the flank to just above the head, a compact crown
#           of two tongues with the core FLAME on the axis sunk into the head;
#           the torso window between them stays free, so the model stays
#           recognizable. Sizes follow the silhouette (walker S, tank M, boss
#           L). PRIMARY orange with deep-red tips, INHERITED paler gold. Each
#           quad is depth tested on the camera side of the capsule at its own
#           lift, so walls still occlude. Hard cap: PixelFx.BODY_QUADS (9) per
#           body, 32 burns x 9 = MAX_LIVE. Nothing here touches a burn, tick,
#           spread or the death burst.
# ---------------------------------------------------------------------------

const APPLY_NEW := 1
const APPLY_RENEWED := 2
const APPLY_REPLACED := 3
const APPLY_REFUSED := 0
const SPREAD_IMMEDIATE := 0
const SPREAD_DEATH := 1
const BURN_KIND := &"dragon_burn"
const BURN_SFX := &"ultimate_burn"
const BURST_SFX := &"ultimate_burn_burst"
const SHOT_SFX := &"ultimate_dragon_shot"
const FLAME_FPS := 10.0

var primary_tick: float = 0.0
var inherited_tick: float = 0.0
var _triggers: Dictionary = {}
var _trigger_order: int = 0
var _burns: Dictionary = {}
var _spread_queue: Array[Dictionary] = []
var _immediate_done: Dictionary = {}
var _death_done: Dictionary = {}
var _death_snapshots: Dictionary = {}
var _clock: float = 0.0
var shot_flashes: int = 0
# Diagnostics.
var pellets_presented: int = 0
var triggers_tracked: int = 0
var untracked_hits: int = 0
var trigger_cap_hits: int = 0
var ignitions: int = 0
var primary_ignitions: int = 0
var lethal_ignitions: int = 0
var lethal_unaccepted: int = 0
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
var immediate_duplicates: int = 0
var deaths_seen: int = 0
var deaths_queued: int = 0
var death_duplicates: int = 0
var deaths_resolved: int = 0
var death_spread_applied: int = 0
var death_spread_fresh: int = 0
var death_overflowed: int = 0
var secondary_deaths: int = 0
var ledger_refusals: int = 0
var invalid_kills: int = 0
var bursts_shown: int = 0
var burst_visuals_skipped: int = 0
var max_burns_seen: int = 0
var max_spread_queries_step: int = 0
var max_queue_seen: int = 0


func _init() -> void:
	super(Catalog.DRAGON_BREATH)


func begin(ctx: UltimateContext) -> void:
	super.begin(ctx)
	primary_tick = float(tuning["burn_tick_d"]) * reference_damage
	inherited_tick = float(tuning["inherited_tick_d"]) * reference_damage
	_triggers.clear()
	_immediate_done.clear()
	_death_done.clear()
	_death_snapshots.clear()
	_set_shot_style(ctx, true)
	ctx.play(Catalog.sfx(id))


func is_busy() -> bool:
	return active or not _burns.is_empty() or not _spread_queue.is_empty()


func _set_shot_style(ctx: UltimateContext, on: bool) -> void:
	if ctx == null or ctx.player == null or not is_instance_valid(ctx.player):
		return
	if ctx.player.has_method("set_ultimate_shot_style"):
		ctx.player.call("set_ultimate_shot_style", SHOT_SFX if on else &"", on)


# ------------------------------------------------------------- ignition --

func on_trigger(origin: Vector3, aim: Vector3, payload: AttackPayload, _ctx: UltimateContext) -> void:
	if not active or payload == null or payload.attack_id <= 0 or payload.is_follow_up:
		return
	if _triggers.has(payload.attack_id):
		return
	# ONE ignition flash per tracked trigger (see VISUALS SHOT).
	var fx := pixel()
	if fx != null:
		shot_flashes += 1
		fx.spawn_dragon_shot(origin, aim)
	while _triggers.size() >= int(tuning["max_trigger_ledger"]):
		_forget_oldest_trigger()
	_trigger_order += 1
	var targets: Array[int] = []
	_triggers[payload.attack_id] = {"count": 0, "targets": targets, "order": _trigger_order}
	triggers_tracked += 1


func on_shot_spawned(bullet: Node3D, origin: Vector3, _direction: Vector3, payload: AttackPayload,
		_ctx: UltimateContext) -> void:
	# PRESENTATION ONLY (see VISUALS, PELLETS): an accepted incendiary
	# pellet is drawn by the Ultimate renderer from its live bullet.
	if not active or payload == null or not payload.incendiary or bullet == null or not is_instance_valid(bullet):
		return
	var fx := pixel()
	if fx != null and fx.track_dragon_shot(bullet, origin):
		pellets_presented += 1


func on_direct_hit(enemy: Node3D, payload: AttackPayload, killed: bool, ctx: UltimateContext) -> void:
	if not active or payload == null or enemy == null or not is_instance_valid(enemy) or not ctx.is_live():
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
	if killed:
		# LETHAL FIRST HIT: only an ACCEPTED death (snapshotted by the kill
		# hook moments ago, in this same hit) is a primary; it bursts at once.
		var death_at: Variant = _death_snapshots.get(key, null)
		if not (death_at is Vector3):
			lethal_unaccepted += 1
			return
		ledger["count"] = int(ledger["count"]) + 1
		targets.append(key)
		lethal_ignitions += 1
		# An already-burning primary was handled synchronously by the accepted
		# kill hook. Only a previously unburned lethal target needs this path.
		if not _death_done.has(key):
			_queue_death(key, death_at as Vector3, _body_size(enemy))
		return
	ledger["count"] = int(ledger["count"]) + 1
	targets.append(key)
	var before: Variant = _burns.get(key, null)
	var was_inherited: bool = before is Dictionary and bool((before as Dictionary)["inherited"])
	var result := apply_burn(enemy, primary_tick, false, ctx)
	if result == APPLY_NEW or (result == APPLY_REPLACED and was_inherited):
		primary_ignitions += 1
		_queue_immediate(enemy)
		# One throttled crackle group (never per tick; GameAudio drops extra).
		ctx.play(BURN_SFX)


func apply_burn(enemy: Node3D, per_tick: float, inherited: bool, _ctx: UltimateContext) -> int:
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
		"inherited": inherited}
	ignitions += 1
	max_burns_seen = maxi(max_burns_seen, _burns.size())
	return APPLY_NEW


# -------------------------------------------------------- death ownership --

func on_kill_accepted(enemy: Node3D, _ctx: UltimateContext) -> void:
	# The Arena's ONE accepted-kill hook (after its dedupe, any killing kind).
	if enemy == null or not is_instance_valid(enemy) or not enemy.is_inside_tree():
		invalid_kills += 1
		return
	deaths_seen += 1
	var key := enemy.get_instance_id()
	var at := enemy.global_position
	_remember_death(key, at)
	var burn: Variant = _burns.get(key, null)
	if not (burn is Dictionary):
		return
	if bool((burn as Dictionary)["inherited"]):
		# A secondary burn never spreads again (no recursion).
		secondary_deaths += 1
		return
	_queue_death(key, at, _body_size(enemy))


func _remember_death(key: int, at: Vector3) -> void:
	# Bounded snapshot of THIS step's accepted deaths (lethal first hits read
	# it synchronously after their own kill); cleared every effect step.
	if not _death_snapshots.has(key) and _death_snapshots.size() >= int(tuning["max_death_snapshots"]):
		_death_snapshots.erase(_death_snapshots.keys()[0])
	_death_snapshots[key] = at


func _queue_immediate(source: Node3D) -> void:
	var key := source.get_instance_id()
	if _immediate_done.has(key):
		immediate_duplicates += 1
		return
	if _immediate_done.size() >= int(tuning["max_spread_ledger"]):
		ledger_refusals += 1
		return
	_immediate_done[key] = true
	if _spread_queue.size() >= int(tuning["max_spread_queue"]):
		spread_overflowed += 1
		return
	_spread_queue.append({"kind": SPREAD_IMMEDIATE, "position": source.global_position, "source": key})
	spreads_queued += 1
	max_queue_seen = maxi(max_queue_seen, _spread_queue.size())


func _queue_death(key: int, at: Vector3, body: Vector2 = Vector2.ZERO) -> void:
	# body = the corpse's capsule (radius, height), snapshotted with the death
	# point. PRESENTATION ONLY: it places the burst flipbook in front of the
	# corpse (_show_burst); no query, radius, target or damage ever reads it.
	if _death_done.has(key):
		death_duplicates += 1
		return
	if _death_done.size() >= int(tuning["max_spread_ledger"]):
		ledger_refusals += 1
		return
	_death_done[key] = true
	if _spread_queue.size() >= int(tuning["max_spread_queue"]):
		spread_overflowed += 1
		death_overflowed += 1
		return
	_spread_queue.append({"kind": SPREAD_DEATH, "position": at, "source": key, "body": body})
	deaths_queued += 1
	max_queue_seen = maxi(max_queue_seen, _spread_queue.size())


# ------------------------------------------------------------------ step --

func advance(delta: float, ctx: UltimateContext) -> void:
	_death_snapshots.clear()
	_clock += delta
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
		var death := int(spread["kind"]) == SPREAD_DEATH
		if death:
			deaths_resolved += 1
		else:
			spreads_resolved += 1
		if space == null:
			continue
		var center: Vector3 = spread["position"]
		var radius := float(tuning["death_spread_radius"]) if death else float(tuning["spread_radius"])
		var limit := int(tuning["death_spread_targets"]) if death else int(tuning["spread_targets"])
		var results := int(tuning["death_query_results"]) if death else int(tuning["spread_query_results"])
		var candidates := ctx.queries.enemies_in_cylinder(space, center + Vector3.DOWN * 0.5, radius, 3.0, results)
		queries_issued += 1
		var ordered: Array[Dictionary] = []
		for enemy in candidates:
			if enemy.get_instance_id() == int(spread["source"]) or not usable(enemy, center.y):
				continue
			var offset := Vector3(enemy.global_position.x - center.x, 0.0, enemy.global_position.z - center.z)
			var body := float(enemy.call("get_body_radius")) if enemy.has_method("get_body_radius") else 0.4
			if offset.length() > radius + body:
				continue
			# DEATH bursts prefer FRESH targets; immediate spreads keep the
			# accepted nearest-first rule (burned = 0 for all of them).
			var burned := 1 if death and _burns.has(enemy.get_instance_id()) else 0
			ordered.append({"enemy": enemy, "distance": offset.length(), "key": enemy.get_instance_id(), "burned": burned})
		ordered.sort_custom(_spread_order)
		var applied := 0
		var eye := center + Vector3.UP * EYE_HEIGHT
		var reached: Array[Vector3] = []
		for entry in ordered:
			if applied >= limit:
				break
			var target: Node3D = entry["enemy"]
			if not ctx.queries.line_clear(space, eye, target.global_position + Vector3.UP * EYE_HEIGHT):
				continue
			if apply_burn(target, inherited_tick, true, ctx) != APPLY_REFUSED:
				applied += 1
				reached.append(target.global_position)
				if death:
					death_spread_applied += 1
					if int(entry["burned"]) == 0:
						death_spread_fresh += 1
				else:
					spread_applied += 1
		if death:
			var corpse: Variant = spread.get("body", Vector2.ZERO)
			_show_burst(center, radius, reached, ctx, corpse as Vector2 if corpse is Vector2 else Vector2.ZERO)
			ctx.play(BURST_SFX)
	max_spread_queries_step = maxi(max_spread_queries_step, done)


func _spread_order(a: Dictionary, b: Dictionary) -> bool:
	if int(a["burned"]) != int(b["burned"]):
		return int(a["burned"]) < int(b["burned"])
	var da := float(a["distance"])
	var db := float(b["distance"])
	if not is_equal_approx(da, db):
		return da < db
	return int(a["key"]) < int(b["key"])


func _tick_burns(delta: float, ctx: UltimateContext) -> void:
	var interval := float(tuning["burn_tick"])
	for key: int in _burns.keys():
		if not _burns.has(key):
			continue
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
			# A killing tick reaches on_kill_accepted (death burst) inside
			# this very call, while the burn record still says "primary".
			if ctx.strike(enemy, float(burn["per_tick"]), DamageSource.ULTIMATE_BURN):
				break
			if not ctx.is_live():
				return
		if int(burn["ticks_left"]) <= 0 or live_enemy(key) == null:
			_drop(key)
		if not ctx.is_live():
			return


func _drop(key: int) -> void:
	_burns.erase(key)


# --------------------------------------------------------------- visuals --

func _update_visuals() -> void:
	# One compact pixel flame per live burn on its enemy (see VISUALS BURN):
	# the live layer is rebuilt from the real burn records every step.
	var fx := pixel()
	if fx == null:
		return
	fx.begin_live()
	# The live camera's foreshortening (PixelFx BODY FIRE LAYOUT): the fire is
	# laid out in each body's SCREEN silhouette.
	var upright := fx.view_upright()
	for key: int in _burns.keys():
		var enemy := live_enemy(key)
		if enemy == null:
			continue
		var inherited := bool((_burns[key] as Dictionary)["inherited"])
		var frame := posmod(floori(_clock * FLAME_FPS) + key, PixelArt.frame_count(PixelArt.Kind.FLAME))
		var body := _body_size(enemy)
		# The core flame crowns the head ON the body's axis (between the crown
		# tongues, above the free torso window). Its quad is drawn on the camera
		# side of THIS body's real capsule at its own lift (PixelFx.body_front)
		# plus CORE_AHEAD, so it is never inside the body and always in front of
		# the crown tongues; it stays depth tested.
		var core_lift := PixelFx.blaze_core_lift(body.x, body.y, upright)
		var front := PixelFx.body_front(body.x, body.y, core_lift)
		fx.live_upright(PixelArt.Kind.FLAME, PixelArt.FLAME_INHERITED if inherited else PixelArt.FLAME_PRIMARY, frame,
			enemy.global_position + Vector3.UP * core_lift, maxf(PixelFx.FLAME_NUDGE, front.x) + PixelFx.CORE_AHEAD, front.y)
		# ENGULFING FIRE (see VISUALS BODY FIRE): BLAZE_TONGUES tongues around
		# the same real capsule, each on the plane touching its camera side at
		# the tongue's own lift and shifted sideways on screen.
		var step := floori(_clock * FLAME_FPS)
		for index in range(PixelFx.BLAZE_TONGUES):
			var tongue := PixelFx.blaze_tongue(body.x, body.y, index, upright)
			var place := PixelFx.body_front(body.x, body.y, tongue.y)
			fx.live_upright(PixelArt.Kind.BLAZE, PixelArt.blaze_variant(int(tongue.z), inherited),
				posmod(step + key + index * 3, PixelArt.frame_count(PixelArt.Kind.BLAZE)),
				enemy.global_position + Vector3.UP * tongue.y, maxf(PixelFx.FLAME_NUDGE, place.x), place.y, tongue.x)


static func _body_size(enemy: Node3D) -> Vector2:
	# (radius, height) of an enemy's REAL upright capsule (presentation only;
	# enemy.gd sizes its mesh from the same definition, feet on the origin).
	if enemy == null or not is_instance_valid(enemy):
		return Vector2.ZERO
	var radius := body_radius(enemy)
	var height := maxf(radius * 2.0, 1.8)
	var definition: Variant = enemy.get("definition")
	if definition is EnemyDefinition:
		height = (definition as EnemyDefinition).height
	if not is_finite(radius) or not is_finite(height) or radius <= 0.0:
		return Vector2.ZERO
	return Vector2(radius, maxf(height, radius * 2.0))


func _show_burst(center: Vector3, radius: float, reached: Array[Vector3], _ctx: UltimateContext,
		body: Vector2 = Vector2.ZERO) -> void:
	var fx := pixel()
	if fx == null:
		return
	if fx.transient_count(PixelArt.Kind.BURST) >= int(tuning["max_bursts"]):
		burst_visuals_skipped += 1
		return
	bursts_shown += 1
	fx.spawn_dragon_burst(center, radius, reached, body.x, body.y)


# --------------------------------------------------------------- queries --

func burn_of(enemy: Object) -> Dictionary:
	# Tests: a copy of the burn record of one enemy ({} without a burn).
	if enemy == null or not is_instance_valid(enemy) or not _burns.has(enemy.get_instance_id()):
		return {}
	return (_burns[enemy.get_instance_id()] as Dictionary).duplicate()


func burn_count() -> int:
	return _burns.size()


func primary_burn_count() -> int:
	var count := 0
	for key: int in _burns.keys():
		if not bool((_burns[key] as Dictionary)["inherited"]):
			count += 1
	return count


func pending_spreads() -> int:
	return _spread_queue.size()


func pending_deaths() -> int:
	var count := 0
	for spread in _spread_queue:
		if int(spread["kind"]) == SPREAD_DEATH:
			count += 1
	return count


func has_death_burst(instance_id: int) -> bool:
	return _death_done.has(instance_id)


func has_immediate_spread(instance_id: int) -> bool:
	return _immediate_done.has(instance_id)


func burst_visual_count() -> int:
	# Live death-burst flipbooks (UltimatePixelFx BURST transients).
	var fx := pixel()
	return fx.transient_count(PixelArt.Kind.BURST) if fx != null else 0


func _view_upright() -> float:
	var fx := pixel()
	return fx.view_upright() if fx != null else 1.0


func flame_records() -> Array[Dictionary]:
	# Tests and the visual fixture: one record per live burn that is drawn
	# ({id, inherited, point}; point = the core flame's foot on its enemy's axis).
	var result: Array[Dictionary] = []
	var upright := _view_upright()
	for key: int in _burns.keys():
		var enemy := live_enemy(key)
		if enemy != null:
			var body := _body_size(enemy)
			result.append({"id": key, "inherited": bool((_burns[key] as Dictionary)["inherited"]),
				"point": enemy.global_position + Vector3.UP * PixelFx.blaze_core_lift(body.x, body.y, upright)})
	return result


func blaze_records() -> Array[Dictionary]:
	# Tests and the visual fixture: the ENGULFING fire of every drawn burn
	# ({id, inherited, feet, radius, height, upright, core_lift, ticks_left,
	# tongues: [{side, lift, size, foot_v, top_v}]}; lift = world lift of the
	# tongue's foot, foot_v / top_v = its foot / top in SCREEN metres along the
	# camera's up axis relative to the feet; upright = the live camera's
	# view_upright()). Same layout and same order as _update_visuals;
	# allocation here is test-only.
	var result: Array[Dictionary] = []
	var upright := _view_upright()
	for key: int in _burns.keys():
		var enemy := live_enemy(key)
		if enemy == null:
			continue
		var body := _body_size(enemy)
		var tongues: Array[Dictionary] = []
		for index in range(PixelFx.BLAZE_TONGUES):
			var tongue := PixelFx.blaze_tongue(body.x, body.y, index, upright)
			var slot := PixelFx.blaze_slot(body.x, body.y, index, upright)
			tongues.append({"side": tongue.x, "lift": tongue.y, "size": int(tongue.z), "foot_v": slot.y,
				"top_v": slot.y + PixelArt.blaze_height(int(tongue.z))})
		var burn: Dictionary = _burns[key]
		result.append({"id": key, "inherited": bool(burn["inherited"]), "feet": enemy.global_position, "radius": body.x,
			"height": body.y, "upright": upright, "core_lift": PixelFx.blaze_core_lift(body.x, body.y, upright),
			"ticks_left": int(burn["ticks_left"]), "tongues": tongues})
	return result


# -------------------------------------------------------------- lifecycle --

func finish(ctx: UltimateContext) -> void:
	# The WINDOW ends: the normal report and plain pellets return at once;
	# burns and queued spreads keep running (is_busy) until they ended.
	super.finish(ctx)
	_set_shot_style(ctx, false)


func cancel(ctx: UltimateContext) -> void:
	super.cancel(ctx)
	_set_shot_style(ctx, false)
	_clear_visuals()


func _clear_visuals() -> void:
	super._clear_visuals()
	_burns.clear()
	_spread_queue.clear()
	_triggers.clear()
	_immediate_done.clear()
	_death_done.clear()
	_death_snapshots.clear()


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


func snapshot() -> Dictionary:
	var data := super.snapshot()
	data.merge({"burns": _burns.size(), "spread_queue": _spread_queue.size(), "triggers_tracked": triggers_tracked,
		"untracked_hits": untracked_hits, "trigger_cap_hits": trigger_cap_hits, "ignitions": ignitions,
		"primary_ignitions": primary_ignitions, "lethal_ignitions": lethal_ignitions,
		"lethal_unaccepted": lethal_unaccepted, "renewals": renewals, "replacements": replacements,
		"refused_weaker": refused_weaker, "burns_overflowed": burns_overflowed, "burn_ticks": burn_ticks,
		"burn_ticks_skipped": burn_ticks_skipped, "burn_damage": burn_damage, "spreads_queued": spreads_queued,
		"spreads_resolved": spreads_resolved, "spread_overflowed": spread_overflowed, "spread_applied": spread_applied,
		"immediate_duplicates": immediate_duplicates, "deaths_seen": deaths_seen, "deaths_queued": deaths_queued,
		"death_duplicates": death_duplicates, "deaths_resolved": deaths_resolved,
		"death_spread_applied": death_spread_applied, "death_spread_fresh": death_spread_fresh,
		"death_overflowed": death_overflowed, "secondary_deaths": secondary_deaths, "ledger_refusals": ledger_refusals,
		"invalid_kills": invalid_kills, "bursts_shown": bursts_shown, "burst_visuals_skipped": burst_visuals_skipped,
		"max_burns_seen": max_burns_seen, "max_spread_queries_step": max_spread_queries_step,
		"max_queue_seen": max_queue_seen, "primary_tick": primary_tick, "inherited_tick": inherited_tick,
		"pellets_presented": pellets_presented})
	return data
