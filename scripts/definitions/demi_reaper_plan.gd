extends Resource

# ---------------------------------------------------------------------------
# DemiReaperPlan: the editor-tunable arrival rules of a world's Demi-mutated
# Reaper (docs/ARCHITECTURE.md "Demi-mutated Reaper"). Referenced by
# MapDefinition.demi_reaper_plan; only data/maps/necropolis.tres sets one, so
# the Desert Dunes and the Sunken Cistern never compose a DemiReaperController.
# Preloaded by path (never a global class), like NecromancerPlan.
#
# ARRIVALS (real active seconds, the same in Endless and both Timed modes;
# the director's 2x Timed pacing clock is deliberately not used)
#   first_arrival_seconds     no Reaper before this run time
#   arrival_interval_seconds  gap after a successful arrival
#   arrival_retry_seconds     gap after a refused one (no room, no point)
#   max_alive                 living Reapers at once
# ROOM
#   wall_margin               metres a lunge always stops short of the room
#                             bounds (AreaBounds), on top of its body radius
#
# The lunge itself (telegraph, distance, speed, recovery, damage) is the
# Reaper's ChargeAttack in data/enemies/demi_reaper.tres.
# sanitized() returns a finite, bounded COPY; the shared resource is never
# written.
# ---------------------------------------------------------------------------

@export var reaper: EnemyDefinition

@export_group("Arrivals")
@export_range(0.0, 3600.0) var first_arrival_seconds: float = 180.0
@export_range(1.0, 600.0) var arrival_interval_seconds: float = 15.0
@export_range(0.1, 30.0) var arrival_retry_seconds: float = 1.0
@export_range(0, 8) var max_alive: int = 3

@export_group("Room")
@export_range(0.0, 3.0) var wall_margin: float = 0.4


func is_usable() -> bool:
	# A Reaper is needed and it must be a regular enemy (never a boss).
	return reaper != null and not reaper.is_boss_definition()


func sanitized() -> Resource:
	var copy: Resource = duplicate()
	copy.set(&"first_arrival_seconds", _finite(first_arrival_seconds, 180.0, 0.0, 3600.0))
	copy.set(&"arrival_interval_seconds", _finite(arrival_interval_seconds, 15.0, 1.0, 600.0))
	copy.set(&"arrival_retry_seconds", _finite(arrival_retry_seconds, 1.0, 0.1, 30.0))
	copy.set(&"max_alive", clampi(max_alive, 0, 8))
	copy.set(&"wall_margin", _finite(wall_margin, 0.4, 0.0, 3.0))
	return copy


static func _finite(value: float, fallback: float, low: float, high: float) -> float:
	return clampf(value if is_finite(value) else fallback, low, high)
