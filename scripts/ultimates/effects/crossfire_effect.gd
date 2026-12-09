extends "res://scripts/ultimates/effects/ultimate_effect.gd"

# ---------------------------------------------------------------------------
# CROSSFIRE (first Scattergunner Ultimate). A 10 s weapon modifier with
# IMMEDIATE hits and no weapon range (Paket F, user-authorised; replaces the
# former slow, finite carrier lattice). All numbers: UltimateCatalog
# TUNING[CROSSFIRE].
#
# 1) INSTANT PRIMARY (the FORWARD hits)
#   While the window runs, every pellet the weapon spawns (CombatController.
#   spawn_bullet -> on_shot_spawned; the primary salvo AND a Double Blast
#   follow-up volley fired inside the window) resolves its WHOLE flight in the
#   very physics step it was fired in (bullet.gd resolve_instant): the same
#   ray sweep, the same hit ids, Pierce / Ricochet budgets, crit, knockback,
#   Heavy Impact, Powder Mark, Shrapnel and note_direct_hit calls as a flying
#   pellet, with DamageSource.PROJECTILE. It is the SAME one pellet object, so
#   its damage can never land twice (flying and hitscan). Ammunition, cadence,
#   muzzle, payload and the trigger's one report are untouched; outside the
#   window the shotgun is exactly the ordinary shotgun.
#
# 2) SUPPLEMENTAL VOLLEY (the CROSSING layers; kind ULTIMATE)
#   Exactly one per accepted REGULAR trigger (Player trigger_fired, after the
#   normal salvo): never per pellet, never for the Double Blast follow-up
#   (payload.is_follow_up: ignored and counted), never on a blocked, paused or
#   disabled attempt, never recursive. Geometry, from the trigger's own muzzle
#   point and aim (never from a camera):
#     SPINE   the aim line; ONE world ray limits it to the first wall
#     LAYER k cross_layers lines PERPENDICULAR to the aim through the spine
#             points layer_first + k x layer_spacing metres ahead (2.5, 5.0 ...
#             15.0 m); a layer beyond the spine's wall is not emitted. Each
#             layer reaches to BOTH sides: one world ray per side stops it at
#             the first wall, otherwise it runs `reach` metres.
#   RANGE DEFINITION ("unlimited"): reach = the distance of the FARTHEST live
#   enemy from the muzzle + reach_margin, at least min_reach (so a tracer
#   always leaves the screen) and at most safe_reach (a float-safety ceiling
#   for the ray length, kilometres beyond any live actor; never a gameplay
#   cut). Pellets use the same reach. Nothing reads the viewport: a target far
#   off screen is hit exactly like one on screen. Walls still block.
#   HITS    ONE bounded pass over the live enemy container (at most max_scan =
#           the director's live cap; a longer list falls back to safe_reach
#           and is counted) finds every usable target whose body touches a
#           layer (tracer_radius + body radius) on its unblocked part; they
#           are ordered by distance from the muzzle (ties by instance id) and
#           the nearest max_hits_per_trigger (12) take hit_d x D (0.3 D) ONCE
#           each. Per-trigger budget 12 x 0.3 D = 3.6 D (D = the shotgun's
#           TOTAL trigger budget frozen at activation). A target touching two
#           layers is still hit once (ledger_repeats); further targets are
#           refused and counted (cap_refusals). No crit, knockback, Heavy
#           Impact, Powder Mark, Shrapnel, bleed or charge.
#   Queries per trigger: 1 spine ray + 2 rays per emitted layer (<= 13).
#
# PRESENTATION AND AUDIO (bounded; UltimatePixelFx)
#   One hairline tracer per ACTUAL straight leg of a resolved pellet (bullet.gd
#   instant_legs: one leg for a straight or piercing pellet, one more from
#   every real ricochet impact; never one line from the muzzle to the end of a
#   redirected path; at most max_forward_tracers legs per trigger, the rest are
#   counted) and one per emitted layer, each on its REAL line to its real end
#   (the screen edge merely clips it), three stepped colour frames (0.25 s); a
#   glint at every supplemental hit. The shipped shotgun has no Ricochet
#   (max_ricochets 0), so its pellets draw exactly one leg each. AUDIO: the
#   activation cue once; per trigger ONLY the normal shotgun report the Player
#   already plays (no volley accent, never a voice per pellet, layer or hit).
#
# LIFECYCLE
#   Everything resolves inside its own call: nothing is in flight, so the
#   window's end, travel, the secured finale, a result and Restart/Title can
#   never deliver a late hit. Pause/choices freeze (no trigger, no advance).
# ---------------------------------------------------------------------------

var hit_damage: float = 0.0
var _reach_frame: int = -1
var _reach: float = 0.0
var _forward_attack: int = 0
var _forward_drawn: int = 0
var _last_layers: Array[Dictionary] = []
var _last_forward: Array[Dictionary] = []
# Diagnostics.
var triggers_seen: int = 0
var follow_ups_ignored: int = 0
var volleys_resolved: int = 0
var layers_emitted: int = 0
var layers_blocked: int = 0
var side_rays: int = 0
var cross_hits: int = 0
var cross_damage: float = 0.0
var ledger_repeats: int = 0
var cap_refusals: int = 0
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


func begin(ctx: UltimateContext) -> void:
	super.begin(ctx)
	hit_damage = float(tuning["hit_d"]) * reference_damage
	_reach_frame = -1
	_forward_attack = 0
	_forward_drawn = 0
	_last_layers.clear()
	_last_forward.clear()
	ctx.play(Catalog.sfx(id))


func trigger_budget() -> float:
	# The documented maximum extra damage of ONE trigger (targets x hit).
	return float(int(tuning["max_hits_per_trigger"])) * hit_damage


func advance(delta: float, ctx: UltimateContext) -> void:
	if not active:
		return
	remaining -= delta
	if remaining <= 0.000001:
		finish(ctx)


# ------------------------------------------------------------------ range --

func live_reach(origin: Vector3, ctx: UltimateContext) -> float:
	# See RANGE DEFINITION. One bounded pass over the live enemy container,
	# cached for the physics frame (a salvo's pellets share it).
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
		# Never a hidden range cut: an unexpectedly long list uses the ceiling.
		scans_truncated += 1
		reach = safe
	_reach_frame = frame
	_reach = reach
	max_reach_seen = maxf(max_reach_seen, reach)
	return reach


# ---------------------------------------------------------- instant primary --

func on_shot_spawned(bullet: Node3D, origin: Vector3, _direction: Vector3, payload: AttackPayload, ctx: UltimateContext) -> void:
	# 1) INSTANT PRIMARY: this ACCEPTED pellet resolves its whole flight now.
	if not active or bullet == null or not is_instance_valid(bullet) or not bullet.has_method(&"resolve_instant") \
			or not ctx.is_live():
		return
	var hits_before := int(bullet.get("hit_count"))
	bullet.call(&"resolve_instant", live_reach(origin, ctx))
	pellets_resolved += 1
	var struck := is_instance_valid(bullet) and int(bullet.get("hit_count")) > hits_before
	if struck:
		pellet_hits += 1
	# The ACTUAL straight legs this pellet flew (bullet.gd INSTANT LEGS): one
	# for a straight or piercing pellet, one more per real ricochet. Read only;
	# the pellet already dealt all of its damage inside resolve_instant.
	var legs := PackedVector3Array()
	if is_instance_valid(bullet):
		var recorded: Variant = bullet.get(&"instant_legs")
		if recorded is PackedVector3Array:
			legs = recorded
	var leg_total := legs.size() >> 1
	max_legs_pellet = maxi(max_legs_pellet, leg_total)
	ricochet_legs += maxi(leg_total - 1, 0)
	if not active:
		# The pellet's kill ended the run: everything is already cleared.
		return
	var attack_id := payload.attack_id if payload != null else 0
	if attack_id != _forward_attack:
		_forward_attack = attack_id
		_forward_drawn = 0
		_last_forward.clear()
	var fx := pixel()
	var cap := int(tuning["max_forward_tracers"])
	for leg in range(leg_total):
		# One tracer per REAL leg, never a line from the muzzle to the end of a
		# redirected path. Legs beyond the trigger's cap are counted, not drawn.
		if _forward_drawn >= cap:
			tracers_refused += 1
			continue
		_forward_drawn += 1
		forward_tracers += 1
		var leg_from := legs[leg * 2]
		var leg_to := legs[leg * 2 + 1]
		_last_forward.append({"from": leg_from, "to": leg_to, "struck": struck, "leg": leg, "legs": leg_total,
			"pellet": pellets_resolved})
		if fx != null:
			fx.spawn_tracer(leg_from, leg_to)


# ------------------------------------------------------- supplemental volley --

func on_trigger(origin: Vector3, aim: Vector3, payload: AttackPayload, ctx: UltimateContext) -> void:
	# 2) SUPPLEMENTAL VOLLEY of one accepted regular trigger.
	if not active or payload == null or not ctx.is_live():
		return
	if payload.is_follow_up:
		follow_ups_ignored += 1
		return
	var flat := Vector3(aim.x, 0.0, aim.z)
	if flat.length_squared() < 0.0001 or not origin.is_finite():
		return
	var space := ctx.space()
	if space == null:
		return
	triggers_seen += 1
	flat = flat.normalized()
	var side := flat.cross(Vector3.UP).normalized()
	var reach := live_reach(origin, ctx)
	var rays_before := queries_issued
	var layer_count := int(tuning["cross_layers"])
	var first := float(tuning["layer_first"])
	var spacing := float(tuning["layer_spacing"])
	var spine_end := first + spacing * float(maxi(layer_count - 1, 0))
	var spine_limit := spine_end + 0.01
	var wall: Variant = ctx.queries.world_hit(space, origin, origin + flat * spine_end)
	queries_issued += 1
	if wall is Vector3:
		var spine_wall: Vector3 = wall
		spine_limit = flat_distance(origin, spine_wall)
		lane_walls += 1
	var offsets: Array[float] = []
	var left_clip: Array[float] = []
	var right_clip: Array[float] = []
	var fx := pixel()
	_last_layers.clear()
	for layer in range(layer_count):
		var offset := first + spacing * float(layer)
		if offset >= spine_limit:
			layers_blocked += 1
			continue
		var point := origin + flat * offset
		var clips: Array[float] = [reach, reach]
		for side_index in range(2):
			var toward := side if side_index == 0 else -side
			var side_wall: Variant = ctx.queries.world_hit(space, point, point + toward * reach)
			queries_issued += 1
			side_rays += 1
			if side_wall is Vector3:
				var side_point: Vector3 = side_wall
				clips[side_index] = minf(reach, flat_distance(point, side_point))
				lane_walls += 1
		offsets.append(offset)
		right_clip.append(clips[0])
		left_clip.append(clips[1])
		layers_emitted += 1
		var from := point - side * clips[1]
		var to := point + side * clips[0]
		_last_layers.append({"offset": offset, "from": from, "to": to})
		if fx != null:
			fx.spawn_tracer(from, to)
	max_rays_trigger = maxi(max_rays_trigger, queries_issued - rays_before)
	# ONE bounded pass over the live enemies (see HITS).
	var floor_y := origin.y - float(tuning["shot_height"])
	var found: Array[Dictionary] = []
	var scanned := 0
	if ctx.enemies != null and not offsets.is_empty():
		for child in ctx.enemies.get_children():
			if scanned >= int(tuning["max_scan"]):
				break
			scanned += 1
			var enemy := child as Node3D
			if enemy == null or not usable(enemy, floor_y):
				continue
			var relative := enemy.global_position - origin
			relative.y = 0.0
			var forward := relative.dot(flat)
			var lateral := relative.dot(side)
			var touch := float(tuning["tracer_radius"]) + body_radius(enemy)
			var touched := 0
			for index in range(offsets.size()):
				if absf(forward - offsets[index]) > touch:
					continue
				# Never at or behind the wall that stopped this side of the layer.
				if lateral > right_clip[index] or lateral < -left_clip[index]:
					continue
				touched += 1
			if touched == 0:
				continue
			if touched > 1:
				ledger_repeats += touched - 1
			found.append({"enemy": enemy, "distance": relative.length(), "key": enemy.get_instance_id()})
	found.sort_custom(_nearer)
	var hits := 0
	for entry in found:
		if hits >= int(tuning["max_hits_per_trigger"]):
			cap_refusals += 1
			continue
		var target: Node3D = entry["enemy"]
		var at := target.global_position + Vector3.UP * float(tuning["shot_height"])
		hits += 1
		cross_hits += 1
		cross_damage += hit_damage
		ctx.strike(target, hit_damage, DamageSource.ULTIMATE)
		if not active:
			# A kill inside this volley ended the run: everything is cleared.
			return
		if fx != null:
			fx.spawn_spark(at, PixelArt.SPARK_CROSS)
		if not ctx.is_live():
			break
	max_group_hits = maxi(max_group_hits, hits)
	volleys_resolved += 1


func _nearer(a: Dictionary, b: Dictionary) -> bool:
	var da := float(a["distance"])
	var db := float(b["distance"])
	if not is_equal_approx(da, db):
		return da < db
	return int(a["key"]) < int(b["key"])


# --------------------------------------------------------------- queries --

func last_layers() -> Array[Dictionary]:
	# Tests and the visual fixture: the crossing layers of the latest trigger
	# ({offset, from, to} with the wall-clipped world end points).
	return _last_layers.duplicate(true)


func last_forward() -> Array[Dictionary]:
	# The drawn pellet LEGS of the latest trigger ({from, to, struck, leg, legs,
	# pellet}): `leg` of `legs` real straight legs of resolved pellet `pellet`.
	# At most max_forward_tracers entries; cleared by the next trigger, the
	# window's end and every cancellation.
	return _last_forward.duplicate(true)


func finish(ctx: UltimateContext) -> void:
	super.finish(ctx)
	_clear_visuals()
	_last_layers.clear()
	_last_forward.clear()


func cancel(ctx: UltimateContext) -> void:
	super.cancel(ctx)
	_last_layers.clear()
	_last_forward.clear()


func snapshot() -> Dictionary:
	var data := super.snapshot()
	data.merge({"hit_damage": hit_damage, "trigger_budget": trigger_budget(), "triggers_seen": triggers_seen,
		"follow_ups_ignored": follow_ups_ignored, "volleys_resolved": volleys_resolved, "layers_emitted": layers_emitted,
		"layers_blocked": layers_blocked, "side_rays": side_rays, "cross_hits": cross_hits, "cross_damage": cross_damage,
		"ledger_repeats": ledger_repeats, "cap_refusals": cap_refusals, "lane_walls": lane_walls,
		"pellets_resolved": pellets_resolved, "pellet_hits": pellet_hits, "forward_tracers": forward_tracers,
		"tracers_refused": tracers_refused, "ricochet_legs": ricochet_legs, "max_legs_pellet": max_legs_pellet,
		"scans_truncated": scans_truncated,
		"max_scan_seen": max_scan_seen, "max_group_hits": max_group_hits, "max_reach_seen": max_reach_seen,
		"max_rays_trigger": max_rays_trigger})
	return data
