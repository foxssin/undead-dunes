extends SceneTree

# ---------------------------------------------------------------------------
# RENDER WARMUP (headless-safe regression; docs/ARCHITECTURE.md "Run entry and render preparation").
# Covers the run-entry loading hook and the lifecycle of
# scripts/presentation/render_warmup.gd WITHOUT a renderer:
#   support    headless/dummy is UNSUPPORTED, the cache stays unprepared, the
#              cache key is stable and reflects the host AA setting.
#   entry      Character Select Play -> RunLoading -> Arena exactly once
#              (UNSUPPORTED forwards at once, no feedback shown); Restart
#              reloads the arena WITHOUT a loading scene; Title is reachable.
#   lifecycle  (the session's test seam allow_without_renderer: frames count
#              as draws, the cache is NEVER marked) every staged state is
#              recorded, finished() fires exactly once, staging and the
#              out-of-tree boss shell are freed exactly once; cancel and a
#              freed parent cancel once; a second start() is refused.
#   isolation  while staging: no node in the enemies / bosses / hazards groups,
#              no physics body in the staging tree, the shell never enters the
#              tree, the staging World3D is not the root's; no staged node is
#              owned from outside the staging tree; the material collector
#              runs at runtime and finds the live skin; an empty retention
#              set is refused.
#   effects    the global RNG sequence, GameAudio sfx/music counters,
#              RunSession selections, pause and time scale are unchanged.
# The REAL render preparation (states reaching the renderer, reuse, cancel
# through the loading scene, invalidation) is tests/visual/render_warmup_visual.gd.
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/render_warmup.gd
# Prints "RENDER WARMUP checks=N failures=0 sections=5/5"; exit 1 on failure.
# ---------------------------------------------------------------------------

const RenderWarmup := preload("res://scripts/presentation/render_warmup.gd")
const SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const LOADING_SCENE := "res://scenes/ui/menus/run_loading.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"support": 7, "entry": 9, "lifecycle": 18, "isolation": 7, "effects": 8}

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
var finished_count := 0
var last_finished: Dictionary = {}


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
	root.size = Vector2i(1280, 720)
	node_added.connect(_on_node_added)
	await _section_support()
	await _section_entry()
	await _section_lifecycle()
	await _section_isolation()
	await _section_effects()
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
	print("RENDER WARMUP checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- support --

func _section_support() -> void:
	begin("support")
	var headless := DisplayServer.get_name() == "headless"
	check(headless, "this suite runs headless (the rendered path is the visual suite)")
	check(not RenderWarmup.support_problem().is_empty(), "headless/dummy rendering is reported as unsupported")
	check(not RenderWarmup.is_prepared(root), "a fresh process is not prepared")
	var key := RenderWarmup.cache_key(root)
	check(key == RenderWarmup.cache_key(root) and key.begins_with(str(RenderWarmup.CONTENT_VERSION) + "|"),
		"the cache key is stable and versioned")
	var saved_msaa := root.msaa_3d
	root.msaa_3d = Viewport.MSAA_2X if saved_msaa != Viewport.MSAA_2X else Viewport.MSAA_4X
	check(RenderWarmup.cache_key(root) != key, "a different anti-aliasing setting yields a different cache key")
	root.msaa_3d = saved_msaa
	var holder := Node.new()
	root.add_child(holder)
	var probe: Node = RenderWarmup.new()
	holder.add_child(probe)
	var outcome: Array = []
	probe.finished.connect(func(result: Dictionary) -> void: outcome.append(result))
	var started := bool(probe.start(root))
	await frames(2)
	check(started and outcome.size() == 1 and String(outcome[0].get("status", "")) == "UNSUPPORTED",
		"a production session on a dummy renderer finishes UNSUPPORTED exactly once")
	check(probe.staging_viewport() == null and not RenderWarmup.is_prepared(root), "nothing was staged or cached")
	holder.free()


# ------------------------------------------------------------------ entry --

func _section_entry() -> void:
	begin("entry")
	gp.end_debug_lease()
	gp.begin_debug_lease()
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	check(change_scene_to_file(SELECT_SCENE) == OK, "character selection opens")
	await frames(4)
	var select: Node = current_scene
	added_loading = 0
	added_arena = 0
	var started_before := int(RenderWarmup.sessions_started)
	select._play()
	var reached := false
	for index in range(30):
		await process_frame
		if current_scene != null and current_scene.scene_file_path == ARENA_SCENE:
			reached = true
			break
	await frames(4)
	check(reached, "Play reaches the arena through the loading phase")
	check(added_loading == 1, "exactly one loading scene was entered (%d)" % added_loading)
	check(added_arena == 1, "exactly one arena was created (%d)" % added_arena)
	check(int(RenderWarmup.sessions_started) == started_before + 1, "the loading phase started exactly one session")
	check(String(RenderWarmup.last_report.get("status", "")) == "UNSUPPORTED", "headless entry is UNSUPPORTED, not prepared")
	var arena: Node = current_scene
	if arena == null or arena.scene_file_path != ARENA_SCENE:
		return
	arena.director.spawning_enabled = false
	added_loading = 0
	added_arena = 0
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	check(current_scene != null and current_scene.scene_file_path == ARENA_SCENE and added_arena == 1,
		"Restart reloads the arena once")
	check(added_loading == 0, "Restart never re-enters the loading scene")
	current_scene.toggle_pause()
	current_scene.leave_paused_run(false)
	await frames(6)
	check(not paused and current_scene != null and current_scene.scene_file_path == TITLE_SCENE, "Title is reachable afterwards")


# -------------------------------------------------------------- lifecycle --

func _seam_session(holder: Node) -> Node:
	var probe: Node = RenderWarmup.new()
	probe.set(&"allow_without_renderer", true)
	holder.add_child(probe)
	finished_count = 0
	last_finished = {}
	probe.finished.connect(func(result: Dictionary) -> void:
		finished_count += 1
		last_finished = result)
	probe.start(root)
	return probe


func _wait_done(probe: Node, limit: int = 240) -> void:
	for index in range(limit):
		if not bool(probe.call(&"is_running")):
			break
		await process_frame
	await frames(2)


func _section_lifecycle() -> void:
	begin("lifecycle")
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	var holder := Node.new()
	root.add_child(holder)
	var builds := int(RenderWarmup.staging_builds)
	var cleanups := int(RenderWarmup.staging_cleanups)
	var probe := _seam_session(holder)
	check(bool(probe.call(&"is_running")), "the seam session runs")
	check(not bool(probe.start(root)), "a second start() is refused")
	var staging: SubViewport = probe.call(&"staging_viewport")
	var shell: Node = probe.get(&"_shell")
	var shell_ref: WeakRef = weakref(shell)
	var staging_ref: WeakRef = weakref(staging)
	check(int(RenderWarmup.staging_builds) == builds + 1, "exactly one staging was built")
	await _wait_done(probe)
	var states: Array = last_finished.get("states", [])
	check(String(last_finished.get("status", "")) == "PREPARED", "the seam session completes every state")
	check(states.size() == RenderWarmup.STATES.size(), "one record per staged state (%d)" % states.size())
	var holds := true
	for entry: Dictionary in states:
		holds = holds and int(entry.get("draws", 0)) >= RenderWarmup.HOLD_DRAWS
	check(holds, "every state was held for at least HOLD_DRAWS draws")
	check(finished_count == 1, "finished() fired exactly once (%d)" % finished_count)
	check(int(RenderWarmup.staging_cleanups) == cleanups + 1, "the staging was cleaned up exactly once")
	check(staging_ref.get_ref() == null and shell_ref.get_ref() == null, "staging viewport and boss shell are freed")
	check(not RenderWarmup.is_prepared(root) and RenderWarmup.retained_count() == 0,
		"a session without a renderer never marks or retains the cache")
	check(get_nodes_in_group(&"abomination_pixel_fx").is_empty(), "no staged pixel presentation remains")
	await frames(3)
	check(finished_count == 1 and int(RenderWarmup.staging_cleanups) == cleanups + 1, "nothing fires or frees twice later")
	# Cancel mid-run.
	var cancels := int(RenderWarmup.sessions_cancelled)
	cleanups = int(RenderWarmup.staging_cleanups)
	probe = _seam_session(holder)
	await frames(1)
	probe.call(&"cancel")
	probe.call(&"cancel")
	await frames(2)
	check(String(last_finished.get("status", "")) == "CANCELLED" and finished_count == 1, "cancel finishes once as CANCELLED")
	check(int(RenderWarmup.sessions_cancelled) == cancels + 1, "a repeated cancel counts once")
	check(int(RenderWarmup.staging_cleanups) == cleanups + 1 and probe.call(&"staging_viewport") == null,
		"cancel frees the staging exactly once")
	# The owner leaves the tree mid-run (scene change, freed parent).
	cancels = int(RenderWarmup.sessions_cancelled)
	cleanups = int(RenderWarmup.staging_cleanups)
	probe = _seam_session(holder)
	shell_ref = weakref(probe.get(&"_shell"))
	await frames(1)
	holder.free()
	await frames(2)
	check(int(RenderWarmup.sessions_cancelled) == cancels + 1 and int(RenderWarmup.staging_cleanups) == cleanups + 1,
		"a freed owner cancels and cleans up exactly once")
	check(shell_ref.get_ref() == null, "the out-of-tree boss shell does not leak")
	check(not RenderWarmup.is_prepared(root), "cancelled sessions never mark the cache")


# -------------------------------------------------------------- isolation --

func _section_isolation() -> void:
	begin("isolation")
	var holder := Node.new()
	root.add_child(holder)
	var probe := _seam_session(holder)
	var staging: SubViewport = probe.call(&"staging_viewport")
	var shell: Node = probe.get(&"_shell")
	check(staging != null and staging.own_world_3d and staging.world_3d != root.world_3d,
		"the staging renders its own World3D")
	check(shell != null and not shell.is_inside_tree(), "the boss shell never enters the tree")
	var clean_groups := true
	var bodies := 0
	var stale_owners := 0
	var collected: Array = []
	var skin_retained := false
	var guard := 0
	while bool(probe.call(&"is_running")) and guard < 240:
		guard += 1
		clean_groups = clean_groups and get_nodes_in_group(&"enemies").is_empty() \
			and get_nodes_in_group(&"bosses").is_empty() and get_nodes_in_group(&"hazards").is_empty()
		if staging != null and is_instance_valid(staging):
			var pending: Array[Node] = []
			pending.append(staging)
			while not pending.is_empty():
				var node: Node = pending.pop_back()
				pending.append_array(node.get_children())
				if node is CollisionObject3D or node is CollisionShape3D:
					bodies += 1
				# Ownership stays consistent: no staged node is owned from
				# outside the staging tree (e.g. by the out-of-tree shell).
				if node.owner != null and not staging.is_ancestor_of(node.owner):
					stale_owners += 1
		if collected.is_empty() and StringName(probe.call(&"state_name")) == &"attack":
			# The real-renderer collector, exercised at runtime mid-session.
			collected = probe.call(&"_collect_materials")
			var live_skin: Variant = shell.get(&"hit_material") if is_instance_valid(shell) else null
			skin_retained = live_skin is Material and collected.has(live_skin)
		if shell != null and is_instance_valid(shell) and shell.is_inside_tree():
			clean_groups = false
		await process_frame
	check(clean_groups, "no enemy, boss or hazard node is ever in the tree during staging")
	check(bodies == 0, "the staging tree never holds a physics body or shape")
	check(stale_owners == 0, "no staged node keeps an owner outside the staging tree (%d)" % stale_owners)
	check(collected.size() > 1 and skin_retained,
		"the material collector finds the staged materials incl. the live skin (%d)" % collected.size())
	var none: Array[Material] = []
	var one: Array[Material] = []
	one.append(StandardMaterial3D.new())
	check(not RenderWarmup.retention_problem(none).is_empty() and RenderWarmup.retention_problem(one).is_empty(),
		"an empty retention set is refused (a real session would finish FAILED, cache unmarked)")
	check(String(last_finished.get("status", "")) == "PREPARED", "the isolated run completed")
	var staged: Array = last_finished.get("states", [])
	var names: Array[StringName] = []
	for entry: Dictionary in staged:
		names.append(StringName(entry.get("state", &"")))
	check(names == RenderWarmup.STATES, "the states ran in order: arrival, emerge, windup, slam, attack, recovery")
	holder.free()
	await frames(2)
	check(get_nodes_in_group(&"abomination_pixel_fx").is_empty(), "nothing staged remains after the run")


# ---------------------------------------------------------------- effects --

func _section_effects() -> void:
	begin("effects")
	session.selected_character = 2
	session.selected_mode = 1
	session.selected_map_id = &"desert_dunes"
	var selection := [session.selected_character, session.selected_mode, session.selected_map_id, session.get_ultimate(2)]
	# A bare scene, so nothing else in the tree can draw from the global RNG.
	var quiet := Node.new()
	quiet.name = "QuietScene"
	change_scene_to_node(quiet)
	await frames(4)
	seed(4242)
	var expected := [randi(), randi(), randi()]
	# Control: the same number of frames WITHOUT a session keeps the sequence.
	seed(4242)
	await frames(RenderWarmup.STATES.size() * (RenderWarmup.HOLD_DRAWS + 1) + 4)
	check([randi(), randi(), randi()] == expected, "control: idle frames leave the global RNG alone")
	seed(4242)
	var sfx_before: Dictionary = (ga.sfx_counts as Dictionary).duplicate(true)
	var music_before := int(ga.music_start_count)
	var scale_before := Engine.time_scale
	var holder := Node.new()
	root.add_child(holder)
	var probe := _seam_session(holder)
	await _wait_done(probe)
	check(String(last_finished.get("status", "")) == "PREPARED", "the measured run completed")
	check([randi(), randi(), randi()] == expected, "the global RNG sequence is untouched (no draw)")
	check(ga.sfx_counts == sfx_before, "no sound effect was started")
	check(int(ga.music_start_count) == music_before, "no music was started")
	check([session.selected_character, session.selected_mode, session.selected_map_id, session.get_ultimate(2)] == selection,
		"RunSession selections are unchanged")
	check(not paused and Engine.time_scale == scale_before, "pause and time scale are unchanged")
	check(current_scene == quiet, "no scene change was made")
	holder.free()
	await frames(2)
