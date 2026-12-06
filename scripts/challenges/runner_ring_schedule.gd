class_name RunnerRingSchedule
extends RefCounted

# ---------------------------------------------------------------------------
# RunnerRingSchedule: the PURE schedule of the recurring Endless Runner ring
# (no nodes, no physics, no other run stream). Owned by RunnerRingEncounter,
# one per run; a new run builds a new one (Restart/Title free the old).
#
# CLOCK (eligible active seconds)
#   `clock` advances only through advance(delta), which the encounter calls on
#   PLAYING frames while the player is on the bound area of the bound map.
#   Pause, every modal, travel fades, SECURED/RESULT and other areas (the
#   Cistern) therefore freeze it. Non-finite or negative deltas are rejected
#   (counted, nothing changes). A large finite delta is credited in full, but
#   it can never produce more than ONE roll opportunity (see ROLLS).
#
# STATES
#   WAITING  no attempt. An opportunity is DUE when clock >= next_roll_at.
#            A due opportunity is SINGLE: it waits (no roll, no draw) while the
#            caller reports that gameplay forbids a ring, however long, and
#            never accumulates a second one.
#   PENDING  a roll succeeded; ONE attempt waits for capacity/placement. The
#            caller reports each failed try (note_retry); after
#            max_pending_retries failed tries the attempt LAPSES. A lost
#            permission (boss priority, scripted activity, off-area) cancels
#            it at once (cancel_pending). Neither rolls again.
#   RUNNING  accept() froze the requested count (count_for(run time)) and
#            issued an event token. finish(token) ends it exactly once (stale
#            or duplicate tokens are refused).
#
# ROLLS (seeded, independent stream)
#   roll() draws ONE float from this model's own RandomNumberGenerator only
#   when an opportunity is due AND the caller permits it, then moves
#   next_roll_at to clock + roll_interval_seconds (no catch-up of missed grid
#   points). chance (15 %) decides success. No other run stream (loot/Cure,
#   gland, upgrade, Oasis, caravan existence, director) is ever touched.
#
# TIMING SUMMARY (shipped values)
#   first opportunity at clock 180 s; then one roll per 30 eligible seconds
#   after the previous roll; a lapsed or cancelled attempt never rolls again
#   sooner than one interval after that roll; after an event END the next
#   opportunity is at end + 120 s (the cooldown counts eligible seconds only).
# ---------------------------------------------------------------------------

enum State { WAITING, PENDING, RUNNING }

const ROLL_NONE := 0
const ROLL_MISS := 1
const ROLL_SUCCESS := 2
const TIME_EPSILON := 0.0001

var rules: RunnerRingRules
var rng := RandomNumberGenerator.new()
var state: State = State.WAITING
var clock: float = 0.0
var next_roll_at: float = 0.0
var pending_retries: int = 0
var event_token: int = 0
var frozen_count: int = 0
var accepted_run_time: float = -1.0
var accepted_clock: float = -1.0
var ended_clock: float = -1.0

# Diagnostics (validation and the debug inspector; never read by gameplay).
var rolls: int = 0
var successes: int = 0
var misses: int = 0
var accepts: int = 0
var ends: int = 0
var lapses: int = 0
var cancels: int = 0
var rejected_deltas: int = 0
var rejected_calls: int = 0
var blocked_checks: int = 0


func _init(ring_rules: RunnerRingRules = null, seed_value: int = 0) -> void:
	rules = ring_rules if ring_rules != null else RunnerRingRules.new().sanitized()
	if seed_value != 0:
		rng.seed = seed_value
	else:
		rng.randomize()
	next_roll_at = rules.first_roll_seconds


func advance(delta: float) -> bool:
	# Eligible active time only (see CLOCK). false = rejected delta.
	if not is_finite(delta) or delta < 0.0:
		rejected_deltas += 1
		return false
	clock += delta
	return true


func is_due() -> bool:
	return state == State.WAITING and clock + TIME_EPSILON >= next_roll_at


func roll(permitted: bool) -> int:
	# At most ONE draw per due opportunity (see ROLLS). A forbidden due
	# opportunity stays due and draws nothing.
	if not is_due():
		return ROLL_NONE
	if not permitted:
		blocked_checks += 1
		return ROLL_NONE
	var value := rng.randf()
	rolls += 1
	next_roll_at = clock + rules.roll_interval_seconds
	if value < rules.chance:
		successes += 1
		state = State.PENDING
		pending_retries = 0
		return ROLL_SUCCESS
	misses += 1
	return ROLL_MISS


func note_retry() -> bool:
	# One failed capacity/placement try of the PENDING attempt. Returns true
	# when the attempt lapsed with it (bounded, see STATES).
	if state != State.PENDING:
		rejected_calls += 1
		return false
	pending_retries += 1
	if pending_retries > rules.max_pending_retries:
		lapses += 1
		_back_to_waiting()
		return true
	return false


func cancel_pending() -> bool:
	# A lost permission while PENDING (boss priority, other activity, area).
	if state != State.PENDING:
		return false
	cancels += 1
	_back_to_waiting()
	return true


func accept(run_seconds: float) -> int:
	# PENDING -> RUNNING with the requested count frozen. Returns the event
	# token (> 0), or 0 when refused (not pending).
	if state != State.PENDING:
		rejected_calls += 1
		return 0
	state = State.RUNNING
	event_token += 1
	accepts += 1
	frozen_count = rules.count_for(run_seconds)
	accepted_run_time = run_seconds
	accepted_clock = clock
	return event_token


func finish(token: int) -> bool:
	# The ONE end of the running event (stale/duplicate tokens refused). The
	# cooldown starts at THIS clock value.
	if state != State.RUNNING or token != event_token or token <= 0:
		rejected_calls += 1
		return false
	state = State.WAITING
	ends += 1
	ended_clock = clock
	next_roll_at = clock + rules.cooldown_seconds
	return true


func count_for(run_seconds: float) -> int:
	return rules.count_for(run_seconds)


func is_running() -> bool:
	return state == State.RUNNING


func is_pending() -> bool:
	return state == State.PENDING


func _back_to_waiting() -> void:
	state = State.WAITING
	pending_retries = 0
	# The opportunity was already consumed by its roll; never re-roll sooner
	# than one interval after a lapse/cancel either.
	if next_roll_at <= clock + TIME_EPSILON:
		next_roll_at = clock + rules.roll_interval_seconds


func snapshot() -> Dictionary:
	return {"state": State.keys()[state], "clock": snappedf(clock, 0.001), "next_roll_at": snappedf(next_roll_at, 0.001),
		"pending_retries": pending_retries, "token": event_token, "count": frozen_count,
		"accepted_run_time": snappedf(accepted_run_time, 0.001), "ended_clock": snappedf(ended_clock, 0.001),
		"rolls": rolls, "successes": successes, "misses": misses, "accepts": accepts, "ends": ends,
		"lapses": lapses, "cancels": cancels, "rejected_deltas": rejected_deltas, "rejected_calls": rejected_calls,
		"blocked_checks": blocked_checks}
