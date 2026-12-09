extends SceneTree

# ---------------------------------------------------------------------------
# DESERT DUNES BALANCE VISUAL: production-renderer capture entrypoints for the
# critical Desert Dunes combinations (real scenes/run/arena.tscn, real camera,
# real enemies/hazards/HUD; no mock-ups). All four persistence leases; fixed
# seeds; in-memory lease profiles. The checks also run headless; PNGs are
# written only with a rendering device. These captures are INPUT for the
# coordinator's rendered verification and human readability judgement; the
# suite asserts only that each scene shows what its name says.
#
#   pair-tank-scorpion          a Scorpion ambush warning next to a Tank
#   pair-bloated-vulture        a live puddle at the player + a Vulture dive
#   budget-saturated            2 committed specialists + Jackal lanes + puddles
#   s5-ring-warning / -emitted  the Survive 5 Min Runner ring (90 real s)
#                               around live specialists
#   pursuer-ring-puddles        the genuine Burial Ring + a clustered burst
#   gravity-core-bloated        Gravity Core pulling a Bloated cluster
#   late-mix-1280x720 / -640x480  real director spawning in the final stage
#
# Run (rendering device required for PNGs; from the project root):
#   <godot_console.exe> --path . --audio-driver Dummy --script \
#       res://tests/visual/desert_dunes_balance_visual.gd -- --out=<folder>
# Prints "CAPTURE <name>" lines and "DESERT DUNES BALANCE VISUAL captures=N
# checks=N failures=M sections=K/K" (captures=0 headless).
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const OUTPUT := "desert_dunes_balance_visual"
const TANK := "res://data/enemies/tank.tres"
const WALKER := "res://data/enemies/walker.tres"
const JACKAL := "res://data/enemies/jackal.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const SCORPION := "res://data/enemies/burrowing_scorpion.tres"
const VULTURE := "res://data/enemies/carrion_vulture.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const PUDDLE_ID := &"infectious_puddle"
const S_APPROACH := 1
const S_WINDUP := 2
const SECTION_MINIMUMS := {"captures": 15}

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin(name_value: String) -> void:
	section = name_value
	section_counts[name_value] = int(section_counts.get(name_value, 0))
	print("SECTION ", name_value)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func capture(file_name: String) -> void:
	await frames(4)
	print("CAPTURE ", file_name)
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(Paths.output_file(OUTPUT, file_name + ".png"))
	captures += 1


func set_window(size: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(size)
	root.size = size


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	set_window(Vector2i(1280, 720))
	begin("captures")
	await _scene_pairs()
	await _scene_budget()
	await _scene_ring()
	await _scene_pursuer()
	await _scene_gravity()
	await _scene_late_mix()
	for action: StringName in [&"shoot", &"ultimate"]:
		Input.action_release(action)
	paused = false
	set_window(Vector2i(1280, 720))
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count < int(SECTION_MINIMUMS[name_value]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
		else:
			complete += 1
	print("DESERT DUNES BALANCE VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func make_arena(mode: int, character: int = 0, ultimate_id: StringName = &"") -> Node:
	gp.end_debug_lease()
	gp.begin_debug_lease()
	if ultimate_id != &"":
		var profile: ProfileData = gp.get_profile()
		var character_id := Catalog.character_of(ultimate_id)
		if Catalog.unlock_rule(ultimate_id) == Catalog.UNLOCK_BOSS:
			# CHANGED CONTRACT (skill trees): an explicit recorded grant fixture
			# (the boss bridge is retired).
			profile.grant_unlock(Catalog.unlock_id(ultimate_id))
		else:
			profile.grant_unlock(Catalog.unlock_id(Catalog.for_character(character_id)[1]))
	paused = false
	session.selected_character = character
	session.selected_mode = mode
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(character, ultimate_id)
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 8181)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	(arena.director as Node).enemy_spawned.connect(func(enemy: Node3D) -> void: enemy.set("xp_reward_override", 0))
	await physics(2)
	return arena


func spawn_at(arena: Node, path: String, offset: Vector3) -> Node3D:
	var hero: Node3D = arena.player
	var body: Node3D = arena.director.spawn_definition(load(path), {"xp_reward": 0}, hero.global_position + offset)
	if body != null:
		body.set("screen_check_override", 1)
	return body


func kill(enemy: Node3D) -> void:
	if is_instance_valid(enemy) and not bool(enemy.get("is_dead")):
		enemy.take_attributed_hit(float(enemy.get("health")) + 1.0, DamageSource.PROJECTILE)


func puddles(arena: Node) -> int:
	var count := 0
	for hazard: Node3D in arena.hazards.live_hazards():
		if (hazard.get("definition") as HazardDefinition).id == PUDDLE_ID:
			count += 1
	return count


func wait_for(predicate: Callable, max_frames: int, rearm: Array[Node3D]) -> bool:
	for index in range(max_frames):
		if bool(predicate.call()):
			return true
		if index % 30 == 0:
			for body: Node3D in rearm:
				if is_instance_valid(body) and not bool(body.get("is_dead")) and not bool(body.call("holds_attack_slot")):
					body.call("debug_ready_attack")
		await physics_frame
	return bool(predicate.call())


func _scene_pairs() -> void:
	var arena: Node = await make_arena(0)
	spawn_at(arena, TANK, Vector3(-3.5, 0.0, 1.0))
	# Leave enough approach distance for the real 0.5 s visibility gate:
	# at 2.4 m/s, a 4 m spawn crosses the 3.5 m minimum before it can burrow.
	var scorpion := spawn_at(arena, SCORPION, Vector3(5.0, 0.0, -1.0))
	var rearm: Array[Node3D] = [scorpion]
	var warned := await wait_for(func() -> bool: return is_instance_valid(scorpion) and bool(scorpion.call("is_marker_visible")), 600, rearm)
	check(warned, "pair-tank-scorpion: the Scorpion's fixed warning marker is shown")
	await capture("pair-tank-scorpion")
	var second: Node = await make_arena(0)
	var bloated := spawn_at(second, BLOATED, Vector3(1.0, 0.0, 0.5))
	var vulture := spawn_at(second, VULTURE, Vector3(-6.0, 0.0, 2.0))
	await physics(10)
	kill(bloated)
	var rearm2: Array[Node3D] = [vulture]
	var both := await wait_for(func() -> bool: return puddles(second) > 0 and is_instance_valid(vulture) and bool(vulture.call("is_marker_visible")), 420, rearm2)
	check(puddles(second) > 0, "pair-bloated-vulture: a genuine death puddle is live")
	check(both, "pair-bloated-vulture: the Vulture's dive marker shows while the puddle lives")
	await capture("pair-bloated-vulture")


func _scene_budget() -> void:
	var arena: Node = await make_arena(0)
	var specialists: Array[Node3D] = []
	for index in range(3):
		specialists.append(spawn_at(arena, SCORPION, Vector3(cos(TAU * index / 3.0), 0.0, sin(TAU * index / 3.0)) * 5.0))
	for index in range(2):
		specialists.append(spawn_at(arena, VULTURE, Vector3(-7.0 + 14.0 * index, 0.0, 3.0)))
	for index in range(4):
		spawn_at(arena, JACKAL, Vector3(cos(TAU * index / 4.0 + 0.4), 0.0, sin(TAU * index / 4.0 + 0.4)) * 6.0)
	for index in range(4):
		kill(spawn_at(arena, BLOATED, Vector3(cos(TAU * index / 4.0), 0.0, sin(TAU * index / 4.0)) * 3.0))
	var budget: SpecialistAttackBudget = arena.director.attack_budget
	var saturated := await wait_for(func() -> bool: return budget.active_count() == 2 and get_nodes_in_group(&"charge_attackers").size() > 0, 900, specialists)
	check(budget.active_count() <= 2, "budget-saturated: at most 2 committed specialists on screen")
	check(saturated, "budget-saturated: 2 specialist warnings and a Jackal lane at once")
	check(puddles(arena) > 0, "budget-saturated: puddles from the genuine Bloated deaths")
	await capture("budget-saturated")


func _scene_ring() -> void:
	var arena: Node = await make_arena(1)
	arena.elapsed_time = 89.5
	var specialists: Array[Node3D] = [spawn_at(arena, SCORPION, Vector3(4.0, 0.0, 2.0)), spawn_at(arena, VULTURE, Vector3(-5.0, 0.0, -2.0))]
	var timeline: Node = arena.timed_events
	var warning := await wait_for(func() -> bool: return float(timeline.ring_warning_left) > 0.0, 240, specialists)
	check(warning, "s5-ring-warning: the Survive 5 Min Runner ring warns at 90 REAL s")
	await capture("s5-ring-warning")
	var emitted := await wait_for(func() -> bool: return int(timeline.snapshot().get("ring_spawned", 0)) > 0 and not bool(timeline.ring_emitting), 300, specialists)
	check(emitted, "s5-ring-emitted: Runners emerged around the specialists")
	check(int(arena.director.live_enemy_count()) <= 240, "s5-ring-emitted: inside the 240 cap")
	await capture("s5-ring-emitted")


func _scene_pursuer() -> void:
	var arena: Node = await make_arena(0)
	(arena.bosses.schedule as BossSchedule).next_event_time = 1200.0
	paused = true
	arena.elapsed_time = 899.95
	arena.advance_frame(0.1)
	var active := bool(arena.bosses.is_hunter_event_active())
	if active:
		arena.bosses.advance(10.0, arena.elapsed_time)
	await frames(2)
	paused = false
	var boss: Node3D = arena.bosses.get_boss()
	check(active and boss != null, "pursuer-ring-puddles: the genuine hunter is on the field")
	if boss == null:
		return
	var no_rearm: Array[Node3D] = []
	await wait_for(func() -> bool: return not is_instance_valid(boss) or int(boss.get("state")) == S_APPROACH, 400, no_rearm)
	var hero: Node3D = arena.player
	var toward := hero.global_position - boss.global_position
	toward.y = 0.0
	if toward.length_squared() < 0.01:
		toward = Vector3(0.0, 0.0, 1.0)
	hero.global_position = boss.global_position + toward.normalized() * 6.0
	boss.set("screen_check_override", 1)
	boss.set("cooldown_remaining", 0.0)
	boss.set("debug_next_pattern", &"pursuer_ring")
	var windup := await wait_for(func() -> bool: return int(boss.get("state")) == S_WINDUP, 240, no_rearm)
	for index in range(8):
		var angle := TAU * float(index) / 8.0
		kill(spawn_at(arena, BLOATED, Vector3(1.5, 0.0, 1.5) + Vector3(cos(angle), 0.0, sin(angle)) * 1.1))
	await frames(2)
	await physics(20)
	check(windup and puddles(arena) > 0, "pursuer-ring-puddles: ring warning and puddles together")
	await capture("pursuer-ring-puddles")


func _scene_gravity() -> void:
	var arena: Node = await make_arena(0, 0, &"gravity_core")
	check(arena.ultimate_loadout == &"gravity_core", "gravity-core-bloated: Gravity Core equipped")
	gi._on_pad_activity(4)
	arena.player.set("stick_aim_direction", Vector3.RIGHT)
	for index in range(8):
		spawn_at(arena, BLOATED, Vector3(5.0 + float(index % 3), 0.0, -3.0 + float(index)))
	for index in range(10):
		spawn_at(arena, WALKER, Vector3(6.0 + float(index % 4), 0.0, -4.0 + float(index) * 0.8))
	await physics(3)
	arena.ultimates.charge.add_active_time(Catalog.CHARGE_SECONDS)
	await physics_frame
	Input.action_press(&"ultimate")
	await physics_frame
	Input.action_release(&"ultimate")
	await physics(120)
	check(int(arena.ultimates.activations) == 1, "gravity-core-bloated: the core is active")
	await capture("gravity-core-bloated")
	Input.action_press(&"shoot")
	await physics(180)
	Input.action_release(&"shoot")
	check(arena.hazards.get_child_count() <= 12, "gravity-core-bloated: hazard node cap holds")
	await capture("gravity-core-bloated-late")


func _scene_late_mix() -> void:
	for size: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
		set_window(size)
		var arena: Node = await make_arena(0)
		(arena.bosses.schedule as BossSchedule).next_event_time = 330.0
		arena.elapsed_time = 240.0
		arena.director.spawning_enabled = true
		await physics(480)
		check(int(arena.director.live_enemy_count()) > 0 and int(arena.director.live_enemy_count()) <= 240,
			"late-mix-%dx%d: real director arrivals inside the cap" % [size.x, size.y])
		await capture("late-mix-%dx%d" % [size.x, size.y])
