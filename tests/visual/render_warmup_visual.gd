extends SceneTree

# ---------------------------------------------------------------------------
# RENDER WARMUP VISUAL (real renderer required; docs/ARCHITECTURE.md, "Run entry and render preparation").
# Drives the PRODUCTION run entry (scenes/ui/menus/run_loading.tscn) in a
# fresh process and asserts:
#   prepare     the loading phase shows its feedback, every staged first-boss
#               state reached the renderer (per-state staging-viewport render
#               info: draws >= HOLD_DRAWS, objects > 0, draw calls > 0), the
#               cache is marked and retains the staged materials, exactly one
#               arena follows; then the REAL first boss (Endless, early
#               debug_force_event, spawning off, fixture immunity, XP 0, no
#               attacks) reaches WINDUP and its lane Shader and glowing skin
#               variant are ones the preparation retained. Pipeline counter
#               deltas around spawn/WINDUP are printed as `info:` only.
#   reuse       Title -> loading again is REUSED (no staging, no feedback);
#               Restart reloads the arena without a loading scene.
#   cancel      after invalidate(), Back during preparation returns to the
#               Character Select once, frees the staging, creates no arena and
#               leaves the cache unprepared; Play then prepares again.
#   invalidate  a different host AA setting is not prepared; restoring it is.
# No PNG, no --fixed-fps, no time scale. Timing numbers are information for
# the reviewer, never asserted.
#
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/render_warmup_visual.gd
#   (repeat with --rendering-method gl_compatibility)
# Prints "RENDER WARMUP VISUAL checks=N failures=0 sections=4/4". Headless it
# prints "RENDER WARMUP VISUAL UNSUPPORTED" and exits 2.
# ---------------------------------------------------------------------------

const RenderWarmup := preload("res://scripts/presentation/render_warmup.gd")
const SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const LOADING_SCENE := "res://scenes/ui/menus/run_loading.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"prepare": 13, "reuse": 8, "cancel": 8, "invalidate": 3}
const S_WINDUP := 2

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var added_loading := 0
var added_arena := 0


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin(name_value: String) -> void:
	section = name_value
	section_counts[name_value] = int(section_counts.get(name_value, 0))
	print("SECTION ", name_value)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	_run_suite.call_deferred()


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _on_node_added(node: Node) -> void:
	if node.get_parent() != root:
		return
	if node.scene_file_path == LOADING_SCENE:
		added_loading += 1
	elif node.scene_file_path == ARENA_SCENE:
		added_arena += 1


func _run_suite() -> void:
	if not RenderWarmup.support_problem().is_empty():
		print("RENDER WARMUP VISUAL UNSUPPORTED: a real renderer is required (", RenderWarmup.support_problem(), ")")
		print("RENDER WARMUP VISUAL checks=0 failures=1 sections=0/%d" % SECTION_MINIMUMS.size())
		quit(2)
		return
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
	DisplayServer.window_set_size(Vector2i(1280, 720))
	root.size = Vector2i(1280, 720)
	node_added.connect(_on_node_added)
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	await _section_prepare()
	await _section_reuse()
	await _section_cancel()
	await _section_invalidate()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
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
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count < int(SECTION_MINIMUMS[name_value]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
		else:
			complete += 1
	print("RENDER WARMUP VISUAL checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _enter_loading() -> Node:
	# The production run-entry scene; returns it once it is current.
	check(change_scene_to_file(LOADING_SCENE) == OK, "the loading scene opens")
	for index in range(10):
		await process_frame
		if current_scene != null and current_scene.scene_file_path == LOADING_SCENE:
			return current_scene
	return null


func _wait_for_arena(limit: int) -> Node:
	for index in range(limit):
		if current_scene != null and current_scene.scene_file_path == ARENA_SCENE:
			await frames(4)
			return current_scene
		await process_frame
	return null


func _leave_to_title(arena: Node) -> void:
	if arena != null and is_instance_valid(arena) and arena.has_method(&"leave_paused_run"):
		arena.toggle_pause()
		arena.leave_paused_run(false)
	else:
		change_scene_to_file(TITLE_SCENE)
	await frames(6)


func _retained() -> Array[Material]:
	# The process cache's retained materials (read-only inspection).
	return RenderWarmup._retained


# ---------------------------------------------------------------- prepare --

func _section_prepare() -> void:
	begin("prepare")
	check(not RenderWarmup.is_prepared(root), "a fresh process is not prepared")
	added_loading = 0
	added_arena = 0
	var loading := await _enter_loading()
	check(loading != null and bool(loading.get(&"feedback").visible) and loading.get(&"warmup").is_running(),
		"the loading phase shows its feedback while preparing")
	var arena := await _wait_for_arena(1800)
	var report: Dictionary = RenderWarmup.last_report
	check(String(report.get("status", "")) == "PREPARED", "the preparation completed (%s)" % report.get("status", ""))
	var states: Array = report.get("states", [])
	check(states.size() == RenderWarmup.STATES.size(), "every first-boss state was staged (%d)" % states.size())
	var reached := true
	for entry: Dictionary in states:
		var ok := int(entry.get("draws", 0)) >= RenderWarmup.HOLD_DRAWS and int(entry.get("objects", 0)) > 0 \
			and int(entry.get("draw_calls", 0)) > 0
		reached = reached and ok
		print("info: state=%s draws=%d frames=%d wall_ms=%.3f objects=%d primitives=%d draw_calls=%d pipelines=%s" % [
			entry.get("state"), int(entry.get("draws", 0)), int(entry.get("frames", 0)), float(entry.get("wall_ms", 0.0)),
			int(entry.get("objects", 0)), int(entry.get("primitives", 0)), int(entry.get("draw_calls", 0)),
			JSON.stringify(entry.get("pipelines", {}))])
	check(reached, "every staged state reached the renderer (draws, objects and draw calls in the staging viewport)")
	print("info: warmup status=%s wall_ms=%.3f frames=%d pipelines_delta=%s retained=%d renderer=%s" % [
		report.get("status", ""), float(report.get("wall_ms", 0.0)), int(report.get("frames", 0)),
		JSON.stringify(report.get("pipelines_delta", {})), int(report.get("retained_materials", 0)), report.get("renderer", "")])
	check(RenderWarmup.is_prepared(root) and RenderWarmup.retained_count() > 0, "the cache is marked and retains materials")
	var has_shader := false
	var glow := false
	var plain := false
	for material: Material in _retained():
		has_shader = has_shader or material is ShaderMaterial
		if material is StandardMaterial3D:
			glow = glow or (material as StandardMaterial3D).emission_enabled
			plain = plain or not (material as StandardMaterial3D).emission_enabled
	check(has_shader and glow and plain, "retained: custom shader materials and both skin emission layers")
	check(added_loading == 1 and added_arena == 1 and arena != null, "exactly one loading scene and one arena")
	if arena == null:
		return
	# The REAL first boss of this run (fixture as in the hitch profile).
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	(arena.director as Node).enemy_spawned.connect(func(enemy: Node3D) -> void: enemy.set("xp_reward_override", 0))
	var start := RenderWarmup.pipeline_counters()
	arena.bosses.debug_force_event(float(arena.elapsed_time))
	var boss: Node3D = null
	var spawn_counters := {}
	var windup_counters := {}
	var limit := float(arena.elapsed_time) + 15.0
	while is_instance_valid(arena) and float(arena.elapsed_time) < limit:
		await process_frame
		var live: Node3D = arena.bosses.get_boss()
		if live != null and boss == null:
			boss = live
			spawn_counters = RenderWarmup.pipeline_counters()
		if boss != null and is_instance_valid(boss) and int(boss.get("state")) == S_WINDUP:
			windup_counters = RenderWarmup.pipeline_counters()
			break
	check(boss != null, "the genuine first boss spawned")
	check(not windup_counters.is_empty(), "the genuine first boss reached WINDUP")
	print("info: active pipelines start->spawn=%s spawn->windup=%s" % [
		JSON.stringify(RenderWarmup.pipeline_delta(start, spawn_counters)),
		JSON.stringify(RenderWarmup.pipeline_delta(spawn_counters, windup_counters))])
	if boss == null or windup_counters.is_empty():
		return
	await frames(3)
	var lane_shader: Shader = null
	var fx: Variant = boss.get("pixel_fx")
	if fx != null:
		var lane := (fx as Node).call(&"lane_node") as MeshInstance3D
		if lane != null and lane.material_override is ShaderMaterial:
			lane_shader = (lane.material_override as ShaderMaterial).shader
	var shared_lane := false
	for material: Material in _retained():
		if material is ShaderMaterial and (material as ShaderMaterial).shader == lane_shader and lane_shader != null:
			shared_lane = true
	check(shared_lane, "the live boss lane uses a Shader the preparation retained")
	var skin := boss.get("hit_material") as StandardMaterial3D
	var matching := false
	for material: Material in _retained():
		if material is StandardMaterial3D and skin != null:
			var kept := material as StandardMaterial3D
			matching = matching or (kept.emission_enabled == skin.emission_enabled and kept.shading_mode == skin.shading_mode
				and kept.transparency == skin.transparency and kept.cull_mode == skin.cull_mode)
	check(skin != null and skin.emission_enabled and matching,
		"the live WINDUP skin variant (emission on) matches a retained material key")
	await _leave_to_title(arena)


# ------------------------------------------------------------------ reuse --

func _section_reuse() -> void:
	begin("reuse")
	var builds := int(RenderWarmup.staging_builds)
	var reused := int(RenderWarmup.sessions_reused)
	added_loading = 0
	added_arena = 0
	var loading := await _enter_loading()
	var hidden := loading == null or not bool(loading.get(&"feedback").visible)
	var arena := await _wait_for_arena(30)
	check(String(RenderWarmup.last_report.get("status", "")) == "REUSED", "a second run entry reuses the preparation")
	check(int(RenderWarmup.staging_builds) == builds and int(RenderWarmup.sessions_reused) == reused + 1,
		"no staging was built for the reuse")
	check(hidden, "no loading feedback is shown when reusing")
	check(arena != null and added_arena == 1 and added_loading == 1, "the run starts once")
	if arena == null:
		return
	arena.director.spawning_enabled = false
	added_loading = 0
	added_arena = 0
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	check(added_arena == 1 and added_loading == 0, "Restart reloads the arena without the loading scene")
	check(RenderWarmup.is_prepared(root), "the cache survives Restart")
	check(int(RenderWarmup.staging_builds) == builds, "Restart builds no staging")
	await _leave_to_title(current_scene)


# ----------------------------------------------------------------- cancel --

func _section_cancel() -> void:
	begin("cancel")
	RenderWarmup.invalidate()
	check(not RenderWarmup.is_prepared(root) and RenderWarmup.retained_count() == 0, "invalidate() drops the cache")
	var cleanups := int(RenderWarmup.staging_cleanups)
	added_loading = 0
	added_arena = 0
	var loading := await _enter_loading()
	var running: bool = loading != null and bool(loading.get(&"warmup").is_running())
	check(running, "an invalidated cache prepares again")
	if not running:
		return
	check(bool(loading.call(&"cancel_to_selection")), "Back during preparation is accepted")
	await frames(6)
	check(current_scene != null and current_scene.scene_file_path == SELECT_SCENE and added_arena == 0,
		"cancel returns to the Character Select without creating a run")
	check(String(RenderWarmup.last_report.get("status", "")) == "CANCELLED" and not RenderWarmup.is_prepared(root),
		"a cancelled preparation leaves the cache unprepared")
	check(int(RenderWarmup.staging_cleanups) == cleanups + 1, "the cancelled staging was freed exactly once")
	current_scene._play()
	var arena := await _wait_for_arena(1800)
	check(arena != null and String(RenderWarmup.last_report.get("status", "")) == "PREPARED" and RenderWarmup.is_prepared(root),
		"Play after a cancel prepares and starts the run")
	await _leave_to_title(arena)


# ------------------------------------------------------------- invalidate --

func _section_invalidate() -> void:
	begin("invalidate")
	check(RenderWarmup.is_prepared(root), "prepared before the setting change")
	var saved := root.msaa_3d
	root.msaa_3d = Viewport.MSAA_2X if saved != Viewport.MSAA_2X else Viewport.MSAA_4X
	await frames(2)
	check(not RenderWarmup.is_prepared(root), "a different anti-aliasing setting is not prepared")
	root.msaa_3d = saved
	await frames(2)
	check(RenderWarmup.is_prepared(root), "restoring the setting matches the cache again")
