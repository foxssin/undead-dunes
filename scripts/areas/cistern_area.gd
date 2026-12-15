@tool
extends "res://scripts/areas/area_visual.gd"

# ---------------------------------------------------------------------------
# THE SUNKEN CISTERN: the stored, editor-authored area visual scene
# scenes/areas/cistern_area.tscn. Nothing is built in code: every mesh,
# collider, light and material is a saved node or resource that an artist
# opens, edits and saves in the Godot editor like any other scene.
#
# LOCAL ORIGIN AUTHORING, ONE WORLD BINDING
# The scene is authored around its LOCAL ORIGIN: the room centre is (0, 0, 0)
# and the walkable floor surface is local y = 0. At runtime the
# AreaController calls bind_area() once, before the scene enters the tree;
# this script then moves the root ONCE to area_origin(definition) = (bounds
# centre X, floor_y, bounds centre Z), which is world (0, 0, -2400) for
# data/areas/cistern.tres. Opened on its own (editor, F6, a test sandbox) the
# room stays at the origin and needs no Player and no autoload.
#
# SCENE GROUPS
#   Lighting  CisternEnvironment (WorldEnvironment with the external
#             cistern_environment.tres), CisternLight, RiftGlow and the four
#             lamp lights
#   Art       COSMETIC ONLY, no collision: Floor (96 x 72 plane, external
#             cistern_stone_floor.tres with stone_floor.png and its UV scale),
#             Walls (cistern_wall.tscn instances, scale = visible size),
#             Columns (cistern_column.tscn / cistern_column_stump.tscn
#             instances), Water, ReturnStairs (cistern_stairs.tscn), Lamps
#   Physics   the walkable / solid contract on world collision layer 1:
#             Physics/Floor and Physics/Walls/{North,South,West,East}Wall,
#             one enabled BoxShape3D each
#   Markers   PortalMarker and ArrivalMarker: where the AreaController puts
#             the ONE return portal and the arriving player. Editor guides;
#             hidden at runtime because the real portal node belongs to the
#             AreaController
#
# PHYSICAL CONTRACT (validate_area / layout_problems)
# Physics and Markers are coupled to the AreaDefinition and are checked
# against the definition that is actually being loaded BEFORE the controller
# touches the current area. Any mismatch refuses the scene, so travel rolls
# back with the old area, player, music and models untouched. Nothing is
# clamped or corrected silently:
#   - the AreaDefinition is bounded
#   - the inner wall faces lie exactly on the bounds, relative to the local
#     origin (+-48 / +-36 for the shipped 96 x 72 room); each wall spans the
#     room side, is at least MIN_WALL_THICKNESS thick, reaches the floor and
#     is at least MIN_WALL_HEIGHT tall
#   - Physics/Floor has its top at local y 0 and reaches FLOOR_MARGIN under
#     the walls
#   - colliders are neither rotated nor scaled (resize the BoxShape3D)
#   - no other collision object exists anywhere in the scene (one floor, four
#     walls; cosmetic Art never adds physics)
#   - PortalMarker / ArrivalMarker match portal_point / arrival_point
# Art, Lighting and materials are free cosmetic edits and are never checked
# for refusal. In the editor the same checks (plus cosmetic hints) appear as
# configuration warnings on the CisternArea root.
#
# EDITOR WARNINGS AGAINST THE AUTHORED DEFINITION
# The warnings compare the room with the AreaDefinition exactly as it is
# stored in area_definition_path, reading only its exported fields.
# AreaDefinition is not a tool script, so none of its methods can run in the
# editor. The runtime sanitizes a loaded definition (finite numbers, a minimum
# room size, portal and arrival on the floor inside the walls); an authored
# value that this would change is reported as its own warning instead of
# being corrected here, because the room would then be compared with a
# different value at runtime.
#
# ANIMATION (runtime only, pausable)
# Nodes in the group WATER_GROUP shimmer (albedo alpha) and nodes in
# RIFT_GROUP breathe (emission energy). At _ready each animated surface gets
# a duplicate of ITS authored material that belongs to this scene instance
# only. The copy carries every authored value of its source (albedo colour,
# emission colour / energy / texture, ...), and the authored water colour and
# rift energy are cached: each frame writes the cached RGB with the moving
# alpha, and the cached energy plus the glow. The shared material resources
# and other scene instances are never changed, and the inspector values are
# the centre of the animation. The clock advances in _process, which
# inherits the arena's PAUSABLE mode.
#
# EDITOR SAFETY
# In the editor this script only reads the scene: it never duplicates or
# assigns materials, moves nodes, hides markers or writes files. A cheap
# poll refreshes the configuration warnings when the physical layout changes.
# It references no autoload (GameAudio, RunSession, GameProgress ...) and
# calls no method of a non-tool script.
# ---------------------------------------------------------------------------

const WATER_GROUP := &"cistern_water"
const RIFT_GROUP := &"cistern_rift_glow"
const MARKERS_PATH := NodePath("Markers")
const PORTAL_MARKER_PATH := NodePath("Markers/PortalMarker")
const ARRIVAL_MARKER_PATH := NodePath("Markers/ArrivalMarker")
const FLOOR_BODY_PATH := NodePath("Physics/Floor")
const NORTH_WALL_PATH := NodePath("Physics/Walls/NorthWall")
const SOUTH_WALL_PATH := NodePath("Physics/Walls/SouthWall")
const WEST_WALL_PATH := NodePath("Physics/Walls/WestWall")
const EAST_WALL_PATH := NodePath("Physics/Walls/EastWall")
const ART_FLOOR_PATH := NodePath("Art/Floor")
const RETURN_STAIRS_PATH := NodePath("Art/ReturnStairs")
# Collision layer 1 = world (floor, walls, scenery), like the desert tiles.
const WORLD_LAYER := 1
# Metres. Authored positions must match the definition this closely.
const TOLERANCE := 0.01
const MIN_WALL_THICKNESS := 1.0
const MIN_WALL_HEIGHT := 2.0
# The floor collider must reach at least this far beyond the inner faces.
const FLOOR_MARGIN := 2.0
# Cosmetic hint only: the return landmark should stand at the portal.
const STAIRS_HINT_DISTANCE := 0.5
const WARNING_POLL_SECONDS := 0.5
# The runtime sanitizer's rules, read as constants (no non-tool code runs):
# the smallest bounded room and the distance a fixed portal or arrival point
# keeps from the walls.
const MIN_ROOM_SIZE := AreaDefinition.MIN_BOUNDED_SIZE
const POINT_WALL_MARGIN := AreaBounds.DEFAULT_MARGIN

# The AreaDefinition the editor compares this scene with (configuration
# warnings only; at runtime the definition supplied by bind/validate is used).
@export_file("*.tres") var area_definition_path: String = "res://data/areas/cistern.tres"

@export_group("Animation")
# Water: alpha = authored alpha + amplitude * sin(time * speed).
@export_range(0.0, 1.0, 0.01) var water_alpha_amplitude: float = 0.08
@export_range(0.0, 10.0, 0.01) var water_shimmer_speed: float = 1.7
# Rift: energy = authored emission energy + amplitude * sin(time * speed).
@export_range(0.0, 8.0, 0.01) var rift_glow_amplitude: float = 0.5
@export_range(0.0, 10.0, 0.01) var rift_glow_speed: float = 2.3

# Diagnostics (validation; never read by gameplay).
var bind_count: int = 0
var bound_origin: Vector3 = Vector3.ZERO

var _origin_bound := false
var _water_materials: Array[BaseMaterial3D] = []
var _water_base_colors: PackedColorArray = PackedColorArray()
var _rift_materials: Array[BaseMaterial3D] = []
var _rift_base_energy: PackedFloat32Array = PackedFloat32Array()
var _clock: float = 0.0
var _warning_poll: float = 0.0
var _layout_signature: String = ""


func _ready() -> void:
	if Engine.is_editor_hint():
		# Editor: read-only; only the configuration-warning poll runs.
		set_process(true)
		return
	var markers := get_node_or_null(MARKERS_PATH) as Node3D
	if markers != null:
		markers.visible = false
	_prepare_animated_materials()
	set_process(not _water_materials.is_empty() or not _rift_materials.is_empty())


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		_poll_editor_warnings(delta)
		return
	_clock += delta
	_apply_animation()


# ------------------------------------------------------------- binding --

static func area_origin(definition: AreaDefinition) -> Vector3:
	# The world point that corresponds to the scene's local origin.
	var center := definition.bounds.get_center()
	return Vector3(center.x, definition.floor_y, center.y)


func _on_bound() -> void:
	bind_count += 1
	if area == null:
		return
	if _origin_bound:
		push_warning("CisternArea: bind_area() called again; the world origin stays at %s." % bound_origin)
		return
	_origin_bound = true
	bound_origin = area_origin(area)
	transform = Transform3D(Basis.IDENTITY, bound_origin)


func is_origin_bound() -> bool:
	return _origin_bound


# ---------------------------------------------------------- validation --

func validate_area(definition: AreaDefinition) -> String:
	# AreaController hook, called BEFORE bind_area() while the scene is still
	# outside the tree. "" = compatible; otherwise the developer-facing reason.
	return "; ".join(layout_problems(definition))


func layout_problems(definition: AreaDefinition) -> PackedStringArray:
	var problems := PackedStringArray()
	if definition == null:
		problems.append("no AreaDefinition was supplied")
		return problems
	if not definition.bounded or definition.bounds.size.x <= 0.0 or definition.bounds.size.y <= 0.0:
		problems.append("AreaDefinition '%s' is not a bounded room" % definition.id)
		return problems
	var world_origin := area_origin(definition)
	var room := Rect2(definition.bounds.position - Vector2(world_origin.x, world_origin.z), definition.bounds.size)
	_check_collision_objects(problems)
	_check_floor(room, problems)
	_check_walls(room, problems)
	_check_markers(definition, world_origin, problems)
	return problems


func _check_collision_objects(problems: PackedStringArray) -> void:
	# Exactly the five contract bodies may collide; anything else (a collider
	# inside an imported model, a second floor, a CSG or GridMap with
	# collision) would make the room's physics differ from its definition.
	var allowed: Array[Node] = []
	for path: NodePath in [FLOOR_BODY_PATH, NORTH_WALL_PATH, SOUTH_WALL_PATH, WEST_WALL_PATH, EAST_WALL_PATH]:
		var body := get_node_or_null(path)
		if body != null:
			allowed.append(body)
	var found: Array[Node] = []
	_collect_colliding(self, found)
	for node in found:
		if not allowed.has(node):
			problems.append("unexpected collision node %s (physics belongs only to Physics/Floor and Physics/Walls; Art stays cosmetic)" % get_path_to(node))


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
	var box := _collider_box(FLOOR_BODY_PATH, problems)
	if not box.has_volume():
		return
	if absf(box.end.y) > TOLERANCE:
		problems.append("Physics/Floor top is at local y %.2f; the walkable surface must be local y 0 (AreaDefinition.floor_y)" % box.end.y)
	var needed := room.grow(FLOOR_MARGIN)
	if box.position.x > needed.position.x + TOLERANCE or box.end.x < needed.end.x - TOLERANCE \
			or box.position.z > needed.position.y + TOLERANCE or box.end.z < needed.end.y - TOLERANCE:
		problems.append("Physics/Floor does not reach %.1f m beyond the room bounds %s (x %.2f..%.2f, z %.2f..%.2f)"
			% [FLOOR_MARGIN, room, box.position.x, box.end.x, box.position.z, box.end.z])


func _check_walls(room: Rect2, problems: PackedStringArray) -> void:
	var north := _collider_box(NORTH_WALL_PATH, problems)
	if north.has_volume():
		_expect_face(NORTH_WALL_PATH, "z", north.end.z, room.position.y, problems)
		_expect_span(NORTH_WALL_PATH, "x", north.position.x, north.end.x, room.position.x, room.end.x, problems)
		_expect_wall_body(NORTH_WALL_PATH, north, north.size.z, problems)
	var south := _collider_box(SOUTH_WALL_PATH, problems)
	if south.has_volume():
		_expect_face(SOUTH_WALL_PATH, "z", south.position.z, room.end.y, problems)
		_expect_span(SOUTH_WALL_PATH, "x", south.position.x, south.end.x, room.position.x, room.end.x, problems)
		_expect_wall_body(SOUTH_WALL_PATH, south, south.size.z, problems)
	var west := _collider_box(WEST_WALL_PATH, problems)
	if west.has_volume():
		_expect_face(WEST_WALL_PATH, "x", west.end.x, room.position.x, problems)
		_expect_span(WEST_WALL_PATH, "z", west.position.z, west.end.z, room.position.y, room.end.y, problems)
		_expect_wall_body(WEST_WALL_PATH, west, west.size.x, problems)
	var east := _collider_box(EAST_WALL_PATH, problems)
	if east.has_volume():
		_expect_face(EAST_WALL_PATH, "x", east.position.x, room.end.x, problems)
		_expect_span(EAST_WALL_PATH, "z", east.position.z, east.end.z, room.position.y, room.end.y, problems)
		_expect_wall_body(EAST_WALL_PATH, east, east.size.x, problems)


func _expect_face(path: NodePath, axis: String, actual: float, wanted: float, problems: PackedStringArray) -> void:
	if absf(actual - wanted) > TOLERANCE:
		problems.append("%s inner face is at local %s %.2f but the AreaDefinition bounds need %.2f" % [path, axis, actual, wanted])


func _expect_span(path: NodePath, axis: String, low: float, high: float, wanted_low: float, wanted_high: float,
		problems: PackedStringArray) -> void:
	if low > wanted_low + TOLERANCE or high < wanted_high - TOLERANCE:
		problems.append("%s covers local %s %.2f..%.2f but must span the whole room side %.2f..%.2f" % [path, axis, low, high, wanted_low, wanted_high])


func _expect_wall_body(path: NodePath, box: AABB, thickness: float, problems: PackedStringArray) -> void:
	if thickness < MIN_WALL_THICKNESS - TOLERANCE:
		problems.append("%s is %.2f m thick; walls need at least %.1f m" % [path, thickness, MIN_WALL_THICKNESS])
	if box.position.y > TOLERANCE or box.end.y < MIN_WALL_HEIGHT - TOLERANCE:
		problems.append("%s collision spans local y %.2f..%.2f; it must reach the floor (y 0) and be at least %.1f m tall"
			% [path, box.position.y, box.end.y, MIN_WALL_HEIGHT])


func _check_markers(definition: AreaDefinition, world_origin: Vector3, problems: PackedStringArray) -> void:
	if not definition.portal_fixed:
		problems.append("AreaDefinition '%s' has no fixed portal; this room places its return portal at Markers/PortalMarker" % definition.id)
	else:
		_expect_marker(PORTAL_MARKER_PATH, definition.portal_point - world_origin, "portal_point", problems)
	if not definition.has_arrival_point:
		problems.append("AreaDefinition '%s' has no arrival point; this room places arrivals at Markers/ArrivalMarker" % definition.id)
	else:
		_expect_marker(ARRIVAL_MARKER_PATH, definition.arrival_point - world_origin, "arrival_point", problems)


func _expect_marker(path: NodePath, wanted: Vector3, field: String, problems: PackedStringArray) -> void:
	var marker := get_node_or_null(path) as Node3D
	if marker == null:
		problems.append("missing marker %s" % path)
		return
	var at := _transform_in_room(marker).origin
	if absf(at.x - wanted.x) > TOLERANCE or absf(at.y - wanted.y) > TOLERANCE or absf(at.z - wanted.z) > TOLERANCE:
		problems.append("%s is at local %s but AreaDefinition.%s is local %s" % [path, at, field, wanted])


func _collider_box(path: NodePath, problems: PackedStringArray) -> AABB:
	# The body's single box in root-local coordinates; an empty AABB (and a
	# problem) when the body does not follow the contract.
	var body := get_node_or_null(path) as StaticBody3D
	if body == null:
		problems.append("missing StaticBody3D %s" % path)
		return AABB()
	if (body.collision_layer & WORLD_LAYER) == 0:
		problems.append("%s is not on world collision layer 1" % path)
	var shapes: Array[CollisionShape3D] = []
	var other_shapes := 0
	for child in body.get_children():
		if child is CollisionShape3D:
			shapes.append(child as CollisionShape3D)
		elif child is CollisionPolygon3D:
			other_shapes += 1
	if shapes.size() != 1 or other_shapes > 0:
		problems.append("%s needs exactly one CollisionShape3D (found %d shapes, %d polygons)" % [path, shapes.size(), other_shapes])
		return AABB()
	var shape_node := shapes[0]
	var box_shape := shape_node.shape as BoxShape3D
	if box_shape == null or shape_node.disabled:
		problems.append("%s needs one enabled BoxShape3D" % path)
		return AABB()
	var placed := _transform_in_room(shape_node)
	if not placed.basis.is_equal_approx(Basis.IDENTITY):
		problems.append("%s must not be rotated or scaled (resize its BoxShape3D instead)" % path)
		return AABB()
	return AABB(placed.origin - box_shape.size * 0.5, box_shape.size)


func _transform_in_room(node: Node3D) -> Transform3D:
	# The node's transform relative to this root, valid outside the tree.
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
	var definition := _reference_definition()
	if definition == null:
		warnings.append("Cannot load area_definition_path '%s', so the physical layout cannot be compared with its AreaDefinition." % area_definition_path)
	else:
		warnings.append_array(definition_warnings(definition))
	if not transform.is_equal_approx(Transform3D.IDENTITY):
		warnings.append("Keep the CisternArea root at the origin without rotation or scale: at runtime it is placed at the AreaDefinition world centre. Move child nodes instead.")
	warnings.append_array(_cosmetic_hints())
	return warnings


func _cosmetic_hints() -> PackedStringArray:
	# Cosmetic only: these never refuse the room.
	var hints := PackedStringArray()
	var floor_art := get_node_or_null(ART_FLOOR_PATH) as Node3D
	if floor_art != null and absf(_transform_in_room(floor_art).origin.y) > TOLERANCE:
		hints.append("Art/Floor is not at local y 0, so the visible floor no longer matches the walkable surface (cosmetic).")
	var stairs := get_node_or_null(RETURN_STAIRS_PATH) as Node3D
	var marker := get_node_or_null(PORTAL_MARKER_PATH) as Node3D
	if stairs != null and marker != null:
		var stairs_at := _transform_in_room(stairs).origin
		var marker_at := _transform_in_room(marker).origin
		if Vector2(stairs_at.x - marker_at.x, stairs_at.z - marker_at.z).length() > STAIRS_HINT_DISTANCE:
			hints.append("Art/ReturnStairs no longer stands at Markers/PortalMarker; the return landmark will not frame the portal (cosmetic).")
	return hints


func definition_warnings(definition: AreaDefinition) -> PackedStringArray:
	# Configuration warnings for the AUTHORED definition: first every value the
	# runtime would correct, then every physical mismatch between this room and
	# the authored values. Reads exported fields only (editor safe).
	var warnings := PackedStringArray()
	for problem in authoring_problems(definition):
		warnings.append(("AREA DEFINITION %s: %s. The game corrects this value when it loads the definition, so the room "
			+ "would be compared with a different value and may be refused; fix the AreaDefinition, and move the Physics "
			+ "colliders and Markers with it.") % [area_definition_path, problem])
	if definition != null and not _authored_numbers_finite(definition):
		return warnings
	for problem in layout_problems(definition):
		warnings.append(("PHYSICAL LAYOUT does not match %s: %s. The game refuses this room and travel rolls back. "
			+ "Physics colliders, Markers and the AreaDefinition (bounds, floor_y, portal_point, arrival_point) "
			+ "must be changed together; Art, Lighting and materials are free to edit.") % [area_definition_path, problem])
	return warnings


func authoring_problems(definition: AreaDefinition) -> PackedStringArray:
	# Authored values the runtime sanitizer would change, reported as they are
	# stored (never clamped here). Exported fields and constants only.
	var problems := PackedStringArray()
	if definition == null:
		return problems
	if not is_finite(definition.floor_y):
		problems.append("floor_y %s is not a finite number" % definition.floor_y)
	var rect := definition.bounds
	if not _rect_finite(rect):
		problems.append("bounds %s are not finite numbers" % rect)
		return problems
	if definition.bounded and rect.size.x > 0.0 and rect.size.y > 0.0 \
			and (rect.size.x < MIN_ROOM_SIZE - TOLERANCE or rect.size.y < MIN_ROOM_SIZE - TOLERANCE):
		problems.append("bounds %s are smaller than the minimum room of %.0f x %.0f m" % [rect, MIN_ROOM_SIZE, MIN_ROOM_SIZE])
	if definition.portal_fixed:
		_expect_authored_point(definition, definition.portal_point, "portal_point", problems)
	if definition.has_arrival_point:
		_expect_authored_point(definition, definition.arrival_point, "arrival_point", problems)
	return problems


func _expect_authored_point(definition: AreaDefinition, point: Vector3, field: String, problems: PackedStringArray) -> void:
	if not point.is_finite():
		problems.append("%s %s is not finite" % [field, point])
		return
	if is_finite(definition.floor_y) and absf(point.y - definition.floor_y) > TOLERANCE:
		problems.append("%s %s is not on floor_y %.2f" % [field, point, definition.floor_y])
	var rect := definition.bounds
	if not definition.bounded or rect.size.x < POINT_WALL_MARGIN * 2.0 or rect.size.y < POINT_WALL_MARGIN * 2.0:
		return
	var inner := rect.grow(-POINT_WALL_MARGIN)
	if point.x < inner.position.x - TOLERANCE or point.x > inner.end.x + TOLERANCE \
			or point.z < inner.position.y - TOLERANCE or point.z > inner.end.y + TOLERANCE:
		problems.append("%s %s is not at least %.1f m inside the bounds %s" % [field, point, POINT_WALL_MARGIN, rect])


func _authored_numbers_finite(definition: AreaDefinition) -> bool:
	# The physical comparison is meaningless with NaN / INF values; those are
	# already reported by authoring_problems().
	if not is_finite(definition.floor_y) or not _rect_finite(definition.bounds):
		return false
	if definition.portal_fixed and not definition.portal_point.is_finite():
		return false
	return not (definition.has_arrival_point and not definition.arrival_point.is_finite())


func _rect_finite(rect: Rect2) -> bool:
	return is_finite(rect.position.x) and is_finite(rect.position.y) and is_finite(rect.size.x) and is_finite(rect.size.y)


func _reference_definition() -> AreaDefinition:
	# The authored resource itself, never a runtime copy: its methods are not
	# available in the editor, and the warnings must show authored values.
	if area_definition_path.is_empty() or not ResourceLoader.exists(area_definition_path):
		return null
	return ResourceLoader.load(area_definition_path) as AreaDefinition


func _poll_editor_warnings(delta: float) -> void:
	# Read-only: refreshes the warning icon when the physical layout changed.
	_warning_poll += delta
	if _warning_poll < WARNING_POLL_SECONDS:
		return
	_warning_poll = 0.0
	var signature := layout_signature()
	if signature != _layout_signature:
		_layout_signature = signature
		update_configuration_warnings()


func layout_signature() -> String:
	# A cheap fingerprint of everything the physical checks read.
	var parts := PackedStringArray([str(transform)])
	var found: Array[Node] = []
	_collect_colliding(self, found)
	parts.append(str(found.size()))
	for path: NodePath in [FLOOR_BODY_PATH, NORTH_WALL_PATH, SOUTH_WALL_PATH, WEST_WALL_PATH, EAST_WALL_PATH,
			PORTAL_MARKER_PATH, ARRIVAL_MARKER_PATH, ART_FLOOR_PATH, RETURN_STAIRS_PATH]:
		var node := get_node_or_null(path) as Node3D
		if node == null:
			parts.append("%s:-" % path)
			continue
		parts.append("%s:%s" % [path, _transform_in_room(node)])
		for child in node.get_children():
			var shape_node := child as CollisionShape3D
			if shape_node != null:
				var box_shape := shape_node.shape as BoxShape3D
				parts.append("%s:%s:%s" % [shape_node.transform, box_shape.size if box_shape != null else Vector3.ZERO, shape_node.disabled])
	return "|".join(parts)


# ----------------------------------------------------------- animation --

func _prepare_animated_materials() -> void:
	# Runtime only. One duplicate per authored material and scene instance.
	var copies: Dictionary = {}
	var water_nodes: Array[GeometryInstance3D] = []
	_collect_group(self, WATER_GROUP, water_nodes)
	for node in water_nodes:
		for material in _instance_materials(node, copies):
			if not _water_materials.has(material):
				_water_materials.append(material)
				_water_base_colors.append(material.albedo_color)
	var rift_nodes: Array[GeometryInstance3D] = []
	_collect_group(self, RIFT_GROUP, rift_nodes)
	for node in rift_nodes:
		for material in _instance_materials(node, copies):
			if not _rift_materials.has(material):
				_rift_materials.append(material)
				_rift_base_energy.append(material.emission_energy_multiplier)


func _collect_group(node: Node, group: StringName, into: Array[GeometryInstance3D]) -> void:
	# A grouped node animates itself, or (a grouped prefab root) its meshes.
	for child in node.get_children():
		if child.is_in_group(group):
			_collect_geometry(child, into)
		else:
			_collect_group(child, group, into)


func _collect_geometry(node: Node, into: Array[GeometryInstance3D]) -> void:
	if node is GeometryInstance3D:
		into.append(node as GeometryInstance3D)
	for child in node.get_children():
		_collect_geometry(child, into)


func _instance_materials(node: GeometryInstance3D, copies: Dictionary) -> Array[BaseMaterial3D]:
	var result: Array[BaseMaterial3D] = []
	if node.material_override != null:
		var override_copy := _instance_copy(node.material_override, copies)
		if override_copy != null:
			node.material_override = override_copy
			result.append(override_copy)
		return result
	var mesh_node := node as MeshInstance3D
	if mesh_node == null or mesh_node.mesh == null:
		return result
	for surface in range(mesh_node.mesh.get_surface_count()):
		var surface_copy := _instance_copy(mesh_node.get_active_material(surface), copies)
		if surface_copy != null:
			mesh_node.set_surface_override_material(surface, surface_copy)
			result.append(surface_copy)
	return result


func _instance_copy(source: Material, copies: Dictionary) -> BaseMaterial3D:
	var authored := source as BaseMaterial3D
	if authored == null:
		return null
	if copies.has(authored):
		return copies[authored] as BaseMaterial3D
	var copy := authored.duplicate() as BaseMaterial3D
	_carry_authored_values(authored, copy)
	copies[authored] = copy
	return copy


func _carry_authored_values(authored: BaseMaterial3D, copy: BaseMaterial3D) -> void:
	# Resource.duplicate() copies only the properties that are flagged for
	# storage at that moment. This pass compares every listed property of the
	# authored material with the copy and sets each value the copy does not
	# hold, so the instance material equals its authored source (albedo,
	# emission colour / energy / texture, ...) before the animation moves alpha
	# or energy. Resource identity (path, name, scene id) stays the copy's own.
	var skipped: int = PROPERTY_USAGE_CATEGORY | PROPERTY_USAGE_GROUP | PROPERTY_USAGE_SUBGROUP
	for property: Dictionary in authored.get_property_list():
		if (int(property.get("usage", 0)) & skipped) != 0:
			continue
		var property_name := String(property.get("name", ""))
		if property_name.is_empty() or property_name.begins_with("resource_") or property_name == "script":
			continue
		var value: Variant = authored.get(property_name)
		var current: Variant = copy.get(property_name)
		if typeof(current) != typeof(value) or current != value:
			copy.set(property_name, value)


func _apply_animation() -> void:
	var shimmer := water_alpha_amplitude * sin(_clock * water_shimmer_speed)
	for index in range(_water_materials.size()):
		# The cached authored RGB with the moving alpha: the colour cannot drift.
		var authored := _water_base_colors[index]
		_water_materials[index].albedo_color = Color(authored, clampf(authored.a + shimmer, 0.0, 1.0))
	var glow := rift_glow_amplitude * sin(_clock * rift_glow_speed)
	for index in range(_rift_materials.size()):
		_rift_materials[index].emission_energy_multiplier = maxf(0.0, _rift_base_energy[index] + glow)


func get_animation_clock() -> float:
	return _clock
