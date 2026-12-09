extends "res://scripts/ultimates/effects/ultimate_effect.gd"

# ---------------------------------------------------------------------------
# SUN LANCE (first Gunslinger Ultimate). A 5.0 s steerable BARRAGE of real
# sun lances (Paket F, user-authorised; replaces the former steady beams).
# The numbers are COORDINATOR PROTOTYPE DEFAULTS (UltimateCatalog
# TUNING[SUN_LANCE]), not user-calibrated balance.
#
#   EMISSION  volleys_per_second (12) volleys of lances_per_volley (5) REAL
#             shots: 60 shots per second, 300 per activation, in a fan of
#             +-fan_half_angle (20) degrees around the LIVE aim read at each
#             volley (UltimateCatalog.sun_lance_angle: a deterministic phase
#             pattern, no RNG). Shots already in flight keep their direction.
#             INDEPENDENT OF SPLIT SHOT: projectile_count / spread_degrees are
#             never read; Split 0 and Split max emit the identical geometry,
#             count and rate.
#   SHOT      one bounded record (never a node): it leaves the firing plane
#             above the player's feet, flies lance_speed (90) m/s and ends at
#             `range` (22 m) or at the FIRST wall on its line (one world ray
#             at emission clips its limit; nothing at or behind that point is
#             hit). Each physics step sweeps exactly the distance flown in that
#             step with ONE bounded capsule query (never a point test, so a
#             fast lance cannot skip a target, whatever the step length).
#             A lance pierces: it damages each target at most once and at most
#             max_hits_per_shot targets, then it is spent.
#   DAMAGE    kind ULTIMATE, no crit, execute, proc, pierce / ricochet cascade
#             or charge. Per shot UltimateCatalog.sun_lance_shot_d() x D
#             = 40 D / (12 volleys/s x 5 s) = 2/3 D. That is the PER-SHOT
#             damage; 40 D is the preserved PER-TARGET CEILING (see CEILING),
#             not a promised result: the fan phase shifts every volley's
#             angles, so how many of the 60 volleys actually hit a given
#             target depends on its distance, size and the aim (2/3 D x 12
#             volleys/s = 8 D/s is only the theoretical rate of one hit per
#             volley). D = WeaponStats.reference_volley() frozen
#             at activation: the pistol's TOTAL noncritical trigger budget after
#             upgrades and the mutation / blessing factor (with Split Shot the
#             whole fan's budget, never one bullet's). The damage is NOT
#             multiplied by the five lances or by Split Shot.
#   CEILING   a per-target ledger (bounded, max_ledger ids) clamps every
#             target at target_budget_d (40) x D per activation, however many
#             lance lines cross it. Refusals are counted.
#   BOUNDS    at most max_live_shots records; at most max_volleys_per_step
#             volleys are emitted per physics step, further due volleys of a
#             long stall are DROPPED and counted (never replayed later); the
#             window ends after `duration` and takes every shot in flight with
#             it, without damage.
#   WEAPON    the pistol's normal trigger is suppressed while the barrage runs
#             (Player attack lock; the activation press never fires a shot).
#   AUDIO     the activation cue once, plus ONE throttled barrage report per
#             cadence_cue_every volleys (6 per second): the pistol's OWN report
#             id at a brighter pitch through its existing "gun" voice group (no
#             new cue id, no sustain to stop): never a voice per shot.
#   VISUALS   every live shot is one ivory / gold lance quad on its REAL
#             position and direction plus its short detached trail; one muzzle
#             fan per volley; throttled hit sparks (UltimatePixelFx).
#
# G REVISION 1 (user playtest: the gold fan stuck out BEHIND the player)
#   CAUSE     the lance cell's pivot is its head tip, so its 27-texel body
#             (1.49 m) and the detached trail (up to 2.4 m) were drawn BEHIND
#             each head, and heads started at the player's centre (the muzzle
#             flash 0.5 m ahead). Young shots of every volley therefore reached
#             back through the player in every aim quadrant.
#   ORIGIN    every lance of a volley starts at the ONE muzzle point M = eye +
#             live aim x PixelFx.MUZZLE_FORWARD (the muzzle flash's own point),
#             so flash and shots share their origin, including while moving.
#             One extra world ray per volley (eye -> M) refuses a muzzle inside
#             a wall: such a volley's lances end at once, without damage.
#   DRAWING   UltimatePixelFx.live_head: the lance shows at most `travelled`
#             metres behind its head and the trail only the part that lies
#             ahead of M, so nothing visible ever extends behind the muzzle;
#             a shot keeps exactly one lance item from its first step on.
# ---------------------------------------------------------------------------

const CADENCE_PITCHES: Array[float] = [1.0, 1.06, 0.97, 1.03]
const TRAIL_GAP := 0.3

var shot_damage: float = 0.0
var target_budget: float = 0.0
var volleys_total: int = 0
var volleys_done: int = 0
var volley_timer: float = 0.0
var _shots: Array[Dictionary] = []
var _ledger: Dictionary = {}
var _serial: int = 0
var _cadence_cue: StringName = &"gun_shot"
# Diagnostics.
var shots_fired: int = 0
var shots_refused: int = 0
var shots_ended: int = 0
var volleys_emitted: int = 0
var volleys_dropped: int = 0
var shot_hits: int = 0
var budget_capped: int = 0
var ledger_full: int = 0
var walls_clipped: int = 0
var cadence_cues: int = 0
var max_live_seen: int = 0
var max_candidates_seen: int = 0
var max_volleys_step: int = 0
var max_queries_step: int = 0


func _init() -> void:
	super(Catalog.SUN_LANCE)


func begin(ctx: UltimateContext) -> void:
	super.begin(ctx)
	volleys_total = maxi(1, roundi(float(tuning["duration"]) * float(tuning["volleys_per_second"])))
	volleys_done = 0
	volley_timer = 0.0
	target_budget = float(tuning["target_budget_d"]) * reference_damage
	shot_damage = Catalog.sun_lance_shot_d() * reference_damage
	_ledger.clear()
	_shots.clear()
	_cadence_cue = Catalog.SUN_BARRAGE_FALLBACK_SFX
	var weapon: Variant = ctx.player.get("weapon")
	if weapon is WeaponDefinition and (weapon as WeaponDefinition).attack_sound != &"":
		_cadence_cue = (weapon as WeaponDefinition).attack_sound
	if ctx.player.has_method("set_ultimate_attack_lock"):
		ctx.player.call("set_ultimate_attack_lock", true)
	ctx.play(Catalog.sfx(id))


func shots_per_second() -> float:
	return float(tuning["volleys_per_second"]) * float(int(tuning["lances_per_volley"]))


func advance(delta: float, ctx: UltimateContext) -> void:
	if not active:
		return
	remaining -= delta
	if remaining <= 0.000001 and volleys_done >= volleys_total:
		# The window ends; shots in flight end with it, without damage.
		finish(ctx)
		return
	var space := ctx.space()
	var queries_before := queries_issued
	var speed := float(tuning["lance_speed"])
	# 1) Every shot already in flight sweeps exactly this step's distance.
	for index in range(_shots.size() - 1, -1, -1):
		if index >= _shots.size():
			continue
		var gone := _advance_shot(_shots[index], speed * delta, ctx, space)
		if not active:
			# A kill inside this step secured the finale / opened a result: the
			# controller already cancelled and cleared everything.
			return
		if gone and index < _shots.size():
			_shots.remove_at(index)
			shots_ended += 1
		if not ctx.is_live():
			return
	# 2) Due volleys (bounded catch-up; see BOUNDS). A new shot first covers the
	#    part of this step that passed since its volley was due.
	volley_timer -= delta
	var interval := 1.0 / maxf(float(tuning["volleys_per_second"]), 0.001)
	var emitted := 0
	while volley_timer <= 0.000001 and volleys_done < volleys_total:
		var lateness := clampf(-volley_timer, 0.0, maxf(delta, 0.0))
		volley_timer += interval
		volleys_done += 1
		if emitted >= int(tuning["max_volleys_per_step"]):
			volleys_dropped += 1
			continue
		emitted += 1
		_emit_volley(volleys_done - 1, lateness * speed, ctx, space)
		if not active or not ctx.is_live():
			return
	max_volleys_step = maxi(max_volleys_step, emitted)
	max_queries_step = maxi(max_queries_step, queries_issued - queries_before)
	max_live_seen = maxi(max_live_seen, _shots.size())
	_update_visuals()
	if remaining <= 0.000001:
		finish(ctx)


func _emit_volley(volley: int, lead: float, ctx: UltimateContext, space: PhysicsDirectSpaceState3D) -> void:
	volleys_emitted += 1
	var aim := ctx.aim()
	var eye := ctx.feet() + Vector3.UP * EYE_HEIGHT
	# The ONE muzzle point of this volley (see G REVISION 1 ORIGIN).
	var origin := eye + aim * PixelFx.MUZZLE_FORWARD
	var feet := origin - Vector3.UP * EYE_HEIGHT
	var reach := float(tuning["range"])
	var muzzle_walled := ctx.queries.world_hit(space, eye, origin) is Vector3
	queries_issued += 1
	var fx := pixel()
	if fx != null:
		fx.spawn_sun_muzzle(eye, aim)
	if volley % maxi(1, int(tuning["cadence_cue_every"])) == 0:
		# ONE throttled barrage report per group of volleys (never per shot):
		# the pistol's own report id through its existing voice group.
		cadence_cues += 1
		ctx.play(_cadence_cue, Catalog.SUN_BARRAGE_PITCH * CADENCE_PITCHES[posmod(cadence_cues, CADENCE_PITCHES.size())])
	for lance in range(int(tuning["lances_per_volley"])):
		if _shots.size() >= int(tuning["max_live_shots"]):
			shots_refused += 1
			continue
		var direction := aim.rotated(Vector3.UP, deg_to_rad(Catalog.sun_lance_angle(volley, lance)))
		var limit := reach
		var walled := false
		var wall: Variant = null
		if muzzle_walled:
			wall = origin
		else:
			wall = ctx.queries.world_hit(space, origin, origin + direction * reach)
			queries_issued += 1
		if wall is Vector3:
			var wall_point: Vector3 = wall
			limit = minf(reach, flat_distance(origin, wall_point))
			walled = true
			walls_clipped += 1
		_serial += 1
		var hits: Dictionary = {}
		var shot := {"feet": feet, "direction": direction, "travelled": 0.0, "limit": limit, "walled": walled, "hits": hits,
			"serial": _serial, "volley": volley, "lance": lance}
		_shots.append(shot)
		shots_fired += 1
		if _advance_shot(shot, lead, ctx, space) and not _shots.is_empty() and is_same(_shots[_shots.size() - 1], shot):
			_shots.remove_at(_shots.size() - 1)
			shots_ended += 1
		if not active or not ctx.is_live():
			return


func _advance_shot(shot: Dictionary, distance: float, ctx: UltimateContext, space: PhysicsDirectSpaceState3D) -> bool:
	# Sweeps `distance` metres of this shot's flight. true = the shot is over
	# (range end, wall, or its pierce allowance is spent).
	var limit := float(shot["limit"])
	var from_distance := float(shot["travelled"])
	var to_distance := minf(from_distance + maxf(distance, 0.0), limit)
	var hits: Dictionary = shot["hits"]
	var max_hits := int(tuning["max_hits_per_shot"])
	if to_distance > from_distance + 0.0001 and space != null:
		var feet: Vector3 = shot["feet"]
		var direction: Vector3 = shot["direction"]
		var candidates := ctx.queries.enemies_along(space, feet + direction * from_distance, feet + direction * to_distance,
			float(tuning["lance_radius"]), EYE_HEIGHT, int(tuning["max_candidates_per_shot"]))
		queries_issued += 1
		max_candidates_seen = maxi(max_candidates_seen, candidates.size())
		for enemy in candidates:
			if hits.size() >= max_hits:
				break
			if not usable(enemy, feet.y):
				continue
			var key := enemy.get_instance_id()
			if hits.has(key):
				continue
			# Never at or behind the clipping wall: the target's centre must lie
			# on the shot's own (clipped) line.
			var along := Vector2(enemy.global_position.x - feet.x, enemy.global_position.z - feet.z) \
				.dot(Vector2(direction.x, direction.z))
			if along < -0.5 or along > limit:
				continue
			hits[key] = true
			_hit(enemy, ctx)
			if not active or not ctx.is_live():
				return true
	shot["travelled"] = to_distance
	return to_distance >= limit - 0.0001 or hits.size() >= max_hits


func _hit(enemy: Node3D, ctx: UltimateContext) -> void:
	var key := enemy.get_instance_id()
	var dealt := float(_ledger.get(key, 0.0))
	if dealt >= target_budget - 0.000001:
		budget_capped += 1
		return
	if not _ledger.has(key) and _ledger.size() >= int(tuning["max_ledger"]):
		ledger_full += 1
		return
	var amount := minf(shot_damage, target_budget - dealt)
	_ledger[key] = dealt + amount
	shot_hits += 1
	var at := enemy.global_position + Vector3.UP * EYE_HEIGHT
	ctx.strike(enemy, amount, DamageSource.ULTIMATE)
	var fx := pixel()
	if fx != null and active:
		fx.spawn_spark(at, PixelArt.SPARK_SUN)


func _update_visuals() -> void:
	# Every live shot fully drawn on its REAL position: the lance (tip on the
	# shot's head) and, once it has left the muzzle, its detached trail.
	var fx := pixel()
	if fx == null:
		return
	fx.begin_live()
	var clock := float(tuning["duration"]) - remaining
	var frame := PixelArt.loop_frame(PixelArt.Kind.LANCE, clock)
	var lance_length := PixelArt.head_reach(PixelArt.Kind.LANCE)
	for shot in _shots:
		var direction: Vector3 = shot["direction"]
		var travelled := float(shot["travelled"])
		var head: Vector3 = (shot["feet"] as Vector3) + Vector3.UP * EYE_HEIGHT + direction * travelled
		var flicker := posmod(frame + int(shot["serial"]), 2)
		# Never behind the muzzle: the lance shows at most the travelled part.
		fx.live_head(PixelArt.Kind.LANCE, 0, flicker, head, direction, travelled)
		var trail_room := travelled - lance_length - TRAIL_GAP
		if trail_room > 0.0:
			fx.live_head(PixelArt.Kind.LANCE_TRAIL, 0, flicker, head - direction * (lance_length + TRAIL_GAP), direction, trail_room)


func dealt_to(enemy: Object) -> float:
	# Tests: the ledger total of one target in THIS activation.
	if enemy == null or not is_instance_valid(enemy):
		return 0.0
	return float(_ledger.get(enemy.get_instance_id(), 0.0))


func live_shot_count() -> int:
	return _shots.size()


func shot_records() -> Array[Dictionary]:
	# Tests and the visual fixture: plain copies of the live shots with the
	# world position of each head.
	var result: Array[Dictionary] = []
	for shot in _shots:
		var direction: Vector3 = shot["direction"]
		result.append({"serial": int(shot["serial"]), "volley": int(shot["volley"]), "lance": int(shot["lance"]),
			"direction": direction, "travelled": float(shot["travelled"]), "limit": float(shot["limit"]),
			"walled": bool(shot["walled"]), "hits": (shot["hits"] as Dictionary).size(),
			"origin": (shot["feet"] as Vector3) + Vector3.UP * EYE_HEIGHT,
			"head": (shot["feet"] as Vector3) + Vector3.UP * EYE_HEIGHT + direction * float(shot["travelled"])})
	return result


func finish(ctx: UltimateContext) -> void:
	super.finish(ctx)
	_release(ctx)


func cancel(ctx: UltimateContext) -> void:
	super.cancel(ctx)
	_release(ctx)


func _release(ctx: UltimateContext) -> void:
	if ctx != null and ctx.player != null and is_instance_valid(ctx.player) and ctx.player.has_method("set_ultimate_attack_lock"):
		ctx.player.call("set_ultimate_attack_lock", false)
	_clear_visuals()
	_shots.clear()
	_ledger.clear()


func snapshot() -> Dictionary:
	var data := super.snapshot()
	data.merge({"shot_damage": shot_damage, "target_budget": target_budget, "volleys_total": volleys_total,
		"volleys_done": volleys_done, "volleys_emitted": volleys_emitted, "volleys_dropped": volleys_dropped,
		"shots_fired": shots_fired, "shots_refused": shots_refused, "shots_ended": shots_ended, "live_shots": _shots.size(),
		"shot_hits": shot_hits, "budget_capped": budget_capped, "ledger_full": ledger_full, "walls_clipped": walls_clipped,
		"ledger_size": _ledger.size(), "cadence_cues": cadence_cues, "max_live_seen": max_live_seen,
		"max_candidates_seen": max_candidates_seen, "max_volleys_step": max_volleys_step, "max_queries_step": max_queries_step})
	return data
