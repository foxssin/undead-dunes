class_name ObeliskZoneField
extends RefCounted

# ---------------------------------------------------------------------------
# ObeliskZoneField: the ONE run-owned pursuit context of the Timed Survival
# Cursed Obelisk circle. Created by TimedEventController.setup() (Timed
# Survival only; Endless never creates one) and handed to every enemy by the
# SpawnDirector before it enters the tree (Enemy.bind_pursuit_field), exactly
# like the run's terrain-steering budget. No node, timer, Area3D or signal.
#
# RULE (approved scope: the existing circle only)
#   While the circle is ACTIVE (see LIFETIME) and the player stands inside it,
#   an enemy OUTSIDE the circle pursues at SLOW_FACTOR (0.7) of its ordinary
#   chase speed; an enemy inside keeps its normal pursuit. When the player
#   leaves, nobody is slowed. "Inside" is HORIZONTAL (x/z) distance to the
#   circle centre <= radius, boundary included (contains_flat): the same test
#   the obelisk hold uses, so the charge, the ring and the slow always agree.
#
# LIFETIME (set_active is called ONLY from TimedEventController._sync_zone,
# i.e. from the same decision that shows the purple marker)
#   active    obelisk phase ACTIVE, a placed centre, no guardian cohort yet and
#             the controller not closed  == the marker is visible
#   inactive  before placement (WARNING), the moment the 12 s hold completes
#             (the circle closes and the guardians are summoned), DONE/MISSED,
#             the finale closing the circle, victory/result (_shutdown),
#             controller teardown (dispose)
# is_active() additionally requires RunFlow.is_playing() at the moment of the
# query, so SECURED, RESULT, AREA_TRAVEL and every paused choice grant
# nothing, whatever happened in between. Nothing is cached per enemy: every
# query re-reads the CURRENT player and enemy positions, so a resumed frame
# never uses a stale "inside" answer and nothing outlives the run.
#
# COST: pursuit_factor_at() is two squared horizontal distances; it never
# walks the enemy list. Enemies only ask it on their ordinary chase branches.
# ---------------------------------------------------------------------------

# The approved pursuit factor for enemies outside the circle.
const SLOW_FACTOR := 0.7

var radius: float = 4.5
var center := Vector3.ZERO

var _active := false
var _disposed := false
var _flow: RunFlow
var _player: Node3D

# Diagnostics (validation and the debug inspector; never read by gameplay).
var activations: int = 0
var deactivations: int = 0


func _init(flow: RunFlow = null, player: Node3D = null, zone_radius: float = 4.5) -> void:
	_flow = flow
	_player = player
	set_radius(zone_radius)


func set_radius(value: float) -> void:
	# The authoritative radius comes from the sanitized TimedEventSchedule.
	radius = maxf(0.0, value) if is_finite(value) else 0.0


func set_active(active: bool, at: Vector3 = Vector3.ZERO) -> void:
	# Called by the owning controller only (see LIFETIME).
	if _disposed:
		return
	if active:
		center = at
	if active == _active:
		return
	_active = active
	if active:
		activations += 1
	else:
		deactivations += 1


func dispose() -> void:
	# Controller teardown: the field never grants anything again and drops its
	# references (enemies that still hold it simply get factor 1.0).
	if _active:
		deactivations += 1
	_active = false
	_disposed = true
	_flow = null
	_player = null


func is_disposed() -> bool:
	return _disposed


func is_active() -> bool:
	# The circle is shown AND the run is in a PLAYING frame right now.
	return _active and not _disposed and _flow != null and _flow.is_playing() and is_instance_valid(_player)


func contains(point: Vector3) -> bool:
	return contains_flat(point, center, radius)


func player_inside() -> bool:
	# Read from the player's CURRENT position (never cached).
	return is_active() and contains(_player.global_position)


func pursuit_factor_at(enemy_position: Vector3) -> float:
	# The multiplier of an ordinary chase velocity for an enemy standing at
	# enemy_position (see RULE). Always exactly 1.0 or SLOW_FACTOR.
	if not is_active():
		return 1.0
	if not contains_flat(_player.global_position, center, radius):
		return 1.0
	if contains_flat(enemy_position, center, radius):
		return 1.0
	return SLOW_FACTOR


static func contains_flat(point: Vector3, circle_center: Vector3, circle_radius: float) -> bool:
	# Horizontal (x/z) distance <= radius, boundary included, squared (no sqrt).
	var dx := point.x - circle_center.x
	var dz := point.z - circle_center.z
	return dx * dx + dz * dz <= circle_radius * circle_radius


func snapshot() -> Dictionary:
	return {"active": _active, "effective": is_active(), "radius": radius, "center": center,
		"player_inside": player_inside(), "activations": activations, "deactivations": deactivations,
		"disposed": _disposed}
