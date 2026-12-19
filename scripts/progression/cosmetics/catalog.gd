extends Resource

const CosmeticItem := preload("res://scripts/progression/cosmetics/skin.gd")
# Bounded sets use the profile codec's existing owner and revision checks.
const PURCHASES := &"cosmetic_purchases_v1"
const EQUIPPED := &"cosmetic_loadout_v1"

@export var entries: Array[CosmeticItem]


func find(id: StringName) -> CosmeticItem:
	for item in entries:
		if item.id == id:
			return item
	return null


func progress(profile: ProfileData, item: CosmeticItem) -> int:
	match item.source:
		"shop":
			return int(profile.set_has(PURCHASES, item.id))
		"achievement":
			return int(profile.has_achievement(item.condition))
		"challenge":
			if item.condition == &"survival_win_as":
				return int(profile.set_has(ProgressMetrics.SURVIVAL_VICTORY_CHARACTERS, item.character))
			if item.condition == &"survival15_both_maps_as":
				return int(has_win(profile, item.character, &"desert_dunes")) + int(has_win(profile, item.character, &"necropolis"))
	return 0


func has_win(profile: ProfileData, character: StringName, map: StringName) -> bool:
	return profile.set_has(ProgressMetrics.SURVIVAL15_MAPS, StringName("%s.%s" % [character, map]))


func owned(profile: ProfileData, item: CosmeticItem) -> bool:
	return progress(profile, item) >= (2 if item.condition == &"survival15_both_maps_as" else 1)


func equipped(profile: ProfileData, character: StringName, slot: String) -> CosmeticItem:
	for id in profile.get_set(EQUIPPED):
		var item := find(StringName(id))
		if item != null and item.character == character and item.slot == slot and owned(profile, item):
			return item
	return null


func portrait_for(hero: CharacterDefinition, outfit: CosmeticItem) -> Texture2D:
	# The shop can preview a locked item. Callers outside the shop pass
	# only a validated equipped outfit, never the highlighted offer.
	if outfit != null and outfit.character == hero.id and outfit.slot == "outfit" and outfit.portrait != null:
		return outfit.portrait
	return hero.portrait


func select(profile: ProfileData, character: StringName, slot: String, id: StringName) -> bool:
	if not slot in ["weapon", "outfit"]:
		return false
	var item := find(id)
	if id != &"" and (item == null or item.character != character or item.slot != slot or not owned(profile, item)):
		return false
	var selected := profile.get_set(EQUIPPED)
	for previous in selected.duplicate():
		var old := find(StringName(previous))
		if old != null and old.character == character and old.slot == slot:
			selected.remove_at(selected.find(previous))
	if selected.is_empty():
		profile.sets.erase(String(EQUIPPED))
	else:
		profile.sets[String(EQUIPPED)] = selected
	return id == &"" or profile.add_to_set(EQUIPPED, id)
