extends SceneTree

# ---------------------------------------------------------------------------
# GUNSLINGER PIXEL visual fixture (Gunslinger pixel-art pass): captures of the REAL arena,
# camera, render pipeline, Player triggers, bullets and target contacts. No
# mock art: every effect on screen was produced by a production event. The
# tree is PAUSED for every still; time is advanced only by production clocks:
#   step(n)       exactly n PLAYING iterations (see CLOCK HANDSHAKE)
#   effect_step   CombatController.advance_effects(dt) while paused (the
#                 explicit production clock of marks, blasts and the pixel
#                 renderer), for known burst ages
# Targets are SURVIVING tanks/walkers (no frozen white death flash). The only
# deaths are the Powder Mark detonations: after the real explosion resolved,
# the already-dead body is freed (the same queue_free its flash tween ends
# with) and the manifest says so. Fixture staging (also in the manifest):
# immune player, spawning off, a live crit chance of 1.0 for the crit
# triggers, Hot Barrel counter set to the hot trigger, debug placement of the
# player for the far-origin stills.
#
# CLOCK HANDSHAKE (audited)
# The renderer and Powder clocks advance in Arena._physics_process
# (advance_effects); Arena.elapsed_time and every hazard age advance in
# Arena._process (advance_frame). step(n) first waits for the next
# physics_frame emission while paused (an iteration whose physics has not
# run), unpauses inside it, and pauses again inside the emission that starts
# iteration n+1. Calling it right after another step (still inside an
# emission) therefore cannot let that iteration slip through any more (the
# previous helper did: chained step(1) calls ran 2 ticks each). Every call
# measures the renderer clock (CombatController.pixel_fx.clock()) and
# Arena.elapsed_time; both must advance exactly n/60 s. That needs ONE
# process frame per physics tick: run with --fixed-fps 60 (otherwise the
# audit fails loudly instead of mislabelling stills). Each section checks
# its audit; the manifest stores the measured clocks of every still.
#
# PER WINDOW SIZE (1280x720 and 640x480, WINDOWED, exact PNG size asserted)
#   baseline-muzzle / -flight / -hit     one plain trigger at a surviving tank
#   splithotcrit-muzzle / -flight / -hit Split Shot + Hot Barrel + crit fan
#   ricochet-spark / -gold               pierce, then the REAL redirect
#   powder-mark / blast-f0 / -f3 / -remnant   real mark, real explosion
#   powder-blast-f3-artdetail            ART-DETAIL (separately labelled): the
#                                        f3 still after ONLY the surviving
#                                        neighbour's existing hit-feedback
#                                        tween was finished (Tween.custom_step)
#                                        with every model / effect clock frozen;
#                                        its material state is restored after
#   steady-ready / steady-shot           foot ring, consumed bonus
#   heavy-combined                       Hot+Split+Crit+Pierce+Ricochet at full
#                                        cadence while ACTIVE lava (one slam +
#                                        six pulses) and ACTIVE poison (three
#                                        puddles) coexist on camera with a
#                                        live hot+crit projectile, the player,
#                                        a Cure and Shards (real timings: the
#                                        slam is requested 0.6 s after the
#                                        pulses/puddles; still at 1.8 s)
# SEQUENCE (1280x720): seq-000..seq-NNN every 5 physics steps (12 fps) from a
#   killing trigger on a marked walker: muzzle, flight, impact, blast, remnant;
#   measured clocks per frame in the manifest
# FAR ORIGIN (1280x720): farorigin-pos / farorigin-neg, the real player moved
#   beyond the old +-2048 m culling box; owned projectiles inside the
#   renderer's bounds and on the real camera (the ground is whatever the
#   production desert tiles draw there)
# LOAD (1280x720, ~20 s, INFORMATION ONLY): frame-time p50/p95/p99, draw-call
#   peak, renderer occupancy and dropped decoration; only caps are asserted.
#
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 \
#       --script res://tests/visual/gunslinger_pixel_visual.gd [-- --out=<absolute folder>]
#   (renderer: add --rendering-method gl_compatibility for Compatibility)
# Prints "SECTION", "CAPTURE", "info:" and
# "GUNSLINGER PIXEL VISUAL captures=N checks=N failures=M sections=K/K"
# (captures=0 headless); a wrong-sized frame fails and is saved only as
# "<name>.INVALID-<W>x<H>.png". All four persistence leases; settings/profile
# files compared by SHA-256.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Art := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const Fx := preload("res://scripts/presentation/gunslinger_pixel_fx.gd")
const PowderMarks := preload("res://scripts/combat/powder_marks.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const HazardArt := preload("res://scripts/hazards/hazard_pixel_art.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const TANK := "res://data/enemies/tank.tres"
const WALKER := "res://data/enemies/walker.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const SLAM := "res://data/hazards/boss_slam.tres"
const PULSE := "res://data/hazards/boss_pulse.tres"
const OUTPUT := "gunslinger_pixel_visual"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SEQUENCE_FRAMES := 14
const SEQUENCE_STEPS := 5
const LOAD_SECONDS := 20.0
# Clock audit tolerance (seconds) per step(n) call.
const CLOCK_TOLERANCE := 0.0001
# Heavy staging (physics/process ticks at 60 Hz after the first request):
# pulses + puddles at tick 0, the slam at HEAVY_SLAM_TICK, the staged
# hot+crit trigger at HEAVY_STAGED_TICK, the still after HEAVY_TICKS. Real
# data timings: puddle ACTIVE 0.6..6.6 s, pulse ACTIVE 1.7..2.2 s, slam
# ACTIVE 1.1..1.6 s of its own age -> at 1.8 s all ten are ACTIVE.
const HEAVY_TICKS := 108
const HEAVY_SLAM_TICK := 36
const HEAVY_STAGED_TICK := 104
# Ground-to-screen: an enemy silhouette is treated as this tall / wide (m).
const ENEMY_SCREEN_HEIGHT := 2.2
const ENEMY_SCREEN_HALF_WIDTH := 0.6
# Far origin (see the regression's farorigin section).
const OLD_CULL_EXTENT := 2048.0
const FAR_TARGETS := {"farorigin-pos": Vector3(5216.0, 0.0, 3104.0), "farorigin-neg": Vector3(-6304.0, 0.0, -4720.0)}
const FAR_LANE := 5.0
const FAR_LANE_HALF := 1.5
const FAR_ATTEMPTS := 8

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
# Reachable headless (every capture adds one more size check when rendering).
# Per window size: shots 7 + clock 1, powder 4 + art-detail 2 + clock 1,
# steady 2 + clock 1, heavy 8 + clock 1; once: sequence 4 + clock 1,
# farorigin 4 per origin x 2 + clock 1, load 6.
var section_minimums := {"shots": 16, "powder": 14, "steady": 6, "heavy": 18, "sequence": 5, "farorigin": 9, "load": 6}
var manifest: Array = []
var clock_audit := {"calls": 0, "ticks": 0, "mismatches": 0, "unmeasured": 0, "worst_physics_error_s": 0.0,
	"worst_process_error_s": 0.0}
var clock_failures: Array = []
var _audit_mark := 0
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
	# Windowed first (a maximised window ignores a size request), then wait
	# until the window and the root viewport report the size.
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
	# The tree is paused; the renderer node syncs while paused, then the next
	# drawn frame is grabbed and its real size asserted.
	var fx := fx_of(arena)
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


func burst_summary(fx: Fx) -> Array:
	var result: Array = []
	for entry: Dictionary in fx.bursts():
		result.append({"kind": ["muzzle", "projectile", "hot_projectile", "hit", "spark", "blast"][int(entry["kind"])],
			"variant": int(entry["variant"]), "frame": int(entry["frame"]), "age_s": snappedf(float(entry["age"]), 0.001)})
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
	for size_value: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
		var tag := "%dx%d" % [size_value.x, size_value.y]
		begin("shots")
		var settled := await set_window(size_value)
		check(not rendering() or settled, "%s: the window settled (windowed)" % tag)
		await _shots(size_value, tag)
		begin("powder")
		await _powder(size_value, tag)
		begin("steady")
		await _steady(size_value, tag)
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
	var complete := 0
	for section_name: String in section_minimums:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(section_minimums[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(section_minimums[section_name])])
		else:
			complete += 1
	print("GUNSLINGER PIXEL VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures, complete,
		section_minimums.size()])
	quit(0 if failures == 0 and complete == section_minimums.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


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
	await step(2)
	return arena


func fx_of(arena: Node) -> Fx:
	return arena.combat.pixel_fx as Fx


func clocks() -> Dictionary:
	# The two production clocks of the current run (see CLOCK HANDSHAKE).
	var scene := current_scene
	if scene == null or not ("elapsed_time" in scene) or scene.get("combat") == null:
		return {}
	var fx := fx_of(scene)
	if fx == null:
		return {}
	return {"physics_s": fx.clock(), "process_s": float(scene.get("elapsed_time"))}


func step(count: int) -> void:
	# Exactly `count` PLAYING iterations (see CLOCK HANDSHAKE): unpause inside
	# the physics_frame emission that STARTS the first one (before its physics
	# runs), pause inside the emission that starts iteration count + 1.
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
		"%s: every step(n) advanced exactly n/60 s on the renderer (physics) clock and Arena.elapsed_time (process) (%d new mismatches, %d unmeasured, worst %.5f / %.5f s; needs --fixed-fps 60) %s"
		% [label, fresh, int(clock_audit["unmeasured"]), float(clock_audit["worst_physics_error_s"]),
		float(clock_audit["worst_process_error_s"]), str(clock_failures.slice(maxi(0, clock_failures.size() - 2)))])


func step_until(condition: Callable, max_steps: int) -> bool:
	for index in range(max_steps):
		if bool(condition.call()):
			return true
		await step(1)
	return bool(condition.call())


func effect_step(arena: Node, seconds: float) -> void:
	# The explicit production effect clock while the tree stays paused.
	var left := seconds
	while left > 0.0001:
		var dt := minf(left, 1.0 / 60.0)
		arena.combat.advance_effects(dt)
		left -= dt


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


func on_screen(camera: Camera3D, point: Vector3) -> bool:
	return not camera.is_position_behind(point) and root.get_visible_rect().has_point(camera.unproject_position(point))


func free_dead(bodies: Array) -> int:
	# Only bodies that REALLY died (after their production explosion was
	# resolved): the queue_free their paused flash tween would end with.
	var removed := 0
	for body: Variant in bodies:
		if is_instance_valid(body) and bool((body as Node).get("is_dead")):
			(body as Node).queue_free()
			removed += 1
	return removed


func owned_bullets(arena: Node) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for bullet: Node in arena.bullets.get_children():
		if bool(bullet.get("pixel_style")) and not bullet.is_queued_for_deletion():
			result.append(bullet as Node3D)
	return result


# ------------------------------------------------------------------ shots --

func _shots(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(5151)
	var camera: Camera3D = arena.camera
	var tank := spawn(arena, TANK, Vector3(5.0, 0.0, 0.0), 60.0)
	await step(2)
	# Baseline: one plain trigger.
	fire(arena, Vector3.RIGHT)
	check(spawned(arena, Art.Kind.MUZZLE) == 1 and fx_of(arena).projectile_count() == 1, "%s baseline: one muzzle, one projectile" % tag)
	await capture(arena, "baseline-muzzle-%s" % tag, size_value)
	await step(3)
	await capture(arena, "baseline-flight-%s" % tag, size_value)
	var hit := await step_until(func() -> bool: return spawned(arena, Art.Kind.HIT) >= 1, 30)
	check(hit and on_screen(camera, tank.global_position) and float(tank.get("health")) > 0.0,
		"%s baseline: a real contact on a SURVIVING tank" % tag)
	await capture(arena, "baseline-hit-%s" % tag, size_value)
	# Split + Hot + crit fan into three surviving tanks.
	arena.combat.clear_transient_actors(tank)
	give(arena, &"split_shot", 3)
	give(arena, &"long_barrel", 1)
	var tanks: Array[Node3D] = [tank]
	for offset: Vector3 in [Vector3(5.0, 0.0, -1.6), Vector3(5.0, 0.0, 1.6)]:
		tanks.append(spawn(arena, TANK, offset, 60.0))
	await step(2)
	var stats: WeaponStats = arena.player.get_stats()
	var crit_before := stats.crit_chance
	stats.crit_chance = 1.0
	arena.player.hot_barrel_counter = stats.hot_barrel_every - 1
	var hits_before := spawned(arena, Art.Kind.HIT)
	fire(arena, Vector3.RIGHT)
	stats.crit_chance = crit_before
	var fx := fx_of(arena)
	var muzzle: Dictionary = fx.bursts()[0] if not fx.bursts().is_empty() else {}
	check(int(muzzle.get("variant", -1)) == Art.MUZZLE_HOT and fx.projectile_count() == stats.projectile_count,
		"%s split+hot: ONE hot muzzle over %d real pellets" % [tag, stats.projectile_count])
	await capture(arena, "splithotcrit-muzzle-%s" % tag, size_value, "actual-layout", "fixture staging: live crit chance 1.0 for this trigger")
	await step(2)
	await capture(arena, "splithotcrit-flight-%s" % tag, size_value)
	var crit_hit := await step_until(func() -> bool: return spawned(arena, Art.Kind.HIT) > hits_before, 30)
	check(crit_hit and fx.live_count(Art.Kind.HIT) >= 1, "%s split+hot: crit accents on real contacts" % tag)
	await capture(arena, "splithotcrit-hit-%s" % tag, size_value)
	# Pierce then the REAL ricochet (single projectile build).
	var rico: Node = await new_arena(5252)
	give(rico, &"piercing_rounds", 1)
	give(rico, &"ricochet", 1)
	for offset: Vector3 in [Vector3(3.0, 0.0, 0.0), Vector3(5.5, 0.0, 0.0), Vector3(5.5, 0.0, 3.2)]:
		spawn(rico, TANK, offset, 60.0)
	await step(2)
	fire(rico, Vector3.RIGHT)
	var sparked := await step_until(func() -> bool: return spawned(rico, Art.Kind.SPARK) >= 1, 40)
	check(sparked and spawned(rico, Art.Kind.HIT) >= 2, "%s ricochet: a spark at the real redirect after the pierce" % tag)
	await capture(rico, "ricochet-spark-%s" % tag, size_value)
	await step(2)
	var bullet: Node3D = rico.bullets.get_child(0) if rico.bullets.get_child_count() > 0 else null
	check(bullet == null or (int(fx_of(rico).projectile_look(bullet).get("variant", 0)) & Art.SHOT_RICOCHET) != 0,
		"%s ricochet: the redirected projectile wears the gold palette" % tag)
	await capture(rico, "ricochet-gold-%s" % tag, size_value)
	check_clock("%s shots" % tag)


# ----------------------------------------------------------------- powder --

func _finish_hit_feedback(arena: Node) -> Array:
	# ART-DETAIL only: finish the EXISTING hit-feedback tween of every living
	# enemy (its own 0.1 s fade + _apply_base_emission callback, exactly what
	# the production tween ends with). No clock, model or enemy is advanced,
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


func _powder(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(5353)
	var camera: Camera3D = arena.camera
	give(arena, &"powder_mark", 1)
	var marked := spawn(arena, TANK, Vector3(5.0, 0.0, 0.0), 60.0)
	var neighbour := spawn(arena, TANK, Vector3(5.6, 0.0, 1.1), 60.0)
	await step(2)
	var marks: PowderMarks = arena.combat.powder_marks
	for shot in range(3):
		fire(arena, Vector3.RIGHT)
		await step(int(ceilf(0.35 * 60.0)))
	check(marks.is_marked(marked) and marks.mark_visual_of(marked) != null, "%s powder: three real triggers set the mark" % tag)
	await capture(arena, "powder-mark-%s" % tag, size_value)
	var done := marks.explosions_done
	marked.call("take_attributed_hit", 1.0e6, DamageSource.PROJECTILE)
	var resolved := await step_until(func() -> bool: return marks.explosions_done > done, 8)
	check(resolved and spawned(arena, Art.Kind.BLAST) == 1 and marks.blast_visuals().size() == 1,
		"%s powder: ONE real explosion -> one flipbook and one exact rim" % tag)
	var removed := free_dead([marked])
	await frames(2)
	check(removed == 1 and is_instance_valid(neighbour) and on_screen(camera, neighbour.global_position),
		"%s powder: the dead body is removed, the surviving neighbour stays in view" % tag)
	var note := "the marked tank really died; its paused white flash body was freed after the explosion resolved"
	var instant := note + "; INSTANT HIT-FRAME: the surviving neighbour shows its real blast hit flash, frozen by the paused tree"
	await capture(arena, "powder-blast-f0-%s" % tag, size_value, "actual-layout", instant)
	effect_step(arena, 3.0 / 12.0)
	await capture(arena, "powder-blast-f3-%s" % tag, size_value, "actual-layout", instant)
	# ART-DETAIL: the same frozen f3 state with ONLY the existing hit-feedback
	# tweens finished, then the frozen flash state is restored.
	var fx := fx_of(arena)
	var frozen := [fx.clock(), str(fx.bursts()), float(arena.elapsed_time), marks.explosions_done, marks.blast_visuals().size()]
	var saved := _finish_hit_feedback(arena)
	var after := [fx.clock(), str(fx.bursts()), float(arena.elapsed_time), marks.explosions_done, marks.blast_visuals().size()]
	check(saved.size() >= 1 and _running_hit_tweens(arena) == 0 and after == frozen and is_instance_valid(neighbour),
		"%s powder art-detail: %d existing hit-feedback tween(s) finished, every model/effect clock unchanged" % [tag, saved.size()])
	await capture(arena, "powder-blast-f3-artdetail-%s" % tag, size_value, "art-detail",
		"ART-DETAIL (not an actual-layout frame): same frozen f3 model/effect state as powder-blast-f3; only the surviving neighbour's existing hit-feedback tween was finished (Tween.custom_step) so the art is not hidden by the white flash; its frozen material state is restored afterwards",
		{"finished_hit_tweens": saved.size()})
	var restored := 0
	for entry: Array in saved:
		var material := entry[0] as StandardMaterial3D
		material.emission_enabled = bool(entry[1])
		material.emission = entry[2] as Color
		material.emission_energy_multiplier = float(entry[3])
		restored += 1
	check(restored == saved.size() and [fx.clock(), str(fx.bursts()), float(arena.elapsed_time), marks.explosions_done,
		marks.blast_visuals().size()] == frozen, "%s powder art-detail: the frozen flash state is restored for the remaining actual-layout still" % tag)
	effect_step(arena, 3.5 / 12.0)
	var blast: Dictionary = {}
	for entry: Dictionary in fx_of(arena).bursts():
		if int(entry["kind"]) == Art.Kind.BLAST:
			blast = entry
	check(int(blast.get("frame", -1)) >= 6, "%s powder: the dark remnant frame (%d)" % [tag, int(blast.get("frame", -1))])
	await capture(arena, "powder-blast-remnant-%s" % tag, size_value, "actual-layout", instant)
	check_clock("%s powder" % tag)


# ----------------------------------------------------------------- steady --

func _steady(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(5454)
	give(arena, &"steady_hand", 1)
	spawn(arena, TANK, Vector3(5.0, 0.0, -1.0), 60.0)
	await step(int(ceilf(1.4 * 60.0)))
	var fx := fx_of(arena)
	check(bool(arena.player.steady_ready) and fx.ring_phase == Fx.Ring.READY, "%s steady: ready, ring at the feet" % tag)
	await capture(arena, "steady-ready-%s" % tag, size_value)
	fire(arena, Vector3(1.0, 0.0, -0.2).normalized())
	await step(1)
	check(fx.ring_phase == Fx.Ring.RELEASE and int(fx.bursts()[0].get("variant", -1)) == Art.MUZZLE_STEADY,
		"%s steady: the consumed bonus shows the steady muzzle and the release ring" % tag)
	await capture(arena, "steady-shot-%s" % tag, size_value)
	check_clock("%s steady" % tag)


# ------------------------------------------------------------------ heavy --

func covered_by_enemy(arena: Node, camera: Camera3D, point: Vector3) -> bool:
	# True when an enemy's upright silhouette (feet -> ENEMY_SCREEN_HEIGHT,
	# +-ENEMY_SCREEN_HALF_WIDTH) covers `point` on screen.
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
	var arena: Node = await new_arena(5555)
	var camera: Camera3D = arena.camera
	var hero: Node3D = arena.player
	for entry: Array in [[&"split_shot", 3], [&"long_barrel", 3], [&"deadeye", 5], [&"piercing_rounds", 2], [&"ricochet", 2]]:
		give(arena, entry[0], entry[1])
	var feet := hero.global_position
	# Targets in a narrow cone EAST (their upright bodies cover the ground just
	# north of them: no hazard is placed there).
	for index in range(24):
		var angle := -0.45 + 0.9 * float(index) / 23.0
		spawn(arena, WALKER, Vector3(cos(angle), 0.0, sin(angle)) * (5.0 + float(index % 3)), 60.0)
	await step(2)
	# Real hazards through the production field, all inside the real camera
	# (orthographic, 18 m tall view): lava north-west (a slam ringed by six
	# pulses at 4.4 m), poison south-west / south (three puddles); a Cure and
	# Shards near the player (outside the 1.75 m shard pickup radius).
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
	var staged: Array[Node3D] = []
	for tick in range(HEAVY_TICKS):
		if tick == HEAVY_SLAM_TICK:
			arena.hazards.request_hazard(load(SLAM), slam_center)
			arena.hazards.flush_now()
		if tick == HEAVY_STAGED_TICK:
			# Fixture staging: this one trigger is hot (counter) with crit 1.0.
			var known := {}
			for bullet in owned_bullets(arena):
				known[bullet.get_instance_id()] = true
			var crit_before := stats.crit_chance
			stats.crit_chance = 1.0
			hero.set("hot_barrel_counter", int(stats.hot_barrel_every) - 1)
			fire(arena, Vector3.RIGHT)
			stats.crit_chance = crit_before
			for bullet in owned_bullets(arena):
				if not known.has(bullet.get_instance_id()):
					staged.append(bullet)
		elif float(hero.get("shot_cooldown")) <= 0.0:
			arena.player._perform_attack(Vector3(cos(aim), 0.0, sin(aim)))
			aim = wrapf(aim + 0.15, -0.45, 0.45)
		await step(1)
	var now := clocks()
	var want := float(HEAVY_TICKS) / float(Engine.physics_ticks_per_second)
	var slam_want := float(HEAVY_TICKS - HEAVY_SLAM_TICK) / float(Engine.physics_ticks_per_second)
	# Actual hazard state (ids, phases, ages) from the production nodes.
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
	var shot_looks := {}
	for bullet in owned_bullets(arena):
		var look := fx.projectile_look(bullet)
		var key := "%d/%d" % [int(look.get("kind", -1)), int(look.get("variant", -1))]
		shot_looks[key] = int(shot_looks.get(key, 0)) + 1
	var hot_crit := 0
	for bullet in staged:
		if not is_instance_valid(bullet) or bullet.is_queued_for_deletion():
			continue
		var look := fx.projectile_look(bullet)
		if int(look.get("kind", -1)) == Art.Kind.HOT_PROJECTILE and (int(look.get("variant", 0)) & Art.SHOT_CRIT) != 0 \
				and on_screen(camera, bullet.global_position):
			hot_crit += 1
	var shard: Dictionary = arena.shards.model.get_record(shard_id)
	print("info: %s heavy t=%.4f s (want %.4f) hazards=%s active=%s live bursts=%d projectiles=%d looks=%s staged hot+crit on screen=%d overflow=%s"
		% [tag, float(now.get("process_s", -1.0)) - float(start.get("process_s", 0.0)), want, str(hazards), str(active),
		fx.live_count(), fx.projectile_count(), str(shot_looks), hot_crit, str(fx.overflowed)])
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
		"%s heavy: the Cure and the Shards are live and on screen" % tag)
	check(hot_crit >= 1, "%s heavy: an owned hot+crit projectile of the staged trigger is live on screen (%d)" % [tag, hot_crit])
	check(fx.live_count() <= Fx.MAX_TRANSIENT and fx.projectile_count() <= Fx.MAX_PROJECTILES, "%s heavy: renderer budgets hold" % tag)
	check(fx.live_count(Art.Kind.HIT) <= Fx.HIT_BUDGET and fx.live_count(Art.Kind.MUZZLE) <= Fx.MUZZLE_BUDGET,
		"%s heavy: per-kind budgets hold" % tag)
	await capture(arena, "heavy-combined-%s" % tag, size_value, "actual-layout",
		"ACTIVE lava (boss_slam + 6 boss_pulse) and ACTIVE poison (3 infectious_puddle) with live Gunslinger fire; real data timings (slam requested 0.6 s after the pulses/puddles, still at 1.8 s); fixture staging: the trigger 4 steps before the still is hot with crit 1.0; readability is judged visually (no numeric claim)",
		{"hazards": hazards, "active": {"boss_slam": active[&"boss_slam"], "boss_pulse": active[&"boss_pulse"],
			"infectious_puddle": active[&"infectious_puddle"]}, "projectile_looks": shot_looks, "staged_hot_crit_on_screen": hot_crit,
			"ticks": HEAVY_TICKS})
	check_clock("%s heavy" % tag)


# --------------------------------------------------------------- sequence --

func _sequence(size_value: Vector2i) -> void:
	var arena: Node = await new_arena(5656)
	give(arena, &"powder_mark", 1)
	var walker := spawn(arena, WALKER, Vector3(5.0, 0.0, 0.0), 40.0)
	spawn(arena, TANK, Vector3(5.6, 0.0, 1.1), 60.0)
	await step(2)
	for shot in range(3):
		fire(arena, Vector3.RIGHT)
		await step(int(ceilf(0.35 * 60.0)))
	var marks: PowderMarks = arena.combat.powder_marks
	check(marks.is_marked(walker), "sequence: the walker is really marked")
	# Fixture staging: the walker's remaining health is lowered so the next
	# REAL shot kills it (its death, mark and blast are production events).
	walker.set("health", 0.01)
	fire(arena, Vector3.RIGHT)
	var trigger := clocks()
	var blast_seen := false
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
			"every 5 physics steps (12 fps, measured); the walker's health was lowered by the fixture so this real shot kills it",
			{"steps_since_trigger": index * SEQUENCE_STEPS,
				"seconds_since_trigger": float(now.get("physics_s", 0.0)) - float(trigger.get("physics_s", 0.0))})
		blast_seen = blast_seen or spawned(arena, Art.Kind.BLAST) >= 1
		await step(SEQUENCE_STEPS)
	check(blast_seen or spawned(arena, Art.Kind.BLAST) >= 1, "sequence: the real blast happened inside the sequence")
	check(spawned(arena, Art.Kind.MUZZLE) == 4 and spawned(arena, Art.Kind.HIT) >= 1, "sequence: muzzle and impact were produced")
	check(gaps_ok and not trigger.is_empty(), "sequence: consecutive frames are exactly %d steps apart on both clocks" % SEQUENCE_STEPS)
	check_clock("sequence")


# ------------------------------------------------------------- far origin --

func cactus_points() -> Array[Vector3]:
	# The live cacti of the surface's recycled desert tiles (real obstacles).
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
	for file_name: String in FAR_TARGETS:
		var target: Vector3 = FAR_TARGETS[file_name]
		var arena: Node = await new_arena(5858)
		var camera: Camera3D = arena.camera
		var hero: Node3D = arena.player
		give(arena, &"split_shot", 3)
		give(arena, &"long_barrel", 1)
		# Debug placement of the REAL player (the production tiles follow it).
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
		var tank := spawn(arena, TANK, Vector3(5.0, 0.0, 0.0), 60.0)
		await step(2)
		var stats: WeaponStats = hero.get_stats()
		hero.set("hot_barrel_counter", int(stats.hot_barrel_every) - 1)
		fire(arena, Vector3.RIGHT)
		await step(3)
		var fx := fx_of(arena)
		fx.refresh()
		var view := fx.view_node()
		var box: AABB = view.custom_aabb
		var to_local := view.global_transform.affine_inverse()
		var owned := owned_bullets(arena)
		var drawn := view.multimesh.visible_instance_count
		check(owned.size() >= 3 and fx.projectile_count() == owned.size() and drawn == fx.projectile_count() + fx.live_count(),
			"%s: %d owned projectiles + %d bursts drawn by the one view" % [file_name, owned.size(), fx.live_count()])
		var outside := 0
		var off_camera := 0
		for bullet in owned:
			if not box.has_point(to_local * bullet.global_position):
				outside += 1
			if not on_screen(camera, bullet.global_position):
				off_camera += 1
		var quad := Art.upright_quad().get_aabb()
		for index in range(drawn):
			var instance := view.multimesh.get_instance_transform(index)
			for corner: Vector3 in [quad.position, quad.position + Vector3(quad.size.x, 0.0, 0.0),
					quad.position + Vector3(0.0, quad.size.y, 0.0), quad.position + Vector3(quad.size.x, quad.size.y, 0.0)]:
				if not box.has_point(instance * corner):
					outside += 1
		check(outside == 0 and box.size.length() < 64.0, "%s: the renderer bounds %s enclose every projectile and quad corner (%d outside)"
			% [file_name, str(view.global_transform * box), outside])
		check(off_camera == 0 and on_screen(camera, hero.global_position) and tank != null and on_screen(camera, tank.global_position),
			"%s: projectiles, player and tank on the real camera (%d off)" % [file_name, off_camera])
		await capture(arena, file_name, size_value, "actual-layout",
			"debug placement: the real player was moved beyond the old fixed +-2048 m culling box; hot Split Shot fan 3 steps after the trigger; the ground is what the production desert tiles draw there",
			{"player": str(feet), "world_bounds": str(view.global_transform * box)})
	check_clock("farorigin")


# ------------------------------------------------------------------- load --

func _load_case() -> void:
	await set_window(Vector2i(1280, 720))
	var arena: Node = await new_arena(5757)
	var hero: Node3D = arena.player
	for entry: Array in [[&"split_shot", 3], [&"long_barrel", 3], [&"deadeye", 5], [&"piercing_rounds", 2], [&"ricochet", 2],
			[&"powder_mark", 2], [&"steady_hand", 1]]:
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
	paused = true
	var sorted := frame_usec.duplicate()
	sorted.sort()
	var count := sorted.size()
	var dropped := 0
	for kind: Variant in fx.overflowed:
		dropped += int(fx.overflowed[kind])
	print("info: load %.1f s frames=%d p50=%.2f ms p95=%.2f ms p99=%.2f ms max=%.2f ms draw_calls_peak=%d renderer_instances_peak=%d transient_peak=%d projectile_peak=%d dropped_decoration=%d spawned=%s enemies_peak=%d renderer=%s (MACHINE-DEPENDENT INFORMATION, not an FPS promise)"
		% [elapsed, count, float(sorted[count >> 1]) / 1000.0, float(sorted[mini(count - 1, int(count * 0.95))]) / 1000.0,
		float(sorted[mini(count - 1, int(count * 0.99))]) / 1000.0, float(sorted[count - 1]) / 1000.0, draw_peak, drawn_peak,
		fx.peak_transient, fx.peak_projectiles, dropped, str(fx.spawned), enemy_peak, RenderingServer.get_current_rendering_method()])
	manifest.append({"load": {"seconds": elapsed, "frames": count, "p50_ms": float(sorted[count >> 1]) / 1000.0,
		"p95_ms": float(sorted[mini(count - 1, int(count * 0.95))]) / 1000.0,
		"p99_ms": float(sorted[mini(count - 1, int(count * 0.99))]) / 1000.0, "draw_calls_peak": draw_peak,
		"renderer_instances_peak": drawn_peak, "transient_peak": fx.peak_transient, "projectile_peak": fx.peak_projectiles,
		"dropped_decoration": dropped, "enemies_peak": enemy_peak, "renderer": RenderingServer.get_current_rendering_method(),
		"note": "machine-dependent information, not an FPS promise (wall-clock frame times; with --fixed-fps the simulation runs at its own fixed step)"}})
	check(count > 10, "the load case ran (%d frames)" % count)
	check(fx.peak_transient <= Fx.MAX_TRANSIENT, "transient bursts never exceeded %d (%d)" % [Fx.MAX_TRANSIENT, fx.peak_transient])
	check(fx.peak_projectiles <= Fx.MAX_PROJECTILES and drawn_peak <= Fx.MAX_PROJECTILES + Fx.MAX_TRANSIENT,
		"projectile records / instances stay bounded (%d / %d)" % [fx.peak_projectiles, drawn_peak])
	check(int(arena.combat.bullets.get_child_count()) <= 256 and enemy_peak <= 240, "the bullet and enemy caps hold")
	check(arena.hazards.get_child_count() <= 12, "the hazard node cap holds")
	arena.combat.clear_attack_presentation()
	check(fx.live_count() == 0, "clearing leaves no accent behind")


func _write_manifest() -> void:
	var path := Paths.output_file(OUTPUT, "manifest.json")
	var handle := FileAccess.open(path, FileAccess.WRITE)
	if handle == null:
		print("info: could not write ", path)
		return
	handle.store_string(JSON.stringify({"generator": "tests/visual/gunslinger_pixel_visual.gd",
		"notes": ["Stills are taken with the tree paused; time advanced only through real physics steps or CombatController.advance_effects (the production effect clock).",
			"step(n) = exactly n PLAYING iterations: unpaused inside the physics_frame emission that starts the first one, paused inside the one that starts iteration n+1 (the old helper let chained step(1) calls run 2 ticks). Every call is audited against the renderer clock and Arena.elapsed_time; each entry's 'clock' holds the measured production clocks (run with --fixed-fps 60).",
			"kind 'actual-layout' / 'sequence' = the real frozen frame (an INSTANT hit-frame may show a paused white hit flash); kind 'art-detail' = the same frozen model/effect state with only the existing enemy hit-feedback tweens finished, restored afterwards.",
			"Targets are surviving tanks/walkers; the only deaths are Powder Mark detonations, whose dead body is freed after the explosion resolved (see each entry's note).",
			"Fixture staging: immune player, spawning off, a live crit chance of 1.0 for the crit triggers, the Hot Barrel counter set to the hot triggers, the sequence walker's health lowered before its killing shot, debug placement of the player for the far-origin stills.",
			"Frame times and draw calls are machine-dependent information, not an FPS promise."],
		"clock_audit": clock_audit, "clock_mismatches": clock_failures,
		"captures": manifest}, "  "))
	handle.close()
	print("MANIFEST ", path)
