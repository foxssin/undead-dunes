extends SceneTree

## Drive a real Gravekeeper on an open section of Necropolis floor and
## inspect the actual contact shapes emitted on each windup.
const SHOVEL := BossAttackPattern.Kind.SHOVEL
const GATES := BossAttackPattern.Kind.GATES
const PORTALS := BossAttackPattern.Kind.PORTALS
const STEP := 1.0 / 60.0
var scene: PackedScene
var spec: BossDefinition
var hero := CharacterBody3D.new()
var pieces: Array[HazardShape] = []
var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func spawn(enraged := true):
	hero.position = Vector3.RIGHT * 8.0
	hero.velocity = Vector3.ZERO
	pieces.clear()
	var keeper = scene.instantiate()
	keeper.player = hero
	keeper.definition = spec.enemy
	keeper.configure_boss(spec, 1)
	keeper.screen_check_override = 1
	keeper.set_arena_bounds(Rect2(-40, -40, 80, 80))
	keeper.behavior_seed = 193
	root.add_child(keeper)
	keeper.set_physics_process(false)
	keeper._behavior_velocity(keeper.boss.emerge_seconds, hero.position)
	keeper.visible_time = 2.0
	if enraged:
		keeper.health = keeper.max_health * 0.5
		keeper._behavior_velocity(STEP, hero.position)
	keeper.shaped_hazard_requested.connect(func(_recipe: HazardDefinition, shape: HazardShape):
		pieces.append(shape))
	return keeper


func commit(keeper, kind: int) -> void:
	keeper._start_windup(keeper.pattern_of_kind(kind), hero.position - keeper.position)
	check(keeper.planned_kind == kind and keeper.state == keeper.BossState.WINDUP
		and keeper.current_player_attack() == null, "windup has no body hit")


func _run() -> void:
	scene = load("res://scenes/enemies/gravekeeper.tscn")
	spec = load("res://data/bosses/gravekeeper.tres")
	root.add_child(hero)
	var calm = spawn(false)
	var walk: Vector3 = calm._behavior_velocity(STEP, hero.position)
	hero.velocity = Vector3.RIGHT * 8.0
	var chase: Vector3 = calm._behavior_velocity(STEP, hero.position)
	check(chase.length() > walk.length() + 1.0 and chase.length() <= 6.001, "pursuit ramps by eight metres")
	commit(calm, GATES)
	var gap: Vector3 = calm.gate_gap_center
	calm.health = 0.4 * calm.max_health
	calm._behavior_velocity(STEP, hero.position)
	check(calm.is_enraged() and pieces.size() == 4 and gap.x < hero.position.x and gap == calm.gate_gap_center,
		"enraging cannot move or extend the calm warning")
	calm.free()
	_shovel()
	_gates()
	_portals()
	hero.free()
	print("GRAVEKEEPER TACTICS checks=", checks, " failures=", failures)
	quit(1 if failures else 0)


func _shovel() -> void:
	var keeper = spawn()
	hero.position.x = 4.0
	hero.velocity = Vector3.BACK * 24.0
	commit(keeper, SHOVEL)
	var heading: Vector3 = keeper.aim_direction
	check(heading.z > 0.2 and heading.x > 0.92 and pieces.size() == 1 and pieces[0].sight_check,
		"bounded lead and a single sight-checked sweep")
	hero.velocity *= -1.0
	keeper._behavior_velocity(1.05, hero.position)
	check(keeper.state == keeper.BossState.WINDUP and keeper.aim_direction == heading
		and pieces[0].direction().is_equal_approx(Vector2(heading.x, heading.z)), "locked through reversal")
	keeper.free()


func covered(point: Vector3) -> bool:
	for shape in pieces:
		if shape.contains_point(point):
			return true
	return false


func _gates() -> void:
	var keeper = spawn()
	hero.velocity = Vector3.RIGHT * 8.0
	var crossing := hero.position + hero.velocity * 1.58
	commit(keeper, GATES)
	var gap: Vector3 = keeper.gate_gap_center
	check(pieces.size() == 6 and covered(crossing) and not covered(gap)
		and is_equal_approx(gap.distance_to(crossing), 1.8), "one step sideways clears the projected wall")
	hero.velocity *= -1.0
	keeper._behavior_velocity(1.35, hero.position)
	check(keeper.state == keeper.BossState.WINDUP and gap == keeper.gate_gap_center
		and pieces.size() == 6, "wall is stable for the full warning")
	keeper.free()
	for reason in ["prop", "edge", "dash", "stationary", "closing"]:
		var fallback = spawn()
		hero.velocity = Vector3.RIGHT * 8.0
		match reason:
			"prop": fallback.set_blocked_zones([Rect2(14, -0.5, 0.1, 1)])
			"edge": fallback.set_arena_bounds(Rect2(-20, -20, 40, 40))
			"dash": hero.velocity *= 4.0
			"stationary": hero.velocity = Vector3.ZERO
			"closing": hero.velocity *= -1.0
		commit(fallback, GATES)
		check(fallback.gate_gap_center.x < hero.position.x and not covered(fallback.gate_gap_center),
			"normal wall and clear gap for " + reason)
		fallback.free()


func _portals() -> void:
	for blocked in [false, true]:
		var keeper = spawn()
		if blocked:
			keeper.set_blocked_zones([Rect2(12, -0.5, 0.1, 1)])
		hero.velocity = Vector3.RIGHT * 8.0
		var crossing := hero.position + hero.velocity * 2.2
		commit(keeper, PORTALS)
		check(pieces.size() == 5 and covered(hero.position) and covered(crossing) != blocked,
			"first bonus slot predicts an open crossing or falls back to the ring")
		if not blocked:
			check(pieces.size() == 5 and pieces[3].contains_point(crossing)
				and is_equal_approx(pieces[3].extra_warning, 0.9), "prediction uses the second wave clock")
		keeper.free()
