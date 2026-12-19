extends SceneTree

# ---------------------------------------------------------------------------
# SCARAB SPEED, SKITTER, CRAWL AND CISTERN FLANK BURSTS (scripts/enemies/
# scarab_enemy.gd SPEED / SKITTER WEAVE / CRAWL CADENCE / BURSTS,
# scripts/definitions/flank_role.gd burst_*). Real arenas, the real
# SpawnDirector and the Cistern trial's OWN binding hook
# (CisternChallenge._bind_spawn_role); headless, all four persistence leases;
# the real input/locale/audio/progress files are compared by SHA-256.
#
#   data      shipped speeds (6.5 base, 7.2 Cistern role), burst data (1.15 x,
#             0.32 s, 2.2 s recovery) and its sanitized bounds (<= 1.2 x,
#             <= 0.5 s, recovery >= 2.1 s, NaN / INF -> default); the bite
#             (15 HP, timing, lunge, tracking) and spawn data unchanged; the
#             deterministic per-actor first-burst stagger; the three crawl
#             layouts (rest = body_layout, two mirrored tripods)
#   cap       ONLY the Scarab exceeds 6 m/s: bare 6.5, role 7.2, a 20 m/s
#             Scarab copy capped at 7.2, a 9 m/s Walker copy still at 6,
#             the Runner unchanged
#   weave     the skitter weave through the real hook: exact pursuit length,
#             at most 11.5 deg heading change per 60 Hz step (no jitter),
#             more direction changes than the former 5 rad/s weave, irregular
#             intervals, deterministic for pinned clocks
#   crawl     a running fallback Scarab: one MeshInstance3D flipping between
#             three SHARED meshes, ~14 flips/s at 6.5 m/s and more when
#             faster, no node / cache growth; clean reset when stopping,
#             frozen while paused, rest frame on death
#   bursts    the real hook of a role-bound Scarab beside the player: first
#             burst exactly at its stagger, 20 boosted steps (0.32 s) at
#             x1.15, >= 2.1 s recovery between bursts, slows multiply the
#             burst, the rear close cuts it and never bursts
#   crowd     240 REAL role-bound Scarabs for 4 s at 60 Hz: bursts stay in
#             the flank modes, never while committed, <= 20 steps, recovery
#             >= 2.1 s, staggered starts, no teleport step (native recovery
#             bounded by the MOTION GUARD; largest step and trims printed as
#             info), no split move at 60 Hz, one shared sprite sheet and no
#             geometry cache growth
#   bite      a real bite after a burst: windup never shortened, no boost
#             and no burst while committed, the 15 HP bite kept
#   tunnel    a bursting role Scarab and a bare Scarab against a real wall at
#             60 and 30 Hz never pass it; open floor keeps 6.5 m/s per tick
#             without split or trim; pressing the wall splits moves only
#             below 60 Hz (MOTION GUARD CONTACT)
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/scarab_speed_crawl.gd
# Prints "SCARAB SPEED CRAWL checks=N failures=M sections=S/8"; exits 1 on
# failure or an incomplete section.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const SCARAB := "res://data/enemies/scarab.tres"
const WALKER := "res://data/enemies/walker.tres"
const RUNNER := "res://data/enemies/runner.tres"
const SCARAB_SCRIPT := "res://scripts/enemies/scarab_enemy.gd"
const FLANK_HEADING := "res://scripts/enemies/ai/flank_heading.gd"
const SHARED_GEOMETRY := "res://scripts/presentation/shared_geometry.gd"
const RUN_FLOW := "res://scripts/run/run_flow.gd"
const OBELISK_FIELD := "res://scripts/timed/obelisk_zone_field.gd"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"data": 11, "cap": 6, "weave": 6, "crawl": 14, "bursts": 16, "crowd": 12, "bite": 6,
	"tunnel": 6}
const DT := 1.0 / 60.0
const EPS := 0.001
const BASE_SPEED := 6.5
const ROLE_SPEED := 7.2
const BURST := 1.15
const BURST_STEPS := 20
const RECOVERY := 2.2
const MIN_RECOVERY_STEPS := 126
const P_WINDUP := 1
const CROWD := 240
# A quarter of the crowd must burst; at most a tenth may start in one frame.
const MIN_BURST_BODIES := 60
const MAX_STARTS_PER_FRAME := 24

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var section := ""
var section_counts := {}
var sections_complete := 0
var scarab_script: GDScript
var shared: GDScript
var modes := {}


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL [%s]: %s" % [section, label])


func begin_section(section_name: String) -> void:
	section = section_name
	section_counts[section] = 0


func end_section() -> void:
	var minimum := int(SECTION_MINIMUMS.get(section, 0))
	if int(section_counts.get(section, 0)) < minimum:
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d checks)" % [section, int(section_counts.get(section, 0)), minimum])
	else:
		sections_complete += 1


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	# Runtime loads AFTER startup (the enemy scripts reach autoloads).
	scarab_script = load(SCARAB_SCRIPT) as GDScript
	shared = load(SHARED_GEOMETRY) as GDScript
	var heading_constants := (load(FLANK_HEADING) as GDScript).get_script_constant_map()
	modes = {"lateral": int(heading_constants["MODE_LATERAL"]), "rear_point": int(heading_constants["MODE_REAR_POINT"]),
		"rear_close": int(heading_constants["MODE_REAR_CLOSE"])}
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var saved_rate := Engine.physics_ticks_per_second
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	for entry: Array in [["data", _test_data], ["cap", _test_cap], ["weave", _test_weave], ["crawl", _test_crawl],
			["bursts", _test_bursts], ["crowd", _test_crowd], ["bite", _test_bite], ["tunnel", _test_tunnel]]:
		begin_section(String(entry[0]))
		await (entry[1] as Callable).call()
		Engine.physics_ticks_per_second = saved_rate
		paused = false
		end_section()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gl.set_locale_now("en")
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("SCARAB SPEED CRAWL checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func near(a: float, b: float, tolerance: float = EPS) -> bool:
	return absf(a - b) <= tolerance


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func planar(motion: Vector3) -> float:
	return Vector2(motion.x, motion.z).length()


func new_arena() -> Node:
	gp.end_debug_lease()
	gp.begin_debug_lease()
	paused = false
	Engine.physics_ticks_per_second = 60
	session.selected_character = 0
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["spawn_seed", "upgrade_seed", "area_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 20202)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func cistern_trial(arena: Node) -> Node:
	for encounter in arena.encounters:
		if encounter.has_method(&"_bind_spawn_role"):
			return encounter
	return null


func freeze_hero_forward(arena: Node, trial: Node) -> Vector3:
	# The player still (physics off, no move intent), looking and heading
	# along -Z; returns its position.
	var hero: Node3D = arena.player
	hero.set_physics_process(false)
	hero.set("_step_move_direction", Vector3.ZERO)
	hero.set("current_aim_direction", Vector3.FORWARD)
	(trial.get("flank_heading") as RefCounted).set(&"heading", Vector3.FORWARD)
	return hero.global_position


func bare_scarab(arena: Node, at: Vector3) -> Node3D:
	return arena.director.spawn_definition(load(SCARAB), {"xp_reward": 0}, at)


func bound_scarab(arena: Node, trial: Node, at: Vector3) -> Node3D:
	# The trial's OWN production binding as the SpawnDirector setup hook.
	return arena.director.spawn_definition(load(SCARAB), {"setup": Callable(trial, "_bind_spawn_role"), "xp_reward": 0}, at)


func is_committed(body: Node) -> bool:
	var phase: Variant = body.get("melee_phase")
	return phase is RefCounted and bool((phase as RefCounted).call(&"is_committed"))


func is_flanking_mode(mode: int) -> bool:
	return mode == int(modes["lateral"]) or mode == int(modes["rear_point"])


func body_mesh(body: Node) -> MeshInstance3D:
	return body.get_node_or_null("ScarabBody") as MeshInstance3D


func vertex_count(mesh: Mesh) -> int:
	var arrays := mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	return vertices.size()


func hook_step(body: Node3D, hero_at: Vector3) -> Vector3:
	# ONE real behaviour-hook call (physics off: the body does not move).
	var to_player := hero_at - body.global_position
	to_player.y = 0.0
	return body.call(&"_behavior_velocity", DT, to_player)


func add_wall(arena: Node, center: Vector3, size: Vector3) -> StaticBody3D:
	# A real WORLD-layer box (feet height at the player's floor).
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	wall.add_child(shape)
	arena.add_child(wall)
	wall.global_position = Vector3(center.x, (arena.player as Node3D).global_position.y + size.y * 0.5, center.z)
	return wall


# ---------------------------------------------------------------- data --

func _test_data() -> void:
	var definition: Resource = load(SCARAB)
	check(near(float(definition.get("movement_speed")), BASE_SPEED),
		"Scarab base movement (surface, debug, fixture) is 6.5 m/s (got %.2f)" % float(definition.get("movement_speed")))
	var role: Resource = definition.get("flank_role")
	var safe: Resource = role.call(&"sanitized") if role != null else null
	check(safe != null and near(float(safe.get(&"approach_speed")), ROLE_SPEED) and near(float(safe.get(&"burst_multiplier")), BURST)
		and near(float(safe.get(&"burst_seconds")), 0.32) and near(float(safe.get(&"burst_recovery_seconds")), RECOVERY),
		"Cistern role: 7.2 m/s approach, bursts x1.15 for 0.32 s, 2.2 s recovery")
	if safe == null:
		return
	check(near(float(safe.get(&"rear_distance")), 2.5) and near(float(safe.get(&"lateral_radius")), 2.5)
		and near(float(safe.get(&"side_hold_seconds")), 1.0) and near(float(safe.get(&"weave_strength")), 0.3),
		"the flank route values are unchanged (2.5 m rear point, 2.5 m lateral radius, 1 s side hold, 0.3 weave)")
	var melee: Resource = definition.get("melee_attack")
	check(melee != null and near(float(melee.get("hp_damage")), 15.0) and near(float(melee.get("windup_seconds")), 0.35)
		and near(float(melee.get("active_seconds")), 0.16) and near(float(melee.get("recovery_seconds")), 0.4)
		and near(float(melee.get("cooldown_seconds")), 0.55) and near(float(melee.get("reach")), 0.95),
		"the Scarab bite keeps 15 HP and its 0.35 / 0.16 / 0.4 / 0.55 s timing and 0.95 m reach")
	check(melee != null and near(float(melee.get("lunge_distance")), 0.7) and near(float(melee.get("lunge_seconds")), 0.16)
		and bool(melee.get("tracking_enabled")) and near(float(melee.get("tracking_max_turn_degrees")), 10.0)
		and near(float(melee.get("tracking_window_fraction")), 0.5),
		"the lunge (0.7 m / 0.16 s) and attack tracking (50 %% window, 10 deg) are unchanged")
	check(int(definition.get("max_health")) == 300 and near(float(definition.get("spawn_cost")), 3.0)
		and int(definition.get("max_alive")) == 0 and int(definition.get("xp_reward")) == 3
		and near(float(definition.get("knockback_resistance")), 0.2),
		"health, spawn cost, spawn cap, XP and knockback resistance are unchanged")
	var wild: Resource = (role.get_script() as GDScript).new()
	wild.set(&"approach_speed", 40.0)
	wild.set(&"burst_multiplier", 5.0)
	wild.set(&"burst_seconds", NAN)
	wild.set(&"burst_recovery_seconds", 0.1)
	var high: Resource = wild.call(&"sanitized")
	check(near(float(high.get(&"approach_speed")), 7.2) and near(float(high.get(&"burst_multiplier")), 1.2)
		and near(float(high.get(&"burst_seconds")), 0.32) and near(float(high.get(&"burst_recovery_seconds")), 2.1),
		"sanitizing: approach <= 7.2 m/s, burst <= x1.2, NaN seconds -> 0.32, recovery >= 2.1 s")
	wild.set(&"burst_multiplier", 0.5)
	wild.set(&"burst_seconds", 9.0)
	wild.set(&"burst_recovery_seconds", INF)
	var low: Resource = wild.call(&"sanitized")
	check(near(float(low.get(&"burst_multiplier")), 1.0) and near(float(low.get(&"burst_seconds")), 0.5)
		and near(float(low.get(&"burst_recovery_seconds")), RECOVERY),
		"sanitizing: a burst never slows (>= x1.0), lasts <= 0.5 s, INF recovery -> 2.2 s")
	# The deterministic per-actor stagger.
	var staggers: Array[float] = []
	var stagger_ok := true
	for serial in range(1, 13):
		var wait := float(scarab_script.call(&"flank_burst_stagger", serial, RECOVERY))
		if wait < RECOVERY * 0.5 - EPS or wait >= RECOVERY or wait != float(scarab_script.call(&"flank_burst_stagger", serial, RECOVERY)):
			stagger_ok = false
		for other: float in staggers:
			if absf(other - wait) < 0.01:
				stagger_ok = false
		staggers.append(wait)
	check(stagger_ok, "the first burst waits 1.1 .. 2.2 s, the same for a serial every time, distinct for 12 actors")
	# The crawl layouts.
	var rest: Array = scarab_script.call(&"body_layout", 0.5, 1.2)
	var frame0: Array = scarab_script.call(&"crawl_layout", 0.5, 1.2, 0)
	check(str(frame0) == str(rest) and rest.size() == 9, "crawl frame 0 IS the rest body layout (nine boxes)")
	var frame_ok := true
	for frame in [1, 2]:
		var pose: Array = scarab_script.call(&"crawl_layout", 0.5, 1.2, frame)
		var forward := 0
		for index in range(9):
			var part: Array = pose[index]
			var base: Array = rest[index]
			if part[0] != base[0] or part[1] != base[1]:
				frame_ok = false
			var at: Vector3 = part[2]
			var rest_at: Vector3 = base[2]
			var moved := at - rest_at
			if index < 3:
				frame_ok = frame_ok and moved == Vector3.ZERO
				continue
			# Legs 3..8: tripod A = parts 3, 5, 7 (left front, left rear, right middle).
			var tripod_a := index == 3 or index == 5 or index == 7
			var swinging: bool = tripod_a == (frame == 1)
			if swinging:
				forward += 1
				frame_ok = frame_ok and near(moved.z, -0.08) and near(moved.y, 0.04) and near(moved.x, 0.0)
			else:
				frame_ok = frame_ok and near(moved.z, 0.08) and near(moved.y, 0.0) and near(moved.x, 0.0)
		frame_ok = frame_ok and forward == 3
	check(frame_ok, "crawl frames 1 / 2: the mirrored tripods swing 8 cm forward (lifted 4 cm) / back; shells and head stay")


# ----------------------------------------------------------------- cap --

func _test_cap() -> void:
	var arena: Node = await new_arena()
	var trial := cistern_trial(arena)
	var origin := freeze_hero_forward(arena, trial) if trial != null else (arena.player as Node3D).global_position
	var bare := bare_scarab(arena, origin + Vector3(12.0, 0.0, 0.0))
	check(bare != null and near(float(bare.get("movement_speed")), BASE_SPEED) and near(float(bare.call("pursuit_speed")), BASE_SPEED)
		and not bool(bare.call("is_cistern_flanker")),
		"a bare / surface Scarab pursues at 6.5 m/s without the role")
	check(bare != null and near(float(bare.call("_max_pursuit_speed")), ROLE_SPEED),
		"the Scarab's own pursuit cap is 7.2 m/s")
	var fast_scarab: Resource = (load(SCARAB) as Resource).duplicate()
	fast_scarab.set("movement_speed", 20.0)
	var capped := arena.director.spawn_definition(fast_scarab, {"xp_reward": 0}, origin + Vector3(-12.0, 0.0, 0.0)) as Node3D
	check(capped != null and near(float(capped.get("movement_speed")), ROLE_SPEED), "a 20 m/s Scarab copy is capped at 7.2 m/s")
	var fast_walker: Resource = (load(WALKER) as Resource).duplicate()
	fast_walker.set("movement_speed", 9.0)
	var walker := arena.director.spawn_definition(fast_walker, {"xp_reward": 0}, origin + Vector3(0.0, 0.0, 12.0)) as Node3D
	check(walker != null and near(float(walker.get("movement_speed")), 6.0) and near(float(walker.call("_max_pursuit_speed")), 6.0),
		"every other chaser keeps the 6 m/s cap (a 9 m/s Walker copy runs at 6)")
	var runner := arena.director.spawn_definition(load(RUNNER), {"xp_reward": 0}, origin + Vector3(0.0, 0.0, -12.0)) as Node3D
	check(runner != null and near(float(runner.get("movement_speed")), float((load(RUNNER) as Resource).get("movement_speed"))),
		"the Runner keeps its own speed")
	var bound: Node3D = bound_scarab(arena, trial, origin + Vector3(9.0, 0.0, 9.0)) if trial != null else null
	check(bound != null and bool(bound.call("is_cistern_flanker")) and near(float(bound.get("movement_speed")), ROLE_SPEED)
		and near(float(bound.call("pursuit_speed")), ROLE_SPEED),
		"the Cistern binding hook gives 7.2 m/s")


# --------------------------------------------------------------- weave --

func _test_weave() -> void:
	var arena: Node = await new_arena()
	var origin := (arena.player as Node3D).global_position
	(arena.player as Node3D).set_physics_process(false)
	var probe := bare_scarab(arena, origin + Vector3(0.0, 0.0, -30.0))
	var twin := bare_scarab(arena, origin + Vector3(4.0, 0.0, -30.0))
	if probe == null or twin == null:
		check(false, "the weave probes spawn")
		return
	probe.set_physics_process(false)
	twin.set_physics_process(false)
	await physics(1)
	for body: Node3D in [probe, twin]:
		body.set("weave_time", 0.0)
		body.set("skitter_time", 0.0)
	var to_player := Vector3(0.0, 0.0, 30.0)
	var lengths_ok := true
	var max_turn := 0.0
	var max_lean := 0.0
	var same := true
	var last := Vector3.ZERO
	var flips: Array[int] = []
	for step in range(360):
		var motion: Vector3 = probe.call(&"_behavior_velocity", DT, to_player)
		var twin_motion: Vector3 = twin.call(&"_behavior_velocity", DT, to_player)
		same = same and motion.is_equal_approx(twin_motion)
		lengths_ok = lengths_ok and near(motion.length(), BASE_SPEED)
		max_lean = maxf(max_lean, rad_to_deg(motion.angle_to(Vector3(0.0, 0.0, 1.0))))
		if step > 0:
			max_turn = maxf(max_turn, rad_to_deg(motion.angle_to(last)))
			if signf(motion.x) != signf(last.x) and signf(motion.x) != 0.0:
				flips.append(step)
		last = motion
	check(lengths_ok, "every skitter step has exactly the 6.5 m/s pursuit length (no hidden speed-up)")
	check(max_turn <= 11.5, "the heading turns at most %.2f deg per 60 Hz step (smooth, no jitter)" % max_turn)
	check(max_lean <= rad_to_deg(atan(1.1)) + 0.05, "the weave never leans past atan(1.1) (%.2f deg)" % max_lean)
	# The former 5 rad/s weave changed direction 9 times in 6 s.
	check(flips.size() >= 12, "more frantic: %d direction changes in 6 s (the former weave: 9)" % flips.size())
	var shortest := 9999
	var longest := 0
	for index in range(1, flips.size()):
		shortest = mini(shortest, flips[index] - flips[index - 1])
		longest = maxi(longest, flips[index] - flips[index - 1])
	check(flips.size() >= 3 and longest - shortest >= 3 and longest <= 50,
		"irregular zigzags: half swings last %d .. %d steps (never stalled)" % [shortest, longest])
	check(same, "pinned clocks give the identical skitter on two Scarabs (deterministic)")


# --------------------------------------------------------------- crawl --

func fallback_scarab(arena: Node, at: Vector3) -> Node3D:
	# Keep the original three-mesh parity test independent of the live atlas.
	var definition: EnemyDefinition = load(SCARAB).duplicate()
	definition.appearance = definition.appearance.duplicate()
	definition.appearance.visual_scene = null
	return arena.director.spawn_definition(definition, {"xp_reward": 0}, at)


func _test_crawl() -> void:
	var arena: Node = await new_arena()
	var hero: Node3D = arena.player
	hero.set_physics_process(false)
	var origin := hero.global_position
	var scarab := fallback_scarab(arena, origin + Vector3(0.0, 0.0, -26.0))
	if scarab == null:
		check(false, "the crawl Scarab spawns")
		return
	var body := body_mesh(scarab)
	var frames_ok := body != null and bool(scarab.call("has_crawl_cadence"))
	var meshes: Array[Mesh] = []
	if frames_ok:
		for frame in range(3):
			var pose := scarab.call("crawl_mesh", frame) as Mesh
			frames_ok = frames_ok and pose != null and bool(shared.call(&"is_shared", pose)) and not meshes.has(pose) \
				and pose.get_surface_count() == 1
			meshes.append(pose)
	check(frames_ok, "the merged body owns a crawl cadence of three distinct SHARED single-surface meshes")
	if not frames_ok:
		return
	check(body.mesh == meshes[0] and int(scarab.get("crawl_frame")) == 0 and body.get_child_count() == 0,
		"a fresh Scarab shows the rest frame on ONE MeshInstance3D without children")
	var vertex_ok := true
	for pose: Mesh in meshes:
		vertex_ok = vertex_ok and vertex_count(pose) == vertex_count(meshes[0]) and vertex_count(pose) > 0
	check(vertex_ok, "all crawl frames carry the same nine boxes (equal vertex counts)")
	var node_count := scarab.get_child_count()
	var entries := int(shared.call(&"entry_count"))
	var flips_before := int(scarab.get("crawl_flips"))
	var shown_ok := true
	for step in range(60):
		await physics_frame
		var frame := int(scarab.get("crawl_frame"))
		shown_ok = shown_ok and frame >= 1 and frame <= 2 and body.mesh == meshes[frame]
	var base_flips := int(scarab.get("crawl_flips")) - flips_before
	check(shown_ok, "while running the body always shows a tripod frame (the shared mesh of crawl_frame)")
	check(base_flips >= 12 and base_flips <= 20, "6.5 m/s scuttles at %d flips per second (expected ~14, cap 20)" % base_flips)
	check(scarab.get_child_count() == node_count and int(shared.call(&"entry_count")) == entries,
		"flipping adds no node and builds no geometry (cache %d entries)" % entries)
	# A burst-equivalent speed scuttles visibly faster.
	scarab.set("movement_speed", ROLE_SPEED * BURST)
	flips_before = int(scarab.get("crawl_flips"))
	await physics(60)
	var fast_flips := int(scarab.get("crawl_flips")) - flips_before
	check(fast_flips >= base_flips + 2 and fast_flips <= 20,
		"8.28 m/s (a flank burst) scuttles faster: %d vs %d flips per second" % [fast_flips, base_flips])
	# Clean reset: standing still returns to the rest frame.
	scarab.set("movement_speed", 0.0)
	var resets_before := int(scarab.get("crawl_resets"))
	await physics(10)
	check(int(scarab.get("crawl_frame")) == 0 and body.mesh == meshes[0] and int(scarab.get("crawl_resets")) == resets_before + 1,
		"standing still for 0.12 s resets to the rest frame exactly once")
	var idle_flips := int(scarab.get("crawl_flips"))
	await physics(10)
	check(int(scarab.get("crawl_flips")) == idle_flips and body.mesh == meshes[0], "an idle Scarab never flips")
	scarab.set("movement_speed", BASE_SPEED)
	await physics(6)
	check(int(scarab.get("crawl_frame")) != 0, "moving again resumes the crawl at once")
	# Pause freezes the cadence with the body.
	paused = true
	var frozen_frame := int(scarab.get("crawl_frame"))
	var frozen_flips := int(scarab.get("crawl_flips"))
	var frozen_at := scarab.global_position
	await physics(20)
	check(int(scarab.get("crawl_frame")) == frozen_frame and int(scarab.get("crawl_flips")) == frozen_flips
		and scarab.global_position == frozen_at, "paused: no flip and no motion")
	paused = false
	await physics(6)
	check(int(scarab.get("crawl_flips")) > frozen_flips, "resumed: the crawl continues")
	# Death shows the rest pose at once.
	scarab.call("take_hit", 1.0e7)
	check(bool(scarab.get("is_dead")) and int(scarab.get("crawl_frame")) == 0 and body.mesh == meshes[0],
		"a killed Scarab shows the rest frame")
	await physics(2)
	var later := fallback_scarab(arena, origin + Vector3(6.0, 0.0, -26.0))
	check(later != null and body_mesh(later) != null and body_mesh(later).mesh == meshes[0]
		and later.call("crawl_mesh", 1) == meshes[1], "a later Scarab reuses the same three shared meshes")


# -------------------------------------------------------------- bursts --

func _test_bursts() -> void:
	var arena: Node = await new_arena()
	var trial := cistern_trial(arena)
	check(trial != null, "the run's real Cistern trial exists")
	if trial == null:
		return
	var origin := freeze_hero_forward(arena, trial)
	var body := bound_scarab(arena, trial, origin + Vector3(6.0, 0.0, 0.0))
	if body == null:
		check(false, "the burst Scarab spawns")
		return
	body.set_physics_process(false)
	await physics(1)
	var serial := int(body.get("flank_serial"))
	var expected_wait := float(scarab_script.call(&"flank_burst_stagger", serial, RECOVERY))
	check(serial > 0 and near(float(body.get("flank_burst_wait")), expected_wait),
		"registered (serial %d): the first burst waits its deterministic stagger %.3f s" % [serial, expected_wait])
	var modes_ok := true
	var speeds_ok := true
	var runs: Array[int] = []
	var starts: Array[int] = []
	var gaps: Array[int] = []
	var run_length := 0
	var last_end := -1
	var boosted := 0
	for step in range(600):
		var motion := hook_step(body, origin)
		modes_ok = modes_ok and is_flanking_mode(int(body.get("flank_mode")))
		var bursting := bool(body.call("is_flank_bursting")) or float(body.get("flank_burst_factor")) > 1.0
		if bursting:
			boosted += 1
			speeds_ok = speeds_ok and near(motion.length(), ROLE_SPEED * BURST)
			if run_length == 0:
				starts.append(step)
				if last_end >= 0:
					gaps.append(step - last_end - 1)
			run_length += 1
		else:
			speeds_ok = speeds_ok and near(motion.length(), ROLE_SPEED)
			if run_length > 0:
				runs.append(run_length)
				last_end = step - 1
			run_length = 0
	check(modes_ok, "the staged Scarab really flanks (LATERAL / REAR_POINT) on every step")
	check(speeds_ok, "boosted steps are exactly 7.2 x 1.15 m/s, all others exactly 7.2 m/s")
	check(not starts.is_empty() and absi(starts[0] + 1 - int(ceilf(expected_wait / DT))) <= 1,
		"the first burst starts at the stagger (step %d for %.3f s)" % [starts[0] if not starts.is_empty() else -1, expected_wait])
	var runs_ok := not runs.is_empty()
	for length in runs:
		runs_ok = runs_ok and length == BURST_STEPS
	check(runs_ok, "every burst lasts exactly 20 steps = 0.33 s at 60 Hz (%s)" % str(runs))
	var gaps_ok := gaps.size() >= 2
	for gap in gaps:
		gaps_ok = gaps_ok and gap >= 131 and gap <= 133
	check(gaps_ok, "recovery between bursts is 2.2 s (%s steps, never below 2.1 s)" % str(gaps))
	check(starts.size() >= 3 and int(body.get("flank_bursts")) == starts.size() and int(body.get("flank_burst_steps")) == boosted,
		"10 s of flanking: %d bursts, counters agree" % starts.size())
	check(float(boosted) / 600.0 <= 0.34 / 2.5 + 0.01, "bursts are short: %.1f %% of the flank time" % (100.0 * float(boosted) / 600.0))
	# Slows multiply the burst (the real obelisk field, player inside, body outside).
	var flow: RefCounted = (load(RUN_FLOW) as GDScript).new()
	var field: RefCounted = (load(OBELISK_FIELD) as GDScript).new(flow, arena.player, 4.5)
	field.call(&"set_active", true, origin)
	body.set("pursuit_field", field)
	while bool(body.call("is_flank_bursting")):
		hook_step(body, origin)
	body.set("flank_burst_wait", 0.0)
	var slowed_burst := hook_step(body, origin)
	check(float(body.call("pursuit_factor")) == 0.7 and bool(body.call("is_flank_bursting"))
		and near(slowed_burst.length(), ROLE_SPEED * BURST * 0.7),
		"a slowed burst runs at 7.2 x 1.15 x 0.7 (%.3f m/s)" % slowed_burst.length())
	for step in range(BURST_STEPS):
		hook_step(body, origin)
	var slowed := hook_step(body, origin)
	check(not bool(body.call("is_flank_bursting")) and near(slowed.length(), ROLE_SPEED * 0.7),
		"after the burst the slowed pace is 7.2 x 0.7 again (%.3f m/s)" % slowed.length())
	field.call(&"set_active", false)
	body.set("pursuit_field", null)
	# The rear close cuts a running burst and never bursts.
	body.set("flank_burst_wait", 0.0)
	hook_step(body, origin)
	var cuts := int(body.get("flank_burst_cuts"))
	check(bool(body.call("is_flank_bursting")), "a burst runs before the body reaches the rear")
	body.global_position = origin + Vector3(0.0, 0.0, 3.0)
	var behind := hook_step(body, origin)
	check(int(body.get("flank_mode")) == int(modes["rear_close"]) and not bool(body.call("is_flank_bursting"))
		and float(body.get("flank_burst_factor")) == 1.0 and int(body.get("flank_burst_cuts")) == cuts + 1
		and near(float(body.get("flank_burst_wait")), RECOVERY) and near(behind.length(), ROLE_SPEED),
		"entering the rear close cuts the burst at once (7.2 m/s, full 2.2 s recovery)")
	body.set("flank_burst_wait", 0.0)
	var rear_ok := true
	for step in range(10):
		var motion := hook_step(body, origin)
		rear_ok = rear_ok and not bool(body.call("is_flank_bursting")) and near(motion.length(), ROLE_SPEED)
	check(rear_ok and int(body.get("flank_mode")) == int(modes["rear_close"]), "closing from the rear never bursts")
	# A bare Scarab never bursts.
	var bare := bare_scarab(arena, origin + Vector3(-6.0, 0.0, 0.0))
	var bare_ok := bare != null
	if bare != null:
		bare.set_physics_process(false)
		for step in range(200):
			bare_ok = bare_ok and near(hook_step(bare, origin).length(), BASE_SPEED)
	check(bare_ok and int(bare.get("flank_bursts")) == 0, "a bare Scarab never bursts (200 steps at exactly 6.5 m/s)")
	check(int(body.get("flank_frozen_steps")) == 0, "no committed step was involved (the hook alone)")


# --------------------------------------------------------------- crowd --

func _test_crowd() -> void:
	var arena: Node = await new_arena()
	var trial := cistern_trial(arena)
	if trial == null:
		check(false, "the crowd trial exists")
		return
	var origin := freeze_hero_forward(arena, trial)
	var crowd: Array[Node3D] = []
	for index in range(CROWD):
		var angle := TAU * float(index) / float(CROWD)
		var ring := 14.0 + float(index % 6)
		var body := bound_scarab(arena, trial, origin + Vector3(cos(angle), 0.0, sin(angle)) * ring)
		if body != null:
			crowd.append(body)
	var bound_ok := crowd.size() == CROWD
	for body in crowd:
		bound_ok = bound_ok and bool(body.call("is_cistern_flanker"))
	check(bound_ok, "%d of 240 Scarabs bound through the trial's own hook" % crowd.size())
	if crowd.is_empty():
		return
	var sheet := load("res://assets/sprites/enemies/scarab.png") as Texture2D
	var entries := int(shared.call(&"entry_count"))
	var last_at: Array[Vector3] = []
	var was_bursting: Array[bool] = []
	var run: Array[int] = []
	var last_end: Array[int] = []
	for body in crowd:
		last_at.append(body.global_position)
		was_bursting.append(false)
		run.append(0)
		last_end.append(-1)
	var max_step := ROLE_SPEED * BURST / 60.0 * 1.6 + 0.02
	var teleports := 0
	var largest_step := 0.0
	var committed_boosts := 0
	var mode_violations := 0
	var longest_run := 0
	var shortest_gap := 1 << 30
	var gaps := 0
	var burst_bodies := {}
	var starts_per_frame := {}
	var foreign_sheets := 0
	var too_many_flips := 0
	var began := Time.get_ticks_usec()
	for frame in range(240):
		await physics_frame
		for index in range(crowd.size()):
			var body := crowd[index]
			if not is_instance_valid(body) or bool(body.get("is_dead")):
				continue
			var step_length := flat(body.global_position, last_at[index])
			largest_step = maxf(largest_step, step_length)
			if step_length > max_step:
				teleports += 1
			last_at[index] = body.global_position
			var bursting := bool(body.call("is_flank_bursting")) or float(body.get("flank_burst_factor")) > 1.0
			if is_committed(body) and bursting:
				committed_boosts += 1
			if bursting and not is_flanking_mode(int(body.get("flank_mode"))):
				mode_violations += 1
			if bursting:
				if not was_bursting[index]:
					burst_bodies[index] = true
					starts_per_frame[frame] = int(starts_per_frame.get(frame, 0)) + 1
					if last_end[index] >= 0:
						gaps += 1
						shortest_gap = mini(shortest_gap, frame - last_end[index] - 1)
				run[index] += 1
				longest_run = maxi(longest_run, run[index])
			elif was_bursting[index]:
				last_end[index] = frame - 1
				run[index] = 0
			was_bursting[index] = bursting
			var model := body.get("_heavy_motion") as Node3D
			var shown := model.get("body") as Sprite3D if model != null else null
			if shown == null or shown.texture != sheet or not shown.visible or body_mesh(body) != null:
				foreign_sheets += 1
	var per_frame_ms := float(Time.get_ticks_usec() - began) / 1000.0 / 240.0
	var trims := 0
	var trimmed_max := 0.0
	var splits := 0
	for body in crowd:
		if is_instance_valid(body) and int(body.get("crawl_flips")) > 81:
			too_many_flips += 1
		if is_instance_valid(body):
			trims += int(body.get("motion_trims"))
			trimmed_max = maxf(trimmed_max, float(body.get("motion_trimmed_max")))
			splits += int(body.get("motion_substeps"))
	print("info: scarab crowd largest step %.3f m (budget %.4f m); motion guard trimmed %d steps, at most %.3f m of unrequested correction"
		% [largest_step, max_step, trims, trimmed_max])
	var busiest := 0
	for frame: int in starts_per_frame:
		busiest = maxi(busiest, int(starts_per_frame[frame]))
	print("info: scarab crowd %d bound Scarabs, %.2f ms wall time per physics frame incl. probes (no FPS claim); %d bursting bodies, busiest start frame %d"
		% [crowd.size(), per_frame_ms, burst_bodies.size(), busiest])
	check(burst_bodies.size() >= MIN_BURST_BODIES, "a real crowd bursts while flanking (%d of %d bodies)" % [burst_bodies.size(), crowd.size()])
	check(committed_boosts == 0, "never a burst while a bite is committed (%d)" % committed_boosts)
	check(mode_violations == 0, "bursts only in the flank modes (%d violations)" % mode_violations)
	check(longest_run <= BURST_STEPS, "no burst lasts longer than 20 steps (longest %d)" % longest_run)
	check(gaps == 0 or shortest_gap >= MIN_RECOVERY_STEPS,
		"recovery >= 2.1 s between bursts of one body (%d repeats, shortest %d steps)" % [gaps, shortest_gap])
	check(busiest <= MAX_STARTS_PER_FRAME and starts_per_frame.size() >= 20,
		"staggered: at most %d starts in one frame, %d distinct start frames" % [busiest, starts_per_frame.size()])
	check(teleports == 0, "no step longer than the burst pace allows (no teleport, %d)" % teleports)
	check(splits == 0, "at 60 Hz no crowd Scarab splits a move: one motion query per resolved step (%d)" % splits)
	check(foreign_sheets == 0, "every body uses the shared Scarab sheet (%d foreign)" % foreign_sheets)
	check(int(shared.call(&"entry_count")) == entries, "240 crawling Scarabs build no new geometry")
	check(too_many_flips == 0, "no body flips faster than 20 per second (%d)" % too_many_flips)
	var heading_model: RefCounted = trial.get("flank_heading")
	check(int(heading_model.call(&"registered_count")) <= CROWD, "the shared registry stays within the 240 cap")


# ---------------------------------------------------------------- bite --

func _test_bite() -> void:
	var arena: Node = await new_arena()
	var trial := cistern_trial(arena)
	if trial == null:
		check(false, "the bite trial exists")
		return
	var origin := freeze_hero_forward(arena, trial)
	var body := bound_scarab(arena, trial, origin + Vector3(4.0, 0.0, -1.0))
	if body == null:
		check(false, "the bite Scarab spawns")
		return
	await physics(1)
	body.set("flank_burst_wait", 0.0)
	var bursts_before := int(body.get("flank_bursts"))
	var windup_steps := 0
	var first_windup_done := false
	var committed_ok := true
	var committed_steps := 0
	var lunge_cap := 0.7 / 0.16 + 0.35
	for step in range(240):
		await physics_frame
		var phase := int((body.call("melee_snapshot") as Dictionary).get("phase", -1))
		if phase == P_WINDUP and not first_windup_done:
			windup_steps += 1
		elif windup_steps > 0:
			first_windup_done = true
		if is_committed(body):
			committed_steps += 1
			committed_ok = committed_ok and not bool(body.call("is_flank_bursting")) \
				and float(body.get("flank_burst_factor")) == 1.0 and planar(body.get("velocity")) <= lunge_cap
		if first_windup_done and committed_steps > 0 and step > 120:
			break
	check(int(body.get("flank_bursts")) > bursts_before, "the Scarab burst while flanking towards the bite")
	check(int(body.get("melee_starts")) >= 1 and committed_steps > 0, "a real bite was committed (%d steps)" % committed_steps)
	check(committed_ok, "no burst and no boost while committed (voluntary speed <= the 0.7 m / 0.16 s lunge)")
	check(windup_steps >= 20 and windup_steps <= 23, "the 0.35 s windup is never shortened (%d steps)" % windup_steps)
	var private_melee: Resource = body.get("melee")
	check(private_melee != null and near(float(private_melee.get("hp_damage")), 15.0), "the bite still deals 15 HP")
	check(int(body.get("flank_frozen_steps")) > 0, "the route froze during the committed bite")


# -------------------------------------------------------------- tunnel --

func _test_tunnel() -> void:
	for hz: int in [60, 30]:
		var arena: Node = await new_arena()
		Engine.physics_ticks_per_second = hz
		await physics(3)
		var trial := cistern_trial(arena)
		if trial == null:
			check(false, "the tunnel trial exists")
			return
		var origin := freeze_hero_forward(arena, trial)
		var wall_x := origin.x - 4.0
		add_wall(arena, Vector3(wall_x, 0.0, origin.z), Vector3(0.3, 3.0, 40.0))
		var bound := bound_scarab(arena, trial, origin + Vector3(-7.0, 0.0, 0.0))
		var bare := bare_scarab(arena, origin + Vector3(-7.0, 0.0, 3.0))
		if bound == null or bare == null:
			check(false, "the tunnel Scarabs spawn (%d Hz)" % hz)
			return
		await physics(1)
		bound.set("flank_burst_wait", 0.0)
		var limit := wall_x - 0.15 - 0.5 + 0.06
		var bound_max := -INF
		var bare_max := -INF
		# Additive: the first open-floor steps (the wall is >= 2.3 m away) keep
		# the full 6.5 m/s per tick and take neither a contact split nor a trim.
		var bare_last := bare.global_position
		var open_ok := true
		for step in range(hz * 2):
			await physics_frame
			bound_max = maxf(bound_max, bound.global_position.x)
			bare_max = maxf(bare_max, bare.global_position.x)
			if step < 4:
				open_ok = open_ok and near(flat(bare.global_position, bare_last), BASE_SPEED / float(hz), 0.01)
				bare_last = bare.global_position
				if step == 3:
					for body: Node3D in [bound, bare]:
						open_ok = open_ok and int(body.get("motion_substeps")) == 0 and int(body.get("motion_trims")) == 0
		check(int(bound.get("flank_bursts")) >= 1, "%d Hz: the role Scarab bursts along the wall" % hz)
		check(bound_max <= limit, "%d Hz: the bursting role Scarab never passes the wall (max x %.3f, limit %.3f)" % [hz, bound_max, limit])
		check(bare_max <= limit, "%d Hz: the 6.5 m/s bare Scarab never passes the wall (max x %.3f, limit %.3f)" % [hz, bare_max, limit])
		check(open_ok, "%d Hz: open floor keeps 6.5 m/s per tick (%.3f m) without a contact split or trim" % [hz, BASE_SPEED / float(hz)])
		var splits := int(bound.get("motion_substeps")) + int(bare.get("motion_substeps"))
		if hz == 60:
			check(splits == 0, "60 Hz: pressing the wall never splits a move (one motion query per step, %d)" % splits)
		else:
			check(splits > 0, "%d Hz: steps pressing the wall resolve as 60 Hz-length moves (%d split steps)" % [hz, splits])
	Engine.physics_ticks_per_second = 60
