extends "res://scripts/enemies/enemy.gd"

# Cistern-trial exclusive ground chaser. A bounded lateral weave changes
# approach lanes without invulnerability or hidden damage rules (the only
# speed bursts are the Cistern FLANK BURSTS below). Contact, fractional damage,
# bleed, knockback, XP and deaths remain shared.
#
# SPEED: the definition's 6.5 m/s (surface, debug, fixture, bare) or the
# Cistern role's 7.2 m/s. The Scarab's own pursuit cap is
# FlankRole.HARD_MAX_SPEED (7.2 m/s, _max_pursuit_speed); every other chaser
# keeps Enemy.MAX_PURSUIT_SPEED (6 m/s).
#
# SKITTER WEAVE: the lateral weave runs at WEAVE_RATE (7 rad/s, formerly 5)
# and its clock is advanced at a smoothly varying tempo (1 +- SKITTER_DEPTH,
# a slow per-spawn sine at SKITTER_RATE), so zigzags come quicker and
# irregular. The velocity SHAPE is the same continuous normalized
# (forward + side * sin(weave_time * WEAVE_RATE) * strength), so the heading
# never snaps (at most ~11 deg per 60 Hz step; no jitter) and its length is
# exactly the pursuit speed (no hidden speed-up); the moving body is still
# resolved by move_and_slide, so walls stop it as before.
#
# CRAWL CADENCE (presentation only): the eight painted crawl poses and the
# fallback mesh's two tripod poses use the same clock. A frame flips by distance
# travelled (CRAWL_FLIPS_PER_METER of real planar velocity, at most
# CRAWL_MAX_FLIPS_PER_SECOND and at most one flip per physics step), so a
# faster Scarab scuttles visibly quicker (6.5 m/s ~14 flips/s, 7.2 m/s ~16,
# a burst ~18). Below CRAWL_MIN_SPEED for CRAWL_SETTLE_SECONDS it returns to
# idle sequence. Death clears the gait immediately. The sheet consumes
# physics poses directly, without one render callback per crowd member.
# The mesh fallback only animates if the cache shares all three meshes.
#
# MESH FALLBACK (crowd optimization)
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
# MOTION GUARD (Scarab physics only; the enemy.gd _move_body hook, which is
# one plain move_and_slide for every other actor). Two bounds on what ONE
# physics step of the native solver may do with a Scarab. Speeds, weave,
# routes, bursts, slows, terrain steering, the bite lunge and every impulse
# (knockback, body / charge shoves, Ultimate pulls) are requested exactly as
# before; nothing is resized, teleported or excluded from collision.
#   CORRECTION  move_and_slide also depenetrates (Jolt motion recovery). In
#               a dense crowd neighbours end a step overlapping, and the
#               next step's recovery used to push a body out in ONE jump:
#               measured 0.52 m in a 60 Hz step that asked for 0.12 m
#               (velocity 7.2 m/s; get_position_delta() equal to the
#               jump), 3390 steps over the burst pace for 240 bound Scarabs
#               in 4 s (0.40 m / 141 steps before the speed change). The
#               PLANAR displacement of a resolved step is now at most its
#               requested length (|velocity| x delta, impulses included) +
#               CORRECTION_SPEED x delta. A longer solver result is
#               shortened along the solver's OWN displacement (same
#               direction, never lengthened, height untouched), so an
#               overlap is resolved by both bodies over a few steps instead
#               of as a jump. Requested motion is never trimmed. Arithmetic
#               on positions the step already has: no physics query.
#   CONTACT     a Scarab that already touched a wall or body on its previous
#               move (is_on_wall(), cached by the solver) and asks for a
#               PURELY VOLUNTARY step longer than CONTACT_MOVE_LIMIT resolves
#               it as CONTACT_SUBSTEPS native moves of the same total
#               (velocity / n, n times, then the resolved velocity x n):
#               the 60 Hz move length. Measured at 30 Hz, pressing a real
#               wall with one long move intruded ~0.32 x the move (7.0 /
#               7.8 cm for 0.217 / 0.24 m moves) while the 60 Hz moves
#               (<= 0.138 m) stayed clear. Only tick rates below ~55 Hz
#               qualify: at the shipped 60 Hz no Scarab step does (a burst
#               asks 8.28 / 60 = 0.138 m), so a crowd keeps ONE motion query
#               per resolved step; open floor (no contact) and impulse steps
#               always take one move (their slide contacts feed knockback
#               transfer / Heavy Impact unchanged).
#
# CISTERN FLANKER ROLE (charge tracking, docs/ARCHITECTURE.md "Charge tracking",
# Cistern Scarab flanker). OPT-IN through the explicit Cistern spawn context only: the
# CisternChallenge passes its run-owned FlankHeading through the SpawnDirector
# "setup" hook (configure_cistern_role, BEFORE add_child) for every Scarab of
# its waves and its post-clear pressure. Every other Scarab (surface, debug,
# fixture, bare) never binds it and keeps the exact 6.5 m/s weave chase above.
#   SPEED     movement_speed = FlankRole.approach_speed (7.2 m/s, after the
#             definition's 6.5 was applied); run / field slows still multiply
#             it through pursuit_speed(). The bite lunge is untouched.
#   BURSTS    FLANK BURSTS (FlankRole burst_*): only on a LIVE uncommitted
#             step whose route really flanks (MODE_LATERAL / MODE_REAR_POINT,
#             no direct fallback) the velocity is pursuit_speed() x
#             burst_multiplier (1.15) for burst_seconds (0.32 active s; at
#             60 Hz 20 steps), then burst_recovery_seconds (2.2 active s) of
#             recovery start when the burst ends. The first burst waits a
#             per-actor stagger of 50..100 % of the recovery, derived from the
#             registration serial (golden-ratio spread, no RNG). Leaving the
#             flank modes (rear close, direct fallback) or committing to a bite
#             cuts a running burst at once (recovery restarts); committed
#             steps never advance the clocks (frozen route) and are never
#             boosted, and the windup is never shortened (the melee clock is
#             untouched). Slows multiply the burst; pause / modal / travel
#             never ask this hook, so nothing ages. BLOCKED measures against
#             the boosted step.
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
const WEAVE_RATE := 7.0
const WEAVE_STRENGTH := 1.1
# SKITTER WEAVE tempo (see the header): the weave clock runs at
# 1 +- SKITTER_DEPTH of real time, varying at SKITTER_RATE rad/s.
const SKITTER_RATE := 1.7
const SKITTER_DEPTH := 0.45
# CRAWL CADENCE (see the header).
const CRAWL_FRAMES := 3
const CRAWL_FLIPS_PER_METER := 2.2
const CRAWL_MAX_FLIPS_PER_SECOND := 20.0
const CRAWL_MIN_SPEED := 0.3
const CRAWL_SETTLE_SECONDS := 0.12
# Fractions of the body radius / metres of the swinging tripod.
const CRAWL_STRIDE := 0.16
const CRAWL_LIFT := 0.04
# Golden-ratio spread of the per-actor first FLANK BURST (no RNG).
const BURST_STAGGER_STEP := 0.6180339887
# MOTION GUARD (see the header): unrequested planar correction per second,
# the longest single native move while in contact, and its split.
const CORRECTION_SPEED := 3.0
const CONTACT_MOVE_LIMIT := 0.15
const CONTACT_SUBSTEPS := 2
var weave_time := 0.0
var skitter_time := 0.0
var scarab_body: Node3D
# True when scarab_body is the single merged MeshInstance3D (diagnostics).
var merged_body := false
# The sheet shares one texture. Only the fallback keeps a mesh table.
var _crawl_meshes: Array[Mesh] = []
# Frame 0 is rest, 1..8 the sheet gait or 1..2 the mesh tripods.
var crawl_frame: int = 0
var _idle_pose := 0.0
var _crawl_clock: float = 0.0
var _crawl_still: float = 0.0
# Diagnostics (tests, inspector; gameplay never reads them).
var crawl_flips: int = 0
var crawl_resets: int = 0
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
# FLANK BURST state (see BURSTS): seconds left of the running burst (0 =
# none), recovery / stagger seconds before the next may start, and the
# factor applied on the LAST role step (1.0 outside a burst).
var flank_burst_left: float = 0.0
var flank_burst_wait: float = 0.0
var flank_burst_factor: float = 1.0
# Diagnostics (tests, inspector; gameplay never reads them).
var flank_bursts: int = 0
var flank_burst_steps: int = 0
var flank_burst_cuts: int = 0
# MOTION GUARD diagnostics (tests, inspector; gameplay never reads them):
# shortened steps, the largest metres removed, split contact steps.
var motion_trims: int = 0
var motion_trimmed_max: float = 0.0
var motion_substeps: int = 0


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
	if _heavy_motion != null:
		_heavy_motion.set_process(false)
	# Reproducible per-spawn phase prevents an entire swarm moving in lockstep.
	var rng := RandomNumberGenerator.new()
	if behavior_seed != 0:
		rng.seed = behavior_seed
	else:
		rng.randomize()
	weave_time = rng.randf_range(0.0, TAU / WEAVE_RATE)
	skitter_time = rng.randf_range(0.0, TAU / SKITTER_RATE)
	if is_cistern_flanker():
		# SPEED: the role's authored approach speed (the Scarab's hard pursuit
		# bound); slows still apply through pursuit_factor().
		movement_speed = clampf(float(flank_role.get(&"approach_speed")), 0.0, _max_pursuit_speed())
		_claim_flank_side()


func _max_pursuit_speed() -> float:
	# SPEED (see the header): the Scarab alone may exceed Enemy.MAX_PURSUIT_SPEED.
	return FlankRoleScript.HARD_MAX_SPEED


func _claim_flank_side() -> void:
	# SIDE (see the header): ONE registration with the real spawn position.
	if flank_serial != 0 or not is_cistern_flanker():
		return
	var hero_at := player.global_position if is_instance_valid(player) and player.is_inside_tree() else Vector3.INF
	var claim := flank_context.register(self, global_position, hero_at)
	flank_serial = int(claim.get("serial", 0))
	flank_side = float(claim.get("side", flank_side))
	flank_side_heading = flank_context.heading
	# BURSTS: the deterministic per-actor first wait (50..100 % of a recovery).
	flank_burst_wait = flank_burst_stagger(flank_serial, float(flank_role.get(&"burst_recovery_seconds")))


static func flank_burst_stagger(serial: int, recovery: float) -> float:
	# BURSTS: golden-ratio spread of consecutive serials over [0.5, 1.0) x recovery.
	return recovery * (0.5 + 0.5 * fposmod(float(maxi(serial, 0)) * BURST_STAGGER_STEP, 1.0))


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
	# Clear the gait before the collapse or fallback death squash.
	reset_crawl()


func _exit_tree() -> void:
	super()
	_release_flank_side()


func _behavior_velocity(delta: float, to_player: Vector3) -> Vector3:
	_advance_weave(delta)
	if is_cistern_flanker():
		return _flank_velocity(delta, to_player)
	var forward := to_player.normalized()
	var side := Vector3(-forward.z, 0.0, forward.x)
	# Ordinary chase: the weave SHAPE is normalized first, then scaled by the
	# pursuit speed (enemy.gd OBELISK ZONE PURSUIT), so the zigzag is unchanged.
	return (forward + side * sin(weave_time * WEAVE_RATE) * WEAVE_STRENGTH).normalized() * pursuit_speed()


func _advance_weave(delta: float) -> void:
	# SKITTER WEAVE (see the header): the tempo clock first, then the weave
	# clock at that tempo (always > 0, so the weave never stalls or reverses).
	var step := delta if is_finite(delta) and delta > 0.0 else 0.0
	skitter_time = fmod(skitter_time + step, TAU / SKITTER_RATE)
	var tempo := 1.0 + SKITTER_DEPTH * sin(skitter_time * SKITTER_RATE)
	weave_time = fmod(weave_time + step * tempo, TAU / WEAVE_RATE)


func _flank_velocity(delta: float, to_player: Vector3) -> Vector3:
	# CISTERN FLANKER ROLE: one cheap route decision per LIVE step.
	_flank_from = Vector3.INF
	if melee_phase != null and melee_phase.is_committed():
		# ATTACK: frozen route (the committed attack's own motion applies).
		# A running burst ends here: a bite is never boosted.
		flank_frozen_steps += 1
		_cut_flank_burst()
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
	var flanking := flank_mode == FlankHeading.MODE_LATERAL or flank_mode == FlankHeading.MODE_REAR_POINT
	if flanking:
		_flank_direction = direction
		_flank_from = global_position
	return moving * (pursuit_speed() * _advance_flank_burst(delta, flanking))


func _advance_flank_burst(delta: float, flanking: bool) -> float:
	# BURSTS (see the header): one bounded clock per LIVE uncommitted role
	# step; returns this step's speed factor (1.0 or burst_multiplier).
	var step := delta if is_finite(delta) and delta > 0.0 else 0.0
	if flank_burst_left <= 0.0:
		flank_burst_wait = maxf(0.0, flank_burst_wait - step)
		if flanking and step > 0.0 and flank_burst_wait <= 0.0:
			flank_burst_left = float(flank_role.get(&"burst_seconds"))
			flank_bursts += 1
	elif not flanking:
		_cut_flank_burst()
	if flank_burst_left <= 0.0:
		flank_burst_factor = 1.0
		return 1.0
	flank_burst_left = maxf(0.0, flank_burst_left - step)
	flank_burst_steps += 1
	flank_burst_factor = float(flank_role.get(&"burst_multiplier"))
	if flank_burst_left <= 0.0:
		# The recovery starts when the burst ends.
		flank_burst_wait = float(flank_role.get(&"burst_recovery_seconds"))
	return flank_burst_factor


func _cut_flank_burst() -> void:
	# BURSTS: a running burst ends at once and its full recovery starts.
	flank_burst_factor = 1.0
	if flank_burst_left <= 0.0:
		return
	flank_burst_left = 0.0
	flank_burst_wait = float(flank_role.get(&"burst_recovery_seconds"))
	flank_burst_cuts += 1


func is_flank_bursting() -> bool:
	# Diagnostics: true while a FLANK BURST is running.
	return flank_burst_left > 0.0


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
	# The step that was really asked for (a running burst included).
	var intended := pursuit_speed() * flank_burst_factor * delta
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
		"speed": movement_speed, "serial": flank_serial, "coordinated_switches": flank_coordinated_switches,
		"bursting": is_flank_bursting(), "burst_factor": flank_burst_factor, "burst_left": flank_burst_left,
		"burst_wait": flank_burst_wait, "bursts": flank_bursts, "burst_steps": flank_burst_steps,
		"burst_cuts": flank_burst_cuts}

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


static func crawl_layout(radius: float, height: float, frame: int) -> Array:
	# CRAWL CADENCE (see the header): frame 0 is body_layout exactly; frame 1
	# swings tripod A (left front, right middle, left rear) forward (-Z) and
	# lifted while tripod B steps back; frame 2 is the mirror. Only the leg
	# offsets differ, so all frames are the same nine boxes.
	var parts := body_layout(radius, height)
	if frame <= 0:
		return parts
	var leg := 0
	for part: Array in parts:
		if String(part[0]) != "Leg":
			continue
		# body_layout order: side -1 (index 0..2), then side +1 (index 0..2).
		var tripod := (leg % 3 + (1 if leg >= 3 else 0)) % 2
		var swinging := tripod == (frame - 1) % 2
		var stride := radius * CRAWL_STRIDE * (-1.0 if swinging else 1.0)
		var point: Vector3 = part[2]
		part[2] = point + Vector3(0.0, CRAWL_LIFT if swinging else 0.0, stride)
		leg += 1
	return parts


static func _merged_frame(radius: float, height: float, frame: int) -> ArrayMesh:
	var boxes: Array = []
	for part: Array in crawl_layout(radius, height, frame):
		boxes.append([part[1], part[2]])
	return SharedGeometry.merged_boxes(boxes)


func _build_body_visual(radius: float, height: float, _color: Color) -> void:
	mesh.hide()
	var merged := _merged_frame(radius, height, 0)
	if merged != null:
		var body := MeshInstance3D.new()
		body.name = "ScarabBody"
		body.mesh = merged
		body.material_override = hit_material
		body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(body)
		scarab_body = body
		merged_body = true
		_bind_crawl_frames(merged, radius, height)
	else:
		# Fallback: the original parent node with nine separate parts.
		scarab_body = Node3D.new()
		scarab_body.name = "ScarabBody"
		add_child(scarab_body)
		for part in body_layout(radius, height):
			_part(part[0], part[1], part[2])
	visual_root = scarab_body


func _bind_crawl_frames(rest: ArrayMesh, radius: float, height: float) -> void:
	# CRAWL CADENCE: all three frames must be SHARED cache entries; otherwise
	# (a full cache would build private meshes per spawn) the body stays static.
	_crawl_meshes.clear()
	if not SharedGeometry.is_shared(rest):
		return
	var frames: Array[Mesh] = [rest]
	for frame in range(1, CRAWL_FRAMES):
		var pose := _merged_frame(radius, height, frame)
		if pose == null or not SharedGeometry.is_shared(pose):
			return
		frames.append(pose)
	_crawl_meshes = frames


func has_crawl_cadence() -> bool:
	return _heavy_motion != null or (merged_body and _crawl_meshes.size() == CRAWL_FRAMES)


func crawl_mesh(frame: int) -> Mesh:
	# Diagnostics for the fallback only. The sheet has no mesh table.
	return _crawl_meshes[frame] if frame >= 0 and frame < _crawl_meshes.size() else null


func reset_crawl() -> void:
	# CRAWL CADENCE: back to the rest frame with a fresh clock.
	_crawl_clock = 0.0
	_crawl_still = 0.0
	if crawl_frame == 0:
		return
	crawl_frame = 0
	crawl_resets += 1
	if not _crawl_meshes.is_empty() and scarab_body is MeshInstance3D:
		(scarab_body as MeshInstance3D).mesh = _crawl_meshes[0]


func _update_crawl(delta: float) -> void:
	# CRAWL CADENCE (see the header): at most one flip per physics step.
	if not has_crawl_cadence() or not is_finite(delta) or delta <= 0.0:
		return
	var speed := Vector2(velocity.x, velocity.z).length()
	if not is_finite(speed) or speed <= CRAWL_MIN_SPEED:
		_crawl_still += delta
		if _crawl_still >= CRAWL_SETTLE_SECONDS:
			reset_crawl()
		return
	_crawl_still = 0.0
	var flip := crawl_frame == 0
	_crawl_clock += minf(speed * CRAWL_FLIPS_PER_METER, CRAWL_MAX_FLIPS_PER_SECOND) * delta
	if _crawl_clock >= 1.0:
		_crawl_clock = minf(_crawl_clock - 1.0, 0.999)
		flip = true
	if not flip:
		return
	crawl_flips += 1
	if _heavy_motion != null:
		crawl_frame = crawl_frame % 8 + 1
	else:
		crawl_frame = 1 if crawl_frame != 1 else 2
		(scarab_body as MeshInstance3D).mesh = _crawl_meshes[crawl_frame]


func _update_heavy_motion(delta: float, aim: Vector3) -> void:
	# The shared melee clock owns the entire committed bite, including its
	# tracking lunge. A slide or a shove cannot turn the jaws away from it.
	if melee_phase != null and melee_phase.is_committed():
		super(delta, aim)
	elif crawl_frame != 0:
		_idle_pose = 0.0
		_heavy_motion.set_motion(velocity, aim, 3 + crawl_frame)
	else:
		_idle_pose = fmod(_idle_pose + delta * _heavy_motion.idle_fps, 4.0)
		_heavy_motion.set_motion(Vector3.ZERO, Vector3.ZERO, int(_idle_pose))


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

func _move_body(before: Vector3, requested: float, impulse: Vector3, delta: float) -> void:
	# MOTION GUARD (see the header): CONTACT split, then the CORRECTION bound.
	var voluntary := Vector2(impulse.x, impulse.z).length_squared() <= 0.0001
	if voluntary and is_finite(requested) and requested > CONTACT_MOVE_LIMIT and is_on_wall():
		motion_substeps += 1
		var parts := float(CONTACT_SUBSTEPS)
		velocity /= parts
		for _substep in range(CONTACT_SUBSTEPS):
			super(before, requested, impulse, delta)
		velocity *= parts
	else:
		super(before, requested, impulse, delta)
	_bound_motion_correction(before, requested, delta)


func _bound_motion_correction(before: Vector3, requested: float, delta: float) -> void:
	# CORRECTION (see MOTION GUARD): the solver's planar result may exceed the
	# requested length by at most CORRECTION_SPEED x delta; a longer one is
	# shortened along its own direction (height kept).
	if not before.is_finite() or not is_finite(requested) or not is_finite(delta) or delta <= 0.0:
		return
	var moved := Vector2(global_position.x - before.x, global_position.z - before.z)
	var length := moved.length()
	var budget := maxf(requested, 0.0) + CORRECTION_SPEED * delta
	if not is_finite(length) or length <= budget:
		return
	motion_trims += 1
	motion_trimmed_max = maxf(motion_trimmed_max, length - budget)
	var kept := moved * (budget / length)
	global_position = Vector3(before.x + kept.x, global_position.y, before.z + kept.y)


func _after_move(delta: float) -> void:
	if is_cistern_flanker():
		_measure_flank_progress(delta)
		# BURSTS: a bite that started THIS step (after the hook) ends a burst
		# at once; the committed step itself moved with zero voluntary speed.
		if melee_phase != null and melee_phase.is_committed():
			_cut_flank_burst()
	if _heavy_motion == null and scarab_body != null and velocity.length_squared() > 0.01:
		scarab_body.rotation.y = atan2(-velocity.x, -velocity.z)
	_update_crawl(delta)
