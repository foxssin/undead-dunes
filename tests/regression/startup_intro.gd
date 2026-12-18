extends SceneTree

# Startup Intro regression: the one-time signet shown on black before the
# Title (application main_scene -> title_screen.tscn). Versioned test suite;
# never exported (tests/* is excluded).
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/startup_intro.gd
#
# Real scenes and real input: Input.parse_input_event() for skips (updates
# the engine's held-button state and dispatches through the root viewport),
# Viewport.push_input() only where an event must land inside one specific
# frame (the skip/timeout races). All four persistence leases are taken
# before the first scene, autoloads are fetched from /root, and the real
# input/locale/audio/progress files are compared by SHA-256 at the end.
# Timing is measured in ENGINE time (sum of process deltas), so the suite
# also holds with --fixed-fps. The suite never passes --debug-arena; the
# debug section injects it through the intro's launch_args. Before the first
# scene the root view is set to 1280x720 and every synthetic pointer event
# is parked in the view's bottom-right margin (the Title's buttons grab focus
# on hover, and before the first container sort they all sit at the Title's
# origin, so a top-left park would hover them); the original root/window size
# is restored at the end. Hover and focus changes on the Title are recorded
# and printed as "DIAG ..." lines (control, rect, pointer, timing).
# Prints "SECTION <name>" markers, "SECTION <name> checks=N" totals and
# "STARTUP INTRO checks=N failures=M sections=K/K"; a section below its
# minimum fails as "FAIL: SECTION INCOMPLETE"; exit 1 on any failure.

const INTRO_SCENE := "res://scenes/ui/menus/startup_intro.tscn"
const INTRO_SCRIPT := "res://scripts/ui/menus/startup_intro.gd"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
# The scene the Title's Start opens (menu flow: Title -> MapSelection ->
# CharacterSelect); Back / Escape there returns to the Title.
const SELECT_SCENE := "res://scenes/ui/menus/map_selection.tscn"
const PRESS_FONT := "res://assets/fonts/PressStart2P-Regular.ttf"
const SILK_FONT := "res://assets/fonts/Silkscreen-Regular.ttf"
# Every Return-to-Title owner and the constant it loads.
const RETURN_PATHS := {
	"res://scripts/run/arena.gd": "TITLE_SCENE",
	"res://scripts/ui/menus/map_selection.gd": "TITLE_PATH",
	"res://scripts/ui/menus/game_over.gd": "TITLE_PATH",
	"res://scripts/debug/debug_arena.gd": "TITLE_SCENE",
}
const TITLE_CONTROLS := [
	"MarginContainer/VBoxContainer/GameTitle",
	"MarginContainer/VBoxContainer/Subtitle",
	"MarginContainer/VBoxContainer/MenuButtons/ModeRow/ModeSelector",
	"MarginContainer/VBoxContainer/MenuButtons/NewGameButton",
	"MarginContainer/VBoxContainer/MenuButtons/ProgressButton",
	"MarginContainer/VBoxContainer/MenuButtons/OptionsButton",
	"MarginContainer/VBoxContainer/MenuButtons/QuitButton",
	"IndicatorLeft",
	"IndicatorRight",
]
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const PAD := 7
# Deterministic test view: the project's base size, so logical == physical
# coordinates. Headless runs otherwise start with an undefined window size,
# which can collapse the Title so a menu button lies under the pointer.
const TEST_VIEW := Vector2i(1280, 720)
# Every synthetic pointer event lands here: TEST_VIEW minus (8, 8), inside
# the Title's bottom-right 32x24 margin. Each menu control grabs focus on
# mouse_entered, so the spot must be outside BOTH the final menu AND the
# pre-layout rects: until the containers sort, every menu control sits at the
# Title's origin with at least its minimum size (about 240+ x 48 px), which
# contains a top-left spot such as (8, 8). Only a control wider than 1272 px
# and taller than 712 px at the origin could reach this corner.
const POINTER_PARK := Vector2(1272.0, 712.0)
# The previous parking spot, kept only for the cause diagnostic.
const OLD_POINTER_PARK := Vector2(8.0, 8.0)
const TITLE_MARGIN := Vector2(32.0, 24.0)
const SECTION_MINIMUMS := {"config": 30, "timeout": 20, "keyboard": 20, "mouse": 16, "joypad": 17,
	"ignored": 20, "race": 9, "focus": 6, "debug_route": 10, "lifecycle": 7}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var saved_root_size := Vector2i.ZERO
var saved_window_size := Vector2i.ZERO

# Title hover/focus history (reset on every Title load; all_hovers is the
# whole run). pointer_on_purpose is set only while click_control aims at Start.
var title_node: Node = null
var title_added_clock := 0.0
var title_added_frame := 0
var title_ready_frame := -1
var title_count := 0
var hover_log := PackedStringArray()
var focus_log := PackedStringArray()
var prelayout_hits := PackedStringArray()
var all_hovers := PackedStringArray()
var pointer_on_purpose := false

# Engine clock (sum of process deltas) and intro bookkeeping.
var clock := 0.0
var entry_clock := 0.0
var finished_clock := -1.0
var finished_log: Array[StringName] = []
var finish_hook := Callable()
var hook_phase := -1
var hook_skip: StringName = &"unset"
var intro_loads := 0
var title_loads := 0
var select_loads := 0

# Read from the real intro script, never hard-coded.
var total_seconds := 0.0
var fade_in := 0.0
var hold := 0.0
var fade_out := 0.0
var skip_fade := 0.0
var release_wait := 0.0
var playing := -1
var skipping := -1
var leaving := -1


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = int(section_counts.get(section_name, 0))
	print("SECTION ", section_name)


# ------------------------------------------------------------- frame clock --

func frame() -> void:
	await process_frame
	clock += root.get_process_delta_time()


func frames(count: int) -> void:
	for index in range(count):
		await frame()


func wait_seconds(seconds: float) -> void:
	var start := clock
	var wall := Time.get_ticks_msec()
	var wall_limit := int(seconds * 4000.0) + 2000
	while clock - start < seconds and Time.get_ticks_msec() - wall < wall_limit:
		await frame()


func wait_until(condition: Callable, max_seconds: float) -> bool:
	var start := clock
	var wall := Time.get_ticks_msec()
	var wall_limit := int(max_seconds * 4000.0) + 2000
	while not bool(condition.call()):
		if clock - start > max_seconds or Time.get_ticks_msec() - wall > wall_limit:
			return bool(condition.call())
		await frame()
	return true


func wait_for_title(max_seconds: float) -> bool:
	return await wait_until(_is_title, max_seconds)


# ------------------------------------------------------------------ input --

func key_event(code: Key, down: bool, echo := false) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = down
	event.echo = echo
	return event


func key(code: Key, down: bool, echo := false) -> void:
	Input.parse_input_event(key_event(code, down, echo))


func mouse(button_index: MouseButton, down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button_index
	event.pressed = down
	event.position = POINTER_PARK
	event.global_position = event.position
	Input.parse_input_event(event)


func mouse_move(distance: float) -> void:
	# Real motion (non-zero relative) that ends where it started: the parking
	# spot, so the pointer never comes to rest over a Title button.
	var event := InputEventMouseMotion.new()
	event.position = POINTER_PARK
	event.global_position = event.position
	event.relative = Vector2(distance, 0.0)
	event.screen_relative = event.relative
	Input.parse_input_event(event)


func park_pointer() -> void:
	# Updates both Input's pointer position and the root viewport's hover state.
	var event := InputEventMouseMotion.new()
	event.position = POINTER_PARK
	event.global_position = POINTER_PARK
	Input.parse_input_event(event)
	await frames(2)


func set_view(size_value: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(size_value)
	root.size = size_value


func menu_control_at(point: Vector2) -> String:
	# Name of the focusable Title menu control whose CURRENT rect holds point.
	if not _is_title():
		return ""
	for path: String in TITLE_CONTROLS:
		var control := current_scene.get_node_or_null(path) as Control
		if control != null and control.focus_mode != Control.FOCUS_NONE \
				and control.get_global_rect().has_point(point):
			return String(control.name)
	return ""


func focus_name() -> String:
	var owner_control := root.gui_get_focus_owner()
	return String(owner_control.name) if owner_control != null else "<none>"


func check_pointer_parked(where: String) -> void:
	# The REAL pointer as the root viewport reports it, the viewport's actual
	# hovered control, and the recorded hover history since this Title loaded.
	var pointer := root.get_mouse_position()
	if DisplayServer.get_name() == "headless":
		# Headless: the viewport falls back to Input's pointer, which the parked
		# motion event sets. (With a real window it reports the OS cursor.)
		check(pointer.distance_to(POINTER_PARK) < 0.5,
			"%s: the real pointer is at the parking spot %s (root reports %s)" % [where, POINTER_PARK, pointer])
	var over := menu_control_at(pointer)
	check(over == "", "%s: the real pointer %s is over no Title menu control (over '%s')" % [where, pointer, over])
	var hovered := root.gui_get_hovered_control()
	check(hovered == null or not _is_title_menu(hovered),
		"%s: the viewport hovers no Title menu control (hovered '%s')" % [where,
			String(hovered.name) if hovered != null else ""])
	check(prelayout_hits.is_empty(),
		"%s: the parking spot is outside every pre-layout menu rect: %s" % [where, prelayout_hits])
	check(hover_log.is_empty(), "%s: no Title menu control was hovered since the Title loaded: %s" % [where, hover_log])
	check(focus_log.is_empty(), "%s: focus never left Start for another Title control: %s" % [where, focus_log])


func _is_title_menu(control: Control) -> bool:
	return is_instance_valid(title_node) and title_node.is_ancestor_of(control) \
		and control.focus_mode != Control.FOCUS_NONE


func pad(button_index: JoyButton, down: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.device = PAD
	event.button_index = button_index
	event.pressed = down
	Input.parse_input_event(event)


func axis(joy_axis: JoyAxis, value: float) -> void:
	var event := InputEventJoypadMotion.new()
	event.device = PAD
	event.axis = joy_axis
	event.axis_value = value
	Input.parse_input_event(event)


func tap_pad(button_index: JoyButton) -> void:
	pad(button_index, true)
	await frames(2)
	pad(button_index, false)
	await frames(3)


func tap_key(code: Key) -> void:
	key(code, true)
	await frames(2)
	key(code, false)
	await frames(3)


func confirm_allowed(what: String) -> bool:
	# A confirm press goes to whatever holds focus. If that is not Start (the
	# failure under investigation), pressing could activate Quit and end the
	# process before the summary; record a failure and skip the press instead.
	# Never moves focus itself.
	await frames(1)
	if start_focused():
		return true
	check(false, "%s was NOT sent: focus is on '%s', not Start (it would activate that control)" % [what,
		focus_name()])
	return false


func click_control(control: Control) -> void:
	# Same convention as the other GUI suites: logical coordinates.
	var point := control.get_global_rect().get_center()
	# This hover on Start is intended; it is kept out of the hover history.
	pointer_on_purpose = true
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.position = point
	press.global_position = point
	press.pressed = true
	root.push_input(press, true)
	await frames(1)
	var release := press.duplicate() as InputEventMouseButton
	release.pressed = false
	root.push_input(release, true)
	await frames(1)
	# Leave the pointer off the menu again for the following sections.
	await park_pointer()
	pointer_on_purpose = false


# ---------------------------------------------------------------- scenes --

func _on_node_added(node: Node) -> void:
	if node.get_parent() != root:
		# A Title child entering the tree (parents enter before children, so
		# title_node is already set): record its hovers before the Title's
		# own mouse_entered -> grab_focus connection runs.
		if node is Control and (node as Control).focus_mode != Control.FOCUS_NONE \
				and is_instance_valid(title_node) and title_node.is_ancestor_of(node):
			(node as Control).mouse_entered.connect(_on_title_hover.bind(node))
		return
	if node.scene_file_path == INTRO_SCENE:
		intro_loads += 1
	elif node.scene_file_path == TITLE_SCENE:
		title_loads += 1
		_track_title(node)
	elif node.scene_file_path == SELECT_SCENE:
		select_loads += 1


func _track_title(node: Node) -> void:
	title_node = node
	title_count += 1
	title_added_clock = clock
	title_added_frame = Engine.get_process_frames()
	title_ready_frame = -1
	hover_log.clear()
	focus_log.clear()
	prelayout_hits.clear()
	node.ready.connect(_on_title_ready.bind(node), CONNECT_ONE_SHOT)


func _on_title_ready(node: Node) -> void:
	# Runs right after the Title's _ready (Start already grabbed focus) and
	# before the first container sort: menu controls are still at the origin.
	title_ready_frame = Engine.get_process_frames()
	if not is_instance_valid(node) or node.get("quit_button") == null:
		return  # The --debug-arena early return skips the Title's setup.
	var old_hits := PackedStringArray()
	var rects := PackedStringArray()
	for path: String in TITLE_CONTROLS:
		var control := node.get_node_or_null(path) as Control
		if control == null or control.focus_mode == Control.FOCUS_NONE:
			continue
		var rect := Rect2(control.global_position, control.size.max(control.get_combined_minimum_size()))
		rects.append("%s=%s" % [control.name, rect])
		if rect.has_point(POINTER_PARK):
			prelayout_hits.append("%s=%s" % [control.name, rect])
		if rect.has_point(OLD_POINTER_PARK):
			old_hits.append(String(control.name))
	if title_count == 1:
		# Cause diagnostic, printed once: where the menu sits before layout.
		print("DIAG title pre-layout (frame +%d): %s; old park %s inside: %s; park %s inside: %s" % [
			title_ready_frame - title_added_frame, ", ".join(rects), OLD_POINTER_PARK, old_hits, POINTER_PARK,
			prelayout_hits])
	var quit_button := node.get("quit_button") as Button
	if quit_button != null:
		quit_button.pressed.connect(_on_title_quit_pressed)


func _title_diag(control: Control) -> String:
	var hovered := root.gui_get_hovered_control()
	return "%s rect=%s pointer=%s hovered=%s t=+%.3fs frame=+%d title_ready=%s" % [control.name,
		control.get_global_rect(), root.get_mouse_position(), String(hovered.name) if hovered != null else "<none>",
		clock - title_added_clock, Engine.get_process_frames() - title_added_frame,
		("frame +%d" % (title_ready_frame - title_added_frame)) if title_ready_frame >= 0 else "no"]


func _on_title_hover(control: Control) -> void:
	if pointer_on_purpose:
		return
	var entry := _title_diag(control)
	hover_log.append(entry)
	all_hovers.append("[%s] %s" % [section, entry])
	print("DIAG hover ", entry)


func _on_focus_changed(control: Control) -> void:
	if control == null or not _is_title_menu(control) or control == title_node.get("start_button"):
		return
	var entry := _title_diag(control)
	focus_log.append(entry)
	print("DIAG focus ", entry)


func _on_title_quit_pressed() -> void:
	# The Title will end the process; say so before the summary is lost.
	failures += 1
	print("FAIL: [", section, "] the Title's Quit was activated; the process will exit before the summary")
	print("STARTUP INTRO ABORTED checks=%d failures=%d section=%s" % [checks, failures, section])


func _on_intro_finished(reason: StringName) -> void:
	finished_log.append(reason)
	finished_clock = clock
	if finish_hook.is_valid():
		var hook := finish_hook
		finish_hook = Callable()
		hook.call()


func load_intro(args: PackedStringArray = PackedStringArray()) -> Node:
	# The real packed scene; launch_args replaces the process command line
	# so the suite never depends on how it was started.
	var intro := (load(INTRO_SCENE) as PackedScene).instantiate()
	intro.set("launch_args", args)
	intro.connect(&"finished", _on_intro_finished)
	finished_log.clear()
	finished_clock = -1.0
	change_scene_to_node(intro)
	await wait_until(func() -> bool: return current_scene == intro, 1.0)
	entry_clock = clock
	return intro


func phase_of(intro: Node) -> int:
	return int(intro.get("phase")) if is_instance_valid(intro) else -1


func alpha_of(intro: Node) -> float:
	return (intro.get_node("Center/Signet") as Control).modulate.a


func reason_is(expected: StringName) -> bool:
	return finished_log.size() == 1 and finished_log[0] == expected


func _is_title() -> bool:
	return current_scene != null and current_scene.scene_file_path == TITLE_SCENE


func _is_select() -> bool:
	return current_scene != null and current_scene.scene_file_path == SELECT_SCENE


func start_button() -> Button:
	if not _is_title():
		return null
	return current_scene.get("start_button") as Button


func start_focused() -> bool:
	var start := start_button()
	return start != null and start.has_focus()


func title_in_tree() -> bool:
	for child in root.get_children():
		if child.scene_file_path == TITLE_SCENE:
			return true
	return false


# ------------------------------------------------------------------- run --

func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_consumed := bool(session.get("debug_cli_consumed"))
	var saved_mode := int(session.get("selected_mode"))
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gl.set_locale_now("en")
	# The Title's own --debug-arena gate stays closed except in debug_route.
	session.set("debug_cli_consumed", true)
	node_added.connect(_on_node_added)
	root.gui_focus_changed.connect(_on_focus_changed)
	_read_intro_constants()
	# Normal-sized view and a parked pointer before the first real scene.
	saved_root_size = root.size
	if DisplayServer.get_name() != "headless":
		saved_window_size = DisplayServer.window_get_size()
	set_view(TEST_VIEW)
	await frames(2)
	await park_pointer()

	_config()
	await _timeout()
	await _keyboard()
	await _mouse()
	await _joypad()
	await _ignored()
	await _race()
	await _focus()
	await _debug_route()
	await _lifecycle()

	finish_hook = Callable()
	paused = false
	if not _is_title():
		change_scene_to_file(TITLE_SCENE)
		await wait_for_title(2.0)
	node_added.disconnect(_on_node_added)
	root.gui_focus_changed.disconnect(_on_focus_changed)
	if saved_window_size != Vector2i.ZERO:
		DisplayServer.window_set_size(saved_window_size)
	root.size = saved_root_size
	session.set("debug_cli_consumed", saved_consumed)
	session.set("selected_mode", saved_mode)
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	check(all_hovers.is_empty(), "no Title menu control was hovered by accident during the run: %s" % [all_hovers])
	var complete := 0
	for section_name: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(SECTION_MINIMUMS[section_name])])
		else:
			complete += 1
	print("STARTUP INTRO checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _read_intro_constants() -> void:
	var intro_script := load(INTRO_SCRIPT) as Script
	if intro_script == null:
		return
	var constants := intro_script.get_script_constant_map()
	total_seconds = float(constants.get("TOTAL_SECONDS", 0.0))
	fade_in = float(constants.get("FADE_IN_SECONDS", 0.0))
	hold = float(constants.get("HOLD_SECONDS", 0.0))
	fade_out = float(constants.get("FADE_OUT_SECONDS", 0.0))
	skip_fade = float(constants.get("SKIP_FADE_SECONDS", 0.0))
	release_wait = float(constants.get("RELEASE_WAIT_MAX_SECONDS", 0.0))
	var phases: Dictionary = constants.get("Phase", {})
	playing = int(phases.get("PLAYING", -1))
	skipping = int(phases.get("SKIPPING", -1))
	leaving = int(phases.get("LEAVING", -1))


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


# ---------------------------------------------------------------- config --

func _config() -> void:
	begin("config")
	check(root.get_visible_rect().size == Vector2(TEST_VIEW),
		"the test view is a normal %s logical area (%s)" % [TEST_VIEW, root.get_visible_rect().size])
	var view := Rect2(Vector2.ZERO, Vector2(TEST_VIEW))
	check(view.has_point(POINTER_PARK) and POINTER_PARK.x >= view.end.x - TITLE_MARGIN.x
		and POINTER_PARK.y >= view.end.y - TITLE_MARGIN.y,
		"the parking spot %s is in the view's bottom-right margin" % [POINTER_PARK])
	if DisplayServer.get_name() == "headless":
		check(root.get_mouse_position().distance_to(POINTER_PARK) < 0.5,
			"the real pointer was parked before the first scene (root reports %s)" % [root.get_mouse_position()])
	# The editor may store the setting as a uid:// reference; resolve it.
	var main_scene := str(ProjectSettings.get_setting("application/run/main_scene", ""))
	if main_scene.begins_with("uid://"):
		var main_id := ResourceUID.text_to_id(main_scene)
		main_scene = ResourceUID.get_id_path(main_id) if ResourceUID.has_id(main_id) else main_scene
	check(main_scene == INTRO_SCENE, "application main_scene is the startup intro (%s)" % main_scene)
	var packed := load(INTRO_SCENE) as PackedScene
	check(packed != null, "startup intro scene loads")
	if packed == null:
		return
	var intro := packed.instantiate()
	var intro_script := intro.get_script() as Script
	check(intro_script != null and intro_script.resource_path == INTRO_SCRIPT, "the intro root runs startup_intro.gd")
	check(intro.has_signal(&"finished"), "the intro exposes its finished signal")
	var constants: Dictionary = intro_script.get_script_constant_map() if intro_script != null else {}
	check(str(constants.get("TITLE_PATH", "")) == TITLE_SCENE, "the intro routes to the existing Title scene")
	check(total_seconds >= 1.8 and total_seconds <= 2.2, "the whole intro is about two seconds (%.2f s)" % total_seconds)
	check(fade_in > 0.0 and fade_out > 0.0 and hold > 0.0, "fade-in, hold and fade-out are all present")
	check(is_equal_approx(fade_in + hold + fade_out, total_seconds), "fade-in + hold + fade-out = total")
	check(skip_fade > 0.0 and skip_fade <= 0.3, "the skip fade is short (%.2f s)" % skip_fade)
	check(release_wait >= skip_fade and release_wait <= 1.0, "the release wait is bounded (%.2f s)" % release_wait)
	check(playing >= 0 and skipping >= 0 and leaving >= 0, "the intro phases are readable")
	check(intro.auto_translate_mode == Node.AUTO_TRANSLATE_MODE_DISABLED, "the signet is never translated")
	var project := intro.get_node_or_null("Center/Signet/ProjectName") as Label
	var team := intro.get_node_or_null("Center/Signet/TeamName") as Label
	# Translation is disabled on the whole signet, so the instantiated Label text
	# is exactly what is drawn. The scene stores message keys; the root resolves
	# them at NOTIFICATION_SCENE_INSTANTIATED, so it must read the fixed English
	# signet, never a message key.
	check(project != null and project.text == "COIL PROJECT", "project line reads COIL PROJECT")
	check(team != null and team.text == "TEAM 10", "team line reads TEAM 10")
	var project_font: Font = null
	var team_font: FontVariation = null
	# Outside the tree: read the scene's font overrides directly.
	if project != null:
		project_font = project.get("theme_override_fonts/font") as Font
	if team != null:
		team_font = team.get("theme_override_fonts/font") as FontVariation
	check(project_font != null and project_font.resource_path == PRESS_FONT, "project line uses bundled Press Start 2P")
	check(team_font != null and team_font.base_font != null and team_font.base_font.resource_path == SILK_FONT,
		"team line uses bundled Silkscreen")
	var signet := intro.get_node_or_null("Center/Signet") as Control
	check(signet != null and signet.modulate.a == 0.0, "the signet starts transparent (no flash)")
	var backdrop := intro.get_node_or_null("Backdrop") as ColorRect
	check(backdrop != null and backdrop.color == Color.BLACK, "the backdrop is opaque black")
	check(_count_audio_players(intro) == 0, "the intro owns no audio player (no jingle)")
	check(_count_focusable(intro) == 0, "the intro owns no focusable control")
	intro.free()
	for path: String in RETURN_PATHS:
		var owner_script := load(path) as Script
		var owner_constants: Dictionary = owner_script.get_script_constant_map() if owner_script != null else {}
		check(str(owner_constants.get(String(RETURN_PATHS[path]), "")) == TITLE_SCENE,
			"Return-to-Title loads the Title directly: " + path)
	var offenders := PackedStringArray()
	_scan_scripts("res://scripts", "startup_intro", offenders)
	check(offenders.is_empty(), "no production script loads the intro: %s" % [offenders])
	# The Title itself: heading removed, everything else kept.
	var title := (load(TITLE_SCENE) as PackedScene).instantiate()
	check(title.get_node_or_null("MarginContainer/VBoxContainer/Eyebrow") == null, "the project/team heading is removed")
	check(_count_text(title, "COIL") == 0 and _count_text(title, "TEAM 10") == 0, "no Title text names the project/team")
	var game_title := title.get_node_or_null("MarginContainer/VBoxContainer/GameTitle") as Label
	# Title texts are stable keys, auto-translated by the Title's Labels; the
	# English wording comes from en.po.
	check(game_title != null and game_title.text == "title.undead_dunes" and LocText.is_key(game_title.text)
		and LocText.source(game_title.text) == "UNDEAD DUNES" and game_title.auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED,
		"the game title is unchanged")
	var subtitle := title.get_node_or_null("MarginContainer/VBoxContainer/Subtitle") as Label
	check(subtitle != null and subtitle.text == "title.sands_are_restless_so_are" and LocText.is_key(subtitle.text)
		and LocText.source(subtitle.text) == "The sands are restless. So are the dead."
		and subtitle.auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED, "the subtitle is unchanged")
	var present := 0
	for path: String in TITLE_CONTROLS:
		if title.get_node_or_null(path) != null:
			present += 1
	check(present == TITLE_CONTROLS.size(), "every Title control, button and indicator is kept (%d/%d)" % [present,
		TITLE_CONTROLS.size()])
	title.free()


func _count_audio_players(node: Node) -> int:
	var count := 1 if (node is AudioStreamPlayer or node is AudioStreamPlayer2D or node is AudioStreamPlayer3D) else 0
	for child in node.get_children():
		count += _count_audio_players(child)
	return count


func _count_focusable(node: Node) -> int:
	var count := 1 if (node is Control and (node as Control).focus_mode != Control.FOCUS_NONE) else 0
	for child in node.get_children():
		count += _count_focusable(child)
	return count


func _count_text(node: Node, needle: String) -> int:
	# Matches the stored text (a message key or a literal) AND its English
	# catalog text, so a key such as "title.team_10" cannot hide "TEAM 10".
	var count := 0
	var stored := ""
	if node is Label:
		stored = (node as Label).text
	elif node is Button:
		stored = (node as Button).text
	if stored.to_upper().contains(needle) or LocText.source(stored).to_upper().contains(needle):
		count += 1
	for child in node.get_children():
		count += _count_text(child, needle)
	return count


func _scan_scripts(folder: String, needle: String, offenders: PackedStringArray) -> void:
	for directory in DirAccess.get_directories_at(folder):
		_scan_scripts(folder.path_join(directory), needle, offenders)
	for file_name in DirAccess.get_files_at(folder):
		var path := folder.path_join(file_name)
		if not file_name.ends_with(".gd") or path == INTRO_SCRIPT:
			continue
		if FileAccess.get_file_as_string(path).contains(needle):
			offenders.append(path)


# --------------------------------------------------------------- timeout --

func _timeout() -> void:
	begin("timeout")
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	var generation := int(ga.get_music_generation())
	var titles := title_loads
	var intros := intro_loads
	var consumed := bool(session.get("debug_cli_consumed"))
	var intro := await load_intro()
	check(current_scene == intro, "the intro is the current scene")
	check(intro_loads == intros + 1, "the intro entered the tree once")
	check(title_loads == titles and not title_in_tree(), "no Title under the intro")
	check(alpha_of(intro) < 0.5, "the signet starts faded out (alpha %.2f)" % alpha_of(intro))
	check(phase_of(intro) == playing, "the intro starts playing")
	var backdrop := intro.get_node("Backdrop") as Control
	check(backdrop.get_global_rect().encloses(root.get_visible_rect()), "the black backdrop covers the whole view")
	await wait_until(func() -> bool: return is_instance_valid(intro) and float(intro.get("elapsed")) >= fade_in + 0.1, 2.0)
	check(is_instance_valid(intro) and current_scene == intro, "the intro is still shown during the hold")
	check(is_instance_valid(intro) and alpha_of(intro) >= 0.99, "the signet is fully visible during the hold")
	check(ga.get_current_music_cue() != &"title", "no title music under the intro")
	check(int(ga.get_music_generation()) == generation, "the intro makes no music request")
	var sfx: Array = ga.get_playing_sfx()
	check(sfx.is_empty(), "the intro plays no sound effect")
	check(await wait_for_title(total_seconds + 1.5), "the Title opens after the timeout")
	check(reason_is(&"timeout"), "finished once with reason timeout: %s" % [finished_log])
	var shown := finished_clock - entry_clock
	check(shown >= total_seconds - 0.12, "the intro did not end early (%.3f s)" % shown)
	check(shown <= total_seconds + 0.5, "the intro did not overrun (%.3f s)" % shown)
	check(title_loads == titles + 1, "the Title loaded exactly once")
	await frames(3)
	check(ga.get_current_music_cue() == &"title", "title music starts when the Title opens")
	check_pointer_parked("timeout arrival")
	var quit_button: Button = null
	if _is_title():
		quit_button = current_scene.get("quit_button") as Button
	check(quit_button != null and not quit_button.has_focus(), "Quit does not hold focus on arrival")
	check(start_focused(), "focus lands on Start")
	check(not is_instance_valid(intro), "the intro was freed")
	await wait_seconds(0.3)
	check(finished_log.size() == 1 and title_loads == titles + 1, "no second finish and no second Title load")
	check(bool(session.get("debug_cli_consumed")) == consumed, "the intro left the debug flag alone")


# -------------------------------------------------------------- keyboard --

func _keyboard() -> void:
	begin("keyboard")
	var selects := select_loads
	var intro := await load_intro()
	await wait_seconds(0.2)
	key(KEY_ENTER, true)
	await frames(2)
	var pressed_at := clock
	check(phase_of(intro) == skipping, "an Enter press starts the skip")
	check(is_instance_valid(intro) and intro.get("skip_device") == &"key", "the skip source is the keyboard")
	check(finished_log.is_empty(), "the skip first runs its short fade")
	key(KEY_ENTER, false)
	check(await wait_for_title(1.5), "the Title opens after an Enter skip")
	check(reason_is(&"skip"), "finished once with reason skip: %s" % [finished_log])
	check(finished_clock - pressed_at <= skip_fade + 0.15, "a tapped skip is prompt (%.3f s)" % (finished_clock - pressed_at))
	await frames(20)
	check(_is_title() and select_loads == selects, "the Enter skip did not press Start")
	check(start_focused(), "focus is on Start after the skip")
	check_pointer_parked("keyboard skip arrival")
	var start := start_button()
	check(start != null and not start.disabled, "Start stays enabled")

	# Space (ui_accept) held across the transition, with key repeat.
	intro = await load_intro()
	await wait_seconds(0.2)
	key(KEY_SPACE, true)
	await frames(2)
	pressed_at = clock
	check(phase_of(intro) == skipping, "a Space press starts the skip")
	await wait_seconds(skip_fade + 0.1)
	check(current_scene == intro and finished_log.is_empty(), "a held skip key keeps the black intro (release handoff)")
	check(await wait_for_title(release_wait + 1.0), "the Title opens within the bound while Space is still held")
	var waited := finished_clock - pressed_at
	check(waited >= release_wait - 0.1 and waited <= release_wait + 0.3, "the release wait is bounded (%.3f s)" % waited)
	check(Input.is_physical_key_pressed(KEY_SPACE), "Space is still physically held on the Title")
	for index in range(3):
		key(KEY_SPACE, true, true)
		await frames(2)
	key(KEY_SPACE, false)
	await frames(20)
	check(_is_title() and select_loads == selects, "held Space, its repeats and its release did not press Start")
	check(start_focused(), "focus is still on Start")

	# The keyboard stays fully usable; returning to Title never replays.
	if await confirm_allowed("a fresh Enter"):
		await tap_key(KEY_ENTER)
	check(await wait_until(_is_select, 2.0), "a fresh Enter on the Title opens the world selection")
	var intros := intro_loads
	await tap_key(KEY_ESCAPE)
	check(await wait_for_title(2.0), "Escape returns from the world selection to the Title")
	check(intro_loads == intros, "returning from the world selection shows no intro")
	check(start_focused(), "focus is on Start after the return")


# ----------------------------------------------------------------- mouse --

func _mouse() -> void:
	begin("mouse")
	var selects := select_loads
	for button_index: MouseButton in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
		var intro := await load_intro()
		await wait_seconds(0.2)
		mouse(button_index, true)
		await frames(2)
		check(phase_of(intro) == skipping, "mouse button %d starts the skip" % button_index)
		check(is_instance_valid(intro) and intro.get("skip_device") == &"mouse", "the skip source is the mouse")
		mouse(button_index, false)
		check(await wait_for_title(1.5), "the Title opens after mouse button %d" % button_index)
		check(reason_is(&"skip"), "finished once with reason skip: %s" % [finished_log])
	await frames(20)
	check(_is_title() and select_loads == selects, "the mouse skips did not press Start")
	check(start_focused(), "focus is on Start after a mouse skip")
	var start := start_button()
	check(start != null, "the Start button exists")
	if start != null:
		await click_control(start)
	check(await wait_until(_is_select, 2.0), "a real click on Start opens the world selection")
	# A direct Title load, as Arena / Game Over / debug Back to Title do.
	var intros := intro_loads
	change_scene_to_file(TITLE_SCENE)
	check(await wait_for_title(2.0), "a direct Title load opens the Title")
	check(intro_loads == intros, "a direct Title return shows no intro")
	await frames(3)
	check(ga.get_current_music_cue() == &"title", "title music on a direct return")


# ---------------------------------------------------------------- joypad --

func _joypad() -> void:
	begin("joypad")
	await tap_key(KEY_SHIFT)
	check(not gi.is_controller_mode(), "keyboard/mouse mode before the controller skip")
	var selects := select_loads
	var intro := await load_intro()
	await wait_seconds(0.2)
	pad(JOY_BUTTON_START, true)
	await frames(2)
	check(phase_of(intro) == skipping, "a pad Start press starts the skip")
	check(is_instance_valid(intro) and intro.get("skip_device") == &"joypad", "the skip source is the controller")
	check(gi.is_controller_mode() and int(gi.get("active_device")) == PAD,
		"the consumed pad press still reached GameInput's device boundary")
	pad(JOY_BUTTON_START, false)
	check(await wait_for_title(1.5), "the Title opens after a pad skip")
	check(reason_is(&"skip"), "finished once with reason skip: %s" % [finished_log])
	await frames(20)
	check(_is_title() and select_loads == selects, "the pad skip did not start anything")
	check(start_focused(), "focus is on Start after a pad skip")

	# Confirm (A) held across the transition; pads have no key repeat.
	intro = await load_intro()
	await wait_seconds(0.2)
	pad(JOY_BUTTON_A, true)
	await frames(2)
	check(phase_of(intro) == skipping, "a pad A press starts the skip")
	check(await wait_for_title(release_wait + 1.0), "the Title opens within the bound while A is held")
	check(Input.is_joy_button_pressed(PAD, JOY_BUTTON_A), "A is still held on the Title")
	pad(JOY_BUTTON_A, false)
	await frames(20)
	check(_is_title() and select_loads == selects, "the held A and its release did not press Start")
	check(start_focused(), "focus is still on Start")

	# The controller stays fully usable; returning never replays the intro.
	if await confirm_allowed("a fresh A"):
		await tap_pad(JOY_BUTTON_A)
	check(await wait_until(_is_select, 2.0), "a fresh A on the Title opens the world selection")
	var intros := intro_loads
	await tap_pad(JOY_BUTTON_B)
	check(await wait_for_title(2.0), "B returns from the world selection to the Title")
	check(intro_loads == intros, "returning from the world selection shows no intro")
	check(start_focused(), "focus is on Start after the controller return")


# --------------------------------------------------------------- ignored --

func _ignored() -> void:
	begin("ignored")
	await tap_key(KEY_SHIFT)
	var intro := await load_intro()
	await wait_seconds(0.05)
	key(KEY_ENTER, false)
	await _expect_playing(intro, "a lone key release does not skip")
	key(KEY_ENTER, true, true)
	await _expect_playing(intro, "a key repeat (echo) does not skip")
	key(KEY_ENTER, false)
	await frames(2)
	for modifier: Key in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]:
		key(modifier, true)
		await _expect_playing(intro, "modifier key %s alone does not skip" % OS.get_keycode_string(modifier))
		key(modifier, false)
		await frames(2)
	mouse_move(300.0)
	await _expect_playing(intro, "pointer movement does not skip")
	for wheel: MouseButton in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		mouse(wheel, true)
		mouse(wheel, false)
		await _expect_playing(intro, "mouse wheel %d does not skip" % wheel)
	mouse(MOUSE_BUTTON_LEFT, false)
	await _expect_playing(intro, "a lone mouse button release does not skip")
	axis(JOY_AXIS_LEFT_X, 0.15)
	await _expect_playing(intro, "passive stick drift does not skip")
	check(not gi.is_controller_mode(), "drift below activation changes nothing")
	axis(JOY_AXIS_LEFT_X, 0.0)
	axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)
	await _expect_playing(intro, "a full trigger pull does not skip")
	check(gi.is_controller_mode(), "motion passes through to GameInput (not consumed)")
	axis(JOY_AXIS_TRIGGER_RIGHT, 0.0)
	axis(JOY_AXIS_RIGHT_X, 1.0)
	await _expect_playing(intro, "a full stick push does not skip")
	axis(JOY_AXIS_RIGHT_X, 0.0)
	pad(JOY_BUTTON_A, false)
	await _expect_playing(intro, "a lone pad button release does not skip")
	check(finished_log.is_empty(), "nothing finished the intro")
	check(is_instance_valid(intro) and float(intro.get("elapsed")) < total_seconds, "still inside the intro window")
	check(await wait_for_title(total_seconds + 1.5), "the ignored inputs leave the normal timeout")
	check(reason_is(&"timeout"), "finished once with reason timeout: %s" % [finished_log])


func _expect_playing(intro: Node, label: String) -> void:
	await frames(2)
	check(phase_of(intro) == playing, label)


# ------------------------------------------------------------------ race --

func _race() -> void:
	begin("race")
	# Skip and timeout due in the same frame: the input arrives first.
	var intro := await load_intro()
	await wait_seconds(0.1)
	var titles := title_loads
	var selects := select_loads
	intro.set("elapsed", total_seconds + 0.01)
	root.push_input(key_event(KEY_ENTER, true))
	root.push_input(key_event(KEY_ENTER, false))
	check(phase_of(intro) == skipping, "a skip in the timeout frame is taken before _process")
	check(await wait_for_title(1.5), "the Title opens after the same-frame race")
	check(reason_is(&"skip"), "exactly one finish although the timeout was due too: %s" % [finished_log])
	await wait_seconds(0.3)
	check(title_loads == titles + 1, "exactly one Title load after the skip-first race")

	# The timeout fires first; a press lands inside that very frame.
	intro = await load_intro()
	await wait_seconds(0.1)
	titles = title_loads
	var raced := intro
	hook_phase = -1
	hook_skip = &"unset"
	finish_hook = func() -> void:
		root.push_input(key_event(KEY_ENTER, true))
		root.push_input(key_event(KEY_ENTER, false))
		hook_phase = int(raced.get("phase"))
		hook_skip = StringName(raced.get("skip_device"))
	intro.set("elapsed", total_seconds - 0.00001)
	check(await wait_for_title(1.5), "the Title opens after the timeout-first race")
	check(reason_is(&"timeout"), "the late press adds no second finish: %s" % [finished_log])
	check(hook_phase == leaving and hook_skip == &"", "the late press was consumed without starting a skip")
	await wait_seconds(0.3)
	check(title_loads == titles + 1, "exactly one Title load after the timeout-first race")
	check(_is_title() and select_loads == selects, "the raced presses never pressed Start")


# ----------------------------------------------------------------- focus --

func _focus() -> void:
	begin("focus")
	var selects := select_loads
	var intro := await load_intro()
	await wait_seconds(0.2)
	key(KEY_ENTER, true)
	await frames(2)
	var pressed_at := clock
	check(phase_of(intro) == skipping, "an Enter press starts the skip")
	await wait_seconds(skip_fade + 0.05)
	check(current_scene == intro and finished_log.is_empty(), "the intro waits for the held key's release")
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(await wait_for_title(1.0), "the Title opens after focus loss")
	check(reason_is(&"skip") and finished_clock - pressed_at < release_wait - 0.1,
		"focus loss ends the wait before its bound (%.3f s)" % (finished_clock - pressed_at))
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	key(KEY_ENTER, false)
	await frames(20)
	check(_is_title() and select_loads == selects, "the late release did not press Start")
	check(start_focused(), "focus is on Start after focus loss")


# ----------------------------------------------------------- debug route --

func _debug_route() -> void:
	begin("debug_route")
	var titles := title_loads
	var intros := intro_loads
	session.set("debug_cli_consumed", false)
	var intro := (load(INTRO_SCENE) as PackedScene).instantiate()
	intro.set("launch_args", PackedStringArray(["--debug-arena"]))
	intro.connect(&"finished", _on_intro_finished)
	finished_log.clear()
	change_scene_to_node(intro)
	var waited := 0
	while finished_log.is_empty() and waited < 10:
		await frame()
		waited += 1
	check(intro_loads == intros + 1, "the intro entered the tree once")
	if OS.is_debug_build():
		check(reason_is(&"debug_route"), "--debug-arena is forwarded at once: %s" % [finished_log])
		check(waited <= 2, "no intro delay before the debug route (%d frames)" % waited)
	else:
		# Release templates: the developer route does not exist.
		check(finished_log.is_empty(), "release builds ignore --debug-arena and play the intro")
		await wait_seconds(0.2)
		root.push_input(key_event(KEY_ENTER, true))
		root.push_input(key_event(KEY_ENTER, false))
	check(await wait_for_title(1.5), "the Title (owner of the route) opens")
	check(title_loads == titles + 1, "exactly one Title load")
	# The suite runs without a real --debug-arena, so the Title stays; the
	# flag shows that the intro itself never consumed the one-shot route.
	check(not bool(session.get("debug_cli_consumed")), "the intro did not consume the one-shot flag")

	# Already consumed (e.g. a later Title return): the intro plays normally.
	session.set("debug_cli_consumed", true)
	intro = await load_intro(PackedStringArray(["--debug-arena"]))
	await wait_seconds(0.2)
	check(phase_of(intro) == playing and finished_log.is_empty(), "a consumed route does not bypass the intro")
	await tap_key(KEY_ENTER)
	check(await wait_for_title(1.5) and reason_is(&"skip"), "the intro then skips normally")
	check(bool(session.get("debug_cli_consumed")), "the consumed flag stays consumed")

	# The flag open but no argument: the intro plays.
	session.set("debug_cli_consumed", false)
	intro = await load_intro()
	await wait_seconds(0.2)
	check(phase_of(intro) == playing, "without --debug-arena the intro plays")
	await tap_key(KEY_ENTER)
	check(await wait_for_title(1.5) and reason_is(&"skip"), "and skips normally")
	session.set("debug_cli_consumed", true)


# ------------------------------------------------------------- lifecycle --

func _lifecycle() -> void:
	begin("lifecycle")
	# Something else replaces the intro mid-hold: no late finish, no stale load.
	var intro := await load_intro()
	await wait_seconds(0.2)
	var titles := title_loads
	change_scene_to_file(TITLE_SCENE)
	check(await wait_for_title(1.0), "an external scene change replaces the intro")
	var replaced_title_snapshot := current_scene
	await wait_seconds(total_seconds + 0.3)
	check(not is_instance_valid(intro), "the replaced intro is freed")
	check(finished_log.is_empty(), "a replaced intro never finishes later")
	check(title_loads == titles + 1 and current_scene == replaced_title_snapshot, "no stale Title load after the replacement")

	# Replaced in the very frame it finishes: its deferred Title load must not run.
	intro = await load_intro()
	await wait_seconds(0.1)
	titles = title_loads
	finish_hook = func() -> void:
		change_scene_to_file(TITLE_SCENE)
	intro.set("elapsed", total_seconds + 0.01)
	check(await wait_for_title(1.0), "the Title opens")
	await wait_seconds(0.3)
	check(reason_is(&"timeout"), "finished once: %s" % [finished_log])
	check(title_loads == titles + 1, "one Title load when the finish frame also changes scene")
	check(not is_instance_valid(intro), "that intro is freed too")
