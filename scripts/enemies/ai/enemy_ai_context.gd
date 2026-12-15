extends RefCounted

# ---------------------------------------------------------------------------
# EnemyAIContext: what ONE actor currently knows about its target and its
# own attack conditions (docs/ARCHITECTURE.md "Enemy AI core"). Pure model: no
# node reference, no SceneTree, no autoload; preloaded by path. One instance
# per actor, created with the actor and never shared (not a global
# blackboard, not a dictionary).
#
# DATA OWNERSHIP
# The OWNER writes every fact from real, current engine facts in its own
# physics step (observe_target, advance_active, note_line, set_service);
# this object never reads the world itself. Observations are VALUES: the
# target is an instance id plus a flat offset, never a node, so a freed
# player can never leave a dangling reference here.
#
# FACTS
#   target           id, flat offset / distance, last valid "away" direction
#                    (used when the distance is ~0), a target CHANGE flag
#                    (another id, a first sighting, or the target jumping more
#                    than TARGET_JUMP metres in one step: travel, teleport)
#   active time      active_age (time alive in ACTIVE play) and visible_time
#                    (CONTINUOUS on-screen time, 0 when off screen); advanced
#                    ONCE per ACTIVE step by advance_active(), so pause, modals,
#                    travel and a closed run freeze them (no catch-up)
#   line memory      the actor's own attack reports its EXISTING line-of-sight
#                    result (note_line); a blocked line is remembered for
#                    LINE_BLOCKED_MEMORY seconds of active time. No ray is
#                    cast for this memory: it recycles the attack's own
#                    bounded checks (the Bloated: at most one per retry).
#   service          the state of the run service the attack depends on
#                    (SERVICE_NONE: never bound, the legacy chase is kept;
#                    LIVE; FROZEN: bound but not PLAYING; CLOSED: secured /
#                    RESULT / teardown, never a reason to start anything).
#
# EXTENDING: another enemy adds the facts IT needs here as plain values with
# one writer method each; conditions read them through small query methods.
# ---------------------------------------------------------------------------

const SERVICE_NONE := 0
const SERVICE_LIVE := 1
const SERVICE_FROZEN := 2
const SERVICE_CLOSED := 3

# Below this flat distance (metres) the direction to the target is undefined.
const ZERO_DISTANCE := 0.05
# A target that moved farther than this in one observation is a NEW target.
const TARGET_JUMP := 3.0
# Seconds of active time a reported blocked line stays known.
const LINE_BLOCKED_MEMORY := 1.5

var instance_seed: int = 0
var target_id: int = 0
var has_target := false
var to_target := Vector3.ZERO
var target_distance: float = INF
var target_position := Vector3.ZERO
var away_hint := Vector3.ZERO
var target_changed := false
var active_age: float = 0.0
var visible_time: float = 0.0
var on_screen := false
var service_state: int = SERVICE_NONE
var line_blocked_left: float = 0.0
# Diagnostics (tests, inspector; gameplay never reads them).
var target_changes: int = 0
var line_reports_clear: int = 0
var line_reports_blocked: int = 0


func _init(seed_value: int = 0) -> void:
	instance_seed = seed_value


func observe_target(id: int, own_position: Vector3, current_target_position: Vector3) -> bool:
	# The owner's current target (id 0 = none) at its REAL current position.
	# Returns true when this is a target change (see FACTS).
	target_changed = false
	var offset := Vector3(current_target_position.x - own_position.x, 0.0, current_target_position.z - own_position.z)
	if id == 0 or not offset.is_finite() or not current_target_position.is_finite():
		if has_target:
			target_changed = true
			target_changes += 1
		clear_target()
		return target_changed
	var jumped := has_target and Vector2(current_target_position.x - target_position.x,
		current_target_position.z - target_position.z).length() > TARGET_JUMP
	if not has_target or id != target_id or jumped:
		target_changed = true
		target_changes += 1
		# A new target invalidates what the old one taught us.
		line_blocked_left = 0.0
	has_target = true
	target_id = id
	target_position = current_target_position
	to_target = offset
	target_distance = offset.length()
	if target_distance > ZERO_DISTANCE:
		away_hint = -offset / target_distance
	return target_changed


func clear_target() -> void:
	has_target = false
	target_id = 0
	to_target = Vector3.ZERO
	target_distance = INF
	line_blocked_left = 0.0


func away_direction() -> Vector3:
	# Flat unit direction AWAY from the target. At ~zero distance: the last
	# valid away direction, else a deterministic per-instance direction (no
	# RNG stream is consumed).
	if has_target and target_distance > ZERO_DISTANCE:
		return -to_target / target_distance
	if away_hint != Vector3.ZERO:
		return away_hint
	var angle := TAU * float(posmod(instance_seed, 360)) / 360.0
	return Vector3(cos(angle), 0.0, sin(angle))


func toward_direction() -> Vector3:
	# Flat unit direction TO the target (ZERO when undefined).
	if has_target and target_distance > ZERO_DISTANCE:
		return to_target / target_distance
	return Vector3.ZERO


func advance_active(delta: float, on_screen_now: bool) -> void:
	# ONE active step (see FACTS, active time).
	if not is_finite(delta) or delta <= 0.0:
		return
	active_age += delta
	on_screen = on_screen_now
	visible_time = visible_time + delta if on_screen_now else 0.0
	line_blocked_left = maxf(0.0, line_blocked_left - delta)


func note_line(clear: bool) -> void:
	# The attack's own line-of-sight result (see FACTS, line memory).
	if clear:
		line_blocked_left = 0.0
		line_reports_clear += 1
	else:
		line_blocked_left = LINE_BLOCKED_MEMORY
		line_reports_blocked += 1


func is_line_blocked() -> bool:
	return line_blocked_left > 0.0


func set_service(state: int) -> void:
	service_state = clampi(state, SERVICE_NONE, SERVICE_CLOSED)


func is_service_live() -> bool:
	return service_state == SERVICE_LIVE


func snapshot() -> Dictionary:
	# Diagnostics only (a new dictionary per call; never per physics step).
	return {"has_target": has_target, "target_id": target_id, "distance": target_distance,
		"target_changes": target_changes, "active_age": active_age, "visible_time": visible_time,
		"on_screen": on_screen, "service": service_state, "line_blocked_left": line_blocked_left,
		"line_reports_clear": line_reports_clear, "line_reports_blocked": line_reports_blocked}
