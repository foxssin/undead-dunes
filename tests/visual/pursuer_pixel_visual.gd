extends SceneTree

# ---------------------------------------------------------------------------
# PURSUER PIXEL visual fixture (Pursuer pixel-art pass): captures of the REAL arena, camera,
# render pipeline and a REAL Gravebound Pursuer (the real BossDirector hunter
# slot, tests/support/pursuer_fixture.gd STAGING) in its real attacks, with
# its real GRAVE CLEAVE / DEATH FURROW / BURIAL RING pieces in the real
# HazardField. No mock art. The tree is PAUSED for every still; time advances
# only through production clocks:
#   step(n)   exactly n PLAYING iterations (the specialist / Abomination / Saint pixel CLOCK HANDSHAKE),
#             audited against the SUBJECT hunter's physics clock (fight_time,
#             advanced once per physics tick by the boss itself), Arena.
#             elapsed_time (process) AND every live Pursuer piece's own
#             HazardField age (the per-piece field clock). PRE-SUBJECT warmup
#             (fresh arena settle, the arrival before the hunter exists) is
#             audited separately on Arena.elapsed_time; an operational step
#             that could not be measured fails check_clock.
# Before every PNG the hunter's real state, every piece's REAL field phase
# and the look its view / material really holds are asserted.
#
# PIXEL PROOFS (real renderer only; logical points map into the PHYSICAL PNG
# through root.get_stretch_transform())
#   ground   SLOT-HIDDEN DIFFERENCE with the tree paused (frame A; reference R
#            with ONLY the subject piece's ground node hidden; node restored,
#            frame B re-captured; unstable A != B pixels skipped). Rim cells
#            (CPU depth mirror PursuerPixelArt.local_depth in [1, 2) cells)
#            must be CHANGED by the node into a VIOLET danger tone (WARNING /
#            ACTIVE) or must NOT be (the harmless natural fade); no changed
#            pixel of the plane's screen rectangle may map (pixel centre ->
#            ground ray, 1.5 px slack) outside the EXACT piece
#            (HazardShape.contains_xz mirror incl. the clip rect): nothing in a
#            ring gap, between bands, beside a lane or past a wall.
#   gaps     with EVERY ring ground hidden, samples along the shared radial gap
#            corridors and on the free annuli are unchanged.
#   wall     with EVERY furrow ground hidden, samples past the wall of a
#            bounded room along the lane axis are unchanged.
#   upright  every drawn instance of the Pursuer views READ BACK and decoded
#            to its atlas cell; each opaque texel is tested only if NOT
#            depth-occluded (exact rays against every visible enemy body part
#            box and the player's billboard, nearer read-back FX texels; equal
#            depth = GPU tie, not asserted); >= 70 % of visible texels and of
#            the wanted kind's texels (>= 6) match within GPU float tolerance.
#   UI COVER samples under REAL painted HUD rectangles count as "ui" and are
#            never judged (Abomination / Saint pixel rules).
#
# PER WINDOW SIZE (1280x720 and 640x480, WINDOWED, exact PNG size asserted)
#   cleave-warning, cleave-active (sickle sweep), cleave-fade;
#   furrow-warning, furrow-stagger (some segments erupted on their own field
#   clocks, others still warning), furrow-fade (the 2nd segment, clear of the
#   hunter's body, once its own clock fades), furrow-wall (bounded room);
#   ring-warning, ring-rise (inner ring ACTIVE, outer still warning),
#   ring-collapse; combo-furrow-fresh (phase 2: the combo furrow's fresh full
#   warning after the cleave left WARNING / ACTIVE);
#   combined-ring-poison (an active ring beside two active poison puddles,
#   player, Cure, Shard)
# SEQUENCE (1280x720): seq-cleave-NNN and seq-ring-NNN every 5 physics steps
#   (12 fps, measured on both clocks)
# FAR ORIGIN (1280x720): farorigin-pos / -neg beyond +-2048 m (the hunter
#   gets there by a REAL leash relocation): every READ-BACK quad corner inside
#   its view's local custom_aabb; every ground node encloses its exact piece
# LOAD (1280x720, fixed 30 s, timing INFORMATION ONLY): the hunter under
#   periodic lava / poison; STAGED (APPROACH frames only, legal ranges,
#   debug_next_pattern): one real cleave, one furrow, one ring, then phase 2
#   by one real attributed hit and a cleave until one real combo started;
#   afterwards it fights naturally. Asserted: all three attacks + one combo,
#   nonzero sickle / spike / rib occupancy, the 12-node / 6 poison caps and
#   the fixed per-piece budgets. Frame-time p50/p95/p99, draw calls,
#   occupancy and dropped decoration are printed only.
#
#   REAL RENDERER REQUIRED (headless prints UNSUPPORTED and fails).
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 \
#       --script res://tests/visual/pursuer_pixel_visual.gd -- --out=<absolute folder OUTSIDE the project>
#   (Compatibility: add --rendering-method gl_compatibility and another --out)
# Prints "SECTION", "CAPTURE", "info:" and
# "PURSUER PIXEL VISUAL captures=N checks=N failures=M sections=K/K".
# Fixture staging (also in the manifest): immune player, spawning off, the
# real hunter slot (schedule clock moved to just before 900 s), the hunter's
# screen gate forced on, cooldown zeroed and the on-screen clock aligned,
# patterns preferred through debug_next_pattern (legal ranges, the fixture's
# lower-right bearings away from the upper-left HUD), phase 2 by one real
# attributed hit, a bounded room passed through set_arena_bounds(), poison /
# lava / Cure / Shard requested at staged ticks, debug placement of the player
# far from the origin (the hunter follows by its real relocation).
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/pursuer_pixel_art.gd")
const PursuerView := preload("res://scripts/presentation/pursuer_hazard_view.gd")
const Fixture := preload("res://tests/support/pursuer_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const BLOATED := "res://data/enemies/bloated.tres"
const PULSE := "res://data/hazards/boss_pulse.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const S_EMERGE := Fixture.S_EMERGE
const S_APPROACH := Fixture.S_APPROACH
const S_WINDUP := Fixture.S_WINDUP
const S_ATTACK := Fixture.S_ATTACK
const S_RECOVERY := Fixture.S_RECOVERY
const STATE_NAMES := ["EMERGE", "APPROACH", "WINDUP", "ATTACK", "RECOVERY", "BURROW", "HIDDEN", "DEATH"]
const H_WARNING := 0
const H_ACTIVE := 1
const H_FADING := 2
const GROUND_DANGER := 0
const GROUND_HARMLESS := 1
const SEQUENCE_STEPS := 5
const CLEAVE_FRAMES := 24
const RING_FRAMES := 36
const LOAD_SECONDS := 30.0
const CLOCK_TOLERANCE := 0.0001
const COLOR_TOLERANCE := 0.09
const OLD_CULL_EXTENT := 2048.0
const FAR_TARGETS := {"farorigin-pos": Vector3(5216.0, 0.0, 3104.0), "farorigin-neg": Vector3(-6304.0, 0.0, -4720.0)}
const STABLE_TOLERANCE := 0.02
const CHANGE_TOLERANCE := 0.03
const FX_TIE := 0.001
const UI_ALPHA_MIN := 0.004
const RIM_SLACK := 0.005

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
# Lower bounds counted from the source for both sizes (reachable headless;
# captures add their size / mapping checks and every proof its second check
# only when rendering): per size cleave 1 + 9, furrow 14, ring 11, combo 5,
# combined 5; once sequence 4, farorigin 2 x 4 + 1, load 6.
var section_minimums := {"cleave": 20, "furrow": 28, "ring": 22, "combo": 10, "combined": 10, "sequence": 4,
	"farorigin": 9, "load": 6}
var _draw_scripts := {}
var manifest: Array = []
var clock_audit := {"calls": 0, "ticks": 0, "mismatches": 0, "unmeasured": 0, "worst_physics_error_s": 0.0,
	"worst_process_error_s": 0.0, "worst_field_error_s": 0.0, "field_piece_steps": 0, "warmup_calls": 0, "warmup_ticks": 0,
	"warmup_unmeasured": 0}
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
		print("PURSUER PIXEL VISUAL UNSUPPORTED MODE headless: no stills, no MultiMesh read-backs (real renderer required)")
	for size_value: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
		var tag := "%dx%d" % [size_value.x, size_value.y]
		begin("cleave")
		var settled := await set_window(size_value)
		check(not rendering() or settled, "%s: the window settled (windowed)" % tag)
		await _cleave(size_value, tag)
		begin("furrow")
		await _furrow(size_value, tag)
		begin("ring")
		await _ring(size_value, tag)
		begin("combo")
		await _combo(size_value, tag)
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
	subject = null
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
	print("PURSUER PIXEL VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures, complete,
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
	subject = null
	gp.end_debug_lease()
	gp.begin_debug_lease()
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property: String in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, seed_value)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await step(2, true)
	return arena


func summon_subject(arena: Node) -> Node3D:
	# The real hunter slot (tests/support/pursuer_fixture.gd STAGING): the
	# arrival warning, the director's real spawn, then real audited steps out
	# of EMERGE.
	paused = true
	if not Fixture.begin_hunter(arena):
		return null
	Fixture.finish_warning(arena)
	await step(2, true)
	var boss := Fixture.current_hunter(arena)
	subject = boss
	if boss != null:
		await until_state(boss, S_APPROACH, 400)
	return boss


func state_of(boss: Node) -> int:
	return int(boss.get("state")) if is_instance_valid(boss) else -1


func state_name(boss: Node) -> String:
	var value := state_of(boss)
	return String(STATE_NAMES[value]) if value >= 0 and value < STATE_NAMES.size() else "freed"


func view_of(hazard: Node) -> PursuerView:
	return Fixture.view_of(hazard) as PursuerView


func pieces(arena: Node, hazard_id: StringName) -> Array[Node3D]:
	return Fixture.pieces_of(arena, hazard_id)


func clocks() -> Dictionary:
	var scene := current_scene
	if scene == null or not ("elapsed_time" in scene) or not is_instance_valid(subject) or bool(subject.get("is_dead")):
		return {}
	return {"physics_s": float(subject.get("fight_time")), "process_s": float(scene.get("elapsed_time"))}


func process_clock() -> Dictionary:
	var scene := current_scene
	if scene == null or not ("elapsed_time" in scene):
		return {}
	return {"process_s": float(scene.get("elapsed_time"))}


func piece_ages() -> Dictionary:
	# instance id -> HazardField age of every live Pursuer piece node.
	var result := {}
	var scene := current_scene
	if scene == null or not ("hazards" in scene):
		return result
	var field: Node = scene.get("hazards")
	if field == null:
		return result
	for hazard: Node in field.get_children():
		if hazard.is_queued_for_deletion() or view_of(hazard) == null:
			continue
		result[hazard.get_instance_id()] = float(hazard.get("age"))
	return result


func step(count: int, warmup: bool = false) -> void:
	if count <= 0:
		return
	var pre_subject := warmup and not is_instance_valid(subject)
	var before := process_clock() if pre_subject else clocks()
	var ages := {} if pre_subject else piece_ages()
	paused = true
	await physics_frame
	paused = false
	for index in range(count):
		await physics_frame
	paused = true
	if pre_subject:
		_audit_warmup(count, before, process_clock())
	else:
		_audit(count, before, clocks(), ages)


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


func _audit(count: int, before: Dictionary, after: Dictionary, ages: Dictionary) -> void:
	clock_audit["calls"] = int(clock_audit["calls"]) + 1
	clock_audit["ticks"] = int(clock_audit["ticks"]) + count
	if before.is_empty() or after.is_empty():
		clock_audit["unmeasured"] = int(clock_audit["unmeasured"]) + 1
		return
	var want := float(count) / float(Engine.physics_ticks_per_second)
	var physics_error := float(after["physics_s"]) - float(before["physics_s"]) - want
	var process_error := float(after["process_s"]) - float(before["process_s"]) - want
	# Every piece that lived through the whole step aged exactly n/60 s on ITS
	# OWN HazardField clock (a piece freed at DONE or created inside the step
	# is not comparable and skipped).
	var field_error := 0.0
	for id: Variant in ages:
		var node := instance_from_id(int(id)) as Node
		if node == null or not is_instance_valid(node) or node.is_queued_for_deletion() or not node.is_inside_tree():
			continue
		clock_audit["field_piece_steps"] = int(clock_audit["field_piece_steps"]) + 1
		var error := float(node.get("age")) - float(ages[id]) - want
		if absf(error) > absf(field_error):
			field_error = error
	clock_audit["worst_physics_error_s"] = maxf(float(clock_audit["worst_physics_error_s"]), absf(physics_error))
	clock_audit["worst_process_error_s"] = maxf(float(clock_audit["worst_process_error_s"]), absf(process_error))
	clock_audit["worst_field_error_s"] = maxf(float(clock_audit["worst_field_error_s"]), absf(field_error))
	if absf(physics_error) > CLOCK_TOLERANCE or absf(process_error) > CLOCK_TOLERANCE or absf(field_error) > CLOCK_TOLERANCE:
		clock_audit["mismatches"] = int(clock_audit["mismatches"]) + 1
		if clock_failures.size() < 16:
			clock_failures.append({"section": section, "requested_steps": count, "physics_delta_s": want + physics_error,
				"process_delta_s": want + process_error, "worst_field_error_s": field_error})


func check_clock(label: String) -> void:
	var fresh := int(clock_audit["mismatches"]) - _audit_mark
	_audit_mark = int(clock_audit["mismatches"])
	var fresh_unmeasured := int(clock_audit["unmeasured"]) - _unmeasured_mark
	_unmeasured_mark = int(clock_audit["unmeasured"])
	check(fresh == 0 and fresh_unmeasured == 0 and int(clock_audit["warmup_unmeasured"]) == 0,
		"%s: every operational step(n) was measured (%d new unmeasured) and advanced exactly n/60 s on the hunter's physics clock, Arena.elapsed_time and every live piece's field age (%d new mismatches; pre-subject warmup %d calls; needs --fixed-fps 60 --max-fps 60) %s"
		% [label, fresh_unmeasured, fresh, int(clock_audit["warmup_calls"]), str(clock_failures.slice(maxi(0, clock_failures.size() - 2)))])


func step_until(condition: Callable, max_steps: int) -> bool:
	for index in range(max_steps):
		if bool(condition.call()):
			return true
		await step(1)
	return bool(condition.call())


func until_state(boss: Node, wanted: int, max_steps: int) -> bool:
	return await step_until(func() -> bool: return state_of(boss) == wanted, max_steps)


func force(arena: Node, boss: Node3D, pattern_id: StringName, distance: float, bearing_degrees: float) -> bool:
	# See the header STAGING: the hunter itself decides at the next legal tick.
	await until_state(boss, S_APPROACH, 600)
	Fixture.prepare(arena, boss, pattern_id, distance, bearing_degrees)
	if not await until_state(boss, S_WINDUP, 240):
		return false
	var pattern := boss.get("active_pattern") as BossAttackPattern
	return pattern != null and pattern.id == pattern_id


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
	for node: Node in get_nodes_in_group(PursuerView.GROUP):
		(node as PursuerView).refresh()


func boss_summary() -> Dictionary:
	var result := {}
	if is_instance_valid(subject):
		result["state"] = state_name(subject)
		result["phase2"] = bool(subject.call("is_phase2"))
		result["fight_time"] = float(subject.get("fight_time"))
	var views: Array = []
	for node: Node in get_nodes_in_group(PursuerView.GROUP):
		var view := node as PursuerView
		var hazard := view.get_parent()
		var entry := view.snapshot()
		entry["field_phase"] = int(hazard.get("phase")) if hazard != null else -1
		entry["field_age"] = float(hazard.get("age")) if hazard != null else -1.0
		views.append(entry)
	result["piece_views"] = views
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
# pixel must really have been changed by the subject node): the Pursuer
# danger tone class (blue above red and green; desert sand never is).
func violet(color: Color) -> bool:
	return color.b >= color.r + 0.03 and color.b >= color.g + 0.03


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


func other_hazard_cover(arena: Node, world: Vector3) -> bool:
	# A ground sample under a NON-shaped (disc) hazard's drawn footprint (its
	# reach + 0.8 m for uprights) shows a blend of two ground layers: hidden,
	# not judged. Pursuer pieces never overlap each other's interiors.
	for hazard: Node in arena.hazards.get_children():
		if hazard.is_queued_for_deletion() or hazard.get("shape") != null:
			continue
		var definition: HazardDefinition = hazard.get("definition")
		var at: Vector3 = (hazard as Node3D).global_position
		if Vector2(world.x - at.x, world.z - at.z).length() <= definition.radius + definition.contact_margin + 0.8:
			return true
	return false


# ----------------------------------------------------- piece geometry --

func expected_phase(hazard: Node) -> int:
	# The look a view MUST hold for its hazard's field phase.
	var phase := int(hazard.get("phase"))
	if bool(hazard.get("evicted")) and phase >= H_FADING:
		return Art.PHASE_HIDDEN
	match phase:
		H_WARNING:
			return Art.PHASE_WARNING
		H_ACTIVE:
			return Art.PHASE_ACTIVE
		H_FADING:
			return Art.PHASE_FADING
	return Art.PHASE_HIDDEN


func params_match(view: PursuerView, piece: HazardShape) -> bool:
	var state := view.ground_state()
	var clip := Art.clip_local(piece)
	var rect: Vector4 = state["clip_rect"]
	var same := int(state["shape"]) == piece.kind and int(state["clipped"]) == (1 if clip.has_area() else 0)
	same = same and is_equal_approx(float(state["radius"]), piece.radius) and is_equal_approx(float(state["facing"]), piece.facing) \
		and is_equal_approx(float(state["half_angle"]), piece.half_angle) and is_equal_approx(float(state["lane_length"]), piece.length) \
		and is_equal_approx(float(state["lane_half_width"]), piece.half_width) \
		and is_equal_approx(float(state["inner_radius"]), piece.inner_radius) \
		and is_equal_approx(float(state["outer_radius"]), piece.outer_radius) \
		and is_equal_approx(float(state["start_angle"]), piece.start_angle) and is_equal_approx(float(state["sweep"]), piece.sweep)
	if clip.has_area():
		same = same and rect.is_equal_approx(Vector4(clip.position.x, clip.position.y, clip.end.x, clip.end.y))
	return same


func views_follow_field(list: Array[Node3D]) -> bool:
	# Every live piece's view holds the look of ITS OWN field phase.
	var ok := not list.is_empty()
	for hazard in list:
		if not is_instance_valid(hazard) or hazard.is_queued_for_deletion():
			continue
		var view := view_of(hazard)
		ok = ok and view != null and view.ground_phase == expected_phase(hazard)
	return ok


func uprights_in_own_piece(view: PursuerView) -> bool:
	# Every drawn quad's ground shadow along the live camera's view direction
	# (corners + edge midpoints) lies inside the view's exact piece.
	var camera := view.get_viewport().get_camera_3d() if view.is_inside_tree() else null
	if camera == null:
		return view.records().is_empty()
	var facing := view.view_node().global_basis.orthonormalized().inverse() * camera.global_basis.orthonormalized()
	var forward := -facing.z
	for record: Dictionary in view.records():
		var placed: Transform3D = record["placed"]
		for corner: Vector2 in [Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5),
				Vector2(0.0, -0.5), Vector2(0.5, 0.0), Vector2(0.0, 0.5), Vector2(-0.5, 0.0)]:
			var point := placed * Vector3(corner.x, corner.y, 0.0)
			var travel := -point.y / forward.y if forward.y < -0.05 else 0.0
			if not Art.local_inside(view.piece, Vector2(point.x + forward.x * travel, point.z + forward.z * travel)):
				return false
	return true


func record_kinds(view: PursuerView) -> Dictionary:
	var result := {}
	if view == null:
		return result
	for record: Dictionary in view.records():
		result[int(record["kind"])] = int(result.get(int(record["kind"]), 0)) + 1
	return result


func record_frames(view: PursuerView) -> Dictionary:
	var result := {}
	if view == null:
		return result
	for record: Dictionary in view.records():
		result[int(record["frame"])] = true
	return result


func piece_mid_local(piece: HazardShape) -> Vector2:
	match piece.kind:
		HazardShape.Kind.SECTOR:
			return Vector2(cos(piece.facing), sin(piece.facing)) * piece.radius * 0.5
		HazardShape.Kind.LANE:
			return piece.direction() * piece.length * 0.5
	var angle := piece.start_angle + piece.sweep * 0.5
	return Vector2(cos(angle), sin(angle)) * (piece.inner_radius + piece.outer_radius) * 0.5


func piece_world(hazard: Node3D, local: Vector2) -> Vector3:
	return hazard.global_transform * Vector3(local.x, PursuerView.GROUND_LIFT, local.y)


func pick_piece(arena: Node, list: Array[Node3D], phase: int) -> Node3D:
	# Deterministic GEOMETRIC choice of a proof subject, made BEFORE any pixel
	# proof: a non-evicted piece in `phase` whose ground is drawn and whose
	# middle is on screen outside every painted HUD rectangle; the one nearest
	# the player (the frame centre) wins; ties keep the field order.
	var camera: Camera3D = arena.camera
	var hero: Node3D = arena.player
	var ui := ui_rects()
	var best: Node3D = null
	var best_distance := INF
	for hazard in list:
		if not is_instance_valid(hazard) or hazard.is_queued_for_deletion() or int(hazard.get("phase")) != phase \
				or bool(hazard.get("evicted")):
			continue
		var view := view_of(hazard)
		if view == null or not view.ground_node().visible:
			continue
		var mid := piece_world(hazard, piece_mid_local(hazard.get("shape") as HazardShape))
		if not on_screen(camera, mid) or ui_covers(ui, logical_to_image() * camera.unproject_position(mid)):
			continue
		var distance := Vector2(mid.x - hero.global_position.x, mid.z - hero.global_position.z).length()
		if distance < best_distance:
			best_distance = distance
			best = hazard
	return best


# ----------------------------------------------- hidden-node frame pairs --

func hidden_pair(nodes: Array[Node3D]) -> Array:
	# [reference with ONLY these nodes hidden, re-capture after restoring]; the
	# tree stays paused (models, clocks, actors and every other view frozen).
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


func ground_proof(arena: Node, hazard: Node3D, mode: int, label: String) -> void:
	# ONE exact piece: ONLY its ground node hidden. Rim cells (CPU depth mirror
	# in [1, 2) cells, the shader's rim / hot band) must be changed into a
	# violet danger tone (GROUND_DANGER) or show none (GROUND_HARMLESS); no
	# changed pixel may map outside the EXACT piece (gaps, walls, lane sides).
	if not rendering() or last_image == null:
		check(not rendering(), "%s: a rendered frame exists for the ground proof" % label)
		return
	var view := view_of(hazard)
	if view == null:
		check(false, "%s: a live piece with its Pursuer view exists for the ground proof" % label)
		return
	var piece: HazardShape = hazard.get("shape")
	var ground := view.ground_node()
	var camera: Camera3D = arena.camera
	var actual := last_image
	var expected := actual.get_size()
	var before_state := view.ground_state()
	var before_clock := clocks()
	var before_phase_time := float(hazard.get("phase_time"))
	var subject_nodes: Array[Node3D] = [ground]
	var pair: Array = await hidden_pair(subject_nodes)
	var reference: Image = pair[0]
	var again: Image = pair[1]
	var restored := bool(pair[2]) and is_instance_valid(hazard) and view.ground_state() == before_state and clocks() == before_clock \
		and float(hazard.get("phase_time")) == before_phase_time
	var dims_ok := reference != null and again != null and reference.get_size() == expected and again.get_size() == expected
	if dims_ok:
		reference.save_png(out_file(label + "-slot-hidden.png"))
	manifest.append({"file": label + "-slot-hidden.png", "kind": "reference-slot-hidden", "subject": String(hazard.name),
		"field_phase": int(hazard.get("phase")), "actual_recapture_identical": dims_ok and again.get_data() == actual.get_data()})
	check(restored and dims_ok and ground.visible, "%s: slot-hidden reference / re-capture are real %dx%d frames; node, uniforms, field and hunter clocks restored"
		% [label, expected.x, expected.y])
	if not dims_ok or not ground.visible:
		return
	var box := Art.ground_bounds(piece)
	var to_world := hazard.global_transform
	var ui := ui_rects()
	var layers := upright_layers()
	var ui_count := 0
	var tested := 0
	var matched := 0
	var hidden_count := 0
	var violets := 0
	for cy in range(floori(box.position.y / Art.CELL_SIZE), ceili(box.end.y / Art.CELL_SIZE)):
		for cx in range(floori(box.position.x / Art.CELL_SIZE), ceili(box.end.x / Art.CELL_SIZE)):
			if posmod(cx + cy * 7, 3) != 0:
				continue
			var cm := Vector2((float(cx) + 0.5) * Art.CELL_SIZE, (float(cy) + 0.5) * Art.CELL_SIZE)
			if not Art.local_inside(piece, cm):
				continue
			var depth := Art.local_depth(piece, cm)
			if depth < Art.CELL_SIZE + RIM_SLACK or depth > 2.0 * Art.CELL_SIZE - RIM_SLACK:
				continue
			var world := to_world * Vector3(cm.x, PursuerView.GROUND_LIFT, cm.y)
			if not on_screen(camera, world):
				continue
			var physical := logical_to_image() * camera.unproject_position(world)
			if ui_covers(ui, physical):
				ui_count += 1
				continue
			if occluded(arena, camera, world) or fx_cover(world, layers, null, -1) != 0 or other_hazard_cover(arena, world):
				hidden_count += 1
				continue
			var seen := image_px(actual, physical)
			if channel_delta(seen, image_px(again, physical)) > STABLE_TOLERANCE:
				continue
			tested += 1
			var changed := channel_delta(image_px(again, physical), image_px(reference, physical)) > CHANGE_TOLERANCE
			if changed and violet(seen):
				violets += 1
			if mode == GROUND_DANGER:
				matched += 1 if changed and violet(seen) else 0
			else:
				matched += 1 if not (changed and violet(seen)) else 0
	var inverse := to_world.affine_inverse()
	var inside_bound := func(world: Vector3) -> bool:
		var local := inverse * world
		return Art.local_inside(piece, Vector2(local.x, local.z))
	var outside := _outside_changes(actual, again, reference, ground.global_transform, inside_bound, camera)
	print("info: %s ground kind=%d mode=%d clipped=%s tested=%d matched=%d violet=%d hidden=%d ui=%d (rects %d) changed_window=%d outside_piece=%d %s"
		% [label, piece.kind, mode, str(Art.clip_local(piece).has_area()), tested, matched, violets, hidden_count, ui_count, ui.size(),
		int(outside[0]), int(outside[1]), str(outside[2])])
	check(tested >= 8 and float(matched) >= 0.8 * float(tested) and int(outside[1]) == 0 and (mode == GROUND_HARMLESS or int(outside[0]) > 0),
		"%s: PIXEL PROOF ground (%s): %d/%d rim cells as expected; %d changed pixels outside the EXACT piece (gaps / walls / lane sides)"
		% [label, "violet danger rim" if mode == GROUND_DANGER else "harmless, no violet rim", matched, tested, int(outside[1])])


func untouched_proof(arena: Node, grounds: Array[Node3D], samples: Array[Vector3], label: String, what: String) -> void:
	# With EVERY listed ground node hidden, the given ground samples (gap
	# corridors, free annuli, the far side of a wall) are unchanged.
	if not rendering() or last_image == null:
		check(not rendering(), "%s: a rendered frame exists for the %s proof" % [label, what])
		return
	var pair: Array = await hidden_pair(grounds)
	var reference: Image = pair[0]
	var again: Image = pair[1]
	var camera: Camera3D = arena.camera
	var ui := ui_rects()
	var layers := upright_layers()
	var tested := 0
	var changed := 0
	var examples: Array[String] = []
	for world in samples:
		if not on_screen(camera, world):
			continue
		var physical := logical_to_image() * camera.unproject_position(world)
		if ui_covers(ui, physical) or occluded(arena, camera, world) or fx_cover(world, layers, null, -1) != 0 \
				or other_hazard_cover(arena, world):
			continue
		if channel_delta(image_px(last_image, physical), image_px(again, physical)) > STABLE_TOLERANCE:
			continue
		tested += 1
		if channel_delta(image_px(again, physical), image_px(reference, physical)) > CHANGE_TOLERANCE:
			changed += 1
			if examples.size() < 4:
				examples.append(str(world.snapped(Vector3.ONE * 0.01)))
	print("info: %s %s samples=%d tested=%d changed=%d (grounds hidden %d) %s" % [label, what, samples.size(), tested, changed,
		grounds.size(), str(examples)])
	check(bool(pair[2]) and grounds.size() >= 1 and tested >= 8 and changed == 0,
		"%s: PIXEL PROOF the %s stay untouched by every hidden Pursuer ground (%d samples)" % [label, what, tested])


func ring_free_samples(arena: Node, boss: Node3D) -> Array[Vector3]:
	# Ground points on the shared radial gap corridors (centre lines) and on the
	# middle of every free annulus between bands.
	var result: Array[Vector3] = []
	var tune: PursuerTuning = boss.get("tune")
	var centre: Vector3 = boss.get("aim_origin")
	var bearing := float(boss.get("ring_route_bearing"))
	var arcs := pieces(arena, Fixture.RING)
	var height := (arcs[0].global_position.y if not arcs.is_empty() else centre.y) + PursuerView.GROUND_LIFT
	var share := TAU / float(tune.ring_gaps_per_ring)
	var outer := float(tune.ring_radii[tune.ring_radii.size() - 1]) + tune.ring_band_width
	for gap_index in range(tune.ring_gaps_per_ring):
		var angle := bearing + share * float(gap_index)
		var r := 0.6
		while r <= outer:
			result.append(Vector3(centre.x + cos(angle) * r, height, centre.z + sin(angle) * r))
			r += 0.25
	for ring_index in range(tune.ring_radii.size() - 1):
		var free_radius := (float(tune.ring_radii[ring_index]) + float(tune.ring_radii[ring_index + 1])) * 0.5
		for sample in range(72):
			var angle := TAU * float(sample) / 72.0
			result.append(Vector3(centre.x + cos(angle) * free_radius, height, centre.z + sin(angle) * free_radius))
	return result


func grounds_of(list: Array[Node3D]) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for hazard in list:
		var view := view_of(hazard)
		if view != null and view.ground_node().visible:
			result.append(view.ground_node())
	return result


# ------------------------------------------------------- upright proofs --

func atlas_entries() -> Dictionary:
	var result := {}
	for kind: int in [Art.Kind.SICKLE, Art.Kind.SPIKE, Art.Kind.RIB]:
		for variant in range(Art.variant_count(kind)):
			for frame_index in range(Art.frame_count(kind)):
				var entry := Art.cell(kind, variant, frame_index)
				if entry.size() == 3:
					result[(entry[0] as Rect2i).position] = [kind, variant, frame_index]
	return result


func upright_views() -> Array[MultiMeshInstance3D]:
	var result: Array[MultiMeshInstance3D] = []
	for node: Node in get_nodes_in_group(PursuerView.GROUP):
		result.append((node as PursuerView).view_node())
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
	# part's mesh box) or the player's billboard is skipped.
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
	var hero: Node3D = arena.player
	for child: Node in hero.get_children():
		if child is SpriteBase3D and (child as SpriteBase3D).is_visible_in_tree() and _behind_sprite(child as SpriteBase3D, world, camera):
			return true
	return false


func upright_proof(arena: Node, view: MultiMeshInstance3D, want_kind: int, label: String) -> void:
	if not rendering() or last_image == null:
		check(not rendering(), "%s: a rendered frame exists for the upright proof" % label)
		return
	if view == null:
		check(false, "%s: a Pursuer upright view exists for the upright proof" % label)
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


# ----------------------------------------------------------------- cleave --

func _cleave(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(9801)
	var boss := await summon_subject(arena)
	check(boss != null and state_of(boss) == S_APPROACH, "%s cleave: a real director hunter in APPROACH" % tag)
	if boss == null:
		return
	var started := await force(arena, boss, Fixture.CLEAVE, Fixture.CLEAVE_RANGE, Fixture.CLEAVE_BEARING)
	await step(6)
	var list := pieces(arena, Fixture.CLEAVE)
	var hazard: Node3D = list[0] if list.size() == 1 else null
	var view := view_of(hazard)
	var piece: HazardShape = hazard.get("shape") if hazard != null else null
	check(started and view != null and state_of(boss) == S_WINDUP and int(hazard.get("phase")) == H_WARNING
		and view.ground_phase == Art.PHASE_WARNING and params_match(view, piece) and view.drawn_instances == 0,
		"%s cleave: WINDUP: ONE sector piece in its field WARNING, drawn as the exact warning sector; no upright yet" % tag)
	if view == null:
		return
	await capture("cleave-warning-%s" % tag, size_value, "GRAVE CLEAVE WARNING: the exact 150 deg sector, violet fill sweeping out from the apex")
	await ground_proof(arena, hazard, GROUND_DANGER, "cleave-warning-%s" % tag)
	# The sickle sweep: the field piece ACTIVE for at least one 12 fps step.
	var swept := func() -> bool:
		if not is_instance_valid(hazard):
			return true
		return int(hazard.get("phase")) == H_ACTIVE and view.upright_step >= 1
	await step_until(swept, 150)
	var active := is_instance_valid(hazard) and int(hazard.get("phase")) == H_ACTIVE
	_refresh_all()
	var kinds := record_kinds(view) if active else {}
	check(active and view.ground_phase == Art.PHASE_ACTIVE and view.drawn_instances >= 1 and kinds.size() == 1
		and kinds.has(Art.Kind.SICKLE) and uprights_in_own_piece(view) and view.danger_visible(),
		"%s cleave: the field piece is ACTIVE; the lit sector and the sickle cut (%s) inside its own footprint" % [tag, str(kinds)])
	if active:
		await capture("cleave-active-%s" % tag, size_value, "GRAVE CLEAVE ACTIVE: lit sector, bone sickles sweeping across it on the field clock")
		await ground_proof(arena, hazard, GROUND_DANGER, "cleave-active-%s" % tag)
		upright_proof(arena, view.view_node(), Art.Kind.SICKLE, "cleave-active-%s" % tag)
	else:
		check(false, "%s cleave: the ACTIVE still could not be taken" % tag)
		check(false, "%s cleave: the ACTIVE ground proof could not run" % tag)
	var cut_fading := func() -> bool:
		return not is_instance_valid(hazard) or int(hazard.get("phase")) == H_FADING
	await step_until(cut_fading, 60)
	await step(2)
	var fading := is_instance_valid(hazard) and int(hazard.get("phase")) == H_FADING and not bool(hazard.get("evicted"))
	check(fading and view.ground_phase == Art.PHASE_FADING and not view.danger_visible() and view.drawn_instances == 0,
		"%s cleave: the natural FADE is a harmless cut remnant (no outline, no rim, no sickle)" % tag)
	if fading:
		await capture("cleave-fade-%s" % tag, size_value, "natural FADE: a short dark cut remnant, harmless")
		await ground_proof(arena, hazard, GROUND_HARMLESS, "cleave-fade-%s" % tag)
	else:
		check(false, "%s cleave: the fade ground proof could not run" % tag)
	check_clock("%s cleave" % tag)


# ----------------------------------------------------------------- furrow --

func _furrow(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(9802)
	var boss := await summon_subject(arena)
	check(boss != null, "%s furrow: a real director hunter" % tag)
	if boss == null:
		return
	var tune: PursuerTuning = boss.get("tune")
	var started := await force(arena, boss, Fixture.FURROW, Fixture.FURROW_RANGE, Fixture.FURROW_BEARING)
	await step(4)
	var list := pieces(arena, Fixture.FURROW)
	var warning_ok := started and list.size() == tune.furrow_segments
	for hazard in list:
		var view := view_of(hazard)
		warning_ok = warning_ok and view != null and int(hazard.get("phase")) == H_WARNING and view.ground_phase == Art.PHASE_WARNING \
			and params_match(view, hazard.get("shape") as HazardShape) and view.drawn_instances == 0
	check(warning_ok, "%s furrow: %d lane pieces, all in their field WARNING, drawn as exact warning lanes; no spike" % [tag, list.size()])
	await capture("furrow-warning-%s" % tag, size_value, "DEATH FURROW WARNING: the whole lane marked (exact pieces, dark crack growing)")
	await ground_proof(arena, pick_piece(arena, list, H_WARNING), GROUND_DANGER, "furrow-warning-%s" % tag)
	# The stagger: the first segment's spikes FULL while the last still warns.
	var last: Node3D = list[list.size() - 1] if not list.is_empty() else null
	var first: Node3D = list[0] if not list.is_empty() else null
	var staggered := func() -> bool:
		if first == null or not is_instance_valid(first):
			return true
		if is_instance_valid(last) and int(last.get("phase")) != H_WARNING:
			return true
		return int(first.get("phase")) == H_ACTIVE and view_of(first).upright_step >= 2
	await step_until(staggered, 200)
	_refresh_all()
	var active_count := 0
	var warning_count := 0
	var spiked := 0
	var early_spikes := false
	for hazard in list:
		if not is_instance_valid(hazard) or hazard.is_queued_for_deletion():
			continue
		var view := view_of(hazard)
		if int(hazard.get("phase")) == H_ACTIVE:
			active_count += 1
			spiked += 1 if record_kinds(view).has(Art.Kind.SPIKE) and uprights_in_own_piece(view) else 0
		elif int(hazard.get("phase")) == H_WARNING:
			warning_count += 1
			early_spikes = early_spikes or view.drawn_instances > 0
	print("info: %s furrow stagger active=%d warning=%d spiked=%d first_age=%.3f" % [tag, active_count, warning_count, spiked,
		float(first.get("age")) if is_instance_valid(first) else -1.0])
	check(views_follow_field(list) and active_count >= 1 and warning_count >= 1 and spiked == active_count and not early_spikes,
		"%s furrow: each segment erupts on ITS OWN field clock: %d ACTIVE with bone spikes, %d still warning without" % [tag, active_count, warning_count])
	var active_piece := pick_piece(arena, list, H_ACTIVE)
	var warning_piece := pick_piece(arena, list, H_WARNING)
	await capture("furrow-stagger-%s" % tag, size_value, "DEATH FURROW stagger: erupted segments show bone spikes, later segments still warn")
	await ground_proof(arena, active_piece, GROUND_DANGER, "furrow-stagger-active-%s" % tag)
	await ground_proof(arena, warning_piece, GROUND_DANGER, "furrow-stagger-warning-%s" % tag)
	upright_proof(arena, view_of(active_piece).view_node() if view_of(active_piece) != null else null, Art.Kind.SPIKE,
		"furrow-stagger-%s" % tag)
	# FADE SUBJECT: the 2nd segment (index 1) once ITS OWN field clock entered
	# FADING. Segment 0 starts at the hunter and is mostly occluded by the real
	# boss body (too few rim samples left for the proof); segment 1 lies clear
	# of the body and of the player. Still chosen geometrically by pick_piece
	# (ground drawn, middle on screen outside the HUD) before any pixel proof;
	# real clocks only, nothing staged or extended.
	var fade_subject: Array[Node3D] = []
	if list.size() > 1:
		fade_subject.append(list[1])
	var segment_fading := func() -> bool:
		return pick_piece(arena, fade_subject, H_FADING) != null
	await step_until(segment_fading, 90)
	await step(2)
	var faded := pick_piece(arena, fade_subject, H_FADING)
	var faded_view := view_of(faded)
	check(faded != null and faded_view.ground_phase == Art.PHASE_FADING and not faded_view.danger_visible()
		and not bool(faded.get("evicted")), "%s furrow: a segment FADES naturally into harmless bone dust" % tag)
	await capture("furrow-fade-%s" % tag, size_value, "natural FADE of a segment: harmless bone-dust rubble, spikes breaking")
	await ground_proof(arena, faded, GROUND_HARMLESS, "furrow-fade-%s" % tag)
	# BOUNDED ROOM (the director's set_arena_bounds()): the lane is shortened at
	# the wall and every piece carries the wall in its clip uniforms.
	await until_state(boss, S_APPROACH, 600)
	var wall_point := boss.global_position + Vector3(cos(deg_to_rad(Fixture.FURROW_BEARING)), 0.0,
		sin(deg_to_rad(Fixture.FURROW_BEARING))) * 9.0
	var room := Rect2(Vector2(wall_point.x, boss.global_position.z - 40.0), Vector2(boss.global_position.x + 40.0 - wall_point.x, 80.0))
	boss.call("set_arena_bounds", room)
	started = await force(arena, boss, Fixture.FURROW, 7.0, Fixture.FURROW_BEARING)
	await step(4)
	var walled := pieces(arena, Fixture.FURROW)
	var snapshot_length := float(boss.get("furrow_length_snapshot"))
	var walled_ok := started and snapshot_length < tune.furrow_length and not walled.is_empty()
	for hazard in walled:
		var view := view_of(hazard)
		var shape: HazardShape = hazard.get("shape")
		walled_ok = walled_ok and view != null and shape.clip == room and int(view.ground_state()["clipped"]) == 1 \
			and params_match(view, shape) and int(hazard.get("phase")) == H_WARNING
	check(walled_ok, "%s furrow: bounded room: the lane is shortened at the wall (%.2f m) and every piece carries the wall in its clip uniforms"
		% [tag, snapshot_length])
	await capture("furrow-wall-%s" % tag, size_value, "DEATH FURROW in a bounded room (set_arena_bounds): the exact lane stops before the wall")
	# The proof subject: the segment at the wall when it is framed, else the
	# framed walled segment nearest the player (geometric, before the proof).
	var nearest_wall: Node3D = walled[walled.size() - 1] if not walled.is_empty() else null
	var wall_segment: Array[Node3D] = []
	if nearest_wall != null:
		wall_segment.append(nearest_wall)
	if pick_piece(arena, wall_segment, H_WARNING) == null:
		nearest_wall = pick_piece(arena, walled, H_WARNING)
	await ground_proof(arena, nearest_wall, GROUND_DANGER, "furrow-wall-%s" % tag)
	var origin: Vector3 = boss.get("aim_origin")
	var direction: Vector3 = boss.get("aim_direction")
	var across := Vector3(-direction.z, 0.0, direction.x)
	var beyond: Array[Vector3] = []
	var height := (walled[0].global_position.y if not walled.is_empty() else origin.y) + PursuerView.GROUND_LIFT
	if absf(direction.x) > 0.05:
		var to_wall := (room.position.x - origin.x) / direction.x
		for along_index in range(10):
			for side_index in range(5):
				var point := origin + direction * (to_wall + 0.15 + 0.2 * float(along_index)) + across * (-0.6 + 0.3 * float(side_index))
				if point.x < room.position.x - 0.05:
					beyond.append(Vector3(point.x, height, point.z))
	await untouched_proof(arena, grounds_of(walled), beyond, "furrow-wall-%s" % tag, "ground past the wall")
	boss.call("set_arena_bounds", Rect2())
	await until_state(boss, S_RECOVERY, 400)
	await step(40)
	check(Fixture.live_pieces(arena, Fixture.FURROW).is_empty(), "%s furrow: the walled furrow resolved naturally" % tag)
	check_clock("%s furrow" % tag)


# ------------------------------------------------------------------- ring --

func _ring(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(9803)
	var boss := await summon_subject(arena)
	check(boss != null, "%s ring: a real director hunter" % tag)
	if boss == null:
		return
	var tune: PursuerTuning = boss.get("tune")
	var started := await force(arena, boss, Fixture.RING, Fixture.RING_RANGE, Fixture.RING_BEARING)
	await step(4)
	var list := pieces(arena, Fixture.RING)
	var warning_ok := started and list.size() == tune.ring_pieces()
	for hazard in list:
		var view := view_of(hazard)
		warning_ok = warning_ok and view != null and int(hazard.get("phase")) == H_WARNING and view.ground_phase == Art.PHASE_WARNING \
			and params_match(view, hazard.get("shape") as HazardShape) and view.drawn_instances == 0 and not view.anchors().is_empty()
	check(warning_ok, "%s ring: %d broken arcs, all in their field WARNING, drawn as exact warning bands; no rib" % [tag, list.size()])
	await capture("ring-warning-%s" % tag, size_value, "BURIAL RING WARNING: three broken bands, shared radial gap corridors, free annuli")
	await ground_proof(arena, pick_piece(arena, list, H_WARNING), GROUND_DANGER, "ring-warning-%s" % tag)
	await untouched_proof(arena, grounds_of(list), ring_free_samples(arena, boss), "ring-warning-%s" % tag, "gap corridors and free annuli")
	# The rise: the inner ring's arcs ACTIVE at the high rib, the outer warning.
	var inner: Node3D = list[0] if not list.is_empty() else null
	var outer: Node3D = list[list.size() - 1] if not list.is_empty() else null
	var inner_risen := func() -> bool:
		if inner == null or not is_instance_valid(inner):
			return true
		if is_instance_valid(outer) and int(outer.get("phase")) != H_WARNING:
			return true
		return int(inner.get("phase")) == H_ACTIVE and view_of(inner).upright_step >= 1
	await step_until(inner_risen, 200)
	_refresh_all()
	var inner_view := view_of(inner) if is_instance_valid(inner) else null
	var rising := inner_view != null and int(inner.get("phase")) == H_ACTIVE and record_kinds(inner_view).has(Art.Kind.RIB) \
		and record_frames(inner_view).has(Art.RIB_HIGH) and uprights_in_own_piece(inner_view)
	var outer_warning := is_instance_valid(outer) and int(outer.get("phase")) == H_WARNING and view_of(outer).drawn_instances == 0
	check(rising and outer_warning and views_follow_field(list),
		"%s ring: the inner ring rose on its own field clock (high rib drawn inside its arc) while the outer ring still warns" % tag)
	var active_arc := pick_piece(arena, list, H_ACTIVE)
	await capture("ring-rise-%s" % tag, size_value, "BURIAL RING rise: inner arcs ACTIVE with bone ribs (second stepped drawing), outer arcs still warning")
	await ground_proof(arena, active_arc, GROUND_DANGER, "ring-rise-%s" % tag)
	upright_proof(arena, view_of(active_arc).view_node() if view_of(active_arc) != null else null, Art.Kind.RIB, "ring-rise-%s" % tag)
	await untouched_proof(arena, grounds_of(list), ring_free_samples(arena, boss), "ring-rise-%s" % tag, "gap corridors and free annuli")
	# The collapse: the inner ring's natural fade (collapse / rubble ribs).
	var inner_fading := func() -> bool:
		return inner == null or not is_instance_valid(inner) or int(inner.get("phase")) == H_FADING
	await step_until(inner_fading, 90)
	await step(1)
	_refresh_all()
	var collapsing := is_instance_valid(inner) and int(inner.get("phase")) == H_FADING and not bool(inner.get("evicted"))
	var collapse_frames := record_frames(view_of(inner)) if collapsing else {}
	check(collapsing and view_of(inner).ground_phase == Art.PHASE_FADING and not view_of(inner).danger_visible()
		and (collapse_frames.has(Art.RIB_COLLAPSE) or collapse_frames.has(Art.RIB_RUBBLE)),
		"%s ring: the inner ring's natural fade collapses its ribs into harmless rubble (frames %s)" % [tag, str(collapse_frames.keys())])
	await capture("ring-collapse-%s" % tag, size_value, "natural FADE of the inner ring: ribs collapse into rubble, the band turns harmless")
	await ground_proof(arena, inner if collapsing else null, GROUND_HARMLESS, "ring-collapse-%s" % tag)
	check_clock("%s ring" % tag)


# ------------------------------------------------------------------ combo --

func _combo(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(9804)
	var boss := await summon_subject(arena)
	check(boss != null, "%s combo: a real director hunter" % tag)
	if boss == null:
		return
	Fixture.enter_phase2(boss)
	await step(3)
	check(bool(boss.call("is_phase2")) and int(boss.get("phase2_switches")) == 1,
		"%s combo: one real attributed hit switched the hunter to phase 2 on its own tick" % tag)
	var started := await force(arena, boss, Fixture.CLEAVE, Fixture.CLEAVE_RANGE, Fixture.CLEAVE_BEARING)
	var overlap := [false]
	var combo_seen := func() -> bool:
		var cleave_hurts := false
		for cut in pieces(arena, Fixture.CLEAVE):
			cleave_hurts = cleave_hurts or bool(cut.call("can_infect"))
		var found := pieces(arena, Fixture.FURROW)
		for segment in found:
			overlap[0] = bool(overlap[0]) or (cleave_hurts and bool(segment.call("can_infect")))
		return not found.is_empty()
	var seen := await step_until(combo_seen, 300)
	var furrows := pieces(arena, Fixture.FURROW)
	var cleave_unresolved := false
	for hazard in pieces(arena, Fixture.CLEAVE):
		cleave_unresolved = cleave_unresolved or (int(hazard.get("phase")) < H_FADING and not bool(hazard.get("evicted")))
	var fresh := not furrows.is_empty()
	for hazard in furrows:
		var view := view_of(hazard)
		fresh = fresh and view != null and int(hazard.get("phase")) == H_WARNING and view.ground_phase == Art.PHASE_WARNING \
			and view.ground_stage == 0 and float(hazard.get("phase_time")) < 0.05 and view.drawn_instances == 0
	check(started and seen and fresh and not cleave_unresolved and not bool(overlap[0]) and bool(boss.get("combo_active")),
		"%s combo: the combo furrow appears only after the cleave left WARNING / ACTIVE, every piece a FRESH full warning (stage 0); never two hurting pieces" % tag)
	await capture("combo-furrow-fresh-%s" % tag, size_value, "phase 2: the combo DEATH FURROW's fresh warning right after the cleave's harmless remnant")
	await ground_proof(arena, pick_piece(arena, furrows, H_WARNING), GROUND_DANGER, "combo-furrow-fresh-%s" % tag)
	var remnant := pick_piece(arena, pieces(arena, Fixture.CLEAVE), H_FADING)
	if remnant != null:
		await ground_proof(arena, remnant, GROUND_HARMLESS, "combo-cleave-remnant-%s" % tag)
	check_clock("%s combo" % tag)


# --------------------------------------------------------------- combined --

func _combined(size_value: Vector2i, tag: String) -> void:
	# A real ring beside two active poison puddles (requested at the ring's
	# real WINDUP entry), player, Cure and Shard.
	var arena: Node = await new_arena(9805)
	var boss := await summon_subject(arena)
	check(boss != null, "%s combined: a real director hunter" % tag)
	if boss == null:
		return
	var camera: Camera3D = arena.camera
	var hero: Node3D = arena.player
	var puddle := (load(BLOATED) as EnemyDefinition).death_hazard
	var started := await force(arena, boss, Fixture.RING, Fixture.RING_RANGE, Fixture.RING_BEARING)
	var accepted := 0
	accepted += 1 if arena.hazards.request_hazard(puddle, hero.global_position + Vector3(-2.0, 0.0, -4.0)) else 0
	accepted += 1 if arena.hazards.request_hazard(puddle, hero.global_position + Vector3(-3.5, 0.0, 3.0)) else 0
	arena.hazards.flush_now()
	var poison_active := func() -> int:
		var count := 0
		for hazard: Node in arena.hazards.get_children():
			if not hazard.is_queued_for_deletion() and (hazard.get("definition") as HazardDefinition).id == puddle.id \
					and bool(hazard.call("can_infect")):
				count += 1
		return count
	var risen := func() -> bool:
		for hazard in pieces(arena, Fixture.RING):
			if int(hazard.get("phase")) == H_ACTIVE and view_of(hazard).upright_step >= 1:
				return true
		return false
	await step_until(func() -> bool: return int(poison_active.call()) == 2 and bool(risen.call()), 240)
	var cure: Node3D = arena.cures.spawn_cure(hero.global_position + Vector3(1.6, 0.0, -1.2), false)
	var shard_id: int = arena.shards.drop(hero.global_position + Vector3(1.6, 0.0, 1.2), 6)
	var shard: Dictionary = arena.shards.model.get_record(shard_id)
	_refresh_all()
	var list := pieces(arena, Fixture.RING)
	print("info: %s combined accepted=%d poison_active=%d ring_active=%s nodes=%d state=%s" % [tag, accepted, int(poison_active.call()),
		str(bool(risen.call())), arena.hazards.get_child_count(), state_name(boss)])
	check(started and accepted == 2 and int(poison_active.call()) == 2 and bool(risen.call()) and views_follow_field(list)
		and arena.hazards.get_child_count() <= 12 and cure != null and on_screen(camera, hero.global_position)
		and on_screen(camera, cure.global_position) and not shard.is_empty(),
		"%s combined: an ACTIVE burial ring beside two ACTIVE poison puddles within the real caps; player / Cure / Shard present" % tag)
	await capture("combined-ring-poison-%s" % tag, size_value, "BURIAL RING rising beside active poison (requested at the real WINDUP entry), player, Cure, Shard")
	await ground_proof(arena, pick_piece(arena, list, H_ACTIVE), GROUND_DANGER, "combined-ring-poison-%s" % tag)
	await untouched_proof(arena, grounds_of(list), ring_free_samples(arena, boss), "combined-ring-poison-%s" % tag,
		"gap corridors and free annuli")
	check_clock("%s combined" % tag)


# --------------------------------------------------------------- sequence --

func _sequence(size_value: Vector2i) -> void:
	var arena: Node = await new_arena(9806)
	var boss := await summon_subject(arena)
	if boss == null:
		check(false, "sequence: a real director hunter")
		return
	var captures_before := captures
	var gaps_ok := true
	var started := await force(arena, boss, Fixture.CLEAVE, Fixture.CLEAVE_RANGE, Fixture.CLEAVE_BEARING)
	var cleave_phases := {}
	var previous := {}
	for index in range(CLEAVE_FRAMES):
		var now := clocks()
		if not previous.is_empty() and not now.is_empty():
			var want := float(SEQUENCE_STEPS) / float(Engine.physics_ticks_per_second)
			gaps_ok = gaps_ok and absf(float(now["physics_s"]) - float(previous["physics_s"]) - want) <= CLOCK_TOLERANCE \
				and absf(float(now["process_s"]) - float(previous["process_s"]) - want) <= CLOCK_TOLERANCE
		previous = now
		for hazard in pieces(arena, Fixture.CLEAVE):
			cleave_phases[view_of(hazard).ground_phase] = true
		await capture("seq-cleave-%03d" % index, size_value, "every 5 physics steps (12 fps, measured): cleave WARNING -> ACTIVE sickles -> harmless remnant",
			{"state": state_name(boss)})
		await step(SEQUENCE_STEPS)
	check(started and cleave_phases.has(Art.PHASE_WARNING) and cleave_phases.has(Art.PHASE_ACTIVE) and cleave_phases.has(Art.PHASE_FADING),
		"sequence: the cleave view went WARNING -> ACTIVE -> FADING (%s)" % str(cleave_phases.keys()))
	await until_state(boss, S_APPROACH, 600)
	started = await force(arena, boss, Fixture.RING, Fixture.RING_RANGE, Fixture.RING_BEARING)
	var ring_phases := {}
	previous = {}
	for index in range(RING_FRAMES):
		var now := clocks()
		if not previous.is_empty() and not now.is_empty():
			var want := float(SEQUENCE_STEPS) / float(Engine.physics_ticks_per_second)
			gaps_ok = gaps_ok and absf(float(now["physics_s"]) - float(previous["physics_s"]) - want) <= CLOCK_TOLERANCE \
				and absf(float(now["process_s"]) - float(previous["process_s"]) - want) <= CLOCK_TOLERANCE
		previous = now
		for hazard in pieces(arena, Fixture.RING):
			ring_phases[view_of(hazard).ground_phase] = true
		await capture("seq-ring-%03d" % index, size_value, "every 5 physics steps: ring WARNING -> staggered rises -> collapse",
			{"state": state_name(boss)})
		await step(SEQUENCE_STEPS)
	check(started and ring_phases.has(Art.PHASE_WARNING) and ring_phases.has(Art.PHASE_ACTIVE) and ring_phases.has(Art.PHASE_FADING),
		"sequence: the arc views went WARNING -> ACTIVE -> FADING (%s)" % str(ring_phases.keys()))
	check(gaps_ok and (not rendering() or captures - captures_before == CLEAVE_FRAMES + RING_FRAMES),
		"sequence: consecutive frames are exactly %d steps apart on both clocks; all %d frames written (%d)"
		% [SEQUENCE_STEPS, CLEAVE_FRAMES + RING_FRAMES, captures - captures_before])
	check_clock("sequence")


# ------------------------------------------------------------- far origin --

func _far_origin(size_value: Vector2i) -> void:
	for file_name: String in FAR_TARGETS:
		var target_point: Vector3 = FAR_TARGETS[file_name]
		var arena: Node = await new_arena(9807)
		var boss := await summon_subject(arena)
		if boss == null:
			check(false, "%s: a real director hunter" % file_name)
			continue
		# The hunter follows by its REAL leash relocation (burrow, director
		# warning near the player, emerge_at); debug placement of the player only.
		var hero: Node3D = arena.player
		hero.global_position = Vector3(target_point.x, hero.global_position.y, target_point.z)
		hero.set("velocity", Vector3.ZERO)
		var near_target := func() -> bool:
			if state_of(boss) != S_EMERGE:
				return false
			return Vector2(boss.global_position.x - target_point.x, boss.global_position.z - target_point.z).length() < 60.0
		var emerged := await step_until(near_target, 1200)
		var started := false
		if emerged:
			started = await force(arena, boss, Fixture.RING, Fixture.RING_RANGE, Fixture.RING_BEARING)
		var feet := boss.global_position
		check(started and (absf(feet.x) > OLD_CULL_EXTENT or absf(feet.z) > OLD_CULL_EXTENT),
			"%s: the hunter really relocated beside the far player (%s) and committed a ring there" % [file_name, str(feet)])
		var far_risen := func() -> bool:
			for arc in pieces(arena, Fixture.RING):
				if int(arc.get("phase")) == H_ACTIVE and view_of(arc).upright_step >= 1:
					return true
			return false
		await step_until(far_risen, 200)
		_refresh_all()
		var list := pieces(arena, Fixture.RING)
		var views: Array[MultiMeshInstance3D] = []
		for hazard in list:
			views.append(view_of(hazard).view_node())
		var corners := _corners_inside(views)
		check(rendering() and int(corners[0]) >= 4 and int(corners[1]) == 0,
			"%s: every READ-BACK rib quad corner (%d) lies inside its view's local custom_aabb (%d outside)" % [file_name,
			int(corners[0]), int(corners[1])])
		var enclosed := not list.is_empty()
		for hazard in list:
			var piece: HazardShape = hazard.get("shape")
			var ground := view_of(hazard).ground_node()
			var node_box := ground.global_transform * ground.get_aabb()
			for sample in range(24):
				var share := float(sample) / 23.0
				var angle := piece.start_angle + piece.sweep * share
				for radius: float in [piece.inner_radius, (piece.inner_radius + piece.outer_radius) * 0.5, piece.outer_radius]:
					var edge := piece_world(hazard, Vector2(cos(angle), sin(angle)) * radius)
					enclosed = enclosed and node_box.grow(0.001).has_point(Vector3(edge.x, node_box.get_center().y, edge.z))
		check(enclosed, "%s: every arc ground node's bounds enclose its exact band far from the origin" % file_name)
		await capture(file_name, size_value, "debug placement of the player beyond +-2048 m; the hunter followed by a real relocation; a real ring rising",
			{"hunter": str(feet)})
		await ground_proof(arena, pick_piece(arena, list, H_ACTIVE), GROUND_DANGER, file_name)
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
	var arena: Node = await new_arena(9808)
	var boss := await summon_subject(arena)
	if boss == null:
		check(false, "load: a real director hunter")
		return
	var hero: Node3D = arena.player
	var pulse := load(PULSE) as HazardDefinition
	var puddle := (load(BLOATED) as EnemyDefinition).death_hazard
	var staged := {"cleave_frames": 0, "furrow_frames": 0, "ring_frames": 0, "combo_frames": 0, "phase2_at_s": -1.0,
		"combo_at_s": -1.0}
	paused = false
	var frame_usec := PackedInt64Array()
	var peaks := {"draw_calls": 0, "views": 0, "sickles": 0, "spikes": 0, "ribs": 0, "view_drawn": 0, "hazards": 0,
		"live_poison": 0, "dropped_anchors": 0, "culled_uprights": 0}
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
		if is_instance_valid(boss) and state_of(boss) == S_APPROACH:
			# STAGED DECISIONS (see the header): only the player's range / bearing,
			# the preferred pattern and one phase-2 hit; every other gate is real.
			var planned: Dictionary = boss.get("attacks_planned")
			if int(planned.get(String(Fixture.CLEAVE), 0)) == 0:
				staged["cleave_frames"] = int(staged["cleave_frames"]) + 1
				Fixture.prepare(arena, boss, Fixture.CLEAVE, Fixture.CLEAVE_RANGE, Fixture.CLEAVE_BEARING)
			elif int(planned.get(String(Fixture.FURROW), 0)) == 0:
				staged["furrow_frames"] = int(staged["furrow_frames"]) + 1
				Fixture.prepare(arena, boss, Fixture.FURROW, Fixture.FURROW_RANGE, Fixture.FURROW_BEARING)
			elif int(planned.get(String(Fixture.RING), 0)) == 0:
				staged["ring_frames"] = int(staged["ring_frames"]) + 1
				Fixture.prepare(arena, boss, Fixture.RING, Fixture.RING_RANGE, Fixture.RING_BEARING)
			elif not bool(boss.call("is_phase2")):
				if float(staged["phase2_at_s"]) < 0.0:
					staged["phase2_at_s"] = snappedf(elapsed, 0.01)
					Fixture.enter_phase2(boss)
			elif int(boss.get("combos_started")) == 0:
				staged["combo_frames"] = int(staged["combo_frames"]) + 1
				Fixture.prepare(arena, boss, Fixture.CLEAVE, Fixture.CLEAVE_RANGE, Fixture.CLEAVE_BEARING)
		if is_instance_valid(boss) and float(staged["combo_at_s"]) < 0.0 and int(boss.get("combos_started")) > 0:
			staged["combo_at_s"] = snappedf(elapsed, 0.01)
		if elapsed >= next_hazard:
			next_hazard += 2.5
			var center := hero.global_position + Vector3(-7.0, 0.0, 6.0)
			for index in range(3):
				var angle := TAU * float(index) / 3.0 + elapsed
				arena.hazards.request_hazard(pulse, center + Vector3(cos(angle), 0.0, sin(angle)) * 3.0)
			for index in range(2):
				arena.hazards.request_hazard(puddle, hero.global_position + Vector3(6.0 + 2.0 * float(index), 0.0, -4.0 + elapsed * 0.1))
		var kinds := {}
		var view_count := 0
		var view_drawn := 0
		var dropped := 0
		var culled := 0
		for node: Node in get_nodes_in_group(PursuerView.GROUP):
			var view := node as PursuerView
			view_count += 1
			view_drawn = maxi(view_drawn, view.drawn_instances)
			dropped += view.anchors_dropped()
			culled += view.culled_uprights
			var drawn_kinds := record_kinds(view)
			for kind: Variant in drawn_kinds:
				kinds[kind] = int(kinds.get(kind, 0)) + int(drawn_kinds[kind])
		var live_poison := 0
		for hazard: Node in arena.hazards.get_children():
			if hazard.is_queued_for_deletion() or not bool(hazard.call("is_live")):
				continue
			live_poison += 1 if (hazard.get("definition") as HazardDefinition).id == puddle.id else 0
		peaks["draw_calls"] = maxi(int(peaks["draw_calls"]), int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)))
		peaks["views"] = maxi(int(peaks["views"]), view_count)
		peaks["sickles"] = maxi(int(peaks["sickles"]), int(kinds.get(Art.Kind.SICKLE, 0)))
		peaks["spikes"] = maxi(int(peaks["spikes"]), int(kinds.get(Art.Kind.SPIKE, 0)))
		peaks["ribs"] = maxi(int(peaks["ribs"]), int(kinds.get(Art.Kind.RIB, 0)))
		peaks["view_drawn"] = maxi(int(peaks["view_drawn"]), view_drawn)
		peaks["hazards"] = maxi(int(peaks["hazards"]), arena.hazards.get_child_count())
		peaks["live_poison"] = maxi(int(peaks["live_poison"]), live_poison)
		peaks["dropped_anchors"] = maxi(int(peaks["dropped_anchors"]), dropped)
		peaks["culled_uprights"] = maxi(int(peaks["culled_uprights"]), culled)
	paused = true
	var sorted := frame_usec.duplicate()
	sorted.sort()
	var count := sorted.size()
	var attacks: Dictionary = boss.get("attacks_planned") if is_instance_valid(boss) else {}
	var combos := int(boss.get("combos_started")) if is_instance_valid(boss) else 0
	var phase2 := bool(boss.call("is_phase2")) if is_instance_valid(boss) else false
	var p50 := float(sorted[count >> 1]) / 1000.0 if count > 0 else 0.0
	var p95 := float(sorted[mini(count - 1, int(count * 0.95))]) / 1000.0 if count > 0 else 0.0
	var p99 := float(sorted[mini(count - 1, int(count * 0.99))]) / 1000.0 if count > 0 else 0.0
	print("info: load %.1f s frames=%d p50=%.2f ms p95=%.2f ms p99=%.2f ms peaks=%s attacks=%s combos=%d phase2=%s renderer=%s adapter=%s cpu=%s (MACHINE-DEPENDENT INFORMATION, not an FPS promise)"
		% [elapsed, count, p50, p95, p99, str(peaks), str(attacks), combos, str(phase2), RenderingServer.get_current_rendering_method(),
		RenderingServer.get_video_adapter_name(), OS.get_processor_name()])
	print("info: load staging (fixture) %s (wall clock, information)" % str(staged))
	manifest.append({"load": {"seconds": elapsed, "frames": count, "p50_ms": p50, "p95_ms": p95, "p99_ms": p99, "peaks": peaks,
		"attacks": attacks, "combos": combos, "phase2": phase2, "staging": staged, "renderer": RenderingServer.get_current_rendering_method(),
		"machine": {"adapter": RenderingServer.get_video_adapter_name(), "vendor": RenderingServer.get_video_adapter_vendor(),
			"cpu": OS.get_processor_name(), "threads": OS.get_processor_count()},
		"caps": {"hazard_nodes": 12, "poison": 6, "upright_per_piece": PursuerView.MAX_UPRIGHT},
		"note": "machine-dependent information, not an FPS promise; dropped_anchors / culled_uprights = decoration only"}})
	check(count > 10 and is_instance_valid(boss) and attacks.size() >= 1, "the load case ran (%d frames) with real Pursuer attacks %s" % [count, str(attacks)])
	check(int(attacks.get(String(Fixture.CLEAVE), 0)) >= 1 and int(attacks.get(String(Fixture.FURROW), 0)) >= 1
		and int(attacks.get(String(Fixture.RING), 0)) >= 1 and phase2 and combos >= 1 and int(peaks["sickles"]) >= 1
		and int(peaks["spikes"]) >= 1 and int(peaks["ribs"]) >= 1,
		"the staged load exercised a real cleave, furrow and ring, phase 2 and a real combo (%s, combos %d) with sickle %d / spike %d / rib %d occupancy"
		% [str(attacks), combos, int(peaks["sickles"]), int(peaks["spikes"]), int(peaks["ribs"])])
	check(int(peaks["hazards"]) <= 12 and int(peaks["live_poison"]) <= 6, "the 12-node cap and the 6 poison kind cap held (%s)" % str(peaks))
	check(int(peaks["view_drawn"]) <= PursuerView.MAX_UPRIGHT and int(peaks["views"]) <= 12,
		"every piece view stayed within its fixed %d-slot budget; at most 12 piece views (one per hazard node)" % PursuerView.MAX_UPRIGHT)
	arena.hazards.clear_all()
	await frames(2)
	check(get_nodes_in_group(PursuerView.GROUP).is_empty(), "clearing the field frees every Pursuer piece view with its hazard")
	check(int(clock_audit["warmup_unmeasured"]) == 0, "no pre-subject warmup step was unmeasured")


func _write_manifest() -> void:
	var path := out_file("manifest.json")
	if path.is_empty():
		return
	var handle := FileAccess.open(path, FileAccess.WRITE)
	if handle == null:
		print("info: could not write ", path)
		return
	handle.store_string(JSON.stringify({"generator": "tests/visual/pursuer_pixel_visual.gd",
		"notes": ["Stills are taken with the tree paused; time advanced only through real physics steps (step(n), audited against the hunter's physics clock, Arena.elapsed_time and every live piece's HazardField age; run with --fixed-fps 60 --max-fps 60).",
			"Every hunter arrived through the real BossDirector hunter slot (tests/support/pursuer_fixture.gd); state, every piece's field phase, its exact uniforms and the look each view holds were asserted before each PNG.",
			"Fixture staging: immune player, spawning off, the hunter's screen gate forced on, cooldown zeroed / on-screen clock aligned, patterns preferred through debug_next_pattern at legal ranges and the fixture's lower-right bearings, phase 2 by one real attributed hit, a bounded room passed through set_arena_bounds(), poison / Cure / Shard requested at the real WINDUP entry, proof subjects chosen geometrically before any proof, debug placement of the player far from the origin (the hunter follows by a real relocation).",
			"Load staging: on APPROACH frames the pattern is preferred at a legal range until one real cleave, furrow and ring were planned, then one phase-2 hit, then a cleave until one real combo started; the hunter itself decides with every other gate real.",
			"UI cover: samples under the real painted HUD rectangles (ui_cover_rects_physical per capture) are counted as ui and never judged by colour.",
			"Frame times and draw calls are machine-dependent information, not an FPS promise. Nobody has judged these images in this package."],
		"clock_audit": clock_audit, "clock_mismatches": clock_failures, "captures": manifest}, "  "))
	handle.close()
