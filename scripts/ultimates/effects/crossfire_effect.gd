extends "res://scripts/ultimates/effects/ultimate_effect.gd"

# ---------------------------------------------------------------------------
# CROSSFIRE (first Scattergunner Ultimate). A 10 s weapon modifier with
# IMMEDIATE hits and an IMPACT CLUSTER of crossing shots (user
# clarification: a cluster at the real impact, not a screen-wide
# perpendicular ladder from the muzzle). All numbers: UltimateCatalog
# TUNING[CROSSFIRE].
#
# 1) INSTANT PRIMARY (the aimed hit)
#   While the window runs every pellet the weapon spawns (CombatController.
#   spawn_bullet -> on_shot_spawned, which runs BEFORE the trigger's notice)
#   resolves its WHOLE flight in the call it was fired in (bullet.gd
#   resolve_instant): the same ray sweep, hit ids, Pierce / Ricochet budgets,
#   crit, knockback, Heavy Impact, Powder Mark, Shrapnel and note_direct_hit
#   as a flying pellet, DamageSource.PROJECTILE, no weapon range (live_reach).
#   It is the SAME pellet object, so its damage can never land twice.
#   HOLD (guaranteed aim, user requirement: "aiming at an unobstructed damageable
#   enemy and pulling the trigger must hit it immediately, even in a crowd"):
#   the pellets of a REGULAR trigger are spawned by Player._fire_trigger_volley
#   (trigger_volley_open), whose trigger_fired notice is guaranteed to follow
#   in the SAME call. They are held (no motion, no damage) until that notice.
#   AIM SNAPSHOT (at the notice, BEFORE any pellet deals damage): ONE aim ray
#   along the trigger's OWN aim (world + enemy layers, the first valid
#   obstruction; dead / immune bodies skipped, at most MAX_AIM_SWEEPS sweeps),
#   so the aimed body and the REAL impact point are captured even when a
#   pellet then kills it.
#   AIM CARRIER: if the snapshot found an enemy, the held pellet whose heading
#   is nearest the aim (the centre pellet of every legal odd-count shotgun
#   fan; the first of equals otherwise) flies FIRST, along the aim ray itself
#   (its own resolve_instant sweep, Pierce / budgets, crit, procs, damage).
#   Then every other held pellet resolves normally in spawn order. An aimed
#   body straddled by the spread, or flanked by enemies on every side pellet,
#   therefore always takes one pellet, and the trigger's damage stays the
#   normal sum of its pellets: no added shot, no target off the aim ray.
#   Walls and nearer bodies on the aim are the aim's first obstruction, so
#   nothing behind them is ever carried to.
#   ROBUSTNESS ONLY (never a real trigger): a regular pellet spawned outside
#   _fire_trigger_volley (a configured fixture spawn) resolves at once, its
#   snapshot taken from the live aim before its damage; at a later notice the
#   old unused-hit hand-over (bullet.gd carry_to) may still apply. A held
#   salvo whose notice never came resolves at the next payload / step / the
#   window's end (held_flushed); a cancellation drops held pellets WITHOUT
#   damage (held_released).
#   Double Blast follow-up pellets resolve at once (no snapshot, no cluster).
#
# 2) IMPACT CLUSTER (the crossing shots; kind ULTIMATE)
#   At most ONE per accepted REGULAR trigger (never per pellet, never for the
#   follow-up, never recursive). If the aimed target really took a pellet of
#   this trigger, the cluster forms at the REAL impact point P (where the aim
#   ray met that body, captured before any damage, so a lethal hit still has
#   it): cross_layers finite straight lines; line k runs along the aim turned
#   by line_angles[k] degrees, shifted line_offsets[k] metres (<= 1 m) sideways,
#   line_half_length metres to each side of its centre. Every line is
#   wall-clipped: one ray P -> its centre (an offset line whose centre lies
#   behind a wall is not emitted) and one ray per side. HITS: ONE bounded pass
#   over at most max_scan live enemies; a usable body (the aimed target
#   EXCLUDED) whose centre projects onto a line's clipped extent within
#   tracer_radius + body radius is a candidate, ONE entry per body however
#   many lines touch it (ledger_repeats counts the extra touches). Nearest to
#   P first (ties by instance id), each confirmed by a line-of-sight ray from
#   its nearest line point (at most max_occlusion_rays; a blocked body is
#   refused), the first max_hits_per_trigger take hit_d x D ONCE. Budget per
#   trigger: 12 x 0.3 D = 3.6 D (D = the shotgun's TOTAL trigger budget at
#   activation). No crit, knockback, procs, bleed or charge.
#   MISS (the aim ray met a wall, nothing, or the aimed body took no pellet):
#   the same lines are SHOWN around the point miss_distance metres ahead (the
#   first wall on the aim clips it) and fizzle: no secondary damage, no
#   invented target.
#   Rays per trigger: aim <= MAX_AIM_SWEEPS, lines <= 3 x cross_layers,
#   occlusion <= max_occlusion_rays (see max_rays_trigger).
#
# PRESENTATION AND AUDIO (bounded; UltimatePixelFx)
#   One tiled tracer per real straight leg of a pellet that struck (to its
#   real end); a pellet that struck nothing draws its leg only up to
#   miss_distance (it dissipates there; its real ray was unlimited). At most
#   max_forward_tracers per trigger. The cluster: one stepped tracer per
#   emitted line, a glint on P and glints where lines cross (spawn_cross_
#   cluster), a glint on every secondary hit. Everything fades in 0.25 s.
#   AUDIO unchanged: the activation cue once; per trigger ONLY the normal
#   shotgun report.
#
# LIFECYCLE
#   Nothing is held or in flight: every pellet resolves in its own spawn call;
#   the per-trigger pellet list (ids + struck ids, at most MAX_PENDING) and
#   the aim snapshot only live until that trigger's notice and are cleared by
#   the next payload, the window's end and every cancellation. After any
#   strike the effect re-checks `active` / is_live() and touches nothing more
#   when the run ended.
# ---------------------------------------------------------------------------

const MAX_PENDING := 32
const MAX_AIM_SWEEPS := 8
const ENEMY_LAYER := 4
const WORLD_LAYER := 1
const WALL_BACKOFF := 0.05

var hit_damage: float = 0.0
var _reach_frame: int = -1
var _reach: float = 0.0
var _forward_attack: int = 0
var _forward_drawn: int = 0
var _last_layers: Array[Dictionary] = []
var _last_forward: Array[Dictionary] = []
var _last_impact: Dictionary = {}
# The current regular trigger: {id (bullet), struck (Array[int]), direction}
# per pellet, its payload's instance id and the aim snapshot.
var _pellets: Array[Dictionary] = []
# Bullet ids of the notified trigger's HELD pellets still to resolve.
var _held: Array[int] = []
var _trigger_payload: int = 0
var _snapshot: Dictionary = {}
var _aim_params := PhysicsRayQueryParameters3D.new()
# Diagnostics.
var triggers_seen: int = 0
var triggers_unfed: int = 0
var follow_ups_ignored: int = 0
var volleys_resolved: int = 0
var primary_hits: int = 0
var misses: int = 0
var carriers_aligned: int = 0
var carriers_flown: int = 0
var carriers_missing: int = 0
var late_carries: int = 0
var pellets_held: int = 0
var held_flushed: int = 0
var held_released: int = 0
var snapshots_taken: int = 0
var max_pending_seen: int = 0
var layers_emitted: int = 0
var layers_blocked: int = 0
var side_rays: int = 0
var cross_hits: int = 0
var cross_damage: float = 0.0
var ledger_repeats: int = 0
var cap_refusals: int = 0
var occlusion_refusals: int = 0
var lane_walls: int = 0
var pellets_resolved: int = 0
var pellet_hits: int = 0
var forward_tracers: int = 0
var tracers_refused: int = 0
var ricochet_legs: int = 0
var max_legs_pellet: int = 0
var scans_truncated: int = 0
var max_scan_seen: int = 0
var max_group_hits: int = 0
var max_reach_seen: float = 0.0
var max_rays_trigger: int = 0


func _init() -> void:
	super(Catalog.CROSSFIRE)
	_aim_params.collide_with_areas = false
	_aim_params.collide_with_bodies = true
	_aim_params.collision_mask = WORLD_LAYER | ENEMY_LAYER
	_aim_params.hit_from_inside = true


func begin(ctx: UltimateContext) -> void:
	super.begin(ctx)
	hit_damage = float(tuning["hit_d"]) * reference_damage
	_reach_frame = -1
	_forward_attack = 0
	_forward_drawn = 0
	_last_layers.clear()
	_last_forward.clear()
	_last_impact = {}
	_forget_trigger()
	_held.clear()
	ctx.play(Catalog.sfx(id))


func trigger_budget() -> float:
	# The documented maximum extra damage of ONE trigger (targets x hit).
	return float(int(tuning["max_hits_per_trigger"])) * hit_damage


func advance(delta: float, ctx: UltimateContext) -> void:
	if not active:
		return
	# Robustness only: nothing is ever held across a physics step by a real
	# trigger (see HOLD); a stale held salvo resolves now.
	_flush_held(ctx)
	if not active:
		return
	remaining -= delta
	if remaining <= 0.000001:
		finish(ctx)


# ------------------------------------------------------------------ range --

func live_reach(origin: Vector3, ctx: UltimateContext) -> float:
	# The pellets' ray length ("no weapon range"): the farthest live enemy plus
	# reach_margin, at least min_reach, at most the float-safety safe_reach.
	# One bounded pass, cached for the physics frame.
	var frame := Engine.get_physics_frames()
	if frame == _reach_frame and _reach > 0.0:
		return _reach
	var safe := float(tuning["safe_reach"])
	var farthest := 0.0
	var scanned := 0
	var truncated := false
	if ctx.enemies != null:
		for child in ctx.enemies.get_children():
			if scanned >= int(tuning["max_scan"]):
				truncated = true
				break
			scanned += 1
			var enemy := child as Node3D
			if enemy == null or enemy.get("is_dead") == true:
				continue
			var distance := flat_distance(enemy.global_position, origin) + body_radius(enemy)
			if is_finite(distance):
				farthest = maxf(farthest, distance)
	max_scan_seen = maxi(max_scan_seen, scanned)
	var reach := clampf(farthest + float(tuning["reach_margin"]), float(tuning["min_reach"]), safe)
	if truncated or not is_finite(reach):
		scans_truncated += 1
		reach = safe
	_reach_frame = frame
	_reach = reach
	max_reach_seen = maxf(max_reach_seen, reach)
	return reach


# ---------------------------------------------------------- instant primary --

func on_shot_spawned(bullet: Node3D, origin: Vector3, _direction: Vector3, payload: AttackPayload, ctx: UltimateContext) -> void:
	if not active or bullet == null or not is_instance_valid(bullet) or not bullet.has_method(&"resolve_instant") \
			or not ctx.is_live():
		return
	# Crossfire is an instant fan. Keep the angular sweep and the miss
	# distance centred on the shooter even when ordinary bullets launch
	# farther along the barrel. No visible projectile takes this path.
	if payload != null and payload.shooter_eye.is_finite():
		origin = payload.shooter_eye
		bullet.global_position = origin
	var regular := payload != null and not payload.is_follow_up
	if regular and payload.get_instance_id() != _trigger_payload:
		# A NEW regular trigger. A held salvo that never received its notice
		# (robustness only, see HOLD) resolves first, before anything new.
		_flush_held(ctx)
		if not active:
			return
		_forget_trigger()
		_trigger_payload = payload.get_instance_id()
	var heading: Vector3 = bullet.get("direction")
	var key := bullet.get_instance_id()
	if regular and _pellets.size() < MAX_PENDING and _trigger_open(ctx):
		# HOLD: a pellet of a REGULAR trigger (Player._fire_trigger_volley) waits
		# for that trigger's notice, which follows in this very call; it neither
		# moves nor deals damage meanwhile (see AIM CARRIER).
		bullet.set_physics_process(false)
		var none: Array[int] = []
		_pellets.append({"id": key, "struck": none, "direction": heading, "origin": origin, "held": true})
		max_pending_seen = maxi(max_pending_seen, _pellets.size())
		pellets_held += 1
		return
	# IMMEDIATE: a Double Blast follow-up, or (robustness / configured fixture
	# only) a regular pellet spawned outside a trigger: snapshot the live aim
	# before the first such pellet deals damage, then resolve it now.
	if regular and _snapshot.is_empty():
		_take_snapshot(origin, ctx.aim(), ctx)
	var struck := _resolve(bullet, origin, payload, ctx)
	if not active:
		return
	if regular and _pellets.size() < MAX_PENDING:
		_pellets.append({"id": key, "struck": struck, "direction": heading, "origin": origin, "held": false})
		max_pending_seen = maxi(max_pending_seen, _pellets.size())


func _trigger_open(ctx: UltimateContext) -> bool:
	# true while the Player spawns a REGULAR trigger's salvo (its notice is
	# guaranteed to follow in the same call; see player.gd _fire_trigger_volley).
	return ctx.player != null and is_instance_valid(ctx.player) and ctx.player.get(&"trigger_volley_open") == true


func _take_snapshot(origin: Vector3, aim: Vector3, ctx: UltimateContext) -> void:
	# AIM SNAPSHOT: the first valid obstruction on `aim`, before any damage.
	var flat := Vector3(aim.x, 0.0, aim.z)
	var space := ctx.space()
	if space == null or not origin.is_finite() or flat.length_squared() < 0.0001 or not flat.is_finite():
		return
	flat = flat.normalized()
	_snapshot = _aim_ray(space, origin, flat, live_reach(origin, ctx))
	_snapshot["aim"] = flat
	_snapshot["origin"] = origin
	snapshots_taken += 1


func _resolve_held(record: Dictionary, payload: AttackPayload, ctx: UltimateContext) -> Array[int]:
	# Resolves ONE held pellet (removing it from _held first).
	var bullet_instance_id := int(record["id"])
	_held.erase(bullet_instance_id)
	record["held"] = false
	var none: Array[int] = []
	var bullet := instance_from_id(bullet_instance_id) as Node3D
	if bullet == null or not is_instance_valid(bullet):
		return none
	return _resolve(bullet, record["origin"] as Vector3, payload, ctx)


func _flush_held(ctx: UltimateContext) -> void:
	# ROBUSTNESS ONLY (never reached by a real trigger, whose notice always
	# follows its salvo in the same call): held pellets whose notice never came
	# resolve normally, without aim carrier or cluster.
	for record: Dictionary in _pellets.duplicate():
		if not bool(record["held"]):
			continue
		held_flushed += 1
		_held.append(int(record["id"]))
		var bullet := instance_from_id(int(record["id"])) as Node3D
		var payload: AttackPayload = null
		if bullet != null and is_instance_valid(bullet):
			payload = bullet.get(&"payload") as AttackPayload
		record["struck"] = _resolve_held(record, payload, ctx)
		if not active:
			return


func _release_held() -> void:
	# Cancellation: held pellets are dropped WITHOUT damage (the run ended).
	for record in _pellets:
		if bool(record["held"]):
			_held.append(int(record["id"]))
	for bullet_instance_id in _held:
		var bullet := instance_from_id(bullet_instance_id) as Node3D
		if bullet != null and is_instance_valid(bullet) and not bullet.is_queued_for_deletion():
			bullet.queue_free()
			held_released += 1
	_held.clear()


func _resolve(bullet: Node3D, origin: Vector3, payload: AttackPayload, ctx: UltimateContext) -> Array[int]:
	# Resolves ONE accepted pellet now; returns the instance ids it struck.
	var struck_ids: Array[int] = []
	if bullet == null or not is_instance_valid(bullet) or bullet.is_queued_for_deletion():
		return struck_ids
	var hits_before := int(bullet.get("hit_count"))
	bullet.call(&"resolve_instant", live_reach(origin, ctx))
	pellets_resolved += 1
	if not is_instance_valid(bullet):
		return struck_ids
	var struck_log: Array[int] = bullet.get("hit_log")
	struck_ids.assign(struck_log)
	var struck := int(bullet.get("hit_count")) > hits_before
	if struck:
		pellet_hits += 1
	var legs := PackedVector3Array()
	var recorded: Variant = bullet.get(&"instant_legs")
	if recorded is PackedVector3Array:
		legs = recorded
	var leg_total := legs.size() >> 1
	max_legs_pellet = maxi(max_legs_pellet, leg_total)
	ricochet_legs += maxi(leg_total - 1, 0)
	if not active:
		# The pellet's kill ended the run: everything is already cleared.
		return struck_ids
	var attack_id := payload.attack_id if payload != null else 0
	if attack_id != _forward_attack:
		_forward_attack = attack_id
		_forward_drawn = 0
		_last_forward.clear()
	var fx := pixel()
	var cap := int(tuning["max_forward_tracers"])
	var fizzle := float(tuning["miss_distance"])
	for leg in range(leg_total):
		if _forward_drawn >= cap:
			tracers_refused += 1
			continue
		_forward_drawn += 1
		forward_tracers += 1
		var leg_from := legs[leg * 2]
		var leg_to := legs[leg * 2 + 1]
		var drawn_to := leg_to
		if not struck and flat_distance(leg_from, leg_to) > fizzle:
			# Presentation only: a pellet that struck nothing dissipates here.
			var span := leg_to - leg_from
			span.y = 0.0
			drawn_to = leg_from + span.normalized() * fizzle
		_last_forward.append({"from": leg_from, "to": drawn_to, "real_to": leg_to, "struck": struck, "leg": leg,
			"legs": leg_total, "pellet": pellets_resolved})
		if fx != null:
			fx.spawn_tracer(leg_from, drawn_to, ctx.aim() if leg == 0 else Vector3.ZERO)
	return struck_ids


func _forget_trigger() -> void:
	_pellets.clear()
	_trigger_payload = 0
	_snapshot = {}


# ----------------------------------------------------------- the trigger --

func on_trigger(origin: Vector3, aim: Vector3, payload: AttackPayload, ctx: UltimateContext) -> void:
	if not active or payload == null or not ctx.is_live():
		return
	if payload.is_follow_up:
		follow_ups_ignored += 1
		return
	if payload.shooter_eye.is_finite():
		origin = payload.shooter_eye
	var pellets: Array[Dictionary] = []
	var aimed: Dictionary = {}
	if _trigger_payload == payload.get_instance_id():
		pellets.assign(_pellets)
		aimed = _snapshot
	else:
		# Robustness: another trigger's stale held salvo is never stranded.
		_flush_held(ctx)
		if not active:
			return
	_forget_trigger()
	# From here the held pellets of THIS trigger live in _held only (a cancel
	# inside a strike below drops the rest without damage).
	for pellet in pellets:
		if bool(pellet["held"]):
			_held.append(int(pellet["id"]))
	var flat := Vector3(aim.x, 0.0, aim.z)
	var space := ctx.space()
	if pellets.is_empty():
		# No pellet of this trigger entered the world: nothing to deliver.
		triggers_unfed += 1
		return
	if flat.length_squared() < 0.0001 or not flat.is_finite() or not origin.is_finite() or space == null:
		# Degenerate notice: the held pellets still resolve normally.
		for pellet in pellets:
			if bool(pellet["held"]):
				pellet["struck"] = _resolve_held(pellet, payload, ctx)
				if not active:
					return
		return
	flat = flat.normalized()
	triggers_seen += 1
	var rays_before := queries_issued
	var snapshot_aim: Vector3 = aimed.get("aim", Vector3.ZERO)
	if aimed.is_empty() or snapshot_aim.dot(flat) < 0.9999:
		# AIM SNAPSHOT of the trigger's OWN aim, before any held pellet strikes.
		_take_snapshot(origin, flat, ctx)
		aimed = _snapshot
		_snapshot = {}
	var target_id := int(aimed.get("enemy", 0))
	# AIM CARRIER: the held pellet nearest the aim flies FIRST, along the aim
	# ray itself (its own sweep, budgets and damage), so a reachable aimed body
	# takes it before any other pellet of the trigger can be spent elsewhere.
	if target_id != 0:
		var carrier := _carrier_of(pellets, flat)
		if carrier >= 0:
			var record: Dictionary = pellets[carrier]
			var bullet := instance_from_id(int(record["id"])) as Node3D
			if bullet != null and is_instance_valid(bullet):
				var heading: Vector3 = record["direction"]
				if Vector3(heading.x, 0.0, heading.z).normalized().dot(flat) < 0.99999:
					bullet.set(&"direction", flat)
					carriers_aligned += 1
				carriers_flown += 1
			record["struck"] = _resolve_held(record, payload, ctx)
			if not active:
				return
	# Every other held pellet resolves normally, in spawn order.
	for pellet in pellets:
		if bool(pellet["held"]):
			pellet["struck"] = _resolve_held(pellet, payload, ctx)
			if not active:
				return
	if not ctx.is_live():
		return
	var primary := false
	if target_id != 0:
		for pellet in pellets:
			primary = primary or (pellet["struck"] as Array).has(target_id)
		if not primary:
			# ROBUSTNESS ONLY: pellets resolved before this notice (a configured
			# spawn outside a trigger) may hand an unused hit over (_carry).
			primary = _carry(pellets, target_id, flat, aimed["point"] as Vector3, origin)
			if not active:
				return
		if not ctx.is_live():
			return
	var impact: Vector3
	if primary:
		primary_hits += 1
		impact = aimed["point"]
	else:
		misses += 1
		# Stop just short of the first obstruction, so the fizzle lines' own
		# wall rays start in open space and are clipped by that wall too.
		impact = origin + flat * maxf(minf(float(tuning["miss_distance"]), float(aimed.get("distance", INF)) - WALL_BACKOFF), 0.0)
	_cluster(impact, flat, target_id, primary, space, ctx)
	max_rays_trigger = maxi(max_rays_trigger, queries_issued - rays_before)
	volleys_resolved += 1


func _aim_ray(space: PhysicsDirectSpaceState3D, origin: Vector3, flat: Vector3, reach: float) -> Dictionary:
	# The FIRST valid obstruction on the aim line (see INSTANT PRIMARY):
	# {distance, point, enemy (instance id) | wall}. {distance: INF} = clear.
	var excluded: Array[RID] = []
	_aim_params.from = origin
	_aim_params.to = origin + flat * reach
	for sweep in range(MAX_AIM_SWEEPS):
		_aim_params.exclude = excluded
		queries_issued += 1
		var hit := space.intersect_ray(_aim_params)
		if hit.is_empty():
			break
		var collider := hit.get("collider") as Node
		var point: Vector3 = hit.get("position", origin)
		if collider != null and not collider.has_method(&"take_hit"):
			return {"distance": flat_distance(origin, point), "point": point, "wall": true}
		var enemy := collider as Node3D
		if enemy == null or not usable(enemy, origin.y - float(tuning["shot_height"])):
			excluded.append(hit.get("rid", RID()) as RID)
			continue
		return {"distance": flat_distance(origin, point), "point": point, "enemy": enemy.get_instance_id()}
	return {"distance": INF}


func _carrier_of(pellets: Array[Dictionary], flat: Vector3) -> int:
	# The HELD pellet whose heading is nearest the aim (the first of equals);
	# -1 when none is held.
	var best := -1
	var best_dot := -2.0
	for index in range(pellets.size()):
		if not bool(pellets[index]["held"]):
			continue
		var heading: Vector3 = pellets[index]["direction"]
		var dot := Vector3(heading.x, 0.0, heading.z).normalized().dot(flat)
		if dot > best_dot + 0.000001:
			best_dot = dot
			best = index
	return best


func _carry(pellets: Array[Dictionary], target_id: int, flat: Vector3, point: Vector3, origin: Vector3) -> bool:
	# ROBUSTNESS ONLY (pellets resolved before the notice, never a real
	# trigger): the pellet nearest the aim that struck NOTHING hands its unused
	# hit to the aimed body (bullet.gd carry_to). true = it landed.
	var target := live_enemy(target_id)
	if target == null:
		carriers_missing += 1
		return false
	var best: Node3D = null
	var best_dot := -2.0
	for pellet in pellets:
		if not (pellet["struck"] as Array).is_empty():
			continue
		var bullet := instance_from_id(int(pellet["id"])) as Node3D
		if bullet == null or not bullet.has_method(&"carry_to"):
			continue
		var heading: Vector3 = pellet["direction"]
		var dot := Vector3(heading.x, 0.0, heading.z).normalized().dot(flat)
		if dot > best_dot:
			best_dot = dot
			best = bullet
	if best == null or not bool(best.call(&"carry_to", target, flat, point)):
		carriers_missing += 1
		return false
	late_carries += 1
	var fx := pixel()
	if fx != null and active:
		fx.spawn_tracer(origin, point, flat)
	return true


# -------------------------------------------------------- impact cluster --

func cluster_lines(impact: Vector3, flat: Vector3) -> Array[Dictionary]:
	# The UNCLIPPED geometry of one cluster ({centre, direction, angle,
	# offset}); _cluster clips it against walls.
	var result: Array[Dictionary] = []
	var angles: Array = tuning["line_angles"]
	var offsets: Array = tuning["line_offsets"]
	var count := mini(int(tuning["cross_layers"]), mini(angles.size(), offsets.size()))
	for index in range(count):
		var angle := float(angles[index])
		var offset := clampf(float(offsets[index]), -1.0, 1.0)
		var direction := flat.rotated(Vector3.UP, deg_to_rad(angle))
		var normal := direction.cross(Vector3.UP).normalized()
		result.append({"centre": impact + normal * offset, "direction": direction, "normal": normal, "angle": angle,
			"offset": offset})
	return result


func _cluster(impact: Vector3, flat: Vector3, target_id: int, primary: bool, space: PhysicsDirectSpaceState3D,
		ctx: UltimateContext) -> void:
	var half := float(tuning["line_half_length"])
	var lines: Array[Dictionary] = []
	_last_layers.clear()
	for line in cluster_lines(impact, flat):
		var centre: Vector3 = line["centre"]
		var direction: Vector3 = line["direction"]
		if absf(float(line["offset"])) > 0.001:
			# An offset line must be reachable from the impact point itself.
			queries_issued += 1
			if ctx.queries.world_hit(space, impact, centre) is Vector3:
				layers_blocked += 1
				lane_walls += 1
				continue
		var clips: Array[float] = [half, half]
		for side_index in range(2):
			var toward := direction if side_index == 0 else -direction
			var wall: Variant = ctx.queries.world_hit(space, centre, centre + toward * half)
			queries_issued += 1
			side_rays += 1
			if wall is Vector3:
				clips[side_index] = minf(half, flat_distance(centre, wall as Vector3))
				lane_walls += 1
		layers_emitted += 1
		line["plus"] = clips[0]
		line["minus"] = clips[1]
		line["from"] = centre - direction * clips[1]
		line["to"] = centre + direction * clips[0]
		lines.append(line)
		_last_layers.append({"offset": float(line["offset"]), "angle": float(line["angle"]), "centre": centre,
			"from": line["from"], "to": line["to"]})
	_last_impact = {"point": impact, "primary": primary, "target": target_id}
	var fx := pixel()
	if fx != null:
		fx.spawn_cross_cluster(impact, lines, not primary)
	if not primary or lines.is_empty():
		return
	# ONE bounded pass over the live enemies (see HITS).
	var floor_y := impact.y - float(tuning["shot_height"])
	var found: Array[Dictionary] = []
	var scanned := 0
	if ctx.enemies != null:
		for child in ctx.enemies.get_children():
			if scanned >= int(tuning["max_scan"]):
				scans_truncated += 1
				break
			scanned += 1
			var enemy := child as Node3D
			if enemy == null or enemy.get_instance_id() == target_id or not usable(enemy, floor_y):
				continue
			var touch := float(tuning["tracer_radius"]) + body_radius(enemy)
			var touched := 0
			var nearest_point := Vector3.ZERO
			var nearest_gap := INF
			for line in lines:
				var relative: Vector3 = enemy.global_position - (line["centre"] as Vector3)
				relative.y = 0.0
				var along := relative.dot(line["direction"] as Vector3)
				var across := absf(relative.dot(line["normal"] as Vector3))
				if across > touch or along > float(line["plus"]) or along < -float(line["minus"]):
					continue
				touched += 1
				if across < nearest_gap:
					nearest_gap = across
					nearest_point = (line["centre"] as Vector3) + (line["direction"] as Vector3) * along
			if touched == 0:
				continue
			ledger_repeats += touched - 1
			found.append({"enemy": enemy, "distance": flat_distance(enemy.global_position, impact), "key": enemy.get_instance_id(),
				"from": nearest_point})
	max_scan_seen = maxi(max_scan_seen, scanned)
	found.sort_custom(_nearer)
	var hits := 0
	var sight_rays := 0
	for entry in found:
		if hits >= int(tuning["max_hits_per_trigger"]):
			cap_refusals += 1
			continue
		var target: Node3D = entry["enemy"]
		if not is_instance_valid(target) or not usable(target, floor_y):
			continue
		if sight_rays >= int(tuning["max_occlusion_rays"]):
			occlusion_refusals += 1
			continue
		sight_rays += 1
		queries_issued += 1
		var at := target.global_position + Vector3.UP * float(tuning["shot_height"])
		if not ctx.queries.line_clear(space, entry["from"] as Vector3, at):
			occlusion_refusals += 1
			continue
		hits += 1
		cross_hits += 1
		cross_damage += hit_damage
		ctx.strike(target, hit_damage, DamageSource.ULTIMATE)
		if not active:
			# A kill inside this cluster ended the run: everything is cleared.
			return
		if fx != null and is_instance_valid(fx):
			fx.spawn_spark(at, PixelArt.SPARK_CROSS)
		if not ctx.is_live():
			break
	max_group_hits = maxi(max_group_hits, hits)


func _nearer(a: Dictionary, b: Dictionary) -> bool:
	var da := float(a["distance"])
	var db := float(b["distance"])
	if not is_equal_approx(da, db):
		return da < db
	return int(a["key"]) < int(b["key"])


# --------------------------------------------------------------- queries --

func last_layers() -> Array[Dictionary]:
	# Tests and the visual fixture: the cluster lines of the latest trigger
	# ({offset, angle, centre, from, to}; wall-clipped end points).
	return _last_layers.duplicate(true)


func last_impact() -> Dictionary:
	# {point, primary, target} of the latest cluster ({} before the first).
	return _last_impact.duplicate()


func last_forward() -> Array[Dictionary]:
	# The drawn pellet LEGS of the latest trigger ({from, to (drawn end), real_to,
	# struck, leg, legs, pellet}); at most max_forward_tracers entries.
	return _last_forward.duplicate(true)


func pending_count() -> int:
	# Pellet records of a trigger still waiting for its notice plus held
	# pellets still unresolved (0 after the notice).
	return _pellets.size() + _held.size()


func finish(ctx: UltimateContext) -> void:
	# The window ends: a (robustness-only) stale held salvo was accepted inside
	# it and still resolves; then nothing is held.
	_flush_held(ctx)
	_release_held()
	_forget_trigger()
	super.finish(ctx)
	_clear_visuals()
	_last_layers.clear()
	_last_forward.clear()


func cancel(ctx: UltimateContext) -> void:
	_release_held()
	_forget_trigger()
	super.cancel(ctx)
	_last_layers.clear()
	_last_forward.clear()


func snapshot() -> Dictionary:
	var data := super.snapshot()
	data.merge({"hit_damage": hit_damage, "trigger_budget": trigger_budget(), "triggers_seen": triggers_seen,
		"triggers_unfed": triggers_unfed, "follow_ups_ignored": follow_ups_ignored, "volleys_resolved": volleys_resolved,
		"primary_hits": primary_hits, "misses": misses, "carriers_aligned": carriers_aligned,
		"carriers_flown": carriers_flown, "late_carries": late_carries, "pellets_held": pellets_held,
		"held_flushed": held_flushed, "held_released": held_released,
		"carriers_missing": carriers_missing, "snapshots_taken": snapshots_taken, "max_pending_seen": max_pending_seen,
		"layers_emitted": layers_emitted, "layers_blocked": layers_blocked, "side_rays": side_rays,
		"cross_hits": cross_hits, "cross_damage": cross_damage, "ledger_repeats": ledger_repeats,
		"cap_refusals": cap_refusals, "occlusion_refusals": occlusion_refusals, "lane_walls": lane_walls,
		"pellets_resolved": pellets_resolved, "pellet_hits": pellet_hits, "forward_tracers": forward_tracers,
		"tracers_refused": tracers_refused, "ricochet_legs": ricochet_legs, "max_legs_pellet": max_legs_pellet,
		"scans_truncated": scans_truncated, "max_scan_seen": max_scan_seen, "max_group_hits": max_group_hits,
		"max_reach_seen": max_reach_seen, "max_rays_trigger": max_rays_trigger})
	return data
