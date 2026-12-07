extends SceneTree

# ---------------------------------------------------------------------------
# DRAGON BREATH DAMAGE FIXTURE: a deterministic NONE-versus-Dragon-Breath
# measurement in the REAL Arena. For every scenario the SAME Scattergunner
# build, the SAME enemies (definition, director health multiplier, position,
# standing still), the SAME seeds and the SAME firing cadence (one real
# trigger every live attack interval for 8 s, aim fixed) run twice: once
# with No Ultimate and once with Dragon Breath activated at t = 0. Both runs
# are measured for 11.5 s (8 s of fire + the burn linger).
#
# Nothing is faked: damage is the enemies' REAL health loss read every
# physics step (a corpse keeps its last value), burn damage is the enemies'
# own burn_damage_taken (ULTIMATE_BURN ticks only), kills are the Arena's
# accepted kill pipeline, causes are recorded from each enemy's `defeated`
# signal. Enemy HP is never lowered; the only health scaling is the
# director's own late-game multiplier for the late scenarios.
#
# SCENARIOS
#   clustered_survivors  9 durable Tanks (x20 HP) in a 3x3 cluster at 3-4.6 m:
#                        burns can actually tick for the whole window
#   clustered_kill       12 Tanks (x1.5 HP) in a 3x4 cluster: kills and TTK
#   sparse               6 Tanks (x3 HP) 3 m apart: spreads rarely find anyone
#   late_endless         minute 10:10, Insight 2, level 5000, a maxed late
#                        Shotgunner build, 24 Walkers/Tanks at the director's
#                        late health multiplier in a cluster
#   late_crowd_240       the same late build and multiplier against the full
#                        240-enemy live cap (unchanged) on a 1.2 m grid
#
# OUTPUT (stdout)
#   "DAMAGE scenario=<s> mode=<none|dragon> ..." per run: enemies, total HP,
#   total / non-burn / burn damage, kills (by cause, and for Dragon whether
#   the victim burned as primary or secondary), TTK 50 % / 100 %, kills at
#   8 s and 11.5 s, triggers, and for Dragon every ignition / spread / death
#   burst / refusal counter.
#   "COMPARE scenario=<s> ..." per scenario: total ratio, burn share, kill
#   and TTK deltas.
#   "DRAGON DAMAGE FIXTURE scenarios=N checks=N failures=M"
# Checks only assert identical setups, the absence of burn damage without
# the Ultimate, REAL additional burn damage in the clustered survivor case
# and the documented bounds; every balance number is REPORTED, not judged.
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/dragon_breath_damage.gd
# All four persistence leases; real files compared by SHA-256.
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const Mastery := preload("res://scripts/ultimates/mastery_rules.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const SCATTERGUNNER := 2
const FIRE_SECONDS := 8.0
const MEASURE_SECONDS := 11.5
const LATE_ELAPSED := 610.0
const HIGH_LEVEL := 5000
const LATE_SKILLS: Array[StringName] = [&"shrapnel_charge", &"fast_pump", &"extra_pellets", &"tight_choke", &"stopping_power"]
const SCENARIOS := ["clustered_survivors", "clustered_kill", "sparse", "late_endless", "late_crowd_240"]

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var _causes: Dictionary = {}
var _burn_kind: Dictionary = {}
var _dragon: RefCounted = null


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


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
	var completed := 0
	for scenario: String in SCENARIOS:
		var none: Dictionary = await _run(scenario, false)
		var dragon: Dictionary = await _run(scenario, true)
		_compare(scenario, none, dragon)
		completed += 1
	gi._on_keyboard_mouse_activity()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	check(completed == SCENARIOS.size(), "every scenario ran")
	await create_timer(0.3, true, false, true).timeout
	print("DRAGON DAMAGE FIXTURE scenarios=%d checks=%d failures=%d" % [completed, checks, failures])
	quit(0 if failures == 0 and completed == SCENARIOS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


# --------------------------------------------------------------- setup --

func _arena(dragon: bool) -> Node:
	gp.end_debug_lease()
	gp.begin_debug_lease()
	if dragon:
		gp.get_profile().add_counter(Mastery.counter_key(&"scattergunner"), Mastery.threshold(Catalog.SECOND_UNLOCK_LEVEL))
	session.selected_character = SCATTERGUNNER
	session.selected_mode = 0
	session.set_ultimate(SCATTERGUNNER, &"dragon_breath" if dragon else &"")
	paused = false
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["spawn_seed", "upgrade_seed", "area_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 7373)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e9
	arena.combat.clear_transient_actors(null)
	# Isolation: the per-frame run loop (clock, boss schedule, encounters,
	# oases, director) is held in BOTH modes, so a minute-10 boss or event can
	# never join one measurement. The physics step (contacts, weapon effects,
	# the Ultimate) and the kill pipeline are untouched.
	arena.set_process(false)
	var rng := RandomNumberGenerator.new()
	rng.seed = 31337
	(arena.player as Node).set("combat_rng", rng)
	gi._on_pad_activity(4)
	arena.player.stick_aim_direction = Vector3.RIGHT
	await physics_frame
	await physics_frame
	return arena


func _late_build(arena: Node) -> void:
	arena.elapsed_time = LATE_ELAPSED
	arena.run_state.level = HIGH_LEVEL
	arena.run_state.insight.set_rank(2)
	for skill: StringName in LATE_SKILLS:
		for rank in range(6):
			if not bool(arena.player.apply_upgrade(skill)):
				break


func _layout(scenario: String, arena: Node) -> Array:
	# [definition path, health multiplier, offset] per enemy; identical for
	# both modes because the multiplier is read from the same director curve.
	var late_hp := float(arena.director.model.health_multiplier(LATE_ELAPSED))
	var list: Array = []
	match scenario:
		"clustered_survivors":
			for gx in range(3):
				for gz in range(3):
					list.append([TANK, 20.0, Vector3(3.0 + gx * 0.8, 0.0, -0.8 + gz * 0.8)])
		"clustered_kill":
			for gx in range(3):
				for gz in range(4):
					list.append([TANK, 1.5, Vector3(3.0 + gx * 0.8, 0.0, -1.2 + gz * 0.8)])
		"sparse":
			# Inside the pellet cone (+-25 degrees, ~9 m) but 2.7-4.8 m apart.
			for offset: Vector3 in [Vector3(3.0, 0.0, 0.0), Vector3(5.5, 0.0, 2.4), Vector3(5.5, 0.0, -2.4),
					Vector3(8.0, 0.0, 0.0), Vector3(8.0, 0.0, 3.5), Vector3(8.0, 0.0, -3.5)]:
				list.append([TANK, 3.0, offset])
		"late_endless":
			for gx in range(4):
				for gz in range(6):
					var path := TANK if (gx + gz) % 3 == 0 else WALKER
					list.append([path, late_hp, Vector3(3.0 + gx * 0.9, 0.0, -2.25 + gz * 0.9)])
		_:
			for gx in range(-9, 10):
				for gz in range(-9, 10):
					if list.size() >= 240:
						break
					var offset := Vector3(float(gx) * 1.2, 0.0, float(gz) * 1.2)
					if offset.length() < 1.3:
						continue
					list.append([TANK if list.size() % 5 == 0 else WALKER, late_hp, offset])
	return list


func _on_defeated(enemy: Node3D) -> void:
	var key := enemy.get_instance_id()
	_causes[key] = int(enemy.get("death_cause"))
	if _dragon != null:
		var burn: Dictionary = _dragon.call("burn_of", enemy)
		_burn_kind[key] = "none" if burn.is_empty() else ("secondary" if bool(burn.get("inherited", false)) else "primary")


# ----------------------------------------------------------------- run --

func _run(scenario: String, dragon: bool) -> Dictionary:
	var arena: Node = await _arena(dragon)
	var late := scenario.begins_with("late")
	if late:
		_late_build(arena)
	var hero: Node3D = arena.player
	var layout := _layout(scenario, arena)
	var tracked: Array[Node3D] = []
	var total_hp := 0.0
	_causes.clear()
	_burn_kind.clear()
	for entry: Array in layout:
		var enemy: Node3D = arena.director.spawn_definition(load(String(entry[0])), {"health_multiplier": float(entry[1]),
			"xp_reward": 1}, hero.global_position + (entry[2] as Vector3))
		if enemy == null:
			continue
		enemy.set("movement_speed", 0.0)
		enemy.connect(&"defeated", _on_defeated)
		tracked.append(enemy)
	await physics_frame
	await physics_frame
	for enemy in tracked:
		total_hp += float(enemy.get("max_health"))
	var ids: Array[int] = []
	for enemy in tracked:
		ids.append(enemy.get_instance_id())
	var controller: Node = arena.ultimates
	_dragon = null
	if dragon:
		controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
		check(bool(controller.request_activation()), "%s: Dragon Breath activated" % scenario)
		_dragon = controller.effect
	var kills_start: int = arena.kill_count
	var lost := {}
	var burned := {}
	var died_at := {}
	var kills_at_fire_end := 0
	var triggers := 0
	var fire_timer := 0.0
	var max_burns := 0
	var dt := 1.0 / float(Engine.physics_ticks_per_second)
	var total_steps := steps(MEASURE_SECONDS)
	for step in range(total_steps):
		var now := float(step) * dt
		fire_timer -= dt
		if now < FIRE_SECONDS and fire_timer <= 0.0:
			arena.player.shot_cooldown = 0.0
			arena.player._perform_attack(Vector3.RIGHT)
			triggers += 1
			fire_timer = float(arena.player.get_attack_interval())
		await physics_frame
		for index in range(tracked.size()):
			var enemy: Node3D = tracked[index]
			var key: int = ids[index]
			if not is_instance_valid(enemy):
				if not died_at.has(key) and _causes.has(key):
					died_at[key] = now
				continue
			lost[key] = float(enemy.get("max_health")) - float(enemy.get("health"))
			burned[key] = float(enemy.get("burn_damage_taken"))
			if bool(enemy.get("is_dead")) and not died_at.has(key):
				died_at[key] = now
		if _dragon != null:
			max_burns = maxi(max_burns, int(_dragon.call("burn_count")))
		if now < FIRE_SECONDS:
			kills_at_fire_end = int(arena.kill_count) - kills_start
	var total := 0.0
	var burn := 0.0
	for key: int in lost:
		total += float(lost[key])
		burn += float(burned.get(key, 0.0))
	var times: Array[float] = []
	for key: int in died_at:
		times.append(float(died_at[key]))
	times.sort()
	var count := tracked.size()
	var ttk50 := times[ceili(count * 0.5) - 1] if count > 0 and times.size() >= ceili(count * 0.5) else -1.0
	var ttk100 := times[count - 1] if count > 0 and times.size() >= count else -1.0
	var by_cause := {}
	for key: int in _causes:
		var cause := int(_causes[key])
		by_cause[cause] = int(by_cause.get(cause, 0)) + 1
	var by_burn := {"primary": 0, "secondary": 0, "none": 0}
	for key: int in _burn_kind:
		by_burn[String(_burn_kind[key])] = int(by_burn.get(String(_burn_kind[key]), 0)) + 1
	var result := {"scenario": scenario, "mode": "dragon" if dragon else "none", "enemies": count, "total_hp": total_hp,
		"total": total, "non_burn": total - burn, "burn": burn, "kills": int(arena.kill_count) - kills_start,
		"kills_at_8s": kills_at_fire_end, "ttk50": ttk50, "ttk100": ttk100, "triggers": triggers,
		"kills_projectile": int(by_cause.get(DamageSource.PROJECTILE, 0)),
		"kills_burn": int(by_cause.get(DamageSource.ULTIMATE_BURN, 0)), "kills_other": 0,
		"victims_primary_burning": int(by_burn.primary), "victims_secondary_burning": int(by_burn.secondary),
		"reference_d": float(controller.reference_damage()), "late_hp_multiplier": float(arena.director.model.health_multiplier(LATE_ELAPSED))}
	result["kills_other"] = int(result.kills) - int(result.kills_projectile) - int(result.kills_burn)
	if _dragon != null:
		var snap: Dictionary = _dragon.call("snapshot")
		for field: String in ["primary_ignitions", "lethal_ignitions", "ignitions", "trigger_cap_hits", "spreads_queued",
				"spread_applied", "deaths_queued", "deaths_resolved", "death_spread_applied", "death_spread_fresh",
				"secondary_deaths", "burns_overflowed", "spread_overflowed", "death_overflowed", "ledger_refusals",
				"burn_ticks", "burn_ticks_skipped", "max_burns_seen", "max_queue_seen", "max_spread_queries_step"]:
			result[field] = snap.get(field, 0)
		check(max_burns <= 32 and int(snap.get("max_queue_seen", 0)) <= 24 and int(snap.get("max_spread_queries_step", 0)) <= 4,
			"%s: Dragon Breath bounds held (burns %d)" % [scenario, max_burns])
		check(int(snap.get("death_duplicates", 0)) == 0, "%s: no duplicate death notification" % scenario)
	else:
		check(burn == 0.0, "%s: no burn damage without the Ultimate" % scenario)
	var line := "DAMAGE"
	for field: String in result.keys():
		var value: Variant = result[field]
		line += " %s=%s" % [field, ("%.3f" % float(value)) if value is float else str(value)]
	print(line)
	_dragon = null
	return result


func _compare(scenario: String, none: Dictionary, dragon: Dictionary) -> void:
	check(int(none.enemies) == int(dragon.enemies) and is_equal_approx(float(none.total_hp), float(dragon.total_hp)),
		"%s: identical enemies and HP in both modes (%d / %.1f)" % [scenario, int(none.enemies), float(none.total_hp)])
	check(int(none.triggers) == int(dragon.triggers), "%s: identical firing cadence (%d triggers)" % [scenario, int(none.triggers)])
	var ratio := float(dragon.total) / maxf(float(none.total), 0.0001)
	var share := float(dragon.burn) / maxf(float(dragon.total), 0.0001)
	print("COMPARE scenario=%s total_none=%.3f total_dragon=%.3f ratio=%.3f burn=%.3f burn_share=%.3f kills_none=%d kills_dragon=%d kills8_none=%d kills8_dragon=%d ttk50_none=%.2f ttk50_dragon=%.2f ttk100_none=%.2f ttk100_dragon=%.2f" % [
		scenario, float(none.total), float(dragon.total), ratio, float(dragon.burn), share, int(none.kills), int(dragon.kills),
		int(none.kills_at_8s), int(dragon.kills_at_8s), float(none.ttk50), float(dragon.ttk50), float(none.ttk100),
		float(dragon.ttk100)])
	if scenario == "clustered_survivors":
		check(float(dragon.burn) > 0.0 and int(dragon.get("burn_ticks", 0)) > 0, "%s: the burns really ticked (%.3f)" % [scenario, float(dragon.burn)])
		check(float(dragon.total) > float(none.total), "%s: Dragon Breath dealt REAL additional damage (ratio %.3f)" % [scenario, ratio])
	if scenario == "late_crowd_240":
		check(int(dragon.enemies) == 240, "%s: the full unchanged live cap of 240" % scenario)
