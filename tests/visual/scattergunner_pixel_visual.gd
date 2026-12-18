extends SceneTree

# ---------------------------------------------------------------------------
# SCATTERGUNNER PIXEL visual fixture (Scattergunner pixel-art pass): captures of the REAL arena,
# camera, render pipeline, Player triggers, pellets, Heavy Impact collisions,
# shards and Backpedal. No mock art: every effect on screen was produced by a
# production event. The tree is PAUSED for every still; time advances only
# through production clocks:
#   step(n)   exactly n PLAYING iterations (CLOCK HANDSHAKE, same corrected
#             helper as tests/visual/gunslinger_pixel_visual.gd)
# Targets are SURVIVING tanks/walkers; nothing is hidden or freed. A surviving
# target's instantaneous white hit flash is existing behaviour and stays in
# the actual-layout stills; ONE separately labelled ART-DETAIL still per size
# finishes ONLY the existing hit-feedback tweens with every model / effect
# clock frozen (and restores the frozen material state afterwards).
# Fixture staging (also in the manifest): immune player, spawning off, a live
# Double Blast chance of 1.0 for the staged triggers, debug placement of the
# player for the far-origin stills, hazard requests at different ticks so the
# unchanged data timings overlap (NOT the natural boss schedule).
#
# CLOCK HANDSHAKE (audited)
# The renderer clock advances in Arena._physics_process (advance_effects);
# Arena.elapsed_time and every hazard age in Arena._process. step(n) waits for
# the next physics_frame emission while paused, unpauses inside it and pauses
# inside the emission that starts iteration n+1, so chained step(1) calls never
# slip a tick. Every call measures CombatController.scatter_fx.clock() and
# Arena.elapsed_time; both must advance exactly n/60 s, which needs ONE process
# frame per physics tick: run with --fixed-fps 60 --max-fps 60 (otherwise the
# audit fails loudly instead of mislabelling stills).
#
# PER WINDOW SIZE (1280x720 and 640x480, WINDOWED, exact PNG size asserted)
#   base-muzzle / -flight / -hit          one plain trigger at a surviving tank
#   doubleblast-primary / -follow         the real primary volley, then the real
#                                         delayed follow-up volley (own muzzle)
#   impact-puff-f0 / -f1 (+ -artdetail)   a CONFIRMED Heavy Impact collision;
#                                         PIXEL PROOF per still: the puff's
#                                         read-back instance, every uncovered
#                                         opaque texel sampled in the saved
#                                         frame (own colour, incl. the texels
#                                         over the live bodies and the stone
#                                         chips) on its projected floor anchor
#   shrapnel-drop / shrapnel-strike       real shards on the floor, a real strike
#   backpedal-dust                        the real Backpedal activation
#   heavy-combined                        combined high-rate build at full
#                                         cadence while ACTIVE lava (slam + six
#                                         pulses) and ACTIVE poison (three
#                                         puddles) coexist on camera with the
#                                         player, a Cure, Mutation Shards and
#                                         live shrapnel; the staged follow-up
#                                         volley is live at the still
# SEQUENCE (1280x720): seq-000..seq-013 every 5 physics steps (12 fps) from a
#   staged Double Blast trigger that also slams a Heavy Impact
# FAR ORIGIN (1280x720): farorigin-pos / farorigin-neg beyond the old +-2048 m
#   box: every drawn quad corner (MultiMesh readback) inside the view bounds
# LOAD (1280x720, ~20 s, INFORMATION ONLY): frame-time p50/p95/p99, draw-call
#   peak, occupancy and dropped / throttled decoration; only caps asserted.
#
#   REAL RENDERER REQUIRED for the readbacks and stills (headless: no
#   captures; the readback checks are skipped and the suite FAILS with an
#   explicit "UNSUPPORTED" line rather than passing).
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 \
#       --script res://tests/visual/scattergunner_pixel_visual.gd [-- --out=<absolute folder>]
#   (renderer: add --rendering-method gl_compatibility for Compatibility)
# Prints "SECTION", "CAPTURE", "info:" and
# "SCATTERGUNNER PIXEL VISUAL captures=N checks=N failures=M sections=K/K";
# a wrong-sized frame fails and is saved only as "<name>.INVALID-<W>x<H>.png".
# All four persistence leases; settings/profile files compared by SHA-256.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Art := preload("res://scripts/presentation/scattergunner_pixel_art.gd")
const Fx := preload("res://scripts/presentation/scattergunner_pixel_fx.gd")
const HazardArt := preload("res://scripts/hazards/hazard_pixel_art.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const TANK := "res://data/enemies/tank.tres"
const WALKER := "res://data/enemies/walker.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const SLAM := "res://data/hazards/boss_slam.tres"
const PULSE := "res://data/hazards/boss_pulse.tres"
const OUTPUT := "scattergunner_pixel_visual"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SCATTERGUNNER := 2
const SEQUENCE_FRAMES := 14
const SEQUENCE_STEPS := 5
const LOAD_SECONDS := 20.0
const CLOCK_TOLERANCE := 0.0001
# Heavy staging (ticks at 60 Hz after the first request): pulses + puddles at
# tick 0, the slam at HEAVY_SLAM_TICK; the staged Double Blast trigger at the
# first tick >= HEAVY_STAGED_TICK with no pending follow-up; the still at the
# first tick >= HEAVY_TICKS that is >= FOLLOW_SHOWN steps after it (bounded by
# HEAVY_MAX_TICKS). Real data timings: puddle ACTIVE 0.6..6.6 s, pulse ACTIVE
# 1.7..2.2 s, slam ACTIVE 1.1..1.6 s of its own age -> ticks 102..131 overlap.
const HEAVY_TICKS := 108
const HEAVY_SLAM_TICK := 36
const HEAVY_STAGED_TICK := 96
const HEAVY_MAX_TICKS := 128
const FOLLOW_SHOWN := 9
const ENEMY_SCREEN_HEIGHT := 2.2
const ENEMY_SCREEN_HALF_WIDTH := 0.6
const OLD_CULL_EXTENT := 2048.0
const FAR_TARGETS := {"farorigin-pos": Vector3(5216.0, 0.0, 3104.0), "farorigin-neg": Vector3(-6304.0, 0.0, -4720.0)}
const FAR_LANE := 5.0
const FAR_LANE_HALF := 1.5
const FAR_ATTEMPTS := 8
const COMBINED_BUILD := [[&"extra_pellets", 3], [&"fast_pump", 2], [&"double_blast", 3], [&"breach_shot", 2],
	[&"shrapnel_charge", 3], [&"stopping_power", 3], [&"backpedal", 1]]

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
# Reachable headless (every capture adds one more size check when rendering).
# Per window size: shots 5 + clock 1, skills 6 + 3 puff-pixel proofs + clock 1
# (incl. the two art-detail checks), heavy 9 + clock 1; once: sequence 4 +
# clock 1, farorigin 5 per origin x 2 + views 1 + clock 1, load 6.
var section_minimums := {"shots": 12, "skills": 20, "heavy": 20, "sequence": 5, "farorigin": 12, "load": 6}
var manifest: Array = []
var clock_audit := {"calls": 0, "ticks": 0, "mismatches": 0, "unmeasured": 0, "worst_physics_error_s": 0.0,
	"worst_process_error_s": 0.0}
var clock_failures: Array = []
var _audit_mark := 0
# The frame grabbed by the latest capture() (null when none was saved).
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
		"renderer": RenderingServer.get_current_rendering_method(), "fx": fx.snapshot(), "bursts": burst_summary(fx),
		"clock": clocks(), "fx_bounds": str(fx.view_node().custom_aabb),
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
	last_image = image


func burst_summary(fx: Fx) -> Array:
	var names := ["muzzle", "pellet", "hit", "impact", "sting", "shard", "dust"]
	var result: Array = []
	for entry: Dictionary in fx.bursts():
		result.append({"kind": names[int(entry["kind"])], "variant": int(entry["variant"]), "frame": int(entry["frame"]),
			"age_s": snappedf(float(entry["age"]), 0.001)})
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
		print("SCATTERGUNNER PIXEL VISUAL UNSUPPORTED MODE headless: no stills, no MultiMesh readbacks (real renderer required)")
	for size_value: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
		var tag := "%dx%d" % [size_value.x, size_value.y]
		begin("shots")
		var settled := await set_window(size_value)
		check(not rendering() or settled, "%s: the window settled (windowed)" % tag)
		await _shots(size_value, tag)
		begin("skills")
		await _skills(size_value, tag)
		begin("heavy")
		await _heavy(size_value, tag)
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
	print("SCATTERGUNNER PIXEL VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures, complete,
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
	session.selected_character = SCATTERGUNNER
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
	return arena.combat.scatter_fx as Fx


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


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": 0},
		hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func give(arena: Node, id: StringName, ranks: int) -> void:
	for index in range(ranks):
		arena.player.apply_upgrade(id)


func fire(arena: Node, direction: Vector3) -> void:
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(direction)


func spawned(arena: Node, kind: int) -> int:
	return int(fx_of(arena).spawned.get(kind, 0))


func muzzles(arena: Node, variant: int) -> int:
	return int(fx_of(arena).muzzles_by_variant.get(variant, 0))


func live_variant(arena: Node, kind: int, variant: int) -> int:
	var count := 0
	for entry: Dictionary in fx_of(arena).bursts():
		if int(entry["kind"]) == kind and int(entry["variant"]) == variant and int(entry["frame"]) >= 0:
			count += 1
	return count


func on_screen(camera: Camera3D, point: Vector3) -> bool:
	return not camera.is_position_behind(point) and root.get_visible_rect().has_point(camera.unproject_position(point))


func styled_pellets(arena: Node) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for bullet: Node in arena.bullets.get_children():
		if bool(bullet.get("scatter_style")) and not bullet.is_queued_for_deletion():
			result.append(bullet as Node3D)
	return result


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


func _running_hit_tweens(arena: Node) -> int:
	var count := 0
	for enemy: Node in arena.enemies.get_children():
		if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
			continue
		var tween := enemy.get("hit_tween") as Tween
		if tween != null and tween.is_valid() and tween.is_running():
			count += 1
	return count


# ------------------------------------------------------------------ shots --

func _shots(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(6161)
	var camera: Camera3D = arena.camera
	var tank := spawn(arena, TANK, Vector3(5.0, 0.0, 0.0), 60.0)
	await step(2)
	var stats: WeaponStats = arena.player.get_stats()
	fire(arena, Vector3.RIGHT)
	check(muzzles(arena, Art.MUZZLE_PRIMARY) == 1 and fx_of(arena).projectile_count() == stats.projectile_count,
		"%s base: ONE primary muzzle over %d real pellets (live stats)" % [tag, stats.projectile_count])
	await capture(arena, "base-muzzle-%s" % tag, size_value)
	await step(3)
	await capture(arena, "base-flight-%s" % tag, size_value)
	var hit := await step_until(func() -> bool: return spawned(arena, Art.Kind.HIT) >= 1, 30)
	check(hit and on_screen(camera, tank.global_position) and float(tank.get("health")) > 0.0,
		"%s base: real contacts on a SURVIVING tank" % tag)
	await capture(arena, "base-hit-%s" % tag, size_value)
	# Double Blast (fixture staging: live chance 1.0 for this trigger).
	arena.combat.clear_transient_actors(tank)
	give(arena, &"fast_pump", 1)
	give(arena, &"double_blast", 3)
	await step(40)
	stats = arena.player.get_stats()
	stats.double_blast_chance = 1.0
	var blasts_before: int = arena.player.double_blast_count
	fire(arena, Vector3.RIGHT)
	check(arena.player.pending_volley != null and live_variant(arena, Art.Kind.MUZZLE, Art.MUZZLE_FOLLOW) == 0,
		"%s double blast: the primary volley, no follow-up muzzle yet" % tag)
	await capture(arena, "doubleblast-primary-%s" % tag, size_value, "actual-layout",
		"fixture staging: live Double Blast chance 1.0 for this trigger")
	var released := await step_until(func() -> bool: return int(arena.player.double_blast_count) > blasts_before, 20)
	stats.double_blast_chance = 0.0
	check(released and live_variant(arena, Art.Kind.MUZZLE, Art.MUZZLE_FOLLOW) == 1 and muzzles(arena, Art.MUZZLE_FOLLOW) == 1,
		"%s double blast: the real delayed follow-up shows its own smaller muzzle" % tag)
	await capture(arena, "doubleblast-follow-%s" % tag, size_value, "actual-layout",
		"the follow-up volley was really released by Player._update_pending_volley this step")
	check_clock("%s shots" % tag)


# ------------------------------------------------------- puff pixel proof --

func capsule_front(point: Vector3, body: Node3D, view_basis: Basis) -> float:
	# Orthographic view: the depth (along the camera back vector) of the FRONT
	# surface of the live upright capsule `body` (its EnemyDefinition radius /
	# height, the same values as its mesh and collision shape) on the view ray
	# through `point`; -INF when that ray misses the body.
	var definition := body.get("definition") as EnemyDefinition
	var radius := definition.radius if definition != null else 0.45
	var height := definition.height if definition != null else 1.8
	var best := -INF
	var samples := 96
	for index in range(samples + 1):
		var axis := body.global_position + Vector3.UP * (radius + (height - 2.0 * radius) * float(index) / float(samples))
		var offset := point - axis
		var across := offset.dot(view_basis.x)
		var along := offset.dot(view_basis.y)
		var spread := radius * radius - across * across - along * along
		if spread >= 0.0:
			best = maxf(best, axis.dot(view_basis.z) + sqrt(spread))
	return best


func quad_outline(camera: Camera3D, placed: Transform3D) -> PackedVector2Array:
	var outline := PackedVector2Array()
	for corner: Vector3 in [Vector3(-0.5, -0.5, 0.0), Vector3(0.5, -0.5, 0.0), Vector3(0.5, 0.5, 0.0), Vector3(-0.5, 0.5, 0.0)]:
		outline.append(camera.unproject_position(placed * corner))
	return outline


func atlas_cell_of(data: Color, atlas_size: Vector2) -> Dictionary:
	# Decode MultiMesh custom data (uv.x, uv.y, uv.w, uv.h) into the integer
	# atlas texel rect it addresses. Per component the allowed residual is the
	# worst storage rounding in texels: |v| * 2^-11 (half float, covers float32
	# too) * atlas extent, plus a float32 slack. `ok` only when every component
	# sits within its bound of an integer AND the bound is < 0.5 texel (unique).
	var components := [data.r * atlas_size.x, data.g * atlas_size.y, data.b * atlas_size.x, data.a * atlas_size.y]
	var values := [data.r, data.g, data.b, data.a]
	var rounded: Array[int] = []
	var residual := 0.0
	var ok := true
	for i in range(4):
		var extent: float = atlas_size.x if i % 2 == 0 else atlas_size.y
		var bound := absf(float(values[i])) * extent / 2048.0 + extent * 1.0e-6
		var texel: float = components[i]
		var nearest := roundi(texel)
		var error := absf(texel - float(nearest))
		residual = maxf(residual, error)
		if bound >= 0.5 or error > bound or nearest < 0:
			ok = false
		rounded.append(nearest)
	var rect := Rect2i(rounded[0], rounded[1], rounded[2], rounded[3])
	if rect.size.x <= 0 or rect.size.y <= 0 or rect.end.x > int(atlas_size.x) or rect.end.y > int(atlas_size.y):
		ok = false
	return {"ok": ok, "rect": rect, "residual": residual}


func puff_pixels(arena: Node, image: Image, bodies: Array[Node3D]) -> Dictionary:
	# RENDERED evidence for the live Heavy Impact puff. The puff's REAL instance
	# is read back from the renderer's MultiMesh (matched by its atlas cell), the
	# centre of every opaque texel of the drawn cell is projected through the
	# real camera and the captured frame is sampled there (logical -> physical
	# pixels: canvas_items / expand stretch). A texel counts as SHOWN when the
	# frame holds its own palette colour. Texels under another drawn accent of
	# the same view (a pellet, spark or shard quad) are set aside, never counted
	# as shown. `over_bodies` = texels whose ray also hits a live source/target
	# capsule, i.e. pixels where only depth order decides puff vs body.
	var result := {"found": false, "frame": -1, "texels": 0, "shown": 0, "under_other_accent": 0, "over_bodies": 0,
		"over_bodies_shown": 0, "chips": 0, "chips_shown": 0, "anchor_error_px": -1.0, "lift_m": 0.0, "misses": []}
	var fx := fx_of(arena)
	var camera: Camera3D = arena.camera
	var view := fx.view_node()
	if image == null or camera == null or view == null or view.multimesh == null:
		return result
	var puff := {}
	for entry: Dictionary in fx.bursts():
		if int(entry["kind"]) == Art.Kind.IMPACT and int(entry["frame"]) >= 0:
			puff = entry
	if puff.is_empty():
		return result
	var view_basis := camera.global_basis.orthonormalized()
	var direction: Vector3 = puff["direction"]
	var variant := Art.SIDE_RIGHT if direction.dot(view_basis.x) >= 0.0 else Art.SIDE_LEFT
	var frame := int(puff["frame"])
	var cell := Art.cell(Art.Kind.IMPACT, variant, frame, 0)
	var cell_image := Art.cell_image(Art.Kind.IMPACT, variant, frame, 0)
	if cell.size() < 3 or cell_image == null:
		return result
	result["frame"] = frame
	# Match the instance by the ATLAS CELL it samples, not by float equality of
	# its uv: the read-back custom data is decoded to atlas texel coordinates
	# (x the real atlas size) and rounded. Compatibility stores MultiMesh custom
	# data as half floats (10-bit mantissa, round-to-nearest => |err| <= v * 2^-11),
	# Forward+ as float32; both must land on integer texels within that bound,
	# and the bound must stay < 0.5 texel so the rounding names ONE cell.
	var wanted_rect: Rect2i = cell[0]
	var atlas := Art.atlas_image()
	if atlas == null:
		return result
	var atlas_size := Vector2(atlas.get_size())
	var multimesh := view.multimesh
	var placed_quads: Array[Transform3D] = []
	var puff_index := -1
	var matches := 0
	var worst_residual := 0.0
	var seen: Array = []
	for index in range(multimesh.visible_instance_count):
		placed_quads.append(view.global_transform * multimesh.get_instance_transform(index))
		var data := multimesh.get_instance_custom_data(index)
		var decoded := atlas_cell_of(data, atlas_size)
		if seen.size() < 8:
			seen.append({"index": index, "custom": str(data), "cell": str(decoded.get("rect", "-")),
				"residual": decoded.get("residual", -1.0)})
		if bool(decoded["ok"]) and (decoded["rect"] as Rect2i) == wanted_rect:
			matches += 1
			worst_residual = maxf(worst_residual, float(decoded["residual"]))
			if puff_index < 0:
				puff_index = index
	result["cell"] = str(wanted_rect)
	result["cell_matches"] = matches
	result["cell_residual_texels"] = snappedf(worst_residual, 0.0001)
	if matches != 1:
		result["instances_seen"] = seen
		return result
	result["found"] = true
	var others: Array[PackedVector2Array] = []
	for index in range(placed_quads.size()):
		if index != puff_index:
			others.append(quad_outline(camera, placed_quads[index]))
	var placed: Transform3D = placed_quads[puff_index]
	var size := Vector2(cell_image.get_size())
	var pivot: Vector2 = cell[1]
	var anchor: Vector3 = (puff["point"] as Vector3) + Vector3.UP * Fx.FOOT_LIFT
	var foot := placed * Vector3(pivot.x / size.x - 0.5, 0.5 - pivot.y / size.y, 0.0)
	result["anchor_error_px"] = camera.unproject_position(foot).distance_to(camera.unproject_position(anchor))
	result["lift_m"] = snappedf((foot - anchor).dot(view_basis.z), 0.0001)
	var visible := root.get_visible_rect()
	var scale := Vector2(image.get_size()) / visible.size
	var chip_color: Color = Art.SAND_COLORS[Art.K_ACCENT]
	var misses: Array = []
	for y in range(cell_image.get_height()):
		for x in range(cell_image.get_width()):
			var texel_color := cell_image.get_pixel(x, y)
			if texel_color.a < 0.5:
				continue
			var world := placed * Vector3((float(x) + 0.5) / size.x - 0.5, 0.5 - (float(y) + 0.5) / size.y, 0.0)
			var screen := camera.unproject_position(world)
			var covered := false
			for outline in others:
				if Geometry2D.is_point_in_polygon(screen, outline):
					covered = true
					break
			if covered:
				result["under_other_accent"] = int(result["under_other_accent"]) + 1
				continue
			result["texels"] = int(result["texels"]) + 1
			var pixel := Vector2i(((screen - visible.position) * scale).floor())
			var sampled := Color(0.0, 0.0, 0.0, 0.0)
			var shown := false
			if Rect2i(Vector2i.ZERO, image.get_size()).has_point(pixel):
				sampled = image.get_pixelv(pixel)
				shown = absf(sampled.r - texel_color.r) <= 0.035 and absf(sampled.g - texel_color.g) <= 0.035 \
					and absf(sampled.b - texel_color.b) <= 0.035
			var over := false
			for body in bodies:
				if is_instance_valid(body) and capsule_front(world, body, view_basis) > -INF:
					over = true
					break
			var chip := absf(texel_color.r - chip_color.r) < 0.006 and absf(texel_color.g - chip_color.g) < 0.006 \
				and absf(texel_color.b - chip_color.b) < 0.006
			if shown:
				result["shown"] = int(result["shown"]) + 1
			elif misses.size() < 6:
				misses.append({"texel": "%d,%d" % [x, y], "pixel": str(pixel), "want": texel_color.to_html(false),
					"got": sampled.to_html(false), "over_body": over})
			if over:
				result["over_bodies"] = int(result["over_bodies"]) + 1
				if shown:
					result["over_bodies_shown"] = int(result["over_bodies_shown"]) + 1
			if chip:
				result["chips"] = int(result["chips"]) + 1
				if shown:
					result["chips_shown"] = int(result["chips_shown"]) + 1
	result["misses"] = misses
	return result


func check_puff_pixels(arena: Node, bodies: Array[Node3D], file_name: String, kind: String) -> void:
	# One rendered-evidence check per puff still; the numbers also go into that
	# still's manifest entry (kind stays as labelled: actual-layout / art-detail).
	var evidence := puff_pixels(arena, last_image, bodies)
	if not manifest.is_empty():
		var last_entry: Dictionary = manifest[manifest.size() - 1]
		if str(last_entry.get("file", "")) == file_name + ".png":
			last_entry["puff_pixels"] = evidence
	print("info: %s [%s] puff pixels %s" % [file_name, kind, str(evidence)])
	check(rendering() and bool(evidence["found"]) and float(evidence["anchor_error_px"]) >= 0.0
		and float(evidence["anchor_error_px"]) < 0.5 and int(evidence["texels"]) > 0
		and int(evidence["shown"]) == int(evidence["texels"]) and int(evidence["over_bodies"]) > 0
		and int(evidence["over_bodies_shown"]) == int(evidence["over_bodies"]) and int(evidence["chips"]) > 0
		and int(evidence["chips_shown"]) == int(evidence["chips"]),
		"%s [%s]: the rendered frame shows every uncovered opaque puff texel in its own colour (%d / %d), incl. %d / %d over the LIVE source/target bodies and %d / %d stone-chip texels, standing on its projected floor anchor (%.2f px; lift %.3f m)"
		% [file_name, kind, int(evidence["shown"]), int(evidence["texels"]), int(evidence["over_bodies_shown"]),
		int(evidence["over_bodies"]), int(evidence["chips_shown"]), int(evidence["chips"]), float(evidence["anchor_error_px"]),
		float(evidence["lift_m"])])


# ----------------------------------------------------------------- skills --

func _skills(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(6262)
	var camera: Camera3D = arena.camera
	var hero: Node3D = arena.player
	give(arena, &"stopping_power", 3)
	give(arena, &"shrapnel_charge", 3)
	give(arena, &"backpedal", 1)
	# Heavy Impact: a source shoved into a surviving target.
	var source := spawn(arena, WALKER, Vector3(2.5, 0.0, 0.0), 50.0)
	var target := spawn(arena, WALKER, Vector3(3.9, 0.0, 0.0), 50.0)
	await step(2)
	fire(arena, Vector3.RIGHT)
	var collided := await step_until(func() -> bool: return spawned(arena, Art.Kind.IMPACT) >= 1, 60)
	var puff := {}
	for entry: Dictionary in fx_of(arena).bursts():
		if int(entry["kind"]) == Art.Kind.IMPACT:
			puff = entry
	check(collided and int(source.get("impact_procs_dealt")) == 1 and not puff.is_empty()
		and on_screen(camera, puff.get("point", Vector3.INF)) and float(target.get("health")) > 0.0
		and float(source.get("health")) > 0.0, "%s impact: a CONFIRMED collision, the puff on screen, both bodies alive" % tag)
	var instant := "INSTANT HIT-FRAME: the surviving source/target may show their real white hit flash, frozen by the paused tree"
	var pair: Array[Node3D] = [source, target]
	await capture(arena, "impact-puff-f0-%s" % tag, size_value, "actual-layout", instant)
	check_puff_pixels(arena, pair, "impact-puff-f0-%s" % tag, "actual-layout")
	await step(SEQUENCE_STEPS)
	await capture(arena, "impact-puff-f1-%s" % tag, size_value, "actual-layout", instant)
	check_puff_pixels(arena, pair, "impact-puff-f1-%s" % tag, "actual-layout")
	var fx := fx_of(arena)
	var frozen := [fx.clock(), str(fx.bursts()), float(arena.elapsed_time)]
	var saved := _finish_hit_feedback(arena)
	check(_running_hit_tweens(arena) == 0 and [fx.clock(), str(fx.bursts()), float(arena.elapsed_time)] == frozen,
		"%s impact art-detail: %d existing hit-feedback tween(s) finished, every model/effect clock unchanged" % [tag, saved.size()])
	await capture(arena, "impact-puff-f1-artdetail-%s" % tag, size_value, "art-detail",
		"ART-DETAIL (not an actual-layout frame): same frozen state as impact-puff-f1; only the existing hit-feedback tweens were finished (Tween.custom_step); the frozen material state is restored afterwards",
		{"finished_hit_tweens": saved.size()})
	check_puff_pixels(arena, pair, "impact-puff-f1-artdetail-%s" % tag, "art-detail")
	for entry: Array in saved:
		var material := entry[0] as StandardMaterial3D
		material.emission_enabled = bool(entry[1])
		material.emission = entry[2] as Color
		material.emission_energy_multiplier = float(entry[3])
	check([fx.clock(), str(fx.bursts()), float(arena.elapsed_time)] == frozen, "%s impact art-detail: state restored" % tag)
	# Shrapnel: shards on the floor (open lane north-west), then one real strike.
	arena.combat.clear_transient_actors(null)
	await step(40)
	var field: RefCounted = arena.combat.shrapnel
	fire(arena, Vector3(-1.0, 0.0, -0.4).normalized())
	await step(int(ceilf(0.4 * 60.0)))
	fx.refresh()
	var live := int(field.call("live_count"))
	var shards_shown := live > 0 and fx.drawn_shards == live
	for index in range(live):
		shards_shown = shards_shown and on_screen(camera, field.call("shard_point", index))
	check(shards_shown, "%s shrapnel: %d real shards, one sprite each, all on screen" % [tag, live])
	await capture(arena, "shrapnel-drop-%s" % tag, size_value, "actual-layout", "", {"shards": live})
	var spot := hero.global_position
	if live > 0:
		spot = field.call("shard_point", 0)
	var stings_before := spawned(arena, Art.Kind.STING)
	spawn(arena, WALKER, spot - hero.global_position + Vector3(0.1, 0.0, 0.0), 40.0)
	var struck := await step_until(func() -> bool: return spawned(arena, Art.Kind.STING) > stings_before, 8)
	check(struck and int(field.call("live_count")) == live - 1, "%s shrapnel: a real strike shows its accent, the shard is gone" % tag)
	await capture(arena, "shrapnel-strike-%s" % tag, size_value, "actual-layout", instant)
	# Backpedal: the real activation while backing away from the aim.
	arena.combat.clear_transient_actors(null)
	await step(2)
	Input.action_press(&"move_left")
	await step(3)
	var dust_before := spawned(arena, Art.Kind.DUST)
	fire(arena, Vector3.RIGHT)
	await step(1)
	check(spawned(arena, Art.Kind.DUST) == dust_before + 1 and fx.live_count(Art.Kind.DUST) == 1,
		"%s backpedal: one dust accent for the real activation" % tag)
	await capture(arena, "backpedal-dust-%s" % tag, size_value, "actual-layout", "move_left held, aim right (a real Backpedal)")
	Input.action_release(&"move_left")
	check_clock("%s skills" % tag)


# ------------------------------------------------------------------ heavy --

func covered_by_enemy(arena: Node, camera: Camera3D, point: Vector3) -> bool:
	var screen := camera.unproject_position(point)
	var per_metre := float(root.get_visible_rect().size.y) / maxf(camera.size, 0.001)
	for enemy: Node in arena.enemies.get_children():
		if not is_instance_valid(enemy) or not (enemy is Node3D):
			continue
		var feet := camera.unproject_position((enemy as Node3D).global_position)
		var head := camera.unproject_position((enemy as Node3D).global_position + Vector3.UP * ENEMY_SCREEN_HEIGHT)
		var closest := Geometry2D.get_closest_point_to_segment(screen, feet, head)
		if closest.distance_to(screen) <= ENEMY_SCREEN_HALF_WIDTH * per_metre:
			return true
	return false


func _heavy(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(6363)
	var camera: Camera3D = arena.camera
	var hero: Node3D = arena.player
	for entry: Array in COMBINED_BUILD:
		give(arena, entry[0], entry[1])
	var feet := hero.global_position
	for index in range(24):
		var angle := -0.45 + 0.9 * float(index) / 23.0
		spawn(arena, WALKER, Vector3(cos(angle), 0.0, sin(angle)) * (4.5 + float(index % 3)), 60.0)
	await step(2)
	# Real hazards through the production field, staged at different ticks so
	# their UNCHANGED data timings overlap (not the natural boss schedule).
	var slam_center := feet + Vector3(-5.0, 0.0, -4.8)
	var lava_points: Array[Vector3] = [slam_center]
	for index in range(6):
		var angle := TAU * float(index) / 6.0
		lava_points.append(slam_center + Vector3(cos(angle), 0.0, sin(angle)) * 4.4)
	var poison_points: Array[Vector3] = [feet + Vector3(-8.5, 0.0, 3.0), feet + Vector3(-3.8, 0.0, 5.0), feet + Vector3(1.2, 0.0, 6.0)]
	var puddle := (load(BLOATED) as EnemyDefinition).death_hazard
	for index in range(1, lava_points.size()):
		arena.hazards.request_hazard(load(PULSE), lava_points[index])
	for point in poison_points:
		arena.hazards.request_hazard(puddle, point)
	arena.hazards.flush_now()
	var cure: Node3D = arena.cures.spawn_cure(feet + Vector3(-2.0, 0.0, 1.5), false)
	var shard_id: int = arena.shards.drop(feet + Vector3(2.0, 0.0, 2.5), 6)
	var start := clocks()
	var fx := fx_of(arena)
	var stats: WeaponStats = hero.get_stats()
	var aim := 0.0
	var staged_tick := -1
	# Lambdas capture locals by value: the follow-up payload goes into a holder.
	var staged_holder: Array = []
	var keep := func(_origin: Vector3, _direction: Vector3, payload: AttackPayload, _critical: bool) -> void:
		if payload.is_follow_up and staged_holder.is_empty():
			staged_holder.append(payload)
	var tick := 0
	while tick < HEAVY_MAX_TICKS:
		if tick >= HEAVY_TICKS and staged_tick >= 0 and tick >= staged_tick + FOLLOW_SHOWN:
			break
		if tick == HEAVY_SLAM_TICK:
			arena.hazards.request_hazard(load(SLAM), slam_center)
			arena.hazards.flush_now()
		if staged_tick < 0 and tick >= HEAVY_STAGED_TICK and hero.get("pending_volley") == null:
			# Fixture staging: this one trigger rolls its Double Blast for sure.
			var chance := stats.double_blast_chance
			stats.double_blast_chance = 1.0
			hero.shot_requested.connect(keep)
			fire(arena, Vector3.RIGHT)
			stats.double_blast_chance = chance
			staged_tick = tick
		elif float(hero.get("shot_cooldown")) <= 0.0:
			# Let the opening salvo expire on clear ground. Close volleys from
			# the barrel now drop their shards inside the pack's trigger radii.
			var heading := Vector3(-1.0, 0.0, -0.4).normalized() if tick == 0 else Vector3(cos(aim), 0.0, sin(aim))
			arena.player._perform_attack(heading)
			aim = wrapf(aim + 0.15, -0.45, 0.45)
		await step(1)
		tick += 1
	if hero.shot_requested.is_connected(keep):
		hero.shot_requested.disconnect(keep)
	var now := clocks()
	var want := float(tick) / float(Engine.physics_ticks_per_second)
	var slam_want := float(tick - HEAVY_SLAM_TICK) / float(Engine.physics_ticks_per_second)
	var hazards: Array = []
	var active := {&"boss_slam": 0, &"boss_pulse": 0, &"infectious_puddle": 0}
	var ages_ok := true
	var shown := true
	var covered := 0
	for hazard: Node in arena.hazards.get_children():
		if hazard.is_queued_for_deletion():
			continue
		var id: StringName = (hazard.get("definition") as HazardDefinition).id
		var age := float(hazard.get("age"))
		var is_active := bool(hazard.call("can_infect"))
		if is_active and active.has(id):
			active[id] = int(active[id]) + 1
		ages_ok = ages_ok and absf(age - (slam_want if id == &"boss_slam" else want)) <= 0.001
		var point := (hazard as Node3D).global_position
		shown = shown and on_screen(camera, point) and hazard.call("get_pixel_view") != null
		if covered_by_enemy(arena, camera, point):
			covered += 1
		hazards.append({"id": String(id), "style": HazardArt.STYLE_BY_ID.get(id, 0), "phase": int(hazard.get("phase")),
			"active": is_active, "age_s": snappedf(age, 0.0001), "at": str(point - feet)})
	var staged_payload: AttackPayload = staged_holder[0] if not staged_holder.is_empty() else null
	var follow_pellets := 0
	for bullet in styled_pellets(arena):
		var payload := bullet.get("payload") as AttackPayload
		if payload != null and payload == staged_payload and fx.is_tracked(bullet) and on_screen(camera, bullet.global_position):
			follow_pellets += 1
	var field: RefCounted = arena.combat.shrapnel
	fx.refresh()
	var shard: Dictionary = arena.shards.model.get_record(shard_id)
	print("info: %s heavy ticks=%d t=%.4f s hazards=%s active=%s live bursts=%d pellets=%d shards=%d follow pellets on screen=%d overflow=%s throttled=%d"
		% [tag, tick, float(now.get("process_s", -1.0)) - float(start.get("process_s", 0.0)), str(hazards), str(active),
		fx.live_count(), fx.projectile_count(), fx.drawn_shards, follow_pellets, str(fx.overflowed), fx.throttled_hits])
	check(int(active[&"boss_slam"]) == 1 and int(active[&"boss_pulse"]) == 6 and int(active[&"infectious_puddle"]) == 3
		and hazards.size() == 10, "%s heavy: ACTIVE lava (1 slam + 6 pulses) and ACTIVE poison (3 puddles) coexist (%s)" % [tag, str(active)])
	check(ages_ok and not start.is_empty() and absf(float(now.get("process_s", 0.0)) - float(start["process_s"]) - want) <= CLOCK_TOLERANCE
		and absf(float(now.get("physics_s", 0.0)) - float(start["physics_s"]) - want) <= CLOCK_TOLERANCE,
		"%s heavy: real ages (pulses/puddles %.3f s, slam %.3f s) on the measured clocks" % [tag, want, slam_want])
	check(shown and covered == 0, "%s heavy: every hazard centre on the real camera in pixel art, none covered by an enemy (%d covered)"
		% [tag, covered])
	check(arena.hazards.find_touching(hero.global_position) == null and on_screen(camera, hero.global_position),
		"%s heavy: the player is on screen and stands safe" % tag)
	check(cure != null and is_instance_valid(cure) and not bool(cure.get("consumed")) and on_screen(camera, cure.global_position)
		and not shard.is_empty() and on_screen(camera, shard.get("pos", Vector3.INF)) and int(arena.shards.live_count()) >= 1,
		"%s heavy: the Cure and the Mutation Shards are live and on screen" % tag)
	check(staged_tick >= 0 and live_variant(arena, Art.Kind.MUZZLE, Art.MUZZLE_FOLLOW) >= 1 and follow_pellets >= 1,
		"%s heavy: the staged real follow-up volley is live at the still (own muzzle, %d tracked pellets on screen)" % [tag, follow_pellets])
	check(int(field.call("live_count")) >= 1 and fx.drawn_shards == int(field.call("live_count")),
		"%s heavy: live shrapnel shards drawn one sprite each (%d)" % [tag, fx.drawn_shards])
	check(fx.live_count() <= Fx.MAX_TRANSIENT and fx.projectile_count() <= Fx.MAX_PROJECTILES, "%s heavy: renderer budgets hold" % tag)
	var kinds_ok := true
	for kind: int in Fx.BURST_KINDS:
		kinds_ok = kinds_ok and fx.live_count(kind) <= Fx.budget_for(kind)
	check(kinds_ok, "%s heavy: per-kind budgets hold" % tag)
	await capture(arena, "heavy-combined-%s" % tag, size_value, "actual-layout",
		"ACTIVE lava (boss_slam + 6 boss_pulse) and ACTIVE poison (3 infectious_puddle) with live Scattergunner fire (combined build at full cadence); hazards requested at staged ticks (pulses/puddles first, the slam 0.6 s later) so their unchanged data timings overlap - NOT the natural boss schedule; fixture staging: one trigger with Double Blast chance 1.0, its real follow-up live at the still; readability is judged visually (no numeric claim)",
		{"hazards": hazards, "active": {"boss_slam": active[&"boss_slam"], "boss_pulse": active[&"boss_pulse"],
			"infectious_puddle": active[&"infectious_puddle"]}, "staged_tick": staged_tick, "ticks": tick,
			"follow_pellets_on_screen": follow_pellets, "shrapnel_shards": fx.drawn_shards})
	check_clock("%s heavy" % tag)


# --------------------------------------------------------------- sequence --

func _sequence(size_value: Vector2i) -> void:
	var arena: Node = await new_arena(6464)
	give(arena, &"stopping_power", 3)
	give(arena, &"fast_pump", 1)
	give(arena, &"double_blast", 3)
	spawn(arena, WALKER, Vector3(3.0, 0.0, 0.0), 50.0)
	spawn(arena, WALKER, Vector3(4.4, 0.0, 0.0), 50.0)
	spawn(arena, TANK, Vector3(5.5, 0.0, 1.3), 60.0)
	await step(2)
	var stats: WeaponStats = arena.player.get_stats()
	stats.double_blast_chance = 1.0
	fire(arena, Vector3.RIGHT)
	stats.double_blast_chance = 0.0
	var trigger := clocks()
	var gaps_ok := true
	var previous := {}
	for index in range(SEQUENCE_FRAMES):
		var now := clocks()
		if not previous.is_empty():
			var want := float(SEQUENCE_STEPS) / float(Engine.physics_ticks_per_second)
			gaps_ok = gaps_ok and absf(float(now["physics_s"]) - float(previous["physics_s"]) - want) <= CLOCK_TOLERANCE \
				and absf(float(now["process_s"]) - float(previous["process_s"]) - want) <= CLOCK_TOLERANCE
		previous = now
		await capture(arena, "seq-%03d" % index, size_value, "sequence",
			"every 5 physics steps (12 fps, measured) from a trigger staged with Double Blast chance 1.0",
			{"steps_since_trigger": index * SEQUENCE_STEPS,
				"seconds_since_trigger": float(now.get("physics_s", 0.0)) - float(trigger.get("physics_s", 0.0)),
				"follow_up_released": int(arena.player.double_blast_count) >= 1})
		await step(SEQUENCE_STEPS)
	check(muzzles(arena, Art.MUZZLE_PRIMARY) == 1 and muzzles(arena, Art.MUZZLE_FOLLOW) == 1,
		"sequence: one primary and one follow-up muzzle")
	check(spawned(arena, Art.Kind.HIT) >= 1, "sequence: real pellet contacts")
	check(spawned(arena, Art.Kind.IMPACT) >= 1, "sequence: a confirmed Heavy Impact collision inside the sequence")
	check(gaps_ok and not trigger.is_empty(), "sequence: consecutive frames are exactly %d steps apart on both clocks" % SEQUENCE_STEPS)
	check_clock("sequence")


# ------------------------------------------------------------- far origin --

func cactus_points() -> Array[Vector3]:
	var result: Array[Vector3] = []
	var ground := root.find_child("DesertGround", true, false)
	if ground == null:
		return result
	for list: Array in ground.get("_tile_cacti"):
		for cactus: Variant in list:
			if is_instance_valid(cactus) and (cactus as Node3D).is_inside_tree():
				result.append((cactus as Node3D).global_position)
	return result


func lanes_clear(feet: Vector3) -> bool:
	for point in cactus_points():
		var dx := point.x - feet.x
		var dz := point.z - feet.z
		if absf(dx) <= FAR_LANE + FAR_LANE_HALF and absf(dz) <= FAR_LANE_HALF:
			return false
	return true


func _far_origin(size_value: Vector2i) -> void:
	var views := {}
	for file_name: String in FAR_TARGETS:
		var target: Vector3 = FAR_TARGETS[file_name]
		var arena: Node = await new_arena(6565)
		var camera: Camera3D = arena.camera
		var hero: Node3D = arena.player
		give(arena, &"extra_pellets", 3)
		give(arena, &"shrapnel_charge", 3)
		var feet := Vector3.INF
		for attempt in range(FAR_ATTEMPTS):
			var candidate := target + Vector3(0.0, 0.0, 6.0 * float(attempt))
			hero.global_position = Vector3(candidate.x, hero.global_position.y, candidate.z)
			hero.set("velocity", Vector3.ZERO)
			await step(4)
			var here := hero.global_position
			if Vector2(here.x - candidate.x, here.z - candidate.z).length() < 0.05 and lanes_clear(here):
				feet = here
				break
		check(feet.is_finite() and (absf(feet.x) > OLD_CULL_EXTENT or absf(feet.z) > OLD_CULL_EXTENT),
			"%s: the player really stands at %s, beyond the old +-%d m box, with clear lanes" % [file_name, str(feet), int(OLD_CULL_EXTENT)])
		# Shards west (their sprites are quads too), then a fresh volley east.
		fire(arena, Vector3.LEFT)
		await step(int(ceilf(0.4 * 60.0)))
		var tank := spawn(arena, TANK, Vector3(5.0, 0.0, 0.0), 60.0)
		await step(2)
		fire(arena, Vector3.RIGHT)
		await step(3)
		var fx := fx_of(arena)
		fx.refresh()
		var view := fx.view_node()
		views[view.multimesh] = true
		var box: AABB = view.custom_aabb
		var world_to_view := view.global_transform.affine_inverse()
		var owned := styled_pellets(arena)
		var drawn := view.multimesh.visible_instance_count
		check(owned.size() >= 3 and fx.projectile_count() == owned.size() and fx.drawn_shards >= 1
			and drawn == fx.projectile_count() + fx.drawn_shards + fx.live_count(),
			"%s: %d pellets + %d shard sprites + %d bursts drawn by the one view" % [file_name, owned.size(), fx.drawn_shards, fx.live_count()])
		var outside := 0
		var off_camera := 0
		for bullet in owned:
			if not box.has_point(world_to_view * bullet.global_position):
				outside += 1
			if not on_screen(camera, bullet.global_position):
				off_camera += 1
		var quad := Art.upright_quad().get_aabb()
		var corners := 0
		for index in range(drawn):
			var instance := view.multimesh.get_instance_transform(index)
			for corner: Vector3 in [quad.position, quad.position + Vector3(quad.size.x, 0.0, 0.0),
					quad.position + Vector3(0.0, quad.size.y, 0.0), quad.position + Vector3(quad.size.x, quad.size.y, 0.0)]:
				corners += 1
				if not box.has_point(instance * corner):
					outside += 1
		var world_box := view.global_transform * box
		var old_box := AABB(Vector3(-OLD_CULL_EXTENT, -64.0, -OLD_CULL_EXTENT), Vector3(OLD_CULL_EXTENT * 2.0, 128.0, OLD_CULL_EXTENT * 2.0))
		check(rendering() and corners == drawn * 4 and outside == 0 and box.size.length() < 64.0,
			"%s: the bounds %s enclose every pellet and all %d READ-BACK quad corners (%d outside; real renderer required)"
			% [file_name, str(world_box), corners, outside])
		check(not old_box.intersects(world_box) and not world_box.has_point(Vector3.ZERO),
			"%s: the quads lie beyond the old fixed origin box (it would have culled them)" % file_name)
		check(off_camera == 0 and on_screen(camera, hero.global_position) and tank != null and on_screen(camera, tank.global_position),
			"%s: pellets, player and tank on the real camera (%d off)" % [file_name, off_camera])
		await capture(arena, file_name, size_value, "actual-layout",
			"debug placement: the real player was moved beyond the old fixed +-2048 m culling box; shards dropped west, a fresh volley 3 steps after its trigger; the ground is what the production desert tiles draw there",
			{"player": str(feet), "world_bounds": str(world_box)})
	check(views.size() == 2, "every run composed its own single view")
	check_clock("farorigin")


# ------------------------------------------------------------------- load --

func _load_case() -> void:
	await set_window(Vector2i(1280, 720))
	var arena: Node = await new_arena(6666)
	var hero: Node3D = arena.player
	for entry: Array in COMBINED_BUILD:
		give(arena, entry[0], entry[1])
	var fx := fx_of(arena)
	var slam := load(SLAM) as HazardDefinition
	var pulse := load(PULSE) as HazardDefinition
	var puddle := (load(BLOATED) as EnemyDefinition).death_hazard
	paused = false
	var frame_usec := PackedInt64Array()
	var draw_peak := 0
	var drawn_peak := 0
	var enemy_peak := 0
	var hazard_peak := 0
	var next_wave := 0.0
	var next_hazard := 0.5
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
			for index in range(10):
				var angle := TAU * float(index) / 10.0 + elapsed
				spawn(arena, WALKER, Vector3(cos(angle), 0.0, sin(angle)) * 7.5, 3.0)
		if elapsed >= next_hazard:
			next_hazard += 3.0
			var center := hero.global_position + Vector3(0.0, 0.0, -9.0)
			arena.hazards.request_hazard(slam, center)
			for index in range(6):
				var angle := TAU * float(index) / 6.0 + elapsed
				arena.hazards.request_hazard(pulse, center + Vector3(cos(angle), 0.0, sin(angle)) * 5.5)
			arena.hazards.request_hazard(puddle, hero.global_position + Vector3(6.0, 0.0, 2.0))
		if float(hero.get("shot_cooldown")) <= 0.0:
			aim += 0.4
			arena.player._perform_attack(Vector3(cos(aim), 0.0, sin(aim)))
		draw_peak = maxi(draw_peak, int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)))
		drawn_peak = maxi(drawn_peak, fx.drawn_instances)
		enemy_peak = maxi(enemy_peak, int(arena.director.live_enemy_count()))
		hazard_peak = maxi(hazard_peak, arena.hazards.get_child_count())
	paused = true
	var sorted := frame_usec.duplicate()
	sorted.sort()
	var count := sorted.size()
	var dropped := 0
	for kind: Variant in fx.overflowed:
		dropped += int(fx.overflowed[kind])
	var p50 := float(sorted[count >> 1]) / 1000.0
	var p95 := float(sorted[mini(count - 1, int(count * 0.95))]) / 1000.0
	var p99 := float(sorted[mini(count - 1, int(count * 0.99))]) / 1000.0
	print("info: load %.1f s frames=%d p50=%.2f ms p95=%.2f ms p99=%.2f ms max=%.2f ms draw_calls_peak=%d renderer_instances_peak=%d transient_peak=%d pellet_peak=%d dropped_decoration=%d throttled_hits=%d spawned=%s enemies_peak=%d hazards_peak=%d renderer=%s (MACHINE-DEPENDENT INFORMATION, not an FPS promise)"
		% [elapsed, count, p50, p95, p99, float(sorted[count - 1]) / 1000.0, draw_peak, drawn_peak, fx.peak_transient,
		fx.peak_projectiles, dropped, fx.throttled_hits, str(fx.spawned), enemy_peak, hazard_peak,
		RenderingServer.get_current_rendering_method()])
	manifest.append({"load": {"seconds": elapsed, "frames": count, "p50_ms": p50, "p95_ms": p95, "p99_ms": p99,
		"draw_calls_peak": draw_peak, "renderer_instances_peak": drawn_peak, "transient_peak": fx.peak_transient,
		"pellet_peak": fx.peak_projectiles, "dropped_decoration": dropped, "throttled_hits": fx.throttled_hits,
		"enemies_peak": enemy_peak, "hazards_peak": hazard_peak, "renderer": RenderingServer.get_current_rendering_method(),
		"note": "machine-dependent information, not an FPS promise (wall-clock frame times; with --fixed-fps the simulation runs at its own fixed step)"}})
	check(count > 10, "the load case ran (%d frames)" % count)
	check(fx.peak_transient <= Fx.MAX_TRANSIENT, "transient bursts never exceeded %d (%d)" % [Fx.MAX_TRANSIENT, fx.peak_transient])
	check(fx.peak_projectiles <= Fx.MAX_PROJECTILES and drawn_peak <= Fx.MAX_PROJECTILES + Fx.MAX_SHARDS + Fx.MAX_TRANSIENT,
		"pellet records / instances stay bounded (%d / %d)" % [fx.peak_projectiles, drawn_peak])
	check(int(arena.combat.bullets.get_child_count()) <= 256 and enemy_peak <= 240
		and int(arena.combat.shrapnel.live_count()) <= 32, "the bullet, enemy and shard caps hold")
	check(hazard_peak <= 12, "the hazard node cap holds (%d)" % hazard_peak)
	arena.combat.clear_attack_presentation()
	check(fx.live_count() == 0, "clearing leaves no accent behind")


func _write_manifest() -> void:
	var path := Paths.output_file(OUTPUT, "manifest.json")
	var handle := FileAccess.open(path, FileAccess.WRITE)
	if handle == null:
		print("info: could not write ", path)
		return
	handle.store_string(JSON.stringify({"generator": "tests/visual/scattergunner_pixel_visual.gd",
		"notes": ["Stills are taken with the tree paused; time advanced only through real physics steps (step(n), audited against CombatController.scatter_fx.clock() and Arena.elapsed_time; run with --fixed-fps 60 --max-fps 60).",
			"kind 'actual-layout' / 'sequence' = the real frozen frame (an INSTANT hit-frame may show a paused white hit flash); kind 'art-detail' = the same frozen model/effect state with only the existing enemy hit-feedback tweens finished, restored afterwards.",
			"Targets are surviving tanks/walkers; nothing was hidden or freed for a still.",
			"Fixture staging: immune player, spawning off, a live Double Blast chance of 1.0 for the staged triggers, Backpedal by holding move_left while aiming right, hazards requested at staged ticks so their unchanged data timings overlap (not the natural boss schedule), debug placement of the player for the far-origin stills.",
			"Frame times and draw calls are machine-dependent information, not an FPS promise."],
		"clock_audit": clock_audit, "clock_mismatches": clock_failures,
		"captures": manifest}, "  "))
	handle.close()
	print("MANIFEST ", path)
