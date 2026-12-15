extends RefCounted

# ---------------------------------------------------------------------------
# SkillTreeRules: purchases, the free respec, the run snapshot and plain view
# data of the character skill trees on ONE ProfileData
# (docs/ARCHITECTURE.md "Skill trees"). Pure and preloaded; GameProgress is the only
# production caller (it adds the run / read-only gates and the save).
#
# PURCHASE (purchase / check_purchase)
#   A node is bought ONE rank at a time with Skill Points of THAT character
#   only (never Coins, never another character's points). Refusals, in this
#   order, change NOTHING:
#     unknown_character  not one of the three stable characters
#     unknown_node       not an implemented node of the catalog
#     foreign_node       a node of another character
#     retained           an Ultimate the profile kept from earlier progress
#                        (it bypasses purchase and prerequisites forever and
#                        never grants free prerequisite ranks)
#     owned / maxed      the Ultimate is already bought / the stat is at max
#     prerequisite       the required node rank (rank 1) is missing
#     insufficient_points
#     invalid_state      a bound would be exceeded (ledger, map capacity)
#   An accepted purchase validates EVERYTHING first and then applies the
#   wallet debit, the new rank and the paid ledger together (each step is
#   infallible after validation), so the profile is always all-before or
#   all-after.
#
# RESPEC (respec_preview / respec): FREE and FULL, for ONE character. Every
#   SUPPORTED (catalog) node of that character is removed and exactly its
#   recorded paid cost is refunded to that character's spendable points.
#   Retained Ultimates stay owned and refund nothing (they were never paid).
#   Unknown node ids (a later game's nodes) are preserved and never refunded.
#   points_earned, the fractional units, the Coin wallet and every other
#   character are unchanged. A refund that would not fit the spendable
#   balance (or would exceed the character's lifetime earned points, which a
#   genuine ledger never does) is REFUSED unchanged instead of losing paid
#   points. Nothing to reset is a refusal too, so a repeated respec can never
#   pay twice.
#
# STATS (build_for): the TOTAL bonuses of one character's effective stat
#   ranks (stored rank clamped to the node maximum) as an immutable
#   SkillTreeBuild. Ultimate nodes add no stat.
#
# PASSIVE NODES (docs/ARCHITECTURE.md "Passives"): a tree may sell an equipable
#   passive (SkillTreeCatalog.passive_nodes_for). It is bought like an
#   Ultimate node (one rank, "owned" when bought again, prerequisite rank 1)
#   and is part of the respec: the respec refunds its paid cost and removes
#   the passive's ownership ("passives" in the preview). Every rule here
#   iterates all_nodes_for(); nodes_for() keeps the core shape. build_for()
#   also freezes the character's VALID passive loadout
#   (PassiveLoadoutRules.run_loadout) into the same snapshot.
#
# BASE-STAT NODES (docs/ARCHITECTURE.md "Character base stats"):
#   Vitality / Armour / Fortune are ordinary rank-by-rank stat nodes for
#   purchase, prerequisites (Armour needs Vitality I, Fortune needs Shard
#   Magnet I), the paid ledger and the full respec (all_nodes_for includes
#   them, so the exact recorded paid cost is refunded to THAT character
#   only). build_for(profile, id, base_profile) freezes the character's plain
#   base profile together with their purchased totals (base_stat_bonuses).
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/progression/skill_trees/skill_tree_catalog.gd")
const Build := preload("res://scripts/progression/skill_trees/skill_tree_build.gd")
const Trees := preload("res://scripts/progression/profiles/profile_skill_trees.gd")
const UltimateCatalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const UltimateRules := preload("res://scripts/ultimates/ultimate_rules.gd")
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")
const PassiveRules := preload("res://scripts/progression/passives/passive_loadout_rules.gd")

const OK_REASON := &""
const REASON_UNKNOWN_CHARACTER := &"unknown_character"
const REASON_UNKNOWN_NODE := &"unknown_node"
const REASON_FOREIGN_NODE := &"foreign_node"
const REASON_RETAINED := &"retained"
const REASON_OWNED := &"owned"
const REASON_MAXED := &"maxed"
const REASON_PREREQUISITE := &"prerequisite"
const REASON_INSUFFICIENT := &"insufficient_points"
const REASON_INVALID_STATE := &"invalid_state"
const REASON_NOTHING_TO_RESET := &"nothing_to_reset"
const REASON_REFUND_OVERFLOW := &"refund_overflow"

# View states of one node (the menu's badge).
const STATE_AVAILABLE := &"available"
const STATE_UNAFFORDABLE := &"unaffordable"
const STATE_LOCKED := &"locked"
const STATE_MAXED := &"maxed"
const STATE_OWNED := &"owned"
const STATE_RETAINED := &"retained"


static func stored_rank(profile: ProfileData, character_id: StringName, node_id: StringName) -> int:
	if profile == null:
		return 0
	return profile.skill_trees.rank(character_id, node_id)


static func effective_rank(profile: ProfileData, entry: Dictionary) -> int:
	if entry.is_empty():
		return 0
	return mini(stored_rank(profile, StringName(entry["character"]), StringName(entry["id"])), int(entry["max_rank"]))


static func check_purchase(profile: ProfileData, character_id: StringName, node_id: StringName) -> StringName:
	# Pure: the reason a purchase of the NEXT rank is refused (&"" = allowed).
	if profile == null or not Catalog.has_character(character_id):
		return REASON_UNKNOWN_CHARACTER
	var entry := Catalog.node(node_id)
	if entry.is_empty():
		return REASON_UNKNOWN_NODE
	if StringName(entry["character"]) != character_id:
		return REASON_FOREIGN_NODE
	var current := stored_rank(profile, character_id, node_id)
	if StringName(entry["kind"]) == Catalog.KIND_ULTIMATE:
		var ultimate_id := StringName(entry["ultimate"])
		if current >= 1:
			return REASON_OWNED
		if UltimateRules.is_retained(profile, ultimate_id):
			return REASON_RETAINED
	elif StringName(entry["kind"]) == Catalog.KIND_PASSIVE:
		if current >= 1:
			return REASON_OWNED
	elif current >= int(entry["max_rank"]):
		return REASON_MAXED
	var required := StringName(entry["requires"])
	if required != &"" and stored_rank(profile, character_id, required) < int(entry["requires_rank"]):
		return REASON_PREREQUISITE
	var cost := Catalog.cost_of_rank(entry, current + 1)
	if cost <= 0:
		return REASON_INVALID_STATE
	if not profile.economy.can_spend_points(character_id, cost):
		return REASON_INSUFFICIENT
	var new_paid := profile.skill_trees.paid(character_id, node_id) + cost
	if new_paid > Trees.MAX_PAID or current + 1 > Trees.MAX_RANK \
			or not profile.skill_trees.can_store(character_id, node_id):
		return REASON_INVALID_STATE
	return OK_REASON


static func purchase(profile: ProfileData, character_id: StringName, node_id: StringName) -> Dictionary:
	# {"ok", "reason", "cost", "rank", "node", "ultimate"}. Validate-then-apply.
	var result := {"ok": false, "reason": OK_REASON, "cost": 0, "rank": 0, "node": node_id, "ultimate": &"",
		"passive": &""}
	var reason := check_purchase(profile, character_id, node_id)
	if reason != OK_REASON:
		result.reason = reason
		return result
	var entry := Catalog.node(node_id)
	var next_rank := stored_rank(profile, character_id, node_id) + 1
	var cost := Catalog.cost_of_rank(entry, next_rank)
	var new_paid := profile.skill_trees.paid(character_id, node_id) + cost
	# Both steps were validated above and cannot fail now; the order keeps the
	# single in-memory profile consistent at every observable point.
	if not profile.economy.spend_points(character_id, cost):
		result.reason = REASON_INVALID_STATE
		return result
	if not profile.skill_trees.set_node(character_id, node_id, next_rank, new_paid):
		# Unreachable after validation; restore the debit so nothing is lost.
		profile.economy.refund_points(character_id, cost)
		result.reason = REASON_INVALID_STATE
		return result
	result.ok = true
	result.cost = cost
	result.rank = next_rank
	result.ultimate = StringName(entry.get("ultimate", &""))
	result.passive = StringName(entry.get("passive", &""))
	return result


static func respec_preview(profile: ProfileData, character_id: StringName) -> Dictionary:
	# {"ok", "reason", "refund", "nodes": node ids removed, "kept": retained
	#  Ultimate ids that stay owned, "ultimates": paid Ultimate ids removed,
	#  "passives": owned passives removed}.
	var result := {"ok": false, "reason": OK_REASON, "refund": 0, "nodes": [], "kept": [], "ultimates": [],
		"passives": []}
	if profile == null or not Catalog.has_character(character_id):
		result.reason = REASON_UNKNOWN_CHARACTER
		return result
	var refund := 0
	var removed: Array[StringName] = []
	var paid_ultimates: Array[StringName] = []
	var removed_passives: Array[StringName] = []
	for entry in Catalog.all_nodes_for(character_id):
		var id := StringName(entry["id"])
		if stored_rank(profile, character_id, id) < 1:
			continue
		var node_paid := profile.skill_trees.paid(character_id, id)
		if node_paid < 0 or refund > Trees.MAX_PAID - node_paid:
			result.reason = REASON_REFUND_OVERFLOW
			return result
		refund += node_paid
		removed.append(id)
		if StringName(entry["kind"]) == Catalog.KIND_ULTIMATE:
			paid_ultimates.append(StringName(entry["ultimate"]))
		elif StringName(entry["kind"]) == Catalog.KIND_PASSIVE:
			removed_passives.append(StringName(entry["passive"]))
	var kept: Array[StringName] = []
	for ultimate_id in UltimateCatalog.for_character(character_id):
		if UltimateRules.is_retained(profile, ultimate_id):
			kept.append(ultimate_id)
	result.refund = refund
	result.nodes = removed
	result.kept = kept
	result.ultimates = paid_ultimates
	result.passives = removed_passives
	if removed.is_empty():
		result.reason = REASON_NOTHING_TO_RESET
		return result
	if not profile.economy.can_refund_points(character_id, refund):
		result.reason = REASON_REFUND_OVERFLOW
		return result
	result.ok = true
	return result


static func respec(profile: ProfileData, character_id: StringName) -> Dictionary:
	# Validate-then-apply (see RESPEC). Returns the preview with "ok".
	var preview := respec_preview(profile, character_id)
	if not bool(preview.ok):
		return preview
	if not profile.economy.refund_points(character_id, int(preview.refund)):
		preview.ok = false
		preview.reason = REASON_REFUND_OVERFLOW
		return preview
	profile.skill_trees.clear_nodes(character_id, preview.nodes)
	return preview


static func spent_points(profile: ProfileData, character_id: StringName) -> int:
	# The paid ledger of the SUPPORTED nodes of one character (saturating).
	var total := 0
	if profile == null:
		return 0
	for entry in Catalog.all_nodes_for(character_id):
		total = mini(Trees.MAX_PAID, total + maxi(0, profile.skill_trees.paid(character_id, StringName(entry["id"]))))
	return total


static func base_stat_bonuses(profile: ProfileData, character_id: StringName) -> Dictionary:
	# Base stats: the purchased TOTAL bonuses of the three base-stat nodes
	# (fractions; 0.0 when not owned / unknown character). Effective ranks are
	# clamped to the node maximum, so an abusive stored rank (e.g. 99) counts
	# as rank 3 exactly like the core stat nodes. Keys: vitality, armour_bonus,
	# fortune, plus "ranks" (node id -> effective rank, owned nodes only).
	var result := {"vitality": 0.0, "armour_bonus": 0.0, "fortune": 0.0, "ranks": {}}
	if profile == null or not Catalog.has_character(character_id):
		return result
	for entry in Catalog.base_stat_nodes_for(character_id):
		var owned := effective_rank(profile, entry)
		if owned < 1:
			continue
		(result["ranks"] as Dictionary)[String(entry["id"])] = owned
		var bonus := Catalog.total_bonus(entry, owned)
		match StringName(entry["stat"]):
			Catalog.STAT_VITALITY:
				result["vitality"] = bonus
			Catalog.STAT_ARMOUR:
				result["armour_bonus"] = bonus
			Catalog.STAT_FORTUNE:
				result["fortune"] = bonus
	return result


static func build_for(profile: ProfileData, character_id: StringName, base_profile: Dictionary = {}) -> RefCounted:
	# The immutable run snapshot of ONE character (neutral stats for an
	# unknown one). Shared progression: the same snapshot also freezes the GLOBAL
	# shared effects of this profile (SharedProgressionRules.effects), so the
	# whole permanent entitlement of a run is captured at one moment.
	# Base stats: `base_profile` is the PLAIN CharacterDefinition.base_stat_profile()
	# of the spawned character (empty = a neutral test actor: 100 HP, 8 m/s,
	# no armour, no luck); the purchased Vitality / Armour / Fortune totals
	# are frozen next to it. Nothing here keeps a profile or Resource reference.
	var damage := 1.0
	var walk := 1.0
	var radius := 1.0
	var ranks := {}
	if profile != null and Catalog.has_character(character_id):
		for entry in Catalog.nodes_for(character_id):
			if StringName(entry["kind"]) != Catalog.KIND_STAT:
				continue
			var owned := effective_rank(profile, entry)
			if owned < 1:
				continue
			ranks[String(entry["id"])] = owned
			var bonus := Catalog.total_bonus(entry, owned)
			match StringName(entry["stat"]):
				Catalog.STAT_DAMAGE:
					damage = 1.0 + bonus
				Catalog.STAT_WALK:
					walk = 1.0 + bonus
				Catalog.STAT_SHARD_RADIUS:
					radius = 1.0 + bonus
	# Base stats: base profile + purchased base-stat bonuses (plain numbers).
	var bonuses := base_stat_bonuses(profile, character_id)
	var stat_block := base_profile.duplicate(true)
	stat_block["vitality"] = bonuses["vitality"]
	stat_block["armour_bonus"] = bonuses["armour_bonus"]
	stat_block["fortune"] = bonuses["fortune"]
	ranks.merge(bonuses["ranks"] as Dictionary)
	# Passives: the character's VALID passive loadout, frozen with the rest.
	return Build.new(character_id, damage, walk, radius, ranks, SharedRules.effects(profile),
		PassiveRules.run_loadout(profile, character_id), stat_block)


static func node_views(profile: ProfileData, character_id: StringName) -> Array[Dictionary]:
	# Plain data for the Skill Tree menu, in catalog order. Texts are English
	# source messages; numbers are exact (percent values are whole numbers).
	var views: Array[Dictionary] = []
	if profile == null or not Catalog.has_character(character_id):
		return views
	var points := profile.economy.points(character_id)
	for entry in Catalog.all_nodes_for(character_id):
		var id := StringName(entry["id"])
		var owned := effective_rank(profile, entry)
		var maximum := int(entry["max_rank"])
		var kind := StringName(entry["kind"])
		var next_cost := Catalog.cost_of_rank(entry, owned + 1) if owned < maximum else 0
		var reason := check_purchase(profile, character_id, id)
		var state := STATE_AVAILABLE
		var retained := false
		if kind == Catalog.KIND_ULTIMATE:
			retained = UltimateRules.is_retained(profile, StringName(entry["ultimate"]))
			if owned >= 1:
				state = STATE_OWNED
			elif retained:
				state = STATE_RETAINED
				next_cost = 0
		elif kind == Catalog.KIND_PASSIVE:
			if owned >= 1:
				state = STATE_OWNED
		elif owned >= maximum:
			state = STATE_MAXED
		if state == STATE_AVAILABLE:
			if reason == REASON_PREREQUISITE:
				state = STATE_LOCKED
			elif reason != OK_REASON:
				state = STATE_UNAFFORDABLE
		var required := StringName(entry["requires"])
		var required_entry := Catalog.node(required) if required != &"" else {}
		views.append({"id": id, "kind": kind, "stat": entry["stat"], "branch": entry["branch"], "tier": entry["tier"],
			"ultimate": entry["ultimate"], "passive": entry.get("passive", &""), "name": entry["name"],
			"description": entry["description"],
			"effect": entry["effect"], "rank": owned, "max_rank": maximum,
			"total_percent": roundi(Catalog.total_bonus(entry, owned) * 100.0),
			"next_percent": roundi(Catalog.total_bonus(entry, owned + 1) * 100.0) if owned < maximum else 0,
			"next_cost": next_cost, "paid": profile.skill_trees.paid(character_id, id),
			"requires": required, "requires_rank": entry["requires_rank"],
			"requires_name": String(required_entry.get("name", "")),
			"state": state, "reason": reason, "retained": retained, "points": points,
			# Base stats: always-active base-stat node (Vitality / Armour / Fortune).
			"base_stat": Catalog.is_base_stat(entry)})
	return views
