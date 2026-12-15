class_name EncounterTimer
extends RefCounted

# ---------------------------------------------------------------------------
# EncounterTimer: the run-local scheduling state of ONE optional encounter or
# event, driven by an immutable EncounterTimingPolicy (a sanitized private
# copy). One timer per scheduled thing per run; a new run creates new timers.
#
# OWNS (never stored in a shared resource)
#   elapsed     active seconds since the timer was armed (every tick), or the
#               caller's clock for a CALLER-clock policy (tick_clock)
#   roll state  ROLL_WAIT: eligible, unblocked seconds until the next roll;
#               NEXT_ROLL_AT: the clock value at which the next roll is due;
#               CARRIED_INTERVAL: credited seconds towards the next roll
#   eligible    credited eligible, unblocked seconds since (re)arming (drives
#               a PER_ELIGIBLE_SECOND chance)
#   failures    failed rolls so far (raises a PER_FAILURE chance)
#   status      WAITING -> PENDING (the chance was ACCEPTED) -> CONSUMED
#   rng         its OWN RandomNumberGenerator (seeded by the caller), or ONE
#               stream the caller already owns and handed over with
#               adopt_rng(); either way no other stream is read or advanced
#
# THE CALLER OWNS what a tick means: it calls tick(delta, eligible, blocked)
# (or tick_clock(clock, delta, eligible, blocked) for a CALLER clock) once
# per active frame it counts (menus, pause, travel or unsupported areas
# simply do not tick), decides eligibility (rank, prerequisites, travel) and
# blockers (boss fights, trials), places the event, and calls consume() ONLY
# on the genuine placement/start. Rewards and outcomes stay with the caller.
#
# GUARANTEES
#   - At most ONE roll per tick, never a catch-up burst: a long frame, a late
#     eligibility or a long blocked phase leads to one roll at most, and the
#     next roll waits for its cadence (see EncounterTimingPolicy).
#   - No RNG while ineligible, blocked, before the earliest time, for
#     DUE_TIME or for a guarantee; with draw_every_roll false also none for a
#     chance of 0 or >= 1.
#   - PENDING survives any later ineligibility or blocker (unavailable
#     placement, travel, boss): nothing re-rolls, nothing is lost, and the
#     caller retries placement until it consumes it. decline() is the one
#     opt-in exception (see below).
#   - consume() succeeds exactly once per occurrence, and only from PENDING.
#
# OPT-IN CALLER HOOKS (none of them is used by a default-shaped policy owner
# unless it says so; each is a single explicit transition)
#   force_accept()  WAITING -> PENDING without a roll: an authorized debug or
#                   preview action of the owner. Never ordinary play.
#   decline()       PENDING -> WAITING, nothing else changes: for an owner
#                   whose shipped rule drops an accepted chance whose
#                   placement failed and keeps rolling on its cadence.
#   rearm()         any status -> a fresh WAITING occurrence (failures,
#                   eligible time and roll state reset; the clock and the RNG
#                   stream continue): for a RECURRING event. Lifetimes and
#                   cooldowns between occurrences stay with the owner, which
#                   simply does not tick meanwhile.
#   adopt_rng(s)    before the first tick: draw from the owner's existing,
#                   already seeded stream instead of an own one, so a migrated
#                   owner keeps its exact seeding, its public stream and its
#                   snapshot keys. The timer must be that stream's only user.
# ---------------------------------------------------------------------------

enum Status { WAITING, PENDING, CONSUMED }

const SNAPSHOT_VERSION := 1
# Accumulated frame deltas are not exact: thresholds are met within this
# (the default-shaped tolerance; see EncounterTimingPolicy.threshold_tolerance).
const EPSILON := 0.0001

var policy: EncounterTimingPolicy = EncounterTimingPolicy.new().sanitized()
var _elapsed := 0.0
var _roll_wait := 0.0
var _next_roll_at := 0.0
var _carried := 0.0
var _eligible := 0.0
var _failures := 0
var _status: int = Status.WAITING
var _seed := 0
var _rng := RandomNumberGenerator.new()
var _adopted := false
var _started := false

# Diagnostics (tests and inspectors; gameplay never reads them).
var rolls: int = 0
var guaranteed := false
var blocked_ticks: int = 0
var consume_refusals: int = 0
var last_chance: float = 0.0
var forced: int = 0
var declines: int = 0
var rearms: int = 0


func _init(source: EncounterTimingPolicy = null, seed_value: int = 0) -> void:
	setup(source, seed_value)


func setup(source: EncounterTimingPolicy, seed_value: int) -> bool:
	# (Re)configure an UNSTARTED timer (no tick yet). A started timer keeps
	# its policy and RNG so a late configuration can never re-roll anything.
	# An adopted stream is never reseeded here: its owner seeded it.
	if _started:
		return false
	policy = (source if source != null else EncounterTimingPolicy.new()).sanitized()
	_next_roll_at = policy.earliest_seconds
	if not _adopted:
		_seed = seed_value
		_rng.seed = seed_value
	return true


func adopt_rng(stream: RandomNumberGenerator) -> bool:
	# See OPT-IN CALLER HOOKS. Before the first tick only; the stream's
	# current seed and state are kept exactly as the owner set them.
	if _started or stream == null:
		return false
	_rng = stream
	_seed = stream.seed
	_adopted = true
	return true


# ----------------------------------------------------------------- queries --

func is_started() -> bool:
	return _started


func is_waiting() -> bool:
	return _status == Status.WAITING


func is_pending() -> bool:
	return _status == Status.PENDING


func is_consumed() -> bool:
	return _status == Status.CONSUMED


func status() -> int:
	return _status


func elapsed() -> float:
	return _elapsed


func failures() -> int:
	return _failures


func eligible_seconds() -> float:
	# Credited eligible, unblocked seconds since the timer was (re)armed.
	return _eligible


func carried_seconds() -> float:
	# CARRIED_INTERVAL: credited seconds towards the next roll.
	return _carried


func next_roll_at() -> float:
	# NEXT_ROLL_AT: the clock value at which the next roll is due.
	return _next_roll_at


func next_chance() -> float:
	return policy.chance_for(_failures, _eligible)


func rng_state() -> int:
	return _rng.state


func seconds_until_certain() -> float:
	# Active seconds until acceptance no longer depends on luck (0 once
	# pending/consumed or already past it; -1 when it never becomes certain).
	if _status != Status.WAITING:
		return 0.0
	var at := policy.certain_at()
	if at < 0.0:
		return -1.0
	return maxf(0.0, at - _elapsed)


# ------------------------------------------------------------------ ticking --

func tick(delta: float, eligible: bool, blocked: bool) -> bool:
	# One counted active frame on the timer's OWN clock. Returns true exactly
	# on the tick that accepts the chance (WAITING -> PENDING).
	if _status != Status.WAITING:
		return false
	var step := delta if is_finite(delta) and delta > 0.0 else 0.0
	_started = true
	_elapsed = minf(_elapsed + step, _elapsed_cap())
	return _advance(_elapsed, _credit(step), eligible, blocked)


func tick_clock(clock_value: float, delta: float, eligible: bool, blocked: bool) -> bool:
	# One counted active frame measured on the CALLER's authoritative clock
	# (policy clock CALLER): every threshold is compared with clock_value
	# exactly as the owner reads it; delta (capped by max_step_seconds) is
	# the credited eligible/roll time of this tick. A non-finite clock never
	# reaches a threshold and credits nothing. Returns true exactly on the
	# accepting tick.
	if _status != Status.WAITING:
		return false
	var step := delta if is_finite(delta) and delta > 0.0 else 0.0
	_started = true
	if not is_finite(clock_value):
		return false
	_elapsed = clampf(clock_value, 0.0, _elapsed_cap())
	return _advance(clock_value, _credit(step), eligible, blocked)


func _advance(now: float, credit: float, eligible: bool, blocked: bool) -> bool:
	# The shared decision of one tick, `now` being the clock the thresholds
	# are compared with and `credit` this tick's eligible time. The blocker /
	# eligibility / earliest-time gate is the policy's pure DUE GATE, the same
	# query owners with their own deadlines use (BossSchedule regular events),
	# so a DUE_TIME timer accepts on exactly the moments that gate calls DUE.
	var gate := policy.gate_at(now, policy.earliest_seconds, eligible, blocked)
	if gate == EncounterTimingPolicy.Gate.BLOCKED:
		blocked_ticks += 1
		return false
	if gate != EncounterTimingPolicy.Gate.DUE:
		return false
	if policy.is_deterministic():
		_status = Status.PENDING
		return true
	if policy.has_guarantee() and policy.reached(now, policy.guarantee_seconds):
		guaranteed = true
		_status = Status.PENDING
		return true
	_eligible += credit
	if policy.cadence == EncounterTimingPolicy.Cadence.NEXT_ROLL_AT:
		if not policy.reached(now, _next_roll_at):
			return false
		# Due again one interval after THIS roll, whatever its outcome.
		_next_roll_at = now + policy.roll_interval_seconds
	elif policy.cadence == EncounterTimingPolicy.Cadence.CARRIED_INTERVAL:
		_carried += credit
		if _carried + policy.threshold_tolerance < policy.roll_interval_seconds:
			return false
		# One roll per interval; the remainder is kept, at most half an
		# interval, so a long frame can never bank a second roll.
		_carried = clampf(_carried - policy.roll_interval_seconds, 0.0, policy.roll_interval_seconds * 0.5)
	else:
		# ROLL_WAIT: eligible, unblocked time counts towards the next roll;
		# the first eligible tick rolls at once (the wait starts at zero).
		_roll_wait -= credit
		if _roll_wait > policy.threshold_tolerance:
			return false
	return _roll()


func _roll() -> bool:
	rolls += 1
	var chance := policy.chance_for(_failures, _eligible)
	last_chance = chance
	var accepted := false
	if policy.draw_every_roll:
		accepted = _rng.randf() < chance
	else:
		accepted = chance >= 1.0 or (chance > 0.0 and _rng.randf() < chance)
	if accepted:
		_status = Status.PENDING
		return true
	_failures += 1
	if policy.cadence == EncounterTimingPolicy.Cadence.ROLL_WAIT:
		# A fresh full interval, never "interval minus overshoot": no burst.
		_roll_wait = policy.roll_interval_seconds
	return false


func _credit(step: float) -> float:
	return minf(step, policy.max_step_seconds) if policy.max_step_seconds > 0.0 else step


func _elapsed_cap() -> float:
	if policy.clock == EncounterTimingPolicy.Clock.CALLER:
		return EncounterTimingPolicy.MAX_CLOCK_SECONDS * 4.0
	return EncounterTimingPolicy.MAX_SECONDS * 4.0


func consume() -> bool:
	# The genuine placement/start. Exactly once, only after acceptance.
	if _status != Status.PENDING:
		consume_refusals += 1
		return false
	_status = Status.CONSUMED
	return true


func mark_consumed() -> void:
	# For a caller whose event already exists (restored or adapted data):
	# nothing can be accepted or consumed any more.
	_started = true
	_status = Status.CONSUMED


func force_accept() -> bool:
	# See OPT-IN CALLER HOOKS: an authorized debug/preview acceptance. No
	# roll, no RNG, no clock change.
	if _status != Status.WAITING:
		return false
	_started = true
	_status = Status.PENDING
	forced += 1
	return true


func decline() -> bool:
	# See OPT-IN CALLER HOOKS: the accepted chance is dropped; the roll state
	# (failures, eligible time, carried time, next roll) is kept as it was
	# right after the accepting roll.
	if _status != Status.PENDING:
		return false
	_status = Status.WAITING
	declines += 1
	return true


func rearm() -> void:
	# See OPT-IN CALLER HOOKS: the next occurrence of a recurring event.
	_status = Status.WAITING
	_failures = 0
	_roll_wait = 0.0
	_carried = 0.0
	_eligible = 0.0
	_next_roll_at = policy.earliest_seconds
	guaranteed = false
	rearms += 1


# ---------------------------------------------------------------- snapshot --

func to_snapshot() -> Dictionary:
	var data := {"version": SNAPSHOT_VERSION, "elapsed": _elapsed, "roll_wait": _roll_wait, "failures": _failures,
		"status": _status, "seed": _seed, "rng_state": _rng.state, "rolls": rolls, "guaranteed": guaranteed,
		"started": _started}
	if policy.uses_shape_options():
		# Shape state only for shaped policies: a default-shaped timer keeps
		# its historical snapshot exactly.
		data["eligible"] = _eligible
		data["carried"] = _carried
		data["next_roll_at"] = _next_roll_at
	return data


func restore_snapshot(data: Dictionary) -> bool:
	# Sanitized; an unsupported version changes nothing. The policy is the
	# caller's current one (setup() first), never part of the data. Restoring
	# an adopted stream restores that stream (the timer is its only user).
	if data.get("version", -1) != SNAPSHOT_VERSION:
		return false
	var raw_status: Variant = data.get("status", Status.WAITING)
	var clean_status: int = Status.WAITING
	if (raw_status is int or raw_status is float) and is_finite(float(raw_status)):
		clean_status = clampi(int(raw_status), Status.WAITING, Status.CONSUMED)
	_elapsed = _number(data.get("elapsed", 0.0), 0.0, _elapsed_cap())
	_roll_wait = _number(data.get("roll_wait", 0.0), 0.0, policy.roll_interval_seconds)
	_failures = int(_number(data.get("failures", 0), 0.0, 1000.0))
	rolls = int(_number(data.get("rolls", 0), 0.0, 100000.0))
	guaranteed = data.get("guaranteed", false) == true
	_eligible = _number(data.get("eligible", 0.0), 0.0, _elapsed_cap())
	_carried = _number(data.get("carried", 0.0), 0.0, policy.roll_interval_seconds)
	_next_roll_at = _number(data.get("next_roll_at", policy.earliest_seconds), 0.0,
		_elapsed_cap() + policy.roll_interval_seconds)
	var raw_seed: Variant = data.get("seed", _seed)
	if raw_seed is int:
		_seed = raw_seed
	_rng.seed = _seed
	var raw_state: Variant = data.get("rng_state", null)
	if raw_state is int:
		_rng.state = raw_state
	_status = clean_status
	_started = data.get("started", false) == true or _elapsed > 0.0 or _status != Status.WAITING
	return true


func snapshot() -> Dictionary:
	var data := to_snapshot()
	data["blocked_ticks"] = blocked_ticks
	data["consume_refusals"] = consume_refusals
	data["next_chance"] = next_chance()
	if policy.uses_shape_options():
		data["last_chance"] = last_chance
		data["forced"] = forced
		data["declines"] = declines
		data["rearms"] = rearms
	return data


static func _number(value: Variant, low: float, high: float) -> float:
	if (value is float or value is int) and is_finite(float(value)):
		return clampf(float(value), low, high)
	return low
