extends Node3D

# ---------------------------------------------------------------------------
# AbominationQuakeView: the pixel presentation of ONE Grave Quake piece
# (Abomination pixel effects). A child of the hazard node (scripts/hazards/infectious_puddle.gd)
# built once in its _build_visual() and freed with it. Presentation only: it
# never decides contact, timing, caps, eviction, scheduling or audio (the
# strike cue stays the hazard's own activation_sound, one arc per ring).
#
# OPT-IN (applies_to()): ONLY a hazard whose sanitized definition id is
# abomination_quake AND whose HazardShape is an ARC with Style.QUAKE. Every
# other shaped hazard (Pursuer BLADE / BONES, PLAIN) and every disc (lava,
# pulse, poison pixel views, Saint pools) keeps its own look untouched.
#
# GEOMETRY (the HazardShape is the ONE model; contact_margin is 0)
# The ground is the shared unit plane scaled to the band's local bounding box
# (AbominationPixelArt.arc_bounds: exact ends, radii and axis crossings,
# intersected with the clip rect). The shader discards every fragment the
# EXACT arc test refuses, so cracks, rim and fill exist ONLY inside the band
# and its clip rect: nothing crosses a safe gap or a wall, no chord, no
# polygon approximation. Upright slabs / fragments stand on anchors that are
# inside the band with SLAB_FOOT_CLEAR to every edge (HazardShape.contains_xz on
# the anchor and on four clearance probes); no anchor is ever sampled outside.
#
# TIME
# No _process, timer, tween or shader TIME. The hazard calls apply() from its
# own advance()/evict() (HazardField.advance while PLAYING only), with ITS
# phase and phase_time: every frame is a pure function of the field's clock,
# so queued / evicted pieces differ from the boss's attack clock, pause and
# modals freeze it, and a long frame shows the correct LATER frame at once.
#
# PHASE -> LOOK (12 fps steps)
#   WARNING  exact band from the first frame; cracks grow over WARN_STAGES;
#            from TREMOR_FROM of the piece's own warning the cracks glow on
#            alternating frames. No upright art yet.
#   ACTIVE   heaved, green-lit ground; slabs burst (bump, half, full) and stone
#            fragments arc up for 3 frames.
#   FADING   natural expiry only: harmless sand rubble, slabs break and settle.
#   evicted  (cap policy / owner cleanup) or DONE: EVERYTHING hidden at once -
#            no mark survives eviction, and nothing announces danger after the
#            piece is harmless.
# BUDGET per piece: 1 ground plane + 1 MultiMesh of MAX_SLABS + MAX_FRAGMENTS
# quads (one draw call), built once, never re-created.
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/abomination_pixel_art.gd")

const GROUP := &"abomination_quake_view"
const HAZARD_ID := &"abomination_quake"
# Mirrors infectious_puddle.gd Phase (checked by the regression test).
const PHASE_WARNING := 0
const PHASE_ACTIVE := 1
const PHASE_FADING := 2
const FPS := 12.0
const TREMOR_FROM := 0.6
const MAX_SLABS := 6
const MAX_FRAGMENTS := 6
const MAX_UPRIGHT := MAX_SLABS + MAX_FRAGMENTS
const SLAB_SPACING := 1.6
const END_MARGIN := 0.75
const SLAB_FOOT_CLEAR := 0.36
const RADIAL_WOBBLE := 0.12
const FRAGMENT_OFFSET := 0.22
const GROUND_LIFT := 0.035
const FOOT_LIFT := 0.03
const BOUNDS_MARGIN := 0.25

var piece: HazardShape = null
# Test hooks (A/B with rendering detached): apply() becomes a no-op;
# detach_new detaches every view built while it is set.
static var detach_new := false
var detached := false
var ground_phase: int = Art.PHASE_HIDDEN
var ground_frame: int = 0
var tremble_on := false
var slab_frame: int = -1
var fragment_frame: int = -1
var seen_active := false
# Diagnostics for tests (never read by gameplay).
var applies: int = 0
var drawn_instances: int = 0
var bounds_updates: int = 0
var hidden_by_eviction := false

var _ground: MeshInstance3D = null
var _material: ShaderMaterial = null
var _view: MultiMeshInstance3D = null
var _slab_points := PackedVector2Array()
var _fragment_points := PackedVector2Array()
var _box_min := Vector3.ZERO
var _box_max := Vector3.ZERO
var _box_empty := true
var _has_ground := false


static func applies_to(definition: HazardDefinition, hazard_shape: HazardShape) -> bool:
	return definition != null and hazard_shape != null and definition.id == HAZARD_ID \
		and hazard_shape.kind == HazardShape.Kind.ARC and hazard_shape.style == HazardShape.Style.QUAKE


func setup(hazard_shape: HazardShape) -> void:
	# Call once before add_child (the hazard's _build_visual()).
	piece = hazard_shape
	detached = detach_new
	name = "QuakePixelView"
	add_to_group(GROUP)
	Art.prewarm()
	_ground = MeshInstance3D.new()
	_ground.name = "QuakeGround"
	_ground.mesh = Art.ground_plane()
	_material = Art.new_ground_material(Art.SHAPE_ARC)
	_ground.material_override = _material
	_ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ground.visible = false
	var box := Art.arc_bounds(piece)
	_has_ground = box.has_area()
	if _has_ground:
		var center := box.get_center()
		_ground.transform = Transform3D(Basis.from_scale(Vector3(box.size.x, 1.0, box.size.y)),
			Vector3(center.x, GROUND_LIFT, center.y))
		_material.set_shader_parameter(&"plane_center", center)
		_material.set_shader_parameter(&"half_size", box.size * 0.5)
	_material.set_shader_parameter(&"inner_radius", piece.inner_radius)
	_material.set_shader_parameter(&"outer_radius", piece.outer_radius)
	_material.set_shader_parameter(&"start_angle", piece.start_angle)
	_material.set_shader_parameter(&"sweep", piece.sweep)
	var clip := Art.clip_local(piece)
	_material.set_shader_parameter(&"clipped", 1 if clip.has_area() else 0)
	_material.set_shader_parameter(&"clip_rect", Vector4(clip.position.x, clip.position.y, clip.end.x, clip.end.y))
	add_child(_ground)
	_plan_anchors()
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = Art.upright_quad()
	multimesh.instance_count = MAX_UPRIGHT
	multimesh.visible_instance_count = 0
	_view = MultiMeshInstance3D.new()
	_view.name = "QuakeAtlasView"
	_view.multimesh = multimesh
	_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_view.custom_aabb = AABB(-Vector3.ONE * BOUNDS_MARGIN, Vector3.ONE * BOUNDS_MARGIN * 2.0)
	_view.visible = false
	add_child(_view)


func _plan_anchors() -> void:
	# Deterministic slab feet along the band's middle radius, END_MARGIN of arc
	# length from both ends, alternating RADIAL_WOBBLE in/out; each kept only
	# when the foot AND four SLAB_FOOT_CLEAR probes are inside the exact model
	# (clip rect included). One fragment beside each kept slab, same rule.
	_slab_points.clear()
	_fragment_points.clear()
	if piece == null:
		return
	var middle := (piece.inner_radius + piece.outer_radius) * 0.5
	var usable := piece.sweep * middle - 2.0 * END_MARGIN
	if usable < 0.0:
		return
	var count := clampi(floori(usable / SLAB_SPACING) + 1, 1, MAX_SLABS)
	for index in range(count):
		var share := 0.5 if count == 1 else float(index) / float(count - 1)
		var angle := piece.start_angle + (END_MARGIN + usable * share) / middle
		var radial := Vector2(cos(angle), sin(angle))
		var tangent := Vector2(-radial.y, radial.x)
		var wobble := RADIAL_WOBBLE * (1.0 if index % 2 == 0 else -1.0)
		var foot := radial * (middle + wobble)
		if not _footprint_inside(foot, radial, tangent):
			continue
		_slab_points.append(foot)
		var chip := foot + tangent * (FRAGMENT_OFFSET if index % 2 == 0 else -FRAGMENT_OFFSET) - radial * wobble
		if _fragment_points.size() < MAX_FRAGMENTS and _footprint_inside(chip, radial, tangent):
			_fragment_points.append(chip)


func _footprint_inside(foot: Vector2, radial: Vector2, tangent: Vector2) -> bool:
	for probe: Vector2 in [Vector2.ZERO, radial * SLAB_FOOT_CLEAR, -radial * SLAB_FOOT_CLEAR,
			tangent * SLAB_FOOT_CLEAR, -tangent * SLAB_FOOT_CLEAR]:
		if not piece.contains_xz(piece.anchor + foot + probe):
			return false
	return true


func apply(phase: int, phase_time: float, warning_seconds: float, fade_seconds: float, evicted: bool) -> void:
	# The ONLY entry point that changes the look (see TIME).
	if detached:
		return
	applies += 1
	var step := floori(maxf(phase_time, 0.0) * FPS)
	if evicted and phase >= PHASE_FADING:
		hidden_by_eviction = true
		_set_ground(Art.PHASE_HIDDEN, 0, false)
		slab_frame = -1
		fragment_frame = -1
	else:
		match phase:
			PHASE_WARNING:
				var progress := clampf(phase_time / maxf(warning_seconds, 0.001), 0.0, 1.0)
				var stage := mini(Art.WARN_STAGES - 1, floori(progress * float(Art.WARN_STAGES)))
				_set_ground(Art.PHASE_WARNING, stage, progress >= TREMOR_FROM and step % 2 == 1)
				slab_frame = -1
				fragment_frame = -1
			PHASE_ACTIVE:
				seen_active = true
				_set_ground(Art.PHASE_ACTIVE, step if step < 3 else 2 + step % 2, false)
				slab_frame = mini(step, Art.SLAB_FULL)
				fragment_frame = step if step < Art.frame_count(Art.Kind.FRAGMENT) else -1
			PHASE_FADING:
				# A natural fade always followed a real ACTIVE phase (a long frame
				# may have skipped drawing it).
				seen_active = true
				var done := clampf(phase_time / maxf(fade_seconds, 0.001), 0.0, 1.0)
				_set_ground(Art.PHASE_FADING, mini(Art.FADE_FRAMES - 1, floori(done * float(Art.FADE_FRAMES))), false)
				slab_frame = Art.SLAB_BROKEN if done < 0.5 else Art.SLAB_RUBBLE
				fragment_frame = -1
			_:
				_set_ground(Art.PHASE_HIDDEN, 0, false)
				slab_frame = -1
				fragment_frame = -1
	_sync()


func _set_ground(phase: int, frame_index: int, tremble: bool) -> void:
	if _ground == null:
		return
	var visible_now := phase != Art.PHASE_HIDDEN and _has_ground
	if phase != ground_phase:
		ground_phase = phase
		_material.set_shader_parameter(&"phase", phase)
	if frame_index != ground_frame:
		ground_frame = frame_index
		_material.set_shader_parameter(&"frame", frame_index)
	if tremble != tremble_on:
		tremble_on = tremble
		_material.set_shader_parameter(&"tremble", 1 if tremble else 0)
	_ground.visible = visible_now


func _sync() -> void:
	if _view == null:
		return
	var multimesh := _view.multimesh
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null or (slab_frame < 0 and fragment_frame < 0):
		multimesh.visible_instance_count = 0
		drawn_instances = 0
		_view.visible = false
		return
	var facing := camera.global_basis.orthonormalized()
	var world_to_view := _view.global_transform.affine_inverse()
	var to_world := _view.global_transform
	var index := 0
	_box_empty = true
	if slab_frame >= 0:
		for slab_index in range(_slab_points.size()):
			var foot := _slab_points[slab_index]
			var world := to_world * Vector3(foot.x, FOOT_LIFT, foot.y)
			index = _write(multimesh, index, Art.cell(Art.Kind.SLAB, slab_index % Art.SLAB_VARIANTS, slab_frame), world,
				facing, world_to_view)
	if fragment_frame >= 0:
		for chip: Vector2 in _fragment_points:
			var world := to_world * Vector3(chip.x, FOOT_LIFT, chip.y)
			index = _write(multimesh, index, Art.cell(Art.Kind.FRAGMENT, 0, fragment_frame), world, facing, world_to_view)
	multimesh.visible_instance_count = index
	drawn_instances = index
	_view.visible = index > 0
	if not _box_empty and _box_min.is_finite() and _box_max.is_finite():
		var box := AABB(_box_min, _box_max - _box_min).grow(BOUNDS_MARGIN)
		if box != _view.custom_aabb:
			_view.custom_aabb = box
			bounds_updates += 1


func _write(multimesh: MultiMesh, index: int, entry: Array, point: Vector3, facing: Basis, world_to_view: Transform3D) -> int:
	if index >= multimesh.instance_count or entry.size() < 3:
		return index
	var rect: Rect2i = entry[0]
	var pivot: Vector2 = entry[1]
	var uv: Rect2 = entry[2]
	var width := float(rect.size.x) * Art.PIXEL_SIZE
	var height := float(rect.size.y) * Art.PIXEL_SIZE
	var center := point + facing.x * ((float(rect.size.x) * 0.5 - pivot.x) * Art.PIXEL_SIZE) \
		+ facing.y * ((pivot.y - float(rect.size.y) * 0.5) * Art.PIXEL_SIZE)
	var placed := world_to_view * Transform3D(Basis(facing.x * width, facing.y * height, facing.z), center)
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


func refresh() -> void:
	# Re-writes the instance buffer for the live camera (no state change).
	_sync()


# ------------------------------------------------------------ diagnostics --

func ground_node() -> MeshInstance3D:
	return _ground


func view_node() -> MultiMeshInstance3D:
	return _view


func slab_points() -> PackedVector2Array:
	return _slab_points


func fragment_points() -> PackedVector2Array:
	return _fragment_points


func danger_visible() -> bool:
	# The warning or the live band (never rubble or a hidden / evicted piece).
	return _ground != null and _ground.visible and (ground_phase == Art.PHASE_WARNING or ground_phase == Art.PHASE_ACTIVE)


func ground_state() -> Dictionary:
	if _material == null:
		return {}
	return {"visible": _ground.visible, "phase": int(_material.get_shader_parameter(&"phase")),
		"frame": int(_material.get_shader_parameter(&"frame")), "tremble": int(_material.get_shader_parameter(&"tremble")),
		"inner": float(_material.get_shader_parameter(&"inner_radius")),
		"outer": float(_material.get_shader_parameter(&"outer_radius")),
		"start": float(_material.get_shader_parameter(&"start_angle")),
		"sweep": float(_material.get_shader_parameter(&"sweep")),
		"clipped": int(_material.get_shader_parameter(&"clipped")),
		"clip_rect": _material.get_shader_parameter(&"clip_rect"),
		"plane_center": _material.get_shader_parameter(&"plane_center"),
		"half_size": _material.get_shader_parameter(&"half_size"), "transform": _ground.transform}


func snapshot() -> Dictionary:
	return {"ground_phase": ground_phase, "ground_frame": ground_frame, "tremble": tremble_on, "slab_frame": slab_frame,
		"fragment_frame": fragment_frame, "slabs": _slab_points.size(), "fragments": _fragment_points.size(),
		"drawn": drawn_instances, "seen_active": seen_active, "hidden_by_eviction": hidden_by_eviction}
