extends SceneTree

# ---------------------------------------------------------------------------
# ULTIMATE PIXEL visual fixture (Ultimate pixel-art pass): captures of the REAL arena, camera,
# render pipeline, Player and enemies with each of the six Ultimates really
# equipped (one per arena, through the real unlock gate) and really activated
# by the input action. No mock art. The tree is PAUSED for every still; time
# advances only through production clocks:
#   step(n)   exactly n PLAYING iterations (the enemy pixel suites' CLOCK HANDSHAKE),
#             audited against the Ultimate presentation's own physics clock
#             (UltimatePixelFx.clock(), advanced once per PLAYING physics step
#             by the UltimateController) AND Arena.elapsed_time (process). The
#             activation press is injected INSIDE such a measured step. The
#             fresh-arena settle is audited separately on Arena.elapsed_time;
#             an operational step that could not be measured fails check_clock.
# Before every PNG the effect's real state, its real records and the non-empty
# rendered records are asserted.
#
# PIXEL PROOFS (real renderer only; logical points map into the PHYSICAL PNG
# through root.get_stretch_transform())
#   SUBJECT-HIDDEN A/B with the tree paused: frame A, a reference R with ONLY
#   the subject node hidden (the batched view, the Titan blade, an afterimage),
#   the node restored and frame B re-captured (unstable A != B pixels are
#   skipped). Every drawn instance is READ BACK from the MultiMesh and decoded
#   to its atlas cell; a texel counts only where the subject really CHANGED the
#   pixel (so depth-occluded texels, texels under the HUD and background-
#   coloured texels are never judged: real depth, no mask guessing), and
#   >= 70 % of those changed texels (and of the wanted kind's) must show their
#   own atlas colour within GPU tolerance. The fine Crossfire strips and
#   one-texel HAIRLINES (radius and guard dashes) are judged in the 3 x 3
#   pixel neighbourhood of each sample. Tracers repeat at world texel size.
#   UI COVER samples under REAL painted HUD rectangles count as "ui" and are
#   never judged.
#   LEGIBILITY the same A/B over the player's and the enemies' bodies and an
#   active ground hazard: the subject may change only a bounded share of them.
#
# PER WINDOW SIZE (1280x720 and 640x480, WINDOWED, exact PNG size asserted)
#   sun-launch / -travel / -aim, gravity-early / -pull (+ hazard legibility),
#   cross-volley / -layers / -fade, dragon-ignite / -burn / -burst,
#   titan-held / -swing, harvest-dash / -turns
# SEQUENCE (1280x720): six frames every 5 physics steps (12 fps) per effect
# FAR ORIGIN (1280x720): the Gravity Core beyond +-2048 m: read-back quads
#   inside the view's LOCAL custom_aabb, the same pixel proof
# LOAD (1280x720, timing INFORMATION ONLY): six SEQUENTIAL runs, one equipped
#   Ultimate each, against 240 real enemies; caps asserted, frame-time
#   percentiles / draw calls / occupancy printed only.
#
#   REAL RENDERER REQUIRED (headless prints UNSUPPORTED and fails).
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 \
#       --script res://tests/visual/ultimate_pixel_visual.gd -- --out=<absolute folder OUTSIDE the project>
#   (Compatibility: add --rendering-method gl_compatibility and another --out)
# Prints "SECTION", "CAPTURE", "info:" and
# "ULTIMATE PIXEL VISUAL captures=N checks=N failures=M sections=K/K".
# Fixture staging (also in the manifest): immune player, spawning off, enemies
# spawned through the SpawnDirector and standing still, the pad aim pinned to
# the right half of the screen (away from the upper-left HUD), the charge
# filled through its model, triggers / swings through the Player's own attack
# code at paused instants, debug placement of the player far from the origin.
# ---------------------------------------------------------------------------

const Fixture := preload("res://tests/support/ultimate_pixel_fixture.gd")
const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const PixelArt := preload("res://scripts/presentation/ultimate_pixel_art.gd")
const PixelFx := preload("res://scripts/presentation/ultimate_pixel_fx.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const BLOATED := "res://data/enemies/bloated.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := Fixture.WALKER
const TANK := Fixture.TANK
const SEQUENCE_STEPS := 5
const SEQUENCE_FRAMES := 6
const LOAD_SECONDS := 6.0
const CROWD := 240
const CLOCK_TOLERANCE := 0.0001
const COLOR_TOLERANCE := 0.09
const STABLE_TOLERANCE := 0.02
const CHANGE_TOLERANCE := 0.03
const UI_ALPHA_MIN := 0.004
const FAR_TARGETS := {"farorigin-pos": Vector3(5216.0, 0.05, 3104.0), "farorigin-neg": Vector3(-6304.0, 0.05, -4720.0)}

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
# Lower bounds counted from the source for both sizes (reachable headless;
# captures add size / mapping checks and every proof only when rendering).
var section_minimums := {"sun": 14, "gravity": 12, "crossfire": 12, "dragon": 12, "titan": 12, "harvest": 12, "sequence": 12,
	"farorigin": 4, "load": 12}
var _draw_scripts := {}
var manifest: Array = []
var clock_audit := {"calls": 0, "ticks": 0, "mismatches": 0, "unmeasured": 0, "worst_physics_error_s": 0.0,
	"worst_process_error_s": 0.0, "warmup_calls": 0, "warmup_ticks": 0, "warmup_unmeasured": 0}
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
	var stamps := Fixture.file_stamps(PERSISTED)
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	out_folder = _out_folder()
	print("info: renderer method=%s adapter=%s display=%s physics_ticks=%d out=%s" % [RenderingServer.get_current_rendering_method(),
		RenderingServer.get_video_adapter_name(), DisplayServer.get_name(), Engine.physics_ticks_per_second, out_folder])
	if not rendering():
		print("ULTIMATE PIXEL VISUAL UNSUPPORTED MODE headless: no stills, no MultiMesh read-backs (real renderer required)")
	for size_value: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
		var tag := "%dx%d" % [size_value.x, size_value.y]
		begin("sun")
		var settled := await set_window(size_value)
		check(not rendering() or settled, "%s: the window settled (windowed)" % tag)
		await _sun(size_value, tag)
		begin("gravity")
		await _gravity(size_value, tag)
		begin("crossfire")
		await _crossfire(size_value, tag)
		begin("dragon")
		await _dragon(size_value, tag)
		begin("titan")
		await _titan(size_value, tag)
		begin("harvest")
		await _harvest(size_value, tag)
	begin("sequence")
	await set_window(Vector2i(1280, 720))
	await _sequences(Vector2i(1280, 720))
	begin("farorigin")
	await _far_origin(Vector2i(1280, 720))
	begin("load")
	await _load_case()
	print("info: clock audit %s" % str(clock_audit))
	_write_manifest()
	Fixture.unpin_aim(gi)
	Input.action_release(&"ultimate")
	paused = false
	subject = null
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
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
	check(Fixture.file_stamps(PERSISTED) == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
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
	print("ULTIMATE PIXEL VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures, complete,
		section_minimums.size()])
	quit(0 if failures == 0 and complete == section_minimums.size() else 1)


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

func new_arena(ultimate_id: StringName, seed_value: int) -> Node:
	# The Fixture's arena recipe with the settle steps AUDITED (pre-subject warmup).
	paused = false
	subject = null
	Input.action_release(&"ultimate")
	gp.end_debug_lease()
	gp.begin_debug_lease()
	Fixture.unlock(gp, ultimate_id)
	var index := Fixture.character_index(ultimate_id)
	session.selected_character = index
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(index, ultimate_id)
	var arena: Node = (load(Fixture.ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in Fixture.SEEDS:
		arena.set(property, seed_value)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await step(2, true)
	subject = arena.ultimates.pixel_fx
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	return arena


func clocks() -> Dictionary:
	var scene := current_scene
	if scene == null or not ("elapsed_time" in scene) or not is_instance_valid(subject):
		return {}
	return {"physics_s": float(subject.call("clock")), "process_s": float(scene.get("elapsed_time"))}


func process_clock() -> Dictionary:
	var scene := current_scene
	if scene == null or not ("elapsed_time" in scene):
		return {}
	return {"process_s": float(scene.get("elapsed_time"))}


func step(count: int, warmup: bool = false, press: StringName = &"") -> void:
	# Exactly `count` PLAYING iterations. `press` is pressed for the FIRST of
	# them (the real input edge inside a measured step) and released afterwards.
	if count <= 0:
		return
	var pre_subject := warmup and not is_instance_valid(subject)
	var before := process_clock() if pre_subject else clocks()
	paused = true
	await physics_frame
	paused = false
	if press != &"":
		Input.action_press(press)
	for index in range(count):
		await physics_frame
		if index == 0 and press != &"":
			Input.action_release(press)
	paused = true
	if pre_subject:
		_audit_warmup(count, before, process_clock())
	else:
		_audit(count, before, clocks())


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


func _audit(count: int, before: Dictionary, after: Dictionary) -> void:
	clock_audit["calls"] = int(clock_audit["calls"]) + 1
	clock_audit["ticks"] = int(clock_audit["ticks"]) + count
	if before.is_empty() or after.is_empty():
		clock_audit["unmeasured"] = int(clock_audit["unmeasured"]) + 1
		return
	var want := float(count) / float(Engine.physics_ticks_per_second)
	var physics_error := float(after["physics_s"]) - float(before["physics_s"]) - want
	var process_error := float(after["process_s"]) - float(before["process_s"]) - want
	clock_audit["worst_physics_error_s"] = maxf(float(clock_audit["worst_physics_error_s"]), absf(physics_error))
	clock_audit["worst_process_error_s"] = maxf(float(clock_audit["worst_process_error_s"]), absf(process_error))
	if absf(physics_error) > CLOCK_TOLERANCE or absf(process_error) > CLOCK_TOLERANCE:
		clock_audit["mismatches"] = int(clock_audit["mismatches"]) + 1
		if clock_failures.size() < 16:
			clock_failures.append({"section": section, "requested_steps": count, "physics_delta_s": want + physics_error,
				"process_delta_s": want + process_error})


func check_clock(label: String) -> void:
	var fresh := int(clock_audit["mismatches"]) - _audit_mark
	_audit_mark = int(clock_audit["mismatches"])
	var fresh_unmeasured := int(clock_audit["unmeasured"]) - _unmeasured_mark
	_unmeasured_mark = int(clock_audit["unmeasured"])
	check(fresh == 0 and fresh_unmeasured == 0 and int(clock_audit["warmup_unmeasured"]) == 0,
		"%s: every operational step(n) was measured (%d new unmeasured) and advanced exactly n/60 s on the presentation's physics clock and Arena.elapsed_time (%d new mismatches; needs --fixed-fps 60 --max-fps 60) %s"
		% [label, fresh_unmeasured, fresh, str(clock_failures.slice(maxi(0, clock_failures.size() - 2)))])


func activate(arena: Node) -> bool:
	# The REAL "ultimate" action, pressed inside a measured step.
	var controller: Node = arena.ultimates
	Fixture.fill_charge(arena)
	var before := int(controller.activations)
	await step(2, false, &"ultimate")
	return int(controller.activations) == before + 1 and bool(controller.is_busy())


func capture(file_name: String, expected: Vector2i, note: String = "", extra: Dictionary = {}) -> void:
	last_image = null
	if is_instance_valid(subject):
		subject.call("refresh")
	await frames(3)
	print("CAPTURE ", file_name)
	var entry := {"file": file_name + ".png", "size": "%dx%d" % [expected.x, expected.y], "kind": "actual-layout",
		"renderer": RenderingServer.get_current_rendering_method(), "clock": clocks(),
		"fx": subject.call("snapshot") if is_instance_valid(subject) else {},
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
	var image := await grab()
	check(image != null and image.get_size() == expected, "%s: the capture is really %dx%d (got %s)" % [file_name, expected.x,
		expected.y, str(image.get_size()) if image != null else "none"])
	if image == null or image.get_size() != expected:
		return
	image.save_png(path)
	captures += 1
	var logical := root.get_visible_rect()
	var mapped := Rect2(logical_to_image() * logical.position, Vector2.ZERO).expand(logical_to_image() * logical.end)
	var mapping_ok := mapped.position.distance_to(Vector2.ZERO) <= 1.0 and mapped.end.distance_to(Vector2(expected)) <= 1.0
	check(mapping_ok, "%s: the logical viewport %s maps onto the %dx%d PNG (%s)" % [file_name, str(logical), expected.x,
		expected.y, str(mapped)])
	last_image = image if mapping_ok else null


func grab() -> Image:
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func hidden_pair(nodes: Array[Node3D]) -> Array:
	# [R, B]: the frame with ONLY `nodes` hidden, then the frame restored
	# (tree paused; nothing else changes).
	if not rendering() or last_image == null:
		return []
	var shown: Array[bool] = []
	for node in nodes:
		shown.append(node.visible)
		node.visible = false
	await frames(3)
	var reference := await grab()
	for index in range(nodes.size()):
		nodes[index].visible = shown[index]
	await frames(3)
	var again := await grab()
	return [reference, again]


func logical_to_image() -> Transform2D:
	return root.get_stretch_transform()


func on_screen(camera: Camera3D, point: Vector3) -> bool:
	return not camera.is_position_behind(point) and root.get_visible_rect().has_point(camera.unproject_position(point))


func image_px(image: Image, physical: Vector2) -> Color:
	return image.get_pixel(clampi(floori(physical.x), 0, image.get_width() - 1), clampi(floori(physical.y), 0, image.get_height() - 1))


func channel_delta(a: Color, b: Color) -> float:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))


# ------------------------------------------------------------- UI cover --
# The HUD is drawn OVER the 3D frame. A sample under a REAL painted HUD
# rectangle is counted as "ui" and skipped - never judged.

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
		return painted
	return rect


func _control_drawn(control: Control, alpha: float) -> Rect2:
	# The rectangle a control really paints (conservative: a custom _draw or an
	# unknown painter counts as its whole rect).
	var rect := Rect2(Vector2.ZERO, control.size)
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
	if control is ProgressBar:
		var bar := control as ProgressBar
		var painted := _stylebox_drawn(bar.get_theme_stylebox("background"), rect, alpha)
		var fill := _stylebox_drawn(bar.get_theme_stylebox("fill"), rect, alpha)
		if fill.has_area() and bar.value > bar.min_value:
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


# ---------------------------------------------------------- pixel proofs --

func cell_origins() -> Dictionary:
	# atlas cell origin (texels) -> Vector3i(kind, variant, frame)
	var result := {}
	for key: int in PixelArt.cell_keys():
		var id := PixelArt.decode_key(key)
		var entry := PixelArt.cell(id.x, id.y, id.z)
		if entry.size() == 3:
			result[(entry[0] as Rect2i).position] = id
	return result


func view_layers(fx: Node) -> Array:
	# Every drawn instance of the batched view, READ BACK from the MultiMesh
	# and decoded to its atlas cell (real renderer only).
	var result: Array = []
	var view := fx.call("view_node") as MultiMeshInstance3D
	if view == null or not view.is_visible_in_tree() or not rendering():
		return result
	var atlas := PixelArt.atlas_image()
	var atlas_size := Vector2(atlas.get_width(), atlas.get_height())
	var origins := cell_origins()
	var multimesh := view.multimesh
	for index in range(multimesh.visible_instance_count):
		var data := multimesh.get_instance_custom_data(index)
		var origin := Vector2i(roundi(data.r * atlas_size.x), roundi(data.g * atlas_size.y))
		var region_size := Vector2i(maxi(roundi(absf(data.b) * atlas_size.x), 1), maxi(roundi(data.a * atlas_size.y), 1))
		var id := Vector3i(-1, -1, -1)
		if origins.has(origin):
			id = origins[origin]
		else:
			# Ultimate refinements HEAD MODE: a tail-cropped cell starts inside its rect
			# and ends on the rect's east edge (same row, same height).
			for cell_origin: Vector2i in origins:
				var cell_id: Vector3i = origins[cell_origin]
				var rect: Rect2i = PixelArt.cell(cell_id.x, cell_id.y, cell_id.z)[0]
				if rect.position.y == origin.y and rect.size.y == region_size.y and origin.x > rect.position.x \
						and absi(origin.x + region_size.x - rect.end.x) <= 1:
					id = cell_id
					break
		if id.x < 0 or (data.b < 0.0) != (id.x == PixelArt.Kind.TRACER):
			result.append({"undecoded": true})
			continue
		result.append({"placed": view.global_transform * multimesh.get_instance_transform(index),
			"region": atlas.get_region(Rect2i(origin, region_size)), "size": region_size, "kind": id.x})
	return result


func blade_layer(node: MeshInstance3D, kind: int, variant: int) -> Dictionary:
	# The Titan crescent / echo quad as one decodable layer (texel (x, y) of
	# its cell -> the node's local (x - pivot.x, 0, y - pivot.y) x 0.055 m).
	var entry := PixelArt.cell(kind, variant, 0)
	var rect: Rect2i = entry[0]
	var size := Vector2(rect.size) * PixelArt.PIXEL_SIZE
	var origin := Vector3((float(rect.size.x) * 0.5 - PixelArt.CRESCENT_PIVOT.x) * PixelArt.PIXEL_SIZE, 0.0,
		(float(rect.size.y) * 0.5 - PixelArt.CRESCENT_PIVOT.y) * PixelArt.PIXEL_SIZE)
	var local := Transform3D(Basis(Vector3(size.x, 0.0, 0.0), Vector3(0.0, 0.0, -size.y), Vector3.UP), origin)
	return {"placed": node.global_transform * local, "region": PixelArt.cell_image(kind, variant, 0), "size": rect.size, "kind": kind}


func _close(seen: Color, texel: Color) -> bool:
	return absf(seen.r - texel.r) <= COLOR_TOLERANCE and absf(seen.g - texel.g) <= COLOR_TOLERANCE and absf(seen.b - texel.b) <= COLOR_TOLERANCE


func pixel_proof(arena: Node, layers: Array, pair: Array, want_kind: int, label: String, min_changed: int = 12) -> void:
	# See PIXEL PROOFS in the header. `pair` = hidden_pair() of the subject.
	if not rendering() or last_image == null or pair.size() != 2:
		check(not rendering(), "%s: a rendered frame and its subject-hidden reference exist for the pixel proof" % label)
		return
	var camera: Camera3D = arena.camera
	var reference: Image = pair[0]
	var again: Image = pair[1]
	var to_image := logical_to_image()
	var ui := ui_rects()
	var undecoded := 0
	var sampled := 0
	var ui_count := 0
	var unstable := 0
	var changed := 0
	var matched := 0
	var want_changed := 0
	var want_matched := 0
	var kinds := {}
	for layer: Dictionary in layers:
		if layer.has("undecoded"):
			undecoded += 1
			continue
		var kind := int(layer["kind"])
		kinds[kind] = int(kinds.get(kind, 0)) + 1
		var size: Vector2i = layer["size"]
		var region: Image = layer["region"]
		var placed: Transform3D = layer["placed"]
		var hairline := PixelArt.is_hairline(kind)
		var tracer := kind == PixelArt.Kind.TRACER
		var points: Array = []
		if tracer:
			# Sample the centre and side sparks on the actual clipped leg. Verify
			# native pixel pitch independently of the shader's aspect calculation.
			var columns := placed.basis.x.length() / PixelArt.PIXEL_SIZE
			for x in range(0, floori(columns), 3):
				var u := (float(x) + 0.5) / columns
				for y in range(size.y):
					points.append([Vector3(u - 0.5, 0.5 - (float(y) + 0.5) / float(size.y), 0.0), region.get_pixel(x % size.x, y)])
		elif hairline:
			# A stretched solid row: 48 points along its centre line.
			for index in range(48):
				var u := (float(index) + 0.5) / 48.0
				points.append([Vector3(u - 0.5, 0.0, 0.0), region.get_pixel(clampi(floori(u * float(size.x)), 0, size.x - 1), size.y >> 1)])
		else:
			var step_x := maxi(1, ceili(float(size.x) / 28.0))
			var step_y := maxi(1, ceili(float(size.y) / 28.0))
			for y in range(0, size.y, step_y):
				for x in range(0, size.x, step_x):
					points.append([Vector3((float(x) + 0.5) / float(size.x) - 0.5, 0.5 - (float(y) + 0.5) / float(size.y), 0.0),
						region.get_pixel(x, y)])
		for point: Array in points:
			var texel: Color = point[1]
			if texel.a < 0.5:
				continue
			var world := placed * (point[0] as Vector3)
			if not on_screen(camera, world):
				continue
			var physical := to_image * camera.unproject_position(world)
			if ui_covers(ui, physical):
				ui_count += 1
				continue
			sampled += 1
			var hit := false
			var same := false
			var reach := 1 if hairline or tracer else 0
			for dy in range(-reach, reach + 1):
				for dx in range(-reach, reach + 1):
					var at := physical + Vector2(float(dx), float(dy))
					var seen := image_px(last_image, at)
					if channel_delta(seen, image_px(again, at)) > STABLE_TOLERANCE:
						if dx == 0 and dy == 0:
							unstable += 1
						continue
					if channel_delta(seen, image_px(reference, at)) <= CHANGE_TOLERANCE:
						continue
					hit = true
					same = same or _close(seen, texel)
			if not hit:
				continue
			changed += 1
			matched += 1 if same else 0
			if kind == want_kind:
				want_changed += 1
				want_matched += 1 if same else 0
	print("info: %s proof layers=%d undecoded=%d kinds=%s sampled=%d ui=%d unstable=%d changed=%d matched=%d want=%d %d/%d"
		% [label, layers.size(), undecoded, str(kinds), sampled, ui_count, unstable, changed, matched, want_kind, want_matched, want_changed])
	check(undecoded == 0 and int(kinds.get(want_kind, 0)) >= 1 and changed >= min_changed and float(matched) >= 0.7 * float(changed)
		and want_changed >= mini(6, min_changed) and float(want_matched) >= 0.7 * float(want_changed),
		"%s: PIXEL PROOF read-back instances decode to the atlas (kind %d present); %d texels were really CHANGED by the subject and %d show their own atlas colour (wanted kind %d/%d)"
		% [label, want_kind, changed, matched, want_matched, want_changed])


func legibility(arena: Node, points: Array, pair: Array, limit: float, label: String) -> void:
	# The share of `points` (actor bodies, a hazard's ground) whose pixel the
	# subject changed: bounded, so they stay legible under the effect.
	if not rendering() or last_image == null or pair.size() != 2:
		check(not rendering(), "%s: frames exist for the legibility proof" % label)
		return
	var camera: Camera3D = arena.camera
	var to_image := logical_to_image()
	var seen := 0
	var covered := 0
	for point: Vector3 in points:
		if not on_screen(camera, point):
			continue
		var physical := to_image * camera.unproject_position(point)
		seen += 1
		if channel_delta(image_px(last_image, physical), image_px(pair[0] as Image, physical)) > CHANGE_TOLERANCE:
			covered += 1
	print("info: %s legibility points=%d changed_by_effect=%d" % [label, seen, covered])
	check(seen >= 8 and float(covered) <= limit * float(seen),
		"%s: actors / hazard stay legible: the effect changes only %d of %d sampled body and ground points (limit %.0f %%)" % [label, covered,
		seen, limit * 100.0])


func body_points(arena: Node) -> Array:
	# A small grid on the player's and every enemy's upright body.
	var points: Array = []
	var bodies: Array = [arena.player]
	bodies.append_array(arena.enemies.get_children())
	for body: Node in bodies:
		var actor := body as Node3D
		if actor == null or actor.get("is_dead") == true:
			continue
		for height: float in [0.4, 0.9, 1.4]:
			for side: float in [-0.2, 0.0, 0.2]:
				points.append(actor.global_position + Vector3(side, height, 0.0))
	return points


func view_nodes(fx: Node) -> Array[Node3D]:
	var nodes: Array[Node3D] = [fx.call("view_node") as Node3D]
	return nodes


# -------------------------------------------------------------------- sun --

func _sun(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(Catalog.SUN_LANCE, 6101)
	var fx: Node = arena.ultimates.pixel_fx
	for offset: Vector3 in [Vector3(6.0, 0.0, 0.0), Vector3(8.0, 0.0, 2.0), Vector3(9.0, 0.0, -2.5), Vector3(11.0, 0.0, 0.8)]:
		Fixture.spawn(arena, WALKER if offset.x > 6.5 else TANK, offset, 500.0)
	await step(2)
	check(await activate(arena), "%s: Sun Lance activated by the real action inside a measured step" % tag)
	var lance: RefCounted = arena.ultimates.effect
	await step(1)
	fx.call("refresh")
	check(int(lance.call("live_shot_count")) >= 5 and int(fx.call("live_count", PixelArt.Kind.LANCE)) == int(lance.call("live_shot_count"))
		and int(fx.call("transient_count", PixelArt.Kind.SUN_MUZZLE)) >= 1,
		"%s sun-launch: the first volley's real shots and the muzzle fan are in the buffer (%d shots)" % [tag, int(lance.call("live_shot_count"))])
	await capture("sun-launch-%s" % tag, size_value, "the first volleys leave the muzzle")
	await step(20)
	fx.call("refresh")
	var heads := 0
	for record: Dictionary in lance.call("shot_records"):
		heads += 1 if on_screen(arena.camera, record["head"]) else 0
	check(int(lance.call("live_shot_count")) >= 10 and heads >= 5 and int(fx.get("drawn_instances")) >= int(lance.call("live_shot_count")),
		"%s sun-travel: a dense field of separate live lances on screen (%d live, %d on screen)" % [tag, int(lance.call("live_shot_count")), heads])
	await capture("sun-travel-%s" % tag, size_value, "dozens of real shots per second, each drawn on its head")
	var pair := await hidden_pair(view_nodes(fx))
	pixel_proof(arena, view_layers(fx), pair, PixelArt.Kind.LANCE, "sun-travel-%s" % tag, 40)
	legibility(arena, body_points(arena), pair, 0.5, "sun-travel-%s" % tag)
	Fixture.pin_aim(gi, arena, Vector3(1.0, 0.0, -0.7))
	await step(8)
	fx.call("refresh")
	var newest := -1
	var bent := 0
	for record: Dictionary in lance.call("shot_records"):
		newest = maxi(newest, int(record["volley"]))
	for record: Dictionary in lance.call("shot_records"):
		if int(record["volley"]) == newest and (record["direction"] as Vector3).z < -0.2:
			bent += 1
	check(bent >= 4 and int(lance.call("live_shot_count")) >= 10, "%s sun-aim: the newest volley follows the re-aimed stick while older shots keep flying" % tag)
	await capture("sun-aim-%s" % tag, size_value, "live aim: new volleys bend, shots in flight keep their line")
	check(controller_busy(arena) and bool(arena.player.ultimate_attack_locked), "%s: the barrage runs and the trigger is locked" % tag)
	check_clock("sun-%s" % tag)
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	arena.ultimates.cancel_for_travel()


func controller_busy(arena: Node) -> bool:
	return bool((arena.ultimates as Node).is_busy())


# ---------------------------------------------------------------- gravity --

func _gravity(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(Catalog.GRAVITY_CORE, 6201)
	var fx: Node = arena.ultimates.pixel_fx
	var pulled: Array[Node3D] = []
	for offset: Vector3 in [Vector3(4.5, 0.0, 2.8), Vector3(5.5, 0.0, -2.6), Vector3(7.5, 0.0, 1.2), Vector3(3.0, 0.0, -3.0)]:
		pulled.append(Fixture.spawn(arena, WALKER, offset, 500.0))
	# A real ACTIVE-capable ground hazard inside the radius (legibility).
	var hazard_definition: HazardDefinition = (load(BLOATED) as EnemyDefinition).death_hazard
	arena.hazards.request_hazard(hazard_definition, arena.player.global_position + Vector3(6.0, 0.0, -0.5), 0)
	arena.hazards.call("flush_now")
	await step(2)
	check(await activate(arena), "%s: Gravity Core activated by the real action" % tag)
	var core: RefCounted = arena.ultimates.effect
	await step(10)
	fx.call("refresh")
	var before_motes: Array = []
	for item: Dictionary in fx.call("live_items"):
		if int(item["kind"]) == PixelArt.Kind.MOTE:
			before_motes.append(item["point"])
	var core_before: Vector3 = core.get("core_position")
	check(int(fx.call("live_count", PixelArt.Kind.CORE)) == 1 and int(fx.call("live_count", PixelArt.Kind.RIM)) == 20
		and before_motes.size() == PixelFx.MOTES, "%s gravity-early: one core, the open 20-dash radius outline, 18 motes" % tag)
	await capture("gravity-early-%s" % tag, size_value, "small dark core, open true-radius outline, inward motes")
	await step(SEQUENCE_STEPS)
	fx.call("refresh")
	var core_after: Vector3 = core.get("core_position")
	var closer := 0
	var index := 0
	for item: Dictionary in fx.call("live_items"):
		if int(item["kind"]) != PixelArt.Kind.MOTE:
			continue
		var was: Vector3 = before_motes[index] if index < before_motes.size() else Vector3.ZERO
		var now: Vector3 = item["point"]
		if Vector2(now.x - core_after.x, now.z - core_after.z).length() < Vector2(was.x - core_before.x, was.z - core_before.z).length() - 0.01:
			closer += 1
		index += 1
	check(closer >= 12, "%s gravity: the motes really MOVE INWARD between two 12 fps frames (%d of 18 closer; the rest re-entered at the rim)" % [tag, closer])
	await step(45)
	fx.call("refresh")
	var moved := 0
	for enemy in pulled:
		moved += 1 if is_instance_valid(enemy) and int(enemy.get("ultimate_pulls_received")) > 0 else 0
	var rim_ok := true
	var centre: Vector3 = core.get("core_position")
	for item: Dictionary in fx.call("live_items"):
		if int(item["kind"]) == PixelArt.Kind.RIM:
			var point: Vector3 = item["point"]
			rim_ok = rim_ok and absf(Vector2(point.x - centre.x, point.z - centre.z).length() - 4.0) <= 0.06
	check(moved >= 2 and rim_ok and float(core.get("travelled")) > 1.5,
		"%s gravity-pull: enemies are really pulled, the core travelled, the outline sits ON the true 4 m radius" % tag)
	await capture("gravity-pull-%s" % tag, size_value, "pulled zombies stay readable inside the open outline")
	var pair := await hidden_pair(view_nodes(fx))
	pixel_proof(arena, view_layers(fx), pair, PixelArt.Kind.CORE, "gravity-pull-%s" % tag, 30)
	var points := body_points(arena)
	var hazard_centre: Vector3 = arena.player.global_position + Vector3(6.0, 0.05, -0.5)
	for gx in range(-3, 4):
		for gz in range(-3, 4):
			points.append(hazard_centre + Vector3(float(gx) * 0.3, 0.0, float(gz) * 0.3))
	legibility(arena, points, pair, 0.3, "gravity-pull-%s" % tag)
	check_clock("gravity-%s" % tag)
	arena.ultimates.cancel_for_travel()


# -------------------------------------------------------------- crossfire --

func _crossfire(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(Catalog.CROSSFIRE, 6301)
	var fx: Node = arena.ultimates.pixel_fx
	# Crossfire impact cluster: an aimed TANK 9 m out and six walkers ON its impact
	# cluster's lines (Fixture.cluster_crowd), plus two bystanders.
	var aimed := Fixture.spawn(arena, TANK, Vector3(9.0, 0.0, 0.0), 500.0)
	var crowd := Fixture.cluster_crowd(9.0 - float(aimed.call("get_body_radius")))
	for index: int in [0, 2, 5, 8, 10, 13]:
		Fixture.spawn(arena, WALKER, crowd[index], 500.0)
	for offset: Vector3 in [Vector3(5.0, 0.0, 4.0), Vector3(5.0, 0.0, -5.0)]:
		Fixture.spawn(arena, TANK, offset, 500.0)
	await step(2)
	check(await activate(arena), "%s: Crossfire activated by the real action" % tag)
	var cross: RefCounted = arena.ultimates.effect
	var pellets := int((arena.player.get_stats() as WeaponStats).projectile_count)
	Fixture.fire(arena, Vector3.RIGHT)
	fx.call("refresh")
	var camera := root.get_camera_3d()
	var barrel: Vector3 = arena.player.call("visual_muzzle", Vector3.RIGHT, Vector3.INF)
	var aligned := 0
	for layer: Dictionary in view_layers(fx):
		if layer.get("kind") == PixelArt.Kind.TRACER and barrel.is_finite():
			var segment: Transform3D = layer.placed
			var start := segment.origin - segment.basis.x * 0.5
			if camera.unproject_position(start).distance_to(camera.unproject_position(barrel)) < 1.0:
				aligned += 1
	check(aligned == pellets, "%s Crossfire muzzle alignment %d/%d" % [tag, aligned, pellets])
	var layers: Array = cross.call("last_layers")
	check(int(fx.call("transient_count", PixelArt.Kind.TRACER)) == pellets + 6 and layers.size() == 6 and int(cross.get("cross_hits")) >= 4
		and int(cross.get("primary_hits")) == 1 and int(fx.call("transient_count", PixelArt.Kind.SPARK)) >= 1,
		"%s cross-volley: %d pellet lines + a 6-line impact cluster on the aimed hit from the REAL geometry, real hits with sparks" % [tag, pellets])
	await capture("cross-volley-%s" % tag, size_value, "one trigger: instant aimed hit and the crossing impact cluster")
	var pair := await hidden_pair(view_nodes(fx))
	pixel_proof(arena, view_layers(fx), pair, PixelArt.Kind.TRACER, "cross-volley-%s" % tag, 40)
	legibility(arena, body_points(arena), pair, 0.45, "cross-volley-%s" % tag)
	# Seven steps (0.117 s) later the first trigger's tracers are one colour
	# step further when the second trigger fires.
	await step(6)
	Fixture.pin_aim(gi, arena, Vector3(1.0, 0.0, 0.35))
	await step(1)
	Fixture.fire(arena, Vector3(1.0, 0.0, 0.35).normalized())
	fx.call("refresh")
	var tracer_frames := {}
	for record: Dictionary in fx.call("transients"):
		if int(record["kind"]) == PixelArt.Kind.TRACER:
			tracer_frames[int(record["frame"])] = true
	check(int(fx.call("transient_count", PixelArt.Kind.TRACER)) == 2 * (pellets + 6) and tracer_frames.size() >= 2,
		"%s cross-layers: two triggers overlap as repeated crossing layers at different stepped colour frames %s" % [tag, str(tracer_frames.keys())])
	await capture("cross-layers-%s" % tag, size_value, "repeated layers of two triggers, the older one a colour step further")
	await step(10)
	fx.call("refresh")
	check(int(fx.call("transient_count", PixelArt.Kind.TRACER)) == pellets + 6 and int(arena.bullets.get_child_count()) == 0,
		"%s cross-fade: the first trigger's tracers are gone after 0.25 s, the second still fades; no pellet is flying" % tag)
	await capture("cross-fade-%s" % tag, size_value, "tracers vanish quickly: no lasting floor grid")
	check_clock("crossfire-%s" % tag)
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	arena.ultimates.cancel_for_travel()


# ----------------------------------------------------------------- dragon --

func _dragon(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(Catalog.DRAGON_BREATH, 6401)
	var fx: Node = arena.ultimates.pixel_fx
	for z: float in [-1.0, 0.0, 1.0]:
		for x: float in [3.2, 4.2]:
			Fixture.spawn(arena, TANK, Vector3(x, 0.0, z), 500.0)
	await step(2)
	check(await activate(arena), "%s: Dragon Breath activated by the real action" % tag)
	var dragon: RefCounted = arena.ultimates.effect
	Fixture.fire(arena, Vector3.RIGHT)
	fx.call("refresh")
	check(int(fx.call("transient_count", PixelArt.Kind.DRAGON_FLASH)) == 1 and int(fx.call("transient_count", PixelArt.Kind.EMBER)) == 6
		and int(fx.call("transient_count", PixelArt.Kind.SMOKE)) == 2 and bool(arena.player.ultimate_incendiary),
		"%s dragon-ignite: ONE ignition flash per trigger with its embers and smoke queued; the shells are incendiary" % tag)
	await capture("dragon-ignite-%s" % tag, size_value, "broad white-hot muzzle wedge (frame 0)")
	var pair := await hidden_pair(view_nodes(fx))
	pixel_proof(arena, view_layers(fx), pair, PixelArt.Kind.DRAGON_FLASH, "dragon-ignite-%s" % tag, 30)
	await step(30)
	fx.call("refresh")
	var flames: Array = dragon.call("flame_records")
	check(flames.size() >= 2 and int(fx.call("live_count", PixelArt.Kind.FLAME)) == flames.size() and int(dragon.get("primary_ignitions")) >= 1
		and int(fx.call("transient_count", PixelArt.Kind.DRAGON_FLASH)) == 0,
		"%s dragon-burn: one core body flame per live burn (%d, framed by its engulfing tongues); the flash is long gone (no continuous flamethrower)" % [tag, flames.size()])
	await capture("dragon-burn-%s" % tag, size_value, "burning targets engulfed: core flame plus stepped fire tongues")
	pair = await hidden_pair(view_nodes(fx))
	pixel_proof(arena, view_layers(fx), pair, PixelArt.Kind.FLAME, "dragon-burn-%s" % tag, 12)
	# Engulfing body fire (user request: burning enemies engulfed over their COMPLETE
	# model) supersedes the compact-flame legibility limit of 50 %: burning
	# bodies are now meant to be covered by fire tongues. Still bounded (80 %),
	# and tests/visual/g_revision1_visual.gd proves each body's middle stays
	# partly visible.
	legibility(arena, body_points(arena), pair, 0.8, "dragon-burn-%s" % tag)
	var primary := Fixture.spawn(arena, TANK, Vector3(7.0, 0.0, -3.0), 500.0)
	for offset: Vector3 in [Vector3(9.0, 0.0, -3.0), Vector3(7.5, 0.0, -5.0), Vector3(6.0, 0.0, -4.6)]:
		Fixture.spawn(arena, TANK, offset, 500.0)
	await step(2)
	dragon.call("apply_burn", primary, float(dragon.get("primary_tick")), false, arena.ultimates.context)
	primary.call("take_attributed_hit", 9999999.0, DamageSource.PROJECTILE)
	await step(3)
	fx.call("refresh")
	check(int(dragon.call("burst_visual_count")) == 1 and int(fx.call("transient_count", PixelArt.Kind.EMBER)) >= 12
		and int(dragon.get("death_spread_applied")) == 3,
		"%s dragon-burst: ONE small burst, embers on the real 3 m death radius and detached links to the 3 ignited neighbours" % tag)
	await capture("dragon-burst-%s" % tag, size_value, "death burst with radius embers and ember links")
	pair = await hidden_pair(view_nodes(fx))
	pixel_proof(arena, view_layers(fx), pair, PixelArt.Kind.BURST, "dragon-burst-%s" % tag, 12)
	check_clock("dragon-%s" % tag)
	arena.ultimates.cancel_for_travel()


# ------------------------------------------------------------------ titan --

func _titan(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(Catalog.TITAN_SCYTHE, 6501)
	var fx: Node = arena.ultimates.pixel_fx
	var hero: Node3D = arena.player
	var stats: WeaponStats = hero.call("get_stats")
	for offset: Vector3 in [Vector3(stats.melee_reach * 2.2, 0.0, 1.0), Vector3(stats.melee_reach * 1.6, 0.0, -2.0)]:
		Fixture.spawn(arena, TANK, offset, 500.0)
	await step(2)
	check(await activate(arena), "%s: Titan Scythe activated by the real action" % tag)
	await step(2)
	var blade := fx.call("blade_node") as MeshInstance3D
	var head := (hero.get("weapon_mesh") as Node3D).get_node_or_null(^"Scythe/Head") as Node3D
	var shaft := (hero.get("weapon_mesh") as Node3D).get_node_or_null(^"Scythe") as Node3D
	var plain := head.get_node_or_null(^"Blade") as Node3D if head != null else null
	# Weapon looks: the shaft is drawn by the scythe look (Scythe stays a
	# visible node; its code-built meshes are hidden under the look).
	var drawn := hero.get("weapon_look_view") as Node3D
	check(blade != null and head != null and blade.get_parent() == head and blade.is_visible_in_tree() and shaft != null
		and shaft.is_visible_in_tree() and plain != null and not plain.visible and drawn != null and drawn.is_visible_in_tree(),
		"%s titan-held: the spectral crescent is attached to the REAL scythe head; the real shaft stays, the plain blade is hidden" % tag)
	if blade == null:
		return
	var camera: Camera3D = arena.camera
	var to_image := logical_to_image()
	var tip_a := to_image * camera.unproject_position(blade.global_transform * Vector3(-PixelArt.CRESCENT_PIVOT.x * PixelArt.PIXEL_SIZE, 0.0, 0.0))
	var tip_b := to_image * camera.unproject_position(blade.global_transform
		* Vector3((float(PixelArt.CRESCENT_SIZE.x) - PixelArt.CRESCENT_PIVOT.x) * PixelArt.PIXEL_SIZE, 0.0, 0.0))
	var body_a := to_image * camera.unproject_position(hero.global_position)
	var body_b := to_image * camera.unproject_position(hero.global_position + Vector3.UP * 1.8)
	print("info: titan-%s blade span %.1f px, player height %.1f px, crescent %.2f m" % [tag, tip_a.distance_to(tip_b), body_a.distance_to(body_b),
		PixelArt.crescent_extent()])
	check(tip_a.distance_to(tip_b) >= 1.6 * body_a.distance_to(body_b) and tip_a.distance_to(tip_b) >= 50.0,
		"%s titan-held: the blade is GIANT beside the player (%.0f px wide vs a %.0f px tall body)" % [tag, tip_a.distance_to(tip_b),
		body_a.distance_to(body_b)])
	await capture("titan-held-%s" % tag, size_value, "giant spectral crescent with the violet eye on the real shaft")
	var blade_nodes: Array[Node3D] = [blade]
	var pair := await hidden_pair(blade_nodes)
	pixel_proof(arena, [blade_layer(blade, PixelArt.Kind.CRESCENT, 0)], pair, PixelArt.Kind.CRESCENT, "titan-held-%s" % tag, 60)
	if rendering() and last_image != null and pair.size() == 2:
		# The EYE: the pupil and the ring texels show their violet tones.
		var eye := PixelArt.eye_centre()
		var eye_ok := 0
		for probe: Array in [[Vector2.ZERO, 6], [Vector2(3.6, 0.0), 2], [Vector2(-3.6, 0.0), 2], [Vector2(0.0, 3.6), 2]]:
			var texel := eye + (probe[0] as Vector2)
			var world := blade.global_transform * Vector3((texel.x - PixelArt.CRESCENT_PIVOT.x) * PixelArt.PIXEL_SIZE, 0.0,
				(texel.y - PixelArt.CRESCENT_PIVOT.y) * PixelArt.PIXEL_SIZE)
			var seen := image_px(last_image, to_image * camera.unproject_position(world))
			var want: Color = PixelArt.TITAN_COLORS[int(probe[1])]
			eye_ok += 1 if _close(seen, want) else 0
		check(eye_ok >= 3, "%s titan-held: the EYE motif reads on screen (%d of 4 pupil / ring probes show their violet tone)" % [tag, eye_ok])
	Fixture.fire(arena, Vector3.RIGHT)
	await step(4)
	fx.call("refresh")
	var arc_radius := 0.0
	var arc_shown := 0
	for record: Dictionary in fx.call("transients"):
		if int(record["kind"]) == PixelArt.Kind.ARC:
			var point: Vector3 = record["point"]
			arc_radius = maxf(arc_radius, Vector2(point.x - hero.global_position.x, point.z - hero.global_position.z).length())
			arc_shown += 1 if int(record["frame"]) >= 0 else 0
	var filled := 0
	for child in arena.effects.get_children():
		filled += 1 if child.get("titan_drawn") == true else 0
	check(absf(arc_radius - (stats.melee_reach * 2.5 - 0.15)) < 0.05 and arc_shown >= 3 and filled == 0
		and int(fx.call("echo_count")) >= 1 and int(fx.call("echo_count")) <= PixelFx.MAX_ECHOES,
		"%s titan-swing: an OPEN stepped cut arc on the real x2.5 reach (%.2f m, %d dashes revealed), %d stepped echoes, no filled sector"
		% [tag, arc_radius, arc_shown, int(fx.call("echo_count"))])
	await capture("titan-swing-%s" % tag, size_value, "mid swing: the blade, its echoes and the opening cut arc")
	pair = await hidden_pair(view_nodes(fx))
	pixel_proof(arena, view_layers(fx), pair, PixelArt.Kind.ARC, "titan-swing-%s" % tag, 12)
	check_clock("titan-%s" % tag)
	arena.ultimates.cancel_for_travel()


# ---------------------------------------------------------------- harvest --

func _harvest(size_value: Vector2i, tag: String) -> void:
	var arena: Node = await new_arena(Catalog.LAST_HARVEST, 6601)
	var fx: Node = arena.ultimates.pixel_fx
	var hero: Node3D = arena.player
	for offset: Vector3 in [Vector3(4.0, 0.0, 0.3), Vector3(6.5, 0.0, -0.4), Vector3(6.0, 0.0, 4.0), Vector3(2.0, 0.0, 5.0)]:
		Fixture.spawn(arena, TANK, offset, 500.0)
	await step(2)
	check(await activate(arena), "%s: Last Harvest activated by the real action" % tag)
	var harvest: RefCounted = arena.ultimates.effect
	await step(3)
	fx.call("refresh")
	var ribbons: Array = fx.call("ribbons")
	var paths: Array = harvest.call("dash_paths")
	check(bool(hero.call("is_ultimate_dashing")) and ribbons.size() == 1 and bool((ribbons[0] as Dictionary)["open"])
		and ((ribbons[0] as Dictionary)["finish"] as Vector3).distance_to((paths[0] as Dictionary)["to"]) < 0.01
		and int(fx.call("afterimage_count")) == 1 and int(fx.call("live_count", PixelArt.Kind.GUARD)) >= 6,
		"%s harvest-dash: mid dash, ONE open ribbon ends on the body's real position, one silhouette at the start, the tight guard rim" % tag)
	await capture("harvest-dash-%s" % tag, size_value, "first 64 m/s dash: a continuous tapering ribbon behind the Reaper")
	var pair := await hidden_pair(view_nodes(fx))
	pixel_proof(arena, view_layers(fx), pair, PixelArt.Kind.RIBBON, "harvest-dash-%s" % tag, 30)
	# Re-aim in the gaps: real turns.
	var aims: Array[Vector3] = [Vector3(-0.4, 0.0, 1.0), Vector3(0.6, 0.0, -0.8)]
	var turn := 0
	var guarded := true
	var budget := 80
	while int(harvest.get("dashes_started")) < 3 and budget > 0:
		budget -= 1
		if int(harvest.get("phase")) == 2 and turn <= int(harvest.get("dash_index")) and turn < aims.size():
			Fixture.pin_aim(gi, arena, aims[turn])
			turn += 1
		await step(1)
		guarded = guarded and bool(hero.call("is_ultimate_protected")) and int(fx.call("live_count", PixelArt.Kind.GUARD)) >= 6
	await step(4)
	fx.call("refresh")
	ribbons = fx.call("ribbons")
	paths = harvest.call("dash_paths")
	var real_ends := paths.size() == 3
	for ribbon: Dictionary in ribbons:
		var found := false
		for path: Dictionary in paths:
			found = found or ((ribbon["start"] as Vector3).distance_to(path["from"]) < 0.01 and (ribbon["finish"] as Vector3).distance_to(path["to"]) < 0.01)
		real_ends = real_ends and found
	var directions := {}
	for path: Dictionary in paths:
		var span: Vector3 = (path["to"] as Vector3) - (path["from"] as Vector3)
		directions[Vector2i(roundi(span.normalized().x * 2.0), roundi(span.normalized().z * 2.0))] = true
	check(real_ends and ribbons.size() >= 2 and ribbons.size() <= PixelFx.MAX_RIBBONS and directions.size() == 3 and guarded,
		"%s harvest-turns: three REAL sequential dashes in three directions; every live ribbon runs exactly from a dash's real start to its real end (%d live); the guard held through every gap"
		% [tag, ribbons.size()])
	var images: Array = fx.call("afterimages")
	var newest_brighter := images.size() >= 1 and images.size() <= PixelFx.MAX_AFTERIMAGES
	var newest_order := -1
	var newest_step := 99
	var oldest_step := -1
	for image: Dictionary in images:
		if int(image["order"]) > newest_order:
			newest_order = int(image["order"])
			newest_step = int(image["step"])
		oldest_step = maxi(oldest_step, int(image["step"]))
	check(newest_brighter and newest_step <= oldest_step, "%s harvest-turns: %d transient silhouettes, the newest the brightest step" % [tag, images.size()])
	await capture("harvest-turns-%s" % tag, size_value, "three real dashes with turns: fading ribbons, silhouettes, the guard rim")
	pair = await hidden_pair(view_nodes(fx))
	pixel_proof(arena, view_layers(fx), pair, PixelArt.Kind.RIBBON, "harvest-turns-%s" % tag, 30)
	legibility(arena, body_points(arena), pair, 0.5, "harvest-turns-%s" % tag)
	check_clock("harvest-%s" % tag)
	Fixture.pin_aim(gi, arena, Vector3.RIGHT)
	arena.ultimates.cancel_for_travel()


# --------------------------------------------------------------- sequence --

func _sequences(size_value: Vector2i) -> void:
	# Six 12 fps frames (5 measured physics steps apart) per effect from its
	# activation; the state asserted on every frame.
	for ultimate_id: StringName in Catalog.ids():
		var arena: Node = await new_arena(ultimate_id, 6700 + Catalog.ids().find(ultimate_id))
		var fx: Node = arena.ultimates.pixel_fx
		for offset: Vector3 in [Vector3(4.0, 0.0, 0.5), Vector3(6.0, 0.0, -2.0), Vector3(7.5, 0.0, 2.5), Vector3(5.0, 0.0, 4.0),
				Vector3(10.0, 0.0, -1.0)]:
			Fixture.spawn(arena, TANK, offset, 500.0)
		await step(2)
		var activated: bool = await activate(arena)
		var alive := 0
		var contents: Array = []
		for frame_index in range(SEQUENCE_FRAMES):
			if ultimate_id == Catalog.CROSSFIRE or ultimate_id == Catalog.DRAGON_BREATH or ultimate_id == Catalog.TITAN_SCYTHE:
				# A real trigger / swing every second frame (tracers live 0.25 s).
				if frame_index % 2 == 0:
					Fixture.fire(arena, Vector3.RIGHT)
			if ultimate_id == Catalog.SUN_LANCE and frame_index == 3:
				Fixture.pin_aim(gi, arena, Vector3(1.0, 0.0, 0.6))
			if ultimate_id == Catalog.LAST_HARVEST and frame_index == 2:
				Fixture.pin_aim(gi, arena, Vector3(-0.3, 0.0, 1.0))
			await step(SEQUENCE_STEPS)
			fx.call("refresh")
			alive += 1 if bool(fx.call("has_content")) and controller_busy(arena) else 0
			contents.append(int(fx.get("drawn_instances")))
			await capture("seq-%s-%03d" % [String(ultimate_id), frame_index], size_value, "", {"sequence_fps": 12, "frame": frame_index})
		print("info: sequence %s drawn per frame %s" % [ultimate_id, str(contents)])
		check(activated and alive == SEQUENCE_FRAMES, "seq-%s: %d measured 12 fps frames, the effect really drawn in each (%s instances)"
			% [ultimate_id, SEQUENCE_FRAMES, str(contents)])
		check_clock("seq-%s" % ultimate_id)
		Fixture.pin_aim(gi, arena, Vector3.RIGHT)
		arena.ultimates.cancel_for_travel()


# ------------------------------------------------------------- far origin --

func _far_origin(size_value: Vector2i) -> void:
	for file_name: String in FAR_TARGETS:
		var arena: Node = await new_arena(Catalog.GRAVITY_CORE, 6801)
		var fx: Node = arena.ultimates.pixel_fx
		var hero: Node3D = arena.player
		hero.global_position = FAR_TARGETS[file_name]
		hero.set("velocity", Vector3.ZERO)
		await step(6)
		Fixture.spawn(arena, WALKER, Vector3(5.0, 0.0, 2.5), 500.0)
		await step(2)
		var activated: bool = await activate(arena)
		await step(20)
		fx.call("refresh")
		var view := fx.call("view_node") as MultiMeshInstance3D
		var box: AABB = view.custom_aabb
		var inside := view.multimesh.visible_instance_count > 20
		var local_small := true
		if rendering():
			for index in range(view.multimesh.visible_instance_count):
				var placed := view.multimesh.get_instance_transform(index)
				local_small = local_small and placed.origin.length() < 60.0
				for corner: Vector3 in [Vector3(-0.5, -0.5, 0.0), Vector3(0.5, -0.5, 0.0), Vector3(0.5, 0.5, 0.0), Vector3(-0.5, 0.5, 0.0)]:
					inside = inside and box.grow(0.001).has_point(placed * corner)
		print("info: %s view at %s box %s instances %d" % [file_name, str(view.global_position), str(box), view.multimesh.visible_instance_count])
		check(activated and view.global_position.distance_to(hero.global_position) < 1.0 and box.size.length() < 60.0 and inside and local_small,
			"%s: beyond 2048 m the view sits on the player; every READ-BACK quad corner lies inside its LOCAL custom_aabb (%.1f m box)"
			% [file_name, box.size.length()])
		await capture(file_name, size_value, "the Gravity Core far from the world origin")
		var pair := await hidden_pair(view_nodes(fx))
		pixel_proof(arena, view_layers(fx), pair, PixelArt.Kind.CORE, file_name, 30)
		check_clock(file_name)
		arena.ultimates.cancel_for_travel()


# ------------------------------------------------------------------- load --

func _percentile(sorted: Array, fraction: float) -> float:
	if sorted.is_empty():
		return 0.0
	return float(sorted[clampi(floori(fraction * float(sorted.size() - 1)), 0, sorted.size() - 1)])


func _load_case() -> void:
	# SIX SEQUENTIAL runs (one equipped Ultimate each) against 240 real enemies.
	# Unpaused real time; frame times are INFORMATION ONLY (machine dependent).
	for ultimate_id: StringName in Catalog.ids():
		var arena: Node = await new_arena(ultimate_id, 6900 + Catalog.ids().find(ultimate_id))
		var fx: Node = arena.ultimates.pixel_fx
		var hero: Node3D = arena.player
		var spawned := 0
		var slot := 0
		for gx in range(-9, 10):
			for gz in range(-9, 10):
				if spawned >= CROWD:
					break
				var offset := Vector3(float(gx) * 1.2, 0.0, float(gz) * 1.2)
				if offset.length() < 1.3:
					continue
				slot += 1
				if Fixture.spawn(arena, TANK if slot % 5 == 0 else WALKER, offset, 100000.0) != null:
					spawned += 1
		paused = false
		subject = null
		await physics_frame
		await physics_frame
		Fixture.fill_charge(arena)
		var activated: bool = (arena.ultimates as Node).request_activation()
		var frame_times: Array = []
		var draw_calls := 0
		var fire_timer := 0.0
		var last := Time.get_ticks_usec()
		var started := last
		while float(Time.get_ticks_usec() - started) / 1000000.0 < LOAD_SECONDS:
			if ultimate_id in [Catalog.CROSSFIRE, Catalog.DRAGON_BREATH, Catalog.TITAN_SCYTHE] and controller_busy(arena):
				fire_timer -= 1.0 / 60.0
				if fire_timer <= 0.0:
					Fixture.fire(arena, Vector3.RIGHT)
					fire_timer = float(hero.call("get_attack_interval"))
			await process_frame
			var now := Time.get_ticks_usec()
			frame_times.append(float(now - last) / 1000.0)
			last = now
			draw_calls = maxi(draw_calls, int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)))
		frame_times.sort()
		var snapshot: Dictionary = fx.call("snapshot")
		print("info: load %s frames=%d ms p50=%.2f p95=%.2f p99=%.2f max=%.2f draw_calls_peak=%d fx=%s effect=%s" % [ultimate_id,
			frame_times.size(), _percentile(frame_times, 0.5), _percentile(frame_times, 0.95), _percentile(frame_times, 0.99),
			_percentile(frame_times, 1.0), draw_calls, str(snapshot), str((arena.ultimates.effect as RefCounted).call("snapshot"))])
		manifest.append({"file": "load-%s" % ultimate_id, "kind": "load-information-only", "frames": frame_times.size(),
			"frame_ms_p50": _percentile(frame_times, 0.5), "frame_ms_p95": _percentile(frame_times, 0.95),
			"frame_ms_p99": _percentile(frame_times, 0.99), "draw_calls_peak": draw_calls, "fx": snapshot})
		check(spawned == CROWD and activated and int(arena.director.max_enemies) == CROWD,
			"load-%s: 240 real enemies under the unchanged director cap, the Ultimate really activated" % ultimate_id)
		check(int(snapshot["peak_live"]) <= PixelFx.MAX_LIVE and int(snapshot["peak_transient"]) <= PixelFx.MAX_TRANSIENT
			and int(snapshot["peak_ribbons"]) <= PixelFx.MAX_RIBBONS and int(snapshot["drawn"]) <= PixelFx.MAX_INSTANCES
			and int(snapshot["peak_live"]) + int(snapshot["peak_transient"]) + int(snapshot["ribbons_started"]) + (1 if bool(snapshot["blade"]) else 0) > 0,
			"load-%s: the presentation really ran and stayed inside its fixed caps (live %d / %d, transient %d / %d)" % [ultimate_id,
			int(snapshot["peak_live"]), PixelFx.MAX_LIVE, int(snapshot["peak_transient"]), PixelFx.MAX_TRANSIENT])
		paused = true
		await capture("load-%s" % String(ultimate_id), Vector2i(1280, 720), "240 actors (information only)")
		paused = false
		arena.ultimates.cancel_for_travel()


func _write_manifest() -> void:
	if out_folder.is_empty():
		return
	var handle := FileAccess.open(out_file("manifest.json"), FileAccess.WRITE)
	if handle == null:
		return
	handle.store_string(JSON.stringify({"generator": "tests/visual/ultimate_pixel_visual.gd",
		"renderer": RenderingServer.get_current_rendering_method(), "clock_audit": clock_audit, "clock_failures": clock_failures,
		"staging": [
			"One Ultimate legally equipped per arena (real unlock evidence on the lease profile, the Arena's own resolve gate).",
			"Immune player, spawning off, enemies spawned through the SpawnDirector and standing still, pad aim pinned.",
			"The charge is filled through its model; the activation is the real input action pressed inside a measured step.",
			"Triggers and swings call the Player's own attack code at paused instants.",
			"Far origin: debug placement of the player. Load: frame times, draw calls and occupancy are information only."],
		"files": manifest}, "  "))
	handle.close()
	print("MANIFEST ", out_file("manifest.json"))
