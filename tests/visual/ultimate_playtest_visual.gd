extends SceneTree

# ---------------------------------------------------------------------------
# ULTIMATE PLAYTEST VISUAL: deterministic captures of the playtest-tuned
# Ultimates over the REAL arena, nodes, gameplay camera and render pipeline. Every
# moment is produced by real triggers/activations and frozen with the paused
# tree only for the capture (the capture never advances gameplay). All
# assertions also run headless; PNGs are written only with a rendering
# device (non-headless run).
#
# CHANGED CONTRACTS (Ultimate pixel-art pass, user-authorised; the pixel acceptance suite is
# tests/visual/ultimate_pixel_visual.gd, this suite keeps its quick stills):
#   crossfire  the travelling carrier / branch lattice no longer exists. The
#              three stills show ONE trigger's instant tracers at their three
#              stepped colour frames (was: carrier near / mid / far), the crowd
#              still shows a real volley striking 120 enemies
#   dragon     the body flames are batched atlas quads read from
#              flame_records() (was: one mesh node per burn, its scale), the
#              death burst is a BURST flipbook of the batched view (was: a
#              ring node). The flame-shell pellets are unchanged
#   titan      the giant blade is the attached spectral crescent (the plain
#              steel blade is hidden while it is attached) and a Titan swing
#              draws an OPEN cut arc on the real x2.5 reach (was: the blade
#              mesh scaled x2.5 and a filled MeleeSlash sector)
#   sun_lance  live lance quads of the real shots (was: one beam node)
#
#   crossfire-near / -mid / -far   ONE trigger's tracers at colour frame 0 / 1 / 2
#   crossfire-crowd                a volley inside a dense 120-enemy crowd
#   dragon-shells                  flame-shelled pellets in flight
#   dragon-burns                   body flames on living primary/secondary
#                                  burning targets
#   dragon-death-burst             the death burst + ember links
#   titan-normal / titan-scaled    the SAME camera, the normal swing and the
#                                  Titan swing; the real blade tip distance is
#                                  measured from the meshes (printed, ratio
#                                  asserted) and the cut arc from its records
#   sun-lance-1s / sun-lance-4_8s  the barrage early and right before its end
#
# Prints "SECTION <name>", "CAPTURE <name>", "info:" measurement lines and
# "ULTIMATE PLAYTEST VISUAL captures=N checks=N failures=M sections=4/4";
# exits 1 on failure.
#   <godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/ultimate_playtest_visual.gd [-- --out=<folder>]
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const PixelArt := preload("res://scripts/presentation/ultimate_pixel_art.gd")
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
			# CHANGED CONTRACT (skill trees): an explicit recorded grant fixture
			# (the boss bridge is retired).
			profile.grant_unlock(Catalog.unlock_id(ultimate_id))
		else:
			profile.grant_unlock(Catalog.unlock_id(Catalog.for_character(character_id)[1]))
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


func _fx(arena: Node) -> Node:
	# The run's ONE UltimatePixelFx (refreshed so a paused read is current).
	var fx: Node = (arena.ultimates as Node).pixel_fx
	fx.call("refresh")
	return fx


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


func _transient_points(fx: Node, kind: int) -> Array:
	var points: Array = []
	for record: Dictionary in fx.call("transients"):
		if int(record["kind"]) == kind:
			points.append(record["point"])
	return points


# ---------------------------------------------------------------- crossfire --

func _crossfire() -> void:
	var arena: Node = await _arena(2, &"crossfire")
	var camera: Camera3D = arena.camera
	check(await _activate(arena), "Crossfire activated by the real action")
	_fire(arena)
	var previous_frame := -1
	# ONE trigger's tracers at their three stepped colour frames (0.25 s life).
	for moment: Array in [["near", 0], ["mid", 6], ["far", 6]]:
		await physics(int(moment[1]))
		paused = true
		var fx := _fx(arena)
		var tracers := _transient_points(fx, PixelArt.Kind.TRACER)
		var frame := -1
		# The Crossfire impact cluster lines are revealed in stepped waves (delay
		# (index % 3) / 96 s, UltimatePixelFx.spawn_cross_cluster): at "near" no
		# physics step has run since the trigger, so the later waves still WAIT
		# (negative age, frame -1) and are correctly not drawn yet. The old
		# check compared the drawn count with ALL 11 tracers including those.
		# Now: the drawn count equals EXACTLY the revealed one-shot items (no
		# live layer in Crossfire), and every waiting line has appeared by "mid".
		var revealed := 0
		var waiting := 0
		var shown := 0
		for record: Dictionary in fx.call("transients"):
			shown += 1 if int(record["frame"]) >= 0 else 0
			if int(record["kind"]) == PixelArt.Kind.TRACER:
				frame = maxi(frame, int(record["frame"]))
				revealed += 1 if int(record["frame"]) >= 0 else 0
				waiting += 1 if int(record["frame"]) < 0 and float(record["age"]) < 0.0 else 0
		var on_screen := _count_on_screen(camera, tracers)
		print("info: crossfire-%s tracers=%d revealed=%d waiting=%d on_screen=%d colour_frame=%d drawn=%d shown=%d live=%d" % [String(moment[0]),
			tracers.size(), revealed, waiting, on_screen, frame, int(fx.get("drawn_instances")), shown, int(fx.call("live_count"))])
		check(revealed >= 6 and revealed + waiting == tracers.size() and (fx.call("view_node") as Node3D).visible
			and int(fx.call("live_count")) == 0 and int(fx.get("drawn_instances")) == shown
			and (String(moment[0]) == "near" or waiting == 0),
			"crossfire-%s: the batched view draws every revealed tracer (%d drawn of %d revealed items; %d lines still waiting for their stepped reveal)"
			% [String(moment[0]), int(fx.get("drawn_instances")), shown, waiting])
		check(on_screen > 0, "crossfire-%s: tracer lines project inside the camera view (%d)" % [String(moment[0]), on_screen])
		check(frame > previous_frame, "crossfire-%s: the tracers stepped to a later colour frame (%d)" % [String(moment[0]), frame])
		previous_frame = frame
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
	paused = true
	var crowd_fx := _fx(crowd)
	check(int(crowd_fx.call("transient_count", PixelArt.Kind.TRACER)) > 1
		and _count_on_screen(crowd.camera as Camera3D, _transient_points(crowd_fx, PixelArt.Kind.TRACER)) > 0,
		"crossfire-crowd: live tracers inside the crowd on screen (%d)" % int(crowd_fx.call("transient_count", PixelArt.Kind.TRACER)))
	check(int(crowd_cross.get("cross_hits")) > 0 and int(crowd_cross.get("pellet_hits")) > 0,
		"crossfire-crowd: pellets AND crossing layers really struck the crowd (%d / %d)" % [int(crowd_cross.get("pellet_hits")),
		int(crowd_cross.get("cross_hits"))])
	await capture("crossfire-crowd")
	paused = false
	# Real consecutive physics states for an exported motion preview (a new
	# trigger every fourth still).
	for index in range(12):
		if index % 4 == 0:
			_fire(crowd)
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
	# Dragon Breath pellets: the incendiary pellets are drawn by the Ultimate's
	# pixel renderer as slim projectiles; the round sphere / shell is hidden.
	var shells := 0
	var old_spheres := 0
	var drawn_shots: Array = (arena.ultimates as Node).pixel_fx.call("dragon_shot_records")
	for record: Dictionary in drawn_shots:
		if _on_screen(camera, record["point"]):
			shells += 1
	for bullet: Node in (arena.bullets as Node).get_children():
		var shell := bullet.get_node_or_null(^"FlameShell") as Node3D
		var core := bullet.get_node_or_null(^"MeshInstance3D") as Node3D
		if (shell != null and shell.is_visible_in_tree()) or (core != null and core.is_visible_in_tree() and bool(bullet.get("incendiary"))):
			old_spheres += 1
	check(shells >= 3 and old_spheres == 0, "dragon-shells: slim pixel incendiary projectiles on screen (%d); no old round sphere / shell drawn (%d)"
		% [shells, old_spheres])
	check(bool(arena.player.ultimate_incendiary), "the firing window owns the incendiary shot style")
	await capture("dragon-shells")
	paused = false
	_fire(arena)
	await physics(steps(0.5))
	paused = true
	var fx := _fx(arena)
	var flames: Array = dragon.call("flame_records")
	var flame_points: Array = []
	for record: Dictionary in flames:
		flame_points.append(record["point"])
	var visible_flames := _count_on_screen(camera, flame_points)
	var flame_cell: Rect2i = PixelArt.cell(PixelArt.Kind.FLAME, PixelArt.FLAME_PRIMARY, 0)[0]
	var flame_height := float(flame_cell.size.y) * PixelArt.PIXEL_SIZE
	print("info: dragon-burns burns=%d flames_on_screen=%d flame_quad=%.2f m drawn_flames=%d" % [int(dragon.call("burn_count")),
		visible_flames, flame_height, int(fx.call("live_count", PixelArt.Kind.FLAME))])
	check(visible_flames >= 2 and int(fx.call("live_count", PixelArt.Kind.FLAME)) == flames.size(),
		"dragon-burns: one drawn body flame per living burning target, on screen (%d)" % visible_flames)
	# Engulfing body fire: the compact core flame is kept; the engulfing BLAZE tongues
	# around the whole body are proven by tests/visual/g_revision1_visual.gd.
	check(flame_height >= 0.5 and flame_height <= 1.0, "dragon-burns: the core body flame cell stays compact (%.2f m quad)" % flame_height)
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
	primary.call("take_attributed_hit", float(primary.get("health")) + 1.0, DamageSource.PROJECTILE)
	await physics(2)
	paused = true
	var burst_fx := _fx(arena)
	var bursts := _count_on_screen(camera, _transient_points(burst_fx, PixelArt.Kind.BURST))
	var reached := 0
	for enemy in fresh:
		if not (dragon.call("burn_of", enemy) as Dictionary).is_empty():
			reached += 1
	print("info: dragon-death-burst bursts=%d embers=%d reached=%d" % [bursts, int(burst_fx.call("transient_count", PixelArt.Kind.EMBER)), reached])
	check(bursts >= 1 and int(burst_fx.call("transient_count", PixelArt.Kind.EMBER)) >= 12,
		"dragon-death-burst: the burst and its radius / link embers are on screen")
	check(reached == 3, "dragon-death-burst: the burst ignited the three fresh targets (%d)" % reached)
	await capture("dragon-death-burst")
	paused = false
	check(int(dragon.get("deaths_queued")) >= 1, "a real accepted death burst")


# -------------------------------------------------------------------- titan --

func _blade_tip(arena: Node, node_name: String) -> float:
	# The farthest REAL vertex of one weapon part from the hands (flat distance),
	# from its mesh and live global transform.
	var player: Node3D = arena.player
	var pivot: Node3D = player.get("weapon_pivot")
	var blade := pivot.find_child(node_name, true, false) as MeshInstance3D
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
	var normal_tip := _blade_tip(arena, "Blade")
	check(_on_screen(camera, arena.player.global_position + Vector3(normal_tip, 0.0, 0.0)), "normal blade tip is on screen for comparison")
	_fire(arena)
	await physics(2)
	paused = true
	await capture("titan-normal")
	paused = false
	await physics(steps(0.8))
	check(await _activate(arena), "Titan Scythe activated")
	var plain := (arena.player.get("weapon_pivot") as Node3D).find_child("Blade", true, false) as Node3D
	var crescent := (arena.player.get("weapon_pivot") as Node3D).find_child("TitanCrescent", true, false) as Node3D
	var scaled_tip := _blade_tip(arena, "TitanCrescent")
	_fire(arena)
	await physics(2)
	paused = true
	var fx := _fx(arena)
	var filled_sectors := 0
	for child in (arena.effects as Node).get_children():
		if child.get("titan_drawn") == true:
			filled_sectors += 1
	var arc_radius := 0.0
	var arc_points := _transient_points(fx, PixelArt.Kind.ARC)
	for point: Vector3 in arc_points:
		arc_radius = maxf(arc_radius, Vector2(point.x - arena.player.global_position.x, point.z - arena.player.global_position.z).length())
	var tip_point: Vector3 = (arena.player as Node3D).global_position + Vector3(minf(scaled_tip, 12.0), 0.0, 0.0)
	print("info: titan blade_tip normal=%.2f m crescent=%.2f m ratio=%.3f hit_reach normal=%.2f m titan=%.2f m cut_arc=%.2f m (%d dashes)" % [
		normal_tip, scaled_tip, scaled_tip / maxf(normal_tip, 0.001), stats.melee_reach, stats.melee_reach * 2.5, arc_radius, arc_points.size()])
	check(normal_tip > 0.5, "the normal blade was measured from its mesh (%.2f m)" % normal_tip)
	check(crescent != null and crescent.is_visible_in_tree() and plain != null and not plain.visible,
		"the giant crescent is attached to the real scythe head; the plain blade is hidden meanwhile")
	check(scaled_tip >= 2.0 * normal_tip, "the visible blade is giant: it reaches at least twice as far (%.2f -> %.2f m)" % [normal_tip, scaled_tip])
	check(arc_points.size() >= 6 and absf(arc_radius - (stats.melee_reach * 2.5 - 0.15)) < 0.05 and filled_sectors == 0,
		"the open cut arc lies on the real x2.5 hit reach (%.2f m); no filled floor sector was drawn" % arc_radius)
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
	var lance: RefCounted = controller.effect
	for moment: Array in [["1s", 1.0], ["4_8s", 3.8]]:
		await physics(steps(float(moment[1])))
		paused = true
		var fx := _fx(arena)
		var heads: Array = []
		for record: Dictionary in lance.call("shot_records"):
			heads.append(record["head"])
		print("info: sun-lance-%s live_shots=%d on_screen=%d drawn_lances=%d" % [String(moment[0]), heads.size(),
			_count_on_screen(camera, heads), int(fx.call("live_count", PixelArt.Kind.LANCE))])
		check(heads.size() >= 5 and _count_on_screen(camera, heads) >= 3,
			"sun-lance-%s: live lances fly on screen (%d)" % [String(moment[0]), heads.size()])
		check(int(fx.call("live_count", PixelArt.Kind.LANCE)) == heads.size() and (fx.call("view_node") as Node3D).visible,
			"sun-lance-%s: EVERY live shot is drawn as its own lance" % String(moment[0]))
		await capture("sun-lance-%s" % String(moment[0]))
		paused = false
	check(controller.is_busy(), "the barrage still runs at ~4.8 s")
	check(float(controller.effect.remaining) > 0.0 and float(controller.effect.remaining) < 0.3,
		"late capture is inside the final 0.3 seconds of the five-second barrage")
