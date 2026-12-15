extends RefCounted

# ---------------------------------------------------------------------------
# LegacyMasteryMigration: MIGRATION-ONLY reader of the retired character
# mastery (profile schema 1). Called exclusively by ProfileCodec.decode() on
# the freshly decoded, PRIVATE ProfileData of a schema-1 file; never during
# gameplay, never on a live profile. Pure, preloaded, no autoload
# identifiers, no file access. Details: docs/ARCHITECTURE.md "Meta economy".
#
# WHAT IT CONVERTS (exactly once per durable copy)
#   counters "mastery_xp.<character id>" of the three stable characters
#   (gunslinger / scattergunner / desert_reaper = gameplay ids 0/1/2):
#     1 old XP  -> 1 GLOBAL Coin (summed over the characters, never copied
#                  into each character)
#     1 old XP  -> 9 point units of THE SAME character (200 XP = 1 Skill
#                  Point; the remainder is kept, 100 XP = half a point)
#   No cap: a veteran keeps every converted point (surplus stays banked).
#   The converted counters are removed from the generic counters and their
#   values recorded in the receipt (economy.migration.legacy_mastery_xp).
#   A "mastery_xp.<id>" counter of an id that is not one of the three
#   characters is NOT credited and stays untouched (preserved unknown data).
#
# ULTIMATE RIGHTS (evaluated BEFORE the old mastery gate disappears)
#   recorded "ultimate.<id>" grant      kept, provenance "recorded" (also a
#                                        grant made under the retired 985-XP
#                                        curve: grants are never revoked)
#   first option, no grant, verified     granted, "boss_evidence" (the
#   per-character boss evidence          character's id in
#                                        boss_victory_characters or
#                                        survival_victory_characters; the
#                                        global boss COUNT never proves
#                                        anything for one character)
#   second option, no grant, legacy XP   granted, "legacy_mastery_level"
#   >= LEGACY_SECOND_ULTIMATE_XP (3000,  (the CURRENT level-5 threshold of the
#   level 5)                             Mastery Pacing table; no fallback to
#                                        the retired 985 curve)
#   otherwise                            nothing (no free unlock)
#   Imported rights cost nothing and are never refundable.
#
# CAPACITY: every right due above is recorded in the receipt
# (economy.migration.ultimates), which UltimateRules.is_owned() consults.
# The generic "ultimate.<id>" record is also written when the bounded unlock
# map (ProfileData.MAX_RECORDS) has room. A valid old profile whose unlock
# map is already full of (unknown) ids keeps ALL its due rights through the
# receipt, keeps every unknown id, and is never quarantined.
#
# AMOUNTS: each legacy counter is at most 1,000,000,000 (the schema-1
# bound), so the global sum is at most 3,000,000,000 Coins. It is credited
# EXACTLY: the economy's own bound (ProfileEconomy.MAX_VALUE) is far above
# it, so no valid legacy credit is ever clipped.
#
# CURE / INSIGHT: schema 1 persists RECOGNITION EVIDENCE only, never a
# permanent Cure ownership or an exact permanent Insight rank (both were
# run-only state). Evidence it does keep and that this migration leaves
# untouched for later recognition rules: the verified challenge
# counter "cistern_trials_cleared" (ProgressMetrics), the optional boss
# counter "optional_boss_victories" and the set "optional_bosses_defeated"
# (boss ids). This migration converts none of it and grants no permanent Cure or Insight
# right.
#
# IDEMPOTENCE: the credits and the receipt are written into the SAME
# economy section of the SAME decoded object; the store persists it as a
# schema-2 file, which is never migrated again. Decoding the same schema-1
# copy twice yields the same result, so a retried or recovered load cannot
# multiply anything.
# ---------------------------------------------------------------------------

const Economy := preload("res://scripts/progression/profiles/profile_economy.gd")
const UltimateCatalog := preload("res://scripts/ultimates/ultimate_catalog.gd")

const LEGACY_COUNTER_PREFIX := "mastery_xp."
# Level 5 of the retired Mastery Pacing table (the threshold in force when
# the mastery system was removed).
const LEGACY_SECOND_ULTIMATE_XP := 3000
const UNITS_PER_LEGACY_XP := 9
const BOSS_EVIDENCE_SETS: Array[StringName] = [&"boss_victory_characters", &"survival_victory_characters"]


static func character_ids() -> Array[StringName]:
	# The three stable character ids, in a fixed order.
	var ids: Array[StringName] = []
	for key: Variant in UltimateCatalog.BY_CHARACTER:
		ids.append(StringName(key))
	ids.sort()
	return ids


static func legacy_xp(profile: ProfileData, character_id: StringName) -> int:
	if profile == null:
		return 0
	return clampi(profile.get_counter(StringName(LEGACY_COUNTER_PREFIX + String(character_id))), 0, Economy.MAX_LEGACY_XP)


static func has_boss_evidence(profile: ProfileData, character_id: StringName) -> bool:
	for set_id in BOSS_EVIDENCE_SETS:
		if profile.set_has(set_id, character_id):
			return true
	return false


static func migrate_v1(profile: ProfileData) -> void:
	# See the header. `profile` must be a private, just-decoded schema-1 copy.
	if profile == null or profile.economy.has_migration():
		return
	var economy: Economy = profile.economy
	var xp_receipt := {}
	var total_coins := 0
	for character_id in character_ids():
		var xp := legacy_xp(profile, character_id)
		var key := LEGACY_COUNTER_PREFIX + String(character_id)
		if not profile.counters.has(key):
			continue
		xp_receipt[String(character_id)] = xp
		total_coins = Economy.saturating_add(total_coins, xp)
		economy.credit_units(character_id, xp * UNITS_PER_LEGACY_XP)
	economy.credit_coins(total_coins)
	var ultimates := {}
	for ultimate_id in UltimateCatalog.ids():
		var grant := UltimateCatalog.unlock_id(ultimate_id)
		var character_id := UltimateCatalog.character_of(ultimate_id)
		var provenance := ""
		if profile.has_unlock(grant):
			provenance = Economy.PROVENANCE_RECORDED
		elif UltimateCatalog.slot_of(ultimate_id) == 0:
			if has_boss_evidence(profile, character_id):
				provenance = Economy.PROVENANCE_BOSS
		elif legacy_xp(profile, character_id) >= LEGACY_SECOND_ULTIMATE_XP:
			provenance = Economy.PROVENANCE_LEGACY_LEVEL
		if provenance.is_empty():
			continue
		# The RECEIPT is the authoritative record of the right (see the
		# header, CAPACITY). The generic unlock record is written as well when
		# the bounded map has room; when it is full (a valid old profile with
		# MAX_RECORDS unknown unlock ids) the right lives in the receipt alone
		# and no unknown id is ever dropped to make room.
		if provenance != Economy.PROVENANCE_RECORDED:
			profile.grant_unlock(grant)
		ultimates[String(grant)] = provenance
	# The retired counters leave the generic map only after their values are
	# in the receipt (no live mastery state survives).
	for character_id: String in xp_receipt:
		profile.counters.erase(LEGACY_COUNTER_PREFIX + character_id)
	economy.migration = {"from_schema": Economy.MIGRATION_FROM_SCHEMA, "coins": total_coins,
		"legacy_mastery_xp": xp_receipt, "ultimates": ultimates}
