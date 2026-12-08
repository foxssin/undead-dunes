extends SceneTree

# Startup Intro visual fixture: the real intro captured at readable opacity
# during its hold, then the real Title it opens, at 1280x720, 1152x648 and
# 640x480. Layout checks also run headless; PNG captures and pixel checks
# need a rendering device. Versioned test suite; never exported.
#
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/startup_intro_visual.gd [-- --out=<absolute folder>]
# Default output: tests/output/startup_intro_visual/ (git-ignored).
# Prints "SECTION <name>", "CAPTURE <name>" per capture, "SECTION <name>
# checks=N" totals and "STARTUP INTRO VISUAL captures=N checks=N failures=M
# sections=K/K" (captures=0 headless); exit 1 on any failure. The window is
# set (windowed mode) and re-verified right before every capture, also after
# the intro -> Title change, and every PNG must have exactly the requested
# pixel size; a wrong-sized frame fails and is saved only as
# "<name>.INVALID-<W>x<H>.png" (never resampled or cropped).

const Paths := preload("res://tests/support/test_paths.gd")
const INTRO_SCENE := "res://scenes/ui/menus/startup_intro.tscn"
const INTRO_SCRIPT := "res://scripts/ui/menus/startup_intro.gd"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const OUTPUT := "startup_intro_visual"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(1152, 648), Vector2i(640, 480)]
const SIGNET_LABELS := ["Center/Signet/ProjectName", "Center/Signet/TeamName"]
# Per size: intro 17, title 10 layout checks (pixel checks are extra and
# need a rendering device).
const SECTION_MINIMUMS := {"intro": 51, "title": 30}

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var fade_in := 0.4
var total_seconds := 2.0
var playing := -1
var finish_count := 0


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


func frames(count: int) -> void:
	for index in range(count):
		await process_frame


func wait_until(condition: Callable, max_msec: int) -> bool:
	var start := Time.get_ticks_msec()
	while not bool(condition.call()):
		if Time.get_ticks_msec() - start > max_msec:
			return bool(condition.call())
		await process_frame
	return true


func rendering() -> bool:
	return DisplayServer.get_name() != "headless"


func capture(file_name: String, expected: Vector2i) -> Image:
	# Grab the very next drawn frame (the intro hold is short). The image must
	# have exactly the requested pixel size: a capture taken after an external
	# resize/maximise fails here and is never saved under the valid name, and
	# it is never resampled or cropped to fake the size.
	print("CAPTURE ", file_name)
	if not rendering():
		return null
	var valid_path := Paths.output_file(OUTPUT, file_name + ".png")
	# A stale PNG from an earlier run must not stand in for this one.
	if FileAccess.file_exists(valid_path):
		DirAccess.remove_absolute(valid_path)
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(image != null, file_name + ": a capture image was produced")
	if image == null:
		return null
	var actual := image.get_size()
	check(actual == expected, "%s: the capture is really %dx%d pixels (got %dx%d; window %s, mode %d, root %s)" % [
		file_name, expected.x, expected.y, actual.x, actual.y, _window_size(), _window_mode(), root.size])
	if actual != expected:
		image.save_png(Paths.output_file(OUTPUT, "%s.INVALID-%dx%d.png" % [file_name, actual.x, actual.y]))
		return null
	image.save_png(valid_path)
	captures += 1
	return image


func _window_size() -> Vector2i:
	return DisplayServer.window_get_size() if rendering() else root.size


func _window_mode() -> int:
	return int(DisplayServer.window_get_mode()) if rendering() else -1


func set_window(size_value: Vector2i) -> bool:
	# Windowed mode first (a maximised/fullscreen window ignores a size
	# request), then the size; waits until the window and the root viewport
	# both report it, then lets containers sort. Returns whether it settled.
	if rendering():
		if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(size_value)
	root.size = size_value
	var settled := await wait_until(func() -> bool: return _window_size() == size_value and root.size == size_value, 2000)
	await frames(2)
	return settled and _window_size() == size_value and root.size == size_value


func settle_view(size_value: Vector2i, what: String) -> void:
	# Re-asserted right before every capture, including after the scene change.
	if rendering():
		var ok := _window_size() == size_value and root.size == size_value \
			and DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_WINDOWED
		if not ok:
			print("DIAG %s: window %s mode %d root %s before capture; re-applying %s" % [what, _window_size(),
				_window_mode(), root.size, size_value])
			ok = await set_window(size_value)
		check(ok, "%s: the window and root view are %dx%d before the capture (window %s, root %s)" % [what,
			size_value.x, size_value.y, _window_size(), root.size])


func is_title() -> bool:
	return current_scene != null and current_scene.scene_file_path == TITLE_SCENE


func _on_intro_finished(_reason: StringName) -> void:
	finish_count += 1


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
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gl.set_locale_now("en")
	session.set("debug_cli_consumed", true)
	var intro_script := load(INTRO_SCRIPT) as Script
	if intro_script != null:
		var constants := intro_script.get_script_constant_map()
		fade_in = float(constants.get("FADE_IN_SECONDS", fade_in))
		total_seconds = float(constants.get("TOTAL_SECONDS", total_seconds))
		var phases: Dictionary = constants.get("Phase", {})
		playing = int(phases.get("PLAYING", -1))
	for size_value in SIZES:
		await _size_pass(size_value)
	await set_window(Vector2i(1280, 720))
	session.set("debug_cli_consumed", saved_consumed)
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for section_name: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(SECTION_MINIMUMS[section_name])])
		else:
			complete += 1
	print("STARTUP INTRO VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _size_pass(size_value: Vector2i) -> void:
	var tag := "%dx%d" % [size_value.x, size_value.y]
	var window_ok := await set_window(size_value)
	await frames(2)
	begin("intro")
	check(window_ok, "%s: the window and root view settled at the requested size (window %s, root %s)" % [tag,
		_window_size(), root.size])
	ga.stop_music(0.0)
	finish_count = 0
	var intro := (load(INTRO_SCENE) as PackedScene).instantiate()
	intro.set("launch_args", PackedStringArray())
	intro.connect(&"finished", _on_intro_finished)
	change_scene_to_node(intro)
	await wait_until(func() -> bool: return current_scene == intro, 2000)
	await wait_until(func() -> bool: return is_instance_valid(intro) and float(intro.get("elapsed")) >= fade_in + 0.1, 3000)
	check(is_instance_valid(intro) and current_scene == intro, tag + ": the intro is shown during its hold")
	if not is_instance_valid(intro):
		return
	var view := root.get_visible_rect()
	var signet := intro.get_node("Center/Signet") as Control
	var backdrop := intro.get_node("Backdrop") as Control
	check(backdrop.get_global_rect().encloses(view), tag + ": the black backdrop covers the view")
	check(not _title_in_tree(), tag + ": no Title under the intro")
	check(ga.get_current_music_cue() != &"title", tag + ": no title music under the intro")
	var signet_rect := signet.get_global_rect()
	check(view.encloses(signet_rect), tag + ": the signet is inside the view")
	check(absf(signet_rect.get_center().x - view.get_center().x) <= 2.0, tag + ": the signet is centred horizontally")
	check(absf(signet_rect.get_center().y - view.get_center().y) <= 2.0, tag + ": the signet is centred vertically")
	for path: String in SIGNET_LABELS:
		var label := intro.get_node(path) as Label
		var rect := label.get_global_rect()
		check(view.encloses(rect), tag + ": inside the view: " + path)
		check(label.size.x + 0.5 >= label.get_minimum_size().x and label.size.y + 0.5 >= label.get_minimum_size().y,
			tag + ": not clipped: " + path)
		check(label.get_line_count() == 1 and not label.clip_text, tag + ": one unclipped line: " + path)
		check(absf(rect.get_center().x - view.get_center().x) <= 2.0, tag + ": centred: " + path)
	await settle_view(size_value, "intro-" + tag)
	var image := await capture("intro-" + tag, size_value)
	# The capture is only meaningful at readable opacity, still in the hold.
	check(is_instance_valid(intro) and signet.modulate.a >= 0.99, tag + ": captured at full signet opacity")
	check(is_instance_valid(intro) and int(intro.get("phase")) == playing and finish_count == 0,
		tag + ": captured while the intro is still playing")
	if image != null:
		_check_intro_pixels(image, tag)

	begin("title")
	check(await wait_until(is_title, int((total_seconds + 2.0) * 1000.0)), tag + ": the Title opens after the timeout")
	check(finish_count == 1, tag + ": the intro finished exactly once")
	if not is_title():
		return
	# The scene change must not have left the view at another size.
	await settle_view(size_value, "title-" + tag)
	await frames(8)
	var title := current_scene
	view = root.get_visible_rect()
	check(title.get_node_or_null("MarginContainer/VBoxContainer/Eyebrow") == null, tag + ": the project/team heading is gone")
	for path: String in ["MarginContainer/VBoxContainer/GameTitle", "MarginContainer/VBoxContainer/Subtitle",
			"MarginContainer/VBoxContainer/MenuButtons/NewGameButton", "MarginContainer/VBoxContainer/MenuButtons/QuitButton"]:
		var control := title.get_node(path) as Control
		check(control.is_visible_in_tree() and view.encloses(control.get_global_rect()), tag + ": visible in the view: " + path)
	var start := title.get("start_button") as Button
	check(start != null and start.has_focus(), tag + ": focus lands on Start")
	var indicator := title.get("indicator_left") as Control
	check(indicator != null and indicator.visible, tag + ": the focus indicator is shown")
	check(ga.get_current_music_cue() == &"title", tag + ": title music plays on the Title")
	await settle_view(size_value, "title-" + tag)
	var title_image := await capture("title-" + tag, size_value)
	if title_image != null:
		_check_title_pixels(title_image, tag)


func _title_in_tree() -> bool:
	for child in root.get_children():
		if child.scene_file_path == TITLE_SCENE:
			return true
	return false


func _luminance(color: Color) -> float:
	return 0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b


func _check_intro_pixels(image: Image, tag: String) -> void:
	var width := image.get_width()
	var height := image.get_height()
	var corners := [Vector2i(2, 2), Vector2i(width - 3, 2), Vector2i(2, height - 3), Vector2i(width - 3, height - 3)]
	var dark := 0
	for point: Vector2i in corners:
		if _luminance(image.get_pixelv(point)) < 0.03:
			dark += 1
	check(dark == corners.size(), tag + ": the intro corners are black (%d/4)" % dark)
	var bright := 0
	var gold := 0
	for y in range(0, height, 2):
		for x in range(0, width, 2):
			var color := image.get_pixel(x, y)
			if _luminance(color) > 0.5:
				bright += 1
			if color.r > 0.6 and color.r - color.b > 0.25:
				gold += 1
	check(bright >= 150, tag + ": the signet text is visible (%d bright samples)" % bright)
	check(gold >= 20, tag + ": the gold accent is visible (%d samples)" % gold)


func _check_title_pixels(image: Image, tag: String) -> void:
	var width := image.get_width()
	var height := image.get_height()
	var total := 0.0
	var samples := 0
	for y in range(0, height, 8):
		for x in range(0, width, 8):
			total += _luminance(image.get_pixel(x, y))
			samples += 1
	var mean := total / float(maxi(samples, 1))
	check(mean > 0.05, tag + ": the Title is not covered by black (mean luminance %.3f)" % mean)
