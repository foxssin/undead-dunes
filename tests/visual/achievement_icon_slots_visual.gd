extends SceneTree

# ---------------------------------------------------------------------------
# Rendered fixture for the Achievement Icon Slots (Progress screen). Captures
# AND checks; headless it runs only the checks (captures=0).
#
#   <state>-top-<locale>-<W>x<H>.png    the top of the Achievements list
#   mixed-long-<locale>-<W>x<H>.png     scrolled to the long locked entry
# States:
#   real        the shipped state: every shipped entry shows its reviewed
#               pair (ACHIEVED art when earned, UNACHIEVED art when locked),
#               drawn exactly as authored; the long test entries are empty
#   empty       no artwork anywhere (pairs removed from the test copies)
#   mixed       every other entry has a one-icon test texture
#   populated   every entry has a one-icon test texture (square, wide 3:1,
#               tall 1:3, tiny 8x8, large 256x256, odd 50x30)
# Locales en, de, pl and the long developer pseudo locale (en_XA); windows
# 640x480 (a 1280x960 LOGICAL canvas), 1280x720 and 1920x1080.
#
# The catalog is a TEST copy: the shipped definitions DUPLICATED (shared
# resources are never touched) plus a long earned and a long locked entry
# (prerequisites missing -> "Requires: ..."). A seeded run earns First Steps,
# Into the Depths and the long earned entry, so earned and unearned rows,
# empty and textured frames are on screen together. Textures are
# deterministic in-memory 4x4 checkers; nothing is written except captures.
#
# Checks per capture (every row fully inside the list viewport):
#   - the panel inside the LOGICAL visible rect (root.get_visible_rect()),
#     the list above Back and the prompt footer
#   - a square 64 px frame left of the text column, one text anchor for
#     empty and textured rows, frame and text inside the row
#   - every label: all wrapped lines visible, full height, inside the column
#   - textured rows: the texture of the row's state (display_icon),
#     keep-aspect fit inside the art area; empty rows: no texture
#   - real pairs: the exact earned / unearned image, never dimmed or tinted
#     (rendered: the art centre is not the frame fill)
#   - rendering only: an empty frame's centre is the frame fill colour; a
#     textured frame's centre is not; a non-square texture's letterbox is the
#     frame fill (no stretching); the tiny texture's texel boundary is crisp
#     (nearest filtering, no blended pixels)
#
# Run with a rendering device (not --headless), from the project root:
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/achievement_icon_slots_visual.gd [-- --out=<folder>]
# Default output: tests/output/achievement_icon_slots/ (git-ignored).
# Prints "SECTION <name>" markers, "SECTION <name> checks=N" totals and
# "ACHIEVEMENT ICON SLOTS VISUAL captures=N checks=N failures=M sections=K/K";
# exits 1 on any failure or an incomplete section.
# ---------------------------------------------------------------------------

const TestPaths := preload("res://tests/support/test_paths.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const CATALOG_PATH := "res://data/progression/progression_catalog.tres"
const OUTPUT := "achievement_icon_slots"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const EPS := 0.75
const COLOR_TOLERANCE := 0.07
const LONG_EARNED := &"test_icon_long_earned"
const LONG_LOCKED := &"test_icon_long_locked"
const TEXTURE_ORDER: Array[StringName] = [&"square", &"wide", &"tall", &"tiny", &"large", &"odd"]
const STATES := ["real", "empty", "mixed", "populated"]
const LOCALES := ["en", "de", "pl", "en_XA"]
const WINDOWS: Array[Vector2i] = [Vector2i(640, 480), Vector2i(1280, 720), Vector2i(1920, 1080)]
const SECTION_MINIMUMS := {"setup": 4, "empty": 300, "mixed": 500, "populated": 300, "teardown": 6,
	"real": 300}

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_checks: Dictionary = {}
var rendering := false
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var shipped: ProgressionCatalog
var catalog: ProgressionCatalog
# StringName -> ImageTexture; StringName -> [first, second] colours.
var textures: Dictionary = {}
var texture_colors: Dictionary = {}
# Test copy -> [achieved_icon, unachieved_icon] (the real pairs, "real" state).
var real_pairs: Dictionary = {}


func check(value: bool, label: String) -> void:
	checks += 1
	section_checks[section] = int(section_checks.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL [", section, "]: ", label)


func begin(section_name: String) -> void:
	section = section_name
	section_checks[section] = int(section_checks.get(section, 0))
	print("SECTION ", section_name)


func _initialize() -> void:
	run.call_deferred()


# ----------------------------------------------------------------- helpers --

func frames(count: int = 3) -> void:
	for _index in range(count):
		await process_frame


func settle() -> void:
	await frames(8)
	if rendering:
		await RenderingServer.frame_post_draw


func set_window(window_size: Vector2i) -> void:
	if rendering:
		DisplayServer.window_set_size(window_size)
	root.size = window_size


func make_texture(key: StringName, width: int, height: int, first: Color, second: Color) -> void:
	var image := Image.create_empty(width, height, false, Image.FORMAT_RGBA8)
	for y in range(height):
		for x in range(width):
			image.set_pixel(x, y, first if (((x >> 2) + (y >> 2)) & 1) == 0 else second)
	textures[key] = ImageTexture.create_from_image(image)
	texture_colors[key] = [first, second]


func texture_at(index: int) -> Texture2D:
	return textures[TEXTURE_ORDER[index % TEXTURE_ORDER.size()]] as Texture2D


func texture_key(texture: Texture2D) -> StringName:
	for key: StringName in TEXTURE_ORDER:
		if textures.get(key) == texture:
			return key
	return &""


func long_definition(achievement_id: StringName, goal: int, prerequisites: Array[StringName]) -> AchievementDefinition:
	var definition := AchievementDefinition.new()
	definition.id = achievement_id
	definition.display_name = "Keeper of the Endless Sandstorm Chronicle Beneath the Undead Dunes (test fixture)"
	definition.description = "Finish runs until the whole caravan of the dead remembers your name: walk through every " \
		+ "dune, every cistern and every abandoned wagon, then return to the result screen again and again " \
		+ "while the long wrapped text of this fixture checks that nothing is clipped, hidden or overlapping."
	definition.metric = ProgressMetrics.RUNS_COMPLETED
	definition.goal = goal
	definition.prerequisites = prerequisites
	return definition


func build_catalog() -> ProgressionCatalog:
	var result := ProgressionCatalog.new()
	var list: Array[AchievementDefinition] = []
	for definition in shipped.achievements:
		var copy := definition.duplicate() as AchievementDefinition
		real_pairs[copy] = [copy.achieved_icon, copy.unachieved_icon]
		list.append(copy)
	list.append(long_definition(LONG_EARNED, 1, []))
	var locked_prerequisites: Array[StringName] = [&"survival_all_characters", &"endless_ten_minutes",
		&"forgotten_shelter_both_identities"]
	list.append(long_definition(LONG_LOCKED, 999, locked_prerequisites))
	result.achievements = list
	result.unlocks = shipped.unlocks.duplicate()
	result.starting_maps = shipped.starting_maps.duplicate()
	return result


func apply_state(state: String) -> void:
	# Only the DUPLICATED test definitions are changed. "real" restores the
	# shipped pairs (no one-icon art); every other state removes them.
	for index in range(catalog.achievements.size()):
		var definition := catalog.achievements[index]
		var pair: Array = real_pairs.get(definition, [null, null])
		var use_pair := state == "real"
		definition.achieved_icon = (pair[0] as Texture2D) if use_pair else null
		definition.unachieved_icon = (pair[1] as Texture2D) if use_pair else null
		match state:
			"mixed":
				if index % 2 == 0:
					definition.icon = texture_at(index >> 1)
				else:
					definition.icon = null
			"populated":
				definition.icon = texture_at(index)
			_:
				definition.icon = null


static func fitted_rect(area: Rect2, texture_size: Vector2) -> Rect2:
	var factor := minf(area.size.x / texture_size.x, area.size.y / texture_size.y)
	var fitted := texture_size * factor
	return Rect2(area.position + (area.size - fitted) * 0.5, fitted)


func color_distance(a: Color, b: Color) -> float:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))


func tinted(color: Color, modulate_color: Color) -> Color:
	return Color(color.r * modulate_color.r, color.g * modulate_color.g, color.b * modulate_color.b, 1.0)


func physical_pixel(image: Image, logical: Vector2) -> Vector2i:
	# LOGICAL canvas point -> the captured window pixel containing it
	# ("canvas_items"/"expand": the visible rect maps linearly onto the window).
	var visible_rect := root.get_visible_rect()
	var scale_factor := Vector2(image.get_width(), image.get_height()) / visible_rect.size
	var physical := (logical - visible_rect.position) * scale_factor
	return Vector2i(clampi(int(floorf(physical.x)), 0, image.get_width() - 1),
		clampi(int(floorf(physical.y)), 0, image.get_height() - 1))


func physical_pixel_center(image: Image, logical: Vector2) -> Vector2:
	# The LOGICAL position of the centre of the physical pixel pixel_at reads
	# for `logical` (the point the GPU actually sampled for that pixel). At
	# 640x480 one physical pixel spans 2 logical pixels, so the raw logical
	# point can sit a whole physical pixel's worth of texels away from it.
	var visible_rect := root.get_visible_rect()
	var scale_factor := Vector2(image.get_width(), image.get_height()) / visible_rect.size
	return (Vector2(physical_pixel(image, logical)) + Vector2(0.5, 0.5)) / scale_factor + visible_rect.position


func pixel_at(image: Image, logical: Vector2) -> Color:
	var pixel := physical_pixel(image, logical)
	return image.get_pixel(pixel.x, pixel.y)


func drawn_as_authored(image: Image, fit: Rect2, texture: Texture2D, logical: Vector2) -> bool:
	# The captured pixel matches one of the texture's own texels around the
	# mapped position (nearest sampling may pick a neighbour), composited
	# over the frame fill: the authored colours, not a dimmed version.
	var source := texture.get_image()
	if source == null:
		return false
	if source.is_compressed():
		source.decompress()
	var shown := pixel_at(image, logical)
	# Map the centre of the physical pixel actually read, not the raw logical
	# point (they differ by up to one physical pixel = 8 texels of a 256 px
	# icon in a 64 px fit at 640x480).
	var uv := (physical_pixel_center(image, logical) - fit.position) / fit.size
	var texel_x := int(floorf(uv.x * source.get_width()))
	var texel_y := int(floorf(uv.y * source.get_height()))
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			var texel := source.get_pixel(clampi(texel_x + dx, 0, source.get_width() - 1),
				clampi(texel_y + dy, 0, source.get_height() - 1))
			if color_distance(AchievementIconSlot.FILL_COLOR.lerp(texel, texel.a), shown) <= COLOR_TOLERANCE:
				return true
	return false


func file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		if not FileAccess.file_exists(path):
			result[path] = "absent"
			continue
		var context := HashingContext.new()
		context.start(HashingContext.HASH_SHA256)
		context.update(FileAccess.get_file_as_bytes(path))
		result[path] = context.finish().hex_encode()
	return result


# --------------------------------------------------------------------- run --

func run() -> void:
	rendering = DisplayServer.get_name() != "headless"
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	shipped = load(CATALOG_PATH) as ProgressionCatalog
	var stamps := file_stamps()
	var original_window := root.size
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var progress_leases := int(gp.snapshot().leases)
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	catalog = build_catalog()
	gp.begin_debug_lease({"catalog": catalog})
	gi.reset_settings()
	gi._on_pad_activity(4)
	gi.set_prompt_family(&"xbox")
	gl.enable_pseudo_locale()
	gl.set_locale_now("en")
	session.selected_mode = 0
	session.selected_character = 0
	begin("setup")
	make_texture(&"square", 64, 64, Color(0.95, 0.35, 0.2), Color(0.2, 0.75, 0.95))
	make_texture(&"wide", 96, 32, Color(0.9, 0.85, 0.2), Color(0.55, 0.2, 0.85))
	make_texture(&"tall", 24, 72, Color(0.25, 0.9, 0.35), Color(0.95, 0.95, 0.95))
	make_texture(&"tiny", 8, 8, Color(0.95, 0.2, 0.6), Color(0.2, 0.3, 0.95))
	make_texture(&"large", 256, 256, Color(0.95, 0.6, 0.1), Color(0.1, 0.6, 0.55))
	make_texture(&"odd", 50, 30, Color(0.6, 0.95, 0.9), Color(0.85, 0.25, 0.25))
	check(catalog.validate().is_empty(), "the TEST catalog is valid")
	var record: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless",
		"starting_map_id": &"desert_dunes", "eligible": true})
	record.record_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL)
	record.finish({"victory": false, "elapsed": 95.0, "kills": 61})
	await frames(2)
	check(gp.is_achievement_earned(&"first_run_completed") and gp.is_achievement_earned(LONG_EARNED), "earned rows are seeded")
	check(not gp.is_achievement_earned(LONG_LOCKED), "the long locked entry stays locked")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	var title: Node = current_scene
	title.call(&"_open_progress")
	await frames(4)
	var screen: Control = title.get("progress_screen")
	check(screen != null and screen.visible, "the real Progress screen is open")
	for state: String in STATES:
		begin(state)
		apply_state(state)
		screen.call(&"refresh")
		for window: Vector2i in WINDOWS:
			set_window(window)
			await frames(4)
			for locale: String in LOCALES:
				gl.set_locale_now(locale)
				# Let the re-render's own next-frame scroll restore finish
				# before moving to the top for the capture.
				await frames(2)
				var scroll := screen.get("scroll") as ScrollContainer
				(screen.get("achievements_tab") as Control).grab_focus()
				scroll.scroll_vertical = 0
				await settle()
				var label := "%s-top-%s-%dx%d" % [state, locale, window.x, window.y]
				await _capture_and_check(screen, label, 2)
				if state == "mixed":
					var ids: Array[StringName] = screen.call(&"get_row_ids")
					var long_index := ids.find(LONG_LOCKED)
					check(long_index >= 0, "the long locked entry is listed (%s)" % label)
					if long_index >= 0:
						var screen_rows: Array = screen.get("rows")
						scroll.ensure_control_visible(screen_rows[long_index])
						await settle()
						await _capture_and_check(screen, "mixed-long-%s-%dx%d" % [locale, window.x, window.y], 1)
	begin("teardown")
	apply_state("empty")
	screen.call(&"close")
	set_window(original_window)
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	for definition in shipped.achievements:
		check(definition.icon == null and definition.has_icon_pair(), "shared definition untouched: %s" % definition.id)
	gl.set_locale_now("en")
	gl.disable_pseudo_locale()
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	check(int(gp.snapshot().leases) == progress_leases, "the progression lease is released")
	gi.reset_settings()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	var after := file_stamps()
	for path: String in PERSISTED:
		check(String(after[path]) == String(stamps[path]), "real user file unchanged: %s" % path)
	var complete := 0
	for section_name: String in SECTION_MINIMUMS.keys():
		var count := int(section_checks.get(section_name, 0))
		print("SECTION ", section_name, " checks=", count)
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE ", section_name, " (", count, " < ", SECTION_MINIMUMS[section_name], ")")
		else:
			complete += 1
	print("ACHIEVEMENT ICON SLOTS VISUAL captures=%d checks=%d failures=%d sections=%d/%d"
		% [captures, checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------- capture + checks --

func _capture_and_check(screen: Control, label: String, min_rows: int) -> void:
	var image: Image = null
	if rendering:
		image = root.get_texture().get_image()
		var error := image.save_png(TestPaths.output_file(OUTPUT, label + ".png"))
		check(error == OK, "capture saved: %s" % label)
		if error == OK:
			captures += 1
	var visible_rect := root.get_visible_rect()
	var panel := screen.get_node("Center/Panel") as Control
	var scroll := screen.get("scroll") as ScrollContainer
	var back_button := screen.get("back_button") as Control
	var prompt_bar := screen.get("prompt_bar") as Control
	var scroll_rect := scroll.get_global_rect()
	check(visible_rect.grow(0.5).encloses(panel.get_global_rect()), "panel inside the logical visible rect %s (%s)" % [visible_rect.size, label])
	check(scroll_rect.end.y <= back_button.get_global_rect().position.y + 0.5
		and not scroll_rect.intersects(prompt_bar.get_global_rect()), "list clear of Back and the prompt footer (%s)" % label)
	var screen_rows: Array = screen.get("rows")
	var anchor := NAN
	var shown := 0
	var textured := 0
	var empty := 0
	var earned_rows := 0
	var unearned_rows := 0
	var pairs_shown := 0
	for index in range(screen_rows.size()):
		var row: Control = screen_rows[index]
		var row_rect := row.get_global_rect()
		var slot: AchievementIconSlot = screen.call(&"get_row_icon_slot", index)
		var box: VBoxContainer = screen.call(&"get_row_text_box", index)
		var context := "%s row %d %s" % [label, index, row.get_meta(&"row_id")]
		var offset := box.get_global_rect().position.x - row_rect.position.x
		if is_nan(anchor):
			anchor = offset
		check(absf(offset - anchor) <= EPS, "one text anchor for every row (%s)" % context)
		if not scroll_rect.grow(0.5).encloses(row_rect):
			continue
		shown += 1
		if bool(row.get_meta(&"earned", false)):
			earned_rows += 1
		else:
			unearned_rows += 1
		var icon_rect := slot.get_global_rect()
		var art_rect := slot.art.get_global_rect()
		var text_rect := box.get_global_rect()
		check(absf(icon_rect.size.x - icon_rect.size.y) <= EPS and absf(art_rect.size.x - 64.0) <= EPS
			and absf(art_rect.size.y - 64.0) <= EPS, "square frame, 64x64 art (%s)" % context)
		check(row_rect.grow(0.5).encloses(icon_rect) and row_rect.grow(0.5).encloses(text_rect)
			and text_rect.position.x >= icon_rect.end.x + AchievementIconSlot.TEXT_GAP - EPS, "frame left of the text, both inside the row (%s)" % context)
		for child in box.get_children():
			var text_label := child as Label
			if text_label == null:
				continue
			check(text_label.get_visible_line_count() >= text_label.get_line_count()
				and text_label.size.y + 0.5 >= text_label.get_combined_minimum_size().y
				and text_rect.grow(0.5).encloses(text_label.get_global_rect()),
				"all %d wrapped lines visible (%s '%s')" % [text_label.get_line_count(), context, text_label.text.left(24)])
		var definition := catalog.get_achievement(StringName(row.get_meta(&"row_id")))
		var row_earned := bool(row.get_meta(&"earned", false))
		var expected: Texture2D = null
		if definition != null:
			expected = definition.display_icon(row_earned)
		check(slot.get_icon() == expected, "the frame shows its state's texture or nothing (%s)" % context)
		if definition != null and definition.has_icon_pair():
			pairs_shown += 1
			check(expected == (definition.achieved_icon if row_earned else definition.unachieved_icon)
				and slot.exact and slot.art.modulate == Color.WHITE and slot.modulate == Color.WHITE,
				"the exact %s art, never dimmed or tinted (%s)" % ["earned" if row_earned else "unearned", context])
		if expected == null:
			empty += 1
			if image != null:
				check(color_distance(pixel_at(image, art_rect.get_center()), AchievementIconSlot.FILL_COLOR) <= COLOR_TOLERANCE,
					"empty frame drawn as plain fill (%s)" % context)
			continue
		textured += 1
		var texture_size := Vector2(expected.get_width(), expected.get_height())
		var fit := fitted_rect(art_rect, texture_size)
		check(art_rect.grow(0.01).encloses(fit) and absf(fit.size.x / fit.size.y - texture_size.x / texture_size.y) <= 0.001,
			"keep-aspect fit inside the art area (%s)" % context)
		if image == null:
			continue
		if definition != null and definition.has_icon_pair():
			# The reviewed art may be dark anywhere: compare the drawn pixels
			# with the texture's OWN texels instead (exact colour = not dimmed).
			for point: Vector2 in [fit.get_center(), fit.position + fit.size * 0.3, fit.position + fit.size * 0.7]:
				check(drawn_as_authored(image, fit, expected, point), "the exact art pixels, undimmed (%s at %s)" % [context, point])
			continue
		check(color_distance(pixel_at(image, fit.get_center()), AchievementIconSlot.FILL_COLOR) > 0.15,
			"texture drawn in the frame (%s)" % context)
		if fit.size.x < art_rect.size.x - 8.0:
			var gap := Vector2(art_rect.position.x + (fit.position.x - art_rect.position.x) * 0.5, art_rect.get_center().y)
			check(color_distance(pixel_at(image, gap), AchievementIconSlot.FILL_COLOR) <= COLOR_TOLERANCE,
				"tall texture letterboxed left/right, not stretched (%s)" % context)
		if fit.size.y < art_rect.size.y - 8.0:
			var gap := Vector2(art_rect.get_center().x, art_rect.position.y + (fit.position.y - art_rect.position.y) * 0.5)
			check(color_distance(pixel_at(image, gap), AchievementIconSlot.FILL_COLOR) <= COLOR_TOLERANCE,
				"wide texture letterboxed top/bottom, not stretched (%s)" % context)
		if texture_key(expected) == &"tiny":
			# 8x8 texture, 4-texel checker cells: the cell boundary is at the
			# art centre. Nearest filtering keeps both sides pure colours.
			var colors: Array = texture_colors[&"tiny"]
			var tint := slot.art.modulate
			var first := tinted(colors[0], tint)
			var second := tinted(colors[1], tint)
			var left := pixel_at(image, Vector2(fit.get_center().x - 3.0, fit.position.y + fit.size.y * 0.25))
			var right := pixel_at(image, Vector2(fit.get_center().x + 3.0, fit.position.y + fit.size.y * 0.25))
			check(color_distance(left, first) <= COLOR_TOLERANCE and color_distance(right, second) <= COLOR_TOLERANCE,
				"nearest filtering: crisp texel boundary (%s: %s | %s)" % [context, left, right])
	check(shown >= min_rows, "at least %d whole row(s) visible (%s: %d)" % [min_rows, label, shown])
	if label.begins_with("real-"):
		check(pairs_shown >= min_rows, "real pairs on screen (%s: %d)" % [label, pairs_shown])
	print("CAPTURE %s rows=%d textured=%d empty=%d earned=%d unearned=%d pairs=%d"
		% [label, shown, textured, empty, earned_rows, unearned_rows, pairs_shown])
