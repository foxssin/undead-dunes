extends SceneTree

# Offline animation export. The game only references the resulting atlases.
const Rig = preload("res://scripts/presentation/actors/zombie_rig_2d.gd")
const W := 192
const H := 176
var panel: SubViewport
var directory: String
var failures := 0

const DIRECTIONS := ["south_north", "southeast_northwest", "east_west", "northeast_southwest"]


func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--out="):
			directory = argument.trim_prefix("--out=").replace("\\", "/").simplify_path()
	if not directory.is_absolute_path() or directory.contains("://") or DisplayServer.get_name() == "headless":
		push_error("Run with a renderer and -- --out=<absolute output folder>")
		quit(1)
		return
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		quit(1)
		return
	_export.call_deferred()


func _export() -> void:
	for pair in 4:
		var sheet := Image.create(2688, 2816, false, Image.FORMAT_RGBA8)
		for half in 2:
			var page: Image = await _render(pair + half * 4)
			page.resize(2688, 1408, Image.INTERPOLATE_NEAREST)
			sheet.blit_rect(page, Rect2i(0, 0, 2688, 1408), Vector2i(0, half * 1408))
		var raw := sheet.get_data()
		for k in range(3, raw.size(), 4):
			if raw[k] != 0 and raw[k] != 255:
				raw[k] = 255 if raw[k] >= 128 else 0
		sheet.set_data(2688, 2816, false, Image.FORMAT_RGBA8, raw)
		var filename: String = "motion_" + DIRECTIONS[pair] + ".png"
		if sheet.save_png(directory.path_join(filename)) != OK:
			failures += 1
	print("ZOMBIE EXPORT frames=3584 failures=", failures)
	quit(0 if failures == 0 else 1)


func _render(facing: int) -> Image:
	panel = SubViewport.new()
	panel.size = Vector2i(W * 28, H * 16)
	panel.disable_3d = true
	panel.transparent_bg = true
	panel.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	panel.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(panel)
	for row in 16:
		for col in 28:
			var model := Rig.new()
			model.runner = row >= 8
			model.western_pose = facing > 4
			model.direction = mini(facing, 8 - facing)
			model.variant = row % 4
			model.alternate_head = bool(row & 4)
			panel.add_child(model)
			model.position = Vector2(col * W + 96, row * H + 172)
			model.set_process(false)
			var clip := &"idle" if col < 4 else (&"move" if col < 12 else &"attack")
			if col >= 20:
				clip = &"move_attack"
			model.pose(clip, float(col) / 4.0 if col < 4 else float((col - 4) % 8) / 8.0)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := panel.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	for row in 16:
		for col in 28:
			var box := image.get_region(Rect2i(col * W, row * H, W, H)).get_used_rect()
			if box.size.x < 5 or box.size.y < 5 or box.position.x == 0 or box.end.x == W or box.position.y == 0 or box.end.y == H:
				print("Check heading ", facing, " row ", row, " column ", col, " ", box)
				failures += 1
	panel.queue_free()
	await process_frame
	return image
