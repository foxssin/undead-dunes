extends Node3D

# ---------------------------------------------------------------------------
# AbominationPixelFx: the bounded CHARGE and BURROW/EMERGE presentation of ONE
# Dune Abomination (Abomination pixel effects). Art: scripts/presentation/abomination_pixel_art
# .gd. Presentation only: it never decides contact, damage, timing, targeting,
# relocation or slots, plays no sound and never draws from any RNG.
#
# OPT-IN (decided by the boss, see dune_abomination.gd PIXEL PRESENTATION)
# Only a node whose script resource_path IS dune_abomination.gd AND whose
# boss / enemy / definition ids are the Abomination's builds this child; the
# Thirsting Saint and the Gravebound Pursuer (they EXTEND that script) keep the
# original box lane and every marker. Stage 1 and escalated bosses both opt in.
#
# OWNERSHIP AND LIFECYCLE
# A top_level child of the boss (identity transform: world space), freed with
# it (Restart / Title / scene change). The boss calls the API below only at
# REAL state transitions and from its own _after_move (PLAYING physics).
# clear() ends everything at once: real death, BURROW (the charge marks end),
# HIDDEN, NOTIFICATION_DISABLED (secured finale) and CombatController
# .clear_attack_presentation() (result, travel, finale) through GROUP.
#
# GROUND SLOT (prewarmed in setup, never reallocated)
#   lane  the shared unit plane scaled by its NODE to the exact committed
#         rectangle (+ the cell cover), ONE private ShaderMaterial (phase /
#         progress / geometry are per instance). No cache per width/length/yaw.
#
# UPRIGHT RECORDS (one MultiMeshInstance3D = one draw call, only visible while
# something is drawn). Budgets (MAX_UPRIGHT = 13):
#   PUFF   10  (<= MARKS_PER_TRAVEL per sprint, spaced along the ACTUAL
#              per-step displacement the boss reports: walls/player applied)
#   STOMP   1  (the REAL ATTACK entry of a charge)
#   SINK    1  (BURROW entry; follows the real body position until HIDDEN)
#   RISE    1  (EMERGE entry, first arrival and every re-emergence)
# A full effect evicts its OLDEST record (counted in overflowed): only
# decoration is dropped, never the lane, a contact, a slot or a cue.
#
# CLOCK: advance(delta) from the boss's PLAYING physics step is the only clock
# (no tween, timer or shader TIME); pause and modals freeze it; a long step
# shows the right later frame or ends a record (no catch-up). The lane's sprint
# frame comes from the same clock.
# DEPTH: charge records near the boss's capsule (the stomp, a fresh puff still
# under the body) are pushed along the camera back vector just past the
# capsule's front support (orthographic: no screen offset) so they read in
# front of the huge body; puffs the boss has left behind keep FRONT_MARGIN only
# and are depth-sorted honestly against every other body. SINK / RISE
# (relocation chips) always keep FRONT_MARGIN only, at their world ground
# anchor: the clearance pushed them past the boss front plane and over an
# unrelated player on the emergence point. The rising body may now hide chips
# while it emerges; that is intended (see depth_nudge).
# CULLING: custom_aabb is the local box of every written quad (any world pos).
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/abomination_pixel_art.gd")

const GROUP := &"abomination_pixel_fx"
enum Effect { PUFF, STOMP, SINK, RISE }
const PUFF_BUDGET := 10
const STOMP_BUDGET := 1
const SINK_BUDGET := 1
const RISE_BUDGET := 1
const MAX_UPRIGHT := PUFF_BUDGET + STOMP_BUDGET + SINK_BUDGET + RISE_BUDGET
const MARKS_PER_TRAVEL := 10
const PUFF_SPACING := 1.4
const FOOT_LIFT := 0.04
const FRONT_MARGIN := 0.08
const BODY_REACH_MARGIN := 0.4
const BOUNDS_MARGIN := 0.25


class Record:
	var effect: int = 0
	var age: float = 0.0
	var point := Vector3.ZERO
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
var clears: int = 0
var bounds_updates: int = 0
var lane_shows: int = 0
var commits: int = 0
# Charge tracking: remaining-path re-placements of a tracked charge (move_lane).
var lane_moves: int = 0


func setup(owner_body: Node3D) -> void:
	# Call once right after add_child (the boss's _ready).
	_owner_body = owner_body
	detached = detach_new
	top_level = true
	global_transform = Transform3D.IDENTITY
	name = "AbominationPixelFx"
	add_to_group(GROUP)
	Art.prewarm()
	_body = _capsule_of(owner_body)
	for effect: int in [Effect.PUFF, Effect.STOMP, Effect.SINK, Effect.RISE]:
		spawned[effect] = 0
		overflowed[effect] = 0
	_lane = MeshInstance3D.new()
	_lane.name = "ChargeLane"
	_lane.mesh = Art.ground_plane()
	_lane_material = Art.new_ground_material(Art.SHAPE_LANE)
	_lane.material_override = _lane_material
	_lane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_lane.visible = false
	add_child(_lane)
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = Art.upright_quad()
	multimesh.instance_count = MAX_UPRIGHT
	multimesh.visible_instance_count = 0
	_view = MultiMeshInstance3D.new()
	_view.name = "AbominationAtlasView"
	_view.multimesh = multimesh
	_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_view.custom_aabb = AABB(-Vector3.ONE * BOUNDS_MARGIN, Vector3.ONE * BOUNDS_MARGIN * 2.0)
	_view.visible = false
	add_child(_view)


static func budget_for(effect: int) -> int:
	match effect:
		Effect.PUFF:
			return PUFF_BUDGET
		Effect.STOMP:
			return STOMP_BUDGET
		Effect.SINK:
			return SINK_BUDGET
		Effect.RISE:
			return RISE_BUDGET
	return 0


static func kind_of(effect: int) -> int:
	match effect:
		Effect.STOMP:
			return Art.Kind.STOMP
		Effect.SINK:
			return Art.Kind.SINK
		Effect.RISE:
			return Art.Kind.RISE
	return Art.Kind.PUFF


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
	# the boss's own half width and length), WARNING from its first frame.
	if detached or _lane == null:
		return
	var flat := Vector3(direction.x, 0.0, direction.z)
	flat = flat.normalized() if flat.length_squared() > 0.000001 else Vector3.FORWARD
	var half := Art.lane_half_extent(half_width, length)
	var center := start + flat * (length * 0.5)
	_lane.global_transform = Transform3D(Art.lane_basis(flat, half), Vector3(center.x, start.y + lift, center.z))
	_lane_material.set_shader_parameter(&"half_size", half)
	_lane_material.set_shader_parameter(&"plane_center", Vector2.ZERO)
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
	# of a tracked charge (start half a width behind the body's current
	# centre, the current heading, the remaining path + both rounded ends).
	# Placement and geometry only: phase, fill, furrow frame, lane_shows and
	# commits are untouched, and a hidden lane stays hidden.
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
	# The REAL sprint: the full lane lit, furrows stepping forward.
	if detached or _lane == null or _lane_phase == Art.PHASE_HIDDEN:
		return
	_lane_age = 0.0
	_set_lane_frame(0)
	_set_lane_phase(Art.PHASE_COMMITTED)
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


# ---------------------------------------------------------------- upright --

func spawn_effect(effect: int, point: Vector3, follow_owner: bool = false) -> bool:
	# One accent at a REAL event (boss transition or actual travel).
	if detached or budget_for(effect) <= 0:
		return false
	var record := Record.new()
	record.effect = effect
	record.point = point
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


func begin_travel(start: Vector3) -> void:
	# The REAL charge ATTACK entry: marks restart from zero, one stomp accent.
	if detached:
		return
	_travel_open = true
	_travel_total = 0.0
	_travel_marks = 0
	spawn_effect(Effect.STOMP, start)


func end_travel() -> void:
	_travel_open = false


func note_travel(from: Vector3, to: Vector3) -> void:
	# One ACTUAL per-step displacement of the boss (after move_and_slide).
	if detached or not _travel_open:
		return
	var step := Vector3(to.x - from.x, 0.0, to.z - from.z)
	var length := step.length()
	if not is_finite(length) or length < 0.000001:
		return
	while _travel_marks < MARKS_PER_TRAVEL and _travel_total + length >= PUFF_SPACING * (float(_travel_marks) + 0.5):
		var along := PUFF_SPACING * (float(_travel_marks) + 0.5) - _travel_total
		spawn_effect(Effect.PUFF, from.lerp(to, clampf(along / length, 0.0, 1.0)))
		_travel_marks += 1
	_travel_total += length


func travel_marks() -> int:
	return _travel_marks


func travel_open() -> bool:
	return _travel_open


func begin_burrow() -> void:
	# REAL BURROW entry: every charge mark ends; the sinking chips follow the
	# body (which stands still) until HIDDEN clears them.
	if detached:
		return
	hide_lane()
	_travel_open = false
	_records.clear()
	if _owner_body != null and is_instance_valid(_owner_body):
		spawn_effect(Effect.SINK, _owner_body.global_position, true)
	_sync()


func begin_emerge() -> void:
	# REAL EMERGE entry (first arrival or emerge_at): ascending chips.
	if detached:
		return
	if _owner_body != null and is_instance_valid(_owner_body):
		spawn_effect(Effect.RISE, _owner_body.global_position, true)
	_sync()


# ------------------------------------------------------------------ clock --

func advance(delta: float) -> void:
	# One PLAYING physics step of the boss (see CLOCK).
	if detached:
		return
	var step_seconds := delta if is_finite(delta) and delta > 0.0 else 0.0
	_clock += step_seconds
	if _lane_phase == Art.PHASE_COMMITTED:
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
	_sync()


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
		_view.visible = false
		return
	var facing := camera.global_basis.orthonormalized()
	var right := facing.x
	var up := facing.y
	var back := facing.z
	var nudge := _clearance(back)
	var owner_alive := _owner_body != null and is_instance_valid(_owner_body)
	var owner_at := _owner_body.global_position if owner_alive else Vector3.ZERO
	var reach := _body.x + BODY_REACH_MARGIN
	var world_to_view := _view.global_transform.affine_inverse()
	var index := 0
	_box_empty = true
	for record in _records:
		var kind := kind_of(record.effect)
		var frame_index := Art.frame_at(kind, record.age)
		if frame_index < 0:
			continue
		var point := owner_at if record.follow and owner_alive else record.point
		var near_body := owner_alive and Vector2(point.x - owner_at.x, point.z - owner_at.z).length() <= reach
		index = _write(multimesh, index, Art.cell(kind, 0, frame_index), point + Vector3.UP * FOOT_LIFT, right, up, back,
			depth_nudge(record.effect, near_body, nudge), world_to_view)
	multimesh.visible_instance_count = index
	drawn_instances = index
	_view.visible = index > 0
	_apply_bounds()


static func depth_nudge(effect: int, near_body: bool, clearance: float) -> float:
	# Camera-back push of one record. Only charge PUFF / STOMP near the capsule
	# keep the capsule clearance. SINK / RISE sit at NATURAL ground depth
	# (FRONT_MARGIN): the clearance would carry them past the huge boss front
	# plane and so in front of an unrelated player standing on the emergence
	# point. Natural depth lets the rising body honestly hide chips as it
	# emerges, which is intentionally preferable to painting them over others.
	if effect == Effect.SINK or effect == Effect.RISE:
		return FRONT_MARGIN
	return clearance if near_body else FRONT_MARGIN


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
		result.append({"effect": record.effect, "age": record.age, "point": record.point, "follow": record.follow,
			"order": record.order, "frame": Art.frame_at(kind_of(record.effect), record.age)})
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


func snapshot() -> Dictionary:
	return {"records": _records.size(), "spawned": spawned.duplicate(), "overflowed": overflowed.duplicate(),
		"lane_phase": lane_phase(), "travel_marks": _travel_marks, "travel_open": _travel_open,
		"peak_records": peak_records, "drawn": drawn_instances, "clears": clears, "lane_shows": lane_shows,
		"commits": commits}
