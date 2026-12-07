extends Control

# Presentation only: selection is validated by CharacterSelect/GameProgress.
# No profile writes, reward grants or stat modifiers belong to this dialog.
signal option_selected(id: StringName)
signal closed

const IconSlot := preload("res://scripts/ui/progression/achievement_icon_slot.gd")
const GOLD := Color(1.0, 0.83, 0.49)
const INK := Color(0.95, 0.88, 0.74)

var panel: PanelContainer
var heading: Label
var option_column: VBoxContainer
var option_buttons: Array[Button] = []
var option_ids: Array[StringName] = []
var option_labels: Array[Label] = []
var option_details: Array[Label] = []
var mastery_label: Label
var xp_label: Label
var xp_bar: ProgressBar
var rewards: ScrollContainer
var reward_row: HBoxContainer
var reward_cards: Array[Button] = []
var reward_labels: Array[Label] = []
var previous_button: Button
var next_button: Button
var done_button: Button
var close_button: Button
var bonus_toggle: CheckButton
var reward_hint: Label
var prompts: PromptBar
var _data: Array = []
var _character_name := ""
var _mastery: Dictionary = {}
var _selected: StringName = &""


func _ready() -> void:
	name = "LoadoutMasteryModal"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.72)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	panel = PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _style(true, Color(0.075, 0.045, 0.025)))
	add_child(panel)
	# Wrapped labels briefly report tall minima before containers know their
	# width. Re-fit after those minima settle, rather than retaining that
	# first oversized rectangle for the lifetime of the dialog.
	panel.minimum_size_changed.connect(_layout.call_deferred)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 10)
	panel.add_child(body)
	var header := HBoxContainer.new()
	body.add_child(header)
	heading = _label(26, GOLD)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(heading)
	close_button = _button("×")
	close_button.custom_minimum_size = Vector2(44, 44)
	close_button.pressed.connect(func() -> void: closed.emit())
	header.add_child(close_button)
	body.add_child(_label(19, INK, LocText.mark("Loadout & Mastery")))
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 24)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(columns)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 0.8
	columns.add_child(left)
	left.add_child(_label(20, GOLD, LocText.mark("ULTIMATE")))
	var options_scroll := ScrollContainer.new()
	options_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	options_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	options_scroll.follow_focus = true
	left.add_child(options_scroll)
	option_column = VBoxContainer.new()
	option_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	option_column.add_theme_constant_override("separation", 10)
	options_scroll.add_child(option_column)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 8)
	columns.add_child(right)
	right.add_child(_label(20, GOLD, LocText.mark("CHARACTER MASTERY")))
	mastery_label = _label(18, INK)
	right.add_child(mastery_label)
	xp_bar = ProgressBar.new()
	xp_bar.custom_minimum_size.y = 18
	xp_bar.show_percentage = false
	xp_bar.add_theme_stylebox_override("background", _style(false, Color(0.2, 0.13, 0.07)))
	xp_bar.add_theme_stylebox_override("fill", _style(false, GOLD))
	right.add_child(xp_bar)
	xp_label = _label(14, INK)
	right.add_child(xp_label)
	right.add_child(_label(20, GOLD, LocText.mark("MASTERY REWARDS")))
	rewards = ScrollContainer.new()
	rewards.name = "Rewards"
	rewards.custom_minimum_size.y = 176
	rewards.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rewards.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	rewards.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	rewards.follow_focus = true
	right.add_child(rewards)
	reward_row = HBoxContainer.new()
	reward_row.add_theme_constant_override("separation", 12)
	rewards.add_child(reward_row)
	for level in range(1, 16):
		var card := _button("")
		card.name = "Reward%d" % level
		card.custom_minimum_size = Vector2(280, 150)
		card.mouse_default_cursor_shape = Control.CURSOR_ARROW
		var content := _card_content(card)
		content.add_child(_icon())
		var text := _label(17, INK)
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		content.add_child(text)
		reward_row.add_child(card)
		card.focus_entered.connect(_reveal_reward.bind(card))
		reward_cards.append(card)
		reward_labels.append(text)
	var controls := HBoxContainer.new()
	right.add_child(controls)
	previous_button = _button("‹")
	previous_button.pressed.connect(_step_reward.bind(-1))
	controls.add_child(previous_button)
	reward_hint = _label(14, INK, "Rewards 1–15 · Scroll to explore")
	reward_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reward_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	controls.add_child(reward_hint)
	next_button = _button("›")
	next_button.pressed.connect(_step_reward.bind(1))
	controls.add_child(next_button)
	right.add_child(HSeparator.new())
	bonus_toggle = CheckButton.new()
	bonus_toggle.text = LocText.mark("Mastery stat bonuses")
	# No shipped stat rewards exist. A disabled OFF switch avoids promising a
	# functioning setting or writing an unused preference into the profile.
	bonus_toggle.disabled = true
	bonus_toggle.button_pressed = false
	bonus_toggle.focus_mode = Control.FOCUS_NONE
	right.add_child(bonus_toggle)
	right.add_child(_label(14, INK, LocText.mark("No stat bonuses yet. Ultimate unlocks remain active.")))
	var footer := HBoxContainer.new()
	body.add_child(footer)
	var note := _label(15, INK, "Changes apply to your next run.")
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(note)
	done_button = _button(LocText.mark("Done"))
	done_button.custom_minimum_size.x = 170
	done_button.pressed.connect(func() -> void: closed.emit())
	footer.add_child(done_button)
	prompts = PromptBar.new()
	prompts.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("Navigate")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("Select")], [GameInput.PROMPT_BACK, LocText.mark("Close")]])
	body.add_child(prompts)
	resized.connect(_layout)
	_layout()
	hide()


func configure(character_name: String, data: Array, mastery: Dictionary, selected: StringName) -> void:
	_character_name = character_name
	_data = data
	_mastery = mastery
	_selected = selected
	var ids: Array[StringName] = []
	for item: Dictionary in data:
		ids.append(StringName(item.id))
	if ids != option_ids:
		for button in option_buttons:
			option_column.remove_child(button)
			button.queue_free()
		option_buttons.clear()
		option_labels.clear()
		option_details.clear()
		option_ids = ids
		for id in ids:
			var button := _button("")
			button.toggle_mode = true
			button.name = "Ultimate_%s" % (String(id) if id != &"" else "none")
			button.custom_minimum_size = Vector2(0, 120)
			var content := _card_content(button)
			content.add_child(_icon())
			var text := VBoxContainer.new()
			text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			content.add_child(text)
			var title := _label(19, GOLD)
			var detail := _label(14, INK)
			text.add_child(title)
			text.add_child(detail)
			option_column.add_child(button)
			button.pressed.connect(func() -> void: option_selected.emit(id))
			var index := option_buttons.size()
			button.focus_entered.connect(_on_option_focus.bind(index, true))
			button.focus_exited.connect(_on_option_focus.bind(index, false))
			option_buttons.append(button)
			option_labels.append(title)
			option_details.append(detail)
	_render()
	_layout.call_deferred()
	for button in option_buttons:
		_fit_card.call_deferred(button)
	if visible:
		_link_focus()


func _render() -> void:
	heading.text = _character_name
	for index in range(_data.size()):
		var item: Dictionary = _data[index]
		var chosen := StringName(item.id) == _selected
		option_labels[index].text = String(item.title) + ("  ✓" if chosen else "")
		option_details[index].text = String(item.tooltip if option_buttons[index].has_focus() else item.detail)
		option_buttons[index].tooltip_text = String(item.tooltip)
		option_buttons[index].set_pressed_no_signal(chosen)
		option_buttons[index].add_theme_stylebox_override("normal", _style(chosen, Color(0.14, 0.09, 0.05)))
		var icon := option_buttons[index].get_node("Content/Icon") as PanelContainer
		icon.call("set_icon", null, chosen)
	mastery_label.text = LocText.tr_format("Mastery level {level} / {max}",
		{"level": int(_mastery.level), "max": int(_mastery.max_level)})
	xp_bar.min_value = float(_mastery.level_floor)
	xp_bar.max_value = maxf(xp_bar.min_value + 1, float(_mastery.next_threshold))
	xp_bar.value = xp_bar.max_value if bool(_mastery.at_max) else float(_mastery.xp)
	xp_label.text = LocText.tr_format("Mastery XP: {xp} (highest level)", {"xp": int(_mastery.xp)}) \
		if bool(_mastery.at_max) else LocText.tr_format("Mastery XP: {xp} / {next}",
			{"xp": int(_mastery.xp), "next": int(_mastery.next_threshold)})
	for index in range(15):
		var title := LocText.tr_format("Level {level}", {"level": index + 1})
		var reward := LocText.translate("Reward placeholder")
		var granted_early := false
		if index == 4 and _data.size() == 3:
			reward = String(_data[2].reward_name)
			# Mastery Pacing: a grant recorded under the former, faster curve
			# stays unlocked although the recomputed level may now be lower.
			granted_early = bool((_data[2] as Dictionary).get("unlocked", false))
		var status := LocText.translate("Level reached") if index + 1 <= int(_mastery.level) \
			else (LocText.translate("Unlocked") if granted_early else LocText.translate("Not reached"))
		reward_labels[index].text = "%s\n%s\n%s" % [title, reward, status]
		reward_cards[index].tooltip_text = reward_labels[index].text


func focus_selection() -> void:
	_link_focus()
	var index := maxi(0, option_ids.find(_selected))
	option_buttons[index].grab_focus()


func _link_focus() -> void:
	var all: Array = []
	all.append_array(option_buttons)
	all.append_array(reward_cards)
	all.append_array([previous_button, next_button, done_button, close_button])
	MenuFocus.link_vertical(all)
	MenuFocus.link_row(reward_cards)
	for index in range(option_buttons.size()):
		MenuFocus.link_pair(option_buttons[index], SIDE_RIGHT, reward_cards[0])
	for card in reward_cards:
		MenuFocus.link_pair(card, SIDE_TOP, close_button)
		MenuFocus.link_pair(card, SIDE_BOTTOM, done_button)
	MenuFocus.link_pair(reward_cards[0], SIDE_LEFT, option_buttons[0])
	MenuFocus.link_pair(previous_button, SIDE_RIGHT, next_button)
	MenuFocus.link_pair(next_button, SIDE_LEFT, previous_button)
	MenuFocus.link_pair(done_button, SIDE_TOP, reward_cards[0])
	MenuFocus.link_pair(close_button, SIDE_BOTTOM, option_buttons[0])


func _reveal_reward(card: Control) -> void:
	await get_tree().process_frame
	if is_inside_tree() and card.has_focus():
		rewards.ensure_control_visible(card)


func _on_option_focus(index: int, active: bool) -> void:
	if index >= option_details.size() or index >= _data.size():
		return
	# Locked descriptions must also be readable without a mouse tooltip.
	# Expand only the focused card and let the existing left scroll follow it.
	option_details[index].text = String(_data[index].tooltip if active else _data[index].detail)
	if active:
		var button := option_buttons[index]
		await get_tree().process_frame
		await get_tree().process_frame
		if is_inside_tree() and is_instance_valid(button) and button.has_focus():
			(option_column.get_parent() as ScrollContainer).ensure_control_visible(button)


func _step_reward(direction: int) -> void:
	var current := 0
	var x := float(rewards.scroll_horizontal)
	for index in range(reward_cards.size()):
		if reward_cards[index].position.x <= x + 24:
			current = index
	var target := clampi(current + direction, 0, 14)
	reward_cards[target].grab_focus()
	rewards.ensure_control_visible(reward_cards[target])


func _layout() -> void:
	if panel == null:
		return
	panel.size = Vector2(minf(1180, size.x - 40), minf(660, size.y - 32))
	panel.position = (size - panel.size) * 0.5


func _icon() -> PanelContainer:
	# Same implementation, empty-state policy and 64px artwork as Achievements.
	return IconSlot.new()


func _fit_card(button: Button) -> void:
	if is_instance_valid(button):
		var content := button.get_node("Content") as HBoxContainer
		button.custom_minimum_size.y = maxf(120, content.get_combined_minimum_size().y + 24)


func _card_content(button: Button) -> HBoxContainer:
	var content := HBoxContainer.new()
	content.name = "Content"
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	content.offset_left = 12
	content.offset_top = 12
	content.offset_right = -12
	content.offset_bottom = -12
	content.add_theme_constant_override("separation", 12)
	button.add_child(content)
	content.minimum_size_changed.connect(_fit_card.bind(button))
	return content


func _label(font_size: int, color: Color, source: String = "") -> Label:
	var label := Label.new()
	label.text = source
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label


func _button(source: String) -> Button:
	var button := Button.new()
	button.text = source
	button.custom_minimum_size.y = 40
	button.add_theme_stylebox_override("normal", _style(false, Color(0.14, 0.09, 0.05)))
	button.add_theme_stylebox_override("hover", _style(true, Color(0.21, 0.14, 0.07)))
	button.add_theme_stylebox_override("focus", _style(true, Color(0, 0, 0, 0)))
	button.add_theme_stylebox_override("pressed", _style(true, Color(0.25, 0.17, 0.09)))
	return button


func _style(highlight: bool, fill: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = GOLD if highlight else Color(0.5, 0.36, 0.2)
	style.set_border_width_all(2)
	style.set_corner_radius_all(7)
	style.content_margin_left = 14
	style.content_margin_right = 14
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	return style
