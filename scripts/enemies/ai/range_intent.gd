extends RefCounted

# ---------------------------------------------------------------------------
# RangeIntent: a reusable distance decision APPROACH / HOLD / RETREAT with
# hysteresis (docs/ARCHITECTURE.md "Enemy AI core"). Pure model: no node, no
# SceneTree, no autoload; preloaded by path. One instance per actor, built
# from a sanitized RangeBand COPY (scripts/definitions/range_band.gd). First
# user: the Bloated (scripts/enemies/bloated_enemy.gd).
#
# IT DECIDES, IT NEVER MOVES. The owner maps the intent onto its OWN existing
# locomotion (the Bloated: APPROACH = the inherited chase, HOLD = no voluntary
# motion, RETREAT = away from the target at the same pursuit_speed()). Speed,
# steering, knockback, shoves and pulls stay the owner's / enemy.gd's.
#
# BAND HYSTERESIS (band_state; a pure function of the distance history)
#   HOLD      -> RETREAT   distance < preferred_min - hysteresis
#   HOLD      -> APPROACH  distance > preferred_max + hysteresis
#   RETREAT   -> HOLD      distance >= preferred_min (band edge reached)
#   APPROACH  -> HOLD      distance <= preferred_max
# A body therefore stops exactly at the band edge and needs a real drift of
# `hysteresis` metres before it moves again: no zigzag at a threshold, also
# when a knockback or the target nudges it across. A fresh decision (first
# update, reset()) classifies without memory (below / inside / above the
# band). A jump across the whole band (teleport) goes straight to the other
# side.
#
# PRESSURE (the owner's reason to stand closer than the band says; one value
# per step, never stored by the owner as a second state machine)
#   PRESSURE_NONE      the band alone.
#   PRESSURE_CLOSE_IN  a HOLD beyond preferred_min becomes APPROACH until the
#                      inner edge is reached (own hysteresis: restarts only
#                      beyond preferred_min + hysteresis). Used while the actor
#                      is off screen, so it walks into view instead of
#                      holding unseen. Never suppresses a RETREAT.
#   PRESSURE_CHASE     APPROACH regardless of the band (the legacy chase).
#                      Used while the actor's own attack reported a BLOCKED
#                      line, so it repositions around the obstacle through
#                      the ordinary pursuit steering instead of freezing.
#                      band_state keeps tracking the distance underneath, so
#                      the band takes over again the moment the pressure ends.
#
# CORNERED FALLBACK (no endless pressing into a wall, a corner or a crowd)
# note_motion() reports each step's requested vs real planar motion. A
# RETREAT that keeps making less than STALL_PROGRESS of its request for
# STALL_SECONDS (terrain steering and the crowd rest had their chance) turns
# into HOLD for CORNERED_HOLD_SECONDS, then retreating is tried again. Bounded,
# harmless (standing still), and the next attempt starts from a fresh
# steering decision because the intent changes.
#
# `changed` is true for exactly the step on which `intent` differs from the
# previous step's intent; the owner forwards that to Enemy.
# notify_locomotion_intent_changed() (crowd rest / stale detour).
# ---------------------------------------------------------------------------

const RangeBandScript := preload("res://scripts/definitions/range_band.gd")

const APPROACH := 0
const HOLD := 1
const RETREAT := 2

const PRESSURE_NONE := 0
const PRESSURE_CLOSE_IN := 1
const PRESSURE_CHASE := 2

# CORNERED FALLBACK.
const STALL_PROGRESS := 0.25
const STALL_SECONDS := 0.6
const CORNERED_HOLD_SECONDS := 1.5
# Requests below this (metres per step) are no motion at all.
const MIN_REQUEST := 0.0005

var preferred_min: float = RangeBandScript.DEFAULT_MIN
var preferred_max: float = RangeBandScript.DEFAULT_MAX
var hysteresis: float = RangeBandScript.DEFAULT_HYSTERESIS
var band_state: int = HOLD
var intent: int = HOLD
var changed := false
var decided := false
var closing := false
var stall_time: float = 0.0
var cornered_left: float = 0.0
# Diagnostics (tests, inspector; gameplay never reads them).
var updates: int = 0
var transitions: int = 0
var band_transitions: int = 0
var cornered_episodes: int = 0
var resets: int = 0


func configure(band: Resource, attack_min: float = -1.0, attack_max: float = -1.0) -> void:
	# Copies a RangeBand (null = the defaults) through its sanitizer, then fits
	# it INSIDE an attack's own range when one is given (attack_min / max >= 0):
	# the hysteresis thresholds must stay where the attack can still start.
	# The attack's own gate is never changed by this. A range too narrow for
	# the band keeps the sanitized band unchanged.
	var source: Resource = band
	if source == null or source.get_script() != RangeBandScript:
		source = RangeBandScript.new()
	var clean: Resource = source.call(&"sanitized")
	preferred_min = float(clean.get(&"preferred_min"))
	preferred_max = float(clean.get(&"preferred_max"))
	hysteresis = float(clean.get(&"hysteresis"))
	if is_finite(attack_min) and is_finite(attack_max) and attack_min >= 0.0 \
			and attack_max - attack_min >= 2.0 * hysteresis + 0.1:
		var low := maxf(preferred_min, attack_min + hysteresis)
		var high := minf(preferred_max, attack_max - hysteresis)
		if low > high:
			# The band lay outside the attack range: its edge nearest to it.
			low = clampf(preferred_min, attack_min + hysteresis, attack_max - hysteresis)
			high = low
		preferred_min = low
		preferred_max = high
	reset()


func reset() -> void:
	# A new target (or an explicit restart): the next update classifies the
	# distance without memory. `intent` is kept so `changed` stays truthful.
	decided = false
	closing = false
	stall_time = 0.0
	cornered_left = 0.0
	resets += 1


func classify(distance: float) -> int:
	# Memory-less decision (first update, after reset()).
	if distance < preferred_min:
		return RETREAT
	if distance > preferred_max:
		return APPROACH
	return HOLD


func next_band_state(state: int, distance: float) -> int:
	# One hysteresis transition from `state` (see BAND HYSTERESIS).
	match state:
		RETREAT:
			if distance < preferred_min:
				return RETREAT
			return APPROACH if distance > preferred_max + hysteresis else HOLD
		APPROACH:
			if distance > preferred_max:
				return APPROACH
			return RETREAT if distance < preferred_min - hysteresis else HOLD
	if distance < preferred_min - hysteresis:
		return RETREAT
	if distance > preferred_max + hysteresis:
		return APPROACH
	return HOLD


func update(distance: float, pressure: int, delta: float) -> int:
	# ONE decision per owner step. `distance` = flat metres to the target
	# (INF = very far, NaN = unknown: keeps the last band state). `delta`
	# only ages the cornered fallback.
	updates += 1
	var previous := intent
	if not is_nan(distance):
		var value := maxf(distance, 0.0)
		if not decided:
			band_state = classify(value)
			decided = true
		else:
			var next := next_band_state(band_state, value)
			if next != band_state:
				band_transitions += 1
				band_state = next
	var out := band_state
	match pressure:
		PRESSURE_CHASE:
			out = APPROACH
			closing = false
		PRESSURE_CLOSE_IN:
			if out == HOLD and not is_nan(distance):
				closing = distance > preferred_min if closing else distance > preferred_min + hysteresis
				if closing:
					out = APPROACH
			else:
				closing = false
		_:
			closing = false
	if is_finite(delta) and delta > 0.0 and cornered_left > 0.0:
		cornered_left = maxf(0.0, cornered_left - delta)
	if out == RETREAT and cornered_left > 0.0:
		out = HOLD
	if out != RETREAT:
		stall_time = 0.0
	intent = out
	changed = intent != previous
	if changed:
		transitions += 1
	return intent


func note_motion(requested: float, moved: float, delta: float) -> void:
	# After the owner's step: requested / moved planar metres of THIS step
	# (see CORNERED FALLBACK). Only a RETREAT is judged.
	if intent != RETREAT or not is_finite(requested) or requested < MIN_REQUEST:
		stall_time = 0.0
		return
	if is_finite(moved) and moved >= requested * STALL_PROGRESS:
		stall_time = 0.0
		return
	stall_time += maxf(delta, 0.0) if is_finite(delta) else 0.0
	if stall_time >= STALL_SECONDS:
		stall_time = 0.0
		cornered_left = CORNERED_HOLD_SECONDS
		cornered_episodes += 1


func is_cornered() -> bool:
	return cornered_left > 0.0


static func intent_name(value: int) -> String:
	match value:
		APPROACH:
			return "APPROACH"
		RETREAT:
			return "RETREAT"
	return "HOLD"


func snapshot() -> Dictionary:
	# Diagnostics only (a new dictionary per call; never per physics step).
	return {"intent": intent, "band_state": band_state, "preferred_min": preferred_min,
		"preferred_max": preferred_max, "hysteresis": hysteresis, "closing": closing,
		"cornered_left": cornered_left, "updates": updates, "transitions": transitions,
		"band_transitions": band_transitions, "cornered_episodes": cornered_episodes, "resets": resets}
