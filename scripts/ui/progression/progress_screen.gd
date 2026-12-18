extends Control

# ---------------------------------------------------------------------------
# Progress screen (scenes/ui/progression/progress_screen.tscn): a READ-ONLY
# view of GameProgress, opened from the Title screen and from the Pause menu.
#
#   Achievements tab   every catalog achievement: an artwork frame on the
#                      left (AchievementIconSlot), then earned or progress
#                      "value / goal", missing prerequisites and the exact rule
#   Content tab        every unlock rule: character / starting world,
#                      available from the start, unlocked, or locked with the
#                      achievements it still needs (no artwork frame)
#   status line        profile state (saved, recovered, read-only, save
#                      failed, developer session). Never a path or an error.
#
# It never applies progression: it re-reads plain views from GameProgress
# whenever it is drawn, when the language changes or when the profile
# changes. Rows are rebuilt and focus is re-linked after every rebuild.
#
# ROW LAYOUT
#   Content row       PanelContainer > VBoxContainer (text)      [unchanged]
#   Achievement row   PanelContainer > HBoxContainer "Layout"
#                       > AchievementIconSlot "Icon"  (square, fixed size)
#                       > VBoxContainer "Text"        (the same labels and
#                                                     "AchievementProgress")
# Use get_row_text_box() / get_row_icon_slot() rather than child indices.
# The icon frame keeps the SAME size whether its optional texture (the view's
# "icon": the earned / unearned art of the definition's pair, else its
# one-icon fallback) is null or assigned, so the text column never moves.
# "icon_exact" pair art is drawn exactly as authored (no extra dimming). A
# view with "hidden" set (no shipped view does) keeps its frame empty.
#
# SCROLL
# A tab switch or opening the screen starts at the top. A re-render for a
# language or profile change keeps the focused row (by stable id) AND the
# scroll position: follow_focus is paused while the rebuilt, not yet sorted
# row takes focus, and the next frame restores the offset and only scrolls
# as far as needed to keep the focused row visible.
#
# CONTROLLER / KEYBOARD / MOUSE (MenuFocus rules)
# Up/Down move tab -> rows -> Back (wrapping); Left/Right switch between the
# two tab buttons; Confirm on a tab shows it; Back/Escape (ui_cancel) closes
# ONLY this screen. The owner (TitleScreen or PauseMenu) disables its own
# buttons while this screen is open and restores its focus on `closed`.
# Processes Always, so it works over a paused run and never unpauses it.
# ---------------------------------------------------------------------------

signal closed

enum Tab { ACHIEVEMENTS, CONTENT }

const EARNED_COLOR := Color(1.0, 0.83, 0.49)
const OPEN_COLOR := Color(0.93, 0.88, 0.78)
const DETAIL_COLOR := Color(0.78, 0.72, 0.62)
const LOCKED_COLOR := Color(1.0, 0.62, 0.42)
const WARNING_COLOR := Color(1.0, 0.62, 0.42)
const INFO_COLOR := Color(0.86, 0.79, 0.67)
# Left + right content margin of a row card (see _make_row_style).
const ROW_PADDING_X := 24.0

@onready var status_label: Label = %Status
@onready var achievements_tab: Button = %AchievementsTab
@onready var content_tab: Button = %ContentTab
@onready var summary_label: Label = %Summary
@onready var scroll: ScrollContainer = %Scroll
@onready var rows_box: VBoxContainer = %Rows
@onready var back_button: Button = %BackButton

var tab: Tab = Tab.ACHIEVEMENTS
# Focusable rows of the current tab, in display order.
var rows: Array[Control] = []
var prompt_bar: PromptBar
# Diagnostics for tests: how often the list was rebuilt.
var render_count: int = 0
var _empty_label: Label
# The wallet line (see _render_wallet), created on the first render.
var wallet_label: Label
var _row_style: StyleBoxFlat
var _row_focus_style: StyleBoxFlat
var _earned_row_style: StyleBoxFlat
# Scroll offset to restore after a non-resetting render (see SCROLL), and
# the render it belongs to (-1 = nothing pending).
var _kept_scroll: int = 0
var _scroll_render: int = -1


func _ready() -> void:
	var group := ButtonGroup.new()
	achievements_tab.button_group = group
	content_tab.button_group = group
	achievements_tab.pressed.connect(_select_tab.bind(Tab.ACHIEVEMENTS))
	content_tab.pressed.connect(_select_tab.bind(Tab.CONTENT))
	back_button.pressed.connect(close)
	_row_style = _make_row_style(Color(0.64, 0.47, 0.26, 0.6))
	_row_focus_style = _make_row_style(Color(1.0, 0.77, 0.38))
	_earned_row_style = _make_row_style(EARNED_COLOR)
	_earned_row_style.bg_color = Color(0.25, 0.18, 0.07, 0.98)
	_earned_row_style.border_width_left = 6
	prompt_bar = PromptBar.new()
	prompt_bar.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("prompt.navigate")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("prompt.select")], [GameInput.PROMPT_BACK, LocText.mark("prompt.back")]])
	back_button.add_sibling(prompt_bar)
	GameLocale.locale_changed.connect(_on_locale_changed)
	GameProgress.profile_changed.connect(_on_profile_changed)
	GameProgress.state_changed.connect(_on_state_changed)
	GameAudio.connect_ui_sounds(self)
	scroll.resized.connect(_on_scroll_resized)


func _exit_tree() -> void:
	var tree := get_tree()
	if tree != null and tree.process_frame.is_connected(_restore_scroll):
		tree.process_frame.disconnect(_restore_scroll)
	_scroll_render = -1
	scroll.follow_focus = true
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)
	if GameProgress.profile_changed.is_connected(_on_profile_changed):
		GameProgress.profile_changed.disconnect(_on_profile_changed)
	if GameProgress.state_changed.is_connected(_on_state_changed):
		GameProgress.state_changed.disconnect(_on_state_changed)


func present(start_tab: Tab = Tab.ACHIEVEMENTS) -> void:
	tab = start_tab
	show()
	_render(true)
	_current_tab_button().grab_focus()


func close() -> void:
	if not visible:
		return
	GameAudio.play_sfx(&"ui_back")
	hide()
	closed.emit()


func _input(event: InputEvent) -> void:
	# Back/Escape closes ONLY this layer (the owner keeps its own state, a
	# paused run stays paused).
	if visible and event.is_action_pressed(&"ui_cancel") and not event.is_echo():
		# Consumed raw events would otherwise never reach the input autoload.
		GameInput.observe_input(event)
		if get_viewport().is_input_handled():
			return
		get_viewport().set_input_as_handled()
		close()


func _select_tab(next: Tab) -> void:
	if not visible:
		return
	if next != tab:
		GameAudio.play_sfx(&"ui_select")
	tab = next
	_render(true)
	_current_tab_button().grab_focus()


func _current_tab_button() -> Button:
	return achievements_tab if tab == Tab.ACHIEVEMENTS else content_tab


# ------------------------------------------------------------------ render --

func _render(reset_scroll: bool) -> void:
	render_count += 1
	var kept_scroll := scroll.scroll_vertical
	var focused_row := _focused_row_index()
	var focused_id: StringName = rows[focused_row].get_meta(&"row_id", &"") if focused_row >= 0 else &""
	_render_status()
	achievements_tab.set_pressed_no_signal(tab == Tab.ACHIEVEMENTS)
	content_tab.set_pressed_no_signal(tab == Tab.CONTENT)
	for child in rows_box.get_children():
		rows_box.remove_child(child)
		child.queue_free()
	rows.clear()
	_empty_label = null
	if tab == Tab.ACHIEVEMENTS:
		var views: Array[Dictionary] = GameProgress.get_achievement_views()
		# Stable partition: earned cards first, catalog order within each group.
		var ordered: Array[Dictionary] = []
		for is_earned in [true, false]:
			for view in views:
				if bool(view.earned) == is_earned:
					ordered.append(view)
		var earned := 0
		for view in ordered:
			if bool(view.earned):
				earned += 1
			rows.append(_achievement_row(view))
		summary_label.text = LocText.tr_format("progress.achievements_earned_earned_total",
			{"earned": earned, "total": views.size()})
	else:
		var views: Array[Dictionary] = GameProgress.get_content_views()
		var available := 0
		for view in views:
			if bool(view.available):
				available += 1
			rows.append(_content_row(view))
		summary_label.text = LocText.tr_format("progress.available_content_available_total",
			{"available": available, "total": views.size()})
	for row in rows:
		rows_box.add_child(row)
	if rows.is_empty():
		_empty_label = _make_label(LocText.translate("progress.nothing_to_show_yet"), 16, DETAIL_COLOR)
		rows_box.add_child(_empty_label)
	_link_focus()
	# The rebuilt rows are not sorted yet; follow_focus would measure them at
	# the top of the list and jump there (see SCROLL).
	scroll.follow_focus = false
	if focused_row >= 0 and not rows.is_empty():
		var retained := get_row_ids().find(focused_id)
		rows[retained if retained >= 0 else mini(focused_row, rows.size() - 1)].grab_focus()
	if reset_scroll:
		_scroll_render = -1
		scroll.scroll_vertical = 0
		scroll.follow_focus = true
		return
	scroll.scroll_vertical = kept_scroll
	_kept_scroll = kept_scroll
	_scroll_render = render_count
	var tree := get_tree()
	if tree == null:
		scroll.follow_focus = true
	elif not tree.process_frame.is_connected(_restore_scroll):
		tree.process_frame.connect(_restore_scroll, CONNECT_ONE_SHOT)


func _restore_scroll() -> void:
	# One frame after a non-resetting render: every container has sorted the
	# new rows, so the kept offset and the focused row's rectangle are real.
	scroll.follow_focus = true
	if _scroll_render != render_count or not is_visible_in_tree():
		_scroll_render = -1
		return
	_scroll_render = -1
	scroll.scroll_vertical = _kept_scroll
	var focused := _focused_row_index()
	if focused >= 0:
		scroll.ensure_control_visible(rows[focused])


func _render_wallet() -> void:
	# PERMANENT ECONOMY: one read-only line under the summary with the global
	# Coin wallet and every character's Skill Points (whole numbers only).
	if wallet_label == null:
		wallet_label = _make_label("", 15, INFO_COLOR)
		wallet_label.name = "Wallet"
		wallet_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		wallet_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		summary_label.add_sibling(wallet_label)
	var view: Dictionary = GameProgress.get_economy_view()
	var parts := PackedStringArray([LocText.tr_format("skill.coins_coins", {"coins": int(view.get("coins", 0))})])
	for entry: Dictionary in view.get("characters", []):
		parts.append(LocText.tr_format("skill.character_skill_points_points",
			{"character": LocText.translate(String(entry.get("name", ""))), "points": int(entry.get("points", 0))}))
	wallet_label.text = " · ".join(parts)


func _render_status() -> void:
	_render_wallet()
	var status: Dictionary = GameProgress.get_status()
	var message := String(status.get("message", ""))
	status_label.text = LocText.translate(message)
	status_label.visible = not message.is_empty()
	status_label.add_theme_color_override("font_color",
		WARNING_COLOR if bool(status.get("warning", false)) else INFO_COLOR)


func _achievement_row(view: Dictionary) -> Control:
	var earned := bool(view.earned)
	var row := _make_row_shell(StringName(view.id))
	row.set_meta(&"earned", earned)
	if earned:
		row.add_theme_stylebox_override("panel", _earned_row_style)
	# Dedicated icon + text layout (see ROW LAYOUT). Content rows keep the
	# shared _make_row contract.
	var layout := HBoxContainer.new()
	layout.name = "Layout"
	layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout.add_theme_constant_override("separation", AchievementIconSlot.TEXT_GAP)
	row.add_child(layout)
	var icon_slot := AchievementIconSlot.new()
	icon_slot.set_side(_icon_side())
	icon_slot.set_icon(view.get("icon", null) as Texture2D, earned, bool(view.get("hidden", false)),
		bool(view.get("icon_exact", false)))
	layout.add_child(icon_slot)
	var box := _make_text_box()
	box.name = "Text"
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	layout.add_child(box)
	box.add_child(_make_label(LocText.translate(String(view.name)), 19, EARNED_COLOR if earned else OPEN_COLOR))
	var state := "✓ " + LocText.translate("progress.earned") if earned else LocText.tr_format("progress.progress_value_goal",
		{"value": int(view.value), "goal": int(view.goal)})
	box.add_child(_make_label(state, 15, EARNED_COLOR if earned else DETAIL_COLOR))
	var progress := ProgressBar.new()
	progress.name = "AchievementProgress"
	progress.custom_minimum_size.y = 8.0
	progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
	progress.show_percentage = false
	progress.max_value = maxf(1.0, float(view.goal))
	progress.value = progress.max_value if earned else clampf(float(view.value), 0.0, progress.max_value)
	var fill := StyleBoxFlat.new()
	fill.bg_color = EARNED_COLOR if earned else Color(0.45, 0.58, 0.65)
	fill.set_corner_radius_all(3)
	progress.add_theme_stylebox_override("fill", fill)
	box.add_child(progress)
	var missing: PackedStringArray = view.missing
	if not missing.is_empty():
		box.add_child(_make_label(LocText.tr_format("progress.requires_requirements",
			{"requirements": _join_names(missing)}), 15, LOCKED_COLOR))
	box.add_child(_make_label(LocText.translate(String(view.description)), 15, DETAIL_COLOR))
	_prime_wrap_widths(box, _text_column_width(icon_slot.outer_size()))
	return row


func _content_row(view: Dictionary) -> Control:
	var available := bool(view.available)
	var row := _make_row(StringName(view.id))
	var box := row.get_child(0) as VBoxContainer
	var name_params := {"name": LocText.msg(String(view.name))}
	var title := LocText.tr_format("progress.character_name", name_params)
	if int(view.kind) == UnlockDefinition.TargetKind.STARTING_MAP:
		title = LocText.tr_format("progress.starting_world_name", name_params)
	box.add_child(_make_label(title, 19, OPEN_COLOR if available else LOCKED_COLOR))
	var state := ""
	if available and bool(view.default):
		state = LocText.translate("progress.available_from_start")
	elif available and not bool(view.get("ready", true)):
		# Earned, but the world's content does not exist yet (content_ready false).
		state = LocText.translate("pursuer.unlocked_in_development")
	elif available:
		state = LocText.translate("progress.unlocked")
	else:
		state = LocText.tr_format("progress.locked_requires_requirements",
			{"requirements": _join_names(view.missing)})
	box.add_child(_make_label(state, 15, DETAIL_COLOR if available else LOCKED_COLOR))
	return row


static func _join_names(source_names: PackedStringArray) -> String:
	# Each name is translated on its own; a plain comma list keeps every
	# sentence whole in the catalog ("Requires: {requirements}").
	var names := PackedStringArray()
	for source in source_names:
		names.append(LocText.translate(source))
	return ", ".join(names)


func _make_row(row_id: StringName) -> PanelContainer:
	# The shared text-only card (Content tab): child 0 is the text VBox.
	var row := _make_row_shell(row_id)
	row.add_child(_make_text_box())
	return row


func _make_row_shell(row_id: StringName) -> PanelContainer:
	# A focusable, read-only card. Rows are never disabled or hidden, so
	# controller focus can never be trapped on one. The row is the ONLY
	# focus/mouse target: everything inside ignores focus and the mouse.
	var row := PanelContainer.new()
	row.name = String(row_id).replace(".", "_")
	row.focus_mode = Control.FOCUS_ALL
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.set_meta(&"row_id", row_id)
	row.add_theme_stylebox_override("panel", _row_style)
	row.focus_entered.connect(_on_row_focus.bind(row, true))
	row.focus_exited.connect(_on_row_focus.bind(row, false))
	return row


func _make_text_box() -> VBoxContainer:
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 2)
	return box


func _icon_side() -> float:
	# Responsive artwork side for the current list width (64 on every
	# supported window; see AchievementIconSlot GEOMETRY).
	return AchievementIconSlot.side_for_width(scroll.size.x - ROW_PADDING_X)


func _text_column_width(icon_outer: float) -> float:
	# The achievement text column width of the last laid-out list (0 before
	# the first layout).
	if rows_box.size.x <= 0.0:
		return 0.0
	return maxf(0.0, rows_box.size.x - ROW_PADDING_X - icon_outer - float(AchievementIconSlot.TEXT_GAP))


static func _prime_wrap_widths(box: VBoxContainer, width: float) -> void:
	# New rows are not sorted until the next layout pass; giving their
	# wrapping labels the known column width keeps their minimum height (and
	# so the list height and scroll range) right from the start.
	if width < 1.0:
		return
	for child in box.get_children():
		var label := child as Label
		if label != null:
			ChoiceCard.prime_wrap_width(label, width)


func _on_scroll_resized() -> void:
	var icon_side := _icon_side()
	for row in rows:
		var slot := _icon_slot_of(row)
		if slot != null:
			slot.set_side(icon_side)


static func _text_box_of(row: Control) -> VBoxContainer:
	if row == null:
		return null
	var text := row.get_node_or_null(^"Layout/Text") as VBoxContainer
	if text != null:
		return text
	if row.get_child_count() == 0:
		return null
	return row.get_child(0) as VBoxContainer


static func _icon_slot_of(row: Control) -> AchievementIconSlot:
	if row == null:
		return null
	return row.get_node_or_null(^"Layout/Icon") as AchievementIconSlot


func _make_label(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label


func _make_row_style(border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.13, 0.09, 0.07, 0.95)
	style.border_color = border
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.content_margin_left = 12.0
	style.content_margin_right = 12.0
	style.content_margin_top = 6.0
	style.content_margin_bottom = 6.0
	return style


func _on_row_focus(row: PanelContainer, focused: bool) -> void:
	if is_instance_valid(row):
		var base_style := _earned_row_style if bool(row.get_meta(&"earned", false)) else _row_style
		row.add_theme_stylebox_override("panel", _row_focus_style if focused else base_style)


# ------------------------------------------------------------------- focus --

func _link_focus() -> void:
	# One vertical column: current tab -> rows -> Back (wrapping). Both tab
	# buttons share the column links and are joined left/right.
	var current := _current_tab_button()
	var other := content_tab if tab == Tab.ACHIEVEMENTS else achievements_tab
	var column: Array = [current]
	column.append_array(rows)
	column.append(back_button)
	MenuFocus.link_vertical(column)
	MenuFocus.link_row([achievements_tab, content_tab])
	MenuFocus.link_pair(other, SIDE_TOP, current.get_node_or_null(current.focus_neighbor_top) as Control)
	MenuFocus.link_pair(other, SIDE_BOTTOM, current.get_node_or_null(current.focus_neighbor_bottom) as Control)


func _focused_row_index() -> int:
	var focused: Control = null
	if is_inside_tree():
		focused = get_viewport().gui_get_focus_owner()
	for index in range(rows.size()):
		if rows[index] == focused:
			return index
	return -1


func get_row_ids() -> Array[StringName]:
	# Displayed row ids in order (validation helper).
	var ids: Array[StringName] = []
	for row in rows:
		ids.append(StringName(row.get_meta(&"row_id", &"")))
	return ids


func get_row_text(index: int) -> String:
	# All rendered lines of one row (validation helper).
	if index < 0 or index >= rows.size():
		return ""
	var lines := PackedStringArray()
	var box := _text_box_of(rows[index])
	if box == null:
		return ""
	for child in box.get_children():
		var label := child as Label
		if label != null:
			lines.append(label.text)
	return "\n".join(lines)


func get_row_text_box(index: int) -> VBoxContainer:
	# The text column of one row (both tabs; validation helper).
	if index < 0 or index >= rows.size():
		return null
	return _text_box_of(rows[index])


func get_row_icon_slot(index: int) -> AchievementIconSlot:
	# The artwork frame of an achievement row; null for Content rows.
	if index < 0 or index >= rows.size():
		return null
	return _icon_slot_of(rows[index])


func refresh() -> void:
	# Re-read the views without resetting focus or scroll (as a language or
	# profile change does). Used by tools/tests after editing presentation
	# data in memory; never changes progression.
	if visible:
		_render(false)


# ----------------------------------------------------------------- refresh --

func _on_locale_changed(_locale: String) -> void:
	if visible:
		var tab_focused := achievements_tab.has_focus() or content_tab.has_focus()
		_render(false)
		if tab_focused:
			_current_tab_button().grab_focus()


func _on_profile_changed() -> void:
	if visible:
		_render(false)


func _on_state_changed(_state: int) -> void:
	if visible:
		_render_status()
