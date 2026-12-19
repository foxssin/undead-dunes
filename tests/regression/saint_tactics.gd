extends SceneTree

## Step a real Saint and HazardField on independent clocks. Lunge motion
## uses unobstructed space so both commitments can be inspected exactly.
const STEP := 1.0 / 60.0
const LUNGE := &"saint_lunge"
const POOLS := &"saint_pools"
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
	hero.position = Vector3.RIGHT * 8.0
	hero.velocity = Vector3.ZERO
	var saint = scene.instantiate()
	saint.player = hero
	saint.definition = spec.enemy
	saint.configure_boss(spec, 1)
	saint.screen_check_override = 1
	saint.behavior_seed = 193
	root.add_child(saint)
	saint.set_physics_process(false)
	saint._behavior_velocity(saint.boss.emerge_seconds, hero.position)
	saint.visible_time = 2.0
	if second_phase:
		saint.health = saint.max_health * 0.5
		saint._behavior_velocity(STEP, hero.position)
	return saint


func commit(saint, pattern: StringName) -> void:
	saint.cooldown_remaining = 0.0
	saint.debug_next_pattern = pattern
	saint._behavior_velocity(STEP, hero.position - saint.position)
	check(saint.state == saint.BossState.WINDUP and saint.active_pattern.id == pattern
			and saint.tell == saint.Tell.REFLECTION, "reflect " + String(pattern))


func _run() -> void:
	scene = load("res://scenes/enemies/thirsting_saint.tscn")
	spec = load("res://data/bosses/thirsting_saint.tres")
	root.add_child(hero)
	var saint = spawn()
	var walk: Vector3 = saint._behavior_velocity(STEP, hero.position)
	hero.velocity = Vector3.BACK * 8.0
	var chase: Vector3 = saint._behavior_velocity(STEP, hero.position)
	check(chase.length() > walk.length() + 1.0 and chase.length() <= 6.001 and chase.z > 0.0,
			"intercept a runner from eight metres")
	check(not saint.is_phase2() and saint.windups_started == 0, "approach respects first cooldown")
	commit(saint, POOLS)
	var points: Array = saint.strike_points.duplicate()
	saint.health = saint.max_health * 0.5
	saint._behavior_velocity(STEP, hero.position)
	check(saint.is_phase2() and points.size() == 3 and points == saint.strike_points,
			"half health preserves the existing three reflections")
	saint.free()
	_intercept()
	_pool_limits()
	_reprise()
	_lunge_limits()
	hero.free()
	print("SAINT TACTICS checks=", checks, " failures=", failures)
	quit(1 if failures else 0)


func _intercept() -> void:
	var saint = spawn(true)
	var field = load("res://scripts/hazards/hazard_field.gd").new()
	root.add_child(field)
	saint.hazard_requested.connect(func(recipe: HazardDefinition, point: Vector3):
		field.request_hazard(recipe, point, saint.get_instance_id()))
	hero.velocity = Vector3.RIGHT * 8.0
	commit(saint, POOLS)
	var origin := hero.position
	var crossing := origin + hero.velocity * 1.9
	check(saint.get_reflection_count() == 4 and saint.strike_points[-1].is_equal_approx(crossing)
			and field.requests_received == 0, "four harmless reflections, one on the escape route")
	hero.velocity = Vector3.LEFT * 8.0
	hero.position += hero.velocity * 0.5
	saint._behavior_velocity(0.75, hero.position)
	field.flush_now()
	check(saint.get_phase_text() == LocText.mark("saint.intercept_pool"), "warn about the fourth pool")
	check(saint.last_strike_seconds >= 1.19 and saint.strike_points[-1].is_equal_approx(crossing),
			"reversal and a long frame cannot move or shorten the warning")
	check(field.live_hazards().size() == 4 and field.requests_rejected == 0 and field.hazards_evicted == 0,
			"one request per reflection fits the shipped pool budget")
	field.advance(1.19)
	check(field.find_touching(crossing) == null, "no early contact")
	field.advance(0.02)
	var hit = field.find_touching(crossing)
	check(hit != null and hit.definition.hp_damage == 30.0 and not hit.definition.infects,
			"ordinary pool damage at the committed crossing")
	check(field.find_touching(origin) != null and field.find_touching(origin + Vector3.RIGHT * 2.5) == null,
			"short retreat still clears all four pools")
	saint.free()
	field.free()


func _pool_limits() -> void:
	for velocity: Vector3 in [Vector3.ZERO, Vector3.BACK * 3.2, Vector3.RIGHT * 32.0]:
		var saint = spawn(true)
		hero.velocity = velocity
		commit(saint, POOLS)
		if velocity.x > 0.0:
			check(saint.strike_points.size() == 4 and is_equal_approx(saint.strike_points[-1].distance_to(hero.position), 15.5),
					"dash lead stays bounded")
		else:
			check(saint.strike_points.size() == 3, "omit stationary or overlapping interception")
		saint.free()
	var room = spawn(true)
	room.set_arena_bounds(Rect2(-20, -20, 40, 40))
	hero.velocity = Vector3.RIGHT * 8.0
	commit(room, POOLS)
	check(room.strike_points.size() == 3, "no additional pool against walls")
	room.free()


func finish_lunge(saint) -> void:
	saint._behavior_velocity(0.61, hero.position - saint.position)
	if saint.return_lunge:
		check(saint.get_phase_text() == LocText.mark("saint.return_lunge"), "warn about the return sprint")
	check(saint.tell == saint.Tell.STRIKE and saint.last_strike_seconds >= 0.899
			and saint.current_player_attack() == null, "safe reflection followed by full lane warning")
	for step in 150:
		var velocity: Vector3 = saint._behavior_velocity(STEP, hero.position - saint.position)
		saint.position += velocity * STEP
		saint._after_move(STEP)
		if saint.state == saint.BossState.RECOVERY:
			break
	check(saint.state == saint.BossState.RECOVERY and saint.get_reflection_count() == 0
			and is_equal_approx(saint.charge_travelled, 11.0), "sprint ends at its own mark")
	saint._behavior_velocity(1.29, hero.position - saint.position)
	check(saint.state == saint.BossState.RECOVERY, "ordinary punish window")
	saint._behavior_velocity(0.02, hero.position - saint.position)


func _reprise() -> void:
	var saint = spawn(true)
	hero.position.x = 5.5
	commit(saint, LUNGE)
	finish_lunge(saint)
	saint._behavior_velocity(STEP, hero.position - saint.position)
	check(saint.return_lunge and saint.tell == saint.Tell.REFLECTION and saint.get_reflection_count() == 1
			and saint.aim_direction.is_equal_approx(Vector3.LEFT) and saint.windups_started == 2,
			"new reflection and fresh heading for a single return")
	finish_lunge(saint)
	saint._behavior_velocity(STEP, hero.position - saint.position)
	check(not saint.return_lunge and saint.windups_started == 2 and saint.cooldown_remaining > 2.0,
			"no third sprint")
	saint.free()


func _lunge_limits() -> void:
	var fast = spawn(true)
	hero.velocity = Vector3.BACK * 32.0
	commit(fast, LUNGE)
	check(fast.aim_direction.is_equal_approx(Vector3(8, 0, 2.4).normalized()), "initial lead capped")
	fast.free()
	for reason in ["range", "sight", "first_phase", "walls"]:
		var saint = spawn(reason != "first_phase")
		hero.position.x = 5.5
		if reason == "walls":
			saint.set_arena_bounds(Rect2(-20, -20, 40, 40))
		commit(saint, LUNGE)
		finish_lunge(saint)
		if reason == "range":
			hero.position.x = -3.0
		if reason == "sight":
			saint.screen_check_override = 0
		saint._behavior_velocity(STEP, hero.position - saint.position)
		check(saint.state == saint.BossState.APPROACH and saint.cooldown_remaining > 2.0,
				"no return after " + reason)
		saint.free()
