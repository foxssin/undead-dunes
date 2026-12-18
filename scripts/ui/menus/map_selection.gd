extends Control

# ---------------------------------------------------------------------------
# MapSelection: the dedicated starting-world screen of the menu flow
#
#   Title (Play) -> MapSelection -> CharacterSelect -> RunLoading -> Arena
#   CharacterSelect Back -> MapSelection;  MapSelection Back -> Title
#
# DATA (no custom policy)
#   The cards are the registered starting worlds of the progression catalog
#   (ProgressionCatalog.starting_maps) as GameProgress.get_starting_map_views()
#   reports them, in catalog order. Each card's run-entry answer comes from
#   GameProgress.check_run_entry(id) (RunEntryPolicy; the same answer for
#   every mode chosen on the Title); MapSelectionModel only turns both into
#   presentation. The Desert Dunes are ready and available; the Necropolis
#   is ready but locked until "The Hunter Becomes the Hunted" is earned, then
#   playable in Endless, Survive 5 Min and Survive 15 Min. A world whose
#   content is not ready would show its
#   in-development explanation and could never be confirmed. The Sunken
#   Cistern is an in-run area, not a starting world, so it is never offered
#   here.
#
# HIGHLIGHT vs CONFIRM (state ownership)
#   The highlighted card is transient state of THIS screen (highlighted_id).
#   Moving the focus (keyboard, D-pad / stick, Tab) highlights a card and
#   shows its details, even an unavailable one. Browsing never writes
#   RunSession, never starts a run, spends nothing and creates no gameplay
#   node. Only an accepted Confirm (the Confirm button, or Confirm / click on
#   a card) commits RunSession.selected_map_id and opens CharacterSelect.
#   Confirm re-reads the CURRENT progression first and asks the central
#   GameProgress.check_run_entry(); a refused world shows the policy's own
#   reason (no_selection, unknown_world, world_in_development, world_locked,
#   world_not_served, in that order) and nothing
#   changes. A world the screen
#   does not currently offer (an empty or replaced catalog) is refused as
#   unknown_world even where the policy itself has no catalog to check.
#
# INITIAL HIGHLIGHT
#   The remembered RunSession.selected_map_id when it is startable (so a
#   return from CharacterSelect lands on the confirmed world); otherwise the
#   first startable world, WITHOUT committing it, plus a visible notice that
#   the previous world cannot be started. An empty catalog shows its own
#   explanation; Back stays usable.
#
# TRANSITIONS
#   Confirm and Back disable every action before the scene change request,
#   so repeated activation can never request a second transition. A target
#   that is not a loadable PackedScene (empty / missing path) is refused by a
#   preflight before any engine request (a warning, no load error); it and a
#   failed engine request both restore the previous RunSession world,
#   re-enable the controls, restore the focus on the highlighted card and
#   explain the failure.
#   Echoes of a held Confirm are swallowed, so holding Confirm on the Title
#   never passes through this screen by itself.
#
# LIVE UPDATES
#   GameProgress.profile_changed (a grant, a lease or catalog swap) and
#   GameLocale.locale_changed re-read the views and re-render every text,
#   keeping the highlight by id and the focus where it was. Every connection
#   made to an autoload or the viewport is released in _exit_tree.
#
# PRESENTATION
#   Same background, card frame and button sizes as CharacterSelect; the
#   grid shows up to three columns on wide windows and one scrolling column
#   on narrow ones (physical width < 1000 px, as CharacterSelect). Card
#   height follows its wrapped content (never below the scene floor), so long
#   German / Polish / pseudo labels never clip. The prompt bar follows the
#   active device and prompt family. `artwork` optionally assigns a texture
#   per map id to the card's frame; empty frames are the default.
# ---------------------------------------------------------------------------

const Model := preload("res://scripts/ui/menus/map_selection_model.gd")
const RunEntryPolicy := preload("res://scripts/progression/unlocks/run_entry_policy.gd")
const CARD_SCENE := preload("res://scenes/ui/menus/map_card.tscn")
const CHARACTER_SELECT_PATH := "res://scenes/ui/menus/character_select.tscn"
const TITLE_PATH := "res://scenes/ui/menus/title_screen.tscn"

const NAME_COLOR := Color(1.0, 0.83, 0.49)
const STATUS_COLOR := Color(0.85, 0.77, 0.64)
const LOCKED_NAME_COLOR := Color(0.62, 0.55, 0.47)
const WARNING_COLOR := Color(1.0, 0.62, 0.42)
const CARD_FIT_PASSES_PER_FRAME := 4

# Screen-owned notices (Model.NOTICE_* covers the remembered / empty cases).
const NOTICE_REFUSED := &"refused"
const NOTICE_SCENE_FAILED := &"scene_failed"

# Optional card artwork by map id (Inspector). Presentation only.
@export var artwork: Dictionary[StringName, Texture2D] = {}

@onready var cards_grid: GridContainer = $MarginContainer/VBoxContainer/ScrollContainer/CenterContainer/CardsGrid
@onready var scroll: ScrollContainer = $MarginContainer/VBoxContainer/ScrollContainer
@onready var mode_label: Label = $MarginContainer/VBoxContainer/ModeLabel
@onready var detail_panel: PanelContainer = $MarginContainer/VBoxContainer/DetailPanel
@onready var detail_name: Label = $MarginContainer/VBoxContainer/DetailPanel/DetailBox/DetailName
@onready var detail_status: Label = $MarginContainer/VBoxContainer/DetailPanel/DetailBox/DetailStatus
@onready var detail_text: Label = $MarginContainer/VBoxContainer/DetailPanel/DetailBox/DetailText
@onready var notice_label: Label = $MarginContainer/VBoxContainer/Notice
@onready var actions: HBoxContainer = $MarginContainer/VBoxContainer/Actions
@onready var back_button: Button = $MarginContainer/VBoxContainer/Actions/BackButton
@onready var confirm_button: Button = $MarginContainer/VBoxContainer/Actions/ConfirmButton

# Current entries (MapSelectionModel.build_entries) and their cards.
var entries: Array[Dictionary] = []
var cards: Array[Button] = []
var card_by_id: Dictionary = {}
# The transient highlight (never written to RunSession).
var highlighted_id: StringName = &""
var leaving := false
var prompt_bar: PromptBar
# Scene targets; tests point them at a missing path to exercise the failure
# path. Production never changes them.
var character_select_path: String = CHARACTER_SELECT_PATH
var title_path: String = TITLE_PATH

# Diagnostics (tests and accessibility helpers; never read by gameplay).
var confirm_requests: int = 0
var confirms_accepted: int = 0
var refused_confirms: int = 0
var last_refusal: StringName = &""
var scene_requests: int = 0
var failed_scene_changes: int = 0
# Failed changes refused by the PackedScene preflight (a subset of the above;
# no engine request was made for them).
var preflight_refusals: int = 0
var back_requests: int = 0
var refreshes: int = 0

var _notice_kind: StringName = Model.NOTICE_NONE
var _notice_reason: StringName = &""
var _notice_map: StringName = &""
var _refresh_queued := false
var _reveal_target: Control = null
var _card_floor_heights: Dictionary = {}
var _card_fit_queued := false
var _card_fit_frame := -1
var _card_fit_passes := 0


func _ready() -> void:
	entries = _read_entries()
	_build_cards()
	var remembered: StringName = RunSession.selected_map_id
	var initial := Model.initial_index(entries, remembered)
	highlighted_id = StringName(entries[initial]["id"]) if initial >= 0 else &""
	_notice_kind = Model.remembered_notice(entries, remembered)
	confirm_button.pressed.connect(_on_confirm_pressed)
	back_button.pressed.connect(_on_back_pressed)
	prompt_bar = PromptBar.new()
	prompt_bar.name = "PromptBar"
	prompt_bar.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("prompt.choose")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("prompt.select")], [GameInput.PROMPT_BACK, LocText.mark("prompt.back")]])
	actions.add_sibling(prompt_bar)
	get_viewport().size_changed.connect(_update_columns)
	GameLocale.locale_changed.connect(_on_locale_changed)
	GameProgress.profile_changed.connect(_queue_refresh)
	_render_all()
	_update_columns()
	_focus_highlighted()
	# The title loop keeps playing across Title <-> MapSelection <->
	# CharacterSelect (play_music ignores the cue that is already running).
	# UI blips are connected after the initial programmatic focus.
	GameAudio.play_music(&"title")
	GameAudio.connect_ui_sounds(self)


func _exit_tree() -> void:
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)
	if GameProgress.profile_changed.is_connected(_queue_refresh):
		GameProgress.profile_changed.disconnect(_queue_refresh)
	var viewport := get_viewport()
	if viewport != null and viewport.size_changed.is_connected(_update_columns):
		viewport.size_changed.disconnect(_update_columns)
	var tree := get_tree()
	if tree != null:
		if tree.process_frame.is_connected(_on_reveal_frame):
			tree.process_frame.disconnect(_on_reveal_frame)
		if tree.process_frame.is_connected(_fit_cards):
			tree.process_frame.disconnect(_fit_cards)


func _input(event: InputEvent) -> void:
	# A held Confirm (key repeat) from the previous screen must never confirm
	# a world here by itself; only a fresh press does.
	if event.is_echo() and event.is_action(&"ui_accept"):
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if leaving or event.is_echo():
		return
	if event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		go_back()


# ------------------------------------------------------------------ data --

func _read_entries() -> Array[Dictionary]:
	# The CURRENT catalog views plus the central run-entry answer per id.
	var views: Array[Dictionary] = GameProgress.get_starting_map_views()
	var answers := {}
	for view in views:
		var map_id := StringName(view.get("id", &""))
		if not String(map_id).is_empty():
			answers[map_id] = GameProgress.check_run_entry(map_id)
	return Model.build_entries(views, answers)


func entry_for(map_id: StringName) -> Dictionary:
	var index := Model.index_of(entries, map_id)
	return entries[index] if index >= 0 else {}


func entry_ids() -> Array[StringName]:
	return Model.ids_of(entries)


func card_for(map_id: StringName) -> Button:
	return card_by_id.get(map_id, null) as Button


func is_confirm_enabled() -> bool:
	return not confirm_button.disabled


# ----------------------------------------------------------------- cards --

func _build_cards() -> void:
	for card in cards:
		if is_instance_valid(card):
			cards_grid.remove_child(card)
			card.queue_free()
	cards.clear()
	card_by_id.clear()
	_card_floor_heights.clear()
	for entry in entries:
		var map_id: StringName = entry["id"]
		var card := CARD_SCENE.instantiate() as Button
		card.name = String(map_id)
		cards_grid.add_child(card)
		card.pressed.connect(_on_card_pressed.bind(map_id))
		card.focus_entered.connect(_on_card_focused.bind(map_id))
		_card_floor_heights[card] = card.custom_minimum_size.y
		(card.get_node("MarginContainer") as Control).minimum_size_changed.connect(_queue_card_fit)
		card.resized.connect(_queue_card_fit)
		var texture: Texture2D = artwork.get(map_id, null)
		if texture != null:
			(card.get_node("MarginContainer/VBoxContainer/PortraitFrame/Portrait") as TextureRect).texture = texture
		cards.append(card)
		card_by_id[map_id] = card


func _render_cards() -> void:
	for entry in entries:
		var card := card_for(StringName(entry["id"]))
		if card == null:
			continue
		var startable := bool(entry["startable"])
		var name_label := card.get_node("MarginContainer/VBoxContainer/NameLabel") as Label
		var status_label := card.get_node("MarginContainer/VBoxContainer/StatusLabel") as Label
		name_label.text = LocText.translate(String(entry["name"]))
		name_label.add_theme_color_override("font_color", NAME_COLOR if startable else LOCKED_NAME_COLOR)
		status_label.text = LocText.translate(Model.status_source(StringName(entry["state"])))
		status_label.add_theme_color_override("font_color", STATUS_COLOR if startable else WARNING_COLOR)
		card.tooltip_text = "\n".join(Model.detail_lines(entry))
	_queue_card_fit()


func _update_columns() -> void:
	# canvas_items stretch keeps a virtual 1280-wide canvas even when the real
	# window is narrower; the column decision uses the physical window width
	# (the CharacterSelect convention).
	var wide := get_window().size.x >= 1000
	cards_grid.columns = clampi(cards.size(), 1, 3) if wide else 1
	_link_focus()
	_queue_card_fit()
	var card := card_for(highlighted_id)
	if card != null and card.has_focus():
		_reveal(card)


func _link_focus() -> void:
	# Explicit neighbours that follow the CURRENT column count. Every card is
	# focusable (an unavailable world can be highlighted for its details);
	# below the last row comes Confirm when it is enabled, otherwise Back.
	var columns := maxi(1, cards_grid.columns)
	var count := cards.size()
	var below: Control = confirm_button if MenuFocus.can_focus(confirm_button) else back_button
	for index in range(count):
		var card := cards[index]
		var row_start := index - index % columns
		var row_end := mini(count, row_start + columns)
		var left: Control = cards[index - 1] if index - 1 >= row_start else card
		var right: Control = cards[index + 1] if index + 1 < row_end else card
		var up: Control = cards[index - columns] if index - columns >= 0 else card
		var down: Control = cards[index + columns] if index + columns < count else below
		MenuFocus.link_pair(card, SIDE_LEFT, left)
		MenuFocus.link_pair(card, SIDE_RIGHT, right)
		MenuFocus.link_pair(card, SIDE_TOP, up)
		MenuFocus.link_pair(card, SIDE_BOTTOM, down)
		var next: Control = cards[index + 1] if index + 1 < count else below
		var previous: Control = cards[index - 1] if index > 0 else card
		card.focus_next = card.get_path_to(next)
		card.focus_previous = card.get_path_to(previous)
	MenuFocus.link_row([back_button, confirm_button])
	var above: Control = card_for(highlighted_id)
	if above == null and not cards.is_empty():
		above = cards[0]
	for button: Button in [back_button, confirm_button]:
		MenuFocus.link_pair(button, SIDE_TOP, above if above != null else button)
		MenuFocus.link_pair(button, SIDE_BOTTOM, button)


func _focus_highlighted() -> void:
	var card := card_for(highlighted_id)
	if card != null and MenuFocus.can_focus(card):
		card.grab_focus()
		_reveal(card)
	elif MenuFocus.can_focus(back_button):
		back_button.grab_focus()


func _reveal(target: Control) -> void:
	# Scroll a focused card into view after the containers settled (one frame
	# later). One pending connection at most; released in _exit_tree.
	_reveal_target = target
	var tree := get_tree()
	if tree != null and not tree.process_frame.is_connected(_on_reveal_frame):
		tree.process_frame.connect(_on_reveal_frame, CONNECT_ONE_SHOT)


func _on_reveal_frame() -> void:
	var target := _reveal_target
	_reveal_target = null
	if is_inside_tree() and is_instance_valid(target) and target.has_focus():
		scroll.ensure_control_visible(target)


# -------------------------------------------------------------- highlight --

func _on_card_focused(map_id: StringName) -> void:
	if leaving:
		return
	highlight(map_id)


func highlight(map_id: StringName) -> bool:
	# Details only: never commits, never writes RunSession.
	if Model.index_of(entries, map_id) < 0:
		return false
	if map_id != highlighted_id and _notice_kind == NOTICE_REFUSED:
		_set_notice(Model.NOTICE_NONE)
	highlighted_id = map_id
	_render_detail()
	_render_notice()
	_sync_confirm()
	_link_focus()
	var card := card_for(map_id)
	if card != null and card.has_focus():
		_reveal(card)
	return true


# ------------------------------------------------------------- rendering --

func _render_all() -> void:
	_render_mode()
	_render_cards()
	_render_detail()
	_render_notice()
	_sync_confirm()
	_link_focus()


func mode_source() -> String:
	# English source name of the run mode the Title applied.
	if RunSession.selected_mode == RunSession.Mode.SURVIVAL:
		return LocText.mark("title.survive_5_min")
	if RunSession.selected_mode == RunSession.Mode.SURVIVAL_15:
		return LocText.mark("pursuer.survive_15_min")
	return LocText.mark("title.endless")


func _render_mode() -> void:
	mode_label.text = LocText.tr_format("world_select.mode_mode", {"mode": LocText.translate(mode_source())})


func detail_lines() -> PackedStringArray:
	# The rendered detail lines of the highlighted world (tests and
	# accessibility helpers).
	return Model.detail_lines(entry_for(highlighted_id))


func _render_detail() -> void:
	var entry := entry_for(highlighted_id)
	detail_panel.visible = not entry.is_empty()
	if entry.is_empty():
		detail_name.text = ""
		detail_status.text = ""
		detail_text.text = ""
		return
	var startable := bool(entry["startable"])
	detail_name.text = LocText.translate(String(entry["name"]))
	detail_status.text = LocText.translate(Model.status_source(StringName(entry["state"])))
	detail_status.add_theme_color_override("font_color", STATUS_COLOR if startable else WARNING_COLOR)
	detail_text.text = "\n".join(detail_lines())


func notice_text() -> String:
	match _notice_kind:
		NOTICE_REFUSED:
			return LocText.translate(RunEntryPolicy.message_for(_notice_reason))
		NOTICE_SCENE_FAILED:
			return LocText.translate(LocText.mark("world_select.world_selection_could_not_continue"))
	var source := Model.notice_source(_notice_kind)
	return LocText.translate(source) if not source.is_empty() else ""


func notice_kind() -> StringName:
	return _notice_kind


func _set_notice(kind: StringName, reason: StringName = &"", map_id: StringName = &"") -> void:
	_notice_kind = kind
	_notice_reason = reason
	_notice_map = map_id


func _render_notice() -> void:
	var text_value := notice_text()
	notice_label.text = text_value
	notice_label.visible = not text_value.is_empty()


func _sync_confirm() -> void:
	confirm_button.disabled = leaving or not Model.is_startable(entries, highlighted_id)
	MenuFocus.sync_disabled([confirm_button])


# ------------------------------------------------------------ live updates --

func _on_locale_changed(_locale: String) -> void:
	refresh_now()


func _queue_refresh() -> void:
	# Coalesces every progression change of one frame into one re-read.
	if _refresh_queued or not is_inside_tree() or is_queued_for_deletion():
		return
	_refresh_queued = true
	refresh_now.call_deferred()


func refresh_now() -> void:
	# Re-reads the CURRENT views and answers and re-renders everything,
	# keeping the highlight by id and the focus where it was.
	_refresh_queued = false
	if not is_inside_tree() or is_queued_for_deletion() or leaving:
		return
	refreshes += 1
	var focus_owner := get_viewport().gui_get_focus_owner()
	var focused_card_id: StringName = &""
	for map_id: Variant in card_by_id:
		if card_by_id[map_id] == focus_owner:
			focused_card_id = StringName(map_id)
	var next := _read_entries()
	var rebuilt := Model.ids_of(next) != Model.ids_of(entries)
	entries = next
	if rebuilt:
		_build_cards()
		GameAudio.connect_ui_sounds(cards_grid)
	if Model.index_of(entries, highlighted_id) < 0:
		var initial := Model.initial_index(entries, RunSession.selected_map_id)
		highlighted_id = StringName(entries[initial]["id"]) if initial >= 0 else &""
	if entries.is_empty():
		_set_notice(Model.NOTICE_EMPTY)
	elif _notice_kind == Model.NOTICE_EMPTY:
		_set_notice(Model.remembered_notice(entries, RunSession.selected_map_id))
	elif _notice_kind == NOTICE_REFUSED and Model.is_startable(entries, _notice_map):
		_set_notice(Model.NOTICE_NONE)
	_render_all()
	_update_columns()
	if focused_card_id != &"" and card_for(focused_card_id) != null:
		card_for(focused_card_id).grab_focus()
	elif rebuilt or not is_instance_valid(focus_owner) or not MenuFocus.can_focus(focus_owner as Control):
		_focus_highlighted()


# ---------------------------------------------------------------- actions --

func _on_card_pressed(map_id: StringName) -> void:
	# Confirm (or a click) on a card confirms THAT card.
	if leaving:
		return
	highlight(map_id)
	confirm_selection(map_id)


func _on_confirm_pressed() -> void:
	confirm_highlighted()


func _on_back_pressed() -> void:
	go_back()


func confirm_highlighted() -> bool:
	return confirm_selection(highlighted_id)


func confirm_selection(map_id: StringName) -> bool:
	# THE commit boundary of this screen. Never substitutes another world.
	if leaving:
		return false
	confirm_requests += 1
	refresh_now()
	var answer: Dictionary = GameProgress.check_run_entry(map_id)
	var accepted := bool(answer.get("ok", false))
	var reason := StringName(answer.get("reason", RunEntryPolicy.UNKNOWN))
	if accepted and not Model.is_startable(entries, map_id):
		# The policy has no catalog to refuse it with, but this screen does
		# not offer it as a starting world.
		accepted = false
		reason = RunEntryPolicy.UNKNOWN
	if not accepted:
		refused_confirms += 1
		last_refusal = reason
		_set_notice(NOTICE_REFUSED, reason, map_id)
		_render_notice()
		GameAudio.play_sfx(&"ui_back")
		return false
	var previous: StringName = RunSession.selected_map_id
	RunSession.selected_map_id = map_id
	confirms_accepted += 1
	GameAudio.play_sfx(&"ui_confirm")
	if not _change_scene(character_select_path):
		RunSession.selected_map_id = previous
		return false
	return true


func go_back() -> bool:
	if leaving:
		return false
	back_requests += 1
	GameAudio.play_sfx(&"ui_back")
	return _change_scene(title_path)


func _change_scene(path: String) -> bool:
	# Disable every action before the request so a repeated activation can
	# never request a second transition.
	leaving = true
	scene_requests += 1
	_set_controls_enabled(false)
	# Preflight: an empty or missing target (not a loadable PackedScene) is a
	# known, recoverable refusal. It is never handed to change_scene_to_file,
	# so it produces no engine load error; it is reported as a warning and
	# takes the same recovery path as a failed request.
	if not is_loadable_scene(path):
		preflight_refusals += 1
		_recover_from_failed_change()
		push_warning("MapSelection: '%s' is not a loadable scene; staying on the world selection." % path)
		return false
	var error := get_tree().change_scene_to_file(path)
	if error == OK:
		return true
	_recover_from_failed_change()
	push_error("MapSelection: could not change the scene to %s. Error: %s" % [path, error])
	return false


static func is_loadable_scene(path: String) -> bool:
	# ResourceLoader.exists() follows export remaps and UIDs and never logs an
	# error for a missing file; the type hint only accepts scene formats.
	return not path.is_empty() and ResourceLoader.exists(path, "PackedScene")


func _recover_from_failed_change() -> void:
	# The screen stays usable: controls enabled, the highlighted card focused
	# again and the failure explained. The caller restores RunSession.
	failed_scene_changes += 1
	leaving = false
	_set_controls_enabled(true)
	_set_notice(NOTICE_SCENE_FAILED)
	_render_notice()
	_focus_highlighted()


func _set_controls_enabled(enabled: bool) -> void:
	back_button.disabled = not enabled
	for card in cards:
		card.disabled = not enabled
	if enabled:
		_sync_confirm()
		_link_focus()
	else:
		confirm_button.disabled = true


# ------------------------------------------------------------- card height --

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
	# Bounded: at most CARD_FIT_PASSES_PER_FRAME passes per process frame.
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
		var focused := get_viewport().gui_get_focus_owner()
		if focused is Button and cards.has(focused as Button):
			_reveal(focused as Control)


func _fit_card(card: Button) -> bool:
	# Card height = max(scene floor, the content's real combined minimum at
	# the card's CURRENT width). Width is never touched.
	if not is_instance_valid(card) or not card.is_inside_tree():
		return false
	var content := card.get_node_or_null("MarginContainer") as Control
	if content == null or content.size.x < 1.0:
		return false
	for label: Node in content.find_children("*", "Label", true, false):
		(label as Control).update_minimum_size()
	var floor_height := float(_card_floor_heights.get(card, card.custom_minimum_size.y))
	var target := maxf(floor_height, ceilf(content.get_combined_minimum_size().y))
	if absf(card.custom_minimum_size.y - target) < 1.0:
		return false
	card.custom_minimum_size = Vector2(card.custom_minimum_size.x, target)
	return true
