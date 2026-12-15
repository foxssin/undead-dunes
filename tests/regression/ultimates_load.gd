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
#   - the effect's actual completion counts (ticks, volleys / shots, triggers,
#     crossing layers, burns, swings, the nine dashes) match the real durations
#     (the Ultimate pixel-art pass revised the Sun Lance, Crossfire and Last Harvest contracts)
#   - the controller ends cleanly (no visuals, no lock, no live burn)
# STAGING (Last Harvest only): the pinned aim is turned around once in each of
# the effect's eight aim gaps, so its nine full 8 m dashes stay inside the
# crowd instead of leaving the ordinary despawn range in one straight line;
# the re-aim count, the nine real dash paths and the largest distance from the
# start are asserted. Nothing else differs from the other scenarios.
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
		# CHANGED CONTRACT (skill trees): the boss bridge is retired; an explicit
		# recorded grant fixture stands for an owned first option.
		profile.grant_unlock(Catalog.unlock_id(ultimate_id))
	else:
		profile.grant_unlock(Catalog.unlock_id(Catalog.for_character(character_id)[1]))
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
	# LAST HARVEST STAGING (this scenario only). Nine 8 m dashes along ONE aim
	# would carry the player 72 m away, past the director's ordinary despawn
	# range of the standing crowd. So the pinned pad aim is turned around in
	# the effect's own 0.25 s aim gaps (the legal re-aim the effect documents:
	# each dash reads the aim right before it starts), once per gap, and the
	# nine full dashes sweep back and forth through the original crowd. Only
	# the aim input changes: no actor or player is moved, recentred or topped
	# up, despawning and every cap stay as shipped.
	var harvest_dashes := int(Catalog.tuning(Catalog.LAST_HARVEST)["dashes"])
	var harvest_origin: Vector3 = arena.player.global_position
	var reaim_for := -1
	var reaims := 0
	var max_excursion := 0.0
	for step in range(total):
		if ultimate_id == Catalog.LAST_HARVEST and controller.is_busy() and int(effect.get("phase")) == 2 \
				and int(effect.get("dash_index")) > reaim_for:
			# First sampled step of the gap after dash `reaim_for` (0-based).
			reaim_for = int(effect.get("dash_index"))
			if reaim_for + 1 < harvest_dashes:
				gi._on_pad_activity(4)
				arena.player.stick_aim_direction = Vector3.LEFT if reaim_for % 2 == 0 else Vector3.RIGHT
				reaims += 1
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
		var away: Vector3 = arena.player.global_position - harvest_origin
		max_excursion = maxf(max_excursion, Vector2(away.x, away.z).length())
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
	if ultimate_id == Catalog.LAST_HARVEST:
		# Non-vacuity of the staging above: the re-aim is bounded (once per gap
		# between two dashes), every dash is a REAL full-length dash along the
		# aim of its gap, and the player never left the original crowd.
		var paths: Array = effect.call("dash_paths")
		var dash_distance := float(Catalog.tuning(Catalog.LAST_HARVEST)["dash_distance"])
		var full := 0
		var turned := 0
		var lengths: Array[float] = []
		for index in range(paths.size()):
			var travel: Vector3 = (paths[index] as Dictionary)["to"] - (paths[index] as Dictionary)["from"]
			var length := Vector2(travel.x, travel.z).length()
			lengths.append(snappedf(length, 0.001))
			if length >= dash_distance - 0.1 and length <= dash_distance + 0.05:
				full += 1
			if (travel.x > 0.0) == (index % 2 == 0) and absf(travel.z) <= 0.05:
				turned += 1
		print("info: last_harvest reaims=%d dashes=%s max_excursion=%.2f m" % [reaims, str(lengths), max_excursion])
		check(reaims == harvest_dashes - 1 and reaim_for == harvest_dashes - 1,
			"staging: the aim was turned exactly once in each of the %d gaps between two dashes (%d)" % [harvest_dashes - 1, reaims])
		check(paths.size() == harvest_dashes and full == harvest_dashes and turned == harvest_dashes,
			"all nine dashes really ran their full %.1f m, alternating +x / -x along the re-aimed direction (%s)" % [dash_distance, str(lengths)])
		check(max_excursion >= dash_distance - 0.1 and max_excursion <= dash_distance + 0.1,
			"the player stayed inside the original crowd for the whole sequence (max %.2f m from the start)" % max_excursion)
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


func _cross_aim_sweeps() -> int:
	var script := load("res://scripts/ultimates/effects/crossfire_effect.gd") as GDScript
	return int(script.get_script_constant_map().get("MAX_AIM_SWEEPS", 8))


func _budget(ultimate_id: StringName) -> Dictionary:
	# Declared per-physics-step budgets (all NONZERO): "shapes"/"rays" are the
	# shared EffectQueries helper's broadphase shape queries and world/LOS
	# rays, "effect" the effect's own query counter (Crossfire's arm rays).
	# One physics step (1/60 s) holds at most one tick of every ticking effect.
	var tuning := Catalog.tuning(ultimate_id)
	if ultimate_id == &"sun_lance":
		# CHANGED CONTRACT (Ultimate pixel-art pass): a barrage of real swept shots instead of
		# beam ticks. One capsule sweep per live shot (at most max_live_shots,
		# plus the lead sweep of the shots emitted in this step) and one world
		# ray per emitted lance (at most max_volleys_per_step volleys).
		# Sun Lance shot origin: plus ONE muzzle ray (eye -> muzzle point) per volley.
		var emitted := int(tuning.lances_per_volley) * int(tuning.max_volleys_per_step)
		var volleys := int(tuning.max_volleys_per_step)
		return {"shapes": int(tuning.max_live_shots) + emitted, "rays": emitted + volleys,
			"effect": int(tuning.max_live_shots) + 2 * emitted + volleys}
	if ultimate_id == &"gravity_core":
		# one cylinder per tick; one movement ray + one LOS ray per candidate
		# Includes the initial cast's clipping ray in the first sampled step.
		return {"shapes": 1, "rays": 2 + int(tuning.max_targets) + 8, "effect": 3}
	if ultimate_id == &"crossfire":
		# CHANGED CONTRACT (Ultimate pixel-art pass): hitscan volleys instead of lattice
		# records. Per trigger one spine ray and two side rays per crossing
		# layer through the shared helper (no shape query: the targets come
		# from ONE bounded pass over the <= 240 live enemies).
		# Crossfire impact cluster: per trigger at most 3 helper rays per
		# cluster line (centre reachability + both ends) and max_occlusion_rays
		# line-of-sight rays; the effect also counts its own aim-ray sweeps (the
		# snapshot at the first pellet, plus a re-cast if the trigger's aim differs).
		var helper_rays := 3 * int(tuning.cross_layers) + int(tuning.max_occlusion_rays)
		return {"shapes": 1, "rays": helper_rays, "effect": helper_rays + 2 * _cross_aim_sweeps()}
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
		# CHANGED CONTRACT (Ultimate pixel-art pass): 60 volleys of 5 real shots replace the 50
		# beam ticks; the bounded ledger check is unchanged.
		var volleys := roundi(float(tuning.duration) * float(tuning.volleys_per_second))
		check(int(effect.get("volleys_emitted")) == volleys and int(effect.get("volleys_dropped")) == 0
			and int(effect.get("shots_fired")) + int(effect.get("shots_refused")) == volleys * int(tuning.lances_per_volley),
			"completion: %d volleys x %d lances over 5 s (%d volleys, %d shots, %d refused)" % [volleys,
			int(tuning.lances_per_volley), int(effect.get("volleys_emitted")), int(effect.get("shots_fired")),
			int(effect.get("shots_refused"))])
		check(int(effect.get("shot_hits")) > 0 and int(effect.get("max_candidates_seen")) <= int(tuning.max_candidates_per_shot)
			and int(effect.get("max_live_seen")) > 0 and int(effect.get("max_live_seen")) <= int(tuning.max_live_shots),
			"sweep candidates capped at %d (max %d), live shots <= %d (max %d)" % [int(tuning.max_candidates_per_shot),
			int(effect.get("max_candidates_seen")), int(tuning.max_live_shots), int(effect.get("max_live_seen"))])
		check(int(snapshot.get("ledger_size", -1)) == 0 and int(effect.get("ledger_full")) == 0,
			"the per-target ledger stayed below 256 and was cleared at the end")
	elif ultimate_id == &"gravity_core":
		check(int(effect.get("ticks_done")) == 28, "completion: 28 core ticks (%d)" % int(effect.get("ticks_done")))
		check(int(effect.get("max_tick_hits")) == int(tuning.max_targets), "the crowd saturates 16 hits per tick exactly")
		check(int(effect.get("pulls_offered")) > 0 and int(snapshot.get("pull_targets", -1)) == 0, "pulls ran and were released at the end")
	elif ultimate_id == &"crossfire":
		var triggers: int = effect.get("triggers_seen")
		check(triggers >= 10, "completion: >= 10 regular triggers in 10 s (%d)" % triggers)
		# CHANGED CONTRACT (Ultimate pixel-art pass): one instant supplemental volley per
		# trigger replaces the carrier / branch records. Kept: one per trigger,
		# at most 12 targets and 3.6 D per trigger.
		check(int(effect.get("volleys_resolved")) == triggers, "exactly one supplemental volley per trigger (%d)" % int(effect.get("volleys_resolved")))
		check(int(effect.get("layers_emitted")) + int(effect.get("layers_blocked")) == int(tuning.cross_layers) * triggers
			and int(effect.get("side_rays")) == 2 * int(effect.get("layers_emitted")),
			"six cluster lines per trigger (emitted + wall-blocked), two end rays per emitted line")
		var ray_cap := 3 * int(tuning.cross_layers) + int(tuning.max_occlusion_rays) + _cross_aim_sweeps()
		check(int(effect.get("max_scan_seen")) > 0 and int(effect.get("max_scan_seen")) <= int(tuning.max_scan)
			and int(effect.get("scans_truncated")) == 0 and int(effect.get("max_rays_trigger")) <= ray_cap,
			"one bounded pass over the 240 live enemies and <= %d rays per trigger (max %d)" % [ray_cap, int(effect.get("max_rays_trigger"))])
		check(int(effect.get("cross_hits")) > 0 and int(effect.get("max_group_hits")) <= int(tuning.max_hits_per_trigger),
			"the crossing layers hit the crowd, at most 12 targets per trigger (max %d)" % int(effect.get("max_group_hits")))
		check(float(effect.get("cross_damage")) <= float(triggers) * float(effect.call("trigger_budget")) + 0.001,
			"supplemental damage within triggers x 3.6 D (%.2f)" % float(effect.get("cross_damage")))
		check(int(effect.get("pellets_resolved")) >= triggers and int(arena.bullets.get_child_count()) == 0,
			"every pellet of the window resolved at once: none is still flying (%d resolved)" % int(effect.get("pellets_resolved")))
		print("info: crossfire cap=%d repeats=%d walls=%d pellet_hits=%d tracers_refused=%d max_reach=%.1f" % [
			int(effect.get("cap_refusals")), int(effect.get("ledger_repeats")), int(effect.get("lane_walls")),
			int(effect.get("pellet_hits")), int(effect.get("tracers_refused")), float(effect.get("max_reach_seen"))])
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
		# CHANGED CONTRACT (Ultimate pixel-art pass): nine dashes (was three); the tuning value
		# itself is asserted, so the count follows the catalog.
		check(int(effect.get("dashes_started")) == int(tuning.dashes) and int(tuning.dashes) == 9,
			"completion: nine cutting dashes (%d)" % int(effect.get("dashes_started")))
		check(not bool(arena.player.call("is_ultimate_protected")) and int(effect.get("protection_releases")) == 1,
			"the Ultimate protection was released once at the end")
		check(int(effect.get("max_hits_in_dash")) > 0 and int(effect.get("max_hits_in_dash")) <= int(tuning.max_targets_per_dash),
			"targets per dash > 0 and <= 24 (max %d)" % int(effect.get("max_hits_in_dash")))
		check(int(effect.get("dash_hits")) <= int(tuning.dashes) * int(tuning.max_targets_per_dash),
			"total cut hits bounded by 9 x 24")
		check(not bool(arena.player.call("is_ultimate_dashing")) and not bool(arena.player.ultimate_motion_locked),
			"the dash mutex released")


func near_one(value: float) -> bool:
	return absf(value - 1.0) < 0.0001
