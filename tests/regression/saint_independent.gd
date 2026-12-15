extends SceneTree

# Independent integration checks of the optional Thirsting Saint encounter
# through the real debug fixture, BossDirector and Arena kill pipeline.
# Versioned test suite; never deployed with the game.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/saint_independent.gd
# Prints "SECTION <name> checks=N" lines and
# "INDEPENDENT SAINT checks=N failures=M"; exits 1 on failure.
#
# PERSISTENCE: all four persistence leases (GameInput, GameLocale, GameAudio,
# GameProgress) are taken BEFORE the first scene and released only AFTER the
# debug fixture has left the tree (its own nested leases end first). The real
# input, locale, audio and profile files are compared by SHA-256 before the
# leases and after a settle wait that follows their release, so a late
# fixture callback writing to the restored profile fails the suite.
#
# INSIGHT REWORK (deliberate fixture delta, not a gameplay change): the
# Mirrored Oasis is offered only at Insight 3 AND after the quest's Echo
# Shrine is completed and the mirror placed (InsightQuestState). The former
# pure-model fixture (set_rank(3) only) therefore no longer received an
# offer. The model sections now complete every prerequisite station through
# the REAL discovery model (offer -> claim(ACCEPT) -> ledger -> quest
# completion; only the physical walk of each frozen trail segment is skipped
# with InsightQuestState.debug_arrive, as tests/support/insight_quest_driver.gd
# does), then place the revealed mirror. The five station claims occupy five
# ledger slots, so the near-full fixtures fill the ledger to an EXACT number
# of free slots instead of a fixed count. New negatives: rank 3 with a fresh
# quest, with the shrine still open, and with a revealed but unplaced mirror.
#
# INSIGHT TIMING (deliberate fixture delta): the first trace, cache, shrine
# and mirror are scheduled by the quest's run-local timers. prepare_quest()
# passes each timed station's remaining certain wait through the model's own
# tick (InsightQuestState.advance_timing) right before its placement; the
# timing rules themselves are covered by tests/regression/insight_rework.gd.
# Every section must reach its minimum number of checks (fail visible). The
# runner must also treat any engine ERROR / SCRIPT ERROR line as a failure:
# this script cannot observe engine errors itself.
const DEBUG_ARENA_SCENE := "res://scenes/debug/debug_arena.tscn"
const SAINT_DEFINITION := "res://data/insight/thirsting_saint.tres"
const SURFACE := &"surface"
const MIRROR := &"thirsting_saint"
# Quest stations in InsightQuestState.SEQUENCE order and their definitions.
const STATION_DEFINITIONS := {
	&"trace_1": "res://data/insight/lost_trace_1.tres",
	&"trace_2": "res://data/insight/lost_trace_2.tres",
	&"trace_3": "res://data/insight/lost_trace_3.tres",
	&"memory_cache": "res://data/insight/memory_cache.tres",
	&"echo_shrine": "res://data/insight/echo_shrine.tres",
}
# Frozen station points: every trail segment is a non-zero heading.
const QUEST_POINTS := [Vector3(0, 0, 0), Vector3(17, 0, 0), Vector3(17, 0, 17), Vector3(0, 0, 17), Vector3(0, 0, 0)]
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
# Section -> minimum checks (see the report for the hand count).
const SECTION_MINIMUMS := {
	"definition": 2, "gates": 12, "model": 18, "arena_victory": 28, "arena_lost": 7, "arena_pause": 4,
	"teardown": 3,
}
var checks := 0
var failures := 0
var section := ""
var section_checks: Dictionary = {}
var progress: Node

func check(value: bool, label: String) -> void:
	checks += 1
	section_checks[section] = int(section_checks.get(section, 0)) + 1
	if not value:
		failures += 1
		push_error("INDEPENDENT FAIL [" + section + "]: " + label)

func begin(section_name: String) -> void:
	section = section_name
	section_checks[section] = int(section_checks.get(section, 0))
	print("SECTION ", section_name)

func frames(count: int):
	for index in range(count):
		await process_frame

func _initialize():
	call_deferred("run")

func fresh():
	paused = false
	change_scene_to_file(DEBUG_ARENA_SCENE)
	await frames(8)
	current_scene.arena.debug_hooks.execute(&"no_damage", true)
	return current_scene.arena

func summon(a):
	a.debug_hooks.execute(&"insight", 3)
	a.debug_hooks.execute(&"saint_summon")
	await frames(3)
	check(a.bosses.is_optional_event_active(), "real menu summon begins")
	a.bosses.advance(5.0, a.elapsed_time)
	await frames(3)
	var actor = a.bosses.get_boss()
	check(is_instance_valid(actor), "real spawn")
	if is_instance_valid(actor):
		actor.set_physics_process(false)
		actor._physics_process(3.0)
	return actor

func open_only_chest(a) -> int:
	# Place the reserved chest on real PLAYING frames, stand next to it and
	# open it through the controller's single opening path (as interact does).
	for step in range(12):
		if a.reward_chests.model.live_count() == 0 or a.reward_chests.reserved_points().size() > 0:
			break
		a.reward_chests.advance(0.016)
	var points: Array = a.reward_chests.reserved_points()
	if points.is_empty():
		return 0
	a.player.global_position = (points[0] as Vector3) + Vector3(0.0, 0.0, 1.2)
	root.gui_release_focus()
	var target: int = a.reward_chests.select_target()
	if not a.reward_chests.try_open():
		return 0
	await frames(1)
	return target

# ----------------------------------------------------------- quest fixture --

func prepare_quest(run_state: RunState, station_count: int, place_mirror: bool) -> bool:
	# Completes the first `station_count` stations of the strict sequence
	# through the REAL discovery model at the state's CURRENT rank: placement
	# (record_placement), offer (create_offer), claim(ACCEPT) -> ledger record
	# -> quest completion. Only the walk of each frozen segment is skipped
	# (debug_arrive). Optionally places the revealed mirror. Must start from a
	# fresh quest. True only if every requested step genuinely succeeded.
	var quest: InsightQuestState = run_state.insight.quest
	if quest.completed_count() != 0 or station_count < 0 or station_count > InsightQuestState.SEQUENCE.size():
		return false
	var claimer := InsightDiscoveryModel.new()
	var rank := run_state.insight.get_rank()
	for index in range(station_count):
		var station: StringName = InsightQuestState.SEQUENCE[index]
		var point: Vector3 = QUEST_POINTS[index]
		if index > 0:
			var origin: Vector3 = QUEST_POINTS[index - 1]
			if not quest.freeze_heading(Vector2(point.x - origin.x, point.z - origin.z), point) or not quest.debug_arrive():
				return false
		quest.advance_timing(quest.timing_wait(station), rank)
		if not quest.record_placement(station, point, rank):
			return false
		var station_definition: InsightDiscoveryDefinition = load(String(STATION_DEFINITIONS[station]))
		if station_definition == null or not claimer.create_offer(station_definition, SURFACE, point, run_state, point):
			return false
		var result: Dictionary = claimer.claim(claimer.token, InsightDiscoveryModel.ACCEPT, run_state, SURFACE, point)
		if not bool(result.get("ok", false)) or not quest.is_completed(station) \
				or not run_state.insight.has_discovered(station_definition.claim_id(SURFACE)):
			return false
	if place_mirror:
		quest.advance_timing(quest.timing_wait(MIRROR), rank)
		if not quest.record_placement(MIRROR, Vector3.ZERO, rank):
			return false
	return true

func ledger_ids(run_state: RunState) -> Array:
	var ids: Array = run_state.insight.to_snapshot().get("discoveries", [])
	return ids

func fill_ledger(run_state: RunState, free_slots: int) -> bool:
	# Fills the ledger with filler ids until EXACTLY `free_slots` remain
	# (station claims and reservations already count as used).
	var used := ledger_ids(run_state).size() + run_state.insight.get_reserved_count()
	for index in range(InsightState.MAX_DISCOVERIES - free_slots - used):
		if not run_state.insight.try_discover(StringName("fill.%d" % index), 0):
			return false
	return run_state.insight.has_capacity_for(free_slots) and not run_state.insight.has_capacity_for(free_slots + 1)

# -------------------------------------------------------------------- run --

func run():
	var stamps := _file_stamps()
	progress = root.get_node("GameProgress")
	var gi: Node = root.get_node("GameInput")
	var gl: Node = root.get_node("GameLocale")
	var ga: Node = root.get_node("GameAudio")
	var input_leased_before: bool = gi.has_debug_lease()
	var locale_leased_before: bool = gl.has_debug_lease()
	var progress_leased_before: bool = progress.has_debug_lease()
	var audio_leases_before: int = ga.debug_persistence_leases
	var progress_dirty_before: bool = progress.dirty
	# Leases BEFORE any scene (the fixture nests its own inside these).
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	progress.begin_debug_lease()

	begin("definition")
	var definition: InsightDiscoveryDefinition = load(SAINT_DEFINITION)
	check(definition.required_rank == 3 and definition.global_claim, "rank 3 global encounter")
	check(definition.allows(&"surface") and not definition.allows(&"cistern"), "surface only")

	begin("gates")
	# Low rank stays refused even with a genuinely completed quest.
	for rank in range(3):
		var low := RunState.new()
		low.insight.set_rank(3)
		check(prepare_quest(low, InsightQuestState.SEQUENCE.size(), true),
			"rank %d fixture: every station claimed and the mirror placed" % rank)
		low.insight.set_rank(rank)
		check(not InsightDiscoveryModel.new().create_offer(definition, &"surface", Vector3.ZERO, low, Vector3.ZERO),
			"low rank refused (rank %d, quest complete)" % rank)
	# Rank 3 alone is not enough (Insight quest gates).
	var untouched := RunState.new()
	untouched.insight.set_rank(3)
	check(not InsightDiscoveryModel.new().create_offer(definition, &"surface", Vector3.ZERO, untouched, Vector3.ZERO),
		"rank 3 with a fresh quest (no station completed) is refused")
	var partial := RunState.new()
	partial.insight.set_rank(3)
	check(prepare_quest(partial, 4, false) and not partial.insight.quest.mirror_revealed(),
		"fixture: traces and cache claimed, the Echo Shrine still open")
	check(not InsightDiscoveryModel.new().create_offer(definition, &"surface", Vector3.ZERO, partial, Vector3.ZERO),
		"rank 3 without the completed Echo Shrine is refused")
	var unplaced := RunState.new()
	unplaced.insight.set_rank(3)
	check(prepare_quest(unplaced, InsightQuestState.SEQUENCE.size(), false) and unplaced.insight.quest.mirror_revealed()
		and not unplaced.insight.quest.has_placement(MIRROR), "fixture: shrine claimed, mirror revealed but not placed")
	check(not InsightDiscoveryModel.new().create_offer(definition, &"surface", Vector3.ZERO, unplaced, Vector3.ZERO),
		"a revealed but unplaced mirror is refused")
	check(not unplaced.insight.quest.record_placement(MIRROR, Vector3.ZERO, 3),
		"the revealed mirror cannot be placed before its timer is due")
	unplaced.insight.quest.advance_timing(unplaced.insight.quest.timing_wait(MIRROR), 3)
	check(unplaced.insight.quest.record_placement(MIRROR, Vector3.ZERO, 3)
		and InsightDiscoveryModel.new().create_offer(definition, &"surface", Vector3.ZERO, unplaced, Vector3.ZERO),
		"control: the same state is offered once the mirror is placed")

	begin("model")
	var state := RunState.new()
	state.insight.set_rank(3)
	check(prepare_quest(state, InsightQuestState.SEQUENCE.size(), true),
		"fixture: every station claimed through the real discovery model, mirror placed")
	var quest_ledger := ledger_ids(state)
	check(quest_ledger.size() == InsightQuestState.SEQUENCE.size() and not state.insight.has_discovered(definition.claim_id(&"surface")),
		"the ledger holds exactly the five station claims and no summon record")
	var model := InsightDiscoveryModel.new()
	check(model.create_offer(definition, &"surface", Vector3.ZERO, state, Vector3.ZERO), "offer")
	var token := model.token
	check(not model.claim(token + 1, &"accept", state, &"surface", Vector3.ZERO).ok, "stale token")
	check(not model.claim(token, &"accept", state, &"surface", Vector3.ZERO, "boss due").ok, "blocked permission")
	check(not model.pending.is_empty() and model.token == token and model.is_summon(),
		"the refused claims keep the same summon offer and token (refusals are not vacuous)")
	check(state.insight.get_reserved_count() == 0 and ledger_ids(state) == quest_ledger, "refusal no mutation")
	check(model.claim(token, &"leave", state, &"surface", Vector3.ZERO).ok, "Leave")
	check(ledger_ids(state) == quest_ledger, "Leave no consumption")
	check(fill_ledger(state, 1), "fixture: the ledger has exactly one free slot")
	check(model.create_offer(definition, &"surface", Vector3.ZERO, state, Vector3.ZERO), "near-full offer")
	check(not model.claim(model.token, &"accept", state, &"surface", Vector3.ZERO).ok, "two slots required")
	check(model.claim(model.token, &"leave", state, &"surface", Vector3.ZERO).ok, "full ledger Leave")
	state = RunState.new()
	state.insight.set_rank(3)
	check(prepare_quest(state, InsightQuestState.SEQUENCE.size(), true) and fill_ledger(state, 2),
		"fixture: completed quest, placed mirror, exactly two free slots")
	check(model.create_offer(definition, &"surface", Vector3.ZERO, state, Vector3.ZERO), "last two slots offer")
	var callback_seen := {"reserved": false, "stolen": false}
	state.insight.changed.connect(func():
		callback_seen.reserved = state.insight.get_reserved_count() == 1
		callback_seen.stolen = state.insight.try_discover(&"listener.steals.last.slot", 0), CONNECT_ONE_SHOT)
	check(model.claim(model.token, &"accept", state, &"surface", Vector3.ZERO).ok, "reentrant signal still commits summon")
	check(callback_seen.reserved and not callback_seen.stolen, "listener sees reservation atomically")
	check(state.insight.try_discover_reserved(&"insight.thirsting_saint.victory", 0), "reserved last slot can complete")

	begin("arena_victory")
	var a = await fresh()
	var schedule_before: Dictionary = a.bosses.schedule.to_snapshot().duplicate(true)
	var actor = await summon(a)
	check(a.bosses.schedule.to_snapshot() == schedule_before, "summon preserves schedule")
	check(a.run_state.level == 1 and a.optional_boss.rewards_granted == 0, "summon no reward")
	check(a.run_state.insight.get_reserved_count() == 1, "completion reserved")
	if is_instance_valid(actor):
		check(not a.bosses.on_boss_defeated(actor, a.elapsed_time), "live actor cannot finish encounter")
		a.on_enemy_defeated(actor)
		check(a.kill_count == 0 and a.optional_boss.rewards_granted == 0, "live callback has no score/reward")
		check(actor.is_in_group(&"bosses") and actor.get_xp_reward() == 0, "boss group and no ordinary XP")
		check(actor.get_reflection_count() == 0, "no idle reflections")
		var before_debug: Dictionary = a.bosses.schedule.to_snapshot().duplicate(true)
		var response: String = a.debug_hooks.execute(&"boss", 8)
		check(response.begins_with("Refused"), "regular debug spawn blocked during optional event")
		check(a.bosses.schedule.to_snapshot() == before_debug, "debug refusal preserves regular schedule")
		# Cross the Survival threshold with an OPTIONAL kill: must not win.
		a.is_survival = true
		a.bosses.schedule.survival = true
		a.elapsed_time = 301.0
		a.bosses.schedule.next_event_time = 240.0
		actor.take_hit(float(actor.health) + 1.0)
		check(a.optional_boss.rewards_granted == 1 and a.optional_boss.kills == 1, "one genuine victory reward")
		check(a.boss_kills == 0 and not a.bosses.schedule.first_boss_defeated, "optional never required boss")
		check(a.flow_state != 3 and not a.bosses.survival_requirement_met(301.0), "optional never Survival win")
		# Reward-chest patch (intentional timing change): the victory RESERVES
		# one chest; the bonus level and Cure are paid when it is opened.
		check(a.run_state.level == 1 and a.run_state.pending_level_ups == 0 and a.run_state.cures == 0,
			"the defeat itself pays no level or Cure")
		check(a.reward_chests.model.live_count() == 1, "exactly one reward chest reserved")
		var chest_id: int = await open_only_chest(a)
		check(chest_id > 0, "the Saint's reward chest opens through the real interaction path")
		check(a.run_state.level == 2 and a.run_state.pending_level_ups == 1, "exactly one bonus level")
		check(a.run_state.total_xp == a.run_state.xp_required(1) and a.run_state.get_capacity() == 1, "no extra XP or capacity")
		check(a.run_state.cures == 1 and a.cures.economy.spawned[CureEconomyModel.SOURCE_INSIGHT] == 1, "exactly one insight Cure")
		check(not a.reward_chests.try_open() and a.run_state.level == 2, "the opened chest never pays again")
		check(a.run_state.insight.has_discovered(&"insight.thirsting_saint.victory"), "completion committed")
		check(a.run_state.insight.get_reserved_count() == 0, "reservation spent")
		check(not a.bosses.commit_optional_reward(), "duplicate reward refused")
		var kills: int = a.kill_count
		a.on_enemy_defeated(actor)
		check(a.kill_count == kills and a.optional_boss.rewards_granted == 1, "replayed defeat no score/reward")
		check(a.optional_boss.rewards_granted == 1, "duplicate no payout")
		check(a.bosses.schedule.is_due(301.0), "due regular event still due")
		check(a.progress_run.is_tainted() and int(progress.milestones_committed) == 0 \
			and not progress.is_achievement_earned(&"thirsting_saint_defeated"),
			"a debug-fixture victory is tainted and never reaches the profile")
	await frames(3)

	begin("arena_lost")
	a = await fresh()
	actor = await summon(a)
	if is_instance_valid(actor):
		a.debug_hooks.execute(&"saint_despawn")
		await frames(4)
		a.bosses.advance(0.01, a.elapsed_time)
		check(a.bosses.get_optional_snapshot().status == "LOST", "lost actor status")
		check(a.optional_boss.rewards_granted == 0 and a.run_state.level == 1, "lost actor no reward")
		check(a.reward_chests.model.reserved_count == 0, "a despawned Saint is no genuine defeat and reserves no chest")
		check(a.run_state.insight.get_reserved_count() == 0, "lost actor releases reservation")
		check(not a.bosses.is_event_active(), "lost actor frees director")

	begin("arena_pause")
	# Freeze the real arrival through the real pause flow.
	a = await fresh()
	a.debug_hooks.execute(&"insight", 3)
	a.debug_hooks.execute(&"saint_summon")
	await frames(2)
	var remaining: float = a.bosses.warning_remaining
	a.toggle_pause()
	await frames(12)
	check(paused and is_equal_approx(remaining, a.bosses.warning_remaining), "pause freezes arrival")
	a.bosses.shutdown()
	check(a.run_state.insight.get_reserved_count() == 0, "shutdown releases transient hold")
	check(not a.bosses.commit_optional_reward() and a.optional_boss.rewards_granted == 0, "shutdown never rewards")
	current_scene.reset_fixture()
	await frames(8)
	check(not paused and current_scene.arena.bosses.get_optional_snapshot().status == "DORMANT", "reset clears encounter")

	begin("teardown")
	# The fixture leaves the tree (its nested leases end) BEFORE ours end.
	current_scene.exit_fixture()
	await frames(5)
	check(current_scene == null or current_scene.scene_file_path != DEBUG_ARENA_SCENE,
		"the debug fixture has left the tree before the leases end")
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await frames(3)
	progress.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	check(bool(gi.has_debug_lease()) == input_leased_before and bool(gl.has_debug_lease()) == locale_leased_before
		and bool(progress.has_debug_lease()) == progress_leased_before
		and int(ga.debug_persistence_leases) == audio_leases_before, "all four persistence leases are released")
	# Settle: a late fixture callback would write now, after the restore.
	await frames(8)
	await create_timer(0.3, true, false, true).timeout
	check(bool(progress.dirty) == progress_dirty_before, "no late callback dirtied the restored profile")
	for section_name: String in SECTION_MINIMUMS.keys():
		var count := int(section_checks.get(section_name, 0))
		print("SECTION ", section_name, " checks=", count)
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			push_error("INDEPENDENT FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(SECTION_MINIMUMS[section_name])])
	section = "persistence"
	var after := _file_stamps()
	for path: String in PERSISTED:
		check(String(after[path]) == String(stamps[path]), "real user file unchanged byte-for-byte: %s" % path)
	print("INDEPENDENT SAINT checks=", checks, " failures=", failures)
	quit(1 if failures > 0 else 0)

func _file_stamps() -> Dictionary:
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
