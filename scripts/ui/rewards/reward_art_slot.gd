class_name RewardArtSlot
extends Control

# ---------------------------------------------------------------------------
# RewardArtSlot: ONE reserved artwork frame of the reward reveal (hero art,
# card icons, the related-achievement icon). Purely visual and read-only.
#
# GEOMETRY (identical with and without a texture)
# The art area is `side` x `side` logical px; the stepped bronze frame
# (BORDER px, pixel-stepped corners) is drawn AROUND it, so the outer size is
# side + 2 * BORDER. The TextureRect "Art" uses EXPAND_IGNORE_SIZE and
# STRETCH_KEEP_ASPECT_CENTERED with NEAREST filtering: any texture is shown
# whole, uniformly scaled and centred (letterboxed), never cropped, never
# stretched, and it can never change the slot's size or the layout around it.
#
# EMPTY STATE
# A null texture keeps the frame genuinely EMPTY (dark fill + frame): no
# question mark, letter, checkerboard, debug label or generated icon. The
# optional light (glow) and motes are decoration AROUND the empty art area,
# bounded (MAX_MOTES squares, GLOW_RINGS rects) and only advanced while the
# owning modal advances them (set_time), so they freeze with the modal.
#
# INPUT: FOCUS_NONE and MOUSE_FILTER_IGNORE on the frame and its texture, so
# art can never take focus, hover or a click and never looks like a choice.
# ---------------------------------------------------------------------------

const BORDER := 3
const STEP := 3
const MIN_SIDE := 24.0
const MAX_SIDE := 256.0
const MAX_MOTES := 10
const GLOW_RINGS := 4
const FILL_COLOR := Color(0.055, 0.045, 0.04, 1.0)
const INNER_COLOR := Color(0.085, 0.068, 0.055, 1.0)
const BRONZE := Color(0.55, 0.4, 0.22, 1.0)
const BRONZE_DARK := Color(0.3, 0.21, 0.12, 1.0)
const GOLD := Color(1.0, 0.8, 0.42, 1.0)
const MOTE_COLOR := Color(1.0, 0.86, 0.5, 1.0)

var art: TextureRect
var side: float = 64.0
var light: float = 0.0
var motes_enabled := false
var time: float = 0.0
var seed_value: int = 1


func _init() -> void:
	name = "ArtSlot"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	art = TextureRect.new()
	art.name = "Art"
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art.focus_mode = Control.FOCUS_NONE
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	art.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(art)
	_apply_side()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_place_art()


# ------------------------------------------------------------------ public --

func set_texture(texture: Texture2D) -> void:
	# null keeps the frame EMPTY (see EMPTY STATE).
	art.texture = texture


func get_texture() -> Texture2D:
	return art.texture


func has_artwork() -> bool:
	return art.texture != null


func set_side(value: float) -> void:
	var clean := floorf(clampf(value, MIN_SIDE, MAX_SIDE)) if is_finite(value) else 64.0
	if is_equal_approx(clean, side):
		return
	side = clean
	_apply_side()


func outer_size() -> float:
	return side + 2.0 * BORDER


func art_rect() -> Rect2:
	# The reserved art area in this control's local coordinates.
	return Rect2(Vector2(BORDER, BORDER), Vector2(side, side))


func set_light(value: float) -> void:
	var clean := clampf(value, 0.0, 1.0) if is_finite(value) else 0.0
	if is_equal_approx(clean, light):
		return
	light = clean
	queue_redraw()


func set_time(value: float) -> void:
	# Mote animation time (modal-owned seconds; see EMPTY STATE).
	if not is_finite(value) or is_equal_approx(value, time):
		return
	time = value
	if motes_enabled:
		queue_redraw()


func set_motes(enabled: bool) -> void:
	if motes_enabled == enabled:
		return
	motes_enabled = enabled
	queue_redraw()


func mote_count() -> int:
	return MAX_MOTES if motes_enabled else 0


# ----------------------------------------------------------------- private --

func _apply_side() -> void:
	custom_minimum_size = Vector2(outer_size(), outer_size())
	_place_art()
	queue_redraw()


func _place_art() -> void:
	if art == null:
		return
	var area := art_rect()
	art.position = area.position
	art.size = area.size


func _draw() -> void:
	var outer := Vector2(outer_size(), outer_size())
	# Glow behind/around the art area (bounded concentric rects).
	if light > 0.001:
		for ring in range(GLOW_RINGS):
			var grow := float(ring + 1) * float(STEP) * 1.5
			var alpha := light * 0.16 * (1.0 - float(ring) / float(GLOW_RINGS))
			draw_rect(Rect2(Vector2(-grow, -grow), outer + Vector2(grow, grow) * 2.0), Color(GOLD, alpha))
	# Dark fill, then the stepped frame (corners cut in pixel steps).
	draw_rect(Rect2(Vector2(STEP, 0.0), Vector2(outer.x - 2.0 * STEP, outer.y)), BRONZE_DARK)
	draw_rect(Rect2(Vector2(0.0, STEP), Vector2(outer.x, outer.y - 2.0 * STEP)), BRONZE_DARK)
	draw_rect(Rect2(Vector2(1.0, STEP), Vector2(outer.x - 2.0, outer.y - 2.0 * STEP)), BRONZE)
	draw_rect(Rect2(Vector2(STEP, 1.0), Vector2(outer.x - 2.0 * STEP, outer.y - 2.0)), BRONZE)
	draw_rect(art_rect(), FILL_COLOR)
	draw_rect(art_rect().grow(-2.0), INNER_COLOR)
	# A warm highlight on the top edge, stronger with the light.
	draw_rect(Rect2(Vector2(STEP, 1.0), Vector2(outer.x - 2.0 * STEP, 1.0)), Color(GOLD, 0.35 + 0.5 * light))
	if light > 0.001:
		var inner := art_rect().grow(-2.0)
		draw_rect(inner, Color(GOLD, 0.12 * light))
	if motes_enabled and light > 0.001:
		_draw_motes()


func _draw_motes() -> void:
	# Deterministic rising specks inside the art area (bounded, no allocation
	# per frame beyond the loop).
	var area := art_rect().grow(-4.0)
	if area.size.x <= 4.0 or area.size.y <= 4.0:
		return
	var speck := maxf(2.0, floorf(side / 40.0))
	for index in range(MAX_MOTES):
		var phase := fmod(time * (0.22 + 0.03 * float(index % 4)) + float(index) * 0.137 + float(seed_value % 7) * 0.05, 1.0)
		var x := area.position.x + area.size.x * fmod(0.11 + float(index) * 0.383 + float(seed_value) * 0.017, 1.0)
		var y := area.position.y + area.size.y * (1.0 - phase)
		var alpha := light * 0.85 * sin(phase * PI)
		draw_rect(Rect2(Vector2(floorf(x), floorf(y)), Vector2(speck, speck)), Color(MOTE_COLOR, alpha))
