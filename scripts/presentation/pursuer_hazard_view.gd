extends Node3D

# ---------------------------------------------------------------------------
# PursuerHazardView: the pixel presentation of ONE Gravebound Pursuer hazard
# piece (Pursuer pixel effects). A child of the hazard node (scripts/hazards/
# infectious_puddle.gd) built once in its _build_visual() and freed with it.
# Presentation only: it never decides contact, timing, caps, eviction,
# scheduling or audio (the eruption cues stay the hazards' own
# activation_sound, played by the HazardField; the tells stay the boss's).
#
# OPT-IN (applies_to()): ONLY the three EXACT pairs the Pursuer produces -
#   pursuer_cleave + SECTOR + BLADE, pursuer_furrow + LANE + BONES,
#   pursuer_ring + ARC + BONES
# (sanitized definition id AND HazardShape kind AND style). Every other id,
# kind or style (PLAIN, a quake, a foreign id with a Pursuer shape, a Pursuer
# id with a foreign shape) and every disc keeps its own renderer untouched.
#
# GEOMETRY (the HazardShape is the ONE model; contact_margin is 0)
# The ground is the shared unit plane scaled to PursuerPixelArt.ground_bounds
# in the hazard node's LOCAL space; the shader discards every fragment the
# EXACT model test refuses (see PursuerPixelArt GROUND), so fill, rim and
# motif exist only inside the piece and its clip rect: nothing in a ring gap,
# between bands, past the furrow's wall end or beside a lane.
# UPRIGHTS stand on deterministic anchors planned once (local, sorted by the
# shape's own parameters, never by the camera): each foot AND four probes at
# the kind's clearance are inside the exact model. At every redraw an upright
# is drawn only when its whole quad, projected along the live camera's view
# direction onto the ground (4 corners + 4 edge midpoints), lies inside the
# exact piece: an upright can never hide ground outside its own danger piece
# (corridors, annuli, gaps, the far side of a wall). Quads are sized per kind
# by texel_size() (SPIKE 0.035 m / texel so a spike fits its 1.5 m lane at
# every heading; SICKLE / RIB 0.055 m). Refused uprights are
# counted (decoration only; the ground is never dropped): anchors_dropped()
# = planned anchors beyond the kind's cap (counted before the clamp, so a
# long lane / wide arc reports its overflow) + anchors refused by the
# clearance probes; culled_uprights = quads refused at a redraw.
#
# TIME
# No _process, timer, tween or shader TIME. The hazard calls apply() from its
# own advance()/evict() (HazardField.advance while PLAYING only), with ITS
# phase and phase_time: every frame is a pure function of the field clock, so
# staggered pieces differ from the boss's attack clock, pause and modals
# freeze it, and a long frame shows the correct LATER frame at once (a jump
# from WARNING into FADING shows the harmless fade, never the eruption).
#
# PHASE -> LOOK (12 fps steps of the piece's own phase_time)
#   WARNING  exact footprint from the first frame + a motif growing over
#            WARN_STAGES; no upright art (nothing looks like a hit yet)
#   ACTIVE   lit ground; cleave: SICKLE cut sweeping across the sector
#            (3 sickles, one 12 fps step apart, 3 frames each); furrow: bone
#            spikes bump / half / full (odd spikes one step later); ring: two
#            stepped rib rises (low, high), held
#   FADING   natural expiry only: harmless remnant / rubble ground; spikes
#            break then crumble, ribs collapse then crumble, no sickle
#   evicted  (cap policy / owner cleanup) or DONE: EVERYTHING hidden at once
# BUDGET per piece: 1 ground plane + 1 MultiMesh of at most MAX_UPRIGHT quads
# (one draw call each), built once, never re-created.
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/pursuer_pixel_art.gd")

const GROUP := &"pursuer_hazard_view"
const CLEAVE_ID := &"pursuer_cleave"
const FURROW_ID := &"pursuer_furrow"
const RING_ID := &"pursuer_ring"
# Mirrors infectious_puddle.gd Phase (checked by the regression test).
const PHASE_WARNING := 0
const PHASE_ACTIVE := 1
const PHASE_FADING := 2
const FPS := 12.0
const MAX_SICKLES := 3
const MAX_SPIKES := 4
const MAX_RIBS := 6
const MAX_UPRIGHT := 6
const SICKLE_SHARE := 0.6
const SICKLE_CLEAR := 0.5
const SPIKE_SPACING := 0.9
const SPIKE_CLEAR := 0.22
const SPIKE_WOBBLE := 0.15
const RIB_SPACING := 1.3
const RIB_END_MARGIN := 0.7
const RIB_CLEAR := 0.3
const GROUND_LIFT := 0.04
const FOOT_LIFT := 0.045
# Camera-depth nudge (along the view direction only: no screen displacement
# under the orthographic game camera) so the lowest texel row is not sunk
# below the lifted, translucent ground plane.
const FRONT_NUDGE := 0.05
const BOUNDS_MARGIN := 0.25
# PHYSICAL TEXEL SIZE per upright kind (m per atlas texel; see texel_size()).
# SICKLE and RIB keep the shared Art.PIXEL_SIZE (0.055). The SPIKE stands in
# a 1.5 m lane: at 0.055 its 13-texel full frame (0.715 m) projects ~0.9 m
# onto the ground under the game camera, more than the half lane, so the
# own-piece cull refused every spike at common headings. At 0.035 (13 texels
# ~0.455 m) the whole camera-projected quad (<= ~0.6 m from the foot) plus the
# SPIKE_WOBBLE offset stays within the 0.75 m half width at EVERY heading, and
# at least the middle anchor of a standard 2.8 m lane piece fits along it.
const SPIKE_TEXEL := 0.035

var piece: HazardShape = null
var hazard_id: StringName = &""
# Test hooks (A/B with rendering detached): apply() becomes a no-op;
# detach_new detaches every view built while it is set.
static var detach_new := false
var detached := false
var ground_phase: int = Art.PHASE_HIDDEN
var ground_stage: int = 0
var ground_frame: int = 0
var hot_on := false
# Upright step of the current phase (-1 = no upright art) and fade share.
var upright_phase: int = Art.PHASE_HIDDEN
var upright_step: int = -1
var fade_share: float = 0.0
var seen_active := false
# Diagnostics for tests (never read by gameplay).
var applies: int = 0
var drawn_instances: int = 0
var culled_uprights: int = 0
var bounds_updates: int = 0
var hidden_by_eviction := false

var _ground: MeshInstance3D = null
var _material: ShaderMaterial = null
var _view: MultiMeshInstance3D = null
var _anchors := PackedVector2Array()
var _anchors_dropped: int = 0
var _records: Array = []
var _box_min := Vector3.ZERO
var _box_max := Vector3.ZERO
var _box_empty := true
var _has_ground := false


static func applies_to(definition: HazardDefinition, hazard_shape: HazardShape) -> bool:
	if definition == null or hazard_shape == null:
		return false
	match definition.id:
		CLEAVE_ID:
			return hazard_shape.kind == HazardShape.Kind.SECTOR and hazard_shape.style == HazardShape.Style.BLADE
		FURROW_ID:
			return hazard_shape.kind == HazardShape.Kind.LANE and hazard_shape.style == HazardShape.Style.BONES
		RING_ID:
			return hazard_shape.kind == HazardShape.Kind.ARC and hazard_shape.style == HazardShape.Style.BONES
	return false


static func upright_kind_of(hazard_shape: HazardShape) -> int:
	var shape_kind := hazard_shape.kind if hazard_shape != null else -1
	if shape_kind == HazardShape.Kind.SECTOR:
		return Art.Kind.SICKLE
	if shape_kind == HazardShape.Kind.LANE:
		return Art.Kind.SPIKE
	return Art.Kind.RIB


static func texel_size(kind: int) -> float:
	# The ONE per-kind physical texel size of an upright quad (see SPIKE_TEXEL).
	return SPIKE_TEXEL if kind == Art.Kind.SPIKE else Art.PIXEL_SIZE


func setup(definition: HazardDefinition, hazard_shape: HazardShape) -> void:
	# Call once before add_child (the hazard's _build_visual()).
	piece = hazard_shape
	hazard_id = definition.id if definition != null else &""
	detached = detach_new
	name = "PursuerPixelView"
	add_to_group(GROUP)
	Art.prewarm()
	_ground = MeshInstance3D.new()
	_ground.name = "PursuerGround"
	_ground.mesh = Art.ground_plane()
	_material = Art.new_ground_material(piece)
	_ground.material_override = _material
	_ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ground.visible = false
	var box := Art.ground_bounds(piece)
	_has_ground = box.has_area()
	if _has_ground:
		var center := box.get_center()
		_ground.transform = Transform3D(Basis.from_scale(Vector3(box.size.x, 1.0, box.size.y)),
			Vector3(center.x, GROUND_LIFT, center.y))
	add_child(_ground)
	_plan_anchors()
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = Art.upright_quad()
	multimesh.instance_count = MAX_UPRIGHT
	multimesh.visible_instance_count = 0
	_view = MultiMeshInstance3D.new()
	_view.name = "PursuerAtlasView"
	_view.multimesh = multimesh
	_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_view.custom_aabb = AABB(-Vector3.ONE * BOUNDS_MARGIN, Vector3.ONE * BOUNDS_MARGIN * 2.0)
	_view.visible = false
	add_child(_view)


# ---------------------------------------------------------------- anchors --

func _plan_anchors() -> void:
	# Deterministic local feet (see GEOMETRY); at most the kind's cap.
	_anchors.clear()
	_anchors_dropped = 0
	if piece == null:
		return
	match piece.kind:
		HazardShape.Kind.SECTOR:
			for index in range(MAX_SICKLES):
				var angle := piece.facing - piece.half_angle + piece.half_angle * 2.0 * (0.2 + 0.3 * float(index))
				var radial := Vector2(cos(angle), sin(angle))
				_try_anchor(radial * piece.radius * SICKLE_SHARE, radial, SICKLE_CLEAR, MAX_SICKLES)
		HazardShape.Kind.LANE:
			var axis := piece.direction()
			var side := Vector2(-axis.y, axis.x)
			var desired := maxi(floori(piece.length / SPIKE_SPACING), 1)
			var count := mini(desired, MAX_SPIKES)
			# Planned anchors beyond the cap are decoration dropped by the budget:
			# counted BEFORE the clamp (placement still uses `count` only).
			_anchors_dropped += desired - count
			for index in range(count):
				var along := piece.length * (float(index) + 0.5) / float(count)
				var wobble := piece.half_width * SPIKE_WOBBLE * (1.0 if index % 2 == 0 else -1.0)
				_try_anchor(axis * along + side * wobble, axis, SPIKE_CLEAR, MAX_SPIKES)
		HazardShape.Kind.ARC:
			var middle := (piece.inner_radius + piece.outer_radius) * 0.5
			var usable := piece.sweep * middle - 2.0 * RIB_END_MARGIN
			if usable < 0.0:
				return
			var desired := maxi(floori(usable / RIB_SPACING) + 1, 1)
			var count := mini(desired, MAX_RIBS)
			# See LANE: the excess over the cap is counted before the clamp.
			_anchors_dropped += desired - count
			for index in range(count):
				var share := 0.5 if count == 1 else float(index) / float(count - 1)
				var angle := piece.start_angle + (RIB_END_MARGIN + usable * share) / middle
				var radial := Vector2(cos(angle), sin(angle))
				_try_anchor(radial * middle, radial, RIB_CLEAR, MAX_RIBS)


func _try_anchor(foot: Vector2, axis: Vector2, clearance: float, limit: int) -> void:
	var across := Vector2(-axis.y, axis.x)
	for probe: Vector2 in [Vector2.ZERO, axis * clearance, -axis * clearance, across * clearance, -across * clearance]:
		if not Art.local_inside(piece, foot + probe):
			_anchors_dropped += 1
			return
	if _anchors.size() >= mini(limit, MAX_UPRIGHT):
		_anchors_dropped += 1
		return
	_anchors.append(foot)


# ------------------------------------------------------------------ apply --

func apply(phase: int, phase_time: float, warning_seconds: float, fade_seconds: float, evicted: bool) -> void:
	# The ONLY entry point that changes the look (see TIME).
	if detached:
		return
	applies += 1
	var step := floori(maxf(phase_time, 0.0) * FPS)
	upright_phase = Art.PHASE_HIDDEN
	upright_step = -1
	fade_share = 0.0
	if evicted and phase >= PHASE_FADING:
		hidden_by_eviction = true
		_set_ground(Art.PHASE_HIDDEN, 0, 0, false)
	else:
		match phase:
			PHASE_WARNING:
				var progress := clampf(phase_time / maxf(warning_seconds, 0.001), 0.0, 1.0)
				var stage := mini(Art.WARN_STAGES - 1, floori(progress * float(Art.WARN_STAGES)))
				_set_ground(Art.PHASE_WARNING, stage, 0, progress >= Art.HOT_FROM and step % 2 == 1)
			PHASE_ACTIVE:
				seen_active = true
				_set_ground(Art.PHASE_ACTIVE, Art.WARN_STAGES - 1, step % Art.ACTIVE_FRAMES, false)
				upright_phase = Art.PHASE_ACTIVE
				upright_step = step
			PHASE_FADING:
				# A natural fade always followed a real ACTIVE phase (a long frame
				# may have skipped drawing it): harmless remnant / rubble only.
				seen_active = true
				fade_share = clampf(phase_time / maxf(fade_seconds, 0.001), 0.0, 1.0)
				_set_ground(Art.PHASE_FADING, Art.WARN_STAGES - 1, mini(Art.FADE_FRAMES - 1, floori(fade_share * float(Art.FADE_FRAMES))),
					false)
				upright_phase = Art.PHASE_FADING
				upright_step = step
			_:
				_set_ground(Art.PHASE_HIDDEN, 0, 0, false)
	_sync()


func _set_ground(phase: int, stage: int, frame_index: int, hot: bool) -> void:
	if _ground == null:
		return
	if phase != ground_phase:
		ground_phase = phase
		_material.set_shader_parameter(&"phase", phase)
	if stage != ground_stage:
		ground_stage = stage
		_material.set_shader_parameter(&"stage", stage)
	if frame_index != ground_frame:
		ground_frame = frame_index
		_material.set_shader_parameter(&"frame", frame_index)
	if hot != hot_on:
		hot_on = hot
		_material.set_shader_parameter(&"hot", 1 if hot else 0)
	_ground.visible = phase != Art.PHASE_HIDDEN and _has_ground


func upright_frame(index: int) -> int:
	# The atlas frame of anchor `index` right now (-1 = not drawn), a pure
	# function of the piece's phase / step (see PHASE -> LOOK).
	if upright_step < 0 or piece == null:
		return -1
	match piece.kind:
		HazardShape.Kind.SECTOR:
			if upright_phase != Art.PHASE_ACTIVE:
				return -1
			var local_step := upright_step - index
			return local_step if local_step >= 0 and local_step < Art.frame_count(Art.Kind.SICKLE) else -1
		HazardShape.Kind.LANE:
			if upright_phase == Art.PHASE_FADING:
				return Art.SPIKE_BROKEN if fade_share < 0.5 else Art.SPIKE_RUBBLE
			var local_step := upright_step - (index % 2)
			if local_step < 0:
				return -1
			return mini(local_step, Art.SPIKE_FULL)
		HazardShape.Kind.ARC:
			if upright_phase == Art.PHASE_FADING:
				return Art.RIB_COLLAPSE if fade_share < 0.5 else Art.RIB_RUBBLE
			return Art.RIB_LOW if upright_step == 0 else Art.RIB_HIGH
	return -1


func _sync() -> void:
	if _view == null:
		return
	var multimesh := _view.multimesh
	_records.clear()
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null or upright_step < 0 or _anchors.is_empty():
		multimesh.visible_instance_count = 0
		drawn_instances = 0
		_view.visible = false
		return
	# The camera basis expressed in the view's LOCAL space: every instance is
	# written in local coordinates (exact far from the origin).
	var facing := _view.global_basis.orthonormalized().inverse() * camera.global_basis.orthonormalized()
	var kind := upright_kind_of(piece)
	var variants := Art.variant_count(kind)
	var index := 0
	_box_empty = true
	for anchor_index in range(_anchors.size()):
		var frame_index := upright_frame(anchor_index)
		if frame_index < 0:
			continue
		var entry := Art.cell(kind, anchor_index % variants, frame_index)
		index = _write(multimesh, index, entry, _anchors[anchor_index], facing, [kind, anchor_index % variants, frame_index])
	multimesh.visible_instance_count = index
	drawn_instances = index
	_view.visible = index > 0
	if not _box_empty and _box_min.is_finite() and _box_max.is_finite():
		var box := AABB(_box_min, _box_max - _box_min).grow(BOUNDS_MARGIN)
		if box != _view.custom_aabb:
			_view.custom_aabb = box
			bounds_updates += 1


func _write(multimesh: MultiMesh, index: int, entry: Array, foot: Vector2, facing: Basis, key: Array) -> int:
	if index >= multimesh.instance_count or entry.size() < 3:
		return index
	var rect: Rect2i = entry[0]
	var pivot: Vector2 = entry[1]
	var uv: Rect2 = entry[2]
	var texel := texel_size(int(key[0]))
	var width := float(rect.size.x) * texel
	var height := float(rect.size.y) * texel
	var point := Vector3(foot.x, FOOT_LIFT, foot.y)
	var center := point + facing.x * ((float(rect.size.x) * 0.5 - pivot.x) * texel) \
		+ facing.y * ((pivot.y - float(rect.size.y) * 0.5) * texel) + facing.z * FRONT_NUDGE
	var placed := Transform3D(Basis(facing.x * width, facing.y * height, facing.z), center)
	if not _covers_only_own_piece(placed, -facing.z):
		culled_uprights += 1
		return index
	multimesh.set_instance_transform(index, placed)
	multimesh.set_instance_custom_data(index, Color(uv.position.x, uv.position.y, uv.size.x, uv.size.y))
	_records.append({"kind": int(key[0]), "variant": int(key[1]), "frame": int(key[2]), "foot": foot, "placed": placed})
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


func _covers_only_own_piece(placed: Transform3D, forward: Vector3) -> bool:
	# See GEOMETRY: the quad's ground shadow along the view direction (corners
	# and edge midpoints) must lie inside the exact piece.
	for corner: Vector2 in [Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5),
			Vector2(0.0, -0.5), Vector2(0.5, 0.0), Vector2(0.0, 0.5), Vector2(-0.5, 0.0)]:
		var local := placed * Vector3(corner.x, corner.y, 0.0)
		var ground := Vector2(local.x, local.z)
		if forward.y < -0.05:
			var travel := -local.y / forward.y
			ground = Vector2(local.x + forward.x * travel, local.z + forward.z * travel)
		if not Art.local_inside(piece, ground):
			return false
	return true


func refresh() -> void:
	# Re-writes the instance buffer for the live camera (no state change).
	_sync()


# ------------------------------------------------------------ diagnostics --

func ground_node() -> MeshInstance3D:
	return _ground


func view_node() -> MultiMeshInstance3D:
	return _view


func anchors() -> PackedVector2Array:
	return _anchors


func anchors_dropped() -> int:
	return _anchors_dropped


func records() -> Array:
	# The instances drawn by the last redraw (kind, variant, frame, local foot,
	# local quad transform); bounded by MAX_UPRIGHT.
	return _records


func has_ground() -> bool:
	return _has_ground


func danger_visible() -> bool:
	# The warning or the live piece (never a remnant / rubble or hidden piece).
	return _ground != null and _ground.visible and (ground_phase == Art.PHASE_WARNING or ground_phase == Art.PHASE_ACTIVE)


func ground_state() -> Dictionary:
	if _material == null:
		return {}
	return {"visible": _ground.visible, "phase": int(_material.get_shader_parameter(&"phase")),
		"stage": int(_material.get_shader_parameter(&"stage")), "frame": int(_material.get_shader_parameter(&"frame")),
		"hot": int(_material.get_shader_parameter(&"hot")), "shape": int(_material.get_shader_parameter(&"shape")),
		"radius": float(_material.get_shader_parameter(&"radius")), "facing": float(_material.get_shader_parameter(&"facing")),
		"half_angle": float(_material.get_shader_parameter(&"half_angle")),
		"lane_length": float(_material.get_shader_parameter(&"lane_length")),
		"lane_half_width": float(_material.get_shader_parameter(&"lane_half_width")),
		"inner_radius": float(_material.get_shader_parameter(&"inner_radius")),
		"outer_radius": float(_material.get_shader_parameter(&"outer_radius")),
		"start_angle": float(_material.get_shader_parameter(&"start_angle")),
		"sweep": float(_material.get_shader_parameter(&"sweep")), "clipped": int(_material.get_shader_parameter(&"clipped")),
		"clip_rect": _material.get_shader_parameter(&"clip_rect"), "plane_center": _material.get_shader_parameter(&"plane_center"),
		"half_size": _material.get_shader_parameter(&"half_size"), "transform": _ground.transform}


func snapshot() -> Dictionary:
	return {"id": hazard_id, "ground_phase": ground_phase, "ground_stage": ground_stage, "ground_frame": ground_frame,
		"hot": hot_on, "upright_phase": upright_phase, "upright_step": upright_step, "anchors": _anchors.size(),
		"anchors_dropped": _anchors_dropped, "drawn": drawn_instances, "culled": culled_uprights, "seen_active": seen_active,
		"hidden_by_eviction": hidden_by_eviction}
