extends RefCounted

# ---------------------------------------------------------------------------
# ThunderTotemEffect: the gameplay of ONE equipped Thunder Totem passive in
# ONE run (docs/ARCHITECTURE.md "Passives"; numbers in ThunderTotemRules).
# Owned by the run's PassiveController, which calls advance() only in PLAYING
# physics steps (pause, every choice, travel, SECURED and RESULT freeze it;
# each step moves at most Rules.MAX_STEP, so there is no catch-up).
#
# ONE STEP
#   1. every live totem of the fixed pool (Rules.MAX_TOTEMS slots) ages by the
#      step; a totem whose age reached Rules.LIFETIME is retired (its six
#      pulses are done by then).
#   2. the spawn countdown (ACTIVE seconds) runs; when it is due a WAVE of
#      Rules.totems_per_wave(rank) totems is planted on open ground near the
#      player (Rules PLACEMENT, bounded probes). No spot: nothing is planted,
#      the wave stays due and retries after Rules.SPAWN_RETRY (never stored,
#      never doubled). The first wave is due at the run's first PLAYING step.
#   3. every live totem whose next pulse is due (Rules.pulse_due: ages 0..5 s)
#      fires ONE chain: hop 0 from the totem tip to the nearest valid enemy
#      within Rules.INITIAL_RANGE of the totem, every further hop from the
#      last struck enemy to the nearest valid, not yet struck enemy within
#      Rules.JUMP_RANGE; each hop is ONE bounded cylinder query and its
#      segment needs a clear WORLD line (Rules.LOS_RAY_BUDGET rays per chain).
#      Each link is drawn (view.link: exactly from the hop's start point to
#      the struck aim point) and struck with
#      Enemy.take_attributed_hit(Rules.DAMAGE, DamageSource.PASSIVE): player
#      damage, secondary, proc-free, no Ultimate charge; the enemy's own
#      statuses, phases and reductions decide; kills are ordinary kills of the
#      Arena's ONE kill pipeline. A strike that ended the run (RESULT closes
#      this effect synchronously) stops the chain: nothing is drawn or struck
#      afterwards. A pulse without a first target only flashes the totem's
#      own rod (view.discharge): no arc, no strike, no sound (consumed).
#   4. at most ONE crackle (Rules.CRACKLE_SFX) for every chain of this step.
# Nothing keeps a node reference across steps (totems store positions only;
# candidates live for one hop).
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/thunder_totem_rules.gd")
const Formation := preload("res://scripts/passives/passive_formation.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const EffectQueries := preload("res://scripts/combat/effect_queries.gd")
const BODY := preload("res://scripts/physics/body_contacts.gd")

var flow: RunFlow
var player: Node3D
var queries := EffectQueries.new()
var sfx: Callable = Callable()
var view: Node3D = null
var closed := false
var clock: float = 0.0
var rank: int = 0
# Active seconds until the next wave is due (0 = due now: the first wave is
# planted at the first PLAYING step) and the wait before a refused wave retries.
var cooldown: float = 0.0
var retry: float = 0.0
# The fixed totem pool (packed, positions only). Ages are DOUBLE precision:
# they accumulate one step per frame, and float32 drift (e.g. 80 x 0.05 at
# 20 Hz landing just below 4.0 by more than Rules.DUE_EPSILON) would fire a
# pulse or retire a totem one tick late.
var _active := PackedByteArray()
var _position := PackedVector3Array()
var _age := PackedFloat64Array()
var _pulses := PackedInt32Array()
var _serial := PackedInt32Array()
var _basis: Basis = Formation.default_view_basis()
var _clear_params := PhysicsShapeQueryParameters3D.new()
var _clear_shape := CylinderShape3D.new()
var _chain_log: Array[Dictionary] = []
var _next_serial: int = 0
# Diagnostics.
var steps: int = 0
var waves: int = 0
var totems_planted: int = 0
var totems_retired: int = 0
var waves_refused: int = 0
var spawn_probes: int = 0
var probes_no_floor: int = 0
var probes_blocked: int = 0
var probes_crowded: int = 0
var pool_full: int = 0
var pulses: int = 0
var dry_pulses: int = 0
var chains: int = 0
var links: int = 0
var hits_attempted: int = 0
var hits_confirmed: int = 0
var hits_refused: int = 0
var kills: int = 0
var damage_dealt: float = 0.0
var los_blocked: int = 0
var los_budget_exhausted: int = 0
var invisible_skipped: int = 0
var chains_stopped_by_result: int = 0
var max_live: int = 0
var max_chain_shapes: int = 0
var max_chain_rays: int = 0
var max_wave_shapes: int = 0
var max_wave_rays: int = 0
var max_chain_length: int = 0
var sfx_requests: int = 0
var transient_resets: int = 0
var closes: int = 0


func _init() -> void:
	_active.resize(Rules.MAX_TOTEMS)
	_active.fill(0)
	_position.resize(Rules.MAX_TOTEMS)
	_age.resize(Rules.MAX_TOTEMS)
	_pulses.resize(Rules.MAX_TOTEMS)
	_serial.resize(Rules.MAX_TOTEMS)
	_clear_shape.radius = Rules.CLEARANCE_RADIUS
	_clear_shape.height = 1.6
	_clear_params.shape = _clear_shape
	_clear_params.collide_with_areas = false
	_clear_params.collide_with_bodies = true
	_clear_params.collision_mask = BODY.WORLD


func setup(run_flow: RunFlow, actor: Node3D, sfx_sink: Callable, presentation: Node3D) -> void:
	flow = run_flow
	player = actor
	sfx = sfx_sink
	view = presentation


func is_live() -> bool:
	return not closed and flow != null and flow.is_playing() and not flow.secured


func live_count() -> int:
	var count := 0
	for slot in range(Rules.MAX_TOTEMS):
		if _active[slot] != 0:
			count += 1
	return count


func totem_positions() -> Array[Vector3]:
	# The floor points of the live totems in slot order.
	var result: Array[Vector3] = []
	for slot in range(Rules.MAX_TOTEMS):
		if _active[slot] != 0:
			result.append(_position[slot])
	return result


func totem_records() -> Array[Dictionary]:
	# Plain copies of the live totems (tests, inspector).
	var result: Array[Dictionary] = []
	for slot in range(Rules.MAX_TOTEMS):
		if _active[slot] != 0:
			result.append({"slot": slot, "position": _position[slot], "tip": tip_of(_position[slot]),
				"age": _age[slot], "pulses": _pulses[slot], "serial": _serial[slot]})
	return result


static func tip_of(floor_point: Vector3) -> Vector3:
	# The chain origin: the drawn tip of the totem's copper rod.
	return floor_point + Vector3.UP * Rules.TIP_HEIGHT


func chain_log() -> Array[Dictionary]:
	return _chain_log.duplicate(true)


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
	var new_rank := Rules.clamp_rank(run_rank)
	if new_rank != rank:
		rank = new_rank
		# A shorter rank II interval caps a running countdown (never refills).
		cooldown = minf(cooldown, Rules.spawn_interval(rank))
	_basis = Formation.view_basis(player)
	# 1. Age and retire.
	for slot in range(Rules.MAX_TOTEMS):
		if _active[slot] == 0:
			continue
		_age[slot] += step
		if _age[slot] >= Rules.LIFETIME - Rules.DUE_EPSILON:
			_retire(slot)
	# 2. The spawn countdown.
	var before := cooldown
	cooldown -= step
	retry = maxf(retry - step, 0.0)
	if cooldown <= Rules.DUE_EPSILON:
		var carry := maxf(cooldown, -step) if before > Rules.DUE_EPSILON else 0.0
		cooldown = 0.0
		if retry <= 0.0 and space != null and is_live():
			var planted := _plant_wave(space)
			if planted > 0:
				waves += 1
				cooldown = Rules.spawn_interval(rank) + carry
			else:
				waves_refused += 1
				retry = Rules.SPAWN_RETRY
	max_live = maxi(max_live, live_count())
	# 3. Pulses.
	var struck := 0
	if space != null and is_live():
		for slot in range(Rules.MAX_TOTEMS):
			if closed or not is_live():
				break
			if _active[slot] == 0 or not Rules.pulse_due(_age[slot], _pulses[slot]):
				continue
			_pulses[slot] += 1
			struck += _pulse(space, slot)
	# 4. One crackle for this step's chains.
	if struck > 0 and not closed:
		_play()
	_present(step)


func _present(step: float) -> void:
	# A chain of this very step may have ended the run (close() hid the view):
	# nothing is shown again afterwards.
	if closed or view == null or not is_instance_valid(view):
		return
	view.call("set_view_basis", _basis)
	for slot in range(Rules.MAX_TOTEMS):
		if _active[slot] != 0:
			view.call("show_totem", slot, _position[slot], _age[slot])
		else:
			view.call("hide_totem", slot)
	view.call("advance", step)


# ---------------------------------------------------------------- spawning --

func _plant_wave(space: PhysicsDirectSpaceState3D) -> int:
	# Plant up to totems_per_wave(rank) totems at distinct open spots (Rules
	# PLACEMENT). Returns how many were planted.
	var shapes_before := queries.shape_queries + 0
	var rays_before := queries.ray_queries
	var own_shapes := 0
	var want := mini(Rules.totems_per_wave(rank), _free_slots())
	if want <= 0:
		pool_full += 1
		return 0
	var center := player.global_position
	var eye := center + Vector3.UP * Rules.EYE_HEIGHT
	var spots: Array[Vector3] = []
	for direction in Rules.spawn_directions(Formation.side_axis(_basis)):
		if spots.size() >= want:
			break
		var probe := center + direction * Rules.SPAWN_DISTANCE
		var spaced := true
		for spot in spots:
			spaced = spaced and Vector2(spot.x - probe.x, spot.z - probe.z).length() >= Rules.MIN_SPACING
		if not spaced:
			continue
		spawn_probes += 1
		var ground: Variant = queries.ground_below(space, probe, center.y, Rules.FLOOR_TOLERANCE)
		if not (ground is Vector3):
			probes_no_floor += 1
			continue
		var floor_point: Vector3 = ground
		if not queries.line_clear(space, eye, floor_point + Vector3.UP * Rules.EYE_HEIGHT):
			probes_blocked += 1
			continue
		own_shapes += 1
		_clear_params.transform = Transform3D(Basis.IDENTITY, floor_point + Vector3.UP * (0.1 + _clear_shape.height * 0.5))
		if not space.intersect_shape(_clear_params, 1).is_empty():
			probes_crowded += 1
			continue
		spots.append(floor_point)
	for spot in spots:
		var slot := _free_slot()
		if slot < 0:
			break
		_active[slot] = 1
		_position[slot] = spot
		_age[slot] = 0.0
		_pulses[slot] = 0
		_serial[slot] = _next_serial
		_next_serial += 1
		totems_planted += 1
	max_wave_shapes = maxi(max_wave_shapes, queries.shape_queries - shapes_before + own_shapes)
	max_wave_rays = maxi(max_wave_rays, queries.ray_queries - rays_before)
	return spots.size()


func _free_slots() -> int:
	return Rules.MAX_TOTEMS - live_count()


func _free_slot() -> int:
	for slot in range(Rules.MAX_TOTEMS):
		if _active[slot] == 0:
			return slot
	return -1


func _retire(slot: int) -> void:
	if _active[slot] == 0:
		return
	_active[slot] = 0
	totems_retired += 1
	if view != null and is_instance_valid(view):
		view.call("hide_totem", slot)


# ------------------------------------------------------------------ chains --

func _pulse(space: PhysicsDirectSpaceState3D, slot: int) -> int:
	# ONE chain of one totem (see ONE STEP 3). Returns the struck targets.
	pulses += 1
	var shapes_before := queries.shape_queries
	var rays_before := queries.ray_queries
	var floor_point := _position[slot]
	var start := tip_of(floor_point)
	var center := floor_point
	var struck: Dictionary = {}
	var points: Array[Vector3] = [start]
	var targets: Array[int] = []
	var rays_left := Rules.LOS_RAY_BUDGET
	if view != null and is_instance_valid(view):
		view.call("discharge", slot)
	for hop in range(Rules.chain_targets(rank)):
		var radius := Rules.INITIAL_RANGE if hop == 0 else Rules.JUMP_RANGE
		var candidates := _candidates(space, center, radius, floor_point.y, struck)
		var pick: Dictionary = {}
		for candidate in candidates:
			if rays_left <= 0:
				los_budget_exhausted += 1
				break
			rays_left -= 1
			if queries.line_clear(space, start, candidate["aim"]):
				pick = candidate
				break
			los_blocked += 1
		if pick.is_empty():
			break
		var enemy: Node3D = pick["enemy"]
		var aim: Vector3 = pick["aim"]
		struck[int(pick["key"])] = true
		points.append(aim)
		targets.append(int(pick["key"]))
		links += 1
		if view != null and is_instance_valid(view):
			view.call("link", start, aim, _serial[slot] * 64 + _pulses[slot] * 4 + hop)
		_strike(enemy)
		if closed or not is_live():
			chains_stopped_by_result += 1
			break
		start = aim
		center = Vector3(aim.x, floor_point.y, aim.z)
	max_chain_shapes = maxi(max_chain_shapes, queries.shape_queries - shapes_before)
	max_chain_rays = maxi(max_chain_rays, queries.ray_queries - rays_before)
	max_chain_length = maxi(max_chain_length, targets.size())
	if targets.is_empty():
		dry_pulses += 1
	else:
		chains += 1
	_chain_log.append({"slot": slot, "serial": _serial[slot], "pulse": _pulses[slot] - 1, "clock": clock, "rank": rank,
		"points": points, "targets": targets})
	while _chain_log.size() > Rules.CHAIN_LOG:
		_chain_log.pop_front()
	return targets.size()


func _candidates(space: PhysicsDirectSpaceState3D, center: Vector3, radius: float, floor_y: float,
		struck: Dictionary) -> Array[Dictionary]:
	# ONE bounded query; the valid, not yet struck enemies within `radius`
	# (flat, centre distance) of `center`, nearest first.
	var result: Array[Dictionary] = []
	var found := queries.enemies_in_cylinder(space, center + Vector3.DOWN * 0.5, radius + 0.6, 3.0, Rules.CANDIDATE_BUDGET)
	for enemy in found:
		var key := enemy.get_instance_id()
		if struck.has(key):
			continue
		if not EffectQueries.usable_target(enemy, floor_y, Rules.MAX_VERTICAL_GAP):
			continue
		if not enemy.is_visible_in_tree():
			invisible_skipped += 1
			continue
		var flat := Vector2(enemy.global_position.x - center.x, enemy.global_position.z - center.z).length()
		if flat > radius:
			continue
		result.append({"enemy": enemy, "key": key, "distance": flat,
			"aim": enemy.global_position + Vector3.UP * Rules.AIM_HEIGHT})
	result.sort_custom(Rules.nearer)
	return result


func _strike(enemy: Node3D) -> void:
	hits_attempted += 1
	var at := enemy.global_position + Vector3.UP * Rules.AIM_HEIGHT
	var before := float(enemy.get("health")) if "health" in enemy else NAN
	var killed := bool(enemy.call("take_attributed_hit", Rules.DAMAGE, DamageSource.PASSIVE))
	var after := float(enemy.get("health")) if is_instance_valid(enemy) and "health" in enemy else NAN
	var accepted := killed or (is_finite(before) and is_finite(after) and after < before)
	if not accepted:
		hits_refused += 1
	else:
		hits_confirmed += 1
		damage_dealt += (before - after) if is_finite(before) and is_finite(after) else Rules.DAMAGE
		if killed:
			kills += 1
	if not closed and view != null and is_instance_valid(view):
		view.call("spark", at)


func _play() -> void:
	if sfx.is_valid():
		sfx_requests += 1
		sfx.call(Rules.CRACKLE_SFX, Rules.CRACKLE_SFX_PITCH)


# --------------------------------------------------------------- lifecycle --

func reset_transient() -> void:
	# AREA_TRAVEL: every totem and arc is dropped (the new area starts clear);
	# the rank and the spawn countdown stay (no free wave from travelling).
	transient_resets += 1
	for slot in range(Rules.MAX_TOTEMS):
		_active[slot] = 0
	retry = 0.0
	if view != null and is_instance_valid(view):
		view.call("clear")


func close() -> void:
	# RESULT / teardown: idempotent; nothing pulses, plants or draws afterwards.
	if closed:
		return
	closed = true
	closes += 1
	for slot in range(Rules.MAX_TOTEMS):
		_active[slot] = 0
	if view != null and is_instance_valid(view):
		view.call("clear")


func snapshot() -> Dictionary:
	return {"rank": rank, "closed": closed, "steps": steps, "clock": clock, "cooldown": cooldown, "retry": retry,
		"live": live_count(), "waves": waves, "waves_refused": waves_refused, "totems_planted": totems_planted,
		"totems_retired": totems_retired, "spawn_probes": spawn_probes, "probes_no_floor": probes_no_floor,
		"probes_blocked": probes_blocked, "probes_crowded": probes_crowded, "pool_full": pool_full, "pulses": pulses,
		"dry_pulses": dry_pulses, "chains": chains, "links": links, "hits_attempted": hits_attempted,
		"hits_confirmed": hits_confirmed, "hits_refused": hits_refused, "kills": kills, "damage": damage_dealt,
		"los_blocked": los_blocked, "los_budget_exhausted": los_budget_exhausted, "invisible_skipped": invisible_skipped,
		"chains_stopped_by_result": chains_stopped_by_result, "max_live": max_live,
		"max_chain_shapes": max_chain_shapes, "max_chain_rays": max_chain_rays, "max_wave_shapes": max_wave_shapes,
		"max_wave_rays": max_wave_rays, "max_chain_length": max_chain_length, "sfx_requests": sfx_requests,
		"transient_resets": transient_resets, "closes": closes}
