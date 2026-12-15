extends RefCounted

# ---------------------------------------------------------------------------
# PursuerPixelArt: original, code-generated pixel art of the Gravebound
# Pursuer's three attacks (Pursuer pixel effects): GRAVE CLEAVE (SECTOR), DEATH FURROW
# (LANE pieces) and BURIAL RING (ARC pieces). No PNG, no package file: a small
# bone / ivory + violet palette and hand-specified recipes (the CureArt /
# AbominationPixelArt pattern). Presentation only: nothing here is read by
# contact, damage, timing, caps, scheduling or audio. Names no autoload; safe
# to preload early.
#
# GROUND (flat, 0.10 m cells like PixelShadows; ONE shared Shader)
#   One ground plane per hazard piece, in the hazard node's LOCAL space
#   (anchor = origin), scaled to ground_bounds() (the exact shape's local box
#   intersected with the clip rect, grown by one cell). contact_margin is 0 for
#   every Pursuer piece, so NOTHING may grow and nothing may shrink: the
#   fragment is discarded unless the EXACT model test passes - the same test
#   as HazardShape.contains_xz(point, 0) (SECTOR radius + wrapped facing
#   difference, LANE along / across, ARC radii + wrapped sweep, inclusive clip
#   rect), evaluated per fragment. The 0.1 m cells only pick COLOURS (outline,
#   rim, motif) and are cut at the exact boundary: no chord across a ring gap,
#   no polygon approximation, nothing past a wall, no inward rounding.
#   local_inside() / local_depth() are the CPU mirrors used by the tests.
#   PHASES (CPU-set uniforms, never TIME)
#     WARNING  the exact footprint from the first frame: dark outline, lilac
#              rim, faint violet tint and a shape motif that grows in
#              WARN_STAGES (cleave: violet fill sweeping out from the apex with
#              a pale front; furrow: a dark crack running along the lane;
#              ring: broken bone dashes along the band). From HOT_FROM of the
#              piece's own warning the rim steps between two tones on
#              alternating 12 fps frames.
#     ACTIVE   saturated violet, bright lilac rim, stepped bright streaks
#     FADING   natural expiry only, harmless: no outline, no rim, no violet
#              danger tone (cleave: a short dark cut remnant; furrow / ring:
#              bone-dust rubble), thinning over FADE_FRAMES
#
# UPRIGHT ATLAS (camera-facing; PIXEL_SIZE 0.055 m per texel like the drops,
# except the SPIKE which PursuerHazardView.texel_size() draws at 0.035 m so it
# fits its lane; alpha 0/1
# through GunslingerArt's alpha-scissor atlas shader; one-texel dark tinted
# outline around every painted shape; 6 colours + clear, ONE family table)
#   SICKLE  cleave cut: forming, full, trailing (3 frames)
#   SPIKE   furrow bone spike, 3 shapes x 5 frames: bump, half, full, broken,
#           rubble
#   RIB     ring bone arch, 2 shapes x 4 frames: low rise, high rise,
#           collapse, rubble
# Every cell's pivot is its foot (bottom centre texel row on the ground point).
#
# CACHES: 1 atlas, 1 upright material, 1 quad, 1 ground shader, the shared
# unit plane (SharedGeometry). Per hazard piece: one ground material + one
# MultiMesh (built once with the hazard node, freed with it).
# ---------------------------------------------------------------------------

const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")

enum Kind { SICKLE, SPIKE, RIB }

# Ground shape ids are HazardShape.Kind (SECTOR 0, LANE 1, ARC 2).
const SHAPE_SECTOR := 0
const SHAPE_LANE := 1
const SHAPE_ARC := 2

const PHASE_HIDDEN := -1
const PHASE_WARNING := 0
const PHASE_ACTIVE := 1
const PHASE_FADING := 2

const PIXEL_SIZE := 0.055
const CELL_SIZE := 0.1
const FPS := 12.0
const WARN_STAGES := 5
const HOT_FROM := 0.6
const ACTIVE_FRAMES := 4
const FADE_FRAMES := 3
const SPIKE_VARIANTS := 3
const RIB_VARIANTS := 2
const SICKLE_FORMING := 0
const SICKLE_FULL := 1
const SICKLE_TRAIL := 2
const SPIKE_BUMP := 0
const SPIKE_HALF := 1
const SPIKE_FULL := 2
const SPIKE_BROKEN := 3
const SPIKE_RUBBLE := 4
const RIB_LOW := 0
const RIB_HIGH := 1
const RIB_COLLAPSE := 2
const RIB_RUBBLE := 3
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
# Bone / ivory with a dark violet outline and ONE grave-violet accent.
const BONE_COLORS := [CLEAR, Color(0.17, 0.07, 0.21), Color(0.46, 0.38, 0.47), Color(0.80, 0.74, 0.62),
	Color(0.95, 0.91, 0.80), Color(1.0, 0.99, 0.93), Color(0.62, 0.36, 0.95)]
# Ground palette: [outline, base, fill, rim, hot, dark remnant, bone dust,
# faint tint] for shader keys 1..8 and their FIXED blend alphas. Rim and hot
# keep blue above red (violet / lilac): desert sand never does.
const GROUND_COLORS := [Color(0.12, 0.04, 0.15), Color(0.30, 0.12, 0.40), Color(0.50, 0.24, 0.80),
	Color(0.76, 0.58, 0.98), Color(0.88, 0.80, 1.0), Color(0.10, 0.05, 0.12), Color(0.72, 0.66, 0.56),
	Color(0.36, 0.18, 0.50)]
const GROUND_ALPHAS := [0.9, 0.42, 0.62, 0.9, 0.94, 0.7, 0.55, 0.22]

const SICKLE_SIZE := Vector2i(17, 11)
const SPIKE_SIZE := Vector2i(7, 13)
const RIB_SIZE := Vector2i(11, 11)

const GROUND_SHADER_CODE := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, blend_mix, depth_draw_never;
// Gravebound Pursuer ground art (pursuer_pixel_art.gd GROUND). No TIME:
// phase / stage / frame / hot are written by the CPU from the HazardField clock.
uniform int shape = 0;
uniform int phase = -1;
uniform int stage = 0;
uniform int frame = 0;
uniform int hot = 0;
uniform vec2 half_size = vec2(1.0, 1.0);
uniform vec2 plane_center = vec2(0.0, 0.0);
uniform float radius = 1.0;
uniform float facing = 0.0;
uniform float half_angle = 0.5;
uniform float lane_length = 1.0;
uniform float lane_half_width = 0.5;
uniform float inner_radius = 1.0;
uniform float outer_radius = 2.0;
uniform float start_angle = 0.0;
uniform float sweep = 1.0;
uniform int clipped = 0;
uniform vec4 clip_rect = vec4(0.0, 0.0, 0.0, 0.0);
uniform vec3 c_outline : source_color = vec3(0.12, 0.04, 0.15);
uniform vec3 c_base : source_color = vec3(0.3, 0.12, 0.4);
uniform vec3 c_fill : source_color = vec3(0.5, 0.24, 0.8);
uniform vec3 c_rim : source_color = vec3(0.76, 0.58, 0.98);
uniform vec3 c_hot : source_color = vec3(0.88, 0.8, 1.0);
uniform vec3 c_dark : source_color = vec3(0.1, 0.05, 0.12);
uniform vec3 c_dust : source_color = vec3(0.72, 0.66, 0.56);
uniform vec3 c_faint : source_color = vec3(0.36, 0.18, 0.5);
uniform vec4 alphas_a = vec4(0.9, 0.42, 0.62, 0.9);
uniform vec4 alphas_b = vec4(0.94, 0.7, 0.55, 0.22);
const float CELL = 0.1;
const float HALF_TURN = 3.14159265359;
const float FULL_TURN = 6.28318530718;
varying vec2 local_m;

void vertex() {
	local_m = plane_center + VERTEX.xz * half_size * 2.0;
}

float wrap_pi(float a) {
	return mod(a + HALF_TURN, FULL_TURN) - HALF_TURN;
}

bool clip_ok(vec2 p) {
	return clipped == 0 || (p.x >= clip_rect.x && p.y >= clip_rect.y && p.x <= clip_rect.z && p.y <= clip_rect.w);
}

vec2 lane_axis() {
	return vec2(cos(facing), sin(facing));
}

// THE exact model test (HazardShape.contains_xz with margin 0, local space).
bool inside(vec2 p) {
	if (!clip_ok(p)) {
		return false;
	}
	if (shape == 0) {
		float r = length(p);
		if (r > radius) {
			return false;
		}
		if (r < 0.0001) {
			return true;
		}
		return abs(wrap_pi(atan(p.y, p.x) - facing)) <= half_angle;
	}
	if (shape == 1) {
		vec2 axis = lane_axis();
		float along = dot(p, axis);
		float across = abs(p.x * axis.y - p.y * axis.x);
		return along >= 0.0 && along <= lane_length && across <= lane_half_width;
	}
	float r = length(p);
	if (r < inner_radius || r > outer_radius) {
		return false;
	}
	return mod(atan(p.y, p.x) - start_angle, FULL_TURN) <= sweep;
}

// Signed distance-like depth of a point inside the shape (colours only).
float depth(vec2 c) {
	float d = 0.0;
	if (shape == 0) {
		float r = length(c);
		float room = half_angle - abs(wrap_pi(atan(c.y, c.x) - facing));
		float side = room >= 0.0 ? (room >= HALF_TURN * 0.5 ? r : r * sin(room)) : -r * sin(min(-room, HALF_TURN * 0.5));
		d = min(radius - r, side);
	} else if (shape == 1) {
		vec2 axis = lane_axis();
		float along = dot(c, axis);
		float across = abs(c.x * axis.y - c.y * axis.x);
		d = min(min(along, lane_length - along), lane_half_width - across);
	} else {
		float r = length(c);
		d = min(r - inner_radius, outer_radius - r);
		float into = mod(atan(c.y, c.x) - start_angle, FULL_TURN);
		if (into <= sweep) {
			d = min(d, min(into, sweep - into) * r);
		} else {
			d = min(d, -min(into - sweep, FULL_TURN - into) * r);
		}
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

// Motif coordinates of a cell centre: x = progress along the shape's own
// reading direction (0..1), y = a row / column index used by the motif.
vec2 motif(vec2 cm) {
	if (shape == 0) {
		return vec2(length(cm) / max(radius, 0.001), floor(length(cm) / (2.0 * CELL)));
	}
	if (shape == 1) {
		vec2 axis = lane_axis();
		float along = dot(cm, axis);
		float across = cm.x * axis.y - cm.y * axis.x;
		return vec2(along / max(lane_length, 0.001), floor(across / CELL));
	}
	float r = length(cm);
	float into = clamp(mod(atan(cm.y, cm.x) - start_angle, FULL_TURN), 0.0, sweep);
	return vec2(into / max(sweep, 0.001), floor((r - inner_radius) / CELL));
}

bool lane_crack(vec2 m) {
	// A zigzag crack along the lane axis (column -1 / 0 alternating per 3 rows).
	float zig = cell_noise(ivec2(int(floor(m.x * lane_length / (3.0 * CELL))), 433)) > 0.5 ? 0.0 : -1.0;
	return abs(m.y - zig) < 0.5;
}

bool arc_dash(vec2 m) {
	// Broken bone dashes along the band's middle row(s).
	float rows = max(1.0, floor((outer_radius - inner_radius) / CELL));
	float middle = floor(rows * 0.5);
	float mid = (inner_radius + outer_radius) * 0.5;
	float u = floor(m.x * sweep * mid / CELL);
	return abs(m.y - middle) < 1.0 && mod(u, 7.0) < 4.0;
}

int warning_key(vec2 m, bool checker) {
	float grown = (float(stage) + 1.0) / 5.0;
	if (shape == 0) {
		bool filled = m.x <= grown;
		bool front = filled && m.x > grown - 0.07;
		if (front) {
			return 4;
		}
		if (filled) {
			return checker ? 2 : 8;
		}
		return checker ? 8 : 0;
	}
	if (shape == 1) {
		if (lane_crack(m) && m.x <= grown) {
			return hot == 1 ? 4 : 6;
		}
		return checker ? 8 : 2;
	}
	if (arc_dash(m) && m.x <= grown) {
		return hot == 1 ? 4 : 6;
	}
	return checker ? 8 : 2;
}

int active_key(vec2 m, ivec2 c, bool checker) {
	if (shape == 0) {
		int band = int(m.y);
		if ((band + 4 - (frame % 4)) % 4 == 0) {
			return 5;
		}
		return checker ? 3 : 2;
	}
	bool heave = ((c.x / 2 + c.y / 2 + frame) & 1) == 0;
	if (shape == 1) {
		if (lane_crack(m)) {
			return 5;
		}
		return heave ? 3 : 2;
	}
	if (arc_dash(m)) {
		return 5;
	}
	return heave ? 3 : 2;
}

int fading_key(vec2 m, ivec2 c, bool checker) {
	float h = cell_noise(c);
	float cut = frame <= 0 ? 0.55 : (frame == 1 ? 0.72 : 0.88);
	if (shape == 0) {
		// The short dark cut remnant: scars on the last streak rows only.
		if (int(m.y) % 4 == 0 && h > cut - 0.3) {
			return 6;
		}
		return 0;
	}
	if (h > cut) {
		return checker ? 7 : 6;
	}
	return 0;
}

void fragment() {
	if (phase < 0 || !inside(local_m)) {
		discard;
	}
	ivec2 c = ivec2(floor(local_m / CELL));
	vec2 cm = (vec2(c) + vec2(0.5)) * CELL;
	vec2 m = motif(cm);
	bool checker = ((c.x + c.y) & 1) == 0;
	int key = 0;
	if (phase == 2) {
		key = fading_key(m, c, checker);
	} else {
		float d = depth(cm);
		if (d < CELL) {
			key = 1;
		} else if (d < 2.0 * CELL) {
			key = phase == 1 ? 5 : (hot == 1 ? 5 : 4);
		} else if (phase == 1) {
			key = active_key(m, c, checker);
		} else {
			key = warning_key(m, checker);
		}
	}
	if (key == 0) {
		discard;
	}
	vec3 color = c_faint;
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
		color = c_dust;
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


static func new_ground_material(piece: HazardShape) -> ShaderMaterial:
	# ONE per hazard piece, made once when its node is built; every uniform is
	# explicit (hidden until the first apply()).
	var material := ShaderMaterial.new()
	material.shader = ground_shader()
	material.render_priority = GROUND_PRIORITY
	var names: Array[StringName] = [&"c_outline", &"c_base", &"c_fill", &"c_rim", &"c_hot", &"c_dark", &"c_dust", &"c_faint"]
	for index in range(names.size()):
		material.set_shader_parameter(names[index], GROUND_COLORS[index])
	material.set_shader_parameter(&"alphas_a", Vector4(GROUND_ALPHAS[0], GROUND_ALPHAS[1], GROUND_ALPHAS[2], GROUND_ALPHAS[3]))
	material.set_shader_parameter(&"alphas_b", Vector4(GROUND_ALPHAS[4], GROUND_ALPHAS[5], GROUND_ALPHAS[6], GROUND_ALPHAS[7]))
	material.set_shader_parameter(&"phase", PHASE_HIDDEN)
	material.set_shader_parameter(&"stage", 0)
	material.set_shader_parameter(&"frame", 0)
	material.set_shader_parameter(&"hot", 0)
	var kind := piece.kind if piece != null else SHAPE_SECTOR
	material.set_shader_parameter(&"shape", kind)
	material.set_shader_parameter(&"radius", piece.radius if piece != null else 0.0)
	material.set_shader_parameter(&"facing", piece.facing if piece != null else 0.0)
	material.set_shader_parameter(&"half_angle", piece.half_angle if piece != null else 0.0)
	material.set_shader_parameter(&"lane_length", piece.length if piece != null else 0.0)
	material.set_shader_parameter(&"lane_half_width", piece.half_width if piece != null else 0.0)
	material.set_shader_parameter(&"inner_radius", piece.inner_radius if piece != null else 0.0)
	material.set_shader_parameter(&"outer_radius", piece.outer_radius if piece != null else 0.0)
	material.set_shader_parameter(&"start_angle", piece.start_angle if piece != null else 0.0)
	material.set_shader_parameter(&"sweep", piece.sweep if piece != null else 0.0)
	var clip := clip_local(piece)
	material.set_shader_parameter(&"clipped", 1 if clip.has_area() else 0)
	material.set_shader_parameter(&"clip_rect", Vector4(clip.position.x, clip.position.y, clip.end.x, clip.end.y))
	var box := ground_bounds(piece)
	material.set_shader_parameter(&"plane_center", box.get_center())
	material.set_shader_parameter(&"half_size", box.size * 0.5 if box.has_area() else Vector2.ONE * 0.5)
	ground_materials_made += 1
	return material


static func clip_local(piece: HazardShape) -> Rect2:
	# The piece's clip rect in hazard-local space (empty = unbounded).
	if piece == null or not AreaBounds.is_bounded(piece.clip):
		return Rect2()
	return Rect2(piece.clip.position - piece.anchor, piece.clip.size)


static func local_inside(piece: HazardShape, local_point: Vector2) -> bool:
	# CPU mirror of the shader's inside(): HazardShape.contains_xz (margin 0)
	# evaluated in hazard-local space (anchor = origin).
	if piece == null or not local_point.is_finite():
		return false
	var clip := clip_local(piece)
	if clip.has_area() and (local_point.x < clip.position.x or local_point.y < clip.position.y
			or local_point.x > clip.end.x or local_point.y > clip.end.y):
		return false
	match piece.kind:
		SHAPE_SECTOR:
			var distance := local_point.length()
			if distance > piece.radius:
				return false
			if distance < 0.0001:
				return true
			return absf(wrapf(atan2(local_point.y, local_point.x) - piece.facing, -PI, PI)) <= piece.half_angle
		SHAPE_LANE:
			var axis := piece.direction()
			var along := local_point.dot(axis)
			var across := absf(local_point.cross(axis))
			return along >= 0.0 and along <= piece.length and across <= piece.half_width
		SHAPE_ARC:
			var distance := local_point.length()
			if distance < piece.inner_radius or distance > piece.outer_radius:
				return false
			return fposmod(atan2(local_point.y, local_point.x) - piece.start_angle, TAU) <= piece.sweep
	return false


static func local_depth(piece: HazardShape, local_point: Vector2) -> float:
	# CPU mirror of the shader's depth() (colour selection only).
	if piece == null:
		return -INF
	var result := 0.0
	match piece.kind:
		SHAPE_SECTOR:
			var distance := local_point.length()
			var room := piece.half_angle - absf(wrapf(atan2(local_point.y, local_point.x) - piece.facing, -PI, PI))
			var side := 0.0
			if room >= 0.0:
				side = distance if room >= PI * 0.5 else distance * sin(room)
			else:
				side = -distance * sin(minf(-room, PI * 0.5))
			result = minf(piece.radius - distance, side)
		SHAPE_LANE:
			var axis := piece.direction()
			var along := local_point.dot(axis)
			var across := absf(local_point.cross(axis))
			result = minf(minf(along, piece.length - along), piece.half_width - across)
		SHAPE_ARC:
			var distance := local_point.length()
			result = minf(distance - piece.inner_radius, piece.outer_radius - distance)
			var into := fposmod(atan2(local_point.y, local_point.x) - piece.start_angle, TAU)
			if into <= piece.sweep:
				result = minf(result, minf(into, piece.sweep - into) * distance)
			else:
				result = minf(result, -minf(into - piece.sweep, TAU - into) * distance)
	var clip := clip_local(piece)
	if clip.has_area():
		result = minf(result, minf(minf(local_point.x - clip.position.x, local_point.y - clip.position.y),
			minf(clip.end.x - local_point.x, clip.end.y - local_point.y)))
	return result


static func ground_bounds(piece: HazardShape) -> Rect2:
	# Local axis-aligned box of the exact shape (sector apex + arc ends + axis
	# crossings, lane corners, band ends / radii / crossings), intersected with
	# the clip rect and grown by one cell. Empty when the clip removes it all.
	if piece == null:
		return Rect2()
	var points: Array[Vector2] = []
	match piece.kind:
		SHAPE_SECTOR:
			points.append(Vector2.ZERO)
			var angles: Array[float] = [piece.facing - piece.half_angle, piece.facing + piece.half_angle]
			for quarter in range(-8, 9):
				var axis_angle := float(quarter) * PI * 0.5
				if absf(wrapf(axis_angle - piece.facing, -PI, PI)) <= piece.half_angle:
					angles.append(axis_angle)
			for angle in angles:
				points.append(Vector2(cos(angle), sin(angle)) * piece.radius)
		SHAPE_LANE:
			var axis := piece.direction()
			var side := Vector2(-axis.y, axis.x) * piece.half_width
			points.append_array([side, -side, axis * piece.length + side, axis * piece.length - side])
		SHAPE_ARC:
			var angles: Array[float] = [piece.start_angle, piece.start_angle + piece.sweep]
			for quarter in range(8):
				var axis_angle := float(quarter) * PI * 0.5
				if fposmod(axis_angle - piece.start_angle, TAU) <= piece.sweep:
					angles.append(axis_angle)
			for angle in angles:
				var unit := Vector2(cos(angle), sin(angle))
				points.append(unit * piece.inner_radius)
				points.append(unit * piece.outer_radius)
	if points.is_empty():
		return Rect2()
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
		Kind.SICKLE:
			return 3
		Kind.SPIKE:
			return 5
	return 4


static func variant_count(kind: int) -> int:
	match kind:
		Kind.SPIKE:
			return SPIKE_VARIANTS
		Kind.RIB:
			return RIB_VARIANTS
	return 1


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

static func _ellipse(canvas: GunArt.Canvas, center: Vector2, rx: float, ry: float, key: int) -> void:
	var span := ceili(maxf(rx, ry)) + 1
	for y in range(floori(center.y) - span, floori(center.y) + span + 1):
		for x in range(floori(center.x) - span, floori(center.x) + span + 1):
			var dx := (float(x) + 0.5 - center.x) / rx
			var dy := (float(y) + 0.5 - center.y) / ry
			if dx * dx + dy * dy <= 1.0:
				canvas.put(Vector2i(x, y), key)


static func _crescent(canvas: GunArt.Canvas, outer_center: Vector2, outer: float, inner_center: Vector2, inner: float,
		key: int, edge_key: int) -> void:
	# The texels inside the outer disc and outside the inner one; the outermost
	# texel row of the blade gets edge_key (the bright cutting edge).
	for y in range(canvas.height):
		for x in range(canvas.width):
			var point := Vector2(float(x) + 0.5, float(y) + 0.5)
			var reach := point.distance_to(outer_center)
			if reach <= outer and point.distance_to(inner_center) > inner:
				canvas.put(Vector2i(x, y), edge_key if reach > outer - 1.0 else key)


static func _spike(canvas: GunArt.Canvas, top: int, bottom: int, lean: int, base_half: float) -> void:
	# One bone spike: a narrow tip widening to its base, light left flank,
	# shaded right flank, a highlight tip texel.
	var rows := maxi(bottom - top, 1)
	for y in range(top, bottom + 1):
		var share := float(y - top) / float(rows)
		var half := lerpf(0.5, base_half, share)
		var middle := float(canvas.width) * 0.5 + float(lean) * (1.0 - share)
		for x in range(canvas.width):
			var offset := float(x) + 0.5 - middle
			if absf(offset) > half:
				continue
			var key := K_BODY
			if y == top:
				key = K_CORE
			elif offset < -half + 1.0:
				key = K_LIGHT
			elif offset > half - 1.0:
				key = K_DARK
			canvas.put(Vector2i(x, y), key)


static func _arch(canvas: GunArt.Canvas, center: Vector2, rx: float, ry: float, thickness: float, top_cut: float) -> void:
	# A bone rib arch: the ring between two ellipses, upper half only, from
	# the base row up to top_cut (a lower cut = a lower rise).
	for y in range(canvas.height):
		for x in range(canvas.width):
			var dx := float(x) + 0.5 - center.x
			var dy := float(y) + 0.5 - center.y
			if dy > 0.0 or float(y) < top_cut:
				continue
			var outer := (dx * dx) / (rx * rx) + (dy * dy) / (ry * ry)
			var inner := (dx * dx) / ((rx - thickness) * (rx - thickness)) + (dy * dy) / ((ry - thickness) * (ry - thickness))
			if outer <= 1.0 and inner > 1.0:
				canvas.put(Vector2i(x, y), K_LIGHT if dx < 0.0 else K_BODY)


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


static func _sickle_canvas(frame_index: int) -> GunArt.Canvas:
	# The Grave Cleave's cut: an angular bone-white crescent with a violet
	# grave glow under it; forming, full cut, breaking trail.
	var canvas := GunArt.Canvas.new(SICKLE_SIZE.x, SICKLE_SIZE.y)
	match frame_index:
		SICKLE_FORMING:
			_crescent(canvas, Vector2(8.5, 10.5), 6.0, Vector2(8.5, 11.6), 5.4, K_LIGHT, K_LIGHT)
			canvas.put(Vector2i(3, 8), K_ACCENT)
			canvas.put(Vector2i(13, 8), K_ACCENT)
		SICKLE_FULL:
			_crescent(canvas, Vector2(8.5, 10.2), 7.6, Vector2(8.5, 12.2), 6.4, K_LIGHT, K_CORE)
			for x: int in [5, 8, 11]:
				canvas.put(Vector2i(x, 8), K_ACCENT)
			canvas.put(Vector2i(8, 6), K_DARK)
		_:
			_crescent(canvas, Vector2(8.5, 10.2), 7.6, Vector2(8.5, 12.2), 6.4, K_BODY, K_LIGHT)
			for y in range(canvas.height):
				for x in range(canvas.width):
					if (x + y) % 3 == 0 and canvas.at(x, y) != K_EMPTY:
						canvas.keys[y * canvas.width + x] = K_EMPTY
			for at: Vector2i in [Vector2i(4, 8), Vector2i(12, 7), Vector2i(9, 9)]:
				canvas.put(at, K_ACCENT)
	_outline(canvas)
	return canvas


static func _spike_canvas(variant: int, frame_index: int) -> GunArt.Canvas:
	# One Death Furrow bone spike; the variant changes lean and width so a run
	# of spikes never repeats. Violet only at the cracked foot.
	var canvas := GunArt.Canvas.new(SPIKE_SIZE.x, SPIKE_SIZE.y)
	var lean := 1 if variant == 1 else (-1 if variant == 2 else 0)
	var wide := 0.4 if variant == 0 else 0.0
	match frame_index:
		SPIKE_BUMP:
			_ellipse(canvas, Vector2(3.5, 11.0), 2.4, 1.2, K_BODY)
			canvas.put(Vector2i(3, 10), K_LIGHT)
			canvas.put(Vector2i(2, 11), K_ACCENT)
			canvas.put(Vector2i(4, 11), K_DARK)
		SPIKE_HALF:
			_spike(canvas, 7, 11, lean, 1.7 + wide)
			canvas.put(Vector2i(1, 11), K_ACCENT)
		SPIKE_FULL:
			_spike(canvas, 2, 11, lean, 2.0 + wide)
			canvas.put(Vector2i(1, 11), K_ACCENT)
			canvas.put(Vector2i(5, 11), K_ACCENT)
		SPIKE_BROKEN:
			_spike(canvas, 6, 11, 0, 1.9 + wide)
			canvas.put(Vector2i(3, 6), K_DARK)
			canvas.put(Vector2i(5, 4), K_BODY)
		_:
			for at: Vector2i in [Vector2i(1, 11), Vector2i(3, 10), Vector2i(5, 11)]:
				canvas.put(at, K_BODY)
				canvas.put(at + Vector2i(0, 1), K_DARK)
	_outline(canvas)
	return canvas


static func _rib_canvas(variant: int, frame_index: int) -> GunArt.Canvas:
	# One Burial Ring bone arch (a rib rising out of the grave): low rise, high
	# rise (two stepped drawings), collapse, rubble.
	var canvas := GunArt.Canvas.new(RIB_SIZE.x, RIB_SIZE.y)
	var rx := 4.6 if variant == 0 else 4.1
	var shift := 0.0 if variant == 0 else 0.5
	var base := Vector2(5.5 + shift, 10.0)
	match frame_index:
		RIB_LOW:
			_arch(canvas, base, rx, 3.0, 1.3, 6.0)
			canvas.put(Vector2i(2, 9), K_ACCENT)
			canvas.put(Vector2i(8, 9), K_ACCENT)
		RIB_HIGH:
			_arch(canvas, base, rx, 8.0, 1.6, 0.0)
			canvas.put(Vector2i(roundi(base.x - 0.5), 2), K_CORE)
			canvas.put(Vector2i(2, 9), K_ACCENT)
			canvas.put(Vector2i(8, 9), K_ACCENT)
		RIB_COLLAPSE:
			_arch(canvas, base, rx, 5.0, 1.5, 5.0)
			for y in range(canvas.height):
				for x in range(canvas.width):
					if x >= 5 and x <= 6 and canvas.at(x, y) != K_EMPTY:
						canvas.keys[y * canvas.width + x] = K_EMPTY
			canvas.put(Vector2i(5, 9), K_DARK)
		_:
			for at: Vector2i in [Vector2i(2, 9), Vector2i(5, 8), Vector2i(8, 9)]:
				canvas.put(at, K_BODY)
				canvas.put(at + Vector2i(1, 0), K_DARK)
	_outline(canvas)
	return canvas


static func _canvas(kind: int, variant: int, frame_index: int) -> GunArt.Canvas:
	match kind:
		Kind.SPIKE:
			return _spike_canvas(variant, frame_index)
		Kind.RIB:
			return _rib_canvas(variant, frame_index)
	return _sickle_canvas(frame_index)


static func _build_atlas() -> void:
	var entries: Array = []
	for kind: int in [Kind.SICKLE, Kind.SPIKE, Kind.RIB]:
		for variant in range(variant_count(kind)):
			for frame_index in range(frame_count(kind)):
				var canvas := _canvas(kind, variant, frame_index)
				entries.append([key_of(kind, variant, frame_index), canvas, Vector2(float(canvas.width) * 0.5, float(canvas.height))])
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
		var origin := places[index]
		for y in range(canvas.height):
			for x in range(canvas.width):
				var key := canvas.at(x, y)
				if key != K_EMPTY:
					var color: Color = BONE_COLORS[key]
					image.set_pixel(origin.x + x, origin.y + y, Color(color.r, color.g, color.b, 1.0))
		var rect := Rect2i(origin, Vector2i(canvas.width, canvas.height))
		var uv := Rect2(Vector2(origin) / Vector2(ATLAS_WIDTH, height), Vector2(rect.size) / Vector2(ATLAS_WIDTH, height))
		_cells[int(entry[0])] = [rect, entry[2], uv]
	_atlas_image = image
	_atlas = ImageTexture.create_from_image(image)
	atlas_builds += 1
