extends "res://scripts/ultimates/effects/ultimate_effect.gd"

# ---------------------------------------------------------------------------
# SUN LANCE (first Gunslinger Ultimate). 5.0 s of steerable pistol beams
# (playtest rework: was 2.5 s; the damage RATE is unchanged).
#
#   - beams = 1 + Split Shot extra projectiles (the pistol's projectile count
#     frozen at activation, at most max_beams = the pistol's own cap 7), laid
#     out exactly like the pistol fan (FAN_STEP spread)
#   - a tick every 0.1 s (50 ticks); the beams follow the LIVE aim
#   - per TARGET at most 40 D over the whole activation, split evenly over
#     the beams: each beam deals 40 D / beams / 50 ticks = 0.8 D / beams per
#     tick (the same 8 D per target and second as the former 20 D / 2.5 s),
#     and a per-target ledger (bounded, max_ledger ids) clamps the total.
#     Split Shot therefore divides, never multiplies, the budget.
#   - range 22 m; the FIRST wall on a beam's line clips it (one world ray per
#     beam and tick) and nothing at or behind that point is hit
#   - one bounded capsule query per beam and tick (max_targets_per_beam);
#     no pierce/ricochet cascade, no crit, no execute, no proc
#   - the pistol's normal trigger is suppressed while the lance burns (the
#     beam IS the weapon; the activation press never fires a shot)
# Damage kind ULTIMATE.
# ---------------------------------------------------------------------------

var beams: int = 1
var spread_degrees: float = 0.0
var per_beam_tick: float = 0.0
var target_budget: float = 0.0
var ticks_total: int = 0
var ticks_done: int = 0
var tick_timer: float = 0.0
var _ledger: Dictionary = {}
var _beam_nodes: Array = []
var _beam_lines: Array[Dictionary] = []
# Diagnostics.
var beam_hits: int = 0
var budget_capped: int = 0
var ledger_full: int = 0
var walls_clipped: int = 0
var max_candidates_seen: int = 0


func _init() -> void:
	super(Catalog.SUN_LANCE)


func begin(ctx: UltimateContext) -> void:
	super.begin(ctx)
	var stats: WeaponStats = ctx.player.call("get_stats") if ctx.player.has_method("get_stats") else null
	beams = clampi(stats.projectile_count if stats != null else 1, 1, int(tuning["max_beams"]))
	spread_degrees = stats.spread_degrees if stats != null else 0.0
	ticks_total = maxi(1, roundi(float(tuning["duration"]) / float(tuning["tick"])))
	ticks_done = 0
	tick_timer = 0.0
	target_budget = float(tuning["target_budget_d"]) * reference_damage
	per_beam_tick = target_budget / float(beams) / float(ticks_total)
	_ledger.clear()
	_beam_lines.clear()
	if ctx.player.has_method("set_ultimate_attack_lock"):
		ctx.player.call("set_ultimate_attack_lock", true)
	for index in range(beams):
		_beam_nodes.append(Visuals.make(ctx.effects, Visuals.KIND_BEAM, Visuals.KIND_BEAM, _next_order()))
	ctx.play(Catalog.sfx(id))


func advance(delta: float, ctx: UltimateContext) -> void:
	if not active:
		return
	remaining -= delta
	tick_timer -= delta
	var guard := 0
	while tick_timer <= 0.000001 and ticks_done < ticks_total and guard < 4:
		guard += 1
		tick_timer += float(tuning["tick"])
		ticks_done += 1
		_fire(ctx)
		if not ctx.is_live():
			return
	if remaining <= 0.000001:
		finish(ctx)


func _fire(ctx: UltimateContext) -> void:
	var space := ctx.space()
	if space == null:
		return
	var feet := ctx.feet()
	var origin := feet + Vector3.UP * EYE_HEIGHT
	var aim := ctx.aim()
	var reach := float(tuning["range"])
	_beam_lines.clear()
	for index in range(beams):
		var direction := aim.rotated(Vector3.UP, _beam_angle(index))
		var end := origin + direction * reach
		var wall: Variant = ctx.queries.world_hit(space, origin, end)
		queries_issued += 1
		if wall is Vector3:
			end = wall
			walls_clipped += 1
		var length := Vector2(end.x - origin.x, end.z - origin.z).length()
		_beam_lines.append({"from": origin, "to": end})
		if length < 0.05:
			continue
		var candidates := ctx.queries.enemies_along(space, feet, Vector3(end.x, feet.y, end.z), float(tuning["beam_radius"]),
			EYE_HEIGHT, int(tuning["max_targets_per_beam"]))
		queries_issued += 1
		max_candidates_seen = maxi(max_candidates_seen, candidates.size())
		for enemy in candidates:
			if not usable(enemy, feet.y):
				continue
			# Never at or behind the clipping wall: the target's centre must lie
			# on the clipped segment.
			var along := Vector2(enemy.global_position.x - origin.x, enemy.global_position.z - origin.z) \
				.dot(Vector2(direction.x, direction.z))
			if along < -0.5 or along > length:
				continue
			_hit(enemy, ctx)
			if not ctx.is_live():
				return
	_update_visuals()


func _hit(enemy: Node3D, ctx: UltimateContext) -> void:
	var key := enemy.get_instance_id()
	var dealt := float(_ledger.get(key, 0.0))
	if dealt >= target_budget - 0.000001:
		budget_capped += 1
		return
	if not _ledger.has(key) and _ledger.size() >= int(tuning["max_ledger"]):
		ledger_full += 1
		return
	var amount := minf(per_beam_tick, target_budget - dealt)
	_ledger[key] = dealt + amount
	beam_hits += 1
	ctx.strike(enemy, amount, DamageSource.ULTIMATE)


func _beam_angle(index: int) -> float:
	# The pistol's FAN_STEP layout (Player._projectile_angle).
	if beams <= 1:
		return 0.0
	return deg_to_rad((float(index) - float(beams - 1) * 0.5) * spread_degrees)


func _update_visuals() -> void:
	for index in range(_beam_nodes.size()):
		var node: Variant = _beam_nodes[index]
		if not Visuals.alive(node):
			continue
		if index >= _beam_lines.size():
			(node as Node3D).visible = false
			continue
		var line: Dictionary = _beam_lines[index]
		(node as Node3D).visible = true
		Visuals.place_segment(node as MeshInstance3D, line["from"], line["to"], 0.32, 0.18)


func dealt_to(enemy: Object) -> float:
	# Tests: the ledger total of one target in THIS activation.
	if enemy == null or not is_instance_valid(enemy):
		return 0.0
	return float(_ledger.get(enemy.get_instance_id(), 0.0))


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
	_ledger.clear()
	_beam_lines.clear()


func _clear_visuals() -> void:
	for node: Variant in _beam_nodes:
		Visuals.release(node)
	_beam_nodes.clear()


func owned_visuals() -> Array[MeshInstance3D]:
	return collect_visuals(_beam_nodes)


func snapshot() -> Dictionary:
	var data := super.snapshot()
	data.merge({"beams": beams, "per_beam_tick": per_beam_tick, "target_budget": target_budget,
		"ticks_done": ticks_done, "beam_hits": beam_hits, "budget_capped": budget_capped,
		"ledger_full": ledger_full, "walls_clipped": walls_clipped, "ledger_size": _ledger.size()})
	return data
