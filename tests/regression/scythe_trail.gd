extends SceneTree

# Headless regression for scripts/presentation/scythe_trail.gd (independent of
# Player and autoloads). Exercises the real node in a real SceneTree:
# pool, idle, blade tracking under movement, time bounds, attack speed, Titan
# tint / punch / glints, re-aim / teleport / retrigger continuity, pause,
# clear, scale and leak / free checks.
# Run: godot --headless --path game --script res://tests/regression/scythe_trail.gd
# Exit code 0 = all checks passed, 1 = at least one failure.

const ScytheTrail := preload("res://scripts/presentation/scythe_trail.gd")
const GRIP_HEIGHT := 0.9
# Longest line one frame of continuous motion may add (a discontinuity would be metres).
const NO_JUMP := 1.0

var checks := 0
var failures := 0


func _initialize() -> void:
	Engine.max_fps = 60
	_run()


func _run() -> void:
	await process_frame
	await _test_pool_and_idle()
	await _test_normal_tracking()
	await _test_attack_speed()
	await _test_titan()
	await _test_discontinuities()
	await _test_pause_and_clear()
	await _test_scale()
	await _test_leaks()
	print("scythe_trail regression: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)


func _check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", what)


func _make(scale: float = 1.0) -> ScytheTrail:
	var player := Node3D.new()
	player.name = "Player"
	root.add_child(player)
	var swing := Node3D.new()
	swing.name = "WeaponMesh"
	swing.position = Vector3(0.0, GRIP_HEIGHT, 0.0)
	swing.scale = Vector3.ONE * scale
	player.add_child(swing)
	var fx := ScytheTrail.new()
	player.add_child(fx)
	fx.setup(swing)
	return fx


func _pose(fx: ScytheTrail, yaw: float, shift: Vector3 = Vector3.ZERO) -> void:
	fx.swing.rotation = Vector3(0.0, yaw, 0.0)
	(fx.get_parent() as Node3D).position += shift


func _until_idle(fx: ScytheTrail, cap: int = 240) -> void:
	var frames := 0
	while fx.is_processing() and frames < cap:
		await process_frame
		frames += 1


func _diag(fx: ScytheTrail, key: String) -> Variant:
	return fx.diagnostics()[key]


func _longest(fx: ScytheTrail) -> float:
	var longest := 0.0
	for trail in fx.tracks:
		longest = maxf(longest, trail.get_current_length())
	return longest


func _all_quiet(fx: ScytheTrail) -> bool:
	for trail in fx.tracks:
		if trail.visible or trail.emitting or trail.get_current_length() > 0.0:
			return false
	for glint in fx.glints:
		if glint.visible:
			return false
	return not fx.flash.visible and not fx.is_processing()


func _test_pool_and_idle() -> void:
	var fx := _make()
	_check(fx.get_child_count() == ScytheTrail.TRACKS + ScytheTrail.GLINTS + 1, "fixed pool size")
	_check(_all_quiet(fx), "quiet before any strike")
	var yaw := 0.0
	for i in 6:
		yaw += 0.4
		_pose(fx, yaw, Vector3(0.1, 0.0, 0.0))
		await process_frame
	_check(_all_quiet(fx), "idle sway / walking never draws a trail")
	fx.get_parent().queue_free()
	await process_frame


func _test_normal_tracking() -> void:
	var fx := _make()
	var yaw := 0.8
	_pose(fx, yaw)
	fx.strike(0.2, false, Color(), false)
	_check(fx.tracks[0].visible and not fx.tracks[1].visible, "standard uses one track")
	_check(is_equal_approx(fx.tracks[0].width, ScytheTrail.NORMAL_WIDTH), "standard width")
	_check(fx.tracks[0].lifetime <= ScytheTrail.LIFE_RANGE.y + 0.0001, "standard lifetime short")
	var max_error := 0.0
	var emitted := false
	var recorded := false
	var late_emit := false
	var longest := 0.0
	var frames := 0
	while fx.is_processing() and frames < 240:
		yaw -= 0.1
		_pose(fx, yaw, Vector3(0.04, 0.0, 0.02))
		await process_frame
		frames += 1
		var age: float = _diag(fx, "age")
		var cut: float = _diag(fx, "cut")
		if fx.tracks[0].emitting:
			emitted = true
			var expected := fx.swing.global_transform * ScytheTrail.EDGE_MID
			max_error = maxf(max_error, fx.tracks[0].global_position.distance_to(expected))
			# One frame of slack: the frame in which the cut ends may still emit.
			late_emit = late_emit or age > cut + 0.1
		recorded = recorded or fx.tracks[0].get_current_length() > 0.0
		longest = maxf(longest, _longest(fx))
		_check(not fx.tracks[1].visible, "standard never shows the Titan track")
	var age_end: float = _diag(fx, "age")
	var cut_end: float = _diag(fx, "cut")
	var life_end: float = _diag(fx, "life")
	_check(emitted, "standard track emits during the cut")
	_check(max_error < 0.001, "track rides the real blade edge while the player moves (err %f)" % max_error)
	_check(recorded, "native trail records points")
	_check(longest < 3.0, "standard accent stays short (%f)" % longest)
	_check(not late_emit, "no emission after the forward cut")
	_check(age_end >= cut_end and age_end <= cut_end + life_end + ScytheTrail.END_MARGIN + 0.1,
		"effect ends within cut + lifetime (%f / %f)" % [age_end, cut_end])
	_check(int(_diag(fx, "reanchors")) == 0, "continuous motion is not mistaken for a jump")
	_check(int(_diag(fx, "glints_spawned")) == 0 and int(_diag(fx, "flashes")) == 0, "no Titan punch on the standard scythe")
	_check(_all_quiet(fx), "quiet after the swing")
	for i in 5:
		_pose(fx, yaw + 0.3 * i, Vector3(0.05, 0.0, 0.0))
		await process_frame
	_check(_all_quiet(fx) and is_equal_approx(float(_diag(fx, "age")), age_end), "no idle trail / processing after the swing")
	fx.get_parent().queue_free()
	await process_frame


func _test_attack_speed() -> void:
	var fx := _make()
	var lives: Array[float] = []
	for seconds: float in [0.1, 0.2, 0.4]:
		fx.strike(seconds, false, Color(), false)
		lives.append(float(_diag(fx, "life")))
	_check(lives[0] < lives[1] and lives[1] <= lives[2] and lives[2] <= ScytheTrail.LIFE_RANGE.y, "lifetime follows attack speed")
	fx.strike(0.4, true, Color(), false)
	var titan_life: float = _diag(fx, "life")
	fx.strike(0.4, true, Color(), true)
	_check(float(_diag(fx, "life")) < titan_life, "whirlwind keeps the trail short relative to its long spin")
	fx.clear()
	fx.get_parent().queue_free()
	await process_frame


func _test_titan() -> void:
	var fx := _make(1.6)
	var tint := Color(1.0, 0.35, 0.2)
	var yaw := 1.0
	_pose(fx, yaw)
	fx.strike(0.3, true, tint, false)
	_check((_diag(fx, "accent") as Color).is_equal_approx(tint), "accent taken from the supplied colour")
	_check(fx.band_color(0, 0).is_equal_approx(ScytheTrail.IVORY), "ivory core head band")
	var rim := fx.band_color(1, 0)
	_check(Color(rim, 1.0).is_equal_approx(tint), "inner track tinted by the accent")
	_check(fx.tracks[0].width > fx.tracks[1].width and fx.tracks[0].width > ScytheTrail.NORMAL_WIDTH * 1.6, "dual-tone widths")
	var both := false
	var flash_seen := false
	var flash_error := 0.0
	var glint_moved := false
	var previous := PackedVector3Array()
	previous.resize(ScytheTrail.GLINTS)
	var was_visible: Array[bool] = []
	was_visible.resize(ScytheTrail.GLINTS)
	var frames := 0
	while fx.is_processing() and frames < 240:
		yaw -= 0.1
		_pose(fx, yaw)
		await process_frame
		frames += 1
		both = both or (fx.tracks[0].emitting and fx.tracks[1].emitting)
		if fx.flash.visible:
			flash_seen = true
			var core := fx.swing.global_transform * ScytheTrail._edge(ScytheTrail.TITAN_T[0])
			flash_error = maxf(flash_error, fx.flash.global_position.distance_to(core))
		for index in ScytheTrail.GLINTS:
			var glint := fx.glints[index]
			if glint.visible and was_visible[index] and glint.global_position.distance_to(previous[index]) > 0.0001:
				glint_moved = true
			was_visible[index] = glint.visible
			previous[index] = glint.global_position
	_check(both, "both Titan tracks emit")
	_check(flash_seen and int(_diag(fx, "flashes")) == 1, "one core flash per Titan strike")
	_check(flash_error < 0.001, "flash rides the actual blade")
	_check(int(_diag(fx, "glints_spawned")) == ScytheTrail.GLINT_AT.size(), "a handful of glints")
	_check(int(_diag(fx, "peak_glints")) <= ScytheTrail.GLINTS, "glints stay in the pool")
	_check(glint_moved, "glints follow a ballistic path")
	_check(_all_quiet(fx), "Titan effect fully ends")
	fx.strike(0.3, true, Color(0.0, 0.0, 0.0, 0.0), false)
	_check((_diag(fx, "accent") as Color).is_equal_approx(ScytheTrail.DEFAULT_ACCENT), "default cyan accent")
	fx.clear()
	fx.get_parent().queue_free()
	await process_frame


func _test_discontinuities() -> void:
	var fx := _make()
	var yaw := 0.0
	_pose(fx, yaw)
	fx.strike(0.6, false, Color(), false)
	for i in 3:
		yaw -= 0.1
		_pose(fx, yaw)
		await process_frame
	# Instant re-aim mid-swing (no strike): the jump guard restarts the track.
	yaw += 2.4
	_pose(fx, yaw)
	await process_frame
	_check(int(_diag(fx, "reanchors")) == 1 and _longest(fx) < NO_JUMP, "instant re-aim leaves no line (%f)" % _longest(fx))
	# Teleport / travel step of the player.
	_pose(fx, yaw - 0.1, Vector3(25.0, 0.0, 0.0))
	await process_frame
	_check(int(_diag(fx, "reanchors")) == 2 and _longest(fx) < NO_JUMP, "teleport leaves no line")
	# Swing hidden mid-cut, then shown at a new aim.
	fx.swing.visible = false
	await process_frame
	_check(not fx.tracks[0].emitting, "hidden swing does not emit")
	fx.swing.visible = true
	_pose(fx, yaw + 1.5)
	await process_frame
	_check(fx.tracks[0].emitting and _longest(fx) < NO_JUMP, "re-shown swing restarts cleanly")
	# Rapid multi-hit retriggers in all eight directions incl. diagonals.
	var before: int = _diag(fx, "reanchors")
	var worst := 0.0
	for k in 8:
		yaw = float(k * 3) * PI * 0.25
		_pose(fx, yaw)
		fx.strike(0.25, k % 2 == 1, Color(), k == 5)
		await process_frame
		worst = maxf(worst, _longest(fx))
		var expected := fx.swing.global_transform * ScytheTrail._edge(ScytheTrail.TITAN_T[0] if k % 2 == 1 else ScytheTrail.NORMAL_T)
		_check(fx.tracks[0].global_position.distance_to(expected) < 0.001, "retrigger %d starts on the new aim" % k)
		for j in 2:
			yaw -= 0.12
			_pose(fx, yaw)
			await process_frame
			worst = maxf(worst, _longest(fx))
	_check(worst < 1.5, "retriggers never join old and new points (%f)" % worst)
	_check(int(_diag(fx, "reanchors")) == before, "strike itself drops old points")
	_check(int(_diag(fx, "strikes")) == 9, "strike count")
	fx.clear()
	fx.get_parent().queue_free()
	await process_frame


func _test_pause_and_clear() -> void:
	var fx := _make()
	var yaw := 0.0
	fx.strike(0.6, true, Color(), false)
	for i in 3:
		yaw -= 0.1
		_pose(fx, yaw)
		await process_frame
	paused = true
	await process_frame
	var age: float = _diag(fx, "age")
	for i in 4:
		_pose(fx, yaw + 1.0, Vector3(3.0, 0.0, 0.0))
		await process_frame
	_check(is_equal_approx(float(_diag(fx, "age")), age), "pause freezes the effect")
	_check(_longest(fx) == 0.0, "pause drops old points")
	paused = false
	await process_frame
	_check(float(_diag(fx, "age")) > age, "resumes after pause")
	_check(_longest(fx) < NO_JUMP, "no line across the paused travel")
	fx.clear()
	_check(_all_quiet(fx) and int(_diag(fx, "clears")) == 1, "clear() ends everything now")
	age = _diag(fx, "age")
	await process_frame
	await process_frame
	_check(_all_quiet(fx) and is_equal_approx(float(_diag(fx, "age")), age), "stays idle after clear()")
	fx.get_parent().queue_free()
	await process_frame


func _test_scale() -> void:
	var small := _make(1.0)
	var big := _make(2.0)
	for fx in [small, big]:
		_pose(fx, 0.4)
		fx.strike(0.3, false, Color(), false)
	await process_frame
	var reach_small := small.tracks[0].global_position.distance_to(small.swing.global_position)
	var reach_big := big.tracks[0].global_position.distance_to(big.swing.global_position)
	_check(absf(reach_small - ScytheTrail.EDGE_MID.length()) < 0.001, "unscaled reach")
	_check(absf(reach_big - 2.0 * ScytheTrail.EDGE_MID.length()) < 0.001, "scale applied once to positions")
	_check(is_equal_approx(big.tracks[0].width, 2.0 * small.tracks[0].width), "scale applied once to width")
	big.strike(0.3, true, Color(), false)
	_check(is_equal_approx(big.tracks[0].width, 2.0 * ScytheTrail.TITAN_WIDTH[0]), "Titan width scales")
	for fx in [small, big]:
		fx.clear()
		fx.get_parent().queue_free()
	await process_frame


func _test_leaks() -> void:
	await process_frame
	var orphans := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	var fx := _make(1.3)
	fx.strike(0.15, true, Color(), false)
	await _until_idle(fx)
	var nodes := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var resources := Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)
	var children := fx.get_child_count()
	for k in 20:
		_pose(fx, float(k) * 0.9)
		fx.strike(0.12 + 0.02 * float(k % 4), k % 3 == 0, Color.from_hsv(float(k) * 0.05, 0.7, 1.0), k % 5 == 0)
		await process_frame
		_pose(fx, float(k) * 0.9 - 0.15)
		await process_frame
	await _until_idle(fx)
	_check(_all_quiet(fx), "idle after rapid strikes")
	_check(fx.get_child_count() == children, "no pool growth")
	_check(Performance.get_monitor(Performance.OBJECT_NODE_COUNT) == nodes, "no node allocation per attack")
	_check(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT) == resources, "no resource allocation per attack")
	var ids: Array[int] = [fx.get_instance_id(), fx.flash.get_instance_id()]
	for node: Node in fx.tracks:
		ids.append(node.get_instance_id())
	for node: Node in fx.glints:
		ids.append(node.get_instance_id())
	fx.get_parent().queue_free()
	await process_frame
	await process_frame
	var freed := true
	for id in ids:
		freed = freed and not is_instance_id_valid(id)
	_check(freed, "whole pool freed with the player")
	_check(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT) == orphans, "no orphan nodes")
