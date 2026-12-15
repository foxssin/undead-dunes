extends RefCounted

# ---------------------------------------------------------------------------
# EffectQueries: the bounded physics questions of the Character Skill
# Expansion effects (Powder Mark explosions, Shrapnel shards, Blood Path).
#
# WHY
# Secondary effects must find enemies WITHOUT walking the whole enemy list
# per effect and frame. The physics server's broadphase is the existing
# spatial index of the run, so every lookup here is ONE shape query against
# the enemy hit layer (BodyContacts.ENEMY_HIT = 4, the layer bullet rays
# already use) with an explicit max_results bound, plus at most one world ray
# (layer 1) per ACCEPTED candidate so nothing is ever hit through a wall.
# Query parameter objects and shapes are allocated once per instance and
# reused; nothing here keeps a node reference between calls.
#
# OWNERSHIP
# One instance per effect owner (CombatController creates them). Pure helper:
# no timers, no state besides the reused query objects and counters.
#
# AREA TARGET SELECTION (combat lifecycle primitive; area_targets + within_flat_reach)
# The shared primitive of a round ground effect that hurts ENEMIES. Target
# selection only: it returns the accepted enemies and deals no damage, plays
# nothing and draws nothing (the caller owns damage, kind and presentation).
#   candidates  ONE upright cylinder query (bottom AREA_QUERY_DROP below the
#               centre, AREA_QUERY_HEIGHT tall, the effect radius) on the enemy
#               hit layer, bounded by the caller's max_candidates; a body seen
#               through several colliders/shapes counts ONCE (_collect dedupe)
#   exclude     the effect's own source (its instance id; 0 = none)
#   usable      alive, damageable now, take_attributed_hit, and on the same
#               level: |enemy.y - centre.y| <= max_vertical_gap
#   radius      planar distance <= radius + the target's body radius
#               (get_body_radius(), DEFAULT_BODY_RADIUS without it), inclusive
#   sight       ONE world ray per remaining candidate from AREA_SIGHT_HEIGHT
#               above the centre to the same height on the target: scenery
#               (layer 1) blocks, other enemies never do
# Users: PowderMarks explosions (the only enemy-damaging area effect routed
# through it). within_flat_reach is the shared inclusive planar circle test;
# the circular InfectiousPuddle contact test (a PLAYER contact rule with its
# own warning / duration semantics, never an enemy explosion) delegates its
# distance check to it. Other shapes (Ultimate forms, HazardShape sectors /
# lanes / arcs, Dragon Breath spreads, Bleeding Edge recipient choice) keep
# their own geometry on purpose.
# ---------------------------------------------------------------------------

const BODY := preload("res://scripts/physics/body_contacts.gd")

const AREA_QUERY_DROP := 0.5
const AREA_QUERY_HEIGHT := 3.0
const AREA_SIGHT_HEIGHT := 0.9
const DEFAULT_BODY_RADIUS := 0.4

# Diagnostics (load fixture): native queries issued by this helper.
var shape_queries: int = 0
var ray_queries: int = 0
# AREA TARGET SELECTION diagnostics (tests; gameplay never reads them).
var area_queries: int = 0
var area_candidates: int = 0
var area_accepted: int = 0
var area_rejected_unusable: int = 0
var area_rejected_range: int = 0
var area_rejected_sight: int = 0
# The last shape query: its raw result count (before de-duplication; equal to
# max_results when the query was FULL) and the RIDs of the returned bodies,
# aligned with the returned array (Warden Blades candidate paging).
var last_raw_results: int = 0
var last_rids: Array[RID] = []

var _shape_params := PhysicsShapeQueryParameters3D.new()
var _excluding := false
var _ray_params := PhysicsRayQueryParameters3D.new()
var _cylinder := CylinderShape3D.new()
var _box := BoxShape3D.new()
var _capsule := CapsuleShape3D.new()


func _init() -> void:
	_shape_params.collide_with_areas = false
	_shape_params.collide_with_bodies = true
	_shape_params.collision_mask = BODY.ENEMY_HIT
	_ray_params.collide_with_areas = false
	_ray_params.collide_with_bodies = true
	_ray_params.collision_mask = BODY.WORLD


func enemies_in_cylinder(space: PhysicsDirectSpaceState3D, center: Vector3, radius: float, height: float,
		max_results: int, exclude: Array[RID] = []) -> Array[Node3D]:
	# Enemy bodies overlapping an upright cylinder whose BOTTOM is `center`.
	# `exclude`: bodies this ONE query skips (bounded by the caller).
	_cylinder.radius = maxf(radius, 0.05)
	_cylinder.height = maxf(height, 0.1)
	_shape_params.shape = _cylinder
	_shape_params.transform = Transform3D(Basis.IDENTITY, center + Vector3.UP * (_cylinder.height * 0.5))
	return _collect(space, max_results, exclude)


func enemies_in_box(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3, half_width: float, height: float,
		max_results: int) -> Array[Node3D]:
	# Enemy bodies overlapping a horizontal box from `from` to `to` (floor
	# level), half_width to each side; used for a whole Blood Path trail.
	var flat := Vector3(to.x - from.x, 0.0, to.z - from.z)
	var length := flat.length()
	var forward := flat / length if length > 0.0001 else Vector3.FORWARD
	_box.size = Vector3(maxf(half_width, 0.05) * 2.0, maxf(height, 0.1), maxf(length, 0.01) + maxf(half_width, 0.05) * 2.0)
	_shape_params.shape = _box
	var basis := Basis.looking_at(forward, Vector3.UP)
	var middle := (from + to) * 0.5
	middle.y = minf(from.y, to.y) + _box.size.y * 0.5
	_shape_params.transform = Transform3D(basis, middle)
	return _collect(space, max_results)


func enemies_along(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3, radius: float, height_center: float,
		max_results: int, exclude: Array[RID] = []) -> Array[Node3D]:
	# Enemy bodies overlapping a horizontal capsule swept from `from` to `to`
	# (the player's ACTUAL movement of one physics step, or a charge-tracking
	# charging enemy's: scripts/combat/charge_impacts.gd) at height_center
	# above the floor point. `exclude` (optional, charge-impact paging): bodies this
	# ONE query skips; the default empty list keeps every other caller exact.
	var flat := Vector3(to.x - from.x, 0.0, to.z - from.z)
	var length := flat.length()
	var forward := flat / length if length > 0.0001 else Vector3.FORWARD
	_capsule.radius = maxf(radius, 0.05)
	_capsule.height = length + _capsule.radius * 2.0
	_shape_params.shape = _capsule
	# CapsuleShape3D is vertical (local Y); lay it along the movement.
	var basis := Basis.looking_at(forward, Vector3.UP) * Basis(Vector3.RIGHT, PI * 0.5)
	var middle := (from + to) * 0.5 + Vector3.UP * height_center
	_shape_params.transform = Transform3D(basis, middle)
	return _collect(space, max_results, exclude)


func _collect(space: PhysicsDirectSpaceState3D, max_results: int, exclude: Array[RID] = []) -> Array[Node3D]:
	var result: Array[Node3D] = []
	last_raw_results = 0
	last_rids.clear()
	if space == null or max_results <= 0:
		return result
	# The parameter object is reused: an exclusion never leaks into a later
	# query that did not ask for one.
	if _excluding or not exclude.is_empty():
		_shape_params.exclude = exclude
		_excluding = not exclude.is_empty()
	shape_queries += 1
	var seen := {}
	var hits := space.intersect_shape(_shape_params, max_results)
	last_raw_results = hits.size()
	for hit: Dictionary in hits:
		var enemy := hit.get("collider") as Node3D
		if enemy == null or seen.has(enemy.get_instance_id()):
			continue
		seen[enemy.get_instance_id()] = true
		result.append(enemy)
		var rid: RID = hit.get("rid", RID())
		last_rids.append(rid)
	return result


func line_clear(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> bool:
	# true when no WORLD collider (wall, cactus, rock) lies between the two
	# points: secondary damage never reaches through scenery.
	if space == null:
		return false
	ray_queries += 1
	_ray_params.from = from
	_ray_params.to = to
	_ray_params.hit_from_inside = false
	return space.intersect_ray(_ray_params).is_empty()


func world_hit(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Variant:
	# The first WORLD collider point between the two points (a Vector3), or
	# null when the line is clear (Ultimate beams and the Gravity Core stop
	# at walls instead of passing through scenery).
	if space == null:
		return null
	ray_queries += 1
	_ray_params.from = from
	_ray_params.to = to
	_ray_params.hit_from_inside = false
	var hit := space.intersect_ray(_ray_params)
	if hit.is_empty():
		return null
	return hit.get("position", to)


func ground_below(space: PhysicsDirectSpaceState3D, point: Vector3, expected_floor: float, tolerance: float) -> Variant:
	# The walkable floor point under `point` (a Vector3), or null. The hit
	# must face upwards and lie within `tolerance` of the attack's own floor
	# height, so a shard never lands on top of scenery or on another level.
	if space == null:
		return null
	ray_queries += 1
	_ray_params.from = Vector3(point.x, maxf(point.y, expected_floor + 0.5) + 0.05, point.z)
	_ray_params.to = Vector3(point.x, expected_floor - tolerance - 0.5, point.z)
	_ray_params.hit_from_inside = false
	var hit := space.intersect_ray(_ray_params)
	if hit.is_empty():
		return null
	var normal: Vector3 = hit.get("normal", Vector3.ZERO)
	var floor_point: Vector3 = hit.get("position", Vector3.ZERO)
	if normal.y < 0.7 or absf(floor_point.y - expected_floor) > tolerance:
		return null
	return floor_point


func area_targets(space: PhysicsDirectSpaceState3D, center: Vector3, radius: float, max_candidates: int,
		max_vertical_gap: float, exclude_id: int = 0) -> Array[Node3D]:
	# See AREA TARGET SELECTION. Accepted targets in query order; no damage.
	var result: Array[Node3D] = []
	if space == null or max_candidates <= 0:
		return result
	area_queries += 1
	var eye := center + Vector3.UP * AREA_SIGHT_HEIGHT
	var candidates := enemies_in_cylinder(space, center + Vector3.DOWN * AREA_QUERY_DROP, radius, AREA_QUERY_HEIGHT,
		max_candidates)
	for enemy in candidates:
		area_candidates += 1
		if exclude_id != 0 and enemy.get_instance_id() == exclude_id:
			continue
		if not usable_target(enemy, center.y, max_vertical_gap):
			area_rejected_unusable += 1
			continue
		if not within_flat_reach(center, enemy.global_position, radius + body_radius_of(enemy)):
			area_rejected_range += 1
			continue
		if not line_clear(space, eye, enemy.global_position + Vector3.UP * AREA_SIGHT_HEIGHT):
			area_rejected_sight += 1
			continue
		result.append(enemy)
	area_accepted += result.size()
	return result


static func within_flat_reach(center: Vector3, point: Vector3, reach: float) -> bool:
	# Inclusive planar circle test (X/Z only; height is the caller's rule).
	var offset := Vector2(point.x - center.x, point.z - center.z)
	return offset.length_squared() <= reach * reach


static func body_radius_of(enemy: Node3D) -> float:
	if enemy != null and enemy.has_method("get_body_radius"):
		return float(enemy.call("get_body_radius"))
	return DEFAULT_BODY_RADIUS


static func usable_target(enemy: Node3D, floor_y: float, max_gap: float) -> bool:
	# A living, currently damageable enemy on (roughly) the same level.
	if enemy == null or not is_instance_valid(enemy) or not enemy.is_inside_tree():
		return false
	if not ("is_dead" in enemy) or bool(enemy.get("is_dead")):
		return false
	if not enemy.has_method("can_take_damage") or not bool(enemy.call("can_take_damage")):
		return false
	if not enemy.has_method("take_attributed_hit"):
		return false
	return absf(enemy.global_position.y - floor_y) <= max_gap


static func flat_distance_to_segment(point: Vector3, a: Vector3, b: Vector3) -> float:
	var p := Vector2(point.x, point.z)
	var start := Vector2(a.x, a.z)
	var end := Vector2(b.x, b.z)
	var span := end - start
	var length_squared := span.length_squared()
	if length_squared < 0.000001:
		return p.distance_to(start)
	var t := clampf((p - start).dot(span) / length_squared, 0.0, 1.0)
	return p.distance_to(start + span * t)


static func closest_on_segment(point: Vector3, a: Vector3, b: Vector3) -> Vector3:
	var span := b - a
	span.y = 0.0
	var length_squared := span.length_squared()
	if length_squared < 0.000001:
		return a
	var offset := point - a
	offset.y = 0.0
	var t := clampf(offset.dot(span) / length_squared, 0.0, 1.0)
	return a.lerp(b, t)
