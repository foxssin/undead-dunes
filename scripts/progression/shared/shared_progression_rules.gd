extends RefCounted

# ---------------------------------------------------------------------------
# SharedProgressionRules: purchases, the SEPARATE free shared respec, the
# frozen run effects and plain view data of the SHARED nodes on ONE
# ProfileData (docs/ARCHITECTURE.md "Shared progression"). Pure and preloaded;
# GameProgress is the only production caller (it adds the run / read-only
# gates and the save).
#
# OWNERSHIP: effective rank = min(retained floor + paid ranks, max rank).
# One rank is owned once for ALL characters; nothing is charged three times.
#
# PURCHASE (check_purchase / purchase): ONE rank at a time, paid with the
#   Skill Points of the PAYER (the character shown in the menu). Refusals, in
#   this order, change NOTHING (wallet, ledger, ranks, RNG):
#     unknown_character    not one of the three stable characters
#     unknown_node         not a catalog node (also malformed / foreign ids)
#     future_content       a planned node: nothing to buy yet (currently none:
#                          Passive Slots is purchasable now that passives exist)
#     maxed                the node is at its maximum rank
#     prerequisite         a required OTHER node rank is missing (none today;
#                          the previous rank of the same node is implicit)
#     insufficient_points  the payer cannot afford the next rank
#     invalid_state        a bound would be exceeded (ledger, map capacity)
#   An accepted purchase validates everything first, then debits the payer
#   and appends {"payer", "paid"} to the ledger together (all-before or
#   all-after in memory).
#
# SHARED RESPEC (respec_preview / respec): FREE and FULL for the shared
#   catalog only. Every paid ledger of a SUPPORTED node is removed and each
#   entry's actual cost is refunded to its ORIGINAL payer. ALL payer refunds
#   are validated (spendable ceiling, never above the payer's lifetime earned
#   points) before ANY wallet or rank changes. Retained floors stay and refund
#   nothing; unknown node ids are preserved and never refunded; Coins, the
#   earned totals and the fractional units never change; the three character
#   trees and their Ultimates are untouched. Nothing to reset is a refusal, so
#   a repeated respec can never mint points.
#
# RUN EFFECTS (effects): the plain values a run freezes at its start
#   (SkillTreeBuild): Cure capacity 1..3, starting Cures 0..1, Insight 0..3,
#   rerolls per run 0 or 3, passive slot capacity 1..3 (passives: the
#   passive loadout of every character; a shared respec that lowers it
#   clears the equipment beyond the new capacity before the next run).
#   PASSIVE NODES (Catalog.is_passive_node, e.g. shared.thunder_totem) are
#   NOT run effects: they only own their passive (PassiveOrigins); the shared
#   respec refunds them like every node and the loadouts lose the passive in
#   the same accepted mutation (GameProgress sanitizes every character).
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/progression/shared/shared_progression_catalog.gd")
const Shared := preload("res://scripts/progression/profiles/profile_shared_progression.gd")

const OK_REASON := &""
const REASON_UNKNOWN_CHARACTER := &"unknown_character"
const REASON_UNKNOWN_NODE := &"unknown_node"
const REASON_FUTURE := &"future_content"
const REASON_MAXED := &"maxed"
const REASON_PREREQUISITE := &"prerequisite"
const REASON_INSUFFICIENT := &"insufficient_points"
const REASON_INVALID_STATE := &"invalid_state"
const REASON_NOTHING_TO_RESET := &"nothing_to_reset"
const REASON_REFUND_OVERFLOW := &"refund_overflow"

# View states (the menu badge).
const STATE_AVAILABLE := &"available"
const STATE_UNAFFORDABLE := &"unaffordable"
const STATE_LOCKED := &"locked"
const STATE_MAXED := &"maxed"
const STATE_PLANNED := &"planned"


static func effective_rank(profile: ProfileData, entry: Dictionary) -> int:
	if profile == null or entry.is_empty():
		return 0
	return mini(profile.shared_progression.stored_rank(StringName(entry["id"])), int(entry["max_rank"]))


static func rank_of(profile: ProfileData, node_id: StringName) -> int:
	return effective_rank(profile, Catalog.node(node_id))


static func retained_floor(profile: ProfileData, entry: Dictionary) -> int:
	if profile == null or entry.is_empty():
		return 0
	return mini(profile.shared_progression.retained_rank(StringName(entry["id"])), int(entry["max_rank"]))


static func check_purchase(profile: ProfileData, payer: StringName, node_id: StringName) -> StringName:
	# Pure: the reason buying the NEXT rank is refused (&"" = allowed).
	if profile == null or not Catalog.has_character(payer):
		return REASON_UNKNOWN_CHARACTER
	var entry := Catalog.node(node_id)
	if entry.is_empty():
		return REASON_UNKNOWN_NODE
	if bool(entry["future"]):
		return REASON_FUTURE
	var current := effective_rank(profile, entry)
	if current >= int(entry["max_rank"]):
		return REASON_MAXED
	var required := StringName(entry["requires"])
	if required != &"" and rank_of(profile, required) < 1:
		return REASON_PREREQUISITE
	var cost := Catalog.cost_of_rank(entry, current + 1)
	if cost <= 0:
		return REASON_INVALID_STATE
	if not profile.economy.can_spend_points(payer, cost):
		return REASON_INSUFFICIENT
	# A stored rank above the catalog maximum would make the next ledger entry
	# describe a rank that does not exist: refuse instead of guessing.
	if profile.shared_progression.stored_rank(node_id) != current \
			or not profile.shared_progression.can_append(node_id, cost):
		return REASON_INVALID_STATE
	return OK_REASON


static func purchase(profile: ProfileData, payer: StringName, node_id: StringName) -> Dictionary:
	# {"ok", "reason", "cost", "rank", "node", "payer"}. Validate-then-apply.
	var result := {"ok": false, "reason": OK_REASON, "cost": 0, "rank": 0, "node": node_id, "payer": payer}
	var reason := check_purchase(profile, payer, node_id)
	if reason != OK_REASON:
		result.reason = reason
		return result
	var entry := Catalog.node(node_id)
	var next_rank := effective_rank(profile, entry) + 1
	var cost := Catalog.cost_of_rank(entry, next_rank)
	if not profile.economy.spend_points(payer, cost):
		result.reason = REASON_INVALID_STATE
		return result
	if not profile.shared_progression.append_rank(node_id, payer, cost):
		# Unreachable after validation; restore the debit so nothing is lost.
		profile.economy.refund_points(payer, cost)
		result.reason = REASON_INVALID_STATE
		return result
	result.ok = true
	result.cost = cost
	result.rank = next_rank
	return result


static func respec_preview(profile: ProfileData) -> Dictionary:
	# {"ok", "reason", "refunds": {payer: points}, "total", "nodes": ids whose
	#  paid ranks are removed, "removed": {id: paid ranks}, "kept": [{"id",
	#  "rank", "provenance"}] retained floors that stay}.
	var result := {"ok": false, "reason": OK_REASON, "refunds": {}, "total": 0, "nodes": [], "removed": {},
		"kept": []}
	if profile == null:
		result.reason = REASON_INVALID_STATE
		return result
	var section: Shared = profile.shared_progression
	var refunds := {}
	var total := 0
	var ids: Array[StringName] = []
	var removed := {}
	for entry in Catalog.nodes():
		var id := StringName(entry["id"])
		var floor_rank := retained_floor(profile, entry)
		if floor_rank > 0:
			(result.kept as Array).append({"id": id, "rank": floor_rank,
				"provenance": section.retained_provenance(id)})
		var ledger: Array = section.ledger(id)
		if ledger.is_empty():
			continue
		ids.append(id)
		removed[id] = ledger.size()
		for raw: Variant in ledger:
			var line: Dictionary = raw
			var payer := String(line.get("payer", ""))
			var paid := int(line.get("paid", 0))
			if paid < 0 or total > Shared.MAX_PAID - paid or int(refunds.get(payer, 0)) > Shared.MAX_PAID - paid:
				result.reason = REASON_REFUND_OVERFLOW
				return result
			refunds[payer] = int(refunds.get(payer, 0)) + paid
			total += paid
	result.refunds = refunds
	result.total = total
	result.nodes = ids
	result.removed = removed
	if ids.is_empty():
		result.reason = REASON_NOTHING_TO_RESET
		return result
	# EVERY payer's refund must fit BEFORE anything changes.
	for payer: Variant in refunds:
		if not profile.economy.can_refund_points(StringName(payer), int(refunds[payer])):
			result.reason = REASON_REFUND_OVERFLOW
			return result
	result.ok = true
	return result


static func respec(profile: ProfileData) -> Dictionary:
	# Validate-then-apply (see SHARED RESPEC). Returns the preview with "ok".
	var preview := respec_preview(profile)
	if not bool(preview.ok):
		return preview
	var applied: Array = []
	var refunds: Dictionary = preview.refunds
	var payers: Array = refunds.keys()
	payers.sort()
	for payer: Variant in payers:
		if not profile.economy.refund_points(StringName(payer), int(refunds[payer])):
			# Unreachable after validation: undo the refunds already applied so
			# the profile stays all-before, then refuse.
			for done: Variant in applied:
				profile.economy.spend_points(StringName(done), int(refunds[done]))
			preview.ok = false
			preview.reason = REASON_REFUND_OVERFLOW
			return preview
		applied.append(payer)
	profile.shared_progression.clear_ledgers(preview.nodes)
	return preview


static func spent_by(profile: ProfileData, payer: StringName) -> int:
	# Points `payer` has in the supported shared ledgers (saturating).
	var total := 0
	if profile == null:
		return 0
	for id in Catalog.node_ids():
		for raw: Variant in profile.shared_progression.ledger(id):
			var line: Dictionary = raw
			if StringName(line.get("payer", "")) == payer:
				total = mini(Shared.MAX_PAID, total + maxi(0, int(line.get("paid", 0))))
	return total


static func spent_total(profile: ProfileData) -> int:
	var total := 0
	if profile == null:
		return 0
	for id in Catalog.node_ids():
		total = mini(Shared.MAX_PAID, total + profile.shared_progression.paid_total(id))
	return total


static func effects(profile: ProfileData) -> Dictionary:
	# The frozen run effects of the shared nodes (plain ints). A null profile
	# is the neutral base.
	var result := {Catalog.EFFECT_CURE_CAPACITY: Catalog.BASE_CURE_CAPACITY, Catalog.EFFECT_STARTING_CURES: 0,
		Catalog.EFFECT_INSIGHT: 0, Catalog.EFFECT_REROLLS: 0, Catalog.EFFECT_PASSIVE_SLOTS: Catalog.BASE_PASSIVE_SLOTS}
	if profile == null:
		return result
	for entry in Catalog.nodes():
		# A PASSIVE NODE only OWNS its passive (PassiveOrigins); it is never a
		# run effect of its own (nothing happens until a character equips it).
		if Catalog.is_passive_node(entry):
			continue
		result[StringName(entry["effect_kind"])] = Catalog.value_at(entry, effective_rank(profile, entry))
	return result


static func cure_capacity(profile: ProfileData) -> int:
	return int(effects(profile)[Catalog.EFFECT_CURE_CAPACITY])


static func starting_cures(profile: ProfileData) -> int:
	return int(effects(profile)[Catalog.EFFECT_STARTING_CURES])


static func insight_rank(profile: ProfileData) -> int:
	return int(effects(profile)[Catalog.EFFECT_INSIGHT])


static func rerolls_per_run(profile: ProfileData) -> int:
	return int(effects(profile)[Catalog.EFFECT_REROLLS])


static func passive_slot_capacity(profile: ProfileData) -> int:
	# Passive equipment slots of EVERY character: 1 free, 2 / 3 with Passive
	# Slots II / III (PassiveLoadoutRules reads it).
	return int(effects(profile)[Catalog.EFFECT_PASSIVE_SLOTS])


static func node_views(profile: ProfileData, payer: StringName) -> Array[Dictionary]:
	# Plain data for the shared page, in catalog order. Texts are English
	# source messages; "ledger" lists who paid which rank.
	var views: Array[Dictionary] = []
	if profile == null:
		return views
	var points := profile.economy.points(payer) if Catalog.has_character(payer) else 0
	for entry in Catalog.nodes():
		var id := StringName(entry["id"])
		var owned := effective_rank(profile, entry)
		var maximum := int(entry["max_rank"])
		var floor_rank := retained_floor(profile, entry)
		var reason := check_purchase(profile, payer, id)
		var future := bool(entry["future"])
		var state := STATE_AVAILABLE
		if future:
			state = STATE_PLANNED
		elif owned >= maximum:
			state = STATE_MAXED
		elif reason == REASON_PREREQUISITE:
			state = STATE_LOCKED
		elif reason != OK_REASON:
			state = STATE_UNAFFORDABLE
		var next_cost := Catalog.cost_of_rank(entry, owned + 1) if owned < maximum else 0
		views.append({"id": id, "branch": entry["branch"], "name": entry["name"],
			"description": entry["description"], "rank": owned, "max_rank": maximum, "retained_rank": floor_rank,
			"retained_provenance": profile.shared_progression.retained_provenance(id),
			"paid_ranks": profile.shared_progression.paid_ranks(id), "ledger": profile.shared_progression.ledger(id),
			"current_effect": Catalog.effect_text(entry, owned),
			"next_effect": Catalog.effect_text(entry, owned + 1) if owned < maximum else "",
			"next_cost": next_cost, "state": state, "reason": reason, "future": future, "points": points,
			"payer": payer, "passive": entry["passive"]})
	return views
