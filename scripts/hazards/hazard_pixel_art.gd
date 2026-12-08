extends RefCounted

# ---------------------------------------------------------------------------
# HazardPixelArt: the original, code-generated pixel art of the Plague Slam
# lava (boss_slam / boss_pulse) and the Bloated poison puddle
# (infectious_puddle). No PNG, no package file, no image generator: palettes
# plus small hand-specified silhouettes (CureArt / ResonanceGlandArt pattern),
# rasterized ONCE per process into shared, nearest-filtered ImageTextures.
# Presentation only: nothing here is read by contact, timing or caps.
#
# STYLE SELECTION (narrow, presentation only)
# STYLE_BY_ID maps exactly three HazardDefinition ids to a style. Every other
# id (saint_pool, the Pursuer and Grave Quake shapes, test ids) returns NONE
# and keeps the original smooth visuals in infectious_puddle.gd untouched.
#
# UPRIGHT ART (camera-facing Sprite3D billboards, 0.055 m per texel like the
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

const PIXEL_SIZE := 0.055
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
const SPLASH_SHAPES := [
	[
		"......",
		"......",
		"......",
		"......",
		"..oo..",
		".obgo.",
		".ogbo.",
		".obgo.",
		"ocbbco",
		"occcco",
	],
	[
		"..oo..",
		".ohgo.",
		"obkgbo",
		"obggbo",
		".obbo.",
		"..ogo.",
		"..ogo.",
		".obgo.",
		"ocbgco",
		"occcco",
	],
	[
		".o....",
		"ogooo.",
		".ohgbo",
		".obkgo",
		".obbbo",
		"..obo.",
		"..ogo.",
		".obgo.",
		"ocgbco",
		"occcco",
	],
	[
		"......",
		"......",
		".o..o.",
		"ogoogo",
		".o..o.",
		"......",
		"......",
		"......",
		".oooo.",
		"ocbbco",
	],
]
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


static func column_texture(style: int) -> Texture2D:
	var large := style == Style.LAVA_LARGE
	var key := &"column_large" if large else &"column_small"
	if not _atlases.has(key):
		var spec := column_spec(style)
		var canvases: Array = []
		for frame in range(COLUMN_FRAMES):
			canvases.append(_column_canvas(spec, frame))
		_atlases[key] = _atlas(canvases, COLUMN_FRAMES, 1, LAVA_COLORS)
	return _atlases[key] as Texture2D


static func splash_texture() -> Texture2D:
	if not _atlases.has(&"splash"):
		var canvases: Array = []
		for shape: Array in SPLASH_SHAPES:
			canvases.append(_shape_canvas(shape))
		_atlases[&"splash"] = _atlas(canvases, SPLASH_FRAMES, 1, LAVA_COLORS)
	return _atlases[&"splash"] as Texture2D


static func bubble_texture() -> Texture2D:
	# One atlas: a row per bubble size, a column per frame.
	if not _atlases.has(&"bubble"):
		var canvases: Array = []
		for width: int in BUBBLE_WIDTHS:
			for frame in range(BUBBLE_FRAMES):
				canvases.append(_bubble_canvas(width, frame))
		_atlases[&"bubble"] = _atlas(canvases, BUBBLE_FRAMES, BUBBLE_WIDTHS.size(), POISON_COLORS)
	return _atlases[&"bubble"] as Texture2D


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

	func put(x: int, y: int, key: int) -> void:
		# Painting never touches the left/right/top border: the outline pass
		# needs one free texel there. The bottom row is the ground line.
		if x < 1 or x > width - 2 or y < 1 or y > height - 1:
			return
		keys[y * width + x] = key

	func at(x: int, y: int) -> int:
		# Outside the canvas reads as empty (key 0, K_EMPTY).
		if x < 0 or x >= width or y < 0 or y >= height:
			return 0
		return keys[y * width + x]


static func _atlas(canvases: Array, columns: int, rows: int, colors: Array) -> Texture2D:
	var first: Canvas = canvases[0]
	var image := Image.create(first.width * columns, first.height * rows, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.0, 0.0, 0.0, 0.0))
	for index in range(canvases.size()):
		var canvas: Canvas = canvases[index]
		var origin := Vector2i((index % columns) * first.width, floori(float(index) / float(columns)) * first.height)
		for y in range(canvas.height):
			for x in range(canvas.width):
				var key := canvas.at(x, y)
				if key != K_EMPTY:
					image.set_pixel(origin.x + x, origin.y + y, colors[key])
	atlas_builds += 1
	return ImageTexture.create_from_image(image)


static func _shape_canvas(rows: Array) -> Canvas:
	var canvas := Canvas.new(String(rows[0]).length(), rows.size())
	for y in range(rows.size()):
		var row: String = rows[y]
		for x in range(row.length()):
			canvas.keys[y * canvas.width + x] = int(SHAPE_KEYS.get(row[x], K_EMPTY))
	return canvas


static func _disc(canvas: Canvas, cx: float, cy: float, radius: float, key: int) -> void:
	# Cells whose centre lies inside the circle (a crisp pixel circle).
	var reach := ceili(radius) + 1
	for y in range(floori(cy) - reach, floori(cy) + reach + 1):
		for x in range(floori(cx) - reach, floori(cx) + reach + 1):
			var dx := float(x) + 0.5 - cx
			var dy := float(y) + 0.5 - cy
			if dx * dx + dy * dy <= radius * radius:
				canvas.put(x, y, key)


static func _ellipse(canvas: Canvas, cx: float, cy: float, rx: float, ry: float, key: int) -> void:
	var reach := ceili(maxf(rx, ry)) + 1
	for y in range(floori(cy) - reach, floori(cy) + reach + 1):
		for x in range(floori(cx) - reach, floori(cx) + reach + 1):
			var dx := (float(x) + 0.5 - cx) / rx
			var dy := (float(y) + 0.5 - cy) / ry
			if dx * dx + dy * dy <= 1.0:
				canvas.put(x, y, key)


static func _crust_rim(canvas: Canvas) -> void:
	# Lava only: BODY texels on the silhouette edge become crust (the dark
	# skin of the lava). The ground row counts as solid below.
	var marks: Array[int] = []
	for y in range(canvas.height):
		for x in range(canvas.width):
			if canvas.at(x, y) != K_BODY:
				continue
			var below_empty := y + 1 < canvas.height and canvas.at(x, y + 1) == K_EMPTY
			if canvas.at(x - 1, y) == K_EMPTY or canvas.at(x + 1, y) == K_EMPTY or canvas.at(x, y - 1) == K_EMPTY \
					or below_empty:
				marks.append(y * canvas.width + x)
	for index in marks:
		canvas.keys[index] = K_CRUST


static func _outline(canvas: Canvas) -> void:
	# One tinted outline texel around every painted shape (4-neighbourhood).
	var marks: Array[int] = []
	for y in range(canvas.height):
		for x in range(canvas.width):
			if canvas.at(x, y) != K_EMPTY:
				continue
			for offset: Vector2i in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
				var key := canvas.at(x + offset.x, y + offset.y)
				if key != K_EMPTY and key != K_OUTLINE:
					marks.append(y * canvas.width + x)
					break
	for index in marks:
		canvas.keys[index] = K_OUTLINE


# ---------------------------------------------------------- lava column --

static func _column_canvas(spec: Dictionary, frame: int) -> Canvas:
	var canvas := Canvas.new(int(spec["w"]), int(spec["h"]))
	if frame < FRAME_ERUPT:
		_paint_bulge(canvas, spec, frame - FRAME_BULGE)
	elif frame < FRAME_HOLD:
		_paint_jet(canvas, spec, frame - FRAME_ERUPT, true)
	elif frame < FRAME_COLLAPSE:
		_paint_jet(canvas, spec, frame - FRAME_HOLD, false)
	else:
		_paint_collapse(canvas, spec, frame - FRAME_COLLAPSE)
	_crust_rim(canvas)
	_outline(canvas)
	return canvas


static func _paint_bulge(canvas: Canvas, spec: Dictionary, step: int) -> void:
	# WARNING precursor: a low crust mound (2/3/4 rows) with a few glowing
	# vents. Never a column.
	var ground := canvas.height - 1
	var cx := canvas.width >> 1
	var col: int = spec["col"]
	var rows := step + 2
	for row in range(rows):
		var half := col + 1 + step - row
		for x in range(cx - half, cx + half):
			canvas.put(x, ground - row, K_CRUST)
	canvas.put(cx - 1, ground, K_GLOW)
	if step >= 1:
		canvas.put(cx, ground - 1, K_GLOW)
	if step >= 2:
		canvas.put(cx, ground, K_CORE)
		canvas.put(cx - 1, ground - 2, K_GLOW)


static func _paint_shaft(canvas: Canvas, top: int, bottom: int, col: int, shift: int, hot: bool) -> void:
	# The narrow column: whole-texel side bulges and core dashes that move UP
	# by `shift` texels; a cooling shaft (hot = false) loses its core.
	var cx := canvas.width >> 1
	for y in range(top, bottom + 1):
		var left := cx - col
		var right := cx + col - 1
		if posmod(y + shift, 6) < 2:
			left -= 1
		if posmod(y + shift + 3, 6) < 2:
			right += 1
		for x in range(left, right + 1):
			var key := K_BODY
			if x == cx and posmod(y + shift, 4) != 3:
				key = K_CORE if hot else K_GLOW
			elif x == cx - 1 and posmod(y + shift + 1, 5) != 0:
				key = K_GLOW if hot else K_BODY
			canvas.put(x, y, key)


static func _paint_foot(canvas: Canvas, spec: Dictionary, rows: int) -> void:
	# The splash collar on the ground (1-3 rows, widest at the bottom).
	var ground := canvas.height - 1
	var cx := canvas.width >> 1
	var foot: int = spec["foot"]
	var col: int = spec["col"]
	for x in range(cx - foot, cx + foot):
		canvas.put(x, ground, K_GLOW if absi(x - cx) <= 1 else K_BODY)
	if rows >= 2:
		for x in range(cx - foot + 2, cx + foot - 2):
			canvas.put(x, ground - 1, K_GLOW if x == cx - 1 else K_BODY)
	if rows >= 3:
		for x in range(cx - col - 2, cx + col + 2):
			canvas.put(x, ground - 2, K_BODY)


static func _paint_jet(canvas: Canvas, spec: Dictionary, step: int, burst: bool) -> void:
	# Full-height column: foot collar, narrow shaft, lumpy cap of four lobes
	# with a gold heart. The eruption frames add spray beside / above the cap.
	var height := canvas.height
	var ground := height - 1
	var cx := float(canvas.width) * 0.5
	var col: int = spec["col"]
	var cap_r: float = spec["cap_r"]
	var cap_y: float = spec["cap_y"]
	var lobe: float = spec["lobe"]
	var foot: int = spec["foot"]
	var wobble: Array = CAP_WOBBLE[step % CAP_WOBBLE.size()]
	_paint_foot(canvas, spec, 3)
	_paint_shaft(canvas, int(cap_y), ground - 3, col, step * 2, true)
	var main_x := cx + float(wobble[0])
	_disc(canvas, main_x - cap_r * 0.85, cap_y + cap_r * 0.35 + float(wobble[1]), lobe, K_BODY)
	_disc(canvas, main_x + cap_r * 0.85, cap_y + cap_r * 0.2 + float(wobble[2]), lobe, K_BODY)
	_disc(canvas, main_x + float(wobble[3]), cap_y - cap_r * 0.75, lobe * 0.9, K_BODY)
	_disc(canvas, main_x, cap_y, cap_r, K_BODY)
	_disc(canvas, main_x + 0.5, cap_y + 0.5, cap_r * 0.55, K_GLOW)
	_disc(canvas, main_x + 0.5, cap_y + 1.0, maxf(1.0, cap_r * 0.28), K_CORE)
	canvas.put(floori(main_x - cap_r * 0.45), floori(cap_y - cap_r * 0.45), K_HIGHLIGHT)
	if cap_r >= 5.0:
		canvas.put(floori(main_x - cap_r * 0.45) + 1, floori(cap_y - cap_r * 0.55), K_HIGHLIGHT)
	var cxi := canvas.width >> 1
	if burst:
		# Spray thrown out of the cap; it falls on the second eruption frame.
		var fall := 2.0 * float(step)
		canvas.put(floori(main_x - cap_r - 1.0), floori(cap_y + 1.0 + fall), K_GLOW)
		canvas.put(floori(main_x + cap_r + 0.6), floori(cap_y + 2.0 + fall), K_GLOW)
		canvas.put(floori(main_x - 1.0), floori(cap_y - cap_r - 1.2 + fall), K_GLOW)
		canvas.put(cxi - foot + 1, ground - 4 + step, K_GLOW)
		canvas.put(cxi + foot - 2, ground - 5 + step, K_GLOW)
	else:
		var lift := step % 2
		canvas.put(cxi - foot + 1, ground - 3 - lift, K_GLOW)
		canvas.put(cxi + foot - 2, ground - 4 + lift, K_GLOW)


static func _paint_collapse(canvas: Canvas, spec: Dictionary, step: int) -> void:
	# FADING: the cap tears off, breaks into clumps that fall, the stump
	# sinks; colours drop a step (no core, then mostly crust); the last frame
	# is a low cooled puddle.
	var height := canvas.height
	var ground := height - 1
	var cx := float(canvas.width) * 0.5
	var cxi := canvas.width >> 1
	var col: int = spec["col"]
	var cap_r: float = spec["cap_r"]
	var cap_y: float = spec["cap_y"]
	var lobe: float = spec["lobe"]
	var foot: int = spec["foot"]
	match step:
		0:
			_paint_foot(canvas, spec, 2)
			_paint_shaft(canvas, floori(float(height) * 0.42), ground - 2, col, 1, false)
			_disc(canvas, cx - cap_r * 0.8, cap_y + 0.5, maxf(1.0, lobe - 1.0), K_BODY)
			_disc(canvas, cx + cap_r * 0.8, cap_y, maxf(1.0, lobe - 1.0), K_BODY)
			_disc(canvas, cx, cap_y - 1.0, cap_r - 1.0, K_BODY)
			_disc(canvas, cx + 0.5, cap_y - 0.5, maxf(1.0, (cap_r - 1.0) * 0.45), K_GLOW)
		1:
			_paint_foot(canvas, spec, 2)
			_paint_shaft(canvas, floori(float(height) * 0.62), ground - 2, col, 2, false)
			_clump(canvas, cx - cap_r * 0.7, float(height) * 0.30, lobe)
			_clump(canvas, cx + cap_r * 0.6, float(height) * 0.38, lobe - 0.5)
			_clump(canvas, cx + 0.5, float(height) * 0.20, lobe - 0.5)
		2:
			_paint_foot(canvas, spec, 1)
			_paint_shaft(canvas, floori(float(height) * 0.8), ground - 1, maxi(1, col - 1), 3, false)
			_clump(canvas, cx - cap_r * 0.8, float(height) * 0.55, lobe - 0.8)
			_clump(canvas, cx + cap_r * 0.75, float(height) * 0.62, lobe - 0.8)
			_clump(canvas, cx, float(height) * 0.47, lobe - 1.0)
			canvas.put(cxi - 2, floori(float(height) * 0.7), K_GLOW)
			canvas.put(cxi + 3, floori(float(height) * 0.75), K_GLOW)
		3:
			for x in range(cxi - foot + 1, cxi + foot - 1):
				canvas.put(x, ground, K_CRUST)
			for y in range(ground - 3, ground):
				for x in range(cxi - col + 1, cxi + col - 1):
					canvas.put(x, y, K_CRUST)
			canvas.put(cxi - 1, ground, K_BODY)
			_clump(canvas, cx - cap_r * 0.9, float(ground) - 1.0, 1.0)
			_clump(canvas, cx + cap_r * 0.85, float(ground) - 2.0, 1.0)
		_:
			for x in range(cxi - foot + 2, cxi + foot - 2):
				canvas.put(x, ground, K_CRUST)
			canvas.put(cxi, ground, K_BODY)


static func _clump(canvas: Canvas, cx: float, cy: float, radius: float) -> void:
	# A falling lava clump: body with one glowing texel (crust rim added later).
	var size := maxf(1.0, radius)
	_disc(canvas, cx, cy, size, K_BODY)
	if size >= 1.5:
		canvas.put(floori(cx), floori(cy), K_GLOW)


# --------------------------------------------------------- poison bubble --

static func _bubble_canvas(width: int, frame: int) -> Canvas:
	var canvas := Canvas.new(BUBBLE_SIZE.x, BUBBLE_SIZE.y)
	var ground := float(canvas.height)
	var cx := float(canvas.width) * 0.5
	var inner := float(width) * 0.5 - 1.0
	match frame:
		BUBBLE_BUD:
			_bubble_body(canvas, cx, ground, maxf(1.0, inner - 1.0), 0.0)
		BUBBLE_GROW:
			_bubble_body(canvas, cx, ground - inner * 0.5, inner, 0.0)
		BUBBLE_FULL:
			_bubble_body(canvas, cx, ground - inner, inner, 0.0)
		BUBBLE_WOBBLE:
			var ry := maxf(1.0, inner - 0.5)
			_ellipse(canvas, cx, ground - ry, inner + 0.5, ry, K_BODY)
			_bubble_shade(canvas, cx, ground - ry, inner, 1.0)
		BUBBLE_POP_A:
			# The skin breaks: a cup of skin stays, pale spray flies up.
			var cy := ground - inner
			for y in range(canvas.height):
				for x in range(canvas.width):
					var dx := float(x) + 0.5 - cx
					var dy := float(y) + 0.5 - cy
					var distance_sq := dx * dx + dy * dy
					if dy > 0.0 and distance_sq <= inner * inner and distance_sq > (inner - 1.0) * (inner - 1.0):
						canvas.put(x, y, K_BODY)
			canvas.put(floori(cx - inner - 1.0), floori(cy - inner), K_HIGHLIGHT)
			canvas.put(floori(cx + inner), floori(cy - inner), K_HIGHLIGHT)
			canvas.put(floori(cx) - 1 + int(inner) % 2, floori(cy - inner - 2.0), K_HIGHLIGHT)
		BUBBLE_POP_B:
			var cy := ground - inner
			canvas.put(floori(cx - inner - 1.0), floori(cy - inner - 1.0), K_BODY)
			canvas.put(floori(cx + inner), floori(cy - inner - 1.0), K_BODY)
			canvas.put(floori(cx), floori(cy - inner - 3.0), K_GLOW)
			for x in range(floori(cx - inner), floori(cx + inner)):
				canvas.put(x, canvas.height - 1, K_CRUST)
		BUBBLE_SPLASH:
			canvas.put(floori(cx - inner - 1.0), canvas.height - 4, K_BODY)
			canvas.put(floori(cx + inner), canvas.height - 5, K_BODY)
			for x in range(floori(cx - inner - 1.0), floori(cx + inner + 1.0)):
				canvas.put(x, canvas.height - 1, K_BODY)
		_:
			# Sink: a flat dull dome.
			for x in range(floori(cx - inner), floori(cx + inner)):
				canvas.put(x, canvas.height - 1, K_CRUST)
			if inner >= 2.0:
				for x in range(floori(cx - inner) + 1, floori(cx + inner) - 1):
					canvas.put(x, canvas.height - 2, K_CRUST)
			canvas.put(floori(cx), canvas.height - 1, K_BODY)
	_outline(canvas)
	return canvas


static func _bubble_body(canvas: Canvas, cx: float, cy: float, radius: float, highlight_shift: float) -> void:
	_disc(canvas, cx, cy, radius, K_BODY)
	_bubble_shade(canvas, cx, cy, radius, highlight_shift)


static func _bubble_shade(canvas: Canvas, cx: float, cy: float, radius: float, highlight_shift: float) -> void:
	# Darker lower-right edge, pale glint upper-left (shifted when wobbling).
	for y in range(canvas.height):
		for x in range(canvas.width):
			if canvas.at(x, y) != K_BODY:
				continue
			if (float(x) + 0.5 - cx) + (float(y) + 0.5 - cy) > radius * 0.9:
				canvas.keys[y * canvas.width + x] = K_CRUST
	var glint := Vector2i(floori(cx - radius * 0.5 + highlight_shift), floori(cy - radius * 0.5))
	if canvas.at(glint.x, glint.y) != K_EMPTY:
		canvas.put(glint.x, glint.y, K_HIGHLIGHT)
	if radius >= 2.0 and canvas.at(glint.x + 1, glint.y) != K_EMPTY:
		canvas.put(glint.x + 1, glint.y, K_GLOW)


# ---------------------------------------------------------------- ground --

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
