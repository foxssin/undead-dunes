extends SceneTree

# Uncapped renderer benchmark. Only evaluate the steady loop, excluding screenshots and startup.
const SentinelRules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const ScrapRules := preload("res://scripts/passives/scrap_guardians_rules.gd")
const WardenRules := preload("res://scripts/passives/warden_blades_rules.gd")
const MEMORY_STORE_PATH := "res://scripts/progression/profiles/memory_profile_store.gd"
const PROFILE_OWNER_PATH := "res://scripts/progression/profiles/profile_owner.gd"
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]

func equip_all(character_id: StringName) -> bool:
	# Warden Blades, Sentinel Revolvers and Scrap Guardians bought and
	# equipped in the three slots of Shared Passive Slots III.
	gp.end_debug_lease()
	var owner: Variant = (load(PROFILE_OWNER_PATH) as GDScript).call("local_owner")
	gp.begin_debug_lease({"store": (load(MEMORY_STORE_PATH) as GDScript).new(owner)})
	for owner_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(owner_id, 60 * 1800)
	return bool(gp.purchase_skill_node(&"scattergunner", &"scattergunner.walk_speed").ok) \
		and bool(gp.purchase_skill_node(&"scattergunner", &"scattergunner.passive.scrap_guardians").ok) \
		and bool(gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.walk_speed").ok) \
		and bool(gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.passive.warden_blades").ok) \
		and bool(gp.purchase_skill_node(&"gunslinger", &"gunslinger.walk_speed").ok) \
		and bool(gp.purchase_skill_node(&"gunslinger", &"gunslinger.passive.sentinel_revolvers").ok) \
		and bool(gp.purchase_shared_node(&"scattergunner", &"shared.passive_slots").ok) \
		and bool(gp.purchase_shared_node(&"scattergunner", &"shared.passive_slots").ok) \
		and bool(gp.equip_passive(character_id, 0, WardenRules.ID).ok) \
		and bool(gp.equip_passive(character_id, 1, SentinelRules.ID).ok) \
		and bool(gp.equip_passive(character_id, 2, ScrapRules.ID).ok)


const Source := preload("res://scripts/combat/damage_source.gd")
const Hint := preload("res://scripts/combat/death_visual_hint.gd")
const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
var population := 240
var spread := false
var mixed := false
const SCARAB := preload("res://data/enemies/scarab.tres")
const CYCLES := 300
const FOES := [preload("res://data/enemies/walker.tres"), preload("res://data/enemies/runner.tres")]
var gp: Node
var arena: Node
var spawned := 0
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func spawn_one() -> void:
	var angle := TAU * float(spawned % 40) / 40.0 + 0.06 * (spawned / 40.0)
	var radius := 3.4 + float(floori(spawned / 40.0) % 6)
	if spread:
		radius = 6.0 + float(floori(spawned / 40.0) % 6) * 2.4
	var pos := Vector3(1.45 * cos(angle), 0, sin(angle)) * radius
	var definition = (SCARAB if spawned % 2 == 0 else FOES[1]) if mixed else FOES[spawned % 2]
	var enemy: Node = arena.director.spawn_definition(definition,
		{"health_multiplier":1000.0, "xp_reward":0, "provenance":Source.PROVENANCE_REGULAR},
		arena.player.global_position + pos)
	if enemy == null or (definition != SCARAB and not enemy.zombie_variant_body()):
		failures += 1
	spawned += 1

func run() -> void:
	var args := OS.get_cmdline_user_args()
	var out := args[0].trim_prefix("--out=")
	if args.size() > 1:
		population = clampi(int(args[1]), 60, 240)
	if args.size() > 2:
		spread = args[2] == "spread"
		mixed = args[2] == "mixed"
	print("BENCH release=", OS.has_feature("release"), " spread=", spread, " mixed=", mixed, " population=", population)
	seed(7501)
	DirAccess.make_dir_recursive_absolute(out)
	gp = root.get_node("GameProgress")
	gp.begin_debug_lease()
	var session := root.get_node("RunSession")
	session.selected_character = 2
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	var boot := (load(ProjectSettings.get_setting("application/run/main_scene")) as PackedScene).instantiate()
	root.add_child(boot)
	boot.queue_free()
	await process_frame
	if not equip_all(&"scattergunner"):
		printerr("Could not equip three passives")
		gp.end_debug_lease()
		quit(1)
		return
	gp.get_profile().grant_unlock(Catalog.unlock_id(&"dragon_breath"))
	session.set_ultimate(2, &"dragon_breath")
	root.size = Vector2i(1280,720)
	arena = load("res://scenes/run/arena.tscn").instantiate()
	arena.travel_fade_seconds = 0.0
	for property in ["upgrade_seed","loot_seed","spawn_seed","boss_seed","oasis_seed","area_seed","mutation_seed"]:
		arena.set(property,7501)
	change_scene_to_node(arena)
	for n in 6:
		await process_frame
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics_frame
	for i in population:
		spawn_one()
	for i in 12:
		await physics_frame
	var foes: Node = arena.director._enemies
	print("STRESS ",RenderingServer.get_video_adapter_name()," ",RenderingServer.get_current_rendering_method()," ",root.get_texture().get_size()," live=",foes.get_child_count()," failures=",failures)
	if foes.get_child_count() != population or failures > 0:
		gp.end_debug_lease()
		quit(1)
		return
	arena.ultimates.charge.add_active_time(Catalog.CHARGE_SECONDS)
	if not arena.ultimates.request_activation():
		failures += 1
	var samples: Array[float] = []
	var deaths := 0
	var peak_draws := 0
	var start := Time.get_ticks_usec()
	var last := start
	var first_step := Engine.get_physics_frames()
	var physics_peak := 0.0
	var low := population
	# Drive the load from simulation ticks so slow frames cannot silently
	# remove most deaths or leave queued victims counted as replacements.
	var next_volley := 0
	var next_death := 0
	while Engine.get_physics_frames() - first_step < CYCLES or deaths < 50:
		var step := Engine.get_physics_frames() - first_step
		if last - start > 60000000:
			failures += 1
			break
		physics_peak = maxf(physics_peak, Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS))
		low = mini(low, foes.get_child_count())
		for missing in range(population - foes.get_child_count()):
			spawn_one()
		if failures != 0:
			break
		if step >= next_volley:
			arena.player.shot_cooldown = 0.0
			arena.player._perform_attack(Vector3.RIGHT.rotated(Vector3.UP, float(next_volley) * PI / 48.0))
			next_volley += 12
		while step >= next_death and deaths < 50:
			var victim: Node3D = foes.get_child(deaths % 36)
			var hint := Hint.for_melee_swing(&"saber", deaths + 1, false, Vector3.RIGHT, victim.global_position - Vector3.RIGHT)
			victim.take_attributed_visual_hit(1.0e9, Source.MELEE, hint)
			deaths += 1
			next_death += 6
		peak_draws = maxi(peak_draws, int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
		await process_frame
		var now := Time.get_ticks_usec()
		samples.append(float(now - last) / 1000.0)
		last = now
	print("STRESS peak_physics_ms=",physics_peak*1000.0," steps=",Engine.get_physics_frames()-first_step)
	for missing in range(population - foes.get_child_count()):
		spawn_one()
	if samples.is_empty():
		gp.end_debug_lease()
		quit(1)
		return
	var queries := 0
	var rests := 0
	for body in foes.get_children():
		queries += body.crowd_motion_queries
		rests += body.crowd_rest_steps
	print("BENCH survivors_motion=", queries, " rests=", rests, " elapsed_ms=", (last - start) / 1000.0)
	samples.sort()
	var frames := samples.size()
	if low < population - 2 or spawned != population + deaths or deaths != 50 or arena.ultimates.activations != 1:
		failures += 1
	print("STRESS frames=%d fps=%.2f median_ms=%.2f p95_ms=%.2f p99_ms=%.2f peak_draws=%d low=%d spawns=%d kills=%d ultimate=%d failures=%d" % [
		frames,frames * 1000000.0 / float(last-start),samples[floori(frames*0.50)],samples[floori(frames*0.95)],samples[floori(frames*0.99)],
		peak_draws,low,spawned,deaths,arena.ultimates.activations,failures])
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out.path_join("stress.png"))
	gp.end_debug_lease()
	quit(0 if failures == 0 else 1)
