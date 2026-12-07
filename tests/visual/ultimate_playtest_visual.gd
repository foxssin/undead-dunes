extends SceneTree

# ---------------------------------------------------------------------------
# ULTIMATE PLAYTEST VISUAL: deterministic captures of the 2026-12-07 rework
# over the REAL arena, nodes, gameplay camera and render pipeline. Every
# moment is produced by real triggers/activations and frozen with the paused
# tree only for the capture (the capture never advances gameplay). All
# assertions also run headless; PNGs are written only with a rendering
# device (non-headless run).
#
#   crossfire-near / -mid / -far   ONE trigger's lattice at ~0.1 / 0.3 / 0.55 s
#                                  (the carrier advances, the wall widens)
#   crossfire-crowd                the lattice inside a dense 120-enemy crowd
#   dragon-shells                  flame-shelled pellets in flight
#   dragon-burns                   body flames on living primary/secondary
#                                  burning targets
#   dragon-death-burst             the death-burst ring + flame links
#   titan-normal / titan-scaled    the SAME camera, the normal swing and the
#                                  x2.5 swing; the real blade tip distance is
#                                  measured from the mesh and compared with the
#                                  real hit reach (printed, ratio asserted)
#   sun-lance-1s / sun-lance-4_8s  the beam early and right before its end
#
# Prints "SECTION <name>", "CAPTURE <name>", "info:" measurement lines and
# "ULTIMATE PLAYTEST VISUAL captures=N checks=N failures=M sections=4/4";
# exits 1 on failure.
#   <godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/ultimate_playtest_visual.gd [-- --out=<folder>]
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const Mastery := preload("res://scripts/ultimates/mastery_rules.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const OUTPUT := "ultimate_playtest_visual"
const SECTION_MINIMUMS := {"crossfire": 12, "dragon": 10, "titan": 6, "sun_lance": 5}

var checks := 0
var failures := 0
var captures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var section := ""
var section_counts := {}
var sections_complete := 0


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


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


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
	set_window(Vector2i(1280, 720))
	begin_section("crossfire")
	await _crossfire()
	end_section()
	begin_section("dragon")
	await _dragon()
	end_section()
	begin_section("titan")
	await _titan()
	end_section()
	begin_section("sun_lance")
	await _sun_lance()
	end_section()
	gi._on_keyboard_mouse_activity()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_ultimates = saved_ultimates
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("ULTIMATE PLAYTEST VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		sections_complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------------ helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func set_window(size: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(size)
	root.size = size


func capture(file_name: String) -> void:
	# The tree is paused by the caller: rendering continues, gameplay does not.
	await frames(4)
	print("CAPTURE ", file_name)
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(Paths.output_file(OUTPUT, file_name + ".png"))
	captures += 1


func _arena(character_index: int, ultimate_id: StringName) -> Node:
	gp.end_debug_lease()
	gp.begin_debug_lease()
	if ultimate_id != &"":
		var profile: ProfileData = gp.get_profile()
		var character_id := Catalog.character_of(ultimate_id)
		if Catalog.unlock_rule(ultimate_id) == Catalog.UNLOCK_BOSS:
			profile.add_to_set(&"boss_victory_characters", character_id)
		else:
			profile.add_counter(Mastery.counter_key(character_id), Mastery.threshold(Catalog.SECOND_UNLOCK_LEVEL))
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.set_ultimate(character_index, ultimate_id)
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 8484)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	gi._on_pad_activity(4)
	arena.player.stick_aim_direction = Vector3.RIGHT
	await physics(2)
	return arena


func _spawn(arena: Node, path: String, offset: Vector3, health: float = 300.0) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health, "xp_reward": 0},
		hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func _activate(arena: Node) -> bool:
	var controller: Node = arena.ultimates
	controller.charge.add_active_time(Catalog.CHARGE_SECONDS)
	await physics_frame
	Input.action_press(&"ultimate")
	await physics_frame
	Input.action_release(&"ultimate")
	await physics(2)
	return int(controller.activations) >= 1 and bool(controller.is_busy())


func _fire(arena: Node) -> void:
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(Vector3.RIGHT)


func _on_screen(camera: Camera3D, point: Vector3) -> bool:
	if camera.is_position_behind(point):
		return false
	return Rect2(Vector2.ZERO, root.get_visible_rect().size).has_point(camera.unproject_position(point))


func _count_on_screen(camera: Camera3D, points: Array) -> int:
	var count := 0
	for point: Vector3 in points:
		if _on_screen(camera, point):
			count += 1
	return count


# ---------------------------------------------------------------- crossfire --

func _crossfire() -> void:
	var arena: Node = await _arena(2, &"crossfire")
	var camera: Camera3D = arena.camera
	check(await _activate(arena), "Crossfire activated by the real action")
	var cross: RefCounted = (arena.ultimates as Node).effect
	_fire(arena)
	var previous_x := -1.0e9
	for moment: Array in [["near", 0.1], ["mid", 0.2], ["far", 0.25]]:
		await physics(steps(float(moment[1])))
		paused = true
		var records: Array = cross.call("record_positions", -1)
		var carriers: Array = cross.call("record_positions", 0)
		var batch: MeshInstance3D = cross.call("batch_node")
		var on_screen := _count_on_screen(camera, records)
		var carrier_x := -1.0e9
		for point: Vector3 in carriers:
			carrier_x = maxf(carrier_x, point.x)
		print("info: crossfire-%s records=%d on_screen=%d carrier_x=%.2f" % [String(moment[0]), records.size(), on_screen, carrier_x])
		check(batch != null and batch.visible and batch.mesh != null, "crossfire-%s: the batched lattice draws" % String(moment[0]))
		check(on_screen > 0, "crossfire-%s: lattice records project inside the camera view (%d)" % [String(moment[0]), on_screen])
		check(carrier_x > previous_x, "crossfire-%s: the carrier advanced" % String(moment[0]))
		previous_x = carrier_x
		await capture("crossfire-%s" % String(moment[0]))
		paused = false
	# A dense crowd (120 tough enemies) in front of the player.
	var crowd: Node = await _arena(2, &"crossfire")
	for gx in range(10):
		for gz in range(12):
			_spawn(crowd, WALKER if (gx + gz) % 3 != 0 else TANK, Vector3(3.0 + float(gx) * 1.1, 0.0, -6.0 + float(gz) * 1.1))
	await physics(3)
	check(await _activate(crowd), "crowd Crossfire activated")
	var crowd_cross: RefCounted = (crowd.ultimates as Node).effect
	_fire(crowd)
	await physics(steps(0.3))
	paused = true
	var crowd_records: Array = crowd_cross.call("record_positions", -1)
	check(crowd_records.size() > 1 and _count_on_screen(crowd.camera as Camera3D, crowd_records) > 0,
		"crossfire-crowd: live lattice inside the crowd on screen (%d records)" % crowd_records.size())
	check(int(crowd_cross.get("lattice_hits")) > 0, "crossfire-crowd: the lattice really struck the crowd (%d)" % int(crowd_cross.get("lattice_hits")))
	await capture("crossfire-crowd")
	paused = false
	# Real consecutive physics states for an exported motion preview.
	for index in range(12):
		await physics(3)
		paused = true
		await capture("crossfire-motion-%02d" % index)
		paused = false


# ------------------------------------------------------------------- dragon --

func _dragon() -> void:
	var arena: Node = await _arena(2, &"dragon_breath")
	var camera: Camera3D = arena.camera
	for z: float in [-0.9, 0.0, 0.9]:
		for x: float in [2.6, 3.4]:
			_spawn(arena, TANK, Vector3(x, 0.0, z))
	for z: float in [-1.8, 1.8]:
		_spawn(arena, WALKER, Vector3(3.0, 0.0, z), 50.0)
	await physics(3)
	check(await _activate(arena), "Dragon Breath activated")
	var dragon: RefCounted = (arena.ultimates as Node).effect
	# Use an empty lane for the ammunition close-up: at the muzzle the
	# player's own body hides the shells; the dense right lane consumes them.
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(Vector3.LEFT)
	await physics(2)
	paused = true
	var shells := 0
	for bullet: Node in (arena.bullets as Node).get_children():
		var shell := bullet.get_node_or_null(^"FlameShell") as Node3D
		if shell != null and shell.is_visible_in_tree() and _on_screen(camera, shell.global_position):
			shells += 1
	check(shells >= 3, "dragon-shells: flame-shelled pellets on screen (%d)" % shells)
	check(bool(arena.player.ultimate_incendiary), "the firing window owns the incendiary shot style")
	await capture("dragon-shells")
	paused = false
	_fire(arena)
	await physics(steps(0.5))
	paused = true
	var flames: Array = dragon.call("flame_visuals")
	var visible_flames := 0
	var tallest := 0.0
	for flame: Variant in flames:
		var node := flame as Node3D
		if node != null and node.is_visible_in_tree() and _on_screen(camera, node.global_position):
			visible_flames += 1
			tallest = maxf(tallest, node.scale.y)
	print("info: dragon-burns burns=%d flames_on_screen=%d tallest=%.2f m" % [int(dragon.call("burn_count")), visible_flames, tallest])
	check(visible_flames >= 2, "dragon-burns: body flames on living burning targets on screen (%d)" % visible_flames)
	check(tallest >= 1.0, "dragon-burns: the flames are body-sized, not tiny markers (%.2f m)" % tallest)
	check(int(dragon.get("primary_ignitions")) > 0, "real pellet collisions ignited primary targets")
	check(int(dragon.get("spread_applied")) > 0, "immediate spread reached secondary targets")
	await capture("dragon-burns")
	paused = false
	# A burning primary dies next to fresh targets: the death burst.
	var primary := _spawn(arena, TANK, Vector3(-4.0, 0.0, 0.0))
	var fresh: Array[Node3D] = [_spawn(arena, TANK, Vector3(-6.0, 0.0, 0.0)), _spawn(arena, TANK, Vector3(-5.0, 0.0, 1.8)),
		_spawn(arena, TANK, Vector3(-5.0, 0.0, -1.8))]
	await physics(2)
	dragon.call("apply_burn", primary, float(dragon.get("primary_tick")), false, (arena.ultimates as Node).context)
	primary.call("take_attributed_hit", 99999.0, DamageSource.PROJECTILE)
	await physics(2)
	paused = true
	var bursts: Array = dragon.call("owned_visuals")
	var rings := 0
	for node: Variant in bursts:
		var visual := node as Node3D
		if visual != null and String(visual.get_meta(&"ultimate_effect", &"")) == "dragon_burst" and _on_screen(camera, visual.global_position):
			rings += 1
	var reached := 0
	for enemy in fresh:
		if not (dragon.call("burn_of", enemy) as Dictionary).is_empty():
			reached += 1
	print("info: dragon-death-burst rings=%d reached=%d" % [rings, reached])
	check(rings >= 1, "dragon-death-burst: the burst ring is on screen")
	check(reached == 3, "dragon-death-burst: the burst ignited the three fresh targets (%d)" % reached)
	await capture("dragon-death-burst")
	paused = false
	check(int(dragon.get("deaths_queued")) >= 1, "a real accepted death burst")


# -------------------------------------------------------------------- titan --

func _blade_tip(arena: Node) -> float:
	# The farthest REAL blade vertex from the hands (flat distance), from the
	# mesh and its live global transform (the x2.5 scale included).
	var player: Node3D = arena.player
	var pivot: Node3D = player.get("weapon_pivot")
	var blade := pivot.find_child("Blade", true, false) as MeshInstance3D
	if blade == null or blade.mesh == null:
		return 0.0
	var far := 0.0
	for vertex: Vector3 in blade.mesh.get_faces():
		var world := blade.global_transform * vertex
		far = maxf(far, Vector2(world.x - pivot.global_position.x, world.z - pivot.global_position.z).length())
	return far


func _titan() -> void:
	var arena: Node = await _arena(1, &"titan_scythe")
	var camera: Camera3D = arena.camera
	var stats: WeaponStats = arena.player.get_stats()
	for x: float in [2.0, stats.melee_reach * 2.2]:
		_spawn(arena, TANK, Vector3(x, 0.0, 0.0))
	await physics(3)
	var normal_tip := _blade_tip(arena)
	check(_on_screen(camera, arena.player.global_position + Vector3(normal_tip, 0.0, 0.0)), "normal blade tip is on screen for comparison")
	_fire(arena)
	await physics(2)
	paused = true
	await capture("titan-normal")
	paused = false
	await physics(steps(0.8))
	check(await _activate(arena), "Titan Scythe activated")
	var scaled_tip := _blade_tip(arena)
	_fire(arena)
	await physics(2)
	paused = true
	var slash_reach := 0.0
	for child in (arena.effects as Node).get_children():
		if child.get("titan_drawn") == true:
			slash_reach = maxf(slash_reach, float(child.get("reach_drawn")))
	var tip_point: Vector3 = (arena.player as Node3D).global_position + Vector3(scaled_tip, 0.0, 0.0)
	print("info: titan blade_tip normal=%.2f m scaled=%.2f m ratio=%.3f hit_reach normal=%.2f m titan=%.2f m slash_drawn=%.2f m" % [
		normal_tip, scaled_tip, scaled_tip / maxf(normal_tip, 0.001), stats.melee_reach, stats.melee_reach * 2.5, slash_reach])
	check(normal_tip > 0.5, "the normal blade was measured from its mesh (%.2f m)" % normal_tip)
	check(absf(scaled_tip / maxf(normal_tip, 0.001) - 2.5) < 0.05, "the visible blade reaches x2.5 farther (%.2f -> %.2f m)" % [normal_tip, scaled_tip])
	check(absf(slash_reach - stats.melee_reach * 2.5) < 0.05, "the drawn slash sector is the real x2.5 hit reach (%.2f m)" % slash_reach)
	check(_on_screen(camera, tip_point), "the enlarged blade tip lies inside the camera view")
	await capture("titan-scaled")
	paused = false


# ---------------------------------------------------------------- sun lance --

func _sun_lance() -> void:
	var arena: Node = await _arena(0, &"sun_lance")
	var camera: Camera3D = arena.camera
	_spawn(arena, TANK, Vector3(6.0, 0.0, 0.0), 500.0)
	await physics(3)
	check(await _activate(arena), "Sun Lance activated")
	var controller: Node = arena.ultimates
	for moment: Array in [["1s", 1.0], ["4_8s", 3.8]]:
		await physics(steps(float(moment[1])))
		paused = true
		var nodes: Array = controller.owned_visuals()
		var beam: Node3D = null
		if not nodes.is_empty():
			beam = nodes[0] as Node3D
		check(beam != null and beam.visible and _on_screen(camera, beam.global_position),
			"sun-lance-%s: the beam is drawn on screen" % String(moment[0]))
		await capture("sun-lance-%s" % String(moment[0]))
		paused = false
	check(controller.is_busy(), "the lance still burns at ~4.8 s")
	check(float(controller.effect.remaining) > 0.0 and float(controller.effect.remaining) < 0.3,
		"late capture is inside the final 0.3 seconds of the five-second beam")
