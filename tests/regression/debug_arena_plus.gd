extends SceneTree

# ---------------------------------------------------------------------------
# DEBUG ARENA PLUS: the developer fixture (scenes/debug/debug_arena.tscn)
# through its real scene, panel controls and commands, under MemoryProfileStore
# leases only. The fixture holds its own clean lease, so the Necropolis is
# LOCKED there and must still start (the Arena's fixture-only bypass).
#
#   guard       a clean profile keeps the locked Necropolis (never the Desert),
#               the run is tainted, the world stays locked in the profile
#   refusals    impossible map/area/mode/level/Ultimate selections change
#               nothing; another world's boss, site or event names the map
#               and mode to choose (the Runner ring outside Desert Endless too)
#   layout      at 1152x648 and 640x480 the Reset fixture / Title / Pause row
#               shows three one-line buttons (>= 65 px wide, 28..56 px tall)
#               inside the panel; column buttons still wrap within the panel
#   heroes     both maps x three modes x three characters x their Ultimates
#               (one combo through the panel's own controls); charge, real
#               activation, busy refusal, reset, not-ready refusal, abilities
#   input       a focused panel list blocks gameplay input; Tools toggles;
#               the Pause menu refuses commands and play resumes afterwards
#   sites       single-site spacing ownership, west/east loop reveals, the
#               horde from a chosen side, controller-owned Necromancer spawns
#   catacombs   reveal, descend, intro by clock, finish the trial, real return
#   king        chosen tomb, open, quick fight, real hit to enrage, real kill
#   bosses      Gravekeeper and its enrage; Desert Pursuer; removal; spawn
#               rate / limit bounds; Desert body-only Necromancer; ring refusal
#   clock       a long jump stops at the boss, Continue finishes it; Death
#               March by clock in Necropolis Survive 5 Min
#   restore     exit restores the session (map, mode, character, Ultimates)
#               and the test's own profile lease
#   production  a normal earned Necropolis / Desert arena: no hooks, every
#               debug entry point refuses, a locked Ultimate request stays NONE
#
# Arena/encounter/controller scripts are never preloaded or typed here (they
# name autoloads); everything is reached through Node/Variant at run time.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/debug_arena_plus.gd
# Prints "SECTION <name> checks=N" and "DEBUG ARENA PLUS checks=N failures=M
# sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const DEBUG_SCENE := "res://scenes/debug/debug_arena.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const OPTIONS := "res://scripts/debug/debug_fixture_options.gd"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const FLOW_PLAYING := 0
const SECTION_MINIMUMS := {
	"guard": 6, "refusals": 11, "layout": 30, "heroes": 48, "input": 6, "sites": 10, "catacombs": 6, "king": 9, "bosses": 12,
	"clock": 6, "restore": 6, "production": 8,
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
var options: Script
var fixture: Node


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
	options = load(OPTIONS)
	var stamps := _file_stamps()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	gl.set_locale_now("en")
	var test_profile: Object = gp.get_profile()
	var saved := {"mode": int(session.selected_mode), "character": int(session.selected_character),
		"map": session.selected_map_id, "ultimates": (session.selected_ultimates as Dictionary).duplicate()}
	session.selected_map_id = &"desert_dunes"
	session.call("set_ultimate", 1, &"crossfire")
	var session_before := {"mode": int(session.selected_mode), "character": int(session.selected_character),
		"map": session.selected_map_id, "ultimates": (session.selected_ultimates as Dictionary).duplicate()}
	change_scene_to_file(DEBUG_SCENE)
	await frames(10)
	fixture = current_scene
	await settle()
	await _test_guard(test_profile)
	await _test_refusals()
	await _test_layout()
	await _test_heroes()
	await _test_input()
	await _test_sites()
	await _test_catacombs()
	await _test_king()
	await _test_bosses()
	await _test_clock()
	await _test_restore(session_before, test_profile)
	await _test_production()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_mode = int(saved.mode)
	session.selected_character = int(saved.character)
	session.selected_map_id = saved.map
	session.selected_ultimates = saved.ultimates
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
	print("DEBUG ARENA PLUS checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func settle(max_frames: int = 900) -> Node:
	# The fixture finished its Reset (start clock and level included); both
	# Godmode switches on so long sections never end the run.
	for index in range(max_frames):
		await process_frame
		if bool(fixture.get("settled")) and not bool(fixture.get("jumping")):
			break
	var arena: Node = fixture.get("arena")
	if is_instance_valid(arena) and int(arena.get("flow_state")) == FLOW_PLAYING:
		fixture.call("run_command", &"no_damage", true)
		fixture.call("run_command", &"no_expiry", true)
	return arena


func apply(selection: Dictionary) -> Node:
	var reply: String = fixture.call("apply_selection", selection)
	if not reply.is_empty():
		print("  apply refused: ", reply)
	return await settle()


func clock_call(method: StringName, value: Variant = null) -> void:
	# A fixture clock entry point (jump_clock, continue_clock,
	# jump_to_timed_event), then wait until its stepping ended.
	if value == null:
		fixture.call(method)
	else:
		fixture.call(method, value)
	for index in range(900):
		if not bool(fixture.get("jumping")):
			break
		await process_frame
	await frames(2)


func run(command: StringName, value: Variant = null) -> String:
	var reply: String = fixture.call("run_command", command, value)
	return reply


func ok(reply: String) -> bool:
	return reply.begins_with("OK")


func find_button(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node as Button
	for child in node.get_children():
		var found := find_button(child, text)
		if found != null:
			return found
	return null


func select_value(option: OptionButton, value: Variant) -> void:
	for index in range(option.item_count):
		if option.get_item_metadata(index) == value:
			option.select(index)
			option.item_selected.emit(index)
			return


func encounter(arena: Node, node_name: String) -> Node:
	return arena.get_node_or_null(NodePath("Encounters/" + node_name))


func wait_for(predicate: Callable, max_frames: int) -> bool:
	for index in range(max_frames):
		if bool(predicate.call()):
			return true
		await physics_frame
	return bool(predicate.call())


func lease_earned() -> void:
	# The verified service path that earns the Necropolis (see necropolis_run.gd).
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	var progress: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"})
	progress.record_kill(&"gravebound_pursuer", 61)
	progress.record_scheduled_boss(61)
	progress.record_hunter_victory(61, &"gravebound_pursuer")
	progress.abandon()


# ------------------------------------------------------------------ guard --

func _test_guard(test_profile: Object) -> void:
	begin("guard")
	var arena: Node = fixture.get("arena")
	check(is_instance_valid(arena) and StringName(arena.get("map").id) == &"desert_dunes",
		"the fixture opens on the session's world (Desert Dunes)")
	check(gp.get_profile() != test_profile, "the fixture holds its own profile lease")
	arena = await apply({"map": &"necropolis", "mode": 0})
	var map_id: StringName = arena.get("map").id
	check(not bool(arena.get("entry_refused")) and map_id == &"necropolis" and arena.call("get_area_id") == &"necropolis",
		"clean profile: the locked Necropolis starts in the fixture (never forced back to the Desert)")
	check(not bool(gp.is_starting_map_available(&"necropolis")), "the Necropolis stays locked in the leased profile")
	check(bool(arena.get("progress_run").call("is_tainted")), "the fixture run is tainted")
	check(session.selected_map_id == &"necropolis" and int(arena.get("flow_state")) == FLOW_PLAYING,
		"the session carries the fixture's map while it runs")


# --------------------------------------------------------------- refusals --

func _test_refusals() -> void:
	begin("refusals")
	var arena: Node = fixture.get("arena")
	var id := arena.get_instance_id()
	var cistern: String = fixture.call("apply_selection", {"area": 1})
	check(cistern.contains("Desert Dunes"), "the Cistern on the Necropolis is refused with the fix: " + cistern)
	var foreign: String = fixture.call("apply_selection", {"character": 0, "ultimate": &"titan_scythe"})
	check(foreign.contains("another character"), "another character's Ultimate is refused: " + foreign)
	var unknown: String = fixture.call("apply_selection", {"map": &"sunken_cistern"})
	check(unknown.begins_with("Unknown map"), "an area id is not a starting world")
	var bad_mode: String = fixture.call("apply_selection", {"mode": 3})
	var bad_level: String = fixture.call("apply_selection", {"level": 0})
	check(not bad_mode.is_empty() and not bad_level.is_empty(), "an unknown mode and level 0 are refused")
	await frames(4)
	check(fixture.get("arena") == arena and arena.get_instance_id() == id and bool(fixture.get("settled")),
		"no refused selection replaced the arena")
	var desert_boss := run(&"boss_select", &"dune_abomination")
	check(desert_boss.begins_with("Refused") and desert_boss.contains("Desert Dunes"), "another world's boss names the fix")
	var hooks: RefCounted = fixture.get("arena").get("debug_hooks")
	var march: Dictionary = hooks.call("next_timed_event", true)
	check(march.has("error") and String(march.error).contains("Survive"), "Endless has no Death March clock target")
	var ring := run(&"ring_start")
	check(ring.begins_with("Refused") and ring.contains("Desert Dunes"), "the Desert ring is refused on the Necropolis")
	check(ring.contains("choose that map and Reset"), "the ring refusal names the action to take: " + ring)
	# The right world in the wrong mode: refused before any encounter lookup.
	var survive: Node = await apply({"map": &"desert_dunes", "mode": 1})
	check(StringName(survive.get("map").id) == &"desert_dunes" and bool(survive.get("is_survival")),
		"a Desert Survive 5 Min fixture run")
	var timed_ring := run(&"ring_start")
	check(timed_ring.begins_with("Refused") and timed_ring.contains("choose Endless and Reset"),
		"the ring is refused outside Endless and names Endless: " + timed_ring)


# ----------------------------------------------------------------- layout --

func set_view(size_value: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(size_value)
	root.size = size_value


func _test_layout() -> void:
	# The nav row once collapsed into ~8 px wide, 260 px tall wrapped strips.
	begin("layout")
	var panel: Control = fixture.get("panel")
	check(panel != null and panel.is_visible_in_tree(), "the debug panel is open")
	var original: Vector2i = root.size
	for size_value: Vector2i in [Vector2i(1152, 648), Vector2i(640, 480)]:
		set_view(size_value)
		await frames(4)
		var tag := "%dx%d" % [size_value.x, size_value.y]
		var panel_rect := panel.get_global_rect()
		var view := root.get_visible_rect()
		check(panel_rect.position.x >= view.position.x - 0.5 and panel_rect.end.x <= view.end.x + 0.5,
			tag + ": the panel lies inside the view horizontally")
		var nav := panel.find_child("Nav", true, false) as HBoxContainer
		var buttons: Array[Button] = []
		var titles := []
		if nav != null:
			for child: Node in nav.get_children():
				if child is Button and (child as Button).is_visible_in_tree():
					buttons.append(child as Button)
					titles.append((child as Button).text)
		check(titles == ["Reset fixture", "Title", "Pause"], tag + ": three visible navigation buttons " + str(titles))
		var even := true
		for button: Button in buttons:
			var rect := button.get_global_rect()
			var minimum := button.get_combined_minimum_size()
			var label := "%s: '%s' (%.0f x %.0f)" % [tag, button.text, rect.size.x, rect.size.y]
			check(button.autowrap_mode == TextServer.AUTOWRAP_OFF and rect.size.x >= 65.0, label + " is one line and >= 65 px wide")
			check(rect.size.x + 0.5 >= minimum.x, label + " shows its whole label")
			check(rect.size.y >= 28.0 and rect.size.y + 0.5 >= minimum.y and rect.size.y <= 56.0, label + " is 28..56 px tall")
			check(panel_rect.encloses(rect.grow(-0.5)), label + " fits within the panel")
			even = even and button.size_flags_horizontal == Control.SIZE_EXPAND_FILL \
				and is_equal_approx(button.size_flags_stretch_ratio, 1.0)
		check(buttons.size() == 3 and even, tag + ": the row shares its width evenly (expand/fill, equal stretch)")
		# Column buttons keep wrapping inside their scrolled tab (no overflow).
		var column_button := find_button(fixture, "Continue clock (after a stop)")
		check(column_button != null and column_button.autowrap_mode == TextServer.AUTOWRAP_WORD_SMART
			and column_button.is_visible_in_tree() and column_button.size.x >= 65.0
			and column_button.get_global_rect().end.x <= panel_rect.end.x + 0.5,
			tag + ": column buttons still wrap within the panel")
	set_view(original)
	await frames(3)


# ----------------------------------------------------------------- heroes --

func _test_heroes() -> void:
	begin("heroes")
	var combos := [[&"desert_dunes", 0, 0, 1], [&"desert_dunes", 1, 1, 2], [&"desert_dunes", 2, 2, 1],
		[&"necropolis", 0, 1, 1], [&"necropolis", 1, 2, 2], [&"necropolis", 2, 0, 2]]
	for index in range(combos.size()):
		var combo: Array = combos[index]
		var choices: Array = options.call(&"ultimate_choices", int(combo[2]))
		var wanted: StringName = choices[int(combo[3])]
		var arena: Node = null
		if index == 0:
			# Through the panel's own controls and its Reset button.
			var fields: Dictionary = fixture.get("fields")
			select_value(fields["map"] as OptionButton, combo[0])
			select_value(fields["mode"] as OptionButton, combo[1])
			select_value(fields["area"] as OptionButton, 0)
			select_value(fields["character"] as OptionButton, combo[2])
			select_value(fields["ultimate"] as OptionButton, wanted)
			var reset := find_button(fixture, "Reset fixture")
			check(reset != null, "the panel has its Reset fixture button")
			if reset != null:
				reset.pressed.emit()
			arena = await settle()
		else:
			arena = await apply({"map": combo[0], "mode": combo[1], "area": 0, "character": combo[2], "ultimate": wanted})
		var label := "%s/%d/char %d/%s" % [combo[0], combo[1], combo[2], wanted]
		var map_id: StringName = arena.get("map").id
		check(map_id == combo[0] and int(session.selected_mode) == int(combo[1])
			and bool(arena.get("is_survival")) == (int(combo[1]) != 0), label + ": map and mode")
		check(int(session.selected_character) == int(combo[2]) and StringName(arena.get("ultimate_loadout")) == wanted,
			label + ": character and its (locked) Ultimate equipped")
		var ultimates: Node = arena.get("ultimates")
		check(bool(ultimates.call("is_equipped")) and not bool(ultimates.get("charge").call("is_ready")), label + ": empty charge")
		check(ok(run(&"ultimate_charge")) and bool(ultimates.get("charge").call("is_ready")), label + ": charge fills")
		check(ok(run(&"ultimate_trigger")) and int(ultimates.get("activations")) == 1, label + ": real activation")
		var again := run(&"ultimate_trigger")
		check(again.begins_with("Refused") and not bool(ultimates.get("charge").call("is_ready")), label + ": second trigger refused")
		check(ok(run(&"ultimate_reset")) and not bool(ultimates.call("is_busy")), label + ": reset ends the effect")
		check(run(&"ultimate_trigger").contains("not_ready") and ok(run(&"skills_refresh"))
			and is_zero_approx(float(arena.get("player").get("dash_cooldown_remaining"))), label + ": not ready, abilities refreshed")


# ------------------------------------------------------------------ input --

func _test_input() -> void:
	begin("input")
	var arena: Node = fixture.get("arena")
	var fields: Dictionary = fixture.get("fields")
	var list: OptionButton = fields["map"]
	list.grab_focus()
	await physics_frame
	await physics_frame
	check(bool(arena.get("player").get("debug_typing")), "a focused panel list blocks gameplay input")
	root.gui_release_focus()
	await physics_frame
	check(not bool(arena.get("player").get("debug_typing")), "released focus gives input back")
	var panel: Control = fixture.get("panel")
	var tools := find_button(fixture, "Tools")
	tools.pressed.emit()
	check(not panel.visible, "Tools hides the panel")
	tools.pressed.emit()
	check(panel.visible, "Tools reopens it")
	arena.call("toggle_pause")
	await frames(2)
	check(run(&"ultimate_charge").begins_with("Refused") and int(arena.get("flow_state")) != FLOW_PLAYING,
		"the real Pause menu refuses world commands")
	arena.call("toggle_pause")
	await frames(3)
	var clock := float(arena.get("elapsed_time"))
	await frames(10)
	check(int(arena.get("flow_state")) == FLOW_PLAYING and not paused and float(arena.get("elapsed_time")) > clock,
		"play resumes after the menu")


# ------------------------------------------------------------------ sites --

func _test_sites() -> void:
	begin("sites")
	var arena: Node = await apply({"map": &"necropolis", "mode": 0, "character": 0, "ultimate": &""})
	var sarcophagus: Node = encounter(arena, "CursedSarcophagus")
	var spacing: RefCounted = arena.get("encounter_context").get("spacing")
	check(ok(run(&"site_reveal", {"site": &"cursed_sarcophagus", "side": -1})), "the Sarcophagus reveals on the west loop")
	var point: Vector3 = sarcophagus.get("site_point")
	check(int(sarcophagus.get("phase")) == 1 and point.x < 0.0 and spacing.call("holder") == &"cursed_sarcophagus",
		"REVEALED on the west loop, holding the shared spacing")
	var altar := run(&"site_reveal", {"site": &"soul_altar", "side": 1})
	check(altar.begins_with("Refused") and altar.contains("cursed_sarcophagus"), "single-site ownership refuses the Altar")
	check(run(&"site_reveal", {"site": &"cursed_sarcophagus", "side": 1}).contains("already"), "a revealed site is not re-revealed")
	check(int(encounter(arena, "SoulAltar").get("phase")) == 0, "the Altar stayed dormant")
	check(ok(run(&"horde", -1)), "the horde starts from above now")
	var horde: Node = arena.get("horde")
	check(int(horde.get("state")) == 2 and int(horde.get("side")) == -1, "its real warning from the chosen side")
	check(run(&"horde", 1).contains("already"), "a running horde is not summoned twice")
	arena = await apply({})
	var reply := run(&"spawn", {"file": "necromancer.tres", "count": 1})
	check(reply.contains("world controller") and int(arena.get("necromancers").call("living_casters")) == 1,
		"a Necromancer arrives through the world's controller")
	check(ok(run(&"site_reveal", {"site": &"soul_altar", "side": 1}))
		and float(encounter(arena, "SoulAltar").get("site_point").x) > 0.0, "a fresh run: the Altar reveals on the east loop")


# -------------------------------------------------------------- catacombs --

func _test_catacombs() -> void:
	begin("catacombs")
	var arena: Node = await apply({})
	var crypt: Node = encounter(arena, "Catacombs")
	check(ok(run(&"site_reveal", {"site": &"catacombs", "side": 1})) and float(crypt.get("site_point").x) > 0.0,
		"the stairs reveal on the east loop")
	check(ok(run(&"site_use", &"catacombs")), "using them starts the real descent")
	var below := await wait_for(playing_in.bind(arena, &"catacombs"), 600)
	check(below, "the player arrives in the Catacombs")
	check(run(&"catacombs_finish").begins_with("Refused"), "finishing is refused during the intro")
	await clock_call(&"jump_clock", 3.5)
	check(String((crypt.call("snapshot") as Dictionary).get("trial", "")) == "ACTIVE" and ok(run(&"catacombs_finish")),
		"the trial runs and its clock can be skipped")
	var back := await wait_for(playing_in.bind(arena, &"necropolis"), 900)
	await wait_for(func() -> bool: return int(crypt.get("trial")) == 6, 60)
	check(back and int(crypt.get("trial")) == 6 and int(crypt.get("reward_chest_id")) > 0,
		"the real clear returns the player with one reward chest")


func playing_in(arena: Node, area: StringName) -> bool:
	return StringName(arena.call("get_area_id")) == area and int(arena.get("flow_state")) == FLOW_PLAYING


# ------------------------------------------------------------------- king --

func _test_king() -> void:
	begin("king")
	var arena: Node = await apply({})
	var king: Node = encounter(arena, "ForgottenKing")
	check(ok(run(&"king_reveal", 0)) and int(king.get("quest").get("revealed")) == 0
		and float(king.call("current_point").x) < 0.0, "a chosen royal tomb (west loop) is revealed")
	check(run(&"site_reveal", {"site": &"cursed_sarcophagus", "side": -1}).contains("forgotten_king"),
		"the tomb owns the shared spacing")
	check(ok(run(&"king_use")) and int(king.get("quest").call("opened_count")) == 1, "its seal breaks in person")
	check(ok(run(&"king_fight")) and bool(arena.get("bosses").call("is_optional_event_active")),
		"the quick fight opens every tomb and awakens the King")
	arena.get("bosses").call("advance", 10.0, float(arena.get("elapsed_time")))
	var boss: Node = arena.get("bosses").call("get_boss")
	check(boss != null and StringName(boss.get("definition").id) == &"forgotten_king", "the real Forgotten King rises")
	if boss == null:
		return
	check(await wait_for(func() -> bool: return bool(boss.call("can_take_damage")), 400), "it emerges")
	check(ok(run(&"boss_health", 0.45)), "a real hit brings it below half")
	check(await wait_for(func() -> bool: return bool(boss.call("is_enraged")), 60), "its wrath (enrage) follows")
	check(ok(run(&"defeat_boss")) and await wait_for(func() -> bool: return int(king.get("victories")) == 1, 60),
		"its real kill completes the quest")


# ----------------------------------------------------------------- bosses --

func _test_bosses() -> void:
	begin("bosses")
	var arena: Node = await apply({})
	var bosses: Node = arena.get("bosses")
	check(ok(run(&"boss_select", &"gravekeeper")) and bool(bosses.call("is_event_active")), "the Gravekeeper's event starts")
	check(run(&"boss_select", &"gravekeeper").contains("already"), "a running fight refuses another boss")
	bosses.call("advance", 10.0, float(arena.get("elapsed_time")))
	var keeper: Node = bosses.call("get_boss")
	check(keeper != null and StringName(keeper.get("definition").id) == &"gravekeeper", "the Gravekeeper rises")
	if keeper != null:
		await wait_for(func() -> bool: return bool(keeper.call("can_take_damage")), 400)
		run(&"boss_health", 0.45)
		check(await wait_for(func() -> bool: return bool(keeper.call("is_enraged")), 60), "its enrage at half health")
	check(ok(run(&"boss_remove")), "Remove boss takes it out without a kill")
	await frames(3)
	check(not bool(bosses.call("is_boss_alive")) and int(arena.get("boss_kills")) == 0, "a loss, not a kill")
	arena = await apply({"map": &"desert_dunes"})
	bosses = arena.get("bosses")
	check(run(&"boss_select", &"gravekeeper").contains("Necropolis"), "the Gravekeeper is refused on the Desert")
	check(ok(run(&"boss_select", &"gravebound_pursuer")) and bool(bosses.call("is_hunter_event_active")),
		"the Pursuer's real hunter event starts now")
	run(&"spawn_rate", 10.0)
	var director: Node = arena.get("director")
	check(is_equal_approx(float(director.get("debug_rate_scale")), 3.0), "spawn rate clamps to 3x")
	run(&"enemy_cap", 0)
	var low := int(director.get("max_enemies"))
	run(&"enemy_cap", 9999)
	check(low == 1 and int(director.get("max_enemies")) == 240, "the live limit stays within 1..240")
	check(run(&"spawn", {"file": "necromancer.tres", "count": 1}).contains("body only"), "a Desert Necromancer is body only")
	check(run(&"ring_start").contains("Normal enemy spawning"), "the ring asks for normal spawning")


# ------------------------------------------------------------------ clock --

func _test_clock() -> void:
	begin("clock")
	var arena: Node = await apply({"map": &"desert_dunes", "mode": 0})
	await clock_call(&"jump_clock", 400.0)
	var bosses: Node = arena.get("bosses")
	var left := float(fixture.get("clock_left"))
	check(int(bosses.get("phase")) != 0 and left > 50.0 and String(fixture.get("status").text).contains("mandatory"),
		"a long jump stops at the 5:00 boss and explains why")
	bosses.call("advance", 10.0, float(arena.get("elapsed_time")))
	var boss: Node = bosses.call("get_boss")
	if boss != null:
		await wait_for(func() -> bool: return bool(boss.call("can_take_damage")), 400)
	check(ok(run(&"defeat_boss")), "the boss is defeated through its real kill")
	await frames(3)
	await clock_call(&"continue_clock")
	check(float(arena.get("elapsed_time")) >= 399.0 and float(fixture.get("clock_left")) == 0.0, "Continue clock finishes the jump")
	arena = await apply({"map": &"necropolis", "mode": 1})
	await clock_call(&"jump_to_timed_event", true)
	var march: Node = arena.get("timed_events").get("death_march")
	check(march != null and float(arena.get("elapsed_time")) >= 90.0, "the clock reaches the first Death March")
	check(await wait_for(func() -> bool: return int(march.get("state")) != 0, 300), "the real Death March begins")
	check(int(arena.get("flow_state")) == FLOW_PLAYING and not paused, "and the run stays playable")


# ---------------------------------------------------------------- restore --

func _test_restore(before: Dictionary, test_profile: Object) -> void:
	begin("restore")
	fixture.call("exit_fixture")
	await frames(8)
	check(current_scene != null and current_scene.scene_file_path == TITLE_SCENE and not paused, "Title after exit")
	check(session.selected_map_id == before.map, "the session's starting map is restored")
	check(int(session.selected_mode) == int(before.mode) and int(session.selected_character) == int(before.character),
		"mode and character are restored")
	check((session.selected_ultimates as Dictionary) == before.ultimates, "the Ultimate choices are restored")
	check(gp.get_profile() == test_profile and bool(gp.has_debug_lease()), "the test's own profile lease is back")
	check(int(gp.get("results_committed")) == 0 and not bool(gp.is_starting_map_available(&"necropolis")),
		"no fixture result or unlock reached the profile")


# ------------------------------------------------------------- production --

func _test_production() -> void:
	begin("production")
	lease_earned()
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"necropolis"
	# A locked Ultimate request: production resolves it to NONE.
	session.call("set_ultimate", 0, &"sun_lance")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	change_scene_to_node(arena)
	await frames(6)
	check(arena.get("debug_hooks") == null and StringName(arena.get("ultimate_loadout")) == &"",
		"a normal arena has no hooks and keeps a locked Ultimate request at NONE")
	var sarcophagus: Node = encounter(arena, "CursedSarcophagus")
	check(String(sarcophagus.call("debug_reveal", -1)) == "debug fixture only" and int(sarcophagus.get("phase")) == 0,
		"site reveal refuses in normal play")
	check(String(sarcophagus.call("debug_use")) == "debug fixture only", "site use refuses in normal play")
	var king: Node = encounter(arena, "ForgottenKing")
	check(String(king.call("debug_quick_fight")) == "debug fixture only", "the quick King fight refuses")
	check(not bool(encounter(arena, "Catacombs").call("debug_finish_trial")), "the trial skip refuses")
	var horde: Node = arena.get("horde")
	check(not String(horde.call("debug_summon", -1)).is_empty() and int(horde.get("state")) == 0, "the horde summon refuses")
	check(is_equal_approx(float(arena.get("director").get("debug_rate_scale")), 1.0), "the spawn rate scale stays 1.0")
	session.selected_map_id = &"desert_dunes"
	var desert: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	change_scene_to_node(desert)
	await frames(6)
	var ring: Node = null
	for node: Node in desert.get("encounters"):
		if node.has_method(&"debug_start_now"):
			ring = node
	check(ring != null and String(ring.call("debug_start_now")) == "debug fixture only", "the ring start refuses")
	session.call("set_ultimate", 0, &"")
