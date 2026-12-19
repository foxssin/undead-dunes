extends ColorRect

signal closed

const Book := preload("res://data/progression/cosmetics.tres")
const Item := preload("res://scripts/progression/cosmetics/skin.gd")
const Characters := preload("res://scripts/characters/character_catalog.gd")
const ShotgunArt := preload("res://scripts/presentation/actors/shotgun_art.gd")
const SidearmArt := preload("res://scripts/presentation/actors/sidearm_art.gd")
const Motion := preload("res://scripts/presentation/actors/gunslinger_motion.gd")
const SHEETS := {
	&"gunslinger": preload("res://assets/sprites/gunslinger/motion.png"),
	&"scattergunner": preload("res://assets/sprites/scattergunner/motion.png"),
}
const PREVIEW_FACING := 1
const RIGS := {
	&"desert_reaper": preload("res://scenes/actors/visuals/desert_reaper_rig.tscn"),
}
const LOOKS := {
	&"gunslinger": preload("res://data/appearances/weapon_looks/pistol_look.tres"),
	&"desert_reaper": preload("res://data/appearances/weapon_looks/scythe_look.tres"),
	&"scattergunner": preload("res://data/appearances/weapon_looks/shotgun_look.tres"),
}
const RARITY := {"common": Color("#e6bc89"), "rare": Color("#80c8ff"),
	"epic": Color("#d3a6ff"), "legendary": Color("#ffcf57")}

@onready var heroes: OptionButton = %Character
@onready var slots: OptionButton = %Slot
@onready var filters: OptionButton = %Filter
@onready var choices: Array[Button] = [%Item0, %Item1, %Item2, %Item3]
@onready var apply: Button = %Apply
@onready var confirm: ConfirmationDialog = %Confirm

var character: StringName
var slot: String
var items: Array[Item] = []
var selected := 0
var quote: Dictionary
var rig: Node3D
var gun_body: Sprite2D
var held: Sprite2D


func _ready() -> void:
	for index in Characters.get_menu_order():
		heroes.add_item(Characters.get_definition(index).display_name, index)
	for key in ["shop.weapon", "shop.outfit"]:
		slots.add_item(key)
	for key in ["shop.all", "shop.owned", "shop.sale", "shop.earn"]:
		filters.add_item(key)
	for tab: OptionButton in [heroes, slots, filters]:
		tab.item_selected.connect(_rebuild)
	for i in choices.size():
		choices[i].pressed.connect(_select.bind(i))
		choices[i].focus_entered.connect(_select.bind(i))
	apply.pressed.connect(_apply)
	%Back.pressed.connect(_close)
	confirm.ok_button_text = "shop.buy"
	confirm.cancel_button_text = "shop.cancel"
	confirm.confirmed.connect(_purchase)
	confirm.canceled.connect(_cancel)


func present(index: int) -> void:
	heroes.select(maxi(0, heroes.get_item_index(index)))
	slots.select(0)
	filters.select(0)
	show()
	_rebuild()
	heroes.grab_focus()


func _unhandled_input(event: InputEvent) -> void:
	if visible and not confirm.visible and event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		_close()


func _close() -> void:
	hide()
	quote.clear()
	_clear_preview()
	GameAudio.play_sfx(&"ui_back")
	closed.emit()


func _rebuild(_index := 0) -> void:
	var profile := GameProgress.get_profile()
	var previous := character
	character = Characters.get_definition(heroes.get_selected_id()).id
	if previous != character or rig == null:
		_create_preview()
	slot = "weapon" if slots.selected == 0 else "outfit"
	var current := Book.equipped(profile, character, slot)
	items.clear()
	if filters.selected in [0, 1]:
		items.append(null)
	for entry in Book.entries:
		if entry.character != character or entry.slot != slot:
			continue
		var owned := Book.owned(profile, entry)
		if filters.selected == 1 and not owned:
			continue
		if filters.selected == 2 and (entry.source != "shop" or owned):
			continue
		if filters.selected == 3 and (entry.source == "shop" or owned):
			continue
		items.append(entry)
	for i in choices.size():
		var button := choices[i]
		button.visible = i < items.size()
		if not button.visible:
			continue
		var item := items[i]
		button.text = tr("shop.default") if item == null else LocText.tr_format("shop.name",
			{"name": tr("shop." + String(item.id)), "rarity": tr("shop." + item.rarity)})
		button.add_theme_color_override("font_color", RARITY[item.rarity] if item != null else Color.WHITE)
	%Wallet.text = LocText.tr_format("shop.balance", {"coins": LocText.number(profile.economy.coins)})
	_select(maxi(0, items.find(current)))


func _select(i: int) -> void:
	selected = i
	var profile := GameProgress.get_profile()
	var item: Item = items[i] if i < items.size() else null
	var weapon := Book.equipped(profile, character, "weapon")
	var outfit := Book.equipped(profile, character, "outfit")
	if not items.is_empty():
		if slot == "outfit":
			outfit = item
		else:
			weapon = item
	%Portrait.texture = Book.portrait_for(Characters.get_definition(heroes.get_selected_id()), outfit)
	if gun_body != null:
		var shotgun := character == &"scattergunner"
		var row := Motion.outfit_row(outfit.id, shotgun) if outfit != null else 0
		gun_body.frame_coords = Vector2i(Motion.AIM, row * 8 + PREVIEW_FACING)
		var weapon_id: StringName = weapon.id if weapon != null else &""
		if shotgun:
			ShotgunArt.preview(weapon_id, PREVIEW_FACING, Motion.AIM, held)
		else:
			SidearmArt.preview(weapon_id, PREVIEW_FACING, Motion.AIM, held)
	else:
		rig.call(&"set_outfit_tint", outfit.tint if outfit != null else Color.WHITE)
		held.modulate = weapon.tint if weapon != null else Color.WHITE
	for n in choices.size():
		choices[n].modulate = Color.WHITE if i == n else Color("#aea4ac")
	apply.disabled = true
	apply.text = "shop.unavailable"
	if items.is_empty():
		%Detail.text = tr("shop.empty")
		return
	var details := PackedStringArray()
	if item != null:
		details.append(_condition(item, profile))
		if item.placeholder:
			details.append(tr("shop.placeholder"))
		if item.source != "shop" and Book.owned(profile, item):
			details[0] = LocText.tr_format("shop.name", {"name": tr("shop.owned"), "rarity": details[0]})
	var owned := item == null or Book.owned(profile, item)
	if not GameProgress.is_character_available(character):
		apply.text = "shop.locked"
	elif Book.equipped(profile, character, slot) == item:
		apply.text = "shop.current"
	elif owned:
		apply.text = "shop.wear"
		apply.disabled = GameProgress.skill_tree_block_reason() != &""
	elif item.source == "shop":
		if not GameProgress.cosmetic_offer(item.id).is_empty():
			apply.text = "shop.buy"
			apply.disabled = false
		elif item.placeholder:
			apply.text = "shop.preview"
		if item.price > profile.economy.coins:
			details.append(LocText.tr_format("shop.missing", {"coins": LocText.number(item.price - profile.economy.coins)}))
	%Detail.text = "\n".join(details)


func _condition(item: Item, profile: ProfileData) -> String:
	if item.source == "shop":
		return tr("shop.owned") if Book.owned(profile, item) else LocText.tr_format("shop.price", {"coins": LocText.number(item.price)})
	if item.source == "achievement":
		var achievement := GameProgress.get_catalog().get_achievement(item.condition)
		if achievement == null:
			return tr("shop.unavailable")
		var progress := GameProgress.get_achievement_progress(item.condition)
		return LocText.tr_format("shop.achievement", {"name": tr(achievement.display_name),
			"value": progress.value, "goal": progress.goal}) + "\n" + tr(achievement.description)
	var hero := tr(Characters.get_definition(heroes.get_selected_id()).display_name)
	if item.condition == &"survival_win_as":
		return LocText.tr_format("shop.first", {"hero": hero})
	return LocText.tr_format("shop.both", {"hero": hero,
		"desert": int(Book.has_win(profile, character, &"desert_dunes")),
		"necro": int(Book.has_win(profile, character, &"necropolis"))})


func _apply() -> void:
	if apply.disabled or items.is_empty() or confirm.visible:
		return
	var item := items[selected]
	if item != null and not Book.owned(GameProgress.get_profile(), item):
		quote = GameProgress.cosmetic_offer(item.id)
		if quote.is_empty():
			_select(selected)
			return
		confirm.dialog_text = LocText.tr_format("shop.confirm", {"name": tr("shop." + String(item.id)),
			"price": LocText.number(quote.price), "before": LocText.number(quote.coins),
			"after": LocText.number(quote.coins - quote.price)})
		confirm.popup_centered()
		confirm.get_cancel_button().grab_focus()
		return
	if GameProgress.equip_cosmetic(character, slot, item.id if item != null else &""):
		_select(selected)
		choices[selected].grab_focus()
	else:
		%Detail.text = tr("shop.error")


func _purchase() -> void:
	var id := StringName(quote.get("id", &""))
	var ok := GameProgress.buy_cosmetic(quote)
	quote.clear()
	if ok:
		filters.select(0)
		_rebuild()
		_select(items.find(Book.find(id)))
		%Detail.text = tr("shop.purchased")
	else:
		%Detail.text = tr("shop.error")
	apply.grab_focus()


func _cancel() -> void:
	quote.clear()
	apply.grab_focus()


func _clear_preview() -> void:
	%Portrait.texture = null
	%Preview.texture = null
	gun_body = null
	held = null
	if rig != null:
		rig.queue_free()
		rig = null


func _create_preview() -> void:
	_clear_preview()
	if SHEETS.has(character):
		_create_sheet_preview()
		return
	rig = RIGS[character].instantiate()
	rig.visible = false
	add_child(rig)
	rig.set_process(false)
	var viewport := rig.get_node("Rig") as SubViewport
	viewport.size = Vector2i(168, 128)
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	var melee := character == &"desert_reaper"
	var direction := Vector3.BACK if melee else Vector3.RIGHT
	rig.call("set_rig_motion", Vector3.ZERO, direction)
	rig.call("hold_weapon", direction, Basis.IDENTITY, 1.0 if melee else 0.0, false, &"idle", 0.0, 0.0)
	var bones := rig.get_node("Rig/Bones") as Skeleton2D
	bones.position = Vector2(59 if melee else 72, 71)
	held = viewport.get_node_or_null("Held") as Sprite2D
	if held == null:
		held = Sprite2D.new()
		viewport.add_child(held)
		held.z_index = -7
		held.rotation = -0.58
	var look: WeaponLook = LOOKS[character]
	held.centered = false
	held.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	held.texture = look.sprite_frames.get_frame_texture(&"idle", 0)
	held.offset = -look.grip
	held.position = (bones.get_node("Spine/NearArm/Forearm/Grip") as Marker2D).global_position.round()
	%Preview.texture = viewport.get_texture()


func _create_sheet_preview() -> void:
	# Keep the preview at an integer multiple of the gameplay texel size.
	# The held model is a separate child, so changing weapons keeps the suit.
	rig = Node3D.new()
	add_child(rig)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(168, 128)
	viewport.transparent_bg = true
	viewport.disable_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	rig.add_child(viewport)
	gun_body = Sprite2D.new()
	gun_body.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	gun_body.texture = SHEETS[character]
	gun_body.hframes = 24
	gun_body.vframes = 32
	gun_body.position = Vector2(70, 60)
	gun_body.scale = Vector2(2, 2)
	viewport.add_child(gun_body)
	held = Sprite2D.new()
	gun_body.add_child(held)
	%Preview.texture = viewport.get_texture()
