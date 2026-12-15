extends RefCounted

# ---------------------------------------------------------------------------
# ProfileSkillTrees: the typed, bounded SKILL TREE section of a ProfileData
# (profile schema 3, docs/ARCHITECTURE.md "Skill trees"). Pure, preloaded by ProfileData
# (never a global class), no autoload identifiers, no file access.
#
# FIELDS (JSON object "skill_trees" of the profile file)
#   version     section version. Exactly VERSION (1) is read. A LARGER integer
#               was written by a newer game: from_dict() reports "future" and
#               the codec treats the whole file as FUTURE_SCHEMA (read-only,
#               never quarantined or replaced), exactly like a newer root
#               schema_version or a newer economy section. A missing, smaller,
#               negative or non-integral version is malformed (the file is
#               unreadable; the store recovers a backup).
#   characters  character id -> {node id -> {"rank": int, "paid": int}}
#               rank  owned rank of that node (1 .. MAX_RANK; a node at rank 0
#                     is simply absent)
#               paid  the Skill Points ACTUALLY PAID for the owned ranks (the
#                     refund ledger). A free respec refunds exactly this value,
#                     never a price recomputed from the current catalog, so a
#                     later price change can never fabricate or lose a refund.
#               Unknown node ids (a later game's nodes) and unknown character
#               ids are PRESERVED unchanged: they are never refunded, reset or
#               interpreted by this version.
#   retained    "ultimate.<id>" -> provenance: Ultimate ownership that existed
#               BEFORE the skill trees (the one-time schema-2 -> 3 snapshot,
#               SkillTreeMigration). Retained rights are permanent, cost
#               nothing, are never refundable and are never removed by a
#               respec. Provenances:
#                 "recorded"     a generic "ultimate.<id>" grant record existed
#                 "imported"     the schema-1 migration receipt held the right
#                 "boss_bridge"  the legacy first-option bridge was satisfied by
#                                verified per-character boss evidence
#   migration   {} for a profile that started on schema 3, otherwise
#               {"from_schema": 1 | 2}: the retained snapshot was taken once.
#
# PAID TREE ULTIMATES ARE NEVER RETAINED: a purchase only writes a node with
# its paid cost here; it never writes the generic grant record, the economy
# receipt or the retained map. A respec therefore removes paid-only
# ownership while retained ownership stays.
#
# BOUNDS: ranks 1..MAX_RANK, paid 0..MAX_PAID (the economy bound, below 2^53,
# JSON-exact), at most MAX_CHARACTERS characters, MAX_NODES nodes per
# character, MAX_RETAINED retained entries. from_dict() is STRICT: any
# malformed value rejects the section (and with it the file) instead of
# silently resetting a tree or inventing a refund.
# ---------------------------------------------------------------------------

const VERSION := 1
const MAX_SECTION_VERSION := 1000000
const MAX_KEY_LENGTH := 64
const MAX_CHARACTERS := 32
const MAX_NODES := 64
const MAX_RANK := 100
# The economy bound (ProfileEconomy.MAX_VALUE), duplicated so this section
# never depends on another section script.
const MAX_PAID := 1000000000000000
const MAX_RETAINED := 32
const MIGRATION_SCHEMAS := [1, 2]
const RETAINED_RECORDED := "recorded"
const RETAINED_IMPORTED := "imported"
const RETAINED_BOSS_BRIDGE := "boss_bridge"
const RETAINED_PROVENANCES := [RETAINED_RECORDED, RETAINED_IMPORTED, RETAINED_BOSS_BRIDGE]

var characters: Dictionary = {}
var retained: Dictionary = {}
var migration: Dictionary = {}


static func is_valid_key(key: String) -> bool:
	# Same stable-id rule as ProfileData.is_valid_key.
	if key.is_empty() or key.length() > MAX_KEY_LENGTH:
		return false
	for index in range(key.length()):
		var code := key.unicode_at(index)
		var lower := code >= 97 and code <= 122
		if index == 0:
			if not lower:
				return false
			continue
		if not (lower or (code >= 48 and code <= 57) or code == 95 or code == 46):
			return false
	return true


# ------------------------------------------------------------------ queries --

func rank(character_id: StringName, node_id: StringName) -> int:
	return int(_node(character_id, node_id).get("rank", 0))


func paid(character_id: StringName, node_id: StringName) -> int:
	return int(_node(character_id, node_id).get("paid", 0))


func node_ids(character_id: StringName) -> Array[StringName]:
	var result: Array[StringName] = []
	var nodes: Variant = characters.get(String(character_id), {})
	if nodes is Dictionary:
		var keys: Array = (nodes as Dictionary).keys()
		keys.sort()
		for key: Variant in keys:
			result.append(StringName(key))
	return result


func node_count(character_id: StringName) -> int:
	var nodes: Variant = characters.get(String(character_id), {})
	return (nodes as Dictionary).size() if nodes is Dictionary else 0


func has_retained(grant_id: StringName) -> bool:
	return retained.has(String(grant_id))


func retained_provenance(grant_id: StringName) -> String:
	return String(retained.get(String(grant_id), ""))


func has_migration() -> bool:
	return not migration.is_empty()


func can_store(character_id: StringName, node_id: StringName) -> bool:
	# Whether set_node() has room for this node (bounded maps).
	var character_key := String(character_id)
	if not is_valid_key(character_key) or not is_valid_key(String(node_id)):
		return false
	if not characters.has(character_key):
		return characters.size() < MAX_CHARACTERS
	var nodes: Dictionary = characters[character_key]
	return nodes.has(String(node_id)) or nodes.size() < MAX_NODES


func _node(character_id: StringName, node_id: StringName) -> Dictionary:
	var nodes: Variant = characters.get(String(character_id), {})
	if not nodes is Dictionary:
		return {}
	var entry: Variant = (nodes as Dictionary).get(String(node_id), {})
	return entry if entry is Dictionary else {}


# ---------------------------------------------------------------- mutators --
# Called only by SkillTreeRules AFTER it validated the whole mutation (wallet,
# rank and ledger), so these never fail for valid input; they still refuse
# out-of-bound values (returning false) instead of storing them.

func set_node(character_id: StringName, node_id: StringName, new_rank: int, new_paid: int) -> bool:
	if new_rank < 1 or new_rank > MAX_RANK or new_paid < 0 or new_paid > MAX_PAID:
		return false
	if not can_store(character_id, node_id):
		return false
	var character_key := String(character_id)
	var nodes: Dictionary = (characters.get(character_key, {}) as Dictionary).duplicate(true)
	nodes[String(node_id)] = {"rank": new_rank, "paid": new_paid}
	characters[character_key] = nodes
	return true


func clear_nodes(character_id: StringName, ids: Array) -> void:
	# Removes exactly these node ids of one character (respec of the supported
	# tree). Unknown node ids that are not listed are never touched.
	var character_key := String(character_id)
	if not characters.has(character_key):
		return
	var nodes: Dictionary = (characters[character_key] as Dictionary).duplicate(true)
	for id: Variant in ids:
		nodes.erase(String(id))
	if nodes.is_empty():
		characters.erase(character_key)
	else:
		characters[character_key] = nodes


# ----------------------------------------------------------------- codec --

func to_dict() -> Dictionary:
	var out_characters := {}
	for character_key: Variant in characters:
		var nodes: Dictionary = characters[character_key]
		var out_nodes := {}
		for node_key: Variant in nodes:
			var entry: Dictionary = nodes[node_key]
			out_nodes[node_key] = {"rank": int(entry.get("rank", 0)), "paid": int(entry.get("paid", 0))}
		out_characters[character_key] = out_nodes
	return {"version": VERSION, "characters": out_characters, "retained": retained.duplicate(true),
		"migration": migration.duplicate(true)}


static func from_dict(source: Variant) -> Dictionary:
	# STRICT. Returns {"ok": bool, "section": section or null, "reason": String,
	# "future": bool} (see the header).
	var script: GDScript = load("res://scripts/progression/profiles/profile_skill_trees.gd")
	var result := {"ok": false, "section": null, "reason": "", "future": false}
	if not source is Dictionary:
		result.reason = "skill tree section missing or not an object"
		return result
	var data: Dictionary = source
	var version := _int(data.get("version", null), MAX_SECTION_VERSION)
	if version > VERSION:
		result.future = true
		result.reason = "skill tree section version %d is newer than %d" % [version, VERSION]
		return result
	if version != VERSION:
		result.reason = "unsupported skill tree section version"
		return result
	# Untyped on purpose: this script has no global class name to type it by.
	var section = script.new()
	var raw_characters: Variant = data.get("characters", null)
	if not raw_characters is Dictionary or (raw_characters as Dictionary).size() > MAX_CHARACTERS:
		result.reason = "malformed skill tree characters"
		return result
	for character_key: Variant in raw_characters:
		var nodes: Variant = (raw_characters as Dictionary)[character_key]
		if not character_key is String or not is_valid_key(String(character_key)) or not nodes is Dictionary \
				or (nodes as Dictionary).size() > MAX_NODES:
			result.reason = "malformed skill tree character entry"
			return result
		var clean_nodes := {}
		for node_key: Variant in nodes:
			var entry: Variant = (nodes as Dictionary)[node_key]
			if not node_key is String or not is_valid_key(String(node_key)) or not entry is Dictionary \
					or (entry as Dictionary).size() != 2:
				result.reason = "malformed skill tree node"
				return result
			var node_rank := _int((entry as Dictionary).get("rank", null), MAX_RANK)
			var node_paid := _int((entry as Dictionary).get("paid", null), MAX_PAID)
			if node_rank < 1 or node_paid < 0:
				result.reason = "malformed skill tree node rank or ledger"
				return result
			clean_nodes[String(node_key)] = {"rank": node_rank, "paid": node_paid}
		if not clean_nodes.is_empty():
			section.characters[String(character_key)] = clean_nodes
	var raw_retained: Variant = data.get("retained", null)
	if not raw_retained is Dictionary or (raw_retained as Dictionary).size() > MAX_RETAINED:
		result.reason = "malformed retained rights"
		return result
	for key: Variant in raw_retained:
		var value: Variant = (raw_retained as Dictionary)[key]
		if not key is String or not is_valid_key(String(key)) or not value is String \
				or not RETAINED_PROVENANCES.has(String(value)):
			result.reason = "malformed retained right"
			return result
		section.retained[String(key)] = String(value)
	var raw_migration: Variant = data.get("migration", null)
	if not raw_migration is Dictionary:
		result.reason = "malformed skill tree migration marker"
		return result
	if not (raw_migration as Dictionary).is_empty():
		var from_schema := _int((raw_migration as Dictionary).get("from_schema", null), 1000000)
		if (raw_migration as Dictionary).size() != 1 or not MIGRATION_SCHEMAS.has(from_schema):
			result.reason = "unsupported skill tree migration marker"
			return result
		section.migration = {"from_schema": from_schema}
	result.ok = true
	result.section = section
	return result


static func _int(value: Variant, maximum: int) -> int:
	# Finite, integral, 0..maximum; anything else -1 (JSON numbers are floats).
	if value is int:
		return int(value) if int(value) >= 0 and int(value) <= maximum else -1
	if not value is float:
		return -1
	var number := float(value)
	if not is_finite(number) or number != floorf(number) or number < 0.0 or number > float(maximum):
		return -1
	return int(number)


# --------------------------------------------------------------- utilities --

func duplicate_section() -> RefCounted:
	var copy = (get_script() as GDScript).new()
	copy.characters = characters.duplicate(true)
	copy.retained = retained.duplicate(true)
	copy.migration = migration.duplicate(true)
	return copy


func equals(other) -> bool:
	return other != null and other.get_script() == get_script() and other.characters == characters \
		and other.retained == retained and other.migration == migration


func is_empty() -> bool:
	return characters.is_empty() and retained.is_empty() and migration.is_empty()
