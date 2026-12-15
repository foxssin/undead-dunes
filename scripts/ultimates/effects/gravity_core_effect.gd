extends "res://scripts/ultimates/effects/ultimate_effect.gd"

# ---------------------------------------------------------------------------
# GRAVITY CORE (second Gunslinger Ultimate). ONE slow orb for 7 s.
#
#   - launched along the aim at activation; moves 2 m/s forward; a wall in
#     its path stops it (one world ray per physics step while it moves)
#   - every 0.25 s: ONE bounded cylinder query (radius 4 m), a world ray per
#     accepted candidate (no hit through scenery), at most 16 target hits of
#     0.5 D each (nearest first, ties by instance id: deterministic)
#   - PULL: the targets of the latest tick (at most 16 instance ids) are
#     offered a pull towards the core of 3 m/s (elites 25 %, bosses NEVER:
#     no boss displacement) through Enemy.receive_ultimate_pull. The pull is a
#     PENDING velocity that the enemy's OWN next move_and_slide consumes,
#     exactly like a body shove: one motion per enemy and physics step, walls
#     and collisions resolved by the existing integration (no tunnelling, no
#     second competing move). It never overshoots the core.
# Damage: ULTIMATE semantics through the kind ULTIMATE_FIELD: the
# same damage, kill and proc rules as ULTIMATE, but the struck enemy shows no
# white hit flash and requests no hit sound per tick (DamageSource
# ULTIMATE_FIELD; scoped to this source only), so a pulled cluster stays
# legible. Nothing here applies knockback, bleed or any proc.
#
# VISUALS (Ultimate pixel effects; UltimatePixelFx.show_gravity, presentation only): a small
# near-black 20 x 20 pixel core with a stepped violet rim at core_height, an
# OPEN hairline outline of the true `radius` (bare sand inside, no floor disc)
# and dust motes on inward spirals. Rules, duration, radius, pull and the boss
# immunity are unchanged.
# ---------------------------------------------------------------------------

var core_position := Vector3.ZERO
var direction := Vector3.FORWARD
var floor_y: float = 0.0
var blocked := false
var tick_timer: float = 0.0
var _pull_ids: Array[int] = []
var _offered_pull_ids: Array[int] = []
# Diagnostics.
var ticks_done: int = 0
var tick_hits: int = 0
var max_tick_hits: int = 0
var pulls_offered: int = 0
var pulls_accepted: int = 0
var bosses_skipped: int = 0
var travelled: float = 0.0


func _init() -> void:
	super(Catalog.GRAVITY_CORE)


func begin(ctx: UltimateContext) -> void:
	super.begin(ctx)
	direction = ctx.aim()
	var feet := ctx.feet()
	floor_y = feet.y
	blocked = false
	travelled = 0.0
	ticks_done = 0
	tick_timer = 0.0
	_pull_ids.clear()
	_offered_pull_ids.clear()
	var height := Vector3.UP * float(tuning["core_height"])
	var start := feet + direction * float(tuning["launch_offset"])
	var wall: Variant = ctx.queries.world_hit(ctx.space(), feet + height, start + height)
	queries_issued += 1
	if wall is Vector3:
		start = feet
		blocked = true
	core_position = Vector3(start.x, floor_y, start.z)
	_update_visuals()
	ctx.play(Catalog.sfx(id))


func advance(delta: float, ctx: UltimateContext) -> void:
	if not active:
		return
	remaining -= delta
	_move(delta, ctx)
	_pull(delta)
	tick_timer -= delta
	var guard := 0
	# Ticks at 0, 0.25 ... 6.75 s: exactly duration / tick = 28 ticks.
	while tick_timer <= 0.000001 and guard < 4 and remaining > 0.000001:
		guard += 1
		tick_timer += float(tuning["tick"])
		_tick(ctx)
		if not ctx.is_live():
			return
	_update_visuals()
	if remaining <= 0.000001:
		finish(ctx)


func _move(delta: float, ctx: UltimateContext) -> void:
	if blocked:
		return
	var height := Vector3.UP * float(tuning["core_height"])
	var next := core_position + direction * float(tuning["speed"]) * delta
	var wall: Variant = ctx.queries.world_hit(ctx.space(), core_position + height, next + height)
	queries_issued += 1
	if wall is Vector3:
		blocked = true
		return
	travelled += core_position.distance_to(next)
	core_position = next


func _pull(delta: float) -> void:
	# An actor may have skipped its movement step. Revoke any unconsumed
	# offer before forgetting the previous set and offering fresh motion.
	for key in _offered_pull_ids:
		var pending := live_enemy(key)
		if pending != null:
			pending.set("ultimate_pull_velocity", Vector3.ZERO)
	_offered_pull_ids.clear()
	var speed := float(tuning["pull_speed"])
	for key in _pull_ids:
		var enemy := live_enemy(key)
		if enemy == null:
			continue
		if enemy.is_in_group(&"bosses"):
			bosses_skipped += 1
			continue
		var offset := Vector3(core_position.x - enemy.global_position.x, 0.0, core_position.z - enemy.global_position.z)
		var distance := offset.length()
		if distance < 0.35:
			continue
		var factor := float(tuning["elite_pull_factor"]) if enemy.get("is_elite") == true else 1.0
		# Never past the core in one step.
		var pull := minf(speed * factor, distance / maxf(delta, 0.0001))
		if pull <= 0.0 or not enemy.has_method("receive_ultimate_pull"):
			continue
		pulls_offered += 1
		if float(enemy.call("receive_ultimate_pull", offset / distance * pull)) > 0.0:
			pulls_accepted += 1
			_offered_pull_ids.append(key)


func _tick(ctx: UltimateContext) -> void:
	ticks_done += 1
	var space := ctx.space()
	if space == null:
		return
	var radius := float(tuning["radius"])
	var limit := int(tuning["max_targets"])
	var candidates := ctx.queries.enemies_in_cylinder(space, core_position + Vector3.DOWN * 0.5, radius, 3.0, limit + 8)
	queries_issued += 1
	var eye := core_position + Vector3.UP * float(tuning["core_height"])
	var chosen: Array[Dictionary] = []
	for enemy in candidates:
		if not usable(enemy, floor_y):
			continue
		var offset := Vector3(enemy.global_position.x - core_position.x, 0.0, enemy.global_position.z - core_position.z)
		var body := float(enemy.call("get_body_radius")) if enemy.has_method("get_body_radius") else 0.4
		if offset.length() > radius + body:
			continue
		chosen.append({"enemy": enemy, "distance": offset.length(), "key": enemy.get_instance_id()})
	chosen.sort_custom(_nearer)
	_pull_ids.clear()
	var hits := 0
	for entry in chosen:
		if hits >= limit:
			break
		var enemy: Node3D = entry["enemy"]
		if not ctx.queries.line_clear(space, eye, enemy.global_position + Vector3.UP * EYE_HEIGHT):
			continue
		hits += 1
		tick_hits += 1
		var killed := ctx.strike(enemy, float(tuning["tick_d"]) * reference_damage, DamageSource.ULTIMATE_FIELD)
		if not killed:
			_pull_ids.append(int(entry["key"]))
		if not ctx.is_live():
			break
	max_tick_hits = maxi(max_tick_hits, hits)


func _nearer(a: Dictionary, b: Dictionary) -> bool:
	var da := float(a["distance"])
	var db := float(b["distance"])
	if not is_equal_approx(da, db):
		return da < db
	return int(a["key"]) < int(b["key"])


func _update_visuals() -> void:
	# The core, the open outline of the TRUE radius and the inward motes, all
	# from the effect's own clock (see VISUALS).
	var fx := pixel()
	if fx != null and active:
		fx.show_gravity(core_position, float(tuning["core_height"]), float(tuning["radius"]),
			float(tuning["duration"]) - remaining)


func pull_targets() -> Array[int]:
	return _pull_ids.duplicate()


func finish(ctx: UltimateContext) -> void:
	super.finish(ctx)
	_clear_visuals()
	_clear_pulls()


func cancel(ctx: UltimateContext) -> void:
	super.cancel(ctx)
	_clear_pulls()


func _clear_pulls() -> void:
	# Offers belong to this effect until consumed by the actor's next motion
	# step. Cancelling must revoke them too, not just forget their ids.
	# A tick can select a new target set AFTER this step offered motion to
	# the previous set. Both bounded sets still belong to this activation.
	for key in _pull_ids + _offered_pull_ids:
		var enemy := live_enemy(key)
		if enemy != null:
			enemy.set("ultimate_pull_velocity", Vector3.ZERO)
	_pull_ids.clear()
	_offered_pull_ids.clear()


func snapshot() -> Dictionary:
	var data := super.snapshot()
	data.merge({"core_position": core_position, "blocked": blocked, "travelled": travelled, "ticks_done": ticks_done,
		"tick_hits": tick_hits, "max_tick_hits": max_tick_hits, "pulls_offered": pulls_offered,
		"pulls_accepted": pulls_accepted, "bosses_skipped": bosses_skipped, "pull_targets": _pull_ids.size()})
	return data
