extends SceneTree

# ---------------------------------------------------------------------------
# ENEMY SPECIALISTS PIXEL visual fixture (specialist pixel-art pass): captures of the REAL
# arena, camera, render pipeline and REAL spawned Jackals, Carrion Vultures and
# Burrowing Scorpions in their real phases. No mock art. The tree is PAUSED
# for every still; time advances only through production clocks:
#   step(n)   exactly n PLAYING iterations (CLOCK HANDSHAKE of the Reaper
#             visual fixture), audited against the SUBJECT enemy's renderer
#             clock (its physics) and Arena.elapsed_time (process); the only
#             exception is a PRE-SUBJECT warmup (fresh arena settle, far-origin
#             placement settle, before any enemy exists), audited separately on
#             Arena.elapsed_time; operational unmeasured steps fail
# Before every PNG the capture's enemy id, real state, fixed centre / lane
# snapshot, exact radius / width / length and the ground phase the material
# really holds are asserted.
#
# PIXEL PROOFS (rendered frames, real renderer only; logical viewport points
# map into the PHYSICAL PNG through root.get_stretch_transform())
#   ground   SLOT-HIDDEN DIFFERENCE with the tree paused: the actual frame, a
#            reference with ONLY the subject ground slot's node hidden (actors,
#            hazards and all other FX stay), then the slot restored and the
#            frame re-captured (state, uniforms, clocks, visibility and PNG
#            size asserted; pixels that differ between the two actual frames
#            are unstable and skipped). Rim cells (the shader's own COVER RULE
#            mirror) must be CHANGED by this slot and show the phase colour
#            (WARNING danger red / ACTIVE + COMMITTED hot); a REMNANT must be
#            drawn (changed cells) and show no danger colour; NO pixel of the
#            slot plane's screen rectangle may change beyond the documented
#            cover bound (pixel centre -> ground ray, 1.5 px slack). Ground
#            samples are skipped only where something is really drawn in front
#            (the occluded() body-part / billboard rays and opaque upright FX
#            texels; prisms / spheres use their conservative primitive AABB).
#   upright  every drawn instance of every specialist MultiMesh READ BACK, its
#            atlas cell decoded (rounded UV x atlas size), each opaque texel
#            tested only if NOT depth-occluded: an exact ray toward the camera
#            against every visible body part box of every enemy (their current
#            transforms), the player's billboard, and every OTHER read-back
#            upright texel nearer the camera (an equal-depth overlap is a GPU
#            tie and is not asserted); texels drawn IN FRONT are tested. No
#            opaque-texel-count threshold: >= 70 % of the truly visible texels
#            AND of the wanted kind's texels (>= 6) match their own atlas
#            colour (tolerance 0.09).
#
# PER WINDOW SIZE (1280x720 and 640x480, WINDOWED, exact PNG size asserted)
#   jackal-warning, jackal-start, jackal-midcharge, jackal-recovery-wallstop
#   vulture-warning, vulture-middive, vulture-strike, vulture-recover
#   scorpion-burrow, -tunnel, -warning, -emerge, -windup, -strike, -recover,
#   scorpion-safetyfallback
#   combined: ACTIVE lava (slam + pulses) and poison, Cure and Shard drops, the
#   player, plus a live Jackal TELEGRAPH / CHARGE lane, Vulture WARNING and
#   Scorpion WARNING at ONE measured instant, staged from the real durations
#   around the Scorpion's real WARNING window (see _combined)
# SEQUENCE (1280x720): seq-000.. every 5 physics steps (12 fps, measured): a
#   Jackal telegraph -> charge -> recovery and a Vulture warning -> dive ->
#   strike -> remnant
# FAR ORIGIN (1280x720): farorigin-pos / -neg beyond the old +-2048 m box: every
#   READ-BACK quad corner inside its view's local custom_aabb; the circle node
#   bounds enclose the exact strike circle
# LOAD (1280x720, fixed 20 s, INFORMATION ONLY): 6 Jackals, 2 Vultures and 3
#   Scorpions (the data max_alive) re-armed every second under lava / poison:
#   frame-time p50/p95/p99, draw-call peak, instance occupancy, dropped
#   decoration; the attack caps (charge group, SpecialistAttackBudget) and the
#   renderer budgets are asserted. Not an FPS promise.
#
#   REAL RENDERER REQUIRED (headless: no captures; the suite FAILS with an
#   explicit "UNSUPPORTED" line rather than passing).
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 \
#       --script res://tests/visual/enemy_specialists_pixel_visual.gd [-- --out=<absolute folder>]
#   (Compatibility: add --rendering-method gl_compatibility)
# Prints "SECTION", "CAPTURE", "info:" and
# "ENEMY SPECIALISTS PIXEL VISUAL captures=N checks=N failures=M sections=K/K".
# Fixture staging (also in the manifest): immune player, spawning off,
# screen gates forced on for the posed enemies, cooldown / circle delay skipped
# (debug_ready_attack and the Jackal equivalent), a test wall, the forced
# hidden-time value for the safety exit, hazards requested at staged ticks,
# debug placement of the player for the far-origin stills.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Art := preload("res://scripts/presentation/enemy_specialist_pixel_art.gd")
const Fx := preload("res://scripts/presentation/enemy_specialist_pixel_fx.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const JACKAL := "res://data/enemies/jackal.tres"
const VULTURE := "res://data/enemies/carrion_vulture.tres"
const SCORPION := "res://data/enemies/burrowing_scorpion.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const SLAM := "res://data/hazards/boss_slam.tres"
const PULSE := "res://data/hazards/boss_pulse.tres"
const OUTPUT := "enemy_specialists_pixel_visual"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SEQUENCE_FRAMES := 24
const SEQUENCE_STEPS := 5
const LOAD_SECONDS := 20.0
const CLOCK_TOLERANCE := 0.0001
const COLOR_TOLERANCE := 0.09
const OLD_CULL_EXTENT := 2048.0
const FAR_TARGETS := {"farorigin-pos": Vector3(5216.0, 0.0, 3104.0), "farorigin-neg": Vector3(-6304.0, 0.0, -4720.0)}
# Slot-hidden DIFFERENCE proof (8-bit channels): a pixel is STABLE when the two
# captures of the unchanged layout agree within STABLE_TOLERANCE, CHANGED by
# the subject slot when the actual and slot-hidden frames differ by more than
# CHANGE_TOLERANCE. FX_TIE: equal-depth upright quads (metres) are a GPU-order
# tie, never asserted.
const STABLE_TOLERANCE := 0.02
const CHANGE_TOLERANCE := 0.03
const FX_TIE := 0.001

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
# Lower bounds counted from the source for both sizes, reachable headless
# (each capture adds its size / mapping checks only when rendering):
# per size jackal 13, vulture 13, scorpion 20, combined 5; once sequence 4,
# farorigin 2 x 4 + 1, load 6.
var section_minimums := {"jackal": 26, "vulture": 26, "scorpion": 40, "combined": 10, "sequence": 4, "farorigin": 9, "load": 6}
# Fixture geometry that may hide an upright texel (the drawn test wall).
var occluders: Array[MeshInstance3D] = []
var body_images := {}
var manifest: Array = []
var clock_audit := {"calls": 0, "ticks": 0, "mismatches": 0, "unmeasured": 0, "worst_physics_error_s": 0.0,
	"worst_process_error_s": 0.0, "warmup_calls": 0, "warmup_ticks": 0, "warmup_unmeasured": 0}
var clock_failures: Array = []
var _audit_mark := 0
var _unmeasured_mark := 0
var last_image: Image = null
var subject: Node = null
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
	# Live controller events can move the hero out of the staged attacks.
	# end_debug_lease restores the game's bindings after the captures.
	for action: StringName in gi.MOVE_ACTIONS + gi.AIM_ACTIONS + gi.GAMEPLAY_ACTIONS:
		if InputMap.has_action(action):
			Input.action_release(action)
			InputMap.action_erase_events(action)
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	print("info: renderer method=%s adapter=%s display=%s physics_ticks=%d" % [RenderingServer.get_current_rendering_method(),
		RenderingServer.get_video_adapter_name(), DisplayServer.get_name(), Engine.physics_ticks_per_second])
	if not rendering():
		print("ENEMY SPECIALISTS PIXEL VISUAL UNSUPPORTED MODE headless: no stills, no MultiMesh read-backs (real renderer required)")
	for size_value: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
		var tag := "%dx%d" % [size_value.x, size_value.y]
		begin("jackal")
		var settled := await set_window(size_value)
		check(not rendering() or settled, "%s: the window settled (windowed)" % tag)
		await _jackal(size_value, tag)
		begin("vulture")
		await _vulture(size_value, tag)
		begin("scorpion")
		await _scorpion(size_value, tag)
		begin("combined")
		await _combined(size_value, tag)
	begin("sequence")
	await set_window(Vector2i(1280, 720))
	await _sequence(Vector2i(1280, 720))
	begin("farorigin")
	await _far_origin(Vector2i(1280, 720))
	begin("load")
	await _load_case()
	print("info: clock audit %s" % str(clock_audit))
	_write_manifest()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_map_id = &"desert_dunes"
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	if not rendering():
		failures += 1
		print("FAIL: UNSUPPORTED headless run (no stills, no read-backs); rerun with a real renderer")
	var complete := 0
	for section_name: String in section_minimums:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(section_minimums[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(section_minimums[section_name])])
		else:
			complete += 1
	print("ENEMY SPECIALISTS PIXEL VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures, complete,
		section_minimums.size()])
	quit(0 if failures == 0 and complete == section_minimums.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


# ----------------------------------------------------------------- arena --

func new_arena(seed_value: int) -> Node:
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease()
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
	subject = null
	occluders.clear()
	# Pre-subject warmup (no subject enemy exists yet; audited on elapsed_time).
	await step(2, true)
	return arena


func spawn(arena: Node, path: String, offset: Vector3, posed: bool = true) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(path) as EnemyDefinition, {}, arena.player.global_position + offset)
	if enemy != null and posed:
		enemy.set("screen_check_override", 1)
	return enemy


func ready_attack(enemy: Node) -> void:
	# Fixture: skip only the cooldown and the circling delay (every fairness
	# gate still applies).
	if enemy.has_method("debug_ready_attack"):
		enemy.call("debug_ready_attack")
	else:
		enemy.set("cooldown_remaining", 0.0)
		enemy.set("circle_duration", 0.0)


func fx_of(enemy: Node) -> Fx:
	return enemy.get("pixel_fx") as Fx if is_instance_valid(enemy) else null


func state_name(enemy: Node) -> String:
	if not is_instance_valid(enemy):
		return "freed"
	if enemy.has_method("get_specialist_state_name"):
		return String(enemy.call("get_specialist_state_name"))
	var table: Dictionary = enemy.get_script().get_script_constant_map()["JackalState"]
	for key: Variant in table:
		if int(table[key]) == int(enemy.get("state")):
			return String(key)
	return "?"


func clocks() -> Dictionary:
	var scene := current_scene
	if scene == null or not ("elapsed_time" in scene) or not is_instance_valid(subject):
		return {}
	var fx := fx_of(subject)
	if fx == null:
		return {}
	return {"physics_s": fx.clock(), "process_s": float(scene.get("elapsed_time"))}


func process_clock() -> Dictionary:
	var scene := current_scene
	if scene == null or not ("elapsed_time" in scene):
		return {}
	return {"process_s": float(scene.get("elapsed_time"))}


func step(count: int, warmup: bool = false) -> void:
	# Exactly `count` PLAYING iterations (see CLOCK HANDSHAKE). warmup = a
	# PRE-SUBJECT step (fresh arena settle / debug placement before any subject
	# enemy exists): audited separately on Arena.elapsed_time only. Once a
	# subject exists every step is OPERATIONAL and must be measured on both
	# clocks (an unmeasured operational step fails check_clock).
	if count <= 0:
		return
	var pre_subject := warmup and not is_instance_valid(subject)
	var before := process_clock() if pre_subject else clocks()
	paused = true
	await physics_frame
	paused = false
	for index in range(count):
		await physics_frame
	paused = true
	if pre_subject:
		_audit_warmup(count, before, process_clock())
	else:
		_audit(count, before, clocks())


func _audit_warmup(count: int, before: Dictionary, after: Dictionary) -> void:
	clock_audit["warmup_calls"] = int(clock_audit["warmup_calls"]) + 1
	clock_audit["warmup_ticks"] = int(clock_audit["warmup_ticks"]) + count
	if before.is_empty() or after.is_empty():
		clock_audit["warmup_unmeasured"] = int(clock_audit["warmup_unmeasured"]) + 1
		return
	var process_error := float(after["process_s"]) - float(before["process_s"]) - float(count) / float(Engine.physics_ticks_per_second)
	clock_audit["worst_process_error_s"] = maxf(float(clock_audit["worst_process_error_s"]), absf(process_error))
	if absf(process_error) > CLOCK_TOLERANCE:
		clock_audit["mismatches"] = int(clock_audit["mismatches"]) + 1
		if clock_failures.size() < 16:
			clock_failures.append({"section": section, "warmup": true, "requested_steps": count,
				"process_delta_s": float(count) / float(Engine.physics_ticks_per_second) + process_error})


func _audit(count: int, before: Dictionary, after: Dictionary) -> void:
	clock_audit["calls"] = int(clock_audit["calls"]) + 1
	clock_audit["ticks"] = int(clock_audit["ticks"]) + count
	if before.is_empty() or after.is_empty():
		clock_audit["unmeasured"] = int(clock_audit["unmeasured"]) + 1
		return
	var want := float(count) / float(Engine.physics_ticks_per_second)
	var physics_error := float(after["physics_s"]) - float(before["physics_s"]) - want
	var process_error := float(after["process_s"]) - float(before["process_s"]) - want
	clock_audit["worst_physics_error_s"] = maxf(float(clock_audit["worst_physics_error_s"]), absf(physics_error))
	clock_audit["worst_process_error_s"] = maxf(float(clock_audit["worst_process_error_s"]), absf(process_error))
	if absf(physics_error) > CLOCK_TOLERANCE or absf(process_error) > CLOCK_TOLERANCE:
		clock_audit["mismatches"] = int(clock_audit["mismatches"]) + 1
		if clock_failures.size() < 16:
			clock_failures.append({"section": section, "requested_steps": count, "physics_delta_s": want + physics_error,
				"process_delta_s": want + process_error})


func check_clock(label: String) -> void:
	var fresh := int(clock_audit["mismatches"]) - _audit_mark
	_audit_mark = int(clock_audit["mismatches"])
	var fresh_unmeasured := int(clock_audit["unmeasured"]) - _unmeasured_mark
	_unmeasured_mark = int(clock_audit["unmeasured"])
	check(fresh == 0 and fresh_unmeasured == 0 and int(clock_audit["warmup_unmeasured"]) == 0,
		"%s: every operational step(n) was measured (%d new unmeasured) and advanced exactly n/60 s on the subject's renderer clock and Arena.elapsed_time (%d new mismatches, worst %.5f / %.5f s; pre-subject warmup %d calls on elapsed_time; needs --fixed-fps 60 --max-fps 60) %s"
		% [label, fresh_unmeasured, fresh, float(clock_audit["worst_physics_error_s"]), float(clock_audit["worst_process_error_s"]),
		int(clock_audit["warmup_calls"]), str(clock_failures.slice(maxi(0, clock_failures.size() - 2)))])


func step_until(condition: Callable, max_steps: int) -> bool:
	for index in range(max_steps):
		if bool(condition.call()):
			return true
		await step(1)
	return bool(condition.call())


func until_state(enemy: Node, wanted: String, max_steps: int) -> bool:
	return await step_until(func() -> bool: return state_name(enemy) == wanted, max_steps)


# --------------------------------------------------------------- capture --

func capture(file_name: String, expected: Vector2i, note: String = "", extra: Dictionary = {}) -> void:
	# The tree is paused; every specialist renderer re-syncs its buffer, then
	# the next drawn frame is grabbed and its real size asserted.
	last_image = null
	_refresh_all()
	await frames(3)
	print("CAPTURE ", file_name)
	var entry := {"file": file_name + ".png", "size": "%dx%d" % [expected.x, expected.y], "kind": "actual-layout",
		"renderer": RenderingServer.get_current_rendering_method(), "clock": clocks(), "specialists": specialist_summary(),
		"draw_calls": int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))}
	if not note.is_empty():
		entry["note"] = note
	for key: Variant in extra:
		entry[key] = extra[key]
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
	check(image != null and image.get_size() == expected, "%s: the capture is really %dx%d (got %s)" % [file_name, expected.x,
		expected.y, str(image.get_size()) if image != null else "none"])
	if image == null or image.get_size() != expected:
		return
	image.save_png(valid_path)
	captures += 1
	var logical := root.get_visible_rect()
	var mapped := Rect2(logical_to_image() * logical.position, Vector2.ZERO).expand(logical_to_image() * logical.end)
	var mapping_ok := mapped.position.distance_to(Vector2.ZERO) <= 1.0 and mapped.end.distance_to(Vector2(expected)) <= 1.0
	entry["logical_rect"] = str(logical)
	entry["mapped_rect"] = str(mapped)
	check(mapping_ok, "%s: the logical viewport %s maps onto the %dx%d PNG (%s)" % [file_name, str(logical), expected.x,
		expected.y, str(mapped)])
	last_image = image if mapping_ok else null


func _refresh_all() -> void:
	for node: Node in get_nodes_in_group(Fx.GROUP):
		(node as Fx).refresh()


func specialist_summary() -> Array:
	var result: Array = []
	for node: Node in get_nodes_in_group(Fx.GROUP):
		var fx := node as Fx
		var owner_node := fx.get_parent()
		var ground := fx.ground()
		var slots := {}
		for slot: String in ground:
			var data: Dictionary = ground[slot]
			slots[slot] = {"visible": data["visible"], "phase": data["phase"], "progress": snappedf(float(data["progress"]), 0.001)}
		result.append({"id": String((owner_node.get("definition") as EnemyDefinition).id) if owner_node != null else "",
			"state": state_name(owner_node), "ground": slots, "records": fx.records().size(), "drawn": fx.drawn_instances})
	return result


func logical_to_image() -> Transform2D:
	# Camera3D.unproject_position works in the root viewport's LOGICAL
	# coordinates (stretch canvas_items, base 1280x720, aspect expand); the
	# captured image is the PHYSICAL framebuffer. The root's own stretch
	# transform maps one onto the other.
	return root.get_stretch_transform()


func on_screen(camera: Camera3D, point: Vector3) -> bool:
	return not camera.is_position_behind(point) and root.get_visible_rect().has_point(camera.unproject_position(point))


func pixel_at(image: Image, camera: Camera3D, point: Vector3) -> Color:
	var physical := logical_to_image() * camera.unproject_position(point)
	return image.get_pixel(clampi(floori(physical.x), 0, image.get_width() - 1), clampi(floori(physical.y), 0, image.get_height() - 1))


# ---------------------------------------------------------- ground proofs --

func danger(color: Color) -> bool:
	# Warm danger reds / oranges of the three ground palettes (never the sand
	# ground, never the friendly gold: its green is too high).
	return color.r >= 0.55 and color.r - color.g >= 0.25 and color.r - color.b >= 0.35


func hot(color: Color) -> bool:
	# The pale hot rim. ALONE this also matches light desert sand, so it is only
	# ever used together with the slot-hidden DIFFERENCE (the pixel must really
	# have been changed by this slot).
	return color.r >= 0.88 and color.g >= 0.6 and color.r - color.b >= 0.25


func channel_delta(a: Color, b: Color) -> float:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))


func ground_hidden(arena: Node, camera: Camera3D, point: Vector3, layers: Array) -> bool:
	# A GROUND sample is hidden only by something really drawn in front of it:
	# the ray from the point toward the camera hits a visible body part box of
	# an enemy (current transforms; box parts exact, prisms / spheres their
	# conservative primitive AABB), an opaque body texel, the player's billboard, the
	# fixture wall, or an opaque upright FX texel (read-back instances).
	return occluded(arena, camera, point) or fx_cover(point, layers, null, -1) != 0


func image_px(image: Image, physical: Vector2) -> Color:
	return image.get_pixel(clampi(floori(physical.x), 0, image.get_width() - 1), clampi(floori(physical.y), 0, image.get_height() - 1))


func ground_hit(camera: Camera3D, physical: Vector2, height: float) -> Vector3:
	# The ground point (plane y = height) seen at a PHYSICAL pixel position.
	var logical := logical_to_image().affine_inverse() * physical
	var origin := camera.project_ray_origin(logical)
	var normal := camera.project_ray_normal(logical)
	if absf(normal.y) < 0.000001:
		return Vector3.INF
	return origin + normal * ((height - origin.y) / normal.y)


func slot_local(entry: Dictionary, world: Vector3) -> Vector2:
	# Inverse of slot_world(): the shader's local metres of a world point.
	var placed: Transform3D = entry["transform"]
	var half: Vector2 = entry["half_size"]
	var local := placed.affine_inverse() * world
	return Vector2(local.x * 2.0 * half.x, local.z * 2.0 * half.y)


func lane_rows(entry: Dictionary) -> int:
	var rows := 0
	while Art.covered_lane(Vector2i(0, rows), float(entry["half_width"]), float(entry["length"])):
		rows += 1
	return rows


func within_bound(entry: Dictionary, lane: bool, local_m: Vector2, slack: float, rows: int) -> bool:
	# The documented COVER bound (Art): circle radius + COVER_MAX_CIRCLE; lane
	# its centred columns across and its drawn rows along (< length + 0.1 m).
	if lane:
		var length := float(entry["length"])
		var columns := Art.lane_columns(float(entry["half_width"]))
		var along := length * 0.5 - local_m.y
		return absf(local_m.x) <= float(columns) * Art.CELL_SIZE * 0.5 + slack and along >= -slack \
			and along <= float(rows) * Art.CELL_SIZE + slack
	return local_m.length() <= float(entry["radius"]) + Art.COVER_MAX_CIRCLE + slack


func slot_world(entry: Dictionary, local_m: Vector2) -> Vector3:
	# The shader's own mapping: local metres = VERTEX.xz * half_size * 2.
	var placed: Transform3D = entry["transform"]
	var half: Vector2 = entry["half_size"]
	return placed * Vector3(local_m.x / (2.0 * half.x), 0.0, local_m.y / (2.0 * half.y))


func ground_samples(entry: Dictionary, lane: bool) -> Dictionary:
	# Rim cells (the second ring, inside the outline), every drawn cell centre
	# and points just beyond the documented cover bound, in slot metres.
	var rim: Array[Vector2] = []
	var cells: Array[Vector2] = []
	var beyond: Array[Vector2] = []
	if lane:
		var half_width := float(entry["half_width"])
		var length := float(entry["length"])
		var columns := Art.lane_columns(half_width)
		var rows := ceili(length / Art.CELL_SIZE) + 1
		var drawn := func(c: Vector2i) -> bool: return Art.covered_lane(c, half_width, length)
		for row in range(rows):
			for col in range(columns):
				var c := Vector2i(col, row)
				if not bool(drawn.call(c)):
					continue
				var local := Vector2((float(col) + 0.5) * Art.CELL_SIZE - float(columns) * Art.CELL_SIZE * 0.5,
					length * 0.5 - (float(row) + 0.5) * Art.CELL_SIZE)
				cells.append(local)
				if _is_rim(c, drawn):
					rim.append(local)
		for index in range(12):
			var along := length * (float(index) + 0.5) / 12.0
			for side: float in [-1.0, 1.0]:
				beyond.append(Vector2(side * (float(columns) * Art.CELL_SIZE * 0.5 + 0.18), length * 0.5 - along))
		for index in range(5):
			var across := half_width * (float(index) / 2.0 - 1.0)
			beyond.append(Vector2(across, length * 0.5 - (length + Art.COVER_MAX_LANE_END + 0.18)))
			beyond.append(Vector2(across, length * 0.5 + 0.18))
	else:
		var radius := float(entry["radius"])
		var span := ceili(radius / Art.CELL_SIZE) + 2
		var drawn := func(c: Vector2i) -> bool: return Art.covered_circle(c, radius)
		for cy in range(-span, span):
			for cx in range(-span, span):
				var c := Vector2i(cx, cy)
				if not bool(drawn.call(c)):
					continue
				var local := (Vector2(c) + Vector2(0.5, 0.5)) * Art.CELL_SIZE
				cells.append(local)
				if _is_rim(c, drawn):
					rim.append(local)
		for index in range(32):
			var angle := TAU * float(index) / 32.0
			beyond.append(Vector2(cos(angle), sin(angle)) * (radius + Art.COVER_MAX_CIRCLE + 0.18))
	return {"rim": rim, "cells": cells, "beyond": beyond}


func _is_rim(c: Vector2i, drawn: Callable) -> bool:
	for offset: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		if not bool(drawn.call(c + offset)):
			return false
	for offset: Vector2i in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2)]:
		if not bool(drawn.call(c + offset)):
			return true
	return false


func ground_proof(arena: Node, enemy: Node, slot: String, label: String) -> void:
	# Phase-aware pixel proof of one live ground slot (see PIXEL PROOFS).
	if not rendering() or last_image == null:
		check(not rendering(), "%s: a rendered frame exists for the ground proof" % label)
		return
	# SLOT-HIDDEN DIFFERENCE: the tree is paused (models, clocks, actors, every
	# hazard and every other FX frozen). Frame A = the captured actual layout;
	# frame R = the same frame with ONLY this ground slot's node hidden; the
	# node is restored and frame B re-captured. A pixel counts only if STABLE
	# (A == B); it was CHANGED by this slot if B != R. Inside: the rim cells
	# must be changed AND show the phase palette; beyond the documented bound:
	# NO changed pixel anywhere in the slot plane's screen rectangle (nothing
	# outside its own mesh can be changed by hiding it).
	var fx := fx_of(enemy)
	if fx == null:
		check(false, "%s: the subject enemy and its renderer exist for the ground proof" % label)
		return
	var node := fx.lane_node() if slot == "lane" else fx.circle_node()
	var entry: Dictionary = fx.ground().get(slot, {})
	var camera: Camera3D = arena.camera
	var phase := int(entry.get("phase", -1))
	var actual := last_image
	var expected := actual.get_size()
	var before_entry := entry.duplicate(true)
	var before_fx_clock := fx.clock()
	var before_elapsed := float(current_scene.get("elapsed_time"))
	var before_state := state_name(enemy)
	var before_visible := node != null and node.visible
	var before_paused := paused
	var reference: Image = null
	var again: Image = null
	if node != null:
		node.visible = false
		_refresh_all()
		await frames(3)
		await RenderingServer.frame_post_draw
		reference = root.get_texture().get_image()
		node.visible = before_visible
		_refresh_all()
		await frames(3)
		await RenderingServer.frame_post_draw
		again = root.get_texture().get_image()
	var restored: bool = node != null and node.visible == before_visible and paused == before_paused \
		and fx.ground().get(slot, {}) == before_entry and fx.clock() == before_fx_clock \
		and float(current_scene.get("elapsed_time")) == before_elapsed and state_name(enemy) == before_state
	var dims_ok := reference != null and again != null and reference.get_size() == expected and again.get_size() == expected \
		and expected == window_size()
	if dims_ok:
		reference.save_png(Paths.output_file(OUTPUT, label + "-slot-hidden.png"))
	var identical := dims_ok and again.get_data() == actual.get_data()
	manifest.append({"file": label + "-slot-hidden.png", "kind": "reference-slot-hidden", "subject_slot": slot,
		"size": "%dx%d" % [expected.x, expected.y], "actual_recapture_identical": identical})
	check(restored and dims_ok and phase != Art.PHASE_HIDDEN,
		"%s: slot-hidden reference %s and re-capture are real %dx%d PNG frames; slot visibility, ground uniforms, renderer clock %.4f, Arena.elapsed_time and %s state fully restored (phase %d)"
		% [label, str(reference.get_size()) if reference != null else "none", expected.x, expected.y, before_fx_clock, before_state, phase])
	if not dims_ok or phase == Art.PHASE_HIDDEN:
		return
	var lane := slot == "lane"
	var layers := upright_layers()
	var samples := ground_samples(entry, lane)
	var tested := 0
	var matched := 0
	var changed_inside := 0
	var hidden := 0
	var unstable := 0
	var source: Array[Vector2] = samples["cells"] if phase == Art.PHASE_REMNANT else samples["rim"]
	var stride := maxi(1, floori(float(source.size()) / 64.0))
	for index in range(0, source.size(), stride):
		var point := slot_world(entry, source[index])
		if not on_screen(camera, point):
			continue
		if ground_hidden(arena, camera, point, layers):
			hidden += 1
			continue
		var physical := logical_to_image() * camera.unproject_position(point)
		var seen := image_px(actual, physical)
		if channel_delta(seen, image_px(again, physical)) > STABLE_TOLERANCE:
			unstable += 1
			continue
		tested += 1
		var changed := channel_delta(image_px(again, physical), image_px(reference, physical)) > CHANGE_TOLERANCE
		if changed:
			changed_inside += 1
		if phase == Art.PHASE_REMNANT:
			matched += 0 if danger(seen) else 1
		elif changed and (hot(seen) if phase == Art.PHASE_ACTIVE or phase == Art.PHASE_COMMITTED else danger(seen)):
			matched += 1
	# Every pixel of the slot plane's screen rectangle (+2 px): a changed pixel
	# must map (pixel centre -> ground ray) inside the documented bound.
	var placed: Transform3D = entry["transform"]
	var rect := Rect2()
	var first := true
	for corner: Vector3 in [Vector3(-0.5, 0.0, -0.5), Vector3(0.5, 0.0, -0.5), Vector3(-0.5, 0.0, 0.5), Vector3(0.5, 0.0, 0.5)]:
		var screen := logical_to_image() * camera.unproject_position(placed * corner)
		rect = Rect2(screen, Vector2.ZERO) if first else rect.expand(screen)
		first = false
	rect = rect.grow(2.0).intersection(Rect2(Vector2.ZERO, Vector2(expected)))
	var height := placed.origin.y
	var mid := rect.get_center()
	var slack := 1.5 * maxf(ground_hit(camera, mid, height).distance_to(ground_hit(camera, mid + Vector2(1.0, 0.0), height)),
		ground_hit(camera, mid, height).distance_to(ground_hit(camera, mid + Vector2(0.0, 1.0), height)))
	var rows := lane_rows(entry) if lane else 0
	var window_changed := 0
	var window_unstable := 0
	var outside_changed := 0
	var outside_examples: Array[String] = []
	for py in range(floori(rect.position.y), ceili(rect.end.y)):
		for px in range(floori(rect.position.x), ceili(rect.end.x)):
			var a := actual.get_pixel(px, py)
			var b := again.get_pixel(px, py)
			if channel_delta(a, b) > STABLE_TOLERANCE:
				window_unstable += 1
				continue
			if channel_delta(b, reference.get_pixel(px, py)) <= CHANGE_TOLERANCE:
				continue
			window_changed += 1
			var local_m := slot_local(entry, ground_hit(camera, Vector2(float(px) + 0.5, float(py) + 0.5), height))
			if not within_bound(entry, lane, local_m, slack, rows):
				outside_changed += 1
				if outside_examples.size() < 4:
					outside_examples.append("px(%d,%d) local(%.3f, %.3f)" % [px, py, local_m.x, local_m.y])
	var beyond_tested := 0
	var beyond_changed := 0
	for local: Vector2 in samples["beyond"]:
		var point := slot_world(entry, local)
		if not on_screen(camera, point):
			continue
		var physical := logical_to_image() * camera.unproject_position(point)
		if channel_delta(image_px(actual, physical), image_px(again, physical)) > STABLE_TOLERANCE:
			continue
		beyond_tested += 1
		if channel_delta(image_px(again, physical), image_px(reference, physical)) > CHANGE_TOLERANCE:
			beyond_changed += 1
	print("info: %s ground[%s] phase=%d tested=%d matched=%d changed=%d hidden=%d unstable=%d | window %s px changed=%d unstable=%d outside_bound=%d %s slack=%.3f m | beyond samples=%d changed=%d | recapture identical=%s"
		% [label, slot, phase, tested, matched, changed_inside, hidden, unstable, str(rect.size), window_changed, window_unstable,
		outside_changed, str(outside_examples), slack, beyond_tested, beyond_changed, str(identical)])
	var inside_ok := float(matched) >= 0.8 * float(tested)
	if phase == Art.PHASE_REMNANT:
		inside_ok = float(matched) >= 0.95 * float(tested) and changed_inside >= 3
	check(tested >= 8 and inside_ok and outside_changed == 0 and beyond_changed == 0 and window_changed > 0,
		"%s: PIXEL PROOF %s phase %d: %d/%d %s (%d changed by this slot); %d changed pixels beyond the cover bound (%d beyond samples changed)"
		% [label, slot, phase, matched, tested, "cells harmless (no danger colour)" if phase == Art.PHASE_REMNANT
		else "rim cells changed by this slot into the phase colour", changed_inside, outside_changed, beyond_changed])


# --------------------------------------------------------- upright proofs --

func atlas_entries() -> Dictionary:
	var result := {}
	for kind: int in [Art.Kind.SCRATCH, Art.Kind.BURST, Art.Kind.MOUND, Art.Kind.PEBBLE, Art.Kind.CHIPS, Art.Kind.STING]:
		for frame in range(Art.frame_count(kind)):
			var entry := Art.cell(kind, frame)
			if entry.size() == 3:
				result[(entry[0] as Rect2i).position] = [kind, frame]
	return result


func upright_layers() -> Array:
	# Every drawn upright instance of every specialist renderer, READ BACK
	# (current transform, decoded atlas cell): the opaque FX texels that may
	# lie in front of a sample.
	var result: Array = []
	var atlas := Art.atlas_image()
	var atlas_size := Vector2(atlas.get_width(), atlas.get_height())
	var cells := atlas_entries()
	for node: Node in get_nodes_in_group(Fx.GROUP):
		var view := (node as Fx).view_node()
		if view == null or not view.is_visible_in_tree():
			continue
		var multimesh := view.multimesh
		for index in range(multimesh.visible_instance_count):
			var data := multimesh.get_instance_custom_data(index)
			var origin := Vector2i(roundi(data.r * atlas_size.x), roundi(data.g * atlas_size.y))
			var cell_size := Vector2i(roundi(data.b * atlas_size.x), roundi(data.a * atlas_size.y))
			if not cells.has(origin) or cell_size.x <= 0 or cell_size.y <= 0:
				continue
			result.append({"view": view, "index": index, "placed": view.global_transform * multimesh.get_instance_transform(index),
				"region": atlas.get_region(Rect2i(origin, cell_size)), "size": cell_size, "kind": int((cells[origin] as Array)[0])})
	return result


func fx_cover(world: Vector3, layers: Array, own_view: Node, own_index: int) -> int:
	# 0: no other opaque upright texel on this point's camera ray; 1: one lies
	# NEARER the camera (it really covers the point); 2: only an equal-depth
	# texel (a GPU-order tie, not asserted). Quads face the camera (basis z =
	# camera back, unit length), so local.z is the signed depth in metres and
	# local.xy the orthographic footprint of the ray.
	var result := 0
	for layer: Dictionary in layers:
		if layer["view"] == own_view and int(layer["index"]) == own_index:
			continue
		var local: Vector3 = (layer["placed"] as Transform3D).affine_inverse() * world
		if absf(local.x) > 0.5 or absf(local.y) > 0.5:
			continue
		var size: Vector2i = layer["size"]
		var tx := clampi(floori((local.x + 0.5) * float(size.x)), 0, size.x - 1)
		var ty := clampi(floori((0.5 - local.y) * float(size.y)), 0, size.y - 1)
		if (layer["region"] as Image).get_pixel(tx, ty).a < 0.5:
			continue
		if local.z < -FX_TIE:
			return 1
		if local.z <= FX_TIE:
			result = 2
	return result


func _ray_hits_box(part: MeshInstance3D, world: Vector3, toward: Vector3) -> bool:
	# Exact slab test of the ray world -> camera against the part's mesh box
	# in its CURRENT transform (box parts are exact; prisms / spheres use their
	# bounding box).
	var to_local := part.global_transform.affine_inverse()
	var origin := to_local * world
	var direction := to_local.basis * toward
	var box := part.get_aabb()
	var t_min := 0.0005
	var t_max := 1000.0
	for axis in range(3):
		var o := origin[axis]
		var d := direction[axis]
		var low := box.position[axis]
		var high := box.end[axis]
		if absf(d) < 0.000000001:
			if o < low or o > high:
				return false
			continue
		var t1 := (low - o) / d
		var t2 := (high - o) / d
		t_min = maxf(t_min, minf(t1, t2))
		t_max = minf(t_max, maxf(t1, t2))
		if t_min > t_max:
			return false
	return true


func _behind_sprite(sprite: SpriteBase3D, world: Vector3, camera: Camera3D) -> bool:
	if sprite.billboard == BaseMaterial3D.BILLBOARD_DISABLED:
		return false
	var texture: Texture2D = null
	if sprite is AnimatedSprite3D:
		var animated := sprite as AnimatedSprite3D
		if animated.sprite_frames != null:
			texture = animated.sprite_frames.get_frame_texture(animated.animation, animated.frame)
	elif sprite is Sprite3D:
		texture = (sprite as Sprite3D).texture
	if texture == null:
		return false
	var facing := camera.global_basis.orthonormalized()
	var scale := sprite.global_basis.get_scale()
	var half_size := texture.get_size() * sprite.pixel_size * 0.5 * Vector2(absf(scale.x), absf(scale.y))
	var center := sprite.global_position + (facing.x * sprite.offset.x + facing.y * sprite.offset.y) * sprite.pixel_size
	var relative := world - center
	return absf(relative.dot(facing.x)) <= half_size.x and absf(relative.dot(facing.y)) <= half_size.y \
		and relative.dot(facing.z) < 0.0


func _behind_body(sprite: Sprite3D, world: Vector3, camera: Camera3D) -> bool:
	# The atlas includes transparent gutters and other poses. Test only the
	# current cell at the centre of the physical pixel used by image_px().
	var basis := camera.global_basis.orthonormalized()
	var physical := (logical_to_image() * camera.unproject_position(world)).floor() + Vector2(0.5, 0.5)
	var point := ground_hit(camera, physical, world.y)
	var delta := point - sprite.global_position
	if delta.dot(basis.z) >= 0.0:
		return false
	var scale := sprite.global_basis.get_scale()
	var size := sprite.texture.get_size() / Vector2(sprite.hframes, sprite.vframes)
	var xy := Vector2(delta.dot(basis.x) / scale.x, delta.dot(basis.y) / scale.y) / sprite.pixel_size
	var texel := (size * 0.5 + (xy - sprite.offset) * Vector2(1, -1)).floor()
	if not Rect2(Vector2.ZERO, size).has_point(texel):
		return false
	if not body_images.has(sprite.texture):
		body_images[sprite.texture] = sprite.texture.get_image()
	var image: Image = body_images[sprite.texture]
	return image.get_pixelv(Vector2i(texel + Vector2(sprite.frame_coords) * size)).a >= 0.5


func occluded(arena: Node, camera: Camera3D, world: Vector3) -> bool:
	# DEPTH-AWARE: only a texel really BEHIND a drawn body part is skipped.
	var toward := camera.global_basis.z.normalized()
	for enemy: Node in arena.enemies.get_children():
		if not is_instance_valid(enemy) or not (enemy is Node3D) or not (enemy as Node3D).is_visible_in_tree():
			continue
		var sheet := enemy.get("_heavy_motion") as Node3D
		if sheet != null:
			var body := sheet.get_node("Body") as Sprite3D
			if body.is_visible_in_tree() and _behind_body(body, world, camera):
				return true
		for part: Node in enemy.find_children("*", "MeshInstance3D", true, false):
			var mesh_node := part as MeshInstance3D
			if not mesh_node.is_visible_in_tree() or mesh_node.mesh == null or mesh_node.mesh is PlaneMesh:
				continue
			if _ray_hits_box(mesh_node, world, toward):
				return true
	for part in occluders:
		if is_instance_valid(part) and part.is_visible_in_tree() and _ray_hits_box(part, world, toward):
			return true
	var hero: Node3D = arena.player
	for child: Node in hero.get_children():
		if child is SpriteBase3D and (child as SpriteBase3D).is_visible_in_tree() and _behind_sprite(child as SpriteBase3D, world, camera):
			return true
	return false


func upright_proof(arena: Node, fx: Fx, want_kind: int, label: String) -> void:
	if not rendering() or last_image == null:
		check(not rendering(), "%s: a rendered frame exists for the upright proof" % label)
		return
	var camera: Camera3D = arena.camera
	var view := fx.view_node()
	var multimesh := view.multimesh
	var atlas := Art.atlas_image()
	var atlas_size := Vector2(atlas.get_width(), atlas.get_height())
	var cells := atlas_entries()
	var kinds := {}
	var sampled := 0
	var matched := 0
	var undecoded := 0
	var hidden := 0
	# Other opaque upright texels (any renderer, any instance) in front of a
	# texel cover it; an equal-depth overlap is a GPU-order tie: both are
	# excluded instead of expecting two overlapping texels to be visible.
	var layers := upright_layers()
	var fx_covered := 0
	var tied := 0
	var want_sampled := 0
	var want_matched := 0
	for index in range(multimesh.visible_instance_count):
		var placed := view.global_transform * multimesh.get_instance_transform(index)
		var data := multimesh.get_instance_custom_data(index)
		var origin := Vector2i(roundi(data.r * atlas_size.x), roundi(data.g * atlas_size.y))
		var cell_size := Vector2i(roundi(data.b * atlas_size.x), roundi(data.a * atlas_size.y))
		if not cells.has(origin):
			undecoded += 1
			continue
		var key: Array = cells[origin]
		kinds[int(key[0])] = int(kinds.get(int(key[0]), 0)) + 1
		var region := atlas.get_region(Rect2i(origin, cell_size))
		for y in range(cell_size.y):
			for x in range(cell_size.x):
				var texel := region.get_pixel(x, y)
				if texel.a < 0.5:
					continue
				var local := Vector3((float(x) + 0.5) / float(cell_size.x) - 0.5, 0.5 - (float(y) + 0.5) / float(cell_size.y), 0.0)
				var world := placed * local
				if not on_screen(camera, world):
					continue
				if occluded(arena, camera, world):
					hidden += 1
					continue
				var cover := fx_cover(world, layers, view, index)
				if cover == 1:
					fx_covered += 1
					continue
				if cover == 2:
					tied += 1
					continue
				sampled += 1
				var seen := pixel_at(last_image, camera, world)
				var same := absf(seen.r - texel.r) <= COLOR_TOLERANCE and absf(seen.g - texel.g) <= COLOR_TOLERANCE \
					and absf(seen.b - texel.b) <= COLOR_TOLERANCE
				if same:
					matched += 1
				if int(key[0]) == want_kind:
					want_sampled += 1
					want_matched += 1 if same else 0
	print("info: %s upright instances=%d undecoded=%d kinds=%s sampled=%d matched=%d occluded=%d fx_covered=%d tied=%d want_kind=%d sampled=%d matched=%d"
		% [label, multimesh.visible_instance_count, undecoded, str(kinds), sampled, matched, hidden, fx_covered, tied, want_kind,
		want_sampled, want_matched])
	check(undecoded == 0 and int(kinds.get(want_kind, 0)) >= 1 and sampled >= 6 and float(matched) >= 0.7 * float(sampled)
		and want_sampled >= 6 and float(want_matched) >= 0.7 * float(want_sampled),
		"%s: PIXEL PROOF read-back instances decode to the atlas (kind %d present) and %d/%d truly visible texels show their own colour (kind %d: %d/%d)"
		% [label, want_kind, matched, sampled, want_kind, want_matched, want_sampled])


# ------------------------------------------------------------ state asserts --

func expect(enemy: Node, id: StringName, state: String, slot: String, phase: int, label: String) -> bool:
	# The capture's real enemy id, state and the ground phase its material holds.
	var ok := is_instance_valid(enemy) and (enemy.get("definition") as EnemyDefinition).id == id and state_name(enemy) == state
	var held := -1
	if ok and not slot.is_empty():
		var entry: Dictionary = fx_of(enemy).ground().get(slot, {})
		held = int(entry.get("phase", -1)) if bool(entry.get("visible", false)) else -1
		ok = held == phase
	check(ok, "%s: %s is in %s and its %s slot holds phase %d (got %s / %d)" % [label, String(id), state, slot, phase,
		state_name(enemy), held])
	return ok


func circle_matches(enemy: Node, label: String) -> void:
	var entry: Dictionary = fx_of(enemy).ground().get("circle", {})
	var center: Vector3 = enemy.get("strike_center")
	var radius := float(enemy.get("strike_radius"))
	var placed: Transform3D = entry.get("transform", Transform3D())
	check(float(entry.get("radius", -1.0)) == radius and Vector2(placed.origin.x - center.x, placed.origin.z - center.z).length() <= 0.0001,
		"%s: the circle is the fixed strike_center %s and the exact strike_radius %.3f" % [label, str(center.snappedf(0.01)), radius])


# ----------------------------------------------------------------- jackal --

func _jackal(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(8101)
	var jackal := spawn(arena, JACKAL, Vector3(5.1, 0.0, 2.3))
	subject = jackal
	ready_attack(jackal)
	await until_state(jackal, "TELEGRAPH", 360)
	await step(8)
	var attack: ChargeAttack = jackal.get("attack")
	var lane: Dictionary = fx_of(jackal).ground().get("lane", {})
	check(float(lane.get("half_width", 0.0)) == attack.lane_width * 0.5 and float(lane.get("length", 0.0)) == attack.charge_distance
		and float(lane.get("progress", 0.0)) > 0.0, "%s jackal: the lane holds the exact snapshot with a live fill (%.2f)" % [tag,
		float(lane.get("progress", 0.0))])
	if expect(jackal, &"jackal", "TELEGRAPH", "lane", Art.PHASE_WARNING, "jackal-warning-%s" % tag):
		await capture("jackal-warning-%s" % tag, size_value, "TELEGRAPH: full exact lane from entry, progressive fill")
		await ground_proof(arena, jackal, "lane", "jackal-warning-%s" % tag)
	await until_state(jackal, "CHARGE", 60)
	if expect(jackal, &"jackal", "CHARGE", "lane", Art.PHASE_COMMITTED, "jackal-start-%s" % tag):
		await capture("jackal-start-%s" % tag, size_value, "first real CHARGE step: the whole lane lit")
		await ground_proof(arena, jackal, "lane", "jackal-start-%s" % tag)
	await step(14)
	if expect(jackal, &"jackal", "CHARGE", "lane", Art.PHASE_COMMITTED, "jackal-midcharge-%s" % tag):
		check(fx_of(jackal).live_count(Art.Effect.SCRATCH) >= 1, "%s jackal: scratches on the travelled path" % tag)
		await capture("jackal-midcharge-%s" % tag, size_value, "mid charge: sand scratches on the actual travelled segments")
		upright_proof(arena, fx_of(jackal), Art.Kind.SCRATCH, "jackal-midcharge-%s" % tag)
	check_clock("%s jackal" % tag)
	# Wall stop: a static wall across the real lane.
	var walled := spawn(arena, JACKAL, Vector3(-4.6, 0.0, 3.1))
	subject = walled
	ready_attack(walled)
	await until_state(walled, "TELEGRAPH", 360)
	var origin: Vector3 = walled.get("charge_origin")
	var direction: Vector3 = walled.get("charge_direction")
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(5.0, 2.0, 0.4)
	shape.shape = box
	wall.add_child(shape)
	var wall_mesh := MeshInstance3D.new()
	var wall_box := BoxMesh.new()
	wall_box.size = box.size
	wall_mesh.mesh = wall_box
	wall.add_child(wall_mesh)
	arena.add_child(wall)
	occluders.append(wall_mesh)
	wall.global_transform = Transform3D(Basis(Vector3.UP, atan2(direction.x, direction.z)), origin + direction * 4.0 + Vector3.UP)
	await until_state(walled, "RECOVER", 120)
	var reached := Vector2(walled.global_position.x - origin.x, walled.global_position.z - origin.z).length()
	check(expect(walled, &"jackal", "RECOVER", "", -1, "jackal-recovery-wallstop-%s" % tag) and reached < 4.0
		and fx_of(walled).lane_phase() == Art.PHASE_HIDDEN and fx_of(walled).live_count(Art.Effect.SCRATCH) >= 1,
		"%s jackal: the wall stopped the charge at %.2f m; lane hidden; remnant scratches only on the travelled part" % [tag, reached])
	await capture("jackal-recovery-wallstop-%s" % tag, size_value, "RECOVER after a wall stop (a fixture wall, drawn as a box)")
	upright_proof(arena, fx_of(walled), Art.Kind.SCRATCH, "jackal-recovery-wallstop-%s" % tag)


# ---------------------------------------------------------------- vulture --

func _vulture(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(8202)
	var vulture := spawn(arena, VULTURE, Vector3(0.0, 0.0, -8.0))
	subject = vulture
	await until_state(vulture, "CIRCLE", 240)
	ready_attack(vulture)
	await until_state(vulture, "WARNING", 240)
	await step(30)
	if expect(vulture, &"carrion_vulture", "WARNING", "circle", Art.PHASE_WARNING, "vulture-warning-%s" % tag):
		circle_matches(vulture, "vulture-warning-%s" % tag)
		check(bool(vulture.call("is_lane_visible")), "%s vulture: the committed approach lane is shown" % tag)
		await capture("vulture-warning-%s" % tag, size_value, "WARNING: fixed circle, exact approach lane, aerial body above its shadow")
		await ground_proof(arena, vulture, "circle", "vulture-warning-%s" % tag)
	await until_state(vulture, "DIVE", 60)
	await step(maxi(1, floori(float(vulture.get("dive_seconds")) * 30.0)))
	expect(vulture, &"carrion_vulture", "DIVE", "circle", Art.PHASE_WARNING, "vulture-middive-%s" % tag)
	await capture("vulture-middive-%s" % tag, size_value, "mid dive: body lowered along the lane, shadow on the ground")
	await until_state(vulture, "STRIKE", 60)
	if expect(vulture, &"carrion_vulture", "STRIKE", "circle", Art.PHASE_ACTIVE, "vulture-strike-%s" % tag):
		check(int(fx_of(vulture).spawned[Art.Effect.BURST]) == 1, "%s vulture: ONE sand burst at the real landing" % tag)
		await capture("vulture-strike-%s" % tag, size_value, "first STRIKE step: active circle and the landing sand burst")
		await ground_proof(arena, vulture, "circle", "vulture-strike-%s" % tag)
		upright_proof(arena, fx_of(vulture), Art.Kind.BURST, "vulture-strike-%s" % tag)
	await until_state(vulture, "RECOVER", 30)
	expect(vulture, &"carrion_vulture", "RECOVER", "circle", Art.PHASE_REMNANT, "vulture-recover-%s" % tag)
	check(not bool(vulture.call("is_marker_visible")), "%s vulture: RECOVER shows no danger marker" % tag)
	await capture("vulture-recover-%s" % tag, size_value, "RECOVER: the harmless sand remnant, grounded body")
	await ground_proof(arena, vulture, "circle", "vulture-recover-%s" % tag)
	check_clock("%s vulture" % tag)


# --------------------------------------------------------------- scorpion --

func _scorpion(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(8303)
	var scorpion := spawn(arena, SCORPION, Vector3(0.0, 0.0, -6.5))
	subject = scorpion
	ready_attack(scorpion)
	await until_state(scorpion, "BURROW", 240)
	await step(18)
	if expect(scorpion, &"burrowing_scorpion", "BURROW", "circle", Art.PHASE_WARNING, "scorpion-burrow-%s" % tag):
		circle_matches(scorpion, "scorpion-burrow-%s" % tag)
		await capture("scorpion-burrow-%s" % tag, size_value, "BURROW: the fixed circle from the first moment, the body sinking")
		await ground_proof(arena, scorpion, "circle", "scorpion-burrow-%s" % tag)
	await until_state(scorpion, "TUNNEL", 60)
	await step(maxi(1, int(ceilf(float(scorpion.get("tunnel_seconds")) * 30.0))))
	if expect(scorpion, &"burrowing_scorpion", "TUNNEL", "circle", Art.PHASE_WARNING, "scorpion-tunnel-%s" % tag):
		check(bool(scorpion.call("is_trace_visible")), "%s scorpion: the pixel mound follows the hidden body" % tag)
		await capture("scorpion-tunnel-%s" % tag, size_value, "TUNNEL: pixel mound on the real position and a short pebble trail")
		upright_proof(arena, fx_of(scorpion), Art.Kind.MOUND, "scorpion-tunnel-%s" % tag)
	await until_state(scorpion, "WARNING", 120)
	await step(30)
	if expect(scorpion, &"burrowing_scorpion", "WARNING", "circle", Art.PHASE_WARNING, "scorpion-warning-%s" % tag):
		await capture("scorpion-warning-%s" % tag, size_value, "WARNING: the circle counts down, the mound shakes")
		await ground_proof(arena, scorpion, "circle", "scorpion-warning-%s" % tag)
	await until_state(scorpion, "EMERGE", 60)
	await step(2)
	if expect(scorpion, &"burrowing_scorpion", "EMERGE", "circle", Art.PHASE_WARNING, "scorpion-emerge-%s" % tag):
		check(not bool(scorpion.call("can_infect")) and int(fx_of(scorpion).spawned[Art.Effect.STING]) == 0,
			"%s scorpion: emergence is harmless and shows no sting" % tag)
		await capture("scorpion-emerge-%s" % tag, size_value, "EMERGE: coarse sand chips, harmless, the circle not yet active")
		upright_proof(arena, fx_of(scorpion), Art.Kind.CHIPS, "scorpion-emerge-%s" % tag)
	await until_state(scorpion, "WINDUP", 60)
	await step(10)
	expect(scorpion, &"burrowing_scorpion", "WINDUP", "circle", Art.PHASE_WARNING, "scorpion-windup-%s" % tag)
	await capture("scorpion-windup-%s" % tag, size_value, "WINDUP: tail cocked, full warning fill")
	await until_state(scorpion, "STRIKE", 60)
	if expect(scorpion, &"burrowing_scorpion", "STRIKE", "circle", Art.PHASE_ACTIVE, "scorpion-strike-%s" % tag):
		await capture("scorpion-strike-%s" % tag, size_value, "first STRIKE step: active circle and the sting cut")
		await ground_proof(arena, scorpion, "circle", "scorpion-strike-%s" % tag)
		upright_proof(arena, fx_of(scorpion), Art.Kind.STING, "scorpion-strike-%s" % tag)
	await until_state(scorpion, "RECOVER", 30)
	expect(scorpion, &"burrowing_scorpion", "RECOVER", "circle", Art.PHASE_REMNANT, "scorpion-recover-%s" % tag)
	await capture("scorpion-recover-%s" % tag, size_value, "RECOVER: harmless remnant, dazed body")
	await ground_proof(arena, scorpion, "circle", "scorpion-recover-%s" % tag)
	check_clock("%s scorpion" % tag)
	# Forced safety exit: surfaces visually, never strike art.
	var forced := spawn(arena, SCORPION, Vector3(6.5, 0.0, 0.0))
	subject = forced
	ready_attack(forced)
	await until_state(forced, "TUNNEL", 240)
	var old_center: Vector3 = forced.get("strike_center")
	forced.set("hidden_time", float((forced.get("burrow") as BurrowAttack).max_hidden_seconds) + 0.01)
	await step(3)
	check(expect(forced, &"burrowing_scorpion", "EMERGE", "", -1, "scorpion-safetyfallback-%s" % tag)
		and fx_of(forced).circle_phase() == Art.PHASE_HIDDEN and int(forced.get("forced_surfacings")) == 1
		and fx_of(forced).strikes_drawn == 0 and int(fx_of(forced).spawned[Art.Effect.STING]) == 0,
		"%s scorpion: the safety exit surfaced with no circle and no strike art (old centre %s)" % [tag, str(old_center.snappedf(0.01))])
	await capture("scorpion-safetyfallback-%s" % tag, size_value, "forced safety exit (fixture hidden_time): surfacing chips only")


# --------------------------------------------------------------- combined --

func _combined(size_value: Vector2i, tag: String) -> void:
	# STAGING FROM REAL DATA DURATIONS (no prolonged phase, no frozen enemy
	# clock, no faked enum): the Scorpion's real BURROW entry fixes its WARNING
	# window (burrow_seconds + its own tunnel_seconds, then warning_seconds);
	# the target instant T is the middle of that window. Every other request is
	# placed so its REAL phase is mid-window at T: pulses / slam / poison
	# requested warning + half their active time before T; the Vulture and the
	# Jackal spawned min_visible + margin before their ready request, which is
	# half their warning / telegraph before T. Spawn leads stay below their
	# circle_time_min, so no natural attack can start before the request.
	var arena: Node = await new_arena(8404)
	var camera: Camera3D = arena.camera
	var hero: Node3D = arena.player
	var feet := hero.global_position
	var rate := float(Engine.physics_ticks_per_second)
	var slam_def := load(SLAM) as HazardDefinition
	var pulse_def := load(PULSE) as HazardDefinition
	var puddle := (load(BLOATED) as EnemyDefinition).death_hazard
	var dive := (load(VULTURE) as EnemyDefinition).special_attack.sanitized() as DiveAttack
	var charge := (load(JACKAL) as EnemyDefinition).charge_attack.sanitized() as ChargeAttack
	var slam_center := feet + Vector3(-6.5, 0.0, 4.5)
	var scorpion := spawn(arena, SCORPION, Vector3(8.5, 0.0, 0.0))
	subject = scorpion
	var cure: Node3D = arena.cures.spawn_cure(feet + Vector3(2.5, 0.0, 2.5), false)
	var shard_id: int = arena.shards.drop(feet + Vector3(-2.5, 0.0, 2.0), 6)
	var burrow: BurrowAttack = scorpion.get("burrow")
	ready_attack(scorpion)
	var burrowed := await until_state(scorpion, "BURROW", 240)
	var burrow_elapsed := float(current_scene.get("elapsed_time"))
	var warn_in := burrow.burrow_seconds - float(scorpion.get("state_time")) + float(scorpion.get("tunnel_seconds"))
	var pulse_lead := pulse_def.warning_seconds + 0.5 * pulse_def.active_seconds
	var slam_lead := slam_def.warning_seconds + 0.5 * slam_def.active_seconds
	var puddle_lead := puddle.warning_seconds + 0.5 * minf(puddle.active_seconds, 1.0)
	var vulture_ready_lead := 0.5 * dive.warning_seconds
	var vulture_spawn_lead := vulture_ready_lead + dive.min_visible_seconds + 0.1
	var jackal_ready_lead := 0.5 * charge.telegraph_seconds
	var jackal_spawn_lead := jackal_ready_lead + charge.min_visible_seconds + 0.1
	var target := maxf(warn_in + 0.5 * burrow.warning_seconds, maxf(pulse_lead, maxf(slam_lead, puddle_lead)) + 1.0 / rate)
	var target_tick := roundi(target * rate)
	var plan := {"pulses": target_tick - roundi(pulse_lead * rate), "slam": target_tick - roundi(slam_lead * rate),
		"puddles": target_tick - roundi(puddle_lead * rate), "vulture_spawn": target_tick - roundi(vulture_spawn_lead * rate),
		"vulture_ready": target_tick - roundi(vulture_ready_lead * rate), "jackal_spawn": target_tick - roundi(jackal_spawn_lead * rate),
		"jackal_ready": target_tick - roundi(jackal_ready_lead * rate)}
	var plan_ok := burrowed and vulture_spawn_lead < dive.circle_time_min and jackal_spawn_lead < charge.circle_time_min
	for key: Variant in plan:
		plan_ok = plan_ok and int(plan[key]) >= 0
	var vulture: Node3D = null
	var jackal: Node3D = null
	var requests := 0
	var accepted := 0
	var events: Array = []
	for tick in range(target_tick + 1):
		var now_s := float(current_scene.get("elapsed_time"))
		if tick == int(plan["pulses"]):
			for index in range(6):
				var angle := TAU * float(index) / 6.0
				requests += 1
				accepted += 1 if arena.hazards.request_hazard(pulse_def, slam_center + Vector3(cos(angle), 0.0, sin(angle)) * 4.4) else 0
			arena.hazards.flush_now()
			events.append("pulses@%d (%.4f s)" % [tick, now_s])
		if tick == int(plan["puddles"]):
			for point: Vector3 in [feet + Vector3(6.5, 0.0, 4.0), feet + Vector3(1.5, 0.0, 6.5)]:
				requests += 1
				accepted += 1 if arena.hazards.request_hazard(puddle, point) else 0
			arena.hazards.flush_now()
			events.append("poison@%d (%.4f s)" % [tick, now_s])
		if tick == int(plan["slam"]):
			requests += 1
			accepted += 1 if arena.hazards.request_hazard(slam_def, slam_center) else 0
			arena.hazards.flush_now()
			events.append("slam@%d (%.4f s)" % [tick, now_s])
		if tick == int(plan["vulture_spawn"]):
			vulture = spawn(arena, VULTURE, Vector3(-7.0, 0.0, -3.0))
			events.append("vulture spawn@%d (%.4f s)" % [tick, now_s])
		if tick == int(plan["jackal_spawn"]):
			jackal = spawn(arena, JACKAL, Vector3(5.1, 0.0, -2.3))
			events.append("jackal spawn@%d (%.4f s)" % [tick, now_s])
		if tick == int(plan["vulture_ready"]) and is_instance_valid(vulture):
			events.append("vulture ready@%d (%.4f s, %s)" % [tick, now_s, state_name(vulture)])
			ready_attack(vulture)
		if tick == int(plan["jackal_ready"]) and is_instance_valid(jackal):
			events.append("jackal ready@%d (%.4f s, %s)" % [tick, now_s, state_name(jackal)])
			ready_attack(jackal)
		if tick == target_tick:
			break
		await step(1)
	# The returned state at the ONE measured instant T.
	var active := {"boss_slam": 0, "boss_pulse": 0, "infectious_puddle": 0}
	var hazards: Array = []
	for hazard: Node in arena.hazards.get_children():
		if hazard.is_queued_for_deletion():
			continue
		var hazard_id := String((hazard.get("definition") as HazardDefinition).id)
		var live := bool(hazard.call("can_infect"))
		hazards.append({"id": hazard_id, "active": live})
		if live and active.has(hazard_id):
			active[hazard_id] = int(active[hazard_id]) + 1
	var model := {"elapsed_s": float(current_scene.get("elapsed_time")), "since_burrow_s": float(current_scene.get("elapsed_time")) - burrow_elapsed,
		"target_s": target, "scorpion": [state_name(scorpion), snappedf(float(scorpion.get("state_time")), 0.0001)]}
	if is_instance_valid(vulture):
		model["vulture"] = [state_name(vulture), snappedf(float(vulture.get("state_time")), 0.0001)]
	if is_instance_valid(jackal):
		model["jackal"] = [state_name(jackal), snappedf(float(jackal.get("state_time")), 0.0001)]
	var lane_phase := fx_of(jackal).lane_phase() if is_instance_valid(jackal) else Art.PHASE_HIDDEN
	var found := plan_ok and accepted == requests and requests == 9 and int(active["boss_slam"]) == 1 \
		and int(active["boss_pulse"]) == 6 and int(active["infectious_puddle"]) == 2 \
		and is_instance_valid(jackal) and (state_name(jackal) == "TELEGRAPH" or state_name(jackal) == "CHARGE") \
		and (lane_phase == Art.PHASE_WARNING or lane_phase == Art.PHASE_COMMITTED) \
		and is_instance_valid(vulture) and state_name(vulture) == "WARNING" and fx_of(vulture).circle_phase() == Art.PHASE_WARNING \
		and state_name(scorpion) == "WARNING" and fx_of(scorpion).circle_phase() == Art.PHASE_WARNING
	var shard: Dictionary = arena.shards.model.get_record(shard_id)
	print("info: %s combined found=%s plan_ticks=%s target_tick=%d (%.4f s after BURROW) events=%s model=%s active=%s accepted=%d/%d hazards=%s"
		% [tag, str(found), str(plan), target_tick, target, str(events), str(model), str(active), accepted, requests, str(hazards)])
	check(found, "%s combined: ACTIVE slam + 6 pulses + 2 poison and live Jackal %s, Vulture %s and Scorpion %s warnings at one measured instant"
		% [tag, str(model.get("jackal", "none")), str(model.get("vulture", "none")), str(model["scorpion"])])
	check(cure != null and is_instance_valid(cure) and on_screen(camera, cure.global_position) and not shard.is_empty()
		and on_screen(camera, shard.get("pos", Vector3.INF)) and on_screen(camera, hero.global_position),
		"%s combined: player, Cure and Mutation Shard on screen" % tag)
	await capture("combined-%s" % tag, size_value, "E1 warnings over ACTIVE lava (slam + pulses) and poison with drops; hazards requested and Vulture / Jackal spawned + readied at ticks computed from the real data durations around the Scorpion's real WARNING window (not the natural boss schedule); readability is judged visually",
		{"hazards": hazards, "plan_ticks": plan, "events": events, "model_at_capture": model, "found": found})
	await ground_proof(arena, vulture, "circle", "combined-vulture-%s" % tag)
	await ground_proof(arena, jackal, "lane", "combined-jackal-%s" % tag)
	check_clock("%s combined" % tag)


# --------------------------------------------------------------- sequence --

func _sequence(size_value: Vector2i) -> void:
	var arena: Node = await new_arena(8505)
	var jackal := spawn(arena, JACKAL, Vector3(5.1, 0.0, 2.3))
	var vulture := spawn(arena, VULTURE, Vector3(-3.0, 0.0, -7.5))
	subject = vulture
	await until_state(vulture, "CIRCLE", 240)
	await step(20)
	ready_attack(vulture)
	await until_state(vulture, "WARNING", 120)
	await step(20)
	ready_attack(jackal)
	var lane_phases := {}
	var circle_phases := {}
	var gaps_ok := true
	var previous := {}
	for index in range(SEQUENCE_FRAMES):
		var now := clocks()
		if not previous.is_empty() and not now.is_empty():
			var want := float(SEQUENCE_STEPS) / float(Engine.physics_ticks_per_second)
			gaps_ok = gaps_ok and absf(float(now["physics_s"]) - float(previous["physics_s"]) - want) <= CLOCK_TOLERANCE \
				and absf(float(now["process_s"]) - float(previous["process_s"]) - want) <= CLOCK_TOLERANCE
		previous = now
		lane_phases[fx_of(jackal).lane_phase()] = true
		circle_phases[fx_of(vulture).circle_phase()] = true
		await capture("seq-%03d" % index, size_value, "every 5 physics steps (12 fps, measured): Jackal telegraph -> charge -> recovery, Vulture warning -> dive -> strike -> remnant",
			{"jackal": state_name(jackal), "vulture": state_name(vulture)})
		await step(SEQUENCE_STEPS)
	check(lane_phases.has(Art.PHASE_WARNING) and lane_phases.has(Art.PHASE_COMMITTED),
		"sequence: the Jackal lane went WARNING -> COMMITTED (%s)" % str(lane_phases.keys()))
	check(circle_phases.has(Art.PHASE_WARNING) and (circle_phases.has(Art.PHASE_ACTIVE) or circle_phases.has(Art.PHASE_REMNANT)),
		"sequence: the Vulture circle went WARNING -> ACTIVE / REMNANT (%s)" % str(circle_phases.keys()))
	check(gaps_ok, "sequence: consecutive frames are exactly %d steps apart on both clocks" % SEQUENCE_STEPS)
	check_clock("sequence")


# ------------------------------------------------------------- far origin --

func _far_origin(size_value: Vector2i) -> void:
	for file_name: String in FAR_TARGETS:
		var target: Vector3 = FAR_TARGETS[file_name]
		var arena: Node = await new_arena(8606)
		var hero: Node3D = arena.player
		hero.global_position = Vector3(target.x, hero.global_position.y, target.z)
		hero.set("velocity", Vector3.ZERO)
		# Pre-subject settle after the debug placement (no enemy spawned yet).
		await step(4, true)
		var feet := hero.global_position
		check(absf(feet.x) > OLD_CULL_EXTENT or absf(feet.z) > OLD_CULL_EXTENT,
			"%s: the player really stands at %s, beyond the old +-%d m box" % [file_name, str(feet), int(OLD_CULL_EXTENT)])
		var vulture := spawn(arena, VULTURE, Vector3(0.0, 0.0, -7.0))
		var scorpion := spawn(arena, SCORPION, Vector3(6.0, 0.0, 0.0))
		subject = scorpion
		await until_state(vulture, "CIRCLE", 240)
		ready_attack(vulture)
		ready_attack(scorpion)
		await until_state(scorpion, "TUNNEL", 240)
		await step(10)
		var quad := Art.upright_quad().get_aabb()
		var corners := 0
		var outside := 0
		var drawn := 0
		for fx: Fx in [fx_of(scorpion), fx_of(vulture)]:
			fx.refresh()
			var view := fx.view_node()
			var box: AABB = view.custom_aabb
			drawn += view.multimesh.visible_instance_count
			for index in range(view.multimesh.visible_instance_count):
				var instance := view.multimesh.get_instance_transform(index)
				for corner: Vector3 in [quad.position, quad.position + Vector3(quad.size.x, 0.0, 0.0),
						quad.position + Vector3(0.0, quad.size.y, 0.0), quad.position + Vector3(quad.size.x, quad.size.y, 0.0)]:
					corners += 1
					if not box.has_point(instance * corner):
						outside += 1
		check(rendering() and drawn >= 2 and corners == drawn * 4 and outside == 0,
			"%s: every READ-BACK quad corner (%d) lies inside its view's local custom_aabb (%d outside; real renderer required)"
			% [file_name, corners, outside])
		var circle := fx_of(scorpion).circle_node()
		var node_box := circle.global_transform * circle.get_aabb()
		var center: Vector3 = scorpion.get("strike_center")
		var radius := float(scorpion.get("strike_radius"))
		var enclosed := true
		for direction: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]:
			var edge := center + direction * radius
			enclosed = enclosed and node_box.grow(0.001).has_point(Vector3(edge.x, node_box.get_center().y, edge.z))
		check(enclosed and (absf(center.x) > OLD_CULL_EXTENT or absf(center.z) > OLD_CULL_EXTENT),
			"%s: the circle node bounds %s enclose the exact strike circle at %s" % [file_name, str(node_box), str(center)])
		await capture(file_name, size_value, "debug placement: the real player moved beyond the old fixed +-2048 m culling box",
			{"player": str(feet), "strike_center": str(center)})
		await ground_proof(arena, scorpion, "circle", file_name)
	check_clock("farorigin")


# ------------------------------------------------------------------- load --

func _load_case() -> void:
	await set_window(Vector2i(1280, 720))
	var arena: Node = await new_arena(8707)
	var hero: Node3D = arena.player
	var enemies: Array[Node3D] = []
	for index in range(6):
		var angle := TAU * float(index) / 6.0
		enemies.append(spawn(arena, JACKAL, Vector3(cos(angle), 0.0, sin(angle)) * 5.5, false))
	for index in range(2):
		enemies.append(spawn(arena, VULTURE, Vector3(-7.0 + 14.0 * float(index), 0.0, -6.0), false))
	for index in range(3):
		enemies.append(spawn(arena, SCORPION, Vector3(-6.0 + 6.0 * float(index), 0.0, 6.0), false))
	var budget: SpecialistAttackBudget = arena.director.attack_budget
	var jackal_cap: int = (enemies[0].get("attack") as ChargeAttack).max_concurrent_attackers
	var vulture_cap: int = (enemies[6].get("special") as SpecialistAttack).max_concurrent
	var scorpion_cap: int = (enemies[8].get("special") as SpecialistAttack).max_concurrent
	var slam := load(SLAM) as HazardDefinition
	var pulse := load(PULSE) as HazardDefinition
	var puddle := (load(BLOATED) as EnemyDefinition).death_hazard
	paused = false
	var frame_usec := PackedInt64Array()
	var peaks := {"draw_calls": 0, "drawn": 0, "records": 0, "group": 0, "budget": 0, "vultures": 0, "scorpions": 0, "hazards": 0,
		"enemies": 0}
	var next_arm := 0.5
	var next_hazard := 1.0
	var started := Time.get_ticks_usec()
	var last := started
	var elapsed := 0.0
	while elapsed < LOAD_SECONDS:
		await process_frame
		var now := Time.get_ticks_usec()
		frame_usec.append(now - last)
		last = now
		elapsed = float(now - started) / 1000000.0
		if elapsed >= next_arm:
			next_arm += 1.0
			for enemy in enemies:
				if is_instance_valid(enemy):
					ready_attack(enemy)
		if elapsed >= next_hazard:
			next_hazard += 3.0
			var center := hero.global_position + Vector3(0.0, 0.0, -9.0)
			arena.hazards.request_hazard(slam, center)
			for index in range(6):
				var angle := TAU * float(index) / 6.0 + elapsed
				arena.hazards.request_hazard(pulse, center + Vector3(cos(angle), 0.0, sin(angle)) * 5.5)
			arena.hazards.request_hazard(puddle, hero.global_position + Vector3(6.0, 0.0, 2.0))
		var drawn := 0
		var records := 0
		for node: Node in get_nodes_in_group(Fx.GROUP):
			drawn += (node as Fx).drawn_instances
			records += (node as Fx).live_count()
		peaks["draw_calls"] = maxi(int(peaks["draw_calls"]), int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)))
		peaks["drawn"] = maxi(int(peaks["drawn"]), drawn)
		peaks["records"] = maxi(int(peaks["records"]), records)
		peaks["group"] = maxi(int(peaks["group"]), get_nodes_in_group(&"charge_attackers").size())
		peaks["budget"] = maxi(int(peaks["budget"]), budget.active_count())
		peaks["vultures"] = maxi(int(peaks["vultures"]), budget.count_kind(&"carrion_vulture"))
		peaks["scorpions"] = maxi(int(peaks["scorpions"]), budget.count_kind(&"burrowing_scorpion"))
		peaks["hazards"] = maxi(int(peaks["hazards"]), arena.hazards.get_child_count())
		peaks["enemies"] = maxi(int(peaks["enemies"]), int(arena.director.live_enemy_count()))
	paused = true
	var sorted := frame_usec.duplicate()
	sorted.sort()
	var count := sorted.size()
	var attacks := 0
	var dropped := 0
	var capacity := 0
	var over_budget := false
	for enemy in enemies:
		if not is_instance_valid(enemy):
			continue
		var fx := fx_of(enemy)
		capacity += fx.max_upright()
		for effect: Variant in fx.overflowed:
			dropped += int(fx.overflowed[effect])
		for effect in fx.effects():
			over_budget = over_budget or fx.live_count(effect) > Fx.budget_for(effect)
		attacks += int(enemy.get("telegraphs_started")) if "telegraphs_started" in enemy else int(enemy.get("attacks_started"))
	var p50 := float(sorted[count >> 1]) / 1000.0
	var p95 := float(sorted[mini(count - 1, int(count * 0.95))]) / 1000.0
	var p99 := float(sorted[mini(count - 1, int(count * 0.99))]) / 1000.0
	print("info: load %.1f s frames=%d p50=%.2f ms p95=%.2f ms p99=%.2f ms max=%.2f ms peaks=%s capacity=%d attacks=%d dropped_decoration=%d renderer=%s (MACHINE-DEPENDENT INFORMATION, not an FPS promise)"
		% [elapsed, count, p50, p95, p99, float(sorted[count - 1]) / 1000.0, str(peaks), capacity, attacks, dropped,
		RenderingServer.get_current_rendering_method()])
	manifest.append({"load": {"seconds": elapsed, "frames": count, "p50_ms": p50, "p95_ms": p95, "p99_ms": p99, "peaks": peaks,
		"upright_capacity": capacity, "attacks_started": attacks, "dropped_decoration": dropped,
		"renderer": RenderingServer.get_current_rendering_method(),
		"machine": {"adapter": RenderingServer.get_video_adapter_name(), "vendor": RenderingServer.get_video_adapter_vendor(),
			"cpu": OS.get_processor_name(), "threads": OS.get_processor_count()},
		"note": "machine-dependent information, not an FPS promise"}})
	check(count > 10 and attacks >= 6, "the load case ran (%d frames) with real attacks (%d started)" % [count, attacks])
	check(int(peaks["group"]) <= jackal_cap, "Jackal attackers never exceeded the ChargeAttack cap (%d <= %d)" % [int(peaks["group"]), jackal_cap])
	check(int(peaks["budget"]) <= budget.capacity and int(peaks["vultures"]) <= vulture_cap and int(peaks["scorpions"]) <= scorpion_cap,
		"the SpecialistAttackBudget held (total %d <= %d, vultures %d <= %d, scorpions %d <= %d)" % [int(peaks["budget"]),
		budget.capacity, int(peaks["vultures"]), vulture_cap, int(peaks["scorpions"]), scorpion_cap])
	check(int(peaks["drawn"]) <= capacity and not over_budget, "renderer instances (%d) and records stayed within the per-enemy budgets (%d)"
		% [int(peaks["drawn"]), capacity])
	check(int(peaks["enemies"]) <= 240 and int(peaks["hazards"]) <= 12, "enemy and hazard caps hold")
	arena.combat.clear_attack_presentation()
	var left := 0
	for node: Node in get_nodes_in_group(Fx.GROUP):
		left += (node as Fx).live_count() + (1 if (node as Fx).lane_visible() or (node as Fx).circle_phase() != Art.PHASE_HIDDEN else 0)
	check(left == 0, "clearing leaves no specialist accent or warning behind")


func _write_manifest() -> void:
	var path := Paths.output_file(OUTPUT, "manifest.json")
	var handle := FileAccess.open(path, FileAccess.WRITE)
	if handle == null:
		print("info: could not write ", path)
		return
	handle.store_string(JSON.stringify({"generator": "tests/visual/enemy_specialists_pixel_visual.gd",
		"notes": ["Stills are taken with the tree paused; time advanced only through real physics steps (step(n), audited against the subject enemy's renderer clock and Arena.elapsed_time; run with --fixed-fps 60 --max-fps 60).",
			"Every enemy was spawned through the real SpawnDirector; its state, fixed centre / lane snapshot, radius / width / length and the ground phase its material holds were asserted before each PNG.",
			"Fixture staging: immune player, spawning off, screen gates forced on for posed enemies, cooldown / circling delay skipped, a test wall (drawn), a forced hidden_time for the safety exit, hazards requested at staged ticks (not the natural boss schedule), debug placement of the player for the far-origin stills.",
			"Frame times and draw calls are machine-dependent information, not an FPS promise."],
		"clock_audit": clock_audit, "clock_mismatches": clock_failures, "captures": manifest}, "  "))
	handle.close()
