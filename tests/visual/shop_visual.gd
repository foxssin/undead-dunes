extends SceneTree

var checks := 0
var failures := 0
var out := ""
var previous_locale := ""


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
	if not out.is_empty():
		DirAccess.make_dir_recursive_absolute(out)
	call_deferred("run")


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		print("FAIL: ", label)
		failures += 1


func capture(label: String) -> void:
	for frame in 3:
		await RenderingServer.frame_post_draw
	if not out.is_empty() and not label.is_empty():
		root.get_texture().get_image().save_png(out.path_join(label + ".png"))


func run() -> void:
	var service := root.get_node("GameProgress")
	service.begin_debug_lease()
	service.profile.economy.credit_coins(5200)
	var original: ProfileData = service.profile.duplicate_profile()
	root.size = Vector2i(1280, 720)
	previous_locale = TranslationServer.get_locale()
	TranslationServer.set_locale("de")
	var title = load("res://scenes/ui/menus/title_screen.tscn").instantiate()
	root.add_child(title)
	await capture("title")
	title.shop_button.pressed.emit()
	var shop = title.shop_screen
	check(shop.visible and shop.heroes.has_focus(), "menu focus")
	for character in 3:
		shop.heroes.select(shop.heroes.get_item_index(character))
		shop._rebuild()
		for slot in 2:
			shop.slots.select(slot)
			shop._rebuild()
			for i in 4:
				shop._select(i)
				await capture("shop%d%d%d" % [character, slot, i] if i == 2 else "")
				var hero := preload("res://scripts/characters/character_catalog.gd").get_definition(character) as CharacterDefinition
				var expected := hero.portrait if slot == 0 or i == 0 else (shop.items[i] as Resource).get("portrait") as Texture2D
				check(shop.get_node("%Portrait").texture == expected, "highlight only previews the outfit")
				check(shop.get_node("%Preview").texture.get_image().get_used_rect().has_area(), "preview")
				check(shop.get_node("Center/Panel").size.y < 720, "panel height")
			for f in [1, 2, 3, 0]:
				shop.filters.select(f)
				shop._rebuild()
				check(shop.items.size() == [4, 1, 1, 2][f], "filter")
	check(service.profile.equals(original), "preview keeps profile")
	var book := preload("res://data/progression/cosmetics.tres")
	var canvas := Image.create(672, 1536, false, Image.FORMAT_RGBA8)
	canvas.fill(Color("#292232"))
	for character in 3:
		shop.present(character)
		var history: ProfileData = service.profile.duplicate_profile()
		for item in book.entries:
			if item.character != shop.character:
				continue
			history.add_to_set(book.PURCHASES, item.id)
			history.grant_achievement(item.condition)
		history.add_to_set(ProgressMetrics.SURVIVAL_VICTORY_CHARACTERS, shop.character)
		for map in [&"desert_dunes", &"necropolis"]:
			history.add_to_set(ProgressMetrics.SURVIVAL15_MAPS, StringName("%s.%s" % [shop.character, map]))
		service.profile = history
		shop.slots.select(1)
		shop._rebuild()
		var outfits: Array = shop.items.duplicate()
		shop.slots.select(0)
		shop._rebuild()
		for row in 4:
			var id: StringName = &"" if row == 0 else outfits[row].id
			check(book.select(history, shop.character, "outfit", id), "mixed outfit")
			for col in 4:
				shop._select(col)
				await capture("")
				if shop.character in [&"gunslinger", &"scattergunner"]:
					check(shop.preview_body.frame_coords == Vector2i(18, row * 8 + shop.PREVIEW_FACING), "outfit row")
					check(shop.preview_body.modulate == Color.WHITE and shop.held.texture != null, "independent weapon")
					if shop.character == &"scattergunner":
						var art := preload("res://scripts/presentation/actors/shotgun_art.gd")
						check(shop.held.texture == art.ATLAS and shop.held.region_rect == art.cell(col, shop.PREVIEW_FACING, 0), "shotgun model")
				else:
					var scythes := preload("res://scripts/presentation/actors/scythe_art.gd")
					var blade_id: StringName = &"" if col == 0 else shop.items[col].id
					check(shop.preview_body.frame_coords == Vector2i(0, row * 8), "Reaper outfit row")
					check(shop.held.texture == scythes.frames_for(blade_id).get_frame_texture(&"idle", 0), "independent scythe")
				var sprite: Image = shop.get_node("%Preview").texture.get_image()
				sprite.convert(Image.FORMAT_RGBA8)
				check(sprite.get_used_rect().size.y > 55, "full preview")
				canvas.blend_rect(sprite, Rect2i(0, 0, 168, 128), Vector2i(col * 168, (row + 4 * character) * 128))
		service.profile = original.duplicate_profile()
	if out != "":
		canvas.save_png(out.path_join("Loadouts.png"))
	shop.present(0)
	shop._select(1)
	shop._apply()
	await process_frame
	check(shop.confirm.visible and shop.confirm.get_cancel_button().has_focus(), "cancel first")
	shop.confirm.hide()
	shop._cancel()
	check(service.profile.equals(original), "cancel")
	shop._apply()
	shop.confirm.hide()
	shop._purchase()
	check(service.profile.economy.coins == 4450, "paid once")
	shop._apply()
	check(service.cosmetic_tint(&"gunslinger", "weapon") != Color.WHITE, "equipped")
	var session := root.get_node("RunSession")
	var remembered: int = session.selected_character
	session.selected_character = 0
	var player = load("res://scenes/player/player.tscn").instantiate()
	root.add_child(player)
	var brass := book.find(&"gun_brass").tint
	check(player.weapon_look_view.sidearm_index == 1 and player.weapon_look_view.sidearm_sprite.texture != null, "held weapon")
	check(player.ultimate_accent(&"sun_lance").is_equal_approx(brass), "personal accent")
	check(preload("res://data/appearances/weapon_looks/pistol_look.tres").ultimate_accent == Color.WHITE, "shared asset stays neutral")
	player.queue_free()
	session.selected_character = remembered
	shop._close()
	check(title.shop_button.has_focus(), "focus returned")
	title.queue_free()
	await process_frame
	var select_menu = load("res://scenes/ui/menus/character_select.tscn").instantiate()
	root.add_child(select_menu)
	await capture("character")
	select_menu.shop_button.pressed.emit()
	await capture("character_shop")
	check(select_menu.shop_screen.visible, "character entry")
	var card: TextureRect = select_menu.card_by_id[0].get_node("MarginContainer/VBoxContainer/PortraitFrame/Portrait")
	var normal: Texture2D = card.texture
	service.profile.grant_achievement(book.find(&"gun_hunter").condition)
	check(book.select(service.profile, &"gunslinger", "outfit", &"gun_hunter"), "equip from card shop")
	select_menu.shop_screen._close()
	await capture("character_hunter")
	check(card.texture != normal and card.texture == book.find(&"gun_hunter").portrait, "refresh equipped card")
	check(select_menu.shop_button.has_focus(), "return to character")
	select_menu.queue_free()
	await process_frame
	TranslationServer.set_locale(previous_locale)
	service.end_debug_lease()
	print("SHOP VISUAL checks=", checks, " failures=", failures)
	quit(failures)
