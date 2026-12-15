class_name OasisModel
extends RefCounted

# ---------------------------------------------------------------------------
# OasisModel: the pure MODEL behind the oasis.
#
# WHY A SEPARATE MODEL
# Spawn opportunities, the lifetime, the cooldown and the channel progress
# are plain arithmetic on ACTIVE play time, with ONE seeded random number per
# opportunity. No nodes, timers or audio: OasisField (the node) turns events
# into visuals/sounds, the Arena turns a finished channel into a RunState
# call. Pause, upgrade modal and result screens freeze everything because
# nobody calls advance() then. Fully deterministic with a fixed seed.
#
# STATES
#   IDLE      no oasis. After rules.first_check_seconds of the run, eligible
#             time accumulates and one roll happens per check interval.
#   ACTIVE    one oasis exists (at most one, ever). Its lifetime runs; the
#             channel progress grows while the player stands in the ring.
#   COOLDOWN  after a use or an expiry; nothing accumulates until it ends.
# Transitions: IDLE -> ACTIVE (appear(), called by the field after it found a
# position for a rolled EVENT_APPEAR), ACTIVE -> COOLDOWN (complete_used() or
# lifetime expiry), COOLDOWN -> IDLE (cooldown elapsed).
#
# CHANNEL (advance_channel, called from the Arena's PHYSICS step, before the
# contact poll, so a finished channel is judged before a same-step bite)
#   inside the ring and able to benefit -> progress += delta
#   left the ring / cannot benefit      -> progress resets to 0 (interrupt)
#   interrupt()  (an accepted hit)      -> progress resets to 0
#   progress >= channel_seconds         -> EVENT_CHANNEL_COMPLETE; the Arena
#                                          resolves it and reports back with
#                                          complete_used() or
#                                          complete_rejected().
#
# REWARD CHOICE PENDING
# A completed channel opens the paused oasis reward modal
# (arena Flow.OASIS) instead of applying a cure at once. Between
# EVENT_CHANNEL_COMPLETE and the arena's answer, awaiting_choice is true:
# advance_channel() then reports nothing (no second completion, no reset),
# and only complete_used() (a VALID reward was claimed; the oasis dries up)
# or complete_rejected() (nothing was claimed; the oasis stays) end it.
# A completion also needs a POSITIVE time step: the zero-time re-check the
# arena runs when Sand Step protection ends can never complete (or credit)
# a channel twice.
#
# RANDOMNESS: exactly one randf() per opportunity roll, nothing else, so a
# seed reproduces the whole appearance sequence. Seed 0 randomizes.
#
# OPPORTUNITY TIMING (the shared EncounterTimer, see docs/ARCHITECTURE.md
# "Encounter timing"). `opportunity` is a run-local timer driven by
# timing_policy(rules): ODDS on the CALLER clock (the run's elapsed time the
# Arena passes in), CARRIED_INTERVAL cadence (the first roll after one full
# check interval, the overshoot carried up to half an interval),
# PER_ELIGIBLE_SECOND chance growth, at most MAX_STEP credited per frame, one
# draw on EVERY roll (draw_every_roll) and no threshold tolerance. The timer
# draws from `rng` itself (adopt_rng), so seeding, the stream and its state
# are exactly the shipped ones. The model ticks it only while IDLE and
# rolls_allowed; ACTIVE lifetime and COOLDOWN stay here and simply do not
# tick it. appear() consumes the accepted chance and re-arms the timer for
# the next oasis (eligible time and carried time reset, as before);
# decline_appear() hands the chance back (EncounterTimer.decline), keeping the
# eligible time, so the next roll follows one check interval later exactly
# like the shipped rule. eligible_seconds and check_timer are published
# mirrors of the timer for the HUD, validation and tests.
# ---------------------------------------------------------------------------

enum State { IDLE, ACTIVE, COOLDOWN }

const EVENT_NONE := &""
const EVENT_APPEAR := &"appear"
const EVENT_EXPIRED := &"expired"
const EVENT_CHANNEL_STARTED := &"channel_started"
const EVENT_CHANNEL_COMPLETE := &"channel_complete"
const EVENT_INTERRUPTED := &"interrupted"

var rules: OasisRules
var rng := RandomNumberGenerator.new()
var state: State = State.IDLE
# The run-local opportunity timer (see OPPORTUNITY TIMING); draws from `rng`.
var opportunity: EncounterTimer
# Eligible seconds since the last appearance (drives the chance). A mirror of
# opportunity.eligible_seconds(), refreshed after every tick/appear.
var eligible_seconds: float = 0.0
# Credited seconds since the last roll. A mirror of
# opportunity.carried_seconds().
var check_timer: float = 0.0
var cooldown_remaining: float = 0.0
var lifetime_remaining: float = 0.0
# Seconds of uninterrupted standing in the ring (0 .. channel_seconds).
var channel_progress: float = 0.0
# True after EVENT_APPEAR was returned until appear()/decline_appear().
var appear_pending := false
# True between EVENT_CHANNEL_COMPLETE and complete_used() /
# complete_rejected() (see REWARD CHOICE PENDING).
var awaiting_choice := false

# Statistics (validation and the report; never read by gameplay).
var rolls: int = 0
var appearances: int = 0
var expiries: int = 0
var uses: int = 0
var rejections: int = 0
var interruptions: int = 0
var declined: int = 0
# The chance used by every roll so far (capped), for distribution tests.
var roll_chances: Array[float] = []
const ROLL_HISTORY_LIMIT := 256
# Longest frame credited to eligible time / the roll timer (seconds).
const MAX_STEP := 0.25


func _init(source_rules: OasisRules = null, seed_value: int = 0) -> void:
	rules = (source_rules if source_rules != null else OasisRules.new()).sanitized()
	if seed_value != 0:
		rng.seed = seed_value
	else:
		rng.randomize()
	# The timer's own seed is irrelevant: it adopts `rng` before any tick.
	opportunity = EncounterTimer.new(timing_policy(rules), 0)
	opportunity.adopt_rng(rng)


static func timing_policy(source: OasisRules) -> EncounterTimingPolicy:
	# The shipped opportunity rules expressed as a shared timing policy (see
	# OPPORTUNITY TIMING). `source` is a sanitized OasisRules; every value is
	# taken over unchanged (its bounds lie inside the policy's bounds).
	var policy := EncounterTimingPolicy.new()
	policy.kind = EncounterTimingPolicy.Kind.ODDS
	policy.clock = EncounterTimingPolicy.Clock.CALLER
	policy.cadence = EncounterTimingPolicy.Cadence.CARRIED_INTERVAL
	policy.chance_growth = EncounterTimingPolicy.ChanceGrowth.PER_ELIGIBLE_SECOND
	policy.earliest_seconds = source.first_check_seconds
	policy.roll_interval_seconds = source.check_interval_seconds
	policy.base_chance = source.base_chance
	policy.chance_step = 0.0
	policy.chance_per_eligible_second = source.chance_per_eligible_second
	policy.max_chance = source.max_chance
	policy.guarantee_seconds = -1.0
	policy.max_step_seconds = MAX_STEP
	policy.draw_every_roll = true
	# `elapsed < first_check_seconds` and `check_timer < interval` were exact
	# comparisons: no tolerance.
	policy.threshold_tolerance = 0.0
	return policy.sanitized()


func current_chance() -> float:
	# clamp(base + per-second rate x eligible seconds, 0, max_chance).
	return opportunity.next_chance()


func is_active() -> bool:
	return state == State.ACTIVE


func get_channel_ratio() -> float:
	return clampf(channel_progress / maxf(rules.channel_seconds, 0.001), 0.0, 1.0)


func advance(delta: float, elapsed: float, rolls_allowed: bool = true) -> StringName:
	# One frame of ACTIVE play (Arena._process while PLAYING). Returns
	# EVENT_APPEAR (the field must call appear() or decline_appear()),
	# EVENT_EXPIRED or EVENT_NONE. A long frame performs at most one roll.
	# rolls_allowed = false (an area without oases, the cistern)
	# stops IDLE eligibility from accumulating and rolling there, while an
	# ACTIVE oasis keeps losing lifetime and a COOLDOWN keeps running: time
	# passes everywhere, new oases only appear where they are allowed.
	if not is_finite(delta) or delta <= 0.0 or appear_pending:
		return EVENT_NONE
	match state:
		State.IDLE:
			if not rolls_allowed:
				return EVENT_NONE
			# The timer compares `elapsed` (the run clock) with
			# first_check_seconds, credits at most MAX_STEP of eligible time
			# (a hitch can neither raise the chance in one jump nor bank
			# several rolls) and rolls once per carried check interval.
			var rolls_before := opportunity.rolls
			opportunity.tick_clock(elapsed, delta, true, false)
			eligible_seconds = opportunity.eligible_seconds()
			check_timer = opportunity.carried_seconds()
			if opportunity.rolls == rolls_before:
				return EVENT_NONE
			rolls += 1
			roll_chances.append(opportunity.last_chance)
			if roll_chances.size() > ROLL_HISTORY_LIMIT:
				roll_chances.remove_at(0)
			if opportunity.is_pending():
				appear_pending = true
				return EVENT_APPEAR
		State.ACTIVE:
			lifetime_remaining = maxf(0.0, lifetime_remaining - delta)
			if lifetime_remaining <= 0.0:
				expiries += 1
				_enter_cooldown(rules.cooldown_after_expiry)
				return EVENT_EXPIRED
		State.COOLDOWN:
			cooldown_remaining = maxf(0.0, cooldown_remaining - delta)
			if cooldown_remaining <= 0.0:
				state = State.IDLE
				check_timer = 0.0
	return EVENT_NONE


func appear() -> void:
	# The field placed the oasis (the genuine placement consumes the accepted
	# chance; a debug spawn has none). The timer is re-armed for the next
	# oasis: the chance resets with the eligible time, as before.
	appear_pending = false
	state = State.ACTIVE
	lifetime_remaining = rules.lifetime_seconds
	if opportunity.is_pending():
		opportunity.consume()
	opportunity.rearm()
	eligible_seconds = opportunity.eligible_seconds()
	check_timer = opportunity.carried_seconds()
	channel_progress = 0.0
	appearances += 1


func decline_appear() -> void:
	# The field could not place it (no player yet): the accepted chance is
	# handed back, the eligible time is kept so the chance is not reset by an
	# appearance that never happened, and the next roll follows one check
	# interval later (the shipped rule; never an immediate re-roll).
	appear_pending = false
	opportunity.decline()
	declined += 1


func advance_channel(delta: float, inside: bool, can_benefit: bool) -> StringName:
	# See CHANNEL in the header. Physics step, PLAYING only.
	if state != State.ACTIVE or awaiting_choice or not is_finite(delta) or delta < 0.0:
		return EVENT_NONE
	if not inside or not can_benefit:
		if channel_progress > 0.0:
			channel_progress = 0.0
			interruptions += 1
			return EVENT_INTERRUPTED
		return EVENT_NONE
	var was_idle := channel_progress <= 0.0
	channel_progress = minf(channel_progress + delta, rules.channel_seconds)
	if delta > 0.0 and channel_progress >= rules.channel_seconds - 0.000001:
		awaiting_choice = true
		return EVENT_CHANNEL_COMPLETE
	return EVENT_CHANNEL_STARTED if was_idle and delta > 0.0 else EVENT_NONE


func interrupt() -> bool:
	# An accepted hit resets the channel. Returns true if progress was lost.
	# A finished channel waiting for the reward choice is not interrupted
	# (no hit can be accepted outside PLAYING anyway).
	if channel_progress <= 0.0 or awaiting_choice:
		return false
	channel_progress = 0.0
	interruptions += 1
	return true


func complete_used() -> void:
	# The Arena applied ONE reward (drink, supplies or blessing; through the
	# legacy cure-only path: healed or stored a cure): one use only.
	awaiting_choice = false
	if state != State.ACTIVE:
		return
	uses += 1
	_enter_cooldown(rules.cooldown_after_use)


func complete_rejected() -> void:
	# The Arena could not apply anything: the oasis stays, the progress
	# starts again from zero.
	awaiting_choice = false
	rejections += 1
	channel_progress = 0.0


func _enter_cooldown(seconds: float) -> void:
	state = State.COOLDOWN
	cooldown_remaining = seconds
	lifetime_remaining = 0.0
	channel_progress = 0.0
	check_timer = 0.0
	if cooldown_remaining <= 0.0:
		state = State.IDLE
