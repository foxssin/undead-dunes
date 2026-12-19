extends SceneTree

# ---------------------------------------------------------------------------
# NECROPOLIS DEMI-MUTATED REAPER: data, arrivals and registration of the
# Reaper in the REAL arena (scenes/run/arena.tscn) serving the Necropolis,
# MemoryProfileStore leases only. The tree stays paused and every run frame is
# an explicit Arena.advance_frame() step, so no body moves and every arrival
# comes from the controller's own schedule.
#
#   data      the plan on the Necropolis map only (Desert / Cistern have none,
#             no spawn stage lists the Reaper), its sanitized numbers, the
#             regular definition with its lunge tuning (0.7 s plant, 4 m,
#             1 s recovery, HP only, no tracking), the REAL visual
#             (demi_reaper.tscn, turned 180 degrees), the existing pixel lane
#             palette, the untouched Necromancer plan, EN/DE/PL name
#   gating    every mode composes the controller on the Necropolis, the Desert
#             never; no Reaper before 180 s of REAL time (a doubled pacing
#             clock does not open it), none while spawning is disabled, one
#             at 180 s, never more than three, a fourth is refused
#   pressure  an encounter arrival hold and the boss window pause arrivals
#   rewards   real shots: the Reaper's kill pays like any regular kill and the
#             controller forgets it
#   reset     a travel-style clear-up frees the cap; Restart composes a fresh
#             controller; the Desert stays without Reapers
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/necropolis_demi_reaper.gd
# Prints "SECTION <name> checks=N" and "NECROPOLIS DEMI REAPER checks=N
# failures=M sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")
const PlanScript := preload("res://scripts/definitions/demi_reaper_plan.gd")
const Art := preload("res://scripts/presentation/enemy_specialist_pixel_art.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const NECROPOLIS := "res://data/maps/necropolis.tres"
const REAPER := "res://data/enemies/demi_reaper.tres"
const WALKER := "res://data/enemies/walker.tres"
const VISUAL := "res://scenes/actors/visuals/necropolis/demi_reaper.tscn"
const REAPER_SCENE := "res://scenes/enemies/demi_reaper.tscn"
const PLAYABLE_REAPER_LOOK := "res://data/appearances/desert_reaper.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const FLOW_PLAYING := 0
const ROOM := Rect2(-48, -43, 96, 86)
const SEED := 6161
const STEP := 0.1
# Open floor: the central lane north of the start and both outer roads.
const LANE := Vector3(0, 0.05, -8)
const WEST_ROAD := Vector3(-29, 0.05, 0)
const EAST_ROAD := Vector3(29, 0.05, 0)
const HOLD_OWNER := &"demi_reaper_test"
# Exactly the unconditional checks of each section (no section may pass short).
const SECTION_MINIMUMS := {"data": 20, "gating": 17, "pressure": 6, "rewards": 8, "reset": 7}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var store: MemoryProfileStore
var _shot_serial := 300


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


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved := {"mode": int(session.selected_mode), "character": int(session.selected_character), "map": session.selected_map_id}
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	_test_data()
	await _test_gating()
	await _test_pressure()
	await _test_rewards()
	await _test_reset()
	paused = false
	session.selected_map_id = &"desert_dunes"
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_mode = int(saved.mode)
	session.selected_character = int(saved.character)
	session.selected_map_id = saved.map
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count >= int(SECTION_MINIMUMS[name_value]):
			complete += 1
		else:
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
	print("NECROPOLIS DEMI REAPER checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func lease_earned() -> void:
	# An earned Necropolis (the verified Gravebound Pursuer path, as necropolis_run).
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store})
	var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"})
	run.record_kill(&"gravebound_pursuer", 61)
	run.record_scheduled_boss(61)
	run.record_hunter_victory(61, &"gravebound_pursuer")
	run.abandon()


func new_arena(map_id: StringName, mode: int = 0) -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = mode
	session.selected_map_id = map_id
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, SEED)
	change_scene_to_node(arena)
	await frames(6)
	if is_instance_valid(arena) and arena.get("director") != null and not bool(arena.get("entry_refused")):
		arena.director.spawning_enabled = false
		arena.run_state.immunity_remaining = 1.0e6
	root.gui_release_focus()
	return arena


func necropolis_arena(mode: int = 0) -> Node:
	# A paused Necropolis arena at 185 s (past the Reaper gate), clean floor.
	var arena: Node = await new_arena(&"necropolis", mode)
	paused = true
	arena.elapsed_time = 185.0
	return arena


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func run_for(arena: Node, seconds: float) -> void:
	for index in range(roundi(seconds / STEP)):
		if int(arena.flow_state) != FLOW_PLAYING:
			return
		arena.advance_frame(STEP)


func reaper_at(arena: Node, point: Vector3) -> Node3D:
	return arena.demi_reapers.spawn_reaper(float(arena.elapsed_time), point)


func living(arena: Node) -> int:
	return int(arena.demi_reapers.living_reapers())


func reapers_in(arena: Node) -> Array[Node3D]:
	# Every living Reaper body under Enemies, whoever spawned it.
	var found: Array[Node3D] = []
	for enemy in arena.enemies.get_children():
		if enemy.definition != null and enemy.definition.id == &"demi_reaper" and not bool(enemy.get("is_dead")):
			found.append(enemy)
	return found


func require(nodes: Array, label: String) -> bool:
	# A missing fixture actor fails the section visibly instead of aborting
	# the coroutine on a null access (the section then also stays short).
	for node: Variant in nodes:
		if node == null or not is_instance_valid(node):
			check(false, label)
			return false
	return true


func shot(arena: Node) -> HitProvenance:
	# The provenance a real player bullet carries (named player identity).
	_shot_serial += 1
	var id: int = arena.player.get_instance_id()
	return HitProvenance.new(CombatTeam.PLAYER, id, DamageSource.PROJECTILE, &"pistol", &"primary_shot", _shot_serial,
		_shot_serial, CombatTeam.PLAYER, id)


func shoot_dead(arena: Node, enemy: Node3D) -> bool:
	if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return false
	enemy.take_provenanced_hit(float(enemy.get("health")) + 1.0, shot(arena))
	return bool(enemy.get("is_dead"))


func staged(map: MapDefinition, definition: EnemyDefinition) -> bool:
	for stage in map.spawn_stages:
		for enemy in stage.enemies:
			if enemy == definition:
				return true
	return false


# ------------------------------------------------------------------- data --

func _test_data() -> void:
	begin("data")
	var necropolis := load(NECROPOLIS) as MapDefinition
	var source: Resource = necropolis.demi_reaper_plan
	check(source != null and source.get_script() == PlanScript and bool(source.call(&"is_usable")),
		"the Necropolis map carries a usable DemiReaperPlan")
	var plan: Resource = source.call(&"sanitized")
	check(is_equal_approx(float(plan.get(&"first_arrival_seconds")), 180.0) and int(plan.get(&"max_alive")) == 3,
		"Reapers from 180 s, at most three alive")
	check(is_equal_approx(float(plan.get(&"arrival_interval_seconds")), 15.0)
		and is_equal_approx(float(plan.get(&"wall_margin")), 0.4), "one arrival per 15 s, 0.4 m wall margin")
	var reaper := load(REAPER) as EnemyDefinition
	check(plan.get(&"reaper") == reaper and reaper.id == &"demi_reaper" and not reaper.is_boss_definition()
		and reaper.max_alive == 3 and reaper.xp_reward > 0, "the Reaper is a regular rewarded enemy, max_alive 3")
	check(reaper.scene != null and reaper.scene.resource_path == REAPER_SCENE and reaper.melee_attack == null
		and reaper.special_attack == null, "its own gameplay scene; the charge module is its only attack")
	var lunge := reaper.charge_attack.sanitized() if reaper.charge_attack != null else null
	check(lunge != null and is_equal_approx(lunge.telegraph_seconds, 0.7) and is_equal_approx(lunge.charge_distance, 4.0)
		and is_equal_approx(lunge.recover_seconds, 1.0), "a 0.7 s plant, a 4 m lunge and a 1 s recovery survive sanitizing")
	check(lunge != null and lunge.hp_damage > 0.0 and not lunge.infects and lunge.attack_key == &"demi_reaper_lunge",
		"HP damage only (no infection) under its own attack key")
	check(lunge != null and not lunge.tracking_enabled and lunge.enemy_damage == 0.0 and lunge.enemy_shove_distance == 0.0,
		"no tracking and no enemy impacts")
	check(lunge != null and lunge.circle_radius < lunge.charge_distance and lunge.trigger_distance > lunge.circle_radius,
		"it plants inside its lunge reach and only telegraphs near the player")
	var look := reaper.appearance
	check(look != null and look.uses_custom_body() and look.visual_scene != null and look.visual_scene.resource_path == VISUAL,
		"its appearance uses the authored demi_reaper.tscn as the real visual")
	check(is_zero_approx(look.yaw_offset_degrees) and not look.procedural_pose and not look.face_movement,
		"the eight-way billboard needs no extra rotation or procedural pose")
	check(look.default_visual == look.visual_scene and look.has_default_visual(), "the same art is its stored original")
	check(look.resource_path != PLAYABLE_REAPER_LOOK and look.visual_scene.resource_path.find("necropolis") >= 0,
		"unrelated to the playable Desert Reaper's look")
	var desert := load("res://data/maps/desert_dunes.tres") as MapDefinition
	var cistern := load("res://data/maps/sunken_cistern.tres") as MapDefinition
	check(desert.demi_reaper_plan == null and cistern.demi_reaper_plan == null, "Necropolis-exclusive: no other world has a plan")
	check(not staged(necropolis, reaper) and not staged(desert, reaper) and not staged(cistern, reaper),
		"no spawn stage lists the Reaper (the seeded budget mix is untouched)")
	var necro: Resource = (necropolis.necromancer_plan as Resource).call(&"sanitized")
	check(is_equal_approx(float(necro.get(&"first_arrival_seconds")), 90.0) and int(necro.get(&"max_casters")) == 2,
		"the Necromancer plan keeps its own numbers")
	var broken: Resource = PlanScript.new()
	broken.set(&"max_alive", 99)
	broken.set(&"first_arrival_seconds", NAN)
	var clean: Resource = broken.call(&"sanitized")
	check(not bool(broken.call(&"is_usable")) and int(clean.get(&"max_alive")) == 8
		and is_equal_approx(float(clean.get(&"first_arrival_seconds")), 180.0), "a plan without a Reaper is unusable; bad numbers are bounded")
	for entry: Array in [["en", "Demi-mutated Reaper"], ["de", "Halbmutierter Schnitter"], ["pl", "Półzmutowany Żniwiarz"]]:
		gl.set_locale_now(String(entry[0]))
		check(TranslationServer.translate(reaper.display_name) == String(entry[1]), "%s name: %s" % entry)
	gl.set_locale_now("en")


# ----------------------------------------------------------------- gating --

func _test_gating() -> void:
	begin("gating")
	lease_earned()
	var desert: Node = await new_arena(&"desert_dunes", 0)
	check(desert.demi_reapers == null, "the Desert Dunes compose no DemiReaperController")
	for mode: int in [1, 2]:
		var timed: Node = await new_arena(&"necropolis", mode)
		check(timed.demi_reapers != null and bool(timed.demi_reapers.enabled), "Necropolis mode %d hosts the Reaper" % mode)
	var arena: Node = await new_arena(&"necropolis", 0)
	var controllers: Node = arena.get_node("Controllers")
	check(arena.demi_reapers != null and bool(arena.demi_reapers.enabled) and arena.necromancers != null
		and controllers.get_child(controllers.get_child_count() - 1) == arena.reward_chests,
		"Endless hosts it beside the Necromancers; the reward chests stay the last controller")
	paused = true
	arena.director.spawning_enabled = true
	arena.elapsed_time = 170.0
	run_for(arena, 1.0)
	check(living(arena) == 0 and reapers_in(arena).is_empty(), "no Reaper before 180 s")
	arena.director.spawning_enabled = false
	arena.elapsed_time = 185.0
	run_for(arena, 1.0)
	check(living(arena) == 0, "no Reaper while the director's schedule is disabled")
	arena.director.spawning_enabled = true
	arena.advance_frame(STEP)
	check(living(arena) == 1, "exactly one Reaper arrives once the gate is open (%d)" % living(arena))
	var found := reapers_in(arena)
	var first: Node3D = found[0] if found.size() == 1 else null
	if not require([first], "the arrived Reaper is under Enemies"):
		await to_title()
		return
	check(AreaBounds.is_placeable(ROOM, arena.areas.get_blocked_zones(), first.global_position, 1.0)
		and DamageSource.is_reward_target(first), "it arrives inside the walls, off the scenery, as a regular reward target")
	check(first.has_method(&"lunge_reach") and first.get("room") == ROOM and is_equal_approx(float(first.get("wall_margin")), 0.4),
		"the Reaper body got the room before entering the tree")
	check(bool(first.call("uses_custom_visual")) and not first.is_in_group(&"raised_minions")
		and not first.is_in_group(&"summoned_enemies"), "the authored visual is bound; it is no summoned or raised minion")
	arena.advance_frame(STEP)
	check(living(arena) == 1, "no second Reaper before the 15 s interval")
	var most := 0
	for index in range(8):
		arena.elapsed_time += 15.0
		arena.advance_frame(STEP)
		most = maxi(most, living(arena))
	check(most == 3 and reapers_in(arena).size() == 3, "more follow and never more than three live at once (%d)" % most)
	check(int(arena.director.live_by_id.get(&"demi_reaper", 0)) == 3, "the director's per-type count agrees")
	arena.director.spawning_enabled = false
	check(reaper_at(arena, LANE) == null, "a fourth Reaper is refused while three live")
	# The REAL run clock gates arrivals: a doubled pacing clock does not.
	var paced: Node = await new_arena(&"necropolis", 0)
	paused = true
	paced.director.set_pacing_scale(2.0)
	paced.director.spawning_enabled = true
	paced.elapsed_time = 100.0
	run_for(paced, 1.0)
	check(float(paced.director.get_pacing_time()) >= 180.0 and String(paced.call("_necromancer_pause_reason")) == "",
		"staging: the pacing clock is past 180 s and no pressure window is open")
	check(living(paced) == 0 and int(paced.demi_reapers.reapers_spawned) == 0, "no Reaper at 101 s of real time")
	paced.elapsed_time = 185.0
	paced.advance_frame(STEP)
	check(living(paced) == 1, "the same arena admits one at 185 s of real time")
	await to_title()


# --------------------------------------------------------------- pressure --

func _test_pressure() -> void:
	begin("pressure")
	lease_earned()
	var arena: Node = await necropolis_arena()
	var reapers: Node = arena.demi_reapers
	arena.director.spawning_enabled = true
	arena.director.set_arrival_hold(HOLD_OWNER, true)
	run_for(arena, 1.0)
	check(living(arena) == 0 and int(reapers.pressure_pauses) == 1 and int(reapers.arrivals_refused) == 0,
		"an encounter arrival hold pauses arrivals (one pause, no refusal)")
	arena.director.release_owner(HOLD_OWNER)
	arena.advance_frame(STEP)
	check(living(arena) == 1, "released: the Reaper arrives on the next frame")
	var due: float = arena.bosses.schedule.next_event_time
	check(due > float(arena.elapsed_time), "staging: the Endless boss is still ahead (%.1f s)" % due)
	# The next arrival is already due (interval long past), so only the window
	# can hold it back; the boss step runs before the Reaper step of a frame.
	var spawned: int = reapers.reapers_spawned
	var pauses: int = reapers.pressure_pauses
	arena.elapsed_time = due - 0.05
	arena.advance_frame(STEP)
	check(bool(arena.bosses.is_event_active()), "the boss event starts")
	arena.elapsed_time += 20.0
	run_for(arena, 1.0)
	check(int(reapers.reapers_spawned) == spawned and int(reapers.pressure_pauses) == pauses + 1,
		"no arrival during the boss window, although the interval has passed")
	check(living(arena) <= 1, "the living Reaper may stay; nothing is added")
	arena.director.spawning_enabled = false
	await to_title()


# ---------------------------------------------------------------- rewards --

func _test_rewards() -> void:
	begin("rewards")
	lease_earned()
	var arena: Node = await necropolis_arena()
	var reapers: Node = arena.demi_reapers
	var reaper := reaper_at(arena, LANE)
	if not require([reaper], "a Reaper stands on the central lane"):
		await to_title()
		return
	check(StringName(reaper.get_meta(DamageSource.PROVENANCE_META, &"")) == DamageSource.PROVENANCE_REGULAR,
		"it carries the regular reward provenance")
	var full := float(reaper.get("health"))
	reaper.take_provenanced_hit(100.0, shot(arena))
	check(not bool(reaper.get("is_dead")) and is_equal_approx(float(reaper.get("health")), full - 100.0),
		"a real shot damages the Reaper without killing it")
	var kills: int = arena.kill_count
	var runtime: int = arena.progress_run.runtime_kills
	var dropped: int = arena.shards.model.dropped_total
	var coin_rolls: int = arena.coins.rolls
	var medkit_rolls: int = arena.medkits.rolls
	var reported: int = arena.ultimates.kills_reported
	var raised: int = arena.raised_minion_deaths
	var xp := int(reaper.get_xp_reward())
	check(shoot_dead(arena, reaper), "the Reaper is shot dead")
	check(int(arena.kill_count) == kills + 1 and int(arena.progress_run.runtime_kills) == runtime + 1
		and int(arena.progress_run.kills_by_enemy.get("demi_reaper", 0)) == 1, "its kill counts once, with its own progress fact")
	check(xp > 0 and int(arena.shards.model.dropped_total) == dropped + xp, "its XP drops as a shard (%d)" % xp)
	check(int(arena.coins.rolls) == coin_rolls + 1 and int(arena.medkits.rolls) == medkit_rolls + 1,
		"it rolls for a Coin and a medkit like any regular kill")
	check(int(arena.ultimates.kills_reported) == reported + 1 and int(arena.raised_minion_deaths) == raised,
		"the Ultimate controller hears the kill; it never takes the raised-minion branch")
	check(living(arena) == 0 and int(reapers.tracked_reapers()) == 0, "the controller forgets the dead Reaper at once")
	await to_title()


# ------------------------------------------------------------------ reset --

func _test_reset() -> void:
	begin("reset")
	lease_earned()
	var arena: Node = await necropolis_arena()
	var reapers: Node = arena.demi_reapers
	var west := reaper_at(arena, WEST_ROAD)
	var east := reaper_at(arena, EAST_ROAD)
	var lane := reaper_at(arena, LANE)
	check(west != null and east != null and lane != null and living(arena) == 3, "three Reapers stand")
	arena.combat.clear_transient_actors(null)
	check(living(arena) == 0 and int(reapers.tracked_reapers()) == 0 and reapers_in(arena).is_empty(),
		"a travel-style clear-up leaves no Reaper behind and frees the cap")
	check(reaper_at(arena, LANE) != null and living(arena) == 1, "a later arrival is admitted again")
	var old_arena := arena.get_instance_id()
	var old_controller := reapers.get_instance_id()
	paused = false
	arena.call("toggle_pause")
	await frames(2)
	arena.call("leave_paused_run", true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != null and fresh.get_instance_id() != old_arena and fresh.get("demi_reapers") != null
		and fresh.demi_reapers.get_instance_id() != old_controller, "Restart composes a fresh controller")
	check(int(fresh.demi_reapers.reapers_spawned) == 0 and int(fresh.demi_reapers.living_reapers()) == 0
		and int(fresh.demi_reapers.tracked_reapers()) == 0, "with no count carried over")
	var desert: Node = await new_arena(&"desert_dunes", 0)
	paused = true
	var kills: int = desert.kill_count
	var walker: Node3D = desert.director.spawn_definition(load(WALKER) as EnemyDefinition, {}, Vector3(6, 0.05, 6))
	check(walker != null and shoot_dead(desert, walker) and int(desert.kill_count) == kills + 1,
		"ordinary Desert Walker kills still count")
	desert.elapsed_time = 400.0
	desert.director.spawning_enabled = true
	run_for(desert, 2.0)
	desert.director.spawning_enabled = false
	check(desert.demi_reapers == null and int(desert.director.live_by_id.get(&"demi_reaper", 0)) == 0,
		"the Desert never gets a Reaper, even late with its schedule running")
	paused = false
	await to_title()
