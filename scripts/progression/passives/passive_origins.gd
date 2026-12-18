extends RefCounted

# ---------------------------------------------------------------------------
# PassiveOrigins: the pure resolvers of PASSIVE ORIGIN descriptors
# (PassiveCatalog "ORIGIN DESCRIPTORS", docs/ARCHITECTURE.md "Passives").
# Pure and preloaded (never a global class); names no autoload, never writes
# the profile. Ownership is DERIVED from existing profile state on every call;
# there is no stored entitlement and nothing to migrate.
#
#   kind            owned while                              removed by
#   character_node  profile.skill_trees.rank(character,      that character's
#                   node) >= 1                               tree respec
#   shared_node     SharedProgressionRules.rank_of(node)     the shared respec
#                   >= 1 (paid by the viewing character)     (paid ranks)
#   achievement     profile.has_achievement(id)              nothing (permanent)
#
# A descriptor is COMPLETE only when its kind is known and every field it
# needs names valid, existing content (kind_of): a character node must belong
# to a known character's tree id space, a shared node must be a
# SharedProgressionCatalog node (unknown ids written by a later game are never
# applied), an achievement id must be a valid stable key. An incomplete or
# unknown descriptor is never owned and offers nothing to buy.
#
# Each kind has its own resolver (owns_character_node / owns_shared_node /
# owns_achievement); owns() only dispatches. describe() returns the plain
# origin data the loadout view and the selection dialog show (price, source,
# what removes it).
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const TreeCatalog := preload("res://scripts/progression/skill_trees/skill_tree_catalog.gd")
const SharedCatalog := preload("res://scripts/progression/shared/shared_progression_catalog.gd")
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")

# What removes an owned origin again (describe()["lost_on"]).
const LOST_ON_CHARACTER_RESPEC := &"character_respec"
const LOST_ON_SHARED_RESPEC := &"shared_respec"
const LOST_ON_NOTHING := &""


static func kind_of(origin: Dictionary) -> StringName:
	# The descriptor's kind when it is COMPLETE, else &"".
	var kind := _id(origin.get("kind", &""))
	if kind == Catalog.ORIGIN_CHARACTER_NODE:
		var character_id := _id(origin.get("character", &""))
		var node_id := String(_id(origin.get("node", &"")))
		var prefix := String(character_id) + "."
		if TreeCatalog.has_character(character_id) and node_id.begins_with(prefix) \
				and node_id.length() > prefix.length():
			return kind
	elif kind == Catalog.ORIGIN_SHARED_NODE:
		if SharedCatalog.has_node(_id(origin.get("node", &""))):
			return kind
	elif kind == Catalog.ORIGIN_ACHIEVEMENT:
		if ProfileData.is_valid_key(String(_id(origin.get("achievement", &"")))):
			return kind
	return &""


static func is_complete(origin: Dictionary) -> bool:
	return kind_of(origin) != &""


static func owns(profile: ProfileData, origin: Dictionary) -> bool:
	if profile == null:
		return false
	var kind := kind_of(origin)
	if kind == Catalog.ORIGIN_CHARACTER_NODE:
		return owns_character_node(profile, origin)
	if kind == Catalog.ORIGIN_SHARED_NODE:
		return owns_shared_node(profile, origin)
	if kind == Catalog.ORIGIN_ACHIEVEMENT:
		return owns_achievement(profile, origin)
	return false


static func owns_character_node(profile: ProfileData, origin: Dictionary) -> bool:
	if profile == null or kind_of(origin) != Catalog.ORIGIN_CHARACTER_NODE:
		return false
	return profile.skill_trees.rank(_id(origin["character"]), _id(origin["node"])) >= 1


static func owns_shared_node(profile: ProfileData, origin: Dictionary) -> bool:
	if profile == null or kind_of(origin) != Catalog.ORIGIN_SHARED_NODE:
		return false
	return SharedRules.rank_of(profile, _id(origin["node"])) >= 1


static func owns_achievement(profile: ProfileData, origin: Dictionary) -> bool:
	if profile == null or kind_of(origin) != Catalog.ORIGIN_ACHIEVEMENT:
		return false
	return profile.has_achievement(_id(origin["achievement"]))


static func describe(profile: ProfileData, origin: Dictionary, achievement_name: String = "") -> Dictionary:
	# Plain view data: {"origin_kind" (&"" = incomplete), "owned", "origin_node",
	# "origin_character", "origin_achievement", "origin_name" (English source
	# name of the shared node / achievement / tree node), "cost" (Skill Points;
	# 0 for an achievement), "requires_name", "requires_rank", "lost_on"}.
	# `achievement_name` is the achievement's English display name (the caller
	# owns the achievement catalog); the id is shown when it is empty.
	var kind := kind_of(origin)
	var result := {"origin_kind": kind, "owned": owns(profile, origin), "origin_node": &"",
		"origin_character": &"", "origin_achievement": &"", "origin_name": "", "cost": 0,
		"requires_name": "", "requires_rank": 0, "lost_on": LOST_ON_NOTHING}
	if kind == Catalog.ORIGIN_CHARACTER_NODE:
		var node := TreeCatalog.node(_id(origin["node"]))
		var tree_required := TreeCatalog.node(StringName(node.get("requires", &"")))
		result.origin_node = _id(origin["node"])
		result.origin_character = _id(origin["character"])
		result.origin_name = String(node.get("name", ""))
		result.cost = TreeCatalog.total_cost(node)
		result.requires_name = String(tree_required.get("name", ""))
		result.requires_rank = int(node.get("requires_rank", 1))
		result.lost_on = LOST_ON_CHARACTER_RESPEC
	elif kind == Catalog.ORIGIN_SHARED_NODE:
		var entry := SharedCatalog.node(_id(origin["node"]))
		var shared_required := SharedCatalog.node(StringName(entry.get("requires", &"")))
		result.origin_node = _id(origin["node"])
		result.origin_name = String(entry.get("name", ""))
		result.cost = maxi(0, SharedCatalog.cost_of_rank(entry, 1))
		result.requires_name = String(shared_required.get("name", ""))
		result.requires_rank = 1 if not shared_required.is_empty() else 0
		result.lost_on = LOST_ON_SHARED_RESPEC
	elif kind == Catalog.ORIGIN_ACHIEVEMENT:
		var achievement_id := _id(origin["achievement"])
		result.origin_achievement = achievement_id
		result.origin_name = achievement_name if not achievement_name.is_empty() else String(achievement_id)
	return result


static func _id(value: Variant) -> StringName:
	return StringName(value) if value is String or value is StringName else &""
