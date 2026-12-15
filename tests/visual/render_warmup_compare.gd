extends SceneTree

# ---------------------------------------------------------------------------
# RENDER WARMUP COMPARE: rendered first-use A/B audit harness
# (docs/ARCHITECTURE.md, "Run entry and render preparation"). Run ONE fresh process per mode; the render
# cache is process-local, so baseline and candidate must never share a
# process.
#
#   --mode=baseline   preparation DISABLED by this explicit audit entry only
#                     (production has no switch); arenas start directly.
#   --mode=candidate  the production RenderWarmup session runs first (the same
#                     session/cache the run-entry loading scene uses), its
#                     wall time, frames and pipeline counters are recorded
#                     SEPARATELY, then the identical arenas start.
# Both modes then run --cases (default 3) fresh Endless arenas with the same
# seeds: the REAL scheduled first boss made due at once by debug_force_event
# (mode 0 is the valid Endless fixture; Survival's authored plan ignores it),
# ordinary spawning off, fixture immunity, XP 0, no player attacks, no
# Ultimate, for --seconds (default 9) of active arena time. Per process frame:
# arena time, wall ms, boss state and the five pipeline counters. Real time
# with vsync off; NO --fixed-fps, NO time scale, NO PNG / read-back.
# Output: <out>/render-warmup-<mode>.json and one summary line per case:
#   RENDER WARMUP COMPARE mode=.. case=.. max_ms=.. spawn_gap_ms=..
#     windup_gap_ms=.. over50=.. surface_active=.. specialization_active=..
# Exit 0 when every case saw the boss spawn and its first WINDUP.
#
#   <godot.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/render_warmup_compare.gd -- --mode=baseline --out=<abs folder>
#   <godot.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/render_warmup_compare.gd -- --mode=candidate --out=<abs folder>
# Use a non-console executable when external process samplers need the real
# engine PID. The numbers are measurements, never assertions of a fix.
# ---------------------------------------------------------------------------

const RenderWarmup := preload("res://scripts/presentation/render_warmup.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const S_WINDUP := 2
const SEED := 7319
const WINDOW_MS := 500.0

var mode := "baseline"
var folder := ""
var cases := 3
var seconds := 9.0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node


func _initialize() -> void:
	_run.call_deferred()


func frames(count: int) -> void:
	for index in range(count):
		await process_frame


func _run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--mode="):
			mode = argument.trim_prefix("--mode=")
		elif argument.begins_with("--out="):
			folder = argument.trim_prefix("--out=")
		elif argument.begins_with("--cases="):
			cases = clampi(int(argument.trim_prefix("--cases=")), 1, 10)
		elif argument.begins_with("--seconds="):
			seconds = clampf(float(argument.trim_prefix("--seconds=")), 3.0, 60.0)
	if mode != "baseline" and mode != "candidate":
		print("RENDER WARMUP COMPARE INVALID --mode=", mode)
		quit(2)
		return
	if not folder.is_absolute_path() or not RenderWarmup.support_problem().is_empty():
		print("RENDER WARMUP COMPARE UNSUPPORTED: needs --out=<absolute folder> and a real renderer (",
			RenderWarmup.support_problem(), ")")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(folder)
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	DisplayServer.window_set_size(Vector2i(1280, 720))
	root.size = Vector2i(1280, 720)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	await frames(10)
	var process_start := RenderWarmup.pipeline_counters()
	var warmup := {"status": "DISABLED_BY_AUDIT_ENTRY"}
	if mode == "candidate":
		warmup = await _prepare()
	var results: Array = []
	var all_ok := true
	for index in range(cases):
		var result: Dictionary = await _case(index)
		results.append(result)
		all_ok = all_ok and bool(result.get("boss_seen", false)) and bool(result.get("windup_seen", false))
		var summary: Dictionary = result.get("summary", {})
		print("RENDER WARMUP COMPARE mode=%s case=%d max_ms=%.3f spawn_gap_ms=%.3f windup_gap_ms=%.3f over50=%d surface_active=%d specialization_active=%d boss=%s windup=%s" % [
			mode, index, float(summary.get("max_ms", 0.0)), float(summary.get("spawn_gap_ms", 0.0)),
			float(summary.get("windup_gap_ms", 0.0)), int(summary.get("over50", 0)),
			int(summary.get("surface_active", 0)), int(summary.get("specialization_active", 0)),
			result.get("boss_seen", false), result.get("windup_seen", false)])
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	var output := {"mode": mode, "renderer": RenderingServer.get_current_rendering_method(),
		"driver": RenderingServer.get_current_rendering_driver_name(), "adapter": RenderingServer.get_video_adapter_name(),
		"pid": OS.get_process_id(), "seed": SEED, "seconds": seconds, "process_start_pipelines": process_start,
		"warmup": warmup, "cases": results,
		"staging": "Fresh Endless arenas in one process: real scheduled first boss due at once (debug_force_event), spawning off, fixture immunity, XP 0, no attacks/Ultimate/PNG, real time, vsync off. Warm-up (candidate only) measured before and separately from the active rows. Measurement only; not proof for historical hitches."}
	var file := FileAccess.open(folder.path_join("render-warmup-%s.json" % mode), FileAccess.WRITE)
	file.store_string(JSON.stringify(output))
	file.close()
	gp.end_debug_lease()
	gi.end_debug_lease()
	gl.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	print("RENDER WARMUP COMPARE DONE mode=%s cases=%d ok=%s" % [mode, cases, all_ok])
	quit(0 if all_ok else 1)


func _prepare() -> Dictionary:
	# The production session on the root viewport (what RunLoading runs).
	var holder := Node.new()
	holder.name = "AuditWarmupHolder"
	root.add_child(holder)
	var warm: Node = RenderWarmup.new()
	holder.add_child(warm)
	var gaps: Array[float] = []
	var previous := Time.get_ticks_usec()
	warm.call(&"start", root)
	while bool(warm.call(&"is_running")):
		await process_frame
		var now := Time.get_ticks_usec()
		gaps.append(float(now - previous) / 1000.0)
		previous = now
	await frames(2)
	holder.free()
	var report: Dictionary = RenderWarmup.last_report.duplicate(true)
	var worst := 0.0
	for gap in gaps:
		worst = maxf(worst, gap)
	report["loading_frame_ms"] = gaps
	report["loading_max_frame_ms"] = worst
	print("RENDER WARMUP COMPARE warmup status=%s wall_ms=%.3f frames=%d max_frame_ms=%.3f pipelines=%s" % [
		report.get("status", ""), float(report.get("wall_ms", 0.0)), int(report.get("frames", 0)), worst,
		JSON.stringify(report.get("pipelines_delta", {}))])
	return report


func _make_arena() -> Node:
	gp.end_debug_lease()
	gp.begin_debug_lease()
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, SEED)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	(arena.director as Node).enemy_spawned.connect(func(enemy: Node3D) -> void: enemy.set("xp_reward_override", 0))
	await frames(2)
	return arena


func _case(index: int) -> Dictionary:
	var arena: Node = await _make_arena()
	var start_counters := RenderWarmup.pipeline_counters()
	var start_usec := Time.get_ticks_usec()
	arena.bosses.debug_force_event(float(arena.elapsed_time))
	var end := float(arena.elapsed_time) + seconds
	var rows: Array = []
	var previous := Time.get_ticks_usec()
	var boss_seen := false
	var windup_seen := false
	var spawn_row := -1
	var windup_row := -1
	while is_instance_valid(arena) and float(arena.elapsed_time) < end:
		await process_frame
		var now := Time.get_ticks_usec()
		var boss: Node3D = arena.bosses.get_boss()
		var state := int(boss.get("state")) if boss != null else -1
		var counters := RenderWarmup.pipeline_counters()
		rows.append([float(arena.elapsed_time), float(now - previous) / 1000.0, state, counters["canvas"], counters["mesh"],
			counters["surface"], counters["draw"], counters["specialization"]])
		previous = now
		if boss != null and not boss_seen:
			boss_seen = true
			spawn_row = rows.size() - 1
		if state == S_WINDUP and not windup_seen:
			windup_seen = true
			windup_row = rows.size() - 1
	var end_counters := RenderWarmup.pipeline_counters()
	return {"case": index, "start_us": start_usec, "end_us": Time.get_ticks_usec(),
		"columns": ["arena_time", "wall_ms", "boss_state", "canvas", "mesh", "surface", "draw", "specialization"],
		"rows": rows, "boss_seen": boss_seen, "windup_seen": windup_seen,
		"spawn_row": spawn_row, "windup_row": windup_row,
		"summary": _summary(rows, spawn_row, windup_row, start_counters, end_counters)}


func _summary(rows: Array, spawn_row: int, windup_row: int, start_counters: Dictionary, end_counters: Dictionary) -> Dictionary:
	var max_ms := 0.0
	var over50 := 0
	var over100 := 0
	for row: Array in rows:
		max_ms = maxf(max_ms, float(row[1]))
		over50 += 1 if float(row[1]) > 50.0 else 0
		over100 += 1 if float(row[1]) > 100.0 else 0
	var delta := RenderWarmup.pipeline_delta(start_counters, end_counters)
	return {"frames": rows.size(), "max_ms": max_ms, "over50": over50, "over100": over100,
		"spawn_gap_ms": _window_max(rows, spawn_row), "windup_gap_ms": _window_max(rows, windup_row),
		"surface_active": int(delta["surface"]), "specialization_active": int(delta["specialization"]),
		"draw_active": int(delta["draw"]), "mesh_active": int(delta["mesh"]), "canvas_active": int(delta["canvas"])}


func _window_max(rows: Array, center: int) -> float:
	# The worst wall frame within WINDOW_MS of wall time around a row.
	if center < 0 or center >= rows.size():
		return 0.0
	var worst := float(rows[center][1])
	var spent := 0.0
	var index := center - 1
	while index >= 0 and spent < WINDOW_MS:
		spent += float(rows[index][1])
		worst = maxf(worst, float(rows[index][1]))
		index -= 1
	spent = 0.0
	index = center + 1
	while index < rows.size() and spent < WINDOW_MS:
		spent += float(rows[index][1])
		worst = maxf(worst, float(rows[index][1]))
		index += 1
	return worst
