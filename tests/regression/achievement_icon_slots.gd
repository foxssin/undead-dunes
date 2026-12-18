extends SceneTree

# ---------------------------------------------------------------------------
# ACHIEVEMENT ICON SLOTS: the square artwork frame left of every Achievement
# row in the REAL Progress screen (title scene), its optional per-definition
# texture and everything it must NOT change.
#
#   data          the 16 shipped definitions: catalog order, ids, rules and
#                 platform_api_name unchanged, no one-icon fallback, each
#                 .tres references exactly its reviewed art pair, the
#                 exported Inspector fields, validation / rule evaluation /
#                 profile encoding identical with art
#   empty_rows    a PLAIN fixture (the shipped rules duplicated, art
#                 removed): exactly one EMPTY square frame (64 px artwork
#                 area + border), the same text-column anchor on every row
#                 (earned and unearned), frame and art ignore focus and
#                 mouse, no text inside the frame
#   textures      in-memory one-icon test textures (square, wide, tall, tiny,
#                 large, odd) on that fixture's definitions, re-rendered:
#                 texture shown, nearest filter, keep-aspect fit (never
#                 cropped or distorted), identical frame/text geometry,
#                 identical status text and progress bar; mixed rows; the
#                 fixture is restored afterwards, shared resources untouched
#   status        earned rows: gold frame, full colour, "Earned" text;
#                 unearned one-icon rows: neutral frame, dimmed art,
#                 "Progress" text
#   real_pairs    every shipped pair: exact asset paths, 256x256, distinct
#                 states, half-pair validation; the REAL Progress menu with
#                 a fresh profile (all UNACHIEVED art), a loaded profile with
#                 all 16 earned (all ACHIEVED art) and a mixed real-fact
#                 profile: exact art per state, never dimmed or tinted,
#                 border/text per state, same geometry, concealment
#   concealed     a concealed entry keeps its frame empty with the same size
#   responsive    side_for_width bounds; a deliberately narrowed panel
#                 shrinks the frame consistently and keeps text readable
#   navigation    controller/keyboard through every row (one focus target
#                 per row, focus never on the frame), scroll follows, mouse
#                 click on the frame focuses the ROW, tabs, Back
#   content_tab   Content rows keep their text-only layout (no frame, child
#                 0 is the text VBox), texts and navigation unchanged
#   rerender      focused row id and scroll kept across DE/PL/pseudo/EN,
#                 input device / prompt family switches (no re-render),
#                 a live award that reorders rows and an art change from
#                 the real pairs to one-icon art and back (exact geometry);
#                 tab switches still start at the top
#   no_grants     opening, closing, rendering and changing art grant, save
#                 and change nothing
#   layout        EN/DE/PL/pseudo at 1280x720, 640x480 and 1920x1080 with a
#                 TEST catalog adding long earned/locked entries: every row
#                 scrolled into view, every wrapped line visible, frame and
#                 text inside the row, no overlap with the footer, the panel
#                 inside the LOGICAL visible rect
#   teardown      art restored, rules fingerprint unchanged, leases
#                 released, the real user files unchanged (SHA-256)
#
# Takes all four persistence leases (input, locale, audio, progress) BEFORE
# the first scene and releases them after the last one. Never resets or
# writes the real profile. Autoloads are fetched from /root at runtime.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/achievement_icon_slots.gd
# Prints "SECTION <name>" markers, "SECTION <name> checks=N" totals and
# "ACHIEVEMENT ICON SLOTS checks=N failures=M sections=K/K"; exits 1 on any
# failure or an incomplete section.
# ---------------------------------------------------------------------------

const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const CATALOG_PATH := "res://data/progression/progression_catalog.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const PAD := 4
# Row card content margin (ProgressScreen._make_row_style).
const ROW_MARGIN := 12.0
const EPS := 0.75
const SHIPPED_ORDER: Array[StringName] = [&"first_run_completed", &"survival_victory", &"abomination_slain",
	&"cistern_trial_cleared", &"thirsting_saint_defeated", &"survival_two_characters", &"survival_all_characters",
	&"enemies_defeated_1000", &"runs_completed_10", &"endless_ten_minutes", &"carrion_vultures_defeated_25",
	&"burrowing_scorpions_defeated_25", &"forgotten_shelter_found", &"forgotten_shelter_both_identities",
	&"hunter_becomes_hunted",
	# Survive 15 Min mode (intentional, appended last).
	&"survival15_victory"]
const SHIPPED_API := {
	&"first_run_completed": "ACH_FIRST_STEPS", &"survival_victory": "ACH_DUNE_SURVIVOR",
	&"abomination_slain": "ACH_ABOMINATION_SLAYER", &"cistern_trial_cleared": "ACH_INTO_THE_DEPTHS",
	&"thirsting_saint_defeated": "ACH_MIRROR_BREAKER", &"survival_two_characters": "ACH_SEASONED_SURVIVORS",
	&"survival_all_characters": "ACH_FULL_ROSTER", &"enemies_defeated_1000": "ACH_SAND_SWEEPER",
	&"runs_completed_10": "ACH_RESTLESS_DEAD", &"endless_ten_minutes": "ACH_LONG_NIGHT",
	&"carrion_vultures_defeated_25": "ACH_GROUNDED", &"burrowing_scorpions_defeated_25": "ACH_DUG_OUT",
	&"forgotten_shelter_found": "ACH_SOMEONE_WAS_HERE", &"forgotten_shelter_both_identities": "ACH_TWO_WAYS_HOME",
	&"hunter_becomes_hunted": "ACH_HUNTER_BECOMES_HUNTED",
	&"survival15_victory": "ACH_GRAVE_SURVIVOR",
}
# Earned by seed_progress() (a finished run and a cistern milestone).
const SEEDED_EARNED: Array[StringName] = [&"first_run_completed", &"cistern_trial_cleared"]
const LONG_EARNED := &"test_icon_long_earned"
const LONG_LOCKED := &"test_icon_long_locked"
const TEXTURE_ORDER: Array[StringName] = [&"square", &"wide", &"tall", &"tiny", &"large", &"odd"]
const LOCALES := ["en", "de", "pl", "en_XA"]
const WINDOWS: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480), Vector2i(1920, 1080)]
# Section -> minimum checks. A section that stops early (script error,
# missing node) fails visibly even if its own checks passed.
const SECTION_MINIMUMS := {
	"data": 90, "empty_rows": 200, "textures": 300, "status": 28, "concealed": 8, "responsive": 20,
	"navigation": 40, "content_tab": 20, "rerender": 25, "no_grants": 8, "layout": 1500, "teardown": 10,
	"real_pairs": 300,
}
const ART_DIR := "res://assets/ui/achievements/"
const ART_SIZE := 256

var checks := 0
var failures := 0
var section := ""
var section_checks: Dictionary = {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var shipped: ProgressionCatalog
var earned_signals := 0
# AchievementDefinition -> [icon, achieved_icon, unachieved_icon] (restored
# by restore_icons()).
var icon_backup: Dictionary = {}
# StringName -> ImageTexture (deterministic in-memory test patterns).
var textures: Dictionary = {}
var rules_before := ""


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


func tap_pad(button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.device = PAD
	event.button_index = button as JoyButton
	event.pressed = true
	Input.parse_input_event(event)
	await frames(2)
	var release := event.duplicate() as InputEventJoypadButton
	release.pressed = false
	Input.parse_input_event(release)
	await frames(2)


func tap_key(physical: int) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = physical as Key
	event.keycode = physical as Key
	event.pressed = true
	Input.parse_input_event(event)
	await frames(2)
	var release := event.duplicate() as InputEventKey
	release.pressed = false
	Input.parse_input_event(release)
	await frames(2)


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


func set_window(window_size: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(window_size)
	root.size = window_size


func lease(options: Dictionary = {}) -> MemoryProfileStore:
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	var settings := options.duplicate()
	settings["store"] = store
	gp.begin_debug_lease(settings)
	return store


func seed_progress() -> void:
	# Real run facts (memory store under the lease): a finished run and a
	# cleared cistern trial earn First Steps and Into the Depths.
	var record: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless",
		"starting_map_id": &"desert_dunes", "eligible": true})
	record.record_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL)
	record.finish({"victory": false, "elapsed": 95.0, "kills": 61})
	await frames(2)


func open_progress() -> Control:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(5)
	var title: Node = current_scene
	title.call(&"_open_progress")
	await frames(4)
	var screen: Control = title.get("progress_screen")
	return screen


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(5)


func profile() -> ProfileData:
	var current: ProfileData = gp.get_profile()
	return current


func make_texture(width: int, height: int, first: Color, second: Color) -> ImageTexture:
	# Deterministic 4x4 checker (test fixture only, never saved).
	var image := Image.create_empty(width, height, false, Image.FORMAT_RGBA8)
	for y in range(height):
		for x in range(width):
			image.set_pixel(x, y, first if (((x >> 2) + (y >> 2)) & 1) == 0 else second)
	return ImageTexture.create_from_image(image)


func build_textures() -> void:
	textures[&"square"] = make_texture(64, 64, Color(0.95, 0.35, 0.2), Color(0.2, 0.75, 0.95))
	textures[&"wide"] = make_texture(96, 32, Color(0.9, 0.85, 0.2), Color(0.55, 0.2, 0.85))
	textures[&"tall"] = make_texture(24, 72, Color(0.25, 0.9, 0.35), Color(0.95, 0.95, 0.95))
	textures[&"tiny"] = make_texture(8, 8, Color(0.95, 0.2, 0.6), Color(0.2, 0.3, 0.95))
	textures[&"large"] = make_texture(256, 256, Color(0.95, 0.6, 0.1), Color(0.1, 0.6, 0.55))
	textures[&"odd"] = make_texture(50, 30, Color(0.6, 0.95, 0.9), Color(0.85, 0.25, 0.25))


func texture_at(index: int) -> Texture2D:
	return textures[TEXTURE_ORDER[index % TEXTURE_ORDER.size()]] as Texture2D


func assign_icon(definition: AchievementDefinition, texture: Texture2D) -> void:
	# A ONE-ICON fallback: the pair (if any) is removed so the custom texture
	# is what the row shows; restore_icons() brings all three fields back.
	if not icon_backup.has(definition):
		icon_backup[definition] = [definition.icon, definition.achieved_icon, definition.unachieved_icon]
	definition.icon = texture
	definition.achieved_icon = null
	definition.unachieved_icon = null


func restore_icons() -> void:
	for key: Variant in icon_backup.keys():
		var definition := key as AchievementDefinition
		var saved: Array = icon_backup[key]
		if definition != null:
			definition.icon = saved[0] as Texture2D
			definition.achieved_icon = saved[1] as Texture2D
			definition.unachieved_icon = saved[2] as Texture2D
	icon_backup.clear()


func plain_catalog() -> ProgressionCatalog:
	# The shipped rules DUPLICATED with every art field removed: the empty
	# and one-icon fixtures never touch the shared resources.
	var catalog := ProgressionCatalog.new()
	var list: Array[AchievementDefinition] = []
	for definition in shipped.achievements:
		var copy := definition.duplicate() as AchievementDefinition
		copy.icon = null
		copy.achieved_icon = null
		copy.unachieved_icon = null
		list.append(copy)
	catalog.achievements = list
	catalog.unlocks = shipped.unlocks.duplicate()
	catalog.starting_maps = shipped.starting_maps.duplicate()
	return catalog


func pair_path(definition: AchievementDefinition, earned: bool) -> String:
	return ART_DIR + definition.platform_api_name + ("_ACHIEVED.png" if earned else "_UNACHIEVED.png")


func rules_fingerprint(catalog: ProgressionCatalog) -> String:
	var parts := PackedStringArray()
	for definition in catalog.achievements:
		var prerequisites := PackedStringArray()
		for required in definition.prerequisites:
			prerequisites.append(String(required))
		parts.append("%s|%s|%s|%s|%s|%d|%s|%s" % [definition.id, definition.display_name, definition.description,
			definition.metric, definition.subject, definition.goal, ",".join(prerequisites), definition.platform_api_name])
	return "\n".join(parts)


func long_definition(achievement_id: StringName, goal: int, prerequisites: Array[StringName]) -> AchievementDefinition:
	# TEST-ONLY entry with deliberately long English texts (unknown messages
	# render untranslated in every locale, which is the longest case).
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


func test_catalog() -> ProgressionCatalog:
	# Shipped rules (DUPLICATED definitions, so layout fixtures never touch
	# the shared resources) plus two long test entries.
	var catalog := ProgressionCatalog.new()
	var list: Array[AchievementDefinition] = []
	for definition in shipped.achievements:
		list.append(definition.duplicate() as AchievementDefinition)
	list.append(long_definition(LONG_EARNED, 1, []))
	var locked_prerequisites: Array[StringName] = [&"survival_all_characters", &"endless_ten_minutes",
		&"forgotten_shelter_both_identities"]
	list.append(long_definition(LONG_LOCKED, 999, locked_prerequisites))
	catalog.achievements = list
	catalog.unlocks = shipped.unlocks.duplicate()
	catalog.starting_maps = shipped.starting_maps.duplicate()
	return catalog


func descendants(node: Node) -> Array[Node]:
	var result: Array[Node] = []
	for child in node.get_children():
		result.append(child)
		result.append_array(descendants(child))
	return result


func slot_count(node: Node) -> int:
	var count := 0
	for child in descendants(node):
		if child is AchievementIconSlot:
			count += 1
	return count


static func fitted_rect(area: Rect2, texture_size: Vector2) -> Rect2:
	# Independent keep-aspect-centred fit (what STRETCH_KEEP_ASPECT_CENTERED
	# draws): uniform scale, whole texture visible, centred.
	var factor := minf(area.size.x / texture_size.x, area.size.y / texture_size.y)
	var fitted := texture_size * factor
	return Rect2(area.position + (area.size - fitted) * 0.5, fitted)


func row_rects(screen: Control) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var screen_rows: Array = screen.get("rows")
	for index in range(screen_rows.size()):
		var row: Control = screen_rows[index]
		var slot: AchievementIconSlot = screen.call(&"get_row_icon_slot", index)
		var box: VBoxContainer = screen.call(&"get_row_text_box", index)
		var entry := {"row": row.get_global_rect(), "text": box.get_global_rect() if box != null else Rect2()}
		if slot != null:
			entry["icon"] = slot.get_global_rect()
			entry["art"] = slot.art.get_global_rect()
		result.append(entry)
	return result


func same_rect(a: Rect2, b: Rect2) -> bool:
	return a.position.distance_to(b.position) <= EPS and a.size.distance_to(b.size) <= EPS


func catalog_index(catalog: ProgressionCatalog, achievement_id: StringName) -> int:
	for index in range(catalog.achievements.size()):
		if catalog.achievements[index].id == achievement_id:
			return index
	return -1


func row_index(screen: Control, achievement_id: StringName) -> int:
	var ids: Array[StringName] = screen.call(&"get_row_ids")
	return ids.find(achievement_id)


func row_visible_in_scroll(screen: Control, row: Control) -> bool:
	var scroll := screen.get("scroll") as ScrollContainer
	return scroll.get_global_rect().grow(1.0).encloses(row.get_global_rect())


func focus_owner() -> Control:
	return root.gui_get_focus_owner()


func _on_earned(_achievement_id: StringName) -> void:
	earned_signals += 1


func file_stamps(paths: Array) -> Dictionary:
	var result := {}
	for path: String in paths:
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
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	shipped = load(CATALOG_PATH) as ProgressionCatalog
	var stamps := file_stamps(PERSISTED)
	var resource_paths: Array = [CATALOG_PATH]
	for definition in shipped.achievements:
		resource_paths.append(definition.resource_path)
	var resource_stamps := file_stamps(resource_paths)
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var original_window := root.size
	var audio_leases: int = ga.debug_persistence_leases
	var progress_leases := int(gp.snapshot().leases)
	# All four persistence leases BEFORE any scene exists.
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gl.set_locale_now("en")
	session.selected_mode = 0
	session.selected_character = 0
	gp.achievement_earned.connect(_on_earned)
	build_textures()
	rules_before = rules_fingerprint(shipped)
	_test_data()
	await _test_rows_and_textures()
	await _test_real_pairs()
	await _test_concealed()
	await _test_responsive()
	await _test_navigation()
	await _test_rerender()
	await _test_layout()
	await to_title()
	begin("teardown")
	restore_icons()
	for definition in shipped.achievements:
		check(definition.icon == null and definition.has_icon_pair()
			and definition.achieved_icon.resource_path == pair_path(definition, true)
			and definition.unachieved_icon.resource_path == pair_path(definition, false),
			"shared definition restored to its real pair, no one-icon fallback: %s" % definition.id)
	check(rules_fingerprint(shipped) == rules_before, "ids, texts, metrics, goals, prerequisites and API names are unchanged")
	if gp.achievement_earned.is_connected(_on_earned):
		gp.achievement_earned.disconnect(_on_earned)
	set_window(original_window)
	await frames(2)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gl.disable_pseudo_locale()
	gi.reset_settings()
	gl.set_locale_now("en")
	gp.end_debug_lease()
	check(int(gp.snapshot().leases) == progress_leases, "the progression lease is released")
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	check(int(ga.debug_persistence_leases) == audio_leases, "the audio persistence lease is released")
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	var resource_after := file_stamps(resource_paths)
	for path: String in resource_paths:
		check(String(resource_after[path]) == String(resource_stamps[path]), "production resource unchanged: %s" % path)
	var after := file_stamps(PERSISTED)
	for path: String in PERSISTED:
		check(String(after[path]) == String(stamps[path]), "real user file unchanged byte-for-byte: %s" % path)
	var complete := 0
	for section_name: String in SECTION_MINIMUMS.keys():
		var count := int(section_checks.get(section_name, 0))
		print("SECTION ", section_name, " checks=", count)
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE ", section_name, " (", count, " < ", SECTION_MINIMUMS[section_name], ")")
		else:
			complete += 1
	print("ACHIEVEMENT ICON SLOTS checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 else 1)


# -------------------------------------------------------------------- data --

func _test_data() -> void:
	begin("data")
	# Survive 15 Min mode: 16 (survival15_victory appended; intentional).
	check(shipped.achievements.size() == SHIPPED_ORDER.size(), "16 shipped achievements")
	for index in range(mini(shipped.achievements.size(), SHIPPED_ORDER.size())):
		var definition := shipped.achievements[index]
		check(definition != null and definition.id == SHIPPED_ORDER[index], "catalog order unchanged at %d" % index)
		if definition == null:
			continue
		check(definition.icon == null, "shipped achievement has no one-icon fallback (its pair is used): %s" % definition.id)
		check(definition.platform_api_name == String(SHIPPED_API.get(definition.id, "?")),
			"platform_api_name unchanged: %s" % definition.id)
		check(definition.validate().is_empty(), "shipped definition still valid: %s" % definition.id)
		var text := FileAccess.get_file_as_string(definition.resource_path)
		check(not text.is_empty() and not text.contains("\nicon") and text.count("Texture2D") == 2
			and text.contains("path=\"%s\"" % pair_path(definition, true))
			and text.contains("path=\"%s\"" % pair_path(definition, false))
			and text.contains("\nachieved_icon = ExtResource(") and text.contains("\nunachieved_icon = ExtResource("),
			"exactly its reviewed art pair is referenced in %s" % definition.resource_path)
		# The same definition with a one-icon fallback, or without its pair,
		# validates identically.
		var copy := definition.duplicate() as AchievementDefinition
		copy.icon = texture_at(index)
		var bare := definition.duplicate() as AchievementDefinition
		bare.achieved_icon = null
		bare.unachieved_icon = null
		check(copy.validate() == definition.validate() and bare.validate() == definition.validate()
			and copy.id == definition.id and copy.goal == definition.goal,
			"art never changes validation: %s" % definition.id)
	var catalog_text := FileAccess.get_file_as_string(CATALOG_PATH)
	check(not catalog_text.contains("Texture2D") and not catalog_text.contains("icon"), "the catalog references no artwork")
	var problems: PackedStringArray = gp.catalog_problems
	check(problems.is_empty(), "the shipped catalog validates: %s" % "; ".join(problems))
	check(shipped.validate().is_empty(), "catalog validation without character ids is clean")
	var found := false
	var probe := AchievementDefinition.new()
	for property: Dictionary in probe.get_property_list():
		if String(property.get("name", "")) == "icon":
			found = int(property.get("type", 0)) == TYPE_OBJECT and String(property.get("hint_string", "")) == "Texture2D" \
				and (int(property.get("usage", 0)) & PROPERTY_USAGE_EDITOR) != 0 and (int(property.get("usage", 0)) & PROPERTY_USAGE_STORAGE) != 0
	check(found, "AchievementDefinition exports an optional Texture2D 'icon' for the Inspector")
	for field: String in ["achieved_icon", "unachieved_icon"]:
		var exported := false
		for property: Dictionary in probe.get_property_list():
			if String(property.get("name", "")) == field:
				exported = int(property.get("type", 0)) == TYPE_OBJECT and String(property.get("hint_string", "")) == "Texture2D" \
					and (int(property.get("usage", 0)) & PROPERTY_USAGE_STORAGE) != 0
		check(exported, "AchievementDefinition exports an optional Texture2D '%s'" % field)
	check(probe.icon == null and probe.achieved_icon == null and probe.unachieved_icon == null,
		"a new definition defaults to no art")
	# Views pass the state's art through and nothing else changes (nothing
	# is earned under this lease: every view carries its UNACHIEVED art).
	var views: Array[Dictionary] = gp.get_achievement_views()
	check(views.size() == SHIPPED_ORDER.size(), "one view per shipped achievement")
	for view in views:
		var source := shipped.get_achievement(StringName(view.get("id", &"")))
		check(source != null and view.has("icon") and view.get("icon") == source.unachieved_icon
			and bool(view.get("icon_exact", false)) and not bool(view.get("earned", true)) and not view.has("hidden"),
			"view carries its exact UNACHIEVED art and no hidden flag: %s" % view.get("id"))
	# Rule evaluation and profile encoding are identical with icons.
	var plain := ProgressionCatalog.new()
	var illustrated := ProgressionCatalog.new()
	var plain_list: Array[AchievementDefinition] = []
	var illustrated_list: Array[AchievementDefinition] = []
	for index in range(shipped.achievements.size()):
		var bare := shipped.achievements[index].duplicate() as AchievementDefinition
		bare.achieved_icon = null
		bare.unachieved_icon = null
		plain_list.append(bare)
		# The real pair plus a one-icon fallback: art of every kind at once.
		var art := shipped.achievements[index].duplicate() as AchievementDefinition
		art.icon = texture_at(index)
		illustrated_list.append(art)
	plain.achievements = plain_list
	illustrated.achievements = illustrated_list
	plain.unlocks = shipped.unlocks.duplicate()
	illustrated.unlocks = shipped.unlocks.duplicate()
	var first := ProfileData.create(ProfileOwner.local_owner())
	first.add_counter(ProgressMetrics.RUNS_COMPLETED, 10)
	first.add_counter(ProgressMetrics.ENEMIES_DEFEATED, 1000)
	ProgressMetrics.apply_milestone(first, ProgressMetrics.MILESTONE_CISTERN_TRIAL)
	var second := first.duplicate_profile()
	var plain_grants: Dictionary = ProgressionRules.evaluate(first, plain)
	var art_grants: Dictionary = ProgressionRules.evaluate(second, illustrated)
	check(plain_grants == art_grants and first.equals(second), "icons never change rule evaluation (%s)" % [plain_grants])
	var plain_achievements: Array = plain_grants.get("achievements", [])
	check(plain_achievements.size() >= 3, "the rule fixture actually granted achievements")
	var encoded := ProfileCodec.encode(second)
	check(encoded == ProfileCodec.encode(first) and not encoded.contains("icon") and not encoded.contains("Texture"),
		"the profile encoding has no icon data")
	check(illustrated.validate() == plain.validate(), "catalog validation identical with icons")


# ---------------------------------------------- rows, textures, status --

func _test_rows_and_textures() -> void:
	# The PLAIN fixture (shipped rules, no art): empty and one-icon frames.
	var fixture := plain_catalog()
	var store := lease({"catalog": fixture})
	await seed_progress()
	var writes_before := store.writes
	var saves_before := int(gp.save_requests)
	var signals_before := earned_signals
	var profile_before := profile().duplicate_profile()
	var screen := await open_progress()
	begin("empty_rows")
	var screen_rows: Array = screen.get("rows")
	check(screen.visible and screen_rows.size() == SHIPPED_ORDER.size(), "every shipped achievement has a row")
	var ids: Array[StringName] = screen.call(&"get_row_ids")
	check(ids.slice(0, 2) == SEEDED_EARNED, "earned rows first, catalog order: %s" % [ids.slice(0, 2)])
	var anchor := NAN
	for index in range(screen_rows.size()):
		var row: Control = screen_rows[index]
		var slot: AchievementIconSlot = screen.call(&"get_row_icon_slot", index)
		var box: VBoxContainer = screen.call(&"get_row_text_box", index)
		var context := String(ids[index])
		check(slot != null and box != null, "row has an icon frame and a text column: %s" % context)
		if slot == null or box == null:
			continue
		check(slot_count(row) == 1, "exactly one frame in the row: %s" % context)
		check(slot.get_icon() == null and not slot.has_artwork() and slot.art.texture == null, "the frame is EMPTY: %s" % context)
		check(is_equal_approx(slot.side, AchievementIconSlot.ICON_SIZE), "64 px artwork area: %s" % context)
		var icon_rect := slot.get_global_rect()
		var art_rect := slot.art.get_global_rect()
		var text_rect := box.get_global_rect()
		var row_rect := row.get_global_rect()
		check(absf(icon_rect.size.x - icon_rect.size.y) <= EPS
			and absf(icon_rect.size.x - slot.outer_size()) <= EPS, "square frame %s: %s" % [icon_rect.size, context])
		check(absf(art_rect.size.x - 64.0) <= EPS and absf(art_rect.size.y - 64.0) <= EPS, "64x64 art area %s: %s" % [art_rect.size, context])
		check(absf(icon_rect.position.x - row_rect.position.x - ROW_MARGIN) <= EPS, "frame on the LEFT of the row: %s" % context)
		check(absf(text_rect.position.x - icon_rect.end.x - AchievementIconSlot.TEXT_GAP) <= EPS,
			"text column right of the frame: %s" % context)
		var offset := text_rect.position.x - row_rect.position.x
		if is_nan(anchor):
			anchor = offset
		check(absf(offset - anchor) <= EPS, "same text-column anchor on every row (%.1f vs %.1f): %s" % [offset, anchor, context])
		check(row_rect.grow(0.5).encloses(icon_rect) and row_rect.grow(0.5).encloses(text_rect), "frame and text inside the row: %s" % context)
		check(slot.mouse_filter == Control.MOUSE_FILTER_IGNORE and slot.focus_mode == Control.FOCUS_NONE
			and slot.art.mouse_filter == Control.MOUSE_FILTER_IGNORE and slot.art.focus_mode == Control.FOCUS_NONE,
			"frame and art ignore mouse and focus: %s" % context)
		check(slot.art.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST
			and slot.art.stretch_mode == TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			and slot.art.expand_mode == TextureRect.EXPAND_IGNORE_SIZE, "nearest, keep-aspect, size-independent art: %s" % context)
		var inner_controls := 0
		var focusable := 0
		var catching := 0
		for child in descendants(row):
			var control := child as Control
			if control == null:
				continue
			inner_controls += 1
			if control.focus_mode != Control.FOCUS_NONE:
				focusable += 1
			if control.mouse_filter != Control.MOUSE_FILTER_IGNORE:
				catching += 1
		check(inner_controls > 3 and focusable == 0 and catching == 0, "nothing inside the row takes focus or the mouse: %s" % context)
		check(row.focus_mode == Control.FOCUS_ALL, "the row itself is the one focus target: %s" % context)
		var slot_labels := 0
		for child in descendants(slot):
			if child is Label:
				slot_labels += 1
		check(slot_labels == 0, "no text placeholder in the frame: %s" % context)
		var earned := bool(row.get_meta(&"earned", false))
		check(slot.earned == earned and earned == SEEDED_EARNED.has(ids[index]), "frame status follows the row: %s" % context)
	begin("textures")
	var before_rects := row_rects(screen)
	var before_texts: Array[String] = []
	var before_bars: Array[Vector2] = []
	for index in range(screen_rows.size()):
		before_texts.append(String(screen.call(&"get_row_text", index)))
		var box: VBoxContainer = screen.call(&"get_row_text_box", index)
		var bar := box.get_node("AchievementProgress") as ProgressBar
		before_bars.append(Vector2(bar.value, bar.max_value))
	var renders: int = screen.get("render_count")
	# Populated: every fixture definition gets a one-icon test texture.
	for index in range(fixture.achievements.size()):
		assign_icon(fixture.achievements[index], texture_at(index))
	screen.call(&"refresh")
	await frames(3)
	check(int(screen.get("render_count")) == renders + 1, "the art change re-rendered the list once")
	_check_textured_rows(screen, before_rects, before_texts, before_bars, "populated")
	begin("status")
	screen_rows = screen.get("rows")
	for index in range(screen_rows.size()):
		var row: Control = screen_rows[index]
		var slot: AchievementIconSlot = screen.call(&"get_row_icon_slot", index)
		var text := String(screen.call(&"get_row_text", index))
		var style := slot.get_theme_stylebox("panel") as StyleBoxFlat
		if bool(row.get_meta(&"earned", false)):
			check(slot.earned and style.border_color == AchievementIconSlot.EARNED_BORDER and slot.art.modulate == Color.WHITE,
				"earned frame: gold border, full colour (%s)" % row.get_meta(&"row_id"))
			check(text.contains("Earned") and not text.contains("Progress:"), "earned status is TEXT too (%s)" % row.get_meta(&"row_id"))
		else:
			check(not slot.earned and style.border_color == AchievementIconSlot.FRAME_BORDER
				and slot.art.modulate == AchievementIconSlot.LOCKED_TINT, "unearned frame: neutral border, dimmed art (%s)" % row.get_meta(&"row_id"))
			check(text.contains("Progress: ") and not text.contains("Earned"), "unearned progress is TEXT too (%s)" % row.get_meta(&"row_id"))
	begin("textures")
	# Mixed: only every other catalog entry has art.
	restore_icons()
	for index in range(0, fixture.achievements.size(), 2):
		assign_icon(fixture.achievements[index], texture_at(index >> 1))
	screen.call(&"refresh")
	await frames(3)
	_check_textured_rows(screen, before_rects, before_texts, before_bars, "mixed")
	# Empty again: the fixture is restored and the frames empty; the shared
	# resources were never touched.
	restore_icons()
	screen.call(&"refresh")
	await frames(3)
	for definition in fixture.achievements:
		check(definition.icon == null and definition.display_icon(true) == null, "fixture definition restored: %s" % definition.id)
	for definition in shipped.achievements:
		check(definition.icon == null and definition.has_icon_pair(), "shared definition untouched: %s" % definition.id)
	var after_rects := row_rects(screen)
	screen_rows = screen.get("rows")
	for index in range(screen_rows.size()):
		var slot: AchievementIconSlot = screen.call(&"get_row_icon_slot", index)
		check(slot != null and slot.get_icon() == null, "frame empty again after restoring (%d)" % index)
		var before_text: Rect2 = before_rects[index]["text"]
		var after_text: Rect2 = after_rects[index]["text"]
		check(same_rect(before_text, after_text), "text column back at the same place (%d)" % index)
	begin("no_grants")
	screen.call(&"close")
	await frames(2)
	check(not screen.visible, "Back closes Progress")
	var title: Node = current_scene
	title.call(&"_open_progress")
	await frames(3)
	check(screen.visible, "Progress reopens")
	screen.call(&"close")
	await frames(3)
	check(profile().equals(profile_before), "opening, rendering, changing art and closing leave the profile identical")
	check(store.writes == writes_before, "nothing was saved (%d -> %d)" % [writes_before, store.writes])
	check(int(gp.save_requests) == saves_before, "no save was requested")
	check(earned_signals == signals_before, "no achievement was granted")
	check(int(gp.snapshot().results_committed) >= 1, "the seeded run result was the only commit")
	check(ProfileCodec.encode(profile()) == ProfileCodec.encode(profile_before), "the encoded profile is byte-identical")
	check(int(gp.state) == 1, "GameProgress stays READY")
	check(not bool(gp.dirty), "the profile is not dirty")
	await to_title()
	gp.end_debug_lease()


func _check_textured_rows(screen: Control, before_rects: Array[Dictionary], before_texts: Array[String],
		before_bars: Array[Vector2], context: String) -> void:
	var catalog: ProgressionCatalog = gp.get_catalog()
	var screen_rows: Array = screen.get("rows")
	var ids: Array[StringName] = screen.call(&"get_row_ids")
	var rects := row_rects(screen)
	var textured := 0
	for index in range(screen_rows.size()):
		var row_id := ids[index]
		var definition := catalog.get_achievement(row_id)
		var slot: AchievementIconSlot = screen.call(&"get_row_icon_slot", index)
		var label := "%s %s" % [context, row_id]
		check(definition != null and slot != null, "row resolved: %s" % label)
		if definition == null or slot == null:
			continue
		check(slot.get_icon() == definition.icon, "the row shows exactly its definition's icon: %s" % label)
		var before_icon: Rect2 = before_rects[index]["icon"]
		var before_art: Rect2 = before_rects[index]["art"]
		var before_text: Rect2 = before_rects[index]["text"]
		var before_row: Rect2 = before_rects[index]["row"]
		var now_icon: Rect2 = rects[index]["icon"]
		var now_art: Rect2 = rects[index]["art"]
		var now_text: Rect2 = rects[index]["text"]
		var now_row: Rect2 = rects[index]["row"]
		check(same_rect(before_icon, now_icon) and same_rect(before_art, now_art), "frame geometry unchanged: %s" % label)
		check(same_rect(before_text, now_text), "text column did not move: %s" % label)
		check(same_rect(before_row, now_row), "row size unchanged: %s" % label)
		check(String(screen.call(&"get_row_text", index)) == before_texts[index], "status/progress/description text unchanged: %s" % label)
		var box: VBoxContainer = screen.call(&"get_row_text_box", index)
		var bar := box.get_node("AchievementProgress") as ProgressBar
		check(Vector2(bar.value, bar.max_value) == before_bars[index], "progress bar unchanged: %s" % label)
		check(slot.art.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST, "nearest filter: %s" % label)
		if definition.icon == null:
			check(not slot.has_artwork(), "an unassigned entry stays empty: %s" % label)
			continue
		textured += 1
		var texture_size := Vector2(definition.icon.get_width(), definition.icon.get_height())
		var fit := fitted_rect(now_art, texture_size)
		check(now_art.grow(0.01).encloses(fit), "fitted art never leaves the frame (no cropping): %s" % label)
		check(absf(fit.size.x / fit.size.y - texture_size.x / texture_size.y) <= 0.001, "aspect ratio kept: %s" % label)
		check(absf(maxf(fit.size.x, fit.size.y) - now_art.size.x) <= EPS, "the long side fills the frame: %s" % label)
		check(fit.get_center().distance_to(now_art.get_center()) <= EPS, "art centred: %s" % label)
		check(slot.art.stretch_mode == TextureRect.STRETCH_KEEP_ASPECT_CENTERED, "keep-aspect stretch: %s" % label)
	check(textured > 0, "%s fixture rendered textures (%d)" % [context, textured])


# -------------------------------------------------------------- real pairs --

func _test_real_pairs() -> void:
	begin("real_pairs")
	var seen_paths := {}
	for definition in shipped.achievements:
		var label := String(definition.id)
		check(definition.has_icon_pair() and definition.icon == null, "pair linked, no one-icon fallback: %s" % label)
		if not definition.has_icon_pair():
			continue
		var achieved := definition.achieved_icon
		var unachieved := definition.unachieved_icon
		check(achieved.resource_path == pair_path(definition, true), "ACHIEVED art path: %s" % label)
		check(unachieved.resource_path == pair_path(definition, false), "UNACHIEVED art path: %s" % label)
		check(achieved != unachieved and achieved.resource_path != unachieved.resource_path, "two distinct states: %s" % label)
		check(achieved.get_width() == ART_SIZE and achieved.get_height() == ART_SIZE
			and unachieved.get_width() == ART_SIZE and unachieved.get_height() == ART_SIZE, "256x256 art: %s" % label)
		check(definition.display_icon(true) == achieved and definition.display_icon(false) == unachieved,
			"display_icon resolves each state: %s" % label)
		check(not seen_paths.has(achieved.resource_path) and not seen_paths.has(unachieved.resource_path),
			"no image shared with another achievement: %s" % label)
		seen_paths[achieved.resource_path] = true
		seen_paths[unachieved.resource_path] = true
		# Half a pair is an authoring error and never shown (no fallback icon).
		var half := definition.duplicate() as AchievementDefinition
		half.unachieved_icon = null
		check(not half.validate().is_empty() and half.display_icon(true) == null and half.display_icon(false) == null,
			"a half pair is invalid and never drawn: %s" % label)
	check(seen_paths.size() == SHIPPED_ORDER.size() * 2, "32 distinct reviewed images (%d)" % seen_paths.size())
	# The REAL Progress menu, fresh profile: every row locked, UNACHIEVED art.
	lease()
	var screen := await open_progress()
	_check_pair_rows(screen, {}, "fresh")
	screen.call(&"close")
	await to_title()
	gp.end_debug_lease()
	# A stored profile with all 16 earned: every row shows its ACHIEVED art.
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	var saved := ProfileData.create(ProfileOwner.local_owner())
	var all_earned := {}
	for achievement_id: StringName in SHIPPED_ORDER:
		saved.grant_achievement(achievement_id)
		all_earned[achievement_id] = true
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(saved)
	gp.begin_debug_lease({"store": store})
	check(int(gp.get_earned_count()) == SHIPPED_ORDER.size(), "the stored profile holds all 16 achievements")
	screen = await open_progress()
	_check_pair_rows(screen, all_earned, "all earned")
	screen.call(&"close")
	await to_title()
	gp.end_debug_lease()
	# Mixed, from real run facts: earned and locked art side by side.
	lease()
	await seed_progress()
	var mixed := {}
	for achievement_id in SEEDED_EARNED:
		mixed[achievement_id] = true
	screen = await open_progress()
	_check_pair_rows(screen, mixed, "mixed")
	# Concealment wins over a real pair: the frame stays empty, same size.
	var source := shipped.get_achievement(&"survival_victory")
	var view := {"id": source.id, "name": source.display_name, "description": source.description, "value": 0,
		"goal": source.goal, "earned": false, "missing": PackedStringArray(), "icon": source.display_icon(false),
		"icon_exact": true, "hidden": true}
	var hidden_row: Control = screen.call(&"_achievement_row", view)
	var hidden_slot := hidden_row.get_node_or_null(^"Layout/Icon") as AchievementIconSlot
	check(hidden_slot != null and not hidden_slot.has_artwork() and hidden_slot.get_assigned_icon() == source.unachieved_icon
		and is_equal_approx(hidden_slot.side, AchievementIconSlot.ICON_SIZE), "a concealed real pair never draws its art")
	hidden_row.free()
	screen.call(&"close")
	await to_title()
	gp.end_debug_lease()


func _check_pair_rows(screen: Control, earned_ids: Dictionary, context: String) -> void:
	# Every shipped row of the real Progress screen shows EXACTLY the art of
	# its state, undimmed and untinted, in the unchanged slot geometry.
	var screen_rows: Array = screen.get("rows")
	var ids: Array[StringName] = screen.call(&"get_row_ids")
	check(screen.visible and ids.size() == SHIPPED_ORDER.size(), "%s: every shipped achievement has a row" % context)
	var anchor := NAN
	for index in range(ids.size()):
		var row: Control = screen_rows[index]
		var definition := shipped.get_achievement(ids[index])
		var slot: AchievementIconSlot = screen.call(&"get_row_icon_slot", index)
		var box: VBoxContainer = screen.call(&"get_row_text_box", index)
		var label := "%s %s" % [context, ids[index]]
		check(definition != null and slot != null and box != null, "row resolved: %s" % label)
		if definition == null or slot == null or box == null:
			continue
		var earned := earned_ids.has(ids[index])
		check(bool(row.get_meta(&"earned", false)) == earned and slot.earned == earned, "row state: %s" % label)
		var expected := definition.achieved_icon if earned else definition.unachieved_icon
		check(expected != null and slot.get_icon() == expected and slot.has_artwork() and slot.get_assigned_icon() == expected,
			"exact %s art: %s" % ["ACHIEVED" if earned else "UNACHIEVED", label])
		check(slot.exact and slot.art.modulate == Color.WHITE and slot.art.self_modulate == Color.WHITE
			and slot.modulate == Color.WHITE and slot.self_modulate == Color.WHITE and row.modulate == Color.WHITE,
			"drawn as authored, never dimmed or tinted: %s" % label)
		var style := slot.get_theme_stylebox("panel") as StyleBoxFlat
		check(style != null and style.border_color == (AchievementIconSlot.EARNED_BORDER if earned else AchievementIconSlot.FRAME_BORDER),
			"frame border follows the state: %s" % label)
		var text := String(screen.call(&"get_row_text", index))
		if earned:
			check(text.contains("Earned") and not text.contains("Progress:"), "earned state is TEXT too: %s" % label)
		else:
			check(text.contains("Progress: ") and not text.contains("Earned"), "locked progress is TEXT too: %s" % label)
		var art_rect := slot.art.get_global_rect()
		check(is_equal_approx(slot.side, AchievementIconSlot.ICON_SIZE) and absf(art_rect.size.x - 64.0) <= EPS
			and absf(art_rect.size.y - 64.0) <= EPS and slot.art.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST
			and slot.art.stretch_mode == TextureRect.STRETCH_KEEP_ASPECT_CENTERED, "64 px keep-aspect nearest art: %s" % label)
		var offset := box.get_global_rect().position.x - row.get_global_rect().position.x
		if is_nan(anchor):
			anchor = offset
		check(absf(offset - anchor) <= EPS, "one text anchor on every row: %s" % label)
		check(row.focus_mode == Control.FOCUS_ALL and slot.focus_mode == Control.FOCUS_NONE
			and slot.mouse_filter == Control.MOUSE_FILTER_IGNORE, "the row stays the one focus target: %s" % label)


# --------------------------------------------------------------- concealed --

func _test_concealed() -> void:
	begin("concealed")
	var texture := texture_at(1)
	var slot := AchievementIconSlot.new()
	slot.set_icon(texture, true, false)
	var shown_size := slot.custom_minimum_size
	check(slot.get_icon() == texture and slot.has_artwork(), "a visible entry shows its art")
	slot.set_icon(texture, false, true)
	check(slot.get_icon() == null and not slot.has_artwork() and slot.get_assigned_icon() == texture,
		"a concealed entry never draws its assigned art")
	check(slot.custom_minimum_size == shown_size and is_equal_approx(slot.side, AchievementIconSlot.ICON_SIZE),
		"the concealed frame keeps the same size")
	slot.set_icon(null, false)
	check(slot.get_icon() == null and slot.custom_minimum_size == shown_size, "null keeps the same empty frame")
	slot.free()
	# Through the real row builder with a view that carries "hidden".
	lease()
	var screen := await open_progress()
	var view := {"id": &"test_concealed", "name": "Concealed test", "description": "Concealed test description",
		"value": 0, "goal": 1, "earned": false, "missing": PackedStringArray(), "icon": texture, "hidden": true}
	var hidden_row: Control = screen.call(&"_achievement_row", view)
	var hidden_slot := hidden_row.get_node_or_null(^"Layout/Icon") as AchievementIconSlot
	check(hidden_slot != null and hidden_slot.get_icon() == null, "a hidden view's row keeps its frame empty")
	view["hidden"] = false
	var shown_row: Control = screen.call(&"_achievement_row", view)
	var shown_slot := shown_row.get_node_or_null(^"Layout/Icon") as AchievementIconSlot
	check(shown_slot != null and shown_slot.get_icon() == texture, "the same view without hidden shows the art")
	check(hidden_slot != null and shown_slot != null and hidden_slot.custom_minimum_size == shown_slot.custom_minimum_size,
		"hidden and shown frames reserve identical space")
	check(int(hidden_row.focus_mode) == Control.FOCUS_ALL and int(shown_row.focus_mode) == Control.FOCUS_ALL, "both stay ordinary focusable rows")
	hidden_row.free()
	shown_row.free()
	screen.call(&"close")
	await to_title()
	gp.end_debug_lease()


# -------------------------------------------------------------- responsive --

func _test_responsive() -> void:
	begin("responsive")
	check(is_equal_approx(AchievementIconSlot.side_for_width(0.0), 64.0), "unknown width -> 64")
	check(is_equal_approx(AchievementIconSlot.side_for_width(NAN), 64.0), "NaN width -> 64")
	check(is_equal_approx(AchievementIconSlot.side_for_width(-5.0), 64.0), "negative width -> 64")
	check(is_equal_approx(AchievementIconSlot.side_for_width(576.0), 64.0), "the shipped list width -> 64")
	check(is_equal_approx(AchievementIconSlot.side_for_width(1.0e9), 64.0), "never above 64")
	check(is_equal_approx(AchievementIconSlot.side_for_width(400.0), 48.0), "a narrow list shrinks the frame (400 -> 48)")
	check(is_equal_approx(AchievementIconSlot.side_for_width(120.0), AchievementIconSlot.MIN_ICON_SIZE), "bounded below by MIN_ICON_SIZE")
	var probe := AchievementIconSlot.new()
	probe.set_side(10.0)
	check(is_equal_approx(probe.side, AchievementIconSlot.MIN_ICON_SIZE), "set_side clamps up")
	probe.set_side(INF)
	check(is_equal_approx(probe.side, 64.0), "set_side rejects infinity")
	probe.set_side(52.6)
	check(is_equal_approx(probe.side, 52.0) and probe.custom_minimum_size == Vector2(56.0, 56.0), "whole pixels, square, border outside")
	probe.free()
	# Real scene: a deliberately narrowed panel (stress fixture; the shipped
	# panel is never narrower than 660 logical px).
	lease()
	await seed_progress()
	var screen := await open_progress()
	var panel := screen.get_node("Center/Panel") as Control
	var status := screen.get("status_label") as Control
	var scroll := screen.get("scroll") as ScrollContainer
	var wide_width := scroll.size.x
	var shipped_panel_min := panel.custom_minimum_size
	var shipped_status_min := status.custom_minimum_size
	panel.custom_minimum_size = Vector2.ZERO
	status.custom_minimum_size = Vector2.ZERO
	await frames(4)
	var narrow_width := scroll.size.x
	var expected := AchievementIconSlot.side_for_width(narrow_width - ROW_MARGIN * 2.0)
	print("RESPONSIVE list width wide=%.1f narrow=%.1f side=%.1f" % [wide_width, narrow_width, expected])
	check(narrow_width < wide_width, "the stress fixture really narrowed the list (%.1f < %.1f)" % [narrow_width, wide_width])
	var screen_rows: Array = screen.get("rows")
	var anchor := NAN
	for index in range(screen_rows.size()):
		var row: Control = screen_rows[index]
		var slot: AchievementIconSlot = screen.call(&"get_row_icon_slot", index)
		var box: VBoxContainer = screen.call(&"get_row_text_box", index)
		check(is_equal_approx(slot.side, expected), "every frame uses the bounded side (%d: %.1f)" % [index, slot.side])
		var offset := box.get_global_rect().position.x - row.get_global_rect().position.x
		if is_nan(anchor):
			anchor = offset
		check(absf(offset - anchor) <= EPS and absf(slot.get_global_rect().size.x - slot.outer_size()) <= EPS,
			"one anchor and a square frame while narrow (%d)" % index)
	panel.custom_minimum_size = shipped_panel_min
	status.custom_minimum_size = shipped_status_min
	await frames(4)
	var slot_back: AchievementIconSlot = screen.call(&"get_row_icon_slot", 0)
	check(is_equal_approx(slot_back.side, 64.0), "restoring the width restores the 64 px frame")
	screen.call(&"close")
	await to_title()
	gp.end_debug_lease()


# -------------------------------------------------------------- navigation --

func _test_navigation() -> void:
	lease()
	await seed_progress()
	await to_title()
	begin("navigation")
	var title: Node = current_scene
	await tap_pad(JOY_BUTTON_X)
	(title.get("progress_button") as Button).grab_focus()
	await tap_pad(JOY_BUTTON_A)
	var screen: Control = title.get("progress_screen")
	var achievements_tab := screen.get("achievements_tab") as Button
	var content_tab := screen.get("content_tab") as Button
	var back_button := screen.get("back_button") as Button
	var scroll := screen.get("scroll") as ScrollContainer
	check(screen.visible and achievements_tab.has_focus(), "controller Confirm opens Progress on the Achievements tab")
	var prompt_bar := screen.get("prompt_bar") as Control
	check(prompt_bar != null and prompt_bar.is_visible_in_tree(), "the live prompt bar is still shown")
	var screen_rows: Array = screen.get("rows")
	var last_scroll := scroll.scroll_vertical
	var monotonic := true
	for index in range(screen_rows.size()):
		await tap_pad(JOY_BUTTON_DPAD_DOWN)
		var row: Control = screen_rows[index]
		check(focus_owner() == row, "D-pad down reaches row %d (one focus target per row)" % index)
		check(not (focus_owner() is AchievementIconSlot) and not (focus_owner() is TextureRect), "focus never lands on the frame (%d)" % index)
		check(row_visible_in_scroll(screen, row), "the focused row is scrolled into view (%d)" % index)
		if scroll.scroll_vertical < last_scroll:
			monotonic = false
		last_scroll = scroll.scroll_vertical
	check(monotonic and scroll.scroll_vertical > 0, "scrolling follows focus down the list (%d)" % scroll.scroll_vertical)
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	check(back_button.has_focus(), "the last row leads to Back")
	await tap_key(KEY_UP)
	check(focus_owner() == screen_rows[screen_rows.size() - 1], "keyboard Up returns to the last row")
	await tap_key(KEY_UP)
	check(focus_owner() == screen_rows[screen_rows.size() - 2], "keyboard Up moves one row")
	# A mouse click on the (empty) frame focuses the ROW, never the frame.
	var target_index := screen_rows.size() - 3
	var target: Control = screen_rows[target_index]
	scroll.ensure_control_visible(target)
	await frames(2)
	var slot: AchievementIconSlot = screen.call(&"get_row_icon_slot", target_index)
	await click_at(slot.get_global_rect().get_center())
	check(focus_owner() == target, "a click on the empty frame focuses its row")
	check(screen.visible and int(screen.get("tab")) == 0, "the click changes nothing else")
	# Tabs and Back keep their behaviour.
	achievements_tab.grab_focus()
	await frames(2)
	await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	check(content_tab.has_focus(), "Right moves to the Content tab")
	await tap_pad(JOY_BUTTON_A)
	check(int(screen.get("tab")) == 1 and content_tab.has_focus() and scroll.scroll_vertical == 0,
		"Confirm shows Content from the top")
	begin("content_tab")
	screen_rows = screen.get("rows")
	var ids: Array[StringName] = screen.call(&"get_row_ids")
	# Gravebound Pursuer feature (intentional): the registered FUTURE world
	# Necropolis is appended as a fifth, LOCKED Content row.
	check(ids == [&"character.gunslinger", &"character.scattergunner", &"character.desert_reaper", &"starting_map.desert_dunes",
		&"starting_map.necropolis"], "Content lists every unlock rule")
	for index in range(screen_rows.size()):
		var row: Control = screen_rows[index]
		check(screen.call(&"get_row_icon_slot", index) == null and slot_count(row) == 0, "no artwork frame on Content row %d" % index)
		check(row.get_child_count() == 1 and row.get_child(0) is VBoxContainer, "Content row %d keeps child 0 = text VBox" % index)
		var box: VBoxContainer = screen.call(&"get_row_text_box", index)
		check(box == row.get_child(0) and absf(box.get_global_rect().position.x - row.get_global_rect().position.x - ROW_MARGIN) <= EPS,
			"Content text starts at the row margin (no reserved space) (%d)" % index)
		if index < 4:
			check(String(screen.call(&"get_row_text", index)).contains("Available from the start"), "Content row %d text unchanged" % index)
	check(String(screen.call(&"get_row_text", 3)).contains("Starting world: Desert Dunes"), "the starting world is named")
	check(String(screen.call(&"get_row_text", 4)).contains("Starting world: Necropolis")
		and String(screen.call(&"get_row_text", 4)).contains("The Hunter Becomes the Hunted"),
		"the locked future world names its requirement")
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	check(focus_owner() == screen_rows[0], "D-pad down reaches the first Content row")
	for _step in range(screen_rows.size()):
		await tap_pad(JOY_BUTTON_DPAD_DOWN)
	check(back_button.has_focus(), "the last Content row leads to Back")
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	check(content_tab.has_focus(), "down from Back wraps to the current (Content) tab")
	begin("navigation")
	await tap_pad(JOY_BUTTON_B)
	check(not screen.visible and (title.get("progress_button") as Button).has_focus(), "controller Back closes only Progress")
	await tap_pad(JOY_BUTTON_A)
	check(screen.visible and int(screen.get("tab")) == 0 and scroll.scroll_vertical == 0, "reopening starts at the top of Achievements")
	await tap_key(KEY_ESCAPE)
	check(not screen.visible and current_scene == title, "Escape closes Progress without leaving the title")
	await to_title()
	gp.end_debug_lease()


# ---------------------------------------------------------------- rerender --

func _test_rerender() -> void:
	var store := lease()
	await seed_progress()
	await to_title()
	begin("rerender")
	var title: Node = current_scene
	await tap_key(KEY_F9)
	(title.get("progress_button") as Button).grab_focus()
	await tap_key(KEY_ENTER)
	var screen: Control = title.get("progress_screen")
	var scroll := screen.get("scroll") as ScrollContainer
	check(screen.visible, "keyboard Enter opens Progress")
	await tap_key(KEY_UP)
	await tap_key(KEY_UP)
	var screen_rows: Array = screen.get("rows")
	var focused: Control = focus_owner()
	check(focused == screen_rows[screen_rows.size() - 1], "Up, Up from the tab reaches the last row")
	var focused_id := StringName(focused.get_meta(&"row_id", &"")) if focused != null else &""
	var start_scroll := scroll.scroll_vertical
	check(start_scroll > 0, "the list is scrolled to its end (%d)" % start_scroll)
	gl.enable_pseudo_locale()
	for locale: String in ["de", "pl", "en_XA", "en"]:
		var renders: int = screen.get("render_count")
		gl.set_locale_now(locale)
		await frames(3)
		focused = focus_owner()
		var same_id := focused != null and StringName(focused.get_meta(&"row_id", &"")) == focused_id
		check(int(screen.get("render_count")) == renders + 1, "%s re-renders once" % locale)
		check(same_id and row_visible_in_scroll(screen, focused), "%s keeps the focused row by id and visible" % locale)
		check(scroll.scroll_vertical > 0 and scroll.follow_focus, "%s does not reset the list to the top (%d)" % [locale, scroll.scroll_vertical])
	# Input presentation changes never re-render or move the list.
	var steady_scroll := scroll.scroll_vertical
	var steady_renders: int = screen.get("render_count")
	gi._on_pad_activity(PAD)
	await frames(2)
	gi.set_prompt_family(&"playstation")
	await frames(2)
	gi.set_prompt_family(&"xbox")
	await frames(2)
	await tap_key(KEY_F9)
	focused = focus_owner()
	check(int(screen.get("render_count")) == steady_renders, "device and prompt family switches do not rebuild rows")
	check(focused != null and StringName(focused.get_meta(&"row_id", &"")) == focused_id and scroll.scroll_vertical == steady_scroll,
		"device and prompt family switches keep focus and scroll exactly")
	# An art change keeps EXACT geometry, scroll and focus.
	var rects_before := row_rects(screen)
	for index in range(shipped.achievements.size()):
		assign_icon(shipped.achievements[index], texture_at(index + 2))
	screen.call(&"refresh")
	await frames(3)
	var rects_after := row_rects(screen)
	var identical := rects_before.size() == rects_after.size()
	for index in range(mini(rects_before.size(), rects_after.size())):
		var a_row: Rect2 = rects_before[index]["row"]
		var b_row: Rect2 = rects_after[index]["row"]
		var a_text: Rect2 = rects_before[index]["text"]
		var b_text: Rect2 = rects_after[index]["text"]
		if not same_rect(a_row, b_row) or not same_rect(a_text, b_text):
			identical = false
	focused = focus_owner()
	check(identical, "assigning art moves no row and no text column")
	check(scroll.scroll_vertical == steady_scroll and focused != null and StringName(focused.get_meta(&"row_id", &"")) == focused_id,
		"assigning art keeps scroll and focus exactly")
	restore_icons()
	screen.call(&"refresh")
	await frames(3)
	check(scroll.scroll_vertical == steady_scroll, "removing art keeps scroll exactly")
	# A live award reorders rows: the focused row follows its id.
	await tap_key(KEY_UP)
	await tap_key(KEY_UP)
	focused = focus_owner()
	var middle_id := StringName(focused.get_meta(&"row_id", &"")) if focused != null else &""
	var middle_index := row_index(screen, middle_id)
	check(middle_id != &"" and middle_index > 2, "a lower row is focused (%s)" % middle_id)
	var writes_before := store.writes
	var record: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "eligible": true})
	record.record_milestone(ProgressMetrics.MILESTONE_FORGOTTEN_SHELTER, ProgressMetrics.IDENTITY_HUMAN)
	await frames(3)
	focused = focus_owner()
	check(gp.is_achievement_earned(&"forgotten_shelter_found") and row_index(screen, &"forgotten_shelter_found") < 3,
		"the new award moved into the earned group")
	check(focused != null and StringName(focused.get_meta(&"row_id", &"")) == middle_id and row_visible_in_scroll(screen, focused),
		"the focused row keeps its id and stays visible after reordering")
	check(scroll.scroll_vertical > 0, "a live award does not reset the list to the top")
	check(store.writes == writes_before + 1, "the real award saves once (rendering adds nothing)")
	# Tab focus + language change keeps the tab focused (unchanged).
	(screen.get("achievements_tab") as Button).grab_focus()
	await frames(2)
	gl.set_locale_now("de")
	await frames(3)
	check((screen.get("achievements_tab") as Button).has_focus(), "a focused tab stays focused across a language change")
	gl.set_locale_now("en")
	await frames(2)
	# Tab switches still start at the top.
	screen.call(&"_select_tab", 1)
	await frames(2)
	screen.call(&"_select_tab", 0)
	await frames(2)
	check(scroll.scroll_vertical == 0, "a tab switch starts at the top")
	record.abandon()
	screen.call(&"close")
	await to_title()
	gl.disable_pseudo_locale()
	gp.end_debug_lease()


# ------------------------------------------------------------------ layout --

func _test_layout() -> void:
	var catalog := test_catalog()
	lease({"catalog": catalog})
	await seed_progress()
	begin("layout")
	check(catalog.validate().is_empty(), "the TEST catalog is valid")
	check(gp.is_achievement_earned(LONG_EARNED) and not gp.is_achievement_earned(LONG_LOCKED), "long earned and long locked entries exist")
	# Mixed art on the DUPLICATED test definitions (alternate rows).
	for index in range(catalog.achievements.size()):
		if index % 2 == 0:
			assign_icon(catalog.achievements[index], texture_at(index >> 1))
	var screen := await open_progress()
	var scroll := screen.get("scroll") as ScrollContainer
	var panel := screen.get_node("Center/Panel") as Control
	var back_button := screen.get("back_button") as Control
	var prompt_bar := screen.get("prompt_bar") as Control
	gl.enable_pseudo_locale()
	for window: Vector2i in WINDOWS:
		set_window(window)
		await frames(4)
		var visible_rect := root.get_visible_rect()
		print("LAYOUT WINDOW requested=%s applied=%s logical=%s" % [window, root.size, visible_rect.size])
		for locale: String in LOCALES:
			gl.set_locale_now(locale)
			await frames(4)
			var where := "%s %dx%d" % [locale, window.x, window.y]
			check(visible_rect.grow(0.5).encloses(panel.get_global_rect()), "the panel lies inside the logical visible rect (%s)" % where)
			var scroll_rect := scroll.get_global_rect()
			var back_rect := back_button.get_global_rect()
			check(scroll_rect.end.y <= back_rect.position.y + 0.5 and not scroll_rect.intersects(prompt_bar.get_global_rect()),
				"the list never overlaps Back or the prompt footer (%s)" % where)
			var screen_rows: Array = screen.get("rows")
			check(screen_rows.size() == catalog.achievements.size(), "every entry has a row (%s)" % where)
			var anchor := NAN
			for index in range(screen_rows.size()):
				var row: Control = screen_rows[index]
				scroll.ensure_control_visible(row)
				await frames(1)
				_check_row_layout(screen, index, where)
				var box: VBoxContainer = screen.call(&"get_row_text_box", index)
				var offset := box.get_global_rect().position.x - row.get_global_rect().position.x
				if is_nan(anchor):
					anchor = offset
				check(absf(offset - anchor) <= EPS, "one text anchor for empty and textured rows (%s, %d)" % [where, index])
			var long_row := row_index(screen, LONG_LOCKED)
			check(long_row >= 0 and String(screen.call(&"get_row_text", long_row)).contains("Keeper of the Endless Sandstorm"),
				"the long locked entry renders (%s)" % where)
	set_window(Vector2i(1280, 720))
	await frames(3)
	gl.set_locale_now("en")
	gl.disable_pseudo_locale()
	screen.call(&"close")
	restore_icons()
	await to_title()
	gp.end_debug_lease()


func _check_row_layout(screen: Control, index: int, where: String) -> void:
	var screen_rows: Array = screen.get("rows")
	var row: Control = screen_rows[index]
	var slot: AchievementIconSlot = screen.call(&"get_row_icon_slot", index)
	var box: VBoxContainer = screen.call(&"get_row_text_box", index)
	var context := "%s, row %d %s" % [where, index, row.get_meta(&"row_id")]
	var row_rect := row.get_global_rect()
	var scroll := screen.get("scroll") as ScrollContainer
	var scroll_rect := scroll.get_global_rect()
	if row_rect.size.y <= scroll_rect.size.y:
		check(scroll_rect.grow(1.0).encloses(row_rect), "row scrolls fully into view (%s)" % context)
	else:
		check(scroll_rect.grow(1.0).has_point(row_rect.position), "a tall row's top scrolls into view (%s)" % context)
	var icon_rect := slot.get_global_rect()
	var text_rect := box.get_global_rect()
	check(row_rect.grow(0.5).encloses(icon_rect) and row_rect.grow(0.5).encloses(text_rect), "frame and text inside the row (%s)" % context)
	check(text_rect.position.x >= icon_rect.end.x + AchievementIconSlot.TEXT_GAP - EPS, "text never overlaps the frame (%s)" % context)
	check(absf(icon_rect.size.x - icon_rect.size.y) <= EPS and is_equal_approx(slot.side, 64.0), "square 64 px frame (%s)" % context)
	for child in box.get_children():
		var label := child as Label
		if label == null:
			continue
		var label_rect := label.get_global_rect()
		check(label.get_visible_line_count() >= label.get_line_count() and label_rect.size.y + 0.5 >= label.get_combined_minimum_size().y
			and text_rect.grow(0.5).encloses(label_rect),
			"every wrapped line visible inside the text column (%s: %d lines '%s')" % [context, label.get_line_count(), label.text.left(24)])
