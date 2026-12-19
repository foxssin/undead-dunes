extends SceneTree

# The CPU atlas is identical for both batches. Only a rendered check catches
# a signed UV silently switching to an unbound white sampler.
const Art := preload("res://scripts/presentation/weapon_death_art.gd")
const Sheet := preload("res://assets/sprites/zombies/death.tres")
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		printerr("A rendering device is required for the death and carrier checks.")
		quit(2)
		return
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = Vector2i(640, 480)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 6.0
	root.add_child(camera)
	camera.position = Vector3.BACK * 15.0
	var fx := load("res://scripts/presentation/weapon_death_fx.gd").new() as Node3D
	root.add_child(fx)
	fx.call("setup", null)
	fx.set_process(false)
	check(fx.call("register_death_art", Sheet) == 1, "registered death sheet")
	var sheet: Variant = fx.get("_sheets")[0]
	var batch := (sheet.view as MultiMeshInstance3D).multimesh
	batch.visible_instance_count = 2
	var atlas := Sheet.atlas.get_image()
	for kind in [Art.Kind.BODY, Art.Kind.STUMP, Art.Kind.TOP_HALF, Art.Kind.BOTTOM_HALF]:
		var source := Rect2i()
		for side in [Art.SIDE_RIGHT, Art.SIDE_LEFT]:
			var entry: Array = fx.call("_sheet_cell", sheet, kind, side, 1, 3)
			source = entry[0]
			entry[1] = Vector2(source.size) * 0.5
			fx.call("_write", batch, side, entry, Vector3.RIGHT * (-1.6 if side == 0 else 1.6),
				false, Vector3.ZERO, Vector3.RIGHT, Vector3.UP, Vector3.BACK, Transform3D.IDENTITY, Sheet.pixel_size)
		await process_frame
		await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		var background := frame.get_pixel(4, 4)
		var mismatch := 0
		var opaque := 0
		# 640 x 480 at 6 m = four screen pixels per texel. Compare the
		# central pixels of each texel, reflected across the viewport.
		var first := Vector2i(192, 240) - source.size * 2 + Vector2i(2, 2)
		for y in source.size.y:
			for x in source.size.x:
				var p := Vector2i(x, y)
				var sample := first + p * 4
				var a := frame.get_pixelv(sample)
				var b := frame.get_pixel(frame.get_width() - 1 - sample.x, sample.y)
				var solid := atlas.get_pixelv(source.position + p).a > 0.5
				opaque += int(solid)
				mismatch += int(a != b or (a == background) == solid)
		check(opaque > 0 and mismatch == 0, "death kind %d mismatches %d" % [kind, mismatch])
	fx.free()
	camera.position = Vector3(0, 16, 11) + Vector3.UP * 3.3
	camera.look_at(Vector3.UP * 3.3)
	for lethal in [false, true]:
		var tank := load("res://scenes/enemies/enemy.tscn").instantiate() as Node3D
		tank.set("definition", load("res://data/enemies/tank.tres"))
		tank.call("configure_spawn", 1.0, false, -1, 21)
		tank.call("configure_cure_carrier", 1.5)
		root.add_child(tank)
		tank.set_physics_process(false)
		var marker := tank.get_node("CureBeacon") as Sprite3D
		var body := (tank.get("_heavy_motion") as Node3D).get_node("Body") as Sprite3D
		check(marker.texture == preload("res://assets/sprites/drops/rescue.tres") and
			is_equal_approx(marker.pixel_size, body.pixel_size), "pickup texture at native scale")
		var base := marker.offset.y
		var top := body.offset.y + body.texture.get_height() * 0.5 / body.vframes
		check(base - marker.texture.get_height() * 0.5 > top, "vial clears the entire animation cell")
		for i in 12:
			await process_frame
		check(marker.offset.y > base, "vial floats")
		paused = true
		var frozen := marker.offset
		for i in 5:
			await process_frame
		check(marker.offset == frozen, "vial pauses")
		paused = false
		if lethal:
			tank.call("take_hit", 100000.0)
		else:
			tank.call("release_cure_carrier")
		check(not marker.visible and tank.get("is_cure_carrier") == lethal, "cleanup preserves drop eligibility")
		tank.free()
	print("DEATH MIRROR AND CARRIER failures=", failures)
	quit(int(failures != 0))
