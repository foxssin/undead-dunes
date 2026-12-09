extends RefCounted

# ---------------------------------------------------------------------------
# UltimateRules: Ultimate OWNERSHIP on ONE ProfileData. Pure and preloaded;
# GameProgress is the only production caller (it decides when to notify and
# save). Uses only existing profile aggregates and the skill tree section.
#
# SKILL TREES (package 2a, profile schema 3, docs/SKILL_TREES.md;
# CHANGED CONTRACT, supersedes the P1 interim boundary):
#   BOTH options of every character are bought in that character's skill
#   tree (SkillTreeRules). The P1 live bridge (the first regular boss victory
#   unlocked the first option for free) is RETIRED: a boss victory still pays
#   its Coins / Skill Points and still records "boss_victory_characters"
#   (statistics evidence), but it grants no Ultimate. Every right that was
#   legitimate before the trees was captured ONCE by the schema-2 -> 3
#   snapshot (SkillTreeMigration) as RETAINED ownership.
#
# OWNERSHIP, by provenance:
#   RETAINED (is_retained; permanent, free, never refundable, untouched by a
#   respec):
#     - the generic "ultimate.<id>" unlock record (older grants; explicit test
#       fixture grants stay authoritative too). Purchases NEVER write it.
#     - the schema-1 migration receipt (economy.migration.ultimates)
#     - the schema-3 snapshot (skill_trees.retained)
#   PURCHASED (is_purchased): the character's tree node of that Ultimate has
#     rank 1 (paid with Skill Points; a respec refunds it and removes it).
#   is_owned = retained OR purchased; is_unlocked = is_owned (no live rule).
#
# evaluate() therefore records nothing any more (no Ultimate is granted by a
# fact), so a retained right is never re-announced and no duplicate notice
# can appear. apply_boss_evidence() keeps recording the verified per-
# character boss set (statistics and history; never a grant).
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const TreeCatalog := preload("res://scripts/progression/skill_trees/skill_tree_catalog.gd")

const BOSS_VICTORY_SET := &"boss_victory_characters"
# The verified Survival-win set of ProgressMetrics (named here, not imported,
# so this model never depends on the metrics script).
const SURVIVAL_VICTORY_SET := &"survival_victory_characters"
const FACT_CHARACTER := "character_id"
const FACT_BOSSES := "bosses_defeated"
const MAX_FACT_BOSSES := 10000


static func has_boss_victory(profile: ProfileData, character_id: StringName) -> bool:
	# Verified per-character boss evidence (history/statistics; no grant).
	if profile == null or character_id == &"":
		return false
	return profile.set_has(BOSS_VICTORY_SET, character_id) or profile.set_has(SURVIVAL_VICTORY_SET, character_id)


static func requirement_met(profile: ProfileData, ultimate_id: StringName) -> bool:
	# CHANGED CONTRACT (skill trees): no live unlock rule exists for any
	# option; ownership comes only from a retained right or a purchase.
	if profile == null or not Catalog.has(ultimate_id):
		return false
	return false


static func is_retained(profile: ProfileData, ultimate_id: StringName) -> bool:
	# A right kept from before the trees (see OWNERSHIP): never refundable.
	if profile == null or not Catalog.has(ultimate_id):
		return false
	var grant := Catalog.unlock_id(ultimate_id)
	return profile.has_unlock(grant) \
		or (profile.economy != null and profile.economy.has_imported_right(grant)) \
		or (profile.skill_trees != null and profile.skill_trees.has_retained(grant))


static func is_purchased(profile: ProfileData, ultimate_id: StringName) -> bool:
	# Bought in the owner's skill tree (paid, refundable by a respec).
	if profile == null or not Catalog.has(ultimate_id) or profile.skill_trees == null:
		return false
	var node_id := TreeCatalog.ultimate_node_id(ultimate_id)
	return node_id != &"" and profile.skill_trees.rank(Catalog.character_of(ultimate_id), node_id) >= 1


static func is_owned(profile: ProfileData, ultimate_id: StringName) -> bool:
	return is_retained(profile, ultimate_id) or is_purchased(profile, ultimate_id)


static func is_unlocked(profile: ProfileData, ultimate_id: StringName) -> bool:
	return is_owned(profile, ultimate_id)


static func source_of(profile: ProfileData, ultimate_id: StringName) -> StringName:
	# &"retained", &"purchased" or &"" (not owned). Retained wins.
	if is_retained(profile, ultimate_id):
		return &"retained"
	if is_purchased(profile, ultimate_id):
		return &"purchased"
	return &""


static func evaluate(profile: ProfileData) -> Array[StringName]:
	# CHANGED CONTRACT (skill trees): no fact grants an Ultimate any more, so
	# nothing is recorded or announced here. Kept as the service's hook.
	var granted: Array[StringName] = []
	if profile == null:
		return granted
	return granted


static func apply_boss_evidence(profile: ProfileData, character_id: StringName, facts: Dictionary) -> bool:
	# Verified per-character boss evidence: a runtime/result fact of the run's
	# FROZEN character with at least one accepted scheduled boss kill. It is
	# recorded for statistics/history only; it grants nothing.
	if profile == null or character_id == &"" or not ProfileData.is_valid_key(String(character_id)):
		return false
	if _bounded(facts.get(FACT_BOSSES, 0), MAX_FACT_BOSSES) <= 0:
		return false
	return profile.add_to_set(BOSS_VICTORY_SET, character_id)


static func _bounded(value: Variant, maximum: int) -> int:
	if value is int:
		return clampi(int(value), 0, maximum)
	if value is float and is_finite(float(value)):
		return int(clampf(float(value), 0.0, float(maximum)))
	return 0
