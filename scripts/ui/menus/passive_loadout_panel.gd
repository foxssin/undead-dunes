extends VBoxContainer

# ---------------------------------------------------------------------------
# PassiveLoadoutPanel: the passive equipment slots of ONE character
# (docs/ARCHITECTURE.md "Passives"). Used by the Loadout dialog (M / west face button,
# right column) and by the Skill Tree dialog's "Passive Loadout" page (each
# owns its own instance; both read the same profile). Presentation and
# input only: every change goes through GameProgress.equip_passive (gates:
# read-only profile, active run; accepted-pending-save).
#
#   Slot 1 / 2 / 3  one focusable button per slot (always all three, so the
#                   layout never jumps). A press on an UNLOCKED slot opens
#                   the passive selection dialog (PassiveSelectModal) for
#                   that slot; a press never changes the slot by itself. A
#                   locked slot names its unlock (Shared Passive Slots rank
#                   and cost), opens nothing and changes nothing.
#   Hint            what passives are, that more follow later, and where an
#                   unowned passive is bought (its tree, cost, prerequisite).
#   Result          the last change: saved, accepted-not-saved-yet, or the
#                   refusal reason; nothing is ever equipped automatically.
# SELECTION DIALOG: only its explicit Equip (the selected passive) or Unequip
#   (empty slot) reaches GameProgress.equip_passive, here. Accepted: the
#   dialog closes, focus returns to the slot, the result line reports it.
#   Refused: the dialog stays open and shows the reason on the live state.
#   Back / Escape / controller Back cancel without any change and restore
#   the slot's focus. Hiding the panel (its host closes) or showing another
#   character cancels it too, so it never reappears stale.
# Uses no new gameplay input (menu confirm / pointer only).
# ---------------------------------------------------------------------------

signal loadout_changed(character_id: StringName)

const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const IconArt := preload("res://scripts/ui/menus/skill_icon_art.gd")
const Style := preload("res://scripts/ui/menus/skill_tree_style.gd")
const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const SelectModal := preload("res://scripts/ui/menus/passive_select_modal.gd")
const GOLD := Color(0.9, 0.74, 0.46)
const INK := Color(0.95, 0.88, 0.74)
const GOOD := Color(0.62, 0.92, 0.55)
const WARN := Color(1.0, 0.62, 0.42)
const MUTED := Color(0.66, 0.6, 0.52)
const BRONZE := Color(0.6, 0.42, 0.22)
const TEAL := Color(0.38, 0.96, 0.86)
const SLOT_COUNT := 3

var character_id: StringName = &""
var view: Dictionary = {}
var title_label: Label
var slot_buttons: Array[Button] = []
var slot_icons: Array[TextureRect] = []
var slot_labels: Array[Label] = []
var hint_label: Label
var result_label: Label
var last_result: Dictionary = {}
var select_modal: SelectModal
var _select_slot: int = -1
var _message: Variant = ""
var _tone := INK
# Diagnostics (tests).
var equips_accepted: int = 0
var equips_refused: int = 0
var selections_opened: int = 0
var selections_cancelled: int = 0


func _ready() -> void:
	name = "PassiveLoadout"
	add_theme_constant_override("separation", 6)
	title_label = _label(18, GOLD)
	title_label.name = "PassiveTitle"
	add_child(title_label)
	for index in range(SLOT_COUNT):
		var button := Button.new()
		button.name = "Slot%d" % (index + 1)
		button.custom_minimum_size = Vector2(0, 48)
		button.focus_mode = Control.FOCUS_ALL
		button.add_theme_stylebox_override("normal", _style(BRONZE, Color(0.12, 0.09, 0.07)))
		button.add_theme_stylebox_override("hover", _style(GOLD, Color(0.18, 0.13, 0.09)))
		button.add_theme_stylebox_override("focus", _style(TEAL, Color(0, 0, 0, 0)))
		button.add_theme_stylebox_override("pressed", _style(GOLD, Color(0.22, 0.15, 0.09)))
		button.add_theme_stylebox_override("disabled", _style(Color(0.3, 0.24, 0.18), Color(0.09, 0.07, 0.06)))
		var row := HBoxContainer.new()
		row.name = "Content"
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		row.offset_left = 8
		row.offset_right = -8
		row.offset_top = 4
		row.offset_bottom = -4
		row.add_theme_constant_override("separation", 8)
		button.add_child(row)
		var art := IconArt.icon_rect(&"passive_slots", 32)
		row.add_child(art)
		var label := _label(15, INK)
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(label)
		row.minimum_size_changed.connect(_fit.bind(button))
		button.pressed.connect(_on_slot_pressed.bind(index))
		add_child(button)
		slot_buttons.append(button)
		slot_icons.append(art)
		slot_labels.append(label)
	hint_label = _label(14, MUTED)
	hint_label.name = "PassiveHint"
	add_child(hint_label)
	result_label = _label(14, INK)
	result_label.name = "PassiveResult"
	add_child(result_label)
	MenuFocus.link_vertical(slot_buttons, false, false)
	# Top-level child: drawn above the host, ignored by this container's layout.
	select_modal = SelectModal.new()
	add_child(select_modal)
	select_modal.equip_requested.connect(_on_select_equip)
	select_modal.cancelled.connect(cancel_selection)
	if not GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.connect(_on_locale_changed)


func _exit_tree() -> void:
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)


func _notification(what: int) -> void:
	# The host closed (or this page was left) under an open dialog: cancel
	# it silently so it can never come back stale.
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree() and is_selecting():
		selections_cancelled += 1
		_close_selection(false)


func configure(shown_character: StringName, keep_message: bool = false) -> void:
	if shown_character != character_id and is_selecting():
		selections_cancelled += 1
		_close_selection(false)
	if shown_character != character_id or not keep_message:
		_message = ""
	character_id = shown_character
	render()


func render() -> void:
	if character_id == &"" or title_label == null:
		return
	view = GameProgress.get_passive_loadout_view(character_id)
	var name_text := _character_name(character_id)
	title_label.text = LocText.tr_format("Passive slots of {character}", {"character": name_text})
	var blocked := StringName(view.get("block_reason", &""))
	var slots: Array = view.get("slots", [])
	for index in range(slot_buttons.size()):
		var data: Dictionary = slots[index] if index < slots.size() else {}
		var passive_id := StringName(data.get("passive", &""))
		var locked := bool(data.get("locked", true))
		var label := slot_labels[index]
		if locked:
			label.text = LocText.tr_format("Slot {slot}: locked - unlock it with Passive Slots on the Shared page ({cost} SP)",
				{"slot": index + 1, "cost": int(data.get("unlock_cost", 0))})
			slot_icons[index].texture = IconArt.texture(&"lock")
			label.add_theme_color_override("font_color", MUTED)
		elif passive_id == PassiveCatalog.NONE:
			label.text = LocText.tr_format("Slot {slot}: empty", {"slot": index + 1})
			slot_icons[index].texture = IconArt.texture(&"passive_slots")
			label.add_theme_color_override("font_color", INK)
		else:
			label.text = LocText.tr_format("Slot {slot}: {passive}", {"slot": index + 1,
				"passive": LocText.translate(PassiveCatalog.display_name(passive_id))})
			slot_icons[index].texture = IconArt.texture(PassiveCatalog.icon_id(passive_id))
			label.add_theme_color_override("font_color", TEAL)
		slot_buttons[index].tooltip_text = label.text
		# Locked slots stay focusable (they explain their unlock) but change nothing.
		slot_buttons[index].disabled = blocked != &""
	MenuFocus.sync_disabled(slot_buttons)
	hint_label.text = hint_text()
	result_label.text = LocText.render(_message) if not (_message is String and String(_message).is_empty()) else ""
	result_label.add_theme_color_override("font_color", _tone)
	result_label.visible = not result_label.text.is_empty()


func hint_text() -> String:
	var parts := PackedStringArray()
	parts.append(LocText.translate("Press a slot to choose its passive in a list; only Equip or Unequip changes it. Empty slots are allowed; a passive works on its own and needs no button."))
	# Every passive not owned yet names where it is bought (more
	# than one passive exists, so an owned one never hides the others).
	for raw: Variant in view.get("known", []):
		var known: Dictionary = raw
		if bool(known.get("owned", false)):
			continue
		parts.append(LocText.tr_format("{passive}: buy it in the {character} tree for {cost} SP (needs {node} rank {rank}). Once bought, every character can equip it.",
			{"passive": LocText.translate(String(known.get("name", ""))),
				"character": _character_name(StringName(known.get("origin_character", &""))),
				"cost": int(known.get("cost", 0)), "node": LocText.translate(String(known.get("requires_name", ""))),
				"rank": int(known.get("requires_rank", 1))}))
	parts.append(LocText.translate("More passives will follow in later updates."))
	var blocked := StringName(view.get("block_reason", &""))
	if blocked == &"read_only":
		parts.append(LocText.translate("This progress file is read-only. Nothing can be bought or reset."))
	elif blocked == &"run_active":
		parts.append(LocText.translate("Skill trees can only be changed between runs."))
	return "\n".join(parts)


func open_selection(index: int) -> bool:
	# The same boundary as pressing the slot (tests, accessibility): opens
	# the selection dialog for an unlocked slot; never changes the slot.
	_on_slot_pressed(index)
	return is_selecting() and _select_slot == index


func is_selecting() -> bool:
	return select_modal != null and select_modal.visible and _select_slot >= 0


func selecting_slot() -> int:
	return _select_slot if is_selecting() else -1


func cancel_selection() -> void:
	# Back / Escape / controller Back: nothing changes, the slot gets focus.
	if not is_selecting():
		return
	selections_cancelled += 1
	_close_selection(true)
	GameAudio.play_sfx(&"ui_back")


func _on_slot_pressed(index: int) -> void:
	if is_selecting():
		return
	render()
	var slots: Array = view.get("slots", [])
	if index < 0 or index >= slots.size():
		return
	var data: Dictionary = slots[index]
	if bool(data.get("locked", true)):
		_message = LocText.msg("Slot {slot} is locked. Unlock it with Passive Slots on the Shared page ({cost} SP).",
			{"slot": index + 1, "cost": int(data.get("unlock_cost", 0))})
		_tone = WARN
		equips_refused += 1
		GameAudio.play_sfx(&"ui_back")
		render()
		return
	var blocked := StringName(view.get("block_reason", &""))
	if blocked != &"":
		_message = refusal_message(blocked)
		_tone = WARN
		equips_refused += 1
		GameAudio.play_sfx(&"ui_back")
		render()
		return
	_select_slot = index
	selections_opened += 1
	select_modal.open_for(character_id, index, Style.accent(character_id))
	GameAudio.play_sfx(&"ui_select")


func _on_select_equip(index: int, passive_id: StringName) -> void:
	# The dialog's explicit Equip (passive) / Unequip (&"") of ITS slot.
	if not is_selecting() or index != _select_slot:
		return
	var result: Dictionary = GameProgress.equip_passive(character_id, index, passive_id)
	last_result = result
	if not bool(result.get("ok", false)):
		equips_refused += 1
		var refusal: Variant = refusal_message(StringName(result.get("reason", &"")))
		GameAudio.play_sfx(&"ui_back")
		render()
		# The dialog stays open on the live state and names the reason.
		select_modal.refresh(refusal)
		return
	equips_accepted += 1
	if passive_id == PassiveCatalog.NONE:
		_message = LocText.msg("Slot {slot} is empty now. Changes apply to your next run.", {"slot": index + 1})
	else:
		_message = LocText.msg("{passive} equipped in slot {slot}. Changes apply to your next run.",
			{"passive": LocText.msg(PassiveCatalog.display_name(passive_id)), "slot": index + 1})
	_tone = GOOD
	if not bool(result.get("saved", false)):
		_message = LocText.msg("{message} It could not be saved yet; it is kept for this session and the game will try again.",
			{"message": _message})
		_tone = WARN
	GameAudio.play_sfx(&"ui_select")
	render()
	_close_selection(true)
	loadout_changed.emit(character_id)


func _close_selection(restore_focus: bool) -> void:
	var index := _select_slot
	_select_slot = -1
	if select_modal != null:
		select_modal.close()
	if restore_focus and index >= 0 and index < slot_buttons.size() and MenuFocus.can_focus(slot_buttons[index]):
		slot_buttons[index].grab_focus()


static func refusal_message(reason: StringName) -> Variant:
	match reason:
		&"read_only":
			return LocText.msg("This progress file is read-only. Nothing can be bought or reset.")
		&"run_active":
			return LocText.msg("Skill trees can only be changed between runs.")
		&"not_owned":
			return LocText.msg("You do not own this passive yet. Nothing was changed.")
		&"already_equipped":
			return LocText.msg("This passive is already equipped in another slot. Nothing was changed.")
		&"slot_locked":
			return LocText.msg("This slot is locked. Nothing was changed.")
	return LocText.msg("This choice is not available. Nothing was changed.")


func _on_locale_changed(_locale: String) -> void:
	if is_visible_in_tree():
		render()


func _fit(button: Button) -> void:
	if is_instance_valid(button):
		var row := button.get_node("Content") as Control
		button.custom_minimum_size.y = maxf(48.0, row.get_combined_minimum_size().y + 8.0)


static func _character_name(shown_character: StringName) -> String:
	for index in range(CHARACTERS.count()):
		var definition := CHARACTERS.get_definition(index)
		if definition.id == shown_character:
			return LocText.translate(definition.display_name)
	return String(shown_character)


func _label(font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	Style.remember_font(label, font_size)
	label.add_theme_color_override("font_color", color)
	return label


static func _style(border: Color, fill: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(2)
	style.set_corner_radius_all(0)
	style.anti_aliasing = false
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 4
	style.content_margin_bottom = 4
	return style
