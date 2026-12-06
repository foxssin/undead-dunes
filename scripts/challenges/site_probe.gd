class_name SiteProbe
extends RefCounted

# ---------------------------------------------------------------------------
# SiteProbe: the bounded world queries of an authored encounter's placements
# (the Abandoned Caravan's wreck, defend circle, trail waypoints and
# telegraphed spawn points). It follows the SAME policy as the reward chests'
# safe placement (RewardChestController._grounded):
#   floor_at    one ray on world layer 1; a hit with an upward normal within
#               MAX_FLOOR_STEP of the expected height is floor (a cactus top,
#               a wall ledge or the wreck's roof is not)
#   area_clear  one cylinder query on world layer 1 that starts CLEAR_BOTTOM
#               above the floor, so the floor itself never counts while every
#               cactus, wall and the wreck's obstacle box does
#   path_clear  one sphere cast (cast_motion) along a flat segment: a body of
#               that radius walks it without touching scenery
# Every call is one native query and is counted in `queries`; callers bound
# how many they make per frame. Without a physics space (an unbound probe)
# every query answers "clear" and floor_at returns the point unchanged, like
# the chest placement without a world.
# ---------------------------------------------------------------------------

const WORLD_MASK := 1
const RAY_UP := 2.5
const RAY_DOWN := 2.5
const MAX_FLOOR_STEP := 0.6
const CLEAR_BOTTOM := 0.3
const CLEAR_HEIGHT := 1.4

var space: PhysicsDirectSpaceState3D
var queries: int = 0

var _ray := PhysicsRayQueryParameters3D.new()
var _area := PhysicsShapeQueryParameters3D.new()
var _motion := PhysicsShapeQueryParameters3D.new()
var _cylinder := CylinderShape3D.new()
var _sphere := SphereShape3D.new()


func _init() -> void:
	_ray.collision_mask = WORLD_MASK
	_area.collision_mask = WORLD_MASK
	_area.shape = _cylinder
	_motion.collision_mask = WORLD_MASK
	_motion.shape = _sphere


func bind(node: Node3D) -> void:
	# The world of `node` (call once per frame before querying).
	space = null
	if node != null and node.is_inside_tree() and node.get_world_3d() != null:
		space = node.get_world_3d().direct_space_state


func floor_at(point: Vector3) -> Variant:
	# The floor point under `point`, or null (no floor / not walkable floor).
	if not point.is_finite():
		return null
	if space == null:
		return point
	queries += 1
	_ray.from = point + Vector3(0.0, RAY_UP, 0.0)
	_ray.to = point - Vector3(0.0, RAY_DOWN, 0.0)
	var hit := space.intersect_ray(_ray)
	if hit.is_empty():
		return null
	var normal: Vector3 = hit.get("normal", Vector3.ZERO)
	var ground: Vector3 = hit.get("position", point)
	if normal.y < 0.7 or absf(ground.y - point.y) > MAX_FLOOR_STEP:
		return null
	return ground


func area_clear(ground: Vector3, radius: float) -> bool:
	# No world obstacle inside a cylinder of `radius` standing on `ground`.
	if not ground.is_finite() or not is_finite(radius) or radius <= 0.0:
		return false
	if space == null:
		return true
	queries += 1
	_cylinder.radius = radius
	_cylinder.height = CLEAR_HEIGHT
	_area.transform = Transform3D(Basis.IDENTITY, ground + Vector3(0.0, CLEAR_BOTTOM + CLEAR_HEIGHT * 0.5, 0.0))
	return space.intersect_shape(_area, 1).is_empty()


func path_clear(from: Vector3, to: Vector3, radius: float) -> bool:
	# A sphere of `radius` moves from `from` to `to` (flat) without contact.
	if not from.is_finite() or not to.is_finite() or not is_finite(radius) or radius <= 0.0:
		return false
	if space == null:
		return true
	queries += 1
	_sphere.radius = radius
	_motion.transform = Transform3D(Basis.IDENTITY, from + Vector3(0.0, CLEAR_BOTTOM + radius, 0.0))
	_motion.motion = Vector3(to.x - from.x, 0.0, to.z - from.z)
	var fractions := space.cast_motion(_motion)
	return fractions.size() >= 1 and fractions[0] >= 0.999
