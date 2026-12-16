extends RefCounted

# ---------------------------------------------------------------------------
# SentinelRevolversEffect: the gameplay of ONE equipped Sentinel Revolvers
# passive in ONE run (docs/ARCHITECTURE.md "Passives"; numbers in
# SentinelRevolversRules). Owned by the run's PassiveController, which calls
# advance() only in PLAYING physics steps (pause, every choice, travel,
# SECURED and RESULT freeze it; each step moves at most Rules.MAX_STEP, so
# there is no catch-up).
#
# ONE STEP
#   1. both revolver PIVOTS are placed left and right of the player at
#      shoulder height with their hover (Rules FORMATION; the camera basis
#      decides "left / right" and the on-screen barrel); these are the fire
#      pivots AND the drawn centres. Each revolver's drawn angle holds its
#      last shot's on-screen angle for Rules.AIM_HOLD, then turns back to
#      its rest pose. The revolver bodies never touch enemies (no contact
#      damage, no query for them).
#   2. every live projectile of the fixed pool (Rules.MAX_PROJECTILES slots)
#      moves along its FIXED direction by speed x step (capped by its
#      remaining flight distance and lifetime) and SWEEPS that segment with
#      one ray (WORLD | ENEMY_HIT, hit_from_inside): a wall stops it; the
#      first living, damageable body takes the hit and ends it; a dead or
#      undamageable body is excluded and the rest of the segment re-cast (at
#      most Rules.MAX_SWEEPS rays). No homing, pierce or ricochet.
#   3. the shared cadence: when the tick is due (and no retry wait runs) ONE
#      bounded target search runs (nearest ring first, Rules.search_radii,
#      CANDIDATE_BUDGET each, LOS_RAY_BUDGET target rays, one muzzle ray per
#      revolver; no further ring once the rays are spent). Bodies with a
#      blocked line (or rejected by a FULL query) are remembered briefly,
#      skipped and EXCLUDED from later queries, and each ring excludes what
#      the earlier rings returned (Rules SEARCH FAIRNESS), so hidden or
#      saturated bodies never starve a visible target beyond them. A dry
#      search whose rays ran out also DEFERS (pages past) every body it
#      gathered but could not test, so a supported 300-body crowd is paged
#      through quickly. A deferred body is PENDING, not refused: it keeps no
#      timer and waits in a FIFO queue until it is tested; every search with
#      pending bodies reserves Rules.PENDING_RAY_RESERVE rays for the oldest
#      ones (and gives them its unused rays), so a target inside the same
#      saturated page as the hidden bodies is reached too.
#      Ranks 0-II fire ONE shot from the scheduled revolver (the
#      other one if its muzzle or line is blocked), alternating; rank III
#      fires one shot per revolver, preferring different targets. A shot
#      leaves the revolver's BARREL TIP (Rules.muzzle_point: on the pivot ->
#      aim line, where the drawn barrel ends) after a clear eye -> pivot
#      muzzle ray and a clear pivot -> aim target ray. No target:
#      no shot, the tick stays due (never stored) and the search retries
#      after Rules.SEARCH_RETRY. A fired tick plays at most ONE sound.
# A hit is Enemy.take_attributed_hit(damage, DamageSource.PASSIVE): the
# enemy's own damage rules decide; kills go through the Arena's ONE kill
# pipeline (enemy `defeated`). Damage never reads weapon stats, crits, bleed,
# pellets or Ultimates (parity). Nothing keeps a node reference across steps
# (projectiles store positions only; candidates live for one search).
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const Formation := preload("res://scripts/passives/passive_formation.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const EffectQueries := preload("res://scripts/combat/effect_queries.gd")
const BODY := preload("res://scripts/physics/body_contacts.gd")
# Shared segment / sweep building block of every flying projectile (projectile
# foundation); composition only: the shots stay packed arrays.
const Kernel := preload("res://scripts/combat/projectile_kernel.gd")
const AttackContext := preload("res://scripts/combat/attack_context.gd")
const NO_KEY := -1
# Refusal-memory "by" codes below 0: a FULL-query reject, a paged deferral.
const REJECTED := -1
const DEFERRED := -2
const DUE_EPSILON := 0.000001

var flow: RunFlow
var player: Node3D
var queries := EffectQueries.new()
var sfx: Callable = Callable()
var view: Node3D = null
var closed := false
var clock: float = 0.0
var rank: int = 0
# Seconds until the next cadence tick (<= 0: due). Never below zero while
# waiting, so nothing is stored.
var cooldown: float = 0.0
var retry: float = 0.0
var next_revolver: int = 0
# Fixed projectile pool (slot = view sprite index).
var _active := PackedByteArray()
var _position := PackedVector3Array()
var _direction := PackedVector3Array()
var _travelled := PackedFloat32Array()
var _age := PackedFloat32Array()
var _limit := PackedFloat32Array()
var _amount := PackedFloat32Array()
# The revolver PIVOTS of this step (drawn centres and fire pivots).
var _revolvers: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
# Drawn on-screen angle per revolver, the aim hold left, the seconds since
# its last shot (recoil; -1 = none yet).
var _aim_angle := PackedFloat32Array([PI, 0.0])
var _aim_left := PackedFloat32Array([0.0, 0.0])
var _recoil_age := PackedFloat32Array([-1.0, -1.0])
# The camera basis of this step (screen axes) and the flat "screen right".
var _basis: Basis = Formation.default_view_basis()
var _side := Vector3.RIGHT
var _ray := PhysicsRayQueryParameters3D.new()
var _exclude: Array[RID] = []
# The slot / segment end the kernel visitor of the current sweep reacts for.
var _sweep_slot: int = -1
var _sweep_to := Vector3.ZERO
# PER-FLIGHT METADATA (projectile foundation): slot -> the FROZEN
# AttackContext of the shot flying in that slot (null while the slot is free).
# Made ONCE per fired shot in _fire (a RefCounted value, no node, nothing per
# step): team PLAYER, source = the owner actor's instance id at launch,
# attack_id = the firing cadence tick (shots of one rank III tick share it),
# a fresh global flight id (also when a slot is reused), kind = PASSIVE,
# infects / interceptable false. The hit uses the context's damage_kind;
# _release drops it on expiry, wall, hit, travel and close. A later rank or
# build change never touches a context already in flight.
var _contexts: Array[AttackContext] = []
var contexts_issued: int = 0
var contexts_retired: int = 0
# Per-tick search scratch.
var _muzzle_state := PackedInt32Array([-1, -1])
var _los: Array[Dictionary] = [{}, {}]
var _rays_left: int = 0
var _center := Vector3.ZERO
# Refusal memory (Rules SEARCH FAIRNESS): instance id -> {"rid", "until",
# "at" (body position), "from" (player position), "search", "by" (refusing
# revolver; REJECTED = a query reject; DEFERRED = paged past untested, i.e.
# PENDING: "until" INF, "since" = deferral clock)}. Insertion order is the
# pending FIFO order. At most Rules.MAX_REFUSALS entries; no node reference
# (ids and RIDs only).
var _refusals: Dictionary = {}
# Target rays at or below this floor count as spent (the pending reserve
# phase may only use its share).
var _ray_floor: int = 0
# A candidate of this search found no ray left.
var _starved := false
# Instance ids of the latest fired targets (<= Rules.REVOLVERS); re-tested
# first only while bodies are pending (saturated scenes).
var _recent: Array[int] = []
# The RID exclusion of the NEXT candidate query of this search.
var _query_exclude: Array[RID] = []
var _fire_log: Array[Dictionary] = []
# Diagnostics (tests, load fixtures, the debug inspector).
var steps: int = 0
var ticks: int = 0
var dry_ticks: int = 0
var searches: int = 0
var shots_fired: int = 0
var shots_by_revolver := PackedInt32Array([0, 0])
var shared_target_ticks: int = 0
var distinct_target_ticks: int = 0
var muzzle_blocked: int = 0
var los_blocked: int = 0
var los_budget_exhausted: int = 0
var out_of_reach: int = 0
var invisible_skipped: int = 0
var pool_overflow: int = 0
var hits_attempted: int = 0
var hits_confirmed: int = 0
var hits_refused: int = 0
var kills: int = 0
var damage_dealt: float = 0.0
var wall_stops: int = 0
var expired: int = 0
var passed_through: int = 0
var sweep_exhausted: int = 0
var sweep_rays: int = 0
var max_sweeps_in_step: int = 0
var max_active: int = 0
var max_candidates: int = 0
var max_tick_shapes: int = 0
var max_tick_rays: int = 0
var full_queries: int = 0
var paged_queries: int = 0
var max_excluded: int = 0
var refusals_recorded: int = 0
var rejects_recorded: int = 0
var deferrals_recorded: int = 0
var deferred_pages: int = 0
var deferrals_tested: int = 0
var deferrals_dropped: int = 0
var max_pending: int = 0
var pending_searches: int = 0
var aged_searches: int = 0
var recent_hits: int = 0
var refusals_lifted: int = 0
var refusals_pruned: int = 0
var refusals_dropped: int = 0
var refusal_skips: int = 0
var max_refusals: int = 0
var rays_spent_searches: int = 0
var sfx_requests: int = 0
var transient_resets: int = 0
var closes: int = 0


func _init() -> void:
	_active.resize(Rules.MAX_PROJECTILES)
	_active.fill(0)
	_position.resize(Rules.MAX_PROJECTILES)
	_direction.resize(Rules.MAX_PROJECTILES)
	_travelled.resize(Rules.MAX_PROJECTILES)
	_age.resize(Rules.MAX_PROJECTILES)
	_limit.resize(Rules.MAX_PROJECTILES)
	_amount.resize(Rules.MAX_PROJECTILES)
	_contexts.resize(Rules.MAX_PROJECTILES)
	_contexts.fill(null)
	_ray.collide_with_areas = false
	_ray.collide_with_bodies = true
	_ray.collision_mask = BODY.WORLD | BODY.ENEMY_HIT
	_ray.hit_from_inside = true


func setup(run_flow: RunFlow, actor: Node3D, sfx_sink: Callable, presentation: Node3D) -> void:
	flow = run_flow
	player = actor
	sfx = sfx_sink
	view = presentation


func is_live() -> bool:
	return not closed and flow != null and flow.is_playing() and not flow.secured


func active_count() -> int:
	var count := 0
	for slot in range(Rules.MAX_PROJECTILES):
		if _active[slot] != 0:
			count += 1
	return count


func projectile_positions() -> Array[Vector3]:
	var result: Array[Vector3] = []
	for slot in range(Rules.MAX_PROJECTILES):
		if _active[slot] != 0:
			result.append(_position[slot])
	return result


func projectile_records() -> Array[Dictionary]:
	# Plain copies of the live shots (tests): position, direction, travelled,
	# age, flight limit, damage, plus the plain fields of the shot's frozen
	# AttackContext (team, source_id, attack_id, flight_id, damage_kind,
	# infects, interceptable, frozen; no object reference leaves the effect).
	var result: Array[Dictionary] = []
	for slot in range(Rules.MAX_PROJECTILES):
		if _active[slot] != 0:
			var record := {"slot": slot, "position": _position[slot], "direction": _direction[slot],
				"travelled": _travelled[slot], "age": _age[slot], "limit": _limit[slot], "damage": _amount[slot]}
			var attack := _contexts[slot]
			if attack != null:
				record.merge(attack.describe())
			result.append(record)
	return result


func live_context_count() -> int:
	# Contexts currently held by the pool (equals active_count(): every live
	# shot has exactly one, every free slot none).
	var count := 0
	for attack in _contexts:
		if attack != null:
			count += 1
	return count


func revolver_positions() -> Array[Vector3]:
	# The two pivots of the latest step (drawn centres, fire pivots).
	return _revolvers.duplicate()


func revolver_angles() -> PackedFloat32Array:
	# The drawn on-screen angle of each revolver (0 = right, PI = left).
	return _aim_angle.duplicate()


func revolver_recoils() -> PackedFloat32Array:
	# How far each drawn revolver currently sits back along its barrel.
	var result := PackedFloat32Array()
	for index in range(Rules.REVOLVERS):
		result.append(Rules.recoil_offset(_recoil_age[index]))
	return result


func view_basis() -> Basis:
	return _basis


func fire_log() -> Array[Dictionary]:
	return _fire_log.duplicate(true)


func advance(delta: float, run_rank: int, space: PhysicsDirectSpaceState3D) -> void:
	if closed:
		return
	var step := clampf(delta, 0.0, Rules.MAX_STEP)
	if step <= 0.0 or player == null or not is_instance_valid(player) or not player.is_inside_tree():
		return
	steps += 1
	clock += step
	rank = Rules.clamp_rank(run_rank)
	var center := player.global_position
	# FORMATION: fixed side pivots, re-placed from the player every step (an
	# idle player or a teleport simply moves them; nothing is smoothed).
	_basis = Formation.view_basis(player)
	_side = Formation.side_axis(_basis)
	for index in range(Rules.REVOLVERS):
		_revolvers[index] = Rules.revolver_anchor(center, index, clock, _side)
		_aim_left[index] = maxf(_aim_left[index] - step, 0.0)
		if _recoil_age[index] >= 0.0:
			_recoil_age[index] += step
			if _recoil_age[index] >= Rules.RECOIL_SECONDS:
				_recoil_age[index] = -1.0
		if _aim_left[index] <= 0.0:
			_aim_angle[index] = Rules.turn_toward(_aim_angle[index], Rules.rest_angle(index), Rules.TURN_SPEED * step)
	if space != null and is_live():
		_move_projectiles(space, step)
	var before := cooldown
	cooldown -= step
	retry = maxf(retry - step, 0.0)
	if cooldown <= DUE_EPSILON:
		# The share of this step past the due time keeps the cadence exact
		# (only when it really fell due inside this step; a waiting tick
		# never accumulates anything).
		var carry := maxf(cooldown, -step) if before > DUE_EPSILON else 0.0
		cooldown = 0.0
		if retry <= 0.0 and space != null and is_live():
			var fired := _tick(space, center)
			if fired > 0:
				ticks += 1
				cooldown = Rules.interval(rank) + carry
				_play()
			else:
				dry_ticks += 1
				retry = Rules.SEARCH_RETRY
	_present(step)


func _present(step: float) -> void:
	# A shot of this very step may have ended the run (close() hid the view):
	# nothing is shown again afterwards.
	if closed or view == null or not is_instance_valid(view):
		return
	view.call("set_view_basis", _basis)
	view.call("show_revolvers", _revolvers, revolver_angles(), revolver_recoils())
	for slot in range(Rules.MAX_PROJECTILES):
		if _active[slot] != 0:
			var direction := _direction[slot]
			view.call("show_projectile", slot, _position[slot], atan2(direction.z, direction.x))
	view.call("advance", step)


# ------------------------------------------------------------ projectiles --

func _move_projectiles(space: PhysicsDirectSpaceState3D, step: float) -> void:
	# PROJECTILE FOUNDATION: the segment and the sweep come from
	# the shared ProjectileKernel by composition (no node or material per
	# shot); the order, budgets and outcomes are unchanged.
	var live := 0
	var rays_before := sweep_rays
	for slot in range(Rules.MAX_PROJECTILES):
		if _active[slot] == 0:
			continue
		var time_left := maxf(Rules.lifetime(rank) - _age[slot], 0.0)
		var length := Kernel.segment_length(Rules.PROJECTILE_SPEED, step, time_left, _limit[slot] - _travelled[slot])
		_age[slot] += step
		if length <= 0.0:
			_expire(slot)
			continue
		var from := _position[slot]
		var to := from + _direction[slot] * length
		if not _sweep(space, slot, from, to):
			continue
		_position[slot] = to
		_travelled[slot] += length
		if _travelled[slot] >= _limit[slot] - 0.0001 or _age[slot] >= Rules.lifetime(rank) - DUE_EPSILON:
			_expire(slot)
			continue
		live += 1
		if not is_live():
			break
	max_sweeps_in_step = maxi(max_sweeps_in_step, sweep_rays - rays_before)
	max_active = maxi(max_active, live)


func _sweep(space: PhysicsDirectSpaceState3D, slot: int, from: Vector3, to: Vector3) -> bool:
	# true: the shot flies on (nothing valid on the segment). The bounded
	# re-cast loop is ProjectileKernel.sweep (at most Rules.MAX_SWEEPS rays);
	# _visit_shot is this shot's reaction to each contact.
	_exclude.clear()
	_sweep_slot = slot
	_sweep_to = to
	var outcome := Kernel.sweep(space, _ray, from, to, _exclude, Rules.MAX_SWEEPS, _visit_shot)
	sweep_rays += outcome.y
	if outcome.x == Kernel.CLEAR:
		return true
	if outcome.x == Kernel.STOPPED:
		return false
	# Bounded: a segment crowded with corpses ends the shot instead of risking
	# a tunnel past a valid body.
	sweep_exhausted += 1
	_expire(slot)
	return false


func _visit_shot(hit: Dictionary) -> int:
	var collider := hit.get("collider") as Node
	var at: Vector3 = hit.get("position", _sweep_to)
	if collider == null or not is_instance_valid(collider) or not collider.has_method("take_attributed_hit"):
		# Scenery (layer 1): the wall stops the shot, nothing is damaged.
		wall_stops += 1
		_expire(_sweep_slot)
		if view != null and is_instance_valid(view):
			view.call("impact", at)
		return Kernel.STOP
	var usable: bool = collider is Node3D and collider.get("is_dead") != true \
		and (not collider.has_method("can_take_damage") or collider.call("can_take_damage") == true)
	if not usable:
		passed_through += 1
		return Kernel.SKIP
	_strike(collider as Node3D, at, _sweep_slot)
	return Kernel.STOP


func _strike(enemy: Node3D, at: Vector3, slot: int) -> void:
	var amount := _amount[slot]
	# The kind comes from the shot's frozen context (always PASSIVE for this
	# producer); read before _expire releases it.
	var attack := _contexts[slot]
	var kind: int = attack.damage_kind if attack != null else DamageSource.PASSIVE
	_expire(slot)
	hits_attempted += 1
	var before := float(enemy.get("health")) if "health" in enemy else NAN
	var killed := bool(enemy.call("take_attributed_hit", amount, kind))
	var after := float(enemy.get("health")) if is_instance_valid(enemy) and "health" in enemy else NAN
	var accepted := killed or (is_finite(before) and is_finite(after) and after < before)
	if not accepted:
		hits_refused += 1
	else:
		hits_confirmed += 1
		damage_dealt += (before - after) if is_finite(before) and is_finite(after) else amount
		if killed:
			kills += 1
	if view != null and is_instance_valid(view):
		view.call("impact", at)


func _expire(slot: int) -> void:
	if _active[slot] == 0:
		return
	_active[slot] = 0
	_release(slot)
	expired += 1
	if view != null and is_instance_valid(view):
		view.call("hide_projectile", slot)


func _release(slot: int) -> void:
	# The slot's flight is over: its frozen context retires with it.
	if _contexts[slot] != null:
		_contexts[slot] = null
		contexts_retired += 1


func _free_slot() -> int:
	for slot in range(Rules.MAX_PROJECTILES):
		if _active[slot] == 0:
			return slot
	return -1


# ----------------------------------------------------------------- cadence --

func _tick(space: PhysicsDirectSpaceState3D, center: Vector3) -> int:
	searches += 1
	var shapes_before := queries.shape_queries
	var rays_before := queries.ray_queries
	var count := Rules.shots_per_tick(rank)
	var eye := center + Vector3.UP * Rules.EYE_HEIGHT
	_muzzle_state = PackedInt32Array([-1, -1])
	for table in _los:
		table.clear()
	_rays_left = Rules.LOS_RAY_BUDGET
	_ray_floor = 0
	_starved = false
	_center = center
	_prune_refusals(center)
	_query_exclude.clear()
	for key: Variant in _refusals:
		var entry: Dictionary = _refusals[key]
		var rid: RID = entry["rid"]
		if rid.is_valid():
			_query_exclude.append(rid)
	var candidates: Array[Dictionary] = []
	var seen := {}
	var picks: Array[Dictionary] = [{}, {}]
	var done := false
	# 1. PENDING QUEUE (Rules SEARCH FAIRNESS): the oldest deferred, untested
	#    bodies get up to PENDING_RAY_RESERVE rays first; while anything is
	#    pending, the latest fired targets are re-tested next.
	var pending := _pending_candidates(center, seen)
	var recent: Array[Dictionary] = []
	var aged := false
	if not pending.is_empty():
		pending_searches += 1
		aged = clock - float(pending[0]["since"]) >= Rules.PENDING_PATIENCE - DUE_EPSILON
		if aged:
			aged_searches += 1
		_ray_floor = maxi(Rules.LOS_RAY_BUDGET - Rules.PENDING_RAY_RESERVE, 0)
		done = _select(space, eye, count, pending, picks, _fixed(picks))
		_ray_floor = 0
		if not done:
			recent = _recent_candidates(center, seen)
			if not recent.is_empty():
				done = _select(space, eye, count, recent, picks, _fixed(picks))
				for pick in picks:
					if not pick.is_empty() and _recent.has(int(pick["key"])):
						recent_hits += 1
						break
	# 2. The fresh rings, nearest first (unchanged order in ordinary scenes).
	if not done:
		var fixed := _fixed(picks)
		for radius in Rules.search_radii(rank):
			_gather(space, center, radius, candidates, seen)
			if candidates.is_empty():
				continue
			if _rays_left <= 0:
				# No ray for these bodies: they are deferred below. Once the
				# queue head waited PENDING_PATIENCE, the further rings are still
				# queried (and queued), so a refilled inner ring hides nothing.
				_starved = true
				if aged:
					continue
				break
			candidates.sort_custom(Rules.nearer)
			done = _select(space, eye, count, candidates, picks, fixed)
			if done:
				break
			if _rays_left <= 0:
				# Every candidate of a further ring would need a ray: no more
				# queries this search (the refusals move the next one on).
				rays_spent_searches += 1
				if not aged:
					break
	# 3. The rest of the queue gets every ray still left.
	if not done and _rays_left > 0 and not pending.is_empty():
		done = _select(space, eye, count, pending, picks, _fixed(picks))
	if count > 1:
		# A revolver without a distinct target may share the other's.
		var pool: Array[Dictionary] = candidates.duplicate()
		pool.append_array(recent)
		pool.append_array(pending)
		for revolver: int in [0, 1]:
			if picks[revolver].is_empty() and _muzzle_state[revolver] == 1 and not pool.is_empty():
				picks[revolver] = _pick(space, revolver, pool, NO_KEY)
	# 4. Rays the pick did not need still test the queue (progress while the
	#    revolvers keep firing at a found target).
	if _rays_left > 0 and not pending.is_empty():
		_test_pending(space, pending)
	max_candidates = maxi(max_candidates, candidates.size())
	var shooter := -1
	if count == 1:
		shooter = 0 if not picks[0].is_empty() else (1 if not picks[1].is_empty() else -1)
	var fired := 0
	if count == 1:
		if shooter >= 0 and _fire(shooter, picks[shooter]):
			fired = 1
			next_revolver = 1 - shooter
	else:
		for revolver: int in [0, 1]:
			if not picks[revolver].is_empty() and _fire(revolver, picks[revolver]):
				fired += 1
		if not picks[0].is_empty() and not picks[1].is_empty():
			if int(picks[0]["key"]) == int(picks[1]["key"]):
				shared_target_ticks += 1
			else:
				distinct_target_ticks += 1
	# Paging only when a gathered body found no ray and there was no target (a
	# full pool with a found target defers nothing).
	if fired == 0 and _starved and picks[0].is_empty() and picks[1].is_empty():
		candidates.sort_custom(Rules.nearer)
		_defer_page(candidates)
	max_tick_shapes = maxi(max_tick_shapes, queries.shape_queries - shapes_before)
	max_tick_rays = maxi(max_tick_rays, queries.ray_queries - rays_before)
	return fired


func _gather(space: PhysicsDirectSpaceState3D, center: Vector3, radius: float, candidates: Array[Dictionary],
		seen: Dictionary) -> void:
	# One bounded query; it excludes the remembered refusals and the bodies
	# the earlier rings of this search returned (Rules SEARCH FAIRNESS).
	var reach := Rules.shot_range(rank)
	if not _query_exclude.is_empty():
		paged_queries += 1
	max_excluded = maxi(max_excluded, _query_exclude.size())
	var found := queries.enemies_in_cylinder(space, center + Vector3.DOWN * 0.5, radius + 0.6, 3.0, Rules.CANDIDATE_BUDGET,
		_query_exclude)
	var full := queries.last_raw_results >= Rules.CANDIDATE_BUDGET
	if full:
		full_queries += 1
	var rids: Array[RID] = queries.last_rids.duplicate()
	for index in range(found.size()):
		var enemy: Node3D = found[index]
		var rid: RID = rids[index] if index < rids.size() else RID()
		if rid.is_valid() and _query_exclude.size() < Rules.MAX_QUERY_EXCLUDE:
			_query_exclude.append(rid)
		var key := enemy.get_instance_id()
		if seen.has(key):
			continue
		seen[key] = true
		var rejected := false
		var flat := Vector2(enemy.global_position.x - center.x, enemy.global_position.z - center.z).length()
		if not EffectQueries.usable_target(enemy, center.y, Rules.MAX_VERTICAL_GAP):
			rejected = true
		elif not enemy.is_visible_in_tree():
			invisible_skipped += 1
			rejected = true
		elif flat > reach:
			rejected = true
		if rejected:
			# Only a FULL query can hide others behind it: only then is the
			# reject remembered (ordinary scenes keep no state).
			if full and is_instance_valid(enemy) and enemy.is_inside_tree():
				_refuse(enemy, key, rid, REJECTED, Rules.REJECT_MEMORY)
			continue
		var body := float(enemy.call("get_body_radius")) if enemy.has_method("get_body_radius") else 0.45
		candidates.append({"enemy": enemy, "key": key, "rid": rid, "distance": flat, "body": body})


func _muzzle_clear(space: PhysicsDirectSpaceState3D, eye: Vector3, revolver: int) -> bool:
	# A revolver behind (or inside) a wall never fires.
	if _muzzle_state[revolver] < 0:
		var clear := queries.line_clear(space, eye, _revolvers[revolver])
		_muzzle_state[revolver] = 1 if clear else 0
		if not clear:
			muzzle_blocked += 1
	return _muzzle_state[revolver] == 1


func _fixed(picks: Array[Dictionary]) -> Array[bool]:
	# Rank III: the revolvers whose pick an earlier pass already found.
	var result: Array[bool] = [not picks[0].is_empty(), not picks[1].is_empty()]
	return result


func _select(space: PhysicsDirectSpaceState3D, eye: Vector3, count: int, list: Array[Dictionary],
		picks: Array[Dictionary], fixed: Array[bool]) -> bool:
	# One selection pass over `list` (true: the search has what it needs).
	# Ranks 0-II: ONE pick from the scheduled revolver, else the other one.
	# Rank III: every revolver without a fixed pick (kept from an earlier
	# pass) picks again, revolver 1 avoiding revolver 0's target.
	if count == 1:
		if not picks[0].is_empty() or not picks[1].is_empty():
			return true
		for revolver: int in [next_revolver, 1 - next_revolver]:
			if not _muzzle_clear(space, eye, revolver):
				continue
			var pick := _pick(space, revolver, list, NO_KEY)
			if not pick.is_empty():
				picks[revolver] = pick
				return true
		return false
	var done := true
	for revolver: int in [0, 1]:
		if fixed[revolver]:
			continue
		picks[revolver] = {}
		if not _muzzle_clear(space, eye, revolver):
			continue
		var avoid: int = NO_KEY
		if revolver == 1 and not picks[0].is_empty():
			avoid = int(picks[0]["key"])
		picks[revolver] = _pick(space, revolver, list, avoid)
		if picks[revolver].is_empty():
			done = false
	return done


func _target_entry(enemy: Node3D, key: int, rid: RID, center: Vector3) -> Dictionary:
	# A candidate record for a remembered id, or {} when it is no target now
	# (unusable, invisible, beyond the range).
	if enemy == null or not is_instance_valid(enemy) or not enemy.is_inside_tree():
		return {}
	if not EffectQueries.usable_target(enemy, center.y, Rules.MAX_VERTICAL_GAP) or not enemy.is_visible_in_tree():
		return {}
	var flat := Vector2(enemy.global_position.x - center.x, enemy.global_position.z - center.z).length()
	if flat > Rules.shot_range(rank):
		return {}
	var body := float(enemy.call("get_body_radius")) if enemy.has_method("get_body_radius") else 0.45
	return {"enemy": enemy, "key": key, "rid": rid, "distance": flat, "body": body}


func _pending_candidates(center: Vector3, seen: Dictionary) -> Array[Dictionary]:
	# The oldest PENDING bodies in FIFO (deferral) order, at most
	# Rules.PENDING_PAGE (bounded walk over <= Rules.MAX_REFUSALS entries). A
	# pending body that is no target any more leaves the queue (a later query
	# treats it as any other body).
	var result: Array[Dictionary] = []
	var drop: Array[int] = []
	var pending := 0
	for key: Variant in _refusals:
		var entry: Dictionary = _refusals[key]
		if int(entry["by"]) != DEFERRED:
			continue
		pending += 1
		if result.size() >= Rules.PENDING_PAGE:
			continue
		var id := int(key)
		var record := _target_entry(instance_from_id(id) as Node3D, id, entry["rid"], center)
		if record.is_empty():
			drop.append(id)
			continue
		record["since"] = float(entry.get("since", clock))
		seen[id] = true
		result.append(record)
	for id in drop:
		_refusals.erase(id)
	deferrals_dropped += drop.size()
	max_pending = maxi(max_pending, pending)
	return result


func _recent_candidates(center: Vector3, seen: Dictionary) -> Array[Dictionary]:
	# The latest fired targets (no node reference: ids only), unless refused.
	var result: Array[Dictionary] = []
	for id in _recent:
		if seen.has(id) or _refusals.has(id):
			continue
		var enemy := instance_from_id(id) as Node3D
		if enemy == null:
			continue
		var record := _target_entry(enemy, id, enemy.get_rid() if enemy is CollisionObject3D else RID(), center)
		if record.is_empty():
			continue
		seen[id] = true
		result.append(record)
	return result


func _test_pending(space: PhysicsDirectSpaceState3D, pending: Array[Dictionary]) -> void:
	# Unused rays of this search test further pending bodies (one revolver
	# whose muzzle was already found clear; no extra muzzle ray).
	for revolver: int in [0, 1]:
		if _muzzle_state[revolver] != 1:
			continue
		for candidate in pending:
			if _rays_left <= 0:
				return
			_can_shoot(space, revolver, candidate)
		return


func _pick(space: PhysicsDirectSpaceState3D, revolver: int, candidates: Array[Dictionary], avoid: int) -> Dictionary:
	for candidate in candidates:
		if int(candidate["key"]) == avoid:
			continue
		if _can_shoot(space, revolver, candidate):
			return candidate
	return {}


func _can_shoot(space: PhysicsDirectSpaceState3D, revolver: int, candidate: Dictionary) -> bool:
	var enemy: Node3D = candidate["enemy"]
	if enemy == null or not is_instance_valid(enemy) or enemy.get("is_dead") == true:
		return false
	var pivot := _revolvers[revolver]
	var aim := enemy.global_position + Vector3.UP * Rules.AIM_HEIGHT
	# The shot would leave the barrel tip on the pivot -> aim line.
	var muzzle := Rules.muzzle_point(pivot, aim, _basis)
	if not Rules.reaches(muzzle, aim, float(candidate["body"]), rank):
		out_of_reach += 1
		return false
	var key := int(candidate["key"])
	var table: Dictionary = _los[revolver]
	if table.has(key):
		return bool(table[key])
	var pending := false
	if _refusals.has(key):
		var entry: Dictionary = _refusals[key]
		var by := int(entry["by"])
		# A PENDING (deferred, untested) body is exactly what must get a ray.
		# A refusal binds every revolver in later searches; within the search
		# that recorded it, the OTHER revolver may still test its own line.
		pending = by == DEFERRED
		if not pending and (int(entry["search"]) != searches or by == revolver or by < 0):
			refusal_skips += 1
			return false
	if _rays_left <= _ray_floor:
		los_budget_exhausted += 1
		_starved = true
		return false
	_rays_left -= 1
	if pending:
		deferrals_tested += 1
	# From the PIVOT: the ray covers the barrel (pivot -> tip) and the flight.
	var clear := queries.line_clear(space, pivot, aim)
	if clear:
		if _refusals.erase(key):
			refusals_lifted += 1
	else:
		los_blocked += 1
		var rid: RID = candidate.get("rid", RID())
		_refuse(enemy, key, rid, revolver, Rules.REFUSAL_MEMORY)
	table[key] = clear
	return clear


# ---------------------------------------------------------- refusal memory --

func _refuse(enemy: Node3D, key: int, rid: RID, by: int, memory: float) -> void:
	# Remember (or refresh) one refusal; see Rules SEARCH FAIRNESS.
	if _refusals.has(key):
		var entry: Dictionary = _refusals[key]
		if int(entry["by"]) == DEFERRED and by != DEFERRED:
			# A PENDING body was tested (blocked) or rejected: it leaves the queue
			# and becomes an ordinary timed entry (same slot, no new memory).
			entry["by"] = by
			entry["search"] = searches
			entry["until"] = clock + memory
			entry["at"] = enemy.global_position
			entry["from"] = _center
			entry.erase("since")
			if by < 0:
				rejects_recorded += 1
			else:
				refusals_recorded += 1
			return
		entry["until"] = maxf(float(entry["until"]), clock + memory)
		return
	if _refusals.size() >= Rules.MAX_REFUSALS or not rid.is_valid():
		refusals_dropped += 1
		return
	_refusals[key] = {"rid": rid, "until": clock + memory, "at": enemy.global_position, "from": _center,
		"search": searches, "by": by}
	if by == DEFERRED:
		# PENDING: no time limit; it waits (FIFO = insertion order) for a ray.
		_refusals[key]["until"] = INF
		_refusals[key]["since"] = clock
		deferrals_recorded += 1
	elif by < 0:
		rejects_recorded += 1
	else:
		refusals_recorded += 1
	max_refusals = maxi(max_refusals, _refusals.size())


func _defer_page(candidates: Array[Dictionary]) -> void:
	# PAGING (Rules SEARCH FAIRNESS): a dry search whose rays ran out defers
	# every gathered body it could not test, so the next search queries past
	# this whole page instead of only past the bodies it refused. A deferred
	# body is PENDING: it is appended to the queue (nearest first within the
	# page) and keeps its place until a ray tests it.
	var deferred := 0
	for candidate in candidates:
		var key := int(candidate["key"])
		if _refusals.has(key) or _los[0].has(key) or _los[1].has(key):
			continue
		var enemy: Node3D = candidate["enemy"]
		if enemy == null or not is_instance_valid(enemy) or not enemy.is_inside_tree():
			continue
		# Beyond the flight reach of both muzzles it was not ray-starved: it
		# stays an ordinary candidate (the player may move a muzzle closer).
		var aim := enemy.global_position + Vector3.UP * Rules.AIM_HEIGHT
		var body := float(candidate["body"])
		if not Rules.reaches(Rules.muzzle_point(_revolvers[0], aim, _basis), aim, body, rank) \
				and not Rules.reaches(Rules.muzzle_point(_revolvers[1], aim, _basis), aim, body, rank):
			continue
		var rid: RID = candidate.get("rid", RID())
		_refuse(enemy, key, rid, DEFERRED, Rules.REFUSAL_MEMORY)
		deferred += 1
	if deferred > 0:
		deferred_pages += 1


func _prune_refusals(center: Vector3) -> void:
	# Bounded walk (<= Rules.MAX_REFUSALS): expired refusals, freed / removed
	# bodies, and refusals made stale by body or player movement leave. (A
	# dead body is never a target anyway; it simply stays excluded.)
	var drop: Array[int] = []
	for key: Variant in _refusals:
		var entry: Dictionary = _refusals[key]
		var node: Node3D = instance_from_id(int(key)) as Node3D
		var stale: bool = clock >= float(entry["until"]) or node == null or not node.is_inside_tree()
		if not stale:
			var at: Vector3 = entry["at"]
			var from: Vector3 = entry["from"]
			stale = node.global_position.distance_to(at) > Rules.REFUSAL_SLIDE \
				or Vector2(center.x - from.x, center.z - from.z).length() > Rules.REFUSAL_PLAYER_SLIDE
		if stale:
			drop.append(int(key))
	for key in drop:
		_refusals.erase(key)
	refusals_pruned += drop.size()


func refusal_count() -> int:
	return _refusals.size()


func is_refused(instance_id: int) -> bool:
	return _refusals.has(instance_id)


func pending_count() -> int:
	# Deferred bodies still waiting for a ray (the queue length).
	var count := 0
	for key: Variant in _refusals:
		if int(_refusals[key]["by"]) == DEFERRED:
			count += 1
	return count


func is_pending(instance_id: int) -> bool:
	return _refusals.has(instance_id) and int(_refusals[instance_id]["by"]) == DEFERRED


func _clear_refusals() -> void:
	_refusals.clear()
	_query_exclude.clear()
	_recent.clear()


func _fire(revolver: int, pick: Dictionary) -> bool:
	var slot := _free_slot()
	if slot < 0:
		pool_overflow += 1
		return false
	var enemy: Node3D = pick["enemy"]
	if enemy == null or not is_instance_valid(enemy):
		return false
	var pivot := _revolvers[revolver]
	var aim := enemy.global_position + Vector3.UP * Rules.AIM_HEIGHT
	# The shot leaves the drawn barrel tip, along the pivot -> aim line (the
	# line the target ray of this search found clear).
	var muzzle := Rules.muzzle_point(pivot, aim, _basis)
	var direction := (aim - pivot).normalized()
	if direction.length_squared() < 0.5:
		direction = Vector3.RIGHT
	var amount := Rules.damage(rank)
	_active[slot] = 1
	_position[slot] = muzzle
	_direction[slot] = direction
	_travelled[slot] = 0.0
	_age[slot] = 0.0
	_limit[slot] = Rules.flight_distance(rank)
	_amount[slot] = amount
	# This flight's own frozen metadata (see _contexts): owner id, the firing
	# tick (ticks counts fired ticks; this one is ticks + 1), a new flight id.
	var owner_id := player.get_instance_id() if player != null and is_instance_valid(player) else 0
	_release(slot)
	_contexts[slot] = AttackContext.new(AttackContext.TEAM_PLAYER, owner_id, ticks + 1, DamageSource.PASSIVE, false, false)
	contexts_issued += 1
	# The revolver turns to its ACTUAL shot direction on screen right now (so
	# the drawn barrel ends at the muzzle) and starts its recoil kick.
	_aim_angle[revolver] = Formation.screen_angle(direction, _basis, Rules.rest_angle(revolver))
	_aim_left[revolver] = Rules.AIM_HOLD
	_recoil_age[revolver] = 0.0
	shots_fired += 1
	shots_by_revolver[revolver] += 1
	var target := int(pick["key"])
	_recent.erase(target)
	_recent.append(target)
	while _recent.size() > Rules.REVOLVERS:
		_recent.remove_at(0)
	max_active = maxi(max_active, active_count())
	_fire_log.append({"clock": clock, "tick": ticks + 1, "revolver": revolver, "target": int(pick["key"]),
		"distance": float(pick["distance"]), "damage": amount, "muzzle": muzzle, "pivot": pivot, "direction": direction,
		"angle": _aim_angle[revolver], "rank": rank})
	if _fire_log.size() > Rules.FIRE_LOG:
		_fire_log.remove_at(0)
	if view != null and is_instance_valid(view):
		view.call("muzzle", revolver, muzzle)
	return true


func _play() -> void:
	if sfx.is_valid():
		sfx_requests += 1
		sfx.call(Rules.SHOT_SFX, Rules.SHOT_SFX_PITCH)


# --------------------------------------------------------------- lifecycle --

func _clear_projectiles() -> void:
	for slot in range(Rules.MAX_PROJECTILES):
		_active[slot] = 0
		_release(slot)
	if view != null and is_instance_valid(view):
		view.call("clear")


func reset_transient() -> void:
	# Area travel: every live shot, flash and aim hold is dropped (nothing
	# crosses the fade, no hit after the swap); the run rank and the cadence
	# stay (a due tick stays due, never doubled). The revolvers return to
	# their rest pose without recoil.
	transient_resets += 1
	_clear_projectiles()
	for index in range(Rules.REVOLVERS):
		_aim_left[index] = 0.0
		_recoil_age[index] = -1.0
		_aim_angle[index] = Rules.rest_angle(index)
	cooldown = maxf(cooldown, 0.0)
	retry = 0.0
	# A new area: no refusal of the old one carries over.
	_clear_refusals()


func close() -> void:
	# SECURED / RESULT / teardown: nothing flies, hits or shows afterwards.
	if closed:
		return
	closed = true
	closes += 1
	_clear_projectiles()
	_clear_refusals()


func snapshot() -> Dictionary:
	return {"rank": rank, "revolvers": Rules.revolver_count(rank), "range": Rules.shot_range(rank),
		"interval": Rules.interval(rank), "shots_per_tick": Rules.shots_per_tick(rank), "damage": Rules.damage(rank),
		"clock": clock, "angles": _aim_angle.duplicate(), "cooldown": cooldown, "retry": retry, "next_revolver": next_revolver,
		"closed": closed, "active": active_count(), "steps": steps, "ticks": ticks, "dry_ticks": dry_ticks,
		"searches": searches, "shots_fired": shots_fired, "shots_by_revolver": shots_by_revolver.duplicate(),
		"shared_target_ticks": shared_target_ticks, "distinct_target_ticks": distinct_target_ticks,
		"muzzle_blocked": muzzle_blocked, "los_blocked": los_blocked, "los_budget_exhausted": los_budget_exhausted,
		"out_of_reach": out_of_reach, "invisible_skipped": invisible_skipped, "pool_overflow": pool_overflow,
		"hits_attempted": hits_attempted, "hits_confirmed": hits_confirmed, "hits_refused": hits_refused, "kills": kills,
		"damage_dealt": damage_dealt, "wall_stops": wall_stops, "expired": expired, "passed_through": passed_through,
		"sweep_exhausted": sweep_exhausted, "sweep_rays": sweep_rays, "max_sweeps_in_step": max_sweeps_in_step,
		"max_active": max_active, "max_candidates": max_candidates, "max_tick_shapes": max_tick_shapes,
		"max_tick_rays": max_tick_rays, "sfx_requests": sfx_requests, "transient_resets": transient_resets,
		"closes": closes, "shape_queries": queries.shape_queries, "ray_queries": queries.ray_queries,
		"fire_log": _fire_log.size(), "refusals": _refusals.size(), "max_refusals": max_refusals,
		"refusals_recorded": refusals_recorded, "rejects_recorded": rejects_recorded, "refusals_lifted": refusals_lifted,
		"refusals_pruned": refusals_pruned, "refusals_dropped": refusals_dropped, "refusal_skips": refusal_skips,
		"deferrals_recorded": deferrals_recorded, "deferred_pages": deferred_pages,
		"pending": pending_count(), "max_pending": max_pending, "deferrals_tested": deferrals_tested,
		"deferrals_dropped": deferrals_dropped, "pending_searches": pending_searches, "aged_searches": aged_searches,
		"recent_hits": recent_hits,
		"full_queries": full_queries, "paged_queries": paged_queries, "max_excluded": max_excluded,
		"rays_spent_searches": rays_spent_searches}
