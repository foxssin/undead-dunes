extends Node3D

# ---------------------------------------------------------------------------
# EnemySpecialistPixelFx: the bounded attack presentation of ONE Infected
# Jackal, Carrion Vulture or Burrowing Scorpion (specialist pixel effects). Art:
# scripts/presentation/enemy_specialist_pixel_art.gd. Presentation only: it
# never decides contact, damage, timing, budgets or slots, plays no sound and
# never draws from any RNG (gameplay or global).
#
# OWNERSHIP AND LIFECYCLE
# A child of its enemy (top_level, identity transform: world space), so every
# despawn, cap replacement, travel clean-up, Restart and Title frees it with
# the enemy. Its owner calls the API below ONLY at real state transitions and
# from its own _after_move (PLAYING physics). clear() hides everything at once:
# the owner's real death, NOTIFICATION_DISABLED (the secured finale freezes
# enemies with PROCESS_MODE_DISABLED) and CombatController
# .clear_attack_presentation() (result, travel, finale) through GROUP.
#
# GROUND SLOTS (prewarmed in setup, never reallocated)
#   lane    Jackal (STYLE_JACKAL_LANE) / Vulture approach (STYLE_VULTURE_LANE)
#   circle  Vulture / Scorpion strike circle
# Each slot: one MeshInstance3D on the shared unit plane, scaled by its node to
# the exact committed geometry (+ the cover margin), and ONE private
# ShaderMaterial (phase / progress / geometry are per instance).
#
# UPRIGHT RECORDS (one MultiMeshInstance3D = one draw call per enemy, only
# visible while something is drawn). Budgets per family (MAX_UPRIGHT):
#   Jackal    SCRATCH 8            (<= MARKS_PER_TRAVEL per charge)
#   Vulture   BURST 1
#   Scorpion  PEBBLE 8, CHIPS 1, STING 1, plus the live MOUND glyph
# A full effect evicts its OLDEST record (counted in overflowed): only
# decoration is dropped, never a ground warning, slot, contact or cue.
# Travel marks are spaced along the ACTUAL per-step displacement the owner
# reports (walls applied, no chord across a bend longer than one physics step).
#
# CLOCK: advance(delta) from the owner's PLAYING physics step is the only
# clock (no tween, timer or shader TIME); pause and modals freeze it; a long
# step shows the right later frame or ends the effect (no catch-up). The
# instance buffer is written at the end of advance(), so a paused frame shows
# the frozen state. BODY CLEARANCE: accents anchored on the owner's axis are
# pushed along the camera back vector just past the owner's capsule front
# support (orthographic camera: never moves on screen). Anchored EVENT accents
# (CHIPS, STING, SCRATCH, BURST) sit ACCENT_LAYER further toward the camera
# than the live MOUND glyph: at EMERGE the chips share the mound's anchor and
# were coplanar with it (an equal-depth tie the later-written mound won, so
# the frame-0 crack and chips were hidden inside the mound); now the chips
# always read in front of it. Same anchor, same screen position, no budget
# change. CULLING: custom_aabb is the exact local box of every written quad
# (any world position).
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/enemy_specialist_pixel_art.gd")

const GROUP := &"enemy_specialist_pixel_fx"
const SCRATCH_BUDGET := 8
const BURST_BUDGET := 1
const PEBBLE_BUDGET := 8
const CHIPS_BUDGET := 1
const STING_BUDGET := 1
const MARKS_PER_TRAVEL := 8
const JACKAL_SPACING := 1.2
const SCORPION_SPACING := 1.0
const FOOT_LIFT := 0.04
const FRONT_MARGIN := 0.08
# Depth layer of anchored event accents in front of the mound (metres along
# the camera back vector; orthographic: no screen offset).
const ACCENT_LAYER := 0.03
const BOUNDS_MARGIN := 0.25


class Record:
	var effect: int = 0
	var age: float = 0.0
	var point := Vector3.ZERO
	var anchored := false
	var order: int = 0


var family: int = Art.FAMILY_JACKAL
# Test hook (A/B with rendering detached): every call becomes a no-op.
var detached := false

var _owner_body: Node3D = null
var _body := Vector2.ZERO
var _lane: MeshInstance3D = null
var _lane_material: ShaderMaterial = null
var _lane_phase: int = Art.PHASE_HIDDEN
var _lane_progress: float = 0.0
var _circle: MeshInstance3D = null
var _circle_material: ShaderMaterial = null
var _circle_phase: int = Art.PHASE_HIDDEN
var _circle_progress: float = 0.0
var _circle_age: float = 0.0
var _circle_frame: int = 0
var _records: Array[Record] = []
var _mound := false
var _mound_shaking := false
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
var strikes_drawn: int = 0
var remnants_drawn: int = 0
var peak_records: int = 0
var drawn_instances: int = 0
var clears: int = 0
var bounds_updates: int = 0


func setup(owner_body: Node3D, family_id: int) -> void:
	# Call once right after add_child (the owner's _ready).
	_owner_body = owner_body
	family = family_id
	top_level = true
	global_transform = Transform3D.IDENTITY
	name = "SpecialistPixelFx"
	add_to_group(GROUP)
	Art.prewarm()
	_body = _capsule_of(owner_body)
	for effect: int in effects():
		spawned[effect] = 0
		overflowed[effect] = 0
	if family == Art.FAMILY_JACKAL:
		_lane = _ground_slot("ChargeLane", Art.STYLE_JACKAL_LANE)
		_lane_material = _lane.material_override as ShaderMaterial
	elif family == Art.FAMILY_VULTURE:
		_lane = _ground_slot("DiveLane", Art.STYLE_VULTURE_LANE)
		_lane_material = _lane.material_override as ShaderMaterial
		_circle = _ground_slot("StrikeMarker", Art.STYLE_VULTURE_CIRCLE)
		_circle_material = _circle.material_override as ShaderMaterial
	else:
		_circle = _ground_slot("StrikeMarker", Art.STYLE_SCORPION_CIRCLE)
		_circle_material = _circle.material_override as ShaderMaterial
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = Art.upright_quad()
	multimesh.instance_count = max_upright()
	multimesh.visible_instance_count = 0
	_view = MultiMeshInstance3D.new()
	_view.name = "SpecialistAtlasView"
	_view.multimesh = multimesh
	_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_view.custom_aabb = AABB(-Vector3.ONE * BOUNDS_MARGIN, Vector3.ONE * BOUNDS_MARGIN * 2.0)
	_view.visible = false
	add_child(_view)


func _ground_slot(slot_name: String, style: int) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = slot_name
	node.mesh = Art.ground_plane()
	node.material_override = Art.new_ground_material(style)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.visible = false
	add_child(node)
	return node


func effects() -> Array[int]:
	var result: Array[int] = []
	match family:
		Art.FAMILY_JACKAL:
			result.assign([Art.Effect.SCRATCH])
		Art.FAMILY_VULTURE:
			result.assign([Art.Effect.BURST])
		_:
			result.assign([Art.Effect.PEBBLE, Art.Effect.CHIPS, Art.Effect.STING])
	return result


static func budget_for(effect: int) -> int:
	match effect:
		Art.Effect.SCRATCH:
			return SCRATCH_BUDGET
		Art.Effect.BURST:
			return BURST_BUDGET
		Art.Effect.PEBBLE:
			return PEBBLE_BUDGET
		Art.Effect.CHIPS:
			return CHIPS_BUDGET
		Art.Effect.STING:
			return STING_BUDGET
	return 0


func max_upright() -> int:
	var total := 1 if family == Art.FAMILY_SCORPION else 0
	for effect in effects():
		total += budget_for(effect)
	return total


static func _capsule_of(node: Node3D) -> Vector2:
	if node == null:
		return Vector2.ZERO
	var shape_node := node.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape_node == null or not (shape_node.shape is CapsuleShape3D):
		return Vector2.ZERO
	var capsule := shape_node.shape as CapsuleShape3D
	return Vector2(capsule.radius, capsule.height)


# ------------------------------------------------------------------- lane --

func show_lane(origin: Vector3, direction: Vector3, half_width: float, length: float, lift: float) -> void:
	# The EXACT committed lane from its snapshot (start point, continuous
	# direction, half width, length), WARNING phase from its first frame.
	if detached or _lane == null:
		return
	var flat := Vector3(direction.x, 0.0, direction.z)
	flat = flat.normalized() if flat.length_squared() > 0.000001 else Vector3.FORWARD
	var half := Art.lane_half_extent(half_width, length)
	var center := origin + flat * (length * 0.5)
	_lane.global_transform = Transform3D(Art.lane_basis(flat, half), Vector3(center.x, origin.y + lift, center.z))
	_lane_material.set_shader_parameter(&"half_size", half)
	_lane_material.set_shader_parameter(&"lane_half_width", half_width)
	_lane_material.set_shader_parameter(&"lane_length", length)
	_lane_progress = -1.0
	_set_lane_phase(Art.PHASE_WARNING)
	set_lane_progress(0.0)
	_lane.visible = true


func move_lane(origin: Vector3, direction: Vector3, half_width: float, length: float, lift: float) -> void:
	# Charge tracking: re-places a SHOWN lane on the REMAINING path
	# of a tracked charge (the body's current position and heading, the
	# remaining path budget). Placement and geometry only: the phase, the
	# progress and every counter are untouched, and a hidden lane stays hidden.
	if detached or _lane == null or _lane_phase == Art.PHASE_HIDDEN:
		return
	var flat := Vector3(direction.x, 0.0, direction.z)
	flat = flat.normalized() if flat.length_squared() > 0.000001 else Vector3.FORWARD
	var safe_length := maxf(length, 0.0) if is_finite(length) else 0.0
	var half := Art.lane_half_extent(half_width, safe_length)
	var center := origin + flat * (safe_length * 0.5)
	_lane.global_transform = Transform3D(Art.lane_basis(flat, half), Vector3(center.x, origin.y + lift, center.z))
	_lane_material.set_shader_parameter(&"half_size", half)
	_lane_material.set_shader_parameter(&"lane_half_width", half_width)
	_lane_material.set_shader_parameter(&"lane_length", safe_length)


func set_lane_progress(progress: float) -> void:
	if detached or _lane == null:
		return
	var value := clampf(progress, 0.0, 1.0) if is_finite(progress) else 1.0
	if value != _lane_progress:
		_lane_progress = value
		_lane_material.set_shader_parameter(&"progress", value)


func set_lane_committed() -> void:
	# The Jackal's REAL sprint: the full lane lit, no countdown.
	if detached or _lane == null or _lane_phase == Art.PHASE_HIDDEN:
		return
	_set_lane_phase(Art.PHASE_COMMITTED)


func hide_lane() -> void:
	if _lane == null:
		return
	_set_lane_phase(Art.PHASE_HIDDEN)
	_lane.visible = false


func _set_lane_phase(phase: int) -> void:
	_lane_phase = phase
	_lane_material.set_shader_parameter(&"phase", phase)


func lane_visible() -> bool:
	return _lane != null and _lane.visible and _lane_phase != Art.PHASE_HIDDEN


func lane_node() -> MeshInstance3D:
	return _lane


# ----------------------------------------------------------------- circle --

func show_circle(center: Vector3, radius: float, lift: float) -> void:
	# The FIXED strike circle (strike_center, the exact strike_radius).
	if detached or _circle == null:
		return
	var half := Art.circle_half_extent(radius)
	_circle.global_transform = Transform3D(Basis.from_scale(Vector3(half * 2.0, 1.0, half * 2.0)),
		Vector3(center.x, center.y + lift, center.z))
	_circle_material.set_shader_parameter(&"half_size", Vector2(half, half))
	_circle_material.set_shader_parameter(&"radius", radius)
	_circle_progress = -1.0
	_set_circle_phase(Art.PHASE_WARNING, 0)
	set_circle_progress(0.0)
	_circle.visible = true


func set_circle_progress(progress: float) -> void:
	if detached or _circle == null or _circle_phase != Art.PHASE_WARNING:
		return
	var value := clampf(progress, 0.0, 1.0) if is_finite(progress) else 1.0
	if value != _circle_progress:
		_circle_progress = value
		_circle_material.set_shader_parameter(&"progress", value)


func strike_circle() -> void:
	# The REAL strike entry: ACTIVE until the owner leaves STRIKE.
	if detached or _circle == null:
		return
	_circle_age = 0.0
	_set_circle_phase(Art.PHASE_ACTIVE, 0)
	_circle.visible = true
	strikes_drawn += 1


func settle_circle() -> void:
	# Leaving the strike: a harmless sand remnant, but ONLY after a real
	# ACTIVE strike; any other circle (a skipped / forced exit) just hides.
	if detached or _circle == null:
		return
	if _circle_phase != Art.PHASE_ACTIVE:
		hide_circle()
		return
	_circle_age = 0.0
	_set_circle_phase(Art.PHASE_REMNANT, 0)
	remnants_drawn += 1


func hide_circle() -> void:
	if _circle == null:
		return
	_set_circle_phase(Art.PHASE_HIDDEN, 0)
	_circle.visible = false


func _set_circle_phase(phase: int, frame: int) -> void:
	_circle_phase = phase
	_circle_frame = frame
	_circle_material.set_shader_parameter(&"phase", phase)
	_circle_material.set_shader_parameter(&"frame", frame)


func circle_phase() -> int:
	return _circle_phase if _circle != null and _circle.visible else Art.PHASE_HIDDEN


func circle_danger_visible() -> bool:
	# The warning or the live strike circle (never the harmless remnant).
	var phase := circle_phase()
	return phase == Art.PHASE_WARNING or phase == Art.PHASE_ACTIVE


func circle_node() -> MeshInstance3D:
	return _circle


func lane_phase() -> int:
	return _lane_phase if lane_visible() else Art.PHASE_HIDDEN


# ---------------------------------------------------------------- upright --

func spawn_effect(effect: int, point: Vector3, anchored: bool = true) -> bool:
	# One accent at a REAL event (owner transition or actual travel).
	if detached or not effects().has(effect):
		return false
	var record := Record.new()
	record.effect = effect
	record.point = point
	record.anchored = anchored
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


func begin_travel() -> void:
	# A committed sprint / tunnel starts: marks restart from zero.
	if detached:
		return
	_travel_open = true
	_travel_total = 0.0
	_travel_marks = 0


func end_travel() -> void:
	_travel_open = false


func note_travel(from: Vector3, to: Vector3) -> void:
	# One ACTUAL per-step displacement of the owner (walls applied).
	if detached or not _travel_open:
		return
	var step := Vector3(to.x - from.x, 0.0, to.z - from.z)
	var length := step.length()
	if not is_finite(length) or length < 0.000001:
		return
	var effect := Art.Effect.SCRATCH if family == Art.FAMILY_JACKAL else Art.Effect.PEBBLE
	var spacing := JACKAL_SPACING if family == Art.FAMILY_JACKAL else SCORPION_SPACING
	while _travel_marks < MARKS_PER_TRAVEL and _travel_total + length >= spacing * (float(_travel_marks) + 0.5):
		var along := spacing * (float(_travel_marks) + 0.5) - _travel_total
		spawn_effect(effect, from.lerp(to, clampf(along / length, 0.0, 1.0)), family == Art.FAMILY_JACKAL)
		_travel_marks += 1
	_travel_total += length


func travel_marks() -> int:
	return _travel_marks


func set_mound(visible_now: bool, shaking: bool) -> void:
	# The Scorpion's live sand hump (follows the owner's real position).
	if detached:
		return
	_mound = visible_now and family == Art.FAMILY_SCORPION
	_mound_shaking = shaking


func mound_visible() -> bool:
	return _mound


# ------------------------------------------------------------------ clock --

func advance(delta: float) -> void:
	# One PLAYING physics step of the owner (see CLOCK).
	if detached:
		return
	var step_seconds := delta if is_finite(delta) and delta > 0.0 else 0.0
	_clock += step_seconds
	if _circle != null and (_circle_phase == Art.PHASE_ACTIVE or _circle_phase == Art.PHASE_REMNANT):
		_circle_age += step_seconds
		var frames := Art.ACTIVE_FRAMES if _circle_phase == Art.PHASE_ACTIVE else Art.REMNANT_FRAMES
		var frame := Art.ground_frame(_circle_age, frames)
		if frame < 0:
			if _circle_phase == Art.PHASE_REMNANT:
				hide_circle()
			else:
				frame = Art.ACTIVE_FRAMES - 1
		if frame >= 0 and frame != _circle_frame:
			_set_circle_phase(_circle_phase, frame)
	for index in range(_records.size() - 1, -1, -1):
		var record := _records[index]
		record.age += step_seconds
		if Art.frame_at(Art.effect_timeline(record.effect), record.age) < 0:
			_records.remove_at(index)
	# Idle enemies (nothing drawn, nothing to draw) skip the buffer write.
	if not _records.is_empty() or _mound or drawn_instances > 0:
		_sync()


func clear() -> void:
	# Death, disable (secured finale), result, travel: everything ends now.
	hide_lane()
	hide_circle()
	_records.clear()
	_mound = false
	_mound_shaking = false
	_travel_open = false
	clears += 1
	_sync()


func refresh() -> void:
	_sync()


func clock() -> float:
	return _clock


func _notification(what: int) -> void:
	# PROCESS_MODE_DISABLED on the owner (secured finale) propagates here.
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
	var world_to_view := _view.global_transform.affine_inverse()
	var index := 0
	_box_empty = true
	for record in _records:
		var frame := Art.frame_at(Art.effect_timeline(record.effect), record.age)
		if frame < 0:
			continue
		index = _write(multimesh, index, Art.cell(Art.kind_of(record.effect), frame), record.point + Vector3.UP * FOOT_LIFT,
			right, up, back, nudge + ACCENT_LAYER if record.anchored else FRONT_MARGIN, world_to_view)
	if _mound and _owner_body != null and is_instance_valid(_owner_body):
		var mound_frame := Art.MOUND_SHAKE if _mound_shaking and fposmod(_clock, Art.FRAME * 2.0) >= Art.FRAME else Art.MOUND_REST
		index = _write(multimesh, index, Art.cell(Art.Kind.MOUND, mound_frame), _owner_body.global_position + Vector3.UP * FOOT_LIFT,
			right, up, back, nudge, world_to_view)
	multimesh.visible_instance_count = index
	drawn_instances = index
	_view.visible = index > 0
	_apply_bounds()


func _clearance(back: Vector3) -> float:
	# Distance along the camera back vector from a foot anchor on the owner's
	# capsule axis to that capsule's front support plane, plus FRONT_MARGIN.
	if _body.x <= 0.0 or _body.y <= 0.0:
		return FRONT_MARGIN
	var radius := minf(_body.x, _body.y * 0.5)
	var low := (radius - FOOT_LIFT) * back.y
	var high := (_body.y - radius - FOOT_LIFT) * back.y
	return maxf(low, high) + radius * back.length() + FRONT_MARGIN


func _write(multimesh: MultiMesh, index: int, entry: Array, point: Vector3, right: Vector3, up: Vector3, back: Vector3,
		nudge: float, world_to_view: Transform3D) -> int:
	# entry = [Rect2i atlas rect, Vector2 pivot, Rect2 uv]: the cell at 0.055 m
	# per texel with its pivot texel on `point`, stored in the view's local space.
	if index >= multimesh.instance_count or entry.size() < 3:
		return index
	var rect: Rect2i = entry[0]
	var pivot: Vector2 = entry[1]
	var uv: Rect2 = entry[2]
	var width := float(rect.size.x) * Art.PIXEL_SIZE
	var height := float(rect.size.y) * Art.PIXEL_SIZE
	var center := point + right * ((float(rect.size.x) * 0.5 - pivot.x) * Art.PIXEL_SIZE) \
		+ up * ((pivot.y - float(rect.size.y) * 0.5) * Art.PIXEL_SIZE) + back * nudge
	var local := world_to_view * Transform3D(Basis(right * width, up * height, back), center)
	multimesh.set_instance_transform(index, local)
	multimesh.set_instance_custom_data(index, Color(uv.position.x, uv.position.y, uv.size.x, uv.size.y))
	var extent := (local.basis.x * 0.5).abs() + (local.basis.y * 0.5).abs()
	var low := local.origin - extent
	var high := local.origin + extent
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
		result.append({"effect": record.effect, "age": record.age, "point": record.point, "order": record.order,
			"frame": Art.frame_at(Art.effect_timeline(record.effect), record.age)})
	return result


func ground() -> Dictionary:
	# Plain copies of the ground slots: what the material REALLY holds.
	var result := {}
	if _lane != null:
		result["lane"] = {"visible": _lane.visible, "phase": int(_lane_material.get_shader_parameter(&"phase")),
			"progress": float(_lane_material.get_shader_parameter(&"progress")),
			"half_width": float(_lane_material.get_shader_parameter(&"lane_half_width")),
			"length": float(_lane_material.get_shader_parameter(&"lane_length")),
			"half_size": _lane_material.get_shader_parameter(&"half_size"), "transform": _lane.global_transform}
	if _circle != null:
		result["circle"] = {"visible": _circle.visible, "phase": int(_circle_material.get_shader_parameter(&"phase")),
			"frame": int(_circle_material.get_shader_parameter(&"frame")),
			"progress": float(_circle_material.get_shader_parameter(&"progress")),
			"radius": float(_circle_material.get_shader_parameter(&"radius")),
			"half_size": _circle_material.get_shader_parameter(&"half_size"), "transform": _circle.global_transform}
	return result


func snapshot() -> Dictionary:
	return {"family": family, "records": _records.size(), "spawned": spawned.duplicate(), "overflowed": overflowed.duplicate(),
		"lane_phase": lane_phase(), "circle_phase": circle_phase(), "mound": _mound, "travel_marks": _travel_marks,
		"strikes_drawn": strikes_drawn, "remnants_drawn": remnants_drawn, "peak_records": peak_records,
		"drawn": drawn_instances, "clears": clears}
