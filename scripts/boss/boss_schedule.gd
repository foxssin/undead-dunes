class_name BossSchedule
extends RefCounted

# ---------------------------------------------------------------------------
# BossSchedule: the pure MODEL that decides WHEN a boss event starts and
# whether the Survival boss requirement is met.
#
# WHY A SEPARATE MODEL
# Like SpawnBudget and RunState it holds no nodes, timers or audio. The
# BossDirector node asks it once per PLAYING frame and reports what happened
# (event started / finished). Pausing, the upgrade modal and result screens
# simply do not call it, so nothing can fire behind a menu, and every rule
# here can be exercised headlessly by calling the model with arbitrary times.
#
# LIFECYCLE OF ONE EVENT
#   is_due(t)          true when no event is active, the schedule is not
#                      finished and t >= next_event_time
#   start_event(t)     the director began the arrival warning; returns the
#                      stage number (1 for the first boss of the run, 2 ...)
#   finish_event(t, defeated)
#                      the boss died (defeated = true) or was lost without a
#                      kill (defeated = false; only a bug or a test can do
#                      that, every cleanup path exempts the boss)
# See BossEventRules for the slot / no-catch-up / Survival rules; the code
# below is the single implementation of them.
#
# INVARIANTS (checked by validation)
#   - at most one active event (event_active is a single flag, start_event
#     refuses while active);
#   - stage counts started events and never decreases;
#   - Endless: next_event_time is always a slot first + k x interval and is
#     at least min_gap after the previous event finished;
#   - Survival: exactly one event unless a boss was lost without a kill;
#     after the kill the schedule is finished for good.
#
# NO SCHEDULED EVENTS (RunModePolicy.scheduled_boss_events = false; no
# shipped mode uses it, kept as a model contract).
# disable_scheduled_events() marks the schedule finished BEFORE the
# first frame: is_due() is never true, no slot exists, seconds_until_next()
# is -1 and a debug force is refused (BossDirector.debug_force_event checks
# `finished`). There is no finale to slay, so survival_requirement_met()
# becomes "the full survival time is reached"; finale_settled() is true from
# the start. This stays the ONE Survival victory rule the Arena asks.
#
# FINALE LEAD (RunModePolicy.finale_lead_seconds; Timed Survival passes 0)
# set_finale_lead(seconds) replaces BossEventRules.survival_lead_seconds for
# THIS run before any event started: the single Survival event becomes due at
# max(1, survival_duration - seconds). With 0 the finale warning starts exactly
# when the timer reaches 5:00; the timer alone never wins, because
# survival_requirement_met() still needs first_boss_defeated.
#
# HUNTER RESERVATION (Gravebound Pursuer; Endless map 1 only)
# enable_hunter(due, replaced_slot, retry, attempts) turns on ONE guaranteed
# hunter event per run (BossDirector EventKind.HUNTER). Contract:
#   - DUE by ACTIVE TIME: is_hunter_due(t) once t >= hunter_due_time (900 s),
#     never by counting stages, so slow fights / skipped slots cannot miss it.
#   - RESERVED SLOT: the regular slot at hunter_reserved_slot (the nominal
#     third, 900) is consumed by the hunter for the whole run:
#     slot_at_or_after() never returns it, so the old third boss can never
#     start, even if the hunter failed.
#   - STRICT PRIORITY / PENDING: while the hunter is due and not started,
#     the regular schedule WAITS (is_regular_due false), whatever the
#     director's reasons for not starting it yet (another event, a live boss,
#     the Cistern, a choice/pause/travel that does not call advance at all).
#     Nothing is queued: one pending flag, one event at a time.
#   - LATER SLOTS: when the hunter event ends at t, the next regular event is
#     max(next_event_time, slot_at_or_after(t + min_gap)): ordinary
#     first + k x interval slots, min-gap respected, no burst catch-up.
#   - STAGE: the hunter is a started event, so `stage` still counts every
#     started event (the Abomination at 1200 s is stage 4, as shipped).
#   - LOST / FAILED: a hunter event that ends without a kill (lost actor, a
#     spawn that never succeeded) is re-armed hunter_retry_seconds later
#     (WAITING again, still pending), at most hunter_max_attempts starts;
#     then FAILED for the run. fail_hunter() marks a configuration failure
#     FAILED at once. FAILED never counts as a defeat and never rewards; the
#     reserved slot stays consumed.
#
# SURVIVAL PLAN (Survive 15 Min). A Survival schedule may
# be given an explicit plan BEFORE any event started:
#   enable_survival_plan(midboss_times, latest_start, relief, attempts)
#     midbosses   REGULAR events with an explicit ROLE: plan index i has role
#                 stage i + 1 (300 s -> stage 1 Dune Abomination, 600 s ->
#                 stage 2, the escalated one). start_event() returns the ROLE
#                 stage, so a retried first midboss is still stage 1. `stage`
#                 keeps counting started events (diagnostics only here).
#     finale      the HUNTER event (enable_hunter is accepted for a planned
#                 Survival schedule; hunter_is_finale). Due at
#                 survival_duration - finale lead (900 with lead 0). ONLY its
#                 genuine defeat settles the finale (finale_settled), so dead
#                 midbosses + 900 s never win. A lost finale re-arms after
#                 hunter_retry_seconds, at most hunter_max_attempts, then
#                 FAILED (finale_failed: the Arena ends the run without a win).
#                 The slot is the same on every world; WHICH boss fills it is
#                 the director's choice (the Pursuer on the Desert, the regular
#                 boss elsewhere: BossDirector REGULAR FINALE).
#     priority    a due/pending finale always beats a not-yet-started midboss
#                 (is_regular_due is false while the finale is pending).
#     latest      a midboss that has not started by latest_start (810 = 13:30)
#                 is SKIPPED for good (no reward); a midboss still pending when
#                 the NEXT midboss time arrives is SKIPPED (superseded): there
#                 is never a queue of stale midbosses, nothing after the finale.
#     loss        a midboss lost without a kill re-arms survival_retry_seconds
#                 later (new full warning), at most `attempts` starts, then
#                 FAILED (visible, no reward). Earned progress stays.
#     relief      every ended midboss and every released start hold
#                 (note_relief, the director's guardian-cohort hold) pushes the
#                 earliest finale warning to at least that time + relief (20 s).
#   update_plan(elapsed) applies the latest/superseded/finale skips once per
#   frame and returns the newly skipped plan indices (the director reports
#   them visibly). Queries (due_kind, is_regular_due ...) stay side-effect free.
#
# REGULAR DUE TIMING (the shared deterministic due gate)
# Whether a REGULAR event may start is answered by the shared encounter
# timing primitive: regular_timing is an EncounterTimingPolicy (DUE_TIME,
# CALLER clock = the active time handed to each query, threshold_tolerance =
# TIME_EPSILON, never a random draw) and every regular due decision is its
# pure DUE GATE, the same gate every EncounterTimer tick runs:
#   is_regular_due   gate_at(elapsed, next_event_time, eligible, blocked)
#                    eligible = no event active, not finished, finite clock;
#                    blocked  = the hunter is due (HUNTER RESERVATION).
#                    A planned Survival schedule asks due_midboss instead.
#   plan rows        due_midboss / update_plan / _superseded compare a row's
#                    time and retry_at with regular_timing.reached(); the
#                    row order and the expiry-before-retry order are unchanged.
# The gate holds no clock and no state, so nothing ticks in parallel with
# the caller's active time and every query stays pure (any time may be asked
# in any order, as before). THIS model still owns every deadline it asks
# with (next_event_time: Endless slots, the Survival finale and its retry;
# plan row times and retries), the slot arithmetic (slot_at_or_after, no
# catch-up, min gap, the reserved slot), the tolerance value, the skips and
# the hunter / finale priority. Not due gates, and therefore unchanged: the
# latest-start expiry (elapsed > latest + TIME_EPSILON), the hunter's due /
# retry / relief times and the Survival victory time. The optional Thirsting
# Saint never reaches this schedule (BossDirector OPTIONAL EVENTS).
# ---------------------------------------------------------------------------

enum HunterState { DISABLED, WAITING, ACTIVE, DEFEATED, FAILED }
enum DueKind { NONE, REGULAR, HUNTER }
# SURVIVAL PLAN midboss states.
enum PlanState { PENDING, ACTIVE, DEFEATED, SKIPPED, FAILED }
const PLAN_MAX_MIDBOSSES := 4
const PLAN_MAX_ATTEMPTS := 5
const SKIP_LATEST := &"latest_start"
const SKIP_SUPERSEDED := &"superseded"
const SKIP_FINALE := &"finale_due"

const HISTORY_LIMIT := 64
# Time comparisons tolerate this much float noise.
const TIME_EPSILON := 0.000001
const SLOT_EPSILON := 0.001

var rules: BossEventRules
# See REGULAR DUE TIMING: the due shape of every regular event (read-only).
var regular_timing: EncounterTimingPolicy = regular_timing_policy()
var survival := false
var survival_duration: float = 300.0

# Active time at which the next event becomes due.
var next_event_time: float = 0.0
# Number of events started so far (= the stage of the latest boss).
var stage: int = 0
var event_active := false
# Survival only: no further event will ever start.
var finished := false
var first_boss_defeated := false
# False: this run has no scheduled boss events at all (see NO SCHEDULED EVENTS).
var scheduled_events := true
var bosses_defeated: int = 0
var bosses_lost: int = 0
# See FINALE LEAD; < 0 = the rules' survival_lead_seconds.
var finale_lead_seconds: float = -1.0
# Start times of events (capped), for validation and the report.
var start_history: Array[float] = []
# HUNTER RESERVATION state (see the header).
var hunter_state: HunterState = HunterState.DISABLED
var hunter_due_time: float = INF
var hunter_reserved_slot: float = -1.0
var hunter_retry_seconds: float = 8.0
var hunter_max_attempts: int = 3
var hunter_attempts: int = 0
var hunter_retry_at: float = 0.0
var hunter_losses: int = 0
var hunter_started_at: float = -1.0
var hunter_finished_at: float = -1.0
var hunter_failure_reason: String = ""
# True while the ACTIVE event is the hunter (exactly one event is active).
var active_is_hunter := false
# SURVIVAL PLAN state (see the header).
var plan_mode := false
var hunter_is_finale := false
# [{"time", "stage", "state", "attempts", "retry_at", "reason", "started_at", "ended_at"}]
var midbosses: Array[Dictionary] = []
var midboss_latest_start: float = INF
var midboss_max_attempts: int = 3
var finale_relief_seconds: float = 0.0
var finale_relief_until: float = 0.0
# Plan index of the ACTIVE midboss (-1 = none).
var active_midboss: int = -1
var midbosses_skipped: int = 0
var midbosses_failed: int = 0


func _init(source_rules: BossEventRules = null, survival_mode: bool = false, duration: float = 300.0) -> void:
	rules = (source_rules if source_rules != null else BossEventRules.new()).sanitized()
	survival = survival_mode
	survival_duration = maxf(0.1, duration if is_finite(duration) else 300.0)
	next_event_time = first_event_time()


static func regular_timing_policy() -> EncounterTimingPolicy:
	# See REGULAR DUE TIMING. Deterministic (no RNG stream is created, read or
	# advanced), measured on the caller's active clock, reached within
	# TIME_EPSILON exactly like the historical "elapsed + TIME_EPSILON >= t".
	# earliest_seconds stays 0: the deadline of each query is this schedule's
	# own (next_event_time or a plan row), never a copy kept in the policy.
	var policy := EncounterTimingPolicy.new()
	policy.kind = EncounterTimingPolicy.Kind.DUE_TIME
	policy.clock = EncounterTimingPolicy.Clock.CALLER
	policy.earliest_seconds = 0.0
	policy.threshold_tolerance = TIME_EPSILON
	return policy.sanitized()


func disable_scheduled_events() -> void:
	# See NO SCHEDULED EVENTS. Refused once an event has started (the policy
	# is applied at configure time, before the first PLAYING frame).
	if event_active or stage > 0:
		return
	scheduled_events = false
	finished = true
	next_event_time = INF


func set_finale_lead(seconds: float) -> bool:
	# See FINALE LEAD. Survival schedules only, refused once an event started.
	if not survival or not scheduled_events or event_active or stage > 0 or not is_finite(seconds):
		return false
	finale_lead_seconds = clampf(seconds, 0.0, 3600.0)
	next_event_time = first_event_time()
	return true


func finale_settled() -> bool:
	# True when no scheduled finale can still be required: it was slain, or
	# this run has none.
	return first_boss_defeated or not scheduled_events


func first_event_time() -> float:
	# Survival: the finale arrives survival_lead_seconds before the clock ends
	# (240 s of a 300 s run), never before 1 s. Endless: the first slot.
	if survival:
		var lead := finale_lead_seconds if finale_lead_seconds >= 0.0 else rules.survival_lead_seconds
		return maxf(1.0, survival_duration - lead)
	return rules.first_event_seconds


func is_due(elapsed: float) -> bool:
	# Any scheduled event (the hunter or a regular slot) may start now.
	return due_kind(elapsed) != DueKind.NONE


func is_regular_due(elapsed: float) -> bool:
	# A regular slot is due AND no pending hunter has priority over it: the
	# shared DUE GATE on this schedule's own deadline (REGULAR DUE TIMING).
	var eligible := not event_active and not finished and is_finite(elapsed)
	# HUNTER RESERVATION strict priority: a due hunter blocks every regular
	# start (only asked when a start is otherwise possible, as before).
	var blocked := eligible and is_hunter_due(elapsed)
	if plan_mode:
		# SURVIVAL PLAN: the row deadlines are gated inside due_midboss.
		return eligible and not blocked and due_midboss(elapsed) >= 0
	return regular_timing.gate_at(elapsed, next_event_time, eligible, blocked) == EncounterTimingPolicy.Gate.DUE


func due_kind(elapsed: float) -> int:
	if is_hunter_due(elapsed):
		return DueKind.HUNTER
	if is_regular_due(elapsed):
		return DueKind.REGULAR
	return DueKind.NONE


func start_event(elapsed: float) -> int:
	# Returns the stage of the new event, or 0 when it may not start (an
	# event is already active, or the schedule is finished/not due yet). The
	# due kind decides which event this is (the hunter first, see HUNTER
	# RESERVATION); active_is_hunter tells the caller.
	var kind := due_kind(elapsed)
	if kind == DueKind.NONE:
		return 0
	# SURVIVAL PLAN: resolve the midboss BEFORE anything changes.
	var midboss := -1
	if plan_mode and kind == DueKind.REGULAR:
		midboss = due_midboss(elapsed)
		if midboss < 0:
			return 0
	event_active = true
	active_is_hunter = kind == DueKind.HUNTER
	if active_is_hunter:
		hunter_state = HunterState.ACTIVE
		hunter_attempts += 1
		hunter_started_at = elapsed
	stage += 1
	start_history.append(elapsed)
	if start_history.size() > HISTORY_LIMIT:
		start_history.remove_at(0)
	if midboss >= 0:
		var row := midbosses[midboss]
		row["state"] = PlanState.ACTIVE
		row["attempts"] = int(row.get("attempts", 0)) + 1
		row["started_at"] = elapsed
		active_midboss = midboss
		# The explicit ROLE stage (never the started-event count).
		return int(row.get("stage", midboss + 1))
	return stage


func finish_event(elapsed: float, defeated: bool) -> void:
	# The current event is over. Safe to call when nothing is active.
	if not event_active:
		return
	event_active = false
	if not is_finite(elapsed):
		elapsed = next_event_time if is_finite(next_event_time) else hunter_started_at
	if active_is_hunter:
		_finish_hunter(elapsed, defeated)
		return
	if plan_mode:
		_finish_midboss(elapsed, defeated)
		return
	if defeated:
		bosses_defeated += 1
		first_boss_defeated = true
	else:
		bosses_lost += 1
	if survival:
		if first_boss_defeated:
			# The Survival finale happened: no second boss, ever.
			finished = true
		else:
			# Lost without a kill: the run cannot be won without one.
			next_event_time = elapsed + rules.survival_retry_seconds
		return
	next_event_time = slot_at_or_after(elapsed + rules.min_gap_seconds)


func _finish_hunter(elapsed: float, defeated: bool) -> void:
	# See HUNTER RESERVATION (LOST / FAILED, LATER SLOTS).
	active_is_hunter = false
	hunter_finished_at = elapsed
	if defeated:
		bosses_defeated += 1
		hunter_state = HunterState.DEFEATED
		if hunter_is_finale:
			# SURVIVAL PLAN: ONLY this genuine finale defeat settles the run.
			first_boss_defeated = true
			finished = true
	else:
		bosses_lost += 1
		hunter_losses += 1
		if hunter_attempts >= hunter_max_attempts:
			hunter_state = HunterState.FAILED
			hunter_failure_reason = "lost or unspawnable after %d attempts" % hunter_attempts
		else:
			hunter_state = HunterState.WAITING
			hunter_retry_at = elapsed + hunter_retry_seconds
	if not survival:
		next_event_time = maxf(next_event_time, slot_at_or_after(elapsed + rules.min_gap_seconds))


func slot_at_or_after(time_value: float) -> float:
	# The first Endless slot (first + k x interval, k >= 0) at or after the
	# given time. Skipped slots are simply never returned (no catch-up). The
	# hunter's reserved slot is never returned either (HUNTER RESERVATION).
	var first := rules.first_event_seconds
	var slot := first
	if is_finite(time_value) and time_value > first:
		var k := ceilf((time_value - first) / rules.interval_seconds - TIME_EPSILON)
		slot = first + maxf(0.0, k) * rules.interval_seconds
	if is_slot_reserved(slot):
		slot += rules.interval_seconds
	return slot


func is_slot_reserved(slot: float) -> bool:
	return hunter_state != HunterState.DISABLED and hunter_reserved_slot > 0.0 \
		and absf(slot - hunter_reserved_slot) < SLOT_EPSILON


func seconds_until_next(elapsed: float) -> float:
	# For the HUD ("Next boss in 01:23"); -1 when no event is pending. The
	# hunter counts as the next event while it waits for its due time.
	if event_active or finished:
		return -1.0
	var next := next_event_time
	if plan_mode:
		next = next_midboss_time()
	if is_hunter_waiting():
		next = minf(next, maxf(maxf(hunter_due_time, hunter_retry_at), finale_relief_until))
	if not is_finite(next):
		return -1.0
	return maxf(0.0, next - elapsed)


# ------------------------------------------------------------------ hunter --

func enable_hunter(due_seconds: float, reserved_slot: float, retry_seconds: float = 8.0, max_attempts: int = 3) -> bool:
	# See HUNTER RESERVATION. Endless, or a PLANNED Survival schedule (the
	# Survive 15 Min finale, see SURVIVAL PLAN); once, before any event started.
	# An unplanned Survival schedule (Survive 5 Min) still refuses it.
	if (survival and not plan_mode) or not scheduled_events or finished or event_active or stage > 0 \
			or hunter_state != HunterState.DISABLED or not is_finite(due_seconds) or due_seconds <= 0.0:
		return false
	hunter_is_finale = survival
	hunter_state = HunterState.WAITING
	hunter_due_time = due_seconds
	hunter_reserved_slot = reserved_slot if is_finite(reserved_slot) and reserved_slot > 0.0 else -1.0
	hunter_retry_seconds = clampf(retry_seconds if is_finite(retry_seconds) else 8.0, 1.0, 120.0)
	hunter_max_attempts = clampi(max_attempts, 1, BossEventRules.HARD_MAX_HUNTER_ATTEMPTS)
	hunter_retry_at = 0.0
	if is_slot_reserved(next_event_time):
		next_event_time += rules.interval_seconds
	return true


func fail_hunter(reason: String) -> bool:
	# A configuration/resource failure: visible FAILED, never a victory, the
	# reserved slot stays consumed. Refused while the hunter event is active
	# (that path ends through finish_event(t, false)) or already settled.
	if hunter_state != HunterState.WAITING:
		return false
	hunter_state = HunterState.FAILED
	hunter_failure_reason = reason
	return true


func is_hunter_enabled() -> bool:
	return hunter_state != HunterState.DISABLED


func is_hunter_waiting() -> bool:
	# Not started yet (or re-armed after a lost attempt), still owed.
	return hunter_state == HunterState.WAITING


func is_hunter_due(elapsed: float) -> bool:
	# Due by ACTIVE TIME (never by stage count) and nothing active.
	if hunter_state != HunterState.WAITING or event_active or finished or not is_finite(elapsed):
		return false
	# finale_relief_until is 0 unless a SURVIVAL PLAN recorded a relief window.
	return elapsed + TIME_EPSILON >= hunter_due_time and elapsed + TIME_EPSILON >= hunter_retry_at \
		and elapsed + TIME_EPSILON >= finale_relief_until


func is_hunter_pending(elapsed: float) -> bool:
	# Owed and past its due time, but not running (another event is active,
	# a retry delay runs, or the director is waiting for the surface).
	return hunter_state == HunterState.WAITING and is_finite(elapsed) and elapsed + TIME_EPSILON >= hunter_due_time


# ------------------------------------------------------------ survival plan --

func enable_survival_plan(midboss_times: PackedFloat64Array, latest_start: float, relief_seconds: float,
		max_attempts: int) -> bool:
	# See SURVIVAL PLAN. A Survival schedule only, once, before any event.
	if not survival or not scheduled_events or plan_mode or event_active or stage > 0 or finished:
		return false
	plan_mode = true
	midboss_latest_start = latest_start if is_finite(latest_start) and latest_start > 0.0 else INF
	finale_relief_seconds = clampf(relief_seconds if is_finite(relief_seconds) else 0.0, 0.0, 120.0)
	midboss_max_attempts = clampi(max_attempts, 1, PLAN_MAX_ATTEMPTS)
	var times: Array[float] = []
	for value: float in midboss_times:
		if is_finite(value) and value > 0.0 and value + TIME_EPSILON < survival_duration \
				and times.size() < PLAN_MAX_MIDBOSSES:
			times.append(value)
	times.sort()
	midbosses.clear()
	for index in range(times.size()):
		var state := PlanState.PENDING
		var reason := &""
		# A midboss authored at/after the latest start can never begin.
		if times[index] > midboss_latest_start + TIME_EPSILON:
			state = PlanState.SKIPPED
			reason = SKIP_LATEST
			midbosses_skipped += 1
		midbosses.append({"time": times[index], "stage": index + 1, "state": state, "attempts": 0,
			"retry_at": 0.0, "reason": reason, "started_at": -1.0, "ended_at": -1.0})
	next_event_time = next_midboss_time()
	return true


func due_midboss(elapsed: float) -> int:
	# The plan index of the midboss that may start NOW, or -1. Pure query.
	if not plan_mode or event_active or finished or not is_finite(elapsed):
		return -1
	# A due (or pending) finale always comes first.
	if hunter_is_finale and is_hunter_pending(elapsed):
		return -1
	for index in range(midbosses.size()):
		var row := midbosses[index]
		if int(row.state) != PlanState.PENDING:
			continue
		# REGULAR DUE TIMING: the row's authored time, then (unless it expired)
		# its retry time, each through the shared threshold rule.
		if not regular_timing.reached(elapsed, float(row.time)):
			return -1
		if _midboss_expired(index, elapsed):
			continue
		if not regular_timing.reached(elapsed, float(row.retry_at)):
			return -1
		return index
	return -1


func update_plan(elapsed: float) -> Array[int]:
	# Once per PLAYING frame (BossDirector IDLE): SKIP every pending midboss
	# that can no longer start (latest start passed, superseded by the next
	# midboss time, or the finale is already due). Returns the newly skipped
	# plan indices (the director shows them).
	var skipped: Array[int] = []
	if not plan_mode or not is_finite(elapsed):
		return skipped
	var finale_due := hunter_is_finale and is_hunter_pending(elapsed)
	for index in range(midbosses.size()):
		var row := midbosses[index]
		if int(row.state) != PlanState.PENDING:
			continue
		var reason := &""
		if finale_due and regular_timing.reached(elapsed, float(row.time)):
			reason = SKIP_FINALE
		elif elapsed > midboss_latest_start + TIME_EPSILON:
			reason = SKIP_LATEST
		elif _superseded(index, elapsed):
			reason = SKIP_SUPERSEDED
		if reason == &"":
			continue
		row["state"] = PlanState.SKIPPED
		row["reason"] = reason
		midbosses_skipped += 1
		skipped.append(index)
	next_event_time = next_midboss_time()
	return skipped


func _midboss_expired(index: int, elapsed: float) -> bool:
	return elapsed > midboss_latest_start + TIME_EPSILON or _superseded(index, elapsed)


func _superseded(index: int, elapsed: float) -> bool:
	# A LATER midboss's time has arrived while this one never started.
	for later in range(index + 1, midbosses.size()):
		var row := midbosses[later]
		if int(row.state) == PlanState.SKIPPED:
			continue
		return regular_timing.reached(elapsed, float(row.time))
	return false


func _finish_midboss(elapsed: float, defeated: bool) -> void:
	# See SURVIVAL PLAN (loss, relief). Never touches the finale or `finished`.
	var index := active_midboss
	active_midboss = -1
	if defeated:
		bosses_defeated += 1
	else:
		bosses_lost += 1
	if index >= 0 and index < midbosses.size():
		var row := midbosses[index]
		row["ended_at"] = elapsed
		if defeated:
			row["state"] = PlanState.DEFEATED
		elif int(row.attempts) >= midboss_max_attempts:
			row["state"] = PlanState.FAILED
			row["reason"] = &"attempts"
			midbosses_failed += 1
		else:
			row["state"] = PlanState.PENDING
			row["retry_at"] = elapsed + rules.survival_retry_seconds
	note_relief(elapsed)
	next_event_time = next_midboss_time()


func note_relief(elapsed: float) -> void:
	# SURVIVAL PLAN relief: the finale warning starts no earlier than
	# finale_relief_seconds after a midboss ended or a start hold released.
	if plan_mode and is_finite(elapsed):
		finale_relief_until = maxf(finale_relief_until, elapsed + finale_relief_seconds)


func next_midboss_time() -> float:
	# Active time of the next PENDING midboss (its retry time if re-armed), INF
	# when none is left.
	for row in midbosses:
		if int(row.state) == PlanState.PENDING:
			return maxf(float(row.time), float(row.retry_at))
	return INF


func midboss_state(index: int) -> int:
	if index < 0 or index >= midbosses.size():
		return -1
	return int(midbosses[index].state)


func active_midboss_stage() -> int:
	if active_midboss < 0 or active_midboss >= midbosses.size():
		return 0
	return int(midbosses[active_midboss].stage)


func finale_failed() -> bool:
	# SURVIVAL PLAN: the finale can no longer happen this run.
	return hunter_is_finale and hunter_state == HunterState.FAILED


func next_boss_time(elapsed: float) -> float:
	# For the timeline's boss guard: the earliest active time at which the
	# NEXT boss event may begin (a pending midboss or the waiting finale); INF
	# when none. Not plan mode: the ordinary next slot.
	if finished:
		return INF
	var next := next_midboss_time() if plan_mode else next_event_time
	if is_hunter_waiting():
		next = minf(next, maxf(hunter_due_time, hunter_retry_at))
	return next if is_finite(elapsed) else INF


func survival_requirement_met(elapsed: float) -> bool:
	# Survival victory needs BOTH the full time and the boss defeated. The
	# Arena makes the decision; this is the single rule it asks.
	if not survival or not is_finite(elapsed):
		return false
	return finale_settled() and elapsed + TIME_EPSILON >= survival_duration


func to_snapshot() -> Dictionary:
	# Plain data for inspection and validation. Area travel preserves this
	# SAME live schedule; it does not serialize/restore it or restart its slots.
	return {
		"version": 1,
		"survival": survival,
		"survival_duration": survival_duration,
		"next_event_time": next_event_time,
		"stage": stage,
		"event_active": event_active,
		"finished": finished,
		"first_boss_defeated": first_boss_defeated,
		"scheduled_events": scheduled_events,
		"finale_lead_seconds": finale_lead_seconds,
		"bosses_defeated": bosses_defeated,
		"bosses_lost": bosses_lost,
		"hunter_state": HunterState.keys()[hunter_state],
		"hunter_due_time": hunter_due_time,
		"hunter_reserved_slot": hunter_reserved_slot,
		"hunter_attempts": hunter_attempts,
		"hunter_losses": hunter_losses,
		"hunter_retry_at": hunter_retry_at,
		"hunter_active": active_is_hunter,
		"hunter_failure_reason": hunter_failure_reason,
		"plan_mode": plan_mode,
		"hunter_is_finale": hunter_is_finale,
		"midbosses": _plan_rows(),
		"midboss_latest_start": midboss_latest_start,
		"finale_relief_until": finale_relief_until,
		"active_midboss": active_midboss,
		"midbosses_skipped": midbosses_skipped,
		"midbosses_failed": midbosses_failed,
	}


func _plan_rows() -> Array:
	var rows: Array = []
	for row in midbosses:
		var copy := row.duplicate()
		copy["state"] = PlanState.keys()[int(row.state)]
		rows.append(copy)
	return rows
