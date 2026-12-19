extends SceneTree

# ---------------------------------------------------------------------------
# SURVIVAL 15 - PURE MODELS (Survive 15 Min mode): the mode policy, the
# BossSchedule SURVIVAL PLAN (midbosses with role stages, the Pursuer finale,
# latest start, superseded/finale skips, bounded retries, finale relief), the
# LIST timeline (TimedEventSchedule entries, TimedEventModel deferral / boss
# guard / kind exclusivity / clock jumps), the per-obelisk reward ledger, the
# progression facts (Necropolis from Endless or Survive 15 Min only, the own
# victory metric) and the shipped catalog, plus a purity scan.
# No scene, no autoload: every model compiles and runs before autoloads
# (plain class_name models and preloads). Versioned; never exported.
#
#   policy        mode ids 0/1/2 mirror RunSession; Survive 15 Min flags;
#                 Endless and Survive 5 Min flags unchanged
#   plan          299/300/599/600/899/900 boundaries, role stages 1/2, the
#                 finale only after both midbosses AND 900, finale defeat is
#                 the ONLY settle, nothing after the finale
#   skips         superseded midboss, latest start 13:30, finale-due skip,
#                 0 -> 2000 clock jump, NaN/INF, one event at a time
#   loss_retry    midboss loss -> retry with a full new warning, bounded
#                 attempts -> FAILED; finale loss -> retry, FAILED -> no win
#   relief        a midboss ending at 890 delays the finale to 910; a released
#                 start hold (note_relief) delays it as well; never earlier
#   survival5     the unplanned Survive 5 Min schedule refuses the hunter and
#                 keeps its single finale at 300; Endless keeps its reserved
#                 900 hunter slot
#   timeline      survival15 data: 7 unique, sorted entries; deferral behind
#                 a boss (+15 s), the 30 s boss guard, kind exclusivity,
#                 announce exemption, clock jumps, one start per call, legacy
#                 three-event timeline unchanged
#   obelisk       fresh ledger per obelisk, refused while a cohort lives,
#                 reward keys remembered (never paid twice)
#   facts         ProgressRun hunter fact: Endless and Survive 15 Min yes,
#                 Survive 5 Min / mode-less no; own victory metric only;
#                 Endless best time and Survive 5 Min victories untouched
#   catalog       the appended survival15_victory (empty artwork), the
#                 unchanged Necropolis rule/ids, the world excludes Survive
#                 15 Min, unique API names
#   purity        the pure scripts name no autoload
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/survival15_models.gd
# Prints "SECTION <name> checks=N" and "SURVIVAL15 MODELS checks=N
# failures=M sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const Characters := preload("res://scripts/characters/character_catalog.gd")
const BOSS_RULES := "res://data/run/standard_boss_rules.tres"
const LIST_DATA := "res://data/run/survival15_timed_events.tres"
const LEGACY_DATA := "res://data/run/standard_timed_events.tres"
const CATALOG_PATH := "res://data/progression/progression_catalog.tres"
const NECROPOLIS_MAP := "res://data/maps/necropolis.tres"
const PURE_SCRIPTS := ["res://scripts/boss/boss_schedule.gd", "res://scripts/run/run_mode_policy.gd",
	"res://scripts/timed/timed_event_model.gd", "res://scripts/timed/timed_event_schedule.gd",
	"res://scripts/timed/timed_event_entry.gd", "res://scripts/progression/progress_run.gd",
	"res://scripts/progression/achievements/progress_metrics.gd"]
const AUTOLOADS := ["GameAudio", "GameProgress", "RunSession", "GameInput", "GameLocale"]
const SECTION_MINIMUMS := {
	"policy": 24, "plan": 26, "skips": 18, "loss_retry": 18, "relief": 10, "survival5": 12,
	"timeline": 40, "obelisk": 12, "facts": 22, "catalog": 18, "purity": 7,
}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
# Kinds delivered to the recording sink (facts section).
var _sunk: Array[StringName] = []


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
	_run.call_deferred()


func _run() -> void:
	_test_policy()
	_test_plan()
	_test_skips()
	_test_loss_retry()
	_test_relief()
	_test_survival5()
	_test_timeline()
	_test_obelisk()
	_test_facts()
	_test_catalog()
	_test_purity()
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count < int(SECTION_MINIMUMS[name_value]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
		else:
			complete += 1
	print("SURVIVAL15 MODELS checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func rules() -> BossEventRules:
	return load(BOSS_RULES) as BossEventRules


func planned(times: Variant = null, latest: float = -1.0) -> BossSchedule:
	# The exact BossDirector order: apply_mode_policy (finale lead 0), then
	# apply_survival_plan, then apply_hunter_policy (finale due = first event).
	var policy := RunModePolicy.for_mode(RunModePolicy.MODE_SURVIVAL_15)
	var schedule := BossSchedule.new(rules(), true, policy.survival_seconds)
	schedule.set_finale_lead(policy.finale_lead_seconds)
	var plan_times: PackedFloat64Array = policy.midboss_times if times == null else PackedFloat64Array(times)
	schedule.enable_survival_plan(plan_times, latest if latest > 0.0 else policy.midboss_latest_start,
		policy.finale_relief_seconds, policy.midboss_max_attempts)
	schedule.enable_hunter(schedule.first_event_time(), -1.0, schedule.rules.hunter_retry_seconds,
		schedule.rules.hunter_max_attempts)
	return schedule


func free_context(next_boss: float = INF) -> Dictionary:
	return {"boss_busy": false, "resume_at": 0.0, "next_boss": next_boss, "kind_busy": {}}


func list_model(finale: float = 900.0) -> TimedEventModel:
	return TimedEventModel.new(load(LIST_DATA) as TimedEventSchedule, finale)


# ----------------------------------------------------------------- policy --

func _test_policy() -> void:
	begin("policy")
	check(RunModePolicy.MODE_ENDLESS == 0 and RunModePolicy.MODE_SURVIVAL == 1 and RunModePolicy.MODE_SURVIVAL_15 == 2,
		"mode ids 0/1 unchanged, Survive 15 Min appended as 2")
	var s15 := RunModePolicy.for_mode(RunModePolicy.MODE_SURVIVAL_15)
	check(s15.is_survival_15() and not s15.is_survival(), "no blanket is_survival semantic for the new mode")
	check(s15.timed_victory and s15.secured_finale and s15.hunter_finale and s15.hunter_event, "timed victory, secured finale, Pursuer finale")
	check(is_equal_approx(s15.survival_seconds, 900.0) and is_equal_approx(s15.finale_lead_seconds, 0.0), "900 s with finale lead 0")
	check(is_equal_approx(s15.director_pacing_scale, 1.0), "director pacing x1 (not the Survive 5 Min x2)")
	check(not s15.optional_events and s15.timed_events, "no optional events; the shared timeline owner")
	check(Array(s15.excluded_upgrade_stats) == ["insight_rank"], "Dune Sight excluded")
	check(s15.midboss_times.size() == 2 and is_equal_approx(s15.midboss_times[0], 300.0)
		and is_equal_approx(s15.midboss_times[1], 600.0), "midbosses at 5:00 and 10:00")
	check(is_equal_approx(s15.midboss_latest_start, 810.0), "latest midboss start 13:30")
	check(is_equal_approx(s15.finale_relief_seconds, 20.0) and s15.midboss_max_attempts == 3, "20 s relief, 3 attempts")
	check(s15.scheduled_boss_chest_levels == 1 and not s15.boss_chest_insight, "midboss chest: 1 level, no Insight")
	check(s15.timeline == RunModePolicy.TIMELINE_SURVIVAL_15 and s15.progress_mode == &"survival15", "own timeline and progress mode")
	check(LocText.source(s15.hud_objective) == "SURVIVE 15 MIN + SLAY THE PURSUER", "own HUD objective source text")
	var s5 := RunModePolicy.for_mode(RunModePolicy.MODE_SURVIVAL)
	check(s5.is_survival() and s5.timed_victory and not s5.hunter_event and not s5.hunter_finale, "Survive 5 Min: no hunter")
	check(is_equal_approx(s5.director_pacing_scale, 2.0) and s5.survival_seconds < 0.0, "Survive 5 Min: x2, arena duration")
	check(s5.midboss_times.is_empty() and s5.scheduled_boss_chest_levels == 0 and not s5.boss_chest_insight,
		"Survive 5 Min: no plan, finale chest without level")
	check(s5.timeline == RunModePolicy.TIMELINE_SURVIVAL and s5.progress_mode == &"survival", "Survive 5 Min ids unchanged")
	check(s5.hud_objective.is_empty(), "Survive 5 Min keeps the HUD's own text")
	var endless := RunModePolicy.for_mode(RunModePolicy.MODE_ENDLESS)
	check(not endless.timed_victory and not endless.timed_events and endless.optional_events, "Endless unchanged")
	check(endless.hunter_event and not endless.hunter_finale and endless.midboss_times.is_empty(), "Endless hunter, no plan")
	check(endless.scheduled_boss_chest_levels == 1 and endless.boss_chest_insight, "Endless boss chest: level + Insight")
	check(endless.progress_mode == &"endless" and endless.timeline == &"", "Endless progress mode")
	check(is_equal_approx(endless.director_pacing_scale, 1.0), "Endless pacing x1")
	check(s15.snapshot().has("midboss_times") and s15.snapshot().has("progress_mode"), "snapshot reports the new flags")


# ------------------------------------------------------------------- plan --

func _test_plan() -> void:
	begin("plan")
	var schedule := planned()
	check(schedule.plan_mode and schedule.hunter_is_finale and schedule.survival, "planned Survival schedule")
	check(schedule.midbosses.size() == 2, "two midbosses")
	check(is_equal_approx(schedule.hunter_due_time, 900.0) and schedule.hunter_reserved_slot < 0.0,
		"the Pursuer finale due at 900, no reserved Endless slot")
	check(is_equal_approx(schedule.next_event_time, 300.0), "the first midboss at 300")
	check(schedule.due_kind(299.0) == BossSchedule.DueKind.NONE, "299 s: nothing")
	check(schedule.due_kind(300.0) == BossSchedule.DueKind.REGULAR, "300 s: midboss I")
	check(schedule.start_event(300.0) == 1 and schedule.active_midboss == 0 and not schedule.active_is_hunter,
		"midboss I is ROLE stage 1")
	check(schedule.start_event(301.0) == 0, "never a second event")
	check(is_equal_approx(schedule.seconds_until_next(320.0), -1.0), "no countdown during a fight")
	schedule.finish_event(360.0, true)
	check(schedule.midboss_state(0) == BossSchedule.PlanState.DEFEATED, "midboss I defeated")
	check(not schedule.first_boss_defeated and not schedule.finale_settled() and not schedule.finished,
		"a dead midboss never settles the finale")
	check(is_equal_approx(schedule.seconds_until_next(360.0), 240.0), "next: midboss II in 4:00")
	check(schedule.due_kind(599.9) == BossSchedule.DueKind.NONE, "599.9 s: nothing")
	check(schedule.start_event(600.0) == 2 and schedule.active_midboss_stage() == 2, "midboss II is ROLE stage 2 (escalated)")
	schedule.finish_event(650.0, true)
	check(schedule.midboss_state(1) == BossSchedule.PlanState.DEFEATED and schedule.bosses_defeated == 2, "midboss II defeated")
	check(not schedule.survival_requirement_met(900.0) and not schedule.survival_requirement_met(5000.0),
		"two dead midbosses + 900 s (or more) never win")
	check(schedule.due_kind(899.0) == BossSchedule.DueKind.NONE, "899 s: the finale not yet")
	check(schedule.due_kind(900.0) == BossSchedule.DueKind.HUNTER, "900 s: the Pursuer finale")
	check(schedule.start_event(900.0) > 0 and schedule.active_is_hunter, "the finale starts as the hunter event")
	check(not schedule.survival_requirement_met(930.0), "a running finale is no victory (OVERTIME)")
	schedule.finish_event(960.0, true)
	check(schedule.hunter_state == BossSchedule.HunterState.DEFEATED and schedule.first_boss_defeated, "finale defeated")
	check(schedule.finale_settled() and schedule.survival_requirement_met(960.0), "ONLY the finale defeat wins")
	check(schedule.finished and schedule.due_kind(2000.0) == BossSchedule.DueKind.NONE, "nothing after the finale")
	check(is_equal_approx(schedule.seconds_until_next(970.0), -1.0), "no further countdown")
	check(schedule.bosses_defeated == 3 and schedule.bosses_lost == 0, "three genuine defeats")
	var snap := schedule.to_snapshot()
	check(bool(snap.get("plan_mode", false)) and (snap.get("midbosses", []) as Array).size() == 2, "snapshot carries the plan")
	check(not planned().enable_survival_plan(PackedFloat64Array([300.0]), 810.0, 20.0, 3), "a plan is applied only once")


# ------------------------------------------------------------------ skips --

func _test_skips() -> void:
	begin("skips")
	var schedule := planned()
	# Midboss I never started (a start hold) until midboss II's time.
	check(schedule.update_plan(599.0).is_empty(), "599: midboss I still pending")
	var skipped := schedule.update_plan(600.0)
	check(skipped == [0] and StringName(schedule.midbosses[0].reason) == BossSchedule.SKIP_SUPERSEDED,
		"600: midboss I superseded (no stale queue)")
	check(schedule.due_kind(600.0) == BossSchedule.DueKind.REGULAR and schedule.start_event(600.0) == 2,
		"midboss II keeps its OWN role stage 2")
	schedule.finish_event(640.0, true)
	check(schedule.midbosses_skipped == 1, "one visible skip")
	var late := planned()
	late.update_plan(300.0)
	late.start_event(300.0)
	late.finish_event(350.0, true)
	check(late.update_plan(810.0).is_empty() and late.due_kind(810.0) == BossSchedule.DueKind.REGULAR,
		"13:30 exactly: midboss II may still start")
	var late_skip := late.update_plan(810.5)
	check(late_skip == [1] and StringName(late.midbosses[1].reason) == BossSchedule.SKIP_LATEST,
		"after 13:30: midboss II skipped for good")
	check(late.due_kind(811.0) == BossSchedule.DueKind.NONE and not is_finite(late.next_midboss_time()),
		"no midboss left")
	check(is_equal_approx(late.seconds_until_next(811.0), 89.0), "the countdown now names the finale")
	var jump := planned()
	var both := jump.update_plan(2000.0)
	check(both.size() == 2 and jump.midbosses_skipped == 2, "0 -> 2000 s: both midbosses skipped, none caught up")
	check(jump.due_kind(2000.0) == BossSchedule.DueKind.HUNTER, "the finale is due at once")
	check(jump.start_event(2000.0) > 0 and jump.active_is_hunter and jump.start_event(2000.0) == 0,
		"exactly one event starts")
	check(jump.midboss_state(0) == BossSchedule.PlanState.SKIPPED and jump.bosses_defeated == 0 and jump.bosses_lost == 0,
		"a skipped midboss is neither a defeat nor a loss (nothing to reward)")
	var finale_first := planned([300.0, 880.0], 895.0)
	finale_first.update_plan(300.0)
	finale_first.start_event(300.0)
	finale_first.finish_event(320.0, true)
	check(finale_first.due_kind(900.0) == BossSchedule.DueKind.HUNTER, "a due finale beats a not-started midboss")
	check(finale_first.due_midboss(900.0) == -1, "the midboss waits behind the finale")
	var finale_skip := finale_first.update_plan(900.0)
	check(finale_skip == [1] and StringName(finale_first.midbosses[1].reason) == BossSchedule.SKIP_FINALE,
		"a midboss that could only start after the finale is skipped")
	var bad := planned()
	check(bad.update_plan(NAN).is_empty() and bad.due_kind(NAN) == BossSchedule.DueKind.NONE, "NaN: nothing")
	check(bad.due_kind(INF) == BossSchedule.DueKind.NONE and bad.start_event(INF) == 0, "INF: nothing")
	var clipped := planned([300.0, 600.0, 850.0, 950.0])
	check(clipped.midbosses.size() == 3 and clipped.midboss_state(2) == BossSchedule.PlanState.SKIPPED,
		"authored times after the latest start skip at once; times after the finale are dropped")


# ------------------------------------------------------------- loss_retry --

func _test_loss_retry() -> void:
	begin("loss_retry")
	var schedule := planned()
	check(schedule.start_event(300.0) == 1, "midboss I starts")
	schedule.finish_event(310.0, false)
	check(schedule.midboss_state(0) == BossSchedule.PlanState.PENDING and schedule.bosses_lost == 1,
		"a lost midboss is NO kill; re-armed")
	var retry := 310.0 + schedule.rules.survival_retry_seconds
	check(schedule.due_kind(retry - 0.1) == BossSchedule.DueKind.NONE, "retry waits its delay (a new full warning)")
	check(schedule.due_kind(retry) == BossSchedule.DueKind.REGULAR and schedule.start_event(retry) == 1,
		"the retry keeps ROLE stage 1")
	schedule.finish_event(retry + 5.0, false)
	var third := retry + 5.0 + schedule.rules.survival_retry_seconds
	check(schedule.start_event(third) == 1, "third (last) attempt")
	schedule.finish_event(third + 5.0, false)
	check(schedule.midboss_state(0) == BossSchedule.PlanState.FAILED and schedule.midbosses_failed == 1,
		"attempts exhausted: FAILED, visible, no reward")
	check(int(schedule.midbosses[0].attempts) == 3, "bounded attempts (3)")
	check(schedule.bosses_defeated == 0 and not schedule.finale_settled(), "nothing was won")
	check(schedule.bosses_lost == 3 and is_equal_approx(schedule.next_midboss_time(), 600.0),
		"three losses counted; the failed midboss never re-enters the queue")
	check(schedule.due_kind(600.0) == BossSchedule.DueKind.REGULAR, "midboss II still arrives")
	var finale := planned()
	finale.update_plan(2000.0)
	var t := 900.0
	for attempt in range(finale.rules.hunter_max_attempts):
		check(finale.start_event(maxf(t, finale.hunter_retry_at)) > 0 and finale.active_is_hunter,
			"finale attempt %d starts" % (attempt + 1))
		t = maxf(t, finale.hunter_retry_at) + 3.0
		finale.finish_event(t, false)
	check(finale.hunter_state == BossSchedule.HunterState.FAILED and finale.finale_failed(), "finale attempts exhausted: FAILED")
	check(not finale.finale_settled() and not finale.survival_requirement_met(5000.0), "a failed finale never wins")
	check(finale.hunter_losses == finale.rules.hunter_max_attempts and finale.bosses_defeated == 0, "losses counted, no defeat")
	check(finale.due_kind(9000.0) == BossSchedule.DueKind.NONE, "no further event after FAILED")
	var config := planned()
	check(config.fail_hunter("configuration: test") and config.finale_failed(), "a configuration failure fails the finale")


# ---------------------------------------------------------------- relief --

func _test_relief() -> void:
	begin("relief")
	var schedule := planned()
	schedule.start_event(300.0)
	schedule.finish_event(330.0, true)
	schedule.start_event(600.0)
	schedule.finish_event(890.0, true)
	check(is_equal_approx(schedule.finale_relief_until, 910.0), "midboss II ended at 890: relief until 910")
	check(schedule.is_hunter_pending(900.0) and schedule.due_kind(900.0) == BossSchedule.DueKind.NONE,
		"900: the finale is visibly pending, no warning yet")
	check(schedule.due_kind(909.9) == BossSchedule.DueKind.NONE, "909.9: still relief")
	check(schedule.due_kind(910.0) == BossSchedule.DueKind.HUNTER, "910: the finale warning may start")
	check(is_equal_approx(schedule.seconds_until_next(900.0), 10.0), "the countdown includes the relief")
	check(schedule.start_event(910.0) > 0 and schedule.active_is_hunter and schedule.active_midboss == -1,
		"after the relief the FINALE (never a stale midboss) starts")
	var hold := planned()
	hold.update_plan(2000.0)
	hold.note_relief(930.0)
	check(hold.due_kind(949.0) == BossSchedule.DueKind.NONE and hold.due_kind(950.0) == BossSchedule.DueKind.HUNTER,
		"a released start hold (cohort) gives 20 s relief")
	hold.note_relief(900.0)
	check(is_equal_approx(hold.finale_relief_until, 950.0), "relief never shrinks")
	var endless := BossSchedule.new(rules(), false, 300.0)
	endless.note_relief(100.0)
	check(is_equal_approx(endless.finale_relief_until, 0.0), "no relief outside a plan (Endless unchanged)")
	var early := planned()
	early.start_event(300.0)
	early.finish_event(320.0, true)
	check(early.finale_relief_until < 900.0 and early.due_kind(900.0) == BossSchedule.DueKind.HUNTER,
		"an early midboss end never delays the 900 finale")


# ------------------------------------------------------------- survival5 --

func _test_survival5() -> void:
	begin("survival5")
	var schedule := BossSchedule.new(rules(), true, 300.0)
	check(schedule.set_finale_lead(0.0) and is_equal_approx(schedule.next_event_time, 300.0), "Survive 5 Min finale at 300")
	check(not schedule.enable_hunter(900.0, -1.0, 8.0, 3), "an unplanned Survival schedule refuses the hunter")
	check(not schedule.plan_mode and not schedule.hunter_is_finale, "no plan, no hunter finale")
	check(schedule.start_event(300.0) == 1 and not schedule.active_is_hunter, "the Abomination finale starts")
	schedule.finish_event(330.0, true)
	check(schedule.finale_settled() and schedule.survival_requirement_met(330.0) and schedule.finished,
		"its kill settles the finale exactly as shipped")
	var lost := BossSchedule.new(rules(), true, 300.0)
	lost.set_finale_lead(0.0)
	lost.start_event(300.0)
	lost.finish_event(310.0, false)
	check(is_equal_approx(lost.next_event_time, 310.0 + lost.rules.survival_retry_seconds), "Survive 5 Min retry unchanged")
	var endless := BossSchedule.new(rules(), false, 300.0)
	check(not endless.enable_survival_plan(PackedFloat64Array([300.0]), 810.0, 20.0, 3), "Endless refuses a plan")
	check(endless.enable_hunter(900.0, 900.0, 8.0, 3) and not endless.hunter_is_finale, "Endless hunter is not a finale")
	check(endless.is_slot_reserved(900.0) and is_equal_approx(endless.slot_at_or_after(850.0), 1200.0),
		"the Endless 900 slot stays reserved")
	check(not endless.survival_requirement_met(5000.0), "Endless has no Survival victory")
	var started := BossSchedule.new(rules(), true, 900.0)
	check(started.start_event(started.next_event_time) == 1, "an unplanned Survival event started")
	check(not started.enable_survival_plan(PackedFloat64Array([300.0]), 810.0, 20.0, 3), "no plan after an event started")


# --------------------------------------------------------------- timeline --

func _test_timeline() -> void:
	begin("timeline")
	var source := load(LIST_DATA) as TimedEventSchedule
	check(source != null and source.is_list(), "the Survive 15 Min data is a list timeline")
	var data := source.sanitized()
	check(data.entries.size() == 7, "seven authored events")
	var ids := {}
	var times: Array[float] = []
	for entry in data.entries:
		ids[entry.id] = true
		times.append(entry.time)
	check(ids.size() == 7, "unique event ids")
	check(times == [120.0, 195.0, 390.0, 480.0, 690.0, 780.0, 870.0], "2:00, 3:15, 6:30, 8:00, 11:30, 13:00, 14:30")
	var ring_2 := data.entry_for(&"runner_ring_2")
	check(ring_2 != null and ring_2.kind == TimedEventEntry.Kind.RING and ring_2.ring_count == 24, "Runner ring II: 24")
	var ring_1 := data.entry_for(&"runner_ring_1")
	check(ring_1 != null and ring_1.ring_count == 0 and data.ring_count == 18, "Runner ring I: the existing 18")
	var vultures_2 := data.entry_for(&"vulture_wave_2")
	check(vultures_2 != null and vultures_2.vulture_subwaves == 5 and vultures_2.vulture_max_alive == 8,
		"Vulture wave II: 5 subwaves, at most 8 alive")
	var obelisk_1 := data.entry_for(&"cursed_obelisk_1")
	var obelisk_2 := data.entry_for(&"cursed_obelisk_2")
	check(obelisk_1 != null and is_equal_approx(obelisk_1.close_seconds, 280.0), "obelisk I closes unresolved at 4:40")
	check(obelisk_2 != null and is_equal_approx(obelisk_2.close_seconds, 570.0), "obelisk II closes unresolved at 9:30")
	check(obelisk_1.reward_key != obelisk_2.reward_key and obelisk_1.reward_key.begins_with("timed_obelisk:"),
		"unique obelisk reward keys")
	check(data.entry_for(&"pursuer_announce").kind == TimedEventEntry.Kind.ANNOUNCE, "the 14:30 announcement")
	check(data.boss_hold_for_cohort and is_equal_approx(data.after_boss_delay_seconds, 15.0)
		and is_equal_approx(data.boss_guard_seconds, 30.0), "cohort hold, 15 s after a boss, 30 s guard")
	var dup := TimedEventSchedule.new()
	for index in range(3):
		var entry := TimedEventEntry.new()
		entry.id = &"same"
		entry.time = 100.0 + float(index)
		dup.entries.append(entry)
	check(dup.sanitized().entries.size() == 1, "a duplicate id is dropped, never merged")
	var oversize := TimedEventEntry.new()
	oversize.id = &"big"
	oversize.ring_count = 999
	oversize.vulture_max_alive = 99
	var clamped := oversize.sanitized_copy(24, 6, 3, 8)
	check(clamped.ring_count == 24 and clamped.vulture_max_alive == 8, "overrides clamped to the absolute bounds")
	# Model: one start per call, boundaries.
	var model := list_model()
	check(model.list_mode and model.events.size() == 7, "the list model holds all seven")
	check(model.next_start(119.9, free_context()) == &"", "119.9: nothing")
	check(model.next_start(120.0, free_context(300.0)) == &"runner_ring_1", "2:00: Runner ring I")
	check(model.mark_started(&"runner_ring_1", 120.0) and not model.mark_started(&"runner_ring_1", 121.0), "started once")
	check(model.next_start(150.0, free_context(300.0)) == &"", "nothing else before 3:15")
	# Deferral behind a boss.
	var deferred := list_model()
	for id: StringName in [&"runner_ring_1", &"cursed_obelisk_1"]:
		deferred.mark_started(id, 1.0)
	var busy := {"boss_busy": true, "resume_at": 0.0, "next_boss": 600.0, "kind_busy": {}}
	check(deferred.next_start(390.0, busy) == &"" and deferred.next_start(405.0, busy) == &"",
		"a Vulture wave never starts during a boss event")
	check(deferred.phase_of(&"vulture_wave_1") == TimedEventModel.Phase.PENDING, "deferred, not missed while the boss runs")
	var after := {"boss_busy": false, "resume_at": 415.0, "next_boss": 600.0, "kind_busy": {}}
	check(deferred.next_start(414.0, after) == &"", "boss ended at 400: waits 15 active seconds")
	check(deferred.next_start(420.0, after) == &"vulture_wave_1", "then starts (grace counts from the resume time)")
	# A stale event (already beyond its grace when the boss runs) is never
	# resurrected after the boss: no catch-up start.
	var stale := list_model()
	var boss_on := {"boss_busy": true, "resume_at": 0.0, "next_boss": 600.0, "kind_busy": {}}
	check(stale.next_start(300.0, boss_on) == &"" and stale.reason_of(&"runner_ring_1") == TimedEventModel.MISS_LATE
		and stale.reason_of(&"cursed_obelisk_1") == TimedEventModel.MISS_LATE, "events stale before the deferral are MISSED")
	check(stale.next_start(395.0, boss_on) == &"" and stale.phase_of(&"vulture_wave_1") == TimedEventModel.Phase.PENDING,
		"an event that became due DURING the boss is deferred")
	check(stale.next_start(420.0, after) == &"vulture_wave_1", "after the relief only that deferred event starts")
	# The boss guard.
	var guarded := list_model()
	for id: StringName in [&"runner_ring_1", &"cursed_obelisk_1", &"vulture_wave_1"]:
		guarded.mark_started(id, 1.0)
	# Obelisk II became due while midboss II's predecessor fight ran long
	# (deferred), the fight ended at 560 (resume 575), midboss II is at 600.
	check(guarded.next_start(485.0, {"boss_busy": true, "resume_at": 0.0, "next_boss": 600.0, "kind_busy": {}}) == &"",
		"obelisk II deferred behind a boss (due inside its grace)")
	var near := {"boss_busy": false, "resume_at": 575.0, "next_boss": 600.0, "kind_busy": {}}
	check(guarded.next_start(576.0, near) == &"", "an event inside the 30 s boss guard does not start")
	check(guarded.phase_of(&"cursed_obelisk_2") == TimedEventModel.Phase.MISSED
		and guarded.reason_of(&"cursed_obelisk_2") == TimedEventModel.MISS_BOSS_GUARD, "it is skipped instead of stacked")
	check(guarded.drain_missed() == [&"cursed_obelisk_2"] and guarded.drain_missed().is_empty(), "one visible notice, once")
	# Kind exclusivity.
	var kinds := list_model()
	for id: StringName in [&"runner_ring_1", &"cursed_obelisk_1", &"vulture_wave_1"]:
		kinds.mark_started(id, 1.0)
	var obelisk_busy := {"boss_busy": false, "resume_at": 0.0, "next_boss": 600.0,
		"kind_busy": {TimedEventEntry.Kind.OBELISK: true}}
	check(kinds.next_start(480.0, obelisk_busy) == &"", "obelisk II waits while obelisk I's cohort lives")
	check(kinds.phase_of(&"cursed_obelisk_2") == TimedEventModel.Phase.PENDING, "still pending inside its grace")
	check(kinds.next_start(491.0, obelisk_busy) == &"" and kinds.reason_of(&"cursed_obelisk_2") == TimedEventModel.MISS_LATE,
		"after its grace it is skipped as late before the busy-kind check")
	# Announcement exemption.
	var announce := list_model()
	for id in announce.event_ids():
		if id != &"pursuer_announce":
			announce.mark_started(id, 1.0)
	var finale_busy := {"boss_busy": true, "resume_at": 0.0, "next_boss": 900.0, "kind_busy": {}}
	check(announce.next_start(870.0, finale_busy) == &"pursuer_announce", "the announcement ignores the boss and the guard")
	# Clock jumps.
	var jump := list_model()
	check(jump.next_start(2000.0, free_context()) == &"", "0 -> 2000 s: nothing is caught up")
	var all_missed := true
	for id in jump.event_ids():
		all_missed = all_missed and jump.phase_of(id) == TimedEventModel.Phase.MISSED
	check(all_missed, "every overdue event is MISSED")
	var hitch := list_model()
	check(hitch.next_start(129.0, free_context()) == &"runner_ring_1", "a 9 s hitch inside the grace still starts ONE event")
	check(hitch.next_start(129.0, free_context()) == &"runner_ring_1" and hitch.starts == 0,
		"next_start alone never starts anything (one start per frame by mark_started)")
	var short := list_model(300.0)
	check(short.phase_of(&"vulture_wave_1") == TimedEventModel.Phase.MISSED
		and short.reason_of(&"vulture_wave_1") == TimedEventModel.MISS_FINALE, "events at/after the finale never start")
	check(short.close_pending() > 0 and short.phase_of(&"cursed_obelisk_1") == TimedEventModel.Phase.MISSED,
		"the finale closes every pending event")
	# Legacy (Survive 5 Min) unchanged.
	var legacy := TimedEventModel.new(load(LEGACY_DATA) as TimedEventSchedule, 300.0)
	check(not legacy.list_mode and legacy.events.size() == 3, "legacy: three fixed events")
	check(legacy.event_ids() == [TimedEventModel.EVENT_RING, TimedEventModel.EVENT_OBELISK, TimedEventModel.EVENT_VULTURES],
		"legacy ids unchanged")
	check(legacy.next_start(90.0, {"boss_busy": true}) == TimedEventModel.EVENT_RING, "legacy ignores the list context")
	check(legacy.kind_of(TimedEventModel.EVENT_OBELISK) == TimedEventEntry.Kind.OBELISK, "legacy kinds mapped")
	check(legacy.next_start(500.0) == &"" and legacy.drain_missed().is_empty(), "legacy misses stay silent (as shipped)")


# ---------------------------------------------------------------- obelisk --

func _test_obelisk() -> void:
	begin("obelisk")
	var model := list_model()
	check(model.begin_cohort(2), "obelisk I cohort")
	check(model.register_member(0, 11) and model.register_member(1, 12), "two guardians")
	check(not model.reset_obelisk() and model.is_cohort_live(), "a live cohort is never reset (accepted fight)")
	model.record_kill(11)
	model.record_kill(12)
	check(model.cohort_state == TimedEventModel.Cohort.CLEARED, "cleared")
	check(model.claim_reward("timed_obelisk:cursed_obelisk_1"), "obelisk I pays once")
	check(not model.claim_reward("timed_obelisk:cursed_obelisk_1"), "never twice")
	check(model.reset_obelisk() and model.cohort_state == TimedEventModel.Cohort.NONE and is_zero_approx(model.hold_charge),
		"a fresh ledger for obelisk II")
	check(model.begin_cohort(2) and model.register_member(0, 21) and model.register_member(1, 22), "obelisk II cohort")
	model.record_kill(21)
	model.record_kill(22)
	check(not model.claim_reward("timed_obelisk:cursed_obelisk_1"), "obelisk I's key is remembered for the run")
	check(model.claim_reward("timed_obelisk:cursed_obelisk_2"), "obelisk II pays under its own key")
	check(not model.claim_reward("timed_obelisk:cursed_obelisk_2"), "and only once")
	check((model.snapshot().get("claimed_keys", []) as Array).size() == 2, "two distinct keys claimed")
	var legacy := TimedEventModel.new(load(LEGACY_DATA) as TimedEventSchedule, 300.0)
	legacy.begin_cohort(2)
	legacy.register_member(0, 1)
	legacy.register_member(1, 2)
	legacy.record_kill(1)
	legacy.record_kill(2)
	check(legacy.claim_reward() and not legacy.claim_reward(), "legacy single claim unchanged")
	var hold := list_model()
	check(not hold.advance_hold(true, 100.0) and is_equal_approx(hold.hold_charge, TimedEventModel.MAX_HOLD_STEP),
		"one long frame never completes the 12 s hold")


# ------------------------------------------------------------------ facts --

func _sink_ok(_progress: ProgressRun, _kind: StringName, _payload: Dictionary) -> bool:
	return true


func _sink_record(_progress: ProgressRun, kind: StringName, _payload: Dictionary) -> bool:
	_sunk.append(kind)
	return true


func _test_facts() -> void:
	begin("facts")
	var s15 := ProgressRun.new(1, {"character_id": &"gunslinger", "mode": &"survival15", "starting_map_id": &"desert_dunes"},
		_sink_ok)
	s15.record_kill(&"dune_abomination", 300, true)
	s15.record_scheduled_boss(300)
	check(not s15.record_hunter_victory(300, &"gravebound_pursuer"), "a midboss token cannot be relabelled as the Pursuer")
	check(s15.record_kill(&"gravebound_pursuer", 900, true) and s15.record_scheduled_boss(900), "the finale kill facts")
	check(s15.record_hunter_victory(900, &"gravebound_pursuer"), "Survive 15 Min: the verified hunter fact is accepted")
	check(not s15.record_hunter_victory(900, &"gravebound_pursuer"), "once per run")
	check(not s15.record_milestone(ProgressMetrics.MILESTONE_HUNTER, &"gravebound_pursuer"), "the generic path still refuses it")
	var s5 := ProgressRun.new(2, {"character_id": &"gunslinger", "mode": &"survival"}, _sink_ok)
	s5.record_kill(&"gravebound_pursuer", 5, true)
	s5.record_scheduled_boss(5)
	check(not s5.record_hunter_victory(5, &"gravebound_pursuer"), "Survive 5 Min can never deliver the hunter fact")
	var unknown := ProgressRun.new(3, {"character_id": &"gunslinger"}, _sink_ok)
	unknown.record_kill(&"gravebound_pursuer", 6, true)
	unknown.record_scheduled_boss(6)
	check(not unknown.record_hunter_victory(6, &"gravebound_pursuer"), "a mode-less run is refused")
	var endless := ProgressRun.new(4, {"character_id": &"gunslinger", "mode": &"endless"}, _sink_ok)
	endless.record_kill(&"gravebound_pursuer", 7, true)
	endless.record_scheduled_boss(7)
	check(endless.record_hunter_victory(7, &"gravebound_pursuer"), "Endless still delivers it (unchanged)")
	check(ProgressMetrics.hunter_mode_allowed(&"endless") and ProgressMetrics.hunter_mode_allowed(&"survival15")
		and not ProgressMetrics.hunter_mode_allowed(&"survival") and not ProgressMetrics.hunter_mode_allowed(&""),
		"HUNTER_VICTORY_MODES: Endless and Survive 15 Min only")
	check(ProgressMetrics.MODE_SURVIVAL_15 == RunModePolicy.PROGRESS_SURVIVAL_15, "policy and metrics agree on the id")
	var profile := ProfileData.create(ProfileOwner.local_owner())
	var win := {"character_id": &"gunslinger", "mode": &"survival15", "victory": true, "survival_requirement_met": true,
		"elapsed": 960.0, "kills": 500, "bosses_defeated": 3}
	ProgressMetrics.apply_run_result(profile, win)
	check(profile.get_counter(ProgressMetrics.SURVIVAL15_VICTORIES) == 1, "a verified win feeds its own counter")
	check(profile.get_counter(ProgressMetrics.SURVIVAL_VICTORIES) == 0
		and not profile.set_has(ProgressMetrics.SURVIVAL_VICTORY_CHARACTERS, &"gunslinger"),
		"never the Survive 5 Min victories or roster")
	check(profile.get_best(ProgressMetrics.ENDLESS_BEST_SECONDS) == 0, "never the Endless best time")
	check(profile.get_counter(ProgressMetrics.RUNS_COMPLETED) == 1 and profile.get_counter(ProgressMetrics.ENEMIES_DEFEATED) == 500,
		"mode-neutral real facts still count")
	var forged := ProfileData.create(ProfileOwner.local_owner())
	ProgressMetrics.apply_run_result(forged, {"character_id": &"gunslinger", "mode": &"survival15", "victory": true,
		"survival_requirement_met": false, "elapsed": 900.0})
	check(forged.get_counter(ProgressMetrics.SURVIVAL15_VICTORIES) == 0, "no win without the real requirement (timer only)")
	var five := ProfileData.create(ProfileOwner.local_owner())
	ProgressMetrics.apply_run_result(five, {"character_id": &"gunslinger", "mode": &"survival", "victory": true,
		"survival_requirement_met": true, "elapsed": 300.0})
	check(five.get_counter(ProgressMetrics.SURVIVAL_VICTORIES) == 1 and five.get_counter(ProgressMetrics.SURVIVAL15_VICTORIES) == 0,
		"Survive 5 Min wins stay its own")
	var runtime := ProfileData.create(ProfileOwner.local_owner())
	ProgressMetrics.apply_runtime(runtime, {"mode": &"survival15", "elapsed": 900, "kills": 10}, {})
	check(runtime.get_best(ProgressMetrics.ENDLESS_BEST_SECONDS) == 0, "runtime facts never raise the Endless best")
	check(ProgressMetrics.kind_of(ProgressMetrics.SURVIVAL15_VICTORIES) == ProgressMetrics.Kind.COUNTER, "a COUNTER metric")
	check(ProgressMetrics.is_known(&"survival15_victories"), "a supported metric id")
	# A debug-fixture (tainted) Survive 15 Min run: the genuine-looking fact is
	# recorded locally but NOTHING reaches the sink (no unlock from debug).
	_sunk.clear()
	var tainted := ProgressRun.new(5, {"character_id": &"gunslinger", "mode": &"survival15", "eligible": false,
		"taint_reason": "debug_fixture"}, _sink_record)
	tainted.record_kill(&"gravebound_pursuer", 8, true)
	tainted.record_scheduled_boss(8)
	check(not tainted.record_hunter_victory(8, &"gravebound_pursuer") and _sunk.is_empty(),
		"a tainted (debug) Survive 15 Min run commits no hunter fact")
	# A finished or abandoned run accepts no late (stale) finale fact.
	var stale := ProgressRun.new(6, {"character_id": &"gunslinger", "mode": &"survival15"}, _sink_ok)
	stale.record_kill(&"gravebound_pursuer", 9, true)
	stale.record_scheduled_boss(9)
	stale.abandon()
	check(not stale.record_hunter_victory(9, &"gravebound_pursuer"), "an abandoned run refuses a stale finale fact")
	# The accepted fact feeds the EXISTING hunter achievement and the EXISTING
	# Necropolis unlock (same ids, same rule), whatever allowed mode sent it.
	var earned := ProfileData.create(ProfileOwner.local_owner())
	ProgressMetrics.apply_milestone(earned, ProgressMetrics.MILESTONE_HUNTER, &"gravebound_pursuer")
	var granted: Dictionary = ProgressionRules.evaluate(earned, load(CATALOG_PATH) as ProgressionCatalog)
	check((granted.get("achievements", []) as Array).has(&"hunter_becomes_hunted")
		and (granted.get("unlocks", []) as Array).has(&"starting_map.necropolis"),
		"the verified fact grants the existing achievement AND the existing Necropolis unlock")


# ---------------------------------------------------------------- catalog --

func _test_catalog() -> void:
	begin("catalog")
	var catalog := load(CATALOG_PATH) as ProgressionCatalog
	check(catalog != null, "the shipped catalog loads")
	var character_ids: Array = []
	for definition: CharacterDefinition in Characters.DEFINITIONS:
		character_ids.append(definition.id)
	check(catalog.validate(character_ids).is_empty(), "the catalog validates cleanly")
	var ids: Array[StringName] = []
	for definition in catalog.achievements:
		ids.append(definition.id)
	check(ids.size() == 16 and ids[15] == &"survival15_victory", "survival15_victory is APPENDED last")
	check(ids[14] == &"hunter_becomes_hunted" and ids[1] == &"survival_victory", "existing ids and order unchanged")
	var mine := catalog.get_achievement(&"survival15_victory")
	check(mine != null and mine.metric == &"survival15_victories" and mine.goal == 1, "its rule: one verified win")
	check(mine.icon == null and mine.has_icon_pair()
		and mine.achieved_icon.resource_path == "res://assets/ui/achievements/ACH_GRAVE_SURVIVOR_ACHIEVED.png"
		and mine.unachieved_icon.resource_path == "res://assets/ui/achievements/ACH_GRAVE_SURVIVOR_UNACHIEVED.png",
		"its reviewed art pair is linked (no generated or one-icon art)")
	check(mine.validate().is_empty() and AchievementDefinition.is_valid_api_name(mine.platform_api_name), "valid data")
	check(LocText.source(mine.description).contains("15:00") and LocText.source(mine.description).contains("finale boss")
		and not LocText.source(mine.description).contains("Gravebound Pursuer"), "states the exact rule (any world's finale boss)")
	var hunter := catalog.get_achievement(&"hunter_becomes_hunted")
	check(hunter != null and hunter.metric == ProgressMetrics.HUNTER_BOSSES_DEFEATED and hunter.subject == &"gravebound_pursuer",
		"the hunter achievement rule is unchanged")
	check(hunter.platform_api_name == "ACH_HUNTER_BECOMES_HUNTED", "its API name is unchanged")
	check(LocText.source(hunter.description).contains("Endless") and LocText.source(hunter.description).contains("Survive 15 Min"),
		"its text names both allowed modes")
	var rule := catalog.find_unlock(UnlockDefinition.TargetKind.STARTING_MAP, &"necropolis")
	check(rule != null and rule.id == &"starting_map.necropolis" and Array(rule.required_achievements) == [&"hunter_becomes_hunted"],
		"the Necropolis unlock path is the existing one (same ids)")
	check(not rule.default_available, "still earned, never default")
	var map := load(NECROPOLIS_MAP) as MapDefinition
	check(map != null and map.content_ready and not ("excluded_modes" in map),
		"the Necropolis is content-ready for every mode (no mode ban)")
	check(map.locked_hint == hunter.description, "the locked hint matches the rule")
	var api := {}
	for definition in catalog.achievements:
		api[definition.platform_api_name] = true
	check(api.size() == catalog.achievements.size(), "platform API names stay unique")
	var profile := ProfileData.create(ProfileOwner.local_owner())
	profile.add_counter(ProgressMetrics.SURVIVAL15_VICTORIES, 1)
	var grants: Dictionary = ProgressionRules.evaluate(profile, catalog)
	check((grants.get("achievements", []) as Array).has(&"survival15_victory")
		and not (grants.get("achievements", []) as Array).has(&"survival_victory"), "a win grants ONLY its own achievement")
	check(not (grants.get("unlocks", []) as Array).has(&"starting_map.necropolis"), "a win alone never unlocks the Necropolis")


# ----------------------------------------------------------------- purity --

func _test_purity() -> void:
	begin("purity")
	for path: String in PURE_SCRIPTS:
		var text := FileAccess.get_file_as_string(path)
		var code := PackedStringArray()
		for line in text.split("\n"):
			var stripped := line.strip_edges()
			if stripped.begins_with("#"):
				continue
			var hash_at := line.find(" #")
			code.append(line.substr(0, hash_at) if hash_at >= 0 else line)
		var joined := "\n".join(code)
		var named := ""
		for autoload: String in AUTOLOADS:
			if joined.contains(autoload + "."):
				named = autoload
		check(not text.is_empty() and named.is_empty(), "%s names no autoload%s" % [path.get_file(),
			"" if named.is_empty() else " (found %s)" % named])
