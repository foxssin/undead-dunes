extends RefCounted

# ---------------------------------------------------------------------------
# UltimateRules: Ultimate unlock bookkeeping on ONE ProfileData. Pure and
# preloaded; GameProgress is the only production caller (it decides when to
# notify and save). Uses only existing profile aggregates:
#
#   unlocks  "ultimate.<id>" grant records (idempotent, never revoked)
#   sets     "boss_victory_characters": character ids with a VERIFIED regular
#            boss victory (fed by live runtime facts of an eligible run)
#
# P1 INTERIM BOUNDARY (Economy & Mastery Migration package; both options
# become skill-tree nodes in the later tree package, which is NOT part of
# this one):
#   FIRST OPTION (bridge): unlocked by the character's first verified
#   REGULAR (scheduled) boss victory. Live evidence: a runtime fact of an
#   eligible run whose cumulative "bosses_defeated" is > 0 adds the run's
#   character to the set at once. Existing evidence: the
#   "survival_victory_characters" set (a verified Survival win REQUIRES
#   slaying the scheduled finale boss with that very character). The global
#   aggregate "scheduled_bosses_defeated" is NEVER used: it names no
#   character.
#   SECOND OPTION: NO live unlock rule any more (the retired character
#   mastery is gone). It is available only through a RECORDED right: a grant
#   the profile already held, or one the one-time schema-1 migration
#   imported from legitimate legacy evidence (LegacyMasteryMigration). No
#   owned right is ever revoked.
#
# RECORDED RIGHTS (is_owned): the generic "ultimate.<id>" unlock record OR
# the migration receipt's "ultimates" map (ProfileEconomy). The receipt is
# authoritative for imported rights: a valid old profile whose bounded
# unlock map (ProfileData.MAX_RECORDS) was already full keeps every right it
# was due, without dropping any unknown unlock id. Imported rights are never
# refundable and have no live Mastery rule.
#
# is_unlocked() answers from a recorded right OR the live first-option rule,
# so boss evidence that exists before its grant was written is honoured
# without a load-time write. evaluate() records due grants (once).
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")

const BOSS_VICTORY_SET := &"boss_victory_characters"
# The verified Survival-win set of ProgressMetrics (named here, not imported,
# so this model never depends on the metrics script).
const SURVIVAL_VICTORY_SET := &"survival_victory_characters"
const FACT_CHARACTER := "character_id"
const FACT_BOSSES := "bosses_defeated"
const MAX_FACT_BOSSES := 10000


static func has_boss_victory(profile: ProfileData, character_id: StringName) -> bool:
	if profile == null or character_id == &"":
		return false
	return profile.set_has(BOSS_VICTORY_SET, character_id) or profile.set_has(SURVIVAL_VICTORY_SET, character_id)


static func requirement_met(profile: ProfileData, ultimate_id: StringName) -> bool:
	# The LIVE rule only (see P1 INTERIM BOUNDARY): the first option's boss
	# evidence. A retained-grant option has no live rule.
	if profile == null or not Catalog.has(ultimate_id):
		return false
	if Catalog.unlock_rule(ultimate_id) == Catalog.UNLOCK_BOSS:
		return has_boss_victory(profile, Catalog.character_of(ultimate_id))
	return false


static func is_owned(profile: ProfileData, ultimate_id: StringName) -> bool:
	# A RECORDED right: the generic grant record OR the one-time schema-1
	# migration receipt (ProfileEconomy.migration.ultimates). The receipt is
	# authoritative for imported rights even when the bounded generic unlock
	# map (ProfileData.MAX_RECORDS) had no room for the record.
	if profile == null or not Catalog.has(ultimate_id):
		return false
	var grant := Catalog.unlock_id(ultimate_id)
	return profile.has_unlock(grant) or (profile.economy != null and profile.economy.has_imported_right(grant))


static func is_unlocked(profile: ProfileData, ultimate_id: StringName) -> bool:
	if profile == null or not Catalog.has(ultimate_id):
		return false
	return is_owned(profile, ultimate_id) or requirement_met(profile, ultimate_id)


static func evaluate(profile: ProfileData) -> Array[StringName]:
	# Records every due grant once; returns the ULTIMATE ids granted now. An
	# imported right (receipt only) is already owned: never re-announced.
	var granted: Array[StringName] = []
	if profile == null:
		return granted
	for ultimate_id in Catalog.ids():
		if is_owned(profile, ultimate_id):
			continue
		if requirement_met(profile, ultimate_id) and profile.grant_unlock(Catalog.unlock_id(ultimate_id)):
			granted.append(ultimate_id)
	return granted


static func apply_boss_evidence(profile: ProfileData, character_id: StringName, facts: Dictionary) -> bool:
	# Live first-option evidence: a runtime/result fact of the run's FROZEN
	# character with at least one accepted scheduled boss kill.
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
