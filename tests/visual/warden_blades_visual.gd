extends SceneTree

# ---------------------------------------------------------------------------
# WARDEN BLADES VISUAL (docs/ARCHITECTURE.md "Passives"): REAL rendered captures
# of the equipped Warden Blades in the shipped arena for all three
# characters, the base form and run ranks I-III (three blades, the warding
# pulse ring), a cut spark, a crowd, the return after area travel and the
# empty arena after Restart. The geometry checks also run headless: what is
# seen is what cuts (blade sprites on the true orbit radius, evenly spaced,
# pulse ring at the true rank I radius), pooled visuals only. Run it once per
# renderer (Forward+ and Compatibility):
#
#   <godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus \
#       --script res://tests/visual/warden_blades_visual.gd -- --out=<folder>/forward
#   <godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility \
#       --script res://tests/visual/warden_blades_visual.gd -- --out=<folder>/compat
#
# Summary: "WARDEN BLADES VISUAL captures=N checks=N failures=0 sections=2/2".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Rules := preload("res://scripts/passives/warden_blades_rules.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const TANK := "res://data/enemies/tank.tres"
const WALKER := "res://data/enemies/walker.tres"
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480)]
const SECTION_MINIMUMS := {"ranks": 48, "lifecycle": 8}

var checks := 0
var failures := 0
var captures := 0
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
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	print("RENDERER ", RenderingServer.get_current_rendering_method(), " display=", DisplayServer.get_name())
	begin_section("ranks")
	for index in range(CHARACTER_IDS.size()):
		await _ranks_scenario(index, SIZES[index % SIZES.size()])
	end_section()
	begin_section("lifecycle")
	await _lifecycle_scenario()
	end_section()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("WARDEN BLADES VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		sections_complete, SECTION_MINIMUMS.size()])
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


func capture(file_name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var renderer := String(RenderingServer.get_current_rendering_method())
	root.get_texture().get_image().save_png(Paths.output_file("warden_blades", "%s-%s.png" % [file_name, renderer]))
	captures += 1


func set_window(dimensions: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(dimensions)
	root.size = dimensions


func equip_profile(character_id: StringName) -> bool:
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	gp.get_profile().economy.credit_units(&"desert_reaper", 7 * 1800)
	return bool(gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.walk_speed").ok) \
		and bool(gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.passive.warden_blades").ok) \
		and bool(gp.equip_passive(character_id, 0, Rules.ID).ok)


func new_arena(character_index: int) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.set_ultimate(character_index, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("area_seed", 77)
	for property in ["spawn_seed", "upgrade_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 6161)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": 0,
		"elite": false}, (arena.player as Node3D).global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func blade_geometry(arena: Node, rank: int) -> Dictionary:
	# The visible blade sprites against the rules: radius and even spacing.
	var view: Node = arena.passives.warden_view
	var center: Vector3 = (arena.player as Node3D).global_position
	var radii_ok := true
	var angles: Array[float] = []
	var shown := 0
	for sprite: Sprite3D in view.blades:
		if not sprite.visible:
			continue
		shown += 1
		var flat := Vector2(sprite.global_position.x - center.x, sprite.global_position.z - center.z)
		# The sprites show last step's END point; the player may have moved by
		# at most a step since then.
		radii_ok = radii_ok and absf(flat.length() - Rules.radius(rank)) <= 0.15
		angles.append(flat.angle())
	angles.sort()
	var even := true
	for index in range(angles.size()):
		var gap := wrapf(angles[(index + 1) % angles.size()] - angles[index], 0.0, TAU)
		even = even and absf(gap - TAU / float(maxi(1, angles.size()))) < 0.12
	return {"shown": shown, "radii": radii_ok, "even": even}


# ------------------------------------------------------------------ ranks --

func _ranks_scenario(character_index: int, dimensions: Vector2i) -> void:
	var character_id := CHARACTER_IDS[character_index]
	set_window(dimensions)
	check(equip_profile(character_id), "%s: Warden Blades bought and equipped" % character_id)
	var arena: Node = await new_arena(character_index)
	if arena == null or arena.get("passives") == null:
		check(false, "%s: the arena composed" % character_id)
		return
	for offset in [Vector3(1.5, 0.0, 0.4), Vector3(-1.2, 0.0, 1.1), Vector3(0.3, 0.0, -1.6), Vector3(2.4, 0.0, -0.8)]:
		spawn(arena, TANK, offset, 1000.0)
	for rank in range(Rules.MAX_RANK + 1):
		if rank > 0:
			check(bool(arena.player.upgrades.apply(&"warden_blades")), "%s: rank %d chosen" % [character_id, rank])
		await physics(30)
		var geometry := blade_geometry(arena, rank)
		var who := "%s rank %d" % [character_id, rank]
		check(int(geometry.shown) == Rules.blade_count(rank), "%s: %d visible blades" % [who, Rules.blade_count(rank)])
		check(bool(geometry.radii), "%s: every blade sits on the %.1f m orbit" % [who, Rules.radius(rank)])
		check(bool(geometry.even), "%s: blades are evenly spaced" % who)
		check((arena.passives as Node).owned_visuals().size() <= 3 + 6 + 1, "%s: pooled visuals only" % who)
		await capture("blades-%s-rank%d-%dx%d" % [character_id, rank, dimensions.x, dimensions.y])
	# Rank III: wait for a pulse and capture its ring at the true radius.
	var warden: RefCounted = arena.passives.warden
	var pulsed := false
	for step in range(60 * 12):
		await physics_frame
		if int(warden.pulses) > 0 and bool((arena.passives.warden_view as Node).ring.visible):
			pulsed = true
			break
	check(pulsed, "%s: the rank III warding pulse appears" % character_id)
	if pulsed:
		var view: Node = arena.passives.warden_view
		check(is_equal_approx(float(view.ring_radius), Rules.RANK_ONE_RADIUS), "%s: the ring uses the true %.1f m pulse radius" % [character_id, Rules.RANK_ONE_RADIUS])
		await capture("pulse-%s-%dx%d" % [character_id, dimensions.x, dimensions.y])
	check(int(warden.hits_confirmed) > 0 and int((arena.passives.warden_view as Node).flashes_shown) > 0,
		"%s: cuts happened and showed their pooled sparks" % character_id)


# -------------------------------------------------------------- lifecycle --

func _lifecycle_scenario() -> void:
	set_window(SIZES[0])
	check(equip_profile(&"desert_reaper"), "Reaper equipped")
	var arena: Node = await new_arena(1)
	arena.player.upgrades.apply(&"warden_blades")
	var rng := RandomNumberGenerator.new()
	rng.seed = 909
	for index in range(120):
		var angle := rng.randf() * TAU
		var distance := lerpf(0.8, 6.0, sqrt(rng.randf()))
		spawn(arena, WALKER if index % 2 == 0 else TANK, Vector3(cos(angle), 0.0, sin(angle)) * distance, 1.0e4)
	await physics(60)
	check(int((arena.passives.warden_view as Node).shown_blades) == 2, "a crowd: the two blades stay visible")
	check(int(arena.passives.warden.max_hits_in_step) <= Rules.HIT_BUDGET, "a crowd: the hit budget holds")
	await capture("crowd-reaper-rank1")
	arena.travel.debug_enabled = true
	var cancels_before := int(arena.passives.travel_cancels)
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	# Observe the REAL travel frame by frame (its speed is never changed here):
	# every frame spent in AREA_TRAVEL must show no blade; the run then returns
	# to PLAYING on its own.
	var travel_frames := 0
	var shown_during_travel := 0
	var returned := false
	for index in range(240):
		if int(arena.flow.state) == RunFlow.State.AREA_TRAVEL:
			travel_frames += 1
			if not (arena.passives as Node).owned_visuals().is_empty():
				shown_during_travel += 1
		elif travel_frames > 0 and arena.flow.is_playing():
			returned = true
			break
		await process_frame
	check(travel_frames > 0 and shown_during_travel == 0 and int(arena.passives.travel_cancels) == cancels_before + 1,
		"the blades are hidden during the whole AREA_TRAVEL (%d frames, %d with blades)" % [travel_frames, shown_during_travel])
	check(returned and not paused, "the travel resolves back to PLAYING (tree unpaused by the run itself)")
	await physics(20)
	check(int((arena.passives.warden_view as Node).shown_blades) == 2, "the same blades return in the new area")
	await capture("after-travel-reaper")
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	fresh.director.spawning_enabled = false
	fresh.run_state.immunity_remaining = 1.0e6
	await physics(20)
	check(fresh != arena and int((fresh.passives.warden_view as Node).shown_blades) == 2
		and int((fresh.passives as Node).passive_rank(Rules.ID)) == 0, "Restart: one fresh base-form pair of blades")
	await capture("after-restart-reaper")
