extends RefCounted

# ---------------------------------------------------------------------------
# UltimatePixelArt: the original, code-generated pixel art of the six
# Ultimates (Ultimate pixel effects). No PNG, no package file: six small stepped palettes and
# hand-specified recipes (CureArt / GunslingerPixelArt pattern), rasterized
# ONCE per process into ONE shared, nearest-filtered atlas. Presentation only:
# nothing here is read by contact, damage, timing, caps or audio. Names no
# autoload (tests may preload it freely).
#
# TWO WAYS A CELL IS SHOWN (both through UltimatePixelFx's ONE MultiMesh and
# GunslingerPixelArt's CPU-driven atlas shader: alpha 0 / 1, alpha scissor,
# depth written, no TIME)
#   UPRIGHT  a camera-facing quad, 0.055 m per texel like the drops, pivot on
#            the gameplay point (centre or foot)
#   FLAT     a quad lying in the horizontal plane, its texel +x axis laid
#            along a WORLD direction (the real shot / dash / tangent). Flat
#            cells are drawn facing east; only their placement rotates, the
#            texel size never changes. HAIRLINE cells (TRACER, RIM, GUARD) are
#            one solid texel row and may be stretched along their length (a
#            solid row has no texel pattern that could smear).
#
# CELLS (variant / frames)
#   SUN LANCE     LANCE 2 frames (ivory core, gold body, pointed head),
#                 LANCE_TRAIL 2 (the detached short light trail), SUN_MUZZLE 3
#                 (a flat fan flash, pivot = barrel tip), SPARK variant 0 (3)
#   GRAVITY CORE  CORE 4 frames (near-black 20 x 20 disc, stepped violet rim),
#                 MOTE 3 sizes, STREAK 2 (kinked suction streak), RIM 2
#                 (hairline dash of the true radius outline)
#   CROSSFIRE     TRACER 3 colour steps (ivory -> gold -> amber hairline),
#                 SPARK variant 1 (a four-point glint, 3 frames)
#   DRAGON BREATH DRAGON_FLASH 3 (white-hot wedge -> gold spark fan -> embers;
#                 flat, pivot = barrel tip), EMBER 2, SMOKE 3, FLAME variant
#                 PRIMARY (8 x 12) / INHERITED (6 x 9) x 4 frames, BURST 4
#   TITAN SCYTHE  CRESCENT 2 frames (the giant spectral blade with the violet
#                 EYE, stepped white / lavender / violet interior, jagged cyan
#                 edge), ECHO 2 variants (hollow stepped afterimages), ARC 3
#                 (a jagged cut dash laid along the real swing arc)
#   LAST HARVEST  RIBBON 4 widths x 3 stages (black / plum body, lavender and
#                 white-cyan edge; fresh -> notched -> dissolving), GUARD 2
#                 (hairline dash of the tight protective rim)
#
# CRESCENT MESHES: the blade and its echoes are standalone flat quads whose
# UVs select their atlas cell (crescent_mesh), sharing ONE alpha-scissor
# material; texel (x, y) maps to local (x - pivot.x, 0, y - pivot.y) x 0.055 m
# with the pivot on the scythe's shaft tip.
#
# CACHES: 1 atlas, 1 shader material, 1 unit quad, 1 crescent material and at
# most 4 crescent meshes, 1 silhouette material. Nothing per hit or per frame.
# ---------------------------------------------------------------------------

const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")

#
# PLAYTEST REFINEMENT CELLS (appended last; every earlier cell keeps its image and rect)
#   DRAGON BREATH DRAGON_SHOT 2 frames (a slim white-hot / gold / orange
#                 incendiary projectile with detached spark specks; flat, pivot
#                 = the head tip), FAN_SPARK 3 (a short gold spark streak of the
#                 muzzle fan -> orange -> ember dot; flat, centre pivot)
#   TITAN SCYTHE  SWEEP 2 variants (outer white / lavender band, inner lavender
#                 / violet band) x 3 frames: one stepped stroke tile of the swept
#                 band, laid tangentially along the real swing (flat, centre)
#   DRAGON BREATH BLAZE 6 variants (3 sizes x PRIMARY orange / INHERITED paler
#                 gold; blaze_variant()) x 4 frames: one multi-lobed fire tongue
#                 of the ENGULFING body fire (upright, foot pivot). Sizes
#                 (visible texels): S 7 x 10, M 9 x 15, L 13 x 24 (BLAZE_SIZES).
enum Kind { LANCE, LANCE_TRAIL, SUN_MUZZLE, SPARK, CORE, MOTE, STREAK, RIM, TRACER, DRAGON_FLASH, EMBER, SMOKE, FLAME,
	BURST, CRESCENT, ECHO, ARC, RIBBON, GUARD, DRAGON_SHOT, FAN_SPARK, SWEEP, BLAZE }

const PIXEL_SIZE := 0.055
const ATLAS_WIDTH := 256
const GUTTER := 1
const FPS := 12.0
const SLOW_FPS := 8.0

const SPARK_SUN := 0
const SPARK_CROSS := 1
const FLAME_PRIMARY := 0
const FLAME_INHERITED := 1
# BLAZE tongue sizes (visible texels, outline excluded): small, medium, large.
const BLAZE_SIZES: Array[Vector2i] = [Vector2i(7, 10), Vector2i(9, 15), Vector2i(13, 24)]
const BLAZE_INHERITED := 3
const RIBBON_WIDTHS := 4
const RIBBON_STAGES := 3
const RIBBON_LENGTH := 16

const K_EMPTY := 0
const K_OUTLINE := 1

const CLEAR := Color(0.0, 0.0, 0.0, 0.0)
# 1 outline, 2 deep gold, 3 gold, 4 pale gold, 5 ivory, 6 white.
const SUN_COLORS := [CLEAR, Color(0.36, 0.20, 0.03), Color(0.85, 0.55, 0.10), Color(1.0, 0.78, 0.22),
	Color(1.0, 0.92, 0.55), Color(1.0, 0.99, 0.88), Color(1.0, 1.0, 1.0)]
# 1 outline, 2 near-black, 3 deep violet, 4 violet, 5 lilac, 6 dust.
const GRAVITY_COLORS := [CLEAR, Color(0.12, 0.04, 0.20), Color(0.05, 0.02, 0.08), Color(0.30, 0.10, 0.48),
	Color(0.58, 0.26, 0.86), Color(0.80, 0.56, 1.0), Color(0.42, 0.30, 0.36)]
# 1 outline, 2 amber, 3 gold, 4 ivory, 5 white.
const CROSS_COLORS := [CLEAR, Color(0.40, 0.24, 0.04), Color(0.80, 0.50, 0.10), Color(1.0, 0.80, 0.25),
	Color(1.0, 0.97, 0.82), Color(1.0, 1.0, 1.0)]
# 1 outline, 2 dark ember, 3 orange, 4 gold, 5 white-hot, 6 smoke, 7 dark smoke.
const DRAGON_COLORS := [CLEAR, Color(0.26, 0.07, 0.03), Color(0.70, 0.20, 0.05), Color(1.0, 0.45, 0.08),
	Color(1.0, 0.78, 0.22), Color(1.0, 0.97, 0.82), Color(0.40, 0.36, 0.33), Color(0.26, 0.23, 0.22)]
# 1 outline, 2 violet, 3 lavender, 4 white, 5 cyan, 6 deep violet.
const TITAN_COLORS := [CLEAR, Color(0.14, 0.05, 0.24), Color(0.50, 0.24, 0.82), Color(0.76, 0.62, 1.0),
	Color(0.97, 0.95, 1.0), Color(0.55, 0.95, 1.0), Color(0.30, 0.12, 0.52)]
# 1 black-plum outline, 2 plum, 3 violet, 4 lavender, 5 white-cyan.
const HARVEST_COLORS := [CLEAR, Color(0.07, 0.03, 0.10), Color(0.22, 0.08, 0.28), Color(0.45, 0.22, 0.70),
	Color(0.74, 0.60, 0.98), Color(0.82, 0.98, 1.0)]
const SILHOUETTE_STEPS: Array[Color] = [Color(0.74, 0.60, 0.98), Color(0.45, 0.22, 0.70), Color(0.22, 0.08, 0.28)]

# Titan crescent canvas: the shaft tip (pivot) and the blade arc around
# CRESCENT_CENTRE (texels; see CRESCENT MESHES).
const CRESCENT_SIZE := Vector2i(56, 46)
const CRESCENT_PIVOT := Vector2(9.0, 18.0)
const CRESCENT_CENTRE := Vector2(9.0, 46.0)
const CRESCENT_RADIUS := 42.0
const CRESCENT_ROOT_WIDTH := 17.0
const CRESCENT_FROM := -0.15
const CRESCENT_TO := 1.45
const EYE_T := 0.34
const EYE_OUTER := 5.2
const EYE_RING_OUTER := 4.4
const EYE_RING_INNER := 2.9
const EYE_PUPIL := 1.6
# Titan SWEEP tile rows (TITAN_COLORS keys, top -> bottom).
const SWEEP_OUTER_KEYS: Array[int] = [4, 3, 3, 2]
const SWEEP_INNER_KEYS: Array[int] = [3, 2, 2, 6]

static var _atlas: ImageTexture = null
static var _atlas_image: Image = null
# key -> [Rect2i atlas rect, Vector2 pivot (texels), Rect2 uv rect]
static var _cells: Dictionary = {}
static var _material: ShaderMaterial = null
static var _quad: QuadMesh = null
static var _crescent_material: StandardMaterial3D = null
static var _crescent_meshes: Dictionary = {}
static var _silhouette_materials: Array[StandardMaterial3D] = []
# Diagnostics (tests / probes only; never read by gameplay).
static var atlas_builds: int = 0


# ------------------------------------------------------------------- atlas --

static func key_of(kind: int, variant: int, frame: int) -> int:
	return (kind * 8 + variant) * 8 + frame


static func is_flat(kind: int) -> bool:
	match kind:
		Kind.LANCE, Kind.LANCE_TRAIL, Kind.SUN_MUZZLE, Kind.STREAK, Kind.RIM, Kind.TRACER, Kind.DRAGON_FLASH, \
				Kind.CRESCENT, Kind.ECHO, Kind.ARC, Kind.RIBBON, Kind.GUARD, Kind.DRAGON_SHOT, Kind.FAN_SPARK, Kind.SWEEP:
			return true
	return false


static func is_hairline(kind: int) -> bool:
	return kind == Kind.TRACER or kind == Kind.RIM or kind == Kind.GUARD


static func is_foot_pivot(kind: int) -> bool:
	return kind == Kind.SMOKE or kind == Kind.FLAME or kind == Kind.BLAZE


static func blaze_variant(size_class: int, inherited: bool) -> int:
	# The BLAZE variant of a tongue size class (0 S, 1 M, 2 L) and burn tone.
	return clampi(size_class, 0, BLAZE_SIZES.size() - 1) + (BLAZE_INHERITED if inherited else 0)


static func blaze_height(size_class: int) -> float:
	# Metres from a BLAZE tongue's foot to its top (outline included).
	return float(BLAZE_SIZES[clampi(size_class, 0, BLAZE_SIZES.size() - 1)].y + 2) * PIXEL_SIZE


static func blaze_width(size_class: int) -> float:
	# Metres across a BLAZE tongue's cell (outline included).
	return float(BLAZE_SIZES[clampi(size_class, 0, BLAZE_SIZES.size() - 1)].x + 2) * PIXEL_SIZE


static func is_tip_pivot(kind: int) -> bool:
	# Flat cells whose pivot is the west edge's middle (the barrel tip).
	return kind == Kind.SUN_MUZZLE or kind == Kind.DRAGON_FLASH


static func variant_count(kind: int) -> int:
	match kind:
		Kind.SPARK, Kind.FLAME, Kind.ECHO, Kind.RIM, Kind.GUARD, Kind.SWEEP:
			return 2
		Kind.MOTE:
			return 3
		Kind.RIBBON:
			return RIBBON_WIDTHS
		Kind.BLAZE:
			return BLAZE_SIZES.size() * 2
	return 1


static func frame_count(kind: int) -> int:
	match kind:
		Kind.LANCE, Kind.LANCE_TRAIL, Kind.STREAK, Kind.EMBER, Kind.CRESCENT, Kind.DRAGON_SHOT:
			return 2
		Kind.SUN_MUZZLE, Kind.SPARK, Kind.TRACER, Kind.DRAGON_FLASH, Kind.SMOKE, Kind.ARC, Kind.FAN_SPARK, Kind.SWEEP:
			return 3
		Kind.CORE, Kind.FLAME, Kind.BURST, Kind.BLAZE:
			return 4
		Kind.RIBBON:
			return RIBBON_STAGES
	return 1


static func colors_for(kind: int) -> Array:
	match kind:
		Kind.LANCE, Kind.LANCE_TRAIL, Kind.SUN_MUZZLE:
			return SUN_COLORS
		Kind.CORE, Kind.MOTE, Kind.STREAK, Kind.RIM:
			return GRAVITY_COLORS
		Kind.TRACER:
			return CROSS_COLORS
		Kind.DRAGON_FLASH, Kind.EMBER, Kind.SMOKE, Kind.FLAME, Kind.BURST, Kind.DRAGON_SHOT, Kind.FAN_SPARK, Kind.BLAZE:
			return DRAGON_COLORS
		Kind.CRESCENT, Kind.ECHO, Kind.ARC, Kind.SWEEP:
			return TITAN_COLORS
		Kind.RIBBON, Kind.GUARD:
			return HARVEST_COLORS
	return SUN_COLORS


static func spark_colors(variant: int) -> Array:
	return CROSS_COLORS if variant == SPARK_CROSS else SUN_COLORS


static func transient_seconds(kind: int) -> float:
	# The whole life of a one-shot flipbook (frame_count frames of equal length).
	match kind:
		Kind.SUN_MUZZLE, Kind.SPARK:
			return float(frame_count(kind)) / 24.0
		Kind.SMOKE:
			return float(frame_count(kind)) / SLOW_FPS
		Kind.FAN_SPARK:
			return float(frame_count(kind)) / 16.0
		Kind.SWEEP:
			# 0.3 s: the band trails the blade through the whole real swing.
			return float(frame_count(kind)) / 10.0
	return float(frame_count(kind)) / FPS


static func head_reach(kind: int, variant: int = 0) -> float:
	# Metres of a HEAD-pivot flat cell drawn BEHIND its pivot when uncropped
	# (UltimatePixelFx.live_head): pivot.x texels x PIXEL_SIZE.
	var entry := cell(kind, variant, 0)
	return (entry[1] as Vector2).x * PIXEL_SIZE if entry.size() >= 3 else 0.0


static func frame_at(kind: int, age: float) -> int:
	# The frame of a one-shot flipbook at `age`; -1 once it has ended. A pure
	# function of the age: a long step shows a later frame or none.
	var total := transient_seconds(kind)
	if age < 0.0 or age >= total or total <= 0.0:
		return -1
	return clampi(floori(age / total * float(frame_count(kind))), 0, frame_count(kind) - 1)


static func loop_frame(kind: int, clock: float, fps: float = FPS) -> int:
	# The frame of a looping cell on an owned effect clock (stepped, never TIME).
	return posmod(floori(maxf(clock, 0.0) * fps), frame_count(kind))


static func atlas_texture() -> Texture2D:
	if _atlas == null:
		_build_atlas()
	return _atlas


static func atlas_image() -> Image:
	atlas_texture()
	return _atlas_image


static func prewarm() -> void:
	atlas_texture()
	upright_quad()
	crescent_material()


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
	var rect: Rect2i = entry[0]
	return atlas_image().get_region(rect)


static func cell_count() -> int:
	atlas_texture()
	return _cells.size()


static func cell_keys() -> Array:
	atlas_texture()
	return _cells.keys()


static func decode_key(key: int) -> Vector3i:
	# (kind, variant, frame) of a cell key.
	return Vector3i(key >> 6, (key >> 3) & 7, key & 7)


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


static func crescent_material() -> StandardMaterial3D:
	if _crescent_material == null:
		_crescent_material = StandardMaterial3D.new()
		_crescent_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_crescent_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		_crescent_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_crescent_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		_crescent_material.alpha_scissor_threshold = 0.5
		_crescent_material.albedo_texture = atlas_texture()
	return _crescent_material


static func crescent_mesh(kind: int, variant: int, frame: int) -> ArrayMesh:
	# A flat quad in the local XZ plane (see CRESCENT MESHES), UVs = the cell.
	var key := key_of(kind, variant, frame)
	var cached: Variant = _crescent_meshes.get(key)
	if cached is ArrayMesh:
		return cached as ArrayMesh
	var entry := cell(kind, variant, frame)
	if entry.size() < 3:
		return null
	var rect: Rect2i = entry[0]
	var uv: Rect2 = entry[2]
	var low := (Vector2.ZERO - CRESCENT_PIVOT) * PIXEL_SIZE
	var high := (Vector2(rect.size) - CRESCENT_PIVOT) * PIXEL_SIZE
	var corners := PackedVector3Array([Vector3(low.x, 0.0, low.y), Vector3(high.x, 0.0, low.y), Vector3(high.x, 0.0, high.y),
		Vector3(low.x, 0.0, high.y)])
	var uvs := PackedVector2Array([uv.position, Vector2(uv.end.x, uv.position.y), uv.end, Vector2(uv.position.x, uv.end.y)])
	var vertices := PackedVector3Array()
	var coords := PackedVector2Array()
	var normals := PackedVector3Array()
	for index: int in [0, 1, 2, 0, 2, 3]:
		vertices.append(corners[index])
		coords.append(uvs[index])
		normals.append(Vector3.UP)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = coords
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, crescent_material())
	_crescent_meshes[key] = mesh
	return mesh


static func crescent_mesh_count() -> int:
	return _crescent_meshes.size()


static func crescent_extent() -> float:
	# The farthest blade texel from the pivot (metres): the drawn blade length.
	var far := 0.0
	for corner: Vector2 in [Vector2.ZERO, Vector2(CRESCENT_SIZE.x, 0.0), Vector2(CRESCENT_SIZE), Vector2(0.0, CRESCENT_SIZE.y)]:
		far = maxf(far, (corner - CRESCENT_PIVOT).length())
	return far * PIXEL_SIZE


static func silhouette_material(step: int) -> StandardMaterial3D:
	# Last Harvest afterimages: three flat stepped tones (newest -> oldest).
	if _silhouette_materials.is_empty():
		for tone in SILHOUETTE_STEPS:
			var material := StandardMaterial3D.new()
			material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			material.albedo_color = tone
			_silhouette_materials.append(material)
	return _silhouette_materials[clampi(step, 0, _silhouette_materials.size() - 1)]


# ------------------------------------------------------------- canvases --

static func _raw(canvas: GunArt.Canvas, x: int, y: int, key: int) -> void:
	# A texel anywhere on the canvas (hairlines and tiling ribbons reach the
	# border; Canvas.put keeps it free for the outline pass).
	if x >= 0 and y >= 0 and x < canvas.width and y < canvas.height:
		canvas.keys[y * canvas.width + x] = key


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


static func _disc(canvas: GunArt.Canvas, center: Vector2, radius: float, key: int) -> void:
	var reach := ceili(radius) + 1
	for y in range(floori(center.y) - reach, floori(center.y) + reach + 1):
		for x in range(floori(center.x) - reach, floori(center.x) + reach + 1):
			var dx := float(x) + 0.5 - center.x
			var dy := float(y) + 0.5 - center.y
			if dx * dx + dy * dy <= radius * radius:
				canvas.put(Vector2i(x, y), key)


static func _hash(x: int, y: int, salt: int) -> int:
	var value := (x * 73856093) ^ (y * 19349663) ^ (salt * 83492791)
	value = (value ^ (value >> 13)) * 1274126177
	return (value ^ (value >> 16)) & 0x7fffffff


static func _lance_canvas(frame: int) -> GunArt.Canvas:
	# 26 x 5 visible texels: a pointed ivory core in a gold body, tail to the west.
	var canvas := GunArt.Canvas.new(28, 7)
	for x in range(6, 24):
		canvas.put(Vector2i(x, 2), 3)
		canvas.put(Vector2i(x, 4), 3)
	for x in range(3 + frame, 8):
		canvas.put(Vector2i(x, 3), 2 if x < 6 else 3)
	for x in range(8, 25):
		canvas.put(Vector2i(x, 3), 5)
	canvas.put(Vector2i(24, 2), 4)
	canvas.put(Vector2i(24, 4), 4)
	canvas.put(Vector2i(25, 3), 6)
	canvas.put(Vector2i(26, 3), 4)
	canvas.put(Vector2i(16 if frame == 0 else 12, 3), 6)
	_outline(canvas)
	return canvas


static func _trail_canvas(frame: int) -> GunArt.Canvas:
	var canvas := GunArt.Canvas.new(12, 5)
	for x in range(1 + frame, 4 + frame):
		canvas.put(Vector2i(x, 2), 2)
	for x in range(6 + frame, 10):
		canvas.put(Vector2i(x, 2), 3)
	_outline(canvas)
	return canvas


static func _fan_point(pivot: Vector2, degrees: float, distance: float) -> Vector2i:
	var angle := deg_to_rad(degrees)
	return Vector2i(floori(pivot.x + cos(angle) * distance), floori(pivot.y + sin(angle) * distance))


static func _sun_muzzle_canvas(frame: int) -> GunArt.Canvas:
	# A flat fan flash, barrel tip on the west edge's middle.
	var canvas := GunArt.Canvas.new(15, 13)
	var pivot := Vector2(2.5, 6.5)
	match frame:
		0:
			for degrees: float in [-40.0, -20.0, 0.0, 20.0, 40.0]:
				for step in range(2, 9 if is_zero_approx(degrees) else 6):
					canvas.put(_fan_point(pivot, degrees, float(step)), 5 if step < 5 else 4)
			_disc(canvas, pivot + Vector2(0.5, 0.0), 2.2, 6)
		1:
			for degrees: float in [-40.0, -20.0, 0.0, 20.0, 40.0]:
				for step in range(5, 11 if is_zero_approx(degrees) else 8):
					canvas.put(_fan_point(pivot, degrees, float(step)), 3 if step < 8 else 2)
		_:
			for degrees: float in [-30.0, 0.0, 30.0]:
				canvas.put(_fan_point(pivot, degrees, 9.0), 2)
	_outline(canvas)
	return canvas


static func _spark_canvas(variant: int, frame: int) -> GunArt.Canvas:
	# Centre pivot. SUN: a compact gold star; CROSS: a thin four-point glint.
	var canvas := GunArt.Canvas.new(11, 11)
	var c := Vector2i(5, 5)
	var long_reach := 4 if variant == SPARK_CROSS else 3
	match frame:
		0:
			for offset in GunArt.NEIGHBOURS:
				for step in range(1, long_reach + 1):
					canvas.put(c + offset * step, 5 if variant == SPARK_CROSS else 4)
			if variant == SPARK_SUN:
				for diagonal: Vector2i in [Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]:
					canvas.put(c + diagonal, 3)
			canvas.put(c, 5 if variant == SPARK_CROSS else 6)
		1:
			for offset in GunArt.NEIGHBOURS:
				for step in range(2, long_reach + 1):
					canvas.put(c + offset * step, 3)
			canvas.put(c, 4)
		_:
			for offset in GunArt.NEIGHBOURS:
				canvas.put(c + offset * long_reach, 2)
	_outline(canvas)
	return canvas


static func _core_canvas(frame: int) -> GunArt.Canvas:
	# A near-black 20 x 20 disc whose violet rim steps around in 16 sectors.
	var canvas := GunArt.Canvas.new(24, 24)
	var c := Vector2(12.0, 12.0)
	for y in range(1, 23):
		for x in range(1, 23):
			var dx := float(x) + 0.5 - c.x
			var dy := float(y) + 0.5 - c.y
			var distance := sqrt(dx * dx + dy * dy)
			var sector := posmod(floori((atan2(dy, dx) + PI) / TAU * 16.0) + frame * 3, 16)
			var flare := 1.0 if sector % 4 == 0 else (0.0 if sector % 2 == 0 else -0.6)
			if distance <= 7.6:
				canvas.put(Vector2i(x, y), 2)
			elif distance <= 9.0 + flare:
				canvas.put(Vector2i(x, y), 5 if sector % 4 == 0 else (4 if sector % 2 == 0 else 3))
	# A stepped inner glint (two texels, wandering with the rim).
	var glint := Vector2i(8 + (frame % 2), 8 + (frame >> 1))
	canvas.put(glint, 3)
	canvas.put(glint + Vector2i(1, 0), 3)
	_outline(canvas)
	return canvas


static func _mote_canvas(variant: int) -> GunArt.Canvas:
	match variant:
		0:
			var dot := GunArt.Canvas.new(3, 3)
			dot.put(Vector2i(1, 1), 6)
			_outline(dot)
			return dot
		1:
			var grain := GunArt.Canvas.new(4, 4)
			for point: Vector2i in [Vector2i(1, 1), Vector2i(2, 1), Vector2i(1, 2), Vector2i(2, 2)]:
				grain.put(point, 3 if point.x == 1 else 4)
			_outline(grain)
			return grain
	var clump := GunArt.Canvas.new(5, 5)
	for offset in GunArt.NEIGHBOURS:
		clump.put(Vector2i(2, 2) + offset, 4)
	clump.put(Vector2i(2, 2), 5)
	_outline(clump)
	return clump


static func _streak_canvas(frame: int) -> GunArt.Canvas:
	# A kinked suction streak (never an arrow): the tail one row lower.
	var canvas := GunArt.Canvas.new(11, 5)
	for x in range(1, 4):
		canvas.put(Vector2i(x, 3), 3)
	for x in range(4, 9 - frame):
		canvas.put(Vector2i(x, 2), 4)
	canvas.put(Vector2i(9 - frame, 2 - frame), 5)
	_outline(canvas)
	return canvas


static func _hairline_canvas(key: int, length: int) -> GunArt.Canvas:
	# One solid texel row (no outline: a hairline stays one texel thin).
	var canvas := GunArt.Canvas.new(length, 3)
	for x in range(length):
		_raw(canvas, x, 1, key)
	return canvas


static func _dragon_flash_canvas(frame: int) -> GunArt.Canvas:
	# Flat, barrel tip on the west edge's middle.
	var canvas := GunArt.Canvas.new(30, 23)
	var pivot := Vector2(2.5, 11.5)
	match frame:
		0:
			# A broad white-hot wedge.
			for y in range(1, 22):
				for x in range(1, 29):
					var dx := float(x) + 0.5 - pivot.x
					var dy := float(y) + 0.5 - pivot.y
					var distance := sqrt(dx * dx + dy * dy)
					if dx <= 0.0 or absf(atan2(dy, dx)) > deg_to_rad(36.0):
						continue
					if distance <= 11.0:
						canvas.put(Vector2i(x, y), 5)
					elif distance <= 15.0:
						canvas.put(Vector2i(x, y), 4)
					elif distance <= 17.0 and (x + y) % 2 == 0:
						canvas.put(Vector2i(x, y), 3)
		1:
			# The gold spark / pellet fan: broken radial dashes.
			for index in range(7):
				var degrees := -36.0 + 12.0 * float(index)
				for step in range(7, 26):
					if (step + index * 2) % 6 >= 4:
						continue
					canvas.put(_fan_point(pivot, degrees, float(step)), 4 if step < 17 else 3)
				canvas.put(_fan_point(pivot, degrees, 26.0), 5)
		_:
			# Darker orange embers left behind.
			for index in range(9):
				var degrees := -38.0 + 9.5 * float(index)
				var distance := 13.0 + float(_hash(index, 3, 11) % 13)
				canvas.put(_fan_point(pivot, degrees, distance), 2 if index % 2 == 0 else 3)
	_outline(canvas)
	return canvas


static func _ember_canvas(frame: int) -> GunArt.Canvas:
	var canvas := GunArt.Canvas.new(5, 5)
	if frame == 0:
		canvas.put(Vector2i(2, 2), 4)
		canvas.put(Vector2i(1, 2), 3)
		canvas.put(Vector2i(2, 1), 3)
	else:
		canvas.put(Vector2i(2, 2), 2)
	_outline(canvas)
	return canvas


static func _smoke_canvas(frame: int) -> GunArt.Canvas:
	# Foot on the bottom edge; rises and breaks up.
	var canvas := GunArt.Canvas.new(12, 10)
	match frame:
		0:
			_disc(canvas, Vector2(6.0, 6.5), 2.6, 6)
			canvas.put(Vector2i(5, 7), 7)
		1:
			_disc(canvas, Vector2(4.5, 5.0), 2.2, 6)
			_disc(canvas, Vector2(8.0, 4.0), 1.8, 7)
		_:
			_disc(canvas, Vector2(3.5, 3.0), 1.3, 7)
			canvas.put(Vector2i(8, 2), 6)
	_outline(canvas)
	return canvas


static func _flame_canvas(variant: int, frame: int) -> GunArt.Canvas:
	# A compact body flame (PRIMARY 8 x 12, INHERITED 6 x 9 visible texels),
	# foot on the bottom edge; the tongue leans left / up / right / up.
	var inherited := variant == FLAME_INHERITED
	var width := 6 if inherited else 8
	var height := 9 if inherited else 12
	var canvas := GunArt.Canvas.new(width + 2, height + 2)
	var lean: int = [-1, 0, 1, 0][frame]
	var body_key := 4 if inherited else 3
	var inner_key := 5 if inherited else 4
	for row in range(height):
		# row 0 = the tip, height - 1 = the base.
		var t := float(row) / float(height - 1)
		var half := maxf(0.5, (0.5 + t * 0.5 * float(width)) if t < 0.7 else (0.5 * float(width) - (t - 0.7) * 2.0))
		var shift := float(lean) * (1.0 - t)
		var middle := float(width) * 0.5 + shift
		for x in range(width):
			var distance := absf(float(x) + 0.5 - middle)
			if distance > half:
				continue
			var key := body_key
			if t > 0.35 and distance < half * 0.5:
				key = inner_key
			if t > 0.7 and distance < half * 0.25:
				key = 5
			canvas.put(Vector2i(1 + x, 1 + row), key)
	if frame % 2 == 1 and not inherited:
		canvas.put(Vector2i(1 + (width >> 1) + lean * 2, 1), 2)
	_outline(canvas)
	return canvas


static func _blaze_canvas(variant: int, frame: int) -> GunArt.Canvas:
	# One tongue of the ENGULFING body fire (Dragon Breath, playtest refinement): a
	# stepped multi-lobed flame, foot on the bottom edge; deep-red tips, orange
	# body, gold core, a white-hot heart near the base (INHERITED: paler gold
	# body, gold tips). The tongue bends left / up / right / slightly right and
	# the side lobe (M / L only) flips side and height per frame.
	var inherited := variant >= BLAZE_INHERITED
	var size_class := variant % BLAZE_INHERITED
	var size: Vector2i = BLAZE_SIZES[size_class]
	var canvas := GunArt.Canvas.new(size.x + 2, size.y + 2)
	var lean: float = [-1.0, 0.0, 1.0, 0.4][frame]
	var outer := 4 if inherited else 3
	var inner := 5 if inherited else 4
	var tip_key := 3 if inherited else 2
	var w := float(size.x)
	var lobe_side := -1.0 if frame % 2 == 0 else 1.0
	var lobe_start := 0.3 if frame < 2 else 0.42
	for row in range(size.y):
		# row 0 = the tip, size.y - 1 = the base.
		var t := float(row) / float(size.y - 1)
		var bend := lean * (1.0 - t) * (1.0 - t) * w * 0.3
		var middle := w * 0.5 + bend
		var half := w * 0.5 * clampf(sqrt(t) * 1.08, 0.12, 1.0)
		if t > 0.85:
			half *= 1.0 - (t - 0.85) * 1.4
		var lobe_middle := w * 0.5 + lobe_side * w * 0.3 - bend * 0.5
		var lobe_half := 0.0
		if size_class > 0 and t >= lobe_start:
			lobe_half = w * 0.24 * sqrt((t - lobe_start) / (1.0 - lobe_start))
		for x in range(size.x):
			var centre := float(x) + 0.5
			var distance := absf(centre - middle)
			var in_main := distance <= half
			var in_lobe := lobe_half > 0.0 and absf(centre - lobe_middle) <= lobe_half
			if not in_main and not in_lobe:
				continue
			var key := outer
			if in_main and distance < half * 0.55 and t > 0.3:
				key = inner
			if in_main and distance < half * 0.25 and t > 0.62:
				key = 5
			if t < 0.16 or (not in_main and t < lobe_start + 0.12):
				key = tip_key
			canvas.put(Vector2i(1 + x, 1 + row), key)
	_outline(canvas)
	return canvas


static func _burst_canvas(frame: int) -> GunArt.Canvas:
	var canvas := GunArt.Canvas.new(18, 16)
	var c := Vector2(9.0, 8.0)
	match frame:
		0:
			GunArt._ragged(canvas, c, 4.0, 0.0, 5, 21)
		1:
			GunArt._ragged(canvas, c, 6.0, 1.0, 3, 22)
			GunArt._ragged(canvas, c, 4.0, 1.0, 4, 23)
			_disc(canvas, c, 1.8, 5)
		2:
			for index in range(6):
				var angle := TAU * float(index) / 6.0 + 0.4
				_disc(canvas, c + Vector2(cos(angle) * 5.0, sin(angle) * 4.2), 1.6, 3 if index % 2 == 0 else 2)
		_:
			for index in range(5):
				var angle := TAU * float(index) / 5.0
				canvas.put(Vector2i(floori(c.x + cos(angle) * 6.0), floori(c.y + sin(angle) * 5.0)), 2 if index % 2 == 0 else 7)
			_disc(canvas, c + Vector2(0.0, -1.0), 1.6, 6)
	_outline(canvas)
	return canvas


static func crescent_width(t: float) -> float:
	# The blade's radial width (texels) at arc fraction t (0 = root, 1 = tip).
	return CRESCENT_ROOT_WIDTH * (1.0 - pow(clampf(t, 0.0, 1.0), 1.3))


static func eye_centre() -> Vector2:
	# The eye motif's centre on the crescent canvas (texels).
	var angle := lerpf(CRESCENT_FROM, CRESCENT_TO, EYE_T)
	var radius := CRESCENT_RADIUS - crescent_width(EYE_T) * 0.5
	return CRESCENT_CENTRE + Vector2(sin(angle), -cos(angle)) * radius


static func _crescent_canvas(echo: bool, variant: int, frame: int) -> GunArt.Canvas:
	var canvas := GunArt.Canvas.new(CRESCENT_SIZE.x, CRESCENT_SIZE.y)
	var eye := eye_centre()
	for y in range(1, CRESCENT_SIZE.y - 1):
		for x in range(1, CRESCENT_SIZE.x - 1):
			var dx := float(x) + 0.5 - CRESCENT_CENTRE.x
			var dy := float(y) + 0.5 - CRESCENT_CENTRE.y
			var angle := atan2(dx, -dy)
			if angle < CRESCENT_FROM or angle > CRESCENT_TO:
				continue
			var t := (angle - CRESCENT_FROM) / (CRESCENT_TO - CRESCENT_FROM)
			var sector := floori(t * 26.0)
			# The jagged cutting edge: the outer rim steps out by whole texels.
			var jag := float((sector + frame) % 3)
			var radius := sqrt(dx * dx + dy * dy)
			var depth := CRESCENT_RADIUS + jag - radius
			var width := crescent_width(t) + jag
			if depth < 0.0 or depth > width or width < 1.0:
				continue
			# Stepped bands: the band edges move by one texel per sector parity.
			var wobble := 1.0 if sector % 2 == 0 else 0.0
			var key := 6
			if depth < 1.5 + jag:
				key = 5
			elif depth < 4.0 + wobble:
				key = 4
			elif depth < width * 0.55 + wobble:
				key = 3
			elif depth < width - 1.5:
				key = 2
			if echo:
				# Hollow stepped afterimage: only the jagged edge band remains.
				if depth < 1.5 + jag:
					key = 3 if variant == 0 else 2
				else:
					continue
			else:
				var eye_distance := Vector2(float(x) + 0.5, float(y) + 0.5).distance_to(eye)
				if eye_distance <= EYE_PUPIL:
					key = 6
				elif eye_distance <= EYE_RING_INNER:
					key = 4
				elif eye_distance <= EYE_RING_OUTER:
					key = 2
				elif eye_distance <= EYE_OUTER:
					key = 4
			canvas.put(Vector2i(x, y), key)
	_outline(canvas)
	return canvas


static func _arc_canvas(frame: int) -> GunArt.Canvas:
	# A jagged cut dash laid along the swing arc (tangent = +x).
	var canvas := GunArt.Canvas.new(11, 6)
	var zigzag: Array[int] = [3, 2, 1, 2, 3, 2, 1, 2, 3]
	for index in range(zigzag.size()):
		var x := 1 + index
		match frame:
			0:
				canvas.put(Vector2i(x, zigzag[index]), 5)
				canvas.put(Vector2i(x, zigzag[index] + 1), 4 if index % 2 == 0 else 3)
			1:
				canvas.put(Vector2i(x, zigzag[index]), 3)
			_:
				if index % 3 == 0:
					canvas.put(Vector2i(x, zigzag[index]), 2)
	_outline(canvas)
	return canvas


static func _dragon_shot_canvas(frame: int) -> GunArt.Canvas:
	# A slim incendiary projectile, head to the EAST (pivot = the head tip):
	# white-hot head, gold body, orange tail, dark ember tip, detached specks.
	var canvas := GunArt.Canvas.new(20, 7)
	for x in range(13, 17 + frame):
		canvas.put(Vector2i(x, 3), 5)
	for x in range(12, 16):
		canvas.put(Vector2i(x, 2), 4)
		canvas.put(Vector2i(x, 4), 4)
	for x in range(7, 13):
		canvas.put(Vector2i(x, 3), 4)
	for x in range(9, 12):
		canvas.put(Vector2i(x, 2 + 2 * ((x + frame) % 2)), 3)
	for x in range(3 + frame, 7):
		canvas.put(Vector2i(x, 3), 3 if x > 4 else 2)
	# Detached sparks / embers behind the head (they move between frames).
	canvas.put(Vector2i(5 - frame, 1), 4)
	canvas.put(Vector2i(2 + frame * 2, 5), 3)
	_outline(canvas)
	return canvas


static func _fan_spark_canvas(frame: int) -> GunArt.Canvas:
	# A short gold spark streak of the muzzle fan (+x = its flight direction).
	var canvas := GunArt.Canvas.new(10, 5)
	match frame:
		0:
			for x in range(2, 8):
				canvas.put(Vector2i(x, 2), 5 if x >= 6 else 4)
		1:
			for x in range(4, 8):
				canvas.put(Vector2i(x, 2), 4 if x >= 6 else 3)
		_:
			canvas.put(Vector2i(7, 2), 3)
			canvas.put(Vector2i(5, 2), 2)
	_outline(canvas)
	return canvas


static func _sweep_canvas(variant: int, frame: int) -> GunArt.Canvas:
	# One stepped stroke tile of the Titan swept band (tangent = +x). Variant 0
	# = the outer band (white edge over lavender), 1 = the inner band (lavender
	# over violet). Frames fade it: bright -> lavender / notched -> violet dashes.
	var canvas := GunArt.Canvas.new(18, 9)
	for x in range(1, 17):
		var step := (x >> 2) % 2
		for row in range(4):
			var y := 2 + row + (step if row == 3 else 0)
			var key: int = SWEEP_OUTER_KEYS[row] if variant == 0 else SWEEP_INNER_KEYS[row]
			match frame:
				1:
					if key == 4:
						key = 3
					if row == 0 and x % 3 == 0:
						continue
				2:
					if row == 0 or row == 3 or (x + row) % 3 == 0:
						continue
					key = 2 if variant == 0 else 6
			canvas.put(Vector2i(x, y), key)
	_outline(canvas)
	return canvas


static func ribbon_rows(width_index: int) -> int:
	# Body rows of a ribbon width (3, 5, 7, 9 texels).
	return 3 + 2 * clampi(width_index, 0, RIBBON_WIDTHS - 1)


static func _ribbon_canvas(width_index: int, stage: int) -> GunArt.Canvas:
	# A tiling shadow ribbon segment: plum body, lavender / white-cyan top edge,
	# frayed rows; the outline pass adds the black-plum border above and below.
	var rows := ribbon_rows(width_index)
	var canvas := GunArt.Canvas.new(RIBBON_LENGTH, rows + 4)
	for x in range(RIBBON_LENGTH):
		var fray_top := _hash(x, width_index, 31) % 4 == 0
		var fray_bottom := _hash(x, width_index, 47) % 3 == 0
		for row in range(rows):
			var y := 2 + row
			if row == 0 and fray_top:
				continue
			if row == rows - 1 and fray_bottom:
				continue
			var key := 2
			if row == 0 or (row == 1 and fray_top):
				key = 5 if x % 5 == 2 else 4
			elif row == 1 and rows >= 5:
				key = 3
			match stage:
				1:
					if key >= 4:
						key = 3
					if (row == 0 or row == rows - 1) and x % 3 == 0:
						continue
				2:
					key = 2
					if (x + row) % 2 == 0 or row == 0 or row == rows - 1:
						continue
			_raw(canvas, x, y, key)
		if stage == 0 and fray_top and x % 2 == 0:
			_raw(canvas, x, 1, 3)
	_outline(canvas)
	return canvas


static func _center_pivot(canvas: GunArt.Canvas) -> Vector2:
	return Vector2(float(canvas.width) * 0.5, float(canvas.height) * 0.5)


static func _build_atlas() -> void:
	# [key, Canvas, colours, pivot]
	var entries: Array = []
	for frame in range(2):
		var lance := _lance_canvas(frame)
		# Pivot = the head tip, so a lance is anchored on its real shot position.
		entries.append([key_of(Kind.LANCE, 0, frame), lance, SUN_COLORS, Vector2(float(lance.width) - 1.0, float(lance.height) * 0.5)])
		var trail := _trail_canvas(frame)
		entries.append([key_of(Kind.LANCE_TRAIL, 0, frame), trail, SUN_COLORS, Vector2(float(trail.width), float(trail.height) * 0.5)])
		var streak := _streak_canvas(frame)
		entries.append([key_of(Kind.STREAK, 0, frame), streak, GRAVITY_COLORS, _center_pivot(streak)])
		var ember := _ember_canvas(frame)
		entries.append([key_of(Kind.EMBER, 0, frame), ember, DRAGON_COLORS, _center_pivot(ember)])
		var blade := _crescent_canvas(false, 0, frame)
		entries.append([key_of(Kind.CRESCENT, 0, frame), blade, TITAN_COLORS, CRESCENT_PIVOT])
		var echo := _crescent_canvas(true, frame, 0)
		entries.append([key_of(Kind.ECHO, frame, 0), echo, TITAN_COLORS, CRESCENT_PIVOT])
	for frame in range(3):
		var muzzle := _sun_muzzle_canvas(frame)
		entries.append([key_of(Kind.SUN_MUZZLE, 0, frame), muzzle, SUN_COLORS, Vector2(2.5, float(muzzle.height) * 0.5)])
		for variant in range(2):
			var spark := _spark_canvas(variant, frame)
			entries.append([key_of(Kind.SPARK, variant, frame), spark, spark_colors(variant), _center_pivot(spark)])
		var tracer := _hairline_canvas(4 - frame, 4)
		entries.append([key_of(Kind.TRACER, 0, frame), tracer, CROSS_COLORS, _center_pivot(tracer)])
		var flash := _dragon_flash_canvas(frame)
		entries.append([key_of(Kind.DRAGON_FLASH, 0, frame), flash, DRAGON_COLORS, Vector2(2.5, float(flash.height) * 0.5)])
		var smoke := _smoke_canvas(frame)
		entries.append([key_of(Kind.SMOKE, 0, frame), smoke, DRAGON_COLORS, Vector2(float(smoke.width) * 0.5, float(smoke.height))])
		var arc := _arc_canvas(frame)
		entries.append([key_of(Kind.ARC, 0, frame), arc, TITAN_COLORS, _center_pivot(arc)])
		var mote := _mote_canvas(frame)
		entries.append([key_of(Kind.MOTE, frame, 0), mote, GRAVITY_COLORS, _center_pivot(mote)])
	for frame in range(4):
		var core := _core_canvas(frame)
		entries.append([key_of(Kind.CORE, 0, frame), core, GRAVITY_COLORS, _center_pivot(core)])
		for variant in range(2):
			var flame := _flame_canvas(variant, frame)
			entries.append([key_of(Kind.FLAME, variant, frame), flame, DRAGON_COLORS,
				Vector2(float(flame.width) * 0.5, float(flame.height))])
		var burst := _burst_canvas(frame)
		entries.append([key_of(Kind.BURST, 0, frame), burst, DRAGON_COLORS, _center_pivot(burst)])
	for variant in range(2):
		var rim := _hairline_canvas(4 if variant == 0 else 3, 4)
		entries.append([key_of(Kind.RIM, variant, 0), rim, GRAVITY_COLORS, _center_pivot(rim)])
		var guard := _hairline_canvas(5 if variant == 0 else 4, 4)
		entries.append([key_of(Kind.GUARD, variant, 0), guard, HARVEST_COLORS, _center_pivot(guard)])
	for width_index in range(RIBBON_WIDTHS):
		for stage in range(RIBBON_STAGES):
			var ribbon := _ribbon_canvas(width_index, stage)
			# Pivot = the west edge's middle: segments are laid end to end.
			entries.append([key_of(Kind.RIBBON, width_index, stage), ribbon, HARVEST_COLORS, Vector2(0.0, float(ribbon.height) * 0.5)])
	# PLAYTEST REFINEMENT CELLS: appended LAST, so every earlier cell keeps its place.
	for frame in range(2):
		var shot := _dragon_shot_canvas(frame)
		entries.append([key_of(Kind.DRAGON_SHOT, 0, frame), shot, DRAGON_COLORS, Vector2(float(shot.width) - 1.0, float(shot.height) * 0.5)])
	for frame in range(3):
		var fan_spark := _fan_spark_canvas(frame)
		entries.append([key_of(Kind.FAN_SPARK, 0, frame), fan_spark, DRAGON_COLORS, _center_pivot(fan_spark)])
		for variant in range(2):
			var sweep := _sweep_canvas(variant, frame)
			entries.append([key_of(Kind.SWEEP, variant, frame), sweep, TITAN_COLORS, _center_pivot(sweep)])
	# PLAYTEST REFINEMENT CELLS (engulfing body fire): appended after every earlier cell.
	for variant in range(BLAZE_SIZES.size() * 2):
		for frame in range(4):
			var blaze := _blaze_canvas(variant, frame)
			entries.append([key_of(Kind.BLAZE, variant, frame), blaze, DRAGON_COLORS,
				Vector2(float(blaze.width) * 0.5, float(blaze.height))])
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
