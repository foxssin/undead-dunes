extends RefCounted

# ---------------------------------------------------------------------------
# SkillTreeCatalog: THE data table of the character skill trees
# (docs/ARCHITECTURE.md "Skill trees"). Pure and preloaded (never a global class); names no
# autoload, so it compiles before any autoload exists. Like UltimateCatalog it
# is a const table: costs, bonuses, prerequisites and player-facing texts are
# DATA here, read by SkillTreeRules (purchases, respec, run snapshot) and the
# Skill Tree menu. Nothing reads a UI position as an id.
#
# CORE SHAPE (identical for each of the three characters; exactly these
# FIVE core nodes; passive and base-stat nodes follow below):
#
#   branch "weapon"           branch "stride"            branch "harvest"
#   [Weapon Damage 3 ranks]   [Walking Speed 3 ranks]    [Shard Magnet 3 ranks]
#          | rank 1                  | rank 1
#   [first Ultimate, 6 SP]    [second Ultimate, 8 SP]
#
# Stat nodes: rank totals (NOT steps) and INCREMENTAL rank costs:
#   weapon_damage  +2 / +4 / +6 % weapon damage            costs 1 / 2 / 3
#   walk_speed     +1 / +2 / +3 % walking speed            costs 1 / 2 / 3
#   shard_radius   +5 / +10 / +15 % Mutation Shard          costs 1 / 2 / 3
#                  collection radius
# Ultimate nodes: the character's EXISTING Ultimates (UltimateCatalog slot 0
# and 1), one rank each, cost 6 and 8, requiring rank 1 (never rank 3) of
# Weapon Damage / Walking Speed. One tree costs 6 + 6 + 6 + 6 + 8 = 32 points;
# the cheapest path to the first Ultimate is 1 + 6 = 7, to the second 1 + 8 = 9.
#
# NODE IDS are stable and character-scoped: "<character>.<suffix>", e.g.
# "gunslinger.weapon_damage", "desert_reaper.ultimate.titan_scythe". They are
# profile keys (ProfileSkillTrees) and must never be renamed. The character
# ids are the stable CharacterDefinition ids (catalog index 0 gunslinger,
# 1 desert_reaper, 2 scattergunner).
#
# TEXTS are English SOURCE messages translated at display (localization/*.po).
# The future 12-node design (actives, passives, modifiers) is NOT part of this
# table; adding a node later means appending a template here, never reusing a
# suffix.
#
# PASSIVE NODES (docs/ARCHITECTURE.md "Passives"): a character tree may also
# sell an equipable PASSIVE (PassiveCatalog). They are listed by
# passive_nodes_for() and NOT by nodes_for(), which keeps the identical core
# five-node shape (and tree_cost() 32) of every character. all_nodes_for()
# is nodes_for() + passive_nodes_for(); purchases, the respec, the spent
# ledger and the menu use it, and node() finds every kind. Two passive
# nodes exist:
#
#   desert_reaper.passive.warden_blades   branch "stride", tier 1, 1 rank,
#                                         6 Reaper SP, requires Walking
#                                         Speed rank 1 (a SIBLING of Last
#                                         Harvest; neither requires the other)
#   gunslinger.passive.sentinel_revolvers branch "stride", tier 1, 1 rank,
#                                         6 Gunslinger SP, requires Walking
#                                         Speed rank 1 (a SIBLING
#                                         of Gravity Core, whose own path is
#                                         independent)
#   scattergunner.passive.scrap_guardians branch "stride", tier 1, 1 rank,
#                                         6 Scattergunner SP, requires
#                                         Walking Speed rank 1 (a
#                                         SIBLING of Dragon Breath, whose own
#                                         path is independent)
#
# Core + passive nodes therefore cost 32 + 6 = 38 per character
# (without base-stat nodes); the core shape keeps nodes_for / tree_cost 32.
#
# LATER PASSIVE NODES: a tree may sell SEVERAL distinct passives. A passive
# template appended after the base-stat nodes existed carries
# "after_base_stats": true; passive_nodes_for() still lists it (template
# order), but all_nodes_for() places it AFTER the base-stat nodes, so every
# earlier node keeps its exact position. One exists:
#
#   desert_reaper.passive.phantom_executioner
#                                         branch "weapon", tier 1, 1 rank,
#                                         8 Reaper SP, requires Weapon
#                                         Damage rank 1 (a SIBLING of Titan
#                                         Scythe; neither requires the other;
#                                         9 SP from an empty tree)
#
# The Desert Reaper therefore has TWO passive nodes, 10 nodes in all and
# full_tree_cost() 56 + 8 = 64; the other two characters keep 9 / 56.
#
# BASE-STAT NODES (docs/ARCHITECTURE.md "Character base stats"):
# three ALWAYS-ACTIVE permanent stat nodes per character, APPENDED after the
# passive nodes (base_stat_nodes_for). They are kind "stat" (bought rank by
# rank like Weapon Damage) with "base_stat": true, never equipable passives or
# run upgrade families (passive slots and the five-family limit unchanged):
#
#   branch "survival"                branch "harvest"
#   [Vitality 3 ranks]               [Shard Magnet 3 ranks]   (existing)
#          | rank 1                         | rank 1
#   [Armour 3 ranks]                 [Fortune 3 ranks]
#
#   vitality  +5 / +10 / +15 % maximum HP           costs 1 / 2 / 3
#   armour    +2 / +4 / +6 percentage points armour costs 1 / 2 / 3
#   fortune   +10 / +20 / +30 % relative Luck       costs 1 / 2 / 3
#
# 18 SP more per character: full_tree_cost() = 38 + 18 = 56 for every
# character without a later passive node (base_stat_tree_cost() 18; the
# Reaper adds 8, see LATER PASSIVE NODES). nodes_for() / tree_cost() (5 nodes /
# 32 SP) and passive_nodes_for() keep their own meaning;
# all_nodes_for() = nodes_for + earlier passive nodes + base_stat_nodes_for +
# later passive nodes, in that order, so every node keeps a stable position.
# ---------------------------------------------------------------------------

const UltimateCatalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")

const KIND_STAT := &"stat"
const KIND_ULTIMATE := &"ultimate"
const KIND_PASSIVE := &"passive"
const STAT_DAMAGE := &"weapon_damage"
const STAT_WALK := &"walk_speed"
const STAT_SHARD_RADIUS := &"shard_radius"
# Base-stat node stats (see BASE-STAT NODES).
const STAT_VITALITY := &"vitality"
const STAT_ARMOUR := &"armour"
const STAT_FORTUNE := &"fortune"
const BRANCH_WEAPON := &"weapon"
const BRANCH_STRIDE := &"stride"
const BRANCH_HARVEST := &"harvest"
const BRANCH_SURVIVAL := &"survival"
const ULTIMATE_PREFIX := "ultimate."

# The three stable characters in catalog index order (0, 1, 2).
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]

# Branch order is the menu's column order; Survival (base stats) is appended.
const BRANCHES := [
	{"id": BRANCH_WEAPON, "name": "Weapon"},
	{"id": BRANCH_STRIDE, "name": "Stride"},
	{"id": BRANCH_HARVEST, "name": "Harvest"},
	{"id": BRANCH_SURVIVAL, "name": "Survival"},
]

# Base-stat node templates (see BASE-STAT NODES). Same shape as
# STAT_TEMPLATES plus an optional same-character prerequisite. "totals" are
# TOTAL fractions per rank; "costs" INCREMENTAL SP. Armour totals are
# FRACTIONS of damage (0.02 = 2 percentage points of armour).
const BASE_STAT_TEMPLATES := [
	{"suffix": "vitality", "stat": STAT_VITALITY, "branch": BRANCH_SURVIVAL, "tier": 0,
		"costs": [1, 2, 3], "totals": [0.05, 0.10, 0.15], "requires": "", "requires_rank": 0,
		"name": "Vitality",
		"description": "Your maximum health grows by a share of your character's base health. Every run starts at full health. Medkits and Mend Wounds still heal the same amount.",
		"effect": "+{percent}% maximum health"},
	{"suffix": "armour", "stat": STAT_ARMOUR, "branch": BRANCH_SURVIVAL, "tier": 1,
		"costs": [1, 2, 3], "totals": [0.02, 0.04, 0.06], "requires": "vitality", "requires_rank": 1,
		"name": "Armour",
		"description": "Adds to your character's armour. Armour reduces the health damage of every enemy hit (at most 50 %). Infection, its timer and Cures are unchanged.",
		"effect": "+{percent} percentage points armour"},
	{"suffix": "fortune", "stat": STAT_FORTUNE, "branch": BRANCH_HARVEST, "tier": 1,
		"costs": [1, 2, 3], "totals": [0.10, 0.20, 0.30], "requires": "shard_radius", "requires_rank": 1,
		"name": "Fortune",
		"description": "Adds to your character's Luck. Luck raises the chance that a defeated enemy drops Coins or a Medkit, relative to the normal chance. Coin and Medkit amounts, chests and guaranteed rewards are unchanged.",
		"effect": "+{percent}% Luck"},
]

# Stat node templates. "totals" are the TOTAL bonus at each rank (fractions),
# "costs" the INCREMENTAL Skill Point cost of reaching each rank.
const STAT_TEMPLATES := [
	{"suffix": "weapon_damage", "stat": STAT_DAMAGE, "branch": BRANCH_WEAPON, "tier": 0,
		"costs": [1, 2, 3], "totals": [0.02, 0.04, 0.06],
		"name": "Weapon Damage",
		"description": "Your weapon deals more damage. Bleed, Ultimates and other effects based on your weapon damage grow with it.",
		"effect": "+{percent}% weapon damage"},
	{"suffix": "walk_speed", "stat": STAT_WALK, "branch": BRANCH_STRIDE, "tier": 0,
		"costs": [1, 2, 3], "totals": [0.01, 0.02, 0.03],
		"name": "Walking Speed",
		"description": "You walk faster. Sand Step and Ultimate dashes keep their own distance and speed.",
		"effect": "+{percent}% walking speed"},
	{"suffix": "shard_radius", "stat": STAT_SHARD_RADIUS, "branch": BRANCH_HARVEST, "tier": 0,
		"costs": [1, 2, 3], "totals": [0.05, 0.10, 0.15],
		"name": "Shard Magnet",
		"description": "Mutation Shards (your XP) are collected from farther away, also while a Resonance Gland is active (at most 8 m). Cures, chests and other pickups are unchanged.",
		"effect": "+{percent}% Mutation Shard collection radius"},
]

# Ultimate node templates: one per UltimateCatalog slot of the character.
const ULTIMATE_TEMPLATES := [
	{"slot": 0, "branch": BRANCH_WEAPON, "tier": 1, "cost": 6, "requires": "weapon_damage", "requires_rank": 1},
	{"slot": 1, "branch": BRANCH_STRIDE, "tier": 1, "cost": 8, "requires": "walk_speed", "requires_rank": 1},
]

# Passive node templates (see PASSIVE NODES): one per PassiveCatalog entry,
# placed in its origin character's tree only.
const PASSIVE_TEMPLATES := [
	{"passive": &"warden_blades", "character": &"desert_reaper", "branch": BRANCH_STRIDE, "tier": 1, "cost": 6,
		"requires": "walk_speed", "requires_rank": 1},
	# Appended: the Gunslinger's Sentinel Revolvers.
	{"passive": &"sentinel_revolvers", "character": &"gunslinger", "branch": BRANCH_STRIDE, "tier": 1, "cost": 6,
		"requires": "walk_speed", "requires_rank": 1},
	# Appended: the Scattergunner's Scrap Guardians.
	{"passive": &"scrap_guardians", "character": &"scattergunner", "branch": BRANCH_STRIDE, "tier": 1, "cost": 6,
		"requires": "walk_speed", "requires_rank": 1},
	# Appended: the Desert Reaper's SECOND passive (see LATER PASSIVE NODES).
	{"passive": &"phantom_executioner", "character": &"desert_reaper", "branch": BRANCH_WEAPON, "tier": 1, "cost": 8,
		"requires": "weapon_damage", "requires_rank": 1, "after_base_stats": true},
]


static func characters() -> Array[StringName]:
	var result: Array[StringName] = []
	result.assign(CHARACTER_IDS)
	return result


static func has_character(character_id: StringName) -> bool:
	return CHARACTER_IDS.has(character_id)


static func node_id(character_id: StringName, suffix: String) -> StringName:
	return StringName(String(character_id) + "." + suffix)


static func ultimate_node_id(ultimate_id: StringName) -> StringName:
	# The tree node that sells this EXISTING Ultimate (&"" when unknown).
	if not UltimateCatalog.has(ultimate_id):
		return &""
	return node_id(UltimateCatalog.character_of(ultimate_id), ULTIMATE_PREFIX + String(ultimate_id))


static func nodes_for(character_id: StringName) -> Array[Dictionary]:
	# Every implemented node of one character in a fixed order (stat nodes,
	# then Ultimates). Each entry is a fresh dictionary (callers may not
	# change the table).
	var result: Array[Dictionary] = []
	if not has_character(character_id):
		return result
	for template: Dictionary in STAT_TEMPLATES:
		var costs := PackedInt64Array()
		for value: Variant in template["costs"]:
			costs.append(int(value))
		var totals := PackedFloat64Array()
		for value: Variant in template["totals"]:
			totals.append(float(value))
		result.append({"id": node_id(character_id, String(template["suffix"])), "character": character_id,
			"kind": KIND_STAT, "stat": StringName(template["stat"]), "branch": StringName(template["branch"]),
			"tier": int(template["tier"]), "max_rank": costs.size(), "costs": costs, "totals": totals,
			"requires": &"", "requires_rank": 0, "ultimate": &"", "passive": &"",
			"name": String(template["name"]), "description": String(template["description"]),
			"effect": String(template["effect"])})
	var options := UltimateCatalog.for_character(character_id)
	for template: Dictionary in ULTIMATE_TEMPLATES:
		var slot := int(template["slot"])
		if slot < 0 or slot >= options.size():
			continue
		var ultimate_id: StringName = options[slot]
		var costs := PackedInt64Array([int(template["cost"])])
		result.append({"id": node_id(character_id, ULTIMATE_PREFIX + String(ultimate_id)), "character": character_id,
			"kind": KIND_ULTIMATE, "stat": &"", "branch": StringName(template["branch"]), "tier": int(template["tier"]),
			"max_rank": 1, "costs": costs, "totals": PackedFloat64Array(),
			"requires": node_id(character_id, String(template["requires"])), "requires_rank": int(template["requires_rank"]),
			"ultimate": ultimate_id, "slot": slot,
			"name": UltimateCatalog.display_name(ultimate_id), "description": UltimateCatalog.description(ultimate_id),
			"effect": "", "passive": &""})
	return result


static func passive_nodes_for(character_id: StringName) -> Array[Dictionary]:
	# The equipable-passive nodes sold in this character's tree (see PASSIVE
	# NODES). Fresh dictionaries.
	var result: Array[Dictionary] = []
	if not has_character(character_id):
		return result
	for template: Dictionary in PASSIVE_TEMPLATES:
		if StringName(template["character"]) != character_id:
			continue
		var passive_id := StringName(template["passive"])
		# Only a passive whose ORIGIN is this character's tree is sold here
		# (shared-node and achievement origins never appear in a tree).
		if not PassiveCatalog.has(passive_id) or PassiveCatalog.origin_character(passive_id) != character_id:
			continue
		result.append({"id": PassiveCatalog.origin_node(passive_id), "character": character_id,
			"kind": KIND_PASSIVE, "stat": &"", "branch": StringName(template["branch"]), "tier": int(template["tier"]),
			"max_rank": 1, "costs": PackedInt64Array([int(template["cost"])]), "totals": PackedFloat64Array(),
			"requires": node_id(character_id, String(template["requires"])),
			"requires_rank": int(template["requires_rank"]), "ultimate": &"", "passive": passive_id,
			"name": PassiveCatalog.display_name(passive_id), "description": PassiveCatalog.description(passive_id),
			"effect": "", "after_base_stats": bool(template.get("after_base_stats", false))})
	return result


static func base_stat_nodes_for(character_id: StringName) -> Array[Dictionary]:
	# The three base-stat nodes of this character (see BASE-STAT NODES)
	# in template order (Vitality, Armour, Fortune). Fresh dictionaries.
	var result: Array[Dictionary] = []
	if not has_character(character_id):
		return result
	for template: Dictionary in BASE_STAT_TEMPLATES:
		var costs := PackedInt64Array()
		for value: Variant in template["costs"]:
			costs.append(int(value))
		var totals := PackedFloat64Array()
		for value: Variant in template["totals"]:
			totals.append(float(value))
		var requires_suffix := String(template["requires"])
		result.append({"id": node_id(character_id, String(template["suffix"])), "character": character_id,
			"kind": KIND_STAT, "stat": StringName(template["stat"]), "branch": StringName(template["branch"]),
			"tier": int(template["tier"]), "max_rank": costs.size(), "costs": costs, "totals": totals,
			"requires": node_id(character_id, requires_suffix) if requires_suffix != "" else &"",
			"requires_rank": int(template["requires_rank"]), "ultimate": &"", "passive": &"",
			"base_stat": true, "name": String(template["name"]), "description": String(template["description"]),
			"effect": String(template["effect"])})
	return result


static func is_base_stat(entry: Dictionary) -> bool:
	return bool(entry.get("base_stat", false))


static func base_stat_tree_cost(character_id: StringName) -> int:
	# The 18 SP of the three base-stat nodes (6 + 6 + 6).
	var total := 0
	for entry in base_stat_nodes_for(character_id):
		total += total_cost(entry)
	return total


static func all_nodes_for(character_id: StringName) -> Array[Dictionary]:
	# nodes_for(), then the earlier passive nodes, then base_stat_nodes_for(),
	# then the LATER passive nodes (purchases, respec, ledger, menu). Earlier
	# nodes keep their positions (see LATER PASSIVE NODES).
	var result := nodes_for(character_id)
	var later: Array[Dictionary] = []
	for entry in passive_nodes_for(character_id):
		if bool(entry.get("after_base_stats", false)):
			later.append(entry)
		else:
			result.append(entry)
	result.append_array(base_stat_nodes_for(character_id))
	result.append_array(later)
	return result


static func full_tree_cost(character_id: StringName) -> int:
	var total := 0
	for entry in all_nodes_for(character_id):
		total += total_cost(entry)
	return total


static func node(id: StringName) -> Dictionary:
	# The implemented node with this id ({} when unknown), passives included.
	var text := String(id)
	var dot := text.find(".")
	if dot <= 0:
		return {}
	var character_id := StringName(text.left(dot))
	for entry in all_nodes_for(character_id):
		if StringName(entry["id"]) == id:
			return entry
	return {}


static func has_node(id: StringName) -> bool:
	return not node(id).is_empty()


static func character_of_node(id: StringName) -> StringName:
	var entry := node(id)
	return StringName(entry["character"]) if not entry.is_empty() else &""


static func cost_of_rank(entry: Dictionary, target_rank: int) -> int:
	# The INCREMENTAL cost of reaching `target_rank` (1-based); -1 when invalid.
	var costs: PackedInt64Array = entry.get("costs", PackedInt64Array())
	if target_rank < 1 or target_rank > costs.size():
		return -1
	return int(costs[target_rank - 1])


static func total_cost(entry: Dictionary) -> int:
	var total := 0
	for value in (entry.get("costs", PackedInt64Array()) as PackedInt64Array):
		total += int(value)
	return total


static func total_bonus(entry: Dictionary, owned_rank: int) -> float:
	# The TOTAL stat bonus (fraction) of a stat node at `owned_rank` (clamped to
	# the node's maximum; 0 for rank 0 and for Ultimate nodes).
	var totals: PackedFloat64Array = entry.get("totals", PackedFloat64Array())
	var clamped := mini(owned_rank, totals.size())
	if clamped < 1:
		return 0.0
	return float(totals[clamped - 1])


static func tree_cost(character_id: StringName) -> int:
	var total := 0
	for entry in nodes_for(character_id):
		total += total_cost(entry)
	return total


static func branch_name(branch_id: StringName) -> String:
	for branch: Dictionary in BRANCHES:
		if StringName(branch["id"]) == branch_id:
			return String(branch["name"])
	return ""


static func source_messages() -> PackedStringArray:
	# Every player-facing source message of this table (catalog coverage).
	var messages := PackedStringArray()
	for branch: Dictionary in BRANCHES:
		messages.append(String(branch["name"]))
	for template: Dictionary in STAT_TEMPLATES:
		messages.append(String(template["name"]))
		messages.append(String(template["description"]))
		messages.append(String(template["effect"]))
	for template: Dictionary in BASE_STAT_TEMPLATES:
		messages.append(String(template["name"]))
		messages.append(String(template["description"]))
		messages.append(String(template["effect"]))
	return messages
