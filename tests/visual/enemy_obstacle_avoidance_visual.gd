extends SceneTree

# ---------------------------------------------------------------------------
# ENEMY OBSTACLE AVOIDANCE VISUAL: a deterministic, rendered fixture of the
# terrain steering (scripts/enemies/terrain_steering.gd).
#
#   routing   real cacti (a single one and a touching pair; the 1.26 m gap
#             between them is single-file), a finite wall and a U-shaped
#             pocket; two Walkers, two Runners and two Scarabs with fixed
#             seeds chase the standing player, all solid bodies. Every actor
#             draws its REAL travelled path (sampled positions, bounded
#             point count), so a still image shows the movement sequence.
#             Captures: before.png (start), detour.png (the first frame
#             with three actors detouring) and recovered.png (the settled
#             end, with the paths and a per-actor route line), each with a
#             counter overlay. The tree is paused while a capture is taken,
#             so no physics step goes unobserved by the route history.
#   crowd     240 Walkers/Runners (the shipped cap) against a ring of walls
#             with four gaps; RENDERED frame times over a fixed number of
#             frames (average, 95th percentile, worst) and crowd.png. These
#             numbers depend on the machine and are printed as information,
#             never asserted.
#
# ROUTE HISTORY (what the routing checks measure, per actor, every step)
# The group is judged on ROUTE COMPLETION, not on an instantaneous count of
# bodies touching the player. Enemies do not shove each other (only the
# player and weapon knockback push bodies), so six pursuers arriving from
# one side cannot all touch one player: the later ones correctly stop behind
# the earlier ones, which is the body queue the crowd rest is built for.
# Counting only current contacts therefore mixed up that correct queue with
# a terrain failure (the earlier "5 of 6 touch the player" check).
#   route done  the first time the actor is within APPROACH_RADIUS of the
#               player (3 m, Enemy.CROWD_REST_MIN_PLAYER_DISTANCE: the
#               game's own near-combat crowd boundary) AND its straight line
#               to the player is free of every scenery collider inflated by
#               its body radius: no terrain is left between them.
#   contact     within radius + player radius + 0.45 m of the player.
#   end state   CONTACT, QUEUE (route done, touching another enemy body that
#               is closer to the player), OPEN (route done, still closing
#               in), TERRAIN (scenery still between it and the player) or
#               FAR. A stopped actor that is not at the player must be a
#               QUEUE that is not pressed on scenery.
# ROUTE_BOUND_SECONDS (20 s): the slowest actor is a Walker (2 m/s). Its
# longest legitimate route here, round the far side of the cactus pair after
# yielding to a body, is about 17 m (about 8.5 s), plus a 1.2 s body yield
# and the single-file passage of the gap: about 12-14 s. 20 s is about 1.5x
# that. On top of that bound the run asserts that no detour waited out the
# 12 s DETOUR_MAX_SECONDS cap, which the deadlocked version did.
# Headless runs only the checks (routes, no crossing, bounded probes)
# without captures or rendered timings.
#
# Run with a rendering device (from the project root):
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/enemy_obstacle_avoidance_visual.gd [-- --out=<folder>]
# Prints "ENEMY OBSTACLE AVOIDANCE VISUAL captures=N checks=N failures=M".
# Takes the four persistence leases; nothing is written outside the output
# folder. Teardown follows the project's fixtures: back to the title, music
# stopped at once, a 0.3 s settle, every script-held reference dropped, quit.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const TerrainSteering := preload("res://scripts/enemies/terrain_steering.gd")
const TerrainBudget := preload("res://scripts/enemies/terrain_steering_budget.gd")
const PLAYER_SCENE := "res://scenes/player/player.tscn"
const ENEMY_SCENE := "res://scenes/enemies/enemy.tscn"
const CACTUS_SCENE := "res://scenes/environment/cactus.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const RUNNER := "res://data/enemies/runner.tres"
const SCARAB := "res://data/enemies/scarab.tres"
const OUTPUT := "enemy_obstacle_avoidance"
const MAX_TRAIL_POINTS := 400
const TRAIL_COLORS: Array[Color] = [Color(1.0, 0.25, 0.2), Color(0.2, 0.8, 1.0), Color(1.0, 0.85, 0.2),
	Color(0.6, 1.0, 0.3), Color(1.0, 0.4, 0.9), Color(0.95, 0.95, 0.95)]
# ROUTE HISTORY (see the header).
const APPROACH_RADIUS := 3.0
const ROUTE_BOUND_SECONDS := 20.0
# Time the group keeps running after the last route is done, so the
# recovered capture shows the settled queue.
const SETTLE_SECONDS := 1.5
const PLAYER_RADIUS := 0.45
const CONTACT_SLACK := 0.45
# Two bodies closer than the sum of their radii plus this touch.
const QUEUE_GAP := 0.12
# Planar penetration tolerated before a sample counts as an illegal crossing.
const CROSS_TOLERANCE := 0.08
# Below this planar speed (m/s) an actor counts as stopped.
const STILL_SPEED := 0.25
# A queued actor must keep at least this gap to every scenery collider.
const SCENERY_FREE := 0.05

var checks := 0
var failures := 0
var captures := 0
var headless := false
var scene_root: Node3D
var hero: CharacterBody3D
var budget: TerrainBudget
var overlay: Label
var actors: Array[CharacterBody3D] = []
var trails: Array[PackedVector3Array] = []
var trail_mesh: ImmediateMesh
# Scenery records (numbers only, no node references):
# {"kind": "circle", "center": Vector3, "radius": float} or
# {"kind": "box", "center": Vector3, "half": Vector2 (x, z)}.
var obstacles: Array[Dictionary] = []
# Per-actor route history (index = actor index; -1 = not yet).
var actor_names: Array[String] = []
var route_at: Array[float] = []
var contact_at: Array[float] = []
var min_gap: Array[float] = []
var max_step: Array[float] = []
var last_spot: Array[Vector3] = []


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	headless = DisplayServer.get_name() == "headless"
	var gi := root.get_node("GameInput")
	var gl := root.get_node("GameLocale")
	var ga := root.get_node("GameAudio")
	var gp := root.get_node("GameProgress")
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	await _routing_scene()
	await _crowd_scene()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	for index in range(6):
		await process_frame
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	# The fixture's scenes are gone; drop every reference this script still
	# holds (meshes, budget, freed actors) before the settle and quit.
	_drop_references()
	await create_timer(0.3, true, false, true).timeout
	print("ENEMY OBSTACLE AVOIDANCE VISUAL captures=%d checks=%d failures=%d" % [captures, checks, failures])
	quit(0 if failures == 0 else 1)


func _drop_references() -> void:
	actors.clear()
	trails.clear()
	obstacles.clear()
	trail_mesh = null
	budget = null
	overlay = null
	hero = null
	scene_root = null


# ------------------------------------------------------------- building --

func _new_scene(camera_at: Vector3, look_at_point: Vector3) -> void:
	var scene := Node3D.new()
	scene.name = "ObstacleAvoidanceVisual"
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var floor_shape := CollisionShape3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(200.0, 0.4, 200.0)
	floor_shape.shape = floor_box
	floor_shape.position.y = -0.2
	floor_body.add_child(floor_shape)
	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(200.0, 200.0)
	floor_mesh.mesh = plane
	var sand := StandardMaterial3D.new()
	sand.albedo_color = Color(0.78, 0.66, 0.45)
	floor_mesh.material_override = sand
	floor_body.add_child(floor_mesh)
	scene.add_child(floor_body)
	var light := DirectionalLight3D.new()
	light.rotation = Vector3(deg_to_rad(-60.0), deg_to_rad(30.0), 0.0)
	scene.add_child(light)
	var camera := Camera3D.new()
	camera.fov = 55.0
	# Local transform (the scene root sits at the origin), set before the
	# scene enters the tree.
	camera.transform = Transform3D(Basis.IDENTITY, camera_at).looking_at(look_at_point, Vector3.UP)
	camera.current = true
	scene.add_child(camera)
	var actor := (load(PLAYER_SCENE) as PackedScene).instantiate() as CharacterBody3D
	scene.add_child(actor)
	var trail_node := MeshInstance3D.new()
	trail_mesh = ImmediateMesh.new()
	trail_node.mesh = trail_mesh
	var trail_material := StandardMaterial3D.new()
	trail_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	trail_material.vertex_color_use_as_albedo = true
	trail_node.material_override = trail_material
	scene.add_child(trail_node)
	var layer := CanvasLayer.new()
	overlay = Label.new()
	overlay.position = Vector2(16.0, 12.0)
	overlay.add_theme_font_size_override("font_size", 18)
	overlay.add_theme_color_override("font_color", Color.WHITE)
	overlay.add_theme_color_override("font_outline_color", Color.BLACK)
	overlay.add_theme_constant_override("outline_size", 6)
	layer.add_child(overlay)
	scene.add_child(layer)
	change_scene_to_node(scene)
	for index in range(3):
		await process_frame
	scene_root = scene
	hero = actor
	hero.global_position = Vector3.ZERO
	budget = TerrainBudget.new()
	actors.clear()
	trails.clear()
	obstacles.clear()
	actor_names.clear()
	route_at.clear()
	contact_at.clear()
	min_gap.clear()
	max_step.clear()
	last_spot.clear()
	for index in range(3):
		await physics_frame


func _box(center: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	var mesh_node := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh_node.mesh = mesh
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.42, 0.38, 0.34)
	mesh_node.material_override = stone
	body.add_child(mesh_node)
	body.position = center
	scene_root.add_child(body)
	obstacles.append({"kind": "box", "center": center, "half": Vector2(size.x * 0.5, size.z * 0.5)})


func _cactus(center: Vector3) -> void:
	# The REAL cactus scene, placed so its collider (offset inside the scene)
	# stands at `center`; the record keeps the real collider radius.
	var cactus := (load(CACTUS_SCENE) as PackedScene).instantiate() as StaticBody3D
	var shape_node := cactus.get_node("CollisionShape3D") as CollisionShape3D
	cactus.position = Vector3(center.x - shape_node.position.x, 0.0, center.z - shape_node.position.z)
	scene_root.add_child(cactus)
	var cylinder := shape_node.shape as CylinderShape3D
	obstacles.append({"kind": "circle", "center": shape_node.global_position,
		"radius": cylinder.radius if cylinder != null else 1.0})


func _enemy(path: String, at: Vector3, seed_value: int) -> CharacterBody3D:
	var definition: EnemyDefinition = load(path)
	var scene: PackedScene = definition.scene if definition.scene != null else load(ENEMY_SCENE)
	var enemy := scene.instantiate() as CharacterBody3D
	enemy.set("definition", definition)
	enemy.set("player", hero)
	enemy.set("is_event_protected", true)
	enemy.set("behavior_seed", seed_value)
	enemy.call("bind_terrain_budget", budget)
	enemy.position = at
	scene_root.add_child(enemy)
	actors.append(enemy)
	trails.append(PackedVector3Array())
	actor_names.append(path.get_file().get_basename())
	route_at.append(-1.0)
	contact_at.append(-1.0)
	min_gap.append(99.0)
	max_step.append(0.0)
	last_spot.append(at)
	return enemy


func _sample_trails() -> void:
	for index in range(actors.size()):
		var candidate: Variant = actors[index]
		if not is_instance_valid(candidate) or trails[index].size() >= MAX_TRAIL_POINTS:
			continue
		trails[index].append((candidate as Node3D).global_position + Vector3(0.0, 0.08, 0.0))
	trail_mesh.clear_surfaces()
	for index in range(trails.size()):
		var points := trails[index]
		if points.size() < 2:
			continue
		trail_mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		trail_mesh.surface_set_color(TRAIL_COLORS[index % TRAIL_COLORS.size()])
		for point in points:
			trail_mesh.surface_add_vertex(point)
		trail_mesh.surface_end()


func _counters(label: String) -> Dictionary:
	# The crowd scene's overlay (240 actors: counters only, no history).
	var detouring := 0
	var recoveries := 0
	var reached := 0
	for candidate: Variant in actors:
		if not is_instance_valid(candidate):
			continue
		var actor := candidate as CharacterBody3D
		var steering := actor.call("get_terrain_steering") as TerrainSteering
		if steering != null:
			recoveries += steering.recoveries
			if steering.is_detouring():
				detouring += 1
		if planar(actor.global_position, hero.global_position) <= _reach(actor):
			reached += 1
	overlay.text = ("%s\ndetouring %d   recoveries %d   reached %d/%d\nprobes %d   peak per tick %d / %d   deferrals %d   "
		+ "sealed %d   detours %d") % [label, detouring, recoveries, reached, actors.size(), budget.casts,
		budget.peak_casts_in_tick, budget.max_casts_per_tick, budget.deferrals, budget.sealed, budget.detours_started]
	return {"detouring": detouring, "recoveries": recoveries, "reached": reached}


func _capture(file_name: String) -> void:
	# The tree is PAUSED while the image is taken: the frames this needs run
	# no physics step, so the route history and its clock miss nothing.
	if headless:
		return
	var was_paused := paused
	paused = true
	for index in range(2):
		await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image != null and image.save_png(Paths.output_file(OUTPUT, file_name)) == OK:
		captures += 1
	paused = was_paused


# -------------------------------------------------------- route history --

func planar(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _reach(actor: Node) -> float:
	return float(actor.call("get_body_radius")) + PLAYER_RADIUS + CONTACT_SLACK


func scenery_gap(at: Vector3, radius: float) -> float:
	# Smallest planar gap between a body of `radius` at `at` and any scenery
	# collider (negative = inside it).
	var best := 99.0
	for entry in obstacles:
		var center: Vector3 = entry["center"]
		var gap := 99.0
		if String(entry["kind"]) == "circle":
			gap = planar(at, center) - float(entry["radius"]) - radius
		else:
			var half: Vector2 = entry["half"]
			var dx := absf(at.x - center.x) - half.x
			var dz := absf(at.z - center.z) - half.y
			var outside := Vector2(maxf(dx, 0.0), maxf(dz, 0.0)).length()
			var inside := minf(maxf(dx, dz), 0.0)
			gap = outside + inside - radius
		best = minf(best, gap)
	return best


func line_blocked(from: Vector3, to: Vector3, radius: float) -> bool:
	# Does any scenery collider, inflated by `radius`, touch the straight
	# planar segment from -> to? (Boxes are inflated as boxes, a slightly
	# stricter shape than the rounded true sweep.)
	var start := Vector2(from.x, from.z)
	var end := Vector2(to.x, to.z)
	for entry in obstacles:
		var center: Vector3 = entry["center"]
		var middle := Vector2(center.x, center.z)
		if String(entry["kind"]) == "circle":
			if _segment_distance(start, end, middle) < float(entry["radius"]) + radius:
				return true
		else:
			var half: Vector2 = entry["half"]
			var grow := Vector2(radius, radius)
			if _segment_hits_box(start, end, middle - half - grow, middle + half + grow):
				return true
	return false


func _segment_distance(start: Vector2, end: Vector2, point: Vector2) -> float:
	var along := end - start
	var length_squared := along.length_squared()
	if length_squared < 0.000001:
		return point.distance_to(start)
	var share := clampf((point - start).dot(along) / length_squared, 0.0, 1.0)
	return point.distance_to(start + along * share)


func _segment_hits_box(start: Vector2, end: Vector2, low: Vector2, high: Vector2) -> bool:
	# Slab test of the segment against an axis-aligned rectangle.
	var enter := 0.0
	var leave := 1.0
	var along := end - start
	for axis in range(2):
		var origin: float = start[axis]
		var span: float = along[axis]
		var lower: float = low[axis]
		var upper: float = high[axis]
		if absf(span) < 0.000001:
			if origin < lower or origin > upper:
				return false
			continue
		var first := (lower - origin) / span
		var second := (upper - origin) / span
		enter = maxf(enter, minf(first, second))
		leave = minf(leave, maxf(first, second))
		if enter > leave:
			return false
	return true


func _record_history(time: float) -> void:
	# One physics step of every actor's route history.
	for index in range(actors.size()):
		var candidate: Variant = actors[index]
		if not is_instance_valid(candidate):
			continue
		var actor := candidate as CharacterBody3D
		var at := actor.global_position
		var radius := float(actor.call("get_body_radius"))
		min_gap[index] = minf(min_gap[index], scenery_gap(at, radius))
		max_step[index] = maxf(max_step[index], planar(at, last_spot[index]))
		last_spot[index] = at
		var distance := planar(at, hero.global_position)
		if contact_at[index] < 0.0 and distance <= _reach(actor):
			contact_at[index] = time
		if route_at[index] < 0.0 and distance <= APPROACH_RADIUS and not line_blocked(at, hero.global_position, radius):
			route_at[index] = time


func _end_state(index: int) -> String:
	var candidate: Variant = actors[index]
	if not is_instance_valid(candidate):
		return "GONE"
	var actor := candidate as CharacterBody3D
	var at := actor.global_position
	var radius := float(actor.call("get_body_radius"))
	var distance := planar(at, hero.global_position)
	if distance <= _reach(actor):
		return "CONTACT"
	if line_blocked(at, hero.global_position, radius):
		return "TERRAIN"
	if distance > APPROACH_RADIUS:
		return "FAR"
	for other_index in range(actors.size()):
		var other_candidate: Variant = actors[other_index]
		if other_index == index or not is_instance_valid(other_candidate):
			continue
		var other := other_candidate as CharacterBody3D
		var touch := radius + float(other.call("get_body_radius")) + QUEUE_GAP
		if planar(at, other.global_position) <= touch and planar(other.global_position, hero.global_position) < distance:
			return "QUEUE"
	return "OPEN"


func _route_overlay(label: String, per_actor: bool) -> Dictionary:
	var detouring := 0
	var recoveries := 0
	var contact := 0
	var routes := 0
	var lines := PackedStringArray()
	for index in range(actors.size()):
		var candidate: Variant = actors[index]
		if not is_instance_valid(candidate):
			continue
		var actor := candidate as CharacterBody3D
		var steering := actor.call("get_terrain_steering") as TerrainSteering
		if steering != null:
			recoveries += steering.recoveries
			if steering.is_detouring():
				detouring += 1
		if route_at[index] >= 0.0:
			routes += 1
		if planar(actor.global_position, hero.global_position) <= _reach(actor):
			contact += 1
		if per_actor:
			lines.append("#%d %-6s route %s   %-7s %.2f m   detours %d  yields %d" % [index, actor_names[index],
				("%.1f s" % route_at[index]) if route_at[index] >= 0.0 else "--", _end_state(index),
				planar(actor.global_position, hero.global_position), steering.detours if steering != null else 0,
				steering.body_yields if steering != null else 0])
	var text := ("%s\nroutes done %d/%d   at the player %d   detouring %d   recoveries %d\nprobes %d   peak per tick %d / %d   "
		+ "deferrals %d   sealed %d   detours %d   body yields %d   timeouts %d") % [label, routes, actors.size(), contact,
		detouring, recoveries, budget.casts, budget.peak_casts_in_tick, budget.max_casts_per_tick, budget.deferrals,
		budget.sealed, budget.detours_started, budget.body_yields, budget.timeouts]
	if per_actor:
		text += "\n" + "\n".join(lines)
	overlay.text = text
	return {"detouring": detouring, "recoveries": recoveries, "contact": contact, "routes": routes}


# -------------------------------------------------------------- scenes --

func _routing_scene() -> void:
	await _new_scene(Vector3(6.0, 26.0, 17.0), Vector3(6.0, 0.0, 1.0))
	# Every actor's straight line to the standing player (origin) runs into
	# one obstacle: a single cactus, a pair of touching cacti, a finite wall
	# and a U-shaped pocket (opening away from the player, Runner inside).
	# The single cactus and the pair leave a single-file 1.26 m gap, and the
	# wall's north end nearly closes on the single cactus (0.66 m): the
	# routes meet there, so solid bodies really interfere with each other.
	_cactus(Vector3(5.0, 0.0, 2.5))
	for z_value: float in [-0.6, -2.7]:
		_cactus(Vector3(6.0, 0.0, z_value))
	_box(Vector3(6.0, 1.5, 6.0), Vector3(0.6, 3.0, 4.0))
	_box(Vector3(7.0, 1.5, -7.0), Vector3(0.5, 3.0, 4.5))
	_box(Vector3(9.25, 1.5, -9.0), Vector3(4.0, 3.0, 0.5))
	_box(Vector3(9.25, 1.5, -5.0), Vector3(4.0, 3.0, 0.5))
	_enemy(WALKER, Vector3(11.0, 0.0, 5.5), 11)
	_enemy(RUNNER, Vector3(12.0, 0.0, -3.3), 12)
	_enemy(SCARAB, Vector3(12.0, 0.0, 12.0), 13)
	_enemy(RUNNER, Vector3(10.0, 0.0, -7.0), 14)
	_enemy(WALKER, Vector3(13.0, 0.0, -0.5), 15)
	_enemy(SCARAB, Vector3(11.0, 0.0, 3.0), 16)
	_route_overlay("before", true)
	await _capture("before.png")
	var ticks := float(Engine.physics_ticks_per_second)
	var bound_steps := int(ceilf(ROUTE_BOUND_SECONDS * ticks))
	var settle_steps := int(ceilf(SETTLE_SECONDS * ticks))
	var detour_captured := false
	var lowest := 99.0
	var done_step := -1
	var step := 0
	# The route clock counts the physics steps this loop observed (captures
	# pause the tree, so none are skipped).
	while true:
		await physics_frame
		step += 1
		var time := float(step) / ticks
		_record_history(time)
		if step % 3 == 0:
			_sample_trails()
		var state := _route_overlay("t = %.1f s" % time, false)
		for candidate: Variant in actors:
			if is_instance_valid(candidate):
				lowest = minf(lowest, (candidate as Node3D).global_position.y)
		if done_step < 0 and int(state["routes"]) == actors.size():
			done_step = step
		if not detour_captured and int(state["detouring"]) >= 3:
			detour_captured = true
			await _capture("detour.png")
		if done_step >= 0 and step - done_step >= settle_steps:
			break
		if done_step < 0 and step >= bound_steps:
			break
	_sample_trails()
	var ending := _route_overlay("recovered (t = %.1f s)" % (float(step) / ticks), true)
	await _capture("recovered.png")
	# ---- per-actor history and end state
	var slowest := 0.0
	var routes_in_bound := 0
	var held_by_terrain := 0
	var stopped_off_queue := 0
	var queued := 0
	var worst_gap := 99.0
	var too_fast := 0
	for index in range(actors.size()):
		var candidate: Variant = actors[index]
		var end_state := _end_state(index)
		var steering: TerrainSteering = null
		var speed := 0.0
		var limit := 0.0
		var distance := -1.0
		var gap_now := 99.0
		if is_instance_valid(candidate):
			var actor := candidate as CharacterBody3D
			steering = actor.call("get_terrain_steering") as TerrainSteering
			speed = Vector2(actor.velocity.x, actor.velocity.z).length()
			limit = float(actor.get("movement_speed")) / ticks * 1.12 + 0.012
			distance = planar(actor.global_position, hero.global_position)
			gap_now = scenery_gap(actor.global_position, float(actor.call("get_body_radius")))
		if route_at[index] >= 0.0 and route_at[index] <= ROUTE_BOUND_SECONDS:
			routes_in_bound += 1
			slowest = maxf(slowest, route_at[index])
		if end_state == "TERRAIN" or end_state == "FAR" or end_state == "GONE":
			held_by_terrain += 1
		if end_state == "QUEUE":
			queued += 1
		if end_state != "CONTACT" and speed < STILL_SPEED and (end_state != "QUEUE" or gap_now <= SCENERY_FREE):
			stopped_off_queue += 1
		worst_gap = minf(worst_gap, min_gap[index])
		if max_step[index] > limit:
			too_fast += 1
		print(("ENEMY OBSTACLE AVOIDANCE VISUAL route #%d %s: route done %s, contact %s, end %s at %.2f m (speed %.2f m/s), "
			+ "closest scenery %.3f m, largest step %.3f m; steering %s")
			% [index, actor_names[index], ("%.2f s" % route_at[index]) if route_at[index] >= 0.0 else "never",
			("%.2f s" % contact_at[index]) if contact_at[index] >= 0.0 else "never", end_state, distance, speed,
			min_gap[index], max_step[index], str(steering.snapshot()) if steering != null else "none"])
	print("ENEMY OBSTACLE AVOIDANCE VISUAL routing: %s" % str(budget.snapshot()))
	check(routes_in_bound == actors.size(), "routing: every actor completed its route past the scenery to within %.0f m of the player in %.0f s (%d/%d, slowest %.2f s)"
		% [APPROACH_RADIUS, ROUTE_BOUND_SECONDS, routes_in_bound, actors.size(), slowest])
	check(held_by_terrain == 0, "routing: at the end no actor is held by scenery or left behind (%d)" % held_by_terrain)
	check(stopped_off_queue == 0, "routing: every stopped actor not at the player queues on an enemy body, clear of scenery (%d do not, %d queued)"
		% [stopped_off_queue, queued])
	check(int(ending["contact"]) >= 3, "routing: at least half of the group touches the player; the rest queue behind bodies (%d at the player, %d queued)"
		% [int(ending["contact"]), queued])
	check(budget.timeouts == 0, "routing: no detour waited out the 12 s cap (no mixed scenery/body deadlock; %d timeouts, %d body yields)"
		% [budget.timeouts, budget.body_yields])
	check(worst_gap > -CROSS_TOLERANCE, "routing: nobody crossed a cactus or a wall (closest %.3f m)" % worst_gap)
	check(too_fast == 0, "routing: no teleport, never faster than its own speed (%d actors)" % too_fast)
	check(budget.detours_started >= 3 and budget.recoveries >= 3, "routing: detours were taken and recovered (%d / %d)"
		% [budget.detours_started, budget.recoveries])
	check(budget.peak_casts_in_tick <= budget.max_casts_per_tick, "routing: probes per tick within the bound")
	check(lowest > -0.5, "routing: nobody fell through the floor")


func _crowd_scene() -> void:
	await _new_scene(Vector3(0.0, 34.0, 26.0), Vector3(0.0, 0.0, 0.0))
	var half := 6.0
	var length := half * 2.0 + 1.0
	var piece := (length - 3.0) * 0.5
	var offset := 1.5 + piece * 0.5
	for sign_value: float in [-1.0, 1.0]:
		_box(Vector3(offset * sign_value, 1.5, -half), Vector3(piece, 3.0, 1.0))
		_box(Vector3(offset * sign_value, 1.5, half), Vector3(piece, 3.0, 1.0))
		_box(Vector3(-half, 1.5, offset * sign_value), Vector3(1.0, 3.0, piece))
		_box(Vector3(half, 1.5, offset * sign_value), Vector3(1.0, 3.0, piece))
	var spawned := 0
	var ring := 8.5
	while spawned < 240:
		var per_side := maxi(1, int(floorf(ring * 2.0 / 1.3)))
		for side_index in range(4):
			for index in range(per_side):
				if spawned >= 240:
					break
				var t := -ring + float(index) * (ring * 2.0 / float(per_side))
				var at := Vector3(t, 0.0, -ring)
				match side_index:
					1:
						at = Vector3(ring, 0.0, t)
					2:
						at = Vector3(-t, 0.0, ring)
					3:
						at = Vector3(-ring, 0.0, -t)
				_enemy(WALKER if spawned % 2 == 0 else RUNNER, at, 100 + spawned)
				spawned += 1
		ring += 1.3
	trails.clear()
	for index in range(3):
		await physics_frame
	var frame_ms: Array[float] = []
	var last := Time.get_ticks_usec()
	var count := 360
	for index in range(count):
		await process_frame
		var now := Time.get_ticks_usec()
		frame_ms.append(float(now - last) / 1000.0)
		last = now
		if index % 10 == 0:
			_counters("240 actors, ring with four gaps (frame %d)" % index)
	_counters("240 actors, ring with four gaps")
	await _capture("crowd.png")
	frame_ms.sort()
	var total := 0.0
	for value in frame_ms:
		total += value
	if headless:
		print("ENEMY OBSTACLE AVOIDANCE VISUAL crowd: headless run, no rendered frame timing recorded")
	else:
		print(("ENEMY OBSTACLE AVOIDANCE VISUAL crowd (RENDERED, informational, this machine only): 240 actors, %d frames, "
			+ "average %.2f ms, p95 %.2f ms, worst %.2f ms; probes %d, peak %d per tick, deferrals %d, detours %d")
			% [count, total / float(count), frame_ms[int(float(count) * 0.95)], frame_ms[count - 1], budget.casts,
			budget.peak_casts_in_tick, budget.deferrals, budget.detours_started])
	check(budget.peak_casts_in_tick <= budget.max_casts_per_tick, "crowd: probes per tick within the bound under load")
	var alive := 0
	for candidate: Variant in actors:
		if is_instance_valid(candidate):
			alive += 1
	check(alive == 240, "crowd: all 240 actors stay alive (%d)" % alive)
