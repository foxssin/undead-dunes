@tool
extends "res://scripts/areas/area_visual.gd"

# ---------------------------------------------------------------------------
# THE NECROPOLIS: the stored, editor-authored home area of the second starting
# world, scenes/areas/necropolis_area.tscn (AreaDefinition
# data/areas/necropolis.tres, MapDefinition data/maps/necropolis.tres).
# Nothing is built in code: every mesh, collider, light, material and decor
# variant is a saved node or resource that an artist opens, edits and saves.
#
# LAYOUT (world X/Z; the scene origin is the room centre, floor top y 0)
#   room        96 x 86 m, inner wall faces at x +-48 / z +-43
#   floor       ONE 96 x 86 plane with the user's funerary_paving.tres: its
#               bronze processional roads run at x 0, x +-29 and z +-20, its
#               inlaid star plaza is centred at (0, -20)
#   islands     two burial_island.tscn beds at (+-15, 0), 12 x 20 m, with
#               matching world colliders. Around each one runs a WIDE LOOP
#               (outer road x +-29, central lane x 0, roads z +-20); the two
#               loops meet in the central lane and the open star plaza
#   graveyard   the start graveyard south of the z +20 road: the player
#               starts at (0, 20); rows of sealed sarcophagi with moon-stele
#               headstones stand beside the open roads
#   shrine      sun and moon steles north of the open star plaza (0, -20)
#   gates       votive beacons flank every road where it meets the wall
#   walls       ossuary_wall.tscn segments (4 x 1.44 x 1.35, niches face +Z,
#               turned to face inward) just outside the bounds
#
# SCENE GROUPS
#   Lighting  NecropolisEnvironment (twilight WorldEnvironment, readable
#             medium ambient), TwilightSun (warm directional light) and the
#             teal Lanterns
#   Art       COSMETIC ONLY, no collision: Floor, Surroundings (dark muted
#             ground beyond the walls), Walls, Islands, Props (every prop
#             instance, on islands or on the floor)
#   Decor     cosmetic sockets (see DECOR VARIATION); no collision
#   Physics   world collision layer 1: Physics/Floor, Physics/Walls/
#             {North,South,West,East}Wall and Physics/Solids/<Name>: one
#             unrotated BoxShape3D per SOLID prop footprint
#   Markers   ArrivalMarker (the start point); hidden at runtime
#
# SOLID PROPS: NO PHANTOM OBSTACLES (validate_area / layout_problems)
# Every Physics/Solids/<Name> body pairs with the Art prop of the SAME name
# (anywhere under Art) and its box must cover exactly that prop's authored
# footprint (PROP_FOOTPRINTS, by prop scene; a quarter turn swaps X and Z).
# Every prop standing on the floor (y < BED_HEIGHT_MIN) needs such a body;
# a prop on a raised bed (y = BED_Y, 0.36) must lie inside an island's solid
# footprint. So nothing visible is walkable-through on the floor and nothing
# invisible blocks. Solids reach the floor and are SOLID_HEIGHT tall.
# blocked_footprints() reports the solids' world X/Z rects to the
# AreaController (AreaBounds BLOCKED FOOTPRINTS) for arrivals, boss points and
# safe points. Mismatches refuse the scene (the run falls back to nothing: the
# AreaController's emergency floor; tests guard the shipped scene).
#
# DECOR VARIATION (apply_variation, cosmetic)
# Decor/<Socket>: each socket is a Node3D whose children are its saved
# variants (visible in the editor; the first one is shown there). The
# AreaController calls apply_variation(seed) once before binding: ONE
# independent RandomNumberGenerator seeded from that value walks the sockets
# in name order, shows exactly one variant per socket and turns the socket by
# a quarter turn. Stable per seed; it touches no other RNG, no collision and
# no gameplay node.
#
# EDITOR SAFETY
# In the editor this script only reads the scene (configuration warnings).
# It references no autoload and calls no method of a non-tool script.
# ---------------------------------------------------------------------------

const MARKERS_PATH := NodePath("Markers")
const ARRIVAL_MARKER_PATH := NodePath("Markers/ArrivalMarker")
const ART_PATH := NodePath("Art")
const DECOR_PATH := NodePath("Decor")
const FLOOR_BODY_PATH := NodePath("Physics/Floor")
const SOLIDS_PATH := NodePath("Physics/Solids")
const NORTH_WALL_PATH := NodePath("Physics/Walls/NorthWall")
const SOUTH_WALL_PATH := NodePath("Physics/Walls/SouthWall")
const WEST_WALL_PATH := NodePath("Physics/Walls/WestWall")
const EAST_WALL_PATH := NodePath("Physics/Walls/EastWall")
const ISLAND_SCENE := "res://scenes/areas/necropolis/burial_island.tscn"
# Authored X/Z footprints of the asset kit (metres, unrotated).
const PROP_FOOTPRINTS := {
	"res://scenes/areas/necropolis/burial_island.tscn": Vector2(12.0, 20.0),
	"res://scenes/areas/necropolis/sealed_sarcophagus.tscn": Vector2(2.2, 3.8),
	"res://scenes/areas/necropolis/sun_stele.tscn": Vector2(1.7, 1.1),
	"res://scenes/areas/necropolis/moon_stele.tscn": Vector2(1.7, 1.1),
	"res://scenes/areas/necropolis/votive_beacon.tscn": Vector2(1.66, 1.66),
}
const WORLD_LAYER := 1
const TOLERANCE := 0.01
const MIN_WALL_THICKNESS := 1.0
const MIN_WALL_HEIGHT := 2.0
const SOLID_HEIGHT := 2.0
const FLOOR_MARGIN := 2.0
# Props at or above this height stand on a raised bed (the island soil).
const BED_HEIGHT_MIN := 0.2
const BED_Y := 0.36
# The start point keeps this distance from every solid footprint.
const ARRIVAL_CLEARANCE := 3.0
const WARNING_POLL_SECONDS := 0.5

@export_file("*.tres") var area_definition_path: String = "res://data/areas/necropolis.tres"

# Diagnostics (validation; never read by gameplay).
var bind_count: int = 0
var bound_origin: Vector3 = Vector3.ZERO
var variation_seed: int = 0
var variation_applied: int = 0

var _origin_bound := false
var _footprints: Array[Rect2] = []
var _footprints_ready := false
var _warning_poll: float = 0.0
var _layout_signature: String = ""


func _ready() -> void:
	if Engine.is_editor_hint():
		set_process(true)
		return
	var markers := get_node_or_null(MARKERS_PATH) as Node3D
	if markers != null:
		markers.visible = false
	set_process(false)


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		_poll_editor_warnings(delta)


# ------------------------------------------------------------- binding --

static func area_origin(definition: AreaDefinition) -> Vector3:
	var center := definition.bounds.get_center()
	return Vector3(center.x, definition.floor_y, center.y)


func _on_bound() -> void:
	bind_count += 1
	if area == null or _origin_bound:
		return
	_origin_bound = true
	bound_origin = area_origin(area)
	transform = Transform3D(Basis.IDENTITY, bound_origin)
	_footprints_ready = false


func blocked_footprints() -> Array[Rect2]:
	# World X/Z rects of every Physics/Solids box (see SOLID PROPS). Cached:
	# the solids are static.
	if not _footprints_ready:
		_footprints.clear()
		var origin := bound_origin if _origin_bound else Vector3.ZERO
		var ignored := PackedStringArray()
		for body in solid_bodies():
			var box := _collider_box(body, ignored)
			if box.has_volume():
				_footprints.append(Rect2(origin.x + box.position.x, origin.z + box.position.z, box.size.x, box.size.z))
		_footprints_ready = true
	return _footprints.duplicate()


func solid_bodies() -> Array[StaticBody3D]:
	var bodies: Array[StaticBody3D] = []
	var solids := get_node_or_null(SOLIDS_PATH)
	if solids == null:
		return bodies
	for child in solids.get_children():
		if child is StaticBody3D:
			bodies.append(child as StaticBody3D)
	return bodies


# ----------------------------------------------------- decor variation --

func decor_sockets() -> Array[Node3D]:
	var sockets: Array[Node3D] = []
	var decor := get_node_or_null(DECOR_PATH)
	if decor == null:
		return sockets
	for child in decor.get_children():
		if child is Node3D and child.get_child_count() > 0:
			sockets.append(child as Node3D)
	sockets.sort_custom(func(a: Node3D, b: Node3D) -> bool: return String(a.name) < String(b.name))
	return sockets


func apply_variation(seed_value: int) -> void:
	# See DECOR VARIATION. Never called in the editor by the game.
	variation_seed = seed_value
	variation_applied += 1
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	for socket in decor_sockets():
		var variants: Array[Node3D] = []
		for child in socket.get_children():
			if child is Node3D:
				variants.append(child as Node3D)
		if variants.is_empty():
			continue
		var pick := rng.randi_range(0, variants.size() - 1)
		for index in range(variants.size()):
			variants[index].visible = index == pick
		socket.rotation = Vector3(0.0, float(rng.randi_range(0, 3)) * PI * 0.5, 0.0)


func variation_signature() -> PackedStringArray:
	# "<socket>=<shown variant>@<quarter turns>" per socket (tests).
	var result := PackedStringArray()
	for socket in decor_sockets():
		var shown := ""
		for child in socket.get_children():
			if child is Node3D and (child as Node3D).visible:
				shown = String(child.name)
		result.append("%s=%s@%d" % [socket.name, shown, roundi(socket.rotation.y / (PI * 0.5))])
	return result


# ---------------------------------------------------------- validation --

func validate_area(definition: AreaDefinition) -> String:
	return "; ".join(layout_problems(definition))


func layout_problems(definition: AreaDefinition) -> PackedStringArray:
	var problems := PackedStringArray()
	if definition == null:
		problems.append("no AreaDefinition was supplied")
		return problems
	if not definition.bounded or definition.bounds.size.x <= 0.0 or definition.bounds.size.y <= 0.0:
		problems.append("AreaDefinition '%s' is not a bounded room" % definition.id)
		return problems
	if definition.portal_fixed or definition.portal_target != &"":
		problems.append("AreaDefinition '%s' names a portal; the Necropolis has no way to another area" % definition.id)
	var world_origin := area_origin(definition)
	var room := Rect2(definition.bounds.position - Vector2(world_origin.x, world_origin.z), definition.bounds.size)
	_check_collision_objects(problems)
	_check_floor(room, problems)
	_check_walls(room, problems)
	var solids := _check_solids(room, problems)
	_check_props(solids, problems)
	_check_arrival(definition, world_origin, solids, problems)
	return problems


func _check_collision_objects(problems: PackedStringArray) -> void:
	var allowed: Array[Node] = []
	for path: NodePath in [FLOOR_BODY_PATH, NORTH_WALL_PATH, SOUTH_WALL_PATH, WEST_WALL_PATH, EAST_WALL_PATH]:
		var body := get_node_or_null(path)
		if body != null:
			allowed.append(body)
	for body in solid_bodies():
		allowed.append(body)
	var found: Array[Node] = []
	_collect_colliding(self, found)
	for node in found:
		if not allowed.has(node):
			problems.append("unexpected collision node %s (physics belongs only to Physics/Floor, Physics/Walls and Physics/Solids)"
				% get_path_to(node))


func _collect_colliding(node: Node, into: Array[Node]) -> void:
	for child in node.get_children():
		if child is CollisionObject3D:
			into.append(child)
		elif child.is_class("CSGShape3D") and bool(child.get("use_collision")):
			into.append(child)
		elif child.is_class("GridMap") and int(child.get("collision_layer")) != 0:
			into.append(child)
		_collect_colliding(child, into)


func _check_floor(room: Rect2, problems: PackedStringArray) -> void:
	var body := get_node_or_null(FLOOR_BODY_PATH) as StaticBody3D
	var box := _collider_box(body, problems, FLOOR_BODY_PATH)
	if not box.has_volume():
		return
	if absf(box.end.y) > TOLERANCE:
		problems.append("Physics/Floor top is at local y %.2f; the walkable surface must be local y 0" % box.end.y)
	var needed := room.grow(FLOOR_MARGIN)
	if box.position.x > needed.position.x + TOLERANCE or box.end.x < needed.end.x - TOLERANCE \
			or box.position.z > needed.position.y + TOLERANCE or box.end.z < needed.end.y - TOLERANCE:
		problems.append("Physics/Floor does not reach %.1f m beyond the room bounds %s" % [FLOOR_MARGIN, room])


func _check_walls(room: Rect2, problems: PackedStringArray) -> void:
	var north := _collider_box(get_node_or_null(NORTH_WALL_PATH) as StaticBody3D, problems, NORTH_WALL_PATH)
	if north.has_volume():
		_expect(absf(north.end.z - room.position.y) <= TOLERANCE, "NorthWall inner face must be at local z %.2f" % room.position.y, problems)
		_expect(north.position.x <= room.position.x + TOLERANCE and north.end.x >= room.end.x - TOLERANCE, "NorthWall must span the room", problems)
		_expect_wall(NORTH_WALL_PATH, north, north.size.z, problems)
	var south := _collider_box(get_node_or_null(SOUTH_WALL_PATH) as StaticBody3D, problems, SOUTH_WALL_PATH)
	if south.has_volume():
		_expect(absf(south.position.z - room.end.y) <= TOLERANCE, "SouthWall inner face must be at local z %.2f" % room.end.y, problems)
		_expect(south.position.x <= room.position.x + TOLERANCE and south.end.x >= room.end.x - TOLERANCE, "SouthWall must span the room", problems)
		_expect_wall(SOUTH_WALL_PATH, south, south.size.z, problems)
	var west := _collider_box(get_node_or_null(WEST_WALL_PATH) as StaticBody3D, problems, WEST_WALL_PATH)
	if west.has_volume():
		_expect(absf(west.end.x - room.position.x) <= TOLERANCE, "WestWall inner face must be at local x %.2f" % room.position.x, problems)
		_expect(west.position.z <= room.position.y + TOLERANCE and west.end.z >= room.end.y - TOLERANCE, "WestWall must span the room", problems)
		_expect_wall(WEST_WALL_PATH, west, west.size.x, problems)
	var east := _collider_box(get_node_or_null(EAST_WALL_PATH) as StaticBody3D, problems, EAST_WALL_PATH)
	if east.has_volume():
		_expect(absf(east.position.x - room.end.x) <= TOLERANCE, "EastWall inner face must be at local x %.2f" % room.end.x, problems)
		_expect(east.position.z <= room.position.y + TOLERANCE and east.end.z >= room.end.y - TOLERANCE, "EastWall must span the room", problems)
		_expect_wall(EAST_WALL_PATH, east, east.size.x, problems)


func _expect_wall(path: NodePath, box: AABB, thickness: float, problems: PackedStringArray) -> void:
	_expect(thickness >= MIN_WALL_THICKNESS - TOLERANCE, "%s is thinner than %.1f m" % [path, MIN_WALL_THICKNESS], problems)
	_expect(box.position.y <= TOLERANCE and box.end.y >= MIN_WALL_HEIGHT - TOLERANCE,
		"%s must reach the floor and be at least %.1f m tall" % [path, MIN_WALL_HEIGHT], problems)


func _check_solids(room: Rect2, problems: PackedStringArray) -> Dictionary:
	# name -> local AABB of every well-formed solid.
	var result := {}
	for body in solid_bodies():
		var path := NodePath("Physics/Solids/" + String(body.name))
		var box := _collider_box(body, problems, path)
		if not box.has_volume():
			continue
		_expect(box.position.y <= TOLERANCE and box.end.y >= SOLID_HEIGHT - TOLERANCE,
			"%s must reach the floor and be at least %.1f m tall" % [path, SOLID_HEIGHT], problems)
		_expect(box.position.x >= room.position.x - TOLERANCE and box.end.x <= room.end.x + TOLERANCE
			and box.position.z >= room.position.y - TOLERANCE and box.end.z <= room.end.y + TOLERANCE,
			"%s lies outside the room" % path, problems)
		result[String(body.name)] = box
		var art := _art_prop(String(body.name))
		if art == null:
			problems.append("%s has no Art prop of the same name (an invisible obstacle)" % path)
			continue
		var footprint := prop_footprint(art)
		if footprint == Rect2():
			problems.append("%s pairs with %s, which is not a known solid prop scene" % [path, get_path_to(art)])
			continue
		if not _same_rect(footprint, Rect2(box.position.x, box.position.z, box.size.x, box.size.z)):
			problems.append("%s covers x %.2f..%.2f z %.2f..%.2f but its prop's footprint is x %.2f..%.2f z %.2f..%.2f"
				% [path, box.position.x, box.end.x, box.position.z, box.end.z,
				footprint.position.x, footprint.end.x, footprint.position.y, footprint.end.y])
	return result


func _check_props(solids: Dictionary, problems: PackedStringArray) -> void:
	var islands: Array[Rect2] = []
	for prop in art_props():
		if prop.scene_file_path == ISLAND_SCENE and solids.has(String(prop.name)):
			var box: AABB = solids[String(prop.name)]
			islands.append(Rect2(box.position.x, box.position.z, box.size.x, box.size.z))
	for prop in art_props():
		var at := _transform_in_room(prop).origin
		var footprint := prop_footprint(prop)
		if at.y < BED_HEIGHT_MIN:
			if not solids.has(String(prop.name)):
				problems.append("floor prop %s has no Physics/Solids body of the same name (walk-through scenery)" % get_path_to(prop))
			continue
		var inside := false
		for island in islands:
			if island.encloses(footprint):
				inside = true
		if not inside:
			problems.append("raised prop %s does not stand inside a burial island's solid footprint" % get_path_to(prop))


func _check_arrival(definition: AreaDefinition, world_origin: Vector3, solids: Dictionary, problems: PackedStringArray) -> void:
	if not definition.has_arrival_point:
		problems.append("AreaDefinition '%s' has no arrival point; the start is Markers/ArrivalMarker" % definition.id)
		return
	var wanted := definition.arrival_point - world_origin
	var marker := get_node_or_null(ARRIVAL_MARKER_PATH) as Node3D
	if marker == null:
		problems.append("missing marker %s" % ARRIVAL_MARKER_PATH)
		return
	var at := _transform_in_room(marker).origin
	if at.distance_to(wanted) > TOLERANCE:
		problems.append("%s is at local %s but AreaDefinition.arrival_point is local %s" % [ARRIVAL_MARKER_PATH, at, wanted])
	for name_value: String in solids:
		var box: AABB = solids[name_value]
		if Rect2(box.position.x, box.position.z, box.size.x, box.size.z).grow(ARRIVAL_CLEARANCE).has_point(Vector2(at.x, at.z)):
			problems.append("the start point is within %.1f m of Physics/Solids/%s" % [ARRIVAL_CLEARANCE, name_value])


func art_props() -> Array[Node3D]:
	# Every instanced kit prop under Art (walls excluded: their colliders are
	# the four wall bodies).
	var result: Array[Node3D] = []
	var art := get_node_or_null(ART_PATH)
	if art != null:
		_collect_props(art, result)
	return result


func footprint_table() -> Dictionary:
	# Prop scene -> authored X/Z footprint. A room built from the same kit
	# (the Catacombs) extends the table with its own solid props.
	return PROP_FOOTPRINTS


func _collect_props(node: Node, into: Array[Node3D]) -> void:
	var table := footprint_table()
	for child in node.get_children():
		if child is Node3D and table.has(child.scene_file_path):
			into.append(child as Node3D)
			continue
		_collect_props(child, into)


func _art_prop(name_value: String) -> Node3D:
	var art := get_node_or_null(ART_PATH)
	if art == null:
		return null
	for prop in art_props():
		if String(prop.name) == name_value:
			return prop
	return null


func prop_footprint(prop: Node3D) -> Rect2:
	# The prop's X/Z footprint in room coordinates (quarter turns swap X/Z).
	var table := footprint_table()
	if prop == null or not table.has(prop.scene_file_path):
		return Rect2()
	var size: Vector2 = table[prop.scene_file_path]
	var placed := _transform_in_room(prop)
	var x_axis := placed.basis.x
	if absf(x_axis.z) > absf(x_axis.x):
		size = Vector2(size.y, size.x)
	return Rect2(Vector2(placed.origin.x, placed.origin.z) - size * 0.5, size)


func _same_rect(a: Rect2, b: Rect2) -> bool:
	return absf(a.position.x - b.position.x) <= TOLERANCE and absf(a.position.y - b.position.y) <= TOLERANCE \
		and absf(a.size.x - b.size.x) <= TOLERANCE and absf(a.size.y - b.size.y) <= TOLERANCE


func _expect(ok: bool, message: String, problems: PackedStringArray) -> void:
	if not ok:
		problems.append(message)


func _collider_box(body: StaticBody3D, problems: PackedStringArray, path: NodePath = NodePath()) -> AABB:
	# The body's single unrotated box in room coordinates; empty AABB (and a
	# problem) when the body does not follow the contract.
	if body == null:
		problems.append("missing StaticBody3D %s" % path)
		return AABB()
	if (body.collision_layer & WORLD_LAYER) == 0:
		problems.append("%s is not on world collision layer 1" % path)
	var shapes: Array[CollisionShape3D] = []
	for child in body.get_children():
		if child is CollisionShape3D:
			shapes.append(child as CollisionShape3D)
		elif child is CollisionPolygon3D:
			shapes.append(null)
	if shapes.size() != 1 or shapes[0] == null:
		problems.append("%s needs exactly one CollisionShape3D" % path)
		return AABB()
	var box_shape := shapes[0].shape as BoxShape3D
	if box_shape == null or shapes[0].disabled:
		problems.append("%s needs one enabled BoxShape3D" % path)
		return AABB()
	var placed := _transform_in_room(shapes[0])
	if not placed.basis.is_equal_approx(Basis.IDENTITY):
		problems.append("%s must not be rotated or scaled (resize its BoxShape3D instead)" % path)
		return AABB()
	return AABB(placed.origin - box_shape.size * 0.5, box_shape.size)


func _transform_in_room(node: Node3D) -> Transform3D:
	var result := node.transform
	var parent := node.get_parent()
	while parent != null and parent != self:
		var parent_3d := parent as Node3D
		if parent_3d != null:
			result = parent_3d.transform * result
		parent = parent.get_parent()
	return result


# ------------------------------------------------------ editor warnings --

func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	var definition: AreaDefinition = null
	if not area_definition_path.is_empty() and ResourceLoader.exists(area_definition_path):
		definition = ResourceLoader.load(area_definition_path) as AreaDefinition
	if definition == null:
		warnings.append("Cannot load area_definition_path '%s'." % area_definition_path)
		return warnings
	for problem in layout_problems(definition):
		warnings.append("PHYSICAL LAYOUT does not match %s: %s. The game refuses this area; change Physics, Art props, Markers and the AreaDefinition together." % [area_definition_path, problem])
	if not transform.is_equal_approx(Transform3D.IDENTITY):
		warnings.append("Keep the NecropolisArea root at the origin without rotation or scale; move child nodes instead.")
	return warnings


func _poll_editor_warnings(delta: float) -> void:
	_warning_poll += delta
	if _warning_poll < WARNING_POLL_SECONDS:
		return
	_warning_poll = 0.0
	var parts := PackedStringArray([str(transform)])
	for body in solid_bodies():
		parts.append("%s:%s" % [body.name, _transform_in_room(body)])
	for prop in art_props():
		parts.append("%s:%s" % [prop.name, _transform_in_room(prop)])
	var signature := "|".join(parts)
	if signature != _layout_signature:
		_layout_signature = signature
		update_configuration_warnings()
