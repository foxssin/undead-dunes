extends Node3D

# ---------------------------------------------------------------------------
# SentinelRevolversView: the presentation of the Sentinel Revolvers passive
# (docs/ARCHITECTURE.md "Passives", "Passive formation"). Presentation only:
# it never decides a shot or a hit. The effect hands it the SAME revolver
# pivots it fires from, their on-screen aim angles and recoil, the camera
# basis, the SAME projectile positions it sweeps and the true impact points,
# so what is seen is what shoots and hits.
#
# FIXED BUDGETS (created once in _ready, reused, never grown):
#   MAX_REVOLVERS (2)     camera-facing pixel revolvers (Rules.PIXEL per texel,
#                         the hero's pixel size) rotated in the screen plane to
#                         their aim; the barrel runs along the texture's centre
#                         row, so the drawn tip is pivot + Rules.BARREL_REACH
#                         along the aim (minus the recoil); pointing left they
#                         are flipped so the grip stays down (brass body, azure
#                         spectral muzzle, a one-pixel dark contour)
#   MAX_PROJECTILES (16)  flat azure tracers with a pale core, one per live
#                         shot slot of the effect (slot index = sprite index)
#   MAX_MUZZLES (2)       one short muzzle flash per revolver, centred on the
#                         true shot origin (the barrel tip)
#   MAX_IMPACTS (6)       short impact sparks, round-robin
# Player colour: brass + azure (Warden Blades are teal, enemy threats are
# green / red), readable on bright sand thanks to the dark contour.
# Textures are tiny images generated here (no external asset). The node is
# owned by the run's PassiveController and freed with the scene; clear()
# hides everything (travel, result).
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const Formation := preload("res://scripts/passives/passive_formation.gd")
const MAX_REVOLVERS := 2
const MAX_PROJECTILES := 16
const MAX_MUZZLES := 2
const MAX_IMPACTS := 6
const MUZZLE_SECONDS := 0.09
const IMPACT_SECONDS := 0.14
const PIXEL := 0.045
const BRASS := Color(0.93, 0.74, 0.32)
const BRASS_DARK := Color(0.6, 0.4, 0.16)
const AZURE := Color(0.42, 0.74, 1.0)
const PALE := Color(0.9, 0.97, 1.0)
const GRIP := Color(0.42, 0.24, 0.12)
const CONTOUR := Color(0.04, 0.05, 0.09, 1.0)

var revolvers: Array[Sprite3D] = []
var projectiles: Array[Sprite3D] = []
var muzzles: Array[Sprite3D] = []
var muzzle_ages: PackedFloat32Array = PackedFloat32Array()
var impacts: Array[Sprite3D] = []
var impact_ages: PackedFloat32Array = PackedFloat32Array()
var _next_impact: int = 0
# The camera basis the revolvers face (handed over by the effect each step).
var view_basis: Basis = Formation.default_view_basis()
# Diagnostics.
var shown_revolvers: int = 0
var shown_projectiles: int = 0
var muzzles_shown: int = 0
var impacts_shown: int = 0


func _ready() -> void:
	name = "SentinelRevolversView"
	top_level = true
	var gun := ImageTexture.create_from_image(revolver_image())
	for index in range(MAX_REVOLVERS):
		var sprite := _flat_sprite(gun)
		sprite.pixel_size = Rules.PIXEL
		sprite.name = "Revolver%d" % index
		sprite.visible = false
		add_child(sprite)
		revolvers.append(sprite)
	var tracer := ImageTexture.create_from_image(projectile_image())
	for index in range(MAX_PROJECTILES):
		var sprite := _flat_sprite(tracer)
		sprite.name = "Shot%d" % index
		sprite.visible = false
		add_child(sprite)
		projectiles.append(sprite)
	var flash := ImageTexture.create_from_image(_spark_image(AZURE, PALE))
	muzzle_ages.resize(MAX_MUZZLES)
	for index in range(MAX_MUZZLES):
		var sprite := _billboard(flash)
		sprite.pixel_size = Rules.PIXEL
		sprite.name = "Muzzle%d" % index
		add_child(sprite)
		muzzles.append(sprite)
		muzzle_ages[index] = -1.0
	var spark := ImageTexture.create_from_image(_spark_image(BRASS, PALE))
	impact_ages.resize(MAX_IMPACTS)
	for index in range(MAX_IMPACTS):
		var sprite := _billboard(spark)
		sprite.name = "Impact%d" % index
		add_child(sprite)
		impacts.append(sprite)
		impact_ages[index] = -1.0


static func flat_basis(yaw: float) -> Basis:
	# Tracers lie flat on the ground plane along their flight direction.
	# The image's +X axis points along (cos yaw, 0, sin yaw), lying flat.
	return Basis(Vector3.UP, -yaw) * Basis(Vector3.RIGHT, -PI * 0.5)


func set_view_basis(basis: Basis) -> void:
	view_basis = basis.orthonormalized()


func show_revolvers(positions: Array[Vector3], angles: PackedFloat32Array,
		recoils: PackedFloat32Array = PackedFloat32Array()) -> void:
	# positions: the pivots; angles: on-screen aim angles (0 = right, PI =
	# left); recoils: how far each gun sits back along its barrel.
	shown_revolvers = mini(positions.size(), MAX_REVOLVERS)
	for index in range(revolvers.size()):
		var sprite := revolvers[index]
		if index >= shown_revolvers:
			sprite.visible = false
			continue
		var angle := float(angles[index]) if index < angles.size() else Rules.rest_angle(index)
		var kick := float(recoils[index]) if index < recoils.size() else 0.0
		var basis := Formation.screen_basis(view_basis, angle)
		# Pointing left the art is flipped so the grip stays below the barrel
		# (the barrel is the centre row: the tip does not move).
		sprite.flip_v = cos(angle) < 0.0
		sprite.transform = Transform3D(basis, positions[index] - basis.x * kick)
		sprite.visible = true


func barrel_tip(index: int) -> Vector3:
	# The drawn barrel tip of a revolver sprite (tests: equals the shot
	# origin on screen at the firing step).
	if index < 0 or index >= revolvers.size():
		return Vector3.ZERO
	var sprite := revolvers[index]
	return sprite.global_position + sprite.global_basis.x.normalized() * Rules.BARREL_REACH


func show_projectile(slot: int, at: Vector3, yaw: float) -> void:
	if slot < 0 or slot >= projectiles.size():
		return
	var sprite := projectiles[slot]
	if not sprite.visible:
		shown_projectiles += 1
	sprite.transform = Transform3D(flat_basis(yaw), at)
	sprite.visible = true


func hide_projectile(slot: int) -> void:
	if slot < 0 or slot >= projectiles.size():
		return
	if projectiles[slot].visible:
		shown_projectiles = maxi(0, shown_projectiles - 1)
	projectiles[slot].visible = false


func visible_projectiles() -> int:
	var count := 0
	for sprite in projectiles:
		if sprite.visible:
			count += 1
	return count


func muzzle(index: int, at: Vector3) -> void:
	if index < 0 or index >= muzzles.size():
		return
	var sprite := muzzles[index]
	muzzle_ages[index] = 0.0
	sprite.global_position = at
	sprite.modulate = Color(1, 1, 1, 1)
	sprite.visible = true
	muzzles_shown += 1


func impact(at: Vector3) -> void:
	if impacts.is_empty():
		return
	var sprite := impacts[_next_impact]
	impact_ages[_next_impact] = 0.0
	_next_impact = (_next_impact + 1) % impacts.size()
	sprite.global_position = at
	sprite.modulate = Color(1, 1, 1, 1)
	sprite.visible = true
	impacts_shown += 1


func advance(delta: float) -> void:
	# Packed arrays are values: the faded copies are stored back.
	muzzle_ages = _fade(muzzles, muzzle_ages, MUZZLE_SECONDS, delta)
	impact_ages = _fade(impacts, impact_ages, IMPACT_SECONDS, delta)


static func _fade(sprites: Array[Sprite3D], ages: PackedFloat32Array, seconds: float, delta: float) -> PackedFloat32Array:
	var result := ages
	for index in range(sprites.size()):
		if result[index] < 0.0:
			continue
		result[index] += delta
		var sprite := sprites[index]
		if result[index] >= seconds:
			result[index] = -1.0
			sprite.visible = false
		else:
			sprite.modulate.a = 1.0 - result[index] / seconds
	return result


func clear() -> void:
	shown_revolvers = 0
	shown_projectiles = 0
	for sprite in revolvers:
		sprite.visible = false
	for sprite in projectiles:
		sprite.visible = false
	for index in range(muzzles.size()):
		muzzle_ages[index] = -1.0
		muzzles[index].visible = false
	for index in range(impacts.size()):
		impact_ages[index] = -1.0
		impacts[index].visible = false


func visible_nodes() -> Array[Node3D]:
	var result: Array[Node3D] = []
	for group: Array[Sprite3D] in [revolvers, projectiles, muzzles, impacts]:
		for sprite in group:
			if sprite.visible:
				result.append(sprite)
	return result


func pool_size() -> int:
	return revolvers.size() + projectiles.size() + muzzles.size() + impacts.size()


func _flat_sprite(texture: Texture2D) -> Sprite3D:
	var sprite := Sprite3D.new()
	sprite.texture = texture
	sprite.pixel_size = PIXEL
	sprite.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	sprite.shaded = false
	sprite.double_sided = true
	sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return sprite


func _billboard(texture: Texture2D) -> Sprite3D:
	var sprite := Sprite3D.new()
	sprite.texture = texture
	sprite.pixel_size = PIXEL
	sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	sprite.shaded = false
	sprite.double_sided = true
	sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sprite.visible = false
	return sprite


static func revolver_image() -> Image:
	# 13 x 7: a compact revolver pointing right (+X): a three-row brass barrel
	# CENTRED on the middle row (row 3, the sprite's pivot line) with a pale
	# bore and an azure spectral muzzle column whose outer edge lies
	# Rules.BARREL_PIXELS (5.5) texels right of the centre, a cylinder bump,
	# a dark grip below; one-pixel dark contour in the transparent padding.
	var rows: Array[String] = [
		".............",
		"..GGG........",
		".GGGGGGGGGGA.",
		".GBBGPPPPPPA.",
		".RRGGGGGGGGA.",
		".RR.B........",
		".............",
	]
	return _from_rows(rows)


static func projectile_image() -> Image:
	# 10 x 5: an azure tracer with a pale core and a bright tip, pointing +X.
	var rows: Array[String] = [
		"..........",
		"..AAAPPP..",
		".AAAPPPPP.",
		"..AAAPPP..",
		"..........",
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
				"G":
					image.set_pixel(x, y, BRASS)
				"B":
					image.set_pixel(x, y, BRASS_DARK)
				"A":
					image.set_pixel(x, y, AZURE)
				"P":
					image.set_pixel(x, y, PALE)
				"R":
					image.set_pixel(x, y, GRIP)
	_add_contour(image)
	return image


static func _add_contour(image: Image) -> void:
	# Every transparent pixel touching (8-neighbourhood) the silhouette becomes
	# the dark contour; the silhouette itself is unchanged.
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


static func _spark_image(rim: Color, core: Color) -> Image:
	var image := Image.create(6, 6, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for point: Vector2i in [Vector2i(2, 0), Vector2i(3, 0), Vector2i(0, 2), Vector2i(5, 3), Vector2i(2, 5), Vector2i(3, 5),
			Vector2i(0, 3), Vector2i(5, 2)]:
		image.set_pixelv(point, rim)
	for point: Vector2i in [Vector2i(2, 2), Vector2i(3, 2), Vector2i(2, 3), Vector2i(3, 3)]:
		image.set_pixelv(point, core)
	return image
