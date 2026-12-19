extends RefCounted

# ---------------------------------------------------------------------------
# Authored PNGs are the display source. The original palette keys describe
# silhouette and coverage for gameplay-independent validation only.
#
# TIERS (value reads from SHAPE and SIZE, never from colour alone)
#   0 coin    (20 Coins)       one round gold coin with a stamped centre
#   1 stack   (40 .. 99)       a short stack of coin edges topped by a coin
#   2 pile    (>= 100)         a heap of coins (merged drops)
# Palette: a dark brown outline, three golds and a pale shine. Deliberately
# warm yellow: never the violet of Mutation Shards, the green of Cures or
# the red of the Walker's flesh.
#
# The images are built ONCE per process and cached. Callers must treat the
# returned textures as immutable.
# ---------------------------------------------------------------------------

# World metres per art pixel (a 9 px coin is ~0.45 m: readable among shards).
const PIXEL_SIZE := WorldPixel.SIZE
# Value thresholds of the tiers (Coins held by ONE ground record).
const TIER_STACK_COINS := 40
const TIER_PILE_COINS := 100
const PALETTE := {
	"o": Color(0.26, 0.14, 0.03, 1.0),
	"d": Color(0.7, 0.43, 0.07, 1.0),
	"g": Color(0.95, 0.7, 0.15, 1.0),
	"y": Color(1.0, 0.86, 0.32, 1.0),
	"h": Color(1.0, 0.98, 0.8, 1.0),
}
const SHAPES := [
	[
		"...ooo...",
		".oohyyoo.",
		".ohyyygo.",
		"ohyyddgdo",
		"oyygdgddo",
		"oyyddgddo",
		".oygggdo.",
		".oodddoo.",
		"...ooo...",
	],
	[
		"..ooooooo..",
		".ohyyyyygo.",
		"ohyyyyyggdo",
		"odggggggddo",
		"oyyyyyyyggo",
		"odddddddddo",
		"oyyyyyyyggo",
		"odddddddddo",
		".ooooooooo.",
	],
	[
		"......ooo......",
		".....ohygo.....",
		"...ooodgdooo...",
		"..ohyyoooyhgo..",
		".ohyyggdoyyggdo",
		"oyygdgddogdgddo",
		"odgggddoyyyggdo",
		"oyyyyggdgdddddo",
		"odgggggddddgddo",
		".odddddddddddo.",
		"..ooooooooooo..",
	],
]



static func tier_count() -> int:
	return SHAPES.size()


static func tier_of(coins: int) -> int:
	if coins >= TIER_PILE_COINS:
		return 2
	if coins >= TIER_STACK_COINS:
		return 1
	return 0


static func pixel_dimensions(tier: int) -> Vector2i:
	var rows: Array = SHAPES[clampi(tier, 0, SHAPES.size() - 1)]
	return Vector2i(String(rows[0]).length(), rows.size())


static func world_size(tier: int) -> Vector2:
	return Vector2(pixel_dimensions(tier)) * PIXEL_SIZE


const DROPS: Array[Texture2D] = [
	preload("res://assets/sprites/drops/coin_0.tres"),
	preload("res://assets/sprites/drops/coin_1.tres"),
	preload("res://assets/sprites/drops/coin_2.tres")
]

static func texture_for(tier: int) -> Texture2D:
	return DROPS[clampi(tier, 0, DROPS.size() - 1)]


static func opaque_pixels(tier: int) -> int:
	# Diagnostics for the visual suite: how many art pixels are drawn.
	var count := 0
	for row: String in SHAPES[clampi(tier, 0, SHAPES.size() - 1)]:
		for index in range(row.length()):
			if PALETTE.has(row[index]):
				count += 1
	return count


static func is_well_formed() -> bool:
	# Every tier is a rectangle of known keys (core suite: no ragged rows).
	for rows: Array in SHAPES:
		var width := String(rows[0]).length()
		for row: String in rows:
			if row.length() != width:
				return false
			for index in range(row.length()):
				if row[index] != "." and not PALETTE.has(row[index]):
					return false
	return true
