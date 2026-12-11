extends SceneTree

# ---------------------------------------------------------------------------
# BLOATED RANGED visual fixture (package 4b): captures of the REAL arena,
# camera and render pipeline showing the distance-holding Bloated with its
# EXISTING art (no new art, no new SFX). Worker-written WITHOUT an engine; the
# coordinator executes it in both renderers.
#   approach-*   a Bloated walking in from 7.5 m (belly turned to the player)
#   hold-*       the same body holding at the band's outer edge, facing the
#                player
#   retreat-*    a Bloated that started 2.2 m away, mid-retreat (belly still
#                towards the player while it backs off)
#   warning-*    a holding Bloated's spit warning: landing marker on the
#                player's feet, chevron hint, charge at the belly
#   sight-*      a Bloated whose spit line is blocked by a wall, repositioning
#                (APPROACH) instead of holding behind it
# Per window size (1280x720 and 640x480, WINDOWED, exact PNG size asserted).
# The tree is PAUSED for every still; time advances only through real PLAYING
# iterations (step(n)). Fixture staging (also in the manifest): immune player,
# weapon disarmed, spawning off, screen_check_override = 1, the warning shot
# primed (age / on-screen time pre-filled), the test wall.
#
#   <godot.exe> --path . --audio-driver Dummy --fixed-fps 60 \
#       --script res://tests/visual/bloated_ranged_visual.gd [-- --out=<absolute folder>]
#   (renderer: add --rendering-method gl_compatibility for Compatibility;
#   Forward+ is the project default)
# Prints "SECTION", "CAPTURE", "info:" and
# "BLOATED RANGED VISUAL captures=N checks=N failures=M sections=K/K"
# (captures=0 headless: every gameplay check still runs). A wrong-sized frame
# fails and is saved only as "<name>.INVALID-<W>x<H>.png". All four
# persistence leases; settings/profile files compared by SHA-256.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const RangeIntent := preload("res://scripts/enemies/ai/range_intent.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const BLOATED := "res://data/enemies/bloated.tres"
const OUTPUT := "bloated_ranged_visual"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const STATE_WARNING := 1

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
# Reachable headless, both window sizes together (captures add size checks).
var section_minimums := {"stance": 16, "warning": 8, "sight": 6}
var manifest: Array = []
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


func begin(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = int(section_counts.get(section_name, 0))
	print("SECTION ", section_name)


func frames(count: int) -> void:
	for index in range(count):
		await process_frame


func rendering() -> bool:
	return DisplayServer.get_name() != "headless"


func wait_until(condition: Callable, max_msec: int) -> bool:
	var start := Time.get_ticks_msec()
	while not bool(condition.call()):
		if Time.get_ticks_msec() - start > max_msec:
			return bool(condition.call())
		await process_frame
	return true


func window_size() -> Vector2i:
	return DisplayServer.window_get_size() if rendering() else root.size


func set_window(size_value: Vector2i) -> bool:
	if rendering():
		if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(size_value)
	root.size = size_value
	var settled := await wait_until(func() -> bool: return window_size() == size_value and root.size == size_value, 2000)
	await frames(3)
	return settled and window_size() == size_value and root.size == size_value


func step(count: int) -> void:
	# `count` PLAYING physics iterations: unpause inside the physics_frame
	# emission that starts the first one, pause inside the one after the last.
	if count <= 0:
		return
	paused = true
	await physics_frame
	paused = false
	for index in range(count):
		await physics_frame
	paused = true


func step_until(condition: Callable, max_steps: int) -> bool:
	for index in range(max_steps):
		if bool(condition.call()):
			return true
		await step(1)
	return bool(condition.call())


func capture(arena: Node, file_name: String, expected: Vector2i, bodies: Array, note: String = "") -> void:
	await frames(3)
	print("CAPTURE ", file_name)
	var hero: Node3D = arena.player
	var states: Array = []
	for body: Variant in bodies:
		if is_instance_valid(body):
			var node := body as Node3D
			var snapshot: Dictionary = node.call("ai_snapshot")
			states.append({"intent": String(snapshot.get("intent_name", "")),
				"distance_m": snappedf(flat(node.global_position, hero.global_position), 0.01),
				"spit_state": int(node.get("spit_state")), "yaw": snappedf(float((node.get("mesh") as Node3D).rotation.y), 0.01)})
	var entry := {"file": file_name + ".png", "size": "%dx%d" % [expected.x, expected.y], "kind": "actual-layout",
		"renderer": RenderingServer.get_current_rendering_method(), "bloateds": states,
		"draw_calls": int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)),
		"staging": "immune player, weapon off, spawning off, screen override on, primed warning where noted"}
	if not note.is_empty():
		entry["note"] = note
	manifest.append(entry)
	if not rendering():
		return
	if window_size() != expected or root.size != expected:
		await set_window(expected)
	var valid_path := Paths.output_file(OUTPUT, file_name + ".png")
	if FileAccess.file_exists(valid_path):
		DirAccess.remove_absolute(valid_path)
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(image != null and image.get_size() == expected, "%s: the capture is really %dx%d" % [file_name, expected.x, expected.y])
	if image == null:
		return
	if image.get_size() != expected:
		image.save_png(Paths.output_file(OUTPUT, "%s.INVALID-%dx%d.png" % [file_name, image.get_width(), image.get_height()]))
		return
	image.save_png(valid_path)
	captures += 1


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
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	print("info: renderer method=%s adapter=%s display=%s" % [RenderingServer.get_current_rendering_method(),
		RenderingServer.get_video_adapter_name(), DisplayServer.get_name()])
	for size_value: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
		var tag := "%dx%d" % [size_value.x, size_value.y]
		begin("stance")
		var settled := await set_window(size_value)
		check(not rendering() or settled, "%s: the window settled (windowed)" % tag)
		await _stance(size_value, tag)
		begin("warning")
		await _warning(size_value, tag)
		begin("sight")
		await _sight(size_value, tag)
	_write_manifest()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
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
	for section_name: String in section_minimums:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(section_minimums[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(section_minimums[section_name])])
		else:
			complete += 1
	print("BLOATED RANGED VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures, complete,
		section_minimums.size()])
	quit(0 if failures == 0 and complete == section_minimums.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _write_manifest() -> void:
	var file := FileAccess.open(Paths.output_file(OUTPUT, "manifest.json"), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(manifest, "  "))
		file.close()


# ---------------------------------------------------------------- helpers --

func new_arena(seed_value: int) -> Node:
	gp.end_debug_lease()
	gp.begin_debug_lease()
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, seed_value)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	arena.player.set("combat_enabled", false)
	await step(2)
	return arena


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func clear_direction(arena: Node, distance: float) -> Vector3:
	# A camera-friendly flat direction (screen right / left first) whose
	# corridor is free of scenery up to `distance` + 2 m from the player.
	var hero: Node3D = arena.player
	var space := hero.get_world_3d().direct_space_state
	for direction: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3(0.7, 0.0, 0.7).normalized(), Vector3(-0.7, 0.0, 0.7).normalized(),
			Vector3.BACK, Vector3(0.7, 0.0, -0.7).normalized(), Vector3(-0.7, 0.0, -0.7).normalized(), Vector3.FORWARD]:
		var side := Vector3(-direction.z, 0.0, direction.x) * 1.0
		var clear := true
		for offset: Vector3 in [Vector3.ZERO, side, -side]:
			var start := hero.global_position + Vector3.UP * 0.9 + offset
			var query := PhysicsRayQueryParameters3D.create(start, start + direction * (distance + 2.0), 1)
			clear = clear and space.intersect_ray(query).is_empty()
		if clear:
			return direction
	return Vector3.RIGHT


func spawn_bloated(arena: Node, offset: Vector3) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(BLOATED), {"health_multiplier": 1000.0, "xp_reward": 0,
		"elite": false}, hero.global_position + offset)
	if enemy != null:
		enemy.set("screen_check_override", 1)
	return enemy


func on_screen(camera: Camera3D, point: Vector3) -> bool:
	return not camera.is_position_behind(point) and root.get_visible_rect().has_point(camera.unproject_position(point))


func intent_of(body: Node) -> int:
	return int((body.call("ai_snapshot") as Dictionary).get("intent", -1))


func faces_player(body: Node3D, hero: Node3D, tolerance: float) -> bool:
	var toward := hero.global_position - body.global_position
	toward.y = 0.0
	if toward.length_squared() < 0.0001:
		return true
	toward = toward.normalized()
	var yaw := float((body.get("mesh") as Node3D).rotation.y)
	return absf(wrapf(yaw - atan2(-toward.x, -toward.z), -PI, PI)) < tolerance


# ----------------------------------------------------------------- stance --

func _stance(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(7171)
	var camera: Camera3D = arena.camera
	var hero: Node3D = arena.player
	var direction := clear_direction(arena, 8.5)
	var walker := spawn_bloated(arena, direction * 7.5)
	check(walker != null, "%s stance: a Bloated spawned 7.5 m away" % tag)
	if walker == null:
		return
	# Keep its spit quiet for the stance stills (a 7 s cooldown prime).
	walker.set("spit_cooldown", 7.0)
	await step(40)
	check(intent_of(walker) == RangeIntent.APPROACH and faces_player(walker, hero, 0.2),
		"%s stance: APPROACH with the belly towards the player" % tag)
	check(on_screen(camera, walker.global_position + Vector3.UP), "%s stance: the approaching body is on camera" % tag)
	await capture(arena, "approach-%s" % tag, size_value, [walker], "walking in at pursuit_speed")
	var held := await step_until(func() -> bool: return intent_of(walker) == RangeIntent.HOLD, 240)
	await step(20)
	var held_distance := flat(walker.global_position, hero.global_position)
	check(held and held_distance >= 5.6 and held_distance <= 5.85, "%s stance: HOLD at the outer edge (%.2f m)" % [tag, held_distance])
	check(faces_player(walker, hero, 0.1), "%s stance: holding, it faces the player" % tag)
	await capture(arena, "hold-%s" % tag, size_value, [walker], "holding at ~5.8 m")
	arena.combat.clear_transient_actors(null)
	await step(2)
	var backer := spawn_bloated(arena, direction * 2.2)
	check(backer != null, "%s stance: a Bloated 2.2 m away" % tag)
	if backer == null:
		return
	backer.set("spit_cooldown", 7.0)
	await step(50)
	check(intent_of(backer) == RangeIntent.RETREAT, "%s stance: RETREAT" % tag)
	check(faces_player(backer, hero, 0.2), "%s stance: it backs off facing the player" % tag)
	var mid := flat(backer.global_position, hero.global_position)
	check(mid > 2.4 and mid < 4.2, "%s stance: mid-retreat (%.2f m)" % [tag, mid])
	check(on_screen(camera, backer.global_position + Vector3.UP), "%s stance: the retreating body is on camera" % tag)
	await capture(arena, "retreat-%s" % tag, size_value, [backer], "backing off from 2.2 m")


# ---------------------------------------------------------------- warning --

func _warning(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(7272)
	var camera: Camera3D = arena.camera
	var hero: Node3D = arena.player
	var direction := clear_direction(arena, 6.0)
	var bloated := spawn_bloated(arena, direction * 5.0)
	check(bloated != null, "%s warning: a Bloated in the band" % tag)
	if bloated == null:
		return
	await step(3)
	check(intent_of(bloated) == RangeIntent.HOLD, "%s warning: HOLD" % tag)
	bloated.set("spit_age", 10.0)
	bloated.set("spit_visible_time", 5.0)
	bloated.set("spit_cooldown", 0.0)
	bloated.set("spit_retry", 0.0)
	var warned := await step_until(func() -> bool: return int(bloated.get("spit_state")) == STATE_WARNING, 30)
	await step(30)
	check(warned and int(bloated.get("spit_state")) == STATE_WARNING, "%s warning: the warning runs" % tag)
	check(bool(bloated.call("is_spit_warning_visible")), "%s warning: charge, hint and marker show" % tag)
	var marker: Vector3 = bloated.call("spit_marker_position")
	check(marker.is_finite() and flat(marker, hero.global_position) < 0.05 and on_screen(camera, marker),
		"%s warning: the marker lies on the player's feet, on camera" % tag)
	check(float(Vector2((bloated.get("velocity") as Vector3).x, (bloated.get("velocity") as Vector3).z).length()) < 0.001,
		"%s warning: the body stands still" % tag)
	await capture(arena, "warning-%s" % tag, size_value, [bloated], "holding Bloated, primed spit, mid-warning")


# ------------------------------------------------------------------ sight --

func _sight(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(7373)
	var camera: Camera3D = arena.camera
	var hero: Node3D = arena.player
	var direction := clear_direction(arena, 6.0)
	var wall := StaticBody3D.new()
	wall.name = "SightTestWall"
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(3.0, 3.0, 0.3)
	shape.shape = box
	wall.add_child(shape)
	var mesh := MeshInstance3D.new()
	var wall_mesh := BoxMesh.new()
	wall_mesh.size = box.size
	mesh.mesh = wall_mesh
	wall.add_child(mesh)
	arena.add_child(wall)
	wall.global_position = hero.global_position + direction * 2.5 + Vector3.UP * 1.5
	wall.global_basis = Basis.looking_at(direction, Vector3.UP)
	var bloated := spawn_bloated(arena, direction * 5.0)
	check(bloated != null, "%s sight: a Bloated behind a wall" % tag)
	if bloated == null:
		return
	bloated.set("spit_age", 10.0)
	bloated.set("spit_visible_time", 5.0)
	bloated.set("spit_cooldown", 0.0)
	bloated.set("spit_retry", 0.0)
	var start := bloated.global_position
	await step(60)
	check(int(bloated.get("spit_los_blocked")) >= 1, "%s sight: the spit line is blocked" % tag)
	check(intent_of(bloated) == RangeIntent.APPROACH and flat(bloated.global_position, start) > 0.3,
		"%s sight: it repositions instead of holding behind the wall" % tag)
	check(on_screen(camera, bloated.global_position + Vector3.UP), "%s sight: on camera" % tag)
	await capture(arena, "sight-%s" % tag, size_value, [bloated], "test wall (visible box) between the Bloated and the player")
