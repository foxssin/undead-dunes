extends RefCounted

# ---------------------------------------------------------------------------
# SkillTreeMigration: MIGRATION-ONLY snapshot of the Ultimate ownership that
# was legitimate BEFORE the skill trees (profile schema 1/2 -> 3,
# docs/ARCHITECTURE.md "Skill trees"). Called exclusively by ProfileCodec.decode() on the
# freshly decoded, PRIVATE ProfileData of a schema-1 file (AFTER the one-time
# LegacyMasteryMigration) or a schema-2 file. Never during gameplay. Pure,
# preloaded, no autoload identifiers, no file access.
#
# WHY: schema 3 retires the legacy live boss-victory bridge (a character's first regular boss
# victory unlocked its first Ultimate for free). Before that rule disappears,
# every right a schema-1/2 profile legitimately held is captured as RETAINED
# ownership (ProfileSkillTrees.retained), permanent, free and never
# refundable:
#   "recorded"     the generic "ultimate.<id>" grant record exists
#   "imported"     the schema-1 migration receipt (economy.migration.ultimates)
#                  holds the right (also when the full generic unlock map had
#                  no room for the record)
#   "boss_bridge"  FIRST option only: verified per-character evidence in
#                  boss_victory_characters or survival_victory_characters
#                  (the legacy bridge answered "unlocked" for it even when the
#                  bounded generic grant map prevented a record)
# The second option has no live rule in schema 2, so it is retained only
# through a record or the receipt. Nothing else (the global boss COUNT, XP,
# Coins, points) ever creates a right.
#
# FROZEN HISTORY: the six Ultimate ids, their owners and slots are frozen in
# LEGACY_ULTIMATES (the content that existed when the bridge was retired), so
# a future catalog entry can never be granted by this migration by accident.
#
# What it does NOT touch: the economy section (Coins, points, earned totals,
# remainders, the economy migration receipt) stays byte-equivalent in value; the generic
# unlock map, counters, sets and achievements stay unchanged (no record is
# added or removed, unknown ids are preserved). Paid tree nodes are never
# created here.
#
# IDEMPOTENCE: the snapshot and its marker (skill_trees.migration) live in the
# same section of the same decoded object; the store persists it as a
# schema-3 file, which is never migrated again. Decoding the same older copy
# again yields the identical result.
# ---------------------------------------------------------------------------

const Trees := preload("res://scripts/progression/profiles/profile_skill_trees.gd")

const GRANT_PREFIX := "ultimate."
# id -> [owner character id, slot]; frozen (see FROZEN HISTORY).
const LEGACY_ULTIMATES := {
	"sun_lance": ["gunslinger", 0],
	"gravity_core": ["gunslinger", 1],
	"crossfire": ["scattergunner", 0],
	"dragon_breath": ["scattergunner", 1],
	"titan_scythe": ["desert_reaper", 0],
	"last_harvest": ["desert_reaper", 1],
}
const BOSS_EVIDENCE_SETS: Array[StringName] = [&"boss_victory_characters", &"survival_victory_characters"]


static func legacy_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for key: Variant in LEGACY_ULTIMATES:
		ids.append(StringName(key))
	ids.sort()
	return ids


static func has_boss_evidence(profile: ProfileData, character_id: StringName) -> bool:
	for set_id in BOSS_EVIDENCE_SETS:
		if profile.set_has(set_id, character_id):
			return true
	return false


static func provenance_for(profile: ProfileData, ultimate_id: StringName) -> String:
	# The retained provenance this older profile proves for one legacy
	# Ultimate ("" = no right).
	if profile == null or not LEGACY_ULTIMATES.has(String(ultimate_id)):
		return ""
	var grant := StringName(GRANT_PREFIX + String(ultimate_id))
	if profile.has_unlock(grant):
		return Trees.RETAINED_RECORDED
	if profile.economy != null and profile.economy.has_imported_right(grant):
		return Trees.RETAINED_IMPORTED
	var owner_and_slot: Array = LEGACY_ULTIMATES[String(ultimate_id)]
	if int(owner_and_slot[1]) == 0 and has_boss_evidence(profile, StringName(owner_and_slot[0])):
		return Trees.RETAINED_BOSS_BRIDGE
	return ""


static func migrate_to_v3(profile: ProfileData, from_schema: int) -> void:
	# See the header. `profile` must be a private, just-decoded older copy.
	if profile == null or profile.skill_trees.has_migration():
		return
	var retained := {}
	for ultimate_id in legacy_ids():
		var provenance := provenance_for(profile, ultimate_id)
		if not provenance.is_empty():
			retained[GRANT_PREFIX + String(ultimate_id)] = provenance
	profile.skill_trees.retained = retained
	profile.skill_trees.migration = {"from_schema": clampi(from_schema, 1, 2)}
