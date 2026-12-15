extends MeshInstance3D

# ---------------------------------------------------------------------------
# OrbitSweepView: the pixel FOOTPRINT + DIRECTION warning of ONE orbiting
# escalated-slam lava column (escalation Phase 2, docs/ARCHITECTURE.md "Escalated
# slam orbit"). Presentation only: it never decides contact, damage or timing,
# plays no sound and draws from no RNG.
#
# WHAT IT SHOWS
#   WARNING  the WHOLE swept footprint the column will cover during its ACTIVE
#            phase (every ground point within the column's hurt radius of the
#            orbit arc from its start bearing to its final bearing) plus
#            CHEVRONS pointing in the rotation direction. The column itself
#            keeps its own pixel warning at its start position (it does not
#            move before it is ACTIVE).
#   ACTIVE   only the REMAINING footprint (current bearing -> final bearing):
#            the danger still ahead, shrinking with the real motion.
#   FADING / evicted / freed: hidden (the column no longer hurts).
#
# PIXEL STYLE (the boss ground style; no TIME, no texture)
#   0.1 m cells anchored on the orbit centre. COVER RULE: a cell is drawn when
#   its centre lies within half a cell diagonal of the region, so the staircase
#   CONTAINS the exact footprint (superset, never shrunk). Only the OUTLINE
#   cells and a sparse checker of the interior are drawn, at low alpha, in the
#   lava palette (HazardPixelArt.LAVA_COLORS); the chevrons use the brighter
#   lava glow. render_priority FOOTPRINT_PRIORITY sits below the columns'
#   own pixel views; depth_draw_never like every ground slot.
#
# OWNERSHIP: a top_level child of its column (world space), freed with it.
# ---------------------------------------------------------------------------

const PixelArt := preload("res://scripts/hazards/hazard_pixel_art.gd")
const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")

const CELL_SIZE := 0.1
const COVER_MARGIN := 0.0708
const FOOTPRINT_PRIORITY := -2
const OUTLINE_ALPHA := 0.6
const FILL_ALPHA := 0.18
const CHEVRON_ALPHA := 0.8
const CHEVRON_COUNT := 2
const LIFT := 0.03

const SHADER_CODE := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, blend_mix, depth_draw_never;
// Step 10 escalated-slam orbit footprint (orbit_sweep_view.gd PIXEL STYLE).
// q = world (x, z) offset from the orbit centre. No TIME.
uniform float half_size = 1.0;
uniform float ring_radius = 5.5;
uniform float column_radius = 1.5;
uniform float arc_from = 0.0;
uniform float arc_to = 0.0;
uniform float direction = 1.0;
uniform vec3 c_outline : source_color = vec3(0.55, 0.13, 0.06);
uniform vec3 c_base : source_color = vec3(0.95, 0.38, 0.12);
uniform vec3 c_chevron : source_color = vec3(1.0, 0.62, 0.14);
uniform float outline_alpha = 0.6;
uniform float fill_alpha = 0.18;
uniform float chevron_alpha = 0.8;
const float CELL = 0.1;
const float MARGIN = 0.0708;
const float TAU_C = 6.2831853;
varying vec2 local_m;

void vertex() {
	local_m = VERTEX.xz * half_size * 2.0;
}

float arc_dist(vec2 q) {
	float r = length(q);
	if (r < 0.000001) {
		return ring_radius;
	}
	float lo = min(arc_from, arc_to);
	float span = min(abs(arc_to - arc_from), TAU_C);
	float rel = mod(atan(q.y, q.x) - lo, TAU_C);
	if (rel <= span) {
		return abs(r - ring_radius);
	}
	vec2 a = vec2(cos(arc_from), sin(arc_from)) * ring_radius;
	vec2 b = vec2(cos(arc_to), sin(arc_to)) * ring_radius;
	return min(length(q - a), length(q - b));
}

bool covered(ivec2 c) {
	vec2 centre = (vec2(c) + vec2(0.5)) * CELL;
	return arc_dist(centre) <= column_radius + MARGIN;
}

bool chevron(vec2 centre) {
	float span = min(abs(arc_to - arc_from), TAU_C);
	float r = length(centre);
	float bearing = atan(centre.y, centre.x);
	float rel = direction > 0.0 ? mod(bearing - arc_from, TAU_C) : mod(arc_from - bearing, TAU_C);
	if (rel > span || span < 0.0001) {
		return false;
	}
	float along = rel * ring_radius;
	float across = r - ring_radius;
	if (abs(across) > column_radius * 0.75) {
		return false;
	}
	float length_m = span * ring_radius;
	for (int k = 1; k <= 2; k++) {
		float tip = length_m * float(k) / 3.0;
		if (abs((along - tip) + 0.8 * abs(across)) < CELL * 0.9) {
			return true;
		}
	}
	return false;
}

void fragment() {
	vec2 q = local_m;
	ivec2 c = ivec2(floor(q / CELL));
	if (!covered(c)) {
		discard;
	}
	vec2 centre = (vec2(c) + vec2(0.5)) * CELL;
	if (chevron(centre)) {
		ALBEDO = c_chevron;
		ALPHA = chevron_alpha;
	} else {
		bool edge = !covered(c + ivec2(1, 0)) || !covered(c - ivec2(1, 0)) || !covered(c + ivec2(0, 1))
			|| !covered(c - ivec2(0, 1));
		// abs(): cells left of / below the centre have negative indices.
		bool sparse = ((abs(c.x) + abs(c.y)) & 1) == 0 && (abs(c.y) % 3) == 0;
		if (!edge && !sparse) {
			discard;
		}
		ALBEDO = edge ? c_outline : c_base;
		ALPHA = edge ? outline_alpha : fill_alpha;
	}
}
"""

static var _shader: Shader = null

var _material: ShaderMaterial = null
var shown := false
# The last shown geometry (tests and probes; gameplay never reads it).
var shown_center := Vector3.ZERO
var shown_from: float = 0.0
var shown_to: float = 0.0
var shown_direction: float = 1.0
var shown_ring_radius: float = 0.0
var shown_column_radius: float = 0.0
var shows: int = 0
var hides: int = 0


static func shader() -> Shader:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER_CODE
	return _shader


func setup() -> void:
	# Call once right after add_child (the column attaches its orbit).
	name = "OrbitSweepView"
	top_level = true
	global_transform = Transform3D.IDENTITY
	mesh = SharedGeometry.plane(Vector2.ONE)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_material = ShaderMaterial.new()
	_material.shader = shader()
	_material.render_priority = FOOTPRINT_PRIORITY
	_material.set_shader_parameter(&"c_outline", PixelArt.LAVA_COLORS[2])
	_material.set_shader_parameter(&"c_base", PixelArt.LAVA_COLORS[3])
	_material.set_shader_parameter(&"c_chevron", PixelArt.LAVA_COLORS[4])
	_material.set_shader_parameter(&"outline_alpha", OUTLINE_ALPHA)
	_material.set_shader_parameter(&"fill_alpha", FILL_ALPHA)
	_material.set_shader_parameter(&"chevron_alpha", CHEVRON_ALPHA)
	material_override = _material
	visible = false


static func region_distance(q: Vector2, ring_radius: float, from_angle: float, to_angle: float) -> float:
	# CPU mirror of the shader's arc_dist (q = world (x, z) offset).
	var r := q.length()
	if r < 0.000001:
		return ring_radius
	var low := minf(from_angle, to_angle)
	var span := minf(absf(to_angle - from_angle), TAU)
	var relative := fposmod(atan2(q.y, q.x) - low, TAU)
	if relative <= span:
		return absf(r - ring_radius)
	var a := Vector2(cos(from_angle), sin(from_angle)) * ring_radius
	var b := Vector2(cos(to_angle), sin(to_angle)) * ring_radius
	return minf(q.distance_to(a), q.distance_to(b))


static func cell_covered(cell: Vector2i, ring_radius: float, column_radius: float, from_angle: float,
		to_angle: float) -> bool:
	# CPU mirror of the shader's covered() (COVER RULE).
	var centre := (Vector2(cell) + Vector2(0.5, 0.5)) * CELL_SIZE
	return region_distance(centre, ring_radius, from_angle, to_angle) <= column_radius + COVER_MARGIN


static func point_covered(q: Vector2, ring_radius: float, column_radius: float, from_angle: float,
		to_angle: float) -> bool:
	# Is this offset inside a drawn cell? (Superset of the exact footprint.)
	return cell_covered(Vector2i(floori(q.x / CELL_SIZE), floori(q.y / CELL_SIZE)), ring_radius, column_radius,
		from_angle, to_angle)


func show_arc(center: Vector3, ring_radius: float, column_radius: float, from_angle: float, to_angle: float,
		direction_sign: float, ground_y: float) -> void:
	if _material == null:
		return
	if not center.is_finite() or not is_finite(from_angle) or not is_finite(to_angle) \
			or absf(to_angle - from_angle) <= 0.0001 or ring_radius <= 0.0:
		hide_arc()
		return
	var half := ring_radius + column_radius + 2.0 * CELL_SIZE
	global_transform = Transform3D(Basis.from_scale(Vector3(half * 2.0, 1.0, half * 2.0)),
		Vector3(center.x, ground_y + LIFT, center.z))
	_material.set_shader_parameter(&"half_size", half)
	_material.set_shader_parameter(&"ring_radius", ring_radius)
	_material.set_shader_parameter(&"column_radius", column_radius)
	_material.set_shader_parameter(&"arc_from", from_angle)
	_material.set_shader_parameter(&"arc_to", to_angle)
	_material.set_shader_parameter(&"direction", 1.0 if direction_sign >= 0.0 else -1.0)
	shown_center = center
	shown_from = from_angle
	shown_to = to_angle
	shown_direction = 1.0 if direction_sign >= 0.0 else -1.0
	shown_ring_radius = ring_radius
	shown_column_radius = column_radius
	if not shown:
		shows += 1
	shown = true
	visible = true


func hide_arc() -> void:
	if shown:
		hides += 1
	shown = false
	visible = false


func is_shown() -> bool:
	return shown and visible


func state() -> Dictionary:
	# Plain copies of what the material REALLY holds (tests, probes).
	if _material == null:
		return {}
	return {"visible": visible, "shown": shown, "arc_from": float(_material.get_shader_parameter(&"arc_from")),
		"arc_to": float(_material.get_shader_parameter(&"arc_to")),
		"direction": float(_material.get_shader_parameter(&"direction")),
		"ring_radius": float(_material.get_shader_parameter(&"ring_radius")),
		"column_radius": float(_material.get_shader_parameter(&"column_radius")),
		"center": shown_center, "shows": shows, "hides": hides}
