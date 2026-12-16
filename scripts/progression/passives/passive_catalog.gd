extends RefCounted

# ---------------------------------------------------------------------------
# PassiveCatalog: THE data table of equipable PASSIVES
# (docs/ARCHITECTURE.md "Passives"). Pure and preloaded (never a global class); names no
# autoload. A passive is OWNED through its ORIGIN skill tree node (never a
# second free permanent copy): it is owned exactly while that node is owned,
# so the origin tree's respec removes it again. Once owned it may be
# EQUIPPED by every character (one passive equipment slot per character for
# free, Shared Passive Slots II/III add more). Nothing is equipped
# automatically after a purchase.
#
#   id                   origin node (character tree)                run card
#   warden_blades        desert_reaper.passive.warden_blades         warden_blades
#                        (6 Reaper SP, requires Walking Speed 1)
#   sentinel_revolvers   gunslinger.passive.sentinel_revolvers       sentinel_revolvers
#                        (6 Gunslinger SP, requires
#                        Walking Speed 1; a sibling of Gravity Core)
#   scrap_guardians      scattergunner.passive.scrap_guardians       scrap_guardians
#                        (6 Scattergunner SP, requires
#                        Walking Speed 1; a sibling of Dragon Breath)
#
# Catalog order is the stable display / loadout-cycle order; entries are
# only ever APPENDED.
#
# A passive needs NO new gameplay input: it works on its own while equipped.
# Ids are stable profile keys (ProfilePassiveLoadouts) and upgrade card ids
# (UpgradeDefinition.passive_id): never rename or reuse them. Texts are
# English SOURCE messages translated at display (localization/*.po).
# ---------------------------------------------------------------------------

const WARDEN_BLADES := &"warden_blades"
const SENTINEL_REVOLVERS := &"sentinel_revolvers"
const SCRAP_GUARDIANS := &"scrap_guardians"
const NONE := &""

const PASSIVES := [
	{"id": WARDEN_BLADES, "origin_character": &"desert_reaper", "origin_suffix": "passive.warden_blades",
		"upgrade_id": &"warden_blades", "name": "Warden Blades",
		"description": "Two spectral blades circle you on a wide outer ring and cut enemies they touch. Works for every character once equipped; level-ups can improve it.",
		"icon": &"warden_blades"},
	{"id": SENTINEL_REVOLVERS, "origin_character": &"gunslinger", "origin_suffix": "passive.sentinel_revolvers",
		"upgrade_id": &"sentinel_revolvers", "name": "Sentinel Revolvers",
		"description": "Two spectral revolvers float at your shoulders, aim on their own and take turns shooting the nearest visible enemy. Works for every character once equipped; level-ups can improve it.",
		"icon": &"sentinel_revolvers"},
	# Appended (catalog order = loadout cycle order).
	{"id": SCRAP_GUARDIANS, "origin_character": &"scattergunner", "origin_suffix": "passive.scrap_guardians",
		"upgrade_id": &"scrap_guardians", "name": "Scrap Guardians",
		"description": "Two scrap shields circle close around you and block an enemy projectile when charged; they recharge over time and deal no damage. Works for every character once equipped; level-ups can improve it.",
		"icon": &"scrap_guardians"},
]


static func ids() -> Array[StringName]:
	var result: Array[StringName] = []
	for template: Dictionary in PASSIVES:
		result.append(StringName(template["id"]))
	return result


static func has(passive_id: StringName) -> bool:
	return not entry(passive_id).is_empty()


static func entry(passive_id: StringName) -> Dictionary:
	# A fresh copy of one passive's data ({} when unknown).
	if passive_id == NONE:
		return {}
	for template: Dictionary in PASSIVES:
		if StringName(template["id"]) == passive_id:
			return template.duplicate(true)
	return {}


static func origin_node(passive_id: StringName) -> StringName:
	# The character tree node that sells (and owns) this passive.
	var data := entry(passive_id)
	if data.is_empty():
		return &""
	return StringName(String(data["origin_character"]) + "." + String(data["origin_suffix"]))


static func origin_character(passive_id: StringName) -> StringName:
	var data := entry(passive_id)
	return StringName(data.get("origin_character", &""))


static func passive_of_node(node_id: StringName) -> StringName:
	for passive_id in ids():
		if origin_node(passive_id) == node_id:
			return passive_id
	return NONE


static func display_name(passive_id: StringName) -> String:
	return String(entry(passive_id).get("name", ""))


static func description(passive_id: StringName) -> String:
	return String(entry(passive_id).get("description", ""))


static func upgrade_id(passive_id: StringName) -> StringName:
	return StringName(entry(passive_id).get("upgrade_id", &""))


static func icon_id(passive_id: StringName) -> StringName:
	# The SkillIconArt pixel icon id (generated locally, no asset file).
	return StringName(entry(passive_id).get("icon", &""))


static func source_messages() -> PackedStringArray:
	var messages := PackedStringArray()
	for template: Dictionary in PASSIVES:
		messages.append(String(template["name"]))
		messages.append(String(template["description"]))
	return messages
