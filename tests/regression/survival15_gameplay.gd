extends SceneTree

# ---------------------------------------------------------------------------
# SURVIVAL 15 - REAL ARENA (Survive 15 Min mode): Survive 15 Min in the REAL
# (non-fixture) arena through the ONE kill pipeline, plus the unchanged
# Survive 5 Min and Endless contracts. All four persistence leases come first;
# every progress lease uses a MemoryProfileStore (the real profile is never
# touched); the real input/locale/audio/profile files are compared by
# SHA-256 at the end. Autoloads are found at runtime.
#
# Clock note: like the existing boss suites, sections place the PURE active
# clock right before a boundary (elapsed_time = t - 0.05) and then drive real
# Arena.advance_frame / BossDirector / TimedEventController steps; every
# kill is a real Enemy.take_attributed_hit death through the Arena's kill
# pipeline. These are functional contract checks, NOT balance or load
# measurements (none are claimed).
#
#   composition  mode 2 arena: policy, 900 s, x1 pacing, list timeline, no
#                optional events/encounters/travel, one Cure slot, the
#                Pursuer armed as FINALE, HUD objective EN
#   midbosses    300 normal Abomination (role stage 1) and 600 escalated one
#                (role stage 2, Grave Quake); each chest: 1 level + earned
#                Cure, NO Insight; two dead midbosses + 900 s never win
#   finale       900: the Pursuer; its genuine kill SECURES first, ONE finale
#                chest (Cure, no level, no hunter chest), the hunter
#                achievement + Necropolis SAVED at the end of that frame
#                before any reveal, survival15_victory, no Survive 5 Min /
#                Endless metric, duplicates refused, one result commit
#   spoof        a lost (removed) finale, a tainted run, a midboss kill and
#                forged facts never unlock; Survive 5 Min never arms the hunter
#   timeline     Runner ring I with a FULL reservation (18, released after
#                emission); a full arena skips it visibly; a Vulture wave
#                deferred behind a midboss + 15 s; a live guardian cohort
#                holds the midboss start and its clear gives the finale relief
#   compat       Survive 5 Min (300 s, x2, legacy ids, Abomination finale,
#                finale chest Cure only) and Endless (hunter slot 900, boss
#                chest level + Insight provenance) unchanged
#   characters   all three characters x NoUltimate / both Ultimates: frozen
#                loadout, plan, finale armed, a genuine midboss kill reserves
#                the midboss chest
#   presentation every new/changed text has a real DE and PL translation with
#                its placeholders; the title lists the appended mode (ids 0/1
#                unchanged, focusable, preselected); character select states
#                the goal; per DE/PL at 640x480 the HUD objective and a real
#                technical "finale unavailable" end (no victory, no unlock)
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/survival15_gameplay.gd
# Prints "SECTION <name> checks=N" and "SURVIVAL15 GAMEPLAY checks=N
# failures=M sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const Characters := preload("res://scripts/characters/character_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const RevealFixture := preload("res://tests/support/reward_reveal_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const MODE_SURVIVAL_15 := 2
const HUNTER_ACHIEVEMENT := &"hunter_becomes_hunted"
const OWN_ACHIEVEMENT := &"survival15_victory"
const UNLOCK := &"starting_map.necropolis"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
# Every player-facing source text the mode added or changed (EN source).
# Stable message key -> independent English text (the en.po msgstr).
const NEW_STRINGS := {
	"pursuer.survive_15_min": "Survive 15 Min",
	"pursuer.survive_15_min_slay_pursuer": "SURVIVE 15 MIN + SLAY THE PURSUER",
	"pursuer.choose_weapon_survive_fifteen_minutes":
		"Choose a weapon. Survive fifteen minutes of timed events and two Abominations, then slay the Gravebound Pursuer at 15:00.",
	"pursuer.midboss_fight_finale_waits_for": "MIDBOSS FIGHT - the finale waits for it",
	"pursuer.boss_could_not_rise_no": "{boss} could not rise. No reward.",
	"pursuer.boss_sank_back_into_sand": "{boss} sank back into the sand. No reward.",
	"pursuer.boss_is_coming_for_you_at": "{boss} is coming for you at {time}.",
	"pursuer.boss_arrives_at_time": "{boss} arrives at {time}",
	"pursuer.runner_ring_could_not_form": "The Runner ring could not form safely. It was skipped.",
	"pursuer.timed_event_was_skipped_to": "A timed event was skipped to keep the boss fight fair.",
	"pursuer.you_survived_fifteen_minutes_and": "You survived fifteen minutes and slew the Gravebound Pursuer!",
	"pursuer.you_survived_fifteen_minutes_and_slew": "You survived fifteen minutes and slew the Gravebound Pursuer, still infected!",
	"pursuer.run_ended": "RUN ENDED",
	"pursuer.finale_could_not_begin_run": "The finale could not begin. The run ended without a victory.",
	"pursuer.grave_survivor": "Grave Survivor",
	"pursuer.win_survive_15_min_run": "Win a Survive 15 Min run: survive 15:00 and slay the finale boss.",
	"pursuer.defeat_gravebound_pursuer_on_desert": "Defeat the Gravebound Pursuer on the Desert Dunes in Endless or Survive 15 Min.",
}
const SECTION_MINIMUMS := {
	"composition": 20, "midbosses": 19, "finale": 34, "spoof": 16, "timeline": 26, "compat": 20, "characters": 30,
	"presentation": 50,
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
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	await _test_composition()
	await _test_midbosses()
	await _test_finale()
	await _test_spoof()
	await _test_timeline()
	await _test_compat()
	await _test_characters()
	await _test_presentation()
	paused = false
	_window(Vector2i(1280, 720))
	session.selected_map_id = &"desert_dunes"
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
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
	print("SURVIVAL15 GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func lease(notifications: bool = true) -> void:
	# A fresh, isolated memory store (nested inside the suite's outer lease).
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store, "notifications": notifications})


func profile() -> ProfileData:
	return gp.get_profile()


func unlock_ultimate(ultimate_id: StringName) -> void:
	var data: ProfileData = gp.get_profile()
	var character_id := Catalog.character_of(ultimate_id)
	if Catalog.unlock_rule(ultimate_id) == Catalog.UNLOCK_BOSS:
		# CHANGED CONTRACT (skill trees): the boss bridge is retired; an explicit
		# recorded grant fixture stands for an owned first option.
		data.grant_unlock(Catalog.unlock_id(ultimate_id))
	else:
		data.grant_unlock(Catalog.unlock_id(Catalog.for_character(character_id)[1]))


func make_arena(mode: int, character: int = 0, ultimate_id: StringName = &"") -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = mode
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(character, ultimate_id)
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 1515)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	return arena


func spawn_due_boss(arena: Node, at_time: float) -> Node3D:
	# Places the active clock just before `at_time`, lets the real frame start
	# the due event, then completes its warning through the director.
	var bosses: Node3D = arena.bosses
	paused = true
	arena.elapsed_time = at_time - 0.05
	arena.run_state.immunity_remaining = 1.0e6
	arena.advance_frame(0.1)
	if not bool(bosses.is_event_active()):
		paused = false
		return null
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	paused = false
	return bosses.get_boss()


func kill(enemy: Node3D) -> void:
	if is_instance_valid(enemy):
		enemy.take_attributed_hit(float(enemy.get("health")) + 1.0, DamageSource.PROJECTILE)


func chest_with_prefix(arena: Node, prefix: String) -> Dictionary:
	for record: Dictionary in arena.reward_chests.model.records():
		if String(record.get("key", "")).begins_with(prefix):
			return record
	return {}


func count_prefix(arena: Node, prefix: String) -> int:
	var count := 0
	for record: Dictionary in arena.reward_chests.model.records():
		if String(record.get("key", "")).begins_with(prefix):
			count += 1
	return count


func insight_of(arena: Node, chest_id: int) -> bool:
	for entry: Variant in arena.reward_chests.model.provenance_of(chest_id):
		if entry is Dictionary and bool((entry as Dictionary).get("insight", false)):
			return true
	return false


func open_only_chest(arena: Node) -> int:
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


func step_frames(arena: Node, count: int, delta: float = 0.1) -> void:
	for index in range(count):
		arena.run_state.immunity_remaining = 1.0e6
		arena.advance_frame(delta)


# ------------------------------------------------------------ composition --

func _test_composition() -> void:
	begin("composition")
	lease(false)
	var arena: Node = await make_arena(MODE_SURVIVAL_15)
	var policy: RunModePolicy = arena.mode_policy
	check(policy.mode == MODE_SURVIVAL_15 and policy.is_survival_15() and not policy.is_survival(), "the appended mode 2")
	check(bool(arena.is_survival) and is_equal_approx(float(arena.survival_duration), 900.0), "a timed 15-minute run")
	check(is_equal_approx(float(arena.director.model.pacing_scale), 1.0), "director pacing x1 (real active time)")
	check(arena.timed_events != null and bool(arena.timed_events.model.list_mode), "the shared timeline owner runs the list")
	check(arena.timed_events.model.events.size() == 7, "seven authored events")
	check(is_equal_approx(float(arena.timed_events.model.finale_time), 900.0), "the timeline ends at the 900 s finale")
	check(arena.encounters.is_empty(), "no authored encounter (no Caravan, no Endless ring, no Cistern trial)")
	check(not bool(arena.areas.is_travel_enabled()), "no travel (no Cistern / quicksand)")
	check(not bool(arena.oasis.events_enabled) and not bool(arena.discovery.events_enabled), "no Oasis, no Insight sites")
	check(not bool(arena.reward_chests.insight_offers_enabled), "no Insight offers")
	check(arena.run_state.get_capacity() == 1, "ONE Cure slot (the second stays Cistern-exclusive)")
	var schedule: BossSchedule = arena.bosses.schedule
	check(schedule.plan_mode and schedule.midbosses.size() == 2, "the midboss plan")
	check(schedule.hunter_is_finale and schedule.hunter_state == BossSchedule.HunterState.WAITING, "the Pursuer armed as FINALE")
	check(is_equal_approx(schedule.hunter_due_time, 900.0) and schedule.hunter_reserved_slot < 0.0, "due at 15:00")
	check(arena.progress_run.mode == &"survival15" and not arena.progress_run.is_tainted(), "progress mode survival15, eligible")
	arena.refresh_hud()
	check(String(arena.hud.mode_label.text) == "SURVIVE 15 MIN + SLAY THE PURSUER", "the HUD objective")
	var state: Dictionary = arena.bosses.get_hud_state(10.0)
	check(bool(state.get("finale_hunter", false)) and not bool(state.get("midboss", true)), "HUD state flags")
	check(arena.director.max_enemies == 240, "the shared 240 cap")
	check(int(arena.flow.state) == RunFlow.State.PLAYING and int(arena.results_shown) == 0, "playing")
	check(String(arena.interaction_block_reason()) == "hud.not_available_in_this_mode"
		and LocText.source(String(arena.interaction_block_reason())) == "Not available in this mode.", "optional interactions refused")
	paused = false


# -------------------------------------------------------------- midbosses --

func _test_midbosses() -> void:
	begin("midbosses")
	lease(false)
	var arena: Node = await make_arena(MODE_SURVIVAL_15)
	var first: Node3D = await spawn_due_boss(arena, 300.0)
	check(first != null and not bool(arena.bosses.is_hunter_boss(first)), "300 s: a regular midboss spawned")
	if first == null:
		return
	check(int(first.get("stage")) == 1 and not bool(first.call(&"is_escalated")), "midboss I: the normal Dune Abomination")
	check(bool(arena.bosses.is_midboss_event_active()) and not bool(arena.bosses.is_finale_event_active()),
		"a midboss is never the finale")
	var level_before: int = arena.run_state.level
	paused = true
	kill(first)
	check(bool(first.get("is_dead")) and int(arena.boss_kills) == 1, "a genuine kill through the pipeline")
	var chest := chest_with_prefix(arena, "boss:")
	check(not chest.is_empty() and StringName(chest.get("source", &"")) == &"scheduled_boss", "ONE real midboss chest")
	var owed: Dictionary = arena.reward_chests.model.reward_of(int(chest.get("id", 0)))
	check(int(owed.get("levels", 0)) == 1 and int(owed.get("cures", 0)) == 1, "1 level + the earned Cure")
	check(not bool(owed.get("cure_slot", false)), "never a Cure slot")
	check(not insight_of(arena, int(chest.get("id", 0))), "no Insight eligibility")
	check(arena.run_state.level == level_before, "the kill itself pays nothing")
	check(not bool(arena.victory_secured) and int(arena.flow.state) == RunFlow.State.PLAYING, "no victory: the run continues")
	check(not gp.is_achievement_earned(HUNTER_ACHIEVEMENT) and not profile().has_unlock(UNLOCK), "a midboss never unlocks")
	paused = false
	var second: Node3D = await spawn_due_boss(arena, 600.0)
	check(second != null and int(second.get("stage")) == 2, "600 s: midboss II (role stage 2)")
	if second == null:
		return
	check(bool(second.call(&"is_escalated")), "the ESCALATED Abomination (Grave Quake, moderate tempo)")
	check((second.call(&"owned_hazard_ids") as Array).has(&"abomination_quake"), "it owns its Grave Quake bands")
	paused = true
	kill(second)
	check(int(arena.boss_kills) == 2 and count_prefix(arena, "boss:") == 2, "second midboss chest")
	check(arena.bosses.schedule.midboss_state(1) == BossSchedule.PlanState.DEFEATED, "plan: both defeated")
	arena.elapsed_time = 899.0
	arena.advance_frame(0.5)
	check(not bool(arena.is_victory_due()) and not bool(arena.bosses.is_survival_finale_settled()),
		"two dead midbosses at 899.5 s: no victory")
	arena.elapsed_time = 905.0
	check(not bool(arena._check_survival_victory()), "905 s without the finale kill: still no victory (no timer win)")
	check(not bool(arena.victory_secured) and int(arena.flow.state) == RunFlow.State.PLAYING, "OVERTIME continues")
	paused = false


# ----------------------------------------------------------------- finale --

func _test_finale() -> void:
	begin("finale")
	lease(true)
	var arena: Node = await make_arena(MODE_SURVIVAL_15)
	paused = true
	arena.bosses.schedule.update_plan(2000.0)
	paused = false
	check(arena.bosses.schedule.midbosses_skipped == 2, "fixture: both midbosses skipped by the clock jump")
	var boss: Node3D = await spawn_due_boss(arena, 900.0)
	check(boss != null and bool(arena.bosses.is_hunter_boss(boss)), "900 s: the Gravebound Pursuer finale spawned")
	if boss == null:
		return
	check(bool(arena.bosses.is_finale_event_active()), "the finale event is active")
	check(not bool(arena.is_victory_due()), "a living finale is no victory")
	paused = true
	var writes_before := store.writes
	var results_before: int = gp.results_committed
	var cures_before: int = arena.run_state.cures
	var level_before: int = arena.run_state.level
	var token := boss.get_instance_id()
	kill(boss)
	check(bool(boss.get("is_dead")) and int(arena.hunter_boss.victories) == 1, "the genuine finale death was accepted once")
	check(bool(arena.victory_secured) and bool(arena.flow.secured), "the victory is SECURED before any modal or reward")
	check(int(arena.flow.state) == RunFlow.State.SECURED, "RunFlow SECURED")
	check(int(arena.finale_chest_id) > 0, "the finale chest was reserved")
	var record: Dictionary = arena.reward_chests.model.get_record(int(arena.finale_chest_id))
	check(String(record.get("key", "")).begins_with("timed_finale:") and StringName(record.get("source", &"")) == &"timed_finale",
		"ONE finale chest (the Survive 5 Min key scheme)")
	var owed: Dictionary = arena.reward_chests.model.reward_of(int(arena.finale_chest_id))
	check(int(owed.get("cures", 0)) == 1 and int(owed.get("levels", 0)) == 0, "the earned Cure, NO bonus level")
	check(count_prefix(arena, "hunter:") == 0 and int(arena.hunter_boss.chest_id) == 0, "no special hunter chest")
	check(int(arena.reward_chests.model.reserved_count) == 1, "exactly one chest in the whole finale")
	check(int(arena.hunter_boss.finale_facts) == 1, "the verified fact was emitted once")
	check(gp.is_achievement_earned(HUNTER_ACHIEVEMENT) and profile().has_unlock(UNLOCK),
		"the existing hunter achievement + Necropolis unlock granted at once")
	check(int(arena.flow.state) != RevealFixture.REVEAL, "no reveal inside the finale frame")
	await frames(2)
	check(store.writes > writes_before, "SAVED at the end of that frame (before the reveal opened)")
	var saved_text := String(store.files.get(store.path_of(ProfileStore.Copy.PRIMARY), ""))
	check(saved_text.contains(String(HUNTER_ACHIEVEMENT)) and saved_text.contains(String(UNLOCK)), "the saved profile holds both")
	check(gp.results_committed == results_before + 1, "the run result committed ONCE (end of the finale frame)")
	check(arena.progress_run.state == ProgressRun.State.FINISHED, "the run record is finished")
	check(gp.is_achievement_earned(OWN_ACHIEVEMENT), "survival15_victory earned")
	check(profile().get_counter(ProgressMetrics.SURVIVAL15_VICTORIES) == 1, "its own victory counter")
	check(not gp.is_achievement_earned(&"survival_victory") and profile().get_counter(ProgressMetrics.SURVIVAL_VICTORIES) == 0,
		"no Survive 5 Min victory")
	check(profile().get_best(ProgressMetrics.ENDLESS_BEST_SECONDS) == 0, "no Endless best time")
	check(profile().get_counter(ProgressMetrics.HUNTER_VICTORIES) == 1, "one hunter victory")
	var map := load("res://data/maps/necropolis.tres") as MapDefinition
	check(map != null and map.content_ready and bool(gp.check_run_entry(&"necropolis").ok),
		"the unlocked Necropolis is playable in every mode (its Survive 15 Min finale is the regular boss)")
	# Duplicates.
	var committed: int = gp.milestones_committed
	# The tree stays paused, so the dead body has not been freed yet; guard anyway.
	var body_valid := is_instance_valid(boss)
	if body_valid:
		arena.on_enemy_defeated(boss)
	check(body_valid and int(arena.kill_count) == 1 and int(arena.reward_chests.model.reserved_count) == 1,
		"a replayed death changes nothing")
	check(body_valid and not bool(arena.hunter_boss.accept_finale(boss)) and not bool(arena.hunter_boss.commit_finale_fact()),
		"a second controller call is refused")
	check(not arena.progress_run.record_hunter_victory(token, &"gravebound_pursuer")
		and gp.milestones_committed == committed, "a second progression fact is refused")
	check(arena.run_state.level == level_before and arena.run_state.cures == cures_before, "the kill itself paid nothing")
	paused = false
	# The saved world/Ultimate notices own REVEAL before chest interaction.
	# Resolve those through the production Continue path before approaching.
	var unlock_reveals := 0
	for notice_step in range(20):
		if RevealFixture.is_revealing(arena):
			unlock_reveals += RevealFixture.settle(arena)
		await frames(1)
		if int(arena.flow.state) == RunFlow.State.SECURED:
			break
	check(unlock_reveals > 0, "saved permanent unlock notices resolved before the chest")
	var opened: int = await open_only_chest(arena)
	check(opened > 0, "the finale chest opens through the real interaction")
	check(arena.run_state.cures == cures_before + 1, "exactly one Cure from the finale")
	check(not bool(arena.reward_chests.try_open()), "the chest never pays again")
	var revealed := 0
	for step in range(900):
		if int(arena.results_shown) > 0:
			break
		if RevealFixture.is_revealing(arena):
			revealed += RevealFixture.settle(arena)
		elif int(arena.flow.state) == RunFlow.State.UPGRADE and not arena.level_ups.current_offer.is_empty():
			# The real choice path (the secured shard sweep pays genuine XP).
			arena.level_ups.choose(arena.level_ups.current_offer[0])
		elif int(arena.flow.state) == RunFlow.State.MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
		await process_frame
	check(revealed >= 1, "the reveal(s) opened AFTER the save (Necropolis notice and/or chest summary)")
	check(int(arena.results_shown) == 1 and bool(arena._result_victory), "one victory RESULT")
	check(gp.results_committed == results_before + 1, "the RESULT entry committed nothing again")
	check(arena.run_state.level >= level_before, "the run kept its legitimately earned level")
	paused = false


# ------------------------------------------------------------------ spoof --

func _test_spoof() -> void:
	begin("spoof")
	lease(true)
	var arena: Node = await make_arena(MODE_SURVIVAL_15)
	paused = true
	arena.bosses.schedule.update_plan(2000.0)
	paused = false
	var boss: Node3D = await spawn_due_boss(arena, 900.0)
	check(boss != null, "a finale spawned")
	if boss == null:
		return
	paused = true
	# A removed (never killed) finale: a loss, never a defeat.
	arena.enemies.remove_child(boss)
	boss.queue_free()
	arena.advance_frame(0.1)
	check(int(arena.hunter_boss.victories) == 0 and int(arena.bosses.hunter_losses) == 1, "a removed finale is a loss")
	check(arena.bosses.schedule.hunter_state == BossSchedule.HunterState.WAITING, "re-armed for a new warning")
	check(not gp.is_achievement_earned(HUNTER_ACHIEVEMENT) and not profile().has_unlock(UNLOCK), "nothing unlocked")
	check(not bool(arena.victory_secured) and int(arena.flow.state) == RunFlow.State.PLAYING, "no victory")
	var run: ProgressRun = arena.progress_run
	check(not run.record_milestone(ProgressMetrics.MILESTONE_HUNTER, &"gravebound_pursuer"), "the generic path refuses it")
	check(not run.record_hunter_victory(123456, &"gravebound_pursuer"), "an unknown token is refused")
	paused = false
	# A midboss kill in a fresh run.
	lease(true)
	var mid_arena: Node = await make_arena(MODE_SURVIVAL_15)
	var mid: Node3D = await spawn_due_boss(mid_arena, 300.0)
	check(mid != null, "midboss I spawned")
	if mid != null:
		paused = true
		kill(mid)
		check(not mid_arena.progress_run.record_hunter_victory(mid.get_instance_id(), &"gravebound_pursuer"),
			"a midboss token can never be relabelled")
		await frames(2)
		check(not gp.is_achievement_earned(HUNTER_ACHIEVEMENT) and not profile().has_unlock(UNLOCK), "no unlock from a midboss")
		check(not gp.is_achievement_earned(OWN_ACHIEVEMENT), "no victory from a midboss")
		paused = false
	# A tainted run (debug-fixture semantics) commits nothing.
	lease(true)
	var tainted: Node = await make_arena(MODE_SURVIVAL_15)
	tainted.progress_run.taint(&"test_debug")
	paused = true
	tainted.bosses.schedule.update_plan(2000.0)
	paused = false
	var tainted_boss: Node3D = await spawn_due_boss(tainted, 900.0)
	check(tainted_boss != null, "a tainted run's finale spawned")
	if tainted_boss != null:
		paused = true
		kill(tainted_boss)
		check(bool(tainted.victory_secured), "the run itself is still won in play")
		await frames(2)
		check(not gp.is_achievement_earned(HUNTER_ACHIEVEMENT) and not profile().has_unlock(UNLOCK), "but nothing is committed")
		check(not gp.is_achievement_earned(OWN_ACHIEVEMENT), "no survival15 achievement either")
		paused = false
	# Survive 5 Min never arms the hunter and its facts are refused.
	lease(true)
	var five: Node = await make_arena(MODE_SURVIVAL)
	check(not five.bosses.schedule.is_hunter_enabled(), "Survive 5 Min: no hunter")
	five.progress_run.record_kill(&"gravebound_pursuer", 4242, true)
	five.progress_run.record_scheduled_boss(4242)
	check(not five.progress_run.record_hunter_victory(4242, &"gravebound_pursuer"), "a Survive 5 Min run is refused")
	await frames(2)
	check(not profile().has_unlock(UNLOCK), "no Necropolis from Survive 5 Min")
	paused = false


# --------------------------------------------------------------- timeline --

func _test_timeline() -> void:
	begin("timeline")
	lease(false)
	# 1. Runner ring I with a FULL reservation.
	var arena: Node = await make_arena(MODE_SURVIVAL_15)
	var timeline: Node = arena.timed_events
	paused = true
	arena.elapsed_time = 119.95
	step_frames(arena, 1)
	check(timeline.ring_id == &"runner_ring_1" and timeline.model.phase_of(&"runner_ring_1") == TimedEventModel.Phase.WARNING,
		"2:00: Runner ring I warns")
	check(timeline.ring_reserved and arena.director.reserved_slots(&"timed_ring") == 18,
		"a FULL reservation of its 18 Runners")
	check(arena.director.is_arrival_held() or bool(arena.director.timeline_hold), "ordinary arrivals held during the warning")
	step_frames(arena, 40)
	var snap: Dictionary = timeline.snapshot()
	check(int(snap.get("ring_spawned", 0)) + int(snap.get("ring_skipped", 0)) == 18, "all 18 slots resolved (spawned or skipped)")
	check(int(snap.get("ring_spawned", 0)) > 0, "Runners emerged")
	check(arena.director.reserved_slots(&"timed_ring") == 0 and not timeline.ring_reserved,
		"the reservation is consumed/released after emission")
	check(arena.director.live_enemy_count() <= 240, "never above the shared cap")
	paused = false
	# 2. A full arena: the ring waits (bounded) and is skipped visibly.
	var full: Node = await make_arena(MODE_SURVIVAL_15)
	var full_timeline: Node = full.timed_events
	paused = true
	check(full.director.reserve_slots(&"test_blocker", full.director.free_slots()), "fixture: every free slot is taken")
	full.elapsed_time = 119.95
	step_frames(full, 50)
	check(full_timeline.model.phase_of(&"runner_ring_1") == TimedEventModel.Phase.MISSED
		and full_timeline.model.reason_of(&"runner_ring_1") == TimedEventModel.MISS_NO_ROOM,
		"no full reservation within the bounded wait: skipped")
	check(int(full_timeline.snapshot().get("ring_spawned", 0)) == 0, "no smaller, unchecked ring was emitted")
	check(int(full_timeline.skip_notices) == 1, "one visible notice")
	check(full.director.reserved_slots(&"timed_ring") == 0, "the ring holds nothing")
	full.director.release_owner(&"test_blocker")
	paused = false
	# 3. A Vulture wave deferred behind a midboss (+15 active seconds).
	var deferred: Node = await make_arena(MODE_SURVIVAL_15)
	var deferred_timeline: Node = deferred.timed_events
	var boss: Node3D = await spawn_due_boss(deferred, 300.0)
	check(boss != null, "midboss I alive")
	if boss != null:
		paused = true
		deferred.elapsed_time = 389.95
		step_frames(deferred, 2)
		check(deferred_timeline.model.phase_of(&"vulture_wave_1") == TimedEventModel.Phase.PENDING,
			"6:30 during a midboss: the wave waits (never stacked)")
		kill(boss)
		step_frames(deferred, 1)
		var free_at := float(deferred_timeline._boss_free_at)
		check(free_at > 389.0, "the boss end was noted on the next frame")
		deferred.elapsed_time = free_at + 13.0
		step_frames(deferred, 1)
		check(deferred_timeline.model.phase_of(&"vulture_wave_1") == TimedEventModel.Phase.PENDING, "still inside the 15 s relief")
		deferred.elapsed_time = free_at + 15.5
		step_frames(deferred, 1)
		check(deferred_timeline.model.phase_of(&"vulture_wave_1") == TimedEventModel.Phase.WARNING, "then the wave warns")
		check(int(deferred_timeline.deferred_starts) == 1, "counted as a deferred start")
		paused = false
	# 4. A live guardian cohort holds the midboss start; its clear relieves.
	var cohort: Node = await make_arena(MODE_SURVIVAL_15)
	var cohort_timeline: Node = cohort.timed_events
	paused = true
	cohort.elapsed_time = 194.95
	step_frames(cohort, 1)
	check(cohort_timeline.obelisk_id == &"cursed_obelisk_1", "3:15: obelisk I")
	for step in range(40):
		if cohort_timeline.obelisk_center is Vector3:
			break
		step_frames(cohort, 1)
	check(cohort_timeline.obelisk_center is Vector3, "the circle was placed")
	if cohort_timeline.obelisk_center is Vector3:
		for step in range(70):
			if cohort_timeline.model.cohort_state != TimedEventModel.Cohort.NONE:
				break
			cohort.player.global_position = cohort_timeline.obelisk_center
			step_frames(cohort, 1, 0.25)
		for step in range(20):
			if cohort_timeline.model.cohort_state == TimedEventModel.Cohort.FIGHTING:
				break
			step_frames(cohort, 1)
		check(cohort_timeline.model.cohort_state == TimedEventModel.Cohort.FIGHTING, "a real 12 s hold summoned the cohort")
		check(cohort_timeline.holds_boss_start(), "the live cohort holds new boss starts")
		cohort.elapsed_time = 299.95
		step_frames(cohort, 2)
		check(not bool(cohort.bosses.is_event_active()) and int(cohort.bosses.start_hold_frames) > 0,
			"5:00 with a live cohort: midboss I waits (no boss + cohort overlap)")
		for id: int in cohort_timeline.model.live_member_ids():
			kill(instance_from_id(id) as Node3D)
		check(cohort_timeline.model.cohort_state == TimedEventModel.Cohort.CLEARED, "the cohort was genuinely cleared")
		check(count_prefix(cohort, "timed_obelisk:cursed_obelisk_1") == 1, "obelisk I chest under its own key")
		var owed: Dictionary = cohort.reward_chests.model.reward_of(int(chest_with_prefix(cohort, "timed_obelisk:").get("id", 0)))
		check(int(owed.get("levels", 0)) == 1 and int(owed.get("cures", 0)) == 1 and not bool(owed.get("cure_slot", false)),
			"1 level + 1 Cure, no slot")
		var released_at := float(cohort.elapsed_time)
		step_frames(cohort, 1)
		check(bool(cohort.bosses.is_event_active()), "the held midboss starts once the hold is released")
		check(cohort.bosses.schedule.finale_relief_until >= released_at + 19.0, "the release recorded the finale relief")
	paused = false


# ----------------------------------------------------------------- compat --

func _test_compat() -> void:
	begin("compat")
	lease(true)
	var five: Node = await make_arena(MODE_SURVIVAL)
	check(is_equal_approx(float(five.survival_duration), 300.0), "Survive 5 Min: 300 s")
	check(is_equal_approx(float(five.director.model.pacing_scale), 2.0), "Survive 5 Min: x2 pacing unchanged")
	check(not bool(five.timed_events.model.list_mode) and five.timed_events.model.event_ids() == [TimedEventModel.EVENT_RING,
		TimedEventModel.EVENT_OBELISK, TimedEventModel.EVENT_VULTURES], "Survive 5 Min: the three legacy events")
	check(not five.bosses.schedule.plan_mode and not five.bosses.schedule.is_hunter_enabled(), "no plan, no hunter")
	check(five.progress_run.mode == &"survival", "progress mode survival")
	five.refresh_hud()
	check(String(five.hud.mode_label.text) == "SURVIVE 5 MIN + SLAY THE BOSS", "its own HUD objective")
	var finale: Node3D = await spawn_due_boss(five, 300.0)
	check(finale != null and not bool(five.bosses.is_hunter_boss(finale)), "the Dune Abomination finale at 300")
	if finale != null:
		check(not bool(finale.call(&"is_escalated")), "never escalated in Survive 5 Min")
		paused = true
		kill(finale)
		check(bool(five.victory_secured), "secured as shipped")
		var owed: Dictionary = five.reward_chests.model.reward_of(int(five.finale_chest_id))
		check(int(owed.get("cures", 0)) == 1 and int(owed.get("levels", 0)) == 0, "finale chest: Cure, no level")
		await frames(2)
		check(gp.is_achievement_earned(&"survival_victory") and not gp.is_achievement_earned(OWN_ACHIEVEMENT),
			"Survive 5 Min feeds only its own achievement")
		check(not profile().has_unlock(UNLOCK), "never the Necropolis")
		paused = false
	lease(false)
	var endless: Node = await make_arena(MODE_ENDLESS)
	check(endless.timed_events == null, "Endless composes no timeline")
	check(not bool(endless.is_survival) and is_equal_approx(float(endless.director.model.pacing_scale), 1.0), "Endless flags")
	var schedule: BossSchedule = endless.bosses.schedule
	check(schedule.is_hunter_enabled() and not schedule.hunter_is_finale and is_equal_approx(schedule.hunter_reserved_slot, 900.0),
		"the Endless hunter keeps its reserved 900 slot")
	check(not schedule.plan_mode, "no plan in Endless")
	check(endless.progress_run.mode == &"endless", "progress mode endless")
	var regular: Node3D = await spawn_due_boss(endless, 300.0)
	check(regular != null, "the Endless 300 boss")
	if regular != null:
		paused = true
		kill(regular)
		var chest := chest_with_prefix(endless, "boss:")
		var owed: Dictionary = endless.reward_chests.model.reward_of(int(chest.get("id", 0)))
		check(int(owed.get("levels", 0)) == 1 and int(owed.get("cures", 0)) == 1, "Endless boss chest unchanged")
		# CHANGED CONTRACT (shared progression): Insight is the permanent shared node,
		# so the scheduled Endless boss chest still owes its ordinary bonus
		# level but declares it explicitly NON-qualifying (no Insight card).
		var provenance: Array = endless.reward_chests.model.provenance_of(int(chest.get("id", 0)))
		var declared_levels := 0
		var all_explicitly_unqualified := not provenance.is_empty()
		for entry: Variant in provenance:
			var flag: Variant = (entry as Dictionary).get("insight", null) if entry is Dictionary else null
			if not (flag is bool) or bool(flag):
				all_explicitly_unqualified = false
			else:
				declared_levels += int((entry as Dictionary).get("count", 0))
		check(all_explicitly_unqualified and declared_levels == int(owed.get("levels", 0)) and declared_levels == 1
			and not insight_of(endless, int(chest.get("id", 0))),
			"with its same bonus level, declared explicitly non-qualifying (no Insight eligibility)")
		paused = false


# ------------------------------------------------------------- characters --

func _test_characters() -> void:
	begin("characters")
	for index in range(Characters.count()):
		var definition: CharacterDefinition = Characters.get_definition(index)
		var options: Array[StringName] = [&""]
		var owned := Catalog.for_character(definition.id)
		for owned_id: StringName in owned:
			options.append(owned_id)
		for ultimate_id: StringName in options:
			lease(false)
			if ultimate_id != &"":
				unlock_ultimate(ultimate_id)
			var label := "%s / %s" % [definition.id, ultimate_id if ultimate_id != &"" else &"none"]
			var arena: Node = await make_arena(MODE_SURVIVAL_15, index, ultimate_id)
			check(arena.player.character.id == definition.id, label + ": the selected character")
			check(arena.ultimate_loadout == ultimate_id and bool(arena.ultimates.is_equipped()) == (ultimate_id != &""),
				label + ": the frozen Ultimate loadout")
			check(arena.bosses.schedule.plan_mode and arena.bosses.schedule.hunter_is_finale, label + ": plan + Pursuer finale")
			var boss: Node3D = await spawn_due_boss(arena, 300.0)
			check(boss != null, label + ": midboss I spawned")
			if boss != null:
				paused = true
				kill(boss)
				check(count_prefix(arena, "boss:") == 1 and int(arena.boss_kills) == 1, label + ": a genuine midboss chest")
				paused = false
		if owned.is_empty():
			check(false, "%s has at least one Ultimate in the catalog" % definition.id)


# ----------------------------------------------------------- presentation --

func _window(size: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(size)
	root.size = size


func _translated(msgid: String) -> String:
	return String(TranslationServer.translate(msgid))


func _placeholders(text: String) -> PackedStringArray:
	var result := PackedStringArray()
	var pattern := RegEx.create_from_string("\\{[a-z_]+\\}")
	for found in pattern.search_all(text):
		result.append(found.get_string())
	result.sort()
	return result


func _inside(control: Control) -> bool:
	return control != null and control.is_visible_in_tree() \
		and root.get_visible_rect().grow(1.0).encloses(control.get_global_rect())


func _test_presentation() -> void:
	begin("presentation")
	lease(false)
	# 1. Every new/changed message key: the exact English text in en.po and a
	#    real DE and PL translation that keeps exactly the placeholders of that
	#    English text (never the English fallback, never the raw key).
	for msgid: String in NEW_STRINGS:
		check(LocText.is_key(msgid) and LocText.source(msgid) == String(NEW_STRINGS[msgid]),
			"en: '%s' is a key with its English text" % msgid)
	for locale: String in ["de", "pl"]:
		gl.set_locale_now(locale)
		for msgid: String in NEW_STRINGS:
			var english := String(NEW_STRINGS[msgid])
			var text := _translated(msgid)
			check(not text.is_empty() and text != msgid and text != english and _placeholders(text) == _placeholders(english),
				"%s: '%s' is translated and keeps its placeholders" % [locale, msgid])
	gl.set_locale_now("en")
	# 2. Title: the appended mode, preselected from the session, focusable.
	paused = false
	session.selected_mode = MODE_SURVIVAL_15
	session.selected_map_id = &"desert_dunes"
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	var selector := current_scene.get("mode_selector") as OptionButton
	check(selector != null and selector.item_count == 3, "the title lists three modes")
	if selector != null:
		check(selector.get_item_id(0) == MODE_ENDLESS and selector.get_item_id(1) == MODE_SURVIVAL
			and selector.get_item_id(2) == MODE_SURVIVAL_15, "ids 0/1 unchanged, Survive 15 Min appended as 2")
		# The item stores its stable key (auto-translated by the selector).
		check(selector.get_item_text(2) == "pursuer.survive_15_min"
			and LocText.source(selector.get_item_text(2)) == String(NEW_STRINGS["pursuer.survive_15_min"])
			and selector.get_selected_id() == MODE_SURVIVAL_15, "its label, preselected from the session choice")
		check(selector.focus_mode != Control.FOCUS_NONE and not selector.disabled, "reachable by controller/keyboard focus")
	# 3. Character select states the mode's goal (auto-translated source text).
	change_scene_to_file(SELECT_SCENE)
	await frames(6)
	var instructions := current_scene.get_node_or_null("MarginContainer/VBoxContainer/Instructions") as Label
	var goal_key := "pursuer.choose_weapon_survive_fifteen_minutes"
	check(instructions != null and instructions.text == goal_key and instructions.can_auto_translate()
		and instructions.tr(instructions.text) == String(NEW_STRINGS[goal_key]), "character select states the Survive 15 Min goal")
	# 4. Per DE/PL at 640x480: the HUD objective, then a real technical end
	#    (the finale's configuration fails -> visible end WITHOUT a victory).
	for locale: String in ["de", "pl"]:
		gl.set_locale_now(locale)
		_window(Vector2i(640, 480))
		lease(false)
		var arena: Node = await make_arena(MODE_SURVIVAL_15)
		arena.refresh_hud()
		await frames(2)
		check(String(arena.hud.mode_label.text) == _translated("SURVIVE 15 MIN + SLAY THE PURSUER"),
			"%s: the HUD objective is translated" % locale)
		check(_inside(arena.hud.mode_label), "%s 640x480: the objective stays inside the view" % locale)
		paused = true
		check(arena.bosses.schedule.fail_hunter("presentation fixture"), "%s fixture: the finale cannot run" % locale)
		arena.advance_frame(0.1)
		paused = false
		await frames(3)
		check(int(arena.results_shown) == 1 and not bool(arena._result_victory)
			and StringName(arena.defeat_cause) == &"finale_unavailable", "%s: one visible technical end, no victory" % locale)
		check(String(arena.game_over.heading.text) == _translated("RUN ENDED")
			and String(arena.game_over.message.text) == _translated("The finale could not begin. The run ended without a victory."),
			"%s: the result names the technical end" % locale)
		check(_inside(arena.game_over.heading) and _inside(arena.game_over.message), "%s 640x480: result text inside the view" % locale)
		check(profile().get_counter(ProgressMetrics.SURVIVAL15_VICTORIES) == 0 and not profile().has_unlock(UNLOCK)
			and profile().get_counter(ProgressMetrics.RUNS_COMPLETED) == 1,
			"%s: the run completed, no victory or unlock invented" % locale)
		paused = false
	gl.set_locale_now("en")
	_window(Vector2i(1280, 720))
