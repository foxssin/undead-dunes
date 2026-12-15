extends SceneTree

# ---------------------------------------------------------------------------
# REAPER PIXEL visual fixture (Reaper pixel-art pass): captures of the REAL arena, camera,
# render pipeline, Player swings / dashes, bleed, spread and Blood Path. No
# mock art: every effect on screen was produced by a production event. The
# tree is PAUSED for every still; time advances only through production clocks:
#   step(n)   exactly n PLAYING iterations (CLOCK HANDSHAKE, the corrected
#             helper of tests/visual/scattergunner_pixel_visual.gd)
# Targets are SURVIVING walkers; nothing is hidden or freed. A surviving
# target's instantaneous white hit flash is existing behaviour and stays in
# the actual-layout stills; ONE separately labelled ART-DETAIL still per size
# finishes ONLY the existing hit-feedback tweens with every model / effect
# clock frozen (and restores the frozen material state afterwards).
# Fixture staging (also in the manifest): immune player, spawning off, a
# Whirlwind counter set to the next swing, a stored Harvest charge produced by
# a real 3-target swing, a spread source whose health is lowered so its next
# real bleed tick kills it, a test wall, hazard requests at staged ticks so
# their unchanged data timings overlap (NOT the natural boss schedule), debug
# placement of the player for the far-origin stills.
#
# CLOCK HANDSHAKE (audited)
# The renderer clock advances in Arena._physics_process (advance_effects);
# Arena.elapsed_time and every hazard age in Arena._process. step(n) measures
# CombatController.reaper_fx.clock() and Arena.elapsed_time; both must advance
# exactly n/60 s: run with --fixed-fps 60 --max-fps 60 (otherwise the audit
# fails loudly instead of mislabelling stills).
#
# PIXEL PROOFS (rendered frames, real renderer only)
#   sector   pale-steel cells sampled just INSIDE the real reach along the real
#            arc (uncovered samples only) and no sector colour just BEYOND the
#            reach / outside the arc
#   band     dark-red cells sampled on the real Blood Path segments and no band
#            colour beyond TRAIL_WIDTH / 2
#   upright  every drawn Reaper atlas instance READ BACK from the MultiMesh
#            buffer, its atlas cell decoded, every opaque texel NOT depth-
#            occluded by a drawn body (occluded(): enemy capsule meshes in their
#            current transform, the player's billboard sprite; flat ground
#            sprites never occlude) sampled at its projected position through
#            logical_to_image() against its own palette colour
# BUILDS: every grant goes through the real Player boundary and is asserted
#   (give_build); every Whirlwind build is a LEGAL five-skill build including
#   its Wide Sweep prerequisite, and each Whirlwind still asserts the renderer's
#   real whirlwind count (payload.is_whirlwind), not just a 360-degree slot.
#
# PER WINDOW SIZE (1280x720 and 640x480, WINDOWED, exact PNG size asserted)
#   swing-base-f0 / -f2, swing-longreach-f0, swing-widesweep-f0,
#   whirlwind-f0 / -f2 (+ whirlwind-f0-artdetail), harvest-charge,
#   harvest-consumed-f0, bleed-drops, bleed-transfer, sandstep-start,
#   sandstep-end-wall, bloodpath-bent, soul-harvest, combined-hazards
# SEQUENCE (1280x720): seq-000..seq-013 every 5 physics steps (12 fps) from a
#   Bleeding Edge Whirlwind into a Sand Step / Blood Path
# FAR ORIGIN (1280x720): farorigin-pos / farorigin-neg beyond the old +-2048 m
#   box: every READ-BACK quad corner inside the view bounds, the sector node's
#   bounds enclose the real reach around the CURRENT swing centre (the slot's
#   recorded centre = the player's position after the dash, not pre-dash feet)
# LOAD (1280x720, fixed 20 s, INFORMATION ONLY): frame-time p50/p95/p99,
#   draw-call peak, occupancy and dropped / throttled decoration; caps asserted.
#
#   REAL RENDERER REQUIRED (headless: no captures; the suite FAILS with an
#   explicit "UNSUPPORTED" line rather than passing).
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 \
#       --script res://tests/visual/reaper_pixel_visual.gd [-- --out=<absolute folder>]
#   (renderer: add --rendering-method gl_compatibility for Compatibility)
# Prints "SECTION", "CAPTURE", "info:" and
# "REAPER PIXEL VISUAL captures=N checks=N failures=M sections=K/K".
# All four persistence leases; settings/profile files compared by SHA-256.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Art := preload("res://scripts/presentation/reaper_pixel_art.gd")
const Fx := preload("res://scripts/presentation/reaper_pixel_fx.gd")
const BloodTrail := preload("res://scripts/combat/blood_trail.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const SLAM := "res://data/hazards/boss_slam.tres"
const PULSE := "res://data/hazards/boss_pulse.tres"
const OUTPUT := "reaper_pixel_visual"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const REAPER := 1
const SEQUENCE_FRAMES := 14
const SEQUENCE_STEPS := 5
const LOAD_SECONDS := 20.0
const CLOCK_TOLERANCE := 0.0001
const ENEMY_SCREEN_HEIGHT := 2.2
const ENEMY_SCREEN_HALF_WIDTH := 0.6
const PLAYER_SCREEN_HEIGHT := 2.4
const PLAYER_SCREEN_HALF_WIDTH := 0.7
const OLD_CULL_EXTENT := 2048.0
const FAR_TARGETS := {"farorigin-pos": Vector3(5216.0, 0.0, 3104.0), "farorigin-neg": Vector3(-6304.0, 0.0, -4720.0)}
# Combined staging (ticks at 60 Hz after the first request), same data timings
# as the Scattergunner heavy case: pulses + puddles at tick 0, the slam at
# COMBINED_SLAM_TICK; the still at COMBINED_TICKS (all ACTIVE together).
const COMBINED_TICKS := 108
const COMBINED_SLAM_TICK := 36
const COLOR_TOLERANCE := 0.09
# The legal five-skill Bleeding Edge Whirlwind + Blood Path build (prerequisite
# order). Higher ranks of an already selected skill never add a sixth skill.
const WHIRL_BLEED_PATH := [[&"sharpened_edge", 1], [&"bleeding_edge", 1], [&"wide_sweep", 1], [&"whirlwind", 1],
	[&"blood_path", 1]]
const INSTANT := "INSTANT HIT-FRAME: surviving targets may show their real white hit flash, frozen by the paused tree"

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
# Lower bounds, reachable headless (each capture adds one size check when
# rendering; the asserted builds / Whirlwind checks only add to these).
# Per size: swings 1 + 3 x 2 + 5 + clock = 13, skills 14 + clock = 15,
# combined 5 + clock = 6; once: sequence 3 + clock, farorigin 4 x 2 + 1 +
# clock, load 6.
var section_minimums := {"swings": 26, "skills": 30, "combined": 12, "sequence": 4, "farorigin": 10, "load": 6}
var manifest: Array = []
var clock_audit := {"calls": 0, "ticks": 0, "mismatches": 0, "unmeasured": 0, "worst_physics_error_s": 0.0,
	"worst_process_error_s": 0.0}
var clock_failures: Array = []
var _audit_mark := 0
var last_image: Image = null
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


func capture(arena: Node, file_name: String, expected: Vector2i, kind: String = "actual-layout", note: String = "",
		extra: Dictionary = {}) -> void:
	# The tree is paused; the renderer syncs while paused, then the next drawn
	# frame is grabbed and its real size asserted.
	var fx := fx_of(arena)
	last_image = null
	fx.refresh()
	await frames(3)
	print("CAPTURE ", file_name)
	var entry := {"file": file_name + ".png", "size": "%dx%d" % [expected.x, expected.y], "kind": kind,
		"renderer": RenderingServer.get_current_rendering_method(), "fx": fx.snapshot(), "sectors": sector_summary(fx),
		"records": record_summary(fx), "clock": clocks(), "fx_bounds": str(fx.view_node().custom_aabb),
		"draw_calls": int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))}
	if not note.is_empty():
		entry["note"] = note
	for key: Variant in extra:
		entry[key] = extra[key]
	manifest.append(entry)
	if not rendering():
		return
	if window_size() != expected or root.size != expected or DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
		print("DIAG %s: window %s root %s before capture; re-applying" % [file_name, window_size(), root.size])
		await set_window(expected)
	var valid_path := Paths.output_file(OUTPUT, file_name + ".png")
	if FileAccess.file_exists(valid_path):
		DirAccess.remove_absolute(valid_path)
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(image != null and image.get_size() == expected, "%s: the capture is really %dx%d (got %s)" % [file_name, expected.x,
		expected.y, str(image.get_size()) if image != null else "none"])
	if image == null:
		return
	if image.get_size() != expected:
		image.save_png(Paths.output_file(OUTPUT, "%s.INVALID-%dx%d.png" % [file_name, image.get_width(), image.get_height()]))
		return
	image.save_png(valid_path)
	captures += 1
	# The pixel proofs read this PNG through logical_to_image(): the stretched
	# logical rect must cover exactly the captured physical frame.
	var logical := root.get_visible_rect()
	var mapped := Rect2(logical_to_image() * logical.position, Vector2.ZERO).expand(logical_to_image() * logical.end)
	var mapping_ok := mapped.position.distance_to(Vector2.ZERO) <= 1.0 and mapped.end.distance_to(Vector2(expected)) <= 1.0
	entry["logical_rect"] = str(logical)
	entry["mapped_rect"] = str(mapped)
	check(mapping_ok, "%s: the logical viewport %s maps onto the %dx%d PNG (%s)" % [file_name, str(logical), expected.x,
		expected.y, str(mapped)])
	last_image = image if mapping_ok else null


func sector_summary(fx: Fx) -> Array:
	var result: Array = []
	for entry: Dictionary in fx.sectors():
		result.append({"variant": int(entry["variant"]), "whirl": bool(entry["whirl"]), "frame": int(entry["u_frame"]),
			"reach": snappedf(float(entry["u_reach"]), 0.0001), "half_angle": snappedf(float(entry["u_half_angle"]), 0.0001),
			"age_s": snappedf(float(entry["age"]), 0.001)})
	return result


func record_summary(fx: Fx) -> Array:
	var names := ["drops", "transfer", "dust", "mote", "soul"]
	var result: Array = []
	for entry: Dictionary in fx.records():
		result.append({"effect": names[int(entry["effect"])], "frame": int(entry["frame"]), "age_s": snappedf(float(entry["age"]), 0.001)})
	return result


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
	print("info: renderer method=%s adapter=%s display=%s physics_ticks=%d" % [RenderingServer.get_current_rendering_method(),
		RenderingServer.get_video_adapter_name(), DisplayServer.get_name(), Engine.physics_ticks_per_second])
	if not rendering():
		print("REAPER PIXEL VISUAL UNSUPPORTED MODE headless: no stills, no MultiMesh readbacks (real renderer required)")
	for size_value: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
		var tag := "%dx%d" % [size_value.x, size_value.y]
		begin("swings")
		var settled := await set_window(size_value)
		check(not rendering() or settled, "%s: the window settled (windowed)" % tag)
		await _swings(size_value, tag)
		begin("skills")
		await _skills(size_value, tag)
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
	release_inputs()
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
		print("FAIL: UNSUPPORTED headless run (no stills, no readbacks); rerun with a real renderer")
	var complete := 0
	for section_name: String in section_minimums:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(section_minimums[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(section_minimums[section_name])])
		else:
			complete += 1
	print("REAPER PIXEL VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures, complete,
		section_minimums.size()])
	quit(0 if failures == 0 and complete == section_minimums.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


# ---------------------------------------------------------------- helpers --

func release_inputs() -> void:
	for action: StringName in [&"shoot", &"dash", &"move_left", &"move_right", &"move_forward", &"move_back"]:
		Input.action_release(action)


func new_arena(seed_value: int) -> Node:
	release_inputs()
	gp.end_debug_lease()
	gp.begin_debug_lease()
	paused = false
	session.selected_character = REAPER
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
	await step(2)
	return arena


func fx_of(arena: Node) -> Fx:
	return arena.combat.reaper_fx as Fx


func clocks() -> Dictionary:
	var scene := current_scene
	if scene == null or not ("elapsed_time" in scene) or scene.get("combat") == null:
		return {}
	var fx := fx_of(scene)
	if fx == null:
		return {}
	return {"physics_s": fx.clock(), "process_s": float(scene.get("elapsed_time"))}


func step(count: int) -> void:
	# Exactly `count` PLAYING iterations (see CLOCK HANDSHAKE).
	if count <= 0:
		return
	var before := clocks()
	paused = true
	await physics_frame
	paused = false
	for index in range(count):
		await physics_frame
	paused = true
	_audit(count, before, clocks())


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
	check(fresh == 0 and int(clock_audit["unmeasured"]) == 0,
		"%s: every step(n) advanced exactly n/60 s on the renderer (physics) clock and Arena.elapsed_time (process) (%d new mismatches, %d unmeasured, worst %.5f / %.5f s; needs --fixed-fps 60 --max-fps 60) %s"
		% [label, fresh, int(clock_audit["unmeasured"]), float(clock_audit["worst_physics_error_s"]),
		float(clock_audit["worst_process_error_s"]), str(clock_failures.slice(maxi(0, clock_failures.size() - 2)))])


func step_until(condition: Callable, max_steps: int) -> bool:
	for index in range(max_steps):
		if bool(condition.call()):
			return true
		await step(1)
	return bool(condition.call())


func spawn(arena: Node, offset: Vector3, health_multiplier: float) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(WALKER), {"health_multiplier": health_multiplier, "xp_reward": 0},
		hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func give(arena: Node, id: StringName, ranks: int) -> bool:
	# Real Player boundary (pool, five-skill cap, prerequisites); the result is
	# returned so a refused card can be asserted, never silently ignored.
	var ok := true
	for index in range(ranks):
		ok = bool(arena.player.apply_upgrade(id)) and ok
	return ok


func give_build(arena: Node, build: Array, label: String) -> bool:
	# A LEGAL build in prerequisite order (every finite card is one of the five
	# build skills; Whirlwind needs Wide Sweep 1, Bleeding Edge needs Sharpened
	# Edge 1, Blood Path needs Bleeding Edge 1). Every grant AND the resulting
	# rank are asserted, so a refused card fails loudly.
	var ok := true
	for entry: Array in build:
		ok = give(arena, StringName(entry[0]), int(entry[1])) and ok
	var upgrades: UpgradeState = arena.player.upgrades
	var short: Array[String] = []
	for entry: Array in build:
		var card := StringName(entry[0])
		if upgrades.get_rank(card) < int(entry[1]):
			short.append("%s %d/%d" % [String(card), upgrades.get_rank(card), int(entry[1])])
	ok = ok and short.is_empty() and upgrades.get_selected_count() <= UpgradeState.MAX_SELECTED_SKILLS
	check(ok, "%s: the legal build is granted rank by rank (%s; refused %s; %d/%d skills)" % [label,
		str(upgrades.get_selected_skills()), str(short), upgrades.get_selected_count(), UpgradeState.MAX_SELECTED_SKILLS])
	return ok


func swing(arena: Node, direction: Vector3) -> void:
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(direction)


func on_screen(camera: Camera3D, point: Vector3) -> bool:
	return not camera.is_position_behind(point) and root.get_visible_rect().has_point(camera.unproject_position(point))


func covered(arena: Node, camera: Camera3D, point: Vector3) -> bool:
	# True when an upright body (enemy or the player) may hide this screen point.
	var screen := camera.unproject_position(point)
	var per_metre := float(root.get_visible_rect().size.y) / maxf(camera.size, 0.001)
	var bodies: Array = [[arena.player, PLAYER_SCREEN_HEIGHT, PLAYER_SCREEN_HALF_WIDTH]]
	for enemy: Node in arena.enemies.get_children():
		if is_instance_valid(enemy) and enemy is Node3D:
			bodies.append([enemy, ENEMY_SCREEN_HEIGHT, ENEMY_SCREEN_HALF_WIDTH])
	for body: Array in bodies:
		var node := body[0] as Node3D
		var feet := camera.unproject_position(node.global_position)
		var head := camera.unproject_position(node.global_position + Vector3.UP * float(body[1]))
		var closest := Geometry2D.get_closest_point_to_segment(screen, feet, head)
		if closest.distance_to(screen) <= float(body[2]) * per_metre:
			return true
	return false


func logical_to_image() -> Transform2D:
	# Camera3D.unproject_position, on_screen() and covered() work in the root
	# viewport's LOGICAL coordinates (project stretch mode canvas_items, base
	# 1280x720, aspect expand: a 640x480 window is a 1280x960 logical rect).
	# root.get_texture().get_image() is the PHYSICAL framebuffer (the asserted
	# window size). The root's own stretch transform maps one onto the other.
	return root.get_stretch_transform()


func pixel_at(image: Image, camera: Camera3D, point: Vector3) -> Color:
	var physical := logical_to_image() * camera.unproject_position(point)
	var x := clampi(floori(physical.x), 0, image.get_width() - 1)
	var y := clampi(floori(physical.y), 0, image.get_height() - 1)
	return image.get_pixel(x, y)


func pale_steel(color: Color) -> bool:
	# The sector's rim / light-steel cells (never the sand ground: its blue is low).
	return color.b > 0.62 and minf(color.r, minf(color.g, color.b)) > 0.6 and absf(color.r - color.b) < 0.22


func blood_red(color: Color) -> bool:
	return color.r > 0.12 and color.r > color.g * 2.2 and color.r > color.b * 2.2


func sector_pixels(arena: Node, image: Image, slot: Dictionary) -> Dictionary:
	# Rendered proof of ONE live sector slot (frame 0): pale cells just inside
	# the real reach along the real arc; none just beyond it / outside the arc.
	var camera: Camera3D = arena.camera
	var center: Vector3 = slot["center"]
	var reach := float(slot["u_reach"])
	var half := float(slot["u_half_angle"])
	var aim2: Vector2 = slot["u_aim"]
	var aim := Vector3(aim2.x, 0.0, aim2.y)
	var lift := Vector3.UP * Art.SECTOR_LIFT
	var inside := 0
	var inside_ok := 0
	var outside := 0
	var outside_pale := 0
	for index in range(32):
		var angle := -half * 0.88 + half * 1.76 * float(index) / 31.0
		var rim := rim_cell(slot, aim.rotated(Vector3.UP, angle)) + lift
		if not covered(arena, camera, rim) and on_screen(camera, rim):
			inside += 1
			if pale_steel(pixel_at(image, camera, rim)):
				inside_ok += 1
		var beyond := center + aim.rotated(Vector3.UP, angle) * (reach + 0.22) + lift
		if not covered(arena, camera, beyond) and on_screen(camera, beyond):
			outside += 1
			if pale_steel(pixel_at(image, camera, beyond)):
				outside_pale += 1
	if half < PI - 0.01:
		for side in [-1.0, 1.0]:
			for fraction in [0.55, 0.75, 0.9]:
				var point := center + aim.rotated(Vector3.UP, float(side) * (half + 0.3)) * reach * float(fraction) + lift
				if not covered(arena, camera, point) and on_screen(camera, point):
					outside += 1
					if pale_steel(pixel_at(image, camera, point)):
						outside_pale += 1
	return {"inside": inside, "inside_ok": inside_ok, "outside": outside, "outside_pale": outside_pale}


const SECTOR_CELL := 0.1


func _in_sector(slot: Dictionary, c: Vector2) -> bool:
	# The shader's own inside() for one cell centre (plane-local metres).
	var r := c.length()
	if r > float(slot["u_reach"]) or r < float(slot["u_inner"]):
		return false
	if bool(slot["u_whirl"]):
		return true
	return c.dot(slot["u_aim"] as Vector2) >= cos(float(slot["u_half_angle"])) * r


func rim_cell(slot: Dictionary, direction: Vector3) -> Vector3:
	# The centre of the OUTERMOST drawn 0.1 m cell along `direction` (the
	# shader draws a cell when its CENTRE is in the sector; frame 0 paints the
	# cells with reach - r < CELL in the pale rim colour). A fixed reach - 0.12
	# point lands in that one-cell Whirlwind rim only for some angles (grid
	# quantisation), so the proof samples the real rim cell instead.
	var center: Vector3 = slot["center"]
	var reach := float(slot["u_reach"])
	var flat := Vector2(direction.x, direction.z).normalized()
	for step_index in range(40):
		var along := reach - 0.005 * float(step_index)
		var cell := ((flat * along) / SECTOR_CELL).floor()
		var c := (cell + Vector2(0.5, 0.5)) * SECTOR_CELL
		if _in_sector(slot, c) and reach - c.length() < SECTOR_CELL:
			return center + Vector3(c.x, 0.0, c.y)
	# No rim cell on this ray: sample just inside the reach (counted, and it
	# will fail the colour test if the art really has no rim there).
	return center + Vector3(flat.x, 0.0, flat.y) * (reach - 0.12)


func check_sector_pixels(arena: Node, slot: Dictionary, label: String) -> void:
	if not rendering() or last_image == null or slot.is_empty():
		check(not rendering(), "%s: a rendered frame and a live slot exist for the sector proof" % label)
		return
	var proof := sector_pixels(arena, last_image, slot)
	print("info: %s sector pixels %s" % [label, str(proof)])
	check(int(proof["inside"]) >= 8 and float(proof["inside_ok"]) >= 0.8 * float(proof["inside"])
		and float(proof["outside_pale"]) <= 0.1 * float(maxi(int(proof["outside"]), 1)),
		"%s: PIXEL PROOF pale rim inside the real reach (%d/%d), none beyond it / outside the arc (%d/%d)"
		% [label, int(proof["inside_ok"]), int(proof["inside"]), int(proof["outside_pale"]), int(proof["outside"])])


func band_pixels(arena: Node, image: Image) -> Dictionary:
	var camera: Camera3D = arena.camera
	var trail: BloodTrail = arena.combat.blood_trail
	var on_band := 0
	var on_ok := 0
	var off_band := 0
	var off_red := 0
	for segment: Array in trail.all_segments():
		var a: Vector3 = segment[0]
		var b: Vector3 = segment[1]
		var along := Vector3(b.x - a.x, 0.0, b.z - a.z)
		if along.length() < 0.3:
			continue
		var across := Vector3(-along.z, 0.0, along.x).normalized()
		for fraction in [0.15, 0.3, 0.45, 0.6, 0.75, 0.9]:
			var mid := a.lerp(b, float(fraction)) + Vector3.UP * 0.04
			for offset in [-0.3, -0.1, 0.1, 0.3]:
				var point := mid + across * float(offset)
				if not covered(arena, camera, point) and on_screen(camera, point):
					on_band += 1
					if blood_red(pixel_at(image, camera, point)):
						on_ok += 1
			for offset in [-1.0, 1.0]:
				var point := mid + across * float(offset) * (BloodTrail.TRAIL_WIDTH * 0.5 + 0.25)
				if not covered(arena, camera, point) and on_screen(camera, point):
					off_band += 1
					if blood_red(pixel_at(image, camera, point)):
						off_red += 1
	return {"on": on_band, "on_ok": on_ok, "off": off_band, "off_red": off_red}


func atlas_entries() -> Dictionary:
	# Rect position -> [kind, variant, frame] for every Reaper atlas cell.
	var result := {}
	for kind: int in [Art.Kind.DROPS, Art.Kind.BEAD, Art.Kind.SPLASH, Art.Kind.DUST, Art.Kind.MOTE, Art.Kind.SOUL, Art.Kind.CHARGE]:
		for variant in range(Art.variant_count(kind)):
			for frame in range(Art.frame_count(kind)):
				var entry := Art.cell(kind, variant, frame)
				if entry.size() == 3:
					result[(entry[0] as Rect2i).position] = [kind, variant, frame]
	return result


func _ray_hits_capsule(mesh_node: MeshInstance3D, world: Vector3, toward_camera: Vector3) -> bool:
	# Exact: does the ray from `world` toward the (orthographic) camera pass
	# through the body's VISIBLE capsule? Tested in the mesh's local space, so
	# its current transform (incl. a hit-squash scale) is honoured.
	var capsule := mesh_node.mesh as CapsuleMesh
	var to_local := mesh_node.global_transform.affine_inverse()
	var origin := to_local * world
	var direction := (to_local.basis * toward_camera).normalized()
	var half := maxf(capsule.height * 0.5 - capsule.radius, 0.0)
	var points := Geometry3D.get_closest_points_between_segments(origin, origin + direction * 200.0,
		Vector3(0.0, -half, 0.0), Vector3(0.0, half, 0.0))
	return points.size() == 2 and points[0].distance_to(points[1]) <= capsule.radius


func _behind_sprite(sprite: SpriteBase3D, world: Vector3, camera: Camera3D) -> bool:
	# A camera-facing billboard: the texel is hidden when it projects inside
	# the sprite's current frame rect AND lies behind the sprite plane. The
	# whole rect counts (conservative: transparent sprite texels included).
	# Only camera-facing billboards stand upright between an accent and the
	# camera; a flat ground sprite (the player's Shadow decal) never hides one.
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


func occluded(arena: Node, camera: Camera3D, world: Vector3) -> bool:
	# EXACT occlusion of an upright accent texel by the bodies really drawn:
	# enemy capsule meshes (their current transform) and the player's visible
	# billboard sprite. Bodies without a capsule mesh fall back to covered()'s
	# conservative screen capsule. Unlike covered(), a texel drawn IN FRONT of
	# a body is not excluded: that is exactly what the accent must survive.
	var toward_camera := camera.global_basis.z.normalized()
	for enemy: Node in arena.enemies.get_children():
		if not is_instance_valid(enemy) or not (enemy is Node3D) or not (enemy as Node3D).is_visible_in_tree():
			continue
		var visual := enemy.get("visual_root") as MeshInstance3D
		if visual != null and visual.mesh is CapsuleMesh:
			if visual.is_visible_in_tree() and _ray_hits_capsule(visual, world, toward_camera):
				return true
		elif _covered_by(camera, enemy as Node3D, ENEMY_SCREEN_HEIGHT, ENEMY_SCREEN_HALF_WIDTH, world):
			return true
	var hero: Node3D = arena.player
	for child: Node in hero.get_children():
		if child is SpriteBase3D and (child as SpriteBase3D).is_visible_in_tree() \
				and _behind_sprite(child as SpriteBase3D, world, camera):
			return true
		if child is MeshInstance3D and (child as MeshInstance3D).is_visible_in_tree() \
				and (child as MeshInstance3D).mesh is CapsuleMesh and _ray_hits_capsule(child as MeshInstance3D, world, toward_camera):
			return true
	return false


func _covered_by(camera: Camera3D, node: Node3D, height: float, half_width: float, point: Vector3) -> bool:
	var per_metre := float(root.get_visible_rect().size.y) / maxf(camera.size, 0.001)
	var screen := camera.unproject_position(point)
	var feet := camera.unproject_position(node.global_position)
	var head := camera.unproject_position(node.global_position + Vector3.UP * height)
	return Geometry2D.get_closest_point_to_segment(screen, feet, head).distance_to(screen) <= half_width * per_metre


func upright_pixels(arena: Node, image: Image) -> Dictionary:
	# READ BACK every drawn instance of the ONE Reaper view, decode its atlas
	# cell and compare each uncovered opaque texel with its own colour.
	var camera: Camera3D = arena.camera
	var view := fx_of(arena).view_node()
	var multimesh := view.multimesh
	var atlas := Art.atlas_image()
	var size_value := Vector2(atlas.get_width(), atlas.get_height())
	var cells := atlas_entries()
	var kinds := {}
	var sampled := 0
	var matched := 0
	var undecoded := 0
	var hidden := 0
	for index in range(multimesh.visible_instance_count):
		var placed := view.global_transform * multimesh.get_instance_transform(index)
		var data := multimesh.get_instance_custom_data(index)
		var origin := Vector2i(roundi(data.r * size_value.x), roundi(data.g * size_value.y))
		var cell_size := Vector2i(roundi(data.b * size_value.x), roundi(data.a * size_value.y))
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
				# Depth-aware: only a texel really BEHIND a drawn body is skipped;
				# accents drawn in front of a surviving body are tested.
				if occluded(arena, camera, world):
					hidden += 1
					continue
				sampled += 1
				var seen := pixel_at(image, camera, world)
				if absf(seen.r - texel.r) <= COLOR_TOLERANCE and absf(seen.g - texel.g) <= COLOR_TOLERANCE \
						and absf(seen.b - texel.b) <= COLOR_TOLERANCE:
					matched += 1
	return {"instances": multimesh.visible_instance_count, "undecoded": undecoded, "kinds": kinds, "sampled": sampled,
		"matched": matched, "occluded": hidden}


func check_upright_pixels(arena: Node, label: String, want_kind: int) -> void:
	if not rendering() or last_image == null:
		check(not rendering(), "%s: a rendered frame exists for the upright proof" % label)
		return
	var proof := upright_pixels(arena, last_image)
	print("info: %s upright pixels %s" % [label, str(proof)])
	check(int(proof["undecoded"]) == 0 and int((proof["kinds"] as Dictionary).get(want_kind, 0)) >= 1
		and int(proof["sampled"]) >= 6 and float(proof["matched"]) >= 0.7 * float(proof["sampled"]),
		"%s: PIXEL PROOF read-back instances decode to the atlas (kind %d present) and %d/%d uncovered texels show their own colour"
		% [label, want_kind, int(proof["matched"]), int(proof["sampled"])])


func _finish_hit_feedback(arena: Node) -> Array:
	# ART-DETAIL only: finish the EXISTING hit-feedback tween of every living
	# enemy (its own fade + callback). No clock, model or enemy is advanced,
	# hidden or freed. Returns the frozen material states for the restore.
	var saved: Array = []
	for enemy: Node in arena.enemies.get_children():
		if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
			continue
		var tween := enemy.get("hit_tween") as Tween
		var material := enemy.get("hit_material") as StandardMaterial3D
		if tween == null or material == null or not tween.is_valid() or not tween.is_running():
			continue
		saved.append([material, material.emission_enabled, material.emission, material.emission_energy_multiplier])
		tween.custom_step(1.0)
	return saved


func live_slot(fx: Fx, variant: int) -> Dictionary:
	var best := {}
	for entry: Dictionary in fx.sectors():
		if int(entry["variant"]) == variant and (best.is_empty() or int(entry["order"]) > int(best["order"])):
			best = entry
	return best


# ----------------------------------------------------------------- swings --

func _swing_still(arena: Node, size_value: Vector2i, file_name: String, direction: Vector3, note: String) -> Dictionary:
	swing(arena, direction)
	var slot := live_slot(fx_of(arena), Art.SWING_NORMAL)
	var stats: WeaponStats = arena.player.get_stats()
	check(not slot.is_empty() and int(slot["u_frame"]) == 0 and absf(float(slot["u_reach"]) - stats.melee_reach) < 0.0001,
		"%s: the live slot is the real swing at frame 0 (reach %.2f, arc %.1f)" % [file_name, float(slot.get("u_reach", -1.0)),
		rad_to_deg(float(slot.get("u_half_angle", 0.0))) * 2.0])
	await capture(arena, file_name, size_value, "actual-layout", note, {"slot": sector_summary(fx_of(arena))})
	check_sector_pixels(arena, slot, file_name)
	return slot


func _swings(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(7171)
	var hero: Node3D = arena.player
	var fx := fx_of(arena)
	# Surviving walkers along the real arc (inside the reach).
	for offset in [Vector3(2.2, 0.0, -1.0), Vector3(2.0, 0.0, 1.3)]:
		spawn(arena, offset, 80.0)
	await step(2)
	await _swing_still(arena, size_value, "swing-base-f0-%s" % tag, Vector3.RIGHT, INSTANT)
	await step(7)
	check(int(live_slot(fx, Art.SWING_NORMAL).get("u_frame", -1)) == 2, "%s: 7 steps later the swing shows its crescent frame 2" % tag)
	await capture(arena, "swing-base-f2-%s" % tag, size_value, "actual-layout", "crescent frame: rim on the leading third, dark trailing cells")
	await step(30)
	give_build(arena, [[&"long_reach", 3]], "%s long reach" % tag)
	await _swing_still(arena, size_value, "swing-longreach-f0-%s" % tag, Vector3(0.7, 0.0, -0.7).normalized(), INSTANT)
	await step(30)
	give_build(arena, [[&"wide_sweep", 3]], "%s wide sweep" % tag)
	await _swing_still(arena, size_value, "swing-widesweep-f0-%s" % tag, Vector3(-0.3, 0.0, 1.0).normalized(), INSTANT)
	await step(30)
	# Five skills: Long Reach, Wide Sweep (Whirlwind's prerequisite), Whirlwind,
	# Sharpened Edge -> Bleeding Edge.
	give_build(arena, [[&"whirlwind", 1], [&"sharpened_edge", 1], [&"bleeding_edge", 1]], "%s whirlwind" % tag)
	var whirls_before := fx.whirlwinds
	hero.set("swing_counter", int((hero.get_stats() as WeaponStats).whirlwind_every) - 1)
	swing(arena, Vector3.LEFT)
	var ring := live_slot(fx, Art.SWING_NORMAL)
	check(fx.whirlwinds == whirls_before + 1 and not ring.is_empty() and bool(ring["u_whirl"]) and int(ring["u_frame"]) == 0,
		"%s: the swing resolved as a REAL Whirlwind (whirlwinds %d -> %d; full ring, frame 0)" % [tag, whirls_before, fx.whirlwinds])
	await capture(arena, "whirlwind-f0-%s" % tag, size_value, "actual-layout", INSTANT)
	check_sector_pixels(arena, ring, "whirlwind-f0-%s" % tag)
	var frozen := [fx.clock(), str(fx.sectors().map(func(entry: Dictionary) -> int: return int(entry["u_frame"]))),
		float(arena.elapsed_time)]
	var saved := _finish_hit_feedback(arena)
	await capture(arena, "whirlwind-f0-artdetail-%s" % tag, size_value, "art-detail",
		"ART-DETAIL (not an actual-layout frame): same frozen state as whirlwind-f0; only the existing hit-feedback tweens were finished (Tween.custom_step); the frozen material state is restored afterwards",
		{"finished_hit_tweens": saved.size()})
	for entry: Array in saved:
		var material := entry[0] as StandardMaterial3D
		material.emission_enabled = bool(entry[1])
		material.emission = entry[2] as Color
		material.emission_energy_multiplier = float(entry[3])
	check([fx.clock(), str(fx.sectors().map(func(entry: Dictionary) -> int: return int(entry["u_frame"]))),
		float(arena.elapsed_time)] == frozen, "%s whirlwind art-detail: every model / effect clock unchanged and restored" % tag)
	await step(8)
	check(int(live_slot(fx, Art.SWING_NORMAL).get("u_frame", -1)) == 2, "%s: the Whirlwind sickles moved on (frame 2)" % tag)
	await capture(arena, "whirlwind-f2-%s" % tag, size_value, "actual-layout", "two offset sickle accents one step further round")
	check_clock("%s swings" % tag)


# ----------------------------------------------------------------- skills --

func _skills(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(7272)
	var camera: Camera3D = arena.camera
	var hero: Node3D = arena.player
	var fx := fx_of(arena)
	# Five skills, no Whirlwind: Harvest, Sharpened -> Bleeding -> Blood Path,
	# Heavy Slash (Soul Harvest).
	give_build(arena, [[&"harvest_swing", 1], [&"sharpened_edge", 1], [&"bleeding_edge", 1], [&"blood_path", 1],
		[&"heavy_slash", 1]], "%s skills" % tag)
	var trio: Array[Node3D] = []
	for offset in [Vector3(2.0, 0.0, 0.3), Vector3(2.2, 0.0, -0.6), Vector3(2.4, 0.0, 1.0)]:
		trio.append(spawn(arena, offset, 80.0))
	await step(2)
	# Bleed drops on the three ACCEPTED applications of a real swing.
	swing(arena, Vector3.RIGHT)
	check(fx.live_count(Art.Effect.DROPS) == 3 and bool(hero.get("harvest_ready")),
		"%s: three accepted bleeds -> three drop accents; the 3-target swing stored a TRUE charge" % tag)
	await capture(arena, "bleed-drops-%s" % tag, size_value, "actual-layout", INSTANT)
	check_upright_pixels(arena, "bleed-drops-%s" % tag, Art.Kind.DROPS)
	await step(20)
	check(fx.charge_shown() and fx.live_count(Art.Effect.DROPS) == 0, "%s: the stored charge shows its glyph" % tag)
	await capture(arena, "harvest-charge-%s" % tag, size_value, "actual-layout", "a TRUE stored Harvest Swing charge")
	check_upright_pixels(arena, "harvest-charge-%s" % tag, Art.Kind.CHARGE)
	await step(20)
	swing(arena, Vector3.RIGHT)
	var main := live_slot(fx, Art.SWING_HARVEST)
	var after := live_slot(fx, Art.SWING_AFTER)
	check(not main.is_empty() and not after.is_empty() and float(after["u_reach"]) < float(main["u_reach"]),
		"%s: the consumed swing: HARVEST edge + INSET afterimage" % tag)
	await capture(arena, "harvest-consumed-f0-%s" % tag, size_value, "actual-layout", INSTANT)
	check_sector_pixels(arena, main, "harvest-consumed-f0-%s" % tag)
	await step(3)
	await capture(arena, "harvest-consumed-after-%s" % tag, size_value, "actual-layout", "the inset afterimage frame (one frame late)",
		{"after_frame": int(live_slot(fx, Art.SWING_AFTER).get("u_frame", -1))})
	# A REAL transfer: the source's next primary tick kills it.
	await step(30)
	arena.combat.clear_transient_actors(null)
	var source := spawn(arena, Vector3(0.0, 0.0, 2.0), 80.0)
	var recipient := spawn(arena, Vector3(2.5, 0.0, 2.7), 80.0)
	await step(2)
	swing(arena, Vector3.BACK)
	source.set("health", 0.001)
	var spread: RefCounted = arena.combat.bleed_spread
	var before := int(spread.get("transfers"))
	var moved := await step_until(func() -> bool: return int(spread.get("transfers")) > before, 60)
	check(moved and fx.live_count(Art.Effect.TRANSFER) == 1 and on_screen(camera, recipient.global_position),
		"%s: ONE real accepted transfer is live (beads toward the recipient)" % tag)
	await capture(arena, "bleed-transfer-%s" % tag, size_value, "actual-layout", "the frame right after the real transfer")
	check_upright_pixels(arena, "bleed-transfer-%s" % tag, Art.Kind.BEAD)
	# Sand Step: start dust, then a wall-blocked dash that still bends the Blood
	# Path along the wall (a bleeding walker on the way activates it).
	await step(30)
	arena.combat.clear_transient_actors(null)
	var bleeder := spawn(arena, Vector3(1.6, 0.0, 0.0), 80.0)
	await step(2)
	swing(arena, Vector3.RIGHT)
	await step(40)
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.4, 2.0, 8.0)
	shape.shape = box
	wall.add_child(shape)
	arena.add_child(wall)
	wall.global_position = hero.global_position + Vector3(3.4, 1.0, 0.0)
	wall.rotation = Vector3(0.0, deg_to_rad(-30.0), 0.0)
	await step(2)
	hero.set("dash_cooldown_remaining", 0.0)
	hero.call("request_dash", Vector3(1.0, 0.0, 0.25).normalized())
	await step(1)
	check(fx.live_count(Art.Effect.DUST) == 1 and bool(bleeder.call("has_active_bleed")), "%s: the real dash start puff is live" % tag)
	await capture(arena, "sandstep-start-%s" % tag, size_value, "actual-layout", "first dash step; test wall angled 30 degrees ahead")
	check_upright_pixels(arena, "sandstep-start-%s" % tag, Art.Kind.DUST)
	var ended := await step_until(func() -> bool: return not fx.dash_open(), 30)
	var trail: BloodTrail = arena.combat.blood_trail
	check(ended and fx.live_count(Art.Effect.DUST) >= 1 and trail.segment_count() >= 2,
		"%s: the dash ended at the wall (end puff live) and the Blood Path bent along it (%d segments)" % [tag, trail.segment_count()])
	await capture(arena, "sandstep-end-wall-%s" % tag, size_value, "actual-layout", "wall-blocked dash end + bent Blood Path band",
		{"segments": str(trail.all_segments())})
	if rendering() and last_image != null:
		var proof := band_pixels(arena, last_image)
		print("info: %s band pixels %s" % [tag, str(proof)])
		check(int(proof["on"]) >= 10 and float(proof["on_ok"]) >= 0.6 * float(proof["on"])
			and float(proof["off_red"]) <= 0.15 * float(maxi(int(proof["off"]), 1)),
			"%s: PIXEL PROOF dark-red cells on the real segments (%d/%d), none beyond TRAIL_WIDTH (%d/%d)"
			% [tag, int(proof["on_ok"]), int(proof["on"]), int(proof["off_red"]), int(proof["off"])])
	else:
		check(not rendering(), "%s: a rendered frame exists for the band proof" % tag)
	wall.queue_free()
	# Soul Harvest: one real activation.
	await step(30)
	arena.combat.clear_transient_actors(null)
	hero.set("soul_kill_counter", int((hero.get_stats() as WeaponStats).soul_harvest_every) - 1)
	spawn(arena, Vector3(2.0, 0.0, 0.0), 0.01)
	await step(2)
	swing(arena, Vector3.RIGHT)
	await step(2)
	check(fx.live_count(Art.Effect.SOUL) == 1 and bool(hero.call("is_soul_harvest_active")),
		"%s: one pale accent for the real Soul Harvest activation" % tag)
	await capture(arena, "soul-harvest-%s" % tag, size_value, "actual-layout", "")
	check_upright_pixels(arena, "soul-harvest-%s" % tag, Art.Kind.SOUL)
	check_clock("%s skills" % tag)


# --------------------------------------------------------------- combined --

func _combined(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(7373)
	var camera: Camera3D = arena.camera
	var hero: Node3D = arena.player
	var fx := fx_of(arena)
	# Legal five skills (no sixth Long Reach); give() grants N ranks, so
	# Bleeding Edge 3 is one entry (rank 1 -> 3), never a second +3.
	give_build(arena, [[&"sharpened_edge", 1], [&"bleeding_edge", 3], [&"wide_sweep", 1], [&"whirlwind", 1],
		[&"blood_path", 1]], "%s combined" % tag)
	var whirls_before := fx.whirlwinds
	var feet := hero.global_position
	for index in range(10):
		var angle := TAU * float(index) / 10.0
		spawn(arena, Vector3(cos(angle), 0.0, sin(angle)) * 2.4, 80.0)
	await step(2)
	# The hazard layout of the Scattergunner heavy case, centred on the MIDDLE
	# of the late Sand Step (feet .. feet + 4.5 m east), so everything stays on
	# camera at 640x480 from the dash's real end.
	var mid := feet + Vector3(2.25, 0.0, 0.0)
	var slam_center := mid + Vector3(-5.0, 0.0, -4.8)
	var lava_points: Array[Vector3] = [slam_center]
	for index in range(6):
		var angle := TAU * float(index) / 6.0
		lava_points.append(slam_center + Vector3(cos(angle), 0.0, sin(angle)) * 4.4)
	var poison_points: Array[Vector3] = [mid + Vector3(-8.5, 0.0, 3.0), mid + Vector3(-3.8, 0.0, 5.0), mid + Vector3(1.2, 0.0, 6.0)]
	var puddle := (load(BLOATED) as EnemyDefinition).death_hazard
	for index in range(1, lava_points.size()):
		arena.hazards.request_hazard(load(PULSE), lava_points[index])
	for point in poison_points:
		arena.hazards.request_hazard(puddle, point)
	arena.hazards.flush_now()
	var cure: Node3D = arena.cures.spawn_cure(mid + Vector3(-1.0, 0.0, 2.0), false)
	var shard_id: int = arena.shards.drop(mid + Vector3(2.5, 0.0, 2.5), 6)
	var tick := 0
	while tick < COMBINED_TICKS:
		if tick == COMBINED_SLAM_TICK:
			arena.hazards.request_hazard(load(SLAM), slam_center)
			arena.hazards.flush_now()
		if tick == 80:
			# The Blood Path: a real dash east through the bleeding ring.
			hero.set("dash_cooldown_remaining", 0.0)
			hero.call("request_dash", Vector3.RIGHT)
		if tick == COMBINED_TICKS - 2:
			hero.set("swing_counter", int((hero.get_stats() as WeaponStats).whirlwind_every) - 1)
			swing(arena, Vector3.RIGHT)
		elif tick < 72 and float(hero.get("shot_cooldown")) <= 0.0:
			swing(arena, Vector3(cos(float(tick)), 0.0, sin(float(tick))))
		await step(1)
		tick += 1
	var active := {&"boss_slam": 0, &"boss_pulse": 0, &"infectious_puddle": 0}
	var hazards: Array = []
	var shown := true
	for hazard: Node in arena.hazards.get_children():
		if hazard.is_queued_for_deletion():
			continue
		var id: StringName = (hazard.get("definition") as HazardDefinition).id
		var is_active := bool(hazard.call("can_infect"))
		if is_active and active.has(id):
			active[id] = int(active[id]) + 1
		shown = shown and on_screen(camera, (hazard as Node3D).global_position)
		hazards.append({"id": String(id), "phase": int(hazard.get("phase")), "active": is_active,
			"age_s": snappedf(float(hazard.get("age")), 0.0001)})
	var ring := live_slot(fx, Art.SWING_NORMAL)
	var trail: BloodTrail = arena.combat.blood_trail
	var shard: Dictionary = arena.shards.model.get_record(shard_id)
	print("info: %s combined hazards=%s active=%s ring=%s trail=%d records=%s" % [tag, str(hazards), str(active),
		str(sector_summary(fx)), trail.segment_count(), str(record_summary(fx))])
	check(int(active[&"boss_slam"]) == 1 and int(active[&"boss_pulse"]) == 6 and int(active[&"infectious_puddle"]) == 3 and shown,
		"%s combined: ACTIVE lava (1 slam + 6 pulses) and ACTIVE poison (3 puddles) on camera (%s)" % [tag, str(active)])
	check(fx.whirlwinds > whirls_before and not ring.is_empty() and bool(ring["u_whirl"]) and int(ring["u_frame"]) >= 0
		and int(ring["u_frame"]) <= 1, "%s combined: the real Whirlwind ring is live (frame %d, whirlwinds %d -> %d)"
		% [tag, int(ring.get("u_frame", -1)), whirls_before, fx.whirlwinds])
	check(trail.segment_count() >= 1 and fx.live_count(Art.Effect.DROPS) >= 1,
		"%s combined: the live Blood Path band and accepted-bleed drops coexist" % tag)
	check(cure != null and is_instance_valid(cure) and on_screen(camera, cure.global_position) and not shard.is_empty()
		and on_screen(camera, shard.get("pos", Vector3.INF)) and on_screen(camera, hero.global_position)
		and arena.hazards.find_touching(hero.global_position) == null,
		"%s combined: player, Cure and Mutation Shards live on screen; the player stands safe" % tag)
	check(fx.live_count() <= Fx.MAX_RECORDS and fx.live_sectors() <= Fx.SECTOR_SLOTS and trail.segment_count() <= BloodTrail.MAX_SEGMENTS,
		"%s combined: renderer budgets and the 24-segment cap hold" % tag)
	await capture(arena, "combined-hazards-%s" % tag, size_value, "actual-layout",
		"ACTIVE lava (boss_slam + 6 boss_pulse) and ACTIVE poison (3 infectious_puddle) with a live Bleeding Edge Whirlwind, Blood Path band and drops; hazards requested at staged ticks so their unchanged data timings overlap - NOT the natural boss schedule; readability is judged visually (no numeric claim)",
		{"hazards": hazards})
	check_clock("%s combined" % tag)


# --------------------------------------------------------------- sequence --

func _sequence(size_value: Vector2i) -> void:
	var arena: Node = await new_arena(7474)
	var hero: Node3D = arena.player
	var fx := fx_of(arena)
	give_build(arena, WHIRL_BLEED_PATH, "sequence")
	for index in range(6):
		var angle := TAU * float(index) / 6.0
		spawn(arena, Vector3(cos(angle), 0.0, sin(angle)) * 2.0, 80.0)
	await step(2)
	var whirls_before := fx.whirlwinds
	hero.set("swing_counter", int((hero.get_stats() as WeaponStats).whirlwind_every) - 1)
	swing(arena, Vector3.RIGHT)
	var opening := live_slot(fx, Art.SWING_NORMAL)
	check(fx.whirlwinds == whirls_before + 1 and not opening.is_empty() and bool(opening["u_whirl"]),
		"sequence: the opening swing is a REAL Whirlwind (whirlwinds %d -> %d)" % [whirls_before, fx.whirlwinds])
	var trigger := clocks()
	var gaps_ok := true
	var previous := {}
	var frames_seen := {}
	for index in range(SEQUENCE_FRAMES):
		if index == 4:
			hero.set("dash_cooldown_remaining", 0.0)
			hero.call("request_dash", Vector3.RIGHT)
		var now := clocks()
		if not previous.is_empty():
			var want := float(SEQUENCE_STEPS) / float(Engine.physics_ticks_per_second)
			gaps_ok = gaps_ok and absf(float(now["physics_s"]) - float(previous["physics_s"]) - want) <= CLOCK_TOLERANCE \
				and absf(float(now["process_s"]) - float(previous["process_s"]) - want) <= CLOCK_TOLERANCE
		previous = now
		var ring := live_slot(fx, Art.SWING_NORMAL)
		if not ring.is_empty():
			frames_seen[int(ring["u_frame"])] = true
		await capture(arena, "seq-%03d" % index, size_value, "sequence",
			"every 5 physics steps (12 fps, measured) from a Bleeding Edge Whirlwind; Sand Step + Blood Path from seq-004",
			{"steps_since_swing": index * SEQUENCE_STEPS,
				"seconds_since_swing": float(now.get("physics_s", 0.0)) - float(trigger.get("physics_s", 0.0))})
		await step(SEQUENCE_STEPS)
	check(frames_seen.has(0) and frames_seen.size() >= 3 and fx.live_sectors() == 0, "sequence: the ring stepped through its frames and ended (%s)"
		% str(frames_seen.keys()))
	check(int(fx.dashes_seen) == 1 and int(fx.spawned.get(Art.Effect.DUST, 0)) == 2, "sequence: one dash with its start and end puffs")
	check(gaps_ok and not trigger.is_empty(), "sequence: consecutive frames are exactly %d steps apart on both clocks" % SEQUENCE_STEPS)
	check_clock("sequence")


# ------------------------------------------------------------- far origin --

func _far_origin(size_value: Vector2i) -> void:
	var views := {}
	for file_name: String in FAR_TARGETS:
		var target: Vector3 = FAR_TARGETS[file_name]
		var arena: Node = await new_arena(7575)
		var camera: Camera3D = arena.camera
		var hero: Node3D = arena.player
		give_build(arena, [[&"sharpened_edge", 1], [&"bleeding_edge", 1]], file_name)
		var feet := Vector3.INF
		for attempt in range(8):
			var candidate := target + Vector3(0.0, 0.0, 6.0 * float(attempt))
			hero.global_position = Vector3(candidate.x, hero.global_position.y, candidate.z)
			hero.set("velocity", Vector3.ZERO)
			await step(4)
			var here := hero.global_position
			if Vector2(here.x - candidate.x, here.z - candidate.z).length() < 0.05:
				feet = here
				break
		check(feet.is_finite() and (absf(feet.x) > OLD_CULL_EXTENT or absf(feet.z) > OLD_CULL_EXTENT),
			"%s: the player really stands at %s, beyond the old +-%d m box" % [file_name, str(feet), int(OLD_CULL_EXTENT)])
		for offset in [Vector3(2.0, 0.0, 0.4), Vector3(1.8, 0.0, -0.8)]:
			spawn(arena, offset, 80.0)
		await step(2)
		hero.set("dash_cooldown_remaining", 0.0)
		hero.call("request_dash", Vector3.LEFT)
		await step(2)
		swing(arena, Vector3.RIGHT)
		var fx := fx_of(arena)
		fx.refresh()
		var view := fx.view_node()
		views[view.multimesh] = true
		var box: AABB = view.custom_aabb
		var drawn := view.multimesh.visible_instance_count
		var quad := Art.upright_quad().get_aabb()
		var corners := 0
		var outside := 0
		for index in range(drawn):
			var instance := view.multimesh.get_instance_transform(index)
			for corner: Vector3 in [quad.position, quad.position + Vector3(quad.size.x, 0.0, 0.0),
					quad.position + Vector3(0.0, quad.size.y, 0.0), quad.position + Vector3(quad.size.x, quad.size.y, 0.0)]:
				corners += 1
				if not box.has_point(instance * corner):
					outside += 1
		var world_box := view.global_transform * box
		var old_box := AABB(Vector3(-OLD_CULL_EXTENT, -64.0, -OLD_CULL_EXTENT), Vector3(OLD_CULL_EXTENT * 2.0, 128.0, OLD_CULL_EXTENT * 2.0))
		check(rendering() and drawn >= 3 and corners == drawn * 4 and outside == 0 and box.size.length() < 64.0
			and not old_box.intersects(world_box),
			"%s: the bounds %s enclose all %d READ-BACK quad corners (%d outside) beyond the old origin box (real renderer required)"
			% [file_name, str(world_box), corners, outside])
		# The swing is resolved AFTER two dash steps west: its centre is the
		# player's CURRENT position (the slot's own recorded centre), not the
		# pre-dash `feet`. The node's bounds must enclose the full real reach
		# around THAT centre in all four horizontal directions.
		var slot := live_slot(fx, Art.SWING_NORMAL)
		var node := slot.get("node", null) as MeshInstance3D
		var swing_center: Vector3 = slot.get("center", Vector3.INF)
		var now_at := hero.global_position
		var dashed := Vector2(swing_center.x - feet.x, swing_center.z - feet.z).length() if feet.is_finite() else 0.0
		var node_box := node.global_transform * node.get_aabb() if node != null else AABB()
		var reach := float(slot.get("u_reach", 0.0))
		var enclosed := node != null and swing_center.is_finite() and reach > 0.0
		if enclosed:
			var grown := node_box.grow(0.001)
			for direction: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]:
				var edge := swing_center + direction * reach
				enclosed = enclosed and grown.has_point(Vector3(edge.x, node_box.get_center().y, edge.z))
		check(enclosed and Vector2(swing_center.x - now_at.x, swing_center.z - now_at.z).length() < 0.05 and dashed > 0.1
			and on_screen(camera, swing_center + Vector3.RIGHT * reach * 0.8),
			"%s: the sector node's bounds %s enclose the real reach %.2f around the CURRENT swing centre %s (player %s, %.2f m from the pre-dash feet) and it projects on screen"
			% [file_name, str(node_box), reach, str(swing_center), str(now_at), dashed])
		await capture(arena, file_name, size_value, "actual-layout",
			"debug placement: the real player was moved beyond the old fixed +-2048 m culling box; a real dash west and a swing east",
			{"player_before_dash": str(feet), "swing_center": str(swing_center), "world_bounds": str(world_box)})
		check_sector_pixels(arena, slot, file_name)
	check(views.size() == 2, "every run composed its own single view")
	check_clock("farorigin")


# ------------------------------------------------------------------- load --

func _load_case() -> void:
	await set_window(Vector2i(1280, 720))
	var arena: Node = await new_arena(7676)
	var hero: Node3D = arena.player
	# Legal five skills at their heaviest ranks (no sixth card): Bleeding Edge 3
	# (3 spread targets), Wide Sweep 3, Whirlwind 3 (every 3rd swing), Blood Path 3.
	give_build(arena, [[&"sharpened_edge", 1], [&"bleeding_edge", 3], [&"wide_sweep", 3], [&"whirlwind", 3],
		[&"blood_path", 3]], "load")
	var fx := fx_of(arena)
	var trail: BloodTrail = arena.combat.blood_trail
	var spread: RefCounted = arena.combat.bleed_spread
	var slam := load(SLAM) as HazardDefinition
	var pulse := load(PULSE) as HazardDefinition
	var puddle := (load(BLOATED) as EnemyDefinition).death_hazard
	paused = false
	var frame_usec := PackedInt64Array()
	var draw_peak := 0
	var drawn_peak := 0
	var enemy_peak := 0
	var segment_peak := 0
	var pending_peak := 0
	var next_wave := 0.0
	var next_hazard := 0.5
	var next_dash := 1.0
	var aim := 0.0
	var started := Time.get_ticks_usec()
	var last := started
	var elapsed := 0.0
	while elapsed < LOAD_SECONDS:
		await process_frame
		var now := Time.get_ticks_usec()
		frame_usec.append(now - last)
		last = now
		elapsed = float(now - started) / 1000000.0
		if elapsed >= next_wave:
			next_wave += 1.0
			for index in range(12):
				var angle := TAU * float(index) / 12.0 + elapsed
				spawn(arena, Vector3(cos(angle), 0.0, sin(angle)) * (2.2 + float(index % 3)), 2.0 + float(index % 4))
		if elapsed >= next_hazard:
			next_hazard += 3.0
			var center := hero.global_position + Vector3(0.0, 0.0, -9.0)
			arena.hazards.request_hazard(slam, center)
			for index in range(6):
				var angle := TAU * float(index) / 6.0 + elapsed
				arena.hazards.request_hazard(pulse, center + Vector3(cos(angle), 0.0, sin(angle)) * 5.5)
			arena.hazards.request_hazard(puddle, hero.global_position + Vector3(6.0, 0.0, 2.0))
		if elapsed >= next_dash:
			next_dash += 1.5
			hero.call("request_dash", Vector3(cos(aim), 0.0, sin(aim)))
		if float(hero.get("shot_cooldown")) <= 0.0:
			aim += 0.4
			arena.player._perform_attack(Vector3(cos(aim), 0.0, sin(aim)))
		draw_peak = maxi(draw_peak, int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)))
		drawn_peak = maxi(drawn_peak, fx.drawn_instances)
		enemy_peak = maxi(enemy_peak, int(arena.director.live_enemy_count()))
		segment_peak = maxi(segment_peak, trail.segment_count())
		pending_peak = maxi(pending_peak, int(spread.call("pending_count")))
	paused = true
	var sorted := frame_usec.duplicate()
	sorted.sort()
	var count := sorted.size()
	var dropped := fx.sector_overflowed + fx.throttled_bleeds + fx.throttled_transfers
	for effect: Variant in fx.overflowed:
		dropped += int(fx.overflowed[effect])
	var p50 := float(sorted[count >> 1]) / 1000.0
	var p95 := float(sorted[mini(count - 1, int(count * 0.95))]) / 1000.0
	var p99 := float(sorted[mini(count - 1, int(count * 0.99))]) / 1000.0
	print("info: load %.1f s frames=%d p50=%.2f ms p95=%.2f ms p99=%.2f ms max=%.2f ms draw_calls_peak=%d upright_peak=%d records_peak=%d sectors_peak=%d dropped_decoration=%d spawned=%s swings=%s enemies_peak=%d trail_segments_peak=%d spread_pending_peak=%d renderer=%s (MACHINE-DEPENDENT INFORMATION, not an FPS promise)"
		% [elapsed, count, p50, p95, p99, float(sorted[count - 1]) / 1000.0, draw_peak, drawn_peak, fx.peak_records,
		fx.peak_sectors, dropped, str(fx.spawned), str(fx.swings_by_variant), enemy_peak, segment_peak, pending_peak,
		RenderingServer.get_current_rendering_method()])
	manifest.append({"load": {"seconds": elapsed, "frames": count, "p50_ms": p50, "p95_ms": p95, "p99_ms": p99,
		"draw_calls_peak": draw_peak, "upright_peak": drawn_peak, "records_peak": fx.peak_records, "sectors_peak": fx.peak_sectors,
		"dropped_decoration": dropped, "enemies_peak": enemy_peak, "trail_segments_peak": segment_peak,
		"spread_pending_peak": pending_peak, "renderer": RenderingServer.get_current_rendering_method(),
		"machine": {"adapter": RenderingServer.get_video_adapter_name(), "vendor": RenderingServer.get_video_adapter_vendor(),
			"cpu": OS.get_processor_name(), "threads": OS.get_processor_count()},
		"note": "machine-dependent information, not an FPS promise (wall-clock frame times; with --fixed-fps the simulation runs at its own fixed step)"}})
	check(count > 10 and int(fx.swings_by_variant.get(Art.SWING_NORMAL, 0)) > 5 and fx.whirlwinds >= 1,
		"the load case ran (%d frames) with real Whirlwinds (%d)" % [count, fx.whirlwinds])
	check(fx.peak_records <= Fx.MAX_RECORDS and fx.peak_sectors <= Fx.SECTOR_SLOTS and drawn_peak <= Fx.MAX_UPRIGHT,
		"Reaper records / slots / instances stayed bounded (%d / %d / %d)" % [fx.peak_records, fx.peak_sectors, drawn_peak])
	check(segment_peak <= BloodTrail.MAX_SEGMENTS and pending_peak <= 32, "Blood Path <= 24 segments, spread queue <= 32")
	check(enemy_peak <= 240 and arena.hazards.get_child_count() <= 12, "enemy and hazard caps hold")
	check(dropped >= 0 and int(fx.spawned.get(Art.Effect.DROPS, 0)) > 0, "decoration was produced and dropped only as decoration")
	arena.combat.clear_attack_presentation()
	check(fx.live_count() == 0 and fx.live_sectors() == 0, "clearing leaves no accent or sector behind")


func _write_manifest() -> void:
	var path := Paths.output_file(OUTPUT, "manifest.json")
	var handle := FileAccess.open(path, FileAccess.WRITE)
	if handle == null:
		print("info: could not write ", path)
		return
	handle.store_string(JSON.stringify({"generator": "tests/visual/reaper_pixel_visual.gd",
		"notes": ["Stills are taken with the tree paused; time advanced only through real physics steps (step(n), audited against CombatController.reaper_fx.clock() and Arena.elapsed_time; run with --fixed-fps 60 --max-fps 60).",
			"kind 'actual-layout' / 'sequence' = the real frozen frame (an INSTANT hit-frame may show a paused white hit flash); kind 'art-detail' = the same frozen model/effect state with only the existing enemy hit-feedback tweens finished, restored afterwards.",
			"Targets are surviving walkers; nothing was hidden or freed for a still.",
			"Fixture staging: immune player, spawning off, Whirlwind counter set to the next swing, a spread source's health lowered so its next real bleed tick kills it, a test wall, hazards requested at staged ticks so their unchanged data timings overlap (not the natural boss schedule), debug placement of the player for the far-origin stills.",
			"Frame times and draw calls are machine-dependent information, not an FPS promise."],
		"clock_audit": clock_audit, "clock_mismatches": clock_failures,
		"captures": manifest}, "  "))
