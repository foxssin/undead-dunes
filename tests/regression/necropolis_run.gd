extends SceneTree

# ---------------------------------------------------------------------------
# NECROPOLIS RUN: the REAL arena (scenes/run/arena.tscn) serving the second
# starting world through its existing run-entry gate, MemoryProfileStore
# leases only.
#
#   entry       locked (fresh profile): world_locked, nothing composed;
#               earned: Endless, Survive 5 Min and Survive 15 Min accepted
#               and ROUTED to the Necropolis map (their own progress modes);
#               an arena whose `map` is assigned (pinned) to the Desert
#               refuses the Necropolis (world_not_served); an UNREADY
#               fixture copy is refused
#   world       home area necropolis (bounded, authored scene loaded), the
#               player starts at (0, 20), no travel / portal, no oasis, no
#               Desert Insight (sites, chest offers, card, Saint summon): the
#               director's one optional event is the world's own Forgotten
#               King, no surface
#               encounter in its area (Caravan, Runner ring, Cistern trial),
#               no hunter or finale slot in Endless, only its own sites (the
#               Cursed Sarcophagus, Soul Altar, Catacombs entrance and the
#               Forgotten King's royal tombs), the Necropolis spawn mix
#               (no sand burrowers), the Catacombs registered as a reachable
#               area of this run only (no portal) and
#               the necropolis world cue with the gravekeeper boss cue
#   physics     the player body: floor under the start, an island and a wall
#               stop its motion, the central lane lets it through
#   spawns      bounded arrivals stay inside the walls and off every solid
#               footprint, also beside an island; a safe rescue point
#   combat      a Walker killed through its own damage path counts once
#   boss        a regular Endless boss (the Gravekeeper, never the Dune
#               Abomination) warns and emerges inside the walls and off the
#               islands; its genuine kill counts and reserves a chest
#   timed       Survive 5 Min: no optional summon or Insight line, no world
#               site is bound; the timeline exists, the Gravekeeper finale
#               (unescalated) rises at 5:00 inside the room and its kill
#               secures the victory; the result names the Gravekeeper
#   survival15  Survive 15 Min: the list timeline, the Gravekeeper midboss I at
#               300 s and its escalated midboss II at 600 s (one chest each),
#               no win before 15:00, the REGULAR finale (escalated stage-3
#               Gravekeeper, never the hunter) rises at 900 s inside the room; only its
#               genuine kill secures the victory with ONE timed_finale chest;
#               no hunter chest, fact, toast, HUD or result text; the
#               survival15 victory is committed, never a hunter victory
#   retry       a lost regular finale re-arms (no hunter status or toast),
#               the retry raises a new one, exhausted attempts end the run
#               visibly without victory (finale_unavailable)
#   restart     Restart reloads the arena into the Necropolis again, also in
#               Survive 15 Min with a fresh plan and regular finale
#   desert      regression: the Desert Dunes keep their unbounded surface,
#               start, travel, Insight, hunter, music and empty footprints,
#               the Thirsting Saint as their optional boss with its own
#               reward profile, and their Survive 15 Min finale stays the
#               Pursuer
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/necropolis_run.gd
# Prints "SECTION <name> checks=N" and "NECROPOLIS RUN checks=N failures=M
# sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const RunEntryPolicy := preload("res://scripts/progression/unlocks/run_entry_policy.gd")
const UnreadyWorld := preload("res://tests/support/unready_world_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const CATALOG_PATH := "res://data/progression/progression_catalog.tres"
const WALKER := "res://data/enemies/walker.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const FLOW_PLAYING := 0
const ROOM := Rect2(-48, -43, 96, 86)
# The Necropolis world's own encounters (MapDefinition.encounters).
const NECROPOLIS_SITES := ["CursedSarcophagus", "SoulAltar", "Catacombs", "ForgottenKing"]
const SECTION_MINIMUMS := {
	"entry": 9, "world": 17, "physics": 4, "spawns": 4, "combat": 2, "boss": 6, "timed": 7, "survival15": 18,
	"retry": 6, "restart": 6, "desert": 14,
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
	var saved := {"mode": int(session.selected_mode), "character": int(session.selected_character), "map": session.selected_map_id}
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	await _test_entry()
	await _test_world()
	await _test_timed()
	await _test_survival15()
	await _test_retry()
	await _test_restart()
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
	print("NECROPOLIS RUN checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func lease(earned: bool, catalog: ProgressionCatalog = null) -> void:
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	var options := {"store": store}
	if catalog != null:
		options["catalog"] = catalog
	gp.begin_debug_lease(options)
	if earned:
		# The verified service path (as the Gravebound Pursuer suites do).
		var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"})
		run.record_kill(&"gravebound_pursuer", 61)
		run.record_scheduled_boss(61)
		run.record_hunter_victory(61, &"gravebound_pursuer")
		run.abandon()


func refused_arena(map_id: StringName, mode: int, pinned: MapDefinition = null) -> Node:
	# Added directly under the root: _enter_tree / _ready run NOW.
	paused = false
	session.selected_character = 0
	session.selected_mode = mode
	session.selected_map_id = map_id
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	if pinned != null:
		arena.set("map", pinned)
	root.add_child(arena)
	return arena


func drop(arena: Node) -> void:
	await frames(4)
	if is_instance_valid(arena):
		arena.queue_free()
	await frames(2)


func new_arena(map_id: StringName, mode: int = 0) -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = mode
	session.selected_map_id = map_id
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 5151)
	change_scene_to_node(arena)
	await frames(6)
	if is_instance_valid(arena) and arena.get("director") != null and not bool(arena.get("entry_refused")):
		arena.director.spawning_enabled = false
		arena.run_state.immunity_remaining = 1.0e6
	root.gui_release_focus()
	return arena


func steps(arena: Node, seconds: float, step: float = 0.1) -> void:
	for index in range(roundi(seconds / step)):
		if int(arena.flow_state) != FLOW_PLAYING:
			return
		arena.advance_frame(step)


func emerge(enemy: Node) -> void:
	enemy.set_physics_process(false)
	for step in range(16):
		if bool(enemy.call("can_take_damage")):
			return
		enemy.call("_physics_process", 0.5)


func kill(enemy: Node) -> void:
	if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return
	emerge(enemy)
	enemy.call("take_hit", float(enemy.get("health")) + 1.0)


func due_boss(arena: Node, at_time: float) -> Node3D:
	# The real frame starts the event due at `at_time`, then the director
	# completes its warning. Leaves the tree paused (only explicit calls run).
	paused = true
	arena.elapsed_time = at_time - 0.05
	arena.run_state.immunity_remaining = 1.0e6
	arena.advance_frame(0.1)
	if not bool(arena.bosses.is_event_active()):
		return null
	arena.bosses.advance(10.0, arena.elapsed_time)
	return arena.bosses.get_boss()


func count_prefix(arena: Node, prefix: String) -> int:
	var count := 0
	for record: Dictionary in arena.reward_chests.model.records():
		if String(record.get("key", "")).begins_with(prefix):
			count += 1
	return count


func profile() -> ProfileData:
	return gp.get_profile()


func placeable(arena: Node, point: Vector3, margin: float) -> bool:
	return AreaBounds.is_placeable(ROOM, arena.areas.get_blocked_zones(), point, margin)


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


# ------------------------------------------------------------------ entry --

func _test_entry() -> void:
	begin("entry")
	lease(false)
	await to_title()
	var locked := refused_arena(&"necropolis", 0)
	check(bool(locked.get("entry_refused")) and StringName(locked.get("entry_refusal")) == RunEntryPolicy.LOCKED
		and locked.get("flow") == null, "fresh profile: the locked Necropolis is refused (world_locked), nothing composed")
	await drop(locked)
	check(current_scene != null and current_scene.scene_file_path == TITLE_SCENE, "the title explains the refusal")
	lease(true)
	var pinned := refused_arena(&"necropolis", 0, load("res://data/maps/desert_dunes.tres") as MapDefinition)
	check(bool(pinned.get("entry_refused")) and StringName(pinned.get("entry_refusal")) == RunEntryPolicy.MISMATCH
		and bool(pinned.get("map_pinned")), "an arena pinned to the Desert refuses the Necropolis (world_not_served)")
	var no_records: bool = pinned.get("progress_run") == null
	await drop(pinned)
	lease(true, UnreadyWorld.catalog_with_unready(load(CATALOG_PATH) as ProgressionCatalog))
	var unready := refused_arena(&"necropolis", 0)
	check(bool(unready.get("entry_refused")) and StringName(unready.get("entry_refusal")) == RunEntryPolicy.UNREADY,
		"fixture: an earned but unready world is refused (world_in_development)")
	check(no_records and unready.get("progress_run") == null, "no refused arena opened a run record")
	await drop(unready)
	lease(true)
	var arena: Node = await new_arena(&"necropolis", 0)
	check(not bool(arena.entry_refused) and arena.map.id == &"necropolis" and not bool(arena.map_pinned),
		"earned, Endless: the real arena is routed to the Necropolis map")
	check(arena.progress_run != null and arena.progress_run.starting_map_id == &"necropolis", "with its own starting-map fact")
	# Every mode chosen on the title is accepted and routed the same way.
	for timed: Array in [[1, &"survival"], [2, &"survival15"]]:
		arena = await new_arena(&"necropolis", int(timed[0]))
		check(not bool(arena.entry_refused) and arena.map.id == &"necropolis" and arena.progress_run != null
			and arena.progress_run.mode == StringName(timed[1]) and arena.progress_run.starting_map_id == &"necropolis",
			"earned, mode %d: accepted, routed to the Necropolis, progress mode %s" % [int(timed[0]), timed[1]])
	await to_title()


# ------------------------------------------------------------------ world --

func _test_world() -> void:
	begin("world")
	lease(true)
	var arena: Node = await new_arena(&"necropolis", 0)
	paused = true
	check(arena.areas.get_current_id() == &"necropolis" and arena.areas.is_bounded() and arena.areas.get_bounds() == ROOM,
		"the bounded Necropolis home area")
	var visual: Node = arena.areas.current_visual
	check(visual != null and visual.scene_file_path == "res://scenes/areas/necropolis_area.tscn" and not bool(arena.areas.used_fallback_floor)
		and int(arena.areas.area_root_child_count()) == 1, "the authored scene is loaded (no fallback floor)")
	var feet: Vector3 = arena.player.global_position
	check(Vector2(feet.x, feet.z).is_equal_approx(Vector2(0, 20)), "the player starts in the graveyard at (0, 20): %s" % feet)
	check(not arena.areas.is_travel_enabled() and arena.areas.get_portal_point() == null, "no quicksand portal, no Cistern travel")
	var catacombs_area: AreaDefinition = arena.areas.get_definition(&"catacombs")
	check(catacombs_area != null and catacombs_area.bounded and not catacombs_area.portal_fixed
		and catacombs_area.portal_target == &"" and not arena.areas.model.has_portal(&"catacombs"),
		"the Catacombs are a registered area of this run, reached only by scripted travel (no portal)")
	check(not arena.areas.is_oasis_allowed(), "no oasis")
	check(not bool(arena.discovery.events_enabled) and not bool(arena.reward_chests.insight_offers_enabled),
		"no Desert Insight sites or chest Insight offers")
	var optional_def: BossDefinition = arena.bosses.optional_boss
	check(bool(arena.bosses.optional_events_enabled) and optional_def != null and optional_def.id == &"forgotten_king"
		and optional_def.music_cue == &"gravekeeper" and bool(arena.world_insight_encounters)
		and StringName(arena.optional_boss.level_source) == &"forgotten_king_chest" and not bool(arena.optional_boss.reports_milestone),
		"the one optional event is the world's Forgotten King (never the Saint), with its own chest profile and no milestone")
	check((arena.player.upgrades.excluded_stats as PackedStringArray).has("insight_rank"), "no Insight (Dune Sight) card")
	var surface_bound := false
	var own_sites := 0
	for encounter in arena.encounters:
		if NECROPOLIS_SITES.has(String(encounter.name)):
			own_sites += 1 if bool(encounter.is_in_bound_area()) else 0
		else:
			surface_bound = surface_bound or bool(encounter.is_in_bound_area())
	check(not surface_bound, "no Caravan, Runner ring or Cistern trial belongs to this area")
	check(own_sites == NECROPOLIS_SITES.size(),
		"the world's own Cursed Sarcophagus, Soul Altar, Catacombs entrance and royal tombs are bound here")
	check(int(arena.bosses.hunter_status) == 0 and not bool(arena.bosses.is_finale_substitute())
		and not bool(arena.bosses.schedule.is_hunter_enabled()), "Endless: neither the hunter nor a finale slot outside the Desert Dunes")
	var director_map: MapDefinition = arena.director.model.map
	var ids := {}
	for stage in director_map.spawn_stages:
		for enemy in stage.enemies:
			ids[enemy.id] = true
	check(director_map.id == &"necropolis" and ids.has(&"walker") and ids.has(&"runner") and ids.has(&"tank")
		and not ids.has(&"burrowing_scorpion") and not ids.has(&"jackal") and not ids.has(&"carrion_vulture"), "Necropolis excludes desert fauna")
	check(ga.get_current_music_cue() == &"necropolis" and arena.bosses.regular_boss_music_cue == &"gravekeeper",
		"the Necropolis world cue plays and the regular boss carries the Gravekeeper cue")
	check(arena.bosses.boss.id == &"gravekeeper" and arena.bosses.boss.enemy.id == &"gravekeeper"
		and String(arena.bosses.get_event_display_name()) == "gravekeeper.gravekeeper_caps"
		and LocText.is_key("gravekeeper.gravekeeper_caps") and LocText.source("gravekeeper.gravekeeper_caps") == "THE GRAVEKEEPER",
		"the director's regular boss is the world's Gravekeeper (selected before configure)")
	check((arena.director.area_blocked as Array).size() == 48 and (arena.bosses.placement_blocked as Array).size() == 48,
		"spawns and boss points know the 48 solid footprints")
	arena.advance_frame(0.1)
	check(int(arena.flow_state) == FLOW_PLAYING and arena.areas.get_portal_point() == null, "a PLAYING frame places no portal")
	for index in range(12):
		arena.areas.advance(10.0)
	check(arena.areas.get_portal_point() == null and not bool(arena.areas.model.discovered),
		"no quicksand discovery after 120 s in the home area")
	paused = false
	await _test_physics(arena)
	await _test_spawns(arena)
	await _test_combat(arena)
	await _test_boss(arena)
	await to_title()


func _test_physics(arena: Node) -> void:
	begin("physics")
	await physics_frame
	await physics_frame
	var body: CharacterBody3D = arena.player
	var start := Transform3D(Basis.IDENTITY, Vector3(0, 0.05, 20))
	check(body.test_move(start, Vector3(0, -1, 0)), "the floor carries the player at the start")
	check(body.test_move(Transform3D(Basis.IDENTITY, Vector3(-6.5, 0.05, 0)), Vector3(-4, 0, 0)), "the west island stops the player")
	check(body.test_move(Transform3D(Basis.IDENTITY, Vector3(0, 0.05, 40)), Vector3(0, 0, 5)), "the south wall stops the player")
	check(not body.test_move(Transform3D(Basis.IDENTITY, Vector3(0, 0.6, 15)), Vector3(0, 0, -30)), "the central lane is open")


func _test_spawns(arena: Node) -> void:
	begin("spawns")
	var walker: EnemyDefinition = load(WALKER)
	var inside := true
	var clear := true
	var spawned := 0
	for anchor: Vector3 in [Vector3(0, 0.05, 20), Vector3(-6.0, 0.05, 0), Vector3(-15, 0.05, 14), Vector3(40, 0.05, -38)]:
		arena.player.global_position = anchor
		for index in range(8):
			var enemy: Node3D = arena.director.spawn_definition(walker)
			if enemy == null:
				continue
			spawned += 1
			inside = inside and AreaBounds.contains(ROOM, enemy.global_position, 1.0)
			clear = clear and AreaBounds.is_clear(arena.areas.get_blocked_zones(), enemy.global_position, 1.0)
		arena.combat.clear_transient_actors(null)
		await frames(1)
	check(spawned > 0, "bounded arrivals were placed (%d)" % spawned)
	check(inside, "every arrival stands inside the walls")
	check(clear, "no arrival stands on an island, grave, stele or beacon")
	var rescue: Vector3 = arena.areas.find_safe_point_near(Vector3(-15, 0, 0), 4.0)
	check(placeable(arena, rescue, 1.0), "a rescue point near an island lands on open floor")
	arena.player.global_position = Vector3(0, 0.05, 20)


func _test_combat(arena: Node) -> void:
	begin("combat")
	paused = true
	var before := int(arena.kill_count)
	var walker: Node3D = arena.director.spawn_definition(load(WALKER) as EnemyDefinition, {}, Vector3(0, 0.05, 27))
	check(walker != null, "a Walker stands on the central lane")
	kill(walker)
	arena.advance_frame(0.05)
	check(int(arena.kill_count) == before + 1, "its genuine kill counts once")
	paused = false
	await frames(2)


func _test_boss(arena: Node) -> void:
	begin("boss")
	paused = true
	arena.combat.clear_transient_actors(null)
	arena.player.global_position = Vector3(-15, 0.05, 13.5)
	var due: float = arena.bosses.schedule.next_event_time
	arena.elapsed_time = maxf(0.0, due - 0.05)
	arena.advance_frame(0.1)
	check(bool(arena.bosses.is_event_active()), "the regular Endless boss event starts at its slot (%.0f s)" % due)
	var warning: Vector3 = arena.bosses.warning_point
	check(placeable(arena, warning, 1.0), "its warning point lies inside the walls and off the islands: %s" % warning)
	steps(arena, 4.0)
	var boss: Node3D = arena.bosses.get_boss()
	check(boss != null and placeable(arena, boss.global_position, 1.0), "the boss emerges on open floor")
	check(boss != null and boss.definition.id == &"gravekeeper" and not bool(boss.call(&"pixel_identity_ok"))
		and not bool(arena.bosses.is_hunter_boss(boss)), "it is the Gravekeeper: no Abomination identity, never the hunter")
	var kills := int(arena.boss_kills)
	if boss != null:
		kill(boss)
	arena.advance_frame(0.05)
	check(int(arena.boss_kills) == kills + 1, "its genuine kill counts")
	check(int(arena.reward_chests.model.reserved_count) >= 1, "and reserves its reward chest")
	paused = false


# ------------------------------------------------------------------ timed --

func _test_timed() -> void:
	begin("timed")
	lease(true)
	var arena: Node = await new_arena(&"necropolis", 1)
	check(not bool(arena.entry_refused) and arena.map.id == &"necropolis" and bool(arena.is_survival)
		and arena.timed_events != null and not bool(arena.bosses.is_finale_substitute()),
		"Survive 5 Min runs in the Necropolis with its timeline and its own unplanned finale")
	check(not bool(arena.bosses.optional_events_enabled) and not bool(arena.world_insight_encounters)
		and arena.encounters.is_empty() and arena.get_node_or_null("Encounters/ForgottenKing") == null,
		"timed: no optional summon, no Insight encounter, no royal tomb")
	paused = true
	arena.elapsed_time = 299.0
	arena.advance_frame(0.5)
	arena.advance_frame(0.6)
	check(bool(arena.bosses.is_event_active()), "5:00: the finale warning starts")
	check(placeable(arena, arena.bosses.warning_point, 1.0), "the finale warning lies inside the walls and off the islands")
	steps(arena, 3.5)
	var boss: Node3D = arena.bosses.get_boss()
	check(boss != null and boss.definition.id == &"gravekeeper" and not bool(boss.call(&"is_escalated")),
		"the unescalated Gravekeeper finale rises")
	if boss != null:
		kill(boss)
	check(bool(arena.victory_secured), "its genuine kill secures the victory (winnable finale)")
	check(StringName(arena.get_result_details().get("regular_boss", &"")) == &"gravekeeper",
		"the result details name the Gravekeeper as the world's regular boss")
	paused = false
	await to_title()


# ------------------------------------------------------------- survival15 --

func _test_survival15() -> void:
	begin("survival15")
	lease(true)
	var hunter_victories := profile().get_counter(ProgressMetrics.HUNTER_VICTORIES)
	var arena: Node = await new_arena(&"necropolis", 2)
	var bosses: Node3D = arena.bosses
	check(not bool(arena.entry_refused) and arena.map.id == &"necropolis" and bool(arena.is_survival)
		and is_equal_approx(float(arena.survival_duration), 900.0) and arena.timed_events != null
		and arena.progress_run.mode == &"survival15", "Survive 15 Min runs in the Necropolis with its 15-minute timeline")
	check(bool(bosses.is_finale_substitute()) and bool(bosses.schedule.hunter_is_finale)
		and is_equal_approx(float(bosses.schedule.hunter_due_time), 900.0) and int(bosses.hunter_status) == 0,
		"the finale slot is armed for 900 s with the regular boss; the hunter stays disabled")
	check(bosses.schedule.midbosses.size() == 2 and is_equal_approx(float(bosses.schedule.midbosses[0].time), 300.0)
		and is_equal_approx(float(bosses.schedule.midbosses[1].time), 600.0), "both planned midbosses (300 s, 600 s)")
	check(String(arena.hud.mode_label.text) == "SURVIVE 15 MIN + SLAY THE BOSS"
		and String(bosses.get_finale_display_name()) == String(bosses.boss.display_name),
		"the objective and the 14:30 announcement name the regular boss, never the Pursuer")
	var first := due_boss(arena, 300.0)
	check(first != null and int(first.get("stage")) == 1 and bool(bosses.is_midboss_event_active())
		and not bool(bosses.is_finale_event_active()) and placeable(arena, first.global_position, 1.0)
		and first.definition.id == &"gravekeeper",
		"300 s: the Gravekeeper midboss I rises inside the walls, off the islands")
	kill(first)
	check(int(arena.boss_kills) == 1 and count_prefix(arena, "boss:") == 1 and not bool(arena.victory_secured),
		"its kill reserves ONE midboss chest; the run continues")
	paused = false
	await frames(1)
	var second := due_boss(arena, 600.0)
	check(second != null and int(second.get("stage")) == 2 and bool(second.call(&"is_escalated"))
		and second.definition.id == &"gravekeeper" and not bool(second.get("escalation_active")),
		"600 s: midboss II, the escalated Gravekeeper (never the Abomination's escalation)")
	kill(second)
	check(int(arena.boss_kills) == 2 and count_prefix(arena, "boss:") == 2
		and bosses.schedule.midboss_state(1) == BossSchedule.PlanState.DEFEATED, "its own chest; both midbosses defeated")
	arena.elapsed_time = 899.0
	arena.advance_frame(0.5)
	check(not bool(arena.is_victory_due()) and not bool(bosses.is_survival_finale_settled()) and not bool(arena.victory_secured),
		"two dead midbosses before 15:00 never win")
	paused = false
	await frames(1)
	var finale := due_boss(arena, 900.0)
	check(finale != null and finale.definition.id == &"gravekeeper" and int(finale.get("stage")) == 3
		and bool(finale.call(&"is_escalated")) and not bool(bosses.is_hunter_boss(finale)), "900 s: the regular finale boss rises (escalated stage 3), never the hunter")
	if finale == null:
		paused = false
		await to_title()
		return
	check(bool(bosses.is_finale_event_active()) and not bool(bosses.is_midboss_event_active())
		and placeable(arena, finale.global_position, 1.0), "the finale event runs inside the walls, off the islands")
	var hud: Dictionary = bosses.get_hud_state(arena.elapsed_time)
	check(not bool(hud.hunter) and not bool(hud.finale_hunter) and not bool(hud.hunter_pending) and bool(hud.planned_finale),
		"the HUD shows a planned finale, never hunter UI")
	check(not bool(arena.is_victory_due()) and not bool(arena.victory_secured), "a living finale is no victory")
	var token := finale.get_instance_id()
	kill(finale)
	check(bool(arena.victory_secured) and int(arena.flow.state) == RunFlow.State.SECURED,
		"only the genuine finale kill secures the victory (winnable regular finale)")
	var record: Dictionary = arena.reward_chests.model.get_record(int(arena.finale_chest_id))
	check(int(arena.finale_chest_id) > 0 and String(record.get("key", "")).begins_with("timed_finale:")
		and count_prefix(arena, "timed_finale:") == 1 and count_prefix(arena, "boss:") == 2,
		"ONE finale chest; no extra midboss chest for the finale")
	check(count_prefix(arena, "hunter:") == 0 and int(arena.hunter_boss.chest_id) == 0 and int(arena.hunter_boss.victories) == 0
		and int(arena.hunter_boss.finale_facts) == 0 and int(arena.hunter_boss.toasts_shown) == 0,
		"no hunter chest, fact, victory or toast")
	# The tree stays paused, so the dead body has not been freed yet; guard anyway.
	var body_valid := is_instance_valid(finale)
	if body_valid:
		arena.on_enemy_defeated(finale)
	check(body_valid and int(arena.boss_kills) == 3 and count_prefix(arena, "timed_finale:") == 1, "a replayed death changes nothing")
	check(not bool(arena.get_result_details().get("finale_hunter", true)), "the result never claims the Pursuer")
	paused = false
	await frames(2)
	check(arena.progress_run.state == ProgressRun.State.FINISHED and profile().get_counter(ProgressMetrics.SURVIVAL15_VICTORIES) == 1
		and gp.is_achievement_earned(&"survival15_victory"), "progression: the Survive 15 Min victory is committed")
	var hunter_milestone := false
	for key: Variant in (arena.progress_run.milestones as Dictionary).keys():
		hunter_milestone = hunter_milestone or String(key).begins_with(String(ProgressMetrics.MILESTONE_HUNTER))
	check(not hunter_milestone and profile().get_counter(ProgressMetrics.HUNTER_VICTORIES) == hunter_victories
		and not arena.progress_run.record_hunter_victory(token, &"gravebound_pursuer"), "never a hunter victory or milestone")
	await to_title()


# ------------------------------------------------------------------ retry --

func _test_retry() -> void:
	begin("retry")
	lease(true)
	var arena: Node = await new_arena(&"necropolis", 2)
	var bosses: Node3D = arena.bosses
	paused = true
	bosses.schedule.update_plan(2000.0)
	bosses.schedule.hunter_max_attempts = 2
	paused = false
	check(bosses.schedule.midbosses_skipped == 2, "fixture: both midbosses skipped by the clock jump")
	var finale := due_boss(arena, 900.0)
	check(finale != null and bool(bosses.is_finale_event_active()), "the regular finale rises")
	if finale == null:
		paused = false
		await to_title()
		return
	# A removed (never killed) finale: a loss, never a defeat.
	var first_id := finale.get_instance_id()
	arena.enemies.remove_child(finale)
	finale.queue_free()
	arena.advance_frame(0.1)
	check(bosses.schedule.hunter_state == BossSchedule.HunterState.WAITING and int(bosses.schedule.hunter_losses) == 1
		and not bool(arena.victory_secured) and int(arena.flow_state) == FLOW_PLAYING, "a lost finale re-arms; no victory")
	check(int(bosses.hunter_status) == 0 and int(arena.hunter_boss.toasts_shown) == 0, "no hunter status or toast for the retry")
	var again := due_boss(arena, float(bosses.schedule.hunter_retry_at))
	check(again != null and again.get_instance_id() != first_id and int(again.get("stage")) == 3,
		"the retry raises a new regular finale")
	if again != null:
		arena.enemies.remove_child(again)
		again.queue_free()
	arena.advance_frame(0.1)
	paused = false
	await frames(3)
	check(bool(bosses.is_finale_failed()) and StringName(arena.defeat_cause) == &"finale_unavailable"
		and not bool(arena._result_victory) and not bool(arena.victory_secured),
		"attempts exhausted: a visible technical end without victory")
	await to_title()


# ---------------------------------------------------------------- restart --

func _test_restart() -> void:
	begin("restart")
	lease(true)
	var arena: Node = await new_arena(&"necropolis", 0)
	var first_id := arena.get_instance_id()
	arena.call("toggle_pause")
	await frames(2)
	arena.call("leave_paused_run", true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != null and fresh.get_instance_id() != first_id and fresh.scene_file_path == ARENA_SCENE, "Restart builds a new arena")
	check(not bool(fresh.get("entry_refused")) and (fresh.get("map") as MapDefinition).id == &"necropolis", "still the Necropolis")
	check(fresh.areas.get_current_id() == &"necropolis" and fresh.elapsed_time < 1.0, "a fresh run in the Necropolis area")
	var feet: Vector3 = fresh.player.global_position
	check(absf(feet.x) < 1.0 and absf(feet.z - 20.0) < 1.0, "from the graveyard start again")
	var s15: Node = await new_arena(&"necropolis", 2)
	var s15_id := s15.get_instance_id()
	s15.call("toggle_pause")
	await frames(2)
	s15.call("leave_paused_run", true)
	await frames(8)
	var again: Node = current_scene
	check(again != null and again.get_instance_id() != s15_id and not bool(again.get("entry_refused"))
		and (again.get("map") as MapDefinition).id == &"necropolis" and int(session.selected_mode) == 2 and bool(again.get("is_survival")),
		"Restart keeps the Necropolis in Survive 15 Min")
	check(bool(again.bosses.is_finale_substitute()) and again.bosses.schedule.midbosses.size() == 2
		and int(again.bosses.hunter_status) == 0 and float(again.elapsed_time) < 1.0, "a fresh plan with the regular finale again")
	await to_title()


# ----------------------------------------------------------------- desert --

func _test_desert() -> void:
	begin("desert")
	lease(true)
	var arena: Node = await new_arena(&"desert_dunes", 0)
	check(not bool(arena.entry_refused) and arena.map.id == &"desert_dunes", "the Desert Dunes still start")
	check(arena.areas.get_current_id() == &"surface" and not arena.areas.is_bounded(), "on the endless surface")
	check(arena.home_area == null and Vector2(arena.player.global_position.x, arena.player.global_position.z).is_zero_approx(),
		"from the scene start (0, 0)")
	check(arena.areas.is_travel_enabled() and arena.areas.is_oasis_allowed(), "quicksand travel and oases stay on")
	check(bool(arena.discovery.events_enabled) and not (arena.player.upgrades.excluded_stats as PackedStringArray).has("insight_rank"),
		"Insight stays on")
	check(int(arena.bosses.hunter_status) != 0, "the hunter is armed on the Desert Dunes")
	var saint: BossDefinition = arena.bosses.optional_boss
	check(saint != null and saint.id == &"thirsting_saint" and StringName(arena.optional_boss.level_source) == &"saint_chest"
		and bool(arena.optional_boss.reports_milestone) and bool(arena.optional_boss.status_toasts)
		and not bool(arena.world_insight_encounters), "the Desert keeps the Saint and its unchanged reward profile")
	check(arena.areas.get_blocked_zones().is_empty() and (arena.director.area_blocked as Array).is_empty(),
		"no blocked footprints: unchanged desert placement")
	check(arena.areas.get_definition(&"catacombs") == null, "the Desert run never registers the Catacombs")
	check(ga.get_current_music_cue() == &"desert_combat", "the desert music")
	var surface_bound := false
	var foreign_sites := 0
	for encounter in arena.encounters:
		surface_bound = surface_bound or bool(encounter.is_in_bound_area())
		foreign_sites += 1 if NECROPOLIS_SITES.has(String(encounter.name)) else 0
	check(surface_bound, "the surface encounters stay bound to the Desert")
	check(foreign_sites == 0 and arena.get_node("Encounters").get_child_count() == 3,
		"no Necropolis site joins the Desert Dunes (its three authored encounters only)")
	var desert15: Node = await new_arena(&"desert_dunes", 2)
	check(not bool(desert15.entry_refused) and bool(desert15.bosses.schedule.hunter_is_finale)
		and not bool(desert15.bosses.is_finale_substitute()) and int(desert15.bosses.hunter_status) != 0
		and not bool(desert15.bosses.apply_regular_finale(&"desert_dunes")), "Survive 15 Min on the Desert: the Pursuer stays the finale")
	check(String(desert15.hud.mode_label.text) == "SURVIVE 15 MIN + SLAY THE PURSUER"
		and String(desert15.bosses.get_finale_display_name()) == String(desert15.bosses.get_hunter_display_name()),
		"with its Pursuer objective and announcement")
	check(desert15.bosses.boss.id == &"dune_abomination" and desert15.bosses.boss.enemy.id == &"dune_abomination",
		"the Desert's regular boss stays the Dune Abomination")
	await to_title()
