extends Node3D

# ---------------------------------------------------------------------------
# SaintPoolView: the pixel presentation of ONE Weeping Pool (Saint pixel effects). A child
# of the hazard node (scripts/hazards/infectious_puddle.gd) built once in its
# _build_visual() and freed with it. Presentation only: it never decides
# contact, timing, caps, eviction, scheduling or audio (the burst cue stays the
# hazard's own activation_sound, played by the HazardField).
#
# OPT-IN (applies_to()): ONLY a circle hazard (no HazardShape) whose sanitized
# definition id is saint_pool. Lava, poison, the Grave Quake, the Pursuer's
# shaped pieces and every other id keep their own looks untouched.
#
# GEOMETRY: the ground is the shared unit plane scaled around the hazard
# centre; the shader draws the EXACT danger disc of reach = radius +
# contact_margin (the same reach contains_point() tests and the boss's
# reflection spot shows) under the closed-cell COVER RULE of SaintPixelArt:
# the staircase contains the whole disc and exceeds it by at most one cell
# diagonal. Upright splashes / teardrops stand on deterministic anchors well
# inside `radius` (EDGE_CLEARANCE from the edge), never outside the disc.
#
# TIME: no _process, timer, tween or shader TIME. The hazard calls apply() from
# its own advance()/evict() (HazardField.advance while PLAYING only) with ITS
# phase and phase_time: every frame is a pure function of the field clock, so
# pause and modals freeze it and a long frame shows the correct LATER frame.
#
# PHASE -> LOOK (12 fps steps)
#   WARNING  exact outline + cyan rim over a faint tint of the FULL disc from
#            the first frame; a deep plate grows in WARN_STAGES; from HOT_FROM
#            of the warning the rim steps between two tones on alternating
#            frames. No upright art yet (nothing looks like an eruption).
#   ACTIVE   bright water, white rim, ripple rings stepping outward; upright
#            splash crowns / jets and falling teardrops (first frame already
#            unmistakable).
#   FADING   natural expiry only: harmless damp sand (no outline, no rim, no
#            water); splashes settle flat for SETTLE_UNTIL, then nothing.
#   evicted  (cap policy / owner cleanup) or DONE: EVERYTHING hidden at once.
# BUDGET per pool: 1 ground plane + 1 MultiMesh of MAX_UPRIGHT quads (one draw
# call), built once, never re-created.
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/saint_pixel_art.gd")

const GROUP := &"saint_pool_view"
const HAZARD_ID := &"saint_pool"
# Mirrors infectious_puddle.gd Phase (checked by the regression test).
const PHASE_WARNING := 0
const PHASE_ACTIVE := 1
const PHASE_FADING := 2
const FPS := 12.0
const HOT_FROM := 0.7
const SPLASH_COUNT := 3
const TEAR_COUNT := 3
const MAX_UPRIGHT := SPLASH_COUNT + TEAR_COUNT
const SPLASH_SHARE := 0.5
const TEAR_SHARES: Array[float] = [0.22, 0.62, 0.72]
const EDGE_CLEARANCE := 0.45
const SETTLE_UNTIL := 0.45
const GROUND_LIFT := 0.05
const FOOT_LIFT := 0.03
const FRONT_MARGIN := 0.08
const BOUNDS_MARGIN := 0.25
# Splash frame per ACTIVE step (offset per splash so they never march).
const SPLASH_CYCLE: Array[int] = [1, 2, 3, 0]
# Teardrop frame per ACTIVE step; -1 = between drops.
const TEAR_CYCLE: Array[int] = [0, 1, 2, -1]

# Test hooks (A/B with rendering detached): apply() becomes a no-op;
# detach_new detaches every view built while it is set.
static var detach_new := false
var detached := false
var radius: float = 0.0
var reach: float = 0.0
var ground_phase: int = Art.PHASE_HIDDEN
var ground_frame: int = 0
var hot_on := false
var splash_step: int = -1
var tear_step: int = -1
var settling := false
var seen_active := false
# Diagnostics for tests (never read by gameplay).
var applies: int = 0
var drawn_instances: int = 0
var bounds_updates: int = 0
var hidden_by_eviction := false

var _ground: MeshInstance3D = null
var _material: ShaderMaterial = null
var _view: MultiMeshInstance3D = null
var _splash_points := PackedVector2Array()
var _tear_points := PackedVector2Array()
var _box_min := Vector3.ZERO
var _box_max := Vector3.ZERO
var _box_empty := true


static func applies_to(definition: HazardDefinition, hazard_shape: HazardShape) -> bool:
	return definition != null and hazard_shape == null and definition.id == HAZARD_ID


func setup(definition: HazardDefinition, seed_value: int) -> void:
	# Call once before add_child (the hazard's _build_visual()).
	detached = detach_new
	name = "SaintPoolView"
	add_to_group(GROUP)
	Art.prewarm()
	radius = maxf(definition.radius, 0.0)
	reach = radius + maxf(definition.contact_margin, 0.0)
	_ground = MeshInstance3D.new()
	_ground.name = "PoolGround"
	_ground.mesh = Art.ground_plane()
	_material = Art.new_ground_material(Art.SHAPE_DISC, Art.POOL_PRIORITY)
	Art.set_disc(_material, reach)
	_ground.material_override = _material
	_ground.transform = Transform3D(Art.disc_basis(reach), Vector3(0.0, GROUND_LIFT, 0.0))
	_ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ground.visible = false
	add_child(_ground)
	_plan_anchors(seed_value)
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = Art.upright_quad()
	multimesh.instance_count = MAX_UPRIGHT
	multimesh.visible_instance_count = 0
	_view = MultiMeshInstance3D.new()
	_view.name = "PoolAtlasView"
	_view.multimesh = multimesh
	_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_view.custom_aabb = AABB(-Vector3.ONE * BOUNDS_MARGIN, Vector3.ONE * BOUNDS_MARGIN * 2.0)
	_view.visible = false
	add_child(_view)


func _plan_anchors(seed_value: int) -> void:
	# Deterministic feet (pure function of the radius and the field's spawn
	# order): three splashes on a ring, three teardrops between them; every
	# foot at most radius - EDGE_CLEARANCE from the centre.
	_splash_points.clear()
	_tear_points.clear()
	var limit := maxf(0.0, radius - EDGE_CLEARANCE)
	var turn := deg_to_rad(float(posmod(seed_value, 6)) * 20.0)
	for index in range(SPLASH_COUNT):
		var angle := turn + TAU * float(index) / float(SPLASH_COUNT)
		_splash_points.append(Vector2(cos(angle), sin(angle)) * minf(radius * SPLASH_SHARE, limit))
	for index in range(TEAR_COUNT):
		var angle := turn + TAU * (float(index) + 0.5) / float(TEAR_COUNT)
		_tear_points.append(Vector2(cos(angle), sin(angle)) * minf(radius * TEAR_SHARES[index], limit))


func apply(phase: int, phase_time: float, warning_seconds: float, fade_seconds: float, evicted: bool) -> void:
	# The ONLY entry point that changes the look (see TIME).
	if detached:
		return
	applies += 1
	var step := floori(maxf(phase_time, 0.0) * FPS)
	splash_step = -1
	tear_step = -1
	settling = false
	if evicted and phase >= PHASE_FADING:
		hidden_by_eviction = true
		_set_ground(Art.PHASE_HIDDEN, 0, false)
	else:
		match phase:
			PHASE_WARNING:
				var progress := clampf(phase_time / maxf(warning_seconds, 0.001), 0.0, 1.0)
				var stage := mini(Art.WARN_STAGES - 1, floori(progress * float(Art.WARN_STAGES)))
				_set_ground(Art.PHASE_WARNING, stage, progress >= HOT_FROM and step % 2 == 1)
			PHASE_ACTIVE:
				seen_active = true
				_set_ground(Art.PHASE_LIVE, step % Art.POOL_LIVE_FRAMES, false)
				splash_step = step
				tear_step = step
			PHASE_FADING:
				# A natural fade always followed a real ACTIVE phase (a long
				# frame may have skipped drawing it).
				seen_active = true
				var done := clampf(phase_time / maxf(fade_seconds, 0.001), 0.0, 1.0)
				_set_ground(Art.PHASE_FADING, mini(Art.FADE_FRAMES - 1, floori(done * float(Art.FADE_FRAMES))), false)
				settling = done < SETTLE_UNTIL
			_:
				_set_ground(Art.PHASE_HIDDEN, 0, false)
	_sync()


func _set_ground(phase: int, frame_index: int, hot: bool) -> void:
	if _ground == null:
		return
	if phase != ground_phase:
		ground_phase = phase
		_material.set_shader_parameter(&"phase", phase)
	if frame_index != ground_frame:
		ground_frame = frame_index
		_material.set_shader_parameter(&"frame", frame_index)
	if hot != hot_on:
		hot_on = hot
		_material.set_shader_parameter(&"hot", 1 if hot else 0)
	_ground.visible = phase != Art.PHASE_HIDDEN


func splash_frame(index: int) -> int:
	# The splash cell shown right now for splash `index` (-1 = none).
	if settling:
		return Art.SPLASH_SETTLE
	if splash_step < 0:
		return -1
	return SPLASH_CYCLE[posmod(splash_step + index, SPLASH_CYCLE.size())]


func tear_frame(index: int) -> int:
	if tear_step < 0:
		return -1
	return TEAR_CYCLE[posmod(tear_step + index * 2, TEAR_CYCLE.size())]


func _sync() -> void:
	if _view == null:
		return
	var multimesh := _view.multimesh
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null or (splash_step < 0 and not settling):
		multimesh.visible_instance_count = 0
		drawn_instances = 0
		_view.visible = false
		return
	var facing := camera.global_basis.orthonormalized()
	var world_to_view := _view.global_transform.affine_inverse()
	var to_world := _view.global_transform
	var index := 0
	_box_empty = true
	for splash_index in range(_splash_points.size()):
		var frame_index := splash_frame(splash_index)
		if frame_index < 0:
			continue
		var foot := _splash_points[splash_index]
		index = _write(multimesh, index, Art.cell(Art.Kind.SPLASH, 0, frame_index), to_world * Vector3(foot.x, FOOT_LIFT, foot.y),
			facing, world_to_view)
	for tear_index in range(_tear_points.size()):
		var frame_index := tear_frame(tear_index)
		if frame_index < 0:
			continue
		var foot := _tear_points[tear_index]
		index = _write(multimesh, index, Art.cell(Art.Kind.TEAR, 0, frame_index), to_world * Vector3(foot.x, FOOT_LIFT, foot.y),
			facing, world_to_view)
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
		+ facing.y * ((pivot.y - float(rect.size.y) * 0.5) * Art.PIXEL_SIZE) + facing.z * FRONT_MARGIN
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


func splash_points() -> PackedVector2Array:
	return _splash_points


func tear_points() -> PackedVector2Array:
	return _tear_points


func danger_visible() -> bool:
	# The warning or the live pool (never damp sand or a hidden / evicted pool).
	return _ground != null and _ground.visible and (ground_phase == Art.PHASE_WARNING or ground_phase == Art.PHASE_LIVE)


func ground_state() -> Dictionary:
	if _material == null:
		return {}
	return {"visible": _ground.visible, "phase": int(_material.get_shader_parameter(&"phase")),
		"frame": int(_material.get_shader_parameter(&"frame")), "hot": int(_material.get_shader_parameter(&"hot")),
		"reach": float(_material.get_shader_parameter(&"reach")),
		"half_size": _material.get_shader_parameter(&"half_size"), "transform": _ground.transform}


func snapshot() -> Dictionary:
	return {"ground_phase": ground_phase, "ground_frame": ground_frame, "hot": hot_on, "splash_step": splash_step,
		"tear_step": tear_step, "settling": settling, "drawn": drawn_instances, "seen_active": seen_active,
		"hidden_by_eviction": hidden_by_eviction}
