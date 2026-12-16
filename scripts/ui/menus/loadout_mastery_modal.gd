extends Control

# ---------------------------------------------------------------------------
# Loadout dialog (Character Select, M / controller west face button). The
# file keeps its legacy name; the retired character mastery (levels,
# XP bar, 15-level reward carousel, stat-bonus switch) does not exist any more:
# its progress was converted once (docs/ARCHITECTURE.md "Meta economy").
#
# Presentation only: selection is validated by CharacterSelect/GameProgress.
# No profile writes, purchases, reward grants or stat modifiers belong to
# this dialog. The right column shows the real GLOBAL Coin wallet and the
# shown character's spendable Skill Points as plain whole numbers (no fake
# progress bar, no level). Nothing is bought here: Skill Points are spent in
# the separate Skill Tree dialog (docs/ARCHITECTURE.md "Skill trees").
#
# PASSIVES (docs/ARCHITECTURE.md "Passives"): the right column also holds the
# shown character's PassiveLoadoutPanel (equip / unequip owned passives in
# the unlocked slots; every change goes through GameProgress.equip_passive).
# configure_passives() binds it to the shown character; Right from an
# Ultimate option reaches the first slot, the last slot leads down to Done.
# An unlocked slot opens the passive selection dialog on top of this one;
# while it is open, Back cancels only that dialog (is_passive_selecting /
# cancel_passive_selection, routed by Character Select).
# ---------------------------------------------------------------------------

signal option_selected(id: StringName)
signal closed
signal passives_changed(character_id: StringName)

const IconSlot := preload("res://scripts/ui/progression/achievement_icon_slot.gd")
const PassivePanel := preload("res://scripts/ui/menus/passive_loadout_panel.gd")
const GOLD := Color(1.0, 0.83, 0.49)
const INK := Color(0.95, 0.88, 0.74)

var panel: PanelContainer
var heading: Label
var option_column: VBoxContainer
var option_buttons: Array[Button] = []
var option_ids: Array[StringName] = []
var option_labels: Array[Label] = []
var option_details: Array[Label] = []
var coins_label: Label
var points_label: Label
var wallet_label: Label
var done_button: Button
var close_button: Button
var prompts: PromptBar
var passive_panel: VBoxContainer
var _data: Array = []
var _character_name := ""
var _wallet: Dictionary = {}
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
	body.add_child(_label(19, INK, LocText.mark("Loadout")))
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 24)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(columns)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 1.2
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
	# Passives: the right column also holds the passive slots, so it scrolls
	# (following focus) instead of growing out of the panel.
	var right_scroll := ScrollContainer.new()
	right_scroll.name = "WalletScroll"
	right_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right_scroll.follow_focus = true
	columns.add_child(right_scroll)
	var right := VBoxContainer.new()
	right.name = "Wallet"
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 8)
	right_scroll.add_child(right)
	right.add_child(_label(20, GOLD, LocText.mark("PROGRESS")))
	coins_label = _label(20, INK)
	coins_label.name = "Coins"
	right.add_child(coins_label)
	points_label = _label(20, INK)
	points_label.name = "SkillPoints"
	right.add_child(points_label)
	right.add_child(HSeparator.new())
	wallet_label = _label(14, INK)
	wallet_label.name = "WalletInfo"
	right.add_child(wallet_label)
	right.add_child(HSeparator.new())
	passive_panel = PassivePanel.new()
	right.add_child(passive_panel)
	passive_panel.loadout_changed.connect(func(character_id: StringName) -> void: passives_changed.emit(character_id))
	var footer := HBoxContainer.new()
	body.add_child(footer)
	var note := _label(15, INK, LocText.mark("Changes apply to your next run."))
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


func configure(character_name: String, data: Array, wallet: Dictionary, selected: StringName) -> void:
	# wallet: GameProgress.get_wallet_view() ({"coins", "points"}).
	_character_name = character_name
	_data = data
	_wallet = wallet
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
	coins_label.text = LocText.tr_format("Coins: {coins}", {"coins": int(_wallet.get("coins", 0))})
	points_label.text = LocText.tr_format("{character} Skill Points: {points}",
		{"character": _character_name, "points": int(_wallet.get("points", 0))})
	# Skill trees: Skill Points are spent in the Skill Tree
	# dialog (Character Select); Coins stay saved for a later shop.
	wallet_label.text = LocText.tr_format("Coins are shared by all characters and kept for the shop of a later update. Skill Points belong to {character} and are spent in the Skill Tree.",
		{"character": _character_name})


func configure_passives(character_id: StringName) -> void:
	# Binds the passive slots to the shown character (see PASSIVES).
	if passive_panel != null:
		passive_panel.call("configure", character_id, true)
		if visible:
			_link_focus()


func is_passive_selecting() -> bool:
	return passive_panel != null and bool(passive_panel.call("is_selecting"))


func cancel_passive_selection() -> void:
	if passive_panel != null:
		passive_panel.call("cancel_selection")


func focus_selection() -> void:
	_link_focus()
	var index := maxi(0, option_ids.find(_selected))
	option_buttons[index].grab_focus()


func _link_focus() -> void:
	var all: Array = []
	all.append_array(option_buttons)
	all.append_array([done_button, close_button])
	MenuFocus.link_vertical(all)
	var slots: Array = passive_panel.get("slot_buttons") if passive_panel != null else []
	var first_slot: Control = MenuFocus.first_focusable(slots)
	var right_target: Control = first_slot if first_slot != null else done_button
	for button in option_buttons:
		MenuFocus.link_pair(button, SIDE_RIGHT, right_target)
	MenuFocus.link_pair(done_button, SIDE_LEFT, option_buttons[0])
	MenuFocus.link_pair(close_button, SIDE_BOTTOM, option_buttons[0])
	if first_slot != null:
		var usable: Array = []
		for slot: Variant in slots:
			if MenuFocus.can_focus(slot as Control):
				usable.append(slot)
		for index in range(usable.size()):
			var slot := usable[index] as Control
			MenuFocus.link_pair(slot, SIDE_TOP, usable[index - 1] if index > 0 else close_button)
			MenuFocus.link_pair(slot, SIDE_BOTTOM, usable[index + 1] if index < usable.size() - 1 else done_button)
			MenuFocus.link_pair(slot, SIDE_LEFT, option_buttons[maxi(0, option_ids.find(_selected))])
			MenuFocus.link_pair(slot, SIDE_RIGHT, slot)
		MenuFocus.link_pair(done_button, SIDE_TOP, usable[usable.size() - 1])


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
