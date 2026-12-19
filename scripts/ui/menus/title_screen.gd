extends Control

# Play opens the dedicated starting-world screen (MapSelection); the menu
# flow is Title -> MapSelection -> CharacterSelect -> RunLoading -> Arena.
# res:// refers to the root folder of the Godot project.
# const prevents this value from being reassigned while the game runs.
const MAP_SELECTION_PATH := "res://scenes/ui/menus/map_selection.tscn"
# Optional developer fixture (excluded from exports; loaded only by path).
const DEBUG_ARENA_PATH := "res://scenes/debug/debug_arena.tscn"

# Horizontal gap in pixels between a focused button and the side indicators.
const INDICATOR_PADDING := 12.0
# Distance in pixels and half-cycle duration for the inward bounce animation.
const INDICATOR_BOUNCE_OFFSET := 7.0
const INDICATOR_BOUNCE_DURATION := 0.38

# ENTRY FOCUS. Every (re)entry of the Title (fresh start, Back from the world
# selection, the end of a run) focuses Start. Until the containers have sorted,
# every menu control sits at the Title's origin with its minimum size, so a
# pointer resting there "hovers" one of them and Godot sends mouse_entered
# without any mouse movement. Hover therefore moves the focus only after a
# real pointer motion on the settled layout, and once the layout has settled
# (ENTRY_SETTLE_FRAMES process frames) Start is focused again unless the
# player already pressed something or moved the pointer.
const ENTRY_SETTLE_FRAMES := 2

# Closing is asynchronous so the final UI cue and music fade can finish.
# This guard prevents repeated clicks from scheduling several quit timers.
var quitting := false

# Cache the menu buttons once their nodes are available in the scene tree.
# @onready delays these assignments until just before _ready() runs.
# Each $ expression follows a node path relative to this TitleScreen node.
# These paths must match the names and hierarchy in title_screen.tscn.
@onready var start_button: Button = $MarginContainer/VBoxContainer/MenuButtons/NewGameButton
@onready var options_button: Button = $MarginContainer/VBoxContainer/MenuButtons/OptionsButton
@onready var quit_button: Button = $MarginContainer/VBoxContainer/MenuButtons/QuitButton
@onready var audio_options: Control = $AudioOptions
# Read-only meta-progression view (achievements and content availability).
@onready var shop_button: Button = $MarginContainer/VBoxContainer/MenuButtons/ShopButton
@onready var shop_screen: Control = $ShopScreen
@onready var progress_button: Button = $MarginContainer/VBoxContainer/MenuButtons/ProgressButton
@onready var progress_screen: Control = $ProgressScreen
@onready var menu_root: Control = $MarginContainer
@onready var navigation_hint: Label = $MarginContainer/VBoxContainer/NavigationHint

# Side indicators flanking whichever menu control currently holds focus.
@onready var indicator_left: TextureRect = $IndicatorLeft
@onready var indicator_right: TextureRect = $IndicatorRight

# OptionButton is a dropdown. Its item IDs match RunSession.Mode values,
# so menu order can change without changing the meaning of a saved choice.
@onready var mode_selector: OptionButton = $MarginContainer/VBoxContainer/MenuButtons/ModeRow/ModeSelector

# Device-aware hint row replacing the fixed "Arrow keys" text.
var prompt_bar: PromptBar
var _indicator_tween: Tween

# ENTRY FOCUS state (see above); diagnostics only outside this script.
var _entry_frames_left := ENTRY_SETTLE_FRAMES
var _entry_settled := false
var _entry_input_seen := false
var _pointer_moved := false


const RUN_ENTRY_POLICY := preload("res://scripts/progression/unlocks/run_entry_policy.gd")
var entry_notice: Label


func _show_entry_refusal() -> void:
	# A run the Arena's entry gate refused (a forged/stale world selection,
	# see RunEntryPolicy) is reported here once, visibly; nothing was played.
	if RunSession.last_entry_refusal == &"":
		return
	var source: String = RUN_ENTRY_POLICY.message_for(RunSession.last_entry_refusal)
	RunSession.last_entry_refusal = &""
	entry_notice = Label.new()
	entry_notice.name = "EntryNotice"
	entry_notice.text = source
	entry_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	entry_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	entry_notice.add_theme_color_override("font_color", Color(1.0, 0.62, 0.42))
	prompt_bar.add_sibling(entry_notice)


func _ready() -> void:
	# Runtime gate and a dynamic path keep release exports independent of the
	# optional developer scenes. There is deliberately no debug menu button.
	if OS.is_debug_build() and not RunSession.debug_cli_consumed and OS.get_cmdline_user_args().has("--debug-arena"):
		RunSession.debug_cli_consumed = true
		get_tree().change_scene_to_file.call_deferred(DEBUG_ARENA_PATH)
		return
	# Build the mode choices once. Restore the previous selection when
	# returning from the arena; a fresh game process defaults to Endless.
	# select() expects an item index, while get_item_index() resolves an ID.
	# Item texts are English SOURCE messages; Godot translates
	# them at display, so get_item_text() keeps returning the stable source.
	mode_selector.clear()
	mode_selector.add_item(LocText.mark("title.endless"), RunSession.Mode.ENDLESS)
	# Timed Survival (RunModePolicy): its own authored timeline (Runner ring,
	# optional Cursed Obelisk, Vulture wave) and the world's regular boss as the
	# finale at 5:00 (the Dune Abomination, the Necropolis Gravekeeper); only
	# the genuine finale kill wins (never the timer alone). No Endless optional
	# events; director pacing clock at 2x.
	mode_selector.add_item(LocText.mark("title.survive_5_min"), RunSession.Mode.SURVIVAL)
	# Survive 15 Min (APPENDED mode id 2; RunModePolicy SURVIVAL_15): its own
	# list timeline, two midbosses of the world's regular boss and the
	# Gravebound Pursuer finale at 15:00 (the regular boss on a world without
	# the hunter: the Gravekeeper); only the genuine finale kill wins.
	mode_selector.add_item(LocText.mark("pursuer.survive_15_min"), RunSession.Mode.SURVIVAL_15)
	# Keep the mode labels short and leave their hover tooltips empty.
	# The Survival rules still belong to the arena; this is presentation only.
	mode_selector.select(mode_selector.get_item_index(RunSession.selected_mode))
	# Godot calls _ready() after this node and its children are ready.
	# Connect each button's pressed signal to the corresponding method.
	# Connecting a signal registers the method for later; it does not
	# execute that method immediately.
	start_button.pressed.connect(_start_game)
	quit_button.pressed.connect(_quit_game)

	options_button.pressed.connect(_open_options)
	audio_options.closed.connect(_close_options)
	# DELETE SAVEGAME exists ONLY on the Title's Options > Controls page: the
	# shared Options scene never shows it unless its owner enables it (the
	# Pause menu never does). A deletion resets the session's menu choices,
	# so the mode dropdown is re-synced from RunSession afterwards.
	audio_options.call(&"enable_profile_erase")
	GameProgress.progress_erased.connect(_on_progress_erased)
	progress_button.pressed.connect(_open_progress)
	shop_button.pressed.connect(_open_shop)
	shop_screen.connect(&"closed", _close_shop)
	progress_screen.connect(&"closed", _close_progress)
	# Left/Right cycles the mode without opening the popup.
	mode_selector.gui_input.connect(_cycle_mode)
	_connect_focus_indicators()
	_link_focus()
	prompt_bar = PromptBar.new()
	prompt_bar.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("prompt.navigate")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("prompt.select")]])
	navigation_hint.add_sibling(prompt_bar)
	navigation_hint.hide()
	_show_entry_refusal()

	# Give the Start button keyboard focus when the title screen opens.
	# This lets the player activate it immediately with ui_accept
	# and navigate between focusable buttons using the UI actions.
	start_button.grab_focus()
	# Re-check Start once the containers have sorted (see ENTRY FOCUS).
	get_tree().process_frame.connect(_on_entry_frame)

	# Audio: GameAudio is an autoload, so it outlives this scene. Returning
	# from a run cuts any leftover result stinger, then (re)starts the title
	# theme. play_music() is idempotent, so coming back from the character
	# selection keeps the already-running loop instead of restarting it.
	# UI blips are connected after grab_focus() above; programmatic focus
	# never makes a sound, only mouse hover and navigation keys do.
	GameAudio.stop_gameplay_sfx()
	GameAudio.play_music(&"title")
	GameAudio.connect_ui_sounds(self)
	# select() above does not emit item_selected, so connecting afterwards
	# means only a real dropdown choice by the player plays the click.
	mode_selector.item_selected.connect(_on_mode_selected)


func _connect_focus_indicators() -> void:
	# Hide indicators until the first focus event resolves after layout.
	indicator_left.hide()
	indicator_right.hide()
	for control: Control in [mode_selector, start_button, progress_button, shop_button, options_button, quit_button]:
		control.focus_entered.connect(_move_indicators_to.bind(control))
		control.mouse_entered.connect(_on_control_hovered.bind(control))


func _exit_tree() -> void:
	var tree := get_tree()
	if tree != null and tree.process_frame.is_connected(_on_entry_frame):
		tree.process_frame.disconnect(_on_entry_frame)
	if GameProgress.progress_erased.is_connected(_on_progress_erased):
		GameProgress.progress_erased.disconnect(_on_progress_erased)


func _on_progress_erased() -> void:
	mode_selector.select(mode_selector.get_item_index(RunSession.selected_mode))


func _input(event: InputEvent) -> void:
	# Observed only, never consumed. A real pointer motion (a synthetic cursor
	# refresh has no relative movement) enables hover focus; any fresh press
	# means the player is already choosing, so entry focus is left alone.
	if event is InputEventMouseMotion:
		if (event as InputEventMouseMotion).relative != Vector2.ZERO:
			_pointer_moved = true
			_entry_input_seen = true
	elif event.is_pressed() and not event.is_echo():
		_entry_input_seen = true


func _on_control_hovered(control: Control) -> void:
	# Mouse hover still moves the focus (and the indicators) as before, but
	# never from a pre-layout rect under a resting pointer (see ENTRY FOCUS).
	if quitting or not _entry_settled or not _pointer_moved:
		return
	if MenuFocus.can_focus(control) and not control.has_focus():
		control.grab_focus()


func _on_entry_frame() -> void:
	_entry_frames_left -= 1
	if _entry_frames_left > 0:
		return
	get_tree().process_frame.disconnect(_on_entry_frame)
	_entry_settled = true
	_restore_entry_focus()


func _restore_entry_focus() -> void:
	# Start keeps (or regains) the focus unless the player already acted or a
	# modal / the quit sequence owns the screen.
	if quitting or _entry_input_seen or audio_options.visible or progress_screen.visible or shop_screen.visible:
		return
	if MenuFocus.can_focus(start_button) and not start_button.has_focus():
		start_button.grab_focus()


func _move_indicators_to(target: Control) -> void:
	# Defer one frame so container rects are settled on initial scene entry.
	await get_tree().process_frame
	if not is_instance_valid(target) or not target.has_focus():
		return
	if _indicator_tween and _indicator_tween.is_valid():
		_indicator_tween.kill()

	var rect: Rect2 = target.get_global_rect()
	var left_base_x: float = rect.position.x - indicator_left.size.x - INDICATOR_PADDING
	var right_base_x: float = rect.end.x + INDICATOR_PADDING
	var center_y_left: float = rect.position.y + (rect.size.y - indicator_left.size.y) * 0.5
	var center_y_right: float = rect.position.y + (rect.size.y - indicator_right.size.y) * 0.5

	indicator_left.global_position = Vector2(left_base_x, center_y_left)
	indicator_right.global_position = Vector2(right_base_x, center_y_right)
	indicator_left.show()
	indicator_right.show()

	# Subtle inward bounce loop toward the focused control.
	_indicator_tween = create_tween().set_loops()
	_indicator_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_indicator_tween.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_indicator_tween.tween_method(
		func(offset: float) -> void:
			indicator_left.global_position.x = left_base_x + offset
			indicator_right.global_position.x = right_base_x - offset,
		0.0,
		INDICATOR_BOUNCE_OFFSET,
		INDICATOR_BOUNCE_DURATION
	)
	_indicator_tween.tween_method(
		func(offset: float) -> void:
			indicator_left.global_position.x = left_base_x + offset
			indicator_right.global_position.x = right_base_x - offset,
		INDICATOR_BOUNCE_OFFSET,
		0.0,
		INDICATOR_BOUNCE_DURATION
	)


func _set_indicators_visible(visible_state: bool) -> void:
	if not visible_state and _indicator_tween and _indicator_tween.is_valid():
		_indicator_tween.kill()
	indicator_left.visible = visible_state
	indicator_right.visible = visible_state


func _link_focus() -> void:
	# Explicit wrap-around order (mode -> start -> progress -> shop -> options ->
	# quit), so the D-pad and arrows never depend on geometric guesses.
	MenuFocus.link_vertical([mode_selector, start_button, progress_button, shop_button, options_button, quit_button])


func _cycle_mode(event: InputEvent) -> void:
	if quitting or mode_selector.disabled or not mode_selector.has_focus():
		return
	var step := 0
	if event.is_action_pressed(&"ui_left", true):
		step = -1
	elif event.is_action_pressed(&"ui_right", true):
		step = 1
	if step == 0:
		return
	mode_selector.accept_event()
	mode_selector.select(wrapi(mode_selector.selected + step, 0, mode_selector.item_count))
	_on_mode_selected(mode_selector.selected)


func _open_options() -> void:
	if quitting:
		return
	# Disable the underlying menu for both keyboard and mouse interaction.
	# The fullscreen overlay also blocks clicks outside its centered panel.
	# The menu behind also becomes unfocusable, so a controller
	# cannot navigate out of the modal into these disabled buttons.
	_set_menu_enabled(false)
	GameAudio.play_sfx(&"ui_select")
	audio_options.present()


func _close_options() -> void:
	_set_menu_enabled(true)
	options_button.grab_focus()


func _open_shop() -> void:
	if quitting:
		return
	_set_menu_enabled(false)
	GameAudio.play_sfx(&"ui_select")
	shop_screen.call(&"present", RunSession.selected_character)


func _close_shop() -> void:
	_set_menu_enabled(true)
	shop_button.grab_focus()


func _open_progress() -> void:
	# Same modal rules as Options: the menu behind is disabled and cannot
	# take focus; Back closes only the Progress screen.
	if quitting:
		return
	_set_menu_enabled(false)
	GameAudio.play_sfx(&"ui_select")
	progress_screen.call(&"present")


func _close_progress() -> void:
	_set_menu_enabled(true)
	progress_button.grab_focus()


func _set_menu_enabled(enabled: bool) -> void:
	for button in [start_button, progress_button, shop_button, options_button, quit_button, mode_selector]:
		button.disabled = not enabled
	MenuFocus.set_branch_focus(menu_root, enabled)
	_set_indicators_visible(enabled)
	if enabled:
		_link_focus()


func _on_mode_selected(_index: int) -> void:
	GameAudio.play_sfx(&"ui_select")


func _start_game() -> void:
	# Persist only the selected mode in the autoload before replacing this
	# scene. A new arena creates its own fresh timer, score and difficulty.
	# Restart reads the same mode; Back to Title restores it in the dropdown.
	# Option IDs match RunSession.Mode; explicitly convert the UI's integer.
	# The starting world is NOT chosen here: MapSelection owns that choice
	# and commits RunSession.selected_map_id only on an accepted Confirm.
	RunSession.selected_mode = mode_selector.get_selected_id() as RunSession.Mode
	# The confirm blip is played by the autoload, so it keeps sounding
	# after this scene is freed by the transition below.
	GameAudio.play_sfx(&"ui_confirm")
	# Disable the Start button before requesting the scene change.
	# This prevents repeated activation while Godot replaces the menu.
	start_button.disabled = true
	mode_selector.disabled = true

	# Ask the SceneTree to replace the title screen with the starting-world
	# selection. The returned Error value tells us whether the request
	# succeeded; it does not contain a reference to the newly loaded scene.
	var error := get_tree().change_scene_to_file(MAP_SELECTION_PATH)

	# OK means Godot accepted the scene change successfully.
	# If the request fails, keep the menu usable by enabling Start again.
	# Report the error code in the debugger to help identify the problem.
	if error != OK:
		start_button.disabled = false
		mode_selector.disabled = false
		start_button.grab_focus()
		push_error("Could not open the world selection. Error: %s" % error)


func _quit_game() -> void:
	if quitting:
		return
	quitting = true
	_set_indicators_visible(false)
	start_button.disabled = true
	quit_button.disabled = true
	options_button.disabled = true
	progress_button.disabled = true
	shop_button.disabled = true
	mode_selector.disabled = true
	# Stop old effects, play a short closing cue and fade the loop. Give
	# the audio mixer time to release playback references before shutdown;
	# quitting on the same frame can leave AudioStreamPlaybackWAV warnings.
	GameAudio.stop_all_sfx()
	GameInput.stop_rumble()
	GameAudio.play_sfx(&"ui_back")
	GameAudio.stop_music(0.12)
	await get_tree().create_timer(0.24, true).timeout
	# This closes only the game instance, never the Godot editor.
	get_tree().quit()
