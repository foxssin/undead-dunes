extends SceneTree

# Screenshot captures of Delete Savegame (Title > Options > Controls): the
# page scrolled to the red button, the first and the final confirmation and
# the result, in English, German and Polish, at 1280x720 and at the minimum
# window size 640x480, plus the pseudo locale and a failure result. Not a
# pass/fail suite for pixels: a human reviews the images; it only reports
# whether every capture was written. Versioned test tool, never exported.
#
# Progress runs on a GameProgress lease with an in-memory store
# (MemoryProfileStore): no file of the real profile is read or written.
# Settings run on the GameInput / GameLocale / GameAudio leases.
#
# Run with a rendering device (not --headless), from the project root:
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/delete_savegame_visual.gd [-- --out=<folder>]
# Default output: tests/output/delete_savegame/ (git-ignored).

const TestPaths := preload("res://tests/support/test_paths.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ARM_WAIT := 0.75
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480)]

var written := 0
var missing := 0


func _initialize() -> void:
	run.call_deferred()


func settle() -> void:
	for index in range(8):
		await process_frame
	await RenderingServer.frame_post_draw


func capture(label: String) -> void:
	await settle()
	var path := TestPaths.output_file("delete_savegame", "delete-savegame-" + label + ".png")
	root.get_texture().get_image().save_png(path)
	if FileAccess.file_exists(path):
		written += 1
	else:
		missing += 1
		print("MISSING CAPTURE: ", path)


func tap_key(physical: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = physical
	event.keycode = physical
	event.pressed = true
	Input.parse_input_event(event)
	for index in range(2):
		await process_frame
	event = event.duplicate()
	event.pressed = false
	Input.parse_input_event(event)
	for index in range(3):
		await process_frame


func _seeded_lease(gp: Node) -> void:
	# An in-memory profile with some progress, so a deletion has something
	# to remove. Never a file.
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	var profile := ProfileData.create(ProfileOwner.local_owner())
	profile.add_counter(ProgressMetrics.RUNS_COMPLETED, 4)
	profile.revision = 2
	store.save_profile(profile)
	gp.begin_debug_lease({"store": store})


func _open_controls() -> Control:
	change_scene_to_file(TITLE_SCENE)
	await settle()
	current_scene._open_options()
	current_scene.audio_options._open_controls()
	await settle()
	return current_scene.audio_options.controls_menu


func run() -> void:
	var gi := root.get_node("GameInput")
	var gl := root.get_node("GameLocale")
	var ga := root.get_node("GameAudio")
	var gp := root.get_node("GameProgress")
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gi.reset_settings()
	for window_size: Vector2i in SIZES:
		DisplayServer.window_set_size(window_size)
		for language in ["en", "de", "pl"]:
			gl.set_choice(language)
			_seeded_lease(gp)
			var label := "%s-%dx%d" % [language, window_size.x, window_size.y]
			var controls := await _open_controls()
			controls.erase_button.grab_focus()
			await capture(label + "-page")
			var modal: Control = controls.erase_modal
			await tap_key(KEY_ENTER)
			await create_timer(ARM_WAIT, true, false, true).timeout
			await capture(label + "-warn")
			modal.confirm_button.grab_focus()
			await tap_key(KEY_ENTER)
			await create_timer(ARM_WAIT, true, false, true).timeout
			await capture(label + "-final")
			modal.confirm_button.grab_focus()
			await tap_key(KEY_ENTER)
			await capture(label + "-result")
			await tap_key(KEY_ESCAPE)
			controls.close()
			gp.end_debug_lease()
	# Pseudo locale (+35 %) at the minimum window size, and a failure result.
	DisplayServer.window_set_size(Vector2i(640, 480))
	gl.set_choice("en")
	gl.enable_pseudo_locale()
	gl.set_locale_now("en_XA")
	_seeded_lease(gp)
	var pseudo_controls := await _open_controls()
	pseudo_controls.erase_button.grab_focus()
	await tap_key(KEY_ENTER)
	await capture("pseudo-640x480-warn")
	pseudo_controls.erase_modal.show_result(&"failed")
	await capture("pseudo-640x480-failed")
	await tap_key(KEY_ESCAPE)
	pseudo_controls.close()
	gp.end_debug_lease()
	gl.set_locale_now("en")
	gl.disable_pseudo_locale()
	DisplayServer.window_set_size(Vector2i(1280, 720))
	change_scene_to_file(TITLE_SCENE)
	await settle()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases -= 1
	ga.stop_music(0.0)
	ga.stop_all_sfx()
	await create_timer(0.3).timeout
	print("DELETE SAVEGAME VISUAL CAPTURES COMPLETE written=", written, " missing=", missing)
	quit(1 if missing > 0 else 0)
