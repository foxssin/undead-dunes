extends SceneTree

# ---------------------------------------------------------------------------
# DESERT DUNES BALANCE - BOUNDED REPRESENTATIVE LOAD (Desert Dunes review).
#
# ONE bounded scenario on the real composed arena (Endless, Desert Dunes,
# Gunslinger, No Ultimate, real clock at 610 s = final authored stage with
# health/elite scaling): a constant late-mix crowd of 232 actors (Vultures 2,
# Scorpions 3, Jackals 6 at their max_alive, the rest Tanks/Runners/Walkers)
# plus a clustered burst of 8 Bloated every 2 s that is killed genuinely the
# next step (8 puddles per burst), so the crowd never exceeds the shipped 240
# ceiling and nothing is ever removed to make room. Specialists are forced
# on-screen and re-armed every second (fairness gates still apply).
#
# RECORDED PER PHYSICS STEP (printed as LOAD lines, NEVER asserted):
#   wall_usec      Time.get_ticks_usec() around `await physics_frame`: WALL
#                  time of one main-loop iteration, including idle/sync. With
#                  --fixed-fps 60 the simulation is decoupled from real time.
#   physics_ms     Performance.TIME_PHYSICS_PROCESS: engine-reported time spent
#                  in physics callbacks (main-thread wall time, NOT CPU time).
#   process_ms     Performance.TIME_PROCESS: the same for idle callbacks.
#   actors / hazard nodes / live puddles / budget / Jackal charge group.
# CPU time is NOT measured: GDScript exposes no per-process CPU clock. This is
# a bounded 30 s scenario, NOT a full-run benchmark and not a frame-rate
# guarantee; a coordinator must run it natively (and rendered) for evidence.
#
# ASSERTED (functional bounds only): live <= 240 every step, HazardField nodes
# <= 12, live puddles <= 6, specialist budget <= 2, Jackal group <= 3, every
# burst death genuine (one puddle each), all planned steps sampled in PLAYING.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 \
#       --script res://tests/regression/desert_dunes_balance_load.gd
#   (rendered, for representative timings:)
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 \
#       --script res://tests/regression/desert_dunes_balance_load.gd
# Prints "LOAD ..." lines, "SECTION <name> checks=N" and "DESERT DUNES BALANCE
# LOAD checks=N failures=M sections=K/K"; exits 1 on any failure.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const RUNNER := "res://data/enemies/runner.tres"
const TANK := "res://data/enemies/tank.tres"
const JACKAL := "res://data/enemies/jackal.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const SCORPION := "res://data/enemies/burrowing_scorpion.tres"
const VULTURE := "res://data/enemies/carrion_vulture.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const PUDDLE_ID := &"infectious_puddle"
const SCENARIO_SECONDS := 30.0
const BURST_INTERVAL := 2.0
const BURST_SIZE := 8
const CROWD := 232
const START_AT := 610.0
const SECTION_MINIMUMS := {"load": 12}

var checks := 0
var failures := 0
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
	await _test_load()
	Input.action_release(&"shoot")
	paused = false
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
	for drain_step in range(5):
		OS.delay_msec(100)
		await process_frame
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
	print("DESERT DUNES BALANCE LOAD checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _hazard_nodes(arena: Node) -> int:
	var count := 0
	for hazard: Node in arena.hazards.get_children():
		if not hazard.is_queued_for_deletion():
			count += 1
	return count


func _live_puddles(arena: Node) -> int:
	var count := 0
	for hazard: Node3D in arena.hazards.live_hazards():
		if (hazard.get("definition") as HazardDefinition).id == PUDDLE_ID:
			count += 1
	return count


func _spawn(arena: Node, definition: EnemyDefinition, index: int, health_multiplier: float) -> Node3D:
	# Deterministic golden-angle ring 12-28 m around the player.
	var hero: Vector3 = arena.player.global_position
	var angle := float(index) * 2.399963
	var distance := 12.0 + float(index % 17)
	return arena.director.spawn_definition(definition, {"xp_reward": 0, "health_multiplier": health_multiplier},
		hero + Vector3(cos(angle) * distance, 0.0, sin(angle) * distance))


func _top_up(arena: Node, filler: Array[EnemyDefinition], cursor: int, health_multiplier: float) -> int:
	var placed := 0
	var guard := 0
	while int(arena.director.live_enemy_count()) < CROWD and guard < 300:
		guard += 1
		var definition: EnemyDefinition = filler[(cursor + placed) % filler.size()]
		if _spawn(arena, definition, cursor + placed, health_multiplier) == null:
			break
		placed += 1
	return placed


static func _percentile(values: PackedFloat64Array, fraction: float) -> float:
	if values.is_empty():
		return 0.0
	var sorted := values.duplicate()
	sorted.sort()
	var index := clampi(int(floorf(fraction * float(sorted.size() - 1))), 0, sorted.size() - 1)
	return sorted[index]


static func _mean(values: PackedFloat64Array) -> float:
	if values.is_empty():
		return 0.0
	var total := 0.0
	for value in values:
		total += value
	return total / float(values.size())


func _test_load() -> void:
	begin("load")
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 6161)
	change_scene_to_node(arena)
	await frames(6)
	var director: Node = arena.director
	director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	# Keep the regular 600 s boss and the 900 s hunter out of the window.
	(arena.bosses.schedule as BossSchedule).next_event_time = 1200.0
	arena.elapsed_time = START_AT
	director.enemy_spawned.connect(func(enemy: Node3D) -> void: enemy.set("xp_reward_override", 0))
	await physics(2)
	var health: float = director.model.health_multiplier(START_AT)
	# Late-mix crowd: specialists and Jackals at their per-type caps first.
	var cursor := 0
	var specialists: Array[Node3D] = []
	for spec: Array in [[VULTURE, 2], [SCORPION, 3], [JACKAL, 6]]:
		var definition := load(String(spec[0])) as EnemyDefinition
		for index in range(int(spec[1])):
			var body := _spawn(arena, definition, cursor, health)
			cursor += 1
			if body != null:
				body.set("screen_check_override", 1)
				if definition.id != &"jackal":
					specialists.append(body)
	var filler: Array[EnemyDefinition] = [load(TANK) as EnemyDefinition, load(RUNNER) as EnemyDefinition,
		load(WALKER) as EnemyDefinition, load(RUNNER) as EnemyDefinition, load(WALKER) as EnemyDefinition]
	cursor += _top_up(arena, filler, cursor, health)
	check(int(director.live_enemy_count()) == CROWD, "the late-mix crowd holds %d actors (leaves 8 slots for a burst)" % CROWD)
	check(int(director.max_enemies) == 240, "the shared 240 ceiling is unchanged")
	var bloated := load(BLOATED) as EnemyDefinition
	gi._on_pad_activity(4)
	Input.action_press(&"shoot")
	var total := int(ceilf(SCENARIO_SECONDS * float(Engine.physics_ticks_per_second)))
	var burst_every := int(ceilf(BURST_INTERVAL * float(Engine.physics_ticks_per_second)))
	var wall := PackedFloat64Array()
	var physics_ms := PackedFloat64Array()
	var process_ms := PackedFloat64Array()
	var peaks := {"live": 0, "nodes": 0, "puddles": 0, "budget": 0, "jackal": 0}
	var live_min := 240
	var pending_burst: Array[Node3D] = []
	var burst_deaths := 0
	var burst_spawned := 0
	var bursts := 0
	var playing_samples := 0
	var created_before: int = arena.hazards.hazards_created
	var kills_before: int = arena.kill_count
	var wall_start := Time.get_ticks_usec()
	for step in range(total):
		arena.run_state.immunity_remaining = 1.0e6
		# Kill last step's burst genuinely (one puddle each), then maybe spawn
		# the next one into the slots the crowd leaves free.
		# A member the pistol already killed counts as well: every burst member
		# dies genuinely within one step (none can be cleaned up that fast).
		for body: Node3D in pending_burst:
			if is_instance_valid(body) and not bool(body.get("is_dead")):
				body.take_attributed_hit(float(body.get("health")) + 1.0, DamageSource.PROJECTILE)
			if not is_instance_valid(body) or bool(body.get("is_dead")):
				burst_deaths += 1
		pending_burst.clear()
		if step % burst_every == 0:
			var hero: Vector3 = arena.player.global_position
			var center := hero + Vector3(cos(float(bursts)), 0.0, sin(float(bursts))) * 5.0
			for index in range(BURST_SIZE):
				var angle := TAU * float(index) / float(BURST_SIZE)
				var body: Node3D = director.spawn_definition(bloated, {"xp_reward": 0, "health_multiplier": health},
					center + Vector3(cos(angle), 0.0, sin(angle)) * 1.1)
				if body != null:
					pending_burst.append(body)
					burst_spawned += 1
			bursts += 1
		if step % 60 == 0:
			for body: Node3D in specialists:
				if is_instance_valid(body) and not bool(body.get("is_dead")) and not bool(body.call("holds_attack_slot")):
					body.call("debug_ready_attack")
		var started := Time.get_ticks_usec()
		await physics_frame
		wall.append(float(Time.get_ticks_usec() - started))
		physics_ms.append(float(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0)
		process_ms.append(float(Performance.get_monitor(Performance.TIME_PROCESS)) * 1000.0)
		if int(arena.flow_state) == 0:
			playing_samples += 1
		var live := int(director.live_enemy_count())
		live_min = mini(live_min, live)
		peaks["live"] = maxi(int(peaks["live"]), live)
		peaks["nodes"] = maxi(int(peaks["nodes"]), _hazard_nodes(arena))
		peaks["puddles"] = maxi(int(peaks["puddles"]), _live_puddles(arena))
		peaks["budget"] = maxi(int(peaks["budget"]), director.attack_budget.active_count())
		peaks["jackal"] = maxi(int(peaks["jackal"]), get_nodes_in_group(&"charge_attackers").size())
		if step % 60 == 0:
			print("LOAD SAMPLE t=%.1f live=%d hazard_nodes=%d puddles=%d budget=%d jackal_charges=%d wall_usec=%d physics_ms=%.3f process_ms=%.3f"
				% [float(step) / float(Engine.physics_ticks_per_second), live, _hazard_nodes(arena), _live_puddles(arena),
				director.attack_budget.active_count(), get_nodes_in_group(&"charge_attackers").size(), int(wall[wall.size() - 1]),
				physics_ms[physics_ms.size() - 1], process_ms[process_ms.size() - 1]])
		if int(arena.flow_state) != 0:
			break
		cursor += _top_up(arena, filler, cursor, health)
	Input.action_release(&"shoot")
	var wall_total_ms := float(Time.get_ticks_usec() - wall_start) / 1000.0
	await frames(2)
	var puddles := int(arena.hazards.hazards_created) - created_before
	var kills := int(arena.kill_count) - kills_before
	print("LOAD SUMMARY steps=%d/%d bursts=%d burst_spawned=%d burst_deaths=%d puddles_created=%d kills=%d live_min=%d peaks=%s"
		% [wall.size(), total, bursts, burst_spawned, burst_deaths, puddles, kills, live_min, str(peaks)])
	print("LOAD WALL usec avg=%.0f p50=%.0f p95=%.0f max=%.0f total_ms=%.0f (wall clock; --fixed-fps decouples sim time)"
		% [_mean(wall), _percentile(wall, 0.5), _percentile(wall, 0.95), _percentile(wall, 1.0), wall_total_ms])
	print("LOAD ENGINE physics_ms avg=%.3f p95=%.3f max=%.3f process_ms avg=%.3f p95=%.3f max=%.3f (engine busy time, NOT CPU time)"
		% [_mean(physics_ms), _percentile(physics_ms, 0.95), _percentile(physics_ms, 1.0), _mean(process_ms),
		_percentile(process_ms, 0.95), _percentile(process_ms, 1.0)])
	print("LOAD LIMITS cpu_time=not_measured full_run_benchmark=no renderer=%s" % DisplayServer.get_name())
	check(wall.size() == total and playing_samples == total, "all %d planned steps were sampled in PLAYING (%d / %d)" % [total, wall.size(), playing_samples])
	check(int(peaks["live"]) <= 240, "live actors never above 240 (peak %d)" % int(peaks["live"]))
	check(live_min >= CROWD - 40, "the crowd stayed representative (min %d)" % live_min)
	check(int(peaks["nodes"]) <= 12, "HazardField nodes <= 12 (peak %d)" % int(peaks["nodes"]))
	check(int(peaks["puddles"]) <= 6 and int(peaks["puddles"]) > 0, "live puddles in 1..6 (peak %d)" % int(peaks["puddles"]))
	check(int(peaks["budget"]) <= 2 and int(peaks["jackal"]) <= 3, "specialist budget <= 2, Jackal group <= 3")
	check(bursts >= int(SCENARIO_SECONDS / BURST_INTERVAL), "every planned burst ran (%d)" % bursts)
	# Dying bodies keep their slot until freed, so a burst may be smaller than
	# 8 when the crowd is full; it is never forced in by removing anyone.
	check(burst_spawned > BURST_SIZE and burst_deaths == burst_spawned, "every spawned burst member died genuinely (%d / %d)" % [burst_deaths, burst_spawned])
	check(puddles >= burst_deaths and kills >= burst_deaths, "one puddle and one kill per genuine burst death (%d puddles, %d kills)" % [puddles, kills])
	check(wall.size() > 0 and physics_ms.size() == wall.size() and process_ms.size() == wall.size(), "frame-step samples recorded for every step")
