extends Control

# ---------------------------------------------------------------------------
# PassiveSelectModal: THE passive selection dialog of one passive slot
# (docs/ARCHITECTURE.md "Passives", selection dialog). One instance per
# PassiveLoadoutPanel (Loadout dialog and the Skill Tree's Passive Loadout
# page), opened by pressing an UNLOCKED slot. A locked slot never opens it.
#
# LOOK: the Skill Tree pixel style (SkillTreeStyle): dark panel, bronze
#   square borders, sand text, the shown character's accent on focus and on
#   the selected card. TOP-LEVEL Control (draws above its host, keeps the
#   focus search inside, inherits the host's visibility). It stays a scene
#   tree descendant of the host's ScrollContainers, so their follow_focus is
#   paused while it is open (only its own list follows the focus) and
#   restored on close / exit; otherwise they would chase a focused card into
#   the inner list and the engine reports it as obscured.
#
# CONTENT (one fixed layout; only values and enabled states change)
#   head     slot icon, "Choose a passive for slot N", the character and what
#            the slot holds now
#   filters  All / Offensive / Defensive / Utility with their counts
#            (PassiveCatalog.CATEGORIES); an empty category shows a note
#            in the list and a hint to pick another category in the detail
#            (the status stays empty then: there is nothing to choose)
#   list     one card per catalog passive: pixel icon, translated name and
#            its state: Equipped in this slot / Equipped in slot N / Owned /
#            Locked with its price
#   detail   the SELECTED card: name, category, state, description, the base
#            form's exact numbers and every level-up run rank with its real
#            values (PassiveEffectText), then where it is owned, bought or
#            earned (PassiveOriginText: character tree, shared skill or
#            achievement; price, prerequisite, what removes it). A cardless
#            TRAIT (PassiveCatalog KIND_TRAIT) is marked "(trait)" on its card
#            and category line and shows its full-strength effect text, but
#            never a ranks caption or a rank row
#   status   why Equip is not possible for the selection (locked, already in
#            this slot, already in another slot, read-only, between runs)
#   buttons  [Back] [Unequip] [Equip]
#
# SELECTION vs CHANGE: focusing or clicking a card only SELECTS it (preview).
#   The slot changes only through the explicit Equip (the selected passive)
#   or Unequip (empties this slot) button, which the OWNER performs through
#   GameProgress.equip_passive. Nothing changes automatically: not on open,
#   not on a filter change, not on Back.
# NO DUPLICATES: Equip is disabled for a passive that sits in another slot of
#   this character (the rules refuse it too); the status names that slot.
#
# INPUT SAFETY (like SkillPurchaseModal)
#   - Equip / Unequip are ARMED only after ARM_SECONDS once no Confirm / left
#     mouse button is held, so the press that opened the dialog, a held
#     Confirm or a double click can never change the slot.
#   - Back, Escape and the controller Back cancel (nothing changes); the owner
#     restores focus to the slot that opened the dialog. Key-repeat Confirms
#     are swallowed while open; Start cannot bypass it.
#   - Mouse input is stopped by the full-window shade; keyboard / controller
#     focus is linked explicitly inside the dialog (Tab wraps inside).
#   - The detail panel is focusable: Up / Down scroll it, Left returns to
#     the list (controller-readable long texts on small windows).
# COMPACT: below SkillTreeStyle.COMPACT_WINDOW every text grows
#   (COMPACT_SCALE); every region scrolls, labels wrap, nothing is clipped.
# Presentation only: never writes the profile; reads the LIVE loadout view.
# ---------------------------------------------------------------------------

signal equip_requested(slot_index: int, passive_id: StringName)
signal cancelled

const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const EffectText := preload("res://scripts/ui/menus/passive_effect_text.gd")
const OriginText := preload("res://scripts/ui/menus/passive_origin_text.gd")
const IconArt := preload("res://scripts/ui/menus/skill_icon_art.gd")
const Style := preload("res://scripts/ui/menus/skill_tree_style.gd")
const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const ARM_SECONDS := 0.25
const FILTER_ALL := &""
const SCROLL_STEP := 48.0
const GOLD := Style.GOLD
const INK := Style.SAND
const GOOD := Style.GOOD
const WARN := Style.WARN
const MUTED := Style.MUTED
const BRONZE := Style.BRONZE
const BRONZE_DIM := Style.BRONZE_DIM
const CARD_FILL := Color(0.13, 0.1, 0.075)
const SELECTED_FILL := Color(0.24, 0.17, 0.1)
const LOCKED_TINT := Color(0.5, 0.46, 0.42)
# UpgradePresentation row tones -> text colours (ChoiceCard palette).
const TONE_COLORS := {
	&"good": Color(0.55, 0.95, 0.45),
	&"bad": Color(1.0, 0.56, 0.38),
	&"condition": Color(0.93, 0.8, 0.58),
	&"neutral": Color(0.86, 0.8, 0.7),
	&"unavailable": Color(0.58, 0.53, 0.46),
}
# Card / detail states.
const STATE_EQUIPPED_HERE := &"equipped_here"
const STATE_EQUIPPED_OTHER := &"equipped_other"
const STATE_OWNED := &"owned"
const STATE_LOCKED := &"locked"

var box: PanelContainer
var head_icon: TextureRect
var title_label: Label
var subtitle_label: Label
var filter_row: HBoxContainer
var filter_buttons: Array[Button] = []
var filter_ids: Array[StringName] = []
var body: BoxContainer
var list_scroll: ScrollContainer
var list_box: VBoxContainer
var empty_label: Label
var card_buttons: Dictionary = {}
var card_names: Dictionary = {}
var card_states: Dictionary = {}
var card_icons: Dictionary = {}
var detail_frame: PanelContainer
var detail_scroll: ScrollContainer
var detail_icon: TextureRect
var detail_name: Label
var detail_category: Label
var detail_state: Label
var detail_description: Label
var effect_caption: Label
var detail_base: Label
var ranks_caption: Label
var ranks_box: VBoxContainer
var detail_origin: Label
var status_label: Label
var back_button: Button
var unequip_button: Button
var equip_button: Button
var prompts: PromptBar
var character_id: StringName = &""
var slot_index: int = -1
var view: Dictionary = {}
var filter: StringName = FILTER_ALL
var selected: StringName = PassiveCatalog.NONE
var accent := GOLD
var compact := false
var _note: Variant = ""
var _opened_at: int = 0
var _armed := false
# Host ScrollContainers (ancestors in the scene tree, e.g. the Loadout's
# right_scroll or the Skill Tree's tree_scroll) whose follow_focus was paused
# while the dialog is open. The dialog is top_level (drawn above the host) but
# remains their descendant, so without the pause they would chase focus into
# the dialog's own list_scroll and report the card as obscured.
var _paused_host_scrolls: Array[ScrollContainer] = []
# Diagnostics (tests).
var opened_count: int = 0
var early_presses_ignored: int = 0
var equip_requests: int = 0
var unequip_requests: int = 0
var back_presses: int = 0


func _init() -> void:
	# Before entering the host container: never sorted or measured by it.
	top_level = true


func _ready() -> void:
	name = "PassiveSelectModal"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var shade := ColorRect.new()
	shade.name = "Shade"
	shade.color = Color(0, 0, 0, 0.7)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	box = PanelContainer.new()
	box.name = "Box"
	box.add_theme_stylebox_override("panel", Style.box(BRONZE, Style.PANEL_DEEP, 3, 14))
	add_child(box)
	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 10)
	box.add_child(column)
	_build_head(column)
	_build_filters(column)
	_build_body(column)
	status_label = Style.label(16, WARN)
	status_label.name = "Status"
	# Always present (an empty line when Equip is possible): one layout.
	status_label.custom_minimum_size.y = 24
	column.add_child(status_label)
	var row := HBoxContainer.new()
	row.name = "Buttons"
	row.add_theme_constant_override("separation", 12)
	column.add_child(row)
	back_button = _action_button("BackButton", LocText.mark("Back"))
	back_button.pressed.connect(_on_back)
	row.add_child(back_button)
	unequip_button = _action_button("UnequipButton", "")
	unequip_button.pressed.connect(_on_unequip)
	row.add_child(unequip_button)
	equip_button = _action_button("EquipButton", "")
	equip_button.pressed.connect(_on_equip)
	row.add_child(equip_button)
	prompts = PromptBar.new()
	prompts.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("Navigate")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("Select")], [GameInput.PROMPT_BACK, LocText.mark("Back")]])
	column.add_child(prompts)
	resized.connect(_layout)
	box.minimum_size_changed.connect(_layout.call_deferred)
	if not GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.connect(_on_locale_changed)
	hide()


func _exit_tree() -> void:
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)
	_watch_progress(false)
	_pause_host_follow_focus(false)


func _process(_delta: float) -> void:
	if not is_visible_in_tree() or _armed:
		return
	if Time.get_ticks_msec() - _opened_at < int(ARM_SECONDS * 1000.0):
		return
	if Input.is_action_pressed(&"ui_accept") or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		return
	_armed = true


func _input(event: InputEvent) -> void:
	# The dialog is the top layer: Back cancels it here, before the host or
	# Character Select can see the event; a repeated Confirm never acts.
	if not is_visible_in_tree():
		return
	if event.is_echo() and event.is_action(&"ui_accept"):
		get_viewport().set_input_as_handled()
		return
	if not event.is_echo() and event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		_on_back()
	elif event.is_action_pressed(GameInput.PAUSE_ACTION):
		# Start cannot bypass the dialog.
		get_viewport().set_input_as_handled()


# ------------------------------------------------------------------ public --

func is_open() -> bool:
	return visible


func is_armed() -> bool:
	return _armed


func open_for(shown_character: StringName, index: int, accent_color: Color) -> void:
	character_id = shown_character
	slot_index = index
	accent = accent_color
	filter = FILTER_ALL
	_note = ""
	opened_count += 1
	_opened_at = Time.get_ticks_msec()
	_armed = false
	view = GameProgress.get_passive_loadout_view(character_id)
	selected = initial_selection(view, slot_index)
	_watch_progress(true)
	# Before any focus moves into the dialog.
	_pause_host_follow_focus(true)
	show()
	_apply_compact()
	render()
	_focus_selection()
	_layout.call_deferred()


func refresh(note: Variant = "") -> void:
	# Re-read the LIVE loadout (after a refusal or a change elsewhere) and
	# re-arm: the next Equip / Unequip needs a fresh, armed press.
	if not visible:
		return
	_note = note
	view = GameProgress.get_passive_loadout_view(character_id)
	_opened_at = Time.get_ticks_msec()
	_armed = false
	render()


func close() -> void:
	_watch_progress(false)
	if not visible:
		_pause_host_follow_focus(false)
		return
	hide()
	# Restored only after the cards are hidden (and lost the focus), so the
	# host follows the focus again when it returns to the slot.
	_pause_host_follow_focus(false)
	_armed = false
	_note = ""
	slot_index = -1


func set_filter(target: StringName) -> void:
	# The same boundary as pressing a filter button (tests, accessibility).
	if target != FILTER_ALL and not PassiveCatalog.CATEGORIES.has(target):
		return
	filter = target
	var visible_ids := PassiveCatalog.in_category(filter)
	if not visible_ids.has(selected):
		# Only the PREVIEW moves (never the loadout): the first card of the
		# filter, or nothing for an empty category.
		selected = visible_ids[0] if not visible_ids.is_empty() else PassiveCatalog.NONE
	render()
	var focused: Control = get_viewport().gui_get_focus_owner() if is_visible_in_tree() else null
	if is_visible_in_tree() and (focused == null or not is_ancestor_of(focused)):
		# A hidden card lost the focus: keep it inside, on the active filter.
		filter_button(filter).grab_focus()


func select_passive(passive_id: StringName) -> void:
	# Select (preview) one card; never changes the slot.
	if not card_buttons.has(passive_id) or not (card_buttons[passive_id] as Control).visible:
		return
	if selected == passive_id:
		return
	selected = passive_id
	_note = ""
	render()


func card_button(passive_id: StringName) -> Button:
	return card_buttons.get(passive_id, null)


func filter_button(target: StringName) -> Button:
	var index := filter_ids.find(target)
	return filter_buttons[index] if index >= 0 else null


func visible_cards() -> Array[StringName]:
	var result: Array[StringName] = []
	for passive_id in PassiveCatalog.ids():
		if card_buttons.has(passive_id) and (card_buttons[passive_id] as Control).visible:
			result.append(passive_id)
	return result


func equip_now() -> void:
	# Tests / accessibility: exactly the armed Equip button (the arming time
	# is skipped, the held-Confirm rule is not).
	if not Input.is_action_pressed(&"ui_accept"):
		_armed = true
	_on_equip()


func unequip_now() -> void:
	if not Input.is_action_pressed(&"ui_accept"):
		_armed = true
	_on_unequip()


func detail_text() -> String:
	# Every visible detail text, one per line (tests, diagnostics).
	var lines := PackedStringArray()
	for label: Label in detail_frame.find_children("*", "Label", true, false):
		if label.is_visible_in_tree() and not label.text.is_empty():
			lines.append(label.text)
	return "\n".join(lines)


# ------------------------------------------------------------- pure model --

static func slot_passive(loadout: Dictionary, index: int) -> StringName:
	var slots: Array = loadout.get("slots", [])
	if index < 0 or index >= slots.size():
		return PassiveCatalog.NONE
	return StringName((slots[index] as Dictionary).get("passive", &""))


static func equipped_slot(loadout: Dictionary, passive_id: StringName) -> int:
	# The (unlocked) slot index holding this passive, -1 when none.
	if passive_id == PassiveCatalog.NONE:
		return -1
	for raw: Variant in loadout.get("slots", []):
		var slot: Dictionary = raw
		if not bool(slot.get("locked", true)) and StringName(slot.get("passive", &"")) == passive_id:
			return int(slot.get("index", -1))
	return -1


static func known_entry(loadout: Dictionary, passive_id: StringName) -> Dictionary:
	for raw: Variant in loadout.get("known", []):
		var known: Dictionary = raw
		if StringName(known.get("id", &"")) == passive_id:
			return known
	return {}


static func is_owned(loadout: Dictionary, passive_id: StringName) -> bool:
	return bool(known_entry(loadout, passive_id).get("owned", false))


static func card_state(loadout: Dictionary, index: int, passive_id: StringName) -> StringName:
	if not is_owned(loadout, passive_id):
		return STATE_LOCKED
	var at := equipped_slot(loadout, passive_id)
	if at == index and at >= 0:
		return STATE_EQUIPPED_HERE
	if at >= 0:
		return STATE_EQUIPPED_OTHER
	return STATE_OWNED


static func initial_selection(loadout: Dictionary, index: int) -> StringName:
	# The slot's passive; else the first owned passive not used elsewhere;
	# else the first owned one; else the first catalog passive.
	var current := slot_passive(loadout, index)
	if current != PassiveCatalog.NONE and PassiveCatalog.has(current):
		return current
	var first_owned := PassiveCatalog.NONE
	for passive_id in PassiveCatalog.ids():
		if not is_owned(loadout, passive_id):
			continue
		if equipped_slot(loadout, passive_id) < 0:
			return passive_id
		if first_owned == PassiveCatalog.NONE:
			first_owned = passive_id
	if first_owned != PassiveCatalog.NONE:
		return first_owned
	var every := PassiveCatalog.ids()
	return every[0] if not every.is_empty() else PassiveCatalog.NONE


static func action_state(loadout: Dictionary, index: int, passive_id: StringName) -> Dictionary:
	# {"can_equip", "can_unequip", "reason", "other_slot"}: what the two
	# buttons may do for this slot and selection (the rules re-check it).
	var result := {"can_equip": false, "can_unequip": false, "reason": &"", "other_slot": -1}
	var slots: Array = loadout.get("slots", [])
	if index < 0 or index >= slots.size() or bool((slots[index] as Dictionary).get("locked", true)):
		result.reason = &"slot_locked"
		return result
	var blocked := StringName(loadout.get("block_reason", &""))
	var current := slot_passive(loadout, index)
	result.can_unequip = blocked == &"" and current != PassiveCatalog.NONE
	if blocked != &"":
		result.reason = blocked
	elif passive_id == PassiveCatalog.NONE or not PassiveCatalog.has(passive_id):
		result.reason = &"no_selection"
	elif not is_owned(loadout, passive_id):
		result.reason = &"not_owned"
	elif current == passive_id:
		result.reason = &"unchanged"
	elif equipped_slot(loadout, passive_id) >= 0:
		result.reason = &"already_equipped"
		result.other_slot = equipped_slot(loadout, passive_id)
	else:
		result.can_equip = true
	return result


# ------------------------------------------------------------------ render --

func render() -> void:
	if box == null or character_id == &"" or slot_index < 0:
		return
	var current := slot_passive(view, slot_index)
	var character_name := _character_name(character_id)
	head_icon.texture = IconArt.texture(PassiveCatalog.icon_id(current) if current != PassiveCatalog.NONE else &"passive_slots")
	title_label.text = LocText.tr_format("Choose a passive for slot {slot}", {"slot": slot_index + 1})
	if current == PassiveCatalog.NONE:
		subtitle_label.text = LocText.tr_format("{character}: slot {slot} is empty", {"character": character_name,
			"slot": slot_index + 1})
	else:
		subtitle_label.text = LocText.tr_format("{character}: slot {slot} holds {passive}", {"character": character_name,
			"slot": slot_index + 1, "passive": LocText.translate(PassiveCatalog.display_name(current))})
	_render_filters()
	_render_cards()
	_render_detail()
	_render_actions()
	_link_focus()
	_layout.call_deferred()


func _render_filters() -> void:
	for index in range(filter_buttons.size()):
		var target := filter_ids[index]
		var button := filter_buttons[index]
		var label := LocText.translate("All") if target == FILTER_ALL \
			else LocText.translate(PassiveCatalog.category_name(target))
		button.text = LocText.tr_format("{filter} ({count})", {"filter": label,
			"count": PassiveCatalog.in_category(target).size()})
		var active := target == filter
		button.add_theme_stylebox_override("normal", Style.box(accent if active else BRONZE,
			SELECTED_FILL if active else Color(0.15, 0.11, 0.08), 2))
		button.add_theme_color_override("font_color", GOLD if active else INK)
		button.add_theme_stylebox_override("focus", Style.box(accent, Color(0, 0, 0, 0), 3))
		button.tooltip_text = button.text


func _render_cards() -> void:
	var shown := PassiveCatalog.in_category(filter)
	for passive_id in PassiveCatalog.ids():
		var button: Button = card_buttons[passive_id]
		button.visible = shown.has(passive_id)
		var state := card_state(view, slot_index, passive_id)
		var name_label: Label = card_names[passive_id]
		var state_label: Label = card_states[passive_id]
		var icon: TextureRect = card_icons[passive_id]
		name_label.text = card_name(passive_id)
		state_label.text = state_text(view, slot_index, passive_id)
		name_label.add_theme_color_override("font_color", MUTED if state == STATE_LOCKED else INK)
		state_label.add_theme_color_override("font_color", _state_color(state))
		icon.modulate = LOCKED_TINT if state == STATE_LOCKED else Color.WHITE
		var chosen := passive_id == selected
		button.add_theme_stylebox_override("normal", Style.box(accent if chosen else (BRONZE if state != STATE_LOCKED else BRONZE_DIM),
			SELECTED_FILL if chosen else CARD_FILL, 3 if chosen else 2))
		button.add_theme_stylebox_override("hover", Style.box(GOLD, SELECTED_FILL if chosen else Color(0.18, 0.13, 0.09), 2))
		button.add_theme_stylebox_override("pressed", Style.box(GOLD, SELECTED_FILL, 3))
		button.add_theme_stylebox_override("hover_pressed", Style.box(GOLD, SELECTED_FILL, 3))
		button.add_theme_stylebox_override("focus", Style.box(accent, Color(0, 0, 0, 0), 3))
		button.tooltip_text = "%s\n%s" % [name_label.text, state_label.text]
	empty_label.visible = shown.is_empty()
	empty_label.text = LocText.translate("No passives in this category yet. More passives will follow in later updates.")


static func card_name(passive_id: StringName) -> String:
	# The translated card name; a cardless trait is marked as one.
	var shown := LocText.translate(PassiveCatalog.display_name(passive_id))
	return LocText.tr_format("{passive} (trait)", {"passive": shown}) if PassiveCatalog.is_trait(passive_id) else shown


static func category_message(passive_id: StringName) -> String:
	# The English detail category line; a trait also names its kind.
	return "Category: {category} (trait)" if PassiveCatalog.is_trait(passive_id) else "Category: {category}"


func state_text(loadout: Dictionary, index: int, passive_id: StringName) -> String:
	match card_state(loadout, index, passive_id):
		STATE_EQUIPPED_HERE:
			return LocText.translate("Equipped in this slot")
		STATE_EQUIPPED_OTHER:
			return LocText.tr_format("Equipped in slot {slot}", {"slot": equipped_slot(loadout, passive_id) + 1})
		STATE_OWNED:
			return LocText.translate("Owned")
	return OriginText.card_locked_text(known_entry(loadout, passive_id))


func _render_detail() -> void:
	for child in ranks_box.get_children():
		ranks_box.remove_child(child)
		child.queue_free()
	var has_selection := selected != PassiveCatalog.NONE and PassiveCatalog.has(selected)
	for item: Control in [detail_category, detail_state, effect_caption, detail_base, ranks_caption, detail_origin]:
		item.visible = has_selection
	detail_icon.texture = IconArt.texture(PassiveCatalog.icon_id(selected) if has_selection else &"passive_slots")
	if not has_selection:
		detail_icon.modulate = LOCKED_TINT
		detail_name.text = LocText.translate("No passive selected")
		# The list already explains the empty category; the detail adds the
		# next step instead of repeating that note.
		detail_description.text = LocText.translate("Choose another category to see available passives.")
		return
	var state := card_state(view, slot_index, selected)
	detail_icon.modulate = LOCKED_TINT if state == STATE_LOCKED else Color.WHITE
	detail_name.text = LocText.translate(PassiveCatalog.display_name(selected))
	detail_category.text = LocText.tr_format(category_message(selected),
		{"category": LocText.translate(PassiveCatalog.category_name(PassiveCatalog.category(selected)))})
	detail_state.text = state_text(view, slot_index, selected)
	detail_state.add_theme_color_override("font_color", _state_color(state))
	detail_description.text = LocText.translate(PassiveCatalog.description(selected))
	effect_caption.text = LocText.translate("Effect")
	detail_base.text = EffectText.base_text(selected)
	# A trait has no card: max_rank 0, so neither caption nor rank rows.
	var upgrades: Dictionary = {"max_rank": 0, "ranks": [], "general": []}
	if not PassiveCatalog.is_trait(selected):
		upgrades = EffectText.upgrade_ranks(selected)
	ranks_caption.text = LocText.tr_format("Level-up ranks in a run (up to {max})", {"max": int(upgrades.get("max_rank", 0))})
	ranks_caption.visible = int(upgrades.get("max_rank", 0)) > 0
	var font_scale := Style.COMPACT_SCALE if compact else 1.0
	for entry: Dictionary in upgrades.get("ranks", []):
		var rank_label := Style.label(15, GOLD, LocText.tr_format("Rank {rank}/{max}",
			{"rank": int(entry.get("rank", 0)), "max": int(upgrades.get("max_rank", 0))}))
		rank_label.name = "Rank%d" % int(entry.get("rank", 0))
		ranks_box.add_child(rank_label)
		for row: Dictionary in entry.get("rows", []):
			ranks_box.add_child(_row_label(row))
	for row: Dictionary in upgrades.get("general", []):
		ranks_box.add_child(_row_label(row))
	Style.apply_font_scale(ranks_box, font_scale)
	var known := known_entry(view, selected)
	if not known.has("origin_character") and not known.has("origin_kind"):
		# A view without origin data: the catalog's character tree origin.
		known = known.duplicate()
		known["origin_character"] = PassiveCatalog.origin_character(selected)
	if state == STATE_LOCKED:
		detail_origin.text = OriginText.locked_detail_text(known, detail_name.text)
		detail_origin.add_theme_color_override("font_color", WARN)
	else:
		detail_origin.text = OriginText.owned_detail_text(known)
		detail_origin.add_theme_color_override("font_color", MUTED)


func _row_label(row: Dictionary) -> Label:
	var label := Style.label(15, TONE_COLORS.get(StringName(row.get("tone", &"neutral")), INK),
		"- " + String(row.get("text", "")))
	label.name = "Row_" + String(row.get("key", "row"))
	return label


func _render_actions() -> void:
	# Read BEFORE sync_disabled: a button that loses its focus mode also
	# loses the focus.
	var focused: Control = get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	var state := action_state(view, slot_index, selected)
	var current := slot_passive(view, slot_index)
	var reason := StringName(state.get("reason", &""))
	equip_button.disabled = not bool(state.get("can_equip", false))
	unequip_button.disabled = not bool(state.get("can_unequip", false))
	if selected != PassiveCatalog.NONE and PassiveCatalog.has(selected):
		equip_button.text = LocText.tr_format("Equip {passive} in slot {slot}", {"slot": slot_index + 1,
			"passive": LocText.translate(PassiveCatalog.display_name(selected))})
	else:
		equip_button.text = LocText.translate("Equip")
	if current != PassiveCatalog.NONE:
		unequip_button.text = LocText.tr_format("Unequip {passive}", {"passive": LocText.translate(PassiveCatalog.display_name(current))})
	else:
		unequip_button.text = LocText.translate("Unequip")
	back_button.text = LocText.translate("Back")
	var text := ""
	if not (_note is String and String(_note).is_empty()):
		text = LocText.render(_note)
	elif reason == &"no_selection" and visible_cards().is_empty():
		# An empty filter has nothing to choose: no impossible instruction
		# (the detail panel points to another category instead).
		text = ""
	elif reason == &"not_owned":
		# Names the selection's real origin (tree, shared skill, achievement).
		text = OriginText.not_owned_reason(known_entry(view, selected))
	elif not bool(state.get("can_equip", false)):
		text = reason_text(reason, int(state.get("other_slot", -1)))
	status_label.text = text
	for button: Button in [back_button, unequip_button, equip_button]:
		button.add_theme_stylebox_override("focus", Style.box(accent, Color(0, 0, 0, 0), 3))
		button.tooltip_text = button.text
	MenuFocus.sync_disabled([unequip_button, equip_button])
	if visible and focused != null and (focused == equip_button or focused == unequip_button) \
			and (focused as Button).disabled:
		# A re-render never leaves focus on a disabled button.
		back_button.grab_focus()


static func reason_text(reason: StringName, other_slot: int) -> String:
	# Why Equip is not possible for the selection ("" when it is).
	match reason:
		&"":
			return ""
		&"no_selection":
			return LocText.translate("Choose a passive from the list first.")
		&"not_owned":
			return LocText.translate("Locked: buy it in its origin tree first. Nothing was changed.")
		&"unchanged":
			return LocText.translate("Already equipped in this slot.")
		&"already_equipped":
			return LocText.tr_format("Already equipped in slot {slot}. A passive can be equipped only once per character.",
				{"slot": other_slot + 1})
		&"slot_locked":
			return LocText.translate("This slot is locked. Nothing was changed.")
		&"read_only":
			return LocText.translate("This progress file is read-only. Nothing can be bought or reset.")
		&"run_active":
			return LocText.translate("Skill trees can only be changed between runs.")
	return LocText.translate("This choice is not available. Nothing was changed.")


# ----------------------------------------------------------------- actions --

func _on_back() -> void:
	if not visible:
		return
	back_presses += 1
	cancelled.emit()


func _on_equip() -> void:
	if not visible or equip_button.disabled:
		return
	if not _armed:
		# The opening press, a held Confirm or a double click: never a change.
		early_presses_ignored += 1
		return
	if not bool(action_state(view, slot_index, selected).get("can_equip", false)):
		return
	equip_requests += 1
	_armed = false
	_opened_at = Time.get_ticks_msec()
	equip_requested.emit(slot_index, selected)


func _on_unequip() -> void:
	if not visible or unequip_button.disabled:
		return
	if not _armed:
		early_presses_ignored += 1
		return
	if not bool(action_state(view, slot_index, selected).get("can_unequip", false)):
		return
	unequip_requests += 1
	_armed = false
	_opened_at = Time.get_ticks_msec()
	equip_requested.emit(slot_index, PassiveCatalog.NONE)


func _on_card_focus(passive_id: StringName) -> void:
	select_passive(passive_id)
	var button: Button = card_buttons[passive_id]
	await get_tree().process_frame
	if is_inside_tree() and is_instance_valid(button) and button.has_focus():
		list_scroll.ensure_control_visible(button)


func _on_card_pressed(passive_id: StringName) -> void:
	select_passive(passive_id)
	GameAudio.play_sfx(&"ui_select")
	# Selecting is a preview; Equip is the next, explicit step.
	if MenuFocus.can_focus(equip_button):
		equip_button.grab_focus()


func _on_filter_pressed(target: StringName) -> void:
	set_filter(target)
	GameAudio.play_sfx(&"ui_select")


func _on_detail_input(event: InputEvent) -> void:
	# The focused detail panel scrolls with Up / Down; at its ends the normal
	# focus neighbours take over.
	var bar := detail_scroll.get_v_scroll_bar()
	if event.is_action_pressed(&"ui_down", true) and detail_scroll.scroll_vertical < int(bar.max_value - bar.page) - 1:
		detail_scroll.scroll_vertical += int(SCROLL_STEP)
		detail_frame.accept_event()
	elif event.is_action_pressed(&"ui_up", true) and detail_scroll.scroll_vertical > 0:
		detail_scroll.scroll_vertical -= int(SCROLL_STEP)
		detail_frame.accept_event()


func _on_detail_focus(active: bool) -> void:
	detail_frame.add_theme_stylebox_override("panel", Style.box(accent if active else BRONZE_DIM, Style.PANEL, 3 if active else 2, 12))


func _on_locale_changed(_locale: String) -> void:
	if visible:
		render()


func _on_progress_changed(_arg: Variant = null) -> void:
	# A change behind the dialog (save retry, respec, another view): show
	# the live state; the selection stays, nothing is changed here.
	if visible:
		refresh(_note)


func _watch_progress(enabled: bool) -> void:
	# Connected only while the dialog is open.
	var progress: Node = GameProgress
	var callable := Callable(self, &"_on_progress_changed")
	for signal_name: StringName in [&"passive_loadout_changed", &"skill_tree_changed", &"shared_progression_changed"]:
		if enabled and not progress.is_connected(signal_name, callable):
			progress.connect(signal_name, callable)
		elif not enabled and progress.is_connected(signal_name, callable):
			progress.disconnect(signal_name, callable)


# ------------------------------------------------------------------- focus --

func _focus_selection() -> void:
	var target: Control = card_buttons.get(selected, null)
	if target == null or not MenuFocus.can_focus(target):
		target = MenuFocus.first_focusable(_visible_card_buttons())
	if target == null:
		target = back_button
	target.grab_focus()


func _pause_host_follow_focus(paused: bool) -> void:
	# The host ScrollContainers stay ancestors of this top_level dialog; with
	# follow_focus they would call ensure_control_visible() for every focused
	# card, which lies inside the inner list_scroll and is reported as obscured
	# (engine error). While the dialog is open only list_scroll follows the
	# focus; the hosts keep their scroll position and get follow_focus back on
	# close / exit. Navigation and focus are never touched here.
	if paused:
		var node := get_parent()
		while node != null:
			var scroll := node as ScrollContainer
			if scroll != null and scroll.follow_focus and not _paused_host_scrolls.has(scroll):
				scroll.follow_focus = false
				_paused_host_scrolls.append(scroll)
			node = node.get_parent()
		return
	for scroll in _paused_host_scrolls:
		if is_instance_valid(scroll):
			scroll.follow_focus = true
	_paused_host_scrolls.clear()


func paused_host_scroll_count() -> int:
	# Diagnostics (tests): host ScrollContainers whose follow_focus is paused.
	return _paused_host_scrolls.size()


func _visible_card_buttons() -> Array:
	var result: Array = []
	for passive_id in visible_cards():
		result.append(card_buttons[passive_id])
	return result


func _link_focus() -> void:
	# Explicit neighbours only (never a jump under the dialog); Tab cycles
	# filters -> cards -> detail -> buttons -> filters.
	var cards := _visible_card_buttons()
	var footer: Array = [back_button, unequip_button, equip_button]
	MenuFocus.link_row(filter_buttons)
	MenuFocus.link_row(footer)
	var active_filter: Control = filter_buttons[maxi(0, filter_ids.find(filter))]
	var chosen: Control = card_buttons.get(selected, null)
	if chosen == null or not MenuFocus.can_focus(chosen):
		chosen = MenuFocus.first_focusable(cards)
	var footer_entry: Control = MenuFocus.first_focusable([equip_button, unequip_button, back_button])
	var list_entry: Control = chosen if chosen != null else footer_entry
	for button: Button in filter_buttons:
		MenuFocus.link_pair(button, SIDE_TOP, button)
		MenuFocus.link_pair(button, SIDE_BOTTOM, list_entry)
	if not cards.is_empty():
		MenuFocus.link_vertical(cards, false, false)
		MenuFocus.link_pair(cards[0], SIDE_TOP, active_filter)
		MenuFocus.link_pair(cards[cards.size() - 1], SIDE_BOTTOM, footer_entry)
		for card: Variant in cards:
			MenuFocus.link_pair(card as Control, SIDE_LEFT, card as Control)
			MenuFocus.link_pair(card as Control, SIDE_RIGHT, detail_frame)
	MenuFocus.link_pair(detail_frame, SIDE_LEFT, list_entry)
	MenuFocus.link_pair(detail_frame, SIDE_RIGHT, detail_frame)
	MenuFocus.link_pair(detail_frame, SIDE_TOP, active_filter)
	MenuFocus.link_pair(detail_frame, SIDE_BOTTOM, footer_entry)
	for button: Variant in footer:
		MenuFocus.link_pair(button as Control, SIDE_TOP, list_entry if list_entry != footer_entry else active_filter)
		MenuFocus.link_pair(button as Control, SIDE_BOTTOM, button as Control)
	# One Tab ring through every focusable control of the dialog.
	var candidates: Array = []
	candidates.append_array(filter_buttons)
	candidates.append_array(cards)
	candidates.append(detail_frame)
	candidates.append_array(footer)
	var ring: Array[Control] = []
	for item: Variant in candidates:
		if MenuFocus.can_focus(item as Control):
			ring.append(item as Control)
	for index in range(ring.size()):
		var item := ring[index]
		item.focus_next = item.get_path_to(ring[(index + 1) % ring.size()])
		item.focus_previous = item.get_path_to(ring[(index - 1 + ring.size()) % ring.size()])


# ------------------------------------------------------------------ layout --

func _apply_compact() -> void:
	compact = Style.is_compact(self)
	Style.apply_font_scale(self, Style.COMPACT_SCALE if compact else 1.0)
	var unit := Style.COMPACT_SCALE if compact else 1.0
	head_icon.custom_minimum_size = Vector2.ONE * roundf(40.0 * unit)
	detail_icon.custom_minimum_size = Vector2.ONE * roundf(64.0 * unit)
	for passive_id: Variant in card_icons:
		(card_icons[passive_id] as Control).custom_minimum_size = Vector2.ONE * roundf(40.0 * unit)
	for button: Button in [back_button, unequip_button, equip_button]:
		button.custom_minimum_size.y = roundf(44.0 * unit)
	for button: Button in filter_buttons:
		button.custom_minimum_size.y = roundf(36.0 * unit)


func _layout() -> void:
	if box == null or not visible:
		return
	if Style.is_compact(self) != compact:
		# The window crossed COMPACT_WINDOW while open: rescale and re-render.
		_apply_compact()
		render()
	var margin := 16.0 if compact else 32.0
	var width := maxf(160.0, minf(size.x - margin * 2.0, 1180.0 if not compact else size.x))
	var height := maxf(160.0, minf(size.y - margin * 2.0, 760.0 if not compact else size.y))
	var vertical := width < 900.0
	body.vertical = vertical
	if vertical:
		list_scroll.custom_minimum_size = Vector2(0, roundf(height * 0.28))
		list_scroll.size_flags_vertical = Control.SIZE_FILL
	else:
		list_scroll.custom_minimum_size = Vector2(clampf(width * 0.36, 280.0, 480.0), 0)
		list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# Never below the content minimum (Control clamps); the regions scroll.
	box.size = Vector2(width, maxf(height, box.get_combined_minimum_size().y))
	box.position = ((size - box.size) * 0.5).floor()
	for passive_id: Variant in card_buttons:
		_fit(card_buttons[passive_id])


func _fit(button: Button) -> void:
	if is_instance_valid(button):
		var row := button.get_node("Content") as Control
		button.custom_minimum_size.y = maxf(56.0, row.get_combined_minimum_size().y + 12.0)


# ------------------------------------------------------------------- build --

func _build_head(column: VBoxContainer) -> void:
	var head := HBoxContainer.new()
	head.name = "Head"
	head.add_theme_constant_override("separation", 12)
	column.add_child(head)
	head_icon = IconArt.icon_rect(&"passive_slots", 40)
	head_icon.name = "HeadIcon"
	head.add_child(head_icon)
	var names := VBoxContainer.new()
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(names)
	title_label = Style.label(22, GOLD)
	title_label.name = "Title"
	names.add_child(title_label)
	subtitle_label = Style.label(15, INK)
	subtitle_label.name = "Subtitle"
	names.add_child(subtitle_label)


func _build_filters(column: VBoxContainer) -> void:
	filter_row = HBoxContainer.new()
	filter_row.name = "Filters"
	filter_row.add_theme_constant_override("separation", 8)
	column.add_child(filter_row)
	var targets: Array[StringName] = [FILTER_ALL]
	targets.append_array(PassiveCatalog.CATEGORIES)
	for target in targets:
		var button := Style.button("", accent, 15)
		button.name = "Filter_" + (String(target) if target != FILTER_ALL else "all")
		button.custom_minimum_size.y = 36
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		button.pressed.connect(_on_filter_pressed.bind(target))
		filter_row.add_child(button)
		filter_buttons.append(button)
		filter_ids.append(target)


func _build_body(column: VBoxContainer) -> void:
	body = BoxContainer.new()
	body.name = "Body"
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 12)
	column.add_child(body)
	list_scroll = ScrollContainer.new()
	list_scroll.name = "ListScroll"
	list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	list_scroll.follow_focus = true
	list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(list_scroll)
	list_box = VBoxContainer.new()
	list_box.name = "List"
	list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_box.add_theme_constant_override("separation", 8)
	list_scroll.add_child(list_box)
	for passive_id in PassiveCatalog.ids():
		_build_card(passive_id)
	empty_label = Style.label(16, MUTED)
	empty_label.name = "EmptyNote"
	list_box.add_child(empty_label)
	detail_frame = PanelContainer.new()
	detail_frame.name = "Detail"
	detail_frame.focus_mode = Control.FOCUS_ALL
	detail_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail_frame.add_theme_stylebox_override("panel", Style.box(BRONZE_DIM, Style.PANEL, 2, 12))
	detail_frame.gui_input.connect(_on_detail_input)
	detail_frame.focus_entered.connect(_on_detail_focus.bind(true))
	detail_frame.focus_exited.connect(_on_detail_focus.bind(false))
	body.add_child(detail_frame)
	detail_scroll = ScrollContainer.new()
	detail_scroll.name = "DetailScroll"
	detail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	detail_frame.add_child(detail_scroll)
	var detail := VBoxContainer.new()
	detail.name = "DetailColumn"
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail.add_theme_constant_override("separation", 8)
	detail_scroll.add_child(detail)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 12)
	detail.add_child(top)
	detail_icon = IconArt.icon_rect(&"passive_slots", 64)
	detail_icon.name = "DetailIcon"
	top.add_child(detail_icon)
	var names := VBoxContainer.new()
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(names)
	detail_name = Style.label(22, GOLD)
	detail_name.name = "DetailName"
	names.add_child(detail_name)
	detail_category = Style.label(15, MUTED)
	detail_category.name = "DetailCategory"
	names.add_child(detail_category)
	detail_state = Style.label(16, INK)
	detail_state.name = "DetailState"
	names.add_child(detail_state)
	detail_description = Style.label(16, INK)
	detail_description.name = "DetailDescription"
	detail.add_child(detail_description)
	effect_caption = Style.label(15, GOLD)
	effect_caption.name = "EffectCaption"
	detail.add_child(effect_caption)
	detail_base = Style.label(15, INK)
	detail_base.name = "DetailBase"
	detail.add_child(detail_base)
	ranks_caption = Style.label(15, GOLD)
	ranks_caption.name = "RanksCaption"
	detail.add_child(ranks_caption)
	ranks_box = VBoxContainer.new()
	ranks_box.name = "Ranks"
	ranks_box.add_theme_constant_override("separation", 4)
	detail.add_child(ranks_box)
	detail_origin = Style.label(15, MUTED)
	detail_origin.name = "DetailOrigin"
	detail.add_child(detail_origin)


func _build_card(passive_id: StringName) -> void:
	var button := Button.new()
	button.name = "Card_" + String(passive_id)
	button.focus_mode = Control.FOCUS_ALL
	button.custom_minimum_size = Vector2(0, 56)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_theme_stylebox_override("disabled", Style.box(BRONZE_DIM, CARD_FILL, 2))
	var row := HBoxContainer.new()
	row.name = "Content"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 10
	row.offset_right = -10
	row.offset_top = 6
	row.offset_bottom = -6
	row.add_theme_constant_override("separation", 10)
	button.add_child(row)
	var icon := IconArt.icon_rect(PassiveCatalog.icon_id(passive_id), 40)
	icon.name = "Icon"
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(icon)
	var texts := VBoxContainer.new()
	texts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	texts.add_theme_constant_override("separation", 2)
	row.add_child(texts)
	var name_label := Style.label(17, INK)
	name_label.name = "Name"
	texts.add_child(name_label)
	var state_label := Style.label(14, MUTED)
	state_label.name = "State"
	texts.add_child(state_label)
	row.minimum_size_changed.connect(_fit.bind(button))
	button.focus_entered.connect(_on_card_focus.bind(passive_id))
	button.pressed.connect(_on_card_pressed.bind(passive_id))
	list_box.add_child(button)
	card_buttons[passive_id] = button
	card_names[passive_id] = name_label
	card_states[passive_id] = state_label
	card_icons[passive_id] = icon


func _action_button(node_name: String, source: String) -> Button:
	var button := Style.button(source, accent, 17)
	button.name = node_name
	button.custom_minimum_size.y = 44
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return button


func _state_color(state: StringName) -> Color:
	match state:
		STATE_EQUIPPED_HERE:
			return GOOD
		STATE_EQUIPPED_OTHER:
			return GOLD
		STATE_OWNED:
			return INK
	return WARN


static func _character_name(shown_character: StringName) -> String:
	for index in range(CHARACTERS.count()):
		var definition := CHARACTERS.get_definition(index)
		if definition.id == shown_character:
			return LocText.translate(definition.display_name)
	return String(shown_character)
