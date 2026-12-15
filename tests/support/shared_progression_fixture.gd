extends RefCounted

# ---------------------------------------------------------------------------
# SharedProgressionFixture: EXPLICIT shared-progression ownership for test
# suites (docs/ARCHITECTURE.md, "Shared progression"). Tests only, never
# referenced by production code.
#
# CHANGED CONTRACT: level-up rerolls are the shared node shared.rerolls and a
# fresh profile does not own it. Suites written before shared progression tested the
# then-universal three rerolls; they keep that intention through
# own_legacy_rerolls(), which gives the CURRENTLY LEASED in-memory profile
# exactly the free retained right an imported pre-schema-4 profile receives
# ("legacy_rerolls"). Arenas capture their frozen build in _ready, so call it
# after begin_debug_lease() and BEFORE instantiating the arena. Nothing is
# written to disk (the lease store is in memory) and no budget, RNG or stale
# assertion of those suites is weakened.
# ---------------------------------------------------------------------------

const SharedCatalog := preload("res://scripts/progression/shared/shared_progression_catalog.gd")
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")
const POINT_UNITS := 1800
const NODE_REROLLS := &"shared.rerolls"
const NODE_CURE_CAPACITY := &"shared.cure_capacity"
const NODE_STARTING_CURE := &"shared.starting_cure"
const NODE_INSIGHT := &"shared.insight"
const LEGACY_REROLLS := "legacy_rerolls"


static func own_legacy_rerolls(progress: Node) -> bool:
	# The leased profile keeps the pre-shared-progression universal rerolls (retained rank 1).
	if progress == null or not bool(progress.call("has_debug_lease")):
		return false
	var profile: ProfileData = progress.call("get_profile")
	return profile != null and profile.shared_progression.set_retained(NODE_REROLLS, 1, LEGACY_REROLLS)


static func grant_paid(progress: Node, node_id: StringName, payer: StringName, ranks: int) -> bool:
	# Buys `ranks` ranks of a shared node with `payer`'s points through the
	# real service (crediting exactly the needed whole points first), so the
	# leased profile holds a genuine paid ledger.
	if progress == null or not bool(progress.call("has_debug_lease")):
		return false
	var profile: ProfileData = progress.call("get_profile")
	for _rank in range(ranks):
		var entry := SharedCatalog.node(node_id)
		var next_rank := SharedRules.rank_of(profile, node_id) + 1
		var cost := SharedCatalog.cost_of_rank(entry, next_rank)
		if cost <= 0:
			return false
		profile.economy.credit_units(payer, cost * POINT_UNITS)
		var result: Dictionary = progress.call("purchase_shared_node", payer, node_id)
		if not bool(result.get("ok", false)):
			return false
	return true
