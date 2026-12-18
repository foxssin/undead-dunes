extends RefCounted

# ---------------------------------------------------------------------------
# PassiveContract: the EXACT shipped passive / shared-node contract the
# regression and visual suites assert, in ONE place (docs/PASSIVES.md,
# docs/SHARED_PROGRESSION.md). Pure constants and tiny helpers; preloadable by
# SceneTree scripts (names no autoload, preloads nothing).
#
# Extending: APPEND a new passive / shared node here (never reorder) and keep
# the per-entry assertions of the earlier entries in their own suites. The
# prefix helpers let a suite assert "the earlier entries are unchanged, in
# order" independently of the full current list.
# ---------------------------------------------------------------------------

const WARDEN := &"warden_blades"
const SENTINEL := &"sentinel_revolvers"
const SCRAP := &"scrap_guardians"
const TOTEM := &"thunder_totem"
const PHANTOM := &"phantom_executioner"
const CARRION := &"carrion_swarm"
const GLASS := &"glass_cannon"
const LAST_STAND := &"last_stand"
const MOMENTUM := &"momentum"
# TWO INDEPENDENT EXPECTATIONS (never derive one from the other):
#   CATALOG_*    every shipped catalog entry in catalog (= display) order,
#                automatic passives and cardless traits alike; it grows when
#                a trait ships (loadout views, the "All" filter, ids())
#   AUTOMATIC_*  the shipped AUTOMATIC passives, each with exactly one
#                level-up card (UpgradeCatalog.passive_cards(), same order);
#                a trait never changes it
#   TRAIT_*      the shipped cardless traits, in catalog order
# CHANGED CONTRACT (Carrion Swarm): appended sixth to both lists.
# CHANGED CONTRACT (risk traits): Glass Cannon, Last Stand and Momentum are
# appended to the CATALOG only (9 entries); the six automatic passives and
# their cards are unchanged.
const CATALOG_PASSIVES: Array[StringName] = [WARDEN, SENTINEL, SCRAP, TOTEM, PHANTOM, CARRION, GLASS, LAST_STAND,
	MOMENTUM]
const CATALOG_COUNT := 9
const AUTOMATIC_PASSIVES: Array[StringName] = [WARDEN, SENTINEL, SCRAP, TOTEM, PHANTOM, CARRION]
const AUTOMATIC_COUNT := 6
const TRAIT_PASSIVES: Array[StringName] = [GLASS, LAST_STAND, MOMENTUM]
const TRAIT_COUNT := 3
# The catalog before Phantom Executioner (still an exact prefix).
const PASSIVES_BEFORE_PHANTOM: Array[StringName] = [WARDEN, SENTINEL, SCRAP, TOTEM]
# The catalog before Carrion Swarm (still an exact prefix).
const PASSIVES_BEFORE_CARRION: Array[StringName] = [WARDEN, SENTINEL, SCRAP, TOTEM, PHANTOM]
# The catalog before the first trait (still an exact prefix: the six
# automatic passives in their original order).
const PASSIVES_BEFORE_TRAITS: Array[StringName] = [WARDEN, SENTINEL, SCRAP, TOTEM, PHANTOM, CARRION]
# Filter counts of the selection dialog (All / Offensive / Defensive / Utility).
# CHANGED CONTRACT (Carrion Swarm): Offensive appended (5); the others unchanged.
# CHANGED CONTRACT (risk traits): All 9, Offensive 7 (Glass Cannon and Last
# Stand appended), Defensive 1, Utility 1 (Momentum, its first entry).
const OFFENSIVE: Array[StringName] = [WARDEN, SENTINEL, TOTEM, PHANTOM, CARRION, GLASS, LAST_STAND]
const OFFENSIVE_BEFORE_CARRION: Array[StringName] = [WARDEN, SENTINEL, TOTEM, PHANTOM]
const OFFENSIVE_BEFORE_TRAITS: Array[StringName] = [WARDEN, SENTINEL, TOTEM, PHANTOM, CARRION]
const DEFENSIVE: Array[StringName] = [SCRAP]
const UTILITY: Array[StringName] = [MOMENTUM]
const FILTER_COUNTS := {&"": 9, &"offensive": 7, &"defensive": 1, &"utility": 1}
# Passives sold by a character tree node and by a shared node; passives
# granted by an earned achievement. Origins are independent of the KIND: an
# achievement grant is listed here whether it is automatic or a trait.
const CHARACTER_ORIGIN_PASSIVES: Array[StringName] = [WARDEN, SENTINEL, SCRAP, PHANTOM]
const SHARED_ORIGIN_PASSIVES: Array[StringName] = [TOTEM]
const ACHIEVEMENT_ORIGIN_PASSIVES: Array[StringName] = [CARRION, GLASS, LAST_STAND, MOMENTUM]
# The AUTOMATIC achievement grants only (each with its own card).
const ACHIEVEMENT_AUTOMATIC_PASSIVES: Array[StringName] = [CARRION]
# Carrion Swarm's origin: the existing achievement "Grounded".
const CARRION_ACHIEVEMENT := &"carrion_vultures_defeated_25"
# The traits' origins: existing achievements (English display names).
const TRAIT_ACHIEVEMENTS := {GLASS: &"survival_victory", LAST_STAND: &"endless_ten_minutes",
	MOMENTUM: &"first_run_completed"}
const TRAIT_ACHIEVEMENT_NAMES := {GLASS: "Dune Survivor", LAST_STAND: "Long Night", MOMENTUM: "First Steps"}
const TRAIT_CATEGORIES := {GLASS: &"offensive", LAST_STAND: &"offensive", MOMENTUM: &"utility"}
const TRAIT_NAMES := {GLASS: "Glass Cannon", LAST_STAND: "Last Stand", MOMENTUM: "Momentum"}
# Exact trait values (independent literals, never read from the catalog).
const GLASS_DAMAGE := 0.30
const GLASS_MAX_HP := -0.25
const LAST_STAND_DAMAGE := 0.40
const LAST_STAND_BELOW := 0.30
const MOMENTUM_WALK := 0.15
const MOMENTUM_SECONDS := 3.0
const TOTEM_NODE := &"shared.thunder_totem"
const TOTEM_COST := 8

# Character tree passive nodes. The Desert Reaper sells TWO passives (Warden
# Blades, then Phantom Executioner); every other character exactly one.
const WARDEN_NODE := &"desert_reaper.passive.warden_blades"
const PHANTOM_NODE := &"desert_reaper.passive.phantom_executioner"
const PHANTOM_COST := 8
# Cheapest path from an empty Reaper tree: Weapon Damage I (1) + the node (8).
const PHANTOM_PATH_COST := 9
const PHANTOM_REQUIRES := &"desert_reaper.weapon_damage"
const PASSIVE_NODES := {
	&"desert_reaper": [WARDEN_NODE, PHANTOM_NODE],
	&"gunslinger": [&"gunslinger.passive.sentinel_revolvers"],
	&"scattergunner": [&"scattergunner.passive.scrap_guardians"],
}
# all_nodes_for() sizes and full_tree_cost() (core 32 + passives + base 18).
# Unchanged by Carrion Swarm (an achievement origin adds no tree node).
const ALL_NODE_COUNTS := {&"desert_reaper": 10, &"gunslinger": 9, &"scattergunner": 9}
const FULL_TREE_COSTS := {&"desert_reaper": 64, &"gunslinger": 56, &"scattergunner": 56}
# Core + passive part (without the 18 SP of the base-stat nodes).
const CORE_AND_PASSIVE_COSTS := {&"desert_reaper": 46, &"gunslinger": 38, &"scattergunner": 38}

# Shared skill nodes in catalog order and their purchasable total.
const SHARED_NODES: Array[StringName] = [&"shared.cure_capacity", &"shared.starting_cure", &"shared.insight",
	&"shared.rerolls", &"shared.passive_slots", TOTEM_NODE]
const SHARED_NODE_COUNT := 6
const SHARED_PURCHASABLE_COST := 61
# The total before the Thunder Totem node (still the sum of the five run nodes).
const SHARED_RUN_NODES_COST := 53

# Passive slots: unchanged.
const BASE_SLOTS := 1
const MAX_SLOTS := 3


static func has_prefix(list: Array, prefix: Array) -> bool:
	# true when `list` starts with exactly `prefix` (the earlier entries are
	# unchanged and in order).
	if list.size() < prefix.size():
		return false
	for index in range(prefix.size()):
		if list[index] != prefix[index]:
			return false
	return true


static func passive_node_ids(character_id: StringName) -> Array[StringName]:
	# The exact passive node ids of one character tree, in template order.
	var result: Array[StringName] = []
	for value: Variant in PASSIVE_NODES.get(character_id, []):
		result.append(StringName(value))
	return result


static func filter_label(name: String, count: int) -> String:
	# The English filter button text of the selection dialog ("All (4)").
	return "%s (%d)" % [name, count]
