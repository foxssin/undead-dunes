extends Node3D

const STRIPS := preload("res://assets/sprites/passives/companions.tres")


# ---------------------------------------------------------------------------
# ThunderTotemView: the presentation of the Thunder Totem passive
# (docs/ARCHITECTURE.md "Passives"). Presentation only: it never decides a
# hit. The effect hands it the SAME floor points, chain start points and
# struck aim points it uses, so every drawn arc ends exactly on a struck
# enemy and nothing is drawn without a strike.
#
# FIXED BUDGETS (created once, reused, never grown):
#   MAX_TOTEMS (2)     upright pixel totems (14 x 29 texels, Y-billboard so
#                      they always stand upright and face the camera): a
#                      carved bronze thunderbird post with a copper rod, five
#                      frames on the totem strip (four idle frames
#                      with pulsing violet runes and a flickering rod spark,
#                      one bright DISCHARGE frame shown for DISCHARGE_SECONDS
#                      after every pulse); they materialize over
#                      RISE_SECONDS (alpha, never moving: the drawn rod tip is
#                      the chain origin from the first pulse on) and blink
#                      during the last FADE_SECONDS of their life
#   MAX_TOTEMS rings   a flat dotted violet rune ring on the ground under each
#                      totem (legible placement on bright sand)
#   MAX_LINKS (6)      chain links, each drawn as a SHARP, BRANCHING pixel arc
#                      in the camera plane: KINKS jittered kink points between
#                      the exact start and end (4 main bolt pieces) plus one
#                      fork of 2 pieces; they flicker (re-jittered every
#                      ARC_FLICKER) and fade within ARC_SECONDS. Endpoints are
#                      never jittered: the arc starts at the totem tip / the
#                      previous enemy and ends on the struck enemy.
#   MAX_SPARKS (6)     round-robin hit sparks on the struck aim points
# Bolt textures are uniform along their length (a pale core, a yellow body
# and a violet rim across the width), so stretching a piece along its axis
# keeps the pixel look. Every sprite is unshaded and texture-filtered
# NEAREST; nothing needs a post effect (Forward+ and GL Compatibility draw
# the same). The node is owned by the run's PassiveController and freed with
# the scene; clear() hides everything (travel, result).
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/thunder_totem_rules.gd")
const Formation := preload("res://scripts/passives/passive_formation.gd")

const MAX_TOTEMS := Rules.MAX_TOTEMS
const MAX_LINKS := Rules.MAX_TOTEMS * Rules.RANK_ONE_TARGETS
const KINKS := 3
const MAIN_PIECES := KINKS + 1
const FORK_PIECES := 2
const LINK_PIECES := MAIN_PIECES + FORK_PIECES
# The fork leaves the main bolt at its middle kink (index into the polyline).
const FORK_KINK := 2
const MAX_SPARKS := 6
const FRAMES := 5
const DISCHARGE_FRAME := 4
const IDLE_FPS := 8.0
const DISCHARGE_SECONDS := 0.12
const RISE_SECONDS := 0.18
const FADE_SECONDS := 0.5
const ARC_SECONDS := 0.22
const ARC_FLICKER := 0.055
const SPARK_SECONDS := 0.16
const ARC_PIXEL := WorldPixel.SIZE
const JITTER := 0.22
const FORK_LENGTH := 0.55
const FORK_ANGLE := 0.6
const RING_PIXEL := WorldPixel.SIZE
const RING_SIZE := 20
const RING_CENTRE := 10
const TOTEM_WIDTH := 14
const COPPER := Color(0.86, 0.5, 0.24)
const BRONZE := Color(0.72, 0.5, 0.26)
const SAND := Color(0.9, 0.76, 0.5)
const WOOD := Color(0.42, 0.26, 0.15)
const DARK := Color(0.2, 0.12, 0.08)
const PALE := Color(1.0, 1.0, 0.88)
const YELLOW := Color(1.0, 0.9, 0.3)
const VIOLET := Color(0.58, 0.44, 1.0)
const CONTOUR := Color(0.05, 0.04, 0.09, 1.0)
var totems: Array[Sprite3D] = []
var rings: Array[Sprite3D] = []
var pieces: Array[Sprite3D] = []
var sparks: Array[Sprite3D] = []
var view_basis: Basis = Formation.default_view_basis()
var _totem_floor := PackedVector3Array()
# Ages are double precision (they accumulate per frame; no float32 drift).
var _totem_age := PackedFloat64Array()
var _discharge := PackedFloat64Array()
var _link_from := PackedVector3Array()
var _link_to := PackedVector3Array()
var _link_seed := PackedInt64Array()
var _link_age := PackedFloat64Array()
var _spark_age := PackedFloat64Array()
var _next_link: int = 0
var _next_spark: int = 0
# Diagnostics.
var shown_totems: int = 0
var links_shown: int = 0
var sparks_shown: int = 0
var discharges_shown: int = 0


func _ready() -> void:
	name = "ThunderTotemView"
	top_level = true
	var sheet := STRIPS.regions[&"totem"]
	var ring_texture := STRIPS.regions[&"storm"]
	_totem_floor.resize(MAX_TOTEMS)
	_totem_age.resize(MAX_TOTEMS)
	_discharge.resize(MAX_TOTEMS)
	_discharge.fill(-1.0)
	for index in range(MAX_TOTEMS):
		var totem := Sprite3D.new()
		totem.name = "Totem%d" % index
		totem.texture = sheet
		totem.hframes = FRAMES
		totem.frame = 0
		totem.pixel_size = Rules.TOTEM_PIXEL
		totem.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
		_pixel(totem)
		add_child(totem)
		totems.append(totem)
		var ring := Sprite3D.new()
		ring.name = "Ring%d" % index
		ring.texture = ring_texture
		ring.pixel_size = RING_PIXEL
		ring.billboard = BaseMaterial3D.BILLBOARD_DISABLED
		_pixel(ring)
		add_child(ring)
		rings.append(ring)
	var bolt := STRIPS.regions[&"bolt"]
	var fork := STRIPS.regions[&"fork"]
	_link_from.resize(MAX_LINKS)
	_link_to.resize(MAX_LINKS)
	_link_seed.resize(MAX_LINKS)
	_link_age.resize(MAX_LINKS)
	_link_age.fill(-1.0)
	for index in range(MAX_LINKS * LINK_PIECES):
		var piece := Sprite3D.new()
		piece.name = "Arc%d" % index
		piece.texture = fork if index % LINK_PIECES >= MAIN_PIECES else bolt
		piece.pixel_size = ARC_PIXEL
		piece.billboard = BaseMaterial3D.BILLBOARD_DISABLED
		piece.no_depth_test = true
		piece.render_priority = 2
		_pixel(piece)
		add_child(piece)
		pieces.append(piece)
	var spark_texture := STRIPS.regions[&"lightning"]
	_spark_age.resize(MAX_SPARKS)
	_spark_age.fill(-1.0)
	for index in range(MAX_SPARKS):
		var spark_sprite := Sprite3D.new()
		spark_sprite.name = "Spark%d" % index
		spark_sprite.texture = spark_texture
		spark_sprite.pixel_size = ARC_PIXEL
		spark_sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		spark_sprite.no_depth_test = true
		spark_sprite.render_priority = 3
		_pixel(spark_sprite)
		add_child(spark_sprite)
		sparks.append(spark_sprite)


func _pixel(sprite: Sprite3D) -> void:
	sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	sprite.shaded = false
	sprite.double_sided = true
	sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sprite.visible = false


func set_view_basis(camera_frame: Basis) -> void:
	view_basis = camera_frame.orthonormalized()


func show_totem(slot: int, floor_point: Vector3, age: float) -> void:
	if slot < 0 or slot >= totems.size():
		return
	_totem_floor[slot] = floor_point
	_totem_age[slot] = age
	_pose_totem(slot)


func hide_totem(slot: int) -> void:
	if slot < 0 or slot >= totems.size():
		return
	totems[slot].visible = false
	rings[slot].visible = false
	_discharge[slot] = -1.0


func discharge(slot: int) -> void:
	# A pulse of this totem (with or without a target): the bright frame.
	if slot < 0 or slot >= totems.size():
		return
	_discharge[slot] = 0.0
	discharges_shown += 1


func link(from: Vector3, to: Vector3, seed_value: int) -> int:
	# One struck chain link, drawn from EXACTLY `from` to EXACTLY `to`.
	var index := _next_link
	_next_link = (_next_link + 1) % MAX_LINKS
	_link_from[index] = from
	_link_to[index] = to
	_link_seed[index] = seed_value
	_link_age[index] = 0.0
	links_shown += 1
	_pose_link(index)
	return index


func spark(at: Vector3) -> void:
	var sprite := sparks[_next_spark]
	_spark_age[_next_spark] = 0.0
	_next_spark = (_next_spark + 1) % MAX_SPARKS
	sprite.position = at
	sprite.modulate = Color(1, 1, 1, 1)
	sprite.visible = true
	sparks_shown += 1


func advance(delta: float) -> void:
	for slot in range(MAX_TOTEMS):
		if _discharge[slot] >= 0.0:
			_discharge[slot] += delta
			if _discharge[slot] >= DISCHARGE_SECONDS:
				_discharge[slot] = -1.0
		if totems[slot].visible:
			_pose_totem(slot)
	for index in range(MAX_LINKS):
		if _link_age[index] < 0.0:
			continue
		_link_age[index] += delta
		if _link_age[index] >= ARC_SECONDS:
			_link_age[index] = -1.0
			for piece in range(LINK_PIECES):
				pieces[index * LINK_PIECES + piece].visible = false
		else:
			_pose_link(index)
	for index in range(MAX_SPARKS):
		if _spark_age[index] < 0.0:
			continue
		_spark_age[index] += delta
		if _spark_age[index] >= SPARK_SECONDS:
			_spark_age[index] = -1.0
			sparks[index].visible = false
		else:
			sparks[index].modulate.a = 1.0 - _spark_age[index] / SPARK_SECONDS


func _pose_totem(slot: int) -> void:
	var age := _totem_age[slot]
	var rise := clampf(age / RISE_SECONDS, 0.0, 1.0)
	var height := float(Rules.TOTEM_TEXELS_HIGH) * Rules.TOTEM_PIXEL
	var totem := totems[slot]
	# Centred, unscaled sprite whose bottom edge sits on the floor point from
	# the first frame on, so the drawn rod tip is ALWAYS Rules.TIP_HEIGHT above
	# it (the pulse at spawn already starts its arcs there). It materializes
	# (alpha) over RISE_SECONDS instead of moving.
	totem.transform = Transform3D(Basis.IDENTITY, _totem_floor[slot] + Vector3.UP * (height * 0.5))
	totem.frame = DISCHARGE_FRAME if _discharge[slot] >= 0.0 else int(floorf(age * IDLE_FPS)) % DISCHARGE_FRAME
	var left := Rules.LIFETIME - age
	var blink := left < FADE_SECONDS and int(floorf(left / 0.08)) % 2 == 0
	totem.modulate = Color(1, 1, 1, 0.45 if blink else lerpf(0.55, 1.0, rise))
	totem.visible = true
	var ring := rings[slot]
	ring.transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), _totem_floor[slot] + Vector3.UP * 0.03)
	ring.modulate = Color(1, 1, 1, 1.0 if _discharge[slot] >= 0.0 else 0.6)
	ring.visible = true
	shown_totems = 0
	for sprite in totems:
		if sprite.visible:
			shown_totems += 1


func link_polyline(index: int) -> PackedVector3Array:
	# The drawn main bolt of a link: from, the KINKS jittered kink points (in
	# the camera plane, tapered to 0 at both ends), to. Deterministic per
	# link seed and flicker frame.
	var result := PackedVector3Array()
	if index < 0 or index >= MAX_LINKS:
		return result
	var from := _link_from[index]
	var to := _link_to[index]
	var flicker := int(floorf(maxf(_link_age[index], 0.0) / ARC_FLICKER))
	var perpendicular := _screen_perpendicular(to - from)
	result.append(from)
	for kink in range(1, KINKS + 1):
		var t := float(kink) / float(KINKS + 1)
		var offset := (_noise(_link_seed[index], flicker, kink) * 2.0 - 1.0) * JITTER * sin(PI * t)
		result.append(from.lerp(to, t) + perpendicular * offset)
	result.append(to)
	return result


func fork_polyline(index: int) -> PackedVector3Array:
	# The branch: from the middle kink, off at +-FORK_ANGLE on screen.
	var main := link_polyline(index)
	var result := PackedVector3Array()
	if main.size() < 3:
		return result
	var flicker := int(floorf(maxf(_link_age[index], 0.0) / ARC_FLICKER))
	var root := main[FORK_KINK]
	var along := _link_to[index] - _link_from[index]
	var angle := Formation.screen_angle(along, view_basis)
	var side := 1.0 if _noise(_link_seed[index], flicker, 17) >= 0.5 else -1.0
	var heading := angle + side * FORK_ANGLE
	var direction := view_basis.x * cos(heading) + view_basis.y * sin(heading)
	var bend := _screen_perpendicular(direction) * (_noise(_link_seed[index], flicker, 23) - 0.5) * 0.2
	result.append(root)
	result.append(root + direction * (FORK_LENGTH * 0.55) + bend)
	result.append(root + direction * FORK_LENGTH)
	return result


func _pose_link(index: int) -> void:
	var main := link_polyline(index)
	var branch := fork_polyline(index)
	var alpha := 1.0 - maxf(_link_age[index] / ARC_SECONDS - 0.6, 0.0) / 0.4
	for piece in range(MAIN_PIECES):
		_pose_piece(pieces[index * LINK_PIECES + piece], main[piece], main[piece + 1], alpha)
	for piece in range(FORK_PIECES):
		_pose_piece(pieces[index * LINK_PIECES + MAIN_PIECES + piece], branch[piece], branch[piece + 1], alpha)


func _pose_piece(sprite: Sprite3D, from: Vector3, to: Vector3, alpha: float) -> void:
	# A camera-plane bolt piece whose on-screen ends are exactly `from` and
	# `to` (orthographic camera: the midpoint projects to the projected
	# midpoint), stretched along its uniform axis, one texel of overlap so
	# consecutive pieces join without a gap.
	var span := Formation.screen_offset(to - from, view_basis)
	var length := span.length()
	var angle := atan2(span.y, span.x) if length > 1.0e-5 else 0.0
	var stretch := (length + ARC_PIXEL) / (float(sprite.texture.get_width()) * ARC_PIXEL)
	var plane := Formation.screen_basis(view_basis, angle) * Basis.from_scale(Vector3(maxf(stretch, 0.01), 1.0, 1.0))
	sprite.transform = Transform3D(plane, (from + to) * 0.5)
	sprite.modulate = Color(1, 1, 1, clampf(alpha, 0.0, 1.0))
	sprite.visible = true


func _screen_perpendicular(direction: Vector3) -> Vector3:
	var angle := Formation.screen_angle(direction, view_basis)
	return (view_basis.x * -sin(angle) + view_basis.y * cos(angle)).normalized()


static func _noise(seed_value: int, flicker: int, salt: int) -> float:
	# A deterministic 0..1 value (no global RNG is touched).
	var h := (seed_value * 73856093) ^ (flicker * 19349663) ^ (salt * 83492791)
	h = (h ^ (h >> 13)) * 1274126177
	return float(posmod(h, 1000)) / 999.0


func clear() -> void:
	for slot in range(MAX_TOTEMS):
		hide_totem(slot)
	shown_totems = 0
	_link_age.fill(-1.0)
	for piece in pieces:
		piece.visible = false
	_spark_age.fill(-1.0)
	for sprite in sparks:
		sprite.visible = false


func active_links() -> Array[Dictionary]:
	# The links currently drawn (tests): {"index", "from", "to", "age"}.
	var result: Array[Dictionary] = []
	for index in range(MAX_LINKS):
		if _link_age[index] >= 0.0:
			result.append({"index": index, "from": _link_from[index], "to": _link_to[index], "age": _link_age[index]})
	return result


func visible_nodes() -> Array[Node3D]:
	var result: Array[Node3D] = []
	for group: Array in [totems, rings, pieces, sparks]:
		for sprite: Sprite3D in group:
			if sprite.visible:
				result.append(sprite)
	return result


func pool_size() -> int:
	return totems.size() + rings.size() + pieces.size() + sparks.size()


static func totem_sheet() -> Image:
	return STRIPS.regions[&"totem"].get_image()


static func spark_image() -> Image:
	return STRIPS.regions[&"lightning"].get_image()


static func ring_image() -> Image:
	return STRIPS.regions[&"storm"].get_image()


static func bolt_image(fork: bool) -> Image:
	return STRIPS.regions[&"fork" if fork else &"bolt"].get_image()


static func totem_frame(frame: int) -> Image:
	return totem_sheet().get_region(Rect2i(clampi(frame, 0, FRAMES - 1) * TOTEM_WIDTH, 0, TOTEM_WIDTH, Rules.TOTEM_TEXELS_HIGH))
