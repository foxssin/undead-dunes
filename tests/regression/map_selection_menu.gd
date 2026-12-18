extends SceneTree

# ---------------------------------------------------------------------------
# MAP SELECTION MENU: the real menu flow Title -> MapSelection ->
# CharacterSelect -> RunLoading -> Arena with real scenes and real input
# (docs/ARCHITECTURE.md "Menu flow and starting-world selection").
#
#   title       direct Title Play by keyboard: the chosen mode is applied and
#               shown, the world screen opens on the ready Desert Dunes, no
#               Cistern card, Back returns to the Title with Start focused and
#               the mode kept
#   browse      keyboard / D-pad / Tab / mouse hover highlight details only;
#               a click on the Necropolis is refused; RunSession, coins,
#               profile, saves, runs and gameplay actors stay untouched
#   confirm     Enter confirms -> CharacterSelect with the world summary and
#               the remembered character focused; Back -> MapSelection on the
#               confirmed world; a mouse click on Confirm; pad Start plays a
#               real Desert Dunes run; Title focus and mode restored after
#   necropolis  locked AND earned-but-unready world (an UNREADY fixture copy
#               of the Necropolis, tests/support/unready_world_fixture.gd,
#               also used by browse, forged, arena and live): shown with its
#               explanation, Confirm disabled, every confirm path refused with
#               world_in_development; earning it while the screen is open
#               re-renders it live. The shipped, playable Necropolis is
#               covered by tests/regression/necropolis_menu.gd
#   forged      remembered Cistern / unknown / empty / Necropolis ids: a
#               non-committed fallback highlight with a notice, the forged id
#               refused with the policy reason, an explicit Confirm commits;
#               CharacterSelect never substitutes a forged world
#   repeat      repeated confirmation -> one transition; a failed scene change
#               restores the previous world, the controls and the focus; a
#               failed Back stays usable; a confirmed world the arena does not
#               serve is refused at real Arena entry (world_not_served)
#   arena       the Arena entry gate directly: another served world and an
#               earned-but-unready selection are refused, no run is created
#   empty       a catalog without starting worlds: explanation, no card, Back
#               focused and working, Confirm refused (unknown_world)
#   live        catalog swap while open (cards removed / rebuilt, highlight
#               and focus kept), EN / DE / PL / pseudo live texts
#   devices     Xbox / PlayStation / Nintendo / Steam / generic and keyboard
#               prompts, 640x480 one-column navigation inside the view, a held
#               Confirm (key repeat) never confirms by itself
#   teardown    no connection of a freed MapSelection survives on GameLocale,
#               GameProgress, the root viewport or the SceneTree
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/map_selection_menu.gd
# Prints "SECTION <name> checks=N" and "MAP SELECTION MENU checks=N
# failures=M sections=K/K"; exits 1 on any failure or incomplete section.
# All four persistence leases come first; every GameProgress lease uses a
# MemoryProfileStore; the real persisted files are compared by SHA-256.
# ---------------------------------------------------------------------------

const RunEntryPolicy := preload("res://scripts/progression/unlocks/run_entry_policy.gd")
const UnreadyWorld := preload("res://tests/support/unready_world_fixture.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const MAP_SCENE := "res://scenes/ui/menus/map_selection.tscn"
const SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const MISSING_SCENE := "res://scenes/ui/menus/map_selection_missing_target.tscn"
const CATALOG_PATH := "res://data/progression/progression_catalog.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const PAD := 7
const HINT := "Defeat the Gravebound Pursuer on the Desert Dunes in Endless or Survive 15 Min."
const IN_DEVELOPMENT := "This world is still in development and cannot be started yet."
const CANNOT_START := "This world cannot be started."
# Each minimum is the section's full unconditional count.
const SECTION_MINIMUMS := {
	"title": 12, "browse": 18, "confirm": 18, "necropolis": 14, "forged": 41, "repeat": 19, "arena": 6,
	"empty": 9, "live": 17, "devices": 17, "teardown": 6,
}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var shipped: ProgressionCatalog
var store: MemoryProfileStore
var leased := false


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
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	shipped = load(CATALOG_PATH) as ProgressionCatalog
	var stamps := _file_stamps()
	var saved := {"mode": int(session.selected_mode), "character": int(session.selected_character),
		"map": session.selected_map_id, "ultimates": (session.selected_ultimates as Dictionary).duplicate()}
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gi.reset_settings()
	gl.set_locale_now("en")
	set_view(Vector2i(1280, 720))
	await _test_title()
	await _test_browse()
	await _test_confirm()
	await _test_necropolis()
	await _test_forged()
	await _test_repeat()
	await _test_arena()
	await _test_empty()
	await _test_live()
	await _test_devices()
	await _test_teardown()
	paused = false
	session.selected_map_id = &"desert_dunes"
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_mode = int(saved.mode)
	session.selected_character = int(saved.character)
	session.selected_map_id = saved.map
	session.selected_ultimates = saved.ultimates
	gl.set_locale_now("en")
	if leased:
		gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	section = "final"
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
	print("MAP SELECTION MENU checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func set_view(size_value: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(size_value)
	root.size = size_value


func lease(options: Dictionary = {}) -> void:
	if leased:
		gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	var merged := options.duplicate()
	merged["store"] = store
	gp.begin_debug_lease(merged)
	leased = true


func key_event(code: Key, down: bool, echo: bool = false) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = down
	event.echo = echo
	Input.parse_input_event(event)


func tap_key(code: Key) -> void:
	key_event(code, true)
	await frames(2)
	key_event(code, false)
	await frames(3)


func pad(button_index: JoyButton, down: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.device = PAD
	event.button_index = button_index
	event.pressed = down
	Input.parse_input_event(event)


func tap_pad(button_index: JoyButton) -> void:
	pad(button_index, true)
	await frames(2)
	pad(button_index, false)
	await frames(3)


func pointer(point: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = point
	event.global_position = point
	event.relative = Vector2(1.0, 0.0)
	root.push_input(event, true)
	await frames(2)


func click(control: Control) -> void:
	var point := control.get_global_rect().get_center()
	await pointer(point)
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
	await frames(2)


func on(path: String) -> bool:
	return current_scene != null and current_scene.scene_file_path == path


func focus() -> Control:
	return root.gui_get_focus_owner()


func focus_diag(where: String, expected: Control) -> void:
	# Diagnostic only (no check): names the focus owner when it is not the
	# expected control, so a focus failure shows who took the focus.
	var owner_now := focus()
	if owner_now != expected:
		var expected_name := String(expected.name) if expected != null else "<none>"
		var owner_path := String(owner_now.get_path()) if owner_now != null else "<none>"
		print("DIAG focus %s: expected %s, focus on %s" % [where, expected_name, owner_path])


func inside(control: Control) -> bool:
	return control != null and control.is_visible_in_tree() and root.get_visible_rect().grow(1.0).encloses(control.get_global_rect())


func open(path: String) -> Node:
	paused = false
	change_scene_to_file(path)
	await frames(6)
	return current_scene


func world_card(screen: Node, map_id: StringName) -> Button:
	return screen.call("card_for", map_id) as Button


func card_status(screen: Node, map_id: StringName) -> String:
	var card := world_card(screen, map_id)
	if card == null:
		return ""
	return (card.get_node("MarginContainer/VBoxContainer/StatusLabel") as Label).text


func card_name(screen: Node, map_id: StringName) -> String:
	var card := world_card(screen, map_id)
	if card == null:
		return ""
	return (card.get_node("MarginContainer/VBoxContainer/NameLabel") as Label).text


func snapshot() -> Dictionary:
	var wallet: Dictionary = gp.get_wallet_view(&"gunslinger")
	return {"map": session.selected_map_id, "mode": int(session.selected_mode), "character": int(session.selected_character),
		"ultimates": (session.selected_ultimates as Dictionary).duplicate(), "runs": int(gp.runs_started),
		"saves": int(gp.save_requests), "writes": store.writes, "coins": int(wallet.get("coins", 0)),
		"points": int(wallet.get("points", 0)), "profile": ProfileCodec.encode(gp.get_profile()),
		"actors": root.find_children("*", "CharacterBody3D", true, false).size(), "active_run": gp.get_active_run() != null}


func grant_necropolis() -> void:
	# The verified service path (as the Gravebound Pursuer suites do).
	var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"})
	run.record_kill(&"gravebound_pursuer", 41)
	run.record_scheduled_boss(41)
	run.record_hunter_victory(41, &"gravebound_pursuer")
	run.abandon()


func unready_catalog() -> ProgressionCatalog:
	# The shipped catalog whose Necropolis is a genuinely UNREADY copy (same id,
	# name, hint and unlock rule): guards every in-development path below. The
	# shipped, playable Necropolis is covered by tests/regression/necropolis_menu.gd.
	return UnreadyWorld.catalog_with_unready(shipped)


func badlands_catalog(default_available: bool) -> ProgressionCatalog:
	# Test-only second READY world (the shipped arena does not serve it).
	var catalog := ProgressionCatalog.new()
	catalog.achievements = shipped.achievements.duplicate()
	var rules: Array[UnlockDefinition] = []
	rules.append_array(shipped.unlocks)
	var rule := UnlockDefinition.new()
	rule.id = &"starting_map.test_badlands"
	rule.target_kind = UnlockDefinition.TargetKind.STARTING_MAP
	rule.target_id = &"test_badlands"
	rule.default_available = default_available
	if not default_available:
		rule.required_achievements.append(&"cistern_trial_cleared")
	rules.append(rule)
	catalog.unlocks = rules
	var maps: Array[MapDefinition] = []
	maps.append_array(shipped.starting_maps)
	maps.append(badlands_map())
	catalog.starting_maps = maps
	return catalog


func badlands_map() -> MapDefinition:
	var map := (load("res://data/maps/desert_dunes.tres") as MapDefinition).duplicate() as MapDefinition
	map.id = &"test_badlands"
	map.display_name = "Test Badlands"
	return map


func empty_catalog() -> ProgressionCatalog:
	var catalog := ProgressionCatalog.new()
	catalog.achievements = shipped.achievements.duplicate()
	var rules: Array[UnlockDefinition] = []
	for rule in shipped.unlocks:
		if rule.target_kind == UnlockDefinition.TargetKind.CHARACTER:
			rules.append(rule)
	catalog.unlocks = rules
	return catalog


func leave_arena(arena: Node) -> void:
	if arena == null or not is_instance_valid(arena):
		return
	arena.call("toggle_pause")
	arena.call("leave_paused_run", false)
	await frames(8)


# ------------------------------------------------------------------ title --

func _test_title() -> void:
	begin("title")
	lease()
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	var title: Node = await open(TITLE_SCENE)
	var selector: OptionButton = title.get("mode_selector")
	selector.grab_focus()
	await frames(2)
	await tap_key(KEY_RIGHT)
	check(selector.get_selected_id() == 1, "keyboard Right picks Survive 5 Min on the Title")
	(title.get("start_button") as Button).grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await frames(4)
	var worlds: Node = current_scene
	check(on(MAP_SCENE), "Title Play (Enter) opens the world selection")
	check(int(session.selected_mode) == 1, "the Title applied the chosen mode")
	check(String((worlds.get("mode_label") as Label).text) == "Mode: Survive 5 Min", "the world screen shows the run mode")
	check(worlds.call("entry_ids") == [&"desert_dunes", &"necropolis"], "the registered starting worlds, no Cistern card")
	check(worlds.call("card_for", &"sunken_cistern") == null, "the Sunken Cistern is never offered")
	check(StringName(worlds.get("highlighted_id")) == &"desert_dunes" and focus() == world_card(worlds, &"desert_dunes"),
		"the ready Desert Dunes are highlighted and focused")
	check(bool(worlds.call("is_confirm_enabled")) and card_status(worlds, &"desert_dunes") == "Ready to play",
		"Confirm is available for the ready world")
	var bar: PromptBar = worlds.get("prompt_bar")
	check(bar != null and bar.get_verb_labels() == PackedStringArray(["Choose", "Select", "Back"]), "the prompt bar names its actions")
	check(session.selected_map_id == &"desert_dunes", "opening the screen committed nothing new")
	await tap_key(KEY_ESCAPE)
	await frames(3)
	check(on(TITLE_SCENE), "Escape returns to the Title")
	var back_title: Node = current_scene
	focus_diag("title after Back", back_title.get("start_button") as Button)
	check((back_title.get("start_button") as Button).has_focus() and (back_title.get("mode_selector") as OptionButton).get_selected_id() == 1,
		"Start is focused again and the chosen mode is kept")


# ----------------------------------------------------------------- browse --

func _test_browse() -> void:
	begin("browse")
	lease({"catalog": unready_catalog()})
	session.selected_mode = 0
	session.selected_character = 2
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(2, &"")
	var before := snapshot()
	var worlds: Node = await open(MAP_SCENE)
	var dunes := world_card(worlds, &"desert_dunes")
	var necropolis := world_card(worlds, &"necropolis")
	var grid: GridContainer = worlds.get("cards_grid")
	var next_key: Key = KEY_RIGHT if grid.columns > 1 else KEY_DOWN
	var back_key: Key = KEY_LEFT if grid.columns > 1 else KEY_UP
	await tap_key(next_key)
	check(focus() == necropolis and StringName(worlds.get("highlighted_id")) == &"necropolis", "keyboard moves the highlight to the Necropolis")
	var lines: PackedStringArray = worlds.call("detail_lines")
	check(lines.size() == 2 and lines[0] == "Locked. " + HINT and lines[1] == IN_DEVELOPMENT,
		"details: the existing unlock hint, then the in-development reason")
	check(card_status(worlds, &"necropolis") == "Locked - In development", "the card says locked and in development")
	check(not bool(worlds.call("is_confirm_enabled")), "Confirm is disabled for the Necropolis")
	check(necropolis.get_node(necropolis.focus_neighbor_bottom) == worlds.get("back_button"), "Down leads to Back while Confirm is disabled")
	check(session.selected_map_id == &"desert_dunes", "highlighting never writes RunSession")
	await tap_pad(JOY_BUTTON_DPAD_LEFT if grid.columns > 1 else JOY_BUTTON_DPAD_UP)
	check(focus() == dunes and StringName(worlds.get("highlighted_id")) == &"desert_dunes", "the D-pad moves the highlight back")
	check(bool(worlds.call("is_confirm_enabled")), "Confirm is available again")
	await tap_key(KEY_TAB)
	check(focus() == necropolis, "Tab follows the card order")
	await tap_key(back_key)
	check(focus() == dunes, "and the arrow keys lead back")
	await pointer(necropolis.get_global_rect().get_center())
	check(StringName(worlds.get("highlighted_id")) == &"desert_dunes", "a mouse hover alone does not move the highlight")
	var refused_before := int(worlds.get("refused_confirms"))
	await click(necropolis)
	check(on(MAP_SCENE) and StringName(worlds.get("highlighted_id")) == &"necropolis"
		and int(worlds.get("refused_confirms")) == refused_before + 1 and StringName(worlds.get("last_refusal")) == RunEntryPolicy.UNREADY,
		"a click on the Necropolis is refused as in development")
	var notice: Label = worlds.get("notice_label")
	check(notice.visible and notice.text == IN_DEVELOPMENT and inside(notice), "the refusal is explained visibly")
	check(int(worlds.get("scene_requests")) == 0, "no scene change was requested")
	await pointer(Vector2(4.0, 4.0))
	check(snapshot() == before, "browsing changed no session world, coins, profile, save, run or actor")
	check(root.find_children("*", "CharacterBody3D", true, false).is_empty() and gp.get_active_run() == null,
		"no gameplay actor and no progress run exist")
	await tap_key(KEY_ESCAPE)
	check(on(TITLE_SCENE), "Back after browsing returns to the Title")
	check(snapshot() == before, "leaving changed nothing either")


# ---------------------------------------------------------------- confirm --

func _test_confirm() -> void:
	begin("confirm")
	lease()
	session.selected_mode = 2
	session.selected_character = 2
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(2, &"")
	var ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	var title: Node = await open(TITLE_SCENE)
	check((title.get("mode_selector") as OptionButton).get_selected_id() == 2, "the Title shows Survive 15 Min")
	(title.get("start_button") as Button).grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await frames(3)
	check(on(MAP_SCENE), "Title Play opens the world selection")
	await tap_key(KEY_ENTER)
	await frames(4)
	var select: Node = current_scene
	check(on(SELECT_SCENE) and session.selected_map_id == &"desert_dunes", "Enter on the ready world confirms it -> CharacterSelect")
	var summary: Label = select.get("world_summary")
	check(summary != null and summary.text == "World: Desert Dunes" and inside(summary) and summary.focus_mode == Control.FOCUS_NONE,
		"CharacterSelect summarises the confirmed world (read-only)")
	check(not (select.get("world_label") as Label).visible, "no refusal for a startable world")
	check(int(select.get("selected_id")) == 2 and focus() == select.call("_card_for_id", 2), "the remembered character is selected and focused")
	check(int(session.selected_mode) == 2 and (session.selected_ultimates as Dictionary) == ultimates, "mode and loadout requests are kept")
	await tap_key(KEY_ESCAPE)
	await frames(3)
	var worlds: Node = current_scene
	check(on(MAP_SCENE) and StringName(worlds.get("highlighted_id")) == &"desert_dunes"
		and focus() == world_card(worlds, &"desert_dunes"), "CharacterSelect Back -> the world screen, focus on the confirmed world")
	check(int(session.selected_character) == 2 and int(session.selected_mode) == 2 and session.selected_map_id == &"desert_dunes"
		and (session.selected_ultimates as Dictionary) == ultimates, "Back lost no character, mode, world or loadout state")
	check(notice_hidden(worlds), "no notice for a valid remembered world")
	await click(worlds.get("confirm_button") as Button)
	await frames(3)
	select = current_scene
	check(on(SELECT_SCENE), "a mouse click on Confirm opens CharacterSelect")
	check(int(select.get("selected_id")) == 2, "the character choice survives the round trip")
	session.selected_character = 0
	select.call("_select_character", 0)
	gi.call("_on_pad_activity", PAD)
	await tap_pad(JOY_BUTTON_START)
	await frames(12)
	var arena: Node = current_scene
	check(on(ARENA_SCENE) and not bool(arena.get("entry_refused")), "pad Start plays: the Arena accepts the confirmed world")
	var record: ProgressRun = arena.get("progress_run")
	check(record != null and record.starting_map_id == &"desert_dunes" and (arena.get("map") as MapDefinition).id == &"desert_dunes",
		"the run starts in the Desert Dunes with its own starting map fact")
	check(int(session.selected_mode) == 2, "the run uses the mode chosen on the Title")
	await leave_arena(arena)
	check(on(TITLE_SCENE), "Title after the run")
	var after: Node = current_scene
	focus_diag("title after the run", after.get("start_button") as Button)
	check((after.get("start_button") as Button).has_focus(), "Start is focused on return")
	check((after.get("mode_selector") as OptionButton).get_selected_id() == 2, "the mode is preselected on return")


func notice_hidden(worlds: Node) -> bool:
	var notice: Label = worlds.get("notice_label")
	return notice != null and not notice.visible and String(worlds.call("notice_text")).is_empty()


# ------------------------------------------------------------- necropolis --

func _test_necropolis() -> void:
	begin("necropolis")
	lease({"catalog": unready_catalog()})
	session.selected_map_id = &"desert_dunes"
	var worlds: Node = await open(MAP_SCENE)
	var card := world_card(worlds, &"necropolis")
	card.grab_focus()
	await frames(2)
	check(StringName(worlds.get("highlighted_id")) == &"necropolis" and card_status(worlds, &"necropolis") == "Locked - In development",
		"locked Necropolis: highlighted with its status")
	check(not bool(worlds.call("is_confirm_enabled")), "locked: Confirm disabled")
	check(not bool(worlds.call("confirm_selection", &"necropolis")) and StringName(worlds.get("last_refusal")) == RunEntryPolicy.UNREADY,
		"locked: confirming it is refused as in development (readiness before lock)")
	check(on(MAP_SCENE) and session.selected_map_id == &"desert_dunes" and int(worlds.get("scene_requests")) == 0,
		"locked: nothing committed, no transition")
	var refreshes := int(worlds.get("refreshes"))
	grant_necropolis()
	await frames(3)
	check(gp.is_starting_map_available(&"necropolis"), "fixture: the Necropolis is earned while the screen is open")
	check(int(worlds.get("refreshes")) > refreshes and card_status(worlds, &"necropolis") == "Unlocked - In development",
		"the open screen re-renders the earned world live")
	var lines: PackedStringArray = worlds.call("detail_lines")
	check(lines == PackedStringArray([IN_DEVELOPMENT]), "earned: only the in-development reason remains")
	check(focus() == world_card(worlds, &"necropolis") and StringName(worlds.get("highlighted_id")) == &"necropolis",
		"the highlight and focus survive the live update")
	check(not bool(worlds.call("is_confirm_enabled")), "earned: Confirm still disabled")
	check(not bool(worlds.call("confirm_highlighted")) and StringName(worlds.get("last_refusal")) == RunEntryPolicy.UNREADY,
		"earned: the Confirm path is refused")
	await tap_key(KEY_ENTER)
	check(on(MAP_SCENE) and StringName(worlds.get("last_refusal")) == RunEntryPolicy.UNREADY, "earned: Enter on the card is refused")
	(world_card(worlds, &"necropolis")).pressed.emit()
	await frames(2)
	check(on(MAP_SCENE) and session.selected_map_id == &"desert_dunes", "earned: a card press is refused; the session world is unchanged")
	check(int(worlds.get("scene_requests")) == 0 and int(worlds.get("confirms_accepted")) == 0, "no transition, no accepted confirm")
	check((worlds.get("notice_label") as Label).text == IN_DEVELOPMENT, "the refusal says why")


# ----------------------------------------------------------------- forged --

func _test_forged() -> void:
	begin("forged")
	lease({"catalog": unready_catalog()})
	var expected := {&"sunken_cistern": RunEntryPolicy.UNKNOWN, &"not_a_world": RunEntryPolicy.UNKNOWN,
		&"": RunEntryPolicy.NO_SELECTION, &"necropolis": RunEntryPolicy.UNREADY}
	for forged: StringName in [&"sunken_cistern", &"not_a_world", &"", &"necropolis"]:
		session.selected_map_id = forged
		var worlds: Node = await open(MAP_SCENE)
		var tag := "'%s'" % forged
		check(worlds.call("entry_ids") == [&"desert_dunes", &"necropolis"], "%s: the offered worlds are unchanged" % tag)
		check(StringName(worlds.get("highlighted_id")) == &"desert_dunes" and focus() == world_card(worlds, &"desert_dunes"),
			"%s: a non-committed fallback highlight on the ready world" % tag)
		check(String(worlds.call("notice_text")) == "Your previous world cannot be started now. Choose a world."
			and (worlds.get("notice_label") as Label).visible, "%s: the invalid remembered world is explained" % tag)
		check(session.selected_map_id == forged, "%s: nothing was substituted in RunSession" % tag)
		check(not bool(worlds.call("confirm_selection", forged))
			and StringName(worlds.get("last_refusal")) == StringName(expected[forged]) and session.selected_map_id == forged,
			"%s: confirming it is refused with %s" % [tag, expected[forged]])
		check(bool(worlds.call("confirm_highlighted")), "%s: an explicit Confirm of the highlighted world is accepted" % tag)
		await frames(4)
		check(on(SELECT_SCENE) and session.selected_map_id == &"desert_dunes", "%s: only that Confirm committed the Desert Dunes" % tag)
		var summary: Label = current_scene.get("world_summary")
		check(summary.text == "World: Desert Dunes", "%s: CharacterSelect summarises the confirmed world" % tag)
	# CharacterSelect reached with a forged world never substitutes it.
	for forged: StringName in [&"sunken_cistern", &"necropolis"]:
		session.selected_map_id = forged
		var select: Node = await open(SELECT_SCENE)
		var tag := "CharacterSelect '%s'" % forged
		check(session.selected_map_id == forged, "%s: the session world is not replaced" % tag)
		var summary: Label = select.get("world_summary")
		var expected_summary := "No valid world is selected. Go back to choose one." if forged == &"sunken_cistern" else "World: Necropolis"
		check(summary.text == expected_summary, "%s: the summary reads '%s'" % [tag, summary.text])
		var refusal: Label = select.get("world_label")
		# The policy returns a stable key; the status Label (translation
		# disabled) shows the rendered English sentence.
		var reason_key := RunEntryPolicy.message_for(StringName(expected[forged]))
		var reason_text := IN_DEVELOPMENT if forged == &"necropolis" else CANNOT_START
		check(refusal.visible and LocText.is_key(reason_key) and LocText.source(reason_key) == reason_text
			and refusal.text == reason_text and inside(refusal), "%s: the reason is shown at once" % tag)
		var refused := int(select.get("refused_plays"))
		select.call("_play")
		await frames(3)
		check(current_scene == select and int(select.get("refused_plays")) == refused + 1 and session.selected_map_id == forged,
			"%s: Play is refused, nothing substituted" % tag)
	await tap_key(KEY_ESCAPE)
	await frames(3)
	var back: Node = current_scene
	check(on(MAP_SCENE) and StringName(back.get("highlighted_id")) == &"desert_dunes" and session.selected_map_id == &"necropolis"
		and String(back.call("notice_text")).begins_with("Your previous world"), "Back from a refused world: fallback highlight with a notice")
	session.selected_map_id = &"desert_dunes"


# ----------------------------------------------------------------- repeat --

func _test_repeat() -> void:
	begin("repeat")
	lease()
	session.selected_map_id = &"desert_dunes"
	var worlds: Node = await open(MAP_SCENE)
	var first := bool(worlds.call("confirm_highlighted"))
	var second := bool(worlds.call("confirm_highlighted"))
	world_card(worlds, &"desert_dunes").pressed.emit()
	var go_back := bool(worlds.call("go_back"))
	check(first and not second and not go_back, "only the first activation is accepted")
	check(int(worlds.get("scene_requests")) == 1 and int(worlds.get("confirms_accepted")) == 1 and bool(worlds.get("leaving")),
		"exactly one scene change was requested")
	check((worlds.get("confirm_button") as Button).disabled and (worlds.get("back_button") as Button).disabled
		and world_card(worlds, &"desert_dunes").disabled, "every action is disabled during the transition")
	await frames(4)
	var selects := 0
	for child in root.get_children():
		if child.scene_file_path == SELECT_SCENE:
			selects += 1
	check(on(SELECT_SCENE) and selects == 1, "one CharacterSelect, no duplicate transition")
	# A failed scene change restores the previous world, controls and focus.
	lease({"catalog": badlands_catalog(true)})
	session.selected_map_id = &"desert_dunes"
	worlds = await open(MAP_SCENE)
	check(worlds.call("entry_ids") == [&"desert_dunes", &"necropolis", &"test_badlands"], "fixture: a second ready world")
	var badlands := world_card(worlds, &"test_badlands")
	badlands.grab_focus()
	await frames(2)
	worlds.set("character_select_path", MISSING_SCENE)
	check(not bool(worlds.call("confirm_highlighted")), "a failed scene change reports failure")
	check(session.selected_map_id == &"desert_dunes", "the previous valid world is restored in RunSession")
	check(not bool(worlds.get("leaving")) and int(worlds.get("failed_scene_changes")) == 1, "the screen is usable again")
	check(not (worlds.get("back_button") as Button).disabled and not badlands.disabled and bool(worlds.call("is_confirm_enabled")),
		"buttons and cards are enabled again")
	check(focus() == badlands and StringName(worlds.get("highlighted_id")) == &"test_badlands", "focus and highlight are restored")
	check(String(worlds.call("notice_text")) == "The world selection could not continue. Please try again.", "the failure is explained")
	await frames(2)
	check(on(MAP_SCENE), "the screen stays")
	worlds.set("title_path", MISSING_SCENE)
	check(not bool(worlds.call("go_back")) and not bool(worlds.get("leaving")) and not (worlds.get("back_button") as Button).disabled,
		"a failed Back stays usable")
	worlds.set("title_path", TITLE_SCENE)
	worlds.set("character_select_path", SELECT_SCENE)
	check(bool(worlds.call("confirm_highlighted")), "a retry succeeds")
	await frames(4)
	var select: Node = current_scene
	check(on(SELECT_SCENE) and session.selected_map_id == &"test_badlands"
		and (select.get("world_summary") as Label).text == "World: Test Badlands", "the confirmed test world is summarised")
	# The arena does not serve this world: real Arena entry refuses it.
	var runs := int(gp.runs_started)
	select.call("_play")
	await frames(14)
	check(on(TITLE_SCENE) and int(gp.runs_started) == runs, "Play passes the selection boundary, but the Arena refuses to compose the run")
	var notice: Label = current_scene.get("entry_notice")
	check(notice != null and notice.text == RunEntryPolicy.message_for(RunEntryPolicy.MISMATCH), "the Title explains the refusal")
	check(session.selected_map_id == &"test_badlands" and String(session.last_entry_refusal).is_empty(),
		"no other world was substituted; the notice was consumed")
	check(root.find_children("*", "CharacterBody3D", true, false).is_empty(), "no gameplay actor survived the refusal")
	session.selected_map_id = &"desert_dunes"


# ------------------------------------------------------------------ arena --

func _test_arena() -> void:
	begin("arena")
	lease({"catalog": unready_catalog()})
	grant_necropolis()
	var runs := int(gp.runs_started)
	await open(TITLE_SCENE)
	# A served world that differs from the confirmed one.
	session.selected_map_id = &"desert_dunes"
	var other: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	other.set("map", load("res://data/maps/necropolis.tres"))
	root.add_child(other)
	check(bool(other.get("entry_refused")) and StringName(other.get("entry_refusal")) == RunEntryPolicy.MISMATCH
		and other.get("progress_run") == null and other.get("flow") == null, "another served world: world_not_served, nothing composed")
	await frames(4)
	check(on(TITLE_SCENE) and current_scene.get("entry_notice") != null, "the Title explains it")
	if is_instance_valid(other):
		other.queue_free()
	await frames(2)
	# An earned but unready selection.
	session.selected_map_id = &"necropolis"
	var unready: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	root.add_child(unready)
	check(bool(unready.get("entry_refused")) and StringName(unready.get("entry_refusal")) == RunEntryPolicy.UNREADY,
		"an earned Necropolis selection: world_in_development")
	await frames(4)
	var notice: Label = current_scene.get("entry_notice")
	# The Title notice stores the policy key and auto-translates it.
	check(on(TITLE_SCENE) and notice != null and notice.text == "pursuer.this_world_is_still_in"
		and LocText.source(notice.text) == IN_DEVELOPMENT and notice.can_auto_translate() and notice.tr(notice.text) == IN_DEVELOPMENT,
		"the Title says it is in development")
	if is_instance_valid(unready):
		unready.queue_free()
	await frames(2)
	check(int(gp.runs_started) == runs, "no run was started by either refusal")
	check(root.find_children("*", "CharacterBody3D", true, false).is_empty(), "no gameplay actor exists")
	session.selected_map_id = &"desert_dunes"


# ------------------------------------------------------------------ empty --

func _test_empty() -> void:
	begin("empty")
	lease({"catalog": empty_catalog()})
	session.selected_map_id = &"desert_dunes"
	var worlds: Node = await open(MAP_SCENE)
	check((worlds.call("entry_ids") as Array).is_empty() and (worlds.get("cards") as Array).is_empty(), "no starting world, no card")
	check(String(worlds.call("notice_text")) == "No starting world is available. Go back to the title." and inside(worlds.get("notice_label")),
		"the empty catalog is explained")
	check(not (worlds.get("detail_panel") as Control).visible, "no detail panel without a world")
	check(not bool(worlds.call("is_confirm_enabled")), "Confirm is disabled")
	check(focus() == worlds.get("back_button"), "Back holds the focus")
	check(not bool(worlds.call("confirm_selection", &"desert_dunes")) and StringName(worlds.get("last_refusal")) == RunEntryPolicy.UNKNOWN,
		"a world the screen does not offer is refused (unknown_world) although the policy has no catalog to check")
	check(session.selected_map_id == &"desert_dunes" and on(MAP_SCENE), "nothing committed")
	await tap_key(KEY_ENTER)
	check(on(TITLE_SCENE), "Enter on the focused Back works")
	check(String(session.last_entry_refusal).is_empty(), "no run entry was attempted")


# ------------------------------------------------------------------- live --

func _test_live() -> void:
	begin("live")
	lease({"catalog": unready_catalog()})
	session.selected_map_id = &"desert_dunes"
	session.selected_mode = 0
	var worlds: Node = await open(MAP_SCENE)
	# Catalog swap while open: cards disappear, then come back.
	lease({"catalog": empty_catalog()})
	await frames(3)
	check((worlds.get("cards") as Array).is_empty() and String(worlds.call("notice_text")).begins_with("No starting world"),
		"a catalog swap to no starting world removes the cards live")
	check(focus() == worlds.get("back_button"), "focus moves to Back")
	lease({"catalog": unready_catalog()})
	await frames(4)
	check(worlds.call("entry_ids") == [&"desert_dunes", &"necropolis"] and StringName(worlds.get("highlighted_id")) == &"desert_dunes",
		"swapping back rebuilds the cards with the remembered highlight")
	check(focus() == world_card(worlds, &"desert_dunes") and notice_hidden(worlds), "focus returns to the world, no stale notice")
	world_card(worlds, &"necropolis").grab_focus()
	await frames(2)
	# Languages.
	var heading: Label = worlds.get_node("MarginContainer/VBoxContainer/Heading")
	gl.set_locale_now("de")
	await frames(3)
	check(card_name(worlds, &"desert_dunes") == "Wüstendünen" and card_status(worlds, &"desert_dunes") == "Spielbereit",
		"DE: card texts")
	check(card_status(worlds, &"necropolis") == "Gesperrt – in Entwicklung"
		and (worlds.get("mode_label") as Label).text == "Modus: Endlos", "DE: status and mode")
	check(LocText.translate(heading.text) == "WÄHLE DEINE WELT" and (worlds.get("prompt_bar") as PromptBar).get_verb_labels().has("Zurück"),
		"DE: heading and prompt verbs")
	check(focus() == world_card(worlds, &"necropolis") and StringName(worlds.get("highlighted_id")) == &"necropolis"
		and not bool(worlds.call("is_confirm_enabled")), "DE: focus, highlight and readiness unchanged")
	var de_lines: PackedStringArray = worlds.call("detail_lines")
	check(de_lines.size() == 2 and de_lines[1] == "Diese Welt ist noch in Entwicklung und kann noch nicht gestartet werden.",
		"DE: the detail lines follow the language")
	gl.set_locale_now("pl")
	await frames(3)
	check(card_name(worlds, &"desert_dunes") == "Pustynne wydmy" and card_status(worlds, &"desert_dunes") == "Gotowe do gry"
		and (worlds.get("mode_label") as Label).text == "Tryb: Bez końca", "PL: card texts and mode")
	check(card_status(worlds, &"necropolis") == "Zablokowane — w przygotowaniu" and focus() == world_card(worlds, &"necropolis"),
		"PL: status, focus kept")
	gl.enable_pseudo_locale()
	gl.set_locale_now("en_XA")
	await frames(3)
	var pseudo_name := card_name(worlds, &"desert_dunes")
	check(pseudo_name != "Desert Dunes" and not pseudo_name.contains("{")
		and not String((worlds.get("mode_label") as Label).text).contains("{"), "pseudo: expanded, resolved texts")
	var unclipped := true
	for card: Button in worlds.get("cards"):
		for label: Label in card.find_children("*", "Label", true, false):
			if label.is_visible_in_tree() and label.size.y + 1.0 < label.get_minimum_size().y:
				unclipped = false
	check(unclipped, "pseudo: no card label is clipped")
	check(inside(worlds.get("confirm_button")) and inside(worlds.get("back_button")), "pseudo: Back and Confirm inside the view")
	gl.set_locale_now("en")
	gl.disable_pseudo_locale()
	await frames(3)
	check(card_name(worlds, &"desert_dunes") == "Desert Dunes" and card_status(worlds, &"necropolis") == "Locked - In development",
		"EN again")
	check(session.selected_map_id == &"desert_dunes", "language changes commit nothing")
	await tap_key(KEY_ESCAPE)
	check(on(TITLE_SCENE), "Back after the live changes")


# ---------------------------------------------------------------- devices --

func _test_devices() -> void:
	begin("devices")
	lease()
	session.selected_map_id = &"desert_dunes"
	var worlds: Node = await open(MAP_SCENE)
	var bar: PromptBar = worlds.get("prompt_bar")
	for family: StringName in [&"xbox", &"playstation", &"nintendo", &"steam", &"generic"]:
		gi.call("_on_pad_activity", PAD)
		gi.call("set_prompt_family", family)
		await frames(3)
		check(bar.get_glyphs().size() == 3 and bar.is_visible_in_tree() and bool(gi.call("is_controller_mode")),
			"%s: three controller prompts" % family)
	gi.call("_on_keyboard_mouse_activity")
	gi.call("set_prompt_family", &"auto")
	await frames(3)
	check(bar.get_glyphs().size() == 3 and not bool(gi.call("is_controller_mode")), "keyboard prompts")
	# A held Confirm (key repeat) never confirms a world by itself.
	var requests := int(worlds.get("confirm_requests"))
	for index in range(3):
		key_event(KEY_ENTER, true, true)
		await frames(2)
	key_event(KEY_ENTER, false)
	await frames(3)
	check(on(MAP_SCENE) and int(worlds.get("confirm_requests")) == requests, "Enter repeats are swallowed")
	# Narrow window: one column, vertical navigation, everything reachable.
	set_view(Vector2i(640, 480))
	await frames(4)
	var grid: GridContainer = worlds.get("cards_grid")
	check(grid.columns == 1, "640x480: one card column")
	var dunes := world_card(worlds, &"desert_dunes")
	var necropolis := world_card(worlds, &"necropolis")
	check(dunes.get_node(dunes.focus_neighbor_bottom) == necropolis and necropolis.get_node(necropolis.focus_neighbor_top) == dunes,
		"640x480: Up / Down between the cards")
	dunes.grab_focus()
	await frames(2)
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	await frames(3)
	check(focus() == necropolis and StringName(worlds.get("highlighted_id")) == &"necropolis", "640x480: D-pad Down highlights the next card")
	var scroll: ScrollContainer = worlds.get("scroll")
	check(scroll.get_global_rect().grow(1.0).encloses(necropolis.get_global_rect()), "640x480: the focused card is scrolled into view")
	check(inside(worlds.get("confirm_button")) and inside(worlds.get("back_button")) and inside(worlds.get("detail_panel")),
		"640x480: details, Back and Confirm inside the view")
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	check(focus() == worlds.get("back_button"), "640x480: Down from the locked last card reaches Back")
	await tap_pad(JOY_BUTTON_DPAD_UP)
	check(focus() == necropolis, "640x480: Up returns to the highlighted card")
	set_view(Vector2i(1280, 720))
	await frames(4)
	check(grid.columns == 2, "1280x720: both cards side by side")
	check(focus() == necropolis, "a resize keeps the focus")
	gi.call("_on_pad_activity", PAD)
	await tap_pad(JOY_BUTTON_B)
	check(on(TITLE_SCENE), "controller Back returns to the Title")
	gi.call("_on_keyboard_mouse_activity")


# --------------------------------------------------------------- teardown --

func _connected_to(target_signal: Signal, object_id: int) -> bool:
	for connection: Dictionary in target_signal.get_connections():
		var callable: Callable = connection.get("callable", Callable())
		if callable.get_object_id() == object_id:
			return true
	return false


func _test_teardown() -> void:
	begin("teardown")
	lease()
	session.selected_map_id = &"desert_dunes"
	await open(TITLE_SCENE)
	var locale_signal: Signal = gl.locale_changed
	var profile_signal: Signal = gp.profile_changed
	var locale_before := locale_signal.get_connections().size()
	var profile_before := profile_signal.get_connections().size()
	var worlds: Node = await open(MAP_SCENE)
	var id := worlds.get_instance_id()
	check(_connected_to(locale_signal, id) and _connected_to(profile_signal, id) and _connected_to(root.size_changed, id),
		"while open: language, progression and resize are followed")
	await tap_key(KEY_ESCAPE)
	await frames(4)
	check(on(TITLE_SCENE) and not is_instance_valid(instance_from_id(id)), "the screen is freed")
	check(not _connected_to(locale_signal, id) and not _connected_to(profile_signal, id),
		"no autoload keeps a callback of the freed screen")
	check(not _connected_to(root.size_changed, id) and not _connected_to(process_frame, id), "no viewport / frame callback survives")
	check(locale_signal.get_connections().size() == locale_before and profile_signal.get_connections().size() == profile_before,
		"connection counts are back to the Title's")
	gl.set_locale_now("de")
	grant_necropolis()
	await frames(3)
	gl.set_locale_now("en")
	check(on(TITLE_SCENE), "later language / progression changes reach no freed screen")
