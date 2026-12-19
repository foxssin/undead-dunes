extends Node3D

const STRIPS := preload("res://assets/sprites/passives/companions.tres")


# ---------------------------------------------------------------------------
# ScrapGuardiansView: the presentation of the Scrap Guardians passive
# (docs/ARCHITECTURE.md "Passives"). Presentation only: it never decides a
# block. The effect hands it the SAME shield centres it sweeps and the true
# block points, so what is seen is what blocks.
#
# FIXED BUDGETS (created once in _ready, reused, never grown):
#   MAX_SHIELDS (3)   upright pixel scrap shields (billboards): rustic silver
#                     plate, bronze rim and patch, dark rivets, a one-pixel
#                     dark contour for contrast on bright sand
#   MAX_SPARKS (4)    short metallic block sparks, round-robin
# READY vs EMPTY: with a charge every shield is drawn at full brightness;
# while the shared pool is empty every shield is visibly DIMMED (grey, half
# transparent) and blocks nothing. No permanent invisible circle exists:
# only drawn shields block.
# The body uses an imported sprite shared by all instances. The node is
# owned by the run's PassiveController and freed with the scene; clear()
# hides everything (travel, result).
# ---------------------------------------------------------------------------

# SHARED GEOMETRY (ProjectileKernel.physical_pixel_size): the shield sprite's
# larger texture dimension (13 px incl. its dark contour; no padding beyond
# it) spans exactly 2 x Rules.SHIELD_RADIUS, the radius the effect sweeps, so
# a radius edit resizes the drawn plate with the hit sphere. Decorative
# sparks use the world grid independently of the block radius.

const ART: Texture2D = preload("res://assets/sprites/passives/shield.tres")
const Rules := preload("res://scripts/passives/scrap_guardians_rules.gd")
const Kernel := preload("res://scripts/combat/projectile_kernel.gd")
const MAX_SHIELDS := 3
const MAX_SPARKS := 4
const SPARK_SECONDS := 0.18
const SILVER := Color(0.76, 0.78, 0.8)
const PALE := Color(0.96, 0.97, 0.92)
const BRONZE := Color(0.72, 0.5, 0.26)
const RIVET := Color(0.24, 0.16, 0.1)
const SPARK := Color(1.0, 0.93, 0.62)
const CONTOUR := Color(0.04, 0.05, 0.09, 1.0)
const READY_TINT := Color(1.0, 1.0, 1.0, 1.0)
const EMPTY_TINT := Color(0.42, 0.42, 0.48, 0.5)

var shields: Array[Sprite3D] = []
var sparks: Array[Sprite3D] = []
var spark_ages: PackedFloat32Array = PackedFloat32Array()
var _next_spark: int = 0
# Diagnostics.
var shown_shields: int = 0
var armed_look := true
var sparks_shown: int = 0


static func shield_pixel_size(radius: float = Rules.SHIELD_RADIUS) -> float:
	# The shield texture's larger dimension maps to the physical diameter.
	return Kernel.physical_pixel_size(ART.get_size(), radius)


func shield_extent() -> float:
	# The drawn size (m) of a shield sprite's larger dimension (tests): equals
	# 2 x Rules.SHIELD_RADIUS.
	if shields.is_empty() or shields[0].texture == null:
		return 0.0
	return Kernel.drawn_extent(shields[0].texture.get_size(), shields[0].pixel_size) * shields[0].scale.y


func _ready() -> void:
	name = "ScrapGuardiansView"
	top_level = true
	var plate := ART
	# The native art spans 0.65 m. Fit only the collision plate to 0.64 m.
	var plate_scale := shield_pixel_size() / WorldPixel.SIZE
	for index in range(MAX_SHIELDS):
		var sprite := _billboard(plate)
		sprite.scale = Vector3.ONE * plate_scale
		sprite.name = "Shield%d" % index
		add_child(sprite)
		shields.append(sprite)
	var flash := STRIPS.regions[&"scrap"]
	spark_ages.resize(MAX_SPARKS)
	for index in range(MAX_SPARKS):
		var sprite := _billboard(flash)
		sprite.name = "Spark%d" % index
		add_child(sprite)
		sparks.append(sprite)
		spark_ages[index] = -1.0


func show_shields(positions: Array[Vector3], armed: bool) -> void:
	shown_shields = mini(positions.size(), MAX_SHIELDS)
	armed_look = armed
	for index in range(shields.size()):
		var sprite := shields[index]
		if index >= shown_shields:
			sprite.visible = false
			continue
		sprite.global_position = positions[index]
		sprite.modulate = READY_TINT if armed else EMPTY_TINT
		sprite.visible = true


func spark(at: Vector3) -> void:
	if sparks.is_empty():
		return
	var sprite := sparks[_next_spark]
	spark_ages[_next_spark] = 0.0
	_next_spark = (_next_spark + 1) % sparks.size()
	sprite.global_position = at
	sprite.modulate = Color(1, 1, 1, 1)
	sprite.scale = Vector3.ONE
	sprite.visible = true
	sparks_shown += 1


func advance(delta: float) -> void:
	for index in range(sparks.size()):
		if spark_ages[index] < 0.0:
			continue
		spark_ages[index] += delta
		var sprite := sparks[index]
		if spark_ages[index] >= SPARK_SECONDS:
			spark_ages[index] = -1.0
			sprite.visible = false
		else:
			var progress := spark_ages[index] / SPARK_SECONDS
			sprite.modulate.a = 1.0 - progress
			sprite.scale = Vector3.ONE * (1.0 + 0.6 * progress)


func clear() -> void:
	shown_shields = 0
	for sprite in shields:
		sprite.visible = false
	for index in range(sparks.size()):
		spark_ages[index] = -1.0
		sparks[index].visible = false


func visible_nodes() -> Array[Node3D]:
	var result: Array[Node3D] = []
	for group: Array[Sprite3D] in [shields, sparks]:
		for sprite in group:
			if sprite.visible:
				result.append(sprite)
	return result


func visible_shields() -> int:
	var count := 0
	for sprite in shields:
		if sprite.visible:
			count += 1
	return count


func visible_sparks() -> int:
	var count := 0
	for sprite in sparks:
		if sprite.visible:
			count += 1
	return count


func pool_size() -> int:
	return shields.size() + sparks.size()


func _billboard(texture: Texture2D) -> Sprite3D:
	var sprite := Sprite3D.new()
	sprite.texture = texture
	sprite.pixel_size = WorldPixel.SIZE
	sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	sprite.shaded = false
	sprite.double_sided = true
	sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sprite.visible = false
	return sprite


static func shield_image() -> Image:
	return ART.get_image()


static func spark_image() -> Image:
	return STRIPS.regions[&"scrap"].get_image()
