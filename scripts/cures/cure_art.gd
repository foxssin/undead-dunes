class_name CureArt
extends RefCounted

# ---------------------------------------------------------------------------
# CureArt: the original, procedural pixel art of a ground Cure (no PNG, no
# external or paid asset). Follows the MutationShardArt pattern: a palette
# plus a hand-drawn silhouette, turned into ONE nearest-filtered ImageTexture
# per variant, built once per process and cached. Callers must treat every
# returned texture, material and mesh as immutable.
#
# THE ANTISERUM AMPOULE (12 x 16 art pixels)
#   a dark outline, a sand-coloured stopper, a narrow glass neck with a bright
#   glass highlight down the left side, turquoise-green fluid and a small
#   cream label with a green cross. It reads as "medicine" at a glance and is
#   clearly different from the violet Mutation Shards (angular crystals) and
#   the Resonance Gland (a round, fleshy organ with a glowing core).
# VARIANTS
#   NORMAL  turquoise-green fluid, sand stopper
#   RESCUE  the rescue carrier's guaranteed Cure: the same silhouette with a
#           brighter fluid and a golden stopper, drawn RESCUE_SCALE (1.35x)
#           larger, exactly the old rescue scale, so it stays the most
#           readable pickup on screen
#
# PRESENTATION (shared resources, see quad_mesh())
#   one QuadMesh per variant with its StandardMaterial3D: unshaded, alpha
#   scissor (crisp pixels, depth-correct with actors), nearest filtering,
#   camera-facing billboard (keeps node scale), no culling, no shadow
#   casting. A Cure pickup only parents a MeshInstance3D using this mesh; its
#   ground contact is the shared PixelShadows blot.
# ---------------------------------------------------------------------------

enum Variant { NORMAL, RESCUE }

# World metres per art pixel (the Mutation Shards use the same scale).
const PIXEL_SIZE := 0.055
const RESCUE_SCALE := 1.35
const PALETTE := {
	"o": Color(0.05, 0.11, 0.11, 1.0),
	"s": Color(0.86, 0.72, 0.47, 1.0),
	"S": Color(0.6, 0.46, 0.27, 1.0),
	"g": Color(0.7, 0.9, 0.88, 1.0),
	"h": Color(0.96, 1.0, 0.98, 1.0),
	"t": Color(0.16, 0.8, 0.66, 1.0),
	"T": Color(0.06, 0.5, 0.44, 1.0),
	"w": Color(0.96, 0.93, 0.82, 1.0),
	"c": Color(0.12, 0.64, 0.34, 1.0),
}
# Rescue overrides: brighter fluid and a golden stopper; the silhouette and
# every other colour stay the same.
const RESCUE_PALETTE := {
	"s": Color(1.0, 0.84, 0.36, 1.0),
	"S": Color(0.78, 0.56, 0.18, 1.0),
	"t": Color(0.42, 0.98, 0.72, 1.0),
	"T": Color(0.16, 0.7, 0.5, 1.0),
}
const SHAPE := [
	"...oooooo...",
	"...osssSo...",
	"...osssSo...",
	"....oggo....",
	"...ohgggo...",
	"..ohgggggo..",
	".ohttttttTo.",
	".ohwwwwwwTo.",
	".ohwwccwwTo.",
	".ohwccccwTo.",
	".ohwccccwTo.",
	".ohwwccwwTo.",
	".ohwwwwwwTo.",
	".otttttttTo.",
	"..oTTTTTTo..",
	"...oooooo...",
]

static var _textures: Dictionary = {}
static var _meshes: Dictionary = {}


static func pixel_dimensions() -> Vector2i:
	return Vector2i(String(SHAPE[0]).length(), SHAPE.size())


static func world_size(variant: int = Variant.NORMAL) -> Vector2:
	var scale_factor := RESCUE_SCALE if variant == Variant.RESCUE else 1.0
	return Vector2(pixel_dimensions()) * PIXEL_SIZE * scale_factor


static func color_for(key: String, variant: int) -> Color:
	var color: Color = PALETTE.get(key, Color(0.0, 0.0, 0.0, 0.0))
	if variant == Variant.RESCUE and RESCUE_PALETTE.has(key):
		color = RESCUE_PALETTE[key]
	return color


static func texture_for(variant: int = Variant.NORMAL) -> Texture2D:
	variant = Variant.RESCUE if variant == Variant.RESCUE else Variant.NORMAL
	if not _textures.has(variant):
		_textures[variant] = _build(variant)
	return _textures[variant] as Texture2D


static func quad_mesh(variant: int = Variant.NORMAL) -> QuadMesh:
	# The shared camera-facing quad of one variant (built once, immutable).
	variant = Variant.RESCUE if variant == Variant.RESCUE else Variant.NORMAL
	if _meshes.has(variant):
		return _meshes[variant] as QuadMesh
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	material.alpha_scissor_threshold = 0.5
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.albedo_texture = texture_for(variant)
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	material.billboard_keep_scale = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var quad := QuadMesh.new()
	quad.size = world_size(variant)
	quad.material = material
	_meshes[variant] = quad
	return quad


static func opaque_pixels() -> int:
	# Diagnostics for the tests and the visual fixture.
	var count := 0
	for row: String in SHAPE:
		for index in range(row.length()):
			if PALETTE.has(row[index]):
				count += 1
	return count


static func count_key(key: String) -> int:
	# How many art pixels use one palette key (tests: label, cross, highlight).
	var count := 0
	for row: String in SHAPE:
		for index in range(row.length()):
			if row[index] == key:
				count += 1
	return count


static func _build(variant: int) -> Texture2D:
	var size := pixel_dimensions()
	var image := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.0, 0.0, 0.0, 0.0))
	for y in range(SHAPE.size()):
		var row: String = SHAPE[y]
		for x in range(mini(size.x, row.length())):
			var key := row[x]
			if PALETTE.has(key):
				image.set_pixel(x, y, color_for(key, variant))
	return ImageTexture.create_from_image(image)
