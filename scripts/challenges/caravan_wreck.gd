class_name CaravanWreck
extends Node3D

# ---------------------------------------------------------------------------
# CaravanWreck: the TEMPORARY procedural placeholder of the Abandoned Caravan
# site (final pixel art: Jean-Luc; assign IdentityEncounterDefinition
# .site_scene to replace it). A half-buried, damaged covered wagon whose main
# silhouette reads as a wrecked wagon from the tilted game camera:
#   Body      a load bed pitched nose-down into the sand, side boards (the
#             lantern side broken), tail and front boards
#   Wheels    one wheel half-buried, one sunk to the hub, one standing at an
#             angle and one torn off and lying flat beside the wagon, each a
#             rim, four spokes and a hub
#   Axle      the front axle snapped in two, the drawbar dug into the sand
#   Ribs      four canvas hoops; one broken, one leaning
#   Canvas    torn sheets left on the far side, a flap hanging from a rib and
#             a sheet lying in the sand
#   Lantern   a post on the near side with a hanging lantern: cold (dark
#             glass) until set_lantern_lit(true)
#   Supplies  crates (one smashed), a barrel on its side, a sack, a water skin
#             and loose planks
#   Sand      low sand drifts burying the front corner and the far side
# LOCAL FRAME: +X is the wagon's length (front), +Z the NEAR side facing the
# lantern circle; the encounter rotates the node so +Z points at the circle.
#
# PRESENTATION CONVENTIONS (same as every other world site)
# Code-built meshes from the shared immutable geometry cache, cast_shadow
# OFF, ground contact through ONE shared pixel shadow quad (PixelShadows),
# unshaded emissive parts only for the lit lantern. No smooth blob shadow,
# no light that casts shadows.
#
# OBSTACLE
# Only the wagon body is solid: one StaticBody3D box on world layer 1 (like a
# cactus), so terrain steering routes enemies around it, the player cannot
# walk through it and placement probes (spawns, chests, stations) avoid it.
# Supplies, the lantern post and the detached wheel are decoration only. The
# encounter disables the box while its area is not the current one.
# ---------------------------------------------------------------------------

const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")
const WORLD_LAYER := 1

@export_group("Shape")
@export var body_length: float = 2.8
@export var body_width: float = 1.5
@export var bed_height: float = 0.62
@export var sink_depth: float = 0.32
@export var pitch_degrees: float = 9.0
@export var roll_degrees: float = 4.0
@export var wheel_radius: float = 0.55
@export var rib_count: int = 4
@export var lantern_offset: Vector3 = Vector3(0.95, 0.0, 1.25)

@export_group("Colors")
@export var wood_color: Color = Color(0.43, 0.29, 0.17)
@export var dark_wood_color: Color = Color(0.3, 0.2, 0.12)
@export var canvas_color: Color = Color(0.82, 0.76, 0.62)
@export var iron_color: Color = Color(0.28, 0.27, 0.27)
@export var sand_color: Color = Color(0.84, 0.69, 0.45)
@export var lantern_cold_color: Color = Color(0.32, 0.27, 0.18)
@export var lantern_lit_color: Color = Color(1.0, 0.78, 0.35)

@export_group("Obstacle")
@export var obstacle_padding: Vector3 = Vector3(0.1, 0.0, 0.2)
@export var obstacle_height: float = 1.3

var _materials: Dictionary = {}
var _lantern_glass: MeshInstance3D
var _lantern_flame: MeshInstance3D
var _lantern_glow: MeshInstance3D
var _lantern_root: Node3D
var _obstacle: StaticBody3D
var _shape: CollisionShape3D
var _lit := false
var _built := false


func _ready() -> void:
	build()


func build() -> void:
	if _built:
		return
	_built = true
	var length := clampf(body_length, 1.6, 4.5)
	var width := clampf(body_width, 0.9, 2.4)
	PixelShadows.add_to(self, Vector2(length + 1.0, width + 1.3))
	_build_body(length, width)
	_build_wheels(length, width)
	_build_sand(length, width)
	_build_lantern()
	_build_supplies(length, width)
	_build_obstacle(length, width)
	set_lantern_lit(_lit)


# ------------------------------------------------------------------- api --

func set_lantern_lit(lit: bool) -> void:
	_lit = lit
	if _lantern_glass == null:
		return
	_lantern_glass.material_override = _material(lantern_lit_color if lit else lantern_cold_color, lit)
	_lantern_flame.visible = lit
	_lantern_glow.visible = lit


func is_lantern_lit() -> bool:
	return _lit


func get_lantern_point() -> Vector3:
	return _lantern_root.global_position if _lantern_root != null else global_position


func set_obstacle_enabled(enabled: bool) -> void:
	# Deferred: may be called from physics callbacks (area changes).
	if _shape != null:
		_shape.set_deferred("disabled", not enabled)


func is_obstacle_enabled() -> bool:
	return _shape != null and not _shape.disabled


func get_obstacle_body() -> StaticBody3D:
	return _obstacle


func footprint_radius() -> float:
	return 0.5 * Vector2(clampf(body_length, 1.6, 4.5), clampf(body_width, 0.9, 2.4)).length() + 0.35


func silhouette_report() -> Dictionary:
	# Structural facts for the rendered/headless fixtures (never gameplay).
	return {
		"wheels": _count(^"Wheels"),
		"spokes": _count_named(^"Wheels", "Spoke"),
		"ribs": _count(^"Body/Ribs"),
		"canvas": _count(^"Body/Canvas") + _count(^"Ground/Canvas"),
		"supplies": _count(^"Supplies"),
		"sand": _count(^"Sand"),
		"length": clampf(body_length, 1.6, 4.5),
		"width": clampf(body_width, 0.9, 2.4),
		"height": bed_height - sink_depth + 0.45 + 0.5 * clampf(body_width, 0.9, 2.4),
		"sink": sink_depth,
		"pitch": pitch_degrees,
		"lit": _lit,
		"obstacle": is_obstacle_enabled(),
	}


# ----------------------------------------------------------------- build --

func _build_body(length: float, width: float) -> void:
	var body := _group(self, "Body", Vector3(0.0, bed_height - sink_depth, 0.0))
	# Nose-down into the sand and rolled slightly towards the far side.
	body.rotation = Vector3(deg_to_rad(-roll_degrees), 0.0, deg_to_rad(-pitch_degrees))
	var wood := _material(wood_color)
	var dark := _material(dark_wood_color)
	_part(body, SharedGeometry.box(Vector3(length, 0.12, width)), Vector3.ZERO, dark)
	# Far side board intact, near (lantern) side board broken off midway.
	_part(body, SharedGeometry.box(Vector3(length, 0.38, 0.07)), Vector3(0.0, 0.25, -width * 0.5), wood)
	_part(body, SharedGeometry.box(Vector3(length * 0.55, 0.38, 0.07)),
		Vector3(-length * 0.22, 0.25, width * 0.5), wood)
	var snapped_board := _part(body, SharedGeometry.box(Vector3(length * 0.2, 0.3, 0.07)),
		Vector3(length * 0.12, 0.18, width * 0.5 + 0.03), wood)
	snapped_board.rotation = Vector3(0.0, 0.15, 0.55)
	_part(body, SharedGeometry.box(Vector3(0.07, 0.38, width)), Vector3(-length * 0.5, 0.25, 0.0), wood)
	_part(body, SharedGeometry.box(Vector3(0.07, 0.5, width)), Vector3(length * 0.5, 0.3, 0.0), wood)
	# Canvas hoops: half circles over the bed.
	var ribs := _group(body, "Ribs", Vector3.ZERO)
	var count := clampi(rib_count, 3, 6)
	var radius := width * 0.5 + 0.02
	for index in range(count):
		var x := lerpf(-length * 0.42, length * 0.42, float(index) / float(count - 1))
		var rib := _group(ribs, "Rib%d" % index, Vector3(x, 0.42, 0.0))
		var segments := 7
		var broken := index == count - 2
		if index == count - 1:
			# The front hoop leans back, torn loose on one side.
			rib.rotation.z = 0.32
		for segment in range(segments):
			if broken and segment >= 3:
				continue
			var angle := PI * (float(segment) + 0.5) / float(segments)
			var piece := _part(rib, SharedGeometry.box(Vector3(0.06, PI * radius / float(segments) + 0.02, 0.06)),
				Vector3(0.0, sin(angle) * radius, cos(angle) * radius), wood)
			# The box's long (Y) axis follows the hoop's tangent.
			piece.rotation.x = -angle
	# Torn canvas: sheets left on the far side, a flap hanging on the near side.
	var canvas := _group(body, "Canvas", Vector3.ZERO)
	var cloth := _material(canvas_color)
	var span := length * 0.62
	for step in range(3):
		var angle := PI * (0.62 + 0.13 * float(step))
		var sheet := _part(canvas, SharedGeometry.box(Vector3(span - 0.25 * float(step), 0.035, PI * radius / 7.0 + 0.08)),
			Vector3(-length * 0.12 + 0.12 * float(step), 0.42 + sin(angle) * radius, cos(angle) * radius), cloth)
		# The thin sheet's normal (Y) points away from the hoop's axis.
		sheet.rotation.x = PI * 0.5 - angle
	var flap := _part(canvas, SharedGeometry.box(Vector3(0.55, 0.03, 0.75)),
		Vector3(-length * 0.15, 0.55, width * 0.5 + 0.06), cloth)
	flap.rotation = Vector3(1.25, 0.2, 0.15)
	var shred := _part(canvas, SharedGeometry.box(Vector3(0.3, 0.025, 0.5)),
		Vector3(length * 0.2, 0.62, -width * 0.5 - 0.05), cloth)
	shred.rotation = Vector3(-1.1, -0.3, 0.1)
	# A sheet torn off, lying in the sand behind the wagon.
	var ground := _group(self, "Ground", Vector3.ZERO)
	var ground_canvas := _group(ground, "Canvas", Vector3.ZERO)
	var fallen := _part(ground_canvas, SharedGeometry.box(Vector3(1.1, 0.025, 0.8)),
		Vector3(-length * 0.5 - 0.7, 0.03, -width * 0.5 - 0.2), cloth)
	fallen.rotation.y = 0.5
	# Drawbar dug into the sand and the snapped front axle.
	var iron := _material(iron_color)
	var drawbar := _part(ground, SharedGeometry.box(Vector3(1.4, 0.08, 0.08)),
		Vector3(length * 0.5 + 0.55, 0.16, 0.12), wood)
	drawbar.rotation = Vector3(0.0, 0.25, -0.2)
	var axle_a := _part(ground, SharedGeometry.cylinder(0.05, 0.05, width * 0.55, 6),
		Vector3(length * 0.36, 0.24, -width * 0.22), iron)
	axle_a.rotation = Vector3(PI * 0.5, 0.0, 0.18)
	var axle_b := _part(ground, SharedGeometry.cylinder(0.05, 0.05, width * 0.45, 6),
		Vector3(length * 0.42, 0.12, width * 0.38), iron)
	axle_b.rotation = Vector3(PI * 0.5 + 0.5, 0.3, 0.0)


func _build_wheels(length: float, width: float) -> void:
	var wheels := _group(self, "Wheels", Vector3.ZERO)
	var r := clampf(wheel_radius, 0.3, 0.9)
	var near := width * 0.5 + 0.1
	# Rear far wheel: half buried. Rear near wheel: standing, tilted.
	_wheel(wheels, "WheelRearFar", Vector3(-length * 0.32, r - sink_depth * 0.9, -near), Vector3(0.0, 0.0, 0.0), r)
	_wheel(wheels, "WheelRearNear", Vector3(-length * 0.32, r - sink_depth * 0.4, near), Vector3(0.12, 0.0, 0.0), r)
	# Front far wheel: sunk to the hub under the nose.
	_wheel(wheels, "WheelFrontFar", Vector3(length * 0.33, r * 0.45 - sink_depth, -near), Vector3(-0.1, 0.1, 0.0), r)
	# Front near wheel: torn off, lying flat in the sand beside the wagon.
	_wheel(wheels, "WheelLoose", Vector3(length * 0.55, 0.07, near + 0.85), Vector3(PI * 0.5 - 0.08, 0.3, 0.0), r)


func _wheel(parent: Node3D, node_name: String, offset: Vector3, tilt: Vector3, r: float) -> void:
	var wheel := _group(parent, node_name, offset)
	wheel.rotation = tilt
	var wood := _material(dark_wood_color)
	var iron := _material(iron_color)
	# Rim upright in the XY plane (axle along Z).
	var rim := _part(wheel, SharedGeometry.torus(r - 0.07, r, 16, 6), Vector3.ZERO, iron)
	rim.rotation.x = PI * 0.5
	for spoke in range(4):
		var piece := _part(wheel, SharedGeometry.box(Vector3(0.05, r * 1.9, 0.05)), Vector3.ZERO, wood)
		piece.name = "Spoke%d" % spoke
		piece.rotation.z = PI * 0.25 * float(spoke)
	var hub := _part(wheel, SharedGeometry.cylinder(0.09, 0.09, 0.18, 8), Vector3.ZERO, iron)
	hub.rotation.x = PI * 0.5


func _build_sand(length: float, width: float) -> void:
	var sand := _group(self, "Sand", Vector3.ZERO)
	var material := _material(sand_color)
	var drift_a := _part(sand, SharedGeometry.sphere(1.0, 2.0), Vector3(length * 0.48, 0.0, -0.1), material)
	drift_a.scale = Vector3(0.95, 0.32, 1.15)
	var drift_b := _part(sand, SharedGeometry.sphere(1.0, 2.0), Vector3(-length * 0.1, 0.0, -width * 0.55), material)
	drift_b.scale = Vector3(1.6, 0.22, 0.55)
	var drift_c := _part(sand, SharedGeometry.sphere(1.0, 2.0), Vector3(-length * 0.45, 0.0, -width * 0.35), material)
	drift_c.scale = Vector3(0.7, 0.26, 0.6)


func _build_lantern() -> void:
	var wood := _material(wood_color)
	var iron := _material(iron_color)
	var post_root := _group(self, "LanternPost", Vector3(lantern_offset.x, 0.0, lantern_offset.z))
	post_root.rotation.z = -0.08
	_part(post_root, SharedGeometry.box(Vector3(0.08, 1.55, 0.08)), Vector3(0.0, 0.77, 0.0), wood)
	_part(post_root, SharedGeometry.box(Vector3(0.42, 0.05, 0.05)), Vector3(-0.18, 1.5, 0.0), wood)
	_lantern_root = _group(post_root, "Lantern", Vector3(-0.34, 1.27, 0.0))
	_part(_lantern_root, SharedGeometry.box(Vector3(0.02, 0.18, 0.02)), Vector3(0.0, 0.12, 0.0), iron)
	_part(_lantern_root, SharedGeometry.box(Vector3(0.2, 0.04, 0.2)), Vector3(0.0, 0.12, 0.0), iron)
	_part(_lantern_root, SharedGeometry.box(Vector3(0.2, 0.04, 0.2)), Vector3(0.0, -0.13, 0.0), iron)
	_lantern_glass = _part(_lantern_root, SharedGeometry.box(Vector3(0.15, 0.22, 0.15)), Vector3.ZERO,
		_material(lantern_cold_color))
	_lantern_glass.name = "Glass"
	_lantern_flame = _part(_lantern_root, SharedGeometry.sphere(0.05, 0.12), Vector3.ZERO,
		_material(Color(1.0, 0.95, 0.7), true))
	_lantern_flame.name = "Flame"
	# A flat pool of lamplight on the sand under the lantern (not a shadow).
	_lantern_glow = _part(post_root, SharedGeometry.cylinder(1.1, 1.1, 0.01, 20), Vector3(-0.34, 0.03, 0.0),
		_material(Color(lantern_lit_color.r, lantern_lit_color.g, lantern_lit_color.b, 0.16), true))
	_lantern_glow.name = "LampLight"


func _build_supplies(length: float, width: float) -> void:
	var supplies := _group(self, "Supplies", Vector3.ZERO)
	var wood := _material(wood_color)
	var dark := _material(dark_wood_color)
	var cloth := _material(Color(0.66, 0.58, 0.42))
	var crate := _part(supplies, SharedGeometry.box(Vector3(0.5, 0.4, 0.45)),
		Vector3(-length * 0.5 - 0.55, 0.2, width * 0.5 + 0.25), wood)
	crate.rotation.y = 0.4
	crate.name = "Crate"
	var smashed := _part(supplies, SharedGeometry.box(Vector3(0.45, 0.06, 0.4)),
		Vector3(-length * 0.5 - 0.35, 0.03, width * 0.5 + 0.95), dark)
	smashed.rotation = Vector3(0.0, -0.3, 0.12)
	smashed.name = "SmashedCrate"
	var barrel := _part(supplies, SharedGeometry.cylinder(0.24, 0.24, 0.6, 10),
		Vector3(length * 0.05, 0.24, width * 0.5 + 1.25), dark)
	barrel.rotation = Vector3(PI * 0.5, 0.0, 0.6)
	barrel.name = "Barrel"
	var sack := _part(supplies, SharedGeometry.sphere(0.25, 0.5), Vector3(-length * 0.15, 0.13, width * 0.5 + 0.7), cloth)
	sack.scale = Vector3(1.25, 0.6, 0.9)
	sack.name = "Sack"
	var skin := _part(supplies, SharedGeometry.sphere(0.15, 0.3), Vector3(length * 0.32, 0.08, width * 0.5 + 0.55),
		_material(Color(0.45, 0.32, 0.2)))
	skin.scale = Vector3(1.4, 0.5, 0.8)
	skin.name = "WaterSkin"
	for plank in range(3):
		var board := _part(supplies, SharedGeometry.box(Vector3(0.7, 0.04, 0.12)),
			Vector3(-0.4 + 0.45 * float(plank), 0.02, width * 0.5 + 1.75 + 0.1 * float(plank)), wood)
		board.rotation.y = 0.7 * float(plank) - 0.5
		board.name = "Plank%d" % plank


func _build_obstacle(length: float, width: float) -> void:
	_obstacle = StaticBody3D.new()
	_obstacle.name = "Obstacle"
	_obstacle.collision_layer = WORLD_LAYER
	_obstacle.collision_mask = 0
	add_child(_obstacle)
	_shape = CollisionShape3D.new()
	_shape.name = "Shape"
	var box := BoxShape3D.new()
	box.size = Vector3(length + obstacle_padding.x, clampf(obstacle_height, 0.6, 2.5), width + obstacle_padding.z)
	_shape.shape = box
	_shape.position = Vector3(0.0, box.size.y * 0.5, 0.0)
	_obstacle.add_child(_shape)


# ------------------------------------------------------------- helpers --

func _group(parent: Node3D, node_name: String, offset: Vector3) -> Node3D:
	var node := Node3D.new()
	node.name = node_name
	node.position = offset
	parent.add_child(node)
	return node


func _part(parent: Node3D, mesh: Mesh, offset: Vector3, material: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.material_override = material
	part.position = offset
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(part)
	return part


func _material(color: Color, unshaded: bool = false) -> StandardMaterial3D:
	# One material per colour and shading per wreck (never edited afterwards).
	var key := "%s|%s" % [color.to_html(true), unshaded]
	if _materials.has(key):
		return _materials[key]
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	if color.a < 0.999:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if unshaded:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_materials[key] = material
	return material


func _count(path: NodePath) -> int:
	var node := get_node_or_null(path)
	return node.get_child_count() if node != null else 0


func _count_named(path: NodePath, prefix: String) -> int:
	var node := get_node_or_null(path)
	if node == null:
		return 0
	var total := 0
	for child in node.get_children():
		for part in child.get_children():
			if String(part.name).begins_with(prefix):
				total += 1
	return total
