extends SceneTree

# ---------------------------------------------------------------------------
# BASE STATS GAMEPLAY: Step 8 character base stats in REAL composed arenas
# (docs/ARCHITECTURE.md "Character base stats"). Headless. NOT RUN by the
# author (no engine access); the coordinator runs it.
#
#   spawn      all three genuine selected-character arenas: the frozen
#              snapshot, RunState max HP (full), armour, Luck bound once,
#              the Player's base walking speed counted ONCE (movement_speed,
#              get_walk_speed, a real input-driven velocity / displacement),
#              both drop controllers' Luck
#   lifecycle  PLAYING refuses tree purchases; a direct profile write and a
#              CharacterDefinition edit mid-run never reach the running
#              values; between runs purchases (Vitality III, Armour I,
#              Walking Speed I) and the Restart-equivalent new Arena capture
#              fresh values (126.5 HP full, 2 % armour, 8.5 x 1.01 m/s); a
#              respec returns to the base profile
#   damage     the ONE authoritative reduction through the production judge:
#              real Tank / Scarab / Walker strikes and a real Plague Slam
#              hazard on the Scattergunner (27 / 9 / 13.5 / 36), infecting vs
#              damage-only unchanged, raw vs applied statistics, the frozen
#              attack untouched, an immediate re-judge immune, a fractional
#              remainder alive, an exactly lethal reduced hit kills; the
#              Gunslinger (no armour) takes the full 30
#   economy    the Gunslinger's +10 % Luck on the REAL kill pipeline: each
#              channel's own stream positioned (probe copy, no statistics) at
#              a draw that hits ONLY with luck, one draw per roll, the 25 HP
#              kit, a replayed token / an ineligible death never roll, a miss,
#              a full area caps a won roll, a kit heals 25 capped at the max;
#              the Reaper (luck 0) rolls with the exact legacy integer draw
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a section
# below its minimum fails. Summary:
# "BASE STATS GAMEPLAY checks=N failures=M sections=K/4".
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 \
#          --script res://tests/regression/base_stats_gameplay.gd
# Every persistence lease is taken first; the profile store is in memory.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const TreeRules := preload("res://scripts/progression/skill_trees/skill_tree_rules.gd")
const TreeBuild := preload("res://scripts/progression/skill_trees/skill_tree_build.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const SCARAB := "res://data/enemies/scarab.tres"
const SLAM := "res://data/hazards/boss_slam.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const MOVE_ACTIONS: Array[StringName] = [&"move_left", &"move_right", &"move_forward", &"move_back"]
const SEED := 8118
const STEP := 1.0 / 60.0
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
# Catalog index -> [id, max HP, walk m/s, armour, luck] (Task-DE.md table).
const PROFILES := {
	0: [&"gunslinger", 100.0, 8.0, 0.0, 0.10],
	1: [&"desert_reaper", 110.0, 8.5, 0.0, 0.0],
	2: [&"scattergunner", 120.0, 7.5, 0.10, 0.0],
}
# Full unconditional counts (never lowered).
const SECTION_MINIMUMS := {"spawn": 39, "lifecycle": 21, "damage": 27, "economy": 25}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var results: Array[StringName] = []


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func require(value: bool, label: String) -> bool:
	check(value, label)
	return value


func near(a: float, b: float, tolerance: float = 0.001) -> bool:
	return absf(a - b) <= tolerance


func begin_section(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = 0
	print("SECTION ", section_name)


func end_section() -> void:
	var count := int(section_counts.get(section, 0))
	print("SECTION %s checks=%d" % [section, count])
	if count < int(SECTION_MINIMUMS.get(section, 1)):
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section, count, int(SECTION_MINIMUMS.get(section, 1))])
	else:
		sections_complete += 1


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
	var saved_map: StringName = session.selected_map_id
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	gl.set_locale_now("en")
	begin_section("spawn")
	await _test_spawn()
	end_section()
	begin_section("lifecycle")
	await _test_lifecycle()
	end_section()
	begin_section("damage")
	await _test_damage()
	end_section()
	begin_section("economy")
	await _test_economy()
	end_section()
	release_inputs()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_map_id = saved_map
	session.selected_ultimates = saved_ultimates
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("BASE STATS GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func release_inputs() -> void:
	for action in MOVE_ACTIONS:
		if InputMap.has_action(action):
			Input.action_release(action)


func fresh_lease(points: Dictionary) -> void:
	# A fresh in-memory profile whose characters earned whole Skill Points.
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	for key: Variant in points:
		gp.get_profile().economy.credit_units(StringName(key), int(points[key]) * 1800)


func buy(character_id: StringName, suffix: String, ranks: int = 1) -> bool:
	var ok := true
	for index in range(ranks):
		var result: Dictionary = gp.purchase_skill_node(character_id, StringName(String(character_id) + "." + suffix))
		ok = ok and bool(result.get("ok", false))
	return ok


func make_arena(character_index: int) -> Node:
	# A genuine selected-character run: the Arena's own run-start composition.
	release_inputs()
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(character_index, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, SEED)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	arena.player.set("combat_enabled", false)
	root.gui_release_focus()
	results.clear()
	arena.combat.hit_accepted.connect(_on_hit)
	return arena


func leave(arena: Node) -> void:
	release_inputs()
	paused = false
	if is_instance_valid(arena) and arena.combat.hit_accepted.is_connected(_on_hit):
		arena.combat.hit_accepted.disconnect(_on_hit)
	change_scene_to_file(TITLE_SCENE)
	await frames(4)


func _on_hit(result: StringName, _source: Node3D) -> void:
	results.append(result)


func reset_vitals(arena: Node) -> void:
	var state: RunState = arena.run_state
	state.hp = state.max_hp
	state.infected = false
	state.infection_remaining = 0.0
	state.cures = 0
	state.immunity_remaining = 0.0
	state.mutations.set_infected(false)
	results.clear()


func spawn(arena: Node, path: String, offset: Vector3) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": 1.0, "xp_reward": 0},
		arena.player.global_position + offset)
	if enemy != null and "screen_check_override" in enemy:
		enemy.set("screen_check_override", 1)
	return enemy


func clear_direction(arena: Node, length: float) -> Vector3:
	# The first of eight flat directions with no scenery on a `length` m path.
	var space: PhysicsDirectSpaceState3D = arena.player.get_world_3d().direct_space_state
	var query := PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.8
	query.shape = sphere
	query.collision_mask = 1
	var origin: Vector3 = arena.player.global_position
	for index in range(8):
		var angle := TAU * float(index) / 8.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var clear := true
		for step in range(1, ceili(length) + 1):
			query.transform = Transform3D(Basis.IDENTITY, origin + direction * float(step) + Vector3.UP)
			if not space.intersect_shape(query, 1).is_empty():
				clear = false
				break
		if clear:
			return direction
	return Vector3.RIGHT


func press_direction(direction: Vector3) -> void:
	# Analog strengths on the REAL move actions (GameInput.get_move_vector).
	release_inputs()
	if direction.x > 0.0:
		Input.action_press(&"move_right", direction.x)
	elif direction.x < 0.0:
		Input.action_press(&"move_left", -direction.x)
	if direction.z > 0.0:
		Input.action_press(&"move_back", direction.z)
	elif direction.z < 0.0:
		Input.action_press(&"move_forward", -direction.z)


func melee_hit(arena: Node, path: String, start_hp: float = -1.0) -> Dictionary:
	# A REAL melee strike (the health suite's staging): the actor's own clock,
	# warning, window and the production judge. start_hp < 0 = full health.
	reset_vitals(arena)
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var direction := clear_direction(arena, 3.0)
	var definition := load(path) as EnemyDefinition
	var module: Resource = definition.melee_attack.call("sanitized")
	var player_radius: float = float(arena.player.call("get_body_radius"))
	var touching := definition.radius + player_radius
	var start_distance := float(module.call("start_distance", definition.radius, player_radius))
	var distance := minf(1.3, start_distance - 0.1)
	if distance < touching + 0.05:
		distance = (touching + start_distance) * 0.5
	var enemy := spawn(arena, path, direction * distance)
	if enemy == null:
		return {}
	enemy.set("movement_speed", 0.0)
	await physics(2)
	var state: RunState = arena.run_state
	if start_hp > 0.0:
		state.hp = minf(start_hp, state.max_hp)
	state.immunity_remaining = 0.0
	var before := state.hp
	var hits_before := state.hits_taken
	for step in range(240):
		await physics_frame
		if state.hits_taken > hits_before:
			break
	if not state.expired:
		state.immunity_remaining = 1.0e6
	return {"enemy": enemy, "hits": state.hits_taken - hits_before, "lost": before - state.hp,
		"infected": state.is_infected(), "result": results[0] if not results.is_empty() else &"", "hp": state.hp}


func stage_hazard(arena: Node, definition: HazardDefinition, point: Vector3) -> Node3D:
	# A REAL hazard through the field's own request / flush / clock, ACTIVE.
	var field: Node = arena.hazards
	field.call("request_hazard", definition, point, 0)
	field.call("flush_now")
	var clean := definition.sanitized()
	field.call("advance", maxf(clean.warning_seconds, 0.65) + 0.02)
	return field.call("find_touching", point) as Node3D


func kill(enemy: Node3D, kind: int = DamageSource.PROJECTILE) -> bool:
	if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return false
	return bool(enemy.take_attributed_hit(float(enemy.get("health")) + 1.0e6, kind))


func position_randf(rng: RandomNumberGenerator, low: float, high: float) -> bool:
	# Deterministic test randomness: a PROBE copy of the channel's own stream
	# finds the next state whose ONE randf() lies in [low, high); the stream is
	# positioned there. Nothing else reads this stream.
	var probe := RandomNumberGenerator.new()
	probe.seed = rng.seed
	probe.state = rng.state
	for attempt in range(200000):
		var at: int = probe.state
		var value := probe.randf()
		if value >= low and value < high:
			rng.state = at
			return true
	return false


func position_legacy(rng: RandomNumberGenerator, percent: int, hit: bool) -> bool:
	# The same for the legacy integer draw (luck 0).
	var probe := RandomNumberGenerator.new()
	probe.seed = rng.seed
	probe.state = rng.state
	for attempt in range(2000):
		var at: int = probe.state
		if (probe.randi_range(1, 100) <= percent) == hit:
			rng.state = at
			return true
	return false


func after_one_randf(rng: RandomNumberGenerator) -> int:
	var mirror := RandomNumberGenerator.new()
	mirror.seed = rng.seed
	mirror.state = rng.state
	mirror.randf()
	return mirror.state


func after_one_legacy(rng: RandomNumberGenerator) -> int:
	var mirror := RandomNumberGenerator.new()
	mirror.seed = rng.seed
	mirror.state = rng.state
	mirror.randi_range(1, 100)
	return mirror.state


# ------------------------------------------------------------------ spawn --

func _test_spawn() -> void:
	fresh_lease({})
	for index: int in CHARACTERS.get_menu_order():
		var row: Array = PROFILES[index]
		var who := String(row[0])
		var arena: Node = await make_arena(index)
		var state: RunState = arena.run_state
		var build: TreeBuild = arena.meta_build
		check(StringName(arena.player.character.id) == StringName(row[0]), "%s: the genuine selected character spawned" % who)
		check(build != null and build.has_character_profile() and near(build.base_max_hp(), float(row[1])),
			"%s: the run froze the real base profile" % who)
		check(state.is_character_bound() and near(state.max_hp, float(row[1])), "%s: RunState max HP %.0f" % [who, float(row[1])])
		check(near(state.hp, state.max_hp) and not state.needs_healing(), "%s: the run starts at FULL health" % who)
		check(near(state.armour, float(row[3])) and near(state.luck_bonus, float(row[4])), "%s: armour / luck bound" % who)
		check(near(float(arena.player.movement_speed), float(row[2])) and bool(arena.player.character_walk_speed_applied),
			"%s: movement_speed = %.1f m/s (the frozen base)" % [who, float(row[2])])
		check(near(float(arena.player.get_walk_speed()), float(row[2])) and near(float(arena.player.get_base_walk_speed()), float(row[2])),
			"%s: get_walk_speed = base exactly once (no double base)" % who)
		check(near(float(arena.player.meta_walk_multiplier), 1.0), "%s: no Walking Speed rank, multiplier 1" % who)
		check(near(float(arena.coins.luck_bonus), float(row[4])) and near(float(arena.medkits.luck_bonus), float(row[4])),
			"%s: both drop channels hold the run's Luck" % who)
		check(near(float(arena.coins.snapshot().chance), 0.05 * (1.0 + float(row[4])), 0.000001)
			and near(float(arena.medkits.snapshot().chance), 0.02 * (1.0 + float(row[4])), 0.000001),
			"%s: Coin / Medkit chances 5 / 2 %% x (1 + luck)" % who)
		check(not state.bind_character_stats(1.0, 0.5, 4.0) and near(state.max_hp, float(row[1])),
			"%s: a second bind is refused in the live run" % who)
		# Real input-driven walking.
		var direction := clear_direction(arena, 6.0)
		var start: Vector3 = arena.player.global_position
		press_direction(direction)
		await physics(31)
		var velocity: Vector3 = arena.player.velocity
		var horizontal := Vector2(velocity.x, velocity.z).length()
		var moved: Vector3 = arena.player.global_position - start
		release_inputs()
		await physics(2)
		check(near(horizontal, float(row[2]), 0.02), "%s: real walking velocity %.2f m/s (expected %.1f)" % [who, horizontal,
			float(row[2])])
		check(Vector2(moved.x, moved.z).length() > float(row[2]) * 0.4, "%s: the body really moved (%.2f m in ~0.5 s)" % [who,
			Vector2(moved.x, moved.z).length()])
		await leave(arena)


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	var reaper := &"desert_reaper"
	fresh_lease({reaper: 40})
	var first: Node = await make_arena(REAPER)
	var state: RunState = first.run_state
	check(near(state.max_hp, 110.0) and near(float(first.player.get_walk_speed()), 8.5), "Reaper: 110 HP, 8.5 m/s")
	var blocked: Dictionary = gp.purchase_skill_node(reaper, &"desert_reaper.vitality")
	check(not bool(blocked.ok) and StringName(blocked.reason) == &"run_active", "PLAYING: the service refuses tree purchases")
	# A controlled direct profile write during the run (test-only).
	gp.get_profile().skill_trees.set_node(reaper, &"desert_reaper.vitality", 3, 6)
	gp.get_profile().skill_trees.set_node(reaper, &"desert_reaper.armour", 3, 6)
	gp.get_profile().skill_trees.set_node(reaper, &"desert_reaper.walk_speed", 3, 6)
	await physics(3)
	check(near(state.max_hp, 110.0) and near(state.hp, 110.0) and near(state.armour, 0.0),
		"a profile write mid-run never changes max HP / armour")
	check(near(float(first.player.get_walk_speed()), 8.5) and near(float(first.player.movement_speed), 8.5),
		"... nor the walking speed")
	check(near((first.meta_build as TreeBuild).max_hp(), 110.0), "... nor the frozen snapshot")
	var definition: CharacterDefinition = CHARACTERS.get_definition(REAPER)
	definition.base_max_hp = 500.0
	definition.base_walk_speed = 20.0
	await physics(3)
	check(near(state.max_hp, 110.0) and near(float(first.player.get_walk_speed()), 8.5),
		"a CharacterDefinition edit mid-run never reaches the run")
	definition.base_max_hp = 110.0
	definition.base_walk_speed = 8.5
	check(near(definition.base_max_hp, 110.0) and near(definition.base_walk_speed, 8.5), "the shared definition is restored")
	state.immunity_remaining = 0.0
	state.apply_player_hit(10.0, false)
	check(near(state.hp, 100.0), "the run still deals the unreduced 10 (armour 0 frozen)")
	await leave(first)
	# Between runs: real service purchases.
	fresh_lease({reaper: 40})
	check(buy(reaper, "vitality", 3), "Vitality I-III bought between runs")
	check(buy(reaper, "armour", 1), "Armour I bought")
	check(buy(reaper, "walk_speed", 1), "Walking Speed I bought")
	check(int(gp.get_wallet_view(reaper).points) == 40 - 6 - 1 - 1, "8 SP spent")
	# Restart-equivalent: a NEW Arena captures fresh values.
	var second: Node = await make_arena(REAPER)
	var next_state: RunState = second.run_state
	check(near(next_state.max_hp, 126.5) and near(next_state.hp, 126.5), "the next run: 110 x 1.15 = 126.5 HP, full")
	check(near(next_state.armour, 0.02), "the next run: 2 % armour")
	check(near(float(second.player.movement_speed), 8.5), "the base walking speed is still 8.5 (not multiplied in)")
	check(near(float(second.player.get_walk_speed()), 8.585, 0.0001) and near(float(second.player.get_base_walk_speed()), 8.585, 0.0001),
		"Walking Speed I multiplies the base once: 8.5 x 1.01 = 8.585")
	next_state.immunity_remaining = 0.0
	next_state.apply_player_hit(50.0, false)
	check(near(next_state.hp, 126.5 - 49.0), "50 HP at 2 % deals 49")
	var hud_health: float = next_state.get_hp_ratio()
	check(near(hud_health, 77.5 / 126.5), "the health ratio uses the new maximum")
	await leave(second)
	var refund: Dictionary = gp.respec_skill_tree(reaper)
	check(bool(refund.ok) and int(refund.refund) == 8, "a free respec refunds exactly 8 SP")
	var third: Node = await make_arena(REAPER)
	check(near(third.run_state.max_hp, 110.0) and near(third.run_state.armour, 0.0)
		and near(float(third.player.get_walk_speed()), 8.5), "after the respec the next run is the base profile again")
	check(int(gp.get_wallet_view(reaper).points) == 40, "all 40 SP spendable again")
	await leave(third)


# ----------------------------------------------------------------- damage --

func _test_damage() -> void:
	fresh_lease({})
	var arena: Node = await make_arena(SCATTERGUNNER)
	for row: Array in [[TANK, 27.0, true, "Tank arm slam 30"], [SCARAB, 9.0, false, "Scarab bite 10"],
			[WALKER, 13.5, true, "Walker grab 15"]]:
		var hit: Dictionary = await melee_hit(arena, String(row[0]))
		if require(not hit.is_empty() and int(hit.get("hits", 0)) == 1, "Scattergunner %s: a real strike landed once" % row[3]):
			check(near(float(hit["lost"]), float(row[1])), "%s: %.1f HP after 10 %% armour" % [row[3], float(row[1])])
			check(bool(hit["infected"]) == bool(row[2]), "%s: infects = %s (unchanged)" % [row[3], str(row[2])])
			check(StringName(hit["result"]) == (RunState.HIT_INFECTED if bool(row[2]) else RunState.HIT_DAMAGED),
				"%s: result %s" % [row[3], String(hit["result"])])
	# A real hazard: raw provenance vs the reduced debit.
	reset_vitals(arena)
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var point: Vector3 = arena.player.global_position
	var hazard := stage_hazard(arena, load(SLAM) as HazardDefinition, point)
	if require(hazard != null, "a real Plague Slam hazard is ACTIVE under the player"):
		var attack: Variant = hazard.call("current_player_attack")
		check(attack != null and near(float(attack.hp_damage), 40.0), "the frozen hazard attack carries the RAW 40 HP")
		var state: RunState = arena.run_state
		state.immunity_remaining = 0.0
		var dealt_before: float = float(arena.combat.hp_damage_dealt)
		var applied_before: float = float(arena.combat.hp_damage_applied)
		var hp_before := state.hp
		var accepted := bool(arena.combat.judge_contact(hazard))
		check(accepted and near(hp_before - state.hp, 36.0), "the judge accepts it and debits 36 HP (40 x 0.9)")
		check(not state.is_infected(), "a damage-only hazard never infects")
		check(near(float(arena.combat.hp_damage_dealt) - dealt_before, 40.0)
			and near(float(arena.combat.hp_damage_applied) - applied_before, 36.0),
			"raw (40) and applied (36) statistics both recorded")
		check(attack != null and near(float(attack.hp_damage), 40.0), "the shared attack context is never rewritten")
		var hp_after := state.hp
		check(not bool(arena.combat.judge_contact(hazard)) and near(state.hp, hp_after),
			"an immediate re-judge is refused by the ONE immunity (no second reduction)")
	else:
		for skipped in range(6):
			check(false, "hazard staging failed (dependent check %d)" % skipped)
	# Fractional remainder: 9.5 HP and a 9 HP reduced bite leaves 0.5, alive.
	var graze: Dictionary = await melee_hit(arena, SCARAB, 9.5)
	if require(not graze.is_empty() and int(graze.get("hits", 0)) == 1, "a Scarab bite at 9.5 HP landed"):
		check(near(float(graze["hp"]), 0.5) and arena.run_state.is_alive(), "0.5 HP left: alive (no premature death)")
	# Exactly lethal after the reduction (ends this run; the Gunslinger's
	# unarmoured comparison follows in a new arena).
	var lethal: Dictionary = await melee_hit(arena, SCARAB, 9.0)
	if require(not lethal.is_empty() and int(lethal.get("hits", 0)) == 1, "a Scarab bite at 9 HP landed"):
		check(StringName(lethal["result"]) == RunState.HIT_KILLED and arena.run_state.is_health_defeat()
			and near(arena.run_state.hp, 0.0), "a reduced 9 HP bite at 9 HP kills at exactly zero")
	await leave(arena)
	var gun: Node = await make_arena(GUNSLINGER)
	var full: Dictionary = await melee_hit(gun, TANK)
	if require(not full.is_empty() and int(full.get("hits", 0)) == 1, "Gunslinger Tank strike landed"):
		check(near(float(full["lost"]), 30.0), "the Gunslinger (no armour) loses the full 30")
		check(bool(full["infected"]), "and is infected")
		check(near(float(gun.combat.hp_damage_applied), float(gun.combat.hp_damage_dealt)), "raw = applied without armour")
	await leave(gun)


# ---------------------------------------------------------------- economy --

func _test_economy() -> void:
	fresh_lease({})
	var arena: Node = await make_arena(GUNSLINGER)
	var coins: Node = arena.coins
	var medkits: Node = arena.medkits
	var coin_rng: RandomNumberGenerator = coins.rng
	var kit_rng: RandomNumberGenerator = medkits.rng
	check(near(float(coins.luck_bonus), 0.1) and near(float(medkits.luck_bonus), 0.1), "Gunslinger: both channels at luck 0.10")
	# 1. A draw that hits ONLY because of Luck on each channel.
	check(position_randf(coin_rng, 0.0501, 0.055), "the Coin stream is positioned at a draw in [0.0501, 0.055)")
	check(position_randf(kit_rng, 0.0201, 0.022), "the Medkit stream is positioned at a draw in [0.0201, 0.022)")
	var coin_expected := after_one_randf(coin_rng)
	var kit_expected := after_one_randf(kit_rng)
	var coin_rolls := int(coins.rolls)
	var coin_drops := int(coins.drops_made)
	var kit_rolls := int(medkits.rolls)
	var kit_drops := int(medkits.drops_made)
	var victim := spawn(arena, WALKER, clear_direction(arena, 3.0) * 2.5)
	if require(victim != null, "a Walker victim"):
		var token := victim.get_instance_id()
		var origin := victim.global_position
		check(kill(victim), "a direct player kill is accepted")
		await physics(2)
		check(int(coins.rolls) == coin_rolls + 1 and int(coins.drops_made) == coin_drops + 1,
			"Coin: ONE roll, a drop that only Luck made (5.5 % threshold)")
		check(coin_rng.state == coin_expected, "Coin: exactly one randf consumed")
		check(int(medkits.rolls) == kit_rolls + 1 and int(medkits.drops_made) == kit_drops + 1,
			"Medkit: ONE roll, a drop that only Luck made (2.2 % threshold)")
		check(kit_rng.state == kit_expected, "Medkit: exactly one randf consumed")
		var heals := []
		for id: int in medkits.model.area_ids(medkits.area):
			heals.append(float((medkits.model.get_record(id) as Dictionary).get("heal", 0.0)))
		check(heals.size() == 1 and near(float(heals[0]), 25.0), "the kit still heals a fixed 25 HP")
		# Replay of the same token: refused before any draw (once-only).
		var coin_state: int = coin_rng.state
		var kit_state: int = kit_rng.state
		check(StringName(coins.on_enemy_killed(origin, token, true)) == &"refused"
			and StringName(medkits.on_enemy_killed(origin, token, true)) == &"refused", "a replayed kill token is refused")
		check(coin_rng.state == coin_state and kit_rng.state == kit_state and int(coins.rolls) == coin_rolls + 1
			and int(medkits.rolls) == kit_rolls + 1, "the replay drew nothing on either stream")
	else:
		for skipped in range(8):
			check(false, "victim staging failed (dependent check %d)" % skipped)
	# 2. A miss: the draw lies above both Luck thresholds.
	check(position_randf(coin_rng, 0.06, 1.0) and position_randf(kit_rng, 0.03, 1.0), "both streams positioned at a miss")
	var misses_coin := int(coins.misses)
	var misses_kit := int(medkits.misses)
	var loser := spawn(arena, WALKER, clear_direction(arena, 3.0) * 2.5)
	check(loser != null and kill(loser), "a second eligible kill")
	await physics(2)
	check(int(coins.misses) == misses_coin + 1 and int(medkits.misses) == misses_kit + 1, "a draw above the thresholds misses")
	# 3. An ineligible (unattributed) death never rolls.
	var states := [coin_rng.state, kit_rng.state, int(coins.rolls), int(medkits.rolls)]
	var anonymous := spawn(arena, WALKER, clear_direction(arena, 3.0) * 2.5)
	if anonymous != null:
		anonymous.take_attributed_hit(float(anonymous.get("health")) + 1.0e6, DamageSource.NONE)
	await physics(2)
	check(anonymous != null and [coin_rng.state, kit_rng.state, int(coins.rolls), int(medkits.rolls)] == states,
		"an unattributed death draws nothing on either stream")
	# 4. A kit heals 25 capped at the actual maximum (Gunslinger 100).
	var state: RunState = arena.run_state
	state.hp = 90.0
	medkits.model.add_drop(medkits.area, arena.player.global_position, 25.0)
	medkits.advance(STEP)
	check(near(state.hp, 100.0) and near(float(medkits.hp_restored), 10.0), "a 25 HP kit at 90 / 100 heals 10 (capped)")
	# 5. A full area caps a roll that Luck won (no overflow record).
	while int(medkits.model.area_count(medkits.area)) < 8:
		if int(medkits.model.add_drop(medkits.area, arena.player.global_position + Vector3(4.0, 0.0, 4.0), 25.0)) <= 0:
			break
	check(int(medkits.model.area_count(medkits.area)) == 8, "the area holds 8 kits")
	check(position_randf(kit_rng, 0.0201, 0.022), "the Medkit stream is positioned at a Luck-only hit again")
	var capped := int(medkits.capped_drops)
	var capped_victim := spawn(arena, WALKER, clear_direction(arena, 3.0) * 2.5)
	check(capped_victim != null and kill(capped_victim), "a third eligible kill")
	await physics(2)
	check(int(medkits.capped_drops) == capped + 1 and int(medkits.model.area_count(medkits.area)) == 8,
		"the won roll is capped: still 8 kits, nothing invented")
	await leave(arena)
	# 6. Luck 0 (Desert Reaper): the exact legacy integer draw in the real run.
	var reaper: Node = await make_arena(REAPER)
	var reaper_coins: Node = reaper.coins
	check(near(float(reaper_coins.luck_bonus), 0.0) and near(float(reaper.medkits.luck_bonus), 0.0), "Reaper: luck 0")
	check(position_legacy(reaper_coins.rng, 5, true), "the Reaper's Coin stream positioned at a legacy HIT")
	var legacy_expected := after_one_legacy(reaper_coins.rng)
	var legacy_drops := int(reaper_coins.drops_made)
	var reaper_victim := spawn(reaper, WALKER, clear_direction(reaper, 3.0) * 2.5)
	check(reaper_victim != null and kill(reaper_victim), "a Reaper kill")
	await physics(2)
	check(int(reaper_coins.drops_made) == legacy_drops + 1 and reaper_coins.rng.state == legacy_expected,
		"luck 0: the legacy randi_range draw decided the drop and consumed exactly one draw")
	await leave(reaper)
