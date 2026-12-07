extends "res://scripts/ultimates/effects/ultimate_effect.gd"

# ---------------------------------------------------------------------------
# CROSSFIRE (first Scattergunner Ultimate). A 10 s weapon modifier.
#
#   - exactly ONE extra pattern per ACCEPTED REGULAR trigger (Player
#     trigger_fired: a valid trigger pull after the normal salvo left; never
#     per pellet, never for the Double Blast follow-up, never on a blocked,
#     paused or disabled attempt)
#   - four side arms (-90, -45, +45, +90 degrees from the aim), ONE bounded
#     projectile each; together 1 D of extra budget per trigger, i.e.
#     0.25 D per arm. D is the shotgun's TOTAL trigger budget frozen at
#     activation (never per pellet)
#   - an arm stops at its first enemy (no pierce, no ricochet, no knockback,
#     no Heavy Impact, no Powder Mark, no Shrapnel, no crit) or at a wall,
#     and expires after arm_range metres; one world+enemy ray per arm and
#     physics step (Ultimate-owned records, never a regular Bullet)
#   - caps: max_live_arms simultaneous arms, max_spawns_per_step new arms per
#     physics step; anything beyond is refused and counted
#   - the normal salvo is untouched (same Bullets, same payload, same procs)
# Damage kind ULTIMATE. Arms in flight end with the window (no damage).
# ---------------------------------------------------------------------------

const BODY := preload("res://scripts/physics/body_contacts.gd")
const MAX_SWEEPS := 3

var per_arm_damage: float = 0.0
var _arms: Array[Dictionary] = []
var _spawned_this_step: int = 0
var _ray := PhysicsRayQueryParameters3D.new()
# Diagnostics.
var triggers_seen: int = 0
var follow_ups_ignored: int = 0
var arms_spawned: int = 0
var arms_refused: int = 0
var arm_hits: int = 0
var arm_walls: int = 0
var arm_expired: int = 0
var max_live_seen: int = 0
var max_spawned_step: int = 0


func _init() -> void:
	super(Catalog.CROSSFIRE)
	_ray.collision_mask = BODY.WORLD | BODY.ENEMY_HIT
	_ray.collide_with_areas = false
	_ray.collide_with_bodies = true
	_ray.hit_from_inside = true


func begin(ctx: UltimateContext) -> void:
	super.begin(ctx)
	var angles: Array = tuning["arm_angles"]
	per_arm_damage = float(tuning["trigger_budget_d"]) * reference_damage / float(maxi(1, angles.size()))
	_spawned_this_step = 0
	ctx.play(Catalog.sfx(id))


func on_trigger(origin: Vector3, aim: Vector3, payload: AttackPayload, ctx: UltimateContext) -> void:
	if not active or payload == null or not ctx.is_live():
		return
	if payload.is_follow_up:
		follow_ups_ignored += 1
		return
	triggers_seen += 1
	var flat := Vector3(aim.x, 0.0, aim.z)
	if flat.length_squared() < 0.0001:
		return
	flat = flat.normalized()
	for angle: Variant in tuning["arm_angles"]:
		if _arms.size() >= int(tuning["max_live_arms"]) or _spawned_this_step >= int(tuning["max_spawns_per_step"]):
			arms_refused += 1
			continue
		var heading := flat.rotated(Vector3.UP, deg_to_rad(float(angle)))
		var node := Visuals.make(ctx.effects, Visuals.KIND_ARM, Visuals.KIND_ARM, _next_order())
		var excluded: Array[RID] = []
		_arms.append({"position": origin, "direction": heading, "left": float(tuning["arm_range"]),
			"node": node, "excluded": excluded})
		if node != null:
			node.global_transform = Transform3D(Basis.looking_at(heading, Vector3.UP), origin)
		_spawned_this_step += 1
		arms_spawned += 1
	max_live_seen = maxi(max_live_seen, _arms.size())
	max_spawned_step = maxi(max_spawned_step, _spawned_this_step)


func advance(delta: float, ctx: UltimateContext) -> void:
	_spawned_this_step = 0
	if not active:
		return
	remaining -= delta
	var space := ctx.space()
	var speed := float(tuning["arm_speed"])
	for index in range(_arms.size() - 1, -1, -1):
		if not ctx.is_live():
			return
		if _step_arm(_arms[index], speed * delta, space, ctx):
			Visuals.release(_arms[index].get("node", null))
			_arms.remove_at(index)
	if remaining <= 0.000001:
		finish(ctx)


func _step_arm(arm: Dictionary, distance: float, space: PhysicsDirectSpaceState3D, ctx: UltimateContext) -> bool:
	# Returns true when the arm is spent (hit, wall or range end).
	var from: Vector3 = arm["position"]
	var heading: Vector3 = arm["direction"]
	var step := minf(distance, float(arm["left"]))
	var to := from + heading * step
	if space != null:
		var excluded: Array[RID] = arm["excluded"]
		for sweep in range(MAX_SWEEPS):
			_ray.from = from
			_ray.to = to
			_ray.exclude = excluded
			queries_issued += 1
			var hit := space.intersect_ray(_ray)
			if hit.is_empty():
				break
			var collider := hit.get("collider") as Node3D
			if collider == null or not collider.has_method("take_attributed_hit"):
				arm_walls += 1
				return true
			if not usable(collider, from.y - EYE_HEIGHT):
				excluded.append(hit["rid"])
				continue
			arm_hits += 1
			ctx.strike(collider, per_arm_damage, DamageSource.ULTIMATE)
			return true
	arm["position"] = to
	arm["left"] = float(arm["left"]) - step
	var node: Variant = arm.get("node", null)
	if Visuals.alive(node):
		(node as Node3D).global_position = to
	if float(arm["left"]) <= 0.0001:
		arm_expired += 1
		return true
	return false


func live_arm_count() -> int:
	return _arms.size()


func finish(ctx: UltimateContext) -> void:
	super.finish(ctx)
	_clear_visuals()


func _clear_visuals() -> void:
	for arm in _arms:
		Visuals.release(arm.get("node", null))
	_arms.clear()


func owned_visuals() -> Array[MeshInstance3D]:
	var nodes: Array = []
	for arm in _arms:
		nodes.append(arm.get("node", null))
	return collect_visuals(nodes)


func snapshot() -> Dictionary:
	var data := super.snapshot()
	data.merge({"per_arm_damage": per_arm_damage, "live_arms": _arms.size(), "triggers_seen": triggers_seen,
		"follow_ups_ignored": follow_ups_ignored, "arms_spawned": arms_spawned, "arms_refused": arms_refused,
		"arm_hits": arm_hits, "arm_walls": arm_walls, "arm_expired": arm_expired, "max_live_seen": max_live_seen,
		"max_spawned_step": max_spawned_step})
	return data
