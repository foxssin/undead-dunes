extends SceneTree

# ---------------------------------------------------------------------------
# ENEMY MELEE VISUAL (enemy melee): real-renderer captures of the four enemy
# melee profiles in the shipped arena. Requires a real renderer; this file
# claims no capture by itself. Run it
# on Forward+ AND Compatibility.
#
# For 1280x720 and 640x480 (windowed), per profile (Walker, Runner, Tank,
# Scarab): WARNING (mid windup), STRIKE (ACTIVE, accent shown; Scarab: see
# below), RECOVERY (no warning part left, body pose leaning); then a DENSITY
# still (twelve attackers
# around the player, at most 6 bound warnings) and a CANCEL still (a travel
# clear during a windup leaves no warning remnant). The tree is PAUSED for
# every still (the run clock and every attack clock stand still).
# Proofs per still:
#   - the state (phase, slot, part visibility) is asserted BEFORE the PNG
#   - the PNG is really WxH (a wrong size fails and is not saved)
#   - A/B difference: the same paused frame captured again with ONLY the
#     subject part hidden (sector or accent); some pixels inside the subject's
#     projected screen box must change, and the part is restored afterwards
#   - SCARAB STRIKE EXCEPTION (sector-only Scarab strike; the user removed the above-body pincer
#     billboard, enemy_melee_service ACCENTLESS_PROFILES): the ACTIVE ground
#     sector is visible and the pincer accent is hidden; hiding ONLY the
#     pincer changes ZERO pixels in the box where it would be drawn (the
#     restore keeps it hidden), and the positive A/B of the ACTIVE ground
#     sector (>= 6 pixels) proves the strike warning is really drawn.
#     Walker / Runner / Tank keep the visible accent and its >= 6 pixel proof.
#   - DENSITY (every held sector): the same A/B proof for EVERY held ground sector of the
#     dense still, one at a time, in the unchanged crowd (a visible=true flag
#     alone is not accepted as proof that a warning can be seen)
# Fixture staging (also in manifest.json): immune player, weapon disarmed,
# spawning off, the deterministic spawn stagger cleared for the posed actors.
# Run (real renderer required; headless prints UNSUPPORTED and FAILS):
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 \
#       --script res://tests/visual/enemy_melee_visual.gd -- --out=<absolute folder>
#   (Compatibility: add --rendering-method gl_compatibility; use another folder)
# Prints "SECTION", "CAPTURE", "info:" and
# "ENEMY MELEE VISUAL captures=N checks=N failures=M sections=K/K".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const OUTPUT := "enemy_melee_visual"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const PROFILES := [["walker", "res://data/enemies/walker.tres"], ["runner", "res://data/enemies/runner.tres"],
	["tank", "res://data/enemies/tank.tres"], ["scarab", "res://data/enemies/scarab.tres"]]
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const REAPER := 1
const P_WINDUP := 1
const P_ACTIVE := 3
const P_RECOVERY := 4
const SIZES := [Vector2i(1280, 720), Vector2i(640, 480)]
# SCARAB PINCER EXCEPTION (user-authorized sector-only Scarab strike, the service's
# ACCENTLESS_PROFILES gate): these profiles' strikes draw NO billboard accent.
const ACCENTLESS := ["scarab"]
# Per window size: 1 window check + 4 profiles x (warning 7, strike 6,
# recovery 4); the Scarab strike has 8 (posed, sector-without-pincer state,
# capture 2, pincer absence 2, ACTIVE sector A/B 2) + density 4
# (+ per held sector: flagged visible, A/B pixels, restored; + all proved) +
# cancel 3 (+ size / A-B checks counted inside).
# density 16: the per-held-sector pixel proofs must really run (at least one
# held sector per size: 4 state + 2 capture + 3 proof + 1 coverage = 10).
const SECTION_MINIMUMS := {"profiles": 100, "density": 16, "cancel": 6}

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
var manifest: Array[Dictionary] = []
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
		print("ENEMY MELEE VISUAL UNSUPPORTED MODE headless: no stills (real renderer required)")
	for size_value: Vector2i in SIZES:
		var tag := "%dx%d" % [size_value.x, size_value.y]
		section = "profiles"
		check(not rendering() or await set_window(size_value), "%s: the window settled (windowed)" % tag)
		for entry: Array in PROFILES:
			await _profile(String(entry[0]), String(entry[1]), size_value, tag)
		section = "density"
		await _density(size_value, tag)
		section = "cancel"
		await _cancel(size_value, tag)
	await _teardown(saved_character, saved_mode, saved_ultimates)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var file := FileAccess.open(Paths.output_file(OUTPUT, "manifest.json"), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({"suite": "enemy_melee_visual", "renderer": RenderingServer.get_current_rendering_method(),
			"staging": "immune player, weapon disarmed, spawning off, spawn stagger cleared for posed actors, tree paused per still",
			"captures": manifest}, "\t"))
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
	print("ENEMY MELEE VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures, complete,
		SECTION_MINIMUMS.size()])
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
	scene.set("spawn_seed", 3131)
	scene.set("area_seed", 83)
	change_scene_to_node(scene)
	await frames(6)
	scene.director.spawning_enabled = false
	scene.run_state.immunity_remaining = 1.0e6
	scene.combat.clear_transient_actors(null)
	scene.player.set("combat_enabled", false)
	await physics_frames(2)
	return scene


func physics_frames(count: int) -> void:
	for index in range(count):
		await physics_frame


func service() -> Node:
	return arena.combat.get("enemy_melee") as Node


func phase_of(enemy: Node) -> int:
	if not is_instance_valid(enemy):
		return -1
	var clock: Object = enemy.get("melee_phase")
	return int(clock.get("phase")) if clock != null else -1


func wait_phase(enemy: Node, wanted: int, seconds: float) -> bool:
	for index in range(int(ceilf(seconds * float(Engine.physics_ticks_per_second)))):
		if phase_of(enemy) == wanted:
			return true
		await physics_frame
	return phase_of(enemy) == wanted


func clear_direction(distance: float) -> Vector3:
	var hero: Node3D = arena.player
	var space := hero.get_world_3d().direct_space_state
	for index in range(24):
		var angle := TAU * float(index) / 24.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var clear := true
		for height: float in [0.9, 2.4]:
			var start := hero.global_position + Vector3.UP * height
			var query := PhysicsRayQueryParameters3D.create(start, start + direction * (distance + 2.0), 1)
			clear = clear and space.intersect_ray(query).is_empty()
		if clear:
			return direction
	return Vector3.RIGHT


func spawn(path: String, offset: Vector3) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": 1000.0, "xp_reward": 0,
		"elite": false}, arena.player.global_position + offset)
	if enemy != null:
		(enemy.get("melee_phase") as RefCounted).call("prime_retry", 0.0)
	return enemy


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


func ab_proof(label: String, part: Sprite3D, shown: Image, box: Rect2i, expected: Vector2i) -> void:
	# The same paused frame with ONLY `part` hidden: pixels in its box change.
	if not rendering():
		return
	part.visible = false
	var hidden := await grab(expected)
	part.visible = true
	await frames(2)
	var changed := changed_pixels(shown, hidden, box)
	check(changed >= 6, "%s: hiding ONLY this part changes %d pixels in its projected box %s" % [label, changed, str(box)])
	check(part.visible, "%s: the part is restored after the A/B proof" % label)


func absence_proof(label: String, part: Sprite3D, shown: Image, box: Rect2i, expected: Vector2i) -> void:
	# SCARAB PINCER EXCEPTION (user-authorized sector-only Scarab strike): the strike
	# accent of an accentless profile is ABSENT. The same paused frame is
	# captured again with ONLY that pooled accent hidden: ZERO pixels may change
	# (same 0.06 threshold as every A/B proof) inside the box where the accent
	# WOULD be drawn, and the restore keeps the part's ORIGINAL (hidden) state.
	# The box must be a real on-screen area, so an empty box never passes.
	if not rendering():
		return
	var was := part.visible
	part.visible = false
	var hidden := await grab(expected)
	part.visible = was
	await frames(2)
	var measured := shown != null and hidden != null and hidden.get_size() == shown.get_size() and box.has_area()
	var changed := changed_pixels(shown, hidden, box) if measured else -1
	check(not was and measured and changed == 0,
		"%s: absent before the A/B (visible=%s) and hiding ONLY it changes %d pixels (0 required) in its would-be box %s"
		% [label, str(was), changed, str(box)])
	check(part.visible == was and not part.visible, "%s: the restore keeps the original hidden state" % label)


# --------------------------------------------------------------- profiles --

func _profile(tag_name: String, path: String, size_value: Vector2i, size_tag: String) -> void:
	arena = await new_arena()
	var direction := clear_direction(4.0)
	var enemy := spawn(path, direction * 3.0)
	check(enemy != null, "%s %s: spawned" % [tag_name, size_tag])
	if enemy == null:
		return
	var melee := service()
	# WARNING (mid windup).
	var windup_ok := await wait_phase(enemy, P_WINDUP, 4.0)
	var windup := float((enemy.get("melee_phase") as RefCounted).get("windup_seconds"))
	await physics_frames(int(windup * 0.5 * float(Engine.physics_ticks_per_second)))
	paused = true
	var slot := int(melee.call("slot_of", enemy))
	check(windup_ok and phase_of(enemy) == P_WINDUP and slot >= 0, "%s %s: posed in its WINDUP with a slot" % [tag_name, size_tag])
	var zone: Sprite3D = melee.call("zone_sprite", slot)
	check(zone != null and zone.visible and not bool((melee.call("slot_parts_visible", slot) as Array)[1]),
		"%s %s: the ground sector shows, no strike accent yet" % [tag_name, size_tag])
	var reach := float((enemy.get("melee") as Resource).get("reach"))
	var aim: Vector3 = (enemy.get("melee_combo") as RefCounted).get("aim")
	var origin := enemy.global_position
	var shown := await capture("%s-warning-%s" % [tag_name, size_tag], size_value, {"phase": "windup", "profile": tag_name})
	if shown != null and zone != null:
		var box := screen_box([origin + aim * reach * 0.5, origin + aim * reach, origin + aim.rotated(Vector3.UP, 0.4) * reach],
			size_value)
		await ab_proof("%s %s sector" % [tag_name, size_tag], zone, shown, box, size_value)
	paused = false
	# STRIKE (ACTIVE: accent; the Scarab shows its sector WITHOUT the pincer).
	var strike_ok := await wait_phase(enemy, P_ACTIVE, 3.0)
	paused = true
	var accent: Sprite3D = melee.call("accent_sprite", slot)
	check(strike_ok and phase_of(enemy) == P_ACTIVE, "%s %s: posed in its STRIKE" % [tag_name, size_tag])
	if not ACCENTLESS.has(tag_name):
		# Walker / Runner / Tank: unchanged contract (sector AND accent drawn).
		check(accent != null and accent.visible and zone != null and zone.visible, "%s %s: bright sector + strike accent" % [tag_name,
			size_tag])
		var strike := await capture("%s-strike-%s" % [tag_name, size_tag], size_value, {"phase": "active", "profile": tag_name})
		if strike != null and accent != null:
			var accent_box := screen_box([accent.global_position + Vector3(0.35, 0.35, 0.0), accent.global_position - Vector3(0.35, 0.35, 0.0)],
				size_value)
			await ab_proof("%s %s accent" % [tag_name, size_tag], accent, strike, accent_box, size_value)
	else:
		# SCARAB PINCER EXCEPTION (see the header): the ACTIVE ground
		# sector is the visible warning, the pincer accent is absent.
		var parts := melee.call("slot_parts_visible", slot) as Array
		check(accent != null and not accent.visible and zone != null and zone.visible
			and parts.size() == 2 and bool(parts[0]) and not bool(parts[1]),
			"%s %s: ACTIVE ground sector shows, the pincer accent is absent (hidden)" % [tag_name, size_tag])
		var strike := await capture("%s-strike-%s" % [tag_name, size_tag], size_value, {"phase": "active", "profile": tag_name,
			"accent": "absent (Scarab pincer removed)"})
		if strike != null and accent != null and zone != null:
			# The box where the pincer WOULD be drawn (the service's own accent
			# placement for this holder), never the stale pooled position.
			var strike_origin := enemy.global_position
			var strike_aim: Vector3 = (enemy.get("melee_combo") as RefCounted).get("aim")
			var pincer_at: Vector3 = melee.call("_accent_point", strike_origin, strike_aim, reach,
				float(enemy.call("get_body_radius")))
			var pincer_box := screen_box([pincer_at + Vector3(0.35, 0.35, 0.0), pincer_at - Vector3(0.35, 0.35, 0.0)], size_value)
			await absence_proof("%s %s pincer accent" % [tag_name, size_tag], accent, strike, pincer_box, size_value)
			# POSITIVE: the ACTIVE ground sector is really drawn (>= 6 pixels).
			var sector_box := screen_box([strike_origin + strike_aim * reach * 0.5, strike_origin + strike_aim * reach,
				strike_origin + strike_aim.rotated(Vector3.UP, 0.4) * reach, strike_origin + strike_aim.rotated(Vector3.UP, -0.4) * reach],
				size_value)
			await ab_proof("%s %s ACTIVE sector" % [tag_name, size_tag], zone, strike, sector_box, size_value)
	paused = false
	# RECOVERY: no warning part left; the body still leans.
	var recovery_ok := await wait_phase(enemy, P_RECOVERY, 2.0)
	paused = true
	var root_node := enemy.get("visual_root") as Node3D
	check(recovery_ok and int(melee.call("visible_parts")) == 0 and int(melee.call("slot_of", enemy)) == -1,
		"%s %s: RECOVERY without any warning part or slot" % [tag_name, size_tag])
	check(root_node != null and root_node.rotation.x < -0.01, "%s %s: the body pose still leans from the strike" % [tag_name, size_tag])
	await capture("%s-recovery-%s" % [tag_name, size_tag], size_value, {"phase": "recovery", "profile": tag_name})
	paused = false


func _density(size_value: Vector2i, size_tag: String) -> void:
	arena = await new_arena()
	var spawned := 0
	var crowd: Array[Node3D] = []
	for index in range(12):
		var angle := TAU * float(index) / 12.0
		var path := String((PROFILES[index % 4] as Array)[1])
		var enemy := spawn(path, Vector3(cos(angle), 0.0, sin(angle)) * 2.4)
		if enemy != null:
			spawned += 1
			crowd.append(enemy)
	check(spawned == 12, "density %s: twelve attackers" % size_tag)
	var peak := 0
	for index in range(int(2.0 * float(Engine.physics_ticks_per_second))):
		await physics_frame
		peak = maxi(peak, int(service().call("held_count")))
	paused = true
	var held := int(service().call("held_count"))
	check(peak <= 6 and held <= 6, "density %s: at most 6 bound warnings (peak %d)" % [size_tag, peak])
	check(int(service().call("visible_parts")) <= 12, "density %s: at most 12 pooled parts visible" % size_tag)
	# The pixel proofs below need real held warnings in this dense view (the
	# staging is unchanged: the crowd is NOT thinned or moved for them).
	check(held >= 1, "density %s: at least one bound warning to prove on screen (held %d)" % [size_tag, held])
	var shown := await capture("density-%s" % size_tag, size_value, {"phase": "density", "held": held})
	# Visibility proof: a visible=true flag is no proof that a warning can be SEEN. For
	# EVERY held slot of this dense still, the same paused view is captured
	# again with ONLY that slot's ground sector hidden; pixels inside its
	# projected box must change (same 0.06 threshold and minimum of 6 as every
	# other A/B proof), then the sector is restored. Nothing else (enemies,
	# world, UI) is touched.
	var proved := 0
	for enemy in crowd:
		if not is_instance_valid(enemy):
			continue
		var slot := int(service().call("slot_of", enemy))
		if slot < 0:
			continue
		var zone: Sprite3D = service().call("zone_sprite", slot)
		var label := "density %s held slot %d (%s)" % [size_tag, slot, String((enemy.get("melee") as Resource).get("profile"))]
		check(zone != null and zone.visible, "%s: its ground sector is flagged visible" % label)
		if zone == null or not zone.visible or shown == null:
			continue
		var reach := float((enemy.get("melee") as Resource).get("reach"))
		var aim: Vector3 = (enemy.get("melee_combo") as RefCounted).get("aim")
		var origin := enemy.global_position
		var box := screen_box([origin + aim * reach * 0.5, origin + aim * reach, origin + aim.rotated(Vector3.UP, 0.4) * reach,
			origin + aim.rotated(Vector3.UP, -0.4) * reach], size_value)
		await ab_proof(label + " sector pixels", zone, shown, box, size_value)
		proved += 1
	if rendering():
		check(proved == held, "density %s: every held warning got its own pixel A/B proof (%d of %d)" % [size_tag, proved, held])
	paused = false


func _cancel(size_value: Vector2i, size_tag: String) -> void:
	arena = await new_arena()
	var direction := clear_direction(3.0)
	var enemy := spawn(String((PROFILES[2] as Array)[1]), direction * 2.4)
	var windup_ok := await wait_phase(enemy, P_WINDUP, 4.0)
	check(windup_ok and int(service().call("visible_parts")) >= 1, "cancel %s: a Tank warning is shown" % size_tag)
	arena.combat.cancel_hostile_for_travel()
	paused = true
	check(int(service().call("visible_parts")) == 0 and int(service().call("held_count")) == 0,
		"cancel %s: the travel clear leaves no warning part and no slot" % size_tag)
	check(phase_of(enemy) != P_WINDUP and phase_of(enemy) != P_ACTIVE, "cancel %s: the attack ended" % size_tag)
	await capture("cancel-%s" % size_tag, size_value, {"phase": "cancelled"})
	paused = false
