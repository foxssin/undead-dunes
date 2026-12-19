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
		if failures < 10:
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
			for sample in 24:
				var facing := sample % 8
				var offset: float = [0.0, 22.49, -22.49][floori(sample / 8.0)]
				var aim := Vector3.BACK.rotated(Vector3.UP, PI * facing / 4.0 + deg_to_rad(offset))
				bullet.direction = aim
				hero.weapon_pivot.look_at(hero.weapon_pivot.global_position + aim)
				model.snap_shot(aim)
				view.sync_pose()
				var sheet = Shotgun if scatter else Art
				var tip: Vector3 = hero.visual_muzzle(aim, Vector3.INF)
				check(model.facing == facing and model.pose == 19, "snap")
				check(view.sidearm_sprite.visible and view.sidearm_sprite.region_rect == sheet.cell(weapon, facing, 1), "kick cell")
				var expected := socket(view.sidearm_sprite, sheet.tip(weapon, facing, 19))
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
					var axes := batch.get_instance_transform(i).basis
					var angle := (facing - 2) * PI / 4.0
					var axis := axes.x.normalized() * cos(angle) + axes.y.normalized() * sin(angle)
					var screen_aim := aim.slide(camera.global_basis.z).normalized()
					check(axis.dot(screen_aim) > 0.99999, "continuous FX direction")
				if sample == 2:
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
			if outfit == 0:
				sweep(hero, model, weapon, camera, fx, bullet)
				if weapon == 0:
					check_tracking(hero, model, camera)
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



func socket(sprite: Sprite3D, pixel: Vector2) -> Vector3:
	return sprite.to_global(Vector3(pixel.x, -pixel.y, 0) * sprite.pixel_size)


func sweep(hero, model: Motion, weapon: int, camera: Camera3D, fx, bullet) -> void:
	var sheet = Shotgun if scatter else Art
	var view = hero.weapon_look_view
	var sprite: Sprite3D = view.sidearm_sprite
	var eye: Vector3 = hero.global_position + Vector3.UP * 0.9
	var origin := camera.unproject_position(eye)
	for sample in 376:
		var degrees := float(sample)
		if sample >= 360:
			degrees = floorf((sample - 360) / 2.0) * 45.0 + (22.49 if sample % 2 == 0 else 22.51)
		var heading := Vector3.BACK.rotated(Vector3.UP, deg_to_rad(degrees))
		var screen := Vector2(heading.x, heading.z)
		var stick: Vector3 = hero.screen_to_world_direction(screen)
		var target := camera.unproject_position(eye + heading * 3.0)
		check((camera.unproject_position(eye + stick) - origin).normalized().dot(screen) > 0.999999, "stick projection")
		for mouse in [false, true]:
			model.cursor_target = Vector3.INF
			var aim: Vector3 = hero._get_aim_direction(target) if mouse else stick
			model.advance_motion(0.1, Vector3.RIGHT, aim, true, &"attack")
			model.snap_shot(aim)
			for phase in 3:
				if phase > 0:
					model.advance_motion(model.recoil_frame_seconds * 1.1, Vector3.RIGHT, aim, true, &"attack")
				view.sync_pose()
				var tip := camera.unproject_position(socket(sprite, sheet.tip(weapon, model.facing, model.pose)))
				var rear := camera.unproject_position(socket(sprite, sheet.SOCKETS.breech))
				var barrel := (tip - rear).normalized()
				var hand := model.cell_point(sheet.grip(model.facing, model.pose))
				check(camera.unproject_position(sprite.global_position).distance_to(camera.unproject_position(hand)) < 0.01, "grip")
				check(camera.unproject_position(hero.visual_muzzle(aim, Vector3.INF)).distance_to(tip) < 0.01, "live tip")
				if mouse:
					if phase == 0 and sample >= 360:
						check_flight(hero, camera, fx, bullet, aim, tip, target)
					check(absf((target - tip).cross(barrel)) < 0.03 and (target - tip).dot(barrel) > 0, "barrel through cursor")
				else:
					check(barrel.dot(screen) > 0.999999, "barrel follows stick")



func check_flight(hero, camera: Camera3D, fx, bullet, aim: Vector3, tip: Vector2, target: Vector2) -> void:
	var start: Vector3 = hero.projectile_muzzle(hero.global_position + Vector3.UP * 0.9, aim)
	bullet.global_position = start
	bullet.direction = aim
	fx.clear()
	if scatter:
		fx.spawn_muzzle(start, aim, ScatterArt.MUZZLE_PRIMARY)
	else:
		fx.spawn_muzzle(start, aim, null)
	fx.refresh()
	var batch: MultiMesh = fx.view_node().multimesh
	for i in 2:
		var transform := batch.get_instance_transform(i)
		var row := roundi(batch.get_instance_custom_data(i).r * 8)
		var angle := (row - 2) * PI / 4.0
		var axis := transform.basis.x.normalized() * cos(angle) + transform.basis.y.normalized() * sin(angle)
		var screen := camera.unproject_position(transform.origin)
		check(screen.distance_to(tip) < 0.1, "mouse launch position")
		check((camera.unproject_position(transform.origin + axis) - screen).normalized().dot((target - tip).normalized()) > 0.99999, "mouse launch axis")
	var end: Vector3 = hero.visual_binding.model.cursor_target
	for fraction in [0.25, 0.5, 0.75, 1.0]:
		bullet.global_position = start.lerp(end, fraction)
		fx.refresh()
		var actual := camera.unproject_position(batch.get_instance_transform(0).origin)
		check(actual.distance_to(tip.lerp(target, fraction)) < 0.1, "shot follows sight line")



func check_tracking(hero, model: Motion, camera: Camera3D) -> void:
	# In the arena the camera is parented to Player. A sideways step must
	# not leave the cursor target at the previous world position.
	var start: Vector3 = hero.position
	camera.reparent(hero)
	Input.action_press(&"move_right")
	hero._physics_process(1.0 / 60.0)
	Input.action_release(&"move_right")
	check(hero.position.x > start.x, "lateral movement")
	check(model.cursor_target.is_finite() and camera.unproject_position(model.cursor_target).distance_to(root.get_mouse_position()) < 0.05, "follow camera")
	hero.position = start
	camera.reparent(root)
