extends SceneTree

# ---------------------------------------------------------------------------
# SENTINEL REVOLVERS VISUAL (docs/ARCHITECTURE.md "Passives"): REAL rendered
# captures of the equipped Sentinel Revolvers in the shipped arena for all
# three characters: the base form and run ranks I-III (a shot in flight, the
# rank III double shot), the combination with Warden Blades (Shared Passive
# Slots II), a wall scene, the return after area travel and the arena after
# Restart. The geometry checks also run headless: what is seen is what
# shoots (two revolver sprites floating 1.3 m left / right of the player at
# shoulder height, drawn at the fire pivots, each pointing along its last
# shot on screen; tracer sprites exactly at the live shot positions), pooled
# visuals only. Run it once per renderer:
#
#   <godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus \
#       --script res://tests/visual/sentinel_revolvers_visual.gd -- --out=<folder>/forward
#   <godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility \
#       --script res://tests/visual/sentinel_revolvers_visual.gd -- --out=<folder>/compat
#
# Summary: "SENTINEL REVOLVERS VISUAL captures=N checks=N failures=0 sections=3/3".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Rules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const WardenRules := preload("res://scripts/passives/warden_blades_rules.gd")
const SentinelView := preload("res://scripts/passives/sentinel_revolvers_view.gd")
const WardenView := preload("res://scripts/passives/warden_blades_view.gd")
const Formation := preload("res://scripts/passives/passive_formation.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const TANK := "res://data/enemies/tank.tres"
const WALKER := "res://data/enemies/walker.tres"
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480)]
const SECTION_MINIMUMS := {"ranks": 60, "combo": 10, "lifecycle": 8}
const CARD := &"sentinel_revolvers"
const POOL := 26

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
	begin_section("combo")
	await _combo_scenario()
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
	print("SENTINEL REVOLVERS VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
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
	root.get_texture().get_image().save_png(Paths.output_file("sentinel_revolvers", "%s-%s.png" % [file_name, renderer]))
	captures += 1


func set_window(dimensions: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(dimensions)
	root.size = dimensions


func equip_profile(character_id: StringName, with_warden: bool = false) -> bool:
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	for owner_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(owner_id, 20 * 1800)
	var ok := bool(gp.purchase_skill_node(&"gunslinger", &"gunslinger.walk_speed").ok) \
		and bool(gp.purchase_skill_node(&"gunslinger", &"gunslinger.passive.sentinel_revolvers").ok)
	if with_warden:
		ok = ok and bool(gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.walk_speed").ok) \
			and bool(gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.passive.warden_blades").ok) \
			and bool(gp.purchase_shared_node(&"scattergunner", &"shared.passive_slots").ok) \
			and bool(gp.equip_passive(character_id, 0, WardenRules.ID).ok) and bool(gp.equip_passive(character_id, 1, Rules.ID).ok)
	else:
		ok = ok and bool(gp.equip_passive(character_id, 0, Rules.ID).ok)
	return ok


func new_arena(character_index: int) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.set_ultimate(character_index, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("area_seed", 77)
	for property in ["spawn_seed", "upgrade_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 8181)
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


func clear_direction(arena: Node, distance: float, skip: Array[Vector3] = []) -> Vector3:
	var hero: Node3D = arena.player
	var space := hero.get_world_3d().direct_space_state
	var origin := hero.global_position + Vector3.UP * 0.9
	for index in range(16):
		var angle := TAU * float(index) / 16.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var taken := false
		for other in skip:
			taken = taken or direction.dot(other) > 0.8
		if taken:
			continue
		var side := Vector3(-direction.z, 0.0, direction.x) * 1.3
		var clear := true
		for start: Vector3 in [origin, origin + side, origin - side]:
			clear = clear and space.intersect_ray(PhysicsRayQueryParameters3D.create(start, origin + direction * (distance + 1.0), 1)).is_empty()
		if clear:
			return direction
	return Vector3.RIGHT


func revolver_geometry(arena: Node) -> Dictionary:
	# CHANGED CONTRACT (passive formation): the visible revolver sprites
	# against the rules: 1.3 m left / right of the player along the camera's
	# screen axis at shoulder height ("radii"), on opposite sides ("opposite"),
	# and drawn at the effect's fire pivots (less the recoil, which is at most
	# Rules.RECOIL_DISTANCE along the barrel) ("same").
	var view: Node = arena.passives.sentinel_view
	var effect: RefCounted = arena.passives.sentinel
	var center: Vector3 = (arena.player as Node3D).global_position
	var side: Vector3 = Formation.side_axis(effect.call("view_basis"))
	var shown: Array[Vector3] = []
	for sprite: Sprite3D in view.revolvers:
		if sprite.visible:
			shown.append(sprite.global_position)
	var radii := not shown.is_empty()
	for point in shown:
		var lateral := absf((point - center).dot(side))
		radii = radii and absf(lateral - Rules.SIDE_OFFSET) <= Rules.RECOIL_DISTANCE + 0.01 \
			and absf(point.y - center.y - Rules.MUZZLE_HEIGHT) <= Rules.HOVER_AMPLITUDE + Rules.RECOIL_DISTANCE + 0.01
	var opposite := shown.size() == 2 and (shown[0] - center).dot(side) < 0.0 and (shown[1] - center).dot(side) > 0.0
	var fire_points: Array = effect.call("revolver_positions")
	var same := shown.size() == fire_points.size()
	for index in range(mini(shown.size(), fire_points.size())):
		same = same and shown[index].distance_to(fire_points[index]) <= Rules.RECOIL_DISTANCE + 0.0001
	return {"shown": shown.size(), "radii": radii, "opposite": opposite, "same": same}


func tracers_match(arena: Node) -> bool:
	# Every live shot has a visible tracer sprite at its exact position.
	var view: Node = arena.passives.sentinel_view
	var effect: RefCounted = arena.passives.sentinel
	var records: Array = effect.call("projectile_records")
	for record: Dictionary in records:
		var sprite: Sprite3D = view.projectiles[int(record.slot)]
		if not sprite.visible or not sprite.global_position.is_equal_approx(record.position):
			return false
	return int(view.call("visible_projectiles")) == records.size()


func aim_readable(arena: Node) -> bool:
	# Right after a shot, the firing revolver's sprite points along it.
	var view: Node = arena.passives.sentinel_view
	var effect: RefCounted = arena.passives.sentinel
	var shots: Array = effect.call("fire_log")
	if shots.is_empty():
		return false
	# CHANGED CONTRACT (passive formation): the camera-facing revolver points
	# along its shot's ON-SCREEN direction.
	var last: Dictionary = shots[shots.size() - 1]
	var sprite: Sprite3D = view.revolvers[int(last.revolver)]
	var basis: Basis = effect.call("view_basis")
	var axis := Formation.screen_offset(sprite.global_basis.x, basis).normalized()
	var aim := Formation.screen_offset(last.direction, basis).normalized()
	return axis.dot(aim) > 0.99


func wait_new_shot(arena: Node, seconds: float) -> bool:
	var effect: RefCounted = arena.passives.sentinel
	var before := int(effect.shots_fired)
	for index in range(int(ceilf(seconds * float(Engine.physics_ticks_per_second)))):
		await physics_frame
		if int(effect.shots_fired) > before:
			return true
	return false


# ------------------------------------------------------------------ ranks --

func _ranks_scenario(character_index: int, dimensions: Vector2i) -> void:
	var character_id := CHARACTER_IDS[character_index]
	set_window(dimensions)
	check(equip_profile(character_id), "%s: Sentinel Revolvers bought and equipped" % character_id)
	var arena: Node = await new_arena(character_index)
	if arena == null or arena.get("passives") == null or arena.passives.sentinel == null:
		check(false, "%s: the arena composed with the Sentinel" % character_id)
		return
	var first := clear_direction(arena, 5.0)
	var taken: Array[Vector3] = [first]
	var second := clear_direction(arena, 5.0, taken)
	spawn(arena, TANK, first * 4.0, 1000.0)
	spawn(arena, TANK, second * 3.2, 1000.0)
	for rank in range(Rules.MAX_RANK + 1):
		var who := "%s rank %d" % [character_id, rank]
		if rank > 0:
			check(bool(arena.player.upgrades.apply(CARD)), "%s: chosen" % who)
		check(await wait_new_shot(arena, 1.5), "%s: a shot was fired" % who)
		await physics(3)
		var geometry := revolver_geometry(arena)
		check(int(geometry.shown) == 2, "%s: exactly two visible revolvers" % who)
		check(bool(geometry.radii), "%s: both float 1.3 m beside the player at shoulder height" % who)
		check(bool(geometry.opposite), "%s: one on the screen-left, one on the screen-right" % who)
		check(bool(geometry.same), "%s: the sprites are the fire points" % who)
		check(tracers_match(arena), "%s: every live shot has its tracer at the true position" % who)
		check(aim_readable(arena), "%s: the firing revolver points along its shot" % who)
		check((arena.passives as Node).owned_visuals().size() <= POOL, "%s: pooled visuals only" % who)
		await capture("revolvers-%s-rank%d-%dx%d" % [character_id, rank, dimensions.x, dimensions.y])
	var effect: RefCounted = arena.passives.sentinel
	check(int(effect.distinct_target_ticks) >= 1, "%s: rank III shot both targets in one tick" % character_id)
	check(int((arena.passives.sentinel_view as Node).impacts_shown) > 0 and int((arena.passives.sentinel_view as Node).muzzles_shown) > 0,
		"%s: muzzle flashes and impact sparks were shown from their pools" % character_id)


# ------------------------------------------------------------------ combo --

func _combo_scenario() -> void:
	set_window(SIZES[0])
	check(equip_profile(&"scattergunner", true), "Warden Blades + Sentinel Revolvers equipped (Passive Slots II)")
	var arena: Node = await new_arena(2)
	var controller: Node = arena.passives
	check(controller.warden != null and controller.sentinel != null and controller.get_child_count() == 2, "both composed")
	arena.player.upgrades.apply(&"warden_blades")
	arena.player.upgrades.apply(&"warden_blades")
	arena.player.upgrades.apply(CARD)
	var direction := clear_direction(arena, 5.0)
	spawn(arena, TANK, -direction * WardenRules.RANK_ONE_RADIUS, 1000.0)
	spawn(arena, TANK, direction * 4.0, 1000.0)
	check(await wait_new_shot(arena, 1.5), "a revolver shot beside the blades")
	await physics(3)
	check(int((controller.warden_view as Node).shown_blades) == 3, "rank II Warden: three blades")
	var geometry := revolver_geometry(arena)
	check(int(geometry.shown) == 2 and bool(geometry.radii) and bool(geometry.opposite), "two revolvers at their own side pivots")
	check(tracers_match(arena), "the tracers match the live shots")
	check(controller.owned_visuals().size() <= POOL + 3 + 6 + 1, "pooled visuals of both views only")
	# The formation stays readable: the revolvers sit well inside the blade ring.
	var center: Vector3 = (arena.player as Node3D).global_position
	var apart := true
	for sprite: Sprite3D in (controller.sentinel_view as Node).revolvers:
		apart = apart and WardenRules.RANK_ONE_RADIUS - Vector2(sprite.global_position.x - center.x,
			sprite.global_position.z - center.z).length() > 1.5
	check(apart, "the revolvers (1.3 m beside the player) are clearly inside the blade ring (3.4 m)")
	await capture("combo-warden-sentinel-scattergunner")
	await physics(60)
	check(int((controller.warden as RefCounted).hits_confirmed) > 0 and int((controller.sentinel as RefCounted).hits_confirmed) > 0,
		"both passives hit")
	var teal: Color = WardenView.TEAL
	var azure: Color = SentinelView.AZURE
	check(azure.b > azure.g and teal.g > teal.b and absf(azure.h - teal.h) > 0.08, "the Sentinel's azure is distinct from the teal blades")
	await capture("combo-warden-sentinel-later")


# -------------------------------------------------------------- lifecycle --

func _lifecycle_scenario() -> void:
	set_window(SIZES[1])
	check(equip_profile(&"gunslinger"), "Gunslinger equipped")
	var arena: Node = await new_arena(0)
	var hero: Node3D = arena.player
	var direction := clear_direction(arena, 5.0)
	# A wall scene: a target behind a wall is never shot; the open one is.
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4.0, 1.8, 0.25)
	shape.shape = box
	var mesh := MeshInstance3D.new()
	var cube := BoxMesh.new()
	cube.size = box.size
	mesh.mesh = cube
	wall.add_child(shape)
	wall.add_child(mesh)
	arena.add_child(wall)
	wall.global_position = hero.global_position + direction * 2.0 + Vector3.UP * 0.9
	wall.global_basis = Basis.looking_at(direction, Vector3.UP)
	await physics(2)
	# The open target lies on the far side (more than ~97 degrees from the wall).
	var wall_side: Array[Vector3] = [direction, direction.rotated(Vector3.UP, PI / 3.0), direction.rotated(Vector3.UP, -PI / 3.0)]
	var open_dir := clear_direction(arena, 4.0, wall_side)
	var hidden := spawn(arena, TANK, direction * 3.4, 1000.0)
	var open := spawn(arena, TANK, open_dir * 3.0, 1000.0)
	check(await wait_new_shot(arena, 1.5), "a shot at the open target")
	await physics(steps_for(2.0))
	check(float(hidden.get("max_health")) == float(hidden.get("health")) and float(open.get("health")) < float(open.get("max_health")),
		"the walled target is never hit; the open one is")
	await capture("wall-gunslinger")
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	var travel_frames := 0
	var shown_during := 0
	var returned := false
	for index in range(240):
		if int(arena.flow.state) == RunFlow.State.AREA_TRAVEL:
			travel_frames += 1
			if not (arena.passives as Node).owned_visuals().is_empty():
				shown_during += 1
		elif travel_frames > 0 and arena.flow.is_playing():
			returned = true
			break
		await process_frame
	check(travel_frames > 0 and shown_during == 0, "nothing shows during AREA_TRAVEL (%d frames)" % travel_frames)
	check(returned and not paused, "the travel resolves back to PLAYING")
	await physics(20)
	check(int(revolver_geometry(arena).shown) == 2, "the same two revolvers return in the new area")
	await capture("after-travel-gunslinger")
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	fresh.director.spawning_enabled = false
	fresh.run_state.immunity_remaining = 1.0e6
	await physics(20)
	check(fresh != arena and int(revolver_geometry(fresh).shown) == 2 and int((fresh.passives as Node).passive_rank(Rules.ID)) == 0,
		"Restart: one fresh base-form pair of revolvers")
	await capture("after-restart-gunslinger")


func steps_for(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))
