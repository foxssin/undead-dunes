extends Node

# ---------------------------------------------------------------------------
# DeathMarchController: the Necropolis DEATH MARCH of a Timed Survival
# timeline (TimedEventEntry.Kind.DEATH_MARCH; rules and data in
# TimedEventSchedule "Death March"). Created and driven only by the
# TimedEventController of a timeline that lists such an entry, so the Desert
# timelines never build one and never touch its RNG stream.
#
# LIFE OF ONE MARCH (all frames are PLAYING frames of the timeline; pause,
# modals, level-ups and the result freeze it, and the marchers' physics stops
# with the paused tree)
#   prepare   plan_formation() from the player's feet, then ONE all-or-nothing
#             SpawnDirector reservation (owner OWNER) of min(planned, free)
#             slots, at least march_min_marchers. Refused: the timeline waits
#             (bounded) and then skips the event visibly. A plan is re-made
#             only every REPLAN_SECONDS or when the player moved away.
#   WARNING   march_warning_seconds: the march bell tolls, the procession
#             standards stand on the arrival line beside the lane and the
#             escape lane is drawn on the floor (blinking); the timeline holds
#             ordinary arrivals (holds_arrivals).
#   MARCH     the ranks arrive (front rank first, SPAWNS_PER_FRAME per frame)
#             at their planned points, each re-checked on arrival (walls,
#             scenery, SPAWN_CLEARANCE from the player NOW; unsafe points are
#             skipped, unused reservation released) and walk straight along
#             the march direction (Enemy DEATH MARCH). The standards lead the
#             formation; the lane stays drawn. A marcher that reaches the end
#             line, or every marcher once the time limit (the planned sweep
#             plus TIME_SLACK) passes, RETIRES: removed without a death (no
#             kill, XP, drop or achievement). A genuine kill on the way is an
#             ordinary kill. The march ends when every marcher is gone.
#   cancel    a boss event, the finale, the result, an area change or the
#             controller leaving the tree retire every live marcher at once
#             and release the reservation and the visuals.
#
# FORMATION (plan_formation; pure apart from its own RNG stream)
#   For each side (from above = -Z, below = +Z, left = -X, right = +X) the
#   march runs along `direction` through the player's line: it starts
#   march_start_distance behind it (less near a wall, at least
#   MIN_START_DISTANCE, ranks included) and ends march_end_distance beyond
#   it (at least MIN_END_DISTANCE). Two adjacent files form the escape lane
#   (centre march_lane_min_offset..march_lane_max_offset to the side of the
#   player, its own path clear with LANE_MARGIN; chosen by the stream). Every
#   other file's WHOLE path must lie inside the walls and off every solid
#   footprint (PATH_MARGIN, sampled every PATH_STEP), otherwise that file
#   stays empty. The side with the most marchers wins (ties by the stream);
#   fewer than march_min_marchers anywhere = no plan.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")

enum State { IDLE, WARNING, MARCH }

const OWNER := &"death_march"
# Stamp on every marcher (the event id); nothing gameplay reads it.
const MARCH_META := &"death_march"
const SIDE_NONE := 0
const SIDE_ABOVE := 1
const SIDE_BELOW := 2
const SIDE_LEFT := 3
const SIDE_RIGHT := 4
const SIDES: Array[int] = [SIDE_ABOVE, SIDE_BELOW, SIDE_LEFT, SIDE_RIGHT]
const WALL_MARGIN := 1.5
const PATH_MARGIN := 0.9
const LANE_MARGIN := 1.0
const PATH_STEP := 1.5
const MIN_START_DISTANCE := 12.0
const MIN_END_DISTANCE := 8.0
const SPAWN_CLEARANCE := 6.0
const SPAWNS_PER_FRAME := 8
const END_SLACK := 0.4
const TIME_SLACK := 4.0
const REPLAN_SECONDS := 0.5
const REPLAN_DISTANCE := 3.0
const LANE_COLOR := Color(0.55, 1.0, 0.85, 0.34)
const MARK_COLOR := Color(0.72, 1.0, 0.9)
const MARK_HEIGHT := 2.1
const EPSILON := 0.0001

var schedule: TimedEventSchedule
var director: SpawnDirector
var player: Node3D
var clock: Callable
var bounds := Rect2()
var blocked: Array[Rect2] = []
var rng := RandomNumberGenerator.new()

var state: int = State.IDLE
var event_id: StringName = &""
var plan: Dictionary = {}
var warning_left: float = 0.0
var march_time: float = 0.0
var march_limit: float = 0.0
var _spawn_index: int = 0
var _prepared_id: StringName = &""
var _replan_left: float = 0.0
# instance id -> live marcher node of the running march
var _marchers: Dictionary = {}
var _lane: MeshInstance3D
var _lane_material: StandardMaterial3D
var _standards: Array[Node3D] = []
var _mark_mesh: SphereMesh
var _mark_material: StandardMaterial3D

# Diagnostics (tests and the inspector; gameplay never reads them).
var marches_started: int = 0
var marches_completed: int = 0
var marches_cancelled: int = 0
var marchers_spawned: int = 0
var marchers_skipped: int = 0
var marchers_retired: int = 0
var plans_failed: int = 0
var reservations_refused: int = 0
var last_side: int = SIDE_NONE
var last_cancel := &""
var last_reserved: int = 0


func setup(spawn_director: SpawnDirector, actor: Node3D, source: TimedEventSchedule, run_clock: Callable,
		seed_value: int = 0) -> void:
	director = spawn_director
	player = actor
	schedule = source.sanitized() if source != null else TimedEventSchedule.new().sanitized()
	clock = run_clock
	if seed_value != 0:
		rng.seed = seed_value * 7919 + 97
	else:
		rng.randomize()
	_build_visuals()


func set_area_context(area_bounds: Rect2, area_blocked: Array) -> void:
	bounds = area_bounds
	blocked.clear()
	for item: Variant in area_blocked:
		if item is Rect2:
			blocked.append(item)
	if state != State.IDLE:
		cancel(&"area")


func _exit_tree() -> void:
	# Restart, Title or reset: never leave a reservation behind.
	if director != null and is_instance_valid(director):
		director.release_slots(OWNER)


# ---------------------------------------------------------------- queries --

func is_running() -> bool:
	return state != State.IDLE


func is_marching() -> bool:
	return state == State.MARCH


func holds_arrivals() -> bool:
	# Ordinary arrivals pause for the whole warning and march.
	return state != State.IDLE


func live_marchers() -> Array[Node3D]:
	var result: Array[Node3D] = []
	for id: int in _marchers:
		var node: Variant = _marchers[id]
		if is_instance_valid(node) and (node as Node3D).is_inside_tree():
			result.append(node as Node3D)
	return result


func side() -> int:
	return int(plan.get("side", SIDE_NONE))


func lane_center_point() -> Vector3:
	# The world point of the escape lane on the player's line (planned march).
	if plan.is_empty():
		return Vector3.INF
	return (plan.anchor as Vector3) + (plan.lateral as Vector3) * float(plan.lane_offset)


func is_lane_visible() -> bool:
	return _lane != null and _lane.visible


func visible_standards() -> int:
	var count := 0
	for standard in _standards:
		if standard.visible:
			count += 1
	return count


func seconds_left() -> int:
	return maxi(1, ceili(warning_left - EPSILON)) if state == State.WARNING else 0


# ---------------------------------------------------------------- planning --

static func direction_of(which: int) -> Vector3:
	# The MARCH direction of a side (where the formation walks to).
	match which:
		SIDE_ABOVE:
			return Vector3(0.0, 0.0, 1.0)
		SIDE_BELOW:
			return Vector3(0.0, 0.0, -1.0)
		SIDE_LEFT:
			return Vector3(1.0, 0.0, 0.0)
		SIDE_RIGHT:
			return Vector3(-1.0, 0.0, 0.0)
	return Vector3.ZERO


func plan_formation(feet: Vector3) -> Dictionary:
	# See FORMATION. {} = no side fits.
	if schedule == null or not feet.is_finite():
		return {}
	var ties: Array[Dictionary] = []
	var best := 0
	for which in SIDES:
		var option := _plan_side(feet, which)
		if option.is_empty():
			continue
		var size := (option.points as Array).size()
		if size < schedule.march_min_marchers or size < best:
			continue
		if size > best:
			ties.clear()
			best = size
		ties.append(option)
	if ties.is_empty():
		return {}
	return ties[rng.randi_range(0, ties.size() - 1)] if ties.size() > 1 else ties[0]


func _plan_side(feet: Vector3, which: int) -> Dictionary:
	var dir := direction_of(which)
	var lateral := Vector3.UP.cross(dir)
	var spacing := schedule.march_file_spacing
	var depth := float(schedule.march_ranks - 1) * schedule.march_rank_gap
	var start := minf(schedule.march_start_distance, AreaBounds.distance_to_wall(bounds, feet, -dir) - WALL_MARGIN - depth)
	var end := minf(schedule.march_end_distance, AreaBounds.distance_to_wall(bounds, feet, dir) - WALL_MARGIN)
	if start < MIN_START_DISTANCE or end < MIN_END_DISTANCE:
		return {}
	var files := schedule.march_files
	var half := float(files - 1) * 0.5
	var lanes: Array[int] = []
	for k in range(files - 1):
		var center := (float(k) - half + 0.5) * spacing
		if absf(center) + EPSILON < schedule.march_lane_min_offset or absf(center) - EPSILON > schedule.march_lane_max_offset:
			continue
		if _path_clear(feet + lateral * center, dir, -(start + depth), end, LANE_MARGIN):
			lanes.append(k)
	if lanes.is_empty():
		return {}
	var lane := lanes[rng.randi_range(0, lanes.size() - 1)]
	var offsets: Array[float] = []
	for k in range(files):
		if k == lane or k == lane + 1:
			continue
		var offset := (float(k) - half) * spacing
		if _path_clear(feet + lateral * offset, dir, -(start + depth), end, PATH_MARGIN):
			offsets.append(offset)
	var points: Array[Vector3] = []
	for rank in range(schedule.march_ranks):
		for offset in offsets:
			points.append(feet + lateral * offset - dir * (start + float(rank) * schedule.march_rank_gap))
	return {"side": which, "direction": dir, "lateral": lateral, "anchor": feet, "start": start, "end": end,
		"depth": depth, "lane_offset": (float(lane) - half + 0.5) * spacing, "lane_width": spacing * 2.0,
		"files": offsets.size(), "points": points}


func _path_clear(origin: Vector3, dir: Vector3, from: float, to: float, margin: float) -> bool:
	# The whole straight path from `from` to `to` (metres along dir).
	var t := from
	while t < to:
		if not AreaBounds.is_placeable(bounds, blocked, origin + dir * t, margin):
			return false
		t += PATH_STEP
	return AreaBounds.is_placeable(bounds, blocked, origin + dir * to, margin)


func is_path_clear(origin: Vector3, dir: Vector3, from: float, to: float) -> bool:
	# Validation helper: the marcher rule of _path_clear.
	return _path_clear(origin, dir, from, to, PATH_MARGIN)


# ---------------------------------------------------------------- lifecycle --

func prepare(id: StringName, step: float) -> bool:
	# See LIFE OF ONE MARCH (prepare). True = planned and reserved: begin() now.
	if state != State.IDLE or director == null or schedule == null or schedule.march_enemy == null:
		return false
	var stale := plan.is_empty() or _prepared_id != id \
		or Vector2(_feet().x - (plan.anchor as Vector3).x, _feet().z - (plan.anchor as Vector3).z).length() > REPLAN_DISTANCE
	if stale:
		if _prepared_id == id:
			_replan_left -= step
			if _replan_left > 0.0:
				return false
		_prepared_id = id
		_replan_left = REPLAN_SECONDS
		plan = plan_formation(_feet())
		if plan.is_empty():
			plans_failed += 1
			return false
	var points: Array[Vector3] = plan.points
	var count := mini(points.size(), director.free_slots())
	if count < schedule.march_min_marchers or not director.reserve_slots(OWNER, count):
		reservations_refused += 1
		return false
	if count < points.size():
		# Front ranks first: a short reservation drops the rear ranks.
		var kept: Array[Vector3] = []
		kept.assign(points.slice(0, count))
		plan.points = kept
	last_reserved = count
	return true


func begin(id: StringName) -> bool:
	if state != State.IDLE or plan.is_empty() or director == null or director.reserved_slots(OWNER) <= 0:
		return false
	event_id = id
	state = State.WARNING
	warning_left = schedule.march_warning_seconds
	march_time = 0.0
	_spawn_index = 0
	_marchers.clear()
	marches_started += 1
	last_side = side()
	GameAudio.play_sfx(schedule.march_sound)
	_update_visuals()
	return true


func advance(step: float) -> void:
	# One PLAYING frame (TimedEventController, capped step).
	if not is_finite(step) or step < 0.0:
		return
	match state:
		State.WARNING:
			warning_left = maxf(0.0, warning_left - step)
			if warning_left <= 0.0:
				_begin_march()
			_update_visuals()
		State.MARCH:
			march_time += step
			_spawn_batch()
			_retire_arrived()
			if _spawn_index >= (plan.points as Array).size() and _marchers.is_empty():
				_finish()
				return
			_update_visuals()


func _begin_march() -> void:
	state = State.MARCH
	march_time = 0.0
	march_limit = (float(plan.start) + float(plan.depth) + float(plan.end)) / schedule.march_speed + TIME_SLACK
	GameAudio.play_sfx(schedule.march_sound)
	_spawn_batch()


func _spawn_batch() -> void:
	var points: Array = plan.points
	var budget := SPAWNS_PER_FRAME
	var now := float(clock.call()) if clock.is_valid() else 0.0
	var definition := schedule.march_enemy
	while budget > 0 and _spawn_index < points.size():
		var point: Vector3 = points[_spawn_index]
		_spawn_index += 1
		budget -= 1
		if not is_safe_arrival(point) or director.reserved_slots(OWNER) <= 0:
			marchers_skipped += 1
			continue
		var modifiers := {"reservation": OWNER, "provenance": DamageSource.PROVENANCE_REGULAR, "setup": _mark_marcher}
		if director.model != null:
			modifiers["health_multiplier"] = director.model.health_multiplier(now)
			modifiers["xp_reward"] = director.model.xp_for(definition.xp_reward, now, false)
		var enemy := director.spawn_definition(definition, modifiers, point)
		if enemy == null:
			marchers_skipped += 1
			continue
		_marchers[enemy.get_instance_id()] = enemy
		marchers_spawned += 1
	if _spawn_index >= points.size():
		director.release_slots(OWNER)


func is_safe_arrival(point: Vector3) -> bool:
	# Arrival rule: the planning rule (inside the walls and off solid scenery
	# by PATH_MARGIN) plus SPAWN_CLEARANCE away from the player right now.
	if not point.is_finite() or not AreaBounds.is_placeable(bounds, blocked, point, PATH_MARGIN):
		return false
	var feet := _feet()
	return Vector2(point.x - feet.x, point.z - feet.z).length() >= SPAWN_CLEARANCE


func _mark_marcher(enemy: Node3D) -> void:
	# Runs inside spawn_definition BEFORE the marcher is announced or added.
	enemy.set(&"march_active", true)
	enemy.set(&"march_velocity", (plan.direction as Vector3) * schedule.march_speed)
	enemy.set_meta(MARCH_META, event_id)
	var mark := MeshInstance3D.new()
	mark.name = "DeathMarchMark"
	mark.mesh = _mark_mesh
	mark.material_override = _mark_material
	mark.position.y = MARK_HEIGHT
	mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	enemy.add_child(mark)


func _retire_arrived() -> void:
	var dir: Vector3 = plan.direction
	var anchor: Vector3 = plan.anchor
	var end := float(plan.end)
	var overtime := march_time >= march_limit
	for id: int in _marchers.keys():
		var node: Variant = _marchers[id]
		if not is_instance_valid(node) or not (node as Node3D).is_inside_tree() or bool((node as Node3D).get(&"is_dead")):
			# Killed (its death runs on) or removed elsewhere (cleanup).
			_marchers.erase(id)
			continue
		var enemy := node as Node3D
		if overtime or (enemy.global_position - anchor).dot(dir) >= end - END_SLACK:
			_retire(enemy)
			_marchers.erase(id)


func _retire(enemy: Node3D) -> void:
	# Like distance cleanup: no defeated signal, no kill, XP or drop.
	var parent := enemy.get_parent()
	if parent != null:
		parent.remove_child(enemy)
	enemy.queue_free()
	marchers_retired += 1


func _finish() -> void:
	marches_completed += 1
	_release()


func cancel(reason: StringName) -> void:
	# See LIFE OF ONE MARCH (cancel). Also drops a prepared reservation.
	if state != State.IDLE:
		marches_cancelled += 1
		last_cancel = reason
	for enemy in live_marchers():
		if not bool(enemy.get(&"is_dead")):
			_retire(enemy)
	_marchers.clear()
	_release()


func _release() -> void:
	state = State.IDLE
	warning_left = 0.0
	plan = {}
	if director != null and is_instance_valid(director):
		director.release_slots(OWNER)
	_hide_visuals()


func _feet() -> Vector3:
	return player.global_position if is_instance_valid(player) else Vector3.ZERO


func snapshot() -> Dictionary:
	return {"state": state, "event": event_id, "side": side(), "planned": (plan.get("points", []) as Array).size(),
		"files": int(plan.get("files", 0)), "lane_offset": float(plan.get("lane_offset", 0.0)),
		"alive": live_marchers().size(), "started": marches_started, "completed": marches_completed,
		"cancelled": marches_cancelled, "spawned": marchers_spawned, "skipped": marchers_skipped,
		"retired": marchers_retired, "plans_failed": plans_failed, "refused": reservations_refused,
		"reserved": director.reserved_slots(OWNER) if director != null else 0, "last_cancel": last_cancel}


# ------------------------------------------------------------ presentation --

func _build_visuals() -> void:
	# Built once, reused by every march of the run.
	_lane_material = StandardMaterial3D.new()
	_lane_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_lane_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_lane_material.albedo_color = LANE_COLOR
	_lane = MeshInstance3D.new()
	_lane.name = "EscapeLane"
	_lane.mesh = BoxMesh.new()
	_lane.material_override = _lane_material
	_lane.top_level = true
	_lane.visible = false
	_lane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_lane)
	_mark_mesh = SphereMesh.new()
	_mark_mesh.radius = 0.16
	_mark_mesh.height = 0.32
	_mark_mesh.radial_segments = 8
	_mark_mesh.rings = 4
	_mark_material = StandardMaterial3D.new()
	_mark_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mark_material.albedo_color = MARK_COLOR
	if schedule != null and schedule.march_standard != null:
		for index in range(2):
			var node := schedule.march_standard.instantiate() as Node3D
			if node == null:
				break
			node.name = "MarchStandard%d" % index
			node.top_level = true
			node.visible = false
			add_child(node)
			_standards.append(node)


func _update_visuals() -> void:
	if plan.is_empty() or _lane == null:
		_hide_visuals()
		return
	var dir: Vector3 = plan.direction
	var lateral: Vector3 = plan.lateral
	var anchor: Vector3 = plan.anchor
	var start := float(plan.start)
	var end := float(plan.end)
	var lane_offset := float(plan.lane_offset)
	var length := start + end
	(_lane.mesh as BoxMesh).size = Vector3(float(plan.lane_width) * 0.6, 0.03, length)
	var middle := anchor + lateral * lane_offset + dir * ((end - start) * 0.5)
	middle.y = anchor.y + 0.04
	_lane.global_transform = Transform3D(Basis(lateral, Vector3.UP, dir), middle)
	_lane.visible = true
	var blink := state == State.WARNING and fmod(warning_left * 4.0, 1.0) < 0.5
	_lane_material.albedo_color.a = LANE_COLOR.a * (1.8 if blink else 1.0)
	# The standards: planted on the arrival line beside the lane during the
	# warning, then leading the front rank.
	var travelled := march_time * schedule.march_speed if state == State.MARCH else 0.0
	var head := minf(-start + travelled, end)
	var half_lane := float(plan.lane_width) * 0.5
	for index in range(_standards.size()):
		var flank := -1.0 if index == 0 else 1.0
		var at := anchor + lateral * (lane_offset + flank * half_lane) + dir * head
		at.y = anchor.y
		_standards[index].global_transform = Transform3D(Basis(lateral, Vector3.UP, dir), at)
		_standards[index].visible = true


func _hide_visuals() -> void:
	if _lane != null:
		_lane.visible = false
	for standard in _standards:
		standard.visible = false
