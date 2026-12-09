extends RefCounted

# ---------------------------------------------------------------------------
# UltimatePixelFixture: the shared, documented STAGING of the Paket F suites
# (tests/regression/ultimate_pixel.gd, tests/visual/ultimate_pixel_visual.gd,
# tests/audio/ultimate_pixel_audio.gd). Tests only, never referenced by
# production code. Autoloads are passed in as nodes (looked up dynamically
# from /root by the suite), so this script compiles without any autoload.
#
#   arena     the REAL scenes/run/arena.tscn (Desert Dunes Endless) with ONE
#             Ultimate legally equipped: the lease profile receives the real
#             unlock evidence (a boss victory for the first option, the
#             level-5 mastery XP for the second), RunSession carries the
#             request and the Arena's own resolve_ultimate gate freezes it.
#             Never two Ultimates at once.
#   quiet     spawning off, the player immune (unless a test clears it), the
#             transient actors of the fresh arena removed, seeds fixed.
#   charge    filled through the UltimateCharge model (the 90 s accrual is
#             covered by ultimates_gameplay / ultimates_models); the activation
#             itself is the REAL "ultimate" input action read by the Player.
#   enemies   spawned through the arena's SpawnDirector, standing still.
#   aim       the pad aim source with a pinned stick direction (the Player's
#             own aim code reads it).
#   scenery   the home tile (|x|, |z| < 18 m around the origin) has no cactus;
#             clear_bearing() / world_clear() pick a line WITHOUT a world
#             collider for long-range proofs (independent rays; the gameplay
#             code is never told the result).
# Nothing here sets effect state, deals damage or builds a hand-made scene.
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const Mastery := preload("res://scripts/ultimates/mastery_rules.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const SEEDS: Array[String] = ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]
const SHOT_HEIGHT := 0.9


static func character_index(ultimate_id: StringName) -> int:
	match Catalog.character_of(ultimate_id):
		&"gunslinger":
			return 0
		&"desert_reaper":
			return 1
	return 2


static func unlock(progress: Node, ultimate_id: StringName) -> void:
	# The REAL rule data on the (leased) profile.
	if ultimate_id == &"":
		return
	var profile: ProfileData = progress.call("get_profile")
	var character_id := Catalog.character_of(ultimate_id)
	if Catalog.unlock_rule(ultimate_id) == Catalog.UNLOCK_BOSS:
		profile.add_to_set(&"boss_victory_characters", character_id)
	else:
		profile.add_counter(Mastery.counter_key(character_id), Mastery.threshold(Catalog.SECOND_UNLOCK_LEVEL))


static func build_arena(tree: SceneTree, progress: Node, session: Node, ultimate_id: StringName, seed_value: int,
		character: int = -1) -> Node:
	# A fresh arena with `ultimate_id` equipped (or NONE); see the header.
	tree.paused = false
	for action: StringName in [&"shoot", &"dash", &"ultimate", &"move_left", &"move_right", &"move_forward", &"move_back"]:
		Input.action_release(action)
	progress.call("end_debug_lease")
	progress.call("begin_debug_lease")
	unlock(progress, ultimate_id)
	var index := character if character >= 0 else character_index(ultimate_id)
	session.set("selected_character", index)
	session.set("selected_mode", 0)
	session.set("selected_map_id", &"desert_dunes")
	session.call("set_ultimate", index, ultimate_id)
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in SEEDS:
		arena.set(property, seed_value)
	tree.change_scene_to_node(arena)
	for frame in range(6):
		await tree.process_frame
	(arena.get("director") as Node).set("spawning_enabled", false)
	(arena.get("run_state") as RefCounted).set("immunity_remaining", 1.0e6)
	(arena.get("combat") as Node).call("clear_transient_actors", null)
	for step in range(2):
		await tree.physics_frame
	return arena


static func spawn(arena: Node, path: String, offset: Vector3, health: float = 300.0, xp: int = 0, elite: bool = false) -> Node3D:
	var hero: Node3D = arena.get("player")
	var enemy := (arena.get("director") as Node).call("spawn_definition", load(path), {"health_multiplier": health,
		"xp_reward": xp, "elite": elite}, hero.global_position + offset) as Node3D
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


static func pin_aim(input: Node, arena: Node, direction: Vector3) -> void:
	input.call("_on_pad_activity", 4)
	(arena.get("player") as Node3D).set("stick_aim_direction", direction.normalized())


static func unpin_aim(input: Node) -> void:
	input.call("_on_keyboard_mouse_activity")


static func controller_of(arena: Node) -> Node:
	return arena.get("ultimates") as Node


static func effect_of(arena: Node) -> RefCounted:
	return controller_of(arena).get("effect") as RefCounted


static func fx_of(arena: Node) -> Node:
	return controller_of(arena).get("pixel_fx") as Node


static func context_of(arena: Node) -> RefCounted:
	return controller_of(arena).get("context") as RefCounted


static func fill_charge(arena: Node) -> void:
	(controller_of(arena).get("charge") as RefCounted).call("add_active_time", Catalog.CHARGE_SECONDS)


static func press_ultimate(tree: SceneTree) -> void:
	# The REAL action: pressed right after a physics_frame signal, i.e. inside
	# a physics step before the Player's _physics_process reads it.
	await tree.physics_frame
	Input.action_press(&"ultimate")
	await tree.physics_frame
	Input.action_release(&"ultimate")
	await tree.physics_frame
	await tree.physics_frame


static func activate(tree: SceneTree, arena: Node) -> bool:
	var controller := controller_of(arena)
	fill_charge(arena)
	var before := int(controller.get("activations"))
	await press_ultimate(tree)
	return int(controller.get("activations")) == before + 1


static func fire(arena: Node, direction: Vector3) -> void:
	# One REAL trigger / swing of the Player's own attack code.
	var hero: Node = arena.get("player")
	hero.set("shot_cooldown", 0.0)
	hero.call("_perform_attack", direction)


static func health_lost(enemy: Node) -> float:
	return float(enemy.get("max_health")) - float(enemy.get("health"))


static func add_wall(arena: Node, center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "UltimatePixelTestWall"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	arena.add_child(body)
	body.global_position = center
	return body


static func muzzle(arena: Node) -> Vector3:
	return (arena.get("player") as Node3D).global_position + Vector3.UP * SHOT_HEIGHT


static func world_clear(arena: Node, from: Vector3, to: Vector3, corridor: float = 0.0) -> bool:
	# true when no WORLD collider lies on the segment (and, with a corridor, on
	# the two parallel segments `corridor` metres to either side).
	var space := (arena.get("player") as Node3D).get_world_3d().direct_space_state
	var span := to - from
	span.y = 0.0
	if span.length() < 0.001:
		return true
	var side := span.normalized().cross(Vector3.UP)
	for shift: float in ([0.0] if corridor <= 0.0 else [0.0, corridor, -corridor]):
		var query := PhysicsRayQueryParameters3D.create(from + side * shift, to + side * shift, 1)
		if not space.intersect_ray(query).is_empty():
			return false
	return true


static func clear_bearing(arena: Node, forward_metres: float, corridor: float, side_offset: float = 0.0,
		side_metres: float = 0.0) -> Dictionary:
	# STAGING for long-range proofs: the first of 16 aim bearings whose forward
	# corridor (and, when asked, a sideways corridor from the point side_offset
	# metres ahead) contains no world collider. {} when none is clear.
	var origin := muzzle(arena)
	for index in range(16):
		var aim := Vector3.RIGHT.rotated(Vector3.UP, TAU * float(index) / 16.0)
		if not world_clear(arena, origin, origin + aim * forward_metres, corridor):
			continue
		if side_metres <= 0.0:
			return {"aim": aim, "side": Vector3.ZERO}
		var side := aim.cross(Vector3.UP).normalized()
		var point := origin + aim * side_offset
		for sign_value: float in [1.0, -1.0]:
			if world_clear(arena, point, point + side * sign_value * side_metres, corridor):
				return {"aim": aim, "side": side * sign_value}
	return {}


static func cluster_crowd(impact_x: float) -> Array[Vector3]:
	# STAGING (G revision 1 Crossfire): 15 offsets ON the catalog's impact
	# cluster lines for an aim along +X whose real impact is (impact_x, 0):
	# five on the 0-degree line behind the aimed body, three on each 30-degree
	# line, two on each 60-degree line. All lie between the shotgun's 0 and
	# +-12.5 degree pellet rays (the 0-degree pellet stops on the aimed body),
	# >= 1 m apart, within 6 m of the impact. Distances to the impact:
	# 2.0, 2.19 x2, 2.9, 3.04 x2, 3.13 x2, 3.8, 4.04 x2, 4.7 | 5.03 x2, 5.6.
	var result: Array[Vector3] = []
	for s: float in [2.0, 2.9, 3.8, 4.7, 5.6]:
		result.append(Vector3(impact_x + s, 0.0, 0.0))
	for sign_value: float in [1.0, -1.0]:
		for s: float in [3.0, 4.0, 5.0]:
			result.append(Vector3(impact_x + 0.25 + 0.866 * s, 0.0, sign_value * (0.433 - 0.5 * s)))
		for s: float in [2.0, 3.0]:
			result.append(Vector3(impact_x + 0.779 + 0.5 * s, 0.0, sign_value * (0.45 - 0.866 * s)))
	return result


static func file_stamps(paths: Array) -> Dictionary:
	var result := {}
	for path: String in paths:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result
