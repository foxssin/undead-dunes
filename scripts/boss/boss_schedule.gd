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
# shipped mode since Timed Survival Patch 2, kept as a model contract).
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
# HUNTER RESERVATION (Gravebound Pursuer package; Endless map 1 only)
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
# ---------------------------------------------------------------------------

enum HunterState { DISABLED, WAITING, ACTIVE, DEFEATED, FAILED }
enum DueKind { NONE, REGULAR, HUNTER }

const HISTORY_LIMIT := 64
# Time comparisons tolerate this much float noise.
const TIME_EPSILON := 0.000001
const SLOT_EPSILON := 0.001

var rules: BossEventRules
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


func _init(source_rules: BossEventRules = null, survival_mode: bool = false, duration: float = 300.0) -> void:
	rules = (source_rules if source_rules != null else BossEventRules.new()).sanitized()
	survival = survival_mode
	survival_duration = maxf(0.1, duration if is_finite(duration) else 300.0)
	next_event_time = first_event_time()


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
	# A regular slot is due AND no pending hunter has priority over it.
	if event_active or finished or not is_finite(elapsed):
		return false
	if is_hunter_due(elapsed):
		return false
	return elapsed + TIME_EPSILON >= next_event_time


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
	if is_hunter_waiting():
		next = minf(next, maxf(hunter_due_time, hunter_retry_at))
	return maxf(0.0, next - elapsed)


# ------------------------------------------------------------------ hunter --

func enable_hunter(due_seconds: float, reserved_slot: float, retry_seconds: float = 8.0, max_attempts: int = 3) -> bool:
	# See HUNTER RESERVATION. Endless only, once, before any event started.
	if survival or not scheduled_events or finished or event_active or stage > 0 \
			or hunter_state != HunterState.DISABLED or not is_finite(due_seconds) or due_seconds <= 0.0:
		return false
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
	return elapsed + TIME_EPSILON >= hunter_due_time and elapsed + TIME_EPSILON >= hunter_retry_at


func is_hunter_pending(elapsed: float) -> bool:
	# Owed and past its due time, but not running (another event is active,
	# a retry delay runs, or the director is waiting for the surface).
	return hunter_state == HunterState.WAITING and is_finite(elapsed) and elapsed + TIME_EPSILON >= hunter_due_time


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
	}
