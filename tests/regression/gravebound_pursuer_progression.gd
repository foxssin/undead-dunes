extends SceneTree

# ---------------------------------------------------------------------------
# GRAVEBOUND PURSUER - REWARD, PROGRESSION AND NECROPOLIS: the genuine hunter
# defeat in the REAL (non-fixture) arena through the ONE kill pipeline, the
# one special chest, the IMMEDIATE persisted achievement + Necropolis unlock
# (before any result), idempotency, provenance (debug / summoned / removed /
# forged facts never unlock), old / corrupt / future profiles, and the
# unready-world run-entry guard in CharacterSelect and the Arena.
# All four persistence leases come first; every progress lease uses a
# MemoryProfileStore (the real profile is never touched). Autoloads are found
# at runtime.
#
#   genuine     kill -> one special chest (level + Cure, no generic boss chest),
#               achievement + unlock earned at once and SAVED at the end of the
#               frame while Endless continues; duplicates refused; chest pays
#               once; RESULT adds nothing; reload keeps everything
#   restart     a restarted run arms the hunter again; a second genuine kill
#               never re-grants or re-announces
#   spoof       debug-fixture kill (tainted), a summoned Pursuer copy, a removed
#               hunter, forged generic/service/result facts: nothing unlocks
#   profiles    old profile with unknown fields (kept), corrupt primary with a
#               backup (restored), future schema (read-only, never written),
#               quiet re-derivation of a missing unlock on load
#   menu        CharacterSelect EN/DE/PL, 1280x720 and 640x480: the confirmed
#               world summary ("World: Desert Dunes"), no Necropolis unlock
#               text, Play refuses an unready (fixture) Necropolis selection
#               with its reason, Progress Content row, focus unchanged; the
#               shipped earned Necropolis is summarised without refusal
#   entry       the Arena's entry gate refuses a forged/stale/unready (fixture)
#               world (no run, no fallback) and the title says so; Desert
#               Dunes runs
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/gravebound_pursuer_progression.gd
# Prints "SECTION <name> checks=N" and "GRAVEBOUND PURSUER PROGRESSION
# checks=N failures=M sections=K/K"; exits 1 on any failure or incomplete
# section.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const RunEntryPolicy := preload("res://scripts/progression/unlocks/run_entry_policy.gd")
const RevealFixture := preload("res://tests/support/reward_reveal_fixture.gd")
const UnreadyWorld := preload("res://tests/support/unready_world_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const DEBUG_ARENA_SCENE := "res://scenes/debug/debug_arena.tscn"
const SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PURSUER_ENEMY := "res://data/enemies/gravebound_pursuer.tres"
const ACHIEVEMENT := &"hunter_becomes_hunted"
const UNLOCK := &"starting_map.necropolis"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {
	"genuine": 26, "restart": 6, "spoof": 14, "profiles": 14, "menu": 28, "entry": 10,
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
var store: MemoryProfileStore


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
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	await _test_genuine()
	await _test_restart()
	await _test_spoof()
	_test_profiles()
	await _test_menu()
	await _test_entry()
	paused = false
	session.selected_map_id = &"desert_dunes"
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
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
		if count < int(SECTION_MINIMUMS[name_value]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
		else:
			complete += 1
	print("GRAVEBOUND PURSUER PROGRESSION checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func lease(notifications: bool = true, catalog: ProgressionCatalog = null) -> void:
	# A fresh, isolated memory store (nested inside the suite's outer lease).
	# `catalog` replaces the shipped catalog (the unready-world fixture).
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	var options := {"store": store, "notifications": notifications}
	if catalog != null:
		options["catalog"] = catalog
	gp.begin_debug_lease(options)


func unready_catalog() -> ProgressionCatalog:
	# The shipped catalog whose Necropolis is a genuinely UNREADY copy (same
	# id, name, hint and unlock rule): guards the in-development behaviour.
	return UnreadyWorld.catalog_with_unready(load("res://data/progression/progression_catalog.tres") as ProgressionCatalog)


func relet() -> void:
	# Reload THE SAME store (a relaunch reads what was saved).
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store, "notifications": true})


func make_arena(scene_path: String = ARENA_SCENE) -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	var arena: Node
	if scene_path == DEBUG_ARENA_SCENE:
		change_scene_to_file(DEBUG_ARENA_SCENE)
		await frames(8)
		arena = current_scene.arena
		arena.debug_hooks.execute(&"no_damage", true)
	else:
		arena = (load(scene_path) as PackedScene).instantiate()
		arena.set("travel_fade_seconds", 0.0)
		for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
			arena.set(property, 3131)
		change_scene_to_node(arena)
		await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	return arena


func spawn_hunter(arena: Node) -> Node3D:
	# Fast-forward of the PURE clock to the hunter slot (the 600 boss is over).
	arena.bosses.schedule.next_event_time = 1200.0
	arena.elapsed_time = 899.95
	arena.advance_frame(0.1)
	if not bool(arena.bosses.is_hunter_event_active()):
		return null
	arena.bosses.advance(10.0, arena.elapsed_time)
	await frames(2)
	return arena.bosses.get_boss()


func open_only_chest(arena: Node) -> int:
	# Place the reserved chest on real frames, stand next to it and open it
	# through the controller's single opening path (as Interact does).
	for step in range(12):
		if arena.reward_chests.model.live_count() == 0 or arena.reward_chests.reserved_points().size() > 0:
			break
		arena.reward_chests.advance(0.016)
	var points: Array = arena.reward_chests.reserved_points()
	if points.is_empty():
		return 0
	arena.player.global_position = (points[0] as Vector3) + Vector3(0.0, 0.0, 1.2)
	root.gui_release_focus()
	var target: int = arena.reward_chests.select_target()
	if not arena.reward_chests.try_open():
		return 0
	await frames(1)
	return target


func profile() -> ProfileData:
	return gp.get_profile()


# ---------------------------------------------------------------- genuine --

func _test_genuine() -> void:
	begin("genuine")
	lease(true)
	var earned_signals: Array = []
	var unlock_signals: Array = []
	var on_earned := func(id: StringName) -> void: earned_signals.append(id)
	var on_unlock := func(id: StringName) -> void: unlock_signals.append(id)
	gp.achievement_earned.connect(on_earned)
	gp.unlock_granted.connect(on_unlock)
	var arena: Node = await make_arena()
	check(not arena.progress_run.is_tainted(), "an ordinary (non-fixture) Endless run")
	check(not gp.is_achievement_earned(ACHIEVEMENT) and not profile().has_unlock(UNLOCK), "fresh profile: nothing earned")
	var boss: Node3D = await spawn_hunter(arena)
	check(boss != null and bool(arena.bosses.is_hunter_boss(boss)), "the genuine hunter spawned through the director")
	if boss == null:
		return
	paused = true
	var writes_before := store.writes
	var chests_before: int = arena.reward_chests.model.reserved_count
	var level_before: int = arena.run_state.level
	var cures_before: int = arena.run_state.cures
	boss.take_attributed_hit(float(boss.get("health")) + 1.0, DamageSource.PROJECTILE)
	check(bool(boss.get("is_dead")) and int(arena.hunter_boss.victories) == 1, "the real death reached the hunter controller once")
	check(int(arena.boss_kills) == 1 and int(arena.kill_count) == 1, "one kill, counted as the scheduled event it replaced")
	check(arena.reward_chests.model.reserved_count == chests_before + 1, "exactly ONE chest was reserved")
	var record: Dictionary = arena.reward_chests.model.get_record(int(arena.hunter_boss.chest_id))
	check(not record.is_empty() and StringName(record.get("source", &"")) == &"hunter_boss"
		and String(record.get("key", "")).begins_with("hunter:"), "it is the special hunter chest")
	var owed: Dictionary = arena.reward_chests.model.reward_of(int(arena.hunter_boss.chest_id))
	check(int(owed.get("levels", 0)) == 1 and int(owed.get("cures", 0)) == 1 and not bool(owed.get("cure_slot", true)),
		"it owes exactly one bonus level and one Cure")
	check(arena.run_state.level == level_before and arena.run_state.cures == cures_before, "the defeat itself pays nothing")
	check(gp.is_achievement_earned(ACHIEVEMENT) and profile().has_unlock(UNLOCK),
		"achievement AND Necropolis unlock granted IMMEDIATELY at the genuine defeat")
	check(earned_signals.has(ACHIEVEMENT) and unlock_signals.has(UNLOCK), "both grants were announced to listeners")
	# REWARD PRESENTATION (intentional presentation change): in a live Arena
	# the world unlock and its bundled achievement become ONE rich reveal
	# notice (queued for the next safe boundary) instead of two compact
	# banners; the banner never shows the same notice as well.
	var queued: PackedStringArray = (arena.reward_reveal.queue as Object).call("keys")
	check(queued.has("unlock:" + String(UNLOCK)) and not gp.banner.announced.has(ACHIEVEMENT)
		and not gp.banner.announced.has(UNLOCK), "one local notification: the rich reveal notice (no banner duplicate)")
	check(int(arena.flow.state) == RunFlow.State.PLAYING and int(arena.results_shown) == 0, "no result: Endless continues")
	await frames(2)
	check(store.writes > writes_before, "the grant was SAVED at the end of that frame (before any result)")
	var saved_text := String(store.files.get(store.path_of(ProfileStore.Copy.PRIMARY), ""))
	check(saved_text.contains(String(ACHIEVEMENT)) and saved_text.contains(String(UNLOCK)), "the saved profile holds both records")
	# Duplicates: a replayed death signal, a second controller call, a second
	# progression fact.
	var committed: int = gp.milestones_committed
	arena.on_enemy_defeated(boss)
	check(int(arena.kill_count) == 1 and int(arena.hunter_boss.victories) == 1 and arena.reward_chests.model.reserved_count == chests_before + 1,
		"a duplicated death signal changes nothing")
	check(not bool(arena.hunter_boss.on_defeated(boss, boss.global_position, 1, "x")), "a second controller call is refused")
	check(not arena.progress_run.record_hunter_victory(boss.get_instance_id(), &"gravebound_pursuer")
		and int(gp.milestones_committed) == committed, "a second progression fact is refused")
	paused = false
	var opened: int = await open_only_chest(arena)
	check(opened > 0, "the special chest opens through the real interaction")
	check(arena.run_state.level == level_before + 1 and int(arena.run_state.pending_level_ups) >= 1, "exactly one bonus level")
	check(arena.run_state.cures == cures_before + 1 and int(arena.cures.economy.spawned.get(CureEconomyModel.SOURCE_BOSS, 0)) == 1,
		"exactly one Cure (the boss's own; no second generic Cure)")
	check(not bool(arena.reward_chests.try_open()) and arena.run_state.level == level_before + 1, "the chest never pays again")
	# REWARD PRESENTATION: the chest summary and the queued unlock notices are
	# revealed first; their real Continue applies the resume policy.
	RevealFixture.settle(arena)
	# Fixture: skip the bonus-level card (the choice itself is ordinary).
	arena.run_state.pending_level_ups = 0
	if int(arena.flow.state) == RunFlow.State.UPGRADE:
		arena.flow.request(RunFlow.State.PLAYING)
	await frames(1)
	paused = true
	arena.advance_frame(0.1)
	check(int(arena.flow.state) == RunFlow.State.PLAYING and is_equal_approx(arena.bosses.schedule.next_event_time, 1200.0),
		"Endless continues; the next ordinary slot is 1200")
	paused = false
	arena.finish_run(false, &"hit")
	await frames(3)
	check(int(gp.milestones_committed) == committed and gp.is_achievement_earned(ACHIEVEMENT), "RESULT adds no second grant")
	gp.achievement_earned.disconnect(on_earned)
	gp.unlock_granted.disconnect(on_unlock)
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	relet()
	check(gp.is_achievement_earned(ACHIEVEMENT) and profile().has_unlock(UNLOCK), "relaunch: both survive")
	check(profile().get_counter(ProgressMetrics.HUNTER_VICTORIES) == 1
		and profile().set_has(ProgressMetrics.HUNTER_BOSSES_DEFEATED, &"gravebound_pursuer"), "the verified metric was stored once")
	var views: Array[Dictionary] = gp.get_starting_map_views()
	var necro: Dictionary = {}
	for view in views:
		if StringName(view["id"]) == &"necropolis":
			necro = view
	check(bool(necro.get("available", false)) and bool(necro.get("ready", false)) and bool(necro.get("startable", false)),
		"Necropolis: earned (available), content-ready and startable")
	check(bool(gp.check_run_entry(&"necropolis").ok) and bool(gp.check_run_entry(&"necropolis", &"necropolis").ok),
		"the run entry accepts it and the routed Necropolis arena serves it (every run mode)")


# ---------------------------------------------------------------- restart --

func _test_restart() -> void:
	begin("restart")
	# Same earned profile (the store of the genuine section).
	var unlocks_before: Dictionary = profile().unlocks.duplicate(true)
	var earned_signals: Array = []
	var on_earned := func(id: StringName) -> void: earned_signals.append(id)
	gp.achievement_earned.connect(on_earned)
	var arena: Node = await make_arena()
	check(arena.bosses.schedule.is_hunter_enabled(), "a new run arms the hunter again (once per RUN)")
	var boss: Node3D = await spawn_hunter(arena)
	check(boss != null, "it rises again")
	if boss != null:
		paused = true
		boss.take_attributed_hit(float(boss.get("health")) + 1.0, DamageSource.PROJECTILE)
		paused = false
	await frames(2)
	check(int(arena.hunter_boss.victories) == 1 and arena.reward_chests.model.reserved_count == 1, "the run's own chest once")
	check(earned_signals.is_empty(), "no second achievement grant or notice")
	check(profile().get_counter(ProgressMetrics.HUNTER_VICTORIES) == 2, "the aggregate victory counter simply grows")
	check(profile().has_unlock(UNLOCK) and profile().unlocks == unlocks_before, "the unlock is recorded once and existing Ultimate grants are preserved")
	gp.achievement_earned.disconnect(on_earned)
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(4)


# ------------------------------------------------------------------ spoof --

func _test_spoof() -> void:
	begin("spoof")
	# 1. A debug-fixture run (tainted) kills the genuine hunter.
	lease(false)
	var arena: Node = await make_arena(DEBUG_ARENA_SCENE)
	var boss: Node3D = await spawn_hunter(arena)
	check(boss != null and arena.progress_run.is_tainted(), "fixture: a tainted debug run with a hunter")
	if boss != null:
		paused = true
		boss.take_attributed_hit(float(boss.get("health")) + 1.0, DamageSource.PROJECTILE)
		paused = false
	check(not gp.is_achievement_earned(ACHIEVEMENT) and not profile().has_unlock(UNLOCK), "a debug run never unlocks")
	current_scene.exit_fixture()
	await frames(5)
	# 2. A summoned copy of the Pursuer (not the director's hunter event).
	lease(false)
	arena = await make_arena()
	var copy: Node3D = arena.director.spawn_definition(load(PURSUER_ENEMY), {"xp_reward": 0},
		arena.player.global_position + Vector3(0.0, 0.0, 12.0))
	check(copy != null and not bool(arena.bosses.is_hunter_boss(copy)), "fixture: a summoned Pursuer copy")
	if copy != null:
		copy.set_physics_process(false)
		paused = true
		copy.take_attributed_hit(float(copy.get("health")) + 1.0, DamageSource.PROJECTILE)
		paused = false
	check(int(arena.hunter_boss.victories) == 0 and not gp.is_achievement_earned(ACHIEVEMENT), "a summoned copy never counts")
	check(arena.reward_chests.model.reserved_count == 0, "and pays no hunter chest")
	# 3. The genuine hunter removed without a death (distance-style cleanup).
	var hunter: Node3D = await spawn_hunter(arena)
	check(hunter != null, "fixture: the genuine hunter")
	if hunter != null:
		hunter.get_parent().remove_child(hunter)
		hunter.queue_free()
		paused = true
		arena.advance_frame(0.05)
		paused = false
	check(not gp.is_achievement_earned(ACHIEVEMENT) and int(arena.hunter_boss.victories) == 0, "a removed hunter never unlocks")
	# 4. Forged facts.
	var run: ProgressRun = arena.progress_run
	check(not run.record_milestone(ProgressMetrics.MILESTONE_HUNTER, &"gravebound_pursuer"), "the generic milestone path refuses it")
	check(not run.record_hunter_victory(123456, &"gravebound_pursuer"), "an unknown token is refused")
	var forged: bool = gp._on_run_fact(run, ProgressRun.KIND_MILESTONE,
		{"id": ProgressMetrics.MILESTONE_HUNTER, "subject": &"gravebound_pursuer"})
	check(not forged and not gp.is_achievement_earned(ACHIEVEMENT), "a forged service-level fact is refused")
	run.record_kill(&"dune_abomination", 9001)
	run.record_scheduled_boss(9001)
	run.record_kill(&"dune_abomination", 9002)
	run.record_scheduled_boss(9002)
	run.record_kill(&"dune_abomination", 9003)
	run.record_scheduled_boss(9003)
	check(not gp.is_achievement_earned(ACHIEVEMENT), "three scheduled bosses never imply the hunter")
	paused = false
	arena.finish_run(false, &"hit")
	await frames(3)
	check(not gp.is_achievement_earned(ACHIEVEMENT) and not profile().has_unlock(UNLOCK), "a result payload cannot unlock it")
	var spoofed := ProgressRun.new(99, {"character_id": &"gunslinger", "mode": &"endless"}, Callable())
	check(not spoofed.record_hunter_victory(1, &"gravebound_pursuer"), "a detached run object cannot either")
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	check(not gp.is_achievement_earned(ACHIEVEMENT), "nothing leaked across the spoof runs")
	check(store.writes == 0 or not String(store.files.get(store.path_of(ProfileStore.Copy.PRIMARY), "")).contains(String(ACHIEVEMENT)),
		"no saved record of the achievement")


# --------------------------------------------------------------- profiles --

func _encoded(revision: int, extra_counters: Dictionary, achievements: Dictionary, unlocks: Dictionary) -> String:
	var data := ProfileData.create(ProfileOwner.local_owner())
	data.revision = revision
	for key: Variant in extra_counters:
		data.counters[key] = extra_counters[key]
	data.achievements = achievements.duplicate()
	data.unlocks = unlocks.duplicate()
	for records: Dictionary in [data.achievements, data.unlocks]:
		for key: Variant in records:
			data.grant_sequence = maxi(data.grant_sequence, int(records[key]))
	return ProfileCodec.encode(data)


func _grant_through_service() -> void:
	var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"})
	run.record_kill(&"gravebound_pursuer", 77)
	run.record_scheduled_boss(77)
	run.record_hunter_victory(77, &"gravebound_pursuer")
	run.abandon()


func _test_profiles() -> void:
	begin("profiles")
	# Old profile (written before the Gravebound Pursuer feature) with unknown future fields.
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = _encoded(4, {"runs_completed": 3, "future_metric": 7},
		{"first_run_completed": 1, "future_achievement": 2}, {"future.unlock": 3})
	gp.begin_debug_lease({"store": store})
	check(int(gp.load_status) == ProfileStore.LoadStatus.LOADED and not gp.is_achievement_earned(ACHIEVEMENT), "old profile loads")
	_grant_through_service()
	gp.flush_now()
	var text := String(store.files.get(store.path_of(ProfileStore.Copy.PRIMARY), ""))
	check(text.contains("future_metric") and text.contains("future_achievement") and text.contains("future.unlock"),
		"unknown fields survive the grant's save")
	check(text.contains(String(ACHIEVEMENT)) and text.contains(String(UNLOCK)), "and the new records are added")
	check(store.files.has(store.path_of(ProfileStore.Copy.BACKUP)), "the previous copy was rotated into the backup")
	check(profile().has_achievement(&"first_run_completed") and profile().get_counter(&"runs_completed") == 3, "nothing regressed")
	# Corrupt primary, valid backup holding the grant.
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = "{ damaged"
	store.files[store.path_of(ProfileStore.Copy.BACKUP)] = _encoded(6, {"hunter_victories": 1}, {String(ACHIEVEMENT): 1},
		{String(UNLOCK): 2})
	gp.begin_debug_lease({"store": store})
	check(int(gp.load_status) == ProfileStore.LoadStatus.RECOVERED, "a corrupt primary recovers the backup")
	check(gp.is_achievement_earned(ACHIEVEMENT) and profile().has_unlock(UNLOCK), "the restored backup keeps both")
	check(gp.is_starting_map_available(&"necropolis") and gp.is_starting_map_ready(&"necropolis"), "earned and ready")
	# Future schema: read-only, never written.
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	# CHANGED CONTRACT (Economy & Mastery Migration): the encoder writes
	# schema 2, so the fixture patches that version to a future one.
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = _encoded(3, {}, {}, {}).replace(
		"\"schema_version\": %d" % ProfileCodec.SCHEMA_VERSION, "\"schema_version\": 99")
	gp.begin_debug_lease({"store": store})
	check(bool(gp.is_read_only()), "a future-schema profile is read-only")
	_grant_through_service()
	gp.flush_now()
	check(store.writes == 0, "a read-only profile is never overwritten")
	check(gp.is_achievement_earned(ACHIEVEMENT), "the session still shows the earned grant in memory")
	# Quiet re-derivation: the metric exists but the records are missing.
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	var partial := ProfileData.create(ProfileOwner.local_owner())
	partial.revision = 2
	partial.add_to_set(ProgressMetrics.HUNTER_BOSSES_DEFEATED, &"gravebound_pursuer")
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(partial)
	gp.begin_debug_lease({"store": store, "notifications": true})
	check(gp.is_achievement_earned(ACHIEVEMENT) and profile().has_unlock(UNLOCK), "missing records are re-derived on load")
	check(store.writes == 0 and not gp.banner.announced.has(ACHIEVEMENT), "quietly: no save and no notice on load")
	var copy := profile().duplicate_profile()
	check(ProgressionRules.evaluate(copy, gp.get_catalog()).achievements.is_empty(), "evaluation is idempotent")


# ------------------------------------------------------------------- menu --

func _select(locale: String, size: Vector2i) -> Control:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(size)
	root.size = size
	gl.set_locale_now(locale)
	paused = false
	change_scene_to_file(SELECT_SCENE)
	await frames(6)
	return current_scene as Control


func _inside(control: Control) -> bool:
	return control != null and control.is_visible_in_tree() and root.get_visible_rect().grow(1.0).encloses(control.get_global_rect())


func _starting_view(map_id: StringName) -> Dictionary:
	for view: Dictionary in gp.get_starting_map_views():
		if StringName(view["id"]) == map_id:
			return view
	return {}


func _visible_text(node: Node) -> String:
	# Every VISIBLE label / button text under `node` (what the player reads).
	# Auto-translated controls store the English source in `text`: both the
	# source and its translation are collected.
	var parts := PackedStringArray()
	var raw := ""
	if node is Label and (node as Label).is_visible_in_tree():
		raw = (node as Label).text
	elif node is Button and (node as Button).is_visible_in_tree():
		raw = (node as Button).text
	if not raw.is_empty():
		parts.append(raw)
		parts.append(node.tr(raw))
	for child in node.get_children():
		var inner := _visible_text(child)
		if not inner.is_empty():
			parts.append(inner)
	return "\n".join(parts)


func _test_menu() -> void:
	begin("menu")
	# The in-development presentation is guarded with an UNREADY fixture copy
	# of the Necropolis (same rule, hint and texts); the shipped, ready
	# Necropolis is checked at the end of this section.
	lease(false, unready_catalog())
	session.selected_map_id = &"desert_dunes"
	# CHANGED CONTRACT (dedicated starting-world selection): the world is chosen
	# in MapSelection before the character selection, which now shows ONE
	# read-only summary of the CONFIRMED world ("World: Desert Dunes", the
	# WorldSummary label left of Back). It still shows no future-world unlock
	# text (the long "Necropolis: Locked. Defeat the Gravebound Pursuer ..."
	# line); that explanation lives on the MapSelection card and the Progress
	# screen. The unlock rules are unchanged and asserted on the GameProgress
	# starting-map views; the refusal label still shows only an actionable
	# reason of a refused Play.
	var removed_lines := {"en": ["Necropolis: Locked", "Defeat the Gravebound Pursuer"],
		"de": ["Nekropole: Gesperrt", "Besiege den Grabgebundenen Verfolger"],
		"pl": ["Nekropolia: zablokowane", "Pokonaj Grobowego Prześladowcę"]}
	var summary_lines := {"en": "World: Desert Dunes", "de": "Welt: Wüstendünen", "pl": "Świat: Pustynne wydmy"}
	var locked_view := _starting_view(&"necropolis")
	# The hint is a stable message key; its English text comes from en.po.
	var locked_hint := String(locked_view.get("hint", ""))
	check(not bool(locked_view.get("available", true)) and not bool(locked_view.get("startable", true))
		and locked_hint == "pursuer.defeat_gravebound_pursuer_on_desert" and LocText.is_key(locked_hint)
		and LocText.source(locked_hint).contains("Gravebound Pursuer"),
		"the Necropolis stays locked behind the Gravebound Pursuer (unlock rule and hint unchanged)")
	check(bool(_starting_view(&"desert_dunes").get("startable", false)), "the Desert Dunes stay the startable world")
	for size: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
		for locale: String in ["en", "de", "pl"]:
			var select: Control = await _select(locale, size)
			var label: Label = select.get("world_label")
			var shown := _visible_text(select)
			var absent := true
			for fragment: Variant in removed_lines[locale]:
				absent = absent and not shown.contains(String(fragment))
			check(label != null and not label.visible and String(label.text).is_empty() and absent,
				"%s %dx%d: no refusal / Necropolis unlock text in normal selection" % [locale, size.x, size.y])
			var summary: Label = select.get("world_summary")
			check(summary != null and String(summary.text) == String(summary_lines[locale]) and _inside(summary)
				and summary.focus_mode == Control.FOCUS_NONE,
				"%s %dx%d: the confirmed world is summarised once, read-only, inside the view" % [locale, size.x, size.y])
			check(_inside(select.get("play_button")) and _inside(select.get("loadout_button")),
				"%s %dx%d: Play and Loadout inside the view" % [locale, size.x, size.y])
	gl.set_locale_now("en")
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(Vector2i(1280, 720))
	root.size = Vector2i(1280, 720)
	# Earn it (through the verified service path): the unlock state changes in
	# the data; the selection screen still shows no world line.
	_grant_through_service()
	var open_view := _starting_view(&"necropolis")
	check(bool(open_view.get("available", false)) and not bool(open_view.get("ready", true))
		and not bool(open_view.get("startable", true)), "earned: the Necropolis is unlocked but still in development")
	var removed_open := {"en": "Unlocked - In development", "de": "Freigeschaltet – in Entwicklung", "pl": "odblokowane — w przygotowaniu"}
	for locale: String in ["en", "de", "pl"]:
		var select: Control = await _select(locale, Vector2i(1280, 720))
		var label: Label = select.get("world_label")
		check(label != null and not label.visible and not _visible_text(select).contains(String(removed_open[locale])),
			"%s: no 'Unlocked - In development' line in normal selection" % locale)
	gl.set_locale_now("en")
	var final_select: Control = await _select("en", Vector2i(1280, 720))
	var loadout: Button = final_select.get("loadout_button")
	var play: Button = final_select.get("play_button")
	check(loadout.get_node(loadout.focus_neighbor_bottom) == play, "controller focus order unchanged (Loadout -> Play)")
	check(Control.FOCUS_NONE == (final_select.get("world_label") as Label).focus_mode, "the status takes no focus")
	session.selected_map_id = &"necropolis"
	var refused: int = final_select.get("refused_plays")
	final_select.call("_play")
	await frames(3)
	check(current_scene == final_select and int(final_select.get("refused_plays")) == refused + 1, "Play refuses a forged Necropolis selection")
	var refusal_label := final_select.get("world_label") as Label
	check(refusal_label.visible and String(refusal_label.text).contains("still in development") and _inside(refusal_label),
		"and says why (actionable feedback stays visible)")
	session.selected_map_id = &"desert_dunes"
	# Progress screen Content row.
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	var title: Node = current_scene
	title.get("progress_button").emit_signal(&"pressed")
	await frames(3)
	var screen: Control = title.get("progress_screen")
	screen.call("_select_tab", 1)
	await frames(3)
	var ids: Array = screen.call("get_row_ids")
	var row := ids.find(UNLOCK)
	check(row >= 0 and String(screen.call("get_row_text", row)).contains("Unlocked - In development"),
		"Progress > Content: Necropolis 'Unlocked - In development'")
	check(String(screen.call("get_row_text", row)).contains("Starting world: Necropolis"), "named as a starting world")
	var achievement_ids: Array = []
	for view: Dictionary in gp.get_achievement_views():
		achievement_ids.append(view["id"])
	check(achievement_ids.has(ACHIEVEMENT), "the achievement is listed (icon slot left empty by convention)")
	# The shipped (ready) Necropolis: once earned, CharacterSelect summarises
	# it without a refusal in Endless.
	lease(false)
	_grant_through_service()
	session.selected_mode = 0
	session.selected_map_id = &"necropolis"
	var ready_select: Control = await _select("en", Vector2i(1280, 720))
	check(String((ready_select.get("world_summary") as Label).text) == "World: Necropolis"
		and not (ready_select.get("world_label") as Label).visible, "shipped: the earned Necropolis is summarised, no refusal")
	session.selected_map_id = &"desert_dunes"


# ------------------------------------------------------------------ entry --

func _test_entry() -> void:
	begin("entry")
	# Unready refusals with the UNREADY fixture copy (see unready_catalog).
	lease(false, unready_catalog())
	var runs_before: int = gp.runs_started
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	for forged: StringName in [&"necropolis", &"sunken_cistern", &"", &"not_a_world"]:
		session.selected_map_id = forged
		# Added directly under the root: _enter_tree and _ready run NOW, so the
		# refusal is observed synchronously (the scene then leaves by itself).
		var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
		root.add_child(arena)
		check(bool(arena.get("entry_refused")) and arena.get("progress_run") == null and arena.get("flow") == null
			and not bool((arena.get("game_ui") as CanvasLayer).visible),
			"selection '%s': the arena refuses to compose a run (no flow, no record, no UI)" % forged)
		await frames(4)
		check(current_scene != null and current_scene.scene_file_path == TITLE_SCENE and current_scene.get("entry_notice") != null,
			"'%s': the title explains the refusal; no fallback world was launched" % forged)
		if forged == &"necropolis":
			var notice: Label = current_scene.get("entry_notice")
			# The notice stores the stable key; the auto-translated Label shows
			# the English sentence (the suite runs these entries in English).
			check(notice != null and String(notice.text) == "pursuer.this_world_is_still_in"
				and LocText.source(String(notice.text)).contains("in development")
				and notice.can_auto_translate() and notice.tr(notice.text).contains("in development"),
				"the Necropolis refusal says 'in development'")
		if is_instance_valid(arena):
			arena.queue_free()
		await frames(2)
	check(int(gp.runs_started) == runs_before, "no run (and no progress record) was started")
	# The earned-but-unready world is refused too.
	_grant_through_service()
	check(gp.is_starting_map_available(&"necropolis") and not bool(gp.check_run_entry(&"necropolis").ok),
		"fixture: an earned but unready world is still refused at run entry")
	lease(false)
	session.selected_map_id = &"desert_dunes"
	var dunes: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	change_scene_to_node(dunes)
	await frames(6)
	check(not bool(dunes.get("entry_refused")) and dunes.get("progress_run") != null and dunes.map.id == &"desert_dunes",
		"the Desert Dunes still starts normally")
	check(String(dunes.progress_run.starting_map_id) == "desert_dunes", "with its own starting map fact")
