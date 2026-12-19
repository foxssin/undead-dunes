extends "res://tests/regression/abomination_pixel.gd"

# ---------------------------------------------------------------------------
# ABOMINATION EMERGE LAYERING GPU geometry regression: the RISE / SINK
# relocation chips sit just behind ground depth (RELOCATION_DEPTH along the camera
# back vector from the boss ROOT's ground anchor); only charge PUFF / STOMP
# near the capsule keep the old capsule clearance. Reuses the real arena /
# boss helpers of abomination_pixel.gd (only _run_suite is replaced).
# REAL RENDERER REQUIRED - NOT headless-safe: the headless dummy renderer does
# not retain MultiMesh instance transforms, so the submitted-instance evidence
# below cannot be read back there. A headless / dummy-renderer run prints
# "UNSUPPORTED" and exits 1 at once (no check is skipped or faked).
#
# Evidence is read from the SUBMITTED MultiMesh: every drawn instance is
# decoded to its atlas cell through its custom data (Art.cell), the pivot
# texel's world point is rebuilt from the instance transform alone, and its
# offset from the expected anchor (boss root + FOOT_LIFT) is split along the
# camera basis. The old capsule clearance is recomputed independently from the
# boss's real CapsuleShape3D; every depth check also requires it to exceed
# FRONT_MARGIN by > 0.3 m, so the old renderer fails this same fixture.
#
#   initial    real arrival EMERGE: one RISE at the root while body_root is
#              below ground; again after the body rose (root height unchanged)
#   controls   synchronous: entry STOMP + near PUFF keep the clearance, a far
#              PUFF and a RISE in the SAME sync keep their separate depths
#   relocate   real BURROW (SINK follows the root) and two real director
#              re-emergences (RISE at each NEW root position)
# Each depth probe runs at the arena camera plus five posed cameras (yaws /
# pitches / distances / a shifted position), restored synchronously.
#
#   <godot_console.exe> --path . --audio-driver Dummy --max-fps 60 \
#       --script res://tests/regression/abomination_emerge_layering.gd
#   (a real window; native renderer = project setting, Forward+;
#   Compatibility: add --rendering-method gl_compatibility. Never --headless.)
# Prints "ABOMINATION EMERGE LAYERING checks=N failures=M sections=K/K"; exits 1
# on any failure / incomplete section. Engine ERROR lines count as failures.
# A passing rendered run: checks=16 (initial 4, controls 5, relocate 6,
# teardown 1) failures=0 sections=3/3.
# ---------------------------------------------------------------------------

const DEPTH_TOLERANCE := 0.0005
const LATERAL_TOLERANCE := 0.001
const OLD_GAP_MIN := 0.3
# Posed cameras: [yaw deg, pitch deg, distance m, extra shift].
const POSES := [[0.0, -55.0, 18.0, Vector3.ZERO], [90.0, -40.0, 24.0, Vector3.ZERO], [200.0, -72.0, 14.0, Vector3.ZERO],
	[315.0, -28.0, 30.0, Vector3.ZERO], [140.0, -50.0, 20.0, Vector3(37.0, 0.0, -21.0)]]
# Exact checks per section in a passing run (counted from the source).
const LAYER_MINIMUMS := {"initial": 4, "controls": 5, "relocate": 6}


func real_renderer() -> bool:
	return DisplayServer.get_name() != "headless" and RenderingServer.get_current_rendering_method() != "dummy"


func _run_suite() -> void:
	print("info: renderer method=%s adapter=%s display=%s" % [RenderingServer.get_current_rendering_method(),
		RenderingServer.get_video_adapter_name(), DisplayServer.get_name()])
	if not real_renderer():
		# Fail EARLY: before any lease, arena or scene change.
		print("ABOMINATION EMERGE LAYERING UNSUPPORTED MODE headless (real renderer required: the dummy renderer drops MultiMesh transforms)")
		print("FAIL: UNSUPPORTED headless / dummy-renderer run; rerun with a real renderer (no --headless)")
		print("ABOMINATION EMERGE LAYERING checks=0 failures=1 sections=0/%d" % LAYER_MINIMUMS.size())
		quit(1)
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
	await _test_layering()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_map_id = &"desert_dunes"
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	await create_timer(0.3, true, false, true).timeout
	for drain_step in range(5):
		OS.delay_msec(60)
		await process_frame
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for section_name: String in LAYER_MINIMUMS:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(LAYER_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(LAYER_MINIMUMS[section_name])])
		else:
			complete += 1
	print("ABOMINATION EMERGE LAYERING checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, LAYER_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == LAYER_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func cell_keys() -> Dictionary:
	# Atlas origin -> [Art kind, frame] for the four boss-renderer kinds.
	var result := {}
	for kind: int in [Art.Kind.PUFF, Art.Kind.STOMP, Art.Kind.SINK, Art.Kind.RISE]:
		for frame_index in range(Art.frame_count(kind)):
			var entry := Art.cell(kind, 0, frame_index)
			if entry.size() == 3:
				result[(entry[0] as Rect2i).position] = [kind, frame_index]
	return result


func old_clearance(boss: Node3D, back: Vector3) -> float:
	# Independent mirror of the PRE-FIX near-body push (capsule front support).
	var shape_node := boss.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape_node == null or not (shape_node.shape is CapsuleShape3D):
		return Fx.FRONT_MARGIN
	var capsule := shape_node.shape as CapsuleShape3D
	var radius := minf(capsule.radius, capsule.height * 0.5)
	var low := (radius - Fx.FOOT_LIFT) * back.y
	var high := (capsule.height - radius - Fx.FOOT_LIFT) * back.y
	return maxf(low, high) + radius * back.length() + Fx.FRONT_MARGIN


func instances(fx: Fx) -> Array[Dictionary]:
	# Every SUBMITTED instance: decoded kind / frame and the pivot texel's world
	# point rebuilt from the instance transform only.
	var result: Array[Dictionary] = []
	var view := fx.view_node()
	var multimesh := view.multimesh
	var atlas := Art.atlas_image()
	var atlas_size := Vector2(atlas.get_width(), atlas.get_height())
	var keys := cell_keys()
	for index in range(multimesh.visible_instance_count):
		var data := multimesh.get_instance_custom_data(index)
		var origin := Vector2i(roundi(data.r * atlas_size.x), roundi(data.g * atlas_size.y))
		if not keys.has(origin):
			result.append({"kind": -1})
			continue
		var key: Array = keys[origin]
		var entry := Art.cell(int(key[0]), 0, int(key[1]))
		var rect: Rect2i = entry[0]
		var pivot: Vector2 = entry[1]
		var placed := view.global_transform * multimesh.get_instance_transform(index)
		var local := Vector3(pivot.x / float(rect.size.x) - 0.5, 0.5 - pivot.y / float(rect.size.y), 0.0)
		result.append({"kind": int(key[0]), "frame": int(key[1]), "pivot": placed * local, "placed": placed})
	return result


func camera_poses(camera: Camera3D, anchor: Vector3) -> Array[Transform3D]:
	var result: Array[Transform3D] = [camera.global_transform]
	for pose: Array in POSES:
		var offset := Basis(Vector3.UP, deg_to_rad(float(pose[0]))) * (Basis(Vector3.RIGHT, deg_to_rad(float(pose[1]))) * Vector3(0.0, 0.0, float(pose[2])))
		var shift: Vector3 = pose[3]
		result.append(Transform3D(Basis(), anchor + offset + shift).looking_at(anchor + shift, Vector3.UP))
	return result


func depth_probe(arena: Node, boss: Node3D, wants: Array, label: String) -> void:
	# wants: [[Art kind, anchor Vector3, expect_clearance bool], ...]. ONE check:
	# for every camera pose each wanted kind is drawn, decoded, its pivot sits
	# on its anchor laterally and its camera-back depth is the expected one;
	# the recomputed old clearance exceeds FRONT_MARGIN by > OLD_GAP_MIN.
	var fx := fx_of(boss)
	var camera: Camera3D = arena.camera
	var saved := camera.global_transform
	var poses := camera_poses(camera, boss.global_position)
	var measured := 0
	var bad: Array[String] = []
	var worst_lateral := 0.0
	var depths := {}
	var min_gap := INF
	for pose_index in range(poses.size()):
		camera.global_transform = poses[pose_index]
		fx.refresh()
		var back := camera.global_basis.orthonormalized().z
		var old := old_clearance(boss, back)
		min_gap = minf(min_gap, old - Fx.FRONT_MARGIN)
		var drawn := instances(fx)
		for want: Array in wants:
			var kind := int(want[0])
			var anchor: Vector3 = (want[1] as Vector3) + Vector3.UP * Fx.FOOT_LIFT
			var expected := old if bool(want[2]) else Fx.FRONT_MARGIN
			if kind == Art.Kind.RISE or kind == Art.Kind.SINK:
				expected = Fx.RELOCATION_DEPTH
			var best: Dictionary = {}
			var best_lateral := INF
			for item in drawn:
				if int(item["kind"]) != kind:
					continue
				var rel: Vector3 = (item["pivot"] as Vector3) - anchor
				var lateral := (rel - back * rel.dot(back)).length()
				if lateral < best_lateral:
					best_lateral = lateral
					best = item
			if best.is_empty():
				bad.append("pose%d kind%d missing" % [pose_index, kind])
				continue
			var rel_best: Vector3 = (best["pivot"] as Vector3) - anchor
			var depth := rel_best.dot(back)
			var facing := (best["placed"] as Transform3D).basis.z.normalized().dot(back)
			measured += 1
			worst_lateral = maxf(worst_lateral, best_lateral)
			depths["p%d_k%d" % [pose_index, kind]] = snappedf(depth, 0.0001)
			if best_lateral > LATERAL_TOLERANCE or absf(depth - expected) > DEPTH_TOLERANCE or facing < 0.999:
				bad.append("pose%d kind%d lateral=%.4f depth=%.4f want=%.4f old=%.4f facing=%.4f" % [pose_index, kind, best_lateral,
					depth, expected, old, facing])
	camera.global_transform = saved
	fx.refresh()
	var needed := poses.size() * wants.size()
	print("info: %s poses=%d measured=%d/%d worst_lateral=%.5f min_old_gap=%.3f depths=%s" % [label, poses.size(), measured, needed,
		worst_lateral, min_gap, str(depths)])
	check(measured == needed and bad.is_empty() and min_gap > OLD_GAP_MIN,
		"%s: submitted pivots sit on their world anchors at the expected camera-back depth for %d poses (old clearance gap %.3f m) %s"
		% [label, poses.size(), min_gap, str(bad.slice(0, 3))])


func body_y(boss: Node3D) -> float:
	var body := boss.get("body_root") as Node3D
	return body.position.y if body != null else 0.0


# --------------------------------------------------------------- layering --

func _test_layering() -> void:
	begin("initial")
	var arena: Node = await make_arena(6161)
	var boss: Node3D = await spawn_regular_stage(arena, 1)
	var fx: Fx = fx_of(boss) if boss != null else null
	var low := body_y(boss) if boss != null else 0.0
	check(boss != null and fx != null and int(boss.get("state")) == S_EMERGE and fx.live_count(Fx.Effect.RISE) == 1
		and fx.drawn_instances == 1 and low < -0.05,
		"the real arrival EMERGE shows ONE rising-chip record while body_root is still below ground (%.3f)" % low)
	if fx == null:
		return
	var root_y := boss.global_position.y
	depth_probe(arena, boss, [[Art.Kind.RISE, boss.global_position, false]], "initial-rise")
	await physics(18)
	check(is_instance_valid(boss) and body_y(boss) > low + 0.05 and absf(boss.global_position.y - root_y) < 0.001
		and fx.live_count(Fx.Effect.RISE) == 1, "body_root rose (%.3f -> %.3f) while the boss ROOT stayed on the ground" % [low, body_y(boss)])
	depth_probe(arena, boss, [[Art.Kind.RISE, boss.global_position, false]], "initial-rise-later")

	begin("controls")
	var approached := await wait_state(boss, S_APPROACH, 400)
	check(approached and is_instance_valid(boss), "the boss reached APPROACH")
	if not approached:
		return
	# Synchronous fixture (no physics tick between spawn and clear): the real
	# entry-stomp API, a puff under the body, a puff left far behind and a
	# RISE, all in ONE sync (a leftover arrival chip is cleared first).
	fx.clear()
	var at := boss.global_position
	var far := at + Vector3(fx_reach(boss) + 2.0, 0.0, 0.0)
	fx.begin_travel(at)
	fx.spawn_effect(Fx.Effect.PUFF, at)
	fx.spawn_effect(Fx.Effect.PUFF, far)
	fx.spawn_effect(Fx.Effect.RISE, at, true)
	fx.refresh()
	depth_probe(arena, boss, [[Art.Kind.STOMP, at, true]], "control-stomp")
	depth_probe(arena, boss, [[Art.Kind.PUFF, at, true]], "control-near-puff")
	depth_probe(arena, boss, [[Art.Kind.PUFF, far, false], [Art.Kind.RISE, at, false]], "control-far-puff-and-rise")
	fx.end_travel()
	fx.clear()
	check(fx.drawn_instances == 0 and not fx.travel_open(), "the synchronous control fixture is fully cleared")

	begin("relocate")
	place_player(arena, boss, 48.0, 200.0)
	var burrowed := await wait_state(boss, S_BURROW, 400)
	await physics(4)
	check(burrowed and int(boss.get("state")) == S_BURROW and fx.live_count(Fx.Effect.SINK) == 1,
		"the real BURROW shows one sinking-chip record")
	if burrowed:
		depth_probe(arena, boss, [[Art.Kind.SINK, boss.global_position, false]], "burrow-sink")
	for round_index in range(2):
		var before := boss.global_position
		var emergences := int(boss.get("emergences"))
		if round_index > 0:
			await wait_state(boss, S_APPROACH, 200)
			place_player(arena, boss, 48.0, 20.0)
			await wait_state(boss, S_BURROW, 400)
			before = boss.global_position
		var emerged := await wait_state(boss, S_EMERGE, 900)
		var moved := Vector2(boss.global_position.x - before.x, boss.global_position.z - before.z).length()
		check(emerged and int(boss.get("emergences")) == emergences + 1 and fx.live_count(Fx.Effect.RISE) == 1 and moved > 5.0,
			"real re-emergence %d: one RISE record at the NEW root position (moved %.2f m)" % [round_index + 1, moved])
		if emerged:
			depth_probe(arena, boss, [[Art.Kind.RISE, boss.global_position, false]], "re-emerge-%d" % (round_index + 1))
	kill(boss)
	await physics(30)


func fx_reach(boss: Node3D) -> float:
	var shape_node := boss.get_node_or_null("CollisionShape3D") as CollisionShape3D
	var radius := (shape_node.shape as CapsuleShape3D).radius if shape_node != null and shape_node.shape is CapsuleShape3D else 0.0
	return radius + Fx.BODY_REACH_MARGIN
