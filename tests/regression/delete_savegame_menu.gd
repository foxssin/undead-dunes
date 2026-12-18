extends SceneTree

# ---------------------------------------------------------------------------
# Delete Savegame menu regression (docs/ARCHITECTURE.md "Delete savegame").
#
#   placement   the red button exists only on the Title's Options > Controls
#               page (bottom of the scrolled page, scrolled into view, focus
#               chain), never on the Pause menu's Controls page of a running
#               Arena; only TitleScreen enables it (source scan)
#   keyboard    open; while disarmed the red button is disabled and not
#               focusable, forced confirm attempts are ignored, and a
#               physical early Right + Enter can only press Cancel (closes,
#               nothing advanced or deleted; re-opened) on BOTH steps; focus
#               trap, Escape cancels and restores focus; once armed, Cancel
#               keeps the focus and Left/Right (wrapping) reach the red
#               button on both steps; result, Close restores focus, exactly
#               one deletion
#   controller  the same with synthetic pad events (A / B / D-pad), incl. an
#               early D-pad right staying on Cancel and armed D-pad
#               navigation on both steps
#   mouse       click to open, double clicks ignored before arming, clicks
#               outside the panel never reach the page behind, click through
#               both confirmations
#   outcomes    I/O failure, read-only profile (no confirmation offered), a
#               protected file appearing while the prompt is open
#   session     fresh profile and RunSession choices immediately (Title mode
#               dropdown re-synced), fresh again after a restart
#   texts       EN/DE/PL rendered texts, every message translated
#   layout      dialog and Controls page fit 1280x720 in the pseudo locale
#
# ISOLATION: GameInput / GameLocale / GameAudio debug leases for the whole
# run; GameProgress always runs on a lease whose store is an isolated
# fixture folder below res://tests/output/ (deleted again). The real profile
# and settings files are compared (existence, modification time) before and
# after. Autoloads are fetched from /root (SceneTree scripts are parsed
# before autoload names exist); scenes and menu scripts load at runtime.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/delete_savegame_menu.gd
# Prints "DELETE SAVEGAME MENU checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const MODAL_SCRIPT := "res://scripts/ui/menus/delete_save_modal.gd"
const FAULTY_STORE := "res://tests/fixtures/faulty_profile_store.gd"
const FIXTURE_ROOT := "res://tests/output/delete_savegame_menu"
const REAL_PATHS := ["user://input_settings.cfg", "user://audio_settings.cfg", "user://locale_settings.cfg",
	"user://profiles/local/profile.json", "user://profiles/local/profile.json.tmp",
	"user://profiles/local/profile.backup.json", "user://profiles/local/profile.erase.json"]
const PAD := 5
const ARM_WAIT := 0.75
const STEP_WARN := 1
const STEP_FINAL := 2
const STEP_RESULT := 3
const MIN_CHECKS := 110

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var local: ProfileOwner


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func _initialize() -> void:
	_run.call_deferred()


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func seconds(value: float) -> void:
	await create_timer(value, true, false, true).timeout


func tap_key(physical: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = physical
	event.keycode = physical
	event.pressed = true
	Input.parse_input_event(event)
	await frames(2)
	event = event.duplicate()
	event.pressed = false
	Input.parse_input_event(event)
	await frames(3)


func tap_pad(button: JoyButton) -> void:
	var event := InputEventJoypadButton.new()
	event.device = PAD
	event.button_index = button
	event.pressed = true
	Input.parse_input_event(event)
	await frames(2)
	event = event.duplicate()
	event.pressed = false
	Input.parse_input_event(event)
	await frames(3)


func click_at(point: Vector2) -> void:
	# A left click at a LOGICAL canvas point through the viewport's GUI input.
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion, true)
	await frames(1)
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
	await frames(3)


func _center(control: Control) -> Vector2:
	return control.get_global_rect().get_center()


func _run() -> void:
	gi = root.get_node_or_null("/root/GameInput")
	gl = root.get_node_or_null("/root/GameLocale")
	ga = root.get_node_or_null("/root/GameAudio")
	gp = root.get_node_or_null("/root/GameProgress")
	session = root.get_node_or_null("/root/RunSession")
	check(gi != null and gl != null and ga != null and gp != null and session != null, "autoloads present")
	if gi == null or gl == null or ga == null or gp == null or session == null:
		quit(1)
		return
	local = ProfileOwner.local_owner()
	var real_before := _real_stamps()
	_remove_tree(ProjectSettings.globalize_path(FIXTURE_ROOT))
	gi.call("begin_debug_lease")
	gl.call("begin_debug_lease")
	ga.debug_persistence_leases += 1
	gi.call("reset_settings")
	gl.call("set_choice", "en")
	var input_saves: int = gi.save_count

	_test_only_title_enables()
	await _test_pause_has_no_button()
	await _test_keyboard_flow()
	await _test_controller_flow()
	await _test_mouse_flow()
	await _test_failure_and_refusals()
	await _test_locales()
	await _test_layout_budget()

	check(gi.save_count == input_saves, "no input settings file was written")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	gl.call("set_choice", "en")
	gl.call("end_debug_lease")
	gi.call("end_debug_lease")
	ga.debug_persistence_leases -= 1
	_remove_tree(ProjectSettings.globalize_path(FIXTURE_ROOT))
	check(_real_stamps() == real_before, "the real profile and settings files were neither created nor changed")
	check(checks >= MIN_CHECKS, "suite ran its minimum number of checks (%d)" % checks)
	print("DELETE SAVEGAME MENU checks=", checks, " failures=", failures)
	quit(1 if failures > 0 else 0)


# ---------------------------------------------------------------- helpers --

func _real_stamps() -> Dictionary:
	var stamps := {}
	for path: String in REAL_PATHS:
		stamps[path] = "present:%d" % FileAccess.get_modified_time(path) if FileAccess.file_exists(path) else "missing"
	return stamps


func _remove_tree(absolute: String) -> void:
	if not DirAccess.dir_exists_absolute(absolute):
		return
	for directory in DirAccess.get_directories_at(absolute):
		_remove_tree(absolute.path_join(directory))
	for file_name in DirAccess.get_files_at(absolute):
		DirAccess.remove_absolute(absolute.path_join(file_name))
	DirAccess.remove_absolute(absolute)


func _sample_profile(revision: int) -> ProfileData:
	var profile := ProfileData.create(local)
	profile.add_counter(ProgressMetrics.RUNS_COMPLETED, 7)
	profile.grant_achievement(&"first_run_completed")
	profile.revision = revision
	return profile


func _seeded_store(case_name: String):
	var store = load(FAULTY_STORE).new(local, FIXTURE_ROOT.path_join(case_name))
	store.wipe()
	check(store.save_profile(_sample_profile(3)) == OK and store.save_profile(_sample_profile(4)) == OK,
		"%s: fixture profile seeded" % case_name)
	return store


func _future_text() -> String:
	var data: Dictionary = JSON.parse_string(ProfileCodec.encode(_sample_profile(9)))
	data["schema_version"] = ProfileCodec.SCHEMA_VERSION + 1
	return JSON.stringify(data)


func _files_of(store) -> Dictionary:
	var result := {}
	var absolute := ProjectSettings.globalize_path(store.root)
	if DirAccess.dir_exists_absolute(absolute):
		for file_name in DirAccess.get_files_at(absolute):
			result[file_name] = FileAccess.get_file_as_string(absolute.path_join(file_name))
	return result


func _open_title_controls() -> Control:
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	var title := current_scene
	title._open_options()
	await frames(2)
	title.audio_options._open_controls()
	await frames(3)
	return title.audio_options.controls_menu


func _focused() -> Control:
	return root.get_viewport().gui_get_focus_owner()


func _check_deleted(store, label: String) -> void:
	for file_name in ProfileStore.erase_artifact_names():
		check(not FileAccess.file_exists(store.root.path_join(file_name)), "%s: %s deleted" % [label, file_name])
	check(not FileAccess.file_exists(store.erase_marker_path()), "%s: no marker left" % label)
	var profile: ProfileData = gp.get_profile()
	check(profile.is_empty_progress() and profile.revision == 0 and not gp.dirty, "%s: live profile fresh immediately" % label)
	check(int(session.selected_mode) == 0 and int(session.selected_character) == 0 and session.selected_map_id == &"desert_dunes"
		and session.selected_ultimates.is_empty(), "%s: RunSession choices reset" % label)


func _check_restart_fresh(store, label: String) -> void:
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": load(FAULTY_STORE).new(local, store.root)})
	check(int(gp.load_status) == ProfileStore.LoadStatus.EMPTY and (gp.get_profile() as ProfileData).is_empty_progress(),
		"%s: still fresh after a restart" % label)
	gp.end_debug_lease()


# -------------------------------------------------------------- placement --

func _test_only_title_enables() -> void:
	var callers := PackedStringArray()
	var stack: Array[String] = ["res://scripts"]
	while not stack.is_empty():
		var folder: String = stack.pop_back()
		for directory in DirAccess.get_directories_at(folder):
			stack.append(folder.path_join(directory))
		for file_name in DirAccess.get_files_at(folder):
			if file_name.ends_with(".gd") and FileAccess.get_file_as_string(folder.path_join(file_name)).contains("enable_profile_erase"):
				callers.append(file_name)
	callers.sort()
	check(callers == PackedStringArray(["audio_options.gd", "controls_menu.gd", "title_screen.gd"]),
		"only the Title (via Options -> Controls) enables Delete Savegame: %s" % str(callers))
	var modal_script: GDScript = load(MODAL_SCRIPT)
	var constants: Dictionary = modal_script.get_script_constant_map()
	check(float(constants.get("ARM_SECONDS", 0.0)) >= 0.3, "the arming delay is a constant of at least 0.3 s")
	var bypass := false
	for property: Dictionary in modal_script.get_script_property_list():
		var property_name := String(property.name).to_lower()
		if property_name.contains("skip") or property_name.contains("bypass") or property_name.contains("test"):
			bypass = true
	check(not bypass, "the dialog has no property that could skip a confirmation")


func _test_pause_has_no_button() -> void:
	var store = _seeded_store("pause")
	gp.begin_debug_lease({"store": store})
	session.selected_character = 0
	change_scene_to_file(ARENA_SCENE)
	await frames(8)
	var arena := current_scene
	arena.toggle_pause()
	await frames(3)
	var options: Control = arena.pause_menu.options
	options.present()
	await frames(2)
	options._open_controls()
	await frames(3)
	var controls: Control = options.controls_menu
	check(paused and controls.visible, "pause: the Controls page is open over the paused run")
	check(controls.erase_button == null and controls.erase_modal == null, "pause: no Delete Savegame button or dialog")
	check(arena.find_child("DeleteSavegameButton", true, false) == null and arena.find_child("DeleteSaveModal", true, false) == null,
		"pause: no Delete Savegame node anywhere in the Arena")
	check(not controls.get_focus_chain().has(null) and controls.get_focus_chain().back() == controls.back_button,
		"pause: the focus chain ends with Reset / Back as before")
	var before := _files_of(store)
	check(StringName(gp.erase_local_progress().result) == &"refused_context", "pause: the service refuses mid-run")
	check(_files_of(store) == before, "pause: nothing deleted")
	controls.close()
	options.close()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gp.end_debug_lease()


# --------------------------------------------------------------- keyboard --

func _test_keyboard_flow() -> void:
	var store = _seeded_store("keyboard")
	gp.begin_debug_lease({"store": store})
	session.selected_mode = 1
	session.selected_character = 2
	session.selected_map_id = &"necropolis"
	session.set_ultimate(0, &"some_ultimate")
	var controls := await _open_title_controls()
	var title := current_scene
	check(title.mode_selector.get_selected_id() == 1, "keyboard: the title shows the chosen mode first")
	var button: Button = controls.erase_button
	var modal: Control = controls.erase_modal
	check(button != null and modal != null, "title: Delete Savegame exists on the Title's Controls page")
	if button == null or modal == null:
		gp.end_debug_lease()
		return
	# The caption is a stable key shown through the Button's auto translation
	# (the title runs in English here).
	check(button.text == "controls.delete_savegame" and LocText.source(button.text) == "Delete Savegame"
		and button.can_auto_translate() and button.tr(button.text) == "Delete Savegame", "title: button caption")
	var normal := button.get_theme_stylebox("normal") as StyleBoxFlat
	check(normal != null and normal.bg_color.r > 0.5 and normal.bg_color.g < 0.2 and normal.bg_color.b < 0.2,
		"title: the button is distinctly red")
	check(controls.scroll.is_ancestor_of(button), "title: the button sits on the scrolled page")
	var chain: Array = controls.get_focus_chain()
	check(chain.find(button) == chain.find(controls.reset_button) - 1 and chain.back() == controls.back_button,
		"title: focus order ... -> Delete Savegame -> Reset -> Back")
	check(chain.find(button) == chain.find(controls.key_buttons[&"ultimate"]) + 1, "title: it follows the last binding")
	controls.reset_button.grab_focus()
	await frames(2)
	await tap_key(KEY_UP)
	check(button.has_focus(), "keyboard: Up from Reset reaches Delete Savegame")
	await frames(3)
	check(controls.scroll.scroll_vertical > 0, "keyboard: the page scrolled to the button")
	check(controls.scroll.get_global_rect().grow(2.0).encloses(button.get_global_rect()), "keyboard: the button is fully visible")
	var attempts: int = gp.erase_attempts
	var before := _files_of(store)
	# Open: the red button starts disarmed AND disabled.
	await tap_key(KEY_ENTER)
	check(modal.is_open() and int(modal.step) == STEP_WARN, "keyboard: Enter opens the first confirmation")
	check(modal.cancel_button.has_focus(), "keyboard: Cancel has the initial focus")
	check(modal.confirm_button.disabled and not modal.is_armed(), "keyboard: the red confirmation starts disarmed")
	check(controls.back_button.focus_mode == Control.FOCUS_NONE, "keyboard: the page behind cannot take focus")
	# Keep the scripted early presses inside the disarm window (this only
	# LENGTHENS the delay; nothing can shorten or skip it).
	modal._opened_msec = Time.get_ticks_msec()
	# Disarmed guard 1: the disabled red button cannot take focus.
	check(not MenuFocus.can_focus(modal.confirm_button), "keyboard: the disarmed red button is not focusable")
	# Disarmed guard 2: an explicit forced attempt (signal and handler) is ignored.
	var ignored_before: int = modal.early_presses_ignored
	modal.confirm_button.pressed.emit()
	modal._on_confirm()
	check(int(modal.step) == STEP_WARN and int(modal.confirm_requests) == 0
		and int(modal.early_presses_ignored) == ignored_before + 2, "keyboard: forced confirm attempts while disarmed are ignored")
	# A physical early Right cannot reach the disabled button, so the early
	# Enter can only press Cancel: the dialog closes, nothing advances.
	await tap_key(KEY_RIGHT)
	check(not modal.is_armed() and modal.cancel_button.has_focus(), "keyboard: an early Right stays on Cancel")
	await tap_key(KEY_ENTER)
	check(not modal.is_open() and int(modal.confirm_requests) == 0, "keyboard: an early Enter can only cancel, never advance")
	check(int(gp.erase_attempts) == attempts and _files_of(store) == before, "keyboard: the early Enter deleted nothing")
	check(button.has_focus(), "keyboard: the early cancel returns focus to the button")
	# Re-open for the focus trap and Escape.
	await tap_key(KEY_ENTER)
	check(modal.is_open() and int(modal.step) == STEP_WARN and modal.cancel_button.has_focus(),
		"keyboard: re-opened on Cancel")
	# Focus trap.
	var trapped := true
	for key: Key in [KEY_RIGHT, KEY_LEFT, KEY_UP, KEY_DOWN, KEY_RIGHT, KEY_UP]:
		await tap_key(key)
		trapped = trapped and (_focused() == modal.cancel_button or _focused() == modal.confirm_button)
	check(trapped and modal.is_open(), "keyboard: focus stays on the dialog's two buttons")
	# Escape cancels and restores focus; Escape is not seen by the page.
	await tap_key(KEY_ESCAPE)
	check(not modal.is_open() and controls.visible and title.audio_options.visible, "keyboard: Escape closes only the dialog")
	check(button.has_focus(), "keyboard: focus returns to Delete Savegame")
	check(int(gp.erase_attempts) == attempts and _files_of(store) == before, "keyboard: cancelling deletes nothing")
	check(controls.back_button.focus_mode != Control.FOCUS_NONE, "keyboard: the page is focusable again")
	# Armed navigation, first step: arming relinks Left/Right without moving focus.
	await tap_key(KEY_ENTER)
	await seconds(ARM_WAIT)
	check(modal.is_armed() and not modal.confirm_button.disabled, "keyboard: armed after the delay")
	check(modal.cancel_button.has_focus(), "keyboard: arming never steals focus from Cancel")
	await tap_key(KEY_RIGHT)
	check(modal.confirm_button.has_focus(), "keyboard: Right reaches the armed red button")
	await tap_key(KEY_LEFT)
	check(modal.cancel_button.has_focus(), "keyboard: Left returns to Cancel")
	await tap_key(KEY_LEFT)
	check(modal.confirm_button.has_focus(), "keyboard: Left wraps to the red button")
	await tap_key(KEY_ENTER)
	check(int(modal.step) == STEP_FINAL and modal.cancel_button.has_focus(), "keyboard: second confirmation, Cancel focused")
	check(modal.title_label.text == "ARE YOU SURE?" and not modal.is_armed() and modal.confirm_button.disabled,
		"keyboard: the final step re-arms (disabled again)")
	check(int(gp.erase_attempts) == attempts, "keyboard: nothing deleted after the first confirmation")
	# Final step, disarmed: a forced attempt is ignored; a physical early
	# Right + Enter can only press Cancel (one press never passes both steps).
	modal._opened_msec = Time.get_ticks_msec()
	ignored_before = modal.early_presses_ignored
	modal._on_confirm()
	check(int(modal.step) == STEP_FINAL and int(modal.confirm_requests) == 0
		and int(modal.early_presses_ignored) == ignored_before + 1, "keyboard: a forced final confirm while disarmed is ignored")
	await tap_key(KEY_RIGHT)
	check(modal.cancel_button.has_focus(), "keyboard: an early Right on the final step stays on Cancel")
	await tap_key(KEY_ENTER)
	check(not modal.is_open() and int(modal.confirm_requests) == 0, "keyboard: one press never passes both steps (early Enter cancels)")
	check(int(gp.erase_attempts) == attempts and _files_of(store) == before and button.has_focus(),
		"keyboard: the early final Enter deleted nothing, focus restored")
	# Re-open and pass both steps with armed navigation.
	await tap_key(KEY_ENTER)
	check(modal.is_open() and int(modal.step) == STEP_WARN, "keyboard: re-opened for the deletion")
	await seconds(ARM_WAIT)
	await tap_key(KEY_RIGHT)
	check(modal.confirm_button.has_focus(), "keyboard: Right reaches the armed red button again")
	await tap_key(KEY_ENTER)
	check(int(modal.step) == STEP_FINAL and modal.cancel_button.has_focus(), "keyboard: final step on Cancel again")
	await seconds(ARM_WAIT)
	check(modal.is_armed() and not modal.confirm_button.disabled and modal.cancel_button.has_focus(),
		"keyboard: the final step armed, Cancel keeps the focus")
	await tap_key(KEY_RIGHT)
	check(modal.confirm_button.has_focus(), "keyboard: Right reaches the armed final red button")
	await tap_key(KEY_ENTER)
	check(int(modal.step) == STEP_RESULT and modal.result_code == &"erased", "keyboard: deleted (%s)" % modal.result_code)
	check(int(modal.confirm_requests) == 1 and int(gp.erase_attempts) == attempts + 1, "keyboard: exactly one deletion")
	check(modal.title_label.text == "SAVEGAME DELETED" and not modal.confirm_button.visible and modal.cancel_button.has_focus(),
		"keyboard: the result is shown with Close focused")
	check(modal.cancel_button.text == "Close", "keyboard: Close caption")
	_check_deleted(store, "keyboard")
	check(title.mode_selector.get_selected_id() == 0, "keyboard: the Title's mode dropdown shows the fresh default")
	await tap_key(KEY_ENTER)
	check(not modal.is_open() and button.has_focus() and int(gp.erase_attempts) == attempts + 1,
		"keyboard: Close returns to the button without another deletion")
	controls.close()
	await frames(2)
	_check_restart_fresh(store, "keyboard")


# ------------------------------------------------------------- controller --

func _test_controller_flow() -> void:
	var store = _seeded_store("controller")
	gp.begin_debug_lease({"store": store})
	var controls := await _open_title_controls()
	var button: Button = controls.erase_button
	var modal: Control = controls.erase_modal
	gi.call("_on_pad_activity", PAD)
	button.grab_focus()
	await frames(3)
	var before := _files_of(store)
	await tap_pad(JOY_BUTTON_A)
	check(modal.is_open() and modal.cancel_button.has_focus(), "controller: A opens the dialog on Cancel")
	modal._opened_msec = Time.get_ticks_msec()
	await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	check(not modal.is_armed() and modal.cancel_button.has_focus(), "controller: an early D-pad right stays on Cancel")
	await tap_pad(JOY_BUTTON_B)
	check(not modal.is_open() and controls.visible and button.has_focus(), "controller: B cancels and restores focus")
	check(_files_of(store) == before, "controller: cancelling deletes nothing")
	await tap_pad(JOY_BUTTON_A)
	await seconds(ARM_WAIT)
	check(modal.is_armed() and modal.cancel_button.has_focus(), "controller: armed, Cancel keeps the focus")
	await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	check(modal.confirm_button.has_focus(), "controller: D-pad right reaches the red button")
	await tap_pad(JOY_BUTTON_DPAD_LEFT)
	check(modal.cancel_button.has_focus(), "controller: D-pad left returns to Cancel")
	await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	await tap_pad(JOY_BUTTON_A)
	check(int(modal.step) == STEP_FINAL and modal.cancel_button.has_focus(), "controller: second confirmation on Cancel")
	await tap_pad(JOY_BUTTON_B)
	check(not modal.is_open() and button.has_focus() and _files_of(store) == before, "controller: B cancels the final step too")
	await tap_pad(JOY_BUTTON_A)
	await seconds(ARM_WAIT)
	await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	check(modal.confirm_button.has_focus(), "controller: D-pad right reaches the red button again")
	await tap_pad(JOY_BUTTON_A)
	check(int(modal.step) == STEP_FINAL and modal.cancel_button.has_focus(), "controller: final step on Cancel")
	await seconds(ARM_WAIT)
	check(modal.is_armed() and modal.cancel_button.has_focus(), "controller: final step armed, Cancel keeps the focus")
	await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	check(modal.confirm_button.has_focus(), "controller: D-pad right reaches the armed final red button")
	await tap_pad(JOY_BUTTON_A)
	check(int(modal.step) == STEP_RESULT and modal.result_code == &"erased", "controller: deleted")
	_check_deleted(store, "controller")
	await tap_pad(JOY_BUTTON_B)
	check(not modal.is_open() and button.has_focus() and controls.visible, "controller: B closes the result, focus restored")
	controls.close()
	await frames(2)
	_check_restart_fresh(store, "controller")


# ------------------------------------------------------------------ mouse --

func _test_mouse_flow() -> void:
	var store = _seeded_store("mouse")
	gp.begin_debug_lease({"store": store})
	var controls := await _open_title_controls()
	var button: Button = controls.erase_button
	var modal: Control = controls.erase_modal
	button.grab_focus()
	await frames(4)
	var before := _files_of(store)
	await click_at(_center(button))
	check(modal.is_open() and int(modal.step) == STEP_WARN, "mouse: a click opens the dialog")
	# A double click on the red button before arming does nothing.
	await click_at(_center(modal.confirm_button))
	await click_at(_center(modal.confirm_button))
	check(int(modal.step) == STEP_WARN and int(modal.confirm_requests) == 0, "mouse: a fast double click is ignored")
	# Clicks outside the panel never reach the page behind it.
	await click_at(_center(controls.back_button))
	await click_at(Vector2(4, 4))
	check(modal.is_open() and controls.visible, "mouse: no click-through to the Controls page")
	await seconds(ARM_WAIT)
	await click_at(_center(modal.confirm_button))
	check(int(modal.step) == STEP_FINAL, "mouse: first confirmation clicked")
	await click_at(_center(modal.confirm_button))
	check(int(modal.step) == STEP_FINAL and _files_of(store) == before, "mouse: a second quick click does not delete")
	await click_at(_center(modal.cancel_button))
	check(not modal.is_open() and button.has_focus() and _files_of(store) == before, "mouse: Cancel click restores focus")
	await click_at(_center(button))
	await seconds(ARM_WAIT)
	await click_at(_center(modal.confirm_button))
	await seconds(ARM_WAIT)
	await click_at(_center(modal.confirm_button))
	check(int(modal.step) == STEP_RESULT and modal.result_code == &"erased" and int(modal.confirm_requests) == 1,
		"mouse: deleted exactly once")
	_check_deleted(store, "mouse")
	await click_at(_center(modal.cancel_button))
	check(not modal.is_open() and controls.visible, "mouse: Close click closes the result")
	controls.close()
	await frames(2)
	_check_restart_fresh(store, "mouse")


# --------------------------------------------------------------- outcomes --

func _confirm_both(modal: Control) -> void:
	await seconds(ARM_WAIT)
	modal.confirm_button.grab_focus()
	await tap_key(KEY_ENTER)
	await seconds(ARM_WAIT)
	modal.confirm_button.grab_focus()
	await tap_key(KEY_ENTER)


func _test_failure_and_refusals() -> void:
	# An I/O failure: real error UI, nothing changed, progress kept.
	var store = _seeded_store("failure")
	gp.begin_debug_lease({"store": store})
	var controls := await _open_title_controls()
	var modal: Control = controls.erase_modal
	var before := _files_of(store)
	store.fail_writes = true
	controls.erase_button.grab_focus()
	await tap_key(KEY_ENTER)
	await _confirm_both(modal)
	store.fail_writes = false
	check(int(modal.step) == STEP_RESULT and modal.result_code == &"failed", "failure: the error is shown")
	check(modal.title_label.text == "SAVEGAME NOT DELETED", "failure: title says nothing was deleted")
	check(modal.result_label.text == "The savegame could not be deleted. Nothing was changed.", "failure: the real reason")
	check(_files_of(store) == before and (gp.get_profile() as ProfileData).get_counter(ProgressMetrics.RUNS_COMPLETED) == 7,
		"failure: files and live progress kept")
	await tap_key(KEY_ESCAPE)
	check(not modal.is_open() and controls.erase_button.has_focus(), "failure: Escape closes the result")
	# A protected file appearing while the prompt is open.
	controls.erase_button.grab_focus()
	await tap_key(KEY_ENTER)
	store.write_raw(ProfileStore.BACKUP_FILE, _future_text())
	var protected_before := _files_of(store)
	await _confirm_both(modal)
	check(modal.result_code == &"refused_protected", "protected: a newer file found at the final confirmation refuses")
	check(_files_of(store) == protected_before and int(gp.state) == 3, "protected: nothing deleted, profile now read-only")
	await tap_key(KEY_ENTER)
	# A read-only profile offers no confirmation at all.
	controls.erase_button.grab_focus()
	await tap_key(KEY_ENTER)
	check(modal.is_open() and int(modal.step) == STEP_RESULT and modal.result_code == &"refused_read_only"
		and not modal.confirm_button.visible, "read-only: the refusal is shown directly")
	await tap_key(KEY_ESCAPE)
	check(_files_of(store) == protected_before, "read-only: nothing deleted")
	controls.close()
	await frames(2)
	gp.end_debug_lease()


# ------------------------------------------------------------------ texts --

func _test_locales() -> void:
	var store = _seeded_store("locales")
	gp.begin_debug_lease({"store": store})
	var expected := {
		"en": ["DELETE SAVEGAME?", "Unlocked characters and worlds", "Continue to deletion", "ARE YOU SURE?", "Delete permanently"],
		"de": ["SPIELSTAND LÖSCHEN?", "Freigeschaltete Charaktere und Welten", "Weiter zum Löschen", "BIST DU SICHER?", "Endgültig löschen"],
		"pl": ["USUNĄĆ ZAPIS GRY?", "Odblokowane postacie i światy", "Przejdź do usuwania", "CZY NA PEWNO?", "Usuń na zawsze"],
	}
	for language: String in expected:
		gl.call("set_choice", language)
		var controls := await _open_title_controls()
		var modal: Control = controls.erase_modal
		var texts: Array = expected[language]
		controls.erase_button.grab_focus()
		await tap_key(KEY_ENTER)
		check(modal.title_label.text == texts[0] and modal.list_label.text.contains(texts[1])
			and modal.confirm_button.text == texts[2], "%s: first confirmation rendered" % language)
		check(modal.kept_label.visible and not modal.kept_label.text.is_empty(), "%s: what is kept is stated" % language)
		await seconds(ARM_WAIT)
		modal.confirm_button.grab_focus()
		await tap_key(KEY_ENTER)
		check(modal.title_label.text == texts[3] and modal.confirm_button.text == texts[4], "%s: final confirmation rendered" % language)
		await tap_key(KEY_ESCAPE)
		check(not modal.is_open() and _files_of(store).has(ProfileStore.PRIMARY_FILE), "%s: cancelled, nothing deleted" % language)
		controls.close()
		await frames(2)
	gl.call("set_choice", "en")
	# Every message the dialog can show is translated in DE and PL.
	var modal_script: GDScript = load(MODAL_SCRIPT)
	# The script constant is a READ-ONLY typed array (Array() would alias it):
	# copy it into a fresh, mutable list before appending.
	var deleted_items: Array = Array(modal_script.get_script_constant_map().get("DELETED_ITEMS", [])).duplicate()
	var sources: Array = []
	# Every entry is a stable message key (never English text): the deleted
	# items and outcome messages come from the modal script, the fixed dialog
	# texts are listed with their independent English wording (en.po msgstr).
	sources.append_array(deleted_items)
	check(deleted_items.size() == 6, "every deleted-item line is listed (%d)" % deleted_items.size())
	for code: StringName in [&"erased", &"erased_pending", &"refused_context", &"refused_read_only", &"refused_protected",
			&"refused_scope", &"failed"]:
		sources.append(String(modal_script.call(&"message_for", code)))
	var fixed_texts := {
		"controls.delete_savegame": "Delete Savegame",
		"controls.deletes_all_local_progress_on": "Deletes all local progress on this computer. Settings are kept.",
		"controls.delete_savegame_caps": "DELETE SAVEGAME?",
		"controls.this_permanently_deletes_following_from": "This permanently deletes the following from this computer:",
		"controls.kept_your_settings_controls_audio":
			"Kept: your settings (controls, audio and language). Achievements unlocked on a gaming platform are not affected.",
		"controls.continue_to_deletion": "Continue to deletion",
		"controls.are_you_sure": "ARE YOU SURE?",
		"controls.delete_permanently": "Delete permanently",
		"controls.savegame_deleted": "SAVEGAME DELETED",
		"controls.savegame_not_deleted": "SAVEGAME NOT DELETED",
		"controls.this_cannot_be_undone_your":
			"This cannot be undone. Your progress will be deleted permanently and the game starts fresh.",
		"prompt.cancel": "Cancel", "skill.close": "Close", "prompt.navigate": "Navigate", "prompt.select": "Select"}
	var wrong_source := PackedStringArray()
	for key: String in fixed_texts:
		sources.append(key)
		if LocText.source(key) != String(fixed_texts[key]):
			wrong_source.append(key)
	check(wrong_source.is_empty(), "every fixed dialog key has its exact English text %s" % wrong_source)
	check(sources.size() >= 28, "every dialog message is listed (%d)" % sources.size())
	var unique := {}
	for source: String in sources:
		unique[source] = true
	check(unique.size() == sources.size(), "every listed dialog message is distinct (%d)" % unique.size())
	var english := TranslationServer.get_translation_object("en")
	var english_missing := PackedStringArray()
	for source: String in sources:
		var english_text := String(english.get_message(source)) if english != null else ""
		if not LocText.is_key(source) or english_text.is_empty() or english_text == source:
			english_missing.append(source)
	check(english != null and english_missing.is_empty(), "en lists every Delete Savegame message %s" % english_missing)
	for language in ["de", "pl"]:
		var catalog := TranslationServer.get_translation_object(language)
		var missing := PackedStringArray()
		for source: String in sources:
			var translated := String(catalog.get_message(source)) if catalog != null else ""
			if translated.is_empty() or translated == source or translated == LocText.source(source):
				missing.append(source)
		check(catalog != null and missing.is_empty(), "%s translates every Delete Savegame message %s" % [language, missing])
	gp.end_debug_lease()


func _test_layout_budget() -> void:
	# The pseudo locale (+35 %) on the tightest virtual canvas (1280x720).
	var store = _seeded_store("layout")
	gp.begin_debug_lease({"store": store})
	gl.call("enable_pseudo_locale")
	gl.call("set_locale_now", "en_XA")
	var controls := await _open_title_controls()
	var modal: Control = controls.erase_modal
	var limit := Vector2(1280, 720)
	var page: Vector2 = controls.panel_root.get_combined_minimum_size()
	check(page.x <= limit.x and page.y <= limit.y, "pseudo: Controls page with the button fits 1280x720 (%s)" % page)
	controls.erase_button.grab_focus()
	await tap_key(KEY_ENTER)
	await frames(3)
	var panel := modal.find_child("Panel", true, false) as Control
	var dialog_size: Vector2 = panel.get_combined_minimum_size() if panel != null else Vector2(99999, 99999)
	check(dialog_size.x <= limit.x and dialog_size.y <= limit.y, "pseudo: the dialog fits 1280x720 (%s)" % dialog_size)
	var scroll: ScrollContainer = modal.scroll
	var focus_before := _focused()
	await tap_key(KEY_DOWN)
	check(_focused() == focus_before and modal.is_open(), "pseudo: Down scrolls the text without moving focus")
	var content_height: float = scroll.get_child(0).get_combined_minimum_size().y
	check(content_height <= scroll.size.y + 1.0 or scroll.scroll_vertical > 0, "pseudo: long text can be scrolled")
	await tap_key(KEY_ESCAPE)
	controls.close()
	await frames(2)
	gl.call("set_locale_now", "en")
	gl.call("disable_pseudo_locale")
	gp.end_debug_lease()
