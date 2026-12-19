extends SceneTree

# ---------------------------------------------------------------------------
# ENEMY SPECIALISTS PIXEL (specialist pixel-art pass) regression: Jackal / Carrion Vulture /
# Burrowing Scorpion attack art driven by REAL spawned enemies (real
# SpawnDirector path, real physics ticks, real fairness gates and budget),
# HEADLESS-SAFE: only CPU-side state is read (ground uniforms the materials
# really hold, renderer records); no GPU instance read-back.
#
#   art        atlas built once, alpha 0/1, <= 6 colours + tinted outline per
#              cell, no TIME in any shader, COVER RULE: the drawn cells contain
#              every point of the exact circle / lane and exceed it by at most
#              the documented bound; the plane extents enclose every drawn cell
#   jackal     TELEGRAPH snapshot = lane (origin, continuous direction, width,
#              length) from the first frame, fill == state_time / telegraph,
#              one growl, one lunge, COMMITTED lane during the real charge,
#              scratches ON the actual travelled polyline at the spacing, none
#              after RECOVER; stagger (no lunge, no marks), wall stop (no mark
#              past the wall), budget refusal and off-screen gate (no art, no
#              cue), death mid-charge (everything cleared)
#   vulture    exact circle (strike_center, strike_radius) and committed lane;
#              ACTIVE exactly on the STRIKE ticks; ONE burst; RECOVER never
#              shows danger; warning -> dive -> impact once each; pause freeze;
#              a long step ends every accent without audio
#   scorpion   BURROW -> TUNNEL -> WARNING -> EMERGE -> WINDUP -> STRIKE ->
#              RECOVER: circle exact, mound on the real position, pebbles on
#              the real tunnel line, chips at EMERGE (harmless), sting ONLY at
#              STRIKE; the forced safety exit shows no strike art and plays no
#              rattle / sting
#   lifecycle  death, despawn (freed with the enemy), clear_attack_presentation
#              (result / travel / finale), PROCESS_MODE_DISABLED (finale)
#   rng        behavior_rng replay (no extra draws during real phases) and the
#              global RNG untouched by every renderer path
#   ab         two identical seeded runs, the second with rendering DETACHED:
#              per-tick state, position, strike centre, policy answers and the
#              event counters that gate every cue are identical
#   stress     per-enemy budgets: records, marks, nodes and materials bounded
#
#   <godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 \
#       --script res://tests/regression/enemy_specialists_pixel.gd
# --max-fps 60 keeps the wall clock (GameAudio's per-group min_interval) in
# step with the physics ticks, so one accepted play per real transition holds.
# Prints "SECTION ..." and "ENEMY SPECIALISTS PIXEL checks=N failures=M
# sections=K/K"; exits 1 on failure. All four persistence leases; the real
# settings/profile files are compared by SHA-256.
# ---------------------------------------------------------------------------

const Art := preload("res://scripts/presentation/enemy_specialist_pixel_art.gd")
const Fx := preload("res://scripts/presentation/enemy_specialist_pixel_fx.gd")
const GunArt := preload("res://scripts/presentation/gunslinger_pixel_art.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const JACKAL := "res://data/enemies/jackal.tres"
const VULTURE := "res://data/enemies/carrion_vulture.tres"
const SCORPION := "res://data/enemies/burrowing_scorpion.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const STEP := 1.0 / 60.0
# Checks per section, counted from the source (exact; no padding).
const SECTION_MINIMUMS := {"art": 10, "jackal": 19, "vulture": 14, "scorpion": 20, "lifecycle": 8, "rng": 4, "ab": 4,
	"stress": 6}

var checks := 0
var failures := 0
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


func begin(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = int(section_counts.get(section_name, 0))
	print("SECTION ", section_name)


func frames(count: int) -> void:
	for index in range(count):
		await process_frame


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
	_test_art()
	await _test_jackal()
	await _test_vulture()
	await _test_scorpion()
	await _test_lifecycle()
	await _test_rng()
	await _test_ab()
	await _test_stress()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	await create_timer(0.3, true, false, true).timeout
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for section_name: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(SECTION_MINIMUMS[section_name])])
		else:
			complete += 1
	print("ENEMY SPECIALISTS PIXEL checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


# ---------------------------------------------------------------- helpers --

func new_arena(seed_value: int = 4242) -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", seed_value)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	return arena


func spawn(arena: Node, path: String, offset: Vector3) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(path) as EnemyDefinition, {}, arena.player.global_position + offset)
	if enemy != null:
		enemy.set_physics_process(false)
		enemy.set("screen_check_override", 1)
	return enemy


func quiet() -> void:
	ga.stop_all_sfx()
	ga.reset_stats()


# GameAudio throttles a group by real time. Under accelerated headless
# playback the entire windup can otherwise finish inside one audio interval.
# Only wait between steps of a frozen test enemy, never change the mixer.
func wait_for_cue_gap(next: StringName) -> void:
	var bank := preload("res://scripts/audio/sound_bank.gd")
	var spec: Dictionary = bank.get_sfx_spec(next)
	var group: StringName = spec.get("group", next)
	var last: Dictionary = ga.get("_last_group_start_msec")
	var until := int(last.get(group, 0)) + ceili(float(spec.get("min_interval", 0.0)) * 1000.0)
	var timeout := Time.get_ticks_msec() + 1500
	while Time.get_ticks_msec() < timeout:
		if Time.get_ticks_msec() >= until and ga.get_active_voice_count(group) < int(spec.get("max_voices", 4)):
			return
		await process_frame


func played(id: StringName) -> int:
	return int(ga.sfx_counts.get(id, 0))


func _step_ticks(enemy: Node) -> int:
	# The enemy's real physics step from one physics_frame to the next process
	# frame; returns how many ticks it really processed (catch-up included).
	var extra := [0]
	var count_extra := func() -> void: extra[0] = int(extra[0]) + 1
	enemy.set_physics_process(true)
	await physics_frame
	physics_frame.connect(count_extra)
	await process_frame
	physics_frame.disconnect(count_extra)
	if is_instance_valid(enemy):
		enemy.set_physics_process(false)
	return 1 + int(extra[0])


func one_tick(enemy: Node) -> void:
	# EXACTLY one physics tick of this enemy: physics_frame fires before the
	# nodes process, so the enemy runs between the two signals only.
	enemy.set_physics_process(true)
	await physics_frame
	await physics_frame
	if is_instance_valid(enemy):
		enemy.set_physics_process(false)


func step(enemy: Node, seconds: float) -> void:
	var done := 0
	var count := int(ceilf(seconds / STEP))
	while done < count and is_instance_valid(enemy) and not bool(enemy.get("is_dead")):
		done += await _step_ticks(enemy)


func state_name(enemy: Node) -> String:
	if enemy.has_method("get_specialist_state_name"):
		return String(enemy.call("get_specialist_state_name"))
	var table: Dictionary = enemy.get_script().get_script_constant_map()["JackalState"]
	for key: Variant in table:
		if int(table[key]) == int(enemy.get("state")):
			return String(key)
	return "?"


func step_until(enemy: Node, wanted: String, limit: float) -> bool:
	var elapsed := 0.0
	while elapsed < limit:
		if not is_instance_valid(enemy):
			return false
		if state_name(enemy) == wanted:
			return true
		elapsed += STEP * float(await _step_ticks(enemy))
	return is_instance_valid(enemy) and state_name(enemy) == wanted


func fx_of(enemy: Node) -> Fx:
	return enemy.get("pixel_fx") as Fx


func lane_shown(jackal: Node) -> bool:
	var lane := jackal.get("lane") as MeshInstance3D
	return lane != null and lane.visible


func ask(enemy: Node, method: StringName) -> bool:
	return bool(enemy.call(method))


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func ground_entry(enemy: Node, slot: String) -> Dictionary:
	var ground := fx_of(enemy).ground()
	return ground.get(slot, {}) as Dictionary


func lane_ok(entry: Dictionary, origin: Vector3, direction: Vector3, half_width: float, length: float) -> bool:
	# The slot really holds the snapshot: exact uniforms, node at the lane
	# centre, local -Z along the (continuous) direction, extent covering it.
	if entry.is_empty():
		return false
	var placed: Transform3D = entry["transform"]
	var flat_dir := Vector3(direction.x, 0.0, direction.z).normalized()
	var center := origin + flat_dir * (length * 0.5)
	var forward := (placed.basis * Vector3(0.0, 0.0, -1.0))
	forward.y = 0.0
	var half: Vector2 = entry["half_size"]
	var want := Art.lane_half_extent(half_width, length)
	return float(entry["half_width"]) == half_width and float(entry["length"]) == length \
		and flat(placed.origin, center) <= 0.0001 and forward.normalized().distance_to(flat_dir) <= 0.0001 \
		and half.is_equal_approx(want) and is_equal_approx(forward.length(), want.y * 2.0)


func circle_ok(entry: Dictionary, center: Vector3, radius: float) -> bool:
	if entry.is_empty():
		return false
	var placed: Transform3D = entry["transform"]
	var half: Vector2 = entry["half_size"]
	return float(entry["radius"]) == radius and flat(placed.origin, center) <= 0.0001 \
		and half.is_equal_approx(Vector2.ONE * Art.circle_half_extent(radius)) \
		and is_equal_approx(placed.basis.x.length(), Art.circle_half_extent(radius) * 2.0)


func point_on_polyline(point: Vector3, path: Array[Vector3], tolerance: float) -> bool:
	for index in range(path.size() - 1):
		var a := Vector2(path[index].x, path[index].z)
		var b := Vector2(path[index + 1].x, path[index + 1].z)
		var p := Vector2(point.x, point.z)
		if Geometry2D.get_closest_point_to_segment(p, a, b).distance_to(p) <= tolerance:
			return true
	return false


func effect_points(fx: Fx, effect: int) -> Array[Vector3]:
	var result: Array[Vector3] = []
	for entry: Dictionary in fx.records():
		if int(entry["effect"]) == effect:
			result.append(entry["point"] as Vector3)
	return result


func shader_code_only(code: String) -> String:
	# The shader source with // line and /* block */ comments removed (a
	# comment may legitimately say "No TIME"); string literals do not exist in
	# Godot shading language.
	var result := ""
	var index := 0
	while index < code.length():
		if code.substr(index, 2) == "//":
			var stop := code.find("\n", index)
			index = code.length() if stop < 0 else stop
		elif code.substr(index, 2) == "/*":
			var close := code.find("*/", index + 2)
			index = code.length() if close < 0 else close + 2
			result += " "
		else:
			result += code[index]
			index += 1
	return result


func has_identifier(code: String, identifier: String) -> bool:
	var pattern := RegEx.create_from_string("(?<![A-Za-z0-9_])" + identifier + "(?![A-Za-z0-9_])")
	return pattern.search(code) != null


# -------------------------------------------------------------------- art --

func _test_art() -> void:
	begin("art")
	Art.prewarm()
	Art.prewarm()
	check(Art.atlas_builds == 1 and Art.cell_count() > 0, "the shared atlas is built once (%d cells)" % Art.cell_count())
	var binary := true
	var palette_ok := true
	var outlined := true
	for kind: int in [Art.Kind.SCRATCH, Art.Kind.BURST, Art.Kind.MOUND, Art.Kind.PEBBLE, Art.Kind.CHIPS, Art.Kind.STING]:
		var outline: Color = Art.colors_for(kind)[Art.K_OUTLINE]
		for frame in range(Art.frame_count(kind)):
			var image := Art.cell_image(kind, frame)
			var colours := {}
			var has_outline := false
			for y in range(image.get_height()):
				for x in range(image.get_width()):
					var texel := image.get_pixel(x, y)
					if texel.a > 0.001 and texel.a < 0.999:
						binary = false
					if texel.a > 0.5:
						colours[texel.to_html(false)] = true
						# RGBA8 storage: compare within one quantization step.
						if absf(texel.r - outline.r) <= 0.006 and absf(texel.g - outline.g) <= 0.006 \
								and absf(texel.b - outline.b) <= 0.006:
							has_outline = true
			palette_ok = palette_ok and colours.size() <= 6 and colours.size() >= 2
			outlined = outlined and has_outline
	check(binary, "every atlas texel is fully opaque or fully transparent")
	check(palette_ok, "every cell uses 2..6 colours including its outline")
	check(outlined, "every cell has its dark tinted one-texel outline")
	# The TIME / render_mode checks read the shader SOURCE WITHOUT COMMENTS (the
	# helpful "No TIME" comment stays) and match whole identifiers only.
	var ground_code := shader_code_only(Art.GROUND_SHADER_CODE)
	var upright_code := shader_code_only(GunArt.SHADER_CODE)
	check(not has_identifier(ground_code, "TIME") and not has_identifier(upright_code, "TIME")
		and has_identifier(ground_code, "depth_draw_never") and not has_identifier(ground_code, "depth_test_disabled")
		and Art.GROUND_SHADER_CODE.contains("No TIME"),
		"no shader TIME clock; the ground warning keeps the depth test (no no_depth_test)")
	check(GunArt.SHADER_CODE.contains("filter_nearest") and GunArt.SHADER_CODE.contains("ALPHA_SCISSOR_THRESHOLD"),
		"upright sprites: nearest filter and alpha scissor (hard edges)")
	# COVER RULE, circles: every sampled point of the exact disc is in a drawn
	# cell; every drawn cell lies within radius + one cell diagonal and inside
	# the plane extent.
	# Every sample is kept, the outer ring (r == radius) and the far lane end /
	# lane sides included. A sample is covered when a CLOSED drawn cell holds it
	# (Art NUMERICS: closed-edge convention, COVER_EPSILON = 10 um). Samples the
	# naive floor() cell alone would miss are printed with their error, and that
	# error must itself be sub-texel (<= COVER_EPSILON past a drawn edge).
	var circle_cover := true
	var circle_bound := true
	var circle_edge := 0
	var circle_worst := 0.0
	var circle_misses: Array[String] = []
	for radius: float in [0.5, 1.2345, 1.6, 1.7, 2.5]:
		for ring in range(0, 21):
			var r := radius * float(ring) / 20.0
			for index in range(144):
				var angle := TAU * float(index) / 144.0
				var offset := Vector2(cos(angle), sin(angle)) * r
				if not Art.circle_point_covered(offset, radius):
					circle_cover = false
					if circle_misses.size() < 8:
						circle_misses.append("R=%.4f r=%.6f a=%d (%.9f, %.9f) cell %s" % [radius, r, index, offset.x, offset.y,
							str(Art.circle_cell_of(offset))])
					continue
				var naive := Art.circle_cell_of(offset)
				var low := Vector2(naive) * Art.CELL_SIZE
				var excess := Vector2.ZERO.clamp(low, low + Vector2(Art.CELL_SIZE, Art.CELL_SIZE)).length() - radius
				if excess > 0.0:
					circle_edge += 1
					circle_worst = maxf(circle_worst, excess)
					if circle_edge <= 4:
						print("info: circle closed-edge sample R=%.4f a=%d (%.9f, %.9f) floor cell %s nearest-corner error %.9f m"
							% [radius, index, offset.x, offset.y, str(naive), excess])
		var span := ceili(Art.circle_half_extent(radius) / Art.CELL_SIZE) + 2
		for cy in range(-span, span):
			for cx in range(-span, span):
				if not Art.covered_circle(Vector2i(cx, cy), radius):
					continue
				var far := Vector2(maxf(absf(float(cx)), absf(float(cx + 1))), maxf(absf(float(cy)), absf(float(cy + 1)))) * Art.CELL_SIZE
				if far.length() > radius + Art.COVER_MAX_CIRCLE or far.x > Art.circle_half_extent(radius) \
						or far.y > Art.circle_half_extent(radius):
					circle_bound = false
	print("info: circle cover: %d closed-edge samples, worst floor-cell error %.9f m (tolerance %.9f m); misses %s"
		% [circle_edge, circle_worst, Art.COVER_EPSILON, str(circle_misses)])
	check(circle_cover and circle_worst <= Art.COVER_EPSILON,
		"circle cells contain every sampled point of the exact strike disc (never shrunk)")
	check(circle_bound, "circle cells exceed the exact radius by <= %.4f m and stay inside the plane extent" % Art.COVER_MAX_CIRCLE)
	var lane_cover := true
	var lane_bound := true
	var lane_edge := 0
	var lane_worst := 0.0
	var lane_misses: Array[String] = []
	for half_width: float in [0.15, 0.275, 0.5, 0.73, 1.5]:
		for length: float in [1.0, 4.0, 8.0, 9.87]:
			var lane_cols := Art.lane_columns(half_width)
			for iy in range(0, 41):
				for ix in range(0, 21):
					var across := -half_width + 2.0 * half_width * float(ix) / 20.0
					var along := length * float(iy) / 40.0
					if not Art.lane_point_covered(across, along, half_width, length):
						lane_cover = false
						if lane_misses.size() < 8:
							lane_misses.append("hw=%.3f L=%.2f (%.9f, %.9f) cell %s" % [half_width, length, across, along,
								str(Art.lane_cell_of(across, along, half_width))])
						continue
					var naive := Art.lane_cell_of(across, along, half_width)
					if Art.covered_lane(naive, half_width, length):
						continue
					# Distance from the sample to the drawn block [0, cols] x [0, rows].
					var shifted := across + float(lane_cols) * Art.CELL_SIZE * 0.5
					var rows_drawn := ceili(length / Art.CELL_SIZE - 0.000001)
					while rows_drawn > 0 and not Art.covered_lane(Vector2i(0, rows_drawn - 1), half_width, length):
						rows_drawn -= 1
					var gap := maxf(maxf(-shifted, shifted - float(lane_cols) * Art.CELL_SIZE),
						maxf(-along, along - float(rows_drawn) * Art.CELL_SIZE))
					lane_edge += 1
					lane_worst = maxf(lane_worst, gap)
					if lane_edge <= 4:
						print("info: lane closed-edge sample hw=%.3f L=%.2f (%.9f, %.9f) floor cell %s outside-by %.9f m"
							% [half_width, length, across, along, str(naive), gap])
			var columns := Art.lane_columns(half_width)
			var extra := (float(columns) * Art.CELL_SIZE - 2.0 * half_width) * 0.5
			var rows := 0
			while Art.covered_lane(Vector2i(0, rows), half_width, length):
				rows += 1
			var end_over := float(rows) * Art.CELL_SIZE - length
			var half := Art.lane_half_extent(half_width, length)
			if extra > Art.COVER_MAX_LANE_SIDE + 0.000001 or end_over >= Art.COVER_MAX_LANE_END or end_over < -0.000001 \
					or float(columns) * Art.CELL_SIZE * 0.5 > half.x or float(rows) * Art.CELL_SIZE > half.y * 2.0:
				lane_bound = false
	print("info: lane cover: %d closed-edge samples, worst outside-by %.9f m (tolerance %.9f m); misses %s"
		% [lane_edge, lane_worst, Art.COVER_EPSILON, str(lane_misses)])
	check(lane_cover and lane_worst <= Art.COVER_EPSILON, "lane cells contain every sampled point of the exact lane (never shrunk)")
	check(lane_bound, "lane cells exceed the lane by <= %.2f m per side and < %.2f m at the end, inside the plane extent"
		% [Art.COVER_MAX_LANE_SIDE, Art.COVER_MAX_LANE_END])


# ----------------------------------------------------------------- jackal --

func _jackal_ready(jackal: Node) -> void:
	jackal.set("cooldown_remaining", 0.0)
	jackal.set("circle_duration", 0.0)


func _test_jackal() -> void:
	begin("jackal")
	var arena: Node = await new_arena()
	var home: Vector3 = arena.player.global_position
	var jackal := spawn(arena, JACKAL, Vector3(5.1, 0.0, 2.3))
	check(jackal != null and fx_of(jackal) != null and fx_of(jackal).family == Art.FAMILY_JACKAL,
		"a Jackal spawns through the real director with its pixel renderer")
	if jackal == null:
		return
	var attack: ChargeAttack = jackal.get("attack")
	quiet()
	_jackal_ready(jackal)
	var telegraphed := await step_until(jackal, "TELEGRAPH", 6.0)
	var fx := fx_of(jackal)
	var origin: Vector3 = jackal.get("charge_origin")
	var direction: Vector3 = jackal.get("charge_direction")
	check(telegraphed and played(&"jackal_growl") == 1 and played(&"jackal_lunge") == 0,
		"real gates -> TELEGRAPH: ONE growl, no lunge")
	# The node's -Z equals the snapshotted direction within 1e-4: a continuous
	# yaw (an octant snap would be off by up to 22.5 degrees).
	check(lane_ok(ground_entry(jackal, "lane"), origin, direction, attack.lane_width * 0.5, attack.charge_distance),
		"the lane slot holds the exact snapshot from the first frame (yaw %.4f rad)" % atan2(direction.x, direction.z))
	check(int(ground_entry(jackal, "lane")["phase"]) == Art.PHASE_WARNING and lane_shown(jackal),
		"TELEGRAPH shows the WARNING phase")
	# Every real tick: fill == state_time / telegraph, geometry never shrinks.
	var fill_ok := true
	var footprint_ok := true
	var last_fill := -1.0
	while state_name(jackal) == "TELEGRAPH":
		var entry := ground_entry(jackal, "lane")
		var want := clampf(float(jackal.get("state_time")) / attack.telegraph_seconds, 0.0, 1.0)
		if absf(float(entry["progress"]) - want) > 0.0001 or float(entry["progress"]) < last_fill:
			fill_ok = false
		last_fill = float(entry["progress"])
		if not lane_ok(entry, origin, direction, attack.lane_width * 0.5, attack.charge_distance):
			footprint_ok = false
		await _step_ticks(jackal)
	check(fill_ok and last_fill > 0.9, "the warning fill is progressive and equals the telegraph clock (last %.3f)" % last_fill)
	check(footprint_ok, "the full lane footprint is shown unchanged through the whole telegraph")
	check(state_name(jackal) == "CHARGE" and played(&"jackal_lunge") == 1 and played(&"jackal_growl") == 1,
		"the REAL charge: ONE lunge, still one growl")
	check(int(ground_entry(jackal, "lane")["phase"]) == Art.PHASE_COMMITTED, "the sprint lights the full lane (COMMITTED)")
	# The first charge step already moved (CHARGE starts inside that step's
	# behaviour), so the polyline starts at the snapshotted, standing origin.
	var path: Array[Vector3] = [origin, jackal.global_position]
	while state_name(jackal) == "CHARGE":
		await one_tick(jackal)
		path.append(jackal.global_position)
	var marks := effect_points(fx, Art.Effect.SCRATCH)
	var on_path := true
	for point in marks:
		on_path = on_path and point_on_polyline(point, path, 0.005)
	var travelled := 0.0
	for index in range(path.size() - 1):
		travelled += flat(path[index], path[index + 1])
	var expected := mini(Fx.MARKS_PER_TRAVEL, floori(travelled / Fx.JACKAL_SPACING + 0.5))
	check(marks.size() >= 2 and on_path, "%d scratches lie ON the actually travelled path (%.2f m)" % [marks.size(), travelled])
	check(int(fx.spawned[Art.Effect.SCRATCH]) == expected and fx.travel_marks() == expected,
		"marks are spaced %.1f m along the actual travel (%d, expected %d)" % [Fx.JACKAL_SPACING, fx.travel_marks(), expected])
	check(state_name(jackal) == "RECOVER" and not lane_shown(jackal) and fx.lane_phase() == Art.PHASE_HIDDEN,
		"RECOVER hides the lane")
	var spawned_after := int(fx.spawned[Art.Effect.SCRATCH])
	await step(jackal, Art.effect_seconds(Art.Effect.SCRATCH) + 0.1)
	check(int(fx.spawned[Art.Effect.SCRATCH]) == spawned_after and fx.live_count() == 0,
		"recovery adds no mark and the short remnants expire")
	check(played(&"jackal_lunge") == 1 and played(&"jackal_growl") == 1, "no per-step or end cue was added")
	jackal.queue_free()
	await frames(2)
	# Stagger: a strong knockback cancels the telegraph -> no lunge, no mark.
	var staggered := spawn(arena, JACKAL, Vector3(-4.6, 0.0, 3.1))
	quiet()
	_jackal_ready(staggered)
	await step_until(staggered, "TELEGRAPH", 6.0)
	staggered.call("apply_knockback", Vector3(1.0, 0.0, 0.0), 12.0)
	await step(staggered, 0.5)
	check(state_name(staggered) == "RECOVER" and int(staggered.get("staggers")) == 1 and not lane_shown(staggered),
		"a stagger goes to RECOVER and hides the lane")
	check(played(&"jackal_lunge") == 0 and int(fx_of(staggered).spawned[Art.Effect.SCRATCH]) == 0,
		"a cancelled charge plays no lunge and draws no trace")
	staggered.queue_free()
	await frames(2)
	# Wall stop: a static wall across the real lane.
	var walled := spawn(arena, JACKAL, Vector3(4.0, 0.0, -3.6))
	_jackal_ready(walled)
	await step_until(walled, "TELEGRAPH", 6.0)
	var wall_origin: Vector3 = walled.get("charge_origin")
	var wall_dir: Vector3 = walled.get("charge_direction")
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(6.0, 3.0, 0.4)
	shape.shape = box
	wall.add_child(shape)
	arena.add_child(wall)
	wall.global_transform = Transform3D(Basis(Vector3.UP, atan2(wall_dir.x, wall_dir.z)), wall_origin + wall_dir * 3.0 + Vector3.UP * 1.5)
	await physics_frame
	await step_until(walled, "CHARGE", 2.0)
	await step_until(walled, "RECOVER", 2.0)
	var reached := flat(walled.global_position, wall_origin)
	var beyond := false
	for point in effect_points(fx_of(walled), Art.Effect.SCRATCH):
		if (point - wall_origin).dot(wall_dir) > 3.0 - 0.2 + 0.001:
			beyond = true
	check(reached < 3.0 and not beyond and not lane_shown(walled),
		"a wall stops the charge at %.2f m: no mark past the wall, lane hidden" % reached)
	wall.queue_free()
	walled.queue_free()
	await frames(2)
	# Death mid-charge clears lane and marks at once.
	var dying := spawn(arena, JACKAL, Vector3(-5.0, 0.0, -2.2))
	_jackal_ready(dying)
	await step_until(dying, "CHARGE", 6.0)
	await step(dying, 0.15)
	var dying_fx := fx_of(dying)
	dying.call("take_hit", 1.0e6)
	check(bool(dying.get("is_dead")) and dying_fx.lane_phase() == Art.PHASE_HIDDEN and dying_fx.live_count() == 0
		and dying_fx.drawn_instances == 0, "death mid-charge hides the lane and every mark at once")
	await frames(4)
	# Budget refusal: the real ChargeAttack group gate is full.
	var holders: Array[Node] = []
	for index in range(attack.max_concurrent_attackers):
		var holder := Node.new()
		arena.add_child(holder)
		holder.add_to_group(&"charge_attackers")
		holders.append(holder)
	var refused := spawn(arena, JACKAL, Vector3(5.2, 0.0, 1.0))
	quiet()
	_jackal_ready(refused)
	await step(refused, 3.0)
	check(state_name(refused) != "TELEGRAPH" and int(refused.get("telegraphs_started")) == 0 and not lane_shown(refused)
		and played(&"jackal_growl") == 0, "a full attacker group: no telegraph, no lane, no growl")
	for holder in holders:
		holder.queue_free()
	# Off-screen gate.
	refused.set("screen_check_override", 0)
	_jackal_ready(refused)
	await step(refused, 3.0)
	check(int(refused.get("telegraphs_started")) == 0 and not lane_shown(refused) and played(&"jackal_growl") == 0,
		"off screen: no telegraph, no lane, no growl")
	arena.player.global_position = home


# ---------------------------------------------------------------- vulture --

func _test_vulture() -> void:
	begin("vulture")
	var arena: Node = await new_arena()
	var vulture := spawn(arena, VULTURE, Vector3(0.0, 0.0, -9.0))
	check(vulture != null and fx_of(vulture).family == Art.FAMILY_VULTURE and vulture.get("marker") == fx_of(vulture).circle_node(),
		"a Vulture opts into the pixel marker")
	if vulture == null:
		return
	var dive: DiveAttack = vulture.get("dive")
	var lane_width := float(vulture.get_script().get_script_constant_map()["LANE_WIDTH"])
	var fx := fx_of(vulture)
	quiet()
	await step_until(vulture, "CIRCLE", 4.0)
	vulture.call("debug_ready_attack")
	var warned := await step_until(vulture, "WARNING", 4.0)
	var center: Vector3 = vulture.get("strike_center")
	var origin: Vector3 = vulture.get("dive_origin")
	var distance := float(vulture.get("dive_distance"))
	check(warned and circle_ok(ground_entry(vulture, "circle"), center, dive.strike_radius)
		and int(ground_entry(vulture, "circle")["phase"]) == Art.PHASE_WARNING,
		"WARNING: the circle holds the fixed strike_center and the exact strike_radius")
	check(distance > 0.2 and ask(vulture, &"is_lane_visible")
		and lane_ok(ground_entry(vulture, "lane"), origin, center - origin, lane_width * 0.5, distance),
		"the committed approach lane holds dive_origin -> strike_center (%.2f m)" % distance)
	check(not ask(vulture, &"can_take_damage") and not ask(vulture, &"can_infect"),
		"untargetable and harmless while warning (policy unchanged)")
	# Every real tick until ASCEND: ACTIVE exactly on the STRIKE ticks.
	var strike_ticks := 0
	var active_ticks := 0
	var mismatch := 0
	var danger_after := false
	var progress_ok := true
	var last_progress := -1.0
	var guard := 0
	while state_name(vulture) != "ASCEND" and guard < 600:
		guard += 1
		var current := state_name(vulture)
		if current == "DIVE":
			await wait_for_cue_gap(&"vulture_impact")
		var phase := fx.circle_phase()
		if current == "WARNING":
			var progress := float(ground_entry(vulture, "circle")["progress"])
			progress_ok = progress_ok and progress >= last_progress
			last_progress = progress
		if current == "STRIKE":
			strike_ticks += 1
		if phase == Art.PHASE_ACTIVE:
			active_ticks += 1
		if (current == "STRIKE") != (phase == Art.PHASE_ACTIVE):
			mismatch += 1
		if current == "RECOVER" and ask(vulture, &"is_marker_visible"):
			danger_after = true
		await one_tick(vulture)
	check(progress_ok and last_progress > 0.9, "the circle fill grows through the warning (last %.3f)" % last_progress)
	check(strike_ticks > 0 and mismatch == 0 and active_ticks == strike_ticks,
		"the circle is ACTIVE on exactly the %d STRIKE ticks" % strike_ticks)
	check(not danger_after and fx.remnants_drawn == 1, "RECOVER shows only the harmless remnant, never danger")
	check(int(fx.spawned[Art.Effect.BURST]) == 1 and fx.strikes_drawn == 1, "ONE sand burst at the ONE real landing")
	check(played(&"vulture_warning") == 1 and played(&"vulture_dive") == 1 and played(&"vulture_impact") == 1,
		"warning -> dive -> impact: one cue each")
	await step(vulture, 0.4)
	check(fx.circle_phase() == Art.PHASE_HIDDEN and not ask(vulture, &"is_lane_visible") and fx.live_count() == 0,
		"ASCEND / flight: nothing is marked dangerous")
	# Pause freeze: the tree is paused; the renderer clock stands still.
	vulture.call("debug_ready_attack")
	await step_until(vulture, "WARNING", 6.0)
	var frozen := fx.clock()
	var frozen_progress := float(ground_entry(vulture, "circle")["progress"])
	paused = true
	vulture.set_physics_process(true)
	for index in range(12):
		await physics_frame
	vulture.set_physics_process(false)
	paused = false
	check(fx.clock() == frozen and float(ground_entry(vulture, "circle")["progress"]) == frozen_progress,
		"a paused tree freezes the renderer clock and the warning fill")
	# A long step ends every accent: no catch-up, no audio from the renderer.
	quiet()
	fx.spawn_effect(Art.Effect.BURST, center)
	fx.advance(10.0)
	check(fx.live_count() == 0 and int(ga.stats["played"]) == 0, "a 10 s step ends the burst without any cue")
	check(fx.circle_phase() == Art.PHASE_WARNING, "a long renderer step never ends or shrinks a live warning")
	await step_until(vulture, "STRIKE", 4.0)
	await step(vulture, 0.05)
	fx.advance(10.0)
	check(fx.circle_phase() == Art.PHASE_ACTIVE or state_name(vulture) != "STRIKE",
		"a long renderer step never ends a live strike (the state machine does)")


# --------------------------------------------------------------- scorpion --

func _test_scorpion() -> void:
	begin("scorpion")
	var arena: Node = await new_arena()
	var home: Vector3 = arena.player.global_position
	var scorpion := spawn(arena, SCORPION, Vector3(0.0, 0.0, -7.0))
	check(scorpion != null and fx_of(scorpion).family == Art.FAMILY_SCORPION, "a Scorpion opts into the pixel marker")
	if scorpion == null:
		return
	var burrow: BurrowAttack = scorpion.get("burrow")
	var fx := fx_of(scorpion)
	quiet()
	scorpion.call("debug_ready_attack")
	check(await step_until(scorpion, "BURROW", 3.0), "SURFACE -> BURROW through the real gates")
	var center: Vector3 = scorpion.get("strike_center")
	var origin: Vector3 = scorpion.get("tunnel_origin")
	check(circle_ok(ground_entry(scorpion, "circle"), center, burrow.strike_radius) and played(&"scorpion_burrow") == 1,
		"BURROW: the exact fixed circle and ONE burrow cue")
	arena.player.global_position = home + Vector3(-6.0, 0.0, 0.0)
	check(await step_until(scorpion, "TUNNEL", 2.0) and ask(scorpion, &"is_trace_visible"), "TUNNEL: the pixel mound is shown")
	var path: Array[Vector3] = [scorpion.global_position]
	var mound_ok := true
	while state_name(scorpion) == "TUNNEL":
		await one_tick(scorpion)
		path.append(scorpion.global_position)
		mound_ok = mound_ok and (ask(scorpion, &"is_trace_visible") or state_name(scorpion) != "TUNNEL")
	var pebbles := effect_points(fx, Art.Effect.PEBBLE)
	var line: Array[Vector3] = [origin, center]
	var on_line := true
	for point in pebbles:
		on_line = on_line and point_on_polyline(point, line, 0.005) and point_on_polyline(point, path, 0.005)
	check(int(fx.spawned[Art.Effect.PEBBLE]) >= 1 and on_line and fx.travel_marks() <= Fx.MARKS_PER_TRAVEL and mound_ok,
		"%d pebbles lie on the real tunnel line (bounded); the mound follows every tunnel tick" % int(fx.spawned[Art.Effect.PEBBLE]))
	check(state_name(scorpion) == "WARNING" and played(&"scorpion_warning") == 1 and ask(scorpion, &"is_trace_visible")
		and ask(scorpion, &"is_marker_visible"), "WARNING: one rumble cue, mound and circle shown")
	var fill_before := float(ground_entry(scorpion, "circle")["progress"])
	await step(scorpion, burrow.warning_seconds * 0.5)
	check(float(ground_entry(scorpion, "circle")["progress"]) > fill_before + 0.3, "the circle fill counts down the warning")
	await wait_for_cue_gap(&"scorpion_emerge")
	check(await step_until(scorpion, "EMERGE", 2.0) and int(fx.spawned[Art.Effect.CHIPS]) == 1 and played(&"scorpion_emerge") == 1,
		"EMERGE: ONE chips burst, ONE emerge cue")
	check(not ask(scorpion, &"can_infect") and int(fx.spawned[Art.Effect.STING]) == 0
		and fx.circle_phase() == Art.PHASE_WARNING and played(&"scorpion_sting") == 0,
		"emergence is harmless: no sting art, no ACTIVE circle, no sting cue")
	await wait_for_cue_gap(&"scorpion_rattle")
	check(await step_until(scorpion, "WINDUP", 2.0) and played(&"scorpion_rattle") == 1 and int(fx.spawned[Art.Effect.STING]) == 0,
		"WINDUP: ONE rattle, still no sting art")
	await wait_for_cue_gap(&"scorpion_sting")
	check(await step_until(scorpion, "STRIKE", 2.0) and int(fx.spawned[Art.Effect.STING]) == 1
		and fx.circle_phase() == Art.PHASE_ACTIVE and played(&"scorpion_sting") == 1,
		"STRIKE: ONE sting cut, ACTIVE circle, ONE sting cue")
	var stings := effect_points(fx, Art.Effect.STING)
	check(stings.size() == 1 and flat(stings[0], center) <= 0.0001, "the sting cut sits on the fixed strike_center")
	check(await step_until(scorpion, "RECOVER", 1.0) and not ask(scorpion, &"is_marker_visible")
		and fx.circle_phase() == Art.PHASE_REMNANT, "RECOVER: a harmless remnant, no danger marker")
	await step(scorpion, 0.4)
	check(fx.circle_phase() == Art.PHASE_HIDDEN and not ask(scorpion, &"is_trace_visible"), "the remnant ends; the mound is gone")
	var names: Array = []
	var table: Dictionary = scorpion.get_script().get_script_constant_map()["ScorpionState"]
	for value: int in scorpion.get("state_history"):
		for key: Variant in table:
			if int(table[key]) == value:
				names.append(String(key))
	check(names.slice(names.find("BURROW"), names.find("RECOVER") + 1) == ["BURROW", "TUNNEL", "WARNING", "EMERGE", "WINDUP",
		"STRIKE", "RECOVER"], "the real phase chain is unchanged %s" % str(names))
	# Forced safety exit: surfaces visually, never strike art or strike cue.
	# The player is restored HOME BEFORE the spawn: spawn() places the enemy
	# relative to the CURRENT player, so the 7 m offset is the real distance
	# the fairness gate sees (>= burrow_min_distance; no production change).
	arena.player.global_position = home
	var forced := spawn(arena, SCORPION, Vector3(7.0, 0.0, 0.0))
	var forced_fx := fx_of(forced)
	var forced_distance := flat(forced.global_position, arena.player.global_position)
	quiet()
	forced.call("debug_ready_attack")
	var forced_burrow: bool = await step_until(forced, "BURROW", 3.0)
	var forced_tunnel := false
	if forced_burrow:
		forced_tunnel = await step_until(forced, "TUNNEL", 4.0)
	check(forced_distance >= burrow.burrow_min_distance and forced_distance <= burrow.burrow_max_distance
		and forced_burrow and forced_tunnel and int(forced.get("burrows_started")) == 1,
		"the forced Scorpion is really admitted at %.2f m: BURROW %s -> TUNNEL %s" % [forced_distance, forced_burrow, forced_tunnel])
	forced.set("hidden_time", float(burrow.max_hidden_seconds) + 0.01)
	await _step_ticks(forced)
	check(state_name(forced) == "EMERGE" and int(forced.get("forced_surfacings")) == 1 and not ask(forced, &"is_marker_visible")
		and forced_fx.circle_phase() == Art.PHASE_HIDDEN, "the safety exit surfaces with the circle hidden")
	var active_seen := false
	var guard := 0
	while state_name(forced) != "SURFACE" and guard < 400:
		guard += 1
		active_seen = active_seen or forced_fx.circle_phase() == Art.PHASE_ACTIVE
		await _step_ticks(forced)
	check(not active_seen and int(forced_fx.spawned[Art.Effect.STING]) == 0 and forced_fx.strikes_drawn == 0
		and forced_fx.remnants_drawn == 0, "the safety exit never draws a strike, sting or remnant")
	check(played(&"scorpion_sting") == 0 and played(&"scorpion_rattle") == 0 and int(forced.get("strikes")) == 0,
		"the safety exit plays no rattle and no sting")
	check(int(forced_fx.spawned[Art.Effect.CHIPS]) == 1, "it may show its surfacing chips (one)")


# -------------------------------------------------------------- lifecycle --

func _test_lifecycle() -> void:
	begin("lifecycle")
	var arena: Node = await new_arena()
	# Death during the WINDUP (hittable): circle and accents cleared at once.
	var scorpion := spawn(arena, SCORPION, Vector3(0.0, 0.0, -7.0))
	scorpion.call("debug_ready_attack")
	await step_until(scorpion, "WINDUP", 6.0)
	var fx := fx_of(scorpion)
	quiet()
	scorpion.call("take_hit", 1.0e6)
	check(bool(scorpion.get("is_dead")) and fx.circle_phase() == Art.PHASE_HIDDEN and fx.live_count() == 0
		and not fx.mound_visible(), "death clears the circle, chips and mound at once")
	check(played(&"scorpion_sting") == 0 and fx.strikes_drawn == 0, "death never shows or plays a strike")
	# The existing lethal squash tween (0.08 s) frees the body, and with it the renderer.
	await create_timer(0.3).timeout
	check(not is_instance_valid(fx), "the renderer is freed with the dead enemy")
	# Despawn (distance clean-up path: remove + free) frees the renderer.
	var vulture := spawn(arena, VULTURE, Vector3(0.0, 0.0, -9.0))
	await step_until(vulture, "CIRCLE", 4.0)
	vulture.call("debug_ready_attack")
	await step_until(vulture, "WARNING", 4.0)
	var vulture_fx := fx_of(vulture)
	vulture.get_parent().remove_child(vulture)
	vulture.queue_free()
	await frames(3)
	check(not is_instance_valid(vulture_fx) and arena.director.attack_budget.active_count() == 0,
		"despawn frees the renderer and releases the slot")
	# CombatController.clear_attack_presentation (result / travel / finale).
	var jackal := spawn(arena, JACKAL, Vector3(5.1, 0.0, 2.3))
	_jackal_ready(jackal)
	await step_until(jackal, "TELEGRAPH", 6.0)
	arena.combat.clear_attack_presentation()
	check(not lane_shown(jackal) and fx_of(jackal).live_count() == 0 and fx_of(jackal).clears >= 1,
		"clear_attack_presentation hides a live Jackal lane")
	jackal.queue_free()
	# PROCESS_MODE_DISABLED (secured finale) clears a live warning.
	var waiting := spawn(arena, SCORPION, Vector3(-7.0, 0.0, 0.0))
	waiting.call("debug_ready_attack")
	await step_until(waiting, "WARNING", 6.0)
	var waiting_fx := fx_of(waiting)
	check(waiting_fx.circle_phase() == Art.PHASE_WARNING and waiting_fx.mound_visible(), "a live scorpion warning before the freeze")
	waiting.process_mode = Node.PROCESS_MODE_DISABLED
	check(waiting_fx.circle_phase() == Art.PHASE_HIDDEN and not waiting_fx.mound_visible(),
		"PROCESS_MODE_DISABLED (secured finale) clears its warning and mound")
	# Result: the real finish_run path clears every specialist renderer.
	var late := spawn(arena, VULTURE, Vector3(0.0, 0.0, 9.0))
	await step_until(late, "CIRCLE", 4.0)
	late.call("debug_ready_attack")
	await step_until(late, "WARNING", 4.0)
	arena.finish_run(false, &"hit")
	await frames(3)
	check(not is_instance_valid(late) or fx_of(late).circle_phase() == Art.PHASE_HIDDEN,
		"the run result hides a live vulture warning")
	paused = false


# -------------------------------------------------------------------- rng --

func _test_rng() -> void:
	begin("rng")
	var arena: Node = await new_arena()
	var jackal := spawn(arena, JACKAL, Vector3(5.1, 0.0, 2.3))
	_jackal_ready(jackal)
	await step_until(jackal, "TELEGRAPH", 6.0)
	await step_until(jackal, "RECOVER", 3.0)
	await step(jackal, 1.2)
	var replay := RandomNumberGenerator.new()
	replay.seed = int(jackal.get("behavior_seed"))
	replay.randf()
	var attack: ChargeAttack = jackal.get("attack")
	var circle_value: int = jackal.get_script().get_script_constant_map()["JackalState"]["CIRCLE"]
	for value: int in jackal.get("state_history"):
		if value == circle_value:
			replay.randf_range(attack.circle_time_min, attack.circle_time_max)
			replay.randf()
	check(int(jackal.get("behavior_seed")) != 0 and replay.state == (jackal.get("behavior_rng") as RandomNumberGenerator).state,
		"Jackal behavior_rng: exactly the gameplay draws of its real phases (the art draws none)")
	var vulture := spawn(arena, VULTURE, Vector3(0.0, 0.0, -9.0))
	await step_until(vulture, "CIRCLE", 4.0)
	vulture.call("debug_ready_attack")
	await step_until(vulture, "ASCEND", 8.0)
	await step_until(vulture, "CIRCLE", 2.0)
	var dive: DiveAttack = vulture.get("dive")
	var vulture_replay := RandomNumberGenerator.new()
	vulture_replay.seed = int(vulture.get("behavior_seed"))
	vulture_replay.randf()
	vulture_replay.randf_range(dive.circle_time_min, dive.circle_time_max)
	var vulture_circle: int = vulture.get_script().get_script_constant_map()["VultureState"]["CIRCLE"]
	for value: int in vulture.get("state_history"):
		if value == vulture_circle:
			vulture_replay.randf_range(dive.circle_time_min, dive.circle_time_max)
			vulture_replay.randf()
	check(vulture_replay.state == (vulture.get("behavior_rng") as RandomNumberGenerator).state,
		"Vulture behavior_rng: no extra draw from warning, burst or remnant")
	# The global RNG: every renderer path leaves it untouched.
	seed(9137)
	var expected := randi()
	seed(9137)
	var fx := fx_of(jackal)
	fx.begin_travel()
	fx.note_travel(Vector3.ZERO, Vector3(9.0, 0.0, 0.0))
	fx.show_lane(Vector3.ZERO, Vector3(0.3, 0.0, 0.9), 0.5, 8.0, 0.06)
	fx.advance(0.3)
	fx.refresh()
	fx.clear()
	var vfx := fx_of(vulture)
	vfx.show_circle(Vector3.ZERO, 1.6, 0.06)
	vfx.strike_circle()
	vfx.spawn_effect(Art.Effect.BURST, Vector3.ZERO)
	vfx.settle_circle()
	vfx.advance(0.5)
	vfx.clear()
	check(randi() == expected, "the global RNG sequence is unchanged by every renderer path")
	check(fx.live_count() == 0 and vfx.live_count() == 0 and vfx.circle_phase() == Art.PHASE_HIDDEN,
		"clear() leaves no record and no ground slot behind")


# --------------------------------------------------------------------- ab --

func _ab_run(detached: bool) -> Dictionary:
	# One seeded arena with all three specialists; per-tick facts recorded on
	# every physics tick for a fixed span of real play.
	var arena: Node = await new_arena(5151)
	# Spawn offsets include the player's Y. Wait for the same floor contact
	# in both runs, independent of how many physics ticks scene loading took.
	for i in 30:
		if arena.player.is_on_floor():
			break
		await physics_frame
	check(arena.player.is_on_floor(), "A/B origin reached the floor")
	quiet()
	var enemies: Array[Node3D] = [spawn(arena, JACKAL, Vector3(5.1, 0.0, 2.3)), spawn(arena, VULTURE, Vector3(0.0, 0.0, -9.0)),
		spawn(arena, SCORPION, Vector3(-7.0, 0.0, 0.0))]
	for enemy in enemies:
		fx_of(enemy).detached = detached
		if detached:
			fx_of(enemy).clear()
	_jackal_ready(enemies[0])
	var rows: Array = []
	var record := func() -> void:
		var row: Array = []
		for enemy in enemies:
			if not is_instance_valid(enemy):
				row.append("gone")
				continue
			var center := Vector3.ZERO
			if "strike_center" in enemy:
				center = (enemy.get("strike_center") as Vector3).snappedf(0.0001)
			row.append([state_name(enemy), enemy.global_position.snappedf(0.0001), ask(enemy, &"can_take_damage"),
				ask(enemy, &"can_infect"), center])
		rows.append(row)
	physics_frame.connect(record)
	for enemy in enemies:
		enemy.set_physics_process(true)
	for index in range(30):
		await physics_frame
	enemies[1].call("debug_ready_attack")
	enemies[2].call("debug_ready_attack")
	for index in range(420):
		await physics_frame
	physics_frame.disconnect(record)
	for enemy in enemies:
		enemy.set_physics_process(false)
	# The event counters that gate every cue (GameAudio's accepted-play counts
	# depend on the wall clock, these do not).
	var counters := [int(enemies[0].get("telegraphs_started")), int(enemies[0].get("charges_started")),
		int(enemies[1].get("attacks_started")), int(enemies[1].get("dives_started")), int(enemies[1].get("strikes")),
		int(enemies[2].get("burrows_started")), int(enemies[2].get("emergences")), int(enemies[2].get("strikes"))]
	return {"rows": rows, "counters": counters, "strikes": int(enemies[1].get("strikes")) + int(enemies[2].get("strikes")),
		"charges": int(enemies[0].get("charges_started"))}


func _test_ab() -> void:
	begin("ab")
	var drawn: Dictionary = await _ab_run(false)
	var bare: Dictionary = await _ab_run(true)
	var rows_a: Array = drawn["rows"]
	var rows_b: Array = bare["rows"]
	var first_diff := -1
	for index in range(mini(rows_a.size(), rows_b.size())):
		if str(rows_a[index]) != str(rows_b[index]):
			first_diff = index
			break
	check(rows_a.size() == rows_b.size() and rows_a.size() >= 400, "both runs recorded the same %d ticks" % rows_a.size())
	check(first_diff < 0, "per-tick states, positions, strike centres and policy answers are identical (first diff %d)" % first_diff)
	check(str(drawn["counters"]) == str(bare["counters"]),
		"the cue-gating event counters are identical with and without rendering %s" % str(drawn["counters"]))
	check(int(drawn["strikes"]) >= 1 and int(drawn["charges"]) >= 1, "the A/B span contains real strikes and a real charge")


# ----------------------------------------------------------------- stress --

func _test_stress() -> void:
	begin("stress")
	var arena: Node = await new_arena()
	var made_before := Art.ground_materials_made
	var enemies: Array[Node3D] = []
	for index in range(6):
		enemies.append(spawn(arena, JACKAL, Vector3(6.0 * cos(float(index)), 0.0, 6.0 * sin(float(index)))))
	for index in range(2):
		enemies.append(spawn(arena, VULTURE, Vector3(-9.0 + 18.0 * float(index), 0.0, -9.0)))
	for index in range(3):
		enemies.append(spawn(arena, SCORPION, Vector3(-6.0 + 6.0 * float(index), 0.0, 8.0)))
	var slots := 0
	var nodes_ok := true
	for enemy in enemies:
		var fx := fx_of(enemy)
		slots += 2 if fx.family == Art.FAMILY_VULTURE else 1
		nodes_ok = nodes_ok and fx.get_child_count() == (3 if fx.family == Art.FAMILY_VULTURE else 2)
	check(Art.ground_materials_made - made_before == slots, "one ground material per slot, made at spawn (%d)" % slots)
	check(nodes_ok and Art.atlas_builds == 1, "each renderer owns a fixed set of nodes; the atlas is never rebuilt")
	var records_ok := true
	var marks_ok := true
	var drawn_ok := true
	for enemy in enemies:
		var fx := fx_of(enemy)
		fx.begin_travel()
		for index in range(200):
			fx.note_travel(Vector3(float(index), 0.0, 0.0), Vector3(float(index + 1), 0.0, 0.0))
			for effect in fx.effects():
				fx.spawn_effect(effect, Vector3(float(index), 0.0, 0.0))
		fx.advance(STEP)
		for effect in fx.effects():
			records_ok = records_ok and fx.live_count(effect) <= Fx.budget_for(effect)
		marks_ok = marks_ok and fx.travel_marks() <= Fx.MARKS_PER_TRAVEL
		drawn_ok = drawn_ok and fx.drawn_instances <= fx.max_upright() and fx.view_node().multimesh.instance_count == fx.max_upright()
	check(records_ok, "200 requests per effect stay within every per-enemy budget (oldest evicted)")
	check(marks_ok, "travel marks per sprint / tunnel stay <= %d" % Fx.MARKS_PER_TRAVEL)
	check(drawn_ok, "drawn instances never exceed the fixed per-enemy MultiMesh size")
	var total := 0
	for enemy in enemies:
		total += fx_of(enemy).max_upright()
	print("info: stress upright instance capacity for 6 Jackals + 2 Vultures + 3 Scorpions = %d (draw calls <= %d)" % [total, enemies.size() * 3])
	check(total == 6 * Fx.SCRATCH_BUDGET + 2 * Fx.BURST_BUDGET + 3 * (Fx.PEBBLE_BUDGET + Fx.CHIPS_BUDGET + Fx.STING_BUDGET + 1),
		"total upright capacity at the data caps is the documented %d" % total)
	for enemy in enemies:
		enemy.queue_free()
	await frames(3)
