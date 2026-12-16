extends SceneTree

# ---------------------------------------------------------------------------
# NECROPOLIS MUSIC: the REAL arena (scenes/run/arena.tscn) hands the music
# between the Necropolis world loop and the Gravekeeper boss loop (see
# docs/ARCHITECTURE.md "Necropolis", Music). MemoryProfileStore leases only.
# The arena, BossDirector and GameAudio are reached through Node/Variant at
# runtime; no autoload-dependent class is named statically.
#
#   world       Endless: the run starts on &"necropolis"; the director carries
#               the world boss cue, the world's Gravekeeper names the same cue;
#               the optional boss is the Forgotten King with its OWN cue
#               &"gravekeeper", which it keeps even under a temporarily
#               different regular cue (restored at once), and the hunter keeps
#               its own; the warning keeps the world loop, the emergence
#               switches to &"gravekeeper"
#   pause       pausing a fight keeps the boss loop; a kill followed by a pause
#               keeps the restore pending until the next PLAYING frame, which
#               brings back the world loop
#   restart     Restart from a paused fight starts a fresh run on the world loop
#   result      a kill followed by a defeat result never restores the world
#               loop behind the result (shutdown cancels the hand-over)
#   timed       Survive 5 Min: the finale fights to the Gravekeeper theme; the
#               secured walk returns to the world loop
#   survival15  Survive 15 Min: both midbosses and the regular finale fight to
#               the Gravekeeper theme, the world loop returns between them
#   desert      negative: the Desert keeps boss_battle and desert_combat, never
#               the Gravekeeper; the Cistern data keeps cistern_depths
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/necropolis_music.gd
# Prints "SECTION <name> checks=N" and "NECROPOLIS MUSIC checks=N failures=M
# sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WORLD := &"necropolis"
const KEEPER := &"gravekeeper"
const SECTION_MINIMUMS := {
	"world": 8, "pause": 5, "restart": 3, "result": 4, "timed": 3, "survival15": 7, "desert": 6,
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
var states: Dictionary = {}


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
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	lease_earned()
	await _test_world()
	await _test_result()
	await _test_timed()
	await _test_survival15()
	await _test_desert()
	paused = false
	session.selected_map_id = &"desert_dunes"
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_mode = int(saved.mode)
	session.selected_character = int(saved.character)
	session.selected_map_id = saved.map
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
	print("NECROPOLIS MUSIC checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func lease_earned() -> void:
	# A memory profile that earned the Necropolis (the verified service path).
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	var run: Variant = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"})
	run.record_kill(&"gravebound_pursuer", 61)
	run.record_scheduled_boss(61)
	run.record_hunter_victory(61, &"gravebound_pursuer")
	run.abandon()


func new_arena(map_id: StringName, mode: int = 0) -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = mode
	session.selected_map_id = map_id
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 6161)
	change_scene_to_node(arena)
	await frames(6)
	if is_instance_valid(arena) and arena.get("director") != null and not bool(arena.get("entry_refused")):
		arena.director.spawning_enabled = false
		arena.run_state.immunity_remaining = 1.0e6
	if states.is_empty() and is_instance_valid(arena) and arena.get("flow") != null:
		states = (arena.flow.get_script() as Script).get_script_constant_map().get("State", {})
	root.gui_release_focus()
	return arena


func state(name_value: String) -> int:
	return int(states.get(name_value, -1))


func cue() -> StringName:
	return StringName(ga.get_current_music_cue())


func last_cue(arena: Node) -> StringName:
	var history: Array = arena.bosses.music_history
	return StringName(history[history.size() - 1]) if not history.is_empty() else &""


func start_event(arena: Node, at_time: float) -> bool:
	# The real frame starts the event due at `at_time` (its WARNING phase).
	# Leaves the tree paused, so only explicit calls advance the run.
	paused = true
	arena.elapsed_time = at_time - 0.05
	arena.run_state.immunity_remaining = 1.0e6
	for attempt in range(5):
		if bool(arena.bosses.is_event_active()) or int(arena.flow_state) != state("PLAYING"):
			break
		arena.advance_frame(0.1)
	return bool(arena.bosses.is_event_active())


func emerge_boss(arena: Node) -> Node3D:
	# Completes the warning: the boss rises and its music is requested.
	arena.bosses.advance(10.0, arena.elapsed_time)
	return arena.bosses.get_boss()


func due_boss(arena: Node, at_time: float) -> Node3D:
	if not start_event(arena, at_time):
		return null
	return emerge_boss(arena)


func kill(enemy: Node) -> void:
	if enemy == null or not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return
	enemy.set_physics_process(false)
	for step in range(16):
		if bool(enemy.call("can_take_damage")):
			break
		enemy.call("_physics_process", 0.5)
	enemy.call("take_hit", float(enemy.get("health")) + 1.0)


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


# ------------------------------------------------------------------ world --

func _test_world() -> void:
	begin("world")
	var arena: Node = await new_arena(WORLD, 0)
	var bosses: Node = arena.bosses
	check(not bool(arena.entry_refused) and arena.map.id == WORLD and cue() == WORLD,
		"the Necropolis run starts on its own world loop")
	check(bosses.regular_boss_music_cue == KEEPER and bosses.boss.id == &"gravekeeper" and bosses.boss.music_cue == KEEPER,
		"the director carries the world boss cue, and the world's Gravekeeper definition names the same theme")
	check(bosses.optional_boss != null and bosses.optional_boss.id == &"forgotten_king" and bosses.optional_boss.music_cue == KEEPER
		and bosses.event_music_cue(bosses.optional_boss) == KEEPER,
		"the Necropolis optional boss is the Forgotten King, whose OWN definition cue is the Gravekeeper theme")
	# The optional cue must come from its definition, not the world cue: a
	# temporary different regular cue moves only the regular boss (restored
	# at once, so the rest of the run is untouched).
	var world_cue: StringName = bosses.regular_boss_music_cue
	bosses.set_regular_boss_music_cue(&"boss_battle")
	var regular_moved: bool = bosses.event_music_cue(bosses.boss) == &"boss_battle"
	var optional_kept: bool = bosses.event_music_cue(bosses.optional_boss) == bosses.optional_boss.music_cue \
		and bosses.event_music_cue(bosses.optional_boss) == KEEPER
	var hunter_kept: bool = bosses.event_music_cue(bosses.hunter_boss) == bosses.hunter_boss.music_cue
	bosses.set_regular_boss_music_cue(world_cue)
	check(regular_moved and optional_kept and hunter_kept and bosses.regular_boss_music_cue == KEEPER,
		"with a different regular cue the optional and hunter bosses still name their own cue (world cue restored)")
	check(bosses.event_music_cue(bosses.boss) == KEEPER and bosses.event_music_cue(bosses.hunter_boss) == bosses.hunter_boss.music_cue
		and bosses.hunter_boss.music_cue != KEEPER, "only the regular boss takes the world cue (the hunter keeps its own)")
	arena.combat.clear_transient_actors(null)
	arena.player.global_position = Vector3(-15, 0.05, 13.5)
	var started := start_event(arena, float(bosses.schedule.next_event_time))
	check(started and bosses.get_boss() == null and cue() == WORLD and bosses.music_history.is_empty(),
		"the arrival warning keeps the world loop")
	var boss := emerge_boss(arena)
	check(boss != null and boss.definition.id == &"gravekeeper", "the Gravekeeper rises")
	check(cue() == KEEPER and last_cue(arena) == KEEPER and bosses.music_history.size() == 1,
		"its emergence switches to the Gravekeeper theme once")
	await _test_pause(arena, boss)
	await _test_restart(arena)


func _test_pause(arena: Node, boss: Node3D) -> void:
	begin("pause")
	var bosses: Node = arena.bosses
	arena.toggle_pause()
	check(int(arena.flow.state) == state("PAUSED") and cue() == KEEPER, "pausing the fight keeps the boss loop")
	arena.toggle_pause()
	paused = true
	check(int(arena.flow.state) == state("PLAYING") and cue() == KEEPER and bosses.music_history.size() == 1,
		"resuming keeps it without a new request")
	kill(boss)
	check(int(arena.boss_kills) == 1 and bool(bosses.is_music_restore_pending()) and cue() == KEEPER,
		"the kill only schedules the restore (no change inside the kill)")
	arena.toggle_pause()
	arena.advance_frame(0.05)
	check(int(arena.flow.state) == state("PAUSED") and bool(bosses.is_music_restore_pending()) and cue() == KEEPER,
		"a paused frame never restores the music")
	arena.toggle_pause()
	paused = true
	arena.advance_frame(0.05)
	check(not bool(bosses.is_music_restore_pending()) and cue() == WORLD and last_cue(arena) == WORLD,
		"the next PLAYING frame restores the world loop")


func _test_restart(arena: Node) -> void:
	begin("restart")
	var bosses: Node = arena.bosses
	var boss := due_boss(arena, float(bosses.schedule.next_event_time))
	check(boss != null and cue() == KEEPER, "the next regular boss fights to the Gravekeeper theme again")
	var first_id := arena.get_instance_id()
	paused = false
	arena.toggle_pause()
	await frames(2)
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != null and fresh.get_instance_id() != first_id and fresh.map.id == WORLD and cue() == WORLD,
		"Restart from the paused fight starts a fresh Necropolis run on the world loop")
	check(fresh != null and (fresh.bosses.music_history as Array).is_empty() and fresh.bosses.regular_boss_music_cue == KEEPER,
		"with a fresh director that still carries the world boss cue")
	await to_title()


# ----------------------------------------------------------------- result --

func _test_result() -> void:
	begin("result")
	var arena: Node = await new_arena(WORLD, 0)
	var bosses: Node = arena.bosses
	var boss := due_boss(arena, float(bosses.schedule.next_event_time))
	check(boss != null and cue() == KEEPER, "the fight runs on the Gravekeeper theme")
	kill(boss)
	check(bool(bosses.is_music_restore_pending()), "the kill schedules the world loop")
	arena.finish_run(false, &"infection")
	await frames(3)
	check(int(arena.flow.state) == state("RESULT") and int(arena.results_shown) == 1
		and not bool(bosses.is_music_restore_pending()) and not bool(bosses.accepting),
		"a defeat result before the next frame cancels the hand-over")
	bosses.advance(0.1, arena.elapsed_time)
	check(cue() != WORLD and cue() != KEEPER and last_cue(arena) == KEEPER,
		"no world or boss loop plays behind the result (got %s)" % cue())
	await to_title()


# ------------------------------------------------------------------ timed --

func _test_timed() -> void:
	begin("timed")
	var arena: Node = await new_arena(WORLD, 1)
	check(bool(arena.is_survival) and cue() == WORLD, "Survive 5 Min starts on the world loop")
	var boss := due_boss(arena, 300.0)
	check(boss != null and boss.definition.id == &"gravekeeper" and cue() == KEEPER,
		"the 5:00 finale fights to the Gravekeeper theme")
	kill(boss)
	check(bool(arena.victory_secured) and int(arena.flow.state) == state("SECURED") and cue() == WORLD
		and not bool(arena.bosses.is_music_restore_pending()), "the secured walk returns to the world loop")
	await to_title()


# ------------------------------------------------------------- survival15 --

func _test_survival15() -> void:
	begin("survival15")
	var arena: Node = await new_arena(WORLD, 2)
	var bosses: Node = arena.bosses
	check(bool(bosses.is_finale_substitute()) and cue() == WORLD, "Survive 15 Min: regular finale armed, world loop")
	var first := due_boss(arena, 300.0)
	check(first != null and bool(bosses.is_midboss_event_active()) and cue() == KEEPER, "midboss I fights to the Gravekeeper theme")
	kill(first)
	arena.advance_frame(0.05)
	check(cue() == WORLD, "the world loop returns after midboss I")
	var second := due_boss(arena, 600.0)
	check(second != null and bool(second.call(&"is_escalated")) and cue() == KEEPER,
		"the escalated midboss II fights to the Gravekeeper theme")
	kill(second)
	arena.advance_frame(0.05)
	check(cue() == WORLD, "the world loop returns after midboss II")
	var finale := due_boss(arena, 900.0)
	check(finale != null and bool(bosses.is_finale_event_active()) and not bool(bosses.is_hunter_boss(finale))
		and cue() == KEEPER, "the regular finale fights to the Gravekeeper theme")
	kill(finale)
	check(bool(arena.victory_secured) and cue() == WORLD
		and bosses.music_history == [KEEPER, WORLD, KEEPER, WORLD, KEEPER],
		"the secured finale returns to the world loop; the director's hand-overs alternate exactly")
	await to_title()


# ----------------------------------------------------------------- desert --

func _test_desert() -> void:
	begin("desert")
	var arena: Node = await new_arena(&"desert_dunes", 0)
	var bosses: Node = arena.bosses
	check(not bool(arena.entry_refused) and cue() == &"desert_combat" and bosses.regular_boss_music_cue == &"",
		"the Desert starts on desert_combat without a world boss cue")
	check(bosses.event_music_cue(bosses.boss) == &"boss_battle" and bosses.event_music_cue(bosses.optional_boss) == &"thirsting_saint"
		and bosses.event_music_cue(bosses.hunter_boss) == &"boss_battle", "every Desert boss keeps its own cue")
	var boss := due_boss(arena, float(bosses.schedule.next_event_time))
	check(boss != null and cue() == &"boss_battle" and last_cue(arena) == &"boss_battle", "the Desert boss fights to boss_battle")
	kill(boss)
	arena.advance_frame(0.05)
	check(cue() == &"desert_combat" and not (bosses.music_history as Array).has(KEEPER),
		"the Desert loop returns; the Gravekeeper never played")
	var desert: Resource = load("res://data/maps/desert_dunes.tres")
	var cistern: Resource = load("res://data/maps/sunken_cistern.tres")
	var cistern_area: Resource = load("res://data/areas/cistern.tres")
	check(desert.get("regular_boss_music_cue") == &"" and cistern.get("regular_boss_music_cue") == &"",
		"neither the Desert nor the Cistern map carries a world boss cue")
	check(cistern.get("music_cue") == &"cistern_depths" and cistern_area.get("music_cue") == &"",
		"the Cistern keeps cistern_depths")
	await to_title()
