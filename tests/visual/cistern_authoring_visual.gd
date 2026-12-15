extends SceneTree

# ---------------------------------------------------------------------------
# CISTERN AUTHORING VISUAL: the stored Sunken Cistern scene rendered through
# the REAL arena, travel, camera and render pipeline after a real travel
# (fixed seeds, encounters skipped so the room is calm). All four
# persistence leases before the first scene. Every capture also runs its
# assertions headless; PNGs are written only with a rendering device.
#
#   arrival-<1280x720|640x480>   the player on the arrival marker: stone floor,
#                                water channel, pools and columns
#   stairs-<1280x720|640x480>    the return stairs, rift arch, sign and the
#                                AreaController's portal at the portal marker;
#                                the player is moved so the real Arena camera
#                                centres the portal and the stored steps, and
#                                stands 6 m east of them, outside the portal
#                                radius. Production camera and scene unchanged
#   guides-hidden-1280x720       the arrival area as the player sees it
#   guides-1280x720              the same view with the editor-only Markers
#                                group made visible for this capture only
#                                (the green arrival footprint)
# Checks: the current visual is the stored scene bound at world
# (0, 0, -2400); sampled world points project inside the viewport; with a
# renderer the floor texel is the teal stone (not the background), water
# differs from the floor, and the guide capture differs from the plain one.
#
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/cistern_authoring_visual.gd [-- --out=<folder>]
# Prints "SECTION <name>", "CAPTURE <name>" per capture and
# "CISTERN AUTHORING VISUAL captures=N checks=N failures=M sections=K/K"
# (captures=6 with a rendering device, 0 headless).
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const CISTERN_SCENE := "res://scenes/areas/cistern_area.tscn"
const FLOOR_MATERIAL := "res://assets/environments/cistern/cistern_stone_floor.tres"
const OUTPUT := "cistern_authoring_visual"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WORLD_CENTER := Vector3(0.0, 0.0, -2400.0)
const WORLD_PORTAL := Vector3(0.0, 0.0, -2426.0)
const BACKGROUND := Color(0.02, 0.04, 0.06)
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480)]
# Stored centre of Step1 relative to the stairs root (= the portal).
const FIRST_STEP_OFFSET := Vector3(0.0, 0.175, -2.6)
# The player stands this far east of the framed stairs during the stair
# captures, clear of the stair art and of the portal's channel radius.
const STAIRS_VIEW_SIDE := Vector3(6.0, 0.0, 0.0)
# Headless minimums (a renderer adds texel checks on top).
const SECTION_MINIMUMS := {"setup": 6, "arrival": 7, "stairs": 6, "guides": 3, "teardown": 2}

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node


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
	for _index in range(count):
		await process_frame


func rendering() -> bool:
	return DisplayServer.get_name() != "headless"


func capture(file_name: String) -> Image:
	# Returns the captured image (null headless).
	await frames(4)
	print("CAPTURE ", file_name)
	if not rendering():
		return null
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	image.save_png(Paths.output_file(OUTPUT, file_name + ".png"))
	captures += 1
	return image


func set_window(size_value: Vector2i) -> void:
	if rendering():
		DisplayServer.window_set_size(size_value)
	root.size = size_value


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	var stamps := _file_stamps()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	set_window(SIZES[0])
	await _scenes()
	set_window(SIZES[0])
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	begin("teardown")
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	check(current_scene != null and current_scene.scene_file_path == TITLE_SCENE, "back on the title screen")
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count < int(SECTION_MINIMUMS[name_value]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
		else:
			complete += 1
	print("CISTERN AUTHORING VISUAL captures=%d checks=%d failures=%d sections=%d/%d"
		% [captures, checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		if not FileAccess.file_exists(path):
			result[path] = "absent"
			continue
		var context := HashingContext.new()
		context.start(HashingContext.HASH_SHA256)
		context.update(FileAccess.get_file_as_bytes(path))
		result[path] = context.finish().hex_encode()
	return result


func pixel_at(image: Image, camera: Camera3D, world: Vector3) -> Color:
	# Viewport coordinates (logical, canvas_items stretch) -> image texels.
	var projected := camera.unproject_position(world)
	var visible_size := root.get_visible_rect().size
	var x := clampi(int(projected.x * float(image.get_width()) / visible_size.x), 0, image.get_width() - 1)
	var y := clampi(int(projected.y * float(image.get_height()) / visible_size.y), 0, image.get_height() - 1)
	return image.get_pixel(x, y)


func on_screen(camera: Camera3D, world: Vector3) -> bool:
	return not camera.is_position_behind(world) and root.get_visible_rect().has_point(camera.unproject_position(world))


func world_box(mesh_node: MeshInstance3D) -> AABB:
	return mesh_node.global_transform * mesh_node.get_aabb()


func top_center(mesh_node: MeshInstance3D) -> Vector3:
	# The centre of the mesh's top face in world space.
	var box := world_box(mesh_node)
	var center := box.get_center()
	return Vector3(center.x, box.end.y, center.z)


func aim_player(player_node: Node3D, camera: Camera3D, focus: Vector3, side: Vector3) -> void:
	# The game camera is a rigid child of the player. Find the point at
	# focus height under the viewport centre and move the player
	# horizontally so that point becomes focus + side: the framed box sits
	# `side` away from the screen centre and the player stands `side` away
	# from the box. Repeated calls keep the same placement.
	var center := root.get_visible_rect().size * 0.5
	var under_center: Variant = Plane(Vector3.UP, focus.y).intersects_ray(
		camera.project_ray_origin(center), camera.project_ray_normal(center))
	if not (under_center is Vector3):
		return
	var shift := focus + side - (under_center as Vector3)
	player_node.global_position += Vector3(shift.x, 0.0, shift.z)


func color_distance(a: Color, b: Color) -> float:
	return Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length()


func _scenes() -> void:
	begin("setup")
	paused = false
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("debug_fixture", true)
	arena.set("debug_skip_encounters", true)
	arena.set("travel_fade_seconds", 0.0)
	for property: String in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 4242)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	arena.travel.debug_enabled = true
	check(arena.travel.debug_travel_now(true), "travel to the Cistern commits")
	await frames(14)
	check(arena.get_area_id() == &"cistern", "the run is in the Cistern")
	var visual: Node3D = arena.areas.current_visual
	check(visual != null and visual.scene_file_path == CISTERN_SCENE, "the current visual is the stored Cistern scene")
	check(visual != null and visual.global_position.is_equal_approx(WORLD_CENTER), "bound at world (0, 0, -2400)")
	var floor_art := visual.get_node("Art/Floor") as MeshInstance3D
	check(floor_art.material_override == load(FLOOR_MATERIAL), "the floor renders the stored, shared floor material")
	var camera: Camera3D = arena.camera
	check(camera != null and camera.current, "the normal game camera renders")
	begin("arrival")
	# Stone floor right of the player (clear of the channel at x -2..2) and
	# the water channel just below the player on screen.
	var floor_point := Vector3(3.5, 0.0, -2391.0)
	var water_point := Vector3(1.2, 0.03, -2388.0)
	var arrival_frames: Array[Image] = []
	for size_value in SIZES:
		set_window(size_value)
		await frames(6)
		var tag := "%dx%d" % [size_value.x, size_value.y]
		check(on_screen(camera, floor_point), "a stone floor point is on screen at %s" % tag)
		check(on_screen(camera, water_point), "the water channel is on screen at %s" % tag)
		check(on_screen(camera, Vector3(0.0, 0.0, -2400.0)), "the room centre is on screen at %s" % tag)
		var image := await capture("arrival-" + tag)
		if image == null:
			continue
		arrival_frames.append(image)
		var floor_texel := pixel_at(image, camera, floor_point)
		check(color_distance(floor_texel, BACKGROUND) > 0.05, "the floor is drawn, not the background (%s) at %s" % [floor_texel, tag])
		check(floor_texel.b >= floor_texel.r and floor_texel.g >= floor_texel.r, "the floor is the teal stone (%s) at %s" % [floor_texel, tag])
		var water_texel := pixel_at(image, camera, water_point)
		check(color_distance(water_texel, floor_texel) > 0.01, "the water channel differs from the stone (%s vs %s) at %s" % [water_texel, floor_texel, tag])
		check(image.get_width() > 0 and image.get_height() > 0, "the capture has pixels at %s" % tag)
	check(arrival_frames.size() == (SIZES.size() if rendering() else 0), "one arrival capture per size with a renderer")
	set_window(SIZES[0])
	await frames(4)
	begin("stairs")
	arena.player.global_position = WORLD_PORTAL + Vector3(0.0, 0.05, 9.0)
	await frames(6)
	var portal_node: Node3D = arena.areas.portal
	check(portal_node.global_position.is_equal_approx(WORLD_PORTAL), "the AreaController portal stands on the portal marker")
	var stairs := visual.get_node("Art/ReturnStairs") as Node3D
	check(stairs.global_position.is_equal_approx(WORLD_PORTAL), "the stairs frame the portal")
	# The stored steps climb north, away from the camera: Step1 is centred
	# 2.6 m behind the portal, Step5 7.4 m. Read their real placement.
	var first_step := stairs.get_node("Step1") as MeshInstance3D
	var last_step := stairs.get_node("Step5") as MeshInstance3D
	var lintel := stairs.get_node("RiftLintel") as MeshInstance3D
	check(first_step.global_position.is_equal_approx(WORLD_PORTAL + FIRST_STEP_OFFSET),
		"the first stair is stored at the portal + %s (%s)" % [FIRST_STEP_OFFSET, first_step.global_position])
	var first_top := top_center(first_step)
	var last_top := top_center(last_step)
	var lintel_top := top_center(lintel)
	# Frame the portal and every step: the real camera is aimed at the centre
	# of their combined box, with the player standing beside the stairs and
	# outside the portal's channel radius (no travel starts).
	var framed := AABB(portal_node.global_position, Vector3.ZERO)
	for child in stairs.get_children():
		if child is MeshInstance3D and String(child.name).begins_with("Step"):
			framed = framed.merge(world_box(child as MeshInstance3D))
	var portal_radius := float(portal_node.get("radius"))
	for size_value in SIZES:
		set_window(size_value)
		await frames(6)
		aim_player(arena.player, camera, framed.get_center(), STAIRS_VIEW_SIDE)
		await frames(6)
		var tag := "%dx%d" % [size_value.x, size_value.y]
		var player_at: Vector3 = arena.player.global_position
		var portal_distance := Vector2(player_at.x - WORLD_PORTAL.x, player_at.z - WORLD_PORTAL.z).length()
		check(portal_distance > portal_radius + 1.0, "the aimed player stands %.1f m from the portal, outside its %.1f m radius at %s"
			% [portal_distance, portal_radius, tag])
		check(on_screen(camera, WORLD_PORTAL), "the portal is on screen at %s" % tag)
		check(on_screen(camera, first_top), "the first stair is on screen at %s (%s)" % [tag, camera.unproject_position(first_top)])
		check(on_screen(camera, last_top), "the top stair is on screen at %s" % tag)
		check(on_screen(camera, lintel_top), "the rift lintel is on screen at %s" % tag)
		var _stairs_image := await capture("stairs-" + tag)
		check(arena.get_area_id() == &"cistern", "the stair capture started no travel at %s" % tag)
	set_window(SIZES[0])
	await frames(4)
	begin("guides")
	# The player steps 6 m east so the arrival footprint is not under its sprite.
	arena.player.global_position = Vector3(6.0, 0.05, -2394.0)
	await frames(6)
	var markers := visual.get_node("Markers") as Node3D
	check(not markers.visible, "the guides are hidden in the run")
	var plain := await capture("guides-hidden-1280x720")
	markers.visible = true
	var guides := await capture("guides-1280x720")
	markers.visible = false
	check(not markers.visible, "the guides are hidden again after the capture")
	var arrival_world := (markers.get_node("ArrivalMarker") as Node3D).global_position + Vector3(0.0, 0.06, 0.35)
	if guides != null and plain != null:
		check(on_screen(camera, arrival_world), "the arrival guide is on screen")
		var guide_texel := pixel_at(guides, camera, arrival_world)
		var plain_texel := pixel_at(plain, camera, arrival_world)
		check(color_distance(guide_texel, plain_texel) > 0.01, "the arrival guide is visibly distinct (%s vs %s)" % [guide_texel, plain_texel])
	check(markers.get_node("PortalMarker") is Marker3D and markers.get_node("ArrivalMarker") is Marker3D, "both guides are Marker3D nodes")
