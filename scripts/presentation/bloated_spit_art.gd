extends RefCounted

# ---------------------------------------------------------------------------
# BloatedSpitArt: the procedural pixel art of the Bloated poison spit
# (docs/ARCHITECTURE.md "Bloated poison spit"). Presentation only; preloaded (never a global class), no
# autoloads. Every texture is generated ONCE from character maps and cached
# (static, shared, never modified afterwards): no asset file, no per-enemy or
# per-shot texture or material.
#
#   glob     10 x 10  the flying spit: toxic green blob, pale core, dark
#                     contour (readable on bright sand)
#   charge   12 x 12  the belly charge during the warning (swells with the
#                     warning progress; the enemy scales the sprite node)
#   hint     32 x 9   the flat directional warning on the ground: three
#                     chevrons pointing +X along the FIXED aim
#   target   16 x 16  the flat LANDING marker on the fixed ground point
#                     (ring + cross; the lob comes down here)
#   shadow   10 x 6   the flat ground shadow under the flying ball (drawn
#                     translucent; shows the real ground track of the arc)
#   puff     12 x 12  the short impact puff when the ball hits ground / wall
# Palette: green G (threat colour of infection), lime L, pale P, dark D,
# shadow S (= dark, the sprite is drawn translucent).
# ---------------------------------------------------------------------------

const PIXEL := 0.05
const GREEN := Color(0.36, 0.78, 0.12)
const LIME := Color(0.72, 1.0, 0.26)
const PALE := Color(0.93, 1.0, 0.78)
const DARK := Color(0.05, 0.09, 0.03, 1.0)
const POISON := Color(0.52, 0.2, 0.62)

const GLOB := [
	"..........",
	"...GGGG...",
	"..GLLLLG..",
	".GLPPLLLG.",
	".GLPLLLLG.",
	".GLLLLLGG.",
	".GLLLLGGM.",
	"..GGGGGM..",
	"...GMMM...",
	"..........",
]
const CHARGE := [
	"............",
	"....GGGG....",
	"...GLLLLG...",
	"..GLLPPLLG..",
	".GLLPPPPLLG.",
	".GLPPPPPPLG.",
	".GLPPPPPPLG.",
	".GLLPPPPLLG.",
	"..GLLPPLLG..",
	"...GLLLLG...",
	"....GGGG....",
	"............",
]
const HINT := [
	"................................",
	".GG.........GG.........GG.......",
	"..LGG........LGG........LGG.....",
	"...LLGG.......LLGG.......LLGG...",
	"....PLLG.......PLLG.......PLLG..",
	"...LLGG.......LLGG.......LLGG...",
	"..LGG........LGG........LGG.....",
	".GG.........GG.........GG.......",
	"................................",
]

const TARGET := [
	"................",
	".....GGGGGG.....",
	"...GG......GG...",
	"..G..........G..",
	".G.....LL.....G.",
	".G.....LL.....G.",
	"G......LL......G",
	"G..LLLLPPLLLL..G",
	"G..LLLLPPLLLL..G",
	"G......LL......G",
	".G.....LL.....G.",
	".G.....LL.....G.",
	"..G..........G..",
	"...GG......GG...",
	".....GGGGGG.....",
	"................",
]
const SHADOW := [
	"..........",
	"..SSSSSS..",
	".SSSSSSSS.",
	".SSSSSSSS.",
	"..SSSSSS..",
	"..........",
]
const PUFF := [
	"............",
	"..L.....L...",
	"...G.PP.G...",
	".....LL.....",
	".PG.LPPL.GP.",
	"...LPLLPL...",
	"...LPLLPL...",
	".PG.LPPL.GP.",
	".....LL.....",
	"...G.PP.G...",
	"..L.....L...",
	"............",
]
const ROWS := {&"glob": GLOB, &"charge": CHARGE, &"hint": HINT, &"target": TARGET, &"shadow": SHADOW, &"puff": PUFF}

static var _textures: Dictionary = {}


static func texture(id: StringName) -> ImageTexture:
	if _textures.has(id):
		return _textures[id]
	var rows: Array = ROWS.get(id, GLOB)
	var result := ImageTexture.create_from_image(image_from_rows(rows))
	_textures[id] = result
	return result


static func image_from_rows(rows: Array) -> Image:
	var height := rows.size()
	var width := String(rows[0]).length()
	var image := Image.create(width, height, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for y in range(height):
		var row := String(rows[y])
		for x in range(row.length()):
			match row[x]:
				"G":
					image.set_pixel(x, y, GREEN)
				"L":
					image.set_pixel(x, y, LIME)
				"P":
					image.set_pixel(x, y, PALE)
				"M":
					image.set_pixel(x, y, POISON)
				"S":
					image.set_pixel(x, y, DARK)
	add_contour(image)
	return image


static func add_contour(image: Image) -> void:
	# Every transparent pixel touching the silhouette (8-neighbourhood) becomes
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
		image.set_pixelv(point, DARK)


static func billboard(id: StringName) -> Sprite3D:
	var sprite := Sprite3D.new()
	sprite.texture = texture(id)
	sprite.pixel_size = PIXEL
	sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	sprite.shaded = false
	sprite.double_sided = true
	sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sprite.visible = false
	return sprite


static func flat(id: StringName) -> Sprite3D:
	var sprite := billboard(id)
	sprite.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	return sprite


static func flat_basis(yaw: float) -> Basis:
	# The image's +X axis points along (cos yaw, 0, sin yaw), lying flat.
	return Basis(Vector3.UP, -yaw) * Basis(Vector3.RIGHT, -PI * 0.5)
