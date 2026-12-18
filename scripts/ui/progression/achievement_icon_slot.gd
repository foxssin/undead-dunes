class_name AchievementIconSlot
extends PanelContainer

# ---------------------------------------------------------------------------
# AchievementIconSlot: the square artwork frame on the LEFT of one Achievement
# row in the Progress screen (scripts/ui/progression/progress_screen.gd).
#
# WHAT IT IS (and is not)
# A purely visual, read-only frame. It never takes focus or mouse input
# (FOCUS_NONE, MOUSE_FILTER_IGNORE on the frame and its texture), so the row
# stays the ONE focus/click target and the empty frame is never clickable.
# It knows nothing about achievement rules, earning or saving: the screen
# passes the texture of the row's state (AchievementDefinition.display_icon)
# and the earned flag that the row's TEXT already states.
#
# GEOMETRY (identical with and without a texture)
# The artwork area is `side` x `side` logical UI pixels: ICON_SIZE (64) on
# every supported window, because the 1280x720 "canvas_items"/"expand"
# canvas is never narrower than 1280 logical pixels. side_for_width() bounds
# it responsively (down to MIN_ICON_SIZE) if a narrower row is ever laid out.
# The frame border (BORDER) is drawn AROUND that area, so the outer frame is
# side + 2 * BORDER. The texture uses EXPAND_IGNORE_SIZE, so it can never
# change the frame's minimum size: the text column right of the frame keeps
# the same anchor whether the texture is null, square or non-square.
# 64 px is an in-game layout choice, NOT a storefront requirement (see
# README.md "Meta progression", achievement icons).
#
# FIT AND FILTER
# STRETCH_KEEP_ASPECT_CENTERED: the whole texture is shown, scaled uniformly
# and centred (letterboxed); never cropped, never distorted. Nearest
# filtering keeps pixel art crisp (the project default canvas filter is
# linear, so it is set here explicitly).
#
# EMPTY STATE
# null shows the frame genuinely EMPTY (dark fill + border): no question
# mark, placeholder text or generated art, the same principle as the
# character portraits and the choice-card artwork frames.
#
# STATUS
# Earned: gold border. Not earned: neutral border. EXACT art (set_icon(...,
# exact = true): the definition's achieved / unachieved PAIR, whose unearned
# image is already authored as such) is always drawn at full colour, never
# dimmed or tinted again. A one-icon fallback (exact = false) is dimmed
# while unearned (LOCKED_TINT). Colour is never the only carrier: the row's
# text says "Earned" or "Progress: value / goal".
#
# CONCEALED
# set_icon(texture, earned, concealed = true) keeps the frame EMPTY even if
# a texture is assigned, so a future hidden/secret entry cannot spoil its
# art. No shipped view sets it; no secret rules exist today.
# ---------------------------------------------------------------------------

const ICON_SIZE := 64.0
const MIN_ICON_SIZE := 40.0
# Share of the row's content width the artwork may take before it shrinks.
const WIDTH_SHARE := 0.12
const BORDER := 2
# Horizontal gap between the frame and the row's text column.
const TEXT_GAP := 12
const FILL_COLOR := Color(0.07, 0.05, 0.04, 1.0)
const FRAME_BORDER := Color(0.55, 0.42, 0.26, 1.0)
const EARNED_BORDER := Color(1.0, 0.83, 0.49, 1.0)
const LOCKED_TINT := Color(0.6, 0.6, 0.6, 1.0)

var art: TextureRect
var side: float = ICON_SIZE
var earned := false
var concealed := false
# See STATUS: true = state-specific art drawn exactly as authored.
var exact := false
var _assigned: Texture2D
var _style: StyleBoxFlat


func _init() -> void:
	name = "Icon"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_style = StyleBoxFlat.new()
	_style.bg_color = FILL_COLOR
	_style.border_color = FRAME_BORDER
	_style.set_border_width_all(BORDER)
	_style.set_corner_radius_all(3)
	_style.content_margin_left = BORDER
	_style.content_margin_right = BORDER
	_style.content_margin_top = BORDER
	_style.content_margin_bottom = BORDER
	add_theme_stylebox_override("panel", _style)
	art = TextureRect.new()
	art.name = "Art"
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art.focus_mode = Control.FOCUS_NONE
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	art.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(art)
	_apply_side()
	_apply_status()


# ------------------------------------------------------------------ public --

func set_icon(texture: Texture2D, is_earned: bool, is_concealed: bool = false, is_exact: bool = false) -> void:
	# null (or a concealed entry) keeps the frame EMPTY; see the header.
	_assigned = texture
	earned = is_earned
	concealed = is_concealed
	exact = is_exact
	if concealed:
		art.texture = null
	else:
		art.texture = texture
	_apply_status()


func get_icon() -> Texture2D:
	# The texture actually drawn (null while empty or concealed).
	return art.texture


func get_assigned_icon() -> Texture2D:
	# The texture the screen passed, even while concealed.
	return _assigned


func has_artwork() -> bool:
	return art.texture != null


func set_side(value: float) -> void:
	var clean := clampf(value, MIN_ICON_SIZE, ICON_SIZE) if is_finite(value) else ICON_SIZE
	clean = floorf(clean)
	if is_equal_approx(clean, side):
		return
	side = clean
	_apply_side()


func outer_size() -> float:
	# Frame width/height including its border.
	return side + 2.0 * BORDER


static func side_for_width(content_width: float) -> float:
	# Artwork side for a row whose content (inside its padding) is
	# content_width logical pixels wide. Unknown widths (<= 0, NaN) use the
	# full ICON_SIZE.
	if not is_finite(content_width) or content_width <= 0.0:
		return ICON_SIZE
	return floorf(clampf(content_width * WIDTH_SHARE, MIN_ICON_SIZE, ICON_SIZE))


# ----------------------------------------------------------------- private --

func _apply_side() -> void:
	art.custom_minimum_size = Vector2(side, side)
	custom_minimum_size = Vector2(outer_size(), outer_size())


func _apply_status() -> void:
	_style.border_color = EARNED_BORDER if earned else FRAME_BORDER
	art.modulate = Color.WHITE if earned or exact else LOCKED_TINT
