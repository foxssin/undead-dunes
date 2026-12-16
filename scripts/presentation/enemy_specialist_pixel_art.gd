extends RefCounted

# ---------------------------------------------------------------------------
# EnemySpecialistPixelArt: original, code-generated pixel art of the Infected
# Jackal, Carrion Vulture and Burrowing Scorpion attacks (specialist pixel effects). No PNG, no
# package file: small palettes and hand-specified recipes (CureArt /
# ReaperPixelArt pattern). Presentation only: nothing here is read by contact,
# damage, timing, budgets, caps or audio. Names no autoload.
#
# GROUND WARNINGS (flat, 0.10 m cells like PixelShadows)
# ONE shared Shader (GROUND_SHADER_CODE). Each enemy owns one ShaderMaterial per
# ground slot (lane / circle) because phase, progress and the committed
# geometry are genuinely per instance; the plane mesh is the shared unit
# SharedGeometry.plane(Vector2.ONE), scaled by its NODE. Nothing is cached per
# value, so continuous widths, lengths, radii and angles cost no texture.
#   COVER RULE (stricter than the 06 cell-centre rule): a cell is drawn when
#   the closed 0.1 m cell square INTERSECTS the exact committed shape, so the
#   drawn staircase always CONTAINS the full footprint and never shrinks it.
#   Maximum overshoot: circle <= one cell diagonal (0.1414 m, inside the
#   strike's own CONTACT_MARGIN of 0.2 m); lane <= 0.05 m per side across
#   (columns centred on the lane axis) and < 0.1 m past the far end. The cells
#   whose outward neighbour is not drawn (the dark outline) straddle the exact
#   geometric edge. The grid lives in SHAPE coordinates: circle cells are
#   anchored on the fixed strike_center (world axes), lane cells on the lane
#   axis (rotated continuously with the snapshotted direction, no octants).
#   covered_circle() / covered_lane() are the CPU mirrors used by the tests.
#   NUMERICS: the shader works in float32 (cell corners k * 0.1 are not exact:
#   16 * 0.1f = 1.6000000238), so the circle test is length <= radius +
#   COVER_EPSILON (10 um = the 0.0001-cell tolerance lane_columns() already
#   uses; ~40 float32 ulps at 2.5 m, ~1/300 000 of a 1280-px view; it can only
#   ADD a cell whose nearest point is within 10 um of the disc, never remove
#   one). CLOSED-EDGE CONVENTION: the staircase is the union of CLOSED cell
#   squares, so a point lying (within COVER_EPSILON) on a shared cell edge is
#   covered when ANY cell touching it is drawn; circle_point_covered() /
#   lane_point_covered() test exactly that (e.g. the far lane end along ==
#   length lies on the top edge of the last drawn row).
#   PHASES (CPU-set uniforms, no TIME):
#     WARNING    full footprint from the first frame: dark outline + bright rim
#                + faint motif (Jackal chevrons, Vulture crosshair, Scorpion
#                ripples); a progressive fill (lane from the start, circle from
#                the centre) with a pale countdown front
#     COMMITTED  Jackal sprint: the whole lane lit, hot rim, no countdown
#     ACTIVE     the strike: hot rim and cracks spreading over 3 frames
#     REMNANT    harmless: sand-coloured scattered cells, no outline, no red
#   The Vulture approach lane uses a dashed, rim-less style (a flight path,
#   never a danger zone).
#   STYLE_GRAVE_CIRCLE (the Necromancer's raise warning, drawn by
#   scripts/director/necromancer_controller.gd): the same circle cover rule in
#   a small jade palette with a chunky grave-cross motif. It announces where a
#   Walker will rise; it is never a damage zone.
#
# UPRIGHT ATLAS (camera-facing, 0.055 m per texel like the drops; alpha 0/1,
# alpha-scissor through GunslingerArt's atlas shader; a one-texel dark tinted
# outline around every painted shape; <= 6 colours per family)
#   SCRATCH  Jackal sprint: claw scratch + sand puff, 3 frames, foot pivot
#   BURST    Vulture landing: low sand ring burst, 4 frames, foot pivot
#   MOUND    Scorpion underground: sand hump, REST / SHAKE, foot pivot
#   PEBBLE   Scorpion tunnel trail: loose grains, 3 frames, foot pivot
#   CHIPS    Scorpion emergence: coarse sand chips, 4 frames, foot pivot
#   STING    Scorpion strike: sting tip + ground cut, 3 frames, foot pivot
#
# CACHES: 1 atlas, 1 upright material, 1 quad, 1 ground shader. Per enemy: its
# own ground materials (<= 2) and one small MultiMesh (EnemySpecialistPixelFx).
# ---------------------------------------------------------------------------

const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")

enum Kind { SCRATCH, BURST, MOUND, PEBBLE, CHIPS, STING }
# Timed upright effects (records of EnemySpecialistPixelFx).
enum Effect { SCRATCH, BURST, PEBBLE, CHIPS, STING }

const FAMILY_JACKAL := 0
const FAMILY_VULTURE := 1
const FAMILY_SCORPION := 2

const STYLE_JACKAL_LANE := 0
const STYLE_VULTURE_LANE := 1
const STYLE_VULTURE_CIRCLE := 2
const STYLE_SCORPION_CIRCLE := 3
const STYLE_GRAVE_CIRCLE := 4

const SHAPE_LANE := 0
const SHAPE_CIRCLE := 1

const PHASE_HIDDEN := -1
const PHASE_WARNING := 0
const PHASE_COMMITTED := 1
const PHASE_ACTIVE := 2
const PHASE_REMNANT := 3

const PIXEL_SIZE := 0.055
const CELL_SIZE := 0.1
const COVER_MAX_CIRCLE := 0.1415
const COVER_MAX_LANE_SIDE := 0.05
const COVER_MAX_LANE_END := 0.1
# Sub-texel numerical tolerance of the COVER RULE (metres; see NUMERICS).
const COVER_EPSILON := 0.00001
const GROUND_PRIORITY := -1
const ATLAS_WIDTH := 128
const GUTTER := 1
const FRAME := 1.0 / 12.0
const ACTIVE_FRAMES := 3
const REMNANT_FRAMES := 3
const MOUND_REST := 0
const MOUND_SHAKE := 1

const K_EMPTY := 0
const K_OUTLINE := 1
const K_DARK := 2
const K_BODY := 3
const K_LIGHT := 4
const K_CORE := 5
const K_ACCENT := 6

const CLEAR := Color(0.0, 0.0, 0.0, 0.0)
# Desaturated sand (never the friendly gold, never the danger reds).
const SAND_COLORS := [CLEAR, Color(0.26, 0.15, 0.07), Color(0.52, 0.36, 0.18), Color(0.76, 0.60, 0.36),
	Color(0.90, 0.79, 0.55), Color(0.98, 0.92, 0.74), Color(0.40, 0.27, 0.16)]
# Scorpion sting: chitin, venom amber-red, pale tip.
const STING_COLORS := [CLEAR, Color(0.16, 0.06, 0.04), Color(0.42, 0.20, 0.10), Color(0.86, 0.36, 0.12),
	Color(1.0, 0.70, 0.35), Color(1.0, 0.94, 0.80), Color(0.42, 0.20, 0.10)]
# Ground palettes: [outline, base, fill, rim, hot, sand dark, sand].
const JACKAL_GROUND := [Color(0.24, 0.03, 0.05), Color(0.50, 0.06, 0.07), Color(0.86, 0.20, 0.08),
	Color(1.0, 0.38, 0.16), Color(1.0, 0.78, 0.60), Color(0.50, 0.37, 0.22), Color(0.72, 0.60, 0.42)]
const VULTURE_GROUND := [Color(0.22, 0.03, 0.08), Color(0.48, 0.05, 0.12), Color(0.86, 0.16, 0.20),
	Color(1.0, 0.30, 0.28), Color(1.0, 0.80, 0.72), Color(0.50, 0.37, 0.22), Color(0.72, 0.60, 0.42)]
const SCORPION_GROUND := [Color(0.26, 0.08, 0.02), Color(0.55, 0.20, 0.04), Color(0.95, 0.45, 0.08),
	Color(1.0, 0.56, 0.12), Color(1.0, 0.86, 0.50), Color(0.50, 0.37, 0.22), Color(0.72, 0.60, 0.42)]
# Necromancer grave: deep jade outline, jade fill, pale jade rim, bone-white
# front, grave soil for the remnant (matches the Necropolis jade material).
const GRAVE_GROUND := [Color(0.04, 0.16, 0.12), Color(0.08, 0.34, 0.24), Color(0.16, 0.58, 0.40),
	Color(0.38, 0.86, 0.62), Color(0.86, 0.96, 0.84), Color(0.20, 0.17, 0.14), Color(0.34, 0.30, 0.24)]
# Fixed blend alphas per ground key (shader K_* order 1..8).
const GROUND_ALPHAS := [0.9, 0.42, 0.58, 0.88, 0.92, 0.5, 0.5, 0.22]

const SCRATCH_SIZE := Vector2i(11, 7)
const BURST_SIZE := Vector2i(21, 11)
const MOUND_SIZE := Vector2i(15, 8)
const PEBBLE_SIZE := Vector2i(7, 5)
const CHIPS_SIZE := Vector2i(17, 13)
const STING_SIZE := Vector2i(13, 12)

const GROUND_SHADER_CODE := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, blend_mix, depth_draw_never;
// Enemy specialist ground warning (enemy_specialist_pixel_art.gd GROUND
// WARNINGS). A 0.1 m cell is drawn when the closed cell square intersects the
// exact committed lane / circle (COVER RULE). No TIME: phase, progress and
// frame are written by the CPU from the enemy's physics clock.
uniform int shape = 1;
uniform int style = 0;
uniform int phase = -1;
uniform int frame = 0;
uniform float progress = 0.0;
uniform vec2 half_size = vec2(1.0, 1.0);
uniform float radius = 1.6;
uniform float lane_half_width = 0.5;
uniform float lane_length = 8.0;
uniform vec3 c_outline : source_color = vec3(0.24, 0.03, 0.05);
uniform vec3 c_base : source_color = vec3(0.5, 0.06, 0.07);
uniform vec3 c_fill : source_color = vec3(0.86, 0.2, 0.08);
uniform vec3 c_rim : source_color = vec3(1.0, 0.38, 0.16);
uniform vec3 c_hot : source_color = vec3(1.0, 0.78, 0.6);
uniform vec3 c_sand_dark : source_color = vec3(0.5, 0.37, 0.22);
uniform vec3 c_sand : source_color = vec3(0.72, 0.6, 0.42);
uniform vec4 alphas_a = vec4(0.9, 0.42, 0.58, 0.88);
uniform vec4 alphas_b = vec4(0.92, 0.5, 0.5, 0.22);
const float CELL = 0.1;
// Sub-texel float32 tolerance; equals COVER_EPSILON of the CPU mirror.
const float COVER_EPS = 0.00001;
varying vec2 local_m;

void vertex() {
	local_m = VERTEX.xz * half_size * 2.0;
}

float columns() {
	return max(1.0, ceil(lane_half_width * 2.0 / CELL - 0.0001));
}

ivec2 cell_of(vec2 p) {
	if (shape == 0) {
		float along = lane_length * 0.5 - p.y;
		return ivec2(int(floor((p.x + columns() * CELL * 0.5) / CELL)), int(floor(along / CELL)));
	}
	return ivec2(floor(p / CELL));
}

bool covered(ivec2 c) {
	if (shape == 0) {
		return c.x >= 0 && float(c.x) < columns() && c.y >= 0 && float(c.y) * CELL < lane_length;
	}
	vec2 lo = vec2(c) * CELL;
	vec2 q = clamp(vec2(0.0), lo, lo + vec2(CELL));
	return length(q) <= radius + COVER_EPS;
}

float cell_noise(ivec2 c) {
	uvec2 q = uvec2(c + ivec2(32768));
	uint h = (q.x * 1597334677u) ^ (q.y * 3812015801u);
	h = (h ^ (h >> 15u)) * 2246822519u;
	h = h ^ (h >> 13u);
	return float(h & 1023u) / 1023.0;
}

void fragment() {
	if (phase < 0) {
		discard;
	}
	ivec2 c = cell_of(local_m);
	if (!covered(c)) {
		discard;
	}
	bool edge = !covered(c + ivec2(1, 0)) || !covered(c - ivec2(1, 0)) || !covered(c + ivec2(0, 1))
		|| !covered(c - ivec2(0, 1));
	bool rim = !edge && (!covered(c + ivec2(2, 0)) || !covered(c - ivec2(2, 0)) || !covered(c + ivec2(0, 2))
		|| !covered(c - ivec2(0, 2)));
	float h = cell_noise(c);
	bool checker = ((c.x + c.y) & 1) == 0;
	vec2 m;
	float t;
	float scale;
	if (shape == 0) {
		m = vec2((float(c.x) + 0.5) * CELL - columns() * CELL * 0.5, (float(c.y) + 0.5) * CELL);
		scale = max(lane_length, 0.001);
		t = m.y / scale;
	} else {
		m = (vec2(c) + vec2(0.5)) * CELL;
		scale = max(radius, 0.001);
		t = length(m) / scale;
	}
	int key = 0;
	if (phase == 3) {
		float cut = frame <= 0 ? 0.55 : (frame == 1 ? 0.75 : 0.9);
		if (h > cut) {
			key = checker ? 6 : 7;
		}
	} else if (phase == 2) {
		float reach = frame <= 0 ? 0.45 : (frame == 1 ? 0.8 : 1.2);
		bool spoke = shape == 1 && abs(sin(atan(m.y, m.x) * 3.0)) < 0.2;
		if (edge) {
			key = 1;
		} else if (rim) {
			key = 5;
		} else if ((h > 0.62 || spoke) && t <= reach) {
			key = 5;
		} else {
			key = checker ? 4 : 3;
		}
	} else if (phase == 1) {
		if (edge) {
			key = 1;
		} else if (rim) {
			key = 5;
		} else {
			key = checker ? 3 : 4;
		}
	} else {
		bool filled = t <= progress;
		bool front = filled && t > progress - CELL / scale;
		if (style == 1) {
			bool dash = (c.y / 3) % 2 == 0 && abs(m.x) < lane_half_width * 0.75;
			if (dash) {
				key = filled ? 2 : 8;
			}
		} else if (edge) {
			key = 1;
		} else if (rim) {
			key = 4;
		} else if (front) {
			key = 5;
		} else if (filled) {
			key = 3;
		} else {
			bool motif;
			if (style == 0) {
				float d = abs(float(c.x) - (columns() - 1.0) * 0.5);
				motif = mod(float(c.y) + floor(d), 6.0) < 1.0;
			} else if (style == 2) {
				motif = abs(m.x) < CELL || abs(m.y) < CELL;
			} else if (style == 4) {
				// Grave cross: a two-cell upright and a crossbar near its head.
				motif = (abs(m.x) < CELL && abs(m.y) < radius * 0.62)
					|| (abs(m.y + radius * 0.22) < CELL && abs(m.x) < radius * 0.38);
			} else {
				motif = mod(floor(length(m) / 0.3), 2.0) < 0.5 && checker;
			}
			if (motif) {
				key = 2;
			} else if (checker) {
				key = 8;
			}
		}
	}
	if (key == 0) {
		discard;
	}
	vec3 color = c_base;
	float alpha = alphas_b.w;
	if (key == 1) {
		color = c_outline;
		alpha = alphas_a.x;
	} else if (key == 2) {
		color = c_base;
		alpha = alphas_a.y;
	} else if (key == 3) {
		color = c_fill;
		alpha = alphas_a.z;
	} else if (key == 4) {
		color = c_rim;
		alpha = alphas_a.w;
	} else if (key == 5) {
		color = c_hot;
		alpha = alphas_b.x;
	} else if (key == 6) {
		color = c_sand_dark;
		alpha = alphas_b.y;
	} else if (key == 7) {
		color = c_sand;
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


static func ground_palette(style: int) -> Array:
	match style:
		STYLE_VULTURE_LANE, STYLE_VULTURE_CIRCLE:
			return VULTURE_GROUND
		STYLE_SCORPION_CIRCLE:
			return SCORPION_GROUND
		STYLE_GRAVE_CIRCLE:
			return GRAVE_GROUND
	return JACKAL_GROUND


static func new_ground_material(style: int) -> ShaderMaterial:
	# ONE per ground slot of one enemy, made once when the enemy is built.
	var material := ShaderMaterial.new()
	material.shader = ground_shader()
	material.render_priority = GROUND_PRIORITY
	var palette := ground_palette(style)
	var names: Array[StringName] = [&"c_outline", &"c_base", &"c_fill", &"c_rim", &"c_hot", &"c_sand_dark", &"c_sand"]
	for index in range(names.size()):
		material.set_shader_parameter(names[index], palette[index])
	material.set_shader_parameter(&"alphas_a", Vector4(GROUND_ALPHAS[0], GROUND_ALPHAS[1], GROUND_ALPHAS[2], GROUND_ALPHAS[3]))
	material.set_shader_parameter(&"alphas_b", Vector4(GROUND_ALPHAS[4], GROUND_ALPHAS[5], GROUND_ALPHAS[6], GROUND_ALPHAS[7]))
	material.set_shader_parameter(&"style", style)
	material.set_shader_parameter(&"shape", SHAPE_CIRCLE if style == STYLE_VULTURE_CIRCLE or style == STYLE_SCORPION_CIRCLE \
		or style == STYLE_GRAVE_CIRCLE else SHAPE_LANE)
	# Every per-instance uniform starts explicit (hidden, empty geometry).
	material.set_shader_parameter(&"phase", PHASE_HIDDEN)
	material.set_shader_parameter(&"frame", 0)
	material.set_shader_parameter(&"progress", 0.0)
	material.set_shader_parameter(&"half_size", Vector2.ONE)
	material.set_shader_parameter(&"radius", 0.0)
	material.set_shader_parameter(&"lane_half_width", 0.0)
	material.set_shader_parameter(&"lane_length", 0.0)
	ground_materials_made += 1
	return material


static func lane_columns(half_width: float) -> int:
	return maxi(1, ceili(maxf(half_width, 0.0) * 2.0 / CELL_SIZE - 0.0001))


static func circle_half_extent(radius: float) -> float:
	# Every cell intersecting the disc lies within radius + one cell diagonal.
	return maxf(radius, 0.0) + 2.0 * CELL_SIZE


static func lane_half_extent(half_width: float, length: float) -> Vector2:
	return Vector2(float(lane_columns(half_width)) * CELL_SIZE * 0.5 + CELL_SIZE, maxf(length, 0.0) * 0.5 + 2.0 * CELL_SIZE)


static func covered_circle(grid_cell: Vector2i, radius: float) -> bool:
	# CPU mirror of the shader's covered() for a circle (grid_cell in shape coords).
	var low := Vector2(grid_cell) * CELL_SIZE
	var nearest := Vector2.ZERO.clamp(low, low + Vector2(CELL_SIZE, CELL_SIZE))
	return nearest.length() <= radius + COVER_EPSILON


static func covered_lane(grid_cell: Vector2i, half_width: float, length: float) -> bool:
	# CPU mirror for a lane: grid_cell.x = column across, grid_cell.y = row along.
	return grid_cell.x >= 0 and grid_cell.x < lane_columns(half_width) and grid_cell.y >= 0 and float(grid_cell.y) * CELL_SIZE < length


static func edge_cells(value: float) -> Array[int]:
	# CLOSED-EDGE CONVENTION: the cell indices whose closed [k, k+1] * CELL
	# interval contains value (within COVER_EPSILON): one inside a cell, two
	# on a shared edge.
	var result: Array[int] = [floori((value - COVER_EPSILON) / CELL_SIZE)]
	var upper := floori((value + COVER_EPSILON) / CELL_SIZE)
	if upper != result[0]:
		result.append(upper)
	return result


static func circle_point_covered(offset: Vector2, radius: float) -> bool:
	# Is this shape-space point inside the drawn staircase (closed cells)?
	for cx in edge_cells(offset.x):
		for cy in edge_cells(offset.y):
			if covered_circle(Vector2i(cx, cy), radius):
				return true
	return false


static func lane_point_covered(across: float, along: float, half_width: float, length: float) -> bool:
	var shifted := across + float(lane_columns(half_width)) * CELL_SIZE * 0.5
	for cx in edge_cells(shifted):
		for cy in edge_cells(along):
			if covered_lane(Vector2i(cx, cy), half_width, length):
				return true
	return false


static func lane_cell_of(across: float, along: float, half_width: float) -> Vector2i:
	var columns := float(lane_columns(half_width))
	return Vector2i(floori((across + columns * CELL_SIZE * 0.5) / CELL_SIZE), floori(along / CELL_SIZE))


static func circle_cell_of(offset: Vector2) -> Vector2i:
	return Vector2i(floori(offset.x / CELL_SIZE), floori(offset.y / CELL_SIZE))


static func lane_basis(direction: Vector3, half: Vector2) -> Basis:
	# Local -Z along the snapshotted direction (continuous yaw), scaled to the
	# plane's full extent.
	var flat := Vector3(direction.x, 0.0, direction.z)
	var yaw := atan2(-flat.x, -flat.z) if flat.length_squared() > 0.000001 else 0.0
	return Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(half.x * 2.0, 1.0, half.y * 2.0))


# ------------------------------------------------------------ upright atlas --

static func key_of(kind: int, frame: int) -> int:
	return kind * 8 + frame


static func frame_count(kind: int) -> int:
	match kind:
		Kind.BURST, Kind.CHIPS:
			return 4
		Kind.MOUND:
			return 2
	return 3


static func kind_of(effect: int) -> int:
	match effect:
		Effect.BURST:
			return Kind.BURST
		Effect.PEBBLE:
			return Kind.PEBBLE
		Effect.CHIPS:
			return Kind.CHIPS
		Effect.STING:
			return Kind.STING
	return Kind.SCRATCH


static func effect_timeline(effect: int) -> Array[float]:
	# Seconds per frame on the owning enemy's physics clock (12 fps steps).
	var result: Array[float] = []
	match effect:
		Effect.SCRATCH:
			result.assign([FRAME, FRAME, FRAME * 2.0])
		Effect.PEBBLE:
			result.assign([FRAME * 3.0, FRAME * 3.0, FRAME * 3.0])
		Effect.BURST, Effect.CHIPS:
			result.assign([FRAME, FRAME, FRAME, FRAME])
		_:
			result.assign([FRAME, FRAME, FRAME])
	return result


static func effect_seconds(effect: int) -> float:
	var total := 0.0
	for seconds in effect_timeline(effect):
		total += seconds
	return total


static func frame_at(durations: Array[float], age: float) -> int:
	return GunArt.frame_at(durations, age)


static func ground_frame(age: float, frames: int) -> int:
	# Active / remnant ground frame at 12 fps; -1 once a timeline has ended.
	if not is_finite(age) or age < 0.0:
		return 0
	var index := floori(age / FRAME)
	return index if index < frames else -1


static func colors_for(kind: int) -> Array:
	return STING_COLORS if kind == Kind.STING else SAND_COLORS


static func atlas_texture() -> Texture2D:
	if _atlas == null:
		_build_atlas()
	return _atlas


static func atlas_image() -> Image:
	atlas_texture()
	return _atlas_image


static func cell(kind: int, frame: int) -> Array:
	atlas_texture()
	var entry: Variant = _cells.get(key_of(kind, frame))
	return entry as Array if entry is Array else []


static func cell_image(kind: int, frame: int) -> Image:
	var entry := cell(kind, frame)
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


# ---------------------------------------------------------------- canvases --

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
	# A coarse 2x2 sand chip with a light top-left texel.
	canvas.put(at, K_LIGHT)
	canvas.put(at + Vector2i(1, 0), key)
	canvas.put(at + Vector2i(0, 1), key)
	canvas.put(at + Vector2i(1, 1), K_DARK)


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


static func _scratch_canvas(frame: int) -> GunArt.Canvas:
	# Jackal sprint: a kicked puff over three claw streaks.
	var canvas := GunArt.Canvas.new(SCRATCH_SIZE.x, SCRATCH_SIZE.y)
	match frame:
		0:
			_disc(canvas, Vector2(5.5, 3.6), 1.7, K_BODY)
			canvas.put(Vector2i(5, 2), K_LIGHT)
			canvas.put(Vector2i(4, 3), K_CORE)
			for x: int in [3, 5, 7]:
				canvas.put(Vector2i(x, 5), K_DARK)
		1:
			_disc(canvas, Vector2(3.6, 3.2), 1.3, K_BODY)
			_disc(canvas, Vector2(7.4, 2.8), 1.2, K_LIGHT)
			for x: int in [3, 5, 7]:
				canvas.put(Vector2i(x, 5), K_DARK)
				canvas.put(Vector2i(x + 1, 5), K_ACCENT)
		_:
			for x: int in [2, 4, 6, 8]:
				canvas.put(Vector2i(x, 5), K_DARK)
			canvas.put(Vector2i(7, 2), K_BODY)
	_outline(canvas)
	return canvas


static func _burst_canvas(frame: int) -> GunArt.Canvas:
	# Vulture landing: a low, wide sand ring thrown out from the impact point.
	var canvas := GunArt.Canvas.new(BURST_SIZE.x, BURST_SIZE.y)
	match frame:
		0:
			_ellipse(canvas, Vector2(10.5, 8.6), 7.5, 1.6, K_BODY)
			_ellipse(canvas, Vector2(10.5, 8.8), 4.0, 0.9, K_DARK)
			for x: int in [4, 8, 13, 17]:
				canvas.put(Vector2i(x, 7), K_LIGHT)
		1:
			_disc(canvas, Vector2(4.5, 7.0), 2.2, K_BODY)
			_disc(canvas, Vector2(16.5, 7.0), 2.2, K_BODY)
			canvas.put(Vector2i(4, 6), K_CORE)
			canvas.put(Vector2i(16, 6), K_CORE)
			for x in range(7, 15):
				canvas.put(Vector2i(x, 9), K_DARK if x % 2 == 0 else K_ACCENT)
		2:
			_disc(canvas, Vector2(3.5, 5.0), 1.6, K_BODY)
			_disc(canvas, Vector2(17.5, 5.0), 1.6, K_BODY)
			_chip(canvas, Vector2i(7, 3), K_BODY)
			_chip(canvas, Vector2i(12, 2), K_BODY)
			canvas.put(Vector2i(3, 4), K_LIGHT)
			canvas.put(Vector2i(17, 4), K_LIGHT)
		_:
			for at: Vector2i in [Vector2i(3, 8), Vector2i(7, 6), Vector2i(13, 6), Vector2i(17, 8)]:
				canvas.put(at, K_DARK)
				canvas.put(at + Vector2i(1, 0), K_BODY)
	_outline(canvas)
	return canvas


static func _mound_canvas(frame: int) -> GunArt.Canvas:
	# Scorpion underground: a low sand hump; SHAKE moves the crest and throws
	# a few grains.
	var canvas := GunArt.Canvas.new(MOUND_SIZE.x, MOUND_SIZE.y)
	var crest := 7.5 if frame == MOUND_REST else 8.5
	_ellipse(canvas, Vector2(crest, 6.4), 6.0, 3.6, K_BODY)
	for x in range(2, 13):
		canvas.put(Vector2i(x, 6), K_DARK if x % 3 == 0 else K_BODY)
	canvas.put(Vector2i(int(crest) - 1, 3), K_LIGHT)
	canvas.put(Vector2i(int(crest), 3), K_LIGHT)
	canvas.put(Vector2i(int(crest) + 2, 4), K_CORE)
	canvas.put(Vector2i(4, 5), K_ACCENT)
	if frame == MOUND_SHAKE:
		canvas.put(Vector2i(4, 1), K_DARK)
		canvas.put(Vector2i(12, 2), K_DARK)
	_outline(canvas)
	return canvas


static func _pebble_canvas(frame: int) -> GunArt.Canvas:
	var canvas := GunArt.Canvas.new(PEBBLE_SIZE.x, PEBBLE_SIZE.y)
	match frame:
		0:
			canvas.put(Vector2i(2, 3), K_BODY)
			canvas.put(Vector2i(3, 3), K_LIGHT)
			canvas.put(Vector2i(4, 3), K_DARK)
			canvas.put(Vector2i(3, 2), K_BODY)
		1:
			canvas.put(Vector2i(2, 3), K_DARK)
			canvas.put(Vector2i(4, 3), K_BODY)
		_:
			canvas.put(Vector2i(3, 3), K_DARK)
	_outline(canvas)
	return canvas


static func _chips_canvas(frame: int) -> GunArt.Canvas:
	# Scorpion emergence: coarse chips burst up from a ground crack.
	var canvas := GunArt.Canvas.new(CHIPS_SIZE.x, CHIPS_SIZE.y)
	match frame:
		0:
			for x in range(3, 14):
				canvas.put(Vector2i(x, 10), K_DARK if x % 2 == 0 else K_ACCENT)
			_chip(canvas, Vector2i(5, 8), K_BODY)
			_chip(canvas, Vector2i(10, 8), K_BODY)
			canvas.put(Vector2i(8, 9), K_CORE)
		1:
			for at: Vector2i in [Vector2i(3, 6), Vector2i(7, 4), Vector2i(11, 5), Vector2i(13, 8)]:
				_chip(canvas, at, K_BODY)
			for x in range(5, 12):
				canvas.put(Vector2i(x, 10), K_DARK)
		2:
			for at: Vector2i in [Vector2i(2, 4), Vector2i(7, 1), Vector2i(12, 2), Vector2i(14, 6)]:
				_chip(canvas, at, K_BODY)
			canvas.put(Vector2i(9, 9), K_BODY)
			canvas.put(Vector2i(6, 9), K_LIGHT)
		_:
			for at: Vector2i in [Vector2i(2, 9), Vector2i(6, 7), Vector2i(11, 8), Vector2i(14, 10)]:
				canvas.put(at, K_DARK)
				canvas.put(at + Vector2i(1, 0), K_BODY)
	_outline(canvas)
	return canvas


static func _sting_canvas(frame: int) -> GunArt.Canvas:
	# Scorpion strike: the sting tip stabbing into the sand and a short cut.
	var canvas := GunArt.Canvas.new(STING_SIZE.x, STING_SIZE.y)
	match frame:
		0:
			for y in range(2, 9):
				canvas.put(Vector2i(6, y), K_BODY if y > 3 else K_LIGHT)
			canvas.put(Vector2i(6, 1), K_CORE)
			canvas.put(Vector2i(5, 7), K_DARK)
			canvas.put(Vector2i(7, 7), K_DARK)
			for x in range(3, 10):
				canvas.put(Vector2i(x, 9), K_DARK)
		1:
			for index in range(7):
				canvas.put(Vector2i(3 + index, 9 - (index % 2)), K_LIGHT if index % 3 == 1 else K_BODY)
			canvas.put(Vector2i(6, 7), K_CORE)
			canvas.put(Vector2i(4, 6), K_BODY)
			canvas.put(Vector2i(8, 6), K_BODY)
			canvas.put(Vector2i(6, 10), K_DARK)
		_:
			for x in range(4, 9):
				canvas.put(Vector2i(x, 9), K_DARK)
			canvas.put(Vector2i(6, 8), K_BODY)
	_outline(canvas)
	return canvas


static func _canvas(kind: int, frame: int) -> GunArt.Canvas:
	match kind:
		Kind.BURST:
			return _burst_canvas(frame)
		Kind.MOUND:
			return _mound_canvas(frame)
		Kind.PEBBLE:
			return _pebble_canvas(frame)
		Kind.CHIPS:
			return _chips_canvas(frame)
		Kind.STING:
			return _sting_canvas(frame)
	return _scratch_canvas(frame)


static func _build_atlas() -> void:
	# [key, Canvas, colours, pivot]; every cell uses the foot pivot (bottom
	# centre texel row sits on the ground point).
	var entries: Array = []
	for kind: int in [Kind.SCRATCH, Kind.BURST, Kind.MOUND, Kind.PEBBLE, Kind.CHIPS, Kind.STING]:
		for frame in range(frame_count(kind)):
			var canvas := _canvas(kind, frame)
			entries.append([key_of(kind, frame), canvas, colors_for(kind), Vector2(float(canvas.width) * 0.5, float(canvas.height))])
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
