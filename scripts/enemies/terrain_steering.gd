extends RefCounted

# ---------------------------------------------------------------------------
# TERRAIN STEERING: a small locomotion correction that takes an enemy AROUND
# blocking static scenery (desert cacti, cistern walls, any StaticBody3D on
# world layer 1) and hands it back to its normal behaviour once the way is
# clear. One instance per enemy, created lazily the first time the enemy is
# really stalled by scenery (most enemies never allocate one). It is not a
# second AI: the enemy's own _behavior_velocity() still decides where to go
# and how fast; this object only replaces the DIRECTION of that velocity while
# a detour is active (the speed is the behaviour's own speed, never more).
#
# WHY (root cause)
# Enemies are grounded CharacterBody3Ds with the engine defaults
# floor_block_on_wall = true and wall_min_slide_angle = 15 degrees: a body
# that walks into a wall within 15 degrees of head-on gets NO horizontal
# motion at all, and a slightly glancing hit only slides very slowly. A
# pursuer aimed at the player straight through a 1 m cactus cylinder
# therefore stands still; the crowd rest then parks it as "blocked", and the
# heading to a standing player never changes, so it stayed there forever.
#
# ALGORITHM: contact-triggered boundary following (a "Bug2"-style rule)
#   IDLE     nothing changes. After each resolved step the enemy reports its
#            slide contacts (already computed by move_and_slide, no query).
#            A step STALLS when the intended locomotion made less than half of
#            its expected progress towards the goal while pressing into a
#            static scenery contact (collider is a StaticBody3D on layer 1,
#            normal steeper than the body's floor_max_angle). Contacts with
#            enemy bodies make it a CROWD stall (never a detour; the crowd
#            rest handles it); touching the player is combat, never a detour.
#   PENDING  STALL_TRIGGER_STEPS consecutive stalls. On the next step the
#            agent asks the run budget for 2 probes and chooses a SIDE: the
#            tangent of the blocking normal that points more towards the goal
#            (a deterministic per-instance parity breaks an exact tie), probed
#            with one sphere cast of the body radius (inset by PROBE_INSET so
#            it never starts inside a touched collider), from the body's own
#            position above the floor. If it is blocked within
#            radius + SIDE_MIN_FREE the other side is probed. Both blocked =
#            PINCHED: no local route (a slot narrower than the body plus
#            clearance) -> SEALED. A deferred admission keeps PENDING (the
#            body keeps pressing, harmlessly) and retries next step with
#            priority.
#   DETOUR   walk along the committed side's tangent with a slight HUG into
#            the obstacle, so move_and_slide itself follows the boundary
#            (cylinders, boxes, wall ends, adjacent obstacles: the union of
#            whatever is touched). Every step's scenery contacts refresh the
#            followed normal (several contacts at an inner corner are
#            averaged, so the body turns out of the corner). When contact is
#            lost (an outer corner, or the obstacle was removed) the normal
#            turns towards the obstacle by the distance the body REALLY moved
#            over a small turn radius, wrapping around corners (a resting or
#            body-blocked agent does not move, so its wrap does not advance);
#            after LOST_TURN_MAX without contact the detour simply ends
#            (nothing to follow: no stale detour around a removed cactus).
#            BODY QUEUES: a detour step that presses another enemy body and
#            makes no progress is a body queue, not a scenery failure: it is
#            never counted as stuck and the crowd rest may park the body as
#            before. An ordinary crowd body, or a detour walking our way
#            ahead of us, is waited for exactly like that (it will move on).
#            But when the blocking enemy is itself HELD BY SCENERY (choosing
#            a side, detouring or sealed; read from that contact's collider,
#            never a scan) and does NOT walk our way (its detour direction
#            . ours < FOLLOW_DOT), neither of the two may ever move off:
#            two detours meeting head-on along one obstacle, or wedged in a
#            single-file gap. After BODY_YIELD_SECONDS of UNINTERRUPTED such
#            blockage (resting time included) the agent YIELDS: it takes the
#            other side (no probe, counted against MAX_SWITCHES) instead of
#            waiting out DETOUR_MAX_SECONDS. With no switch left it keeps
#            queueing.
#            LEAVE (back to IDLE) when ALL hold:
#              - the goal direction no longer presses into the followed wall;
#              - PURSUIT: EITHER the body is closer to the target than at the
#                hit point (Bug2: temporary movement AWAY from the player is
#                allowed and needed in U-shaped pockets) and one probe of
#                LEAVE_LOOKAHEAD along the goal is clear, OR (contact lost at
#                an outer corner / removed obstacle, or the target moved) one
#                probe of the WHOLE distance to the target (at most
#                LOST_LOOKAHEAD_MAX) is clear, so a short clear stretch
#                inside a pocket can never end the detour early;
#              - AUTHORED motion: one LEAVE_LOOKAHEAD probe along its own
#                direction is clear.
#            A failed leave probe is cached for LEAVE_CHECK_STEPS steps.
#   SEALED   cooldown without steering and WITHOUT probes: the body behaves
#            exactly as before this patch (presses, slides, may rest). The
#            cooldown doubles per consecutive failure (1, 2, 4 s, max 4 s) and
#            the failure count resets after FAILURE_RESET_SECONDS clear of
#            scenery stalls or after a successful detour.
# BOUNDS AND FAILURE HANDLING (no endless circling, no thrashing)
#   - a full loop (signed follow turn > LOOP_LIMIT) or STUCK_STEPS without
#     progress while pressing scenery switches the side; after MAX_SWITCHES
#     switches the episode is SEALED;
#   - BODY_YIELD_SECONDS blocked by a scenery-held enemy that does not walk
#     our way switches the side too (see BODY QUEUES; never more than
#     MAX_SWITCHES, never a seal by itself);
#   - DETOUR_MAX_SECONDS per episode, then SEALED;
#   - more than MAX_RECENT_EPISODES detours without FAILURE_RESET_SECONDS
#     clear of scenery stalls in between (an episode cycle) -> SEALED;
#   - the TARGET moving (bearing change > REANCHOR_DOT or more than
#     REANCHOR_DISTANCE) re-anchors the hit distance; if the target is now
#     clearly on the other side the side flips once (MIN_COMMIT_SECONDS after
#     the last switch, counted against MAX_SWITCHES);
#   - something MOVING the body (relocation, travel; more than TELEPORT_RESET
#     in one step without its own motion) resets everything local.
# WHAT IT NEVER DOES
# It never changes collision layers/masks, shapes, the enemy's speed, the
# player, knockback, body shoves, contact/infection or attack timing; it
# never moves the body itself (only the desired velocity of the enemy's own
# move_and_slide). It keeps no reference to any collider (only normals and
# numbers), so a recycled or freed cactus can never leave a dead reference.
# Timers advance only with physics delta (pause, modals, travel freeze them).
# Probes go through the run's TerrainSteeringBudget (hard per-tick bound).
#
# KINDS (answered per step by Enemy._terrain_steering_kind())
#   KIND_NONE      no steering (flight, burrow, telegraphs, charges, dives,
#                  recoveries, boss attacks/relocation); an active detour is
#                  cancelled at once.
#   KIND_PURSUIT   ground pursuit of the player: goal = direction to the player
#                  (also for the Scarab weave and the boss's rate-limited turn).
#   KIND_AUTHORED  authored locomotion that is not pursuit (the Jackal's
#                  circling): goal = the behaviour's own direction; the
#                  hit-distance rule is skipped.
# ---------------------------------------------------------------------------

const Budget := preload("res://scripts/enemies/terrain_steering_budget.gd")

const KIND_NONE := 0
const KIND_PURSUIT := 1
const KIND_AUTHORED := 2

enum Mode { IDLE, PENDING, DETOUR, SEALED }

const EXIT_RECOVERED := 0
const EXIT_LOST := 1
const EXIT_CANCEL := 2

const WORLD_LAYER := 1
# Slide contacts read per step (move_and_slide reports at most max_slides).
const MAX_CONTACTS := 6
# Below this requested step length (m) nothing is classified.
const MIN_REQUEST := 0.001
const MIN_SPEED := 0.05
# A stalled step made less than this share of its expected goal progress.
const STALL_PROGRESS := 0.5
# The goal direction must press into the contact at least this much (cos).
const PRESS_DOT := 0.3
# Lower bound for the intended-vs-goal alignment (Scarab weave, boss turn).
const MIN_ALIGNMENT := 0.2
const STALL_TRIGGER_STEPS := 2
# Sideways probes: reach = 2 * radius + SIDE_PROBE_EXTRA, free enough =
# radius + SIDE_MIN_FREE. A side counts as "towards the goal" when its dot
# beats the other by SIDE_TIE.
const SIDE_PROBE_EXTRA := 1.0
const SIDE_MIN_FREE := 0.35
const SIDE_TIE := 0.1
# Probe geometry: a sphere of the body radius minus PROBE_INSET at the body's
# own position (so it never starts inside a collider the body touches, also
# in a notch between two), lifted above the floor.
const PROBE_INSET := 0.02
const PROBE_MIN_HEIGHT_MARGIN := 0.15
const PROBE_MAX_CENTER := 1.0
# Wall following.
const HUG := 0.35
const CORNER_CLEARANCE := 0.35
const MAX_TURN_STEP := 0.5
# Wrapping a thin wall end (a U-pocket arm) needs a little more than 180
# degrees without contact; a removed obstacle normally ends earlier through
# the whole-distance leave probe.
const LOST_TURN_MAX := PI * 1.5
const LOST_PROBE_SECONDS := 0.15
# Leaving.
const LEAVE_PRESS := 0.15
const LEAVE_GAIN := 0.25
const LEAVE_LOOKAHEAD := 3.0
const LOST_LOOKAHEAD_MAX := 20.0
const LEAVE_CHECK_STEPS := 6
const LOST_CHECK_STEPS := 3
const TARGET_STANDOFF := 0.5
const MIN_LOOK := 0.25
# Failure handling.
const LOOP_LIMIT := TAU + 0.75
const STUCK_STEPS := 15
const STUCK_PROGRESS := 0.15
const MAX_SWITCHES := 2
const MIN_COMMIT_SECONDS := 0.5
# Uninterrupted blockage of a detour by a scenery-held enemy (seconds of
# physics time, resting included) before it yields to the other side, and
# the direction agreement (cos) above which that enemy walks OUR way and is
# simply followed (BODY QUEUES).
const BODY_YIELD_SECONDS := 1.2
const FOLLOW_DOT := 0.5
const DETOUR_MAX_SECONDS := 12.0
const SIDE_FLIP_DOT := 0.3
const REANCHOR_DOT := 0.64
const REANCHOR_DISTANCE := 3.0
const SEALED_BASE_SECONDS := 1.0
const SEALED_MAX_SECONDS := 4.0
const FAILURE_RESET_SECONDS := 2.0
const MAX_RECENT_EPISODES := 6
const TELEPORT_RESET := 1.5

var budget: Budget
var radius: float = 0.45
# Height of the probe sphere's centre above the body origin.
var probe_height: float = 0.6
var mode: Mode = Mode.IDLE
var side: int = 1
var wall_normal := Vector3.ZERO
var stall_steps: int = 0
var stall_hint := Vector3.ZERO
var detour_time: float = 0.0
var since_switch: float = 0.0
var contact_age: float = 0.0
var lost_turn: float = 0.0
var turned: float = 0.0
var last_follow := Vector3.ZERO
var hit_distance: float = 0.0
var anchor_dir := Vector3.ZERO
var anchor_goal := Vector3.ZERO
var switches: int = 0
var stuck_steps: int = 0
var leave_wait: int = 0
var sealed_left: float = 0.0
var failures: int = 0
var clear_time: float = 0.0
# Detours started since the last FAILURE_RESET_SECONDS clear of stalls.
var episodes: int = 0
# The target moved: the next leave check may use the whole-distance probe.
var free_leave := false
# detour_time at which the current uninterrupted body blockage began (< 0 =
# not blocked by a body). See BODY QUEUES.
var body_wait_from: float = -1.0
var deferred := false
var _pending_since: int = -1
var _cast_tick: int = -1
var _last_position := Vector3.ZERO
var _has_position := false
var _last_out := Vector3.ZERO
var _released := false

# Diagnostics per agent (tests; never read by gameplay).
var detours: int = 0
var recoveries: int = 0
var side_switches: int = 0
var seals: int = 0
var casts: int = 0
var deferrals: int = 0
var lost_exits: int = 0
var cancels: int = 0
var max_pending_ticks: int = 0
var last_exit: int = -1
var body_yields: int = 0
# Longest uninterrupted body blockage of a detour (seconds).
var longest_body_wait: float = 0.0


func _init(shared_budget: Budget = null, body_radius: float = 0.45, body_height: float = 1.8) -> void:
	budget = shared_budget if shared_budget != null else Budget.new()
	radius = maxf(0.05, body_radius) if is_finite(body_radius) else 0.45
	var height := maxf(0.2, body_height) if is_finite(body_height) else 1.8
	# The probe sphere floats above the floor and keeps its full width at a
	# height every scenery collider covers (cacti are about 2 m tall).
	var lowest := radius + PROBE_MIN_HEIGHT_MARGIN
	probe_height = maxf(lowest, minf(height * 0.5, PROBE_MAX_CENTER))
	budget.states_created += 1


# ------------------------------------------------------------ static rules --

static func flat(vector: Vector3) -> Vector3:
	var planar := Vector3(vector.x, 0.0, vector.z)
	if planar.length_squared() < 0.000001:
		return Vector3.ZERO
	return planar.normalized()


static func tangent(normal: Vector3, turn: int) -> Vector3:
	# One of the two horizontal tangents of a horizontal normal.
	return Vector3(-normal.z * float(turn), 0.0, normal.x * float(turn))


static func goal_direction(kind: int, intended: Vector3, to_player: Vector3) -> Vector3:
	return flat(to_player) if kind == KIND_PURSUIT else flat(intended)


static func is_scenery(collider: Object) -> bool:
	# Static world geometry only: never an enemy, never the player.
	var body := collider as StaticBody3D
	return body != null and (body.collision_layer & WORLD_LAYER) != 0


static func is_wall_normal(body: CharacterBody3D, normal: Vector3) -> bool:
	# Steeper than the walkable floor angle (the engine's own wall rule).
	return absf(normal.y) < cos(body.floor_max_angle) - 0.01


static func stall_normal(body: CharacterBody3D, player: Object, kind: int, intended: Vector3,
		to_player: Vector3, displacement: Vector3, requested: float) -> Vector3:
	# The horizontal normal of the static scenery that blocked THIS step's
	# intended locomotion, or ZERO (see IDLE). Reads only the slide contacts
	# move_and_slide already computed; never queries the space.
	if requested < MIN_REQUEST or not body.is_on_wall():
		return Vector3.ZERO
	var goal := goal_direction(kind, intended, to_player)
	var want := flat(intended)
	if goal == Vector3.ZERO or want == Vector3.ZERO:
		return Vector3.ZERO
	var expected := requested * clampf(want.dot(goal), MIN_ALIGNMENT, 1.0)
	if displacement.x * goal.x + displacement.z * goal.z >= expected * STALL_PROGRESS:
		return Vector3.ZERO
	var best := Vector3.ZERO
	var best_press := PRESS_DOT
	for index in range(mini(body.get_slide_collision_count(), MAX_CONTACTS)):
		var contact := body.get_slide_collision(index)
		var collider := contact.get_collider()
		if collider == null:
			continue
		if collider == player:
			# Pressing on the player is combat, never a detour.
			return Vector3.ZERO
		var normal := contact.get_normal()
		if not is_wall_normal(body, normal):
			continue
		var horizontal := flat(normal)
		if horizontal == Vector3.ZERO:
			continue
		var press := goal.dot(-horizontal)
		if not is_scenery(collider):
			if press > PRESS_DOT and collider is CharacterBody3D:
				# Another body is in the way: a CROWD stall (crowd rest).
				return Vector3.ZERO
			continue
		if press > best_press:
			best_press = press
			best = horizontal
	return best


static func signed_angle(from: Vector3, to: Vector3) -> float:
	if from == Vector3.ZERO or to == Vector3.ZERO:
		return 0.0
	return atan2(from.cross(to).y, from.dot(to))


# ------------------------------------------------------------- queries --

func is_detouring() -> bool:
	return mode == Mode.DETOUR


func is_sealed() -> bool:
	return mode == Mode.SEALED


func is_engaged() -> bool:
	# Held by scenery right now: choosing a side, detouring or sealed.
	return mode != Mode.IDLE


func committed_direction() -> Vector3:
	# The planar direction this agent's detour walks (ZERO when it is not
	# detouring). Read by a neighbour blocked by this body (BODY QUEUES).
	return _last_out if mode == Mode.DETOUR else Vector3.ZERO


func get_mode_name() -> String:
	return String(Mode.keys()[mode])


func snapshot() -> Dictionary:
	return {"mode": get_mode_name(), "side": side, "detour_time": snappedf(detour_time, 0.01),
		"turned": snappedf(turned, 0.01), "switches": switches, "failures": failures,
		"sealed_left": snappedf(sealed_left, 0.01), "detours": detours, "recoveries": recoveries,
		"side_switches": side_switches, "seals": seals, "casts": casts, "deferrals": deferrals,
		"lost_exits": lost_exits, "cancels": cancels, "max_pending_ticks": max_pending_ticks,
		"body_yields": body_yields, "longest_body_wait": snappedf(longest_body_wait, 0.01)}


# ------------------------------------------------------- per-step entry --

func steer(body: CharacterBody3D, desired: Vector3, to_player: Vector3, kind: int, delta: float,
		may_probe: bool) -> Vector3:
	# Called by Enemy._physics_process right after _behavior_velocity().
	# Returns the (possibly redirected) desired velocity; never faster.
	if _has_position and body.global_position.distance_squared_to(_last_position) > TELEPORT_RESET * TELEPORT_RESET:
		# Something moved the body (relocation, travel): forget local state.
		reset()
	if kind == KIND_NONE:
		if mode == Mode.DETOUR or mode == Mode.PENDING:
			_end(EXIT_CANCEL)
		_tick_sealed(delta)
		return desired
	match mode:
		Mode.SEALED:
			_tick_sealed(delta)
			return desired
		Mode.IDLE:
			clear_time += delta
			if clear_time >= FAILURE_RESET_SECONDS:
				failures = 0
				episodes = 0
			return desired
		Mode.PENDING:
			if may_probe:
				_try_start(body, desired, to_player, kind)
			if mode != Mode.DETOUR:
				return desired
	return _steer_detour(body, desired, to_player, kind, delta, may_probe)


func observe(body: CharacterBody3D, player: Object, kind: int, intended: Vector3, to_player: Vector3,
		displacement: Vector3, requested: float, delta: float, can_observe: bool) -> bool:
	# Called after every resolved move_and_slide. Returns true when THIS
	# step's stall belongs to terrain steering (the crowd rest must not count
	# it): an IDLE/PENDING scenery stall, a DETOUR step along scenery that is
	# not blocked by another body, or the step on which a body-blocked detour
	# yields to its other side (BODY QUEUES).
	_last_position = body.global_position
	_has_position = true
	if mode == Mode.SEALED:
		return false
	if mode == Mode.DETOUR:
		return _observe_detour(body, player, displacement, requested, delta, can_observe)
	if not can_observe:
		_clear_stall()
		return false
	var normal := stall_normal(body, player, kind, intended, to_player, displacement, requested)
	if normal == Vector3.ZERO:
		_clear_stall()
		return false
	clear_time = 0.0
	stall_steps += 1
	stall_hint = normal
	if stall_steps >= STALL_TRIGGER_STEPS and mode == Mode.IDLE:
		mode = Mode.PENDING
		_pending_since = budget.current_tick()
	return true


func reset() -> void:
	# Forget every local decision (relocation, travel, explicit reset).
	if mode == Mode.DETOUR or mode == Mode.PENDING:
		_end(EXIT_CANCEL)
	mode = Mode.IDLE
	sealed_left = 0.0
	failures = 0
	episodes = 0
	stall_steps = 0
	_has_position = false


func cancel_detour() -> void:
	# The owner's movement INTENT changed (enemy AI core: a ranged enemy switching
	# between approach / hold / retreat), so a side choice or a detour made
	# for the OLD goal must not keep steering the new one. Ends PENDING /
	# DETOUR now (counted as a cancel, like KIND_NONE). Unlike reset(), the
	# SEALED cooldown, the failure count and the episode count are KEPT, so
	# repeated intent changes can never bypass the bounds or spam probes.
	if mode == Mode.DETOUR or mode == Mode.PENDING:
		_end(EXIT_CANCEL)
	stall_steps = 0


func release() -> void:
	# The enemy died or left the tree: settle the run counters exactly once.
	if _released:
		return
	_released = true
	if mode == Mode.DETOUR:
		budget.detour_ended()
	mode = Mode.IDLE
	budget.states_released += 1


# ------------------------------------------------------------ internals --

func _clear_stall() -> void:
	stall_steps = 0
	if mode == Mode.PENDING:
		mode = Mode.IDLE
		deferred = false
		_pending_since = -1


func _tick_sealed(delta: float) -> void:
	if mode != Mode.SEALED:
		return
	sealed_left -= delta
	if sealed_left <= 0.0:
		sealed_left = 0.0
		mode = Mode.IDLE
		stall_steps = 0
		clear_time = 0.0


func _acquire(count: int) -> bool:
	# At most ONE admission per agent and physics tick (<= 2 probes).
	var tick := budget.current_tick()
	if tick == _cast_tick:
		return false
	if not budget.try_acquire(count, deferred):
		deferred = true
		deferrals += 1
		return false
	if deferred and _pending_since >= 0:
		budget.note_wait(tick - _pending_since)
	deferred = false
	_cast_tick = tick
	return true


func _probe_origin(body: CharacterBody3D) -> Vector3:
	return body.global_position + Vector3.UP * probe_height


func _probe(body: CharacterBody3D, origin: Vector3, direction: Vector3, distance: float) -> float:
	# Free distance (m) along `direction`, from ONE budgeted native cast.
	casts += 1
	var space: PhysicsDirectSpaceState3D = null
	if body.is_inside_tree():
		space = body.get_world_3d().direct_space_state
	return budget.cast(space, origin, direction * distance, maxf(0.05, radius - PROBE_INSET)) * distance


func _parity(body: CharacterBody3D) -> int:
	# Deterministic tie-break without any RNG stream (no drop/reward/upgrade
	# randomness is consumed): the director's per-spawn behaviour seed when
	# present, else the instance id.
	var seed_value: Variant = body.get("behavior_seed")
	var basis_value := int(seed_value) if seed_value is int and int(seed_value) != 0 else body.get_instance_id()
	return 1 if posmod(basis_value >> 3, 2) == 0 else -1


func _try_start(body: CharacterBody3D, desired: Vector3, to_player: Vector3, kind: int) -> void:
	var normal := stall_hint
	var goal := goal_direction(kind, desired, to_player)
	if normal == Vector3.ZERO or goal == Vector3.ZERO:
		_clear_stall()
		return
	if episodes >= MAX_RECENT_EPISODES:
		# An episode cycle (see BOUNDS): stop deciding for a while, no probe.
		_seal()
		return
	var left_dot := tangent(normal, 1).dot(goal)
	var right_dot := tangent(normal, -1).dot(goal)
	var preferred := _parity(body)
	if left_dot > right_dot + SIDE_TIE:
		preferred = 1
	elif right_dot > left_dot + SIDE_TIE:
		preferred = -1
	var priority := deferred
	if not _acquire(Budget.MAX_CASTS_PER_REQUEST):
		return
	if _pending_since >= 0:
		max_pending_ticks = maxi(max_pending_ticks, budget.current_tick() - _pending_since)
	var reach := radius * 2.0 + SIDE_PROBE_EXTRA
	var need := radius + SIDE_MIN_FREE
	var origin := _probe_origin(body)
	var chosen := preferred
	var free_preferred := _probe(body, origin, tangent(normal, preferred), reach)
	if free_preferred >= need:
		budget.refund(1, priority)
	else:
		var free_other := _probe(body, origin, tangent(normal, -preferred), reach)
		if free_other >= need or free_other > free_preferred + 0.05:
			chosen = -preferred
		if maxf(free_preferred, free_other) < need:
			# PINCHED: no sideways room at the blocking point on either side.
			budget.pinched += 1
			_seal()
			return
	_begin_detour(body, normal, chosen, to_player, goal)


func _begin_detour(body: CharacterBody3D, normal: Vector3, chosen: int, to_player: Vector3, goal: Vector3) -> void:
	mode = Mode.DETOUR
	side = chosen
	wall_normal = normal
	detour_time = 0.0
	since_switch = 0.0
	contact_age = 0.0
	lost_turn = 0.0
	turned = 0.0
	switches = 0
	stuck_steps = 0
	stall_steps = 0
	body_wait_from = -1.0
	_pending_since = -1
	last_follow = tangent(normal, side)
	hit_distance = Vector2(to_player.x, to_player.z).length()
	anchor_dir = goal
	anchor_goal = body.global_position + Vector3(to_player.x, 0.0, to_player.z)
	leave_wait = LEAVE_CHECK_STEPS
	free_leave = false
	detours += 1
	episodes += 1
	budget.detour_started()


func _steer_detour(body: CharacterBody3D, desired: Vector3, to_player: Vector3, kind: int, delta: float,
		may_probe: bool) -> Vector3:
	detour_time += delta
	since_switch += delta
	if leave_wait > 0:
		leave_wait -= 1
	if detour_time > DETOUR_MAX_SECONDS:
		budget.timeouts += 1
		_seal()
		return desired
	var speed := Vector2(desired.x, desired.z).length()
	var goal := goal_direction(kind, desired, to_player)
	var distance := Vector2(to_player.x, to_player.z).length()
	if kind == KIND_PURSUIT:
		_maybe_reanchor(body, to_player, goal, distance)
	# (Lost contact wraps the followed normal in _observe_detour(), by the
	# distance really moved, so a resting or blocked body does not turn.)
	if speed <= MIN_SPEED:
		# The behaviour asks for no motion now (hold distance): keep state.
		return desired
	if may_probe:
		var look := _leave_lookahead(kind, goal, distance)
		if look < 0.0 or (look > 0.0 and _route_clear(body, goal, look)):
			_end(EXIT_RECOVERED)
			return desired
	var follow := tangent(wall_normal, side)
	turned += signed_angle(last_follow, follow)
	last_follow = follow
	if absf(turned) > LOOP_LIMIT:
		_fail()
		if mode != Mode.DETOUR:
			return desired
		follow = tangent(wall_normal, side)
		last_follow = follow
	var direction := flat(follow - wall_normal * HUG)
	_last_out = direction
	return Vector3(direction.x * speed, desired.y, direction.z * speed)


func _observe_detour(body: CharacterBody3D, player: Object, displacement: Vector3, requested: float,
		delta: float, can_observe: bool) -> bool:
	if not can_observe:
		# Knockback, shoves, falling: contacts are not locomotion evidence.
		stuck_steps = 0
		body_wait_from = -1.0
		return false
	var sum := Vector3.ZERO
	var count := 0
	var most := Vector3.ZERO
	var most_press := -2.0
	var body_blocked := false
	var held_blocker := false
	if body.is_on_wall():
		for index in range(mini(body.get_slide_collision_count(), MAX_CONTACTS)):
			var contact := body.get_slide_collision(index)
			var collider := contact.get_collider()
			if collider == null or collider == player:
				continue
			var normal := contact.get_normal()
			if not is_wall_normal(body, normal):
				continue
			var horizontal := flat(normal)
			if horizontal == Vector3.ZERO:
				continue
			var press := _last_out.dot(-horizontal)
			if is_scenery(collider):
				sum += horizontal
				count += 1
				if press > most_press:
					most_press = press
					most = horizontal
			elif press > PRESS_DOT and collider is CharacterBody3D:
				body_blocked = true
				if not held_blocker and _held_against_us(collider):
					held_blocker = true
	var moved := Vector2(displacement.x, displacement.z).length()
	if count > 0:
		wall_normal = flat(sum) if sum.length() >= 0.5 else most
		contact_age = 0.0
		lost_turn = 0.0
	else:
		contact_age += delta
		if moved > 0.0:
			# Lost contact: wrap around the corner (or notice it is gone) by the
			# arc this step really travelled on a small turn radius.
			var turn := minf(moved / (radius + CORNER_CLEARANCE), MAX_TURN_STEP)
			wall_normal = flat(wall_normal * cos(turn) + tangent(wall_normal, side) * sin(turn))
			lost_turn += turn
			if lost_turn > LOST_TURN_MAX:
				_end(EXIT_LOST)
				return false
	var no_progress := requested >= MIN_REQUEST and moved < requested * STUCK_PROGRESS
	if no_progress and count > 0 and not body_blocked:
		stuck_steps += 1
		if stuck_steps >= STUCK_STEPS:
			stuck_steps = 0
			_fail()
	else:
		stuck_steps = 0
	if no_progress and held_blocker and mode == Mode.DETOUR:
		if _wait_on_body():
			# The yield turned the body round: this step must not start a
			# crowd rest, so the new side is walked from the next step on.
			return true
	else:
		body_wait_from = -1.0
	return count > 0 and not body_blocked


func _held_against_us(collider: Object) -> bool:
	# Is this blocking enemy itself held by scenery (choosing a side,
	# detouring or sealed) and NOT walking our way? Then waiting for it is
	# not an ordinary crowd queue (BODY QUEUES). Reads only this contact's
	# own collider (no scan); an enemy without a steering state is an
	# ordinary crowd body.
	if not collider.has_method("get_terrain_steering"):
		return false
	var other := collider.call("get_terrain_steering") as Object
	if other == null or other == self or not bool(other.call("is_engaged")):
		return false
	var heading: Vector3 = other.call("committed_direction")
	return heading == Vector3.ZERO or heading.dot(_last_out) < FOLLOW_DOT


func _wait_on_body() -> bool:
	# See BODY QUEUES. detour_time also advances while the crowd rest parks
	# the body, so the wait is measured in physics time, not observed steps.
	# Returns true when the agent yielded to the other side this step.
	if body_wait_from < 0.0:
		body_wait_from = detour_time
		return false
	var waited := detour_time - body_wait_from
	longest_body_wait = maxf(longest_body_wait, waited)
	if waited < BODY_YIELD_SECONDS or switches >= MAX_SWITCHES or since_switch < MIN_COMMIT_SECONDS:
		# Keep queueing (DETOUR_MAX_SECONDS still bounds the episode).
		return false
	_switch_side()
	body_yields += 1
	budget.body_yields += 1
	return true


func _leave_lookahead(kind: int, goal: Vector3, distance: float) -> float:
	# See LEAVE. 0 = not now; < 0 = leave without a probe (at the target);
	# > 0 = leave if a probe this long along the goal is clear.
	if goal == Vector3.ZERO:
		return -1.0
	if goal.dot(-wall_normal) > LEAVE_PRESS or leave_wait > 0:
		return 0.0
	if kind != KIND_PURSUIT:
		return LEAVE_LOOKAHEAD
	var to_target := distance - radius - TARGET_STANDOFF
	if to_target <= MIN_LOOK:
		return -1.0
	if distance < hit_distance - LEAVE_GAIN:
		return minf(LEAVE_LOOKAHEAD, to_target)
	if contact_age >= LOST_PROBE_SECONDS or free_leave:
		# Whole way to the target, so a pocket can never end the detour.
		return minf(to_target, LOST_LOOKAHEAD_MAX)
	return 0.0


func _route_clear(body: CharacterBody3D, goal: Vector3, look: float) -> bool:
	if not _acquire(1):
		return false
	leave_wait = LOST_CHECK_STEPS if contact_age >= LOST_PROBE_SECONDS else LEAVE_CHECK_STEPS
	free_leave = false
	var free := _probe(body, _probe_origin(body), goal, look)
	return free >= look - 0.02


func _maybe_reanchor(body: CharacterBody3D, to_player: Vector3, goal: Vector3, distance: float) -> void:
	if goal == Vector3.ZERO:
		return
	var target := body.global_position + Vector3(to_player.x, 0.0, to_player.z)
	var moved := Vector2(target.x - anchor_goal.x, target.z - anchor_goal.z).length()
	if goal.dot(anchor_dir) >= REANCHOR_DOT and moved <= REANCHOR_DISTANCE:
		return
	anchor_dir = goal
	anchor_goal = target
	# Leaving now needs "closer than at the re-anchor", or one clear probe of
	# the whole distance to the target's new position.
	hit_distance = distance + LEAVE_GAIN
	free_leave = true
	budget.reanchors += 1
	var follow := tangent(wall_normal, side)
	if follow.dot(goal) < -SIDE_FLIP_DOT and tangent(wall_normal, -side).dot(goal) > SIDE_FLIP_DOT \
			and since_switch >= MIN_COMMIT_SECONDS and switches < MAX_SWITCHES:
		_switch_side()


func _switch_side() -> void:
	side = -side
	switches += 1
	side_switches += 1
	since_switch = 0.0
	turned = 0.0
	stuck_steps = 0
	body_wait_from = -1.0
	last_follow = tangent(wall_normal, side)
	budget.side_switches += 1


func _fail() -> void:
	# A loop or no progress: try the other side, then give up for a while.
	if switches < MAX_SWITCHES:
		_switch_side()
	else:
		_seal()


func _seal() -> void:
	if mode == Mode.DETOUR:
		budget.detour_ended()
	mode = Mode.SEALED
	failures += 1
	seals += 1
	budget.sealed += 1
	sealed_left = minf(SEALED_BASE_SECONDS * pow(2.0, float(mini(failures, 6) - 1)), SEALED_MAX_SECONDS)
	stall_steps = 0
	deferred = false
	_pending_since = -1


func _end(reason: int) -> void:
	if mode == Mode.DETOUR:
		budget.detour_ended()
	mode = Mode.IDLE
	stall_steps = 0
	clear_time = 0.0
	deferred = false
	_pending_since = -1
	last_exit = reason
	match reason:
		EXIT_RECOVERED:
			recoveries += 1
			failures = 0
			budget.recoveries += 1
		EXIT_LOST:
			lost_exits += 1
			budget.lost_exits += 1
		_:
			cancels += 1
			budget.cancels += 1
