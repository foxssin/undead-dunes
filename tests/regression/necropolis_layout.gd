extends SceneTree

# ---------------------------------------------------------------------------
# NECROPOLIS LAYOUT: the authored area scene scenes/areas/necropolis_area.tscn
# against its AreaDefinition (data/areas/necropolis.tres), without a run.
#
#   contract    validate_area() accepts the shipped scene; the definition is
#               bounded (x +-48, z +-43), has no portal, starts at (0, 0, 20)
#   floor       ONE 96 x 86 plane centred on the origin with the user's
#               funerary_paving.tres; the floor collider top is y 0
#   walls       ossuary_wall.tscn segments on all four sides, niches facing
#               INTO the room, inner faces on the bounds; four wall colliders
#   props       two burial_island.tscn beds at (+-15, 0) with matching 12 x 20
#               world colliders; raised props at y 0.36 inside an island;
#               every floor prop paired with an exact-footprint collider; the
#               southern graveyard's graves stand beside the open roads
#   loops       a 0.5 m walkability grid (player radius): every free cell is
#               reachable from the start, the start, the central lane, the
#               outer roads, the z +-20 roads and the star plaza are open, and
#               a closed ring runs around each island (two wide loops)
#   physics     real ray queries: floor under the start, walls at the bounds,
#               islands solid, open sight lines along the roads and the plaza
#   lighting    twilight environment (dark background, readable ambient), a
#               warm directional light, teal lanterns
#   refusals    moved solid, phantom collider, a floor prop without collider,
#               a raised prop off its island, a portal in the definition
#   variation   apply_variation(seed): one visible variant per socket, stable
#               per seed, different for other seeds, own RNG (the global RNG
#               is untouched), no collision change
#   controller  AreaController with the Necropolis home override: bounded,
#               no travel, blocked zones = solids, safe points off the islands,
#               stable variation seed per area seed
#   bounds      AreaBounds blocked-footprint helpers
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/necropolis_layout.gd
# Prints "SECTION <name> checks=N" and "NECROPOLIS LAYOUT checks=N failures=M
# sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const SCENE := "res://scenes/areas/necropolis_area.tscn"
const AREA := "res://data/areas/necropolis.tres"
const PAVING := "res://assets/environments/necropolis/funerary_paving.tres"
const WALL_SCENE := "res://scenes/areas/necropolis/ossuary_wall.tscn"
const ISLAND_SCENE := "res://scenes/areas/necropolis/burial_island.tscn"
const TOMB_SCENE := "res://scenes/areas/necropolis/sealed_sarcophagus.tscn"
# Loaded at run time only (see _test_controller).
const CONTROLLER_SCRIPT := "res://scripts/areas/area_controller.gd"
const PLAYER_RADIUS := 0.45
const CELL := 0.5
const SECTION_MINIMUMS := {
	"contract": 6, "floor": 5, "walls": 7, "props": 12, "loops": 9, "physics": 7, "lighting": 5,
	"refusals": 6, "variation": 8, "controller": 8, "bounds": 7,
}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var definition: AreaDefinition


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin(name_value: String) -> void:
	section = name_value
	section_counts[name_value] = int(section_counts.get(name_value, 0))
	print("SECTION ", name_value)


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	definition = (load(AREA) as AreaDefinition).sanitized()
	_test_contract()
	_test_floor()
	_test_walls()
	_test_props()
	_test_loops()
	await _test_physics()
	_test_lighting()
	_test_refusals()
	_test_variation()
	await _test_controller()
	_test_bounds()
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count >= int(SECTION_MINIMUMS[name_value]):
			complete += 1
		else:
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
	print("NECROPOLIS LAYOUT checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func scene() -> Node3D:
	return (load(SCENE) as PackedScene).instantiate() as Node3D


func room_transform(area: Node3D, node: Node3D) -> Transform3D:
	var result := node.transform
	var parent := node.get_parent()
	while parent != null and parent != area:
		if parent is Node3D:
			result = (parent as Node3D).transform * result
		parent = parent.get_parent()
	return result


func props_of(area: Node3D, scene_path: String) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for prop: Node3D in area.call("art_props"):
		if prop.scene_file_path == scene_path:
			result.append(prop)
	return result


func blocked_grid(zones: Array, bounds: Rect2) -> Dictionary:
	# cell key Vector2i -> true for every cell a player body cannot stand on.
	var blocked := {}
	var columns := int(bounds.size.x / CELL)
	var rows := int(bounds.size.y / CELL)
	for ix in range(columns):
		for iz in range(rows):
			var point := Vector3(bounds.position.x + (float(ix) + 0.5) * CELL, 0.0, bounds.position.y + (float(iz) + 0.5) * CELL)
			if not AreaBounds.contains(bounds, point, PLAYER_RADIUS) or not AreaBounds.is_clear(zones, point, PLAYER_RADIUS):
				blocked[Vector2i(ix, iz)] = true
	return blocked


func cell_of(bounds: Rect2, x: float, z: float) -> Vector2i:
	return Vector2i(int((x - bounds.position.x) / CELL), int((z - bounds.position.y) / CELL))


# --------------------------------------------------------------- contract --

func _test_contract() -> void:
	begin("contract")
	var area := scene()
	check(area != null and area.has_method("validate_area") and area.has_method("blocked_footprints"), "the scene uses the area script")
	var problems: PackedStringArray = area.call("layout_problems", definition)
	check(problems.is_empty(), "validate_area accepts the shipped scene %s" % [problems])
	check(definition.bounded and definition.bounds == Rect2(-48, -43, 96, 86) and is_equal_approx(definition.floor_y, 0.0),
		"bounded playable x +-48, z +-43, floor y 0")
	check(not definition.portal_fixed and definition.portal_target == &"" and not definition.oasis_allowed,
		"no portal and no oasis in the Necropolis")
	check(definition.has_arrival_point and definition.arrival_point.is_equal_approx(Vector3(0, 0, 20)), "the start graveyard at (0, 20)")
	check(definition.id == &"necropolis" and definition.map == null, "own area id; the run's starting map supplies the spawn rules")
	area.free()


# ------------------------------------------------------------------ floor --

func _test_floor() -> void:
	begin("floor")
	var area := scene()
	var floor_art := area.get_node("Art/Floor") as MeshInstance3D
	var plane: PlaneMesh = null
	if floor_art != null:
		plane = floor_art.mesh as PlaneMesh
	check(plane != null and plane.size.is_equal_approx(Vector2(96, 86)), "one 96 x 86 floor plane")
	check(floor_art != null and floor_art.position.is_equal_approx(Vector3.ZERO), "centred on (0, 0)")
	check(floor_art != null and floor_art.material_override != null and floor_art.material_override.resource_path == PAVING,
		"the user's funerary_paving.tres (roads at x 0 / +-29 / z +-20, star plaza at (0, -20))")
	var floor_count := 0
	for node in area.find_children("*", "MeshInstance3D", true, false):
		if (node as MeshInstance3D).material_override != null and (node as MeshInstance3D).material_override.resource_path == PAVING:
			floor_count += 1
	check(floor_count == 1, "the paving is used by exactly one floor")
	var shape_node := area.get_node("Physics/Floor/CollisionShape3D") as CollisionShape3D
	var box := shape_node.shape as BoxShape3D
	check(box != null and is_equal_approx(shape_node.position.y + box.size.y * 0.5, 0.0) and box.size.x >= 100.0 and box.size.z >= 90.0,
		"the floor collider top is y 0 and reaches beyond the walls")
	area.free()


# ------------------------------------------------------------------ walls --

func _test_walls() -> void:
	begin("walls")
	var area := scene()
	var walls := props_of_path(area, "Art/Walls")
	var counts := {"North": 0, "South": 0, "West": 0, "East": 0}
	var inward := true
	var on_bounds := true
	for wall in walls:
		var side := String(wall.name).left(String(wall.name).length() - 2)
		counts[side] = int(counts.get(side, 0)) + 1
		var placed := room_transform(area, wall)
		var face := placed.basis.z.normalized()
		var to_center := Vector3(-placed.origin.x, 0.0, -placed.origin.z)
		var axis := Vector3(signf(to_center.x), 0.0, 0.0) if side == "West" or side == "East" else Vector3(0.0, 0.0, signf(to_center.z))
		if face.dot(axis) < 0.99:
			inward = false
		var inner := 0.0
		match side:
			"North": inner = placed.origin.z + 0.675
			"South": inner = placed.origin.z - 0.675
			"West": inner = placed.origin.x + 0.675
			"East": inner = placed.origin.x - 0.675
		var wanted := {"North": -43.0, "South": 43.0, "West": -48.0, "East": 48.0}
		if absf(inner - float(wanted[side])) > 0.01:
			on_bounds = false
	check(walls.size() == 92 and walls.all(func(n: Node3D) -> bool: return n.scene_file_path == WALL_SCENE),
		"92 ossuary_wall.tscn segments (%d)" % walls.size())
	check(int(counts["North"]) == 24 and int(counts["South"]) == 24, "24 segments north and south (96 m)")
	check(int(counts["West"]) == 22 and int(counts["East"]) == 22, "22 segments west and east (88 m incl. corners)")
	check(inward, "every segment's niche face (+Z) turns INTO the room")
	check(on_bounds, "every inner face lies on the bounds")
	for path in ["Physics/Walls/NorthWall", "Physics/Walls/SouthWall", "Physics/Walls/WestWall", "Physics/Walls/EastWall"]:
		check(area.get_node_or_null(path) is StaticBody3D, "%s exists" % path)
	area.free()


func props_of_path(area: Node3D, path: String) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for child in area.get_node(path).get_children():
		if child is Node3D:
			result.append(child as Node3D)
	return result


# ------------------------------------------------------------------ props --

func _test_props() -> void:
	begin("props")
	var area := scene()
	var islands := props_of(area, ISLAND_SCENE)
	check(islands.size() == 2, "two burial islands")
	var positions: Array[Vector3] = []
	for island in islands:
		positions.append(room_transform(area, island).origin)
	check(positions.has(Vector3(-15, 0, 0)) and positions.has(Vector3(15, 0, 0)), "at x +-15, z 0")
	for island in islands:
		var body := area.get_node_or_null("Physics/Solids/" + String(island.name)) as StaticBody3D
		var shape: BoxShape3D = null
		if body != null:
			shape = (body.get_child(0) as CollisionShape3D).shape as BoxShape3D
		check(body != null and shape != null and shape.size.x == 12.0 and shape.size.z == 20.0
			and Vector2(body.position.x, body.position.z) == Vector2(room_transform(area, island).origin.x, room_transform(area, island).origin.z),
			"%s: a matching 12 x 20 world collider" % island.name)
	var raised := 0
	var raised_ok := true
	for prop: Node3D in area.call("art_props"):
		var at := room_transform(area, prop).origin
		if at.y > 0.2:
			raised += 1
			raised_ok = raised_ok and is_equal_approx(at.y, 0.36)
	check(raised == 20 and raised_ok, "20 raised props stand on the beds at y 0.36 (%d)" % raised)
	var footprints: Array[Rect2] = area.call("blocked_footprints")
	check(footprints.size() == (area.call("solid_bodies") as Array).size() and footprints.size() == 48,
		"48 solid footprints (islands, graves, headstones, shrine steles, gate beacons)")
	var graves: Array[Node3D] = []
	for prop in props_of(area, TOMB_SCENE):
		if room_transform(area, prop).origin.y < 0.2:
			graves.append(prop)
	check(graves.size() == 12, "12 visible graves on the floor")
	var south := true
	var beside := true
	for grave in graves:
		var rect: Rect2 = area.call("prop_footprint", grave)
		south = south and rect.position.y > 24.0
		# Nearest open road: the z +20 road band (16..24) or an outer road / the central lane.
		var to_road := minf(rect.position.y - 24.0, minf(absf(absf(rect.get_center().x) - 29.0) - 4.0 - rect.size.x * 0.5,
			absf(rect.get_center().x) - 4.0 - rect.size.x * 0.5))
		beside = beside and to_road >= 0.5 and to_road <= 10.0
	check(south, "every grave lies in the southern graveyard")
	check(beside, "every grave stands within 10 m of an open road without touching it")
	var gates := 0
	for prop in props_of(area, "res://scenes/areas/necropolis/votive_beacon.tscn"):
		if room_transform(area, prop).origin.y < 0.2:
			gates += 1
	check(gates == 20, "20 gate beacons flank the ten road gates")
	var problems: PackedStringArray = area.call("layout_problems", definition)
	var phantom := false
	for problem in problems:
		phantom = phantom or problem.contains("invisible obstacle") or problem.contains("walk-through")
	check(not phantom, "no phantom obstacle and no walk-through floor prop")
	check(area.get_node_or_null("Art/Props/Shrine/ShrineSunStele") != null and area.get_node_or_null("Art/Props/Shrine/ShrineMoonStele") != null,
		"sun and moon steles mark the shrine north of the plaza")
	area.free()


# ------------------------------------------------------------------ loops --

func _test_loops() -> void:
	begin("loops")
	var area := scene()
	var zones: Array[Rect2] = area.call("blocked_footprints")
	var bounds := definition.bounds
	var blocked := blocked_grid(zones, bounds)
	var start := cell_of(bounds, 0.0, 20.0)
	check(not blocked.has(start), "the start point is walkable")
	# Flood fill from the start.
	var reached := {start: true}
	var queue: Array[Vector2i] = [start]
	var columns := int(bounds.size.x / CELL)
	var rows := int(bounds.size.y / CELL)
	while not queue.is_empty():
		var cell: Vector2i = queue.pop_back()
		for step: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var next := cell + step
			if next.x < 0 or next.y < 0 or next.x >= columns or next.y >= rows or blocked.has(next) or reached.has(next):
				continue
			reached[next] = true
			queue.append(next)
	var free_cells := columns * rows - blocked.size()
	check(reached.size() == free_cells, "every walkable cell is reachable from the start (%d / %d): no sealed pocket" % [reached.size(), free_cells])
	var lane_open := func(points: Array) -> bool:
		for item: Variant in points:
			var point: Vector2 = item
			if blocked.has(cell_of(bounds, point.x, point.y)):
				return false
		return true
	var central: Array = []
	var outer: Array = []
	var roads: Array = []
	for z in range(-40, 41):
		for x in [-3.0, 0.0, 3.0]:
			central.append(Vector2(x, float(z)))
			outer.append(Vector2(-29.0 + x, float(z)))
			outer.append(Vector2(29.0 + x, float(z)))
	for x in range(-45, 46):
		for z in [-3.0, 0.0, 3.0]:
			roads.append(Vector2(float(x), -20.0 + z))
			roads.append(Vector2(float(x), 20.0 + z))
	check(lane_open.call(central), "the central lane (x 0) is open end to end")
	check(lane_open.call(outer), "both outer roads (x +-29) are open end to end")
	check(lane_open.call(roads), "both cross roads (z +-20) are open wall to wall")
	var plaza: Array = []
	for index in range(64):
		var angle := TAU * float(index) / 64.0
		for radius in [0.0, 3.0, 6.0, 9.5]:
			plaza.append(Vector2(cos(angle) * radius, -20.0 + sin(angle) * radius))
	check(lane_open.call(plaza), "the star plaza around (0, -20) is open")
	for side in [-1.0, 1.0]:
		var ring: Array = []
		for index in range(160):
			var t := float(index) / 160.0
			# A rectangle 2.5 m outside the island footprint (x 9..21, z -10..10).
			var rx := 6.5 if side > 0.0 else -23.5
			var perimeter := t * 2.0 * (17.0 + 25.0)
			var p := Vector2.ZERO
			if perimeter < 17.0:
				p = Vector2(rx + perimeter, -12.5)
			elif perimeter < 42.0:
				p = Vector2(rx + 17.0, -12.5 + perimeter - 17.0)
			elif perimeter < 59.0:
				p = Vector2(rx + 17.0 - (perimeter - 42.0), 12.5)
			else:
				p = Vector2(rx, 12.5 - (perimeter - 59.0))
			ring.append(p)
		check(lane_open.call(ring), "a closed walkable loop runs around the %s island" % ("east" if side > 0.0 else "west"))
	check(reached.has(cell_of(bounds, -15.0, 15.0)) and reached.has(cell_of(bounds, 15.0, -15.0)),
		"both loops meet the central lane and the plaza")
	area.free()


# ---------------------------------------------------------------- physics --

func _test_physics() -> void:
	begin("physics")
	var area := scene()
	root.add_child(area)
	await physics_frame
	await physics_frame
	var space := area.get_world_3d().direct_space_state
	var ray := func(from: Vector3, to: Vector3) -> Dictionary:
		var query := PhysicsRayQueryParameters3D.create(from, to, 1)
		return space.intersect_ray(query)
	var down: Dictionary = ray.call(Vector3(0, 5, 20), Vector3(0, -5, 20))
	check(not down.is_empty() and absf(float((down.position as Vector3).y)) < 0.02, "the floor lies under the start (y 0)")
	var corner: Dictionary = ray.call(Vector3(46.5, 5, -41.5), Vector3(46.5, -5, -41.5))
	check(not corner.is_empty() and absf(float((corner.position as Vector3).y)) < 0.02, "the floor reaches the corners")
	var south: Dictionary = ray.call(Vector3(12, 1, 40), Vector3(12, 1, 60))
	check(not south.is_empty() and absf(float((south.position as Vector3).z) - 43.0) < 0.02, "the south wall stops at z 43")
	var west: Dictionary = ray.call(Vector3(-40, 1, 0), Vector3(-60, 1, 0))
	check(not west.is_empty() and absf(float((west.position as Vector3).x) + 48.0) < 0.02, "the west wall stops at x -48")
	var island: Dictionary = ray.call(Vector3(0, 1, 0), Vector3(-30, 1, 0))
	check(not island.is_empty() and absf(float((island.position as Vector3).x) + 9.0) < 0.02
		and String((island.collider as Node).name) == "IslandWest", "the west island is solid from x -9")
	check(ray.call(Vector3(0, 1, -40), Vector3(0, 1, 40)).is_empty(), "an open sight line runs along the central lane")
	check(ray.call(Vector3(-45, 1, -20), Vector3(45, 1, -20)).is_empty() and ray.call(Vector3(-45, 1, 20), Vector3(45, 1, 20)).is_empty(),
		"open sight lines run along both cross roads, through the plaza")
	root.remove_child(area)
	area.free()


# --------------------------------------------------------------- lighting --

func _test_lighting() -> void:
	begin("lighting")
	var area := scene()
	var environment := (area.get_node("Lighting/NecropolisEnvironment") as WorldEnvironment).environment
	check(environment != null and environment.background_mode == Environment.BG_COLOR
		and environment.background_color.get_luminance() < 0.1, "a dark, muted twilight background")
	check(environment.ambient_light_source == Environment.AMBIENT_SOURCE_COLOR and environment.ambient_light_energy >= 0.5
		and environment.ambient_light_energy <= 1.2 and environment.ambient_light_color.get_luminance() > 0.3,
		"a readable, medium ambient light")
	var sun := area.get_node("Lighting/TwilightSun") as DirectionalLight3D
	check(sun != null and sun.light_color.r > sun.light_color.b and sun.shadow_enabled, "a warm directional light with shadows")
	var teal := 0
	for node in area.get_node("Lighting/Lanterns").get_children():
		var light := node as OmniLight3D
		if light != null and light.light_color.g > light.light_color.r and light.light_color.b > light.light_color.r:
			teal += 1
	check(teal >= 10, "teal lanterns light the gates, islands and shrine (%d)" % teal)
	check(area.get_node("Art/Surroundings") is MeshInstance3D, "dark surroundings beyond the walls")
	area.free()


# --------------------------------------------------------------- refusals --

func _problems_with(edit: Callable, area_definition: AreaDefinition = definition) -> PackedStringArray:
	var area := scene()
	edit.call(area)
	var problems: PackedStringArray = area.call("layout_problems", area_definition)
	area.free()
	return problems


func _edit_move_grave(area: Node3D) -> void:
	var body := area.get_node("Physics/Solids/GraveA1") as Node3D
	body.position = body.position + Vector3(1.0, 0.0, 0.0)


func _edit_add_phantom(area: Node3D) -> void:
	var body := StaticBody3D.new()
	body.name = "Phantom"
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2, 2, 2)
	shape.shape = box
	body.add_child(shape)
	area.get_node("Physics/Solids").add_child(body)


func _edit_remove_gate_solid(area: Node3D) -> void:
	var body := area.get_node("Physics/Solids/GateNorthCenterW")
	body.get_parent().remove_child(body)
	body.free()


func _edit_move_raised_prop(area: Node3D) -> void:
	var prop := area.get_node("Art/Props/IslandWest/IslandWestTomb1") as Node3D
	prop.position = Vector3(-30, 0.36, 0)


func _edit_move_start(area: Node3D) -> void:
	var marker := area.get_node("Markers/ArrivalMarker") as Node3D
	marker.position = Vector3(-15, 0, 0)


func _edit_nothing(_area: Node3D) -> void:
	pass


func _test_refusals() -> void:
	begin("refusals")
	check(not _problems_with(_edit_move_grave).is_empty(), "a moved grave collider is refused")
	check(not _problems_with(_edit_add_phantom).is_empty(), "a collider without a prop (phantom obstacle) is refused")
	check(not _problems_with(_edit_remove_gate_solid).is_empty(), "a floor prop without collider (walk-through) is refused")
	check(not _problems_with(_edit_move_raised_prop).is_empty(), "a raised prop off its island is refused")
	var portal := definition.duplicate() as AreaDefinition
	portal.portal_target = &"surface"
	check(not _problems_with(_edit_nothing, portal).is_empty(), "a definition with a portal is refused")
	check(not _problems_with(_edit_move_start).is_empty(),
		"a start marker that disagrees with the definition (and stands on an island) is refused")


# -------------------------------------------------------------- variation --

func _test_variation() -> void:
	begin("variation")
	var first := scene()
	var second := scene()
	var sockets: Array = first.call("decor_sockets")
	check(sockets.size() == 24, "24 decor sockets (islands and grave lids)")
	var footprints_before: Array = first.call("blocked_footprints")
	var colliders_before := first.find_children("*", "CollisionObject3D", true, false).size()
	seed(77)
	var global_before := randi()
	seed(77)
	first.call("apply_variation", 1234)
	check(randi() == global_before, "the variation draws from its own RNG (global RNG untouched)")
	second.call("apply_variation", 1234)
	var signature: PackedStringArray = first.call("variation_signature")
	check(signature == second.call("variation_signature"), "the same seed gives the same decor")
	var one_each := true
	for socket: Node3D in sockets:
		var shown := 0
		for child in socket.get_children():
			if (child as Node3D).visible:
				shown += 1
		one_each = one_each and shown == 1
	check(one_each, "exactly one variant per socket is shown")
	var differs := false
	for other_seed in [98765, 4242, 31337]:
		second.call("apply_variation", other_seed)
		differs = differs or (second.call("variation_signature") as PackedStringArray) != signature
	check(differs, "another seed gives different decor")
	first.call("apply_variation", 1234)
	check((first.call("variation_signature") as PackedStringArray) == signature, "re-applying a seed is stable")
	check((first.call("blocked_footprints") as Array) == footprints_before
		and first.find_children("*", "CollisionObject3D", true, false).size() == colliders_before, "no collision change")
	var decor_colliders := first.get_node("Decor").find_children("*", "CollisionObject3D", true, false)
	check(decor_colliders.is_empty() and (first.call("layout_problems", definition) as PackedStringArray).is_empty(),
		"decor is cosmetic and the varied scene still validates")
	first.free()
	second.free()


# ------------------------------------------------------------- controller --

func _new_controller(controller_script: GDScript, node_name: String) -> Node:
	# A bare AreaController with its AreaRoot child, created through the script
	# loaded at run time and handled at the Node boundary.
	var controller: Node = controller_script.new()
	controller.name = node_name
	var area_root := Node3D.new()
	area_root.name = "AreaRoot"
	controller.add_child(area_root)
	return controller


func _test_controller() -> void:
	begin("controller")
	# area_controller.gd names the GameAudio autoload, so it only compiles once
	# the autoloads exist: it is loaded by path HERE, at run time, and never
	# referenced by class name in this script (which compiles before them).
	var controller_script: GDScript = load(CONTROLLER_SCRIPT)
	var map: MapDefinition = load("res://data/maps/necropolis.tres")
	var home: AreaDefinition = load(AREA)
	var controller: Node = _new_controller(controller_script, "Areas")
	var player := Node3D.new()
	root.add_child(player)
	root.add_child(controller)
	controller.call("configure", player, map, 555, home)
	await process_frame
	var current_id: StringName = controller.call("get_current_id")
	var home_id: StringName = controller.get("home_area_id")
	check(current_id == &"necropolis" and home_id == &"necropolis", "the home override is the Necropolis")
	var bounded: bool = controller.call("is_bounded")
	var bounds: Rect2 = controller.call("get_bounds")
	check(bounded and bounds == Rect2(-48, -43, 96, 86), "bounded")
	var travel: bool = controller.call("is_travel_enabled")
	var portal: Variant = controller.call("get_portal_point")
	check(not travel and portal == null, "no portal, no travel")
	var oasis: bool = controller.call("is_oasis_allowed")
	var served: MapDefinition = controller.call("get_map")
	var cue: StringName = controller.call("get_music_cue")
	check(not oasis and served != null and served.id == &"necropolis" and cue == &"cistern_depths",
		"no oasis; the Necropolis map and its reused music cue")
	var zones: Array = controller.call("get_blocked_zones")
	check(zones.size() == 48, "blocked zones = the 48 solid footprints")
	var safe: Vector3 = controller.call("find_safe_point_near", Vector3(-15, 0, 0), 3.0)
	var safe_open: bool = controller.call("is_walkable_point", safe)
	check(safe_open, "a safe point near an island lies off it")
	var island_open: bool = controller.call("is_walkable_point", Vector3(-15, 0, 0))
	var start_open: bool = controller.call("is_walkable_point", Vector3(0, 0, 20))
	check(not island_open and start_open, "walkability: island blocked, start open")
	var first_seed: int = controller.get("variation_seed")
	var again: Node = _new_controller(controller_script, "AreasAgain")
	root.add_child(again)
	again.call("configure", player, map, 555, home)
	var again_seed: int = again.get("variation_seed")
	var first_visual: Node = controller.get("current_visual")
	var again_visual: Node = again.get("current_visual")
	var first_signature := PackedStringArray()
	if first_visual != null:
		first_signature = first_visual.call("variation_signature")
	var again_signature := PackedStringArray()
	if again_visual != null:
		again_signature = again_visual.call("variation_signature")
	check(again_seed == first_seed and first_seed != 0 and not first_signature.is_empty() and again_signature == first_signature,
		"the same area seed gives the same decor")
	controller.queue_free()
	again.queue_free()
	player.queue_free()
	await process_frame


# ----------------------------------------------------------------- bounds --

func _test_bounds() -> void:
	begin("bounds")
	var rect := Rect2(-10, -10, 20, 20)
	var block: Array = [Rect2(-2, -2, 4, 4)]
	check(not AreaBounds.is_clear(block, Vector3(0, 0, 0)) and AreaBounds.is_clear(block, Vector3(5, 0, 0)), "is_clear")
	check(not AreaBounds.is_clear(block, Vector3(2.5, 0, 0), 1.0) and AreaBounds.is_clear(block, Vector3(2.5, 0, 0), 0.2),
		"the margin grows the footprint")
	check(AreaBounds.is_clear([], Vector3(0, 0, 0)), "no footprints block nothing")
	var found: Variant = AreaBounds.ring_point(rect, Vector3(-6, 0, 0), 6.0, 0.5, 0.0, block)
	check(found is Vector3 and AreaBounds.is_clear(block, found, 0.5), "ring_point skips a blocked candidate")
	check(AreaBounds.ring_point(rect, Vector3(-6, 0, 0), 6.0, 0.5, 0.0) == Vector3(0, 0, 0), "without footprints the answer is unchanged")
	var far := AreaBounds.farthest_inside_point(rect, Vector3(9, 0, 9), 1.0, [Rect2(-10, -10, 3, 3)])
	check(AreaBounds.is_clear([Rect2(-10, -10, 3, 3)], far, 1.0), "the farthest fallback prefers a clear point")
	check(AreaBounds.is_placeable(rect, block, Vector3(5, 0, 5), 1.0) and not AreaBounds.is_placeable(rect, block, Vector3(1, 0, 1), 1.0)
		and not AreaBounds.is_placeable(rect, block, Vector3(9.8, 0, 0), 1.0), "is_placeable = inside AND clear")
