extends SceneTree

const Book := preload("res://data/progression/cosmetics.tres")
var checks := 0
var failures := 0


class BrokenStore extends MemoryProfileStore:
	func save_profile(_profile: ProfileData) -> Error:
		return ERR_CANT_CREATE


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		print("FAIL: ", label)
		failures += 1


func run() -> void:
	var service := root.get_node("GameProgress")
	service.begin_debug_lease()
	var original: ProfileData = service.get_profile()
	var seen := {}
	var combos := 0
	var hero := preload("res://data/characters/gunslinger.tres")
	var art := [hero.portrait]
	check(service.equipped_portrait(hero) == hero.portrait, "default portrait")
	for id in [&"gun_brass", &"gun_vulture", &"gun_noon", &"gun_trail", &"gun_hunter", &"gun_sunset"]:
		check(not Book.find(id).placeholder, "released Gunslinger skin " + String(id))
	for id in [&"gun_trail", &"gun_hunter", &"gun_sunset"]:
		var look := Book.find(id)
		check(look.portrait != null and not art.has(look.portrait), "unique outfit art")
		art.append(look.portrait)
		check(Book.portrait_for(hero, look) == look.portrait, "preview before unlocking")
		check(Book.portrait_for(hero, Book.find(&"gun_brass")) == hero.portrait, "weapon fallback")
		var other := preload("res://data/characters/scattergunner.tres")
		check(Book.portrait_for(other, look) == other.portrait, "another hero keeps its own art")
	var scatter := preload("res://data/characters/scattergunner.tres")
	var portraits := [scatter.portrait]
	check(service.equipped_portrait(scatter) == scatter.portrait, "default Scattergunner portrait")
	for id in [&"scatter_iron", &"scatter_burrow", &"scatter_thunder"]:
		check(not Book.find(id).placeholder and Book.portrait_for(scatter, Book.find(id)) == scatter.portrait, "weapon keeps portrait")
	for id in [&"scatter_convoy", &"scatter_cistern", &"scatter_bastion"]:
		var look := Book.find(id)
		check(not look.placeholder and look.portrait != null and not portraits.has(look.portrait), "unique Scattergunner outfit")
		portraits.append(look.portrait)
		check(Book.portrait_for(scatter, look) == look.portrait, "Scattergunner shop preview")
	var reaper := preload("res://data/characters/desert_reaper.tres")
	var masks := [reaper.portrait]
	check(service.equipped_portrait(reaper) == reaper.portrait, "default Reaper portrait")
	for id in [&"reaper_flint", &"reaper_mirror", &"reaper_eclipse"]:
		check(not Book.find(id).placeholder and Book.portrait_for(reaper, Book.find(id)) == reaper.portrait, "scythe keeps portrait")
	for id in [&"reaper_linen", &"reaper_twilight", &"reaper_regent"]:
		var look := Book.find(id)
		check(not look.placeholder and look.portrait != null and not masks.has(look.portrait), "unique Reaper outfit")
		masks.append(look.portrait)
		check(Book.portrait_for(reaper, look) == look.portrait, "Reaper shop preview")
	for entry in Book.entries:
		check(not seen.has(entry.id) and not Book.owned(original, entry), String(entry.id))
		seen[entry.id] = true
		if entry.source == "achievement":
			check(service.catalog.get_achievement(entry.condition) != null, "achievement in catalog")
		if entry.source != "shop":
			check(service.cosmetic_offer(entry.id).is_empty(), "no buy path")
	for character in [&"gunslinger", &"scattergunner", &"desert_reaper"]:
		var profile := original.duplicate_profile()
		var weapons := [&""]
		var outfits := [&""]
		var facts := {"character_id": character, "victory": true, "survival_requirement_met": true, "mode": &"survival"}
		ProgressMetrics.apply_run_result(profile, facts)
		facts.mode = &"survival15"
		facts.starting_map_id = &"desert_dunes"
		ProgressMetrics.apply_run_result(profile, facts)
		ProgressMetrics.apply_run_result(profile, facts)
		facts.starting_map_id = &"necropolis"
		facts.victory = false
		ProgressMetrics.apply_run_result(profile, facts)
		check(profile.set_size(ProgressMetrics.SURVIVAL15_MAPS) == 1, "unique verified maps")
		facts.victory = true
		ProgressMetrics.apply_run_result(profile, facts)
		for entry in Book.entries:
			if entry.character != character:
				continue
			if entry.source == "shop":
				profile.add_to_set(Book.PURCHASES, entry.id)
			elif entry.source == "achievement":
				profile.grant_achievement(entry.condition)
			check(Book.owned(profile, entry), String(entry.id))
			if entry.slot == "weapon":
				weapons.append(entry.id)
			else:
				outfits.append(entry.id)
		for weapon in weapons:
			for outfit in outfits:
				check(Book.select(profile, character, "weapon", weapon), "weapon")
				check(Book.select(profile, character, "outfit", outfit), "outfit")
				check(Book.equipped(profile, character, "weapon") == Book.find(weapon), "weapon retained")
				check(Book.equipped(profile, character, "outfit") == Book.find(outfit), "outfit retained")
				if character == hero.id:
					var active := Book.equipped(profile, character, "outfit")
					check(Book.portrait_for(hero, active) == art[outfits.find(outfit)], "portrait follows outfit only")
				if character == scatter.id:
					var active := Book.equipped(profile, character, "outfit")
					check(Book.portrait_for(scatter, active) == portraits[outfits.find(outfit)], "Scattergunner outfit portrait")
				if character == reaper.id:
					var active := Book.equipped(profile, character, "outfit")
					check(Book.portrait_for(reaper, active) == masks[outfits.find(outfit)], "Reaper outfit portrait")
				combos += 1
	check(combos == 48, "all combinations")
	check(service.cosmetic_offer(&"gun_brass").is_empty(), "no balance")
	original.economy.credit_coins(2000)
	var quote: Dictionary = service.cosmetic_offer(&"gun_brass")
	check(not quote.is_empty(), "test quote")
	service.begin_debug_lease({"store": BrokenStore.new(service.profile_owner)})
	service.profile.economy.credit_coins(2000)
	check(not service.buy_cosmetic(quote), "session protection")
	var bad: Dictionary = service.cosmetic_offer(&"gun_brass")
	check(not bad.is_empty() and not service.buy_cosmetic(bad), "failed write")
	check(service.profile.economy.coins == 2000 and service.profile.set_size(Book.PURCHASES) == 0, "atomic failure")
	service.end_debug_lease()
	quote = service.cosmetic_offer(&"gun_brass")
	var fake := quote.duplicate()
	fake.price = 1
	check(not service.buy_cosmetic(fake), "changed price")
	check(service.buy_cosmetic(quote) and not service.buy_cosmetic(quote), "single spend")
	check(service.profile.economy.coins == 1250 and service.profile.economy.coins_earned == 2000, "wallet")
	check(service.cosmetic_tint(&"gunslinger", "weapon") == Color.WHITE, "no auto equip")
	check(not service.equip_cosmetic(&"gunslinger", "outfit", &"gun_brass"), "slot mismatch")
	check(service.equip_cosmetic(&"gunslinger", "weapon", &"gun_brass"), "equip")
	check(service.store.load_profile().profile.equals(service.profile), "persisted")
	check(service.equip_cosmetic(&"gunslinger", "weapon", &""), "restore")
	service.end_debug_lease()
	print("COSMETICS checks=", checks, " combinations=", combos, " failures=", failures)
	quit(failures)
