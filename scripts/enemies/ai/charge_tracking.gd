extends RefCounted

# ---------------------------------------------------------------------------
# ChargeTracking: the LIMITED EARLY HEADING CORRECTION of ONE committed
# charge or lunge (Step 10 "Charge tracking", docs/ARCHITECTURE.md). Pure
# model: no node, no tree, no autoload, no world query, no RNG; preloaded by
# path. One instance per attacker (Jackal, Dune Abomination / Thirsting Saint
# charge, Scarab bite lunge), reused for every attack of that attacker.
#
# WHAT IT DECIDES
# Only the flat HEADING of the attack while the attack really MOVES. It never
# moves a body, never judges a hit and never reads the player itself: the
# owner hands in the nominal distance of THIS step and the flat direction it
# would like to face (towards the player's current position).
#
# PROFILE (explicit opt-in, sanitized, FROZEN per attack)
#   make_profile(enabled, window_fraction, turn_rate_degrees,
#   max_turn_degrees) builds an immutable Profile value. It is DISABLED unless
#   `enabled` is the bool true AND every number is finite and positive. A
#   disabled profile never turns (no global homing: every shipped data
#   resource defaults to disabled; only the four approved attacks opt in).
#   Bounds: fraction 0..1, rate <= HARD_MAX_TURN_RATE_DEGREES, total <=
#   HARD_MAX_TOTAL_TURN_DEGREES.
#   begin() copies the profile's numbers into this tracker together with the
#   attack's own path length and speed. Nothing read later (data edits, a
#   resource swap, the actor's copy) changes a running attack.
#
# WINDOW (nominal path progress, truthful partial steps)
#   The correction window is the first window_fraction of the attack's
#   NOMINAL path (window_length metres). advance(step_distance, desired) covers
#   [travelled, travelled + step]; only the OVERLAP of that span with
#   [0, window_length] may turn, and only by turn_rate x (overlap / speed)
#   radians. A step crossing the boundary turns for its inside share only
#   (no delta overshoot past the boundary; a long 30 Hz step gets no more
#   than the same time at 120 Hz). Nominal progress is used on purpose: it
#   is the attack's own clock (speed x active time), so a body slowed or
#   stopped by a wall can not stretch the window. After the window the
#   heading is LOCKED for the rest of the attack.
#
# CUMULATIVE BUDGET
#   Every applied turn adds its ABSOLUTE value to `cumulative` (a left turn
#   followed by a right turn spends both). A step never turns beyond
#   max_total - cumulative. Numerically zero corrections (|want| <=
#   DEADBAND_RADIANS) are not applied and spend nothing, so a target that
#   stays exactly on the aim keeps the heading bit-identical.
#
# LIFECYCLE
#   begin(attack_id, ...) starts a NEW attack (fresh progress and budget).
#   end() closes it: advance() then changes nothing. A closed tracker keeps
#   its last values for diagnostics; only the next begin() resets them.
# ---------------------------------------------------------------------------

const HARD_MAX_TURN_RATE_DEGREES := 360.0
const HARD_MAX_TOTAL_TURN_DEGREES := 90.0
# Corrections at or below this angle are numerical noise (see CUMULATIVE BUDGET).
const DEADBAND_RADIANS := 0.0001
const EPSILON := 0.000001
# Group joined by every live tracked attacker while its attack runs; the
# CombatController cancels them on travel / close (see the owners).
const CHARGER_GROUP := &"tracked_charge_attackers"


# An immutable, sanitized tracking profile (see PROFILE).
class Profile extends RefCounted:
	var enabled := false
	var window_fraction: float = 0.0
	var turn_rate: float = 0.0
	var max_total: float = 0.0

	func describe() -> Dictionary:
		return {"enabled": enabled, "window_fraction": window_fraction,
			"turn_rate_degrees": rad_to_deg(turn_rate), "max_turn_degrees": rad_to_deg(max_total)}


# Frozen at begin() (see PROFILE).
var enabled := false
var window_fraction: float = 0.0
var turn_rate: float = 0.0
var max_total: float = 0.0
var path_length: float = 0.0
var speed: float = 0.0
var window_length: float = 0.0
# The running attack.
var active := false
var attack_id: int = 0
var heading := Vector3.FORWARD
var initial_heading := Vector3.FORWARD
var travelled: float = 0.0
var cumulative: float = 0.0
var signed_total: float = 0.0
var locked := true
# Diagnostics (tests, inspector; gameplay never reads them).
var attacks: int = 0
var steps: int = 0
var window_steps: int = 0
var boundary_steps: int = 0
var turns_applied: int = 0
var rate_limited_steps: int = 0
var budget_limited_steps: int = 0
var ignored_after_end: int = 0


static func make_profile(enabled_value: Variant, fraction: float, rate_degrees: float,
		total_degrees: float) -> Profile:
	# See PROFILE. Only a genuine bool true with finite positive numbers opts in.
	var profile := Profile.new()
	if not (enabled_value is bool) or not bool(enabled_value):
		return profile
	if not is_finite(fraction) or not is_finite(rate_degrees) or not is_finite(total_degrees):
		return profile
	var safe_fraction := clampf(fraction, 0.0, 1.0)
	var safe_rate := clampf(rate_degrees, 0.0, HARD_MAX_TURN_RATE_DEGREES)
	var safe_total := clampf(total_degrees, 0.0, HARD_MAX_TOTAL_TURN_DEGREES)
	if safe_fraction <= 0.0 or safe_rate <= 0.0 or safe_total <= 0.0:
		return profile
	profile.enabled = true
	profile.window_fraction = safe_fraction
	profile.turn_rate = deg_to_rad(safe_rate)
	profile.max_total = deg_to_rad(safe_total)
	return profile


static func max_possible_turn(profile: Profile, length: float, move_speed: float) -> float:
	# The largest total correction (radians) one attack of this profile can
	# ever make over `length` metres at `move_speed` (the warning fan's half
	# angle before the attack moves): min(total budget, rate x window time).
	if profile == null or not profile.enabled or not is_finite(length) or not is_finite(move_speed):
		return 0.0
	if length <= 0.0 or move_speed <= 0.0:
		return 0.0
	var window_time := profile.window_fraction * length / move_speed
	return minf(profile.max_total, profile.turn_rate * window_time)


static func flat_unit(direction: Vector3, fallback: Vector3) -> Vector3:
	var flat := Vector3(direction.x, 0.0, direction.z)
	if not flat.is_finite() or flat.length_squared() <= EPSILON:
		var safe := Vector3(fallback.x, 0.0, fallback.z)
		return safe.normalized() if safe.is_finite() and safe.length_squared() > EPSILON else Vector3.FORWARD
	return flat.normalized()


static func signed_turn(from: Vector3, to: Vector3) -> float:
	# Signed flat angle (radians, around +Y) that rotates `from` onto `to`;
	# 0 for degenerate input. Matches Vector3.rotated(Vector3.UP, angle).
	var a := Vector3(from.x, 0.0, from.z)
	var b := Vector3(to.x, 0.0, to.z)
	if not a.is_finite() or not b.is_finite() or a.length_squared() <= EPSILON or b.length_squared() <= EPSILON:
		return 0.0
	var cross_y := a.z * b.x - a.x * b.z
	return atan2(cross_y, a.dot(b))


static func window_overlap(from: float, to: float, window_end: float) -> float:
	# Length of [from, to] inside [0, window_end] (0 for an empty or invalid span).
	if not is_finite(from) or not is_finite(to) or not is_finite(window_end) or to <= from:
		return 0.0
	return maxf(0.0, minf(to, window_end) - maxf(from, 0.0))


func begin(attack: int, start_heading: Vector3, length: float, move_speed: float, profile: Profile) -> void:
	# A NEW attack (see LIFECYCLE): the profile and the path are frozen here.
	active = true
	attack_id = attack
	attacks += 1
	heading = flat_unit(start_heading, Vector3.FORWARD)
	initial_heading = heading
	path_length = maxf(length, 0.0) if is_finite(length) else 0.0
	speed = maxf(move_speed, 0.0) if is_finite(move_speed) else 0.0
	var usable := profile != null and profile.enabled and path_length > 0.0 and speed > 0.0
	enabled = usable
	window_fraction = profile.window_fraction if usable else 0.0
	turn_rate = profile.turn_rate if usable else 0.0
	max_total = profile.max_total if usable else 0.0
	window_length = window_fraction * path_length
	travelled = 0.0
	cumulative = 0.0
	signed_total = 0.0
	locked = not usable


func advance(step_distance: float, desired: Vector3) -> float:
	# One step of the running attack (see WINDOW). Returns the signed turn
	# (radians) applied to `heading` before this step's movement; the owner
	# then moves the whole step along the (possibly new) heading.
	if not active:
		ignored_after_end += 1
		return 0.0
	steps += 1
	var span := clampf(step_distance, 0.0, maxf(path_length - travelled, 0.0)) if is_finite(step_distance) else 0.0
	var from := travelled
	var to := from + span
	var applied := 0.0
	if enabled and not locked and speed > 0.0:
		var overlap := window_overlap(from, to, window_length)
		if overlap > 0.0:
			window_steps += 1
			if to > window_length:
				boundary_steps += 1
			var rate_budget := turn_rate * overlap / speed
			var total_left := maxf(0.0, max_total - cumulative)
			var budget := minf(rate_budget, total_left)
			var want := signed_turn(heading, desired)
			if absf(want) > DEADBAND_RADIANS and budget > 0.0:
				applied = clampf(want, -budget, budget)
				if absf(want) > budget:
					if total_left < rate_budget:
						budget_limited_steps += 1
					else:
						rate_limited_steps += 1
				heading = flat_unit(heading.rotated(Vector3.UP, applied), heading)
				cumulative += absf(applied)
				signed_total += applied
				turns_applied += 1
	travelled = to
	if travelled >= window_length - EPSILON:
		locked = true
	return applied


func end() -> void:
	# The attack is over (finished, staggered, cancelled, dead). Idempotent.
	active = false
	locked = true


func correction_permitted() -> bool:
	# True while this attack may still turn at all (window open, budget left).
	return active and enabled and not locked and max_total - cumulative > DEADBAND_RADIANS


func remaining_turn_possible() -> float:
	# The largest further correction (radians) the running attack can still
	# make: min(budget left, rate x the window time still ahead). The warning
	# fan's half angle while correction is permitted.
	if not correction_permitted() or speed <= 0.0:
		return 0.0
	var window_left := maxf(0.0, window_length - travelled)
	return minf(maxf(0.0, max_total - cumulative), turn_rate * window_left / speed)


func remaining_path() -> float:
	return maxf(0.0, path_length - travelled)


func snapshot() -> Dictionary:
	# Diagnostics only (a new dictionary per call; never per physics step).
	return {"active": active, "attack_id": attack_id, "enabled": enabled, "locked": locked,
		"window_fraction": window_fraction, "turn_rate_degrees": rad_to_deg(turn_rate),
		"max_turn_degrees": rad_to_deg(max_total), "path_length": path_length, "speed": speed,
		"window_length": window_length, "travelled": travelled, "cumulative_degrees": rad_to_deg(cumulative),
		"signed_degrees": rad_to_deg(signed_total), "heading": heading, "initial_heading": initial_heading,
		"attacks": attacks, "steps": steps, "window_steps": window_steps, "boundary_steps": boundary_steps,
		"turns_applied": turns_applied, "rate_limited_steps": rate_limited_steps,
		"budget_limited_steps": budget_limited_steps, "ignored_after_end": ignored_after_end}
