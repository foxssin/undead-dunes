extends RefCounted

# ---------------------------------------------------------------------------
# PhantomExecutionerEffect: the gameplay of ONE equipped Phantom Executioner
# passive in ONE run (docs/ARCHITECTURE.md "Passives"; numbers in
# PhantomExecutionerRules). Owned by the run's PassiveController, which calls
# advance() only in PLAYING physics steps (pause, every choice, travel,
# SECURED and RESULT freeze it; each step moves at most Rules.MAX_STEP, so
# there is no catch-up). There is NO idle follower: the phantom exists only
# for the moment of a strike.
#
# ONE STEP
#   1. a pending FOLLOW-UP (rank II) counts down; when due it re-validates
#      THE SAME live instance (instance id resolved again, alive, damageable,
#      visible, in range, on the player's level, ONE clear WORLD ray) and
#      strikes it, else it is DROPPED silently (the phantom vanishes without a
#      swing). Never retargeted, never stored past its own strike.
#   2. the strike countdown (ACTIVE seconds) runs; when due a strike happens
#      THIS step: ONE bounded cylinder query around the player, the valid
#      weakened candidates sorted by Rules.better_target, at most
#      Rules.LOS_RAY_BUDGET line rays in that order. The first clear one is
#      THE target: the view shows the phantom behind it (view.appear) and
#      swings (view.swing) in the same step the hit resolves through
#      Enemy.take_attributed_hit(damage, DamageSource.PASSIVE). No target:
#      the strike is consumed (nothing drawn, struck or heard).
#   3. ONE slash sound (Rules.SLASH_SFX) per resolved hit, in the same step.
# A hit that ended the run (RESULT closes this effect synchronously) stops
# everything: no follow-up is scheduled, nothing is drawn or heard after.
# Nothing keeps a node reference across steps (the follow-up stores an
# instance id only and resolves it again).
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/phantom_executioner_rules.gd")
const Formation := preload("res://scripts/passives/passive_formation.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const EffectQueries := preload("res://scripts/combat/effect_queries.gd")

var flow: RunFlow
var player: Node3D
var queries := EffectQueries.new()
var sfx: Callable = Callable()
var view: Node3D = null
var closed := false
var clock: float = 0.0
var rank: int = 0
# Active seconds until the next strike is due (the first one INTERVAL after
# the first PLAYING step).
var cooldown: float = Rules.INTERVAL
# The pending follow-up slot(s) (packed; double precision so 5 x 0.05 lands
# exactly on 0.25 within Rules.DUE_EPSILON). left < 0 = empty.
var _pending_left := PackedFloat64Array()
var _pending_key := PackedInt64Array()
var _pending_serial := PackedInt32Array()
var _basis: Basis = Formation.default_view_basis()
var _hit_log: Array[Dictionary] = []
var _next_serial: int = 0
# Diagnostics.
var steps: int = 0
var strikes_due: int = 0
var strikes: int = 0
var dry_strikes: int = 0
var hits_attempted: int = 0
var hits_confirmed: int = 0
var hits_refused: int = 0
var follow_ups_scheduled: int = 0
var follow_ups: int = 0
var follow_ups_dropped: int = 0
var executions: int = 0
var boss_bonus_hits: int = 0
var kills: int = 0
var damage_dealt: float = 0.0
var healthy_skipped: int = 0
var invisible_skipped: int = 0
var unusable_skipped: int = 0
var out_of_range_skipped: int = 0
var los_blocked: int = 0
var los_budget_exhausted: int = 0
var stopped_by_result: int = 0
var max_strike_shapes: int = 0
var max_strike_rays: int = 0
var max_follow_up_rays: int = 0
var max_follow_up_shapes: int = 0
var sfx_requests: int = 0
var transient_resets: int = 0
var closes: int = 0


func _init() -> void:
	_pending_left.resize(Rules.PENDING_SLOTS)
	_pending_left.fill(-1.0)
	_pending_key.resize(Rules.PENDING_SLOTS)
	_pending_serial.resize(Rules.PENDING_SLOTS)


func setup(run_flow: RunFlow, actor: Node3D, sfx_sink: Callable, presentation: Node3D) -> void:
	flow = run_flow
	player = actor
	sfx = sfx_sink
	view = presentation


func is_live() -> bool:
	return not closed and flow != null and flow.is_playing() and not flow.secured


func pending_count() -> int:
	var count := 0
	for slot in range(Rules.PENDING_SLOTS):
		if _pending_left[slot] >= 0.0:
			count += 1
	return count


func pending_records() -> Array[Dictionary]:
	# Plain copies of the pending follow-ups (tests, inspector).
	var result: Array[Dictionary] = []
	for slot in range(Rules.PENDING_SLOTS):
		if _pending_left[slot] >= 0.0:
			result.append({"slot": slot, "left": _pending_left[slot], "key": _pending_key[slot],
				"serial": _pending_serial[slot]})
	return result


func hit_log() -> Array[Dictionary]:
	return _hit_log.duplicate(true)


func view_basis() -> Basis:
	return _basis


func advance(delta: float, run_rank: int, space: PhysicsDirectSpaceState3D) -> void:
	if closed:
		return
	var step := clampf(delta, 0.0, Rules.MAX_STEP)
	if step <= 0.0 or player == null or not is_instance_valid(player) or not player.is_inside_tree():
		return
	steps += 1
	clock += step
	rank = Rules.clamp_rank(run_rank)
	_basis = Formation.view_basis(player)
	# 1. Pending follow-ups.
	for slot in range(Rules.PENDING_SLOTS):
		if closed or _pending_left[slot] < 0.0:
			continue
		_pending_left[slot] -= step
		if _pending_left[slot] > Rules.DUE_EPSILON:
			continue
		_pending_left[slot] = -1.0
		_follow_up(space, slot)
	# 2. The strike countdown (exact cadence: a step that overshoots carries
	# the remainder into the next interval, never a second strike).
	if not closed:
		cooldown -= step
		if cooldown <= Rules.DUE_EPSILON:
			var carry := maxf(cooldown, -step)
			cooldown = Rules.INTERVAL + carry
			strikes_due += 1
			if space != null and is_live():
				_strike(space)
			else:
				dry_strikes += 1
	_present(step)


func _present(step: float) -> void:
	# A hit of this very step may have ended the run (close() hid the view).
	if closed or view == null or not is_instance_valid(view):
		return
	view.call("set_view_basis", _basis)
	view.call("advance", step)


# ---------------------------------------------------------------- strikes --

func _strike(space: PhysicsDirectSpaceState3D) -> void:
	var shapes_before := queries.shape_queries
	var rays_before := queries.ray_queries
	var center := player.global_position
	var eye := center + Vector3.UP * Rules.EYE_HEIGHT
	var candidates := _candidates(space, center)
	var pick: Dictionary = {}
	var rays_left := Rules.LOS_RAY_BUDGET
	for candidate in candidates:
		if rays_left <= 0:
			los_budget_exhausted += 1
			break
		rays_left -= 1
		if queries.line_clear(space, eye, candidate["aim"]):
			pick = candidate
			break
		los_blocked += 1
	max_strike_shapes = maxi(max_strike_shapes, queries.shape_queries - shapes_before)
	max_strike_rays = maxi(max_strike_rays, queries.ray_queries - rays_before)
	if pick.is_empty():
		dry_strikes += 1
		return
	strikes += 1
	var serial := _next_serial
	_next_serial += 1
	var enemy: Node3D = pick["enemy"]
	var key := int(pick["key"])
	if view != null and is_instance_valid(view):
		view.call("appear", serial, Rules.behind_point(center, enemy.global_position), pick["aim"])
	_hit(enemy, Rules.HIT_FIRST, serial)
	if closed or not is_live():
		stopped_by_result += 1
		return
	if Rules.hits_per_strike(rank) < 2:
		return
	if not _alive(enemy):
		# The first cut killed it: no follow-up, the phantom simply fades.
		follow_ups_dropped += 1
		return
	var slot := _free_pending()
	if slot < 0:
		follow_ups_dropped += 1
		return
	_pending_left[slot] = Rules.SECOND_HIT_DELAY
	_pending_key[slot] = key
	_pending_serial[slot] = serial
	follow_ups_scheduled += 1
	if view != null and is_instance_valid(view):
		view.call("await_follow_up", serial)


func _follow_up(space: PhysicsDirectSpaceState3D, slot: int) -> void:
	# THE SAME target only, re-validated now (see ONE STEP 1).
	var key := _pending_key[slot]
	var serial := _pending_serial[slot]
	var rays_before := queries.ray_queries
	var shapes_before := queries.shape_queries
	var enemy: Node3D = null
	if space != null and is_live():
		var object := instance_from_id(key)
		if object != null and is_instance_valid(object) and object is Node3D:
			enemy = object as Node3D
	var valid := enemy != null and _valid(enemy, player.global_position)
	if valid:
		var aim := enemy.global_position + Vector3.UP * Rules.AIM_HEIGHT
		valid = queries.line_clear(space, player.global_position + Vector3.UP * Rules.EYE_HEIGHT, aim)
		if not valid:
			los_blocked += 1
	max_follow_up_rays = maxi(max_follow_up_rays, queries.ray_queries - rays_before)
	max_follow_up_shapes = maxi(max_follow_up_shapes, queries.shape_queries - shapes_before)
	if not valid:
		follow_ups_dropped += 1
		if view != null and is_instance_valid(view):
			view.call("dismiss", serial)
		return
	follow_ups += 1
	_hit(enemy, Rules.HIT_FOLLOW_UP, serial)
	if closed or not is_live():
		stopped_by_result += 1


func _candidates(space: PhysicsDirectSpaceState3D, center: Vector3) -> Array[Dictionary]:
	# ONE bounded query; the valid WEAKENED enemies within Rules.RANGE (flat,
	# centre distance) of the player, best first (Rules.better_target).
	var result: Array[Dictionary] = []
	var found := queries.enemies_in_cylinder(space, center + Vector3.DOWN * 0.5, Rules.RANGE + 0.6, 3.0,
		Rules.CANDIDATE_BUDGET)
	for enemy in found:
		if not _valid(enemy, center):
			continue
		var health := float(enemy.get("health"))
		var maximum := float(enemy.get("max_health"))
		if not Rules.is_weakened(health, maximum):
			healthy_skipped += 1
			continue
		var flat := Vector2(enemy.global_position.x - center.x, enemy.global_position.z - center.z).length()
		result.append({"enemy": enemy, "key": enemy.get_instance_id(), "distance": flat,
			"fraction": clampf(health / maximum, 0.0, 1.0),
			"aim": enemy.global_position + Vector3.UP * Rules.AIM_HEIGHT})
	result.sort_custom(Rules.better_target)
	return result


func _valid(enemy: Node3D, center: Vector3) -> bool:
	# Alive, damageable NOW (boss phase gates included), visible, on the
	# player's level and within range. Line of sight is checked separately.
	if not EffectQueries.usable_target(enemy, center.y, Rules.MAX_VERTICAL_GAP):
		unusable_skipped += 1
		return false
	if enemy.is_queued_for_deletion() or not ("health" in enemy) or not ("max_health" in enemy):
		unusable_skipped += 1
		return false
	if not enemy.is_visible_in_tree():
		invisible_skipped += 1
		return false
	var flat := Vector2(enemy.global_position.x - center.x, enemy.global_position.z - center.z).length()
	if flat > Rules.RANGE:
		out_of_range_skipped += 1
		return false
	return true


func _alive(enemy: Node3D) -> bool:
	return enemy != null and is_instance_valid(enemy) and enemy.is_inside_tree() \
		and "is_dead" in enemy and not bool(enemy.get("is_dead"))


static func is_boss(enemy: Node) -> bool:
	# Group "bosses" (every shipped boss) or an EnemyDefinition marked is_boss
	# (duck-typed: no class reference, never throws on a stub).
	if enemy == null or not is_instance_valid(enemy):
		return false
	if enemy.is_in_group(&"bosses"):
		return true
	var definition: Variant = enemy.get("definition") if "definition" in enemy else null
	if definition is Resource and "is_boss" in (definition as Resource):
		return bool((definition as Resource).get("is_boss"))
	return false


func _hit(enemy: Node3D, kind: int, serial: int) -> void:
	hits_attempted += 1
	var boss := is_boss(enemy)
	var before := float(enemy.get("health"))
	var maximum := maxf(float(enemy.get("max_health")), 0.001)
	var fraction := clampf(before / maximum, 0.0, 1.0)
	var execution := Rules.is_execution(rank, boss, fraction)
	var bonus := boss and Rules.executes(rank) and Rules.below_threshold(fraction)
	var damage := Rules.damage_for(rank, boss, fraction, before)
	var at := enemy.global_position + Vector3.UP * Rules.AIM_HEIGHT
	# The swing is shown in the SAME step the hit resolves (synced with the
	# sound below); a run ended by this hit clears it at once.
	if view != null and is_instance_valid(view):
		view.call("swing", serial, kind, at, execution)
	var killed := bool(enemy.call("take_attributed_hit", damage, DamageSource.PASSIVE))
	var after := float(enemy.get("health")) if is_instance_valid(enemy) and "health" in enemy else NAN
	var accepted := killed or (is_finite(before) and is_finite(after) and after < before)
	if not accepted:
		hits_refused += 1
	else:
		hits_confirmed += 1
		damage_dealt += (before - after) if is_finite(after) else before
		if bonus:
			boss_bonus_hits += 1
		if killed:
			kills += 1
			if execution:
				executions += 1
	_hit_log.append({"serial": serial, "kind": kind, "clock": clock, "rank": rank, "key": enemy.get_instance_id() if is_instance_valid(enemy) else 0,
		"damage": damage, "fraction": fraction, "boss": boss, "execution": execution, "boss_bonus": bonus,
		"accepted": accepted, "killed": killed})
	while _hit_log.size() > Rules.HIT_LOG:
		_hit_log.pop_front()
	if closed:
		return
	if execution and killed and view != null and is_instance_valid(view):
		view.call("mark_execution", at)
	var pitch := Rules.SLASH_PITCH
	if execution:
		pitch = Rules.EXECUTE_PITCH
	elif kind == Rules.HIT_FOLLOW_UP:
		pitch = Rules.FOLLOW_UP_PITCH
	_play(pitch)


func _free_pending() -> int:
	for slot in range(Rules.PENDING_SLOTS):
		if _pending_left[slot] < 0.0:
			return slot
	return -1


func _play(pitch: float) -> void:
	if sfx.is_valid():
		sfx_requests += 1
		sfx.call(Rules.SLASH_SFX, pitch)


# --------------------------------------------------------------- lifecycle --

func reset_transient() -> void:
	# AREA_TRAVEL: the pending follow-up and every drawn phantom / slash are
	# dropped (the new area starts clear); rank and strike countdown stay (no
	# free strike from travelling).
	transient_resets += 1
	for slot in range(Rules.PENDING_SLOTS):
		if _pending_left[slot] >= 0.0:
			follow_ups_dropped += 1
		_pending_left[slot] = -1.0
	if view != null and is_instance_valid(view):
		view.call("clear")


func close() -> void:
	# RESULT / teardown: idempotent; nothing strikes or draws afterwards.
	if closed:
		return
	closed = true
	closes += 1
	_pending_left.fill(-1.0)
	if view != null and is_instance_valid(view):
		view.call("clear")


func snapshot() -> Dictionary:
	return {"rank": rank, "closed": closed, "steps": steps, "clock": clock, "cooldown": cooldown,
		"pending": pending_count(), "strikes_due": strikes_due, "strikes": strikes, "dry_strikes": dry_strikes,
		"hits_attempted": hits_attempted, "hits_confirmed": hits_confirmed, "hits_refused": hits_refused,
		"follow_ups_scheduled": follow_ups_scheduled, "follow_ups": follow_ups, "follow_ups_dropped": follow_ups_dropped,
		"executions": executions, "boss_bonus_hits": boss_bonus_hits, "kills": kills, "damage": damage_dealt,
		"healthy_skipped": healthy_skipped, "invisible_skipped": invisible_skipped, "unusable_skipped": unusable_skipped,
		"out_of_range_skipped": out_of_range_skipped, "los_blocked": los_blocked,
		"los_budget_exhausted": los_budget_exhausted, "stopped_by_result": stopped_by_result,
		"max_strike_shapes": max_strike_shapes, "max_strike_rays": max_strike_rays,
		"max_follow_up_rays": max_follow_up_rays, "max_follow_up_shapes": max_follow_up_shapes,
		"sfx_requests": sfx_requests, "transient_resets": transient_resets, "closes": closes}
