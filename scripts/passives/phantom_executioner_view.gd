extends Node3D

# ---------------------------------------------------------------------------
# PhantomExecutionerView: the presentation of the Phantom Executioner passive
# (docs/ARCHITECTURE.md "Passives"). Presentation only: it never decides a
# hit. The effect hands it the SAME behind point, struck aim point and strike
# serial it uses, so every swing is drawn exactly on a struck enemy and
# nothing is drawn without a hit. There is NO idle follower: nothing is
# visible between strikes.
#
# FIXED BUDGETS (created once, reused, never grown):
#   MAX_PHANTOMS (2)   upright hooded phantoms (FRAME_SIZE 24 x 24 texels,
#                      Y-billboard so they stand upright and face the camera):
#                      a dark indigo cloak with a luminous teal rim, glowing
#                      eyes and a long scythe whose pale blade is rasterized
#                      in code per frame. FRAMES: RAISED, SWING (contact,
#                      with a motion smear), FOLLOW, HOVER, BACKHAND (the
#                      rank II follow-up's contact) and DISSOLVE (dithered).
#                      Each phantom belongs to ONE strike serial: a later
#                      strike never takes over a slot that is still owned by
#                      an earlier, unfinished strike unless the pool is full
#                      (then the OLDEST is retired first), and every call names
#                      its serial, so a stale call can never move another
#                      strike's phantom.
#   MAX_SLASHES (4)    round-robin crescent slashes on the struck aim point,
#                      crossed by a central diagonal cut, dark-outlined
#   MAX_MARKS (2)      a small dark-outlined pixel skull that rises over an
#                      EXECUTED enemy
# Timeline of one phantom: appear (APPEAR_SECONDS alpha ramp) and the SWING
# contact frame in the same step as the hit, FOLLOW, then either HOVER while a
# follow-up is pending (at most HOLD_LIMIT) or DISSOLVE over FADE_SECONDS.
# Every sprite is unshaded and texture-filtered NEAREST; nothing needs a post
# effect (Forward+ and GL Compatibility draw the same). Owned by the run's
# PassiveController and freed with the scene; clear() hides everything.
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/phantom_executioner_rules.gd")
const Formation := preload("res://scripts/passives/passive_formation.gd")

const MAX_PHANTOMS := 2
const MAX_SLASHES := 4
const MAX_MARKS := 2
const FRAME_SIZE := 24
const FRAMES := 6
const FRAME_RAISED := 0
const FRAME_SWING := 1
const FRAME_FOLLOW := 2
const FRAME_HOVER := 3
const FRAME_BACKHAND := 4
const FRAME_DISSOLVE := 5
const PHANTOM_PIXEL := 0.065
const APPEAR_SECONDS := 0.05
const APPEAR_MIN_ALPHA := 0.7
const EXECUTE_SLASH_SCALE := 1.5
const SWING_SECONDS := 0.07
const FOLLOW_SECONDS := 0.1
const HOLD_LIMIT := 0.6
const FADE_SECONDS := 0.22
const SLASH_SECONDS := 0.16
const MARK_SECONDS := 0.45
const MARK_RISE := 0.5
# The skull starts this far above the struck aim point, then rises MARK_RISE.
const MARK_LIFT := 0.35
const SLASH_PIXEL := 0.05
const MARK_PIXEL := 0.05
# Both include a one-texel transparent margin on every side so _add_contour
# can draw a closed dark outline (art touching the border would lose it).
const SLASH_SIZE := 18
const MARK_SIZE := 11
# The crescent's centre (texels; below the image centre, opening downward)
# and its bone / teal ring radii.
const SLASH_ARC_CENTRE := Vector2(8.5, 11.5)
const SLASH_BONE_RADII := Vector2(5.5, 6.6)
const SLASH_EDGE_RADII := Vector2(6.6, 7.6)
# The short diagonal cut through the image centre (x + y == SLASH_SIZE - 1
# passes exactly through the sprite's centre, so it stays on the struck aim
# point under flip_h / flip_v): texels x in [SLASH_CUT_FROM, SLASH_CUT_TO].
const SLASH_CUT_FROM := 5
const SLASH_CUT_TO := 12
# The hand that holds the scythe (texels) and the snath length.
const HAND := Vector2i(12, 12)
const SNATH_FORWARD := 11
const SNATH_BACK := 5
const BLADE_LENGTH := 8
# Snath angle per frame (degrees, image space: 0 = right, -90 = up).
const SNATH_ANGLES: Array[float] = [-112.0, -12.0, 38.0, -58.0, -36.0, -58.0]
# Phase ids (per phantom).
const PHASE_IDLE := 0
const PHASE_SWING := 1
const PHASE_FOLLOW := 2
const PHASE_HOLD := 3
const PHASE_FADE := 4

const HOOD := Color(0.16, 0.12, 0.3)
const CLOAK := Color(0.12, 0.16, 0.28)
const RIM := Color(0.38, 0.96, 0.86)
const FACE := Color(0.03, 0.03, 0.07)
const EYE := Color(0.86, 1.0, 0.96)
const SNATH := Color(0.34, 0.5, 0.58)
const BLADE := Color(0.92, 1.0, 0.98)
const BLADE_EDGE := Color(0.38, 0.96, 0.86)
const SMEAR := Color(0.6, 1.0, 0.92, 0.55)
const CONTOUR := Color(0.03, 0.02, 0.08, 1.0)
# 24 x 24 hooded body (the scythe is drawn over it per frame). Codes: H hood,
# C cloak, E luminous rim, F face shadow, G eye, T hem tatter (shifts per
# frame), '.' empty.
const BODY_ROWS: Array[String] = [
	"........................",
	".......EEEE.............",
	"......EHHHHE............",
	".....EHHHHHHE...........",
	"....EHHHHHHHHE..........",
	"....EHHFFFFHHE..........",
	"....EHFFGFGFHE..........",
	"....EHFFFFFFHE..........",
	"....EHHFFFFHHE..........",
	".....EHHHHHHCE..........",
	"....ECCHHHHCCCE.........",
	"...ECCCCCCCCCCE.........",
	"...ECCCCCCCCCCCE........",
	"...ECCCCCCCCCCE.........",
	"...ECCCCCCCCCCE.........",
	"....ECCCCCCCCCE.........",
	"....ECCCCCCCCE..........",
	"....ECCCCCCCCE..........",
	".....ECCCCCCCE..........",
	".....ECCCCCCE...........",
	".....ECCCCCCE...........",
	"......TCTCTC............",
	"......T.T.T.............",
	"........................",
]

var phantoms: Array[Sprite3D] = []
var slashes: Array[Sprite3D] = []
var marks: Array[Sprite3D] = []
var view_basis: Basis = Formation.default_view_basis()
# Per phantom (packed, double precision ages).
var _serial := PackedInt64Array()
var _phase := PackedInt32Array()
var _age := PackedFloat64Array()
var _total := PackedFloat64Array()
var _floor := PackedVector3Array()
var _target := PackedVector3Array()
var _backhand := PackedByteArray()
var _slash_age := PackedFloat64Array()
var _mark_age := PackedFloat64Array()
var _mark_from := PackedVector3Array()
var _next_slash: int = 0
var _next_mark: int = 0
# Diagnostics.
var appeared: int = 0
var swings_shown: int = 0
var follow_up_swings: int = 0
var dismissed: int = 0
var stale_calls: int = 0
var evicted: int = 0
var slashes_shown: int = 0
var marks_shown: int = 0


func _ready() -> void:
	name = "PhantomExecutionerView"
	top_level = true
	var sheet := ImageTexture.create_from_image(phantom_sheet())
	_serial.resize(MAX_PHANTOMS)
	_serial.fill(-1)
	_phase.resize(MAX_PHANTOMS)
	_phase.fill(PHASE_IDLE)
	_age.resize(MAX_PHANTOMS)
	_total.resize(MAX_PHANTOMS)
	_floor.resize(MAX_PHANTOMS)
	_target.resize(MAX_PHANTOMS)
	_backhand.resize(MAX_PHANTOMS)
	for index in range(MAX_PHANTOMS):
		var phantom := Sprite3D.new()
		phantom.name = "Phantom%d" % index
		phantom.texture = sheet
		phantom.hframes = FRAMES
		phantom.frame = FRAME_RAISED
		phantom.pixel_size = PHANTOM_PIXEL
		phantom.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
		phantom.render_priority = 1
		_pixel(phantom)
		add_child(phantom)
		phantoms.append(phantom)
	var slash_texture := ImageTexture.create_from_image(slash_image())
	_slash_age.resize(MAX_SLASHES)
	_slash_age.fill(-1.0)
	for index in range(MAX_SLASHES):
		var slash := Sprite3D.new()
		slash.name = "Slash%d" % index
		slash.texture = slash_texture
		slash.pixel_size = SLASH_PIXEL
		slash.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		slash.no_depth_test = true
		slash.render_priority = 3
		_pixel(slash)
		add_child(slash)
		slashes.append(slash)
	var mark_texture := ImageTexture.create_from_image(mark_image())
	_mark_age.resize(MAX_MARKS)
	_mark_age.fill(-1.0)
	_mark_from.resize(MAX_MARKS)
	for index in range(MAX_MARKS):
		var mark := Sprite3D.new()
		mark.name = "Mark%d" % index
		mark.texture = mark_texture
		mark.pixel_size = MARK_PIXEL
		mark.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		mark.no_depth_test = true
		mark.render_priority = 4
		_pixel(mark)
		add_child(mark)
		marks.append(mark)


func _pixel(sprite: Sprite3D) -> void:
	sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	sprite.shaded = false
	sprite.double_sided = true
	sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sprite.visible = false


func set_view_basis(camera_frame: Basis) -> void:
	view_basis = camera_frame.orthonormalized()


func appear(serial: int, floor_point: Vector3, target_aim: Vector3) -> int:
	# A new strike's phantom at `floor_point`, facing `target_aim`. A free
	# slot first; a full pool retires its OLDEST phantom (never a stale call).
	var slot := -1
	for index in range(MAX_PHANTOMS):
		if _phase[index] == PHASE_IDLE:
			slot = index
			break
	if slot < 0:
		slot = 0
		for index in range(1, MAX_PHANTOMS):
			if _serial[index] < _serial[slot]:
				slot = index
		evicted += 1
	_serial[slot] = serial
	_phase[slot] = PHASE_SWING
	_age[slot] = 0.0
	_total[slot] = 0.0
	_floor[slot] = floor_point
	_target[slot] = target_aim
	_backhand[slot] = 0
	appeared += 1
	_pose_phantom(slot)
	return slot


func swing(serial: int, kind: int, at: Vector3, execution: bool) -> void:
	# The contact frame of a hit of this strike (same step as the damage) and
	# a slash on the struck point.
	var slot := slot_of(serial)
	if slot >= 0:
		_phase[slot] = PHASE_SWING
		_age[slot] = 0.0
		_target[slot] = at
		_backhand[slot] = 1 if kind == Rules.HIT_FOLLOW_UP else 0
		_pose_phantom(slot)
	else:
		stale_calls += 1
	swings_shown += 1
	if kind == Rules.HIT_FOLLOW_UP:
		follow_up_swings += 1
	_show_slash(at, kind == Rules.HIT_FOLLOW_UP, execution, slot)


func await_follow_up(serial: int) -> void:
	# The phantom hovers after its follow-through until the follow-up (or a
	# dismiss); HOLD_LIMIT bounds it.
	var slot := slot_of(serial)
	if slot < 0:
		stale_calls += 1
		return
	if _phase[slot] == PHASE_FADE:
		_phase[slot] = PHASE_HOLD
		_age[slot] = 0.0
	_backhand[slot] = 2


func dismiss(serial: int) -> void:
	# A dropped follow-up: the phantom dissolves without a swing.
	var slot := slot_of(serial)
	if slot < 0:
		stale_calls += 1
		return
	dismissed += 1
	_phase[slot] = PHASE_FADE
	_age[slot] = 0.0
	_backhand[slot] = 0
	_pose_phantom(slot)


func mark_execution(at: Vector3) -> void:
	var index := _next_mark
	_next_mark = (_next_mark + 1) % MAX_MARKS
	_mark_age[index] = 0.0
	_mark_from[index] = at + Vector3.UP * MARK_LIFT
	marks[index].position = _mark_from[index]
	marks[index].modulate = Color(1, 1, 1, 1)
	marks[index].visible = true
	marks_shown += 1


func slot_of(serial: int) -> int:
	for index in range(MAX_PHANTOMS):
		if _phase[index] != PHASE_IDLE and _serial[index] == serial:
			return index
	return -1


func advance(delta: float) -> void:
	for slot in range(MAX_PHANTOMS):
		if _phase[slot] == PHASE_IDLE:
			continue
		_age[slot] += delta
		_total[slot] += delta
		var phase := _phase[slot]
		if phase == PHASE_SWING and _age[slot] >= SWING_SECONDS:
			_phase[slot] = PHASE_FOLLOW
			_age[slot] -= SWING_SECONDS
		elif phase == PHASE_FOLLOW and _age[slot] >= FOLLOW_SECONDS:
			# A pending follow-up (await_follow_up) keeps it hovering.
			_phase[slot] = PHASE_HOLD if _backhand[slot] == 2 else PHASE_FADE
			_age[slot] = 0.0
		elif phase == PHASE_HOLD and _age[slot] >= HOLD_LIMIT:
			_phase[slot] = PHASE_FADE
			_age[slot] = 0.0
		elif phase == PHASE_FADE and _age[slot] >= FADE_SECONDS:
			_retire(slot)
		if _phase[slot] != PHASE_IDLE:
			_pose_phantom(slot)
	for index in range(MAX_SLASHES):
		if _slash_age[index] < 0.0:
			continue
		_slash_age[index] += delta
		if _slash_age[index] >= SLASH_SECONDS:
			_slash_age[index] = -1.0
			slashes[index].visible = false
		else:
			var slash := slashes[index]
			slash.modulate.a = 1.0 - _slash_age[index] / SLASH_SECONDS
	for index in range(MAX_MARKS):
		if _mark_age[index] < 0.0:
			continue
		_mark_age[index] += delta
		if _mark_age[index] >= MARK_SECONDS:
			_mark_age[index] = -1.0
			marks[index].visible = false
		else:
			var t := _mark_age[index] / MARK_SECONDS
			marks[index].position = _mark_from[index] + Vector3.UP * (MARK_RISE * t)
			marks[index].modulate.a = 1.0 - t * t


func phase_of(slot: int) -> int:
	return _phase[slot] if slot >= 0 and slot < MAX_PHANTOMS else PHASE_IDLE


func frame_for(slot: int) -> int:
	match _phase[slot]:
		PHASE_SWING:
			return FRAME_BACKHAND if _backhand[slot] == 1 else FRAME_SWING
		PHASE_FOLLOW:
			return FRAME_FOLLOW
		PHASE_HOLD:
			return FRAME_HOVER if int(floorf(_age[slot] / 0.12)) % 3 != 2 else FRAME_RAISED
		PHASE_FADE:
			return FRAME_DISSOLVE if _age[slot] >= FADE_SECONDS * 0.4 else FRAME_HOVER
	return FRAME_RAISED


func _pose_phantom(slot: int) -> void:
	var sprite := phantoms[slot]
	var height := float(FRAME_SIZE) * PHANTOM_PIXEL
	# A slow spectral bob, never below the floor point.
	var bob := 0.04 * (0.5 + 0.5 * sin(_total[slot] * 14.0))
	sprite.position = _floor[slot] + Vector3.UP * (height * 0.5 + bob)
	sprite.frame = frame_for(slot)
	# The art faces RIGHT; mirror it when the target is to its left on screen.
	sprite.flip_h = Formation.screen_offset(_target[slot] - _floor[slot], view_basis).x < 0.0
	# The contact frame is already clearly visible in its first step.
	var alpha := 0.92 * clampf(_total[slot] / APPEAR_SECONDS, APPEAR_MIN_ALPHA, 1.0)
	if _phase[slot] == PHASE_FADE:
		alpha *= 1.0 - clampf(_age[slot] / FADE_SECONDS, 0.0, 1.0)
	sprite.modulate = Color(1, 1, 1, alpha)
	sprite.visible = true


func _retire(slot: int) -> void:
	_phase[slot] = PHASE_IDLE
	_serial[slot] = -1
	phantoms[slot].visible = false


func _show_slash(at: Vector3, backhand: bool, execution: bool, slot: int) -> void:
	var index := _next_slash
	_next_slash = (_next_slash + 1) % MAX_SLASHES
	var slash := slashes[index]
	_slash_age[index] = 0.0
	slash.position = at
	slash.flip_v = backhand
	slash.flip_h = phantoms[slot].flip_h if slot >= 0 else false
	var size_factor := EXECUTE_SLASH_SCALE if execution else 1.0
	slash.scale = Vector3(size_factor, size_factor, size_factor)
	slash.modulate = Color(1, 1, 1, 1)
	slash.visible = true
	slashes_shown += 1


func clear() -> void:
	for slot in range(MAX_PHANTOMS):
		_retire(slot)
	_slash_age.fill(-1.0)
	for slash in slashes:
		slash.visible = false
	_mark_age.fill(-1.0)
	for mark in marks:
		mark.visible = false


func active_phantoms() -> Array[Dictionary]:
	# The phantoms currently drawn (tests): {"slot", "serial", "phase", "frame",
	# "floor", "target", "flip"}.
	var result: Array[Dictionary] = []
	for slot in range(MAX_PHANTOMS):
		if _phase[slot] != PHASE_IDLE:
			result.append({"slot": slot, "serial": _serial[slot], "phase": _phase[slot], "frame": frame_for(slot),
				"floor": _floor[slot], "target": _target[slot], "flip": phantoms[slot].flip_h})
	return result


func visible_nodes() -> Array[Node3D]:
	var result: Array[Node3D] = []
	for group: Array in [phantoms, slashes, marks]:
		for sprite: Sprite3D in group:
			if sprite.visible:
				result.append(sprite)
	return result


func pool_size() -> int:
	return phantoms.size() + slashes.size() + marks.size()


# ------------------------------------------------------------------- art --

static func phantom_sheet() -> Image:
	# FRAMES x (24 x 24) with a dark contour around every frame's silhouette.
	var sheet := Image.create(FRAME_SIZE * FRAMES, FRAME_SIZE, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0, 0, 0, 0))
	for frame in range(FRAMES):
		var image := phantom_frame(frame)
		sheet.blit_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), Vector2i(frame * FRAME_SIZE, 0))
	return sheet


static func phantom_frame(frame: int) -> Image:
	var image := Image.create(FRAME_SIZE, FRAME_SIZE, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var contact := frame == FRAME_SWING or frame == FRAME_BACKHAND
	for y in range(BODY_ROWS.size()):
		var row := BODY_ROWS[y]
		for x in range(mini(row.length(), FRAME_SIZE)):
			match row[x]:
				"H":
					image.set_pixel(x, y, HOOD)
				"C":
					image.set_pixel(x, y, CLOAK)
				"E":
					image.set_pixel(x, y, RIM)
				"F":
					image.set_pixel(x, y, FACE)
				"G":
					image.set_pixel(x, y, EYE if contact else RIM)
				"T":
					# The hem tatters sway: shifted one texel on odd frames.
					var tx := x + (1 if frame % 2 == 1 else 0)
					if tx < FRAME_SIZE:
						image.set_pixel(tx, y, RIM if (x + frame) % 2 == 0 else CLOAK)
	var angle := deg_to_rad(SNATH_ANGLES[clampi(frame, 0, FRAMES - 1)])
	if frame == FRAME_SWING:
		_smear(image, deg_to_rad(SNATH_ANGLES[FRAME_RAISED]), angle)
	elif frame == FRAME_BACKHAND:
		_smear(image, deg_to_rad(SNATH_ANGLES[FRAME_FOLLOW]), angle)
	_scythe(image, angle, frame == FRAME_BACKHAND)
	_add_contour(image)
	if frame == FRAME_DISSOLVE:
		# Dissolve: a fixed dither removes every other texel row-offset.
		for y in range(FRAME_SIZE):
			for x in range(FRAME_SIZE):
				if (x + y * 2) % 3 == 0:
					image.set_pixel(x, y, Color(0, 0, 0, 0))
	return image


static func _scythe(image: Image, angle: float, reversed: bool) -> void:
	# The snath through the hand, then a curved blade from its forward tip.
	var along := Vector2(cos(angle), sin(angle))
	for step in range(-SNATH_BACK, SNATH_FORWARD + 1):
		_plot(image, Vector2(HAND) + along * float(step), SNATH)
	var tip := Vector2(HAND) + along * float(SNATH_FORWARD)
	# The blade hangs perpendicular to the snath and curves back towards the
	# hand; the follow-up's backhand shows it on the other side.
	var normal := Vector2(-along.y, along.x) * (-1.0 if reversed else 1.0)
	for i in range(BLADE_LENGTH):
		var t := float(i)
		var point := tip + normal * (t * 0.9) - along * (t * t / 18.0)
		_plot(image, point, BLADE)
		_plot(image, point - along, BLADE_EDGE)


static func _smear(image: Image, from_angle: float, to_angle: float) -> void:
	# The swing's motion trail: a translucent arc around the hand.
	var steps := 10
	for index in range(steps + 1):
		var a := lerpf(from_angle, to_angle, float(index) / float(steps))
		var point := Vector2(HAND) + Vector2(cos(a), sin(a)) * float(SNATH_FORWARD + 2)
		_plot(image, point, SMEAR)


static func _plot(image: Image, point: Vector2, color: Color) -> void:
	var x := int(roundf(point.x))
	var y := int(roundf(point.y))
	if x >= 0 and y >= 0 and x < image.get_width() and y < image.get_height():
		image.set_pixel(x, y, color)


static func slash_image() -> Image:
	# SLASH_SIZE square: a crescent cut (pale bone core, luminous teal rim)
	# crossed by a short diagonal cut through the image centre (bone core,
	# teal edges), the whole outlined with the dark CONTOUR like the hooded
	# phantom, so the cut reads even over an enemy's white hit flash and the
	# sprite's centre (the struck aim point) is never an empty hole.
	var image := Image.create(SLASH_SIZE, SLASH_SIZE, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for y in range(1, SLASH_SIZE - 1):
		for x in range(1, SLASH_SIZE - 1):
			var offset := Vector2(float(x), float(y)) - SLASH_ARC_CENTRE
			var d := offset.length()
			if offset.y > 2.0:
				continue
			if d >= SLASH_BONE_RADII.x and d < SLASH_BONE_RADII.y:
				image.set_pixel(x, y, BLADE)
			elif d >= SLASH_EDGE_RADII.x and d < SLASH_EDGE_RADII.y:
				image.set_pixel(x, y, BLADE_EDGE)
	var diagonal := SLASH_SIZE - 1
	for x in range(SLASH_CUT_FROM, SLASH_CUT_TO + 1):
		# Teal edges on both sides of the bone core, tapered at the two ends.
		if x > SLASH_CUT_FROM and x < SLASH_CUT_TO:
			_plot(image, Vector2(x, diagonal - 1 - x), BLADE_EDGE)
			_plot(image, Vector2(x, diagonal + 1 - x), BLADE_EDGE)
		_plot(image, Vector2(x, diagonal - x), BLADE)
	_add_contour(image)
	return image


static func mark_image() -> Image:
	# MARK_SIZE square pixel skull (9 x 9 art in a one-texel margin): pale
	# bone, dark eye sockets with a luminous teal glint; the nose, the teeth
	# gaps and the outline become the dark CONTOUR, so the skull reads over
	# bright sand and a white hit flash.
	var rows: Array[String] = [
		"...........",
		"...PPPPP...",
		"..PPPPPPP..",
		".PPPPPPPPP.",
		".PDTPPPTDP.",
		".PDDPPPDDP.",
		".PPPP.PPPP.",
		"..PPPPPPP..",
		"...P.P.P...",
		"...PPPPP...",
		"...........",
	]
	var image := Image.create(MARK_SIZE, MARK_SIZE, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for y in range(mini(rows.size(), MARK_SIZE)):
		for x in range(mini(rows[y].length(), MARK_SIZE)):
			match rows[y][x]:
				"P":
					image.set_pixel(x, y, BLADE)
				"T":
					image.set_pixel(x, y, BLADE_EDGE)
				"D":
					image.set_pixel(x, y, CONTOUR)
	_add_contour(image)
	return image


static func _add_contour(image: Image) -> void:
	# Every transparent texel touching (4-neighbourhood) the silhouette becomes
	# the dark contour, so the ghost reads on bright sand.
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
