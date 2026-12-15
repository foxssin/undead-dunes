extends SceneTree

# ---------------------------------------------------------------------------
# MAP SELECTION VISUAL: real rendered captures of the starting-world screen and
# the CharacterSelect world summary at NATIVE 640x480 and 1280x720 windows
# (windowed; the PNG size is asserted), EN / DE / PL / pseudo (en_XA). Run it
# once per renderer (a real renderer is required; headless prints
# UNSUPPORTED and fails):
#
#   <godot_console.exe> --path . --audio-driver Dummy --rendering-method forward_plus \
#       --script res://tests/visual/map_selection_visual.gd -- --out=<folder outside the project>/forward
#   <godot_console.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility \
#       --script res://tests/visual/map_selection_visual.gd -- --out=<folder outside the project>/compat
#
#   layout   per size x locale: the ready highlight (keyboard prompts), the
#            highlighted locked Necropolis after a refused confirm (Xbox
#            prompts) and a remembered invalid world (PlayStation prompts):
#            every visible label resolved, unclipped and inside the view,
#            cards inside the scroll view, Back / Confirm / prompt bar inside;
#            plus the CharacterSelect "World: ..." summary
#   pixels   per size: a pixel A/B proof that the HIGHLIGHT is drawn (the
#            focused card's fill is the focus colour and the other card's
#            the normal colour; moving the focus swaps both), the refusal
#            notice is drawn in its warning colour, two consecutive frames
#            are byte-identical (stable capture), the logical view maps onto
#            the native PNG through root.get_stretch_transform()
#   devices  per size: Nintendo, Steam and generic prompt families render
#            three resolved prompts inside the view
#
# Summary: "MAP SELECTION VISUAL captures=N checks=N failures=M sections=3/3".
# All four persistence leases are held; the real files are compared by SHA-256.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const MAP_SCENE := "res://scenes/ui/menus/map_selection.tscn"
const SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SIZES: Array[Vector2i] = [Vector2i(640, 480), Vector2i(1280, 720)]
const LOCALES := ["en", "de", "pl", "en_XA"]
const PAD := 7
# Card fills (scenes/ui/menus/map_card.tscn): focus = "Selected", otherwise "Normal".
const FOCUS_FILL := Color(0.24, 0.16, 0.08)
const NORMAL_FILL := Color(0.13, 0.09, 0.06)
const FILL_TOLERANCE := 0.035
# Per size x locale: layout 3 states + 1 summary = 4 -> 2 x 4 x 4 = 32.
# Per size: pixels 6, devices 3.
const SECTION_MINIMUMS := {"layout": 32, "pixels": 12, "devices": 6}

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


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin(name_value: String) -> void:
	section = name_value
	section_counts[name_value] = int(section_counts.get(name_value, 0))
	print("SECTION ", name_value)


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	if DisplayServer.get_name() == "headless":
		print("MAP SELECTION VISUAL UNSUPPORTED: a real renderer is required (run without --headless)")
		quit(1)
		return
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_map: StringName = session.selected_map_id
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	Input.use_accumulated_input = false
	print("RENDERER ", RenderingServer.get_current_rendering_method(), " display=", DisplayServer.get_name())
	session.selected_mode = 0
	begin("layout")
	for dimensions in SIZES:
		for locale: String in LOCALES:
			await _layout_scenarios(dimensions, locale)
	begin("pixels")
	for dimensions in SIZES:
		await _pixel_scenario(dimensions)
	begin("devices")
	for dimensions in SIZES:
		await _device_scenario(dimensions)
	gi.call("_on_keyboard_mouse_activity")
	gi.call("set_prompt_family", &"auto")
	gl.set_locale_now("en")
	gl.disable_pseudo_locale()
	session.selected_map_id = saved_map
	session.selected_mode = saved_mode
	await set_window(Vector2i(1280, 720))
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	Input.use_accumulated_input = true
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count >= int(SECTION_MINIMUMS[name_value]):
			complete += 1
		else:
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
	print("MAP SELECTION VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func frames(count: int = 4) -> void:
	for index in range(count):
		await process_frame


func wait_until(condition: Callable, max_msec: int) -> bool:
	var start := Time.get_ticks_msec()
	while not bool(condition.call()):
		if Time.get_ticks_msec() - start > max_msec:
			return bool(condition.call())
		await process_frame
	return true


func set_window(size_value: Vector2i) -> bool:
	if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(size_value)
	root.size = size_value
	var settled := await wait_until(func() -> bool: return DisplayServer.window_get_size() == size_value and root.size == size_value, 2000)
	await frames(3)
	return settled


func park_pointer() -> void:
	# Keeps the pointer off every button (a hovered Back / Confirm would draw
	# its hover style).
	var event := InputEventMouseMotion.new()
	var corner := Vector2(root.get_visible_rect().size.x - 2.0, 2.0)
	event.position = corner
	event.global_position = corner
	root.push_input(event, true)


func open_screen(path: String, locale: String, dimensions: Vector2i) -> Node:
	await set_window(dimensions)
	if locale == "en_XA":
		gl.enable_pseudo_locale()
	else:
		gl.disable_pseudo_locale()
	gl.set_locale_now(locale)
	paused = false
	change_scene_to_file(path)
	await frames(8)
	park_pointer()
	await frames(2)
	return current_scene


func grab() -> Image:
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func capture(label: String) -> Image:
	await frames(3)
	var image: Image = await grab()
	var renderer := String(RenderingServer.get_current_rendering_method())
	if image != null:
		image.save_png(Paths.output_file("map_selection", "%s-%s.png" % [label, renderer]))
		captures += 1
	return image


func inside(control: Control) -> bool:
	return control != null and control.is_visible_in_tree() and root.get_visible_rect().grow(1.0).encloses(control.get_global_rect())


func layout_problems(screen: Control) -> PackedStringArray:
	# Every visible label: resolved, unclipped, inside the view.
	var problems := PackedStringArray()
	for label: Label in screen.find_children("*", "Label", true, false):
		if not label.is_visible_in_tree() or label.text.is_empty():
			continue
		var shown := label.text if label.auto_translate_mode == Node.AUTO_TRANSLATE_MODE_DISABLED else label.tr(label.text)
		if shown.contains("{") or shown.contains("}"):
			problems.append("unresolved '%s'" % shown.left(30))
		if label.size.y + 1.0 < label.get_minimum_size().y:
			problems.append("clipped '%s'" % shown.left(30))
		if not inside(label):
			var parent_scroll := label.get_parent()
			var scrolled := false
			while parent_scroll != null:
				if parent_scroll is ScrollContainer:
					scrolled = true
					break
				parent_scroll = parent_scroll.get_parent()
			if not scrolled:
				problems.append("outside '%s'" % shown.left(30))
	return problems


func world_problems(screen: Node) -> PackedStringArray:
	var problems := layout_problems(screen as Control)
	var scroll: ScrollContainer = screen.get("scroll")
	var focused := root.gui_get_focus_owner()
	if focused != null and (screen.get("cards") as Array).has(focused) \
			and not scroll.get_global_rect().grow(1.0).encloses(focused.get_global_rect()):
		problems.append("the focused card is not scrolled into view")
	for name_value: String in ["back_button", "confirm_button", "prompt_bar", "detail_panel"]:
		var control: Control = screen.get(name_value)
		if control != null and control.visible and not inside(control):
			problems.append("%s outside the view" % name_value)
	return problems


func fill_ratio(image: Image, card: Control, expected: Color) -> float:
	# Samples the card's fill between its border and its content margin.
	var to_native := root.get_stretch_transform()
	var rect := card.get_global_rect()
	var hits := 0
	var total := 0
	for step in range(9):
		var y := rect.position.y + rect.size.y * (0.3 + 0.05 * float(step))
		for x_offset: float in [6.0, rect.size.x - 7.0]:
			var native := to_native * Vector2(rect.position.x + x_offset, y)
			var px := clampi(int(native.x), 0, image.get_width() - 1)
			var py := clampi(int(native.y), 0, image.get_height() - 1)
			var color := image.get_pixel(px, py)
			total += 1
			if absf(color.r - expected.r) <= FILL_TOLERANCE and absf(color.g - expected.g) <= FILL_TOLERANCE \
					and absf(color.b - expected.b) <= FILL_TOLERANCE:
				hits += 1
	return float(hits) / float(maxi(1, total))


func warning_pixels(image: Image, control: Control) -> int:
	# Pixels of the warning text colour (1.0, 0.62, 0.42), antialiasing included.
	var to_native := root.get_stretch_transform()
	var rect := control.get_global_rect()
	var start := to_native * rect.position
	var finish := to_native * rect.end
	var count := 0
	for py in range(maxi(0, int(start.y)), mini(image.get_height(), int(finish.y))):
		for px in range(maxi(0, int(start.x)), mini(image.get_width(), int(finish.x))):
			var color := image.get_pixel(px, py)
			if color.r >= 0.45 and color.r - color.b >= 0.2 and color.r > color.g:
				count += 1
	return count


# ----------------------------------------------------------------- layout --

func _layout_scenarios(dimensions: Vector2i, locale: String) -> void:
	var tag := "%s-%dx%d" % [locale, dimensions.x, dimensions.y]
	# 1. The ready highlight, keyboard prompts.
	gi.call("_on_keyboard_mouse_activity")
	gi.call("set_prompt_family", &"auto")
	session.selected_map_id = &"desert_dunes"
	var screen: Node = await open_screen(MAP_SCENE, locale, dimensions)
	var problems := world_problems(screen)
	await capture("ready-%s" % tag)
	check(problems.is_empty() and StringName(screen.get("highlighted_id")) == &"desert_dunes",
		"%s ready: readable layout %s" % [tag, problems])
	# 2. The locked Necropolis highlighted after a refused confirm, Xbox prompts.
	gi.call("_on_pad_activity", PAD)
	gi.call("set_prompt_family", &"xbox")
	(screen.call("card_for", &"necropolis") as Button).grab_focus()
	screen.call("confirm_highlighted")
	await frames(6)
	problems = world_problems(screen)
	var notice: Label = screen.get("notice_label")
	if not notice.visible:
		problems.append("no refusal notice")
	await capture("locked-%s" % tag)
	check(problems.is_empty(), "%s locked + refused: readable layout %s" % [tag, problems])
	# 3. A remembered invalid world, PlayStation prompts.
	gi.call("set_prompt_family", &"playstation")
	session.selected_map_id = &"sunken_cistern"
	screen = await open_screen(MAP_SCENE, locale, dimensions)
	problems = world_problems(screen)
	if not (screen.get("notice_label") as Label).visible:
		problems.append("no remembered-world notice")
	await capture("remembered-%s" % tag)
	check(problems.is_empty(), "%s remembered invalid world: readable layout %s" % [tag, problems])
	# 4. The CharacterSelect summary of the confirmed world, keyboard prompts.
	gi.call("_on_keyboard_mouse_activity")
	gi.call("set_prompt_family", &"auto")
	session.selected_map_id = &"desert_dunes"
	session.selected_character = 0
	var select: Node = await open_screen(SELECT_SCENE, locale, dimensions)
	var summary: Label = select.get("world_summary")
	var expected := LocText.tr_format("World: {world}", {"world": LocText.translate("Desert Dunes")})
	await capture("character-summary-%s" % tag)
	check(summary != null and summary.text == expected and inside(summary) and summary.size.y + 1.0 >= summary.get_minimum_size().y
		and inside(select.get("play_button")) and inside(select.get("back_button")),
		"%s CharacterSelect: '%s' summarised inside the view, Back / Play reachable" % [tag, expected])


# ----------------------------------------------------------------- pixels --

func _pixel_scenario(dimensions: Vector2i) -> void:
	var tag := "%dx%d" % [dimensions.x, dimensions.y]
	gi.call("_on_keyboard_mouse_activity")
	gi.call("set_prompt_family", &"auto")
	session.selected_map_id = &"desert_dunes"
	var screen: Node = await open_screen(MAP_SCENE, "en", dimensions)
	var dunes: Button = screen.call("card_for", &"desert_dunes")
	var necropolis: Button = screen.call("card_for", &"necropolis")
	dunes.grab_focus()
	var first: Image = await capture("pixels-dunes-focused-%s" % tag)
	var again: Image = await grab()
	check(first != null and first.get_size() == dimensions, "%s: the capture is the native %s window" % [tag, tag])
	var logical := root.get_visible_rect()
	var to_native := root.get_stretch_transform()
	var mapped := Rect2(to_native * logical.position, Vector2.ZERO).expand(to_native * logical.end)
	check(mapped.position.distance_to(Vector2.ZERO) <= 1.0 and mapped.end.distance_to(Vector2(dimensions)) <= 1.0,
		"%s: the logical view %s maps onto the PNG (%s)" % [tag, logical, mapped])
	check(first != null and again != null and first.get_data() == again.get_data(), "%s: two consecutive frames are identical" % tag)
	if first == null:
		return
	var a_focus := fill_ratio(first, dunes, FOCUS_FILL)
	var a_normal := fill_ratio(first, necropolis, NORMAL_FILL)
	necropolis.grab_focus()
	var second: Image = await capture("pixels-necropolis-focused-%s" % tag)
	var b_focus := fill_ratio(second, necropolis, FOCUS_FILL)
	var b_normal := fill_ratio(second, dunes, NORMAL_FILL)
	check(a_focus >= 0.8 and a_normal >= 0.8, "%s: the focused Desert Dunes card is drawn highlighted (%.2f / %.2f)" % [tag, a_focus, a_normal])
	check(b_focus >= 0.8 and b_normal >= 0.8, "%s: moving the focus moves the drawn highlight (%.2f / %.2f)" % [tag, b_focus, b_normal])
	screen.call("confirm_highlighted")
	await frames(4)
	var refused: Image = await capture("pixels-refused-%s" % tag)
	var notice: Label = screen.get("notice_label")
	var orange := warning_pixels(refused, notice) if notice.visible else 0
	check(orange >= 4, "%s: the refusal notice is drawn in its warning colour (%d pixels)" % [tag, orange])


# ---------------------------------------------------------------- devices --

func _device_scenario(dimensions: Vector2i) -> void:
	session.selected_map_id = &"desert_dunes"
	var screen: Node = await open_screen(MAP_SCENE, "en", dimensions)
	var bar: PromptBar = screen.get("prompt_bar")
	for family: StringName in [&"nintendo", &"steam", &"generic"]:
		gi.call("_on_pad_activity", PAD)
		gi.call("set_prompt_family", family)
		await frames(4)
		var tag := "%s-%dx%d" % [family, dimensions.x, dimensions.y]
		await capture("prompts-%s" % tag)
		var problems := layout_problems(bar)
		check(bar.get_glyphs().size() == 3 and inside(bar) and problems.is_empty(), "%s: three prompts inside the view %s" % [tag, problems])
	gi.call("_on_keyboard_mouse_activity")
	gi.call("set_prompt_family", &"auto")
