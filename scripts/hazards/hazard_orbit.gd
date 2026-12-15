extends RefCounted

# ---------------------------------------------------------------------------
# HazardOrbit: the FROZEN orbit of ONE escalated Dune Abomination slam's six
# OUTER lava columns (escalation Phase 2, docs/ARCHITECTURE.md
# "Escalated slam orbit"). Preloaded by path (never a global class). Pure
# value model plus a bounded registry of the columns it drives: no physics
# query, no RNG, no autoload, no timer.
#
# FROZEN AT THE SLAM'S WINDUP (never read from the boss again)
#   center     the slam's snapshotted ground centre (the planted boss). It never
#              follows the boss or the player and survives the boss being freed.
#   radius     the existing pulse ring radius (5.5 m).
#   direction  +1 or -1: the sense of rotation. +1 INCREASES the column's
#              bearing atan2(z - cz, x - cx) (the same bearing the boss uses to
#              place the ring), -1 decreases it. The boss alternates it per
#              admitted orbit slam from its own counter (no RNG draw).
#   rate       radians per ACTIVE second (30 deg/s shipped).
#   active     the columns' ACTIVE seconds (1.5 s shipped): total sweep =
#              rate x active (45 deg).
#   serial     the owner's hazard_attack_serial (enemy-interaction ledger identity; the
#              shared 100 HP-per-target ledger is the enemy-interaction DISCRETE boss
#              ledger "b:<owner>:<serial>", untouched here).
#
# MOTION IS A PURE FUNCTION OF EACH COLUMN'S OWN ACTIVE CLOCK
#   angle(elapsed) = start + direction x rate x clamp(elapsed, 0, active).
#   WARNING: elapsed 0 (no motion). ACTIVE: the column's own phase clock (a
#   long frame never overshoots the end). FADING: frozen at the final angle
#   (no new dangerous path). Evicted while ACTIVE: frozen where it stood.
#   Pause advances nothing (the HazardField only advances while PLAYING).
#
# SWEPT ARC CONTACT (no tunnelling, any physics rate)
#   A column's hurt area during one physics step is the disc of its radius
#   swept along the arc it travelled since the last physics consumption
#   (HazardField.end_orbit_step at the end of every PLAYING physics step):
#   arc_distance(point, ...) <= reach. It covers every position the column
#   really occupied, never a position it never reached and never the static
#   old footprint.
#
# REGISTRY (bounded: `expected` columns, weak references)
#   register(column) is called by the HazardField when it creates a column.
#   unresolved(): a registered column still LIVE (WARNING / ACTIVE, not
#   evicted, not freed), or a requested column that is still MISSING (fewer
#   columns registered than requested minus retired; their deferred creation
#   may still be pending this frame). The boss stays planted while it is
#   true, bounded by its own hard hold limit.
#
# MISSING-REQUEST RETIREMENT
#   A request the HazardField refused (full 16-entry queue, closed field,
#   duplicate) or invalidated (clear / close / eviction of its batch) never
#   creates a column, so without retirement unresolved() would stay true
#   FOREVER and the boss could never attack again. retire_missing() is
#   called by the owner ONLY at its existing bounded hold expiry (long after
#   the one deferred end-of-frame flush that could still have created the
#   column). It retires exactly the still-missing requests:
#     - `requested` is NEVER lowered (the requests really happened);
#       retired_missing / retirements are honest diagnostic counters;
#     - registered columns are never touched: a LIVE one keeps unresolved()
#       true until it ends on its own clock (no new attack overlaps it);
#     - nothing is queued, delayed or re-requested: a retired request is not
#       damage that may happen later;
#     - idempotent: a second call retires nothing; a (theoretical) late
#       registration is still tracked as a real column and never makes the
#       missing count negative.
# ---------------------------------------------------------------------------

const HARD_MAX_RATE_DEGREES := 60.0
const HARD_MIN_ACTIVE := 0.2
const HARD_MAX_ACTIVE := 2.0
const HARD_MAX_COLUMNS := 8
const EPSILON := 0.000001

var center := Vector3.ZERO
var radius: float = 5.5
var direction: float = 1.0
var rate: float = 0.0
var active_seconds: float = 0.5
var expected: int = 0
var serial: int = 0
var source_id: int = 0
var requested: int = 0
var _columns: Array[WeakRef] = []
# Diagnostics.
var registrations_refused: int = 0
# MISSING-REQUEST RETIREMENT diagnostics: requests retired as never created,
# and the number of retire_missing() calls that retired at least one.
var retired_missing: int = 0
var retirements: int = 0


static func make(center_value: Vector3, radius_value: float, direction_sign: float, rate_degrees: float,
		active_value: float, expected_columns: int, attack_serial: int, owner_id: int) -> RefCounted:
	# A sanitized, frozen orbit; null for unusable input (the caller then keeps
	# the ordinary static ring).
	if not center_value.is_finite() or not is_finite(radius_value) or radius_value <= 0.0:
		return null
	if not is_finite(rate_degrees) or rate_degrees <= 0.0 or not is_finite(active_value):
		return null
	var orbit: RefCounted = (load("res://scripts/hazards/hazard_orbit.gd") as GDScript).new()
	orbit.set(&"center", Vector3(center_value.x, center_value.y, center_value.z))
	orbit.set(&"radius", radius_value)
	orbit.set(&"direction", 1.0 if direction_sign >= 0.0 else -1.0)
	orbit.set(&"rate", deg_to_rad(clampf(rate_degrees, 0.0, HARD_MAX_RATE_DEGREES)))
	orbit.set(&"active_seconds", clampf(active_value, HARD_MIN_ACTIVE, HARD_MAX_ACTIVE))
	orbit.set(&"expected", clampi(expected_columns, 0, HARD_MAX_COLUMNS))
	orbit.set(&"serial", attack_serial)
	orbit.set(&"source_id", owner_id)
	return orbit


func total_sweep() -> float:
	# Radians one column travels over its whole ACTIVE phase.
	return rate * active_seconds


func angle_at(start_angle: float, active_elapsed: float) -> float:
	# See MOTION. Never beyond the total sweep, never before the start.
	var elapsed := clampf(active_elapsed, 0.0, active_seconds) if is_finite(active_elapsed) else 0.0
	return start_angle + direction * rate * elapsed


func point_at(angle: float, height: float) -> Vector3:
	return Vector3(center.x + cos(angle) * radius, height, center.z + sin(angle) * radius)


func bearing_of(point: Vector3) -> float:
	# The column bearing (atan2(z - cz, x - cx)) of a world point.
	return atan2(point.z - center.z, point.x - center.x)


func note_requested() -> void:
	# The boss requested one more column of this orbit (bounded).
	requested = mini(requested + 1, HARD_MAX_COLUMNS)


func register(column: Node3D) -> bool:
	if column == null or _columns.size() >= HARD_MAX_COLUMNS:
		registrations_refused += 1
		return false
	_columns.append(weakref(column))
	return true


func registered_count() -> int:
	return _columns.size()


func live_columns() -> Array[Node3D]:
	# Registered columns that may still warn or hurt (WARNING / ACTIVE).
	var result: Array[Node3D] = []
	for ref in _columns:
		var column := ref.get_ref() as Node3D
		if column == null or not is_instance_valid(column) or column.is_queued_for_deletion() \
				or not column.is_inside_tree():
			continue
		if bool(column.get(&"evicted")) or not bool(column.call(&"is_live")):
			continue
		result.append(column)
	return result


func missing_count() -> int:
	# Requested columns neither registered nor retired (never negative).
	return maxi(0, requested - retired_missing - _columns.size())


func retire_missing() -> int:
	# See MISSING-REQUEST RETIREMENT. Returns how many requests were retired
	# by THIS call (0 when nothing is missing).
	var missing := missing_count()
	if missing > 0:
		retired_missing += missing
		retirements += 1
	return missing


func unresolved() -> bool:
	# See REGISTRY.
	if missing_count() > 0:
		return true
	return not live_columns().is_empty()


static func arc_distance(point: Vector3, arc_center: Vector3, arc_radius: float, from_angle: float,
		to_angle: float) -> float:
	# Flat distance from `point` to the circular arc of `arc_radius` around
	# `arc_center` between the two bearings (either order; |span| <= TAU).
	var offset := Vector2(point.x - arc_center.x, point.z - arc_center.z)
	var r := offset.length()
	var low := minf(from_angle, to_angle)
	var span := minf(absf(to_angle - from_angle), TAU)
	if r <= EPSILON:
		return arc_radius
	var relative := fposmod(atan2(offset.y, offset.x) - low, TAU)
	if relative <= span + EPSILON:
		return absf(r - arc_radius)
	var a := Vector2(cos(from_angle), sin(from_angle)) * arc_radius
	var b := Vector2(cos(to_angle), sin(to_angle)) * arc_radius
	return minf(offset.distance_to(a), offset.distance_to(b))


static func arc_closest(point: Vector3, arc_center: Vector3, arc_radius: float, from_angle: float,
		to_angle: float) -> Vector3:
	# The arc point closest to `point` (flat; y = arc_center.y).
	var offset := Vector2(point.x - arc_center.x, point.z - arc_center.z)
	var low := minf(from_angle, to_angle)
	var span := minf(absf(to_angle - from_angle), TAU)
	var angle := from_angle
	if offset.length() > EPSILON:
		var bearing := atan2(offset.y, offset.x)
		var relative := fposmod(bearing - low, TAU)
		if relative <= span + EPSILON:
			angle = low + relative
		else:
			var a := Vector2(cos(from_angle), sin(from_angle)) * arc_radius
			var b := Vector2(cos(to_angle), sin(to_angle)) * arc_radius
			angle = from_angle if offset.distance_to(a) <= offset.distance_to(b) else to_angle
	return Vector3(arc_center.x + cos(angle) * arc_radius, arc_center.y, arc_center.z + sin(angle) * arc_radius)


func snapshot() -> Dictionary:
	return {"center": center, "radius": radius, "direction": direction, "rate_degrees": rad_to_deg(rate),
		"active_seconds": active_seconds, "total_degrees": rad_to_deg(total_sweep()), "expected": expected,
		"requested": requested, "registered": _columns.size(), "live": live_columns().size(), "serial": serial,
		"source_id": source_id, "missing": missing_count(), "retired_missing": retired_missing,
		"retirements": retirements}
