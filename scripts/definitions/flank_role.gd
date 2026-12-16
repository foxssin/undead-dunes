extends Resource

# ---------------------------------------------------------------------------
# FlankRole: the tuning of the CISTERN SCARAB FLANKER role (charge tracking,
# docs/ARCHITECTURE.md "Charge tracking"). A data module referenced by
# EnemyDefinition.flank_role (shipped ONLY in data/enemies/scarab.tres) and
# read ONLY by scripts/enemies/scarab_enemy.gd when the Cistern trial binds the
# role through its explicit spawn context (CisternChallenge -> the
# SpawnDirector "setup" hook -> ScarabEnemy.configure_cistern_role). A bare /
# surface / debug / fixture Scarab never binds it and keeps the exact 6.5 m/s
# weave chase. Preloaded by path (never a global class). Read-only; the role
# works on sanitized() copies.
#
# ACCEPTED DESIGN (user approved; the numbers below the speed are
# routine engineering starting values)
#   approach_speed            7.2 m/s effective authored approach speed (bare
#                             Scarabs: 6.5). Run / field slows still multiply it
#                             (Enemy.pursuit_factor). The bite lunge is NOT
#                             scaled (MeleeAttack keeps 0.7 m / 0.16 s).
#                             HARD_MAX_SPEED (7.2) is also the Scarab's own
#                             pursuit cap (ScarabEnemy._max_pursuit_speed).
#   burst_*                   FLANK BURSTS (user approved): while the route
#                             really flanks (LATERAL / REAR_POINT, no direct
#                             fallback, not committed) a role Scarab sprints
#                             x burst_multiplier (1.15) for burst_seconds
#                             (0.32 active s), then recovers for at least
#                             burst_recovery_seconds (2.2 active s, never
#                             below 2.1) before the next one. The first burst
#                             is staggered per actor from its registration
#                             serial (deterministic, no RNG). Slows multiply
#                             the burst too; a bite (windup, lunge, recovery),
#                             the rear close and the direct fallback cut it
#                             at once and are never boosted.
#   heading_*                 the SHARED run-owned player MOVEMENT heading
#                             (FlankHeading): smoothed over ~0.25 active
#                             seconds; below min_heading_speed the last
#                             heading is retained for heading_retain_seconds,
#                             then blends to the look direction.
#   lateral_* / rear_*        flank on a STABLE side towards a point
#                             rear_distance behind the player; the waypoint
#                             stays at >= lateral_radius (outside bite range)
#                             until the body is behind-side; inside the rear
#                             sector (+-rear_sector_degrees around the rear)
#                             it closes DIRECTLY into bite range (never parks).
#   side_hold_seconds         a chosen side is kept at least this many ACTIVE
#                             seconds (both for the coordinated choice below
#                             and for the heading-turn re-decision).
#   occupancy_* / imbalance_threshold / side_reevaluate_seconds
#                             SIDE COORDINATION (user-authorized
#                             extension, FlankHeading "SIDE COORDINATION"):
#                             a live role-bound Scarab within
#                             occupancy_radius (8 m) of the player and at
#                             least occupancy_min_bearing_degrees (45) off the
#                             movement heading is an ACTUAL side / rear
#                             occupant of the side it stands on; every other
#                             registered Scarab is an incoming RESERVATION
#                             of its chosen side. A new or front-approaching
#                             uncommitted Scarab prefers the less loaded side
#                             only when the loads differ by at least
#                             imbalance_threshold (2) bodies; below that the
#                             stable +1 / -1 alternation decides (no RNG). A
#                             front approach is re-evaluated at most every
#                             side_reevaluate_seconds (0.5 active s) and never
#                             before side_hold_seconds.
#   blocked_*                 after blocked_fallback_seconds of genuine failed
#                             intended progress the body closes DIRECTLY for
#                             fallback_hold_seconds (reachable frontline).
#   weave_strength            the existing normalized weave, kept subtle.
# ---------------------------------------------------------------------------

const HARD_MAX_SPEED := 7.2
# Bounds of the FLANK BURST data (see the header).
const MAX_BURST_MULTIPLIER := 1.2
const MAX_BURST_SECONDS := 0.5
const MIN_BURST_RECOVERY_SECONDS := 2.1

@export var approach_speed: float = 7.2
@export var heading_smoothing_seconds: float = 0.25
@export var heading_retain_seconds: float = 1.0
@export var min_heading_speed: float = 0.2
@export var rear_distance: float = 2.5
@export var rear_sector_degrees: float = 60.0
@export var lateral_bearing_degrees: float = 110.0
@export var lateral_radius: float = 2.5
@export var lateral_step_degrees: float = 60.0
@export var side_hold_seconds: float = 1.0
@export var side_flip_heading_degrees: float = 90.0
@export var blocked_fallback_seconds: float = 0.6
@export var blocked_progress_ratio: float = 0.35
@export var fallback_hold_seconds: float = 1.5
@export var weave_strength: float = 0.3
# SIDE COORDINATION starting values (see the header).
@export var occupancy_radius: float = 8.0
@export var occupancy_min_bearing_degrees: float = 45.0
@export var imbalance_threshold: int = 2
@export var side_reevaluate_seconds: float = 0.5
# FLANK BURSTS (see the header).
@export var burst_multiplier: float = 1.15
@export var burst_seconds: float = 0.32
@export var burst_recovery_seconds: float = 2.2


func sanitized() -> Resource:
	# A clamped COPY (NaN / INF safe).
	var copy: Resource = (get_script() as GDScript).new()
	copy.set(&"approach_speed", _clamp(approach_speed, 0.5, HARD_MAX_SPEED, 7.2))
	copy.set(&"heading_smoothing_seconds", _clamp(heading_smoothing_seconds, 0.05, 2.0, 0.25))
	copy.set(&"heading_retain_seconds", _clamp(heading_retain_seconds, 0.0, 5.0, 1.0))
	copy.set(&"min_heading_speed", _clamp(min_heading_speed, 0.01, 3.0, 0.2))
	copy.set(&"rear_distance", _clamp(rear_distance, 1.0, 6.0, 2.5))
	copy.set(&"rear_sector_degrees", _clamp(rear_sector_degrees, 15.0, 90.0, 60.0))
	copy.set(&"lateral_bearing_degrees", _clamp(lateral_bearing_degrees, 60.0, 150.0, 110.0))
	copy.set(&"lateral_radius", _clamp(lateral_radius, 1.5, 6.0, 2.5))
	copy.set(&"lateral_step_degrees", _clamp(lateral_step_degrees, 10.0, 120.0, 60.0))
	copy.set(&"side_hold_seconds", _clamp(side_hold_seconds, 0.25, 5.0, 1.0))
	copy.set(&"side_flip_heading_degrees", _clamp(side_flip_heading_degrees, 30.0, 180.0, 90.0))
	copy.set(&"blocked_fallback_seconds", _clamp(blocked_fallback_seconds, 0.2, 3.0, 0.6))
	copy.set(&"blocked_progress_ratio", _clamp(blocked_progress_ratio, 0.05, 0.9, 0.35))
	copy.set(&"fallback_hold_seconds", _clamp(fallback_hold_seconds, 0.3, 5.0, 1.5))
	copy.set(&"weave_strength", _clamp(weave_strength, 0.0, 1.1, 0.3))
	copy.set(&"occupancy_radius", _clamp(occupancy_radius, 2.0, 20.0, 8.0))
	copy.set(&"occupancy_min_bearing_degrees", _clamp(occupancy_min_bearing_degrees, 15.0, 90.0, 45.0))
	# An int export cannot be NaN; a threshold of 0 would make every tie an
	# "imbalance", so it is held at >= 1 body.
	copy.set(&"imbalance_threshold", clampi(imbalance_threshold, 1, 8))
	copy.set(&"side_reevaluate_seconds", _clamp(side_reevaluate_seconds, 0.25, 5.0, 0.5))
	copy.set(&"burst_multiplier", _clamp(burst_multiplier, 1.0, MAX_BURST_MULTIPLIER, 1.15))
	copy.set(&"burst_seconds", _clamp(burst_seconds, 0.05, MAX_BURST_SECONDS, 0.32))
	copy.set(&"burst_recovery_seconds", _clamp(burst_recovery_seconds, MIN_BURST_RECOVERY_SECONDS, 10.0, 2.2))
	return copy


static func _clamp(value: float, low: float, high: float, fallback: float) -> float:
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
