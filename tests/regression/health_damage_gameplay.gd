extends SceneTree

# ---------------------------------------------------------------------------
# HEALTH DAMAGE GAMEPLAY: player health and damage in a REAL composed arena (the
# production CombatController judge, RunState, HUD, medkit and oasis owners).
# Headless.
#
#   profiles  every hostile producer reaches the ONE judge with its approved
#             profile: the real Walker / Runner / Tank / Scarab strikes (a real
#             melee clock), a launched Bloated spit and a Walker-profile flesh
#             ball (the real pool, lob, capsule judge), the Jackal CHARGE, the
#             Vulture dive and Scorpion eruption STRIKES (real state machines),
#             the Abomination CHARGE sweep, the real hazard fields (death
#             poison, Plague Slam, slam pulse, Weeping Pool, Grave Quake,
#             Grave Cleave / Death Furrow / Burial Ring recipes)
#   contact   plain bodies are harmless: idle melee actors, the Bloated, a
#             circling / telegraphing / recovering Jackal, an airborne
#             Vulture, a walking Scorpion, a walking / recovering boss, a dead
#             body; the real poll with an overlapping idle Walker accepts nothing
#   rules     damage without infection, infection with HP + Cure, the runner's
#             ONE accepted hit per double claw, reentrant listeners never take
#             a second hit from the same charge / sweep, a hazard hits again
#             only after the immunity, a NON-infecting damaging flight is still
#             intercepted by a shield (and hits without one), the lethal HP
#             priority ends the run with the health cause; one judge offer per flight: REAL default
#             pool Bloated flights (infecting AND damage-only) whose
#             hit_accepted listener clears only the immunity and judges the
#             SAME ball again get ONE hit / signal / 10 HP debit and no second
#             infection penalty, a genuinely newer flight in the same slot
#             still hits, and a listener that clears the pool and relaunches
#             the slot keeps its newer flight (generation-bound cleanup)
#   flow      pause / travel keep the health, the HUD shows the RunState
#             values, Restart starts at 100, RESULT names the health death,
#             SECURED ignores hostile hits and still lets a kit heal by hand
#   medkit    one 0.5 % roll per eligible kill on the medkit stream (the Coin
#             stream draws its own one), a kit at the frozen death point, kept
#             at full health, taken (+25, capped) when wounded, one per step,
#             ineligible deaths never roll, RESULT closes the ledger
#   oasis     the run's own reward model offers Mend Wounds only when wounded
#             and the claim's heal is what the HUD shows
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a section
# below its minimum fails. Summary:
# "HEALTH DAMAGE GAMEPLAY checks=N failures=M sections=K/6".
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 \
#          --script res://tests/regression/health_damage_gameplay.gd
# Every persistence lease is taken first; the profile store is in memory.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const AttackContext := preload("res://scripts/combat/attack_context.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const RUNNER := "res://data/enemies/runner.tres"
const TANK := "res://data/enemies/tank.tres"
const SCARAB := "res://data/enemies/scarab.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const JACKAL := "res://data/enemies/jackal.tres"
const VULTURE := "res://data/enemies/carrion_vulture.tres"
const SCORPION := "res://data/enemies/burrowing_scorpion.tres"
const ABOMINATION := "res://data/enemies/dune_abomination.tres"
const ABOMINATION_BOSS := "res://data/bosses/dune_abomination.tres"
const PURSUER := "res://data/enemies/gravebound_pursuer.tres"
const PURSUER_BOSS := "res://data/bosses/gravebound_pursuer.tres"
const SLAM := "res://data/hazards/boss_slam.tres"
const PULSE := "res://data/hazards/boss_pulse.tres"
const POOL := "res://data/hazards/saint_pool.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const FLOW_PLAYING := 0
const FLOW_RESULT := 3
const SEED := 7272
const STEP := 1.0 / 60.0
const JACKAL_TELEGRAPH := 2
const JACKAL_CHARGE := 3
const JACKAL_RECOVER := 4
const BOSS_APPROACH := 1
const BOSS_ATTACK := 3
const BOSS_RECOVERY := 4
# Full-count minima: every minimum equals the section's FULL check count (the
# Coin suites' convention), so a silently skipped staging (e.g. a contact body
# that failed to spawn) can never pass short. Counted from the code:
# profiles 53 (51 + one warning-reservation check per real lob: spit, flesh),
# contact 25, rules 60 (21 + 2 warning-reservation probes: shielded, open
# + 37 default-spit flight checks: two reentry cases x 15, slot-reuse case 7),
# flow 21, medkit 21, oasis 6 (+1 teardown = 187 in total). The complete
# unconditional count, never lowered.
const SECTION_MINIMUMS := {"profiles": 53, "contact": 25, "rules": 60, "flow": 21, "medkit": 21, "oasis": 6}


# A test-only shield for the pool's interceptor contract (is_armed /
# earliest_intercept / claim_block): it blocks the first chord it is asked
# about. The POOL decides whether a flight may be intercepted at all.
class ShieldStub extends RefCounted:
	var armed := true
	var claims := 0
	var queries := 0

	func is_armed() -> bool:
		return armed

	func earliest_intercept(_from: Vector3, _to: Vector3, _radius: float, _f0: float, _f1: float) -> Vector2:
		queries += 1
		return Vector2(0.0, 0.0)

	func claim_block(_flight: int, _shield: int, _point: Vector3) -> bool:
		claims += 1
		return true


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
# Reentry probe (see _on_reentry).
var reentry_source: Node3D = null
var reentry_arena: Node = null
var reentry_answers: Array[bool] = []
# Default-spit probe (see _on_spit_reentry): mode "reenter" / "reuse".
var spit_probe_arena: Node = null
var spit_probe_mode := ""
var spit_probe_events := 0
var spit_probe_answers: Array[bool] = []
var spit_probe_infection_before := -1.0
var spit_probe_infection_after := -1.0
var spit_probe_holder: Node3D = null
var spit_probe_spec: Resource = null
var spit_probe_relaunched := false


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
	begin_section("profiles")
	await _test_profiles()
	end_section()
	begin_section("contact")
	await _test_contact()
	end_section()
	begin_section("rules")
	await _test_rules()
	end_section()
	begin_section("flow")
	await _test_flow()
	end_section()
	begin_section("medkit")
	await _test_medkit()
	end_section()
	begin_section("oasis")
	await _test_oasis()
	end_section()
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
	print("HEALTH DAMAGE GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func make_arena(mode: int = MODE_ENDLESS) -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = mode
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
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


func _on_hit(result: StringName, _source: Node3D) -> void:
	results.append(result)


func reset_vitals(arena: Node) -> void:
	# A clean, healthy, hittable player (fixture staging between scenarios).
	var state: RunState = arena.run_state
	state.hp = state.max_hp
	state.infected = false
	state.infection_remaining = 0.0
	state.cures = 0
	state.immunity_remaining = 0.0
	state.mutations.set_infected(false)
	results.clear()


func spawn(arena: Node, path: String, offset: Vector3, modifiers: Dictionary = {}) -> Node3D:
	var options := {"health_multiplier": 1.0, "xp_reward": 0}
	options.merge(modifiers, true)
	var enemy: Node3D = arena.director.spawn_definition(load(path), options, arena.player.global_position + offset)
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


func stage_hazard(arena: Node, definition: HazardDefinition, point: Vector3) -> Node3D:
	# A REAL hazard through the field's own request / flush / clock, ACTIVE.
	var field: Node = arena.hazards
	field.call("request_hazard", definition, point, 0)
	field.call("flush_now")
	var clean := definition.sanitized()
	field.call("advance", maxf(clean.warning_seconds, 0.65) + 0.02)
	return field.call("find_touching", point) as Node3D


func judge(arena: Node, source: Node3D) -> Dictionary:
	# The production judge once; the measurable effect on the RunState.
	var state: RunState = arena.run_state
	var hp_before := state.hp
	var hits_before := state.hits_taken
	results.clear()
	var accepted := bool(arena.combat.judge_contact(source))
	return {"accepted": accepted, "lost": hp_before - state.hp, "hits": state.hits_taken - hits_before,
		"infected": state.is_infected(), "result": results[0] if not results.is_empty() else &""}


func melee_hit(arena: Node, path: String) -> Dictionary:
	# A REAL melee strike: the actor's own clock, warning, window, resolver.
	reset_vitals(arena)
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var direction := clear_direction(arena, 3.0)
	# Derived staging: the staging distance is DERIVED from the authored module, not a
	# universal 1.3 m. With movement_speed 0 the actor never closes in, so it
	# must stand inside its own start distance (MeleeAttack.start_distance:
	# reach + player capsule radius - start_margin, enemy.gd _try_begin_melee)
	# and outside the touching distance of both solid capsules. The Scarab
	# (reach 0.95, radius 0.5) starts only at <= 1.20 m, so 1.3 m never began a
	# windup; Walker (1.40 m) and Tank (2.20 m) still stage at exactly 1.3 m.
	# Any start distance is <= reach + player radius, so the strike can land.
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
	arena.run_state.immunity_remaining = 0.0
	var state: RunState = arena.run_state
	var before := state.hp
	# Cumulative statistic: hits_taken is the run's CUMULATIVE statistic (reset_vitals never
	# clears it); this scenario measures its own delta.
	var hits_before := state.hits_taken
	for step in range(240):
		await physics_frame
		if state.hits_taken > hits_before:
			break
	state.immunity_remaining = 1.0e6
	return {"enemy": enemy, "hits": state.hits_taken - hits_before, "lost": before - state.hp,
		"infected": state.is_infected(), "result": results[0] if not results.is_empty() else &""}


func launch_ball(arena: Node, pool: Node, holder: Node3D, spec: Resource, frozen: AttackContext, label: String) -> bool:
	# ONE real lob through the PRODUCER's own pool lifecycle: the
	# holder-bound warning reservation first (the Bloated: default poison pool,
	# try_begin_warning(self); the Walker: the configured flesh pool,
	# try_begin_warning(self, frozen flight id)), then launch, which ends that
	# warning. Spawn geometry as the producers compute it (shot_height, body
	# radius + ball radius + 0.05), aimed at the player's feet.
	var hero: Node3D = arena.player
	var offset := hero.global_position - holder.global_position
	offset.y = 0.0
	var aim := offset.normalized()
	var shot_height: Variant = spec.get(&"shot_height")
	var body_point: Vector3 = holder.global_position + Vector3.UP * (float(shot_height) if shot_height != null else 0.9)
	var body_radius: float = float(holder.call(&"get_body_radius")) if holder.has_method(&"get_body_radius") else 0.5
	var spawn_point: Vector3 = body_point + aim * (body_radius + float(spec.get(&"radius")) + 0.05)
	var flight: int = frozen.flight_id if frozen != null else 0
	var launched_before := int(pool.get(&"launched"))
	check(bool(pool.call(&"try_begin_warning", holder, flight)) and bool(pool.call(&"holds_warning", holder)),
		"%s: the pool grants the holder-bound warning" % label)
	var launched := bool(pool.call(&"launch", holder, body_point, spawn_point, hero.global_position, spec, frozen))
	return launched and int(pool.get(&"launched")) == launched_before + 1 and not bool(pool.call(&"holds_warning", holder))


func step_until_state(enemy: Node, wanted: String, max_steps: int) -> bool:
	# A specialist's REAL state machine, stepped by hand (screen override on).
	enemy.set_physics_process(false)
	for index in range(max_steps):
		if String(enemy.call("get_specialist_state_name")) == wanted:
			return true
		enemy.call("_physics_process", STEP)
	return String(enemy.call("get_specialist_state_name")) == wanted


func stage_boss_charge(arena: Node, offset: Vector3) -> Node3D:
	# The REAL Abomination with its shipped BossDefinition; its windup / attack
	# states are entered through its own _start_windup / _set_state.
	var definition := load(ABOMINATION_BOSS) as BossDefinition
	var boss := spawn(arena, ABOMINATION, offset, {"setup": func(enemy: Node) -> void: enemy.call("configure_boss", definition, 1)})
	if boss == null:
		return null
	boss.set_physics_process(false)
	boss.set("state", BOSS_APPROACH)
	var charge: BossAttackPattern = (boss.get("boss") as BossDefinition).patterns[0]
	var to_player: Vector3 = arena.player.global_position - boss.global_position
	boss.call("_start_windup", charge, to_player)
	boss.call("_set_state", BOSS_ATTACK)
	return boss


# --------------------------------------------------------------- profiles --

func _test_profiles() -> void:
	var arena: Node = await make_arena()
	# Melee: the four approved profiles through real strikes.
	for row: Array in [[WALKER, 15.0, true, "Walker grab"], [TANK, 30.0, true, "Tank arm slam"],
			[SCARAB, 10.0, false, "Scarab bite"]]:
		var hit: Dictionary = await melee_hit(arena, String(row[0]))
		if require(not hit.is_empty() and int(hit.get("hits", 0)) == 1, "%s: a real strike landed once" % row[3]):
			check(near(float(hit["lost"]), float(row[1])), "%s: exactly %.0f HP" % [row[3], float(row[1])])
			check(bool(hit["infected"]) == bool(row[2]), "%s: infects = %s" % [row[3], str(row[2])])
			check(StringName(hit["result"]) == (RunState.HIT_INFECTED if bool(row[2]) else RunState.HIT_DAMAGED),
				"%s: result %s" % [row[3], String(hit["result"])])
	# Runner: ONE accepted hit (12 HP) per double claw, even with the immunity
	# cleared after the first window.
	reset_vitals(arena)
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var runner := spawn(arena, RUNNER, clear_direction(arena, 3.0) * 1.2)
	if require(runner != null, "a Runner"):
		runner.set("movement_speed", 0.0)
		var state: RunState = arena.run_state
		state.immunity_remaining = 0.0
		var runner_hits_before := state.hits_taken
		var landed := false
		for step in range(240):
			await physics_frame
			if state.hits_taken > runner_hits_before and not landed:
				landed = true
				state.immunity_remaining = 0.0
			if landed and int(runner.call("melee_snapshot").get("phase", -1)) == 3:
				break
		await physics(20)
		state.immunity_remaining = 1.0e6
		check(state.hits_taken - runner_hits_before == 1 and int(runner.get("melee_hits_accepted")) == 1,
			"Runner: ONE accepted hit per double claw")
		check(near(100.0 - state.hp, 12.0) and state.is_infected(), "Runner: 12 HP in total + infection")
	# Bloated spit: the real pool and lob with the Bloated's frozen profile.
	reset_vitals(arena)
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var bloated := spawn(arena, BLOATED, clear_direction(arena, 6.0) * 5.0)
	if require(bloated != null, "a Bloated"):
		bloated.set_physics_process(false)
		var spec: Resource = (load(BLOATED) as EnemyDefinition).spit_attack.call("sanitized")
		var hits_before: int = arena.run_state.hits_taken
		check(launch_ball(arena, arena.combat.hostile, bloated, spec, null, "Bloated spit"), "the spit launches")
		for step in range(120):
			await physics_frame
			if arena.run_state.hits_taken > hits_before:
				break
		check(arena.run_state.hits_taken == hits_before + 1 and near(100.0 - arena.run_state.hp, 10.0)
			and arena.run_state.is_infected(), "Bloated spit: 10 HP + infection")
	# Flesh ball: the Walker's real profile frozen into the flight.
	reset_vitals(arena)
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var thrower := spawn(arena, WALKER, clear_direction(arena, 6.0) * 5.0)
	if require(thrower != null, "a Walker thrower"):
		thrower.set_physics_process(false)
		var flesh: Resource = (load(WALKER) as EnemyDefinition).flesh_throw.call("sanitized")
		# The same frozen profile the Walker's own warning start builds (enemy.gd).
		var frozen := AttackContext.new(AttackContext.TEAM_ENEMY, thrower.get_instance_id(), 1, DamageSource.NONE,
			bool(flesh.get("infects")), bool(flesh.get("interceptable")), &"", StringName(flesh.get("attack_key")), null,
			float(flesh.get("hp_damage")))
		var hits_before: int = arena.run_state.hits_taken
		check(launch_ball(arena, arena.combat.flesh_hostile, thrower, flesh, frozen, "Walker flesh ball"),
			"the flesh ball launches")
		for step in range(120):
			await physics_frame
			if arena.run_state.hits_taken > hits_before:
				break
		check(arena.run_state.hits_taken == hits_before + 1 and near(100.0 - arena.run_state.hp, 10.0)
			and arena.run_state.is_infected(), "Walker flesh ball: 10 HP + infection")
	# Jackal CHARGE: 25 HP, no infection (judge + the real poll geometry).
	reset_vitals(arena)
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var jackal := spawn(arena, JACKAL, clear_direction(arena, 5.0) * 4.0)
	if require(jackal != null, "a Jackal"):
		jackal.set_physics_process(false)
		jackal.call("_start_telegraph", arena.player.global_position - jackal.global_position)
		jackal.call("_set_state", JACKAL_CHARGE)
		var outcome := judge(arena, jackal)
		check(bool(outcome["accepted"]) and near(float(outcome["lost"]), 25.0) and not bool(outcome["infected"])
			and outcome["result"] == RunState.HIT_DAMAGED, "Jackal charge: 25 HP, no infection")
		check(jackal.call("current_player_attack") == null and int(jackal.get("charge_hits_accepted")) == 1,
			"the charge's ONE accepted hit closed its ledger")
	# Vulture dive and Scorpion eruption: real STRIKE windows.
	for row: Array in [[VULTURE, Vector3(0.0, 0.0, -9.0), "Vulture dive"], [SCORPION, Vector3(0.0, 0.0, -7.0), "Scorpion eruption"]]:
		reset_vitals(arena)
		arena.combat.clear_transient_actors(null)
		await physics(2)
		var striker := spawn(arena, String(row[0]), row[1])
		if not require(striker != null, "%s: spawned" % row[2]):
			continue
		striker.call("debug_ready_attack")
		if require(step_until_state(striker, "STRIKE", 900), "%s: reaches its real STRIKE" % row[2]):
			var hit := judge(arena, striker)
			check(bool(hit["accepted"]) and near(float(hit["lost"]), 20.0) and not bool(hit["infected"]),
				"%s: 20 HP, no infection" % row[2])
			check(not bool(judge(arena, striker)["accepted"]), "%s: one accepted hit per strike" % row[2])
	# Abomination CHARGE sweep: 40 HP, no infection; one hit per charge.
	reset_vitals(arena)
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var boss := stage_boss_charge(arena, clear_direction(arena, 9.0) * 8.0)
	if require(boss != null and boss.call("current_player_attack") != null, "the Abomination is in its real CHARGE attack"):
		var sweep := judge(arena, boss)
		check(bool(sweep["accepted"]) and near(float(sweep["lost"]), 40.0) and not bool(sweep["infected"]),
			"Abomination charge: 40 HP, no infection")
		arena.run_state.immunity_remaining = 0.0
		check(not bool(judge(arena, boss)["accepted"]), "one accepted hit per boss charge")
	# Hazard fields with their shipped profiles.
	var hero: Vector3 = arena.player.global_position
	for row: Array in [[(load(BLOATED) as EnemyDefinition).death_hazard, 10.0, true, "death poison"], [load(SLAM), 40.0, false, "Plague Slam"],
			[load(PULSE), 30.0, false, "slam pulse"], [load(POOL), 30.0, false, "Weeping Pool"]]:
		reset_vitals(arena)
		arena.hazards.call("clear_all")
		var field := stage_hazard(arena, row[0] as HazardDefinition, hero)
		if require(field != null, "%s: an ACTIVE field under the player" % row[3]):
			var outcome := judge(arena, field)
			check(bool(outcome["accepted"]) and near(float(outcome["lost"]), float(row[1])) and bool(outcome["infected"]) == bool(row[2]),
				"%s: %.0f HP, infects %s" % [row[3], float(row[1]), str(row[2])])
	# The Pursuer's and the escalated Abomination's code-built recipes.
	var pursuer: Node3D = ((load(PURSUER) as EnemyDefinition).scene as PackedScene).instantiate()
	pursuer.call("configure_boss", load(PURSUER_BOSS) as BossDefinition, 1)
	var quake_owner: Node3D = ((load(ABOMINATION) as EnemyDefinition).scene as PackedScene).instantiate()
	quake_owner.call("configure_boss", load(ABOMINATION_BOSS) as BossDefinition, 2)
	quake_owner.call("configure_stage_escalation", true)
	for row: Array in [[pursuer.get("cleave_hazard"), 30.0, "Grave Cleave"], [pursuer.get("furrow_hazard"), 30.0, "Death Furrow"],
			[pursuer.get("ring_hazard"), 30.0, "Burial Ring"], [quake_owner.get("quake_hazard_quiet"), 40.0, "Grave Quake"]]:
		reset_vitals(arena)
		arena.hazards.call("clear_all")
		var recipe := row[0] as HazardDefinition
		var field := stage_hazard(arena, recipe, hero) if recipe != null else null
		if require(field != null, "%s: its recipe makes an ACTIVE field" % row[2]):
			var outcome := judge(arena, field)
			check(bool(outcome["accepted"]) and near(float(outcome["lost"]), float(row[1])) and not bool(outcome["infected"]),
				"%s: %.0f HP, no infection" % [row[2], float(row[1])])
	pursuer.free()
	quake_owner.free()
	arena.hazards.call("clear_all")


# ---------------------------------------------------------------- contact --

func _test_contact() -> void:
	var arena: Node = await make_arena()
	var hero: Vector3 = arena.player.global_position
	var bodies: Array = []
	for path: String in [WALKER, RUNNER, TANK, SCARAB, BLOATED]:
		var body := spawn(arena, path, Vector3(0.6, 0.0, 0.0))
		if body != null:
			body.set_physics_process(false)
			bodies.append([body, path.get_file()])
	for entry: Array in bodies:
		reset_vitals(arena)
		var body: Node3D = entry[0]
		var outcome := judge(arena, body)
		check(not bool(outcome["accepted"]) and near(float(outcome["lost"]), 0.0) and int(outcome["hits"]) == 0,
			"%s: a plain idle body is harmless" % entry[1])
		check(body.call("current_player_attack") == null and not bool(body.call("infects_on_contact")),
			"%s: no live attack, no contact infection" % entry[1])
	# The real poll with overlapping idle bodies accepts nothing.
	reset_vitals(arena)
	var refused_before: int = arena.combat.harmless_contacts_refused
	var contact_hits_before: int = arena.run_state.hits_taken
	for step in range(30):
		arena.run_state.immunity_remaining = 0.0
		await physics_frame
	check(arena.run_state.hits_taken == contact_hits_before and near(arena.run_state.hp, 100.0),
		"30 physics steps of contact: no hit, no damage")
	check(int(arena.combat.harmless_contacts_refused) > refused_before, "the poll offered the touching bodies and refused them")
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	# A Jackal outside its CHARGE.
	var jackal := spawn(arena, JACKAL, Vector3(0.6, 0.0, 0.0))
	if require(jackal != null, "a Jackal"):
		jackal.set_physics_process(false)
		reset_vitals(arena)
		check(not bool(judge(arena, jackal)["accepted"]), "a circling Jackal body is harmless")
		jackal.call("_start_telegraph", hero - jackal.global_position)
		check(int(jackal.get("state")) == JACKAL_TELEGRAPH and not bool(judge(arena, jackal)["accepted"]),
			"a telegraphing Jackal is harmless (the hit comes only with the charge)")
		jackal.call("_set_state", JACKAL_RECOVER)
		check(not bool(judge(arena, jackal)["accepted"]), "a recovering Jackal is harmless")
	# Airborne Vulture and walking Scorpion.
	var vulture := spawn(arena, VULTURE, Vector3(0.0, 0.0, -9.0))
	if require(vulture != null, "a Vulture"):
		vulture.set_physics_process(false)
		check(not bool(judge(arena, vulture)["accepted"]), "an airborne Vulture is harmless")
	var scorpion := spawn(arena, SCORPION, Vector3(0.6, 0.0, 0.0))
	if require(scorpion != null, "a Scorpion"):
		scorpion.set_physics_process(false)
		check(not bool(judge(arena, scorpion)["accepted"]), "a walking (SURFACE) Scorpion body is harmless")
	# The boss outside its charge.
	var boss := stage_boss_charge(arena, Vector3(8.0, 0.0, 0.0))
	if require(boss != null, "an Abomination"):
		boss.call("_set_state", BOSS_RECOVERY)
		check(not bool(judge(arena, boss)["accepted"]) and boss.call("current_player_attack") == null, "a recovering boss is harmless")
		boss.call("_set_state", BOSS_APPROACH)
		check(not bool(judge(arena, boss)["accepted"]) and not bool(boss.call("can_infect")), "a walking boss body is harmless")
	# A dead body.
	var corpse := spawn(arena, WALKER, Vector3(0.6, 0.0, 0.0))
	if require(corpse != null, "a Walker to kill"):
		corpse.take_attributed_hit(1.0e6, DamageSource.PROJECTILE)
		check(not bool(judge(arena, corpse)["accepted"]), "a dead body is harmless")
	arena.run_state.immunity_remaining = 1.0e6


# ------------------------------------------------------------------ rules --

func _on_reentry(_result: StringName, _source: Node3D) -> void:
	# A REAL hit_accepted listener that clears the immunity and asks the judge
	# again for the SAME source (the once-per-attack ledger must refuse it).
	if reentry_source == null or reentry_arena == null:
		return
	reentry_arena.run_state.immunity_remaining = 0.0
	reentry_answers.append(bool(reentry_arena.combat.judge_contact(reentry_source)))


func ball_points(hero: Node3D, holder: Node3D, spec: Resource) -> PackedVector3Array:
	# Spit flight helper: the same body / spawn points launch_ball computes, without a
	# check (it is also used from inside a hit_accepted listener).
	var offset := hero.global_position - holder.global_position
	offset.y = 0.0
	var aim := offset.normalized()
	var shot_height: Variant = spec.get(&"shot_height")
	var body_point: Vector3 = holder.global_position + Vector3.UP * (float(shot_height) if shot_height != null else 0.9)
	var body_radius: float = float(holder.call(&"get_body_radius")) if holder.has_method(&"get_body_radius") else 0.5
	return PackedVector3Array([body_point, body_point + aim * (body_radius + float(spec.get(&"radius")) + 0.05)])


func live_ball(pool: Node) -> Node3D:
	# Spit flight helper: the pool's one active slot (null = none).
	var pool_slots: Array = pool.get(&"slots")
	for slot: Node3D in pool_slots:
		if bool(slot.get(&"active")):
			return slot
	return null


func _on_spit_reentry(_result: StringName, source: Node3D) -> void:
	# One judge offer per flight: a REAL hit_accepted listener for a DEFAULT-pool spit flight.
	# "reenter": clears ONLY the global immunity and asks the pool's own judge
	#            entry (judge_hostile_hit) about the SAME ball again; the
	#            flight's one-shot offer must refuse it.
	# "reuse":   a travel clear frees the slot and a NEWER flight is launched
	#            through the public pool API before the older contact's
	#            cleanup runs; that cleanup must leave the newer flight alone.
	if spit_probe_arena == null or source == null:
		return
	spit_probe_events += 1
	if spit_probe_events > 1:
		# Reachable only when the same flight was accepted again (the defect
		# under test): never recurse, the counters already record it.
		return
	var state: RunState = spit_probe_arena.run_state
	if spit_probe_mode == "reenter":
		spit_probe_infection_before = state.infection_remaining
		state.immunity_remaining = 0.0
		spit_probe_answers.append(bool(spit_probe_arena.combat.judge_hostile_hit(source)))
		spit_probe_infection_after = state.infection_remaining
	elif spit_probe_mode == "reuse":
		var pool: Node = spit_probe_arena.combat.hostile
		pool.call("clear_for_travel")
		var hero: Node3D = spit_probe_arena.player
		var points := ball_points(hero, spit_probe_holder, spit_probe_spec)
		spit_probe_relaunched = bool(pool.call("try_begin_warning", spit_probe_holder)) \
			and bool(pool.call("launch", spit_probe_holder, points[0], points[1], hero.global_position, spit_probe_spec))


func _spit_reentry_case(arena: Node, infecting: bool) -> void:
	# Spit reentry (15 checks): a REAL Bloated holder, the run's DEFAULT poison pool
	# and a real lob that physically reaches the player's capsule through the
	# arena's own PLAYING step (no fabricated source, no forced hit). The
	# explicit 10 HP profile with infects = `infecting`.
	var label := "infecting default spit" if infecting else "damage-only default spit"
	var state: RunState = arena.run_state
	reset_vitals(arena)
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var holder := spawn(arena, BLOATED, clear_direction(arena, 6.0) * 5.0)
	if not require(holder != null, "%s: a real Bloated holder" % label):
		return
	holder.set_physics_process(false)
	var spec: Resource = (load(BLOATED) as EnemyDefinition).spit_attack.call("sanitized")
	spec.set("infects", infecting)
	var pool: Node = arena.combat.hostile
	var hits_before: int = state.hits_taken
	var accepted_before := int(pool.get("judged_accepted"))
	var episode_before: int = state.infection_episode
	spit_probe_arena = arena
	spit_probe_mode = "reenter"
	spit_probe_events = 0
	spit_probe_answers.clear()
	spit_probe_infection_before = -1.0
	spit_probe_infection_after = -1.0
	check(launch_ball(arena, pool, holder, spec, null, label), "%s: the default pool launches the real 10 HP flight" % label)
	var ball := live_ball(pool)
	var generation := int(ball.get("generation")) if ball != null else -1
	var claimed_before := int(ball.get("offers_claimed")) if ball != null else -1
	var refused_before := int(ball.get("offers_refused")) if ball != null else -1
	arena.combat.hit_accepted.connect(_on_spit_reentry)
	for step in range(120):
		await physics_frame
		if spit_probe_events > 0:
			break
	arena.combat.hit_accepted.disconnect(_on_spit_reentry)
	spit_probe_mode = ""
	# Read before any further step (the listener left the immunity at 0).
	check(spit_probe_events == 1 and results.size() == 1, "%s: ONE hit_accepted signal for the real flight" % label)
	check(spit_probe_answers == [false],
		"%s: hit_accepted clears the immunity and judges the SAME ball again: refused" % label)
	check(state.hits_taken == hits_before + 1 and int(pool.get("judged_accepted")) == accepted_before + 1,
		"%s: exactly one accepted hit despite the cleared global immunity" % label)
	check(near(state.hp, 90.0), "%s: exactly one 10 HP debit" % label)
	if infecting:
		check(results == [RunState.HIT_INFECTED] and state.is_infected(), "%s: the explicit infects flag starts ONE infection" % label)
		check(spit_probe_infection_before >= 0.0 and near(spit_probe_infection_after, spit_probe_infection_before)
			and near(spit_probe_infection_after, state.infection_duration),
			"%s: no same-flight follow-up infection penalty (the timer stays at the fresh duration)" % label)
	else:
		check(results == [RunState.HIT_DAMAGED] and not state.is_infected() and state.infection_episode == episode_before,
			"%s: damage only, no infection and no new episode" % label)
		check(spit_probe_infection_before >= 0.0 and near(spit_probe_infection_after, spit_probe_infection_before)
			and near(spit_probe_infection_after, 0.0), "%s: the refused re-judgement touched no infection timer" % label)
	check(ball != null and int(ball.get("offers_claimed")) == claimed_before + 1
		and int(ball.get("offers_refused")) == refused_before + 1,
		"%s: the flight's one offer was claimed once and the reentrant question refused" % label)
	check(int(pool.call("active_count")) == 0, "%s: the contact consumed the flight" % label)
	# Positive control: a genuinely NEW flight (new generation, same slot) hits.
	state.immunity_remaining = 0.0
	results.clear()
	var newer_before: int = state.hits_taken
	check(launch_ball(arena, pool, holder, spec, null, "%s (newer)" % label),
		"%s: a genuinely NEW flight launches from the same holder" % label)
	check(ball != null and live_ball(pool) == ball and int(ball.get("generation")) == generation + 1,
		"%s: the newer flight reuses the pooled slot with a new generation (never disabled)" % label)
	for step in range(120):
		await physics_frame
		if state.hits_taken > newer_before:
			break
	state.immunity_remaining = 1.0e6
	check(state.hits_taken == newer_before + 1 and near(state.hp, 80.0) and results.size() == 1,
		"%s: the newer flight still hits exactly once (10 HP)" % label)
	spit_probe_arena = null


func _spit_reuse_case(arena: Node) -> void:
	# Slot reuse (7 checks): inside the judge's hit_accepted a travel clear frees
	# the slot and a NEWER real flight is launched into it. The older
	# contact's cleanup (after the judge returns) must not release, hide or
	# puff the newer generation.
	var label := "slot-reuse default spit"
	var state: RunState = arena.run_state
	reset_vitals(arena)
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var holder := spawn(arena, BLOATED, clear_direction(arena, 6.0) * 5.0)
	if not require(holder != null, "%s: a real Bloated holder" % label):
		return
	holder.set_physics_process(false)
	var spec: Resource = (load(BLOATED) as EnemyDefinition).spit_attack.call("sanitized")
	var pool: Node = arena.combat.hostile
	var hits_before: int = state.hits_taken
	spit_probe_arena = arena
	spit_probe_mode = "reuse"
	spit_probe_events = 0
	spit_probe_holder = holder
	spit_probe_spec = spec
	spit_probe_relaunched = false
	check(launch_ball(arena, pool, holder, spec, null, label), "%s: the default pool launches the real flight" % label)
	var ball := live_ball(pool)
	var generation := int(ball.get("generation")) if ball != null else -1
	var skipped_before := int(pool.get("stale_releases_skipped"))
	arena.combat.hit_accepted.connect(_on_spit_reentry)
	for step in range(120):
		await physics_frame
		if spit_probe_events > 0:
			break
	arena.combat.hit_accepted.disconnect(_on_spit_reentry)
	spit_probe_mode = ""
	check(spit_probe_relaunched, "%s: inside hit_accepted a travel clear freed the slot and a NEWER flight launched" % label)
	check(ball != null and bool(ball.get("active")) and int(ball.get("generation")) == generation + 1
		and int(pool.call("active_count")) == 1 and int(pool.get("stale_releases_skipped")) == skipped_before + 1,
		"%s: the older contact's cleanup never released the NEWER generation in the same slot" % label)
	check(ball != null and ball.visible, "%s: the newer flight stays drawn" % label)
	check(spit_probe_events == 1 and state.hits_taken == hits_before + 1 and near(state.hp, 90.0),
		"%s: the older flight's one hit stands (one signal, 10 HP)" % label)
	pool.call("clear_for_travel")
	state.immunity_remaining = 1.0e6
	spit_probe_holder = null
	spit_probe_spec = null
	spit_probe_arena = null


func _test_rules() -> void:
	var arena: Node = await make_arena()
	var state: RunState = arena.run_state
	var hero: Vector3 = arena.player.global_position
	# Damage without infection keeps a carried Cure.
	reset_vitals(arena)
	state.cures = 1
	var slam := stage_hazard(arena, load(SLAM) as HazardDefinition, hero)
	if require(slam != null, "an ACTIVE slam"):
		var outcome := judge(arena, slam)
		check(bool(outcome["accepted"]) and state.cures == 1 and not state.is_infected(), "a non-infecting hit keeps the Cure")
	# Infection with HP: the carried Cure stops only the infection.
	reset_vitals(arena)
	arena.hazards.call("clear_all")
	state.cures = 1
	var poison := stage_hazard(arena, (load(BLOATED) as EnemyDefinition).death_hazard, hero)
	if require(poison != null, "an ACTIVE death poison"):
		# Cumulative statistic: the slam above already counted one hit (cumulative statistic).
		var poison_hits_before := state.hits_taken
		var outcome := judge(arena, poison)
		check(outcome["result"] == RunState.HIT_CURED and near(float(outcome["lost"]), 10.0) and state.cures == 0,
			"an infecting hit with a Cure: 10 HP lost, the Cure stops the infection")
		check(not bool(judge(arena, poison)["accepted"]), "inside the 2 s immunity the field cannot hit again")
		state.advance(2.1)
		var again := judge(arena, poison)
		check(bool(again["accepted"]) and again["result"] == RunState.HIT_INFECTED and near(float(again["lost"]), 10.0),
			"standing in the field: it hits again only after the immunity (now infecting, 10 HP)")
		check(state.hits_taken - poison_hits_before == 2, "never once per frame: exactly two accepted hits")
	# Reentry: a listener re-judging the same charge / sweep gets nothing.
	reset_vitals(arena)
	arena.hazards.call("clear_all")
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var jackal := spawn(arena, JACKAL, Vector3(4.0, 0.0, 0.0))
	if require(jackal != null, "a Jackal for the reentry probe"):
		jackal.set_physics_process(false)
		jackal.call("_start_telegraph", hero - jackal.global_position)
		jackal.call("_set_state", JACKAL_CHARGE)
		reentry_source = jackal
		reentry_arena = arena
		reentry_answers.clear()
		var charge_hits_before := state.hits_taken
		arena.combat.hit_accepted.connect(_on_reentry)
		check(bool(arena.combat.judge_contact(jackal)), "the charge's first hit is accepted")
		arena.combat.hit_accepted.disconnect(_on_reentry)
		check(reentry_answers == [false] and state.hits_taken - charge_hits_before == 1 and near(state.hp, 75.0),
			"a reentrant listener gets NO second hit from the same charge")
	reset_vitals(arena)
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var boss := stage_boss_charge(arena, Vector3(8.0, 0.0, 0.0))
	if require(boss != null, "a boss for the reentry probe"):
		reentry_source = boss
		reentry_answers.clear()
		arena.combat.hit_accepted.connect(_on_reentry)
		var sweep_hits_before := state.hits_taken
		check(bool(arena.combat.judge_contact(boss)), "the sweep's first hit is accepted")
		arena.combat.hit_accepted.disconnect(_on_reentry)
		check(reentry_answers == [false] and state.hits_taken - sweep_hits_before == 1 and near(state.hp, 60.0),
			"no second hit from the same boss charge")
	reentry_source = null
	reentry_arena = null
	# One judge offer per flight: the DEFAULT poison pool's real flights (infecting and damage-only)
	# under a reentrant hit_accepted listener, then the slot-reuse cleanup.
	await _spit_reentry_case(arena, true)
	await _spit_reentry_case(arena, false)
	await _spit_reuse_case(arena)
	# A NON-infecting damaging flight is still intercepted by a shield.
	reset_vitals(arena)
	arena.combat.clear_transient_actors(null)
	await physics(2)
	var thrower := spawn(arena, WALKER, clear_direction(arena, 6.0) * 5.0)
	if require(thrower != null, "a thrower for the shield probe"):
		thrower.set_physics_process(false)
		var flesh: Resource = (load(WALKER) as EnemyDefinition).flesh_throw.call("sanitized")
		var shield := ShieldStub.new()
		arena.combat.set_projectile_interceptor(shield)
		var blocked := AttackContext.new(AttackContext.TEAM_ENEMY, thrower.get_instance_id(), 1, 0, false, true, &"",
			&"shield_probe", null, 10.0)
		# Configured pool: a Walker flesh ball flies in the run's configured FLESH pool.
		var pool: Node = arena.combat.flesh_hostile
		var blocked_before := int(pool.get("blocked"))
		var shield_hits_before := state.hits_taken
		check(launch_ball(arena, pool, thrower, flesh, blocked, "shielded probe"), "a 10 HP non-infecting flight launches")
		await physics(90)
		check(int(pool.get("blocked")) == blocked_before + 1 and shield.claims == 1 and state.hits_taken == shield_hits_before,
			"the shield intercepts the NON-infecting damaging flight (it is never discarded for infects = false)")
		arena.combat.set_projectile_interceptor(null)
		var open := AttackContext.new(AttackContext.TEAM_ENEMY, thrower.get_instance_id(), 2, 0, false, true, &"",
			&"shield_probe", null, 10.0)
		check(launch_ball(arena, pool, thrower, flesh, open, "open probe"), "the same flight without a shield")
		for step in range(120):
			await physics_frame
			if state.hits_taken > shield_hits_before:
				break
		check(state.hits_taken - shield_hits_before == 1 and near(state.hp, 90.0) and not state.is_infected()
			and results.has(RunState.HIT_DAMAGED),
			"without a shield it is a real damage hit (10 HP, no infection)")
	# The lethal HP priority ends the run with the health cause.
	reset_vitals(arena)
	arena.hazards.call("clear_all")
	state.immunity_remaining = 0.0
	state.apply_player_hit(10.0, true)
	state.hp = 20.0
	state.infection_remaining = 2.0
	state.immunity_remaining = 0.0
	var lethal := stage_hazard(arena, (load(BLOATED) as EnemyDefinition).death_hazard, hero)
	var cures_before := state.cures
	if require(lethal != null, "an infecting field for the lethal probe"):
		state.hp = 5.0
		var outcome := judge(arena, lethal)
		await frames(3)
		check(outcome["result"] == RunState.HIT_KILLED and state.is_health_defeat() and state.cures == cures_before,
			"HP and the penalty both fatal: HIT_KILLED, the health death, no Cure used")
		check(int(arena.flow_state) == FLOW_RESULT and arena.defeat_cause == &"health", "the run ends with the health cause")


# ------------------------------------------------------------------- flow --

func _test_flow() -> void:
	var arena: Node = await make_arena()
	var state: RunState = arena.run_state
	var hero: Vector3 = arena.player.global_position
	reset_vitals(arena)
	var pulse := stage_hazard(arena, load(PULSE) as HazardDefinition, hero)
	if require(pulse != null, "an ACTIVE pulse"):
		judge(arena, pulse)
	arena.refresh_hud()
	check(near(state.hp, 70.0) and String(arena.hud.get_health_text()) == "Health: 70 / 100", "the HUD shows the RunState: 70 / 100")
	gl.set_locale_now("de")
	arena.refresh_hud()
	await frames(1)
	check(String(arena.hud.get_health_text()) == "Leben: 70 / 100", "German HUD line after a language switch")
	gl.set_locale_now("en")
	arena.refresh_hud()
	arena.hazards.call("clear_all")
	# Pause keeps the health and freezes the immunity.
	state.immunity_remaining = 1.0
	arena.toggle_pause()
	await frames(20)
	check(near(state.hp, 70.0) and near(state.immunity_remaining, 1.0), "pause keeps the health and freezes the immunity")
	arena.toggle_pause()
	await frames(2)
	# Travel keeps the health (same RunState object).
	var same_state: RunState = arena.run_state
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	await frames(12)
	check(arena.get_area_id() == &"cistern" and arena.run_state == same_state and near(arena.run_state.hp, 70.0),
		"travel keeps the run's health")
	# Restart: a fresh run at 100 / 100.
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != arena and fresh.has_method("advance_frame"), "Restart created a fresh arena")
	if fresh.has_method("advance_frame"):
		check(near(fresh.run_state.hp, 100.0) and near(fresh.run_state.max_hp, 100.0), "Restart: 100 / 100 again")
	# RESULT names the health death; the legacy infection texts stay.
	var dying: Node = await make_arena()
	reset_vitals(dying)
	dying.run_state.hp = 15.0
	var killer := stage_hazard(dying, load(SLAM) as HazardDefinition, dying.player.global_position)
	if require(killer != null, "a lethal slam"):
		judge(dying, killer)
		await frames(4)
		check(int(dying.flow_state) == FLOW_RESULT and dying.defeat_cause == &"health" and dying.run_state.is_health_defeat(),
			"a lethal HP hit enters RESULT with the health cause")
		var message := String((dying.game_over.get("message") as Label).text)
		check(message == "Your health ran out. The dunes claimed you. Try again?", "the result names the HEALTH death")
		check(not message.contains("infection"), "an HP death is never reported as an infection")
		check(bool(dying.medkits.call("is_closed")), "RESULT closes the medkit ledger")
		check(int(dying.get_result_details().get("hp", -1)) == 0, "the result details carry the final health")
	var legacy_over: Control = dying.game_over
	legacy_over.call("show_result", false, 30.0, 3, {"cause": &"hit"})
	check(String((legacy_over.get("message") as Label).text) == "One bite too many. The infection took you. Try again?",
		"the legacy &\"hit\" text is unchanged")
	legacy_over.call("show_result", false, 30.0, 3, {"cause": &"infection"})
	check(String((legacy_over.get("message") as Label).text) == "The infection took you. Try again?", "the legacy infection text is unchanged")
	paused = false
	# SECURED ignores hostile hits; a kit may still be taken by hand.
	var timed: Node = await make_arena(MODE_SURVIVAL)
	reset_vitals(timed)
	var field := stage_hazard(timed, load(PULSE) as HazardDefinition, timed.player.global_position)
	check(bool(timed.call("_secure_victory")) and bool(timed.flow.secured), "the secured finale is entered")
	await frames(2)
	if field != null and is_instance_valid(field):
		check(not bool(timed.combat.judge_contact(field)) and near(timed.run_state.hp, 100.0), "SECURED ignores every hostile hit")
	else:
		check(timed.hazards.get_child_count() == 0 or not bool(timed.hazards.get("accepting")), "SECURED cleared the hostile fields")
	timed.run_state.hp = 50.0
	var kit: int = timed.medkits.model.add_drop(timed.medkits.area, timed.player.global_position, 25.0)
	check(kit > 0, "a kit lies at the player's feet")
	timed.advance_secured(STEP)
	check(near(timed.run_state.hp, 75.0) and timed.medkits.live_count() == 0, "SECURED: the kit heals by hand (+25)")
	check(int(timed.flow_state) != FLOW_RESULT, "healing reopened no result")
	paused = false


# ----------------------------------------------------------------- medkit --

func force_medkit(arena: Node, hit: bool) -> bool:
	# Deterministic: position the run's MEDKIT stream at its next hit / miss.
	# CHANGED CONTRACT (docs/ARCHITECTURE.md "Character base stats"):
	# make_arena runs the Gunslinger (+10 % relative Luck), so the live roll is
	# ONE randf() < 0.55 % (0.5 % base, fractional, never truncated); the
	# probe predicts with the controller's own roll_hits(rng, percent, luck).
	# A hit is rarer now, so the bounded search is longer.
	var rng: RandomNumberGenerator = arena.medkits.rng
	var probe := RandomNumberGenerator.new()
	probe.seed = rng.seed
	probe.state = rng.state
	for attempt in range(40000):
		var at: int = probe.state
		if bool(arena.medkits.call("roll_hits", probe, float(arena.medkits.drop_percent), float(arena.medkits.luck_bonus))) == hit:
			rng.state = at
			return true
	return false


func _test_medkit() -> void:
	var arena: Node = await make_arena()
	var state: RunState = arena.run_state
	var medkits: Node = arena.medkits
	check(medkits != null and medkits.get_parent() == arena.get_node("Controllers")
		and is_equal_approx(float(medkits.drop_percent), 0.5) and near(float(medkits.heal_amount), 25.0),
		"the run composes ONE medkit owner (0.5 %, 25 HP)")
	check(int(medkits.seed_value) != int(arena.coins.seed_value), "its stream is not the Coin stream")
	reset_vitals(arena)
	check(force_medkit(arena, true), "the medkit stream is positioned at a hit")
	var coin_state: int = arena.coins.rng.state
	var coin_probe := RandomNumberGenerator.new()
	coin_probe.seed = arena.coins.rng.seed
	coin_probe.state = coin_state
	# Relative Luck: the Coin channel's own one-draw roll with the run's Luck.
	arena.coins.call("roll_hits", coin_probe, float(arena.coins.luck_bonus))
	var rolls_before: int = medkits.rolls
	var victim := spawn(arena, WALKER, Vector3(3.0, 0.0, 0.0))
	if require(victim != null, "an eligible Walker"):
		victim.set_physics_process(false)
		var death_point := victim.global_position
		victim.take_attributed_hit(1.0e6, DamageSource.PROJECTILE)
		await frames(2)
		check(int(medkits.rolls) == rolls_before + 1 and int(medkits.drops_made) == 1 and medkits.live_count() == 1,
			"ONE roll for the eligible kill; the hit leaves ONE kit")
		check(arena.coins.rng.state == coin_probe.state, "the Coin roll drew exactly its own one number (no shared stream)")
		var record: Dictionary = medkits.model.get_record(medkits.model.area_ids(medkits.area)[0])
		check(Vector2(float(record.pos.x) - death_point.x, float(record.pos.z) - death_point.z).length() < 0.7,
			"the kit lies at the frozen death point (bounds-clamped)")
		# Full health: the kit stays.
		arena.player.global_position = record.pos
		for step in range(6):
			arena.advance_frame(STEP)
		check(medkits.live_count() == 1 and near(state.hp, 100.0) and int(medkits.full_health_skips) > 0,
			"at full health the kit stays on the ground")
		state.hp = 90.0
		arena.advance_frame(STEP)
		check(medkits.live_count() == 0 and near(state.hp, 100.0) and int(medkits.kits_used) == 1,
			"wounded: the kit is taken, the heal is capped at 100")
	# One kit per step; refusals and ineligible deaths.
	reset_vitals(arena)
	var feet: Vector3 = arena.player.global_position
	medkits.model.add_drop(medkits.area, feet + Vector3(0.3, 0.0, 0.0), 25.0)
	medkits.model.add_drop(medkits.area, feet + Vector3(-0.3, 0.0, 0.0), 25.0)
	state.hp = 40.0
	arena.advance_frame(STEP)
	check(near(state.hp, 65.0) and medkits.live_count() == 1, "one kit per step (+25)")
	arena.advance_frame(STEP)
	check(near(state.hp, 90.0) and medkits.live_count() == 0, "the next step takes the next kit")
	var ineligible_before: int = medkits.ineligible_kills
	var unattributed := spawn(arena, WALKER, Vector3(4.0, 0.0, 0.0))
	if require(unattributed != null, "an unattributed death"):
		unattributed.set_physics_process(false)
		var rolls_now: int = medkits.rolls
		unattributed.take_hit(1.0e6)
		await frames(1)
		check(int(medkits.rolls) == rolls_now and int(medkits.ineligible_kills) == ineligible_before + 1,
			"an unattributed death never rolls")
	var removed := spawn(arena, WALKER, Vector3(5.0, 0.0, 0.0))
	if require(removed != null, "a removed Walker"):
		var rolls_now: int = medkits.rolls
		arena.combat.clear_transient_actors(null)
		await frames(1)
		check(int(medkits.rolls) == rolls_now, "a removal is no death: no roll")
	# The area cap through real rolls.
	for index in range(9):
		medkits.model.add_drop(medkits.area, feet + Vector3(10.0 + float(index), 0.0, 0.0), 25.0)
	check(medkits.model.area_count(medkits.area) == 4 and int(medkits.model.cap_refused) >= 1, "4 kits per area; the rest refused")
	reset_vitals(arena)
	check(force_medkit(arena, true), "positioned at another hit")
	var capped := spawn(arena, WALKER, Vector3(-3.0, 0.0, 0.0))
	if require(capped != null, "a Walker at the cap"):
		capped.set_physics_process(false)
		var drops_before: int = medkits.drops_made
		capped.take_attributed_hit(1.0e6, DamageSource.PROJECTILE)
		await frames(1)
		check(int(medkits.drops_made) == drops_before and int(medkits.capped_drops) >= 1, "a roll at the cap is counted, nothing placed")
	arena.toggle_pause()
	var paused_hp := state.hp
	await frames(10)
	check(near(state.hp, paused_hp) and medkits.model.area_count(medkits.area) == 4, "pause: nothing collected, nothing expires")
	arena.toggle_pause()
	arena.finish_run(false, &"test")
	await frames(2)
	check(bool(medkits.is_closed()), "RESULT closes the ledger")
	paused = false


# ------------------------------------------------------------------ oasis --

func _test_oasis() -> void:
	var arena: Node = await make_arena()
	var state: RunState = arena.run_state
	var rewards: OasisRewardModel = arena.oasis.rewards
	var context := {"interval": 0.45, "interval_floor": 0.25, "walk_speed": 8.0, "damage": 100.0, "can_deposit": true,
		"site": arena.player.global_position + Vector3(3.0, 0.0, 0.0), "ground_cure_room": true, "resonance_ready": true,
		"resonance_remaining": 0.0}
	reset_vitals(arena)
	check(not rewards.is_available(&"mend_wounds", state, arena.oasis.blessings, context), "the run's model: not offered at full health")
	state.hp = 55.0
	check(rewards.is_available(&"mend_wounds", state, arena.oasis.blessings, context), "offered when wounded")
	var focus := arena.oasis.rewards.rules.duplicate() as OasisRewardRules
	var weights := {}
	for option in OasisRewardRules.INSTANT_OPTIONS:
		weights[option] = 0.0
	weights[&"mend_wounds"] = 100.0
	focus.option_weights = weights
	var model := OasisRewardModel.new(focus, 21)
	var token := model.create_offer(state, arena.oasis.blessings, context)
	check(model.option_ids().has(&"mend_wounds"), "a draw offers it")
	var result := model.claim(token, &"mend_wounds", state, arena.oasis.blessings, context, {})
	arena.refresh_hud()
	check(bool(result.get("ok", false)) and near(state.hp, 80.0), "the claim heals 25 HP on the run's RunState")
	check(String(arena.hud.get_health_text()) == "Health: 80 / 100", "the HUD shows the healed value")
	check(not state.is_infected() and state.cures == 0, "no infection or Cure change")
