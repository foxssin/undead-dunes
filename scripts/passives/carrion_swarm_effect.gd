extends RefCounted

# ---------------------------------------------------------------------------
# CarrionSwarmEffect: the gameplay of ONE equipped Carrion Swarm passive in
# ONE run (docs/ARCHITECTURE.md "Passives"; numbers in CarrionSwarmRules).
# Owned by the run's PassiveController, which calls advance() only in
# PLAYING physics steps (pause, every choice, travel, SECURED and RESULT
# freeze it; each step moves at most Rules.MAX_STEP, so there is no
# catch-up). There is NO idle follower and NO orbiting bird: the vultures
# exist only while a wave is in flight.
#
# ONE STEP
#   1. every bird in flight advances by the step (time carried across its
#      phases WAIT -> DESCENT -> STRIKE -> CLIMB). When its descent ends the
#      glide is aimed ONCE: at its primary target's CURRENT aim point when
#      that same live instance is still valid (instance id resolved again),
#      else at the primary's aim point of the launch; ONE world ray from the
#      entry stops the glide before the first WORLD collider. While it
#      glides, the step's piece of its path is ONE swept capsule query; the
#      crossed enemies are struck in path order through
#      Enemy.take_attributed_hit(Rules.DAMAGE, DamageSource.PASSIVE), each
#      valid NOW (alive, damageable, visible, same level), never one this
#      bird already struck, and only with a clear WORLD line from the struck
#      point on the clipped path to the enemy's aim (ONE ray per such
#      candidate: the capsule is wider than the wall margin, so it can
#      overlap a body behind a thin or side wall); at its distinct cap the
#      bird climbs away from the struck point at once.
#   2. a pending SECOND wave (rank III) counts down and launches when due.
#   3. the wave countdown (ACTIVE seconds) runs; when due a wave launches
#      THIS step (Rules "BASE FORM"); without a valid group it is consumed.
#      A launched wave at rank III schedules its second wave
#      Rules.SECOND_WAVE_DELAY after the SAME active-time boundary (the
#      step's overshoot is carried), so both stay on exact boundaries at
#      any physics rate.
#   4. the view is synced with the birds' AUTHORITATIVE positions of this
#      step (the same points the sweeps used) and feathers burst on every
#      struck enemy in the step of its hit.
# Sound: ONE cry (Rules.CRY_SFX) per launched wave and at most ONE rend
# (Rules.REND_SFX) per step in which a bird struck.
# A hit that ended the run (RESULT closes this effect synchronously) stops
# everything: no further hit, launch, sound or drawing. Nothing keeps a node
# reference across steps (birds store their primary's instance id only).
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/carrion_swarm_rules.gd")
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
# Active seconds until the next wave is due (the first one INTERVAL after the
# first PLAYING step).
var cooldown: float = Rules.INTERVAL
# The pending second wave (rank III): active seconds left (< 0 = none).
# Packed double precision so the 0.65 s offset lands on its boundary.
var _second := PackedFloat64Array([-1.0])
# Per bird slot (packed; Rules.MAX_BIRDS each).
var _phase := PackedInt32Array()
var _age := PackedFloat64Array()
var _delay := PackedFloat64Array()
var _travel := PackedFloat64Array()
var _length := PackedFloat64Array()
var _floor_y := PackedFloat64Array()
var _key := PackedInt64Array()
var _cap := PackedInt32Array()
var _hits := PackedInt32Array()
var _ledger := PackedInt64Array()
var _wave := PackedInt32Array()
var _index := PackedInt32Array()
var _walled := PackedByteArray()
var _dir := PackedVector3Array()
var _aim := PackedVector3Array()
var _sky := PackedVector3Array()
var _entry := PackedVector3Array()
var _exit := PackedVector3Array()
var _pos := PackedVector3Array()
var _climb_from := PackedVector3Array()
var _basis: Basis = Formation.default_view_basis()
var _hit_log: Array[Dictionary] = []
var _wave_log: Array[Dictionary] = []
var _next_wave: int = 0
var _struck_this_step := false
# Diagnostics.
var steps: int = 0
var waves_due: int = 0
var waves: int = 0
var second_waves: int = 0
var dry_waves: int = 0
var seconds_scheduled: int = 0
var seconds_dropped: int = 0
var birds_launched: int = 0
var birds_dropped: int = 0
var birds_finished: int = 0
var retargeted: int = 0
var walls_hit: int = 0
var hits_attempted: int = 0
var hits_confirmed: int = 0
var hits_refused: int = 0
var repeat_skipped: int = 0
var unusable_skipped: int = 0
var invisible_skipped: int = 0
var out_of_range_skipped: int = 0
var los_blocked: int = 0
var los_budget_exhausted: int = 0
var contact_blocked: int = 0
var kills: int = 0
var damage_dealt: float = 0.0
var stopped_by_result: int = 0
var max_launch_shapes: int = 0
var max_launch_rays: int = 0
var max_launch_checks: int = 0
var max_step_shapes: int = 0
var max_step_rays: int = 0
var max_live_birds: int = 0
var cry_requests: int = 0
var rend_requests: int = 0
var sfx_requests: int = 0
var transient_resets: int = 0
var closes: int = 0


func _init() -> void:
	# Each packed array is resized on its own (packed arrays are values).
	var count := Rules.MAX_BIRDS
	_phase.resize(count)
	_phase.fill(Rules.PHASE_IDLE)
	_cap.resize(count)
	_hits.resize(count)
	_wave.resize(count)
	_index.resize(count)
	_age.resize(count)
	_delay.resize(count)
	_travel.resize(count)
	_length.resize(count)
	_floor_y.resize(count)
	_key.resize(count)
	_ledger.resize(count * Rules.PIERCE_TARGETS)
	_walled.resize(count)
	_dir.resize(count)
	_aim.resize(count)
	_sky.resize(count)
	_entry.resize(count)
	_exit.resize(count)
	_pos.resize(count)
	_climb_from.resize(count)


func setup(run_flow: RunFlow, actor: Node3D, sfx_sink: Callable, presentation: Node3D) -> void:
	flow = run_flow
	player = actor
	sfx = sfx_sink
	view = presentation


func is_live() -> bool:
	return not closed and flow != null and flow.is_playing() and not flow.secured


func live_count() -> int:
	# Birds in flight (waiting ones of a launched wave included).
	var count := 0
	for slot in range(Rules.MAX_BIRDS):
		if _phase[slot] != Rules.PHASE_IDLE:
			count += 1
	return count


func second_wave_left() -> float:
	# Active seconds until the pending second wave (-1 = none).
	return _second[0]


func hit_log() -> Array[Dictionary]:
	return _hit_log.duplicate(true)


func wave_log() -> Array[Dictionary]:
	return _wave_log.duplicate(true)


func view_basis() -> Basis:
	return _basis


func active_birds() -> Array[Dictionary]:
	# Plain copies of every bird in flight (tests, inspector).
	var result: Array[Dictionary] = []
	for slot in range(Rules.MAX_BIRDS):
		if _phase[slot] == Rules.PHASE_IDLE:
			continue
		result.append({"slot": slot, "wave": _wave[slot], "index": _index[slot], "phase": _phase[slot],
			"age": _age[slot], "position": _pos[slot], "direction": _dir[slot], "entry": _entry[slot],
			"exit": _exit[slot], "travel": _travel[slot], "length": _length[slot], "hits": _hits[slot],
			"cap": _cap[slot], "key": _key[slot], "floor_y": _floor_y[slot], "walled": _walled[slot] == 1,
			"struck": ledger_of(slot)})
	return result


func ledger_of(slot: int) -> Array[int]:
	# The distinct enemies (instance ids) bird `slot` struck in its flight.
	var result: Array[int] = []
	if slot < 0 or slot >= Rules.MAX_BIRDS:
		return result
	for index in range(_hits[slot]):
		result.append(_ledger[slot * Rules.PIERCE_TARGETS + index])
	return result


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
	_struck_this_step = false
	var shapes_before := queries.shape_queries
	var rays_before := queries.ray_queries
	# 1. Birds already in flight.
	for slot in range(Rules.MAX_BIRDS):
		if closed:
			break
		if _phase[slot] != Rules.PHASE_IDLE:
			_advance_bird(slot, step, space)
	max_step_shapes = maxi(max_step_shapes, queries.shape_queries - shapes_before)
	max_step_rays = maxi(max_step_rays, queries.ray_queries - rays_before)
	if _struck_this_step and not closed:
		_play(Rules.REND_SFX, Rules.REND_PITCH)
		rend_requests += 1
	# 2. The pending second wave.
	if not closed and _second[0] >= 0.0:
		_second[0] -= step
		if _second[0] <= Rules.DUE_EPSILON:
			_second[0] = -1.0
			waves_due += 1
			if space != null and is_live():
				_launch(space, Rules.WAVE_SECOND)
			else:
				dry_waves += 1
	# 3. The wave countdown (exact cadence: a step that overshoots carries the
	# remainder into the next interval, never a second wave).
	if not closed:
		cooldown -= step
		if cooldown <= Rules.DUE_EPSILON:
			var carry := maxf(cooldown, -step)
			cooldown = Rules.INTERVAL + carry
			waves_due += 1
			if space != null and is_live():
				var launched := _launch(space, Rules.WAVE_FIRST)
				if launched and not closed and Rules.waves_per_volley(rank) >= 2:
					_second[0] = Rules.SECOND_WAVE_DELAY + carry
					seconds_scheduled += 1
			else:
				dry_waves += 1
	max_live_birds = maxi(max_live_birds, live_count())
	_present(step)


func _present(step: float) -> void:
	# A hit of this very step may have ended the run (close() hid the view).
	if closed or view == null or not is_instance_valid(view):
		return
	view.call("set_view_basis", _basis)
	view.call("sync_birds", _phase, _pos, _dir, _age, _floor_y)
	view.call("advance", step)


# ------------------------------------------------------------------ launch --

func _launch(space: PhysicsDirectSpaceState3D, kind: int) -> bool:
	var shapes_before := queries.shape_queries
	var rays_before := queries.ray_queries
	var center := player.global_position
	var eye := center + Vector3.UP * Rules.EYE_HEIGHT
	var valid := _candidates(space, center)
	var group := _group(space, valid, eye)
	max_launch_shapes = maxi(max_launch_shapes, queries.shape_queries - shapes_before)
	if group.is_empty():
		max_launch_rays = maxi(max_launch_rays, queries.ray_queries - rays_before)
		dry_waves += 1
		return false
	var primaries: Array = group["primaries"]
	var focus: Vector3 = group["focus"]
	var base := Vector3(focus.x - center.x, 0.0, focus.z - center.z)
	var count := Rules.birds_per_wave(rank)
	var cap := Rules.targets_per_bird(rank)
	var serial := _next_wave
	_next_wave += 1
	var launched := 0
	for index in range(count):
		var slot := _free_slot()
		if slot < 0:
			birds_dropped += 1
			continue
		var primary: Dictionary = primaries[index % primaries.size()]
		var aim: Vector3 = primary["aim"]
		var direction := Rules.approach_direction(base, index, count)
		# The entry point: LEAD before the primary on the approach side, pulled
		# in front of any WORLD collider between them (one ray).
		var entry := aim - direction * Rules.LEAD
		var blocked: Variant = queries.world_hit(space, aim, entry)
		if blocked is Vector3:
			var reach := maxf(0.0, Vector3(aim.x - (blocked as Vector3).x, 0.0, aim.z - (blocked as Vector3).z).length()
				- Rules.WALL_MARGIN)
			entry = aim - direction * reach
		_phase[slot] = Rules.PHASE_WAIT
		_age[slot] = 0.0
		_delay[slot] = Rules.bird_delay(index)
		_travel[slot] = 0.0
		_length[slot] = 0.0
		_floor_y[slot] = center.y
		_key[slot] = int(primary["key"])
		_cap[slot] = cap
		_hits[slot] = 0
		_wave[slot] = serial
		_index[slot] = index
		_walled[slot] = 0
		_dir[slot] = direction
		_aim[slot] = aim
		_entry[slot] = entry
		_sky[slot] = entry - direction * Rules.SKY_BACK + Vector3.UP * Rules.SKY_HEIGHT
		_exit[slot] = entry
		_pos[slot] = _sky[slot]
		_climb_from[slot] = entry
		launched += 1
	max_launch_rays = maxi(max_launch_rays, queries.ray_queries - rays_before)
	birds_launched += launched
	if launched == 0:
		dry_waves += 1
		return false
	waves += 1
	if kind == Rules.WAVE_SECOND:
		second_waves += 1
	_wave_log.append({"serial": serial, "kind": kind, "clock": clock, "rank": rank, "birds": launched, "cap": cap,
		"focus": focus, "members": int(group["members"]), "primaries": primaries.map(func(record: Dictionary) -> int:
			return int(record["key"]))})
	while _wave_log.size() > Rules.HIT_LOG:
		_wave_log.pop_front()
	cry_requests += 1
	_play(Rules.CRY_SFX, Rules.SECOND_CRY_PITCH if kind == Rules.WAVE_SECOND else Rules.CRY_PITCH)
	return true


func _candidates(space: PhysicsDirectSpaceState3D, center: Vector3) -> Array[Dictionary]:
	# ONE bounded query; the valid enemies within Rules.RANGE (flat, centre
	# distance) of the player, nearest first.
	var result: Array[Dictionary] = []
	var found := queries.enemies_in_cylinder(space, center + Vector3.DOWN * 0.5, Rules.RANGE + 0.6, 3.0,
		Rules.CANDIDATE_BUDGET)
	for enemy in found:
		if not _valid(enemy, center.y):
			continue
		var flat := Vector2(enemy.global_position.x - center.x, enemy.global_position.z - center.z).length()
		if flat > Rules.RANGE:
			out_of_range_skipped += 1
			continue
		result.append({"key": enemy.get_instance_id(), "position": enemy.global_position, "distance": flat,
			"aim": enemy.global_position + Vector3.UP * Rules.AIM_HEIGHT})
	result.sort_custom(Rules.nearer_first)
	return result


func _group(space: PhysicsDirectSpaceState3D, valid: Array[Dictionary], eye: Vector3) -> Dictionary:
	# The best visible group (Rules "BASE FORM"): {"focus", "members",
	# "primaries": candidate records with a clear line, nearest the seed
	# first}; {} when none is visible.
	if valid.is_empty():
		return {}
	var scored: Array[Dictionary] = []
	var checks := 0
	for index in Rules.seed_indices(valid.size()):
		var pivot: Dictionary = valid[index]
		var pivot_at: Vector3 = pivot["position"]
		var count := 0
		for other: Dictionary in valid:
			checks += 1
			if _flat(pivot_at, other["position"]) <= Rules.CLUSTER_RADIUS:
				count += 1
		scored.append({"index": index, "count": count, "distance": pivot["distance"], "key": pivot["key"]})
	max_launch_checks = maxi(max_launch_checks, checks)
	scored.sort_custom(Rules.better_cluster)
	var rays_left := Rules.LOS_RAY_BUDGET
	for entry in scored:
		if rays_left <= 0:
			los_budget_exhausted += 1
			return {}
		rays_left -= 1
		var chosen: Dictionary = valid[int(entry["index"])]
		if not queries.line_clear(space, eye, chosen["aim"]):
			los_blocked += 1
			continue
		# The group's members, nearest its seed first; each extra primary needs
		# its own clear line (bounded).
		var chosen_at: Vector3 = chosen["position"]
		var members: Array[Dictionary] = []
		for other: Dictionary in valid:
			if int(other["key"]) != int(chosen["key"]) and _flat(chosen_at, other["position"]) <= Rules.CLUSTER_RADIUS:
				members.append({"key": other["key"], "aim": other["aim"], "distance": _flat(chosen_at, other["position"])})
		members.sort_custom(Rules.nearer_first)
		var primaries: Array = [chosen]
		var member_rays := Rules.MEMBER_RAY_BUDGET
		for member in members:
			if primaries.size() >= Rules.birds_per_wave(rank) or member_rays <= 0:
				break
			member_rays -= 1
			if queries.line_clear(space, eye, member["aim"]):
				primaries.append(member)
			else:
				los_blocked += 1
		return {"focus": chosen_at, "members": int(entry["count"]), "primaries": primaries}
	return {}


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _valid(enemy: Node3D, floor_y: float) -> bool:
	# Alive, damageable NOW (boss phase gates included), visible and on the
	# player's level. Range and lines are checked by the caller.
	if not EffectQueries.usable_target(enemy, floor_y, Rules.MAX_VERTICAL_GAP) or enemy.is_queued_for_deletion():
		unusable_skipped += 1
		return false
	if not enemy.is_visible_in_tree():
		invisible_skipped += 1
		return false
	return true


func _free_slot() -> int:
	for slot in range(Rules.MAX_BIRDS):
		if _phase[slot] == Rules.PHASE_IDLE:
			return slot
	return -1


# ------------------------------------------------------------------- birds --

func _advance_bird(slot: int, step: float, space: PhysicsDirectSpaceState3D) -> void:
	# Time carried across the phases of ONE bird (bounded: one pass per phase).
	var left := step
	var passes := 0
	while left > 0.0 and _phase[slot] != Rules.PHASE_IDLE and not closed and passes < 5:
		passes += 1
		match _phase[slot]:
			Rules.PHASE_WAIT:
				var need := _delay[slot] - _age[slot]
				if left < need - Rules.DUE_EPSILON:
					_age[slot] += left
					left = 0.0
				else:
					left -= maxf(need, 0.0)
					_phase[slot] = Rules.PHASE_DESCENT
					_age[slot] = 0.0
					_pos[slot] = _sky[slot]
			Rules.PHASE_DESCENT:
				var need := Rules.DESCENT_SECONDS - _age[slot]
				if left < need - Rules.DUE_EPSILON:
					_age[slot] += left
					left = 0.0
					_pos[slot] = Rules.descent_point(_sky[slot], _entry[slot], _age[slot] / Rules.DESCENT_SECONDS)
				else:
					left -= maxf(need, 0.0)
					_pos[slot] = _entry[slot]
					_begin_glide(slot, space)
			Rules.PHASE_STRIKE:
				var before := _travel[slot]
				_glide(slot, left * Rules.SWOOP_SPEED, space)
				var used := (_travel[slot] - before) / Rules.SWOOP_SPEED
				_age[slot] += used
				if _phase[slot] == Rules.PHASE_STRIKE:
					left = 0.0
				else:
					left = maxf(left - used, 0.0)
			Rules.PHASE_CLIMB:
				_age[slot] += left
				left = 0.0
				if _age[slot] >= Rules.CLIMB_SECONDS:
					_retire(slot)
					birds_finished += 1
				else:
					_pos[slot] = Rules.climb_point(_climb_from[slot], _dir[slot], _age[slot] / Rules.CLIMB_SECONDS,
						_walled[slot] == 1)


func _begin_glide(slot: int, space: PhysicsDirectSpaceState3D) -> void:
	# Aimed ONCE: the SAME primary instance if it is still valid (its current
	# aim), else its aim of the launch; one ray stops the glide at a wall.
	var entry := _entry[slot]
	var aim := _aim[slot]
	var object := instance_from_id(_key[slot])
	if object != null and is_instance_valid(object) and object is Node3D:
		var primary := object as Node3D
		if EffectQueries.usable_target(primary, _floor_y[slot], Rules.MAX_VERTICAL_GAP) and primary.is_visible_in_tree() \
				and not primary.is_queued_for_deletion():
			aim = primary.global_position + Vector3.UP * Rules.AIM_HEIGHT
			retargeted += 1
	var direction := Vector3(aim.x - entry.x, 0.0, aim.z - entry.z)
	var reach := direction.length()
	direction = direction / reach if reach > 0.0001 else _dir[slot]
	var length := minf(reach + Rules.TAIL, Rules.MAX_STRIKE_LENGTH)
	var exit := entry + direction * length
	if space != null:
		var wall: Variant = queries.world_hit(space, entry, exit)
		if wall is Vector3:
			length = maxf(0.0, Vector3((wall as Vector3).x - entry.x, 0.0, (wall as Vector3).z - entry.z).length()
				- Rules.WALL_MARGIN)
			exit = entry + direction * length
			_walled[slot] = 1
			walls_hit += 1
	else:
		length = 0.0
		exit = entry
	_dir[slot] = direction
	_exit[slot] = exit
	_length[slot] = length
	_travel[slot] = 0.0
	_age[slot] = 0.0
	if length <= 0.0001:
		_start_climb(slot, entry)
	else:
		_phase[slot] = Rules.PHASE_STRIKE


func _glide(slot: int, distance: float, space: PhysicsDirectSpaceState3D) -> void:
	# The step's piece of the path [travel, travel + distance] as ONE swept
	# capsule; crossed enemies in path order; the bird stops at its cap.
	var from_s := _travel[slot]
	var to_s := minf(from_s + maxf(distance, 0.0), _length[slot])
	var entry := _entry[slot]
	var direction := _dir[slot]
	if to_s > from_s + 0.00001 and space != null:
		var floor_y := _floor_y[slot]
		var a := entry + direction * from_s
		var b := entry + direction * to_s
		var found := queries.enemies_along(space, Vector3(a.x, floor_y, a.z), Vector3(b.x, floor_y, b.z),
			Rules.BIRD_RADIUS, Rules.AIM_HEIGHT, Rules.BIRD_QUERY_BUDGET)
		var crossed: Array[Dictionary] = []
		for enemy in found:
			var along := clampf((enemy.global_position - entry).dot(direction), from_s, to_s)
			crossed.append({"enemy": enemy, "along": along, "key": enemy.get_instance_id()})
		crossed.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
			if not is_equal_approx(float(x["along"]), float(y["along"])):
				return float(x["along"]) < float(y["along"])
			return int(x["key"]) < int(y["key"]))
		for record in crossed:
			if closed or not is_live():
				stopped_by_result += 1
				return
			var enemy: Node3D = record["enemy"]
			if not is_instance_valid(enemy):
				continue
			if _ledger_has(slot, int(record["key"])):
				repeat_skipped += 1
				continue
			if not _valid(enemy, floor_y):
				continue
			var at := entry + direction * float(record["along"])
			# Clear sight at contact: the capsule is wider than the path's
			# wall clip (BIRD_RADIUS > WALL_MARGIN) and reaches sideways, so a
			# body behind a thin wall ahead or a side wall can overlap it.
			# ONE WORLD ray from the actual struck point (on the already
			# clipped path) to the enemy's aim; a blocked enemy is NOT spent
			# (it may come into view later along the path).
			if not _contact_clear(space, at, enemy.global_position + Vector3.UP * Rules.AIM_HEIGHT):
				contact_blocked += 1
				continue
			_hit(slot, enemy, at)
			if closed:
				stopped_by_result += 1
				return
			if _hits[slot] >= _cap[slot]:
				_travel[slot] = float(record["along"])
				_pos[slot] = at
				_start_climb(slot, at)
				return
	_travel[slot] = to_s
	_pos[slot] = entry + direction * to_s
	if to_s >= _length[slot] - 0.00001:
		_start_climb(slot, _pos[slot])


func _contact_clear(space: PhysicsDirectSpaceState3D, at: Vector3, enemy_aim: Vector3) -> bool:
	# A struck point (practically) inside the enemy's aim needs no ray.
	if at.distance_squared_to(enemy_aim) <= Rules.CONTACT_SAME_POINT * Rules.CONTACT_SAME_POINT:
		return true
	return queries.line_clear(space, at, enemy_aim)


func _start_climb(slot: int, from: Vector3) -> void:
	_phase[slot] = Rules.PHASE_CLIMB
	_age[slot] = 0.0
	_climb_from[slot] = from
	_pos[slot] = from


func _ledger_has(slot: int, key: int) -> bool:
	for index in range(_hits[slot]):
		if _ledger[slot * Rules.PIERCE_TARGETS + index] == key:
			return true
	return false


func _hit(slot: int, enemy: Node3D, at: Vector3) -> void:
	hits_attempted += 1
	var key := enemy.get_instance_id()
	# The distinct ledger first: the same bird never strikes this enemy again,
	# whatever the hit's outcome (a refused hit is still spent).
	_ledger[slot * Rules.PIERCE_TARGETS + _hits[slot]] = key
	_hits[slot] += 1
	var before := float(enemy.get("health")) if "health" in enemy else NAN
	var enemy_aim := enemy.global_position + Vector3.UP * Rules.AIM_HEIGHT
	var killed := bool(enemy.call("take_attributed_hit", Rules.DAMAGE, DamageSource.PASSIVE))
	var after := float(enemy.get("health")) if is_instance_valid(enemy) and "health" in enemy else NAN
	var accepted := killed or (is_finite(before) and is_finite(after) and after < before)
	if not accepted:
		hits_refused += 1
	else:
		hits_confirmed += 1
		damage_dealt += (before - after) if is_finite(after) and is_finite(before) else Rules.DAMAGE
		if killed:
			kills += 1
		_struck_this_step = true
	_hit_log.append({"slot": slot, "wave": _wave[slot], "bird": _index[slot], "clock": clock, "rank": rank, "key": key,
		"at": at, "enemy_aim": enemy_aim, "damage": Rules.DAMAGE, "accepted": accepted, "killed": killed,
		"hit_number": _hits[slot]})
	while _hit_log.size() > Rules.HIT_LOG:
		_hit_log.pop_front()
	if closed:
		return
	if accepted and view != null and is_instance_valid(view):
		view.call("burst", enemy_aim, _dir[slot])


func _retire(slot: int) -> void:
	_phase[slot] = Rules.PHASE_IDLE
	_age[slot] = 0.0
	_hits[slot] = 0
	_key[slot] = 0


func _play(id: StringName, pitch: float) -> void:
	if sfx.is_valid():
		sfx_requests += 1
		sfx.call(id, pitch)


# --------------------------------------------------------------- lifecycle --

func reset_transient() -> void:
	# AREA_TRAVEL: every bird in flight and a pending second wave are dropped
	# and nothing stays drawn (the new area starts clear); rank and wave
	# countdown stay (no free wave from travelling).
	transient_resets += 1
	for slot in range(Rules.MAX_BIRDS):
		if _phase[slot] != Rules.PHASE_IDLE:
			birds_dropped += 1
			_retire(slot)
	if _second[0] >= 0.0:
		seconds_dropped += 1
	_second[0] = -1.0
	if view != null and is_instance_valid(view):
		view.call("clear")


func close() -> void:
	# RESULT / teardown: idempotent; nothing strikes, launches or draws afterwards.
	if closed:
		return
	closed = true
	closes += 1
	for slot in range(Rules.MAX_BIRDS):
		_retire(slot)
	_second[0] = -1.0
	if view != null and is_instance_valid(view):
		view.call("clear")


func snapshot() -> Dictionary:
	return {"rank": rank, "closed": closed, "steps": steps, "clock": clock, "cooldown": cooldown,
		"second_wave_left": _second[0], "live_birds": live_count(), "waves_due": waves_due, "waves": waves,
		"second_waves": second_waves, "dry_waves": dry_waves, "seconds_scheduled": seconds_scheduled,
		"seconds_dropped": seconds_dropped, "birds_launched": birds_launched, "birds_dropped": birds_dropped,
		"birds_finished": birds_finished, "retargeted": retargeted, "walls_hit": walls_hit,
		"hits_attempted": hits_attempted, "hits_confirmed": hits_confirmed, "hits_refused": hits_refused,
		"repeat_skipped": repeat_skipped, "unusable_skipped": unusable_skipped, "invisible_skipped": invisible_skipped,
		"out_of_range_skipped": out_of_range_skipped, "los_blocked": los_blocked,
		"los_budget_exhausted": los_budget_exhausted, "contact_blocked": contact_blocked, "kills": kills, "damage": damage_dealt,
		"stopped_by_result": stopped_by_result, "max_launch_shapes": max_launch_shapes,
		"max_launch_rays": max_launch_rays, "max_launch_checks": max_launch_checks,
		"max_step_shapes": max_step_shapes, "max_step_rays": max_step_rays, "max_live_birds": max_live_birds,
		"cry_requests": cry_requests, "rend_requests": rend_requests, "sfx_requests": sfx_requests,
		"transient_resets": transient_resets, "closes": closes}
