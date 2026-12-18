extends SceneTree

# ---------------------------------------------------------------------------
# GRAVEBOUND PURSUER - PURE MODELS: the schedule contract (hunter reservation,
# pending, retries, later slots), the shared hazard shapes, the central
# tuning floors, the run-entry policy and the verified progression facts.
# No scene, no autoload: every model here compiles and runs before autoloads
# (only plain class_name models and preloads). Versioned; never exported.
#
#   boundaries    299/300/600/899/900 with ordinary 300/600 bosses, the 900
#                 slot reserved for the hunter (never the old third boss),
#                 stage counting, later slots 1200/1500 with min gap
#   pending       slow 600 fight across 900, long Cistern-style wait (the
#                 director never starts it), one pending event, strict
#                 priority over an overdue regular slot, no stacking
#   clock_jumps   0 -> 2000 s in one step, 899 -> 1300, NaN/INF
#   loss_retry    lost actor -> retry after hunter_retry_seconds, bounded
#                 attempts -> FAILED, configuration failure -> FAILED, the
#                 reserved slot stays consumed, never a defeat
#   survival      Survival schedules refuse the hunter; the 5-minute finale
#                 contract is unchanged (finale at 300 with lead 0)
#   rules         BossEventRules hunter fields sanitized; PursuerTuning floors
#   shapes        HazardShape SECTOR/LANE/ARC containment, margins, wall
#                 clipping (points AND mesh vertices), bounded meshes
#   ring_gaps     the burial-ring gap math: >= 3 m chord at the inner edge
#   entry_policy  RunEntryPolicy: ready/locked/unready (an unready fixture
#                 copy of the Necropolis)/forged/mismatch
#   facts         ProgressRun: the hunter milestone only through
#                 record_hunter_victory with an accepted boss token, once
#   catalog       the shipped catalog validates; readiness validation
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/gravebound_pursuer_models.gd
# Prints "SECTION <name> checks=N" and "GRAVEBOUND PURSUER MODELS checks=N
# failures=M sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const RunEntryPolicy := preload("res://scripts/progression/unlocks/run_entry_policy.gd")
const UnreadyWorld := preload("res://tests/support/unready_world_fixture.gd")
const CATALOG_PATH := "res://data/progression/progression_catalog.tres"
const TUNING_PATH := "res://data/bosses/gravebound_pursuer_tuning.tres"
const SECTION_MINIMUMS := {
	"boundaries": 22, "pending": 14, "clock_jumps": 8, "loss_retry": 16, "survival": 8, "rules": 16,
	"shapes": 30, "ring_gaps": 10, "entry_policy": 14, "facts": 16, "catalog": 8,
}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}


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
	_test_boundaries()
	_test_pending()
	_test_clock_jumps()
	_test_loss_retry()
	_test_survival()
	_test_rules()
	_test_shapes()
	_test_ring_gaps()
	_test_entry_policy()
	_test_facts()
	_test_catalog()
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count < int(SECTION_MINIMUMS[name_value]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
		else:
			complete += 1
	print("GRAVEBOUND PURSUER MODELS checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func endless() -> BossSchedule:
	var schedule := BossSchedule.new(load("res://data/run/standard_boss_rules.tres") as BossEventRules, false, 300.0)
	var rules := schedule.rules
	schedule.enable_hunter(rules.hunter_due_seconds, rules.hunter_replaces_slot, rules.hunter_retry_seconds,
		rules.hunter_max_attempts)
	return schedule


func fight(schedule: BossSchedule, start: float, end: float) -> int:
	# A regular or hunter event that starts at `start` and is won at `end`.
	var stage := schedule.start_event(start)
	if stage > 0:
		schedule.finish_event(end, true)
	return stage


# ------------------------------------------------------------- boundaries --

func _test_boundaries() -> void:
	begin("boundaries")
	var schedule := endless()
	check(schedule.is_hunter_enabled() and schedule.hunter_state == BossSchedule.HunterState.WAITING,
		"the shipped rules arm the hunter")
	check(is_equal_approx(schedule.hunter_due_time, 900.0) and is_equal_approx(schedule.hunter_reserved_slot, 900.0),
		"due at 900 active seconds, the 900 slot reserved")
	check(is_equal_approx(schedule.next_event_time, 300.0), "the first Abomination still at 300")
	check(not schedule.is_due(299.0) and schedule.due_kind(299.0) == BossSchedule.DueKind.NONE, "299 s: nothing due")
	check(schedule.due_kind(300.0) == BossSchedule.DueKind.REGULAR, "300 s: the regular Abomination")
	var stage := schedule.start_event(300.0)
	check(stage == 1 and not schedule.active_is_hunter, "300 s starts regular stage 1")
	check(schedule.due_kind(301.0) == BossSchedule.DueKind.NONE and schedule.start_event(301.0) == 0,
		"no second event while one is active")
	schedule.finish_event(340.0, true)
	check(is_equal_approx(schedule.next_event_time, 600.0), "the next regular slot is 600")
	check(schedule.due_kind(599.0) == BossSchedule.DueKind.NONE, "599 s: nothing")
	stage = schedule.start_event(600.0)
	check(stage == 2 and not schedule.active_is_hunter, "600 s starts regular stage 2")
	schedule.finish_event(650.0, true)
	check(not is_equal_approx(schedule.next_event_time, 900.0) and is_equal_approx(schedule.next_event_time, 1200.0),
		"after the 600 boss the reserved 900 slot is skipped: next regular 1200")
	check(schedule.is_slot_reserved(900.0) and not schedule.is_slot_reserved(1200.0), "only 900 is reserved")
	check(schedule.due_kind(899.0) == BossSchedule.DueKind.NONE and not schedule.is_hunter_due(899.0), "899 s: nothing")
	check(not schedule.is_hunter_pending(899.999), "899.999 s: the hunter is not pending yet")
	check(schedule.due_kind(900.0) == BossSchedule.DueKind.HUNTER and schedule.is_hunter_pending(900.0),
		"900 s: the hunter is due (by active time)")
	check(not schedule.is_regular_due(900.0), "the regular schedule is not due at 900 (no old third boss)")
	stage = schedule.start_event(900.0)
	check(stage == 3 and schedule.active_is_hunter and schedule.hunter_state == BossSchedule.HunterState.ACTIVE,
		"900 s starts the HUNTER as the third event")
	check(not schedule.is_hunter_due(1000.0) and not schedule.is_due(1000.0), "nothing else during the hunter")
	schedule.finish_event(1000.0, true)
	check(schedule.hunter_state == BossSchedule.HunterState.DEFEATED and schedule.bosses_defeated == 3,
		"the hunter's genuine defeat is recorded once")
	check(is_equal_approx(schedule.next_event_time, 1200.0), "ordinary later slot 1200 after a 1000 s hunter kill")
	check(not schedule.is_hunter_due(5000.0) and not schedule.is_hunter_pending(5000.0), "the hunter never returns (once per run)")
	stage = fight(schedule, 1200.0, 1250.0)
	check(stage == 4 and is_equal_approx(schedule.next_event_time, 1500.0), "1200 stage 4, then 1500 (as shipped)")
	# A hunter that ends close to the next slot pushes it by the min gap.
	var late := endless()
	fight(late, 300.0, 330.0)
	fight(late, 600.0, 640.0)
	late.start_event(900.0)
	late.finish_event(1170.0, true)
	check(is_equal_approx(late.next_event_time, 1500.0), "a hunter kill at 1170 + 60 s gap skips 1200 (no burst)")
	var history_ok := late.start_history.size() == 3 and is_equal_approx(late.start_history[2], 900.0)
	check(history_ok, "start history: 300, 600, 900")


# ---------------------------------------------------------------- pending --

func _test_pending() -> void:
	begin("pending")
	var slow := endless()
	fight(slow, 300.0, 320.0)
	check(slow.start_event(600.0) == 2, "the 600 boss starts")
	check(not slow.is_hunter_due(900.0) and slow.is_hunter_pending(900.0),
		"900 s during a slow 600 fight: pending, not startable (one active event)")
	check(slow.due_kind(950.0) == BossSchedule.DueKind.NONE, "still nothing startable at 950")
	slow.finish_event(980.0, true)
	check(slow.due_kind(980.0) == BossSchedule.DueKind.HUNTER, "the pending hunter is first the moment the fight ends")
	check(is_equal_approx(slow.next_event_time, 1200.0), "the regular next slot stays 1200 (900 reserved)")
	check(slow.start_event(980.5) == 3 and slow.active_is_hunter, "it starts at the first eligible step")
	slow.finish_event(1100.0, true)
	check(is_equal_approx(slow.next_event_time, 1200.0), "1200 remains the next ordinary slot")
	# Long Cistern-style wait: the director never calls start_event while the
	# player is underground; an overdue regular slot must wait behind it.
	var cistern := endless()
	fight(cistern, 300.0, 320.0)
	fight(cistern, 600.0, 620.0)
	check(cistern.is_hunter_pending(1300.0) and cistern.due_kind(1300.0) == BossSchedule.DueKind.HUNTER,
		"at 1300 (past the 1200 slot) the hunter is still the due event")
	check(not cistern.is_regular_due(1300.0), "the overdue 1200 regular slot waits behind the pending hunter")
	check(cistern.seconds_until_next(1300.0) == 0.0, "the HUD countdown says due now")
	cistern.start_event(1400.0)
	cistern.finish_event(1450.0, true)
	check(is_equal_approx(cistern.next_event_time, 1800.0), "after a 1450 hunter kill the next slot is 1800 (no 1200/1500 burst)")
	check(cistern.start_history.size() == 3, "exactly three events: no stacked catch-up")
	var waiting := endless()
	check(is_equal_approx(waiting.seconds_until_next(100.0), 200.0), "HUD next-in counts to the 300 boss first")
	fight(waiting, 300.0, 310.0)
	fight(waiting, 600.0, 610.0)
	check(is_equal_approx(waiting.seconds_until_next(800.0), 100.0), "after 600 the HUD counts down to the hunter (900)")


# ------------------------------------------------------------ clock jumps --

func _test_clock_jumps() -> void:
	begin("clock_jumps")
	var jump := endless()
	check(jump.due_kind(2000.0) == BossSchedule.DueKind.HUNTER, "0 -> 2000 s: the hunter has priority over the overdue 300")
	check(jump.start_event(2000.0) == 1 and jump.active_is_hunter, "the hunter starts as the first event")
	jump.finish_event(2050.0, true)
	check(is_equal_approx(jump.next_event_time, 2400.0), "then one ordinary slot (2400), no burst of 300/600/...")
	check(jump.start_history.size() == 1, "one event only for the jump")
	var mid := endless()
	fight(mid, 300.0, 330.0)
	fight(mid, 600.0, 640.0)
	check(mid.due_kind(1300.0) == BossSchedule.DueKind.HUNTER, "899 -> 1300: hunter first")
	check(not mid.is_due(NAN) and not mid.is_due(INF), "non-finite clocks never start anything")
	mid.start_event(1300.0)
	mid.finish_event(NAN, true)
	check(mid.hunter_state == BossSchedule.HunterState.DEFEATED and is_finite(mid.next_event_time),
		"a non-finite finish time keeps the schedule finite")
	check(mid.next_event_time >= 1200.0, "the next slot stays on the grid")


# ------------------------------------------------------------- loss/retry --

func _test_loss_retry() -> void:
	begin("loss_retry")
	var lost := endless()
	fight(lost, 300.0, 320.0)
	fight(lost, 600.0, 620.0)
	check(lost.start_event(900.0) == 3 and lost.hunter_attempts == 1, "attempt 1 at 900")
	lost.finish_event(910.0, false)
	check(lost.hunter_state == BossSchedule.HunterState.WAITING and lost.hunter_losses == 1 and lost.bosses_defeated == 2,
		"a lost actor is no defeat; the hunter is re-armed")
	check(is_equal_approx(lost.hunter_retry_at, 918.0), "retry after hunter_retry_seconds (8 s)")
	check(not lost.is_hunter_due(917.9) and lost.is_hunter_pending(917.9), "pending but waiting for the retry delay")
	check(lost.due_kind(917.9) == BossSchedule.DueKind.NONE, "the regular schedule does not jump in meanwhile")
	check(lost.start_event(918.0) == 4 and lost.hunter_attempts == 2, "attempt 2 at 918")
	lost.finish_event(920.0, false)
	check(lost.start_event(928.0) == 5 and lost.hunter_attempts == 3, "attempt 3 at 928")
	lost.finish_event(930.0, false)
	check(lost.hunter_state == BossSchedule.HunterState.FAILED and lost.hunter_losses == 3,
		"after hunter_max_attempts (3) the hunter FAILED for the run")
	check(not lost.is_hunter_due(5000.0) and not lost.is_hunter_pending(5000.0), "a failed hunter is never due again")
	check(lost.bosses_defeated == 2 and lost.hunter_failure_reason.length() > 0, "never counted as a defeat; reason kept")
	check(lost.is_slot_reserved(900.0) and is_equal_approx(lost.slot_at_or_after(700.0), 1200.0),
		"the reserved 900 slot stays consumed (no old third boss after a failure)")
	check(lost.due_kind(1200.0) == BossSchedule.DueKind.REGULAR, "ordinary slots continue at 1200")
	var broken := endless()
	check(broken.fail_hunter("configuration test") and broken.hunter_state == BossSchedule.HunterState.FAILED,
		"a configuration failure marks the hunter FAILED at once")
	check(not broken.fail_hunter("again"), "fail_hunter is idempotent")
	check(not broken.is_hunter_due(900.0) and broken.due_kind(900.0) != BossSchedule.DueKind.HUNTER,
		"a failed hunter never becomes due")
	fight(broken, 300.0, 320.0)
	fight(broken, 600.0, 620.0)
	check(is_equal_approx(broken.next_event_time, 1200.0), "and the old third boss still never starts at 900")
	var twice := endless()
	check(not twice.enable_hunter(900.0, 900.0), "the hunter can be armed once")


# --------------------------------------------------------------- survival --

func _test_survival() -> void:
	begin("survival")
	var survival := BossSchedule.new(load("res://data/run/standard_boss_rules.tres") as BossEventRules, true, 300.0)
	check(not survival.enable_hunter(900.0, 900.0) and not survival.is_hunter_enabled(), "Survival refuses the hunter")
	check(survival.set_finale_lead(0.0) and is_equal_approx(survival.next_event_time, 300.0), "the Survival finale stays at 300")
	check(not survival.is_due(299.9) and survival.is_due(300.0), "due exactly at 5:00")
	check(survival.start_event(300.0) == 1 and not survival.active_is_hunter, "the finale is a regular event")
	survival.finish_event(330.0, true)
	check(survival.finished and survival.survival_requirement_met(330.0), "the Survival win rule is unchanged")
	check(not survival.is_due(900.0) and not survival.is_due(5000.0), "no hunter, no 900 event in Survival")
	var policy := RunModePolicy.for_mode(RunModePolicy.MODE_SURVIVAL)
	check(not policy.hunter_event and RunModePolicy.for_mode(RunModePolicy.MODE_ENDLESS).hunter_event,
		"RunModePolicy: hunter only in Endless")
	var disabled := BossSchedule.new(null, false, 300.0)
	disabled.disable_scheduled_events()
	check(not disabled.enable_hunter(900.0, 900.0), "a schedule without events refuses the hunter")


# ------------------------------------------------------------------ rules --

func _test_rules() -> void:
	begin("rules")
	var rules := BossEventRules.new()
	rules.hunter_due_seconds = NAN
	rules.hunter_retry_seconds = -5.0
	rules.hunter_max_attempts = 99
	rules.hunter_spawn_give_up_seconds = INF
	var clean := rules.sanitized()
	check(is_equal_approx(clean.hunter_due_seconds, 900.0), "NaN due falls back to 900")
	check(clean.hunter_retry_seconds >= 1.0, "retry delay floored")
	check(clean.hunter_max_attempts == BossEventRules.HARD_MAX_HUNTER_ATTEMPTS, "attempts capped")
	check(is_finite(clean.hunter_spawn_give_up_seconds) and clean.hunter_spawn_give_up_seconds <= 60.0, "give-up bounded")
	var shipped: BossEventRules = load("res://data/run/standard_boss_rules.tres")
	check(shipped.hunter_map_id == &"desert_dunes" and shipped.hunter_area_id == &"surface", "map 1 surface only")
	var tuning: PursuerTuning = (load(TUNING_PATH) as PursuerTuning).sanitized()
	check(is_equal_approx(tuning.cleave_radius, 5.0) and is_equal_approx(tuning.cleave_arc_degrees, 150.0), "cleave 150 deg / 5 m")
	check(tuning.cleave_windup_seconds >= 1.2 and is_equal_approx(tuning.cleave_active_seconds, 0.25), "cleave windup >= 1.2, active 0.25")
	check(is_equal_approx(tuning.furrow_length, 14.0) and is_equal_approx(tuning.furrow_width, 1.5), "furrow 14 x 1.5 m")
	check(tuning.furrow_warning_seconds >= 1.3, "furrow warning >= 1.3")
	check(tuning.ring_radii == PackedFloat32Array([5.0, 7.0, 9.0]) and tuning.ring_warning_seconds >= 1.4, "rings 5/7/9, warning >= 1.4")
	check(tuning.ring_pieces() <= PursuerTuning.MAX_LIVE_PIECES and tuning.furrow_segments <= PursuerTuning.MAX_LIVE_PIECES,
		"pieces per attack <= 24")
	check(is_equal_approx(tuning.phase2_health_fraction, 0.5) and is_equal_approx(tuning.phase2_approach_speed, 3.8), "phase 2 at 50%, 3.8 m/s")
	var hostile := PursuerTuning.new()
	hostile.cleave_windup_seconds = 0.1
	hostile.furrow_warning_seconds = 0.0
	hostile.ring_warning_seconds = NAN
	hostile.ring_gap_meters = 0.5
	hostile.phase2_approach_speed = 50.0
	hostile.ring_radii = PackedFloat32Array([1.0, 2.0, 3.0, 4.0, 5.0, 6.0])
	var floor_copy := hostile.sanitized()
	check(floor_copy.cleave_windup_seconds >= 1.2 and floor_copy.furrow_warning_seconds >= 1.3
		and floor_copy.ring_warning_seconds >= 1.4, "hostile data can never shorten a warning")
	check(floor_copy.ring_gap_meters >= 3.0, "hostile data can never close the gaps below 3 m")
	check(floor_copy.phase2_approach_speed <= 6.0, "phase-2 speed under the 6 m/s cap")
	check(floor_copy.ring_radii.size() <= PursuerTuning.MAX_RINGS, "ring count bounded")
	var boss: BossDefinition = (load("res://data/bosses/gravebound_pursuer.tres") as BossDefinition).sanitized()
	check(boss.arrival_warning_seconds >= 3.0 and boss.relocate_warning_seconds >= 1.6 and boss.min_emerge_distance >= 9.0,
		"arrival >= 3 s, re-emerge >= 1.6 s, emergence >= 9 m")
	check(is_equal_approx(boss.approach_speed, 3.2) and boss.catch_up_speed <= 6.0, "approach 3.2, catch-up <= 6")
	# x100 enemy-health unit (docs/ARCHITECTURE.md "Enemy health unit x100"): 900 -> 90000.
	check(boss.enemy != null and boss.enemy.max_health == 90000 and is_equal_approx(boss.enemy.radius, 1.25)
		and is_equal_approx(boss.enemy.height, 3.8) and boss.enemy.is_boss, "900 HP, 1.25 m radius, 3.8 m tall, boss-tagged")
	check(is_equal_approx(boss.stage_health_multiplier(1), 1.0), "stage 1 health multiplier 1.0 (900 effective HP)")


# ----------------------------------------------------------------- shapes --

func _test_shapes() -> void:
	begin("shapes")
	var sector := HazardShape.sector(Vector2(10.0, 0.0), 0.0, 5.0, 150.0)
	check(sector.contains_xz(Vector2(14.9, 0.0)) and not sector.contains_xz(Vector2(15.1, 0.0)), "sector reach is exactly 5 m")
	var edge := deg_to_rad(74.0)
	check(sector.contains_xz(Vector2(10.0, 0.0) + Vector2(cos(edge), sin(edge)) * 3.0), "74 deg off-axis is inside")
	var outside := deg_to_rad(76.0)
	check(not sector.contains_xz(Vector2(10.0, 0.0) + Vector2(cos(outside), sin(outside)) * 3.0), "76 deg off-axis is outside")
	check(not sector.contains_xz(Vector2(7.0, 0.0)), "behind the blade is safe")
	check(sector.contains_xz(Vector2(10.0, 0.0)), "the apex is inside")
	check(sector.contains_xz(Vector2(15.1, 0.0), 0.2) and not sector.contains_xz(Vector2(15.3, 0.0), 0.2), "contact margin widens exactly")
	var lane := HazardShape.lane(Vector2.ZERO, PI * 0.5, 2.8, 0.75)
	check(lane.contains_xz(Vector2(0.7, 1.0)) and not lane.contains_xz(Vector2(0.8, 1.0)), "lane half width 0.75")
	check(lane.contains_xz(Vector2(0.0, 2.79)) and not lane.contains_xz(Vector2(0.0, 2.81)), "lane length 2.8")
	check(not lane.contains_xz(Vector2(0.0, -0.01)), "nothing behind the lane start")
	var arc := HazardShape.arc(Vector2.ZERO, 4.5, 5.5, 0.0, PI * 0.5)
	check(arc.contains_xz(Vector2(5.0, 0.01)) and arc.contains_xz(Vector2(0.01, 5.0)), "arc covers 0..90 deg in its band")
	check(not arc.contains_xz(Vector2(4.4, 0.1)) and not arc.contains_xz(Vector2(5.6, 0.1)), "arc band 4.5..5.5")
	check(not arc.contains_xz(Vector2(-5.0, 0.0)) and not arc.contains_xz(Vector2(3.5, -3.5)), "outside the sweep is free")
	var wrapped := HazardShape.arc(Vector2.ZERO, 4.5, 5.5, deg_to_rad(330.0), deg_to_rad(60.0))
	check(wrapped.contains_xz(Vector2(5.0, 0.0)) and wrapped.contains_xz(Vector2(cos(deg_to_rad(-20.0)), sin(deg_to_rad(-20.0))) * 5.0),
		"an arc crossing 0 deg wraps correctly")
	check(not wrapped.contains_xz(Vector2(cos(deg_to_rad(40.0)), sin(deg_to_rad(40.0))) * 5.0), "and ends at 30 deg")
	check(not sector.contains_xz(Vector2(NAN, 0.0)) and not lane.contains_xz(Vector2(INF, 0.0)), "non-finite points are never inside")
	# Wall clipping: a 10 x 10 m room; the sector reaches beyond its east wall.
	var room := Rect2(Vector2(0.0, -5.0), Vector2(12.0, 10.0))
	var clipped := HazardShape.sector(Vector2(10.0, 0.0), 0.0, 5.0, 150.0)
	clipped.clip = room
	check(clipped.contains_xz(Vector2(11.5, 0.0)) and not clipped.contains_xz(Vector2(12.5, 0.0)), "a clipped sector ends at the wall")
	var triangles := clipped.fill_triangles(0.0)
	var inside_rect := true
	for vertex in triangles:
		if vertex.x + 10.0 > 12.0001 or vertex.x + 10.0 < -0.0001 or vertex.z > 5.0001 or vertex.z < -5.0001:
			inside_rect = false
	check(triangles.size() > 0 and triangles.size() % 3 == 0 and inside_rect, "every drawn vertex lies inside the room (mesh == hurt)")
	check(triangles.size() <= HazardShape.MAX_SEGMENTS * 6, "bounded mesh")
	var unclipped := HazardShape.sector(Vector2(10.0, 0.0), 0.0, 5.0, 150.0).fill_triangles(0.0)
	var reach_ok := true
	for vertex in unclipped:
		if Vector2(vertex.x, vertex.z).length() > 5.0001:
			reach_ok = false
	check(reach_ok and unclipped.size() >= 6, "the unclipped fill never draws beyond its reach")
	var rim := sector.rim_triangles(0.0)
	check(rim.size() > 0 and rim.size() % 3 == 0, "the rim mesh exists")
	var arc_fill := arc.fill_triangles(0.0)
	var arc_ok := true
	for vertex in arc_fill:
		var radius := Vector2(vertex.x, vertex.z).length()
		if radius < 4.4999 or radius > 5.5001:
			arc_ok = false
	check(arc_ok and arc_fill.size() > 0, "the arc fill stays inside its band")
	var lane_fill := lane.fill_triangles(0.0)
	check(lane_fill.size() > 0 and lane_fill.size() % 6 == 0, "the lane fill is quads")
	for spot in arc.spike_points(10):
		check(arc.contains_xz(spot + arc.anchor), "arc eruption prop inside the arc")
	var spots := lane.spike_points(10)
	check(spots.size() >= 1 and spots.size() <= 10, "lane props bounded")
	var hostile := HazardShape.new()
	hostile.radius = 1000.0
	hostile.extra_warning = 99.0
	hostile.sweep = -3.0
	var bounded := hostile.sanitized()
	check(bounded.radius <= HazardShape.HARD_MAX_EXTENT and bounded.extra_warning <= HazardShape.HARD_MAX_EXTRA_WARNING
		and bounded.sweep > 0.0, "sanitized shapes are bounded")
	check(is_equal_approx(lane.max_extent(), Vector2(2.8, 0.75).length()) and is_equal_approx(arc.max_extent(), 5.5), "extents")


# -------------------------------------------------------------- ring gaps --

func _test_ring_gaps() -> void:
	begin("ring_gaps")
	var tuning: PursuerTuning = (load(TUNING_PATH) as PursuerTuning).sanitized()
	for ring_radius in tuning.ring_radii:
		var gap := tuning.gap_angle(ring_radius)
		var inner := ring_radius - tuning.ring_band_width * 0.5
		var chord := 2.0 * inner * sin(gap * 0.5)
		check(chord >= 3.0 - 0.001, "ring %.0f m: free chord %.2f m >= 3 m at the inner edge" % [ring_radius, chord])
		var share := TAU / float(tuning.ring_gaps_per_ring)
		check(share - gap > 0.2, "ring %.0f m still has real arcs (%.0f deg each)" % [ring_radius, rad_to_deg(share - gap)])
	# Corridor walk: build the three rings exactly as the boss does (shared
	# gap bearings) and walk from the centre out along the route bearing.
	var bearing := 1.1
	var pieces: Array[HazardShape] = []
	for ring_radius in tuning.ring_radii:
		var gap := tuning.gap_angle(ring_radius)
		var share := TAU / float(tuning.ring_gaps_per_ring)
		for index in range(tuning.ring_gaps_per_ring):
			var center := bearing + share * float(index)
			pieces.append(HazardShape.arc(Vector2.ZERO, ring_radius - tuning.ring_band_width * 0.5,
				ring_radius + tuning.ring_band_width * 0.5, center + gap * 0.5, share - gap))
	var corridor_clear := true
	var shoulder_clear := true
	for step in range(0, 121):
		var distance := float(step) * 0.1
		var along := Vector2(cos(bearing), sin(bearing)) * distance
		var side := Vector2(-sin(bearing), cos(bearing)) * 1.2
		for piece in pieces:
			if piece.contains_xz(along):
				corridor_clear = false
			if distance >= 4.0 and (piece.contains_xz(along + side) or piece.contains_xz(along - side)):
				shoulder_clear = false
	check(corridor_clear, "a straight walk along the route bearing never touches an arc")
	check(shoulder_clear, "the corridor is wider than a body (+/-1.2 m clear) through every ring")
	var annulus_free := true
	for step in range(72):
		var angle := TAU * float(step) / 72.0
		for free_radius in [6.0, 8.0]:
			var point := Vector2(cos(angle), sin(angle)) * float(free_radius)
			for piece in pieces:
				if piece.contains_xz(point):
					annulus_free = false
	check(annulus_free, "the 1 m annuli between the bands are free all around")
	check(pieces.size() == tuning.ring_pieces() and pieces.size() <= PursuerTuning.MAX_LIVE_PIECES, "6 arcs, bounded")


# ----------------------------------------------------------- entry policy --

func _test_entry_policy() -> void:
	begin("entry_policy")
	var catalog: ProgressionCatalog = load(CATALOG_PATH)
	var local := ProfileOwner.local_owner()
	var fresh := ProfileData.create(local)
	check(bool(RunEntryPolicy.check(catalog, fresh, &"desert_dunes").ok), "the Desert Dunes starts")
	check(bool(RunEntryPolicy.check(catalog, fresh, &"desert_dunes", &"desert_dunes").ok), "and matches its arena")
	var locked := RunEntryPolicy.check(catalog, fresh, &"necropolis")
	check(not bool(locked.ok) and locked.reason == RunEntryPolicy.LOCKED, "a locked (ready) Necropolis is refused as locked")
	var earned := ProfileData.create(local)
	ProgressMetrics.apply_milestone(earned, ProgressMetrics.MILESTONE_HUNTER, &"gravebound_pursuer")
	var grants := ProgressionRules.evaluate(earned, catalog)
	check(Array(grants.achievements).has(&"hunter_becomes_hunted") and Array(grants.unlocks).has(&"starting_map.necropolis"),
		"the hunter milestone earns the achievement and the Necropolis unlock together")
	check(UnlockPolicy.is_available(catalog, earned, UnlockDefinition.TargetKind.STARTING_MAP, &"necropolis"),
		"earned: the Necropolis is AVAILABLE")
	check(bool(RunEntryPolicy.check(catalog, earned, &"necropolis").ok), "earned: the ready Necropolis starts")
	check(RunEntryPolicy.is_ready(catalog, &"necropolis") and RunEntryPolicy.is_ready(catalog, &"desert_dunes"), "readiness")
	# Readiness refusals with a genuinely UNREADY fixture world (same rule).
	var unready_catalog := UnreadyWorld.catalog_with_unready(catalog)
	var locked_unready := RunEntryPolicy.check(unready_catalog, fresh, &"necropolis")
	check(not bool(locked_unready.ok) and locked_unready.reason == RunEntryPolicy.UNREADY,
		"fixture: a locked unready world is refused (unready first)")
	var unready := RunEntryPolicy.check(unready_catalog, earned, &"necropolis")
	check(not bool(unready.ok) and unready.reason == RunEntryPolicy.UNREADY, "fixture: earned but in development: still refused")
	check(not bool(RunEntryPolicy.check(unready_catalog, earned, &"necropolis", &"necropolis", true).ok),
		"fixture: no debug bypass for readiness")
	check(not RunEntryPolicy.is_ready(unready_catalog, &"necropolis"), "fixture: unready")
	check(RunEntryPolicy.check(catalog, fresh, &"sunken_cistern").reason == RunEntryPolicy.UNKNOWN, "an area map is no world")
	check(RunEntryPolicy.check(catalog, fresh, &"").reason == RunEntryPolicy.NO_SELECTION, "empty selection refused")
	check(RunEntryPolicy.check(catalog, fresh, &"Bad Id!").reason == RunEntryPolicy.NO_SELECTION, "forged id refused")
	check(RunEntryPolicy.check(catalog, fresh, &"desert_dunes", &"test_badlands").reason == RunEntryPolicy.MISMATCH,
		"an arena serving another world is refused (no silent substitution)")
	check(not RunEntryPolicy.message_for(RunEntryPolicy.UNREADY).is_empty()
		and not RunEntryPolicy.message_for(RunEntryPolicy.LOCKED).is_empty(), "player-facing refusal sentences exist")
	var badlands := (load("res://data/maps/desert_dunes.tres") as MapDefinition).duplicate() as MapDefinition
	badlands.id = &"test_badlands"
	var future := ProgressionCatalog.new()
	future.achievements = catalog.achievements.duplicate()
	var rules: Array[UnlockDefinition] = []
	rules.append_array(catalog.unlocks)
	var lock := UnlockDefinition.new()
	lock.id = &"starting_map.test_badlands"
	lock.target_kind = UnlockDefinition.TargetKind.STARTING_MAP
	lock.target_id = &"test_badlands"
	lock.default_available = false
	lock.required_achievements.append(&"cistern_trial_cleared")
	rules.append(lock)
	future.unlocks = rules
	var maps: Array[MapDefinition] = []
	maps.append_array(catalog.starting_maps)
	maps.append(badlands)
	future.starting_maps = maps
	var locked_ready := RunEntryPolicy.check(future, fresh, &"test_badlands")
	check(not bool(locked_ready.ok) and locked_ready.reason == RunEntryPolicy.LOCKED, "a locked READY world is refused as locked")
	check(bool(RunEntryPolicy.check(future, fresh, &"test_badlands", &"", true).ok), "a debug fixture may bypass a LOCK only")


# ------------------------------------------------------------------ facts --

func _test_facts() -> void:
	begin("facts")
	var delivered: Array = []
	var sink := func(_record: ProgressRun, kind: StringName, payload: Dictionary) -> bool:
		delivered.append([kind, payload.duplicate()])
		return true
	var run := ProgressRun.new(1, {"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"}, sink)
	run.record_kill(&"dune_abomination", 776, true)
	run.record_scheduled_boss(776)
	check(not run.record_hunter_victory(776, &"gravebound_pursuer"), "an Abomination token cannot be relabelled as a Pursuer victory")
	check(not run.record_milestone(ProgressMetrics.MILESTONE_HUNTER, &"gravebound_pursuer"),
		"the generic milestone path refuses the hunter (forged fact)")
	check(not run.record_hunter_victory(777, &"gravebound_pursuer"), "no accepted kill: refused")
	check(run.record_kill(&"gravebound_pursuer", 777, true), "the genuine kill is accepted")
	check(not run.record_hunter_victory(777, &"gravebound_pursuer"), "a kill that is not a scheduled boss: refused")
	check(run.record_scheduled_boss(777), "the scheduled boss fact is accepted")
	check(not run.record_hunter_victory(777, &"dune_abomination"), "only the Pursuer subject is accepted")
	check(not run.record_hunter_victory(778, &"gravebound_pursuer"), "another token: refused")
	var before := delivered.size()
	check(run.record_hunter_victory(777, &"gravebound_pursuer"), "the verified hunter victory is delivered")
	var last: Array = delivered[delivered.size() - 1]
	check(delivered.size() == before + 1 and StringName(last[0]) == ProgressRun.KIND_MILESTONE
		and StringName((last[1] as Dictionary).get("id")) == ProgressMetrics.MILESTONE_HUNTER, "as an IMMEDIATE milestone fact")
	check(not run.record_hunter_victory(777, &"gravebound_pursuer"), "a duplicate death/signal is refused")
	check(run.milestones.has("%s|*" % ProgressMetrics.MILESTONE_HUNTER), "once per run")
	var tainted := ProgressRun.new(2, {"eligible": false, "taint_reason": "debug_fixture"}, sink)
	tainted.record_kill(&"gravebound_pursuer", 5)
	tainted.record_scheduled_boss(5)
	before = delivered.size()
	check(not tainted.record_hunter_victory(5, &"gravebound_pursuer") and delivered.size() == before,
		"a tainted (debug fixture) run commits nothing")
	run.abandon()
	check(not run.record_hunter_victory(777, &"gravebound_pursuer"), "an abandoned run accepts nothing more")
	var profile := ProfileData.create(ProfileOwner.local_owner())
	check(ProgressMetrics.apply_milestone(profile, ProgressMetrics.MILESTONE_HUNTER, &"gravebound_pursuer")
		and profile.get_counter(ProgressMetrics.HUNTER_VICTORIES) == 1
		and profile.set_has(ProgressMetrics.HUNTER_BOSSES_DEFEATED, &"gravebound_pursuer"), "metrics updated")
	check(not ProgressMetrics.is_valid_milestone(ProgressMetrics.MILESTONE_HUNTER, &"thirsting_saint"), "closed subject list")
	check(ProgressMetrics.value_of(profile, ProgressMetrics.SCHEDULED_BOSSES_DEFEATED) == 0,
		"the hunter milestone never fabricates a generic boss total")


# ---------------------------------------------------------------- catalog --

func _test_catalog() -> void:
	begin("catalog")
	var catalog: ProgressionCatalog = load(CATALOG_PATH)
	var problems := catalog.validate([&"gunslinger", &"scattergunner", &"desert_reaper"])
	check(problems.is_empty(), "the shipped catalog validates %s" % str(problems))
	var achievement := catalog.get_achievement(&"hunter_becomes_hunted")
	# The name is a stable message key; en.po holds the English text.
	check(achievement != null and achievement.display_name == "pursuer.hunter_becomes_hunted"
		and LocText.is_key(achievement.display_name)
		and LocText.source(achievement.display_name) == "The Hunter Becomes the Hunted", "stable id and name")
	check(achievement != null and achievement.platform_api_name == "ACH_HUNTER_BECOMES_HUNTED" and achievement.icon == null
		and achievement.has_icon_pair()
		and achievement.achieved_icon.resource_path == "res://assets/ui/achievements/ACH_HUNTER_BECOMES_HUNTED_ACHIEVED.png"
		and achievement.unachieved_icon.resource_path == "res://assets/ui/achievements/ACH_HUNTER_BECOMES_HUNTED_UNACHIEVED.png",
		"future Steam API name, its reviewed art pair linked (no one-icon fallback)")
	check(achievement != null and achievement.metric == ProgressMetrics.HUNTER_BOSSES_DEFEATED
		and achievement.subject == &"gravebound_pursuer", "earned only by the verified hunter metric")
	var rule := catalog.find_unlock(UnlockDefinition.TargetKind.STARTING_MAP, &"necropolis")
	check(rule != null and rule.id == &"starting_map.necropolis" and not rule.default_available
		and Array(rule.required_achievements) == [&"hunter_becomes_hunted"], "the Necropolis unlock rule")
	var broken := ProgressionCatalog.new()
	broken.achievements = catalog.achievements.duplicate()
	broken.unlocks = [catalog.find_unlock(UnlockDefinition.TargetKind.STARTING_MAP, &"desert_dunes")]
	var shipped_necropolis := load("res://data/maps/necropolis.tres") as MapDefinition
	var future := UnreadyWorld.unready_copy(shipped_necropolis)
	broken.starting_maps = [future]
	var found := false
	for problem in broken.validate():
		if problem.contains("content is not ready") or problem.contains("READY starting map"):
			found = true
	check(found, "a catalog whose default world is unready (fixture) is invalid")
	check(shipped_necropolis.content_ready and not shipped_necropolis.spawn_stages.is_empty()
		and shipped_necropolis.home_area != null, "the shipped Necropolis has gameplay content and its own home area")
	check(catalog.get_starting_map(&"desert_dunes").content_ready, "the Desert Dunes stays ready")
