extends RefCounted

# ---------------------------------------------------------------------------
# SharedProgressionMigration: MIGRATION-ONLY recognition of the shared rights
# a profile legitimately had BEFORE the shared nodes (profile schema 1/2/3 ->
# 4, docs/ARCHITECTURE.md "Shared progression"). Called exclusively by
# ProfileCodec.decode() on the freshly decoded, PRIVATE ProfileData of a
# schema-1/2/3 file, AFTER the existing economy (schema 1) and Ultimate
# (schema 1/2) migrations. Never during gameplay; a schema-4 file is never
# snapshotted again. Pure, preloaded, no autoload identifiers, no file access.
#
# RECOGNISED HISTORY (frozen; free RETAINED floors, never paid, never refunded)
#   shared.rerolls rank 1        "legacy_rerolls": every legitimate pre-4
#                                profile played with three universal level-up
#                                rerolls per run, even an otherwise empty one
#   shared.cure_capacity rank 1  "cistern_clear": the counter
#                                cistern_trials_cleared >= 1 (a verified clear
#                                was recorded). This recognises the earned
#                                clear; it does not claim its old chest was
#                                opened. Never rank 2, never a starting Cure.
#   shared.insight rank 3        "thirsting_saint": the SET
#                                optional_bosses_defeated contains EXACTLY the
#                                historical id "thirsting_saint" (that
#                                encounter required Insight 3)
# NOTHING ELSE is evidence: the generic optional_boss_victories counter, boss
# totals, time, XP, Forgotten Shelter counters, unknown optional ids and run
# snapshots never prove an Insight rank, so without the exact Saint id no
# Insight is granted. Old profiles never get a free starting Cure, a third
# slot or passive slots, and no Coins or Skill Points are converted from
# these counters.
#
# FROZEN: the node ids, counter / set keys, the boss id and the ranks are
# constants here, so a future catalog change can never make this migration
# grant new content.
#
# What it does NOT touch: the economy section, the skill tree section, the
# generic counters / sets / unlocks / achievements (byte-equivalent values).
#
# IDEMPOTENCE: the floors and their marker live in the same section of the
# same decoded object; the store persists it as schema 4, which is never
# migrated again. Decoding the same older copy again yields the same result.
# ---------------------------------------------------------------------------

const Shared := preload("res://scripts/progression/profiles/profile_shared_progression.gd")

const NODE_REROLLS := &"shared.rerolls"
const NODE_CURE_CAPACITY := &"shared.cure_capacity"
const NODE_INSIGHT := &"shared.insight"
const COUNTER_CISTERN := &"cistern_trials_cleared"
const SET_OPTIONAL_BOSSES := &"optional_bosses_defeated"
const SAINT_ID := &"thirsting_saint"
const REROLLS_RANK := 1
const CISTERN_CAPACITY_RANK := 1
const SAINT_INSIGHT_RANK := 3


static func recognized(profile: ProfileData) -> Dictionary:
	# Pure: node id -> [rank, provenance] this OLDER profile proves.
	var result := {NODE_REROLLS: [REROLLS_RANK, Shared.RETAINED_LEGACY_REROLLS]}
	if profile == null:
		return result
	if profile.get_counter(COUNTER_CISTERN) >= 1:
		result[NODE_CURE_CAPACITY] = [CISTERN_CAPACITY_RANK, Shared.RETAINED_CISTERN_CLEAR]
	if profile.set_has(SET_OPTIONAL_BOSSES, SAINT_ID):
		result[NODE_INSIGHT] = [SAINT_INSIGHT_RANK, Shared.RETAINED_SAINT_INSIGHT]
	return result


static func migrate_to_v4(profile: ProfileData, from_schema: int) -> void:
	# See the header. `profile` must be a private, just-decoded older copy.
	if profile == null or profile.shared_progression.has_migration():
		return
	var section: Shared = Shared.new()
	var floors := recognized(profile)
	var ids: Array = floors.keys()
	ids.sort()
	for id: Variant in ids:
		var floor_data: Array = floors[id]
		section.set_retained(StringName(id), int(floor_data[0]), String(floor_data[1]))
	section.migration = {"from_schema": clampi(from_schema, 1, 3)}
	profile.shared_progression = section
