extends RefCounted

# ---------------------------------------------------------------------------
# UltimatePixelArt: one Inspector-editable sheet for all six Ultimates.
# The shared quad, material and normalized UV index are prepared once.
# Combat never reads cosmetic offsets or timing.
#
# TWO WAYS A CELL IS SHOWN (both through UltimatePixelFx's ONE MultiMesh and
# the CPU-driven atlas shader: alpha 0 / 1, alpha scissor,
# depth written, no TIME)
#   UPRIGHT  a camera-facing quad, 0.05 m per texel like the drops, pivot on
#            the gameplay point (centre or foot)
#   FLAT     a quad lying in the horizontal plane, its texel +x axis laid
#            along a WORLD direction (the real shot / dash / tangent). Flat
#            cells are drawn facing east; only their placement rotates, the
#            texel size never changes. TRACER tiles along x, cropped at the
#            shot end. HAIRLINE cells (RIM, GUARD) are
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
#   CROSSFIRE     IMPACT (three eight-ray star frames), TRACER 3 tiled frames
#                 (white streak -> gold wake -> scattered embers),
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
# material; texel (x, y) maps to local (x - pivot.x, 0, y - pivot.y) x 0.05 m
# with the pivot on the scythe's shaft tip.
#
# CACHES: 1 atlas, 1 shader material, 1 unit quad, 1 crescent material and at
# most 4 crescent meshes, 1 silhouette material. Nothing per hit or per frame.
# ---------------------------------------------------------------------------

# The sign of the UV width selects the tiled Crossfire strip. Its world
# height fixes the texel scale. Repeat only inside its own atlas rectangle,
# keeping one quad per leg even on long shots. Both skin paths share this.
const SHADER_CODE := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
uniform sampler2D atlas : source_color, filter_nearest, repeat_disable;
#ifdef SKIN_ACCENT
uniform vec4 accent : source_color = vec4(1.0);
#endif
varying flat vec4 cell;

void vertex() {
	cell = INSTANCE_CUSTOM;
	if (cell.z < 0.0) {
		vec2 pixels = abs(cell.zw) * vec2(textureSize(atlas, 0));
		float span = length(MODEL_MATRIX[0].xyz);
		float height = length(MODEL_MATRIX[1].xyz);
		UV.x *= span * pixels.y / max(height * pixels.x, 0.00001);
	}
}

void fragment() {
	vec2 local_uv = vec2(cell.z < 0.0 ? fract(UV.x) : UV.x, UV.y);
	vec4 texel = texture(atlas, cell.xy + local_uv * abs(cell.zw));
	ALBEDO = texel.rgb;
#ifdef SKIN_ACCENT
	ALBEDO *= accent.rgb;
#endif
	ALPHA = texel.a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
}
"""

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

const PIXEL_SIZE := WorldPixel.SIZE
const ATLAS_WIDTH := 256
const GUTTER := 1
const FPS := 12.0
const SLOW_FPS := 8.0

const SPARK_SUN := 0
const SPARK_CROSS := 1
const SPARK_IMPACT := 2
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
# 1 outline, 2 rust, 3 amber, 4 gold, 5 ivory, 6 white.
const CROSS_COLORS := [CLEAR, Color("4a2130"), Color("b64627"), Color("ee812b"), Color("ffcb42"),
	Color("fff1b1"), Color.WHITE]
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

const SHEET := preload("res://assets/sprites/effects/ultimates/ultimates.tres")
static var _atlas: Texture2D = null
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
	return kind == Kind.RIM or kind == Kind.GUARD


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
		Kind.FLAME, Kind.ECHO, Kind.RIM, Kind.GUARD, Kind.SWEEP:
			return 2
		Kind.MOTE, Kind.SPARK:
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
	return SUN_COLORS if variant == SPARK_SUN else CROSS_COLORS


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
	if _atlas_image == null:
		_atlas_image = atlas_texture().get_image()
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

static func crescent_width(t: float) -> float:
	# The blade's radial width (texels) at arc fraction t (0 = root, 1 = tip).
	return CRESCENT_ROOT_WIDTH * (1.0 - pow(clampf(t, 0.0, 1.0), 1.3))


static func eye_centre() -> Vector2:
	# The eye motif's centre on the crescent canvas (texels).
	var angle := lerpf(CRESCENT_FROM, CRESCENT_TO, EYE_T)
	var radius := CRESCENT_RADIUS - crescent_width(EYE_T) * 0.5
	return CRESCENT_CENTRE + Vector2(sin(angle), -cos(angle)) * radius


static func ribbon_rows(width_index: int) -> int:
	# Body rows of a ribbon width (3, 5, 7, 9 texels).
	return 3 + 2 * clampi(width_index, 0, RIBBON_WIDTHS - 1)


static func _build_atlas() -> void:
	_atlas = SHEET.sheet
	var size := _atlas.get_size()
	for key: int in SHEET.regions:
		var frame: AtlasTexture = SHEET.regions[key]
		var rect := Rect2i(frame.region)
		var uv := Rect2(frame.region.position / size, frame.region.size / size)
		_cells[key] = [rect, SHEET.pivots[key], uv]
	atlas_builds += 1


static func _hash(x: int, y: int, salt: int) -> int:
	var value := (x * 73856093) ^ (y * 19349663) ^ (salt * 83492791)
	value = (value ^ (value >> 13)) * 1274126177
	return (value ^ (value >> 16)) & 0x7fffffff
