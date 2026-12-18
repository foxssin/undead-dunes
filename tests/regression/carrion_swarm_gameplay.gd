extends SceneTree

# ---------------------------------------------------------------------------
# CARRION SWARM GAMEPLAY (docs/PASSIVES.md "Carrion Swarm"): the equipped
# Carrion Swarm in the REAL shipped Arena for all three characters, owned the
# GENUINE way (the Grounded achievement earned through real finished runs
# with 25 Carrion Vulture kills through GameProgress) and equipped in the
# loadout. Headless.
#
#   equip       not owned / owned only: no swarm effect, no card; equipped:
#               ONE effect + view, NO idle follower (nothing drawn between
#               waves), the card joins the pool, rank 0, HUD entry
#   strikes     real enemies: the first wave exactly when the ACTIVE
#               countdown runs out, identical 65 per bird for every
#               character (a maxed Weapon Damage tree changes nothing),
#               DamageSource.PASSIVE, never a direct weapon hit / qualified
#               time / Ultimate kill charge, a kill counted once by the ONE
#               kill pipeline, no strike at a corpse (the next wave is dry)
#   walls       rank III against a real thin wall: the enemy behind it is
#               never struck, the one in front is; every struck point has a
#               clear WORLD line (the test's own rays)
#   ranks       the real card: 5 birds, 3 distinct targets per bird, the
#               second wave exactly 0.65 s after the first, the next volley
#               7 s later, HUD numbers, the cry
#   lifecycle   pause and a level-up choice freeze it; travel drops the birds
#               in flight and the pending second wave (rank kept); Restart
#               composes a fresh base form; RESULT closes; Title frees it
#   density     the SHIPPED live cap of exactly 240 enemies
#               (DirectorRules.SHIPPED_MAX_LIVE_ENEMIES, never raised): waves
#               keep launching inside the documented query / ray budgets;
#               prints a DENSITY line
#
# Summary: "CARRION SWARM GAMEPLAY checks=N failures=M sections=K/6"; exit 1
# on any failure. All four persistence leases; in-memory profile stores; real
# files compared by SHA-256.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/carrion_swarm_gameplay.gd
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/carrion_swarm_rules.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const GROUNDED := &"carrion_vultures_defeated_25"
const RUN_FACTS := {"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes", "eligible": true}
const SECTION_MINIMUMS := {"equip": 18, "strikes": 20, "walls": 5, "ranks": 10, "lifecycle": 18, "density": 8}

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


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func require(value: bool, label: String) -> bool:
	check(value, "REQUIRED: " + label)
	return value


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
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	begin_section("equip")
	await _test_equip()
	end_section()
	begin_section("strikes")
	await _test_strikes()
	end_section()
	begin_section("walls")
	await _test_walls()
	end_section()
	begin_section("ranks")
	await _test_ranks()
	end_section()
	begin_section("lifecycle")
	await _test_lifecycle()
	end_section()
	begin_section("density")
	await _test_density()
	end_section()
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
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("CARRION SWARM GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func earn_grounded() -> bool:
	# The GENUINE route: a real eligible run with 25 Carrion Vulture kills
	# reaches its result; the service evaluates the achievement.
	var run: ProgressRun = gp.begin_run(RUN_FACTS.duplicate())
	if run == null:
		return false
	for index in range(25):
		run.record_kill(&"carrion_vulture")
	run.finish({"victory": false, "elapsed": 200.0, "kills": 25, "bosses_defeated": 0})
	await frames(2)
	return bool(gp.is_achievement_earned(GROUNDED))


func fresh_profile(equip_for: Array = [], earn: bool = true, extra: Callable = Callable()) -> bool:
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	for character_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(character_id, 40 * 1800)
	var ok := true
	if earn:
		ok = await earn_grounded()
	for character_id: Variant in equip_for:
		ok = ok and bool(gp.equip_passive(StringName(character_id), 0, Rules.ID).ok)
	if extra.is_valid():
		extra.call()
	return ok


func new_arena(character_index: int) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.set_ultimate(character_index, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 9191)
	arena.set("upgrade_seed", 9292)
	arena.set("area_seed", 77)
	for property in ["loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 9393)
	change_scene_to_node(arena)
	await frames(5)
	if arena.get("run_state") == null or arena.get("passives") == null:
		return null
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func swarm_of(arena: Node) -> RefCounted:
	return (arena.passives as Node).get("swarm") if arena != null and arena.get("passives") != null else null


func view_of(arena: Node) -> Node3D:
	return (arena.passives as Node).get("swarm_view")


func spawn(arena: Node, at: Vector3, health_multiplier: float = 1000.0) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(WALKER), {"health_multiplier": health_multiplier, "xp_reward": 0,
		"elite": false}, at)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func open_direction(arena: Node, distance: float) -> Vector3:
	# A flat direction from the player with a clear world line beyond
	# `distance` (room for the glide's tail).
	var space: PhysicsDirectSpaceState3D = (arena.player as Node3D).get_world_3d().direct_space_state
	var from: Vector3 = arena.player.global_position
	for index in range(16):
		var angle := TAU * float(index) / 16.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var end := from + direction * (distance + Rules.TAIL) + Vector3.UP * Rules.AIM_HEIGHT
		if space.intersect_ray(PhysicsRayQueryParameters3D.create(from + Vector3.UP * Rules.EYE_HEIGHT, end, 1)).is_empty():
			return direction
	return Vector3.RIGHT


func cluster(arena: Node, direction: Vector3, distance: float, health_multiplier: float = 1000.0) -> Array[Node3D]:
	# Three enemies around one point `distance` along `direction`.
	var result: Array[Node3D] = []
	var side := direction.cross(Vector3.UP).normalized()
	var centre: Vector3 = arena.player.global_position + direction * distance
	for offset: Vector3 in [Vector3.ZERO, side * 0.9 + direction * 0.4, -side * 0.9 + direction * 0.4]:
		var enemy := spawn(arena, centre + offset, health_multiplier)
		if enemy != null:
			result.append(enemy)
	return result


func wait_for(done: Callable, seconds: float) -> bool:
	for index in range(steps(seconds)):
		await physics_frame
		if bool(done.call()):
			return true
	return bool(done.call())


func health_of(enemy: Node3D) -> float:
	return float(enemy.get("health")) if enemy != null and is_instance_valid(enemy) else 0.0


func hits_on(effect: RefCounted, enemy: Node3D) -> int:
	var count := 0
	for entry: Dictionary in effect.call("hit_log"):
		count += 1 if int(entry.key) == enemy.get_instance_id() else 0
	return count


func all_hits_clear(arena: Node, effect: RefCounted) -> bool:
	var space: PhysicsDirectSpaceState3D = (arena.player as Node3D).get_world_3d().direct_space_state
	for entry: Dictionary in effect.call("hit_log"):
		var at: Vector3 = entry.at
		var aim: Vector3 = entry.enemy_aim
		if at.distance_to(aim) > 0.001 and not space.intersect_ray(PhysicsRayQueryParameters3D.create(at, aim, 1)).is_empty():
			return false
	return true


func distinct_per_bird(effect: RefCounted, cap: int) -> bool:
	var birds := {}
	for entry: Dictionary in effect.call("hit_log"):
		var key := "%d:%d" % [int(entry.wave), int(entry.bird)]
		var struck: Array = birds.get(key, [])
		if struck.has(int(entry.key)) or struck.size() >= cap:
			return false
		struck.append(int(entry.key))
		birds[key] = struck
	return true


# ------------------------------------------------------------------ equip --

func _test_equip() -> void:
	await fresh_profile([], false)
	var bare: Node = await new_arena(0)
	if not require(bare != null, "the bare arena composed"):
		return
	check(swarm_of(bare) == null and not (bare.player.upgrades as UpgradeState).get_eligible_ids().has(Rules.CARD_ID)
		and (bare.player.upgrades as UpgradeState).check_rank_up(Rules.CARD_ID) == UpgradeState.REASON_NOT_IN_POOL,
		"not owned: no swarm effect and never offered")
	check(await fresh_profile([]), "Grounded earned through a real run with 25 vulture kills; not equipped")
	var owned_only: Node = await new_arena(1)
	check(swarm_of(owned_only) == null and (owned_only.passives as Node).call("hud_state") == {},
		"owned but not equipped: the run has no swarm at all")
	check((gp.capture_run_build(&"desert_reaper").call("equipped_passives") as Array).is_empty(), "owning it equips nothing")
	for index in range(CHARACTER_IDS.size()):
		var character_id := CHARACTER_IDS[index]
		check(await fresh_profile([character_id]), "%s: earned and equipped" % character_id)
		var arena: Node = await new_arena(index)
		if not require(arena != null and swarm_of(arena) != null, "%s: the arena composed the swarm" % character_id):
			return
		check((arena.passives as Node).get_child_count() == 1 and bool((arena.passives as Node).call("has_passive", Rules.ID))
			and (arena.player.upgrades as UpgradeState).get_eligible_ids().has(Rules.CARD_ID)
			and int((arena.passives as Node).call("passive_rank", Rules.ID)) == 0,
			"%s: exactly one swarm view; the card joins the pool; rank 0 (base form from the start)" % character_id)
		var shown := 0
		for step_index in range(steps(1.5)):
			await physics_frame
			shown += (arena.passives as Node).owned_visuals().size()
		check(shown == 0 and int(swarm_of(arena).steps) > 0 and int(swarm_of(arena).call("live_count")) == 0,
			"%s: NO idle or orbiting follower between waves" % character_id)
	var hud: Dictionary = (current_scene.passives as Node).call("hud_state")
	check(StringName(hud.get("id", &"")) == Rules.ID and float(hud.get("damage", 0.0)) == Rules.DAMAGE
		and int(hud.get("birds", 0)) == 3 and int(hud.get("targets", 0)) == 1 and String(hud.get("line", "")).contains("Carrion Swarm"),
		"the HUD / inspector entry names Carrion Swarm with its base numbers")


# ---------------------------------------------------------------- strikes --

func _test_strikes() -> void:
	var equipped: bool = await fresh_profile(CHARACTER_IDS, true, func() -> void:
		for rank in range(3):
			gp.purchase_skill_node(&"gunslinger", &"gunslinger.weapon_damage"))
	check(equipped, "equipped for all three characters; the Gunslinger's Weapon Damage maxed")
	var per_hit: Array[float] = []
	for index in range(CHARACTER_IDS.size()):
		var arena: Node = await new_arena(index)
		if not require(arena != null, "%s: arena" % CHARACTER_IDS[index]):
			return
		var effect := swarm_of(arena)
		var target := spawn(arena, arena.player.global_position + open_direction(arena, 3.5) * 3.5)
		var before := health_of(target)
		check(await wait_for(func() -> bool: return int(effect.hits_confirmed) >= 3, Rules.INTERVAL + 1.5),
			"%s: the base wave's three birds strike" % CHARACTER_IDS[index])
		var waves: Array = effect.call("wave_log")
		check(waves.size() == 1 and absf(float(waves[0].clock) - Rules.INTERVAL) < 0.000001,
			"%s: the first wave exactly when the active countdown ran out" % CHARACTER_IDS[index])
		per_hit.append((before - health_of(target)) / maxf(1.0, float(hits_on(effect, target))))
		check(int(arena.combat.direct_hits) == 0 and int(arena.combat.qualifying_direct_hits) == 0,
			"%s: never a direct weapon hit or qualified time" % CHARACTER_IDS[index])
	check(per_hit.size() == 3 and is_equal_approx(per_hit[0], Rules.DAMAGE) and is_equal_approx(per_hit[1], Rules.DAMAGE)
		and is_equal_approx(per_hit[2], Rules.DAMAGE), "identical 65 per bird for all characters (%s)" % str(per_hit))
	# Kills through the ONE pipeline, attributed to PASSIVE, no Ultimate charge.
	var arena: Node = await new_arena(2)
	var effect := swarm_of(arena)
	var walker := spawn(arena, arena.player.global_position + open_direction(arena, 3.0) * 3.0, 1.0)
	walker.set("health", Rules.DAMAGE - 5.0)
	var kills_before := int(arena.kill_count)
	var economy_before := int(arena.progress_run.economy_kills)
	var ultimate_kills := int(arena.ultimates.charge.kills_counted)
	check(await wait_for(func() -> bool: return int(effect.kills) >= 1, Rules.INTERVAL + 1.5), "the walker is struck down")
	await physics(2)
	check(int(effect.kills) == 1 and int(arena.kill_count) == kills_before + 1 and int(effect.hits_attempted) == 1,
		"one strike, one kill in the run count; the other birds strike no corpse")
	check(not is_instance_valid(walker) or int(walker.get("death_cause")) == DamageSource.PASSIVE, "death attributed to PASSIVE")
	check(int(arena.progress_run.economy_kills) == economy_before + 1 and int(arena.direct_weapon_kills) == 0,
		"credited once to the played character's economy; not a direct weapon kill")
	check(int(arena.ultimates.charge.kills_counted) == ultimate_kills, "no Ultimate kill charge from the swarm")
	await physics(steps(Rules.INTERVAL + 0.5))
	check(int(effect.kills) == 1 and int(effect.hits_attempted) == 1 and int(effect.dry_waves) >= 1,
		"no strike at the corpse, no second kill credit (the next wave is consumed)")


# ------------------------------------------------------------------ walls --

func _test_walls() -> void:
	check(await fresh_profile([&"gunslinger"]), "equipped")
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the wall arena composed"):
		return
	var effect := swarm_of(arena)
	for rank in range(Rules.MAX_RANK):
		arena.player.upgrades.apply(Rules.CARD_ID)
	var direction := open_direction(arena, 5.0)
	var origin: Vector3 = arena.player.global_position
	# A real 0.1 m wall 4 m out; a Walker (radius 0.45) 0.55 m behind its centre.
	var wall := StaticBody3D.new()
	wall.name = "CarrionTestWall"
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(5.0, 3.0, 0.1)
	shape.shape = box
	wall.add_child(shape)
	arena.add_child(wall)
	wall.global_position = origin + direction * 4.0 + Vector3.UP * 1.5
	wall.global_basis = Basis.looking_at(direction, Vector3.UP)
	await physics(2)
	var front := spawn(arena, origin + direction * 3.0)
	var guarded := spawn(arena, origin + direction * 4.55)
	await physics(2)
	var guarded_before := health_of(guarded)
	var front_before := health_of(front)
	await physics(steps(Rules.INTERVAL + Rules.SECOND_WAVE_DELAY + 1.5))
	print("WALLS carrion_swarm contact_blocked=%d los_blocked=%d walls_hit=%d" % [int(effect.contact_blocked),
		int(effect.los_blocked), int(effect.walls_hit)])
	check(is_equal_approx(health_of(guarded), guarded_before) and hits_on(effect, guarded) == 0,
		"the enemy behind the thin wall is never struck")
	check(hits_on(effect, front) >= 5 and is_equal_approx(front_before - health_of(front), Rules.DAMAGE * float(hits_on(effect, front))),
		"the enemy in front of it takes the strikes")
	check(all_hits_clear(arena, effect) and distinct_per_bird(effect, Rules.PIERCE_TARGETS) and int(effect.walls_hit) >= 1,
		"every struck point has a clear WORLD line; glides stop at the wall; distinct per bird")


# ------------------------------------------------------------------ ranks --

func _test_ranks() -> void:
	check(await fresh_profile([&"desert_reaper"]), "equipped")
	var arena: Node = await new_arena(1)
	if not require(arena != null, "the ranks arena composed"):
		return
	var effect := swarm_of(arena)
	var controller: Node = arena.passives
	cluster(arena, open_direction(arena, 4.0), 4.0)
	var expected := [[5, 1, 1], [5, 3, 1], [5, 3, 2]]
	var ranks_ok := true
	for rank in range(Rules.MAX_RANK):
		arena.player.upgrades.apply(Rules.CARD_ID)
		var hud: Dictionary = controller.call("hud_state")
		ranks_ok = ranks_ok and (int(hud.birds) == expected[rank][0] and int(hud.targets) == expected[rank][1]
			and int(hud.waves) == expected[rank][2] and int(hud.rank) == rank + 1)
	check(ranks_ok and String((controller.call("hud_state") as Dictionary).line).contains("Carrion Swarm III"),
		"the real card: 5 birds, then 3 targets per bird, then two waves (HUD)")
	check(await wait_for(func() -> bool: return (effect.call("wave_log") as Array).size() >= 2, Rules.INTERVAL + 1.0),
		"a volley: two waves")
	var waves: Array = effect.call("wave_log")
	check(int(waves[0].kind) == Rules.WAVE_FIRST and int(waves[1].kind) == Rules.WAVE_SECOND and int(waves[0].birds) == 5
		and int(waves[1].birds) == 5 and int(waves[1].cap) == 3, "two full waves of five birds, three targets each")
	# The first physics step at or after 0.65 active seconds (exactly 0.65 at
	# the shipped 60 Hz).
	var tick := 1.0 / float(Engine.physics_ticks_per_second)
	var delay := ceilf((Rules.SECOND_WAVE_DELAY - 0.000001) / tick) * tick
	check(absf(float(waves[1].clock) - float(waves[0].clock) - delay) < 0.000001,
		"the second wave exactly on the 0.65 s active-time boundary (%.6f s)" % delay)
	await physics(steps(1.0))
	check(distinct_per_bird(effect, Rules.PIERCE_TARGETS) and int(effect.hits_confirmed) >= 10,
		"every bird strikes; no bird strikes an enemy twice or more than three")
	check(await wait_for(func() -> bool: return (effect.call("wave_log") as Array).size() >= 3, Rules.INTERVAL),
		"the next volley")
	waves = effect.call("wave_log")
	check(absf(float(waves[2].clock) - float(waves[0].clock) - Rules.INTERVAL) < 0.000001, "volleys exactly 7 active seconds apart")
	check(int(effect.cry_requests) == int(effect.waves) and int((ga.sfx_counts as Dictionary).get(Rules.CRY_SFX, 0)) >= 1,
		"one cry request per launched wave, heard through GameAudio")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	check(await fresh_profile([&"gunslinger"]), "equipped")
	var arena: Node = await new_arena(0)
	if not require(arena != null, "the lifecycle arena composed"):
		return
	var controller: Node = arena.passives
	var effect := swarm_of(arena)
	cluster(arena, open_direction(arena, 3.5), 3.5)
	await physics(steps(0.5))
	arena.toggle_pause()
	var paused_steps := int(effect.steps)
	var paused_cooldown := float(effect.cooldown)
	await physics(steps(1.5))
	check(int(effect.steps) == paused_steps and float(effect.cooldown) == paused_cooldown, "pause freezes the countdown")
	arena.toggle_pause()
	var clock := float(effect.clock)
	await physics(1)
	check(float(effect.clock) - clock <= Rules.MAX_STEP + 0.0001, "no catch-up after the pause")
	arena.run_state.add_xp(arena.run_state.xp_to_next_level())
	arena.check_level_up()
	await frames(4)
	check(int(arena.flow_state) == FLOW_UPGRADE, "a real level-up choice is open")
	var choice_steps := int(effect.steps)
	await physics(steps(1.5))
	check(int(effect.steps) == choice_steps, "a choice freezes the swarm")
	var offer: Array[StringName] = arena.level_ups.current_offer
	if offer.has(Rules.CARD_ID):
		arena.level_ups.choose(Rules.CARD_ID)
	elif not offer.is_empty():
		arena.level_ups.choose(offer[0])
	await frames(4)
	check(int(arena.flow_state) == FLOW_PLAYING, "the run resumes")
	# Rank III, then travel right after a wave launched (birds in flight, the
	# second wave pending).
	while int(controller.call("passive_rank", Rules.ID)) < Rules.MAX_RANK:
		arena.player.upgrades.apply(Rules.CARD_ID)
	var waves_before := int(effect.waves)
	check(await wait_for(func() -> bool: return int(effect.waves) > waves_before, Rules.INTERVAL + 0.5)
		and int(effect.call("live_count")) > 0 and float(effect.call("second_wave_left")) > 0.0,
		"a wave in flight with its second wave pending")
	var seconds_dropped := int(effect.seconds_dropped)
	var second_waves := int(effect.second_waves)
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	var attempted := int(effect.hits_attempted)
	var travel_frames := 0
	var shown_during := 0
	for index in range(240):
		if int(arena.flow.state) == RunFlow.State.AREA_TRAVEL:
			travel_frames += 1
			shown_during += (controller.call("owned_visuals") as Array).size()
		elif travel_frames > 0 and arena.flow.is_playing():
			break
		await process_frame
	check(travel_frames > 0 and shown_during == 0, "nothing shows during AREA_TRAVEL")
	check(int(effect.call("live_count")) == 0 and int(effect.seconds_dropped) == seconds_dropped + 1
		and int(effect.second_waves) == second_waves and int(effect.hits_attempted) == attempted and int(effect.transient_resets) >= 1,
		"travel dropped the birds and the pending second wave (nothing lands later)")
	check(swarm_of(arena) == effect and int(controller.call("passive_rank", Rules.ID)) == Rules.MAX_RANK
		and controller.get_child_count() == 1, "the SAME effect keeps its rank in the new area")
	# Restart: a fresh base form.
	var old_controller: Node = controller
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != arena and not is_instance_valid(old_controller), "Restart freed the old controller")
	check(swarm_of(fresh) != null and int((fresh.passives as Node).call("passive_rank", Rules.ID)) == 0
		and int(swarm_of(fresh).hits_attempted) == 0, "Restart: a fresh base-form swarm")
	# Result: nothing afterwards.
	fresh.director.spawning_enabled = false
	fresh.run_state.immunity_remaining = 1.0e6
	fresh.combat.clear_transient_actors(null)
	await physics(2)
	var result_effect := swarm_of(fresh)
	var victims := cluster(fresh, open_direction(fresh, 3.5), 3.5)
	check(await wait_for(func() -> bool: return int(result_effect.hits_confirmed) >= 1, Rules.INTERVAL + 1.5),
		"the fresh swarm strikes")
	fresh.finish_run(false, &"hit")
	await frames(6)
	var health_at_result := victims.map(func(enemy: Node3D) -> float: return health_of(enemy))
	var attempted_at_result := int(result_effect.hits_attempted)
	await physics(steps(Rules.INTERVAL + 1.0))
	check(int(fresh.flow_state) == FLOW_RESULT and bool(result_effect.closed) and int(result_effect.hits_attempted) == attempted_at_result
		and victims.map(func(enemy: Node3D) -> float: return health_of(enemy)) == health_at_result,
		"RESULT closes the passive: no strike afterwards")
	check((fresh.passives as Node).owned_visuals().is_empty(), "nothing shows under the result")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(root.find_children("CarrionSwarmView", "", true, false).is_empty(), "no swarm view survives at the Title")


# ---------------------------------------------------------------- density --

func _test_density() -> void:
	await fresh_profile([&"scattergunner"])
	var arena: Node = await new_arena(2)
	if not require(arena != null, "the density arena composed"):
		return
	var effect := swarm_of(arena)
	for rank in range(Rules.MAX_RANK):
		arena.player.upgrades.apply(Rules.CARD_ID)
	var director: Node = arena.director
	var shipped_cap := int(director.max_enemies)
	check(shipped_cap == 240 and DirectorRules.SHIPPED_MAX_LIVE_ENEMIES == 240, "the shipped live cap is exactly 240 (%d)" % shipped_cap)
	var origin: Vector3 = arena.player.global_position
	var live_before := int(director.call("live_enemy_count"))
	var spawned: Array[Node3D] = []
	for ring in range(10):
		for index in range(30):
			var angle := TAU * float(index) / 30.0 + float(ring) * 0.1
			var radius := 1.6 + float(ring) * 0.75
			var enemy := spawn(arena, origin + Vector3(cos(angle), 0.0, sin(angle)) * radius)
			if enemy != null:
				spawned.append(enemy)
	check(spawned.size() == 240 - live_before and int(director.call("live_enemy_count")) == 240
		and spawn(arena, origin + Vector3(9.5, 0.0, 0.0)) == null,
		"shipped: the crowd fills EXACTLY 240 live enemies; every further placement is refused (%d admitted)" % spawned.size())
	var slowest := 0
	var total := 0
	var measured := 0
	for index in range(steps(Rules.INTERVAL * 2.0 + 1.0)):
		var started := Time.get_ticks_usec()
		await physics_frame
		var spent := Time.get_ticks_usec() - started
		slowest = maxi(slowest, spent)
		total += spent
		measured += 1
	check(int(effect.waves) >= 4 and int(effect.hits_confirmed) >= 20, "the 240 crowd: both waves of two volleys strike")
	check(int(effect.max_launch_shapes) == 1 and int(effect.max_launch_checks) <= Rules.CLUSTER_SEEDS * Rules.CANDIDATE_BUDGET
		and int(effect.max_launch_rays) <= Rules.LOS_RAY_BUDGET + Rules.MEMBER_RAY_BUDGET + Rules.RANK_ONE_BIRDS,
		"each launch: ONE bounded query, at most 16 x 48 checks and 6 + 4 + 5 rays")
	check(int(effect.max_step_shapes) <= Rules.MAX_BIRDS and int(effect.max_step_rays) <= Rules.MAX_BIRDS * (1 + Rules.BIRD_QUERY_BUDGET)
		and int(effect.max_live_birds) <= Rules.MAX_BIRDS,
		"each step: at most one capsule query and 1 + 6 rays per bird, at most 10 birds")
	check(int(director.call("live_enemy_count")) <= 240 and int(effect.cry_requests) == int(effect.waves)
		and int(effect.rend_requests) <= int(effect.steps) and distinct_per_bird(effect, Rules.PIERCE_TARGETS),
		"the cap holds; one cry per wave, at most one rend per step; distinct per bird")
	check((arena.passives as Node).owned_visuals().size() <= int(view_of(arena).call("pool_size")), "pooled visuals only")
	print("DENSITY carrion_swarm enemies=240 frames=%d avg_us=%d max_us=%d waves=%d hits=%d max_step_rays=%d" % [measured,
		total / maxi(measured, 1), slowest, int(effect.waves), int(effect.hits_confirmed), int(effect.max_step_rays)])
