extends SceneTree

const Book := preload("res://data/progression/cosmetics.tres")
const Hero := preload("res://data/characters/gunslinger.tres")
var out := ""
var checks := 0
var failures := 0


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
	call_deferred("run")


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		printerr("FAIL: ", label)
		failures += 1


func capture(label: String) -> void:
	for frame in 4:
		await RenderingServer.frame_post_draw
	if not out.is_empty():
		root.get_texture().get_image().save_png(out.path_join(label + ".png"))


func run() -> void:
	root.size = Vector2i(1280, 720)
	var service := root.get_node("GameProgress")
	service.begin_debug_lease()
	var review = load("res://scenes/debug/gunslinger_review.tscn").instantiate()
	root.add_child(review)
	review.autoplay = false
	for i in 8:
		review.turn_to(i)
		check(review.get_node("Reference").facing == i, "rig sector")
		for path in ["Medium/Sprite", "Coarse/Sprite"]:
			var sample := review.get_node(path) as Sprite3D
			check(sample.frame == i and not sample.flip_h, "independent sector")
		await capture("direction%d" % i)
	review.turn_to(0)
	review.get_node("Camera").size = 18.0
	await capture("play_scale")
	review.queue_free()
	await process_frame
	var session := root.get_node("RunSession")
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	var profile: ProfileData = service.get_profile()
	profile.add_to_set(Book.PURCHASES, &"gun_trail")
	profile.grant_achievement(Book.find(&"gun_hunter").condition)
	for map in [&"desert_dunes", &"necropolis"]:
		profile.add_to_set(ProgressMetrics.SURVIVAL15_MAPS, StringName("gunslinger.%s" % map))
	for skin in [&"", &"gun_trail", &"gun_hunter", &"gun_sunset"]:
		check(Book.select(profile, Hero.id, "outfit", skin), "equip outfit")
		var arena = load("res://scenes/run/arena.tscn").instantiate()
		arena.travel_fade_seconds = 0.0
		root.add_child(arena)
		current_scene = arena
		await capture("hud_" + String(skin))
		var portrait := arena.hud.get_node("%Portrait") as TextureRect
		var art := Hero.portrait if skin == &"" else Book.find(skin).portrait
		check(portrait.is_visible_in_tree() and portrait.texture == art, "active HUD outfit")
		check(not portrait.get_global_rect().intersects(arena.hud.character_label.get_global_rect()), "HUD header")
		arena.queue_free()
		await process_frame
	service.end_debug_lease()
	print("GUNSLINGER REVIEW checks=", checks, " failures=", failures)
	quit(failures)
