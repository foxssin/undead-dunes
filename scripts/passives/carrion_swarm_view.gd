extends Node3D

# ---------------------------------------------------------------------------
# CarrionSwarmView: the presentation of the Carrion Swarm passive
# (docs/ARCHITECTURE.md "Passives"). Presentation only: it never decides a
# hit. Every step the effect hands it the AUTHORITATIVE bird state of that
# step (sync_birds: phase, position, flat direction, phase age, floor height
# per slot), so each drawn vulture stands exactly where its swept glide is,
# and burst() is called in the step of every accepted hit at the struck
# enemy's aim point. Nothing is drawn while no wave is in flight (no idle or
# orbiting follower).
#
# FIXED BUDGETS (created once, reused, never grown):
#   MAX_BIRDS (Rules.MAX_BIRDS = 10)  undead vultures (FRAME_W x FRAME_H
#                      texels, full billboard): dark plum plumage with a
#                      sickly SPECTRAL green rim on the wing's leading edge
#                      and tail tips, a pale ruff, a bare neck, a bone-white
#                      skull head with an ember eye and a hooked beak,
#                      rasterized in code per frame. FRAMES: wings UP, MID,
#                      DOWN (the flap cycle UP-MID-DOWN-MID while diving in
#                      and climbing away), DIVE (wings swept back, nose down,
#                      the end of the descent) and STRIKE (wings flared,
#                      talons forward: the glide through the group).
#   MAX_BIRDS shadows  a flat dark ellipse on the floor under each bird
#                      (axis Y), larger and darker the lower the bird dives
#   MAX_FEATHERS (20)  spectral feathers, FEATHERS_PER_HIT per accepted hit
#                      on the struck aim point, fluttering down and fading
#                      (round-robin)
# Every sprite is unshaded and texture-filtered NEAREST; the birds and
# feathers ignore depth (a spectral swarm reads over enemies and scenery);
# nothing needs a post effect (Forward+ and GL Compatibility draw the same).
# Owned by the run's PassiveController and freed with the scene; clear()
# hides everything.
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/carrion_swarm_rules.gd")
const Formation := preload("res://scripts/passives/passive_formation.gd")

const MAX_BIRDS := Rules.MAX_BIRDS
const MAX_FEATHERS := 20
const FEATHERS_PER_HIT := 2
const FRAME_W := 24
const FRAME_H := 20
const FRAMES := 5
const FRAME_UP := 0
const FRAME_MID := 1
const FRAME_DOWN := 2
const FRAME_DIVE := 3
const FRAME_STRIKE := 4
const FLAP_CYCLE: Array[int] = [FRAME_UP, FRAME_MID, FRAME_DOWN, FRAME_MID]
const FLAP_FRAME_SECONDS := 0.06
# The last part of the descent (from this share on) shows the tucked dive.
const DIVE_FROM := 0.55
const BIRD_PIXEL := 0.06
const APPEAR_SECONDS := 0.06
const APPEAR_MIN_ALPHA := 0.6
const SHADOW_W := 16
const SHADOW_H := 8
const SHADOW_PIXEL := 0.06
const SHADOW_LIFT := 0.04
const SHADOW_MIN_SCALE := 0.55
const SHADOW_ALPHA := 0.6
const FEATHER_SIZE := 9
const FEATHER_FRAMES := 2
const FEATHER_PIXEL := 0.045
const FEATHER_SECONDS := 0.6
const FEATHER_FALL := 0.7
const FEATHER_DRIFT := 0.45
const FEATHER_SPREAD := 0.18
const FEATHER_FLUTTER_SECONDS := 0.1
# The body centre of a frame (texels); every part is drawn relative to it and
# a frame's tilt rotates around it. The art faces RIGHT.
const CENTRE := Vector2(11.0, 12.0)
const SHOULDER := Vector2(0.0, -1.0)
# Wing angle (degrees, image space: 0 = right, -90 = up), length and body
# tilt per frame.
const WING_ANGLES: Array[float] = [-100.0, -160.0, 150.0, 172.0, -140.0]
const WING_LENGTHS: Array[int] = [9, 9, 9, 8, 9]
const TILTS: Array[float] = [0.0, 0.0, 0.0, 24.0, 10.0]

const PLUMAGE := Color(0.19, 0.12, 0.2)
const PLUMAGE_LIGHT := Color(0.36, 0.24, 0.33)
const RUFF := Color(0.78, 0.74, 0.7)
const NECK := Color(0.72, 0.46, 0.5)
const BONE := Color(0.94, 0.9, 0.76)
const EYE := Color(1.0, 0.32, 0.2)
const BEAK := Color(0.5, 0.44, 0.32)
const TALON := Color(0.88, 0.82, 0.62)
const SPECTRAL := Color(0.58, 1.0, 0.52)
const SPECTRAL_DIM := Color(0.36, 0.72, 0.36)
const SHADOW := Color(0.03, 0.01, 0.04)
const CONTOUR := Color(0.04, 0.02, 0.05, 1.0)

var birds: Array[Sprite3D] = []
var shadows: Array[Sprite3D] = []
var feathers: Array[Sprite3D] = []
var view_basis: Basis = Formation.default_view_basis()
var _phase := PackedInt32Array()
var _feather_age := PackedFloat64Array()
var _feather_from := PackedVector3Array()
var _feather_side := PackedVector3Array()
var _next_feather: int = 0
# Diagnostics.
var syncs: int = 0
var bursts: int = 0
var feathers_shown: int = 0
var max_birds_drawn: int = 0


func _ready() -> void:
	name = "CarrionSwarmView"
	top_level = true
	_phase.resize(MAX_BIRDS)
	_phase.fill(Rules.PHASE_IDLE)
	var sheet := ImageTexture.create_from_image(bird_sheet())
	var shadow_texture := ImageTexture.create_from_image(shadow_image())
	for index in range(MAX_BIRDS):
		var bird := Sprite3D.new()
		bird.name = "Vulture%d" % index
		bird.texture = sheet
		bird.hframes = FRAMES
		bird.frame = FRAME_MID
		bird.pixel_size = BIRD_PIXEL
		bird.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		bird.no_depth_test = true
		bird.render_priority = 2
		_pixel(bird)
		add_child(bird)
		birds.append(bird)
		var shadow := Sprite3D.new()
		shadow.name = "Shadow%d" % index
		shadow.texture = shadow_texture
		shadow.pixel_size = SHADOW_PIXEL
		shadow.axis = Vector3.AXIS_Y
		shadow.billboard = BaseMaterial3D.BILLBOARD_DISABLED
		shadow.render_priority = 0
		_pixel(shadow)
		add_child(shadow)
		shadows.append(shadow)
	var feather_sheet := ImageTexture.create_from_image(feather_sheet_image())
	_feather_age.resize(MAX_FEATHERS)
	_feather_age.fill(-1.0)
	_feather_from.resize(MAX_FEATHERS)
	_feather_side.resize(MAX_FEATHERS)
	for index in range(MAX_FEATHERS):
		var feather := Sprite3D.new()
		feather.name = "Feather%d" % index
		feather.texture = feather_sheet
		feather.hframes = FEATHER_FRAMES
		feather.pixel_size = FEATHER_PIXEL
		feather.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		feather.no_depth_test = true
		feather.render_priority = 3
		_pixel(feather)
		add_child(feather)
		feathers.append(feather)


func _pixel(sprite: Sprite3D) -> void:
	sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	sprite.shaded = false
	sprite.double_sided = true
	sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sprite.visible = false


func set_view_basis(camera_frame: Basis) -> void:
	view_basis = camera_frame.orthonormalized()


func sync_birds(phases: PackedInt32Array, positions: PackedVector3Array, directions: PackedVector3Array,
		ages: PackedFloat64Array, floors: PackedFloat64Array) -> void:
	# The effect's authoritative bird state of THIS step (see header).
	syncs += 1
	var drawn := 0
	for slot in range(MAX_BIRDS):
		var phase: int = phases[slot] if slot < phases.size() else Rules.PHASE_IDLE
		_phase[slot] = phase
		var bird := birds[slot]
		var shadow := shadows[slot]
		if phase == Rules.PHASE_IDLE or phase == Rules.PHASE_WAIT or slot >= positions.size():
			bird.visible = false
			shadow.visible = false
			continue
		var at := positions[slot]
		var age := ages[slot]
		var floor_y := floors[slot]
		bird.position = at
		bird.frame = frame_for(phase, age, slot)
		# The art faces RIGHT; mirror it when the bird flies leftwards on screen.
		bird.flip_h = Formation.screen_offset(directions[slot], view_basis).x < 0.0
		var alpha := alpha_for(phase, age)
		bird.modulate = Color(1, 1, 1, alpha)
		bird.visible = true
		# The dive shadow: on the floor under the bird, larger and darker the
		# lower it flies.
		var near := clampf(1.0 - (at.y - floor_y) / (Rules.SKY_HEIGHT + Rules.AIM_HEIGHT), 0.0, 1.0)
		var size := lerpf(SHADOW_MIN_SCALE, 1.0, near)
		shadow.position = Vector3(at.x, floor_y + SHADOW_LIFT, at.z)
		shadow.scale = Vector3(size, size, size)
		shadow.modulate = Color(1, 1, 1, SHADOW_ALPHA * (0.35 + 0.65 * near) * alpha)
		shadow.visible = true
		drawn += 1
	max_birds_drawn = maxi(max_birds_drawn, drawn)


func burst(at: Vector3, direction: Vector3) -> void:
	# Spectral feathers on a struck enemy's aim point (the step of its hit).
	bursts += 1
	var side := Vector3(direction.x, 0.0, direction.z).cross(Vector3.UP)
	side = side.normalized() if side.length_squared() > 1.0e-6 else Vector3.RIGHT
	for k in range(FEATHERS_PER_HIT):
		var index := _next_feather
		_next_feather = (_next_feather + 1) % MAX_FEATHERS
		var side_sign := -1.0 if k % 2 == 0 else 1.0
		_feather_age[index] = 0.0
		_feather_side[index] = side * side_sign
		_feather_from[index] = at + side * (side_sign * FEATHER_SPREAD) + Vector3.UP * (0.08 * float(k))
		var feather := feathers[index]
		feather.position = _feather_from[index]
		feather.frame = k % FEATHER_FRAMES
		feather.modulate = Color(1, 1, 1, 1)
		feather.visible = true
		feathers_shown += 1


func advance(delta: float) -> void:
	for index in range(MAX_FEATHERS):
		if _feather_age[index] < 0.0:
			continue
		_feather_age[index] += delta
		var feather := feathers[index]
		if _feather_age[index] >= FEATHER_SECONDS:
			_feather_age[index] = -1.0
			feather.visible = false
			continue
		var t := _feather_age[index] / FEATHER_SECONDS
		feather.position = _feather_from[index] + _feather_side[index] * (FEATHER_DRIFT * sin(t * PI * 0.5)) \
			+ Vector3.DOWN * (FEATHER_FALL * t)
		feather.frame = int(floorf(_feather_age[index] / FEATHER_FLUTTER_SECONDS)) % FEATHER_FRAMES
		feather.modulate.a = 1.0 - t * t


static func frame_for(phase: int, age: float, slot: int) -> int:
	match phase:
		Rules.PHASE_DESCENT:
			if age >= Rules.DESCENT_SECONDS * DIVE_FROM:
				return FRAME_DIVE
			return FLAP_CYCLE[(int(floorf(age / FLAP_FRAME_SECONDS)) + slot) % FLAP_CYCLE.size()]
		Rules.PHASE_STRIKE:
			return FRAME_STRIKE
		Rules.PHASE_CLIMB:
			return FLAP_CYCLE[(int(floorf(age / (FLAP_FRAME_SECONDS * 0.75))) + slot) % FLAP_CYCLE.size()]
	return FRAME_MID


static func alpha_for(phase: int, age: float) -> float:
	var alpha := 0.96
	if phase == Rules.PHASE_DESCENT:
		alpha *= clampf(age / APPEAR_SECONDS, APPEAR_MIN_ALPHA, 1.0)
	elif phase == Rules.PHASE_CLIMB:
		alpha *= 1.0 - clampf(age / Rules.CLIMB_SECONDS, 0.0, 1.0)
	return alpha


func clear() -> void:
	_phase.fill(Rules.PHASE_IDLE)
	for bird in birds:
		bird.visible = false
	for shadow in shadows:
		shadow.visible = false
	_feather_age.fill(-1.0)
	for feather in feathers:
		feather.visible = false


func drawn_birds() -> Array[Dictionary]:
	# The vultures currently drawn (tests): {"slot", "phase", "frame",
	# "position", "flip", "alpha", "shadow"}.
	var result: Array[Dictionary] = []
	for slot in range(MAX_BIRDS):
		if birds[slot].visible:
			result.append({"slot": slot, "phase": _phase[slot], "frame": birds[slot].frame,
				"position": birds[slot].global_position, "flip": birds[slot].flip_h, "alpha": birds[slot].modulate.a,
				"shadow": shadows[slot].global_position, "shadow_visible": shadows[slot].visible})
	return result


func visible_nodes() -> Array[Node3D]:
	var result: Array[Node3D] = []
	for group: Array in [birds, shadows, feathers]:
		for sprite: Sprite3D in group:
			if sprite.visible:
				result.append(sprite)
	return result


func pool_size() -> int:
	return birds.size() + shadows.size() + feathers.size()


# ------------------------------------------------------------------- art --

static func bird_sheet() -> Image:
	# FRAMES x (FRAME_W x FRAME_H) with a dark contour around every frame.
	var sheet := Image.create(FRAME_W * FRAMES, FRAME_H, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0, 0, 0, 0))
	for frame in range(FRAMES):
		var image := bird_frame(frame)
		sheet.blit_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), Vector2i(frame * FRAME_W, 0))
	return sheet


static func bird_frame(frame: int) -> Image:
	var image := Image.create(FRAME_W, FRAME_H, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var index := clampi(frame, 0, FRAMES - 1)
	var tilt := deg_to_rad(TILTS[index])
	var wing := deg_to_rad(WING_ANGLES[index])
	var length := WING_LENGTHS[index]
	# The far wing first (behind the body): darker, shorter, a dim rim.
	_wing(image, wing + deg_to_rad(14.0), length - 2, tilt, true)
	# Tail fan with spectral tips.
	for tip: Vector2 in [Vector2(-8.5, -1.2), Vector2(-8.8, 0.0), Vector2(-8.5, 1.2)]:
		_line(image, Vector2(-5.0, 0.0), tip, PLUMAGE_LIGHT, tilt)
	for tip: Vector2 in [Vector2(-9.2, -1.4), Vector2(-9.5, 0.0), Vector2(-9.2, 1.4)]:
		_put(image, tip, SPECTRAL, tilt)
	# Body.
	_ellipse(image, Vector2.ZERO, Vector2(5.2, 2.4), PLUMAGE, tilt)
	_ellipse(image, Vector2(3.0, 0.6), Vector2(1.2, 0.9), PLUMAGE_LIGHT, tilt)
	# The pale ruff, the bare neck and the skull head with an ember eye.
	_ellipse(image, Vector2(4.2, -1.5), Vector2(1.2, 1.0), RUFF, tilt)
	_line(image, Vector2(5.0, -2.0), Vector2(6.6, -3.0), NECK, tilt)
	_ellipse(image, Vector2(8.0, -3.0), Vector2(1.5, 1.4), BONE, tilt)
	_put(image, Vector2(8.0, -3.0), EYE, tilt)
	# The hooked beak.
	_line(image, Vector2(9.4, -3.0), Vector2(10.4, -2.6), BONE, tilt)
	_line(image, Vector2(10.6, -2.2), Vector2(11.0, -1.2), BEAK, tilt)
	# Talons: tucked, or reaching forward in the strike frame.
	if index == FRAME_STRIKE:
		_line(image, Vector2(2.5, 2.4), Vector2(4.6, 4.2), TALON, tilt)
		_put(image, Vector2(5.2, 4.4), TALON, tilt)
		_put(image, Vector2(3.6, 4.6), TALON, tilt)
	else:
		_line(image, Vector2(1.0, 2.6), Vector2(2.5, 2.8), TALON, tilt)
	# The near wing over the body.
	_wing(image, wing, length, tilt, false)
	# Spectral wisps trailing the flapping bird (the dive and strike frames
	# are clean and fast).
	if index != FRAME_DIVE and index != FRAME_STRIKE:
		_put(image, Vector2(-10.0, 0.0), SPECTRAL_DIM, 0.0)
		_put(image, Vector2(-10.0, -2.0 + float(index)), SPECTRAL_DIM, 0.0)
	_add_contour(image)
	return image


static func _wing(image: Image, angle: float, length: int, tilt: float, far: bool) -> void:
	# A broad wing from the shoulder: main line, two trailing rows, a spectral
	# leading rim and three splayed primaries ("fingers") at the tip.
	var along := Vector2(cos(angle), sin(angle))
	var trailing := Vector2(-along.y, along.x)
	if trailing.x > 0.0 or (is_zero_approx(trailing.x) and trailing.y < 0.0):
		trailing = -trailing
	var main := PLUMAGE if far else PLUMAGE_LIGHT
	var rim := SPECTRAL_DIM if far else SPECTRAL
	for i in range(length + 1):
		var point := SHOULDER + along * float(i)
		_put(image, point, main, tilt)
		_put(image, point + trailing, PLUMAGE, tilt)
		if i >= 2 and i <= length - 3:
			_put(image, point + trailing * 2.0, PLUMAGE, tilt)
		if i >= 3:
			_put(image, point - trailing, rim, tilt)
	var tip := SHOULDER + along * float(length - 2)
	for k in range(3):
		var finger := along.rotated(deg_to_rad(20.0 * float(k - 1)) * (1.0 if not far else 0.7))
		for j in range(1, 4):
			_put(image, tip + finger * float(j) + trailing * (0.6 * float(k)), rim if j == 3 else PLUMAGE, tilt)


static func _put(image: Image, local: Vector2, color: Color, tilt: float) -> void:
	# One texel at a body-relative point, rotated by the frame's tilt. Art
	# keeps a one-texel transparent margin so the contour always closes.
	var point := CENTRE + local.rotated(tilt)
	var x := int(roundf(point.x))
	var y := int(roundf(point.y))
	if x >= 1 and y >= 1 and x < image.get_width() - 1 and y < image.get_height() - 1:
		image.set_pixel(x, y, color)


static func _line(image: Image, from: Vector2, to: Vector2, color: Color, tilt: float) -> void:
	var steps := maxi(1, int(ceilf(from.distance_to(to) / 0.35)))
	for index in range(steps + 1):
		_put(image, from.lerp(to, float(index) / float(steps)), color, tilt)


static func _ellipse(image: Image, centre: Vector2, radii: Vector2, color: Color, tilt: float) -> void:
	# Filled in DESTINATION space (no holes under a tilt).
	for y in range(1, image.get_height() - 1):
		for x in range(1, image.get_width() - 1):
			var local := (Vector2(float(x), float(y)) - CENTRE).rotated(-tilt) - centre
			if (local.x * local.x) / (radii.x * radii.x) + (local.y * local.y) / (radii.y * radii.y) <= 1.0:
				image.set_pixel(x, y, color)


static func shadow_image() -> Image:
	# SHADOW_W x SHADOW_H: a dark core ellipse with a lighter rim (alpha).
	var image := Image.create(SHADOW_W, SHADOW_H, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var centre := Vector2(float(SHADOW_W - 1) * 0.5, float(SHADOW_H - 1) * 0.5)
	var radii := Vector2(float(SHADOW_W) * 0.5 - 0.5, float(SHADOW_H) * 0.5 - 0.5)
	for y in range(SHADOW_H):
		for x in range(SHADOW_W):
			var offset := Vector2(float(x), float(y)) - centre
			var d := sqrt((offset.x * offset.x) / (radii.x * radii.x) + (offset.y * offset.y) / (radii.y * radii.y))
			if d <= 0.62:
				image.set_pixel(x, y, Color(SHADOW.r, SHADOW.g, SHADOW.b, 0.85))
			elif d <= 1.0:
				image.set_pixel(x, y, Color(SHADOW.r, SHADOW.g, SHADOW.b, 0.5))
	return image


static func feather_sheet_image() -> Image:
	# FEATHER_FRAMES x (FEATHER_SIZE square): a spectral feather (bone quill,
	# luminous vane, dim inner vane), the second frame mirrored (flutter).
	var sheet := Image.create(FEATHER_SIZE * FEATHER_FRAMES, FEATHER_SIZE, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0, 0, 0, 0))
	for frame in range(FEATHER_FRAMES):
		var image := feather_image(frame == 1)
		sheet.blit_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), Vector2i(frame * FEATHER_SIZE, 0))
	return sheet


static func feather_image(mirrored: bool) -> Image:
	var image := Image.create(FEATHER_SIZE, FEATHER_SIZE, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var rows: Array[String] = [
		".........",
		"......SS.",
		".....SSD.",
		"....SSQD.",
		"...SSQD..",
		"...SQD...",
		"..SQD....",
		".QD......",
		".........",
	]
	for y in range(rows.size()):
		for x in range(rows[y].length()):
			var tx := (FEATHER_SIZE - 1 - x) if mirrored else x
			match rows[y][x]:
				"S":
					image.set_pixel(tx, y, SPECTRAL)
				"D":
					image.set_pixel(tx, y, SPECTRAL_DIM)
				"Q":
					image.set_pixel(tx, y, BONE)
	_add_contour(image)
	return image


static func _add_contour(image: Image) -> void:
	# Every transparent texel touching (4-neighbourhood) the silhouette becomes
	# the dark contour, so the swarm reads on bright sand.
	var width := image.get_width()
	var height := image.get_height()
	var edge: Array[Vector2i] = []
	for y in range(height):
		for x in range(width):
			if image.get_pixel(x, y).a > 0.0:
				continue
			for step: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var nx := x + step.x
				var ny := y + step.y
				if nx >= 0 and ny >= 0 and nx < width and ny < height and image.get_pixel(nx, ny).a > 0.0:
					edge.append(Vector2i(x, y))
					break
	for point in edge:
		image.set_pixelv(point, CONTOUR)
