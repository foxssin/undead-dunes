extends SceneTree

const PickupRegion := preload("res://tests/support/pickup_region.gd")

# ---------------------------------------------------------------------------
# HEALTH DAMAGE VISUAL: player health, HP damage, infection, healing
# and the physical bandage kit in a REAL composed arena with a REAL renderer
# (the production HUD, CombatController judge, hazard field, kill pipeline and
# MedkitDropController). Run it on Forward+ AND Compatibility
# (one --out folder each).
#
#   mapping   per window size (1280x720, 640x480, 1920x1080):
#             the window settled; the ONE
#             viewport -> capture-image mapping (viewport_to_image) is
#             calibrated by known-inside and known-outside camera probes and
#             maps the visible rect exactly onto the capture size. On Windows
#             a small 640x480 window may have a 1280x960 visible rect (content
#             scale): every projected point and every HUD rect below goes
#             through this mapping, never raw viewport units.
#   medkit    a kit made by a GENUINE eligible kill (the run's own medkit
#             stream positioned at its next hit with a probe copy): ONE kit
#             MultiMesh + ONE shadow batch (no node per kit), nearest-filtered
#             alpha-scissor unshaded procedural art, no shadow casting, on
#             screen with at least one capture pixel per art pixel, an A/B
#             proof (only the medkit root hidden) whose changed pixels contain
#             the red cross; at full health a real step leaves the kit lying
#   states    REAL hits through the production judge: a non-infecting slam
#             pulse (30 HP, red damage flash, no infection line), the Bloated
#             death poison (15 HP + infection, green infection flash, the
#             countdown line), then a REAL medkit pickup (+25 HP, warm heal
#             flash, the infection and Cures untouched); one still each
#   hud       the composed HUD at 80 / 100 while infected in EN / DE / PL and
#             the pseudo locale: the exact health line, the panel inside the
#             capture, health above the Cure line, the red bar fill really
#             drawn up to the ratio (capture pixels), and the low-health bar
#             colour after a real accepted hit
#
# Per window size (real renderer): mapping 4, medkit 13, states 19, hud 23
# checks, all unconditional (a failed staging fails its checks, it never
# skips them) = 59 per size; minima = 3 sizes: mapping 12, medkit 39,
# states 57, hud 69; plus 1 teardown check = 178 checks. A headless run has
# no capture checks and FAILS as UNSUPPORTED.
# Captures per run: 8 per size = 24 (1 medkit, 3 states, 4 locales), each
# validated as exactly the expected window size (a window that cannot settle
# at 1920x1080 fails its window and capture-size checks, never skips them).
# Staging (also in manifest.json): untainted Endless arena, spawning off,
# player combat off, the tree paused per still (hits and the pickup are
# driven explicitly through the production paths), fixture immunity cleared
# right before each real hit.
#
# Run (real renderer required; headless prints UNSUPPORTED and FAILS):
#   <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 \
#       --script res://tests/visual/health_damage_visual.gd -- --out=<absolute folder>
#   (Compatibility: add --rendering-method gl_compatibility; use another folder)
# Prints "SECTION", "CAPTURE", "info:" and
# "HEALTH DAMAGE VISUAL captures=N checks=N failures=M sections=K/4".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const MedkitArt := preload("res://scripts/medkits/medkit_art.gd")
const MedkitController := preload("res://scripts/medkits/medkit_drop_controller.gd")
# run_hud.gd names the GameLocale autoload, so it is NEVER preloaded here (a
# preload compiles it before the singletons exist). Its real colour constants
# are read at runtime from the composed HUD's own script (hud_color below).
const RUN_HUD_SCRIPT := "res://scripts/ui/hud/run_hud.gd"
# Outside 0..1: never near_rgb-equal to a real colour, so a missing constant FAILS.
const MISSING_COLOR := Color(-1.0, -1.0, -1.0, -1.0)
const OUTPUT := "health_damage_visual"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const WALKER := "res://data/enemies/walker.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const PULSE := "res://data/hazards/boss_pulse.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SIZES := [Vector2i(1280, 720), Vector2i(640, 480), Vector2i(1920, 1080)]
const STEP := 1.0 / 60.0
const SEED := 7373
# Three window sizes (see the header for the per-size counts: 4/13/19/23).
const SECTION_MINIMUMS := {"mapping": 12, "medkit": 39, "states": 57, "hud": 69}
const EXPECTED_CAPTURES := 24
# The kit's death point from the player: outside the 1.75 m pickup radius.
const KIT_OFFSET := Vector3(2.6, 0.0, 1.2)
const HEALTH_LINES := {"en": "Health: 80 / 100", "de": "Leben: 80 / 100", "pl": "Zdrowie: 80 / 100"}

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
var manifest: Array[Dictionary] = []
var results: Array[StringName] = []
var pseudo_ready := false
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


func rendering() -> bool:
	return DisplayServer.get_name() != "headless"


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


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


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var saved_map: StringName = session.selected_map_id
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	gl.set_locale_now("en")
	pseudo_ready = bool(gl.enable_pseudo_locale())
	var renderer := RenderingServer.get_current_rendering_method()
	print("info: renderer=%s adapter=%s display=%s pseudo=%s" % [renderer, RenderingServer.get_video_adapter_name(),
		DisplayServer.get_name(), str(pseudo_ready)])
	if not rendering():
		print("HEALTH DAMAGE VISUAL UNSUPPORTED MODE headless: no stills (real renderer required)")
	for size_value: Vector2i in SIZES:
		await _scenario(size_value, renderer)
	paused = false
	var neutral := Node.new()
	neutral.name = "VisualTeardown"
	change_scene_to_node(neutral)
	await frames(6)
	gl.disable_pseudo_locale()
	gl.set_locale_now("en")
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_map_id = saved_map
	session.selected_ultimates = saved_ultimates
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var file := FileAccess.open(Paths.output_file(OUTPUT, "manifest.json"), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({"suite": OUTPUT, "renderer": renderer,
			"staging": "untainted Endless arena, spawning off, player combat off, tree paused per still; real hits "
				+ "through CombatController.judge_contact on real hazard fields; the kit made by a genuine eligible kill "
				+ "with the run's medkit stream positioned by a probe copy; the pickup through Arena.advance_frame",
			"captures": manifest}, "\t"))
		file.close()
	if not rendering():
		failures += 1
		print("FAIL: UNSUPPORTED headless run (no stills); rerun with a real renderer")
	if rendering() and captures < EXPECTED_CAPTURES:
		failures += 1
		print("FAIL: CAPTURES INCOMPLETE (%d < %d)" % [captures, EXPECTED_CAPTURES])
	var complete := 0
	for section_name: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(section_name, 0))
		print("SECTION %s checks=%d" % [section_name, count])
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section_name, count, int(SECTION_MINIMUMS[section_name])])
		else:
			complete += 1
	print("HEALTH DAMAGE VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		complete, SECTION_MINIMUMS.size()])
	quit.call_deferred(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- staging --

func new_arena() -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var scene: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	scene.set("travel_fade_seconds", 0.0)
	for property in ["loot_seed", "spawn_seed", "area_seed", "boss_seed"]:
		scene.set(property, SEED)
	change_scene_to_node(scene)
	await frames(6)
	scene.director.spawning_enabled = false
	scene.run_state.immunity_remaining = 1.0e6
	scene.combat.clear_transient_actors(null)
	scene.player.set("combat_enabled", false)
	root.gui_release_focus()
	results.clear()
	scene.combat.hit_accepted.connect(_on_hit)
	return scene


func _on_hit(result: StringName, _source: Node3D) -> void:
	results.append(result)


func position_stream(rng: RandomNumberGenerator, percent: float, hit: bool, luck: float = 0.0) -> bool:
	# Deterministic: move a run stream to its next hit / miss of `percent` in
	# 100 (a probe copy finds the state; ONE draw per roll as in production).
	# CHANGED CONTRACT (character base stats): the roll is LuckRoll.roll with the run's
	# bound Luck (the Gunslinger's +10 %: ONE randf); luck 0 = legacy draw.
	# CHANGED CONTRACT (medkit balance): the medkit's fractional 0.5 % goes
	# through LuckRoll.roll_fraction (one randf, never truncated); a whole
	# percent such as the Coin's 5 delegates to the unchanged LuckRoll.roll.
	# A 0.55 % hit is rare, so the bounded search is longer.
	var LuckRoll := load("res://scripts/characters/luck_roll.gd")
	var probe := RandomNumberGenerator.new()
	probe.seed = rng.seed
	probe.state = rng.state
	for attempt in range(40000):
		var at: int = probe.state
		if bool(LuckRoll.roll_fraction(probe, percent, luck)) == hit:
			rng.state = at
			return true
	return false


func stage_hazard(arena: Node, definition: HazardDefinition, point: Vector3) -> Node3D:
	# A REAL hazard through the field's own request / flush / clock, ACTIVE.
	var field: Node = arena.hazards
	field.call("request_hazard", definition, point, 0)
	field.call("flush_now")
	var clean := definition.sanitized()
	field.call("advance", maxf(clean.warning_seconds, 0.65) + 0.02)
	return field.call("find_touching", point) as Node3D


func real_hit(arena: Node, definition: HazardDefinition) -> StringName:
	# ONE hit through the production judge on a real active field under the
	# player; the fixture immunity is cleared right before. Returns the
	# hit_accepted result (&"" when refused).
	var state: RunState = arena.run_state
	arena.hazards.call("clear_all")
	state.immunity_remaining = 0.0
	results.clear()
	var field := stage_hazard(arena, definition, arena.player.global_position)
	if field == null:
		return &""
	var accepted := bool(arena.combat.judge_contact(field))
	arena.hazards.call("clear_all")
	arena.refresh_hud()
	return results[0] if accepted and not results.is_empty() else &""


func clear_corpses(arena: Node) -> void:
	# A dying Walker would cover its own kit: removed the way distance cleanup
	# does (a removal, never a second death or reward).
	for enemy in arena.enemies.get_children():
		arena.enemies.remove_child(enemy)
		enemy.queue_free()


func grab(expected: Vector2i) -> Image:
	if not rendering():
		return null
	if window_size() != expected or root.size != expected:
		await set_window(expected)
	await frames(2)
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func capture(file_name: String, expected: Vector2i, note: Dictionary = {}) -> Image:
	# Two checks per capture with a real renderer (size, PNG written).
	print("CAPTURE ", file_name)
	var entry := {"file": file_name + ".png", "size": "%dx%d" % [expected.x, expected.y],
		"renderer": RenderingServer.get_current_rendering_method(), "window": str(window_size()),
		"root_size": str(root.size), "visible_rect": str(root.get_visible_rect()), "image_scale": str(image_scale(expected))}
	for key: Variant in note:
		entry[key] = note[key]
	manifest.append(entry)
	var image := await grab(expected)
	if not rendering():
		return null
	check(image != null and image.get_size() == expected, "%s: the capture is really %dx%d" % [file_name, expected.x, expected.y])
	var written := image != null and image.get_size() == expected \
		and image.save_png(Paths.output_file(OUTPUT, file_name + ".png")) == OK
	check(written, "%s: PNG written" % file_name)
	if written:
		captures += 1
	return image


# ---------------------------------------------------------------- mapping --

func image_scale(expected: Vector2i) -> Vector2:
	# Capture-image pixels per viewport unit. Camera3D.unproject_position() and
	# Control.get_global_rect() answer in the root viewport's coordinate space
	# (root.get_visible_rect()), which is NOT the window / capture size when
	# the content scale differs (e.g. a 640x480 window with a 1280x960 visible
	# rect -> 0.5). Zero when degenerate (every mapped point then fails).
	var visible := root.get_visible_rect()
	if visible.size.x <= 0.0 or visible.size.y <= 0.0:
		return Vector2.ZERO
	return Vector2(expected) / visible.size


func viewport_to_image(point: Vector2, expected: Vector2i) -> Vector2:
	# The ONE viewport -> capture-image mapping of this suite (world points,
	# HUD rects, A/B boxes and pixel samples). No clamping.
	var scale := image_scale(expected)
	if scale == Vector2.ZERO:
		return Vector2(-1.0, -1.0)
	return (point - root.get_visible_rect().position) * scale


func control_image_rect(control: Control, expected: Vector2i) -> Rect2:
	var rect := control.get_global_rect()
	var start := viewport_to_image(rect.position, expected)
	return Rect2(start, viewport_to_image(rect.end, expected) - start)


func _test_mapping(arena: Node, size_value: Vector2i, tag: String) -> void:
	# 3 checks (plus the window check in _scenario): calibration in and out,
	# and the visible rect mapping exactly onto the capture size.
	var image_rect := Rect2(Vector2.ZERO, Vector2(size_value))
	var visible := root.get_visible_rect()
	var camera := root.get_camera_3d()
	var inside := false
	var outside := false
	if camera != null and visible.size.x > 0.0 and visible.size.y > 0.0:
		var depth := maxf(1.0, camera.global_position.distance_to(arena.player.global_position))
		inside = true
		for viewport_point: Vector2 in [visible.get_center(), visible.position + visible.size * 0.9]:
			var world := camera.project_position(viewport_point, depth)
			var mapped := viewport_to_image(camera.unproject_position(world), size_value)
			inside = inside and not camera.is_position_behind(world) and image_rect.has_point(mapped)
		var centre := camera.project_position(visible.get_center(), depth)
		inside = inside and viewport_to_image(camera.unproject_position(centre), size_value).distance_to(
			Vector2(size_value) * 0.5) <= 1.0
		outside = true
		for viewport_point: Vector2 in [visible.position - visible.size * 0.1,
				Vector2(visible.end.x + visible.size.x * 0.1, visible.get_center().y), visible.end + visible.size * 0.1]:
			var world := camera.project_position(viewport_point, depth)
			var mapped := viewport_to_image(camera.unproject_position(world), size_value)
			outside = outside and not camera.is_position_behind(world) and not image_rect.has_point(mapped)
	check(inside, "%s: calibration: known inside points map inside the %dx%d image (visible %s)"
		% [tag, size_value.x, size_value.y, str(visible)])
	check(outside, "%s: calibration: points beyond the visible rect stay OUTSIDE the image" % tag)
	check(viewport_to_image(visible.end, size_value).distance_to(Vector2(size_value)) <= 0.01
		and viewport_to_image(visible.position, size_value).length() <= 0.01,
		"%s: the visible rect %s maps exactly onto the %dx%d capture (scale %s)" % [tag, str(visible), size_value.x,
			size_value.y, str(image_scale(size_value))])


# ----------------------------------------------------------------- medkit --

func kit_center(record: Dictionary) -> Vector3:
	return (record.pos as Vector3) + Vector3(0.0, MedkitController.HOVER_HEIGHT + MedkitArt.world_size().y * 0.5, 0.0)


func kit_box(record: Dictionary, expected: Vector2i) -> Rect2i:
	# The projected billboard of one kit in CAPTURE-IMAGE pixels (+ the bob).
	var camera := root.get_camera_3d()
	if camera == null:
		return Rect2i()
	var size := MedkitArt.world_size()
	var center := kit_center(record)
	var box := Rect2()
	var first := true
	for corner in [Vector3(size.x, size.y, 0.0), Vector3(-size.x, -size.y, 0.0), Vector3(size.x, -size.y, 0.0),
			Vector3(-size.x, size.y, 0.0)]:
		var point: Vector3 = center + camera.global_transform.basis * (corner as Vector3) * 0.5
		if camera.is_position_behind(point):
			continue
		var screen := viewport_to_image(camera.unproject_position(point), expected)
		box = Rect2(screen, Vector2.ZERO) if first else box.expand(screen)
		first = false
	return Rect2i(box.grow(3.0)).intersection(Rect2i(Vector2i.ZERO, expected))


func kit_pixels_per_art_pixel(record: Dictionary, expected: Vector2i) -> float:
	var camera := root.get_camera_3d()
	if camera == null:
		return 0.0
	var up := camera.global_transform.basis.y.normalized()
	var center := kit_center(record)
	var half := MedkitArt.world_size().y * 0.5
	var top := viewport_to_image(camera.unproject_position(center + up * half), expected)
	var bottom := viewport_to_image(camera.unproject_position(center - up * half), expected)
	return top.distance_to(bottom) / float(MedkitArt.pixel_dimensions().y)


func red_changed(a: Image, b: Image, box: Rect2i) -> Vector2i:
	# x = changed pixels in `box`, y = changed pixels whose SHOWN colour is the
	# red cross (red clearly above green and blue).
	var result := Vector2i.ZERO
	if a == null or b == null or a.get_size() != b.get_size() or box.size.x <= 0 or box.size.y <= 0:
		return result
	for y in range(box.position.y, box.end.y):
		for x in range(box.position.x, box.end.x):
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			if absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b) > 0.06:
				result.x += 1
				if ca.r > 0.45 and ca.r > ca.g * 2.0 and ca.r > ca.b * 2.0:
					result.y += 1
	return result


func _test_medkit(arena: Node, size_value: Vector2i, tag: String) -> void:
	# 13 checks per size (11 + 2 capture). Leaves the player standing on the
	# kit at full health (the states section heals from it).
	var medkits: Node = arena.medkits
	var image_rect := Rect2(Vector2.ZERO, Vector2(size_value))
	# Keep a Coin from landing on the kit (cosmetic only; the A/B proof hides
	# ONLY the medkit root, so a Coin could not fake it anyway).
	var coin_miss := position_stream(arena.coins.rng, 5, false, float(arena.coins.luck_bonus))
	print("info: %s coin stream positioned at a miss: %s" % [tag, str(coin_miss)])
	var positioned := position_stream(medkits.rng, float(medkits.drop_percent), true, float(medkits.luck_bonus))
	var rolls_before := int(medkits.rolls)
	var victim: Node3D = arena.director.spawn_definition(load(WALKER), {"xp_reward": 0},
		arena.player.global_position + KIT_OFFSET)
	var spawned := victim != null
	if spawned:
		victim.set_physics_process(false)
		victim.take_attributed_hit(1.0e6, DamageSource.PROJECTILE)
	clear_corpses(arena)
	await frames(3)
	check(positioned and spawned and int(medkits.rolls) == rolls_before + 1 and int(medkits.drops_made) == 1
		and int(medkits.live_count()) == 1, "%s: a genuine eligible kill rolled once and left ONE kit" % tag)
	var ids: Array = medkits.model.area_ids(medkits.area)
	var record: Dictionary = medkits.model.get_record(int(ids[0])) if not ids.is_empty() else {}
	var kit_node: MultiMeshInstance3D = medkits.get_kit_node()
	var shadow_node: MultiMeshInstance3D = medkits.get_shadow_node()
	check(kit_node != null and shadow_node != null and int(medkits.visible_count()) == 1 and int(medkits.shadow_count()) == 1
		and kit_node.multimesh.visible_instance_count == 1 and shadow_node.multimesh.visible_instance_count == 1,
		"%s: one kit instance and one pixel shadow blot are drawn" % tag)
	var visual_root: Node3D = medkits.get_visual_root()
	check(visual_root != null and visual_root.get_child_count() == 2 and kit_node.get_child_count() == 0,
		"%s: exactly two batches, no node / Area3D / body / label / light per kit" % tag)
	var material: StandardMaterial3D = null
	if kit_node != null and kit_node.multimesh.mesh is QuadMesh:
		material = (kit_node.multimesh.mesh as QuadMesh).material as StandardMaterial3D
	check(material != null and material.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST
		and material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		and material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and PickupRegion.matches(material, MedkitArt.texture())
		and kit_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		and shadow_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"%s: nearest-filtered, alpha-scissor, unshaded procedural art; no real-time shadow casting" % tag)
	var camera := root.get_camera_3d()
	var ground := Vector2(-1.0, -1.0)
	var on_screen := false
	var density := 0.0
	if camera != null and not record.is_empty():
		ground = viewport_to_image(camera.unproject_position(kit_center(record)), size_value)
		on_screen = not camera.is_position_behind(kit_center(record)) and image_rect.has_point(ground)
		density = kit_pixels_per_art_pixel(record, size_value)
	check(on_screen, "%s: the kit is on screen (image point %s)" % [tag, str(ground)])
	check(density >= 1.0, "%s: at least one capture pixel per art pixel (%.2f)" % [tag, density])
	check(MedkitArt.red_pixels() >= 7 and MedkitArt.opaque_pixels() > 60 and MedkitArt.is_well_formed(),
		"%s: the art carries the red cross on a readable case" % tag)
	var shown := await capture("medkit-%s" % tag, size_value, {"kit_image_point": str(ground),
		"capture_pixels_per_art_pixel": density, "kit_box": str(kit_box(record, size_value) if not record.is_empty() else Rect2i())})
	var box := kit_box(record, size_value) if not record.is_empty() else Rect2i()
	var hidden: Image = null
	if visual_root != null:
		visual_root.visible = false
		hidden = await grab(size_value)
		visual_root.visible = true
		await frames(2)
	var diff := red_changed(shown, hidden, box)
	check(diff.x >= 12, "%s: A/B: hiding ONLY the kit root changes pixels in its box (%d)" % [tag, diff.x])
	check(diff.y >= 2, "%s: A/B: the changed pixels contain the red cross (%d)" % [tag, diff.y])
	# Full health: a REAL arena step with the player standing on the kit keeps it.
	var skips := int(medkits.full_health_skips)
	if not record.is_empty():
		arena.player.global_position = record.pos
	arena.advance_frame(STEP)
	check(int(medkits.live_count()) == 1 and near(arena.run_state.hp, 100.0) and int(medkits.full_health_skips) > skips,
		"%s: at full health a real step leaves the kit lying" % tag)
	check(int(medkits.kits_used) == 0 and near(float(medkits.hp_restored), 0.0), "%s: nothing consumed at full health" % tag)


func near(a: float, b: float, tolerance: float = 0.001) -> bool:
	return absf(a - b) <= tolerance


func near_rgb(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) <= 0.01 and absf(a.g - b.g) <= 0.01 and absf(a.b - b.b) <= 0.01


# The production colour constant, read at runtime (after autoload registration)
# from the composed HUD's run_hud.gd. Missing/wrong script -> MISSING_COLOR.
func hud_color(hud: Control, constant: StringName) -> Color:
	var hud_script := hud.get_script() as Script
	if hud_script == null or hud_script.resource_path != RUN_HUD_SCRIPT:
		print("info: HUD script is not %s; %s unavailable" % [RUN_HUD_SCRIPT, constant])
		return MISSING_COLOR
	var constants: Dictionary = hud_script.get_script_constant_map()
	var value: Variant = constants.get(constant, constants.get(String(constant)))
	if not value is Color:
		print("info: %s has no Color constant %s" % [RUN_HUD_SCRIPT, constant])
		return MISSING_COLOR
	return value as Color


# ----------------------------------------------------------------- states --

func _test_states(arena: Node, size_value: Vector2i, tag: String) -> void:
	# 19 checks per size (13 + 3 captures x 2).
	var state: RunState = arena.run_state
	var hud: Control = arena.hud
	var medkits: Node = arena.medkits
	state.cures = 0
	# 1. HP damage WITHOUT infection: the Plague Slam's pulse (30 HP).
	var damaged := real_hit(arena, load(PULSE) as HazardDefinition)
	check(damaged == RunState.HIT_DAMAGED and near(state.hp, 70.0), "%s: a real pulse hit costs 30 HP (HIT_DAMAGED)" % tag)
	check(not state.is_infected() and not String(hud.infection_label.text).begins_with("INFECTED"),
		"%s: no infection and no countdown line after a damage-only hit" % tag)
	check(near_rgb(hud.hit_flash.color, hud_color(hud, &"DAMAGE_FLASH_COLOR")) and hud.hit_flash.color.a > 0.0,
		"%s: the RED damage flash (not the green infection flash)" % tag)
	check(String(hud.get_health_text()) == "Health: 70 / 100" and near(hud.health_progress.value, 0.7),
		"%s: the HUD shows the RunState: 70 / 100, bar 0.70" % tag)
	await capture("state-damage-%s" % tag, size_value, {"hp": state.hp, "result": String(damaged)})
	# 2. HP damage AND infection: the Bloated's death poison (15 HP + infects).
	var infected := real_hit(arena, (load(BLOATED) as EnemyDefinition).death_hazard)
	check(infected == RunState.HIT_INFECTED and near(state.hp, 55.0) and state.is_infected(),
		"%s: a real poison hit costs 15 HP AND starts the infection" % tag)
	check(hud.infection_label.visible and String(hud.infection_label.text).begins_with("INFECTED")
		and hud.infection_progress.visible, "%s: the separate infection countdown line and bar are shown" % tag)
	check(near_rgb(hud.hit_flash.color, hud_color(hud, &"HIT_FLASH_COLOR")), "%s: the GREEN infection flash" % tag)
	check(String(hud.get_health_text()) == "Health: 55 / 100" and hud.health_label.visible,
		"%s: the health line stays next to the countdown: 55 / 100" % tag)
	await capture("state-infected-%s" % tag, size_value, {"hp": state.hp, "result": String(infected),
		"infection_remaining": state.infection_remaining})
	# 3. A REAL medkit pickup (the player stands on the kit; one arena step).
	state.immunity_remaining = 1.0e6
	var remaining_before := state.infection_remaining
	var episode := state.infection_episode
	arena.advance_frame(STEP)
	arena.refresh_hud()
	check(near(state.hp, 80.0) and int(medkits.kits_used) == 1 and near(float(medkits.hp_restored), 25.0),
		"%s: the kit heals exactly +25 HP (55 -> 80)" % tag)
	check(int(medkits.live_count()) == 0 and int(medkits.visible_count()) == 0, "%s: the used kit leaves the batch" % tag)
	check(near_rgb(hud.hit_flash.color, hud_color(hud, &"HEAL_FLASH_COLOR")), "%s: the WARM heal flash (no Cure flash)" % tag)
	check(String(hud.get_health_text()) == "Health: 80 / 100", "%s: the HUD shows 80 / 100" % tag)
	check(state.is_infected() and state.infection_episode == episode and state.cures == 0
		and state.infection_remaining <= remaining_before and state.infection_remaining > remaining_before - 0.1,
		"%s: the kit cured nothing: the infection, its episode and the Cures are unchanged" % tag)
	await capture("state-healed-%s" % tag, size_value, {"hp": state.hp, "kits_used": int(medkits.kits_used)})


# -------------------------------------------------------------------- hud --

func bar_pixel_is_fill(image: Image, point: Vector2) -> bool:
	if image == null:
		return false
	var x := clampi(int(point.x), 0, image.get_width() - 1)
	var y := clampi(int(point.y), 0, image.get_height() - 1)
	var c := image.get_pixel(x, y)
	return c.r > 0.35 and c.r > c.g * 1.6 and c.r > c.b * 1.6


func _test_hud(arena: Node, size_value: Vector2i, tag: String) -> void:
	# 23 checks per size: 4 locales x (3 + 2 capture) + 3.
	var state: RunState = arena.run_state
	var hud: Control = arena.hud
	var image_rect := Rect2(Vector2.ZERO, Vector2(size_value))
	await wait_until(func() -> bool: return hud.hit_flash.color.a <= 0.001, 1500)
	var panel := hud.get_node("MarginContainer/PanelContainer") as Control
	var locales: Array[String] = ["en", "de", "pl", "en_XA"]
	var english_image: Image = null
	for locale in locales:
		# The pseudo locale is never skipped: unavailable means a FAILED check.
		var locale_ready := locale != "en_XA" or pseudo_ready
		if locale_ready:
			gl.set_locale_now(locale)
		arena.refresh_hud()
		await frames(3)
		var text := String(hud.get_health_text())
		if locale == "en_XA":
			check(locale_ready and text != "" and text != HEALTH_LINES["en"] and text.contains("80") and text.contains("100"),
				"%s/%s: the pseudo locale renders its own health line (%s)" % [tag, locale, text])
		else:
			check(text == HEALTH_LINES[locale], "%s/%s: the health line is \"%s\" (%s)" % [tag, locale, HEALTH_LINES[locale], text])
		var panel_rect := control_image_rect(panel, size_value)
		var health_rect := control_image_rect(hud.health_label, size_value)
		check(panel_rect.size.x > 0.0 and image_rect.encloses(panel_rect.grow(-0.5)) and panel_rect.encloses(health_rect),
			"%s/%s: the health line sits inside the panel, inside the capture (%s)" % [tag, locale, str(health_rect)])
		var cure_rect := control_image_rect(hud.cure_label, size_value)
		var bar_rect := control_image_rect(hud.health_progress, size_value)
		check(health_rect.end.y <= bar_rect.position.y + 0.5 and bar_rect.end.y <= cure_rect.position.y + 0.5
			and not health_rect.intersects(cure_rect), "%s/%s: health line, health bar, then the Cure line (top-down)" % [tag, locale])
		var image := await capture("hud-%s-%s" % [locale, tag], size_value, {"locale": locale, "health_text": text,
			"health_label_image_rect": str(health_rect), "health_bar_image_rect": str(bar_rect)})
		if locale == "en":
			english_image = image
	gl.set_locale_now("en")
	arena.refresh_hud()
	await frames(2)
	# The bar's red fill is really drawn up to the 0.80 ratio (capture pixels).
	var bar := control_image_rect(hud.health_progress, size_value)
	var fill_point := Vector2(bar.position.x + bar.size.x * 0.80 * 0.5, bar.get_center().y)
	var empty_point := Vector2(bar.position.x + bar.size.x * 0.93, bar.get_center().y)
	check(not rendering() or bar_pixel_is_fill(english_image, fill_point),
		"%s: the health bar fill is drawn red inside the ratio (%s)" % [tag, str(fill_point)])
	check(not rendering() or (english_image != null and not bar_pixel_is_fill(english_image, empty_point)),
		"%s: the missing 20 %% of the bar is not filled (%s)" % [tag, str(empty_point)])
	# Low health after an accepted RunState hit (the model's real decision,
	# 80 - 65 = 15 <= 25 %): the darker bar colour.
	state.immunity_remaining = 0.0
	var low := state.apply_player_hit(65.0, false)
	arena.refresh_hud()
	var fill := hud.health_progress.get_theme_stylebox(&"fill") as StyleBoxFlat
	check(low == RunState.HIT_DAMAGED and near(state.hp, 15.0) and fill != null
		and near_rgb(fill.bg_color, hud_color(hud, &"HEALTH_LOW_BAR_COLOR")) and String(hud.get_health_text()) == "Health: 15 / 100",
		"%s: at 15 / 100 the bar turns to the low-health red" % tag)
	state.immunity_remaining = 1.0e6


# --------------------------------------------------------------- scenario --

func _scenario(size_value: Vector2i, renderer: String) -> void:
	var tag := "%s-%dx%d" % [renderer, size_value.x, size_value.y]
	section = "mapping"
	check(not rendering() or await set_window(size_value), "%s: the window settled (windowed)" % tag)
	var arena: Node = await new_arena()
	paused = true
	await frames(2)
	_test_mapping(arena, size_value, tag)
	section = "medkit"
	await _test_medkit(arena, size_value, tag)
	section = "states"
	await _test_states(arena, size_value, tag)
	section = "hud"
	await _test_hud(arena, size_value, tag)
	paused = false
