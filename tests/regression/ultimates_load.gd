extends SceneTree

# ---------------------------------------------------------------------------
# ULTIMATES LOAD: each of the six Ultimates (every character, both options)
# runs its FULL effect in a real arena against a CONSTANT crowd of 240 real
# enemies (the shipped live cap; the 241st spawn is refused and the director
# cap is never changed). Every enemy is spawned through the arena's
# SpawnDirector with a huge health multiplier, so NO enemy dies during the
# scenario: the crowd is checked to stay exactly 240 living enemies at every
# sampled physics step (a shrinking crowd is never reported as cap evidence).
#
# Per scenario the suite samples EVERY physics step and asserts:
#   - the declared, NONZERO per-step budgets (shape queries, world/LOS rays,
#     live projectiles, live burns, targets per tick/dash, spawns per step)
#     are never exceeded, and the budget that the crowd must saturate IS
#     reached (proving the cap is exercised, not vacuous)
#   - the effect's actual completion counts (ticks, triggers, arms, burns,
#     swings, dashes) match the real durations
#   - the controller ends cleanly (no visuals, no lock, no live burn)
# Wall-clock frame times are printed as "info:" lines only (headless, not a
# rendered FPS claim; never asserted).
#
# Prints "SECTION <scenario>" markers, "info:" lines, "SECTION <scenario>
# checks=N", then "ULTIMATES LOAD checks=N failures=M scenarios=6/6"; exits 1
# on any failure or an incomplete scenario.
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/ultimates_load.gd
# All four persistence leases first; real files compared by SHA-256.
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const Mastery := preload("res://scripts/ultimates/mastery_rules.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const CROWD := 240
const TOUGH := 100000.0
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const SCENARIO_MINIMUMS := {"sun_lance": 15, "gravity_core": 15, "crossfire": 18,
	"dragon_breath": 20, "titan_scythe": 15, "last_harvest": 17}

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var section := ""
var section_counts := {}
var scenarios_complete := 0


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
	var minimum := int(SCENARIO_MINIMUMS.get(section, 1000000))
	if DisplayServer.get_name() != "headless":
		minimum += 2
	if count < minimum:
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section, count, minimum])
	else:
		scenarios_complete += 1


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
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	for ultimate_id in Catalog.ids():
		begin_section(String(ultimate_id))
		await _scenario(ultimate_id)
		end_section()
	Input.action_release(&"ultimate")
	gi._on_keyboard_mouse_activity()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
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
	print("ULTIMATES LOAD checks=%d failures=%d scenarios=%d/%d" % [checks, failures, scenarios_complete, Catalog.ids().size()])
	quit(0 if failures == 0 and scenarios_complete == Catalog.ids().size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


# ------------------------------------------------------------- scenario --

func _character_index(ultimate_id: StringName) -> int:
	match Catalog.character_of(ultimate_id):
		&"gunslinger":
			return GUNSLINGER
		&"desert_reaper":
			return REAPER
	return SCATTERGUNNER


func _arena(ultimate_id: StringName) -> Node:
	gp.end_debug_lease()
	gp.begin_debug_lease()
	var profile: ProfileData = gp.get_profile()
	var character_id := Catalog.character_of(ultimate_id)
	if Catalog.unlock_rule(ultimate_id) == Catalog.UNLOCK_BOSS:
		profile.add_to_set(&"boss_victory_characters", character_id)
	else:
		profile.add_counter(Mastery.counter_key(character_id), Mastery.threshold(Catalog.SECOND_UNLOCK_LEVEL))
	var index := _character_index(ultimate_id)
	session.selected_character = index
	session.selected_mode = 0
	session.set_ultimate(index, ultimate_id)
	paused = false
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["spawn_seed", "upgrade_seed", "area_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 6161)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e9
	arena.combat.clear_transient_actors(null)
	await physics_frame
	await physics_frame
	return arena


func _fill_crowd(arena: Node) -> int:
	# 240 real enemies on a 1.2 m grid around the player (the player's own
	# cell left free), mixed Walkers and Tanks, standing still, too tough to
	# die. Returns how many spawned; the 241st must be refused.
	var hero: Node3D = arena.player
	var spawned := 0
	var index := 0
	for gx in range(-9, 10):
		for gz in range(-9, 10):
			if spawned >= CROWD:
				break
			var offset := Vector3(float(gx) * 1.2, 0.0, float(gz) * 1.2)
			if offset.length() < 1.3:
				continue
			var path := TANK if index % 5 == 0 else WALKER
			index += 1
			var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": TOUGH, "xp_reward": 0},
				hero.global_position + offset)
			if enemy != null:
				enemy.set("movement_speed", 0.0)
				spawned += 1
	return spawned


func _alive(arena: Node) -> int:
	var count := 0
	for enemy in arena.enemies.get_children():
		if enemy.get("is_dead") != true and not enemy.is_queued_for_deletion():
			count += 1
	return count


func _scenario(ultimate_id: StringName) -> void:
	var arena: Node = await _arena(ultimate_id)
	var controller: Node = arena.ultimates
	check(controller.loadout == ultimate_id, "%s is equipped" % ultimate_id)
	var cap: int = arena.director.max_enemies
	check(cap == CROWD, "the director keeps the shipped live cap of 240 (%d)" % cap)
	var spawned := _fill_crowd(arena)
	var extra: Variant = arena.director.spawn_definition(load(WALKER), {"health_multiplier": TOUGH}, arena.player.global_position
		+ Vector3(30.0, 0.0, 30.0))
	check(spawned == CROWD and extra == null, "240 real enemies spawned; the 241st is refused")
	gi._on_pad_activity(4)
	arena.player.stick_aim_direction = Vector3.RIGHT
	await physics_frame
	await physics_frame
	check(_alive(arena) == CROWD, "the crowd starts at 240 living enemies")
	var queries: RefCounted = controller.context.queries
	var budget := _budget(ultimate_id)
	var duration := Catalog.duration(ultimate_id)
	var effect: RefCounted = controller.effect
	var effect_before: int = effect.get("queries_issued")
	var shapes_before: int = queries.get("shape_queries")
	var rays_before: int = queries.get("ray_queries")
	controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
	# Gameplay tests cover the real input edge. Call its controller boundary
	# here so sampling includes the FIRST effect step and activation queries.
	check(controller.request_activation() and controller.activations == 1, "the controller activated %s" % ultimate_id)
	var max_shapes := 0
	var max_rays := 0
	var max_effect := 0
	var min_alive := CROWD
	var sampled := 0
	var started := Time.get_ticks_usec()
	var drawn_before := Engine.get_frames_drawn()
	var swings_before: int = arena.combat.melee_swings
	var total := steps(duration + 3.4)
	var fire_timer := 0.0
	for step in range(total):
		# Weapon modifiers need real triggers/swings at the weapon's cadence.
		if ultimate_id in [Catalog.CROSSFIRE, Catalog.DRAGON_BREATH, Catalog.TITAN_SCYTHE]:
			fire_timer -= 1.0 / float(Engine.physics_ticks_per_second)
			if fire_timer <= 0.0 and controller.is_busy() and bool(effect.get("active")):
				arena.player.shot_cooldown = 0.0
				arena.player._perform_attack(Vector3.RIGHT)
				fire_timer = float(arena.player.get_attack_interval())
		await physics_frame
		var shapes: int = int(queries.get("shape_queries")) - shapes_before
		var rays: int = int(queries.get("ray_queries")) - rays_before
		shapes_before = queries.get("shape_queries")
		rays_before = queries.get("ray_queries")
		max_shapes = maxi(max_shapes, shapes)
		max_rays = maxi(max_rays, rays)
		var own: int = int(effect.get("queries_issued")) - effect_before
		effect_before = effect.get("queries_issued")
		max_effect = maxi(max_effect, own)
		min_alive = mini(min_alive, _alive(arena))
		sampled += 1
		if not controller.is_busy() and step > steps(duration) + 2:
			break
	var elapsed_ms := float(Time.get_ticks_usec() - started) / 1000.0
	if DisplayServer.get_name() != "headless":
		check(Engine.get_frames_drawn() > drawn_before, "rendered frames advanced during the full effect")
		check(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME) > 0,
			"the real rendering backend submitted draw calls")
	print("info: %s sampled=%d steps wall=%.1f ms (%.2f ms/step) max_shape_queries=%d max_rays=%d max_effect_queries=%d min_alive=%d" % [
		ultimate_id, sampled, elapsed_ms, elapsed_ms / float(maxi(sampled, 1)), max_shapes, max_rays, max_effect, min_alive])
	print("info: %s snapshot %s" % [ultimate_id, str(effect.call("snapshot"))])
	check(min_alive == CROWD and _alive(arena) == CROWD, "the crowd stayed exactly 240 living enemies (min %d)" % min_alive)
	check(int(budget.shapes) > 0 and max_shapes <= int(budget.shapes),
		"shape queries per step <= %d (max %d)" % [int(budget.shapes), max_shapes])
	check(int(budget.rays) > 0 and max_rays <= int(budget.rays), "world/LOS rays per step <= %d (max %d)" % [int(budget.rays), max_rays])
	check(int(budget.effect) > 0 and max_effect <= int(budget.effect),
		"the effect's own queries per step <= %d (max %d)" % [int(budget.effect), max_effect])
	check(max_shapes > 0 or ultimate_id == Catalog.CROSSFIRE or ultimate_id == Catalog.TITAN_SCYTHE,
		"the bounded broadphase was really used (max %d)" % max_shapes)
	check(not controller.is_busy() and controller.owned_visuals().is_empty(), "the effect ended and every visual was freed")
	check(not bool(arena.player.ultimate_attack_locked) and not bool(arena.player.ultimate_motion_locked)
		and (arena.player.ultimate_melee_modifier as Dictionary).is_empty(), "no lock or modifier remains")
	await _scenario_specifics(ultimate_id, arena, effect, swings_before)
	gi._on_keyboard_mouse_activity()


func _budget(ultimate_id: StringName) -> Dictionary:
	# Declared per-physics-step budgets (all NONZERO): "shapes"/"rays" are the
	# shared EffectQueries helper's broadphase shape queries and world/LOS
	# rays, "effect" the effect's own query counter (Crossfire's arm rays).
	# One physics step (1/60 s) holds at most one tick of every ticking effect.
	var tuning := Catalog.tuning(ultimate_id)
	if ultimate_id == &"sun_lance":
		# one capsule query and one world ray per beam and tick
		return {"shapes": int(tuning.max_beams), "rays": int(tuning.max_beams), "effect": 2 * int(tuning.max_beams)}
	if ultimate_id == &"gravity_core":
		# one cylinder per tick; one movement ray + one LOS ray per candidate
		# Includes the initial cast's clipping ray in the first sampled step.
		return {"shapes": 1, "rays": 2 + int(tuning.max_targets) + 8, "effect": 3}
	if ultimate_id == &"crossfire":
		# at most max_sweeps ray sweeps per live lattice record (own ray
		# object; the shared helper is unused)
		return {"shapes": 1, "rays": 1, "effect": int(tuning.max_live_records) * int(tuning.max_sweeps)}
	if ultimate_id == &"dragon_breath":
		# at most 4 spread/death queries per step, LOS rays per tried candidate
		# (immediate spreads read 8 candidates, death bursts 12)
		return {"shapes": int(tuning.max_spread_queries_per_step),
			"rays": int(tuning.max_spread_queries_per_step) * maxi(int(tuning.spread_query_results), int(tuning.death_query_results)),
			"effect": int(tuning.max_spread_queries_per_step)}
	if ultimate_id == &"titan_scythe":
		# the swing itself is the weapon's existing single sector test
		return {"shapes": 1, "rays": 1, "effect": 1}
	# last_harvest: one capsule per dash step, one LOS ray per new target
	return {"shapes": 1, "rays": int(tuning.max_targets_per_dash) + 4, "effect": 1}


func _scenario_specifics(ultimate_id: StringName, arena: Node, effect: RefCounted, swings_before: int) -> void:
	var tuning := Catalog.tuning(ultimate_id)
	var snapshot: Dictionary = effect.call("snapshot")
	if ultimate_id == &"sun_lance":
		check(int(effect.get("ticks_done")) == 50, "completion: 50 lance ticks over 5 s (%d)" % int(effect.get("ticks_done")))
		check(int(effect.get("beam_hits")) > 0 and int(effect.get("max_candidates_seen")) <= int(tuning.max_targets_per_beam),
			"targets per beam and tick capped at %d (max %d)" % [int(tuning.max_targets_per_beam), int(effect.get("max_candidates_seen"))])
		check(int(snapshot.get("ledger_size", -1)) == 0 and int(effect.get("ledger_full")) == 0,
			"the per-target ledger stayed below 256 and was cleared at the end")
	elif ultimate_id == &"gravity_core":
		check(int(effect.get("ticks_done")) == 28, "completion: 28 core ticks (%d)" % int(effect.get("ticks_done")))
		check(int(effect.get("max_tick_hits")) == int(tuning.max_targets), "the crowd saturates 16 hits per tick exactly")
		check(int(effect.get("pulls_offered")) > 0 and int(snapshot.get("pull_targets", -1)) == 0, "pulls ran and were released at the end")
	elif ultimate_id == &"crossfire":
		var triggers: int = effect.get("triggers_seen")
		check(triggers >= 10, "completion: >= 10 regular triggers in 10 s (%d)" % triggers)
		check(int(effect.get("carriers_spawned")) == triggers, "exactly one lattice carrier per trigger (%d)" % int(effect.get("carriers_spawned")))
		check(int(effect.get("emissions_done")) <= int(tuning.emissions) * triggers
			and int(effect.get("branches_spawned")) + int(effect.get("records_refused")) == 2 * int(effect.get("emissions_done")),
			"two branches per emission, at most 8 emissions per trigger (spawned + refused)")
		check(int(effect.get("max_live_seen")) <= int(tuning.max_live_records) and int(effect.get("max_spawned_step")) <= int(tuning.max_spawns_per_step)
			and int(effect.get("max_live_seen")) > 0, "live records <= 72 and spawns per step <= 24")
		check(int(effect.get("lattice_hits")) > 0 and int(effect.get("max_group_hits")) <= int(tuning.max_hits_per_trigger),
			"the lattice hit the crowd, at most 12 targets per trigger (max %d)" % int(effect.get("max_group_hits")))
		check(float(effect.get("lattice_damage")) <= float(triggers) * float(effect.call("trigger_budget")) + 0.001,
			"lattice damage within triggers x 3.6 D (%.2f)" % float(effect.get("lattice_damage")))
		print("info: crossfire refusals records=%d cap=%d repeats=%d walls=%d spent=%d max_rays_step=%d" % [
			int(effect.get("records_refused")), int(effect.get("cap_refusals")), int(effect.get("ledger_repeats")),
			int(effect.get("lane_walls")), int(effect.get("records_spent")), int(effect.get("max_rays_step"))])
	elif ultimate_id == &"dragon_breath":
		check(int(effect.get("triggers_tracked")) >= 9, "completion: >= 9 triggers in 8 s (%d)" % int(effect.get("triggers_tracked")))
		check(int(effect.get("max_burns_seen")) > 0 and int(effect.get("max_burns_seen")) <= int(tuning.max_burns),
			"real fixed-aim weapon triggers exercised bounded burns")
		# A fixed firing lane naturally renews nearby targets. Saturate the
		# admission boundary separately on the SAME 240 real actors; this is
		# an explicit stress probe, not a claim about ordinary shot cadence.
		var controller: Node = arena.ultimates
		controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
		check(controller.request_activation(), "start the separate burn admission saturation probe")
		for enemy: Node3D in arena.enemies.get_children():
			effect.call("apply_burn", enemy, float(effect.get("primary_tick")), false, controller.context)
		check(int(effect.get("max_burns_seen")) == int(tuning.max_burns), "the crowd saturates the 32 live burns")
		check(int(effect.get("burns_overflowed")) > 0, "burns beyond 32 were refused, never evicted")
		await physics_frame
		var tick_start: int = effect.get("burn_ticks")
		for step in range(steps(3.2)):
			await physics_frame
		check(int(effect.get("burn_ticks")) - tick_start == 32 * 6 and _alive(arena) == CROWD,
			"the admitted 32 burns execute six ticks each without shrinking the crowd")
		controller.cancel_for_travel()
		check(int(effect.get("max_spread_queries_step")) <= int(tuning.max_spread_queries_per_step)
			and int(effect.get("spreads_resolved")) > 0, "spread queries per step <= 4")
		check(int(effect.get("burn_ticks")) > 0 and int(effect.call("burn_count")) == 0 and int(effect.call("pending_spreads")) == 0,
			"burns ticked and all ended after their 3 s")
	elif ultimate_id == &"titan_scythe":
		var swings: int = int(arena.combat.melee_swings) - swings_before
		check(swings >= 20, "completion: >= 20 titan swings in 18 s (%d)" % swings)
		check(int(arena.combat.titan_only_hits) > 0 and int(arena.combat.titan_bonus_hits) > 0, "both titan shares hit the crowd")
		check(near_one(arena.player.weapon_mesh.scale.x), "the scythe model is back to normal size")
	else:
		# Last Harvest. A 1.2 m grid puts up to about two dozen bodies on an
		# 8 m lane, so the 24-target cap is bounded here (reported, not
		# asserted as saturated).
		check(int(effect.get("dashes_started")) == int(tuning.dashes), "completion: three cutting dashes")
		check(not bool(arena.player.call("is_ultimate_protected")) and int(effect.get("protection_releases")) == 1,
			"the Ultimate protection was released once at the end")
		check(int(effect.get("max_hits_in_dash")) > 0 and int(effect.get("max_hits_in_dash")) <= int(tuning.max_targets_per_dash),
			"targets per dash > 0 and <= 24 (max %d)" % int(effect.get("max_hits_in_dash")))
		check(int(effect.get("dash_hits")) <= int(tuning.dashes) * int(tuning.max_targets_per_dash),
			"total cut hits bounded by 3 x 24")
		check(not bool(arena.player.call("is_ultimate_dashing")) and not bool(arena.player.ultimate_motion_locked),
			"the dash mutex released")


func near_one(value: float) -> bool:
	return absf(value - 1.0) < 0.0001
