extends Node3D

const STRIPS := preload("res://assets/sprites/passives/companions.tres")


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
#                      stored in the bird strip. FRAMES: wings UP, MID,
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
const BIRD_PIXEL := WorldPixel.SIZE
const APPEAR_SECONDS := 0.06
const APPEAR_MIN_ALPHA := 0.6
const SHADOW_W := 16
const SHADOW_H := 8
const SHADOW_PIXEL := WorldPixel.SIZE
const SHADOW_LIFT := 0.04
const SHADOW_MIN_SCALE := 0.55
const SHADOW_ALPHA := 0.6
const FEATHER_SIZE := 9
const FEATHER_FRAMES := 2
const FEATHER_PIXEL := WorldPixel.SIZE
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
	var sheet := STRIPS.regions[&"bird"]
	var shadow_texture := STRIPS.regions[&"shadow"]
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
	var feather_sheet := STRIPS.regions[&"feathers"]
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


static func bird_sheet() -> Image:
	return STRIPS.regions[&"bird"].get_image()


static func shadow_image() -> Image:
	return STRIPS.regions[&"shadow"].get_image()


static func feather_sheet_image() -> Image:
	return STRIPS.regions[&"feathers"].get_image()


static func bird_frame(frame: int) -> Image:
	return bird_sheet().get_region(Rect2i(clampi(frame, 0, FRAMES - 1) * FRAME_W, 0, FRAME_W, FRAME_H))


static func feather_image(mirrored: bool) -> Image:
	return feather_sheet_image().get_region(Rect2i(FEATHER_SIZE if mirrored else 0, 0, FEATHER_SIZE, FEATHER_SIZE))
