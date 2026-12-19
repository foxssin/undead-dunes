extends SceneTree

## Drive the real boss's state clock deterministically without applying player
## damage or spawning other actors. The arena suite covers sweep and field hits.
const STEP := 1.0 / 60.0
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


func spawn(stage: int):
	var boss = scene.instantiate()
	hero.position = Vector3.RIGHT * 12.0
	hero.velocity = Vector3.ZERO
	boss.player = hero
	boss.definition = spec.enemy
	boss.configure_boss(spec, stage)
	boss.configure_stage_escalation(true)
	boss.screen_check_override = 1
	root.add_child(boss)
	boss.set_physics_process(false)
	boss._behavior_velocity(boss.boss.emerge_seconds, hero.position)
	boss.visible_time = 2.0
	return boss


func tick(boss, seconds: float) -> void:
	var motion: Vector3 = boss._behavior_velocity(seconds, hero.position - boss.position)
	boss.position += motion * seconds
	boss._after_move(seconds)


func sprint(stage: int, cancel := false):
	var boss = spawn(stage)
	hero.velocity = Vector3.BACK * 20.0
	boss.cooldown_remaining = 0.0
	tick(boss, STEP)
	check(boss.state == boss.BossState.WINDUP and boss.active_pattern.kind == BossAttackPattern.Kind.CHARGE, "charge tell")
	var lane: Vector3 = boss.aim_direction
	check(lane.is_equal_approx(Vector3(12, 0, 2.8).normalized()), "lead bounded even through a dash")
	hero.velocity = Vector3.FORWARD * 8.0
	tick(boss, STEP)
	check(boss.aim_direction.is_equal_approx(lane), "reversing cannot pivot a committed warning")
	if cancel:
		boss.cancel_tracked_charge()
	else:
		for i in 240:
			tick(boss, STEP)
			if boss.state == boss.BossState.RECOVERY:
				break
	check(boss.state == boss.BossState.RECOVERY, "ordinary charge recovery")
	var duration: float = boss.active_pattern.recovery_seconds * boss.recovery_scale
	tick(boss, duration - STEP)
	check(boss.state == boss.BossState.RECOVERY, "full punish window")
	tick(boss, STEP * 1.1)
	check(boss.state == boss.BossState.APPROACH and boss.cooldown_remaining > 1.0, "approach before combo")
	hero.velocity = Vector3.ZERO
	return boss


func _run() -> void:
	# Load the gameplay scene after the test runner has installed autoloads.
	scene = load("res://scenes/enemies/dune_abomination.tscn")
	spec = load("res://data/bosses/dune_abomination.tres")
	root.add_child(hero)
	var chase = spawn(1)
	var relative := Vector3.RIGHT * 10.0
	var stationary: Vector3 = chase._behavior_velocity(STEP, relative)
	hero.velocity = Vector3.BACK * 8.0
	var running: Vector3 = chase._behavior_velocity(STEP, relative)
	check(stationary.is_equal_approx(Vector3.RIGHT * chase.boss.approach_speed), "stationary approach")
	check(running.length() > stationary.length() + 1.0 and running.length() <= 6.001 and running.z > 0, "pursuit cuts across a strafe")
	chase.free()
	var close = sprint(1)
	# Moderate strafe, below the distance-relative prediction cap. The
	# sprint fixture above separately checks the capped branch.
	hero.velocity = Vector3.BACK * 1.5
	hero.position = close.position + Vector3.RIGHT * 4.0
	tick(close, close.escalation_tune.finisher_delay - STEP)
	check(close.state == close.BossState.APPROACH, "no early finisher")
	var crossing: Vector3 = (hero.position - close.position + hero.velocity * close.escalation_tune.intercept_seconds).normalized()
	check(hero.velocity.length() * close.escalation_tune.intercept_seconds < hero.position.distance_to(close.position) * 0.4, "strafe stays below the interception cap after pursuit")
	tick(close, STEP * 1.1)
	check(close.state == close.BossState.WINDUP and close.active_pattern.kind == BossAttackPattern.Kind.SLAM, "close slam")
	check(close.hazard_attack_serial == 2 and close.windup_seconds >= 1.1 and close.pulse_positions.size() == 6, "distinct fully marked attack")
	if not close.pulse_positions.is_empty():
		check((close.pulse_positions[0] - close.slam_center).normalized().is_equal_approx(crossing), "first column cuts off the strafe")
	close.free()
	var far = sprint(2)
	hero.position = far.position + Vector3.RIGHT * 8.5
	tick(far, far.escalation_tune.finisher_delay)
	check(far.state == far.BossState.WINDUP and far.active_pattern.kind == BossAttackPattern.Kind.QUAKE, "retreat quake")
	check(far.quake_shapes.size() == 6 and far.windup_seconds >= 1.39, "all gaps telegraphed")
	check(absf(angle_difference(far.quake_gap_bearing, deg_to_rad(-24.0))) < 0.001, "open desert angled corridor")
	far.free()
	var bounded = sprint(2)
	bounded.set_arena_bounds(Rect2(-30, -30, 60, 60))
	hero.position = bounded.position + Vector3.RIGHT * 8.5
	tick(bounded, bounded.escalation_tune.finisher_delay)
	check(bounded.quake_shapes.size() == 6 and is_zero_approx(bounded.quake_gap_bearing), "bounded room keeps radial exit")
	bounded.free()
	for reason in ["cancelled", "hidden", "outside", "unresolved"]:
		var miss = sprint(2, reason == "cancelled")
		hero.position = miss.position + Vector3.RIGHT * (12.0 if reason == "outside" else 4.0)
		if reason == "hidden":
			miss.screen_check_override = 0
		if reason == "unresolved":
			miss.quake_resolution_query = func(_id): return true
		tick(miss, miss.escalation_tune.finisher_delay)
		miss.screen_check_override = 1
		miss.quake_resolution_query = Callable()
		hero.position = miss.position + Vector3.RIGHT * 4.0
		tick(miss, 0.6)
		check(miss.state == miss.BossState.APPROACH and miss.windups_started == 1 and miss.cooldown_remaining > 0.0, reason)
		miss.free()
	hero.free()
	print("ABOMINATION TACTICS checks=", checks, " failures=", failures)
	quit(1 if failures else 0)
