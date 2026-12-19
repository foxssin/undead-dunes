extends SceneTree

## Step the real Pursuer and the field independently so a late field clock,
## a change of heading and ordinary walking escapes are deterministic.
const STEP := 1.0 / 60.0
const ROOM := Rect2(-20, -20, 29, 40)
var scene: PackedScene
var spec: BossDefinition
var hero := CharacterBody3D.new()
var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func spawn(second_phase := false):
	var boss = scene.instantiate()
	hero.position = Vector3.RIGHT * 8.0
	hero.velocity = Vector3.ZERO
	boss.player = hero
	boss.definition = spec.enemy
	boss.configure_boss(spec, 3)
	boss.screen_check_override = 1
	boss.behavior_seed = 193
	root.add_child(boss)
	boss.set_physics_process(false)
	boss._behavior_velocity(boss.boss.emerge_seconds, hero.position)
	boss.visible_time = 2.0
	if second_phase:
		boss.health = boss.max_health * 0.5
		boss._behavior_velocity(STEP, hero.position)
		check(boss.phase2 and boss.cooldown_remaining > 0.0, "raise at half health")
	return boss


func commit(boss, pattern: StringName) -> void:
	boss.cooldown_remaining = 0.0
	boss.debug_next_pattern = pattern
	boss._behavior_velocity(STEP, hero.position)
	check(boss.state == boss.BossState.WINDUP and boss.active_pattern.id == pattern, "commit " + String(pattern))


func marked(boss, point: Vector2) -> bool:
	for shape: HazardShape in boss.planned_shapes:
		if shape.contains_xz(point):
			return true
	return false


func _run() -> void:
	scene = load("res://scenes/enemies/gravebound_pursuer.tscn")
	spec = load("res://data/bosses/gravebound_pursuer.tres")
	root.add_child(hero)
	var hunter = spawn()
	var resting: Vector3 = hunter._behavior_velocity(STEP, hero.position)
	hero.velocity = Vector3.BACK * 8.0
	var chase: Vector3 = hunter._behavior_velocity(STEP, hero.position)
	check(hunter.boss.catch_up_distance < spec.catch_up_distance, "earlier pursuit on the private definition")
	check(chase.length() > resting.length() + 1.0 and chase.length() <= 6.001 and chase.z > 0.0, "cut across a runner")
	check(hunter.windups_started == 0, "cooldown holds during pursuit")
	hero.velocity *= 4.0
	commit(hunter, &"pursuer_furrow")
	var aim := Vector3(8, 0, 3.2).normalized()
	check(hunter.aim_direction.is_equal_approx(aim) and hunter.planned_shapes.size() == 5, "dash lead capped")
	hero.velocity = -hero.velocity
	hunter.health = hunter.max_health * 0.5
	hunter._behavior_velocity(STEP, hero.position)
	check(hunter.phase2 and hunter.aim_direction.is_equal_approx(aim) and hunter.planned_shapes.size() == 5,
		"reversal and phase change cannot alter an existing warning")
	hunter.free()
	_crossing()
	_ring()
	_limits()
	hero.free()
	print("PURSUER TACTICS checks=", checks, " failures=", failures)
	quit(1 if failures else 0)


func _crossing() -> void:
	var hunter = spawn(true)
	var field = load("res://scripts/hazards/hazard_field.gd").new()
	root.add_child(field)
	hunter.shaped_hazard_requested.connect(func(recipe: HazardDefinition, shape: HazardShape):
		field.request_hazard(recipe, shape.anchor3(), hunter.get_instance_id(), shape))
	hunter.hazard_resolution_query = Callable(field, "has_unresolved_kind")
	hero.velocity = Vector3.RIGHT * 8.0
	commit(hunter, &"pursuer_furrow")
	check(hunter.get_phase_text() == LocText.mark("pursuer.cross_furrow"), "warn about both lanes")
	field.flush_now()
	check(field.live_hazards().size() == 10 and field.requests_rejected == 0 and field.hazards_evicted == 0,
		"two full lanes in the real field")
	var crossing := hero.position + hero.velocity * 1.3
	hero.velocity = Vector3.FORWARD * 8.0
	hero.position += hero.velocity * 0.5
	hunter._behavior_velocity(0.5, hero.position)
	check(marked(hunter, Vector2(crossing.x, crossing.z)) and not marked(hunter, Vector2(hero.position.x, hero.position.z)),
		"the crossing stays fixed and half a second of walking clears both lanes")
	field.advance(1.29)
	check(field.find_touching(crossing) == null, "full warning before the crossing")
	field.advance(0.02)
	var hit = field.find_touching(crossing)
	check(hit != null and hit.definition.hp_damage == 30.0 and not hit.definition.infects, "intercept with ordinary Furrow damage")
	check(field.find_touching(crossing + Vector3.BACK * 3.0) == null, "wings still marked")
	field.advance(0.16)
	check(field.find_touching(crossing + Vector3.BACK * 3.0) != null, "second beat reaches the wing")
	hunter._behavior_velocity(0.81, hero.position)
	hunter._behavior_velocity(1.1, hero.position)
	check(hunter.state == hunter.BossState.ATTACK, "no early recovery on a late field")
	field.advance(1.0)
	hunter._behavior_velocity(STEP, hero.position)
	check(hunter.state == hunter.BossState.RECOVERY, "recovery when both lanes have cleared")
	hunter._behavior_velocity(0.99, hero.position)
	check(hunter.state == hunter.BossState.RECOVERY and hunter.windups_started == 1, "full punish window")
	hunter.free()
	field.free()


func _ring() -> void:
	var hunter = spawn()
	hero.velocity = Vector3.RIGHT * 8.0
	commit(hunter, &"pursuer_ring")
	var center: Vector2 = hunter.planned_shapes[0].anchor
	check(center.is_equal_approx(Vector2(14.2, 0)) and marked(hunter, Vector2(19.2, 0)), "first band intercepts a straight run")
	var clear := true
	var route := Vector2.from_angle(hunter.ring_route_bearing)
	for step in range(101):
		clear = clear and not marked(hunter, center + route * step * 0.1) and not marked(hunter, center - route * step * 0.1)
	check(clear, "both straight exits stay open across all three bands")
	hunter.free()


func _limits() -> void:
	var room = spawn(true)
	room.set_arena_bounds(ROOM)
	hero.velocity = Vector3.BACK * 8.0
	commit(room, &"pursuer_furrow")
	check(room.planned_shapes.size() == 5 and is_equal_approx(room.furrow_length_snapshot, 8.9)
		and room.aim_direction.is_equal_approx(Vector3.RIGHT), "one straight wall-clipped lane")
	room.free()
	var ring = spawn(true)
	ring.set_arena_bounds(ROOM)
	hero.velocity = Vector3.RIGHT * 8.0
	commit(ring, &"pursuer_ring")
	check(ring.planned_shapes[0].anchor == Vector2.ZERO and not marked(ring, Vector2(7, 0)), "wall-side retreat stays open")
	ring.free()
	var crowded = spawn(true)
	crowded.tune.furrow_segments = PursuerTuning.MAX_FURROW_SEGMENTS
	commit(crowded, &"pursuer_furrow")
	check(crowded.planned_shapes.size() == PursuerTuning.MAX_FURROW_SEGMENTS, "oversized pair falls back to one complete lane")
	crowded.free()
	var combo = spawn(true)
	hero.position = Vector3.RIGHT * 3.0
	commit(combo, &"pursuer_cleave")
	combo._behavior_velocity(1.21, hero.position)
	combo._behavior_velocity(0.26, hero.position)
	check(combo.combo_active and combo.planned_shapes.size() == 5 and combo.windup_seconds >= 1.3,
		"cleave follow-up remains a single fully warned lane")
	combo.free()
