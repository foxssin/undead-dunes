extends SceneTree

# ---------------------------------------------------------------------------
# DESERT DUNES BALANCE - REAL ARENA COMBINATIONS (Desert Dunes review).
# The composed scenes/run/arena.tscn with the real SpawnDirector, shared
# SpecialistAttackBudget, Jackal charge group, HazardField, BossDirector,
# TimedEventController, UltimateController and the Arena kill pipeline. All
# four persistence leases are taken BEFORE the first scene; every progress
# lease is a fresh in-memory debug profile; autoloads are fetched from /root.
# It measures combinations and pins functional contracts; it is NOT a balance
# verdict and tunes nothing. Every kill is a real take_attributed_hit death.
#
#   clocks    Endless / Survive 5 Min / Survive 15 Min arenas: the director
#             pacing scale actually wired, the Desert Dunes stage at the REAL
#             boundary (Survive 5 Min: half the authored time), the HUD
#             difficulty on the real clock, mode-owned timelines/bosses, and
#             the Survive 5 Min Runner ring on the REAL 90 s clock while the
#             director already runs the 165 s authored stage.
#   pairs     Tank + Burrowing Scorpion and Bloated + Carrion Vulture next to
#             a stationary, immune player on real physics: real attacks,
#             overlap measurements printed as PAIR lines (no verdict).
#   budget    3 Scorpions, 2 Vultures, 4 Jackals and 4 Bloated around the
#             player while the Survive 5 Min Runner ring forms: shared budget
#             <= 2 (Vulture <= 1, Scorpion <= 2), the separate Jackal group
#             <= 3, refusals prove saturation, slot release on a real death,
#             the ring resolves inside the 240 cap.
#   hazards   8 clustered Bloated deaths in one frame (puddle cap, node cap,
#             one puddle per genuine death, cleanup to zero); boss slam +
#             pulse markers (priority 1) against puddles in both orders; the
#             genuine Gravebound Pursuer Burial Ring (priority 2) against a
#             clustered burst; Gravity Core + a strong Gunslinger build
#             clustering Bloated (genuine deaths -> puddles, bounds hold).
#   matrix    real director spawning in the final authored stage for all
#             three characters x No Ultimate / slot 1 / slot 2 (Endless),
#             plus Survive 5 Min and Survive 15 Min rows: bounds asserted on
#             every step, MATRIX lines printed (deterministic seed per row).
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 \
#       --script res://tests/regression/desert_dunes_balance_gameplay.gd
# Prints CLOCK / PAIR / BUDGET / HAZARD / GRAVITY / MATRIX information lines,
# "SECTION <name> checks=N" and "DESERT DUNES BALANCE GAMEPLAY checks=N
# failures=M sections=K/K"; exits 1 on any failure or incomplete section. The
# runner must also treat engine ERROR / SCRIPT ERROR lines as failures.
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const JACKAL := "res://data/enemies/jackal.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const SCORPION := "res://data/enemies/burrowing_scorpion.tres"
const VULTURE := "res://data/enemies/carrion_vulture.tres"
const BOSS_SLAM := "res://data/hazards/boss_slam.tres"
const BOSS_PULSE := "res://data/hazards/boss_pulse.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const MODE_SURVIVAL_15 := 2
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const CHARACTER_NAMES := ["gunslinger", "desert_reaper", "scattergunner"]
const FLOW_PLAYING := 0
const PUDDLE_ID := &"infectious_puddle"
const JACKAL_GROUP := &"charge_attackers"
const HAZARD_NODE_CAP := 12
const S_APPROACH := 1
const S_WINDUP := 2
# Strong five-skill builds (the Gravebound Pursuer load suite's fight builds).
const BUILDS := {
	GUNSLINGER: [&"quickdraw", &"heavy_rounds", &"deadeye", &"long_barrel", &"steady_hand"],
	SCATTERGUNNER: [&"fast_pump", &"extra_pellets", &"stopping_power", &"tight_choke", &"shrapnel_charge"],
	REAPER: [&"sharpened_edge", &"bleeding_edge", &"swift_cuts", &"long_reach", &"heavy_slash"],
}
const MATRIX_SECONDS := 20.0
const SECTION_MINIMUMS := {"clocks": 43, "pairs": 13, "budget": 14, "hazards": 27, "matrix": 89}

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


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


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
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	await _test_clocks()
	await _test_pairs()
	await _test_budget()
	await _test_hazards()
	await _test_matrix()
	_release_inputs()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_map_id = &"desert_dunes"
	for key: Variant in saved_ultimates:
		session.selected_ultimates[key] = saved_ultimates[key]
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
	print("DESERT DUNES BALANCE GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _release_inputs() -> void:
	for action: StringName in [&"move_left", &"move_right", &"move_forward", &"move_back", &"shoot", &"ultimate"]:
		Input.action_release(action)


func fresh_profile() -> void:
	# A new, empty in-memory lease profile for the next arena (leases nest).
	gp.end_debug_lease()
	gp.begin_debug_lease()


func unlock_character_ultimates(character: int) -> void:
	# The REAL unlock data of the lease profile (boss victory / mastery level).
	var profile: ProfileData = gp.get_profile()
	for ultimate_id: StringName in Catalog.BY_CHARACTER[StringName(CHARACTER_NAMES[character])]:
		var character_id := Catalog.character_of(ultimate_id)
		if Catalog.unlock_rule(ultimate_id) == Catalog.UNLOCK_BOSS:
			# CHANGED CONTRACT (skill trees): the boss bridge is retired; an
			# explicit recorded grant fixture stands for an owned first option.
			profile.grant_unlock(Catalog.unlock_id(ultimate_id))
		else:
			profile.grant_unlock(Catalog.unlock_id(Catalog.for_character(character_id)[1]))


func make_arena(mode: int, character: int = GUNSLINGER, ultimate_id: StringName = &"", seed_value: int = 2727) -> Node:
	_release_inputs()
	paused = false
	session.selected_character = character
	session.selected_mode = mode
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(character, ultimate_id)
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, seed_value)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	# Measurement fixture: every enemy (fixture or director) is worth 0 XP so
	# no level-up modal can pause a measurement. Kills, drops, puddles and
	# every other reward path stay genuine. Test-only; production unchanged.
	(arena.director as Node).enemy_spawned.connect(func(enemy: Node3D) -> void: enemy.set("xp_reward_override", 0))
	await physics(2)
	return arena


func spawn_at(arena: Node, path: String, offset: Vector3, health_multiplier: float = 1.0) -> Node3D:
	var hero: Node3D = arena.player
	return arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": 0},
		hero.global_position + offset)


func kill(enemy: Node3D) -> void:
	if is_instance_valid(enemy) and not bool(enemy.get("is_dead")):
		enemy.take_attributed_hit(float(enemy.get("health")) + 1.0, DamageSource.PROJECTILE)


func live_hazards_of(arena: Node, id: StringName) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for hazard: Node3D in arena.hazards.live_hazards():
		if (hazard.get("definition") as HazardDefinition).id == id:
			result.append(hazard)
	return result


func priority_live(arena: Node, minimum: int) -> int:
	var count := 0
	for hazard: Node3D in arena.hazards.live_hazards():
		if (hazard.get("definition") as HazardDefinition).cap_priority >= minimum:
			count += 1
	return count


func hazard_nodes(arena: Node) -> int:
	var count := 0
	for hazard: Node in arena.hazards.get_children():
		if not hazard.is_queued_for_deletion():
			count += 1
	return count


func touching_sources(arena: Node) -> int:
	# Harmful things the contact poll WOULD judge right now (the player is
	# immune during measurements, so nothing is hidden and the run goes on).
	var hero: Node3D = arena.player
	var count := 0
	for enemy: Node in arena.enemies.get_children():
		if bool(enemy.get("is_dead")):
			continue
		if bool(enemy.call("can_infect")) and bool(enemy.call("is_touching_player")):
			count += 1
	if arena.hazards.find_touching(hero.global_position) != null:
		count += 1
	return count


func jackal_attackers() -> int:
	return get_nodes_in_group(JACKAL_GROUP).size()


func aim_at_nearest(arena: Node) -> void:
	var hero: Node3D = arena.player
	var best: Node3D = null
	var best_distance := INF
	for enemy: Node in arena.enemies.get_children():
		var body := enemy as Node3D
		if body == null or bool(body.get("is_dead")):
			continue
		var distance := hero.global_position.distance_squared_to(body.global_position)
		if distance < best_distance:
			best_distance = distance
			best = body
	if best == null:
		return
	var toward := best.global_position - hero.global_position
	toward.y = 0.0
	if toward.length_squared() > 0.0001:
		hero.set("stick_aim_direction", toward.normalized())


func activate_ultimate(arena: Node) -> bool:
	# Fill the ONE charge (model API, as in the Ultimates suites) and press
	# the REAL action inside a physics step.
	var controller: Node = arena.ultimates
	controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
	var before: int = controller.activations
	await physics_frame
	Input.action_press(&"ultimate")
	await physics_frame
	Input.action_release(&"ultimate")
	await physics(2)
	return int(controller.activations) == before + 1


func step_paused(arena: Node, count: int, delta: float = 0.1) -> void:
	# Real Arena.advance_frame steps while the tree is paused (the convention
	# of the Survival15 / boss suites): director, timeline and bosses advance;
	# enemy physics does not.
	for index in range(count):
		arena.run_state.immunity_remaining = 1.0e6
		arena.advance_frame(delta)


# ----------------------------------------------------------------- clocks --

func _test_clocks() -> void:
	begin("clocks")
	var scales := [1.0, 2.0, 1.0]
	var names := ["endless", "survival5", "survival15"]
	for mode: int in [MODE_ENDLESS, MODE_SURVIVAL, MODE_SURVIVAL_15]:
		fresh_profile()
		var arena: Node = await make_arena(mode)
		var director: Node = arena.director
		var scale: float = scales[mode]
		check(is_equal_approx(director.model.pacing_scale, scale) and is_equal_approx(arena.mode_policy.director_pacing_scale, scale),
			"%s: the arena wired pacing scale %.1f into its director" % [names[mode], scale])
		check((arena.timed_events == null) == (mode == MODE_ENDLESS), "%s: a timeline exists only in the timed modes" % names[mode])
		paused = true
		for authored: float in [120.0, 165.0, 240.0]:
			var real_boundary := authored / scale
			arena.elapsed_time = real_boundary - 0.15
			step_paused(arena, 1)
			var before: EnemySpawnStage = director.model.map.get_stage(director.get_pacing_time())
			check(before != null and before.start_time < authored,
				"%s: %.2f real s still runs the earlier stage" % [names[mode], float(arena.elapsed_time)])
			step_paused(arena, 1)
			var after: EnemySpawnStage = director.model.map.get_stage(director.get_pacing_time())
			check(after != null and is_equal_approx(after.start_time, authored) and is_equal_approx(director.get_pacing_time(), float(arena.elapsed_time) * scale),
				"%s: the %.0f s authored stage starts at %.2f REAL s" % [names[mode], authored, float(arena.elapsed_time)])
			check(director.get_difficulty_level() == 1 + floori(float(arena.elapsed_time) / 30.0),
				"%s: HUD difficulty follows the REAL clock at %.1f s" % [names[mode], float(arena.elapsed_time)])
		print("CLOCK mode=%s real=%.2f pacing=%.2f stage=%.0f difficulty=%d health=%.3f elite=%.3f"
			% [names[mode], float(arena.elapsed_time), director.get_pacing_time(),
			director.model.map.get_stage(director.get_pacing_time()).start_time, director.get_difficulty_level(),
			director.model.health_multiplier(float(arena.elapsed_time)), director.model.elite_chance(float(arena.elapsed_time))])
		check(int(arena.flow_state) == FLOW_PLAYING, "%s: still PLAYING after the clock steps" % names[mode])
		paused = false
	# Mode ownership of the timeline and the bosses (unchanged by this review).
	fresh_profile()
	var fifteen: Node = await make_arena(MODE_SURVIVAL_15)
	check(bool(fifteen.bosses.schedule.plan_mode) and fifteen.mode_policy.hunter_finale, "Survive 15 Min: authored midboss plan + Pursuer finale")
	check(fifteen.timed_events.model != null, "Survive 15 Min: its own list timeline")
	fresh_profile()
	var endless: Node = await make_arena(MODE_ENDLESS)
	check(not bool(endless.bosses.schedule.plan_mode) and endless.mode_policy.hunter_event and not endless.mode_policy.timed_events,
		"Endless: scheduled slots + hunter, no authored timeline")
	# The Survive 5 Min Runner ring runs on the REAL clock (90 s) while the
	# director already spawns the 165 s authored stage (pacing 180 s).
	fresh_profile()
	var five: Node = await make_arena(MODE_SURVIVAL)
	var timeline: Node = five.timed_events
	paused = true
	five.elapsed_time = 89.8
	step_paused(five, 1)
	var early: Dictionary = timeline.snapshot()
	check(int(early.get("ring_spawned", 0)) == 0 and int(early.get("ring_skipped", 0)) == 0, "Survive 5 Min: no ring before 90 REAL s")
	step_paused(five, 45)
	var snap: Dictionary = timeline.snapshot()
	var stage: EnemySpawnStage = (five.director as Node).model.map.get_stage((five.director as Node).get_pacing_time())
	print("CLOCK survival5 ring_real=90 director_stage=%.0f ring_spawned=%d ring_skipped=%d live=%d"
		% [stage.start_time, int(snap.get("ring_spawned", 0)), int(snap.get("ring_skipped", 0)), int(five.director.live_enemy_count())])
	check(int(snap.get("ring_spawned", 0)) + int(snap.get("ring_skipped", 0)) == 18 and int(snap.get("ring_spawned", 0)) > 0,
		"Survive 5 Min: the 18-Runner ring resolved after 90 REAL s")
	check(is_equal_approx(stage.start_time, 165.0), "Survive 5 Min: the ring meets the 165 s authored stage (Bloated + Vulture)")
	check(int(five.director.live_enemy_count()) <= 240 and five.director.reserved_slots(&"timed_ring") == 0,
		"Survive 5 Min: inside the 240 cap and the ring's reservation is released")
	paused = false


# ------------------------------------------------------------------ pairs --

func _pair_run(arena: Node, specialists: Array[Node3D], seconds: float, kill_at: float, kill_list: Array[Node3D]) -> Dictionary:
	# Stationary immune player; specialists forced on-screen and re-armed
	# (debug_ready_attack keeps every fairness gate). Returns measurements.
	var budget: SpecialistAttackBudget = arena.director.attack_budget
	var total := steps(seconds)
	var contact_frames := 0
	var multi_frames := 0
	var budget_peak := 0
	var vulture_peak := 0
	var puddle_under := 0
	var killed := false
	for step in range(total):
		arena.run_state.immunity_remaining = 1.0e6
		if step % 45 == 0:
			for body: Node3D in specialists:
				if is_instance_valid(body) and not bool(body.get("is_dead")) and not bool(body.call("holds_attack_slot")):
					body.call("debug_ready_attack")
		if not killed and float(step) / float(Engine.physics_ticks_per_second) >= kill_at:
			killed = true
			for body: Node3D in kill_list:
				kill(body)
		await physics_frame
		var sources := touching_sources(arena)
		if sources > 0:
			contact_frames += 1
		if sources > 1:
			multi_frames += 1
		budget_peak = maxi(budget_peak, budget.active_count())
		vulture_peak = maxi(vulture_peak, budget.count_kind(&"carrion_vulture"))
		var hero: Node3D = arena.player
		if arena.hazards.find_touching(hero.global_position) != null:
			puddle_under += 1
	var attacks := 0
	var strikes := 0
	for body: Node3D in specialists:
		if is_instance_valid(body):
			attacks += int(body.get("attacks_started"))
			strikes += int(body.get("strikes"))
	return {"frames": total, "contact_frames": contact_frames, "multi_source_frames": multi_frames,
		"budget_peak": budget_peak, "vulture_peak": vulture_peak, "puddle_under_frames": puddle_under,
		"specialist_attacks": attacks, "specialist_strikes": strikes, "flow": int(arena.flow_state)}


func _test_pairs() -> void:
	begin("pairs")
	# Tank + Scorpion (authored together at 120 s).
	fresh_profile()
	var arena: Node = await make_arena(MODE_ENDLESS)
	arena.elapsed_time = 125.0
	var tank: Node3D = spawn_at(arena, TANK, Vector3(-4.0, 0.0, 1.5))
	var scorpion: Node3D = spawn_at(arena, SCORPION, Vector3(5.0, 0.0, -1.0))
	check(tank != null and scorpion != null, "fixture: one Tank and one Scorpion near the player")
	if scorpion != null:
		scorpion.set("screen_check_override", 1)
	var no_kills: Array[Node3D] = []
	var first_specialists: Array[Node3D] = [scorpion]
	var first: Dictionary = await _pair_run(arena, first_specialists, 15.0, INF, no_kills)
	first["pair"] = "tank+scorpion"
	print("PAIR ", JSON.stringify(first))
	check(int(first["specialist_attacks"]) >= 1, "the Scorpion committed real attacks next to the Tank")
	check(int(first["budget_peak"]) <= 2, "the shared budget stayed <= 2")
	check(is_instance_valid(tank) and not bool(tank.get("is_dead")), "the Tank was never removed by the budget or cap paths")
	check(int(first["flow"]) == FLOW_PLAYING, "the run stayed PLAYING")
	# Bloated + Vulture (authored together at 165 s): a real death puddle at
	# the player's side while the Vulture dives.
	fresh_profile()
	var second: Node = await make_arena(MODE_ENDLESS)
	second.elapsed_time = 170.0
	var bloated: Node3D = spawn_at(second, BLOATED, Vector3(1.2, 0.0, 0.6))
	var vulture: Node3D = spawn_at(second, VULTURE, Vector3(-6.0, 0.0, 2.0))
	check(bloated != null and vulture != null, "fixture: one Bloated and one Vulture near the player")
	if vulture != null:
		vulture.set("screen_check_override", 1)
	var created_before: int = second.hazards.hazards_created
	var kills_before: int = second.kill_count
	var victims: Array[Node3D] = [bloated]
	var second_specialists: Array[Node3D] = [vulture]
	var measured: Dictionary = await _pair_run(second, second_specialists, 12.0, 1.0, victims)
	measured["pair"] = "bloated+vulture"
	print("PAIR ", JSON.stringify(measured))
	check(int(second.hazards.hazards_created) - created_before == 1 and int(second.kill_count) - kills_before == 1,
		"exactly one puddle for exactly one genuine Bloated death")
	check(int(measured["specialist_attacks"]) >= 1, "the Vulture committed real dives around the puddle")
	check(int(measured["vulture_peak"]) <= 1, "at most one Vulture dive at a time")
	check(int(measured["puddle_under_frames"]) > 0, "the puddle covered the player's spot (overlap was exercised)")
	check(int(measured["budget_peak"]) <= 2 and int(measured["flow"]) == FLOW_PLAYING, "budget bounded, run PLAYING")
	check(hazard_nodes(second) <= HAZARD_NODE_CAP, "HazardField node cap held")
	check(live_hazards_of(second, PUDDLE_ID).is_empty(), "the 7.2 s puddle has expired by the end (hazard cleanup)")


# ----------------------------------------------------------------- budget --

func _test_budget() -> void:
	begin("budget")
	fresh_profile()
	var arena: Node = await make_arena(MODE_SURVIVAL)
	var budget: SpecialistAttackBudget = arena.director.attack_budget
	arena.elapsed_time = 88.0
	var specialists: Array[Node3D] = []
	var jackals: Array[Node3D] = []
	var bloated: Array[Node3D] = []
	for index in range(3):
		specialists.append(spawn_at(arena, SCORPION, Vector3(cos(TAU * index / 3.0), 0.0, sin(TAU * index / 3.0)) * 5.0))
	for index in range(2):
		specialists.append(spawn_at(arena, VULTURE, Vector3(-7.0 + 14.0 * index, 0.0, 3.0)))
	for index in range(4):
		jackals.append(spawn_at(arena, JACKAL, Vector3(cos(TAU * index / 4.0 + 0.4), 0.0, sin(TAU * index / 4.0 + 0.4)) * 6.0))
	for index in range(4):
		bloated.append(spawn_at(arena, BLOATED, Vector3(cos(TAU * index / 4.0), 0.0, sin(TAU * index / 4.0)) * 2.5))
	var spawned := 0
	for body: Node3D in specialists + jackals + bloated:
		if body != null:
			spawned += 1
			body.set("screen_check_override", 1)
	check(spawned == 13, "fixture: 3 Scorpions, 2 Vultures, 4 Jackals, 4 Bloated (%d)" % spawned)
	var refused_before := budget.refused
	var created_before: int = arena.hazards.hazards_created
	var peak := {"budget": 0, "vulture": 0, "scorpion": 0, "jackal": 0, "combined": 0, "live": 0, "nodes": 0, "contacts": 0}
	var killed_bloated := false
	var released_ok := true
	var release_checked := false
	for step in range(steps(10.0)):
		arena.run_state.immunity_remaining = 1.0e6
		if step % 30 == 0:
			for body: Node3D in specialists:
				if is_instance_valid(body) and not bool(body.get("is_dead")) and not bool(body.call("holds_attack_slot")):
					body.call("debug_ready_attack")
		if not killed_bloated and step == steps(2.0):
			killed_bloated = true
			for body: Node3D in bloated:
				kill(body)
		if not release_checked and step > steps(4.0):
			# Wait for a damageable committed phase: buried/airborne bodies
			# correctly reject hits. Then test a real death and immediate release.
			for body: Node3D in specialists:
				if is_instance_valid(body) and not bool(body.get("is_dead")) and bool(body.call("holds_attack_slot")) and bool(body.call("can_take_damage")):
					var held := budget.active_count()
					kill(body)
					released_ok = not budget.holds(body) and budget.active_count() == held - 1
					release_checked = true
					break
		await physics_frame
		var active := budget.active_count()
		peak["budget"] = maxi(int(peak["budget"]), active)
		peak["vulture"] = maxi(int(peak["vulture"]), budget.count_kind(&"carrion_vulture"))
		peak["scorpion"] = maxi(int(peak["scorpion"]), budget.count_kind(&"burrowing_scorpion"))
		peak["jackal"] = maxi(int(peak["jackal"]), jackal_attackers())
		peak["combined"] = maxi(int(peak["combined"]), active + jackal_attackers())
		peak["live"] = maxi(int(peak["live"]), int(arena.director.live_enemy_count()))
		peak["nodes"] = maxi(int(peak["nodes"]), hazard_nodes(arena))
		peak["contacts"] = maxi(int(peak["contacts"]), touching_sources(arena))
	var charges := 0
	for body: Node3D in jackals:
		if is_instance_valid(body):
			charges += int(body.get("charges_started"))
	var snap: Dictionary = arena.timed_events.snapshot()
	print("BUDGET peaks=%s refused=%d granted=%d jackal_charges=%d puddles=%d ring_spawned=%d ring_skipped=%d"
		% [str(peak), budget.refused - refused_before, budget.granted, charges, int(arena.hazards.hazards_created) - created_before,
		int(snap.get("ring_spawned", 0)), int(snap.get("ring_skipped", 0))])
	check(int(peak["budget"]) <= 2, "shared specialist budget <= 2 at every step (peak %d)" % int(peak["budget"]))
	check(int(peak["budget"]) == 2, "the budget was actually saturated")
	check(budget.refused - refused_before > 0, "refusals prove the bound was exercised (%d)" % (budget.refused - refused_before))
	check(int(peak["vulture"]) <= 1, "at most one Vulture dive at a time")
	check(int(peak["scorpion"]) <= 2, "at most two Scorpion ambushes at a time")
	check(int(peak["jackal"]) <= 3, "the separate Jackal charge group <= 3")
	check(charges > 0, "Jackals charged during the specialist attacks (%d)" % charges)
	check(int(arena.hazards.hazards_created) - created_before == 4, "four genuine Bloated deaths -> four puddles")
	check(release_checked and released_ok, "a slot holder's real death released its slot immediately")
	check(int(snap.get("ring_spawned", 0)) + int(snap.get("ring_skipped", 0)) == 18, "the Runner ring resolved inside the combination")
	check(int(peak["live"]) <= 240 and int(arena.director.max_enemies) == 240, "never above the shared 240 cap")
	check(int(peak["nodes"]) <= HAZARD_NODE_CAP, "HazardField node cap held")
	check(int(arena.flow_state) == FLOW_PLAYING, "the run stayed PLAYING")
	check(int(peak["combined"]) <= 5, "combined committed specialists + Jackal charges <= 5 (independent limits)")


# ---------------------------------------------------------------- hazards --

func _cluster(arena: Node, center: Vector3, count: int) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for index in range(count):
		var angle := TAU * float(index) / float(count)
		var body := spawn_at(arena, BLOATED, center + Vector3(cos(angle), 0.0, sin(angle)) * 1.1)
		if body != null:
			result.append(body)
	return result


func _test_hazards() -> void:
	begin("hazards")
	# 1. Eight clustered Bloated deaths in ONE frame.
	fresh_profile()
	var arena: Node = await make_arena(MODE_ENDLESS)
	var cluster := _cluster(arena, Vector3(4.0, 0.0, 0.0), 8)
	await physics(2)
	check(cluster.size() == 8, "fixture: 8 Bloated (the max_alive) in a 1.1 m cluster")
	var created: int = arena.hazards.hazards_created
	var evicted: int = arena.hazards.hazards_evicted
	var kills: int = arena.kill_count
	for body: Node3D in cluster:
		kill(body)
	await frames(2)
	var live_puddles := live_hazards_of(arena, PUDDLE_ID).size()
	print("HAZARD cluster created=%d live_puddles=%d evicted=%d nodes=%d kills=%d" % [int(arena.hazards.hazards_created) - created,
		live_puddles, int(arena.hazards.hazards_evicted) - evicted, hazard_nodes(arena), int(arena.kill_count) - kills])
	check(int(arena.kill_count) - kills == 8, "eight genuine kills")
	check(int(arena.hazards.hazards_created) - created == 8, "one puddle per genuine death (8)")
	check(live_puddles == 6, "the per-kind cap keeps 6 live puddles")
	check(int(arena.hazards.hazards_evicted) - evicted == 2, "the 2 oldest were evicted (fade, never infect)")
	check(hazard_nodes(arena) <= HAZARD_NODE_CAP, "node cap held")
	await physics(steps(7.8))
	check(arena.hazards.live_hazards().is_empty() and hazard_nodes(arena) == 0, "hazard cleanup: every puddle expired and was freed")
	check(int(arena.kill_count) - kills == 8, "expiry/eviction never changes the kill tally")
	# 2. Boss markers (priority 1) versus puddles, both orders.
	for markers_first: bool in [true, false]:
		fresh_profile()
		var field_arena: Node = await make_arena(MODE_ENDLESS)
		var hero: Vector3 = field_arena.player.global_position
		var slam := load(BOSS_SLAM) as HazardDefinition
		var pulse := load(BOSS_PULSE) as HazardDefinition
		var burst := _cluster(field_arena, Vector3(-3.0, 0.0, 2.0), 8)
		await physics(2)
		if not markers_first:
			for body: Node3D in burst:
				kill(body)
			await frames(2)
		# Fixture: the slam's own request set (1 slam + 6 pulses) sent through
		# the REAL HazardField, as dune_abomination.gd does on a Plague Slam.
		field_arena.hazards.request_hazard(slam, hero + Vector3(0.0, 0.0, 3.0), 991)
		for index in range(6):
			var angle := TAU * float(index) / 6.0
			field_arena.hazards.request_hazard(pulse, hero + Vector3(cos(angle), 0.0, sin(angle)) * 4.5, 991)
		await frames(2)
		if markers_first:
			for body: Node3D in burst:
				kill(body)
			await frames(2)
		var order := "markers_first" if markers_first else "puddles_first"
		print("HAZARD priority1 order=%s boss_markers=%d puddles=%d nodes=%d removed_at_cap=%d" % [order, priority_live(field_arena, 1),
			live_hazards_of(field_arena, PUDDLE_ID).size(), hazard_nodes(field_arena), int(field_arena.hazards.hazards_removed_at_node_cap)])
		check(priority_live(field_arena, 1) == 7, "%s: all 7 slam/pulse markers survive the puddle burst" % order)
		check(hazard_nodes(field_arena) <= HAZARD_NODE_CAP, "%s: node cap held" % order)
		check(int(field_arena.hazards.hazards_removed_at_node_cap) > 0, "%s: the node cap was really reached" % order)
		check(live_hazards_of(field_arena, PUDDLE_ID).size() <= 5, "%s: puddles are the ones that yield" % order)
	# 3. The genuine Gravebound Pursuer Burial Ring (priority 2) + a burst.
	fresh_profile()
	var hunt: Node = await make_arena(MODE_ENDLESS)
	var boss: Node3D = await _hunter(hunt)
	check(boss != null, "fixture: the genuine Endless hunter at 900 s")
	if boss != null:
		var hero_node: Node3D = hunt.player
		var toward := hero_node.global_position - boss.global_position
		toward.y = 0.0
		if toward.length_squared() < 0.01:
			toward = Vector3(0.0, 0.0, 1.0)
		hero_node.global_position = boss.global_position + toward.normalized() * 6.0
		boss.set("screen_check_override", 1)
		boss.set("cooldown_remaining", 0.0)
		boss.set("debug_next_pattern", &"pursuer_ring")
		var windup := false
		for wait in range(240):
			if int(boss.get("state")) == S_WINDUP:
				windup = true
				break
			await physics_frame
		await frames(2)
		var ring_before := live_hazards_of(hunt, &"pursuer_ring").size()
		check(windup and ring_before == 6, "the real Burial Ring is telegraphed with 6 pieces (%d)" % ring_before)
		# Offset from the player (spawn_at adds the player's position).
		var burst2 := _cluster(hunt, Vector3(1.5, 0.0, 1.5), 8)
		for body: Node3D in burst2:
			kill(body)
		await frames(2)
		var ring_after := live_hazards_of(hunt, &"pursuer_ring").size()
		print("HAZARD priority2 ring_before=%d ring_after=%d puddles=%d nodes=%d" % [ring_before, ring_after,
			live_hazards_of(hunt, PUDDLE_ID).size(), hazard_nodes(hunt)])
		check(ring_after == ring_before, "a clustered Bloated burst never deletes a telegraphed ring piece")
		check(hazard_nodes(hunt) <= HAZARD_NODE_CAP and live_hazards_of(hunt, PUDDLE_ID).size() <= 6, "node and puddle caps held")
		check(burst2.size() == 8, "fixture: 8 Bloated burst during the ring")
	# 4. Gravity Core + a strong Gunslinger build clustering Bloated.
	fresh_profile()
	unlock_character_ultimates(GUNSLINGER)
	var core: Node = await make_arena(MODE_ENDLESS, GUNSLINGER, &"gravity_core")
	check(core.ultimate_loadout == &"gravity_core", "Gravity Core is equipped through the real loadout")
	var ranks := 0
	for skill: StringName in BUILDS[GUNSLINGER]:
		for rank in range(3):
			if bool(core.player.apply_upgrade(skill)):
				ranks += 1
	check(ranks == 15, "strong build: five skills x three ranks (%d)" % ranks)
	gi._on_pad_activity(4)
	core.player.set("stick_aim_direction", Vector3.RIGHT)
	var targets: Array[Node3D] = []
	for index in range(8):
		targets.append(spawn_at(core, BLOATED, Vector3(5.0 + float(index % 3), 0.0, -3.0 + float(index))))
	for index in range(12):
		spawn_at(core, WALKER, Vector3(6.0 + float(index % 4), 0.0, -4.0 + float(index) * 0.7))
	await physics(3)
	var core_created: int = core.hazards.hazards_created
	var core_kills: int = core.kill_count
	check(await activate_ultimate(core), "Gravity Core activates through the real action")
	Input.action_press(&"shoot")
	var node_peak := 0
	var puddle_peak := 0
	for step in range(steps(8.0)):
		core.run_state.immunity_remaining = 1.0e6
		core.player.set("stick_aim_direction", Vector3.RIGHT)
		await physics_frame
		node_peak = maxi(node_peak, hazard_nodes(core))
		puddle_peak = maxi(puddle_peak, live_hazards_of(core, PUDDLE_ID).size())
	Input.action_release(&"shoot")
	var dead_bloated := 0
	for body: Node3D in targets:
		if not is_instance_valid(body) or bool(body.get("is_dead")):
			dead_bloated += 1
	var puddles := int(core.hazards.hazards_created) - core_created
	print("GRAVITY bloated_dead=%d/8 kills=%d puddles=%d puddle_peak=%d node_peak=%d activations=%d"
		% [dead_bloated, int(core.kill_count) - core_kills, puddles, puddle_peak, node_peak, int(core.ultimates.activations)])
	check(dead_bloated > 0 and puddles == dead_bloated, "every genuine Bloated death (%d) left exactly one puddle (%d)" % [dead_bloated, puddles])
	check(puddle_peak <= 6 and node_peak <= HAZARD_NODE_CAP, "clustered deaths stay within the puddle/node caps")
	check(int(core.flow_state) == FLOW_PLAYING, "the run stayed PLAYING")


func _hunter(arena: Node) -> Node3D:
	# The genuine Endless hunter event (the Gravebound Pursuer suites' path):
	# the 600 s boss is over, next regular slot 1200, the pure clock at 899.95.
	var schedule: BossSchedule = arena.bosses.schedule
	schedule.next_event_time = 1200.0
	paused = true
	arena.elapsed_time = 899.95
	arena.run_state.immunity_remaining = 1.0e6
	arena.advance_frame(0.1)
	if not bool(arena.bosses.is_hunter_event_active()):
		paused = false
		return null
	arena.bosses.advance(10.0, arena.elapsed_time)
	await frames(2)
	paused = false
	var boss: Node3D = arena.bosses.get_boss()
	for wait in range(400):
		if boss == null or not is_instance_valid(boss) or int(boss.get("state")) == S_APPROACH:
			break
		await physics_frame
	return boss


# ----------------------------------------------------------------- matrix --

func _matrix_row(mode: int, character: int, ultimate_id: StringName, start_at: float) -> Dictionary:
	fresh_profile()
	unlock_character_ultimates(character)
	var arena: Node = await make_arena(mode, character, ultimate_id, 3100 + character * 10 + mode)
	var row := {"mode": mode, "character": CHARACTER_NAMES[character], "ultimate": String(ultimate_id) if ultimate_id != &"" else "none",
		"equipped": String(arena.ultimate_loadout)}
	var ranks := 0
	for skill: StringName in BUILDS[character]:
		for rank in range(3):
			if bool(arena.player.apply_upgrade(skill)):
				ranks += 1
	row["ranks"] = ranks
	if mode == MODE_ENDLESS:
		# Keep the first regular boss (300 s) out of the 20 s window.
		(arena.bosses.schedule as BossSchedule).next_event_time = maxf(300.0, start_at + MATRIX_SECONDS + 30.0)
	arena.elapsed_time = start_at
	var director: Node = arena.director
	var budget: SpecialistAttackBudget = director.attack_budget
	var spawned_before: int = director.spawned_count
	var kills_before: int = arena.kill_count
	var created_before: int = arena.hazards.hazards_created
	director.spawning_enabled = true
	gi._on_pad_activity(4)
	Input.action_press(&"shoot")
	var peaks := {"live": 0, "nodes": 0, "budget": 0, "vulture": 0, "jackal": 0, "contacts": 0}
	var activated := false
	var tried := false
	var playing := true
	var total := steps(MATRIX_SECONDS)
	for step in range(total):
		arena.run_state.immunity_remaining = 1.0e6
		aim_at_nearest(arena)
		if not tried and step >= steps(3.0):
			tried = true
			Input.action_release(&"shoot")
			activated = await activate_ultimate(arena)
			Input.action_press(&"shoot")
		await physics_frame
		if int(arena.flow_state) != FLOW_PLAYING:
			playing = false
			break
		peaks["live"] = maxi(int(peaks["live"]), director.live_enemy_count())
		peaks["nodes"] = maxi(int(peaks["nodes"]), hazard_nodes(arena))
		peaks["budget"] = maxi(int(peaks["budget"]), budget.active_count())
		peaks["vulture"] = maxi(int(peaks["vulture"]), budget.count_kind(&"carrion_vulture"))
		peaks["jackal"] = maxi(int(peaks["jackal"]), jackal_attackers())
		peaks["contacts"] = maxi(int(peaks["contacts"]), touching_sources(arena))
	Input.action_release(&"shoot")
	director.spawning_enabled = false
	row["playing"] = playing
	row["activated"] = activated
	row["peaks"] = peaks
	row["spawned"] = director.spawned_count - spawned_before
	row["kills"] = int(arena.kill_count) - kills_before
	row["puddles"] = int(arena.hazards.hazards_created) - created_before
	row["spawned_by_id"] = director.model.spawned_by_id.duplicate()
	row["pacing_s"] = director.get_pacing_time()
	row["active_s"] = float(arena.elapsed_time)
	row["stage"] = director.model.map.get_stage(director.get_pacing_time()).start_time
	return row


func _test_matrix() -> void:
	begin("matrix")
	var rows: Array = []
	for character: int in [GUNSLINGER, REAPER, SCATTERGUNNER]:
		var options: Array[StringName] = [&""]
		for ultimate_id: StringName in Catalog.BY_CHARACTER[StringName(CHARACTER_NAMES[character])]:
			options.append(ultimate_id)
		for ultimate_id: StringName in options:
			rows.append([MODE_ENDLESS, character, ultimate_id, 240.0])
	# The timed modes in their final authored stage (S5: 120 real s = 240 paced).
	rows.append([MODE_SURVIVAL, GUNSLINGER, &"", 120.0])
	rows.append([MODE_SURVIVAL_15, SCATTERGUNNER, &"", 240.0])
	for spec: Array in rows:
		var row: Dictionary = await _matrix_row(int(spec[0]), int(spec[1]), StringName(spec[2]), float(spec[3]))
		print("MATRIX ", JSON.stringify(row))
		var label := "%s/%s/mode%d" % [row["character"], row["ultimate"], int(row["mode"])]
		var peaks: Dictionary = row["peaks"]
		check(bool(row["playing"]), "%s: the 20 s window stayed PLAYING" % label)
		var duration := float(row["active_s"]) - float(spec[3])
		check(duration >= MATRIX_SECONDS - 0.02 and duration <= MATRIX_SECONDS + 0.5, "%s: measured window advanced twenty active seconds (%.3f)" % [label, duration])
		check(int(row["ranks"]) == 15, "%s: the strong build was granted (%d ranks)" % [label, int(row["ranks"])])
		check(is_equal_approx(float(row["stage"]), 240.0), "%s: the window ran the final authored stage" % label)
		check(int(peaks["live"]) <= 240 and int(peaks["nodes"]) <= HAZARD_NODE_CAP, "%s: live <= 240 and hazard nodes <= 12" % label)
		check(int(peaks["budget"]) <= 2 and int(peaks["vulture"]) <= 1 and int(peaks["jackal"]) <= 3,
			"%s: specialist budget / Vulture / Jackal bounds" % label)
		check(int(row["spawned"]) > 0 and int(row["kills"]) > 0, "%s: real arrivals and genuine kills (%d / %d)" % [label, int(row["spawned"]), int(row["kills"])])
		if String(row["ultimate"]) == "none":
			check(not bool(row["activated"]) and String(row["equipped"]) == "", "%s: No Ultimate stays NONE" % label)
		else:
			check(bool(row["activated"]) and String(row["equipped"]) == String(row["ultimate"]), "%s: the equipped Ultimate activated" % label)
	check(rows.size() == 11, "11 matrix rows: 3 characters x 3 loadouts + Survive 5 Min + Survive 15 Min")
