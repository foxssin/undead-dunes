class_name HazardShape
extends RefCounted

# ---------------------------------------------------------------------------
# HazardShape: the pure, bounded GEOMETRY of one non-circular ground hazard.
#
# WHY IT EXISTS
# The HazardField (scripts/hazards/hazard_field.gd) is the single owner of
# temporary ground hazards; every hazard is judged by the Arena's ONE contact
# poll (CombatController.poll_contact_hits -> HazardField.find_touching ->
# _try_contact_hit), so global immunity, Sand Step / Ultimate protection and
# the cures-first order apply automatically. The shipped hazards are discs.
# The Gravebound Pursuer needs three other honest shapes (a 150 degree blade
# SECTOR, a straight furrow LANE segment and a broken burial-ring ARC). They
# travel through the very same pipeline: a hazard node created with a shape
# answers contains_point() with THIS model and draws THIS model, so the marked
# area and the hurt area are one object and can never drift apart.
#
# CONVENTION (identical to the boss charge lane and the hazard discs)
#   Every test is on the world X/Z plane (Vector2(x, z)); angles are
#   atan2(z, x). A point is INSIDE when the PLAYER'S CENTRE is inside the
#   drawn shape (plus the definition's contact_margin; the Pursuer's hazards
#   use 0, so the drawn edge IS the hurt edge).
#   SECTOR  apex = anchor, radius, facing +/- half_angle
#   LANE    from anchor along facing for `length`, +/- half_width
#   ARC     annular sector around anchor: inner..outer radius, from
#           start_angle counter-clockwise (atan2 space) for `sweep`
# WALL CLIPPING: `clip` is an AreaBounds rect (empty = unbounded desert). A
# point outside the rect is never inside the shape, and the mesh vertices are
# clamped into the same rect, so a hazard ends at the wall exactly like the
# boss charge lane does (the LANE is additionally shortened by its producer).
#
# BOUNDS (sanitized(); no data or caller can build a carpet)
#   every extent <= HARD_MAX_EXTENT metres, extra_warning <= HARD_MAX_EXTRA_
#   WARNING seconds, the mesh has at most MAX_SEGMENTS cells. Pure model: no
#   nodes, no autoload identifiers; safe to preload before autoloads exist.
# ---------------------------------------------------------------------------

enum Kind { SECTOR, LANE, ARC }
# Presentation only (the hazard node's ACTIVE look): never read by contains().
# QUAKE (appended, Abomination Escalation): cracked earth slabs that tremble
# late in the warning and burst up while ACTIVE (the Grave Quake bands).
enum Style { PLAIN, BLADE, BONES, QUAKE }

const HARD_MAX_EXTENT := 16.0
const HARD_MAX_EXTRA_WARNING := 2.0
const MAX_SEGMENTS := 32
const RIM_WIDTH := 0.14
# ACTIVE OVERRIDE (Abomination Escalation; opt-in, default -1 = none): a piece
# may carry its OWN active length, applied by the hazard node to its private
# definition copy after HazardDefinition.sanitized() (whose 0.5 s floor suits
# puddles). Bounded here so no caller can make an instant or a lasting band.
# Every older producer leaves it at -1, so their pieces are unchanged.
# SIGHT CHECK (Gravekeeper shovel fan; opt-in, default false = no ray): the
# piece only hurts a player that ONE world ray from the anchor can reach
# (InfectiousPuddle.contact_sight_clear), so a fan never strikes through a
# wall or solid prop inside its drawn area. The drawn area stays a superset of
# the hurt area (never an unmarked hit); contains_xz() is unchanged.
const HARD_MIN_ACTIVE_OVERRIDE := 0.2
const HARD_MAX_ACTIVE_OVERRIDE := 1.5

var kind: int = Kind.SECTOR
var style: int = Style.PLAIN
var anchor := Vector2.ZERO
var facing: float = 0.0
var radius: float = 1.0
var half_angle: float = PI * 0.25
var length: float = 1.0
var half_width: float = 0.5
var inner_radius: float = 1.0
var outer_radius: float = 2.0
var start_angle: float = 0.0
var sweep: float = PI * 0.5
var clip := Rect2()
# Seconds added to the definition's warning for THIS piece (staggered
# eruptions of one attack share a definition and differ only here).
var extra_warning: float = 0.0
# See ACTIVE OVERRIDE; <= 0 (or NaN) = use the definition's active_seconds.
var active_override: float = -1.0
# See SIGHT CHECK.
var sight_check := false


static func sector(apex: Vector2, facing_angle: float, reach: float, arc_degrees: float) -> HazardShape:
	var shape := HazardShape.new()
	shape.kind = Kind.SECTOR
	shape.anchor = apex
	shape.facing = facing_angle
	shape.radius = reach
	shape.half_angle = deg_to_rad(arc_degrees) * 0.5
	return shape.sanitized()


static func lane(start: Vector2, facing_angle: float, lane_length: float, lane_half_width: float) -> HazardShape:
	var shape := HazardShape.new()
	shape.kind = Kind.LANE
	shape.anchor = start
	shape.facing = facing_angle
	shape.length = lane_length
	shape.half_width = lane_half_width
	return shape.sanitized()


static func arc(center: Vector2, inner: float, outer: float, from_angle: float, arc_sweep: float) -> HazardShape:
	var shape := HazardShape.new()
	shape.kind = Kind.ARC
	shape.anchor = center
	shape.inner_radius = inner
	shape.outer_radius = outer
	shape.start_angle = from_angle
	shape.sweep = arc_sweep
	return shape.sanitized()


func sanitized() -> HazardShape:
	# A clamped COPY (NaN/INF safe). Callers keep the returned object.
	var copy := HazardShape.new()
	copy.kind = clampi(kind, 0, Kind.size() - 1)
	copy.style = clampi(style, 0, Style.size() - 1)
	copy.anchor = anchor if anchor.is_finite() else Vector2.ZERO
	copy.facing = wrapf(facing if is_finite(facing) else 0.0, -PI, PI)
	copy.radius = _clamp(radius, 0.1, HARD_MAX_EXTENT, 1.0)
	copy.half_angle = _clamp(half_angle, 0.01, PI, PI * 0.25)
	copy.length = _clamp(length, 0.0, HARD_MAX_EXTENT, 1.0)
	copy.half_width = _clamp(half_width, 0.05, HARD_MAX_EXTENT * 0.5, 0.5)
	copy.inner_radius = _clamp(inner_radius, 0.0, HARD_MAX_EXTENT, 1.0)
	copy.outer_radius = _clamp(outer_radius, copy.inner_radius + 0.05, HARD_MAX_EXTENT + 0.05, 2.0)
	copy.start_angle = wrapf(start_angle if is_finite(start_angle) else 0.0, 0.0, TAU)
	copy.sweep = _clamp(sweep, 0.01, TAU, PI * 0.5)
	copy.clip = clip if clip.position.is_finite() and clip.size.is_finite() else Rect2()
	copy.extra_warning = _clamp(extra_warning, 0.0, HARD_MAX_EXTRA_WARNING, 0.0)
	copy.active_override = -1.0
	if is_finite(active_override) and active_override > 0.0:
		copy.active_override = clampf(active_override, HARD_MIN_ACTIVE_OVERRIDE, HARD_MAX_ACTIVE_OVERRIDE)
	copy.sight_check = sight_check == true
	return copy


func has_active_override() -> bool:
	return active_override > 0.0


func direction() -> Vector2:
	return Vector2(cos(facing), sin(facing))


func anchor3(height: float = 0.0) -> Vector3:
	return Vector3(anchor.x, height, anchor.y)


# ------------------------------------------------------------------ queries --

func contains_xz(point: Vector2, margin: float = 0.0) -> bool:
	# THE hurt test (see CONVENTION). margin >= 0 widens every edge.
	if not point.is_finite():
		return false
	var grow := maxf(0.0, margin if is_finite(margin) else 0.0)
	if AreaBounds.is_bounded(clip) and not AreaBounds.contains(clip, Vector3(point.x, 0.0, point.y)):
		return false
	var offset := point - anchor
	match kind:
		Kind.SECTOR:
			var distance := offset.length()
			if distance > radius + grow:
				return false
			if distance < 0.0001:
				return true
			var difference := absf(wrapf(atan2(offset.y, offset.x) - facing, -PI, PI))
			if difference <= half_angle:
				return true
			# Margin around the two straight edges (perpendicular distance).
			if grow <= 0.0:
				return false
			return difference <= half_angle + PI * 0.5 and distance * sin(minf(difference - half_angle, PI * 0.5)) <= grow
		Kind.LANE:
			var axis := direction()
			var along := offset.dot(axis)
			var across := absf(offset.cross(axis))
			return along >= -grow and along <= length + grow and across <= half_width + grow
		Kind.ARC:
			var distance := offset.length()
			if distance < inner_radius - grow or distance > outer_radius + grow:
				return false
			var into := wrapf(atan2(offset.y, offset.x) - start_angle, 0.0, TAU)
			if into <= sweep:
				return true
			if grow <= 0.0:
				return false
			# Margin past either end of the arc (arc length at this radius).
			var past_end := (into - sweep) * distance
			var before_start := (TAU - into) * distance
			return minf(past_end, before_start) <= grow
	return false


func contains_point(point: Vector3, margin: float = 0.0) -> bool:
	return contains_xz(Vector2(point.x, point.z), margin)


func max_extent() -> float:
	# Farthest distance of any shape point from the anchor (bounded tests).
	match kind:
		Kind.SECTOR:
			return radius
		Kind.LANE:
			return Vector2(length, half_width).length()
		Kind.ARC:
			return outer_radius
	return 0.0


func area_estimate() -> float:
	match kind:
		Kind.SECTOR:
			return radius * radius * half_angle
		Kind.LANE:
			return length * half_width * 2.0
		Kind.ARC:
			return 0.5 * sweep * (outer_radius * outer_radius - inner_radius * inner_radius)
	return 0.0


func arc_end_angle() -> float:
	return start_angle + sweep


# ------------------------------------------------------------------- mesh --

func fill_triangles(height: float) -> PackedVector3Array:
	# Triangles in the hazard node's LOCAL space (anchor = origin), vertices
	# clamped into the clip rect (see WALL CLIPPING). Bounded: MAX_SEGMENTS.
	var points := PackedVector3Array()
	match kind:
		Kind.SECTOR:
			var count := _segments_for(half_angle * 2.0)
			for index in range(count):
				var a0 := facing - half_angle + half_angle * 2.0 * float(index) / float(count)
				var a1 := facing - half_angle + half_angle * 2.0 * float(index + 1) / float(count)
				_add_triangle(points, Vector2.ZERO, Vector2(cos(a0), sin(a0)) * radius, Vector2(cos(a1), sin(a1)) * radius,
					height)
		Kind.LANE:
			var axis := direction()
			var side := Vector2(-axis.y, axis.x) * half_width
			var count := clampi(int(ceilf(length / 1.5)), 1, MAX_SEGMENTS)
			for index in range(count):
				var near := axis * (length * float(index) / float(count))
				var far := axis * (length * float(index + 1) / float(count))
				_add_quad(points, near - side, near + side, far + side, far - side, height)
		Kind.ARC:
			_add_band(points, inner_radius, outer_radius, start_angle, sweep, height)
	return points


func rim_triangles(height: float) -> PackedVector3Array:
	# A thin bright edge on the boundary (same clamping), so the exact hurt
	# edge reads from the tilted camera.
	var points := PackedVector3Array()
	match kind:
		Kind.SECTOR:
			_add_band(points, maxf(0.0, radius - RIM_WIDTH), radius, facing - half_angle, half_angle * 2.0, height)
			for edge in [facing - half_angle, facing + half_angle]:
				var axis := Vector2(cos(float(edge)), sin(float(edge)))
				var side := Vector2(-axis.y, axis.x) * (RIM_WIDTH * 0.5)
				_add_quad(points, -side, side, axis * radius + side, axis * radius - side, height)
		Kind.LANE:
			var axis := direction()
			var normal := Vector2(-axis.y, axis.x)
			for sign_value in [-1.0, 1.0]:
				var outer := normal * half_width * float(sign_value)
				var inner := normal * (half_width - RIM_WIDTH) * float(sign_value)
				_add_quad(points, inner, outer, axis * length + outer, axis * length + inner, height)
			var end_side := normal * half_width
			_add_quad(points, axis * (length - RIM_WIDTH) - end_side, axis * (length - RIM_WIDTH) + end_side,
				axis * length + end_side, axis * length - end_side, height)
		Kind.ARC:
			_add_band(points, inner_radius, minf(outer_radius, inner_radius + RIM_WIDTH), start_angle, sweep, height)
			_add_band(points, maxf(inner_radius, outer_radius - RIM_WIDTH), outer_radius, start_angle, sweep, height)
	return points


func spike_points(max_points: int) -> PackedVector2Array:
	# Local X/Z spots for the eruption props (presentation), inside the shape
	# and inside the clip rect, at most max_points (bounded).
	var result := PackedVector2Array()
	var limit := clampi(max_points, 0, MAX_SEGMENTS)
	match kind:
		Kind.LANE:
			var axis := direction()
			var count := mini(limit, maxi(1, int(floorf(length / 0.9))))
			for index in range(count):
				var along := length * (float(index) + 0.5) / float(count)
				var wobble := Vector2(-axis.y, axis.x) * (half_width * 0.35 * (1.0 if index % 2 == 0 else -1.0))
				_append_inside(result, axis * along + wobble)
		Kind.ARC:
			var middle := (inner_radius + outer_radius) * 0.5
			var count := mini(limit, maxi(1, int(floorf(sweep * middle / 1.2))))
			for index in range(count):
				var angle := start_angle + sweep * (float(index) + 0.5) / float(count)
				_append_inside(result, Vector2(cos(angle), sin(angle)) * middle)
		Kind.SECTOR:
			var count := mini(limit, 5)
			for index in range(count):
				var angle := facing - half_angle + half_angle * 2.0 * (float(index) + 0.5) / float(maxi(count, 1))
				_append_inside(result, Vector2(cos(angle), sin(angle)) * radius * 0.7)
	return result


func snapshot() -> Dictionary:
	return {"kind": Kind.keys()[kind], "style": Style.keys()[style], "anchor": anchor, "facing": facing,
		"radius": radius, "half_angle_degrees": rad_to_deg(half_angle), "length": length, "half_width": half_width,
		"inner_radius": inner_radius, "outer_radius": outer_radius, "start_angle": start_angle, "sweep": sweep,
		"clip": clip, "extra_warning": extra_warning, "active_override": active_override, "sight_check": sight_check}


# --------------------------------------------------------------- internals --

func _segments_for(angle: float) -> int:
	return clampi(int(ceilf(angle / deg_to_rad(8.0))), 2, MAX_SEGMENTS)


func _add_band(points: PackedVector3Array, low: float, high: float, from_angle: float, span: float, height: float) -> void:
	var count := _segments_for(span)
	for index in range(count):
		var a0 := from_angle + span * float(index) / float(count)
		var a1 := from_angle + span * float(index + 1) / float(count)
		var d0 := Vector2(cos(a0), sin(a0))
		var d1 := Vector2(cos(a1), sin(a1))
		_add_quad(points, d0 * low, d0 * high, d1 * high, d1 * low, height)


func _add_quad(points: PackedVector3Array, a: Vector2, b: Vector2, c: Vector2, d: Vector2, height: float) -> void:
	_add_triangle(points, a, b, c, height)
	_add_triangle(points, a, c, d, height)


func _add_triangle(points: PackedVector3Array, a: Vector2, b: Vector2, c: Vector2, height: float) -> void:
	var la := _clip_local(a)
	var lb := _clip_local(b)
	var lc := _clip_local(c)
	# A triangle squashed onto the wall line has no area: skip it.
	if absf((lb - la).cross(lc - la)) < 0.0001:
		return
	points.append(Vector3(la.x, height, la.y))
	points.append(Vector3(lb.x, height, lb.y))
	points.append(Vector3(lc.x, height, lc.y))


func _clip_local(local: Vector2) -> Vector2:
	if not AreaBounds.is_bounded(clip):
		return local
	var world := local + anchor
	var clamped := AreaBounds.clamp_point(clip, Vector3(world.x, 0.0, world.y))
	return Vector2(clamped.x, clamped.z) - anchor


func _append_inside(result: PackedVector2Array, local: Vector2) -> void:
	if contains_xz(local + anchor):
		result.append(local)


static func _clamp(value: float, low: float, high: float, fallback: float) -> float:
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
