class_name EncounterTimingPolicy
extends Resource

# ---------------------------------------------------------------------------
# EncounterTimingPolicy: the immutable, configurable WHEN of one optional
# encounter or event (authored data, shared by every run). It holds numbers
# only: no clock, no RNG state, no failure count, no accepted chance and no
# consumption. Those live in the run-local EncounterTimer, which works on a
# sanitized COPY (sanitized()), so the shared resource is never written.
#
# Times are ACTIVE seconds measured by the owning caller from the timer's
# anchor (the run start, or the genuine completion of a prerequisite). Which
# frames count as active, what "eligible" and "blocked" mean, where the event
# is placed and what it grants stay with the caller.
#
# KINDS
#   DUE_TIME  deterministic: accepted on the first eligible, unblocked tick
#             at or after earliest_seconds. No RNG is ever used.
#   ODDS      from earliest_seconds on, ONE roll on the first eligible,
#             unblocked tick, then one roll per roll_interval_seconds of
#             ELIGIBLE, UNBLOCKED time (ineligible/blocked time never counts
#             towards the next roll and never queues missed rolls). Chance of
#             roll n (0-based failures so far):
#               min(max_chance, base_chance + chance_step x failures)
#             guarantee_seconds >= 0: accepted without a roll on the first
#             eligible, unblocked tick at or after it (-1 = no guarantee).
#
# SHAPE OPTIONS (appended; every default is the shape described above, so
# existing resources and their timers behave bit for bit as before)
#   clock         TIMER   the timer sums its own tick deltas (tick()).
#                 CALLER  the owner passes its authoritative clock on every
#                         tick (EncounterTimer.tick_clock()): a run clock, or
#                         a clock the owner only advances in some areas.
#                         Thresholds may then reach MAX_CLOCK_SECONDS.
#   cadence       when an ODDS timer rolls once earliest_seconds is reached:
#     ROLL_WAIT         at once, then after every failure a fresh full
#                       interval of credited time (countdown arithmetic).
#     NEXT_ROLL_AT      at once, then due again at (clock of that roll +
#                       interval), compared on the clock itself (absolute
#                       arithmetic; requires the CALLER clock).
#     CARRIED_INTERVAL  NOT at once: after each full interval of credited
#                       time; the overshoot past a roll is carried, at most
#                       half an interval (so a long frame never banks a
#                       second roll).
#   chance_growth PER_FAILURE          the formula above.
#                 PER_ELIGIBLE_SECOND  min(max_chance, base_chance +
#                                      chance_per_eligible_second x credited
#                                      eligible seconds); failures add nothing.
#   max_step_seconds     > 0: one tick credits at most this much eligible /
#                        roll time (a hitch cannot raise the chance in one
#                        jump); the clock itself is never capped. 0 = uncapped.
#   draw_every_roll      true: every roll draws exactly one random number,
#                        even at a chance of 0 or 1 (streams whose shipped
#                        sequence depends on one draw per roll). false: no
#                        draw is spent on a certain outcome.
#   threshold_tolerance  accumulated frame deltas are not exact; a threshold
#                        counts as reached when clock + tolerance >= it.
#
# DUE GATE (pure queries; no clock, no state, no RNG)
#   reached(clock, at)   THE threshold rule of every timing:
#                        clock + threshold_tolerance >= at.
#   gate_at(clock, at, eligible, blocked)
#                        the deterministic due decision of one moment:
#                          BLOCKED  a blocker holds (checked FIRST, whatever
#                                   the eligibility; a timer counts it)
#                          WAITING  not eligible, or `at` not reached
#                          DUE      eligible, unblocked and `at` reached
#   EncounterTimer runs every tick through gate_at(clock, earliest_seconds,
#   ...) and compares its guarantee / next-roll thresholds with reached(),
#   so a DUE_TIME timer is exactly "the first DUE tick". An owner that keeps
#   its OWN moving deadlines (BossSchedule: Endless slots, the Survival
#   finale and its retry, Survival plan rows) asks the same gate with its
#   deadline and the clock it was handed, instead of a second timer that
#   would duplicate its clock and state. The answer is identical for the
#   same inputs; the owner still decides eligibility, blockers and what a
#   DUE answer starts.
# ---------------------------------------------------------------------------

enum Kind { DUE_TIME, ODDS }
enum Gate { BLOCKED, WAITING, DUE }
enum Clock { TIMER, CALLER }
enum Cadence { ROLL_WAIT, NEXT_ROLL_AT, CARRIED_INTERVAL }
enum ChanceGrowth { PER_FAILURE, PER_ELIGIBLE_SECOND }

const MAX_SECONDS := 7200.0
# The threshold horizon of CALLER clocks: the same bound the owners' own
# rules already allow for their first opportunity (OasisRules,
# QuicksandRules), so no authored value is clamped differently.
const MAX_CLOCK_SECONDS := 100000.0
const MAX_STEP_SECONDS := 600.0
const DEFAULT_TOLERANCE := 0.0001
const MAX_TOLERANCE := 0.01

@export var kind: Kind = Kind.DUE_TIME
@export_range(0.0, 7200.0, 0.5) var earliest_seconds: float = 0.0
@export_range(1.0, 600.0, 0.5) var roll_interval_seconds: float = 30.0
@export_range(0.0, 1.0, 0.01) var base_chance: float = 0.3
@export_range(0.0, 1.0, 0.01) var chance_step: float = 0.15
@export_range(0.0, 1.0, 0.01) var max_chance: float = 1.0
@export_range(-1.0, 7200.0, 0.5) var guarantee_seconds: float = -1.0

@export_group("Shape")
@export var clock: Clock = Clock.TIMER
@export var cadence: Cadence = Cadence.ROLL_WAIT
@export var chance_growth: ChanceGrowth = ChanceGrowth.PER_FAILURE
@export_range(0.0, 1.0, 0.0001) var chance_per_eligible_second: float = 0.0
@export_range(0.0, 600.0, 0.01) var max_step_seconds: float = 0.0
@export var draw_every_roll := false
@export_range(0.0, 0.01, 0.000001) var threshold_tolerance: float = DEFAULT_TOLERANCE


static func due_time(seconds: float) -> EncounterTimingPolicy:
	var policy := EncounterTimingPolicy.new()
	policy.kind = Kind.DUE_TIME
	policy.earliest_seconds = seconds
	return policy.sanitized()


static func odds(earliest: float, interval: float, base: float, step: float, guarantee: float = -1.0,
		cap: float = 1.0) -> EncounterTimingPolicy:
	var policy := EncounterTimingPolicy.new()
	policy.kind = Kind.ODDS
	policy.earliest_seconds = earliest
	policy.roll_interval_seconds = interval
	policy.base_chance = base
	policy.chance_step = step
	policy.max_chance = cap
	policy.guarantee_seconds = guarantee
	return policy.sanitized()


func sanitized() -> EncounterTimingPolicy:
	# A clean private copy; malformed values fall back to safe ones.
	var copy := EncounterTimingPolicy.new()
	copy.kind = kind if kind == Kind.ODDS else Kind.DUE_TIME
	copy.clock = clock if clock == Clock.CALLER else Clock.TIMER
	copy.cadence = cadence if cadence == Cadence.NEXT_ROLL_AT or cadence == Cadence.CARRIED_INTERVAL \
		else Cadence.ROLL_WAIT
	copy.chance_growth = chance_growth if chance_growth == ChanceGrowth.PER_ELIGIBLE_SECOND \
		else ChanceGrowth.PER_FAILURE
	# Only a CALLER clock may schedule beyond MAX_SECONDS (a TIMER clock is
	# capped at MAX_SECONDS x 4 and keeps its historical bound).
	var horizon := MAX_CLOCK_SECONDS if copy.clock == Clock.CALLER else MAX_SECONDS
	copy.earliest_seconds = _clean(earliest_seconds, 0.0, horizon, 0.0)
	copy.roll_interval_seconds = _clean(roll_interval_seconds, 1.0, 600.0, 30.0)
	copy.base_chance = _clean(base_chance, 0.0, 1.0, 0.0)
	copy.chance_step = _clean(chance_step, 0.0, 1.0, 0.0)
	copy.max_chance = _clean(max_chance, 0.0, 1.0, 1.0)
	var guarantee := _clean(guarantee_seconds, -1.0, horizon, -1.0)
	copy.guarantee_seconds = maxf(guarantee, copy.earliest_seconds) if guarantee >= 0.0 else -1.0
	copy.chance_per_eligible_second = _clean(chance_per_eligible_second, 0.0, 1.0, 0.0)
	copy.max_step_seconds = _clean(max_step_seconds, 0.0, MAX_STEP_SECONDS, 0.0)
	copy.draw_every_roll = draw_every_roll == true
	copy.threshold_tolerance = _clean(threshold_tolerance, 0.0, MAX_TOLERANCE, DEFAULT_TOLERANCE)
	return copy


func is_deterministic() -> bool:
	return kind == Kind.DUE_TIME


func has_guarantee() -> bool:
	return kind == Kind.ODDS and guarantee_seconds >= 0.0


func uses_shape_options() -> bool:
	# True when any SHAPE OPTION differs from its default. Timers persist the
	# extra state of such shapes; a default-shaped timer keeps its historical
	# snapshot exactly.
	return clock != Clock.TIMER or cadence != Cadence.ROLL_WAIT or chance_growth != ChanceGrowth.PER_FAILURE \
		or max_step_seconds > 0.0 or draw_every_roll or threshold_tolerance != DEFAULT_TOLERANCE


func chance_after(failures: int) -> float:
	# The chance of the NEXT roll after `failures` failed rolls (ODDS only).
	if kind != Kind.ODDS:
		return 1.0
	return clampf(base_chance + chance_step * float(maxi(0, failures)), 0.0, max_chance)


func chance_for(failures: int, eligible_seconds: float) -> float:
	# The chance of the NEXT roll for this policy's chance_growth: failures
	# for PER_FAILURE, credited eligible seconds for PER_ELIGIBLE_SECOND.
	if kind != Kind.ODDS:
		return 1.0
	if chance_growth == ChanceGrowth.PER_ELIGIBLE_SECOND:
		return clampf(base_chance + chance_per_eligible_second * eligible_seconds, 0.0, max_chance)
	return chance_after(failures)


func certain_at() -> float:
	# Active seconds from the anchor at which acceptance no longer depends on
	# luck (only on eligibility and blockers); -1 when it never is certain.
	if kind == Kind.DUE_TIME:
		return earliest_seconds
	return guarantee_seconds if guarantee_seconds >= 0.0 else -1.0


func reached(clock_value: float, at: float) -> bool:
	# See DUE GATE. A NaN clock or an INF deadline is never reached (callers
	# that must also refuse an infinite clock check is_finite themselves); the
	# comparison is the one every timer threshold has always used.
	return clock_value + threshold_tolerance >= at


func gate_at(clock_value: float, at: float, eligible: bool, blocked: bool) -> int:
	# See DUE GATE. Returns a Gate value. The blocker is checked before the
	# eligibility so a caller that counts blocked moments counts the same ones
	# whether or not the moment was also ineligible (EncounterTimer.blocked_ticks).
	if blocked:
		return Gate.BLOCKED
	if not eligible or not reached(clock_value, at):
		return Gate.WAITING
	return Gate.DUE


static func _clean(value: float, low: float, high: float, fallback: float) -> float:
	return clampf(value, low, high) if is_finite(value) else fallback
