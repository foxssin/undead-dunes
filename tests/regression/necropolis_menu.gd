extends SceneTree

# ---------------------------------------------------------------------------
# NECROPOLIS MENU: the shipped, playable Necropolis through the real menu flow
# Title -> MapSelection -> CharacterSelect -> RunLoading -> Arena
# (MemoryProfileStore leases; the real persisted files stay byte-identical).
#
#   locked     fresh profile: the card reads "Locked" with the unlock hint
#              and the lock reason; every confirm path is refused with
#              world_locked; nothing is committed
#   unlocked   earning "The Hunter Becomes the Hunted" while the screen is
#              open re-renders the card live as "Ready to play" (EN/DE/PL)
#   play       Confirm -> CharacterSelect summarises "World: Necropolis" with
#              no refusal; the loading line names the Necropolis; Play starts
#              the REAL arena serving the Necropolis
#   mode       Survive 15 Min: the earned Necropolis card reads "Ready to
#              play", Confirm -> CharacterSelect names the regular finale goal,
#              Play starts the REAL Survive 15 Min arena in the Necropolis
#              (regular finale armed, no hunter, no Pursuer objective); the
#              Desert's Survive 15 Min goal still names the Pursuer
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/necropolis_menu.gd
# Prints "SECTION <name> checks=N" and "NECROPOLIS MENU checks=N failures=M
# sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const RunEntryPolicy := preload("res://scripts/progression/unlocks/run_entry_policy.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const MAP_SCENE := "res://scenes/ui/menus/map_selection.tscn"
const SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const RUN_LOADING_SCRIPT := "res://scripts/ui/menus/run_loading.gd"
const HINT := "Defeat the Gravebound Pursuer on the Desert Dunes in Endless or Survive 15 Min."
const REGULAR_FINALE_GOAL := "Choose a weapon. Survive fifteen minutes of timed events and two Gravekeepers, then slay the final Gravekeeper at 15:00."
const PURSUER_FINALE_GOAL := "Choose a weapon. Survive fifteen minutes of timed events and two Abominations, then slay the Gravebound Pursuer at 15:00."
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"locked": 6, "unlocked": 5, "play": 6, "mode": 8}

var checks := 0
var failures := 0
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


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved := {"mode": int(session.selected_mode), "character": int(session.selected_character), "map": session.selected_map_id}
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	gl.set_locale_now("en")
	await _test_locked_and_unlocked()
	await _test_play()
	await _test_mode()
	paused = false
	session.selected_map_id = &"desert_dunes"
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_mode = int(saved.mode)
	session.selected_character = int(saved.character)
	session.selected_map_id = saved.map
	gl.set_locale_now("en")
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
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count >= int(SECTION_MINIMUMS[name_value]):
			complete += 1
		else:
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
	print("NECROPOLIS MENU checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func lease() -> void:
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})


func grant() -> void:
	var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"})
	run.record_kill(&"gravebound_pursuer", 91)
	run.record_scheduled_boss(91)
	run.record_hunter_victory(91, &"gravebound_pursuer")
	run.abandon()


func open(path: String) -> Node:
	paused = false
	change_scene_to_file(path)
	await frames(6)
	return current_scene


func on(path: String) -> bool:
	return current_scene != null and current_scene.scene_file_path == path


func card_status(screen: Node, map_id: StringName) -> String:
	var card := screen.call("card_for", map_id) as Button
	return (card.get_node("MarginContainer/VBoxContainer/StatusLabel") as Label).text if card != null else ""


# -------------------------------------------------------- locked/unlocked --

func _test_locked_and_unlocked() -> void:
	begin("locked")
	lease()
	session.selected_mode = 0
	session.selected_character = 0
	session.selected_map_id = &"desert_dunes"
	var worlds: Node = await open(MAP_SCENE)
	check(worlds.call("entry_ids") == [&"desert_dunes", &"necropolis"], "both starting worlds are offered")
	(worlds.call("card_for", &"necropolis") as Button).grab_focus()
	await frames(2)
	check(StringName(worlds.get("highlighted_id")) == &"necropolis" and card_status(worlds, &"necropolis") == "Locked",
		"fresh profile: the ready Necropolis card reads Locked")
	var lines: PackedStringArray = worlds.call("detail_lines")
	check(lines == PackedStringArray(["Locked. " + HINT, "This world is still locked."]), "the unlock hint, then the lock reason")
	check(not bool(worlds.call("is_confirm_enabled")), "Confirm is disabled while locked")
	check(not bool(worlds.call("confirm_selection", &"necropolis")) and StringName(worlds.get("last_refusal")) == RunEntryPolicy.LOCKED,
		"confirming it is refused with world_locked")
	check(on(MAP_SCENE) and session.selected_map_id == &"desert_dunes" and int(worlds.get("scene_requests")) == 0, "nothing committed")
	begin("unlocked")
	grant()
	await frames(3)
	check(card_status(worlds, &"necropolis") == "Ready to play" and bool(worlds.call("is_confirm_enabled")),
		"earning the hunter achievement re-renders the card live: Ready to play, Confirm enabled")
	check((worlds.call("detail_lines") as PackedStringArray) == PackedStringArray(["Confirm to choose your survivor next."]),
		"the details say what Confirm does")
	gl.set_locale_now("de")
	await frames(3)
	check(card_status(worlds, &"necropolis") == LocText.translate("Ready to play") and card_status(worlds, &"necropolis") != "Ready to play",
		"DE: translated ready status")
	gl.set_locale_now("pl")
	await frames(3)
	check(card_status(worlds, &"necropolis") == LocText.translate("Ready to play") and card_status(worlds, &"necropolis") != "Ready to play",
		"PL: translated ready status")
	gl.set_locale_now("en")
	await frames(2)
	check(session.selected_map_id == &"desert_dunes", "browsing and language changes commit nothing")


# ------------------------------------------------------------------- play --

func _test_play() -> void:
	begin("play")
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	var worlds: Node = await open(MAP_SCENE)
	(worlds.call("card_for", &"necropolis") as Button).grab_focus()
	await frames(2)
	check(bool(worlds.call("confirm_highlighted")), "Confirm accepts the earned Necropolis")
	await frames(4)
	var select: Node = current_scene
	check(on(SELECT_SCENE) and session.selected_map_id == &"necropolis", "CharacterSelect with the confirmed Necropolis")
	check((select.get("world_summary") as Label).text == "World: Necropolis" and not (select.get("world_label") as Label).visible,
		"the summary names it; no refusal")
	var loading: Node = load(RUN_LOADING_SCRIPT).new()
	# The loading line is the map's stable key (translated by the loading Label).
	var loading_key := String(loading.call("loading_message"))
	check(loading_key == "pursuer.preparing_necropolis" and LocText.is_key(loading_key)
		and LocText.source(loading_key) == "Preparing the necropolis...", "the loading line names the Necropolis")
	loading.free()
	select.call("_play")
	await frames(14)
	var arena: Node = current_scene
	check(on(ARENA_SCENE) and not bool(arena.get("entry_refused")) and (arena.get("map") as MapDefinition).id == &"necropolis",
		"Play starts the real arena serving the Necropolis")
	check(arena.areas.get_current_id() == &"necropolis" and arena.progress_run.starting_map_id == &"necropolis",
		"in the Necropolis area, with its starting-map fact")
	arena.call("toggle_pause")
	arena.call("leave_paused_run", false)
	await frames(8)


# ------------------------------------------------------------------- mode --

func instructions_key(select: Node) -> String:
	# The goal sentence is stored as a stable message key.
	var label := select.get_node_or_null("MarginContainer/VBoxContainer/Instructions") as Label
	return label.text if label != null else ""


func instructions_of(select: Node) -> String:
	# What the player reads: the key through the Label's own auto translation
	# (the suite runs these steps in English).
	var label := select.get_node_or_null("MarginContainer/VBoxContainer/Instructions") as Label
	if label == null or not label.can_auto_translate():
		return ""
	return label.tr(label.text)


func _test_mode() -> void:
	begin("mode")
	session.selected_mode = 2
	session.selected_map_id = &"desert_dunes"
	var worlds: Node = await open(MAP_SCENE)
	check(card_status(worlds, &"necropolis") == "Ready to play" and card_status(worlds, &"desert_dunes") == "Ready to play",
		"Survive 15 Min: the earned Necropolis and the Desert both read Ready to play")
	(worlds.call("card_for", &"necropolis") as Button).grab_focus()
	await frames(2)
	check(bool(worlds.call("is_confirm_enabled"))
		and (worlds.call("detail_lines") as PackedStringArray) == PackedStringArray(["Confirm to choose your survivor next."]),
		"Confirm enabled, the details say what Confirm does")
	check(bool(worlds.call("confirm_highlighted")), "Confirm accepts the Necropolis in Survive 15 Min")
	await frames(4)
	var select: Node = current_scene
	check(on(SELECT_SCENE) and session.selected_map_id == &"necropolis" and int(session.selected_mode) == 2
		and not (select.get("world_label") as Label).visible, "CharacterSelect with the confirmed Necropolis, no refusal")
	check(instructions_key(select) == "gravekeeper.choose_weapon_survive_fifteen_minutes"
		and LocText.source(instructions_key(select)) == REGULAR_FINALE_GOAL
		and instructions_of(select) == REGULAR_FINALE_GOAL, "the goal names the regular finale, never the Pursuer")
	select.call("_play")
	await frames(14)
	var arena: Node = current_scene
	check(on(ARENA_SCENE) and not bool(arena.get("entry_refused")) and (arena.get("map") as MapDefinition).id == &"necropolis"
		and bool(arena.get("is_survival")) and is_equal_approx(float(arena.get("survival_duration")), 900.0),
		"Play starts the real Survive 15 Min arena serving the Necropolis")
	check(bool(arena.bosses.is_finale_substitute()) and int(arena.bosses.hunter_status) == 0
		and arena.bosses.schedule.midbosses.size() == 2, "its plan: two midbosses and the regular finale, no hunter")
	check(String(arena.hud.mode_label.text) == "SURVIVE 15 MIN + SLAY THE BOSS", "the HUD objective names no Pursuer")
	arena.call("toggle_pause")
	arena.call("leave_paused_run", false)
	await frames(8)
	session.selected_map_id = &"desert_dunes"
	var desert_select: Node = await open(SELECT_SCENE)
	check(instructions_key(desert_select) == "pursuer.choose_weapon_survive_fifteen_minutes"
		and LocText.source(instructions_key(desert_select)) == PURSUER_FINALE_GOAL
		and instructions_of(desert_select) == PURSUER_FINALE_GOAL, "the Desert's Survive 15 Min goal still names the Pursuer")
	session.selected_map_id = &"desert_dunes"
	session.selected_mode = 0
