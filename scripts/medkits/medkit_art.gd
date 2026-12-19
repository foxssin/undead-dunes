extends RefCounted

# ---------------------------------------------------------------------------
# Authored PNGs are the display source. The original palette keys describe
# silhouette and coverage for gameplay-independent validation only.
#
# LOOK: a small off-white field case with a carrying strap and a red cross,
# grey-beige shading and a dark outline. It reads by SHAPE and COLOUR apart
# from every other pickup: never the gold of Coins, the green Antiserum
# ampoule of Cures or the violet of Mutation Shards. The red cross means
# "health", never "infection cure" (the HUD flash and texts say so too).
#
# The image is built ONCE per process and cached. Callers must treat the
# returned texture as immutable.
# ---------------------------------------------------------------------------

# World metres per art pixel (an 11 px case is 0.55 m: readable among drops).
const PIXEL_SIZE := WorldPixel.SIZE
const PALETTE := {
	"o": Color(0.2, 0.11, 0.09, 1.0),
	"t": Color(0.6, 0.43, 0.26, 1.0),
	"w": Color(0.96, 0.94, 0.88, 1.0),
	"s": Color(0.74, 0.69, 0.6, 1.0),
	"r": Color(0.86, 0.13, 0.1, 1.0),
}
const SHAPE := [
	"...ottto...",
	"..ot...to..",
	"ooooooooooo",
	"owwwwrwwwso",
	"owwwwrwwwso",
	"owwrrrrrwso",
	"owwwwrwwwso",
	"owwwwrwwwso",
	"ossssssssso",
	"ooooooooooo",
]



static func pixel_dimensions() -> Vector2i:
	return Vector2i(String(SHAPE[0]).length(), SHAPE.size())


static func world_size() -> Vector2:
	return Vector2(pixel_dimensions()) * PIXEL_SIZE


static func texture() -> Texture2D:
	return preload("res://assets/sprites/drops/medkit.tres")


static func opaque_pixels() -> int:
	# Diagnostics for the visual suite: how many art pixels are drawn.
	var count := 0
	for row: String in SHAPE:
		for index in range(row.length()):
			if PALETTE.has(row[index]):
				count += 1
	return count


static func red_pixels() -> int:
	# The cross (visual suite: the "health" mark is really drawn).
	var count := 0
	for row: String in SHAPE:
		for index in range(row.length()):
			if row[index] == "r":
				count += 1
	return count


static func is_well_formed() -> bool:
	# A rectangle of known keys (core suite: no ragged rows).
	var width := String(SHAPE[0]).length()
	for row: String in SHAPE:
		if row.length() != width:
			return false
		for index in range(row.length()):
			if row[index] != "." and not PALETTE.has(row[index]):
				return false
	return true
