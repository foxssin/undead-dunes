extends SceneTree
## Renderer test. Exercise real equipment and swings under a temporary profile.
const Book := preload("res://data/progression/cosmetics.tres")
const Scythes := preload("res://scripts/presentation/actors/scythe_art.gd")
const Motion := preload("res://scripts/presentation/actors/desert_reaper_motion.gd")
const OUTFITS := [&"", &"reaper_linen", &"reaper_twilight", &"reaper_regent"]
const WEAPONS := [&"", &"reaper_flint", &"reaper_mirror", &"reaper_eclipse"]
const ID := &"desert_reaper"
var checks := 0
var failures := 0
var camera := Camera3D.new()


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		printerr("FAIL: ", label)
		failures += 1


func check_hand(actor: Node3D, model: Motion, sector: int) -> void:
	var blade := actor.get("weapon_look_view") as AnimatedSprite3D
	var wrist := model.cell_point(Motion.grip(sector, model.pose))
	var error := camera.unproject_position(wrist).distance_to(camera.unproject_position(blade.global_position))
	check(error < 0.1 and blade.is_visible_in_tree() and not blade.flip_v,
		"grip error %.3f sector %d pose %d" % [error, sector, model.pose])


func run() -> void:
	var out := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
	var contact := Image.create(1280, 1152, false, Image.FORMAT_RGBA8)
	root.size = Vector2i(1280, 720)
	var service := root.get_node("GameProgress")
	var session := root.get_node("RunSession")
	service.begin_debug_lease()
	var original: int = session.selected_character
	session.selected_character = 1
	var profile: ProfileData = service.profile
	for item in Book.entries:
		if item.character == ID:
			profile.add_to_set(Book.PURCHASES, item.id)
			profile.grant_achievement(item.condition)
	profile.add_to_set(ProgressMetrics.SURVIVAL_VICTORY_CHARACTERS, ID)
	for map in [&"desert_dunes", &"necropolis"]:
		profile.add_to_set(ProgressMetrics.SURVIVAL15_MAPS, StringName("desert_reaper.%s" % map))
	root.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 7
	camera.position = Vector3(0, 17, 11)
	camera.look_at(Vector3.UP)
	camera.current = true
	var scene := load("res://scenes/player/player.tscn") as PackedScene
	for outfit in 4:
		check(Book.select(profile, ID, "outfit", OUTFITS[outfit]), "outfit")
		for weapon in 4:
			check(Book.select(profile, ID, "weapon", WEAPONS[weapon]), "scythe")
			var hero = scene.instantiate()
			root.add_child(hero)
			hero.set_physics_process(false)
			hero.aim_indicator.hide()
			var model := hero.visual_binding.model as Motion
			var blade = hero.weapon_look_view
			var frames := Scythes.frames_for(WEAPONS[weapon])
			var item := Book.find(WEAPONS[weapon])
			check(model.outfit == outfit and blade.sprite_frames == frames, "outfit and blade")
			check(hero.ultimate_accent(&"titan_scythe") == (item.tint if item != null else Color.WHITE), "blade palette")
			check(blade.look.grip == Scythes.GRIP and blade.pixel_size == model.upper.pixel_size
					and is_equal_approx(blade.look.head_reach(), 1.55), "scale and mount")
			# Tilt the shaft through the camera plane and verify that the
			# perpendicular profile covers the exact same projected grip.
			var profile_side := blade.get_node("HaftProfile") as Sprite3D
			blade.carry = 0.0
			hero.weapon_pivot.look_at(hero.weapon_pivot.global_position + Vector3.RIGHT)
			var covered := false
			for degree in range(0, 180, 5):
				hero.weapon_mesh.rotation.z = deg_to_rad(degree)
				blade.sync_pose()
				if absf(blade.global_basis.z.dot(camera.global_basis.z)) < 0.05:
					covered = profile_side.is_visible_in_tree() and profile_side.global_position.is_equal_approx(blade.global_position)
			check(covered, "edge-on shaft stays at the wrist")
			for sector in 8:
				var aim := Vector3.BACK.rotated(Vector3.UP, PI * sector / 4.0)
				hero.weapon_pivot.look_at(hero.weapon_pivot.global_position + aim)
				hero._rest_weapon_look()
				model.advance_motion(0.04, Vector3.ZERO, aim, false, &"idle")
				blade._advance_carry(1.0)
				blade.sync_pose()
				check(model.facing == sector and blade.carry == 1.0 and not profile_side.visible, "shoulder")
				check_hand(hero, model, sector)
				if sector == 0:
					await process_frame
					await RenderingServer.frame_post_draw
					var image := root.get_texture().get_image()
					var rect := Rect2i(Vector2i(image.get_size() * 0.5) - Vector2i(134, 184), Vector2i(320, 288))
					var shown := image.get_region(rect)
					shown.convert(Image.FORMAT_RGBA8)
					contact.blit_rect(shown, Rect2i(0, 0, 320, 288), Vector2i(320 * weapon, 288 * outfit))
					blade.hide()
					await process_frame
					await RenderingServer.frame_post_draw
					var hidden := root.get_texture().get_image().get_region(rect)
					hidden.convert(Image.FORMAT_RGBA8)
					check(hidden.get_data() != shown.get_data(), "visible crescent")
					blade.show()
				for hand in 2:
					hero._perform_attack(aim)
					blade.sync_pose()
					check(blade.backhand == (hand == 1) and blade.animation == &"attack"
							and model.pose == (18 if hand == 0 else 20), "alternating strike")
					check_hand(hero, model, sector)
					model.advance_motion(0.09, -aim, aim, true, &"attack")
					blade.sync_pose()
					check(model.pose == 19 and model.facing == sector, "locked aim while retreating")
					check_hand(hero, model, sector)
					model.advance_motion(0.08, -aim, aim, true, &"attack")
					blade.sync_pose()
					check(model.pose == (20 if hand == 0 else 18), "follow-through")
					check_hand(hero, model, sector)
			hero.free()
	if not out.is_empty():
		DirAccess.make_dir_recursive_absolute(out)
		check(contact.save_png(out.path_join("Desert-Reaper-Loadouts.png")) == OK, "contact sheet")
	session.selected_character = original
	service.end_debug_lease()
	print("REAPER LOADOUTS checks=", checks, " failures=", failures)
	quit(1 if failures else 0)
