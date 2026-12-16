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
# Catalog order is the stable display order (loadout panel, passive
# selection dialog); entries are only ever APPENDED.
#
# CATEGORY (presentation only, never read by gameplay): the filter group of
# the passive selection dialog. Every passive names exactly one of
# CATEGORIES; a category may be empty (Utility has no passive yet) and the
# dialog says so instead of hiding the filter.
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

const CATEGORY_OFFENSIVE := &"offensive"
const CATEGORY_DEFENSIVE := &"defensive"
const CATEGORY_UTILITY := &"utility"
# Filter order of the selection dialog (after "All").
const CATEGORIES: Array[StringName] = [CATEGORY_OFFENSIVE, CATEGORY_DEFENSIVE, CATEGORY_UTILITY]
const CATEGORY_NAMES := {
	CATEGORY_OFFENSIVE: "Offensive",
	CATEGORY_DEFENSIVE: "Defensive",
	CATEGORY_UTILITY: "Utility",
}

const PASSIVES := [
	{"id": WARDEN_BLADES, "origin_character": &"desert_reaper", "origin_suffix": "passive.warden_blades",
		"upgrade_id": &"warden_blades", "name": "Warden Blades",
		"description": "Two spectral blades circle you on a wide outer ring and cut enemies they touch. Works for every character once equipped; level-ups can improve it.",
		"icon": &"warden_blades", "category": CATEGORY_OFFENSIVE},
	{"id": SENTINEL_REVOLVERS, "origin_character": &"gunslinger", "origin_suffix": "passive.sentinel_revolvers",
		"upgrade_id": &"sentinel_revolvers", "name": "Sentinel Revolvers",
		"description": "Two spectral revolvers float at your shoulders, aim on their own and take turns shooting the nearest visible enemy. Works for every character once equipped; level-ups can improve it.",
		"icon": &"sentinel_revolvers", "category": CATEGORY_OFFENSIVE},
	# Appended (catalog order = display order).
	{"id": SCRAP_GUARDIANS, "origin_character": &"scattergunner", "origin_suffix": "passive.scrap_guardians",
		"upgrade_id": &"scrap_guardians", "name": "Scrap Guardians",
		"description": "Two scrap shields circle close around you and block an enemy projectile when charged; they recharge over time and deal no damage. Works for every character once equipped; level-ups can improve it.",
		"icon": &"scrap_guardians", "category": CATEGORY_DEFENSIVE},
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


static func category(passive_id: StringName) -> StringName:
	# The filter category (see CATEGORY); &"" for an unknown passive.
	return StringName(entry(passive_id).get("category", &""))


static func category_name(category_id: StringName) -> String:
	# English source message of a category (translated at display).
	return String(CATEGORY_NAMES.get(category_id, ""))


static func in_category(category_id: StringName) -> Array[StringName]:
	# Catalog-ordered passives of one category; &"" = every passive.
	var result: Array[StringName] = []
	for passive_id in ids():
		if category_id == NONE or category(passive_id) == category_id:
			result.append(passive_id)
	return result


static func source_messages() -> PackedStringArray:
	var messages := PackedStringArray()
	for template: Dictionary in PASSIVES:
		messages.append(String(template["name"]))
		messages.append(String(template["description"]))
	for category_id in CATEGORIES:
		messages.append(category_name(category_id))
	return messages
