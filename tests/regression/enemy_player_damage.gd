extends SceneTree

# ---------------------------------------------------------------------------
# ENEMY PLAYER DAMAGE: the shipped player-HP damage of the ordinary enemy
# attacks (docs/HEALTH_DAMAGE.md "Hostile profiles") from the primary data
# through the frozen AttackContext to the HP actually debited by
# RunState.apply_player_hit. Headless, no gameplay scene, no autoload use.
#
#   profiles   every target profile: the AUTHORED hp_damage in the .tres, the
#              sanitized copy the actors use (no clamp changes it), infects
#              and attack_key; the two hostile flights stay interceptable
#   preserved  what this balance never touches: timings, ranges, flight
#              tuning, charge enemy damage / shoves / stagger, movement speed,
#              knockback resistance, the run rules (two second immunity,
#              infection, medkits) and every boss / boss hazard profile
#   frozen     the AttackContext each production path builds (melee, charge,
#              specialist strike, hazard field, HostileProjectiles launch)
#              carries the new HP and the unchanged infection flag; a later
#              write is refused
#   actual     the real RunState decision per profile: exact HP debit at 0 %
#              armour, infection only for infecting profiles, the ONE global
#              immunity refusing hits until exactly two seconds have passed,
#              a second accepted hit (WORSENED for infecting profiles), the
#              10 % armour reduction (raw vs dealt statistics) and a carried
#              Cure (stops only the infection, never the HP damage)
#   lethal     hits-to-kill from 100 HP at the new values (a carried Cure
#              before every hit keeps the infection out of it): the lethal
#              hit is HIT_KILLED at actual zero and never spends a Cure
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a section
# below its minimum fails as "FAIL: SECTION INCOMPLETE". Every minimum equals
# the section's full, unconditional check count. Summary:
# "ENEMY PLAYER DAMAGE checks=164 failures=0 sections=5/5" (163 + teardown).
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/enemy_player_damage.gd
# Production scripts are loaded at runtime only (after startup), never
# preloaded or used as type annotations; the real input / locale / audio /
# progress files are compared by SHA-256.
# ---------------------------------------------------------------------------

const RUN_STATE_SCRIPT := "res://scripts/run/run_state.gd"
const ATTACK_CONTEXT_SCRIPT := "res://scripts/combat/attack_context.gd"
const HOSTILE_POOL_SCRIPT := "res://scripts/combat/hostile_projectiles.gd"
const RUN_RULES := "res://data/run/standard_run_rules.tres"
const WALKER := "res://data/enemies/walker.tres"
const RUNNER := "res://data/enemies/runner.tres"
const TANK := "res://data/enemies/tank.tres"
const SCARAB := "res://data/enemies/scarab.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const JACKAL := "res://data/enemies/jackal.tres"
const VULTURE := "res://data/enemies/carrion_vulture.tres"
const SCORPION := "res://data/enemies/burrowing_scorpion.tres"
const REAPER := "res://data/enemies/demi_reaper.tres"
const ABOMINATION := "res://data/bosses/dune_abomination.tres"
const SAINT := "res://data/bosses/thirsting_saint.tres"
const ESCALATION := "res://data/bosses/dune_abomination_escalation.tres"
const PURSUER_TUNING := "res://data/bosses/gravebound_pursuer_tuning.tres"
const GRAVEKEEPER_TUNING := "res://data/bosses/gravekeeper_tuning.tres"
const BOSS_SLAM := "res://data/hazards/boss_slam.tres"
const BOSS_PULSE := "res://data/hazards/boss_pulse.tres"
const SAINT_POOL := "res://data/hazards/saint_pool.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"profiles": 35, "preserved": 17, "frozen": 12, "actual": 77, "lethal": 22}
# AttackContext teams (attack_context.gd), mirrored as plain ints.
const TEAM_ENEMY := 2
const TEAM_ENVIRONMENT := 3

# One row per target profile:
# [label, enemy data, module property, attack key, player HP, infects, path kind,
#  HP dealt at 10 % armour, accepted hits from 100 HP to actual zero].
# Path kind: "melee" / "charge" / "special" (an enemy-owned strike context),
# "flight" (HostileProjectiles launch) or "hazard" (an environment field).
# Previous values: Walker melee 15, flesh 10, Runner 12, spit / poison 10,
# Scarab 10, Vulture / Scorpion 20, Jackal 25, Tank 30, Demi Reaper 22.
const PROFILES := [
	["Walker melee", WALKER, "melee_attack", &"walker_melee", 25.0, true, "melee", 22.5, 4],
	["Walker flesh throw", WALKER, "flesh_throw", &"walker_flesh_throw", 15.0, true, "flight", 13.5, 7],
	["Runner double claw", RUNNER, "melee_attack", &"runner_double_claw", 20.0, true, "melee", 18.0, 5],
	["Bloated spit", BLOATED, "spit_attack", &"bloated_spit", 15.0, true, "flight", 13.5, 7],
	["Bloated death poison", BLOATED, "death_hazard", &"bloated_death_poison", 15.0, true, "hazard", 13.5, 7],
	["Scarab bite", SCARAB, "melee_attack", &"scarab_bite", 15.0, false, "melee", 13.5, 7],
	["Carrion Vulture dive", VULTURE, "special_attack", &"vulture_dive", 30.0, false, "special", 27.0, 4],
	["Burrowing Scorpion eruption", SCORPION, "special_attack", &"scorpion_eruption", 30.0, false, "special", 27.0, 4],
	["Jackal charge", JACKAL, "charge_attack", &"jackal_charge", 35.0, false, "charge", 31.5, 3],
	["Tank arm slam", TANK, "melee_attack", &"tank_arm_slam", 45.0, true, "melee", 40.5, 3],
	["Demi-mutated Reaper lunge", REAPER, "charge_attack", &"demi_reaper_lunge", 35.0, false, "charge", 31.5, 3],
]

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var run_state_script: GDScript = null
var context_script: GDScript = null
var pool_script: GDScript = null
var rules: Resource = null
var codes := {}


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func near(a: float, b: float, tolerance: float = 0.0001) -> bool:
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
	var stamps := _file_stamps()
	# Runtime loads after startup (no preload, no class annotations).
	run_state_script = load(RUN_STATE_SCRIPT) as GDScript
	context_script = load(ATTACK_CONTEXT_SCRIPT) as GDScript
	pool_script = load(HOSTILE_POOL_SCRIPT) as GDScript
	rules = load(RUN_RULES) as Resource
	codes = run_state_script.get_script_constant_map() if run_state_script != null else {}
	begin_section("profiles")
	_test_profiles()
	end_section()
	begin_section("preserved")
	_test_preserved()
	end_section()
	begin_section("frozen")
	_test_frozen()
	end_section()
	begin_section("actual")
	_test_actual()
	end_section()
	begin_section("lethal")
	_test_lethal()
	end_section()
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.2, true, false, true).timeout
	print("ENEMY PLAYER DAMAGE checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


# ---------------------------------------------------------------- helpers --

func code(name: String) -> StringName:
	return StringName(codes.get(name, &"missing"))


func definition_of(path: String) -> Resource:
	return load(path) as Resource


func module_of(row: Array) -> Resource:
	# The AUTHORED module exactly as stored in the enemy's data file.
	var definition := definition_of(String(row[1]))
	if definition == null:
		return null
	return definition.get(String(row[2])) as Resource


func clean_module(row: Array) -> Resource:
	# The sanitized private copy the actors and pools work with.
	var module := module_of(row)
	if module == null or not module.has_method(&"sanitized"):
		return null
	return module.call(&"sanitized") as Resource


func fresh_state(max_hp: float, armour: float) -> RefCounted:
	# A real RunState from the shipped rules, bound once like a run start.
	var state := run_state_script.new(rules) as RefCounted
	state.call(&"bind_character_stats", max_hp, armour, 0.0)
	return state


func hit_with(state: RefCounted, damage: float, infects: bool) -> StringName:
	return StringName(state.call(&"apply_player_hit", damage, infects))


func hp_of(state: RefCounted) -> float:
	return float(state.get(&"hp"))


func profile_damage(row: Array) -> float:
	var clean := clean_module(row)
	return float(clean.get(&"hp_damage")) if clean != null else 0.0


func profile_infects(row: Array) -> bool:
	var clean := clean_module(row)
	return bool(clean.get(&"infects")) if clean != null else false


func raw(path: String, module_name: String) -> Resource:
	var definition := definition_of(path)
	if definition == null:
		return null
	return definition.get(module_name) as Resource


func values_match(resource: Resource, expected: Dictionary) -> bool:
	if resource == null:
		return false
	for key: String in expected:
		var value: Variant = resource.get(key)
		if value == null or not near(float(value), float(expected[key])):
			return false
	return true


# --------------------------------------------------------------- profiles --

func _test_profiles() -> void:
	for row: Array in PROFILES:
		var label := String(row[0])
		var module := module_of(row)
		var clean := clean_module(row)
		var expected := float(row[4])
		check(module != null and near(float(module.get(&"hp_damage")), expected),
			"%s: the primary data authors %.0f player HP" % [label, expected])
		check(clean != null and near(float(clean.get(&"hp_damage")), expected),
			"%s: the sanitized copy keeps exactly %.0f HP (no bound clips it)" % [label, expected])
		check(clean != null and bool(clean.get(&"infects")) == bool(row[5]) and StringName(clean.get(&"attack_key")) == row[3],
			"%s: infects = %s and key %s unchanged" % [label, str(row[5]), String(row[3])])
	var flesh := clean_module(PROFILES[1])
	check(flesh != null and bool(flesh.get(&"interceptable")), "the Walker flesh ball stays interceptable")
	var spit := clean_module(PROFILES[3])
	check(spit != null and bool(spit.get(&"interceptable")), "the Bloated spit stays interceptable")


# -------------------------------------------------------------- preserved --

func _test_preserved() -> void:
	check(values_match(raw(WALKER, "melee_attack"), {"windup_seconds": 0.55, "active_seconds": 0.14, "recovery_seconds": 0.6,
		"cooldown_seconds": 0.65, "reach": 1.15, "arc_degrees": 75.0}), "Walker melee timeline and geometry unchanged")
	var runner := raw(RUNNER, "melee_attack")
	check(values_match(runner, {"windup_seconds": 0.23, "active_seconds": 0.32, "recovery_seconds": 0.5,
		"cooldown_seconds": 0.45, "reach": 1.05}) and (runner.get(&"hit_windows") as PackedVector2Array).size() == 2,
		"Runner double claw timeline, reach and two hit windows unchanged")
	check(values_match(raw(TANK, "melee_attack"), {"windup_seconds": 0.85, "active_seconds": 0.2, "recovery_seconds": 0.9,
		"cooldown_seconds": 0.9, "reach": 1.95, "arc_degrees": 135.0}), "Tank arm slam timeline and geometry unchanged")
	check(values_match(raw(SCARAB, "melee_attack"), {"windup_seconds": 0.35, "active_seconds": 0.16, "recovery_seconds": 0.4,
		"cooldown_seconds": 0.55, "lunge_distance": 0.7, "lunge_seconds": 0.16}), "Scarab bite timeline and lunge unchanged")
	check(values_match(raw(WALKER, "flesh_throw"), {"min_blocked_seconds": 1.5, "warning_seconds": 0.65, "cooldown_seconds": 8.0,
		"speed": 7.0, "max_range": 6.5}), "Walker flesh throw (blocked trigger, warning, cooldown, flight) unchanged")
	check(values_match(raw(BLOATED, "spit_attack"), {"warning_seconds": 0.9, "cooldown_seconds": 7.0, "speed": 6.0,
		"max_range": 7.0}) and values_match(raw(BLOATED, "death_hazard"), {"radius": 2.2}),
		"Bloated spit tuning and death puddle radius unchanged")
	check(values_match(raw(VULTURE, "special_attack"), {"strike_seconds": 0.18, "cooldown_seconds": 3.2}),
		"Carrion Vulture strike window and cooldown unchanged")
	check(values_match(raw(SCORPION, "special_attack"), {"warning_seconds": 1.0, "strike_radius": 1.7, "recovery_seconds": 1.8,
		"cooldown_seconds": 4.0, "max_concurrent": 2}), "Burrowing Scorpion warning, radius, recovery, cooldown and budget unchanged")
	check(values_match(raw(JACKAL, "charge_attack"), {"circle_speed": 4.6, "charge_speed": 14.0, "telegraph_seconds": 0.7,
		"stagger_knockback": 2.5, "enemy_shove_distance": 0.8, "enemy_shove_seconds": 0.2, "enemy_damage": 0.0}),
		"Jackal charge timing, stagger, enemy shove and ZERO enemy damage unchanged")
	check(values_match(raw(REAPER, "charge_attack"), {"telegraph_seconds": 0.7, "charge_speed": 11.0, "charge_distance": 4.0,
		"recover_seconds": 1.0, "cooldown_seconds": 2.0, "stagger_knockback": 3.0, "max_concurrent_attackers": 3,
		"enemy_shove_distance": 0.0, "enemy_damage": 0.0}), "Demi Reaper lunge timing, stagger and ZERO enemy damage unchanged")
	# The Scarab alone was retuned (4.8 -> 6.5 m/s base); every other speed is unchanged.
	var speeds := {WALKER: 2.0, RUNNER: 3.5, TANK: 1.2, SCARAB: 6.5, BLOATED: 1.0, JACKAL: 5.5, VULTURE: 4.6, SCORPION: 2.4,
		REAPER: 3.6}
	var speeds_kept := true
	for path: String in speeds:
		speeds_kept = speeds_kept and values_match(definition_of(path), {"movement_speed": float(speeds[path])})
	check(speeds_kept, "every rebalanced enemy keeps its movement speed")
	var resistances := {BLOATED: 0.4, SCORPION: 0.3, REAPER: 0.3, SCARAB: 0.2}
	var resistance_kept := true
	for path: String in resistances:
		resistance_kept = resistance_kept and values_match(definition_of(path), {"knockback_resistance": float(resistances[path])})
	check(resistance_kept, "knockback resistances unchanged")
	check(values_match(rules, {"hit_immunity_seconds": 2.0, "extra_hit_penalty_seconds": 5.0, "infection_seconds": 30.0,
		"player_max_hp": 100.0, "medkit_heal_hp": 25.0, "medkit_drop_percent": 0.5}),
		"run rules unchanged: two second immunity, infection timing, 100 HP, medkit heal and drop rate")
	var abomination := definition_of(ABOMINATION)
	var saint := definition_of(SAINT)
	var abomination_patterns: Array = []
	if abomination != null:
		abomination_patterns.assign(abomination.get(&"patterns") as Array)
	var saint_patterns: Array = []
	if saint != null:
		saint_patterns.assign(saint.get(&"patterns") as Array)
	check(not abomination_patterns.is_empty() and values_match(abomination_patterns[0] as Resource, {"hp_damage": 40.0})
		and not saint_patterns.is_empty() and values_match(saint_patterns[0] as Resource, {"hp_damage": 40.0})
		and values_match(definition_of(ESCALATION), {"quake_hp_damage": 40.0}),
		"boss charges and the grave quake keep 40 HP")
	check(values_match(definition_of(BOSS_SLAM), {"hp_damage": 40.0}) and values_match(definition_of(BOSS_PULSE), {"hp_damage": 30.0})
		and values_match(definition_of(SAINT_POOL), {"hp_damage": 30.0}), "boss hazards keep 40 / 30 / 30 HP")
	check(values_match(definition_of(PURSUER_TUNING), {"cleave_hp_damage": 30.0, "furrow_hp_damage": 30.0, "ring_hp_damage": 30.0}),
		"the Pursuer keeps 30 HP per attack")
	check(values_match(definition_of(GRAVEKEEPER_TUNING), {"shovel_hp_damage": 30.0, "portal_hp_damage": 25.0, "gate_hp_damage": 20.0}),
		"the Gravekeeper keeps 30 / 25 / 20 HP")


# ----------------------------------------------------------------- frozen --

func _test_frozen() -> void:
	var holder := Node.new()
	var tank_context: RefCounted = null
	for row: Array in PROFILES:
		var label := String(row[0])
		var clean := clean_module(row)
		var kind := String(row[6])
		var context: RefCounted = null
		if clean != null and context_script != null and pool_script != null:
			var damage := float(clean.get(&"hp_damage"))
			var infects := bool(clean.get(&"infects"))
			var key := StringName(clean.get(&"attack_key"))
			if kind == "flight":
				# The default-path launch freezes the module's own fields.
				context = pool_script.call(&"profile_context", holder, clean) as RefCounted
			elif kind == "hazard":
				# A hazard field's ENVIRONMENT context (infectious_puddle.gd).
				context = context_script.new(TEAM_ENVIRONMENT, holder.get_instance_id(), 0, 0, infects, false, &"", key, null,
					damage) as RefCounted
			else:
				# Melee combo, charge telegraph and specialist strike contexts.
				context = context_script.new(TEAM_ENEMY, holder.get_instance_id(), 1, 0, infects, false, &"", key, null,
					damage) as RefCounted
		if StringName(row[3]) == &"tank_arm_slam":
			tank_context = context
		check(context != null and near(float(context.get(&"hp_damage")), float(row[4])) and bool(context.get(&"infects")) == bool(row[5])
			and bool(context.call(&"affects_player")) and StringName(context.call(&"hostile_attack_key")) == row[3]
			and bool(context.call(&"may_be_intercepted")) == (kind == "flight"),
			"%s: the frozen context carries %.0f HP, infects = %s, key and interception unchanged" % [label, float(row[4]),
			str(row[5])])
	if tank_context != null:
		tank_context.set(&"hp_damage", 99.0)
	check(tank_context != null and near(float(tank_context.get(&"hp_damage")), 45.0) and int(tank_context.get(&"writes_refused")) >= 1,
		"a frozen 45 HP context refuses a later write")
	holder.free()


# ----------------------------------------------------------------- actual --

func _test_actual() -> void:
	var immune := code("HIT_IMMUNE")
	for row: Array in PROFILES:
		var label := String(row[0])
		var damage := profile_damage(row)
		var infects := profile_infects(row)
		var expected := float(row[4])
		var armoured := float(row[7])
		var infecting := bool(row[5])
		var first_code := code("HIT_INFECTED") if infecting else code("HIT_DAMAGED")
		# Unarmoured (100 HP, armour 0).
		var state := fresh_state(100.0, 0.0)
		check(hit_with(state, damage, infects) == first_code and near(hp_of(state), 100.0 - expected),
			"%s: the accepted hit debits exactly %.0f HP (%s)" % [label, expected, String(first_code)])
		check(bool(state.call(&"is_infected")) == infecting and int(state.get(&"cures")) == 0,
			"%s: infection only for an infecting profile (%s)" % [label, str(infecting)])
		var after_first := hp_of(state)
		check(hit_with(state, damage, infects) == immune and near(hp_of(state), after_first),
			"%s: an immediate second hit is refused by the global immunity" % label)
		state.call(&"advance", 1.99)
		check(hit_with(state, damage, infects) == immune and near(hp_of(state), after_first),
			"%s: still refused 1.99 s later (two second immunity)" % label)
		state.call(&"advance", 0.02)
		var second_code := code("HIT_WORSENED") if infecting else code("HIT_DAMAGED")
		check(hit_with(state, damage, infects) == second_code and near(hp_of(state), 100.0 - 2.0 * expected),
			"%s: after two seconds the next hit is accepted (%s, %.0f HP total)" % [label, String(second_code), 2.0 * expected])
		# 10 % armour (120 HP), raw vs dealt.
		var guarded := fresh_state(120.0, 0.10)
		check(hit_with(guarded, damage, infects) == first_code and near(hp_of(guarded), 120.0 - armoured)
			and near(float(guarded.get(&"last_hit_incoming_hp")), expected) and near(float(guarded.get(&"last_hit_dealt_hp")), armoured),
			"%s: 10 %% armour deals %.1f of the raw %.0f HP" % [label, armoured, expected])
		# A carried Cure stops only the infection.
		var carried := fresh_state(120.0, 0.10)
		carried.set(&"cures", 1)
		var cured_code := code("HIT_CURED") if infecting else code("HIT_DAMAGED")
		check(hit_with(carried, damage, infects) == cured_code and int(carried.get(&"cures")) == (0 if infecting else 1)
			and not bool(carried.call(&"is_infected")) and near(hp_of(carried), 120.0 - armoured),
			"%s: with a carried Cure (%s) the armoured HP damage still lands" % [label, String(cured_code)])


# ----------------------------------------------------------------- lethal --

func _test_lethal() -> void:
	var killed := code("HIT_KILLED")
	for row: Array in PROFILES:
		var label := String(row[0])
		var damage := profile_damage(row)
		var infects := profile_infects(row)
		var expected_hits := int(row[8])
		var state := fresh_state(100.0, 0.0)
		var hits := 0
		var last := &""
		while hits < 20:
			# A carried Cure before every hit keeps the infection countdown out
			# of the count, so only the HP decides.
			state.set(&"cures", 1)
			last = hit_with(state, damage, infects)
			hits += 1
			if last == killed:
				break
			state.call(&"advance", 2.0)
		check(hits == expected_hits and last == killed and near(hp_of(state), 0.0) and bool(state.call(&"is_health_defeat")),
			"%s: %d accepted hits take 100 HP to actual zero (took %d, %s)" % [label, expected_hits, hits, String(last)])
		check(int(state.get(&"hits_taken")) == expected_hits
			and int(state.get(&"cures_used")) == ((expected_hits - 1) if bool(row[5]) else 0) and int(state.get(&"cures")) == 1,
			"%s: only the non-lethal infecting hits used a Cure; the lethal hit spends none" % label)
