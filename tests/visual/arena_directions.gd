extends SceneTree

# Exercise live motion, aiming and attack clocks together. Isolated rig tests
# additionally sweep every carry interpolation with both scythe hands.
const Site := preload("res://scripts/oasis/oasis_site.gd")
var checks := 0
var failures := 0
var folder := ""

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			folder = arg.trim_prefix("--out=")
	call_deferred("run")

func verify(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ",label)

func run() -> void:
	var gp := root.get_node("GameProgress")
	var gi := root.get_node("GameInput")
	var session := root.get_node("RunSession")
	gi.begin_debug_lease()
	gp.begin_debug_lease()
	root.size = Vector2i(1280,720)
	var boot := (load(ProjectSettings.get_setting("application/run/main_scene")) as PackedScene).instantiate()
	root.add_child(boot)
	boot.queue_free()
	await process_frame
	if not folder.is_empty():
		DirAccess.make_dir_recursive_absolute(folder)
	var contact := Image.create_empty(1600,600,false,Image.FORMAT_RGBA8)
	for index in 3:
		session.selected_character = index
		session.selected_mode = 0
		session.selected_map_id = &"desert_dunes"
		var arena: Node = load("res://scenes/run/arena.tscn").instantiate()
		arena.travel_fade_seconds = 0.0
		for property in ["upgrade_seed","loot_seed","spawn_seed","boss_seed","oasis_seed","area_seed","mutation_seed"]:
			arena.set(property,7501)
		change_scene_to_node(arena)
		for n in 6:
			await process_frame
		arena.director.spawning_enabled = false
		arena.run_state.immunity_remaining = 1.0e6
		arena.combat.clear_transient_actors(null)
		await physics_frame
		var hero: Node3D = arena.player
		var view: Node3D = hero.weapon_look_view
		var camera := hero.get_viewport().get_camera_3d()
		if index == 0:
			var site := Site.new()
			site.configure(2.4,60,8,2)
			arena.add_child(site)
			site.global_position = hero.global_position + Vector3.RIGHT * 6
			site.set_progress(0.35)
			site.advance(0.1)
			verify(site._water_material.albedo_texture == Site.SURFACE,"oasis texture")
			verify(site._decor.find_children("*","Sprite3D",false,false).size()==5,"two palms and three rocks")
			await RenderingServer.frame_post_draw
			if not folder.is_empty():
				root.get_texture().get_image().save_png(folder.path_join("Oasis.png"))
			site.queue_free()
		for i in 8:
			var aim := Vector3.RIGHT.rotated(Vector3.UP,PI*i/4.0)
			var move: StringName = [&"move_forward",&"move_left",&"move_back",&"move_right"][i%4]
			gi._on_pad_activity(4)
			hero.stick_aim_direction = aim
			var from := hero.global_position
			Input.action_press(move)
			for n in 3:
				await physics_frame
			var label := "%d heading %d" % [index,i]
			verify(hero.global_position.distance_to(from)>0.01,label+" moving")
			verify(hero.current_aim_direction.dot(aim)>0.995,label+" aim")
			var before: int = view.attacks_started
			hero.shot_cooldown = 0.0
			hero._perform_attack(aim)
			verify(view.attacks_started == before+1,label+" real attack")
			for n in 5:
				await physics_frame
				verify(view.global_transform.is_finite() and view.is_visible_in_tree(),label+" visible")
				if index != 1:
					var held: Sprite2D = view.held
					verify(held.visible and held.position.distance_to(view.grip_marker.global_position)<0.8,label+" grip")
					var muzzle: Vector3 = hero.visual_muzzle(aim,Vector3.INF)
					var axis: Basis = view.camera_axes()
					var barrel: Vector3 = muzzle-view.swing_node.global_position
					var projected := Vector2(barrel.dot(axis.x),-barrel.dot(axis.y))
					verify(muzzle.is_finite() and projected.distance_to(view.projected_tip)<0.001,label+" muzzle")
				else:
					verify(view.global_basis.determinant()>0 and not view.flip_v,label+" blade winding")
			await RenderingServer.frame_post_draw
			var image := root.get_texture().get_image()
			image.convert(Image.FORMAT_RGBA8)
			var center := Vector2i(camera.unproject_position(hero.global_position+Vector3.UP))
			contact.blit_rect(image,Rect2i(center-Vector2i(100,100),Vector2i(200,200)),Vector2i(i,index)*200)
			Input.action_release(move)
			for n in 12:
				await physics_frame
	if not folder.is_empty():
		contact.save_png(folder.path_join("Combat.png"))
	gp.end_debug_lease()
	gi.end_debug_lease()
	print("ARENA DIRECTIONS checks=",checks," failures=",failures)
	quit(0 if failures==0 else 1)

