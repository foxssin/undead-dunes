extends RefCounted

# ---------------------------------------------------------------------------
# The gunslinger effects use the shared gunslinger.tres atlas.
# Sheet regions and pivots are editable independently of damage and timing.
#
# OWNERSHIP (the only gate for every Gunslinger-only look and report)
# Player stamps AttackPayload.shot_style = STYLE_ID at the trigger when its
# weapon IS the Gunslinger pistol resource (WEAPON_PATH). The stamp is copied
# with the snapshot (Hot Barrel / Steady Hand copies), so a bullet keeps the
# style it was FIRED with: a character, loadout or Ultimate change later never
# re-styles a bullet in flight. owns() is false for every other weapon, for
# payloads built without a Player (tests, from_stats) and for an incendiary
# (Dragon Breath) trigger, whose flame shell / trail / report stay untouched.
#
# UPRIGHT ATLAS (camera-facing, 0.05 m per texel like the drops; alpha 0/1,
# alpha-scissor so it writes depth like the drops; dark tinted outline added
# by _outline() around every painted shape; <= 6 colours per family)
#   MUZZLE          4 drawings x 3 frames x 8 octants, pivot = barrel tip:
#                   BASE   small directed star (~8 x 8 visible texels)
#                   SPLIT  widened fan, ONE per trigger (never per pellet)
#                   HOT    its OWN larger drawing (canvas 19, core + tongues),
#                          hot palette; never a scaled base star
#                   STEADY strongest report of a CONSUMED Steady Hand bonus,
#                          with steel side flares (the ring's colour)
#   PROJECTILE      compact slug, 1 frame x 8 octants x 4 variants
#   HOT_PROJECTILE  hot slug with a short coarse ember trail, 2 frames
#                   variant bits: SHOT_CRIT adds two rose jag tips beside the
#                   head, SHOT_RICOCHET swaps outline + dark tone to gold. The
#                   bits combine (hot + crit + ricochet coexist), each owns one
#                   channel, nothing overwrites another
#   HIT             HIT (7 x 7, 3 frames), HIT_CRIT (small jagged rose star,
#                   3 frames), PIERCE (reduced 5 x 5, 2 frames), PIERCE_CRIT
#   SPARK           ricochet sparks at the REAL redirect, aimed along the new
#                   direction, 3 frames x 8 octants
#   BLAST           Powder Mark explosion 24 x 24, 6 frames + 2 dark remnant
#                   frames; foot pivot; every opaque texel (and the ground it
#                   hides) stays inside the shipped minimum blast radius
# Directions are drawn per octant with exact 0/45/90-degree texel steps
# (STEPS), never rotated or scaled at run time.
#
# GROUND ART (flat planes, 0.10 m cells like PixelShadows / hazard rims)
#   steady ring     discreet foot ring: APPEAR (2), READY, RELEASE (2)
#   blast rim       the EXACT blast radius, cell-centre rule (never beyond the
#                   radius, complete 2-cell boundary), 3 cooling stages
#   mark reticle    11 x 11 texels, floats flat above the marked target
#
# CACHES AND BOUNDS
#   1 atlas, 1 shader material, 1 quad, 5 ring materials, 1 mark material,
#   blast rims keyed by [radius cm, stage], at most MAX_RIM_ENTRIES (cleared
#   and counted when full). Nothing is created per hit or per frame.
# ---------------------------------------------------------------------------

enum Kind { MUZZLE, PROJECTILE, HOT_PROJECTILE, HIT, SPARK, BLAST }

const STYLE_ID := &"gunslinger"
const WEAPON_PATH := "res://data/weapons/pistol.tres"
# The Hot Barrel report of an owned trigger (REPLACES gun_shot, same group).
const HOT_REPORT := &"gun_shot_hot"

const PIXEL_SIZE := WorldPixel.SIZE
const CELL_SIZE := 0.1
# Shelf-packed width; the ~300 cells need about 160 rows. One transparent
# gutter texel between cells keeps nearest sampling inside each cell.
const ATLAS_WIDTH := 512
const GUTTER := 1

const MUZZLE_BASE := 0
const MUZZLE_SPLIT := 1
const MUZZLE_HOT := 2
const MUZZLE_STEADY := 3
const SHOT_CRIT := 1
const SHOT_RICOCHET := 2
const HIT_PLAIN := 0
const HIT_CRIT := 1
const HIT_PIERCE := 2
const HIT_PIERCE_CRIT := 3

# Frame timelines (seconds per frame) on the gameplay clock. Short flashes run
# their 2-3 frames at 24 fps so they never stand still at high cadence.
const FAST := 1.0 / 24.0
const SLOW := 1.0 / 12.0
const REMNANT := 1.0 / 6.0
const BLAST_FRAMES := 8
# Shipped minimum Powder Mark radius (data/upgrades/powder_mark.tres rank 1).
const MIN_SHIPPED_BLAST_RADIUS := 1.5
const BLAST_SIZE := Vector2i(24, 24)
const BLAST_HALF_WIDTH := 12.0 * PIXEL_SIZE
# The blast billboard's foot stands this far from the death point TOWARD the
# camera (horizontally), so the ground it hides stays inside the radius.
const BLAST_TOWARD_CAMERA := 0.25

# Octant texel steps, screen orientation (x right, y DOWN): E NE N NW W SW S SE.
const STEPS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(1, -1), Vector2i(0, -1), Vector2i(-1, -1), Vector2i(-1, 0),
	Vector2i(-1, 1), Vector2i(0, 1), Vector2i(1, 1)]
const NEIGHBOURS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]

# Palette keys.
const K_EMPTY := 0
const K_OUTLINE := 1
const K_DARK := 2
const K_BODY := 3
const K_LIGHT := 4
const K_CORE := 5
const K_ACCENT := 6

const CLEAR := Color(0.0, 0.0, 0.0, 0.0)
# Own fire: gold / amber (plan section 1); steel accent = Steady Hand.
const MUZZLE_COLORS := [CLEAR, Color(0.25, 0.11, 0.04), Color(0.80, 0.38, 0.08), Color(1.0, 0.62, 0.14),
	Color(1.0, 0.86, 0.40), Color(1.0, 0.98, 0.86), Color(0.60, 0.85, 1.0)]
const HOT_MUZZLE_COLORS := [CLEAR, Color(0.30, 0.06, 0.03), Color(0.75, 0.17, 0.05), Color(1.0, 0.42, 0.08),
	Color(1.0, 0.74, 0.22), Color(1.0, 0.95, 0.72), Color(1.0, 0.95, 0.72)]
# The steel slug (the Gunslinger's established cyan), rose crit tips.
const SHOT_COLORS := [CLEAR, Color(0.05, 0.17, 0.20), Color(0.16, 0.52, 0.60), Color(0.42, 0.86, 0.95),
	Color(0.82, 0.98, 1.0), Color(1.0, 1.0, 1.0), Color(1.0, 0.36, 0.52)]
const HOT_SHOT_COLORS := [CLEAR, Color(0.30, 0.06, 0.03), Color(0.75, 0.17, 0.05), Color(1.0, 0.45, 0.10),
	Color(1.0, 0.80, 0.28), Color(1.0, 0.97, 0.80), Color(1.0, 0.36, 0.52)]
# Ricochet palette swap: outline and dark tone turn gold.
const RICOCHET_OUTLINE := Color(0.42, 0.27, 0.03)
const RICOCHET_GOLD := Color(1.0, 0.80, 0.22)
const HIT_COLORS := [CLEAR, Color(0.05, 0.17, 0.20), Color(0.16, 0.52, 0.60), Color(0.42, 0.86, 0.95),
	Color(0.82, 0.98, 1.0), Color(1.0, 1.0, 1.0), Color(1.0, 1.0, 1.0)]
const CRIT_COLORS := [CLEAR, Color(0.30, 0.05, 0.12), Color(0.70, 0.14, 0.30), Color(1.0, 0.36, 0.52),
	Color(1.0, 0.74, 0.82), Color(1.0, 0.97, 0.97), Color(1.0, 0.97, 0.97)]
const SPARK_COLORS := [CLEAR, Color(0.42, 0.27, 0.03), Color(0.85, 0.58, 0.10), Color(1.0, 0.80, 0.22),
	Color(1.0, 0.95, 0.62), Color(1.0, 1.0, 0.90), Color(1.0, 1.0, 0.90)]
# Powder blast: outline, smoke, amber, gold, white heat, ember.
const BLAST_COLORS := [CLEAR, Color(0.22, 0.09, 0.04), Color(0.34, 0.27, 0.22), Color(1.0, 0.60, 0.14),
	Color(1.0, 0.86, 0.42), Color(1.0, 0.98, 0.86), Color(0.84, 0.30, 0.07)]
const MARK_COLORS := [CLEAR, Color(0.24, 0.10, 0.04), Color(0.80, 0.38, 0.08), Color(1.0, 0.55, 0.10),
	Color(1.0, 0.85, 0.35), Color(1.0, 0.97, 0.80), Color(1.0, 0.97, 0.80)]

# Muzzle recipes per variant and frame:
#   [core offset (texels forward of the barrel tip), core radius (0 = plus
#    shape, < 0 = none), core key, ring key,
#    rays [[relative octant, from, to, inner key, outer key], ...],
#    dots [[relative octant, distance, key], ...]]
# Rays and dots start at the core centre; octant +-1 = 45 degrees aside.
const MUZZLE_SIZES := [15, 15, 19, 17]
const MUZZLE_RECIPES := [
	[
		[1, 0.0, K_CORE, K_LIGHT, [[0, 1, 4, K_LIGHT, K_BODY], [1, 1, 2, K_BODY, K_BODY], [-1, 1, 2, K_BODY, K_BODY],
			[2, 1, 1, K_DARK, K_DARK], [-2, 1, 1, K_DARK, K_DARK]], []],
		[1, 0.0, K_LIGHT, K_BODY, [[0, 2, 5, K_BODY, K_DARK], [1, 2, 3, K_BODY, K_DARK], [-1, 2, 3, K_BODY, K_DARK]], []],
		[1, -1.0, K_EMPTY, K_EMPTY, [], [[0, 4, K_BODY], [0, 2, K_DARK], [1, 3, K_DARK], [-1, 3, K_DARK]]],
	],
	[
		[1, 0.0, K_CORE, K_LIGHT, [[0, 1, 4, K_LIGHT, K_BODY], [1, 1, 4, K_LIGHT, K_BODY], [-1, 1, 4, K_LIGHT, K_BODY],
			[2, 1, 2, K_BODY, K_DARK], [-2, 1, 2, K_BODY, K_DARK]], []],
		[1, 0.0, K_LIGHT, K_BODY, [[0, 2, 5, K_BODY, K_DARK], [1, 2, 4, K_BODY, K_DARK], [-1, 2, 4, K_BODY, K_DARK],
			[2, 2, 3, K_DARK, K_DARK], [-2, 2, 3, K_DARK, K_DARK]], []],
		[1, -1.0, K_EMPTY, K_EMPTY, [], [[0, 5, K_BODY], [1, 4, K_DARK], [-1, 4, K_DARK], [2, 3, K_DARK], [-2, 3, K_DARK]]],
	],
	[
		[2, 1.6, K_CORE, K_LIGHT, [[0, 2, 6, K_LIGHT, K_BODY], [1, 2, 4, K_BODY, K_DARK], [-1, 2, 4, K_BODY, K_DARK],
			[2, 2, 3, K_BODY, K_DARK], [-2, 2, 3, K_BODY, K_DARK], [3, 2, 2, K_DARK, K_DARK], [-3, 2, 2, K_DARK, K_DARK]], []],
		[2, 1.2, K_LIGHT, K_BODY, [[0, 2, 6, K_BODY, K_DARK], [1, 2, 5, K_BODY, K_DARK], [-1, 2, 5, K_BODY, K_DARK],
			[2, 3, 4, K_DARK, K_DARK], [-2, 3, 4, K_DARK, K_DARK]], [[3, 3, K_DARK], [-3, 3, K_DARK]]],
		[2, -1.0, K_EMPTY, K_EMPTY, [], [[0, 6, K_BODY], [0, 4, K_DARK], [1, 4, K_DARK], [-1, 5, K_DARK], [2, 3, K_DARK],
			[-2, 2, K_DARK]]],
	],
	[
		[1, 1.5, K_CORE, K_LIGHT, [[0, 2, 6, K_CORE, K_LIGHT], [1, 1, 3, K_LIGHT, K_BODY], [-1, 1, 3, K_LIGHT, K_BODY],
			[2, 2, 3, K_ACCENT, K_ACCENT], [-2, 2, 3, K_ACCENT, K_ACCENT]], []],
		[1, 0.0, K_LIGHT, K_BODY, [[0, 2, 6, K_LIGHT, K_BODY], [1, 2, 4, K_BODY, K_DARK], [-1, 2, 4, K_BODY, K_DARK],
			[2, 3, 4, K_ACCENT, K_ACCENT], [-2, 3, 4, K_ACCENT, K_ACCENT]], []],
		[1, -1.0, K_EMPTY, K_EMPTY, [], [[0, 6, K_BODY], [1, 4, K_DARK], [-1, 4, K_DARK], [2, 4, K_ACCENT], [-2, 4, K_ACCENT]]],
	],
]
const SHOT_SIZE := 9
const HOT_SHOT_SIZE := 17
const SPARK_SIZE := 11
# Crit hit: a jagged star, ray length per octant (E, NE, N, ...).
const CRIT_RAYS := [3, 1, 2, 1, 3, 1, 2, 1]
const PIERCE_CRIT_RAYS := [2, 1, 1, 2, 1, 1, 2, 1]

# Ground art.
const MARK_TEXELS := 11
const RING_CELLS := 12
const RING_APPEAR_0 := 0
const RING_APPEAR_1 := 1
const RING_READY := 2
const RING_RELEASE_0 := 3
const RING_RELEASE_1 := 4
const RING_FRAMES := 5
const RING_STEEL := Color(0.60, 0.85, 1.0)
const RING_NAVY := Color(0.07, 0.13, 0.24)
const RING_WHITE := Color(0.92, 0.98, 1.0)
# Above actor shadows (-5) like the gland glow; under every actor.
const RING_PRIORITY := -4
const RIM_PRIORITY := -6
const RIM_STAGES := 3
const MAX_RIM_ENTRIES := 24
const MIN_RIM_CELLS := 8
const MAX_RIM_CELLS := 64

const SHADER_CODE := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
// INSTANCE_CUSTOM holds the atlas cell (u, v, width, height).
// The CPU picks the frame from the gameplay clock.
uniform sampler2D atlas : source_color, filter_nearest, repeat_disable;
#ifdef WEAPON_BATCH
uniform sampler2D sidearms : source_color, filter_nearest, repeat_disable;
varying flat float weapon_cell;
#endif

void vertex() {
#ifdef WEAPON_BATCH
	// Only weapon batches encode a texture switch in the width sign.
	weapon_cell = INSTANCE_CUSTOM.z;
	UV = INSTANCE_CUSTOM.xy + UV * abs(INSTANCE_CUSTOM.zw);
#else
	// Authored death cells use a signed extent to mirror their silhouette.
	UV = INSTANCE_CUSTOM.xy + UV * INSTANCE_CUSTOM.zw;
#endif
}

void fragment() {
#ifdef WEAPON_BATCH
	vec4 texel = weapon_cell < 0.0 ? texture(sidearms, UV) : texture(atlas, UV);
#else
	vec4 texel = texture(atlas, UV);
#endif
	ALBEDO = texel.rgb;
	ALPHA = texel.a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
}
"""

const WEAPON_SHADER_CODE := "#define WEAPON_BATCH\n" + SHADER_CODE

const SHEET := preload("res://assets/sprites/effects/gunslinger.tres")
static var _atlas: Texture2D = null
# key -> [Rect2i atlas rect, Vector2 pivot (texels), Rect2 uv rect]
static var _cells: Dictionary = {}
static var _material: ShaderMaterial = null
static var _quad: QuadMesh = null
static var _ring_materials: Array[StandardMaterial3D] = []
static var _ring_mesh: PlaneMesh = null
static var _mark_material: StandardMaterial3D = null
static var _rims: Dictionary = {}
# Diagnostics (tests / probes only; never read by gameplay).
static var atlas_builds: int = 0
static var rim_builds: int = 0
static var rim_cache_resets: int = 0


# ---------------------------------------------------------------- ownership --

static func style_for_weapon(weapon: Resource) -> StringName:
	# The Gunslinger pistol resource itself (see OWNERSHIP); nothing else.
	if weapon != null and weapon.resource_path == WEAPON_PATH:
		return STYLE_ID
	return &""


static func owns(payload: AttackPayload) -> bool:
	return payload != null and payload.shot_style == STYLE_ID and not payload.incendiary


static func muzzle_variant(payload: AttackPayload) -> int:
	# One muzzle per accepted trigger. Hot owns its drawing; a consumed Steady
	# Hand bonus the strongest plain star; Split Shot the widened fan.
	if payload == null:
		return MUZZLE_BASE
	if payload.empowered:
		return MUZZLE_HOT
	if payload.steady_bonus > 0.0:
		return MUZZLE_STEADY
	if payload.projectile_count > 1:
		return MUZZLE_SPLIT
	return MUZZLE_BASE


static func hit_variant(critical: bool, pierces: bool) -> int:
	if pierces:
		return HIT_PIERCE_CRIT if critical else HIT_PIERCE
	return HIT_CRIT if critical else HIT_PLAIN


# ------------------------------------------------------------------- atlas --

static func key_of(kind: int, variant: int, frame: int, octant: int) -> int:
	return ((kind * 8 + variant) * 8 + frame) * 8 + octant


static func is_directional(kind: int) -> bool:
	return kind == Kind.MUZZLE or kind == Kind.PROJECTILE or kind == Kind.HOT_PROJECTILE or kind == Kind.SPARK


static func variant_count(kind: int) -> int:
	match kind:
		Kind.MUZZLE, Kind.PROJECTILE, Kind.HOT_PROJECTILE, Kind.HIT:
			return 4
	return 1


static func frame_count(kind: int, variant: int) -> int:
	match kind:
		Kind.MUZZLE, Kind.SPARK:
			return 3
		Kind.HOT_PROJECTILE:
			return 2
		Kind.HIT:
			return 2 if variant >= HIT_PIERCE else 3
		Kind.BLAST:
			return BLAST_FRAMES
	return 1


static func timeline(kind: int, variant: int) -> Array[float]:
	var result: Array[float] = []
	if kind == Kind.BLAST:
		for index in range(BLAST_FRAMES - 2):
			result.append(SLOW)
		result.append(REMNANT)
		result.append(REMNANT)
		return result
	for index in range(frame_count(kind, variant)):
		result.append(FAST)
	return result


static func frame_at(durations: Array[float], age: float) -> int:
	# The frame shown at `age` seconds; -1 once the timeline has ended. A pure
	# function of the age: a long step simply shows a later frame (or none).
	var start := 0.0
	for index in range(durations.size()):
		start += durations[index]
		if age < start:
			return index
	return -1


static func total_seconds(kind: int, variant: int) -> float:
	var total := 0.0
	for seconds in timeline(kind, variant):
		total += seconds
	return total


static func atlas_texture() -> Texture2D:
	if _atlas == null:
		_build_atlas()
	return _atlas


static func has_cell(kind: int, variant: int, frame: int, octant: int) -> bool:
	atlas_texture()
	return _cells.has(key_of(kind, variant, frame, octant))


static func cell(kind: int, variant: int, frame: int, octant: int) -> Array:
	# [Rect2i atlas rect, Vector2 pivot in texels, Rect2 uv]; non-directional
	# kinds ignore the octant.
	atlas_texture()
	var entry: Variant = _cells.get(key_of(kind, variant, frame, octant if is_directional(kind) else 0))
	return entry as Array if entry is Array else []


static func octant_of(direction: Vector3, right: Vector3, up: Vector3) -> int:
	# The screen octant (0 = right, 2 = up, counter-clockwise) of a world
	# direction for the live camera's right/up axes.
	var sx := direction.dot(right)
	var sy := direction.dot(up)
	if absf(sx) + absf(sy) < 0.0001:
		return 0
	return posmod(roundi(atan2(sy, sx) / (PI * 0.25)), 8)


static func upright_material() -> ShaderMaterial:
	if _material == null:
		var shader := Shader.new()
		shader.code = WEAPON_SHADER_CODE
		_material = ShaderMaterial.new()
		_material.shader = shader
		_material.set_shader_parameter(&"atlas", atlas_texture())
		_material.set_shader_parameter(&"sidearms", preload("res://assets/sprites/weapons/sidearms.png"))
	return _material


static func upright_quad() -> QuadMesh:
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2.ONE
		_quad.material = upright_material()
	return _quad


static func colors_for(kind: int, variant: int) -> Array:
	match kind:
		Kind.MUZZLE:
			return HOT_MUZZLE_COLORS if variant == MUZZLE_HOT else MUZZLE_COLORS
		Kind.PROJECTILE, Kind.HOT_PROJECTILE:
			var colors: Array = (HOT_SHOT_COLORS if kind == Kind.HOT_PROJECTILE else SHOT_COLORS).duplicate()
			if (variant & SHOT_RICOCHET) != 0:
				colors[K_OUTLINE] = RICOCHET_OUTLINE
				colors[K_DARK] = RICOCHET_GOLD
			return colors
		Kind.HIT:
			return CRIT_COLORS if variant == HIT_CRIT or variant == HIT_PIERCE_CRIT else HIT_COLORS
		Kind.SPARK:
			return SPARK_COLORS
	return BLAST_COLORS


static func _build_atlas() -> void:
	_atlas = SHEET.sheet
	var size := _atlas.get_size()
	for key: int in SHEET.regions:
		var frame: AtlasTexture = SHEET.regions[key]
		var rect := Rect2i(frame.region)
		var uv := Rect2(frame.region.position / size, frame.region.size / size)
		_cells[key] = [rect, SHEET.pivots[key], uv]
	atlas_builds += 1


static func _ground_material(image: Image, priority: int, scissor: bool) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	if scissor:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		material.alpha_scissor_threshold = 0.5
	else:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.render_priority = priority
	material.albedo_texture = ImageTexture.create_from_image(image)
	return material


static func ring_mesh() -> PlaneMesh:
	if _ring_mesh == null:
		_ring_mesh = PlaneMesh.new()
		_ring_mesh.size = Vector2.ONE * float(RING_CELLS) * CELL_SIZE
	return _ring_mesh


static func ring_material(frame: int) -> StandardMaterial3D:
	if _ring_materials.is_empty():
		for index in range(RING_FRAMES):
			_ring_materials.append(_ground_material(ring_image(index), RING_PRIORITY, false))
	return _ring_materials[clampi(frame, 0, RING_FRAMES - 1)]


const MARKS := preload("res://assets/sprites/effects/marks.tres")

static func ring_image(frame: int) -> Image:
	return MARKS.regions[StringName("ring_%d" % clampi(frame, 0, RING_FRAMES-1))].get_image()


static func mark_material() -> StandardMaterial3D:
	if _mark_material == null:
		_mark_material = _ground_material(mark_image(), 0, true)
	return _mark_material


static func mark_image() -> Image:
	return MARKS.regions[&"powder"].get_image()


static func rim_cells(radius: float) -> int:
	var cells := 2 * ceili(maxf(radius, 0.0) / CELL_SIZE - 0.0001)
	return clampi(cells, MIN_RIM_CELLS, MAX_RIM_CELLS)


static func rim_extent(radius: float) -> float:
	# Half width of the rim plane in metres (the unit plane is 2 x 2 m).
	return float(rim_cells(radius)) * CELL_SIZE * 0.5


static func rim_stage(age: float, seconds: float) -> int:
	return clampi(floori(age / maxf(seconds, 0.001) * float(RIM_STAGES)), 0, RIM_STAGES - 1)


static func rim_material(radius: float, stage: int) -> StandardMaterial3D:
	# Shared, immutable look of the EXACT blast radius (see CACHES AND BOUNDS).
	var radius_cm := clampi(roundi(radius * 100.0), 10, MAX_RIM_CELLS * 5)
	var key := Vector2i(radius_cm, clampi(stage, 0, RIM_STAGES - 1))
	var cached: Variant = _rims.get(key)
	if cached is StandardMaterial3D:
		return cached as StandardMaterial3D
	if _rims.size() >= MAX_RIM_ENTRIES:
		_rims.clear()
		rim_cache_resets += 1
	var material := _ground_material(rim_image(float(radius_cm) / 100.0, key.y), RIM_PRIORITY, false)
	_rims[key] = material
	rim_builds += 1
	return material


static func rim_entry_count() -> int:
	return _rims.size()


static func rim_image(radius: float, stage: int) -> Image:
	# A complete 2-cell boundary ON the radius (cell-centre rule): dark outer
	# cell, bright inner cell cooling gold -> amber -> ember.
	var cells := rim_cells(radius)
	var image := Image.create(cells, cells, false, Image.FORMAT_RGBA8)
	image.fill(CLEAR)
	var half := float(cells) * 0.5
	var inner_colors := [Color(1.0, 0.88, 0.45, 0.95), Color(1.0, 0.60, 0.14, 0.85), Color(0.84, 0.30, 0.07, 0.6)]
	for y in range(cells):
		for x in range(cells):
			var d := Vector2(float(x) + 0.5 - half, float(y) + 0.5 - half).length() * CELL_SIZE
			if d > radius or d <= radius - 2.0 * CELL_SIZE:
				continue
			var outer: Color = BLAST_COLORS[K_OUTLINE]
			var inner: Color = inner_colors[clampi(stage, 0, 2)]
			image.set_pixel(x, y, Color(outer, 0.9) if d > radius - CELL_SIZE else inner)
	return image


static func _hash(x: int, y: int, salt: int) -> int:
	var value := (x * 73856093) ^ (y * 19349663) ^ (salt * 83492791)
	value = (value ^ (value >> 13)) * 1274126177
	return (value ^ (value >> 16)) & 0x7fffffff
