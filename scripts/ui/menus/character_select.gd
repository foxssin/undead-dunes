extends Control

const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
# One card scene is instantiated per catalog entry at runtime. The menu no
# longer depends on hand-placed card nodes, so adding a character to the
# catalog automatically adds its card (the grid wraps after three columns).
const CARD_SCENE := preload("res://scenes/ui/menus/character_card.tscn")
const ARENA_PATH := "res://scenes/run/arena.tscn"
const TITLE_PATH := "res://scenes/ui/menus/title_screen.tscn"

# Presentation order is independent of persistent gameplay IDs. Keep 1
# meaning Reaper and 2 meaning Scattergunner even though the middle/right
# cards are displayed as Scattergunner, then Desert Reaper. The order and
# the two-line card titles (name, weapon) come from each CharacterDefinition
# (menu_order, card_title).
#
# CONTROLLER AND LANGUAGE
#   - Card texts are English SOURCE messages from the CharacterDefinition
#     resources. The labels translate them automatically, so a language
#     change refreshes the cards without rebuilding them.
#   - Confirm selects the focused card, Start (the pause button) plays,
#     Back/Escape returns to the title. Focus neighbours are rebuilt whenever
#     the grid switches between three columns and the narrow one-column list.
#
# LOCKED CHARACTERS (meta progression; none of the shipped characters is
# locked). GameProgress answers availability by CharacterDefinition.id. A
# locked card is DISABLED, cannot take focus, is skipped by the focus links
# and shows the achievements it still needs. Selecting it and Play are
# refused, and a remembered locked choice falls back to the first available
# character in menu order. The Arena re-checks the same rule at run start.

#
# ULTIMATE LOADOUT (scripts/ultimates/; built in code below the selected
# label): one row of toggle buttons for the selected character - "No
# Ultimate" (the default) and its two options in slot order - plus an info
# line (status, description or unlock hint of the FOCUSED option) and the
# character's mastery level. Locked options stay FOCUSABLE so the hint can be
# read, but pressing them is refused (sound only) and they can never become
# the choice; nothing is equipped automatically when it unlocks. The choice
# is a session request (RunSession.set_ultimate) re-validated by
# GameProgress.resolve_ultimate here, at Play and again at run start (the
# Arena freezes it). Focus: cards -> the selected option -> Play/Back; Left/
# Right move along the row. No technical ids or numbers besides the mastery
# level/XP are shown.
const UltimateCatalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const ULTIMATE_NONE := &""
const LOCKED_COLOR := Color(0.62, 0.55, 0.47)
const INFO_COLOR := Color(0.95, 0.88, 0.74)

# Optional card artwork, indexed by gameplay ID (0=Pistol, 1=Scythe,
# 2=Shotgun). Empty entries fall back to CharacterDefinition.portrait, and
# when that is empty too the framed placeholder stays empty. Artists can
# assign these textures in the Inspector without changing gameplay code.
@export var portraits: Array[Texture2D] = []

# Only persistent choices belong to RunSession. This scene does not create
# a live Player or apply upgrades; Play creates a fresh arena afterward.
@onready var cards_grid: GridContainer = $MarginContainer/VBoxContainer/ScrollContainer/CenterContainer/CardsGrid
@onready var scroll: ScrollContainer = $MarginContainer/VBoxContainer/ScrollContainer
@onready var selected_label: Label = $MarginContainer/VBoxContainer/SelectedLabel
@onready var play_button: Button = $MarginContainer/VBoxContainer/Actions/PlayButton
@onready var back_button: Button = $MarginContainer/VBoxContainer/Actions/BackButton
@onready var hint_label: Label = $MarginContainer/VBoxContainer/Hint
# cards is in display order; card_by_id maps gameplay ID -> its card.
var cards: Array[Button] = []
var card_by_id: Array[Button] = []
var selected_id: int = 0
var leaving := false
var prompt_bar: PromptBar
# Gameplay ID -> its lock label, only for locked characters.
var lock_labels: Dictionary = {}
var refused_plays: int = 0
# ULTIMATE LOADOUT widgets (see the header).
var ultimate_panel: PanelContainer
var ultimate_heading: Label
var ultimate_row: HBoxContainer
var ultimate_info: Label
var mastery_label: Label
var ultimate_buttons: Array[Button] = []
var ultimate_ids: Array[StringName] = []
var ultimate_views: Dictionary = {}
var selected_ultimate: StringName = ULTIMATE_NONE
var _focused_ultimate: StringName = ULTIMATE_NONE
var refused_ultimates: int = 0


func _ready() -> void:
	# Toggle buttons share a group so exactly one card stays selected.
	var group := ButtonGroup.new()
	card_by_id.resize(CHARACTERS.count())
	for character in CHARACTERS.get_menu_order():
		var definition := CHARACTERS.get_definition(character)
		var card := CARD_SCENE.instantiate() as Button
		# Name cards after their stable ID to keep the remote tree readable.
		card.name = String(definition.id)
		cards_grid.add_child(card)
		var contents := card.get_node("MarginContainer/VBoxContainer")
		var portrait := _portrait_for(character, definition)
		if portrait != null:
			contents.get_node("PortraitFrame/Portrait").texture = portrait
		# Source messages: translated by the labels at display time.
		var name_label := contents.get_node("NameLabel") as Label
		name_label.text = definition.get_card_title()
		name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		var style_label := contents.get_node("StyleLabel") as Label
		style_label.text = definition.style_text
		style_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		card.button_group = group
		card.pressed.connect(_on_card_pressed.bind(character))
		card.focus_entered.connect(_reveal_card.bind(card))
		cards.append(card)
		card_by_id[character] = card
		if not GameProgress.is_character_available(definition.id):
			_lock_card(card, contents, character)
	# State the run goal of the chosen mode under the heading.
	var instructions := get_node_or_null("MarginContainer/VBoxContainer/Instructions") as Label
	if instructions != null:
		instructions.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		if RunSession.selected_mode == RunSession.Mode.SURVIVAL:
			instructions.text = LocText.mark("Choose a weapon. Survive the timed events, then slay the Dune Abomination that rises at 5:00.")
		else:
			instructions.text = LocText.mark("Choose a weapon. Shape your run. A boss rises every five minutes.")
	selected_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_build_ultimate_panel()
	selected_id = clampi(RunSession.selected_character, 0, CHARACTERS.count() - 1)
	if is_locked(selected_id):
		# A remembered choice that is locked on this profile falls back safely.
		var fallback: int = GameProgress.first_available_character_index()
		selected_id = fallback if fallback >= 0 else selected_id
	_select_character(selected_id)
	_card_for_id(selected_id).grab_focus()
	play_button.pressed.connect(_play)
	back_button.pressed.connect(_back)
	get_viewport().size_changed.connect(_update_columns)
	prompt_bar = PromptBar.new()
	prompt_bar.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("Choose")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("Select")], [GameInput.PAUSE_ACTION, LocText.mark("Play")],
		[GameInput.PROMPT_BACK, LocText.mark("Back")]])
	hint_label.add_sibling(prompt_bar)
	hint_label.hide()
	GameLocale.locale_changed.connect(_on_locale_changed)
	_update_columns()
	# The title theme keeps playing across Title <-> Selection: play_music()
	# ignores a request for the cue that is already running, so it neither
	# restarts nor duplicates. Hover/keyboard-focus blips are connected after
	# the initial grab_focus() calls above, and GameAudio only voices focus
	# changes caused by navigation keys, never programmatic focus.
	GameAudio.play_music(&"title")
	GameAudio.connect_ui_sounds(self)


func _exit_tree() -> void:
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)


func _unhandled_input(event: InputEvent) -> void:
	# Back/Escape returns to the title; Start (pause action) plays. GUI
	# controls get the event first, so an open popup is never bypassed.
	if leaving or event.is_echo():
		return
	if event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		_back()
	elif event.is_action_pressed(GameInput.PAUSE_ACTION):
		get_viewport().set_input_as_handled()
		_play()


func _portrait_for(character: int, definition: CharacterDefinition) -> Texture2D:
	# Scene-level Inspector override first, then the character's own data.
	if character < portraits.size() and portraits[character] != null:
		return portraits[character]
	return definition.portrait


func _update_columns() -> void:
	# On narrow windows use a scrollable vertical list. Header and action
	# buttons remain outside the ScrollContainer, so Play is always reachable.
	# canvas_items stretch keeps a virtual 1280-wide canvas even when the
	# real window is narrower. Use physical window width for this decision.
	cards_grid.columns = 3 if get_window().size.x >= 1000 else 1
	_link_focus()
	if not cards.is_empty():
		_reveal_card(_card_for_id(selected_id))


func _link_focus() -> void:
	# Grid neighbours follow the CURRENT column count: Left/Right inside a row,
	# Up/Down inside a column, the last row leads down to Play, and Play/Back
	# lead back up to the selected card. Nothing wraps into empty space, and
	# locked (disabled) cards are skipped so they can never trap focus.
	var columns := maxi(1, cards_grid.columns)
	var count := cards.size()
	# Below the last card row: the selected Ultimate option, then Play.
	var loadout_target: Control = _ultimate_focus_target()
	var below_cards: Control = loadout_target if loadout_target != null else play_button
	for index in range(count):
		var card := cards[index]
		var row_start := index - index % columns
		var row_end := mini(count, row_start + columns)
		var left_index := _open_step(index, -1, row_start, row_end)
		var right_index := _open_step(index, 1, row_start, row_end)
		var up_index := _open_step(index, -columns, 0, count)
		var down_index := _open_step(index, columns, 0, count)
		var left: Control = cards[left_index] if left_index >= 0 else card
		var right: Control = cards[right_index] if right_index >= 0 else card
		var up: Control = cards[up_index] if up_index >= 0 else card
		var down: Control = cards[down_index] if down_index >= 0 else below_cards
		MenuFocus.link_pair(card, SIDE_LEFT, left)
		MenuFocus.link_pair(card, SIDE_RIGHT, right)
		MenuFocus.link_pair(card, SIDE_TOP, up)
		MenuFocus.link_pair(card, SIDE_BOTTOM, down)
	MenuFocus.link_row([back_button, play_button])
	var selected_card: Button = null
	if not card_by_id.is_empty():
		selected_card = _card_for_id(selected_id)
	# The Ultimate row: Left/Right along the row (no wrap), Up to the selected
	# card, Down to Play.
	for index in range(ultimate_buttons.size()):
		var option := ultimate_buttons[index]
		MenuFocus.link_pair(option, SIDE_LEFT, ultimate_buttons[index - 1] if index > 0 else option)
		MenuFocus.link_pair(option, SIDE_RIGHT, ultimate_buttons[index + 1] if index < ultimate_buttons.size() - 1 else option)
		MenuFocus.link_pair(option, SIDE_TOP, selected_card if selected_card != null else option)
		MenuFocus.link_pair(option, SIDE_BOTTOM, play_button)
	for button: Button in [back_button, play_button]:
		var above: Control = loadout_target if loadout_target != null else selected_card
		MenuFocus.link_pair(button, SIDE_TOP, above if above != null else button)
		MenuFocus.link_pair(button, SIDE_BOTTOM, button)


func _open_step(index: int, delta: int, low: int, high: int) -> int:
	# The next card from `index` in steps of `delta` inside [low, high) that
	# is not locked, or -1.
	var next := index + delta
	while delta != 0 and next >= low and next < high:
		if not lock_labels.has(_id_at(next)):
			return next
		next += delta
	return -1


func _id_at(display_index: int) -> int:
	# Gameplay ID of the card at a display position.
	return card_by_id.find(cards[display_index])


func is_locked(character: int) -> bool:
	return lock_labels.has(clampi(character, 0, CHARACTERS.count() - 1))


func _lock_card(card: Button, contents: Node, character: int) -> void:
	# Enforced, not only dimmed: disabled, unfocusable, refused by Play.
	card.disabled = true
	card.focus_mode = Control.FOCUS_NONE
	var label := Label.new()
	label.name = "LockLabel"
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", 15)
	label.add_theme_color_override("font_color", Color(1.0, 0.62, 0.42))
	contents.add_child(label)
	lock_labels[character] = label
	_render_lock(character)


func _render_lock(character: int) -> void:
	var label: Label = lock_labels.get(character, null)
	if label == null:
		return
	var definition := CHARACTERS.get_definition(character)
	var names := PackedStringArray()
	for source: String in GameProgress.get_missing_requirement_names(UnlockDefinition.TargetKind.CHARACTER, definition.id):
		names.append(LocText.translate(source))
	label.text = LocText.tr_format("Locked. Requires: {requirements}", {"requirements": ", ".join(names)})


func _reveal_card(card: Control) -> void:
	# A resize can change the grid after focus was already assigned. Wait
	# for container layout before scrolling, otherwise an old card rectangle
	# may incorrectly appear visible. Do not steal focus from Play or Back.
	await get_tree().process_frame
	if is_inside_tree() and card.has_focus():
		scroll.ensure_control_visible(card)


func _on_card_pressed(character: int) -> void:
	# Player-initiated selection only. _ready() calls _select_character()
	# directly, so restoring the remembered choice stays silent.
	if is_locked(character):
		return
	GameAudio.play_sfx(&"ui_select")
	_select_character(character)


func _select_character(character: int) -> void:
	if is_locked(character):
		return
	selected_id = character
	RunSession.selected_character = character
	_card_for_id(character).button_pressed = true
	# Keep selection and keyboard focus aligned. The scroll container
	# follows focus when cards form a vertical list on narrow windows.
	_card_for_id(character).grab_focus()
	_render_selected_label()
	_rebuild_ultimates()
	_link_focus()


func _render_selected_label() -> void:
	# Names are translated individually and inserted into one translatable
	# sentence pattern (never glued fragments).
	var definition := CHARACTERS.get_definition(selected_id)
	selected_label.text = LocText.tr_format("Selected: {character} / {weapon}", {
		"character": LocText.msg(definition.display_name),
		"weapon": LocText.msg(definition.weapon.display_name if definition.weapon != null else ""),
	})


func _on_locale_changed(_locale: String) -> void:
	_render_selected_label()
	for character: int in lock_labels:
		_render_lock(character)
	_render_ultimates()


# ------------------------------------------------------- ultimate loadout --

func _build_ultimate_panel() -> void:
	ultimate_panel = PanelContainer.new()
	ultimate_panel.name = "UltimatePanel"
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.06, 0.04, 0.85)
	style.border_color = Color(0.85, 0.6, 0.25, 0.8)
	style.set_border_width_all(2)
	style.set_corner_radius_all(8)
	style.content_margin_left = 14.0
	style.content_margin_right = 14.0
	style.content_margin_top = 8.0
	style.content_margin_bottom = 8.0
	ultimate_panel.add_theme_stylebox_override("panel", style)
	selected_label.add_sibling(ultimate_panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	ultimate_panel.add_child(column)
	ultimate_heading = _loadout_label(18, Color(1.0, 0.83, 0.49))
	column.add_child(ultimate_heading)
	ultimate_row = HBoxContainer.new()
	ultimate_row.name = "UltimateOptions"
	ultimate_row.alignment = BoxContainer.ALIGNMENT_CENTER
	ultimate_row.add_theme_constant_override("separation", 12)
	column.add_child(ultimate_row)
	ultimate_info = _loadout_label(15, INFO_COLOR)
	ultimate_info.custom_minimum_size = Vector2(0, 44)
	column.add_child(ultimate_info)
	mastery_label = _loadout_label(14, Color(0.78, 0.72, 0.6))
	column.add_child(mastery_label)


func _loadout_label(font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label


func _rebuild_ultimates() -> void:
	# The selected character's options (NONE first, then slot order).
	if ultimate_row == null:
		return
	for button in ultimate_buttons:
		ultimate_row.remove_child(button)
		button.queue_free()
	ultimate_buttons.clear()
	ultimate_ids.clear()
	ultimate_views.clear()
	var definition := CHARACTERS.get_definition(selected_id)
	ultimate_ids.append(ULTIMATE_NONE)
	for view: Dictionary in GameProgress.get_ultimate_views(definition.id):
		ultimate_ids.append(StringName(view["id"]))
		ultimate_views[StringName(view["id"])] = view
	# A stale, corrupt, locked or cross-character remembered request becomes
	# NONE here (and is written back as NONE): never an implicit equip.
	selected_ultimate = GameProgress.resolve_ultimate(definition.id, RunSession.get_ultimate(selected_id))
	RunSession.set_ultimate(selected_id, selected_ultimate)
	var group := ButtonGroup.new()
	group.allow_unpress = false
	for ultimate_id in ultimate_ids:
		var button := Button.new()
		button.name = "Ultimate_%s" % (String(ultimate_id) if ultimate_id != ULTIMATE_NONE else "none")
		button.toggle_mode = true
		button.button_group = group
		button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		button.custom_minimum_size = Vector2(170, 40)
		button.add_theme_font_size_override("font_size", 16)
		button.button_pressed = ultimate_id == selected_ultimate
		button.pressed.connect(_on_ultimate_pressed.bind(ultimate_id))
		button.focus_entered.connect(_on_ultimate_focused.bind(ultimate_id))
		button.focus_exited.connect(_on_ultimate_focus_left)
		ultimate_row.add_child(button)
		ultimate_buttons.append(button)
	_focused_ultimate = selected_ultimate
	_render_ultimates()


func is_ultimate_locked(ultimate_id: StringName) -> bool:
	if ultimate_id == ULTIMATE_NONE:
		return false
	var view: Dictionary = ultimate_views.get(ultimate_id, {})
	return not bool(view.get("unlocked", false))


func _ultimate_focus_target() -> Control:
	var index := ultimate_ids.find(selected_ultimate)
	if index < 0 or index >= ultimate_buttons.size():
		return null
	return ultimate_buttons[index]


func _on_ultimate_pressed(ultimate_id: StringName) -> void:
	if leaving:
		return
	var definition := CHARACTERS.get_definition(selected_id)
	var resolved := GameProgress.resolve_ultimate(definition.id, ultimate_id)
	if ultimate_id != ULTIMATE_NONE and resolved != ultimate_id:
		# Locked (or invalid): refused; the previous choice stays pressed.
		refused_ultimates += 1
		GameAudio.play_sfx(&"ui_back")
		_sync_ultimate_buttons()
		_render_ultimates()
		return
	GameAudio.play_sfx(&"ui_select")
	selected_ultimate = resolved
	RunSession.set_ultimate(selected_id, selected_ultimate)
	_sync_ultimate_buttons()
	_render_ultimates()
	_link_focus()


func select_ultimate(ultimate_id: StringName) -> bool:
	# Same boundary as a press (tests and accessibility helpers).
	var index := ultimate_ids.find(ultimate_id)
	if index < 0:
		return false
	_on_ultimate_pressed(ultimate_id)
	return selected_ultimate == ultimate_id


func _sync_ultimate_buttons() -> void:
	for index in range(ultimate_buttons.size()):
		ultimate_buttons[index].set_pressed_no_signal(ultimate_ids[index] == selected_ultimate)


func _on_ultimate_focused(ultimate_id: StringName) -> void:
	_focused_ultimate = ultimate_id
	_render_ultimates()


func _on_ultimate_focus_left() -> void:
	_focused_ultimate = selected_ultimate
	_render_ultimates.call_deferred()


func _render_ultimates() -> void:
	if ultimate_heading == null:
		return
	var definition := CHARACTERS.get_definition(selected_id)
	ultimate_heading.text = LocText.tr_format("Ultimate: {ultimate}", {"ultimate": _ultimate_name(selected_ultimate)})
	for index in range(ultimate_buttons.size()):
		var ultimate_id := ultimate_ids[index]
		var button := ultimate_buttons[index]
		if is_ultimate_locked(ultimate_id):
			button.text = LocText.tr_format("{name} (locked)", {"name": _ultimate_name(ultimate_id)})
			button.add_theme_color_override("font_color", LOCKED_COLOR)
		else:
			button.text = _ultimate_name(ultimate_id)
			button.remove_theme_color_override("font_color")
	var shown := _focused_ultimate if ultimate_ids.has(_focused_ultimate) else selected_ultimate
	ultimate_info.text = _ultimate_info_text(shown)
	var mastery: Dictionary = GameProgress.get_mastery_view(definition.id)
	var level_line := LocText.tr_format("Mastery level {level} / {max}",
		{"level": int(mastery["level"]), "max": int(mastery["max_level"])})
	var xp_line := LocText.tr_format("Mastery XP: {xp} (highest level)", {"xp": int(mastery["xp"])}) \
		if bool(mastery["at_max"]) else LocText.tr_format("Mastery XP: {xp} / {next}",
			{"xp": int(mastery["xp"]), "next": int(mastery["next_threshold"])})
	mastery_label.text = "%s  |  %s" % [level_line, xp_line]


func _ultimate_name(ultimate_id: StringName) -> String:
	if ultimate_id == ULTIMATE_NONE:
		return LocText.translate("No Ultimate")
	return LocText.translate(UltimateCatalog.display_name(ultimate_id))


func _ultimate_info_text(ultimate_id: StringName) -> String:
	if ultimate_id == ULTIMATE_NONE:
		return LocText.translate("Play this run without an Ultimate.")
	var view: Dictionary = ultimate_views.get(ultimate_id, {})
	var description := LocText.translate(UltimateCatalog.description(ultimate_id))
	if is_ultimate_locked(ultimate_id):
		return LocText.tr_format("Locked. {hint}", {"hint": LocText.render(view.get("hint", ""))}) + "\n" + description
	var status := LocText.translate("Equipped") if ultimate_id == selected_ultimate \
		else LocText.translate("Unlocked: select to equip")
	return status + "\n" + description


func _card_for_id(character: int) -> Button:
	# Translate gameplay identity into its UI card rather than silently
	# changing save/session meanings when a designer rearranges the cards.
	return card_by_id[clampi(character, 0, card_by_id.size() - 1)]


func _play() -> void:
	if leaving:
		return
	# Selection boundary: a locked character can never start a run here.
	if is_locked(selected_id) or not GameProgress.is_character_available(CHARACTERS.get_definition(selected_id).id):
		refused_plays += 1
		GameAudio.play_sfx(&"ui_back")
		return
	# The Ultimate request is re-validated at this boundary (and again, and
	# frozen, by the Arena at run start).
	selected_ultimate = GameProgress.resolve_ultimate(CHARACTERS.get_definition(selected_id).id, selected_ultimate)
	RunSession.set_ultimate(selected_id, selected_ultimate)
	GameAudio.play_sfx(&"ui_start")
	_change_scene(ARENA_PATH)


func _back() -> void:
	if leaving:
		return
	GameAudio.play_sfx(&"ui_back")
	_change_scene(TITLE_PATH)


func _change_scene(path: String) -> void:
	# Disable every action during the request to avoid duplicate transitions.
	# Both selected mode and character remain in the autoload across scenes.
	leaving = true
	play_button.disabled = true
	back_button.disabled = true
	for card in cards:
		card.disabled = true
	for option in ultimate_buttons:
		option.disabled = true
	var error := get_tree().change_scene_to_file(path)
	if error != OK:
		leaving = false
		play_button.disabled = false
		back_button.disabled = false
		for index in range(cards.size()):
			cards[index].disabled = lock_labels.has(_id_at(index))
		for option in ultimate_buttons:
			option.disabled = false
		play_button.grab_focus()
		push_error("Could not change selection scene. Error: %s" % error)
