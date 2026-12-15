extends RefCounted

# ---------------------------------------------------------------------------
# ScattergunnerPixelArt: the original, code-generated pixel art of the
# Scattergunner's attacks (Scattergunner pixel effects). No PNG, no package file: small palettes
# and hand-specified recipes (CureArt / HazardPixelArt / GunslingerPixelArt
# pattern), rasterized ONCE per process into ONE shared, nearest-filtered
# atlas plus one tiny ground texture. Presentation only: nothing here is read
# by contact, damage, timing, caps or audio routing. Names no autoload (tests
# may preload it freely).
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
# UPRIGHT ATLAS (camera-facing, 0.055 m per texel like the drops; alpha 0/1,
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

const PIXEL_SIZE := 0.055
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

static var _atlas: ImageTexture = null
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
	atlas_texture()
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
		shader.code = GunArt.SHADER_CODE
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


# ------------------------------------------------------------- canvases --

static func _step(octant: int, relative: int) -> Vector2i:
	return GunArt.STEPS[posmod(octant + relative, 8)]


static func _disc(canvas: GunArt.Canvas, center: Vector2, radius: float, key: int) -> void:
	var reach := ceili(radius) + 1
	for y in range(floori(center.y) - reach, floori(center.y) + reach + 1):
		for x in range(floori(center.x) - reach, floori(center.x) + reach + 1):
			var dx := float(x) + 0.5 - center.x
			var dy := float(y) + 0.5 - center.y
			if dx * dx + dy * dy <= radius * radius:
				canvas.put(Vector2i(x, y), key)


static func _ellipse(canvas: GunArt.Canvas, center: Vector2, rx: float, ry: float, key: int) -> void:
	var reach := ceili(maxf(rx, ry)) + 1
	for y in range(floori(center.y) - reach, floori(center.y) + reach + 1):
		for x in range(floori(center.x) - reach, floori(center.x) + reach + 1):
			var dx := (float(x) + 0.5 - center.x) / rx
			var dy := (float(y) + 0.5 - center.y) / ry
			if dx * dx + dy * dy <= 1.0:
				canvas.put(Vector2i(x, y), key)


static func _chip(canvas: GunArt.Canvas, at: Vector2i, flip: bool) -> void:
	# An angular stone chip: an L of three texels (stone + dark edge).
	var side := -1 if flip else 1
	canvas.put(at, K_ACCENT)
	canvas.put(at + Vector2i(side, 0), K_ACCENT)
	canvas.put(at + Vector2i(0, 1), K_DARK)


static func _outline(canvas: GunArt.Canvas) -> void:
	# One tinted outline texel around every painted shape (4-neighbourhood).
	var marks: Array[int] = []
	for y in range(canvas.height):
		for x in range(canvas.width):
			if canvas.at(x, y) != K_EMPTY:
				continue
			for offset in GunArt.NEIGHBOURS:
				var key := canvas.at(x + offset.x, y + offset.y)
				if key != K_EMPTY and key != K_OUTLINE:
					marks.append(y * canvas.width + x)
					break
	for index in marks:
		canvas.keys[index] = K_OUTLINE


static func _mirror(canvas: GunArt.Canvas) -> GunArt.Canvas:
	var result := GunArt.Canvas.new(canvas.width, canvas.height)
	for y in range(canvas.height):
		for x in range(canvas.width):
			result.keys[y * canvas.width + (canvas.width - 1 - x)] = canvas.keys[y * canvas.width + x]
	return result


static func _muzzle_canvas(variant: int, frame: int, octant: int) -> GunArt.Canvas:
	var size: int = MUZZLE_SIZES[variant]
	var canvas := GunArt.Canvas.new(size, size)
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
		for offset in GunArt.NEIGHBOURS:
			canvas.put(center + offset, int(spec[3]))
		canvas.put(center, int(spec[2]))
	_outline(canvas)
	return canvas


static func _pellet_canvas(octant: int) -> GunArt.Canvas:
	# Head on the pivot, a bright tip ahead, a one-texel streak behind.
	var canvas := GunArt.Canvas.new(PELLET_SIZE, PELLET_SIZE)
	var head := Vector2i(PELLET_SIZE >> 1, PELLET_SIZE >> 1)
	var back := _step(octant, 4)
	canvas.put(head + back * 2, K_DARK)
	canvas.put(head + back, K_BODY)
	canvas.put(head, K_LIGHT)
	canvas.put(head + _step(octant, 0), K_CORE)
	_outline(canvas)
	return canvas


static func _hit_canvas(variant: int, frame: int) -> GunArt.Canvas:
	if variant == HIT_PIERCE:
		# Reduced through-hit fleck (Breach Shot): never a ring.
		var fleck := GunArt.Canvas.new(5, 5)
		var middle := Vector2i(2, 2)
		if frame == 0:
			fleck.put(middle, K_LIGHT)
			fleck.put(middle + Vector2i(1, -1), K_BODY)
			fleck.put(middle + Vector2i(-1, 1), K_BODY)
		else:
			fleck.put(middle, K_DARK)
		_outline(fleck)
		return fleck
	var canvas := GunArt.Canvas.new(7, 7)
	var c := Vector2i(3, 3)
	var diagonals: Array[Vector2i] = [Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]
	match frame:
		0:
			for diagonal in diagonals:
				canvas.put(c + diagonal, K_LIGHT)
			canvas.put(c + Vector2i(2, -2), K_BODY)
			canvas.put(c + Vector2i(-2, 2), K_BODY)
			canvas.put(c, K_CORE)
		1:
			for diagonal in diagonals:
				canvas.put(c + diagonal * 2, K_BODY)
			canvas.put(c, K_DARK)
		_:
			canvas.put(c + Vector2i(2, -2), K_DARK)
			canvas.put(c + Vector2i(-2, 2), K_DARK)
	_outline(canvas)
	return canvas


static func _impact_canvas(frame: int) -> GunArt.Canvas:
	# Foot on the bottom edge; drawn facing right (SIDE_LEFT mirrors it).
	var canvas := GunArt.Canvas.new(IMPACT_SIZE.x, IMPACT_SIZE.y)
	match frame:
		0:
			_ellipse(canvas, Vector2(7.5, 9.0), 3.2, 1.8, K_BODY)
			_ellipse(canvas, Vector2(7.5, 9.0), 1.6, 0.9, K_LIGHT)
			canvas.put(Vector2i(7, 9), K_CORE)
			_chip(canvas, Vector2i(10, 6), false)
			_chip(canvas, Vector2i(4, 6), true)
			_chip(canvas, Vector2i(8, 5), false)
		1:
			_ellipse(canvas, Vector2(7.5, 9.0), 5.0, 2.2, K_BODY)
			_disc(canvas, Vector2(6.0, 6.8), 1.7, K_BODY)
			_ellipse(canvas, Vector2(7.0, 8.6), 2.6, 1.2, K_LIGHT)
			_chip(canvas, Vector2i(11, 3), false)
			_chip(canvas, Vector2i(2, 4), true)
			_chip(canvas, Vector2i(9, 2), false)
		2:
			_disc(canvas, Vector2(4.8, 8.6), 2.0, K_DARK)
			_disc(canvas, Vector2(10.6, 8.8), 1.8, K_BODY)
			canvas.put(Vector2i(10, 8), K_LIGHT)
			_chip(canvas, Vector2i(12, 5), false)
			_chip(canvas, Vector2i(2, 7), true)
			_chip(canvas, Vector2i(9, 4), false)
		_:
			_ellipse(canvas, Vector2(7.5, 10.0), 4.0, 1.0, K_DARK)
			canvas.put(Vector2i(12, 9), K_ACCENT)
			canvas.put(Vector2i(2, 9), K_ACCENT)
	_outline(canvas)
	return canvas


static func _sting_canvas(frame: int) -> GunArt.Canvas:
	# Foot on the bottom edge: the struck shard's metal glint and sand flecks.
	var canvas := GunArt.Canvas.new(STING_SIZE.x, STING_SIZE.y)
	var c := Vector2i(4, 4)
	match frame:
		0:
			canvas.put(c, K_CORE)
			for offset in GunArt.NEIGHBOURS:
				canvas.put(c + offset, K_LIGHT)
			canvas.put(c + Vector2i(2, -2), K_BODY)
			canvas.put(c + Vector2i(-2, -2), K_BODY)
			canvas.put(Vector2i(2, 6), K_ACCENT)
			canvas.put(Vector2i(6, 6), K_ACCENT)
		1:
			canvas.put(c + Vector2i(2, -2), K_LIGHT)
			canvas.put(c + Vector2i(-2, -2), K_BODY)
			canvas.put(c + Vector2i(3, -3), K_DARK)
			canvas.put(Vector2i(1, 6), K_ACCENT)
			canvas.put(Vector2i(7, 6), K_ACCENT)
			canvas.put(c, K_DARK)
		_:
			canvas.put(c + Vector2i(-3, -3), K_DARK)
			canvas.put(Vector2i(7, 5), K_ACCENT)
	_outline(canvas)
	return canvas


static func _shard_canvas(shape: int, frame: int) -> GunArt.Canvas:
	# A ~5 x 4 steel shard standing on the floor (bottom outline row = foot).
	var canvas := GunArt.Canvas.new(SHARD_SIZE.x, SHARD_SIZE.y)
	var origin := Vector2i(2, 2)
	var recipe: Array = SHARD_RECIPES[shape]
	var top := Vector2i(-1, 99)
	for texel: Array in recipe:
		var at := origin + Vector2i(int(texel[0]), int(texel[1]))
		canvas.put(at, int(texel[2]))
		if at.y < top.y:
			top = at
	if frame == SHARD_LAND or frame == SHARD_GLINT:
		canvas.put(top, K_CORE)
	if frame == SHARD_LAND:
		canvas.put(Vector2i(1, 5), K_ACCENT)
		canvas.put(Vector2i(7, 5), K_ACCENT)
	_outline(canvas)
	return canvas


static func _dust_canvas(frame: int) -> GunArt.Canvas:
	# Backpedal slip: foot on the bottom edge, thrown to the right.
	var canvas := GunArt.Canvas.new(DUST_SIZE.x, DUST_SIZE.y)
	match frame:
		0:
			for x in range(2, 9):
				canvas.put(Vector2i(x, 5), K_DARK if x % 2 == 0 else K_BODY)
			_disc(canvas, Vector2(10.0, 4.0), 1.5, K_BODY)
			canvas.put(Vector2i(9, 3), K_LIGHT)
		1:
			for x in range(2, 6):
				canvas.put(Vector2i(x, 5), K_DARK)
			_disc(canvas, Vector2(9.0, 3.5), 2.0, K_BODY)
			canvas.put(Vector2i(8, 3), K_LIGHT)
			_disc(canvas, Vector2(5.0, 4.5), 1.3, K_BODY)
		_:
			canvas.put(Vector2i(10, 2), K_DARK)
			canvas.put(Vector2i(7, 4), K_BODY)
			canvas.put(Vector2i(4, 5), K_DARK)
	_outline(canvas)
	return canvas


static func _center_pivot(canvas: GunArt.Canvas) -> Vector2:
	return Vector2(float(canvas.width) * 0.5, float(canvas.height) * 0.5)


static func _foot_pivot(canvas: GunArt.Canvas) -> Vector2:
	return Vector2(float(canvas.width) * 0.5, float(canvas.height))


static func _build_atlas() -> void:
	# [key, Canvas, colours, pivot]
	var entries: Array = []
	for variant in range(2):
		for frame in range(3):
			for octant in range(8):
				var muzzle := _muzzle_canvas(variant, frame, octant)
				entries.append([key_of(Kind.MUZZLE, variant, frame, octant), muzzle, MUZZLE_COLORS, _center_pivot(muzzle)])
	for octant in range(8):
		var pellet := _pellet_canvas(octant)
		entries.append([key_of(Kind.PELLET, 0, 0, octant), pellet, PELLET_COLORS, _center_pivot(pellet)])
	for variant in range(2):
		for frame in range(frame_count(Kind.HIT, variant)):
			var hit := _hit_canvas(variant, frame)
			entries.append([key_of(Kind.HIT, variant, frame, 0), hit, HIT_COLORS, _center_pivot(hit)])
	for frame in range(frame_count(Kind.IMPACT, 0)):
		var impact := _impact_canvas(frame)
		entries.append([key_of(Kind.IMPACT, SIDE_RIGHT, frame, 0), impact, SAND_COLORS, _foot_pivot(impact)])
		entries.append([key_of(Kind.IMPACT, SIDE_LEFT, frame, 0), _mirror(impact), SAND_COLORS, _foot_pivot(impact)])
	for frame in range(frame_count(Kind.STING, 0)):
		var sting := _sting_canvas(frame)
		entries.append([key_of(Kind.STING, 0, frame, 0), sting, STEEL_COLORS, _foot_pivot(sting)])
	for shape in range(SHARD_SHAPES):
		for frame in range(3):
			var shard := _shard_canvas(shape, frame)
			entries.append([key_of(Kind.SHARD, shape, frame, 0), shard, STEEL_COLORS, _foot_pivot(shard)])
	for frame in range(frame_count(Kind.DUST, 0)):
		var dust := _dust_canvas(frame)
		entries.append([key_of(Kind.DUST, SIDE_RIGHT, frame, 0), dust, SAND_COLORS, _foot_pivot(dust)])
		entries.append([key_of(Kind.DUST, SIDE_LEFT, frame, 0), _mirror(dust), SAND_COLORS, _foot_pivot(dust)])
	# Shelf packing, one transparent gutter texel between cells.
	var places: Array[Vector2i] = []
	var cursor := Vector2i.ZERO
	var row := 0
	for entry: Array in entries:
		var canvas: GunArt.Canvas = entry[1]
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
		var canvas: GunArt.Canvas = entry[1]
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
	_atlas_image = image
	_atlas = ImageTexture.create_from_image(image)
	atlas_builds += 1


# ------------------------------------------------------------------ ground --

static func shadow_image() -> Image:
	# 4 x 2 cells: two fixed opacity steps (centre 1.0, rim 0.66 x colour alpha).
	var image := Image.create(SHADOW_CELLS.x, SHADOW_CELLS.y, false, Image.FORMAT_RGBA8)
	for y in range(SHADOW_CELLS.y):
		for x in range(SHADOW_CELLS.x):
			var nx := (float(x) + 0.5) / float(SHADOW_CELLS.x) * 2.0 - 1.0
			var ny := (float(y) + 0.5) / float(SHADOW_CELLS.y) * 2.0 - 1.0
			var distance := nx * nx + ny * ny
			var alpha := 0.5 if distance <= 0.6 else (0.33 if distance <= 1.0 else 0.0)
			image.set_pixel(x, y, Color(SHADOW_COLOR, alpha))
	return image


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
