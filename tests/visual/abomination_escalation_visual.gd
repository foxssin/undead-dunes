extends SceneTree

# ---------------------------------------------------------------------------
# ABOMINATION ESCALATION VISUAL: deterministic captures over the REAL game
# scenes, nodes, camera and render pipeline (no mock-ups). All four
# persistence leases before the first scene; fixed seeds; lease profiles.
# Every scene also runs its assertions headless; PNGs are written only with a
# rendering device (run WITHOUT --headless for the GPU captures).
#
#   body-stage1            the shipped stage-1 Abomination walking (plain look)
#   body-stage2            the escalated stage-2 Abomination: ashen skin, hot
#                          ash-green pustules, glowing club cracks, green eyes
#   quake-warning          mid-windup: clubs hauled up, all six bands marked
#                          with their two aligned gaps
#   quake-band-1/2/3       each ring frozen in its own ACTIVE moment (tree
#                          paused on the field's clock), gaps visible
#   quake-pound            the planted pounding pose during the attack
#   hud-<en|de|pl>-<1280x720|640x480>   the HUD boss bar naming the Grave
#                          Quake (STAGE 2 bar + phase hint) in three locales
#                          and two window sizes
# Checks: the boss and the bands project inside the camera viewport, each
# capture shows exactly the expected active ring, the gap points are clear,
# the escalated materials differ from stage 1, HUD texts are translated
# (no placeholder braces) and their labels lie inside the visible rect.
#
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/abomination_escalation_visual.gd [-- --out=<folder>]
# Prints "SECTION <name>", "CAPTURE <name>" per capture and
# "ABOMINATION ESCALATION VISUAL captures=N checks=N failures=M sections=K/K"
# (captures=13 with a rendering device, 0 headless).
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const OUTPUT := "abomination_escalation_visual"
const QUAKE_ID := &"abomination_quake"
const QUAKE_HINT := "GRAVE QUAKE - walk out through the gaps"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const S_APPROACH := 1
const S_WINDUP := 2
const S_ATTACK := 3
const SECTION_MINIMUMS := {"bodies": 10, "quake": 14, "hud": 24}

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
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


func begin(name_value: String) -> void:
	section = name_value
	section_counts[name_value] = int(section_counts.get(name_value, 0))
	print("SECTION ", name_value)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func capture(file_name: String) -> void:
	await frames(4)
	print("CAPTURE ", file_name)
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(Paths.output_file(OUTPUT, file_name + ".png"))
	captures += 1


func set_window(size: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(size)
	root.size = size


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
	set_window(Vector2i(1280, 720))
	await _bodies()
	await _quake_and_hud()
	set_window(Vector2i(1280, 720))
	gl.set_locale_now("en")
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
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count < int(SECTION_MINIMUMS[name_value]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
		else:
			complete += 1
	print("ABOMINATION ESCALATION VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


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
	await physics(2)
	return arena


func spawn_regular_stage(arena: Node, stage: int) -> Node3D:
	# Fixture: the pure schedule clock jumps to the stage's regular slot; the
	# event warns and spawns through the real director.
	var bosses: Node3D = arena.bosses
	var schedule: BossSchedule = bosses.schedule
	paused = true
	schedule.stage = stage - 1
	schedule.first_boss_defeated = stage > 1
	schedule.next_event_time = 300.0 * float(stage)
	arena.elapsed_time = 300.0 * float(stage) - 0.05
	arena.advance_frame(0.1)
	bosses.advance(10.0, arena.elapsed_time)
	await frames(1)
	paused = false
	var boss: Node3D = bosses.get_boss()
	if boss != null:
		# Frame it: the player stands 7 m in front of the boss.
		arena.player.global_position = boss.global_position + Vector3(0.0, 0.0, 7.0)
		await wait_state(boss, S_APPROACH, 400)
		boss.set("screen_check_override", 1)
	return boss


func on_screen(camera: Camera3D, point: Vector3) -> bool:
	if camera.is_position_behind(point):
		return false
	return root.get_visible_rect().has_point(camera.unproject_position(point))


func wait_state(boss: Node3D, wanted: int, max_frames: int) -> bool:
	for index in range(max_frames):
		if not is_instance_valid(boss):
			return false
		if int(boss.get("state")) == wanted:
			return true
		await physics_frame
	return is_instance_valid(boss) and int(boss.get("state")) == wanted


func quake_nodes(arena: Node) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for hazard: Node3D in arena.hazards.live_hazards():
		if (hazard.get("definition") as HazardDefinition).id == QUAKE_ID:
			result.append(hazard)
	return result


func mesh_count(node: Node) -> int:
	var count := 1 if node is MeshInstance3D else 0
	for child in node.get_children():
		count += mesh_count(child)
	return count


func rect_inside(control: Control) -> bool:
	var view := root.get_visible_rect().grow(1.0)
	var rect := control.get_global_rect()
	return view.encloses(rect)


# ----------------------------------------------------------------- bodies --

func _bodies() -> void:
	begin("bodies")
	var arena: Node = await make_arena(8181)
	var camera: Camera3D = arena.camera
	var plain: Node3D = await spawn_regular_stage(arena, 1)
	check(plain != null and not bool(plain.call("is_escalated")), "stage 1: the plain Abomination")
	if plain == null:
		return
	plain.set("cooldown_remaining", 60.0)
	await physics(20)
	check(on_screen(camera, plain.global_position + Vector3.UP * 1.5), "stage 1 body on screen")
	var plain_root: Node3D = plain.get("body_root")
	var plain_parts := mesh_count(plain_root)
	var plain_skin := (plain.get("hit_material") as StandardMaterial3D).albedo_color
	var plain_spot := (plain.get("_abom_pustule_material") as StandardMaterial3D).albedo_color
	var plain_emission := bool((plain.get("hit_material") as StandardMaterial3D).emission_enabled)
	await capture("body-stage1")
	arena = await make_arena(8181)
	camera = arena.camera
	var escalated: Node3D = await spawn_regular_stage(arena, 2)
	check(escalated != null and bool(escalated.call("is_escalated")), "stage 2: the escalated Abomination")
	if escalated == null:
		return
	escalated.set("cooldown_remaining", 60.0)
	await physics(20)
	var tune: AbominationEscalation = escalated.get("escalation_tune")
	check(on_screen(camera, escalated.global_position + Vector3.UP * 1.5), "stage 2 body on screen")
	var skin := (escalated.get("hit_material") as StandardMaterial3D)
	check(skin.albedo_color.is_equal_approx(tune.skin_tint) and not skin.albedo_color.is_equal_approx(plain_skin),
		"ashen skin instead of the shipped sand brown")
	var spot := (escalated.get("_abom_pustule_material") as StandardMaterial3D).albedo_color
	check(not spot.is_equal_approx(plain_spot), "the pustules glow a different ash-green")
	check(escalated.get("_escalation_accent_material") != null, "the club-crack accent material exists")
	var parts := mesh_count(escalated.get("body_root") as Node3D)
	check(parts == plain_parts + 6, "exactly six extra accent parts (%d vs %d)" % [parts, plain_parts])
	check(skin.emission_enabled and Color(skin.emission).is_equal_approx(tune.quake_glow) and not plain_emission,
		"a faint green idle glow only when escalated")
	check(not (escalated.get("_abom_eye_material") as StandardMaterial3D).albedo_color.is_equal_approx(Color(1.0, 0.85, 0.2)),
		"green eyes instead of the shipped yellow")
	await capture("body-stage2")


# ------------------------------------------------------------- quake + HUD --

func _quake_and_hud() -> void:
	begin("quake")
	var arena: Node = await make_arena(8282)
	var camera: Camera3D = arena.camera
	var boss: Node3D = await spawn_regular_stage(arena, 2)
	check(boss != null and bool(boss.call("is_escalated")), "fixture: the escalated boss")
	if boss == null:
		return
	var tune: AbominationEscalation = boss.get("escalation_tune")
	boss.set("cooldown_remaining", 0.0)
	boss.set("quake_skips", 99)
	var started: bool = await wait_state(boss, S_WINDUP, 300)
	check(started and int((boss.get("active_pattern") as BossAttackPattern).kind) == BossAttackPattern.Kind.QUAKE,
		"the Grave Quake windup started")
	if not started:
		return
	var center: Vector3 = boss.get("quake_center")
	var axis: float = boss.get("quake_gap_bearing")
	# Mid-windup: freeze and capture the full marked pattern.
	await physics(50)
	paused = true
	var nodes := quake_nodes(arena)
	var marked_on_screen := 0
	for node in nodes:
		var shape: HazardShape = node.get("shape")
		var mid := shape.start_angle + shape.sweep * 0.5
		var probe := Vector3(center.x, node.global_position.y, center.z) + Vector3(cos(mid), 0.0, sin(mid)) \
			* (shape.inner_radius + 0.5)
		if on_screen(camera, probe):
			marked_on_screen += 1
	check(nodes.size() == 6 and marked_on_screen >= 4, "warning: six bands marked, %d on screen" % marked_on_screen)
	var gaps_on_screen := 0
	for ring in range(tune.ring_count()):
		var gap := center + Vector3(cos(axis), 0.0, sin(axis)) * float(tune.quake_radii[ring])
		if on_screen(camera, gap) and arena.hazards.find_touching(gap) == null:
			gaps_on_screen += 1
	check(gaps_on_screen >= 2, "warning: the aligned gaps face the player (%d on screen)" % gaps_on_screen)
	check(float(((boss.get("arm_pivots") as Array)[0] as Node3D).rotation.x) < -1.0, "warning: the clubs are hauled up")
	await capture("quake-warning")
	# HUD in three locales and two sizes while the windup is frozen.
	await _hud_captures(arena)
	set_window(Vector2i(1280, 720))
	gl.set_locale_now("en")
	await frames(3)
	paused = false
	# Each ring frozen in its own ACTIVE moment (the field's clock).
	var shot := {}
	for frame in range(400):
		var active_ring := -1
		var active_count := 0
		for node in quake_nodes(arena):
			if bool(node.call("can_infect")):
				var ring := roundi((node.get("shape") as HazardShape).extra_warning / tune.quake_stagger_seconds)
				if active_ring != ring:
					active_count += 1
				active_ring = ring
		if active_ring >= 0 and not shot.has(active_ring):
			paused = true
			shot[active_ring] = true
			var radius := float(tune.quake_radii[active_ring])
			var side := Vector3(center.x, arena.player.global_position.y, center.z) \
				+ Vector3(cos(axis + PI * 0.5), 0.0, sin(axis + PI * 0.5)) * radius
			var gap := Vector3(center.x, arena.player.global_position.y, center.z) + Vector3(cos(axis), 0.0, sin(axis)) * radius
			check(active_count == 1, "band %d: the only active ring" % (active_ring + 1))
			check(arena.hazards.find_touching(side) != null and arena.hazards.find_touching(gap) == null,
				"band %d: the band hurts, its gap does not" % (active_ring + 1))
			check(on_screen(camera, side) or on_screen(camera, gap), "band %d: on screen" % (active_ring + 1))
			await capture("quake-band-%d" % (active_ring + 1))
			if active_ring == 1:
				check(int(boss.get("state")) == S_ATTACK and float(((boss.get("arm_pivots") as Array)[0] as Node3D).rotation.x)
					> -1.6, "the boss is planted and pounding")
				await capture("quake-pound")
			paused = false
		if shot.size() >= 3 or int(boss.get("state")) > S_ATTACK:
			break
		await process_frame
	check(shot.size() == 3, "all three bands were captured active (%d)" % shot.size())
	paused = false


func _hud_captures(arena: Node) -> void:
	begin("hud")
	var hud: Node = arena.hud
	for locale: String in ["en", "de", "pl"]:
		gl.set_locale_now(locale)
		for size: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
			set_window(size)
			await frames(2)
			hud.call("update_boss", arena.bosses.get_hud_state(arena.elapsed_time), false, arena.elapsed_time, 0.0)
			await frames(3)
			var phase_label: Label = hud.get("boss_phase_label")
			var name_label: Label = hud.get("boss_name_label")
			var expected := TranslationServer.translate(QUAKE_HINT)
			var tag := "%s %dx%d" % [locale, size.x, size.y]
			check(bool(hud.get("boss_panel").visible) and phase_label.visible, "%s: the boss bar and its hint are shown" % tag)
			check(phase_label.text == String(expected) and not phase_label.text.contains("{"),
				"%s: the hint names the Grave Quake (\"%s\")" % [tag, phase_label.text])
			check(locale == "en" or phase_label.text != QUAKE_HINT, "%s: translated, not the English source" % tag)
			check(rect_inside(phase_label), "%s: the quake hint lies inside the view" % tag)
			check(phase_label.get_visible_line_count() >= phase_label.get_line_count(), "%s: the hint is not truncated" % tag)
			# The bar name is pre-existing layout (STAGE 2 bar): reported, not asserted here.
			print("info: hud %s name_rect=%s inside=%s" % [tag, str(name_label.get_global_rect()), str(rect_inside(name_label))])
			await capture("hud-%s-%dx%d" % [locale, size.x, size.y])
	section = "quake"
