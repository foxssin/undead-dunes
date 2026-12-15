extends RefCounted

# ---------------------------------------------------------------------------
# AbominationPixelArt: original, code-generated pixel art of the Dune
# Abomination's CHARGE, BURROW/EMERGE relocation and GRAVE QUAKE (Abomination pixel effects).
# No PNG, no package file: small palettes and hand-specified recipes (the
# CureArt / EnemySpecialistPixelArt pattern). Presentation only: nothing here
# is read by contact, damage, timing, caps, scheduling or audio. Names no
# autoload; safe to preload early.
#
# GROUND (flat, 0.10 m cells like PixelShadows; ONE shared Shader)
#   SHAPE_LANE  the committed charge lane: the EXACT rectangle the boss script
#               reports (start = aim_origin - dir * half_width, length =
#               get_lane_length(), half width = get_lane_half_width(); the
#               rectangle the old box lane covered). COVER RULE as in EnemySpecialistPixelArt: a
#               cell is drawn when its closed square intersects the rectangle,
#               so the staircase CONTAINS the footprint (<= 0.05 m per side,
#               < 0.1 m past the far end) and never shrinks or moves it.
#   SHAPE_ARC   one Grave Quake piece (HazardShape ARC). contact_margin is 0,
#               so here NOTHING may grow: the fragment is discarded unless the
#               EXACT model test passes (inner <= r <= outer, angle inside the
#               sweep, inside the clip rect) - the same test as
#               HazardShape.contains_xz, evaluated per fragment in the hazard
#               node's local space (anchor = origin; no chord, no polygon).
#               The 0.1 m cells only pick COLOURS (outline / rim / cracks),
#               and are cut at the exact boundary. arc_inside() / arc_depth()
#               are the CPU mirrors used by the tests.
#   PHASES (CPU-set uniforms, never TIME)
#     lane  WARNING    full footprint from the first WINDUP frame: dark outline,
#                      bright rim, faint drag-furrow motif, progressive fill
#                      from the start with a pale countdown front
#           COMMITTED  the REAL sprint: whole lane lit, hot rim, bright furrows
#                      stepping forward (frame from the boss's physics clock)
#     arc   WARNING    exact band from its first frame: outline + rim + faint
#                      earth; dark cracks grow in 5 stages from the middle row;
#                      in the last 40 % they glow on alternating 12 fps frames
#           ACTIVE     heaved green-lit earth, glowing cracks, hot rim
#           FADING     harmless rubble: sand tones only, no outline, no green
#
# UPRIGHT ATLAS (camera-facing, 0.055 m per texel like the drops; alpha 0/1
# through GunslingerArt's alpha-scissor atlas shader; one-texel dark tinted
# outline around every painted shape; <= 6 colours per family + clear)
#   PUFF      charge sand puff + claw-drag scratch, 4 frames   (SAND)
#   STOMP     ATTACK-entry dust wave, 3 frames                (SAND)
#   SINK      burrow: chips falling into a funnel, 5 frames    (SAND)
#   RISE      emerge: crack, chips thrown up and falling, 5    (SAND)
#             SINK / RISE are 63 texels wide: a low sand ridge around the
#             emergence perimeter plus coarse rim chips 1.21-1.65 m beside
#             the root on BOTH sides from the first frame (outside the body),
#             the old central funnel / crack art on the centre column.
#   SLAB      quake earth slab, 3 shapes x 5 frames: bump, half, full,
#             broken, rubble                                   (EARTH)
#   FRAGMENT  quake stone chip arc, 3 frames                   (EARTH)
# Every cell's pivot is its foot (bottom centre texel row on the ground point).
#
# CACHES: 1 atlas, 1 upright material, 1 quad, 1 ground shader, the shared
# unit plane. Per boss: one lane material + one MultiMesh; per quake piece:
# one ground material + one MultiMesh (built once with the hazard node).
# ---------------------------------------------------------------------------

const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")

enum Kind { PUFF, STOMP, SINK, RISE, SLAB, FRAGMENT }

const SHAPE_LANE := 0
const SHAPE_ARC := 1

const PHASE_HIDDEN := -1
const PHASE_WARNING := 0
const PHASE_COMMITTED := 1
const PHASE_ACTIVE := 2
const PHASE_FADING := 3

const PIXEL_SIZE := 0.055
const CELL_SIZE := 0.1
const FRAME := 1.0 / 12.0
const WARN_STAGES := 5
const ACTIVE_FRAMES := 4
const FADE_FRAMES := 3
const LANE_FRAMES := 8
const SLAB_VARIANTS := 3
const SLAB_BUMP := 0
const SLAB_HALF := 1
const SLAB_FULL := 2
const SLAB_BROKEN := 3
const SLAB_RUBBLE := 4
const COVER_EPSILON := 0.00001
const GROUND_PRIORITY := -1
const ATLAS_WIDTH := 128
const GUTTER := 1

const K_EMPTY := 0
const K_OUTLINE := 1
const K_DARK := 2
const K_BODY := 3
const K_LIGHT := 4
const K_CORE := 5
const K_ACCENT := 6

const CLEAR := Color(0.0, 0.0, 0.0, 0.0)
# Dune sand of the boss (warmer and darker outline than EnemySpecialistPixelArt's palette).
const SAND_COLORS := [CLEAR, Color(0.24, 0.13, 0.06), Color(0.50, 0.34, 0.17), Color(0.74, 0.58, 0.34),
	Color(0.89, 0.77, 0.52), Color(0.97, 0.90, 0.70), Color(0.36, 0.24, 0.13)]
# Grave earth: olive-black outline, earth tones, one ash-green glow (the quake).
const EARTH_COLORS := [CLEAR, Color(0.14, 0.11, 0.05), Color(0.33, 0.26, 0.15), Color(0.52, 0.42, 0.26),
	Color(0.70, 0.60, 0.40), Color(0.86, 1.0, 0.56), Color(0.55, 0.78, 0.30)]
# Ground palettes: [outline, base, fill, rim, hot, sand dark / crack, sand].
const LANE_GROUND := [Color(0.26, 0.04, 0.03), Color(0.52, 0.08, 0.05), Color(0.90, 0.24, 0.08),
	Color(1.0, 0.42, 0.16), Color(1.0, 0.80, 0.58), Color(0.50, 0.37, 0.22), Color(0.72, 0.60, 0.42)]
const QUAKE_GROUND := [Color(0.12, 0.10, 0.04), Color(0.30, 0.25, 0.13), Color(0.46, 0.56, 0.22),
	Color(0.62, 0.86, 0.34), Color(0.90, 1.0, 0.62), Color(0.10, 0.08, 0.04), Color(0.62, 0.52, 0.34)]
# Fixed blend alphas per ground key (shader keys 1..8).
const GROUND_ALPHAS := [0.9, 0.42, 0.62, 0.9, 0.94, 0.8, 0.55, 0.24]

const PUFF_SIZE := Vector2i(13, 9)
const STOMP_SIZE := Vector2i(19, 9)
# SINK / RISE are the ground bursts AROUND the emergence perimeter: 63 texels
# (3.465 m) wide at the unchanged 0.055 m texel, pivot on the centre column, so
# their rim debris lies 1.21-1.65 m beside the root, OUTSIDE the boss capsule
# (radius 1.1 m) and the rising body's silhouette. The old 19-texel (1.045 m)
# canvases lay wholly inside the capsule and were entirely hidden behind the
# body at natural ground depth. BURST_SHIFT moves the old central art onto the
# new centre column (old pivot 9.5 -> 31.5). Rim chips are painted on the LEFT
# rim at canvas x <= BURST_RIM_INNER - 1 (2x2 chip reaches x <= 9, centre
# lateral >= 1.21 m) and mirrored onto the right rim.
const SINK_SIZE := Vector2i(63, 12)
const RISE_SIZE := Vector2i(63, 14)
const BURST_SHIFT := 22
const BURST_RIM_INNER := 9
const SLAB_SIZE := Vector2i(13, 11)
const FRAGMENT_SIZE := Vector2i(7, 7)

const GROUND_SHADER_CODE := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, blend_mix, depth_draw_never;
// Dune Abomination ground art (abomination_pixel_art.gd GROUND). No TIME:
// phase / frame / progress are written by the CPU from gameplay clocks.
uniform int shape = 0;
uniform int phase = -1;
uniform int frame = 0;
uniform int tremble = 0;
uniform float progress = 0.0;
uniform vec2 half_size = vec2(1.0, 1.0);
uniform vec2 plane_center = vec2(0.0, 0.0);
uniform float lane_half_width = 0.5;
uniform float lane_length = 8.0;
uniform float inner_radius = 1.0;
uniform float outer_radius = 2.0;
uniform float start_angle = 0.0;
uniform float sweep = 1.0;
uniform int clipped = 0;
uniform vec4 clip_rect = vec4(0.0, 0.0, 0.0, 0.0);
uniform vec3 c_outline : source_color = vec3(0.26, 0.04, 0.03);
uniform vec3 c_base : source_color = vec3(0.52, 0.08, 0.05);
uniform vec3 c_fill : source_color = vec3(0.9, 0.24, 0.08);
uniform vec3 c_rim : source_color = vec3(1.0, 0.42, 0.16);
uniform vec3 c_hot : source_color = vec3(1.0, 0.8, 0.58);
uniform vec3 c_dark : source_color = vec3(0.5, 0.37, 0.22);
uniform vec3 c_sand : source_color = vec3(0.72, 0.6, 0.42);
uniform vec4 alphas_a = vec4(0.9, 0.42, 0.62, 0.9);
uniform vec4 alphas_b = vec4(0.94, 0.8, 0.55, 0.24);
const float CELL = 0.1;
const float FULL_TURN = 6.28318530718;
varying vec2 local_m;

void vertex() {
	local_m = plane_center + VERTEX.xz * half_size * 2.0;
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

float arc_into(vec2 p) {
	return mod(atan(p.y, p.x) - start_angle, FULL_TURN);
}

bool arc_inside(vec2 p) {
	float r = length(p);
	if (r < inner_radius || r > outer_radius || arc_into(p) > sweep) {
		return false;
	}
	if (clipped == 1 && (p.x < clip_rect.x || p.y < clip_rect.y || p.x > clip_rect.z || p.y > clip_rect.w)) {
		return false;
	}
	return true;
}

float arc_depth(vec2 c) {
	float r = length(c);
	float d = min(r - inner_radius, outer_radius - r);
	float into = arc_into(c);
	if (into <= sweep) {
		d = min(d, min(into, sweep - into) * r);
	} else {
		d = min(d, -min(into - sweep, FULL_TURN - into) * r);
	}
	if (clipped == 1) {
		d = min(d, min(min(c.x - clip_rect.x, c.y - clip_rect.y), min(clip_rect.z - c.x, clip_rect.w - c.y)));
	}
	return d;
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
	float cols = columns();
	float quarter = floor(cols * 0.25);
	bool furrow = c.x == int(quarter) || c.x == int(cols - 1.0 - quarter);
	bool checker = ((c.x + c.y) & 1) == 0;
	float t = (float(c.y) + 0.5) * CELL / max(lane_length, 0.001);
	if (edge) {
		return 1;
	}
	if (phase == 1) {
		if (rim) {
			return 5;
		}
		bool step_band = (c.y + 64 - frame * 2) % 8 < 2;
		if (furrow) {
			return step_band ? 5 : 4;
		}
		return step_band ? 4 : (checker ? 3 : 2);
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
		return furrow ? 4 : 3;
	}
	if (furrow && c.y % 4 < 2) {
		return 2;
	}
	return checker ? 8 : 0;
}

int arc_key(vec2 p) {
	ivec2 c = ivec2(floor(p / CELL));
	vec2 cm = (vec2(c) + vec2(0.5)) * CELL;
	float d = arc_depth(cm);
	float r = length(cm);
	float mid = (inner_radius + outer_radius) * 0.5;
	float into = clamp(arc_into(cm), 0.0, sweep);
	float u = floor(into * mid / CELL);
	float v = floor((r - inner_radius) / CELL);
	float rows = max(1.0, floor((outer_radius - inner_radius) / CELL));
	float middle = floor(rows * 0.5);
	float k = floor(u / 11.0);
	float wobble = floor(cell_noise(ivec2(int(k), int(floor(v * 0.5)) + 911)) * 3.0) - 1.0;
	float lane_u = k * 11.0 + 5.0 + floor(cell_noise(ivec2(int(k), 77)) * 3.0) - 1.0 + wobble;
	bool radial = abs(u - lane_u) < 0.5;
	float zig = cell_noise(ivec2(int(floor(u / 4.0)), 433)) > 0.5 ? 1.0 : 0.0;
	bool along = abs(v - middle - zig) < 0.5 && cell_noise(ivec2(int(floor(u / 3.0)), 157)) > 0.3;
	bool checker = ((c.x + c.y) & 1) == 0;
	float h = cell_noise(c);
	if (phase == 3) {
		float cut = frame <= 0 ? 0.5 : (frame == 1 ? 0.7 : 0.88);
		if (h > cut) {
			return checker ? 6 : 7;
		}
		return 0;
	}
	bool edge = d < CELL;
	bool rim = !edge && d < 2.0 * CELL;
	if (edge) {
		return 1;
	}
	if (phase == 2) {
		if (rim || radial || along) {
			return 5;
		}
		bool heave = ((c.x / 2 + c.y / 2 + frame) & 1) == 0;
		return heave ? 3 : 2;
	}
	if (rim) {
		return 4;
	}
	float reach = float(frame) + 1.0;
	bool crack = (radial && abs(v - middle) <= reach) || (along && frame >= 2 && h < 0.35 + 0.15 * float(frame));
	if (crack) {
		return tremble == 1 ? 4 : 6;
	}
	return checker ? 8 : 2;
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
		if (!arc_inside(local_m)) {
			discard;
		}
		key = arc_key(local_m);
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
		color = c_dark;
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


static func new_ground_material(shape_kind: int) -> ShaderMaterial:
	# ONE per ground slot (a boss lane or a quake piece), made once when its
	# owner is built; every per-instance uniform starts explicit (hidden).
	var material := ShaderMaterial.new()
	material.shader = ground_shader()
	material.render_priority = GROUND_PRIORITY
	var palette: Array = QUAKE_GROUND if shape_kind == SHAPE_ARC else LANE_GROUND
	var names: Array[StringName] = [&"c_outline", &"c_base", &"c_fill", &"c_rim", &"c_hot", &"c_dark", &"c_sand"]
	for index in range(names.size()):
		material.set_shader_parameter(names[index], palette[index])
	material.set_shader_parameter(&"alphas_a", Vector4(GROUND_ALPHAS[0], GROUND_ALPHAS[1], GROUND_ALPHAS[2], GROUND_ALPHAS[3]))
	material.set_shader_parameter(&"alphas_b", Vector4(GROUND_ALPHAS[4], GROUND_ALPHAS[5], GROUND_ALPHAS[6], GROUND_ALPHAS[7]))
	material.set_shader_parameter(&"shape", shape_kind)
	material.set_shader_parameter(&"phase", PHASE_HIDDEN)
	material.set_shader_parameter(&"frame", 0)
	material.set_shader_parameter(&"tremble", 0)
	material.set_shader_parameter(&"progress", 0.0)
	material.set_shader_parameter(&"half_size", Vector2.ONE * 0.5)
	material.set_shader_parameter(&"plane_center", Vector2.ZERO)
	material.set_shader_parameter(&"lane_half_width", 0.0)
	material.set_shader_parameter(&"lane_length", 0.0)
	material.set_shader_parameter(&"inner_radius", 0.0)
	material.set_shader_parameter(&"outer_radius", 0.0)
	material.set_shader_parameter(&"start_angle", 0.0)
	material.set_shader_parameter(&"sweep", 0.0)
	material.set_shader_parameter(&"clipped", 0)
	material.set_shader_parameter(&"clip_rect", Vector4.ZERO)
	ground_materials_made += 1
	return material


# Lane CPU mirrors (identical to the shader's lane functions).
static func lane_columns(half_width: float) -> int:
	return maxi(1, ceili(maxf(half_width, 0.0) * 2.0 / CELL_SIZE - 0.0001))


static func lane_half_extent(half_width: float, length: float) -> Vector2:
	return Vector2(float(lane_columns(half_width)) * CELL_SIZE * 0.5 + CELL_SIZE, maxf(length, 0.0) * 0.5 + 2.0 * CELL_SIZE)


static func covered_lane(grid_cell: Vector2i, half_width: float, length: float) -> bool:
	return grid_cell.x >= 0 and grid_cell.x < lane_columns(half_width) and grid_cell.y >= 0 \
		and float(grid_cell.y) * CELL_SIZE < length


static func edge_cells(value: float) -> Array[int]:
	# Closed-cell convention: one index inside a cell, two on a shared edge.
	var result: Array[int] = [floori((value - COVER_EPSILON) / CELL_SIZE)]
	var upper := floori((value + COVER_EPSILON) / CELL_SIZE)
	if upper != result[0]:
		result.append(upper)
	return result


static func lane_point_covered(across: float, along: float, half_width: float, length: float) -> bool:
	var shifted := across + float(lane_columns(half_width)) * CELL_SIZE * 0.5
	for cx in edge_cells(shifted):
		for cy in edge_cells(along):
			if covered_lane(Vector2i(cx, cy), half_width, length):
				return true
	return false


static func lane_basis(direction: Vector3, half: Vector2) -> Basis:
	# Local -Z along the snapshotted direction (continuous yaw, no octants).
	var flat := Vector3(direction.x, 0.0, direction.z)
	var yaw := atan2(-flat.x, -flat.z) if flat.length_squared() > 0.000001 else 0.0
	return Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(half.x * 2.0, 1.0, half.y * 2.0))


# Arc CPU mirrors (the shader's arc_inside / arc_depth in local space).
static func arc_inside(local_point: Vector2, piece: HazardShape) -> bool:
	if piece == null or not local_point.is_finite():
		return false
	var radius := local_point.length()
	if radius < piece.inner_radius or radius > piece.outer_radius:
		return false
	if fposmod(atan2(local_point.y, local_point.x) - piece.start_angle, TAU) > piece.sweep:
		return false
	var clip := clip_local(piece)
	if clip.has_area() and (local_point.x < clip.position.x or local_point.y < clip.position.y
			or local_point.x > clip.end.x or local_point.y > clip.end.y):
		return false
	return true


static func clip_local(piece: HazardShape) -> Rect2:
	# The piece's clip rect in hazard-local space (empty = unbounded).
	if piece == null or not AreaBounds.is_bounded(piece.clip):
		return Rect2()
	return Rect2(piece.clip.position - piece.anchor, piece.clip.size)


static func arc_bounds(piece: HazardShape) -> Rect2:
	# Local axis-aligned box of the exact band (ends, both radii and every
	# axis crossing inside the sweep), intersected with the clip rect and grown
	# by one cell. Empty when the clip removes the whole band.
	if piece == null:
		return Rect2()
	var points: Array[Vector2] = []
	var angles: Array[float] = [piece.start_angle, piece.start_angle + piece.sweep]
	for quarter in range(8):
		var axis_angle := float(quarter) * PI * 0.5
		if fposmod(axis_angle - piece.start_angle, TAU) <= piece.sweep:
			angles.append(axis_angle)
	for angle in angles:
		var unit := Vector2(cos(angle), sin(angle))
		points.append(unit * piece.inner_radius)
		points.append(unit * piece.outer_radius)
	var box := Rect2(points[0], Vector2.ZERO)
	for point in points:
		box = box.expand(point)
	var clip := clip_local(piece)
	if clip.has_area():
		box = box.intersection(clip)
		if not box.has_area():
			return Rect2()
	return box.grow(CELL_SIZE)


# ------------------------------------------------------------ upright atlas --

static func key_of(kind: int, variant: int, frame_index: int) -> int:
	return kind * 64 + variant * 8 + frame_index


static func frame_count(kind: int) -> int:
	match kind:
		Kind.PUFF:
			return 4
		Kind.STOMP, Kind.FRAGMENT:
			return 3
	return 5


static func variant_count(kind: int) -> int:
	return SLAB_VARIANTS if kind == Kind.SLAB else 1


static func timeline(kind: int) -> Array[float]:
	# Seconds per frame on the owner's gameplay clock (12 fps steps).
	var result: Array[float] = []
	match kind:
		Kind.PUFF:
			result.assign([FRAME, FRAME, FRAME * 2.0, FRAME * 2.0])
		Kind.STOMP:
			result.assign([FRAME, FRAME, FRAME * 2.0])
		Kind.SINK, Kind.RISE:
			result.assign([FRAME * 2.0, FRAME * 2.0, FRAME * 2.0, FRAME * 2.0, FRAME * 3.0])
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
	return EARTH_COLORS if kind == Kind.SLAB or kind == Kind.FRAGMENT else SAND_COLORS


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
	# A coarse 2x2 chip with a light top-left texel and a dark lower-right one.
	canvas.put(at, K_LIGHT)
	canvas.put(at + Vector2i(1, 0), key)
	canvas.put(at + Vector2i(0, 1), key)
	canvas.put(at + Vector2i(1, 1), K_DARK)


static func _block(canvas: GunArt.Canvas, left: int, right: int, top: int, bottom: int, lean: int) -> void:
	# A leaning earth slab: rows shift by up to `lean` texels toward the top,
	# a light top edge, a dark shaded side and a body fill.
	var height := maxi(bottom - top, 1)
	for y in range(top, bottom + 1):
		var shift := roundi(float(lean) * float(bottom - y) / float(height))
		for x in range(left + shift, right + shift + 1):
			var key := K_BODY
			if y == top:
				key = K_LIGHT
			elif x == right + shift:
				key = K_DARK
			canvas.put(Vector2i(x, y), key)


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


static func _puff_canvas(frame_index: int) -> GunArt.Canvas:
	# A heavy sand puff kicked up behind the sprinting body over claw drags.
	var canvas := GunArt.Canvas.new(PUFF_SIZE.x, PUFF_SIZE.y)
	match frame_index:
		0:
			_disc(canvas, Vector2(6.5, 5.6), 2.0, K_BODY)
			canvas.put(Vector2i(6, 4), K_LIGHT)
			canvas.put(Vector2i(5, 5), K_CORE)
			for x: int in [3, 5, 7, 9]:
				canvas.put(Vector2i(x, 7), K_DARK)
		1:
			_disc(canvas, Vector2(4.5, 5.0), 1.8, K_BODY)
			_disc(canvas, Vector2(8.6, 4.4), 2.0, K_BODY)
			canvas.put(Vector2i(8, 3), K_LIGHT)
			canvas.put(Vector2i(4, 4), K_LIGHT)
			for x: int in [3, 5, 7, 9]:
				canvas.put(Vector2i(x, 7), K_DARK)
				canvas.put(Vector2i(x + 1, 7), K_ACCENT)
		2:
			_disc(canvas, Vector2(4.8, 3.8), 1.4, K_BODY)
			_disc(canvas, Vector2(9.0, 3.2), 1.2, K_LIGHT)
			_chip(canvas, Vector2i(2, 5), K_BODY)
			for x: int in [4, 8]:
				canvas.put(Vector2i(x, 7), K_DARK)
		_:
			canvas.put(Vector2i(4, 7), K_DARK)
			canvas.put(Vector2i(8, 7), K_DARK)
			canvas.put(Vector2i(9, 3), K_BODY)
	_outline(canvas)
	return canvas


static func _stomp_canvas(frame_index: int) -> GunArt.Canvas:
	# The REAL ATTACK entry: a low dust wave thrown out to both sides.
	var canvas := GunArt.Canvas.new(STOMP_SIZE.x, STOMP_SIZE.y)
	match frame_index:
		0:
			_ellipse(canvas, Vector2(9.5, 6.4), 6.5, 1.5, K_BODY)
			_ellipse(canvas, Vector2(9.5, 6.8), 3.5, 0.8, K_DARK)
			for x: int in [5, 9, 13]:
				canvas.put(Vector2i(x, 5), K_LIGHT)
		1:
			_disc(canvas, Vector2(4.0, 5.2), 2.1, K_BODY)
			_disc(canvas, Vector2(15.0, 5.2), 2.1, K_BODY)
			canvas.put(Vector2i(4, 4), K_CORE)
			canvas.put(Vector2i(15, 4), K_CORE)
			for x in range(7, 13):
				canvas.put(Vector2i(x, 7), K_DARK if x % 2 == 0 else K_ACCENT)
		_:
			_disc(canvas, Vector2(3.0, 4.0), 1.4, K_BODY)
			_disc(canvas, Vector2(16.0, 4.0), 1.4, K_BODY)
			_chip(canvas, Vector2i(8, 2), K_BODY)
			canvas.put(Vector2i(12, 6), K_DARK)
	_outline(canvas)
	return canvas


static func _shifted(at: Vector2i) -> Vector2i:
	# Old 19-texel central art -> the centre column of the wide burst canvas.
	return at + Vector2i(BURST_SHIFT, 0)


static func _rim_chip(canvas: GunArt.Canvas, at: Vector2i) -> void:
	# One coarse chip on the LEFT rim (at.x + 1 <= BURST_RIM_INNER) and its
	# mirror on the right rim (same light-top-left shading on both sides).
	_chip(canvas, at, K_BODY)
	_chip(canvas, Vector2i(canvas.width - 2 - at.x, at.y), K_BODY)


static func _rim_rubble(canvas: GunArt.Canvas, at: Vector2i) -> void:
	# A settled two-texel rubble bit on both rims (dark, then sand).
	for left: int in [at.x, canvas.width - 2 - at.x]:
		canvas.put(Vector2i(left, at.y), K_DARK)
		canvas.put(Vector2i(left + 1, at.y), K_BODY)


static func _ridge(canvas: GunArt.Canvas, y: float, rx: float, ry: float, key: int) -> void:
	# The low heaved sand ring around the emergence perimeter (centre column).
	_ellipse(canvas, Vector2(float(canvas.width) * 0.5, y), rx, ry, key)


static func _sink_canvas(frame_index: int) -> GunArt.Canvas:
	# BURROW: the sand ring around the perimeter caves in; coarse rim chips
	# slide down and inward on both sides (staying outside the body), the old
	# central chips slide into a widening funnel, then a small mound.
	var canvas := GunArt.Canvas.new(SINK_SIZE.x, SINK_SIZE.y)
	var chips: Array = [
		[Vector2i(3, 3), Vector2i(7, 1), Vector2i(11, 1), Vector2i(15, 3)],
		[Vector2i(4, 5), Vector2i(7, 3), Vector2i(11, 3), Vector2i(14, 5)],
		[Vector2i(6, 7), Vector2i(8, 5), Vector2i(10, 5), Vector2i(12, 7)],
		[Vector2i(8, 7), Vector2i(10, 7)],
		[],
	]
	var rim: Array = [
		[Vector2i(2, 5), Vector2i(5, 3), Vector2i(7, 6)],
		[Vector2i(3, 6), Vector2i(6, 4), Vector2i(7, 7)],
		[Vector2i(4, 7), Vector2i(7, 6)],
		[Vector2i(5, 8), Vector2i(7, 8)],
		[],
	]
	var ridge: Array[float] = [28.5, 27.5, 26.0, 24.5, 23.0]
	var widths: Array[float] = [7.0, 6.0, 5.0, 4.0, 3.0]
	_ridge(canvas, 9.7, ridge[frame_index], 0.9, K_BODY)
	_ellipse(canvas, Vector2(9.5 + BURST_SHIFT, 9.4), widths[frame_index], 1.3, K_BODY)
	if frame_index >= 2 and frame_index <= 3:
		_ellipse(canvas, Vector2(9.5 + BURST_SHIFT, 9.6), 2.5 if frame_index == 2 else 1.6, 0.7, K_DARK)
	if frame_index == 4:
		canvas.put(_shifted(Vector2i(9, 8)), K_LIGHT)
		canvas.put(_shifted(Vector2i(10, 9)), K_DARK)
		for at: Vector2i in [Vector2i(4, 8), Vector2i(7, 8)]:
			_rim_rubble(canvas, at)
	for at: Vector2i in chips[frame_index]:
		_chip(canvas, _shifted(at), K_BODY)
	for at: Vector2i in rim[frame_index]:
		_rim_chip(canvas, at)
	_outline(canvas)
	return canvas


static func _rise_canvas(frame_index: int) -> GunArt.Canvas:
	# EMERGE: the sand ring around the perimeter cracks and heaves, coarse rim
	# chips are thrown up and fall back on both sides (outside the body) while
	# the old central crack / chips play on the centre column.
	var canvas := GunArt.Canvas.new(RISE_SIZE.x, RISE_SIZE.y)
	var c := 9.5 + float(BURST_SHIFT)
	match frame_index:
		0:
			_ridge(canvas, 11.7, 28.5, 1.0, K_BODY)
			_ellipse(canvas, Vector2(c, 11.2), 4.0, 1.4, K_BODY)
			for x in range(4, 59):
				canvas.put(Vector2i(x, 12), K_DARK if x % 2 == 0 else K_ACCENT)
			for at: Vector2i in [Vector2i(3, 9), Vector2i(6, 8)]:
				_rim_chip(canvas, at)
		1:
			_ridge(canvas, 11.4, 28.5, 1.3, K_BODY)
			_ellipse(canvas, Vector2(c, 10.8), 5.5, 2.0, K_BODY)
			canvas.put(_shifted(Vector2i(9, 9)), K_CORE)
			_chip(canvas, _shifted(Vector2i(6, 7)), K_BODY)
			_chip(canvas, _shifted(Vector2i(11, 6)), K_BODY)
			for at: Vector2i in [Vector2i(2, 6), Vector2i(6, 5), Vector2i(8, 8)]:
				_rim_chip(canvas, at)
		2:
			_ridge(canvas, 11.6, 29.0, 1.1, K_BODY)
			_ellipse(canvas, Vector2(c, 11.4), 6.0, 1.4, K_BODY)
			for at: Vector2i in [Vector2i(3, 5), Vector2i(7, 3), Vector2i(11, 2), Vector2i(14, 5)]:
				_chip(canvas, _shifted(at), K_BODY)
			for at: Vector2i in [Vector2i(2, 3), Vector2i(5, 2), Vector2i(8, 4)]:
				_rim_chip(canvas, at)
		3:
			_ridge(canvas, 11.8, 29.0, 0.9, K_DARK)
			_ellipse(canvas, Vector2(c, 11.6), 6.5, 1.1, K_DARK)
			for at: Vector2i in [Vector2i(2, 3), Vector2i(6, 1), Vector2i(12, 1), Vector2i(15, 3)]:
				_chip(canvas, _shifted(at), K_BODY)
			for at: Vector2i in [Vector2i(2, 5), Vector2i(6, 4), Vector2i(8, 7)]:
				_rim_chip(canvas, at)
		_:
			_ridge(canvas, 11.8, 29.0, 0.9, K_BODY)
			_ellipse(canvas, Vector2(c, 11.8), 7.0, 0.9, K_BODY)
			for at: Vector2i in [Vector2i(3, 8), Vector2i(8, 7), Vector2i(12, 8), Vector2i(15, 9)]:
				canvas.put(_shifted(at), K_DARK)
				canvas.put(_shifted(at) + Vector2i(1, 0), K_BODY)
			for at: Vector2i in [Vector2i(3, 10), Vector2i(6, 9), Vector2i(8, 10)]:
				_rim_rubble(canvas, at)
	_outline(canvas)
	return canvas


static func _slab_canvas(variant: int, frame_index: int) -> GunArt.Canvas:
	# One Grave Quake earth slab; the variant changes lean and width so a row
	# of slabs never repeats. Green (K_CORE / K_ACCENT) only in the crack.
	var canvas := GunArt.Canvas.new(SLAB_SIZE.x, SLAB_SIZE.y)
	var lean := 1 if variant == 1 else (-1 if variant == 2 else 0)
	var narrow := 1 if variant == 2 else 0
	match frame_index:
		SLAB_BUMP:
			_ellipse(canvas, Vector2(6.5, 8.6), 4.0, 1.3, K_BODY)
			for x in range(4, 10):
				canvas.put(Vector2i(x, 8), K_ACCENT if x % 2 == 0 else K_DARK)
		SLAB_HALF:
			_block(canvas, 3 + narrow, 9 - narrow, 6, 9, lean)
			canvas.put(Vector2i(6, 8), K_ACCENT)
		SLAB_FULL:
			_block(canvas, 2 + narrow, 10 - narrow, 3, 9, lean * 2)
			canvas.put(Vector2i(6 + lean, 6), K_CORE)
			canvas.put(Vector2i(6 + lean, 7), K_ACCENT)
			canvas.put(Vector2i(5 + lean, 8), K_ACCENT)
		SLAB_BROKEN:
			_block(canvas, 2, 5, 6, 9, lean)
			_block(canvas, 7, 10 - narrow, 7, 9, lean)
		_:
			for at: Vector2i in [Vector2i(2, 9), Vector2i(5, 8), Vector2i(8, 9), Vector2i(10, 8)]:
				canvas.put(at, K_BODY)
				canvas.put(at + Vector2i(1, 0), K_DARK)
	_outline(canvas)
	return canvas


static func _fragment_canvas(frame_index: int) -> GunArt.Canvas:
	# A stone chip thrown up by the burst: low, at its peak, falling.
	var canvas := GunArt.Canvas.new(FRAGMENT_SIZE.x, FRAGMENT_SIZE.y)
	match frame_index:
		0:
			_chip(canvas, Vector2i(2, 4), K_BODY)
		1:
			_chip(canvas, Vector2i(3, 1), K_BODY)
			canvas.put(Vector2i(2, 2), K_ACCENT)
		_:
			canvas.put(Vector2i(3, 5), K_BODY)
			canvas.put(Vector2i(4, 5), K_DARK)
	_outline(canvas)
	return canvas


static func _canvas(kind: int, variant: int, frame_index: int) -> GunArt.Canvas:
	match kind:
		Kind.STOMP:
			return _stomp_canvas(frame_index)
		Kind.SINK:
			return _sink_canvas(frame_index)
		Kind.RISE:
			return _rise_canvas(frame_index)
		Kind.SLAB:
			return _slab_canvas(variant, frame_index)
		Kind.FRAGMENT:
			return _fragment_canvas(frame_index)
	return _puff_canvas(frame_index)


static func _build_atlas() -> void:
	var entries: Array = []
	for kind: int in [Kind.PUFF, Kind.STOMP, Kind.SINK, Kind.RISE, Kind.SLAB, Kind.FRAGMENT]:
		for variant in range(variant_count(kind)):
			for frame_index in range(frame_count(kind)):
				var canvas := _canvas(kind, variant, frame_index)
				entries.append([key_of(kind, variant, frame_index), canvas, colors_for(kind),
					Vector2(float(canvas.width) * 0.5, float(canvas.height))])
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
