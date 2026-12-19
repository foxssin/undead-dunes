extends SceneTree

# Contact sheet at the arena's camera angle, zoomed in for shadow inspection.
const Rock := preload("res://scenes/environment/field_rock.tscn")
const FloorTile := preload("res://scenes/areas/desert_tile.tscn")


func _initialize() -> void:
	call_deferred("capture")


func capture() -> void:
	var folder := OS.get_cmdline_user_args()[0].trim_prefix("--out=")
	root.size = Vector2i(1280, 720)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 4.5
	camera.position = Vector3(0, 16, 11.2)
	camera.rotation_degrees.x = -55.0
	root.add_child(camera)
	root.add_child(FloorTile.instantiate())
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 30, 0)
	root.add_child(sun)
	var rocks: Array[Sprite3D] = []
	for i in 8:
		var rock := Rock.instantiate() as Sprite3D
		rock.position = Vector3(float(i % 4) * 1.9 - 2.85, 0, -0.8 if i < 4 else 1.35)
		rock.frame = i
		root.add_child(rock)
		rocks.append(rock)
	for i in 5:
		await process_frame
	await RenderingServer.frame_post_draw
	var shaded := root.get_texture().get_image()
	var ok := shaded.save_png(folder.path_join("Field-Rocks.png")) == OK
	for rock in rocks:
		rock.get_node("GroundShadow").hide()
	await process_frame
	await RenderingServer.frame_post_draw
	var bare := root.get_texture().get_image()
	for rock in rocks:
		var base := Vector2i(camera.unproject_position(rock.global_position))
		var pixels := 0
		for x in range(base.x - 100, base.x + 100):
			for y in range(base.y, base.y + 85):
				if shaded.get_pixel(x, y).v < bare.get_pixel(x, y).v - 0.03:
					pixels += 1
		if pixels < 80:
			printerr("FAIL: missing visible shadow on frame ", rock.frame)
			ok = false
	print("FIELD ROCKS shadows=", rocks.size(), " ok=", ok)
	quit(0 if ok else 1)
