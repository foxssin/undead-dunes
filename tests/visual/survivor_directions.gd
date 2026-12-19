extends SceneTree
# Independent view-space checks against the actual player scene and supplied textures.
var out := ""
var checks := 0
var failures := 0

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
	if not out.is_empty():
		DirAccess.make_dir_recursive_absolute(out)
	call_deferred("run")

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		print("FAIL: ",what)
		failures += 1

func snap(label: String) -> Image:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if label != "":
		check(image.save_png(out.path_join(label+".png")) == OK,label)
	return image

func run() -> void:
	var progress := root.get_node("GameProgress")
	var session := root.get_node("RunSession")
	progress.begin_debug_lease()
	var selected: int = session.get("selected_character")
	root.size = Vector2i(1280, 720)
	var stage := Node3D.new()
	root.add_child(stage)
	var camera := Camera3D.new()
	stage.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 9.0
	camera.position = Vector3(0, 17, 11.2)
	camera.look_at(Vector3(0, 1, 0))
	camera.current = true
	var light := DirectionalLight3D.new()
	stage.add_child(light)
	light.rotation_degrees = Vector3(-55, -25, 0)
	light.light_energy = 1.8
	var scene := load("res://scenes/player/player.tscn") as PackedScene
	var actors: Array = []
	var looks: Array[Node3D] = []
	var ids := {"gunslinger":"pistol","scattergunner":"shotgun","desert_reaper":"scythe"}
	for index in range(3):
		session.set("selected_character",index)
		var hero = scene.instantiate()
		stage.add_child(hero)
		hero.set_physics_process(false)
		hero.position = Vector3(float(index-1)*3.8,0,0)
		actors.append(hero)
		var weapon: String = ids[String(hero.character.id)]
		var source := load("res://assets/sprites/weapons/"+weapon+"_frames.tres") as SpriteFrames
		var cell := Vector2(96, 56)
		var size := Vector2(768, 56)
		if weapon == "scythe":
			source = preload("res://scripts/presentation/actors/scythe_art.gd").DEFAULT
			cell = Vector2(52, 32)
			size = Vector2(416, 128)
		check(source.get_frame_count(&"attack")==7 and source.get_frame_count(&"idle")==1,weapon+" eight frames")
		for j in range(7):
			var tex := source.get_frame_texture(&"attack",j) as AtlasTexture
			check(tex!=null and tex.region==Rect2(Vector2(cell.x * (j+1), 0), cell) and tex.atlas.get_size()==size,weapon+" cell "+str(j))
		var found: Array[Node3D] = []
		for obj in hero.find_children("*","AnimatedSprite3D",true,false):
			if obj.sprite_frames == source:
				found.append(obj as Node3D)
		check(found.size()==1,weapon+" exactly one sheet")
		if found.size()==1:
			looks.append(found[0])
	var result := Image.create(1600, 900,false,Image.FORMAT_RGBA8)
	result.fill(Color("#48415a"))
	for i in 8:
		var aim := Vector3.RIGHT.rotated(Vector3.UP,PI*i/4.0)
		for hero in actors:
			hero._rest_weapon_look()
			hero.weapon_pivot.look_at(hero.weapon_pivot.global_position+aim,Vector3.UP)
			hero.current_aim_direction=aim
			hero._update_sprite_animation(aim,aim)
			hero._update_custom_visual(1.0/60.0,aim,aim)
			if hero.character.id in [&"gunslinger", &"scattergunner"]:
				hero.visual_binding.model.snap_shot(aim)
			hero.weapon_look_view._advance_carry(1.2)
			hero.weapon_look_view.sync_pose()
		for j in 4:await process_frame
		var shown := await snap("")
		shown.convert(Image.FORMAT_RGBA8)
		var scale := shown.get_height()/camera.size
		for k in 3:
			var hero=actors[k]
			var center := camera.unproject_position(hero.global_position+Vector3.UP*1.1)
			center.x = shown.get_width()*0.5+hero.position.x*scale
			var half:=Vector2i(int(scale*1.9),int(scale*2.35))
			var cell:=shown.get_region(Rect2i(Vector2i(center)-half,half*2))
			cell.resize(200,248,Image.INTERPOLATE_NEAREST)
			result.blit_rect(cell,Rect2i(0,0,200,248),Vector2i(i*200,300*k))
			var view=hero.weapon_look_view
			if view.sidearm_sprite != null:
				var cell_width := 64 if view.is_shotgun else 32
				check(view.sidearm_sprite.visible and view.sidearm_sprite.region_rect.position.x == cell_width * ((i + 2) % 8), "firearm direction")
				check(view.muzzle_point(aim, Vector3.INF).is_finite(), "firearm muzzle")
			if view.held!=null:
				check(view.held.visible and view.held.position.distance_to(view.grip_marker.global_position)<0.8,"grip")
				check(view.held.texture!=null and view.projected_tip.length()>0.2,"muzzle")
	var reaper=actors[1]
	var blade=reaper.weapon_look_view
	for i in 8:
		var aim := Vector3.RIGHT.rotated(Vector3.UP,PI*i/4.0)
		reaper.weapon_pivot.look_at(reaper.weapon_pivot.global_position+aim,Vector3.UP)
		reaper.current_aim_direction=aim
		reaper._update_custom_visual(1.0/60.0,aim,aim)
		for hand in 2:
			reaper.weapon_mesh.rotation=Vector3(0,0.87 if hand == 0 else -0.87,PI*hand)
			var previous:=Basis.IDENTITY
			for part in 21:
				blade.carry=1.0-part/20.0
				blade.sync_pose()
				var now:Basis=blade.global_basis.orthonormalized()
				check(not blade.flip_v and now.determinant()>0.99, "consistent edge")
				if part>0:
					var angle:=now.get_rotation_quaternion().angle_to(previous.get_rotation_quaternion())
					check(angle<0.25,"continuous carry blend "+str(angle))
				previous=now
	for view in looks:
		if view.get("held")!=null:
			view.hide()
			check(not view.get("held").visible,"conceal")
			view.show()
			check(view.get("held").visible,"restore")
	if not out.is_empty():
		result.save_png(out.path_join("directions.png"))
	print("ALL POSES checks=",checks," failures=",failures)
	session.set("selected_character", selected)
	progress.end_debug_lease()
	quit(failures)
