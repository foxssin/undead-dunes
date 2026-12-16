extends Resource

# ---------------------------------------------------------------------------
# NecropolisHordePlan: the editor-tunable rules of the Necropolis Endless
# procession horde (docs/ARCHITECTURE.md "Procession horde"). Referenced by
# MapDefinition.horde_plan; only data/maps/necropolis.tres sets one, so the
# Desert Dunes and the Sunken Cistern never compose a horde controller, and
# the Arena composes it in Endless only (never in a Timed mode).
# Preloaded by path (never a global class), like NecromancerPlan.
#
# WHEN (timing: an EncounterTimingPolicy, run on the Arena's active clock)
#   ODDS from 600 s, one roll per 30 eligible seconds, 10 % rising by 5
#   points per miss up to 40 %. Blocked time (boss windows, priority windows,
#   the boss look-ahead and relief below) never counts towards a roll.
#   cooldown_seconds         after a horde that brought Walkers (>= 120)
#   cancel_cooldown_seconds  after a warning that was interrupted before any
#                            Walker arrived
#   boss_lookahead_seconds   no new horde when a boss event may begin sooner
#   boss_relief_seconds      no new horde this long after a boss window ends
# SIZE AND CAPACITY (never evicting anything)
#   max_walkers / min_walkers  the wave is min(max, free capacity, safe
#                              points); below min it is deferred
#   muster_seconds  at most this long ordinary arrivals are held so attrition
#                   frees capacity before the warning (late runs fill the cap)
#   retry_seconds / max_attempts  deferral cadence; after max_attempts the
#                   accepted chance is declined and the next roll waits one
#                   full roll interval
# PRESSURE (bounded: muster + warning + rush_hold <= about 12 s)
#   warning_seconds   the directional warning before the arrival
#   rush_hold_seconds ordinary arrivals, Necromancers and Demi-mutated Reapers
#                     stay paused this long after the warning
#   spawns_per_frame  arrivals per frame (the wave spans several frames)
# FORMATION (one broad semicircle on ONE side: above or below the player)
#   inner_radius, rows, row_gap, spacing, arc_degrees, wall_margin,
#   obstacle_margin, spawn_clearance (re-checked at every arrival),
#   escape_depth (open floor the player keeps on the opposite side)
# PRESENTATION
#   standard (the authored procession banner scene), standard_distance /
#   standard_spread (kept in the camera view on the arrival side),
#   warning_sound (a GameAudio id)
#
# sanitized() returns a finite, bounded COPY; the shared resource is never
# written.
# ---------------------------------------------------------------------------

@export var walker: EnemyDefinition
@export var timing: EncounterTimingPolicy

@export_group("Cooldowns")
@export_range(120.0, 3600.0) var cooldown_seconds: float = 120.0
@export_range(0.0, 600.0) var cancel_cooldown_seconds: float = 30.0
@export_range(0.0, 120.0) var boss_lookahead_seconds: float = 20.0
@export_range(0.0, 120.0) var boss_relief_seconds: float = 20.0

@export_group("Size")
@export_range(1, 100) var max_walkers: int = 100
@export_range(1, 100) var min_walkers: int = 30
@export_range(0.0, 8.0) var muster_seconds: float = 5.0
@export_range(0.5, 60.0) var retry_seconds: float = 8.0
@export_range(1, 10) var max_attempts: int = 3

@export_group("Pressure")
@export_range(1.0, 6.0) var warning_seconds: float = 3.0
@export_range(0.5, 6.0) var rush_hold_seconds: float = 4.0
@export_range(1, 40) var spawns_per_frame: int = 12

@export_group("Formation")
@export_range(10.0, 40.0) var inner_radius: float = 18.0
@export_range(1, 8) var rows: int = 6
@export_range(1.0, 5.0) var row_gap: float = 2.0
@export_range(1.0, 4.0) var spacing: float = 1.7
@export_range(60.0, 180.0) var arc_degrees: float = 150.0
@export_range(0.5, 4.0) var wall_margin: float = 1.5
@export_range(0.0, 4.0) var obstacle_margin: float = 1.2
@export_range(4.0, 20.0) var spawn_clearance: float = 9.0
@export_range(4.0, 30.0) var escape_depth: float = 10.0

@export_group("Presentation")
@export var standard: PackedScene
@export_range(3.0, 10.0) var standard_distance: float = 6.5
@export_range(1.0, 8.0) var standard_spread: float = 4.5
@export var warning_sound: StringName = &"procession_bell"


func is_usable() -> bool:
	# An ordinary (never boss) Walker and an ODDS timing are required.
	return walker != null and not walker.is_boss_definition() and timing != null \
		and timing.kind == EncounterTimingPolicy.Kind.ODDS


func sanitized() -> Resource:
	var copy: Resource = duplicate()
	copy.set(&"timing", timing.sanitized() if timing != null else null)
	copy.set(&"cooldown_seconds", _finite(cooldown_seconds, 120.0, 120.0, 3600.0))
	copy.set(&"cancel_cooldown_seconds", _finite(cancel_cooldown_seconds, 30.0, 0.0, 600.0))
	copy.set(&"boss_lookahead_seconds", _finite(boss_lookahead_seconds, 20.0, 0.0, 120.0))
	copy.set(&"boss_relief_seconds", _finite(boss_relief_seconds, 20.0, 0.0, 120.0))
	var most := clampi(max_walkers, 1, 100)
	copy.set(&"max_walkers", most)
	copy.set(&"min_walkers", clampi(min_walkers, 1, most))
	copy.set(&"muster_seconds", _finite(muster_seconds, 5.0, 0.0, 8.0))
	copy.set(&"retry_seconds", _finite(retry_seconds, 8.0, 0.5, 60.0))
	copy.set(&"max_attempts", clampi(max_attempts, 1, 10))
	copy.set(&"warning_seconds", _finite(warning_seconds, 3.0, 1.0, 6.0))
	copy.set(&"rush_hold_seconds", _finite(rush_hold_seconds, 4.0, 0.5, 6.0))
	copy.set(&"spawns_per_frame", clampi(spawns_per_frame, 1, 40))
	copy.set(&"inner_radius", _finite(inner_radius, 18.0, 10.0, 40.0))
	copy.set(&"rows", clampi(rows, 1, 8))
	copy.set(&"row_gap", _finite(row_gap, 2.0, 1.0, 5.0))
	copy.set(&"spacing", _finite(spacing, 1.7, 1.0, 4.0))
	copy.set(&"arc_degrees", _finite(arc_degrees, 150.0, 60.0, 180.0))
	copy.set(&"wall_margin", _finite(wall_margin, 1.5, 0.5, 4.0))
	copy.set(&"obstacle_margin", _finite(obstacle_margin, 1.2, 0.0, 4.0))
	copy.set(&"spawn_clearance", _finite(spawn_clearance, 9.0, 4.0, 20.0))
	copy.set(&"escape_depth", _finite(escape_depth, 10.0, 4.0, 30.0))
	copy.set(&"standard_distance", _finite(standard_distance, 6.5, 3.0, 10.0))
	copy.set(&"standard_spread", _finite(standard_spread, 4.5, 1.0, 8.0))
	return copy


func pressure_bound() -> float:
	# The longest stretch ordinary arrivals, Necromancers and Reapers stay
	# paused for one horde (muster + warning + rush hold).
	return muster_seconds + warning_seconds + rush_hold_seconds


static func _finite(value: float, fallback: float, low: float, high: float) -> float:
	return clampf(value if is_finite(value) else fallback, low, high)
