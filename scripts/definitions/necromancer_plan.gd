extends Resource

# ---------------------------------------------------------------------------
# NecromancerPlan: the editor-tunable rules of a world's Necromancer pressure
# (docs/ARCHITECTURE.md "Necromancer"). Referenced by MapDefinition.
# necromancer_plan; only data/maps/necropolis.tres sets one, so the Desert
# Dunes and the Sunken Cistern never compose a NecromancerController.
# Preloaded by path (never a global class), like RangeBand and SpitAttack.
#
# ARRIVALS (real active seconds, the same in Endless and both Timed modes;
# the director's 2x Timed pacing clock is deliberately not used)
#   first_arrival_seconds     no caster before this run time
#   arrival_interval_seconds  gap after a successful arrival
#   arrival_retry_seconds     gap after a refused one (no room, no point)
#   max_casters               living casters at once
# RAISING (per living caster)
#   first_raise_seconds       caster age of its first grave warning
#   raise_interval_seconds    from one warning start to the next
#   raise_retry_seconds       retry after a skipped raise (caps, capacity)
#   raise_count               graves per raise
#   warning_seconds           grave warning before the Walkers rise
#   max_children_per_caster   living raised Walkers of one caster (pending
#                             graves included)
#   max_minions_total         every living raised Walker, orphans included
# GRAVES (placement near the caster, re-checked at release)
#   grave_radius, grave_min_distance .. grave_max_distance, grave_tries,
#   grave_player_clearance, grave_body_clearance, grave_spacing,
#   grave_wall_margin, grave_obstacle_margin
# LOCOMOTION HINTS handed to every caster (NecromancerEnemy.bind_room)
#   edge_preferred_distance   metres from the nearest wall the caster drifts to
#   edge_min_distance         it never presses closer to a wall than this
#
# sanitized() returns a finite, bounded COPY; the shared resource is never
# written.
# ---------------------------------------------------------------------------

@export var caster: EnemyDefinition
@export var minion: EnemyDefinition

@export_group("Arrivals")
@export_range(0.0, 3600.0) var first_arrival_seconds: float = 90.0
@export_range(1.0, 600.0) var arrival_interval_seconds: float = 20.0
@export_range(0.1, 30.0) var arrival_retry_seconds: float = 1.0
@export_range(0, 8) var max_casters: int = 2

@export_group("Raising")
@export_range(0.0, 60.0) var first_raise_seconds: float = 5.0
@export_range(1.0, 120.0) var raise_interval_seconds: float = 12.0
@export_range(0.1, 30.0) var raise_retry_seconds: float = 2.0
@export_range(1, 4) var raise_count: int = 2
@export_range(0.25, 5.0) var warning_seconds: float = 1.5
@export_range(1, 24) var max_children_per_caster: int = 6
@export_range(1, 48) var max_minions_total: int = 12

@export_group("Graves")
@export_range(0.3, 2.0) var grave_radius: float = 0.7
@export_range(1.0, 8.0) var grave_min_distance: float = 1.8
@export_range(1.0, 10.0) var grave_max_distance: float = 3.6
@export_range(1, 32) var grave_tries: int = 12
@export_range(0.5, 10.0) var grave_player_clearance: float = 3.0
@export_range(0.2, 3.0) var grave_body_clearance: float = 1.0
@export_range(0.5, 5.0) var grave_spacing: float = 1.5
@export_range(0.5, 5.0) var grave_wall_margin: float = 1.5
@export_range(0.2, 5.0) var grave_obstacle_margin: float = 1.0

@export_group("Locomotion")
@export_range(1.0, 20.0) var edge_preferred_distance: float = 5.0
@export_range(0.5, 10.0) var edge_min_distance: float = 2.5


func is_usable() -> bool:
	# Both actors are needed; a boss can never be a caster or a minion.
	return caster != null and minion != null and not caster.is_boss_definition() and not minion.is_boss_definition()


func sanitized() -> Resource:
	var copy: Resource = duplicate()
	copy.set(&"first_arrival_seconds", _finite(first_arrival_seconds, 90.0, 0.0, 3600.0))
	copy.set(&"arrival_interval_seconds", _finite(arrival_interval_seconds, 20.0, 1.0, 600.0))
	copy.set(&"arrival_retry_seconds", _finite(arrival_retry_seconds, 1.0, 0.1, 30.0))
	copy.set(&"max_casters", clampi(max_casters, 0, 8))
	copy.set(&"first_raise_seconds", _finite(first_raise_seconds, 5.0, 0.0, 60.0))
	copy.set(&"raise_interval_seconds", _finite(raise_interval_seconds, 12.0, 1.0, 120.0))
	copy.set(&"raise_retry_seconds", _finite(raise_retry_seconds, 2.0, 0.1, 30.0))
	copy.set(&"raise_count", clampi(raise_count, 1, 4))
	copy.set(&"warning_seconds", _finite(warning_seconds, 1.5, 0.25, 5.0))
	copy.set(&"max_children_per_caster", clampi(max_children_per_caster, 1, 24))
	copy.set(&"max_minions_total", clampi(max_minions_total, 1, 48))
	copy.set(&"grave_radius", _finite(grave_radius, 0.7, 0.3, 2.0))
	var low := _finite(grave_min_distance, 1.8, 1.0, 8.0)
	copy.set(&"grave_min_distance", low)
	copy.set(&"grave_max_distance", _finite(grave_max_distance, 3.6, low, 10.0))
	copy.set(&"grave_tries", clampi(grave_tries, 1, 32))
	copy.set(&"grave_player_clearance", _finite(grave_player_clearance, 3.0, 0.5, 10.0))
	copy.set(&"grave_body_clearance", _finite(grave_body_clearance, 1.0, 0.2, 3.0))
	copy.set(&"grave_spacing", _finite(grave_spacing, 1.5, 0.5, 5.0))
	copy.set(&"grave_wall_margin", _finite(grave_wall_margin, 1.5, 0.5, 5.0))
	copy.set(&"grave_obstacle_margin", _finite(grave_obstacle_margin, 1.0, 0.2, 5.0))
	var edge_low := _finite(edge_min_distance, 2.5, 0.5, 10.0)
	copy.set(&"edge_min_distance", edge_low)
	copy.set(&"edge_preferred_distance", _finite(edge_preferred_distance, 5.0, edge_low, 20.0))
	return copy


static func _finite(value: float, fallback: float, low: float, high: float) -> float:
	return clampf(value if is_finite(value) else fallback, low, high)
