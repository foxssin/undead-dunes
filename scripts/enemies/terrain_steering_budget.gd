extends RefCounted

# ---------------------------------------------------------------------------
# TerrainSteeringBudget: the run-owned, per-physics-tick bound on the native
# probe queries of enemy TERRAIN STEERING (scripts/enemies/terrain_steering.gd).
#
# OWNERSHIP
# One instance per SpawnDirector, i.e. per Arena/run (like the specialist
# attack budget). The director hands it to every enemy through
# bind_terrain_budget() BEFORE the enemy enters the tree, so every actor of a
# run shares ONE per-tick bound. It is plain bookkeeping plus one reusable
# query object: no node, no timer, no autoload, no static state. An enemy
# created without a director (an isolated sandbox or editor test) gets a
# private instance, so it is still bounded per agent. Restart/Title free the
# director and with it this object; a new run starts with zero counters.
#
# THE ONLY NATIVE QUERY
# cast() runs exactly ONE PhysicsDirectSpaceState3D.cast_motion() of a
# sphere of the agent's BODY radius (+ a small clearance), collision mask
# WORLD (1) only: static scenery (cacti, walls, floors). Enemy bodies (4, 8,
# 16) and the player (2) are never seen by a probe; the real motion still
# collides with them normally. Probes are lifted above the floor by the
# caller. Every counted probe is one engine call; the engine may run several
# narrow-phase steps inside that call, which this counter cannot see.
#
# HARD BOUNDS
#   - max_casts_per_tick (MAX_CASTS_PER_TICK = 24) native probes per physics
#     tick for the WHOLE run, whatever the number of actors;
#   - MAX_CASTS_PER_REQUEST (2) per admission; an agent asks at most once per
#     tick (TerrainSteering enforces it), so at most 2 probes per agent/tick.
#
# FAIR SCHEDULING (deterministic, no RNG)
# A request that does not fit is DEFERRED (counted) and the agent retries on
# its next physics step with priority. At the start of every tick the casts
# deferred during the previous tick are RESERVED for priority requests, so
# fresh requests cannot overtake agents that are already waiting. Waiting
# agents are served in tree order, and an agent served once asks again as a
# normal request, so every waiting agent is admitted within
# ceil(waiting casts / max_casts_per_tick) ticks. Pause, modals and travel
# never run physics steps, so nothing is banked: the capacity is per tick and
# never accumulates.
# ---------------------------------------------------------------------------

const WORLD_MASK := 1
const MAX_CASTS_PER_TICK := 24
const MAX_CASTS_PER_REQUEST := 2
const HARD_MAX_CASTS_PER_TICK := 256
# Distinct probe radii cached (centimetre keys). Enemy radii are a handful of
# data values; beyond this a temporary shape is used (never an unbounded map).
const MAX_SHAPES := 16

var max_casts_per_tick: int = MAX_CASTS_PER_TICK:
	set(value):
		max_casts_per_tick = clampi(value, 1, HARD_MAX_CASTS_PER_TICK)

# Per-tick bookkeeping (reset when the physics tick changes).
var _tick: int = -1
var _used: int = 0
var _reserve: int = 0
var _priority_used: int = 0
var _deferred_now: int = 0
var _casts_this_tick: int = 0
var _saturated_this_tick := false

var _params: PhysicsShapeQueryParameters3D = null
var _shapes: Dictionary = {}

# Diagnostics (tests, the debug inspector and benchmarks; never gameplay).
var requests: int = 0
var granted: int = 0
var deferrals: int = 0
var casts: int = 0
var cast_usec: int = 0
var peak_casts_in_tick: int = 0
var saturated_ticks: int = 0
var detours_started: int = 0
var recoveries: int = 0
var side_switches: int = 0
# Side switches caused by a detour waiting on enemy bodies (BODY QUEUES in
# terrain_steering.gd); also counted in side_switches.
var body_yields: int = 0
var sealed: int = 0
var pinched: int = 0
var lost_exits: int = 0
var timeouts: int = 0
var cancels: int = 0
var reanchors: int = 0
var active_detours: int = 0
var peak_active_detours: int = 0
var states_created: int = 0
var states_released: int = 0
# Longest wait (physics ticks) of a deferred agent before its admission.
var longest_wait_ticks: int = 0


func current_tick() -> int:
	return Engine.get_physics_frames()


func _roll() -> void:
	var tick := current_tick()
	if tick == _tick:
		return
	_tick = tick
	# Casts deferred during the previous active tick are reserved for the
	# agents that wait (see FAIR SCHEDULING).
	_reserve = mini(_deferred_now, max_casts_per_tick)
	_deferred_now = 0
	_used = 0
	_priority_used = 0
	_casts_this_tick = 0
	_saturated_this_tick = false


func try_acquire(count: int, priority: bool) -> bool:
	# Admission of up to MAX_CASTS_PER_REQUEST probes for THIS tick.
	_roll()
	requests += 1
	var wanted := clampi(count, 1, MAX_CASTS_PER_REQUEST)
	var limit := max_casts_per_tick
	if not priority:
		limit -= maxi(0, _reserve - _priority_used)
	if _used + wanted > limit:
		deferrals += 1
		_deferred_now += wanted
		if not _saturated_this_tick:
			_saturated_this_tick = true
			saturated_ticks += 1
		return false
	_used += wanted
	if priority:
		_priority_used += wanted
	granted += 1
	return true


func refund(count: int, priority: bool) -> void:
	# An admitted probe that was not needed (the first side was free).
	_roll()
	var amount := clampi(count, 0, _used)
	_used -= amount
	if priority:
		_priority_used = maxi(0, _priority_used - amount)


func note_wait(ticks: int) -> void:
	longest_wait_ticks = maxi(longest_wait_ticks, ticks)


func cast(space: PhysicsDirectSpaceState3D, from: Vector3, motion: Vector3, radius: float) -> float:
	# ONE native shape cast (see THE ONLY NATIVE QUERY). Returns the safe
	# fraction of `motion` (1.0 = free, 0.0 = blocked or starting inside).
	_roll()
	if space == null or not from.is_finite() or not motion.is_finite():
		return 0.0
	if _params == null:
		_params = PhysicsShapeQueryParameters3D.new()
		_params.collision_mask = WORLD_MASK
		_params.collide_with_areas = false
		_params.collide_with_bodies = true
		_params.margin = 0.0
	_params.shape = _shape_for(radius)
	_params.transform = Transform3D(Basis.IDENTITY, from)
	_params.motion = motion
	var started := Time.get_ticks_usec()
	var result := space.cast_motion(_params)
	cast_usec += Time.get_ticks_usec() - started
	casts += 1
	_casts_this_tick += 1
	peak_casts_in_tick = maxi(peak_casts_in_tick, _casts_this_tick)
	if result.size() < 1:
		return 0.0
	return clampf(result[0], 0.0, 1.0)


func _shape_for(radius: float) -> SphereShape3D:
	var key := clampi(roundi(radius * 100.0), 5, 400)
	var cached: SphereShape3D = _shapes.get(key, null)
	if cached != null:
		return cached
	var shape := SphereShape3D.new()
	shape.radius = float(key) / 100.0
	if _shapes.size() < MAX_SHAPES:
		_shapes[key] = shape
	return shape


func detour_started() -> void:
	detours_started += 1
	active_detours += 1
	peak_active_detours = maxi(peak_active_detours, active_detours)


func detour_ended() -> void:
	active_detours = maxi(0, active_detours - 1)


func snapshot() -> Dictionary:
	return {"max_casts_per_tick": max_casts_per_tick, "requests": requests, "granted": granted,
		"deferrals": deferrals, "casts": casts, "cast_usec": cast_usec, "peak_casts_in_tick": peak_casts_in_tick,
		"saturated_ticks": saturated_ticks, "detours_started": detours_started, "recoveries": recoveries,
		"side_switches": side_switches, "body_yields": body_yields, "sealed": sealed, "pinched": pinched, "lost_exits": lost_exits,
		"timeouts": timeouts, "cancels": cancels, "reanchors": reanchors, "active_detours": active_detours,
		"peak_active_detours": peak_active_detours, "states_created": states_created,
		"states_released": states_released, "longest_wait_ticks": longest_wait_ticks}
