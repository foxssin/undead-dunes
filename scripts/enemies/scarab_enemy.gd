extends "res://scripts/enemies/enemy.gd"

# Cistern-trial exclusive ground chaser. A bounded lateral weave changes
# approach lanes without speed bursts, invulnerability or hidden damage rules.
# Contact, fractional damage, bleed, knockback, XP and deaths remain shared.
#
# BODY (crowd optimization)
# The Scarab is spawned by the hundreds, so its nine box parts (two shell
# halves, a head and six legs) are ONE cached ArrayMesh per (radius, height)
# (SharedGeometry.merged_boxes): the exact BoxMesh data of every part, offset
# to the same positions as before, in a single MeshInstance3D named
# "ScarabBody". It uses the Scarab's private hit_material (white hit flash,
# bleed flash), turns with the movement (_after_move) and is the death-squash
# target (visual_root), exactly like the former parent node of the parts.
# One render instance and one transform update instead of nine. If the merge
# is ever unavailable the original nine-part body is built instead.
#
# TERRAIN STEERING (enemy.gd): the inherited KIND_PURSUIT. The weave keeps
# running in open space; a scenery stall is judged against the PLAYER
# direction (sliding along a wall while weaving is progress, not a stall), and
# only an active detour replaces the weave's direction, at the same speed,
# until the way is clear again. The weave clock never stops.
#
# CISTERN FLANKER ROLE (charge tracking, docs/ARCHITECTURE.md "Charge tracking",
# Cistern Scarab flanker). OPT-IN through the explicit Cistern spawn context only: the
# CisternChallenge passes its run-owned FlankHeading through the SpawnDirector
# "setup" hook (configure_cistern_role, BEFORE add_child) for every Scarab of
# its waves and its post-clear pressure. Every other Scarab (surface, debug,
# fixture, bare) never binds it and keeps the exact 4.8 m/s weave chase above.
#   SPEED     movement_speed = FlankRole.approach_speed (5.6 m/s, after the
#             definition's 4.8 was applied); run / field slows still multiply
#             it through pursuit_speed(). The bite lunge is untouched.
#   ROUTE     towards a waypoint around the player relative to the SHARED
#             smoothed movement heading (FlankHeading ROUTE): sideways on a
#             STABLE side outside bite range, then the rear point, then
#             directly into bite range from the rear sector. The existing
#             weave is kept subtle (FlankRole.weave_strength) on top.
#   SIDE      SIDE COORDINATION (FlankHeading header): in _ready
#             (placed by the director, so the real bearing is known) the body
#             registers ONCE with the shared context: already beside / behind
#             the player within 8 m it keeps the side it stands on; otherwise
#             it takes the less loaded side on a clear imbalance (>= 2 bodies
#             of actual occupants + incoming reservations), else the stable
#             +1 / -1 alternation (no RNG). Each LIVE uncommitted step reads
#             its coordinated side O(1) (side_of); the context's ONE pass per
#             Cistern frame may move a FRONT approach to the other side
#             (>= 1 active s hold, every 0.5 active s at most). A committed
#             bite never reads it (frozen route). Additionally, as before, the
#             body re-decides itself only after the heading really turned
#             (>= side_flip_heading_degrees since the decision) and it stands
#             on the other side (reported through override_side): no flip on
#             jitter or every frame. Death and tree exit release the
#             registration at once.
#   BLOCKED   genuine failed intended progress (actual displacement along the
#             route direction below blocked_progress_ratio of the intended
#             step, while LIVE and not knocked back, shoved or pulled) for
#             blocked_fallback_seconds switches to DIRECT closing for
#             fallback_hold_seconds (reachable frontline, never an endless
#             orbit). Paused / frozen / committed steps are never measured.
#   ATTACK    while the melee attack is committed (windup, lunge, recovery)
#             the route is FROZEN: no side, timer or waypoint update (the
#             committed attack owns the motion: frozen aim + the approved
#             early lunge tracking; one accepted hit per attack).
# No invulnerability, damage modifier, teleport or collision bypass.
const FlankRoleScript := preload("res://scripts/definitions/flank_role.gd")
const FlankHeading := preload("res://scripts/enemies/ai/flank_heading.gd")
const WEAVE_RATE := 5.0
const WEAVE_STRENGTH := 1.1
var weave_time := 0.0
var scarab_body: Node3D
# True when scarab_body is the single merged MeshInstance3D (diagnostics).
var merged_body := false
# CISTERN FLANKER ROLE state (null / unused for every unbound Scarab).
var flank_context: FlankHeading = null
var flank_role: Resource = null
var flank_side: float = 1.0
var flank_side_age: float = 0.0
var flank_side_heading := Vector3.FORWARD
var flank_mode: int = -1
var flank_blocked_time: float = 0.0
var flank_fallback_left: float = 0.0
var _flank_direction := Vector3.ZERO
var _flank_from := Vector3.INF
# SIDE COORDINATION registration (0 = not registered / released).
var flank_serial: int = 0
# Diagnostics (tests, inspector; gameplay never reads them).
var flank_coordinated_switches: int = 0
var flank_side_flips: int = 0
var flank_fallbacks: int = 0
var flank_rear_closes: int = 0
var flank_frozen_steps: int = 0
var flank_steps: int = 0


func configure_cistern_role(context: RefCounted) -> bool:
	# The Cistern spawn context (see CISTERN FLANKER ROLE), BEFORE add_child.
	# Needs this definition's FlankRole module; refused inside the tree.
	if is_inside_tree() or flank_context != null or context == null or not (context is FlankHeading):
		return false
	var source: Resource = definition.get(&"flank_role") if definition != null else null
	if source == null or source.get_script() != FlankRoleScript:
		return false
	flank_role = source.call(&"sanitized")
	flank_context = context as FlankHeading
	# The side is chosen in _ready (_claim_flank_side), once the director has
	# placed the body: before add_child its real bearing is unknown.
	flank_side_heading = flank_context.heading
	return true


func is_cistern_flanker() -> bool:
	return flank_context != null and flank_role != null


func _ready() -> void:
	super()
	# Reproducible per-spawn phase prevents an entire swarm moving in lockstep.
	var rng := RandomNumberGenerator.new()
	if behavior_seed != 0:
		rng.seed = behavior_seed
	else:
		rng.randomize()
	weave_time = rng.randf_range(0.0, TAU / WEAVE_RATE)
	if is_cistern_flanker():
		# SPEED: the role's authored approach speed (same hard bound as every
		# pursuit speed); slows still apply through pursuit_factor().
		movement_speed = clampf(float(flank_role.get(&"approach_speed")), 0.0, MAX_PURSUIT_SPEED)
		_claim_flank_side()


func _claim_flank_side() -> void:
	# SIDE (see the header): ONE registration with the real spawn position.
	if flank_serial != 0 or not is_cistern_flanker():
		return
	var hero_at := player.global_position if is_instance_valid(player) and player.is_inside_tree() else Vector3.INF
	var claim := flank_context.register(self, global_position, hero_at)
	flank_serial = int(claim.get("serial", 0))
	flank_side = float(claim.get("side", flank_side))
	flank_side_heading = flank_context.heading


func _release_flank_side() -> void:
	# Death / tree exit: the shared loads forget this body at once.
	if flank_serial != 0 and flank_context != null:
		flank_context.release(flank_serial)
	flank_serial = 0


func flank_sample() -> Array:
	# SIDE COORDINATION report, read by the context's ONE pass per frame:
	# [real position, committed to a bite]. Empty (= prune) once the body is
	# dead, queued for deletion, out of the tree or no longer bound.
	if is_dead or not is_inside_tree() or is_queued_for_deletion() or not is_cistern_flanker():
		return []
	return [global_position, melee_phase != null and melee_phase.is_committed()]


func _on_death() -> void:
	super()
	_release_flank_side()


func _exit_tree() -> void:
	super()
	_release_flank_side()


func _behavior_velocity(delta: float, to_player: Vector3) -> Vector3:
	weave_time = fmod(weave_time + delta, TAU / WEAVE_RATE)
	if is_cistern_flanker():
		return _flank_velocity(delta, to_player)
	var forward := to_player.normalized()
	var side := Vector3(-forward.z, 0.0, forward.x)
	# Ordinary chase: the weave SHAPE is normalized first, then scaled by the
	# pursuit speed (enemy.gd OBELISK ZONE PURSUIT), so the zigzag is unchanged.
	return (forward + side * sin(weave_time * WEAVE_RATE) * WEAVE_STRENGTH).normalized() * pursuit_speed()


func _flank_velocity(delta: float, to_player: Vector3) -> Vector3:
	# CISTERN FLANKER ROLE: one cheap route decision per LIVE step.
	_flank_from = Vector3.INF
	if melee_phase != null and melee_phase.is_committed():
		# ATTACK: frozen route (the committed attack's own motion applies).
		flank_frozen_steps += 1
		return to_player.normalized() * pursuit_speed()
	flank_steps += 1
	var heading := flank_context.heading
	# SIDE COORDINATION: the shared decision, read O(1) (never a scan).
	if flank_serial != 0:
		var coordinated := flank_context.side_of(flank_serial, flank_side)
		if coordinated != flank_side:
			flank_side = coordinated
			flank_coordinated_switches += 1
			# The heading-turn rule restarts its own hold from this decision.
			flank_side_age = 0.0
			flank_side_heading = heading
	_update_flank_side(delta, heading)
	var hero := player.global_position
	var route := FlankHeading.route_target(hero, global_position, heading, flank_side, flank_role)
	flank_mode = int(route["mode"])
	var direction: Vector3
	if flank_fallback_left > 0.0:
		flank_fallback_left = maxf(0.0, flank_fallback_left - delta)
		flank_mode = FlankHeading.MODE_DIRECT
		direction = FlankHeading.flat_unit(to_player, to_player)
	elif flank_mode == FlankHeading.MODE_REAR_CLOSE:
		flank_rear_closes += 1
		direction = FlankHeading.flat_unit(to_player, to_player)
	else:
		var target: Vector3 = route["target"]
		direction = FlankHeading.flat_unit(target - global_position, to_player)
	var lateral := Vector3(-direction.z, 0.0, direction.x)
	var weave := float(flank_role.get(&"weave_strength"))
	var moving := (direction + lateral * sin(weave_time * WEAVE_RATE) * weave).normalized()
	# BLOCKED is measured only for the route's own (non-direct) steps.
	if flank_mode == FlankHeading.MODE_LATERAL or flank_mode == FlankHeading.MODE_REAR_POINT:
		_flank_direction = direction
		_flank_from = global_position
	return moving * pursuit_speed()


func _update_flank_side(delta: float, heading: Vector3) -> void:
	# SIDE (see the header): never on jitter, never before the hold.
	flank_side_age += delta
	if flank_side_age < float(flank_role.get(&"side_hold_seconds")):
		return
	var turned := absf(FlankHeading.signed_angle(flank_side_heading, heading))
	if turned < deg_to_rad(float(flank_role.get(&"side_flip_heading_degrees"))):
		return
	var bearing := FlankHeading.bearing_of(player.global_position, global_position, heading)
	if absf(bearing) < PI - deg_to_rad(30.0) and signf(bearing) != 0.0 and signf(bearing) != flank_side:
		flank_side = signf(bearing)
		flank_side_flips += 1
		# The shared registry follows this deliberate re-decision (loads, hold).
		if flank_serial != 0:
			flank_context.override_side(flank_serial, flank_side)
	# A decision was made for this heading either way.
	flank_side_age = 0.0
	flank_side_heading = heading


func _measure_flank_progress(delta: float) -> void:
	# BLOCKED (see the header): after move_and_slide, for a measured step only.
	if _flank_from == Vector3.INF or not _flank_from.is_finite() or delta <= 0.0:
		return
	var from := _flank_from
	_flank_from = Vector3.INF
	if knockback_velocity.length_squared() > 0.25 or charge_shove_remaining() > 0.0:
		return
	var intended := pursuit_speed() * delta
	if intended <= 0.0001:
		return
	var moved := (global_position - from)
	var progress := Vector3(moved.x, 0.0, moved.z).dot(_flank_direction)
	if progress < intended * float(flank_role.get(&"blocked_progress_ratio")):
		flank_blocked_time += delta
	else:
		flank_blocked_time = maxf(0.0, flank_blocked_time - delta)
	if flank_blocked_time >= float(flank_role.get(&"blocked_fallback_seconds")):
		flank_blocked_time = 0.0
		flank_fallback_left = float(flank_role.get(&"fallback_hold_seconds"))
		flank_fallbacks += 1


func flank_snapshot() -> Dictionary:
	# Diagnostics (tests, inspector; a new dictionary per call).
	return {"bound": is_cistern_flanker(), "side": flank_side, "mode": flank_mode, "side_flips": flank_side_flips,
		"fallbacks": flank_fallbacks, "fallback_left": flank_fallback_left, "blocked_time": flank_blocked_time,
		"rear_closes": flank_rear_closes, "frozen_steps": flank_frozen_steps, "steps": flank_steps,
		"speed": movement_speed, "serial": flank_serial, "coordinated_switches": flank_coordinated_switches}

static func body_layout(radius: float, height: float) -> Array:
	# [label, size, position] of every body box, in the original build order.
	# Low polygon shell plates and square legs read distinctly from capsules.
	var parts: Array = [
		["ShellLeft", Vector3(radius * 0.8, height * 0.65, radius * 1.65), Vector3(-radius * 0.43, height * 0.5, 0.0)],
		["ShellRight", Vector3(radius * 0.8, height * 0.65, radius * 1.65), Vector3(radius * 0.43, height * 0.5, 0.0)],
		["Head", Vector3(radius * 0.9, height * 0.4, radius * 0.6), Vector3(0.0, height * 0.4, -radius)],
	]
	for side in [-1.0, 1.0]:
		for index in range(3):
			parts.append(["Leg", Vector3(radius * 0.9, 0.12, 0.14), Vector3(side * radius, 0.16, (index - 1) * radius * 0.6)])
	return parts

func _build_body_visual(radius: float, height: float, _color: Color) -> void:
	mesh.hide()
	var layout := body_layout(radius, height)
	var boxes: Array = []
	for part in layout:
		boxes.append([part[1], part[2]])
	var merged := SharedGeometry.merged_boxes(boxes)
	if merged != null:
		var body := MeshInstance3D.new()
		body.name = "ScarabBody"
		body.mesh = merged
		body.material_override = hit_material
		body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(body)
		scarab_body = body
		merged_body = true
	else:
		# Fallback: the original parent node with nine separate parts.
		scarab_body = Node3D.new()
		scarab_body.name = "ScarabBody"
		add_child(scarab_body)
		for part in layout:
			_part(part[0], part[1], part[2])
	visual_root = scarab_body

func _bind_custom_visual(root: Node3D, _radius: float, _height: float) -> void:
	# ACTOR PRESENTATION: the custom visual is the body the weave turns.
	scarab_body = root


func _custom_visual_faces_itself() -> bool:
	return true

func _part(label: String, size: Vector3, point: Vector3) -> void:
	var part := MeshInstance3D.new()
	part.name = label
	part.mesh = SharedGeometry.box(size)
	part.material_override = hit_material
	part.position = point
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scarab_body.add_child(part)

func _after_move(delta: float) -> void:
	if is_cistern_flanker():
		_measure_flank_progress(delta)
	if scarab_body != null and velocity.length_squared() > 0.01:
		scarab_body.rotation.y = atan2(-velocity.x, -velocity.z)
