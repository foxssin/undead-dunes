extends Node

# ---------------------------------------------------------------------------
# HostileProjectiles: the run-owned pool and budgets of ENEMY projectiles
# (package 3c: the Bloated poison spit, a real ballistic LOB since the user's
# extension). Created ONCE by the run's CombatController (child node
# "HostileProjectiles"), bound to every Bloated through CombatController.
# track_enemy (bind_hostile_projectiles, before the enemy enters the tree),
# freed with the scene. No autoload, no timer of its own: everything moves
# from the Arena's explicit PLAYING physics step.
#
# BUDGETS (explicit; no unbounded per-shot enemy list)
#   MAX_WARNINGS (2)       simultaneous spit warnings run-wide (holders by
#                          instance id + WeakRef; dead / freed / exited holders
#                          are pruned at every query, so a dead source never
#                          keeps a slot)
#   MAX_PROJECTILES (12)   real live spit nodes (fixed pool, created once). A
#                          warning RESERVES its shot slot at its start, so a
#                          shown warning is never refused for lack of a slot.
#   MAX_PUFFS (6)          impact puff sprites (fixed pool, created once; the
#                          oldest is reused)
#   MAX_STEP (1/20 s)      motion per step: no catch-up after a hitch
#   per spit and step      ProjectileAttack3D.MAX_MOTION_PIECES (4) chords;
#                          per chord ONE world sphere cast, the capsule maths
#                          and at most one shield query: at most 12 x 4 casts
#                          per step, ONE shared sphere query / shape
# LIFECYCLE (explicit RunFlow ownership)
#   advance(delta)         the Arena's PLAYING physics step, AFTER the passive
#                          step (Scrap Guardian shields have their swept
#                          positions of the SAME step); refused while not
#                          PLAYING / secured / closed: pause, every choice and
#                          travel freeze every spit and puff (no catch-up)
#   clear_for_travel()     AREA_TRAVEL entry and the area swap: every live
#                          spit, puff, warning and reservation is dropped
#                          (nothing crosses the fade); every warning HOLDER is
#                          told at once (cancel_spit_warning: its charge,
#                          marker and state go NOW, with its cooldown); the
#                          pool stays usable
#   close()                SECURED finale, RESULT, teardown: idempotent; the
#                          same immediate cancellation; no spit flies, starts
#                          or hits afterwards
# LAUNCH (launch, the end of a holder's warning)
#   The holder passes its body point, its real spawn point and the player's
#   GROUND point it captured at the START of its warning. The lob is solved
#   here (ProjectileKernel.solve_lob) from the real spawn point to that fixed
#   point lifted by the ball radius; an invalid lob (too far after a
#   knockback, too long, too short, bad data) is refused (the holder counts a
#   cancelled attack and starts its cooldown). The body -> spawn line is
#   checked with the REAL ball radius (start overlap at both ends + one sphere
#   sweep), so a ball never starts in or behind a wall.
# EARLIEST CONTACT (resolve_segment, called by a spit's ProjectileAttack3D
# step for every motion piece p0 -> p1, which covers the time slice
# [f0, f1] of this step):
#   world   the first WORLD contact of the SPHERE of the ball's real radius
#           (ProjectileKernel.sweep_sphere_world: a grazing wall edge counts;
#           enemies are NOT in the mask: a spit passes through other enemies).
#           A descending contact at the landing height is the GROUND, any
#           other a WALL; both end the ball with a puff and nothing else
#   shield  the interceptor's earliest relative sweep against the drawn
#           shields, each shield interpolated to THIS slice [f0, f1] of its
#           step motion (never the whole frame per piece); only asked for a
#           context that may_be_intercepted() (ENEMY + interceptable) while
#           armed. Shields are real spheres: a falling ball can meet them from
#           above, nothing else is immune
#   player  the relative sweep against the player's REAL capsule (player.tscn
#           CollisionShape3D: radius, height, centre; rounded caps included),
#           the player's feet interpolated to the same slice [f0, f1]
# The smallest slice time wins; ties resolve world, then shield, then player.
# A shield is only a QUERY until it is chosen: then claim_block() consumes
# exactly one charge atomically (it may refuse: the last charge was just
# spent by an earlier spit of this step); a refused claim removes the shield
# candidate and the next earliest contact is judged instead. A wall or the
# ground in front of a shield stops the spit WITHOUT spending a charge.
# A PLAYER contact consumes the spit ONCE, always (even when immunity, Sand
# Step or an Ultimate protection refuses the effect), and only then hands it
# to the EXISTING judge (CombatController._try_contact_hit through the
# injected `judge`): protections, immunity, cures first, mutation and result
# flow exactly like a bite. A shield block never reaches the judge.
# A spit never deals damage to enemies, never splashes and never leaves a
# puddle (no hazard request exists on any path here).
# ---------------------------------------------------------------------------

const Kernel := preload("res://scripts/combat/projectile_kernel.gd")
const AttackContext := preload("res://scripts/combat/attack_context.gd")
const SpitScript := preload("res://scripts/combat/spit_projectile.gd")
const SpitArt := preload("res://scripts/presentation/bloated_spit_art.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const BODY := preload("res://scripts/physics/body_contacts.gd")

const MAX_PROJECTILES := 12
const MAX_WARNINGS := 2
const MAX_PUFFS := 6
const MAX_STEP := 0.05
const PUFF_SECONDS := 0.24
const DEFAULT_PLAYER_RADIUS := 0.45
const DEFAULT_PLAYER_HEIGHT := 1.8
# A world contact this close above the landing height, while descending, is
# the ground (presentation / diagnostics only: both end the ball the same way).
const GROUND_TOLERANCE := 0.08
const OUTCOME_WALL := &"wall"
const OUTCOME_GROUND := &"ground"
const OUTCOME_BLOCK := &"blocked"
const OUTCOME_PLAYER := &"player"
const OUTCOME_EXPIRED := &"expired"
const SPAWN_CLEARANCE := 0.05

var flow: RunFlow
var player: Node3D
# func(source: Node3D) -> bool: the existing infection judge (accepted hit).
var judge: Callable = Callable()
# The run's projectile interceptor (Scrap Guardians effect) or null.
var interceptor: RefCounted = null
var closed := false
var slots: Array[Node3D] = []
var puffs: Array[Sprite3D] = []
var player_radius: float = DEFAULT_PLAYER_RADIUS
var player_height: float = DEFAULT_PLAYER_HEIGHT
var player_center_offset: float = DEFAULT_PLAYER_HEIGHT * 0.5
# instance id -> WeakRef of a warning holder; reservations follow warnings.
var _warnings: Dictionary = {}
var _player_prev := Vector3.INF
var _puff_life: Array[float] = []
var _puff_next: int = 0
# ONE shared world sphere query (and its one SphereShape3D) for every spit.
var _sphere_query: PhysicsShapeQueryParameters3D = Kernel.make_sphere_query(BODY.WORLD, 0.22)
# Diagnostics (tests, load fixtures, the debug inspector).
var steps: int = 0
var warnings_granted: int = 0
var warnings_refused: int = 0
var warnings_released: int = 0
var warnings_pruned: int = 0
var warnings_cancelled: int = 0
var pool_refused: int = 0
var launched: int = 0
var launches_refused: int = 0
var lob_refused: int = 0
var spawn_blocked: int = 0
var wall_stops: int = 0
var ground_stops: int = 0
var blocked: int = 0
var block_claims_refused: int = 0
var player_contacts: int = 0
var judged_accepted: int = 0
var expired: int = 0
var max_active: int = 0
var max_warnings: int = 0
var shape_casts: int = 0
var max_shape_casts_in_step: int = 0
var pieces_judged: int = 0
var interceptor_queries: int = 0
var puffs_shown: int = 0
var travel_clears: int = 0
var closes: int = 0
var refused_after_close: int = 0
var outcome_log: Array[Dictionary] = []


func setup(run_flow: RunFlow, actor: Node3D, judge_callable: Callable) -> void:
	flow = run_flow
	player = actor
	judge = judge_callable
	_read_player_capsule()
	if slots.is_empty():
		for index in range(MAX_PROJECTILES):
			var spit: Node3D = SpitScript.new()
			spit.name = "Spit%d" % index
			spit.set(&"slot", index)
			add_child(spit)
			slots.append(spit)
	if puffs.is_empty():
		for index in range(MAX_PUFFS):
			var puff := SpitArt.billboard(&"puff")
			puff.name = "Puff%d" % index
			puff.top_level = true
			add_child(puff)
			puffs.append(puff)
			_puff_life.append(0.0)


func _read_player_capsule() -> void:
	# The player's REAL hitbox (player.tscn CollisionShape3D capsule).
	if player == null or not is_instance_valid(player):
		return
	var shape_node := player.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape_node == null or not (shape_node.shape is CapsuleShape3D):
		return
	var capsule := shape_node.shape as CapsuleShape3D
	player_radius = capsule.radius
	player_height = capsule.height
	player_center_offset = shape_node.position.y


func capsule_axis() -> Vector2:
	# The capsule's inner axis (x = low, y = high) above the player's feet.
	var half := maxf(player_height * 0.5 - player_radius, 0.0)
	return Vector2(player_center_offset - half, player_center_offset + half)


func set_interceptor(value: RefCounted) -> void:
	interceptor = value


func is_live() -> bool:
	return not closed and flow != null and flow.is_playing() and not flow.secured


# ------------------------------------------------------------- warnings --

func try_begin_warning(holder: Node) -> bool:
	# A Bloated asks for one of the MAX_WARNINGS warning slots; the slot also
	# reserves its shot's pool slot. Idempotent while held.
	if not is_live():
		if closed:
			refused_after_close += 1
		warnings_refused += 1
		return false
	if holder == null or not is_instance_valid(holder) or not holder.is_inside_tree():
		warnings_refused += 1
		return false
	prune_warnings()
	var key := holder.get_instance_id()
	if _warnings.has(key):
		return true
	if _warnings.size() >= MAX_WARNINGS:
		warnings_refused += 1
		return false
	if active_count() + _warnings.size() >= MAX_PROJECTILES:
		pool_refused += 1
		warnings_refused += 1
		return false
	_warnings[key] = weakref(holder)
	warnings_granted += 1
	max_warnings = maxi(max_warnings, _warnings.size())
	return true


func end_warning(holder: Object) -> bool:
	if holder == null:
		return false
	if _warnings.erase(holder.get_instance_id()):
		warnings_released += 1
		return true
	return false


func holds_warning(holder: Object) -> bool:
	return holder != null and _warnings.has(holder.get_instance_id())


func warning_count() -> int:
	prune_warnings()
	return _warnings.size()


func prune_warnings() -> int:
	# Dead, freed or exited holders never keep a slot.
	var stale: Array[int] = []
	for key: Variant in _warnings:
		var node := (_warnings[key] as WeakRef).get_ref() as Node
		if node == null or not is_instance_valid(node) or not node.is_inside_tree() or node.get(&"is_dead") == true:
			stale.append(int(key))
	for key in stale:
		_warnings.erase(key)
	warnings_pruned += stale.size()
	return stale.size()


func _cancel_warnings() -> void:
	# Travel / close: every live holder drops its warning NOW (state, charge,
	# marker; cooldown), not at its next enemy tick. The dictionary is emptied
	# first, so a holder's own end_warning() call finds nothing left.
	var holders: Array[Node] = []
	for key: Variant in _warnings:
		var node := (_warnings[key] as WeakRef).get_ref() as Node
		if node != null and is_instance_valid(node):
			holders.append(node)
	_warnings.clear()
	for holder in holders:
		if holder.has_method(&"cancel_spit_warning"):
			holder.call(&"cancel_spit_warning")
			warnings_cancelled += 1


# ---------------------------------------------------------------- launch --

func launch(holder: Node, body_point: Vector3, spawn_point: Vector3, ground_point: Vector3, spec: Resource) -> bool:
	# The warning of `holder` completed: ONE lob leaves the REAL spawn point
	# for the FIXED ground point captured at the warning's start (see LAUNCH).
	# The holder's warning (and its reservation) ends here in every case.
	var held := end_warning(holder)
	if not is_live():
		if closed:
			refused_after_close += 1
		launches_refused += 1
		return false
	if not held or holder == null or not is_instance_valid(holder) or holder.get(&"is_dead") == true or spec == null:
		launches_refused += 1
		return false
	var ball_radius := float(spec.get(&"radius"))
	var lob := Kernel.solve_lob(spawn_point, ground_point + Vector3.UP * ball_radius, float(spec.get(&"speed")),
		float(spec.get(&"launch_angle_degrees")), float(spec.get(&"lifetime")), float(spec.get(&"max_distance")))
	if lob.is_empty():
		lob_refused += 1
		launches_refused += 1
		return false
	if not _spawn_clear(body_point, spawn_point, ball_radius):
		spawn_blocked += 1
		launches_refused += 1
		return false
	var spit := _free_slot()
	if spit == null:
		pool_refused += 1
		launches_refused += 1
		return false
	var attack: AttackContext = AttackContext.new(AttackContext.TEAM_ENEMY, holder.get_instance_id(), 0, DamageSource.NONE,
		true, true)
	spit.call(&"launch", self, lob, ball_radius, attack)
	launched += 1
	max_active = maxi(max_active, active_count())
	return true


func _space() -> PhysicsDirectSpaceState3D:
	if player == null or not is_instance_valid(player) or not player.is_inside_tree():
		return null
	return player.get_world_3d().direct_space_state


func _spawn_clear(body_point: Vector3, spawn_point: Vector3, ball_radius: float) -> bool:
	# The REAL ball from the body to the spawn point: no start overlap at
	# either end and no wall in between (three queries, launch only).
	var space := _space()
	if space == null:
		return false
	shape_casts += 3
	if Kernel.sphere_overlaps(space, _sphere_query, ball_radius, body_point) \
			or Kernel.sphere_overlaps(space, _sphere_query, ball_radius, spawn_point):
		return false
	return Kernel.sweep_sphere_world(space, _sphere_query, ball_radius, body_point, spawn_point) < 0.0


func _free_slot() -> Node3D:
	for spit in slots:
		if not bool(spit.get(&"active")):
			return spit
	return null


func active_count() -> int:
	var count := 0
	for spit in slots:
		if bool(spit.get(&"active")):
			count += 1
	return count


func reserved_count() -> int:
	return _warnings.size()


# ------------------------------------------------------------------- step --

func advance(delta: float) -> void:
	# One PLAYING physics step (Arena PHYSICS ORDER, after the passives).
	if not is_live():
		return
	var step := clampf(delta, 0.0, MAX_STEP)
	if step <= 0.0 or player == null or not is_instance_valid(player) or not player.is_inside_tree():
		return
	steps += 1
	prune_warnings()
	if not _player_prev.is_finite():
		_player_prev = player.global_position
	var casts_before := shape_casts
	for spit in slots:
		if not is_live():
			break
		if bool(spit.get(&"active")):
			spit.call(&"step_flight", step)
			if bool(spit.get(&"active")):
				spit.call(&"refresh_presentation")
	max_shape_casts_in_step = maxi(max_shape_casts_in_step, shape_casts - casts_before)
	_advance_puffs(step)
	if is_instance_valid(player):
		_player_prev = player.global_position


func resolve_segment(spit: Node3D, from: Vector3, to: Vector3, f0: float = 0.0, f1: float = 1.0) -> bool:
	# See EARLIEST CONTACT. [f0, f1] = this piece's slice of the step. true =
	# the spit flies on (commit the piece).
	if not is_live() or spit == null or not bool(spit.get(&"active")):
		return false
	pieces_judged += 1
	var attack: AttackContext = spit.get(&"context")
	var spit_radius := float(spit.get(&"radius"))
	# World: the real sphere of the ball.
	shape_casts += 1
	var wall_t := Kernel.sweep_sphere_world(_space(), _sphere_query, spit_radius, from, to)
	# Player: the real capsule on this slice.
	var player_t := player_toi(from, to, spit_radius, f0, f1)
	# Shield: only an interceptable ENEMY flight while the interceptor is armed.
	var shield := Vector2(Kernel.NO_HIT, -1.0)
	if attack != null and attack.may_be_intercepted() and interceptor != null \
			and bool(interceptor.call(&"is_armed")):
		interceptor_queries += 1
		shield = interceptor.call(&"earliest_intercept", from, to, spit_radius, f0, f1)
	# Pick the earliest; a refused claim drops the shield candidate.
	for _attempt in range(2):
		var shield_t := shield.x
		var wall_first := wall_t >= 0.0 and (shield_t < 0.0 or wall_t <= shield_t) and (player_t < 0.0 or wall_t <= player_t)
		if wall_first:
			var point := Kernel.lerp_point(from, to, wall_t)
			var ground_limit := float(spit.get(&"ground_y")) + spit_radius + GROUND_TOLERANCE
			release(spit, OUTCOME_GROUND if to.y < from.y and point.y <= ground_limit else OUTCOME_WALL, point)
			return false
		var shield_first := shield_t >= 0.0 and (player_t < 0.0 or shield_t <= player_t)
		if shield_first:
			var point := Kernel.lerp_point(from, to, shield_t)
			if bool(interceptor.call(&"claim_block", attack.flight_id, int(shield.y), point)):
				blocked += 1
				release(spit, OUTCOME_BLOCK, point)
				return false
			block_claims_refused += 1
			shield = Vector2(Kernel.NO_HIT, -1.0)
			continue
		if player_t >= 0.0:
			_hit_player(spit, Kernel.lerp_point(from, to, player_t))
			return false
		return true
	return true


func player_toi(from: Vector3, to: Vector3, spit_radius: float, f0: float = 0.0, f1: float = 1.0) -> float:
	# The REAL capsule (rounded caps) whose feet move along THIS slice [f0, f1]
	# of the player's step motion (previous -> current position).
	if player == null or not is_instance_valid(player):
		return Kernel.NO_HIT
	var now := player.global_position
	var before := _player_prev if _player_prev.is_finite() else now
	var axis := capsule_axis()
	return Kernel.sweep_capsule_toi(from, to, before.lerp(now, clampf(f0, 0.0, 1.0)), before.lerp(now, clampf(f1, 0.0, 1.0)),
		axis.x, axis.y, player_radius + spit_radius)


func _hit_player(spit: Node3D, point: Vector3) -> void:
	# The physical contact consumes this spit ONCE, whatever the judge says.
	player_contacts += 1
	spit.set(&"judging", true)
	var accepted := false
	if judge.is_valid():
		accepted = bool(judge.call(spit))
	if accepted:
		judged_accepted += 1
	# The judge may have ended the run (close() already released every slot).
	release(spit, OUTCOME_PLAYER, point)


func release(spit: Node3D, outcome: StringName, point: Vector3) -> void:
	if spit == null or not bool(spit.get(&"active")):
		return
	if outcome == OUTCOME_EXPIRED:
		expired += 1
	elif outcome == OUTCOME_WALL:
		wall_stops += 1
	elif outcome == OUTCOME_GROUND:
		ground_stops += 1
	var attack: AttackContext = spit.get(&"context")
	outcome_log.append({"outcome": outcome, "point": point, "flight": attack.flight_id if attack != null else 0,
		"source": attack.source_id if attack != null else 0, "slot": int(spit.get(&"slot")),
		"travelled": float(spit.get(&"travelled")), "age": float(spit.get(&"age")),
		"generation": int(spit.get(&"generation"))})
	if outcome_log.size() > 32:
		outcome_log.remove_at(0)
	spit.call(&"deactivate")
	if (outcome == OUTCOME_WALL or outcome == OUTCOME_GROUND or outcome == OUTCOME_PLAYER) and not closed:
		_show_puff(point)


# ----------------------------------------------------------------- puffs --

func _show_puff(point: Vector3) -> void:
	# A short pixel puff (presentation only): the oldest of MAX_PUFFS reused.
	if puffs.is_empty() or not point.is_finite():
		return
	var index := _puff_next
	_puff_next = (_puff_next + 1) % puffs.size()
	var puff := puffs[index]
	puff.global_position = point
	puff.scale = Vector3.ONE * 0.7
	puff.modulate = Color(1, 1, 1, 1)
	puff.visible = true
	_puff_life[index] = PUFF_SECONDS
	puffs_shown += 1


func _advance_puffs(step: float) -> void:
	for index in range(puffs.size()):
		if _puff_life[index] <= 0.0:
			continue
		_puff_life[index] = maxf(_puff_life[index] - step, 0.0)
		var left := _puff_life[index] / PUFF_SECONDS
		var puff := puffs[index]
		puff.scale = Vector3.ONE * (0.7 + 0.8 * (1.0 - left))
		puff.modulate = Color(1, 1, 1, left)
		puff.visible = left > 0.0


func visible_puffs() -> int:
	var count := 0
	for puff in puffs:
		if puff.visible:
			count += 1
	return count


# -------------------------------------------------------------- lifecycle --

func _drop_everything() -> void:
	for spit in slots:
		if bool(spit.get(&"active")):
			spit.call(&"deactivate")
	for index in range(puffs.size()):
		_puff_life[index] = 0.0
		puffs[index].visible = false
	_cancel_warnings()
	_player_prev = Vector3.INF


func clear_for_travel() -> void:
	travel_clears += 1
	_drop_everything()


func close() -> void:
	if closed:
		return
	closed = true
	closes += 1
	_drop_everything()


func _exit_tree() -> void:
	close()


func visible_nodes() -> Array[Node3D]:
	var result: Array[Node3D] = []
	for spit in slots:
		if spit.visible:
			result.append(spit)
	return result


func projectile_records() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for spit in slots:
		if bool(spit.get(&"active")):
			var attack: AttackContext = spit.get(&"context")
			result.append({"slot": int(spit.get(&"slot")), "position": spit.global_position,
				"direction": spit.get(&"direction"), "velocity": spit.call(&"velocity"),
				"target": spit.get(&"lob_target"), "flight_time": float(spit.get(&"lob_time")),
				"gravity": float(spit.get(&"lob_gravity")), "rise": float(spit.get(&"lob_rise")),
				"age": float(spit.get(&"age")), "travelled": float(spit.get(&"travelled")),
				"lifetime": float(spit.get(&"lifetime")), "flight": attack.flight_id if attack != null else 0,
				"source": attack.source_id if attack != null else 0, "generation": int(spit.get(&"generation"))})
	return result


func snapshot() -> Dictionary:
	return {"closed": closed, "active": active_count(), "warnings": _warnings.size(), "steps": steps,
		"warnings_granted": warnings_granted, "warnings_refused": warnings_refused,
		"warnings_released": warnings_released, "warnings_pruned": warnings_pruned,
		"warnings_cancelled": warnings_cancelled, "pool_refused": pool_refused, "launched": launched,
		"launches_refused": launches_refused, "lob_refused": lob_refused, "spawn_blocked": spawn_blocked,
		"wall_stops": wall_stops, "ground_stops": ground_stops, "blocked": blocked,
		"block_claims_refused": block_claims_refused, "player_contacts": player_contacts,
		"judged_accepted": judged_accepted, "expired": expired, "max_active": max_active,
		"max_warnings": max_warnings, "shape_casts": shape_casts, "max_shape_casts_in_step": max_shape_casts_in_step,
		"pieces_judged": pieces_judged, "interceptor_queries": interceptor_queries, "puffs_shown": puffs_shown,
		"puffs_visible": visible_puffs(), "travel_clears": travel_clears, "closes": closes,
		"refused_after_close": refused_after_close, "pool_size": slots.size(), "puff_pool": puffs.size()}
