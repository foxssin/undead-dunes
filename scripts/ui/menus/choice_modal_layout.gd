class_name ChoiceModalLayout
extends RefCounted

# ---------------------------------------------------------------------------
# ChoiceModalLayout: the ONE readable modal frame shared by the level-up,
# oasis and mutation choices. It only BUILDS and SIZES controls; it owns no
# offer, token, arming or transaction rule (those stay in each menu and its
# controller, which differ on purpose).
#
#   Dim (gameplay stays visible behind it)
#   CenterContainer
#     <panel_name> PanelContainer   espresso brown, thin warm gold border
#       MarginContainer
#         Column
#           Header   Heading (accent) | Context | PausedBadge | Status
#           Info     secondary lines (build, pending choices ...), optional
#           CardScroll -> Cards   ChoiceCard x N, vertically stacked
#           Footer   PromptBar (navigate) | RerollSlot | PromptBar (confirm)
#
# RESPONSIVE (update_responsive, on every viewport resize)
# The project stretches canvas_items with "expand", so the logical canvas is
# never smaller than 1280x720 but a 640x480 window shows it at half size.
# text_scale = clamp(min(1 / physical-to-logical factor, logical height /
# 720), 1, MAX_TEXT_SCALE): fonts, artwork and paddings grow on small
# physical windows (where the taller 1280x960 canvas has room for it) and
# stay at 1.0 on 1280x720 and 1920x1080. The card column is a BOUNDED
# ScrollContainer: its height is min(cards, space left by header/footer), so
# the header and the live prompts always stay on screen, the focused card is
# scrolled into view (follow_focus) and nothing is clipped or squeezed into
# unreadably small text. Fewer cards simply make a shorter panel.
# WIDTH: the panel aims at PANEL_WIDTH_FRACTION (80 %) of the logical canvas
# width (about 1024 px on 1280x720), with the card width clamped between
# MIN_CARD_WIDTH * text_scale and MAX_CARD_WIDTH (long lines stay readable
# on ultra-wide canvases) and never wider than the canvas minus the outer
# margins and the scroll bar reserve.
# HEIGHT: the panel never grows beyond MAX_PANEL_HEIGHT (the 720 px height of
# the 16:9 reference canvas), even on the taller 1280x960 canvas of a 4:3
# window; longer content scrolls inside the bounded card column instead. So
# every readable modal fits a 1280x720 logical area at every window size.
#
# HIDDEN / INITIAL LAYOUT
# A hidden menu is never sorted by its containers, so its wrapping labels
# would measure at width 0 (one character per line: a runaway minimum
# height). The layout passes the card width to every ChoiceCard
# (set_content_width) and primes the info/context labels the same way while
# the menu is hidden or a label was never sized (ChoiceCard.prime_wrap_width).
# _fit() therefore sees the true wrapped heights already on the first
# visible frame; after that the containers own the widths.
#
# PLACEMENT (keeps choice panels centred in the viewport)
# The CenterContainer centres the panel inside its OWN size, and a control
# that once had to grow to a larger child minimum is not reliably shrunk back
# in the same settle. A locale re-render of the four long mutation cards (DE,
# PL, pseudo) briefly raised the panel minimum above the 1280x720 canvas
# before _fit() re-bounded the scroll column; the CenterContainer kept the
# enlarged 1284x762 box and centred the correctly bounded 1036x696 panel in
# it (position 124,33 -> bottom 729 > 720, footer clipped). The layout
# therefore (1) resets the CenterContainer to the canvas whenever it is larger
# and the panel fits, and (2) after EVERY container sort and every _fit()
# places the panel itself: centred on the actual canvas (viewport rect), never
# above/left of 0, so with the bounded height (canvas - 2 x OUTER_MARGIN) the
# header and footer keep the outer margin. Text sizes, rows, the scroll bound
# and focus following are unchanged; only the panel's position is decided
# here instead of by the stale container size.
#
# REROLL SLOT
# Footer/RerollSlot (a CenterContainer) reserves the middle footer position.
# By default it is empty, hidden, unfocusable and mouse-transparent: the
# oasis, mutation and other choice families never show or focus anything
# there. ONLY a menu that calls create_reroll_button() (the level-up menu)
# gets a real Button "RerollButton" inside a visible slot; that menu owns its
# text, enabled state, focus links and the request it emits. The layout only
# styles and sizes it (no artwork; the gold focus outline and a dimmed
# disabled look match the cards).
# ---------------------------------------------------------------------------

const PANEL_COLOR := Color(0.09, 0.055, 0.04, 0.98)
const PANEL_BORDER := Color(0.85, 0.6, 0.25, 1.0)
const DIM_COLOR := Color(0.0, 0.0, 0.0, 0.6)
const INFO_COLOR := Color(0.9, 0.83, 0.7, 1.0)
const CONTEXT_COLOR := Color(1.0, 0.94, 0.82, 1.0)
const BADGE_COLOR := Color(0.2, 0.14, 0.09, 1.0)
const BADGE_BORDER := Color(0.62, 0.48, 0.3, 1.0)
const GOLD := Color(1.0, 0.83, 0.49, 1.0)
const OASIS_CYAN := Color(0.45, 0.95, 1.0, 1.0)

const PANEL_WIDTH_FRACTION := 0.8
const MIN_CARD_WIDTH := 560.0
const MAX_CARD_WIDTH := 1120.0
# Panel border (2 px each side) plus the vertical scroll bar reserved by _fit.
const PANEL_BORDER_X := 4.0
const SCROLL_RESERVE := 20.0
# See HEIGHT.
const MAX_PANEL_HEIGHT := 720.0
const HEADING_SIZE := 24
const CONTEXT_SIZE := 15
const BADGE_SIZE := 13
const INFO_SIZE := 14
const PROMPT_SIZE := 15
const PROMPT_GLYPH := 24.0
const MAX_TEXT_SCALE := 1.35
const OUTER_MARGIN := 12.0
const MIN_SCROLL_HEIGHT := 96.0
const REROLL_SIZE := 16
const REROLL_TEXT := Color(1.0, 0.94, 0.82, 1.0)
const REROLL_DISABLED_TEXT := Color(0.58, 0.53, 0.46, 1.0)

var root: Control
var dim: ColorRect
var center: CenterContainer
var panel: PanelContainer
var margin: MarginContainer
var column: VBoxContainer
var header: HBoxContainer
var heading: Label
var context_label: Label
var paused_badge: Label
var status_label: Label
var info_label: Label
var scroll: ScrollContainer
var cards_box: VBoxContainer
var cards: Array[ChoiceCard] = []
var footer: HBoxContainer
var prompt_bar: PromptBar
var confirm_bar: PromptBar
var reroll_slot: Control
# Only set by create_reroll_button() (see REROLL SLOT).
var reroll_button: Button = null
var accent: Color = GOLD
var text_scale: float = 1.0
# The current card width (logical px), see WIDTH.
var card_width: float = 0.0
var _fit_queued := false


static func build(owner: Control, card_names: PackedStringArray, accent_color: Color,
		panel_name: String = "PanelContainer") -> ChoiceModalLayout:
	var layout := ChoiceModalLayout.new()
	layout._build(owner, card_names, accent_color, panel_name)
	return layout


func _build(owner: Control, card_names: PackedStringArray, accent_color: Color, panel_name: String) -> void:
	root = owner
	accent = accent_color
	dim = ColorRect.new()
	dim.name = "Dim"
	dim.color = DIM_COLOR
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(dim)
	center = CenterContainer.new()
	center.name = "CenterContainer"
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)
	panel = PanelContainer.new()
	panel.name = panel_name
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL_COLOR
	style.border_color = PANEL_BORDER
	style.set_border_width_all(2)
	style.set_corner_radius_all(12)
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)
	# See PLACEMENT: emitted after the CenterContainer has sorted its child.
	center.sort_children.connect(_place_panel)
	margin = MarginContainer.new()
	margin.name = "MarginContainer"
	panel.add_child(margin)
	column = VBoxContainer.new()
	column.name = "VBoxContainer"
	margin.add_child(column)
	header = HBoxContainer.new()
	header.name = "Header"
	header.alignment = BoxContainer.ALIGNMENT_BEGIN
	column.add_child(header)
	heading = _label("Heading", accent)
	heading.autowrap_mode = TextServer.AUTOWRAP_OFF
	heading.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(heading)
	context_label = _label("Context", CONTEXT_COLOR)
	context_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	context_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(context_label)
	paused_badge = _label("PausedBadge", CONTEXT_COLOR)
	paused_badge.autowrap_mode = TextServer.AUTOWRAP_OFF
	paused_badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var badge_style := StyleBoxFlat.new()
	badge_style.bg_color = BADGE_COLOR
	badge_style.border_color = BADGE_BORDER
	badge_style.set_border_width_all(1)
	badge_style.set_corner_radius_all(4)
	badge_style.content_margin_left = 7.0
	badge_style.content_margin_right = 7.0
	badge_style.content_margin_top = 1.0
	badge_style.content_margin_bottom = 1.0
	paused_badge.add_theme_stylebox_override("normal", badge_style)
	header.add_child(paused_badge)
	status_label = _label("Status", GOLD)
	status_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	status_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	header.add_child(status_label)
	info_label = _label("Info", INFO_COLOR)
	column.add_child(info_label)
	scroll = ScrollContainer.new()
	scroll.name = "CardScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.follow_focus = true
	scroll.focus_mode = Control.FOCUS_NONE
	scroll.get_v_scroll_bar().focus_mode = Control.FOCUS_NONE
	scroll.get_h_scroll_bar().focus_mode = Control.FOCUS_NONE
	column.add_child(scroll)
	cards_box = VBoxContainer.new()
	cards_box.name = "Cards"
	cards_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(cards_box)
	for card_name in card_names:
		# Cards keep the shared gold selection (outline + marker); the accent
		# only colours the modal's own heading (oasis cyan, level-up gold).
		var card := ChoiceCard.new()
		card.name = card_name
		cards_box.add_child(card)
		cards.append(card)
	footer = HBoxContainer.new()
	footer.name = "Footer"
	column.add_child(footer)
	prompt_bar = PromptBar.new()
	prompt_bar.name = "PromptBar"
	prompt_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(prompt_bar)
	prompt_bar.alignment = FlowContainer.ALIGNMENT_BEGIN
	reroll_slot = CenterContainer.new()
	reroll_slot.name = "RerollSlot"
	reroll_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	reroll_slot.focus_mode = Control.FOCUS_NONE
	reroll_slot.visible = false
	footer.add_child(reroll_slot)
	confirm_bar = PromptBar.new()
	confirm_bar.name = "ConfirmPromptBar"
	confirm_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(confirm_bar)
	confirm_bar.alignment = FlowContainer.ALIGNMENT_END
	cards_box.minimum_size_changed.connect(queue_fit)
	info_label.minimum_size_changed.connect(queue_fit)
	header.minimum_size_changed.connect(queue_fit)
	footer.minimum_size_changed.connect(queue_fit)
	update_responsive()


func set_prompts(navigate: Array, confirm: Array) -> void:
	# [[action, verb source], ...] for the left (navigate) and right (confirm)
	# bars. Glyphs follow the live device/family/remapping (PromptGlyph).
	prompt_bar.set_entries(navigate)
	confirm_bar.set_entries(confirm)


func get_panel() -> PanelContainer:
	return panel


func create_reroll_button() -> Button:
	# See REROLL SLOT. Idempotent; the slot becomes visible but stays itself
	# unfocusable and mouse-transparent (only the button takes input).
	if reroll_button != null and is_instance_valid(reroll_button):
		return reroll_button
	reroll_button = Button.new()
	reroll_button.name = "RerollButton"
	# The menu renders translated text itself (tr_format with the count).
	reroll_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	reroll_button.focus_mode = Control.FOCUS_ALL
	reroll_button.mouse_filter = Control.MOUSE_FILTER_STOP
	reroll_button.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	reroll_button.add_theme_stylebox_override("normal", _reroll_style(ChoiceCard.CARD_COLOR, ChoiceCard.CARD_BORDER, 1))
	reroll_button.add_theme_stylebox_override("hover", _reroll_style(ChoiceCard.CARD_COLOR.lightened(0.06), ChoiceCard.HOVER_BORDER, 2))
	var selected := _reroll_style(ChoiceCard.SELECTED_COLOR, ChoiceCard.SELECTED_BORDER, 3)
	reroll_button.add_theme_stylebox_override("focus", selected)
	reroll_button.add_theme_stylebox_override("pressed", selected)
	reroll_button.add_theme_stylebox_override("hover_pressed", selected)
	reroll_button.add_theme_stylebox_override("disabled", _reroll_style(ChoiceCard.DISABLED_COLOR, ChoiceCard.DISABLED_BORDER, 1))
	for key in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color", "font_hover_pressed_color"]:
		reroll_button.add_theme_color_override(key, REROLL_TEXT)
	reroll_button.add_theme_color_override("font_disabled_color", REROLL_DISABLED_TEXT)
	reroll_slot.add_child(reroll_button)
	reroll_slot.visible = true
	_size_reroll_button()
	queue_fit()
	return reroll_button


func _size_reroll_button() -> void:
	if reroll_button == null or not is_instance_valid(reroll_button):
		return
	var s := text_scale
	reroll_button.add_theme_font_size_override("font_size", roundi(REROLL_SIZE * s))
	reroll_button.custom_minimum_size = Vector2(roundf(120.0 * s), roundf(PROMPT_GLYPH * s + 10.0 * s))


static func _reroll_style(color: Color, border: Color, width: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(8)
	style.content_margin_left = 14.0
	style.content_margin_right = 14.0
	style.content_margin_top = 4.0
	style.content_margin_bottom = 4.0
	return style


func update_responsive() -> void:
	if root == null or not is_instance_valid(root) or not root.is_inside_tree():
		return
	var logical := root.get_viewport_rect().size
	var viewport := root.get_viewport()
	var physical := logical
	if viewport is Window:
		physical = Vector2((viewport as Window).size)
	var shrink := physical.y / maxf(logical.y, 1.0) if physical.y > 0.0 else 1.0
	var by_window := 1.0 / maxf(shrink, 0.01)
	text_scale = clampf(minf(by_window, logical.y / 720.0), 1.0, MAX_TEXT_SCALE)
	var s := text_scale
	var side := int(roundf(18.0 * s))
	var top := int(roundf(12.0 * s))
	margin.add_theme_constant_override("margin_left", side)
	margin.add_theme_constant_override("margin_right", side)
	margin.add_theme_constant_override("margin_top", top)
	margin.add_theme_constant_override("margin_bottom", top)
	column.add_theme_constant_override("separation", int(roundf(8.0 * s)))
	header.add_theme_constant_override("separation", int(roundf(10.0 * s)))
	cards_box.add_theme_constant_override("separation", int(roundf(8.0 * s)))
	footer.add_theme_constant_override("separation", int(roundf(12.0 * s)))
	heading.add_theme_font_size_override("font_size", roundi(HEADING_SIZE * s))
	context_label.add_theme_font_size_override("font_size", roundi(CONTEXT_SIZE * s))
	paused_badge.add_theme_font_size_override("font_size", roundi(BADGE_SIZE * s))
	status_label.add_theme_font_size_override("font_size", roundi(CONTEXT_SIZE * s))
	info_label.add_theme_font_size_override("font_size", roundi(INFO_SIZE * s))
	card_width = card_width_for(logical.x, s, side)
	for card in cards:
		card.set_text_scale(s)
		card.custom_minimum_size.x = card_width
		card.set_content_width(card_width)
	_prime_hidden_labels()
	_size_reroll_button()
	for bar in [prompt_bar, confirm_bar]:
		var prompt := bar as PromptBar
		if prompt.font_size != roundi(PROMPT_SIZE * s):
			prompt.font_size = roundi(PROMPT_SIZE * s)
			prompt.glyph_height = roundf(PROMPT_GLYPH * s)
			prompt.set_entries(prompt.entries)
	# PromptBar centres itself in _ready(); keep the footer's left/right split.
	prompt_bar.alignment = FlowContainer.ALIGNMENT_BEGIN
	confirm_bar.alignment = FlowContainer.ALIGNMENT_END
	queue_fit()


static func card_width_for(canvas_width: float, factor: float, side_margin: float) -> float:
	# See WIDTH. The panel = card + 2 side margins + border (+ scroll bar
	# while scrolling), so the card gets the 80 % target minus that chrome.
	# factor = text_scale (the minimum grows with the text).
	var wanted := canvas_width * PANEL_WIDTH_FRACTION - 2.0 * side_margin - PANEL_BORDER_X
	var width := clampf(wanted, MIN_CARD_WIDTH * factor, MAX_CARD_WIDTH)
	var room := canvas_width - 2.0 * (OUTER_MARGIN + side_margin) - PANEL_BORDER_X - SCROLL_RESERVE
	return floorf(maxf(minf(width, room), 1.0))


func _prime_hidden_labels() -> void:
	# See HIDDEN / INITIAL LAYOUT. The column is as wide as the cards; the
	# context label shares the header row with the unwrapped heading, badge
	# and status labels.
	if card_width <= 0.0:
		return
	ChoiceCard.prime_wrap_width(info_label, card_width)
	var context_width := card_width
	var gap := float(header.get_theme_constant("separation"))
	for other: Label in [heading, paused_badge, status_label]:
		if other.visible:
			context_width -= other.get_combined_minimum_size().x + gap
	ChoiceCard.prime_wrap_width(context_label, maxf(context_width, 1.0))


func queue_fit() -> void:
	if _fit_queued or root == null or not is_instance_valid(root):
		return
	_fit_queued = true
	_fit.call_deferred()


func fit_now() -> void:
	# Synchronous variant (tests and the first present()).
	_fit_queued = true
	_fit()


func _fit() -> void:
	# Bound the card column so header + footer always stay on screen.
	_fit_queued = false
	if root == null or not is_instance_valid(root) or not root.is_inside_tree():
		return
	var logical := root.get_viewport_rect().size
	_prime_hidden_labels()
	var cards_height := cards_box.get_combined_minimum_size().y
	var chrome := panel.get_combined_minimum_size().y - scroll.get_combined_minimum_size().y
	# See HEIGHT: never taller than the 16:9 reference canvas.
	var available := minf(logical.y, MAX_PANEL_HEIGHT) - 2.0 * OUTER_MARGIN - chrome
	var target := clampf(cards_height, minf(MIN_SCROLL_HEIGHT, cards_height), maxf(available, MIN_SCROLL_HEIGHT))
	target = ceilf(target)
	if not is_equal_approx(scroll.custom_minimum_size.y, target):
		scroll.custom_minimum_size.y = target
	# While scrolling, the vertical bar takes room beside the cards; reserve
	# it so the cards keep their full width instead of being clipped.
	var width := cards_box.get_combined_minimum_size().x
	if target + 0.5 < cards_height:
		width += scroll.get_v_scroll_bar().get_combined_minimum_size().x + 4.0
	if not is_equal_approx(scroll.custom_minimum_size.x, width):
		scroll.custom_minimum_size.x = width
	# See PLACEMENT: drop a stale oversized CenterContainer and place the panel.
	var canvas := Rect2(Vector2.ZERO, logical)
	var center_rect := Rect2(center.position, center.size)
	var wanted := panel.get_combined_minimum_size()
	if not canvas.encloses(center_rect) and wanted.x <= logical.x and wanted.y <= logical.y:
		center.position = Vector2.ZERO
		center.size = logical
	_place_panel()


static func panel_target_position(canvas_size: Vector2, panel_size: Vector2) -> Vector2:
	# See PLACEMENT: centred on the canvas, never above/left of the origin.
	return Vector2(maxf(0.0, floorf((canvas_size.x - panel_size.x) * 0.5)),
		maxf(0.0, floorf((canvas_size.y - panel_size.y) * 0.5)))


func _place_panel() -> void:
	# See PLACEMENT. Position only (the container keeps the size = minimum);
	# moving a container child never queues another sort, so no loop.
	if root == null or not is_instance_valid(root) or not root.is_inside_tree() or panel == null:
		return
	var logical := root.get_viewport_rect().size
	var target := panel_target_position(logical, panel.size)
	if not panel.global_position.is_equal_approx(target):
		panel.global_position = target


func is_scrolling() -> bool:
	return scroll.custom_minimum_size.y + 0.5 < cards_box.get_combined_minimum_size().y


func visible_cards() -> Array[ChoiceCard]:
	var result: Array[ChoiceCard] = []
	for card in cards:
		if card.visible:
			result.append(card)
	return result


func _label(node_name: String, color: Color) -> Label:
	var label := Label.new()
	label.name = node_name
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_color_override("font_color", color)
	return label
