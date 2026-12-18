extends RefCounted

# ---------------------------------------------------------------------------
# SharedProgressionCatalog: THE data table of the SHARED (global) skill nodes
# (docs/ARCHITECTURE.md "Shared progression"). Pure and preloaded (never a
# global class); names no autoload. Costs, effect values, prerequisites and
# player-facing texts are DATA here, read by SharedProgressionRules
# (purchases, respec, run effects) and the Skill Tree menu's shared page.
#
# A shared node is owned ONCE for all three characters and is paid with the
# Skill Points of whichever character the player is viewing (never Coins and
# never a separate global currency). Ranks of one node may be paid by
# different characters.
#
#   id                    ranks  incremental cost  TOTAL effect per rank
#   shared.cure_capacity  2      4 / 8             carry 2 / 3 Cures (base 1)
#   shared.starting_cure  1      6                 start each new run with
#                                                  exactly 1 carried Cure
#   shared.insight        3      3 / 5 / 7         Insight 1 / 2 / 3 (base 0)
#   shared.rerolls        1      4                 3 level-up rerolls per run
#   shared.passive_slots  2      6 / 10            2 / 3 passive equipment
#                                                  slots per character
#                                                  (base 1 free slot)
#   shared.thunder_totem  1      8                 owns the Thunder Totem
#                                                  PASSIVE (equipable by
#                                                  every character)
#
# PASSIVE SLOTS (docs/ARCHITECTURE.md "Passives"): equipable passives exist
# (Warden Blades), so Passive Slots is purchasable: rank II for 6, rank III
# for 10 (III needs II, the implicit previous rank). All six nodes cost
# 12 + 6 + 15 + 4 + 16 + 8 = 61 points; nothing is planned any more (the
# "future" flag and planned_cost() stay for later content). Multi-rank nodes are
# bought rank by rank: the previous rank of the same node is the
# prerequisite. "requires" names an optional OTHER node (none today:
# starting_cure is independent of cure_capacity; the base pouch holds it).
#
# PASSIVE NODES (EFFECT_PASSIVE, "passive" = a PassiveCatalog id): a shared
# node may SELL an equipable passive (PassiveCatalog origin "shared_node").
# Rank 1 makes the passive OWNED for every character (PassiveOrigins); it is
# never a run bonus by itself: SharedProgressionRules.effects() skips these
# nodes, so buying one changes nothing in a run until a character EQUIPS the
# passive in its loadout. The shared respec removes the ownership again and
# clears the passive from every character's loadout (PassiveLoadoutRules
# sanitize). One rank only; "values" 0 / 1 = not owned / owned.
#
# NODE IDS are stable profile keys (ProfileSharedProgression) and must never
# be renamed or reused. TEXTS are English SOURCE messages translated at
# display (localization/*.po): "effects" holds one line per rank, index 0 the
# base (rank 0) state.
# ---------------------------------------------------------------------------

const NODE_CURE_CAPACITY := &"shared.cure_capacity"
const NODE_STARTING_CURE := &"shared.starting_cure"
const NODE_INSIGHT := &"shared.insight"
const NODE_REROLLS := &"shared.rerolls"
const NODE_PASSIVE_SLOTS := &"shared.passive_slots"
const NODE_THUNDER_TOTEM := &"shared.thunder_totem"

const EFFECT_CURE_CAPACITY := &"cure_capacity"
const EFFECT_STARTING_CURES := &"starting_cures"
const EFFECT_INSIGHT := &"insight_rank"
const EFFECT_REROLLS := &"rerolls_per_run"
const EFFECT_PASSIVE_SLOTS := &"passive_slots"
# A PASSIVE NODE: ownership of the passive named by the node's "passive"
# field; never a run effect (see PASSIVE NODES).
const EFFECT_PASSIVE := &"passive"

const BASE_CURE_CAPACITY := 1
const MAX_CURE_CAPACITY := 3
const BASE_PASSIVE_SLOTS := 1
const MAX_PASSIVE_SLOTS := 3
const MAX_INSIGHT := 3
const REROLLS_PER_RUN := 3

# The three stable characters (payers) in catalog index order.
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]

const BRANCH_SUPPLIES := &"supplies"
const BRANCH_PERCEPTION := &"perception"
const BRANCH_TRAINING := &"training"
const BRANCH_EQUIPMENT := &"equipment"
const BRANCHES := [
	{"id": BRANCH_SUPPLIES, "name": "Supplies"},
	{"id": BRANCH_PERCEPTION, "name": "Perception"},
	{"id": BRANCH_TRAINING, "name": "Training"},
	{"id": BRANCH_EQUIPMENT, "name": "Equipment"},
]

const NODES := [
	{"id": NODE_CURE_CAPACITY, "branch": BRANCH_SUPPLIES, "effect_kind": EFFECT_CURE_CAPACITY,
		"costs": [4, 8], "values": [1, 2, 3], "requires": &"", "future": false,
		"name": "Cure Pouch",
		"description": "Every character can carry more Cures. Buying a rank never fills the pouch: Cures are still found in the desert.",
		"effects": ["Carry up to 1 Cure", "Carry up to 2 Cures", "Carry up to 3 Cures"]},
	{"id": NODE_STARTING_CURE, "branch": BRANCH_SUPPLIES, "effect_kind": EFFECT_STARTING_CURES,
		"costs": [6], "values": [0, 1], "requires": &"", "future": false,
		"name": "Packed Cure",
		"description": "Every new run of every character starts with exactly one carried Cure. It is packed, not found: it earns nothing and is not refilled during the run.",
		"effects": ["Start a run without a Cure", "Start every run with 1 Cure"]},
	{"id": NODE_INSIGHT, "branch": BRANCH_PERCEPTION, "effect_kind": EFFECT_INSIGHT,
		"costs": [3, 5, 7], "values": [0, 1, 2, 3], "requires": &"", "future": false,
		"name": "Insight",
		"description": "Permanent perception for every character. It reveals optional desert content in modes that have it, and the royal tombs of the Forgotten King in Necropolis Endless; quest stations still have to be found and completed in each run.",
		"effects": ["No Insight", "Insight 1: see desert traces", "Insight 2: also see buried memories",
			"Insight 3: also see veiled encounters"]},
	{"id": NODE_REROLLS, "branch": BRANCH_TRAINING, "effect_kind": EFFECT_REROLLS,
		"costs": [4], "values": [0, REROLLS_PER_RUN], "requires": &"", "future": false,
		"name": "Level-up Rerolls",
		"description": "Every run gets three rerolls, shared by all level-up choices of that run. Mutation, oasis and discovery choices cannot be rerolled.",
		"effects": ["No level-up rerolls", "3 level-up rerolls per run"]},
	{"id": NODE_PASSIVE_SLOTS, "branch": BRANCH_EQUIPMENT, "effect_kind": EFFECT_PASSIVE_SLOTS,
		"costs": [6, 10], "values": [1, 2, 3], "requires": &"", "future": false,
		"name": "Passive Slots",
		"description": "More passive equipment slots for every character. The first slot is free; a passive is equipped in the Loadout and never twice by the same character.",
		"effects": ["1 passive equipment slot", "2 passive equipment slots", "3 passive equipment slots"]},
	# Appended: the first shared PASSIVE NODE (Equipment branch, under Passive
	# Slots; no prerequisite).
	{"id": NODE_THUNDER_TOTEM, "branch": BRANCH_EQUIPMENT, "effect_kind": EFFECT_PASSIVE, "passive": &"thunder_totem",
		"costs": [8], "values": [0, 1], "requires": &"", "future": false,
		"name": "Thunder Totem",
		"description": "Unlocks the Thunder Totem passive for every character. Equip it in the Loadout; buying it alone changes nothing in a run.",
		"effects": ["Thunder Totem not owned", "Thunder Totem owned: every character can equip it"]},
]


static func characters() -> Array[StringName]:
	var result: Array[StringName] = []
	result.assign(CHARACTER_IDS)
	return result


static func has_character(character_id: StringName) -> bool:
	return CHARACTER_IDS.has(character_id)


static func nodes() -> Array[Dictionary]:
	# Every catalog node in a fixed order. Each entry is a fresh dictionary
	# (callers may not change the table).
	var result: Array[Dictionary] = []
	for template: Dictionary in NODES:
		result.append(_entry(template))
	return result


static func node(id: StringName) -> Dictionary:
	for template: Dictionary in NODES:
		if StringName(template["id"]) == id:
			return _entry(template)
	return {}


static func has_node(id: StringName) -> bool:
	return not node(id).is_empty()


static func node_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for template: Dictionary in NODES:
		ids.append(StringName(template["id"]))
	return ids


static func _entry(template: Dictionary) -> Dictionary:
	var costs := PackedInt64Array()
	for value: Variant in template["costs"]:
		costs.append(int(value))
	var values := PackedInt64Array()
	for value: Variant in template["values"]:
		values.append(int(value))
	var effects := PackedStringArray()
	for line: Variant in template["effects"]:
		effects.append(String(line))
	return {"id": StringName(template["id"]), "branch": StringName(template["branch"]),
		"effect_kind": StringName(template["effect_kind"]), "max_rank": costs.size(), "costs": costs,
		"values": values, "requires": StringName(template["requires"]), "future": bool(template["future"]),
		"name": String(template["name"]), "description": String(template["description"]), "effects": effects,
		"passive": StringName(template.get("passive", &""))}


static func is_passive_node(entry: Dictionary) -> bool:
	# A PASSIVE NODE (see PASSIVE NODES): ownership only, never a run effect.
	return StringName(entry.get("effect_kind", &"")) == EFFECT_PASSIVE


static func passive_of(node_id: StringName) -> StringName:
	# The PassiveCatalog id a shared node sells (&"" for every other node).
	var entry := node(node_id)
	return StringName(entry.get("passive", &"")) if is_passive_node(entry) else &""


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


static func value_at(entry: Dictionary, owned_rank: int) -> int:
	# The TOTAL effect value at `owned_rank` (clamped to 0..max_rank).
	var values: PackedInt64Array = entry.get("values", PackedInt64Array())
	if values.is_empty():
		return 0
	return int(values[clampi(owned_rank, 0, values.size() - 1)])


static func effect_text(entry: Dictionary, owned_rank: int) -> String:
	# The English source line describing the effect at `owned_rank`.
	var effects: PackedStringArray = entry.get("effects", PackedStringArray())
	if effects.is_empty():
		return ""
	return effects[clampi(owned_rank, 0, effects.size() - 1)]


static func purchasable_cost() -> int:
	# Every currently purchasable rank (planned nodes excluded): 61.
	var total := 0
	for entry in nodes():
		if not bool(entry["future"]):
			total += total_cost(entry)
	return total


static func planned_cost() -> int:
	# The planned (not yet purchasable) ranks: currently 0.
	var total := 0
	for entry in nodes():
		if bool(entry["future"]):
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
	for template: Dictionary in NODES:
		messages.append(String(template["name"]))
		messages.append(String(template["description"]))
		for line: Variant in template["effects"]:
			messages.append(String(line))
	return messages
