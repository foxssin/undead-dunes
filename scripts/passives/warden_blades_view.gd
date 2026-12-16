extends Node3D

# ---------------------------------------------------------------------------
# WardenBladesView: the presentation of the Warden Blades passive
# (docs/ARCHITECTURE.md "Passives"). Presentation only: it never decides a hit. The
# effect hands it the SAME blade positions it uses for its hit sweeps, so
# what is seen is what cuts.
#
# FIXED BUDGETS (created once, reused, never grown):
#   MAX_BLADES (3)    flat pixel blades lying on the orbit plane, pointing
#                     along the orbit (teal spectral edge, pale core, a
#                     one-pixel dark contour for contrast on bright sand),
#                     each with a subtle, short STEPPED TRAIL of two faint
#                     teal dashes behind it, baked into the same sprite
#                     (TRAIL_PIXELS texels; the sprite offset keeps the BLADE
#                     centred on the hit position, the trail is never a hit)
#   MAX_FLASHES (6)   short cut sparks, round-robin
#   1 pulse ring      the rank III warding pulse (radius = the true pulse
#                     radius), fades in PULSE_SECONDS
# Textures are tiny images generated here (no external asset). The node is
# owned by the run's PassiveController and freed with the scene; clear()
# hides everything (travel, result).
# ---------------------------------------------------------------------------

const MAX_BLADES := 3
const MAX_FLASHES := 6
const FLASH_SECONDS := 0.16
const PULSE_SECONDS := 0.4
const PIXEL := 0.05
# Texels of trail baked in front of (behind, in motion terms) the 16 x 8 blade.
const TRAIL_PIXELS := 8
const TRAIL_NEAR_ALPHA := 0.5
const TRAIL_FAR_ALPHA := 0.26
const RING_TEXTURE_RADIUS := 30.5
const TEAL := Color(0.38, 0.96, 0.86)
const PALE := Color(0.86, 1.0, 0.96)
const DEEP := Color(0.12, 0.5, 0.48)
# Thin dark pixel contour around the blade silhouette so the pale blade reads
# against the bright desert (inside the same 16 x 8 image: same footprint).
const CONTOUR := Color(0.03, 0.08, 0.09, 1.0)

var blades: Array[Sprite3D] = []
var flashes: Array[Sprite3D] = []
var flash_ages: PackedFloat32Array = PackedFloat32Array()
var ring: Sprite3D
var ring_age: float = -1.0
var ring_radius: float = 1.0
var _next_flash: int = 0
# Diagnostics.
var shown_blades: int = 0
var flashes_shown: int = 0
var pulses_shown: int = 0


func _ready() -> void:
	name = "WardenBladesView"
	top_level = true
	var blade_texture: Texture2D = _blade_texture()
	for index in range(MAX_BLADES):
		var sprite := _flat_sprite(blade_texture)
		# The texture is trail + blade: shift it so the BLADE's centre is the
		# sprite origin (= the position the hit sweep uses).
		sprite.offset = Vector2(-float(TRAIL_PIXELS) * 0.5, 0.0)
		sprite.name = "Blade%d" % index
		sprite.visible = false
		add_child(sprite)
		blades.append(sprite)
	var spark := _spark_texture()
	flash_ages.resize(MAX_FLASHES)
	for index in range(MAX_FLASHES):
		var sprite := Sprite3D.new()
		sprite.name = "Cut%d" % index
		sprite.texture = spark
		sprite.pixel_size = PIXEL
		sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		sprite.shaded = false
		sprite.double_sided = true
		sprite.visible = false
		add_child(sprite)
		flashes.append(sprite)
		flash_ages[index] = -1.0
	ring = _flat_sprite(_ring_texture())
	ring.name = "Pulse"
	ring.visible = false
	add_child(ring)


func show_blades(positions: Array[Vector3], angles: PackedFloat32Array) -> void:
	# One flat blade per position, its tip along the orbit's direction.
	shown_blades = mini(positions.size(), MAX_BLADES)
	for index in range(blades.size()):
		var sprite := blades[index]
		if index >= shown_blades:
			sprite.visible = false
			continue
		var tangent := float(angles[index]) + PI * 0.5 if index < angles.size() else 0.0
		sprite.transform = Transform3D(Basis(Vector3.UP, -tangent) * Basis(Vector3.RIGHT, -PI * 0.5), positions[index])
		sprite.visible = true


func flash(at: Vector3) -> void:
	if flashes.is_empty():
		return
	var sprite := flashes[_next_flash]
	flash_ages[_next_flash] = 0.0
	_next_flash = (_next_flash + 1) % flashes.size()
	sprite.global_position = at
	sprite.modulate = Color(1, 1, 1, 1)
	sprite.visible = true
	flashes_shown += 1


func pulse(center: Vector3, radius: float) -> void:
	ring_radius = maxf(radius, 0.1)
	ring_age = 0.0
	var scale_value := ring_radius / (RING_TEXTURE_RADIUS * PIXEL) * 0.75
	ring.transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5).scaled(Vector3(scale_value, scale_value, scale_value)),
		center)
	ring.modulate = Color(1, 1, 1, 1)
	ring.visible = true
	pulses_shown += 1


func advance(delta: float) -> void:
	for index in range(flashes.size()):
		if flash_ages[index] < 0.0:
			continue
		flash_ages[index] += delta
		var sprite := flashes[index]
		if flash_ages[index] >= FLASH_SECONDS:
			flash_ages[index] = -1.0
			sprite.visible = false
		else:
			sprite.modulate.a = 1.0 - flash_ages[index] / FLASH_SECONDS
	if ring_age >= 0.0:
		ring_age += delta
		if ring_age >= PULSE_SECONDS:
			ring_age = -1.0
			ring.visible = false
		else:
			var t := ring_age / PULSE_SECONDS
			# The ring's texture radius is 30.5 pixels: it ENDS at the TRUE radius.
			var scale_value := ring_radius / (RING_TEXTURE_RADIUS * PIXEL) * (0.75 + 0.25 * t)
			ring.transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5).scaled(Vector3(scale_value, scale_value, scale_value)),
				ring.transform.origin)
			ring.modulate = Color(1, 1, 1, 1.0 - t)


func clear() -> void:
	shown_blades = 0
	for sprite in blades:
		sprite.visible = false
	for index in range(flashes.size()):
		flash_ages[index] = -1.0
		flashes[index].visible = false
	ring_age = -1.0
	if ring != null:
		ring.visible = false


func visible_nodes() -> Array[Node3D]:
	var result: Array[Node3D] = []
	for sprite in blades:
		if sprite.visible:
			result.append(sprite)
	for sprite in flashes:
		if sprite.visible:
			result.append(sprite)
	if ring != null and ring.visible:
		result.append(ring)
	return result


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


static func _blade_texture() -> ImageTexture:
	return ImageTexture.create_from_image(trailed_blade_image())


static func trailed_blade_image() -> Image:
	# (TRAIL_PIXELS + 16) x 8: the unchanged blade art on the right, and on
	# the left (behind the blade, which moves toward +X) a short stepped
	# trail: a near dash (3 texels, TRAIL_NEAR_ALPHA) and a far dash (2
	# texels, TRAIL_FAR_ALPHA) on the blade's two core rows, one texel apart.
	var blade := blade_image()
	var image := Image.create(TRAIL_PIXELS + blade.get_width(), blade.get_height(), false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	image.blit_rect(blade, Rect2i(Vector2i.ZERO, blade.get_size()), Vector2i(TRAIL_PIXELS, 0))
	for y: int in [3, 4]:
		for x in range(4, 7):
			image.set_pixel(x, y, Color(TEAL.r, TEAL.g, TEAL.b, TRAIL_NEAR_ALPHA))
		for x in range(1, 3):
			image.set_pixel(x, y, Color(TEAL.r, TEAL.g, TEAL.b, TRAIL_FAR_ALPHA))
	return image


static func blade_image() -> Image:
	# 16 x 8: a curved spectral blade pointing right (+X), teal rim, pale core,
	# a one-pixel dark contour in the transparent padding around it.
	var image := Image.create(16, 8, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var rows := [
		"................",
		"......TTTT......",
		"...TTTPPPPTTT...",
		".DTPPPPPPPPPPTT.",
		".DTPPPPPPPPPPPTT",
		"...DDTTTTTTTT...",
		"......DDDD......",
		"................",
	]
	for y in range(rows.size()):
		var row := String(rows[y])
		for x in range(row.length()):
			match row[x]:
				"T":
					image.set_pixel(x, y, TEAL)
				"P":
					image.set_pixel(x, y, PALE)
				"D":
					image.set_pixel(x, y, DEEP)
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


static func _spark_texture() -> ImageTexture:
	var image := Image.create(6, 6, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for point in [Vector2i(2, 0), Vector2i(3, 0), Vector2i(0, 2), Vector2i(5, 3), Vector2i(2, 5), Vector2i(3, 5)]:
		image.set_pixelv(point, TEAL)
	for point in [Vector2i(2, 2), Vector2i(3, 2), Vector2i(2, 3), Vector2i(3, 3)]:
		image.set_pixelv(point, PALE)
	return ImageTexture.create_from_image(image)


static func _ring_texture() -> ImageTexture:
	# 64 x 64: a one-pixel stepped ring of radius 31 with a faint inner echo.
	var image := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for y in range(64):
		for x in range(64):
			var distance := Vector2(float(x) - 31.5, float(y) - 31.5).length()
			if absf(distance - 30.5) < 0.75:
				image.set_pixel(x, y, TEAL)
			elif absf(distance - 27.5) < 0.6 and (x + y) % 2 == 0:
				image.set_pixel(x, y, Color(TEAL.r, TEAL.g, TEAL.b, 0.55))
	return ImageTexture.create_from_image(image)
