extends RefCounted

# ---------------------------------------------------------------------------
# GunslingerPixelArt: the original, code-generated pixel art of the
# Gunslinger's attacks (Gunslinger pixel effects). No PNG, no package file: small palettes and
# hand-specified recipes (CureArt / HazardPixelArt pattern), rasterized ONCE
# per process into ONE shared, nearest-filtered atlas plus a few tiny ground
# textures. Presentation only: nothing here is read by contact, damage,
# timing, caps or audio. Names no autoload (tests may preload it freely).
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
# UPRIGHT ATLAS (camera-facing, 0.055 m per texel like the drops; alpha 0/1,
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

const PIXEL_SIZE := 0.055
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
// Gunslinger pixel atlas (gunslinger_pixel_art.gd). INSTANCE_CUSTOM holds the
// atlas cell (u, v, width, height); there is no TIME: every frame index is
// chosen on the CPU from the gameplay clock.
uniform sampler2D atlas : source_color, filter_nearest, repeat_disable;

void vertex() {
	UV = INSTANCE_CUSTOM.xy + UV * INSTANCE_CUSTOM.zw;
}

void fragment() {
	vec4 texel = texture(atlas, UV);
	ALBEDO = texel.rgb;
	ALPHA = texel.a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
}
"""

static var _atlas: ImageTexture = null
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
		shader.code = SHADER_CODE
		_material = ShaderMaterial.new()
		_material.shader = shader
		_material.set_shader_parameter(&"atlas", atlas_texture())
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


# ------------------------------------------------------------- canvases --

class Canvas:
	var width: int
	var height: int
	var keys: PackedByteArray

	func _init(canvas_width: int, canvas_height: int) -> void:
		width = canvas_width
		height = canvas_height
		keys = PackedByteArray()
		keys.resize(canvas_width * canvas_height)
		keys.fill(0)

	func put(point: Vector2i, key: int) -> void:
		# The one-texel border stays free for the outline pass.
		if point.x < 1 or point.x > width - 2 or point.y < 1 or point.y > height - 2:
			return
		keys[point.y * width + point.x] = key

	func at(x: int, y: int) -> int:
		if x < 0 or x >= width or y < 0 or y >= height:
			return 0
		return keys[y * width + x]


static func _step(octant: int, relative: int) -> Vector2i:
	return STEPS[posmod(octant + relative, 8)]


static func _disc(canvas: Canvas, center: Vector2, radius: float, key: int) -> void:
	# Cells whose centre lies inside the circle (a crisp pixel circle).
	var reach := ceili(radius) + 1
	for y in range(floori(center.y) - reach, floori(center.y) + reach + 1):
		for x in range(floori(center.x) - reach, floori(center.x) + reach + 1):
			var dx := float(x) + 0.5 - center.x
			var dy := float(y) + 0.5 - center.y
			if dx * dx + dy * dy <= radius * radius:
				canvas.put(Vector2i(x, y), key)


static func _ragged(canvas: Canvas, center: Vector2, radius: float, jag: float, key: int, salt: int) -> void:
	# A disc whose edge moves in or out by whole steps per 16 angular sectors
	# (deterministic), for torn fire and smoke silhouettes.
	var reach := ceili(radius + jag) + 1
	for y in range(floori(center.y) - reach, floori(center.y) + reach + 1):
		for x in range(floori(center.x) - reach, floori(center.x) + reach + 1):
			var dx := float(x) + 0.5 - center.x
			var dy := float(y) + 0.5 - center.y
			var sector := floori((atan2(dy, dx) + PI) / TAU * 16.0) % 16
			var edge := radius + jag * float(_hash(sector, salt, 7) % 3 - 1)
			if dx * dx + dy * dy <= edge * edge:
				canvas.put(Vector2i(x, y), key)


static func _ellipse(canvas: Canvas, center: Vector2, rx: float, ry: float, key: int) -> void:
	var reach := ceili(maxf(rx, ry)) + 1
	for y in range(floori(center.y) - reach, floori(center.y) + reach + 1):
		for x in range(floori(center.x) - reach, floori(center.x) + reach + 1):
			var dx := (float(x) + 0.5 - center.x) / rx
			var dy := (float(y) + 0.5 - center.y) / ry
			if dx * dx + dy * dy <= 1.0:
				canvas.put(Vector2i(x, y), key)


static func _outline(canvas: Canvas) -> void:
	# One tinted outline texel around every painted shape (4-neighbourhood),
	# so every coloured texel is enclosed.
	var marks: Array[int] = []
	for y in range(canvas.height):
		for x in range(canvas.width):
			if canvas.at(x, y) != K_EMPTY:
				continue
			for offset in NEIGHBOURS:
				var key := canvas.at(x + offset.x, y + offset.y)
				if key != K_EMPTY and key != K_OUTLINE:
					marks.append(y * canvas.width + x)
					break
	for index in marks:
		canvas.keys[index] = K_OUTLINE


static func _muzzle_canvas(variant: int, frame: int, octant: int) -> Canvas:
	var size: int = MUZZLE_SIZES[variant]
	var canvas := Canvas.new(size, size)
	var pivot := Vector2i(size >> 1, size >> 1)
	var recipe: Array = MUZZLE_RECIPES[variant]
	var spec: Array = recipe[frame]
	var center := pivot + _step(octant, 0) * int(spec[0])
	var radius := float(spec[1])
	for ray: Array in spec[4]:
		var direction := _step(octant, int(ray[0]))
		var from_k := int(ray[1])
		var to_k := int(ray[2])
		var split := from_k + ((to_k - from_k) >> 1)
		for k in range(from_k, to_k + 1):
			canvas.put(center + direction * k, int(ray[3]) if k <= split else int(ray[4]))
	for dot: Array in spec[5]:
		canvas.put(center + _step(octant, int(dot[0])) * int(dot[1]), int(dot[2]))
	if radius > 0.0:
		_disc(canvas, Vector2(center) + Vector2(0.5, 0.5), radius, int(spec[3]))
		canvas.put(center, int(spec[2]))
	elif radius > -0.5:
		for offset in NEIGHBOURS:
			canvas.put(center + offset, int(spec[3]))
		canvas.put(center, int(spec[2]))
	_outline(canvas)
	return canvas


static func _shot_canvas(hot: bool, crit: bool, frame: int, octant: int) -> Canvas:
	# The slug: head on the pivot, tip one texel ahead, short tail behind.
	var size := HOT_SHOT_SIZE if hot else SHOT_SIZE
	var canvas := Canvas.new(size, size)
	var head := Vector2i(size >> 1, size >> 1)
	var ahead := _step(octant, 0)
	var back := _step(octant, 4)
	var side := _step(octant, 2)
	var other := _step(octant, -2)
	if hot:
		# Coarse ember trail: detached blobs that hop by whole texels (every
		# octant stays inside the 17-texel canvas with its outline).
		if frame == 0:
			canvas.put(head + back * 5, K_BODY)
			canvas.put(head + back * 6 + side, K_DARK)
			canvas.put(head + back * 7, K_DARK)
		else:
			canvas.put(head + back * 5 + other, K_BODY)
			canvas.put(head + back * 6, K_DARK)
			canvas.put(head + back * 4 + side, K_DARK)
		canvas.put(head + back * 3, K_DARK)
		canvas.put(head + back * 2, K_BODY)
		canvas.put(head + back + side, K_BODY)
		canvas.put(head + back + other, K_BODY)
		canvas.put(head + back, K_BODY)
		canvas.put(head + side, K_LIGHT)
		canvas.put(head + other, K_LIGHT)
	else:
		canvas.put(head + back * 2, K_DARK)
		canvas.put(head + back, K_BODY)
		canvas.put(head + side, K_BODY)
		canvas.put(head + other, K_BODY)
	canvas.put(head, K_LIGHT)
	canvas.put(head + ahead, K_CORE)
	if crit:
		canvas.put(head + side * 2, K_ACCENT)
		canvas.put(head + other * 2, K_ACCENT)
	_outline(canvas)
	return canvas


static func _hit_canvas(variant: int, frame: int) -> Canvas:
	match variant:
		HIT_PLAIN:
			var canvas := Canvas.new(7, 7)
			var c := Vector2i(3, 3)
			match frame:
				0:
					for offset in NEIGHBOURS:
						canvas.put(c + offset * 2, K_BODY)
						canvas.put(c + offset, K_LIGHT)
					canvas.put(c, K_CORE)
				1:
					for offset in NEIGHBOURS:
						canvas.put(c + offset * 2, K_LIGHT)
					for diagonal: Vector2i in [Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]:
						canvas.put(c + diagonal, K_BODY)
				_:
					for diagonal: Vector2i in [Vector2i(2, 2), Vector2i(-2, 2), Vector2i(2, -2), Vector2i(-2, -2)]:
						canvas.put(c + diagonal, K_DARK)
			_outline(canvas)
			return canvas
		HIT_CRIT:
			var canvas := Canvas.new(9, 9)
			var c := Vector2i(4, 4)
			for octant in range(8):
				var length: int = CRIT_RAYS[octant]
				match frame:
					0:
						for k in range(1, length + 1):
							canvas.put(c + STEPS[octant] * k, K_LIGHT if k == 1 else K_BODY)
					1:
						for k in range(2, mini(length + 1, 3) + 1):
							canvas.put(c + STEPS[octant] * k, K_BODY if k == 2 else K_DARK)
					_:
						if octant % 2 == 0:
							canvas.put(c + STEPS[octant] * 3, K_DARK)
			if frame == 0:
				canvas.put(c, K_CORE)
			_outline(canvas)
			return canvas
		HIT_PIERCE:
			var canvas := Canvas.new(5, 5)
			var c := Vector2i(2, 2)
			if frame == 0:
				for offset in NEIGHBOURS:
					canvas.put(c + offset, K_BODY)
				canvas.put(c, K_LIGHT)
			else:
				canvas.put(c, K_DARK)
			_outline(canvas)
			return canvas
	var crit := Canvas.new(7, 7)
	var middle := Vector2i(3, 3)
	if frame == 0:
		for octant in range(8):
			var length: int = PIERCE_CRIT_RAYS[octant]
			for k in range(1, length + 1):
				crit.put(middle + STEPS[octant] * k, K_BODY)
		crit.put(middle, K_LIGHT)
	else:
		for octant in [1, 5]:
			crit.put(middle + STEPS[octant] * 2, K_DARK)
	_outline(crit)
	return crit


static func _spark_canvas(frame: int, octant: int) -> Canvas:
	# Gold sparks thrown along the NEW direction from the redirect point.
	var canvas := Canvas.new(SPARK_SIZE, SPARK_SIZE)
	var c := Vector2i(SPARK_SIZE >> 1, SPARK_SIZE >> 1)
	var ahead := _step(octant, 0)
	var left := _step(octant, 1)
	var right := _step(octant, -1)
	match frame:
		0:
			for k in range(1, 4):
				canvas.put(c + ahead * k, K_LIGHT if k == 1 else K_BODY)
			for k in range(1, 3):
				canvas.put(c + left * k, K_BODY)
				canvas.put(c + right * k, K_BODY)
			canvas.put(c + _step(octant, 4), K_DARK)
			canvas.put(c, K_CORE)
		1:
			for k in range(2, 5):
				canvas.put(c + ahead * k, K_LIGHT if k == 2 else K_BODY)
			for k in range(2, 4):
				canvas.put(c + left * k, K_BODY if k == 2 else K_DARK)
				canvas.put(c + right * k, K_BODY if k == 2 else K_DARK)
		_:
			canvas.put(c + ahead * 4, K_BODY)
			canvas.put(c + left * 3, K_DARK)
			canvas.put(c + right * 3, K_DARK)
			canvas.put(c + _step(octant, 2) * 2, K_DARK)
	_outline(canvas)
	return canvas


static func _blast_canvas(frame: int) -> Canvas:
	# 24 x 24, foot on the bottom edge; the fireball centre sits at body
	# height. Frames 0-5 burst, 6-7 the brief dark remnant near the ground.
	var canvas := Canvas.new(BLAST_SIZE.x, BLAST_SIZE.y)
	var c := Vector2(12.0, 14.0)
	var ci := Vector2i(12, 14)
	match frame:
		0:
			_ragged(canvas, c, 4.5, 0.0, K_LIGHT, 1)
			# Flash spikes: two texels on the cardinals, one fleck on the diagonals.
			for octant in range(8):
				if octant % 2 == 0:
					for k in range(5, 7):
						canvas.put(ci + STEPS[octant] * k, K_BODY)
				else:
					canvas.put(ci + STEPS[octant] * 4, K_BODY)
			_disc(canvas, c, 2.5, K_CORE)
		1:
			_ragged(canvas, c, 7.5, 1.0, K_BODY, 2)
			_ragged(canvas, c, 5.0, 1.0, K_LIGHT, 3)
			_disc(canvas, c, 2.5, K_CORE)
			for index in range(6):
				var angle := TAU * float(index) / 6.0 + 0.3
				canvas.put(Vector2i(roundi(c.x + cos(angle) * 9.5), roundi(c.y + sin(angle) * 8.5)), K_ACCENT)
		2:
			_ragged(canvas, c, 9.0, 1.0, K_ACCENT, 4)
			_ragged(canvas, c, 7.8, 1.0, K_BODY, 5)
			_ragged(canvas, c, 5.5, 1.0, K_LIGHT, 6)
			_disc(canvas, c, 1.8, K_CORE)
		3:
			_ragged(canvas, c + Vector2(0.0, -1.0), 5.0, 1.0, K_DARK, 7)
			for index in range(6):
				var angle := TAU * float(index) / 6.0
				var lobe := c + Vector2(cos(angle) * 7.0, sin(angle) * 6.0)
				_disc(canvas, lobe, 2.6, K_BODY if index % 2 == 0 else K_ACCENT)
				canvas.put(Vector2i(floori(lobe.x), floori(lobe.y)), K_LIGHT)
		4:
			for index in range(5):
				var angle := TAU * float(index) / 5.0 + 0.6
				_disc(canvas, c + Vector2(cos(angle) * 4.5, sin(angle) * 4.0 - 2.0), 3.2, K_DARK)
			for spot: Vector2i in [Vector2i(9, 9), Vector2i(15, 12), Vector2i(12, 16)]:
				canvas.put(spot, K_ACCENT)
		5:
			_disc(canvas, Vector2(8.5, 10.0), 2.2, K_DARK)
			_disc(canvas, Vector2(15.5, 9.0), 2.2, K_DARK)
			_disc(canvas, Vector2(12.0, 6.5), 2.0, K_DARK)
			canvas.put(Vector2i(10, 12), K_ACCENT)
			canvas.put(Vector2i(14, 8), K_ACCENT)
		6:
			_ellipse(canvas, Vector2(12.0, 20.5), 7.5, 2.6, K_DARK)
			for spot: Vector2i in [Vector2i(7, 21), Vector2i(12, 22), Vector2i(16, 20)]:
				canvas.put(spot, K_ACCENT)
		_:
			_ellipse(canvas, Vector2(12.0, 21.5), 5.0, 1.8, K_DARK)
			canvas.put(Vector2i(12, 22), K_ACCENT)
	_outline(canvas)
	return canvas


static func _build_atlas() -> void:
	# [key, Canvas, colours, pivot]
	var entries: Array = []
	for variant in range(4):
		for frame in range(3):
			for octant in range(8):
				var canvas := _muzzle_canvas(variant, frame, octant)
				entries.append([key_of(Kind.MUZZLE, variant, frame, octant), canvas, colors_for(Kind.MUZZLE, variant),
					Vector2(float(canvas.width) * 0.5, float(canvas.height) * 0.5)])
	for hot in [false, true]:
		var kind: int = Kind.HOT_PROJECTILE if hot else Kind.PROJECTILE
		for variant in range(4):
			for frame in range(frame_count(kind, variant)):
				for octant in range(8):
					var canvas := _shot_canvas(hot, (variant & SHOT_CRIT) != 0, frame, octant)
					entries.append([key_of(kind, variant, frame, octant), canvas, colors_for(kind, variant),
						Vector2(float(canvas.width) * 0.5, float(canvas.height) * 0.5)])
	for variant in range(4):
		for frame in range(frame_count(Kind.HIT, variant)):
			var canvas := _hit_canvas(variant, frame)
			entries.append([key_of(Kind.HIT, variant, frame, 0), canvas, colors_for(Kind.HIT, variant),
				Vector2(float(canvas.width) * 0.5, float(canvas.height) * 0.5)])
	for frame in range(3):
		for octant in range(8):
			var canvas := _spark_canvas(frame, octant)
			entries.append([key_of(Kind.SPARK, 0, frame, octant), canvas, SPARK_COLORS,
				Vector2(float(canvas.width) * 0.5, float(canvas.height) * 0.5)])
	for frame in range(BLAST_FRAMES):
		entries.append([key_of(Kind.BLAST, 0, frame, 0), _blast_canvas(frame), BLAST_COLORS,
			Vector2(float(BLAST_SIZE.x) * 0.5, float(BLAST_SIZE.y))])
	# Shelf packing, one transparent gutter texel between cells.
	var places: Array[Vector2i] = []
	var cursor := Vector2i.ZERO
	var row := 0
	for entry: Array in entries:
		var canvas: Canvas = entry[1]
		if cursor.x + canvas.width > ATLAS_WIDTH:
			cursor = Vector2i(0, cursor.y + row + GUTTER)
			row = 0
		places.append(cursor)
		cursor.x += canvas.width + GUTTER
		row = maxi(row, canvas.height)
	var height := cursor.y + row
	var image := Image.create(ATLAS_WIDTH, height, false, Image.FORMAT_RGBA8)
	image.fill(CLEAR)
	_cells.clear()
	for index in range(entries.size()):
		var entry: Array = entries[index]
		var canvas: Canvas = entry[1]
		var colors: Array = entry[2]
		var origin := places[index]
		for y in range(canvas.height):
			for x in range(canvas.width):
				var key := canvas.at(x, y)
				if key != K_EMPTY:
					var color: Color = colors[key]
					image.set_pixel(origin.x + x, origin.y + y, Color(color.r, color.g, color.b, 1.0))
		var rect := Rect2i(origin, Vector2i(canvas.width, canvas.height))
		var uv := Rect2(Vector2(origin) / Vector2(ATLAS_WIDTH, height), Vector2(rect.size) / Vector2(ATLAS_WIDTH, height))
		_cells[int(entry[0])] = [rect, entry[3], uv]
	_atlas = ImageTexture.create_from_image(image)
	atlas_builds += 1


# ------------------------------------------------------------------ ground --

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


static func ring_image(frame: int) -> Image:
	# The discreet Steady Hand foot ring in 0.10 m cells (two fixed opacity
	# steps per tone, nothing beyond 0.55 m).
	var image := Image.create(RING_CELLS, RING_CELLS, false, Image.FORMAT_RGBA8)
	image.fill(CLEAR)
	var half := float(RING_CELLS) * 0.5
	for y in range(RING_CELLS):
		for x in range(RING_CELLS):
			var d := Vector2(float(x) + 0.5 - half, float(y) + 0.5 - half).length() * CELL_SIZE
			var color := CLEAR
			match frame:
				RING_APPEAR_0:
					if d > 0.25 and d <= 0.35:
						color = Color(RING_STEEL, 0.9)
				RING_RELEASE_0:
					if d > 0.35 and d <= 0.55:
						color = Color(RING_WHITE, 0.95)
				RING_RELEASE_1:
					if d > 0.45 and d <= 0.55 and (x + y) % 2 == 0:
						color = Color(RING_STEEL, 0.6)
				_:
					if d > 0.45 and d <= 0.55:
						color = Color(RING_NAVY, 0.85)
					elif d > 0.35 and d <= 0.45:
						color = Color(RING_WHITE, 0.95) if frame == RING_APPEAR_1 else Color(RING_STEEL, 0.7)
			image.set_pixel(x, y, color)
	return image


static func mark_material() -> StandardMaterial3D:
	if _mark_material == null:
		_mark_material = _ground_material(mark_image(), 0, true)
	return _mark_material


static func mark_image() -> Image:
	# Powder Mark reticle: an amber ring, four gold notches, a hot centre.
	var canvas := Canvas.new(MARK_TEXELS, MARK_TEXELS)
	var middle := float(MARK_TEXELS) * 0.5
	for y in range(MARK_TEXELS):
		for x in range(MARK_TEXELS):
			var d := Vector2(float(x) + 0.5 - middle, float(y) + 0.5 - middle).length()
			if d > 3.2 and d <= 4.6:
				canvas.put(Vector2i(x, y), K_BODY)
	var c := Vector2i(MARK_TEXELS >> 1, MARK_TEXELS >> 1)
	for offset in NEIGHBOURS:
		canvas.put(c + offset * 3, K_LIGHT)
	canvas.put(c, K_CORE)
	_outline(canvas)
	var image := Image.create(MARK_TEXELS, MARK_TEXELS, false, Image.FORMAT_RGBA8)
	image.fill(CLEAR)
	for y in range(MARK_TEXELS):
		for x in range(MARK_TEXELS):
			var key := canvas.at(x, y)
			if key != K_EMPTY:
				var color: Color = MARK_COLORS[key]
				image.set_pixel(x, y, Color(color.r, color.g, color.b, 1.0))
	return image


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
