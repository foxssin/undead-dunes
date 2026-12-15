class_name ProfileCodec
extends RefCounted

# ---------------------------------------------------------------------------
# ProfileCodec: the versioned, validated JSON format of a ProfileData.
#
# FORMAT (schema version 2, UTF-8 JSON, keys sorted when written)
#   {
#     "format": "undead_dunes.profile",
#     "schema_version": 2,
#     "profile_id": "local",
#     "owner": {"kind": "local", "account": ""},
#     "revision": 4,
#     "grant_sequence": 2,
#     "counters": {"runs_completed": 3},
#     "bests": {"endless_best_seconds": 421},
#     "sets": {"survival_victory_characters": ["gunslinger"]},
#     "achievements": {"first_run_completed": 1},
#     "unlocks": {},
#     "economy": {"version": 1, "coins": 450, "coins_earned": 450,
#                 "coin_seconds": 0, "characters": {"gunslinger":
#                 {"points": 5, "points_earned": 5, "units": 1200}},
#                 "migration": {}},
#     "skill_trees": {"version": 1, "characters": {"gunslinger":
#                 {"gunslinger.weapon_damage": {"rank": 2, "paid": 3}}},
#                 "retained": {"ultimate.sun_lance": "boss_bridge"},
#                 "migration": {"from_schema": 2}},
#     "shared_progression": {"version": 1, "nodes": {"shared.insight":
#                 [{"payer": "gunslinger", "paid": 3}]},
#                 "retained": {"shared.rerolls": {"rank": 1,
#                 "provenance": "legacy_rerolls"}},
#                 "migration": {"from_schema": 3}},
#     "passive_loadouts": {"version": 1, "characters": {"gunslinger":
#                 ["warden_blades"]}, "migration": {"from_schema": 4}}
#   }
# (The current writer is schema 5; the example keys above are cumulative.)
# SCHEMA 3 (skill trees, docs/ARCHITECTURE.md "Skill trees") adds the typed skill tree
# section (ProfileSkillTrees). It is validated as STRICTLY as the economy: a
# missing or malformed section in a schema-3 file makes the file INVALID, a
# NEWER integral section "version" is FUTURE_SCHEMA (read-only). Both
# sections are parsed before either verdict, so a newer section is never
# mistaken for damage.
# The economy section (ProfileEconomy) is validated STRICTLY: a missing or
# malformed section in a schema-2 file makes the whole file INVALID, so the
# store recovers the newest valid copy instead of resetting a wallet. An
# economy section with a NEWER integral "version" than this game knows is
# FUTURE_SCHEMA (read-only, never quarantined or overwritten), exactly like
# a newer root schema_version (after the owner check).
#
# DECODING NEVER TRUSTS THE FILE. Plain JSON only (no Resource, no script, no
# Variant object decoding). Every generic number must be a finite,
# non-negative integer inside ProfileData.MAX_VALUE (economy amounts use the
# economy's own JSON-exact bound, ProfileEconomy.MAX_VALUE); every key a
# stable id; every
# collection bounded. A wrong root type, a missing/unknown "format", a
# missing owner or a malformed header makes the whole file INVALID (the
# store then recovers a backup and keeps the unreadable file aside). Bad
# individual entries are dropped and counted in "rejected", so one damaged
# counter cannot cost the player every achievement.
#
# VERSIONING
#   schema_version > SCHEMA_VERSION   FUTURE_SCHEMA: written by a newer game.
#                                     It is never interpreted or overwritten.
#   schema_version < 1 or not an int  INVALID
#   1 (pre-economy)                   validated exactly like before, then
#                                     upgraded by the ONE-TIME migration
#                                     LegacyMasteryMigration.migrate_v1() on
#                                     the freshly decoded private object:
#                                     retired mastery XP becomes Coins and
#                                     Skill Points, legitimate Ultimate rights
#                                     are materialized, and the receipt is
#                                     stored in the same economy section. The
#                                     next save writes schema 2, which is
#                                     never migrated again; decoding the same
#                                     schema-1 copy again yields the same
#                                     result, so a retry cannot pay twice.
#                                     It then continues with the 2 -> 3 step.
#   2 (economy, pre-tree)             the economy section is read exactly as
#                                     before (values unchanged), then
#                                     SkillTreeMigration.migrate_to_v3()
#                                     snapshots every Ultimate right that was
#                                     legitimate under schema 2 (generic grant,
#                                     economy migration receipt, or first-option boss
#                                     evidence of the retired bridge) as
#                                     retained ownership. The next save writes
#                                     schema 3, never migrated again.
#   3 (skill trees, pre-shared)       the economy and skill tree sections are
#                                     read exactly as before (every wallet,
#                                     paid ledger and retained Ultimate right
#                                     unchanged), then
#                                     SharedProgressionMigration.migrate_to_v4()
#                                     records the shared rights this older
#                                     profile proves (universal rerolls, a
#                                     verified Cistern clear, the exact
#                                     Thirsting Saint id) as free RETAINED
#                                     floors. Schemas 1 and 2 run their own
#                                     steps first and then the same snapshot.
# SCHEMA 4 (shared progression, docs/ARCHITECTURE.md "Shared progression") adds the typed
# "shared_progression" section (ProfileSharedProgression), validated as
# strictly as the other two sections: missing or malformed in a schema-4
# file = INVALID (backup recovery), a NEWER integral section version =
# FUTURE_SCHEMA (read-only). A schema-4 file is NEVER snapshotted again.
# SCHEMA 5 (passive loadouts, docs/ARCHITECTURE.md "Passives") adds the typed
# "passive_loadouts" section (ProfilePassiveLoadouts): each character's
# equipped passives. Validated as strictly as the other sections (missing or
# malformed in a schema-5 file = INVALID, a NEWER integral section version =
# FUTURE_SCHEMA, read-only). Schemas 1..4 run their own steps above first;
# then the section starts EMPTY with the marker {"from_schema": n} (nothing
# could be equipped before; no right or equipment is invented). Every older
# section keeps its exact values.
# A profile whose owner differs from the expected owner is FOREIGN_OWNER
# (checked BEFORE any migration: a foreign file is never interpreted).
# Pure model: no autoload identifiers, no file access.
# ---------------------------------------------------------------------------

enum Status { OK, INVALID, FUTURE_SCHEMA, FOREIGN_OWNER }

const Economy := preload("res://scripts/progression/profiles/profile_economy.gd")
const LegacyMigration := preload("res://scripts/progression/profiles/legacy_mastery_migration.gd")
const SkillTrees := preload("res://scripts/progression/profiles/profile_skill_trees.gd")
const TreeMigration := preload("res://scripts/progression/profiles/skill_tree_migration.gd")
const SharedProgression := preload("res://scripts/progression/profiles/profile_shared_progression.gd")
const SharedMigration := preload("res://scripts/progression/profiles/shared_progression_migration.gd")
const PassiveLoadouts := preload("res://scripts/progression/profiles/profile_passive_loadouts.gd")
const FORMAT := "undead_dunes.profile"
const SCHEMA_VERSION := 5
const ECONOMY_SCHEMA_VERSION := 2
const SKILL_TREE_SCHEMA_VERSION := 3
const SHARED_SCHEMA_VERSION := 4
const PASSIVE_LOADOUT_SCHEMA_VERSION := 5


static func encode(profile: ProfileData) -> String:
	var sets_out := {}
	for key: Variant in profile.sets:
		sets_out[key] = Array(PackedStringArray(profile.sets[key]))
	var data := {
		"format": FORMAT,
		"schema_version": SCHEMA_VERSION,
		"profile_id": profile.profile_id,
		"owner": {"kind": profile.owner_kind, "account": profile.owner_account},
		"revision": profile.revision,
		"grant_sequence": profile.grant_sequence,
		"counters": profile.counters.duplicate(),
		"bests": profile.bests.duplicate(),
		"sets": sets_out,
		"achievements": profile.achievements.duplicate(),
		"unlocks": profile.unlocks.duplicate(),
		"economy": profile.economy.to_dict(),
		"skill_trees": profile.skill_trees.to_dict(),
		"shared_progression": profile.shared_progression.to_dict(),
		"passive_loadouts": profile.passive_loadouts.to_dict(),
	}
	return JSON.stringify(data, "\t", true) + "\n"


static func decode(text: String, expected: ProfileOwner) -> Dictionary:
	# Returns {"status": Status, "profile": ProfileData or null,
	#          "revision": int, "version": int, "rejected": int, "reason": String}
	# "reason" is English developer text (never shown to players).
	var result := {"status": Status.INVALID, "profile": null, "revision": -1, "version": 0,
		"rejected": 0, "reason": ""}
	if text.strip_edges().is_empty():
		result.reason = "empty file"
		return result
	var parser := JSON.new()
	if parser.parse(text) != OK:
		result.reason = "not valid JSON (truncated or damaged)"
		return result
	var root: Variant = parser.data
	if not root is Dictionary:
		result.reason = "root is not an object"
		return result
	var data: Dictionary = root
	var marker: Variant = data.get("format", null)
	if not marker is String or String(marker) != FORMAT:
		result.reason = "unknown format marker"
		return result
	var version := bounded_int(data.get("schema_version", null), 1000000)
	if version < 1:
		result.reason = "missing or invalid schema_version"
		return result
	result.version = version
	if version > SCHEMA_VERSION:
		result.status = Status.FUTURE_SCHEMA
		result.revision = maxi(-1, bounded_int(data.get("revision", null), ProfileData.MAX_VALUE))
		result.reason = "schema version %d is newer than %d" % [version, SCHEMA_VERSION]
		return result
	data = _migrate(data, version)
	var profile_id: Variant = data.get("profile_id", null)
	var owner: Variant = data.get("owner", null)
	if not profile_id is String or not ProfileOwner.is_valid_profile_id(String(profile_id)) or not owner is Dictionary:
		result.reason = "missing profile id or owner"
		return result
	var owner_data: Dictionary = owner
	var kind: Variant = owner_data.get("kind", null)
	var account: Variant = owner_data.get("account", null)
	if not kind is String or not account is String or String(kind).length() > 16 \
			or String(account).length() > ProfileOwner.MAX_ACCOUNT_LENGTH:
		result.reason = "malformed owner"
		return result
	var revision := bounded_int(data.get("revision", null), ProfileData.MAX_VALUE)
	if revision < 0:
		result.reason = "missing or invalid revision"
		return result
	result.revision = revision
	if expected != null and (String(profile_id) != expected.profile_id or not expected.matches(String(kind), String(account))):
		result.status = Status.FOREIGN_OWNER
		result.reason = "profile belongs to %s/%s" % [String(kind), String(profile_id)]
		return result
	var profile := ProfileData.new()
	profile.profile_id = String(profile_id)
	profile.owner_kind = String(kind)
	profile.owner_account = String(account)
	profile.revision = revision
	profile.grant_sequence = maxi(0, bounded_int(data.get("grant_sequence", 0), ProfileData.MAX_VALUE))
	var rejected := 0
	rejected += _read_int_map(data.get("counters", {}), profile.counters, ProfileData.MAX_COUNTERS, 0)
	rejected += _read_int_map(data.get("bests", {}), profile.bests, ProfileData.MAX_BESTS, 0)
	rejected += _read_int_map(data.get("achievements", {}), profile.achievements, ProfileData.MAX_RECORDS, 1)
	rejected += _read_int_map(data.get("unlocks", {}), profile.unlocks, ProfileData.MAX_RECORDS, 1)
	rejected += _read_sets(data.get("sets", {}), profile.sets)
	# The grant counter must stay ahead of every recorded grant, so a later
	# grant never reuses an order number (a damaged counter is repaired).
	for records: Dictionary in [profile.achievements, profile.unlocks]:
		for key: Variant in records:
			profile.grant_sequence = maxi(profile.grant_sequence, int(records[key]))
	var parsed_economy := {}
	var parsed_trees := {}
	var parsed_shared := {}
	var parsed_loadouts := {}
	if version >= ECONOMY_SCHEMA_VERSION:
		parsed_economy = Economy.from_dict(data.get("economy", null))
	if version >= SKILL_TREE_SCHEMA_VERSION:
		parsed_trees = SkillTrees.from_dict(data.get("skill_trees", null))
	if version >= SHARED_SCHEMA_VERSION:
		parsed_shared = SharedProgression.from_dict(data.get("shared_progression", null))
	if version >= PASSIVE_LOADOUT_SCHEMA_VERSION:
		parsed_loadouts = PassiveLoadouts.from_dict(data.get("passive_loadouts", null))
	# A NEWER section (written by a newer game) is protected exactly like a
	# newer root schema: read-only, never quarantined, never replaced. Every
	# section is checked for "future" before any can be called damaged.
	# The owner was already verified above.
	for parsed: Dictionary in [parsed_economy, parsed_trees, parsed_shared, parsed_loadouts]:
		if bool(parsed.get("future", false)):
			result.status = Status.FUTURE_SCHEMA
			result.reason = String(parsed.reason)
			return result
	for parsed: Dictionary in [parsed_economy, parsed_trees, parsed_shared, parsed_loadouts]:
		if not parsed.is_empty() and not bool(parsed.ok):
			result.reason = String(parsed.reason)
			return result
	if version >= ECONOMY_SCHEMA_VERSION:
		profile.economy = parsed_economy.economy
	else:
		# Schema 1: the one-time economy migration on this private object.
		LegacyMigration.migrate_v1(profile)
	if version >= SKILL_TREE_SCHEMA_VERSION:
		profile.skill_trees = parsed_trees.section
	else:
		# Schema 1 (after the economy step) and schema 2: the one-time retained
		# Ultimate snapshot before the legacy boss-victory bridge is retired (header).
		TreeMigration.migrate_to_v3(profile, version)
	if version >= SHARED_SCHEMA_VERSION:
		profile.shared_progression = parsed_shared.section
	else:
		# Schemas 1, 2 and 3 (after their own steps above): the one-time shared
		# recognition snapshot (header). A schema-4 file never reaches it.
		SharedMigration.migrate_to_v4(profile, version)
	if version >= PASSIVE_LOADOUT_SCHEMA_VERSION:
		profile.passive_loadouts = parsed_loadouts.section
	else:
		# Schemas 1..4 (after their own steps above): an EMPTY loadout section
		# with its marker. A schema-5 file never reaches this.
		profile.passive_loadouts = PassiveLoadouts.migrated(version)
	result.status = Status.OK
	result.profile = profile
	result.rejected = rejected
	return result


static func bounded_int(value: Variant, maximum: int) -> int:
	# JSON numbers arrive as floats. Accept only finite, integral values in
	# 0..maximum; anything else (strings, bools, NaN, 1.5, -3) returns -1.
	if value is int:
		var whole := int(value)
		return whole if whole >= 0 and whole <= maximum else -1
	if not value is float:
		return -1
	var number := float(value)
	if not is_finite(number) or number != floorf(number) or number < 0.0 or number > float(maximum):
		return -1
	return int(number)


static func _read_int_map(source: Variant, target: Dictionary, limit: int, minimum: int) -> int:
	# Copies valid "key": integer entries (sorted for determinism) and
	# returns how many entries were rejected.
	if not source is Dictionary:
		return 1
	var entries: Dictionary = source
	var keys: Array = entries.keys()
	keys.sort()
	var rejected := 0
	for key: Variant in keys:
		if not key is String or not ProfileData.is_valid_key(String(key)) or target.size() >= limit:
			rejected += 1
			continue
		var amount := bounded_int(entries[key], ProfileData.MAX_VALUE)
		if amount < minimum:
			rejected += 1
			continue
		target[String(key)] = amount
	return rejected


static func _read_sets(source: Variant, target: Dictionary) -> int:
	if not source is Dictionary:
		return 1
	var entries: Dictionary = source
	var keys: Array = entries.keys()
	keys.sort()
	var rejected := 0
	for key: Variant in keys:
		var list: Variant = entries[key]
		if not key is String or not ProfileData.is_valid_key(String(key)) or not list is Array \
				or target.size() >= ProfileData.MAX_SETS:
			rejected += 1
			continue
		var values := PackedStringArray()
		for item: Variant in (list as Array):
			if not item is String or not ProfileData.is_valid_key(String(item)) or values.has(String(item)) \
					or values.size() >= ProfileData.MAX_SET_ENTRIES:
				rejected += 1
				continue
			values.append(String(item))
		values.sort()
		target[String(key)] = values
	return rejected


static func _migrate(data: Dictionary, from_version: int) -> Dictionary:
	# Raw-JSON upgrade chain (runs BEFORE validation). The 1 -> 2 step needs
	# no raw change: schema 1 shares every schema-2 field except "economy",
	# which decode() builds on the validated object (LegacyMigration). A
	# future version 3 adds a raw branch here, for example:
	#   if version == 2:
	#       data = _migrate_2_to_3(data)
	#       version = 3
	# Never drop earned achievements or unlocks during a migration.
	var version := from_version
	while version < SCHEMA_VERSION:
		version += 1
	return data
