extends Node3D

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
# Textures are tiny images generated here (no external asset). The node is
# owned by the run's PassiveController and freed with the scene; clear()
# hides everything (travel, result).
# ---------------------------------------------------------------------------

# SHARED GEOMETRY (ProjectileKernel.physical_pixel_size): the shield sprite's
# larger texture dimension (14 px incl. its dark contour; no padding beyond
# it) spans exactly 2 x Rules.SHIELD_RADIUS, the radius the effect sweeps, so
# a radius edit resizes the drawn plate with the hit sphere. The block sparks
# are decorative and use the same pixel size.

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
# The pixel size every shield / spark sprite uses (derived in _ready).
var pixel: float = 0.0


static func shield_pixel_size(radius: float = Rules.SHIELD_RADIUS) -> float:
	# The shield texture's larger dimension maps to the physical diameter.
	var image := shield_image()
	return Kernel.physical_pixel_size(Vector2(image.get_width(), image.get_height()), radius)


func shield_extent() -> float:
	# The drawn size (m) of a shield sprite's larger dimension (tests): equals
	# 2 x Rules.SHIELD_RADIUS.
	if shields.is_empty() or shields[0].texture == null:
		return 0.0
	return Kernel.drawn_extent(shields[0].texture.get_size(), shields[0].pixel_size) * shields[0].scale.y


func _ready() -> void:
	name = "ScrapGuardiansView"
	top_level = true
	var image := shield_image()
	var plate := ImageTexture.create_from_image(image)
	pixel = Kernel.physical_pixel_size(Vector2(image.get_width(), image.get_height()), Rules.SHIELD_RADIUS)
	for index in range(MAX_SHIELDS):
		var sprite := _billboard(plate)
		sprite.name = "Shield%d" % index
		add_child(sprite)
		shields.append(sprite)
	var flash := ImageTexture.create_from_image(spark_image())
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
	sprite.pixel_size = pixel
	sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	sprite.shaded = false
	sprite.double_sided = true
	sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sprite.visible = false
	return sprite


static func shield_image() -> Image:
	# 12 x 14: a dented heater shield of scrap: silver plate with pale glints,
	# a bronze rim and riveted bronze patch, dark rivets; dark contour in the
	# transparent padding around it.
	var rows: Array[String] = [
		"............",
		"..BBBBBBBB..",
		".BSSSPSSSSB.",
		".BSPSSSDSSB.",
		".BSSSSSSSSB.",
		".BSDSSSSPSB.",
		".BBBDBBDBBB.",
		".BSSSSDSSSB.",
		"..BSSSSSSB..",
		"..BSPSSSSB..",
		"...BSSSSB...",
		"....BSSB....",
		".....BB.....",
		"............",
	]
	return _from_rows(rows)


static func spark_image() -> Image:
	# 7 x 7: a bright metallic star with bronze flecks.
	var rows: Array[String] = [
		"...W...",
		".B.W.B.",
		"..WWW..",
		"WWWWWWW",
		"..WWW..",
		".B.W.B.",
		"...W...",
	]
	return _from_rows(rows)


static func _from_rows(rows: Array[String]) -> Image:
	var height := rows.size()
	var width := rows[0].length()
	var image := Image.create(width, height, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for y in range(height):
		var row := rows[y]
		for x in range(row.length()):
			match row[x]:
				"S":
					image.set_pixel(x, y, SILVER)
				"P":
					image.set_pixel(x, y, PALE)
				"B":
					image.set_pixel(x, y, BRONZE)
				"D":
					image.set_pixel(x, y, RIVET)
				"W":
					image.set_pixel(x, y, SPARK)
	_add_contour(image)
	return image


static func _add_contour(image: Image) -> void:
	var width := image.get_width()
	var height := image.get_height()
	var edge: Array[Vector2i] = []
	for y in range(height):
		for x in range(width):
			if image.get_pixel(x, y).a > 0.0:
				continue
			var touches := false
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var nx := x + dx
					var ny := y + dy
					if (dx != 0 or dy != 0) and nx >= 0 and ny >= 0 and nx < width and ny < height \
							and image.get_pixel(nx, ny).a > 0.0:
						touches = true
			if touches:
				edge.append(Vector2i(x, y))
	for point in edge:
		image.set_pixelv(point, CONTOUR)
