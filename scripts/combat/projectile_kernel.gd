extends RefCounted

# ---------------------------------------------------------------------------
# ProjectileKernel: the ONE shared, pure building block of every FLYING
# projectile path (package 3c, docs/ARCHITECTURE.md "Projectile foundation").
# Preloaded (never a global class), static, no nodes, no autoloads, no state.
#
# USERS (inventory of every real flying projectile path)
#   bullet.gd (via ProjectileAttack3D)   player bullets and pellets, Double
#                                        Blast follow-ups, Dragon Breath shells
#                                        and the Crossfire INSTANT resolution
#                                        (resolve_instant: the same sweep with
#                                        a `reach` long segment)
#   sentinel_revolvers_effect.gd         the pooled Sentinel shots (packed
#                                        arrays, composition: no node, no
#                                        material per shot)
#   spit_projectile.gd / hostile_projectiles.gd
#                                        the Bloated poison spit LOB (pooled
#                                        nodes; solve_lob / lob_point) and its
#                                        earliest-contact judge against the
#                                        world (sweep_sphere_world), Scrap
#                                        Guardian shields and the player's
#                                        capsule (sweep_capsule_toi)
#   scrap_guardians_effect.gd            the shields' relative sweep
#                                        (sweep_sphere_toi)
# Sun Lance, Gravity Core and every melee / hazard path are NOT projectiles
# (rays, fields, sectors) and never use this file.
#
# MOTION vs. REACTION (separate extension points)
#   STRAIGHT   one segment per step (cap_segment / segment_length): player
#              bullets / pellets and the Sentinel shots, unchanged.
#   BALLISTIC  the Bloated's lobbed spit: solve_lob() freezes ONE light arc
#              at launch (horizontal speed, positive launch angle, the gravity
#              that lands the ball centre exactly on the fixed target);
#              lob_point() / lob_velocity() evaluate it. The flying node cuts
#              each step into a few short chords (ProjectileAttack3D motion
#              pieces) and every chord is judged like a straight segment.
#   The sweeps and the reactions below do not care how a segment was made.
# SHAPE SWEEPS (pure maths + one reusable physics query)
#   sweep_sphere_world   earliest WORLD contact of a SPHERE of the real
#                        projectile radius on a segment (cast_motion): a
#                        grazing wall edge counts, unlike a centre ray. A
#                        START overlap is asked separately (sphere_overlaps,
#                        intersect_shape): physics backends differ in how a
#                        cast reports a shape that starts inside a body
#   sweep_sphere_toi     moving point vs. moving sphere (shields)
#   sweep_capsule_toi    moving point vs. moving UPRIGHT capsule (the player's
#                        real CapsuleShape3D, rounded caps included): a ball
#                        dropping onto the head meets the round top, not the
#                        corner of a flat cylinder
# REACTIONS
#   Reactions are the caller's VISITOR (sweep): for every ray contact it
#   answers SKIP (exclude this body and re-cast the same segment), CONTINUE
#   (the caller already excluded it; re-cast from the contact point: a
#   pierce) or STOP (the segment ends here: wall stop, last hit, ricochet,
#   spit stop). Nothing here knows damage, teams or budgets.
#
# BOUNDS
#   sweep() casts at most `max_casts` rays per call and reports how many it
#   cast; EXHAUSTED means the bound ended the loop (each caller keeps its own
#   historical policy: a bullet commits its motion, a Sentinel shot ends).
# ---------------------------------------------------------------------------

# Visitor answers.
const SKIP := 0
const CONTINUE := 1
const STOP := 2
# Sweep outcomes (Vector2i.x of sweep()).
const CLEAR := 0
const STOPPED := 1
const EXHAUSTED := 2
# "No contact" time of impact.
const NO_HIT := -1.0
const EPSILON := 0.000001
# Lob bounds (solve_lob): launch angles, the shortest flat distance, the
# largest derived gravity. Anything outside is an invalid start.
const LOB_MIN_ANGLE := 5.0
const LOB_MAX_ANGLE := 60.0
const LOB_MIN_FLAT := 0.3
const LOB_MAX_GRAVITY := 400.0


static func segment_length(speed: float, step: float, time_left: float, distance_left: float) -> float:
	# Length of one straight step: speed x the share of the step the shot is
	# still alive, capped by the flight distance it has left. Never negative.
	return maxf(0.0, minf(speed * minf(step, time_left), distance_left))


static func cap_segment(from: Vector3, to: Vector3, distance_left: float) -> Vector3:
	# `to` unchanged while the segment fits into the remaining flight
	# distance (bit-exact for uncapped shots), else shortened to it.
	if not is_finite(distance_left):
		return to
	var span := to - from
	var length := span.length()
	if length <= distance_left or length <= EPSILON:
		return to
	return from + span * (maxf(distance_left, 0.0) / length)


static func make_ray(mask: int) -> PhysicsRayQueryParameters3D:
	# One reusable ray query of a projectile: bodies only, hit_from_inside (a
	# shot fired from inside a collider still detects it).
	var query := PhysicsRayQueryParameters3D.new()
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.collision_mask = mask
	query.hit_from_inside = true
	return query


static func sweep(space: PhysicsDirectSpaceState3D, query: PhysicsRayQueryParameters3D, from: Vector3, to: Vector3,
		exclude: Array[RID], max_casts: int, visitor: Callable) -> Vector2i:
	# Casts the segment from -> to, at most max_casts rays. Returns
	# Vector2i(outcome, casts). SKIP appends the contact's RID to `exclude`
	# (the caller's own list, persistent if the caller keeps it) and re-casts
	# the same remaining segment; CONTINUE re-casts from the contact point;
	# STOP ends the sweep.
	var casts := 0
	if space == null or query == null:
		return Vector2i(CLEAR, 0)
	var start := from
	while casts < maxi(max_casts, 0):
		casts += 1
		query.from = start
		query.to = to
		query.exclude = exclude
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			return Vector2i(CLEAR, casts)
		var answer := int(visitor.call(hit))
		if answer == STOP:
			return Vector2i(STOPPED, casts)
		if answer == CONTINUE:
			start = hit.get("position", start)
			continue
		exclude.append(hit.get("rid", RID()))
	return Vector2i(EXHAUSTED, casts)


static func fraction_along(from: Vector3, to: Vector3, point: Vector3) -> float:
	# Segment parameter t (0..1) of a point ON the segment (ray contacts).
	var span := to - from
	var length_squared := span.length_squared()
	if length_squared <= EPSILON:
		return 0.0
	return clampf((point - from).dot(span) / length_squared, 0.0, 1.0)


static func sweep_sphere_toi(p0: Vector3, p1: Vector3, c0: Vector3, c1: Vector3, radius: float) -> float:
	# Earliest t in [0, 1] at which a point moving p0 -> p1 comes within
	# `radius` of a centre moving c0 -> c1 over the SAME interval (relative
	# sweep: neither a fast shot nor a moving shield can tunnel). NO_HIT when
	# they never touch inside the interval. Starting inside counts as t = 0.
	var start := p0 - c0
	var motion := (p1 - p0) - (c1 - c0)
	return _first_contact(start, motion, radius)


static func sweep_capsule_toi(p0: Vector3, p1: Vector3, base0: Vector3, base1: Vector3, axis_low: float,
		axis_high: float, radius: float) -> float:
	# Earliest t in [0, 1] at which a point moving p0 -> p1 comes within
	# `radius` of an UPRIGHT capsule axis whose base (feet) moves base0 ->
	# base1 over the same interval. The axis is the vertical segment from
	# base + axis_low to base + axis_high (the inner segment of a Godot
	# CapsuleShape3D: centre +- (height / 2 - capsule radius)); `radius` is the
	# capsule radius plus the projectile radius. The swept region is the union
	# of a cylinder band and the two cap spheres, so the ROUNDED top really is
	# round. Starting inside counts as t = 0; NO_HIT when nothing touches.
	if not (radius > 0.0) or axis_high < axis_low:
		return NO_HIT
	var start := p0 - base0
	var motion := (p1 - p0) - (base1 - base0)
	if not start.is_finite() or not motion.is_finite():
		return NO_HIT
	var best := NO_HIT
	# Cylinder band: flat distance <= radius AND axis_low <= y <= axis_high.
	var flat := _flat_interval(start, motion, radius)
	if flat.x >= 0.0:
		var band := _band_interval(start.y, motion.y, axis_low, axis_high)
		if band.x >= 0.0:
			var enter := maxf(flat.x, band.x)
			if enter <= minf(flat.y, band.y):
				best = enter
	# The two rounded caps.
	var low := _first_contact(start - Vector3(0.0, axis_low, 0.0), motion, radius)
	if earlier(low, best):
		best = low
	var high := _first_contact(start - Vector3(0.0, axis_high, 0.0), motion, radius)
	if earlier(high, best):
		best = high
	return best


static func _flat_interval(start: Vector3, motion: Vector3, radius: float) -> Vector2:
	# The [enter, exit] part of [0, 1] where the flat (XZ) distance <= radius;
	# (-1, -1) when never.
	var a := motion.x * motion.x + motion.z * motion.z
	var b := start.x * motion.x + start.z * motion.z
	var c := start.x * start.x + start.z * start.z - radius * radius
	if a <= EPSILON:
		return Vector2(0.0, 1.0) if c <= 0.0 else Vector2(-1.0, -1.0)
	var discriminant := b * b - a * c
	if discriminant < 0.0:
		return Vector2(-1.0, -1.0)
	var root := sqrt(discriminant)
	var enter := (-b - root) / a
	var leave := (-b + root) / a
	if leave < 0.0 or enter > 1.0:
		return Vector2(-1.0, -1.0)
	return Vector2(maxf(enter, 0.0), minf(leave, 1.0))


static func _band_interval(y: float, dy: float, low: float, high: float) -> Vector2:
	# The [enter, exit] part of [0, 1] where low <= y + dy t <= high.
	if absf(dy) <= EPSILON:
		return Vector2(0.0, 1.0) if y >= low and y <= high else Vector2(-1.0, -1.0)
	var ta := (low - y) / dy
	var tb := (high - y) / dy
	var enter := minf(ta, tb)
	var leave := maxf(ta, tb)
	if leave < 0.0 or enter > 1.0:
		return Vector2(-1.0, -1.0)
	return Vector2(maxf(enter, 0.0), minf(leave, 1.0))


# ------------------------------------------------------- world sphere sweep --

static func make_sphere_query(mask: int, radius: float) -> PhysicsShapeQueryParameters3D:
	# ONE reusable sphere query (bodies only, no margin). Its SphereShape3D is
	# created here once; sweep_sphere_world only resizes it when a different
	# radius is asked for (all current users share one radius).
	var shape := SphereShape3D.new()
	shape.radius = maxf(radius, 0.01)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.collision_mask = mask
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.margin = 0.0
	return query


static func _fit_sphere(query: PhysicsShapeQueryParameters3D, radius: float) -> void:
	var shape := query.shape as SphereShape3D
	if shape != null and not is_equal_approx(shape.radius, radius):
		shape.radius = maxf(radius, 0.01)
		query.shape = shape


static func sweep_sphere_world(space: PhysicsDirectSpaceState3D, query: PhysicsShapeQueryParameters3D, radius: float,
		from: Vector3, to: Vector3) -> float:
	# Earliest t in [0, 1] at which a sphere of `radius` moving from -> to
	# touches a body of the query's mask (cast_motion: the safe fraction, so the
	# ball centre at that t is just in contact). NO_HIT when clear. One cast.
	if space == null or query == null or not from.is_finite() or not to.is_finite():
		return NO_HIT
	_fit_sphere(query, radius)
	query.transform = Transform3D(Basis.IDENTITY, from)
	query.motion = to - from
	var result := space.cast_motion(query)
	if result.size() < 2:
		return NO_HIT
	var safe := float(result[0])
	var unsafe := float(result[1])
	if safe >= 1.0 and unsafe >= 1.0:
		return NO_HIT
	return clampf(safe, 0.0, 1.0)


static func sphere_overlaps(space: PhysicsDirectSpaceState3D, query: PhysicsShapeQueryParameters3D, radius: float,
		center: Vector3) -> bool:
	# true when a sphere of `radius` at `center` already overlaps a body of the
	# query's mask (start overlap: a launch from inside a wall). One query.
	if space == null or query == null or not center.is_finite():
		return false
	_fit_sphere(query, radius)
	query.transform = Transform3D(Basis.IDENTITY, center)
	query.motion = Vector3.ZERO
	return not space.intersect_shape(query, 1).is_empty()


# ------------------------------------------------------------------- lob --

static func solve_lob(start: Vector3, target: Vector3, horizontal_speed: float, angle_degrees: float,
		max_time: float, max_flat: float) -> Dictionary:
	# Freezes ONE light ballistic arc from `start` to `target` (the landing
	# point of the ball CENTRE, i.e. the ground point lifted by the ball's
	# radius):
	#   time     = flat distance / horizontal_speed
	#   rise     = horizontal_speed x tan(angle)   (the positive start vy)
	#   gravity  = 2 (start.y - target.y + rise x time) / time^2
	# so lob_point(time) == target exactly. {} = an invalid start: non-finite
	# input, speed <= 0, angle outside LOB_MIN_ANGLE..LOB_MAX_ANGLE, flat
	# distance below LOB_MIN_FLAT or above max_flat, time above max_time, no
	# descent at the landing, gravity outside (0, LOB_MAX_GRAVITY].
	if not start.is_finite() or not target.is_finite() or not is_finite(horizontal_speed) \
			or not is_finite(angle_degrees) or is_nan(max_time) or is_nan(max_flat):
		return {}
	if horizontal_speed <= 0.0 or angle_degrees < LOB_MIN_ANGLE or angle_degrees > LOB_MAX_ANGLE:
		return {}
	var flat := Vector3(target.x - start.x, 0.0, target.z - start.z)
	var distance := flat.length()
	if distance < LOB_MIN_FLAT or distance > max_flat:
		return {}
	var time := distance / horizontal_speed
	if not (time > 0.0) or time > max_time:
		return {}
	var rise := horizontal_speed * tan(deg_to_rad(angle_degrees))
	var gravity := 2.0 * (start.y - target.y + rise * time) / (time * time)
	if not is_finite(gravity) or gravity <= EPSILON or gravity > LOB_MAX_GRAVITY:
		return {}
	var landing_vy := rise - gravity * time
	if not (landing_vy < 0.0):
		return {}
	return {"origin": start, "target": target, "heading": flat / distance, "speed": horizontal_speed, "rise": rise,
		"gravity": gravity, "time": time, "distance": distance, "apex_time": rise / gravity,
		"apex_height": start.y + rise * rise / (2.0 * gravity), "landing_vy": landing_vy}


static func lob_point(origin: Vector3, heading: Vector3, speed: float, rise: float, gravity: float, t: float) -> Vector3:
	# The ball centre t seconds after launch on a frozen lob.
	return origin + heading * (speed * t) + Vector3.UP * (rise * t - 0.5 * gravity * t * t)


static func lob_velocity(heading: Vector3, speed: float, rise: float, gravity: float, t: float) -> Vector3:
	return heading * speed + Vector3.UP * (rise - gravity * t)


static func _first_contact(start: Vector3, motion: Vector3, radius: float) -> float:
	if not (radius > 0.0) or not start.is_finite() or not motion.is_finite():
		return NO_HIT
	var c := start.length_squared() - radius * radius
	if c <= 0.0:
		return 0.0
	var a := motion.length_squared()
	if a <= EPSILON:
		return NO_HIT
	var b := start.dot(motion)
	if b >= 0.0:
		# Moving apart (or tangentially): no new contact.
		return NO_HIT
	var discriminant := b * b - a * c
	if discriminant < 0.0:
		return NO_HIT
	var t := (-b - sqrt(discriminant)) / a
	if t < 0.0 or t > 1.0:
		return NO_HIT
	return t


static func lerp_point(from: Vector3, to: Vector3, t: float) -> Vector3:
	return from + (to - from) * clampf(t, 0.0, 1.0)


static func earlier(a: float, b: float) -> bool:
	# true when contact a (a time of impact or NO_HIT) happens strictly
	# before contact b. NO_HIT is never earlier than anything.
	if a < 0.0:
		return false
	if b < 0.0:
		return true
	return a < b


# ------------------------------------------------- physical sprite scale --
# SHARED GEOMETRY CONTRACT (package 3c): a sprite that DRAWS a physical body
# (a Scrap Guardian shield, a flying spit glob) is sized from the SAME radius
# the physics uses. The texture's LARGER dimension (its whole drawn
# silhouette INCLUDING the one-pixel dark contour; these textures carry no
# padding beyond that contour) spans exactly the diameter 2 x radius:
#   pixel_size = 2 radius / max(width, height)
# Editing a gameplay radius therefore resizes the picture with it. Decorative
# companions (trail, shadow, sparks) use the body's pixel size (or a fixed
# fraction of it). Pixel art stays nearest-filtered; only the node's
# pixel_size changes (no new texture / material).

static func physical_pixel_size(texture_size: Vector2, radius: float) -> float:
	var texels := maxf(texture_size.x, texture_size.y)
	if texels <= 0.0 or not is_finite(radius) or radius <= 0.0:
		return 0.0
	return 2.0 * radius / texels


static func drawn_extent(texture_size: Vector2, pixel_size: float) -> float:
	# The drawn size (m) of the larger texture dimension at this pixel size.
	return maxf(texture_size.x, texture_size.y) * pixel_size
