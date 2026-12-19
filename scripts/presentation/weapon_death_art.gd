extends RefCounted

# ---------------------------------------------------------------------------
# The weapon death effects use the shared weapon_death.tres atlas.
# Sheet regions and pivots are editable independently of damage and timing.
#
# PALETTES (<= 6 colours per family, a one-texel dark outline per shape)
#   BODY    the base Walker's red (walker.tres colour 0.85 / 0.08 / 0.07) in
#           light / body / dark bands, a pale flesh CUT face and an ivory bone
#           accent; stylized small body pieces, no zombie sprite dependency
#   BLOOD   the Reaper's dark blood family (never toxic green, never lava)
#   STEEL   the Reaper's scythe steel for the slash line
#
# KINDS (variant x frame per kind; key_of packs kind / variant / frame)
#   BODY         27x27, the whole Walker silhouette: recoil lean, lean, sag,
#                heap on the ground (pistol). Variant SIDE_RIGHT / SIDE_LEFT
#                (mirrored) = the screen side the body falls to
#   STUMP        27x27, the shotgun's BURSTING silhouette: cracked whole body,
#                ragged stump, sagging stump, slumped stump
#   TOP_HALF     27x27, the scythe's upper half: aligned with its cut face,
#                tilting, falling, lying on the ground
#   BOTTOM_HALF  27x27, the scythe's lower half: standing cut, buckling,
#                slumped
#   FRAGMENT     11x11, five detached pieces (head, arm, torso chunk, leg,
#                gib): flying / settled
#   BURST_SMALL  21x21, the pistol's short DIRECTED blood burst, 8 screen
#                octants x 3 frames
#   BURST_WIDE   31x31, the shotgun's stronger, wider burst, 8 octants x 4
#   DROP         5x6, a falling drop / its small splat
#   SLASH        33x13, the scythe's clear slash line (steel), 3 frames
#   ARC          31x17, the blood arc thrown off the cut, 3 frames
#   POOL         flat ground pool, POOL_SMALL 19x15 / POOL_WIDE 29x19, spread
#                0..2 (texture +x = the hit direction on the ground)
#   STREAK       flat 35x9 ground streak: SPATTER (along the shot) / CUT (along
#                the slash line), fresh / settled
# The 27x27 body-family canvases share ONE ground line (their bottom texel
# row is the capsule's lowest screen point), so the renderer anchors every
# body piece at the same screen centre and only moves / re-depths it.
# FADE: every settling kind (body family, fragments, drops, pools, streaks)
# also has a FADE copy (variant | FADE): the same drawing with a checkerboard
# of texels removed. Alpha scissor keeps the pixels crisp; "fading" is this
# dithered copy for the last FADE seconds, never a soft alpha ramp.
#
# CACHES: 1 atlas (+ its CPU image for headless checks), 1 shader material
# (the Gunslinger's CPU-driven atlas shader, no TIME), 1 unit quad. Nothing is
# created per death, piece or frame.
# ---------------------------------------------------------------------------

const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")

enum Kind { BODY, STUMP, TOP_HALF, BOTTOM_HALF, FRAGMENT, BURST_SMALL, BURST_WIDE, DROP, SLASH, ARC, POOL, STREAK }

const PIXEL_SIZE := WorldPixel.SIZE
const ATLAS_WIDTH := 256
const GUTTER := 1
# Variant bit of the dithered FADE copy.
const FADE := 16
const SIDE_RIGHT := 0
const SIDE_LEFT := 1
const POOL_SMALL := 0
const POOL_WIDE := 1
const STREAK_SPATTER := 0
const STREAK_CUT := 1
const FRAG_HEAD := 0
const FRAG_ARM := 1
const FRAG_TORSO := 2
const FRAG_LEG := 3
const FRAG_GIB := 4
const FRAGMENT_SHAPES := 5
# The body-family canvas (texels) and its centre (pivot) row.
const BODY_CANVAS := 27

const K_EMPTY := 0
const K_OUTLINE := 1
const K_DARK := 2
const K_BODY := 3
const K_LIGHT := 4
const K_CORE := 5
const K_ACCENT := 6

const CLEAR := Color(0.0, 0.0, 0.0, 0.0)
# Walker body: [_, outline, dark, body, light, flesh cut, bone].
const BODY_COLORS := [CLEAR, Color(0.18, 0.02, 0.03), Color(0.48, 0.04, 0.04), Color(0.78, 0.08, 0.07),
	Color(0.93, 0.26, 0.19), Color(0.98, 0.64, 0.54), Color(0.93, 0.86, 0.74)]
# Blood (ReaperPixelArt.BLOOD_COLORS family).
const BLOOD_COLORS := [CLEAR, Color(0.14, 0.02, 0.04), Color(0.32, 0.02, 0.04), Color(0.55, 0.04, 0.06),
	Color(0.76, 0.12, 0.12), Color(0.95, 0.45, 0.40), Color(0.32, 0.02, 0.04)]
# Scythe steel (ReaperPixelArt.STEEL_COLORS family) with a blood accent.
const STEEL_COLORS := [CLEAR, Color(0.10, 0.06, 0.12), Color(0.30, 0.30, 0.38), Color(0.62, 0.66, 0.72),
	Color(0.88, 0.90, 0.90), Color(1.0, 1.0, 0.94), Color(0.55, 0.04, 0.06)]

const FRAGMENT_SIZE := Vector2i(11, 11)
const BURST_SMALL_SIZE := Vector2i(21, 21)
const BURST_WIDE_SIZE := Vector2i(31, 31)
const DROP_SIZE := Vector2i(5, 6)
const SLASH_SIZE := Vector2i(33, 13)
const ARC_SIZE := Vector2i(31, 17)
const POOL_SMALL_SIZE := Vector2i(19, 15)
const POOL_WIDE_SIZE := Vector2i(29, 19)
const STREAK_SIZE := Vector2i(35, 9)

# Pistol burst droplets per frame: [distance (texels), lateral (texels), key].
const SMALL_SPRAY := [
	[[1.0, 0.0, K_CORE], [2.5, 0.0, K_LIGHT], [3.5, 1.0, K_BODY], [3.5, -1.0, K_BODY], [5.0, 0.4, K_LIGHT],
		[4.5, 2.0, K_BODY], [4.5, -2.0, K_BODY], [6.0, -0.6, K_BODY]],
	[[3.0, 0.0, K_BODY], [5.0, 1.4, K_LIGHT], [5.5, -1.2, K_LIGHT], [7.0, 0.3, K_BODY], [6.5, 2.6, K_DARK],
		[6.5, -2.6, K_DARK], [8.5, -0.8, K_BODY]],
	[[6.0, 1.8, K_DARK], [7.5, -1.6, K_DARK], [9.0, 0.6, K_DARK], [8.0, 3.0, K_DARK]],
]
# Shotgun burst droplets per frame (stronger and wider).
const WIDE_SPRAY := [
	[[1.5, 0.0, K_CORE], [3.0, 2.0, K_LIGHT], [3.0, -2.0, K_LIGHT], [5.0, 0.0, K_LIGHT], [5.5, 3.5, K_BODY],
		[5.5, -3.5, K_BODY], [7.0, 1.5, K_BODY], [7.0, -1.5, K_BODY], [8.5, 4.5, K_BODY], [8.5, -4.5, K_BODY],
		[9.5, 0.0, K_LIGHT]],
	[[4.0, 0.0, K_BODY], [6.5, 3.0, K_LIGHT], [6.5, -3.0, K_LIGHT], [9.0, 1.0, K_LIGHT], [9.0, -1.0, K_BODY],
		[10.5, 5.0, K_BODY], [10.5, -5.0, K_BODY], [12.0, 2.5, K_BODY], [12.0, -2.5, K_BODY], [8.0, 6.0, K_DARK],
		[8.0, -6.0, K_DARK]],
	[[8.0, 2.0, K_BODY], [8.0, -2.0, K_BODY], [11.0, 4.0, K_DARK], [11.0, -4.0, K_DARK], [13.0, 0.5, K_BODY],
		[12.5, 6.5, K_DARK], [12.5, -6.5, K_DARK]],
	[[11.0, 3.0, K_DARK], [12.5, -2.5, K_DARK], [13.5, 5.5, K_DARK], [13.5, -0.5, K_DARK]],
]

const SHEET := preload("res://assets/sprites/effects/weapon_death.tres")
static var _atlas: Texture2D = null
# The CPU copy of the atlas (headless-safe art checks).
static var _atlas_image: Image = null
# key -> [Rect2i atlas rect, Vector2 pivot (texels), Rect2 uv rect]
static var _cells: Dictionary = {}
static var _material: ShaderMaterial = null
static var _quad: QuadMesh = null
# Diagnostics (tests / probes only; never read by gameplay).
static var atlas_builds: int = 0


# ------------------------------------------------------------------- table --

static func key_of(kind: int, variant: int, frame: int) -> int:
	return (kind * 32 + variant) * 8 + frame


static func variant_count(kind: int) -> int:
	# Base variants (without the FADE bit).
	match kind:
		Kind.BODY, Kind.STUMP, Kind.TOP_HALF, Kind.BOTTOM_HALF, Kind.SLASH, Kind.ARC, Kind.POOL, Kind.STREAK:
			return 2
		Kind.FRAGMENT:
			return FRAGMENT_SHAPES
		Kind.BURST_SMALL, Kind.BURST_WIDE:
			return 8
	return 1


static func frame_count(kind: int) -> int:
	match kind:
		Kind.BODY, Kind.STUMP, Kind.TOP_HALF, Kind.BURST_WIDE:
			return 4
		Kind.BOTTOM_HALF, Kind.BURST_SMALL, Kind.SLASH, Kind.ARC, Kind.POOL:
			return 3
	return 2


static func has_fade(kind: int) -> bool:
	# Short flashes end before any fade; everything that SETTLES fades.
	return kind != Kind.BURST_SMALL and kind != Kind.BURST_WIDE and kind != Kind.SLASH and kind != Kind.ARC


static func is_flat(kind: int) -> bool:
	# Ground decals lie flat on the floor (the renderer's flat basis).
	return kind == Kind.POOL or kind == Kind.STREAK


static func is_body(kind: int) -> bool:
	return kind == Kind.BODY or kind == Kind.STUMP or kind == Kind.TOP_HALF or kind == Kind.BOTTOM_HALF


static func colors_for(kind: int) -> Array:
	if is_body(kind) or kind == Kind.FRAGMENT:
		return BODY_COLORS
	if kind == Kind.SLASH:
		return STEEL_COLORS
	return BLOOD_COLORS


# ------------------------------------------------------------------- cache --

static func atlas_texture() -> Texture2D:
	if _atlas == null:
		_build_atlas()
	return _atlas


static func atlas_image() -> Image:
	if _atlas_image == null:
		_atlas_image = atlas_texture().get_image()
	return _atlas_image


static func has_cell(kind: int, variant: int, frame: int) -> bool:
	atlas_texture()
	return _cells.has(key_of(kind, variant, frame))


static func cell(kind: int, variant: int, frame: int) -> Array:
	# [Rect2i atlas rect, Vector2 pivot in texels, Rect2 uv]; [] when missing.
	atlas_texture()
	var entry: Variant = _cells.get(key_of(kind, variant, frame))
	return entry as Array if entry is Array else []


static func cell_image(kind: int, variant: int, frame: int) -> Image:
	var entry := cell(kind, variant, frame)
	if entry.size() < 3:
		return null
	return atlas_image().get_region(entry[0] as Rect2i)


static func cell_count() -> int:
	atlas_texture()
	return _cells.size()


static func upright_material() -> ShaderMaterial:
	if _material == null:
		var shader := Shader.new()
		# The SAME CPU-driven, nearest-filtered, alpha-scissor atlas shader as
		# the Gunslinger / Reaper renderers (no TIME; depth-tested and written).
		shader.code = GunArt.SHADER_CODE
		_material = ShaderMaterial.new()
		_material.shader = shader
		_material.set_shader_parameter(&"atlas", atlas_texture())
	return _material


static func quad() -> QuadMesh:
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2.ONE
		_quad.material = upright_material()
	return _quad


static func prewarm() -> void:
	atlas_texture()
	quad()


static func _build_atlas() -> void:
	_atlas = SHEET.sheet
	var size := _atlas.get_size()
	for key: int in SHEET.regions:
		var frame: AtlasTexture = SHEET.regions[key]
		var rect := Rect2i(frame.region)
		var uv := Rect2(frame.region.position / size, frame.region.size / size)
		_cells[key] = [rect, SHEET.pivots[key], uv]
	atlas_builds += 1
