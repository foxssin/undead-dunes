extends Node

# ---------------------------------------------------------------------------
# RenderWarmup: bounded, presentation-only render preparation of the FIRST
# Dune Abomination event (arrival marker, emergence, CHARGE / SLAM telegraphs,
# attack, recovery / relocation) BEFORE active gameplay. Details, coverage and
# limits: docs/ARCHITECTURE.md "Run entry and render preparation".
#
# WHY
# Profiling showed process-local first-use stalls (one 1.2 s frame at the
# first boss WINDUP, ~0.2 s at its spawn) while new material/shader variants
# reached the renderer for the first time. This node moves that first use
# into a loading phase. It does NOT claim a GPU/CPU root cause.
#
# WHAT IS STAGED (production builders only, never hand-made look-alikes)
#   marker   BossDirector.build_arrival_marker_preview() on an UNCONFIGURED
#            director node (no schedule / player / spawn director / music).
#   body     the boss scene instanced OUTSIDE the tree; enemy.gd
#            build_presentation_preview() runs the shipped _configure_variant()
#            (capsule, duplicated hit_material, _build_body_visual, pixel
#            shadow); _transfer_visuals() then moves the visual children here
#            and clears stale owners. The shell's physics nodes never enter
#            any tree. dune_abomination.gd
#            preview_presentation_state() switches the shipped _base_glow()
#            emission layer (EMERGE none, WINDUP/ATTACK telegraph, RECOVERY).
#   lane/fx  the shipped AbominationPixelFx: lane WARNING with progress, the
#            COMMITTED sprint frame, RISE / STOMP / PUFF / SINK atlas records.
#   hazards  the shipped HazardPixelView for the boss's own slam and pulse
#            HazardDefinitions (sanitized copies, as infectious_puddle.gd does):
#            WARNING (plate, rim, bulge column), ACTIVE (column, vents), FADING.
# Every state is held until RenderingServer.frame_post_draw fired HOLD_DRAWS
# times after it was applied; the staging viewport's own render info (objects,
# primitives, draw calls) is recorded per state as evidence that it reached
# the renderer.
#
# OWNERSHIP AND SIDE EFFECTS
# A dedicated SubViewport with its OWN World3D (no physics body, no enemy,
# hazard, boss or encounter node in any live world), a copy of the shipped
# surface Sun (read from the PackedScene state, never instanced) and the host
# viewport's anti-aliasing / HDR / scaling settings. It plays no sound, draws
# from no RNG (global or seeded), starts no music, changes no setting,
# selection, profile or run clock and grants nothing. Exactly-once cleanup:
# finished(report) is emitted once; the staging tree and the out-of-tree boss
# shell are freed once (cancel, timeout, completion, or this node leaving the
# tree).
#
# CACHE (process lifetime)
# Pipelines live in the RenderingDevice for the whole process, but Godot frees
# a StandardMaterial3D feature-variant shader (and with it its pipelines) when
# the LAST material using that key dies. A completed preparation therefore
# RETAINS every material it staged (static, process lifetime) and records the
# cache key (renderer method, driver, adapter, host AA/HDR/scaling settings,
# CONTENT_VERSION). Restart / Title / another mode reuse it (REUSED, no
# staging). A different key (e.g. changed AA) invalidates and prepares again.
# Cancelled or timed-out sessions never mark the cache prepared.
#
# BOUNDS: MAX_FRAMES process frames and MAX_WALL_MSEC wall time (checked per
# frame; one blocking compile inside a frame cannot be interrupted, only
# reported). No sleeps, no fixed delays. Headless / dummy renderer: UNSUPPORTED
# immediately (nothing to prepare). Compatibility: the same staging (the
# pipeline counters simply stay 0 there).
# ---------------------------------------------------------------------------

signal finished(report: Dictionary)

enum Status { IDLE, RUNNING, PREPARED, REUSED, CANCELLED, TIMED_OUT, UNSUPPORTED, FAILED }

const AbominationPixelFx := preload("res://scripts/presentation/abomination_pixel_fx.gd")
const HazardPixelView := preload("res://scripts/hazards/hazard_pixel_view.gd")
# Gameplay scripts reference autoloads (GameAudio, ...): they are loaded ONLY
# at runtime in _build_staging() (after autoload registration), never by a
# preload, so this node stays compilable by a standalone SceneTree harness.
const ABOMINATION_SCRIPT_PATH := "res://scripts/enemies/dune_abomination.gd"
const BOSS_DIRECTOR_SCRIPT_PATH := "res://scripts/boss/boss_director.gd"

# Bump when the staged content changes (invalidates the process cache).
const CONTENT_VERSION := 1
const BOSS_DEFINITION_PATH := "res://data/bosses/dune_abomination.tres"
const SURFACE_AREA_PATH := "res://scenes/areas/surface_area.tscn"
const STAGING_SIZE := Vector2i(320, 180)
# The run camera's framing (scenes/run/arena.tscn Player/Camera3D).
const CAMERA_OFFSET := Vector3(0.0, 16.0, 11.2)
const CAMERA_PITCH_DEGREES := -55.0
const CAMERA_SIZE := 18.0
const HOLD_DRAWS := 2
const MAX_FRAMES := 600
const MAX_WALL_MSEC := 30000
const STATES: Array[StringName] = [&"arrival", &"emerge", &"windup_charge", &"windup_slam", &"attack", &"recovery"]
const PIPELINE_MONITORS := {
	"canvas": Performance.PIPELINE_COMPILATIONS_CANVAS,
	"mesh": Performance.PIPELINE_COMPILATIONS_MESH,
	"surface": Performance.PIPELINE_COMPILATIONS_SURFACE,
	"draw": Performance.PIPELINE_COMPILATIONS_DRAW,
	"specialization": Performance.PIPELINE_COMPILATIONS_SPECIALIZATION,
}

# ------------------------------------------------------- process cache --
static var _prepared_key: String = ""
static var _retained: Array[Material] = []
static var last_report: Dictionary = {}
# Diagnostics (tests / audit harnesses; gameplay never reads them).
static var sessions_started: int = 0
static var sessions_prepared: int = 0
static var sessions_reused: int = 0
static var sessions_cancelled: int = 0
static var staging_builds: int = 0
static var staging_cleanups: int = 0
static var invalidations: int = 0

# Test seam ONLY (tests/regression/render_warmup.gd): lets the lifecycle run on
# a dummy renderer by counting process frames instead of real draws. Never
# set by production code; a session with it set never marks the cache.
var allow_without_renderer := false

var status: Status = Status.IDLE
var key: String = ""
var report: Dictionary = {}

var _host: Viewport = null
var _staging: SubViewport = null
var _shell: Node = null
# A no-glow copy of the boss skin, held from build time: the staged skin
# switches to the glow variant at WINDUP, and without a second holder Godot
# would free the no-glow variant (and its fresh pipelines) right there.
var _skin_plain: StandardMaterial3D = null
var _body: Node3D = null
var _fx: Node3D = null
var _director: Node3D = null
var _marker: Node3D = null
var _slam: Node3D = null
var _pulses: Array[Node3D] = []
var _hazard_definitions: Dictionary = {}
var _lane_half_width: float = 1.6
var _lane_length: float = 16.2
# Real dune_abomination.gd values, read from the runtime-loaded script.
var _boss_states: Dictionary = {}
var _lane_lift: float = 0.0
var _state_index: int = -1
var _draws: int = 0
var _draws_at_apply: int = 0
var _frames: int = 0
var _frames_at_apply: int = 0
var _started_usec: int = 0
var _state_started_usec: int = 0
var _pipelines_at_apply: Dictionary = {}
var _cleaned := false
var _emitted := false
var _connected := false


# ------------------------------------------------------------- static API --

static func support_problem() -> String:
	# "" when a real renderer can draw the staging viewport.
	if DisplayServer.get_name() == "headless":
		return "headless display"
	var driver := RenderingServer.get_current_rendering_driver_name()
	if driver.is_empty() or driver == "dummy":
		return "no rendering driver (%s)" % driver
	return ""


static func cache_key(viewport: Viewport) -> String:
	# Everything that can change which pipelines the run needs.
	var parts := PackedStringArray([str(CONTENT_VERSION), RenderingServer.get_current_rendering_method(),
		RenderingServer.get_current_rendering_driver_name(), RenderingServer.get_video_adapter_name()])
	if viewport != null:
		parts.append_array([str(viewport.msaa_3d), str(viewport.screen_space_aa), str(viewport.use_taa),
			str(viewport.use_debanding), str(viewport.use_hdr_2d), str(viewport.scaling_3d_mode)])
	return "|".join(parts)


static func is_prepared(viewport: Viewport) -> bool:
	return not _prepared_key.is_empty() and _prepared_key == cache_key(viewport)


static func retained_count() -> int:
	return _retained.size()


static func invalidate() -> void:
	# Drops the process cache (the next run entry prepares again).
	if not _prepared_key.is_empty() or not _retained.is_empty():
		invalidations += 1
	_prepared_key = ""
	_retained.clear()


static func pipeline_counters() -> Dictionary:
	var result := {}
	for name_value: String in PIPELINE_MONITORS:
		result[name_value] = int(Performance.get_monitor(PIPELINE_MONITORS[name_value]))
	return result


static func pipeline_delta(before: Dictionary, after: Dictionary) -> Dictionary:
	var result := {}
	for name_value: String in PIPELINE_MONITORS:
		result[name_value] = int(after.get(name_value, 0)) - int(before.get(name_value, 0))
	return result


# ---------------------------------------------------------------- session --

func start(host_viewport: Viewport) -> bool:
	# Call once after add_child(). Returns false only for a second call.
	# finished(report) follows (deferred) for every outcome.
	if status != Status.IDLE or not is_inside_tree():
		return false
	sessions_started += 1
	process_mode = Node.PROCESS_MODE_ALWAYS
	_host = host_viewport if host_viewport != null else get_viewport()
	key = cache_key(_host)
	_started_usec = Time.get_ticks_usec()
	report = {"key": key, "renderer": RenderingServer.get_current_rendering_method(),
		"driver": RenderingServer.get_current_rendering_driver_name(), "states": [],
		"pipelines_before": pipeline_counters()}
	if is_prepared(_host):
		sessions_reused += 1
		_finish(Status.REUSED)
		return true
	var problem := support_problem()
	if not problem.is_empty() and not allow_without_renderer:
		report["reason"] = problem
		_finish(Status.UNSUPPORTED)
		return true
	if not _prepared_key.is_empty() and problem.is_empty():
		# A different key: the retained set belongs to another configuration.
		invalidate()
	if not _build_staging():
		_finish(Status.FAILED)
		return true
	status = Status.RUNNING
	RenderingServer.frame_post_draw.connect(_on_post_draw)
	_connected = true
	_apply_state(0)
	return true


func cancel() -> void:
	# Interrupt: frees the staging now; the cache stays unprepared.
	if status == Status.RUNNING:
		sessions_cancelled += 1
		_finish(Status.CANCELLED)


func is_running() -> bool:
	return status == Status.RUNNING


func state_name() -> StringName:
	return STATES[_state_index] if _state_index >= 0 and _state_index < STATES.size() else &""


func staging_viewport() -> SubViewport:
	return _staging


func _process(_delta: float) -> void:
	if status != Status.RUNNING:
		return
	_frames += 1
	if allow_without_renderer and not support_problem().is_empty():
		# Test seam: a dummy renderer counts frames as draws.
		_draws += 1
	var elapsed_msec := float(Time.get_ticks_usec() - _started_usec) / 1000.0
	if _frames > MAX_FRAMES or elapsed_msec > float(MAX_WALL_MSEC):
		report["reason"] = "bounded: frames=%d wall_ms=%.1f" % [_frames, elapsed_msec]
		_finish(Status.TIMED_OUT)
		return
	if _draws - _draws_at_apply < HOLD_DRAWS:
		return
	_record_state()
	if _state_index + 1 >= STATES.size():
		_finish(Status.PREPARED)
		return
	_apply_state(_state_index + 1)


func _on_post_draw() -> void:
	if status == Status.RUNNING:
		_draws += 1


func _exit_tree() -> void:
	# Leaving the tree (scene change, parent freed) cancels a running session.
	if status == Status.RUNNING:
		sessions_cancelled += 1
		_finish(Status.CANCELLED)
	else:
		_cleanup()


# ---------------------------------------------------------------- staging --

func _build_staging() -> bool:
	var boss_definition := load(BOSS_DEFINITION_PATH) as BossDefinition
	if boss_definition == null or boss_definition.enemy == null or boss_definition.enemy.scene == null:
		report["reason"] = "boss definition unavailable"
		return false
	var director_script := load(BOSS_DIRECTOR_SCRIPT_PATH) as Script
	var abomination_script := load(ABOMINATION_SCRIPT_PATH) as Script
	if director_script == null or abomination_script == null:
		report["reason"] = "boss scripts unavailable"
		return false
	var constants := abomination_script.get_script_constant_map()
	if not (constants.get(&"BossState") is Dictionary) or not constants.has(&"LANE_LIFT"):
		report["reason"] = "boss script constants unavailable"
		return false
	_boss_states = constants[&"BossState"] as Dictionary
	_lane_lift = float(constants[&"LANE_LIFT"])
	staging_builds += 1
	_staging = SubViewport.new()
	_staging.name = "RenderWarmupStaging"
	_staging.size = STAGING_SIZE
	_staging.own_world_3d = true
	_staging.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_staging.gui_disable_input = true
	_staging.audio_listener_enable_3d = false
	_staging.msaa_3d = _host.msaa_3d
	_staging.screen_space_aa = _host.screen_space_aa
	_staging.use_taa = _host.use_taa
	_staging.use_debanding = _host.use_debanding
	_staging.use_hdr_2d = _host.use_hdr_2d
	_staging.scaling_3d_mode = _host.scaling_3d_mode
	_staging.scaling_3d_scale = _host.scaling_3d_scale
	add_child(_staging)
	var world := Node3D.new()
	world.name = "World"
	_staging.add_child(world)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = CAMERA_SIZE
	camera.position = CAMERA_OFFSET
	camera.rotation_degrees = Vector3(CAMERA_PITCH_DEGREES, 0.0, 0.0)
	world.add_child(camera)
	camera.current = true
	var sun := _sun_copy()
	if sun != null:
		world.add_child(sun)
	report["sun_copied"] = sun != null
	# Arrival marker (unconfigured director: inert, no schedule).
	_director = director_script.new() as Node3D
	if _director == null:
		report["reason"] = "boss director preview unavailable"
		return false
	_director.name = "MarkerPreview"
	world.add_child(_director)
	_marker = _director.call(&"build_arrival_marker_preview") as Node3D
	if _marker != null:
		_marker.global_position = Vector3(-5.0, 0.0, -2.0)
	# Boss body from the shipped builder on an out-of-tree shell.
	_body = Node3D.new()
	_body.name = "BossPreview"
	_body.visible = false
	world.add_child(_body)
	_shell = boss_definition.enemy.scene.instantiate()
	if _shell == null or not _shell.has_method(&"build_presentation_preview"):
		report["reason"] = "boss scene has no presentation preview"
		return false
	_shell.set(&"definition", boss_definition.enemy)
	if not bool(_shell.call(&"build_presentation_preview")):
		report["reason"] = "boss presentation preview refused"
		return false
	_transfer_visuals(_shell, _body)
	var skin: Variant = _shell.get(&"hit_material")
	if skin is StandardMaterial3D:
		_skin_plain = (skin as StandardMaterial3D).duplicate() as StandardMaterial3D
	if _shell.has_method(&"get_lane_half_width"):
		_lane_half_width = float(_shell.call(&"get_lane_half_width"))
	for pattern: BossAttackPattern in boss_definition.patterns:
		if pattern != null and pattern.kind == BossAttackPattern.Kind.CHARGE:
			_lane_length = pattern.charge_distance + 2.0 * _lane_half_width
	# The shipped pixel presentation (lane, atlas records), owned by the body.
	_fx = AbominationPixelFx.new()
	_body.add_child(_fx)
	_fx.call(&"setup", _body)
	# The boss's own slam / pulse hazards through the shipped pixel view.
	var order := 0
	for pattern: BossAttackPattern in boss_definition.patterns:
		if pattern == null or pattern.kind != BossAttackPattern.Kind.SLAM:
			continue
		if pattern.slam_hazard != null and _slam == null:
			_slam = _make_hazard_view(world, pattern.slam_hazard, order, Vector3(3.0, 0.0, 1.0))
			order += 1
		if pattern.pulse_hazard != null and _pulses.is_empty():
			for index in range(2):
				_pulses.append(_make_hazard_view(world, pattern.pulse_hazard, order, Vector3(-2.0 + 4.0 * index, 0.0, 4.0)))
				order += 1
	return true


static func _transfer_visuals(shell: Node, target: Node3D) -> void:
	# Cold staging only: moves the visual children the shell's
	# build_presentation_preview() prepared under `target`. Physics shapes and
	# the contact area stay behind on the out-of-tree shell, which _cleanup()
	# frees; they never enter any tree.
	for child in shell.get_children():
		if not child is Node3D or child is CollisionObject3D or child is CollisionShape3D:
			continue
		# Scene-owned visuals (and their descendants) point at the shell as
		# owner; clear that stale ownership BEFORE the move so the staging
		# tree never holds nodes owned by a node outside its own subtree.
		_clear_transferred_owners(child)
		shell.remove_child(child)
		target.add_child(child)


static func _clear_transferred_owners(subtree: Node) -> void:
	# Every node whose owner lies outside `subtree` loses that owner; owners
	# inside the moved subtree (nested scene roots) stay valid and are kept.
	var pending: Array[Node] = []
	pending.append(subtree)
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		pending.append_array(node.get_children(true))
		var owner_node := node.owner
		if owner_node != null and owner_node != subtree and not subtree.is_ancestor_of(owner_node):
			node.owner = null


func _make_hazard_view(world: Node3D, source: HazardDefinition, order: int, at: Vector3) -> Node3D:
	# Exactly what infectious_puddle.gd builds for a target id (sanitized copy).
	var definition := source.sanitized()
	var anchor := Node3D.new()
	anchor.name = "HazardPreview%d" % order
	anchor.visible = false
	world.add_child(anchor)
	anchor.position = at
	var view := HazardPixelView.new()
	view.name = "PixelHazard"
	view.setup(definition, order)
	anchor.add_child(view)
	_hazard_definitions[anchor] = definition
	return anchor


func _apply_state(index: int) -> void:
	_state_index = index
	_draws_at_apply = _draws
	_frames_at_apply = _frames
	_state_started_usec = Time.get_ticks_usec()
	_pipelines_at_apply = pipeline_counters()
	match STATES[index]:
		&"arrival":
			_set_marker(true)
		&"emerge":
			_set_marker(false)
			_body.visible = true
			_shell.call(&"preview_presentation_state", _boss_state(&"EMERGE"))
			_fx.call(&"begin_emerge")
		&"windup_charge":
			_shell.call(&"preview_presentation_state", _boss_state(&"WINDUP"))
			var direction := Vector3(1.0, 0.0, 0.35).normalized()
			var lane_start := _body.global_position - direction * _lane_half_width
			_fx.call(&"show_lane", lane_start, direction, _lane_half_width, _lane_length, _lane_lift)
			_fx.call(&"set_lane_progress", 0.6)
		&"windup_slam":
			_apply_hazards(HazardPixelView.PHASE_WARNING, 0.9)
		&"attack":
			_shell.call(&"preview_presentation_state", _boss_state(&"ATTACK"))
			_fx.call(&"set_lane_committed")
			_fx.call(&"begin_travel", _body.global_position)
			_fx.call(&"note_travel", _body.global_position, _body.global_position + Vector3(4.0, 0.0, 1.4))
			_fx.call(&"advance", 1.0 / 60.0)
			_apply_hazards(HazardPixelView.PHASE_ACTIVE, 0.25)
		&"recovery":
			_shell.call(&"preview_presentation_state", _boss_state(&"RECOVERY"))
			_fx.call(&"hide_lane")
			_fx.call(&"begin_burrow")
			_apply_hazards(HazardPixelView.PHASE_FADING, 0.2)
	_fx.call(&"refresh")


func _boss_state(state: StringName) -> int:
	# dune_abomination.gd BossState value (validated in _build_staging()).
	return int(_boss_states[state])


func _set_marker(value: bool) -> void:
	if _marker != null:
		_marker.visible = value


func _apply_hazards(phase: int, share: float) -> void:
	var anchors: Array[Node3D] = []
	if _slam != null:
		anchors.append(_slam)
	anchors.append_array(_pulses)
	for anchor in anchors:
		var definition: HazardDefinition = _hazard_definitions[anchor]
		var view := anchor.get_node("PixelHazard")
		var span := definition.warning_seconds
		if phase == HazardPixelView.PHASE_ACTIVE:
			span = definition.active_seconds
		elif phase == HazardPixelView.PHASE_FADING:
			span = definition.fade_seconds
		var phase_time := span * share
		view.call(&"apply", phase, phase_time, definition.warning_seconds + phase_time, definition.warning_seconds,
			definition.fade_seconds, false)
		anchor.visible = true


func _record_state() -> void:
	var entry := {"state": STATES[_state_index], "draws": _draws - _draws_at_apply,
		"frames": _frames - _frames_at_apply,
		"wall_ms": float(Time.get_ticks_usec() - _state_started_usec) / 1000.0,
		"pipelines": pipeline_delta(_pipelines_at_apply, pipeline_counters())}
	if _staging != null:
		var rid := _staging.get_viewport_rid()
		entry["objects"] = RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE,
			RenderingServer.VIEWPORT_RENDER_INFO_OBJECTS_IN_FRAME)
		entry["primitives"] = RenderingServer.viewport_get_render_info(rid,
			RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME)
		entry["draw_calls"] = RenderingServer.viewport_get_render_info(rid,
			RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME)
	(report["states"] as Array).append(entry)


func _collect_materials() -> Array[Material]:
	# Every material the staged geometry used (see CACHE), plus the boss
	# skin material in BOTH emission layers (enabled now after RECOVERY).
	var found: Array[Material] = []
	var pending: Array[Node] = []
	if _staging != null and is_instance_valid(_staging):
		pending.append(_staging)
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		pending.append_array(node.get_children())
		if node is GeometryInstance3D and (node as GeometryInstance3D).material_override != null:
			_add_unique(found, (node as GeometryInstance3D).material_override)
		if node is MeshInstance3D:
			var instance := node as MeshInstance3D
			for surface in range(instance.get_surface_override_material_count()):
				_add_unique(found, instance.get_surface_override_material(surface))
			if instance.mesh != null:
				for surface in range(instance.mesh.get_surface_count()):
					_add_unique(found, instance.mesh.surface_get_material(surface))
		if node is MultiMeshInstance3D and (node as MultiMeshInstance3D).multimesh != null:
			var mesh := (node as MultiMeshInstance3D).multimesh.mesh
			if mesh != null:
				for surface in range(mesh.get_surface_count()):
					_add_unique(found, mesh.surface_get_material(surface))
	var skin: Variant = _shell.get(&"hit_material") if _shell != null else null
	if skin is StandardMaterial3D:
		_add_unique(found, skin as StandardMaterial3D)
	_add_unique(found, _skin_plain)
	return found


static func retention_problem(materials: Array[Material]) -> String:
	# "" when a collected retention set may mark the process cache PREPARED.
	if materials.is_empty():
		return "no staged materials to retain"
	for material in materials:
		if material == null or not is_instance_valid(material):
			return "invalid material in the retention set"
	return ""


static func _add_unique(list: Array[Material], material: Material) -> void:
	if material != null and not list.has(material):
		list.append(material)


static func _sun_copy() -> DirectionalLight3D:
	# The shipped surface Sun's properties, read from the PackedScene STATE
	# (no instance of the area, its ground script, tiles or cacti).
	var packed := load(SURFACE_AREA_PATH) as PackedScene
	if packed == null:
		return null
	var scene_state := packed.get_state()
	for index in range(scene_state.get_node_count()):
		if scene_state.get_node_type(index) != &"DirectionalLight3D":
			continue
		var light := DirectionalLight3D.new()
		light.name = "SunCopy"
		for property in range(scene_state.get_node_property_count(index)):
			var property_name := scene_state.get_node_property_name(index, property)
			if property_name != &"script":
				light.set(property_name, scene_state.get_node_property_value(index, property))
		return light
	return null


# ------------------------------------------------------------------ finish --

func _finish(outcome: Status) -> void:
	if _emitted:
		return
	if outcome == Status.PREPARED:
		if allow_without_renderer and not support_problem().is_empty():
			# Test seam runs never mark the process cache.
			report["cache"] = "not marked (no renderer)"
		else:
			var collected := _collect_materials()
			var problem := retention_problem(collected)
			if problem.is_empty():
				_retained.assign(collected)
				_prepared_key = key
				sessions_prepared += 1
			else:
				# Fail safely: without a retained set the pipelines would not
				# survive, so the cache is NOT marked and the next entry retries.
				report["reason"] = problem
				report["cache"] = "not marked (%s)" % problem
				outcome = Status.FAILED
	status = outcome
	report["status"] = Status.keys()[outcome]
	report["wall_ms"] = float(Time.get_ticks_usec() - _started_usec) / 1000.0
	report["frames"] = _frames
	report["draws"] = _draws
	report["pipelines_after"] = pipeline_counters()
	report["pipelines_delta"] = pipeline_delta(report.get("pipelines_before", {}), report["pipelines_after"])
	report["retained_materials"] = _retained.size() if outcome == Status.PREPARED else 0
	_cleanup()
	last_report = report.duplicate(true)
	_emitted = true
	_emit_finished.call_deferred(report.duplicate(true))


func _emit_finished(result: Dictionary) -> void:
	finished.emit(result)


func _cleanup() -> void:
	# Exactly once: the staging tree and the out-of-tree shell.
	if _cleaned:
		return
	_cleaned = true
	if _connected and RenderingServer.frame_post_draw.is_connected(_on_post_draw):
		RenderingServer.frame_post_draw.disconnect(_on_post_draw)
	_connected = false
	var built := _staging != null or _shell != null
	if _staging != null and is_instance_valid(_staging):
		if _staging.get_parent() != null:
			_staging.get_parent().remove_child(_staging)
		_staging.free()
	_staging = null
	if _shell != null and is_instance_valid(_shell):
		_shell.free()
	_shell = null
	_skin_plain = null
	_body = null
	_fx = null
	_director = null
	_marker = null
	_slam = null
	_pulses.clear()
	_hazard_definitions.clear()
	if built:
		staging_cleanups += 1
