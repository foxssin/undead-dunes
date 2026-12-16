extends SceneTree

# ---------------------------------------------------------------------------
# ULTIMATE PLAYTEST REWORK: the user-authorised playtest changes through
# REAL composed arenas (real Player trigger/attack/dash code, real bullets
# and their collisions, real physics frames, the Arena's ONE accepted-kill
# pipeline, the real CombatController contact judge, GameAudio's real voice
# pool, all four persistence leases). Headless.
#
#   (Ultimate pixel-art pass, user-authorised, revised sun_lance, crossfire and harvest; the
#   changed expectations carry CHANGED CONTRACT comments in their sections.)
#   sun_lance        real 5 s uptime sampled every physics step, 60 volleys /
#                    300 real shots, at least 20 D after 2.5 s, 40 D at 5 s
#   crossfire        instant hitscan geometry (pellet lines, six perpendicular
#                    layers), pause freezes the tracers, per-trigger ledger and
#                    12 x 0.3 D budget on a real crowd (nearest first), walls
#                    stop pellets and layers, one volley per trigger, nothing
#                    recursive
#   dragon_ignition  3 primaries per real trigger max, immediate spread to 2,
#                    inherited burns never queue, once-only immediate ledger,
#                    an inherited->primary upgrade queues once
#   dragon_death     burn death (fresh-first death burst of 3), external
#                    killing blow, duplicate notification, secondary death
#                    (no recursion), lethal first hit through a REAL pellet,
#                    removal is no death, window expiry, invalid reference,
#                    shot style restored, bounded linger
#   dragon_audio     ONE ultimate_dragon_shot per real trigger replacing
#                    shotgun_blast (never per pellet), incendiary pellets,
#                    normal report and plain pellets after the window, the
#                    shotgun voice budget, pause stop, SFX mute bus, burst cue
#   cast_audio       each Ultimate's cast cue really reaches GameAudio once
#   harvest          nine real dashes, real per-dash displacement (8 m), Ultimate-owned
#                    protection in EVERY sampled step (dashes, gaps, phase
#                    boundaries), contacts AND hazards refused through the
#                    production judge and the real poll, pause freezes the
#                    gap, release exactly at completion (then a hit counts
#                    again), other owners and Sand Step never clobbered,
#                    result and Restart release
#   cleanup          travel / result / Restart release every rework state
#   stress           Dragon Breath death bursts in a dense, dying crowd under
#                    the unchanged 240 live cap: every bound holds
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a
# section below its minimum fails as "FAIL: SECTION INCOMPLETE". Summary:
# "ULTIMATE PLAYTEST REWORK checks=N failures=M sections=K/9"; exit code 1 on
# any failure or incomplete section.
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/ultimate_playtest_rework.gd
# The real input/locale/audio/progress files are compared by SHA-256.
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const PixelArt := preload("res://scripts/presentation/ultimate_pixel_art.gd")
const PixelFixture := preload("res://tests/support/ultimate_pixel_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const SAINT_POOL := "res://data/hazards/saint_pool.tres"
# Explicit hostile profiles: the explicit-attack fixture of the Last Harvest probe (runtime load).
const EXPLICIT_SOURCE := "res://tests/fixtures/explicit_attack_source.gd"
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_RESULT := 3
const SECTION_MINIMUMS := {"sun_lance": 9, "crossfire": 20, "dragon_ignition": 10, "dragon_death": 30,
	"dragon_audio": 16, "cast_audio": 6, "harvest": 24, "cleanup": 12, "stress": 9}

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
var _dash_lengths: Array[float] = []
var _harvest_effect: RefCounted = null
var _death_causes: Dictionary = {}


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func info(text: String) -> void:
	print("info: [", section, "] ", text)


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


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func near(a: float, b: float, tolerance: float = 0.0001) -> bool:
	return absf(a - b) <= tolerance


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
	var saved_sfx: float = ga.sfx_volume
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	begin_section("sun_lance")
	await _test_sun_lance()
	end_section()
	begin_section("crossfire")
	await _test_crossfire()
	end_section()
	begin_section("dragon_ignition")
	await _test_dragon_ignition()
	end_section()
	begin_section("dragon_death")
	await _test_dragon_death()
	end_section()
	begin_section("dragon_audio")
	await _test_dragon_audio()
	end_section()
	begin_section("cast_audio")
	await _test_cast_audio()
	end_section()
	begin_section("harvest")
	await _test_harvest()
	end_section()
	begin_section("cleanup")
	await _test_cleanup()
	end_section()
	begin_section("stress")
	await _test_stress()
	end_section()
	release_inputs()
	unpin_aim()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
	ga.set_sfx_volume(saved_sfx)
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
	print("ULTIMATE PLAYTEST REWORK checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func release_inputs() -> void:
	for action: StringName in [&"shoot", &"dash", &"ultimate", &"move_left", &"move_right", &"move_forward", &"move_back"]:
		Input.action_release(action)


func fresh_profile() -> void:
	gp.end_debug_lease()
	gp.begin_debug_lease()


func unlock(ultimate_id: StringName) -> void:
	var profile: ProfileData = gp.get_profile()
	var character_id := Catalog.character_of(ultimate_id)
	if Catalog.unlock_rule(ultimate_id) == Catalog.UNLOCK_BOSS:
		# CHANGED CONTRACT (skill trees): the boss bridge is retired; an explicit
		# recorded grant fixture stands for an owned first option.
		profile.grant_unlock(Catalog.unlock_id(ultimate_id))
	else:
		profile.grant_unlock(Catalog.unlock_id(Catalog.for_character(character_id)[1]))


func new_arena(character_index: int, ultimate_id: StringName = &"") -> Node:
	release_inputs()
	paused = false
	if ultimate_id != &"":
		fresh_profile()
		unlock(ultimate_id)
	session.selected_character = character_index
	session.selected_mode = 0
	session.set_ultimate(character_index, ultimate_id)
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["spawn_seed", "upgrade_seed", "area_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 5151)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	(arena.player as Node).set("combat_rng", _seeded_rng(9090))
	await physics(2)
	return arena


func _seeded_rng(seed_value: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	return rng


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float = 1.0, xp: int = 0) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier,
		"xp_reward": xp}, hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func pin_aim(arena: Node, direction: Vector3) -> void:
	gi._on_pad_activity(4)
	arena.player.stick_aim_direction = direction.normalized()


func unpin_aim() -> void:
	gi._on_keyboard_mouse_activity()


func fire(arena: Node, direction: Vector3) -> void:
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(direction)


func health_lost(enemy: Node) -> float:
	if enemy == null or not is_instance_valid(enemy):
		return -1.0
	return float(enemy.get("max_health")) - float(enemy.get("health"))


func is_dead(enemy: Variant) -> bool:
	return enemy == null or not is_instance_valid(enemy) or bool(enemy.get("is_dead"))


func watch(enemy: Node3D) -> int:
	# Records the killing kind when `defeated` fires (the corpse may be freed
	# later), and returns the instance id for checks after its removal.
	if enemy == null:
		return 0
	enemy.connect(&"defeated", _on_watched_defeated)
	return enemy.get_instance_id()


func _on_watched_defeated(enemy: Node3D) -> void:
	_death_causes[enemy.get_instance_id()] = int(enemy.get("death_cause"))


func cause_of(instance_id: int) -> int:
	return int(_death_causes.get(instance_id, -1))


func add_wall(arena: Node, center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "PlaytestWall"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	arena.add_child(body)
	body.global_position = center
	return body


func press_ultimate() -> void:
	await physics_frame
	Input.action_press(&"ultimate")
	await physics(2)
	Input.action_release(&"ultimate")
	await physics(2)
	await frames(1)


func activate(arena: Node) -> bool:
	var controller: Node = arena.ultimates
	controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
	var before: int = controller.activations
	await press_ultimate()
	return int(controller.activations) == before + 1


func effect_of(arena: Node) -> RefCounted:
	return (arena.ultimates as Node).effect


func reference(arena: Node) -> float:
	return float((arena.ultimates as Node).reference_damage())


func sfx_count(id: StringName) -> int:
	return int((ga.sfx_counts as Dictionary).get(id, 0))


func ultimate_nodes(node: Node) -> int:
	var count := 0
	if node.has_meta(&"ultimate_effect") and not node.is_queued_for_deletion():
		count += 1
	for child in node.get_children():
		count += ultimate_nodes(child)
	return count


# ------------------------------------------------------------ sun lance --

func _test_sun_lance() -> void:
	var arena: Node = await new_arena(GUNSLINGER, &"sun_lance")
	var controller: Node = arena.ultimates
	pin_aim(arena, Vector3.RIGHT)
	var tank := spawn(arena, TANK, Vector3(6.0, 0.0, 0.0), 400.0)
	var d := reference(arena)
	await physics(2)
	check(await activate(arena), "the real action activates Sun Lance")
	# CHANGED CONTRACT (Ultimate pixel-art pass, user-authorised): Sun Lance is a barrage of
	# real shots (60 volleys x 5 lances, 2/3 D per shot) instead of 50 beam
	# ticks. Replaced: "50 ticks" and "exactly 20 D after 25 ticks" (several
	# lance lines may cross a near target, so the half-time value is a lower
	# bound now). Kept: the sampled 5 s uptime, visuals for ~5 s, 40 D after
	# 5 s, the 40 D budget, the released lock and the freed visuals.
	var lance: RefCounted = effect_of(arena)
	var busy_steps := 3
	var drawn_steps := 0
	var at_half := -1.0
	var peak_live := 0
	for step in range(steps(5.6)):
		await physics_frame
		if controller.is_busy():
			busy_steps += 1
		var live := int(lance.call("live_shot_count"))
		peak_live = maxi(peak_live, live)
		if not controller.owned_visuals().is_empty() and live > 0:
			drawn_steps += 1
		if at_half < 0.0 and int(lance.get("volleys_done")) >= 30:
			at_half = health_lost(tank)
	var uptime := float(busy_steps) / float(Engine.physics_ticks_per_second)
	info("uptime=%.3f s drawn_steps=%d volleys=%d shots=%d peak_live=%d dealt=%.3f D at_half=%.3f D" % [uptime, drawn_steps,
		int(lance.get("volleys_emitted")), int(lance.get("shots_fired")), peak_live, health_lost(tank) / d, at_half / d])
	check(uptime >= 4.95 and uptime <= 5.1, "the barrage is really active for 5 s (%.3f s)" % uptime)
	check(float(drawn_steps) >= 4.8 * float(Engine.physics_ticks_per_second), "live shots are drawn for ~5 s (%d steps)" % drawn_steps)
	check(int(lance.get("volleys_emitted")) == 60 and int(lance.get("shots_fired")) == 300 and peak_live >= 10 and peak_live <= 48,
		"60 volleys, 300 real shots, dozens over time and 10..48 live at once (peak %d)" % peak_live)
	check(at_half >= 20.0 * d - 0.001 and at_half <= 40.0 * d + 0.001,
		"after 30 volleys (2.5 s) the target took at least the OLD total of 20 D, never above the ceiling (%.3f)" % at_half)
	check(near(health_lost(tank), 40.0 * d, 0.001), "after 5 s it took exactly the 40 D ceiling (%.3f)" % health_lost(tank))
	check(near(float(lance.get("target_budget")), 40.0 * d), "the per-target budget is 40 D")
	check(not controller.is_busy() and not bool(arena.player.ultimate_attack_locked), "the trigger lock is released at the end")
	check(controller.owned_visuals().is_empty(), "the barrage's visuals are gone")


# ------------------------------------------------------------ crossfire --

# CHANGED CONTRACT (Ultimate pixel-art pass, user-authorised) for the whole crossfire
# section: the slow, finite carrier / branch lattice ("the carrier advances,
# the wall widens, 8 emissions, lattice records in flight") no longer exists.
# Crossfire now resolves at once and without a weapon range: the pellets
# themselves hit instantly and ONE supplemental volley of six perpendicular
# crossing layers follows each regular trigger. Kept and re-proved here: one
# volley per trigger, no recursion, pause freezes the presentation, the
# per-trigger ledger (one 0.3 D hit per target, 12 targets / 3.6 D), a fresh
# ledger per trigger, one batched visual, walls, and travel without a hit.

func _line_reaches(arena: Node, from: Vector3, to: Vector3, reach: float) -> bool:
	# true when a recorded line end lies the full `reach` from its start, or
	# exactly on the first WORLD collider of that line (an independent ray): a
	# line is never cut by anything but scenery.
	var span := to - from
	if span.length() >= reach - 0.01:
		return true
	if span.length() < 0.001:
		return false
	var query := PhysicsRayQueryParameters3D.create(from, from + span.normalized() * reach, 1)
	var hit := (arena.player as Node3D).get_world_3d().direct_space_state.intersect_ray(query)
	return not hit.is_empty() and (hit["position"] as Vector3).distance_to(to) <= 0.05


func _tracer_ages(fx: Node) -> Array:
	var ages: Array = []
	for record: Dictionary in fx.call("transients"):
		ages.append([int(record["kind"]), snappedf(float(record["age"]), 0.0001)])
	return ages


func _test_crossfire() -> void:
	var arena: Node = await new_arena(SCATTERGUNNER, &"crossfire")
	pin_aim(arena, Vector3.RIGHT)
	await physics(2)
	check(await activate(arena), "Crossfire activates")
	var cross: RefCounted = effect_of(arena)
	var fx: Node = (arena.ultimates as Node).pixel_fx
	var muzzle: Vector3 = (arena.player as Node3D).global_position + Vector3.UP * 0.9
	var pellets := int((arena.player.get_stats() as WeaponStats).projectile_count)
	fire(arena, Vector3.RIGHT)
	# Crossfire impact-cluster contract (user-specified; no 2.5 m perpendicular
	# ladder): an empty field is a MISS. The cluster is shown 12 m ahead and
	# fizzles; each pellet line is drawn to 12 m (its real ray was unlimited).
	var layers: Array = cross.call("last_layers")
	var forward: Array = cross.call("last_forward")
	var impact: Dictionary = cross.call("last_impact")
	var miss_point := muzzle + Vector3.RIGHT * 12.0
	var centred := layers.size() == 6 and not bool(impact.get("primary", true)) \
		and (impact.get("point", Vector3.INF) as Vector3).distance_to(miss_point) < 0.001
	for layer: Dictionary in layers:
		centred = centred and (layer["centre"] as Vector3).distance_to(miss_point) <= 1.0001
	info("layers=%d forward=%d reach=%.1f" % [layers.size(), forward.size(), float(cross.get("max_reach_seen"))])
	check(centred and int(cross.get("misses")) == 1 and int(cross.get("cross_hits")) == 0,
		"a miss: six lines centred on the point 12 m ahead, no secondary hit")
	var fizzled := forward.size() == pellets
	for line: Dictionary in forward:
		fizzled = fizzled and (line["from"] as Vector3).is_equal_approx(muzzle) \
			and near((line["to"] as Vector3).distance_to(muzzle), 12.0, 0.001) and _line_reaches(arena, muzzle, line["real_to"] as Vector3, 48.0)
	check(fizzled, "every pellet line is drawn from the muzzle to 12 m and dissipates; its REAL ray still reached 48 m (%d lines)" % forward.size())
	check(int(fx.call("transient_count", PixelArt.Kind.TRACER)) == pellets + 6 and int(cross.get("pellets_resolved")) == pellets,
		"the tracers ARE the real geometry: %d pellet lines + 6 cluster lines" % pellets)
	# Pause freezes the presentation.
	fire(arena, Vector3.RIGHT)
	await physics(3)
	var before_pause := _tracer_ages(fx)
	arena.toggle_pause()
	await physics(20)
	var during_pause := _tracer_ages(fx)
	check(int(arena.flow_state) == FLOW_PAUSED and before_pause.size() > 0 and before_pause == during_pause,
		"pause freezes every tracer (%d records)" % before_pause.size())
	arena.toggle_pause()
	await frames(2)
	await physics(steps(0.6))
	check(int(fx.call("transient_count")) == 0 and int(arena.bullets.get_child_count()) == 0,
		"0.25 s later every tracer is gone and no pellet is flying")
	check(int(cross.get("volleys_resolved")) == 2 and int(cross.get("triggers_seen")) == 2 and int(cross.get("layers_emitted")) == 12,
		"one cluster per trigger and nothing recursive: 2 triggers, 2 clusters, 12 lines")
	# A real crowd around the AIMED hit (Crossfire impact cluster): per-trigger ledger and
	# budget. The aimed TANK stands 12 m out; 15 walkers stand ON the cluster
	# lines between the pellet rays (Fixture.cluster_crowd), so only the
	# crossing shots can touch them.
	var band_arena: Node = await new_arena(SCATTERGUNNER, &"crossfire")
	var band_controller: Node = band_arena.ultimates
	pin_aim(band_arena, Vector3.RIGHT)
	var aimed := spawn(band_arena, TANK, Vector3(12.0, 0.0, 0.0), 200.0)
	var band: Array[Node3D] = []
	for offset: Vector3 in PixelFixture.cluster_crowd(12.0 - float(aimed.call("get_body_radius"))):
		band.append(spawn(band_arena, WALKER, offset, 200.0))
	var band_d := reference(band_arena)
	await physics(3)
	check(await activate(band_arena), "band Crossfire activates")
	var band_cross: RefCounted = effect_of(band_arena)
	fire(band_arena, Vector3.RIGHT)
	# Nearest-first is judged from the REAL impact point (the cluster's centre).
	var band_origin: Vector3 = (band_cross.call("last_impact") as Dictionary).get("point", Vector3.INF)
	var total := 0.0
	var hit := 0
	var worst := 0.0
	var farthest_struck := 0.0
	var nearest_spared := 1.0e9
	for enemy in band:
		var lost := health_lost(enemy)
		var distance := Vector2(enemy.global_position.x - band_origin.x, enemy.global_position.z - band_origin.z).length()
		total += lost
		worst = maxf(worst, lost)
		if lost > 0.001:
			hit += 1
			farthest_struck = maxf(farthest_struck, distance)
		else:
			nearest_spared = minf(nearest_spared, distance)
	info("band: targets_hit=%d total=%.3f D worst=%.3f D cap_refusals=%d repeats=%d walls=%d farthest_struck=%.2f nearest_spared=%.2f" % [
		hit, total / band_d, worst / band_d, int(band_cross.get("cap_refusals")), int(band_cross.get("ledger_repeats")),
		int(band_cross.get("lane_walls")), farthest_struck, nearest_spared])
	check(hit == 12 and int(band_cross.get("primary_hits")) == 1, "one cluster really damages the crowd around the aimed hit, in the firing call itself (%d targets)" % hit)
	check(worst <= 0.3 * band_d + 0.001, "no target takes more than ONE 0.3 D hit per trigger (%.3f)" % worst)
	check(total <= 3.6 * band_d + 0.001 and hit <= 12 and int(band_cross.get("cap_refusals")) == 3,
		"the trigger stays within 12 targets / 3.6 D; the other three bodies were refused (%.3f)" % total)
	check(near(total, float(band_cross.get("cross_damage")), 0.001), "the enemies' real health loss equals the volley's ledger")
	check(farthest_struck <= nearest_spared + 0.001, "the twelve NEAREST targets were chosen (%.2f m <= %.2f m)" % [farthest_struck, nearest_spared])
	# A second trigger has its own ledger (one more hit per target at most).
	fire(band_arena, Vector3.RIGHT)
	await physics(2)
	var worst_two := 0.0
	for enemy in band:
		worst_two = maxf(worst_two, health_lost(enemy))
	check(worst_two <= 0.6 * band_d + 0.001 and int(band_cross.get("cross_hits")) == 24,
		"a second trigger is a fresh ledger: at most one more hit per target (%.3f)" % worst_two)
	check(band_controller.owned_visuals().size() <= 1, "still one batched visual")
	# Walls (guaranteed aim): a wall across the aim stops the pellets AND the aim:
	# the fizzling cluster sits on the wall, nothing behind it is hit. A wall
	# beside the aimed body clips only ITS side of the cluster's cross line.
	var walled: Node = await new_arena(SCATTERGUNNER, &"crossfire")
	pin_aim(walled, Vector3.RIGHT)
	var hero: Node3D = walled.player
	add_wall(walled, hero.global_position + Vector3(4.0, 1.0, 0.0), Vector3(0.5, 3.0, 16.0))
	var hidden: Array[Node3D] = [spawn(walled, TANK, Vector3(10.0, 0.0, 0.0), 200.0),
		spawn(walled, TANK, Vector3(8.0, 0.0, -3.0), 200.0), spawn(walled, TANK, Vector3(8.0, 0.0, 3.0), 200.0)]
	await physics(3)
	check(await activate(walled), "walled Crossfire activates")
	var walled_cross: RefCounted = effect_of(walled)
	fire(walled, Vector3.RIGHT)
	await physics(2)
	var behind := 0.0
	for enemy in hidden:
		behind += health_lost(enemy)
	var walled_impact: Dictionary = walled_cross.call("last_impact")
	check(near(behind, 0.0) and int(walled_cross.get("misses")) == 1 and int(walled_cross.get("cross_hits")) == 0
		and (walled_impact["point"] as Vector3).x <= hero.global_position.x + 3.76,
		"a wall across the aim: no hit behind it; the miss fizzles ON the wall (no distant wall-hit damage)")
	check(int(walled_cross.get("layers_blocked")) > 0 and int(walled_cross.get("lane_walls")) > 0,
		"cluster lines whose centre lies inside the wall are not emitted (%d emitted, %d blocked)" % [int(walled_cross.get("layers_emitted")),
		int(walled_cross.get("layers_blocked"))])
	var walled_rays := int(walled_cross.get("max_rays_trigger"))
	var sided: Node = await new_arena(SCATTERGUNNER, &"crossfire")
	pin_aim(sided, Vector3.RIGHT)
	var side_hero: Node3D = sided.player
	var side_aimed := spawn(sided, TANK, Vector3(6.0, 0.0, 0.0), 200.0)
	var side_x := 6.0 - float(side_aimed.call("get_body_radius"))
	add_wall(sided, side_hero.global_position + Vector3(6.0, 1.0, 2.5), Vector3(6.0, 3.0, 0.5))
	var shielded := spawn(sided, WALKER, Vector3(side_x, 0.0, 4.0), 200.0)
	var open_side := spawn(sided, WALKER, Vector3(side_x, 0.0, -4.0), 200.0)
	await physics(3)
	check(await activate(sided), "side-walled Crossfire activates")
	var sided_cross: RefCounted = effect_of(sided)
	fire(sided, Vector3.RIGHT)
	check(near(health_lost(open_side), 0.3 * reference(sided), 0.001) and near(health_lost(shielded), 0.0)
		and int(sided_cross.get("primary_hits")) == 1,
		"a side wall clips only ITS side of the cross line: the open side is hit, the shielded body is not")
	var ray_cap := 3 * int(Catalog.tuning(&"crossfire")["cross_layers"]) + int(Catalog.tuning(&"crossfire")["max_occlusion_rays"]) + 8
	check(int(sided_cross.get("max_rays_trigger")) <= ray_cap and walled_rays <= ray_cap,
		"rays per trigger bounded (%d / %d <= %d)" % [int(sided_cross.get("max_rays_trigger")), walled_rays, ray_cap])
	# Travel ends the cluster's presentation without damage.
	fire(sided, Vector3.RIGHT)
	await physics(2)
	var hits_before: int = sided.ultimates.context.hits_dealt
	sided.travel.debug_enabled = true
	check(bool(sided.travel.debug_travel_now(true)), "travel starts")
	await frames(8)
	check(int((sided.ultimates as Node).pixel_fx.transient_count()) == 0 and (sided.ultimates as Node).owned_visuals().is_empty()
		and int(sided.ultimates.context.hits_dealt) == hits_before, "travel cleared every tracer without a hit")


# ------------------------------------------------------ dragon: ignition --

func _test_dragon_ignition() -> void:
	var arena: Node = await new_arena(SCATTERGUNNER, &"dragon_breath")
	var controller: Node = arena.ultimates
	pin_aim(arena, Vector3.RIGHT)
	var front: Array[Node3D] = []
	for z: float in [-0.9, 0.0, 0.9]:
		for x: float in [2.5, 3.3]:
			front.append(spawn(arena, TANK, Vector3(x, 0.0, z), 300.0))
	var d := reference(arena)
	await physics(3)
	check(await activate(arena), "Dragon Breath activates")
	var dragon: RefCounted = effect_of(arena)
	fire(arena, Vector3.RIGHT)
	await physics(10)
	var primaries := 0
	for enemy in front:
		var record: Dictionary = dragon.call("burn_of", enemy)
		if not record.is_empty() and not bool(record.inherited):
			primaries += 1
			check(bool(dragon.call("has_immediate_spread", enemy.get_instance_id())), "a primary owns its once-only immediate spread")
	check(primaries >= 1 and primaries <= 3, "a real trigger ignites 1..3 primaries (%d)" % primaries)
	check(int(dragon.get("primary_ignitions")) == primaries and int(dragon.get("spreads_queued")) == primaries,
		"one immediate spread per new primary")
	await physics(6)
	check(int(dragon.get("spreads_resolved")) == primaries and int(dragon.get("spread_applied")) <= 2 * primaries,
		"each immediate spread reached at most two neighbours (%d)" % int(dragon.get("spread_applied")))
	var inherited := int(dragon.call("burn_count")) - int(dragon.call("primary_burn_count"))
	check(inherited >= 1 and int(dragon.get("spreads_queued")) == primaries,
		"inherited burns exist (%d) and never queued a spread themselves" % inherited)
	# A second real trigger on the same burning primaries renews, never re-spreads.
	await physics(steps(0.9))
	var queued_before: int = dragon.get("spreads_queued")
	fire(arena, Vector3.RIGHT)
	await physics(10)
	var new_primaries := int(dragon.get("primary_ignitions")) - primaries
	check(int(dragon.get("spreads_queued")) - queued_before == new_primaries,
		"a renewed primary never spreads again (new primaries %d)" % new_primaries)
	# Hook level: an inherited burn upgraded to primary queues once, never twice.
	var spare := spawn(arena, TANK, Vector3(-6.0, 0.0, 6.0), 300.0)
	await physics(2)
	check(int(dragon.call("apply_burn", spare, float(dragon.get("inherited_tick")), true, controller.context)) == 1,
		"an inherited burn on a spare target")
	var payload := AttackPayload.from_stats(arena.player.get_stats())
	payload.attack_id = 900001
	dragon.call("on_trigger", Vector3.ZERO, Vector3.RIGHT, payload, controller.context)
	var queued := int(dragon.get("spreads_queued"))
	dragon.call("on_direct_hit", spare, payload, false, controller.context)
	check(int(dragon.get("spreads_queued")) == queued + 1, "an inherited->primary upgrade is a new primary ignition")
	var again := AttackPayload.from_stats(arena.player.get_stats())
	again.attack_id = 900002
	dragon.call("on_trigger", Vector3.ZERO, Vector3.RIGHT, again, controller.context)
	dragon.call("on_direct_hit", spare, again, false, controller.context)
	check(int(dragon.get("spreads_queued")) == queued + 1, "the immediate ledger refuses a second spread of the same primary")
	check(near(float(dragon.get("primary_tick")), 0.15 * d), "primary tick 0.15 D")


# --------------------------------------------------------- dragon: death --

func _test_dragon_death() -> void:
	var arena: Node = await new_arena(SCATTERGUNNER, &"dragon_breath")
	var controller: Node = arena.ultimates
	var context: RefCounted = controller.context
	pin_aim(arena, Vector3.RIGHT)
	var d := reference(arena)
	var source := spawn(arena, TANK, Vector3(3.0, 0.0, 0.0), 300.0, 1)
	var source_id := watch(source)
	await physics(3)
	check(await activate(arena), "Dragon Breath activates")
	var dragon: RefCounted = effect_of(arena)
	# (a) A real pellet ignites the source; neighbours arrive only after the
	# pellets are gone, so they cannot be primaries of that trigger.
	fire(arena, Vector3.RIGHT)
	await physics(steps(0.4))
	var record: Dictionary = dragon.call("burn_of", source)
	check(not record.is_empty() and not bool(record.inherited), "a real pellet made the source a primary burn")
	var close_a := spawn(arena, TANK, Vector3(3.0, 0.0, 1.1), 300.0)
	var close_b := spawn(arena, TANK, Vector3(3.0, 0.0, -1.1), 300.0)
	var fresh: Array[Node3D] = [spawn(arena, TANK, Vector3(5.0, 0.0, 0.0), 300.0),
		spawn(arena, TANK, Vector3(4.6, 0.0, 1.6), 300.0), spawn(arena, TANK, Vector3(4.6, 0.0, -1.6), 300.0)]
	await physics(2)
	check(int(dragon.call("apply_burn", close_a, float(dragon.get("inherited_tick")), true, context)) == 1
		and int(dragon.call("apply_burn", close_b, float(dragon.get("inherited_tick")), true, context)) == 1,
		"two CLOSER neighbours already burn (inherited)")
	# A real non-lethal hit leaves the source nearly dead; its next burn tick kills it.
	var kills_before: int = arena.kill_count
	var queued_before: int = dragon.get("deaths_queued")
	# x100 enemy-health unit (docs/ARCHITECTURE.md "Enemy health unit x100"): the
	# legacy 0.2 HP left is 20 HP (the burn tick of 0.15 D still kills it).
	source.call("take_attributed_hit", float(source.get("health")) - 20.0, DamageSource.ULTIMATE)
	check(not is_dead(source), "the source survives the softening hit")
	for step in range(steps(0.6)):
		if is_dead(source):
			break
		await physics_frame
	await physics(2)
	check(is_dead(source) and cause_of(source_id) == DamageSource.ULTIMATE_BURN,
		"the source died from its burn tick (cause %d)" % cause_of(source_id))
	check(int(arena.kill_count) == kills_before + 1, "one accepted kill")
	check(int(dragon.get("deaths_queued")) == queued_before + 1 and bool(dragon.call("has_death_burst", source_id)),
		"the primary's death queued ONE death burst")
	await physics(4)
	var fresh_burning := 0
	for enemy in fresh:
		var burn: Dictionary = dragon.call("burn_of", enemy)
		if not burn.is_empty() and bool(burn.inherited):
			fresh_burning += 1
	check(fresh_burning == 3 and int(dragon.get("death_spread_fresh")) == 3,
		"the burst ignited the THREE fresh targets, not the closer burning ones (%d)" % fresh_burning)
	check(int(dragon.get("death_spread_applied")) == 3, "exactly three death-spread ignitions")
	check(int(dragon.get("bursts_shown")) >= 1 and int(dragon.call("burst_visual_count")) >= 1, "a visible death burst")
	check(int(dragon.get("max_spread_queries_step")) <= 4, "at most 4 spread queries per step")
	# (b) A secondary (inherited) target dying never bursts (no recursion).
	var secondary_before: int = dragon.get("secondary_deaths")
	var deaths_before: int = dragon.get("deaths_queued")
	var ignitions_before: int = dragon.get("ignitions")
	# x100 enemy-health unit (absolute damage values): every forced
	# external killing blow in this file is x100, 99999 -> 9999900. A Tank x300
	# now has 600 x 300 = 180000 HP (was 1800), so 99999 no longer killed it and
	# the death routes below were never reached. This is the same ~55x overkill.
	fresh[0].call("take_attributed_hit", 9999900.0, DamageSource.PROJECTILE)
	await physics(4)
	check(is_dead(fresh[0]) and int(dragon.get("secondary_deaths")) == secondary_before + 1
		and int(dragon.get("deaths_queued")) == deaths_before, "a secondary burn's death never bursts")
	check(int(dragon.get("ignitions")) == ignitions_before, "and ignites nothing")
	# (c) External killing blow on a burning primary, then a duplicate notice.
	# A clear lane (LEFT): nothing from (a) can be struck by these pellets.
	await physics(steps(0.9))
	var primary := spawn(arena, TANK, Vector3(-3.0, 0.0, 0.0), 300.0, 1)
	await physics(2)
	pin_aim(arena, Vector3.LEFT)
	fire(arena, Vector3.LEFT)
	await physics(steps(0.4))
	check(not (dragon.call("burn_of", primary) as Dictionary).is_empty(), "a second real primary")
	var neighbour := spawn(arena, TANK, Vector3(-4.8, 0.0, 0.6), 300.0)
	await physics(2)
	deaths_before = dragon.get("deaths_queued")
	var forwarded: int = controller.kills_forwarded
	# x100 enemy-health unit: x100 killing blow on a 180000 HP Tank.
	primary.call("take_attributed_hit", 9999900.0, DamageSource.PROJECTILE)
	check(is_dead(primary) and int(dragon.get("deaths_queued")) == deaths_before + 1,
		"an external (weapon) killing blow on a burning primary bursts once")
	check(int(controller.kills_forwarded) == forwarded + 1, "through the controller's accepted-kill forwarding")
	controller.on_kill_accepted(primary, true, false)
	check(int(dragon.get("death_duplicates")) >= 1 and int(dragon.get("deaths_queued")) == deaths_before + 1,
		"a duplicate death notification is refused")
	arena.on_enemy_defeated(primary)
	check(int(dragon.get("deaths_queued")) == deaths_before + 1, "the Arena's own dedupe adds nothing either")
	await physics(4)
	check(not (dragon.call("burn_of", neighbour) as Dictionary).is_empty(), "the external-kill burst reached the neighbour")
	# (d) LETHAL FIRST HIT through a real pellet (1 HP walker) on a clear lane
	# (BACK). Three fresh neighbours stand OUTSIDE the pellet cone (+-25
	# degrees) and behind the walker, so only the death burst can reach them.
	await physics(steps(0.9))
	var victim := spawn(arena, WALKER, Vector3(0.0, 0.0, 4.0), 1.0, 1)
	var victim_id := watch(victim)
	var ring: Array[Node3D] = [spawn(arena, TANK, Vector3(2.9, 0.0, 4.0), 300.0), spawn(arena, TANK, Vector3(-2.9, 0.0, 4.0), 300.0),
		spawn(arena, TANK, Vector3(0.0, 0.0, 6.2), 300.0)]
	await physics(2)
	var lethal_before: int = dragon.get("lethal_ignitions")
	var fresh_before: int = dragon.get("death_spread_fresh")
	deaths_before = dragon.get("deaths_queued")
	pin_aim(arena, Vector3.BACK)
	fire(arena, Vector3.BACK)
	await physics(8)
	check(is_dead(victim) and cause_of(victim_id) == DamageSource.PROJECTILE, "a real pellet killed the walker outright")
	check(int(dragon.get("lethal_ignitions")) == lethal_before + 1 and int(dragon.get("deaths_queued")) == deaths_before + 1,
		"the lethal first hit used an ignition slot and queued its death burst")
	check(not bool(dragon.call("has_immediate_spread", victim_id)), "a lethal hit has no burn to spread immediately")
	await physics(4)
	var ring_burning := 0
	for enemy in ring:
		var burn: Dictionary = dragon.call("burn_of", enemy)
		if not burn.is_empty() and bool(burn.inherited):
			ring_burning += 1
	check(ring_burning == 3 and int(dragon.get("death_spread_fresh")) == fresh_before + 3,
		"the lethal primary's burst ignited its three fresh neighbours (%d)" % ring_burning)
	check(int(dragon.get("deaths_resolved")) == int(dragon.get("deaths_queued")), "every queued death burst resolved")
	# (e) Removal is not a death.
	var removed := spawn(arena, TANK, Vector3(-5.0, 0.0, -5.0), 300.0)
	await physics(2)
	dragon.call("apply_burn", removed, float(dragon.get("primary_tick")), false, context)
	var seen_before: int = dragon.get("deaths_seen")
	deaths_before = dragon.get("deaths_queued")
	arena.enemies.remove_child(removed)
	removed.queue_free()
	await physics(3)
	check(int(dragon.get("deaths_seen")) == seen_before and int(dragon.get("deaths_queued")) == deaths_before,
		"a removed (not killed) burning enemy never bursts")
	# (f) Invalid reference.
	var invalid_before: int = dragon.get("invalid_kills")
	dragon.call("on_kill_accepted", null, context)
	check(int(dragon.get("invalid_kills")) == invalid_before + 1, "an invalid kill reference is counted and ignored")
	# (g) Window expiry: a primary ignited before the end still bursts after it.
	await physics(steps(0.9))
	var late := spawn(arena, TANK, Vector3(0.0, 0.0, -3.0), 300.0, 1)
	await physics(2)
	pin_aim(arena, Vector3.FORWARD)
	fire(arena, Vector3.FORWARD)
	await physics(steps(0.4))
	check(not (dragon.call("burn_of", late) as Dictionary).is_empty(), "a primary just before the window ends")
	dragon.set("remaining", 0.02)
	await physics(3)
	check(not bool(dragon.get("active")) and controller.is_busy(), "the window ended; the burns keep the effect busy")
	check(arena.player.ultimate_shot_sound == &"" and not bool(arena.player.ultimate_incendiary),
		"the normal report and plain pellets return with the window's end")
	deaths_before = dragon.get("deaths_queued")
	# x100 enemy-health unit: x100 killing blow on a 180000 HP Tank.
	late.call("take_attributed_hit", 9999900.0, DamageSource.PROJECTILE)
	check(int(dragon.get("deaths_queued")) == deaths_before + 1, "a still-burning primary dying after the window bursts once")
	var tracked: int = dragon.get("triggers_tracked")
	await physics(steps(0.9))
	fire(arena, Vector3.FORWARD)
	check(int(dragon.get("triggers_tracked")) == tracked, "no new ignition ledger after the window")
	await physics(steps(7.0))
	check(not controller.is_busy() and int(dragon.call("burn_count")) == 0 and int(dragon.call("pending_spreads")) == 0,
		"the linger is bounded: every burn and spread ended")
	check(int(dragon.get("burns_overflowed")) == 0 and int(dragon.get("spread_overflowed")) == 0, "no refusal in the small scenario")
	check(near(float(dragon.get("inherited_tick")), 0.075 * d), "inherited tick 0.075 D")
	info("snapshot %s" % str(dragon.call("snapshot")))


# --------------------------------------------------------- dragon: audio --

func _test_dragon_audio() -> void:
	var arena: Node = await new_arena(SCATTERGUNNER, &"dragon_breath")
	var controller: Node = arena.ultimates
	pin_aim(arena, Vector3.RIGHT)
	await physics(2)
	ga.reset_stats()
	check(await activate(arena), "Dragon Breath activates")
	check(sfx_count(&"ultimate_dragon_breath") == 1, "ONE cast cue reached GameAudio")
	var reports_before: int = arena.player.ultimate_shot_reports
	var bullets_before: int = (arena.bullets as Node).get_child_count()
	fire(arena, Vector3.RIGHT)
	var fired: Array = (arena.bullets as Node).get_children()
	check(sfx_count(&"ultimate_dragon_shot") == 1 and sfx_count(&"shotgun_blast") == 0,
		"the trigger played ONE incendiary report INSTEAD of the shotgun blast")
	check(int(arena.player.ultimate_shot_reports) == reports_before + 1, "one report per trigger")
	var flaming := 0
	for bullet: Node in fired:
		if bool(bullet.get("incendiary")) and bullet.get_node_or_null(^"FlameShell") != null:
			flaming += 1
	check(fired.size() - bullets_before >= 5 and flaming == fired.size(), "every pellet wears a flame shell (%d)" % flaming)
	await physics(10)
	check(sfx_count(&"ultimate_dragon_shot") == 1, "pellet hits and burns never replay the report")
	check(sfx_count(&"ultimate_burn") <= 1, "at most one throttled ignition crackle for the trigger")
	# Voice budget: a burst of triggers in one frame keeps the shotgun group bounded.
	for index in range(6):
		fire(arena, Vector3.RIGHT)
	check(int(ga.get_active_voice_count(&"shotgun")) <= 2, "the shotgun voice group stays at <= 2 voices")
	check(sfx_count(&"shotgun_blast") == 0, "never the normal blast inside the window")
	# Mute: the report plays on the SFX bus, which mutes at volume 0.
	var saved: float = ga.sfx_volume
	ga.set_sfx_volume(0.0)
	var buses: Array = ga.get_sfx_voice_buses()
	var bus_index := AudioServer.get_bus_index(StringName(buses[0]) if not buses.is_empty() else &"SFX")
	check(bus_index >= 0 and AudioServer.is_bus_mute(bus_index), "SFX volume 0 mutes the bus the report plays on")
	ga.set_sfx_volume(saved)
	# Pause stops gameplay voices (the report included).
	fire(arena, Vector3.RIGHT)
	arena.toggle_pause()
	await frames(2)
	check(not (ga.get_playing_sfx() as Array).has(&"ultimate_dragon_shot"), "pause stops the incendiary report")
	arena.toggle_pause()
	await frames(2)
	# Window end: the normal report is back at once, and pellets are plain.
	(effect_of(arena) as RefCounted).set("remaining", 0.02)
	await physics(3)
	ga.reset_stats()
	var plain_before: int = (arena.bullets as Node).get_child_count()
	fire(arena, Vector3.RIGHT)
	check(sfx_count(&"shotgun_blast") == 1 and sfx_count(&"ultimate_dragon_shot") == 0, "after the window: the normal blast again")
	var plain := 0
	var children: Array = (arena.bullets as Node).get_children()
	for index in range(plain_before, children.size()):
		if not bool((children[index] as Node).get("incendiary")):
			plain += 1
	check(plain >= 5, "after the window the pellets are plain (%d)" % plain)
	# The death-burst cue: a burning primary dies.
	var dragon: RefCounted = effect_of(arena)
	var target := spawn(arena, TANK, Vector3(-4.0, 0.0, -4.0), 300.0)
	await physics(2)
	dragon.call("apply_burn", target, float(dragon.get("primary_tick")), false, controller.context)
	ga.reset_stats()
	# x100 enemy-health unit (absolute damage values): x100 killing
	# blow, 99999 -> 9999900. A Tank x300 has 180000 HP (was 1800).
	target.call("take_attributed_hit", 9999900.0, DamageSource.PROJECTILE)
	await physics(3)
	check(sfx_count(&"ultimate_burn_burst") == 1, "ONE death-burst cue")
	check(sfx_count(&"ultimate_dragon_shot") == 0 and sfx_count(&"ultimate_burn") == 0,
		"the burst cue is distinct from the report and the ignition crackle")
	check(Catalog.sfx(&"dragon_breath") != &"ultimate_dragon_shot", "the cast cue and the ammunition report are different sounds")


# ----------------------------------------------------------- cast audio --

func _test_cast_audio() -> void:
	for ultimate_id: StringName in [&"sun_lance", &"gravity_core", &"crossfire", &"titan_scythe", &"last_harvest", &"dragon_breath"]:
		var index := GUNSLINGER
		if Catalog.character_of(ultimate_id) == &"desert_reaper":
			index = REAPER
		elif Catalog.character_of(ultimate_id) == &"scattergunner":
			index = SCATTERGUNNER
		var arena: Node = await new_arena(index, ultimate_id)
		pin_aim(arena, Vector3.RIGHT)
		await physics(2)
		ga.reset_stats()
		var activated: bool = await activate(arena)
		check(activated and sfx_count(Catalog.sfx(ultimate_id)) == 1,
			"%s: the real activation played its own cast cue %s once" % [ultimate_id, Catalog.sfx(ultimate_id)])
		(effect_of(arena) as RefCounted).call("cancel", (arena.ultimates as Node).context)


# -------------------------------------------------------------- harvest --

func _on_dash_step(from: Vector3, to: Vector3) -> void:
	if _harvest_effect == null:
		return
	var index := int(_harvest_effect.get("dash_index"))
	while _dash_lengths.size() <= index:
		_dash_lengths.append(0.0)
	_dash_lengths[index] += Vector2(to.x - from.x, to.z - from.z).length()


func _active_hazard(arena: Node, at: Vector3) -> Node3D:
	var field: Node = arena.hazards
	field.call("request_hazard", load(SAINT_POOL), at, 0)
	field.call("flush_now")
	for attempt in range(40):
		var live: Array = field.call("live_hazards")
		for hazard: Node3D in live:
			if bool(hazard.call("can_infect")):
				return hazard
		field.call("advance", 0.25)
	return null


func _test_harvest() -> void:
	var arena: Node = await new_arena(REAPER, &"last_harvest")
	var controller: Node = arena.ultimates
	var player: Node3D = arena.player
	var combat: Node = arena.combat
	pin_aim(arena, Vector3.RIGHT)
	var biter := spawn(arena, WALKER, Vector3(0.0, 0.0, 30.0), 50.0)
	# CHANGED CONTRACT (body contact never hurts):
	# OLD the plain Walker body was the judged bite; NEW a body is harmless
	# (refused as harmless BEFORE the protection), so the judged bite is the
	# explicit-attack fixture with the REAL walker.tres melee profile (25 HP +
	# infects). The real Walker still overlaps the player in the aim gap.
	var bite: Node3D = (load(EXPLICIT_SOURCE) as GDScript).new()
	bite.call(&"configure_from_melee", load(WALKER) as EnemyDefinition)
	arena.add_child(bite)
	var hazard := _active_hazard(arena, player.global_position + Vector3(-25.0, 0.0, -25.0))
	check(hazard != null and bool(hazard.call("can_infect")), "a real ACTIVE ground hazard exists")
	await physics(2)
	# Hits would really count now: no hit immunity at all.
	arena.run_state.immunity_remaining = 0.0
	var hits_before: int = arena.run_state.hits_taken
	var refused_before: int = combat.ultimate_protected_contacts
	_dash_lengths.clear()
	player.connect(&"ultimate_dash_step", _on_dash_step)
	_harvest_effect = effect_of(arena)
	controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
	await physics_frame
	Input.action_press(&"ultimate")
	await physics(2)
	Input.action_release(&"ultimate")
	var harvest: RefCounted = effect_of(arena)
	_harvest_effect = harvest
	check(int(controller.activations) == 1 and bool(player.call("is_ultimate_protected")),
		"activated by the real action and protected from its very first step")
	var sampled := 0
	var unprotected := 0
	var phases := {}
	var judged := 0
	var accepted := 0
	var gap_paused := false
	var biter_placed := false
	var guard := 0
	# CHANGED CONTRACT (Ultimate pixel-art pass, user-authorised): NINE dashes of 0.125 s
	# (was three of 0.25 s). The loop bound, the sampled-step minimum and the
	# dash count follow the new sequence (~3.5 s); the aim alternates in every
	# gap so the body stays on the proven clear 8 m lane. Every protection,
	# judge, pause and release check is unchanged.
	var aim_set_for := -1
	while controller.is_busy() and guard < steps(6.5):
		guard += 1
		var phase := int(harvest.get("phase"))
		if phase == 2 and int(harvest.get("dash_index")) > aim_set_for:
			aim_set_for = int(harvest.get("dash_index"))
			pin_aim(arena, Vector3.LEFT if aim_set_for % 2 == 0 else Vector3.RIGHT)
		phases[phase] = int(phases.get(phase, 0)) + 1
		sampled += 1
		if not bool(player.call("is_ultimate_protected")):
			unprotected += 1
		# The production judge for a bite AND a hazard, every sampled step
		# (only while the source itself could infect, so no count is vacuous).
		for source: Variant in [bite, hazard]:
			if source == null or not is_instance_valid(source) or not bool(source.call("can_infect")):
				continue
			judged += 1
			if bool(combat.call("judge_contact", source)):
				accepted += 1
		if phase == 2 and int(harvest.get("dash_index")) == 0 and not biter_placed:
			# A REAL overlapping zombie in the first aim gap: the real poll runs.
			biter_placed = true
			biter.global_position = player.global_position
		if phase == 2 and int(harvest.get("dash_index")) == 1 and not gap_paused:
			gap_paused = true
			biter.global_position = player.global_position + Vector3(0.0, 0.0, 30.0)
			var gap_left: float = harvest.get("gap_timer")
			arena.toggle_pause()
			await physics(20)
			check(near(float(harvest.get("gap_timer")), gap_left) and bool(player.call("is_ultimate_protected")),
				"pause freezes the aim gap and keeps the protection")
			arena.toggle_pause()
			await frames(2)
		await physics_frame
	player.disconnect(&"ultimate_dash_step", _on_dash_step)
	_harvest_effect = null
	info("sampled=%d phases=%s judged=%d accepted=%d dash_lengths=%s refused=%d" % [sampled, str(phases), judged, accepted,
		str(_dash_lengths), int(combat.ultimate_protected_contacts) - refused_before])
	check(sampled >= steps(3.125) and unprotected == 0, "protected in EVERY sampled step of the nine-dash sequence (%d steps)" % sampled)
	check(int(phases.get(1, 0)) > 0 and int(phases.get(2, 0)) > 0, "both dash and gap phases were sampled")
	check(judged >= sampled, "a real zombie bite profile was judged in every sampled step (%d judgements)" % judged)
	check(accepted == 0 and int(arena.run_state.hits_taken) == hits_before, "no contact or hazard hit was accepted")
	check(int(combat.ultimate_protected_contacts) - refused_before >= judged, "every judged contact was refused by the Ultimate protection")
	check(biter_placed, "a real zombie overlapped the player in an aim gap")
	check(_dash_lengths.size() == 9 and int(harvest.get("dashes_started")) == 9 and int(harvest.get("dash_cues")) == 9,
		"nine real dashes moved the body, one cue each (%d)" % _dash_lengths.size())
	for index in range(_dash_lengths.size()):
		check(_dash_lengths[index] >= 7.6 and _dash_lengths[index] <= 8.2, "dash %d moved %.2f m (8 m)" % [index + 1, _dash_lengths[index]])
	check(not controller.is_busy() and not bool(player.call("is_ultimate_protected")) and int(harvest.get("protection_releases")) == 1,
		"the protection is released exactly at completion")
	check(not bool(player.ultimate_motion_locked), "the motion lock is released")
	# The gate was the protection: right after it, a real hazard contact counts.
	var after_hazard := _active_hazard(arena, player.global_position + Vector3(-25.0, 0.0, 25.0))
	check(after_hazard != null and bool(combat.call("judge_contact", after_hazard))
		and int(arena.run_state.hits_taken) == hits_before + 1, "after the sequence a real hazard contact is accepted again")
	arena.run_state.immunity_remaining = 1.0e6
	# Other owners and Sand Step are never clobbered.
	player.call("grant_ultimate_protection", &"probe_owner")
	controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
	check(controller.request_activation(), "a second sequence")
	await physics(steps(4.6))
	var owners: Array = player.call("ultimate_protection_owners")
	check(not controller.is_busy() and bool(player.call("is_ultimate_protected")) and owners.size() == 1
		and owners.has(&"probe_owner"), "releasing its owner left the other owner intact")
	player.call("release_ultimate_protection", &"probe_owner")
	check(not bool(player.call("is_ultimate_protected")), "the probe owner releases itself")
	player.dash_cooldown_remaining = 0.0
	var dash_ok := bool(player.call("request_dash", Vector3.LEFT))
	check(not dash_ok or bool(player.call("is_contact_protected")), "Sand Step protection still works independently")
	await physics(steps(0.5))
	# Result releases.
	controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
	check(controller.request_activation() and bool(player.call("is_ultimate_protected")), "a sequence at the result")
	arena.finish_run(false, &"hit")
	await frames(6)
	check(int(arena.flow_state) == FLOW_RESULT and not bool(player.call("is_ultimate_protected")), "the result released the protection")
	# Restart releases (a fresh Player starts unprotected; the old one is freed).
	var again: Node = await new_arena(REAPER, &"last_harvest")
	pin_aim(again, Vector3.RIGHT)
	var old_player: Node3D = again.player
	check(await activate(again), "a sequence before Restart")
	again.toggle_pause()
	again.leave_paused_run(true)
	await frames(8)
	var restarted: Node = current_scene
	check(not is_instance_valid(old_player) and not bool((restarted.player as Node).call("is_ultimate_protected")),
		"Restart: the old player is gone and the new one is unprotected")
	paused = false


# -------------------------------------------------------------- cleanup --

func _test_cleanup() -> void:
	# Dragon travel: burns, queues, shot style, flames.
	var arena: Node = await new_arena(SCATTERGUNNER, &"dragon_breath")
	pin_aim(arena, Vector3.RIGHT)
	for x: float in [2.5, 3.2]:
		spawn(arena, TANK, Vector3(x, 0.0, 0.0), 300.0)
	await physics(2)
	check(await activate(arena), "Dragon Breath before travel")
	fire(arena, Vector3.RIGHT)
	await physics(8)
	var dragon: RefCounted = effect_of(arena)
	check(int(dragon.call("burn_count")) > 0 and not (arena.ultimates as Node).owned_visuals().is_empty(), "live burns and flames")
	arena.travel.debug_enabled = true
	arena.travel.debug_travel_now(true)
	await frames(8)
	check(int(dragon.call("burn_count")) == 0 and int(dragon.call("pending_spreads")) == 0
		and (arena.ultimates as Node).owned_visuals().is_empty(), "travel cleared burns, spreads and every flame")
	check(arena.player.ultimate_shot_sound == &"" and not bool(arena.player.ultimate_incendiary), "travel restored the normal report")
	check(int(dragon.call("pending_deaths")) == 0 and int(dragon.call("burst_visual_count")) == 0, "no stale death burst or burst visual")
	# Dragon result.
	var lost: Node = await new_arena(SCATTERGUNNER, &"dragon_breath")
	pin_aim(lost, Vector3.RIGHT)
	check(await activate(lost), "Dragon Breath at the result")
	lost.finish_run(false, &"hit")
	await frames(6)
	check((lost.ultimates as Node).closed and lost.player.ultimate_shot_sound == &"", "the result closed it and restored the report")
	# Crossfire result.
	var cross_arena: Node = await new_arena(SCATTERGUNNER, &"crossfire")
	pin_aim(cross_arena, Vector3.RIGHT)
	check(await activate(cross_arena), "Crossfire at the result")
	fire(cross_arena, Vector3.RIGHT)
	await physics(4)
	# CHANGED CONTRACT (Ultimate pixel-art pass): nothing is in flight any more; what a result
	# must remove are the live tracers of the instant volley.
	var cross_fx: Node = (cross_arena.ultimates as Node).pixel_fx
	check(int(cross_fx.call("transient_count")) > 0 and int(effect_of(cross_arena).get("volleys_resolved")) == 1,
		"live tracers of one resolved volley")
	cross_arena.finish_run(false, &"hit")
	await frames(6)
	check(int(cross_fx.call("transient_count")) == 0 and (cross_arena.ultimates as Node).owned_visuals().is_empty(),
		"the result removed every tracer")
	# Titan restart restores nothing stale; Title leaves no Ultimate node.
	var titan_arena: Node = await new_arena(REAPER, &"titan_scythe")
	check(await activate(titan_arena), "Titan before Restart")
	check(near(float(titan_arena.player.weapon_mesh.scale.x), 2.5), "the x2.5 scythe is visible")
	titan_arena.toggle_pause()
	titan_arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(near(float(fresh.player.weapon_mesh.scale.x), 1.0) and (fresh.player.ultimate_melee_modifier as Dictionary).is_empty(),
		"Restart starts with the normal scythe")
	fresh.toggle_pause()
	fresh.leave_paused_run(false)
	await frames(8)
	check(ultimate_nodes(root) == 0, "no Ultimate visual node survives at the title")


# --------------------------------------------------------------- stress --

func _test_stress() -> void:
	var arena: Node = await new_arena(SCATTERGUNNER, &"dragon_breath")
	var controller: Node = arena.ultimates
	pin_aim(arena, Vector3.RIGHT)
	check(int(arena.director.max_enemies) == 240, "the director keeps the shipped live cap of 240")
	var spawned := 0
	for gx in range(0, 16):
		for gz in range(-7, 8):
			if spawned >= 240:
				break
			var offset := Vector3(2.2 + float(gx) * 0.9, 0.0, float(gz) * 0.9)
			var path := TANK if (gx + gz) % 6 == 0 else WALKER
			if spawn(arena, path, offset, 1.0 if path == WALKER else 2.0, 1) != null:
				spawned += 1
	info("stress crowd spawned=%d" % spawned)
	check(spawned >= 200, "a dense crowd near the cap (%d)" % spawned)
	await physics(3)
	controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
	check(controller.request_activation(), "Dragon Breath in the dense crowd")
	var dragon: RefCounted = controller.effect
	var fire_timer := 0.0
	var max_burns := 0
	var max_queue := 0
	# 8 s window + at most 3 s of primary burn + 3 s of the last secondary burns.
	for step in range(steps(14.5)):
		fire_timer -= 1.0 / float(Engine.physics_ticks_per_second)
		if fire_timer <= 0.0 and bool(dragon.get("active")):
			fire(arena, Vector3.RIGHT)
			fire_timer = float(arena.player.get_attack_interval())
		await physics_frame
		max_burns = maxi(max_burns, int(dragon.call("burn_count")))
		max_queue = maxi(max_queue, int(dragon.call("pending_spreads")))
	info("stress snapshot %s kills=%d" % [str(dragon.call("snapshot")), int(arena.kill_count)])
	check(max_burns <= 32 and int(dragon.get("max_burns_seen")) <= 32, "never more than 32 live burns (%d)" % max_burns)
	check(max_queue <= 24 and int(dragon.get("max_queue_seen")) <= 24, "the spread queue never exceeds 24 (%d)" % max_queue)
	check(int(dragon.get("max_spread_queries_step")) <= 4, "at most 4 spread queries per step")
	check(int(dragon.get("deaths_queued")) > 0 and int(dragon.get("deaths_resolved")) > 0, "death bursts really happened")
	check(int(dragon.get("deaths_seen")) <= int(arena.kill_count), "the effect only saw accepted kills")
	check(int(dragon.get("death_duplicates")) == 0, "no accepted kill was notified twice")
	check(not controller.is_busy() and controller.owned_visuals().is_empty(), "the crowd scenario ended cleanly")
