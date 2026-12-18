extends SceneTree

# ---------------------------------------------------------------------------
# REWARD PRESENTATION - PERMANENT UNLOCK NOTICES through the REAL grant path:
# the genuine Gravebound Pursuer defeat in the real (non-fixture) Endless
# arena (kill pipeline -> ProgressRun -> GameProgress), MemoryProfileStore
# leases only.
#
#   genuine    one kill grants (immediately, before any reveal) "The Hunter
#              Becomes the Hunted" and the Necropolis; CHANGED CONTRACT (skill
#              trees): the Gunslinger's first regular boss victory
#              no longer gifts Sun Lance, so no ULTIMATE UNLOCKED notice
#              exists; the profile is WRITTEN before any Continue; the reveal
#              shows WORLD UNLOCKED / NECROPOLIS with IN DEVELOPMENT, "Unlocked for
#              a future update.", the reason and the bundled achievement
#              strip (its achieved art) -- each once, no banner duplicate;
#              the unrelated "Abomination Slain" stays a compact banner;
#              nothing is equipped; a language switch re-renders without
#              replaying; the hunter chest is its own BOSS REWARD summary;
#              duplicates, RESULT and a relaunch are quiet; the world stays
#              unstartable. This section leases an UNREADY fixture copy of
#              the Necropolis (tests/support/unready_world_fixture.gd).
#   restart    a second genuine hunter kill with the earned profile is quiet
#   quiet      notifications off (default lease), a debug-fixture (tainted)
#              run and loading an earned profile present nothing
#   fallback   a death in the SAME frame as the grant: RESULT, the notices go
#              to the compact banner, the grants stay saved
#   overflow   a full reveal queue refuses the notice and GameProgress uses
#              the legacy banner announcements (nothing lost)
#   compact    an unrelated achievement from a real enemy death stays the
#              compact, non-modal banner and keeps the HUD geometry contract
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/reward_presentation_unlocks.gd
# Prints "SECTION <name> checks=N" and "REWARD PRESENTATION UNLOCKS checks=N
# failures=M sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const Fixture := preload("res://tests/support/reward_reveal_fixture.gd")
const Notices := preload("res://scripts/rewards/reward_notice_model.gd")
const UnreadyWorld := preload("res://tests/support/unready_world_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const DEBUG_ARENA_SCENE := "res://scenes/debug/debug_arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ACHIEVEMENT := &"hunter_becomes_hunted"
const UNLOCK := &"starting_map.necropolis"
const ULTIMATE := &"ultimate.sun_lance"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_MUTATION := 7
const FLOW_REVEAL := 11
const SECTION_MINIMUMS := {
	"genuine": 44, "restart": 6, "quiet": 10, "fallback": 8, "overflow": 6, "compact": 7,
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
	await _test_quiet()
	await _test_fallback()
	await _test_overflow()
	await _test_compact()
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
	print("REWARD PRESENTATION UNLOCKS checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func lease(notifications: bool, catalog: ProgressionCatalog = null) -> void:
	# `catalog` replaces the shipped catalog (the unready-world fixture).
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	var options := {"store": store, "notifications": notifications}
	if catalog != null:
		options["catalog"] = catalog
	gp.begin_debug_lease(options)


func relet(notifications: bool = true) -> void:
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store, "notifications": notifications})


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
	# The real hunter slot (the PURE clock fast-forwarded past the 600 boss).
	arena.bosses.schedule.next_event_time = 1200.0
	arena.elapsed_time = 899.95
	arena.advance_frame(0.1)
	if not bool(arena.bosses.is_hunter_event_active()):
		return null
	arena.bosses.advance(10.0, arena.elapsed_time)
	await frames(2)
	return arena.bosses.get_boss()


func kill(boss: Node3D) -> void:
	boss.take_attributed_hit(float(boss.get("health")) + 1.0, DamageSource.PROJECTILE)


func profile() -> ProfileData:
	return gp.get_profile()


func queue_keys(arena: Node) -> PackedStringArray:
	return (arena.reward_reveal.queue as Object).call("keys")


func announced() -> Dictionary:
	return gp.banner.announced


func banner_queued(id: StringName) -> bool:
	for entry: Dictionary in gp.banner.queue:
		if StringName(entry.get("id", &"")) == id:
			return true
	return false


func view_text(arena: Node) -> String:
	return String(arena.reward_reveal.view.call("rendered_text"))


func resolve_modals(arena: Node) -> void:
	for attempt in range(60):
		var state := int(arena.flow_state)
		if state == FLOW_PLAYING or state == FLOW_RESULT:
			return
		if state == FLOW_REVEAL:
			Fixture.settle(arena)
		elif state == FLOW_UPGRADE and not (arena.level_ups.current_offer as Array).is_empty():
			arena.level_ups.choose(arena.level_ups.current_offer[0])
		elif state == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
		await frames(2)


# ---------------------------------------------------------------- genuine --

func _test_genuine() -> void:
	begin("genuine")
	# The IN DEVELOPMENT reveal is guarded with an UNREADY fixture copy of the
	# Necropolis (same rule, name and reason); the shipped one is ready.
	lease(true, UnreadyWorld.catalog_with_unready(load("res://data/progression/progression_catalog.tres") as ProgressionCatalog))
	var arena: Node = await make_arena()
	var reveal: Object = arena.reward_reveal
	var loadout_before: StringName = session.get_ultimate(0)
	check(not arena.progress_run.is_tainted() and bool(gp.has_notice_presenter()), "an eligible run with a registered presenter")
	var boss: Node3D = await spawn_hunter(arena)
	check(boss != null and bool(arena.bosses.is_hunter_boss(boss)), "the genuine hunter spawned through the director")
	if boss == null:
		return
	paused = true
	var writes_before := store.writes
	var routed_before: int = gp.rich_notices_routed
	kill(boss)
	check(int(arena.hunter_boss.victories) == 1, "the real death reached the hunter controller")
	check(gp.is_achievement_earned(ACHIEVEMENT) and profile().has_unlock(UNLOCK), "achievement + Necropolis granted IMMEDIATELY")
	check(not profile().has_unlock(ULTIMATE) and not bool(gp.is_ultimate_unlocked(&"sun_lance")),
		"CHANGED CONTRACT: the first regular boss victory no longer gifts Sun Lance")
	check(int(arena.flow_state) == FLOW_PLAYING, "no modal inside the kill (safe boundary later)")
	check(queue_keys(arena) == PackedStringArray(["unlock:" + String(UNLOCK)]),
		"one rich notice queued: the world (no Ultimate notice)")
	check(int(gp.rich_notices_routed) == routed_before + 1, "routed to the rich presenter, not the banner")
	check(not announced().has(ACHIEVEMENT) and not announced().has(UNLOCK) and not announced().has(ULTIMATE),
		"no compact banner for anything the reveal will show")
	check(announced().has(&"abomination_slain"), "the unrelated scheduled-boss achievement stays a compact banner")
	await frames(2)
	check(store.writes > writes_before, "the profile was WRITTEN at the end of that frame (before any reveal or Continue)")
	var saved := String(store.files.get(store.path_of(ProfileStore.Copy.PRIMARY), ""))
	check(saved.contains(String(ACHIEVEMENT)) and saved.contains(String(UNLOCK)) and not saved.contains(String(ULTIMATE)),
		"the saved profile holds both grants and no Ultimate record")
	check(int(arena.flow_state) == FLOW_PLAYING, "still PLAYING while paused by the fixture")
	# The next frame start opens the reveal.
	ga.reset_stats()
	arena.advance_frame(0.016)
	check(int(arena.flow_state) == FLOW_REVEAL, "the next safe frame start entered REVEAL")
	await frames(2)
	var text := view_text(arena)
	check(String(reveal.current.get("kind", "")) == "world" and not text.contains("ULTIMATE UNLOCKED"),
		"first and only: the world (no ULTIMATE UNLOCKED notice any more)")
	check(StringName(arena.ultimates.loadout) == &"" and session.get_ultimate(0) == loadout_before, "nothing was equipped")
	check(int(ga.sfx_counts.get(&"reward_unlock", 0)) == 1, "one unlock stinger")
	check(not bool(gp.banner.is_showing()) and not (gp.banner.get_occupied_rect() as Rect2).has_area(),
		"an unrelated compact banner is suspended while the real rich reveal owns the screen")
	check(not text.contains("Play"), "no play action")
	check(text.contains("WORLD UNLOCKED") and text.contains("NECROPOLIS"), "WORLD UNLOCKED - NECROPOLIS")
	check(text.contains("IN DEVELOPMENT") and text.contains("Unlocked for a future update."), "IN DEVELOPMENT, for a future update")
	check(text.contains("The Gravebound Pursuer has fallen."), "the reason")
	check(text.contains("Achievement earned: The Hunter Becomes the Hunted"), "the bundled related achievement strip")
	for banned in ["Play", "Start", "Travel"]:
		check(not text.contains(banned), "no play/entry action: " + banned)
	var view: Object = reveal.view
	var related_icon: Object = view.get("related_icon")
	var hunter_definition: AchievementDefinition = gp.get_catalog().get_achievement(&"hunter_becomes_hunted")
	check((view.get("related_row") as Control).visible and bool(related_icon.call("has_artwork"))
		and hunter_definition != null and hunter_definition.achieved_icon != null
		and (related_icon as Control).custom_minimum_size.x > 30.0,
		"the related strip shows the earned achievement's ACHIEVED art in its reserved slot")
	check(not bool((view.get("hero") as Object).call("has_artwork")), "the hero slot is empty (no generated art)")
	check(int(ga.sfx_counts.get(&"reward_unlock", 0)) == 1, "one stinger for the one notice")
	# Language switch: re-render, never replay.
	var presents: int = view.present_count
	var stingers: int = int(ga.sfx_counts.get(&"reward_unlock", 0))
	gl.set_locale_now("de")
	await frames(1)
	text = view_text(arena)
	check(text.contains("WELT FREIGESCHALTET") and text.contains("NEKROPOLE") and text.contains("IN ENTWICKLUNG"), "German re-render")
	gl.set_locale_now("pl")
	await frames(1)
	text = view_text(arena)
	check(text.contains("ODBLOKOWANO ŚWIAT") and text.contains("NEKROPOLIA"), "Polish re-render")
	gl.set_locale_now("en")
	await frames(1)
	check(int(view.present_count) == presents and int(ga.sfx_counts.get(&"reward_unlock", 0)) == stingers
		and int(view.refresh_count) >= 3, "a language switch re-renders the same notice (no replay, no cue)")
	check(announced().has(ACHIEVEMENT) and announced().has(UNLOCK) and not announced().has(ULTIMATE),
		"shown notices count as announced (per-session dedupe); no Ultimate notice exists")
	check(not banner_queued(ACHIEVEMENT) and not banner_queued(UNLOCK) and not banner_queued(ULTIMATE),
		"no legacy banner duplicate was queued")
	reveal.call("resolve_current")
	await frames(1)
	check(int(arena.flow_state) == FLOW_PLAYING, "Continue -> PLAYING")
	# Duplicates are quiet.
	var routed: int = gp.rich_notices_routed
	check(not arena.progress_run.record_hunter_victory(boss.get_instance_id(), &"gravebound_pursuer"), "a second fact is refused")
	arena.on_enemy_defeated(boss)
	check(int(gp.rich_notices_routed) == routed and bool((reveal.queue as Object).call("is_empty")), "no second notice")
	# Unready guard intact.
	check(not bool(gp.check_run_entry(&"necropolis").ok), "the Necropolis still cannot be started")
	var necro: Dictionary = {}
	for map_view: Dictionary in gp.get_starting_map_views():
		if StringName(map_view["id"]) == &"necropolis":
			necro = map_view
	check(bool(necro.get("available", false)) and not bool(necro.get("startable", true)), "earned but not startable")
	# The hunter chest: its own boss reward summary, paid once.
	for step in range(12):
		if arena.reward_chests.reserved_points().size() > 0:
			break
		arena.reward_chests.advance(0.016)
	var points: Array = arena.reward_chests.reserved_points()
	check(not points.is_empty(), "the hunter chest was placed")
	if not points.is_empty():
		arena.player.global_position = (points[0] as Vector3) + Vector3(0.0, 0.0, 1.2)
		root.gui_release_focus()
		var level_before: int = arena.run_state.level
		check(arena.reward_chests.try_open() and int(arena.flow_state) == FLOW_REVEAL, "the hunter chest enters REVEAL")
		reveal.call("open_modal")
		text = String(reveal.last_text)
		check(text.contains("BOSS REWARD") and text.contains("+1 Level") and text.contains("Cure"), "its actual level + Cure")
		check(int(arena.run_state.level) == level_before + 1, "paid once")
		Fixture.settle(arena)
		await resolve_modals(arena)
		check(not arena.reward_chests.try_open() and int(arena.run_state.level) == level_before + 1, "never again")
	# RESULT adds nothing.
	paused = false
	var committed: int = gp.milestones_committed
	arena.finish_run(false, &"hit")
	await frames(3)
	check(int(gp.milestones_committed) == committed and int(gp.rich_notices_routed) == routed, "RESULT re-grants and re-presents nothing")
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	relet()
	check(gp.is_achievement_earned(ACHIEVEMENT) and profile().has_unlock(UNLOCK) and not profile().has_unlock(ULTIMATE),
		"relaunch: every grant survived (no Ultimate record)")
	check(announced().is_empty() and not bool(gp.banner.is_showing()), "relaunch: no notice of any kind on load")


# ---------------------------------------------------------------- restart --

func _test_restart() -> void:
	begin("restart")
	var arena: Node = await make_arena()
	var reveal: Object = arena.reward_reveal
	var routed: int = gp.rich_notices_routed
	var boss: Node3D = await spawn_hunter(arena)
	check(boss != null, "the hunter rises again in a new run")
	if boss != null:
		paused = true
		kill(boss)
		arena.advance_frame(0.016)
		paused = false
	await frames(2)
	check(int(gp.rich_notices_routed) == routed and bool((reveal.queue as Object).call("is_empty")), "no notice for old grants")
	check(int(reveal.notices_presented) == 0 and int(arena.flow_state) != FLOW_REVEAL, "nothing is presented")
	check(not announced().has(ACHIEVEMENT) and not banner_queued(UNLOCK), "no banner either")
	check(int(arena.hunter_boss.victories) == 1, "the run's own chest/fact once")
	check(profile().get_counter(ProgressMetrics.HUNTER_VICTORIES) == 2, "the aggregate counter grows")
	await resolve_modals(arena)
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(4)


# ------------------------------------------------------------------ quiet --

func _test_quiet() -> void:
	begin("quiet")
	# 1. Notifications off (the default test lease): grants, no notice at all.
	lease(false)
	var arena: Node = await make_arena()
	var boss: Node3D = await spawn_hunter(arena)
	check(boss != null, "hunter spawned")
	if boss != null:
		paused = true
		kill(boss)
		check(profile().has_unlock(UNLOCK) and not profile().has_unlock(ULTIMATE), "the grant is recorded (no Ultimate gift)")
		check(bool((arena.reward_reveal.queue as Object).call("is_empty")) and announced().is_empty(), "no notice (ineligible)")
		arena.advance_frame(0.016)
		check(int(arena.flow_state) == FLOW_PLAYING, "no reveal opens")
		paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	# 2. Loading an earned profile (startup): nothing drains into a popup.
	relet(true)
	var loaded: Node = await make_arena()
	paused = true
	loaded.advance_frame(0.016)
	check(int(loaded.flow_state) == FLOW_PLAYING and bool((loaded.reward_reveal.queue as Object).call("is_empty")),
		"an earned profile presents nothing at startup")
	check(announced().is_empty(), "and announces nothing")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	# 3. A debug-fixture run is tainted: no grant, no notice.
	lease(true)
	var debug_arena: Node = await make_arena(DEBUG_ARENA_SCENE)
	check(debug_arena.progress_run.is_tainted(), "the debug fixture run is tainted")
	var debug_boss: Node3D = await spawn_hunter(debug_arena)
	if debug_boss != null:
		paused = true
		kill(debug_boss)
		paused = false
	await frames(2)
	check(not profile().has_unlock(UNLOCK) and not profile().has_unlock(ULTIMATE), "a tainted run grants nothing")
	check(bool((debug_arena.reward_reveal.queue as Object).call("is_empty")) and announced().is_empty(), "and presents nothing")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	check(not bool(gp.has_notice_presenter()), "no presenter outside a run")


# --------------------------------------------------------------- fallback --

func _test_fallback() -> void:
	begin("fallback")
	lease(true)
	var arena: Node = await make_arena()
	var boss: Node3D = await spawn_hunter(arena)
	check(boss != null, "hunter spawned")
	if boss == null:
		return
	paused = true
	kill(boss)
	check(queue_keys(arena).size() == 1, "the notice waits for a safe boundary")
	# A fatal outcome in the SAME frame, before any safe boundary.
	arena.finish_run(false, &"hit")
	check(int(arena.flow_state) == FLOW_RESULT, "RESULT wins the frame")
	check(int(arena.reward_reveal.notices_presented) == 0 and bool((arena.reward_reveal.queue as Object).call("is_empty")),
		"no reveal over the result; the queue was handed back")
	check(announced().has(ACHIEVEMENT) and announced().has(UNLOCK) and not announced().has(ULTIMATE),
		"the compact banner announces them instead (exact legacy notices)")
	check(int(gp.notices_released) >= 1, "counted as released")
	paused = false
	await frames(3)
	check(int(arena.results_shown) == 1, "the result is shown once")
	check(String(store.files.get(store.path_of(ProfileStore.Copy.PRIMARY), "")).contains(String(UNLOCK)),
		"the earned unlock is saved")
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	relet()
	check(profile().has_unlock(UNLOCK) and not profile().has_unlock(ULTIMATE), "nothing was lost (and no Ultimate was gifted)")


# --------------------------------------------------------------- overflow --

func _test_overflow() -> void:
	begin("overflow")
	lease(true)
	var arena: Node = await make_arena()
	var reveal: Object = arena.reward_reveal
	var catalog: ProgressionCatalog = gp.get_catalog()
	var boss: Node3D = await spawn_hunter(arena)
	check(boss != null, "hunter spawned")
	if boss == null:
		return
	paused = true
	var filled := 0
	for ultimate_id: StringName in [&"crossfire", &"dragon_breath", &"titan_scythe", &"last_harvest"]:
		var notice: Dictionary = (Notices.build({}, [ultimate_id], catalog).notices as Array)[0]
		if bool(reveal.call("offer_notice", notice)):
			filled += 1
	check(filled == 4, "four notices fill the permanent bound")
	kill(boss)
	check(profile().has_unlock(UNLOCK), "the grant itself is unaffected")
	check(queue_keys(arena).size() == 4 and not queue_keys(arena).has("unlock:" + String(UNLOCK)), "the full queue refused the new notice")
	check(announced().has(ACHIEVEMENT) and announced().has(UNLOCK) and not announced().has(ULTIMATE),
		"GameProgress announced the legacy banner instead (nothing lost; no Ultimate gift)")
	arena.advance_frame(0.016)
	await resolve_modals(arena)
	check(int(reveal.notices_presented) == 4, "the queued four were presented one by one")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(4)


# ---------------------------------------------------------------- compact --

func _test_compact() -> void:
	begin("compact")
	lease(true)
	profile().add_counter(ProgressMetrics.BURROWING_SCORPIONS_DEFEATED, 24)
	var arena: Node = await make_arena()
	var enemy: Node = arena.director.spawn_definition(load("res://data/enemies/burrowing_scorpion.tres"), {},
		arena.player.global_position + Vector3(0, 0, -8))
	check(enemy != null, "a real scorpion")
	if enemy == null:
		return
	enemy.set_physics_process(false)
	enemy.take_hit(float(enemy.health) + 1.0)
	check(gp.is_achievement_earned(&"burrowing_scorpions_defeated_25"), "the achievement was earned")
	check(bool((arena.reward_reveal.queue as Object).call("is_empty")), "an ordinary achievement is never a modal notice")
	paused = true
	arena.advance_frame(0.016)
	check(int(arena.flow_state) == FLOW_PLAYING, "the run continues (non-blocking)")
	paused = false
	await frames(3)
	check(bool(gp.banner.is_showing()) and String(gp.banner.get_text()).contains("Achievement earned"), "the compact banner shows")
	var area: Rect2 = gp.banner.get_occupied_rect()
	check(area.has_area(), "the banner reports its occupied rect (HUD geometry contract)")
	check(arena.hud.get("_achievement_banner") == gp.banner, "the HUD still follows the same banner")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
