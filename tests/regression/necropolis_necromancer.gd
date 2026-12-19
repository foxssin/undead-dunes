extends SceneTree

# ---------------------------------------------------------------------------
# NECROPOLIS NECROMANCER: the caster and its raised Walkers in the REAL arena
# (scenes/run/arena.tscn) serving the Necropolis, MemoryProfileStore leases
# only. The tree stays paused and every run frame is an explicit
# Arena.advance_frame() step, so caster and Walkers never move and every
# grave point comes from the seeded controller stream.
#
#   data      the plan on the Necropolis map only (Desert / Cistern have none),
#             its sanitized numbers, the caster definition and its REAL
#             visual (necromancer.tscn, turned 180 degrees), the plain Walker
#             as minion, no stage entry, EN/DE/PL name, the jade grave style
#   gating    every mode composes the controller on the Necropolis, the Desert
#             never; no caster before 90 s, none while spawning is disabled,
#             one at 90 s, never more than two, a third is refused
#   raise     the caster shows two jade grave warnings in clear space, holds
#             their reservation, raises nothing before 1.5 s, then two marked
#             Walkers through that reservation (released afterwards); the
#             warning fill is pixel-stepped; the release cue ends; raised
#             Walkers keep their melee; an ordinary Walker stays unmarked
#   caps      6 per caster, 12 in total INCLUDING orphans of a dead caster,
#             capacity of the director limits a raise, views are reused
#   cancel    killing or removing a caster cancels its graves and frees its
#             reservation; a grave the player stands on is skipped at
#             release; a boss window cancels pending graves and pauses raising
#   rewards   real hits: the caster takes damage and its kill pays like any
#             regular kill (count, progress fact, XP shard, Coin / medkit roll,
#             Ultimate report); a raised Walker's kill (shot or melee) pays
#             nothing, fires no proc and a replayed notice is refused
#   reset     a travel-style clear-up and a Restart leave no caster, Walker,
#             grave or reservation behind; Desert Walkers still count
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/necropolis_necromancer.gd
# Prints "SECTION <name> checks=N" and "NECROPOLIS NECROMANCER checks=N
# failures=M sections=K/K"; exits 1 on any failure or incomplete section.
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")
const PlanScript := preload("res://scripts/definitions/necromancer_plan.gd")
var Controller: Variant
const Art := preload("res://scripts/presentation/enemy_specialist_pixel_art.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const NECROPOLIS := "res://data/maps/necropolis.tres"
const WALKER := "res://data/enemies/walker.tres"
const CASTER := "res://data/enemies/necromancer.tres"
const VISUAL := "res://scenes/actors/visuals/necropolis/necromancer.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const FLOW_PLAYING := 0
const ROOM := Rect2(-48, -43, 96, 86)
const SEED := 5151
const STEP := 0.1
# Open floor: the central lane north of the start and both outer roads.
const LANE := Vector3(0, 0.05, -8)
const WEST_ROAD := Vector3(-29, 0.05, 0)
const EAST_ROAD := Vector3(29, 0.05, 0)
# Exactly the unconditional checks of each section (no section may pass short).
const SECTION_MINIMUMS := {"data": 20, "gating": 10, "raise": 24, "caps": 12, "cancel": 14, "rewards": 19, "reset": 10}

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
var _shot_serial := 100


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
	Controller = load("res://scripts/director/necromancer_controller.gd")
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
	await _test_raise()
	await _test_caps()
	await _test_cancel()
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
	print("NECROPOLIS NECROMANCER checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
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
	# A paused Necropolis arena at 100 s (past the arrival gate), clean floor.
	var arena: Node = await new_arena(&"necropolis", mode)
	paused = true
	arena.elapsed_time = 100.0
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


func caster_at(arena: Node, point: Vector3) -> Node3D:
	return arena.necromancers.spawn_caster(float(arena.elapsed_time), point)


func require(nodes: Array, label: String) -> bool:
	# A missing fixture actor fails the section visibly instead of aborting
	# the coroutine on a null access (the section then also stays short).
	for node: Variant in nodes:
		if node == null or not is_instance_valid(node):
			check(false, label)
			return false
	return true


func raise_now(arena: Node, caster: Node3D) -> int:
	# Makes the caster's raise due and runs ONE frame; returns the graves shown.
	var before: int = arena.necromancers.graves_shown
	arena.necromancers.debug_ready_raise(caster)
	arena.advance_frame(STEP)
	return int(arena.necromancers.graves_shown) - before


func complete_raise(arena: Node, caster: Node3D) -> int:
	# A full raise: warning, release and the end of the release cue.
	var before: int = arena.necromancers.minions_raised
	if raise_now(arena, caster) <= 0:
		return 0
	run_for(arena, 1.7)
	run_for(arena, 0.6)
	return int(arena.necromancers.minions_raised) - before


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


func raised_walkers(arena: Node) -> Array[Node3D]:
	var found: Array[Node3D] = []
	for enemy in arena.enemies.get_children():
		if Controller.is_raised_minion(enemy) and not bool(enemy.get("is_dead")):
			found.append(enemy)
	return found


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func owner_of(caster: Node3D) -> StringName:
	return StringName(Controller.OWNER_PREFIX + str(caster.get_instance_id()))


# ------------------------------------------------------------------- data --

func _test_data() -> void:
	begin("data")
	var necropolis := load(NECROPOLIS) as MapDefinition
	var source: Resource = necropolis.necromancer_plan
	check(source != null and source.get_script() == PlanScript and bool(source.call(&"is_usable")),
		"the Necropolis map carries a usable NecromancerPlan")
	var plan: Resource = source.call(&"sanitized")
	check(is_equal_approx(float(plan.get(&"first_arrival_seconds")), 90.0) and int(plan.get(&"max_casters")) == 2,
		"casters from 90 s, at most two")
	check(int(plan.get(&"raise_count")) == 2 and is_equal_approx(float(plan.get(&"raise_interval_seconds")), 12.0)
		and is_equal_approx(float(plan.get(&"warning_seconds")), 1.5), "two Walkers every 12 s after a 1.5 s warning")
	check(int(plan.get(&"max_children_per_caster")) == 6 and int(plan.get(&"max_minions_total")) == 12,
		"6 living Walkers per caster, 12 in total")
	var walker := load(WALKER) as EnemyDefinition
	check(plan.get(&"minion") == walker, "the minion is the shipped Walker resource itself")
	check(walker.xp_reward == 1 and walker.scene == null and walker.melee_attack != null and walker.flesh_throw != null
		and not walker.appearance.uses_custom_body(), "the ordinary Walker data is unchanged")
	var caster := load(CASTER) as EnemyDefinition
	check(plan.get(&"caster") == caster and caster.id == &"necromancer" and not caster.is_boss_definition()
		and caster.max_alive == 2 and caster.xp_reward > 0, "the caster is a regular rewarded enemy, max_alive 2")
	check(caster.scene != null and caster.scene.resource_path == "res://scenes/enemies/necromancer.tscn"
		and caster.melee_attack == null, "its own gameplay scene, no attack module of its own")
	var look := caster.appearance
	check(look != null and look.uses_custom_body() and look.visual_scene != null and look.visual_scene.resource_path == VISUAL,
		"its appearance uses the authored necromancer.tscn as the real visual")
	check(is_zero_approx(look.yaw_offset_degrees) and not look.procedural_pose, "the eight-way billboard needs no extra rotation or procedural pose")
	check(look.default_visual == look.visual_scene and look.has_default_visual(), "the same art is its stored original")
	var desert := load("res://data/maps/desert_dunes.tres") as MapDefinition
	var cistern := load("res://data/maps/sunken_cistern.tres") as MapDefinition
	check(desert.necromancer_plan == null and cistern.necromancer_plan == null, "Necropolis-exclusive: no other world has a plan")
	var staged := false
	for stage in necropolis.spawn_stages:
		for enemy in stage.enemies:
			staged = staged or enemy == caster
	check(not staged, "no spawn stage lists the caster (the seeded budget mix is untouched)")
	var broken: Resource = PlanScript.new()
	broken.set(&"raise_count", 99)
	broken.set(&"warning_seconds", NAN)
	var clean: Resource = broken.call(&"sanitized")
	check(not bool(broken.call(&"is_usable")) and int(clean.get(&"raise_count")) == 4
		and is_equal_approx(float(clean.get(&"warning_seconds")), 1.5), "a plan without actors is unusable; bad numbers are bounded")
	for entry: Array in [["en", "Necromancer"], ["de", "Totenbeschwörer"], ["pl", "Nekromanta"]]:
		gl.set_locale_now(String(entry[0]))
		check(TranslationServer.translate(caster.display_name) == String(entry[1]), "%s name: %s" % entry)
	gl.set_locale_now("en")
	var palette := Art.ground_palette(Art.STYLE_GRAVE_CIRCLE)
	var fill: Color = palette[2]
	check(palette == Art.GRAVE_GROUND and palette.size() == 7 and fill.g > fill.r and fill.g > fill.b,
		"the grave style has its own small jade palette")
	var material := Art.new_ground_material(Art.STYLE_GRAVE_CIRCLE)
	check(int(material.get_shader_parameter(&"shape")) == Art.SHAPE_CIRCLE and int(material.get_shader_parameter(&"style")) == 4
		and int(material.get_shader_parameter(&"phase")) == Art.PHASE_HIDDEN, "a grave material is a hidden pixel circle")
	check(Art.ground_palette(Art.STYLE_SCORPION_CIRCLE) == Art.SCORPION_GROUND
		and Art.ground_palette(Art.STYLE_VULTURE_CIRCLE) == Art.VULTURE_GROUND, "the other specialist styles keep their palettes")


# ----------------------------------------------------------------- gating --

func _test_gating() -> void:
	begin("gating")
	lease_earned()
	var desert: Node = await new_arena(&"desert_dunes", 0)
	check(desert.necromancers == null, "the Desert Dunes compose no NecromancerController")
	for mode: int in [1, 2]:
		var timed: Node = await new_arena(&"necropolis", mode)
		check(timed.necromancers != null and bool(timed.necromancers.enabled), "Necropolis mode %d hosts the Necromancer" % mode)
	var arena: Node = await new_arena(&"necropolis", 0)
	check(arena.necromancers != null and bool(arena.necromancers.enabled) and arena.necromancers.get_index() < arena.reward_chests.get_index(),
		"Endless hosts it; the reward chests stay the last controller")
	paused = true
	arena.director.spawning_enabled = true
	arena.elapsed_time = 80.0
	run_for(arena, 1.0)
	check(int(arena.necromancers.living_casters()) == 0, "no caster before 90 s")
	arena.director.spawning_enabled = false
	arena.elapsed_time = 95.0
	run_for(arena, 1.0)
	check(int(arena.necromancers.living_casters()) == 0, "no caster while the director's schedule is disabled")
	arena.director.spawning_enabled = true
	arena.advance_frame(STEP)
	var first: int = arena.necromancers.living_casters()
	check(first == 1, "exactly one caster arrives once the gate is open (%d)" % first)
	var casters: Array[Node3D] = []
	for enemy in arena.enemies.get_children():
		if enemy.definition != null and enemy.definition.id == &"necromancer":
			casters.append(enemy)
	check(casters.size() == 1 and AreaBounds.is_placeable(ROOM, arena.areas.get_blocked_zones(), casters[0].global_position, 1.0)
		and DamageSource.is_reward_target(casters[0]) and not Controller.is_raised_minion(casters[0]),
		"it arrives inside the walls, off the scenery, as a regular reward target")
	var most := 0
	for index in range(12):
		arena.elapsed_time += 10.0
		arena.advance_frame(STEP)
		most = maxi(most, int(arena.necromancers.living_casters()))
	check(most == 2, "a second caster follows and never more than two live at once (%d)" % most)
	arena.director.spawning_enabled = false
	check(caster_at(arena, LANE) == null, "a third caster is refused while two live")
	await to_title()


# ------------------------------------------------------------------ raise --

func _test_raise() -> void:
	begin("raise")
	lease_earned()
	var arena: Node = await necropolis_arena()
	var necro: Node = arena.necromancers
	var caster := caster_at(arena, LANE)
	check(caster != null and caster.has_method(&"set_casting"), "a caster stands on the central lane")
	if caster == null:
		await to_title()
		return
	var binding: Variant = caster.get("visual_binding")
	check(binding != null and binding.model != null and binding.model.scene_file_path == VISUAL
		and not (caster.get("mesh") as MeshInstance3D).visible and (caster.get("appearance_problems") as PackedStringArray).is_empty(),
		"the real Necromancer art replaces the built-in capsule")
	check(binding != null and binding.model.transform.basis.is_equal_approx(Basis.IDENTITY),
		"the billboard inherits the caster heading without a second turn")
	var owner := owner_of(caster)
	var shown := raise_now(arena, caster)
	check(shown == 2 and int(necro.pending_graves()) == 2 and int(necro.visible_warnings()) == 2, "two grave warnings appear")
	check(int(arena.director.reserved_slots(owner)) == 2, "the caster reserves both slots for the warning")
	check(bool(caster.get("casting")), "the caster glows while casting")
	var points: Array[Vector3] = necro.grave_points()
	var placed := points.size() == 2
	for point in points:
		var distance := flat(point, caster.global_position)
		placed = placed and AreaBounds.is_placeable(ROOM, arena.areas.get_blocked_zones(), point, 1.0) \
			and distance >= 1.79 and distance <= 3.61 and flat(point, arena.player.global_position) >= 3.0
	check(placed, "each grave lies near the caster, inside the walls, off the scenery and away from the player")
	check(points.size() == 2 and flat(points[0], points[1]) >= 1.5, "the graves keep their spacing")
	var view := necro.get_child(0) as MeshInstance3D
	var material := view.material_override as ShaderMaterial
	check(view.visible and int(material.get_shader_parameter(&"phase")) == Art.PHASE_WARNING
		and int(material.get_shader_parameter(&"style")) == Art.STYLE_GRAVE_CIRCLE
		and is_equal_approx(float(material.get_shader_parameter(&"radius")), 0.7), "a jade pixel circle in its WARNING phase")
	run_for(arena, 0.5)
	var progress := float(material.get_shader_parameter(&"progress"))
	check(progress > 0.0 and progress < 1.0 and is_equal_approx(progress * 6.0, roundf(progress * 6.0)),
		"the countdown fill is pixel-stepped (%.3f)" % progress)
	run_for(arena, 0.8)
	check(int(necro.minions_raised) == 0 and raised_walkers(arena).is_empty(), "nothing rises during the warning")
	run_for(arena, 0.4)
	var risen := raised_walkers(arena)
	check(int(necro.minions_raised) == 2 and risen.size() == 2, "two Walkers rise after the warning")
	var on_graves := risen.size() == 2
	for walker in risen:
		var near := false
		for point in points:
			near = near or flat(walker.global_position, point) < 0.01
		on_graves = on_graves and near
	check(on_graves, "each rises exactly on its grave")
	check(int(arena.director.reserved_slots(owner)) == 0 and int(arena.director.reserved_slot_total()) == 0,
		"the reservation was consumed and released")
	check(int(necro.visible_warnings()) == 0 and not bool(caster.get("casting")), "the warning ends and the glow stops")
	check(view.visible and int(material.get_shader_parameter(&"phase")) == Art.PHASE_ACTIVE, "the grave cracks open (release cue)")
	run_for(arena, 0.6)
	check(not view.visible and int(material.get_shader_parameter(&"phase")) == Art.PHASE_HIDDEN, "the cue ends and the view is hidden")
	var walker_definition := load(WALKER) as EnemyDefinition
	var marked := risen.size() == 2
	for walker in risen:
		marked = marked and walker.definition == walker_definition and walker.is_in_group(&"summoned_enemies") \
			and StringName(walker.get_meta(DamageSource.PROVENANCE_META, &"")) == DamageSource.PROVENANCE_SUMMONED \
			and int(walker.get_meta(Controller.RAISED_BY_META, 0)) == caster.get_instance_id() and int(walker.get_xp_reward()) == 0
	check(marked, "raised Walkers are plain Walkers marked as summoned by their caster, worth 0 XP")
	check(risen.size() == 2 and DamageSource.is_excluded_target(risen[0]) and not DamageSource.is_reward_target(risen[0]),
		"the existing summoned attribution excludes them from rewards")
	check(risen.size() == 2 and risen[0].get("melee_phase") != null and risen[0].get("melee_service") != null
		and risen[0].get("flesh_service") != null and bool(risen[0].call("can_infect")),
		"a raised Walker keeps its bound melee and flesh throw: still dangerous")
	check(int(necro.children_of(caster.get_instance_id())) == 2 and int(necro.living_minions()) == 2, "the caster owns two children")
	var ordinary: Node3D = arena.director.spawn_definition(walker_definition, {}, Vector3(0, 0.05, 27))
	check(ordinary != null and not Controller.is_raised_minion(ordinary) and not ordinary.is_in_group(&"summoned_enemies")
		and DamageSource.is_reward_target(ordinary) and int(ordinary.get_xp_reward()) == 1, "an ordinary Walker stays unmarked")
	var clock_before: int = necro.raises_started
	run_for(arena, 3.0)
	check(int(necro.raises_started) == clock_before, "no new raise before its interval")
	run_for(arena, 9.5)
	check(int(necro.raises_started) == clock_before + 1, "the next raise starts after about 12 s")
	await to_title()


# ------------------------------------------------------------------- caps --

func _test_caps() -> void:
	begin("caps")
	lease_earned()
	var arena: Node = await necropolis_arena()
	var necro: Node = arena.necromancers
	var west := caster_at(arena, WEST_ROAD)
	if not require([west], "a caster stands on the west road"):
		await to_title()
		return
	var raised := 0
	for index in range(3):
		raised += complete_raise(arena, west)
	check(raised == 6 and int(necro.children_of(west.get_instance_id())) == 6, "three raises give the caster six children")
	var skipped: int = necro.raises_skipped
	check(raise_now(arena, west) == 0 and int(necro.raises_skipped) == skipped + 1, "a seventh child is refused (per-caster cap)")
	check(shoot_dead(arena, west), "the first caster dies")
	check(int(necro.living_minions()) == 6 and raised_walkers(arena).size() == 6, "its six orphans live on")
	var east := caster_at(arena, EAST_ROAD)
	raised = 0
	for index in range(3):
		raised += complete_raise(arena, east)
	check(raised == 6 and int(necro.living_minions()) == 12, "a second caster fills the global cap of 12")
	var lane := caster_at(arena, LANE)
	check(lane != null and raise_now(arena, lane) == 0 and int(necro.pending_graves()) == 0,
		"orphans count: a third caster with no children of its own may not raise")
	var orphans: Array[Node3D] = []
	for walker in raised_walkers(arena):
		if int(walker.get_meta(Controller.RAISED_BY_META, 0)) == west.get_instance_id():
			orphans.append(walker)
	check(orphans.size() == 6 and shoot_dead(arena, orphans[0]) and shoot_dead(arena, orphans[1])
		and int(necro.living_minions()) == 10, "two orphans fall")
	var cap: int = arena.director.max_enemies
	arena.director.max_enemies = int(arena.director.live_enemy_count()) + 1
	check(raise_now(arena, lane) == 1, "director capacity limits a raise to its one free slot")
	run_for(arena, 2.3)
	arena.director.max_enemies = cap
	check(int(necro.living_minions()) == 11 and int(arena.director.reserved_slot_total()) == 0, "one Walker rose; nothing stays reserved")
	check(complete_raise(arena, lane) == 1 and int(necro.living_minions()) == 12, "only one more fits under the global cap")
	check(caster_at(arena, Vector3(0, 0.05, -14)) == null, "a third living caster is refused")
	check(int(necro.views_created) <= 4, "grave views are pooled and reused (%d made)" % int(necro.views_created))
	await to_title()


# ----------------------------------------------------------------- cancel --

func _test_cancel() -> void:
	begin("cancel")
	lease_earned()
	var arena: Node = await necropolis_arena()
	var necro: Node = arena.necromancers
	var killed := caster_at(arena, LANE)
	var removed := caster_at(arena, WEST_ROAD)
	if not require([killed, removed], "two casters stand on open floor"):
		await to_title()
		return
	check(raise_now(arena, killed) == 2 and int(arena.director.reserved_slots(owner_of(killed))) == 2, "a raise is pending")
	var owner := owner_of(killed)
	check(shoot_dead(arena, killed), "the caster is shot dead during its warning")
	check(int(necro.pending_graves()) == 0 and int(necro.visible_warnings()) == 0
		and int(arena.director.reserved_slots(owner)) == 0, "its graves and reservation end at once")
	run_for(arena, 2.0)
	check(int(necro.minions_raised) == 0 and raised_walkers(arena).is_empty(), "no Walker rises from a cancelled grave")
	check(raise_now(arena, removed) == 2, "a second caster starts a raise")
	var removed_owner := owner_of(removed)
	arena.enemies.remove_child(removed)
	removed.queue_free()
	check(int(necro.pending_graves()) == 0 and int(arena.director.reserved_slots(removed_owner)) == 0
		and int(necro.living_casters()) == 0, "a removed caster (no death) cancels too")
	var blocked := caster_at(arena, EAST_ROAD)
	check(raise_now(arena, blocked) == 2, "a third caster starts a raise")
	var pending: Array[Vector3] = necro.grave_points()
	if pending.is_empty():
		check(false, "the third caster has a grave to stand on")
		await to_title()
		return
	var target: Vector3 = pending[0]
	arena.player.global_position = Vector3(target.x, arena.player.global_position.y, target.z)
	var unsafe: int = necro.graves_unsafe
	run_for(arena, 1.7)
	check(int(necro.graves_unsafe) > unsafe, "the grave under the player is skipped at release")
	var clear := true
	for walker in raised_walkers(arena):
		clear = clear and flat(walker.global_position, arena.player.global_position) >= 3.0
	check(clear, "no Walker rises on top of the player")
	check(int(arena.director.reserved_slot_total()) == 0, "the skipped slot is released")
	arena.player.global_position = Vector3(0, 0.05, 20)
	run_for(arena, 0.6)
	# Pressure window: the regular Endless boss.
	var due: float = arena.bosses.schedule.next_event_time
	arena.elapsed_time = due - 1.0
	check(raise_now(arena, blocked) == 2, "a raise is pending shortly before the boss")
	var pauses: int = necro.pressure_pauses
	arena.elapsed_time = due - 0.05
	arena.advance_frame(STEP)
	check(bool(arena.bosses.is_event_active()), "the boss event starts")
	check(int(necro.pending_graves()) == 0 and int(arena.director.reserved_slot_total()) == 0
		and int(necro.pressure_pauses) == pauses + 1, "the boss window cancels the pending graves")
	var started: int = necro.raises_started
	necro.debug_ready_raise(blocked)
	run_for(arena, 1.0)
	check(int(necro.raises_started) == started and int(necro.visible_warnings()) == 0, "no raise during the boss window")
	await to_title()


# ---------------------------------------------------------------- rewards --

func _test_rewards() -> void:
	begin("rewards")
	lease_earned()
	var arena: Node = await necropolis_arena()
	var necro: Node = arena.necromancers
	var caster := caster_at(arena, LANE)
	if not require([caster], "a caster stands on the central lane"):
		await to_title()
		return
	var full := float(caster.get("health"))
	caster.take_provenanced_hit(100.0, shot(arena))
	check(not bool(caster.get("is_dead")) and is_equal_approx(float(caster.get("health")), full - 100.0),
		"a real shot damages the caster without killing it")
	var kills: int = arena.kill_count
	var runtime: int = arena.progress_run.runtime_kills
	var dropped: int = arena.shards.model.dropped_total
	var coin_rolls: int = arena.coins.rolls
	var coin_skips: int = arena.coins.ineligible_kills
	var medkit_rolls: int = arena.medkits.rolls
	var reported: int = arena.ultimates.kills_reported
	var xp := int(caster.get_xp_reward())
	check(shoot_dead(arena, caster), "the caster is shot dead")
	check(int(arena.kill_count) == kills + 1 and int(arena.progress_run.runtime_kills) == runtime + 1
		and int(arena.progress_run.kills_by_enemy.get("necromancer", 0)) == 1, "its kill counts once, with its own progress fact")
	check(xp > 0 and int(arena.shards.model.dropped_total) == dropped + xp, "its XP drops as a shard (%d)" % xp)
	check(int(arena.coins.rolls) == coin_rolls + 1 and int(arena.medkits.rolls) == medkit_rolls + 1,
		"it rolls for a Coin and a medkit like any regular kill")
	check(int(arena.ultimates.kills_reported) == reported + 1, "the Ultimate controller hears the kill")
	var raiser := caster_at(arena, WEST_ROAD)
	if not require([raiser], "a second caster stands on the west road"):
		await to_title()
		return
	check(complete_raise(arena, raiser) == 2, "a second caster raises two Walkers")
	var risen := raised_walkers(arena)
	kills = arena.kill_count
	runtime = arena.progress_run.runtime_kills
	dropped = arena.shards.model.dropped_total
	coin_rolls = arena.coins.rolls
	medkit_rolls = arena.medkits.rolls
	reported = arena.ultimates.kills_reported
	var withheld: int = arena.combat.death_procs_withheld
	var souls: int = arena.combat.soul_kills_reported
	var deaths: int = arena.raised_minion_deaths
	var shot_walker: Node3D = risen[0] if risen.size() == 2 else null
	check(shot_walker != null, "two raised Walkers stand")
	if shot_walker == null:
		await to_title()
		return
	var health := float(shot_walker.get("health"))
	shot_walker.take_provenanced_hit(40.0, shot(arena))
	check(is_equal_approx(float(shot_walker.get("health")), health - 40.0), "a raised Walker takes real damage")
	check(shoot_dead(arena, shot_walker), "it is shot dead")
	check(int(arena.kill_count) == kills and int(arena.progress_run.runtime_kills) == runtime,
		"no kill count and no progress kill fact (no mastery, achievement or economy credit)")
	check(int(arena.shards.model.dropped_total) == dropped, "no XP shard")
	check(int(arena.coins.rolls) == coin_rolls and int(arena.coins.ineligible_kills) == coin_skips
		and int(arena.medkits.rolls) == medkit_rolls, "no Coin or medkit roll at all")
	check(int(arena.ultimates.kills_reported) == reported, "no Ultimate kill report or charge")
	check(int(arena.raised_minion_deaths) == deaths + 1 and int(arena.combat.death_procs_withheld) == withheld + 1,
		"the death takes the reward-free branch; its procs are withheld (cleanup only)")
	arena.on_enemy_defeated(shot_walker)
	check(int(arena.raised_minion_notices_refused) == 1 and int(arena.kill_count) == kills, "a replayed notice is refused")
	var cut: Node3D = risen[1]
	check(bool(cut.take_attributed_hit(float(cut.get("health")) + 1.0, DamageSource.MELEE)) and bool(cut.get("is_dead")),
		"the other one dies to a melee hit")
	check(int(arena.combat.soul_kills_reported) == souls and int(arena.kill_count) == kills
		and int(arena.raised_minion_deaths) == deaths + 2, "no Soul Harvest or other on-kill proc from it")
	check(int(necro.living_minions()) == 0 and int(necro.children_of(raiser.get_instance_id())) == 0,
		"the controller forgets both dead Walkers")
	await to_title()


# ------------------------------------------------------------------ reset --

func _test_reset() -> void:
	begin("reset")
	lease_earned()
	var arena: Node = await necropolis_arena()
	var necro: Node = arena.necromancers
	var first := caster_at(arena, WEST_ROAD)
	check(complete_raise(arena, first) == 2, "a caster raised two Walkers")
	var second := caster_at(arena, EAST_ROAD)
	check(raise_now(arena, second) == 2 and int(arena.director.reserved_slot_total()) == 2, "another raise is pending")
	var views: int = necro.views_created
	arena.combat.clear_transient_actors(null)
	check(int(necro.living_casters()) == 0 and int(necro.tracked_minions()) == 0 and int(necro.pending_graves()) == 0,
		"a travel-style clear-up leaves no caster, Walker or grave behind")
	check(int(arena.director.reserved_slot_total()) == 0 and int(necro.visible_warnings()) == 0, "and no reservation or warning")
	var again := caster_at(arena, LANE)
	check(again != null and raise_now(arena, again) == 2 and int(necro.views_created) == views,
		"a later raise reuses the pooled views")
	var old_arena := arena.get_instance_id()
	var old_controller := necro.get_instance_id()
	paused = false
	arena.call("toggle_pause")
	await frames(2)
	arena.call("leave_paused_run", true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != null and fresh.get_instance_id() != old_arena and fresh.get("necromancers") != null
		and fresh.necromancers.get_instance_id() != old_controller, "Restart composes a fresh controller")
	check(int(fresh.necromancers.casters_spawned) == 0 and int(fresh.necromancers.living_minions()) == 0
		and int(fresh.necromancers.pending_graves()) == 0 and int(fresh.director.reserved_slot_total()) == 0,
		"with no count or reservation carried over")
	var desert: Node = await new_arena(&"desert_dunes", 0)
	paused = true
	var kills: int = desert.kill_count
	var dropped: int = desert.shards.model.dropped_total
	var walker: Node3D = desert.director.spawn_definition(load(WALKER) as EnemyDefinition, {}, Vector3(6, 0.05, 6))
	check(walker != null and shoot_dead(desert, walker), "a Desert Walker is shot dead")
	check(int(desert.kill_count) == kills + 1 and int(desert.shards.model.dropped_total) == dropped + 1
		and int(desert.raised_minion_deaths) == 0, "ordinary Walker kills still count and drop their XP")
	check(desert.necromancers == null and not Controller.is_raised_minion(walker), "the Desert has no raised Walkers")
	paused = false
	await to_title()
