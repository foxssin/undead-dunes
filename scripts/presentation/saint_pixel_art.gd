extends RefCounted

# ---------------------------------------------------------------------------
# SaintPixelArt: original, code-generated pixel art of the Thirsting Saint's
# MIRROR LUNGE, WEEPING POOLS, REFLECTIONS and BURROW / EMERGE relocation
# (Saint pixel effects). No PNG, no package file: small palettes, one hand-specified
# pilgrim silhouette and short recipes (the CureArt / AbominationPixelArt
# pattern). Presentation only: nothing here is read by contact, damage, timing,
# caps, scheduling, RNG or audio. Names no autoload; safe to preload early.
#
# GROUND (flat, 0.10 m cells like PixelShadows; ONE shared Shader)
#   SHAPE_LANE  the committed lunge lane: the EXACT rectangle the boss reports
#               (start = aim_origin - dir * half_width, length =
#               get_lane_length(), half width = get_lane_half_width()). The
#               cover rule and every lane CPU mirror are AbominationPixelArt's shared lane ones
#               (AbominationPixelArt.lane_*; called, never changed): a cell is
#               drawn when its closed square intersects the rectangle.
#   SHAPE_DISC  a reflection spot / a Weeping Pool: the EXACT danger disc of
#               reach = radius + contact_margin around the plane origin. COVER
#               RULE (the same closed-square rule as the lane): a 0.1 m cell is
#               drawn when its CLOSED square intersects the disc, i.e. the
#               nearest point of the cell lies within reach (+ COVER_EPSILON).
#               The staircase therefore CONTAINS the whole danger disc (never
#               rounded inward) and exceeds it by at most one cell diagonal
#               (DISC_ALLOWANCE = 0.1 * sqrt(2) m). disc_cell_covered() /
#               disc_point_covered() are the CPU mirrors used by the tests.
#   PHASES (CPU-set uniforms, never TIME)
#     lane  WARNING      full footprint from the first STRIKE tick: tinted dark
#                        outline, cyan rim, faint mirror-shard diagonals,
#                        progressive water fill from the start + a white front
#           LIVE         the REAL sprint: whole lane lit, white rim, shard
#                        glints stepping forward (frame from the boss clock)
#     disc  REFLECTION   (early, harmless) exact outline, rotating two-tone
#                        dashed silver rim, faint mirror sheen over the full
#                        extent (no fill: it never looks like water)
#           HANDOVER     (boss STRIKE) the same exact outline, dim rim and
#                        faint tint: the early footprint stays put under the
#                        real marker instead of vanishing
#           WARNING      (pool) outline + steady cyan rim over a faint tint of
#                        the FULL disc; a deep plate grows in WARN_STAGES from
#                        the centre; in the last share the rim steps between
#                        two tones on alternating 12 fps frames (never off)
#           LIVE         (pool ACTIVE) the whole disc is bright water, white
#                        rim, ripple rings stepping outward
#           FADING       (pool natural fade) harmless damp sand: no outline,
#                        no rim, no water, thinning in FADE_FRAMES steps
#
# UPRIGHT ATLAS (camera-facing, 0.055 m per texel like the drops; alpha 0/1
# through GunslingerArt's alpha-scissor atlas shader; a one-texel dark TINTED
# outline around every painted shape; <= 6 colours per family + clear)
#   PILGRIM     the reflection: a kneeling robed pilgrim with a cracked halo
#               holding a mirror, 2 facings x 8 frames: rise from the mirror
#               surface 0-2, stand / shimmer 3-4 (REFLECTION), cracked 5,
#               shatter 6, shards 7 (STRIKE)                       (MIRROR)
#   AFTERIMAGE  the same silhouette sheared into a lunge with speed streaks,
#               2 facings x 3 decaying frames (solid, scanlines, sparse)
#   SKID        real recovery after a sprint: low sand skid + one cyan glint
#   SINK        burrow: sand ring around a draining mirror pool, 4 frames
#   RISE        emerge: a cyan ripple opens the sand, droplets, 4 frames
#   SPLASH      pool ACTIVE: upright splash crown / jet / crown / ring + a
#               harmless SETTLE frame for the natural fade, 5 frames
#   TEAR        pool ACTIVE: a falling pointed teardrop and its splat, 3
#               (MIRROR palette; SKID / SINK / RISE use the SAND palette with a
#               single cyan glint so the relocation reads as sand, not water)
# Shapes, not only colour, separate it from the orange Abomination and the
# round yellow-green poison bubbles: pointed teardrops, splash crowns and a
# pilgrim silhouette. Every cell's pivot is its foot (bottom centre).
#
# CACHES: 1 atlas, 1 upright material, 1 quad, 1 ground shader, the shared
# unit plane. Per Saint: one lane material + one spot material (its four spots
# share it) + one MultiMesh; per pool node: one material + one MultiMesh (built
# once with the hazard node). Nothing is created per frame, radius or yaw.
# ---------------------------------------------------------------------------

const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const AbomArt := preload("res://scripts/presentation/abomination_pixel_art.gd")
const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")

enum Kind { PILGRIM, AFTERIMAGE, SKID, SINK, RISE, SPLASH, TEAR }

const SHAPE_LANE := 0
const SHAPE_DISC := 1

const PHASE_HIDDEN := -1
const PHASE_WARNING := 0
const PHASE_LIVE := 1
const PHASE_FADING := 2
const PHASE_REFLECTION := 3
const PHASE_HANDOVER := 4

const PIXEL_SIZE := 0.055
const CELL_SIZE := 0.1
const FRAME := 1.0 / 12.0
const WARN_STAGES := 5
const LANE_FRAMES := 3
const POOL_LIVE_FRAMES := 4
const FADE_FRAMES := 3
const COVER_EPSILON := 0.00001
const DISC_ALLOWANCE := 0.1414214
const ATLAS_WIDTH := 128
const GUTTER := 1
# Ground draw order: spot below pool below lane (all above the shadows, -5).
const LANE_PRIORITY := -1
const POOL_PRIORITY := -2
const SPOT_PRIORITY := -3

# Pilgrim frames.
const PILGRIM_RISE := 0
const RISE_STEPS := 3
const PILGRIM_STAND := 3
const PILGRIM_CRACKED := 5
const PILGRIM_SHATTER := 6
const PILGRIM_SHARDS := 7
const PILGRIM_FRAMES := 8
const SPLASH_SETTLE := 4
const FACINGS := 2

const K_EMPTY := 0
const K_OUTLINE := 1
const K_DARK := 2
const K_BODY := 3
const K_LIGHT := 4
const K_CORE := 5
const K_ACCENT := 6

const CLEAR := Color(0.0, 0.0, 0.0, 0.0)
# Cool mirror water: deep blue-teal outline (never black), dark blue, cyan,
# pale cyan, near-white glint, mid blue accent.
const MIRROR_COLORS := [CLEAR, Color(0.04, 0.12, 0.22), Color(0.10, 0.36, 0.58), Color(0.30, 0.74, 0.95),
	Color(0.62, 0.92, 1.0), Color(0.94, 0.99, 1.0), Color(0.18, 0.55, 0.80)]
# Dry sand with ONE cyan glint (K_CORE) for the relocation and the skid.
const SAND_COLORS := [CLEAR, Color(0.22, 0.14, 0.08), Color(0.50, 0.37, 0.21), Color(0.75, 0.62, 0.40),
	Color(0.90, 0.81, 0.58), Color(0.62, 0.92, 1.0), Color(0.38, 0.27, 0.15)]
# Ground palette (shader keys 1..8): outline, deep, water, rim, glint, sand,
# sheen, faint (faint draws c_water at the lowest alpha).
const GROUND_COLORS := [Color(0.03, 0.10, 0.20), Color(0.08, 0.30, 0.50), Color(0.24, 0.66, 0.92),
	Color(0.45, 0.86, 1.0), Color(0.90, 0.98, 1.0), Color(0.58, 0.50, 0.38), Color(0.72, 0.90, 1.0)]
const GROUND_ALPHAS := [0.9, 0.5, 0.62, 0.92, 0.95, 0.42, 0.34, 0.16]

# The kneeling pilgrim (facing screen-right), 17 x 25 texels, before the
# outline pass: d dark, b body, l light, w glint, a accent. Row 0 / 24 and
# columns 0 / 16 stay free for the outline.
const PILGRIM_ROWS := [
	".................",
	"....lwwwl........",
	"...w.....l.......",
	"....l...w........",
	".....aaaa........",
	"....abbbba.......",
	"....abbblba......",
	"....abbbwba......",
	"....aabbbba......",
	"...abbbbbbbaa....",
	"...abbbbbbbbbaw..",
	"..abbbbbbbbbalww.",
	"..abbbbbbbbbaaw..",
	"..abbblbbbbba....",
	"..abbblbbbbba....",
	"..abbblbbbbbba...",
	".abbbblbbbbbba...",
	".abbbblbbbbbbba..",
	".abbbbbbbbbbbbba.",
	".abbbbbbbbbbbbba.",
	".abbbbbbbbbbbbba.",
	".aabbbbbbbbbbbaa.",
	".dadbbbbbbbbadad.",
	"..dddaaaaaaaddd..",
	".................",
]
const ROW_KEYS := {".": K_EMPTY, "d": K_DARK, "b": K_BODY, "l": K_LIGHT, "w": K_CORE, "a": K_ACCENT}
const PILGRIM_SIZE := Vector2i(17, 25)
# Lowest figure row (the foot line above the outline row).
const PILGRIM_FOOT_ROW := 23
const RISE_ROWS: Array[int] = [6, 12, 18]
const AFTERIMAGE_SIZE := Vector2i(23, 25)
const AFTERIMAGE_SHEAR := 4
const SKID_SIZE := Vector2i(15, 8)
const SINK_SIZE := Vector2i(17, 11)
const RISE_SIZE := Vector2i(17, 13)
const SPLASH_SIZE := Vector2i(9, 15)
const TEAR_SIZE := Vector2i(5, 9)
const TEAR_ROWS := [
	[".....", "..l..", "..b..", ".lbb.", ".bbd.", "..d..", ".....", ".....", "....."],
	[".....", ".....", ".....", "..l..", "..b..", ".lbb.", ".bbd.", "..d..", "....."],
	[".....", ".....", ".....", ".....", ".....", "..l..", ".l.l.", ".bab.", "....."],
]

const GROUND_SHADER_CODE := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, blend_mix, depth_draw_never;
// Thirsting Saint ground art (saint_pixel_art.gd GROUND). No TIME: phase /
// frame / progress / hot are written by the CPU from gameplay clocks.
uniform int shape = 0;
uniform int phase = -1;
uniform int frame = 0;
uniform int hot = 0;
uniform float progress = 0.0;
uniform vec2 half_size = vec2(1.0, 1.0);
uniform float lane_half_width = 0.5;
uniform float lane_length = 8.0;
uniform float reach = 1.0;
uniform vec3 c_outline : source_color = vec3(0.03, 0.10, 0.20);
uniform vec3 c_deep : source_color = vec3(0.08, 0.30, 0.50);
uniform vec3 c_water : source_color = vec3(0.24, 0.66, 0.92);
uniform vec3 c_rim : source_color = vec3(0.45, 0.86, 1.0);
uniform vec3 c_glint : source_color = vec3(0.90, 0.98, 1.0);
uniform vec3 c_sand : source_color = vec3(0.58, 0.50, 0.38);
uniform vec3 c_sheen : source_color = vec3(0.72, 0.90, 1.0);
uniform vec4 alphas_a = vec4(0.9, 0.5, 0.62, 0.92);
uniform vec4 alphas_b = vec4(0.95, 0.42, 0.34, 0.16);
const float CELL = 0.1;
const float FULL_TURN = 6.28318530718;
varying vec2 local_m;

void vertex() {
	local_m = VERTEX.xz * half_size * 2.0;
}

int imod(int a, int b) {
	return a - b * int(floor(float(a) / float(b)));
}

float columns() {
	return max(1.0, ceil(lane_half_width * 2.0 / CELL - 0.0001));
}

ivec2 lane_cell(vec2 p) {
	float along = lane_length * 0.5 - p.y;
	return ivec2(int(floor((p.x + columns() * CELL * 0.5) / CELL)), int(floor(along / CELL)));
}

bool lane_covered(ivec2 c) {
	return c.x >= 0 && float(c.x) < columns() && c.y >= 0 && float(c.y) * CELL < lane_length;
}

bool disc_covered(ivec2 c) {
	vec2 low = vec2(c) * CELL;
	vec2 nearest = clamp(vec2(0.0), low, low + vec2(CELL));
	return length(nearest) <= reach + 0.00001;
}

float cell_noise(ivec2 c) {
	uvec2 q = uvec2(c + ivec2(32768));
	uint h = (q.x * 1597334677u) ^ (q.y * 3812015801u);
	h = (h ^ (h >> 15u)) * 2246822519u;
	h = h ^ (h >> 13u);
	return float(h & 1023u) / 1023.0;
}

int lane_key(ivec2 c) {
	bool edge = !lane_covered(c + ivec2(1, 0)) || !lane_covered(c - ivec2(1, 0)) || !lane_covered(c + ivec2(0, 1))
		|| !lane_covered(c - ivec2(0, 1));
	bool rim = !edge && (!lane_covered(c + ivec2(2, 0)) || !lane_covered(c - ivec2(2, 0))
		|| !lane_covered(c + ivec2(0, 2)) || !lane_covered(c - ivec2(0, 2)));
	bool shard = imod(c.x + c.y, 9) == 0;
	bool checker = imod(c.x + c.y, 2) == 0;
	float t = (float(c.y) + 0.5) * CELL / max(lane_length, 0.001);
	if (edge) {
		return 1;
	}
	if (phase == 1) {
		if (rim) {
			return 5;
		}
		bool band = imod(c.x + c.y - frame * 3, 9) < 2;
		return band ? 5 : (checker ? 3 : 2);
	}
	bool filled = t <= progress;
	bool front = filled && t > progress - CELL / max(lane_length, 0.001);
	if (rim) {
		return 4;
	}
	if (front) {
		return 5;
	}
	if (filled) {
		return shard ? 4 : 3;
	}
	if (shard) {
		return 7;
	}
	return checker ? 8 : 0;
}

int disc_key(ivec2 c) {
	bool edge = !disc_covered(c + ivec2(1, 0)) || !disc_covered(c - ivec2(1, 0)) || !disc_covered(c + ivec2(0, 1))
		|| !disc_covered(c - ivec2(0, 1));
	bool rim = !edge && (!disc_covered(c + ivec2(2, 0)) || !disc_covered(c - ivec2(2, 0))
		|| !disc_covered(c + ivec2(0, 2)) || !disc_covered(c - ivec2(0, 2)));
	vec2 cm = (vec2(c) + vec2(0.5)) * CELL;
	float r = length(cm);
	int ring = int(floor(r / CELL));
	bool checker = imod(c.x + c.y, 2) == 0;
	if (phase == 2) {
		float cut = frame <= 0 ? 0.55 : (frame == 1 ? 0.75 : 0.9);
		if (cell_noise(c) > cut) {
			return checker ? 6 : 8;
		}
		return 0;
	}
	if (edge) {
		return 1;
	}
	if (phase == 3 || phase == 4) {
		if (rim) {
			if (phase == 4) {
				return 2;
			}
			int dash = int(floor((atan(cm.y, cm.x) + 3.14159265) / FULL_TURN * 24.0));
			return imod(dash + frame, 2) == 0 ? 5 : 4;
		}
		if (phase == 3 && imod(c.x - c.y, 6) == 0) {
			return 7;
		}
		return 8;
	}
	if (phase == 1) {
		if (rim) {
			return 5;
		}
		if (imod(ring - frame * 2, 6) == 0) {
			return 4;
		}
		if (cell_noise(c) < 0.08) {
			return 2;
		}
		return checker ? 3 : 7;
	}
	if (rim) {
		return hot == 1 ? 5 : 4;
	}
	float plate = reach * float(frame + 1) / 5.0;
	if (r <= plate) {
		if (r > plate - CELL) {
			return 4;
		}
		return imod(ring, 3) == 0 ? 7 : 2;
	}
	return 8;
}

void fragment() {
	if (phase < 0) {
		discard;
	}
	int key = 0;
	if (shape == 0) {
		ivec2 c = lane_cell(local_m);
		if (!lane_covered(c)) {
			discard;
		}
		key = lane_key(c);
	} else {
		ivec2 c = ivec2(floor(local_m / CELL));
		if (!disc_covered(c)) {
			discard;
		}
		key = disc_key(c);
	}
	if (key == 0) {
		discard;
	}
	vec3 color = c_water;
	float alpha = alphas_b.w;
	if (key == 1) {
		color = c_outline;
		alpha = alphas_a.x;
	} else if (key == 2) {
		color = c_deep;
		alpha = alphas_a.y;
	} else if (key == 3) {
		color = c_water;
		alpha = alphas_a.z;
	} else if (key == 4) {
		color = c_rim;
		alpha = alphas_a.w;
	} else if (key == 5) {
		color = c_glint;
		alpha = alphas_b.x;
	} else if (key == 6) {
		color = c_sand;
		alpha = alphas_b.y;
	} else if (key == 7) {
		color = c_sheen;
		alpha = alphas_b.z;
	}
	ALBEDO = color;
	ALPHA = alpha;
}
"""

static var _atlas: ImageTexture = null
static var _atlas_image: Image = null
# key -> [Rect2i atlas rect, Vector2 pivot (texels), Rect2 uv rect]
static var _cells: Dictionary = {}
static var _material: ShaderMaterial = null
static var _quad: QuadMesh = null
static var _ground_shader: Shader = null
# Diagnostics (tests / probes only; never read by gameplay).
static var atlas_builds: int = 0
static var ground_materials_made: int = 0


# ------------------------------------------------------------------ ground --

static func ground_shader() -> Shader:
	if _ground_shader == null:
		_ground_shader = Shader.new()
		_ground_shader.code = GROUND_SHADER_CODE
	return _ground_shader


static func ground_plane() -> PlaneMesh:
	# The shared, immutable unit plane every ground slot scales by its node.
	return SharedGeometry.plane(Vector2.ONE)


static func new_ground_material(shape_kind: int, priority: int) -> ShaderMaterial:
	# ONE per ground slot (a Saint lane, a Saint's spot set, a pool node), made
	# once when its owner is built; every per-instance uniform starts hidden.
	var material := ShaderMaterial.new()
	material.shader = ground_shader()
	material.render_priority = priority
	var names: Array[StringName] = [&"c_outline", &"c_deep", &"c_water", &"c_rim", &"c_glint", &"c_sand", &"c_sheen"]
	for index in range(names.size()):
		material.set_shader_parameter(names[index], GROUND_COLORS[index])
	material.set_shader_parameter(&"alphas_a", Vector4(GROUND_ALPHAS[0], GROUND_ALPHAS[1], GROUND_ALPHAS[2], GROUND_ALPHAS[3]))
	material.set_shader_parameter(&"alphas_b", Vector4(GROUND_ALPHAS[4], GROUND_ALPHAS[5], GROUND_ALPHAS[6], GROUND_ALPHAS[7]))
	material.set_shader_parameter(&"shape", shape_kind)
	material.set_shader_parameter(&"phase", PHASE_HIDDEN)
	material.set_shader_parameter(&"frame", 0)
	material.set_shader_parameter(&"hot", 0)
	material.set_shader_parameter(&"progress", 0.0)
	material.set_shader_parameter(&"half_size", Vector2.ONE * 0.5)
	material.set_shader_parameter(&"lane_half_width", 0.0)
	material.set_shader_parameter(&"lane_length", 0.0)
	material.set_shader_parameter(&"reach", 0.0)
	ground_materials_made += 1
	return material


# Lane CPU mirrors: AbominationPixelArt's shared lane functions (identical to this shader's lane
# functions), called unchanged.
static func lane_columns(half_width: float) -> int:
	return AbomArt.lane_columns(half_width)


static func lane_half_extent(half_width: float, length: float) -> Vector2:
	return AbomArt.lane_half_extent(half_width, length)


static func covered_lane(grid_cell: Vector2i, half_width: float, length: float) -> bool:
	return AbomArt.covered_lane(grid_cell, half_width, length)


static func lane_point_covered(across: float, along: float, half_width: float, length: float) -> bool:
	return AbomArt.lane_point_covered(across, along, half_width, length)


static func lane_basis(direction: Vector3, half: Vector2) -> Basis:
	return AbomArt.lane_basis(direction, half)


# Disc CPU mirrors (the shader's disc_covered in the plane's local space).
static func disc_cell_covered(grid_cell: Vector2i, reach: float) -> bool:
	var low := Vector2(grid_cell) * CELL_SIZE
	var nearest := Vector2(clampf(0.0, low.x, low.x + CELL_SIZE), clampf(0.0, low.y, low.y + CELL_SIZE))
	return nearest.length() <= reach + COVER_EPSILON


static func disc_point_covered(local_point: Vector2, reach: float) -> bool:
	# Closed-cell convention: a point on a shared edge belongs to both cells.
	for cx in AbomArt.edge_cells(local_point.x):
		for cy in AbomArt.edge_cells(local_point.y):
			if disc_cell_covered(Vector2i(cx, cy), reach):
				return true
	return false


static func disc_half_extent(reach: float) -> float:
	# Half the side of the square plane that holds every covered cell plus one
	# spare cell for the edge test.
	return float(ceili(maxf(reach, 0.0) / CELL_SIZE - 0.0001) + 1) * CELL_SIZE


static func disc_basis(reach: float) -> Basis:
	var side := disc_half_extent(reach) * 2.0
	return Basis.from_scale(Vector3(side, 1.0, side))


static func set_disc(material: ShaderMaterial, reach: float) -> void:
	var half := disc_half_extent(reach)
	material.set_shader_parameter(&"reach", reach)
	material.set_shader_parameter(&"half_size", Vector2(half, half))


# ------------------------------------------------------------ upright atlas --

static func key_of(kind: int, variant: int, frame_index: int) -> int:
	return kind * 64 + variant * 16 + frame_index


static func frame_count(kind: int) -> int:
	match kind:
		Kind.PILGRIM:
			return PILGRIM_FRAMES
		Kind.AFTERIMAGE, Kind.SKID, Kind.TEAR:
			return 3
		Kind.SPLASH:
			return 5
	return 4


static func variant_count(kind: int) -> int:
	return FACINGS if kind == Kind.PILGRIM or kind == Kind.AFTERIMAGE else 1


static func timeline(kind: int) -> Array[float]:
	# Seconds per frame of a RECORD on its owner's gameplay clock (12 fps
	# steps). PILGRIM / SPLASH / TEAR are phase-driven, not records.
	var result: Array[float] = []
	match kind:
		Kind.AFTERIMAGE:
			result.assign([FRAME * 2.0, FRAME * 2.0, FRAME * 2.0])
		Kind.SKID:
			result.assign([FRAME, FRAME * 2.0, FRAME * 2.0])
		Kind.SINK:
			result.assign([FRAME * 2.0, FRAME * 2.0, FRAME * 2.0, FRAME * 2.0])
		Kind.RISE:
			result.assign([FRAME * 2.0, FRAME * 2.0, FRAME * 2.0, FRAME * 3.0])
		_:
			for index in range(frame_count(kind)):
				result.append(FRAME)
	return result


static func total_seconds(kind: int) -> float:
	var total := 0.0
	for seconds in timeline(kind):
		total += seconds
	return total


static func frame_at(kind: int, age: float) -> int:
	if not is_finite(age) or age < 0.0:
		return 0
	return GunArt.frame_at(timeline(kind), age)


static func colors_for(kind: int) -> Array:
	return SAND_COLORS if kind == Kind.SKID or kind == Kind.SINK or kind == Kind.RISE else MIRROR_COLORS


static func atlas_texture() -> Texture2D:
	if _atlas == null:
		_build_atlas()
	return _atlas


static func atlas_image() -> Image:
	atlas_texture()
	return _atlas_image


static func cell(kind: int, variant: int, frame_index: int) -> Array:
	atlas_texture()
	var entry: Variant = _cells.get(key_of(kind, variant, frame_index))
	return entry as Array if entry is Array else []


static func cell_image(kind: int, variant: int, frame_index: int) -> Image:
	var entry := cell(kind, variant, frame_index)
	if entry.size() < 3:
		return null
	var rect: Rect2i = entry[0]
	return atlas_image().get_region(rect)


static func cell_count() -> int:
	atlas_texture()
	return _cells.size()


static func upright_material() -> ShaderMaterial:
	if _material == null:
		var shader := Shader.new()
		# The CPU-driven atlas shader of the Gunslinger (no TIME, alpha scissor).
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


static func prewarm() -> void:
	atlas_texture()
	upright_quad()
	ground_shader()
	ground_plane()


static func facing_variant(direction: Vector3, camera_right: Vector3) -> int:
	# 0 = the art faces screen-right, 1 = mirrored (screen-left).
	return 0 if Vector3(direction.x, 0.0, direction.z).dot(camera_right) >= 0.0 else 1


# ---------------------------------------------------------------- canvases --

static func _rows_canvas(rows: Array) -> GunArt.Canvas:
	var canvas := GunArt.Canvas.new(String(rows[0]).length(), rows.size())
	for y in range(rows.size()):
		var row: String = rows[y]
		for x in range(row.length()):
			canvas.put(Vector2i(x, y), int(ROW_KEYS.get(row[x], K_EMPTY)))
	return canvas


static func _copy(source: GunArt.Canvas, width: int, height: int) -> GunArt.Canvas:
	var canvas := GunArt.Canvas.new(width, height)
	for y in range(mini(height, source.height)):
		for x in range(mini(width, source.width)):
			canvas.keys[y * width + x] = source.keys[y * source.width + x]
	return canvas


static func _mirrored(source: GunArt.Canvas) -> GunArt.Canvas:
	var canvas := GunArt.Canvas.new(source.width, source.height)
	for y in range(source.height):
		for x in range(source.width):
			canvas.keys[y * source.width + (source.width - 1 - x)] = source.keys[y * source.width + x]
	return canvas


static func _disc(canvas: GunArt.Canvas, center: Vector2, radius: float, key: int) -> void:
	var span := ceili(radius) + 1
	for y in range(floori(center.y) - span, floori(center.y) + span + 1):
		for x in range(floori(center.x) - span, floori(center.x) + span + 1):
			var dx := float(x) + 0.5 - center.x
			var dy := float(y) + 0.5 - center.y
			if dx * dx + dy * dy <= radius * radius:
				canvas.put(Vector2i(x, y), key)


static func _ellipse(canvas: GunArt.Canvas, center: Vector2, rx: float, ry: float, key: int) -> void:
	var span := ceili(maxf(rx, ry)) + 1
	for y in range(floori(center.y) - span, floori(center.y) + span + 1):
		for x in range(floori(center.x) - span, floori(center.x) + span + 1):
			var dx := (float(x) + 0.5 - center.x) / rx
			var dy := (float(y) + 0.5 - center.y) / ry
			if dx * dx + dy * dy <= 1.0:
				canvas.put(Vector2i(x, y), key)


static func _chip(canvas: GunArt.Canvas, at: Vector2i, key: int) -> void:
	# A coarse 2x2 chip: light top-left texel, dark lower-right texel.
	canvas.put(at, K_LIGHT)
	canvas.put(at + Vector2i(1, 0), key)
	canvas.put(at + Vector2i(0, 1), key)
	canvas.put(at + Vector2i(1, 1), K_DARK)


static func _recolor(canvas: GunArt.Canvas, from_key: int, to_key: int) -> void:
	for index in range(canvas.keys.size()):
		if canvas.keys[index] == from_key:
			canvas.keys[index] = to_key


static func _outline(canvas: GunArt.Canvas) -> void:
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


static func _pilgrim_canvas(frame_index: int) -> GunArt.Canvas:
	# The reflection (facing right; the atlas adds the mirrored facing).
	var base := _rows_canvas(PILGRIM_ROWS)
	if frame_index < PILGRIM_STAND:
		# Rising out of the mirror surface: the TOP rows appear first, standing
		# on the foot line, under a two-tone ripple line.
		var visible := RISE_ROWS[clampi(frame_index, 0, RISE_ROWS.size() - 1)]
		var shift := PILGRIM_FOOT_ROW - visible
		var canvas := GunArt.Canvas.new(PILGRIM_SIZE.x, PILGRIM_SIZE.y)
		for y in range(1, visible + 1):
			for x in range(base.width):
				var key := base.at(x, y)
				if key != K_EMPTY:
					canvas.put(Vector2i(x, y + shift), key)
		for x in range(2, 15):
			canvas.put(Vector2i(x, PILGRIM_FOOT_ROW), K_LIGHT if x % 2 == 0 else K_CORE)
		return canvas
	if frame_index < PILGRIM_CRACKED:
		# Standing reflection; the shimmer frame moves the glints by whole texels.
		var shimmer := frame_index - PILGRIM_STAND
		for y in range(base.height):
			for x in range(base.width):
				if base.at(x, y) == K_BODY and posmod(x + y + shimmer * 4, 9) == 0:
					base.put(Vector2i(x, y), K_LIGHT)
		if shimmer == 1:
			for y in range(1, 4):
				for x in range(base.width):
					var key := base.at(x, y)
					if key == K_CORE:
						base.put(Vector2i(x, y), K_LIGHT)
					elif key == K_LIGHT:
						base.put(Vector2i(x, y), K_CORE)
		return base
	# STRIKE: the halo goes dark, a crack runs through the mirror image, then it
	# shatters into falling shards (the real marker takes over).
	for y in range(1, 4):
		for x in range(base.width):
			base.put(Vector2i(x, y), K_EMPTY)
	_recolor(base, K_LIGHT, K_BODY)
	_recolor(base, K_CORE, K_ACCENT)
	for y in range(5, PILGRIM_FOOT_ROW):
		var x := 10 - floori(float(y - 5) * 0.4) + (1 if y % 3 == 0 else 0)
		if base.at(x, y) != K_EMPTY:
			base.put(Vector2i(x, y), K_DARK)
		if y > 12 and base.at(x + 3, y) != K_EMPTY and y % 4 == 1:
			base.put(Vector2i(x + 3, y), K_DARK)
	if frame_index == PILGRIM_CRACKED:
		return base
	if frame_index == PILGRIM_SHATTER:
		var shattered := GunArt.Canvas.new(PILGRIM_SIZE.x, PILGRIM_SIZE.y)
		for y in range(4, PILGRIM_FOOT_ROW + 1):
			if y % 4 == 2:
				continue
			var slide := 1 if y % 4 == 0 else 0
			for x in range(base.width):
				var key := base.at(x, y)
				if key != K_EMPTY and posmod(x * 7 + y * 3, 5) != 0:
					shattered.put(Vector2i(x + slide, y + 1), key)
		return shattered
	var shards := GunArt.Canvas.new(PILGRIM_SIZE.x, PILGRIM_SIZE.y)
	for at: Vector2i in [Vector2i(3, 20), Vector2i(7, 17), Vector2i(11, 19), Vector2i(13, 21), Vector2i(5, 21)]:
		_chip(shards, at, K_BODY)
	for x in range(3, 14):
		if x % 3 != 0:
			shards.put(Vector2i(x, PILGRIM_FOOT_ROW), K_ACCENT)
	return shards


static func _afterimage_canvas(frame_index: int) -> GunArt.Canvas:
	# The pilgrim sheared into a lunge toward screen-right, ghost-lit, with
	# speed streaks behind; later frames break into scanlines, then sparse.
	var base := _rows_canvas(PILGRIM_ROWS)
	var canvas := GunArt.Canvas.new(AFTERIMAGE_SIZE.x, AFTERIMAGE_SIZE.y)
	var palette_map := {K_DARK: K_ACCENT, K_ACCENT: K_BODY, K_BODY: K_LIGHT, K_LIGHT: K_CORE, K_CORE: K_CORE}
	for y in range(base.height):
		var shift := floori(float(PILGRIM_FOOT_ROW - y) / float(AFTERIMAGE_SHEAR))
		for x in range(base.width):
			var key := base.at(x, y)
			if key == K_EMPTY or y <= 3:
				continue
			if frame_index == 1 and y % 3 == 0:
				continue
			if frame_index == 2 and (y % 3 != 1 or x + shift > 12):
				continue
			canvas.put(Vector2i(x + shift, y), int(palette_map.get(key, key)))
	for row: int in [9, 14, 19]:
		if frame_index == 2 and row != 14:
			continue
		var first := canvas.width
		for x in range(canvas.width):
			if canvas.at(x, row) != K_EMPTY:
				first = x
				break
		for x in range(1, first - 1):
			if x % 2 == 0:
				canvas.put(Vector2i(x, row), K_LIGHT)
	return canvas


static func _skid_canvas(frame_index: int) -> GunArt.Canvas:
	# Real recovery after a sprint: a low sand skid with one cyan glint.
	var canvas := GunArt.Canvas.new(SKID_SIZE.x, SKID_SIZE.y)
	match frame_index:
		0:
			_ellipse(canvas, Vector2(7.5, 5.4), 6.0, 1.3, K_BODY)
			canvas.put(Vector2i(4, 4), K_LIGHT)
			canvas.put(Vector2i(10, 4), K_LIGHT)
			canvas.put(Vector2i(7, 4), K_CORE)
			for x in range(3, 12, 2):
				canvas.put(Vector2i(x, 6), K_DARK)
		1:
			_disc(canvas, Vector2(4.0, 4.5), 1.6, K_BODY)
			_disc(canvas, Vector2(10.5, 4.0), 1.8, K_BODY)
			canvas.put(Vector2i(10, 3), K_CORE)
			canvas.put(Vector2i(7, 6), K_DARK)
			canvas.put(Vector2i(8, 6), K_ACCENT)
		_:
			_chip(canvas, Vector2i(3, 4), K_BODY)
			_chip(canvas, Vector2i(10, 3), K_BODY)
			canvas.put(Vector2i(7, 6), K_CORE)
	return canvas


static func _sink_canvas(frame_index: int) -> GunArt.Canvas:
	# BURROW: a sand ring closes over a draining mirror pool.
	var canvas := GunArt.Canvas.new(SINK_SIZE.x, SINK_SIZE.y)
	var widths: Array[float] = [7.0, 5.5, 4.0, 2.5]
	var center := Vector2(8.5, 7.5)
	_ellipse(canvas, center, widths[frame_index], 1.6 - 0.2 * float(frame_index), K_BODY)
	match frame_index:
		0:
			_ellipse(canvas, center + Vector2(0.0, 0.1), 4.5, 0.9, K_CORE)
			_chip(canvas, Vector2i(2, 4), K_BODY)
			_chip(canvas, Vector2i(13, 4), K_BODY)
		1:
			_ellipse(canvas, center + Vector2(0.0, 0.1), 3.0, 0.7, K_CORE)
			_chip(canvas, Vector2i(4, 5), K_BODY)
			_chip(canvas, Vector2i(11, 5), K_BODY)
		2:
			_ellipse(canvas, center + Vector2(0.0, 0.1), 2.0, 0.6, K_DARK)
			canvas.put(Vector2i(8, 7), K_CORE)
		_:
			canvas.put(Vector2i(8, 7), K_LIGHT)
			canvas.put(Vector2i(9, 8), K_ACCENT)
	return canvas


static func _rise_canvas(frame_index: int) -> GunArt.Canvas:
	# EMERGE: a cyan ripple opens the sand and throws a few droplets.
	var canvas := GunArt.Canvas.new(RISE_SIZE.x, RISE_SIZE.y)
	var center := Vector2(8.5, 10.5)
	match frame_index:
		0:
			_ellipse(canvas, center, 3.5, 1.2, K_BODY)
			_ellipse(canvas, center, 1.8, 0.6, K_CORE)
		1:
			_ellipse(canvas, center, 5.5, 1.5, K_BODY)
			_ellipse(canvas, center, 3.5, 0.8, K_CORE)
			canvas.put(Vector2i(6, 6), K_CORE)
			canvas.put(Vector2i(11, 5), K_CORE)
			_chip(canvas, Vector2i(3, 8), K_BODY)
			_chip(canvas, Vector2i(13, 8), K_BODY)
		2:
			_ellipse(canvas, center, 6.5, 1.3, K_BODY)
			for at: Vector2i in [Vector2i(5, 3), Vector2i(12, 2), Vector2i(8, 4)]:
				canvas.put(at, K_CORE)
			_chip(canvas, Vector2i(2, 6), K_BODY)
			_chip(canvas, Vector2i(14, 6), K_BODY)
		_:
			_ellipse(canvas, center, 7.0, 1.0, K_DARK)
			canvas.put(Vector2i(4, 7), K_CORE)
			canvas.put(Vector2i(13, 6), K_CORE)
			canvas.put(Vector2i(6, 9), K_BODY)
			canvas.put(Vector2i(11, 9), K_ACCENT)
	return canvas


static func _splash_canvas(frame_index: int) -> GunArt.Canvas:
	# Pool ACTIVE: crown, tall jet, crown with drops, falling ring; SETTLE is the
	# harmless natural-fade frame (darker, flat, no spray).
	var canvas := GunArt.Canvas.new(SPLASH_SIZE.x, SPLASH_SIZE.y)
	var base := Vector2(4.5, 12.5)
	match frame_index:
		0:
			_ellipse(canvas, base, 3.5, 1.2, K_BODY)
			canvas.put(Vector2i(2, 11), K_LIGHT)
			canvas.put(Vector2i(6, 11), K_LIGHT)
			canvas.put(Vector2i(4, 12), K_CORE)
		1:
			_ellipse(canvas, base, 3.5, 1.2, K_BODY)
			for y in range(3, 12):
				for x in range(3, 6):
					canvas.put(Vector2i(x, y), K_LIGHT if x == 4 else K_BODY)
			canvas.put(Vector2i(4, 2), K_CORE)
			canvas.put(Vector2i(1, 5), K_LIGHT)
			canvas.put(Vector2i(7, 7), K_ACCENT)
		2:
			_ellipse(canvas, base, 3.5, 1.2, K_BODY)
			for at: Vector2i in [Vector2i(2, 9), Vector2i(2, 10), Vector2i(6, 9), Vector2i(6, 10)]:
				canvas.put(at, K_BODY)
			canvas.put(Vector2i(1, 6), K_LIGHT)
			canvas.put(Vector2i(7, 5), K_LIGHT)
			canvas.put(Vector2i(4, 4), K_CORE)
		3:
			_ellipse(canvas, base + Vector2(0.0, 0.3), 3.5, 0.9, K_ACCENT)
			canvas.put(Vector2i(1, 10), K_LIGHT)
			canvas.put(Vector2i(7, 11), K_LIGHT)
		_:
			_ellipse(canvas, base + Vector2(0.0, 0.5), 3.0, 0.7, K_DARK)
			canvas.put(Vector2i(4, 13), K_ACCENT)
	return canvas


static func _canvas(kind: int, frame_index: int) -> GunArt.Canvas:
	match kind:
		Kind.PILGRIM:
			return _pilgrim_canvas(frame_index)
		Kind.AFTERIMAGE:
			return _afterimage_canvas(frame_index)
		Kind.SKID:
			return _skid_canvas(frame_index)
		Kind.SINK:
			return _sink_canvas(frame_index)
		Kind.RISE:
			return _rise_canvas(frame_index)
		Kind.SPLASH:
			return _splash_canvas(frame_index)
	return _rows_canvas(TEAR_ROWS[clampi(frame_index, 0, TEAR_ROWS.size() - 1)])


static func _build_atlas() -> void:
	var entries: Array = []
	for kind: int in [Kind.PILGRIM, Kind.AFTERIMAGE, Kind.SKID, Kind.SINK, Kind.RISE, Kind.SPLASH, Kind.TEAR]:
		for frame_index in range(frame_count(kind)):
			var canvas := _canvas(kind, frame_index)
			for variant in range(variant_count(kind)):
				var drawn := _mirrored(canvas) if variant == 1 else _copy(canvas, canvas.width, canvas.height)
				_outline(drawn)
				entries.append([key_of(kind, variant, frame_index), drawn, colors_for(kind),
					Vector2(float(drawn.width) * 0.5, float(drawn.height))])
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
