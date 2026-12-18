extends SceneTree

# ---------------------------------------------------------------------------
# ZOMBIE FLESH THROW VISUAL (walker flesh throw): real-renderer captures of the
# Walker flesh throw in the shipped arena. Requires a real renderer; this file
# claims no capture by itself. Run
# it on Forward+ AND Compatibility (one --out folder each).
#
# For 1280x720 and 640x480 (windowed):
#   warning  a REAL unit jam (parked immovable Tanks, see the gameplay suite)
#            -> the Walker's warning mid windup: held meat chunk, ground hint,
#            landing marker on the FIXED point; where a lane projects on screen
#            the REAL camera path (flesh_screen_override -1) decided the
#            visibility gate
#   flight   the flying meat chunk near the middle of its lob: drawn at the
#            frozen lob point with the physical diameter; the lob ends on the
#            marker's point
#   impact   the short spatter at the contact (immune player; no puddle)
#   shield   (Scrap Guardians bought and equipped for the run) a flesh ball
#            about to meet an aligned, drawn shield; afterwards: blocked
#   density  four jammed Walkers + a crowd of sixteen: both held warnings
#            (charge AND marker of each) proved in the crowded view
#   cancel   a travel clear during the windup leaves no part, no reservation
#            and no ball
# Proofs per still (the tree is PAUSED for every still):
#   - the state (phase, held sets, part flags, positions) is asserted BEFORE
#     the PNG
#   - the PNG is really WxH (a wrong size fails and is not saved)
#   - A/B difference: the same paused frame captured again with ONLY the
#     subject part hidden; pixels inside its projected screen box must change
#     (threshold 0.06, at least 6 pixels), then the part is restored. A
#     visible=true flag alone is never accepted as proof
#   - FLESH COLOUR: among the A/B changed pixels of the chunk, at least 3 read
#     red-dominant (meat, not the green poison glob)
# Fixture staging (also in manifest.json): immune player, weapon disarmed,
# spawning off, parked Tanks with movement_speed 0 as the unit wall,
# flesh_screen_override 1 where no lane projects on screen and for the
# density crowd, a Scrap Guardian orbit phase aligned once after a launch.
# Run (real renderer required; headless prints UNSUPPORTED and FAILS):
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 \
#       --script res://tests/visual/zombie_flesh_throw_visual.gd -- --out=<absolute folder>
#   (Compatibility: add --rendering-method gl_compatibility; use another folder)
# Prints "SECTION", "CAPTURE", "info:" and
# "ZOMBIE FLESH THROW VISUAL captures=N checks=N failures=M sections=K/K".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const ScrapRules := preload("res://scripts/passives/scrap_guardians_rules.gd")
const OUTPUT := "zombie_flesh_throw_visual"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const REAPER := 1
const P_WINDUP := 1
const P_COOLDOWN := 2
const WALL_DISTANCE := 3.4
const WALKER_DISTANCE := 4.7
const TANK_SPACING := 1.42
const BALL_RADIUS := 0.18
const SIZES := [Vector2i(1280, 720), Vector2i(640, 480)]
# Per window size: warning ~15, flight ~11, impact 5, shield ~9, density
# 5 + 2 held sets x 2 parts x 3, cancel 4 (see the header). Both sizes.
const SECTION_MINIMUMS := {"warning": 26, "flight": 20, "impact": 8, "shield": 14, "density": 28, "cancel": 6}

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
var manifest: Array[Dictionary] = []
var real_camera_proofs := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var arena: Node


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func rendering() -> bool:
	return DisplayServer.get_name() != "headless"


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics_frames(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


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


func _initialize() -> void:
	_run_suite.call_deferred()


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func fresh_profile(with_scrap: bool) -> bool:
	# A new in-memory lease (balanced: always ended before it is begun again).
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	if not with_scrap:
		return true
	for character_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(character_id, 60 * 1800)
	return bool(gp.purchase_skill_node(&"scattergunner", &"scattergunner.walk_speed").ok) \
		and bool(gp.purchase_skill_node(&"scattergunner", &"scattergunner.passive.scrap_guardians").ok) \
		and bool(gp.equip_passive(&"desert_reaper", 0, ScrapRules.ID).ok)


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
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	gl.set_locale_now("en")
	print("info: renderer=%s adapter=%s display=%s" % [RenderingServer.get_current_rendering_method(),
		RenderingServer.get_video_adapter_name(), DisplayServer.get_name()])
	if not rendering():
		print("ZOMBIE FLESH THROW VISUAL UNSUPPORTED MODE headless: no stills (real renderer required)")
	for size_value: Vector2i in SIZES:
		var tag := "%dx%d" % [size_value.x, size_value.y]
		section = "warning"
		check(not rendering() or await set_window(size_value), "%s: the window settled (windowed)" % tag)
		await _throw_sequence(size_value, tag)
		section = "shield"
		await _shield(size_value, tag)
		section = "density"
		await _density(size_value, tag)
		section = "cancel"
		await _cancel(size_value, tag)
	section = "warning"
	if rendering():
		check(real_camera_proofs >= 1, "the REAL camera path decided the visibility gate at least once (%d)" % real_camera_proofs)
	await _teardown(saved_character, saved_mode, saved_ultimates)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var file := FileAccess.open(Paths.output_file(OUTPUT, "manifest.json"), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({"suite": "zombie_flesh_throw_visual",
			"renderer": RenderingServer.get_current_rendering_method(),
			"staging": "immune player, weapon disarmed, spawning off, parked Tanks (movement_speed 0) as the unit wall, "
				+ "flesh_screen_override 1 where no lane projects on screen and for the density crowd, Scrap orbit phase "
				+ "aligned once after a launch, tree paused per still",
			"real_camera_proofs": real_camera_proofs, "captures": manifest}, "\t"))
		file.close()
	if not rendering():
		failures += 1
		print("FAIL: UNSUPPORTED headless run (no stills); rerun with a real renderer")
	var complete := 0
	for section_name: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(SECTION_MINIMUMS[section_name])])
		else:
			complete += 1
	print("ZOMBIE FLESH THROW VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		complete, SECTION_MINIMUMS.size()])
	# Deferred: this coroutine (and every await frame above it) returns first;
	# the engine then quits at the next idle point with nothing of ours pending.
	quit.call_deferred(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _teardown(saved_character: int, saved_mode: int, saved_ultimates: Dictionary) -> void:
	# TEARDOWN OWNERSHIP. The suite owns: the current scene (the last Arena),
	# the RunSession selection it changed, the four debug persistence leases
	# and the GameAudio voices/music the Arena started. It releases them in
	# that order. It deliberately does NOT load the title screen: the title's
	# _ready() requests music and starts focus coroutines and a looping tween
	# that would still be in flight at quit. A bare Node owns nothing.
	paused = false
	var old_scene_id: int = current_scene.get_instance_id() if current_scene != null else 0
	arena = null
	var neutral := Node.new()
	neutral.name = "VisualTeardown"
	change_scene_to_node(neutral)
	# The swap is deferred; the old Arena is freed when it happens (bounded).
	var swapped := await wait_until(_scene_released.bind(neutral, old_scene_id), 3000)
	if not swapped:
		print("info: teardown: the Arena was not released within 3000 ms")
	# Drain deferred work of the freed Arena: queued frees, physics removals,
	# one rendered frame without it.
	await physics_frames(2)
	await frames(3)
	if rendering():
		await RenderingServer.frame_post_draw
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	# GameAudio stops processing once no background music render is pending
	# (its _exit_tree would otherwise block on one); bounded wait.
	var audio_idle := await wait_until(func() -> bool: return not ga.is_processing(), 10000)
	if not audio_idle:
		print("info: teardown: a GameAudio music render was still pending after 10000 ms")
	await frames(2)


func _scene_released(neutral: Node, old_scene_id: int) -> bool:
	return current_scene == neutral and (old_scene_id == 0 or not is_instance_id_valid(old_scene_id))


# ---------------------------------------------------------------- staging --

func new_arena() -> Node:
	paused = false
	session.selected_character = REAPER
	session.selected_mode = 0
	session.set_ultimate(REAPER, &"")
	var scene: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	scene.set("travel_fade_seconds", 0.0)
	scene.set("spawn_seed", 4141)
	scene.set("area_seed", 83)
	change_scene_to_node(scene)
	await frames(6)
	scene.director.spawning_enabled = false
	scene.run_state.immunity_remaining = 1.0e6
	scene.combat.clear_transient_actors(null)
	scene.player.set("combat_enabled", false)
	await physics_frames(2)
	return scene


func pool() -> Node:
	return arena.combat.get("flesh_hostile") as Node


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func side_of(direction: Vector3) -> Vector3:
	return Vector3(-direction.z, 0.0, direction.x)


func lane_clear(direction: Vector3, distance: float) -> bool:
	var hero: Node3D = arena.player
	var space := hero.get_world_3d().direct_space_state
	var side := side_of(direction)
	for height: float in [0.9, 2.4]:
		for offset: float in [0.0, 1.5, -1.5, 3.0, -3.0]:
			var start := hero.global_position + Vector3.UP * height + side * offset
			var query := PhysicsRayQueryParameters3D.create(start, start + direction * (distance + 2.0), 1)
			if not space.intersect_ray(query).is_empty():
				return false
	return true


func on_screen(point: Vector3, margin: float) -> bool:
	var camera := root.get_camera_3d()
	if camera == null or camera.is_position_behind(point):
		return false
	return root.get_visible_rect().grow(-margin).has_point(camera.unproject_position(point))


func pick_lane(distance: float, avoid: Array[Vector3] = []) -> Dictionary:
	# A clear lane; preferably one whose rig (wall, Walker, the warning
	# between them and the player) projects well inside the view, so the
	# REAL camera path can decide the visibility gate.
	var fallback := Vector3.ZERO
	var hero: Node3D = arena.player
	for index in range(24):
		var angle := TAU * float(index) / 24.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var taken := false
		for other in avoid:
			taken = taken or absf(direction.dot(other)) > 0.75
		if taken or not lane_clear(direction, distance):
			continue
		if fallback == Vector3.ZERO:
			fallback = direction
		var walker_point := hero.global_position + direction * WALKER_DISTANCE + Vector3.UP * 0.9
		if rendering() and on_screen(walker_point, 72.0) and on_screen(hero.global_position + Vector3.UP * 0.9, 72.0):
			return {"direction": direction, "real_camera": true}
	return {"direction": fallback if fallback != Vector3.ZERO else Vector3.RIGHT, "real_camera": false}


func spawn(path: String, offset: Vector3) -> Node3D:
	return arena.director.spawn_definition(load(path), {"health_multiplier": 1000.0, "xp_reward": 0, "elite": false},
		(arena.player as Node3D).global_position + offset)


func park_wall(direction: Vector3, distance: float) -> void:
	# Five immovable real Tanks (FIXTURE STAGING, see the header).
	var side := side_of(direction)
	for index in range(5):
		var tank := spawn(TANK, direction * distance + side * (TANK_SPACING * (float(index) - 2.0)))
		if tank != null:
			tank.set("movement_speed", 0.0)


func spawn_walker(offset: Vector3, screen: int) -> Node3D:
	var walker := spawn(WALKER, offset)
	if walker != null:
		walker.set("flesh_screen_override", screen)
	return walker


func fphase(walker: Node) -> int:
	if not is_instance_valid(walker):
		return -1
	var clock := walker.get("flesh_phase") as RefCounted
	return int(clock.get("phase")) if clock != null else -1


func wait_fphase(walker: Node, wanted: int, seconds: float) -> bool:
	for index in range(steps(seconds)):
		if fphase(walker) == wanted:
			return true
		await physics_frame
	return fphase(walker) == wanted


func wait_launch(walker: Node, seconds: float) -> bool:
	for index in range(steps(seconds)):
		if is_instance_valid(walker) and int(walker.get("flesh_launches")) >= 1:
			return true
		await physics_frame
	return is_instance_valid(walker) and int(walker.get("flesh_launches")) >= 1


func ball_from(source_id: int) -> Node3D:
	for node: Node3D in pool().get("slots"):
		if bool(node.get("active")):
			var context: RefCounted = node.get("context")
			if context != null and int(context.get("source_id")) == source_id:
				return node
	return null


# ---------------------------------------------------------------- capture --

func grab(expected: Vector2i) -> Image:
	if not rendering():
		return null
	if window_size() != expected or root.size != expected:
		await set_window(expected)
	await frames(2)
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func capture(file_name: String, expected: Vector2i, note: Dictionary = {}) -> Image:
	print("CAPTURE ", file_name)
	var entry := {"file": file_name + ".png", "size": "%dx%d" % [expected.x, expected.y],
		"renderer": RenderingServer.get_current_rendering_method()}
	for key: Variant in note:
		entry[key] = note[key]
	manifest.append(entry)
	var image := await grab(expected)
	if not rendering():
		return null
	check(image != null and image.get_size() == expected, "%s: the capture is really %dx%d (got %s)" % [file_name,
		expected.x, expected.y, str(image.get_size()) if image != null else "none"])
	if image == null or image.get_size() != expected:
		return null
	check(image.save_png(Paths.output_file(OUTPUT, file_name + ".png")) == OK, "%s: PNG written" % file_name)
	captures += 1
	return image


func screen_box(points: Array[Vector3], expected: Vector2i) -> Rect2i:
	# The projected bounding box of world points in IMAGE pixels.
	var camera := root.get_camera_3d()
	if camera == null:
		return Rect2i()
	var scale := Vector2(expected) / root.get_visible_rect().size
	var box := Rect2()
	var first := true
	for point in points:
		if camera.is_position_behind(point):
			continue
		var screen := camera.unproject_position(point) * scale
		box = Rect2(screen, Vector2.ZERO) if first else box.expand(screen)
		first = false
	return Rect2i(box.grow(3.0)).intersection(Rect2i(Vector2i.ZERO, expected))


func around(center: Vector3, half: float) -> Array[Vector3]:
	return [center + Vector3(half, half, 0.0), center - Vector3(half, half, 0.0), center + Vector3(0.0, half, half),
		center - Vector3(0.0, half, half), center + Vector3(half, 0.0, half), center - Vector3(half, 0.0, half)]


func changed_pixels(a: Image, b: Image, box: Rect2i) -> int:
	if a == null or b == null or a.get_size() != b.get_size():
		return 0
	var count := 0
	for y in range(box.position.y, box.end.y):
		for x in range(box.position.x, box.end.x):
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			if absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b) > 0.06:
				count += 1
	return count


func red_changed(a: Image, b: Image, box: Rect2i) -> int:
	# Changed pixels whose SHOWN colour is red-dominant (meat, never poison green).
	if a == null or b == null or a.get_size() != b.get_size():
		return 0
	var count := 0
	for y in range(box.position.y, box.end.y):
		for x in range(box.position.x, box.end.x):
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			if absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b) > 0.06 and ca.r > ca.g * 1.4 and ca.r > ca.b * 1.4:
				count += 1
	return count


func ab_proof(label: String, part: Node3D, shown: Image, box: Rect2i, expected: Vector2i, flesh_colour: bool = false) -> void:
	# The same paused frame with ONLY `part` hidden: pixels in its box change.
	if not rendering() or part == null or shown == null:
		return
	part.visible = false
	var hidden := await grab(expected)
	part.visible = true
	await frames(2)
	var changed := changed_pixels(shown, hidden, box)
	check(changed >= 6, "%s: hiding ONLY this part changes %d pixels in its projected box %s" % [label, changed, str(box)])
	check(part.visible, "%s: the part is restored after the A/B proof" % label)
	if flesh_colour:
		var red := red_changed(shown, hidden, box)
		check(red >= 3, "%s: %d changed pixels read as raw meat (red dominant)" % [label, red])


# ---------------------------------------------- warning / flight / impact --

func _throw_sequence(size_value: Vector2i, tag: String) -> void:
	arena = await new_arena()
	var lane := pick_lane(6.0)
	var direction: Vector3 = lane["direction"]
	var real_camera := bool(lane["real_camera"])
	park_wall(direction, WALL_DISTANCE)
	var walker := spawn_walker(direction * WALKER_DISTANCE, -1 if real_camera else 1)
	check(walker != null, "warning %s: a jammed Walker behind five parked Tanks" % tag)
	if walker == null:
		return
	var started := await wait_fphase(walker, P_WINDUP, 7.0)
	check(started, "warning %s: the real unit jam started a warning (%s camera path)" % [tag, "REAL" if real_camera else "override"])
	if not started:
		return
	if real_camera:
		var seen := float((walker.call("flesh_snapshot") as Dictionary).get("visible_time", 0.0))
		check(seen >= 0.75 - 0.0001, "warning %s: the real camera projection counted %.2f s on screen" % [tag, seen])
		real_camera_proofs += 1
	await physics_frames(steps(0.3))
	paused = true
	var flesh_pool := pool()
	var target: Vector3 = walker.call("flesh_target")
	var charge: Sprite3D = flesh_pool.call("warning_part", walker, 0)
	var hint: Sprite3D = flesh_pool.call("warning_part", walker, 1)
	var marker: Sprite3D = flesh_pool.call("warning_part", walker, 2)
	check(fphase(walker) == P_WINDUP and int(flesh_pool.call("held_set_count")) == 1, "warning %s: posed mid windup, one held set" % tag)
	check(charge != null and charge.visible and hint != null and hint.visible and marker != null and marker.visible,
		"warning %s: chunk, ground hint and landing marker are flagged visible" % tag)
	check(marker != null and flat(marker.global_position, target) < 0.01 and charge != null
		and flat(charge.global_position, walker.global_position) < 0.6, "warning %s: marker on the FIXED point, chunk in the hand" % tag)
	var marker_spot := marker.global_position if marker != null else Vector3.INF
	var shown := await capture("warning-%s" % tag, size_value, {"phase": "windup", "real_camera": real_camera})
	if shown != null and charge != null and hint != null and marker != null:
		await ab_proof("warning %s held chunk" % tag, charge, shown, screen_box(around(charge.global_position, 0.35), size_value),
			size_value, true)
		var along := (target - walker.global_position)
		along.y = 0.0
		var hint_points: Array[Vector3] = [hint.global_position, hint.global_position + along.normalized() * 1.2,
			hint.global_position - along.normalized() * 1.2]
		await ab_proof("warning %s ground hint" % tag, hint, shown, screen_box(hint_points, size_value), size_value)
		await ab_proof("warning %s landing marker" % tag, marker, shown, screen_box(around(marker.global_position, 0.5), size_value),
			size_value)
	paused = false
	# FLIGHT (near the middle of the lob).
	section = "flight"
	var launched := await wait_launch(walker, 1.5)
	var ball := ball_from(walker.get_instance_id())
	check(launched and ball != null, "flight %s: the warning became ONE real ball" % tag)
	if ball == null:
		section = "warning"
		return
	var half_time := float(ball.get("lob_time")) * 0.45
	for index in range(steps(1.0)):
		if not bool(ball.get("active")) or float(ball.get("age")) >= half_time:
			break
		await physics_frame
	paused = true
	var glob: Sprite3D = ball.get("glob")
	var lob_target: Vector3 = ball.get("lob_target")
	var expected_point: Vector3 = ball.call("point_at", float(ball.get("age")))
	check(bool(ball.get("active")) and glob != null and glob.visible, "flight %s: the meat chunk flies (flagged visible)" % tag)
	check(ball.global_position.distance_to(expected_point) < 0.001 and glob != null
		and glob.global_position.distance_to(ball.global_position) < 0.001, "flight %s: drawn exactly at the frozen lob point" % tag)
	check(absf(float(ball.call("glob_extent")) - 2.0 * BALL_RADIUS) < 0.01, "flight %s: drawn diameter = 2 x the 0.18 m contact radius" % tag)
	check(int(flesh_pool.call("visible_warning_parts")) == 0, "flight %s: the warning is gone" % tag)
	check(flat(lob_target, marker_spot) < 0.01, "flight %s: the lob ends on the warned landing point" % tag)
	var flying := await capture("flight-%s" % tag, size_value, {"phase": "flight", "age": float(ball.get("age"))})
	if flying != null and glob != null:
		await ab_proof("flight %s meat chunk" % tag, glob, flying, screen_box(around(ball.global_position, BALL_RADIUS * 2.0),
			size_value), size_value, true)
	paused = false
	# IMPACT (the immune player is touched: a spatter, never a puddle).
	section = "impact"
	var puff: Sprite3D = null
	for index in range(steps(1.5)):
		for candidate: Sprite3D in flesh_pool.get("puffs"):
			if candidate.visible:
				puff = candidate
		if puff != null:
			break
		await physics_frame
	paused = true
	check(puff != null and puff.visible, "impact %s: a spatter shows at the contact" % tag)
	var hazards := int((arena.combat.get("hazards") as Node).get("hazards_created"))
	var impact := await capture("impact-%s" % tag, size_value, {"phase": "impact"})
	if impact != null and puff != null:
		await ab_proof("impact %s spatter" % tag, puff, impact, screen_box(around(puff.global_position, 0.4), size_value), size_value)
	check(hazards == 0, "impact %s: no puddle / hazard exists" % tag)
	paused = false
	section = "warning"


# ----------------------------------------------------------------- shield --

func align_shield(ball: Node3D, index: int) -> bool:
	var effect: RefCounted = (arena.passives as Node).get("scrap")
	var hero: Node3D = arena.player
	if effect == null or ball == null:
		return false
	var crossing := -1.0
	var t := float(ball.get("age"))
	while t <= float(ball.get("lob_time")):
		var probe: Vector3 = ball.call("point_at", t)
		if flat(probe, hero.global_position) <= ScrapRules.ORBIT_RADIUS:
			crossing = t
			break
		t += 0.002
	if crossing < 0.0:
		return false
	var at: Vector3 = ball.call("point_at", crossing)
	var angle := atan2(at.z - hero.global_position.z, at.x - hero.global_position.x)
	var count := int(effect.get("shield_total"))
	var phase := angle - TAU * float(index) / float(count) - ScrapRules.angular_speed() * (crossing - float(ball.get("age")))
	effect.set("phase", wrapf(phase, 0.0, TAU))
	return true


func _shield(size_value: Vector2i, tag: String) -> void:
	check(fresh_profile(true), "shield %s: Scrap Guardians bought and equipped" % tag)
	arena = await new_arena()
	var effect: RefCounted = (arena.passives as Node).get("scrap")
	check(effect != null, "shield %s: the run composed the shields" % tag)
	if effect == null:
		fresh_profile(false)
		return
	await physics_frames(4)
	var lane := pick_lane(6.0)
	var direction: Vector3 = lane["direction"]
	park_wall(direction, WALL_DISTANCE)
	var walker := spawn_walker(direction * WALKER_DISTANCE, 1)
	var launched := walker != null and await wait_launch(walker, 7.0)
	var ball: Node3D = ball_from(walker.get_instance_id()) if launched else null
	check(ball != null and align_shield(ball, 0), "shield %s: a real flesh lob and an aligned shield" % tag)
	if ball == null:
		fresh_profile(false)
		return
	var near := false
	for index in range(steps(1.0)):
		if not bool(ball.get("active")):
			break
		var best := INF
		for spot: Vector3 in effect.call("shield_positions"):
			best = minf(best, spot.distance_to(ball.global_position))
		# The wider ring is closer to the tank line. Capture after the
		# projectile clears that line of sight but before actual contact.
		if best <= ScrapRules.contact_radius(BALL_RADIUS) + 0.17:
			near = true
			break
		await physics_frame
	paused = true
	check(near and bool(ball.get("active")), "shield %s: posed just before the shield (ball still flying)" % tag)
	var glob: Sprite3D = ball.get("glob")
	var shown := await capture("shield-%s" % tag, size_value, {"phase": "shield"})
	if shown != null and glob != null:
		await ab_proof("shield %s incoming chunk" % tag, glob, shown, screen_box(around(ball.global_position, BALL_RADIUS * 2.0),
			size_value), size_value, true)
	paused = false
	var flesh_pool := pool()
	for index in range(steps(1.0)):
		if int(flesh_pool.call("active_count")) == 0:
			break
		await physics_frame
	check(int(flesh_pool.get("blocked")) == 1 and int(effect.get("blocks")) == 1, "shield %s: the drawn shield blocked it" % tag)
	fresh_profile(false)


# ---------------------------------------------------------------- density --

func _density(size_value: Vector2i, tag: String) -> void:
	arena = await new_arena()
	var direction: Vector3 = pick_lane(6.0)["direction"]
	var walkers: Array[Node3D] = []
	for sign_value: float in [1.0, -1.0]:
		var axis := direction * sign_value
		park_wall(axis, WALL_DISTANCE)
		for offset: float in [TANK_SPACING * 0.5, -TANK_SPACING * 0.5]:
			var walker := spawn_walker(axis * WALKER_DISTANCE + side_of(axis) * offset, 1)
			if walker != null:
				walkers.append(walker)
	var crowd := 0
	for index in range(16):
		var angle := TAU * (float(index) + 0.5) / 16.0
		if spawn_walker(Vector3(cos(angle), 0.0, sin(angle)) * 7.5, 1) != null:
			crowd += 1
	check(walkers.size() == 4 and crowd == 16, "density %s: four jammed Walkers and a crowd of sixteen" % tag)
	var flesh_pool := pool()
	var full := false
	for index in range(steps(8.0)):
		if int(flesh_pool.call("held_set_count")) == 2:
			full = true
			break
		await physics_frame
	await physics_frames(steps(0.2))
	paused = true
	var held := int(flesh_pool.call("held_set_count"))
	check(full and held >= 1 and held <= 2, "density %s: the warning cap held (2 seen; %d held now)" % [tag, held])
	var shown := await capture("density-%s" % tag, size_value, {"phase": "density", "held": held})
	var proved := 0
	for walker in walkers:
		if not bool(flesh_pool.call("holds_warning", walker)):
			continue
		var marker: Sprite3D = flesh_pool.call("warning_part", walker, 2)
		var charge: Sprite3D = flesh_pool.call("warning_part", walker, 0)
		var label := "density %s Walker %d" % [tag, walker.get_instance_id()]
		check(marker != null and marker.visible and charge != null and charge.visible, "%s: its warning parts are flagged visible" % label)
		if marker == null or charge == null or shown == null:
			continue
		await ab_proof(label + " landing marker", marker, shown, screen_box(around(marker.global_position, 0.5), size_value), size_value)
		await ab_proof(label + " held chunk", charge, shown, screen_box(around(charge.global_position, 0.35), size_value), size_value,
			true)
		proved += 1
	if rendering():
		check(proved == held, "density %s: every held warning got its own pixel proofs (%d of %d)" % [tag, proved, held])
	paused = false


# ----------------------------------------------------------------- cancel --

func _cancel(size_value: Vector2i, tag: String) -> void:
	arena = await new_arena()
	var direction: Vector3 = pick_lane(6.0)["direction"]
	park_wall(direction, WALL_DISTANCE)
	var walker := spawn_walker(direction * WALKER_DISTANCE, 1)
	var started := walker != null and await wait_fphase(walker, P_WINDUP, 7.0)
	var flesh_pool := pool()
	check(started and int(flesh_pool.call("visible_warning_parts")) == 3, "cancel %s: a flesh warning is shown" % tag)
	arena.combat.cancel_hostile_for_travel()
	paused = true
	check(int(flesh_pool.call("visible_warning_parts")) == 0 and int(flesh_pool.call("held_set_count")) == 0
		and int(flesh_pool.call("active_count")) == 0 and fphase(walker) == P_COOLDOWN,
		"cancel %s: no part, no reservation, no ball; the windup ended" % tag)
	await capture("cancel-%s" % tag, size_value, {"phase": "cancelled"})
	paused = false
