extends RefCounted

# ---------------------------------------------------------------------------
# Lava columns, splashes and bubbles use shared sprite strips.
# Ground warnings still follow the live radius and phase of the hazard.
#
# STYLE SELECTION (narrow, presentation only)
# STYLE_BY_ID maps exactly three HazardDefinition ids to a style. Every other
# id (saint_pool, the Pursuer and Grave Quake shapes, test ids) returns NONE
# and keeps the original smooth visuals in infectious_puddle.gd untouched.
#
# UPRIGHT ART (camera-facing Sprite3D billboards, 0.05 m per texel like the
# drops; alpha 0/1, alpha-cut discard so it writes depth like the drops)
#   lava column  13 frames per size, one atlas each:
#                0-2  WARNING bulge (a crust mound, at most 4 texels of body)
#                3-4  eruption (full height on the FIRST frame, side spray)
#                5-7  hold loop (bulges and core dashes climb 2 texels/frame)
#                8-12 collapse (cap tears off, clumps fall, stump sinks)
#                large 20 x 44 (1.1 x 2.42 m), small 12 x 20 (0.66 x 1.1 m)
#   lava splash  4 hand-drawn frames, 6 x 10 (the slam's floor vents)
#   poison bubble 3 sizes (4 / 6 / 8 texels wide incl. outline) x 8 frames:
#                bud, grow, full, wobble, pop A, pop B, splash, sink
# Silhouettes: a dark tinted 1-texel outline (never black), a crust rim on the
# lava body, orange body, gold glow band and an off-centre core dash; poison
# has a dark green outline, green body, pale highlight and darker shading.
# At most 6 colours per family (LAVA_COLORS / POISON_COLORS).
#
# GROUND ART (flat planes in 0.10 m cells, the PixelShadows cell size)
#   A cell belongs to the disc when its CENTRE is within the radius, so the
#   drawn edge deviates at most half a cell from the circle and always stays
#   inside the real reach (radius + contact_margin). Two planes per hazard:
#   fill  WARNING: a dark plate growing in 5 discrete stages (+ cracks for
#         lava, a lobed splat for poison) over a faint full-disc tint;
#         ACTIVE: the whole disc molten / toxic in two tones, 2 frames;
#         FADING: one cooled / dull texture (immediately "off").
#   rim   the COMPLETE 2-cell boundary on the disc edge: dark outer cell,
#         bright inner cell. WARN (blinks bright/dim), HOT (active), COOL
#         (fading, two fixed opacity steps). Drawn above the fill.
#   Translucency is limited to fixed per-tone alpha values in the texture,
#   so drops and actors (which write depth) stay readable over the area.
#
# CACHES AND BOUNDS
#   4 upright atlases (built once). Ground materials are shared per
#   [family, layer, stage, radius in cm]; at most MAX_GROUND_ENTRIES live in
#   the cache. When it is full it is cleared (materials already assigned to
#   nodes stay valid) and the reset is counted, so no key set can grow without
#   bound. Plane meshes come from SharedGeometry (its own bounded cache).
#   Nothing here is created per frame: callers only switch shared resources.
# ---------------------------------------------------------------------------

enum Style { NONE, LAVA_LARGE, LAVA_SMALL, POISON }

const STYLE_BY_ID := {
	&"boss_slam": Style.LAVA_LARGE,
	&"boss_pulse": Style.LAVA_SMALL,
	&"infectious_puddle": Style.POISON,
}

const PIXEL_SIZE := WorldPixel.SIZE
const CELL_SIZE := 0.1

# Palette keys of the upright canvases.
const K_EMPTY := 0
const K_OUTLINE := 1
const K_CRUST := 2
const K_BODY := 3
const K_GLOW := 4
const K_CORE := 5
const K_HIGHLIGHT := 6

const LAVA_COLORS := [
	Color(0.0, 0.0, 0.0, 0.0),
	Color(0.20, 0.05, 0.04, 1.0),
	Color(0.55, 0.13, 0.06, 1.0),
	Color(0.95, 0.38, 0.12, 1.0),
	Color(1.0, 0.62, 0.14, 1.0),
	Color(1.0, 0.88, 0.45, 1.0),
	Color(1.0, 0.98, 0.85, 1.0),
]
# Poison has five colours: K_GLOW and K_CORE share the pale light green.
const POISON_COLORS := [
	Color(0.0, 0.0, 0.0, 0.0),
	Color(0.07, 0.16, 0.05, 1.0),
	Color(0.20, 0.42, 0.09, 1.0),
	Color(0.45, 0.82, 0.16, 1.0),
	Color(0.68, 0.94, 0.30, 1.0),
	Color(0.68, 0.94, 0.30, 1.0),
	Color(0.92, 1.0, 0.72, 1.0),
]

# ----------------------------------------------------------- lava column --
const COLUMN_FRAMES := 13
const FRAME_BULGE := 0
const FRAME_ERUPT := 3
const FRAME_HOLD := 5
const HOLD_FRAMES := 3
const FRAME_COLLAPSE := 8
const COLLAPSE_FRAMES := 5
# w/h: canvas texels; col: half width of the shaft; cap_r/cap_y: main cap lobe
# radius and centre row; lobe: side lobe radius; foot: half width of the
# splash collar on the ground row.
const COLUMN_LARGE := {"w": 20, "h": 44, "col": 3, "cap_r": 6.0, "cap_y": 9.0, "lobe": 3.0, "foot": 8}
const COLUMN_SMALL := {"w": 12, "h": 20, "col": 2, "cap_r": 3.6, "cap_y": 5.0, "lobe": 2.0, "foot": 5}
# Per hold/eruption step: [main lobe dx, left lobe dy, right lobe dy, top lobe dx].
const CAP_WOBBLE := [[0, 0, 0, 0], [1, -1, 1, -1], [0, 1, -1, 1]]

# ---------------------------------------------------------- lava splash --
const SPLASH_SIZE := Vector2i(6, 10)
const SPLASH_FRAMES := 4
const SHAPE_KEYS := {".": K_EMPTY, "o": K_OUTLINE, "c": K_CRUST, "b": K_BODY, "g": K_GLOW, "k": K_CORE,
	"h": K_HIGHLIGHT}

# --------------------------------------------------------- poison bubble --
const BUBBLE_SIZE := Vector2i(10, 12)
const BUBBLE_FRAMES := 8
const BUBBLE_WIDTHS := [4, 6, 8]
const BUBBLE_BUD := 0
const BUBBLE_GROW := 1
const BUBBLE_FULL := 2
const BUBBLE_WOBBLE := 3
const BUBBLE_POP_A := 4
const BUBBLE_POP_B := 5
const BUBBLE_SPLASH := 6
const BUBBLE_SINK := 7

# ---------------------------------------------------------------- ground --
const LAYER_FILL_WARN := 0
const LAYER_FILL_ACTIVE := 1
const LAYER_FILL_FADE := 2
const LAYER_RIM_WARN := 3
const LAYER_RIM_HOT := 4
const LAYER_RIM_COOL := 5
const WARN_STAGES := 5
const ACTIVE_FRAMES := 2
const MIN_CELLS := 8
const MAX_CELLS := 64
const MAX_GROUND_ENTRIES := 128
# Below the actor shadows (-5) and the gland glow (-4), so both stay on top.
const FILL_PRIORITY := -7
const RIM_PRIORITY := -6
const FILL_LIFT := 0.025
const RIM_LIFT := 0.03
const RIM_DIM := Color(1.0, 1.0, 1.0, 0.45)
const LAVA_CRACKS := 7
# Share of the radius the warning cracks reach per plate stage (three steps).
const CRACK_SHARE := [0.0, 0.0, 0.45, 0.7, 1.0]
const FAMILY_LAVA := 0
const FAMILY_POISON := 1

static var _atlases: Dictionary = {}
static var _ground: Dictionary = {}
# Diagnostics (tests / probes only; never read by gameplay).
static var atlas_builds: int = 0
static var ground_builds: int = 0
static var ground_cache_resets: int = 0


# ------------------------------------------------------------------ public --

static func style_for(id: StringName) -> int:
	return int(STYLE_BY_ID.get(id, Style.NONE))


static func is_lava(style: int) -> bool:
	return style == Style.LAVA_LARGE or style == Style.LAVA_SMALL


static func cells_for(radius: float) -> int:
	# Even cell count whose plane covers the whole disc (0.1 m cells).
	var cells := 2 * ceili(maxf(radius, 0.0) / CELL_SIZE - 0.0001)
	return clampi(cells, MIN_CELLS, MAX_CELLS)


static func column_spec(style: int) -> Dictionary:
	return COLUMN_LARGE if style == Style.LAVA_LARGE else COLUMN_SMALL


static func column_frame_size(style: int) -> Vector2i:
	var spec := column_spec(style)
	return Vector2i(int(spec["w"]), int(spec["h"]))


const STRIPS := {
	&"column_large": preload("res://assets/sprites/effects/hazards/column_large.png"),
	&"column_small": preload("res://assets/sprites/effects/hazards/column_small.png"),
	&"bubble": preload("res://assets/sprites/effects/hazards/bubble.png"),
	&"splash": preload("res://assets/sprites/effects/hazards/splash.png"),
}


static func _strip(key: StringName) -> Texture2D:
	if not _atlases.has(key):
		_atlases[key] = STRIPS[key]
		atlas_builds += 1
	return _atlases[key] as Texture2D


static func column_texture(style: int) -> Texture2D:
	return _strip(&"column_large" if style == Style.LAVA_LARGE else &"column_small")


static func splash_texture() -> Texture2D:
	return _strip(&"splash")


static func bubble_texture() -> Texture2D:
	return _strip(&"bubble")


static func ground_material(style: int, layer: int, stage: int, radius: float) -> StandardMaterial3D:
	# Shared, immutable material of one ground look (see CACHES AND BOUNDS).
	var family := FAMILY_POISON if style == Style.POISON else FAMILY_LAVA
	var radius_cm := clampi(roundi(radius * 100.0), 1, MAX_CELLS * 5)
	var key: Array = [family, layer, stage, radius_cm]
	var cached: Variant = _ground.get(key)
	if cached is StandardMaterial3D:
		return cached as StandardMaterial3D
	if _ground.size() >= MAX_GROUND_ENTRIES:
		_ground.clear()
		ground_cache_resets += 1
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_texture = ImageTexture.create_from_image(
		_ground_image(family, layer, stage, float(radius_cm) / 100.0))
	var rim := layer >= LAYER_RIM_WARN
	material.render_priority = RIM_PRIORITY if rim else FILL_PRIORITY
	material.albedo_color = RIM_DIM if rim and stage == 1 else Color.WHITE
	var frozen := key.duplicate()
	frozen.make_read_only()
	_ground[frozen] = material
	ground_builds += 1
	return material


static func ground_entry_count() -> int:
	return _ground.size()


static func colors_for(style: int) -> Array:
	return POISON_COLORS if style == Style.POISON else LAVA_COLORS


# ------------------------------------------------------------- canvases --

static func _ground_image(family: int, layer: int, stage: int, radius: float) -> Image:
	var cells := cells_for(radius)
	var image := Image.create(cells, cells, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.0, 0.0, 0.0, 0.0))
	var half := float(cells) * 0.5
	var rim_inner := radius - 2.0 * CELL_SIZE
	for y in range(cells):
		for x in range(cells):
			var px := (float(x) + 0.5 - half) * CELL_SIZE
			var pz := (float(y) + 0.5 - half) * CELL_SIZE
			var distance := sqrt(px * px + pz * pz)
			if distance > radius:
				continue
			var color := Color(0.0, 0.0, 0.0, 0.0)
			if layer >= LAYER_RIM_WARN:
				if distance > rim_inner:
					color = _rim_color(family, layer, distance > radius - CELL_SIZE)
			elif distance <= rim_inner:
				var angle := atan2(pz, px)
				if family == FAMILY_LAVA:
					color = _lava_fill(layer, stage, distance, angle, radius, x, y)
				else:
					color = _poison_fill(layer, stage, distance, angle, radius, x, y)
			image.set_pixel(x, y, color)
	return image


static func _rim_color(family: int, layer: int, outer: bool) -> Color:
	var colors: Array = LAVA_COLORS if family == FAMILY_LAVA else POISON_COLORS
	var color: Color = colors[K_OUTLINE]
	if not outer:
		match layer:
			LAYER_RIM_HOT:
				color = colors[K_CORE] if family == FAMILY_LAVA else colors[K_HIGHLIGHT]
			LAYER_RIM_COOL:
				color = colors[K_CRUST]
			_:
				color = colors[K_BODY] if family == FAMILY_LAVA else colors[K_GLOW]
	color.a = 0.95
	return color


static func _on_crack(distance: float, angle: float) -> bool:
	# LAVA_CRACKS fixed, gently zig-zagging rays, one cell wide.
	if distance < 0.15:
		return false
	for index in range(LAVA_CRACKS):
		var ray := TAU * float(index) / float(LAVA_CRACKS) + 0.4 + 0.25 * sin(float(index) * 1.7) \
			+ 0.12 * sin(distance * 3.0 + float(index))
		if absf(wrapf(angle - ray, -PI, PI)) * distance <= 0.055:
			return true
	return false


static func _lava_fill(layer: int, stage: int, distance: float, angle: float, radius: float, x: int, y: int) -> Color:
	var crack := _on_crack(distance, angle)
	match layer:
		LAYER_FILL_WARN:
			var plate := radius * float(stage + 1) / float(WARN_STAGES)
			if distance > plate:
				return Color(0.30, 0.08, 0.05, 0.2)
			var crack_length := radius * float(CRACK_SHARE[clampi(stage, 0, CRACK_SHARE.size() - 1)])
			if crack and distance <= crack_length:
				return Color(1.0, 0.55, 0.13, 0.85) if stage >= 4 else Color(0.8, 0.27, 0.09, 0.75)
			if distance > plate - CELL_SIZE:
				return Color(0.2, 0.05, 0.04, 0.78)
			return Color(0.30, 0.08, 0.05, 0.62)
		LAYER_FILL_ACTIVE:
			if distance <= radius * 0.12:
				return Color(1.0, 0.88, 0.45, 0.9)
			if distance <= radius * 0.25:
				return Color(1.0, 0.62, 0.14, 0.85)
			if crack:
				var pulse := posmod(int(distance / CELL_SIZE) - stage, 3) == 0
				return Color(1.0, 0.88, 0.45, 0.9) if pulse else Color(1.0, 0.62, 0.14, 0.85)
			if _hash(x, y, 11 + stage) % 11 == 0:
				return Color(0.55, 0.13, 0.06, 0.72)
			return Color(0.95, 0.38, 0.12, 0.68)
		_:
			if crack:
				return Color(0.45, 0.12, 0.06, 0.62)
			return Color(0.22, 0.07, 0.05, 0.55)


static func _poison_fill(layer: int, stage: int, distance: float, angle: float, radius: float, x: int, y: int) -> Color:
	match layer:
		LAYER_FILL_WARN:
			var lobed := radius * float(stage + 1) / float(WARN_STAGES) \
				* (1.0 + 0.1 * sin(5.0 * angle + 0.7) + 0.05 * sin(9.0 * angle + 2.1))
			var plate := minf(lobed, radius - 2.0 * CELL_SIZE)
			if distance > plate:
				return Color(0.20, 0.42, 0.09, 0.16)
			if distance > plate - CELL_SIZE:
				return Color(0.07, 0.16, 0.05, 0.72)
			return Color(0.20, 0.42, 0.09, 0.5)
		LAYER_FILL_ACTIVE:
			if _hash(x, y, 23 + stage) % 9 == 0:
				return Color(0.20, 0.42, 0.09, 0.66)
			if _hash(x, y, 41 + stage) % 23 == 0:
				return Color(0.68, 0.94, 0.30, 0.72)
			return Color(0.45, 0.82, 0.16, 0.56)
		_:
			if _hash(x, y, 23) % 9 == 0:
				return Color(0.16, 0.22, 0.08, 0.5)
			return Color(0.28, 0.34, 0.13, 0.42)


static func _hash(x: int, y: int, salt: int) -> int:
	# Deterministic integer hash (captures repeat exactly).
	var value := (x * 73856093) ^ (y * 19349663) ^ (salt * 83492791)
	value = (value ^ (value >> 13)) * 1274126177
	return (value ^ (value >> 16)) & 0x7fffffff
