extends Control

# ---------------------------------------------------------------------------
# Skill Tree dialog (Character Select, the focusable "Skill Tree" button next
# to Loadout; package 2a, docs/SKILL_TREES.md). One tab per character (menu
# order), the shown character's spendable Skill Points, three small branches
# with the five implemented nodes and their connections, the FREE full
# respec with a preview + confirmation.
#
# Presentation and input only: every purchase / respec goes through
# GameProgress (purchase_skill_node, respec_skill_tree), which validates,
# gates (read-only profile, active run) and saves. The dialog shows the
# OUTCOME truthfully: a refusal (nothing changed), an accepted and saved
# change, or an accepted change whose save failed (kept for this session and
# retried by the game). Coins are never spent here.
#
# Navigation: Left/Right/Up/Down move between tabs, nodes and the footer;
# Confirm buys one rank of the focused node; Back closes the TOP layer only
# (the confirmation first, then the dialog; Character Select restores the
# opener's focus). Stable node ids are used everywhere, never positions.
# ---------------------------------------------------------------------------

signal closed
signal tree_changed(character_id: StringName)

const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const TreeCatalog := preload("res://scripts/progression/skill_trees/skill_tree_catalog.gd")
const Rules := preload("res://scripts/progression/skill_trees/skill_tree_rules.gd")
const UltimateCatalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
# GameProgress gate reasons (mirrors SKILL_TREE_READ_ONLY / _RUN_ACTIVE).
const BLOCK_READ_ONLY := &"read_only"
const BLOCK_RUN_ACTIVE := &"run_active"
const GOLD := Color(1.0, 0.83, 0.49)
const INK := Color(0.95, 0.88, 0.74)
const GOOD := Color(0.62, 0.92, 0.55)
const WARN := Color(1.0, 0.62, 0.42)
const MUTED := Color(0.66, 0.6, 0.52)
const NARROW_WINDOW := 1000

var panel: PanelContainer
var heading: Label
var tab_row: HBoxContainer
var tab_buttons: Array[Button] = []
var tab_ids: Array[StringName] = []
var points_label: Label
var status_label: Label
var message_label: Label
var detail_label: Label
var tree_scroll: ScrollContainer
var branch_box: BoxContainer
var branch_columns: Dictionary = {}
var node_buttons: Dictionary = {}
var node_order: Array[StringName] = []
var node_labels: Dictionary = {}
var respec_button: Button
var done_button: Button
var close_button: Button
var prompts: PromptBar
var confirm_layer: Control
var confirm_text: Label
var confirm_button: Button
var cancel_button: Button
var character_id: StringName = &""
var view: Dictionary = {}
# The last action's feedback: a source message / LocText descriptor and tone.
var message: Variant = ""
var message_tone := INK
# Diagnostics (tests): every action attempt and its outcome.
var purchases_accepted: int = 0
var purchases_refused: int = 0
var respecs_accepted: int = 0
var respecs_refused: int = 0
var last_result: Dictionary = {}
var _focused_node: StringName = &""


func _ready() -> void:
	name = "SkillTreeModal"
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
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	panel.add_child(body)
	var header := HBoxContainer.new()
	body.add_child(header)
	heading = _label(24, GOLD)
	heading.name = "Heading"
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(heading)
	close_button = _button("×")
	close_button.name = "CloseButton"
	close_button.custom_minimum_size = Vector2(44, 44)
	close_button.pressed.connect(_request_close)
	header.add_child(close_button)
	tab_row = HBoxContainer.new()
	tab_row.name = "Characters"
	tab_row.add_theme_constant_override("separation", 8)
	body.add_child(tab_row)
	var group := ButtonGroup.new()
	for index in CHARACTERS.get_menu_order():
		var definition := CHARACTERS.get_definition(index)
		var tab := _button(definition.display_name)
		tab.name = "Tab_%s" % String(definition.id)
		tab.toggle_mode = true
		tab.button_group = group
		tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tab.clip_text = false
		tab.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		tab.pressed.connect(_on_tab_pressed.bind(definition.id))
		tab_row.add_child(tab)
		tab_buttons.append(tab)
		tab_ids.append(definition.id)
	points_label = _label(20, INK)
	points_label.name = "Points"
	body.add_child(points_label)
	status_label = _label(15, WARN)
	status_label.name = "Status"
	body.add_child(status_label)
	tree_scroll = ScrollContainer.new()
	tree_scroll.name = "TreeScroll"
	tree_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tree_scroll.follow_focus = true
	body.add_child(tree_scroll)
	branch_box = BoxContainer.new()
	branch_box.name = "Branches"
	branch_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	branch_box.add_theme_constant_override("separation", 16)
	tree_scroll.add_child(branch_box)
	for branch: Dictionary in TreeCatalog.BRANCHES:
		var column := VBoxContainer.new()
		column.name = "Branch_%s" % String(branch["id"])
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		column.add_theme_constant_override("separation", 6)
		column.add_child(_label(18, GOLD, String(branch["name"])))
		branch_box.add_child(column)
		branch_columns[StringName(branch["id"])] = column
	detail_label = _label(15, INK)
	detail_label.name = "Detail"
	body.add_child(detail_label)
	message_label = _label(16, INK)
	message_label.name = "Message"
	body.add_child(message_label)
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	body.add_child(footer)
	respec_button = _button("")
	respec_button.name = "RespecButton"
	respec_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	respec_button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	respec_button.pressed.connect(open_respec_confirmation)
	footer.add_child(respec_button)
	done_button = _button(LocText.mark("Done"))
	done_button.name = "DoneButton"
	done_button.custom_minimum_size.x = 170
	done_button.pressed.connect(_request_close)
	footer.add_child(done_button)
	prompts = PromptBar.new()
	prompts.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("Navigate")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("Buy")], [GameInput.PROMPT_BACK, LocText.mark("Close")]])
	body.add_child(prompts)
	_build_confirmation()
	resized.connect(_layout)
	panel.minimum_size_changed.connect(_layout.call_deferred)
	if not GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.connect(_on_locale_changed)
	_layout()
	hide()


func _exit_tree() -> void:
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)


func _input(event: InputEvent) -> void:
	# A held Confirm never buys repeatedly: key-repeat confirms are swallowed.
	if visible and event.is_echo() and event.is_action(&"ui_accept"):
		get_viewport().set_input_as_handled()


# ------------------------------------------------------------------ public --

func open_for(shown_character: StringName) -> void:
	message = ""
	message_tone = INK
	show()
	_select_character(shown_character)
	_focus_default()


func is_confirming() -> bool:
	return confirm_layer != null and confirm_layer.visible


func handle_cancel() -> void:
	# Back closes the TOP layer only.
	if is_confirming():
		close_respec_confirmation()
		GameAudio.play_sfx(&"ui_back")
		return
	_request_close()


func show_character(shown_character: StringName) -> void:
	_select_character(shown_character)


func buy(node_id: StringName) -> Dictionary:
	# The same boundary as a press (tests and accessibility helpers).
	_on_node_pressed(node_id)
	return last_result


func confirm_respec() -> Dictionary:
	# The confirmation's accept (tests use it after open_respec_confirmation).
	if not is_confirming():
		return {}
	var result: Dictionary = GameProgress.respec_skill_tree(character_id)
	last_result = result
	close_respec_confirmation()
	if bool(result.get("ok", false)):
		respecs_accepted += 1
		message = LocText.msg("Skill tree reset: {refund} Skill Points returned.", {"refund": int(result.refund)})
		message_tone = GOOD
		if not bool(result.get("saved", false)):
			message = _unsaved(message)
			message_tone = WARN
		GameAudio.play_sfx(&"ui_select")
		tree_changed.emit(character_id)
	else:
		respecs_refused += 1
		message = _reason_message(StringName(result.get("reason", &"")), {})
		message_tone = WARN
		GameAudio.play_sfx(&"ui_back")
	_render()
	_focus_default()
	return result


func open_respec_confirmation() -> void:
	var preview: Dictionary = GameProgress.preview_skill_tree_respec(character_id)
	var blocked: StringName = GameProgress.skill_tree_block_reason()
	if blocked != &"" or not bool(preview.get("ok", false)):
		respecs_refused += 1
		message = _reason_message(blocked if blocked != &"" else StringName(preview.get("reason", &"")), {})
		message_tone = WARN
		GameAudio.play_sfx(&"ui_back")
		_render()
		return
	var lines := PackedStringArray()
	lines.append(LocText.tr_format("Reset the whole skill tree of {character} for free? You get back exactly {refund} Skill Points.",
		{"character": _character_name(character_id), "refund": int(preview.refund)}))
	var paid_names := PackedStringArray()
	for ultimate_id: Variant in preview.get("ultimates", []):
		paid_names.append(LocText.translate(UltimateCatalog.display_name(StringName(ultimate_id))))
	if not paid_names.is_empty():
		lines.append(LocText.tr_format("Bought Ultimates are removed: {names}. If one is equipped, your selection becomes No Ultimate.",
			{"names": ", ".join(paid_names)}))
	var kept_names := PackedStringArray()
	for ultimate_id: Variant in preview.get("kept", []):
		kept_names.append(LocText.translate(UltimateCatalog.display_name(StringName(ultimate_id))))
	if not kept_names.is_empty():
		lines.append(LocText.tr_format("Kept from earlier progress and not refunded: {names}.", {"names": ", ".join(kept_names)}))
	lines.append(LocText.translate("Coins are not affected."))
	confirm_text.text = "\n".join(lines)
	MenuFocus.set_branch_focus(panel, false)
	confirm_layer.show()
	MenuFocus.link_row([confirm_button, cancel_button])
	for button: Button in [confirm_button, cancel_button]:
		MenuFocus.link_pair(button, SIDE_TOP, button)
		MenuFocus.link_pair(button, SIDE_BOTTOM, button)
	# Cancel is the safe default focus.
	cancel_button.grab_focus()
	GameAudio.play_sfx(&"ui_select")


func close_respec_confirmation() -> void:
	if not is_confirming():
		return
	confirm_layer.hide()
	MenuFocus.set_branch_focus(panel, true)
	_link_focus()
	if MenuFocus.can_focus(respec_button):
		respec_button.grab_focus()
	else:
		_focus_default()


func node_button(node_id: StringName) -> Button:
	return node_buttons.get(node_id, null)


func node_text(node_id: StringName) -> String:
	# Every rendered line of one node (tests and accessibility helpers).
	var labels: Array = node_labels.get(node_id, [])
	var parts := PackedStringArray()
	for label: Variant in labels:
		parts.append((label as Label).text)
	return "\n".join(parts)


# ----------------------------------------------------------------- actions --

func _on_tab_pressed(shown_character: StringName) -> void:
	if shown_character == character_id:
		return
	GameAudio.play_sfx(&"ui_select")
	message = ""
	_select_character(shown_character)


func _on_node_pressed(node_id: StringName) -> void:
	if not visible or is_confirming():
		return
	var result: Dictionary = GameProgress.purchase_skill_node(character_id, node_id)
	last_result = result
	var entry := TreeCatalog.node(node_id)
	var node_name := LocText.translate(String(entry.get("name", "")))
	if bool(result.get("ok", false)):
		purchases_accepted += 1
		if StringName(result.get("ultimate", &"")) != &"":
			message = LocText.msg("Unlocked {name} for {cost} Skill Points. Equip it in the Loadout.",
				{"name": node_name, "cost": int(result.cost)})
		else:
			message = LocText.msg("Bought {name} rank {rank} for {cost} Skill Points.",
				{"name": node_name, "rank": int(result.rank), "cost": int(result.cost)})
		message_tone = GOOD
		if not bool(result.get("saved", false)):
			message = _unsaved(message)
			message_tone = WARN
		GameAudio.play_sfx(&"ui_select")
		tree_changed.emit(character_id)
	else:
		purchases_refused += 1
		message = _reason_message(StringName(result.get("reason", &"")), entry)
		message_tone = WARN
		GameAudio.play_sfx(&"ui_back")
	_focused_node = node_id
	_render()


func _request_close() -> void:
	if is_confirming():
		close_respec_confirmation()
	closed.emit()


func _select_character(shown_character: StringName) -> void:
	if not TreeCatalog.has_character(shown_character):
		shown_character = TreeCatalog.CHARACTER_IDS[0]
	character_id = shown_character
	_focused_node = &""
	for index in range(tab_buttons.size()):
		tab_buttons[index].set_pressed_no_signal(tab_ids[index] == character_id)
	_rebuild_nodes()
	_render()


func _on_locale_changed(_locale: String) -> void:
	if visible:
		_render()


# ------------------------------------------------------------------ layout --

func _rebuild_nodes() -> void:
	for id: StringName in node_buttons:
		var old: Button = node_buttons[id]
		old.get_parent().remove_child(old)
		old.queue_free()
	for column: VBoxContainer in branch_columns.values():
		for child in column.get_children():
			if child.has_meta(&"connector"):
				column.remove_child(child)
				child.queue_free()
	node_buttons.clear()
	node_labels.clear()
	node_order.clear()
	for entry in TreeCatalog.nodes_for(character_id):
		var id := StringName(entry["id"])
		var column: VBoxContainer = branch_columns.get(StringName(entry["branch"]), null)
		if column == null:
			continue
		if StringName(entry["requires"]) != &"":
			column.add_child(_connector(int(entry["requires_rank"])))
		var button := _button("")
		button.name = "Node_%s" % String(id).replace(".", "_")
		button.custom_minimum_size = Vector2(0, 96)
		var content := VBoxContainer.new()
		content.name = "Content"
		content.mouse_filter = Control.MOUSE_FILTER_IGNORE
		content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		content.offset_left = 12
		content.offset_top = 10
		content.offset_right = -12
		content.offset_bottom = -10
		content.add_theme_constant_override("separation", 2)
		button.add_child(content)
		var labels: Array[Label] = [_label(18, GOLD), _label(15, INK), _label(15, INK), _label(15, INK)]
		for label in labels:
			content.add_child(label)
		content.minimum_size_changed.connect(_fit_node.bind(button))
		button.pressed.connect(_on_node_pressed.bind(id))
		button.focus_entered.connect(_on_node_focus.bind(id))
		column.add_child(button)
		node_buttons[id] = button
		node_labels[id] = labels
		node_order.append(id)


func _connector(required_rank: int) -> Control:
	# The visible connection between a stat node and the Ultimate it opens.
	var box := VBoxContainer.new()
	box.set_meta(&"connector", true)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 0)
	var line := ColorRect.new()
	line.color = GOLD
	line.custom_minimum_size = Vector2(4, 14)
	line.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(line)
	var label := _label(14, MUTED)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.text = LocText.tr_format("Needs rank {rank}", {"rank": required_rank})
	label.set_meta(&"rank", required_rank)
	box.add_child(label)
	return box


func _layout() -> void:
	if panel == null:
		return
	panel.size = Vector2(minf(1180, size.x - 40), minf(680, size.y - 32))
	panel.position = (size - panel.size) * 0.5
	var narrow := get_window() != null and get_window().size.x < NARROW_WINDOW
	if branch_box != null and branch_box.vertical != narrow:
		branch_box.vertical = narrow
		_link_focus()
	if confirm_layer != null:
		var box := confirm_layer.get_node("Box") as PanelContainer
		box.custom_minimum_size.x = minf(760, size.x - 80)
		box.reset_size()
		box.position = (size - box.size) * 0.5


func _fit_node(button: Button) -> void:
	if is_instance_valid(button):
		var content := button.get_node("Content") as VBoxContainer
		button.custom_minimum_size.y = maxf(96, content.get_combined_minimum_size().y + 20)


# ------------------------------------------------------------------ render --

func _render() -> void:
	if character_id == &"":
		return
	view = GameProgress.get_skill_tree_view(character_id)
	var character_name := _character_name(character_id)
	heading.text = LocText.tr_format("Skill Tree: {character}", {"character": character_name})
	points_label.text = LocText.tr_format("{character} Skill Points: {points}",
		{"character": character_name, "points": int(view.get("points", 0))}) + "   " \
		+ LocText.tr_format("Spent in this tree: {spent} of {total}", {"spent": int(view.get("spent", 0)),
			"total": int(view.get("tree_cost", 0))})
	status_label.text = _status_text()
	status_label.visible = not status_label.text.is_empty()
	message_label.text = LocText.render(message) if not (message is String and String(message).is_empty()) else ""
	message_label.add_theme_color_override("font_color", message_tone)
	message_label.visible = not message_label.text.is_empty()
	for node_view: Dictionary in view.get("nodes", []):
		_render_node(node_view)
	for column: VBoxContainer in branch_columns.values():
		for child in column.get_children():
			if child.has_meta(&"connector"):
				var connector_label := child.get_child(1) as Label
				connector_label.text = LocText.tr_format("Needs rank {rank}", {"rank": int(connector_label.get_meta(&"rank", 1))})
	var preview: Dictionary = view.get("respec", {})
	var blocked := StringName(view.get("block_reason", &""))
	respec_button.text = LocText.tr_format("Free Respec: get back {refund} Skill Points", {"refund": int(preview.get("refund", 0))}) \
		if bool(preview.get("ok", false)) else LocText.translate("Free Respec: nothing to reset")
	respec_button.disabled = blocked != &"" or not bool(preview.get("ok", false))
	MenuFocus.sync_disabled([respec_button])
	_render_detail()
	_link_focus()


func _render_node(node_view: Dictionary) -> void:
	var id := StringName(node_view["id"])
	var labels: Array = node_labels.get(id, [])
	var button: Button = node_buttons.get(id, null)
	if labels.size() < 4 or button == null:
		return
	var state := StringName(node_view["state"])
	var title := LocText.translate(String(node_view["name"]))
	var lines := _node_lines(node_view)
	if StringName(node_view["kind"]) == TreeCatalog.KIND_ULTIMATE:
		title = LocText.tr_format("Ultimate: {name}", {"name": title})
	(labels[0] as Label).text = title
	for index in range(3):
		(labels[index + 1] as Label).text = lines[index] if index < lines.size() else ""
		(labels[index + 1] as Label).visible = index < lines.size() and not lines[index].is_empty()
	var highlight := state in [Rules.STATE_OWNED, Rules.STATE_RETAINED, Rules.STATE_MAXED]
	var fill := Color(0.12, 0.16, 0.08) if highlight else Color(0.14, 0.09, 0.05)
	if state == Rules.STATE_LOCKED:
		fill = Color(0.1, 0.08, 0.07)
	button.add_theme_stylebox_override("normal", _style(highlight, fill))
	(labels[3] as Label).add_theme_color_override("font_color",
		GOOD if highlight else (WARN if state in [Rules.STATE_LOCKED, Rules.STATE_UNAFFORDABLE] else INK))
	button.tooltip_text = LocText.translate(String(node_view["description"]))


func _node_lines(node_view: Dictionary) -> PackedStringArray:
	# [rank / ownership, current effect, next step] in the current language.
	var lines := PackedStringArray()
	var state := StringName(node_view["state"])
	var cost := int(node_view["next_cost"])
	var points := int(node_view.get("points", 0))
	if StringName(node_view["kind"]) == TreeCatalog.KIND_ULTIMATE:
		if state == Rules.STATE_RETAINED:
			lines.append(LocText.translate("Owned: kept from earlier progress"))
			lines.append(LocText.translate("It is yours for free and stays after a respec."))
		elif state == Rules.STATE_OWNED:
			lines.append(LocText.translate("Owned"))
			lines.append(LocText.translate("Equip it in the Loadout."))
		elif state == Rules.STATE_LOCKED:
			lines.append(LocText.tr_format("Cost: {cost} Skill Points", {"cost": cost}))
			lines.append(LocText.tr_format("Locked: requires {node} rank {rank}.",
				{"node": LocText.translate(String(node_view["requires_name"])), "rank": int(node_view["requires_rank"])}))
		elif state == Rules.STATE_UNAFFORDABLE:
			lines.append(LocText.tr_format("Cost: {cost} Skill Points", {"cost": cost}))
			lines.append(LocText.tr_format("Not enough Skill Points: you have {points}.", {"points": points}))
		else:
			lines.append(LocText.tr_format("Cost: {cost} Skill Points", {"cost": cost}))
			lines.append(LocText.translate("Available: confirm to unlock."))
		return lines
	var effect := String(node_view["effect"])
	var owned := int(node_view["rank"])
	lines.append(LocText.tr_format("Rank {rank}/{max}", {"rank": owned, "max": int(node_view["max_rank"])}))
	if owned > 0:
		lines.append(LocText.tr_format("Now: {effect}", {"effect": LocText.tr_format(effect, {"percent": int(node_view["total_percent"])})}))
	else:
		lines.append(LocText.translate("Now: no bonus"))
	if state == Rules.STATE_MAXED:
		lines.append(LocText.translate("Highest rank reached"))
	else:
		var next := LocText.tr_format(effect, {"percent": int(node_view["next_percent"])})
		if state == Rules.STATE_UNAFFORDABLE:
			lines.append(LocText.tr_format("Next: {effect} for {cost} Skill Points (you have {points})",
				{"effect": next, "cost": cost, "points": points}))
		else:
			lines.append(LocText.tr_format("Next: {effect} for {cost} Skill Points", {"effect": next, "cost": cost}))
	return lines


func _render_detail() -> void:
	var id := _focused_node
	if id == &"" or not node_buttons.has(id):
		detail_label.text = LocText.translate("Skill Points belong to this character and are only spent in its tree. Bonuses apply from your next run.")
		return
	var entry := TreeCatalog.node(id)
	detail_label.text = LocText.translate(String(entry.get("description", "")))


func _status_text() -> String:
	var blocked := StringName(view.get("block_reason", &""))
	if blocked == BLOCK_READ_ONLY:
		return LocText.translate("This progress file is read-only. Nothing can be bought or reset.")
	if blocked == BLOCK_RUN_ACTIVE:
		return LocText.translate("Skill trees can only be changed between runs.")
	if bool(view.get("save_failed", false)):
		return LocText.translate("Progress could not be saved yet. Your changes are kept for this session and the game will try again.")
	return ""


func _reason_message(reason: StringName, entry: Dictionary) -> Variant:
	if reason == BLOCK_READ_ONLY:
		return LocText.msg("This progress file is read-only. Nothing can be bought or reset.")
	if reason == BLOCK_RUN_ACTIVE:
		return LocText.msg("Skill trees can only be changed between runs.")
	if reason == Rules.REASON_INSUFFICIENT:
		var cost := 0
		if not entry.is_empty():
			cost = maxi(0, TreeCatalog.cost_of_rank(entry, Rules.effective_rank(GameProgress.get_profile(), entry) + 1))
		return LocText.msg("Not enough Skill Points: {cost} needed, {points} available. Nothing was changed.",
			{"cost": cost, "points": int(GameProgress.get_wallet_view(character_id).points)})
	if reason == Rules.REASON_PREREQUISITE:
		var required := TreeCatalog.node(StringName(entry.get("requires", &"")))
		return LocText.msg("Locked: requires {node} rank {rank}. Nothing was changed.",
			{"node": LocText.msg(String(required.get("name", ""))), "rank": int(entry.get("requires_rank", 1))})
	if reason == Rules.REASON_MAXED:
		return LocText.msg("Highest rank reached. Nothing was changed.")
	if reason == Rules.REASON_OWNED:
		return LocText.msg("You already own this Ultimate. Nothing was changed.")
	if reason == Rules.REASON_RETAINED:
		return LocText.msg("You already own this Ultimate from earlier progress. Nothing was changed.")
	if reason == Rules.REASON_NOTHING_TO_RESET:
		return LocText.msg("Nothing to reset in this tree.")
	if reason == Rules.REASON_REFUND_OVERFLOW:
		return LocText.msg("The refund does not fit your Skill Point balance. Nothing was changed.")
	return LocText.msg("This choice is not available. Nothing was changed.")


func _unsaved(accepted: Variant) -> Variant:
	return LocText.msg("{message} It could not be saved yet; it is kept for this session and the game will try again.",
		{"message": accepted})


func _character_name(shown_character: StringName) -> String:
	for index in range(CHARACTERS.count()):
		var definition := CHARACTERS.get_definition(index)
		if definition.id == shown_character:
			return LocText.translate(definition.display_name)
	return String(shown_character)


# ------------------------------------------------------------------- focus --

func _on_node_focus(node_id: StringName) -> void:
	_focused_node = node_id
	_render_detail()
	var button: Button = node_buttons.get(node_id, null)
	await get_tree().process_frame
	if is_inside_tree() and is_instance_valid(button) and button.has_focus():
		tree_scroll.ensure_control_visible(button)


func _focus_default() -> void:
	var target: Control = null
	if _focused_node != &"" and node_buttons.has(_focused_node):
		target = node_buttons[_focused_node]
	if target == null:
		for id in node_order:
			var node_view := _view_of(id)
			if StringName(node_view.get("state", &"")) == Rules.STATE_AVAILABLE:
				target = node_buttons[id]
				break
	if target == null and not node_order.is_empty():
		target = node_buttons[node_order[0]]
	if target != null and MenuFocus.can_focus(target):
		target.grab_focus()
	else:
		done_button.grab_focus()


func _view_of(node_id: StringName) -> Dictionary:
	for node_view: Dictionary in view.get("nodes", []):
		if StringName(node_view["id"]) == node_id:
			return node_view
	return {}


func _link_focus() -> void:
	if node_order.is_empty() or done_button == null:
		return
	MenuFocus.link_row(tab_buttons)
	var selected_tab: Button = tab_buttons[maxi(0, tab_ids.find(character_id))]
	var footer: Array = [respec_button, done_button]
	MenuFocus.link_row(footer)
	var footer_entry: Control = MenuFocus.first_focusable(footer)
	# Columns of node buttons in branch order (top to bottom).
	var columns: Array = []
	for branch: Dictionary in TreeCatalog.BRANCHES:
		var column_nodes: Array[Button] = []
		var column: VBoxContainer = branch_columns.get(StringName(branch["id"]), null)
		if column == null:
			continue
		for child in column.get_children():
			if child is Button:
				column_nodes.append(child)
		if not column_nodes.is_empty():
			columns.append(column_nodes)
	var first_node: Button = columns[0][0]
	for tab in tab_buttons:
		MenuFocus.link_pair(tab, SIDE_BOTTOM, first_node)
		MenuFocus.link_pair(tab, SIDE_TOP, tab)
	if branch_box.vertical:
		# Narrow: one reading-order list.
		var flat: Array = []
		for column_nodes: Array in columns:
			flat.append_array(column_nodes)
		for index in range(flat.size()):
			var button: Button = flat[index]
			var above: Control = selected_tab
			if index > 0:
				above = flat[index - 1]
			var below: Control = footer_entry
			if index < flat.size() - 1:
				below = flat[index + 1]
			MenuFocus.link_pair(button, SIDE_TOP, above)
			if below == null:
				below = button
			MenuFocus.link_pair(button, SIDE_BOTTOM, below)
			MenuFocus.link_pair(button, SIDE_LEFT, button)
			MenuFocus.link_pair(button, SIDE_RIGHT, button)
		for button: Variant in footer:
			MenuFocus.link_pair(button as Control, SIDE_TOP, flat[flat.size() - 1])
	else:
		for column_index in range(columns.size()):
			var column_nodes: Array = columns[column_index]
			for row in range(column_nodes.size()):
				var button: Button = column_nodes[row]
				var above: Control = selected_tab
				if row > 0:
					above = column_nodes[row - 1]
				var below: Control = footer_entry
				if row < column_nodes.size() - 1:
					below = column_nodes[row + 1]
				MenuFocus.link_pair(button, SIDE_TOP, above)
				if below == null:
					below = button
				MenuFocus.link_pair(button, SIDE_BOTTOM, below)
				var left: Button = button
				var right: Button = button
				if column_index > 0:
					var other: Array = columns[column_index - 1]
					left = other[mini(row, other.size() - 1)]
				if column_index < columns.size() - 1:
					var other: Array = columns[column_index + 1]
					right = other[mini(row, other.size() - 1)]
				MenuFocus.link_pair(button, SIDE_LEFT, left)
				MenuFocus.link_pair(button, SIDE_RIGHT, right)
		for button: Variant in footer:
			MenuFocus.link_pair(button as Control, SIDE_TOP, first_node)
	for button: Variant in footer:
		MenuFocus.link_pair(button as Control, SIDE_BOTTOM, button as Control)
	MenuFocus.link_pair(close_button, SIDE_BOTTOM, selected_tab)
	MenuFocus.link_pair(tab_buttons[tab_buttons.size() - 1], SIDE_RIGHT, close_button)
	MenuFocus.link_pair(close_button, SIDE_LEFT, tab_buttons[tab_buttons.size() - 1])
	MenuFocus.link_pair(close_button, SIDE_TOP, close_button)
	MenuFocus.link_pair(close_button, SIDE_RIGHT, close_button)


# ----------------------------------------------------------------- helpers --

func _build_confirmation() -> void:
	confirm_layer = Control.new()
	confirm_layer.name = "RespecConfirmation"
	confirm_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	confirm_layer.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(confirm_layer)
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.6)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	confirm_layer.add_child(shade)
	var box := PanelContainer.new()
	box.name = "Box"
	box.add_theme_stylebox_override("panel", _style(true, Color(0.1, 0.06, 0.03)))
	confirm_layer.add_child(box)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	box.add_child(column)
	column.add_child(_label(22, GOLD, LocText.mark("Free Respec")))
	confirm_text = _label(17, INK)
	confirm_text.name = "ConfirmText"
	column.add_child(confirm_text)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	column.add_child(row)
	confirm_button = _button(LocText.mark("Reset tree"))
	confirm_button.name = "ConfirmRespec"
	confirm_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	confirm_button.pressed.connect(confirm_respec)
	row.add_child(confirm_button)
	cancel_button = _button(LocText.mark("Cancel"))
	cancel_button.name = "CancelRespec"
	cancel_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel_button.pressed.connect(handle_cancel)
	row.add_child(cancel_button)
	box.minimum_size_changed.connect(_layout.call_deferred)
	confirm_layer.hide()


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
	button.add_theme_stylebox_override("disabled", _style(false, Color(0.09, 0.07, 0.05)))
	return button


func _style(highlight: bool, fill: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = GOLD if highlight else Color(0.5, 0.36, 0.2)
	style.set_border_width_all(2)
	style.set_corner_radius_all(7)
	style.content_margin_left = 14
	style.content_margin_right = 14
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	return style
