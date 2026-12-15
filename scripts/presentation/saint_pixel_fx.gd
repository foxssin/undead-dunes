extends Node3D

# ---------------------------------------------------------------------------
# SaintPixelFx: the bounded MIRROR LUNGE, REFLECTION and BURROW / EMERGE
# presentation of ONE Thirsting Saint (Saint pixel effects). Art: scripts/presentation/
# saint_pixel_art.gd. Presentation only: it never decides contact, damage,
# timing, targeting, relocation or slots, plays no sound and never draws from
# any RNG. The Weeping Pools belong to their hazard nodes (saint_pool_view.gd).
#
# OPT-IN (decided by the boss, see thirsting_saint.gd PIXEL PRESENTATION)
# Only a node whose script resource_path IS thirsting_saint.gd AND whose boss /
# enemy / definition ids are the Saint's builds this child. The Abomination,
# the Pursuer and every foreign identity never get one.
#
# OWNERSHIP AND LIFECYCLE
# A top_level child of the boss (identity transform: world space), freed with
# it (Restart / Title / scene change). The boss calls the API below only at
# REAL state transitions, from its windup visual update and from its own
# _after_move (PLAYING physics). clear() ends everything at once: real death,
# HIDDEN, NOTIFICATION_DISABLED (secured finale) and CombatController
# .clear_attack_presentation() (result, travel, finale) through GROUP.
#
# SLOTS (prewarmed in setup, never reallocated)
#   lane        the shared unit plane scaled by its NODE to the exact committed
#               rectangle, ONE private ShaderMaterial.
#   reflections MAX_REFLECTIONS anchor nodes ("Reflection0..3"). Each anchor
#               holds ONE ground spot (shared unit plane; the anchors share ONE
#               private spot material: one reach, one phase) and owns one
#               PILGRIM instance in the MultiMesh. An anchor is visible exactly
#               while its spot and pilgrim are drawn, so the boss's
#               get_reflection_count() counts what is really on screen.
#
# UPRIGHT RECORDS (one MultiMeshInstance3D = one draw call, only visible while
# something is drawn). Budgets (MAX_UPRIGHT = 13):
#   PILGRIM     4  (one per visible anchor, phase-driven from the boss clock)
#   AFTERIMAGE  6  (<= MARKS_PER_TRAVEL per sprint, spaced along the ACTUAL
#                  per-step displacement the boss reports: walls / player
#                  applied; every mark lies ON a real step segment, so nothing
#                  is drawn across a bend or through a wall)
#   SKID        1  (the REAL RECOVERY right after a lunge sprint)
#   SINK        1  (BURROW entry; follows the real body until HIDDEN)
#   RISE        1  (EMERGE entry: first arrival and every re-emergence)
# A full effect evicts its OLDEST record (counted in overflowed): only
# decoration is dropped, never the lane, a spot, a contact, a slot or a cue.
#
# CLOCK: advance(delta) from the boss's PLAYING physics step is the only clock
# for records and the lane's sprint frame (no tween, timer or shader TIME);
# pilgrim / spot frames are pure functions of the boss's state_time passed in
# set_reflection_stage(). Pause and modals freeze both; a long step shows the
# right later frame or ends a record (no catch-up).
# DEPTH: depth test stays ON. Relocation chips and the skid (near the body) are
# pushed along the camera back vector just past the capsule's front support
# (orthographic: no screen offset); every other instance keeps FRONT_MARGIN
# only and is depth-sorted honestly against bodies.
# CULLING: custom_aabb is the local box of every written quad (any world pos).
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/saint_pixel_art.gd")

const GROUP := &"saint_pixel_fx"
enum Effect { AFTERIMAGE, SKID, SINK, RISE }
const MAX_REFLECTIONS := 4
const AFTERIMAGE_BUDGET := 6
const SKID_BUDGET := 1
const SINK_BUDGET := 1
const RISE_BUDGET := 1
const MAX_UPRIGHT := MAX_REFLECTIONS + AFTERIMAGE_BUDGET + SKID_BUDGET + SINK_BUDGET + RISE_BUDGET
const MARKS_PER_TRAVEL := 6
const AFTERIMAGE_SPACING := 1.8
const FOOT_LIFT := 0.04
const SPOT_LIFT := 0.04
const FRONT_MARGIN := 0.08
const BODY_REACH_MARGIN := 0.4
const BOUNDS_MARGIN := 0.25
# Reflection stages (set_reflection_stage).
const STAGE_NONE := 0
const STAGE_EARLY := 1
const STAGE_STRIKE := 2
# STRIKE shares at which the pilgrim cracks / shatters / falls / is gone.
const SHATTER_FROM := 0.3
const SHARDS_FROM := 0.6
const GONE_FROM := 0.85


class Record:
	var effect: int = 0
	var age: float = 0.0
	var point := Vector3.ZERO
	var direction := Vector3.ZERO
	var follow := false
	var order: int = 0


# Test hooks (A/B with rendering detached): every call becomes a no-op;
# detach_new detaches every renderer built while it is set (the boss builds
# this node in its own _ready, before a test could reach it).
static var detach_new := false
var detached := false

var _owner_body: Node3D = null
var _body := Vector2.ZERO
var _lane: MeshInstance3D = null
var _lane_material: ShaderMaterial = null
var _lane_phase: int = Art.PHASE_HIDDEN
var _lane_progress: float = 0.0
var _lane_frame: int = 0
var _lane_age: float = 0.0
var _anchors: Array[Node3D] = []
var _spots: Array[MeshInstance3D] = []
var _anchor_facing: Array[Vector3] = []
var _spot_material: ShaderMaterial = null
var _spot_phase: int = Art.PHASE_HIDDEN
var _spot_frame: int = 0
var _spot_reach: float = 0.0
var _pilgrim_frame: int = -1
var _records: Array[Record] = []
var _travel_open := false
var _travel_total: float = 0.0
var _travel_marks: int = 0
var _view: MultiMeshInstance3D = null
var _clock: float = 0.0
var _order: int = 0
var _box_min := Vector3.ZERO
var _box_max := Vector3.ZERO
var _box_empty := true

# Diagnostics (tests / probes; gameplay never reads them).
var spawned := {}
var overflowed := {}
var peak_records: int = 0
var drawn_instances: int = 0
var pilgrims_drawn: int = 0
var clears: int = 0
var bounds_updates: int = 0
var lane_shows: int = 0
var commits: int = 0
# Charge tracking: remaining-path re-placements of a tracked lunge (move_lane).
var lane_moves: int = 0
var reflection_shows: int = 0
# The last few REAL sprint starts (x, z, dir x, dir z), bounded to 4 entries.
var travel_starts: Array[Vector4] = []


func setup(owner_body: Node3D) -> void:
	# Call once right after add_child (the boss's _ready).
	_owner_body = owner_body
	detached = detach_new
	top_level = true
	global_transform = Transform3D.IDENTITY
	name = "SaintPixelFx"
	add_to_group(GROUP)
	Art.prewarm()
	_body = _capsule_of(owner_body)
	for effect: int in [Effect.AFTERIMAGE, Effect.SKID, Effect.SINK, Effect.RISE]:
		spawned[effect] = 0
		overflowed[effect] = 0
	_lane = MeshInstance3D.new()
	_lane.name = "LungeLane"
	_lane.mesh = Art.ground_plane()
	_lane_material = Art.new_ground_material(Art.SHAPE_LANE, Art.LANE_PRIORITY)
	_lane.material_override = _lane_material
	_lane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_lane.visible = false
	add_child(_lane)
	_spot_material = Art.new_ground_material(Art.SHAPE_DISC, Art.SPOT_PRIORITY)
	for index in range(MAX_REFLECTIONS):
		var anchor := Node3D.new()
		anchor.name = "Reflection%d" % index
		anchor.visible = false
		add_child(anchor)
		var spot := MeshInstance3D.new()
		spot.name = "ReflectionSpot"
		spot.mesh = Art.ground_plane()
		spot.material_override = _spot_material
		spot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		spot.position = Vector3(0.0, SPOT_LIFT, 0.0)
		anchor.add_child(spot)
		_anchors.append(anchor)
		_spots.append(spot)
		_anchor_facing.append(Vector3.RIGHT)
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = Art.upright_quad()
	multimesh.instance_count = MAX_UPRIGHT
	multimesh.visible_instance_count = 0
	_view = MultiMeshInstance3D.new()
	_view.name = "SaintAtlasView"
	_view.multimesh = multimesh
	_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_view.custom_aabb = AABB(-Vector3.ONE * BOUNDS_MARGIN, Vector3.ONE * BOUNDS_MARGIN * 2.0)
	_view.visible = false
	add_child(_view)


static func budget_for(effect: int) -> int:
	match effect:
		Effect.AFTERIMAGE:
			return AFTERIMAGE_BUDGET
		Effect.SKID:
			return SKID_BUDGET
		Effect.SINK:
			return SINK_BUDGET
		Effect.RISE:
			return RISE_BUDGET
	return 0


static func kind_of(effect: int) -> int:
	match effect:
		Effect.SKID:
			return Art.Kind.SKID
		Effect.SINK:
			return Art.Kind.SINK
		Effect.RISE:
			return Art.Kind.RISE
	return Art.Kind.AFTERIMAGE


static func _capsule_of(node: Node3D) -> Vector2:
	if node == null:
		return Vector2.ZERO
	var shape_node := node.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape_node == null or not (shape_node.shape is CapsuleShape3D):
		return Vector2.ZERO
	var capsule := shape_node.shape as CapsuleShape3D
	return Vector2(capsule.radius, capsule.height)


# ------------------------------------------------------------------- lane --

func show_lane(start: Vector3, direction: Vector3, half_width: float, length: float, lift: float) -> void:
	# The EXACT committed rectangle (snapshotted start, continuous direction,
	# the boss's own half width and length), WARNING from the first STRIKE tick.
	if detached or _lane == null:
		return
	var flat := Vector3(direction.x, 0.0, direction.z)
	flat = flat.normalized() if flat.length_squared() > 0.000001 else Vector3.FORWARD
	var half := Art.lane_half_extent(half_width, length)
	var center := start + flat * (length * 0.5)
	_lane.global_transform = Transform3D(Art.lane_basis(flat, half), Vector3(center.x, start.y + lift, center.z))
	_lane_material.set_shader_parameter(&"half_size", half)
	_lane_material.set_shader_parameter(&"lane_half_width", half_width)
	_lane_material.set_shader_parameter(&"lane_length", length)
	_lane_progress = -1.0
	_lane_age = 0.0
	_set_lane_frame(0)
	_set_lane_phase(Art.PHASE_WARNING)
	set_lane_progress(0.0)
	_lane.visible = true
	lane_shows += 1


func move_lane(start: Vector3, direction: Vector3, half_width: float, length: float, lift: float) -> void:
	# Charge tracking: re-places a SHOWN lane on the REMAINING path
	# of a tracked lunge (start half a width behind the body's current centre,
	# the current heading, the remaining path + both rounded ends). Placement
	# and geometry only: phase, fill, glint frame, lane_shows and commits are
	# untouched, and a hidden lane stays hidden.
	if detached or _lane == null or _lane_phase == Art.PHASE_HIDDEN:
		return
	var flat := Vector3(direction.x, 0.0, direction.z)
	flat = flat.normalized() if flat.length_squared() > 0.000001 else Vector3.FORWARD
	var safe_length := maxf(length, 0.0) if is_finite(length) else 0.0
	var half := Art.lane_half_extent(half_width, safe_length)
	var center := start + flat * (safe_length * 0.5)
	_lane.global_transform = Transform3D(Art.lane_basis(flat, half), Vector3(center.x, start.y + lift, center.z))
	_lane_material.set_shader_parameter(&"half_size", half)
	_lane_material.set_shader_parameter(&"lane_half_width", half_width)
	_lane_material.set_shader_parameter(&"lane_length", safe_length)
	lane_moves += 1


func set_lane_progress(progress: float) -> void:
	if detached or _lane == null or _lane_phase != Art.PHASE_WARNING:
		return
	var value := clampf(progress, 0.0, 1.0) if is_finite(progress) else 1.0
	if value != _lane_progress:
		_lane_progress = value
		_lane_material.set_shader_parameter(&"progress", value)


func set_lane_committed() -> void:
	# The REAL sprint (ATTACK entry): the whole lane lit, glints stepping on.
	if detached or _lane == null or _lane_phase == Art.PHASE_HIDDEN:
		return
	_lane_age = 0.0
	_set_lane_frame(0)
	_set_lane_phase(Art.PHASE_LIVE)
	commits += 1


func hide_lane() -> void:
	if _lane == null:
		return
	_set_lane_phase(Art.PHASE_HIDDEN)
	_lane.visible = false


func _set_lane_phase(phase: int) -> void:
	_lane_phase = phase
	_lane_material.set_shader_parameter(&"phase", phase)


func _set_lane_frame(value: int) -> void:
	if value != _lane_frame or value == 0:
		_lane_frame = value
		_lane_material.set_shader_parameter(&"frame", value)


func lane_node() -> MeshInstance3D:
	return _lane


func lane_phase() -> int:
	return _lane_phase if _lane != null and _lane.visible else Art.PHASE_HIDDEN


# ------------------------------------------------------------ reflections --

func show_reflections(points: Array[Vector3], reach: float, boss_at: Vector3) -> void:
	# One anchor per COMMITTED point (the boss's strike_points): the spot is the
	# exact danger disc (reach = pool radius + contact margin, or the lane half
	# width at the lunge end) and the pilgrim faces the Saint.
	if detached or _spot_material == null:
		return
	_spot_reach = maxf(reach, 0.0)
	Art.set_disc(_spot_material, _spot_reach)
	var basis_value := Art.disc_basis(_spot_reach)
	for index in range(_anchors.size()):
		var anchor := _anchors[index]
		if index >= points.size():
			anchor.visible = false
			continue
		var point := points[index]
		anchor.global_transform = Transform3D(Basis.IDENTITY, point)
		_spots[index].transform = Transform3D(basis_value, Vector3(0.0, SPOT_LIFT, 0.0))
		var toward := Vector3(boss_at.x - point.x, 0.0, boss_at.z - point.z)
		_anchor_facing[index] = toward.normalized() if toward.length_squared() > 0.0001 else Vector3.RIGHT
		anchor.visible = true
	reflection_shows += 1
	_spot_phase = Art.PHASE_HIDDEN
	_pilgrim_frame = -1
	set_reflection_stage(STAGE_EARLY, 0.0, 1.0)


func set_reflection_stage(stage: int, elapsed: float, span: float) -> void:
	# Pure function of the boss clock: EARLY = seconds since the reflection
	# began, STRIKE = seconds since the strike tell began / its full length.
	if detached:
		return
	var seconds := maxf(elapsed, 0.0) if is_finite(elapsed) else 0.0
	var pilgrim := -1
	var phase := Art.PHASE_HIDDEN
	var spot_frame := 0
	if stage == STAGE_EARLY:
		var steps := floori(seconds / Art.FRAME)
		pilgrim = Art.PILGRIM_RISE + steps if steps < Art.RISE_STEPS \
			else Art.PILGRIM_STAND + (floori(float(steps - Art.RISE_STEPS) / 2.0) % 2)
		phase = Art.PHASE_REFLECTION
		spot_frame = floori(float(steps) / 2.0) % 2
	elif stage == STAGE_STRIKE:
		var share := seconds / maxf(span, 0.001)
		if share < SHATTER_FROM:
			pilgrim = Art.PILGRIM_CRACKED
		elif share < SHARDS_FROM:
			pilgrim = Art.PILGRIM_SHATTER
		elif share < GONE_FROM:
			pilgrim = Art.PILGRIM_SHARDS
		phase = Art.PHASE_HANDOVER
	if phase != _spot_phase:
		_spot_phase = phase
		_spot_material.set_shader_parameter(&"phase", phase)
	if spot_frame != _spot_frame:
		_spot_frame = spot_frame
		_spot_material.set_shader_parameter(&"frame", spot_frame)
	if pilgrim != _pilgrim_frame:
		_pilgrim_frame = pilgrim
		_sync()


func hide_reflections() -> void:
	for anchor in _anchors:
		anchor.visible = false
	_pilgrim_frame = -1
	if _spot_material != null and _spot_phase != Art.PHASE_HIDDEN:
		_spot_phase = Art.PHASE_HIDDEN
		_spot_material.set_shader_parameter(&"phase", Art.PHASE_HIDDEN)
	_sync()


func reflection_anchors() -> Array[Node3D]:
	return _anchors


func spot_nodes() -> Array[MeshInstance3D]:
	return _spots


func visible_reflections() -> int:
	var count := 0
	for anchor in _anchors:
		if anchor.visible:
			count += 1
	return count


# ---------------------------------------------------------------- upright --

func spawn_effect(effect: int, point: Vector3, direction: Vector3 = Vector3.ZERO, follow_owner: bool = false) -> bool:
	# One accent at a REAL event (boss transition or actual travel).
	if detached or budget_for(effect) <= 0:
		return false
	var record := Record.new()
	record.effect = effect
	record.point = point
	record.direction = direction
	record.follow = follow_owner
	var same := 0
	var oldest := -1
	for index in range(_records.size()):
		if _records[index].effect != effect:
			continue
		same += 1
		if oldest < 0 or _records[index].order < _records[oldest].order:
			oldest = index
	if same >= budget_for(effect) and oldest >= 0:
		_records.remove_at(oldest)
		overflowed[effect] = int(overflowed.get(effect, 0)) + 1
	_order += 1
	record.order = _order
	_records.append(record)
	spawned[effect] = int(spawned.get(effect, 0)) + 1
	peak_records = maxi(peak_records, _records.size())
	return true


func begin_travel(start: Vector3, direction: Vector3) -> void:
	# The REAL lunge ATTACK entry: afterimage marks restart from zero.
	if detached:
		return
	_travel_open = true
	_travel_total = 0.0
	_travel_marks = 0
	travel_starts.append(Vector4(start.x, start.z, direction.x, direction.z))
	if travel_starts.size() > 4:
		travel_starts.remove_at(0)


func end_travel() -> void:
	_travel_open = false


func note_travel(from: Vector3, to: Vector3) -> void:
	# One ACTUAL per-step displacement of the boss (after move_and_slide). The
	# afterimages lie ON this segment (no chord), facing the real motion.
	if detached or not _travel_open:
		return
	var step := Vector3(to.x - from.x, 0.0, to.z - from.z)
	var length := step.length()
	if not is_finite(length) or length < 0.000001:
		return
	while _travel_marks < MARKS_PER_TRAVEL and _travel_total + length >= AFTERIMAGE_SPACING * (float(_travel_marks) + 0.5):
		var along := AFTERIMAGE_SPACING * (float(_travel_marks) + 0.5) - _travel_total
		spawn_effect(Effect.AFTERIMAGE, from.lerp(to, clampf(along / length, 0.0, 1.0)), step)
		_travel_marks += 1
	_travel_total += length


func spawn_skid(point: Vector3, direction: Vector3) -> void:
	# The REAL RECOVERY right after a lunge sprint (end point, no damage cue).
	if detached:
		return
	spawn_effect(Effect.SKID, point, direction)
	_sync()


func travel_marks() -> int:
	return _travel_marks


func travel_open() -> bool:
	return _travel_open


func travel_total() -> float:
	return _travel_total


func begin_burrow() -> void:
	# REAL BURROW entry (relocation, never a tunnelling lunge): every lunge mark
	# ends; the sinking sand follows the body (standing still) until HIDDEN.
	if detached:
		return
	hide_lane()
	_travel_open = false
	_records.clear()
	if _owner_body != null and is_instance_valid(_owner_body):
		spawn_effect(Effect.SINK, _owner_body.global_position, Vector3.ZERO, true)
	_sync()


func begin_emerge() -> void:
	# REAL EMERGE entry (first arrival or emerge_at): the rising ripple.
	if detached:
		return
	if _owner_body != null and is_instance_valid(_owner_body):
		spawn_effect(Effect.RISE, _owner_body.global_position, Vector3.ZERO, true)
	_sync()


# ------------------------------------------------------------------ clock --

func advance(delta: float) -> void:
	# One PLAYING physics step of the boss (see CLOCK).
	if detached:
		return
	var step_seconds := delta if is_finite(delta) and delta > 0.0 else 0.0
	_clock += step_seconds
	if _lane_phase == Art.PHASE_LIVE:
		_lane_age += step_seconds
		_set_lane_frame(floori(_lane_age / Art.FRAME) % Art.LANE_FRAMES)
	for index in range(_records.size() - 1, -1, -1):
		var record := _records[index]
		record.age += step_seconds
		if Art.frame_at(kind_of(record.effect), record.age) < 0:
			_records.remove_at(index)
	if not _records.is_empty() or drawn_instances > 0:
		_sync()


func clear() -> void:
	# Death, HIDDEN, disable (secured finale), result, travel: all ends now.
	hide_lane()
	_records.clear()
	_travel_open = false
	clears += 1
	hide_reflections()


func refresh() -> void:
	_sync()


func clock() -> float:
	return _clock


func _notification(what: int) -> void:
	# PROCESS_MODE_DISABLED on the boss (secured finale) propagates here.
	if what == NOTIFICATION_DISABLED:
		clear()


# ------------------------------------------------------------------- draw --

func _sync() -> void:
	if _view == null:
		return
	var multimesh := _view.multimesh
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null or detached:
		multimesh.visible_instance_count = 0
		drawn_instances = 0
		pilgrims_drawn = 0
		_view.visible = false
		return
	var facing := camera.global_basis.orthonormalized()
	var right := facing.x
	var up := facing.y
	var back := facing.z
	var nudge := _clearance(back)
	var owner_alive := _owner_body != null and is_instance_valid(_owner_body)
	var owner_at := _owner_body.global_position if owner_alive else Vector3.ZERO
	var world_to_view := _view.global_transform.affine_inverse()
	var index := 0
	var pilgrims := 0
	_box_empty = true
	if _pilgrim_frame >= 0:
		for anchor_index in range(_anchors.size()):
			var anchor := _anchors[anchor_index]
			if not anchor.visible:
				continue
			var variant := Art.facing_variant(_anchor_facing[anchor_index], right)
			var before := index
			index = _write(multimesh, index, Art.cell(Art.Kind.PILGRIM, variant, _pilgrim_frame),
				anchor.global_position + Vector3.UP * FOOT_LIFT, right, up, back, FRONT_MARGIN, world_to_view)
			if index > before:
				pilgrims += 1
	for record in _records:
		var kind := kind_of(record.effect)
		var frame_index := Art.frame_at(kind, record.age)
		if frame_index < 0:
			continue
		var point := owner_at if record.follow and owner_alive else record.point
		var variant := Art.facing_variant(record.direction, right) if kind == Art.Kind.AFTERIMAGE else 0
		var near_body := record.effect != Effect.AFTERIMAGE
		index = _write(multimesh, index, Art.cell(kind, variant, frame_index), point + Vector3.UP * FOOT_LIFT, right, up, back,
			nudge if near_body else FRONT_MARGIN, world_to_view)
	multimesh.visible_instance_count = index
	drawn_instances = index
	pilgrims_drawn = pilgrims
	_view.visible = index > 0
	_apply_bounds()


func _clearance(back: Vector3) -> float:
	# Distance along the camera back vector from a foot anchor on the boss's
	# capsule axis to that capsule's front support plane, plus FRONT_MARGIN.
	if _body.x <= 0.0 or _body.y <= 0.0:
		return FRONT_MARGIN
	var radius := minf(_body.x, _body.y * 0.5)
	var low := (radius - FOOT_LIFT) * back.y
	var high := (_body.y - radius - FOOT_LIFT) * back.y
	return maxf(low, high) + radius * back.length() + FRONT_MARGIN


func _write(multimesh: MultiMesh, index: int, entry: Array, point: Vector3, right: Vector3, up: Vector3, back: Vector3,
		nudge: float, world_to_view: Transform3D) -> int:
	# entry = [Rect2i atlas rect, Vector2 pivot, Rect2 uv]: 0.055 m per texel,
	# the pivot texel on `point`, stored in the view's LOCAL space.
	if index >= multimesh.instance_count or entry.size() < 3:
		return index
	var rect: Rect2i = entry[0]
	var pivot: Vector2 = entry[1]
	var uv: Rect2 = entry[2]
	var width := float(rect.size.x) * Art.PIXEL_SIZE
	var height := float(rect.size.y) * Art.PIXEL_SIZE
	var center := point + right * ((float(rect.size.x) * 0.5 - pivot.x) * Art.PIXEL_SIZE) \
		+ up * ((pivot.y - float(rect.size.y) * 0.5) * Art.PIXEL_SIZE) + back * nudge
	var placed := world_to_view * Transform3D(Basis(right * width, up * height, back), center)
	multimesh.set_instance_transform(index, placed)
	multimesh.set_instance_custom_data(index, Color(uv.position.x, uv.position.y, uv.size.x, uv.size.y))
	var extent := (placed.basis.x * 0.5).abs() + (placed.basis.y * 0.5).abs()
	var low := placed.origin - extent
	var high := placed.origin + extent
	if _box_empty:
		_box_min = low
		_box_max = high
		_box_empty = false
	else:
		_box_min = _box_min.min(low)
		_box_max = _box_max.max(high)
	return index + 1


func _apply_bounds() -> void:
	if _box_empty or not _box_min.is_finite() or not _box_max.is_finite():
		return
	var box := AABB(_box_min, _box_max - _box_min).grow(BOUNDS_MARGIN)
	if box != _view.custom_aabb:
		_view.custom_aabb = box
		bounds_updates += 1


# ------------------------------------------------------------ diagnostics --

func view_node() -> MultiMeshInstance3D:
	return _view


func live_count(effect: int = -1) -> int:
	if effect < 0:
		return _records.size()
	var count := 0
	for record in _records:
		if record.effect == effect:
			count += 1
	return count


func records() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for record in _records:
		result.append({"effect": record.effect, "age": record.age, "point": record.point, "direction": record.direction,
			"follow": record.follow, "order": record.order, "frame": Art.frame_at(kind_of(record.effect), record.age)})
	return result


func lane_state() -> Dictionary:
	# Plain copies of what the lane material REALLY holds.
	if _lane == null:
		return {}
	return {"visible": _lane.visible, "phase": int(_lane_material.get_shader_parameter(&"phase")),
		"frame": int(_lane_material.get_shader_parameter(&"frame")),
		"progress": float(_lane_material.get_shader_parameter(&"progress")),
		"half_width": float(_lane_material.get_shader_parameter(&"lane_half_width")),
		"length": float(_lane_material.get_shader_parameter(&"lane_length")),
		"half_size": _lane_material.get_shader_parameter(&"half_size"), "transform": _lane.global_transform}


func spot_state() -> Dictionary:
	# Plain copies of what the shared spot material REALLY holds.
	if _spot_material == null:
		return {}
	var points: Array[Vector3] = []
	for anchor in _anchors:
		if anchor.visible:
			points.append(anchor.global_position)
	return {"phase": int(_spot_material.get_shader_parameter(&"phase")),
		"frame": int(_spot_material.get_shader_parameter(&"frame")),
		"reach": float(_spot_material.get_shader_parameter(&"reach")),
		"half_size": _spot_material.get_shader_parameter(&"half_size"), "points": points,
		"pilgrim_frame": _pilgrim_frame, "pilgrims_drawn": pilgrims_drawn}


func snapshot() -> Dictionary:
	return {"records": _records.size(), "spawned": spawned.duplicate(), "overflowed": overflowed.duplicate(),
		"lane_phase": lane_phase(), "travel_marks": _travel_marks, "travel_open": _travel_open,
		"peak_records": peak_records, "drawn": drawn_instances, "pilgrims": pilgrims_drawn, "clears": clears,
		"lane_shows": lane_shows, "commits": commits, "reflections": visible_reflections(),
		"reflection_shows": reflection_shows, "spot_phase": _spot_phase}
