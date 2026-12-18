extends SceneTree

# ---------------------------------------------------------------------------
# Cistern authoring regression: the stored, editor-authored Sunken Cistern
# (scenes/areas/cistern_area.tscn, scripts/areas/cistern_area.gd) and its
# validation / binding contract with the AreaController.
#
# Sections (every expected number is written out here independently of the
# production scene, from the shipped room's documented values):
#   stored     persisted SceneState: named groups, prefab instances, external
#              material references; an instance BEFORE _ready already holds
#              the whole room and _ready adds, renames or moves nothing
#   texture    the stored floor texture is the 32 x 32 stone tile texel for
#              texel (independent regeneration), no mipmaps, not
#              VRAM-compressed; the floor material keeps UV (24, 18, 1),
#              nearest-with-mipmaps filtering and roughness 0.9
#   fidelity   default physical and cosmetic layout: floor collider
#              104 x 0.4 x 80, walls 2 m thick / 4 m collision, inner faces
#              +-48 / +-36, visible heights 4 / 0.6 / 2.4, columns (12 m
#              spacing, every third a stump, no collision), water, stairs,
#              lamps, lights, environment, portal / arrival markers
#   binding    local-origin authoring bound ONCE to world (0, 0, -2400)
#              before tree entry; markers land on the definition's portal
#              and arrival; a moved definition moves the room
#   refusal    mismatched definitions and broken physics are refused with a
#              reason; cosmetic edits are accepted; the AreaController
#              returns null before any change
#   warnings   editor-safe preview (tool script, no autoload names, no file
#              writes, no call into the non-tool AreaDefinition), configuration
#              warnings for coupled physical edits and none for cosmetic
#              edits, compared with the authored (unsanitized) definition whose
#              invalid values are reported, not clamped; the editor poll
#              mutates nothing
#   instances  three instances: per-instance animated material duplicates
#              that keep the authored albedo RGB on every frame and the
#              authored emission and other properties (compared one by one),
#              shared resources untouched, artist tuning preserved
#   pause      the animation clock freezes with the tree
#   physics    real ray casts, point queries and a CharacterBody3D against
#              floor and walls; columns, stairs, lamps and water never collide
#   artist     floor material and column prefab / model replacements survive
#              pack / save / reload and the real controller + bind + _ready
#   travel     real arena: travel down places the room, portal and player
#              once; return travel frees it
#   rollback   real arena: a mismatched definition is refused before the
#              surface is touched (visual, player, music, enemies, model)
#   freeze     gameplay numbers and rewards unchanged
#   teardown   leases released, generated files removed, user files intact
#
# Run (from the project root, after a fresh editor import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/cistern_authoring.gd
# Prints "SECTION <name>" markers, "SECTION <name> checks=N" totals, then
# "CISTERN AUTHORING checks=N failures=M sections=K/K"; exits 1 on failure.
# The refusal, rollback and double-bind cases print the expected
# "AreaController: scene ... refused" and "bind_area() called again" warnings.
# ---------------------------------------------------------------------------

const CisternScript := preload("res://scripts/areas/cistern_area.gd")
const CISTERN_SCENE := "res://scenes/areas/cistern_area.tscn"
const CISTERN_SCRIPT := "res://scripts/areas/cistern_area.gd"
const CISTERN_DEFINITION := "res://data/areas/cistern.tres"
const COLUMN_SCENE := "res://scenes/areas/cistern/cistern_column.tscn"
const STUMP_SCENE := "res://scenes/areas/cistern/cistern_column_stump.tscn"
const WALL_SCENE := "res://scenes/areas/cistern/cistern_wall.tscn"
const STAIRS_SCENE := "res://scenes/areas/cistern/cistern_stairs.tscn"
const FLOOR_MATERIAL := "res://assets/environments/cistern/cistern_stone_floor.tres"
const FLOOR_TEXTURE := "res://assets/environments/cistern/stone_floor.png"
const WALL_MATERIAL := "res://assets/environments/cistern/cistern_wall.tres"
const COLUMN_MATERIAL := "res://assets/environments/cistern/cistern_column.tres"
const WATER_MATERIAL := "res://assets/environments/cistern/cistern_water.tres"
const STAIRS_MATERIAL := "res://assets/environments/cistern/cistern_stairs.tres"
const RIFT_MATERIAL := "res://assets/environments/cistern/cistern_rift.tres"
const LAMP_MATERIAL := "res://assets/environments/cistern/cistern_lamp.tres"
const ENVIRONMENT := "res://assets/environments/cistern/cistern_environment.tres"
const AREA_CONTROLLER_SCRIPT := "res://scripts/areas/area_controller.gd"
const PORTAL_SCRIPT := "res://scripts/areas/quicksand_portal.gd"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const OUTPUT_FOLDER := "res://tests/output/cistern_authoring"
const EDITED_SCENE := "res://tests/output/cistern_authoring/edited_cistern.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const AUTOLOAD_NAMES := ["GameAudio", "RunSession", "GameProgress", "GameInput", "GameLocale"]
const EDITOR_SCRIPTS := ["res://scripts/areas/cistern_area.gd", "res://scripts/areas/area_visual.gd",
	"res://scripts/definitions/area_definition.gd", "res://scripts/areas/area_bounds.gd"]
# The shipped room (data/areas/cistern.tres), written out independently.
const WORLD_CENTER := Vector3(0.0, 0.0, -2400.0)
const WORLD_BOUNDS := Rect2(-48.0, -2436.0, 96.0, 72.0)
const WORLD_PORTAL := Vector3(0.0, 0.0, -2426.0)
const WORLD_ARRIVAL := Vector3(0.0, 0.0, -2394.0)
const LOCAL_PORTAL := Vector3(0.0, 0.0, -26.0)
const LOCAL_ARRIVAL := Vector3(0.0, 0.0, 6.0)
const ARRIVAL_HEIGHT := 0.05
# The original generated stone tile.
const STONE_COLOR := Color(0.24, 0.42, 0.46)
const STONE_LINE_COLOR := Color(0.13, 0.25, 0.29)
const STONE_SIZE := 32
const STONE_HALF := 16
# Arena.flow_state contract: 0 = PLAYING.
const FLOW_PLAYING := 0
const EPSILON := 0.001
const SECTION_MINIMUMS := {
	"stored": 52, "texture": 12, "fidelity": 120, "binding": 20, "refusal": 26, "warnings": 24,
	"instances": 16, "pause": 6, "physics": 21, "artist": 24, "travel": 22, "rollback": 17,
	"freeze": 14, "teardown": 6,
}

var checks := 0
var failures := 0
var section := ""
var section_checks: Dictionary = {}
var holder: Node3D
var gi: Node
var gl: Node
var ga: Node
var gp: Node


func check(value: bool, label: String) -> void:
	checks += 1
	section_checks[section] = int(section_checks.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL [", section, "]: ", label)


func begin(section_name: String) -> void:
	section = section_name
	section_checks[section] = int(section_checks.get(section, 0))
	print("SECTION ", section_name)


func frames(count: int = 3) -> void:
	for _index in range(count):
		await process_frame


func physics(count: int = 3) -> void:
	for _index in range(count):
		await physics_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	var stamps := _file_stamps()
	var leases_before: int = ga.debug_persistence_leases
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	holder = Node3D.new()
	holder.name = "CisternAuthoringSandbox"
	root.add_child(holder)
	await _test_stored()
	_test_texture()
	_test_fidelity()
	await _test_binding()
	_test_refusal()
	await _test_warnings()
	await _test_instances_and_pause()
	await _test_physics()
	await _test_artist()
	holder.queue_free()
	await frames(3)
	await _test_travel()
	await _test_rollback()
	_test_freeze()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	begin("teardown")
	check(not is_instance_valid(holder), "the sandbox and every bare instance were freed")
	check(not FileAccess.file_exists(EDITED_SCENE), "the saved artist fixture was deleted")
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	check(int(ga.debug_persistence_leases) == leases_before, "the audio persistence lease is released")
	var shared_water := load(WATER_MATERIAL) as StandardMaterial3D
	check(is_equal_approx(shared_water.albedo_color.a, 0.5) and is_equal_approx(shared_water.emission_energy_multiplier, 0.4),
		"the shared water material still holds its authored values after every run")
	var shared_rift := load(RIFT_MATERIAL) as StandardMaterial3D
	check(is_equal_approx(shared_rift.emission_energy_multiplier, 1.6), "the shared rift material still holds its authored energy")
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for section_name: String in SECTION_MINIMUMS.keys():
		var count := int(section_checks.get(section_name, 0))
		print("SECTION ", section_name, " checks=", count)
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE ", section_name, " (", count, " < ", SECTION_MINIMUMS[section_name], ")")
		else:
			complete += 1
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	print("CISTERN AUTHORING checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------------ helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		if not FileAccess.file_exists(path):
			result[path] = "absent"
			continue
		var context := HashingContext.new()
		context.start(HashingContext.HASH_SHA256)
		context.update(FileAccess.get_file_as_bytes(path))
		result[path] = context.finish().hex_encode()
	return result


func fresh_cistern() -> Node3D:
	return (load(CISTERN_SCENE) as PackedScene).instantiate() as Node3D


func cistern_definition() -> AreaDefinition:
	return (load(CISTERN_DEFINITION) as AreaDefinition).sanitized()


func near(a: Vector3, b: Vector3, tolerance: float = EPSILON) -> bool:
	return absf(a.x - b.x) <= tolerance and absf(a.y - b.y) <= tolerance and absf(a.z - b.z) <= tolerance


func near_color(a: Color, b: Color, tolerance: float = EPSILON) -> bool:
	return absf(a.r - b.r) <= tolerance and absf(a.g - b.g) <= tolerance and absf(a.b - b.b) <= tolerance \
		and absf(a.a - b.a) <= tolerance


func near_rgb(a: Color, b: Color, tolerance: float = EPSILON) -> bool:
	# Red, green and blue only; the alpha is compared separately.
	return absf(a.r - b.r) <= tolerance and absf(a.g - b.g) <= tolerance and absf(a.b - b.b) <= tolerance


func material_differences(authored: Material, copy: Material, animated: Array) -> PackedStringArray:
	# Every listed property of `authored` whose value the copy does not hold,
	# except section headers, resource identity and the `animated` names.
	var differing := PackedStringArray()
	var headers: int = PROPERTY_USAGE_CATEGORY | PROPERTY_USAGE_GROUP | PROPERTY_USAGE_SUBGROUP
	for property: Dictionary in authored.get_property_list():
		if (int(property.get("usage", 0)) & headers) != 0:
			continue
		var property_name := String(property.get("name", ""))
		if property_name.is_empty() or animated.has(property_name) or property_name.begins_with("resource_") or property_name == "script":
			continue
		var value: Variant = authored.get(property_name)
		var other: Variant = copy.get(property_name)
		if typeof(value) != typeof(other) or value != other:
			differing.append("%s (%s vs %s)" % [property_name, value, other])
	return differing


func has_warning(warnings: PackedStringArray, kind: String, detail: String) -> bool:
	for warning in warnings:
		if warning.contains(kind) and warning.contains(detail):
			return true
	return false


func in_room(room_root: Node3D, node: Node3D) -> Transform3D:
	# Independent of the production helper: chain local transforms upwards.
	var result := node.transform
	var parent_node := node.get_parent()
	while parent_node != null and parent_node != room_root:
		if parent_node is Node3D:
			result = (parent_node as Node3D).transform * result
		parent_node = parent_node.get_parent()
	return result


func box_of(room_root: Node3D, body_path: String) -> AABB:
	var shape_node := room_root.get_node(body_path + "/Shape") as CollisionShape3D
	var box := shape_node.shape as BoxShape3D
	var center := in_room(room_root, shape_node).origin
	return AABB(center - box.size * 0.5, box.size)


func collision_nodes(node: Node, into: Array[Node]) -> void:
	for child in node.get_children():
		if child is CollisionObject3D or child is CollisionShape3D:
			into.append(child)
		collision_nodes(child, into)


func descendants(node: Node, into: Array[Node]) -> void:
	for child in node.get_children():
		into.append(child)
		descendants(child, into)


func scene_fingerprint(node: Node) -> String:
	# path | transform | visible | material of every descendant.
	var nodes: Array[Node] = []
	descendants(node, nodes)
	var parts := PackedStringArray()
	for item in nodes:
		var line := str(node.get_path_to(item))
		if item is Node3D:
			line += "|%s|%s" % [(item as Node3D).transform, (item as Node3D).visible]
		if item is GeometryInstance3D:
			line += "|%s" % (item as GeometryInstance3D).material_override
		parts.append(line)
	return "\n".join(parts)


func code_only(source: String) -> String:
	# Source without comments (these files have no '#' inside strings).
	var lines := PackedStringArray()
	for line in source.split("\n"):
		lines.append(line.get_slice("#", 0))
	return "\n".join(lines)


func new_controller() -> Node3D:
	return (load(AREA_CONTROLLER_SCRIPT) as GDScript).new() as Node3D


func mesh_of(node: Node) -> MeshInstance3D:
	return node.get_node("Mesh") as MeshInstance3D


func ray(from: Vector3, to: Vector3) -> Dictionary:
	var space := root.get_world_3d().direct_space_state
	return space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1))


func point_hits(at: Vector3) -> Array[Dictionary]:
	var query := PhysicsPointQueryParameters3D.new()
	query.position = at
	query.collision_mask = 1
	return root.get_world_3d().direct_space_state.intersect_point(query, 8)


static func baseline_stone_image() -> Image:
	# The original 32 x 32 generator: four slabs, dark mortar, speckle.
	var image := Image.create_empty(STONE_SIZE, STONE_SIZE, false, Image.FORMAT_RGB8)
	for y in range(STONE_SIZE):
		for x in range(STONE_SIZE):
			var mortar := x % STONE_HALF == 0 or y % STONE_HALF == 0
			var tone := STONE_LINE_COLOR if mortar else STONE_COLOR
			if not mortar:
				var speckle := float((x * 37 + y * 91 + (x * y) % 13) % 17) / 17.0
				tone = tone.darkened(0.12 * speckle)
			image.set_pixel(x, y, tone)
	return image


# ------------------------------------------------------------------ stored --

func _test_stored() -> void:
	begin("stored")
	var packed := load(CISTERN_SCENE) as PackedScene
	check(packed != null, "the Cistern scene loads as a PackedScene")
	var state := packed.get_state()
	var index_of := {}
	for index in range(state.get_node_count()):
		var text := str(state.get_node_path(index))
		if text.begins_with("./"):
			text = text.substr(2)
		index_of[text] = index
	for path: String in [".", "Lighting", "Lighting/CisternEnvironment", "Lighting/CisternLight", "Lighting/RiftGlow",
			"Lighting/LampLightNorthWest", "Lighting/LampLightNorthEast", "Lighting/LampLightSouthWest",
			"Lighting/LampLightSouthEast", "Art", "Art/Floor", "Art/Walls", "Art/Columns", "Art/Water", "Art/ReturnStairs",
			"Art/Lamps", "Physics", "Physics/Floor", "Physics/Floor/Shape", "Physics/Walls", "Physics/Walls/NorthWall",
			"Physics/Walls/SouthWall", "Physics/Walls/WestWall", "Physics/Walls/EastWall", "Markers",
			"Markers/PortalMarker", "Markers/ArrivalMarker"]:
		check(index_of.has(path), "the stored scene has %s" % path)
	var instance_paths := {}
	for path: String in index_of.keys():
		var instance := state.get_node_instance(int(index_of[path]))
		if instance != null:
			instance_paths[path] = instance.resource_path
	var columns := 0
	var stumps := 0
	for path: String in instance_paths.keys():
		if path.begins_with("Art/Columns/"):
			if String(instance_paths[path]) == COLUMN_SCENE:
				columns += 1
			elif String(instance_paths[path]) == STUMP_SCENE:
				stumps += 1
	check(columns == 7 and stumps == 3, "ten stored column prefab instances: 7 columns and 3 stumps (%d / %d)" % [columns, stumps])
	for wall: String in ["NorthWall", "SouthWall", "WestWall", "EastWall"]:
		check(String(instance_paths.get("Art/Walls/" + wall, "")) == WALL_SCENE, "Art/Walls/%s is a stored wall prefab instance" % wall)
	check(String(instance_paths.get("Art/ReturnStairs", "")) == STAIRS_SCENE, "the return stairs are a stored prefab instance")
	check(instance_paths.size() == 15, "exactly 15 prefab instances are stored (%d)" % instance_paths.size())
	var art_types_ok := true
	for path: String in index_of.keys():
		if path.begins_with("Art"):
			var type_name := String(state.get_node_type(int(index_of[path])))
			if type_name in ["StaticBody3D", "RigidBody3D", "CharacterBody3D", "AnimatableBody3D", "Area3D", "CollisionShape3D"]:
				art_types_ok = false
	check(art_types_ok, "no collision node type is stored under Art")
	var floor_index := int(index_of.get("Art/Floor", -1))
	var stored_material: Variant = null
	var stored_mesh: Variant = null
	if floor_index >= 0:
		for property in range(state.get_node_property_count(floor_index)):
			if state.get_node_property_name(floor_index, property) == &"material_override":
				stored_material = state.get_node_property_value(floor_index, property)
			elif state.get_node_property_name(floor_index, property) == &"mesh":
				stored_mesh = state.get_node_property_value(floor_index, property)
	check(stored_material is StandardMaterial3D and (stored_material as Resource).resource_path == FLOOR_MATERIAL,
		"Art/Floor stores a reference to the external floor material")
	check(stored_mesh is PlaneMesh and (stored_mesh as PlaneMesh).size == Vector2(96.0, 72.0), "Art/Floor stores the 96 x 72 plane")
	# An instance BEFORE _ready already holds the complete room.
	var cistern := fresh_cistern()
	check(cistern != null and cistern.get_script() == load(CISTERN_SCRIPT), "the root uses scripts/areas/cistern_area.gd")
	check(not cistern.is_inside_tree() and cistern.transform == Transform3D.IDENTITY, "the root is authored at the local origin")
	var before: Array[Node] = []
	descendants(cistern, before)
	check(before.size() >= 70, "the room's nodes exist before _ready (%d)" % before.size())
	for path: String in ["Lighting", "Art", "Physics", "Markers"]:
		check(cistern.get_node_or_null(path) != null, "%s exists before _ready" % path)
	var floor_art := cistern.get_node("Art/Floor") as MeshInstance3D
	var authored_floor := floor_art.material_override
	check(authored_floor == load(FLOOR_MATERIAL), "before _ready the floor uses the shared external material")
	var pool := cistern.get_node("Art/Water/PoolWest") as MeshInstance3D
	check(pool.material_override == load(WATER_MATERIAL), "before _ready the water uses the shared external material")
	var environment_node := cistern.get_node("Lighting/CisternEnvironment") as WorldEnvironment
	check(environment_node.environment == load(ENVIRONMENT), "the WorldEnvironment uses the external environment resource")
	for path: String in ["Art/Columns/ColumnWest1", "Art/Walls/NorthWall", "Art/ReturnStairs"]:
		check(cistern.get_node(path).scene_file_path != "", "%s is a live prefab instance" % path)
	var names_before := PackedStringArray()
	for node in before:
		names_before.append(str(cistern.get_path_to(node)))
	var lines_before := scene_fingerprint(cistern).split("\n")
	holder.add_child(cistern)
	await frames(2)
	var after: Array[Node] = []
	descendants(cistern, after)
	var names_after := PackedStringArray()
	for node in after:
		names_after.append(str(cistern.get_path_to(node)))
	check(names_after == names_before, "_ready adds, removes or renames no node (no duplicated artist geometry)")
	check(floor_art.material_override == authored_floor, "_ready keeps the authored floor material (same resource)")
	var lines_after := scene_fingerprint(cistern).split("\n")
	var moved := 0
	for line_index in range(mini(lines_before.size(), lines_after.size())):
		if lines_before[line_index].get_slice("|", 1) != lines_after[line_index].get_slice("|", 1):
			moved += 1
	check(moved == 0 and lines_before.size() == lines_after.size(), "_ready changes no authored transform (%d changed)" % moved)
	check(not (cistern.get_node("Markers") as Node3D).visible, "the editor markers are hidden at runtime")
	check(pool.material_override != load(WATER_MATERIAL), "animated water now uses this instance's own duplicate")
	cistern.queue_free()
	await frames(2)


# ----------------------------------------------------------------- texture --

func _test_texture() -> void:
	begin("texture")
	var texture := load(FLOOR_TEXTURE) as Texture2D
	check(texture != null, "the stored floor texture loads")
	if texture == null:
		return
	check(texture.get_width() == STONE_SIZE and texture.get_height() == STONE_SIZE, "the floor texture is 32 x 32")
	var image := texture.get_image()
	check(image != null and not image.has_mipmaps(), "the floor texture has no mipmaps, like the generated original")
	check(image != null and not image.is_compressed(), "the floor texture is stored losslessly (no VRAM compression)")
	var expected := baseline_stone_image()
	var mismatches := 0
	var colours := {}
	for y in range(STONE_SIZE):
		for x in range(STONE_SIZE):
			var actual := image.get_pixel(x, y).to_rgba32()
			colours[actual] = true
			if actual != expected.get_pixel(x, y).to_rgba32():
				mismatches += 1
	check(mismatches == 0, "every texel equals the original generated stone tile (%d differ)" % mismatches)
	check(colours.size() > 2, "the speckled slabs are preserved (%d colours)" % colours.size())
	var material := load(FLOOR_MATERIAL) as StandardMaterial3D
	check(material != null and material.albedo_texture == texture, "the floor material references the stored texture")
	check(material.uv1_scale == Vector3(24.0, 18.0, 1.0), "the floor UV scale is (24, 18, 1): one tile per 4 m")
	check(material.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS, "nearest-with-mipmaps filtering")
	check(is_equal_approx(material.roughness, 0.9), "floor roughness 0.9")
	check(material.albedo_color == Color(1, 1, 1, 1), "the floor albedo is untinted white")
	check(material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED, "the floor is opaque")


# ---------------------------------------------------------------- fidelity --

func _test_fidelity() -> void:
	begin("fidelity")
	var cistern := fresh_cistern()
	# Floor collider: covers room + wall footprint, top at local y 0.
	var floor_body := cistern.get_node("Physics/Floor") as StaticBody3D
	var floor_shape := (cistern.get_node("Physics/Floor/Shape") as CollisionShape3D).shape as BoxShape3D
	check(near(floor_body.position, Vector3(0.0, -0.2, 0.0)), "floor collider centred at local y -0.2")
	check(floor_shape.size == Vector3(104.0, 0.4, 80.0), "floor collider 104 x 0.4 x 80")
	check(absf(box_of(cistern, "Physics/Floor").end.y) < EPSILON, "floor collider top at local y 0")
	check(floor_body.collision_layer == 1, "floor on world layer 1")
	# Walls: [name, collider centre, collider size].
	var walls := [
		["NorthWall", Vector3(0.0, 2.0, -37.0), Vector3(100.0, 4.0, 2.0)],
		["SouthWall", Vector3(0.0, 2.0, 37.0), Vector3(100.0, 4.0, 2.0)],
		["WestWall", Vector3(-49.0, 2.0, 0.0), Vector3(2.0, 4.0, 72.0)],
		["EastWall", Vector3(49.0, 2.0, 0.0), Vector3(2.0, 4.0, 72.0)],
	]
	for entry: Array in walls:
		var path := "Physics/Walls/" + String(entry[0])
		var body := cistern.get_node(path) as StaticBody3D
		var shape := (cistern.get_node(path + "/Shape") as CollisionShape3D).shape as BoxShape3D
		check(near(body.position, entry[1] as Vector3), "%s collider centre %s" % [entry[0], entry[1]])
		check(shape.size == (entry[2] as Vector3), "%s collider size %s (2 m thick, 4 m tall)" % [entry[0], entry[2]])
		check(body.collision_layer == 1 and body.collision_mask == 1, "%s on world layer 1" % entry[0])
		check(body.transform.basis == Basis.IDENTITY, "%s collider is not rotated" % entry[0])
	check(absf(box_of(cistern, "Physics/Walls/NorthWall").end.z + 36.0) < EPSILON, "north inner face at z -36")
	check(absf(box_of(cistern, "Physics/Walls/SouthWall").position.z - 36.0) < EPSILON, "south inner face at z +36")
	check(absf(box_of(cistern, "Physics/Walls/WestWall").end.x + 48.0) < EPSILON, "west inner face at x -48")
	check(absf(box_of(cistern, "Physics/Walls/EastWall").position.x - 48.0) < EPSILON, "east inner face at x +48")
	var all_collision: Array[Node] = []
	collision_nodes(cistern, all_collision)
	check(all_collision.size() == 10, "exactly five bodies with one shape each (%d collision nodes)" % all_collision.size())
	for node in all_collision:
		check(String(cistern.get_path_to(node)).begins_with("Physics/"), "collision only under Physics: %s" % cistern.get_path_to(node))
	# Visible floor and walls.
	var floor_art := cistern.get_node("Art/Floor") as MeshInstance3D
	check(floor_art.transform == Transform3D.IDENTITY and (floor_art.mesh as PlaneMesh).size == Vector2(96.0, 72.0),
		"visible floor plane 96 x 72 at local y 0")
	check(floor_art.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "the floor casts no shadow")
	var visible_walls := {"NorthWall": [Vector3(0, 0, -37), Vector3(100, 4.0, 2)], "SouthWall": [Vector3(0, 0, 37), Vector3(100, 0.6, 2)],
		"WestWall": [Vector3(-49, 0, 0), Vector3(2, 2.4, 72)], "EastWall": [Vector3(49, 0, 0), Vector3(2, 2.4, 72)]}
	for wall_name: String in visible_walls.keys():
		var wall := cistern.get_node("Art/Walls/" + wall_name) as Node3D
		var expected: Array = visible_walls[wall_name]
		check(near(wall.position, expected[0] as Vector3), "visible %s foot at %s" % [wall_name, expected[0]])
		check(near(wall.scale, expected[1] as Vector3), "visible %s size %s (heights 4 / 0.6 / 2.4)" % [wall_name, expected[1]])
		var wall_mesh := mesh_of(wall)
		check((wall_mesh.mesh as BoxMesh).size == Vector3.ONE and near(wall_mesh.position, Vector3(0, 0.5, 0)),
			"%s prefab is a unit block standing on its foot" % wall_name)
		check(wall_mesh.material_override == load(WALL_MATERIAL), "%s uses the wall material" % wall_name)
	var wall_material := load(WALL_MATERIAL) as StandardMaterial3D
	check(near_color(wall_material.albedo_color, Color(0.16, 0.26, 0.31)) and is_equal_approx(wall_material.roughness, 0.85),
		"wall colour and roughness")
	# Columns: the original loop (x +-40, z from -26 every 12 m, every third broken).
	var expected_columns: Array = []
	var z := -36.0 + 10.0
	var counter := 0
	while z < 36.0 - 6.0:
		for side: float in [-1.0, 1.0]:
			expected_columns.append([Vector3(40.0 * side, 0.0, z), counter % 3 == 2])
			counter += 1
		z += 12.0
	var columns_node := cistern.get_node("Art/Columns")
	check(columns_node.get_child_count() == expected_columns.size() and expected_columns.size() == 10,
		"ten columns (%d)" % columns_node.get_child_count())
	for entry: Array in expected_columns:
		var match_node: Node3D = null
		for child in columns_node.get_children():
			if near((child as Node3D).position, entry[0] as Vector3):
				match_node = child as Node3D
		check(match_node != null, "a column stands at %s" % entry[0])
		if match_node == null:
			continue
		var broken := bool(entry[1])
		check(match_node.scene_file_path == (STUMP_SCENE if broken else COLUMN_SCENE), "%s is a %s" % [entry[0], "stump" if broken else "column"])
		var column_mesh := mesh_of(match_node)
		var cylinder := column_mesh.mesh as CylinderMesh
		if broken:
			check(is_equal_approx(cylinder.top_radius, 0.7) and is_equal_approx(cylinder.bottom_radius, 0.95)
				and is_equal_approx(cylinder.height, 1.1) and near(column_mesh.position, Vector3(0, 0.55, 0)), "stump shape at %s" % entry[0])
		else:
			check(is_equal_approx(cylinder.top_radius, 0.8) and is_equal_approx(cylinder.bottom_radius, 0.95)
				and is_equal_approx(cylinder.height, 3.2) and near(column_mesh.position, Vector3(0, 1.6, 0)), "column shape at %s" % entry[0])
		check(column_mesh.material_override == load(COLUMN_MATERIAL), "column material at %s" % entry[0])
	check(near_color((load(COLUMN_MATERIAL) as StandardMaterial3D).albedo_color, Color(0.36, 0.5, 0.52)), "column colour")
	# Water.
	var pools := {"PoolWest": [Vector3(-22, 0.03, -12), Vector2(14, 9)], "PoolEast": [Vector3(23, 0.03, 10), Vector2(12, 10)],
		"PoolSouth": [Vector3(-18, 0.03, 18), Vector2(9, 6)], "Channel": [Vector3(0, 0.03, 2), Vector2(4, 39.6)]}
	for pool_name: String in pools.keys():
		var water := cistern.get_node("Art/Water/" + pool_name) as MeshInstance3D
		var expected_pool: Array = pools[pool_name]
		check(near(water.position, expected_pool[0] as Vector3) and (water.mesh as PlaneMesh).size.is_equal_approx(expected_pool[1] as Vector2),
			"%s at %s size %s" % [pool_name, expected_pool[0], expected_pool[1]])
		check(water.is_in_group(CisternScript.WATER_GROUP) and water.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
			"%s shimmers and casts no shadow" % pool_name)
	var water_material := load(WATER_MATERIAL) as StandardMaterial3D
	check(water_material.render_priority == -10 and not water_material.no_depth_test, "water draws before actors with depth testing")
	check(water_material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA and water_material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED,
		"water is alpha-blended and unshaded")
	check(near_color(water_material.albedo_color, Color(0.18, 0.62, 0.72, 0.5)), "water colour; alpha 0.5 is the shimmer centre")
	check(water_material.emission_enabled and near_color(water_material.emission, Color(0.1, 0.4, 0.45))
		and is_equal_approx(water_material.emission_energy_multiplier, 0.4), "water emission")
	# Return stairs at the portal.
	var stairs := cistern.get_node("Art/ReturnStairs") as Node3D
	check(near(stairs.position, LOCAL_PORTAL), "the return stairs stand at the portal (local z -26)")
	for step in range(5):
		var step_node := stairs.get_node("Step%d" % (step + 1)) as MeshInstance3D
		var step_size := (step_node.mesh as BoxMesh).size
		check(step_size.is_equal_approx(Vector3(7.0 - float(step) * 0.6, 0.35 * float(step + 1), 1.2))
			and near(step_node.position, Vector3(0.0, step_size.y * 0.5, -2.6 - 1.2 * float(step))), "stair step %d" % (step + 1))
		check(step_node.material_override == load(STAIRS_MATERIAL), "stair step %d material" % (step + 1))
	var rift_parts := [["RiftPillarWest", Vector3(-2.6, 2.1, -8.4), Vector3(0.5, 4.2, 0.5)],
		["RiftPillarEast", Vector3(2.6, 2.1, -8.4), Vector3(0.5, 4.2, 0.5)], ["RiftLintel", Vector3(0, 4.4, -8.4), Vector3(5.7, 0.5, 0.5)]]
	for part: Array in rift_parts:
		var rift_node := stairs.get_node(String(part[0])) as MeshInstance3D
		check(near(rift_node.position, part[1] as Vector3) and (rift_node.mesh as BoxMesh).size.is_equal_approx(part[2] as Vector3)
			and rift_node.is_in_group(CisternScript.RIFT_GROUP) and rift_node.material_override == load(RIFT_MATERIAL), "%s" % part[0])
	var rift_material := load(RIFT_MATERIAL) as StandardMaterial3D
	check(near_color(rift_material.albedo_color, Color(1, 0.82, 0.45)) and rift_material.emission_enabled
		and near_color(rift_material.emission, Color(1, 0.82, 0.45)) and is_equal_approx(rift_material.emission_energy_multiplier, 1.6),
		"rift colour; energy 1.6 is the glow centre")
	var sign_label := stairs.get_node("ReturnSign") as Label3D
	# The sign stores its stable key (auto-translated by the Label3D); the
	# English wording comes from en.po.
	check(sign_label.text == "world.return_to_dunes" and LocText.source(sign_label.text) == "RETURN TO THE DUNES"
		and sign_label.auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED
		and sign_label.font_size == 72 and sign_label.outline_size == 14
		and is_equal_approx(sign_label.pixel_size, 0.012) and sign_label.no_depth_test
		and sign_label.billboard == BaseMaterial3D.BILLBOARD_ENABLED and near(sign_label.position, Vector3(0, 5.6, -6)), "return sign")
	check(near_color((load(STAIRS_MATERIAL) as StandardMaterial3D).albedo_color, Color(0.55, 0.5, 0.38)), "stair colour")
	# Lamps and lights.
	var lamp_spots := {"NorthWest": Vector3(-30, 2.2, -20), "NorthEast": Vector3(30, 2.2, -20),
		"SouthWest": Vector3(-30, 2.2, 22), "SouthEast": Vector3(30, 2.2, 22)}
	for spot: String in lamp_spots.keys():
		var lamp := cistern.get_node("Art/Lamps/Lamp" + spot) as MeshInstance3D
		check(near(lamp.position, lamp_spots[spot] as Vector3) and (lamp.mesh as BoxMesh).size.is_equal_approx(Vector3(0.4, 0.4, 0.4))
			and lamp.material_override == load(LAMP_MATERIAL), "lamp %s" % spot)
		var lamp_light := cistern.get_node("Lighting/LampLight" + spot) as OmniLight3D
		check(near(lamp_light.position, lamp_spots[spot] as Vector3) and is_equal_approx(lamp_light.light_energy, 1.4)
			and is_equal_approx(lamp_light.omni_range, 14.0) and near_color(lamp_light.light_color, Color(0.35, 0.95, 0.9)), "lamp light %s" % spot)
	var lamp_material := load(LAMP_MATERIAL) as StandardMaterial3D
	check(lamp_material.emission_enabled and is_equal_approx(lamp_material.emission_energy_multiplier, 2.0), "lamp glow")
	var glow := cistern.get_node("Lighting/RiftGlow") as OmniLight3D
	check(near(glow.position, LOCAL_PORTAL + Vector3(0.0, 2.5, -4.0)) and is_equal_approx(glow.light_energy, 2.2)
		and is_equal_approx(glow.omni_range, 11.0) and near_color(glow.light_color, Color(1, 0.82, 0.45)), "rift glow light")
	var sun := cistern.get_node("Lighting/CisternLight") as DirectionalLight3D
	check(near(sun.rotation, Vector3(deg_to_rad(-60.0), deg_to_rad(25.0), 0.0)) and is_equal_approx(sun.light_energy, 0.45)
		and not sun.shadow_enabled and near_color(sun.light_color, Color(0.6, 0.85, 0.95)), "dim cool directional light, no shadows")
	var environment := (cistern.get_node("Lighting/CisternEnvironment") as WorldEnvironment).environment
	check(environment.background_mode == Environment.BG_COLOR and near_color(environment.background_color, Color(0.02, 0.04, 0.06)),
		"dark blue background")
	check(environment.ambient_light_source == Environment.AMBIENT_SOURCE_COLOR and near_color(environment.ambient_light_color, Color(0.3, 0.52, 0.58))
		and is_equal_approx(environment.ambient_light_energy, 0.75), "teal ambient light")
	check(environment.fog_enabled and near_color(environment.fog_light_color, Color(0.08, 0.16, 0.2))
		and is_equal_approx(environment.fog_density, 0.008), "light fog")
	# Markers.
	check(near((cistern.get_node("Markers/PortalMarker") as Node3D).position, LOCAL_PORTAL), "portal marker at local (0, 0, -26)")
	check(near((cistern.get_node("Markers/ArrivalMarker") as Node3D).position, LOCAL_ARRIVAL), "arrival marker at local (0, 0, 6)")
	check(cistern.get_node("Markers/PortalMarker") is Marker3D and cistern.get_node("Markers/ArrivalMarker") is Marker3D,
		"the markers are Marker3D guides")
	cistern.free()


# ----------------------------------------------------------------- binding --

func _test_binding() -> void:
	begin("binding")
	var definition := cistern_definition()
	check(definition.bounds == WORLD_BOUNDS and is_equal_approx(definition.floor_y, 0.0), "cistern.tres bounds 96 x 72 at floor 0")
	check(near(definition.portal_point, WORLD_PORTAL) and near(definition.arrival_point, WORLD_ARRIVAL), "cistern.tres portal and arrival")
	check(near(CisternScript.area_origin(definition), WORLD_CENTER), "the world centre is (0, 0, -2400)")
	var cistern = fresh_cistern()
	check(String(cistern.validate_area(definition)) == "", "the stored room matches the shipped definition")
	cistern.bind_area(definition, null)
	check(not cistern.is_inside_tree() and near(cistern.position, WORLD_CENTER), "bound to the world centre before entering the tree")
	check(int(cistern.bind_count) == 1 and bool(cistern.is_origin_bound()), "bound exactly once")
	holder.add_child(cistern)
	await frames(2)
	check(near(cistern.global_position, WORLD_CENTER), "global position after tree entry")
	var floor_shape := cistern.get_node("Physics/Floor/Shape") as CollisionShape3D
	check(absf(floor_shape.global_position.y + 0.2) < EPSILON, "floor collider top at world y 0")
	var east := cistern.get_node("Physics/Walls/EastWall/Shape") as CollisionShape3D
	var west := cistern.get_node("Physics/Walls/WestWall/Shape") as CollisionShape3D
	var north := cistern.get_node("Physics/Walls/NorthWall/Shape") as CollisionShape3D
	var south := cistern.get_node("Physics/Walls/SouthWall/Shape") as CollisionShape3D
	check(absf(east.global_position.x - 1.0 - WORLD_BOUNDS.end.x) < EPSILON, "east inner face at world x 48")
	check(absf(west.global_position.x + 1.0 - WORLD_BOUNDS.position.x) < EPSILON, "west inner face at world x -48")
	check(absf(north.global_position.z + 1.0 - WORLD_BOUNDS.position.y) < EPSILON, "north inner face at world z -2436")
	check(absf(south.global_position.z - 1.0 - WORLD_BOUNDS.end.y) < EPSILON, "south inner face at world z -2364")
	check(near((cistern.get_node("Markers/PortalMarker") as Node3D).global_position, WORLD_PORTAL), "portal marker on the definition's portal")
	check(near((cistern.get_node("Markers/ArrivalMarker") as Node3D).global_position, WORLD_ARRIVAL), "arrival marker on the definition's arrival")
	check(near((cistern.get_node("Art/Floor") as Node3D).global_position, WORLD_CENTER), "visible floor at the world centre")
	check(near((cistern.get_node("Art/ReturnStairs") as Node3D).global_position, WORLD_PORTAL), "stairs at the world portal")
	cistern.bind_area(definition, null)
	check(near(cistern.global_position, WORLD_CENTER) and int(cistern.bind_count) == 2, "a second bind never moves the room again")
	cistern.queue_free()
	# A definition placed elsewhere moves the same stored room.
	var moved := cistern_definition()
	moved.bounds = Rect2(152.0, -2436.0, 96.0, 72.0)
	moved.floor_y = 3.0
	moved.portal_point = Vector3(200.0, 3.0, -2426.0)
	moved.arrival_point = Vector3(200.0, 3.0, -2394.0)
	var relocated = fresh_cistern()
	check(String(relocated.validate_area(moved)) == "", "a moved but consistent definition is accepted")
	relocated.bind_area(moved, null)
	check(near(relocated.position, Vector3(200.0, 3.0, -2400.0)), "the room follows the definition's centre and floor height")
	holder.add_child(relocated)
	await frames(1)
	check(near((relocated.get_node("Markers/PortalMarker") as Node3D).global_position, moved.portal_point), "portal follows")
	check(absf((relocated.get_node("Physics/Floor/Shape") as Node3D).global_position.y + 0.2 - 3.0) < EPSILON, "floor top at floor_y 3")
	relocated.queue_free()
	# Binding without a definition keeps the local preview.
	var preview = fresh_cistern()
	preview.bind_area(null, null)
	check(preview.position == Vector3.ZERO and not bool(preview.is_origin_bound()), "binding no definition keeps the local preview")
	preview.free()
	await frames(2)


# ----------------------------------------------------------------- refusal --

func problems_after(definition: AreaDefinition, mutate: Callable) -> String:
	var cistern = fresh_cistern()
	mutate.call(cistern)
	var problem := String(cistern.validate_area(definition))
	cistern.free()
	return problem


func _keep(_room: Node3D) -> void:
	pass


func _remove_north_wall(room: Node3D) -> void:
	var wall := room.get_node("Physics/Walls/NorthWall")
	wall.get_parent().remove_child(wall)
	wall.free()


func _shift_east_wall(room: Node3D) -> void:
	(room.get_node("Physics/Walls/EastWall") as Node3D).position.x += 1.0


func _rotate_west_wall(room: Node3D) -> void:
	(room.get_node("Physics/Walls/WestWall") as Node3D).rotate_y(0.2)


func _lower_south_wall(room: Node3D) -> void:
	# A private shape copy: the PackedScene's shared shape stays untouched.
	var shape_node := room.get_node("Physics/Walls/SouthWall/Shape") as CollisionShape3D
	var lowered := (shape_node.shape as BoxShape3D).duplicate() as BoxShape3D
	lowered.size.y = 1.0
	shape_node.shape = lowered


func _raise_floor(room: Node3D) -> void:
	(room.get_node("Physics/Floor") as Node3D).position.y = 0.3


func _solid_column(room: Node3D) -> void:
	var body := StaticBody3D.new()
	body.name = "SolidColumn"
	room.get_node("Art/Columns/ColumnWest1").add_child(body)


func _second_floor(room: Node3D) -> void:
	var body := StaticBody3D.new()
	body.name = "SecondFloor"
	room.get_node("Physics").add_child(body)


func _trigger_in_art(room: Node3D) -> void:
	var zone := Area3D.new()
	zone.name = "Trigger"
	room.get_node("Art").add_child(zone)


func _wall_off_layer(room: Node3D) -> void:
	(room.get_node("Physics/Walls/NorthWall") as StaticBody3D).collision_layer = 2


func _remove_arrival_marker(room: Node3D) -> void:
	var marker := room.get_node("Markers/ArrivalMarker")
	marker.get_parent().remove_child(marker)
	marker.free()


func _cosmetic_edits(room: Node3D) -> void:
	(room.get_node("Art/Columns/ColumnWest1") as Node3D).position = Vector3(-10.0, 0.0, 5.0)
	(room.get_node("Art/Walls/NorthWall") as Node3D).scale.y = 9.0
	(room.get_node("Art/Floor") as MeshInstance3D).material_override = StandardMaterial3D.new()
	var channel := room.get_node("Art/Water/Channel")
	channel.get_parent().remove_child(channel)
	channel.free()


func _test_refusal() -> void:
	begin("refusal")
	var definition := cistern_definition()
	check(problems_after(definition, _keep) == "", "the default room is accepted")
	var wider := cistern_definition()
	wider.bounds = Rect2(-50.0, -2436.0, 100.0, 72.0)
	var wider_problem := problems_after(wider, _keep)
	check(wider_problem.contains("WestWall") and wider_problem.contains("EastWall"), "wider bounds are refused at the side walls: " + wider_problem)
	check(not wider_problem.contains("NorthWall") and not wider_problem.contains("Floor"), "only the mismatching walls are blamed")
	var shorter := cistern_definition()
	shorter.bounds = Rect2(-48.0, -2430.0, 96.0, 60.0)
	var shorter_problem := problems_after(shorter, _keep)
	check(shorter_problem.contains("NorthWall") and shorter_problem.contains("SouthWall"), "shorter bounds are refused: " + shorter_problem)
	check(not shorter_problem.contains("Floor"), "a floor that still covers the smaller room is not blamed")
	var portal_moved := cistern_definition()
	portal_moved.portal_point = Vector3(2.0, 0.0, -2426.0)
	check(problems_after(portal_moved, _keep).contains("PortalMarker"), "a moved portal_point is refused")
	var arrival_moved := cistern_definition()
	arrival_moved.arrival_point = Vector3(0.0, 0.0, -2390.0)
	check(problems_after(arrival_moved, _keep).contains("ArrivalMarker"), "a moved arrival_point is refused")
	var open_area := cistern_definition()
	open_area.bounded = false
	check(problems_after(open_area, _keep).contains("bounded"), "an unbounded definition is refused")
	var no_fixed_portal := cistern_definition()
	no_fixed_portal.portal_fixed = false
	check(problems_after(no_fixed_portal, _keep).contains("fixed portal"), "a definition without the fixed portal is refused")
	var no_arrival := cistern_definition()
	no_arrival.has_arrival_point = false
	check(problems_after(no_arrival, _keep).contains("arrival point"), "a definition without the arrival point is refused")
	check(problems_after(null, _keep).contains("no AreaDefinition"), "no definition is refused")
	# Broken physics in the scene itself.
	var removed := problems_after(definition, _remove_north_wall)
	check(removed.contains("missing StaticBody3D Physics/Walls/NorthWall"), "a missing wall collider is refused: " + removed)
	var shifted := problems_after(definition, _shift_east_wall)
	check(shifted.contains("EastWall inner face"), "a moved wall collider is refused: " + shifted)
	var rotated := problems_after(definition, _rotate_west_wall)
	check(rotated.contains("rotated or scaled"), "a rotated wall collider is refused: " + rotated)
	var low := problems_after(definition, _lower_south_wall)
	check(low.contains("SouthWall") and low.contains("tall"), "a wall below 2 m collision is refused: " + low)
	var shared_shape := (fresh_box_size("Physics/Walls/SouthWall/Shape"))
	check(shared_shape == Vector3(100.0, 4.0, 2.0), "the PackedScene's shared wall shape is untouched (%s)" % shared_shape)
	var raised := problems_after(definition, _raise_floor)
	check(raised.contains("Physics/Floor top"), "a raised floor collider is refused: " + raised)
	var art_body := problems_after(definition, _solid_column)
	check(art_body.contains("unexpected collision") and art_body.contains("SolidColumn"), "collision inside Art is refused: " + art_body)
	var second_floor := problems_after(definition, _second_floor)
	check(second_floor.contains("SecondFloor"), "a second floor body is refused (no overlapping floors): " + second_floor)
	var trigger := problems_after(definition, _trigger_in_art)
	check(trigger.contains("Trigger"), "an Area3D inside Art is refused: " + trigger)
	var layer := problems_after(definition, _wall_off_layer)
	check(layer.contains("layer 1"), "a wall off world layer 1 is refused: " + layer)
	var no_marker := problems_after(definition, _remove_arrival_marker)
	check(no_marker.contains("missing marker"), "a missing arrival marker is refused: " + no_marker)
	check(problems_after(definition, _cosmetic_edits) == "",
		"cosmetic edits (moved column, taller visible wall, new floor material, removed water) are accepted")
	# The AreaController refuses BEFORE returning anything.
	var controller = new_controller()
	var refused: Variant = controller.instantiate_visual(wider)
	check(refused == null, "the controller returns no visual for a mismatched definition")
	check(int(controller.load_failures) == 1 and int(controller.layout_refusals) == 1, "counted as a failed load and a layout refusal")
	check(String(controller.last_refusal).begins_with("cistern:"), "the refusal names the area: " + String(controller.last_refusal))
	var accepted: Variant = controller.instantiate_visual(definition)
	check(accepted is Node3D and not (accepted as Node3D).is_inside_tree(), "the matching definition returns a detached visual")
	check(int(controller.load_failures) == 1 and int(controller.layout_refusals) == 1, "an accepted load adds no failure")
	check(accepted is Node3D and (accepted as Node3D).position == Vector3.ZERO, "instantiate_visual itself never binds or moves the room")
	if accepted is Node3D:
		(accepted as Node3D).free()
	controller.free()


func fresh_box_size(path: String) -> Vector3:
	var cistern := fresh_cistern()
	var size_value := ((cistern.get_node(path) as CollisionShape3D).shape as BoxShape3D).size
	cistern.free()
	return size_value


# ---------------------------------------------------------------- warnings --

func _test_warnings() -> void:
	begin("warnings")
	var tool_script := load(CISTERN_SCRIPT) as GDScript
	check(tool_script != null and tool_script.is_tool(), "the Cistern script runs in the editor (@tool)")
	for path: String in EDITOR_SCRIPTS:
		var source := code_only(FileAccess.get_file_as_string(path))
		var clean := true
		for autoload: String in AUTOLOAD_NAMES:
			if source.contains(autoload):
				clean = false
		check(not source.strip_edges().is_empty() and clean, "%s names no autoload" % path)
	var own_source := code_only(FileAccess.get_file_as_string(CISTERN_SCRIPT))
	check(not own_source.contains("FileAccess") and not own_source.contains("ResourceSaver") and not own_source.contains("DirAccess"),
		"the tool script writes no files")
	check(not own_source.contains(".new()"), "the tool script constructs no nodes or resources (nothing is built in code)")
	var cistern = fresh_cistern()
	var default_warnings: PackedStringArray = cistern._get_configuration_warnings()
	check(default_warnings.is_empty(), "the default room has no configuration warning: %s" % default_warnings)
	var signature := String(cistern.layout_signature())
	check(signature == String(cistern.layout_signature()) and not signature.is_empty(), "the layout signature is stable")
	var fingerprint := scene_fingerprint(cistern)
	cistern._poll_editor_warnings(1.0)
	cistern._poll_editor_warnings(1.0)
	check(scene_fingerprint(cistern) == fingerprint, "the editor poll changes no transform, visibility or material")
	(cistern.get_node("Art/Columns/ColumnEast2") as Node3D).position.x = 20.0
	(cistern.get_node("Art/Floor") as MeshInstance3D).material_override = StandardMaterial3D.new()
	check((cistern._get_configuration_warnings() as PackedStringArray).is_empty(), "cosmetic edits raise no warning")
	check(String(cistern.layout_signature()) == signature, "cosmetic edits leave the physical signature unchanged")
	(cistern.get_node("Physics/Walls/EastWall") as Node3D).position.x = 50.0
	var physical: PackedStringArray = cistern._get_configuration_warnings()
	check(physical.size() == 1 and physical[0].contains("PHYSICAL LAYOUT") and physical[0].contains("EastWall"),
		"a moved wall collider raises one physical warning: %s" % physical)
	check(physical.size() == 1 and physical[0].contains("AreaDefinition") and physical[0].contains("must be changed together"),
		"the warning explains the coupled definition change")
	check(String(cistern.layout_signature()) != signature, "the physical signature notices the change")
	(cistern.get_node("Physics/Walls/EastWall") as Node3D).position.x = 49.0
	check((cistern._get_configuration_warnings() as PackedStringArray).is_empty(), "restoring the collider clears the warning")
	(cistern.get_node("Art/ReturnStairs") as Node3D).position = Vector3(10.0, 0.0, -26.0)
	var hints: PackedStringArray = cistern._get_configuration_warnings()
	check(hints.size() == 1 and hints[0].contains("ReturnStairs") and hints[0].contains("cosmetic"), "a stray landmark is a cosmetic hint")
	check(String(cistern.validate_area(cistern_definition())) == "", "cosmetic hints never refuse the room")
	cistern.position = Vector3(5.0, 0.0, 0.0)
	var root_hint: PackedStringArray = cistern._get_configuration_warnings()
	check(root_hint.size() == 2 and root_hint[0].contains("root"), "a moved root explains the runtime placement")
	check(String(cistern.validate_area(cistern_definition())) == "", "the root transform does not affect validation")
	cistern.set("area_definition_path", "res://data/areas/missing_area.tres")
	cistern.position = Vector3.ZERO
	var missing: PackedStringArray = cistern._get_configuration_warnings()
	check(missing.size() == 2 and missing[0].contains("Cannot load"), "a missing reference definition is explained")
	cistern.free()
	# The warnings read the AUTHORED definition: AreaDefinition is not a tool
	# script, so the editor can read its exported fields but not call its
	# methods, and invalid authored values are reported instead of clamped.
	var method_call := RegEx.new()
	method_call.compile("\\b(AreaDefinition|AreaBounds)\\.[a-z_]+\\s*\\(|\\bdefinition\\.[a-z_]+\\s*\\(|\\.sanitized\\s*\\(")
	var forbidden_call := method_call.search(own_source)
	check(forbidden_call == null, "the tool script calls no AreaDefinition / AreaBounds method (editor-safe): %s"
		% ("" if forbidden_call == null else forbidden_call.get_string()))
	var reference = fresh_cistern()
	var authored_definition := load(CISTERN_DEFINITION) as AreaDefinition
	check(reference._reference_definition() == authored_definition, "the warnings compare the authored resource itself, not a sanitized copy")
	check((reference.authoring_problems(authored_definition) as PackedStringArray).is_empty(), "the shipped definition needs no runtime correction")
	check((reference.definition_warnings(authored_definition) as PackedStringArray).is_empty(), "the shipped definition raises no definition warning")
	var outside := authored_definition.duplicate() as AreaDefinition
	outside.portal_point = Vector3(0.0, 0.0, -2435.5)
	var outside_warnings: PackedStringArray = reference.definition_warnings(outside)
	check(has_warning(outside_warnings, "AREA DEFINITION", "portal_point") and has_warning(outside_warnings, "AREA DEFINITION", "-2435.5"),
		"a portal_point next to the wall is reported with its authored value: %s" % outside_warnings)
	check(has_warning(outside_warnings, "PHYSICAL LAYOUT", "PortalMarker"), "the marker is compared with the authored, unclamped portal_point")
	check(not near(outside.sanitized().portal_point, outside.portal_point), "the runtime sanitizer would move that portal (the correction the editor reports)")
	var lifted := authored_definition.duplicate() as AreaDefinition
	lifted.portal_point = Vector3(0.0, 0.4, -2426.0)
	check(has_warning(reference.definition_warnings(lifted) as PackedStringArray, "AREA DEFINITION", "not on floor_y"), "a portal above the floor is reported")
	var small := authored_definition.duplicate() as AreaDefinition
	small.bounds = Rect2(-10.0, -2410.0, 20.0, 20.0)
	check(has_warning(reference.definition_warnings(small) as PackedStringArray, "AREA DEFINITION", "minimum room"), "a room below the minimum size is reported")
	var broken := authored_definition.duplicate() as AreaDefinition
	broken.floor_y = NAN
	var broken_warnings: PackedStringArray = reference.definition_warnings(broken)
	check(has_warning(broken_warnings, "AREA DEFINITION", "floor_y") and not has_warning(broken_warnings, "PHYSICAL LAYOUT", ""),
		"a non-finite floor_y is reported without a meaningless layout comparison: %s" % broken_warnings)
	check(is_equal_approx(authored_definition.portal_point.z, -2426.0) and authored_definition.bounds == WORLD_BOUNDS,
		"checking edited copies leaves the authored resource untouched")
	reference.free()
	# Preview without Player, definition or autoload use: stays at the origin.
	var preview = fresh_cistern()
	holder.add_child(preview)
	await frames(3)
	check(preview.global_position == Vector3.ZERO and preview.area == null and preview.player == null, "the preview stays at the local origin")
	check(int(preview.bind_count) == 0 and not bool(preview.is_origin_bound()), "the preview is never bound")
	check(absf((preview.get_node("Physics/Floor/Shape") as Node3D).global_position.y + 0.2) < EPSILON, "the preview floor is at y 0")
	check(not (preview.get_node("Markers") as Node3D).visible, "markers are hidden in the running preview")
	preview.queue_free()
	await frames(2)


# --------------------------------------------------- instances and pause --

func _test_instances_and_pause() -> void:
	begin("instances")
	var shared_water := load(WATER_MATERIAL) as StandardMaterial3D
	var shared_rift := load(RIFT_MATERIAL) as StandardMaterial3D
	var first = fresh_cistern()
	first.bind_area(cistern_definition(), null)
	holder.add_child(first)
	var second = fresh_cistern()
	holder.add_child(second)
	await frames(4)
	var first_water: Array = first._water_materials
	var second_water: Array = second._water_materials
	check(first_water.size() == 1 and second_water.size() == 1, "the four pools share ONE per-instance copy of their authored material")
	check(first_water[0] != shared_water and second_water[0] != shared_water, "no instance animates the shared water resource")
	check(first_water[0] != second_water[0], "two instances never share an animated material")
	check((first_water[0] as Resource).resource_path.is_empty() and shared_water.resource_path == WATER_MATERIAL,
		"runtime copies are unsaved; the shared resource keeps its path")
	var pools_ok := true
	for pool in (first.get_node("Art/Water") as Node).get_children():
		if (pool as MeshInstance3D).material_override != first_water[0]:
			pools_ok = false
	check(pools_ok, "every pool of the first instance uses that instance's copy")
	var rift_first: Array = first._rift_materials
	var rift_second: Array = second._rift_materials
	check(rift_first.size() == 1 and rift_second.size() == 1 and rift_first[0] != rift_second[0] and rift_first[0] != shared_rift,
		"the rift arch has one copy per instance")
	var stairs := first.get_node("Art/ReturnStairs") as Node
	check((stairs.get_node("RiftLintel") as MeshInstance3D).material_override == rift_first[0]
		and (stairs.get_node("RiftPillarWest") as MeshInstance3D).material_override == rift_first[0], "pillars and lintel share the instance copy")
	check((first.get_node("Art/Floor") as MeshInstance3D).material_override == load(FLOOR_MATERIAL),
		"unanimated surfaces keep the shared, inspectable resource")
	check((first.get_node("Art/Lamps/LampNorthWest") as MeshInstance3D).material_override == load(LAMP_MATERIAL), "lamps keep the shared resource")
	var clock_start := float(first.get_animation_clock())
	await frames(12)
	var clock_later := float(first.get_animation_clock())
	var alpha_later := float((first_water[0] as StandardMaterial3D).albedo_color.a)
	check(clock_later > clock_start, "the animation clock advances (%.4f -> %.4f)" % [clock_start, clock_later])
	check(absf(alpha_later - (0.5 + 0.08 * sin(clock_later * 1.7))) < 0.0005, "water alpha = 0.5 + 0.08 sin(1.7 t) (%.4f)" % alpha_later)
	var energy := float((rift_first[0] as StandardMaterial3D).emission_energy_multiplier)
	check(absf(energy - (1.6 + 0.5 * sin(clock_later * 2.3))) < 0.0005, "rift energy = 1.6 + 0.5 sin(2.3 t) (%.4f)" % energy)
	# The instance copies against their authored sources, field by field:
	# albedo RGB, emission and every other property stay authored; only the
	# water alpha and the rift energy move.
	var water_copy := first_water[0] as StandardMaterial3D
	var rift_copy := rift_first[0] as StandardMaterial3D
	var copy_tint := water_copy.albedo_color
	check(near_rgb(copy_tint, shared_water.albedo_color),
		"only the alpha moves; authored colours are kept (copy %s, shared %s)" % [copy_tint, shared_water.albedo_color])
	check(near_rgb(copy_tint, Color(0.18, 0.62, 0.72)), "the water copy keeps the authored RGB (0.18, 0.62, 0.72): %s" % copy_tint)
	check(water_copy.emission_enabled and shared_water.emission_enabled, "the water copy keeps its emission enabled")
	check(near_color(water_copy.emission, shared_water.emission),
		"the water copy's emission colour equals the shared one (%s vs %s)" % [water_copy.emission, shared_water.emission])
	check(near_color(water_copy.emission, Color(0.1, 0.4, 0.45, 1.0)),
		"the water copy keeps the authored emission colour (0.1, 0.4, 0.45): %s" % water_copy.emission)
	check(is_equal_approx(water_copy.emission_energy_multiplier, 0.4),
		"the water emission energy stays the authored 0.4 (%.4f)" % water_copy.emission_energy_multiplier)
	check(water_copy.emission_operator == shared_water.emission_operator and water_copy.emission_on_uv2 == shared_water.emission_on_uv2
		and water_copy.emission_texture == shared_water.emission_texture, "the water copy keeps the emission operator, UV2 and texture")
	var water_differences := material_differences(shared_water, water_copy, ["albedo_color"])
	check(water_differences.is_empty(), "the water copy equals the authored material in every other property: %s" % water_differences)
	check(rift_copy.emission_enabled and near_color(rift_copy.emission, shared_rift.emission)
		and near_color(rift_copy.emission, Color(1.0, 0.82, 0.45, 1.0)), "the rift copy keeps its authored emission colour: %s" % rift_copy.emission)
	check(near_color(rift_copy.albedo_color, shared_rift.albedo_color), "the rift copy keeps its authored albedo: %s" % rift_copy.albedo_color)
	var rift_differences := material_differences(shared_rift, rift_copy, ["emission_energy_multiplier"])
	check(rift_differences.is_empty(), "the rift copy equals the authored material except the animated energy: %s" % rift_differences)
	# RGB on several animated frames while the alpha moves.
	var alphas := {}
	var rgb_drift := ""
	for _sample in range(4):
		await create_timer(0.15).timeout
		var tint := water_copy.albedo_color
		alphas[tint.a] = true
		if not near_rgb(tint, Color(0.18, 0.62, 0.72)):
			rgb_drift = str(tint)
	check(alphas.size() >= 2, "the water alpha moves across animated frames (%d distinct values)" % alphas.size())
	check(rgb_drift.is_empty(), "the water RGB stays authored on every animated frame %s" % rgb_drift)
	check(is_equal_approx(shared_water.albedo_color.a, 0.5) and is_equal_approx(shared_rift.emission_energy_multiplier, 1.6),
		"the shared resources are untouched while instances animate")
	check(near_color(shared_water.albedo_color, Color(0.18, 0.62, 0.72, 0.5)) and near_color(shared_water.emission, Color(0.1, 0.4, 0.45, 1.0))
		and near_color(shared_rift.emission, Color(1.0, 0.82, 0.45, 1.0)), "the shared colours and emission colours are untouched")
	# Artist tuning: an authored per-scene material and amplitudes survive.
	var tuned := shared_water.duplicate() as StandardMaterial3D
	tuned.albedo_color = Color(0.9, 0.3, 0.2, 0.8)
	var third = fresh_cistern()
	for pool in (third.get_node("Art/Water") as Node).get_children():
		(pool as MeshInstance3D).material_override = tuned
	third.set("water_alpha_amplitude", 0.05)
	third.set("rift_glow_amplitude", 0.0)
	holder.add_child(third)
	await frames(8)
	var tuned_copy := (third._water_materials as Array)[0] as StandardMaterial3D
	check(tuned_copy != tuned and is_equal_approx(tuned.albedo_color.a, 0.8), "the tuned material itself is never animated")
	check(tuned_copy.albedo_color.a >= 0.75 - EPSILON and tuned_copy.albedo_color.a <= 0.85 + EPSILON,
		"the shimmer follows the artist's alpha 0.8 and amplitude 0.05 (%.3f)" % tuned_copy.albedo_color.a)
	check(near_rgb(tuned_copy.albedo_color, Color(0.9, 0.3, 0.2)), "the artist's colour is kept")
	check(tuned_copy.emission_enabled == tuned.emission_enabled and near_color(tuned_copy.emission, tuned.emission)
		and is_equal_approx(tuned_copy.emission_energy_multiplier, tuned.emission_energy_multiplier),
		"the artist material's emission reaches the instance copy (%s vs %s)" % [tuned_copy.emission, tuned.emission])
	var still_rift := (third._rift_materials as Array)[0] as StandardMaterial3D
	check(is_equal_approx(still_rift.emission_energy_multiplier, 1.6), "amplitude 0 keeps the authored rift energy exactly")
	third.queue_free()
	begin("pause")
	paused = true
	var clock_paused := float(first.get_animation_clock())
	var alpha_paused := float((first_water[0] as StandardMaterial3D).albedo_color.a)
	var energy_paused := float((rift_first[0] as StandardMaterial3D).emission_energy_multiplier)
	await frames(10)
	check(is_equal_approx(float(first.get_animation_clock()), clock_paused), "the animation clock is frozen while paused")
	check(is_equal_approx(float((first_water[0] as StandardMaterial3D).albedo_color.a), alpha_paused), "water alpha frozen while paused")
	check(is_equal_approx(float((rift_first[0] as StandardMaterial3D).emission_energy_multiplier), energy_paused), "rift glow frozen while paused")
	check(not bool(first.can_process()) and not bool(second.can_process()), "the visuals inherit the pausable mode")
	paused = false
	await frames(6)
	check(float(first.get_animation_clock()) > clock_paused, "the clock resumes after unpausing")
	check(bool(first.can_process()), "the visual processes again")
	first.queue_free()
	second.queue_free()
	await frames(2)


# ----------------------------------------------------------------- physics --

func _test_physics() -> void:
	begin("physics")
	var bound = fresh_cistern()
	bound.bind_area(cistern_definition(), null)
	holder.add_child(bound)
	var local_room = fresh_cistern()
	holder.add_child(local_room)
	await frames(2)
	await physics(4)
	var floor_body: Node = bound.get_node("Physics/Floor")
	for point: Vector2 in [Vector2(0, -2400), Vector2(-46, -2434), Vector2(46, -2366), Vector2(-22, -2412), Vector2(-40, -2426),
			Vector2(0, -2429), Vector2(0, -2394)]:
		var hit := ray(Vector3(point.x, 6.0, point.y), Vector3(point.x, -6.0, point.y))
		check(not hit.is_empty() and absf((hit.position as Vector3).y) < 0.01 and hit.collider == floor_body,
			"a downward ray at %s lands on the one floor at y 0 (water, columns and stairs never collide)" % point)
	var center := Vector3(0.0, 1.0, -2400.0)
	var targets := {"EastWall": [Vector3(70, 1, -2400), 48.0, 0], "WestWall": [Vector3(-70, 1, -2400), -48.0, 0],
		"NorthWall": [Vector3(0, 1, -2470), -2436.0, 2], "SouthWall": [Vector3(0, 1, -2330), -2364.0, 2]}
	for wall_name: String in targets.keys():
		var target: Array = targets[wall_name]
		var hit := ray(center, target[0] as Vector3)
		var axis := int(target[2])
		check(not hit.is_empty() and hit.collider == bound.get_node("Physics/Walls/" + wall_name)
			and absf((hit.position as Vector3)[axis] - float(target[1])) < 0.01, "a ray from the centre stops at the %s inner face" % wall_name)
	var high := ray(Vector3(0, 3.8, -2400), Vector3(0, 3.8, -2470))
	check(not high.is_empty() and absf((high.position as Vector3).z + 2436.0) < 0.01, "the wall still blocks at 3.8 m")
	check(ray(Vector3(0, 4.2, -2400), Vector3(0, 4.2, -2470)).is_empty(), "the wall collision ends at 4 m")
	check(ray(Vector3(-40, 1.0, -2432), Vector3(-40, 1.0, -2420)).is_empty(), "columns have no collision")
	check(ray(Vector3(-44, 0.5, -2414), Vector3(-36, 0.5, -2414)).is_empty(), "stumps have no collision")
	check(ray(Vector3(-6, 0.3, -2429), Vector3(6, 0.3, -2429)).is_empty(), "the return stairs have no collision")
	check(ray(Vector3(-30, 2.2, -2425), Vector3(-30, 2.2, -2415)).is_empty(), "lamps have no collision")
	var inside := point_hits(Vector3(0.0, -0.1, -2400.0))
	check(inside.size() == 1 and inside[0].collider == floor_body, "exactly one floor body under the room centre (%d)" % inside.size())
	var corner := point_hits(Vector3(-49.0, 1.0, -2437.0))
	check(corner.size() == 1 and corner[0].collider == bound.get_node("Physics/Walls/NorthWall"),
		"the north wall closes the outer corner (%d)" % corner.size())
	var local_hit := ray(Vector3(0, 6, 0), Vector3(0, -6, 0))
	check(not local_hit.is_empty() and local_hit.collider == local_room.get_node("Physics/Floor"), "the unbound preview has its own floor at the origin")
	var local_wall := ray(Vector3(0, 1, 0), Vector3(70, 1, 0))
	check(not local_wall.is_empty() and absf((local_wall.position as Vector3).x - 48.0) < 0.01, "the preview walls stand at local +-48")
	# A real body cannot leave the room: a CharacterBody3D pushed into the east wall.
	var walker := CharacterBody3D.new()
	var capsule := CollisionShape3D.new()
	var capsule_shape := CapsuleShape3D.new()
	capsule_shape.radius = 0.45
	capsule_shape.height = 1.6
	capsule.shape = capsule_shape
	capsule.position.y = 0.8
	walker.add_child(capsule)
	walker.collision_mask = 1
	walker.collision_layer = 0
	holder.add_child(walker)
	walker.global_position = Vector3(44.0, 0.05, -2400.0)
	for _step in range(60):
		walker.velocity = Vector3(12.0, -4.0, 0.0)
		walker.move_and_slide()
		await physics_frame
	check(walker.global_position.x <= 48.0 - 0.4 and walker.global_position.x > 46.5, "a body pushed east stops at the wall (x %.3f)" % walker.global_position.x)
	check(absf(walker.global_position.y) < 0.1 and walker.is_on_floor(), "the body stands on the floor at y 0 (y %.3f)" % walker.global_position.y)
	walker.queue_free()
	bound.queue_free()
	local_room.queue_free()
	await frames(2)


# ------------------------------------------------------------------ artist --

func _test_artist() -> void:
	begin("artist")
	var edited := fresh_cistern()
	var floor_mesh := edited.get_node("Art/Floor") as MeshInstance3D
	var authored := floor_mesh.material_override as StandardMaterial3D
	var tinted := StandardMaterial3D.new()
	tinted.resource_name = "ArtistTintedFloor"
	tinted.albedo_color = Color(1.0, 0.35, 0.3)
	tinted.albedo_texture = authored.albedo_texture
	tinted.uv1_scale = authored.uv1_scale
	tinted.texture_filter = authored.texture_filter
	tinted.roughness = authored.roughness
	floor_mesh.material_override = tinted
	# Prefab swap: ColumnWest1 becomes a stump instance at the same foot.
	var columns := edited.get_node("Art/Columns")
	var old_column := columns.get_node("ColumnWest1") as Node3D
	var foot := old_column.transform
	var slot := old_column.get_index()
	columns.remove_child(old_column)
	old_column.free()
	var swapped := (load(STUMP_SCENE) as PackedScene).instantiate() as Node3D
	swapped.name = "ColumnWest1"
	swapped.transform = foot
	columns.add_child(swapped)
	columns.move_child(swapped, slot)
	swapped.owner = edited
	# Model swap: ColumnEast1 becomes an artist's own cosmetic shape.
	var old_east := columns.get_node("ColumnEast1") as Node3D
	var east_foot := old_east.transform
	var east_slot := old_east.get_index()
	columns.remove_child(old_east)
	old_east.free()
	var custom := Node3D.new()
	custom.name = "ColumnEast1"
	custom.transform = east_foot
	var custom_mesh := MeshInstance3D.new()
	custom_mesh.name = "Mesh"
	var sphere := SphereMesh.new()
	sphere.radius = 1.2
	sphere.height = 2.4
	custom_mesh.mesh = sphere
	custom_mesh.position.y = 1.2
	custom.add_child(custom_mesh)
	columns.add_child(custom)
	columns.move_child(custom, east_slot)
	custom.owner = edited
	custom_mesh.owner = edited
	check(String(edited.call("validate_area", cistern_definition())) == "", "the artist's cosmetic edits keep the physical contract")
	var packed := PackedScene.new()
	check(packed.pack(edited) == OK, "the edited room packs")
	edited.free()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT_FOLDER))
	check(ResourceSaver.save(packed, EDITED_SCENE) == OK, "the edited room saves")
	var source := FileAccess.get_file_as_string(EDITED_SCENE)
	check(source.contains(STUMP_SCENE) and source.contains(COLUMN_SCENE) and source.contains(FLOOR_TEXTURE),
		"the saved file references the prefabs and the stored texture")
	check(source.contains("ArtistTintedFloor"), "the tinted material is saved with the scene")
	var reloaded := ResourceLoader.load(EDITED_SCENE, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	check(reloaded != null, "the edited room reloads")
	if reloaded == null:
		return
	var copy = reloaded.instantiate()
	var copy_floor := (copy.get_node("Art/Floor") as MeshInstance3D).material_override as StandardMaterial3D
	check(copy_floor != null and near_color(copy_floor.albedo_color, Color(1.0, 0.35, 0.3)), "the floor tint survives save / reload")
	check(copy_floor != null and copy_floor.albedo_texture != null and copy_floor.albedo_texture.resource_path == FLOOR_TEXTURE,
		"the floor keeps the stored texture")
	check(copy_floor != null and copy_floor.uv1_scale == Vector3(24.0, 18.0, 1.0)
		and copy_floor.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS, "the authored UV and filter survive")
	var copy_west := copy.get_node("Art/Columns/ColumnWest1") as Node3D
	check(copy_west.scene_file_path == STUMP_SCENE and near(copy_west.position, Vector3(-40, 0, -26)), "the swapped prefab survives at its foot")
	var copy_east := copy.get_node("Art/Columns/ColumnEast1") as Node3D
	check(copy_east.scene_file_path == "" and mesh_of(copy_east).mesh is SphereMesh and near(copy_east.position, Vector3(40, 0, -26)),
		"the custom shape survives at its foot")
	check((copy.get_node("Art/Columns/ColumnEast2") as Node3D).scene_file_path == COLUMN_SCENE, "untouched columns stay prefab instances")
	check(copy.get_node("Art/Columns").get_child_count() == 10, "still ten column slots")
	check(String(copy.validate_area(cistern_definition())) == "", "the reloaded room still validates")
	copy.free()
	# The real runtime path: controller -> validate -> bind -> tree -> _ready.
	var definition := cistern_definition()
	definition.visual_scene_path = EDITED_SCENE
	var controller = new_controller()
	var visual: Variant = controller.instantiate_visual(definition)
	check(visual is Node3D, "the controller accepts the edited room")
	if not (visual is Node3D):
		controller.free()
		return
	var room := visual as Node3D
	var floor_before := (room.get_node("Art/Floor") as MeshInstance3D).material_override
	room.call("bind_area", definition, null)
	holder.add_child(room)
	await frames(4)
	await physics(4)
	var floor_after := (room.get_node("Art/Floor") as MeshInstance3D).material_override as StandardMaterial3D
	check(floor_after == floor_before and near_color(floor_after.albedo_color, Color(1.0, 0.35, 0.3)), "_ready keeps the artist's floor material")
	check(floor_after.uv1_scale == Vector3(24.0, 18.0, 1.0) and floor_after.albedo_texture.resource_path == FLOOR_TEXTURE, "_ready keeps UV and texture")
	check((room.get_node("Art/Columns/ColumnWest1") as Node3D).scene_file_path == STUMP_SCENE, "the swapped prefab is in the running room")
	check(mesh_of(room.get_node("Art/Columns/ColumnEast1")).mesh is SphereMesh, "the custom shape is in the running room")
	check(near((room.get_node("Art/Columns/ColumnEast1") as Node3D).global_position, Vector3(40, 0, -2426)), "the custom shape stands at its world foot")
	check(near(room.global_position, WORLD_CENTER), "the edited room is bound to the world centre")
	var floor_hit := ray(Vector3(5, 6, -2400), Vector3(5, -6, -2400))
	check(not floor_hit.is_empty() and absf((floor_hit.position as Vector3).y) < 0.01, "the floor still collides at y 0")
	var wall_hit := ray(Vector3(0, 1, -2400), Vector3(70, 1, -2400))
	check(not wall_hit.is_empty() and absf((wall_hit.position as Vector3).x - 48.0) < 0.01, "the wall still collides at x 48")
	check(ray(Vector3(40, 1.2, -2432), Vector3(40, 1.2, -2420)).is_empty(), "the custom column shape added no collision")
	room.queue_free()
	controller.free()
	await frames(2)
	check(DirAccess.remove_absolute(ProjectSettings.globalize_path(EDITED_SCENE)) == OK, "the saved artist fixture is removed")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(OUTPUT_FOLDER))


# ------------------------------------------------------------------ travel --

func new_arena() -> Node:
	paused = false
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("debug_fixture", true)
	arena.set("debug_skip_encounters", true)
	arena.set("travel_fade_seconds", 0.0)
	for property: String in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 4242)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	arena.travel.debug_enabled = true
	return arena


func portal_nodes(node: Node, portal_script: Script, into: Array[Node]) -> void:
	for child in node.get_children():
		if child.get_script() == portal_script:
			into.append(child)
		portal_nodes(child, portal_script, into)


func _test_travel() -> void:
	begin("travel")
	var arena: Node = await new_arena()
	check(arena.get_area_id() == &"surface", "the run starts on the surface")
	var surface_visual: Node = arena.areas.current_visual
	check(arena.travel.debug_travel_now(true), "travel down commits")
	await frames(14)
	check(arena.get_area_id() == &"cistern" and int(arena.flow_state) == FLOW_PLAYING, "the player is in the Cistern and playing")
	var visual: Node3D = arena.areas.current_visual
	check(visual != null and visual.get_script() == load(CISTERN_SCRIPT), "the stored Cistern scene is the current visual")
	check(visual.scene_file_path == CISTERN_SCENE, "loaded from scenes/areas/cistern_area.tscn")
	check(near(visual.global_position, WORLD_CENTER) and int(visual.get("bind_count")) == 1, "bound once at the world centre")
	check(arena.areas.area_root_child_count() == 1, "AreaRoot holds exactly one visual")
	check(not is_instance_valid(surface_visual), "the surface visual was freed after the swap")
	var floors := 0
	var bodies: Array[Node] = []
	collision_nodes(arena.areas.area_root, bodies)
	for node in bodies:
		if node is StaticBody3D and node.name == "Floor":
			floors += 1
	check(floors == 1 and bodies.size() == 10, "one floor and four walls in the area (%d floors, %d collision nodes)" % [floors, bodies.size()])
	check(near(arena.player.global_position, WORLD_ARRIVAL + Vector3(0.0, ARRIVAL_HEIGHT, 0.0)), "the player lands on the arrival marker once")
	check(near((visual.get_node("Markers/ArrivalMarker") as Node3D).global_position, WORLD_ARRIVAL), "the arrival marker matches the landing point")
	check(near(arena.areas.portal.global_position, WORLD_PORTAL), "the ONE portal node stands on the portal marker")
	check(near((visual.get_node("Markers/PortalMarker") as Node3D).global_position, arena.areas.portal.global_position), "marker and portal agree")
	var portals: Array[Node] = []
	portal_nodes(arena, load(PORTAL_SCRIPT) as Script, portals)
	check(portals.size() == 1 and portals[0] == arena.areas.portal, "exactly one portal node exists (owned by the AreaController)")
	check(not (visual.get_node("Markers") as Node3D).visible, "the editor markers are invisible in the run")
	check(arena.areas.get_bounds() == WORLD_BOUNDS, "gameplay bounds are the definition's 96 x 72 room")
	check(int(arena.areas.layout_refusals) == 0, "the shipped room was never refused")
	var hit := ray(Vector3(10, 6, -2390), Vector3(10, -6, -2390))
	check(not hit.is_empty() and absf((hit.position as Vector3).y) < 0.01, "the arena's physics world has the Cistern floor at y 0")
	# Return travel.
	var cistern_visual := visual
	check(arena.travel.debug_travel_now(true), "travel back commits")
	await frames(14)
	check(arena.get_area_id() == &"surface" and int(arena.flow_state) == FLOW_PLAYING, "back on the surface")
	check(not is_instance_valid(cistern_visual), "the Cistern visual was freed")
	check(arena.areas.area_root_child_count() == 1, "AreaRoot again holds exactly one visual")
	check(int(arena.travel.travels_completed) == 2 and int(arena.travel.travel_failures) == 0, "two completed travels, no failure")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func _test_rollback() -> void:
	begin("rollback")
	var arena: Node = await new_arena()
	var surface_visual: Node3D = arena.areas.current_visual
	var walker: Node3D = arena.director.spawn_definition(load(WALKER), {}, arena.player.global_position + Vector3(6.0, 0.0, 6.0))
	if walker != null:
		walker.set_physics_process(false)
	await frames(2)
	var player_before: Vector3 = arena.player.global_position
	var cue_before: StringName = ga.get_current_music_cue()
	var loaded_before := int(arena.areas.visuals_loaded)
	var freed_before := int(arena.areas.visuals_freed)
	var enemies_before := int(arena.enemies.get_child_count())
	var cleared_before := int(arena.travel.enemies_cleared)
	# The controller's own copy of the Cistern definition now disagrees with
	# the stored walls: the travel must be refused before anything changes.
	var target: AreaDefinition = arena.areas.get_definition(&"cistern")
	var original_bounds := target.bounds
	target.bounds = Rect2(-50.0, -2436.0, 100.0, 72.0)
	check(arena.travel.debug_travel_now(true), "the travel commits")
	await frames(14)
	check(arena.get_area_id() == &"surface" and int(arena.flow_state) == FLOW_PLAYING, "the refused travel rolls back to the surface")
	check(arena.areas.current_visual == surface_visual and is_instance_valid(surface_visual) and surface_visual.is_inside_tree()
		and not surface_visual.is_queued_for_deletion(), "the surface visual was never deactivated or freed")
	check(arena.areas.area_root_child_count() == 1 and surface_visual.get_parent() == arena.areas.area_root, "AreaRoot still holds only the surface")
	check(int(arena.areas.visuals_loaded) == loaded_before and int(arena.areas.visuals_freed) == freed_before,
		"nothing was loaded into or freed from AreaRoot")
	check(int(arena.areas.layout_refusals) == 1 and String(arena.areas.last_refusal).contains("Wall"),
		"refused by the stored layout: " + String(arena.areas.last_refusal))
	check(int(arena.travel.travel_failures) == 1 and int(arena.travel.travels_completed) == 0, "counted as one failed travel")
	check(near(arena.player.global_position, player_before), "the player was never teleported")
	check(ga.get_current_music_cue() == cue_before, "the music cue is unchanged (%s)" % ga.get_current_music_cue())
	check(int(arena.travel.enemies_cleared) == cleared_before and int(arena.enemies.get_child_count()) == enemies_before,
		"transient actors were not cleared (the point of no return was never reached)")
	check(walker != null and is_instance_valid(walker) and walker.is_inside_tree(), "the surface enemy is still alive")
	check(arena.areas.model.current_area == &"surface", "the travel model stays on the surface")
	check(arena.areas.get_bounds() == Rect2(), "the surface stays unbounded")
	var portals: Array[Node] = []
	portal_nodes(arena, load(PORTAL_SCRIPT) as Script, portals)
	check(portals.size() == 1, "still exactly one portal node")
	var cistern_nodes := 0
	for child in (arena.areas.area_root as Node).get_children():
		if child.get_script() == load(CISTERN_SCRIPT):
			cistern_nodes += 1
	check(cistern_nodes == 0, "no Cistern floor was added next to the surface")
	var hit := ray(player_before + Vector3(0, 6, 0), player_before + Vector3(0, -6, 0))
	check(not hit.is_empty() and absf((hit.position as Vector3).y) < 0.3, "the surface ground still carries the player")
	await frames(4)
	check(arena.get_area_id() == &"surface" and arena.areas.area_root_child_count() == 1, "the rollback is stable")
	target.bounds = original_bounds
	check(arena.areas.get_definition(&"cistern").bounds == WORLD_BOUNDS, "the controller's definition is restored for teardown")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


# ------------------------------------------------------------------ freeze --

func _test_freeze() -> void:
	begin("freeze")
	var raw := load(CISTERN_DEFINITION) as AreaDefinition
	check(raw.id == &"cistern" and raw.visual_scene_path == CISTERN_SCENE, "cistern.tres id and scene path")
	check(raw.bounded and raw.bounds == WORLD_BOUNDS and is_equal_approx(raw.floor_y, 0.0), "cistern.tres bounds and floor")
	check(raw.portal_fixed and near(raw.portal_point, WORLD_PORTAL) and raw.portal_target == &"surface", "cistern.tres fixed return portal")
	check(raw.portal_style == &"stairs" and raw.portal_label == "world.return" and LocText.is_key(raw.portal_label)
		and LocText.source(raw.portal_label) == "RETURN", "cistern.tres portal style and label")
	check(raw.has_arrival_point and near(raw.arrival_point, WORLD_ARRIVAL), "cistern.tres arrival")
	check(not raw.oasis_allowed and raw.map != null and raw.map.id == &"sunken_cistern", "cistern.tres rules and map")
	var scarab := load("res://data/enemies/scarab.tres") as Resource
	var flank: Resource = scarab.get("flank_role")
	check(flank != null and is_equal_approx(float(flank.get("approach_speed")), 7.2), "Scarabs flank at 7.2 m/s")
	check(is_equal_approx(float(scarab.get("movement_speed")), 6.5), "Scarab base movement 6.5 m/s")
	var trial := (load("res://scripts/challenges/cistern_challenge.gd") as GDScript).get_script_constant_map()
	check(int(trial.get("PRESSURE_CAP", -1)) == 240, "the trial pressure cap is 240")
	check(str(trial.get("PRESSURE_TIERS", [])) == str([30, 60, 120, 240]), "the trial pressure tiers are 30 / 60 / 120 / 240")
	var economy := (load("res://scripts/economy/meta_economy_rules.gd") as GDScript).get_script_constant_map()
	var coins: Dictionary = economy.get("TRIAL_COINS", {})
	var points: Dictionary = economy.get("TRIAL_POINTS", {})
	check(int(coins.get(&"cistern_trial", -1)) == 100, "the Cistern trial pays 100 Coins")
	check(int(points.get(&"cistern_trial", -1)) == 2, "the Cistern trial pays 2 Skill Points")
	var controller := (load(AREA_CONTROLLER_SCRIPT) as GDScript).get_script_constant_map()
	check(is_equal_approx(float(controller.get("ARRIVAL_WALL_MARGIN", 0.0)), 3.0) and is_equal_approx(float(controller.get("ARRIVAL_HEIGHT", 0.0)), 0.05),
		"arrival margin and height unchanged")
	var rules := load("res://data/run/standard_quicksand_rules.tres") as Resource
	check(is_equal_approx(float(rules.get("portal_radius")), 1.8) and is_equal_approx(float(rules.get("arrival_distance")), 5.0),
		"portal radius 1.8 m and arrival distance 5 m")
	var map_resource := load("res://data/maps/sunken_cistern.tres") as Resource
	check(String(map_resource.get("music_cue")) == "cistern_depths", "the Cistern music cue")
