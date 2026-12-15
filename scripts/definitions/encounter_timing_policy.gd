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
# ---------------------------------------------------------------------------

enum Kind { DUE_TIME, ODDS }

const MAX_SECONDS := 7200.0

@export var kind: Kind = Kind.DUE_TIME
@export_range(0.0, 7200.0, 0.5) var earliest_seconds: float = 0.0
@export_range(1.0, 600.0, 0.5) var roll_interval_seconds: float = 30.0
@export_range(0.0, 1.0, 0.01) var base_chance: float = 0.3
@export_range(0.0, 1.0, 0.01) var chance_step: float = 0.15
@export_range(0.0, 1.0, 0.01) var max_chance: float = 1.0
@export_range(-1.0, 7200.0, 0.5) var guarantee_seconds: float = -1.0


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
	copy.earliest_seconds = _clean(earliest_seconds, 0.0, MAX_SECONDS, 0.0)
	copy.roll_interval_seconds = _clean(roll_interval_seconds, 1.0, 600.0, 30.0)
	copy.base_chance = _clean(base_chance, 0.0, 1.0, 0.0)
	copy.chance_step = _clean(chance_step, 0.0, 1.0, 0.0)
	copy.max_chance = _clean(max_chance, 0.0, 1.0, 1.0)
	var guarantee := _clean(guarantee_seconds, -1.0, MAX_SECONDS, -1.0)
	copy.guarantee_seconds = maxf(guarantee, copy.earliest_seconds) if guarantee >= 0.0 else -1.0
	return copy


func is_deterministic() -> bool:
	return kind == Kind.DUE_TIME


func has_guarantee() -> bool:
	return kind == Kind.ODDS and guarantee_seconds >= 0.0


func chance_after(failures: int) -> float:
	# The chance of the NEXT roll after `failures` failed rolls (ODDS only).
	if kind != Kind.ODDS:
		return 1.0
	return clampf(base_chance + chance_step * float(maxi(0, failures)), 0.0, max_chance)


func certain_at() -> float:
	# Active seconds from the anchor at which acceptance no longer depends on
	# luck (only on eligibility and blockers); -1 when it never is certain.
	if kind == Kind.DUE_TIME:
		return earliest_seconds
	return guarantee_seconds if guarantee_seconds >= 0.0 else -1.0


static func _clean(value: float, low: float, high: float, fallback: float) -> float:
	return clampf(value, low, high) if is_finite(value) else fallback
