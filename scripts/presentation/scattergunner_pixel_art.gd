extends RefCounted

# ---------------------------------------------------------------------------
# The scattergunner effects use the shared scattergunner.tres atlas.
# Sheet regions and pivots are editable independently of damage and timing.
#
# OWNERSHIP (the only gate for every Scattergunner-only look)
# Player stamps AttackPayload.shot_style = STYLE_ID at the trigger when its
# weapon IS the shotgun resource (WEAPON_PATH); the existing snapshot copy
# carries it into boosted copies and the Double Blast follow-up, so a pellet
# keeps the style it was FIRED with. Heavy Impact keeps the same provenance
# frozen in its ImpactContext (`style`, set by Player when the context is
# created), so an armed body still knows its trigger's style after a loadout or
# Ultimate change. owns() is false for every other weapon, for payloads built
# without a Player (tests, from_stats) and for an INCENDIARY (Dragon Breath)
# trigger: its flame shells, trail and report stay exactly as before, and its
# Heavy Impact context carries no style (no puff, no impact cue).
# Shrapnel Charge shards are owned by ShrapnelField (a Scattergunner-only
# skill model) and always use the shard look below.
#
# UPRIGHT ATLAS (camera-facing, 0.05 m per texel like the drops; alpha 0/1,
# alpha-scissor so it writes depth like the drops; a one-texel dark tinted
# outline around every painted shape; <= 6 colours per family)
#   MUZZLE   PRIMARY  the broad directed blast star (~12 x 10 visible
#                     texels facing east), ONE per accepted volley
#            FOLLOW   the Double Blast follow-up: its OWN smaller drawing
#                     (~8 x 7), never a scaled primary
#            3 frames x 8 octants each, pivot = barrel tip
#   PELLET   a compact lead pellet with a one-texel streak, 8 octants
#   HIT      PLAIN    small X spark (7 x 7, 3 frames)
#            PIERCE   reduced through-hit fleck (Breach Shot, 2 frames)
#   IMPACT   Heavy Impact: a low sand puff and 2-3 angular stone chips,
#            4 frames, foot pivot, SIDE_RIGHT / SIDE_LEFT mirror
#   STING    shard strike: a metal glint with sand flecks, 3 frames, foot pivot
#   SHARD    3 shapes x (LAND, REST, GLINT), ~5 x 4 texels + outline, foot pivot
#   DUST     Backpedal slip: a low streak and two puffs, 3 frames, foot pivot,
#            SIDE_RIGHT / SIDE_LEFT mirror
# Directions use GunslingerArt's exact 0/45/90-degree texel steps (STEPS) and
# its octant mapping; nothing is rotated or scaled at run time.
#
# GROUND ART (flat plane, 0.10 m cells like PixelShadows)
#   shard shadow  4 x 2 cells, two fixed opacity steps, priority -5 (under
#                 every actor like PixelShadows); the shared mesh of every
#                 ShrapnelField shard node
#
# CACHES: 1 atlas, 1 shader material (GunslingerArt's atlas shader source, no
# TIME), 1 quad, 1 shadow plane + material. Nothing per hit or per frame.
# ---------------------------------------------------------------------------

const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")

enum Kind { MUZZLE, PELLET, HIT, IMPACT, STING, SHARD, DUST }

const STYLE_ID := &"scattergunner"
const WEAPON_PATH := "res://data/weapons/shotgun.tres"
# Optional decorative cue of a CONFIRMED Heavy Impact body collision.
const IMPACT_CUE := &"heavy_impact_collision"

const PIXEL_SIZE := WorldPixel.SIZE
const CELL_SIZE := 0.1
const ATLAS_WIDTH := 256
const GUTTER := 1

const MUZZLE_PRIMARY := 0
const MUZZLE_FOLLOW := 1
const HIT_PLAIN := 0
const HIT_PIERCE := 1
const SIDE_RIGHT := 0
const SIDE_LEFT := 1
const SHARD_SHAPES := 3
const SHARD_LAND := 0
const SHARD_REST := 1
const SHARD_GLINT := 2

const FAST := 1.0 / 24.0
const SLOW := 1.0 / 12.0
# Shard sprite frames from the shard's own active age (ShrapnelField).
const SHARD_LAND_SECONDS := 2.0 / 24.0
const SHARD_GLINT_PERIOD := 0.75
const SHARD_GLINT_SECONDS := 1.0 / 12.0

const K_EMPTY := 0
const K_OUTLINE := 1
const K_DARK := 2
const K_BODY := 3
const K_LIGHT := 4
const K_CORE := 5
const K_ACCENT := 6

const CLEAR := Color(0.0, 0.0, 0.0, 0.0)
# Own weapon fire: amber / gold with a smoke accent (never the lava reds).
const MUZZLE_COLORS := [CLEAR, Color(0.26, 0.12, 0.03), Color(0.74, 0.36, 0.06), Color(1.0, 0.64, 0.16),
	Color(1.0, 0.86, 0.42), Color(1.0, 0.98, 0.84), Color(0.46, 0.40, 0.34)]
# Lead / brass pellet.
const PELLET_COLORS := [CLEAR, Color(0.20, 0.12, 0.05), Color(0.60, 0.40, 0.14), Color(0.92, 0.72, 0.30),
	Color(1.0, 0.90, 0.58), Color(1.0, 1.0, 0.88), Color(1.0, 1.0, 0.88)]
const HIT_COLORS := [CLEAR, Color(0.26, 0.12, 0.03), Color(0.74, 0.36, 0.06), Color(1.0, 0.64, 0.16),
	Color(1.0, 0.86, 0.42), Color(1.0, 0.98, 0.84), Color(1.0, 0.98, 0.84)]
# Sand puff with grey stone chips.
const SAND_COLORS := [CLEAR, Color(0.24, 0.16, 0.08), Color(0.56, 0.42, 0.25), Color(0.80, 0.65, 0.42),
	Color(0.94, 0.84, 0.62), Color(1.0, 0.95, 0.80), Color(0.44, 0.40, 0.38)]
# Steel shards / strike glint with a sand accent.
const STEEL_COLORS := [CLEAR, Color(0.10, 0.10, 0.13), Color(0.36, 0.36, 0.40), Color(0.60, 0.62, 0.66),
	Color(0.84, 0.86, 0.88), Color(1.0, 1.0, 0.94), Color(0.80, 0.65, 0.42)]
const SHADOW_COLOR := Color(0.12, 0.08, 0.05)

const MUZZLE_SIZES := [23, 15]
# Muzzle recipes per variant and frame:
#   [core offset (texels forward of the barrel tip), core radius (0 = plus,
#    < 0 = none), core key, ring key,
#    rays [[relative octant, from, to, inner key, outer key], ...],
#    dots [[relative octant, distance, key], ...]]
# Every texel stays inside its canvas for all 8 octants (the primary canvas
# 23 keeps offsets within +-10 of the pivot, the follow-up 15 within +-6).
const MUZZLE_RECIPES := [
	[
		[2, 1.5, K_CORE, K_LIGHT, [[0, 1, 8, K_LIGHT, K_BODY], [1, 1, 3, K_LIGHT, K_BODY], [-1, 1, 3, K_LIGHT, K_BODY],
			[2, 1, 2, K_BODY, K_DARK], [-2, 1, 2, K_BODY, K_DARK]], [[1, 4, K_DARK], [-1, 4, K_DARK]]],
		[2, 0.0, K_LIGHT, K_BODY, [[0, 2, 8, K_BODY, K_DARK], [1, 2, 4, K_BODY, K_DARK], [-1, 2, 4, K_BODY, K_DARK],
			[2, 2, 3, K_DARK, K_DARK], [-2, 2, 3, K_DARK, K_DARK]], [[1, 6, K_LIGHT], [-1, 6, K_LIGHT]]],
		[2, -1.0, K_EMPTY, K_EMPTY, [], [[0, 4, K_ACCENT], [0, 6, K_ACCENT], [1, 4, K_ACCENT], [-1, 4, K_ACCENT],
			[2, 2, K_ACCENT], [-2, 2, K_ACCENT], [0, 8, K_DARK]]],
	],
	[
		[1, 0.0, K_CORE, K_LIGHT, [[0, 1, 4, K_LIGHT, K_BODY], [1, 1, 2, K_BODY, K_DARK], [-1, 1, 2, K_BODY, K_DARK]], []],
		[2, -1.0, K_EMPTY, K_EMPTY, [[0, 0, 3, K_BODY, K_DARK], [1, 1, 2, K_DARK, K_DARK], [-1, 1, 2, K_DARK, K_DARK]], []],
		[2, -1.0, K_EMPTY, K_EMPTY, [], [[0, 3, K_ACCENT], [1, 2, K_ACCENT], [-1, 2, K_ACCENT]]],
	],
]
const PELLET_SIZE := 9
const IMPACT_SIZE := Vector2i(15, 12)
const STING_SIZE := Vector2i(9, 8)
const SHARD_SIZE := Vector2i(9, 7)
const DUST_SIZE := Vector2i(13, 7)
# Shard shapes on a 5 x 4 grid (x 0..4, y 0..3, y = 3 on the floor).
const SHARD_RECIPES := [
	[[4, 0, K_LIGHT], [3, 1, K_LIGHT], [4, 1, K_BODY], [1, 2, K_LIGHT], [2, 2, K_BODY], [3, 2, K_DARK], [0, 3, K_BODY],
		[1, 3, K_DARK], [2, 3, K_DARK]],
	[[2, 0, K_LIGHT], [1, 1, K_LIGHT], [2, 1, K_BODY], [1, 2, K_BODY], [2, 2, K_BODY], [3, 2, K_DARK], [0, 3, K_BODY],
		[1, 3, K_DARK], [2, 3, K_DARK], [3, 3, K_DARK]],
	[[0, 1, K_LIGHT], [0, 2, K_BODY], [1, 2, K_LIGHT], [2, 2, K_BODY], [0, 3, K_DARK], [1, 3, K_DARK], [2, 3, K_BODY],
		[3, 3, K_BODY], [4, 3, K_LIGHT]],
]
# Shadow plane under a shard (cells).
const SHADOW_CELLS := Vector2i(4, 2)
const SHADOW_PRIORITY := -5

const SHEET := preload("res://assets/sprites/effects/scattergunner.tres")
static var _atlas: Texture2D = null
# The CPU copy of the atlas (headless-safe art checks; the GPU texture of a
# dummy renderer cannot be read back).
static var _atlas_image: Image = null
# key -> [Rect2i atlas rect, Vector2 pivot (texels), Rect2 uv rect]
static var _cells: Dictionary = {}
static var _material: ShaderMaterial = null
static var _quad: QuadMesh = null
static var _shadow_mesh: PlaneMesh = null
# Diagnostics (tests / probes only; never read by gameplay).
static var atlas_builds: int = 0
static var shadow_builds: int = 0


# ---------------------------------------------------------------- ownership --

static func style_for_weapon(weapon: Resource) -> StringName:
	# The shotgun resource itself (see OWNERSHIP); nothing else.
	if weapon != null and weapon.resource_path == WEAPON_PATH:
		return STYLE_ID
	return &""


static func owns(payload: AttackPayload) -> bool:
	return payload != null and payload.shot_style == STYLE_ID and not payload.incendiary


static func owns_impact_style(style: StringName) -> bool:
	return style == STYLE_ID


static func muzzle_variant(payload: AttackPayload) -> int:
	return MUZZLE_FOLLOW if payload != null and payload.is_follow_up else MUZZLE_PRIMARY


# ------------------------------------------------------------------- atlas --

static func key_of(kind: int, variant: int, frame: int, octant: int) -> int:
	return ((kind * 8 + variant) * 8 + frame) * 8 + octant


static func is_directional(kind: int) -> bool:
	return kind == Kind.MUZZLE or kind == Kind.PELLET


static func variant_count(kind: int) -> int:
	match kind:
		Kind.MUZZLE, Kind.HIT, Kind.IMPACT, Kind.DUST:
			return 2
		Kind.SHARD:
			return SHARD_SHAPES
	return 1


static func frame_count(kind: int, variant: int) -> int:
	match kind:
		Kind.MUZZLE, Kind.STING, Kind.DUST, Kind.SHARD:
			return 3
		Kind.HIT:
			return 2 if variant == HIT_PIERCE else 3
		Kind.IMPACT:
			return 4
	return 1


static func is_foot_pivot(kind: int) -> bool:
	return kind == Kind.IMPACT or kind == Kind.STING or kind == Kind.SHARD or kind == Kind.DUST


static func timeline(kind: int, variant: int) -> Array[float]:
	# Seconds per frame on the gameplay clock; flashes run 24 fps, the sand
	# puffs 12 fps. SHARD has no timeline (its frame follows the shard's age).
	var result: Array[float] = []
	if kind == Kind.SHARD or kind == Kind.PELLET:
		return result
	var seconds := SLOW if kind == Kind.IMPACT or kind == Kind.DUST else FAST
	for index in range(frame_count(kind, variant)):
		result.append(seconds)
	return result


static func frame_at(durations: Array[float], age: float) -> int:
	return GunArt.frame_at(durations, age)


static func total_seconds(kind: int, variant: int) -> float:
	var total := 0.0
	for seconds in timeline(kind, variant):
		total += seconds
	return total


static func shard_frame(age: float, serial: int) -> int:
	# LAND for its first frames, then REST with a brief deterministic GLINT
	# (phase from the shard's serial, never from an RNG).
	if age < SHARD_LAND_SECONDS:
		return SHARD_LAND
	var phase := fposmod(age + float(posmod(serial * 37, 100)) * 0.01 * SHARD_GLINT_PERIOD, SHARD_GLINT_PERIOD)
	return SHARD_GLINT if phase < SHARD_GLINT_SECONDS else SHARD_REST


static func shard_shape(serial: int) -> int:
	return posmod(serial, SHARD_SHAPES)


static func atlas_texture() -> Texture2D:
	if _atlas == null:
		_build_atlas()
	return _atlas


static func atlas_image() -> Image:
	if _atlas_image == null:
		_atlas_image = atlas_texture().get_image()
	return _atlas_image


static func cell_image(kind: int, variant: int, frame: int, octant: int) -> Image:
	# One cell cut from the CPU atlas copy (tests); null when missing.
	var entry := cell(kind, variant, frame, octant)
	if entry.size() < 3:
		return null
	var rect: Rect2i = entry[0]
	return atlas_image().get_region(rect)


static func has_cell(kind: int, variant: int, frame: int, octant: int) -> bool:
	atlas_texture()
	return _cells.has(key_of(kind, variant, frame, octant))


static func cell(kind: int, variant: int, frame: int, octant: int) -> Array:
	# [Rect2i atlas rect, Vector2 pivot in texels, Rect2 uv]; non-directional
	# kinds ignore the octant.
	atlas_texture()
	var entry: Variant = _cells.get(key_of(kind, variant, frame, octant if is_directional(kind) else 0))
	return entry as Array if entry is Array else []


static func cell_count() -> int:
	atlas_texture()
	return _cells.size()


static func octant_of(direction: Vector3, right: Vector3, up: Vector3) -> int:
	return GunArt.octant_of(direction, right, up)


static func upright_material() -> ShaderMaterial:
	if _material == null:
		var shader := Shader.new()
		# The same CPU-driven atlas shader as the Gunslinger (no TIME).
		shader.code = GunArt.WEAPON_SHADER_CODE
		_material = ShaderMaterial.new()
		_material.shader = shader
		_material.set_shader_parameter(&"atlas", atlas_texture())
		_material.set_shader_parameter(&"sidearms", preload("res://assets/sprites/weapons/shotguns.png"))
	return _material


static func upright_quad() -> QuadMesh:
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2.ONE
		_quad.material = upright_material()
	return _quad


static func colors_for(kind: int) -> Array:
	match kind:
		Kind.MUZZLE:
			return MUZZLE_COLORS
		Kind.PELLET:
			return PELLET_COLORS
		Kind.HIT:
			return HIT_COLORS
		Kind.IMPACT, Kind.DUST:
			return SAND_COLORS
	return STEEL_COLORS


static func _build_atlas() -> void:
	_atlas = SHEET.sheet
	var size := _atlas.get_size()
	for key: int in SHEET.regions:
		var frame: AtlasTexture = SHEET.regions[key]
		var rect := Rect2i(frame.region)
		var uv := Rect2(frame.region.position / size, frame.region.size / size)
		_cells[key] = [rect, SHEET.pivots[key], uv]
	atlas_builds += 1


const MARKS := preload("res://assets/sprites/effects/marks.tres")

static func shadow_image() -> Image:
	return MARKS.regions[&"shadow"].get_image()


static func shard_shadow_mesh() -> PlaneMesh:
	# The shared, immutable ground shadow of every live shard (one plane, one
	# material; ShrapnelField's per-shard node uses it).
	if _shadow_mesh == null:
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		material.render_priority = SHADOW_PRIORITY
		material.albedo_texture = ImageTexture.create_from_image(shadow_image())
		_shadow_mesh = PlaneMesh.new()
		_shadow_mesh.size = Vector2(SHADOW_CELLS) * CELL_SIZE
		_shadow_mesh.material = material
		shadow_builds += 1
	return _shadow_mesh
