extends SceneTree

# ---------------------------------------------------------------------------
# ACTOR PRESENTATION VISUAL (docs/ARCHITECTURE.md "Actor presentation"): real
# renderer captures of replaceable actor looks in a real arena, per window
# size (1280x720 and 640x480). Run once with the default renderer and once
# with --rendering-method gl_compatibility. Headless prints UNSUPPORTED and
# fails (a real renderer is required).
#
#   looks     the default Walker capsule, a stored model look (imported 3D
#             template) and a SpriteFrames look: each proved DRAWN by an A/B
#             capture with only that actor's visual hidden (>= MIN_CHANGED
#             changed pixels inside its projected box)
#   feedback  the hit flash on the custom model brightens its pixels (A/B, then
#             back after the fade); a pause capture pair is identical (frozen);
#             a real pistol kill of the custom Walker draws blood-only pieces
#             while the custom body plays its regular pose (never the built-in
#             red body pieces: no built-in body record)
#
# Captures (per size, written as <out>/<size>-<name>.png with --out=<folder>):
#   default, model, model-hidden, sprite, sprite-hidden, flash, flash-faded,
#   pause-a, pause-b, death
# Summary: "ACTOR PRESENTATION VISUAL captures=N checks=N failures=M sections=K/2"
# (+1 teardown); exit 1 on any failure.
# Run: <godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 \
#        --script res://tests/visual/actor_presentation_visual.gd -- --out=<absolute folder OUTSIDE the project>
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const Profiles := preload("res://scripts/presentation/weapon_death_profiles.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const MODEL_LOOK := "res://data/appearances/examples/walker_model_example.tres"
const SPRITE_LOOK := "res://data/appearances/examples/walker_sprite_example.tres"
const SIZES := [Vector2i(1280, 720), Vector2i(640, 480)]
const MIN_CHANGED := 12
const SECTION_MINIMUMS := {"looks": 14, "feedback": 12}

var checks := 0
var failures := 0
var captures := 0
var capture_names: Array[String] = []
var section := ""
var section_counts := {}
var sections_complete := 0
var out_dir := ""
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var _walker: EnemyDefinition = null
var _shipped: ActorAppearance = null


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--out="):
			out_dir = argument.substr(6)
	if DisplayServer.get_name() == "headless" or RenderingServer.get_current_rendering_driver_name() == "dummy":
		print("UNSUPPORTED: a real renderer is required")
		print("ACTOR PRESENTATION VISUAL captures=0 checks=0 failures=1 sections=0/%d" % SECTION_MINIMUMS.size())
		quit(1)
		return
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	_walker = load("res://data/enemies/walker.tres") as EnemyDefinition
	_shipped = _walker.appearance
	for name_value: String in SECTION_MINIMUMS:
		section_counts[name_value] = 0
	for size: Vector2i in SIZES:
		await _run_size(size)
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count < int(SECTION_MINIMUMS[name_value]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
		else:
			sections_complete += 1
	_walker.appearance = _shipped
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	section = "teardown"
	check(_walker.appearance == _shipped, "the shipped Walker appearance is restored")
	print("captures: ", ", ".join(capture_names))
	print("ACTOR PRESENTATION VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		sections_complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- helpers --

func new_arena() -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	session.set_ultimate(0, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["spawn_seed", "upgrade_seed", "area_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 4242)
	change_scene_to_node(arena)
	await frames(8)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await frames(4)
	return arena


func spawn(arena: Node, look: ActorAppearance, offset: Vector3) -> Node3D:
	_walker.appearance = look
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(_walker, {"health_multiplier": 1.0, "xp_reward": 0,
		"provenance": DamageSource.PROVENANCE_REGULAR}, hero.global_position + offset)
	_walker.appearance = _shipped
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		enemy.set("player", null)
	return enemy


func capture(tag: String, name_value: String) -> Image:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	captures += 1
	capture_names.append("%s-%s" % [tag, name_value])
	if not out_dir.is_empty():
		DirAccess.make_dir_recursive_absolute(out_dir)
		image.save_png(out_dir.path_join("%s-%s.png" % [tag, name_value]))
	return image


func box_of(arena: Node, enemy: Node3D, height: float, image: Image) -> Rect2i:
	# The enemy's projected body box in CAPTURE pixels (logical viewport ->
	# image scale, as the other visual suites map it).
	var camera := arena.get_viewport().get_camera_3d()
	var scale := Vector2(image.get_size()) / root.get_visible_rect().size
	var low := camera.unproject_position(enemy.global_position) * scale
	var high := camera.unproject_position(enemy.global_position + Vector3.UP * height) * scale
	var half := absf(low.y - high.y) * 0.6 + 6.0
	var top_left := Vector2i(int(minf(low.x, high.x) - half), int(minf(low.y, high.y) - 6.0))
	var bottom_right := Vector2i(int(maxf(low.x, high.x) + half), int(maxf(low.y, high.y) + 6.0))
	return Rect2i(top_left, bottom_right - top_left).intersection(Rect2i(Vector2i.ZERO, image.get_size()))


func changed(a: Image, b: Image, box: Rect2i) -> int:
	var count := 0
	for y in range(box.position.y, box.end.y):
		for x in range(box.position.x, box.end.x):
			var pa := a.get_pixel(x, y)
			var pb := b.get_pixel(x, y)
			if absf(pa.r - pb.r) + absf(pa.g - pb.g) + absf(pa.b - pb.b) > 0.06:
				count += 1
	return count


func brightness(image: Image, box: Rect2i) -> float:
	var total := 0.0
	var samples := 0
	for y in range(box.position.y, box.end.y, 2):
		for x in range(box.position.x, box.end.x, 2):
			var pixel := image.get_pixel(x, y)
			total += pixel.r + pixel.g + pixel.b
			samples += 1
	return total / float(maxi(samples, 1))


func hidden_ab(enemy: Node3D, arena: Node, tag: String, name_value: String, height: float) -> int:
	var visual := enemy.get("visual_root") as Node3D
	var shown := await capture(tag, name_value)
	visual.visible = false
	var hidden := await capture(tag, name_value + "-hidden")
	visual.visible = true
	await frames(2)
	return changed(shown, hidden, box_of(arena, enemy, height, shown))


# ------------------------------------------------------------- per size --

func _run_size(size: Vector2i) -> void:
	var tag := "%dx%d" % [size.x, size.y]
	DisplayServer.window_set_size(size)
	await frames(10)
	var arena: Node = await new_arena()
	section = "looks"
	var image := await capture(tag, "default")
	check(image.get_size() == DisplayServer.window_get_size(), "%s: the capture is the window size" % tag)
	var plain := spawn(arena, _shipped, Vector3(-3.0, 0.0, 0.0))
	var model := spawn(arena, load(MODEL_LOOK) as ActorAppearance, Vector3(0.0, 0.0, 0.0) + Vector3(3.0, 0.0, 0.0))
	var sprite := spawn(arena, load(SPRITE_LOOK) as ActorAppearance, Vector3(0.0, 0.0, 3.0))
	await frames(6)
	check(plain.get("visual_binding") == null and model.get("visual_binding") != null and sprite.get("visual_binding") != null,
		"%s: one default and two custom Walkers" % tag)
	var plain_changed := await hidden_ab(plain, arena, tag, "plain", 1.8)
	check(plain_changed >= MIN_CHANGED, "%s: the default capsule is drawn (%d px)" % [tag, plain_changed])
	var model_changed := await hidden_ab(model, arena, tag, "model", 1.9)
	check(model_changed >= MIN_CHANGED, "%s: the model look is drawn (%d px)" % [tag, model_changed])
	var sprite_changed := await hidden_ab(sprite, arena, tag, "sprite", 1.8)
	check(sprite_changed >= MIN_CHANGED, "%s: the sprite look is drawn (%d px)" % [tag, sprite_changed])
	check(not (model.get("mesh") as Node3D).visible and not (sprite.get("mesh") as Node3D).visible,
		"%s: no built-in capsule is drawn under a custom look" % tag)
	var shapes_equal := true
	for enemy: Node3D in [plain, model, sprite]:
		var shape := (enemy.get_node("CollisionShape3D") as CollisionShape3D).shape as CapsuleShape3D
		shapes_equal = shapes_equal and is_equal_approx(shape.radius, 0.45) and is_equal_approx(shape.height, 1.8)
	check(shapes_equal, "%s: the three Walkers share the same physical capsule" % tag)
	section = "feedback"
	var calm := await capture(tag, "flash-before")
	model.call(&"take_hit", 10.0)
	var flash := await capture(tag, "flash")
	var box := box_of(arena, model, 1.9, flash)
	check(brightness(flash, box) > brightness(calm, box) + 0.02, "%s: the hit flash brightens the custom model" % tag)
	await frames(20)
	var faded := await capture(tag, "flash-faded")
	check(absf(brightness(faded, box) - brightness(calm, box)) < 0.05, "%s: the flash fades back" % tag)
	model.call(&"take_hit", 10.0)
	paused = true
	await frames(3)
	var pause_a := await capture(tag, "pause-a")
	await frames(10)
	var pause_b := await capture(tag, "pause-b")
	check(changed(pause_a, pause_b, box) == 0, "%s: a paused flash is frozen" % tag)
	paused = false
	await frames(20)
	var fx := arena.combat.weapon_death_fx as Node3D
	var model_id := model.get_instance_id()
	arena.player.shot_cooldown = 0.0
	var offset: Vector3 = model.global_position - (arena.player as Node3D).global_position
	offset.y = 0.0
	arena.player._perform_attack(offset.normalized())
	for step in range(60):
		var node: Object = instance_from_id(model_id)
		if node == null or bool(node.get("is_dead")):
			break
		await physics_frame
	await frames(2)
	await capture(tag, "death")
	var records := fx.call(&"records") as Array
	var art_ok := not records.is_empty()
	for entry: Dictionary in records:
		art_ok = art_ok and int(entry["art"]) == Profiles.ART_BLOOD_ONLY
	check(art_ok, "%s: the custom Walker's death record is blood only" % tag)
	check(int(fx.get(&"drawn_pieces")) > 0 and int(fx.get(&"sheet_drawn_pieces")) == 0,
		"%s: blood pieces are drawn, no figure sheet" % tag)
	await frames(10)
	check(instance_from_id(model_id) == null, "%s: the custom Walker was freed on schedule" % tag)
