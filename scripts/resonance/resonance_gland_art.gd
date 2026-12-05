class_name ResonanceGlandArt
extends RefCounted

# ---------------------------------------------------------------------------
# ResonanceGlandArt: the original, procedural pixel art of the Resonance
# Gland world drop (no PNG, no external or paid asset). Same pattern as
# MutationShardArt and CureArt: palette + hand-drawn silhouette -> ONE
# nearest-filtered ImageTexture, built once per process and cached; every
# returned texture, material and mesh is shared and immutable.
#
# THE GLAND (14 x 12 art pixels)
#   an infected, lumpy organ: warm flesh-coral tissue with darker folds and
#   veins, two stubby tendrils on top and two thin roots below, and in its
#   middle a LUMINOUS CRYSTAL CORE (a small diamond: pale white centre, bright
#   lilac and a deeper violet rim) that draws the Mutation Shards in. Wider
#   than tall and rounded, so it never reads as a shard (angular violet
#   crystals), as the Cure ampoule (a tall glass bottle) or as a magnet.
# GLOW
#   a small, soft violet-pink glow pool on the GROUND under the organ (a flat
#   plane, two alpha bands, additive, unshaded, no depth write) that the
#   controller pulses by node scale. It lies flat, so it never washes over the
#   organ's own pixels. No light node, no per-drop dynamic light, no
#   per-instance material.
# ---------------------------------------------------------------------------

const PIXEL_SIZE := 0.055
const PALETTE := {
	"o": Color(0.16, 0.04, 0.07, 1.0),
	"d": Color(0.5, 0.15, 0.2, 1.0),
	"f": Color(0.84, 0.42, 0.4, 1.0),
	"l": Color(0.98, 0.7, 0.62, 1.0),
	"v": Color(0.62, 0.2, 0.32, 1.0),
	"c": Color(0.62, 0.32, 0.95, 1.0),
	"C": Color(0.9, 0.66, 1.0, 1.0),
	"w": Color(1.0, 0.96, 1.0, 1.0),
}
const SHAPE := [
	"....oo..oo....",
	"...ofo.oflo...",
	"..ooffffflloo.",
	".offvffcffflo.",
	"offvffcCcfffo.",
	"odfvfcCwCcfflo",
	"oddfvcCwCcfffo",
	"odddfvcCcffdfo",
	".oddddfcfddfo.",
	".oovddddddvoo.",
	"..o.oooooo.o..",
	"..o........o..",
]
# Palette keys of the luminous core (tests: the core must exist and glow).
const CORE_KEYS := ["c", "C", "w"]
# The glow pool: a soft violet-pink disc, HALO_SCALE times the art width,
# drawn just after the ground shadows.
const HALO_COLOR := Color(0.95, 0.5, 1.0, 0.5)
const HALO_SCALE := 1.6
const HALO_CELLS := 12
const HALO_PRIORITY := -4

static var _texture: Texture2D
static var _halo_texture: Texture2D
static var _mesh: QuadMesh
static var _halo_mesh: PlaneMesh


static func pixel_dimensions() -> Vector2i:
	return Vector2i(String(SHAPE[0]).length(), SHAPE.size())


static func world_size() -> Vector2:
	return Vector2(pixel_dimensions()) * PIXEL_SIZE


static func texture() -> Texture2D:
	if _texture == null:
		_texture = _build()
	return _texture


static func quad_mesh() -> QuadMesh:
	# The shared camera-facing organ quad (unshaded, alpha scissor, nearest).
	if _mesh != null:
		return _mesh
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	material.alpha_scissor_threshold = 0.5
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.albedo_texture = texture()
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	material.billboard_keep_scale = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mesh = QuadMesh.new()
	_mesh.size = world_size()
	_mesh.material = material
	return _mesh


static func halo_mesh() -> PlaneMesh:
	# The shared flat glow pool under the organ (additive, never writes depth).
	if _halo_mesh != null:
		return _halo_mesh
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.albedo_texture = halo_texture()
	material.albedo_color = HALO_COLOR
	material.render_priority = HALO_PRIORITY
	_halo_mesh = PlaneMesh.new()
	var width := world_size().x * HALO_SCALE
	_halo_mesh.size = Vector2(width, width)
	_halo_mesh.material = material
	return _halo_mesh


static func halo_texture() -> Texture2D:
	# Two discrete alpha bands (like PixelShadows), white; tinted by material.
	if _halo_texture != null:
		return _halo_texture
	var image := Image.create(HALO_CELLS, HALO_CELLS, false, Image.FORMAT_RGBA8)
	for y in range(HALO_CELLS):
		for x in range(HALO_CELLS):
			var nx := (float(x) + 0.5) / float(HALO_CELLS) * 2.0 - 1.0
			var ny := (float(y) + 0.5) / float(HALO_CELLS) * 2.0 - 1.0
			var distance := nx * nx + ny * ny
			var alpha := 0.6 if distance <= 0.35 else (0.3 if distance <= 1.0 else 0.0)
			image.set_pixel(x, y, Color(1.0, 1.0, 1.0, alpha))
	_halo_texture = ImageTexture.create_from_image(image)
	return _halo_texture


static func opaque_pixels() -> int:
	var count := 0
	for row: String in SHAPE:
		for index in range(row.length()):
			if PALETTE.has(row[index]):
				count += 1
	return count


static func core_pixels() -> int:
	var count := 0
	for row: String in SHAPE:
		for index in range(row.length()):
			if CORE_KEYS.has(row[index]):
				count += 1
	return count


static func _build() -> Texture2D:
	var size := pixel_dimensions()
	var image := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.0, 0.0, 0.0, 0.0))
	for y in range(SHAPE.size()):
		var row: String = SHAPE[y]
		for x in range(mini(size.x, row.length())):
			var key := row[x]
			if PALETTE.has(key):
				image.set_pixel(x, y, PALETTE[key])
	return ImageTexture.create_from_image(image)
