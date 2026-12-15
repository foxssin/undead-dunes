class_name EncounterTimer
extends RefCounted

# ---------------------------------------------------------------------------
# EncounterTimer: the run-local scheduling state of ONE optional encounter or
# event, driven by an immutable EncounterTimingPolicy (a sanitized private
# copy). One timer per scheduled thing per run; a new run creates new timers.
#
# OWNS (never stored in a shared resource)
#   elapsed     active seconds since the timer was armed (every tick)
#   roll wait   eligible, unblocked seconds until the next roll (ODDS)
#   failures    failed rolls so far (raises the next chance)
#   status      WAITING -> PENDING (the chance was ACCEPTED) -> CONSUMED
#   rng         its OWN RandomNumberGenerator (seeded by the caller); no
#               other random stream is read or advanced
#
# THE CALLER OWNS what a tick means: it calls tick(delta, eligible, blocked)
# once per active frame it counts (menus, pause, travel or unsupported areas
# simply do not tick), decides eligibility (rank, prerequisites, travel) and
# blockers (boss fights, trials), places the event, and calls consume() ONLY
# on the genuine placement/start. Rewards and outcomes stay with the caller.
#
# GUARANTEES
#   - At most ONE roll per tick, never a catch-up burst: a long frame, a late
#     eligibility or a long blocked phase leads to one roll at most, and the
#     next roll waits a full interval of eligible, unblocked time.
#   - No RNG while ineligible, blocked, before the earliest time, for
#     DUE_TIME, for a guarantee or for a chance >= 1.
#   - PENDING survives any later ineligibility or blocker (unavailable
#     placement, travel, boss): nothing re-rolls, nothing is lost, and the
#     caller retries placement until it consumes it.
#   - consume() succeeds exactly once, and only from PENDING.
# ---------------------------------------------------------------------------

enum Status { WAITING, PENDING, CONSUMED }

const SNAPSHOT_VERSION := 1
# Accumulated frame deltas are not exact: thresholds are met within this.
const EPSILON := 0.0001

var policy: EncounterTimingPolicy = EncounterTimingPolicy.new().sanitized()
var _elapsed := 0.0
var _roll_wait := 0.0
var _failures := 0
var _status: int = Status.WAITING
var _seed := 0
var _rng := RandomNumberGenerator.new()
var _started := false

# Diagnostics (tests and inspectors; gameplay never reads them).
var rolls: int = 0
var guaranteed := false
var blocked_ticks: int = 0
var consume_refusals: int = 0


func _init(source: EncounterTimingPolicy = null, seed_value: int = 0) -> void:
	setup(source, seed_value)


func setup(source: EncounterTimingPolicy, seed_value: int) -> bool:
	# (Re)configure an UNSTARTED timer (no tick yet). A started timer keeps
	# its policy and RNG so a late configuration can never re-roll anything.
	if _started:
		return false
	policy = (source if source != null else EncounterTimingPolicy.new()).sanitized()
	_seed = seed_value
	_rng.seed = seed_value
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


func next_chance() -> float:
	return policy.chance_after(_failures)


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
	# One counted active frame. Returns true exactly on the tick that accepts
	# the chance (WAITING -> PENDING).
	if _status != Status.WAITING:
		return false
	var step := delta if is_finite(delta) and delta > 0.0 else 0.0
	_started = true
	_elapsed = minf(_elapsed + step, EncounterTimingPolicy.MAX_SECONDS * 4.0)
	if blocked:
		blocked_ticks += 1
		return false
	if not eligible or _elapsed + EPSILON < policy.earliest_seconds:
		return false
	if policy.is_deterministic():
		_status = Status.PENDING
		return true
	if policy.has_guarantee() and _elapsed + EPSILON >= policy.guarantee_seconds:
		guaranteed = true
		_status = Status.PENDING
		return true
	# Eligible, unblocked time counts towards the next roll; the first
	# eligible tick rolls at once (the wait starts at zero).
	_roll_wait -= step
	if _roll_wait > EPSILON:
		return false
	rolls += 1
	var chance := policy.chance_after(_failures)
	if chance >= 1.0 or (chance > 0.0 and _rng.randf() < chance):
		_status = Status.PENDING
		return true
	_failures += 1
	# A fresh full interval, never "interval minus overshoot": no burst.
	_roll_wait = policy.roll_interval_seconds
	return false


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


# ---------------------------------------------------------------- snapshot --

func to_snapshot() -> Dictionary:
	return {"version": SNAPSHOT_VERSION, "elapsed": _elapsed, "roll_wait": _roll_wait, "failures": _failures,
		"status": _status, "seed": _seed, "rng_state": _rng.state, "rolls": rolls, "guaranteed": guaranteed,
		"started": _started}


func restore_snapshot(data: Dictionary) -> bool:
	# Sanitized; an unsupported version changes nothing. The policy is the
	# caller's current one (setup() first), never part of the data.
	if data.get("version", -1) != SNAPSHOT_VERSION:
		return false
	var raw_status: Variant = data.get("status", Status.WAITING)
	var clean_status: int = Status.WAITING
	if (raw_status is int or raw_status is float) and is_finite(float(raw_status)):
		clean_status = clampi(int(raw_status), Status.WAITING, Status.CONSUMED)
	_elapsed = _number(data.get("elapsed", 0.0), 0.0, EncounterTimingPolicy.MAX_SECONDS * 4.0)
	_roll_wait = _number(data.get("roll_wait", 0.0), 0.0, policy.roll_interval_seconds)
	_failures = int(_number(data.get("failures", 0), 0.0, 1000.0))
	rolls = int(_number(data.get("rolls", 0), 0.0, 100000.0))
	guaranteed = data.get("guaranteed", false) == true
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
	return data


static func _number(value: Variant, low: float, high: float) -> float:
	if (value is float or value is int) and is_finite(float(value)):
		return clampf(float(value), low, high)
	return low
