extends SceneTree

# ---------------------------------------------------------------------------
# CHARGE TRACKING visual fixture (charge tracking + escalation Phase 2 + Cistern flanker,
# docs/ARCHITECTURE.md "Charge tracking"): captures of the REAL arena, camera
# and render pipeline with REAL production actors (director spawns bound to the
# run) in their real phases. No mock art. Time advances only through the real
# physics / process clocks with the tree RUNNING; every still is taken with the
# tree PAUSED (nothing moves between the state assertion and the PNG).
#
# PER WINDOW SIZE (1280x720 and 640x480, WINDOWED, exact PNG size asserted;
# logical points map into the PHYSICAL PNG through root.get_stretch_transform())
#   scarab   scarab-pre (windup: staged warning reach + 0.7 m, arc + 2 x 9.6
#            deg), scarab-lunge (early tracked strike), scarab-locked-bite
#            (reach + the locked half, exact arc), scarab-recovery;
#            sector-only Scarab strike: scarab-bite-sector (a real Scarab strike inside its open
#            hit window: the ground sector is the ONLY visible warning part, no
#            pincer billboard; hiding ONLY the sector changes its projected
#            box = really drawn) and walker-strike-accent (POSITIVE control of
#            the same pipeline and measurement: a Walker strike shows sector
#            AND accent; hiding ONLY the accent changes its projected box).
#            Walker accent sidestep staging: after the Walker's natural WINDUP committed its
#            aim, the disarmed player sidesteps >= 1.4 m off that axis by REAL
#            held move input (physics on only for the step, input released and
#            physics restored on every path), so the player's model no longer
#            depth-occludes the accent (asserted on the projected boxes); the
#            accent art / size / depth / opacity and the >= 6 px rule unchanged
#   jackal   jackal-telegraph-fan, jackal-turning (fan while correction is
#            possible), jackal-locked (fan gone, lane only), jackal-curved
#            (the travelled path really left the old straight chord)
#   bosses   abomination-windup-fan / -turning / -locked, saint-fan / -locked
#   impacts  impact-shove (a Walker mid charge shove, no damage), impact-wallstop
#            (the Jackal stopped at a real wall), impact-clear (the run's
#            presentation clear hid the fan), impact-death (death mid-sprint)
#   orbit    orbit-warning (the escalated slam's swept footprint + direction
#            for every outer column, the columns still), orbit-turn (ACTIVE,
#            remaining footprint from the CURRENT bearing), orbit-active-late,
#            orbit-fading (footprints gone, columns frozen)
#   cistern  (Cistern cohort stills) the REAL Cistern area after real travel; the run's
#            trial isolated through its documented fixture control (an empty
#            per-run wave_plan before arrival: the quiet ABORTED exit, no wave,
#            no pressure, the live shared heading still updated by advance());
#            the player WALKS east by held simulated move input (real physics,
#            real movement_intent, the trial's live heading); a well-spaced
#            24-Scarab FRONT cohort bound through the trial's own
#            _bind_spawn_role (production sides). cistern-front (the whole
#            cohort ahead, both flank bands empty), cistern-swarm (both bound
#            groups on their own flanks while the moving player's forward lane
#            is open, then really traversed), cistern-rear-closing (separation
#            runway staging: the player first keeps its REAL full walk speed until
#            the trailing cohort is genuinely separated BEFORE any bite - all
#            behind, mean >= 7.5 m, nearest >= 4.5 m, none committed - then a
#            slower deliberate walk on the same heading: both groups close on
#            the rear from outside bite range; the walk is asserted to stay
#            inside the room). The move input is released on every exit
#
# PIXEL PROOFS (real renderer only), SLOT-HIDDEN DIFFERENCE with the tree
# paused: frame A; reference R with ONLY the proven node hidden; node restored,
# frame B re-captured; samples whose A / B pixels differ (unstable) or that lie
# under painted HUD controls ("ui") are skipped.
#   fan       DRAWN OUTLINE CELLS: the shown fan's 0.1 m cell grid
#             is rebuilt from its own CPU cover model (ChargeFanView.cell_covered,
#             the shader's COVER RULE) and classified like the shader (covered
#             with a 4-neighbour not covered); FAN_CELLS cells spread along the
#             far half of that outline (its reachable boundary, clear of the
#             owner's body) are judged on the pixels whose centres lie inside
#             each cell's PROJECTED 0.1 m footprint (raster quantization, never
#             wider than the real cell); a cell CHANGES when at least half of
#             its stable pixels change; >= 60 % of >= 6 judged cells must
#             change. Samples 0.8 m outside it and 25 deg beyond its reachable
#             angle must NOT change (no false area) and >= 6 of them must be
#             judged (no vacuous negative)
#   footprint the same for an orbiting column's OrbitSweepView: FOOTPRINT_CELLS
#             drawn outline cells of the OUTER edge of the column's real swept
#             band (rebuilt from the COLUMN's own orbit model through
#             OrbitSweepView.cell_covered, not from the view's state) change;
#             samples 0.8 m outside it do not (>= 6 judged)
#   cleared   a fan hidden by clear / death / lock changes NOTHING (no stale
#             warning pixel)
# Readability: every subject (Scarab, Jackal, boss, slam centre, player) is
# asserted ON the visible rect and outside painted HUD rects at both sizes.
#
#   REAL RENDERER REQUIRED (headless prints UNSUPPORTED and fails).
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 \
#       --script res://tests/visual/charge_tracking_visual.gd -- --out=<absolute folder OUTSIDE the project>
#   (Compatibility: add --rendering-method gl_compatibility and another --out)
# Prints "SECTION", "CAPTURE", "info:" and
# "CHARGE TRACKING VISUAL captures=N checks=N failures=M sections=K/6".
# Fixture staging: immune player (physics off, camera follows it; physics ON
# in the Cistern section, which walks it by simulated input, and for the
# Walker accent sidestep only), spawning off,
# bosses' screen gate forced and cooldowns parked, attacks forced through the
# real _start_telegraph / _start_windup entry points, a drawn test wall. Every
# simulated move action is released at the end of the Cistern section and
# again at teardown; pause and the four leases are restored. Persistence files
# are compared by SHA-256 at the end.
# Requires a real rendering device; run it per renderer with its own --out.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const JACKAL := "res://data/enemies/jackal.tres"
const SCARAB := "res://data/enemies/scarab.tres"
const WALKER := "res://data/enemies/walker.tres"
const ABOMINATION_BOSS := "res://data/bosses/dune_abomination.tres"
const SAINT_BOSS := "res://data/bosses/thirsting_saint.tres"
const FlankHeadingScript := preload("res://scripts/enemies/ai/flank_heading.gd")
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480)]
const J_TELEGRAPH := 2
const J_CHARGE := 3
const J_RECOVER := 4
const B_APPROACH := 1
const B_WINDUP := 2
const B_ATTACK := 3
const B_RECOVERY := 4
const P_WINDUP := 1
const P_ACTIVE := 3
const P_RECOVERY := 4
const CHANGE_TOLERANCE := 0.03
const STABLE_TOLERANCE := 0.02
const MIN_JUDGED := 6
# Drawn outline cells judged per fan / footprint proof.
const FAN_CELLS := 16
const FOOTPRINT_CELLS := 11
const ChargeFanViewScript := preload("res://scripts/presentation/charge_fan_view.gd")
const OrbitSweepViewScript := preload("res://scripts/presentation/orbit_sweep_view.gd")
# Cistern stills: the front cohort (4 rows x 6, 1.4 m across, 1.4 m apart).
const COHORT_ROWS: Array[float] = [6.8, 8.2, 9.6, 11.0]
const COHORT_LATERALS: Array[float] = [3.5, 2.1, 0.7]
const MOVE_ACTIONS: Array[StringName] = [&"move_left", &"move_right", &"move_forward", &"move_back"]
# Entry-safe phase constants: local mirrors of scripts/challenges/cistern_challenge.gd
# enum Phase { IDLE, INTRO, WAVE, REST, COMPLETE, ABORTED } (IDLE = 0, ABORTED = 5).
# Referencing the CisternChallenge global class here would eagerly compile its
# gameplay dependency graph before autoloads register when this test is the entry.
const CISTERN_PHASE_IDLE := 0
const CISTERN_PHASE_ABORTED := 5
# cistern 44 = 8 base + 32 (three stills and their staging per size)
# + 4 (the separation runway and the room-margin check per size).
# scarab 40 = 16 base + 18 (the sector-only Scarab strike and the
# Walker accent positive control, 9 checks per size) + 6 (the
# Walker sidestep staging, its input / physics restore and the cleared
# occlusion, 3 checks per size).
const SECTION_MINIMUMS := {"scarab": 40, "jackal": 24, "bosses": 20, "impacts": 14, "orbit": 22, "cistern": 44}
# Walker accent sidestep: the player's lateral distance from the Walker's frozen aim axis after
# its sidestep (> 0.5 m body + 0.35 m accent box half widths, with margin).
const SIDESTEP_CLEARANCE := 1.4
# Separation runway (rear-closing staging): the pre-bite gap the
# trailing cohort must have before the slow walk starts.
const RUNWAY_MEAN_GAP := 7.5
const RUNWAY_NEAREST_GAP := 4.5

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
var out_folder := ""
var current_size := Vector2i(1280, 720)


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, " ", current_size.x, "x", current_size.y, "] ", label)


func frames(count: int) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func rendering() -> bool:
	return DisplayServer.get_name() != "headless"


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
	print("info: renderer method=%s display=%s physics_ticks=%d out=%s" % [RenderingServer.get_current_rendering_method(),
		DisplayServer.get_name(), Engine.physics_ticks_per_second, out_folder])
	section = "setup"
	if not rendering():
		print("UNSUPPORTED: a real renderer is required (headless display)")
		check(false, "a real renderer is required")
	elif out_folder.is_empty():
		print("UNSUPPORTED: --out=<absolute folder OUTSIDE the project> is required")
		check(false, "an output folder outside the project is required")
	else:
		for size in SIZES:
			current_size = size
			var settled: bool = await set_window(size)
			check(settled, "the window really is %dx%d" % [size.x, size.y])
			for entry: Array in [["scarab", _scarab], ["jackal", _jackal], ["bosses", _bosses], ["impacts", _impacts],
					["orbit", _orbit], ["cistern", _cistern]]:
				section = String(entry[0])
				print("SECTION ", section, " ", size.x, "x", size.y)
				await (entry[1] as Callable).call()
				release_input()
				paused = false
	# Cistern stills: no simulated move action may outlive the fixture.
	release_input()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for name: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name, 0))
		if count >= int(SECTION_MINIMUMS[name]):
			complete += 1
		else:
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name, count, int(SECTION_MINIMUMS[name])])
	await create_timer(0.3, true, false, true).timeout
	print("CHARGE TRACKING VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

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


func window_size() -> Vector2i:
	return DisplayServer.window_get_size() if rendering() else root.size


func set_window(size_value: Vector2i) -> bool:
	if rendering():
		if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(size_value)
	root.size = size_value
	var start := Time.get_ticks_msec()
	while (window_size() != size_value or root.size != size_value) and Time.get_ticks_msec() - start < 2000:
		await process_frame
	await frames(3)
	return window_size() == size_value and root.size == size_value


func new_arena() -> Node:
	paused = false
	gp.end_debug_lease()
	gp.begin_debug_lease()
	Engine.physics_ticks_per_second = 60
	session.selected_character = 0
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["spawn_seed", "upgrade_seed", "area_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 10101)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	(arena.player as Node3D).set_physics_process(false)
	await physics(2)
	return arena


func spawn(arena: Node, path: String, at: Vector3, health_multiplier: float = 3.0) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier, "xp_reward": 0}, at)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func spawn_boss(arena: Node, path: String, at: Vector3, stage: int = 1, regular: bool = true) -> Node3D:
	var definition := load(path) as BossDefinition
	var setup := func(node: Node) -> void:
		node.call("configure_boss", definition, stage)
		node.call("configure_stage_escalation", regular)
	var boss: Node3D = arena.director.spawn_definition(definition.enemy, {"setup": setup}, at)
	if boss == null:
		return null
	boss.set("screen_check_override", 1)
	for index in range(400):
		if int(boss.get("state")) == B_APPROACH:
			break
		await physics_frame
	boss.set("cooldown_remaining", 1.0e6)
	return boss


func pattern_of(boss: Node3D, kind: int) -> BossAttackPattern:
	for pattern: BossAttackPattern in (boss.get("boss") as BossDefinition).patterns:
		if int(pattern.kind) == kind:
			return pattern
	return null


func hero_point(arena: Node) -> Vector3:
	return (arena.player as Node3D).global_position


func place_hero(arena: Node, point: Vector3) -> void:
	var hero: Node3D = arena.player
	hero.global_position = Vector3(point.x, hero.global_position.y, point.z)


func wait_for(condition: Callable, max_steps: int) -> bool:
	for index in range(max_steps):
		if bool(condition.call()):
			return true
		await physics_frame
	return bool(condition.call())


func camera() -> Camera3D:
	return root.get_camera_3d()


func logical_to_image() -> Transform2D:
	return root.get_stretch_transform()


func ui_rects() -> Array[Rect2]:
	# Rectangles of HUD controls that really PAINT (logical coordinates).
	var result: Array[Rect2] = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for child in node.get_children():
			stack.append(child)
		var control := node as Control
		if control == null or not control.is_visible_in_tree() or control.get_global_rect().size == Vector2.ZERO:
			continue
		if control.modulate.a * control.self_modulate.a <= 0.004:
			continue
		var paints := control is Panel or control is PanelContainer or control is TextureRect or control is ProgressBar \
			or (control is ColorRect and (control as ColorRect).color.a > 0.004) \
			or (control is Label and not (control as Label).text.is_empty()) \
			or (control is RichTextLabel and not (control as RichTextLabel).text.is_empty())
		if paints:
			result.append(control.get_global_rect().grow(1.0))
	return result


func readable(point: Vector3, label: String) -> void:
	# The subject is on the visible rect, not behind the camera and not under a
	# painted HUD rect.
	var cam := camera()
	var visible := cam != null and not cam.is_position_behind(point) \
		and root.get_visible_rect().grow(-8.0).has_point(cam.unproject_position(point))
	var covered := false
	if visible:
		var at := cam.unproject_position(point)
		for rect in ui_rects():
			if rect.has_point(at):
				covered = true
	check(visible and not covered, "%s is on screen and not under the HUD" % label)


func capture(file_name: String) -> Image:
	# Tree must already be paused by the caller.
	await frames(2)
	print("CAPTURE ", file_name, " ", current_size.x, "x", current_size.y)
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(image != null and image.get_size() == current_size, "%s: the capture is really %dx%d" % [file_name, current_size.x,
		current_size.y])
	if image == null:
		return null
	var logical := root.get_visible_rect()
	var mapped := Rect2(logical_to_image() * logical.position, Vector2.ZERO).expand(logical_to_image() * logical.end)
	check(mapped.position.distance_to(Vector2.ZERO) <= 1.0 and mapped.end.distance_to(Vector2(current_size)) <= 1.0,
		"%s: the logical viewport %s maps onto the native %dx%d PNG (%s)" % [file_name, str(logical), current_size.x,
		current_size.y, str(mapped)])
	var path := out_folder.path_join("%s-%dx%d-%s.png" % [file_name, current_size.x, current_size.y,
		RenderingServer.get_current_rendering_method()])
	image.save_png(path)
	captures += 1
	return image


func _pixel(image: Image, point: Vector3) -> Variant:
	var cam := camera()
	if image == null or cam == null or cam.is_position_behind(point):
		return null
	var logical := cam.unproject_position(point)
	if not root.get_visible_rect().has_point(logical):
		return null
	for rect in ui_rects():
		if rect.has_point(logical):
			return null
	var physical := logical_to_image() * logical
	var x := floori(physical.x)
	var y := floori(physical.y)
	if x < 0 or y < 0 or x >= image.get_width() or y >= image.get_height():
		return null
	return image.get_pixel(x, y)


static func _differs(a: Color, b: Color, tolerance: float) -> bool:
	return absf(a.r - b.r) > tolerance or absf(a.g - b.g) > tolerance or absf(a.b - b.b) > tolerance


func slot_proof(node: Node3D, inside: Array[Vector3], outside: Array[Vector3]) -> Dictionary:
	# SLOT-HIDDEN DIFFERENCE (see the header). Tree paused by the caller.
	var result := {"judged_in": 0, "changed_in": 0, "judged_out": 0, "changed_out": 0}
	if node == null:
		return result
	await frames(2)
	await RenderingServer.frame_post_draw
	var a := root.get_texture().get_image()
	var was := node.visible
	node.visible = false
	await frames(2)
	await RenderingServer.frame_post_draw
	var r := root.get_texture().get_image()
	node.visible = was
	await frames(2)
	await RenderingServer.frame_post_draw
	var b := root.get_texture().get_image()
	for pair: Array in [[inside, "in"], [outside, "out"]]:
		for point: Vector3 in (pair[0] as Array):
			var pa: Variant = _pixel(a, point)
			var pb: Variant = _pixel(b, point)
			var pr: Variant = _pixel(r, point)
			if pa == null or pb == null or pr == null or _differs(pa, pb, STABLE_TOLERANCE):
				continue
			result["judged_" + String(pair[1])] = int(result["judged_" + String(pair[1])]) + 1
			if _differs(pa, pr, CHANGE_TOLERANCE):
				result["changed_" + String(pair[1])] = int(result["changed_" + String(pair[1])]) + 1
	return result


# --------------------------------------------- drawn outline cells --

func _cell_pixels(image_size: Vector2i, corners: Array, rects: Array[Rect2]) -> Array[Vector2i]:
	# The physical PNG pixels whose CENTRES lie inside ONE ground cell's
	# projected footprint (its four world corners through the real camera and
	# the stretch transform): exactly the pixels the rasterizer shades with
	# that cell, never a neighbourhood wider than the real 0.1 m cell. Empty
	# when any corner is behind the camera, off the visible rect or under a
	# painted HUD control (the cell is then not judged).
	var result: Array[Vector2i] = []
	var cam := camera()
	if cam == null or corners.size() != 4:
		return result
	var visible := root.get_visible_rect()
	var to_image := logical_to_image()
	var polygon := PackedVector2Array()
	for corner: Vector3 in corners:
		if cam.is_position_behind(corner):
			return result
		var logical := cam.unproject_position(corner)
		if not visible.has_point(logical):
			return result
		for rect in rects:
			if rect.has_point(logical):
				return result
		polygon.append(to_image * logical)
	var box := Rect2(polygon[0], Vector2.ZERO)
	for point in polygon:
		box = box.expand(point)
	for y in range(maxi(floori(box.position.y), 0), mini(ceili(box.end.y), image_size.y - 1) + 1):
		for x in range(maxi(floori(box.position.x), 0), mini(ceili(box.end.x), image_size.x - 1) + 1):
			if Geometry2D.is_point_in_polygon(Vector2(float(x) + 0.5, float(y) + 0.5), polygon):
				result.append(Vector2i(x, y))
	return result


func cell_proof(node: Node3D, cells: Array, outside: Array[Vector3]) -> Dictionary:
	# SLOT-HIDDEN DIFFERENCE (see the header) on DRAWN CELLS: inside = whole
	# projected cells, outside = single far points (as before). Tree paused.
	var result := {"cells": cells.size(), "judged_in": 0, "changed_in": 0, "pixels_in": 0, "judged_out": 0,
		"changed_out": 0}
	if node == null:
		return result
	await frames(2)
	await RenderingServer.frame_post_draw
	var a := root.get_texture().get_image()
	var was := node.visible
	node.visible = false
	await frames(2)
	await RenderingServer.frame_post_draw
	var r := root.get_texture().get_image()
	node.visible = was
	await frames(2)
	await RenderingServer.frame_post_draw
	var b := root.get_texture().get_image()
	if a == null or r == null or b == null or a.get_size() != r.get_size() or a.get_size() != b.get_size():
		return result
	var rects := ui_rects()
	for corners: Array in cells:
		var stable := 0
		var changed := 0
		for at: Vector2i in _cell_pixels(a.get_size(), corners, rects):
			var pa := a.get_pixelv(at)
			if _differs(pa, b.get_pixelv(at), STABLE_TOLERANCE):
				continue
			stable += 1
			if _differs(pa, r.get_pixelv(at), CHANGE_TOLERANCE):
				changed += 1
		if stable == 0:
			continue
		result["judged_in"] = int(result["judged_in"]) + 1
		result["pixels_in"] = int(result["pixels_in"]) + stable
		if changed * 2 >= stable:
			result["changed_in"] = int(result["changed_in"]) + 1
	for point: Vector3 in outside:
		var pa: Variant = _pixel(a, point)
		var pb: Variant = _pixel(b, point)
		var pr: Variant = _pixel(r, point)
		if pa == null or pb == null or pr == null or _differs(pa, pb, STABLE_TOLERANCE):
			continue
		result["judged_out"] = int(result["judged_out"]) + 1
		if _differs(pa, pr, CHANGE_TOLERANCE):
			result["changed_out"] = int(result["changed_out"]) + 1
	return result


static func _spread(sorted: Array, count: int) -> Array:
	# `count` entries evenly distributed over an already ordered list.
	if sorted.size() <= count:
		return sorted.duplicate()
	var picked: Array = []
	for index in range(count):
		picked.append(sorted[mini(int(floor((float(index) + 0.5) * float(sorted.size()) / float(count))), sorted.size() - 1)])
	return picked


static func _outline(grid: PackedByteArray, width: int, i: int, j: int) -> bool:
	# The shaders' 4-neighbour outline rule on a covered grid (the grid keeps a
	# one-cell uncovered border, so every neighbour index is valid).
	if grid[j * width + i] == 0:
		return false
	return grid[j * width + i + 1] == 0 or grid[j * width + i - 1] == 0 or grid[(j + 1) * width + i] == 0 \
		or grid[(j - 1) * width + i] == 0


func fan_cells(fan: Node) -> Array:
	# DRAWN outline cells of what the fan REALLY shows (its material state)
	# through ChargeFanView's own CPU cover model, along the FAR half of the
	# outline (the reachable boundary: far arc and outer side edges, clear of the
	# owner's body at the apex), ordered by fan-space angle and spread evenly.
	# Each entry: the cell's four world corners (fan-space 0.1 m grid anchored on
	# the apex along the shown heading, at the fan's own height).
	var state: Dictionary = fan.call("state")
	var apex: Vector3 = state["apex"]
	# The same flat heading / right axis as ChargeFanView.to_fan_space.
	var shown: Vector3 = state["direction"]
	var forward := Vector3(shown.x, 0.0, shown.z)
	forward = forward.normalized() if forward.length_squared() > 0.000001 else Vector3.FORWARD
	var right := Vector3(-forward.z, 0.0, forward.x)
	var half_angle := float(state["half_angle"])
	var half_width := float(state["half_width"])
	var length := float(state["length"])
	var along_center := float(state["along_center"])
	var lift: float = (fan as Node3D).global_position.y
	var cell := float(ChargeFanViewScript.CELL_SIZE)
	var extent: Vector2 = ChargeFanViewScript.half_extent(half_angle, half_width, length)
	var x0 := floori(-extent.x / cell) - 1
	var y0 := floori((along_center - extent.y) / cell) - 1
	var width := ceili(extent.x / cell) + 1 - x0 + 1
	var height := ceili((along_center + extent.y) / cell) + 1 - y0 + 1
	var grid := PackedByteArray()
	grid.resize(width * height)
	for j in range(height):
		for i in range(width):
			var inner := i > 0 and j > 0 and i < width - 1 and j < height - 1
			grid[j * width + i] = 1 if inner and ChargeFanViewScript.cell_covered(Vector2i(x0 + i, y0 + j), half_angle,
				half_width, length) else 0
	var far: Array = []
	for j in range(1, height - 1):
		for i in range(1, width - 1):
			if not _outline(grid, width, i, j):
				continue
			var centre := (Vector2(float(x0 + i), float(y0 + j)) + Vector2(0.5, 0.5)) * cell
			if centre.length() < 0.5 * length:
				continue
			far.append([atan2(centre.x, centre.y), Vector2i(x0 + i, y0 + j)])
	far.sort_custom(func(p: Array, q: Array) -> bool: return float(p[0]) < float(q[0]))
	var result: Array = []
	for entry: Array in _spread(far, FAN_CELLS):
		var c: Vector2i = entry[1]
		var corners: Array = []
		for offset: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]:
			var q := (Vector2(c) + offset) * cell
			var world := apex + right * q.x + forward * q.y
			corners.append(Vector3(world.x, lift, world.z))
		result.append(corners)
	return result


func footprint_cells(column: Node3D, use_current: bool) -> Array:
	# DRAWN outline cells of the OUTER edge of the column's real swept band,
	# rebuilt from the COLUMN's own orbit model (centre, ring radius, hurt reach
	# = radius + contact margin, start or current bearing -> final bearing) via
	# OrbitSweepView's CPU cover model, ordered by bearing and spread evenly. A
	# view drawn elsewhere / at another size / hidden therefore cannot pass.
	var orbit: RefCounted = column.get("orbit")
	var center: Vector3 = orbit.get(&"center")
	var ring := float(orbit.get(&"radius"))
	var definition: HazardDefinition = column.get("definition")
	var reach := definition.radius + definition.contact_margin
	var from := float(column.get("orbit_angle")) if use_current else float(column.get("orbit_start_angle"))
	var to := float(column.call("orbit_final_angle"))
	var y := column.global_position.y + float(OrbitSweepViewScript.LIFT)
	var cell := float(OrbitSweepViewScript.CELL_SIZE)
	var low := minf(from, to)
	var span := minf(absf(to - from), TAU)
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for k in range(33):
		var bearing := low + span * float(k) / 32.0
		for radial: float in [ring, ring + reach + 0.3]:
			var p := Vector2(cos(bearing), sin(bearing)) * radial
			lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
			hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	var x0 := floori(lo.x / cell) - 3
	var y0 := floori(lo.y / cell) - 3
	var width := ceili(hi.x / cell) + 3 - x0 + 1
	var height := ceili(hi.y / cell) + 3 - y0 + 1
	var grid := PackedByteArray()
	grid.resize(width * height)
	for j in range(height):
		for i in range(width):
			var inner := i > 0 and j > 0 and i < width - 1 and j < height - 1
			grid[j * width + i] = 1 if inner and OrbitSweepViewScript.cell_covered(Vector2i(x0 + i, y0 + j), ring, reach,
				from, to) else 0
	var outer: Array = []
	for j in range(1, height - 1):
		for i in range(1, width - 1):
			if not _outline(grid, width, i, j):
				continue
			var centre := (Vector2(float(x0 + i), float(y0 + j)) + Vector2(0.5, 0.5)) * cell
			var relative := fposmod(atan2(centre.y, centre.x) - low, TAU)
			if centre.length() < ring + 0.5 * reach or relative > span:
				continue
			outer.append([relative, Vector2i(x0 + i, y0 + j)])
	outer.sort_custom(func(p: Array, q: Array) -> bool: return float(p[0]) < float(q[0]))
	var result: Array = []
	for entry: Array in _spread(outer, FOOTPRINT_CELLS):
		var c: Vector2i = entry[1]
		var corners: Array = []
		for offset: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]:
			var q := (Vector2(c) + offset) * cell
			corners.append(Vector3(center.x + q.x, y, center.z + q.y))
		result.append(corners)
	return result


func fan_samples(fan: Node) -> Array:
	# [inside (just inside the far boundary), outside (0.8 m beyond it and 25 deg
	# beyond the reachable angle)] from what the fan REALLY shows.
	var state: Dictionary = fan.call("state")
	var apex: Vector3 = state["apex"]
	var direction: Vector3 = state["direction"]
	var half_angle := float(state["half_angle"])
	var half_width := float(state["half_width"])
	var length := float(state["length"])
	var lift: float = (fan as Node3D).global_position.y
	var inside: Array[Vector3] = []
	var outside: Array[Vector3] = []
	for index in range(13):
		var angle := lerpf(-half_angle, half_angle, float(index) / 12.0)
		var ray := direction.rotated(Vector3.UP, angle)
		var near_edge := apex + ray * (length + half_width - 0.05)
		var beyond := apex + ray * (length + half_width + 0.8)
		inside.append(Vector3(near_edge.x, lift, near_edge.z))
		outside.append(Vector3(beyond.x, lift, beyond.z))
	for sign_value: float in [-1.0, 1.0]:
		for share: float in [0.45, 0.6, 0.75]:
			var wide := apex + direction.rotated(Vector3.UP, sign_value * (half_angle + deg_to_rad(25.0))) * length * share
			if absf(sin(deg_to_rad(25.0))) * length * share > half_width + 0.5:
				outside.append(Vector3(wide.x, lift, wide.z))
	return [inside, outside]


func prove_fan(fan: Node, label: String) -> void:
	# Drawn cells: inside = DRAWN outline cells (fan_cells); outside unchanged.
	var cells := fan_cells(fan)
	var outside: Array[Vector3] = []
	outside.assign(fan_samples(fan)[1])
	var proof: Dictionary = await cell_proof(fan as Node3D, cells, outside)
	print("info: %s fan proof %s" % [label, str(proof)])
	check(int(proof["judged_in"]) >= MIN_JUDGED and float(proof["changed_in"]) >= 0.6 * float(proof["judged_in"]),
		"%s: the fan's own cells visibly draw its reachable boundary (%d / %d changed)" % [label, int(proof["changed_in"]),
		int(proof["judged_in"])])
	check(int(proof["changed_out"]) == 0, "%s: nothing is drawn beyond the reachable area (%d of %d changed)"
		% [label, int(proof["changed_out"]), int(proof["judged_out"])])
	check(int(proof["judged_out"]) >= MIN_JUDGED, "%s: the outside proof is not vacuous (%d judged >= %d)"
		% [label, int(proof["judged_out"]), MIN_JUDGED])


func prove_hidden(node: Node, label: String, samples_from: Array[Vector3]) -> void:
	var none: Array[Vector3] = []
	var proof: Dictionary = await slot_proof(node as Node3D, samples_from, none)
	check(int(proof["changed_in"]) == 0, "%s: the cleared warning leaves no stale pixel (%d changed)" % [label,
		int(proof["changed_in"])])


func footprint_samples(column: Node3D, use_current: bool) -> Array:
	# [inside the swept band's outer edge, 0.8 m outside it] over the shown span.
	var orbit: RefCounted = column.get("orbit")
	var center: Vector3 = orbit.get(&"center")
	var ring := float(orbit.get(&"radius"))
	var definition: HazardDefinition = column.get("definition")
	var reach := definition.radius + definition.contact_margin
	var from := float(column.get("orbit_angle")) if use_current else float(column.get("orbit_start_angle"))
	var to := float(column.call("orbit_final_angle"))
	var y := column.global_position.y + 0.03
	var inside: Array[Vector3] = []
	var outside: Array[Vector3] = []
	for index in range(11):
		var bearing := lerpf(from, to, float(index) / 10.0)
		var radial := Vector3(cos(bearing), 0.0, sin(bearing))
		inside.append(Vector3(center.x, y, center.z) + radial * (ring + reach - 0.05))
		outside.append(Vector3(center.x, y, center.z) + radial * (ring + reach + 0.8))
	return [inside, outside]


func prove_footprint(column: Node3D, use_current: bool, label: String) -> void:
	# Drawn cells: inside = DRAWN outer-edge cells of the column's real band
	# (footprint_cells); outside unchanged.
	var cells := footprint_cells(column, use_current)
	var outside: Array[Vector3] = []
	outside.assign(footprint_samples(column, use_current)[1])
	var view: Node3D = column.call("get_orbit_view")
	var proof: Dictionary = await cell_proof(view, cells, outside)
	print("info: %s footprint proof %s" % [label, str(proof)])
	check(int(proof["judged_in"]) >= MIN_JUDGED and float(proof["changed_in"]) >= 0.6 * float(proof["judged_in"]),
		"%s: the swept footprint visibly draws the band's outer edge (%d / %d changed)" % [label, int(proof["changed_in"]),
		int(proof["judged_in"])])
	check(int(proof["changed_out"]) == 0, "%s: nothing drawn outside the real swept band (%d changed)" % [label,
		int(proof["changed_out"])])
	check(int(proof["judged_out"]) >= MIN_JUDGED, "%s: the outside proof is not vacuous (%d judged >= %d)"
		% [label, int(proof["judged_out"]), MIN_JUDGED])


# ------------------------------------------------------- Cistern stills --

func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func release_input() -> void:
	# Every simulated move action ends (Input.action_press is process-global).
	for action: StringName in MOVE_ACTIONS:
		if InputMap.has_action(action):
			Input.action_release(action)


func cistern_pose(hero: Vector3, heading: Vector3, cohort: Array[Node3D]) -> Dictionary:
	# Where the bound cohort stands relative to the MOVING player's live shared
	# heading (FlankHeading.bearing_of: 0 = ahead, +-PI = behind; + = the +1 side).
	var alive := 0
	var front := 0
	var left := 0
	var right := 0
	var own_left := 0
	var own_right := 0
	var rear_plus := 0
	var rear_minus := 0
	var blocking := 0
	var nearest := INF
	for body in cohort:
		if not is_instance_valid(body) or bool(body.get("is_dead")):
			continue
		alive += 1
		var bearing := FlankHeadingScript.bearing_of(hero, body.global_position, heading)
		var gap := flat(body.global_position, hero)
		var side := float(body.get("flank_side"))
		var magnitude := absf(bearing)
		nearest = minf(nearest, gap)
		if magnitude < deg_to_rad(30.0):
			front += 1
			if gap < 2.5:
				blocking += 1
		elif magnitude < deg_to_rad(150.0):
			if bearing > 0.0:
				left += 1
				if side > 0.0:
					own_left += 1
			else:
				right += 1
				if side < 0.0:
					own_right += 1
		if magnitude >= PI * 0.5 and gap <= 4.5:
			if side > 0.0:
				rear_plus += 1
			else:
				rear_minus += 1
	return {"alive": alive, "front": front, "left": left, "right": right, "own_left": own_left, "own_right": own_right,
		"rear_plus": rear_plus, "rear_minus": rear_minus, "blocking": blocking, "nearest": nearest}


func cistern_separation(hero: Vector3, heading: Vector3, cohort: Array[Node3D]) -> Dictionary:
	# Separation runway: is the live cohort genuinely trailing OUTSIDE
	# bite range before the slow walk (see _cistern_staging)?
	var alive := 0
	var behind := 0
	var committed := 0
	var total := 0.0
	var nearest := INF
	for body in cohort:
		if not is_instance_valid(body) or bool(body.get("is_dead")):
			continue
		alive += 1
		var gap := flat(body.global_position, hero)
		total += gap
		nearest = minf(nearest, gap)
		if absf(FlankHeadingScript.bearing_of(hero, body.global_position, heading)) >= PI * 0.5:
			behind += 1
		var clock: RefCounted = body.get("melee_phase")
		if clock != null and bool(clock.call(&"is_committed")):
			committed += 1
	var mean := total / float(alive) if alive > 0 else 0.0
	return {"alive": alive, "behind": behind, "committed": committed, "mean": mean, "nearest": nearest,
		"ok": alive >= 6 and behind == alive and committed == 0 and mean >= RUNWAY_MEAN_GAP and nearest >= RUNWAY_NEAREST_GAP}


func mean_gap(hero: Vector3, bodies: Array[Node3D]) -> float:
	var total := 0.0
	var count := 0
	for body in bodies:
		if is_instance_valid(body) and not bool(body.get("is_dead")):
			total += flat(body.global_position, hero)
			count += 1
	return total / float(count) if count > 0 else INF


# ----------------------------------------------------------------- scarab --

func _scarab() -> void:
	var arena: Node = await new_arena()
	var hero := hero_point(arena)
	var scarab := spawn(arena, SCARAB, hero + Vector3(0.0, 0.0, -1.1))
	if scarab == null:
		check(false, "the Scarab spawns")
		return
	var shots := {"pre": false, "lunge": false, "locked": false, "recovery": false}
	var stepped := false
	for index in range(600):
		await physics_frame
		if not is_instance_valid(scarab):
			break
		var phase := int((scarab.call("melee_snapshot") as Dictionary)["phase"])
		var lunge: Dictionary = scarab.call("lunge_snapshot")
		var model: RefCounted = scarab.get("melee_tracking")
		if phase == P_WINDUP and not bool(shots["pre"]):
			if not stepped:
				stepped = true
				place_hero(arena, scarab.global_position + Vector3(1.6, 0.0, 1.0))
			paused = true
			var extra: Vector2 = lunge["warning_extra"]
			check(absf(extra.x - 0.7) < 0.0001 and absf(extra.y - 19.2) < 0.01, "scarab-pre: the warning covers reach + 0.7 m, arc + 19.2 deg")
			readable(scarab.global_position, "scarab-pre: the Scarab")
			await capture("scarab-pre")
			shots["pre"] = true
			paused = false
		elif phase == P_ACTIVE and model != null and not bool(model.get(&"locked")) and not bool(shots["lunge"]):
			paused = true
			check(bool(model.get(&"active")) and float(lunge["travelled"]) < 0.35 + 0.0001, "scarab-lunge: the early tracked half of the strike")
			await capture("scarab-lunge")
			shots["lunge"] = true
			paused = false
		elif phase == P_ACTIVE and model != null and bool(model.get(&"locked")) and not bool(shots["locked"]):
			paused = true
			var locked_extra: Vector2 = lunge["warning_extra"]
			check(locked_extra.y == 0.0 and float(model.get(&"cumulative")) <= deg_to_rad(10.0) + 0.0001,
				"scarab-locked-bite: the exact arc after the lock, <= 10 deg turned")
			await capture("scarab-locked-bite")
			shots["locked"] = true
			paused = false
		elif phase == P_RECOVERY and bool(shots["lunge"]) and not bool(shots["recovery"]):
			paused = true
			check(absf(float(lunge["travelled"]) - 0.7) < 0.0001, "scarab-recovery: the whole 0.7 m nominal lunge was used")
			await capture("scarab-recovery")
			shots["recovery"] = true
			paused = false
			break
	check(bool(shots["pre"]) and bool(shots["lunge"]) and bool(shots["locked"]) and bool(shots["recovery"]),
		"all four Scarab stills were reached in the real strike")
	paused = false
	await _scarab_accent()


func projected_box(points: Array[Vector3]) -> Rect2i:
	# The PHYSICAL PNG pixel box covering the projections of `points` through the
	# real camera and get_stretch_transform(), clipped to the image.
	var cam := camera()
	var box := Rect2()
	var first := true
	for point in points:
		if cam == null or cam.is_position_behind(point):
			continue
		var physical := logical_to_image() * cam.unproject_position(point)
		if first:
			box = Rect2(physical, Vector2.ZERO)
			first = false
		else:
			box = box.expand(physical)
	if first:
		return Rect2i()
	var whole := Rect2i(Vector2i(box.position.floor()), Vector2i(box.size.ceil()) + Vector2i.ONE)
	return whole.intersection(Rect2i(Vector2i.ZERO, current_size))


func part_pixel_change(part: Node3D, box: Rect2i) -> Dictionary:
	# SLOT-HIDDEN DIFFERENCE over a projected box (tree paused by the caller):
	# A shown, R with ONLY `part` hidden, B restored. Pixels that differ between
	# A and B (unstable) or lie under a painted HUD rect are skipped; a stable
	# pixel CHANGES when A and R differ.
	var result := {"stable": 0, "changed": 0}
	if part == null or box.size.x <= 0 or box.size.y <= 0:
		return result
	await frames(2)
	await RenderingServer.frame_post_draw
	var a := root.get_texture().get_image()
	var was := part.visible
	part.visible = false
	await frames(2)
	await RenderingServer.frame_post_draw
	var r := root.get_texture().get_image()
	part.visible = was
	await frames(2)
	await RenderingServer.frame_post_draw
	var b := root.get_texture().get_image()
	if a == null or r == null or b == null:
		return result
	var to_logical := logical_to_image().affine_inverse()
	var rects := ui_rects()
	for y in range(box.position.y, mini(box.end.y, a.get_height())):
		for x in range(box.position.x, mini(box.end.x, a.get_width())):
			var logical := to_logical * Vector2(float(x) + 0.5, float(y) + 0.5)
			var covered := false
			for rect in rects:
				if rect.has_point(logical):
					covered = true
					break
			if covered:
				continue
			var pa := a.get_pixel(x, y)
			if _differs(pa, b.get_pixel(x, y), STABLE_TOLERANCE):
				continue
			result["stable"] = int(result["stable"]) + 1
			if _differs(pa, r.get_pixel(x, y), CHANGE_TOLERANCE):
				result["changed"] = int(result["changed"]) + 1
	return result


func player_body_points(hero: Vector3) -> Array[Vector3]:
	# A generous box around the player's drawn body (0.5 m half width, 2 m
	# tall) for the sidestep occlusion check of the Walker accent.
	var points: Array[Vector3] = []
	for corner_x: float in [-0.5, 0.5]:
		for corner_z: float in [-0.5, 0.5]:
			for height: float in [0.0, 2.0]:
				points.append(hero + Vector3(corner_x, height, corner_z))
	return points


func walker_sidestep(arena: Node, body: Node3D) -> Dictionary:
	# Walker positive-control STAGING (see _scarab_accent). Waits for the
	# Walker's NATURAL melee WINDUP (its aim is frozen at the windup start; the
	# Walker has no lunge or tracking), then the disarmed player makes a genuine
	# lateral sidestep: player physics on, simulated move_right held until the
	# player stands >= SIDESTEP_CLEARANCE m off the Walker's frozen aim axis
	# (bounded, 60 steps; 8 m/s covers it in ~11 steps of the 0.55 s windup),
	# released, physics back off. On EVERY path the move input is released and
	# the player's physics restored. Nothing of the Walker, the sprite or the
	# production player is changed.
	var result := {"committed": false, "cleared": false, "still_windup": false, "aim_kept": false, "lateral": 0.0,
		"restored": false}
	var hero_node: CharacterBody3D = arena.player
	var physics_was := hero_node.is_physics_processing()
	var winding := func() -> bool:
		if not is_instance_valid(body):
			return false
		var clock: RefCounted = body.get("melee_phase")
		return clock != null and int(clock.get(&"phase")) == P_WINDUP
	var committed: bool = await wait_for(winding, 400)
	result["committed"] = committed
	if committed:
		var combo: RefCounted = body.get("melee_combo")
		var aim_before: Vector3 = combo.get(&"aim")
		var origin := body.global_position
		var lateral_of := func() -> float:
			var offset := hero_node.global_position - origin
			offset.y = 0.0
			return (offset - aim_before * offset.dot(aim_before)).length()
		var done_or_over := func() -> bool:
			return float(lateral_of.call()) >= SIDESTEP_CLEARANCE or not bool(winding.call())
		hero_node.set_physics_process(true)
		Input.action_press(&"move_right")
		await wait_for(done_or_over, 60)
		Input.action_release(&"move_right")
		hero_node.set_physics_process(physics_was)
		hero_node.velocity = Vector3.ZERO
		var lateral := float(lateral_of.call())
		result["lateral"] = lateral
		result["cleared"] = lateral >= SIDESTEP_CLEARANCE
		result["still_windup"] = bool(winding.call())
		if is_instance_valid(body):
			var aim_after: Vector3 = combo.get(&"aim")
			result["aim_kept"] = aim_after.is_equal_approx(aim_before) and flat(body.global_position, origin) < 0.001
	release_input()
	hero_node.set_physics_process(physics_was)
	var held: Vector2 = gi.call("get_move_vector")
	result["restored"] = held == Vector2.ZERO and hero_node.is_physics_processing() == physics_was and not physics_was
	return result


func _scarab_accent() -> void:
	# Sector-only Scarab strike (user-authorized): the Scarab's closing-pincers BILLBOARD is gone
	# from every bite while its ground sector stays the mandatory warning. The
	# Walker strike in the SAME pipeline is the positive control of the SAME
	# measurement (its accent is still drawn and detected).
	var arena: Node = await new_arena()
	# Disarmed: the player's own attacks never end a staged strike early.
	arena.player.set("combat_enabled", false)
	var service: Node = arena.combat.enemy_melee
	var hero := hero_point(arena)
	# Zero walking speed: each body starts inside its own authored melee start
	# range (Scarab ~1.20 m -> staged 1.1 m; Walker ~1.40 m -> 1.3 m).
	for entry: Array in [[SCARAB, "scarab", 1.1], [WALKER, "walker", 1.3]]:
		var tag := String(entry[1])
		var body := spawn(arena, String(entry[0]), hero + Vector3(0.0, 0.0, -float(entry[2])))
		if body == null:
			check(false, "%s: the strike staging spawns" % tag)
			continue
		# Inside an OPEN hit window of the real strike (the step's span overlaps
		# a window: the service's show is a striking one).
		var striking := func() -> bool:
			if not is_instance_valid(body):
				return false
			var clock: RefCounted = body.get("melee_phase")
			var combo: RefCounted = body.get("melee_combo")
			return int(clock.get(&"phase")) == P_ACTIVE and int(combo.call(&"window_at",
				float(clock.get(&"active_span_start")), float(clock.get(&"active_elapsed")))) >= 0
		if tag == "walker":
			# Sidestep STAGING ONLY: the Walker stood straight behind the player, so
			# the player's model depth-occluded most of the 12x12 accent between
			# them. After the Walker's natural WINDUP committed its aim, the
			# disarmed player sidesteps by REAL held move input (see
			# walker_sidestep); the art, sprite, depth and opacity are untouched.
			var step: Dictionary = await walker_sidestep(arena, body)
			check(bool(step["committed"]) and bool(step["cleared"]) and bool(step["still_windup"]) and bool(step["aim_kept"]),
				"walker-strike-accent staging: after the Walker's natural committed WINDUP the player really sidestepped %.2f m (>= %.1f) by held move input before the strike; aim and origin kept"
				% [float(step["lateral"]), SIDESTEP_CLEARANCE])
			check(bool(step["restored"]),
				"walker-strike-accent staging: the simulated move input is released and player physics restored (off)")
		var reached: bool = await wait_for(striking, 400)
		paused = true
		var slot := int(service.call("slot_of", body))
		var zone: Sprite3D = service.call("zone_sprite", slot) if slot >= 0 else null
		var accent: Sprite3D = service.call("accent_sprite", slot) if slot >= 0 else null
		var origin := body.global_position
		var aim: Vector3 = (body.get("melee_combo") as RefCounted).get(&"aim")
		if tag == "scarab":
			check(reached and zone != null and zone.visible and accent != null and not accent.visible
				and int(service.call("visible_parts")) == 1,
				"scarab-bite-sector: in the open hit window the ground sector is the ONLY visible warning part (no pincer)")
			readable(origin, "scarab-bite-sector: the biting Scarab")
			await capture("scarab-bite-sector")
			var module: Resource = body.get("melee")
			var reach := float(module.get(&"reach"))
			var half := deg_to_rad(float(module.get(&"arc_degrees")) * 0.5)
			var ground := origin + Vector3.UP * 0.06
			var corners: Array[Vector3] = [ground, ground + aim * reach, ground + aim.rotated(Vector3.UP, half) * reach,
				ground + aim.rotated(Vector3.UP, -half) * reach]
			var proof: Dictionary = await part_pixel_change(zone, projected_box(corners))
			check(int(proof["stable"]) >= MIN_JUDGED and int(proof["changed"]) >= 6,
				"scarab-bite-sector: hiding ONLY the ground sector changes %d of %d stable pixels in its box (really drawn)"
				% [int(proof["changed"]), int(proof["stable"])])
		else:
			check(reached and accent != null and accent.visible and zone != null and zone.visible,
				"walker-strike-accent (positive control): the Walker strike shows its sector AND its accent")
			# Sidestep check: the sidestep really cleared the occlusion (projected boxes,
			# the same camera / stretch mapping as the pixel proof).
			var player_box := projected_box(player_body_points(hero_point(arena)))
			var accent_view: Array[Vector3] = []
			if accent != null:
				accent_view.append(accent.global_position + Vector3(0.35, 0.35, 0.0))
				accent_view.append(accent.global_position - Vector3(0.35, 0.35, 0.0))
			var accent_box := projected_box(accent_view)
			check(accent_box.has_area() and player_box.has_area() and not accent_box.intersects(player_box),
				"walker-strike-accent: the accent box %s no longer overlaps the sidestepped player's body box %s (not occluded)"
				% [str(accent_box), str(player_box)])
			await capture("walker-strike-accent")
			var accent_corners: Array[Vector3] = []
			if accent != null:
				accent_corners.append(accent.global_position + Vector3(0.35, 0.35, 0.0))
				accent_corners.append(accent.global_position - Vector3(0.35, 0.35, 0.0))
			var accent_proof: Dictionary = await part_pixel_change(accent, projected_box(accent_corners))
			check(int(accent_proof["changed"]) >= 6,
				"walker-strike-accent: hiding ONLY the accent changes %d of %d stable pixels (the measurement sees an accent)"
				% [int(accent_proof["changed"]), int(accent_proof["stable"])])
		paused = false
		arena.combat.clear_transient_actors(null)
		place_hero(arena, hero)
		await physics(3)


# ----------------------------------------------------------------- jackal --

func _jackal() -> void:
	var arena: Node = await new_arena()
	var hero := hero_point(arena)
	var jackal := spawn(arena, JACKAL, hero + Vector3(-5.0, 0.0, 2.5))
	if jackal == null:
		check(false, "the Jackal spawns")
		return
	var origin := jackal.global_position
	var snapshot := Vector3(1.0, 0.0, 0.0)
	jackal.call("_start_telegraph", snapshot)
	await physics(8)
	paused = true
	var fan: Node = jackal.get("fan")
	check(fan != null and bool(fan.call("is_shown")), "jackal-telegraph-fan: the possible-turn fan is shown before the sprint")
	readable(jackal.global_position, "jackal-telegraph-fan: the Jackal")
	await capture("jackal-telegraph-fan")
	if fan != null:
		await prove_fan(fan, "jackal-telegraph-fan")
	paused = false
	var model: RefCounted = jackal.get("tracking")
	var is_turning := func() -> bool:
		return int(jackal.get("state")) == J_CHARGE and float(model.get(&"travelled")) > 0.6 \
			and bool(model.call(&"correction_permitted"))
	var turning: bool = await wait_for(is_turning, 120)
	paused = true
	check(turning and fan != null and bool(fan.call("is_shown")), "jackal-turning: the real sprint still may correct; the fan shrinks with it")
	await capture("jackal-turning")
	if fan != null:
		await prove_fan(fan, "jackal-turning")
	paused = false
	var is_locked := func() -> bool:
		return int(jackal.get("state")) == J_CHARGE and bool(model.get(&"locked"))
	var locked: bool = await wait_for(is_locked, 120)
	paused = true
	check(locked and fan != null and not bool(fan.call("is_shown")),
		"jackal-locked: the fan is gone at the lock (the lane alone is the fixed path)")
	await capture("jackal-locked")
	if fan != null:
		var cleared_samples: Array[Vector3] = []
		cleared_samples.assign(fan_samples(fan)[0])
		await prove_hidden(fan, "jackal-locked", cleared_samples)
	paused = false
	await wait_for(func() -> bool: return int(jackal.get("state")) == J_RECOVER, 120)
	paused = true
	var chord_gap := absf(jackal.global_position.z - origin.z)
	check(float(model.get(&"cumulative")) > deg_to_rad(1.0) and chord_gap > 0.3,
		"jackal-curved: the actual travel left the old straight chord by %.2f m (curved marks)" % chord_gap)
	await capture("jackal-curved")
	paused = false


# ----------------------------------------------------------------- bosses --

func _bosses() -> void:
	for row: Array in [[ABOMINATION_BOSS, "abomination"], [SAINT_BOSS, "saint"]]:
		var arena: Node = await new_arena()
		var hero := hero_point(arena)
		var label := String(row[1])
		var boss: Node3D = await spawn_boss(arena, String(row[0]), hero + Vector3(-8.0, 0.0, 3.0))
		if boss == null:
			check(false, "%s: the boss spawns" % label)
			continue
		place_hero(arena, hero)
		boss.call("_start_windup", pattern_of(boss, BossAttackPattern.Kind.CHARGE), Vector3(1.0, 0.0, -0.25))
		var fan_up := func() -> bool:
			var view: Node = boss.get("fan")
			return view != null and bool(view.call("is_shown"))
		var shown: bool = await wait_for(fan_up, 240)
		paused = true
		var fan: Node = boss.get("fan")
		check(shown and int(boss.get("state")) == B_WINDUP, "%s-windup-fan: the reachable fan under the windup lane" % label)
		readable(boss.global_position, "%s: the boss" % label)
		await capture("%s-windup-fan" % label)
		if fan != null:
			await prove_fan(fan, "%s-windup-fan" % label)
		paused = false
		var model: RefCounted = boss.get("tracking")
		var is_turning := func() -> bool:
			return int(boss.get("state")) == B_ATTACK and float(model.get(&"travelled")) > 0.5 \
				and bool(model.call(&"correction_permitted"))
		var turning: bool = await wait_for(is_turning, 240)
		paused = true
		check(turning and fan != null and bool(fan.call("is_shown")), "%s-turning: the fan follows the actual body while correction lasts" % label)
		await capture("%s-turning" % label)
		if fan != null:
			await prove_fan(fan, "%s-turning" % label)
		paused = false
		var is_locked := func() -> bool:
			return int(boss.get("state")) != B_ATTACK or bool(model.get(&"locked"))
		var locked: bool = await wait_for(is_locked, 240)
		paused = true
		check(locked and (fan == null or not bool(fan.call("is_shown"))), "%s-locked: the fan is gone after the lock" % label)
		await capture("%s-locked" % label)
		paused = false


# ---------------------------------------------------------------- impacts --

func _impacts() -> void:
	var arena: Node = await new_arena()
	var hero := hero_point(arena)
	var jackal := spawn(arena, JACKAL, hero + Vector3(-5.0, 0.0, 2.0))
	var walker := spawn(arena, WALKER, hero + Vector3(-2.0, 0.0, 2.05))
	if jackal == null or walker == null:
		check(false, "the impact staging spawns")
		return
	var walker_hp := float(walker.get("health"))
	jackal.call("_start_telegraph", Vector3(1.0, 0.0, 0.0))
	var shoved: bool = await wait_for(func() -> bool: return float(walker.call("charge_shove_remaining")) > 0.0, 180)
	paused = true
	check(shoved and int(walker.get("charge_shoves_received")) == 1 and float(walker.get("health")) == walker_hp,
		"impact-shove: the Walker is mid-shove, undamaged")
	readable(walker.global_position, "impact-shove: the shoved Walker")
	await capture("impact-shove")
	paused = false
	await wait_for(func() -> bool: return int(jackal.get("state")) == J_RECOVER, 180)
	# Wall stop.
	arena.combat.clear_transient_actors(null)
	await physics(3)
	var walled := spawn(arena, JACKAL, hero + Vector3(-5.0, 0.0, 2.0))
	if walled == null:
		check(false, "the wall-stop Jackal spawns")
		return
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.3, 3.0, 4.0)
	shape.shape = box
	wall.add_child(shape)
	var mesh := MeshInstance3D.new()
	var visual := BoxMesh.new()
	visual.size = box.size
	mesh.mesh = visual
	wall.add_child(mesh)
	arena.add_child(wall)
	wall.global_position = Vector3(hero.x - 2.0, hero.y + 1.5, hero.z + 2.0)
	await physics(2)
	walled.call("_start_telegraph", Vector3(1.0, 0.0, 0.0))
	var stopped: bool = await wait_for(func() -> bool: return int(walled.get("state")) == J_RECOVER, 180)
	paused = true
	check(stopped and walled.global_position.x < hero.x - 2.0, "impact-wallstop: the sprint stopped at the real wall")
	readable(walled.global_position, "impact-wallstop: the Jackal")
	await capture("impact-wallstop")
	paused = false
	wall.queue_free()
	# The run's presentation clear.
	arena.combat.clear_transient_actors(null)
	await physics(3)
	var shown_jackal := spawn(arena, JACKAL, hero + Vector3(-5.0, 0.0, 2.0))
	shown_jackal.call("_start_telegraph", Vector3(1.0, 0.0, 0.0))
	await physics(6)
	var fan: Node = shown_jackal.get("fan")
	var fan_samples_before: Array[Vector3] = []
	if fan != null:
		fan_samples_before.assign(fan_samples(fan)[0])
	arena.combat.clear_attack_presentation()
	paused = true
	check(fan != null and not bool(fan.call("is_shown")), "impact-clear: the presentation clear hid the fan")
	await capture("impact-clear")
	if fan != null:
		await prove_hidden(fan, "impact-clear", fan_samples_before)
	paused = false
	# Death mid-sprint.
	arena.combat.clear_transient_actors(null)
	await physics(3)
	var dying := spawn(arena, JACKAL, hero + Vector3(-5.0, 0.0, 2.0))
	dying.call("_start_telegraph", Vector3(1.0, 0.0, 0.0))
	await wait_for(func() -> bool: return int(dying.get("state")) == J_CHARGE, 120)
	var dying_fan: Node = dying.get("fan")
	var dying_samples: Array[Vector3] = []
	if dying_fan != null and bool(dying_fan.call("is_shown")):
		dying_samples.assign(fan_samples(dying_fan)[0])
	dying.call("take_hit", 1.0e6)
	paused = true
	check(bool(dying.get("is_dead")) and (dying_fan == null or not bool(dying_fan.call("is_shown"))),
		"impact-death: death mid-sprint leaves no fan")
	await capture("impact-death")
	if dying_fan != null and is_instance_valid(dying_fan):
		await prove_hidden(dying_fan, "impact-death", dying_samples)
	paused = false


# ------------------------------------------------------------------ orbit --

func _orbit() -> void:
	var arena: Node = await new_arena()
	var hero := hero_point(arena)
	var boss: Node3D = await spawn_boss(arena, ABOMINATION_BOSS, hero + Vector3(0.0, 0.0, -2.5), 2, true)
	if boss == null:
		check(false, "the escalated boss spawns")
		return
	check(bool(boss.call("is_escalated")), "a real escalated Abomination (stage 2, regular event)")
	place_hero(arena, hero)
	boss.call("_start_windup", pattern_of(boss, BossAttackPattern.Kind.SLAM), Vector3(0.0, 0.0, 1.0))
	await physics(6)
	var columns: Array[Node3D] = []
	for field: Node3D in arena.hazards.live_hazards():
		if field.get("orbit") != null:
			columns.append(field)
	check(columns.size() == 6, "six orbiting outer columns")
	if columns.size() != 6:
		return
	var center: Vector3 = (columns[0].get("orbit") as RefCounted).get(&"center")
	paused = true
	var warned := true
	for column in columns:
		var state: Dictionary = (column.call("get_orbit_view") as Node).call("state")
		if not bool(state.get("shown", false)) or absf(rad_to_deg(absf(float(state["arc_to"]) - float(state["arc_from"]))) - 45.0) > 0.01:
			warned = false
	check(warned and not bool(columns[0].call("is_active")), "orbit-warning: every column shows its whole 45 deg footprint and direction")
	readable(center, "orbit-warning: the slam centre")
	await capture("orbit-warning")
	var proven := 0
	for column in columns:
		if proven >= 2:
			break
		var cam := camera()
		if cam != null and root.get_visible_rect().has_point(cam.unproject_position(column.global_position)):
			await prove_footprint(column, false, "orbit-warning")
			proven += 1
	check(proven >= 2, "orbit-warning: two on-screen footprints were proven (%d)" % proven)
	paused = false
	await wait_for(func() -> bool: return float(columns[0].get("orbit_active_elapsed")) >= 0.5, 240)
	paused = true
	var turn_state: Dictionary = (columns[0].call("get_orbit_view") as Node).call("state")
	check(bool(columns[0].call("is_active")) and absf(float(turn_state["arc_from"]) - float(columns[0].get("orbit_angle"))) < 0.0001,
		"orbit-turn: ACTIVE, the footprint starts at the column's CURRENT bearing")
	await capture("orbit-turn")
	proven = 0
	for column in columns:
		if proven >= 1:
			break
		var cam := camera()
		if cam != null and root.get_visible_rect().has_point(cam.unproject_position(column.global_position)):
			await prove_footprint(column, true, "orbit-turn")
			proven += 1
	paused = false
	await wait_for(func() -> bool: return float(columns[0].get("orbit_active_elapsed")) >= 1.3, 240)
	paused = true
	check(int(boss.get("state")) == B_ATTACK, "orbit-active-late: the boss is still planted")
	await capture("orbit-active-late")
	paused = false
	await wait_for(func() -> bool: return not is_instance_valid(columns[0]) or not bool(columns[0].call("is_active")), 240)
	paused = true
	var faded := true
	for column in columns:
		if is_instance_valid(column) and bool(((column.call("get_orbit_view") as Node).call("state") as Dictionary).get("shown", false)):
			faded = false
	check(faded, "orbit-fading: every footprint warning is gone")
	await capture("orbit-fading")
	paused = false


# ---------------------------------------------------------------- cistern --

func _cistern() -> void:
	# Cistern stills (see the header). Whatever path the staging returns by, every
	# simulated move action is released and the tree runs again.
	await _cistern_staging()
	release_input()
	paused = false
	var held: Vector2 = gi.call("get_move_vector")
	check(held == Vector2.ZERO, "cistern: every simulated move action is released (no held input leaks, %s)" % str(held))


func _cistern_staging() -> void:
	var arena: Node = await new_arena()
	# The run's OWN Cistern trial, isolated BEFORE arrival through its documented
	# fixture control (CisternChallenge.wave_plan is a private per-run copy "that
	# lets a fixture exercise invalid authoring data"): an empty plan makes the
	# arrival take the quiet ABORTED exit - no wave, no pressure, ordinary
	# scheduling left off - while advance() keeps updating the live shared
	# heading every PLAYING frame in the bound area. No production change.
	var trial: Node = null
	var unknown := PackedStringArray()
	for encounter: Node in arena.encounters:
		var bound := StringName(encounter.get("area_id"))
		if bound != &"cistern" and bound != &"":
			continue
		if trial == null and encounter.has_method(&"_bind_spawn_role") \
				and int(encounter.get("phase")) == CISTERN_PHASE_IDLE:
			trial = encounter
		else:
			unknown.append(String(encounter.name))
	check(trial != null and unknown.is_empty(),
		"cistern: the run's real Cistern trial (IDLE) is the only encounter bound to the Cistern ([%s])" % ", ".join(unknown))
	if trial == null:
		return
	var empty_plan: Array = []
	trial.set("wave_plan", empty_plan)
	arena.travel.debug_enabled = true
	var started := bool(arena.travel.debug_travel_now(true))
	var in_cistern := func() -> bool:
		return arena.get_area_id() == &"cistern" and int(trial.get("phase")) == CISTERN_PHASE_ABORTED
	var arrived: bool = await wait_for(in_cistern, 180)
	await frames(4)
	arena.run_state.immunity_remaining = 1.0e6
	arena.director.spawning_enabled = false
	var quiet: Dictionary = trial.call("snapshot")
	check(started and arrived and int(quiet.get("wave", -1)) == 0 and int(quiet.get("pending", -1)) == 0
		and int(quiet.get("alive", -1)) == 0 and int(quiet.get("pressure_spawned", -1)) == 0
		and not bool(trial.call("owns_spawning")),
		"cistern: real travel into the Cistern area; the trial's wave scheduling is isolated (quiet ABORTED exit, nothing spawned)")
	if not arrived:
		return
	# The REAL player walks: physics on, held simulated move input (released by
	# _cistern), real movement_intent -> the trial's live FlankHeading.
	var hero_node: CharacterBody3D = arena.player
	hero_node.set_physics_process(true)
	# Separation runway: 40 m west of the arrival point, 8 m inside the west
	# wall of the 96 m room, so the separation runway below fits in the room.
	place_hero(arena, hero_node.global_position + Vector3(-40.0, 0.0, 0.0))
	await physics(2)
	var heading_model: RefCounted = trial.get("flank_heading")
	var moving_before := int(heading_model.get(&"moving_updates"))
	var walk_from := hero_node.global_position
	Input.action_press(&"move_right")
	var steady := func() -> bool:
		var now: Vector3 = heading_model.get(&"heading")
		return now.dot(Vector3.RIGHT) >= cos(deg_to_rad(2.0)) and hero_node.global_position.x - walk_from.x >= 1.0
	var settled: bool = await wait_for(steady, 150)
	var intent: Vector3 = hero_node.call("movement_intent")
	var walked := hero_node.global_position.x - walk_from.x
	var heading: Vector3 = heading_model.get(&"heading")
	check(settled and int(heading_model.get(&"moving_updates")) > moving_before and intent.x >= 1.0
		and absf(intent.z) < 0.001 and walked >= 1.0,
		"cistern: held move input really walks the player east (%.2f m, %.2f m/s); the trial's LIVE heading follows (%.2f deg off)"
		% [walked, intent.length(), rad_to_deg(heading.angle_to(Vector3.RIGHT))])
	# A well-spaced FRONT cohort (4 rows x 6, 1.4 m apart) bound through the
	# trial's own production hook. Sides are handed out by FlankHeading in bind
	# order (+1, -1, ...); the spawn order pairs them with the matching half of
	# the block so neither half must cross through the other. The block starts
	# ENTIRELY ahead (both flank bands empty), so every flanking / rear pose
	# below is produced by the live route, never inherited from the staging.
	var hero := hero_node.global_position
	var across := Vector3(-heading.z, 0.0, heading.x)
	var bound_before := int(trial.get("flank_roles_bound"))
	var scarab_definition: Resource = load(SCARAB)
	var cohort: Array[Node3D] = []
	for ahead: float in COHORT_ROWS:
		for lateral: float in COHORT_LATERALS:
			for sign_value: float in [-1.0, 1.0]:
				var body: Node3D = arena.director.spawn_definition(scarab_definition,
					{"setup": Callable(trial, "_bind_spawn_role"), "xp_reward": 0},
					hero + heading * ahead + across * (sign_value * lateral))
				if body != null:
					cohort.append(body)
	var per_side := COHORT_ROWS.size() * COHORT_LATERALS.size()
	var expected := per_side * 2
	var plus := 0
	var minus := 0
	var roles_ok := cohort.size() == expected
	for body in cohort:
		if not bool(body.call("is_cistern_flanker")) or absf(float(body.call("pursuit_speed")) - 7.2) > 0.001:
			roles_ok = false
		if float(body.get("flank_side")) > 0.0:
			plus += 1
		else:
			minus += 1
	check(roles_ok and plus == per_side and minus == per_side
		and int(trial.get("flank_roles_bound")) - bound_before == expected,
		"cistern: %d Scarabs bound through the trial's own _bind_spawn_role (7.2 m/s flankers, production sides %d / %d)"
		% [cohort.size(), plus, minus])
	var start := cistern_pose(hero, heading, cohort)
	check(int(start["front"]) == expected and int(start["left"]) == 0 and int(start["right"]) == 0
		and float(start["nearest"]) >= 6.0,
		"cistern: the cohort starts ENTIRELY ahead within 30 deg (%d of %d, flank bands %d / %d, nearest %.1f m)"
		% [int(start["front"]), expected, int(start["left"]), int(start["right"]), float(start["nearest"])])
	# cistern-front: the initial pose, the player still walking towards it.
	await physics(3)
	paused = true
	hero = hero_node.global_position
	heading = heading_model.get(&"heading")
	var ahead_count := 0
	var centroid := Vector3.ZERO
	for body in cohort:
		if is_instance_valid(body) and absf(FlankHeadingScript.bearing_of(hero, body.global_position, heading)) < PI * 0.5 \
				and flat(body.global_position, hero) > 2.5:
			ahead_count += 1
			centroid += body.global_position / float(expected)
	check(ahead_count == expected, "cistern-front: the whole cohort still approaches from ahead (%d of %d)" % [ahead_count,
		expected])
	readable(hero, "cistern-front: the player")
	readable(centroid, "cistern-front: the front cohort")
	await capture("cistern-front")
	paused = false
	# cistern-swarm: within a bounded window of steady forward movement, both
	# bound groups stand on their OWN flanks while the forward lane is open.
	var flanked := func() -> bool:
		var pose := cistern_pose(hero_node.global_position, heading_model.get(&"heading"), cohort)
		return int(pose["own_left"]) >= 6 and int(pose["own_right"]) >= 6 and int(pose["blocking"]) == 0
	var flanking: bool = await wait_for(flanked, 180)
	paused = true
	hero = hero_node.global_position
	heading = heading_model.get(&"heading")
	intent = hero_node.call("movement_intent")
	var swarm := cistern_pose(hero, heading, cohort)
	check(flanking and int(swarm["own_left"]) >= 6 and int(swarm["own_right"]) >= 6,
		"cistern-swarm: both bound groups flank on their OWN side of the moving player (%d / %d of %d; bands %d / %d)"
		% [int(swarm["own_left"]), int(swarm["own_right"]), per_side, int(swarm["left"]), int(swarm["right"])])
	check(flanking and int(swarm["blocking"]) == 0 and intent.length() >= 1.0
		and heading.dot(Vector3.RIGHT) >= cos(deg_to_rad(5.0)),
		"cistern-swarm: the forward escape lane is open (no Scarab within 2.5 m ahead) while the player keeps moving")
	readable(hero, "cistern-swarm: the player")
	await capture("cistern-swarm")
	paused = false
	# The open lane is a REAL escape: the player keeps walking through it.
	var escape_from := hero_node.global_position
	await physics(45)
	var advanced := (hero_node.global_position - escape_from).dot(heading)
	check(advanced >= 3.0, "cistern-swarm: the moving player really escaped forward (%.2f m along its heading in 0.75 s)"
		% advanced)
	# Separation runway STAGING (rear-closing). Right after the escape the
	# whole cohort can trail INSIDE its own bite range (a mean of 3.5 m was
	# observed in a rendered run): windups, strikes and recoveries legitimately
	# stop pursuit there, so the trailing mean was no approach measure at all.
	# The player therefore keeps its REAL full walk speed on the same heading
	# (faster than the 7.2 m/s flankers) until the trailing cohort is genuinely
	# separated BEFORE any bite: every live Scarab behind, trailing mean >=
	# RUNWAY_MEAN_GAP, nearest >= RUNWAY_NEAREST_GAP (outside the 4.5 m rear
	# band the next still measures) and none committed to an attack. Bounded
	# (300 steps: the flankers now trail an 8 m/s walk by only ~0.8 m/s, so
	# the runway needs more time than at 5.6 m/s; the east-wall margin check
	# below still proves the walk stayed inside the room); a miss FAILS.
	# Nothing is teleported, no threshold below is relaxed and no production
	# value is tuned for this fixture.
	var separated := func() -> bool:
		return bool(cistern_separation(hero_node.global_position, heading_model.get(&"heading"), cohort)["ok"])
	var opened: bool = await wait_for(separated, 300)
	var runway := cistern_separation(hero_node.global_position, heading_model.get(&"heading"), cohort)
	check(opened and bool(runway["ok"]),
		"cistern: a real full-speed runway opens a PRE-bite separation (%d of %d behind, mean %.2f m, nearest %.2f m, %d committed)"
		% [int(runway["behind"]), int(runway["alive"]), float(runway["mean"]), float(runway["nearest"]), int(runway["committed"])])
	# cistern-rear-closing: a slower deliberate walk on the SAME heading (a
	# partial move input above the player's own deadzone: 40 % of walk speed,
	# slower than the 7.2 m/s flankers), so the trailing Scarabs close in.
	var settings: Object = gi.get("settings")
	var deadzone := clampf(float(settings.get("move_deadzone")) if settings != null else 0.2, 0.0, 0.95)
	Input.action_release(&"move_right")
	Input.action_press(&"move_right", deadzone + 0.4 * (1.0 - deadzone))
	await physics(2)
	var slow: Vector3 = hero_node.call("movement_intent")
	hero = hero_node.global_position
	heading = heading_model.get(&"heading")
	var trailing: Array[Node3D] = []
	for body in cohort:
		if is_instance_valid(body) and not bool(body.get("is_dead")) \
				and absf(FlankHeadingScript.bearing_of(hero, body.global_position, heading)) >= PI * 0.5:
			trailing.append(body)
	var gap_before := mean_gap(hero, trailing)
	check(slow.length() >= 1.0 and slow.length() <= 7.2 - 0.5 and slow.normalized().dot(heading) >= cos(deg_to_rad(5.0))
		and trailing.size() >= 6,
		"cistern: a slower deliberate walk (%.2f m/s < 7.2 m/s) on the same heading; %d Scarabs trail behind (mean %.2f m)"
		% [slow.length(), trailing.size(), gap_before])
	var closing := func() -> bool:
		var at: Vector3 = hero_node.global_position
		var pose := cistern_pose(at, heading_model.get(&"heading"), cohort)
		return int(pose["rear_plus"]) >= 3 and int(pose["rear_minus"]) >= 3 and mean_gap(at, trailing) <= gap_before - 1.0
	var closed: bool = await wait_for(closing, 300)
	paused = true
	hero = hero_node.global_position
	heading = heading_model.get(&"heading")
	var rear := cistern_pose(hero, heading, cohort)
	var gap_now := mean_gap(hero, trailing)
	check(closed and int(rear["rear_plus"]) >= 3 and int(rear["rear_minus"]) >= 3,
		"cistern-rear-closing: BOTH bound groups close on the rear (%d / %d within 4.5 m behind)"
		% [int(rear["rear_plus"]), int(rear["rear_minus"])])
	check(closed and gap_now <= gap_before - 1.0 and heading.dot(Vector3.RIGHT) >= cos(deg_to_rad(5.0)),
		"cistern-rear-closing: the trailing Scarabs really closed in (mean %.2f -> %.2f m) on the steady heading"
		% [gap_before, gap_now])
	readable(hero, "cistern-rear-closing: the player")
	await capture("cistern-rear-closing")
	# The whole real walk stayed inside the room (never pressed against the east
	# wall, which would stop the player and fake a closing).
	var room: Rect2 = arena.areas.current.bounds
	var east_margin := room.end.x - hero.x
	check(east_margin >= 3.0, "cistern: the whole real walk stayed inside the room (%.1f m to the east wall)" % east_margin)
	paused = false
	print("info: cistern front %s swarm %s runway %s rear %s walked=%.2f advanced=%.2f slow=%.2f m/s trailing=%d gap %.2f -> %.2f east_margin=%.1f"
		% [str(start), str(swarm), str(runway), str(rear), walked, advanced, slow.length(), trailing.size(), gap_before,
		gap_now, east_margin])
