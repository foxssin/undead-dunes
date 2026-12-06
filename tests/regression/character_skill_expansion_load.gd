extends SceneTree

# ---------------------------------------------------------------------------
# CHARACTER SKILL EXPANSION LOAD: the six new skills at rank 3 under a
# CONSTANT crowd, in real composed arenas (real Player triggers, swings and
# dashes, real bullets, real enemy physics, the Arena's kill pipeline).
#
#   overworld-300  the desert surface with 300 live enemies. The shipped
#                  live cap is 240 in every area; 300 is an EXPLICIT research
#                  clamp of this fixture only (SpawnDirector.max_enemies,
#                  bounded by DirectorRules.HARD_MAX_LIVE_ENEMIES = 500),
#                  never a shipped value.
#   cistern-240    the Cistern (reached by real travel) with 240 live enemies
#                  (the shipped cap).
# SOLE CROWD OWNER: the fixture's refill is the ONLY source of enemies during
# the measurement. Ordinary director scheduling is disabled before AND again
# after travel (an arrival hook may restore it) and must stay disabled every
# step. The authored encounters bound to the destination are the only
# autonomous spawn/reward sources an arrival can start; BEFORE travel the
# fixture isolates them through their own runtime API: the Cistern trial's
# documented per-run recipe copy (CisternChallenge.wave_plan) is emptied, so
# its own arrival validation takes the ABORTED exit (no intro, no waves, no
# post-clear pressure, no seal, no reward chest, no milestone, scheduling
# restored to the fixture's "off"). Any other encounter bound there is an
# unknown source and fails the scenario. Every enemy entering the enemy root
# during the measurement is counted and must come from the fixture's refill
# (foreign arrivals == 0). Production scheduling and caps are unchanged;
# nothing is removed to hide a competing spawn.
# For each area and each character (Gunslinger: Steady Hand 3 + Powder Mark 3
# + Split Shot/Hot Barrel/Heavy Rounds; Scattergunner: Backpedal 3 + Shrapnel
# Charge 3 + Extra Pellets/Fast Pump/Double Blast; Desert Reaper: Blood Path 3
# + Harvest Swing 3 + Sharpened Edge/Bleeding Edge/Sand Step) the fixture runs
# 2 x STEPS physics steps (each iteration samples one step and measures the
# next). Every iteration refills the LIVING crowd back to exactly the target
# (at most REFILL_PER_STEP spawns, shipped health so kills keep happening;
# the director gets CORPSE_HEADROOM extra slots only for bodies still in
# their death squash), fires on the real weapon cadence in rotating
# directions, alternates backing-away movement (Scattergunner) and dashes
# through the crowd (Reaper).
#
# ASSERTED (functional; never a frame rate):
#   - the arena composed (combat/player/director exist); an aborted scenario
#     is a HARD failure, and the summary requires scenarios=6/6;
#   - all STEPS - WARMUP_STEPS steps were measured in PLAYING, and the LIVING
#     count after every refill equals the target (min == max == target);
#   - the fixture is the sole crowd owner (see SOLE CROWD OWNER): scheduling
#     disabled every step, no foreign arrival, no encounter owning spawning or
#     running a scripted activity; in the Cistern the trial was isolated
#     before arrival and stays ABORTED with no wave, pressure or reward;
#   - every effect bound holds: <= 32 marks, <= 32 queued blasts, <= 4 blasts
#     and <= 4 blast queries per step, <= 32 shards, <= 16 shard queries per
#     step, <= 24 trail segments and <= 24 trail queries per step, the live
#     bullet bound read from the COMPOSED CombatController at runtime;
#   - every new effect actually ran in its scenario (marks, blasts, steady
#     shots, shards and shard hits, Backpedal bursts, trail activations and
#     hits, Harvest charges), so the load is not a vacuous pass;
#   - every accepted kill reached the death-proc hook exactly once.
# REPORTED (informational "info:" lines, machine dependent, never asserted):
#   Performance TIME_PHYSICS_PROCESS and TIME_PROCESS per step (avg / p95 /
#   max in ms) and the wall-clock time between two physics steps, ONLY for a
#   valid measurement ("info: frame <scenario> INVALID" otherwise). Headless
#   runs measure simulation cost without rendering; run with a rendering
#   device (omit --headless) to include it. No FPS promise is made.
# The SceneTree entry compiles BEFORE the autoloads exist, so it references
# no script that names an autoload at compile time (CombatController pulls
# bullet.gd and GameAudio): those are reached only through the composed
# arena at runtime. The three preloaded effect models (and what they type:
# RunFlow, AttackPayload, WeaponStats, EffectQueries) name no autoload.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/character_skill_expansion_load.gd
# Prints "SECTION <scenario>" and "SECTION <scenario> checks=N" per scenario,
# then "CHARACTER SKILL EXPANSION LOAD checks=N failures=M scenarios=6/6".
# All four persistence leases are taken before the first scene; the real
# input/locale/audio/progress files are compared by SHA-256.
# ---------------------------------------------------------------------------

const PowderMarks := preload("res://scripts/combat/powder_marks.gd")
const ShrapnelField := preload("res://scripts/combat/shrapnel_field.gd")
const BloodTrail := preload("res://scripts/combat/blood_trail.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const ENEMY_PATHS := ["res://data/enemies/walker.tres", "res://data/enemies/runner.tres", "res://data/enemies/walker.tres",
	"res://data/enemies/tank.tres"]
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const STEPS := 420
const WARMUP_STEPS := 30
const REFILL_PER_STEP := 60
# Unscaled shipped health (Walker 1, Runner 1, Tank 6): kills, marked deaths,
# blasts and bleed spreads keep happening; the refill keeps the count constant.
const HEALTH_MULTIPLIER := 1.0
const SCENARIOS := [{"name": "overworld-300", "cistern": false, "target": 300},
	{"name": "cistern-240", "cistern": true, "target": 240}]
const BUILDS := {
	GUNSLINGER: [[&"steady_hand", 3], [&"powder_mark", 3], [&"split_shot", 3], [&"long_barrel", 1], [&"heavy_rounds", 2]],
	SCATTERGUNNER: [[&"backpedal", 3], [&"shrapnel_charge", 3], [&"extra_pellets", 3], [&"fast_pump", 2], [&"double_blast", 1]],
	REAPER: [[&"sharpened_edge", 2], [&"bleeding_edge", 3], [&"blood_path", 3], [&"harvest_swing", 3], [&"sand_step", 1]],
}
# Every scenario runs 19 checks; a Cistern scenario adds travel, the trial
# isolation before arrival, its quiet state after arrival and at the end.
const SCENARIO_MINIMUM_CHECKS := 19
const CISTERN_EXTRA_CHECKS := 4
# Extra director slots for bodies in their 0.08 s death squash (they are still
# children of the enemy root); never living enemies (see _run_scenario).
const CORPSE_HEADROOM := 64

var checks := 0
var failures := 0
var scenarios_done := 0
var scenario_checks := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var rng := RandomNumberGenerator.new()
# Enemies that entered the enemy root while a scenario measured (any source).
var entered_enemies := 0


func check(value: bool, label: String) -> void:
	checks += 1
	scenario_checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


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
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	rng.seed = 2026
	for scenario: Dictionary in SCENARIOS:
		for character in [GUNSLINGER, SCATTERGUNNER, REAPER]:
			var done_before := scenarios_done
			await _run_scenario(scenario, int(character))
			# A scenario that aborted (script error, invalid composition) never
			# reached its own completion line: that is a HARD failure, never a
			# silently skipped scenario.
			if scenarios_done != done_before + 1:
				failures += 1
				print("FAIL: SCENARIO ABORTED %s-%s (no valid measurement)" % [String(scenario["name"]),
					["gunslinger", "reaper", "scattergunner"][int(character)]])
	release_inputs()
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
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	var expected := SCENARIOS.size() * 3
	if scenarios_done != expected:
		failures += 1
		print("FAIL: only %d of %d scenarios completed with valid measurements" % [scenarios_done, expected])
	print("CHARACTER SKILL EXPANSION LOAD checks=%d failures=%d scenarios=%d/%d" % [checks, failures, scenarios_done,
		expected])
	quit(0 if failures == 0 and scenarios_done == expected else 1)


# ------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func release_inputs() -> void:
	for action: StringName in [&"shoot", &"dash", &"move_left", &"move_right", &"move_forward", &"move_back"]:
		Input.action_release(action)


func new_arena(character_index: int) -> Node:
	release_inputs()
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 7171)
	arena.set("upgrade_seed", 7272)
	arena.set("area_seed", 77)
	change_scene_to_node(arena)
	await frames(5)
	if arena.get("combat") == null or arena.get("director") == null or arena.get("run_state") == null:
		# Invalid composition: the caller fails the scenario hard.
		return null
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn_point(arena: Node) -> Vector3:
	# A ring of 3..14 m around the player, clamped into a bounded area.
	var hero: Node3D = arena.player
	var angle := rng.randf() * TAU
	var distance := rng.randf_range(3.0, 14.0)
	var at := hero.global_position + Vector3(cos(angle), 0.0, sin(angle)) * distance
	var bounds: Rect2 = arena.areas.get_bounds()
	if bounds.has_area():
		at.x = clampf(at.x, bounds.position.x + 1.0, bounds.end.x - 1.0)
		at.z = clampf(at.z, bounds.position.y + 1.0, bounds.end.y - 1.0)
	return at


func living(arena: Node) -> int:
	# LIVING enemies: children of the enemy root that are not dead and not
	# queued for deletion (a killed body stays a child during its squash).
	var count := 0
	for enemy: Node in arena.combat.enemies.get_children():
		if not enemy.is_queued_for_deletion() and not bool(enemy.get("is_dead")):
			count += 1
	return count


func refill(arena: Node, target: int) -> int:
	var live := living(arena)
	var spawned := 0
	while live < target and spawned < REFILL_PER_STEP:
		var path: String = ENEMY_PATHS[rng.randi_range(0, ENEMY_PATHS.size() - 1)]
		var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": HEALTH_MULTIPLIER,
			"xp_reward": 0}, spawn_point(arena))
		if enemy == null:
			break
		spawned += 1
		live += 1
	return spawned


func percentile(values: Array[float], fraction: float) -> float:
	if values.is_empty():
		return 0.0
	var sorted := values.duplicate()
	sorted.sort()
	return float(sorted[clampi(int(floorf(fraction * float(sorted.size() - 1))), 0, sorted.size() - 1)])


func average(values: Array[float]) -> float:
	if values.is_empty():
		return 0.0
	var total := 0.0
	for value in values:
		total += value
	return total / float(values.size())


func _on_enemy_entered(_node: Node) -> void:
	entered_enemies += 1


func phase_value(encounter: Node, key: String) -> int:
	# The encounter script's own Phase enum, read at runtime (no class name is
	# referenced at compile time, see the header).
	var phases: Variant = (encounter.get_script() as Script).get_script_constant_map().get("Phase", null)
	return int((phases as Dictionary).get(key, -1)) if phases is Dictionary else -1


func isolate_area_encounters(arena: Node, area: StringName) -> Dictionary:
	# See SOLE CROWD OWNER. Only an encounter that has NOT started (IDLE) and
	# owns the documented per-run recipe copy is isolated; anything else bound
	# to `area` (or to every area) is reported as unknown.
	var isolated: Array = []
	var unknown := PackedStringArray()
	for encounter: Node in arena.encounters:
		var bound := StringName(encounter.get("area_id"))
		if bound != area and bound != &"":
			continue
		if "wave_plan" in encounter and "phase" in encounter and int(encounter.get("phase")) == phase_value(encounter, "IDLE"):
			var empty_plan: Array = []
			encounter.set("wave_plan", empty_plan)
			isolated.append(encounter)
		else:
			unknown.append(String(encounter.name))
	return {"isolated": isolated, "unknown": unknown}


func isolation_problem(encounters: Array) -> String:
	# "" while every isolated encounter is in its ABORTED exit with no wave
	# actor, no queued spawn, no pressure spawn, no reward, no seal and no
	# ownership of spawning; otherwise the first problem (with its snapshot).
	if encounters.is_empty():
		return "nothing was isolated"
	for item: Variant in encounters:
		var encounter := item as Node
		if encounter == null or not is_instance_valid(encounter):
			return "an isolated encounter is gone"
		var data: Dictionary = encounter.call("snapshot")
		if int(data.get("phase", -1)) != phase_value(encounter, "ABORTED") or int(data.get("pending", -1)) != 0 \
				or int(data.get("alive", -1)) != 0 or int(data.get("defeated", -1)) != 0 or int(data.get("wave", -1)) != 0 \
				or int(data.get("reward_claims", -1)) != 0 or int(data.get("reward_chest_id", -1)) != 0 \
				or int(data.get("pressure_spawned", -1)) != 0 or int(data.get("pressure_rounds", -1)) != 0 \
				or bool(encounter.call("owns_spawning")) or StringName(encounter.call("travel_block_reason")) != &"":
			return "%s not quiet: %s owns_spawning=%s seal=%s" % [String(encounter.name), str(data),
				str(encounter.call("owns_spawning")), str(encounter.call("travel_block_reason"))]
	return ""


# ------------------------------------------------------------ scenario --

func _run_scenario(scenario: Dictionary, character_index: int) -> void:
	var name := "%s-%s" % [String(scenario["name"]), ["gunslinger", "reaper", "scattergunner"][character_index]]
	var target := int(scenario["target"])
	scenario_checks = 0
	print("SECTION ", name)
	var arena: Node = await new_arena(character_index)
	# Composition guard: a scene that failed to build its controllers is an
	# INVALID fixture, never a gameplay result (the caller reports the abort).
	if arena == null or not is_instance_valid(arena) or arena.get("combat") == null or arena.get("player") == null \
			or arena.get("director") == null:
		failures += 1
		print("FAIL: %s: the arena did not compose (combat/player/director missing)" % name)
		paused = false
		change_scene_to_file(TITLE_SCENE)
		await frames(6)
		return
	var player: Node = arena.player
	# The live-bullet bound is read from the COMPOSED controller's script at
	# runtime (a static class reference would compile the production script
	# graph before the autoloads exist).
	var bullet_cap := int((arena.combat.get_script() as Script).get_script_constant_map().get("MAX_LIVE_BULLETS", -1))
	check(bullet_cap > 0, "%s: the composed CombatController reports its live-bullet bound (%d)" % [name, bullet_cap])
	for entry: Array in BUILDS[character_index]:
		for rank in range(int(entry[1])):
			player.apply_upgrade(StringName(entry[0]))
	var build_ok := true
	for entry: Array in BUILDS[character_index]:
		if player.upgrades.get_rank(StringName(entry[0])) < int(entry[1]):
			build_ok = false
	check(build_ok, "%s: the rank-3 test build applied through the real Player" % name)
	var cistern := bool(scenario["cistern"])
	var isolated: Array = []
	if cistern:
		# BEFORE travel: isolate the Cistern's authored spawn/reward source.
		var isolation := isolate_area_encounters(arena, &"cistern")
		isolated = isolation["isolated"]
		var unknown: PackedStringArray = isolation["unknown"]
		check(isolated.size() == 1 and unknown.is_empty(),
			"%s: the Cistern's authored spawn/reward source is isolated before arrival (%d isolated, unknown [%s])" % [name,
			isolated.size(), ", ".join(unknown)])
		arena.travel.debug_enabled = true
		var started := bool(arena.travel.debug_travel_now(true))
		await frames(10)
		check(started and arena.get_area_id() == &"cistern", "%s: the run travelled to the Cistern" % name)
		arena.run_state.immunity_remaining = 1.0e6
		var scheduling_after_travel := bool(arena.director.spawning_enabled)
		# Travel/arrival hooks may restore ordinary scheduling: off again.
		arena.director.spawning_enabled = false
		var arrival_problem := isolation_problem(isolated)
		print("info: isolation %s scheduling_after_travel=%s encounters=%s" % [name, str(scheduling_after_travel),
			str(arena.get_encounter_snapshots())])
		check(arrival_problem.is_empty() and not bool(arena.director.spawning_enabled),
			"%s: after arrival the trial took its ABORTED exit (no intro, wave, pressure, seal or reward) and scheduling is off (%s)" % [
			name, arrival_problem])
	# LIVING crowd held at the target (300 is the research clamp, 240 the
	# shipped cap). The director's cap counts the children of the enemy root,
	# and a killed body stays a child for its 0.08 s death squash, so the
	# fixture gives the director CORPSE_HEADROOM extra slots for dying bodies
	# ONLY; the refill tops up LIVING enemies to exactly the target and the
	# suite asserts that, never a raw child count.
	var cap := target + CORPSE_HEADROOM
	arena.director.max_enemies = cap
	check(int(arena.director.max_enemies) == cap, "%s: director cap %d (living target %d + %d dying bodies)" % [name, cap,
		target, CORPSE_HEADROOM])
	var powder: PowderMarks = arena.combat.powder_marks
	var shrapnel: ShrapnelField = arena.combat.shrapnel
	var trail: BloodTrail = arena.combat.blood_trail
	var physics_ms: Array[float] = []
	var process_ms: Array[float] = []
	var wall_ms: Array[float] = []
	var live_after_min := 1 << 30
	var live_after_max := 0
	var live_before_min := 1 << 30
	var bodies_dying_max := 0
	var blasts_per_step_max := 0
	var powder_queries_per_step_max := 0
	var trail_dashes_max := 0
	var bullets_max := 0
	var cap_drift := false
	var aborted_early := false
	var kills_before: int = arena.kill_count
	var procs_before: int = arena.combat.death_procs_handled
	var last_usec := Time.get_ticks_usec()
	var aim_angle := 0.0
	var move_flip := 0.0
	var fixture_spawns := 0
	var scheduling_drift := bool(arena.director.spawning_enabled)
	var playing_samples := 0
	entered_enemies = 0
	var enemy_root: Node = arena.combat.enemies
	enemy_root.child_entered_tree.connect(_on_enemy_entered)
	for index in range(STEPS):
		await physics_frame
		var now := Time.get_ticks_usec()
		if bool(arena.director.spawning_enabled):
			scheduling_drift = true
		var live_before := living(arena)
		fixture_spawns += refill(arena, target)
		var live_after := living(arena)
		if int(arena.director.max_enemies) != cap:
			cap_drift = true
		if index >= WARMUP_STEPS:
			if int(arena.flow_state) == 0:
				playing_samples += 1
			physics_ms.append(float(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0)
			process_ms.append(float(Performance.get_monitor(Performance.TIME_PROCESS)) * 1000.0)
			wall_ms.append(float(now - last_usec) / 1000.0)
			live_after_min = mini(live_after_min, live_after)
			live_after_max = maxi(live_after_max, live_after)
			live_before_min = mini(live_before_min, live_before)
			bodies_dying_max = maxi(bodies_dying_max, int(arena.combat.enemies.get_child_count()) - live_after)
		last_usec = now
		bullets_max = maxi(bullets_max, arena.bullets.get_child_count())
		# Real weapon cadence in rotating directions.
		if float(player.shot_cooldown) <= 0.0:
			aim_angle += 0.61
			player._perform_attack(Vector3.RIGHT.rotated(Vector3.UP, aim_angle))
		if character_index == SCATTERGUNNER:
			move_flip += 1.0 / float(Engine.physics_ticks_per_second)
			var backwards := Vector3.RIGHT.rotated(Vector3.UP, aim_angle + PI)
			release_inputs()
			if fmod(move_flip, 1.0) < 0.5:
				Input.action_press(&"move_left" if backwards.x < 0.0 else &"move_right")
		if character_index == REAPER and index % 40 == 20:
			player.dash_cooldown_remaining = 0.0
			player.request_dash(Vector3.RIGHT.rotated(Vector3.UP, aim_angle))
		# Per-step bounds (counter deltas between two physics resumes).
		var blasts_before := powder.explosions_done
		var powder_queries_before := powder.queries.shape_queries
		trail_dashes_max = maxi(trail_dashes_max, trail.dash_count())
		await physics_frame
		blasts_per_step_max = maxi(blasts_per_step_max, powder.explosions_done - blasts_before)
		powder_queries_per_step_max = maxi(powder_queries_per_step_max, powder.queries.shape_queries - powder_queries_before)
		if bool(arena.director.spawning_enabled):
			scheduling_drift = true
		if int(arena.flow_state) != 0:
			aborted_early = true
			break
	if enemy_root.child_entered_tree.is_connected(_on_enemy_entered):
		enemy_root.child_entered_tree.disconnect(_on_enemy_entered)
	release_inputs()
	var measured := physics_ms.size()
	var expected_samples := STEPS - WARMUP_STEPS
	var foreign := entered_enemies - fixture_spawns
	check(int(arena.flow_state) == 0 and not aborted_early, "%s: the run stayed in PLAYING (no modal, no result)" % name)
	check(measured == expected_samples, "%s: %d of %d steps measured (no early abort)" % [name, measured, expected_samples])
	check(playing_samples == expected_samples, "%s: all %d samples were taken in PLAYING (%d)" % [name, expected_samples,
		playing_samples])
	check(fixture_spawns > 0 and foreign == 0,
		"%s: the fixture is the sole crowd owner: %d enemies entered, %d from its refills (foreign %d)" % [name,
		entered_enemies, fixture_spawns, foreign])
	check(not scheduling_drift, "%s: ordinary director scheduling stayed disabled for every step" % name)
	var owners := PackedStringArray()
	for encounter: Node in arena.encounters:
		if bool(encounter.call("owns_spawning")) or not String(encounter.call("activity_block_reason")).is_empty():
			owners.append(String(encounter.name))
	check(owners.is_empty(), "%s: no authored encounter owns spawning or runs a scripted activity ([%s])" % [name,
		", ".join(owners)])
	var end_problem := ""
	if cistern:
		end_problem = isolation_problem(isolated)
		check(end_problem.is_empty(), "%s: the isolated trial stayed ABORTED: no wave, pressure, reward or seal (%s)" % [name,
			end_problem])
	check(not cap_drift, "%s: the director cap stayed at %d" % [name, cap])
	check(measured > 0 and live_after_min == target and live_after_max == target,
		"%s: a CONSTANT living crowd after every refill (min %d, max %d, target %d)" % [name, live_after_min, live_after_max,
		target])
	check(bodies_dying_max < CORPSE_HEADROOM, "%s: dying bodies never blocked a refill (max %d of %d spare slots)" % [name,
		bodies_dying_max, CORPSE_HEADROOM])
	check(powder.max_marks_seen <= PowderMarks.MAX_MARKS and powder.max_queue_seen <= PowderMarks.MAX_QUEUE,
		"%s: <= 32 marks and <= 32 queued blasts" % name)
	check(blasts_per_step_max <= PowderMarks.MAX_EXPLOSIONS_PER_STEP and powder_queries_per_step_max <= PowderMarks.MAX_EXPLOSIONS_PER_STEP,
		"%s: <= 4 blasts and <= 4 blast queries per step (%d / %d)" % [name, blasts_per_step_max, powder_queries_per_step_max])
	check(shrapnel.max_alive_seen <= ShrapnelField.MAX_SHARDS and shrapnel.max_queries_seen <= ShrapnelField.MAX_QUERIES_PER_STEP,
		"%s: <= 32 shards and <= 16 shard queries per step (%d / %d)" % [name, shrapnel.max_alive_seen, shrapnel.max_queries_seen])
	check(trail.max_segments_seen <= BloodTrail.MAX_SEGMENTS and trail.max_trail_queries_seen <= BloodTrail.MAX_SEGMENTS,
		"%s: <= 24 trail segments and <= 24 trail queries per step (%d / %d)" % [name, trail.max_segments_seen,
		trail.max_trail_queries_seen])
	check(bullet_cap > 0 and bullets_max <= bullet_cap, "%s: <= %d live bullets (%d)" % [name, bullet_cap, bullets_max])
	var kills: int = int(arena.kill_count) - kills_before
	check(kills > 0 and int(arena.combat.death_procs_handled) - procs_before == kills,
		"%s: %d accepted kills, each through the death-proc hook exactly once" % [name, kills])
	match character_index:
		GUNSLINGER:
			check(powder.marks_applied > 0 and powder.explosions_done > 0 and int(player.steady_shots) > 0,
				"%s: marks (%d), blasts (%d) and steady shots (%d) really ran" % [name, powder.marks_applied, powder.explosions_done,
				int(player.steady_shots)])
		SCATTERGUNNER:
			check(shrapnel.dropped > 0 and shrapnel.hits > 0 and int(player.backpedal_procs) > 0,
				"%s: shards (%d), shard hits (%d) and Backpedal bursts (%d) really ran" % [name, shrapnel.dropped, shrapnel.hits,
				int(player.backpedal_procs)])
		REAPER:
			check(trail.activations > 0 and trail.trail_hits > 0 and int(player.harvest_charges_stored) > 0,
				"%s: trail activations (%d), trail hits (%d) and Harvest charges (%d) really ran" % [name, trail.activations,
				trail.trail_hits, int(player.harvest_charges_stored)])
	# Load figures only from a VALID measurement: every step sampled with the
	# constant living crowd. Anything else prints no numbers at all.
	var valid := measured == expected_samples and not aborted_early and live_after_min == target and live_after_max == target \
		and playing_samples == expected_samples and foreign == 0 and not scheduling_drift and owners.is_empty() \
		and end_problem.is_empty()
	if valid:
		print("info: frame %s physics_ms avg=%.3f p95=%.3f max=%.3f process_ms avg=%.3f p95=%.3f max=%.3f wall_ms avg=%.3f p95=%.3f max=%.3f" % [
			name, average(physics_ms), percentile(physics_ms, 0.95), percentile(physics_ms, 1.0),
			average(process_ms), percentile(process_ms, 0.95), percentile(process_ms, 1.0),
			average(wall_ms), percentile(wall_ms, 0.95), percentile(wall_ms, 1.0)])
	else:
		print("info: frame %s INVALID: no load figures (measured %d/%d, playing %d, living %d..%d of %d, foreign %d, scheduling_drift %s, owners [%s], isolation '%s')" % [
			name, measured, expected_samples, playing_samples, live_after_min, live_after_max, target, foreign,
			str(scheduling_drift), ", ".join(owners), end_problem])
	print("info: owner %s entered=%d fixture_spawns=%d foreign=%d scheduling_drift=%s" % [name, entered_enemies, fixture_spawns,
		foreign, str(scheduling_drift)])
	print("info: crowd %s target=%d living_after_refill min=%d max=%d living_before_refill min=%d dying_bodies_max=%d kills=%d" % [
		name, target, live_after_min, live_after_max, live_before_min, bodies_dying_max, kills])
	print("info: bounds %s marks_max=%d queue_max=%d overflowed=%d blasts_per_step_max=%d blast_queries_per_step_max=%d shards_max=%d shard_queries_per_step_max=%d trail_segments_max=%d trail_queries_per_step_max=%d trail_dashes_max=%d bullets_max=%d" % [
		name, powder.max_marks_seen, powder.max_queue_seen, powder.overflowed, blasts_per_step_max, powder_queries_per_step_max,
		shrapnel.max_alive_seen, shrapnel.max_queries_seen, trail.max_segments_seen, trail.max_trail_queries_seen,
		trail_dashes_max, bullets_max])
	print("info: queries %s powder_shape=%d powder_rays=%d shrapnel_shape=%d shrapnel_rays=%d trail_shape=%d trail_rays=%d" % [name,
		powder.queries.shape_queries, powder.queries.ray_queries, shrapnel.queries.shape_queries, shrapnel.queries.ray_queries,
		trail.queries.shape_queries, trail.queries.ray_queries])
	print("SECTION %s checks=%d" % [name, scenario_checks])
	var minimum := SCENARIO_MINIMUM_CHECKS + (CISTERN_EXTRA_CHECKS if cistern else 0)
	if scenario_checks >= minimum and valid:
		scenarios_done += 1
	else:
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (checks %d of %d, valid measurement %s)" % [name, scenario_checks,
			minimum, str(valid)])
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
