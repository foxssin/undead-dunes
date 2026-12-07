extends SceneTree

# ---------------------------------------------------------------------------
# GRAVEBOUND PURSUER - LOAD AND FIGHT MEASUREMENTS (real arena, real attacks).
#
#   stress    a CONSTANT 240 live enemies (the shipped hard cap, never raised:
#             the crowd is topped up every physics step against the boss
#             event's thinning) around the genuine hunter, which keeps
#             attacking for STRESS_SECONDS of active play: live <= 240 at every
#             step, max_enemies == 240, every attack kind bounded (pieces per
#             attack <= 24, HazardField nodes <= 12), nonzero attack counts,
#             hazard creations and crowd motion queries; timing is printed
#             (informative, machine dependent).
#   fights    THREE comparable measurements, one per character, each with a
#             fixed five-skill build (three ranks each), No Ultimate, the REAL
#             weapons and the REAL boss state machine against the genuine
#             900 HP hunter, driven by a simple scripted bot (real move/aim/
#             attack input; it steps out of marked pieces and keeps a weapon
#             range). The same bot and build also fight the actual stage-2
#             (600 s) Dune Abomination (288 HP) as the comparison baseline.
#             Printed per fight: TTK, phase-2 time, damage, hits, attack
#             counts, combos, exposures (marked pieces / body contacts the bot
#             stood in while ACTIVE; the player is immune during measurement
#             so the run continues; nothing is hidden).
#   honest    LIMITATIONS: a bot is not a player. It reacts instantly to
#             marked shapes, never panics, ignores the crowd (spawning off),
#             and the numbers are one deterministic seed per fight. They show
#             that the real fight resolves and how long it takes; they are not
#             a subjective balance guarantee.
#
# Run (from the project root, after a fresh import; --fixed-fps 60 makes the
# waits run faster than real time without changing the 60 Hz simulation):
#   <godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 \
#       --script res://tests/regression/gravebound_pursuer_load.gd
# Prints "STRESS ..." and "FIGHT ..." measurement lines, "SECTION <name>
# checks=N" and "GRAVEBOUND PURSUER LOAD checks=N failures=M sections=K/K";
# exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const STRESS_SECONDS := 20.0
const FIGHT_CAP_SECONDS := 180.0
const BASELINE_CAP_SECONDS := 90.0
const S_APPROACH := 1
# [character index, name, five skills, preferred distance to the boss centre]
const BUILDS := [
	[0, "gunslinger", [&"quickdraw", &"heavy_rounds", &"deadeye", &"long_barrel", &"steady_hand"], 7.0],
	[2, "scattergunner", [&"fast_pump", &"extra_pellets", &"stopping_power", &"tight_choke", &"shrapnel_charge"], 4.5],
	[1, "desert_reaper", [&"sharpened_edge", &"bleeding_edge", &"swift_cuts", &"long_reach", &"heavy_slash"], 3.1],
]
const SECTION_MINIMUMS := {"stress": 12, "fights": 18}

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
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	await _test_stress()
	await _test_fights()
	_release_moves()
	Input.action_release(&"shoot")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	# --fixed-fps accelerates simulation timers, but the audio mixer still
	# releases playback references on its real-time thread. Let that thread
	# drain before shutting down the engine (not a gameplay delay).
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
	print("GRAVEBOUND PURSUER LOAD checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func make_arena(character: int) -> Node:
	gp.end_debug_lease()
	gp.begin_debug_lease()
	paused = false
	_release_moves()
	Input.action_release(&"shoot")
	session.selected_character = character
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(character, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 5151)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn_event(arena: Node, hunter: bool) -> Node3D:
	# The genuine event through the director: the hunter at 900 s, or the
	# regular stage-2 Abomination at 600 s (the comparison baseline). The
	# warning runs on real frames.
	var schedule: BossSchedule = arena.bosses.schedule
	if hunter:
		schedule.next_event_time = 1200.0
		arena.elapsed_time = 899.95
	else:
		schedule.next_event_time = 600.0
		schedule.stage = 1
		arena.elapsed_time = 599.95
	for step in range(600):
		if arena.bosses.get_boss() != null:
			break
		await physics_frame
	return arena.bosses.get_boss()


# ------------------------------------------------------------------ input --

func _release_moves() -> void:
	for action: StringName in [&"move_left", &"move_right", &"move_forward", &"move_back"]:
		Input.action_release(action)


func _steer(direction: Vector2) -> void:
	# World X/Z -> the real move actions (input Y maps to world Z).
	_release_moves()
	if direction.length_squared() < 0.0001:
		return
	var unit := direction.normalized()
	if unit.x > 0.05:
		Input.action_press(&"move_right", unit.x)
	elif unit.x < -0.05:
		Input.action_press(&"move_left", -unit.x)
	if unit.y > 0.05:
		Input.action_press(&"move_back", unit.y)
	elif unit.y < -0.05:
		Input.action_press(&"move_forward", -unit.y)


func _danger(arena: Node, boss: Node3D, point: Vector3) -> float:
	var score := 0.0
	for hazard: Node3D in arena.hazards.live_hazards():
		if bool(hazard.call("contains_point", point)):
			score += 200.0 if bool(hazard.call("can_infect")) else 100.0
	if is_instance_valid(boss) and bool(boss.call("can_infect")):
		var flat := Vector2(point.x - boss.global_position.x, point.z - boss.global_position.z).length()
		if flat < 2.0:
			score += 150.0
	return score


func _bot_step(arena: Node, boss: Node3D, preferred: float) -> void:
	# One step of the scripted bot (see LIMITATIONS).
	var hero: Node3D = arena.player
	var speed: float = hero.call("get_walk_speed")
	var best_direction := Vector2.ZERO
	var best_score := INF
	for index in range(17):
		var direction := Vector2.ZERO if index == 16 else Vector2(cos(TAU * float(index) / 16.0), sin(TAU * float(index) / 16.0))
		var score := 0.0
		for look in [0.15, 0.35, 0.6]:
			var ahead := hero.global_position + Vector3(direction.x, 0.0, direction.y) * speed * float(look)
			score += _danger(arena, boss, ahead)
		var probe := hero.global_position + Vector3(direction.x, 0.0, direction.y) * speed * 0.3
		var flat := Vector2(probe.x - boss.global_position.x, probe.z - boss.global_position.z).length()
		score += absf(flat - preferred) * 3.0
		if score < best_score:
			best_score = score
			best_direction = direction
	_steer(best_direction)
	var toward := boss.global_position - hero.global_position
	toward.y = 0.0
	if toward.length_squared() > 0.0001:
		hero.set("stick_aim_direction", toward.normalized())


# ----------------------------------------------------------------- stress --

func _top_up(arena: Node, definition: EnemyDefinition, cursor: int) -> int:
	# Fill the live crowd back to the SHIPPED cap (spawn_definition refuses
	# anything above max_enemies). Deterministic ring positions.
	var hero: Vector3 = arena.player.global_position
	var placed := 0
	var guard := 0
	while arena.director.live_enemy_count() < int(arena.director.max_enemies) and guard < 300:
		guard += 1
		var index := cursor + placed
		var angle := float(index) * 2.399963
		var distance := 14.0 + float(index % 17)
		var enemy: Node3D = arena.director.spawn_definition(definition, {"xp_reward": 0},
			hero + Vector3(cos(angle) * distance, 0.0, sin(angle) * distance))
		if enemy == null:
			break
		placed += 1
	return placed


func _test_stress() -> void:
	begin("stress")
	var arena: Node = await make_arena(0)
	var boss: Node3D = await spawn_event(arena, true)
	check(boss != null and bool(arena.bosses.is_hunter_boss(boss)), "the genuine hunter is on the field")
	if boss == null:
		return
	var walker: EnemyDefinition = load(WALKER)
	var cap: int = arena.director.max_enemies
	check(cap == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES and cap == 240, "the shipped 240 cap, unchanged")
	var cursor := _top_up(arena, walker, 0)
	check(int(arena.director.live_enemy_count()) == 240, "240 live actors including the hunter")
	gi._on_pad_activity(4)
	boss.set("screen_check_override", 1)
	var steps := int(STRESS_SECONDS * float(Engine.physics_ticks_per_second))
	var over_cap := 0
	var hazard_peak := 0
	var low_count := 240
	var topped := 0
	var worst_usec := 0
	var total_usec := 0
	var created_before: int = arena.hazards.hazards_created
	Input.action_press(&"shoot")
	for step in range(steps):
		var started := Time.get_ticks_usec()
		await physics_frame
		var spent := Time.get_ticks_usec() - started
		worst_usec = maxi(worst_usec, spent)
		total_usec += spent
		if not is_instance_valid(boss) or bool(boss.get("is_dead")):
			break
		var live: int = arena.director.live_enemy_count()
		low_count = mini(low_count, live)
		if live > cap:
			over_cap += 1
		hazard_peak = maxi(hazard_peak, arena.hazards.get_child_count())
		var added := _top_up(arena, walker, cursor)
		cursor += added
		topped += added
		_bot_step(arena, boss, 7.0)
	Input.action_release(&"shoot")
	_release_moves()
	var queries := 0
	for enemy: Node in arena.enemies.get_children():
		queries += int(enemy.get("crowd_motion_queries"))
	var planned: Dictionary = boss.get("attacks_planned") if is_instance_valid(boss) else {}
	var attacks := 0
	for key: Variant in planned:
		attacks += int(planned[key])
	var budget: Dictionary = arena.director.terrain_budget.snapshot()
	print("STRESS seconds=%.1f live_min=%d over_cap_steps=%d topped_up=%d thinned=%d attacks=%d planned=%s pieces=%d max_pieces=%d hazard_nodes_peak=%d hazards_created=%d motion_queries=%d terrain=%s step_usec_avg=%d step_usec_peak=%d"
		% [STRESS_SECONDS, low_count, over_cap, topped, int(arena.director.enemies_thinned), attacks, str(planned),
		int(boss.get("pieces_requested")) if is_instance_valid(boss) else -1,
		int(boss.get("max_pieces_in_attack")) if is_instance_valid(boss) else -1, hazard_peak,
		int(arena.hazards.hazards_created) - created_before, queries, str(budget), roundi(float(total_usec) / float(maxi(steps, 1))), worst_usec])
	check(over_cap == 0 and int(arena.director.max_enemies) == 240, "never above the 240 cap")
	# Measured BEFORE each step's top-up: at most the event thinning (2) plus
	# this step's genuine kills are missing for one step.
	check(low_count >= 230, "the crowd stayed at (about) 240 live actors (min %d before the top-up)" % low_count)
	check(attacks >= 3, "the hunter kept attacking under load (%d attacks)" % attacks)
	check(int(boss.get("pieces_requested")) > 0 and int(arena.hazards.hazards_created) - created_before > 0, "nonzero hazard budget use")
	check(int(boss.get("max_pieces_in_attack")) <= PursuerTuning.MAX_LIVE_PIECES, "<= 24 pieces per attack")
	check(hazard_peak <= 12, "HazardField node cap held (peak %d)" % hazard_peak)
	check(queries > 0, "nonzero crowd motion queries (real moves)")
	check(int(arena.director.enemies_thinned) > 0 and topped > 0, "the event's bounded thinning ran and was refilled")
	check(bool(boss.is_inside_tree()) and not bool(boss.get("is_dead")), "the hunter is never thinned or capped away")
	check(int(arena.bosses.bosses_spawned) == 1, "one hunter, no summons")


# ----------------------------------------------------------------- fights --

func _fight(build: Array, hunter: bool) -> Dictionary:
	var character: int = build[0]
	var arena: Node = await make_arena(character)
	var ranks := 0
	for skill: StringName in build[2]:
		for rank in range(3):
			if bool(arena.player.apply_upgrade(skill)):
				ranks += 1
	var boss: Node3D = await spawn_event(arena, hunter)
	var result := {"character": build[1], "boss": "hunter" if hunter else "abomination_stage2", "ranks": ranks}
	if boss == null:
		result["error"] = "no boss"
		return result
	result["hp"] = float(boss.get("max_health"))
	var direct_before: int = arena.combat.direct_hits
	var cap := FIGHT_CAP_SECONDS if hunter else BASELINE_CAP_SECONDS
	var steps := int(cap * float(Engine.physics_ticks_per_second))
	var exposures := {}
	var body_contacts := 0
	var touching := false
	var elapsed := 0.0
	var phase2_at := -1.0
	var attackable_at := -1.0
	gi._on_pad_activity(4)
	Input.action_press(&"shoot")
	for step in range(steps):
		await physics_frame
		elapsed += 1.0 / float(Engine.physics_ticks_per_second)
		if not is_instance_valid(boss) or bool(boss.get("is_dead")):
			break
		if attackable_at < 0.0 and int(boss.get("state")) == S_APPROACH:
			attackable_at = elapsed
		if hunter and phase2_at < 0.0 and bool(boss.call("is_phase2")):
			phase2_at = elapsed
		var hero: Vector3 = arena.player.global_position
		for hazard: Node3D in arena.hazards.live_hazards():
			if bool(hazard.call("can_infect")) and bool(hazard.call("contains_point", hero)):
				exposures[hazard.get_instance_id()] = true
		var now := bool(boss.call("is_touching_player")) and bool(boss.call("can_infect"))
		if now and not touching:
			body_contacts += 1
		touching = now
		_bot_step(arena, boss, float(build[3]))
	Input.action_release(&"shoot")
	_release_moves()
	var killed := not is_instance_valid(boss) or bool(boss.get("is_dead"))
	result["killed"] = killed
	result["ttk_s"] = elapsed
	result["ttk_from_attackable_s"] = elapsed - attackable_at if attackable_at >= 0.0 else -1.0
	result["remaining_hp"] = 0.0 if killed else float(boss.get("health"))
	result["damage"] = float(result["hp"]) - float(result["remaining_hp"])
	result["direct_hits"] = int(arena.combat.direct_hits) - direct_before
	result["bleed_damage"] = float(boss.get("bleed_damage_taken")) if is_instance_valid(boss) else -1.0
	result["hazard_exposures"] = exposures.size()
	result["body_contacts"] = body_contacts
	if hunter and is_instance_valid(boss):
		result["phase2_at_s"] = phase2_at
		result["attacks"] = (boss.get("attacks_planned") as Dictionary).duplicate()
		result["combos"] = int(boss.get("combos_started"))
		result["pieces"] = int(boss.get("pieces_requested"))
		result["hunter_victories"] = int(arena.hunter_boss.victories)
	elif hunter:
		result["phase2_at_s"] = phase2_at
		result["hunter_victories"] = int(arena.hunter_boss.victories)
	return result


func _test_fights() -> void:
	begin("fights")
	var hunter_results: Array = []
	for build: Array in BUILDS:
		var measured: Dictionary = await _fight(build, true)
		print("FIGHT ", JSON.stringify(measured))
		hunter_results.append(measured)
		check(not measured.has("error"), "%s: the genuine hunter fight ran" % build[1])
		check(int(measured.get("ranks", 0)) == 15, "%s: all five three-rank skills were genuinely granted (%d ranks)" % [build[1], int(measured.get("ranks", 0))])
		check(is_equal_approx(float(measured.get("hp", 0.0)), 900.0), "%s: genuine 900 HP" % build[1])
		check(float(measured.get("damage", 0.0)) > 0.0 and int(measured.get("direct_hits", 0)) > 0,
			"%s: real weapon damage was dealt" % build[1])
		var planned: Dictionary = measured.get("attacks", {})
		check(not planned.is_empty() or bool(measured.get("killed", false)), "%s: the hunter performed real attacks" % build[1])
		check(not bool(measured.get("killed", false)) or int(measured.get("hunter_victories", 0)) == 1,
			"%s: a kill (if reached) went through the genuine victory path" % build[1])
		var baseline: Dictionary = await _fight(build, false)
		print("FIGHT ", JSON.stringify(baseline))
		check(is_equal_approx(float(baseline.get("hp", 0.0)), 288.0), "%s: the baseline is the real stage-2 Abomination (288 HP)" % build[1])
	var killed := 0
	for measured: Dictionary in hunter_results:
		if bool(measured.get("killed", false)):
			killed += 1
	print("FIGHT SUMMARY hunter_kills=%d/3 cap_s=%.0f (see LIMITATIONS: a scripted bot, one seed each)" % [killed, FIGHT_CAP_SECONDS])
	check(hunter_results.size() == 3, "three comparable measurements were produced")
	check(killed == 3, "all three legal builds defeat the actual hunter within the measured cap")
