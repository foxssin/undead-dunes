extends SceneTree

# ---------------------------------------------------------------------------
# PHANTOM EXECUTIONER VISUAL (docs/PASSIVES.md "Phantom Executioner"): REAL
# rendered captures of the equipped Phantom Executioner in the shipped arena
# for all three characters, at the base form (rank 0: one cut) and at max
# (rank III: the follow-up's backhand and an execution with its skull), at
# 1280x720 and the compact 640x480, the Desert Reaper's Skill Tree with its
# two passive nodes at both sizes, plus travel, Restart and the result. What
# is seen is what strikes: the upright phantom stands on the effect's behind
# point facing the struck enemy, the slash sits on the struck aim point, no
# idle follower, pooled visuals only. With a real display the RENDERER is
# asserted (Forward+ or GL Compatibility) and the drawn pixels are compared
# with the same frame without ONLY the phantoms, ONLY the slashes, ONLY the
# skulls / the node icon (each must change the pixels where it is projected;
# slash and skull points are anchored to the struck enemy's LIVE aim, sampled
# after the bodies settled). Run it once per renderer:
#
#   <godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus \
#       --script res://tests/visual/phantom_executioner_visual.gd -- --out=<folder>/forward
#   <godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility \
#       --script res://tests/visual/phantom_executioner_visual.gd -- --out=<folder>/compat
#
# The geometry checks also run headless (no captures, no pixel checks); every
# section minimum counts only checks that run in every mode.
# Summary: "PHANTOM EXECUTIONER VISUAL captures=N checks=N failures=0 sections=3/3".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Rules := preload("res://scripts/passives/phantom_executioner_rules.gd")
const View := preload("res://scripts/passives/phantom_executioner_view.gd")
const Formation := preload("res://scripts/passives/passive_formation.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
const ICON_SCRIPT := "res://scripts/ui/menus/skill_icon_art.gd"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const TANK := "res://data/enemies/tank.tres"
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480)]
const RENDERERS := ["forward_plus", "gl_compatibility"]
const SECTION_MINIMUMS := {"ranks": 60, "tree": 16, "lifecycle": 7}
const NODE := &"desert_reaper.passive.phantom_executioner"
const WEAPON := &"desert_reaper.weapon_damage"
const TITAN := &"desert_reaper.ultimate.titan_scythe"
const PHANTOM_ICON := &"phantom_executioner"
const MIN_CHANGED_PIXELS := 6

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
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


func begin_section(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = 0
	print("SECTION ", section_name)


func end_section() -> void:
	var count := int(section_counts.get(section, 0))
	print("SECTION %s checks=%d" % [section, count])
	if count < int(SECTION_MINIMUMS.get(section, 1)):
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section, count, int(SECTION_MINIMUMS.get(section, 1))])
	else:
		sections_complete += 1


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
	var renderer := String(RenderingServer.get_current_rendering_method())
	print("RENDERER ", renderer, " display=", DisplayServer.get_name())
	begin_section("ranks")
	if not headless():
		check(RENDERERS.has(renderer), "a real renderer is active (%s)" % renderer)
	for index in range(CHARACTER_IDS.size()):
		await _ranks_scenario(index, SIZES[index % SIZES.size()])
	# The compact window once more at max for the first character.
	await _ranks_scenario(0, SIZES[1])
	end_section()
	begin_section("tree")
	for dimensions in SIZES:
		await _tree_scenario(dimensions)
	end_section()
	begin_section("lifecycle")
	await _lifecycle_scenario()
	end_section()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	set_window(SIZES[0])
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
	if not headless():
		check(captures >= 14, "base, max and tree captures were written (%d)" % captures)
	await create_timer(0.3, true, false, true).timeout
	print("PHANTOM EXECUTIONER VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		sections_complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func headless() -> bool:
	return DisplayServer.get_name() == "headless"


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func steps_for(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func tap_key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.keycode = code
		event.pressed = down
		Input.parse_input_event(event)
		await frames(2)


func capture(file_name: String) -> void:
	if headless():
		return
	await RenderingServer.frame_post_draw
	var renderer := String(RenderingServer.get_current_rendering_method())
	root.get_texture().get_image().save_png(Paths.output_file("phantom_executioner", "%s-%s.png" % [file_name, renderer]))
	captures += 1


func set_window(dimensions: Vector2i) -> void:
	if not headless():
		DisplayServer.window_set_size(dimensions)
	root.size = dimensions


func equip_profile(character_id: StringName) -> bool:
	# Bought the genuine way in the Reaper tree (Weapon Damage I + the node,
	# live quotes) and equipped in slot 1 of `character_id`.
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner())})
	for owner_id in CHARACTER_IDS:
		gp.get_profile().economy.credit_units(owner_id, 20 * 1800)
	var first: Dictionary = gp.get_purchase_quote(&"character", &"desert_reaper", WEAPON)
	var ok := bool(gp.purchase_skill_node(&"desert_reaper", WEAPON, int(first.target_rank), int(first.cost)).ok)
	var quote: Dictionary = gp.get_purchase_quote(&"character", &"desert_reaper", NODE)
	ok = ok and bool(gp.purchase_skill_node(&"desert_reaper", NODE, int(quote.target_rank), int(quote.cost)).ok)
	return ok and (character_id == &"" or bool(gp.equip_passive(character_id, 0, Rules.ID).ok))


func new_arena(character_index: int) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.set_ultimate(character_index, &"")
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("area_seed", 77)
	for property in ["spawn_seed", "upgrade_seed", "loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 8383)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func effect_of(arena: Node) -> RefCounted:
	return (arena.passives as Node).get("phantom")


func view_of(arena: Node) -> Node3D:
	return (arena.passives as Node).get("phantom_view")


func spawn(arena: Node, at: Vector3, fraction: float) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(TANK), {"health_multiplier": 1000.0, "xp_reward": 0,
		"elite": false}, at)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		enemy.set("health", float(enemy.get("max_health")) * fraction)
	return enemy


func open_direction(arena: Node, distance: float) -> Vector3:
	var space: PhysicsDirectSpaceState3D = (arena.player as Node3D).get_world_3d().direct_space_state
	var from: Vector3 = arena.player.global_position
	for index in range(16):
		var angle := TAU * float(index) / 16.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var end := from + direction * (distance + 0.8) + Vector3.UP * Rules.AIM_HEIGHT
		if space.intersect_ray(PhysicsRayQueryParameters3D.create(from + Vector3.UP * Rules.EYE_HEIGHT, end, 1)).is_empty():
			return direction
	return Vector3.RIGHT


func wait_strike(arena: Node, before: int, seconds: float) -> bool:
	var effect := effect_of(arena)
	for index in range(steps_for(seconds)):
		await physics_frame
		if int(effect.strikes) > before:
			return true
	return int(effect.strikes) > before


func phantom_matches(arena: Node, target: Node3D) -> bool:
	# Exactly one visible upright phantom on the behind point of `target`,
	# facing it under the live camera basis, and a slash on its aim point.
	var view := view_of(arena)
	var records: Array = view.call("active_phantoms")
	if records.size() != 1 or target == null or not is_instance_valid(target):
		return false
	var record: Dictionary = records[0]
	var sprite: Sprite3D = (view.get("phantoms") as Array)[int(record.slot)]
	var floor_point: Vector3 = record.floor
	var expected := Rules.behind_point(arena.player.global_position, target.global_position)
	var height := float(View.FRAME_SIZE) * View.PHANTOM_PIXEL
	var basis: Basis = view.get("view_basis")
	var faces := bool(record.flip) == (Formation.screen_offset((record.target as Vector3) - floor_point, basis).x < 0.0)
	var aim := target.global_position + Vector3.UP * Rules.AIM_HEIGHT
	var slash := false
	for node: Node3D in view.call("visible_nodes"):
		slash = slash or (String(node.name).begins_with("Slash") and node.global_position.distance_to(aim) < 0.02)
	return sprite.visible and sprite.billboard == BaseMaterial3D.BILLBOARD_FIXED_Y and floor_point.distance_to(expected) < 0.02 \
		and is_equal_approx(sprite.global_position.x, floor_point.x) and is_equal_approx(sprite.global_position.z, floor_point.z) \
		and sprite.global_position.y >= floor_point.y + height * 0.5 - 0.001 \
		and sprite.global_position.y <= floor_point.y + height * 0.5 + 0.041 and faces and slash


func changed_pixels_near(hide: CanvasItem, hide_3d: Node3D, points: Array[Vector2]) -> Array[int]:
	# REAL renderer check: the frame with and without the hidden node (game
	# paused in between), counted around each SCREEN point. Headless: [].
	var counts: Array[int] = []
	if headless():
		return counts
	paused = true
	await RenderingServer.frame_post_draw
	var shown := root.get_texture().get_image()
	if hide != null:
		hide.visible = false
	if hide_3d != null:
		hide_3d.visible = false
	await process_frame
	await RenderingServer.frame_post_draw
	var hidden := root.get_texture().get_image()
	if hide != null:
		hide.visible = true
	if hide_3d != null:
		hide_3d.visible = true
	await process_frame
	paused = false
	for point in points:
		counts.append(_changed_near(shown, hidden, point))
	return counts


func _changed_near(shown: Image, hidden: Image, point: Vector2) -> int:
	# Pixels that differ between the two frames in the 13 x 13 window around
	# the SCREEN point (scaled to the image).
	var scale_x := float(shown.get_width()) / maxf(1.0, float(root.get_visible_rect().size.x))
	var scale_y := float(shown.get_height()) / maxf(1.0, float(root.get_visible_rect().size.y))
	var cx := int(point.x * scale_x)
	var cy := int(point.y * scale_y)
	var count := 0
	for y in range(maxi(cy - 6, 0), mini(cy + 7, shown.get_height())):
		for x in range(maxi(cx - 6, 0), mini(cx + 7, shown.get_width())):
			var a := shown.get_pixel(x, y)
			var b := hidden.get_pixel(x, y)
			if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > 0.12:
				count += 1
	return count


func changed_pixels_alone(layers: Array) -> Array[int]:
	# REAL renderer check of ONE sprite group at a time: the game is paused
	# once, then for every layer {"hide": Array of Sprite3D, "point": SCREEN
	# point} the frame with and without ONLY that group is compared around
	# its point (the other phantom visuals stay drawn in both frames, so a
	# count is never borrowed from another effect). Headless: [].
	var counts: Array[int] = []
	if headless():
		return counts
	paused = true
	await RenderingServer.frame_post_draw
	var shown := root.get_texture().get_image()
	for layer: Dictionary in layers:
		var hidden_nodes: Array[Node3D] = []
		for node: Variant in layer.hide:
			if is_instance_valid(node) and node is Node3D and (node as Node3D).visible:
				(node as Node3D).visible = false
				hidden_nodes.append(node)
		await process_frame
		await RenderingServer.frame_post_draw
		var hidden := root.get_texture().get_image()
		for node in hidden_nodes:
			node.visible = true
		counts.append(_changed_near(shown, hidden, layer.point))
	await process_frame
	paused = false
	return counts


func projected(points: Array[Vector3]) -> Array[Vector2]:
	var result: Array[Vector2] = []
	var camera: Camera3D = root.get_camera_3d()
	for point in points:
		result.append(camera.unproject_position(point) if camera != null else Vector2.ZERO)
	return result


# ------------------------------------------------------------------ ranks --

func _ranks_scenario(character_index: int, dimensions: Vector2i) -> void:
	var character_id := CHARACTER_IDS[character_index]
	var tag := "%s-%dx%d" % [character_id, dimensions.x, dimensions.y]
	set_window(dimensions)
	check(equip_profile(character_id), "%s: bought in the Reaper tree and equipped" % tag)
	var arena: Node = await new_arena(character_index)
	check(arena != null and effect_of(arena) != null, "%s: the arena composed the phantom" % tag)
	if arena == null or effect_of(arena) == null:
		return
	check((arena.passives as Node).owned_visuals().is_empty(), "%s: no idle follower before the first strike" % tag)
	var direction := open_direction(arena, 3.0)
	var target := spawn(arena, arena.player.global_position + direction * 3.0, 0.5)
	# BASE: one cut.
	check(await wait_strike(arena, 0, Rules.INTERVAL + 0.5), "%s base: a strike" % tag)
	check(phantom_matches(arena, target), "%s base: the phantom stands behind the struck enemy, facing it; the slash on it" % tag)
	check(int(effect_of(arena).hits_confirmed) == 1 and int((view_of(arena).call("active_phantoms") as Array)[0].frame) == View.FRAME_SWING,
		"%s base: one confirmed cut shown in the contact frame" % tag)
	check((arena.passives as Node).owned_visuals().size() <= int(view_of(arena).call("pool_size")), "%s base: pooled visuals" % tag)
	var base_record: Dictionary = (view_of(arena).call("active_phantoms") as Array)[0]
	var height := float(View.FRAME_SIZE) * View.PHANTOM_PIXEL
	# The phantom behind the (still living) target and the slash on its LIVE
	# aim, each compared with the frame without ONLY that sprite group.
	var base_points: Array[Vector3] = [(base_record.floor as Vector3) + Vector3.UP * height * 0.5,
		target.global_position + Vector3.UP * Rules.AIM_HEIGHT]
	var base_screen := projected(base_points)
	var base_counts: Array[int] = await changed_pixels_alone([
		{"hide": view_of(arena).get("phantoms"), "point": base_screen[0]},
		{"hide": view_of(arena).get("slashes"), "point": base_screen[1]}])
	if not headless():
		check(base_counts.size() == 2 and base_counts[0] >= MIN_CHANGED_PIXELS,
			"%s base: the renderer draws the phantom behind its target, legible on its own (%s)" % [tag, str(base_counts)])
		check(base_counts.size() == 2 and base_counts[1] >= MIN_CHANGED_PIXELS,
			"%s base: the renderer draws the slash on the target's aim point on its own (%s)" % [tag, str(base_counts)])
	await capture("phantom-%s-base" % tag)
	await physics(steps_for(0.6))
	check((arena.passives as Node).owned_visuals().is_empty(), "%s base: the phantom vanished after its swing" % tag)
	# MAX: rank III (cumulative): the follow-up's backhand, then an execution.
	for rank in range(Rules.MAX_RANK):
		check(bool(arena.player.upgrades.apply(Rules.CARD_ID)), "%s: rank %d chosen" % [tag, rank + 1])
	check(await wait_strike(arena, 1, Rules.INTERVAL + 0.3), "%s max: the next strike" % tag)
	await physics(steps_for(Rules.SECOND_HIT_DELAY))
	var follow_seen := false
	for index in range(6):
		var records: Array = view_of(arena).call("active_phantoms")
		if int(effect_of(arena).follow_ups) >= 1 and records.size() == 1 and int(records[0].frame) == View.FRAME_BACKHAND:
			follow_seen = true
			break
		await physics_frame
	check(follow_seen, "%s max: the follow-up shows the SAME phantom's backhand frame" % tag)
	var entries: Array = effect_of(arena).call("hit_log")
	check(entries.size() >= 3 and int(entries[entries.size() - 1].key) == int(entries[entries.size() - 2].key)
		and int(entries[entries.size() - 1].kind) == Rules.HIT_FOLLOW_UP, "%s max: the follow-up struck the same enemy" % tag)
	check(phantom_matches(arena, target), "%s max: the backhand phantom still stands behind its enemy" % tag)
	await capture("phantom-%s-max-follow" % tag)
	await physics(steps_for(0.8))
	# On the same clear line, nearer than the first target: the lowest fraction.
	var doomed := spawn(arena, arena.player.global_position + direction * 1.8, 0.1)
	check(doomed != null, "%s max: the badly wounded enemy spawned" % tag)
	if doomed == null:
		return
	# The bodies push apart after the spawn, so the struck point is NOT the
	# spawn point: the doomed enemy's LIVE aim is sampled before every physics
	# step while it is valid and alive (never touched once freed); the last
	# sample before the strike is where the effect struck it.
	var doomed_aim := doomed.global_position + Vector3.UP * Rules.AIM_HEIGHT
	var last_move := 0.0
	var struck := false
	var effect := effect_of(arena)
	for index in range(steps_for(Rules.INTERVAL + 0.3)):
		var dead: Variant = doomed.get("is_dead") if is_instance_valid(doomed) else true
		if not (dead is bool and dead):
			var live := doomed.global_position + Vector3.UP * Rules.AIM_HEIGHT
			last_move = live.distance_to(doomed_aim)
			doomed_aim = live
		await physics_frame
		if int(effect.strikes) > 2:
			struck = true
			break
	check(struck, "%s max: the strike on the badly wounded enemy" % tag)
	check(last_move < 0.01, "%s max: the enemy had settled before the strike (last step %.4f m)" % [tag, last_move])
	check(int(effect.executions) == 1 and int(view_of(arena).get("marks_shown")) == 1,
		"%s max: executed below 20 %%, the skull rises" % tag)
	var view := view_of(arena)
	var mark_shown := false
	for node: Node3D in view.call("visible_nodes"):
		mark_shown = mark_shown or (String(node.name).begins_with("Mark") and node.global_position.distance_to(doomed_aim) < 0.4)
	check(mark_shown, "%s max: the skull is drawn over the executed enemy" % tag)
	# The skull, anchored to the enemy: straight above its live aim, lifted
	# MARK_LIFT and risen by its own age.
	var marks: Array = view.get("marks")
	var mark_ages: PackedFloat64Array = view.get("_mark_age")
	var skull: Sprite3D = null
	var skull_age := -1.0
	for index in range(mini(marks.size(), mark_ages.size())):
		if (marks[index] as Sprite3D).visible and mark_ages[index] >= 0.0:
			skull = marks[index]
			skull_age = mark_ages[index]
	var expected_lift := View.MARK_LIFT + View.MARK_RISE * clampf(skull_age / View.MARK_SECONDS, 0.0, 1.0)
	var skull_flat := INF
	var skull_lift := INF
	if skull != null:
		skull_flat = Vector2(skull.global_position.x - doomed_aim.x, skull.global_position.z - doomed_aim.z).length()
		skull_lift = skull.global_position.y - doomed_aim.y
	check(skull != null and skull_flat < 0.02, "%s max: the skull is horizontally on the enemy's live aim (%.4f m)" % [tag, skull_flat])
	check(skull != null and absf(skull_lift - expected_lift) < 0.01 and skull_lift >= View.MARK_LIFT - 0.001
		and skull_lift <= View.MARK_LIFT + View.MARK_RISE + 0.001,
		"%s max: the skull height fits its age (lift %.4f, expected %.4f at %.3f s)" % [tag, skull_lift, expected_lift, skull_age])
	# The execution slash (EXECUTE_SLASH_SCALE), on the enemy's live aim.
	var cut: Sprite3D = null
	for node: Sprite3D in view.get("slashes"):
		if node.visible and is_equal_approx(node.scale.x, View.EXECUTE_SLASH_SCALE) and (cut == null
				or node.global_position.distance_to(doomed_aim) < cut.global_position.distance_to(doomed_aim)):
			cut = node
	var cut_flat := INF
	var cut_rise := INF
	if cut != null:
		cut_flat = Vector2(cut.global_position.x - doomed_aim.x, cut.global_position.z - doomed_aim.z).length()
		cut_rise = absf(cut.global_position.y - doomed_aim.y)
	check(cut != null and cut_flat < 0.02 and cut_rise < 0.02,
		"%s max: the enlarged execution slash sits on the enemy's live aim (flat %.4f, vertical %.4f m)" % [tag, cut_flat, cut_rise])
	check((arena.passives as Node).owned_visuals().size() <= int(view.call("pool_size")), "%s max: pooled visuals" % tag)
	# Pixels, each sprite group on its own, at points anchored to the enemy.
	var execute_points: Array[Vector3] = [doomed_aim + Vector3.UP * expected_lift, doomed_aim]
	var execute_screen := projected(execute_points)
	var max_counts: Array[int] = await changed_pixels_alone([
		{"hide": marks, "point": execute_screen[0]},
		{"hide": view.get("slashes"), "point": execute_screen[1]}])
	if not headless():
		check(max_counts.size() == 2 and max_counts[0] >= MIN_CHANGED_PIXELS,
			"%s max: the renderer draws the skull above the executed enemy on its own (%s)" % [tag, str(max_counts)])
		check(max_counts.size() == 2 and max_counts[1] >= MIN_CHANGED_PIXELS,
			"%s max: the renderer draws the execution slash on its aim point on its own (%s)" % [tag, str(max_counts)])
	await capture("phantom-%s-max-execute" % tag)


# ------------------------------------------------------------------- tree --

func _tree_scenario(dimensions: Vector2i) -> void:
	var tag := "tree-%dx%d" % [dimensions.x, dimensions.y]
	set_window(dimensions)
	check(equip_profile(&""), "%s: Weapon Damage I and Phantom Executioner bought" % tag)
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	Input.use_accumulated_input = false
	session.selected_character = 1
	session.set_ultimate(1, &"")
	change_scene_to_file(SELECT_SCENE)
	await frames(8)
	var select: Control = current_scene
	(select.get("skill_tree_button") as Button).grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await frames(6)
	var dialog: Control = select.get("skill_tree_modal")
	check(dialog != null and dialog.visible and String(dialog.get("character_id")) == "desert_reaper", "%s: the Reaper tree opened" % tag)
	if dialog == null:
		return
	var order: Array = dialog.get("node_order")
	check(order.size() == 10 and order[9] == NODE, "%s: ten nodes, Phantom Executioner included" % tag)
	var rects: Array[Rect2] = []
	for id: Variant in order:
		rects.append((dialog.call("node_button", StringName(id)) as Control).get_global_rect().grow(-1.0))
	var overlap := false
	for i in range(rects.size()):
		for j in range(i + 1, rects.size()):
			overlap = overlap or rects[i].intersects(rects[j])
	check(not overlap, "%s: no node overlaps another" % tag)
	(dialog.call("node_button", TITAN) as Button).grab_focus()
	await frames(2)
	await tap_key(KEY_RIGHT)
	await frames(4)
	var button := dialog.call("node_button", NODE) as Button
	var scroll: ScrollContainer = dialog.get("tree_scroll")
	check(root.gui_get_focus_owner() == button and scroll.get_global_rect().grow(1.0).encloses(button.get_global_rect()),
		"%s: keyboard Right from Titan Scythe reaches it, fully in view" % tag)
	var state := button.find_child("State", true, false) as Label
	check(state != null and state.text == "Owned" and state.is_visible_in_tree(), "%s: the node reads Owned" % tag)
	var icon := button.find_child("Icon", true, false) as TextureRect
	var icon_script: Script = load(ICON_SCRIPT)
	check(icon != null and icon.texture == icon_script.call("texture", PHANTOM_ICON) and icon.is_visible_in_tree()
		and icon.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST, "%s: the pixel icon is drawn nearest-filtered" % tag)
	check(String((dialog.get("detail_kind") as Label).text) == "Passive"
		and String((dialog.get("detail_effect") as Label).text).contains("hooded phantom"), "%s: the detail describes it" % tag)
	var icon_center: Array[Vector2] = [icon.get_global_rect().get_center()]
	var icon_counts: Array[int] = await changed_pixels_near(icon, null, icon_center)
	if not headless():
		check(icon_counts.size() == 1 and icon_counts[0] >= MIN_CHANGED_PIXELS,
			"%s: the renderer draws the node icon (%s)" % [tag, str(icon_counts)])
	await capture(tag)
	check(bool(dialog.get("compact")) == (dimensions.x < 1000), "%s: the compact layout follows the window" % tag)
	await tap_key(KEY_ESCAPE)
	Input.use_accumulated_input = true


# -------------------------------------------------------------- lifecycle --

func _lifecycle_scenario() -> void:
	set_window(SIZES[1])
	check(equip_profile(&"gunslinger"), "Gunslinger equipped")
	var arena: Node = await new_arena(0)
	check(arena != null and effect_of(arena) != null, "the lifecycle arena composed the phantom")
	if arena == null or effect_of(arena) == null:
		return
	var target := spawn(arena, arena.player.global_position + open_direction(arena, 3.0) * 3.0, 0.5)
	check(await wait_strike(arena, 0, Rules.INTERVAL + 0.5) and phantom_matches(arena, target), "it strikes; the phantom is where it cuts")
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel starts")
	var travel_frames := 0
	var shown_during := 0
	for index in range(240):
		if int(arena.flow.state) == RunFlow.State.AREA_TRAVEL:
			travel_frames += 1
			shown_during += (arena.passives as Node).owned_visuals().size()
		elif travel_frames > 0 and arena.flow.is_playing():
			break
		await process_frame
	check(travel_frames > 0 and shown_during == 0 and (view_of(arena).call("active_phantoms") as Array).is_empty(),
		"nothing shows during or after AREA_TRAVEL (%d frames)" % travel_frames)
	await capture("after-travel-gunslinger")
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	fresh.director.spawning_enabled = false
	fresh.run_state.immunity_remaining = 1.0e6
	await physics(steps_for(1.0))
	check(fresh != arena and effect_of(fresh) != null and (fresh.passives as Node).owned_visuals().is_empty()
		and int((fresh.passives as Node).call("passive_rank", Rules.ID)) == 0, "Restart: a fresh base form, no idle follower")
	await capture("after-restart-gunslinger")
	var victim := spawn(fresh, fresh.player.global_position + open_direction(fresh, 3.0) * 3.0, 0.5)
	check(await wait_strike(fresh, 0, Rules.INTERVAL + 0.5) and phantom_matches(fresh, victim), "after Restart the phantom strikes")
	fresh.finish_run(false, &"hit")
	var hits_at_result := int(effect_of(fresh).hits_confirmed)
	await frames(6)
	await physics(steps_for(Rules.INTERVAL + 0.5))
	check(bool(effect_of(fresh).closed) and (fresh.passives as Node).owned_visuals().is_empty()
		and int(effect_of(fresh).hits_confirmed) == hits_at_result, "RESULT hides every phantom and slash; no further hits")
	await capture("result-gunslinger")
