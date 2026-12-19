extends Control

const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
# One card scene is instantiated per catalog entry at runtime. The menu no
# longer depends on hand-placed card nodes, so adding a character to the
# catalog automatically adds its card (the grid wraps after three columns).
const CARD_SCENE := preload("res://scenes/ui/menus/character_card.tscn")
const ARENA_PATH := "res://scenes/run/arena.tscn"
# RUN ENTRY: Play goes through the one loading phase (bounded render
# preparation, docs/ARCHITECTURE.md "Run entry and render preparation"), which then opens ARENA_PATH.
const LOADING_PATH := "res://scenes/ui/menus/run_loading.tscn"
# Back returns to the starting-world selection (menu flow: Title ->
# MapSelection -> CharacterSelect -> RunLoading -> Arena).
const MAP_SELECTION_PATH := "res://scenes/ui/menus/map_selection.tscn"

# Presentation order is independent of persistent gameplay IDs. Keep 1
# meaning Reaper and 2 meaning Scattergunner even though the middle/right
# cards are displayed as Scattergunner, then Desert Reaper. The order and
# the two-line card titles (name, weapon) come from each CharacterDefinition
# (menu_order, card_title).
#
# CONTROLLER AND LANGUAGE
#   - Card texts are message keys from the CharacterDefinition resources.
#     The labels translate them automatically, so a language change
#     refreshes the cards without rebuilding them.
#   - Confirm selects the focused card, Start (the pause button) plays,
#     Back/Escape returns to the starting-world selection (MapSelection),
#     which highlights the confirmed world again. Focus neighbours are rebuilt whenever
#     the grid switches between three columns and the narrow one-column list.
#
# LOCKED CHARACTERS (meta progression; none of the shipped characters is
# locked). GameProgress answers availability by CharacterDefinition.id. A
# locked card is DISABLED, cannot take focus, is skipped by the focus links
# and shows the achievements it still needs. Selecting it and Play are
# refused, and a remembered locked choice falls back to the first available
# character in menu order. The Arena re-checks the same rule at run start.

# Loadout presentation is a separate modal; GameProgress remains the
# authority for every selection and unlock. The main menu keeps one compact
# entry point and status. A modal never starts or leaves a run.
const LoadoutModal := preload("res://scripts/ui/menus/loadout_mastery_modal.gd")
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
@onready var shop_screen: Control = $ShopScreen
var shop_button: Button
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
var ultimate_row: BoxContainer
var ultimate_info: Label
# One compact summary under the Loadout button: the equipped Ultimate, the
# GLOBAL Coin wallet and the selected character's Skill Points.
var wallet_label: Label
var ultimate_buttons: Array[Button] = []
var ultimate_ids: Array[StringName] = []
var ultimate_views: Dictionary = {}
var selected_ultimate: StringName = ULTIMATE_NONE
var _focused_ultimate: StringName = ULTIMATE_NONE
var refused_ultimates: int = 0
var loadout_button: Button
var loadout_modal: Control
var _loadout_return_focus: Control
# CONFIRMED STARTING WORLD. The world is chosen and confirmed in the
# dedicated MapSelection screen before this one; here it is only SUMMARISED,
# never chosen again:
#   world_summary  one read-only "World: <world>" label in the action row
#                  (left of Back, which returns to MapSelection to change it).
#                  A session world that is not a registered starting world
#                  (forged, stale, removed or empty) reads "No valid world is
#                  selected. Go back to choose one." instead; it is NEVER
#                  replaced by another world.
#   world_label    the actionable refusal reason (RunEntryPolicy message). It
#                  is hidden while the confirmed world can start and appears
#                  when Play is refused, or at once when the session world
#                  cannot start. Every future world's unlock explanation
#                  stays in MapSelection and the Progress screen.
# Neither label is focusable, so keyboard/controller navigation is unchanged.
# The rules are central: Play re-checks the session world with
# GameProgress.check_run_entry (refused, never substituted) and the Arena
# checks it again at run entry against the world it actually serves.
const RunEntryPolicy := preload("res://scripts/progression/unlocks/run_entry_policy.gd")
# The world whose Survive 15 Min finale is the hunter (BossEventRules).
const BOSS_RULES := preload("res://data/run/standard_boss_rules.tres")
var world_label: Label
var world_summary: Label
var world_refusal: StringName = &""
# SKILL TREES (docs/ARCHITECTURE.md "Skill trees"): a focusable "Skill Tree"
# button right of Loadout opens the Skill Tree dialog (all three characters,
# purchases and the free respec through GameProgress). No extra gameplay
# input or rebinding: the existing menu controls reach the button. While the
# dialog is open, Back closes its top layer only, and Start/Play, Back to the
# title and the Loadout shortcut are swallowed. Closing it restores the
# opener's focus and re-validates the Ultimate selection (a respec that
# removed a bought, equipped Ultimate leaves No Ultimate selected).
const SkillTreeModal := preload("res://scripts/ui/menus/skill_tree_modal.gd")
# PASSIVES (docs/ARCHITECTURE.md "Passives"): the summary under Loadout names
# the passives a run started now would equip; the Loadout dialog and the
# Skill Tree's "Passive Loadout" page both edit them (summary refreshed).
const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
var skill_tree_button: Button
var skill_tree_modal: Control
var _skill_tree_return_focus: Control
# CHARACTER STATS (docs/ARCHITECTURE.md "Character base stats"): one
# compact stat label per card (gameplay ID -> Label) and the plain stat view
# it shows (GameProgress.get_character_stat_view: the values a run started
# now would freeze). The card's tooltip holds the full explanation.
const StatText := preload("res://scripts/ui/menus/character_stat_text.gd")
var stats_labels: Dictionary = {}
var stat_views: Dictionary = {}
# CONTENT-AWARE CARD HEIGHT (stat summaries must never clip): a CharacterCard is a Button whose
# anchored MarginContainer/VBox content (artwork, wrapped name / strength +
# weakness / stat summary / lock text) does NOT raise the Button's minimum
# size. After every content or width change the card's minimum HEIGHT becomes
# the content's real combined minimum (wrapped at the card's CURRENT width),
# never below the scene's own floor (character_card.tscn, 310 px). Width is
# never touched, nothing is hidden or shrunk, and the height is recomputed
# from scratch every pass, so a shorter text (another locale, a respec)
# returns the card to its floor instead of keeping a stale taller height.
# Passes are coalesced into ONE deferred call and bounded per frame, so a
# resize can never feed back into a layout loop; they never move focus.
const CARD_FIT_PASSES_PER_FRAME := 4
var _card_floor_heights: Dictionary = {}
var _card_fit_queued := false
var _card_fit_frame := -1
var _card_fit_passes := 0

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
		# CHARACTER STATS: the card's compact HP / m/s / Armour / Luck
		# summary (effective with this character's permanent purchases, base in
		# brackets when different), placed right after the strength/weakness
		# text. Rendered by _render_stats (locale changes, Skill Tree purchases).
		var stats_label := Label.new()
		stats_label.name = "StatsLabel"
		stats_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		stats_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		stats_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		stats_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stats_label.add_theme_font_size_override("font_size", 14)
		stats_label.add_theme_color_override("font_color", INFO_COLOR)
		style_label.add_sibling(stats_label)
		stats_labels[character] = stats_label
		card.button_group = group
		card.pressed.connect(_on_card_pressed.bind(character))
		card.focus_entered.connect(_reveal_card.bind(card))
		cards.append(card)
		card_by_id[character] = card
		# Card height: content-aware height. The scene's minimum height is the floor;
		# a content minimum change (wrapping, text, locale) or a card resize
		# (column switch, window size) queues one coalesced re-fit.
		_card_floor_heights[card] = card.custom_minimum_size.y
		(card.get_node("MarginContainer") as Control).minimum_size_changed.connect(_queue_card_fit)
		card.resized.connect(_queue_card_fit)
		if not GameProgress.is_character_available(definition.id):
			_lock_card(card, contents, character)
	_render_stats()
	# State the run goal of the chosen mode under the heading.
	var instructions := get_node_or_null("MarginContainer/VBoxContainer/Instructions") as Label
	if instructions != null:
		instructions.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		# The Desert Dunes (the hunter's world) fight the Dune Abomination; the
		# only other starting world, the Necropolis, fights its own regular boss,
		# the Gravekeeper (MapDefinition.regular_boss). Whole sentences per case.
		var keeper_world: bool = RunSession.selected_map_id != &"" and RunSession.selected_map_id != BOSS_RULES.hunter_map_id
		if RunSession.selected_mode == RunSession.Mode.SURVIVAL and keeper_world:
			instructions.text = LocText.mark("gravekeeper.choose_weapon_survive_timed_events")
		elif RunSession.selected_mode == RunSession.Mode.SURVIVAL:
			instructions.text = LocText.mark("character.choose_weapon_survive_timed_events")
		elif RunSession.selected_mode == RunSession.Mode.SURVIVAL_15 and keeper_world:
			# A world without the hunter: its regular boss is the finale
			# (BossDirector REGULAR FINALE).
			instructions.text = LocText.mark("gravekeeper.choose_weapon_survive_fifteen_minutes")
		elif RunSession.selected_mode == RunSession.Mode.SURVIVAL_15:
			instructions.text = LocText.mark("pursuer.choose_weapon_survive_fifteen_minutes")
		else:
			instructions.text = LocText.mark("character.choose_weapon_shape_your_run_boss")
	selected_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_build_ultimate_panel()
	_build_world_label()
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
	prompt_bar.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("prompt.choose")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("prompt.select")],
		[GameInput.PROMPT_LOADOUT, LocText.mark("skill.loadout")], [GameInput.PAUSE_ACTION, LocText.mark("prompt.play")],
		[GameInput.PROMPT_BACK, LocText.mark("prompt.back")]])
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

func _input(event: InputEvent) -> void:
	if shop_screen.visible:
		return
	if leaving or event.is_echo():
		return
	# Menu-only shortcut: fixed M / west face button, independent of gameplay
	# reload/rebinding. Consume BEFORE GUI so X cannot activate a focused card.
	var shortcut: bool = (event is InputEventKey and event.is_pressed()
		and (event.physical_keycode == KEY_M or event.keycode == KEY_M)) \
		or (event is InputEventJoypadButton and event.is_pressed() and event.button_index == JOY_BUTTON_X)
	if skill_tree_modal != null and skill_tree_modal.visible:
		if event.is_action_pressed(&"ui_cancel"):
			get_viewport().set_input_as_handled()
			skill_tree_modal.call("handle_cancel")
		elif event.is_action_pressed(GameInput.PAUSE_ACTION) or shortcut:
			# Start cannot bypass the dialog; the Loadout shortcut waits.
			get_viewport().set_input_as_handled()
		return
	if loadout_modal.visible and bool(loadout_modal.call("is_passive_selecting")):
		# The passive selection dialog is the top layer: Back cancels only it
		# (it normally consumes Back itself first); M / Start never bypass it.
		if event.is_action_pressed(&"ui_cancel"):
			get_viewport().set_input_as_handled()
			loadout_modal.call("cancel_passive_selection")
		elif event.is_action_pressed(GameInput.PAUSE_ACTION) or shortcut:
			get_viewport().set_input_as_handled()
		return
	if loadout_modal.visible:
		if event.is_action_pressed(&"ui_cancel") or shortcut:
			get_viewport().set_input_as_handled()
			_close_loadout()
		elif event.is_action_pressed(GameInput.PAUSE_ACTION):
			# Start cannot bypass a dialog; only Done/Back close it.
			get_viewport().set_input_as_handled()
	elif shortcut:
		get_viewport().set_input_as_handled()
		_open_loadout()

func _unhandled_input(event: InputEvent) -> void:
	if shop_screen.visible:
		return
	# Back/Escape returns to the title; Start (pause action) plays. GUI
	# controls get the event first, so an open popup is never bypassed.
	if leaving or loadout_modal.visible or _skill_tree_open() or event.is_echo():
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
	return GameProgress.equipped_portrait(definition)

func _update_columns() -> void:
	# On narrow windows use a scrollable vertical list. Header and action
	# buttons remain outside the ScrollContainer, so Play is always reachable.
	# canvas_items stretch keeps a virtual 1280-wide canvas even when the
	# real window is narrower. Use physical window width for this decision.
	cards_grid.columns = 3 if get_window().size.x >= 1000 else 1
	_link_focus()
	if not cards.is_empty():
		_reveal_card(_card_for_id(selected_id))
	# Card height: the card width (and so the wrapping) may change with the columns.
	_queue_card_fit()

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
	MenuFocus.link_pair(loadout_button, SIDE_TOP, selected_card)
	MenuFocus.link_pair(loadout_button, SIDE_BOTTOM, play_button)
	MenuFocus.link_pair(loadout_button, SIDE_LEFT, loadout_button)
	MenuFocus.link_pair(loadout_button, SIDE_RIGHT, skill_tree_button)
	MenuFocus.link_pair(skill_tree_button, SIDE_TOP, selected_card)
	MenuFocus.link_pair(skill_tree_button, SIDE_BOTTOM, play_button)
	MenuFocus.link_pair(skill_tree_button, SIDE_LEFT, loadout_button)
	MenuFocus.link_pair(skill_tree_button, SIDE_RIGHT, shop_button)
	MenuFocus.link_pair(shop_button, SIDE_LEFT, skill_tree_button)
	MenuFocus.link_pair(shop_button, SIDE_TOP, selected_card)
	MenuFocus.link_pair(shop_button, SIDE_BOTTOM, play_button)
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
	label.text = LocText.tr_format("progress.locked_requires_requirements", {"requirements": ", ".join(names)})
	_queue_card_fit()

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
	selected_label.text = LocText.tr_format("character.selected_character_weapon", {
		"character": LocText.msg(definition.display_name),
		"weapon": LocText.msg(definition.weapon.display_name if definition.weapon != null else ""),
	})

func _on_locale_changed(_locale: String) -> void:
	_render_selected_label()
	for character: int in lock_labels:
		_render_lock(character)
	_render_ultimates()
	_render_world()
	_render_stats()

# ------------------------------------------------------- character stats --

func _render_stats() -> void:
	# Character stats: every card's stat summary from the CURRENT profile (re-read after
	# a Skill Tree purchase / respec and on a language change). Locked cards
	# show their stats too (the profile is public information).
	for character: int in stats_labels:
		var label: Label = stats_labels[character]
		var definition := CHARACTERS.get_definition(character)
		var stats: Dictionary = GameProgress.get_character_stat_view(definition.id)
		stat_views[character] = stats
		label.text = "\n".join(StatText.compact_lines(stats))
		_card_for_id(character).tooltip_text = StatText.tooltip(stats)
	# Card height: initial render, locale change, purchase and respec all land here.
	_queue_card_fit()

func _queue_card_fit() -> void:
	# Coalesces every trigger of one frame into ONE deferred pass (never
	# re-entrant inside a container sort). Ignored during teardown.
	if _card_fit_queued or not is_inside_tree() or is_queued_for_deletion():
		return
	_card_fit_queued = true
	_fit_cards.call_deferred()

func _fit_cards() -> void:
	_card_fit_queued = false
	if not is_inside_tree() or is_queued_for_deletion() or cards.is_empty():
		return
	# Bounded: at most CARD_FIT_PASSES_PER_FRAME passes per process frame; any
	# further request waits for the next frame (no min-size feedback loop).
	var frame := Engine.get_process_frames()
	if frame != _card_fit_frame:
		_card_fit_frame = frame
		_card_fit_passes = 0
	_card_fit_passes += 1
	if _card_fit_passes > CARD_FIT_PASSES_PER_FRAME:
		_card_fit_queued = true
		get_tree().process_frame.connect(_fit_cards, CONNECT_ONE_SHOT)
		return
	var changed := false
	for card in cards:
		changed = _fit_card(card) or changed
	if changed:
		_reveal_focused_card()

func _fit_card(card: Button) -> bool:
	# The card's minimum height = max(scene floor, the content's real combined
	# minimum at the card's CURRENT width). Returns whether it changed.
	if not is_instance_valid(card) or not card.is_inside_tree():
		return false
	var content := card.get_node_or_null("MarginContainer") as Control
	if content == null or content.size.x < 1.0:
		# Not laid out yet: its first resize queues the real measurement.
		return false
	# Wrapped labels cache their minimum height for their previous width; drop
	# the caches so the measurement uses the current wrapping and text.
	for label: Node in content.find_children("*", "Label", true, false):
		(label as Control).update_minimum_size()
	var floor_height := float(_card_floor_heights.get(card, card.custom_minimum_size.y))
	var target := maxf(floor_height, ceilf(content.get_combined_minimum_size().y))
	if absf(card.custom_minimum_size.y - target) < 1.0:
		return false
	card.custom_minimum_size = Vector2(card.custom_minimum_size.x, target)
	return true

func _reveal_focused_card() -> void:
	# After a height change keep a FOCUSED card scrolled into view. Never moves
	# focus, and does nothing while a dialog is open or Play / Back has focus.
	if leaving or _skill_tree_open() or (loadout_modal != null and loadout_modal.visible):
		return
	var focused := get_viewport().gui_get_focus_owner()
	if focused is Button and cards.has(focused as Button):
		_reveal_card(focused as Control)

func card_floor_height(character: int) -> float:
	# The scene's minimum card height (tests and accessibility helpers).
	return float(_card_floor_heights.get(_card_for_id(character), 0.0))

func stat_lines(character: int) -> PackedStringArray:
	# The rendered card lines (tests and accessibility helpers).
	var label: Label = stats_labels.get(clampi(character, 0, CHARACTERS.count() - 1), null)
	return PackedStringArray() if label == null else label.text.split("\n")

# --------------------------------------------------------- starting world --

func _build_world_label() -> void:
	# The session world is the one confirmed in MapSelection. It is read,
	# summarised and validated here, but never rewritten: a world that cannot
	# start (stale / forged / future / removed) stays selected, its refusal
	# reason is shown at once and Play refuses it; Back leads to MapSelection.
	world_summary = Label.new()
	world_summary.name = "WorldSummary"
	world_summary.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	world_summary.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	world_summary.mouse_filter = Control.MOUSE_FILTER_IGNORE
	world_summary.focus_mode = Control.FOCUS_NONE
	world_summary.add_theme_font_size_override("font_size", 18)
	var actions := back_button.get_parent()
	actions.add_child(world_summary)
	actions.move_child(world_summary, back_button.get_index())
	var entry: Dictionary = GameProgress.check_run_entry(RunSession.selected_map_id)
	if not bool(entry.get("ok", false)):
		world_refusal = StringName(entry.get("reason", RunEntryPolicy.UNKNOWN))
	world_label = Label.new()
	world_label.name = "WorldStatus"
	world_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	world_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	world_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	world_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	world_label.focus_mode = Control.FOCUS_NONE
	world_label.add_theme_font_size_override("font_size", 14)
	world_label.add_theme_color_override("font_color", INFO_COLOR)
	world_label.visible = false
	ultimate_panel.add_sibling(world_label)
	_render_world()

func world_status_lines() -> PackedStringArray:
	# The rendered refusal lines (tests and accessibility helpers). A world
	# that can start shows NOTHING here (no future-world unlock explanation);
	# only the actionable reason why the session world cannot start.
	var lines := PackedStringArray()
	if world_refusal != &"":
		lines.append(LocText.translate(RunEntryPolicy.message_for(world_refusal)))
	return lines

func world_summary_text() -> String:
	# "World: <world>" for a registered starting world (startable or not; a
	# refused one is explained by world_label), otherwise a request to go back.
	for view: Dictionary in GameProgress.get_starting_map_views():
		if StringName(view["id"]) == RunSession.selected_map_id:
			return LocText.tr_format("pursuer.world_world", {"world": LocText.translate(String(view["name"]))})
	return LocText.translate(LocText.mark("world_select.no_valid_world_is_selected"))

func _render_world() -> void:
	if world_label == null:
		return
	var lines := world_status_lines()
	world_label.text = "\n".join(lines)
	# Hidden (and so taking no layout space) unless there is feedback.
	world_label.visible = not lines.is_empty()
	if world_summary != null:
		world_summary.text = world_summary_text()
		world_summary.add_theme_color_override("font_color", LOCKED_COLOR if world_refusal != &"" else INFO_COLOR)

# ------------------------------------------------------- ultimate loadout --

func _build_ultimate_panel() -> void:
	ultimate_panel = PanelContainer.new()
	ultimate_panel.name = "LoadoutSummary"
	selected_label.add_sibling(ultimate_panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 4)
	ultimate_panel.add_child(column)
	var actions := HBoxContainer.new()
	actions.name = "LoadoutActions"
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", 12)
	column.add_child(actions)
	loadout_button = Button.new()
	loadout_button.text = LocText.mark("skill.loadout")
	loadout_button.custom_minimum_size.y = 40
	loadout_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	loadout_button.pressed.connect(_open_loadout)
	actions.add_child(loadout_button)
	skill_tree_button = Button.new()
	skill_tree_button.name = "SkillTreeButton"
	skill_tree_button.text = LocText.mark("skill_tree.skill_tree")
	skill_tree_button.custom_minimum_size.y = 40
	skill_tree_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	skill_tree_button.pressed.connect(_open_skill_tree)
	actions.add_child(skill_tree_button)
	shop_button = Button.new()
	shop_button.text = LocText.mark("shop.appearance")
	shop_button.custom_minimum_size.y = 40
	actions.add_child(shop_button)
	shop_button.pressed.connect(_open_shop)
	shop_screen.connect(&"closed", _close_shop)
	wallet_label = Label.new()
	wallet_label.name = "WalletSummary"
	wallet_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	wallet_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	wallet_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	wallet_label.add_theme_font_size_override("font_size", 14)
	column.add_child(wallet_label)
	loadout_modal = LoadoutModal.new()
	add_child(loadout_modal)
	loadout_modal.option_selected.connect(_on_ultimate_pressed)
	loadout_modal.closed.connect(_close_loadout)
	loadout_modal.passives_changed.connect(func(_character_id: StringName) -> void: _render_ultimates())
	ultimate_heading = loadout_modal.heading
	ultimate_row = loadout_modal.option_column
	ultimate_info = loadout_modal.wallet_label
	skill_tree_modal = SkillTreeModal.new()
	add_child(skill_tree_modal)
	skill_tree_modal.closed.connect(_close_skill_tree)
	skill_tree_modal.tree_changed.connect(_on_skill_tree_changed)

func _skill_tree_open() -> bool:
	return skill_tree_modal != null and skill_tree_modal.visible

func _open_shop() -> void:
	if leaving or loadout_modal.visible or _skill_tree_open():
		return
	MenuFocus.set_branch_focus($MarginContainer, false)
	shop_screen.move_to_front()
	shop_screen.call("present", selected_id)
	GameAudio.play_sfx(&"ui_select")


func _close_shop() -> void:
	# The shop allows changing outfits for any hero, not just selected_id.
	for index in card_by_id.size():
		var portrait := card_by_id[index].get_node("MarginContainer/VBoxContainer/PortraitFrame/Portrait") as TextureRect
		portrait.texture = _portrait_for(index, CHARACTERS.get_definition(index))
	MenuFocus.set_branch_focus($MarginContainer, true)
	_render_ultimates()
	_link_focus()
	shop_button.grab_focus()


func _open_skill_tree() -> void:
	if leaving or loadout_modal.visible or _skill_tree_open():
		return
	_skill_tree_return_focus = get_viewport().gui_get_focus_owner()
	MenuFocus.set_branch_focus($MarginContainer, false)
	skill_tree_modal.call("open_for", CHARACTERS.get_definition(selected_id).id)
	GameAudio.play_sfx(&"ui_select")

func _close_skill_tree() -> void:
	if not _skill_tree_open():
		return
	skill_tree_modal.hide()
	MenuFocus.set_branch_focus($MarginContainer, true)
	# A respec may have removed a bought, equipped Ultimate: re-validate.
	_rebuild_ultimates()
	_render_stats()
	_link_focus()
	if is_instance_valid(_skill_tree_return_focus) and MenuFocus.can_focus(_skill_tree_return_focus):
		_skill_tree_return_focus.grab_focus()
	else:
		skill_tree_button.grab_focus()
	GameAudio.play_sfx(&"ui_back")

func _on_skill_tree_changed(_character_id: StringName) -> void:
	# Keep the summary line truthful behind the dialog (selection included);
	# Character stats: the cards' stat previews follow purchases / respecs at once.
	_rebuild_ultimates()
	_render_stats()

func _open_loadout() -> void:
	if leaving or loadout_modal.visible or _skill_tree_open():
		return
	_loadout_return_focus = get_viewport().gui_get_focus_owner()
	MenuFocus.set_branch_focus($MarginContainer, false)
	loadout_modal.show()
	_render_ultimates()
	loadout_modal.call("focus_selection")
	GameAudio.play_sfx(&"ui_select")

func _close_loadout() -> void:
	if not loadout_modal.visible:
		return
	loadout_modal.hide()
	MenuFocus.set_branch_focus($MarginContainer, true)
	_link_focus()
	if is_instance_valid(_loadout_return_focus) and MenuFocus.can_focus(_loadout_return_focus):
		_loadout_return_focus.grab_focus()
	else:
		loadout_button.grab_focus()
	GameAudio.play_sfx(&"ui_back")

func _rebuild_ultimates() -> void:
	ultimate_ids.clear()
	ultimate_views.clear()
	var definition := CHARACTERS.get_definition(selected_id)
	ultimate_ids.append(ULTIMATE_NONE)
	for view: Dictionary in GameProgress.get_ultimate_views(definition.id):
		ultimate_ids.append(StringName(view["id"]))
		ultimate_views[StringName(view["id"])] = view
	selected_ultimate = GameProgress.resolve_ultimate(definition.id, RunSession.get_ultimate(selected_id))
	RunSession.set_ultimate(selected_id, selected_ultimate)
	_focused_ultimate = selected_ultimate
	_render_ultimates()

func is_ultimate_locked(ultimate_id: StringName) -> bool:
	if ultimate_id == ULTIMATE_NONE:
		return false
	var view: Dictionary = ultimate_views.get(ultimate_id, {})
	return not bool(view.get("unlocked", false))

func _ultimate_focus_target() -> Control:
	return loadout_button

func _on_ultimate_pressed(ultimate_id: StringName) -> void:
	if leaving:
		return
	var definition := CHARACTERS.get_definition(selected_id)
	var resolved := GameProgress.resolve_ultimate(definition.id, ultimate_id)
	if ultimate_id != ULTIMATE_NONE and resolved != ultimate_id:
		# Locked (or invalid): refused; the previous choice stays pressed.
		refused_ultimates += 1
		GameAudio.play_sfx(&"ui_back")
		_render_ultimates()
		return
	GameAudio.play_sfx(&"ui_select")
	selected_ultimate = resolved
	RunSession.set_ultimate(selected_id, selected_ultimate)
	_render_ultimates()
	_link_focus()

func select_ultimate(ultimate_id: StringName) -> bool:
	# Same boundary as a press (tests and accessibility helpers).
	var index := ultimate_ids.find(ultimate_id)
	if index < 0:
		return false
	_on_ultimate_pressed(ultimate_id)
	return selected_ultimate == ultimate_id

func _render_ultimates() -> void:
	if loadout_modal == null:
		return
	var definition := CHARACTERS.get_definition(selected_id)
	var wallet: Dictionary = GameProgress.get_wallet_view(definition.id)
	var data: Array = []
	for id in ultimate_ids:
		var title := _ultimate_name(id)
		if is_ultimate_locked(id):
			title = LocText.tr_format("skill.name_locked", {"name": title})
		var detail := LocText.translate("skill.play_this_run_without_ultimate")
		if id != ULTIMATE_NONE:
			detail = LocText.translate(UltimateCatalog.description(id))
			if is_ultimate_locked(id):
				var view: Dictionary = ultimate_views.get(id, {})
				detail = LocText.tr_format("skill.locked_hint", {"hint": LocText.render(view.get("hint", ""))})
		var tooltip := detail
		if id != ULTIMATE_NONE and is_ultimate_locked(id):
			tooltip += "\n" + LocText.translate(UltimateCatalog.description(id))
		data.append({"id": id, "title": title, "detail": detail, "tooltip": tooltip, "reward_name": _ultimate_name(id),
			"unlocked": id == ULTIMATE_NONE or not is_ultimate_locked(id)})
	loadout_modal.call("configure", LocText.translate(definition.display_name), data, wallet, selected_ultimate)
	loadout_modal.call("configure_passives", definition.id)
	ultimate_buttons.assign(loadout_modal.option_buttons)
	wallet_label.text = LocText.tr_format("skill.ultimate_coins_coins_skill_points",
		{"ultimate": _ultimate_name(selected_ultimate), "coins": int(wallet.coins), "points": int(wallet.points)}) \
		+ "\n" + passive_summary(definition.id)

func passive_summary(character_id: StringName) -> String:
	# Passives: what a run started now would equip (never the live run).
	var names := PackedStringArray()
	for passive_id: StringName in GameProgress.get_run_passives(character_id):
		names.append(LocText.translate(PassiveCatalog.display_name(passive_id)))
	if names.is_empty():
		return LocText.translate("shared.passives_none_equipped")
	return LocText.tr_format("shared.passives_passives", {"passives": ", ".join(names)})

func _ultimate_name(ultimate_id: StringName) -> String:
	if ultimate_id == ULTIMATE_NONE:
		return LocText.translate("skill.no_ultimate")
	return LocText.translate(UltimateCatalog.display_name(ultimate_id))

func _ultimate_info_text(ultimate_id: StringName) -> String:
	if ultimate_id == ULTIMATE_NONE:
		return LocText.translate("skill.play_this_run_without_ultimate")
	var view: Dictionary = ultimate_views.get(ultimate_id, {})
	var description := LocText.translate(UltimateCatalog.description(ultimate_id))
	if is_ultimate_locked(ultimate_id):
		return LocText.tr_format("skill.locked_hint", {"hint": LocText.render(view.get("hint", ""))}) + "\n" + description
	var status := LocText.translate("skill.equipped") if ultimate_id == selected_ultimate \
		else LocText.translate("skill.unlocked_select_to_equip")
	return status + "\n" + description

func _card_for_id(character: int) -> Button:
	# Translate gameplay identity into its UI card rather than silently
	# changing save/session meanings when a designer rearranges the cards.
	return card_by_id[clampi(character, 0, card_by_id.size() - 1)]

func _play() -> void:
	if leaving or loadout_modal.visible or _skill_tree_open():
		return
	# Selection boundary: a locked character can never start a run here.
	if is_locked(selected_id) or not GameProgress.is_character_available(CHARACTERS.get_definition(selected_id).id):
		refused_plays += 1
		GameAudio.play_sfx(&"ui_back")
		return
	# Starting world boundary (RunEntryPolicy): a locked, unknown or
	# in-development world never starts and is never substituted here.
	var entry: Dictionary = GameProgress.check_run_entry(RunSession.selected_map_id)
	if not bool(entry.get("ok", false)):
		refused_plays += 1
		world_refusal = StringName(entry.get("reason", &""))
		_render_world()
		GameAudio.play_sfx(&"ui_back")
		return
	world_refusal = &""
	# The Ultimate request is re-validated at this boundary (and again, and
	# frozen, by the Arena at run start).
	selected_ultimate = GameProgress.resolve_ultimate(CHARACTERS.get_definition(selected_id).id, selected_ultimate)
	RunSession.set_ultimate(selected_id, selected_ultimate)
	GameAudio.play_sfx(&"ui_start")
	_change_scene(LOADING_PATH)

func _back() -> void:
	# Back to the starting-world selection. The character, the Ultimate
	# requests and the confirmed world stay in RunSession.
	if leaving or loadout_modal.visible or _skill_tree_open():
		return
	GameAudio.play_sfx(&"ui_back")
	_change_scene(MAP_SELECTION_PATH)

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
	skill_tree_button.disabled = true
	var error := get_tree().change_scene_to_file(path)
	if error != OK:
		leaving = false
		play_button.disabled = false
		back_button.disabled = false
		skill_tree_button.disabled = false
		for index in range(cards.size()):
			cards[index].disabled = lock_labels.has(_id_at(index))
		for option in ultimate_buttons:
			option.disabled = false
		play_button.grab_focus()
		push_error("Could not change selection scene. Error: %s" % error)
