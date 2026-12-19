@tool
class_name ActorDeathArt
extends Resource

# ---------------------------------------------------------------------------
# ActorDeathArt: OPTIONAL artist-made pieces for the weapon-dependent Walker
# deaths (ActorAppearance.death_art AUTHORED; docs/ARCHITECTURE.md "Actor
# presentation", death art). Regions of ONE sheet texture; the weapon death
# renderer copies them ONCE when the appearance is registered (spawn time),
# so a later edit of this resource never changes an effect already running.
#
# NOTHING IS CUT AUTOMATICALLY: every region is drawn by the artist. A
# missing region simply skips that piece (blood bursts, drops, pools and
# streaks are always the shared art-free blood). Frames follow the built-in
# order (WeaponDeathArt):
#   body_regions         pistol collapse: recoil lean, lean, sag, heap (<= 4)
#   stump_regions        shotgun burst: cracked body, stump, sag, slump (<= 4)
#   top_half_regions     scythe upper half: aligned, tilting, falling, lying
#   bottom_half_regions  scythe lower half: standing cut, buckling, slumped
#   fragment_regions     up to 5 detached pieces (head, arm, torso, leg, gib)
# Body-family regions are drawn with their BOTTOM row on the death point's
# ground line; fragments are centred on their flying point. Pieces falling to
# the left use the mirrored region.
# ---------------------------------------------------------------------------

const MAX_BODY_FRAMES := 4
const MAX_BOTTOM_FRAMES := 3
const MAX_FRAGMENTS := 5

@export var atlas: Texture2D
# Metres per texel of the sheet (the built-in art uses 0.05).
@export_range(0.005, 0.5, 0.001) var pixel_size: float = WorldPixel.SIZE
@export var body_regions: Array[Rect2i] = []
@export var stump_regions: Array[Rect2i] = []
@export var top_half_regions: Array[Rect2i] = []
@export var bottom_half_regions: Array[Rect2i] = []
@export var fragment_regions: Array[Rect2i] = []


func valid_regions() -> int:
	# Regions that lie fully inside the sheet (0 without a sheet).
	if atlas == null:
		return 0
	var bounds := Rect2i(Vector2i.ZERO, Vector2i(atlas.get_width(), atlas.get_height()))
	var count := 0
	for list: Array[Rect2i] in [body_regions, stump_regions, top_half_regions, bottom_half_regions, fragment_regions]:
		for region in list:
			if region.size.x > 0 and region.size.y > 0 and bounds.encloses(region):
				count += 1
	return count


func is_usable() -> bool:
	return atlas != null and valid_regions() > 0 and is_finite(pixel_size) and pixel_size > 0.0


func frozen_regions() -> Dictionary:
	# Plain COPIES of every list (the renderer's registered snapshot).
	return {"body": body_regions.duplicate(), "stump": stump_regions.duplicate(),
		"top_half": top_half_regions.duplicate(), "bottom_half": bottom_half_regions.duplicate(),
		"fragment": fragment_regions.duplicate()}


func problems() -> PackedStringArray:
	var found := PackedStringArray()
	if atlas == null:
		found.append("no death art sheet (atlas) assigned")
		return found
	if valid_regions() == 0:
		found.append("no region lies inside the %dx%d sheet" % [atlas.get_width(), atlas.get_height()])
	if body_regions.size() > MAX_BODY_FRAMES or stump_regions.size() > MAX_BODY_FRAMES \
			or top_half_regions.size() > MAX_BODY_FRAMES:
		found.append("body / stump / top-half lists use at most %d frames; extra frames are ignored" % MAX_BODY_FRAMES)
	if bottom_half_regions.size() > MAX_BOTTOM_FRAMES:
		found.append("bottom-half list uses at most %d frames; extra frames are ignored" % MAX_BOTTOM_FRAMES)
	if fragment_regions.size() > MAX_FRAGMENTS:
		found.append("at most %d fragments are drawn; extra regions are ignored" % MAX_FRAGMENTS)
	return found
