extends SceneTree

# ---------------------------------------------------------------------------
# SAINT PIXEL visual fixture (Saint pixel-art pass): captures of the REAL arena, camera,
# render pipeline and a REAL Thirsting Saint (summoned through the accepted
# debug entries, spawned by the real BossDirector) in its real phases, with its
# real Weeping Pools in the real HazardField. No mock art. The tree is PAUSED
# for every still; time advances only through production clocks:
#   step(n)   exactly n PLAYING iterations (the specialist / Abomination pixel CLOCK HANDSHAKE),
#             audited against the SUBJECT Saint's renderer clock (its physics)
#             and Arena.elapsed_time (process). PRE-SUBJECT warmup (fresh arena
#             settle, the summon before the Saint exists) is audited separately
#             on Arena.elapsed_time; an operational step that could not be
#             measured fails check_clock.
# Before every PNG the Saint's real state / tell, its snapshot (lane geometry,
# committed points) or the pools' real field phases are asserted, plus the
# phase each material REALLY holds.
#
# PIXEL PROOFS (real renderer only; logical points map into the PHYSICAL PNG
# through root.get_stretch_transform())
#   ground   SLOT-HIDDEN DIFFERENCE with the tree paused (frame A; reference R
#            with ONLY the subject ground node hidden; node restored, frame B
#            re-captured; unstable A != B pixels skipped). Rim cells of the
#            exact lane / disc (CPU cover mirrors) must be CHANGED by the node
#            and show a COOL mirror colour (danger phases) or must NOT (the
#            harmless natural fade); no changed pixel of the plane's screen
#            rectangle may map (pixel centre -> ground ray, 1.5 px slack)
#            beyond the documented cover bound (lane: Abomination lane rule; disc: reach +
#            one cell diagonal).
#   escape   with EVERY Saint pool ground hidden, ground samples of the free
#            half beyond the snapshotted target are unchanged.
#   upright  every drawn instance of the Saint renderer / pool views READ BACK
#            and decoded to its atlas cell; each opaque texel is tested only if
#            NOT depth-occluded (exact rays against every visible body part box
#            of every enemy, the player's billboard, the drawn test wall, and
#            nearer read-back FX texels; equal depth = GPU tie, not asserted);
#            >= 70 % of visible texels and of the wanted kind's texels (>= 6)
#            match within GPU float tolerance (the atlas is RGBA8: expected
#            colours are already quantized).
#   UI COVER samples under REAL painted HUD rectangles count as "ui" and are
#            never judged (same rules as the Abomination pixel suite: only what a control really
#            paints; transparent containers add nothing).
#
# PER WINDOW SIZE (1280x720 and 640x480, WINDOWED, exact PNG size asserted)
#   reflection-early, lunge-strike, lunge-start, lunge-mid, lunge-recovery,
#   lunge-wallstop; relocate-burrow, relocate-emerge; pools-reflection,
#   pools-warning, pools-active, pools-fade, pools-evict;
#   combined-pools-poison-lava (3 Saint pools + active poison + active lava +
#   player + Cure + Shard, staged request ticks from the real data durations,
#   counted from the REAL REFLECTION entry: lava before the STRIKE, poison
#   after it, the still at the pools' mid-ACTIVE)
# pools-active binds its phase / ground / upright proofs to ONE ACTIVE outer
# pool chosen geometrically BEFORE any proof (clear of player, body and HUD).
# SEQUENCE (1280x720): seq-lunge-NNN and seq-pools-NNN every 5 physics steps
#   (12 fps, measured on both clocks)
# FAR ORIGIN (1280x720): farorigin-pos / -neg beyond +-2048 m (the Saint gets
#   there by a REAL leash relocation): every READ-BACK quad corner inside its
#   view's local custom_aabb; every pool ground node encloses its exact disc
# LOAD (1280x720, fixed 20 s, timing INFORMATION ONLY): the Saint under
#   periodic lava / poison; STAGED: on APPROACH frames the player stands at
#   9 m with the lunge preferred (debug_next_pattern, legal range) until one
#   real lunge ATTACKED, then at 4 m with the pools preferred until one real
#   volley ATTACKED; afterwards it fights naturally. Asserted: >= 1 lunge and
#   >= 1 volley, nonzero afterimage and pool-upright occupancy, the 12-node /
#   4 Saint pool / 6 poison caps and the fixed renderer budgets. Frame-time
#   p50/p95/p99, draw calls, occupancy and dropped decoration are printed only.
#
#   REAL RENDERER REQUIRED (headless prints UNSUPPORTED and fails).
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 \
#       --script res://tests/visual/saint_pixel_visual.gd -- --out=<absolute folder OUTSIDE the project>
#   (Compatibility: add --rendering-method gl_compatibility and another --out)
# Prints "SECTION", "CAPTURE", "info:" and
# "SAINT PIXEL VISUAL captures=N checks=N failures=M sections=K/K".
# Fixture staging (also in the manifest): debug_fixture arena, immune player,
# spawning off, the accepted summon entries, the Saint's screen gate forced on,
# cooldown zeroed and the on-screen clock aligned to its threshold, patterns
# preferred through debug_next_pattern (legal ranges), a drawn test wall, the
# player held beyond the leash before every audited step until the Saint's own
# relocate timer burrows it, then moved back next to the real BURROW for the
# burrow still and, once the real EMERGE has begun, next to the director's NEW
# emerge point for the emerge still, hazards / pickups
# requested at staged ticks, debug placement of the player far from the origin.
# COMPOSITION: lunge stills use a continuous bearing placing the Saint / its
# lane lower-right of the player (first bearing with a free corridor), away
# from the upper-left HUD; pool stills put the boss lower-right so the ring of
# pools and the free escape half stay inside the frame.
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/saint_pixel_art.gd")
const Fx := preload("res://scripts/presentation/saint_pixel_fx.gd")
const PoolView := preload("res://scripts/presentation/saint_pool_view.gd")
const Fixture := preload("res://tests/support/saint_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const BLOATED := "res://data/enemies/bloated.tres"
const PULSE := "res://data/hazards/boss_pulse.tres"
const SAINT_POOL := "res://data/hazards/saint_pool.tres"
const POOL_ID := &"saint_pool"
const LUNGE := &"saint_lunge"
const POOLS := &"saint_pools"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const S_EMERGE := 0
const S_APPROACH := 1
const S_WINDUP := 2
const S_ATTACK := 3
const S_RECOVERY := 4
const S_BURROW := 5
const STATE_NAMES := ["EMERGE", "APPROACH", "WINDUP", "ATTACK", "RECOVERY", "BURROW", "HIDDEN", "DEATH"]
const T_REFLECTION := 1
const T_STRIKE := 2
const H_WARNING := 0
const H_ACTIVE := 1
const H_FADING := 2
const DISC_DANGER := 0
const DISC_HARMLESS := 1
const SEQUENCE_STEPS := 5
const LUNGE_FRAMES := 24
const POOL_FRAMES := 36
const LOAD_SECONDS := 20.0
const CLOCK_TOLERANCE := 0.0001
const COLOR_TOLERANCE := 0.09
const OLD_CULL_EXTENT := 2048.0
const FAR_TARGETS := {"farorigin-pos": Vector3(5216.0, 0.0, 3104.0), "farorigin-neg": Vector3(-6304.0, 0.0, -4720.0)}
const STABLE_TOLERANCE := 0.02
const CHANGE_TOLERANCE := 0.03
const FX_TIE := 0.001
const UI_ALPHA_MIN := 0.004
# Composition (boss -> player bearings): the Saint / lane lower-right of the
# player, away from the upper-left HUD (first one with a free corridor).
const LUNGE_BEARINGS: Array[float] = [203.7, 213.7, 193.7, 223.7, 183.7]
const WALL_BEARINGS: Array[float] = [158.3, 168.3, 148.3, 178.3]
const POOL_BEARING := 200.0
const POOL_RANGE := 4.0
const LUNGE_RANGE := 9.0

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
# Lower bounds counted from the source for both sizes (reachable headless;
# captures add their size / mapping checks only when rendering): per size
# lunge 19, relocate 6, pools 15, combined 4; once sequence 4, farorigin
# 2 x 4 + 1, load 6.
var section_minimums := {"lunge": 38, "relocate": 12, "pools": 30, "combined": 8, "sequence": 4, "farorigin": 9, "load": 6}
var _draw_scripts := {}
var occluders: Array[MeshInstance3D] = []
var manifest: Array = []
var clock_audit := {"calls": 0, "ticks": 0, "mismatches": 0, "unmeasured": 0, "worst_physics_error_s": 0.0,
	"worst_process_error_s": 0.0, "warmup_calls": 0, "warmup_ticks": 0, "warmup_unmeasured": 0}
var clock_failures: Array = []
var _audit_mark := 0
var _unmeasured_mark := 0
var last_image: Image = null
var subject: Node = null
var out_folder := ""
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
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	out_folder = _out_folder()
	print("info: renderer method=%s adapter=%s display=%s physics_ticks=%d out=%s" % [RenderingServer.get_current_rendering_method(),
		RenderingServer.get_video_adapter_name(), DisplayServer.get_name(), Engine.physics_ticks_per_second, out_folder])
	if not rendering():
		print("SAINT PIXEL VISUAL UNSUPPORTED MODE headless: no stills, no MultiMesh read-backs (real renderer required)")
	for size_value: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
		var tag := "%dx%d" % [size_value.x, size_value.y]
		begin("lunge")
		var settled := await set_window(size_value)
		check(not rendering() or settled, "%s: the window settled (windowed)" % tag)
		await _lunge(size_value, tag)
		begin("relocate")
		await _relocate(size_value, tag)
		begin("pools")
		await _pools(size_value, tag)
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
	session.selected_mode = saved_mode
	session.selected_map_id = &"desert_dunes"
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	for drain_step in range(5):
		OS.delay_msec(60)
		await process_frame
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	check(not out_folder.is_empty(), "--out named an absolute folder outside the project")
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
	print("SAINT PIXEL VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures, complete,
		section_minimums.size()])
	quit(0 if failures == 0 and complete == section_minimums.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _out_folder() -> String:
	var folder := ""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--out="):
			folder = argument.trim_prefix("--out=")
	var project := ProjectSettings.globalize_path("res://").simplify_path().to_lower()
	if not folder.is_absolute_path() or folder.begins_with("res://") or folder.begins_with("user://") \
			or folder.simplify_path().to_lower().begins_with(project):
		return ""
	DirAccess.make_dir_recursive_absolute(folder)
	return folder


func out_file(file_name: String) -> String:
	return out_folder.path_join(file_name) if not out_folder.is_empty() else ""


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
	arena.set("debug_fixture", true)
	for property: String in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, seed_value)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	subject = null
	occluders.clear()
	await step(2, true)
	return arena


func summon_subject(arena: Node) -> Node3D:
	# The accepted debug entries (tests/support/saint_fixture.gd STAGING), the
	# real director spawn, then real audited steps out of EMERGE.
	var hooks: RefCounted = arena.get("debug_hooks")
	if hooks == null:
		return null
	hooks.call("execute", &"insight", 3)
	hooks.call("execute", &"saint_summon")
	await step(3, true)
	var bosses: Node3D = arena.bosses
	if not bool(bosses.is_optional_event_active()):
		return null
	paused = true
	bosses.advance(5.0, arena.elapsed_time)
	await frames(1)
	var saint: Node3D = bosses.get_boss()
	subject = saint
	if saint != null:
		saint.set("screen_check_override", 1)
		await until_state(saint, S_APPROACH, 300)
	return saint


func fx_of(boss: Node) -> Fx:
	return boss.get("saint_fx") as Fx if is_instance_valid(boss) else null


func state_of(boss: Node) -> int:
	return int(boss.get("state")) if is_instance_valid(boss) else -1


func state_name(boss: Node) -> String:
	var value := state_of(boss)
	return String(STATE_NAMES[value]) if value >= 0 and value < STATE_NAMES.size() else "freed"


func clocks() -> Dictionary:
	var scene := current_scene
	if scene == null or not ("elapsed_time" in scene) or not is_instance_valid(subject):
		return {}
	var fx := fx_of(subject)
	if fx == null or bool(subject.get("is_dead")):
		return {}
	return {"physics_s": fx.clock(), "process_s": float(scene.get("elapsed_time"))}


func process_clock() -> Dictionary:
	var scene := current_scene
	if scene == null or not ("elapsed_time" in scene):
		return {}
	return {"process_s": float(scene.get("elapsed_time"))}


func step(count: int, warmup: bool = false) -> void:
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
			clock_failures.append({"section": section, "warmup": true, "requested_steps": count})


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
		"%s: every operational step(n) was measured (%d new unmeasured) and advanced exactly n/60 s on the Saint renderer clock and Arena.elapsed_time (%d new mismatches; pre-subject warmup %d calls; needs --fixed-fps 60 --max-fps 60) %s"
		% [label, fresh_unmeasured, fresh, int(clock_audit["warmup_calls"]), str(clock_failures.slice(maxi(0, clock_failures.size() - 2)))])


func step_until(condition: Callable, max_steps: int) -> bool:
	for index in range(max_steps):
		if bool(condition.call()):
			return true
		await step(1)
	return bool(condition.call())


func until_state(boss: Node, wanted: int, max_steps: int) -> bool:
	return await step_until(func() -> bool: return state_of(boss) == wanted, max_steps)


func until_tell(boss: Node, wanted: int, max_steps: int) -> bool:
	return await step_until(func() -> bool: return state_of(boss) == S_WINDUP and int(boss.get("tell")) == wanted, max_steps)


func force(arena: Node, boss: Node3D, pattern_id: StringName, distance: float, bearing_degrees: float) -> bool:
	# See the header STAGING: the Saint itself decides at the next legal tick.
	await until_state(boss, S_APPROACH, 400)
	Fixture.prepare(arena, boss, pattern_id, distance, bearing_degrees)
	if not await until_state(boss, S_WINDUP, 240):
		return false
	var pattern := boss.get("active_pattern") as BossAttackPattern
	return pattern != null and pattern.id == pattern_id


func pools_of(arena: Node) -> Array[Node3D]:
	return Fixture.pools_of(arena)


func pool_view(hazard: Node) -> PoolView:
	return hazard.call("get_saint_pool_view") as PoolView if is_instance_valid(hazard) else null


func capture(file_name: String, expected: Vector2i, note: String = "", extra: Dictionary = {}) -> void:
	last_image = null
	_refresh_all()
	await frames(3)
	print("CAPTURE ", file_name)
	var entry := {"file": file_name + ".png", "size": "%dx%d" % [expected.x, expected.y], "kind": "actual-layout",
		"renderer": RenderingServer.get_current_rendering_method(), "clock": clocks(), "boss": boss_summary(),
		"draw_calls": int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))}
	if not note.is_empty():
		entry["note"] = note
	for key: Variant in extra:
		entry[key] = extra[key]
	manifest.append(entry)
	if not rendering() or out_folder.is_empty():
		return
	if window_size() != expected or root.size != expected:
		await set_window(expected)
	var path := out_file(file_name + ".png")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(image != null and image.get_size() == expected, "%s: the capture is really %dx%d (got %s)" % [file_name, expected.x,
		expected.y, str(image.get_size()) if image != null else "none"])
	if image == null or image.get_size() != expected:
		return
	image.save_png(path)
	captures += 1
	var logical := root.get_visible_rect()
	var mapped := Rect2(logical_to_image() * logical.position, Vector2.ZERO).expand(logical_to_image() * logical.end)
	var mapping_ok := mapped.position.distance_to(Vector2.ZERO) <= 1.0 and mapped.end.distance_to(Vector2(expected)) <= 1.0
	entry["logical_rect"] = str(logical)
	entry["mapped_rect"] = str(mapped)
	check(mapping_ok, "%s: the logical viewport %s maps onto the %dx%d PNG (%s)" % [file_name, str(logical), expected.x,
		expected.y, str(mapped)])
	last_image = image if mapping_ok else null
	var cover: Array[String] = []
	for rect in ui_rects():
		cover.append(str(rect))
	entry["ui_cover_rects_physical"] = cover


func _refresh_all() -> void:
	for node: Node in get_nodes_in_group(Fx.GROUP):
		(node as Fx).refresh()
	for node: Node in get_nodes_in_group(PoolView.GROUP):
		(node as PoolView).refresh()


func boss_summary() -> Dictionary:
	var result := {}
	if is_instance_valid(subject):
		var fx := fx_of(subject)
		result["state"] = state_name(subject)
		result["tell"] = int(subject.get("tell"))
		if fx != null:
			result["saint_fx"] = fx.snapshot()
	var pools: Array = []
	for node: Node in get_nodes_in_group(PoolView.GROUP):
		pools.append((node as PoolView).snapshot())
	result["pool_views"] = pools
	return result


func logical_to_image() -> Transform2D:
	return root.get_stretch_transform()


func on_screen(camera: Camera3D, point: Vector3) -> bool:
	return not camera.is_position_behind(point) and root.get_visible_rect().has_point(camera.unproject_position(point))


func pixel_at(image: Image, camera: Camera3D, point: Vector3) -> Color:
	var physical := logical_to_image() * camera.unproject_position(point)
	return image.get_pixel(clampi(floori(physical.x), 0, image.get_width() - 1), clampi(floori(physical.y), 0, image.get_height() - 1))


func image_px(image: Image, physical: Vector2) -> Color:
	return image.get_pixel(clampi(floori(physical.x), 0, image.get_width() - 1), clampi(floori(physical.y), 0, image.get_height() - 1))


func ground_hit(camera: Camera3D, physical: Vector2, height: float) -> Vector3:
	var logical := logical_to_image().affine_inverse() * physical
	var origin := camera.project_ray_origin(logical)
	var normal := camera.project_ray_normal(logical)
	if absf(normal.y) < 0.000001:
		return Vector3.INF
	return origin + normal * ((height - origin.y) / normal.y)


func channel_delta(a: Color, b: Color) -> float:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))


# Colour class, ONLY ever used together with the hidden-node DIFFERENCE (the
# pixel must really have been changed by the subject node): a COOL mirror tone
# (cyan rim or near-white glint over sand). Desert sand is never cool.
func cool(color: Color) -> bool:
	return color.b >= 0.6 and color.g >= 0.6 and color.b >= color.r + 0.03


# ------------------------------------------------------------- UI cover --
# The HUD is drawn OVER the 3D frame. A sample under a REAL painted HUD
# rectangle is counted as "ui" and skipped - never judged (see the header).

func ui_rects() -> Array[Rect2]:
	var result: Array[Rect2] = []
	if not rendering():
		return result
	var to_image := logical_to_image()
	var screen := Rect2(Vector2.ZERO, Vector2(window_size()))
	for node: Node in root.find_children("*", "Control", true, false):
		var control := node as Control
		if control == null or control.get_viewport() != root or not control.is_visible_in_tree():
			continue
		var alpha := _ui_alpha(control)
		if alpha <= UI_ALPHA_MIN:
			continue
		var drawn := _control_drawn(control, alpha)
		if not drawn.has_area():
			continue
		var physical: Rect2 = (to_image * control.get_global_transform_with_canvas()) * drawn
		physical = physical.grow(1.0).intersection(screen)
		if physical.has_area():
			result.append(physical)
	return result


func ui_covers(rects: Array[Rect2], physical: Vector2) -> bool:
	var centre := Vector2(floorf(physical.x) + 0.5, floorf(physical.y) + 0.5)
	for rect in rects:
		if rect.has_point(centre):
			return true
	return false


func _ui_alpha(item: CanvasItem) -> float:
	var alpha := item.self_modulate.a
	var node: Node = item
	while node != null and not (node is CanvasLayer) and not (node is Viewport):
		if node is CanvasItem:
			alpha *= (node as CanvasItem).modulate.a
		node = node.get_parent()
	return alpha


func _custom_draw(control: Control) -> bool:
	var script := control.get_script() as Script
	if script == null:
		return false
	if not _draw_scripts.has(script):
		var found := false
		for method: Dictionary in script.get_script_method_list():
			if String(method.get("name", "")) == "_draw":
				found = true
		_draw_scripts[script] = found
	return bool(_draw_scripts[script])


func _stylebox_drawn(box: StyleBox, rect: Rect2, alpha: float) -> Rect2:
	if box == null or box is StyleBoxEmpty:
		return Rect2()
	if box is StyleBoxFlat:
		var flat_box := box as StyleBoxFlat
		var fill := flat_box.draw_center and flat_box.bg_color.a * alpha > UI_ALPHA_MIN
		var border := flat_box.border_color.a * alpha > UI_ALPHA_MIN and (flat_box.border_width_left + flat_box.border_width_top
			+ flat_box.border_width_right + flat_box.border_width_bottom) > 0
		var shadow := flat_box.shadow_size > 0 and flat_box.shadow_color.a * alpha > UI_ALPHA_MIN
		var body := Rect2(rect.position - Vector2(flat_box.expand_margin_left, flat_box.expand_margin_top),
			rect.size + Vector2(flat_box.expand_margin_left + flat_box.expand_margin_right, flat_box.expand_margin_top + flat_box.expand_margin_bottom))
		var painted := Rect2()
		if fill or border:
			painted = body
		if shadow:
			var cast := Rect2(body.position + flat_box.shadow_offset, body.size).grow(float(flat_box.shadow_size))
			painted = cast if not painted.has_area() else painted.merge(cast)
		if painted.has_area() and flat_box.anti_aliasing:
			painted = painted.grow(flat_box.anti_aliasing_size)
		return painted
	if box is StyleBoxTexture:
		var textured := box as StyleBoxTexture
		if textured.texture == null:
			return Rect2()
		return Rect2(rect.position - Vector2(textured.expand_margin_left, textured.expand_margin_top),
			rect.size + Vector2(textured.expand_margin_left + textured.expand_margin_right,
			textured.expand_margin_top + textured.expand_margin_bottom))
	return rect


func _locator_drawn(control: Control) -> Rect2:
	# Mirror of cure_locator.gd _draw(): the edge triangle and its tag.
	if not bool(control.get("target_active")):
		return Rect2()
	var at: Vector2 = control.get("_arrow_position")
	var forward := Vector2.from_angle(float(control.get("_arrow_angle")))
	var side := forward.orthogonal()
	var arrow := 18.0
	var painted := Rect2(at + forward * arrow, Vector2.ZERO)
	painted = painted.expand(at - forward * arrow * 0.6 + side * arrow * 0.8)
	painted = painted.expand(at - forward * arrow * 0.6 - side * arrow * 0.8)
	painted = painted.grow(1.5)
	var font := ThemeDB.fallback_font
	var text := control.tr(String(control.get("label_text")))
	var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14)
	var label_center := at - forward * (arrow + 16.0 + maxf(0.0, text_size.x - 50.0) * 0.5)
	var baseline := label_center + Vector2(-text_size.x * 0.5, text_size.y * 0.3)
	var tag_rect := Rect2(baseline - Vector2(0.0, font.get_ascent(14)), text_size).grow(4.0)
	return painted.merge(tag_rect)


func _control_drawn(control: Control, alpha: float) -> Rect2:
	var rect := Rect2(Vector2.ZERO, control.size)
	if "target_active" in control and "_arrow_position" in control:
		return _locator_drawn(control)
	if control is ColorRect:
		return rect if (control as ColorRect).color.a * alpha > UI_ALPHA_MIN else Rect2()
	if control is Label:
		return rect.grow(float(control.get_theme_constant("outline_size"))) \
			if not (control as Label).text.strip_edges().is_empty() and (control as Label).visible_ratio > 0.0 else Rect2()
	if control is RichTextLabel:
		return rect if not (control as RichTextLabel).get_parsed_text().strip_edges().is_empty() else Rect2()
	if control is TextureRect:
		return rect if (control as TextureRect).texture != null else Rect2()
	if control is NinePatchRect:
		return rect if (control as NinePatchRect).texture != null else Rect2()
	if control is TextureProgressBar:
		var textured := control as TextureProgressBar
		return rect if textured.texture_under != null or textured.texture_progress != null or textured.texture_over != null else Rect2()
	if control is ProgressBar:
		var bar := control as ProgressBar
		var painted := _stylebox_drawn(bar.get_theme_stylebox("background"), rect, alpha)
		var span := bar.max_value - bar.min_value
		var ratio := clampf((bar.value - bar.min_value) / span, 0.0, 1.0) if span > 0.0 else 0.0
		if ratio > 0.0:
			var fill := _stylebox_drawn(bar.get_theme_stylebox("fill"), rect, alpha)
			if fill.has_area():
				painted = fill if not painted.has_area() else painted.merge(fill)
		return painted
	if control is PanelContainer or control is Panel:
		return _stylebox_drawn(control.get_theme_stylebox("panel"), rect, alpha)
	if control is Button:
		var painted := _stylebox_drawn(control.get_theme_stylebox("normal"), rect, alpha)
		return painted if painted.has_area() or (control as Button).text.is_empty() else rect
	if control is TextureButton:
		return rect if (control as TextureButton).texture_normal != null else Rect2()
	if _custom_draw(control):
		return rect
	return Rect2()


func other_hazard_cover(arena: Node, world: Vector3, own: Node) -> bool:
	# A ground sample under ANOTHER disc hazard's drawn footprint (its reach +
	# 0.8 m for uprights) shows a blend of two ground layers: hidden, not judged.
	for hazard: Node in arena.hazards.get_children():
		if hazard == own or hazard.is_queued_for_deletion() or hazard.get("shape") != null:
			continue
		var definition: HazardDefinition = hazard.get("definition")
		var at: Vector3 = (hazard as Node3D).global_position
		if Vector2(world.x - at.x, world.z - at.z).length() <= definition.radius + definition.contact_margin + 0.8:
			return true
	return false


# ----------------------------------------------- hidden-node frame pairs --

func hidden_pair(nodes: Array[Node3D]) -> Array:
	# [reference with ONLY these nodes hidden, re-capture after restoring]; the
	# tree stays paused (models, clocks, actors and every other FX frozen).
	var before: Array[bool] = []
	for node in nodes:
		before.append(node.visible)
		node.visible = false
	_refresh_all()
	await frames(3)
	await RenderingServer.frame_post_draw
	var reference := root.get_texture().get_image()
	for index in range(nodes.size()):
		nodes[index].visible = before[index]
	_refresh_all()
	await frames(3)
	await RenderingServer.frame_post_draw
	var again := root.get_texture().get_image()
	var restored := true
	for index in range(nodes.size()):
		restored = restored and nodes[index].visible == before[index]
	return [reference, again, restored]


func _outside_changes(actual: Image, again: Image, reference: Image, placed: Transform3D, inside: Callable,
		camera: Camera3D) -> Array:
	# Every pixel of the plane node's screen rectangle (+2 px): a pixel CHANGED
	# by the hidden node must map (pixel centre -> ground ray) inside the bound,
	# allowing the 1.5 px footprint slack (probed at half-pixel offsets).
	var rect := Rect2()
	var first := true
	for corner: Vector3 in [Vector3(-0.5, 0.0, -0.5), Vector3(0.5, 0.0, -0.5), Vector3(-0.5, 0.0, 0.5), Vector3(0.5, 0.0, 0.5)]:
		var screen := logical_to_image() * camera.unproject_position(placed * corner)
		rect = Rect2(screen, Vector2.ZERO) if first else rect.expand(screen)
		first = false
	rect = rect.grow(2.0).intersection(Rect2(Vector2.ZERO, Vector2(actual.get_size())))
	var height := placed.origin.y
	var changed := 0
	var outside := 0
	var examples: Array[String] = []
	for py in range(floori(rect.position.y), ceili(rect.end.y)):
		for px in range(floori(rect.position.x), ceili(rect.end.x)):
			if channel_delta(actual.get_pixel(px, py), again.get_pixel(px, py)) > STABLE_TOLERANCE:
				continue
			if channel_delta(again.get_pixel(px, py), reference.get_pixel(px, py)) <= CHANGE_TOLERANCE:
				continue
			changed += 1
			var near := false
			for offset: Vector2 in [Vector2(0.5, 0.5), Vector2(-1.0, 0.5), Vector2(2.0, 0.5), Vector2(0.5, -1.0), Vector2(0.5, 2.0)]:
				var world := ground_hit(camera, Vector2(float(px), float(py)) + offset, height)
				if world.is_finite() and bool(inside.call(world)):
					near = true
					break
			if not near:
				outside += 1
				if examples.size() < 4:
					examples.append("px(%d,%d)" % [px, py])
	return [changed, outside, examples]


func lane_proof(arena: Node, boss: Node, label: String) -> void:
	if not rendering() or last_image == null:
		check(not rendering(), "%s: a rendered frame exists for the lane proof" % label)
		return
	var fx := fx_of(boss)
	var entry := fx.lane_state()
	var phase := int(entry.get("phase", -1))
	var camera: Camera3D = arena.camera
	var actual := last_image
	var expected := actual.get_size()
	var before_entry := entry.duplicate(true)
	var before_clock := fx.clock()
	var before_elapsed := float(current_scene.get("elapsed_time"))
	var subject_nodes: Array[Node3D] = [fx.lane_node()]
	var pair: Array = await hidden_pair(subject_nodes)
	var reference: Image = pair[0]
	var again: Image = pair[1]
	var restored := bool(pair[2]) and fx.lane_state() == before_entry and fx.clock() == before_clock \
		and float(current_scene.get("elapsed_time")) == before_elapsed
	var dims_ok := reference != null and again != null and reference.get_size() == expected and again.get_size() == expected
	if dims_ok:
		reference.save_png(out_file(label + "-slot-hidden.png"))
	manifest.append({"file": label + "-slot-hidden.png", "kind": "reference-slot-hidden", "subject": "lane",
		"actual_recapture_identical": dims_ok and again.get_data() == actual.get_data()})
	check(restored and dims_ok and phase != Art.PHASE_HIDDEN,
		"%s: slot-hidden reference and re-capture are real %dx%d frames; lane, uniforms, renderer clock and elapsed_time restored (phase %d)"
		% [label, expected.x, expected.y, phase])
	if not dims_ok or phase == Art.PHASE_HIDDEN:
		return
	var placed: Transform3D = entry["transform"]
	var half: Vector2 = entry["half_size"]
	var half_width := float(entry["half_width"])
	var length := float(entry["length"])
	var columns := Art.lane_columns(half_width)
	var layers := upright_layers()
	var ui := ui_rects()
	var ui_count := 0
	var tested := 0
	var matched := 0
	var hidden_count := 0
	var rows := ceili(length / Art.CELL_SIZE) + 1
	for row in range(rows):
		for col in range(columns):
			if not Art.covered_lane(Vector2i(col, row), half_width, length):
				continue
			var inner := true
			for offset: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				inner = inner and Art.covered_lane(Vector2i(col, row) + offset, half_width, length)
			var second := false
			for offset: Vector2i in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2)]:
				second = second or not Art.covered_lane(Vector2i(col, row) + offset, half_width, length)
			if not (inner and second) or (row * columns + col) % 3 != 0:
				continue
			var local_m := Vector2((float(col) + 0.5) * Art.CELL_SIZE - float(columns) * Art.CELL_SIZE * 0.5,
				length * 0.5 - (float(row) + 0.5) * Art.CELL_SIZE)
			var world := placed * Vector3(local_m.x / (2.0 * half.x), 0.0, local_m.y / (2.0 * half.y))
			if not on_screen(camera, world):
				continue
			var physical := logical_to_image() * camera.unproject_position(world)
			if ui_covers(ui, physical):
				ui_count += 1
				continue
			if occluded(arena, camera, world) or fx_cover(world, layers, null, -1) != 0 or other_hazard_cover(arena, world, null):
				hidden_count += 1
				continue
			var seen := image_px(actual, physical)
			if channel_delta(seen, image_px(again, physical)) > STABLE_TOLERANCE:
				continue
			tested += 1
			var changed := channel_delta(image_px(again, physical), image_px(reference, physical)) > CHANGE_TOLERANCE
			if changed and cool(seen):
				matched += 1
	var inverse := placed.affine_inverse()
	var drawn_along := float(ceili(length / Art.CELL_SIZE)) * Art.CELL_SIZE
	var drawn_across := float(columns) * Art.CELL_SIZE * 0.5
	var inside_bound := func(world: Vector3) -> bool:
		var local := inverse * world
		var local_m := Vector2(local.x * 2.0 * half.x, local.z * 2.0 * half.y)
		var along := length * 0.5 - local_m.y
		return absf(local_m.x) <= drawn_across and along >= 0.0 and along <= drawn_along
	var outside := _outside_changes(actual, again, reference, placed, inside_bound, camera)
	print("info: %s lane phase=%d tested=%d matched=%d hidden=%d ui=%d (rects %d) changed_window=%d outside_bound=%d %s"
		% [label, phase, tested, matched, hidden_count, ui_count, ui.size(), int(outside[0]), int(outside[1]), str(outside[2])])
	check(tested >= 8 and float(matched) >= 0.8 * float(tested) and int(outside[1]) == 0 and int(outside[0]) > 0,
		"%s: PIXEL PROOF lane phase %d: %d/%d rim cells changed by the lane into a cool mirror colour; %d changed pixels beyond the cover bound"
		% [label, phase, matched, tested, int(outside[1])])


func disc_proof(arena: Node, ground: MeshInstance3D, reach: float, own: Node, mode: int, label: String) -> void:
	# One exact disc (a reflection spot or a Weeping Pool): ONLY its ground node
	# hidden. Rim cells (second cell ring inside the CPU cover mirror) must be
	# changed into a cool colour (DISC_DANGER) or show no cool rim at all
	# (DISC_HARMLESS); nothing changes beyond reach + one cell diagonal.
	if not rendering() or last_image == null:
		check(not rendering(), "%s: a rendered frame exists for the disc proof" % label)
		return
	var camera: Camera3D = arena.camera
	var actual := last_image
	var expected := actual.get_size()
	var before_clock := fx_of(subject).clock() if is_instance_valid(subject) and fx_of(subject) != null else -1.0
	var before_elapsed := float(current_scene.get("elapsed_time"))
	var before_phase_time: Variant = own.get("phase_time") if own != null else null
	var subject_nodes: Array[Node3D] = [ground]
	var pair: Array = await hidden_pair(subject_nodes)
	var reference: Image = pair[0]
	var again: Image = pair[1]
	var after_clock := fx_of(subject).clock() if is_instance_valid(subject) and fx_of(subject) != null else -1.0
	var restored: bool = bool(pair[2]) and after_clock == before_clock and float(current_scene.get("elapsed_time")) == before_elapsed \
		and (own == null or own.get("phase_time") == before_phase_time)
	var dims_ok := reference != null and again != null and reference.get_size() == expected and again.get_size() == expected
	if dims_ok:
		reference.save_png(out_file(label + "-slot-hidden.png"))
	manifest.append({"file": label + "-slot-hidden.png", "kind": "reference-slot-hidden", "subject": String(ground.name),
		"actual_recapture_identical": dims_ok and again.get_data() == actual.get_data()})
	check(restored and dims_ok and ground.visible, "%s: slot-hidden reference / re-capture are real %dx%d frames; node, field and renderer clocks restored"
		% [label, expected.x, expected.y])
	if not dims_ok or not ground.visible:
		return
	var placed := ground.global_transform
	var center := placed.origin
	var span := ceili(reach / Art.CELL_SIZE) + 2
	var layers := upright_layers()
	var ui := ui_rects()
	var ui_count := 0
	var tested := 0
	var matched := 0
	var hidden_count := 0
	var cools := 0
	for cy in range(-span, span):
		for cx in range(-span, span):
			var at := Vector2i(cx, cy)
			if not Art.disc_cell_covered(at, reach) or (cx + cy * 3) % 3 != 0:
				continue
			var inner := true
			for offset: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				inner = inner and Art.disc_cell_covered(at + offset, reach)
			var second := false
			for offset: Vector2i in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2)]:
				second = second or not Art.disc_cell_covered(at + offset, reach)
			if not (inner and second):
				continue
			var world := center + Vector3((float(cx) + 0.5) * Art.CELL_SIZE, 0.0, (float(cy) + 0.5) * Art.CELL_SIZE)
			if not on_screen(camera, world):
				continue
			var physical := logical_to_image() * camera.unproject_position(world)
			if ui_covers(ui, physical):
				ui_count += 1
				continue
			if occluded(arena, camera, world) or fx_cover(world, layers, null, -1) != 0 or other_hazard_cover(arena, world, own):
				hidden_count += 1
				continue
			var seen := image_px(actual, physical)
			if channel_delta(seen, image_px(again, physical)) > STABLE_TOLERANCE:
				continue
			tested += 1
			var changed := channel_delta(image_px(again, physical), image_px(reference, physical)) > CHANGE_TOLERANCE
			if changed and cool(seen):
				cools += 1
			if mode == DISC_DANGER:
				matched += 1 if changed and cool(seen) else 0
			else:
				matched += 1 if not (changed and cool(seen)) else 0
	var limit := reach + Art.DISC_ALLOWANCE
	var inside_bound := func(world: Vector3) -> bool:
		return Vector2(world.x - center.x, world.z - center.z).length() <= limit
	var outside := _outside_changes(actual, again, reference, placed, inside_bound, camera)
	print("info: %s disc mode=%d reach=%.2f tested=%d matched=%d cool=%d hidden=%d ui=%d (rects %d) changed_window=%d outside_bound=%d %s"
		% [label, mode, reach, tested, matched, cools, hidden_count, ui_count, ui.size(), int(outside[0]), int(outside[1]), str(outside[2])])
	check(tested >= 8 and float(matched) >= 0.8 * float(tested) and int(outside[1]) == 0 and (mode == DISC_HARMLESS or int(outside[0]) > 0),
		"%s: PIXEL PROOF disc (%s): %d/%d rim cells as expected; %d changed pixels beyond reach + one cell diagonal"
		% [label, "cool danger rim" if mode == DISC_DANGER else "harmless, no cool rim", matched, tested, int(outside[1])])


func escape_proof(arena: Node, target: Vector3, away: Vector3, reach: float, label: String) -> void:
	# With EVERY Saint pool ground hidden, the free half beyond the snapshotted
	# target (reach + 0.3 .. + 3 m along `away`, +-2 m across) is unchanged.
	if not rendering() or last_image == null:
		check(not rendering(), "%s: a rendered frame exists for the escape proof" % label)
		return
	var grounds: Array[Node3D] = []
	for hazard in pools_of(arena):
		var view := pool_view(hazard)
		if view != null and view.ground_node().visible:
			grounds.append(view.ground_node())
	var pair: Array = await hidden_pair(grounds)
	var reference: Image = pair[0]
	var again: Image = pair[1]
	var camera: Camera3D = arena.camera
	var across := Vector3(-away.z, 0.0, away.x)
	var ui := ui_rects()
	var layers := upright_layers()
	var tested := 0
	var changed := 0
	for along_index in range(8):
		for side_index in range(5):
			var world := target + away * (reach + 0.3 + 0.38 * float(along_index)) + across * (-2.0 + float(side_index))
			if not on_screen(camera, world):
				continue
			var physical := logical_to_image() * camera.unproject_position(world)
			if ui_covers(ui, physical) or occluded(arena, camera, world) or fx_cover(world, layers, null, -1) != 0:
				continue
			if channel_delta(image_px(last_image, physical), image_px(again, physical)) > STABLE_TOLERANCE:
				continue
			tested += 1
			if channel_delta(image_px(again, physical), image_px(reference, physical)) > CHANGE_TOLERANCE:
				changed += 1
	print("info: %s escape side tested=%d changed=%d (grounds hidden %d)" % [label, tested, changed, grounds.size()])
	check(bool(pair[2]) and grounds.size() >= 1 and tested >= 8 and changed == 0,
		"%s: PIXEL PROOF the free escape half beyond the target is untouched by every Saint pool (%d samples)" % [label, tested])


# ------------------------------------------------------- upright proofs --

func atlas_entries() -> Dictionary:
	var result := {}
	for kind: int in [Art.Kind.PILGRIM, Art.Kind.AFTERIMAGE, Art.Kind.SKID, Art.Kind.SINK, Art.Kind.RISE, Art.Kind.SPLASH, Art.Kind.TEAR]:
		for variant in range(Art.variant_count(kind)):
			for frame_index in range(Art.frame_count(kind)):
				var entry := Art.cell(kind, variant, frame_index)
				if entry.size() == 3:
					result[(entry[0] as Rect2i).position] = [kind, variant, frame_index]
	return result


func upright_views() -> Array[MultiMeshInstance3D]:
	var result: Array[MultiMeshInstance3D] = []
	for node: Node in get_nodes_in_group(Fx.GROUP):
		result.append((node as Fx).view_node())
	for node: Node in get_nodes_in_group(PoolView.GROUP):
		result.append((node as PoolView).view_node())
	return result


func upright_layers() -> Array:
	var result: Array = []
	var atlas := Art.atlas_image()
	var atlas_size := Vector2(atlas.get_width(), atlas.get_height())
	var entries := atlas_entries()
	for view in upright_views():
		if view == null or not view.is_visible_in_tree():
			continue
		var multimesh := view.multimesh
		for index in range(multimesh.visible_instance_count):
			var data := multimesh.get_instance_custom_data(index)
			var origin := Vector2i(roundi(data.r * atlas_size.x), roundi(data.g * atlas_size.y))
			var region_size := Vector2i(roundi(data.b * atlas_size.x), roundi(data.a * atlas_size.y))
			if not entries.has(origin) or region_size.x <= 0 or region_size.y <= 0:
				continue
			result.append({"view": view, "index": index, "placed": view.global_transform * multimesh.get_instance_transform(index),
				"region": atlas.get_region(Rect2i(origin, region_size)), "size": region_size})
	return result


func fx_cover(world: Vector3, layers: Array, own_view: Node, own_index: int) -> int:
	var result := 0
	for layer: Dictionary in layers:
		if layer["view"] == own_view and int(layer["index"]) == own_index:
			continue
		var local: Vector3 = (layer["placed"] as Transform3D).affine_inverse() * world
		if absf(local.x) > 0.5 or absf(local.y) > 0.5:
			continue
		var region_size: Vector2i = layer["size"]
		var tx := clampi(floori((local.x + 0.5) * float(region_size.x)), 0, region_size.x - 1)
		var ty := clampi(floori((0.5 - local.y) * float(region_size.y)), 0, region_size.y - 1)
		if (layer["region"] as Image).get_pixel(tx, ty).a < 0.5:
			continue
		if local.z < -FX_TIE:
			return 1
		if local.z <= FX_TIE:
			result = 2
	return result


func _ray_hits_box(part: MeshInstance3D, world: Vector3, toward: Vector3) -> bool:
	var inverse := part.global_transform.affine_inverse()
	var origin := inverse * world
	var direction := inverse.basis * toward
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
	var sprite_scale := sprite.global_basis.get_scale()
	var half_size := texture.get_size() * sprite.pixel_size * 0.5 * Vector2(absf(sprite_scale.x), absf(sprite_scale.y))
	var center := sprite.global_position + (facing.x * sprite.offset.x + facing.y * sprite.offset.y) * sprite.pixel_size
	var relative := world - center
	return absf(relative.dot(facing.x)) <= half_size.x and absf(relative.dot(facing.y)) <= half_size.y \
		and relative.dot(facing.z) < 0.0


func occluded(arena: Node, camera: Camera3D, world: Vector3) -> bool:
	# DEPTH-AWARE: only a point really BEHIND a drawn body part (exact ray vs the
	# part's mesh box), the player's billboard or the drawn test wall is skipped.
	var toward := camera.global_basis.z.normalized()
	for enemy: Node in arena.enemies.get_children():
		if not is_instance_valid(enemy) or not (enemy is Node3D) or not (enemy as Node3D).is_visible_in_tree():
			continue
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


func upright_proof(arena: Node, view: MultiMeshInstance3D, want_kind: int, label: String) -> void:
	if not rendering() or last_image == null:
		check(not rendering(), "%s: a rendered frame exists for the upright proof" % label)
		return
	var camera: Camera3D = arena.camera
	var multimesh := view.multimesh
	var atlas := Art.atlas_image()
	var atlas_size := Vector2(atlas.get_width(), atlas.get_height())
	var entries := atlas_entries()
	var layers := upright_layers()
	var ui := ui_rects()
	var ui_count := 0
	var kinds := {}
	var sampled := 0
	var matched := 0
	var undecoded := 0
	var hidden_count := 0
	var covered := 0
	var tied := 0
	var want_sampled := 0
	var want_matched := 0
	for index in range(multimesh.visible_instance_count):
		var placed := view.global_transform * multimesh.get_instance_transform(index)
		var data := multimesh.get_instance_custom_data(index)
		var origin := Vector2i(roundi(data.r * atlas_size.x), roundi(data.g * atlas_size.y))
		var region_size := Vector2i(roundi(data.b * atlas_size.x), roundi(data.a * atlas_size.y))
		if not entries.has(origin):
			undecoded += 1
			continue
		var key: Array = entries[origin]
		kinds[int(key[0])] = int(kinds.get(int(key[0]), 0)) + 1
		var region := atlas.get_region(Rect2i(origin, region_size))
		for y in range(region_size.y):
			for x in range(region_size.x):
				var texel := region.get_pixel(x, y)
				if texel.a < 0.5:
					continue
				var world := placed * Vector3((float(x) + 0.5) / float(region_size.x) - 0.5, 0.5 - (float(y) + 0.5) / float(region_size.y), 0.0)
				if not on_screen(camera, world):
					continue
				if ui_covers(ui, logical_to_image() * camera.unproject_position(world)):
					ui_count += 1
					continue
				if occluded(arena, camera, world):
					hidden_count += 1
					continue
				var cover := fx_cover(world, layers, view, index)
				if cover == 1:
					covered += 1
					continue
				if cover == 2:
					tied += 1
					continue
				sampled += 1
				var seen := pixel_at(last_image, camera, world)
				var same := absf(seen.r - texel.r) <= COLOR_TOLERANCE and absf(seen.g - texel.g) <= COLOR_TOLERANCE \
					and absf(seen.b - texel.b) <= COLOR_TOLERANCE
				matched += 1 if same else 0
				if int(key[0]) == want_kind:
					want_sampled += 1
					want_matched += 1 if same else 0
	print("info: %s upright instances=%d undecoded=%d kinds=%s sampled=%d matched=%d occluded=%d ui=%d (rects %d) fx_covered=%d tied=%d want=%d %d/%d"
		% [label, multimesh.visible_instance_count, undecoded, str(kinds), sampled, matched, hidden_count, ui_count, ui.size(), covered,
		tied, want_kind, want_matched, want_sampled])
	check(undecoded == 0 and int(kinds.get(want_kind, 0)) >= 1 and sampled >= 6 and float(matched) >= 0.7 * float(sampled)
		and want_sampled >= 6 and float(want_matched) >= 0.7 * float(want_sampled),
		"%s: PIXEL PROOF read-back instances decode to the atlas (kind %d present) and %d/%d truly visible texels show their own colour (kind: %d/%d)"
		% [label, want_kind, matched, sampled, want_matched, want_sampled])


func view_kind_count(view: MultiMeshInstance3D, want_kind: int) -> int:
	# READ-BACK instances of `want_kind` drawn by ONE upright view.
	if view == null or not view.is_visible_in_tree():
		return 0
	var atlas := Art.atlas_image()
	var atlas_size := Vector2(atlas.get_width(), atlas.get_height())
	var entries := atlas_entries()
	var count := 0
	for index in range(view.multimesh.visible_instance_count):
		var data := view.multimesh.get_instance_custom_data(index)
		var origin := Vector2i(roundi(data.r * atlas_size.x), roundi(data.g * atlas_size.y))
		if entries.has(origin) and int((entries[origin] as Array)[0]) == want_kind:
			count += 1
	return count


# ------------------------------------------------------------ state asserts --

func lane_exact(boss: Node3D) -> bool:
	var entry := fx_of(boss).lane_state()
	var half_width: float = boss.call("get_lane_half_width")
	var length: float = boss.call("get_lane_length")
	var origin: Vector3 = boss.get("aim_origin")
	var direction: Vector3 = boss.get("aim_direction")
	var center := origin - direction * half_width + direction * (length * 0.5)
	var placed: Transform3D = entry["transform"]
	return bool(entry["visible"]) and is_equal_approx(float(entry["half_width"]), half_width) and is_equal_approx(float(entry["length"]), length) \
		and Vector2(placed.origin.x - center.x, placed.origin.z - center.z).length() < 0.001 \
		and (-placed.basis.z.normalized()).distance_to(direction) < 0.0005


func expect(boss: Node3D, wanted: int, lane_phase: int, label: String) -> bool:
	var ok := is_instance_valid(boss) and state_of(boss) == wanted and fx_of(boss) != null and fx_of(boss).lane_phase() == lane_phase
	check(ok, "%s: the Saint is in %s and its lane holds phase %d (got %s / %d)" % [label, STATE_NAMES[wanted], lane_phase,
		state_name(boss), fx_of(boss).lane_phase() if fx_of(boss) != null else -9])
	return ok


func spots_exact(boss: Node3D, reach: float) -> bool:
	# Every visible spot sits on a committed point with the real reach.
	var spot := fx_of(boss).spot_state()
	var points: Array = spot["points"]
	var committed: Array = boss.get("strike_points")
	if points.size() != committed.size() or points.is_empty() or not is_equal_approx(float(spot["reach"]), reach):
		return false
	for index in range(points.size()):
		var a: Vector3 = points[index]
		var b: Vector3 = committed[index]
		if Vector2(a.x - b.x, a.z - b.z).length() > 0.0001:
			return false
	return true


func visible_spot(arena: Node, fx: Fx) -> MeshInstance3D:
	# The first drawn spot whose centre is on screen (composition).
	for index in range(fx.reflection_anchors().size()):
		var anchor := fx.reflection_anchors()[index]
		if anchor.visible and on_screen(arena.camera, anchor.global_position):
			return fx.spot_nodes()[index]
	return null


# ------------------------------------------------------------------ lunge --

func _lunge(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(9101)
	var saint := await summon_subject(arena)
	var fx := fx_of(saint)
	check(saint != null and fx != null, "%s lunge: a real summoned Saint with its renderer" % tag)
	if saint == null or fx == null:
		return
	var chosen := Fixture.clear_bearing(arena, saint, LUNGE_BEARINGS)
	print("info: %s lunge composition bearing=%.1f deg corridor_clear=%s" % [tag, float(chosen[0]), str(chosen[1])])
	var started := await force(arena, saint, LUNGE, LUNGE_RANGE, float(chosen[0]))
	await step(4)
	var half_width: float = saint.call("get_lane_half_width")
	var early := started and int(saint.get("tell")) == T_REFLECTION and fx.lane_phase() == Art.PHASE_HIDDEN \
		and int(fx.spot_state()["phase"]) == Art.PHASE_REFLECTION and spots_exact(saint, half_width) and fx.pilgrims_drawn == 1 \
		and int(saint.call("get_reflection_count")) == 1
	check(early, "%s lunge: the harmless REFLECTION: one exact spot (lane half width) and one drawn pilgrim at the lane end; no lane yet" % tag)
	await capture("reflection-early-%s" % tag, size_value, "REFLECTION (harmless early tell): pilgrim rising from a mirror ripple over the exact dashed spot")
	var spot := visible_spot(arena, fx)
	if spot != null:
		await disc_proof(arena, spot, half_width, null, DISC_DANGER, "reflection-early-%s" % tag)
		upright_proof(arena, fx.view_node(), Art.Kind.PILGRIM, "reflection-early-%s" % tag)
	else:
		check(false, "%s lunge: the reflection spot is on screen" % tag)
	await until_tell(saint, T_STRIKE, 60)
	if expect(saint, S_WINDUP, Art.PHASE_WARNING, "lunge-strike-%s" % tag):
		check(lane_exact(saint) and int(fx.spot_state()["phase"]) == Art.PHASE_HANDOVER,
			"%s lunge: from the FIRST STRIKE tick the lane IS the committed rectangle; the early footprint stays" % tag)
		await capture("lunge-strike-%s" % tag, size_value, "STRIKE: exact committed lane with the real fill; the cracked reflection hands over")
		await lane_proof(arena, saint, "lunge-strike-%s" % tag)
	await until_state(saint, S_ATTACK, 90)
	if expect(saint, S_ATTACK, Art.PHASE_LIVE, "lunge-start-%s" % tag):
		await capture("lunge-start-%s" % tag, size_value, "first real ATTACK step: the full lane lit, reflections gone")
		await lane_proof(arena, saint, "lunge-start-%s" % tag)
	await step(30)
	if expect(saint, S_ATTACK, Art.PHASE_LIVE, "lunge-mid-%s" % tag):
		check(fx.live_count(Fx.Effect.AFTERIMAGE) >= 2, "%s lunge: cyan afterimages on the actually travelled path" % tag)
		await capture("lunge-mid-%s" % tag, size_value, "mid sprint: bounded pilgrim afterimages on the actual path")
		upright_proof(arena, fx.view_node(), Art.Kind.AFTERIMAGE, "lunge-mid-%s" % tag)
	await until_state(saint, S_RECOVERY, 90)
	await step(2)
	if expect(saint, S_RECOVERY, Art.PHASE_HIDDEN, "lunge-recovery-%s" % tag):
		check(fx.live_count(Fx.Effect.SKID) == 1, "%s lunge: one sand skid at the real RECOVERY" % tag)
		await capture("lunge-recovery-%s" % tag, size_value, "real RECOVERY: lane hidden, a subtle sand skid where the body stopped")
		upright_proof(arena, fx.view_node(), Art.Kind.SKID, "lunge-recovery-%s" % tag)
	check_clock("%s lunge" % tag)
	# Wall stop + recovery: a drawn fixture wall across the next lane.
	await until_state(saint, S_APPROACH, 300)
	var wall_choice := Fixture.clear_bearing(arena, saint, WALL_BEARINGS)
	var bearing := float(wall_choice[0])
	var direction := Vector3(cos(deg_to_rad(bearing)), 0.0, sin(deg_to_rad(bearing)))
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape_node := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.6, 2.0, 7.0)
	shape_node.shape = box
	wall.add_child(shape_node)
	var wall_mesh := MeshInstance3D.new()
	var wall_box := BoxMesh.new()
	wall_box.size = box.size
	wall_mesh.mesh = wall_box
	wall.add_child(wall_mesh)
	arena.add_child(wall)
	occluders.append(wall_mesh)
	var origin := saint.global_position
	wall.global_transform = Transform3D(Basis(Vector3.UP, atan2(-direction.z, direction.x)), origin + direction * 5.0 + Vector3.UP)
	started = await force(arena, saint, LUNGE, LUNGE_RANGE, bearing)
	await until_state(saint, S_RECOVERY, 200)
	await step(2)
	var reached := Vector2(saint.global_position.x - origin.x, saint.global_position.z - origin.z).length()
	check(started and state_of(saint) == S_RECOVERY and reached < 5.0 and fx.lane_phase() == Art.PHASE_HIDDEN
		and fx.live_count(Fx.Effect.SKID) == 1, "%s lunge: the wall stopped the sprint at %.2f m; lane hidden; one skid where it stopped" % [tag, reached])
	await capture("lunge-wallstop-%s" % tag, size_value, "RECOVERY after a wall stop (a drawn fixture wall)")
	upright_proof(arena, fx.view_node(), Art.Kind.SKID, "lunge-wallstop-%s" % tag)


# --------------------------------------------------------------- relocate --

func _relocate(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(9202)
	var saint := await summon_subject(arena)
	check(saint != null, "%s relocate: a real summoned Saint" % tag)
	if saint == null:
		return
	var definition := saint.get("boss") as BossDefinition
	# Staging (leash): before EVERY audited physics step the player is placed
	# relocate_distance + 8 m from the Saint's CURRENT position (bearing 225 deg),
	# so the Saint's catch-up walk never closes the gap; its own far_time /
	# relocate_seconds timer decides the BURROW (no state is set by the test).
	var leash_ticks := roundi(definition.relocate_seconds * float(Engine.physics_ticks_per_second))
	var leash_steps := 0
	var burrowed := false
	for index in range(leash_ticks + 240):
		if state_of(saint) == S_BURROW:
			burrowed = true
			break
		Fixture.place_player(arena, saint, definition.relocate_distance + 8.0, 225.0)
		await step(1)
		leash_steps += 1
	burrowed = burrowed or state_of(saint) == S_BURROW
	print("info: %s relocate leash: %d audited steps held the player beyond %.1f m until the real BURROW (relocate_seconds %.2f s = %d ticks) burrowed=%s"
		% [tag, leash_steps, definition.relocate_distance, definition.relocate_seconds, leash_ticks, str(burrowed)])
	# Staging: the player is moved back next to the real BURROW for the still
	# (the Saint's own burrow clock runs on; nothing is extended).
	Fixture.place_player(arena, saint, 5.0, 90.0)
	await step(6)
	var fx := fx_of(saint)
	check(burrowed and leash_steps >= leash_ticks and state_of(saint) == S_BURROW and fx.live_count(Fx.Effect.SINK) == 1
		and on_screen(arena.camera, saint.global_position),
		"%s relocate: the real BURROW (after %d >= %d leash steps) shows one sinking sand ring on screen" % [tag, leash_steps, leash_ticks])
	await capture("relocate-burrow-%s" % tag, size_value, "real BURROW: sand closing over a draining mirror pool (player staged back next to it)")
	upright_proof(arena, fx.view_node(), Art.Kind.SINK, "relocate-burrow-%s" % tag)
	var emerged := await until_state(saint, S_EMERGE, 600)
	# Staging: the director picks a NEW emerge point around the player, so the
	# camera/player are still near the OLD burrow point. Once the real EMERGE
	# has begun (nothing is set, reset or extended), the player is moved back
	# next to the Saint's actual new position, exactly as for the burrow still.
	var emerge_point := saint.global_position
	if emerged:
		Fixture.place_player(arena, saint, 5.0, 90.0)
	await step(6)
	var emerge_state := state_of(saint)
	var emerge_visible := on_screen(arena.camera, saint.global_position)
	print("info: %s relocate emerge: emerged=%s state=%d emerge_point=%s saint_now=%s rise=%d sink=%d on_screen=%s"
		% [tag, str(emerged), emerge_state, str(emerge_point), str(saint.global_position),
			fx.live_count(Fx.Effect.RISE), fx.live_count(Fx.Effect.SINK), str(emerge_visible)])
	check(emerged and emerge_state == S_EMERGE and fx.live_count(Fx.Effect.RISE) == 1 and fx.live_count(Fx.Effect.SINK) == 0
		and emerge_visible, "%s relocate: the director's emerge_at shows one rising ripple (player staged back next to the new point)" % tag)
	await capture("relocate-emerge-%s" % tag, size_value, "real EMERGE after the director's relocation warning: a cyan ripple opens the sand (player staged next to the new emerge point)")
	upright_proof(arena, fx.view_node(), Art.Kind.RISE, "relocate-emerge-%s" % tag)
	check_clock("%s relocate" % tag)


# ------------------------------------------------------------------ pools --

func _pools(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(9303)
	var saint := await summon_subject(arena)
	var fx := fx_of(saint)
	check(saint != null and fx != null, "%s pools: a real summoned Saint" % tag)
	if saint == null or fx == null:
		return
	var data := load(SAINT_POOL) as HazardDefinition
	var reach := data.radius + data.contact_margin
	var started := await force(arena, saint, POOLS, POOL_RANGE, POOL_BEARING)
	await step(5)
	var committed: Array = saint.get("strike_points")
	var target: Vector3 = committed[0] if not committed.is_empty() else Vector3.ZERO
	var away := Vector3(cos(deg_to_rad(POOL_BEARING)), 0.0, sin(deg_to_rad(POOL_BEARING)))
	check(started and int(saint.get("tell")) == T_REFLECTION and spots_exact(saint, reach) and fx.pilgrims_drawn == committed.size()
		and pools_of(arena).is_empty(), "%s pools: REFLECTION: one exact spot (reach %.2f m) and one pilgrim per committed point; no pool yet" % [tag, reach])
	await capture("pools-reflection-%s" % tag, size_value, "REFLECTION: pilgrims and exact full-reach spots at the committed points")
	var spot := visible_spot(arena, fx)
	if spot != null:
		await disc_proof(arena, spot, reach, null, DISC_DANGER, "pools-reflection-%s" % tag)
		upright_proof(arena, fx.view_node(), Art.Kind.PILGRIM, "pools-reflection-%s" % tag)
	else:
		check(false, "%s pools: a reflection spot is on screen" % tag)
	await until_tell(saint, T_STRIKE, 60)
	await step(3)
	var pools := pools_of(arena)
	var warning_ok := started and pools.size() == committed.size() and not pools.is_empty()
	for hazard in pools:
		warning_ok = warning_ok and int(hazard.get("phase")) == H_WARNING and pool_view(hazard).ground_phase == Art.PHASE_WARNING
	check(warning_ok, "%s pools: one real pool per committed point, all WARNING in the field and drawn as warnings" % tag)
	await capture("pools-warning-%s" % tag, size_value, "STRIKE: the exact pool discs warn (outline, cyan rim, growing plate); the escape half is free")
	var tested_pool: Node3D = _pool_on_screen(arena, H_WARNING)
	if tested_pool != null:
		await disc_proof(arena, pool_view(tested_pool).ground_node(), reach, tested_pool, DISC_DANGER, "pools-warning-%s" % tag)
	else:
		check(false, "%s pools: a warning pool is on screen" % tag)
	await escape_proof(arena, target, away, reach, "pools-warning-%s" % tag)
	var activated := await step_until(func() -> bool: return _pool_on_screen(arena, H_ACTIVE) != null, 120)
	await step(2)
	# The subject pool is chosen GEOMETRICALLY before any pixel proof (see
	# _outer_active_pool): an ACTIVE outer pool clear of the player, the Saint
	# body and the HUD. Every phase / ground / upright check binds to it.
	var subject_info := _outer_active_pool(arena, saint, reach, tag)
	var active_pool: Node3D = subject_info.get("pool") as Node3D
	var active_view: PoolView = pool_view(active_pool) if active_pool != null else null
	check(activated and active_pool != null and int(active_pool.get("phase")) == H_ACTIVE and active_view.ground_phase == Art.PHASE_LIVE
		and active_view.drawn_instances > 0 and view_kind_count(active_view.view_node(), Art.Kind.SPLASH) >= 1,
		"%s pools: the chosen outer pool (%s) is ACTIVE on its own field clock, drawn live with splashes / teardrops" % [tag, str(subject_info.get("summary", {}))])
	if active_pool != null:
		await capture("pools-active-%s" % tag, size_value, "ACTIVE: bright water, white rim, upright splashes and pointed teardrops (subject: the geometrically chosen outer pool)",
			{"subject_pool": subject_info.get("summary", {})})
		await disc_proof(arena, active_view.ground_node(), reach, active_pool, DISC_DANGER, "pools-active-%s" % tag)
		upright_proof(arena, active_view.view_node(), Art.Kind.SPLASH, "pools-active-%s" % tag)
	var fading := await step_until(func() -> bool: return _pool_on_screen(arena, H_FADING) != null, 90)
	await step(1)
	var faded := _pool_on_screen(arena, H_FADING)
	check(fading and faded != null and not bool(faded.get("evicted")) and pool_view(faded).ground_phase == Art.PHASE_FADING
		and not pool_view(faded).danger_visible(), "%s pools: a pool FADES naturally into harmless damp sand" % tag)
	if faded != null:
		await capture("pools-fade-%s" % tag, size_value, "natural FADE: harmless damp sand, the splash settles; no rim, no outline")
		await disc_proof(arena, pool_view(faded).ground_node(), reach, faded, DISC_HARMLESS, "pools-fade-%s" % tag)
	# Eviction: five pools requested around the player; the cap of 4 evicts.
	await step_until(func() -> bool: return pools_of(arena).is_empty(), 60)
	var hero: Node3D = arena.player
	var field: Node3D = arena.hazards
	for index in range(5):
		var angle := TAU * float(index) / 5.0 + 0.4
		field.request_hazard(data, hero.global_position + Vector3(cos(angle), 0.0, sin(angle)) * 5.2)
	field.flush_now()
	var evicted: Node3D = null
	for hazard in pools_of(arena):
		if bool(hazard.get("evicted")):
			evicted = hazard
	check(evicted != null and pool_view(evicted).hidden_by_eviction and not pool_view(evicted).ground_node().visible
		and pool_view(evicted).drawn_instances == 0, "%s pools: the 4-pool cap evicts the oldest; its view hides at once" % tag)
	await capture("pools-evict-%s" % tag, size_value, "eviction: four warning pools; the evicted one draws nothing")
	if evicted != null and rendering() and last_image != null:
		var subject_nodes: Array[Node3D] = [evicted]
		var pair: Array = await hidden_pair(subject_nodes)
		var again: Image = pair[1]
		var reference: Image = pair[0]
		var changed := 0
		var placed := pool_view(evicted).ground_node().global_transform
		var outside := _outside_changes(last_image, again, reference, placed, func(_world: Vector3) -> bool: return false, arena.camera)
		changed = int(outside[0])
		check(bool(pair[2]) and changed == 0, "%s pools: PIXEL PROOF hiding the evicted hazard changes no pixel (%d)" % [tag, changed])
	check_clock("%s pools" % tag)


func _pool_on_screen(arena: Node, phase: int) -> Node3D:
	for hazard in pools_of(arena):
		if int(hazard.get("phase")) == phase and not bool(hazard.get("evicted")) and on_screen(arena.camera, hazard.global_position):
			return hazard
	return null


func _outer_active_pool(arena: Node, saint: Node3D, reach: float, tag: String) -> Dictionary:
	# Deterministic GEOMETRIC choice of the pools-active subject, made BEFORE any
	# pixel proof (never from a proof result). Eligible: a real ACTIVE,
	# non-evicted pool drawn LIVE with >= 1 read-back splash, whose centre and 8
	# rim points (reach) are on screen and outside every painted HUD rectangle,
	# and whose centre lies farther than reach from the player and the Saint
	# body (nobody stands in it). Preferred: a pool NEARER the camera than both
	# actors (their billboard / body cannot cover its uprights), then the
	# largest clearance from them; ties keep the field order.
	_refresh_all()
	var camera: Camera3D = arena.camera
	var hero: Node3D = arena.player
	var forward := -camera.global_basis.z.normalized()
	var eye := camera.global_position
	var hero_depth := (hero.global_position - eye).dot(forward)
	var body_depth := (saint.global_position - eye).dot(forward) if is_instance_valid(saint) else hero_depth
	var ui := ui_rects()
	var best: Node3D = null
	var best_score := -INF
	var best_summary := {}
	var listed: Array[String] = []
	var pools := pools_of(arena)
	for index in range(pools.size()):
		var hazard := pools[index]
		var view := pool_view(hazard)
		var at := hazard.global_position
		var clearance := Vector2(at.x - hero.global_position.x, at.z - hero.global_position.z).length()
		if is_instance_valid(saint):
			clearance = minf(clearance, Vector2(at.x - saint.global_position.x, at.z - saint.global_position.z).length())
		var depth := (at - eye).dot(forward)
		var in_front := depth < hero_depth and depth < body_depth
		var splashes := view_kind_count(view.view_node(), Art.Kind.SPLASH) if view != null else 0
		var framed := on_screen(camera, at) and not ui_covers(ui, logical_to_image() * camera.unproject_position(at))
		for sample in range(8):
			var angle := TAU * float(sample) / 8.0
			var rim := at + Vector3(cos(angle), 0.0, sin(angle)) * reach
			framed = framed and on_screen(camera, rim) and not ui_covers(ui, logical_to_image() * camera.unproject_position(rim))
		var field_phase := int(hazard.get("phase"))
		var eligible := view != null and field_phase == H_ACTIVE and not bool(hazard.get("evicted")) \
			and view.ground_phase == Art.PHASE_LIVE and view.drawn_instances > 0 and splashes >= 1 and framed and clearance > reach
		var score := (1000.0 if in_front else 0.0) + clearance
		var summary := {"index": index, "position": str(at), "field_phase": field_phase,
			"ground_phase": view.ground_phase if view != null else -1, "drawn": view.drawn_instances if view != null else 0,
			"splashes": splashes, "clearance_m": snappedf(clearance, 0.01), "in_front": in_front, "framed": framed, "eligible": eligible}
		listed.append(str(summary))
		if eligible and score > best_score:
			best_score = score
			best = hazard
			best_summary = summary
	print("info: pools-active-%s subject selection (geometric, before any proof) chosen=%s of %d pools %s"
		% [tag, str(best_summary.get("index", -1)), pools.size(), str(listed)])
	return {"pool": best, "summary": best_summary}


# --------------------------------------------------------------- combined --

func _combined(size_value: Vector2i, tag: String) -> void:
	# A real volley: active poison and active lava requested so their ACTIVE
	# phases cover the pools' ACTIVE window (staged ticks from the real data
	# durations), Cure + Shard beside the player on the free side.
	var arena: Node = await new_arena(9404)
	var saint := await summon_subject(arena)
	if saint == null:
		check(false, "%s combined: a real summoned Saint" % tag)
		return
	var camera: Camera3D = arena.camera
	var hero: Node3D = arena.player
	var data := load(SAINT_POOL) as HazardDefinition
	var reach := data.radius + data.contact_margin
	var puddle := (load(BLOATED) as EnemyDefinition).death_hazard
	var pulse := load(PULSE) as HazardDefinition
	var rate := float(Engine.physics_ticks_per_second)
	var started := await force(arena, saint, POOLS, POOL_RANGE, POOL_BEARING)
	# The whole timeline is staged from the REAL REFLECTION entry (= WINDUP
	# entry, the Saint's own state_time 0): STRIKE follows after the pattern's
	# authored reflection_seconds and requests the pools, which turn ACTIVE
	# warning_seconds later. Aim at the pools' mid-ACTIVE, measured from that
	# entry, and request poison / lava so their real ACTIVE phases cover it
	# (lava must be requested BEFORE the strike: its warning is longer).
	var pattern := saint.get("active_pattern") as BossAttackPattern
	var reflection_s := pattern.reflection_seconds if started and pattern != null else 0.0
	var entry_tick := roundi(float(saint.get("state_time")) * rate) if started else 0
	var committed: Array = saint.get("strike_points")
	var target: Vector3 = committed[0] if not committed.is_empty() else hero.global_position
	var away := Vector3(cos(deg_to_rad(POOL_BEARING)), 0.0, sin(deg_to_rad(POOL_BEARING)))
	var across := Vector3(-away.z, 0.0, away.x)
	var aim := reflection_s + data.warning_seconds + 0.5 * data.active_seconds
	var poison_tick := roundi((aim - puddle.warning_seconds - 0.5 * minf(puddle.active_seconds, 1.0)) * rate)
	var lava_tick := roundi((aim - pulse.warning_seconds - 0.5 * pulse.active_seconds) * rate)
	var target_tick := roundi(aim * rate)
	var schedulable := started and entry_tick <= mini(poison_tick, lava_tick) and mini(poison_tick, lava_tick) >= 0
	var accepted := 0
	var requested_poison_at := -1
	var requested_lava_at := -1
	var strike_tick := -1
	var tick := entry_tick
	while schedulable and tick <= target_tick:
		if strike_tick < 0 and state_of(saint) == S_WINDUP and int(saint.get("tell")) == T_STRIKE:
			strike_tick = tick
		# Poison / lava >= 5.8 m from every pool centre (no overlap with the
		# ring), on screen at both sizes, off the free half's sample band.
		if tick == poison_tick:
			requested_poison_at = tick
			accepted += 1 if arena.hazards.request_hazard(puddle, target + away * 5.5 + across * 5.0) else 0
			accepted += 1 if arena.hazards.request_hazard(puddle, target - away * 7.5 + across * 4.0) else 0
			arena.hazards.flush_now()
		if tick == lava_tick:
			requested_lava_at = tick
			accepted += 1 if arena.hazards.request_hazard(pulse, target - away * 6.0 - across * 5.0) else 0
			arena.hazards.flush_now()
		if tick == target_tick:
			break
		await step(1)
		tick += 1
	var cure: Node3D = arena.cures.spawn_cure(target + away * 3.2 + across * 1.6, false)
	var shard_id: int = arena.shards.drop(target + away * 3.2 - across * 1.6, 6)
	var active_pools := 0
	var active_poison := 0
	var active_lava := 0
	var live_saint := 0
	for hazard: Node in arena.hazards.get_children():
		if hazard.is_queued_for_deletion():
			continue
		var hazard_id := (hazard.get("definition") as HazardDefinition).id
		if hazard_id == POOL_ID:
			live_saint += 1 if bool(hazard.call("is_live")) else 0
			active_pools += 1 if bool(hazard.call("can_infect")) else 0
		elif hazard_id == puddle.id and bool(hazard.call("can_infect")):
			active_poison += 1
		elif hazard_id == pulse.id and bool(hazard.call("can_infect")):
			active_lava += 1
	var shard: Dictionary = arena.shards.model.get_record(shard_id)
	print("info: %s combined (ticks from the real REFLECTION entry, reflection %.2f s) entry_tick=%d strike_tick=%d poison_tick=%d (requested %d) lava_tick=%d (requested %d) target_tick=%d (reached %d) accepted=%d pools_active=%d pools_live=%d poison_active=%d lava_active=%d nodes=%d state=%s tell=%d"
		% [tag, reflection_s, entry_tick, strike_tick, poison_tick, requested_poison_at, lava_tick, requested_lava_at, target_tick, tick, accepted,
		active_pools, live_saint, active_poison, active_lava, arena.hazards.get_child_count(), state_name(saint), int(saint.get("tell"))])
	check(started and schedulable and requested_lava_at == lava_tick and requested_poison_at == poison_tick and tick == target_tick
		and strike_tick > requested_lava_at and accepted == 3 and active_pools >= 1 and live_saint <= data.max_concurrent and active_poison == 2 and active_lava == 1
		and arena.hazards.get_child_count() <= 12 and cure != null and on_screen(camera, hero.global_position)
		and on_screen(camera, cure.global_position) and not shard.is_empty(),
		"%s combined: Saint pools ACTIVE beside active poison and lava within the real caps; player / Cure / Shard present" % tag)
	await capture("combined-pools-poison-lava-%s" % tag, size_value, "real Weeping Pools ACTIVE beside active poison and lava (staged ticks), player, Cure, Shard; free escape half")
	var tested_pool := _pool_on_screen(arena, H_ACTIVE)
	if tested_pool != null:
		await disc_proof(arena, pool_view(tested_pool).ground_node(), reach, tested_pool, DISC_DANGER, "combined-pools-poison-lava-%s" % tag)
	else:
		check(false, "%s combined: an active Saint pool is on screen" % tag)
	await escape_proof(arena, target, away, reach, "combined-pools-poison-lava-%s" % tag)
	check_clock("%s combined" % tag)


# --------------------------------------------------------------- sequence --

func _sequence(size_value: Vector2i) -> void:
	var arena: Node = await new_arena(9505)
	var saint := await summon_subject(arena)
	if saint == null:
		check(false, "sequence: a real summoned Saint")
		return
	var captures_before := captures
	var chosen := Fixture.clear_bearing(arena, saint, LUNGE_BEARINGS)
	var started := await force(arena, saint, LUNGE, LUNGE_RANGE, float(chosen[0]))
	var lane_phases := {}
	var tells := {}
	var gaps_ok := true
	var previous := {}
	for index in range(LUNGE_FRAMES):
		var now := clocks()
		if not previous.is_empty() and not now.is_empty():
			var want := float(SEQUENCE_STEPS) / float(Engine.physics_ticks_per_second)
			gaps_ok = gaps_ok and absf(float(now["physics_s"]) - float(previous["physics_s"]) - want) <= CLOCK_TOLERANCE \
				and absf(float(now["process_s"]) - float(previous["process_s"]) - want) <= CLOCK_TOLERANCE
		previous = now
		lane_phases[fx_of(saint).lane_phase()] = true
		tells[int(saint.get("tell"))] = true
		await capture("seq-lunge-%03d" % index, size_value, "every 5 physics steps (12 fps, measured): REFLECTION -> STRIKE -> ATTACK -> RECOVERY",
			{"state": state_name(saint), "tell": int(saint.get("tell"))})
		await step(SEQUENCE_STEPS)
	check(started and tells.has(T_REFLECTION) and tells.has(T_STRIKE) and lane_phases.has(Art.PHASE_WARNING) and lane_phases.has(Art.PHASE_LIVE),
		"sequence: REFLECTION -> STRIKE seen, the lane went WARNING -> LIVE (%s)" % str(lane_phases.keys()))
	await until_state(saint, S_APPROACH, 300)
	started = await force(arena, saint, POOLS, POOL_RANGE, POOL_BEARING)
	var phases := {}
	previous = {}
	for index in range(POOL_FRAMES):
		var now := clocks()
		if not previous.is_empty() and not now.is_empty():
			var want := float(SEQUENCE_STEPS) / float(Engine.physics_ticks_per_second)
			gaps_ok = gaps_ok and absf(float(now["physics_s"]) - float(previous["physics_s"]) - want) <= CLOCK_TOLERANCE \
				and absf(float(now["process_s"]) - float(previous["process_s"]) - want) <= CLOCK_TOLERANCE
		previous = now
		for hazard in pools_of(arena):
			phases[pool_view(hazard).ground_phase] = true
		await capture("seq-pools-%03d" % index, size_value, "every 5 physics steps: REFLECTION -> pools WARNING -> ACTIVE -> FADING",
			{"state": state_name(saint)})
		await step(SEQUENCE_STEPS)
	check(started and phases.has(Art.PHASE_WARNING) and phases.has(Art.PHASE_LIVE) and phases.has(Art.PHASE_FADING),
		"sequence: the pool views went WARNING -> LIVE -> FADING (%s)" % str(phases.keys()))
	check(gaps_ok and (not rendering() or captures - captures_before == LUNGE_FRAMES + POOL_FRAMES),
		"sequence: consecutive frames are exactly %d steps apart on both clocks; all %d frames written (%d)"
		% [SEQUENCE_STEPS, LUNGE_FRAMES + POOL_FRAMES, captures - captures_before])
	check_clock("sequence")


# ------------------------------------------------------------- far origin --

func _far_origin(size_value: Vector2i) -> void:
	for file_name: String in FAR_TARGETS:
		var target_point: Vector3 = FAR_TARGETS[file_name]
		var arena: Node = await new_arena(9606)
		var saint := await summon_subject(arena)
		if saint == null:
			check(false, "%s: a real summoned Saint" % file_name)
			continue
		# The Saint follows by its REAL leash relocation (burrow, director
		# warning near the player, emerge_at); debug placement of the player only.
		var hero: Node3D = arena.player
		hero.global_position = Vector3(target_point.x, hero.global_position.y, target_point.z)
		hero.set("velocity", Vector3.ZERO)
		var near_target := func() -> bool: return state_of(saint) == S_EMERGE and Vector2(saint.global_position.x - target_point.x, saint.global_position.z - target_point.z).length() < 60.0
		var emerged := await step_until(near_target, 900)
		var started := false
		if emerged:
			started = await force(arena, saint, POOLS, POOL_RANGE, POOL_BEARING)
		var feet := saint.global_position
		check(started and (absf(feet.x) > OLD_CULL_EXTENT or absf(feet.z) > OLD_CULL_EXTENT),
			"%s: the Saint really relocated beside the far player (%s) and committed a volley there" % [file_name, str(feet)])
		await step(4)
		var reflections_drawn := fx_of(saint).pilgrims_drawn
		var reflection_view := fx_of(saint).view_node()
		var spot_corners := _corners_inside([reflection_view])
		await until_tell(saint, T_STRIKE, 60)
		await step_until(func() -> bool: return _pool_on_screen(arena, H_ACTIVE) != null, 120)
		await step(2)
		_refresh_all()
		var views: Array[MultiMeshInstance3D] = []
		for hazard in pools_of(arena):
			views.append(pool_view(hazard).view_node())
		var pool_corners := _corners_inside(views)
		check(rendering() and reflections_drawn >= 1 and int(spot_corners[0]) >= 4 and int(spot_corners[1]) == 0
			and int(pool_corners[0]) >= 4 and int(pool_corners[1]) == 0,
			"%s: every READ-BACK quad corner (pilgrims %d, pool uprights %d) lies inside its view's local custom_aabb (%d / %d outside)"
			% [file_name, int(spot_corners[0]), int(pool_corners[0]), int(spot_corners[1]), int(pool_corners[1])])
		var data := load(SAINT_POOL) as HazardDefinition
		var reach := data.radius + data.contact_margin
		var enclosed := not pools_of(arena).is_empty()
		for hazard in pools_of(arena):
			var ground := pool_view(hazard).ground_node()
			var node_box := ground.global_transform * ground.get_aabb()
			for sample in range(16):
				var angle := TAU * float(sample) / 16.0
				var edge := hazard.global_position + Vector3(cos(angle), 0.0, sin(angle)) * reach
				enclosed = enclosed and node_box.grow(0.001).has_point(Vector3(edge.x, node_box.get_center().y, edge.z))
		check(enclosed, "%s: every pool ground node's bounds enclose its exact danger disc far from the origin" % file_name)
		await capture(file_name, size_value, "debug placement of the player beyond +-2048 m; the Saint followed by a real relocation; a real volley ACTIVE",
			{"saint": str(feet)})
		var active_pool := _pool_on_screen(arena, H_ACTIVE)
		if active_pool != null:
			await disc_proof(arena, pool_view(active_pool).ground_node(), reach, active_pool, DISC_DANGER, file_name)
		else:
			check(false, "%s: an active pool is on screen for the far-origin proof" % file_name)
	check_clock("farorigin")


func _corners_inside(views: Array[MultiMeshInstance3D]) -> Array:
	# [READ-BACK corners checked, corners outside the view's local custom_aabb].
	var quad := Art.upright_quad().get_aabb()
	var corners := 0
	var outside := 0
	for view in views:
		if view == null:
			continue
		var box: AABB = view.custom_aabb
		for index in range(view.multimesh.visible_instance_count):
			var instance := view.multimesh.get_instance_transform(index)
			for corner: Vector3 in [quad.position, quad.position + Vector3(quad.size.x, 0.0, 0.0),
					quad.position + Vector3(0.0, quad.size.y, 0.0), quad.position + Vector3(quad.size.x, quad.size.y, 0.0)]:
				corners += 1
				if not box.has_point(instance * corner):
					outside += 1
	return [corners, outside]


# ------------------------------------------------------------------- load --

func _load_case() -> void:
	await set_window(Vector2i(1280, 720))
	var arena: Node = await new_arena(9707)
	var saint := await summon_subject(arena)
	if saint == null:
		check(false, "load: a real summoned Saint")
		return
	var hero: Node3D = arena.player
	var pulse := load(PULSE) as HazardDefinition
	var puddle := (load(BLOATED) as EnemyDefinition).death_hazard
	var data := load(SAINT_POOL) as HazardDefinition
	var staged := {"lunge_frames": 0, "pools_frames": 0, "lunge_attack_at_s": -1.0, "pools_attack_at_s": -1.0}
	paused = false
	var frame_usec := PackedInt64Array()
	var peaks := {"draw_calls": 0, "saint_drawn": 0, "afterimages": 0, "pool_drawn": 0, "hazards": 0, "live_saint_pools": 0,
		"live_poison": 0}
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
		if is_instance_valid(saint) and state_of(saint) == S_APPROACH:
			# STAGED DECISIONS (see the header): only the player's range and the
			# preferred pattern; every other gate stays real.
			var done: Dictionary = saint.get("attacks_by_id")
			if int(done.get(LUNGE, 0)) == 0:
				staged["lunge_frames"] = int(staged["lunge_frames"]) + 1
				Fixture.prepare(arena, saint, LUNGE, LUNGE_RANGE, 203.7)
			elif int(done.get(POOLS, 0)) == 0:
				staged["pools_frames"] = int(staged["pools_frames"]) + 1
				Fixture.prepare(arena, saint, POOLS, POOL_RANGE, POOL_BEARING)
		if is_instance_valid(saint):
			var so_far: Dictionary = saint.get("attacks_by_id")
			if float(staged["lunge_attack_at_s"]) < 0.0 and int(so_far.get(LUNGE, 0)) > 0:
				staged["lunge_attack_at_s"] = snappedf(elapsed, 0.01)
			if float(staged["pools_attack_at_s"]) < 0.0 and int(so_far.get(POOLS, 0)) > 0:
				staged["pools_attack_at_s"] = snappedf(elapsed, 0.01)
		if elapsed >= next_hazard:
			next_hazard += 2.5
			var center := hero.global_position + Vector3(-7.0, 0.0, 6.0)
			for index in range(3):
				var angle := TAU * float(index) / 3.0 + elapsed
				arena.hazards.request_hazard(pulse, center + Vector3(cos(angle), 0.0, sin(angle)) * 3.0)
			for index in range(2):
				arena.hazards.request_hazard(puddle, hero.global_position + Vector3(6.0 + 2.0 * float(index), 0.0, -4.0 + elapsed * 0.1))
		var pool_drawn := 0
		for node: Node in get_nodes_in_group(PoolView.GROUP):
			pool_drawn += (node as PoolView).drawn_instances
		var live_saint := 0
		var live_poison := 0
		for hazard: Node in arena.hazards.get_children():
			if hazard.is_queued_for_deletion() or not bool(hazard.call("is_live")):
				continue
			var hazard_id := (hazard.get("definition") as HazardDefinition).id
			live_saint += 1 if hazard_id == POOL_ID else 0
			live_poison += 1 if hazard_id == puddle.id else 0
		var fx := fx_of(saint)
		peaks["draw_calls"] = maxi(int(peaks["draw_calls"]), int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)))
		peaks["saint_drawn"] = maxi(int(peaks["saint_drawn"]), fx.drawn_instances if fx != null else 0)
		peaks["afterimages"] = maxi(int(peaks["afterimages"]), fx.live_count(Fx.Effect.AFTERIMAGE) if fx != null else 0)
		peaks["pool_drawn"] = maxi(int(peaks["pool_drawn"]), pool_drawn)
		peaks["hazards"] = maxi(int(peaks["hazards"]), arena.hazards.get_child_count())
		peaks["live_saint_pools"] = maxi(int(peaks["live_saint_pools"]), live_saint)
		peaks["live_poison"] = maxi(int(peaks["live_poison"]), live_poison)
	paused = true
	var sorted := frame_usec.duplicate()
	sorted.sort()
	var count := sorted.size()
	var saint_fx := fx_of(saint)
	var dropped := 0
	if saint_fx != null:
		for effect: Variant in saint_fx.overflowed:
			dropped += int(saint_fx.overflowed[effect])
	var attacks: Dictionary = saint.get("attacks_by_id") if is_instance_valid(saint) else {}
	var p50 := float(sorted[count >> 1]) / 1000.0 if count > 0 else 0.0
	var p95 := float(sorted[mini(count - 1, int(count * 0.95))]) / 1000.0 if count > 0 else 0.0
	var p99 := float(sorted[mini(count - 1, int(count * 0.99))]) / 1000.0 if count > 0 else 0.0
	print("info: load %.1f s frames=%d p50=%.2f ms p95=%.2f ms p99=%.2f ms peaks=%s attacks=%s dropped_decoration=%d renderer=%s adapter=%s cpu=%s (MACHINE-DEPENDENT INFORMATION, not an FPS promise)"
		% [elapsed, count, p50, p95, p99, str(peaks), str(attacks), dropped, RenderingServer.get_current_rendering_method(),
		RenderingServer.get_video_adapter_name(), OS.get_processor_name()])
	print("info: load staging (fixture) lunge preferred at %.1f m on %d APPROACH frames, pools at %.1f m on %d APPROACH frames; first lunge ATTACK at %.2f s, first volley ATTACK at %.2f s (wall clock, information)"
		% [LUNGE_RANGE, int(staged["lunge_frames"]), POOL_RANGE, int(staged["pools_frames"]), float(staged["lunge_attack_at_s"]),
		float(staged["pools_attack_at_s"])])
	manifest.append({"load": {"seconds": elapsed, "frames": count, "p50_ms": p50, "p95_ms": p95, "p99_ms": p99, "peaks": peaks,
		"attacks": attacks, "staging": staged, "dropped_decoration": dropped, "renderer": RenderingServer.get_current_rendering_method(),
		"machine": {"adapter": RenderingServer.get_video_adapter_name(), "vendor": RenderingServer.get_video_adapter_vendor(),
			"cpu": OS.get_processor_name(), "threads": OS.get_processor_count()},
		"caps": {"hazard_nodes": 12, "saint_pools": data.max_concurrent, "poison": 6, "saint_upright": Fx.MAX_UPRIGHT,
			"pool_upright_per_pool": PoolView.MAX_UPRIGHT},
		"note": "machine-dependent information, not an FPS promise"}})
	check(count > 10 and attacks.size() >= 1, "the load case ran (%d frames) with real Saint attacks %s" % [count, str(attacks)])
	check(int(attacks.get(LUNGE, 0)) >= 1 and int(attacks.get(POOLS, 0)) >= 1 and int(peaks["afterimages"]) >= 1 and int(peaks["pool_drawn"]) >= 1,
		"the staged load exercised a real Mirror Lunge (%d) AND real Weeping Pools (%d) with afterimage (peak %d) and pool-upright (peak %d) occupancy"
		% [int(attacks.get(LUNGE, 0)), int(attacks.get(POOLS, 0)), int(peaks["afterimages"]), int(peaks["pool_drawn"])])
	check(int(peaks["hazards"]) <= 12 and int(peaks["live_saint_pools"]) <= data.max_concurrent and int(peaks["live_poison"]) <= 6,
		"the 12-node cap and the %d Saint pool / 6 poison kind caps held (%s)" % [data.max_concurrent, str(peaks)])
	check(int(peaks["saint_drawn"]) <= Fx.MAX_UPRIGHT and int(peaks["pool_drawn"]) <= data.max_concurrent * PoolView.MAX_UPRIGHT
		and int(peaks["afterimages"]) <= Fx.AFTERIMAGE_BUDGET, "renderer instances stayed within their fixed budgets")
	arena.combat.clear_attack_presentation()
	check(saint_fx != null and saint_fx.live_count() == 0 and saint_fx.lane_phase() == Art.PHASE_HIDDEN and saint_fx.visible_reflections() == 0,
		"clearing leaves no Saint accent, lane or reflection behind")
	check(int(clock_audit["warmup_unmeasured"]) == 0, "no pre-subject warmup step was unmeasured")


func _write_manifest() -> void:
	var path := out_file("manifest.json")
	if path.is_empty():
		return
	var handle := FileAccess.open(path, FileAccess.WRITE)
	if handle == null:
		print("info: could not write ", path)
		return
	handle.store_string(JSON.stringify({"generator": "tests/visual/saint_pixel_visual.gd",
		"notes": ["Stills are taken with the tree paused; time advanced only through real physics steps (step(n), audited against the Saint renderer clock and Arena.elapsed_time; run with --fixed-fps 60 --max-fps 60).",
			"Every Saint was summoned through the accepted debug entries (debug_fixture arena: insight 3, saint_summon) and spawned by the real BossDirector; state, tell, snapshot, lane / spot geometry, pool phases and the phase each material holds were asserted before each PNG.",
			"Fixture staging: immune player, spawning off, the Saint's screen gate forced on, cooldown zeroed / on-screen clock aligned, patterns preferred through debug_next_pattern at legal ranges, a drawn test wall, the player held beyond the leash before every audited step until the Saint's own relocate timer burrowed it, then moved back next to the real BURROW, and after the real EMERGE began moved next to the director's NEW emerge point, hazards / pickups requested at staged ticks counted from the real REFLECTION entry, the pools-active subject chosen geometrically before any proof, debug placement of the player far from the origin (the Saint follows by a real relocation).",
			"Composition: lunge stills use a continuous bearing placing the Saint / lane lower-right of the player (first bearing with a free corridor), away from the upper-left HUD; pool stills put the Saint lower-right so the pool ring and the free escape half stay in frame.",
			"Load staging: on APPROACH frames the player stands at 9 m with the lunge preferred until one real lunge attacked, then at 4 m with the pools preferred until one real volley attacked; the Saint itself decides with every other gate real.",
			"UI cover: samples under the real painted HUD rectangles (ui_cover_rects_physical per capture) are counted as ui and never judged by colour.",
			"Frame times and draw calls are machine-dependent information, not an FPS promise. Nobody has judged these images in this package."],
		"clock_audit": clock_audit, "clock_mismatches": clock_failures, "captures": manifest}, "  "))
	handle.close()
