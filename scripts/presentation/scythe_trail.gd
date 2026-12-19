extends Node3D

# ---------------------------------------------------------------------------
# ScytheTrail: cosmetic motion accent of the Player's scythe swing. Pure
# presentation: never reads input, autoloads, contact, damage or timing.
#   STANDARD  one short, narrow, tapered steel track riding the middle of the
#             REAL cutting edge, stepped (pixel-art) colour bands, gone about
#             0.1 s after the cut.
#   TITAN     two dual-tone tracks on the actual (already scaled) blade: an
#             ivory core on the outer edge banding into accent and violet, plus
#             a narrower accent-to-violet inner track. At PUNCH_AT a bright
#             diamond core flash rides the blade, and a handful of tiny unshaded
#             diamond voxels peel off the edge on brief ballistic paths with
#             stepped fades. The accent drives every tint (violet = accent hue +90deg).
# POOL: built once in setup(): TRACKS Trail3D + GLINTS voxels + 1 flash, three
# gradients, one curve, one mesh, three materials. strike() and _process() only
# set properties: no node or resource allocation per attack or per frame.
# CLOCK: _process with inherited pause; it runs only while an effect lives
# (idle = hidden, not emitting, not processing: no idle trail or jitter).
# CONTINUITY: retrigger, swing hidden, pause, a grip jump > TELEPORT_STEP or a
# blade jump > JUMP_RATIO x its radius within one frame, and clear() all drop
# the old points and restart from the current pose: never a line across a gap.
# ---------------------------------------------------------------------------

# Swing-local blade (grip = swing origin). The outer cutting edge is a crescent
# EDGE_OUTER -> EDGE_MID -> EDGE_TIP (quadratic Bezier; EDGE_CTRL makes
# _edge(0.5) == EDGE_MID).
const EDGE_OUTER := Vector3(0.0, 0.0, -1.88)
const EDGE_MID := Vector3(0.6, 0.0, -1.67)
const EDGE_TIP := Vector3(0.94, 0.0, -1.045)
const EDGE_CTRL := EDGE_MID * 2.0 - (EDGE_OUTER + EDGE_TIP) * 0.5
# Edge parameter of each track: standard (track 0 only) / Titan core, inner.
const NORMAL_T := 0.5
const TITAN_T: Array[float] = [0.3, 0.78]
# Widths in metres at swing scale 1 (multiplied by the swing's real scale).
const NORMAL_WIDTH := 0.066
const TITAN_WIDTH: Array[float] = [0.14, 0.075]
const PUNCH_WIDEN := 1.4
const MIN_SECTION := 0.03
const TEXEL := WorldPixel.SIZE

const TRACKS := 2
const GLINTS := 8
# Titan cut progress at which glints peel off (two at the punch).
const GLINT_AT: Array[float] = [0.24, 0.36, 0.36, 0.5, 0.64, 0.8]
const PUNCH_AT := 0.36
const GLINT_STEP := 0.1
const FLASH_STEP := 0.04
const GLINT_SIZES: Array[float] = [1.6, 1.2, 0.8]
const FLASH_SIZES: Array[float] = [4.5, 3.0, 1.8]
const FADES: Array[float] = [0.0, 0.35, 0.65]
const GRAVITY := 9.0

# Trail lifetime = cut seconds x ratio, clamped (faster attacks = shorter).
const LIFE_RATIO := 0.45
const LIFE_RANGE := Vector2(0.05, 0.11)
const TITAN_LIFE_RATIO := 0.6
const TITAN_LIFE_RANGE := Vector2(0.08, 0.18)
const WHIRL_FACTOR := 0.5
# A moving player may drag a fading trail at most this far (lifetime capped).
const MAX_SMEAR := 0.35
const TELEPORT_STEP := 1.5
const JUMP_RATIO := 1.2
const END_MARGIN := 0.05

const DEFAULT_ACCENT := Color(0.45, 0.95, 1.0)
const IVORY := Color(1.0, 0.97, 0.86)
const NORMAL_BANDS: Array[Color] = [Color(1.0, 1.0, 1.0, 0.85), Color(0.8, 0.86, 0.94, 0.55),
	Color(0.58, 0.64, 0.76, 0.25), Color(0.58, 0.64, 0.76, 0.0)]
# Stepped colour bands (constant interpolation). Symmetric offsets, so a
# mirrored head direction only reverses the colour order.
const BANDS: Array[float] = [0.0, 0.22, 0.5, 0.78]
# ASSUMPTION: offset 0 of color_gradient / width_curve is the newest point
# (the blade). Flip if native Trail3D maps the other way.
const HEAD_FIRST := true

var swing: Node3D = null
var tracks: Array[Trail3D] = []
var glints: Array[MeshInstance3D] = []
var flash: MeshInstance3D = null
var accent := DEFAULT_ACCENT

var _grad_normal: Gradient
var _grad_core: Gradient
var _grad_rim: Gradient
var _core_mat: StandardMaterial3D
var _accent_mat: StandardMaterial3D
var _diamond := Basis.IDENTITY
var _glint_age := PackedFloat32Array()
var _glint_vel := PackedVector3Array()
var _titan := false
var _age := 0.0
var _cut := 0.0
var _life := 0.0
var _scale := 1.0
var _anchor := true
var _tracked := false
var _prev_root := Vector3.ZERO
var _prev_point := Vector3.ZERO
var _blade_vel := Vector3.ZERO
var _glint_next := 0
var _punched := false
var _flash_age := -1.0

# Diagnostics (tests only).
var strikes := 0
var clears := 0
var reanchors := 0
var glints_spawned := 0
var flashes := 0
var peak_glints := 0


func setup(target: Node3D) -> void:
	# Once, after add_child under the Player. target = weapon_mesh (the swing).
	swing = target
	set_process(false)
	if not tracks.is_empty():
		return
	_grad_normal = _band_gradient()
	_paint(_grad_normal, NORMAL_BANDS[0], NORMAL_BANDS[1], NORMAL_BANDS[2], NORMAL_BANDS[3])
	_grad_core = _band_gradient()
	_grad_rim = _band_gradient()
	var taper := Curve.new()
	var head := 0.0 if HEAD_FIRST else 1.0
	taper.add_point(Vector2(head, 1.0), 0.0, 0.0, Curve.TANGENT_LINEAR, Curve.TANGENT_LINEAR)
	taper.add_point(Vector2(0.5, 0.55), 0.0, 0.0, Curve.TANGENT_LINEAR, Curve.TANGENT_LINEAR)
	taper.add_point(Vector2(1.0 - head, 0.12), 0.0, 0.0, Curve.TANGENT_LINEAR, Curve.TANGENT_LINEAR)
	var trail_mat := _unshaded(Color.WHITE, true)
	_core_mat = _unshaded(IVORY, false)
	_accent_mat = _unshaded(DEFAULT_ACCENT, false)
	for index in TRACKS:
		var trail := Trail3D.new()
		trail.name = "BladeTrack%d" % index
		trail.top_level = true
		trail.visible = false
		trail.emitting = false
		trail.color = Color.WHITE
		trail.width_curve = taper
		trail.material_override = trail_mat
		trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(trail)
		tracks.append(trail)
	var voxel := BoxMesh.new()
	voxel.size = Vector3.ONE * TEXEL
	_diamond = Basis.from_euler(Vector3(PI * 0.25, PI * 0.25, 0.0))
	for index in GLINTS:
		glints.append(_voxel(voxel, "Glint%d" % index))
	flash = _voxel(voxel, "CoreFlash")
	_glint_age.resize(GLINTS)
	_glint_vel.resize(GLINTS)


func strike(seconds: float, titan: bool, accent_color: Color, whirlwind: bool) -> void:
	# Called right after the forward-cut tween is set; seconds = its duration.
	if tracks.is_empty() or swing == null or not is_instance_valid(swing) or not swing.is_inside_tree():
		return
	strikes += 1
	_titan = titan
	_cut = clampf(seconds, 0.03, 1.5) if is_finite(seconds) else 0.2
	_age = 0.0
	_glint_next = 0
	_punched = false
	_flash_age = -1.0
	flash.visible = false
	_scale = _swing_scale()
	var ratio := (TITAN_LIFE_RATIO if titan else LIFE_RATIO) * (WHIRL_FACTOR if whirlwind else 1.0)
	var bounds := TITAN_LIFE_RANGE if titan else LIFE_RANGE
	_life = clampf(_cut * ratio, bounds.x, bounds.y)
	var valid := accent_color.a > 0.01 and is_finite(accent_color.r + accent_color.g + accent_color.b)
	accent = Color(accent_color, 1.0) if valid else DEFAULT_ACCENT
	if titan:
		var violet := Color.from_hsv(fposmod(accent.h + 0.25, 1.0), clampf(accent.s, 0.45, 0.75), clampf(accent.v, 0.6, 1.0))
		_paint(_grad_core, IVORY, IVORY.lerp(accent, 0.5), Color(accent, 0.75), Color(violet, 0.35))
		_paint(_grad_rim, Color(accent, 0.85), Color(violet, 0.6), Color(violet.darkened(0.35), 0.3), Color(violet, 0.0))
		_accent_mat.albedo_color = accent
	else:
		# Preserve the white cutting edge and tint only its fading trail.
		var tint := Color(0.82, 0.67, 1.0) if accent == Color.WHITE else accent
		_paint(_grad_normal, NORMAL_BANDS[0], Color(IVORY.lerp(tint, 0.65), NORMAL_BANDS[1].a),
			Color(tint, NORMAL_BANDS[2].a), Color(tint, NORMAL_BANDS[3].a))
	for index in TRACKS:
		# Retrigger: old points are dropped before anything new is emitted.
		var trail := tracks[index]
		trail.emitting = false
		trail.clear()
		trail.visible = index == 0 or titan
		trail.color_gradient = (_grad_core if index == 0 else _grad_rim) if titan else _grad_normal
		trail.lifetime = _life
		trail.width = _track_width(index)
		trail.min_section_length = MIN_SECTION * _scale
	_anchor = true
	_tracked = false
	set_process(true)


func clear() -> void:
	# Combat disabled / travel: everything ends now.
	clears += 1
	_stop()


func _process(delta: float) -> void:
	if swing == null or not is_instance_valid(swing) or not swing.is_inside_tree():
		clear()
		return
	var step := delta if is_finite(delta) and delta > 0.0 else 0.0
	_age += step
	var xf := swing.global_transform
	var blade := xf * EDGE_MID
	# Emits through the frame in which the cut ends (captures the final pose).
	var cutting := _age - step <= _cut and swing.is_visible_in_tree()
	var speed := 0.0
	if _tracked and step > 0.0:
		var moved := xf.origin - _prev_root
		var swept := blade - _prev_point - moved
		if moved.length() > TELEPORT_STEP or swept.length() > JUMP_RATIO * (blade - xf.origin).length():
			_break_trail()
		else:
			_blade_vel = (blade - _prev_point) / step
			speed = moved.length() / step
	_tracked = true
	_prev_root = xf.origin
	_prev_point = blade
	var life := _life
	if speed > 0.01:
		life = clampf(MAX_SMEAR * _scale / speed, minf(0.04, _life), _life)
	var frame := xf.basis.orthonormalized()
	var punch := _flash_age >= 0.0 and _flash_age < FLASH_STEP
	for index in TRACKS:
		var trail := tracks[index]
		if not trail.visible:
			continue
		if cutting:
			# Transform first, then clear: a stale sample never survives an anchor.
			trail.global_transform = Transform3D(frame, xf * _edge(_track_t(index)))
			if _anchor:
				trail.clear()
		trail.emitting = cutting
		trail.lifetime = life
		trail.width = _track_width(index) * (PUNCH_WIDEN if punch and index == 0 else 1.0)
	_anchor = not cutting
	if _titan and cutting:
		var progress := _age / _cut
		if not _punched and progress >= PUNCH_AT:
			_punched = true
			_flash_age = 0.0
			flash.visible = true
			flashes += 1
		while _glint_next < GLINT_AT.size() and progress >= GLINT_AT[_glint_next]:
			_spawn_glint(xf)
			_glint_next += 1
	_update_flash(xf, step)
	var live := _update_glints(step)
	if _age > _cut + _life + END_MARGIN and live == 0 and _flash_age < 0.0:
		_stop()


func _notification(what: int) -> void:
	# Pause: drop the points; the first unpaused frame re-anchors (no line
	# across whatever moved meanwhile).
	if what == NOTIFICATION_PAUSED and is_processing():
		_break_trail()


func _break_trail() -> void:
	for trail in tracks:
		trail.clear()
	_anchor = true
	_tracked = false
	reanchors += 1


func _stop() -> void:
	for trail in tracks:
		trail.emitting = false
		trail.clear()
		trail.visible = false
	for glint in glints:
		glint.visible = false
	if flash != null:
		flash.visible = false
	_flash_age = -1.0
	_anchor = true
	_tracked = false
	set_process(false)


func _spawn_glint(xf: Transform3D) -> void:
	# A free voxel, else the oldest one (fixed pool).
	var slot := 0
	var oldest := -1.0
	for index in GLINTS:
		if not glints[index].visible:
			slot = index
			break
		if _glint_age[index] > oldest:
			oldest = _glint_age[index]
			slot = index
	var h := _hash(1)
	var k := _hash(2)
	var at := xf * _edge(0.12 + 0.76 * h)
	var outward := at - xf.origin
	outward.y = 0.0
	outward = outward.normalized() if outward.length_squared() > 0.0001 else Vector3.ZERO
	_glint_vel[slot] = _blade_vel.limit_length(6.0 * _scale) * 0.3 + outward * (1.0 + 1.2 * k) * _scale \
		+ Vector3.UP * (1.6 + 0.8 * h) * _scale
	_glint_age[slot] = 0.0
	glints[slot].transform = Transform3D(_diamond * (TEXEL * GLINT_SIZES[0] * _scale), at)
	glints[slot].visible = true
	glints_spawned += 1


func _update_glints(step: float) -> int:
	var live := 0
	for index in GLINTS:
		var glint := glints[index]
		if not glint.visible:
			continue
		var stage := int(_glint_age[index] / GLINT_STEP)
		if stage >= 3:
			glint.visible = false
			continue
		var velocity := _glint_vel[index]
		velocity.y -= GRAVITY * _scale * step
		_glint_vel[index] = velocity
		glint.transform = Transform3D(_diamond * (TEXEL * GLINT_SIZES[stage] * _scale), glint.transform.origin + velocity * step)
		glint.transparency = FADES[stage]
		glint.material_override = _core_mat if stage == 0 else _accent_mat
		_glint_age[index] += step
		live += 1
	peak_glints = maxi(peak_glints, live)
	return live


func _update_flash(xf: Transform3D, step: float) -> void:
	# The core flash rides the blade's core point in three stepped stages.
	if _flash_age < 0.0:
		return
	var stage := int(_flash_age / FLASH_STEP)
	if stage >= 3 or not swing.is_visible_in_tree():
		flash.visible = false
		_flash_age = -1.0
		return
	flash.transform = Transform3D(_diamond * (TEXEL * FLASH_SIZES[stage] * _scale), xf * _edge(TITAN_T[0]))
	flash.transparency = FADES[stage]
	flash.material_override = _core_mat if stage == 0 else _accent_mat
	_flash_age += step


static func _edge(t: float) -> Vector3:
	# Swing-local point on the outer cutting edge (0 outer .. 1 tip).
	var u := 1.0 - t
	return EDGE_OUTER * (u * u) + EDGE_CTRL * (2.0 * u * t) + EDGE_TIP * (t * t)


func _track_t(index: int) -> float:
	return TITAN_T[index] if _titan else NORMAL_T


func _track_width(index: int) -> float:
	return (TITAN_WIDTH[index] if _titan else NORMAL_WIDTH) * _scale


func _swing_scale() -> float:
	# The swing's real (uniform) world scale: applied once, to widths and voxels.
	var s := swing.global_basis.get_scale()
	var mean := (absf(s.x) + absf(s.y) + absf(s.z)) / 3.0
	return mean if is_finite(mean) and mean > 0.01 else 1.0


func _hash(salt: int) -> float:
	# Deterministic variety (no RNG).
	return fposmod(sin(float(strikes * 31 + _glint_next * 7 + salt) * 12.9898) * 43758.5453, 1.0)


func band_color(track: int, band: int) -> Color:
	# Tests: colour band 0 (head) .. 3 (tail) of a track's current gradient.
	return tracks[track].color_gradient.get_color(band if HEAD_FIRST else 3 - band)


func diagnostics() -> Dictionary:
	var shown := 0
	for trail in tracks:
		shown += 1 if trail.visible else 0
	var live := 0
	for glint in glints:
		live += 1 if glint.visible else 0
	return {"active": is_processing(), "titan": _titan, "age": _age, "cut": _cut, "life": _life, "scale": _scale,
		"accent": accent, "tracks": shown, "glints": live, "flash": flash != null and flash.visible, "strikes": strikes,
		"clears": clears, "reanchors": reanchors, "glints_spawned": glints_spawned, "flashes": flashes,
		"peak_glints": peak_glints, "pool": get_child_count()}


static func _band_gradient() -> Gradient:
	var gradient := Gradient.new()
	gradient.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CONSTANT
	gradient.offsets = PackedFloat32Array(BANDS)
	gradient.colors = PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE])
	return gradient


static func _paint(gradient: Gradient, c0: Color, c1: Color, c2: Color, c3: Color) -> void:
	# In-place recolour (no allocation); band 0 = head.
	for point in 4:
		var band := point if HEAD_FIRST else 3 - point
		gradient.set_color(point, c0 if band == 0 else (c1 if band == 1 else (c2 if band == 2 else c3)))


static func _unshaded(color: Color, vertex_color: bool) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.vertex_color_use_as_albedo = vertex_color
	material.albedo_color = color
	return material


func _voxel(mesh: Mesh, label: String) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = label
	node.mesh = mesh
	node.top_level = true
	node.visible = false
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.material_override = _core_mat
	add_child(node)
	return node
