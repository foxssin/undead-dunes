extends SceneTree

# ---------------------------------------------------------------------------
# LAVA COLUMNS + POISON BUBBLES visual fixture: captures of the REAL arena,
# camera, render pipeline and hazard nodes (no mock-ups). The real Dune
# Abomination starts a real Plague Slam; real Bloated deaths drop the puddles;
# a real Cure and Mutation Shards lie in the safe ring next to the player.
# As soon as the slam is marked the tree is PAUSED (the boss stays frozen in
# its windup pose) and the HazardField clock is stepped deterministically with
# HazardField.advance() to known offsets on the slam centre's age, so every
# capture shows a defined phase (names below are those offsets, not guesses).
#
# PER WINDOW SIZE (1280x720 and 640x480; add -- --with-1152 for 1152x648)
#   slam-warning-early      0.30 s: small crust plates, rims blinking (bright)
#   slam-warning-end        1.04 s: full plate + cracks, the centre bulge frame
#   slam-first-active       1.11 s: FIRST active frame - full-height eruption
#   slam-hold               1.40 s: centre hold loop, floor vents spurting
#   closeup-lava            1.40 s: same moment, camera size 7 (zoomed)
#   collapse-and-pulses     1.71 s: centre collapsing, six pulses' first frame
#   pulse-hold              1.95 s: pulse hold loop, centre nearly gone
#   pulse-collapse          2.30 s: pulses collapsing, puddles bubbling
#   closeup-poison          a puddle, camera size 6, regular bubbles
#   closeup-poison-pop      the featured pop after an ACCEPTED ambient cue
#   dense-cap               slam + six pulses + puddles at the 12-node cap
#   artdetail-boss-hidden-slam-first-active / -slam-hold
#                           ART DETAIL ONLY: the same paused moment with the
#                           frozen boss hidden, taken only when it covers the
#                           centre column; visibility restored at once. The
#                           un-hidden actual-layout file is always kept.
#   ACTUAL-LAYOUT GATE      at slam-first-active and slam-hold, with the boss
#                           VISIBLE, at least COLUMN_MIN_VISIBLE of the centre
#                           column's shaft samples must be uncovered by any
#                           nearer boss part (conservative screen bounding
#                           rects). The art-detail file never satisfies this.
# FROZEN CORPSES: a lethal hit's white squash tween (enemy.gd) is node-bound
# and frees the body in its callback, so in these PAUSED captures every
# Bloated corpse would stay a solid white egg on its puddle. After the real
# death hazard requests, only those already-dead bodies are freed (the same
# queue_free the tween ends with); the puddles are checked to remain.
# CLIP (1280x720 only): clip-000..clip-NNN every 1/12 s from 0.84 s to 2.42 s
# for timing review; manifest.json lists every file with its slam/pulse
# phase, phase_time, column frames and the sound cues started in that step.
# LOAD (1280x720 only, ~20 s of real play, INFORMATION ONLY): repeated slams
# and Bloated deaths; prints frame-time percentiles, draw calls and node
# peaks. Only the hard caps are asserted; this is no FPS promise.
#
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/lava_poison_pixel_visual.gd [-- --out=<absolute folder>] [--with-1152]
#   (renderer: add --rendering-method gl_compatibility for Compatibility)
# Prints "SECTION <name>", "CAPTURE <name>", "info: ..." and
# "LAVA POISON PIXEL VISUAL captures=N checks=N failures=M sections=K/K"
# (captures=0 headless). Every PNG must have exactly the requested size; a
# wrong-sized frame fails and is saved only as "<name>.INVALID-<W>x<H>.png".
# All four persistence leases; settings/profile files compared by SHA-256.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const BLOATED_PATH := "res://data/enemies/bloated.tres"
const SLAM_PATH := "res://data/hazards/boss_slam.tres"
const PULSE_PATH := "res://data/hazards/boss_pulse.tres"
const OUTPUT := "lava_poison_pixel_visual"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const S_APPROACH := 1
const S_WINDUP := 2
const SAFE_RING := 3.6
const NAMED := [[0.30, "slam-warning-early"], [1.04, "slam-warning-end"], [1.11, "slam-first-active"],
	[1.40, "slam-hold"], [1.71, "collapse-and-pulses"], [1.95, "pulse-hold"], [2.30, "pulse-collapse"]]
# Moments that also get a separate ART-DETAIL capture with the boss hidden
# (only while it occludes the centre column; restored immediately).
const ART_DETAIL := ["slam-first-active", "slam-hold"]
# Screen-space probe of the centre column: base..top in metres, and the
# distance (fraction of the viewport height) under which the boss counts as
# covering it.
const COLUMN_PROBE_HEIGHT := 3.0
const OCCLUDE_FRACTION := 0.3
# Actual-layout gate (boss VISIBLE): share of the centre column's shaft samples
# that no nearer boss part covers (conservative bounding rects), checked at
# slam-first-active and slam-hold.
const COLUMN_MIN_VISIBLE := 0.8
const CLIP_FROM := 0.84
const CLIP_TO := 2.42
const CLIP_STEP := 1.0 / 12.0
const LOAD_SECONDS := 20.0
const CUE_IDS: Array[StringName] = [&"boss_slam_windup", &"boss_slam", &"boss_pulse", &"puddle_hiss", &"puddle_bubble",
	&"bloated_death"]

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
var section_minimums := {"slam": 40, "poison": 4, "dense": 6, "load": 5}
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


func physics(count: int) -> void:
	for index in range(count):
		await physics_frame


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
	# Windowed mode first (a maximised window ignores a size request), then the
	# size; wait until the window and the root viewport report it.
	if rendering():
		if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(size_value)
	root.size = size_value
	var settled := await wait_until(func() -> bool: return window_size() == size_value and root.size == size_value, 2000)
	await frames(3)
	return settled and window_size() == size_value and root.size == size_value


func capture(file_name: String, expected: Vector2i) -> void:
	# The tree is paused (art frozen); the next drawn frame is grabbed.
	await frames(3)
	print("CAPTURE ", file_name)
	if not rendering():
		return
	if window_size() != expected or root.size != expected \
			or DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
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
	var sizes: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480)]
	if OS.get_cmdline_user_args().has("--with-1152"):
		sizes.append(Vector2i(1152, 648))
	for size_value in sizes:
		await _size_pass(size_value, size_value == Vector2i(1280, 720))
	await _load_case()
	_write_manifest()
	paused = false
	await set_window(Vector2i(1280, 720))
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
		if count < int(section_minimums[section_name]) or count == 0:
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(section_minimums[section_name])])
		else:
			complete += 1
	print("LAVA POISON PIXEL VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures, complete,
		section_minimums.size()])
	quit(0 if failures == 0 and complete == section_minimums.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


# ---------------------------------------------------------------- helpers --

func make_arena(seed_value: int) -> Node:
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
	(arena.director as Node).enemy_spawned.connect(func(enemy: Node3D) -> void: enemy.set("xp_reward_override", 0))
	await physics(2)
	return arena


func spawn_boss(arena: Node) -> Node3D:
	var bosses: Node3D = arena.bosses
	var schedule: BossSchedule = bosses.schedule
	paused = true
	schedule.stage = 0
	schedule.first_boss_defeated = false
	schedule.next_event_time = 300.0
	arena.elapsed_time = 299.95
	arena.advance_frame(0.1)
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	paused = false
	return bosses.get_boss()


func wait_state(boss: Node3D, wanted: int, max_frames: int) -> bool:
	for index in range(max_frames):
		if not is_instance_valid(boss):
			return false
		if int(boss.get("state")) == wanted:
			return true
		await physics_frame
	return is_instance_valid(boss) and int(boss.get("state")) == wanted


func on_screen(camera: Camera3D, point: Vector3) -> bool:
	if camera.is_position_behind(point):
		return false
	return root.get_visible_rect().has_point(camera.unproject_position(point))


func hazards_of(arena: Node, id: StringName) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for hazard in arena.hazards.get_children():
		if not hazard.is_queued_for_deletion() and (hazard.get("definition") as HazardDefinition).id == id:
			result.append(hazard as Node3D)
	return result


func alive(node: Variant) -> Node3D:
	# Untyped parameter on purpose: a freed instance passed to a typed
	# parameter aborts the call ("Invalid type ... previously freed"). Hazards
	# expire on their own clock while the fixture still holds references.
	return node as Node3D if is_instance_valid(node) else null


func view_of(hazard: Variant) -> Node3D:
	return hazard.call("get_pixel_view") as Node3D if is_instance_valid(hazard) else null


func kill(enemy: Node3D) -> bool:
	if is_instance_valid(enemy) and not bool(enemy.get("is_dead")):
		return bool(enemy.take_attributed_hit(float(enemy.get("health")) + 1.0, DamageSource.PROJECTILE))
	return false


func clear_frozen_corpses(arena: Node, bodies: Array, context: String) -> void:
	# STAGED PAUSED CAPTURES ONLY (never the load case, which runs unpaused).
	# enemy.gd's lethal hit sets a white x4 emission, starts a node-bound
	# squash tween and frees the body in that tween's callback. With the tree
	# paused the tween never runs, so every corpse would stay frozen as a solid
	# white egg on top of its own puddle. Called only AFTER the genuine death
	# hazard requests were made and flushed; frees nothing but bodies that are
	# already dead (the same queue_free the tween ends with). Live enemies and
	# the boss are never touched; puddles are not tied to their source body.
	arena.hazards.flush_now()
	var puddles_before := hazards_of(arena, &"infectious_puddle").size()
	var removed := 0
	var live_left := 0
	for ref in bodies:
		if not is_instance_valid(ref):
			continue
		if not bool(ref.get("is_dead")):
			live_left += 1
			continue
		(ref as Node).queue_free()
		removed += 1
	await frames(2)
	var lingering := 0
	for ref in bodies:
		if is_instance_valid(ref):
			lingering += 1
	var puddles_after := hazards_of(arena, &"infectious_puddle").size()
	print("info: %s removed %d frozen dead Bloated bodies (puddles %d -> %d)" % [context, removed, puddles_before,
		puddles_after])
	check(live_left == 0, "%s: every staged Bloated really died before its body was removed (%d alive)" % [context, live_left])
	check(lingering == 0, "%s: no frozen hit-flash corpse remains over the puddles (%d)" % [context, lingering])
	check(puddles_after == puddles_before and puddles_after >= 1,
		"%s: the real death puddles remain after the corpses are removed (%d -> %d)" % [context, puddles_before, puddles_after])


func gap_direction(center: Vector3, pulses: Array[Node3D], rank: int) -> Vector3:
	# Mid-directions between adjacent pulses, sorted towards the camera (+Z);
	# rank 0 is the most camera-facing gap.
	var angles: Array[float] = []
	for pulse in pulses:
		angles.append(atan2(pulse.global_position.z - center.z, pulse.global_position.x - center.x))
	angles.sort()
	var mids: Array[float] = []
	for index in range(angles.size()):
		var next := angles[(index + 1) % angles.size()] + (TAU if index == angles.size() - 1 else 0.0)
		mids.append((angles[index] + next) * 0.5)
	mids.sort_custom(func(a: float, b: float) -> bool: return sin(a) > sin(b))
	var chosen := mids[clampi(rank, 0, mids.size() - 1)]
	return Vector3(cos(chosen), 0.0, sin(chosen))


func cue_snapshot() -> Dictionary:
	var result := {}
	for id in CUE_IDS:
		result[String(id)] = int(ga.sfx_counts.get(id, 0))
	return result


func cue_delta(before: Dictionary) -> Dictionary:
	var result := {}
	var now := cue_snapshot()
	for key: String in now:
		if int(now[key]) != int(before.get(key, 0)):
			result[key] = int(now[key]) - int(before.get(key, 0))
	return result


func hazard_state(hazard: Variant) -> Dictionary:
	if not is_instance_valid(hazard) or not hazard.is_inside_tree():
		return {"phase": "gone"}
	var view := view_of(hazard)
	return {"phase": int(hazard.get("phase")), "phase_time": snappedf(float(hazard.get("phase_time")), 0.001),
		"column_frame": int(view.get("column_frame")) if view != null else -1}


# ------------------------------------------------------------- size pass --

func _size_pass(size_value: Vector2i, with_clip: bool) -> void:
	var tag := "%dx%d" % [size_value.x, size_value.y]
	begin("slam")
	var settled := await set_window(size_value)
	check(not rendering() or settled, "%s: the window settled" % tag)
	var arena: Node = await make_arena(6161)
	var camera: Camera3D = arena.camera
	var base_camera_size := camera.size
	var boss: Node3D = await spawn_boss(arena)
	check(boss != null, "%s: the real Dune Abomination spawned" % tag)
	if boss == null:
		return
	await wait_state(boss, S_APPROACH, 600)
	boss.set("screen_check_override", 1)
	arena.player.global_position = boss.global_position + Vector3(0.0, 0.0, 3.0)
	boss.set("cooldown_remaining", 0.0)
	var started: bool = await wait_state(boss, S_WINDUP, 600)
	paused = true
	check(started, "%s: the real Plague Slam windup started" % tag)
	if not started:
		paused = false
		return
	await frames(2)
	var center_list := hazards_of(arena, &"boss_slam")
	var pulses := hazards_of(arena, &"boss_pulse")
	check(center_list.size() == 1 and pulses.size() == 6, "%s: centre + six pulse hazards" % tag)
	if center_list.size() != 1 or pulses.size() != 6:
		paused = false
		return
	var center := center_list[0]
	var slam_center: Vector3 = center.global_position
	# The player in the camera-facing safe gap; a Cure and Shards in the ring.
	var hero: Node3D = arena.player
	var player_spot := slam_center + gap_direction(slam_center, pulses, 0) * SAFE_RING
	hero.global_position = Vector3(player_spot.x, hero.global_position.y, player_spot.z)
	var cure_spot := slam_center + gap_direction(slam_center, pulses, 1) * SAFE_RING
	var cure: Node3D = arena.cures.spawn_cure(cure_spot, false)
	var cure_spawned := cure != null
	arena.shards.drop(slam_center + gap_direction(slam_center, pulses, 2) * SAFE_RING, 6)
	# Real Bloated deaths beside the slam (their puddles join the timeline).
	var bloated := load(BLOATED_PATH) as EnemyDefinition
	# Beside the player, on the side AWAY from the slam centre.
	var side := Vector3(-1.0, 0.0, 0.0) if hero.global_position.x <= slam_center.x else Vector3(1.0, 0.0, 0.0)
	var requests_before := int(arena.hazards.get("requests_received"))
	var bodies: Array = []
	var killed := 0
	for index in range(3):
		var spot := hero.global_position + side * (5.5 + 2.6 * float(index)) + Vector3(0.0, 0.0, -1.5 + 1.5 * float(index))
		var body: Node3D = arena.director.spawn_definition(bloated, {"xp_reward": 0}, spot)
		bodies.append(body)
		if kill(body):
			killed += 1
	await frames(2)
	check(killed == 3 and int(arena.hazards.get("requests_received")) - requests_before >= 3,
		"%s: three real Bloated deaths requested their death hazards (%d killed)" % [tag, killed])
	check(hazards_of(arena, &"infectious_puddle").size() == 3, "%s: three genuine death puddles" % tag)
	await clear_frozen_corpses(arena, bodies, "%s slam" % tag)
	check(hazards_of(arena, &"infectious_puddle").size() == 3, "%s: still three genuine death puddles after corpse removal" % tag)
	var targets: Array = NAMED.duplicate()
	if with_clip:
		var clip_index := 0
		var age := CLIP_FROM
		while age <= CLIP_TO + 0.0001:
			targets.append([age, "clip-%03d" % clip_index])
			clip_index += 1
			age += CLIP_STEP
	targets.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	# The fixture's own copy of the centre's age (the centre is freed at 2.0 s).
	var field_clock := float(center.get("age"))
	for target: Array in targets:
		var wanted := float(target[0])
		var label := String(target[1])
		var before := cue_snapshot()
		var behind := wanted - field_clock
		# Small steps (<= 1/24 s) like real frames, so the ambient cue and the
		# activation cues fire in order on the field's own clock.
		while behind > 0.0005:
			var step := minf(behind, 1.0 / 24.0)
			arena.hazards.advance(step)
			behind -= step
		field_clock = maxf(field_clock, wanted)
		var file_name := label if label.begins_with("clip-") else "%s-%s" % [label, tag]
		# The real slam centre expires at 2.0 s (pulses later) while the clip
		# runs to 2.42 s: never hand a freed instance to a typed parameter.
		var live_center := alive(center)
		var live_pulse := alive(pulses[0])
		_check_moment(arena, camera, live_center, pulses, label, tag)
		if ART_DETAIL.has(label):
			_check_column_clear_of_boss(camera, boss, live_center, label, tag)
		manifest.append({"file": file_name + ".png", "size": tag, "slam_age_s": snappedf(wanted, 0.001),
			"kind": "actual-layout", "boss_hidden": false,
			"centre": hazard_state(live_center), "pulse": hazard_state(live_pulse), "cues_started": cue_delta(before),
			"renderer": RenderingServer.get_current_rendering_method()})
		await capture(file_name, size_value)
		if ART_DETAIL.has(label):
			await _art_detail_capture(camera, boss, live_center, label, tag, size_value, wanted)
		if label == "slam-hold":
			camera.size = 7.0
			await capture("closeup-lava-%s" % tag, size_value)
			camera.size = base_camera_size
	check(not cure_spawned or (is_instance_valid(cure) and on_screen(camera, cure.global_position)
		and arena.hazards.find_touching(cure.global_position) == null), "%s: the Cure lies visible in the safe ring" % tag)
	await _poison_closeups(arena, camera, base_camera_size, size_value, tag)
	await _dense_cap(arena, camera, size_value, tag)
	camera.size = base_camera_size
	paused = false


func _boss_occludes_column(camera: Camera3D, boss: Node3D, center: Node3D) -> float:
	# Smallest screen distance (pixels) between the boss and the centre column
	# (base, middle, top); INF when the boss is hidden or off screen.
	if not boss.is_visible_in_tree() or not on_screen(camera, boss.global_position):
		return INF
	var boss_point := camera.unproject_position(boss.global_position + Vector3.UP)
	var best := INF
	for fraction in [0.0, 0.5, 1.0]:
		var probe: Vector3 = center.global_position + Vector3.UP * COLUMN_PROBE_HEIGHT * float(fraction)
		if not camera.is_position_behind(probe):
			best = minf(best, boss_point.distance_to(camera.unproject_position(probe)))
	return best


func _check_column_clear_of_boss(camera: Camera3D, boss_ref: Variant, center_ref: Variant, label: String,
		tag: String) -> void:
	# ACTUAL-LAYOUT visibility of the centre column's shaft with the boss
	# VISIBLE (the art-detail capture cannot stand in for this). CONSERVATIVE:
	# every visible boss body part counts as its full screen-space bounding
	# rect (8 transformed AABB corners) at its NEAREST corner depth, so the
	# estimate can only over-state occlusion. Samples: the shaft (+-0.15 m,
	# the art's 3-texel half width, and its axis) from 0.1 m to 2.3 m up the
	# real billboard plane (camera right/up from the column's foot).
	var boss := alive(boss_ref)
	var center := alive(center_ref)
	var view := view_of(center)
	var column: Sprite3D = view.get("column") if view != null else null
	check(boss != null and column != null and column.visible, "%s %s: boss and centre column present for the occlusion check"
		% [label, tag])
	if boss == null or column == null:
		return
	var body := boss.get("body_root") as Node3D
	check(body != null and boss.is_visible_in_tree(), "%s %s: the boss body is visible in the actual layout" % [label, tag])
	if body == null:
		return
	var view_dir := -camera.global_basis.z.normalized()
	var parts: Array = []
	for node in body.find_children("*", "GeometryInstance3D", true, false):
		var part := node as GeometryInstance3D
		if not part.is_visible_in_tree():
			continue
		var box := part.get_aabb()
		var rect := Rect2()
		var nearest := INF
		for index in range(8):
			var corner := part.global_transform * box.get_endpoint(index)
			var pixel := camera.unproject_position(corner)
			rect = Rect2(pixel, Vector2.ZERO) if index == 0 else rect.expand(pixel)
			nearest = minf(nearest, (corner - camera.global_position).dot(view_dir))
		parts.append([rect, nearest])
	var right := camera.global_basis.x.normalized()
	var up := camera.global_basis.y.normalized()
	var foot := column.global_position
	var samples := 0
	var hidden := 0
	for dx in [-0.15, 0.0, 0.15]:
		for step in range(12):
			var point := foot + right * float(dx) + up * (0.1 + 0.2 * float(step))
			var pixel := camera.unproject_position(point)
			var depth := (point - camera.global_position).dot(view_dir)
			samples += 1
			for part: Array in parts:
				if (part[0] as Rect2).grow(0.5).has_point(pixel) and float(part[1]) < depth - 0.01:
					hidden += 1
					break
	var visible_share := 1.0 - float(hidden) / float(maxi(samples, 1))
	print("info: %s %s column shaft visible with the boss shown: %.0f %% (%d / %d samples hidden, %d boss parts)"
		% [label, tag, visible_share * 100.0, hidden, samples, parts.size()])
	check(parts.size() >= 8, "%s %s: the boss body parts were measured (%d)" % [label, tag, parts.size()])
	check(visible_share >= COLUMN_MIN_VISIBLE, "%s %s: the centre column shaft is NOT hidden by the boss (%.0f %% visible, need %.0f %%)"
		% [label, tag, visible_share * 100.0, COLUMN_MIN_VISIBLE * 100.0])


func _art_detail_capture(camera: Camera3D, boss_ref: Variant, center_ref: Variant, label: String, tag: String,
		size_value: Vector2i, age: float) -> void:
	# ART-DETAIL ONLY, never actual-camera evidence: the real capture above
	# already shows the true layout WITH the boss. When the frozen boss covers
	# the centre column, one extra frame is taken with the boss hidden, and its
	# visibility is restored right away. The tree is paused, so nothing else
	# changes between the two captures (checked via the column frame).
	var boss := alive(boss_ref)
	var center := alive(center_ref)
	if boss == null or center == null:
		print("info: %s %s art-detail skipped (boss or centre gone)" % [label, tag])
		return
	var distance := _boss_occludes_column(camera, boss, center)
	var limit := float(root.get_visible_rect().size.y) * OCCLUDE_FRACTION
	print("info: %s %s boss-to-column screen distance %.1f px (limit %.1f)" % [label, tag, distance, limit])
	if distance > limit:
		return
	var view := view_of(center)
	var frame_before := int(view.get("column_frame")) if view != null else -1
	var was_visible := boss.visible
	var file_name := "artdetail-boss-hidden-%s-%s" % [label, tag]
	boss.visible = false
	await capture(file_name, size_value)
	boss.visible = was_visible
	check(is_instance_valid(boss) and boss.visible == was_visible, "%s %s: boss visibility restored after the art-detail capture"
		% [label, tag])
	var frame_after := int(view.get("column_frame")) if is_instance_valid(view) else -1
	check(frame_after == frame_before, "%s %s: the art-detail capture shows the same column frame (%d / %d)"
		% [label, tag, frame_before, frame_after])
	manifest.append({"file": file_name + ".png", "size": tag, "slam_age_s": snappedf(age, 0.001),
		"kind": "art-detail (boss hidden temporarily; NOT actual-camera evidence, see the matching actual-layout file)",
		"boss_hidden": true, "actual_layout_file": "%s-%s.png" % [label, tag], "centre": hazard_state(center),
		"renderer": RenderingServer.get_current_rendering_method()})


func _check_moment(arena: Node, camera: Camera3D, center: Node3D, pulses: Array[Node3D], label: String, tag: String) -> void:
	var hero: Node3D = arena.player
	check(arena.hazards.find_touching(hero.global_position) == null, "%s %s: the player stands in a safe gap" % [label, tag])
	if label.begins_with("clip-"):
		return
	check(on_screen(camera, hero.global_position), "%s %s: the player is on screen" % [label, tag])
	# center arrives sanitised (null once expired); pulses may also expire, so
	# every element goes through alive() before use.
	var live_center := alive(center)
	var center_view := view_of(live_center)
	var center_frame := int(center_view.get("column_frame")) if center_view != null else -1
	var pulse_view := view_of(alive(pulses[0]) if not pulses.is_empty() else null)
	var pulse_frame := int(pulse_view.get("column_frame")) if pulse_view != null else -1
	var center_infects := live_center != null and bool(live_center.call("can_infect"))
	match label:
		"slam-warning-early":
			check(live_center != null and center_frame == -1 and not center_infects,
				"%s %s: warning without a column" % [label, tag])
			check(live_center != null and on_screen(camera, live_center.global_position), "%s %s: the slam is on screen" % [label, tag])
		"slam-warning-end":
			check(center_frame >= 0 and center_frame <= 2, "%s %s: only the bulge precursor (%d)" % [label, tag, center_frame])
		"slam-first-active":
			check(center_infects and center_frame == 3, "%s %s: active on its full-height first frame" % [label, tag])
		"slam-hold":
			check(center_frame >= 5 and center_frame <= 7 and pulse_frame <= 2, "%s %s: centre holds, pulses still warn" % [label, tag])
		"collapse-and-pulses":
			check(live_center != null and center_frame >= 8 and pulse_frame == 3 and not center_infects,
				"%s %s: centre collapses harmlessly while the pulses erupt" % [label, tag])
			var shown := 0
			for pulse_ref in pulses:
				var pulse := alive(pulse_ref)
				if pulse != null and on_screen(camera, pulse.global_position):
					shown += 1
			check(shown >= 4, "%s %s: the pulse ring is on screen (%d / 6)" % [label, tag, shown])
		"pulse-hold":
			check(pulse_frame >= 5 and pulse_frame <= 7, "%s %s: pulses hold" % [label, tag])
		"pulse-collapse":
			check(pulse_frame >= 8 and pulse_frame <= 12, "%s %s: pulses collapse" % [label, tag])
			var bubbling := 0
			for puddle in hazards_of(arena, &"infectious_puddle"):
				var puddle_view := view_of(puddle)
				if puddle_view == null:
					continue
				for sprite_ref in puddle_view.get("bubbles"):
					if is_instance_valid(sprite_ref) and (sprite_ref as Sprite3D).visible:
						bubbling += 1
			check(bubbling >= 1, "%s %s: the puddles bubble (%d)" % [label, tag, bubbling])


func _poison_closeups(arena: Node, camera: Camera3D, base_camera_size: float, size_value: Vector2i, tag: String) -> void:
	begin("poison")
	var puddles := hazards_of(arena, &"infectious_puddle")
	check(puddles.size() >= 1, "%s: a live puddle for the close-up" % tag)
	if puddles.is_empty():
		return
	var puddle := puddles[0]
	var hero: Node3D = arena.player
	var keep := hero.global_position
	# Stand at the puddle's camera-side edge (immune fixture player) and zoom.
	hero.global_position = puddle.global_position + Vector3(0.0, 0.0, 2.9)
	camera.size = 6.0
	await capture("closeup-poison-%s" % tag, size_value)
	# Step the field until an ACCEPTED ambient cue marks a featured pop.
	# GameAudio's group throttle (0.8 s) runs on the real clock while this
	# fixture steps the field quickly, so let real time pass first (the
	# timer processes while the tree is paused).
	await create_timer(0.9, true, false, true).timeout
	var view := view_of(puddle)
	var synced_before := int(arena.hazards.get("ambient_pops_synced"))
	var popped := false
	for index in range(120):
		arena.hazards.advance(1.0 / 24.0)
		# The puddle can expire during these 5 s of field time.
		if not is_instance_valid(puddle) or not is_instance_valid(view):
			print("info: %s the close-up puddle expired before a featured pop" % tag)
			break
		if int(arena.hazards.get("ambient_pops_synced")) > synced_before and int(view.get("featured_pops")) > 0:
			popped = true
			break
	print("info: %s featured pop after %s accepted cues" % [tag, str(int(arena.hazards.get("ambient_pops_synced")) - synced_before)])
	check(popped, "%s: an accepted ambient cue shows a featured pop on the nearby puddle" % tag)
	if popped:
		arena.hazards.advance(0.05)
		await capture("closeup-poison-pop-%s" % tag, size_value)
	hero.global_position = keep
	camera.size = base_camera_size


func _dense_cap(arena: Node, camera: Camera3D, size_value: Vector2i, tag: String) -> void:
	begin("dense")
	var hero: Node3D = arena.player
	var feet := hero.global_position
	var slam := load(SLAM_PATH) as HazardDefinition
	var pulse := load(PULSE_PATH) as HazardDefinition
	var slam_center := feet + Vector3(0.0, 0.0, -SAFE_RING)
	arena.hazards.request_hazard(slam, slam_center)
	for index in range(6):
		var angle := TAU * float(index) / 6.0 + 0.3
		arena.hazards.request_hazard(pulse, slam_center + Vector3(cos(angle), 0.0, sin(angle)) * 5.5)
	var bloated := load(BLOATED_PATH) as EnemyDefinition
	var requests_before := int(arena.hazards.get("requests_received"))
	var bodies: Array = []
	var killed := 0
	for index in range(6):
		var spot := feet + Vector3(-9.0 + 3.6 * float(index), 0.0, 4.5 + float(index % 2))
		var body: Node3D = arena.director.spawn_definition(bloated, {"xp_reward": 0}, spot)
		bodies.append(body)
		if kill(body):
			killed += 1
	await frames(2)
	arena.hazards.flush_now()
	check(killed == 6 and int(arena.hazards.get("requests_received")) - requests_before >= 6,
		"%s: six real Bloated deaths requested their death hazards (%d killed)" % [tag, killed])
	await clear_frozen_corpses(arena, bodies, "%s dense" % tag)
	var nodes: int = arena.hazards.get_child_count()
	check(nodes <= 12, "%s: the 12-node hazard cap holds (%d)" % [tag, nodes])
	check(int(arena.hazards.get("hazards_removed_at_node_cap")) + int(arena.hazards.get("hazards_evicted")) > 0,
		"%s: the cap policy removed or evicted older hazards" % tag)
	# Into the slam's active phase; puddles are active too.
	var centers := hazards_of(arena, &"boss_slam")
	var target := (slam.warning_seconds + 0.2) - (float(centers[0].get("age")) if not centers.is_empty() else 0.0)
	while target > 0.0005:
		var step := minf(target, 1.0 / 24.0)
		arena.hazards.advance(step)
		target -= step
	var sprites := 0
	for hazard in arena.hazards.get_children():
		var view := view_of(hazard)
		if view != null:
			sprites += (view.call("upright_nodes") as Array).size()
	print("info: %s dense cap nodes=%d upright billboards=%d" % [tag, arena.hazards.get_child_count(), sprites])
	check(sprites <= 12 * 6, "%s: bounded upright billboards (%d)" % [tag, sprites])
	check(on_screen(camera, slam_center), "%s: the dense case is on screen" % tag)
	await capture("dense-cap-%s" % tag, size_value)


# ------------------------------------------------------------------- load --

func _load_case() -> void:
	begin("load")
	var size_value := Vector2i(1280, 720)
	await set_window(size_value)
	var arena: Node = await make_arena(7171)
	var hero: Node3D = arena.player
	var slam := load(SLAM_PATH) as HazardDefinition
	var pulse := load(PULSE_PATH) as HazardDefinition
	var bloated := load(BLOATED_PATH) as EnemyDefinition
	var frame_usec := PackedInt64Array()
	var draw_peak := 0
	var node_peak := 0
	var sprite_peak := 0
	var next_slam := 0.0
	var next_death := 0.5
	var elapsed := 0.0
	var last := Time.get_ticks_usec()
	var started := last
	while elapsed < LOAD_SECONDS:
		await process_frame
		var now := Time.get_ticks_usec()
		frame_usec.append(now - last)
		last = now
		elapsed = float(now - started) / 1000000.0
		if elapsed >= next_slam:
			next_slam += 3.0
			var slam_center := hero.global_position + Vector3(0.0, 0.0, -SAFE_RING)
			arena.hazards.request_hazard(slam, slam_center)
			for index in range(6):
				var angle := TAU * float(index) / 6.0 + elapsed
				arena.hazards.request_hazard(pulse, slam_center + Vector3(cos(angle), 0.0, sin(angle)) * 5.5)
		if elapsed >= next_death:
			next_death += 1.0
			for index in range(2):
				var angle := elapsed * 1.7 + PI * float(index)
				kill(arena.director.spawn_definition(bloated, {"xp_reward": 0},
					hero.global_position + Vector3(cos(angle), 0.0, sin(angle)) * 7.0))
		node_peak = maxi(node_peak, arena.hazards.get_child_count())
		var sprites := 0
		for hazard in arena.hazards.get_children():
			var view := view_of(hazard)
			if view != null:
				sprites += (view.call("upright_nodes") as Array).size()
		sprite_peak = maxi(sprite_peak, sprites)
		draw_peak = maxi(draw_peak, int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)))
	var sorted := frame_usec.duplicate()
	sorted.sort()
	var count := sorted.size()
	print("info: load %.1f s frames=%d p50=%.2f ms p95=%.2f ms p99=%.2f ms max=%.2f ms draw_calls_peak=%d hazard_nodes_peak=%d upright_peak=%d renderer=%s (MACHINE-DEPENDENT INFORMATION, not an FPS promise)"
		% [elapsed, count, float(sorted[count >> 1]) / 1000.0, float(sorted[mini(count - 1, int(count * 0.95))]) / 1000.0,
		float(sorted[mini(count - 1, int(count * 0.99))]) / 1000.0, float(sorted[count - 1]) / 1000.0, draw_peak, node_peak,
		sprite_peak, RenderingServer.get_current_rendering_method()])
	check(count > 10, "the load case ran (%d frames)" % count)
	check(node_peak <= 12, "hazard nodes never exceed 12 (%d)" % node_peak)
	check(sprite_peak <= 12 * 6, "upright billboards stay bounded (%d)" % sprite_peak)
	check(int(arena.director.live_enemy_count()) <= 240, "the enemy cap holds")
	arena.hazards.clear_all()
	await frames(2)
	check(arena.hazards.get_child_count() == 0, "clear_all leaves no hazard art behind")


func _write_manifest() -> void:
	var path := Paths.output_file(OUTPUT, "manifest.json")
	var handle := FileAccess.open(path, FileAccess.WRITE)
	if handle == null:
		print("info: could not write ", path)
		return
	handle.store_string(JSON.stringify({"generator": "tests/visual/lava_poison_pixel_visual.gd",
		"notes": ["Ages are the slam centre hazard's own clock; the tree is paused and the HazardField is stepped in <= 1/24 s steps.",
			"The boss stays frozen in its windup pose while the field clock is stepped (presentation review, not a live fight).",
			"cues_started lists GameAudio voices actually started inside each step (the boss's own boss_slam cue is not part of the stepped field clock).",
			"kind=actual-layout files are the real camera evidence (boss visible). kind=art-detail files hide the frozen boss for that one capture only.",
			"Dead Bloated bodies are freed after their real death hazard request: paused, their lethal flash tween (white, squashed) would never finish."],
		"captures": manifest}, "  "))
	handle.close()
	print("MANIFEST ", path)
