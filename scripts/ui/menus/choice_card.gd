class_name ChoiceCard
extends Button

# ---------------------------------------------------------------------------
# ChoiceCard: ONE readable choice card, shared by the level-up, oasis and
# mutation modals (upgrade_menu.gd, oasis_reward_menu.gd, mutation_menu.gd).
#
# WHAT IT IS (and is not)
# A plain Button whose visible content is drawn by child controls:
#
#   [>] [ artwork ]  TITLE            NEW       Next rank: 1/3
#                    condition / context row (warm sand)
#                    +0.3 m reach                (green, larger: primary)
#                    3.0 m -> 3.3 m              (ivory, neutral)
#
# It knows nothing about upgrades, oasis rewards or mutations: the owning
# menu renders a plain VIEW dictionary (already translated strings) and the
# card only lays it out. Transaction rules (arming, held-input release,
# single submission, stale-offer validation) stay in the menus and their
# controllers; the card's `pressed` signal is the ONLY input it produces.
#
# INPUT SAFETY
# Every child is mouse-transparent (MOUSE_FILTER_IGNORE) and unfocusable
# (FOCUS_NONE), so the WHOLE card is one click/focus/confirm target and no
# label, frame or texture can swallow a click, a key or a controller button.
# A disabled card cannot take focus (MenuFocus.sync_disabled). The card
# itself uses MOUSE_FILTER_PASS so an unhandled mouse wheel still scrolls the
# menu's bounded card column.
#
# VIEW (set_view)
#   "id"      StringName  stable artwork key (upgrade/option/mutation id)
#   "title"   String      card heading
#   "badge"   String      optional small badge, e.g. "NEW" ("" = none)
#   "rank"    String      optional rank context, e.g. "Next rank: 1/3"
#   "rows"    Array       {"text": String, "tone": StringName,
#                          "primary": bool (optional, larger font)}
#                          A TONE_BAD / TONE_UNAVAILABLE row always uses the
#                          same larger size, so a cost is never smaller than
#                          the benefit it trades against.
#   "enabled" bool        false = distinct disabled look (reason row stays
#                          readable in its own colour)
# Tones: TONE_GOOD (benefit, green), TONE_BAD (cost/drawback, orange-red),
# TONE_NEUTRAL (context such as "3.0 m -> 3.3 m"), TONE_CONDITION (trigger,
# requirement or limit), TONE_UNAVAILABLE (why a card cannot be chosen).
# Colour is never the only carrier of meaning: every row's TEXT carries its
# sign or wording ("+25%", "-10%", "Give up 1 stored Cure", "Replaces ...").
#
# SELECTION
# The focused card gets a brighter warm brown background, a thick gold
# outline AND a drawn arrow marker in the reserved left gutter (a shape, not
# a colour, so the selection stays visible without colour vision). Hover
# alone only lightens the border, so the card that Confirm will take is
# always the one with the marker.
#
# ARTWORK (empty by design until real assets exist)
# The left frame always reserves its square. set_artwork(texture) shows an
# optional Inspector-assigned Texture2D (aspect kept, fitted inside the
# frame); null leaves the frame genuinely EMPTY (no placeholder icon, text
# or generated art). Menus look textures up by the STABLE id, never by the
# card slot (see ChoiceArtwork).
#
# RESPONSIVE SIZE
# set_text_scale() scales fonts, artwork and gutters together (menus raise
# it on small physical windows). The card's minimum height follows its
# wrapped content, so long localized lines grow the card instead of being
# clipped; the menu's bounded scroll area takes over when space runs out.
#
# TYPOGRAPHY
# The emphasized PRIMARY benefit row is the largest text on the card (larger
# than the title and clearly larger than the body rows), matching the
# approved readable mockup. Every cost, drawback or unavailable row uses the
# same emphasized size, so a downside is never smaller than the benefit.
#
# HIDDEN / INITIAL LAYOUT (wrap-width priming)
# Godot containers never sort hidden children, so an autowrapped Label in a
# menu that has not been shown yet keeps width 0, and AUTOWRAP_WORD_SMART
# then breaks after EVERY character: the card's (and the panel's) minimum
# height runs away to thousands of pixels until the first visible sort. The
# layout therefore tells each card its content width (set_content_width) and,
# while the card is NOT visible in the tree (or a label was never sized), the
# known text-column width is written into the wrapping labels directly. Once
# visible, the containers own those widths again; priming never runs on a
# sorted visible label, so the two can never fight or oscillate.
# ---------------------------------------------------------------------------

const TONE_GOOD := &"good"
const TONE_BAD := &"bad"
const TONE_NEUTRAL := &"neutral"
const TONE_CONDITION := &"condition"
const TONE_UNAVAILABLE := &"unavailable"
const TONES: Array[StringName] = [TONE_GOOD, TONE_BAD, TONE_NEUTRAL, TONE_CONDITION, TONE_UNAVAILABLE]

const CARD_COLOR := Color(0.16, 0.105, 0.065, 1.0)
const CARD_BORDER := Color(0.5, 0.36, 0.2, 1.0)
const HOVER_BORDER := Color(0.78, 0.58, 0.3, 1.0)
const SELECTED_COLOR := Color(0.3, 0.195, 0.095, 1.0)
const SELECTED_BORDER := Color(1.0, 0.8, 0.4, 1.0)
const DISABLED_COLOR := Color(0.095, 0.07, 0.055, 1.0)
const DISABLED_BORDER := Color(0.3, 0.24, 0.17, 1.0)
const FRAME_COLOR := Color(0.07, 0.05, 0.04, 1.0)
const FRAME_BORDER := Color(0.55, 0.42, 0.26, 1.0)
const TITLE_COLOR := Color(1.0, 0.86, 0.55, 1.0)
const TEXT_COLOR := Color(1.0, 0.94, 0.82, 1.0)
const GOOD_COLOR := Color(0.55, 0.95, 0.45, 1.0)
const BAD_COLOR := Color(1.0, 0.56, 0.38, 1.0)
const CONDITION_COLOR := Color(0.93, 0.8, 0.58, 1.0)
const NEUTRAL_COLOR := Color(0.86, 0.8, 0.7, 1.0)
const DISABLED_TEXT_COLOR := Color(0.58, 0.53, 0.46, 1.0)
const BADGE_COLOR := Color(0.16, 0.32, 0.12, 1.0)
const BADGE_BORDER := Color(0.55, 0.95, 0.45, 1.0)

# Sizes at text scale 1.0 (logical pixels of the 1280x720 canvas).
const TITLE_SIZE := 20
const PRIMARY_SIZE := 22
const ROW_SIZE := 16
const SMALL_SIZE := 14
const ART_SIZE := 64.0
const GUTTER := 22.0
const MARKER_SIZE := Vector2(10.0, 16.0)
const PADDING := 7.0
# Horizontal gaps at text scale 1.0 (see _apply_sizes and text_width()).
const RIGHT_MARGIN := 12.0
const ART_GAP := 12.0
const HEADING_GAP := 8.0

var artwork_key: StringName = &""
var view: Dictionary = {}
var text_scale: float = 1.0
# The card width the layout gives this card (0 = unknown). See HIDDEN /
# INITIAL LAYOUT.
var content_width: float = 0.0
var accent: Color = SELECTED_BORDER
var body: MarginContainer
var art_frame: PanelContainer
var art_rect: TextureRect
var title_label: Label
var badge_label: Label
var rank_label: Label
var rows_box: VBoxContainer
var marker: Control
var _row_labels: Array[Label] = []


func _init() -> void:
	focus_mode = Control.FOCUS_ALL
	# PASS: the card handles its own clicks, but an unhandled mouse wheel
	# reaches the menu's bounded ScrollContainer (STOP would swallow it).
	mouse_filter = Control.MOUSE_FILTER_PASS
	text = ""
	clip_contents = false
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_build()
	_apply_styles()
	_apply_sizes()


func _ready() -> void:
	body.minimum_size_changed.connect(_sync_height)
	_sync_height()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_FOCUS_ENTER, NOTIFICATION_FOCUS_EXIT, NOTIFICATION_DRAW, NOTIFICATION_VISIBILITY_CHANGED:
			# The marker reads the live focus/disabled state while drawing;
			# queue_redraw() is deferred, so this is safe inside a draw pass.
			if marker != null:
				marker.queue_redraw()


# ------------------------------------------------------------------ public --

func set_view(new_view: Dictionary) -> void:
	view = new_view.duplicate(true)
	artwork_key = StringName(view.get("id", &""))
	var enabled := bool(view.get("enabled", true))
	title_label.text = String(view.get("title", ""))
	var badge := String(view.get("badge", ""))
	badge_label.text = badge
	badge_label.visible = not badge.is_empty()
	var rank := String(view.get("rank", ""))
	rank_label.text = rank
	rank_label.visible = not rank.is_empty()
	var rows: Array = view.get("rows", [])
	while _row_labels.size() < rows.size():
		var label := _make_label("Row%d" % (_row_labels.size() + 1))
		rows_box.add_child(label)
		_row_labels.append(label)
	for index in range(_row_labels.size()):
		var label := _row_labels[index]
		if index >= rows.size():
			label.text = ""
			label.hide()
			continue
		var row: Dictionary = rows[index]
		label.text = String(row.get("text", ""))
		label.show()
		label.set_meta(&"tone", StringName(row.get("tone", TONE_NEUTRAL)))
		label.set_meta(&"primary", bool(row.get("primary", false)))
	title_label.add_theme_color_override("font_color", TITLE_COLOR if enabled else DISABLED_TEXT_COLOR)
	badge_label.modulate = Color.WHITE if enabled else Color(1, 1, 1, 0.5)
	rank_label.add_theme_color_override("font_color", CONDITION_COLOR if enabled else DISABLED_TEXT_COLOR)
	art_frame.modulate = Color.WHITE if enabled else Color(1, 1, 1, 0.55)
	_apply_row_styles(enabled)
	_sync_height()


func set_artwork(texture: Texture2D) -> void:
	# null keeps the reserved frame EMPTY (see ARTWORK).
	art_rect.texture = texture


func get_artwork() -> Texture2D:
	return art_rect.texture


func set_text_scale(value: float) -> void:
	var clean := clampf(value, 0.75, 2.0) if is_finite(value) else 1.0
	if is_equal_approx(clean, text_scale):
		return
	text_scale = clean
	_apply_sizes()
	_apply_row_styles(bool(view.get("enabled", true)))
	_sync_height()


func set_content_width(value: float) -> void:
	# The whole card width chosen by ChoiceModalLayout (see HIDDEN / INITIAL
	# LAYOUT). Sizing only: never changes the view, focus or input state.
	var clean := maxf(value, 0.0) if is_finite(value) else 0.0
	if is_equal_approx(clean, content_width):
		return
	content_width = clean
	_sync_height()


func text_width() -> float:
	# The width of the text column for content_width (0 when unknown):
	# card - left gutter - right margin - artwork frame - gap.
	if content_width <= 0.0:
		return 0.0
	var s := text_scale
	return maxf(0.0, content_width - roundf(GUTTER * s) - roundf(RIGHT_MARGIN * s) - roundf(ART_SIZE * s) - roundf(ART_GAP * s))


static func prime_wrap_width(label: Label, width: float) -> void:
	# Give a wrapping label a real width while no container sorts it (hidden
	# menu or a just-created label), so its minimum height is the true
	# wrapped height instead of one character per line. Sorted visible labels
	# are left to their container.
	if label == null or width < 1.0:
		return
	if label.is_visible_in_tree() and label.size.x >= 1.0:
		return
	var clean := floorf(width)
	if absf(label.size.x - clean) < 0.5:
		return
	label.size = Vector2(clean, label.size.y)
	label.update_minimum_size()


func set_accent(color: Color) -> void:
	# The selected outline/marker colour. The three shipped modals keep the
	# default gold so "selected" looks the same everywhere.
	accent = color
	_apply_styles()
	if marker != null:
		marker.set("color", accent)
		marker.queue_redraw()


func is_selected_card() -> bool:
	# The card Confirm would take: focused, visible and enabled. The arrow
	# marker is drawn exactly in this state.
	return is_visible_in_tree() and has_focus() and not disabled


func get_row_labels() -> Array[Label]:
	var result: Array[Label] = []
	for label in _row_labels:
		if label.visible:
			result.append(label)
	return result


func get_row_tones() -> Array[StringName]:
	var result: Array[StringName] = []
	for label in get_row_labels():
		result.append(StringName(label.get_meta(&"tone", TONE_NEUTRAL)))
	return result


func get_display_text() -> String:
	# Everything the card shows, one line per element (tests, diagnostics).
	var lines := PackedStringArray()
	if not title_label.text.is_empty():
		lines.append(title_label.text)
	if badge_label.visible:
		lines.append(badge_label.text)
	if rank_label.visible:
		lines.append(rank_label.text)
	for label in get_row_labels():
		lines.append(label.text)
	return "\n".join(lines)


func get_text_controls() -> Array[Label]:
	# Every visible text control (layout checks: nothing clipped or hidden).
	var result: Array[Label] = [title_label]
	if badge_label.visible:
		result.append(badge_label)
	if rank_label.visible:
		result.append(rank_label)
	result.append_array(get_row_labels())
	return result


# ----------------------------------------------------------------- build --

func _build() -> void:
	body = MarginContainer.new()
	body.name = "Body"
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(body)
	var row := HBoxContainer.new()
	row.name = "Row"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(row)
	art_frame = PanelContainer.new()
	art_frame.name = "ArtFrame"
	art_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art_frame.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(art_frame)
	art_rect = TextureRect.new()
	art_rect.name = "Art"
	art_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Same fit as the character cards' Portrait: keep aspect, centred.
	art_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	art_frame.add_child(art_rect)
	var text_column := VBoxContainer.new()
	text_column.name = "Text"
	text_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_column.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	text_column.add_theme_constant_override("separation", 1)
	row.add_child(text_column)
	var heading := HBoxContainer.new()
	heading.name = "Heading"
	heading.mouse_filter = Control.MOUSE_FILTER_IGNORE
	heading.add_theme_constant_override("separation", int(HEADING_GAP))
	text_column.add_child(heading)
	title_label = _make_label("Title")
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.add_child(title_label)
	badge_label = _make_label("Badge")
	badge_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	badge_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	badge_label.add_theme_color_override("font_color", Color(0.85, 1.0, 0.78))
	var badge_style := StyleBoxFlat.new()
	badge_style.bg_color = BADGE_COLOR
	badge_style.border_color = BADGE_BORDER
	badge_style.set_border_width_all(1)
	badge_style.set_corner_radius_all(4)
	badge_style.content_margin_left = 6.0
	badge_style.content_margin_right = 6.0
	badge_style.content_margin_top = 0.0
	badge_style.content_margin_bottom = 0.0
	badge_label.add_theme_stylebox_override("normal", badge_style)
	badge_label.hide()
	heading.add_child(badge_label)
	rank_label = _make_label("Rank")
	rank_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	rank_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	rank_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rank_label.hide()
	heading.add_child(rank_label)
	rows_box = VBoxContainer.new()
	rows_box.name = "Rows"
	rows_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows_box.add_theme_constant_override("separation", 0)
	text_column.add_child(rows_box)
	var arrow := SelectionMarker.new()
	arrow.name = "SelectionMarker"
	arrow.card = self
	arrow.color = accent
	arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	arrow.focus_mode = Control.FOCUS_NONE
	marker = arrow
	add_child(marker)


func _make_label(node_name: String) -> Label:
	var label := Label.new()
	label.name = node_name
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.focus_mode = Control.FOCUS_NONE
	# The menu passes rendered text; never translate it a second time.
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.add_theme_color_override("font_color", TEXT_COLOR)
	return label


func _apply_styles() -> void:
	add_theme_stylebox_override("normal", _style(CARD_COLOR, CARD_BORDER, 1))
	add_theme_stylebox_override("hover", _style(CARD_COLOR.lightened(0.06), HOVER_BORDER, 2))
	var selected := _style(SELECTED_COLOR, accent, 3)
	add_theme_stylebox_override("focus", selected)
	add_theme_stylebox_override("pressed", selected)
	add_theme_stylebox_override("hover_pressed", selected)
	add_theme_stylebox_override("disabled", _style(DISABLED_COLOR, DISABLED_BORDER, 1))
	var frame := StyleBoxFlat.new()
	frame.bg_color = FRAME_COLOR
	frame.border_color = FRAME_BORDER
	frame.set_border_width_all(1)
	frame.set_corner_radius_all(6)
	art_frame.add_theme_stylebox_override("panel", frame)


func _apply_sizes() -> void:
	var s := text_scale
	var art := roundf(ART_SIZE * s)
	art_frame.custom_minimum_size = Vector2(art, art)
	art_rect.custom_minimum_size = Vector2(art - 2.0, art - 2.0)
	var gutter := roundf(GUTTER * s)
	body.add_theme_constant_override("margin_left", int(gutter))
	body.add_theme_constant_override("margin_right", int(roundf(RIGHT_MARGIN * s)))
	body.add_theme_constant_override("margin_top", int(roundf(PADDING * s)))
	body.add_theme_constant_override("margin_bottom", int(roundf(PADDING * s)))
	(body.get_node("Row") as HBoxContainer).add_theme_constant_override("separation", int(roundf(ART_GAP * s)))
	title_label.add_theme_font_size_override("font_size", roundi(TITLE_SIZE * s))
	badge_label.add_theme_font_size_override("font_size", roundi(SMALL_SIZE * s))
	rank_label.add_theme_font_size_override("font_size", roundi(SMALL_SIZE * s))
	var marker_size := MARKER_SIZE * s
	marker.anchor_left = 0.0
	marker.anchor_right = 0.0
	marker.anchor_top = 0.5
	marker.anchor_bottom = 0.5
	marker.offset_left = roundf((gutter - marker_size.x) * 0.5)
	marker.offset_right = marker.offset_left + marker_size.x
	marker.offset_top = -roundf(marker_size.y * 0.5)
	marker.offset_bottom = marker.offset_top + marker_size.y


func _apply_row_styles(enabled: bool) -> void:
	for label in _row_labels:
		var tone := StringName(label.get_meta(&"tone", TONE_NEUTRAL))
		# A cost, drawback or unavailable reason is never smaller than the
		# emphasized main benefit it trades against.
		var emphasized := bool(label.get_meta(&"primary", false)) or tone == TONE_BAD or tone == TONE_UNAVAILABLE
		label.add_theme_font_size_override("font_size", roundi((PRIMARY_SIZE if emphasized else ROW_SIZE) * text_scale))
		var color := tone_color(tone)
		if not enabled and tone != TONE_UNAVAILABLE:
			color = DISABLED_TEXT_COLOR
		label.add_theme_color_override("font_color", color)


static func tone_color(tone: StringName) -> Color:
	match tone:
		TONE_GOOD:
			return GOOD_COLOR
		TONE_BAD, TONE_UNAVAILABLE:
			return BAD_COLOR
		TONE_CONDITION:
			return CONDITION_COLOR
	return NEUTRAL_COLOR


func _sync_height() -> void:
	# The Button itself does not size to its children: follow the wrapped
	# content so nothing is clipped (see RESPONSIVE SIZE).
	if body == null:
		return
	_prime_wrap_widths()
	var needed := ceilf(body.get_combined_minimum_size().y)
	if not is_equal_approx(custom_minimum_size.y, needed):
		custom_minimum_size.y = needed


func _prime_wrap_widths() -> void:
	# See HIDDEN / INITIAL LAYOUT. The title shares its line with the
	# (unwrapped) badge and rank labels; rows use the full text column.
	var width := text_width()
	if width < 1.0:
		return
	var title_width := width
	for side_label: Label in [badge_label, rank_label]:
		if side_label.visible:
			title_width -= side_label.get_combined_minimum_size().x + HEADING_GAP
	prime_wrap_width(title_label, maxf(title_width, 1.0))
	for label in _row_labels:
		if label.visible:
			prime_wrap_width(label, width)


static func _style(color: Color, border: Color, width: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(8)
	style.content_margin_left = 0.0
	style.content_margin_right = 0.0
	style.content_margin_top = 0.0
	style.content_margin_bottom = 0.0
	return style


# The selection arrow: a drawn triangle (shape, not colour) shown only while
# the card is the focused, enabled choice.
class SelectionMarker extends Control:
	var card: Button
	var color: Color = Color(1.0, 0.8, 0.4, 1.0)

	func _draw() -> void:
		if card == null or not is_instance_valid(card) or not card.has_focus() or card.disabled:
			return
		draw_colored_polygon(PackedVector2Array([Vector2.ZERO, Vector2(size.x, size.y * 0.5), Vector2(0.0, size.y)]), color)
