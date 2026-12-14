extends MeshInstance3D

# ---------------------------------------------------------------------------
# ChargeFanView: the SUBTLE pixel "possible turning" fan of ONE tracked charge
# (Step 10 "Charge tracking", docs/ARCHITECTURE.md). Presentation only: it
# never decides contact, damage, timing, slots or budgets, plays no sound and
# draws from no RNG.
#
# WHAT IT SHOWS
# While a tracked charge may still correct its heading (the telegraph / windup
# and the early tracked part of the real movement), the danger is NOT a fixed
# straight lane. The owner keeps its normal lane (the current heading) and
# shows this fan UNDER it: every ground point within `half_width` of a
# straight path that starts at the apex, turns by at most `half_angle` and is
# at most `length` long. That region CONTAINS every position the body centre
# can reach (headings within +-half_angle keep the displacement inside the
# cone; the path is never longer than its budget), widened by the lane half
# width, so it never promises a false safe area. The owner hides the fan the
# moment correction ends (lock or exhausted budget): from then on its normal
# lane alone is the clear, fixed remaining path.
#
# PIXEL STYLE (the specialist / boss ground style; no TIME, no texture)
#   0.1 m cells anchored on the apex along the shown heading. COVER RULE: a
#   cell is drawn when its centre lies within half a cell diagonal of the
#   region, so the staircase CONTAINS the exact region (superset, never
#   shrunk). Only the OUTLINE cells (a 4-neighbour not covered) and a sparse
#   checker of the interior are drawn, at low alpha: a faint dashed fan, not
#   a second lane. Palette: the owner's own lane outline / base colours.
#   render_priority FAN_PRIORITY sits below every lane (GROUND_PRIORITY -1),
#   so the real lane always reads on top. depth_draw_never like the lanes;
#   the boss rise / sink layering of the body is untouched (this is a ground
#   slot only).
#
# OWNERSHIP AND LIFECYCLE
#   A top_level child of its owner (world space): freed with the owner.
#   clear(): owner death, stagger, recovery, burrow, NOTIFICATION_DISABLED
#   (secured finale freeze) and CombatController.clear_attack_presentation
#   (travel, result, finale) through GROUP. One ShaderMaterial per view; the
#   plane mesh and the shader are shared.
# ---------------------------------------------------------------------------

const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")

const GROUP := &"charge_fan_view"
const CELL_SIZE := 0.1
# Half a cell diagonal: the COVER RULE margin (see PIXEL STYLE).
const COVER_MARGIN := 0.0708
const FAN_PRIORITY := -2
const OUTLINE_ALPHA := 0.55
const FILL_ALPHA := 0.16
const MAX_HALF_ANGLE := PI * 0.5

const FAN_SHADER_CODE := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, blend_mix, depth_draw_never;
// Step 10 tracked-charge fan (charge_fan_view.gd PIXEL STYLE). The region is
// every point within half_width of a path of length fan_length from the apex
// whose heading stays within +-half_angle of the shown axis. No TIME.
uniform vec2 half_size = vec2(1.0, 1.0);
uniform float along_center = 0.0;
uniform float half_angle = 0.0;
uniform float half_width = 0.5;
uniform float fan_length = 1.0;
uniform vec3 c_outline : source_color = vec3(0.24, 0.03, 0.05);
uniform vec3 c_base : source_color = vec3(0.5, 0.06, 0.07);
uniform float outline_alpha = 0.55;
uniform float fill_alpha = 0.16;
const float CELL = 0.1;
const float MARGIN = 0.0708;
varying vec2 local_m;

void vertex() {
	local_m = VERTEX.xz * half_size * 2.0;
}

float seg_dist(vec2 q, vec2 b) {
	float l2 = dot(b, b);
	float t = l2 > 0.000001 ? clamp(dot(q, b) / l2, 0.0, 1.0) : 0.0;
	return length(q - b * t);
}

float region_dist(vec2 q) {
	// q.x across (right), q.y forward from the apex.
	float r = length(q);
	float psi = abs(atan(q.x, q.y));
	if (psi <= half_angle) {
		return max(0.0, r - fan_length);
	}
	vec2 edge = vec2(sin(half_angle), cos(half_angle)) * fan_length;
	return seg_dist(vec2(abs(q.x), q.y), edge);
}

bool covered(ivec2 c) {
	vec2 centre = (vec2(c) + vec2(0.5)) * CELL;
	return region_dist(centre) <= half_width + MARGIN;
}

void fragment() {
	vec2 q = vec2(local_m.x, along_center - local_m.y);
	ivec2 c = ivec2(floor(q / CELL));
	if (!covered(c)) {
		discard;
	}
	bool edge = !covered(c + ivec2(1, 0)) || !covered(c - ivec2(1, 0)) || !covered(c + ivec2(0, 1))
		|| !covered(c - ivec2(0, 1));
	bool sparse = ((c.x + c.y) & 1) == 0 && (c.y % 3) == 0;
	if (!edge && !sparse) {
		discard;
	}
	ALBEDO = edge ? c_outline : c_base;
	ALPHA = edge ? outline_alpha : fill_alpha;
}
"""

static var _shader: Shader = null

var _material: ShaderMaterial = null
var shown := false
# The last shown geometry (tests and probes read it; gameplay never does).
var fan_apex := Vector3.ZERO
var fan_direction := Vector3.FORWARD
var fan_half_angle: float = 0.0
var fan_half_width: float = 0.0
var fan_length: float = 0.0
# Diagnostics.
var shows: int = 0
var hides: int = 0
var clears: int = 0


static func shader() -> Shader:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = FAN_SHADER_CODE
	return _shader


func setup(outline: Color, base: Color) -> void:
	# Call once right after add_child (the owner's _ready).
	name = "ChargeTrackingFan"
	top_level = true
	global_transform = Transform3D.IDENTITY
	mesh = SharedGeometry.plane(Vector2.ONE)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_material = ShaderMaterial.new()
	_material.shader = shader()
	_material.render_priority = FAN_PRIORITY
	_material.set_shader_parameter(&"c_outline", outline)
	_material.set_shader_parameter(&"c_base", base)
	_material.set_shader_parameter(&"outline_alpha", OUTLINE_ALPHA)
	_material.set_shader_parameter(&"fill_alpha", FILL_ALPHA)
	material_override = _material
	visible = false
	add_to_group(GROUP)


static func half_extent(half_angle: float, half_width: float, length: float) -> Vector2:
	# (across, along) half extents of the plane that holds every drawn cell.
	var angle := clampf(half_angle, 0.0, MAX_HALF_ANGLE)
	var across := maxf(half_width, 0.0) + maxf(length, 0.0) * sin(angle) + 2.0 * CELL_SIZE
	var along := maxf(length, 0.0) * 0.5 + maxf(half_width, 0.0) + 2.0 * CELL_SIZE
	return Vector2(across, along)


static func region_distance(q: Vector2, half_angle: float, length: float) -> float:
	# CPU mirror of the shader's region_dist (q.x across, q.y forward).
	var angle := clampf(half_angle, 0.0, MAX_HALF_ANGLE)
	var r := q.length()
	var psi := absf(atan2(q.x, q.y))
	if psi <= angle:
		return maxf(0.0, r - length)
	var edge := Vector2(sin(angle), cos(angle)) * length
	var p := Vector2(absf(q.x), q.y)
	var l2 := edge.length_squared()
	var t := clampf(p.dot(edge) / l2, 0.0, 1.0) if l2 > 0.000001 else 0.0
	return p.distance_to(edge * t)


static func cell_covered(cell: Vector2i, half_angle: float, half_width: float, length: float) -> bool:
	# CPU mirror of the shader's covered() (COVER RULE).
	var centre := (Vector2(cell) + Vector2(0.5, 0.5)) * CELL_SIZE
	return region_distance(centre, half_angle, length) <= half_width + COVER_MARGIN


static func point_covered(q: Vector2, half_angle: float, half_width: float, length: float) -> bool:
	# Is this fan-space point inside a drawn cell? (Superset of the region.)
	return cell_covered(Vector2i(floori(q.x / CELL_SIZE), floori(q.y / CELL_SIZE)), half_angle, half_width, length)


static func to_fan_space(apex: Vector3, direction: Vector3, point: Vector3) -> Vector2:
	# World point -> (across to the right, forward) relative to the apex.
	var forward := Vector3(direction.x, 0.0, direction.z)
	forward = forward.normalized() if forward.length_squared() > 0.000001 else Vector3.FORWARD
	var right := Vector3(-forward.z, 0.0, forward.x)
	var offset := Vector3(point.x - apex.x, 0.0, point.z - apex.z)
	return Vector2(offset.dot(right), offset.dot(forward))


func show_fan(apex: Vector3, direction: Vector3, half_angle: float, half_width: float, length: float,
		lift: float) -> void:
	# Places (or re-places) the fan: apex = the body's CURRENT centre, the
	# shown heading, the REMAINING possible correction and the REMAINING path.
	if _material == null:
		return
	var angle := clampf(half_angle, 0.0, MAX_HALF_ANGLE) if is_finite(half_angle) else 0.0
	var width := maxf(half_width, 0.0) if is_finite(half_width) else 0.0
	var reach := maxf(length, 0.0) if is_finite(length) else 0.0
	if angle <= 0.0 or reach <= 0.0 or not apex.is_finite():
		hide_fan()
		return
	var forward := Vector3(direction.x, 0.0, direction.z)
	forward = forward.normalized() if forward.is_finite() and forward.length_squared() > 0.000001 else Vector3.FORWARD
	var half := half_extent(angle, width, reach)
	var along_center := reach * 0.5
	var centre := apex + forward * along_center
	var yaw := atan2(-forward.x, -forward.z)
	global_transform = Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(half.x * 2.0, 1.0, half.y * 2.0)),
		Vector3(centre.x, apex.y + lift, centre.z))
	_material.set_shader_parameter(&"half_size", half)
	_material.set_shader_parameter(&"along_center", along_center)
	_material.set_shader_parameter(&"half_angle", angle)
	_material.set_shader_parameter(&"half_width", width)
	_material.set_shader_parameter(&"fan_length", reach)
	fan_apex = apex
	fan_direction = forward
	fan_half_angle = angle
	fan_half_width = width
	fan_length = reach
	if not shown:
		shows += 1
	shown = true
	visible = true


func hide_fan() -> void:
	if shown:
		hides += 1
	shown = false
	visible = false


func clear() -> void:
	# Death, recovery, travel, result, secured finale: the fan ends now.
	hide_fan()
	clears += 1


func is_shown() -> bool:
	return shown and visible


func _notification(what: int) -> void:
	# The secured finale freezes enemies with PROCESS_MODE_DISABLED: no fan
	# may stay on the ground for a frozen attack.
	if what == NOTIFICATION_DISABLED:
		hide_fan()


func state() -> Dictionary:
	# Plain copies of what the material REALLY holds (tests, probes).
	if _material == null:
		return {}
	return {"visible": visible, "shown": shown, "half_angle": float(_material.get_shader_parameter(&"half_angle")),
		"half_width": float(_material.get_shader_parameter(&"half_width")),
		"length": float(_material.get_shader_parameter(&"fan_length")),
		"along_center": float(_material.get_shader_parameter(&"along_center")),
		"half_size": _material.get_shader_parameter(&"half_size"), "transform": global_transform,
		"apex": fan_apex, "direction": fan_direction, "shows": shows, "hides": hides, "clears": clears}
