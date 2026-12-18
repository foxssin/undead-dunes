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
# Catalog (= display) order of every shipped automatic passive.
const PASSIVES: Array[StringName] = [WARDEN, SENTINEL, SCRAP, TOTEM]
const PASSIVE_COUNT := 4
# Filter counts of the selection dialog (All / Offensive / Defensive / Utility).
const OFFENSIVE: Array[StringName] = [WARDEN, SENTINEL, TOTEM]
const DEFENSIVE: Array[StringName] = [SCRAP]
const UTILITY: Array[StringName] = []
# Passives sold by a character tree node and by a shared node.
const CHARACTER_ORIGIN_PASSIVES: Array[StringName] = [WARDEN, SENTINEL, SCRAP]
const SHARED_ORIGIN_PASSIVES: Array[StringName] = [TOTEM]
const TOTEM_NODE := &"shared.thunder_totem"
const TOTEM_COST := 8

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


static func filter_label(name: String, count: int) -> String:
	# The English filter button text of the selection dialog ("All (4)").
	return "%s (%d)" % [name, count]
