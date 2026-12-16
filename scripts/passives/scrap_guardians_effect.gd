extends RefCounted

# ---------------------------------------------------------------------------
# ScrapGuardiansEffect: the gameplay of ONE equipped Scrap Guardians passive
# in ONE run (docs/ARCHITECTURE.md "Passives"; numbers in ScrapGuardiansRules).
# Owned by the run's PassiveController, which calls advance() only in PLAYING
# physics steps (pause, every choice, travel, SECURED and RESULT freeze it;
# each step moves at most Rules.MAX_STEP, so there is no catch-up).
#
# ONE STEP (advance)
#   1. the run rank is applied (see Rules RUN RANKS: no free charge from a
#      higher capacity, a shorter recharge never refills);
#   2. the orbit phase advances; every shield's PREVIOUS centre is kept and
#      its CURRENT centre is the player position + the orbit offset at hit
#      height. These are the drawn positions AND the swept hit geometry. The
#      first step after travel / a shield-count change / a player jump
#      beyond PassiveFormation.TELEPORT_DISTANCE sets previous = current (no
#      sweep across a teleport);
#   3. the shared charge pool recharges with ACTIVE time only, one charge
#      per interval, one after the other;
#   4. the view gets the same centres (bright while a charge is ready,
#      dimmed and inactive while empty).
# INTERCEPTION (the projectile interceptor interface; asked ONLY by the run's
# HostileProjectiles pool for its own <= 12 projectiles, after this step):
#   is_armed()                  live and at least one charge
#   earliest_intercept(p0, p1, r, f0, f1)
#                               a pure QUERY: the earliest segment time t of
#                               the relative sweep of every drawn shield
#                               (Rules.SHIELD_RADIUS + r) against p0 -> p1,
#                               each shield interpolated to the slice [f0, f1]
#                               of its step motion (default the whole step),
#                               Vector2(t, shield index) or (-1, -1). It
#                               spends nothing. A shield is a real sphere: a
#                               lob falling onto it from above is blocked too.
#   claim_block(flight, index, point)
#                               the ATOMIC block: refused when not armed, for
#                               an unknown shield, or for a flight id that was
#                               already blocked (repeated calls, stale pool
#                               generations); otherwise exactly one charge is
#                               spent, the countdown starts if it was idle,
#                               one spark is shown and at most one cue plays.
#                               Two projectiles of the same step can never
#                               spend the same last charge.
# The pool only asks for an AttackContext that may_be_intercepted() (ENEMY +
# interceptable). Player bullets, Sentinel shots, body contact, ground
# hazards, boss lanes and melee never reach this effect. A block deals no
# damage, knockback, kill, drop, Ultimate charge or qualified time.
# Nothing here holds a node reference across steps except the player and the
# view (owned by the same controller).
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/scrap_guardians_rules.gd")
const Kernel := preload("res://scripts/combat/projectile_kernel.gd")
const Formation := preload("res://scripts/passives/passive_formation.gd")
const NO_INTERCEPT := Vector2(-1.0, -1.0)

var flow: RunFlow
var player: Node3D
var sfx: Callable = Callable()
var view: Node3D = null
var closed := false
var clock: float = 0.0
var phase: float = 0.0
var rank: int = 0
var charges: int = Rules.BASE_CAPACITY
# Seconds until the next charge (0 while full: nothing is stored).
var recharge_left: float = 0.0
var shield_total: int = Rules.BASE_SHIELDS
var _previous: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _current: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _fresh := true
var _geometry_ready := false
# The player position of the latest step (teleport guard).
var _last_center := Vector3.INF
var teleports: int = 0
var _claimed: Array[int] = []
var _last_cue: float = -INF
var _block_log: Array[Dictionary] = []
# Diagnostics (tests, load fixtures, the debug inspector).
var steps: int = 0
var blocks: int = 0
var claims_refused: int = 0
var duplicate_claims: int = 0
var invalid_claims: int = 0
var recharges: int = 0
var intercept_queries: int = 0
var intercept_candidates: int = 0
var rank_changes: int = 0
var cue_requests: int = 0
var transient_resets: int = 0
var closes: int = 0
var max_charges: int = Rules.BASE_CAPACITY


func setup(run_flow: RunFlow, actor: Node3D, sfx_sink: Callable, presentation: Node3D) -> void:
	flow = run_flow
	player = actor
	sfx = sfx_sink
	view = presentation


func is_live() -> bool:
	return not closed and flow != null and flow.is_playing() and not flow.secured


func capacity() -> int:
	return Rules.capacity(rank)


func advance(delta: float, run_rank: int) -> void:
	if closed:
		return
	var step := clampf(delta, 0.0, Rules.MAX_STEP)
	if step <= 0.0 or player == null or not is_instance_valid(player) or not player.is_inside_tree():
		return
	steps += 1
	clock += step
	_apply_rank(run_rank)
	phase = wrapf(phase + Rules.angular_speed() * step, 0.0, TAU)
	var center := player.global_position
	if Formation.teleported(_last_center, center):
		# A jump is no motion: nothing is swept across it.
		teleports += 1
		_fresh = true
	_last_center = center
	for index in range(Rules.MAX_SHIELDS):
		_previous[index] = _current[index]
		_current[index] = center + Rules.shield_offset(phase, index, shield_total)
	if _fresh:
		for index in range(Rules.MAX_SHIELDS):
			_previous[index] = _current[index]
		_fresh = false
	_geometry_ready = true
	_recharge(step)
	_present(step)


func _apply_rank(run_rank: int) -> void:
	var next := Rules.clamp_rank(run_rank)
	if next == rank:
		return
	rank_changes += 1
	var old_capacity := Rules.capacity(rank)
	var was_full := charges >= old_capacity
	rank = next
	var interval := Rules.recharge_seconds(rank)
	var new_capacity := Rules.capacity(rank)
	charges = mini(charges, new_capacity)
	if new_capacity > old_capacity and was_full and charges < new_capacity:
		# A new place starts EMPTY: its countdown begins now (no free charge).
		recharge_left = interval
	elif recharge_left > 0.0:
		# A running countdown is kept, capped at the (shorter) new interval.
		recharge_left = minf(recharge_left, interval)
	var count := Rules.shield_count(rank)
	if count != shield_total:
		shield_total = count
		# Spacing changed: no sweep across the re-arranged orbit.
		_fresh = true


func _recharge(step: float) -> void:
	var cap := Rules.capacity(rank)
	if charges >= cap:
		recharge_left = 0.0
		return
	recharge_left -= step
	while recharge_left <= 0.0 and charges < cap:
		charges += 1
		recharges += 1
		max_charges = maxi(max_charges, charges)
		if charges < cap:
			recharge_left += Rules.recharge_seconds(rank)
		else:
			recharge_left = 0.0


func _present(step: float) -> void:
	if closed or view == null or not is_instance_valid(view):
		return
	view.call("show_shields", shield_positions(), charges >= 1)
	view.call("advance", step)


# ------------------------------------------------------------ interception --

func is_armed() -> bool:
	return is_live() and charges >= 1 and _geometry_ready


func earliest_intercept(from: Vector3, to: Vector3, projectile_radius: float, f0: float = 0.0, f1: float = 1.0) -> Vector2:
	# A pure query (see the header): spends nothing. [f0, f1] is the time
	# slice of this step the projectile segment covers (a lob judges a few
	# pieces per step): every shield is interpolated to exactly that slice of
	# its previous -> current motion, never the whole step per piece.
	intercept_queries += 1
	if not is_armed():
		return NO_INTERCEPT
	var reach := Rules.contact_radius(projectile_radius)
	var a := clampf(f0, 0.0, 1.0)
	var b := clampf(f1, a, 1.0)
	var best := Kernel.NO_HIT
	var best_index := -1
	for index in range(shield_total):
		var start := _previous[index].lerp(_current[index], a)
		var end := _previous[index].lerp(_current[index], b)
		var t := Kernel.sweep_sphere_toi(from, to, start, end, reach)
		if Kernel.earlier(t, best):
			best = t
			best_index = index
	if best_index < 0:
		return NO_INTERCEPT
	intercept_candidates += 1
	return Vector2(best, float(best_index))


func claim_block(flight_id: int, index: int, point: Vector3) -> bool:
	# The ATOMIC block (see the header).
	if not is_armed():
		claims_refused += 1
		return false
	if index < 0 or index >= shield_total:
		invalid_claims += 1
		return false
	if _claimed.has(flight_id):
		duplicate_claims += 1
		return false
	var was_full := charges >= Rules.capacity(rank)
	charges -= 1
	blocks += 1
	_claimed.append(flight_id)
	while _claimed.size() > Rules.CLAIM_MEMORY:
		_claimed.remove_at(0)
	if was_full or recharge_left <= 0.0:
		recharge_left = Rules.recharge_seconds(rank)
	_block_log.append({"clock": clock, "flight": flight_id, "shield": index, "point": point, "charges": charges,
		"rank": rank})
	if _block_log.size() > Rules.CLAIM_MEMORY:
		_block_log.remove_at(0)
	if view != null and is_instance_valid(view):
		view.call("spark", point)
		view.call("show_shields", shield_positions(), charges >= 1)
	if sfx.is_valid() and clock - _last_cue >= Rules.CUE_FLOOR:
		_last_cue = clock
		cue_requests += 1
		sfx.call(Rules.BLOCK_SFX, Rules.BLOCK_SFX_PITCH)
	return true


func shield_positions() -> Array[Vector3]:
	var result: Array[Vector3] = []
	for index in range(shield_total):
		result.append(_current[index])
	return result


func previous_positions() -> Array[Vector3]:
	var result: Array[Vector3] = []
	for index in range(shield_total):
		result.append(_previous[index])
	return result


func block_log() -> Array[Dictionary]:
	return _block_log.duplicate(true)


# --------------------------------------------------------------- lifecycle --

func reset_transient() -> void:
	# Area travel: sparks and the drawn shields are hidden; no sweep crosses
	# the swap. Charges, the countdown, the rank and the orbit phase stay
	# (nothing is refilled).
	transient_resets += 1
	_fresh = true
	_last_center = Vector3.INF
	_geometry_ready = false
	if view != null and is_instance_valid(view):
		view.call("clear")


func close() -> void:
	# SECURED / RESULT / teardown: nothing blocks or shows afterwards.
	if closed:
		return
	closed = true
	closes += 1
	_geometry_ready = false
	if view != null and is_instance_valid(view):
		view.call("clear")


func snapshot() -> Dictionary:
	return {"rank": rank, "shields": shield_total, "capacity": Rules.capacity(rank), "charges": charges,
		"recharge_left": recharge_left, "recharge": Rules.recharge_seconds(rank), "clock": clock, "phase": phase,
		"closed": closed, "armed": is_armed(), "steps": steps, "blocks": blocks, "claims_refused": claims_refused,
		"duplicate_claims": duplicate_claims, "invalid_claims": invalid_claims, "recharges": recharges,
		"intercept_queries": intercept_queries, "intercept_candidates": intercept_candidates,
		"rank_changes": rank_changes, "cue_requests": cue_requests, "transient_resets": transient_resets,
		"closes": closes, "max_charges": max_charges, "block_log": _block_log.size(), "teleports": teleports}
