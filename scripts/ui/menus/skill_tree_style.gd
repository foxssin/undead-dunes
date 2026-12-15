extends RefCounted

# ---------------------------------------------------------------------------
# SkillTreeStyle: the shared pixel look of the Skill Tree dialog, its
# purchase dialog and the passive loadout panel
# (docs/ARCHITECTURE.md "Skill trees", look). Presentation only; preloaded (no global class).
#
#   palette   dark charcoal / brown panels, sand text, bronze pixel borders,
#             ONE restrained accent per character (Reaper teal)
#   boxes     square corners, solid borders, no anti-aliasing
#   COMPACT   below a PHYSICAL window width of COMPACT_WINDOW (canvas_items
#             stretch keeps a 1280-wide virtual canvas, so 640x480 shows it at
#             half size) every remembered font size is multiplied by
#             COMPACT_SCALE, so no required text becomes tiny. Controls opt in
#             with remember_font(); apply_font_scale() walks a subtree.
# ---------------------------------------------------------------------------

const CHARCOAL := Color(0.075, 0.066, 0.06)
const PANEL := Color(0.105, 0.085, 0.07)
const PANEL_DEEP := Color(0.085, 0.07, 0.06)
const SAND := Color(0.95, 0.88, 0.72)
const GOLD := Color(0.9, 0.74, 0.46)
const BRONZE := Color(0.6, 0.42, 0.22)
const BRONZE_DIM := Color(0.36, 0.27, 0.18)
const MUTED := Color(0.68, 0.62, 0.53)
const GOOD := Color(0.62, 0.92, 0.55)
const WARN := Color(1.0, 0.62, 0.42)
const COMPACT_WINDOW := 1000
const COMPACT_SCALE := 1.5
const FONT_META := &"skill_ui_base_font"

# Restrained character accents (focus rims, owned nodes, connectors).
const ACCENTS := {
	&"gunslinger": Color(0.95, 0.74, 0.38),
	&"desert_reaper": Color(0.38, 0.96, 0.86),
	&"scattergunner": Color(0.93, 0.54, 0.38),
}


static func accent(character_id: StringName) -> Color:
	return ACCENTS.get(character_id, GOLD)


static func is_compact(node: Node) -> bool:
	# The PHYSICAL window width decides (see COMPACT).
	if node == null or not node.is_inside_tree():
		return false
	var window := node.get_window()
	return window != null and window.size.x < COMPACT_WINDOW


static func box(border: Color, fill: Color, width: int = 2, margin: int = 10) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(0)
	style.anti_aliasing = false
	style.content_margin_left = margin
	style.content_margin_right = margin
	style.content_margin_top = maxi(4, margin - 4)
	style.content_margin_bottom = maxi(4, margin - 4)
	return style


static func remember_font(control: Control, font_size: int) -> void:
	control.set_meta(FONT_META, font_size)
	control.add_theme_font_size_override("font_size", font_size)


static func apply_font_scale(root: Node, factor: float) -> void:
	# Every remembered control below `root` gets base size x factor.
	if root == null:
		return
	if root is Control and root.has_meta(FONT_META):
		(root as Control).add_theme_font_size_override("font_size", roundi(float(root.get_meta(FONT_META)) * factor))
	for child in root.get_children():
		apply_font_scale(child, factor)


static func label(font_size: int, color: Color, source: String = "") -> Label:
	var result := Label.new()
	result.text = source
	result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	result.mouse_filter = Control.MOUSE_FILTER_IGNORE
	result.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	remember_font(result, font_size)
	result.add_theme_color_override("font_color", color)
	return result


static func button(source: String, focus_color: Color, font_size: int = 17) -> Button:
	var result := Button.new()
	result.text = source
	result.custom_minimum_size.y = 40
	result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	remember_font(result, font_size)
	style_button(result, focus_color)
	return result


static func style_button(target: Button, focus_color: Color) -> void:
	target.add_theme_stylebox_override("normal", box(BRONZE, Color(0.15, 0.11, 0.08), 2))
	target.add_theme_stylebox_override("hover", box(GOLD, Color(0.2, 0.15, 0.1), 2))
	target.add_theme_stylebox_override("focus", box(focus_color, Color(0, 0, 0, 0), 3))
	target.add_theme_stylebox_override("pressed", box(GOLD, Color(0.25, 0.18, 0.11), 2))
	target.add_theme_stylebox_override("hover_pressed", box(GOLD, Color(0.25, 0.18, 0.11), 2))
	target.add_theme_stylebox_override("disabled", box(BRONZE_DIM, Color(0.09, 0.075, 0.065), 2))
	target.add_theme_color_override("font_color", SAND)
	target.add_theme_color_override("font_pressed_color", GOLD)
	target.add_theme_color_override("font_hover_color", SAND)
	target.add_theme_color_override("font_focus_color", SAND)
	target.add_theme_color_override("font_disabled_color", MUTED)
