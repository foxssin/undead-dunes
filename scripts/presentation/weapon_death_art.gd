extends RefCounted

# ---------------------------------------------------------------------------
# WeaponDeathArt: the original, code-generated pixel art of the Step 11
# weapon-dependent Walker deaths (docs/ARCHITECTURE.md "Weapon-dependent death
# presentation"). No PNG, no download, no package file: small palettes and
# hand-specified recipes rasterized ONCE per process into ONE shared,
# nearest-filtered atlas (the GunslingerPixelArt / ReaperPixelArt pattern).
# Presentation only: nothing here is read by contact, damage, death, rewards,
# timing, caps or audio. Names no autoload (tests may preload it freely).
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

const PIXEL_SIZE := 0.055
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

static var _atlas: ImageTexture = null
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
	atlas_texture()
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


# ---------------------------------------------------------------- drawing --

static func _shade(fraction: float) -> int:
	# Lit from the upper left: light band, body, dark band.
	if fraction < 0.28:
		return K_LIGHT
	if fraction > 0.74:
		return K_DARK
	return K_BODY


static func _stadium(canvas: GunArt.Canvas, cx: float, top: float, bottom: float, half_w: float, shear: float) -> void:
	# A capsule silhouette from row `top` to row `bottom` (inclusive), rows
	# shifted by `shear` texels at the top (a lean) and 0 at the bottom.
	var height := maxf(bottom + 1.0 - top, 1.0)
	for y in range(floori(top), floori(bottom) + 1):
		var yc := float(y) + 0.5
		var w := half_w
		if yc < top + half_w:
			var dy := top + half_w - yc
			w = sqrt(maxf(half_w * half_w - dy * dy, 0.0))
		elif yc > bottom + 1.0 - half_w:
			var dy := yc - (bottom + 1.0 - half_w)
			w = sqrt(maxf(half_w * half_w - dy * dy, 0.0))
		var shift := shear * (bottom + 1.0 - yc) / height
		var left := cx + shift - w
		var right := cx + shift + w
		for x in range(floori(left), ceili(right) + 1):
			var xc := float(x) + 0.5
			if xc < left or xc > right:
				continue
			canvas.put(Vector2i(x, y), _shade((xc - left) / maxf(right - left, 0.001)))


static func _blob(canvas: GunArt.Canvas, center: Vector2, rx: float, ry: float, shaded: bool = true,
		key: int = K_BODY) -> void:
	var span := ceili(maxf(rx, ry)) + 1
	for y in range(floori(center.y) - span, floori(center.y) + span + 1):
		for x in range(floori(center.x) - span, floori(center.x) + span + 1):
			var dx := (float(x) + 0.5 - center.x) / maxf(rx, 0.001)
			var dy := (float(y) + 0.5 - center.y) / maxf(ry, 0.001)
			if dx * dx + dy * dy <= 1.0:
				canvas.put(Vector2i(x, y), _shade((dx + 1.0) * 0.5) if shaded else key)


static func _cut_face(canvas: GunArt.Canvas, center: Vector2, rx: float, ry: float) -> void:
	# The pale flesh face of a cut / torn body edge with a bone fleck.
	_blob(canvas, center, rx, ry, false, K_CORE)
	canvas.put(Vector2i(floori(center.x), floori(center.y)), K_ACCENT)


static func _outline(canvas: GunArt.Canvas) -> void:
	# One outline texel around every painted shape (4-neighbourhood).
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


static func _mirror(canvas: GunArt.Canvas, swap_shading: bool) -> GunArt.Canvas:
	var result := GunArt.Canvas.new(canvas.width, canvas.height)
	for y in range(canvas.height):
		for x in range(canvas.width):
			result.keys[y * canvas.width + (canvas.width - 1 - x)] = canvas.keys[y * canvas.width + x]
	if not swap_shading:
		return result
	# A mirrored BODY keeps its light band on the left (same light direction).
	for index in range(result.keys.size()):
		if result.keys[index] == K_LIGHT:
			result.keys[index] = K_DARK
		elif result.keys[index] == K_DARK:
			result.keys[index] = K_LIGHT
	return result


static func _dither(canvas: GunArt.Canvas) -> GunArt.Canvas:
	# The FADE copy: a checkerboard of texels removed (crisp pixel fade).
	var result := GunArt.Canvas.new(canvas.width, canvas.height)
	for y in range(canvas.height):
		for x in range(canvas.width):
			if (x + y) % 2 == 1:
				result.keys[y * canvas.width + x] = canvas.keys[y * canvas.width + x]
	return result


static func _droplet(canvas: GunArt.Canvas, at: Vector2, toward: Vector2, key: int) -> void:
	# One drop: its head at `at`, a darker tail one texel back toward `toward`.
	var head := Vector2i(floori(at.x), floori(at.y))
	canvas.put(head, key)
	var back := (toward - at)
	if back.length() > 0.5:
		var tail := at + back.normalized()
		canvas.put(Vector2i(floori(tail.x), floori(tail.y)), K_DARK if key != K_DARK else K_OUTLINE)


# ------------------------------------------------------------- canvases --

static func _body_canvas(frame: int) -> GunArt.Canvas:
	# Pistol: the whole Walker recoiling and collapsing to SIDE_RIGHT.
	var canvas := GunArt.Canvas.new(BODY_CANVAS, BODY_CANVAS)
	match frame:
		0:
			_stadium(canvas, 13.0, 1.0, 25.0, 7.5, 2.0)
		1:
			_stadium(canvas, 13.5, 4.0, 25.0, 7.5, 5.5)
		2:
			_stadium(canvas, 14.0, 11.0, 25.0, 8.0, 6.5)
			_blob(canvas, Vector2(9.0, 23.0), 3.5, 2.5)
		_:
			_blob(canvas, Vector2(14.5, 22.5), 10.5, 3.4)
			_blob(canvas, Vector2(23.0, 21.5), 2.6, 2.2)
	_outline(canvas)
	return canvas


static func _stump_canvas(frame: int) -> GunArt.Canvas:
	# Shotgun: the BURSTING silhouette (cracked body, then a ragged stump).
	var canvas := GunArt.Canvas.new(BODY_CANVAS, BODY_CANVAS)
	match frame:
		0:
			_stadium(canvas, 13.0, 1.0, 25.0, 7.5, 1.0)
			# Torn flesh along the cracks (the holes are cut after the outline).
			for x in range(4, 24, 4):
				canvas.put(Vector2i(x, 11 + (x % 3)), K_CORE)
			for x in range(7, 21, 3):
				canvas.put(Vector2i(x + 1, 6), K_CORE)
			canvas.put(Vector2i(21, 6), K_CORE)
			canvas.put(Vector2i(22, 5), K_BODY)
			_outline(canvas)
			# Blown-out cracks: REAL transparent holes through the upper body
			# (cut after the outline pass, so they stay see-through).
			for x in range(4, 24):
				canvas.keys[(9 + (x % 3)) * canvas.width + x] = K_EMPTY
			for x in range(7, 21, 3):
				canvas.keys[4 * canvas.width + x] = K_EMPTY
				canvas.keys[5 * canvas.width + x] = K_EMPTY
			return canvas
		1:
			_stadium(canvas, 13.0, 12.0, 25.0, 7.5, 0.5)
			for x in range(6, 21):
				var ragged := 12 + ((x * 7) % 4)
				for y in range(12, ragged):
					canvas.keys[y * canvas.width + x] = K_EMPTY
				canvas.put(Vector2i(x, ragged), K_CORE)
			canvas.put(Vector2i(10, 13), K_ACCENT)
			canvas.put(Vector2i(16, 14), K_ACCENT)
		2:
			_stadium(canvas, 13.5, 16.0, 25.0, 8.0, 2.5)
			for x in range(6, 22):
				canvas.put(Vector2i(x, 16 + ((x * 5) % 2)), K_CORE)
			canvas.put(Vector2i(13, 17), K_ACCENT)
		_:
			_blob(canvas, Vector2(14.0, 23.0), 9.0, 2.8)
			for x in range(8, 20, 2):
				canvas.put(Vector2i(x, 21), K_CORE)
	_outline(canvas)
	return canvas


static func _top_canvas(frame: int) -> GunArt.Canvas:
	# Scythe: the UPPER half (cut face at its bottom) aligned, tilting,
	# falling and lying; the renderer slides it along the cut direction.
	var canvas := GunArt.Canvas.new(BODY_CANVAS, BODY_CANVAS)
	match frame:
		0:
			_stadium(canvas, 13.0, 1.0, 12.0, 7.5, 0.0)
			_cut_face(canvas, Vector2(13.5, 12.5), 6.5, 1.4)
		1:
			_stadium(canvas, 14.0, 3.0, 14.0, 7.5, 3.0)
			_cut_face(canvas, Vector2(14.5, 14.5), 6.0, 1.4)
		2:
			_stadium(canvas, 15.0, 9.0, 19.0, 7.0, 6.0)
			_cut_face(canvas, Vector2(15.0, 19.5), 5.5, 1.6)
		_:
			_blob(canvas, Vector2(16.0, 22.5), 9.0, 3.2)
			_cut_face(canvas, Vector2(7.5, 22.5), 1.5, 2.8)
	_outline(canvas)
	return canvas


static func _bottom_canvas(frame: int) -> GunArt.Canvas:
	# Scythe: the LOWER half (cut face on top) standing, buckling, slumped.
	var canvas := GunArt.Canvas.new(BODY_CANVAS, BODY_CANVAS)
	match frame:
		0:
			_stadium(canvas, 13.0, 13.0, 25.0, 7.5, 0.0)
			_cut_face(canvas, Vector2(13.5, 13.5), 6.5, 1.5)
		1:
			_stadium(canvas, 12.5, 16.0, 25.0, 7.8, -2.0)
			_cut_face(canvas, Vector2(11.5, 16.5), 6.0, 1.5)
		_:
			_blob(canvas, Vector2(12.5, 23.0), 8.5, 2.8)
			_cut_face(canvas, Vector2(12.5, 21.0), 5.0, 1.0)
	_outline(canvas)
	return canvas


static func _fragment_canvas(shape: int, frame: int) -> GunArt.Canvas:
	# Five small detached body pieces; frame 1 = settled (flattened, blood).
	var canvas := GunArt.Canvas.new(FRAGMENT_SIZE.x, FRAGMENT_SIZE.y)
	var settled := frame >= 1
	var squash := 0.6 if settled else 1.0
	var low := 2.0 if settled else 0.0
	match shape:
		FRAG_HEAD:
			_blob(canvas, Vector2(5.5, 5.0 + low), 3.0, 3.0 * squash)
			canvas.put(Vector2i(4, 4 + int(low)), K_CORE)
		FRAG_ARM:
			for index in range(6):
				var at := Vector2i(2 + index, 7 - index if not settled else 7)
				canvas.put(at, K_BODY if index % 2 == 0 else K_LIGHT)
				canvas.put(at + Vector2i(0, 1), K_DARK)
			canvas.put(Vector2i(8, 2 if not settled else 6), K_CORE)
		FRAG_TORSO:
			_blob(canvas, Vector2(5.5, 5.5 + low), 3.5, 2.6 * squash)
			canvas.put(Vector2i(5, 5 + int(low)), K_CORE)
			canvas.put(Vector2i(6, 5 + int(low)), K_ACCENT)
		FRAG_LEG:
			for index in range(6):
				var at := Vector2i(5 if not settled else 2 + index, 2 + index if not settled else 7)
				canvas.put(at, K_BODY)
				canvas.put(at + Vector2i(1, 0) if not settled else at + Vector2i(0, 1), K_DARK)
			canvas.put(Vector2i(5, 1) if not settled else Vector2i(8, 6), K_CORE)
		_:
			canvas.put(Vector2i(5, 5 + int(low)), K_CORE)
			canvas.put(Vector2i(4, 5 + int(low)), K_BODY)
			canvas.put(Vector2i(6, 6 + int(low)), K_DARK)
	if settled:
		# A small blood stain under the settled piece.
		for x in range(3, 8):
			if canvas.at(x, 9) == K_EMPTY:
				canvas.put(Vector2i(x, 9), K_DARK)
	_outline(canvas)
	return canvas


static func _octant_vector(octant: int) -> Vector2:
	# Screen octant (0 = right, 2 = up, counter-clockwise; texel y points down).
	var angle := float(octant) * PI * 0.25
	return Vector2(cos(angle), -sin(angle))


static func _burst_canvas(size_value: Vector2i, recipe: Array, octant: int, frame: int) -> GunArt.Canvas:
	# A DIRECTED blood spray: droplets along the octant's screen direction.
	var canvas := GunArt.Canvas.new(size_value.x, size_value.y)
	var center := Vector2(float(size_value.x) * 0.5, float(size_value.y) * 0.5)
	var forward := _octant_vector(octant)
	var side := Vector2(-forward.y, forward.x)
	var drops: Array = recipe[clampi(frame, 0, recipe.size() - 1)]
	for entry: Array in drops:
		var at := center + forward * float(entry[0]) + side * float(entry[1])
		_droplet(canvas, at, center, int(entry[2]))
	if frame == 0:
		canvas.put(Vector2i(floori(center.x), floori(center.y)), K_CORE)
	_outline(canvas)
	return canvas


static func _drop_canvas(frame: int) -> GunArt.Canvas:
	var canvas := GunArt.Canvas.new(DROP_SIZE.x, DROP_SIZE.y)
	if frame == 0:
		canvas.put(Vector2i(2, 1), K_LIGHT)
		canvas.put(Vector2i(2, 2), K_BODY)
		canvas.put(Vector2i(2, 3), K_DARK)
	else:
		canvas.put(Vector2i(1, 4), K_DARK)
		canvas.put(Vector2i(2, 4), K_BODY)
		canvas.put(Vector2i(3, 4), K_DARK)
		canvas.put(Vector2i(2, 3), K_DARK)
	_outline(canvas)
	return canvas


static func _slash_canvas(frame: int) -> GunArt.Canvas:
	# The scythe's cut: a long, slightly rising steel line through the body.
	var canvas := GunArt.Canvas.new(SLASH_SIZE.x, SLASH_SIZE.y)
	var from := Vector2(2.0, 8.5)
	var to := Vector2(30.0, 4.5)
	var steps := 56
	for index in range(steps + 1):
		var t := float(index) / float(steps)
		if frame == 1 and (t < 0.12 or t > 0.9):
			continue
		if frame == 2 and (t < 0.35 or t > 0.7):
			continue
		var at := from.lerp(to, t)
		var cell_at := Vector2i(floori(at.x), floori(at.y))
		canvas.put(cell_at, K_CORE if frame == 0 else K_LIGHT)
		if frame < 2:
			canvas.put(cell_at + Vector2i(0, 1), K_LIGHT if frame == 0 else K_BODY)
	if frame == 0:
		canvas.put(Vector2i(16, 8), K_ACCENT)
		canvas.put(Vector2i(20, 7), K_ACCENT)
	_outline(canvas)
	return canvas


static func _arc_canvas(frame: int) -> GunArt.Canvas:
	# Blood thrown off the cut in an arc over the slash line.
	var canvas := GunArt.Canvas.new(ARC_SIZE.x, ARC_SIZE.y)
	var center := Vector2(15.5, 12.0)
	var count := 11
	for index in range(count):
		var t := float(index) / float(count - 1)
		var angle := PI * (0.08 + 0.84 * t)
		var lift := 9.0 if frame == 0 else 10.0
		var at := center + Vector2(cos(angle) * 13.0, -sin(angle) * lift)
		if frame == 1:
			at += Vector2(0.0, 2.0 + 2.0 * (1.0 - absf(t - 0.5) * 2.0))
		elif frame >= 2:
			if index % 2 == 1:
				continue
			at += Vector2(0.0, 5.0 + 1.5 * float(index % 3))
		var key := K_LIGHT if frame == 0 and index % 3 == 0 else (K_BODY if frame < 2 else K_DARK)
		_droplet(canvas, at, at + Vector2(-cos(angle), sin(angle)) * 2.0, key)
	_outline(canvas)
	return canvas


static func _pool_canvas(variant: int, frame: int) -> GunArt.Canvas:
	# A flat ground pool spreading along +x (the hit direction on the ground).
	var size_value := POOL_WIDE_SIZE if variant == POOL_WIDE else POOL_SMALL_SIZE
	var canvas := GunArt.Canvas.new(size_value.x, size_value.y)
	var center := Vector2(float(size_value.x) * 0.5, float(size_value.y) * 0.5)
	var wide := variant == POOL_WIDE
	var radii: Array = [[5.0, 3.0], [9.0, 5.5], [12.5, 7.0]] if wide else [[3.0, 2.5], [5.5, 4.0], [7.5, 5.5]]
	var radius: Array = radii[clampi(frame, 0, 2)]
	var rx := float(radius[0])
	var ry := float(radius[1])
	var shift := Vector2(rx * 0.15, 0.0)
	for y in range(size_value.y):
		for x in range(size_value.x):
			var dx := (float(x) + 0.5 - center.x - shift.x) / rx
			var dy := (float(y) + 0.5 - center.y) / ry
			var d := dx * dx + dy * dy
			if d <= 1.0:
				canvas.put(Vector2i(x, y), K_DARK if d > 0.6 else K_BODY)
	if frame >= 1:
		canvas.put(Vector2i(floori(center.x) - 1, floori(center.y) - 1), K_LIGHT)
	if frame >= 2:
		canvas.put(Vector2i(floori(center.x + rx * 0.4), floori(center.y)), K_LIGHT)
		# Satellite drops thrown further along the hit direction.
		for entry: Vector2 in [Vector2(rx + 1.2, -2.0), Vector2(rx + 2.0, 1.5), Vector2(rx * 0.6, -ry - 0.6)]:
			var at := center + shift + entry
			canvas.put(Vector2i(floori(at.x), floori(at.y)), K_DARK)
	_outline(canvas)
	return canvas


static func _streak_canvas(variant: int, frame: int) -> GunArt.Canvas:
	# SPATTER: elongated drops along +x; CUT: a line of blood along +x.
	var canvas := GunArt.Canvas.new(STREAK_SIZE.x, STREAK_SIZE.y)
	var fresh := frame == 0
	if variant == STREAK_CUT:
		for x in range(3, 32):
			var y := 4 + (1 if x % 7 == 0 else 0)
			canvas.put(Vector2i(x, y), K_BODY if fresh else K_DARK)
			if x % 5 == 2:
				canvas.put(Vector2i(x, y + (1 if x % 2 == 0 else -1)), K_DARK)
		if fresh:
			canvas.put(Vector2i(17, 4), K_LIGHT)
	else:
		for start in [2, 9, 17, 26]:
			var length := 4 if start < 20 else 3
			for x in range(start, start + length):
				canvas.put(Vector2i(x, 4 + (start % 3) - 1), K_BODY if fresh and x == start else K_DARK)
		if fresh:
			canvas.put(Vector2i(3, 4), K_LIGHT)
	_outline(canvas)
	return canvas


static func _center_pivot(canvas: GunArt.Canvas) -> Vector2:
	return Vector2(float(canvas.width) * 0.5, float(canvas.height) * 0.5)


static func _add(entries: Array, kind: int, variant: int, frame: int, canvas: GunArt.Canvas) -> void:
	# A base cell and, for settling kinds, its dithered FADE copy.
	entries.append([key_of(kind, variant, frame), canvas, colors_for(kind), _center_pivot(canvas)])
	if has_fade(kind):
		entries.append([key_of(kind, variant | FADE, frame), _dither(canvas), colors_for(kind), _center_pivot(canvas)])


static func _add_sided(entries: Array, kind: int, frame: int, canvas: GunArt.Canvas) -> void:
	_add(entries, kind, SIDE_RIGHT, frame, canvas)
	_add(entries, kind, SIDE_LEFT, frame, _mirror(canvas, is_body(kind)))


static func _build_atlas() -> void:
	# [key, Canvas, colours, pivot]
	var entries: Array = []
	for frame in range(frame_count(Kind.BODY)):
		_add_sided(entries, Kind.BODY, frame, _body_canvas(frame))
	for frame in range(frame_count(Kind.STUMP)):
		_add_sided(entries, Kind.STUMP, frame, _stump_canvas(frame))
	for frame in range(frame_count(Kind.TOP_HALF)):
		_add_sided(entries, Kind.TOP_HALF, frame, _top_canvas(frame))
	for frame in range(frame_count(Kind.BOTTOM_HALF)):
		_add_sided(entries, Kind.BOTTOM_HALF, frame, _bottom_canvas(frame))
	for shape in range(FRAGMENT_SHAPES):
		for frame in range(frame_count(Kind.FRAGMENT)):
			_add(entries, Kind.FRAGMENT, shape, frame, _fragment_canvas(shape, frame))
	for octant in range(8):
		for frame in range(frame_count(Kind.BURST_SMALL)):
			_add(entries, Kind.BURST_SMALL, octant, frame, _burst_canvas(BURST_SMALL_SIZE, SMALL_SPRAY, octant, frame))
		for frame in range(frame_count(Kind.BURST_WIDE)):
			_add(entries, Kind.BURST_WIDE, octant, frame, _burst_canvas(BURST_WIDE_SIZE, WIDE_SPRAY, octant, frame))
	for frame in range(frame_count(Kind.DROP)):
		_add(entries, Kind.DROP, 0, frame, _drop_canvas(frame))
	for frame in range(frame_count(Kind.SLASH)):
		_add_sided(entries, Kind.SLASH, frame, _slash_canvas(frame))
	for frame in range(frame_count(Kind.ARC)):
		_add_sided(entries, Kind.ARC, frame, _arc_canvas(frame))
	for variant in [POOL_SMALL, POOL_WIDE]:
		for frame in range(frame_count(Kind.POOL)):
			_add(entries, Kind.POOL, variant, frame, _pool_canvas(variant, frame))
	for variant in [STREAK_SPATTER, STREAK_CUT]:
		for frame in range(frame_count(Kind.STREAK)):
			_add(entries, Kind.STREAK, variant, frame, _streak_canvas(variant, frame))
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
