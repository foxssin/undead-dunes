extends SceneTree

# ---------------------------------------------------------------------------
# SKILL TREES GAMEPLAY (docs/ARCHITECTURE.md "Skill trees"): the permanent stats
# through REAL composed arenas, bought through the real GameProgress service
# between runs. Headless.
#
#   damage    all three characters: real attacks (_perform_attack -> bullets /
#             the scythe arc -> Enemy damage) deal exactly x1.06 with Weapon
#             Damage rank 3, applied ONCE in the WeaponStats rebuild: pistol
#             volley budget, shotgun pellets (never multiplied by pellets),
#             scythe hit; reference_volley (the Ultimate / secondary D) x1.06
#             once; bleed fraction unchanged; upgrade previews / eligibility
#             agree with the live stats; neutral == baseline exactly; one
#             character's tree never reaches another
#   walk      real HELD movement input: the walking distance per second is
#             x1.03, Sand Step distance / cooldown / speed unchanged
#   shards    Mutation Shard collection just inside / outside the effective
#             radius (1.75 x 1.15), Crystal Veins x1.15, Resonance x1.15 capped
#             at 8 m, mutation preview radius truthful, Cures never pulled
#   frozen    the run's snapshot is frozen: a profile change during the run
#             (controlled test write and refused service calls in PLAYING and
#             PAUSED) never reaches the Player; Restart captures a fresh one;
#             no build slot / RunXP is used by permanent bonuses
#   ultimate  a bought Ultimate resolves and is frozen in the arena; a respec
#             resets a paid selection to NONE (next arena: NONE); a retained
#             right stays selected; Ultimate reference damage scaled once
#
# Prints "SECTION <name>" / "SECTION <name> checks=N" and the summary
# "SKILL TREES GAMEPLAY checks=N failures=M sections=5/5".
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#          --script res://tests/regression/skill_trees_gameplay.gd
# All four persistence leases first (in-memory profile stores only); the real
# input/locale/audio/progress files are compared by SHA-256.
# ---------------------------------------------------------------------------

const TreeBuild := preload("res://scripts/progression/skill_trees/skill_tree_build.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const FLOW_PAUSED := 1
const SECTION_MINIMUMS := {"damage": 30, "walk": 8, "shards": 14, "frozen": 14, "ultimate": 12}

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
var store: MemoryProfileStore


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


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
	begin_section("damage")
	await _test_damage()
	end_section()
	begin_section("walk")
	await _test_walk()
	end_section()
	begin_section("shards")
	await _test_shards()
	end_section()
	begin_section("frozen")
	await _test_frozen()
	end_section()
	begin_section("ultimate")
	await _test_ultimate()
	end_section()
	release_inputs()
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
	print("SKILL TREES GAMEPLAY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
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


func near(a: float, b: float, tolerance: float = 0.0001) -> bool:
	return absf(a - b) <= tolerance


func release_inputs() -> void:
	for action: StringName in [&"shoot", &"dash", &"ultimate", &"move_left", &"move_right", &"move_forward", &"move_back"]:
		Input.action_release(action)


func fresh_lease(points: Dictionary = {}) -> void:
	# A new in-memory profile whose characters earned whole Skill Points.
	gp.end_debug_lease()
	store = MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store})
	for key: Variant in points:
		gp.get_profile().economy.credit_units(StringName(key), int(points[key]) * 1800)


func buy(character_id: StringName, suffix: String, ranks: int = 1) -> bool:
	# The REAL service path between runs (validation, gate, save).
	var ok := true
	for index in range(ranks):
		var result: Dictionary = gp.purchase_skill_node(character_id, StringName(String(character_id) + "." + suffix))
		ok = ok and bool(result.get("ok", false))
	return ok


func max_stats(character_id: StringName) -> bool:
	return buy(character_id, "weapon_damage", 3) and buy(character_id, "walk_speed", 3) and buy(character_id, "shard_radius", 3)


func new_arena(character_index: int, ultimate_id: StringName = &"") -> Node:
	release_inputs()
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.set_ultimate(character_index, ultimate_id)
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 6161)
	arena.set("upgrade_seed", 6262)
	arena.set("area_seed", 77)
	for property in ["loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 6363)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn(arena: Node, offset: Vector3, health_multiplier: float = 60.0) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(WALKER), {"health_multiplier": health_multiplier, "xp_reward": 0},
		hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func health_lost(enemy: Node) -> float:
	return float(enemy.get("max_health")) - float(enemy.get("health"))


func real_hit(arena: Node) -> float:
	# One REAL trigger / swing to the right at a sturdy, still walker.
	var target := spawn(arena, Vector3(2.2, 0.0, 0.0))
	await physics(3)
	arena.player.combat_rng.seed = 4242
	arena.player._perform_attack(Vector3.RIGHT)
	await physics(steps(0.8))
	var lost := health_lost(target) if target != null and is_instance_valid(target) else -1.0
	arena.combat.clear_transient_actors(null)
	if target != null and is_instance_valid(target):
		target.queue_free()
	await physics(2)
	return lost


func walked(arena: Node, seconds: float) -> float:
	# Real HELD movement input for `seconds` of physics steps.
	var hero: Node3D = arena.player
	var start := hero.global_position
	Input.action_press(&"move_right")
	await physics(steps(seconds))
	Input.action_release(&"move_right")
	await physics(1)
	return Vector2(hero.global_position.x - start.x, hero.global_position.z - start.z).length()


func stats_of(arena: Node) -> WeaponStats:
	return arena.player.get_stats()


# ------------------------------------------------------------------ damage --

func _test_damage() -> void:
	for index in range(3):
		var character_id := CHARACTER_IDS[index]
		fresh_lease({character_id: 40})
		var neutral: Node = await new_arena(index)
		var base: WeaponStats = stats_of(neutral)
		check(neutral.meta_build != null and (neutral.meta_build as TreeBuild).is_neutral(),
			"%s: an empty tree gives a neutral run snapshot" % character_id)
		var base_hit: float = await real_hit(neutral)
		var base_reference := base.reference_volley()
		var base_eligible: Array = neutral.player.upgrades.get_eligible_ids()
		var first_card: StringName = &""
		var base_preview_damage := 0.0
		if not base_eligible.is_empty():
			first_card = base_eligible[0]
			base_preview_damage = (neutral.player.upgrades.stats_after(first_card) as WeaponStats).damage
		change_scene_to_file(TITLE_SCENE)
		await frames(4)
		check(buy(character_id, "weapon_damage", 3), "%s: Weapon Damage 1-3 bought between runs" % character_id)
		var boosted: Node = await new_arena(index)
		var stats: WeaponStats = stats_of(boosted)
		check(near(stats.damage, base.damage * 1.06, 0.00001), "%s: per-hit damage x1.06 once (%.4f -> %.4f)" % [character_id, base.damage, stats.damage])
		check(near(stats.reference_volley(), base_reference * 1.06, 0.00001),
			"%s: the reference volley (Ultimate / secondary D) x1.06 once" % character_id)
		check(stats.projectile_count == base.projectile_count and near(stats.interval, base.interval)
			and near(stats.bleed_fraction, base.bleed_fraction) and near(stats.crit_chance, base.crit_chance),
			"%s: count, cadence, bleed fraction and crit are unchanged" % character_id)
		var hit: float = await real_hit(boosted)
		check(base_hit > 0.0 and near(hit, base_hit * 1.06, 0.001),
			"%s: a REAL attack deals x1.06 (%.4f -> %.4f)" % [character_id, base_hit, hit])
		check(boosted.player.upgrades.get_eligible_ids() == base_eligible, "%s: upgrade eligibility is unchanged" % character_id)
		if first_card != &"":
			var after: WeaponStats = boosted.player.upgrades.stats_after(first_card)
			check(near(after.damage, base_preview_damage * 1.06, 0.00001),
				"%s: the card preview includes the tree once (%.4f -> %.4f)" % [character_id, base_preview_damage, after.damage])
			boosted.player.apply_upgrade(first_card)
			check(near(stats_of(boosted).damage, after.damage, 0.00001), "%s: the applied card equals its preview" % character_id)
		check(boosted.player.upgrades.get_selected_count() <= 1 and boosted.player.upgrades.get_total_ranks() <= 1,
			"%s: permanent bonuses take no build slot and no rank" % character_id)
		change_scene_to_file(TITLE_SCENE)
		await frames(4)
		# Isolation: another character of the SAME profile stays neutral.
		var other_index := (index + 1) % 3
		var other: Node = await new_arena(other_index)
		check((other.meta_build as TreeBuild).is_neutral() and near(stats_of(other).damage, WeaponStats.build(
			other.player.weapon, {}, other.player.upgrades.pool).damage),
			"%s's tree never reaches %s" % [character_id, CHARACTER_IDS[other_index]])
		change_scene_to_file(TITLE_SCENE)
		await frames(4)
	# Shotgun pellets: the per-pellet damage scales once, never by pellets.
	fresh_lease({&"scattergunner": 40})
	buy(&"scattergunner", "weapon_damage", 3)
	var shotgun: Node = await new_arena(SCATTERGUNNER)
	var pellets: WeaponStats = stats_of(shotgun)
	var plain := WeaponStats.build(shotgun.player.weapon, {}, shotgun.player.upgrades.pool)
	check(pellets.projectile_count == plain.projectile_count and near(pellets.damage, plain.damage * 1.06, 0.00001)
		and near(pellets.reference_volley(), plain.reference_volley() * 1.06, 0.0001),
		"pellets keep their count; each pellet and the volley budget x1.06")
	shotgun.player.apply_upgrade(&"stopping_power")
	var mixed: WeaponStats = stats_of(shotgun)
	var mixed_plain := WeaponStats.build(shotgun.player.weapon, {&"stopping_power": 1}, shotgun.player.upgrades.pool)
	check(near(mixed.damage, mixed_plain.damage * 1.06, 0.00001), "a run damage card and the tree multiply once together")
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	# Pistol volley budget: Split Shot shares the boosted budget (no extra scaling).
	fresh_lease({&"gunslinger": 40})
	buy(&"gunslinger", "weapon_damage", 3)
	var pistol: Node = await new_arena(GUNSLINGER)
	pistol.player.apply_upgrade(&"split_shot")
	var split: WeaponStats = stats_of(pistol)
	var split_plain := WeaponStats.build(pistol.player.weapon, {&"split_shot": 1}, pistol.player.upgrades.pool)
	check(near(split.reference_volley(), split_plain.reference_volley() * 1.06, 0.0001)
		and near(split.damage * float(split.projectile_count), split_plain.damage * float(split_plain.projectile_count) * 1.06, 0.0001),
		"Split Shot divides the x1.06 volley budget (never x1.06 per projectile on top)")
	check(near(WeaponStats.build(pistol.player.weapon, {}, pistol.player.upgrades.pool, 1.0).damage,
		WeaponStats.build(pistol.player.weapon, {}, pistol.player.upgrades.pool).damage, 0.0),
		"a neutral multiplier is bit-exact with the baseline build")
	check(near(WeaponStats.build(pistol.player.weapon, {}, pistol.player.upgrades.pool, NAN).damage,
		WeaponStats.build(pistol.player.weapon, {}, pistol.player.upgrades.pool).damage, 0.0),
		"an invalid multiplier is ignored")
	change_scene_to_file(TITLE_SCENE)
	await frames(4)


# -------------------------------------------------------------------- walk --

func _test_walk() -> void:
	fresh_lease({&"desert_reaper": 40})
	var neutral: Node = await new_arena(REAPER)
	var base_speed: float = neutral.player.get_walk_speed()
	var base_distance: float = await walked(neutral, 0.5)
	var base_dash: WeaponStats = stats_of(neutral)
	var base_dash_speed: float = float(neutral.player.get("dash_speed"))
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	check(buy(&"desert_reaper", "walk_speed", 3), "Walking Speed 1-3 bought between runs")
	var fast: Node = await new_arena(REAPER)
	check(near(float(fast.player.get_walk_speed()), base_speed * 1.03, 0.0001),
		"the walking speed is x1.03 (%.3f -> %.3f)" % [base_speed, float(fast.player.get_walk_speed())])
	check(near(float(fast.player.get_base_walk_speed()), float(fast.player.movement_speed) * 1.03, 0.0001),
		"the permanent base for previews includes the tree")
	var distance: float = await walked(fast, 0.5)
	check(base_distance > 1.0 and near(distance / base_distance, 1.03, 0.01),
		"REAL held input walks x1.03 as far (%.3f m -> %.3f m)" % [base_distance, distance])
	var dash: WeaponStats = stats_of(fast)
	check(near(dash.dash_distance, base_dash.dash_distance) and near(dash.dash_cooldown, base_dash.dash_cooldown),
		"Sand Step distance and cooldown are unchanged")
	check(near(float(fast.player.get("dash_speed")), base_dash_speed), "Sand Step speed is unchanged")
	check(near(float(fast.player.walk_speed_for(1.0)), base_speed * 1.03, 0.0001), "the mutation preview composer agrees")
	var mutation_context: Dictionary = fast.mutation.presentation_context()
	check(near(float(mutation_context.walk_speed), float(fast.player.movement_speed) * 1.03, 0.0001),
		"mutation previews start from the permanent walking speed")
	check(near(float(fast.player.walk_multiplier_for(1.0)), 1.03, 0.0001) and float(fast.player.walk_multiplier_for(1.0)) <= 1.5,
		"the walk composition stays under its existing cap rule")
	change_scene_to_file(TITLE_SCENE)
	await frames(4)


# ------------------------------------------------------------------ shards --

func _test_shards() -> void:
	fresh_lease({&"scattergunner": 40})
	var neutral: Node = await new_arena(SCATTERGUNNER)
	check(near(float(neutral.shard_collection_radius()), 1.75), "neutral: the normal 1.75 m radius")
	check(_collects(neutral, 1.95) == false, "neutral: a Shard at 1.95 m stays on the ground")
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	check(buy(&"scattergunner", "shard_radius", 3), "Shard Magnet 1-3 bought between runs")
	var wide: Node = await new_arena(SCATTERGUNNER)
	var radius := 1.75 * 1.15
	check(near(float(wide.shard_collection_radius()), radius, 0.0001), "Shard Magnet 3: 1.75 x 1.15 = %.4f m" % radius)
	check(_collects(wide, radius - 0.06), "a Shard just INSIDE the effective radius is collected")
	check(not _collects(wide, radius + 0.08), "a Shard just OUTSIDE the effective radius stays")
	var cure: Node3D = wide.cures.spawn_cure(wide.player.global_position + Vector3(0.0, 0.0, 3.0), false)
	var cure_position: Vector3 = cure.global_position if cure != null else Vector3.ZERO
	own_mutation(wide, &"crystal_veins")
	check(near(float(wide.shard_collection_radius()), 3.75 * 1.15, 0.0001), "Crystal Veins: 3.75 x 1.15")
	var options: Array = wide.run_state.mutations.options()
	check(near(float(wide.run_state.mutations.meta_scaled_radius(3.75)), 3.75 * 1.15, 0.0001) and options is Array,
		"the mutation preview radius uses the same meta scaling")
	for step in range(20):
		wide.advance_frame(0.05)
	await physics(2)
	var cure_moved := true
	if cure != null and is_instance_valid(cure):
		cure_moved = Vector2(cure.global_position.x - cure_position.x, cure.global_position.z - cure_position.z).length() > 0.001
	check(not cure_moved and int(wide.cures.resonance_pull_count()) == 0, "a Cure is never attracted by the Shard radius")
	check(bool(wide.resonance.grant_reward_buff()) and near(float(wide.shard_collection_radius()), MutationShardModel.MAX_PICKUP_RADIUS),
		"Resonance 7 m x 1.15 = 8.05 m is capped at the existing 8 m")
	check(_collects(wide, 7.9), "an active Resonance collects at 7.9 m")
	check(not _collects(wide, 8.3), "never beyond the 8 m cap")
	check(near(float(wide.run_state.mutations.meta_scaled_radius(ResonanceGlandModel.BUFF_RADIUS)), 8.0),
		"the Crystal Veins card names the capped 8 m Resonance total")
	check(not wide.run_state.mutations.set_meta_shard_radius_multiplier(2.0)
		and near(float(wide.run_state.mutations.meta_shard_radius_multiplier), 1.15, 0.0001), "the run's radius bonus is set once")
	change_scene_to_file(TITLE_SCENE)
	await frames(4)


func _collects(arena: Node, distance: float) -> bool:
	# Drops a 1 XP Shard `distance` metres away (a fresh direction each call)
	# and advances explicit model time; true when it was collected.
	var model: MutationShardModel = arena.shards.model
	var live_before := model.live_count()
	var angle := float(model.live_count() + arena.run_state.total_xp) * 0.9
	var offset := Vector3(cos(angle), 0.0, sin(angle)) * distance
	arena.shards.drop(arena.player.global_position + offset, 1)
	var dropped := model.live_count() > live_before
	for step in range(12):
		arena.advance_frame(0.05)
	# A probe left on the ground stays (1 XP each; far below the 20 XP of the
	# first level, so no level-up modal can interrupt the model time).
	return dropped and model.live_count() <= live_before


# ------------------------------------------------------------------ frozen --

func _test_frozen() -> void:
	fresh_lease({&"gunslinger": 40})
	check(buy(&"gunslinger", "weapon_damage", 1) and buy(&"gunslinger", "walk_speed", 1), "rank 1 Damage and Walking bought")
	var arena: Node = await new_arena(GUNSLINGER)
	var build: TreeBuild = arena.meta_build
	var damage_before: float = stats_of(arena).damage
	var walk_before: float = arena.player.get_walk_speed()
	check(near(build.damage_multiplier(), 1.02) and near(build.walk_multiplier(), 1.01), "the run captured x1.02 / x1.01")
	var blocked: Dictionary = gp.purchase_skill_node(&"gunslinger", &"gunslinger.weapon_damage")
	check(not bool(blocked.ok) and StringName(blocked.reason) == &"run_active", "PLAYING: the service refuses tree purchases")
	check(not bool((gp.respec_skill_tree(&"gunslinger") as Dictionary).ok), "PLAYING: the service refuses a respec")
	arena.toggle_pause()
	await frames(2)
	check(int(arena.flow_state) == FLOW_PAUSED and not bool((gp.purchase_skill_node(&"gunslinger", &"gunslinger.walk_speed") as Dictionary).ok),
		"PAUSED: still refused (the run is active)")
	arena.toggle_pause()
	await frames(2)
	# A controlled direct profile write during the run (test-only) never
	# reaches the running Player.
	gp.get_profile().skill_trees.set_node(&"gunslinger", &"gunslinger.weapon_damage", 3, 6)
	gp.get_profile().skill_trees.set_node(&"gunslinger", &"gunslinger.walk_speed", 3, 6)
	arena.player.upgrades.refresh_stats()
	check(near(stats_of(arena).damage, damage_before) and near(float(arena.player.get_walk_speed()), walk_before),
		"a profile change mid-run never changes the running build (rebuilds keep the frozen factor)")
	check(not arena.player.apply_meta_build(TreeBuild.new(&"gunslinger", 1.5, 1.4, 1.9)),
		"a second build hand-over is refused")
	check(not arena.player.upgrades.set_meta_damage_multiplier(1.9) and near(stats_of(arena).damage, damage_before),
		"the damage factor is set once per run")
	check(near(build.damage_multiplier(), 1.02), "the captured snapshot object itself never changed")
	check(arena.player.upgrades.get_selected_count() == 0 and int(arena.run_state.total_xp) == 0,
		"no run skill family or RunXP is consumed by permanent bonuses")
	# Restart: a fresh Arena captures a fresh snapshot.
	arena.finish_run(false, &"hit")
	await frames(3)
	check(gp.skill_tree_block_reason() == &"", "after RESULT the tree is open again")
	var restarted: Node = await new_arena(GUNSLINGER)
	check(near((restarted.meta_build as TreeBuild).damage_multiplier(), 1.06) and near(stats_of(restarted).damage, damage_before / 1.02 * 1.06, 0.0001),
		"Restart / a new run captures the new ranks (x1.06)")
	check(near(float(restarted.player.get_walk_speed()), walk_before / 1.01 * 1.03, 0.0001), "and the new walking speed")
	check(restarted.meta_build != build, "every run owns its own snapshot object")
	# Standalone players / actors / rank states without a build stay neutral.
	var actor: Node = (load("res://scripts/player/player.gd") as GDScript).new()
	check(not bool(actor.get("meta_build_applied")) and near(float(actor.get("meta_walk_multiplier")), 1.0),
		"a Player without a hand-over stays neutral")
	actor.free()
	var standalone := UpgradeState.new(load("res://scripts/characters/character_catalog.gd").get_definition(GUNSLINGER))
	check(near(standalone.meta_damage_multiplier, 1.0) and near(standalone.get_stats().damage,
		WeaponStats.build(standalone.weapon, {}, standalone.pool).damage, 0.0), "a standalone UpgradeState is neutral and bit-exact")
	change_scene_to_file(TITLE_SCENE)
	await frames(4)


# ---------------------------------------------------------------- ultimate --

func _test_ultimate() -> void:
	fresh_lease({&"gunslinger": 40})
	check(gp.resolve_ultimate(&"gunslinger", &"sun_lance") == &"", "a fresh profile: Sun Lance is not owned")
	check(buy(&"gunslinger", "weapon_damage", 1) and buy(&"gunslinger", "ultimate.sun_lance", 1),
		"Weapon Damage 1 + Sun Lance bought (7 points)")
	var armed: Node = await new_arena(GUNSLINGER, &"sun_lance")
	check(StringName(armed.ultimate_loadout) == &"sun_lance" and StringName(armed.ultimates.loadout) == &"sun_lance",
		"the bought Ultimate resolves and is frozen for the run")
	var neutral_reference := WeaponStats.build(armed.player.weapon, {}, armed.player.upgrades.pool).reference_volley()
	check(near(stats_of(armed).reference_volley(), neutral_reference * 1.02, 0.00001),
		"the Ultimate reference D follows Weapon Damage once (x1.02)")
	armed.finish_run(false, &"hit")
	await frames(3)
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	session.set_ultimate(GUNSLINGER, &"sun_lance")
	var reset: Dictionary = gp.respec_skill_tree(&"gunslinger")
	check(bool(reset.ok) and int(reset.refund) == 7 and session.get_ultimate(GUNSLINGER) == &"",
		"respec refunds 7 and resets the paid selection to NONE")
	var after: Node = await new_arena(GUNSLINGER, &"sun_lance")
	check(StringName(after.ultimate_loadout) == &"" and (after.meta_build as TreeBuild).is_neutral(),
		"a stale request after the respec resolves to NONE and the build is neutral")
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	# A retained right (explicit recorded grant fixture) stays usable.
	gp.get_profile().grant_unlock(&"ultimate.gravity_core")
	check(buy(&"gunslinger", "walk_speed", 1), "Walking Speed 1 bought")
	session.set_ultimate(GUNSLINGER, &"gravity_core")
	gp.respec_skill_tree(&"gunslinger")
	check(session.get_ultimate(GUNSLINGER) == &"gravity_core", "a retained selected Ultimate survives the respec")
	var kept: Node = await new_arena(GUNSLINGER, &"gravity_core")
	check(StringName(kept.ultimate_loadout) == &"gravity_core", "and resolves in the next run")
	check(not bool((gp.purchase_skill_node(&"gunslinger", &"gunslinger.ultimate.gravity_core") as Dictionary).ok),
		"it is never sold again")
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	# Cross-character and corrupt requests stay NONE.
	var cross: Node = await new_arena(SCATTERGUNNER, &"sun_lance")
	check(StringName(cross.ultimate_loadout) == &"", "a cross-character request resolves to NONE")
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	check(gp.resolve_ultimate(&"gunslinger", 42) == &"" and gp.resolve_ultimate(&"gunslinger", &"") == &"",
		"NONE / corrupt requests stay NONE")
	check(int(gp.ultimates_unlocked) == 0, "no Ultimate grant notice was ever produced")



func own_mutation(arena: Node, mutation_id: StringName) -> void:
	# The run's validated snapshot restore (as regression/mutation_pool.gd
	# does); the permanent radius factor is not part of mutation snapshots.
	arena.run_state.mutations.restore_snapshot({"version": 2, "owned": [String(mutation_id)],
		"infected": arena.run_state.is_infected()})
