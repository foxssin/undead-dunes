@tool
class_name WeaponLook
extends Resource

# ---------------------------------------------------------------------------
# WeaponLook: the data-driven, PURELY COSMETIC look of a player's standard
# weapon (docs/ARCHITECTURE.md "Weapon looks and skin accents"). Referenced by
# ActorAppearance.weapon_look; the shipped looks live in
# res://data/appearances/weapon_looks/<weapon>_look.tres.
#
# CONTRACT
#   art        sprite_frames with an idle animation (the resting frame) and an
#              attack animation (one trigger / swing, ending on the resting
#              frame). Every cell points RIGHT (+X of the art).
#   grip       the texel (from a cell's upper-left corner) held in the hands;
#              it sits on the weapon swing origin, so aim, swing, Whirlwind
#              and the Titan scale turn the art around the hands.
#   size       pixel_size in metres per texel at rest (scaled only by the
#              swing node, e.g. the Titan Scythe x2.5).
#   anchor     a presentation-only offset of the grip in weapon space
#              (x = right of the aim, y = up, -z = along the aim).
#   head       head_texels: texels from the grip along the art's +X to the
#              blade root of a scythe-like weapon. When > 0 the code-built
#              head node (the Titan crescent's parent) is moved there while
#              this look is shown; 0 keeps the code-built head.
#   cover      hand_cover_*: OPTIONAL, for body sheets that already draw a
#              small weapon in some cells. In exactly those cells of exactly
#              that sheet (path AND pixel size must match) the grip is placed
#              on the drawn hand, so the new weapon covers the baked one. The
#              body art itself is never changed.
#   accent     ultimate_accent tints BOTH Ultimates of the character while one
#              is shown; ultimate_accents (Ultimate id -> Color) overrides it
#              per Ultimate. WHITE (the default) keeps the shipped palette.
#
# NEVER
# Any gameplay value: origins, hit tests, timers, stats, RNG, collision, sound
# and saves read nothing from here. Shared and read-only at runtime: a Player
# resolves its own look (Player.weapon_look_override wins over the
# appearance) and never writes this resource or its SpriteFrames.
# ---------------------------------------------------------------------------

@export var sprite_frames: SpriteFrames
@export var idle_animation: StringName = &"idle"
@export var attack_animation: StringName = &"attack"
@export var grip: Vector2 = Vector2.ZERO
@export_range(0.001, 0.2, 0.001) var pixel_size: float = 0.025
@export var anchor: Vector3 = Vector3.ZERO
# Metres the art is moved towards the camera (along the view axis, so its
# screen position does not change) to stay in front of the body it is held by.
@export_range(0.0, 2.0, 0.01) var camera_nudge: float = 0.55
@export_range(0.0, 512.0, 0.5) var head_texels: float = 0.0

# Texels measured from the top left of each frame. Zero means no barrel.
@export_range(-0.75, 0.75) var rear_depth := 0.0
@export var muzzle := Vector2.ZERO
@export var attack_muzzles := PackedVector2Array()

@export_group("Projected poses", "angle_")
## North, north-east, south-east and south. West mirrors east.
@export var angle_atlas: Texture2D
@export_range(0, 7) var angle_row := 0
@export var angle_grips: PackedVector2Array
@export var angle_muzzles: PackedVector2Array
@export var angle_sizes: PackedVector2Array
@export_group("Wall clearance")
@export_range(0.0, 80.0) var tuck_degrees := 68.0
@export_range(1.0, 25.0) var raise_speed := 7.5
@export_range(0.0, 0.5) var fallback_grip := 0.0

@export_group("Carry and follow-through")
@export var shoulder_carry := false
@export_range(-90.0, 90.0) var carry_degrees := 34.0
@export var carry_offset := Vector2(-0.49, 0.60)
@export_range(0.1, 2.0) var chain_seconds := 0.85
@export_range(0.01, 0.2) var draw_seconds := 0.065
@export_range(0.05, 0.8) var stow_seconds := 0.28
@export_group("Hand cover")
@export_file("*.png") var hand_cover_sheet: String = ""
@export var hand_cover_sheet_size: Vector2i = Vector2i.ZERO
# Vector2i (the cell's upper-left texel in the sheet) -> Vector2 (the hand
# texel inside that cell).
@export var hand_cover_cells: Dictionary = {}

@export_group("Ultimate accent")
@export var ultimate_accent: Color = Color.WHITE
# StringName (Ultimate id) -> Color.
@export var ultimate_accents: Dictionary = {}


func problems() -> PackedStringArray:
	# Why this look cannot be shown (empty = usable). A Player with a rejected
	# look keeps its code-built weapon.
	var found := PackedStringArray()
	if sprite_frames == null:
		found.append("weapon look: no sprite_frames")
		return found
	for animation_name: StringName in [idle_animation, attack_animation]:
		if not sprite_frames.has_animation(animation_name) or sprite_frames.get_frame_count(animation_name) < 1:
			found.append("weapon look: missing animation '%s'" % animation_name)
		elif sprite_frames.get_frame_texture(animation_name, 0) == null:
			found.append("weapon look: animation '%s' has no texture" % animation_name)
	if not (is_finite(pixel_size) and pixel_size > 0.0):
		found.append("weapon look: pixel_size must be > 0")
	if not muzzle.is_finite() or not carry_offset.is_finite():
		found.append("weapon look: invalid barrel or carry point")
	if not attack_muzzles.is_empty() and (not sprite_frames.has_animation(attack_animation) or attack_muzzles.size() != sprite_frames.get_frame_count(attack_animation)):
		found.append("weapon look: muzzle list must match attack frames")
	for tip in attack_muzzles:
		if not tip.is_finite():
			found.append("weapon look: invalid animated muzzle")
			break
	if not (grip.is_finite() and anchor.is_finite() and is_finite(camera_nudge) and is_finite(head_texels)):
		found.append("weapon look: non-finite placement")
	return found


func cell_size() -> Vector2:
	# Texels of one cell (the idle frame); zero when unusable.
	if sprite_frames == null or not sprite_frames.has_animation(idle_animation):
		return Vector2.ZERO
	var texture := sprite_frames.get_frame_texture(idle_animation, 0)
	return texture.get_size() if texture != null else Vector2.ZERO


func sprite_offset(flipped: bool) -> Vector2:
	# Sprite3D offset (texels, centred sprite) that puts the grip texel on the
	# node origin; with flip_v the vertical part is mirrored so the grip stays.
	var size := cell_size()
	var vertical := grip.y - size.y * 0.5
	return Vector2(size.x * 0.5 - grip.x, -vertical if flipped else vertical)


func head_reach() -> float:
	# Metres from the grip to the blade root at rest (0 = no authored head).
	return maxf(head_texels, 0.0) * pixel_size if is_finite(head_texels) else 0.0


func hand_texel(texture: Texture2D) -> Variant:
	# The authored hand texel (Vector2) of the body frame `texture`, or null.
	# Only an AtlasTexture cell of exactly hand_cover_sheet (same path, same
	# pixel size) that is listed in hand_cover_cells qualifies.
	var cell := texture as AtlasTexture
	if cell == null or cell.atlas == null or hand_cover_sheet == "" or hand_cover_cells.is_empty():
		return null
	if cell.atlas.resource_path != hand_cover_sheet or Vector2i(cell.atlas.get_size()) != hand_cover_sheet_size:
		return null
	var key := Vector2i(cell.region.position)
	var value: Variant = hand_cover_cells.get(key)
	if value is Vector2 and (value as Vector2).is_finite():
		return value
	return null


func accent_for(ultimate_id: StringName) -> Color:
	# The cosmetic tint of one Ultimate (WHITE = the shipped palette).
	var value: Variant = ultimate_accents.get(ultimate_id, ultimate_accents.get(String(ultimate_id), ultimate_accent))
	return clean_accent(value)


static func clean_accent(value: Variant) -> Color:
	# A finite, opaque colour in 0..1 (anything else = WHITE).
	if not value is Color:
		return Color.WHITE
	var color: Color = value
	if not (is_finite(color.r) and is_finite(color.g) and is_finite(color.b)):
		return Color.WHITE
	return Color(clampf(color.r, 0.0, 1.0), clampf(color.g, 0.0, 1.0), clampf(color.b, 0.0, 1.0), 1.0)
