extends Control

# ---------------------------------------------------------------------------
# Skill Tree dialog (Character Select, the focusable "Skill Tree" button next
# to Loadout; docs/ARCHITECTURE.md "Skill trees"; shared page:
# docs/ARCHITECTURE.md "Shared progression"; tree look, purchase dialog and passive loadout
# page: docs/ARCHITECTURE.md "Skill trees" and "Passives").
#
# LOOK (SkillTreeStyle): dark charcoal / brown panel, sand text, bronze pixel
#   borders and ONE restrained accent of the shown character (Reaper teal).
#   Top: heading, the shown character's persistent Skill Point wallet, the
#   character tabs and the page row. Middle: the node GRAPH (connected pixel
#   icon nodes with rank pips and a readable state word) and, on the right,
#   the DETAIL panel of the focused node (effect, prerequisite, price, payer)
#   with the passive loadout summary. Bottom: the respec button, Done, the
#   prompt bar. Below a physical window width of 1000 px (640x480) the detail
#   panel moves below the graph, every text grows (SkillTreeStyle COMPACT) and
#   the whole middle scrolls; nothing is clipped.
#
# PAGES (every tab):
#   character  the shown character's tree: SkillTreeCatalog.all_nodes_for()
#              placed by branch (columns) and tier (rows). Connectors are
#              drawn ONLY for real prerequisites ("requires"); the Reaper's
#              Last Harvest and Warden Blades (and likewise the
#              Gunslinger's Gravity Core and Sentinel Revolvers) are siblings
#              under Walking Speed (neither requires the other). Free full
#              respec.
#   shared     the GLOBAL shared nodes, paid with the points of the shown
#              character (the PAYER, named on the page and in the dialog);
#              its own separate Shared Respec.
#   loadout    the PassiveLoadoutPanel of the shown character (slots, owned
#              passives, where to buy them). An unlocked slot opens the
#              passive selection dialog (PassiveSelectModal); only its
#              explicit Equip / Unequip changes the slot. Nothing is ever
#              auto-equipped.
#
# PURCHASES: a node press (Confirm, click, controller south) NEVER buys. It
#   opens the ONE SkillPurchaseModal (every character node, every shared node,
#   every rank) with the LIVE quote (GameProgress.get_purchase_quote). Only its
#   armed "Unlock for X SP" button buys, through purchase_skill_node /
#   purchase_shared_node WITH the quoted target rank and cost; the payer and
#   node are re-checked against what this dialog opened. A stale quote is
#   refused by GameProgress ("stale") and the dialog shows the new quote;
#   refusals (not enough points, locked, owned, read-only, between runs) are
#   shown INSIDE the purchase dialog, never as a stray message here. Results:
#   accepted and saved, accepted but not saved yet (kept for this session,
#   never charged again: the next quote is the next rank), or refused.
#
# Presentation and input only: every purchase / respec / equip goes through
# GameProgress, which validates, gates (read-only profile, active run) and
# saves. Coins are never spent here.
#
# NAVIGATION: arrows / D-pad move spatially between tabs, pages, graph nodes
# (Left/Right inside a row, Up/Down to the nearest node of the next row), the
# detail panel's loadout button and the footer; Confirm opens the focused
# node's purchase dialog; Back closes the TOP layer only (passive selection
# dialog, purchase dialog, then a respec confirmation, then the dialog) and
# restores focus. Stable node
# ids everywhere, never positions.
# ---------------------------------------------------------------------------

signal closed
signal tree_changed(character_id: StringName)

const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const TreeCatalog := preload("res://scripts/progression/skill_trees/skill_tree_catalog.gd")
const Rules := preload("res://scripts/progression/skill_trees/skill_tree_rules.gd")
const SharedCatalog := preload("res://scripts/progression/shared/shared_progression_catalog.gd")
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")
const UltimateCatalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const WardenRules := preload("res://scripts/passives/warden_blades_rules.gd")
const SentinelRules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const ScrapRules := preload("res://scripts/passives/scrap_guardians_rules.gd")
const IconArt := preload("res://scripts/ui/menus/skill_icon_art.gd")
const Style := preload("res://scripts/ui/menus/skill_tree_style.gd")
const PurchaseModal := preload("res://scripts/ui/menus/skill_purchase_modal.gd")
const PassivePanel := preload("res://scripts/ui/menus/passive_loadout_panel.gd")
const StatText := preload("res://scripts/ui/menus/character_stat_text.gd")
const EffectText := preload("res://scripts/ui/menus/passive_effect_text.gd")
# GameProgress gate reasons (mirrors SKILL_TREE_READ_ONLY / _RUN_ACTIVE).
const BLOCK_READ_ONLY := &"read_only"
const BLOCK_RUN_ACTIVE := &"run_active"
const PAGE_CHARACTER := &"character"
const PAGE_SHARED := &"shared"
const PAGE_LOADOUT := &"loadout"
const SCOPE_CHARACTER := &"character"
const SCOPE_SHARED := &"shared"
# The kind word of a shared node that SELLS a passive (Thunder Totem).
const KIND_SHARED_PASSIVE := &"shared_passive"
const GOLD := Style.GOLD
const INK := Style.SAND
const GOOD := Style.GOOD
const WARN := Style.WARN
const MUTED := Style.MUTED
const NARROW_WINDOW := Style.COMPACT_WINDOW
const NODE_WIDTH := 152.0
const NODE_MIN_HEIGHT := 132.0
const COLUMN_GAP := 26.0
# The narrowest a node column may shrink to when a tree has more columns than
# fit at 96 px (see _relayout_graph).
const MIN_FIT_WIDTH := 72.0
const ROW_GAP := 56.0
const DETAIL_WIDTH := 380.0
const LINK_WIDTH := 4.0

var panel: PanelContainer
var heading: Label
var tab_row: HBoxContainer
var tab_buttons: Array[Button] = []
var tab_ids: Array[StringName] = []
var page_row: HBoxContainer
var page_buttons: Array[Button] = []
var page_ids: Array[StringName] = [PAGE_CHARACTER, PAGE_SHARED, PAGE_LOADOUT]
var points_label: Label
var status_label: Label
var message_label: Label
var tree_scroll: ScrollContainer
var main_box: BoxContainer
var graph: Control
var links: Control
var loadout_box: VBoxContainer
var passive_panel: VBoxContainer
var detail_box: PanelContainer
var detail_icon: TextureRect
var detail_name: Label
var detail_kind: Label
var detail_state: Label
var detail_rank: Label
var detail_effect: Label
var detail_requires: Label
var detail_cost: Label
var detail_label: Label
var detail_hint: Label
var loadout_title: Label
var loadout_summary: Label
var loadout_button: Button
# Character stat preview (see _build_detail / _render_stats).
var stats_separator: HSeparator
var stats_title: Label
var stats_label: Label
var stats_note: Label
var node_buttons: Dictionary = {}
var node_order: Array[StringName] = []
var node_labels: Dictionary = {}
var respec_button: Button
var done_button: Button
var close_button: Button
var prompts: PromptBar
var confirm_layer: Control
var confirm_title: Label
var confirm_text: Label
var confirm_button: Button
var cancel_button: Button
var purchase_modal: Control
var character_id: StringName = &""
var page: StringName = PAGE_CHARACTER
var view: Dictionary = {}
var compact := false
# The last action's feedback (accepted purchases, respecs): a source message
# / LocText descriptor and tone. Purchase REFUSALS are shown in the purchase
# dialog, never here.
var message: Variant = ""
var message_tone := INK
# Diagnostics (tests): every action attempt and its outcome.
var purchases_opened: int = 0
var purchases_accepted: int = 0
var purchases_refused: int = 0
var purchases_unsaved: int = 0
var stale_refusals: int = 0
var respecs_accepted: int = 0
var respecs_refused: int = 0
var shared_purchases_accepted: int = 0
var shared_purchases_refused: int = 0
var shared_respecs_accepted: int = 0
var shared_respecs_refused: int = 0
var last_result: Dictionary = {}
var _focused_node: StringName = &""
# Which respec the open confirmation belongs to (PAGE_*).
var _confirm_page: StringName = PAGE_CHARACTER
# The purchase dialog's subject: node id, scope and payer at opening.
var _purchase_node: StringName = &""
var _purchase_scope: StringName = &""
var _purchase_payer: StringName = &""
# Graph layout: node id -> Vector2(column, row); edges [from, to]; branch
# header labels [label, first column, width in columns].
var _cells: Dictionary = {}
var _edges: Array = []
var _branch_labels: Array = []
var _columns := 1.0
var _rows := 1
var _relayout_pending := false


func _ready() -> void:
	name = "SkillTreeModal"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.78)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	panel = PanelContainer.new()
	panel.name = "Panel"
	panel.add_theme_stylebox_override("panel", Style.box(Style.BRONZE, Style.CHARCOAL, 3, 14))
	add_child(panel)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	panel.add_child(body)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	body.add_child(header)
	heading = _label(24, GOLD)
	heading.name = "Heading"
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(heading)
	points_label = _label(18, INK)
	points_label.name = "Points"
	points_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	points_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(points_label)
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
		tab.pressed.connect(_on_tab_pressed.bind(definition.id))
		tab_row.add_child(tab)
		tab_buttons.append(tab)
		tab_ids.append(definition.id)
	page_row = HBoxContainer.new()
	page_row.name = "Pages"
	page_row.add_theme_constant_override("separation", 8)
	body.add_child(page_row)
	var page_group := ButtonGroup.new()
	for page_id in page_ids:
		var entry_button := _button("")
		entry_button.name = "Page_%s" % String(page_id)
		entry_button.toggle_mode = true
		entry_button.button_group = page_group
		entry_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		# Rendered (translated) by _render with the character's name.
		entry_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		entry_button.pressed.connect(_on_page_pressed.bind(page_id))
		page_row.add_child(entry_button)
		page_buttons.append(entry_button)
	status_label = _label(15, WARN)
	status_label.name = "Status"
	body.add_child(status_label)
	message_label = _label(16, INK)
	message_label.name = "Message"
	body.add_child(message_label)
	tree_scroll = ScrollContainer.new()
	tree_scroll.name = "TreeScroll"
	tree_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tree_scroll.follow_focus = true
	body.add_child(tree_scroll)
	main_box = BoxContainer.new()
	main_box.name = "Main"
	main_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main_box.add_theme_constant_override("separation", 18)
	tree_scroll.add_child(main_box)
	graph = Control.new()
	graph.name = "Graph"
	graph.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	graph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	graph.resized.connect(_queue_relayout)
	main_box.add_child(graph)
	links = Control.new()
	links.name = "Links"
	links.mouse_filter = Control.MOUSE_FILTER_IGNORE
	links.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	links.draw.connect(_draw_links)
	graph.add_child(links)
	_build_loadout_page()
	_build_detail()
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	body.add_child(footer)
	respec_button = _button("")
	respec_button.name = "RespecButton"
	respec_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	respec_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	respec_button.pressed.connect(open_respec_confirmation)
	footer.add_child(respec_button)
	done_button = _button(LocText.mark("Done"))
	done_button.name = "DoneButton"
	done_button.custom_minimum_size.x = 170
	done_button.pressed.connect(_request_close)
	footer.add_child(done_button)
	prompts = PromptBar.new()
	prompts.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("Navigate")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("Select")], [GameInput.PROMPT_BACK, LocText.mark("Close")]])
	body.add_child(prompts)
	_build_confirmation()
	purchase_modal = PurchaseModal.new()
	add_child(purchase_modal)
	purchase_modal.purchase_requested.connect(_on_purchase_requested)
	purchase_modal.cancelled.connect(_on_purchase_cancelled)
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
	# A held Confirm never repeats an action: key-repeat confirms are swallowed
	# (the purchase dialog additionally needs a fresh press after it armed).
	if visible and event.is_echo() and event.is_action(&"ui_accept"):
		get_viewport().set_input_as_handled()


# ------------------------------------------------------------------ public --

func open_for(shown_character: StringName) -> void:
	message = ""
	message_tone = INK
	page = PAGE_CHARACTER
	show()
	_layout()
	_select_character(shown_character)
	_focus_default()


func is_confirming() -> bool:
	return confirm_layer != null and confirm_layer.visible


func is_purchase_open() -> bool:
	return purchase_modal != null and purchase_modal.visible


func is_passive_select_open() -> bool:
	return passive_panel != null and bool(passive_panel.call("is_selecting"))


func handle_cancel() -> void:
	# Back closes the TOP layer only (the passive selection dialog of the
	# Passive Loadout page counts as a layer: it cancels and restores the slot).
	if is_passive_select_open():
		passive_panel.call("cancel_selection")
		return
	if is_purchase_open():
		close_purchase()
		GameAudio.play_sfx(&"ui_back")
		return
	if is_confirming():
		close_respec_confirmation()
		GameAudio.play_sfx(&"ui_back")
		return
	_request_close()


func show_character(shown_character: StringName) -> void:
	_select_character(shown_character)


func show_page(target: StringName) -> void:
	# The same boundary as pressing a page button (tests, accessibility).
	if not page_ids.has(target) or is_confirming() or is_purchase_open() or is_passive_select_open():
		return
	if target == page:
		return
	page = target
	message = ""
	_focused_node = &""
	_rebuild_graph()
	_render()
	_focus_default()


func is_shared_page() -> bool:
	return page == PAGE_SHARED


func is_loadout_page() -> bool:
	return page == PAGE_LOADOUT


func page_button(target: StringName) -> Button:
	var index := page_ids.find(target)
	return page_buttons[index] if index >= 0 and index < page_buttons.size() else null


func open_purchase(node_id: StringName) -> Dictionary:
	# Step ONE of every purchase: the same boundary as pressing the node. Opens
	# the purchase dialog with the live quote and returns it ({} = nothing
	# opened). Nothing is bought here.
	if not visible or is_confirming() or is_purchase_open() or not node_buttons.has(node_id):
		return {}
	var scope := SCOPE_SHARED if page == PAGE_SHARED else SCOPE_CHARACTER
	var quote: Dictionary = GameProgress.get_purchase_quote(scope, character_id, node_id)
	if StringName(quote.get("kind", &"")) == &"":
		return {}
	_purchase_node = node_id
	_purchase_scope = scope
	_purchase_payer = character_id
	_focused_node = node_id
	purchases_opened += 1
	# A fresh purchase starts clean: the previous receipt is cleared so no
	# message outside the dialog can be mistaken for this quote's result. A
	# pending save stays visible in status_label (view.save_failed).
	message = ""
	message_tone = INK
	_render_common()
	MenuFocus.set_branch_focus(panel, false)
	purchase_modal.call("set_compact", compact)
	purchase_modal.call("open_with", quote, _character_name(character_id), page == PAGE_SHARED, Style.accent(character_id))
	GameAudio.play_sfx(&"ui_select")
	return quote


func confirm_purchase() -> Dictionary:
	# Step TWO (tests / accessibility): exactly the armed purchase button.
	if not is_purchase_open():
		return {}
	last_result = {}
	purchase_modal.call("confirm_now")
	return last_result


func close_purchase() -> void:
	if not is_purchase_open():
		return
	purchase_modal.call("close")
	MenuFocus.set_branch_focus(panel, true)
	MenuFocus.sync_disabled([respec_button])
	_link_focus()
	var button: Button = node_buttons.get(_purchase_node, null)
	_purchase_node = &""
	if button != null and MenuFocus.can_focus(button):
		button.grab_focus()
	else:
		_focus_default()


func confirm_respec() -> Dictionary:
	# The confirmation's accept (tests use it after open_respec_confirmation).
	if not is_confirming():
		return {}
	if _confirm_page == PAGE_SHARED:
		return _confirm_shared_respec()
	var result: Dictionary = GameProgress.respec_skill_tree(character_id)
	last_result = result
	close_respec_confirmation()
	if bool(result.get("ok", false)):
		respecs_accepted += 1
		message = LocText.msg("Skill tree reset: {refund} Skill Points returned.", {"refund": int(result.refund)})
		message = _with_cleared_loadouts(message, result)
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
	# The respec of the CURRENT page: the character's own tree or the shared
	# skills. They are separate actions with separate confirmations.
	if is_purchase_open() or page == PAGE_LOADOUT:
		return
	if page == PAGE_SHARED:
		_open_shared_respec_confirmation()
		return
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
	var passive_names := PackedStringArray()
	for passive_id: Variant in preview.get("passives", []):
		passive_names.append(LocText.translate(PassiveCatalog.display_name(StringName(passive_id))))
	if not passive_names.is_empty():
		lines.append(LocText.tr_format("Bought passives are removed: {names}. Every character's passive loadout loses them before the next run.",
			{"names": ", ".join(passive_names)}))
	var kept_names := PackedStringArray()
	for ultimate_id: Variant in preview.get("kept", []):
		kept_names.append(LocText.translate(UltimateCatalog.display_name(StringName(ultimate_id))))
	if not kept_names.is_empty():
		lines.append(LocText.tr_format("Kept from earlier progress and not refunded: {names}.", {"names": ", ".join(kept_names)}))
	lines.append(LocText.translate("Shared skills are not affected."))
	lines.append(LocText.translate("Coins are not affected."))
	_show_confirmation(PAGE_CHARACTER, LocText.translate("Free Respec"), lines, LocText.translate("Reset tree"))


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
		if (label as Label).visible:
			parts.append((label as Label).text)
	return "\n".join(parts)


func detail_text() -> String:
	# Every visible line of the detail panel (tests and accessibility).
	var parts := PackedStringArray()
	for label: Label in [detail_name, detail_kind, detail_state, detail_rank, detail_effect, detail_requires,
			detail_cost, detail_label, detail_hint]:
		if label.visible and not label.text.is_empty():
			parts.append(label.text)
	return "\n".join(parts)


# ----------------------------------------------------------- shared actions --

func _open_shared_respec_confirmation() -> void:
	var preview: Dictionary = GameProgress.preview_shared_respec()
	var blocked: StringName = GameProgress.skill_tree_block_reason()
	if blocked != &"" or not bool(preview.get("ok", false)):
		shared_respecs_refused += 1
		message = _shared_reason_message(blocked if blocked != &"" else StringName(preview.get("reason", &"")), {})
		message_tone = WARN
		GameAudio.play_sfx(&"ui_back")
		_render()
		return
	var lines := PackedStringArray()
	lines.append(LocText.tr_format("Reset all shared skills for free? Every paid rank goes back to the character who paid it ({total} Skill Points in total):",
		{"total": int(preview.get("total", 0))}))
	var refunds: Dictionary = preview.get("refunds", {})
	for id in tab_ids:
		var amount := int(refunds.get(String(id), 0))
		if amount > 0:
			lines.append(LocText.tr_format("{character}: +{points} Skill Points",
				{"character": _character_name(id), "points": amount}))
	var kept := PackedStringArray()
	for raw: Variant in preview.get("kept", []):
		var entry: Dictionary = raw
		var node_entry := SharedCatalog.node(StringName(entry.get("id", &"")))
		kept.append(LocText.tr_format("{name} rank {rank}", {"name": LocText.translate(String(node_entry.get("name", ""))),
			"rank": int(entry.get("rank", 0))}))
	if not kept.is_empty():
		lines.append(LocText.tr_format("Kept from earlier progress and not refunded: {names}.", {"names": ", ".join(kept)}))
	if (preview.get("nodes", []) as Array).has(SharedCatalog.NODE_PASSIVE_SLOTS):
		lines.append(LocText.translate("Passive slots that are removed are emptied for every character before the next run."))
	for raw_id: Variant in preview.get("nodes", []):
		var sold := SharedCatalog.passive_of(StringName(raw_id))
		if sold != &"":
			lines.append(LocText.tr_format("{passive} is no longer owned and is unequipped for every character.",
				{"passive": LocText.translate(PassiveCatalog.display_name(sold))}))
	lines.append(LocText.translate("Character skill trees, Ultimates and Coins are not affected."))
	_show_confirmation(PAGE_SHARED, LocText.translate("Shared Respec"), lines, LocText.translate("Reset shared skills"))


func _confirm_shared_respec() -> Dictionary:
	var result: Dictionary = GameProgress.respec_shared()
	last_result = result
	close_respec_confirmation()
	if bool(result.get("ok", false)):
		shared_respecs_accepted += 1
		message = LocText.msg("Shared skills reset: {refund} Skill Points returned to the characters who paid them.",
			{"refund": int(result.get("total", 0))})
		message = _with_cleared_loadouts(message, result)
		message_tone = GOOD
		if not bool(result.get("saved", false)):
			message = _unsaved(message)
			message_tone = WARN
		GameAudio.play_sfx(&"ui_select")
		tree_changed.emit(character_id)
	else:
		shared_respecs_refused += 1
		message = _shared_reason_message(StringName(result.get("reason", &"")), {})
		message_tone = WARN
		GameAudio.play_sfx(&"ui_back")
	_render()
	_focus_default()
	return result


# --------------------------------------------------------------- purchases --

func _on_node_pressed(node_id: StringName) -> void:
	if not visible or is_confirming() or is_purchase_open():
		return
	open_purchase(node_id)


func _on_purchase_requested(shown: Dictionary) -> void:
	# The armed purchase button of the dialog. The quote it shows names the
	# transaction; the live checks happen here (subject) and in GameProgress
	# (rank, cost, gate, funds).
	if not is_purchase_open():
		return
	var node_id := StringName(shown.get("node", &""))
	var scope := StringName(shown.get("scope", &""))
	var payer := StringName(shown.get("payer", &""))
	var result: Dictionary
	if node_id != _purchase_node or scope != _purchase_scope or payer != _purchase_payer or payer != character_id:
		# A dialog that no longer belongs to the shown subject never buys.
		result = {"ok": false, "reason": &"stale", "node": node_id, "saved": false}
	elif scope == SCOPE_SHARED:
		result = GameProgress.purchase_shared_node(payer, node_id, int(shown.get("target_rank", -1)),
			int(shown.get("cost", -1)))
	else:
		result = GameProgress.purchase_skill_node(payer, node_id, int(shown.get("target_rank", -1)),
			int(shown.get("cost", -1)))
	last_result = result
	if bool(result.get("ok", false)):
		_on_purchase_accepted(scope, node_id, result)
		return
	if scope == SCOPE_SHARED:
		shared_purchases_refused += 1
	else:
		purchases_refused += 1
	var reason := StringName(result.get("reason", &""))
	var note := ""
	if reason == &"stale":
		stale_refusals += 1
		note = LocText.translate("The offer changed. Check the new price and confirm again.")
	# Refusals stay INSIDE the purchase dialog, with the fresh live quote.
	var fresh: Dictionary = GameProgress.get_purchase_quote(_purchase_scope, _purchase_payer, _purchase_node)
	purchase_modal.call("render", fresh, _character_name(_purchase_payer), _purchase_scope == SCOPE_SHARED, note)
	GameAudio.play_sfx(&"ui_back")
	_render()


func _on_purchase_accepted(scope: StringName, node_id: StringName, result: Dictionary) -> void:
	var saved := bool(result.get("saved", false))
	if scope == SCOPE_SHARED:
		shared_purchases_accepted += 1
		var entry := SharedCatalog.node(node_id)
		message = LocText.msg("Bought {name} rank {rank} for {cost} Skill Points of {character}. It works for every character from your next run.",
			{"name": LocText.msg(String(entry.get("name", ""))), "rank": int(result.get("rank", 0)),
				"cost": int(result.get("cost", 0)), "character": LocText.msg(_source_character_name(character_id))})
	else:
		purchases_accepted += 1
		var entry := TreeCatalog.node(node_id)
		var params := {"name": LocText.msg(String(entry.get("name", ""))), "rank": int(result.get("rank", 0)),
			"cost": int(result.get("cost", 0))}
		if StringName(result.get("ultimate", &"")) != &"":
			message = LocText.msg("Unlocked {name} for {cost} Skill Points. Equip it in the Loadout.", params)
		elif StringName(result.get("passive", &"")) != &"":
			message = LocText.msg("Unlocked {name} for {cost} Skill Points. Every character can equip it on the Passive Loadout page; nothing was equipped automatically.",
				params)
		else:
			message = LocText.msg("Bought {name} rank {rank} for {cost} Skill Points.", params)
	message_tone = GOOD
	if not saved:
		purchases_unsaved += 1
		message = _unsaved(message)
		message_tone = WARN
	GameAudio.play_sfx(&"ui_select")
	tree_changed.emit(character_id)
	close_purchase()
	_focused_node = node_id
	_render()


func _on_purchase_cancelled() -> void:
	close_purchase()
	GameAudio.play_sfx(&"ui_back")


# ----------------------------------------------------------------- actions --

func _on_tab_pressed(shown_character: StringName) -> void:
	if shown_character == character_id or is_purchase_open():
		_sync_tabs()
		return
	GameAudio.play_sfx(&"ui_select")
	message = ""
	_select_character(shown_character)
	var index := tab_ids.find(shown_character)
	if index >= 0 and MenuFocus.can_focus(tab_buttons[index]):
		tab_buttons[index].grab_focus()


func _on_page_pressed(target: StringName) -> void:
	if target == page:
		_sync_page_buttons()
		return
	GameAudio.play_sfx(&"ui_select")
	show_page(target)
	var button := page_button(target)
	if button != null and MenuFocus.can_focus(button):
		button.grab_focus()


func _request_close() -> void:
	if is_purchase_open():
		close_purchase()
	if is_confirming():
		close_respec_confirmation()
	closed.emit()


func _select_character(shown_character: StringName) -> void:
	if not TreeCatalog.has_character(shown_character):
		shown_character = TreeCatalog.CHARACTER_IDS[0]
	character_id = shown_character
	_focused_node = &""
	_sync_tabs()
	_apply_accent()
	_rebuild_graph()
	_render()


func _on_locale_changed(_locale: String) -> void:
	if visible:
		_render()
		if is_purchase_open():
			var fresh: Dictionary = GameProgress.get_purchase_quote(_purchase_scope, _purchase_payer, _purchase_node)
			purchase_modal.call("render", fresh, _character_name(_purchase_payer), _purchase_scope == SCOPE_SHARED, "")


func _on_loadout_changed(_shown: StringName) -> void:
	_render_loadout_summary()
	tree_changed.emit(character_id)


# ------------------------------------------------------------------ layout --

func _layout() -> void:
	if panel == null:
		return
	var wanted := Style.is_compact(self)
	if wanted != compact:
		compact = wanted
		_apply_compact()
	var margin := 12.0 if compact else 20.0
	panel.size = Vector2(minf(1240.0, size.x - margin * 2.0), (size.y - margin * 2.0) if compact \
		else minf(704.0, size.y - margin * 2.0))
	panel.position = ((size - panel.size) * 0.5).floor()
	if confirm_layer != null:
		var box := confirm_layer.get_node("Box") as PanelContainer
		box.custom_minimum_size.x = (size.x - 48.0) if compact else minf(760.0, size.x - 80.0)
		box.reset_size()
		box.position = ((size - box.size) * 0.5).floor()
	_queue_relayout()


func _apply_compact() -> void:
	var factor := Style.COMPACT_SCALE if compact else 1.0
	Style.apply_font_scale(panel, factor)
	if confirm_layer != null:
		Style.apply_font_scale(confirm_layer, factor)
	if purchase_modal != null and purchase_modal.is_node_ready():
		purchase_modal.call("set_compact", compact)
	main_box.vertical = compact
	detail_box.custom_minimum_size.x = 0.0 if compact else DETAIL_WIDTH
	detail_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL if compact else Control.SIZE_FILL
	detail_icon.custom_minimum_size = Vector2.ONE * (72.0 if compact else 48.0)
	for button: Button in _buttons_of([tab_buttons, page_buttons, [respec_button, done_button, loadout_button]]):
		button.custom_minimum_size.y = 60.0 if compact else 40.0
	close_button.custom_minimum_size = Vector2.ONE * (64.0 if compact else 44.0)
	for id: StringName in node_buttons:
		_style_node_icon(id)
	_queue_relayout()
	_link_focus()
	if is_visible_in_tree():
		# Node titles differ in compact mode (compact_node_name): repaint.
		_render.call_deferred()


func _branches() -> Array:
	return SharedCatalog.BRANCHES if page == PAGE_SHARED else TreeCatalog.BRANCHES


func _rebuild_graph() -> void:
	# Node buttons and branch headers of the CURRENT page, placed by branch
	# (columns) and tier / order (rows). Only real prerequisites get an edge.
	for child in graph.get_children():
		if child != links:
			graph.remove_child(child)
			child.queue_free()
	node_buttons.clear()
	node_labels.clear()
	node_order.clear()
	_cells.clear()
	_edges.clear()
	_branch_labels.clear()
	if page == PAGE_LOADOUT or character_id == &"":
		graph.custom_minimum_size = Vector2.ZERO
		links.queue_redraw()
		return
	var entries: Array[Dictionary] = SharedCatalog.nodes() if page == PAGE_SHARED else TreeCatalog.all_nodes_for(character_id)
	var rows_by_branch := {}
	for entry in entries:
		var branch := StringName(entry["branch"])
		var rows: Dictionary = rows_by_branch.get(branch, {})
		var row := int(entry.get("tier", 0))
		if page == PAGE_SHARED:
			var count := 0
			for ids: Variant in rows.values():
				count += (ids as Array).size()
			row = count
		var ids: Array = rows.get(row, [])
		ids.append(StringName(entry["id"]))
		rows[row] = ids
		rows_by_branch[branch] = rows
	var offset := 0.0
	_rows = 1
	for branch: Dictionary in _branches():
		var branch_id := StringName(branch["id"])
		var rows: Dictionary = rows_by_branch.get(branch_id, {})
		if rows.is_empty():
			continue
		var width := 1
		for ids: Variant in rows.values():
			width = maxi(width, (ids as Array).size())
		for row: Variant in rows:
			var ids: Array = rows[row]
			for index in range(ids.size()):
				_cells[ids[index]] = Vector2(offset + float(index) + float(width - ids.size()) * 0.5, float(int(row)))
			_rows = maxi(_rows, int(row) + 1)
		var title := _label(16, MUTED, String(branch["name"]))
		title.name = "Branch_%s" % String(branch_id)
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		title.set_meta(&"branch_title", String(branch["name"]))
		Style.apply_font_scale(title, Style.COMPACT_SCALE if compact else 1.0)
		graph.add_child(title)
		_branch_labels.append([title, offset, width])
		offset += float(width)
	_columns = maxf(1.0, offset)
	for entry in entries:
		var id := StringName(entry["id"])
		if not _cells.has(id):
			continue
		_make_node(entry)
		if page == PAGE_CHARACTER and StringName(entry.get("requires", &"")) != &"":
			_edges.append([StringName(entry["requires"]), id])
	_queue_relayout()


func _make_node(entry: Dictionary) -> void:
	var id := StringName(entry["id"])
	var button := Button.new()
	button.name = "Node_%s" % String(id).replace(".", "_")
	button.focus_mode = Control.FOCUS_ALL
	Style.style_button(button, Style.accent(character_id))
	button.size = Vector2(NODE_WIDTH, NODE_MIN_HEIGHT)
	var content := VBoxContainer.new()
	content.name = "Content"
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	content.offset_left = 8
	content.offset_top = 8
	content.offset_right = -8
	content.offset_bottom = -8
	content.add_theme_constant_override("separation", 3)
	button.add_child(content)
	var icon_holder := CenterContainer.new()
	icon_holder.name = "IconHolder"
	icon_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(icon_holder)
	var icon := IconArt.icon_rect(_icon_for(entry), 40)
	icon.name = "Icon"
	icon_holder.add_child(icon)
	var title := _label(15, GOLD)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.add_child(title)
	var pips := HBoxContainer.new()
	pips.name = "Pips"
	pips.alignment = BoxContainer.ALIGNMENT_CENTER
	pips.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pips.add_theme_constant_override("separation", 3)
	for index in range(maxi(1, int(entry.get("max_rank", 1)))):
		var pip := ColorRect.new()
		pip.custom_minimum_size = Vector2(12, 6)
		pip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pips.add_child(pip)
	content.add_child(pips)
	var rank := _label(14, INK)
	rank.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.add_child(rank)
	var state := _label(14, INK)
	state.name = "State"
	state.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.add_child(state)
	Style.apply_font_scale(content, Style.COMPACT_SCALE if compact else 1.0)
	content.minimum_size_changed.connect(_queue_relayout)
	button.pressed.connect(_on_node_pressed.bind(id))
	button.focus_entered.connect(_on_node_focus.bind(id))
	button.mouse_entered.connect(_on_node_hover.bind(id))
	graph.add_child(button)
	node_buttons[id] = button
	node_labels[id] = [title, rank, state]
	node_order.append(id)
	_style_node_icon(id)


func _style_node_icon(id: StringName) -> void:
	var button: Button = node_buttons.get(id, null)
	if button == null:
		return
	var icon := button.get_node_or_null("Content/IconHolder/Icon") as TextureRect
	if icon != null:
		icon.custom_minimum_size = Vector2.ONE * (60.0 if compact else 40.0)
	for pip in button.get_node("Content/Pips").get_children():
		(pip as Control).custom_minimum_size = Vector2(18, 9) if compact else Vector2(12, 6)


func _icon_for(entry: Dictionary) -> StringName:
	if page == PAGE_SHARED:
		return IconArt.for_shared_node(StringName(entry["id"]))
	return IconArt.for_tree_node(StringName(entry.get("kind", &"")), StringName(entry.get("stat", &"")),
		StringName(entry.get("passive", &"")))


func _queue_relayout() -> void:
	if _relayout_pending or not is_inside_tree():
		return
	_relayout_pending = true
	_relayout_graph.call_deferred()


func _relayout_graph() -> void:
	# Fixed-width columns centred in the graph area; every row as tall as its
	# tallest node (wrapped names never clip). Branch titles sit above.
	_relayout_pending = false
	if graph == null:
		return
	if node_order.is_empty():
		graph.custom_minimum_size = Vector2.ZERO
		links.queue_redraw()
		return
	var factor := Style.COMPACT_SCALE if compact else 1.0
	var gap := COLUMN_GAP * factor
	var available := maxf(graph.size.x, 240.0)
	# Columns are at least 96 px wide; a tree with more columns than fit (the
	# Reaper's two passive nodes add a sixth) shrinks them to the available
	# width instead of clipping (never below MIN_FIT_WIDTH).
	var fit := (available - gap * (_columns - 1.0)) / _columns
	var width := clampf(fit, clampf(fit, MIN_FIT_WIDTH, 96.0), NODE_WIDTH * factor)
	var total_width := width * _columns + gap * (_columns - 1.0)
	var left := floorf(maxf(0.0, (available - total_width) * 0.5))
	var header := 0.0
	for item: Array in _branch_labels:
		var title := item[0] as Label
		var span := float(item[2])
		title.size = Vector2(width * span + gap * (span - 1.0), 0)
		header = maxf(header, title.get_combined_minimum_size().y)
	header += 10.0 * factor
	var heights: Array[float] = []
	for row in range(_rows):
		heights.append(NODE_MIN_HEIGHT * factor)
	for id: StringName in node_order:
		var button: Button = node_buttons[id]
		if button.size.x != width:
			button.size = Vector2(width, button.size.y)
		var content := button.get_node("Content") as Control
		var row := int((_cells[id] as Vector2).y)
		heights[row] = maxf(heights[row], ceilf(content.get_combined_minimum_size().y + 16.0))
	var tops: Array[float] = []
	var y := header
	for row in range(_rows):
		tops.append(y)
		y += heights[row] + ROW_GAP * factor
	for item: Array in _branch_labels:
		var title := item[0] as Label
		title.position = Vector2(left + float(item[1]) * (width + gap), 0.0).floor()
	for id: StringName in node_order:
		var cell: Vector2 = _cells[id]
		var button: Button = node_buttons[id]
		button.position = Vector2(left + cell.x * (width + gap), tops[int(cell.y)]).floor()
		button.size = Vector2(width, heights[int(cell.y)])
	graph.custom_minimum_size = Vector2(0.0, ceilf(y - ROW_GAP * factor + 4.0))
	links.queue_redraw()


func _draw_links() -> void:
	# Pixel elbows from the prerequisite's bottom to the dependent node's top:
	# accent when the requirement is met, dim bronze when it is not.
	var thickness := roundf(LINK_WIDTH * (Style.COMPACT_SCALE if compact else 1.0))
	for edge: Array in _edges:
		var from: Button = node_buttons.get(edge[0], null)
		var to: Button = node_buttons.get(edge[1], null)
		if from == null or to == null:
			continue
		var target := _view_of(StringName(edge[1]))
		var source := _view_of(StringName(edge[0]))
		var met := int(source.get("rank", 0)) >= int(target.get("requires_rank", 1))
		var color := Style.accent(character_id) if met else Style.BRONZE_DIM
		var start := from.position + Vector2(floorf(from.size.x * 0.5), from.size.y)
		var finish := to.position + Vector2(floorf(to.size.x * 0.5), 0.0)
		var middle := floorf((start.y + finish.y) * 0.5)
		var half := floorf(thickness * 0.5)
		links.draw_rect(Rect2(start.x - half, start.y, thickness, middle - start.y + half), color)
		links.draw_rect(Rect2(minf(start.x, finish.x) - half, middle - half, absf(finish.x - start.x) + thickness, thickness),
			color)
		links.draw_rect(Rect2(finish.x - half, middle - half, thickness, finish.y - middle + half), color)
		# A small rank tag at the junction: the required rank as pips.
		for index in range(int(target.get("requires_rank", 1))):
			links.draw_rect(Rect2(start.x + half + 3.0 + index * (thickness + 2.0), start.y + 4.0, thickness, thickness), color)


# ------------------------------------------------------------------ render --

func _render() -> void:
	if character_id == &"":
		return
	_sync_tabs()
	_sync_page_buttons()
	var character_name := _character_name(character_id)
	(page_buttons[0] as Button).text = LocText.tr_format("{character} Tree", {"character": character_name})
	(page_buttons[1] as Button).text = LocText.translate("Shared Skills (all characters)")
	(page_buttons[2] as Button).text = LocText.translate("Passive Loadout")
	for item: Array in _branch_labels:
		var title := item[0] as Label
		title.text = LocText.translate(String(title.get_meta(&"branch_title", "")))
	graph.visible = page != PAGE_LOADOUT
	detail_box.visible = page != PAGE_LOADOUT
	loadout_box.visible = page == PAGE_LOADOUT
	respec_button.visible = page != PAGE_LOADOUT
	if page == PAGE_SHARED:
		_render_shared(character_name)
	elif page == PAGE_LOADOUT:
		_render_loadout_page(character_name)
	else:
		_render_character(character_name)
	_render_detail()
	_render_stats()
	_render_loadout_summary()
	links.queue_redraw()
	_link_focus()
	if is_purchase_open() or is_confirming():
		# A re-render under an open dialog (refusal, locale) must not hand
		# focus back to the covered panel (sync_disabled restores modes).
		MenuFocus.set_branch_focus(panel, false)


func _render_character(character_name: String) -> void:
	view = GameProgress.get_skill_tree_view(character_id)
	heading.text = LocText.tr_format("Skill Tree: {character}", {"character": character_name})
	points_label.text = LocText.tr_format("{character} Skill Points: {points}",
		{"character": character_name, "points": int(view.get("points", 0))}) + "   " \
		+ LocText.tr_format("Spent in this tree: {spent} of {total}", {"spent": int(view.get("spent", 0)),
			"total": int(view.get("tree_cost", 0))})
	_render_common()
	for node_view: Dictionary in view.get("nodes", []):
		_render_node(node_view)
	var preview: Dictionary = view.get("respec", {})
	var blocked := StringName(view.get("block_reason", &""))
	respec_button.text = LocText.tr_format("Free Respec: get back {refund} Skill Points", {"refund": int(preview.get("refund", 0))}) \
		if bool(preview.get("ok", false)) else LocText.translate("Free Respec: nothing to reset")
	respec_button.disabled = blocked != &"" or not bool(preview.get("ok", false))
	MenuFocus.sync_disabled([respec_button])


func _render_shared(character_name: String) -> void:
	view = GameProgress.get_shared_view(character_id)
	heading.text = LocText.translate("Shared Skills: owned once for all characters")
	points_label.text = LocText.tr_format("{character} pays: {points} Skill Points",
		{"character": character_name, "points": int(view.get("points", 0))}) + "   " \
		+ LocText.tr_format("Spent on shared skills: {spent} of {total}", {"spent": int(view.get("spent", 0)),
			"total": int(view.get("purchasable_cost", 0))})
	_render_common()
	for node_view: Dictionary in view.get("nodes", []):
		_render_shared_node(node_view)
	var preview: Dictionary = view.get("respec", {})
	var blocked := StringName(view.get("block_reason", &""))
	respec_button.text = LocText.tr_format("Shared Respec: return {refund} Skill Points to their payers",
		{"refund": int(preview.get("total", 0))}) if bool(preview.get("ok", false)) \
		else LocText.translate("Shared Respec: nothing to reset")
	respec_button.disabled = blocked != &"" or not bool(preview.get("ok", false))
	MenuFocus.sync_disabled([respec_button])


func _render_loadout_page(character_name: String) -> void:
	view = GameProgress.get_skill_tree_view(character_id)
	heading.text = LocText.tr_format("Passive Loadout: {character}", {"character": character_name})
	points_label.text = LocText.tr_format("{character} Skill Points: {points}",
		{"character": character_name, "points": int(view.get("points", 0))})
	_render_common()
	passive_panel.call("configure", character_id, true)
	respec_button.disabled = true
	MenuFocus.sync_disabled([respec_button])


func _render_common() -> void:
	status_label.text = _status_text()
	status_label.visible = not status_label.text.is_empty()
	message_label.text = LocText.render(message) if not (message is String and String(message).is_empty()) else ""
	message_label.add_theme_color_override("font_color", message_tone)
	message_label.visible = not message_label.text.is_empty()


func _sync_tabs() -> void:
	for index in range(tab_buttons.size()):
		tab_buttons[index].set_pressed_no_signal(tab_ids[index] == character_id)


func _sync_page_buttons() -> void:
	for index in range(page_buttons.size()):
		page_buttons[index].set_pressed_no_signal(page_ids[index] == page)


func _apply_accent() -> void:
	var accent := Style.accent(character_id)
	panel.add_theme_stylebox_override("panel", Style.box(accent.lerp(Style.BRONZE, 0.7), Style.CHARCOAL, 3, 14))
	for button: Button in _buttons_of([tab_buttons, page_buttons, [respec_button, done_button, close_button, loadout_button]]):
		button.add_theme_stylebox_override("focus", Style.box(accent, Color(0, 0, 0, 0), 3))
	for index in range(tab_buttons.size()):
		var tab_accent := Style.accent(tab_ids[index])
		tab_buttons[index].add_theme_stylebox_override("pressed", Style.box(tab_accent.lerp(Style.BRONZE, 0.35),
			Color(0.17, 0.13, 0.1), 2))
		tab_buttons[index].add_theme_color_override("font_pressed_color", tab_accent.lerp(INK, 0.35))


static func node_state_text(node_view: Dictionary, shared: bool) -> String:
	# The SHORT state word of a node (always visible on the node itself).
	var state := StringName(node_view.get("state", &""))
	var cost := int(node_view.get("next_cost", 0))
	if shared and state == SharedRules.STATE_PLANNED:
		return LocText.translate("Planned")
	if not shared and state == Rules.STATE_OWNED:
		return LocText.translate("Owned")
	if not shared and state == Rules.STATE_RETAINED:
		return LocText.translate("Owned (kept)")
	if state == Rules.STATE_MAXED or state == SharedRules.STATE_MAXED:
		return LocText.translate("Max")
	if state == Rules.STATE_LOCKED or state == SharedRules.STATE_LOCKED:
		return LocText.tr_format("Locked: {cost} SP", {"cost": cost})
	if state == Rules.STATE_UNAFFORDABLE or state == SharedRules.STATE_UNAFFORDABLE:
		return LocText.tr_format("Need {cost} SP", {"cost": cost})
	return LocText.tr_format("Available: {cost} SP", {"cost": cost})


static func node_kind_text(kind: StringName) -> String:
	if kind == TreeCatalog.KIND_ULTIMATE:
		return LocText.translate("Ultimate")
	if kind == TreeCatalog.KIND_PASSIVE:
		return LocText.translate("Passive")
	if kind == &"shared":
		return LocText.translate("Shared skill")
	if kind == KIND_SHARED_PASSIVE:
		return LocText.translate("Shared passive")
	return LocText.translate("Permanent bonus")


func _render_node(node_view: Dictionary) -> void:
	var id := StringName(node_view["id"])
	var state := StringName(node_view["state"])
	var kind := StringName(node_view["kind"])
	var owned_rank := int(node_view["rank"])
	if state == Rules.STATE_RETAINED:
		owned_rank = 1
	var maximum := int(node_view["max_rank"])
	var rank_line := LocText.tr_format("Rank {rank}/{max}", {"rank": int(node_view["rank"]), "max": maximum}) \
		if maximum > 1 else node_kind_text(kind)
	var done := state in [Rules.STATE_OWNED, Rules.STATE_RETAINED, Rules.STATE_MAXED]
	_paint_node(id, String(node_view["name"]), rank_line, node_state_text(node_view, false), owned_rank, maximum, state,
		done, state == Rules.STATE_LOCKED, state == Rules.STATE_UNAFFORDABLE)
	(node_buttons[id] as Button).tooltip_text = LocText.translate(String(node_view["description"]))


func _render_shared_node(node_view: Dictionary) -> void:
	var id := StringName(node_view["id"])
	var state := StringName(node_view["state"])
	var maximum := int(node_view["max_rank"])
	var sells_passive := StringName(node_view.get("passive", &"")) != &""
	var rank_line := LocText.tr_format("Rank {rank}/{max}", {"rank": int(node_view["rank"]), "max": maximum}) \
		if maximum > 1 else node_kind_text(KIND_SHARED_PASSIVE if sells_passive else &"shared")
	var state_line := node_state_text(node_view, true)
	if sells_passive and state == SharedRules.STATE_MAXED:
		# A shared PASSIVE NODE is owned once bought (never a "Max" bonus).
		state_line = LocText.translate("Owned")
	_paint_node(id, String(node_view["name"]), rank_line, state_line, int(node_view["rank"]),
		maximum, state, state == SharedRules.STATE_MAXED,
		state == SharedRules.STATE_LOCKED or state == SharedRules.STATE_PLANNED, state == SharedRules.STATE_UNAFFORDABLE)
	(node_buttons[id] as Button).tooltip_text = LocText.translate(String(node_view["description"]))


static func compact_node_name(source_name: String) -> String:
	# COMPACT graph nodes are narrow (larger text, full-width graph): a name
	# whose translation is one very long word (DE "Laufgeschwindigkeit") would
	# be split mid-word. Such names use a short source of their own in the
	# compact node title only; the detail panel, the purchase dialog and every
	# message keep the full name.
	match source_name:
		"Walking Speed":
			return LocText.mark("Walk Speed")
	return source_name


# Node names that have a COMPACT_NODE_CONTEXT catalog entry: the same English
# source, translated per language for the narrow compact node title only. A
# language whose full name is one long compound (DE "Waffenschaden",
# "Phantomhenker") gives a short, valid word there ("Schaden", "Henker");
# English and Polish repeat the full name. Six-column trees (a character
# with a second passive node, e.g. the Reaper, later the Scattergunner) add
# their long names here plus one catalog entry per language.
const COMPACT_NODE_CONTEXT := "compact skill node"
const COMPACT_CONTEXT_NAMES: Array[String] = ["Weapon Damage", "Shard Magnet", "Warden Blades", "Phantom Executioner"]


static func compact_node_title(source_name: String) -> String:
	# The translated title of a node in the COMPACT graph (never used by the
	# detail panel, the purchase dialog or any message).
	var short_source := compact_node_name(source_name)
	if short_source != source_name:
		return LocText.translate(short_source)
	if COMPACT_CONTEXT_NAMES.has(source_name):
		return LocText.translate(source_name, COMPACT_NODE_CONTEXT)
	return LocText.translate(source_name)


func _paint_node(id: StringName, source_name: String, rank_line: String, state_line: String, filled: int,
		maximum: int, _state: StringName, done: bool, locked: bool, short: bool) -> void:
	var labels: Array = node_labels.get(id, [])
	var button: Button = node_buttons.get(id, null)
	if labels.size() < 3 or button == null:
		return
	var accent := Style.accent(character_id)
	(labels[0] as Label).text = compact_node_title(source_name) if compact else LocText.translate(source_name)
	(labels[1] as Label).text = rank_line
	(labels[2] as Label).text = state_line
	var state_color := INK
	if done:
		state_color = accent.lerp(INK, 0.25)
	elif locked:
		state_color = MUTED
	elif short:
		state_color = WARN
	else:
		state_color = GOOD
	(labels[2] as Label).add_theme_color_override("font_color", state_color)
	(labels[0] as Label).add_theme_color_override("font_color", MUTED if locked else GOLD)
	var border := Style.BRONZE
	var fill := Color(0.14, 0.105, 0.08)
	if done:
		border = accent.lerp(Style.BRONZE, 0.35)
		fill = Color(0.1, 0.12, 0.11).lerp(accent, 0.08)
	elif locked:
		border = Style.BRONZE_DIM
		fill = Color(0.085, 0.075, 0.068)
	elif not short:
		border = Style.GOLD
	button.add_theme_stylebox_override("normal", Style.box(border, fill, 2))
	button.add_theme_stylebox_override("hover", Style.box(Style.GOLD, fill.lightened(0.06), 2))
	button.add_theme_stylebox_override("pressed", Style.box(Style.GOLD, fill.lightened(0.1), 2))
	var icon := button.get_node_or_null("Content/IconHolder/Icon") as TextureRect
	if icon != null:
		icon.modulate = Color(0.55, 0.52, 0.5) if locked else Color.WHITE
	var pips := button.get_node("Content/Pips").get_children()
	for index in range(pips.size()):
		(pips[index] as ColorRect).color = accent if index < filled else Style.BRONZE_DIM
	(button.get_node("Content/Pips") as Control).visible = maximum >= 1


func _render_detail() -> void:
	# The focused (or hovered) node's facts; a page introduction otherwise.
	if detail_box == null or page == PAGE_LOADOUT:
		return
	var id := _focused_node
	var node_view := _view_of(id) if id != &"" and node_buttons.has(id) else {}
	for label: Label in [detail_kind, detail_state, detail_rank, detail_effect, detail_requires, detail_cost, detail_hint]:
		label.visible = false
	if node_view.is_empty():
		detail_icon.texture = IconArt.texture(&"node")
		detail_name.text = LocText.translate("Shared Skills (all characters)") if page == PAGE_SHARED \
			else LocText.tr_format("{character} Tree", {"character": _character_name(character_id)})
		if page == PAGE_SHARED:
			detail_label.text = LocText.translate("Shared skills work for every character. The character selected above pays with its own Skill Points. Changes apply from your next run.")
		else:
			detail_label.text = LocText.translate("Skill Points belong to this character and are only spent in its tree. Bonuses apply from your next run.")
		return
	var shared := page == PAGE_SHARED
	var kind := &"shared" if shared else StringName(node_view.get("kind", &""))
	var shared_passive := shared and StringName(node_view.get("passive", &"")) != &""
	var state := StringName(node_view.get("state", &""))
	var maximum := int(node_view.get("max_rank", 1))
	var rank := int(node_view.get("rank", 0))
	var cost := int(node_view.get("next_cost", 0))
	var points := int(node_view.get("points", 0))
	detail_icon.texture = IconArt.texture(_icon_for(TreeCatalog.node(id) if not shared else SharedCatalog.node(id)))
	detail_name.text = LocText.translate(String(node_view.get("name", "")))
	_show(detail_kind, node_kind_text(KIND_SHARED_PASSIVE if shared_passive else kind))
	_show(detail_state, _detail_state_text(node_view, shared), _state_color(state, shared))
	if maximum > 1:
		_show(detail_rank, LocText.tr_format("Rank {rank}/{max}", {"rank": rank, "max": maximum}))
	var effect := _detail_effect_text(node_view, kind)
	if shared_passive:
		# The passive's exact base form (the selection dialog's text).
		effect += "\n" + EffectText.base_text(StringName(node_view.get("passive", &"")))
	_show(detail_effect, effect)
	if shared_passive:
		_show(detail_requires, LocText.translate("No requirement"))
	if not shared:
		var required := StringName(node_view.get("requires", &""))
		if required != &"":
			var needed := int(node_view.get("requires_rank", 1))
			var met := Rules.stored_rank(GameProgress.get_profile(), character_id, required) >= needed
			var params := {"node": LocText.translate(String(node_view.get("requires_name", ""))), "rank": needed}
			_show(detail_requires, LocText.tr_format("Requires {node} rank {rank} (met)", params) if met \
				else LocText.tr_format("Requires {node} rank {rank} (missing)", params), GOOD if met else WARN)
		else:
			_show(detail_requires, LocText.translate("No requirement"))
	var finished := state in [Rules.STATE_OWNED, Rules.STATE_RETAINED, Rules.STATE_MAXED, SharedRules.STATE_MAXED]
	if not finished:
		_show(detail_cost, LocText.tr_format("Price: {cost} Skill Points, paid by {character} (has {points})",
			{"cost": cost, "character": _character_name(character_id), "points": points}), WARN if points < cost else INK)
		_show(detail_hint, LocText.translate("Confirm opens the purchase dialog. Nothing is bought before you confirm there."))
	detail_label.text = shared_detail_text(node_view) if shared else ""
	if not shared and kind == TreeCatalog.KIND_STAT:
		detail_label.text = LocText.translate(String(node_view.get("description", "")))
	detail_label.visible = not detail_label.text.is_empty()


func _render_stats() -> void:
	# Character stats: the character page's stat preview (see _build_detail). The view
	# comes from get_skill_tree_view()["stats"] (the same snapshot path a run
	# freezes), so it always matches the purchases shown in the graph.
	if stats_label == null:
		return
	var shown := page == PAGE_CHARACTER and character_id != &""
	for item: Control in [stats_separator, stats_title, stats_label, stats_note]:
		item.visible = shown
	if not shown:
		return
	stats_title.text = StatText.heading()
	stats_label.text = "\n".join(stat_preview_lines())
	stats_note.text = StatText.explanation()


func stat_preview_lines() -> PackedStringArray:
	# The rendered stat lines of the shown character (tests, accessibility).
	var stats: Dictionary = view.get("stats", {}) if page == PAGE_CHARACTER else {}
	if stats.is_empty() and character_id != &"":
		stats = GameProgress.get_character_stat_view(character_id)
	return StatText.lines(stats)


func _show(label: Label, text: String, color: Color = INK) -> void:
	label.text = text
	label.add_theme_color_override("font_color", color)
	label.visible = not text.is_empty()


func _state_color(state: StringName, shared: bool) -> Color:
	if state in [Rules.STATE_OWNED, Rules.STATE_RETAINED, Rules.STATE_MAXED] or (shared and state == SharedRules.STATE_MAXED):
		return Style.accent(character_id).lerp(INK, 0.25)
	if state in [Rules.STATE_LOCKED, SharedRules.STATE_PLANNED]:
		return MUTED
	if state == Rules.STATE_UNAFFORDABLE:
		return WARN
	return GOOD


func _detail_state_text(node_view: Dictionary, shared: bool) -> String:
	var state := StringName(node_view.get("state", &""))
	var kind := StringName(node_view.get("kind", &""))
	var points := int(node_view.get("points", 0))
	if state == Rules.STATE_RETAINED:
		return LocText.translate("Owned: kept from earlier progress") + "\n" \
			+ LocText.translate("It is yours for free and stays after a respec.")
	if state == Rules.STATE_OWNED:
		if kind == TreeCatalog.KIND_PASSIVE:
			return LocText.translate("Owned") + "\n" + LocText.translate("Every character can equip it on the Passive Loadout page.")
		return LocText.translate("Owned") + "\n" + LocText.translate("Equip it in the Loadout.")
	if shared and state == SharedRules.STATE_MAXED and StringName(node_view.get("passive", &"")) != &"":
		return LocText.translate("Owned") + "\n" + LocText.translate("Every character can equip it on the Passive Loadout page.")
	if state == Rules.STATE_MAXED or (shared and state == SharedRules.STATE_MAXED):
		return LocText.translate("Highest rank reached")
	if state == Rules.STATE_LOCKED and not shared:
		return LocText.tr_format("Locked: requires {node} rank {rank}.",
			{"node": LocText.translate(String(node_view.get("requires_name", ""))), "rank": int(node_view.get("requires_rank", 1))})
	if state == Rules.STATE_UNAFFORDABLE:
		return LocText.tr_format("Not enough Skill Points: you have {points}.", {"points": points})
	if shared and state == SharedRules.STATE_PLANNED:
		return LocText.translate("Planned: not available yet")
	return LocText.translate("Available: confirm to unlock.")


func _detail_effect_text(node_view: Dictionary, kind: StringName) -> String:
	if kind == &"shared":
		var lines := PackedStringArray([LocText.tr_format("Now: {effect}",
			{"effect": LocText.translate(String(node_view.get("current_effect", "")))})])
		var next := String(node_view.get("next_effect", ""))
		if not next.is_empty():
			lines.append(LocText.tr_format("Next: {effect} for {cost} Skill Points of {character}",
				{"effect": LocText.translate(next), "cost": int(node_view.get("next_cost", 0)),
					"character": _character_name(character_id)}))
		return "\n".join(lines)
	if kind == TreeCatalog.KIND_STAT:
		var effect := String(node_view.get("effect", ""))
		var lines := PackedStringArray()
		if int(node_view.get("rank", 0)) > 0:
			lines.append(LocText.tr_format("Now: {effect}", {"effect": LocText.tr_format(effect,
				{"percent": int(node_view.get("total_percent", 0))})}))
		else:
			lines.append(LocText.translate("Now: no bonus"))
		if StringName(node_view.get("state", &"")) != Rules.STATE_MAXED:
			lines.append(LocText.tr_format("Next: {effect} for {cost} Skill Points", {"effect": LocText.tr_format(effect,
				{"percent": int(node_view.get("next_percent", 0))}), "cost": int(node_view.get("next_cost", 0))}))
		return "\n".join(lines)
	var text := LocText.translate(String(node_view.get("description", "")))
	if kind == TreeCatalog.KIND_PASSIVE and StringName(node_view.get("passive", &"")) == WardenRules.ID:
		text += "\n" + warden_numbers_text()
	elif kind == TreeCatalog.KIND_PASSIVE and StringName(node_view.get("passive", &"")) == SentinelRules.ID:
		text += "\n" + sentinel_numbers_text()
	elif kind == TreeCatalog.KIND_PASSIVE and StringName(node_view.get("passive", &"")) == ScrapRules.ID:
		text += "\n" + scrap_numbers_text()
	elif kind == TreeCatalog.KIND_PASSIVE and StringName(node_view.get("passive", &"")) != &"":
		# Every later tree passive (Phantom Executioner): the same exact numbers
		# the selection dialog shows (PassiveEffectText).
		var numbers := EffectText.base_text(StringName(node_view.get("passive", &"")))
		if not numbers.is_empty():
			text += "\n" + numbers
	return text


static func scrap_numbers_text() -> String:
	# The base form's exact numbers; ONE text shared with the passive
	# selection dialog (PassiveEffectText).
	return EffectText.scrap_base_text()


static func sentinel_numbers_text() -> String:
	return EffectText.sentinel_base_text()


static func warden_numbers_text() -> String:
	return EffectText.warden_base_text()


func _render_loadout_summary() -> void:
	if loadout_summary == null or character_id == &"":
		return
	var loadout: Dictionary = GameProgress.get_passive_loadout_view(character_id)
	var names := PackedStringArray()
	for slot: Dictionary in loadout.get("slots", []):
		if bool(slot.get("locked", true)):
			continue
		var passive_id := StringName(slot.get("passive", &""))
		names.append(LocText.translate(PassiveCatalog.display_name(passive_id)) if passive_id != PassiveCatalog.NONE \
			else LocText.translate("empty"))
	loadout_title.text = LocText.translate("Passive Loadout")
	loadout_summary.text = LocText.tr_format("{character}: {count} of {max} slots unlocked. Equipped: {names}.",
		{"character": _character_name(character_id), "count": int(loadout.get("capacity", 1)),
			"max": int(loadout.get("max_slots", 3)), "names": ", ".join(names)})
	loadout_button.text = LocText.translate("Equip passives")


func shared_detail_text(node_view: Dictionary) -> String:
	# The focused shared node: its description, who paid which rank and what
	# was kept for free (player-facing facts only).
	if node_view.is_empty():
		return ""
	var parts := PackedStringArray([LocText.translate(String(node_view.get("description", "")))])
	var payers := PackedStringArray()
	for raw: Variant in node_view.get("ledger", []):
		var line: Dictionary = raw
		payers.append(LocText.tr_format("{character} {points}", {"character": _character_name(StringName(line.get("payer", ""))),
			"points": int(line.get("paid", 0))}))
	if not payers.is_empty():
		parts.append(LocText.tr_format("Paid by: {payers}.", {"payers": ", ".join(payers)}))
	var kept := int(node_view.get("retained_rank", 0))
	if kept > 0:
		parts.append(LocText.tr_format("Rank {rank} is kept for free from your earlier progress and is never refunded.",
			{"rank": kept}))
	return " ".join(parts)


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
	if reason == Rules.REASON_PREREQUISITE:
		var required := TreeCatalog.node(StringName(entry.get("requires", &"")))
		return LocText.msg("Locked: requires {node} rank {rank}. Nothing was changed.",
			{"node": LocText.msg(String(required.get("name", ""))), "rank": int(entry.get("requires_rank", 1))})
	if reason == Rules.REASON_NOTHING_TO_RESET:
		return LocText.msg("Nothing to reset in this tree.")
	if reason == Rules.REASON_REFUND_OVERFLOW:
		return LocText.msg("The refund does not fit your Skill Point balance. Nothing was changed.")
	return LocText.msg("This choice is not available. Nothing was changed.")


func _shared_reason_message(reason: StringName, _entry: Dictionary) -> Variant:
	if reason == BLOCK_READ_ONLY or reason == BLOCK_RUN_ACTIVE:
		return _reason_message(reason, {})
	if reason == SharedRules.REASON_NOTHING_TO_RESET:
		return LocText.msg("No shared skill was bought, so there is nothing to reset.")
	if reason == SharedRules.REASON_REFUND_OVERFLOW:
		return LocText.msg("A refund does not fit a character's Skill Point balance. Nothing was changed.")
	return LocText.msg("This choice is not available. Nothing was changed.")


func _with_cleared_loadouts(accepted: Variant, result: Dictionary) -> Variant:
	if (result.get("loadouts_cleared", {}) as Dictionary).is_empty():
		return accepted
	return LocText.msg("{message} Passives that are no longer available were unequipped.", {"message": accepted})


func _unsaved(accepted: Variant) -> Variant:
	return LocText.msg("{message} It could not be saved yet; it is kept for this session and the game will try again.",
		{"message": accepted})


func _character_name(shown_character: StringName) -> String:
	return _static_character_name(shown_character)


static func _source_character_name(shown_character: StringName) -> String:
	for index in range(CHARACTERS.count()):
		var definition := CHARACTERS.get_definition(index)
		if definition.id == shown_character:
			return definition.display_name
	return String(shown_character)


static func _static_character_name(shown_character: StringName) -> String:
	return LocText.translate(_source_character_name(shown_character))


# ------------------------------------------------------------------- focus --

func _on_node_focus(node_id: StringName) -> void:
	_focused_node = node_id
	_render_detail()
	var button: Button = node_buttons.get(node_id, null)
	await get_tree().process_frame
	if is_inside_tree() and is_instance_valid(button) and button.has_focus():
		tree_scroll.ensure_control_visible(button)


func _on_node_hover(node_id: StringName) -> void:
	if is_purchase_open() or is_confirming():
		return
	_focused_node = node_id
	_render_detail()


func _focus_default() -> void:
	if page == PAGE_LOADOUT:
		var slots: Array = passive_panel.get("slot_buttons")
		for slot: Variant in slots:
			if MenuFocus.can_focus(slot as Control):
				(slot as Control).grab_focus()
				return
		done_button.grab_focus()
		return
	var target: Control = null
	if _focused_node != &"" and node_buttons.has(_focused_node):
		target = node_buttons[_focused_node]
	if target == null:
		for id in node_order:
			var node_view := _view_of(id)
			var state := StringName(node_view.get("state", &""))
			if state == Rules.STATE_AVAILABLE or state == SharedRules.STATE_AVAILABLE:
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


func _nearest_in_row(row: int, x: float) -> Button:
	var best: Button = null
	var best_distance := INF
	for id in node_order:
		var cell: Vector2 = _cells[id]
		if int(cell.y) != row:
			continue
		var distance := absf(cell.x - x)
		if distance < best_distance - 0.001:
			best_distance = distance
			best = node_buttons[id]
	return best


func _step_in_row(id: StringName, direction: float) -> Button:
	var cell: Vector2 = _cells[id]
	var best: Button = null
	var best_distance := INF
	for other in node_order:
		var other_cell: Vector2 = _cells[other]
		if other == id or int(other_cell.y) != int(cell.y):
			continue
		var delta := (other_cell.x - cell.x) * direction
		if delta > 0.001 and delta < best_distance:
			best_distance = delta
			best = node_buttons[other]
	return best


func _link_focus() -> void:
	if done_button == null or tab_buttons.is_empty():
		return
	MenuFocus.link_row(tab_buttons)
	MenuFocus.link_row(page_buttons)
	var selected_tab: Button = tab_buttons[maxi(0, tab_ids.find(character_id))]
	var selected_page: Button = page_buttons[maxi(0, page_ids.find(page))]
	var footer: Array = [respec_button, done_button]
	MenuFocus.link_row(footer)
	var footer_entry: Control = MenuFocus.first_focusable(footer)
	if footer_entry == null:
		footer_entry = done_button
	for tab in tab_buttons:
		MenuFocus.link_pair(tab, SIDE_BOTTOM, selected_page)
		MenuFocus.link_pair(tab, SIDE_TOP, tab)
	MenuFocus.link_pair(close_button, SIDE_BOTTOM, selected_tab)
	MenuFocus.link_pair(tab_buttons[tab_buttons.size() - 1], SIDE_RIGHT, close_button)
	MenuFocus.link_pair(close_button, SIDE_LEFT, tab_buttons[tab_buttons.size() - 1])
	MenuFocus.link_pair(close_button, SIDE_TOP, close_button)
	MenuFocus.link_pair(close_button, SIDE_RIGHT, close_button)
	for button: Variant in footer:
		MenuFocus.link_pair(button as Control, SIDE_BOTTOM, button as Control)
	if page == PAGE_LOADOUT:
		var slots: Array = passive_panel.get("slot_buttons")
		var first_slot: Control = slots[0] if not slots.is_empty() else footer_entry
		var last_slot: Control = slots[slots.size() - 1] if not slots.is_empty() else selected_page
		for page_entry in page_buttons:
			MenuFocus.link_pair(page_entry, SIDE_TOP, selected_tab)
			MenuFocus.link_pair(page_entry, SIDE_BOTTOM, first_slot)
		if not slots.is_empty():
			MenuFocus.link_pair(first_slot, SIDE_TOP, selected_page)
			MenuFocus.link_pair(last_slot, SIDE_BOTTOM, done_button)
			for slot: Variant in slots:
				MenuFocus.link_pair(slot as Control, SIDE_LEFT, slot as Control)
				MenuFocus.link_pair(slot as Control, SIDE_RIGHT, slot as Control)
		for button: Variant in footer:
			MenuFocus.link_pair(button as Control, SIDE_TOP, last_slot)
		return
	if node_order.is_empty():
		for page_entry in page_buttons:
			MenuFocus.link_pair(page_entry, SIDE_TOP, selected_tab)
			MenuFocus.link_pair(page_entry, SIDE_BOTTOM, footer_entry)
		return
	var first_node: Button = _nearest_in_row(0, 0.0)
	var last_row_node: Button = _nearest_in_row(_rows - 1, 0.0)
	var detail_entry: Control = loadout_button if MenuFocus.can_focus(loadout_button) and detail_box.visible else null
	for page_entry in page_buttons:
		MenuFocus.link_pair(page_entry, SIDE_TOP, selected_tab)
		MenuFocus.link_pair(page_entry, SIDE_BOTTOM, first_node)
	for id in node_order:
		var button: Button = node_buttons[id]
		var cell: Vector2 = _cells[id]
		var row := int(cell.y)
		var above: Control = selected_page if row == 0 else _nearest_in_row(row - 1, cell.x)
		var below: Control = null
		if row < _rows - 1:
			below = _nearest_in_row(row + 1, cell.x)
		if below == null:
			below = detail_entry if compact and detail_entry != null else footer_entry
		var left: Control = _step_in_row(id, -1.0)
		var right: Control = _step_in_row(id, 1.0)
		if right == null and not compact and detail_entry != null:
			right = detail_entry
		MenuFocus.link_pair(button, SIDE_TOP, above if above != null else button)
		MenuFocus.link_pair(button, SIDE_BOTTOM, below if below != null else button)
		MenuFocus.link_pair(button, SIDE_LEFT, left if left != null else button)
		MenuFocus.link_pair(button, SIDE_RIGHT, right if right != null else button)
	if detail_entry != null:
		MenuFocus.link_pair(detail_entry, SIDE_LEFT, first_node if compact else _nearest_in_row(0, _columns))
		MenuFocus.link_pair(detail_entry, SIDE_RIGHT, detail_entry)
		MenuFocus.link_pair(detail_entry, SIDE_TOP, last_row_node if compact else selected_page)
		MenuFocus.link_pair(detail_entry, SIDE_BOTTOM, footer_entry)
	for button: Variant in footer:
		MenuFocus.link_pair(button as Control, SIDE_TOP, detail_entry if compact and detail_entry != null else first_node)


# ----------------------------------------------------------------- helpers --

func _build_detail() -> void:
	detail_box = PanelContainer.new()
	detail_box.name = "Detail"
	detail_box.custom_minimum_size.x = DETAIL_WIDTH
	detail_box.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	detail_box.add_theme_stylebox_override("panel", Style.box(Style.BRONZE_DIM, Style.PANEL_DEEP, 2, 12))
	main_box.add_child(detail_box)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	detail_box.add_child(column)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	column.add_child(head)
	detail_icon = IconArt.icon_rect(&"node", 48)
	detail_icon.name = "DetailIcon"
	head.add_child(detail_icon)
	var names := VBoxContainer.new()
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(names)
	detail_name = _label(20, GOLD)
	detail_name.name = "DetailName"
	names.add_child(detail_name)
	detail_kind = _label(14, MUTED)
	detail_kind.name = "DetailKind"
	names.add_child(detail_kind)
	detail_state = _label(16, INK)
	detail_state.name = "DetailState"
	column.add_child(detail_state)
	detail_rank = _label(15, INK)
	detail_rank.name = "DetailRank"
	column.add_child(detail_rank)
	detail_effect = _label(15, INK)
	detail_effect.name = "DetailEffect"
	column.add_child(detail_effect)
	detail_requires = _label(15, INK)
	detail_requires.name = "DetailRequires"
	column.add_child(detail_requires)
	detail_cost = _label(15, INK)
	detail_cost.name = "DetailCost"
	column.add_child(detail_cost)
	detail_label = _label(14, INK)
	detail_label.name = "Detail"
	column.add_child(detail_label)
	detail_hint = _label(14, MUTED)
	detail_hint.name = "DetailHint"
	column.add_child(detail_hint)
	# CHARACTER STATS: the shown character's HP / Walking Speed /
	# Armour / Luck with the CURRENT permanent purchases (base in brackets
	# when different). Character page only; refreshed with every render, so a
	# purchase or respec shows its effect at once.
	stats_separator = HSeparator.new()
	column.add_child(stats_separator)
	stats_title = _label(16, GOLD)
	stats_title.name = "StatsTitle"
	column.add_child(stats_title)
	stats_label = _label(14, INK)
	stats_label.name = "CharacterStats"
	column.add_child(stats_label)
	stats_note = _label(13, MUTED)
	stats_note.name = "StatsNote"
	column.add_child(stats_note)
	column.add_child(HSeparator.new())
	loadout_title = _label(16, GOLD)
	loadout_title.name = "LoadoutTitle"
	column.add_child(loadout_title)
	loadout_summary = _label(14, INK)
	loadout_summary.name = "LoadoutSummary"
	column.add_child(loadout_summary)
	loadout_button = _button("")
	loadout_button.name = "LoadoutButton"
	loadout_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	loadout_button.pressed.connect(_on_page_pressed.bind(PAGE_LOADOUT))
	column.add_child(loadout_button)


func _build_loadout_page() -> void:
	loadout_box = VBoxContainer.new()
	loadout_box.name = "LoadoutPage"
	loadout_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	loadout_box.add_theme_constant_override("separation", 10)
	main_box.add_child(loadout_box)
	var intro := _label(15, INK, LocText.mark("Passives work on their own and need no button. Equip them per character; every run freezes the loadout at its start."))
	intro.name = "LoadoutIntro"
	intro.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_ALWAYS
	loadout_box.add_child(intro)
	passive_panel = PassivePanel.new()
	loadout_box.add_child(passive_panel)
	passive_panel.loadout_changed.connect(_on_loadout_changed)
	loadout_box.hide()


func _show_confirmation(kind: StringName, title: String, lines: PackedStringArray, accept: String) -> void:
	_confirm_page = kind
	confirm_title.text = title
	confirm_text.text = "\n".join(lines)
	confirm_button.text = accept
	MenuFocus.set_branch_focus(panel, false)
	confirm_layer.show()
	_layout()
	MenuFocus.link_row([confirm_button, cancel_button])
	for button: Button in [confirm_button, cancel_button]:
		MenuFocus.link_pair(button, SIDE_TOP, button)
		MenuFocus.link_pair(button, SIDE_BOTTOM, button)
	# Cancel is the safe default focus.
	cancel_button.grab_focus()
	GameAudio.play_sfx(&"ui_select")


func _build_confirmation() -> void:
	confirm_layer = Control.new()
	confirm_layer.name = "RespecConfirmation"
	confirm_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	confirm_layer.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(confirm_layer)
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.62)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	confirm_layer.add_child(shade)
	var box := PanelContainer.new()
	box.name = "Box"
	box.add_theme_stylebox_override("panel", Style.box(Style.BRONZE, Style.PANEL, 3, 14))
	confirm_layer.add_child(box)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	box.add_child(column)
	# Titles and the accept text are rendered (translated) when shown.
	confirm_title = _label(22, GOLD)
	confirm_title.name = "ConfirmTitle"
	column.add_child(confirm_title)
	confirm_text = _label(17, INK)
	confirm_text.name = "ConfirmText"
	column.add_child(confirm_text)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	column.add_child(row)
	confirm_button = _button("")
	confirm_button.name = "ConfirmRespec"
	confirm_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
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


static func _buttons_of(groups: Array) -> Array[Button]:
	# Flattens lists of buttons (typed or not), skipping nulls.
	var result: Array[Button] = []
	for group: Variant in groups:
		for item: Variant in (group as Array):
			if item is Button:
				result.append(item as Button)
	return result


func _label(font_size: int, color: Color, source: String = "") -> Label:
	return Style.label(font_size, color, source)


func _button(source: String) -> Button:
	return Style.button(source, Style.accent(character_id))
