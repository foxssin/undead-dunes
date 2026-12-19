class_name MutationShardArt
extends RefCounted

# ---------------------------------------------------------------------------
# Authored PNGs are the display source. The original palette keys describe
# silhouette and coverage for gameplay-independent validation only.
#
# The images are built ONCE per process and cached (like PixelShadows'
# textures), nearest-filtered by the materials that use them. Callers must
# treat the returned textures as immutable.
# ---------------------------------------------------------------------------

# World metres per art pixel (the enemy pixel sprites use a comparable scale).
const PIXEL_SIZE := WorldPixel.SIZE
const PALETTE := {
	"o": Color(0.13, 0.04, 0.12, 1.0),
	"d": Color(0.42, 0.08, 0.31, 1.0),
	"f": Color(0.73, 0.2, 0.56, 1.0),
	"c": Color(0.93, 0.46, 0.79, 1.0),
	"h": Color(1.0, 0.88, 0.97, 1.0),
	"g": Color(0.78, 0.86, 0.32, 1.0),
}
const SHAPES := [
	[
		"...o...",
		"..oho..",
		"..ocfo.",
		".ocffo.",
		".ocfdo.",
		".ofgdo.",
		"..ofdo.",
		"..odo..",
		"...o...",
	],
	[
		".....o...",
		"....oho..",
		"....ocfo.",
		"...ocffo.",
		".o.ocfdo.",
		"ohoocgdo.",
		"ocfofddo.",
		"ocfdffdo.",
		".ofddddo.",
		"..oddoo..",
		"...oo....",
	],
	[
		"......o.....",
		".....oho....",
		"..o..ocfo...",
		".oho.ocfo...",
		".ocfoocffoo.",
		".ocfoocgdoho",
		"ocfdoofddoco",
		"ofddoffddofo",
		".oddfddddfdo",
		"..odddgdddo.",
		"...oddddoo..",
		"....oooo....",
	],
	[
		".......o.......",
		"......oho......",
		"...o..ocfo..o..",
		"..oho.ocfo.oho.",
		"..ocfoocfdooco.",
		".ocfdoocgdoofdo",
		"ocfddoffddofddo",
		"ofdddfddddfddgo",
		"odddgddcfdddddo",
		"oddddddfddgdddo",
		".odgdddddddddo.",
		"..oddddgdddoo..",
		"...odddddddo...",
		"....oodddoo....",
		"......ooo......",
	],
]



static func tier_count() -> int:
	return SHAPES.size()


static func pixel_dimensions(tier: int) -> Vector2i:
	var rows: Array = SHAPES[clampi(tier, 0, SHAPES.size() - 1)]
	return Vector2i(String(rows[0]).length(), rows.size())


static func world_size(tier: int) -> Vector2:
	return Vector2(pixel_dimensions(tier)) * PIXEL_SIZE


const DROPS: Array[Texture2D] = [
	preload("res://assets/sprites/drops/shard_0.tres"),
	preload("res://assets/sprites/drops/shard_1.tres"),
	preload("res://assets/sprites/drops/shard_2.tres"),
	preload("res://assets/sprites/drops/shard_3.tres")
]

static func texture_for(tier: int) -> Texture2D:
	return DROPS[clampi(tier, 0, DROPS.size() - 1)]


static func opaque_pixels(tier: int) -> int:
	# Diagnostics for the visual fixture: how many art pixels are drawn.
	var count := 0
	for row: String in SHAPES[clampi(tier, 0, SHAPES.size() - 1)]:
		for index in range(row.length()):
			if PALETTE.has(row[index]):
				count += 1
	return count
