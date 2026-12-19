extends SceneTree
## Use a real renderer. Exercise profile selection, player, live atlas and the
## shot batch together, without touching the actual profile or unlocking skins.
const Book := preload("res://data/progression/cosmetics.tres")
const Art := preload("res://scripts/presentation/actors/sidearm_art.gd")
const Fx := preload("res://scripts/presentation/gunslinger_pixel_fx.gd")
const Shotgun := preload("res://scripts/presentation/actors/shotgun_art.gd")
const ScatterFx := preload("res://scripts/presentation/scattergunner_pixel_fx.gd")
const ScatterArt := preload("res://scripts/presentation/scattergunner_pixel_art.gd")
var scatter := false
const Motion := preload("res://scripts/presentation/actors/gunslinger_motion.gd")
const OUTFITS := [&"", &"gun_trail", &"gun_hunter", &"gun_sunset"]
const WEAPONS := [&"", &"gun_brass", &"gun_vulture", &"gun_noon"]
var checks := 0
var failures := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		printerr("FAIL: ", label)
		failures += 1


func run() -> void:
	var out := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
	var contact := Image.create(4 * 384, 4 * 288, false, Image.FORMAT_RGBA8)
	root.size = Vector2i(1280, 720)
	var service := root.get_node("GameProgress")
	var session := root.get_node("RunSession")
	service.begin_debug_lease()
	var original: int = session.selected_character
	session.selected_character = 2 if scatter else 0
	var character := &"scattergunner" if scatter else &"gunslinger"
	var outfits := [&"", &"scatter_convoy", &"scatter_cistern", &"scatter_bastion"] if scatter else OUTFITS
	var weapons := [&"", &"scatter_iron", &"scatter_burrow", &"scatter_thunder"] if scatter else WEAPONS
	var profile: ProfileData = service.profile
	for item in Book.entries:
		if item.character == character:
			profile.add_to_set(Book.PURCHASES, item.id)
			profile.grant_achievement(item.condition)
	profile.add_to_set(ProgressMetrics.SURVIVAL_VICTORY_CHARACTERS, character)
	for map in [&"desert_dunes", &"necropolis"]:
		profile.add_to_set(ProgressMetrics.SURVIVAL15_MAPS, StringName("%s.%s" % [character, map]))
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 7
	camera.position = Vector3(0, 17, 11)
	camera.look_at(Vector3.UP)
	camera.current = true
	var scene := load("res://scenes/player/player.tscn") as PackedScene
	var projectile := load("res://scenes/combat/bullet.tscn") as PackedScene
	for outfit in 4:
		check(Book.select(profile, character, "outfit", outfits[outfit]), "outfit")
		for weapon in 4:
			check(Book.select(profile, character, "weapon", weapons[weapon]), "weapon")
			var hero = scene.instantiate()
			root.add_child(hero)
			hero.set_physics_process(false)
			var model := hero.visual_binding.model as Motion
			var view = hero.weapon_look_view
			var fx: Variant
			if scatter:
				fx = ScatterFx.new()
			else:
				fx = Fx.new()
			root.add_child(fx)
			if scatter:
				fx.setup(hero, null)
			else:
				fx.setup(hero)
			var bullet = projectile.instantiate()
			root.add_child(bullet)
			bullet.set_physics_process(false)
			bullet.visible = false
			bullet.position = Vector3(0, 0.9, 0)
			check(model.shotgun == scatter and view.is_shotgun == scatter and model.outfit == outfit and view.sidearm_index == weapon, "equipped pair")
			check(fx.track_projectile(bullet), "track shot")
			for facing in 8:
				var aim := Vector3.BACK.rotated(Vector3.UP, PI * facing / 4.0)
				bullet.direction = aim
				hero.weapon_pivot.look_at(hero.weapon_pivot.global_position + aim)
				model.snap_shot(aim)
				view.sync_pose()
				var sheet = Shotgun if scatter else Art
				var tip: Vector3 = hero.visual_muzzle(aim, Vector3.INF)
				check(model.facing == facing and model.pose == 19, "snap")
				check(view.sidearm_sprite.visible and view.sidearm_sprite.region_rect == sheet.cell(weapon, facing, 1), "kick cell")
				var expected := model.cell_point(sheet.grip(facing, 19) + sheet.tip(weapon, facing, 19))
				check(camera.unproject_position(tip).distance_to(camera.unproject_position(expected)) < 0.01, "muzzle")
				check(hero.visual_muzzle(-aim, Vector3.INF) == Vector3.INF, "turn fallback")
				fx.clear()
				if scatter:
					fx.spawn_muzzle(bullet.position, aim, ScatterArt.MUZZLE_PRIMARY)
				else:
					fx.spawn_muzzle(bullet.position, aim, null)
				fx.refresh()
				var batch: MultiMesh = fx.view_node().multimesh
				check(batch.visible_instance_count == 2, "one bullet and flash")
				for i in 2:
					var uv := batch.get_instance_custom_data(i)
					var row := weapon * 9 + (6 if i == 0 else 3)
					check(uv.b < 0 and roundi(uv.r * 8) == facing and roundi(uv.g * (40 if scatter else 36)) == row, "weapon FX")
					var point := batch.get_instance_transform(i).origin
					check(camera.unproject_position(tip).distance_to(camera.unproject_position(point)) < 0.1, "shared origin")
				if facing == 2:
					# Scene visibility alone cannot detect an invisible weapon
					# inheriting alpha from a hidden parent sprite.
					await process_frame
					await RenderingServer.frame_post_draw
					var screen := root.get_texture().get_image()
					var rect := Rect2i(Vector2i(screen.get_size() * 0.5) - Vector2i(118, 204), Vector2i(384, 288))
					var capture := screen.get_region(rect)
					capture.convert(Image.FORMAT_RGBA8)
					contact.blit_rect(capture, Rect2i(0, 0, 384, 288), Vector2i(weapon * 384, outfit * 288))
					fx.hide()
					await process_frame
					await RenderingServer.frame_post_draw
					var armed := root.get_texture().get_image().get_region(rect)
					view.hide()
					await process_frame
					await RenderingServer.frame_post_draw
					var empty := root.get_texture().get_image().get_region(rect)
					var lit := armed.duplicate() as Image
					lit.convert(Image.FORMAT_RGBA8)
					check(lit.get_data() != capture.get_data(), "visible flash")
					check(armed.get_data() != empty.get_data(), "visible barrel")
					view.show()
					fx.show()
				model.holster()
				view.sync_pose()
				check(view.sidearm_sprite.visible == scatter, "carry or holster")
				if scatter:
					check(view.sidearm_sprite.region_rect == Shotgun.cell(weapon, facing, Shotgun.CARRY), "carry cell")
			hero.queue_free()
			fx.queue_free()
			bullet.queue_free()
			await process_frame
	if not out.is_empty():
		DirAccess.make_dir_recursive_absolute(out)
		check(contact.save_png(out.path_join("Scattergunner.png" if scatter else "Gunslinger.png")) == OK, "contact sheet")
	session.selected_character = original
	service.end_debug_lease()
	print(character, " LOADOUTS checks=", checks, " failures=", failures)
	quit(1 if failures else 0)
