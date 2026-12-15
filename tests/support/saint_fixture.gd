extends RefCounted

# ---------------------------------------------------------------------------
# SaintFixture: the shared, documented STAGING of the Saint pixel suites
# (tests/regression/saint_pixel.gd, tests/audio/saint_pixel_audio.gd; the
# visual suite drives the same entries through its audited step clock).
# Tests only, never referenced by production code.
#   summon  the accepted debug entries on an arena built with
#           debug_fixture = true: &"insight" 3, then &"saint_summon" (the real
#           Mirrored Oasis offer + Summon claim); the real BossDirector warns
#           and spawns; real physics ticks walk the Saint out of EMERGE.
#   force   &"saint_attack" prefers one pattern at the NEXT LEGAL attack
#           (debug_next_pattern); the player stands where that pattern's range
#           fits, the screen gate is forced on, the cooldown zeroed and the
#           on-screen clock aligned to its threshold. Every other gate is real.
# ---------------------------------------------------------------------------

const S_EMERGE := 0
const S_APPROACH := 1
const S_WINDUP := 2
const POOL_ID := &"saint_pool"


static func summon(tree: SceneTree, arena: Node) -> Node3D:
	var hooks: RefCounted = arena.get("debug_hooks")
	if hooks == null:
		return null
	hooks.call("execute", &"insight", 3)
	var answer: String = hooks.call("execute", &"saint_summon")
	for index in range(3):
		await tree.process_frame
	var bosses: Node3D = arena.get("bosses")
	if not bool(bosses.call("is_optional_event_active")):
		print("info: summon refused: ", answer)
		return null
	bosses.call("advance", 5.0, float(arena.get("elapsed_time")))
	for index in range(2):
		await tree.process_frame
	var saint := bosses.call("get_boss") as Node3D
	if saint == null:
		return null
	saint.set("screen_check_override", 1)
	await wait_state(tree, saint, S_APPROACH, 300)
	return saint


static func wait_state(tree: SceneTree, boss: Node3D, wanted: int, max_ticks: int) -> bool:
	for index in range(max_ticks):
		if not is_instance_valid(boss):
			return false
		if int(boss.get("state")) == wanted:
			return true
		await tree.physics_frame
	return is_instance_valid(boss) and int(boss.get("state")) == wanted


static func wait_tell(tree: SceneTree, boss: Node3D, wanted: int, max_ticks: int) -> bool:
	for index in range(max_ticks):
		if not is_instance_valid(boss) or int(boss.get("state")) != S_WINDUP:
			return false
		if int(boss.get("tell")) == wanted:
			return true
		await tree.physics_frame
	return is_instance_valid(boss) and int(boss.get("tell")) == wanted


static func place_player(arena: Node, boss: Node3D, distance: float, bearing_degrees: float) -> void:
	var hero: Node3D = arena.get("player")
	var angle := deg_to_rad(bearing_degrees)
	hero.global_position = Vector3(boss.global_position.x, hero.global_position.y, boss.global_position.z) \
		+ Vector3(cos(angle), 0.0, sin(angle)) * distance


static func prepare(arena: Node, boss: Node3D, pattern_id: StringName, distance: float, bearing_degrees: float) -> void:
	# The staging of one decision (see the header); the boss still decides.
	place_player(arena, boss, distance, bearing_degrees)
	var hooks: RefCounted = arena.get("debug_hooks")
	hooks.call("execute", &"saint_attack", pattern_id)
	boss.set("screen_check_override", 1)
	boss.set("cooldown_remaining", 0.0)
	boss.set("visible_time", (boss.get("boss") as BossDefinition).min_visible_seconds)


static func force(tree: SceneTree, arena: Node, boss: Node3D, pattern_id: StringName, distance: float,
		bearing_degrees: float) -> bool:
	await wait_state(tree, boss, S_APPROACH, 400)
	prepare(arena, boss, pattern_id, distance, bearing_degrees)
	if not await wait_state(tree, boss, S_WINDUP, 240):
		return false
	var pattern := boss.get("active_pattern") as BossAttackPattern
	return pattern != null and pattern.id == pattern_id


static func clear_bearing(arena: Node, boss: Node3D, candidates: Array[float]) -> Array:
	# Composition only: the first candidate bearing (boss -> player) whose real
	# lunge corridor (body radius, the pattern's charge distance) is free of
	# static bodies on the boss's own collision mask. [bearing, corridor_clear].
	var distance := 11.0
	for pattern: BossAttackPattern in (boss.get("boss") as BossDefinition).patterns:
		if int(pattern.kind) == BossAttackPattern.Kind.CHARGE:
			distance = pattern.charge_distance
	var enemy_definition: EnemyDefinition = boss.get("definition")
	var radius := enemy_definition.radius if enemy_definition != null else 0.9
	var body := boss as CollisionObject3D
	var hero: Node3D = arena.get("player")
	if body == null or candidates.is_empty():
		return [candidates[0] if not candidates.is_empty() else 0.0, false]
	var excluded: Array[RID] = [body.get_rid()]
	if hero is CollisionObject3D:
		excluded.append((hero as CollisionObject3D).get_rid())
	var space := boss.get_world_3d().direct_space_state
	var sphere := SphereShape3D.new()
	sphere.radius = radius
	for bearing: float in candidates:
		var direction := Vector3(cos(deg_to_rad(bearing)), 0.0, sin(deg_to_rad(bearing)))
		var query := PhysicsShapeQueryParameters3D.new()
		query.shape = sphere
		query.transform = Transform3D(Basis.IDENTITY, boss.global_position + Vector3.UP * (radius + 0.1))
		query.motion = direction * (distance + radius)
		query.collision_mask = body.collision_mask
		query.exclude = excluded
		var motion: PackedFloat32Array = space.cast_motion(query) if space != null else PackedFloat32Array()
		if motion.size() == 2 and motion[0] >= 1.0:
			return [bearing, true]
	return [candidates[0], false]


static func pools_of(arena: Node) -> Array[Node3D]:
	var result: Array[Node3D] = []
	var field: Node3D = arena.get("hazards")
	for hazard: Node in field.get_children():
		if not hazard.is_queued_for_deletion() and (hazard.get("definition") as HazardDefinition).id == POOL_ID:
			result.append(hazard as Node3D)
	return result
