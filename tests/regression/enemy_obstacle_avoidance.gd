extends SceneTree

# ---------------------------------------------------------------------------
# ENEMY OBSTACLE AVOIDANCE: enemies route AROUND blocking static scenery
# (desert cacti, walls) and resume their normal behaviour
# (scripts/enemies/terrain_steering.gd, scripts/enemies/
# terrain_steering_budget.gd, enemy.gd TERRAIN STEERING).
#
#   architecture  one hook in the common physics step, no RNG / scan / node /
#                 body move / layer change in the steering, one native query
#                 call site (source checks read EXECUTABLE code only, never
#                 comments), the fair per-tick budget (real physics ticks)
#   root cause    CONTROL: with steering disabled (a test-only runtime script)
#                 a Walker aimed head-on at a real cactus stays pinned
#   routes        real generated cactus colliders (cactus.tscn): mirrored
#                 single cactus (Walker, Runner speed), head-on tie, one side
#                 blocked (both mirrors), starting in contact, a 3-cactus
#                 cluster, a body-traversable gap (used directly) and an
#                 impassable gap (gone around), a finite wall, a reachable
#                 U-shaped pocket (Runner and Walker leave it, temporarily
#                 AWAY from the player), the player walking around a wall,
#                 a collider removed and a cactus recycled mid-detour, a
#                 sealed enclosure and an endless boundary wall (bounded,
#                 collision-safe, SEALED, then resting), a walkable ramp
#   archetypes    Scarab weave in open space and after a detour, Runner open
#                 speed, Jackal approach / circling past a cactus / committed
#                 charge never redirected, Tank, Bloated, surfaced Scorpion
#                 and its fixed burrow/tunnel, airborne Vulture never steers,
#                 Dune Abomination approach and its committed charge, the
#                 Thirsting Saint's approach; the per-phase eligibility table
#   crowds        a pure body jam creates no steering state and still rests;
#                 mixed body/scenery contact; knockback and shoves are never
#                 redirected and never start a detour; Heavy Impact procs once;
#                 two detours meeting head-on along one wall each YIELD to
#                 their other side (no 12 s timeout wait), while a detour
#                 behind an ordinary (not scenery-held) body keeps queueing
#   stress        240 real actors against a CLOSED ring of walls (every one
#                 blocked) and against a ring with gaps (progress), measured
#                 probes per tick, fairness, states, time; 240 Walkers at 240
#                 separate cacti (every one blocked by scenery alone: the
#                 24-probe budget really saturates, all admitted fairly);
#                 240 Runners and Scarabs in the real Cistern room geometry
#   real arena    real generated cacti in the real surface; the director's
#                 run budget; pause freezes a detour (no burst); a recycled
#                 desert tile ends the detour; travel releases every state;
#                 Restart starts a fresh budget; a routed zombie infects once
#                 through the real contact poll
#
# Physics runs only through real physics frames. Every actor of a sandbox
# shares ONE TerrainSteeringBudget (as in a run). Test actors are marked
# is_event_protected so distance cleanup can never be mistaken for success.
# Headless wall-clock lines are informational only (not rendered FPS).
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/enemy_obstacle_avoidance.gd
# Prints "ENEMY OBSTACLE AVOIDANCE checks=N failures=M"; exits 1 on failure.
# All four persistence leases are taken before the first scene; the real
# input, locale, audio and progress files are compared by SHA-256.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PLAYER_SCENE := "res://scenes/player/player.tscn"
const ENEMY_SCENE := "res://scenes/enemies/enemy.tscn"
const CACTUS_SCENE := "res://scenes/environment/cactus.tscn"
const CISTERN_SCENE := "res://scenes/areas/cistern_area.tscn"
const BODY := preload("res://scripts/physics/body_contacts.gd")
# Neither steering script references an autoload, so they may be preloaded.
# enemy.gd and the SpawnDirector are only reached at runtime.
const TerrainSteering := preload("res://scripts/enemies/terrain_steering.gd")
const TerrainBudget := preload("res://scripts/enemies/terrain_steering_budget.gd")
const ImpactContext := preload("res://scripts/combat/impact_context.gd")
const WALKER := "res://data/enemies/walker.tres"
const RUNNER := "res://data/enemies/runner.tres"
const SCARAB := "res://data/enemies/scarab.tres"
const JACKAL := "res://data/enemies/jackal.tres"
const SCORPION := "res://data/enemies/burrowing_scorpion.tres"
const VULTURE := "res://data/enemies/carrion_vulture.tres"
const TANK := "res://data/enemies/tank.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const ABOMINATION := "res://data/enemies/dune_abomination.tres"
const SAINT := "res://data/enemies/thirsting_saint.tres"
const STEERING_SOURCE := "res://scripts/enemies/terrain_steering.gd"
const BUDGET_SOURCE := "res://scripts/enemies/terrain_steering_budget.gd"
const PERSISTENCE_FILES: Array[String] = ["user://input_settings.cfg", "user://locale_settings.cfg",
	"user://audio_settings.cfg", "user://profiles/local/profile.json"]
const CHARACTER_PISTOL := 0
const PLAYER_RADIUS := 0.45
# Planar penetration tolerated before a sample counts as an illegal crossing
# (solver margins and the one-step contact resolution).
const CROSS_TOLERANCE := 0.08

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var sandbox: Node3D
var hero: CharacterBody3D
var budget: TerrainBudget
# Live obstacle records: {"kind": "circle"|"box", "node": Node3D, "size": Vector3}.
var obstacles: Array[Dictionary] = []


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps_before := _persistence_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	_test_architecture()
	await _test_budget_fairness()
	await _test_root_cause_control()
	await _test_single_cactus()
	await _test_one_side_blocked()
	await _test_touching_and_cluster()
	await _test_gaps()
	await _test_finite_wall_and_u_shape()
	await _test_moving_player()
	await _test_removed_and_recycled()
	await _test_sealed_and_boundary()
	await _test_slope()
	await _test_archetypes()
	await _test_bosses()
	await _test_phase_eligibility()
	await _test_crowds_and_impulses()
	await _test_body_queue_yield()
	await _test_stress_blocked()
	await _test_stress_saturated()
	await _test_cistern_crowd()
	await _test_real_arena()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	check(_persistence_stamps() == stamps_before, "the real input, locale, audio and progress files are unchanged")
	await create_timer(0.3, true, false, true).timeout
	print("ENEMY OBSTACLE AVOIDANCE checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------- helpers --

func _persistence_stamps() -> Dictionary:
	var stamps := {}
	for path in PERSISTENCE_FILES:
		stamps[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return stamps


func planar(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func step_bound(speed: float) -> float:
	# The largest planar step a body may take at `speed` (never faster).
	return speed / float(Engine.physics_ticks_per_second) * 1.12 + 0.012


func new_sandbox() -> void:
	# A flat floor (not an obstacle record) and the real player at the origin.
	paused = false
	session.selected_character = CHARACTER_PISTOL
	session.selected_mode = 0
	var scene := Node3D.new()
	scene.name = "ObstacleAvoidanceSandbox"
	var floor_body := _static_box(Vector3(0.0, -0.2, 0.0), Vector3(240.0, 0.4, 240.0))
	scene.add_child(floor_body)
	var actor := (load(PLAYER_SCENE) as PackedScene).instantiate() as CharacterBody3D
	scene.add_child(actor)
	change_scene_to_node(scene)
	await frames(3)
	sandbox = scene
	hero = actor
	hero.global_position = Vector3.ZERO
	hero.velocity = Vector3.ZERO
	obstacles.clear()
	budget = TerrainBudget.new()
	await physics(3)


func _static_box(center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = BODY.WORLD
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = center
	return body


func add_box(center: Vector3, size: Vector3) -> StaticBody3D:
	# An axis-aligned wall on world layer 1, recorded as an obstacle.
	var body := _static_box(center, size)
	body.name = "Wall"
	sandbox.add_child(body)
	obstacles.append({"kind": "box", "node": body, "size": size})
	return body


func add_cactus(center: Vector3) -> StaticBody3D:
	# The REAL cactus scene, placed so its collider (offset inside the scene)
	# stands at `center`.
	var cactus := (load(CACTUS_SCENE) as PackedScene).instantiate() as StaticBody3D
	var shape_node := cactus.get_node("CollisionShape3D") as CollisionShape3D
	cactus.position = Vector3(center.x - shape_node.position.x, 0.0, center.z - shape_node.position.z)
	sandbox.add_child(cactus)
	obstacles.append({"kind": "circle", "node": cactus})
	return cactus


func track_real_cactus(cactus: StaticBody3D) -> void:
	obstacles.append({"kind": "circle", "node": cactus})


func collider_center(cactus: Node3D) -> Vector3:
	var shape_node := cactus.get_node("CollisionShape3D") as CollisionShape3D
	return shape_node.global_position


func collider_radius(cactus: Node3D) -> float:
	var shape_node := cactus.get_node("CollisionShape3D") as CollisionShape3D
	var cylinder := shape_node.shape as CylinderShape3D
	return cylinder.radius if cylinder != null else 1.0


func clearance(at: Vector3, radius: float) -> float:
	# Smallest planar gap between a body of `radius` at `at` and any live
	# obstacle collider (negative = inside it). A record whose collider was
	# freed (the removed-collider case) or is out of the tree (a recycled
	# cactus) is skipped; the RAW Variant is validated BEFORE any cast, since
	# casting a freed object is itself a script error. Every other record is
	# still measured.
	var best := 99.0
	for entry in obstacles:
		var candidate: Variant = entry["node"]
		if not is_instance_valid(candidate):
			continue
		var node := candidate as Node3D
		if node == null or not node.is_inside_tree():
			continue
		var gap := 99.0
		if String(entry["kind"]) == "circle":
			gap = planar(at, collider_center(node)) - collider_radius(node) - radius
		else:
			var size: Vector3 = entry["size"]
			var center := node.global_position
			var dx := absf(at.x - center.x) - size.x * 0.5
			var dz := absf(at.z - center.z) - size.z * 0.5
			var outside := Vector2(maxf(dx, 0.0), maxf(dz, 0.0)).length()
			var inside := minf(maxf(dx, dz), 0.0)
			gap = outside + inside - radius
		best = minf(best, gap)
	return best


func add_enemy(path: String, at: Vector3, shared_budget: bool = true) -> CharacterBody3D:
	# The SpawnDirector instancing contract: definition, player, budget and
	# the spawn transform before add_child. Protected so distance cleanup can
	# never remove a test actor; off screen so no attack starts by itself.
	var definition: EnemyDefinition = load(path)
	var scene: PackedScene = definition.scene
	if scene == null:
		scene = load(ENEMY_SCENE)
	var enemy := scene.instantiate() as CharacterBody3D
	_prepare_enemy(enemy, definition, at, shared_budget)
	sandbox.add_child(enemy)
	return enemy


func _prepare_enemy(enemy: CharacterBody3D, definition: EnemyDefinition, at: Vector3, shared_budget: bool) -> void:
	enemy.set("definition", definition)
	enemy.set("player", hero)
	enemy.set("is_event_protected", true)
	# Reproducible behaviour (weave phase, orbit direction, tie-breaks).
	enemy.set("behavior_seed", 4242 + sandbox.get_child_count())
	if "screen_check_override" in enemy:
		enemy.set("screen_check_override", 0)
	if shared_budget:
		enemy.call("bind_terrain_budget", budget)
	enemy.position = sandbox.to_local(at)


func make_passive(enemy: Node) -> void:
	enemy.set("movement_speed", 0.0)
	var charge: Variant = enemy.get("attack")
	if charge is ChargeAttack:
		(charge as ChargeAttack).circle_speed = 0.0
	var boss: Variant = enemy.get("boss")
	if boss is BossDefinition:
		(boss as BossDefinition).approach_speed = 0.0
		(boss as BossDefinition).catch_up_speed = 0.0


func speed_of(enemy: Node) -> float:
	return float(enemy.get("movement_speed"))


func steering_of(enemy: Variant) -> TerrainSteering:
	# Variant on purpose: a freed actor must be rejected BEFORE any typed
	# parameter check or cast touches it.
	if not is_instance_valid(enemy):
		return null
	return (enemy as Node).call("get_terrain_steering") as TerrainSteering


func is_detouring(enemy: Variant) -> bool:
	return is_instance_valid(enemy) and bool((enemy as Node).call("is_terrain_detouring"))


func enum_value(node: Node, enum_name: String, key: String) -> int:
	var script: Script = node.get_script()
	while script != null:
		var constants: Dictionary = script.get_script_constant_map()
		if constants.has(enum_name):
			return int((constants[enum_name] as Dictionary)[key])
		script = script.get_base_script()
	return -1


func until(seconds: float, predicate: Callable) -> bool:
	for index in range(steps(seconds)):
		if bool(predicate.call()):
			return true
		await physics_frame
	return bool(predicate.call())


func chase(enemy: CharacterBody3D, seconds: float, mover: Callable = Callable(), reach: float = -1.0) -> Dictionary:
	# Real physics frames until the enemy reaches the player (or the time
	# bound). Records clearance to every live obstacle, the largest step,
	# the extent of the path and the steering's side switches.
	var radius := float(enemy.call("get_body_radius"))
	var goal := reach if reach > 0.0 else radius + PLAYER_RADIUS + 0.4
	var result := {"reached": false, "time": -1.0, "min_clearance": 99.0, "max_step": 0.0, "min_z": 99.0,
		"max_z": -99.0, "min_x": 99.0, "max_x": -99.0, "max_y": -99.0, "freed": false, "max_switches": 0}
	var last := enemy.global_position
	var ticks := float(Engine.physics_ticks_per_second)
	for index in range(steps(seconds)):
		if mover.is_valid():
			mover.call(index)
		await physics_frame
		if not is_instance_valid(enemy) or not enemy.is_inside_tree():
			result["freed"] = true
			break
		var at := enemy.global_position
		result["max_step"] = maxf(float(result["max_step"]), planar(at, last))
		last = at
		result["min_clearance"] = minf(float(result["min_clearance"]), clearance(at, radius))
		result["min_z"] = minf(float(result["min_z"]), at.z)
		result["max_z"] = maxf(float(result["max_z"]), at.z)
		result["min_x"] = minf(float(result["min_x"]), at.x)
		result["max_x"] = maxf(float(result["max_x"]), at.x)
		result["max_y"] = maxf(float(result["max_y"]), at.y)
		var steering := steering_of(enemy)
		if steering != null:
			result["max_switches"] = maxi(int(result["max_switches"]), steering.switches)
		if planar(at, hero.global_position) <= goal:
			result["reached"] = true
			result["time"] = float(index + 1) / ticks
			break
	var steering_end := steering_of(enemy)
	result["detours"] = steering_end.detours if steering_end != null else 0
	result["recoveries"] = steering_end.recoveries if steering_end != null else 0
	result["seals"] = steering_end.seals if steering_end != null else 0
	result["casts"] = steering_end.casts if steering_end != null else 0
	result["mode"] = steering_end.get_mode_name() if steering_end != null else "NONE"
	return result


func expect_route(label: String, result: Dictionary, speed: float) -> void:
	check(bool(result["reached"]), "%s: reaches the player (%.2f s)" % [label, float(result["time"])])
	check(not bool(result["freed"]), "%s: the actor was never removed (no despawn taken for success)" % label)
	check(float(result["min_clearance"]) > -CROSS_TOLERANCE,
		"%s: never crosses a collider (closest %.3f m)" % [label, float(result["min_clearance"])])
	check(float(result["max_step"]) <= step_bound(speed),
		"%s: no teleport and never faster than its speed (largest step %.3f m)" % [label, float(result["max_step"])])
	check(int(result["max_switches"]) <= TerrainSteering.MAX_SWITCHES,
		"%s: bounded side switches (%d)" % [label, int(result["max_switches"])])


# ------------------------------------------------- architecture, budget --

func executable_source(path: String) -> String:
	# The script WITHOUT its comments (whole-line and trailing "#" comments
	# outside string literals). Source-token checks count CODE only: header
	# prose that names an API (e.g. the budget's documentation of its one
	# cast_motion() call) must neither fail a count nor satisfy a presence
	# check.
	var kept := PackedStringArray()
	for line: String in FileAccess.get_file_as_string(path).split("\n"):
		kept.append(strip_comment(line))
	return "\n".join(kept)


func strip_comment(line: String) -> String:
	# Cuts a GDScript line at the first "#" that is not inside a "..." or
	# '...' literal (escapes honoured). The sources checked here use no
	# multi-line string literals.
	var quote := ""
	var index := 0
	while index < line.length():
		var character := line[index]
		if not quote.is_empty():
			if character == "\\":
				index += 2
				continue
			if character == quote:
				quote = ""
		elif character == "\"" or character == "'":
			quote = character
		elif character == "#":
			return line.substr(0, index)
		index += 1
	return line


func _test_architecture() -> void:
	# The comment stripper itself: prose goes, code (and a "#" inside a
	# string) stays.
	check(strip_comment("\t# PhysicsDirectSpaceState3D.cast_motion() once").strip_edges().is_empty()
		and strip_comment("\tvar result := space.cast_motion(_params)  # the one call") == "\tvar result := space.cast_motion(_params)  "
		and strip_comment("\tprint(\"#1 \\\" # still text\") # note") == "\tprint(\"#1 \\\" # still text\") ",
		"source checks strip comments only (whole-line, trailing; never inside strings)")
	var enemy_text := executable_source("res://scripts/enemies/enemy.gd")
	check(enemy_text.contains("func _terrain_steering_kind") and enemy_text.contains("_terrain.steer(")
		and enemy_text.contains("_observe_terrain("), "enemy.gd routes every variant's locomotion through one steering hook")
	check(not enemy_text.contains("get_nodes_in_group(") and not enemy_text.contains("get_children()"),
		"enemy.gd still scans no crowd")
	for path in [STEERING_SOURCE, BUDGET_SOURCE]:
		check(not FileAccess.get_file_as_string(path).is_empty(), "%s is readable" % path)
		var text := executable_source(path)
		for token in ["randf", "randi(", "RandomNumberGenerator", "randomize", "get_nodes_in_group", "get_children",
				"find_child", "Timer.new", "Node3D.new", "queue_free(", "remove_child(", "add_child(",
				"global_position =", "velocity =", "collision_layer =", "set_collision", "NavigationServer", "AStar"]:
			check(not text.contains(token), "%s never uses %s (no RNG, scan, node, body move, layer change or global search)"
				% [path.get_file(), token])
	# Executable code only: the budget's header documents its one
	# PhysicsDirectSpaceState3D.cast_motion() call in prose, which is not a
	# query. The REAL per-call counter (budget.casts == engine calls) is
	# validated on real physics by the saturation and sealed-ring cases.
	var budget_text := executable_source(BUDGET_SOURCE)
	var steering_text := executable_source(STEERING_SOURCE)
	check(budget_text.count("cast_motion(") == 1 and not budget_text.contains("intersect_"),
		"the budget owns exactly one native query call site (%d in executable code)" % budget_text.count("cast_motion("))
	check(not steering_text.contains("cast_motion(") and not steering_text.contains("intersect_"),
		"per-agent steering never queries the space except through the budget")
	for path in ["res://scripts/enemies/jackal_enemy.gd", "res://scripts/enemies/burrowing_scorpion.gd",
			"res://scripts/enemies/carrion_vulture.gd", "res://scripts/enemies/dune_abomination.gd"]:
		var text := executable_source(path)
		check(text.contains("func _terrain_steering_kind") and not text.contains("move_and_slide(")
			and not text.contains("func _physics_process"), "%s answers the steering hook per phase, no own physics step" % path.get_file())
	for path in ["res://scripts/enemies/scarab_enemy.gd", "res://scripts/enemies/thirsting_saint.gd"]:
		check(not executable_source(path).contains("func _terrain_steering_kind"),
			"%s inherits its steering rule (no duplicate)" % path.get_file())
	# Bloated (poison spit) is a PHASE-HOOK specialist: its hook only
	# disables steering during SPIT_WARNING and otherwise defers to super();
	# it owns no physics step and no steering algorithm of its own. The live
	# per-phase answers are checked in _test_phase_eligibility.
	var bloated_text := executable_source("res://scripts/enemies/bloated_enemy.gd")
	check(bloated_text.contains("func _terrain_steering_kind() -> int:") and bloated_text.contains("spit_state == SPIT_WARNING")
		and bloated_text.contains("return TerrainSteering.KIND_NONE") and bloated_text.contains("return super()"),
		"bloated_enemy.gd answers the steering hook per spit phase (NONE in SPIT_WARNING, else super)")
	check(not bloated_text.contains("move_and_slide(") and not bloated_text.contains("func _physics_process")
		and not bloated_text.contains("func _terrain_kind_now") and not bloated_text.contains("_terrain.steer(")
		and not bloated_text.contains("_observe_terrain(") and not bloated_text.contains("TerrainSteering.new")
		and not bloated_text.contains("cast_motion("),
		"bloated_enemy.gd has no own physics step and no duplicate steering algorithm")
	check(TerrainBudget.MAX_CASTS_PER_TICK == 24 and TerrainBudget.MAX_CASTS_PER_REQUEST == 2 and TerrainBudget.WORLD_MASK == BODY.WORLD,
		"hard bounds: 24 probes per tick per run, 2 per admission, world layer only")
	var clamp_probe := TerrainBudget.new()
	clamp_probe.max_casts_per_tick = 0
	check(clamp_probe.max_casts_per_tick == 1, "the per-tick bound never drops to zero")
	clamp_probe.max_casts_per_tick = 100000
	check(clamp_probe.max_casts_per_tick == TerrainBudget.HARD_MAX_CASTS_PER_TICK, "the per-tick bound is hard capped")
	var director_text := FileAccess.get_file_as_string("res://scripts/director/spawn_director.gd")
	check(director_text.contains("bind_terrain_budget(terrain_budget)") and director_text.contains("reset_terrain_steering"),
		"the director binds its run budget to every enemy and resets a relocated carrier")


func _test_budget_fairness() -> void:
	# Twelve agents ask for 2 probes each on real physics ticks against a
	# capacity of 4. Waiting agents are served in order within
	# ceil(demand / capacity) ticks, a late newcomer never overtakes them, and
	# no tick exceeds the capacity.
	var fair := TerrainBudget.new()
	fair.max_casts_per_tick = 4
	var count := 12
	var late := count - 1
	var served: Array[int] = []
	var deferred: Array[bool] = []
	for index in range(count):
		served.append(-1)
		deferred.append(false)
	var worst_tick := 0
	for tick in range(14):
		var granted := 0
		for agent in range(count):
			if served[agent] >= 0 or (agent == late and tick < 2):
				continue
			if fair.try_acquire(2, deferred[agent]):
				served[agent] = tick
				deferred[agent] = false
				granted += 2
			else:
				deferred[agent] = true
		worst_tick = maxi(worst_tick, granted)
		await physics_frame
	var all_served := true
	var last_early := 0
	for agent in range(count):
		if served[agent] < 0:
			all_served = false
		if agent != late:
			last_early = maxi(last_early, served[agent])
	check(all_served, "every waiting agent is admitted (%s)" % str(served))
	check(worst_tick <= 4, "no tick grants more than the capacity (%d)" % worst_tick)
	check(last_early <= int(ceilf(float(count * 2) / 4.0)) + 1, "the waiting agents are served within ceil(demand / capacity) ticks (%d)" % last_early)
	check(served[late] >= last_early, "a late request never overtakes agents that were already waiting (%d >= %d)" % [served[late], last_early])
	for agent in range(1, late):
		if served[agent] < served[agent - 1]:
			check(false, "waiting agents are served in order (%s)" % str(served))
			break
	check(fair.deferrals > 0 and fair.granted == count, "deferrals are counted (%d), every agent granted once" % fair.deferrals)


# ------------------------------------------------------------ root cause --

func _test_root_cause_control() -> void:
	# CONTROL: the same Walker with steering DISABLED (a test-only runtime
	# subclass answering KIND_NONE) aimed head-on at a real cactus collider.
	await new_sandbox()
	add_cactus(Vector3(4.5, 0.0, 0.0))
	var control_script := GDScript.new()
	control_script.source_code = "extends \"res://scripts/enemies/enemy.gd\"\n\n\nfunc _terrain_steering_kind() -> int:\n\treturn 0\n"
	check(control_script.reload() == OK, "the test-only control script compiles")
	var control := (load(ENEMY_SCENE) as PackedScene).instantiate() as CharacterBody3D
	control.set_script(control_script)
	_prepare_enemy(control, load(WALKER) as EnemyDefinition, Vector3(9.0, 0.0, 0.0), true)
	sandbox.add_child(control)
	var result := await chase(control, 4.0)
	var at := control.global_position
	print("ENEMY OBSTACLE AVOIDANCE root cause: steering disabled, Walker at x %.2f z %.3f after 4 s, %d rest steps"
		% [at.x, at.z, int(control.get("crowd_rest_steps"))])
	check(not bool(result["reached"]) and at.x > 4.5 + 1.0 + 0.45 - 0.1 and absf(at.z) < 0.2,
		"ROOT CAUSE: without steering a head-on Walker stays pinned at the cactus (x %.2f)" % at.x)
	check(int(control.get("crowd_rest_steps")) > 0, "ROOT CAUSE: the crowd rest then parks it against the cactus")
	check(steering_of(control) == null, "the control never created a steering state")


# ---------------------------------------------------------------- routes --

func _test_single_cactus() -> void:
	for offset: float in [0.25, -0.25]:
		await new_sandbox()
		add_cactus(Vector3(4.5, 0.0, offset))
		var walker := add_enemy(WALKER, Vector3(9.0, 0.0, 0.0))
		var result := await chase(walker, 12.0)
		var label := "single cactus %+.2f, Walker" % offset
		expect_route(label, result, speed_of(walker))
		check(int(result["detours"]) >= 1 and int(result["recoveries"]) >= 1, "%s: a detour was needed and ended in normal pursuit" % label)
		check(String(result["mode"]) == "IDLE", "%s: no stale detour afterwards (%s)" % [label, String(result["mode"])])
		if offset > 0.0:
			check(float(result["min_z"]) < -1.1 and float(result["max_z"]) < 0.6, "%s: takes the shorter -Z side" % label)
		else:
			check(float(result["max_z"]) > 1.1 and float(result["min_z"]) > -0.6, "%s: takes the shorter +Z side" % label)
	# Exactly head-on: the deterministic tie-break still routes.
	await new_sandbox()
	add_cactus(Vector3(4.5, 0.0, 0.0))
	var head_on := add_enemy(WALKER, Vector3(9.0, 0.0, 0.0))
	var straight := await chase(head_on, 12.0)
	expect_route("head-on cactus, Walker", straight, speed_of(head_on))
	check(int(straight["detours"]) >= 1, "head-on cactus: routed by a detour")
	# Runner: both sides, unchanged open-space speed, never faster on the detour.
	for offset: float in [0.25, -0.25]:
		await new_sandbox()
		add_cactus(Vector3(4.5, 0.0, offset))
		var runner := add_enemy(RUNNER, Vector3(11.0, 0.0, 0.0))
		await physics(2)
		var start := runner.global_position
		await physics(steps(0.5))
		var open_speed := planar(runner.global_position, start) / 0.5
		check(absf(open_speed - speed_of(runner)) < 0.25, "Runner open-space speed unchanged (%.2f m/s)" % open_speed)
		var result := await chase(runner, 10.0)
		expect_route("single cactus %+.2f, Runner" % offset, result, speed_of(runner))
		var side_ok := float(result["min_z"]) < -0.9 if offset > 0.0 else float(result["max_z"]) > 0.9
		check(side_ok, "single cactus %+.2f, Runner: the shorter side" % offset)


func _test_one_side_blocked() -> void:
	# The shorter side is closed by a wall 0.25 m from the cactus: the side
	# probe rejects it and the OTHER side is taken (both mirrors).
	for sign_value: float in [1.0, -1.0]:
		await new_sandbox()
		add_cactus(Vector3(4.5, 0.0, 0.25 * sign_value))
		add_box(Vector3(4.5, 1.5, -3.6 * sign_value), Vector3(4.0, 3.0, 5.2))
		var walker := add_enemy(WALKER, Vector3(9.0, 0.0, 0.0))
		var result := await chase(walker, 14.0)
		var label := "one side blocked (%s)" % ("-Z" if sign_value > 0.0 else "+Z")
		expect_route(label, result, speed_of(walker))
		if sign_value > 0.0:
			check(float(result["max_z"]) > 1.1 and float(result["min_z"]) > -0.6, "%s: the open +Z side is taken" % label)
		else:
			check(float(result["min_z"]) < -1.1 and float(result["max_z"]) < 0.6, "%s: the open -Z side is taken" % label)
		check(budget.casts >= 2, "%s: the side choice was probed (%d probes)" % [label, budget.casts])


func _test_touching_and_cluster() -> void:
	await new_sandbox()
	add_cactus(Vector3(4.5, 0.0, 0.0))
	var touching := add_enemy(WALKER, Vector3(4.5 + 1.0 + 0.45 + 0.01, 0.0, 0.05))
	var result := await chase(touching, 10.0)
	expect_route("starts touching the cactus", result, speed_of(touching))
	# Three adjacent cacti (0.1 m gaps): a 6.2 m cluster routed at its end.
	await new_sandbox()
	for z_value: float in [-2.1, 0.0, 2.1]:
		add_cactus(Vector3(4.5, 0.0, z_value))
	var walker := add_enemy(WALKER, Vector3(9.0, 0.0, 0.3))
	var cluster := await chase(walker, 18.0)
	expect_route("adjacent cactus cluster", cluster, speed_of(walker))
	check(float(cluster["max_z"]) > 3.3 or float(cluster["min_z"]) < -3.3, "adjacent cactus cluster: goes around the whole cluster")
	# Tank and Bloated (slow, wide bodies) around one cactus.
	for path: String in [TANK, BLOATED]:
		await new_sandbox()
		add_cactus(Vector3(4.5, 0.0, 0.2))
		var heavy := add_enemy(path, Vector3(8.5, 0.0, 0.0))
		var heavy_result := await chase(heavy, 20.0)
		expect_route("single cactus, %s" % path.get_file(), heavy_result, speed_of(heavy))
		check(int(heavy_result["detours"]) >= 1, "single cactus, %s: routed by a detour" % path.get_file())


func _test_gaps() -> void:
	# A 1.4 m gap is body-traversable for a Walker: it is used directly.
	await new_sandbox()
	add_cactus(Vector3(4.5, 0.0, 1.7))
	add_cactus(Vector3(4.5, 0.0, -1.7))
	var walker := add_enemy(WALKER, Vector3(9.0, 0.0, 0.0))
	var through := await chase(walker, 8.0)
	expect_route("traversable 1.4 m gap, Walker", through, speed_of(walker))
	check(int(through["detours"]) == 0 and absf(float(through["max_z"])) < 0.3 and absf(float(through["min_z"])) < 0.3,
		"traversable gap: passed straight through without a detour")
	await new_sandbox()
	add_cactus(Vector3(4.5, 0.0, 1.7))
	add_cactus(Vector3(4.5, 0.0, -1.7))
	var runner := add_enemy(RUNNER, Vector3(9.0, 0.0, 0.5))
	expect_route("traversable 1.4 m gap, Runner", await chase(runner, 8.0), speed_of(runner))
	# A 0.6 m gap is NOT traversable (0.9 m body): never squeezed through,
	# routed around one of the two cacti.
	await new_sandbox()
	add_cactus(Vector3(4.5, 0.0, 1.3))
	add_cactus(Vector3(4.5, 0.0, -1.3))
	var blocked := add_enemy(WALKER, Vector3(9.0, 0.0, 0.0))
	var around := await chase(blocked, 16.0)
	expect_route("impassable 0.6 m gap", around, speed_of(blocked))
	check(float(around["max_z"]) > 2.0 or float(around["min_z"]) < -2.0, "impassable gap: routed around, never through")
	check(int(around["detours"]) >= 1, "impassable gap: a detour was taken")


func _test_finite_wall_and_u_shape() -> void:
	await new_sandbox()
	add_box(Vector3(4.5, 1.5, 0.0), Vector3(0.6, 3.0, 8.0))
	var walker := add_enemy(WALKER, Vector3(9.0, 0.0, 0.2))
	var wall := await chase(walker, 20.0)
	expect_route("finite 8 m wall", wall, speed_of(walker))
	check(float(wall["max_z"]) > 4.0 or float(wall["min_z"]) < -4.0, "finite wall: rounded at one end")
	# A reachable U-shaped pocket opening AWAY from the player: the enemy
	# starts inside, must walk away from the player along an arm, round its
	# tip and come back outside. Pocket 4.5 m wide.
	for path: String in [RUNNER, WALKER]:
		await new_sandbox()
		add_box(Vector3(3.0, 1.5, 0.0), Vector3(0.5, 3.0, 5.5))
		add_box(Vector3(5.25, 1.5, 2.5), Vector3(4.0, 3.0, 0.5))
		add_box(Vector3(5.25, 1.5, -2.5), Vector3(4.0, 3.0, 0.5))
		var enemy := add_enemy(path, Vector3(6.0, 0.0, 0.3))
		var radius := float(enemy.call("get_body_radius"))
		var pocket := await chase(enemy, 16.0 if path == RUNNER else 28.0)
		var label := "U-shaped pocket, %s" % path.get_file()
		expect_route(label, pocket, speed_of(enemy))
		check(float(pocket["max_x"]) > 7.25 + radius - 0.1, "%s: really left the pocket (max x %.2f)" % [label, float(pocket["max_x"])])
		check(int(pocket["seals"]) == 0, "%s: never gave up on a reachable route" % label)


func _test_moving_player() -> void:
	# The player walks around a wall while the Walker detours: it reacts to
	# the new side and reaches the player without circling.
	await new_sandbox()
	add_box(Vector3(4.5, 1.5, 0.0), Vector3(0.6, 3.0, 6.0))
	var walker := add_enemy(WALKER, Vector3(9.0, 0.0, 0.6))
	check(await until(4.0, func() -> bool: return is_detouring(walker)), "moving player: the Walker starts a detour at the wall")
	var steering := steering_of(walker)
	var going := 1.0
	if steering != null:
		going = signf(TerrainSteering.tangent(steering.wall_normal, steering.side).z)
		if going == 0.0:
			going = 1.0
	# Around the OTHER end, to the Walker's side of the wall.
	var points: Array[Vector3] = [hero.global_position, Vector3(0.0, 0.0, -going * 5.0), Vector3(9.5, 0.0, -going * 5.0)]
	var walk_speed := 4.0
	var mover := func(index: int) -> void:
		hero.global_position = path_point(points, float(index) / float(Engine.physics_ticks_per_second) * walk_speed)
		hero.velocity = Vector3.ZERO
	var result := await chase(walker, 14.0, mover)
	expect_route("player walks around the wall", result, speed_of(walker))
	var end_steering := steering_of(walker)
	check(end_steering != null and end_steering.detours <= 4, "player walks around: no endless re-detours (%d)"
		% (end_steering.detours if end_steering != null else -1))
	check(not is_detouring(walker), "player walks around: back to direct pursuit")


func path_point(points: Array[Vector3], travelled: float) -> Vector3:
	var left := travelled
	for index in range(points.size() - 1):
		var segment := points[index].distance_to(points[index + 1])
		if left <= segment:
			return points[index].lerp(points[index + 1], left / maxf(segment, 0.001))
		left -= segment
	return points[points.size() - 1]


func _test_removed_and_recycled() -> void:
	# A wall removed DURING a detour: the detour ends quickly (no stale route
	# around a vanished collider) and pursuit resumes.
	await new_sandbox()
	var wall := add_box(Vector3(4.5, 1.5, 0.0), Vector3(0.6, 3.0, 8.0))
	var walker := add_enemy(WALKER, Vector3(9.0, 0.0, 0.2))
	check(await until(4.0, func() -> bool: return is_detouring(walker)), "removed collider: a detour starts")
	await physics(steps(0.5))
	wall.get_parent().remove_child(wall)
	wall.queue_free()
	var ended := await until(2.0, func() -> bool: return not is_detouring(walker))
	check(ended, "removed collider: the detour ends within 2 s")
	expect_route("removed collider", await chase(walker, 8.0), speed_of(walker))
	# A cactus RECYCLED (removed from the tree like DesertGround's pool, then
	# re-added far away) during a detour: no dead reference, no stale detour.
	await new_sandbox()
	var cactus := add_cactus(Vector3(4.5, 0.0, 0.0))
	var pursuer := add_enemy(WALKER, Vector3(9.0, 0.0, 0.1))
	check(await until(4.0, func() -> bool: return is_detouring(pursuer)), "recycled cactus: a detour starts")
	await physics(steps(0.3))
	var holder := cactus.get_parent()
	holder.remove_child(cactus)
	await physics(3)
	cactus.position = Vector3(30.0, 0.0, 30.0)
	holder.add_child(cactus)
	var gone := await until(2.0, func() -> bool: return not is_detouring(pursuer))
	check(gone, "recycled cactus: the detour ends within 2 s")
	expect_route("recycled cactus", await chase(pursuer, 8.0), speed_of(pursuer))


func _test_sealed_and_boundary() -> void:
	# SEALED: the player inside a closed ring of walls. The Runner outside is
	# never let in, never crosses, gives up after bounded switches/loops,
	# spends bounded probes and then rests like before this patch.
	await new_sandbox()
	for spec: Array in [[Vector3(0.0, 1.5, 2.8), Vector3(6.2, 3.0, 0.6)], [Vector3(0.0, 1.5, -2.8), Vector3(6.2, 3.0, 0.6)],
			[Vector3(2.8, 1.5, 0.0), Vector3(0.6, 3.0, 6.2)], [Vector3(-2.8, 1.5, 0.0), Vector3(0.6, 3.0, 6.2)]]:
		add_box(spec[0], spec[1])
	var runner := add_enemy(RUNNER, Vector3(9.0, 0.0, 0.3))
	var inside := false
	var max_switches := 0
	var max_tick_casts := 0
	var worst := 99.0
	var biggest := 0.0
	var last := runner.global_position
	var sealed_seen := false
	for index in range(steps(18.0)):
		var casts_before := budget.casts
		await physics_frame
		max_tick_casts = maxi(max_tick_casts, budget.casts - casts_before)
		var at := runner.global_position
		biggest = maxf(biggest, planar(at, last))
		last = at
		worst = minf(worst, clearance(at, 0.32))
		if absf(at.x) < 2.5 and absf(at.z) < 2.5:
			inside = true
		var steering := steering_of(runner)
		if steering != null:
			max_switches = maxi(max_switches, steering.switches)
			sealed_seen = sealed_seen or steering.is_sealed()
	var steering_end := steering_of(runner)
	var casts := steering_end.casts if steering_end != null else 0
	print("ENEMY OBSTACLE AVOIDANCE sealed: %d probes in 18 s, seals %d, rest steps %d"
		% [casts, steering_end.seals if steering_end != null else 0, int(runner.get("crowd_rest_steps"))])
	check(not inside and worst > -CROSS_TOLERANCE, "sealed ring: never enters or crosses (closest %.3f m)" % worst)
	check(biggest <= step_bound(speed_of(runner)), "sealed ring: no teleport (largest step %.3f m)" % biggest)
	check(max_switches <= TerrainSteering.MAX_SWITCHES, "sealed ring: bounded side switches (%d)" % max_switches)
	check(sealed_seen and steering_end != null and steering_end.seals >= 1, "sealed ring: the unreachable target is given up (SEALED)")
	check(casts <= 150 and max_tick_casts <= TerrainBudget.MAX_CASTS_PER_REQUEST, "sealed ring: bounded probes (%d total, %d in one tick)" % [casts, max_tick_casts])
	check(int(runner.get("crowd_rest_steps")) > 0, "sealed ring: the sealed body rests its motion queries again")
	# An effectively endless boundary wall (60 m): bounded, collision-safe,
	# timed out into SEALED, never thrashing.
	await new_sandbox()
	add_box(Vector3(4.5, 1.5, 0.0), Vector3(0.6, 3.0, 60.0))
	var walker := add_enemy(WALKER, Vector3(9.0, 0.0, 0.2))
	var boundary := await chase(walker, 16.0)
	check(not bool(boundary["reached"]) and float(boundary["min_clearance"]) > -CROSS_TOLERANCE, "boundary wall: never crossed")
	check(float(boundary["max_step"]) <= step_bound(speed_of(walker)), "boundary wall: no teleport")
	check(int(boundary["seals"]) >= 1 and budget.timeouts >= 1, "boundary wall: the bounded detour times out into SEALED")
	check(int(boundary["max_switches"]) <= TerrainSteering.MAX_SWITCHES, "boundary wall: bounded side switches")


func _test_slope() -> void:
	# A walkable 10 degree ramp between the Walker and the player is floor,
	# not an obstacle: climbed without any detour.
	await new_sandbox()
	var ramp := _static_box(Vector3(4.0, 0.19, 0.0), Vector3(5.0, 0.4, 4.0))
	ramp.rotation = Vector3(0.0, 0.0, deg_to_rad(-10.0))
	sandbox.add_child(ramp)
	var walker := add_enemy(WALKER, Vector3(9.0, 0.0, 0.0))
	var result := await chase(walker, 10.0, Callable(), 1.4)
	check(bool(result["reached"]), "ramp: the Walker walks over it to the player")
	check(float(result["max_y"]) > 0.3, "ramp: it really climbed (max y %.2f)" % float(result["max_y"]))
	check(int(result["detours"]) == 0, "ramp: a slope never triggers a detour")


# ------------------------------------------------------------ archetypes --

func _test_archetypes() -> void:
	# Scarab: the weave is unchanged in open space (no steering state at all).
	await new_sandbox()
	var scarab := add_enemy(SCARAB, Vector3(16.0, 0.0, 0.0))
	var flips := 0
	var last_sign := 0.0
	for index in range(steps(2.5)):
		await physics_frame
		var to_hero := hero.global_position - scarab.global_position
		var side := Vector3(-to_hero.z, 0.0, to_hero.x).normalized()
		var lateral := scarab.velocity.dot(side)
		if absf(lateral) > 0.5:
			if last_sign != 0.0 and signf(lateral) != last_sign:
				flips += 1
			last_sign = signf(lateral)
	check(flips >= 3, "Scarab weave in open space: the lateral zigzag is unchanged (%d flips in 2.5 s)" % flips)
	check(steering_of(scarab) == null, "Scarab in open space: no steering state is ever created")
	# Scarab around a pair of touching cacti (4.1 m wide, so the weave cannot
	# merely glance off), then the weave returns in open space.
	await new_sandbox()
	add_cactus(Vector3(9.0, 0.0, -1.05))
	add_cactus(Vector3(9.0, 0.0, 1.05))
	var weaver := add_enemy(SCARAB, Vector3(15.0, 0.0, 0.0))
	var radius := float(weaver.call("get_body_radius"))
	var after_flips := 0
	var after_sign := 0.0
	var reached := false
	var worst := 99.0
	var biggest := 0.0
	var last := weaver.global_position
	for index in range(steps(12.0)):
		await physics_frame
		var at := weaver.global_position
		biggest = maxf(biggest, planar(at, last))
		last = at
		worst = minf(worst, clearance(at, radius))
		var steering := steering_of(weaver)
		if steering != null and steering.recoveries >= 1 and not steering.is_detouring():
			var to_hero := hero.global_position - at
			var side := Vector3(-to_hero.z, 0.0, to_hero.x).normalized()
			var lateral := weaver.velocity.dot(side)
			if absf(lateral) > 0.5:
				if after_sign != 0.0 and signf(lateral) != after_sign:
					after_flips += 1
				after_sign = signf(lateral)
		if planar(at, hero.global_position) <= radius + PLAYER_RADIUS + 0.4:
			reached = true
			break
	var weaver_steering := steering_of(weaver)
	check(reached and worst > -CROSS_TOLERANCE, "Scarab around a cactus: reaches the player, no crossing (closest %.3f)" % worst)
	check(biggest <= step_bound(speed_of(weaver)), "Scarab around a cactus: never faster (largest step %.3f)" % biggest)
	check(weaver_steering != null and weaver_steering.detours >= 1, "Scarab around a cactus: a detour was used")
	check(after_flips >= 1, "Scarab: the weave returns in open space after the detour (%d flips)" % after_flips)
	# Jackal APPROACH around a cactus to its circling distance.
	await new_sandbox()
	add_cactus(Vector3(8.5, 0.0, 0.1))
	var jackal := add_enemy(JACKAL, Vector3(13.0, 0.0, 0.0))
	var circle_radius := (jackal.get("attack") as ChargeAttack).circle_radius
	var approach := await chase(jackal, 8.0, Callable(), circle_radius + 0.6)
	expect_route("Jackal approach past a cactus", approach, maxf(speed_of(jackal), (jackal.get("attack") as ChargeAttack).circle_speed))
	check(int(approach["detours"]) >= 1, "Jackal approach: routed by a detour")
	# Jackal CIRCLE with a cactus on its orbit: the orbit continues past it.
	await new_sandbox()
	add_cactus(Vector3(0.0, 0.0, 5.5))
	var circler := add_enemy(JACKAL, Vector3(6.2, 0.0, 0.0))
	var swept := 0.0
	var previous := atan2(circler.global_position.z, circler.global_position.x)
	var orbit_worst := 99.0
	var farthest := 0.0
	for index in range(steps(7.0)):
		await physics_frame
		var at := circler.global_position
		var angle := atan2(at.z, at.x)
		swept += absf(wrapf(angle - previous, -PI, PI))
		previous = angle
		orbit_worst = minf(orbit_worst, clearance(at, float(circler.call("get_body_radius"))))
		farthest = maxf(farthest, planar(at, hero.global_position))
	check(swept > PI * 1.2, "Jackal circling: keeps orbiting past a cactus on its orbit (%.1f rad)" % swept)
	check(orbit_worst > -CROSS_TOLERANCE and farthest < circle_radius + 4.0, "Jackal circling: no crossing, stays near its orbit")
	check(int(circler.get("telegraphs_started")) == 0, "Jackal circling: steering never started an attack")
	# Jackal CHARGE into a cactus: committed lane, never redirected.
	await new_sandbox()
	add_cactus(Vector3(5.0, 0.0, 0.0))
	var charger := add_enemy(JACKAL, Vector3(9.0, 0.0, 0.0))
	make_passive(charger)
	await physics(3)
	charger.call("_start_telegraph", Vector3(-1.0, 0.0, 0.0))
	var charge_state := enum_value(charger, "JackalState", "CHARGE")
	var recover_state := enum_value(charger, "JackalState", "RECOVER")
	var deviation := 0.0
	var redirected := false
	var saw_charge := false
	for index in range(steps(2.5)):
		await physics_frame
		var state := int(charger.get("state"))
		if state == charge_state:
			saw_charge = true
		deviation = maxf(deviation, absf(charger.global_position.z))
		if is_detouring(charger):
			redirected = true
		if state == recover_state:
			break
	check(saw_charge and int(charger.get("state")) == recover_state, "Jackal charge into a cactus: telegraphs, charges, recovers")
	check(not redirected and deviation < 0.03, "Jackal charge: never redirected around the cactus (deviation %.3f m)" % deviation)
	check(charger.global_position.x > 5.0 + 1.0 + 0.3, "Jackal charge: stopped by the cactus wall (real collision)")
	# Burrowing Scorpion: the SURFACE walk routes around a cactus.
	await new_sandbox()
	add_cactus(Vector3(4.5, 0.0, 0.15))
	var scorpion := add_enemy(SCORPION, Vector3(9.0, 0.0, 0.0))
	var surface := await chase(scorpion, 14.0)
	expect_route("Scorpion surface walk", surface, speed_of(scorpion))
	check(int(surface["detours"]) >= 1, "Scorpion surface walk: routed by a detour")
	# Its burrow keeps the FIXED strike point and the straight tunnel; a
	# detour in progress is cancelled at once.
	await new_sandbox()
	add_box(Vector3(4.5, 1.5, 0.0), Vector3(0.6, 3.0, 8.0))
	var digger := add_enemy(SCORPION, Vector3(9.0, 0.0, 0.2))
	check(await until(5.0, func() -> bool: return is_detouring(digger)), "Scorpion: detouring along a wall before burrowing")
	digger.call("_start_burrow", Vector3(0.0, 0.0, 3.0))
	var origin: Vector3 = digger.get("tunnel_origin")
	var strike: Vector3 = digger.get("strike_center")
	var tunnel_state := enum_value(digger, "ScorpionState", "TUNNEL")
	var surface_state := enum_value(digger, "ScorpionState", "SURFACE")
	var emerge_state := enum_value(digger, "ScorpionState", "EMERGE")
	var off_line := 0.0
	var steered_buried := false
	var emerged_at := Vector3.INF
	var line := (strike - origin)
	line.y = 0.0
	for index in range(steps(4.0)):
		await physics_frame
		var state := int(digger.get("state"))
		if state != surface_state and is_detouring(digger):
			steered_buried = true
		if state == tunnel_state and line.length() > 0.01:
			var offset := digger.global_position - origin
			offset.y = 0.0
			off_line = maxf(off_line, absf(offset.cross(line.normalized()).y))
		if state == emerge_state and emerged_at == Vector3.INF:
			emerged_at = digger.global_position
	check(not steered_buried, "Scorpion: no steering while burrowing, tunnelling or striking")
	check(off_line < 0.05, "Scorpion: the tunnel stays on its straight committed line (%.3f m)" % off_line)
	check(emerged_at != Vector3.INF and planar(emerged_at, strike) < 0.1, "Scorpion: it emerges at the FIXED strike point")
	# Carrion Vulture: flight never steers (its rules are unchanged).
	await new_sandbox()
	add_cactus(Vector3(4.5, 0.0, 0.0))
	var vulture := add_enemy(VULTURE, Vector3(9.0, 0.0, 0.0))
	await physics(steps(3.0))
	check(steering_of(vulture) == null and budget.states_created == 0, "Carrion Vulture: flight never creates a steering state")


func _test_bosses() -> void:
	# Dune Abomination APPROACH routes around a cactus.
	await new_sandbox()
	add_cactus(Vector3(4.5, 0.0, 0.0))
	var boss := add_enemy(ABOMINATION, Vector3(10.0, 0.0, 0.3))
	var definition := boss.get("boss") as BossDefinition
	var boss_speed := maxf(definition.approach_speed, definition.catch_up_speed)
	var radius := float(boss.call("get_body_radius"))
	var approach := await chase(boss, 18.0, Callable(), radius + PLAYER_RADIUS + 0.5)
	expect_route("Dune Abomination approach", approach, boss_speed)
	check(int(approach["detours"]) >= 1, "Dune Abomination approach: routed by a detour")
	# Its committed CHARGE into a cactus is never redirected.
	await new_sandbox()
	add_cactus(Vector3(3.5, 0.0, 0.0))
	var charger := add_enemy(ABOMINATION, Vector3(9.0, 0.0, 0.0))
	make_passive(charger)
	var approach_state := enum_value(charger, "BossState", "APPROACH")
	check(await until(3.0, func() -> bool: return int(charger.get("state")) == approach_state), "the boss finished emerging")
	var pattern := BossAttackPattern.new()
	pattern.kind = BossAttackPattern.Kind.CHARGE
	pattern.charge_distance = 10.0
	pattern.charge_speed = 10.0
	charger.call("_start_windup", pattern.sanitized(), Vector3(-6.0, 0.0, 0.0))
	var recovery_state := enum_value(charger, "BossState", "RECOVERY")
	var attack_state := enum_value(charger, "BossState", "ATTACK")
	var deviation := 0.0
	var redirected := false
	var attacked := false
	for index in range(steps(4.0)):
		await physics_frame
		var state := int(charger.get("state"))
		attacked = attacked or state == attack_state
		deviation = maxf(deviation, absf(charger.global_position.z))
		if is_detouring(charger):
			redirected = true
		if state == recovery_state:
			break
	check(attacked and int(charger.get("state")) == recovery_state, "boss charge into a cactus: winds up, charges, recovers")
	check(not redirected and deviation < 0.03, "boss charge: the committed lane is never redirected (%.3f m)" % deviation)
	check(charger.global_position.x > 3.5 + 1.0 + 1.1 - 0.15, "boss charge: stopped by the cactus (real collision)")
	# Thirsting Saint APPROACH (inherited rule) routes around a cactus.
	await new_sandbox()
	add_cactus(Vector3(4.5, 0.0, -0.2))
	var saint := add_enemy(SAINT, Vector3(10.0, 0.0, 0.0))
	var saint_definition := saint.get("boss") as BossDefinition
	var saint_radius := float(saint.call("get_body_radius"))
	var saint_route := await chase(saint, 18.0, Callable(), saint_radius + PLAYER_RADIUS + 0.5)
	expect_route("Thirsting Saint approach", saint_route, maxf(saint_definition.approach_speed, saint_definition.catch_up_speed))


func _test_phase_eligibility() -> void:
	# The per-archetype/phase table: which steps may steer (0 NONE, 1 PURSUIT,
	# 2 AUTHORED), read from the REAL scripts in their real states.
	await new_sandbox()
	var none := TerrainSteering.KIND_NONE
	var pursuit := TerrainSteering.KIND_PURSUIT
	var authored := TerrainSteering.KIND_AUTHORED
	for path: String in [WALKER, RUNNER, TANK, BLOATED, SCARAB]:
		var chaser := add_enemy(path, Vector3(20.0, 0.0, 0.0))
		await physics(2)
		_eligible(chaser, path.get_file(), "walk", pursuit)
		chaser.call("take_hit", 1000.0)
		_eligible(chaser, path.get_file(), "dead", none)
	# Bloated spit phases on a live body (no HostileProjectiles bound in the
	# sandbox, so the spit module stays frozen and only the state set here
	# changes): READY and cooldown pursue, SPIT_WARNING disables steering,
	# back to READY restores it; a real death stays NONE through the dead guard.
	var bloated := add_enemy(BLOATED, Vector3(-20.0, 0.0, 20.0))
	await physics(2)
	var bloated_script: Script = bloated.get_script()
	var bloated_constants: Dictionary = bloated_script.get_script_constant_map()
	var spit_ready := int(bloated_constants["SPIT_READY"])
	var spit_warning := int(bloated_constants["SPIT_WARNING"])
	check(int(bloated.get("spit_state")) == spit_ready, "Bloated starts its spit module READY")
	_eligible(bloated, "bloated", "READY", pursuit)
	bloated.set("spit_cooldown", 5.0)
	_eligible(bloated, "bloated", "COOLDOWN", pursuit)
	bloated.set("spit_state", spit_warning)
	check(int(bloated.get("spit_state")) == spit_warning, "Bloated is in SPIT_WARNING")
	_eligible(bloated, "bloated", "WARNING", none)
	bloated.set("spit_state", spit_ready)
	_eligible(bloated, "bloated", "READY again", pursuit)
	bloated.set("spit_state", spit_warning)
	bloated.call("take_hit", 1000.0)
	check(bool(bloated.get("is_dead")), "Bloated really died")
	_eligible(bloated, "bloated", "dead", none)
	var jackal := add_enemy(JACKAL, Vector3(-20.0, 0.0, 0.0))
	make_passive(jackal)
	await physics(2)
	_eligible(jackal, "jackal", "APPROACH", pursuit)
	jackal.call("_set_state", enum_value(jackal, "JackalState", "CIRCLE"))
	_eligible(jackal, "jackal", "CIRCLE", authored)
	jackal.call("_start_telegraph", Vector3(1.0, 0.0, 0.0))
	_eligible(jackal, "jackal", "TELEGRAPH", none)
	jackal.call("_set_state", enum_value(jackal, "JackalState", "CHARGE"))
	_eligible(jackal, "jackal", "CHARGE", none)
	jackal.call("_set_state", enum_value(jackal, "JackalState", "RECOVER"))
	_eligible(jackal, "jackal", "RECOVER", none)
	var scorpion := add_enemy(SCORPION, Vector3(0.0, 0.0, 20.0))
	await physics(2)
	_eligible(scorpion, "burrowing_scorpion", "SURFACE", pursuit)
	scorpion.call("_start_burrow", Vector3(0.0, 0.0, -4.0))
	_eligible(scorpion, "burrowing_scorpion", "BURROW", none)
	for state_name: String in ["TUNNEL", "WARNING", "EMERGE", "WINDUP", "STRIKE", "RECOVER"]:
		scorpion.call("_set_state", enum_value(scorpion, "ScorpionState", state_name))
		_eligible(scorpion, "burrowing_scorpion", state_name, none)
	var vulture := add_enemy(VULTURE, Vector3(0.0, 0.0, -20.0))
	await physics(2)
	for state_name: String in ["APPROACH", "CIRCLE", "STRIKE", "RECOVER", "ASCEND"]:
		vulture.call("_set_state", enum_value(vulture, "VultureState", state_name))
		_eligible(vulture, "carrion_vulture", state_name, none)
	for path: String in [ABOMINATION, SAINT]:
		var boss := add_enemy(path, Vector3(30.0, 0.0, 30.0 if path == ABOMINATION else -30.0))
		make_passive(boss)
		_eligible(boss, path.get_file(), "EMERGE", none)
		var approach_state := enum_value(boss, "BossState", "APPROACH")
		await until(3.0, func() -> bool: return int(boss.get("state")) == approach_state)
		_eligible(boss, path.get_file(), "APPROACH", pursuit)
		var pattern := BossAttackPattern.new()
		boss.call("_start_windup", pattern.sanitized(), Vector3(0.0, 0.0, 1.0))
		_eligible(boss, path.get_file(), "WINDUP", none)
		for state_name: String in ["ATTACK", "RECOVERY", "BURROW", "HIDDEN"]:
			boss.call("_set_state", enum_value(boss, "BossState", state_name))
			_eligible(boss, path.get_file(), state_name, none)


func _eligible(enemy: Node, id: String, phase: String, expected: int) -> void:
	var kind := int(enemy.call("_terrain_kind_now"))
	print("ENEMY OBSTACLE AVOIDANCE eligibility: %-24s %-10s %s" % [id, phase, ["NONE", "PURSUIT", "AUTHORED"][clampi(kind, 0, 2)]])
	check(kind == expected, "eligibility %s %s is %d (got %d)" % [id, phase, expected, kind])


# ------------------------------------------------------ crowds, impulses --

func _test_crowds_and_impulses() -> void:
	# A pure BODY jam (no scenery): no steering state at all, the crowd rest
	# still engages exactly as before.
	await new_sandbox()
	for z_value: float in [-4.2, -2.8, -1.4, 0.0, 1.4, 2.8, 4.2]:
		make_passive(add_enemy(TANK, Vector3(6.0, 0.0, z_value)))
	var jam: Array[CharacterBody3D] = []
	for index in range(18):
		jam.append(add_enemy(WALKER, Vector3(7.6 + floorf(float(index) / 6.0), 0.0, -2.5 + float(index % 6))))
	await physics(steps(3.0))
	var rests := 0
	for walker in jam:
		rests += int(walker.get("crowd_rest_steps"))
	check(budget.states_created == 0 and budget.casts == 0, "a pure body jam creates no steering state and spends no probe")
	check(rests > 0, "a pure body jam still rests its motion queries (%d rest steps)" % rests)
	# MIXED: a cactus inside a line of immovable Tanks.
	await new_sandbox()
	add_cactus(Vector3(6.0, 0.0, 0.0))
	var tanks: Array[CharacterBody3D] = []
	for z_value: float in [-5.0, -3.6, -2.2, 2.2, 3.6, 5.0]:
		var tank := add_enemy(TANK, Vector3(6.0, 0.0, z_value))
		make_passive(tank)
		tanks.append(tank)
	await physics(3)
	var tank_spots: Array[Vector3] = []
	for tank in tanks:
		tank_spots.append(tank.global_position)
	var mixed: Array[CharacterBody3D] = []
	for index in range(12):
		mixed.append(add_enemy(WALKER, Vector3(8.0 + floorf(float(index) / 4.0), 0.0, -1.5 + float(index % 4))))
	var worst := 99.0
	for index in range(steps(4.0)):
		await physics_frame
		if index % 6 == 0:
			for walker in mixed:
				worst = minf(worst, clearance(walker.global_position, 0.45))
	var mixed_rests := 0
	for walker in mixed:
		mixed_rests += int(walker.get("crowd_rest_steps"))
	var tanks_moved := 0.0
	for index in range(tanks.size()):
		tanks_moved = maxf(tanks_moved, planar(tanks[index].global_position, tank_spots[index]))
	check(worst > -CROSS_TOLERANCE, "mixed body/scenery: nobody crosses the cactus (closest %.3f)" % worst)
	check(budget.states_created >= 1 and budget.states_created <= mixed.size(), "mixed: scenery contacts create steering states (%d)" % budget.states_created)
	check(mixed_rests > 0, "mixed: body-blocked pursuers still rest (%d)" % mixed_rests)
	check(tanks_moved < 0.02, "mixed: immovable Tanks are never pushed (%.3f m)" % tanks_moved)
	# KNOCKBACK during a detour: the impulse is applied unchanged, never
	# rotated around the wall, and starts no detour.
	await new_sandbox()
	add_box(Vector3(4.5, 1.5, 0.0), Vector3(0.6, 3.0, 8.0))
	var follower := add_enemy(WALKER, Vector3(9.0, 0.0, 0.2))
	check(await until(4.0, func() -> bool: return is_detouring(follower)), "knockback: the Walker is detouring")
	var steering := steering_of(follower)
	var detours_before := steering.detours if steering != null else 0
	var before := follower.global_position
	follower.call("apply_knockback", Vector3(1.0, 0.0, 0.0), 8.0)
	var knock: Vector3 = follower.get("knockback_velocity")
	check(knock.length() > 1.0 and knock.normalized().dot(Vector3(1.0, 0.0, 0.0)) > 0.999, "knockback: the impulse is stored exactly")
	await physics(1)
	var moved := follower.global_position - before
	check(moved.x > 0.08, "knockback: the body is pushed away along the impulse (%.3f m)" % moved.x)
	await physics(steps(0.4))
	var steering_after := steering_of(follower)
	check(steering_after != null and steering_after.detours == detours_before, "knockback: no new detour is started by an impulse")
	# KNOCKED INTO a cactus behind it: the Walker pursues AWAY from the
	# cactus, so any contact comes from the impulse alone; it starts nothing.
	await new_sandbox()
	add_cactus(Vector3(-5.0, 0.0, 0.0))
	var victim := add_enemy(WALKER, Vector3(-2.6, 0.0, 0.0))
	await physics(2)
	victim.call("apply_knockback", Vector3(-1.0, 0.0, 0.0), 10.0)
	var touched := false
	for index in range(steps(1.0)):
		await physics_frame
		if clearance(victim.global_position, 0.45) < 0.05:
			touched = true
	check(touched, "knocked into a cactus: the impulse really pressed it against the cactus")
	check(steering_of(victim) == null, "knocked into a cactus: the impulse is not mistaken for blocked pursuit")
	# SHOVED into a cactus behind it: the same.
	await new_sandbox()
	add_cactus(Vector3(-5.0, 0.0, 0.0))
	var shoved := add_enemy(WALKER, Vector3(-5.0 + 1.0 + 0.45 + 0.02, 0.0, 0.0))
	await physics(2)
	for index in range(12):
		shoved.call("receive_body_shove", Vector3(-3.0, 0.0, 0.0), null)
		await physics_frame
	await physics(steps(0.5))
	check(steering_of(shoved) == null, "a body shove into a cactus starts no detour")
	# HEAVY IMPACT: a detouring Walker knocked into a Tank deals exactly one
	# flat impact; the Tank is not moved or knocked.
	await new_sandbox()
	add_box(Vector3(4.5, 1.5, 0.0), Vector3(0.6, 3.0, 8.0))
	var source := add_enemy(WALKER, Vector3(9.0, 0.0, 0.2))
	check(await until(4.0, func() -> bool: return is_detouring(source)), "Heavy Impact: the source is detouring")
	var spot := source.global_position
	var target := add_enemy(TANK, Vector3(spot.x + 0.45 + 0.7 + 0.6, 0.0, spot.z))
	make_passive(target)
	await physics(1)
	var target_spot := target.global_position
	var health_before := float(target.get("health"))
	source.call("apply_knockback", Vector3(1.0, 0.0, 0.0), 10.0)
	var context := ImpactContext.new(1.0)
	check(bool(source.call("arm_impact", context)), "Heavy Impact: the knocked detouring Walker is armed")
	await physics(steps(0.6))
	check(int(source.get("impact_procs_dealt")) == 1 and context.procs == 1, "Heavy Impact: exactly one proc")
	check(is_equal_approx(float(target.get("health")), health_before - 1.0), "Heavy Impact: exactly the flat impact damage")
	var target_knock: Vector3 = target.get("knockback_velocity")
	check(target_knock == Vector3.ZERO and planar(target.global_position, target_spot) < 0.02,
		"Heavy Impact: the Tank is neither knocked nor moved")


func _test_body_queue_yield() -> void:
	# MIXED SCENERY/BODY DEADLOCK (what stalled the rendered routing scene):
	# two Walkers hit one finite wall either side of the player's line. Each
	# side probe (bodies are invisible to the scenery-only probes) commits
	# towards the MIDDLE, so the two detours meet head-on along the wall face:
	# each is blocked by a body that is itself held by scenery and walks
	# against it. Neither can ever move off. They queue (resting) until one
	# has waited BODY_YIELD_SECONDS and YIELDS to its other side, rounding a
	# wall end. Without the yield both wait out DETOUR_MAX_SECONDS (12 s),
	# seal and pick the same sides again, which cannot fit in 14 s.
	await new_sandbox()
	add_box(Vector3(4.5, 1.5, 0.0), Vector3(0.6, 3.0, 8.0))
	var upper := add_enemy(WALKER, Vector3(9.0, 0.0, 1.5))
	var lower := add_enemy(WALKER, Vector3(9.0, 0.0, -1.5))
	var pair: Array[CharacterBody3D] = [upper, lower]
	var reached_at: Array[float] = [-1.0, -1.0]
	var lowest_z: Array[float] = [99.0, 99.0]
	var highest_z: Array[float] = [-99.0, -99.0]
	var last: Array[Vector3] = [upper.global_position, lower.global_position]
	var worst := 99.0
	var biggest := 0.0
	var most_switches := 0
	var met_head_on := false
	var ticks := float(Engine.physics_ticks_per_second)
	for index in range(steps(14.0)):
		await physics_frame
		var both := true
		for slot in range(2):
			var walker := pair[slot]
			var at := walker.global_position
			biggest = maxf(biggest, planar(at, last[slot]))
			last[slot] = at
			worst = minf(worst, clearance(at, 0.45))
			lowest_z[slot] = minf(lowest_z[slot], at.z)
			highest_z[slot] = maxf(highest_z[slot], at.z)
			var steering := steering_of(walker)
			if steering != null:
				most_switches = maxi(most_switches, steering.switches)
			# Route done: on the player's side of the wall (west face x 4.2,
			# minus the body radius and 5 cm) and inside the 3 m near-combat
			# zone (Enemy.CROWD_REST_MIN_PLAYER_DISTANCE). A follower may then
			# legitimately queue behind the first one at the player.
			if reached_at[slot] < 0.0 and at.x < 4.2 - 0.45 - 0.05 and planar(at, hero.global_position) <= 3.0:
				reached_at[slot] = float(index + 1) / ticks
			both = both and reached_at[slot] >= 0.0
		if is_detouring(upper) and is_detouring(lower) and planar(upper.global_position, lower.global_position) < 0.95:
			met_head_on = true
		if both:
			break
	# The crowd-rest retries are staggered per instance, so normally ONE of
	# the two yields first; the other then sees a blocker walking its own way
	# (a legitimate follow, no yield) and goes round the same end behind it.
	# Both yielding at once is equally valid. Required: the deadlock is
	# resolved by a yield after a real queue wait, and both reach the player.
	var label := "two detours meeting head-on"
	check(met_head_on, "%s: the fixture really brings both detours into contact" % label)
	check(reached_at[0] >= 0.0 and reached_at[1] >= 0.0,
		"%s: BOTH complete the route round the wall into the player's 3 m zone within 14 s (%.2f s, %.2f s)"
		% [label, reached_at[0], reached_at[1]])
	check(highest_z[0] > 4.0 or lowest_z[1] < -4.0, "%s: a detour turned round and rounded a wall end (upper max z %.2f, lower min z %.2f)"
		% [label, highest_z[0], lowest_z[1]])
	check(worst > -CROSS_TOLERANCE and biggest <= step_bound(speed_of(upper)) and most_switches <= TerrainSteering.MAX_SWITCHES,
		"%s: no crossing (%.3f m), no teleport (%.3f m), bounded switches (%d)" % [label, worst, biggest, most_switches])
	var yielders := 0
	var yield_sum := 0
	var wait_ok := true
	for slot in range(2):
		var steering := steering_of(pair[slot])
		var yields := steering.body_yields if steering != null else 0
		var waited := steering.longest_body_wait if steering != null else 0.0
		var seals := steering.seals if steering != null else -1
		yield_sum += yields
		if yields >= 1:
			yielders += 1
			wait_ok = wait_ok and waited >= TerrainSteering.BODY_YIELD_SECONDS - 0.05 \
				and waited < TerrainSteering.BODY_YIELD_SECONDS + 0.35
		print("ENEMY OBSTACLE AVOIDANCE head-on #%d: reached %.2f s, yields %d, longest body wait %.2f s, seals %d"
			% [slot, reached_at[slot], yields, waited, seals])
		check(seals == 0, "%s #%d: no SEALED wait was needed (%d)" % [label, slot, seals])
		check(int(pair[slot].get("crowd_rest_steps")) > 0, "%s #%d: the queued detour still rested its motion queries" % [label, slot])
	check(yielders >= 1 and wait_ok, "%s: resolved by a yield after queueing for the yield time (%d yielded)" % [label, yielders])
	check(budget.timeouts == 0 and budget.body_yields == yield_sum,
		"%s: no 12 s detour timeout (%d); the run counter matches the agents' yields (%d / %d)"
		% [label, budget.timeouts, budget.body_yields, yield_sum])
	# CONTRAST, the correct body queue: an ORDINARY body (an immovable Tank,
	# no steering state, i.e. not held by scenery) stands in the detour's lane
	# against the wall. That is a queue, not a deadlock between detours: the
	# Walker waits (and rests) behind it and never yields.
	await new_sandbox()
	add_box(Vector3(4.5, 1.5, 0.0), Vector3(0.6, 3.0, 8.0))
	var queued := add_enemy(WALKER, Vector3(9.0, 0.0, 1.5))
	# tank.tres radius 0.7, standing 5 cm off the wall's +X face (x 4.8), in
	# the -Z lane the Walker's probe commits to.
	var tank := add_enemy(TANK, Vector3(4.8 + 0.7 + 0.05, 0.0, -1.6))
	make_passive(tank)
	await physics(2)
	var tank_spot := tank.global_position
	check(clearance(tank_spot, float(tank.call("get_body_radius"))) > -0.01, "ordinary body queue: the fixture Tank stands clear of the wall")
	var touching := 0.45 + 0.7 + 0.05
	var blocked := await until(6.0, func() -> bool: return is_detouring(queued) and planar(queued.global_position, tank.global_position) < touching)
	check(blocked, "ordinary body queue: the detour reaches the Tank in its lane")
	await physics(steps(3.0))
	var steering_queued := steering_of(queued)
	check(steering_queued != null and steering_queued.body_yields == 0 and steering_queued.is_detouring(),
		"ordinary body queue: the detour keeps queueing behind a body that is not held by scenery (no yield)")
	check(int(queued.get("crowd_rest_steps")) > 0, "ordinary body queue: it rests its motion queries while waiting")
	check(clearance(queued.global_position, 0.45) > -CROSS_TOLERANCE and planar(tank.global_position, tank_spot) < 0.02,
		"ordinary body queue: no crossing, the immovable Tank is never pushed")


# ---------------------------------------------------------------- stress --

func _ring_positions(count: int, first_half: float, spacing: float) -> Array[Vector3]:
	# Points on concentric squares around the origin (deterministic).
	var points: Array[Vector3] = []
	var half := first_half
	while points.size() < count:
		var per_side := maxi(1, int(floorf(half * 2.0 / spacing)))
		for side_index in range(4):
			for index in range(per_side):
				if points.size() >= count:
					break
				var t := -half + float(index) * (half * 2.0 / float(per_side))
				match side_index:
					0:
						points.append(Vector3(t, 0.0, -half))
					1:
						points.append(Vector3(half, 0.0, t))
					2:
						points.append(Vector3(-t, 0.0, half))
					_:
						points.append(Vector3(-half, 0.0, -t))
		half += spacing
	return points


func _square_ring(half: float, thickness: float, gap: float) -> void:
	# Four walls around the origin; gap > 0 opens the middle of each side.
	var length := half * 2.0 + thickness
	if gap <= 0.0:
		add_box(Vector3(0.0, 1.5, -half), Vector3(length, 3.0, thickness))
		add_box(Vector3(0.0, 1.5, half), Vector3(length, 3.0, thickness))
		add_box(Vector3(-half, 1.5, 0.0), Vector3(thickness, 3.0, length))
		add_box(Vector3(half, 1.5, 0.0), Vector3(thickness, 3.0, length))
		return
	var piece := (length - gap) * 0.5
	var offset := gap * 0.5 + piece * 0.5
	for sign_value: float in [-1.0, 1.0]:
		add_box(Vector3(offset * sign_value, 1.5, -half), Vector3(piece, 3.0, thickness))
		add_box(Vector3(offset * sign_value, 1.5, half), Vector3(piece, 3.0, thickness))
		add_box(Vector3(-half, 1.5, offset * sign_value), Vector3(thickness, 3.0, piece))
		add_box(Vector3(half, 1.5, offset * sign_value), Vector3(thickness, 3.0, piece))


func _stress(label: String, gap: float, seconds: float) -> Dictionary:
	await new_sandbox()
	_square_ring(6.0, 1.0, gap)
	var actors: Array[CharacterBody3D] = []
	for at in _ring_positions(240, 8.5, 1.3):
		actors.append(add_enemy(WALKER if actors.size() % 2 == 0 else RUNNER, at))
	await physics(2)
	var worst_tick := 0
	var worst_frame_ms := 0.0
	var crossings := 0
	var inside_ring := false
	var started := Time.get_ticks_usec()
	var count := steps(seconds)
	for index in range(count):
		var casts_before := budget.casts
		var frame_start := Time.get_ticks_usec()
		await physics_frame
		worst_frame_ms = maxf(worst_frame_ms, float(Time.get_ticks_usec() - frame_start) / 1000.0)
		worst_tick = maxi(worst_tick, budget.casts - casts_before)
		if index % 10 == 0:
			for actor in actors:
				if clearance(actor.global_position, float(actor.call("get_body_radius"))) < -CROSS_TOLERANCE:
					crossings += 1
	var elapsed_ms := float(Time.get_ticks_usec() - started) / 1000.0
	var queries := 0
	var rests := 0
	var inside := 0
	var longest_pending := 0
	var alive := 0
	for actor in actors:
		if not is_instance_valid(actor):
			continue
		alive += 1
		queries += int(actor.get("crowd_motion_queries"))
		rests += int(actor.get("crowd_rest_steps"))
		var at := actor.global_position
		if absf(at.x) < 5.5 and absf(at.z) < 5.5:
			inside += 1
			inside_ring = true
		var steering := steering_of(actor)
		if steering != null:
			longest_pending = maxi(longest_pending, steering.max_pending_ticks)
	print(("ENEMY OBSTACLE AVOIDANCE stress %s: %d actors, %d physics frames, %.2f ms per frame (headless wall clock, "
		+ "informational), worst frame %.2f ms; probes %d (%.1f per frame, peak %d per tick, cap %d), %.3f ms in probes, "
		+ "deferrals %d, saturated ticks %d, longest wait %d ticks, states %d, detours %d, recoveries %d, switches %d, "
		+ "sealed %d, pinched %d, timeouts %d, peak active %d, motion queries %d, rest steps %d, inside %d")
		% [label, alive, count, elapsed_ms / float(count), worst_frame_ms, budget.casts, float(budget.casts) / float(count),
		budget.peak_casts_in_tick, budget.max_casts_per_tick, float(budget.cast_usec) / 1000.0, budget.deferrals,
		budget.saturated_ticks, budget.longest_wait_ticks, budget.states_created, budget.detours_started,
		budget.recoveries, budget.side_switches, budget.sealed, budget.pinched, budget.timeouts,
		budget.peak_active_detours, queries, rests, inside])
	return {"alive": alive, "worst_tick": worst_tick, "crossings": crossings, "inside": inside, "inside_ring": inside_ring,
		"longest_pending": longest_pending, "rests": rests}


func _test_stress_blocked() -> void:
	# WORST CASE: a CLOSED ring of walls around the player. All 240 actors
	# (the shipped cap) are blocked by scenery for the whole run.
	var closed := await _stress("closed ring", 0.0, 8.0)
	var wait_bound := int(ceilf(240.0 * 2.0 / float(TerrainBudget.MAX_CASTS_PER_TICK))) + 6
	check(int(closed["alive"]) == 240, "closed ring: all 240 actors stay alive (protected; no despawn)")
	check(int(closed["worst_tick"]) <= TerrainBudget.MAX_CASTS_PER_TICK and budget.peak_casts_in_tick <= TerrainBudget.MAX_CASTS_PER_TICK,
		"closed ring: never more than %d probes in one physics tick (peak %d)" % [TerrainBudget.MAX_CASTS_PER_TICK, budget.peak_casts_in_tick])
	check(budget.casts <= TerrainBudget.MAX_CASTS_PER_TICK * steps(8.0), "closed ring: total probes within the hard bound")
	check(int(closed["crossings"]) == 0 and not bool(closed["inside_ring"]), "closed ring: no actor crosses or enters the ring")
	check(budget.detours_started >= 30, "closed ring: the wall-pressing front line really steers (%d detours)" % budget.detours_started)
	check(budget.longest_wait_ticks <= wait_bound and int(closed["longest_pending"]) <= wait_bound,
		"closed ring: fair admission, every waiting agent served within %d ticks (%d / %d)" % [wait_bound, budget.longest_wait_ticks, int(closed["longest_pending"])])
	check(budget.states_created <= 240 and budget.active_detours <= 240 and budget.peak_active_detours <= 240,
		"closed ring: steering state stays bounded by the actors")
	check(int(closed["rests"]) > 0, "closed ring: blocked bodies still rest (crowd savings kept)")
	# PROGRESS: the same crowd with a 3 m gap in each side.
	var open := await _stress("ring with gaps", 3.0, 8.0)
	check(int(open["worst_tick"]) <= TerrainBudget.MAX_CASTS_PER_TICK, "ring with gaps: probes per tick within the bound")
	check(int(open["crossings"]) == 0, "ring with gaps: no actor crosses a wall")
	check(int(open["inside"]) >= 10 and budget.recoveries >= 4, "ring with gaps: blocked actors route through the gaps (%d inside, %d recoveries)"
		% [int(open["inside"]), budget.recoveries])


func _test_stress_saturated() -> void:
	# SATURATION: the closed ring above blocks every actor, but its rear ranks
	# wait on BODIES, so only the front line ever asks for probes (its peak
	# stays far below the cap). Here 240 separate real cacti stand on an 8 m
	# grid, each with ONE Walker just touching its far side, head-on to the
	# player: no actor touches another, every one is blocked by scenery alone
	# and asks for its side probes within the same few ticks. The shared
	# 24-probe budget must really saturate (real native casts, deferrals),
	# admit all 240 fairly within the bound, and never let state grow beyond
	# one per actor.
	await new_sandbox()
	var agents: Array[CharacterBody3D] = []
	for index in range(240):
		var center := Vector3((float(index % 16) - 7.5) * 8.0, 0.0, (floorf(float(index) / 16.0) - 7.0) * 8.0)
		add_cactus(center)
		# Walker radius 0.45 + cactus radius 1.0 + 5 cm: touching next step.
		agents.append(add_enemy(WALKER, center + center.normalized() * 1.5))
	var count := steps(2.0)
	var worst_tick := 0
	var crossings := 0
	var started := Time.get_ticks_usec()
	for index in range(count):
		var casts_before := budget.casts
		await physics_frame
		worst_tick = maxi(worst_tick, budget.casts - casts_before)
		if index % 40 == 39:
			for agent in agents:
				if clearance(agent.global_position, 0.45) < -CROSS_TOLERANCE:
					crossings += 1
	var elapsed_ms := float(Time.get_ticks_usec() - started) / 1000.0
	var alive := 0
	var admitted := 0
	var probed := 0
	var longest_pending := 0
	for agent in agents:
		if not is_instance_valid(agent):
			continue
		alive += 1
		var steering := steering_of(agent)
		if steering == null:
			continue
		probed += steering.casts
		longest_pending = maxi(longest_pending, steering.max_pending_ticks)
		if steering.casts >= 1 and steering.detours >= 1:
			admitted += 1
	var wait_bound := int(ceilf(240.0 * float(TerrainBudget.MAX_CASTS_PER_REQUEST) / float(TerrainBudget.MAX_CASTS_PER_TICK))) + 2
	print(("ENEMY OBSTACLE AVOIDANCE stress saturated: %d actors at %d separate cacti, %d physics frames, %.2f ms per "
		+ "frame (headless wall clock, informational); probes %d (agent sum %d), peak %d per tick (cap %d), deferrals %d, "
		+ "saturated ticks %d, longest wait %d ticks (agent %d, bound %d), states %d, detours %d, admitted %d, peak active %d, "
		+ "%.3f ms in probes")
		% [alive, agents.size(), count, elapsed_ms / float(count), budget.casts, probed, budget.peak_casts_in_tick,
		budget.max_casts_per_tick, budget.deferrals, budget.saturated_ticks, budget.longest_wait_ticks, longest_pending,
		wait_bound, budget.states_created, budget.detours_started, admitted, budget.peak_active_detours,
		float(budget.cast_usec) / 1000.0])
	check(alive == 240, "saturation: all 240 actors stay alive (protected; no despawn)")
	check(budget.states_created == 240 and admitted == 240,
		"saturation: every one of the 240 blocked Walkers was admitted: its own probes and a detour (%d states, %d admitted)"
		% [budget.states_created, admitted])
	check(probed == budget.casts, "saturation: the budget counts exactly the probes the agents made (%d / %d)" % [budget.casts, probed])
	check(budget.peak_casts_in_tick >= TerrainBudget.MAX_CASTS_PER_TICK - TerrainBudget.MAX_CASTS_PER_REQUEST
		and budget.peak_casts_in_tick <= TerrainBudget.MAX_CASTS_PER_TICK and worst_tick <= TerrainBudget.MAX_CASTS_PER_TICK,
		"saturation: real native probes reach the per-tick cap but never exceed it (peak %d, measured %d, cap %d)"
		% [budget.peak_casts_in_tick, worst_tick, TerrainBudget.MAX_CASTS_PER_TICK])
	check(budget.deferrals > 0 and budget.saturated_ticks > 0,
		"saturation: the budget was really contended (%d deferrals, %d saturated ticks)" % [budget.deferrals, budget.saturated_ticks])
	check(budget.longest_wait_ticks <= wait_bound and longest_pending <= wait_bound,
		"saturation: fair admission, every waiting agent served within %d ticks (%d / %d)" % [wait_bound, budget.longest_wait_ticks, longest_pending])
	check(budget.casts <= TerrainBudget.MAX_CASTS_PER_TICK * count, "saturation: total probes within the hard bound (%d)" % budget.casts)
	check(budget.peak_active_detours <= 240 and budget.active_detours <= 240 and budget.states_released == 0,
		"saturation: steering state never grows beyond one per live actor")
	check(crossings == 0, "saturation: no actor crosses its cactus")


func _test_cistern_crowd() -> void:
	# The NORMAL crowd: 240 Runners and Scarabs (the Cistern pressure cap) in
	# the real Cistern room geometry (default 96 x 72 m room, real walls).
	await new_sandbox()
	var room := (load(CISTERN_SCENE) as PackedScene).instantiate() as Node3D
	sandbox.add_child(room)
	await physics(3)
	var bounds := Rect2(-48.0, -36.0, 96.0, 72.0)
	var actors: Array[CharacterBody3D] = []
	var columns := 20
	for index in range(240):
		var gx := -44.0 + float(index % columns) * (88.0 / float(columns - 1))
		var gz := -32.0 + floorf(float(index) / float(columns)) * (64.0 / 11.0)
		if absf(gx) < 3.0 and absf(gz) < 3.0:
			gx += 4.0
		actors.append(add_enemy(SCARAB if index % 2 == 0 else RUNNER, Vector3(gx, 0.0, gz)))
	await physics(2)
	var worst_tick := 0
	var outside := 0
	var started := Time.get_ticks_usec()
	var count := steps(4.0)
	for index in range(count):
		var casts_before := budget.casts
		await physics_frame
		worst_tick = maxi(worst_tick, budget.casts - casts_before)
		if index % 10 == 0:
			for actor in actors:
				var at := actor.global_position
				var radius := float(actor.call("get_body_radius"))
				if at.x < bounds.position.x + radius - CROSS_TOLERANCE or at.x > bounds.end.x - radius + CROSS_TOLERANCE \
						or at.z < bounds.position.y + radius - CROSS_TOLERANCE or at.z > bounds.end.y - radius + CROSS_TOLERANCE:
					outside += 1
	var elapsed_ms := float(Time.get_ticks_usec() - started) / 1000.0
	var queries := 0
	var rests := 0
	for actor in actors:
		queries += int(actor.get("crowd_motion_queries"))
		rests += int(actor.get("crowd_rest_steps"))
	print(("ENEMY OBSTACLE AVOIDANCE cistern crowd: 240 Runners/Scarabs, %d physics frames, %.2f ms per frame (headless "
		+ "wall clock, informational); probes %d (peak %d per tick), states %d, detours %d, motion queries %d, rest steps %d")
		% [count, elapsed_ms / float(count), budget.casts, budget.peak_casts_in_tick, budget.states_created,
		budget.detours_started, queries, rests])
	check(outside == 0, "Cistern crowd: nobody leaves the room through its walls")
	check(worst_tick <= TerrainBudget.MAX_CASTS_PER_TICK, "Cistern crowd: probes per tick within the bound")
	check(budget.detours_started <= 24, "Cistern crowd: direct pursuit in the convex room needs (almost) no detours (%d)" % budget.detours_started)


# ------------------------------------------------------------ real arena --

func new_arena() -> Node:
	paused = false
	session.selected_character = CHARACTER_PISTOL
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 7331)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	return arena


func real_cacti(arena: Node) -> Array[StaticBody3D]:
	# Every generated cactus currently in the desert's tiles.
	var found: Array[StaticBody3D] = []
	var ground := arena.find_child("DesertGround", true, false)
	if ground == null:
		return found
	for tile in ground.get_children():
		for child in tile.get_children():
			var body := child as StaticBody3D
			if body != null and body.is_inside_tree() and body.get_node_or_null("Sprite3D") != null \
					and body.get_node_or_null("CollisionShape3D") != null:
				found.append(body)
	return found


func pick_layout(cacti: Array[StaticBody3D], from: Vector3) -> Dictionary:
	# The real cactus nearest to `from` whose neighbourhood is clear of other
	# cacti, with a standing spot behind it and a start spot in front.
	var best: Dictionary = {}
	var best_distance := INF
	for cactus in cacti:
		var center := collider_center(cactus)
		var distance := planar(center, from)
		if distance >= best_distance:
			continue
		var lonely := true
		for other in cacti:
			if other != cactus and planar(collider_center(other), center) < 6.0:
				lonely = false
				break
		if not lonely:
			continue
		var direction := Vector3(center.x - from.x, 0.0, center.z - from.z).normalized()
		if direction == Vector3.ZERO:
			direction = Vector3(1.0, 0.0, 0.0)
		best_distance = distance
		best = {"cactus": cactus, "center": center, "stand": center - direction * 3.6, "start": center + direction * 4.6}
	return best


func _route_real(arena: Node, label: String) -> Dictionary:
	# Stand the player behind a real cactus and spawn a director Walker in
	# front of it; returns the chase result plus the walker and layout.
	var layout := pick_layout(real_cacti(arena), hero.global_position)
	check(not layout.is_empty(), "%s: a lone generated cactus exists near the player" % label)
	if layout.is_empty():
		return {}
	var stand: Vector3 = layout["stand"]
	hero.global_position = Vector3(stand.x, hero.global_position.y, stand.z)
	hero.velocity = Vector3.ZERO
	await physics(4)
	var cactus := layout["cactus"] as StaticBody3D
	check(cactus.is_inside_tree(), "%s: the chosen cactus stays loaded after the player moved" % label)
	obstacles.clear()
	for each in real_cacti(arena):
		track_real_cactus(each)
	var start: Vector3 = layout["start"]
	var protect := func(enemy: Node) -> void: enemy.set("is_event_protected", true)
	var walker := arena.director.spawn_definition(load(WALKER), {"setup": protect},
		Vector3(start.x, hero.global_position.y, start.z)) as CharacterBody3D
	check(walker != null, "%s: the real director spawns the Walker" % label)
	if walker == null:
		return {}
	check(walker.get("terrain_budget") == arena.director.terrain_budget, "%s: the enemy shares the director's run budget" % label)
	var marker_state: int = arena.director.marker_rng.state
	var result := await chase(walker, 14.0)
	check(int(arena.director.marker_rng.state) == marker_state, "%s: steering consumed no director RNG" % label)
	result["walker"] = walker
	result["layout"] = layout
	return result


func _test_real_arena() -> void:
	var arena := await new_arena()
	hero = arena.player
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	var cacti := real_cacti(arena)
	check(cacti.size() >= 4, "the real surface generated cacti around the start (%d)" % cacti.size())
	if not cacti.is_empty():
		var collider := cacti[0].get_node("CollisionShape3D") as CollisionShape3D
		check(collider.shape is CylinderShape3D and (cacti[0].collision_layer & BODY.WORLD) != 0,
			"a generated cactus is a cylinder collider on world layer 1")
	var run_budget: TerrainBudget = arena.director.terrain_budget
	var routed := await _route_real(arena, "real arena")
	if routed.is_empty():
		return
	var walker := routed["walker"] as CharacterBody3D
	expect_route("real arena, generated cactus", routed, speed_of(walker))
	check(int(routed["detours"]) >= 1 and run_budget.detours_started >= 1 and run_budget.casts >= 1,
		"real arena: the director's budget counted the detour and its probes")
	# PAUSE: a detouring Walker freezes and resumes without a burst.
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var layout: Dictionary = routed["layout"]
	var start: Vector3 = layout["start"]
	var protect := func(enemy: Node) -> void: enemy.set("is_event_protected", true)
	var second := arena.director.spawn_definition(load(WALKER), {"setup": protect},
		Vector3(start.x, hero.global_position.y, start.z)) as CharacterBody3D
	var second_detours := false
	if second != null:
		second_detours = await until(5.0, func() -> bool: return is_detouring(second))
	check(second_detours, "pause: a real Walker is detouring")
	if second_detours:
		var steering := steering_of(second)
		var spot := second.global_position
		var detour_time := steering.detour_time
		var casts := run_budget.casts
		arena.toggle_pause()
		check(paused, "pause: the tree is paused")
		await physics(45)
		check(planar(second.global_position, spot) < 0.001 and is_equal_approx(steering.detour_time, detour_time)
			and run_budget.casts == casts, "pause: position, detour clock and probes are frozen")
		arena.toggle_pause()
		check(not paused, "pause: resumed")
		var biggest := 0.0
		var last := second.global_position
		for index in range(10):
			await physics_frame
			biggest = maxf(biggest, planar(second.global_position, last))
			last = second.global_position
		check(biggest <= step_bound(speed_of(second)), "pause: no catch-up burst after resuming (%.3f m)" % biggest)
	# TERRAIN LIFECYCLE: while a Walker detours, the REAL DesertGround
	# recycling routine (_populate_tile_cacti, the step a chunk swap runs)
	# returns that tile's cacti to its pool. The origin cell is the one cell
	# that places no new cactus, so the tile is emptied without moving the
	# floor under the test actors (a real swap also moves the floor tile).
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var third := arena.director.spawn_definition(load(WALKER), {"setup": protect},
		Vector3(start.x, hero.global_position.y, start.z)) as CharacterBody3D
	var third_detours := false
	if third != null:
		third_detours = await until(5.0, func() -> bool: return is_detouring(third))
	check(third_detours, "lifecycle: a real Walker is detouring")
	var cactus := layout["cactus"] as StaticBody3D
	var ground := arena.find_child("DesertGround", true, false)
	var tile := cactus.get_parent() as Node3D
	var tile_index := ground.get_children().find(tile) if ground != null else -1
	check(tile_index >= 0, "lifecycle: the cactus belongs to a desert tile")
	if tile_index >= 0:
		ground.call("_populate_tile_cacti", tile_index, tile, Vector2i.ZERO)
	check(not cactus.is_inside_tree(), "lifecycle: the cactus was really recycled out of the tree")
	if third != null:
		check(await until(2.5, func() -> bool: return not is_detouring(third)), "lifecycle: the detour around the recycled cactus ends")
		var gap_before := planar(third.global_position, hero.global_position)
		await physics(steps(0.5))
		check(is_instance_valid(third) and planar(third.global_position, hero.global_position) < gap_before - 0.3,
			"lifecycle: the Walker resumes its pursuit")
	var created_before_travel := run_budget.states_created
	# TRAVEL: area clean-up releases every steering state (nothing stale).
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel to the Cistern starts")
	await frames(10)
	check(arena.get_area_id() == &"cistern", "the run arrived in the Cistern")
	check(run_budget.active_detours == 0 and run_budget.states_released >= created_before_travel,
		"travel: every steering state of the surface was released (%d / %d)" % [run_budget.states_released, created_before_travel])
	# RESTART: a fresh run owns a fresh budget.
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != arena and fresh.has_method("advance_frame"), "Restart created a fresh arena")
	if not fresh.has_method("advance_frame"):
		return
	var fresh_budget: TerrainBudget = fresh.director.terrain_budget
	check(fresh_budget != run_budget and fresh_budget.casts == 0 and fresh_budget.states_created == 0,
		"Restart: a fresh run-owned budget with zero counters")
	# CONTACT: a routed zombie still infects exactly once through the poll.
	fresh.director.spawning_enabled = false
	hero = fresh.player
	fresh.run_state.immunity_remaining = 1.0e6
	fresh.combat.clear_transient_actors(null)
	var contact := await _route_real(fresh, "contact")
	if contact.is_empty():
		return
	var biter := contact["walker"] as CharacterBody3D
	check(bool(contact["reached"]), "contact: the routed Walker reached the player")
	check(await until(2.0, func() -> bool: return is_instance_valid(biter) and bool(biter.call("is_touching_player"))),
		"contact: the routed Walker overlaps the infection ContactArea")
	fresh.run_state.immunity_remaining = 0.0
	var hits: int = fresh.run_state.hits_taken
	# CHANGED CONTRACT (enemy melee, docs/ARCHITECTURE.md "Enemy melee"): the routed Walker is
	# a MIGRATED melee actor; its plain contact is harmless and only its real
	# strike infects. The old "one hit through the real poll" is now: the
	# contact judge alone accepts nothing, then the routed body's real strike
	# lands ONCE through the Arena's own step (bounded: one Walker cycle), and
	# the hit immunity still applies to the poll afterwards (unchanged check).
	check(not bool(fresh.combat.judge_contact(biter)) and int(fresh.run_state.hits_taken) == hits,
		"contact: the routed Walker's plain contact alone is harmless")
	check(await until(3.0, func() -> bool: return int(fresh.run_state.hits_taken) > hits),
		"contact: the routed Walker's real strike lands")
	check(int(fresh.run_state.hits_taken) == hits + 1, "contact: one hit is accepted through the real pipeline")
	fresh.combat.poll_contact_hits()
	check(int(fresh.run_state.hits_taken) == hits + 1, "contact: the hit immunity still applies")
	fresh.run_state.immunity_remaining = 1.0e6
