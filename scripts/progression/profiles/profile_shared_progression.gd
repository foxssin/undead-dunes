extends RefCounted

# ---------------------------------------------------------------------------
# ProfileSharedProgression: the typed, bounded SHARED PROGRESSION section of a
# ProfileData (profile schema 4, docs/ARCHITECTURE.md "Shared progression").
# Pure, preloaded by ProfileData (never a global class), no autoload
# identifiers, no file access.
#
# Shared nodes are owned ONCE for all three characters. A rank is either a
# free RETAINED floor (recognised from a pre-schema-4 profile) or a PAID rank
# above that floor, bought with ONE character's Skill Points.
#
# FIELDS (JSON object "shared_progression" of the profile file)
#   version    section version. Exactly VERSION (1) is read. A LARGER integer
#              was written by a newer game: from_dict() reports "future" and
#              the codec treats the whole file as FUTURE_SCHEMA (read-only,
#              never quarantined or replaced). A missing, smaller, negative
#              or non-integral version is malformed (the file is unreadable;
#              the store recovers the newest valid copy).
#   nodes      node id -> [{"payer": character id, "paid": int}, ...]
#              The PAID LEDGER, one entry per paid rank in purchase order.
#              Entry i is rank (retained floor + i + 1). "payer" is the
#              character whose Skill Points paid it, "paid" the points
#              ACTUALLY paid (the shared respec refunds exactly this to exactly
#              that payer, never today's catalog price, never the character
#              shown in the menu). Unknown node ids (a later game's content)
#              are PRESERVED unchanged and never applied or refunded.
#   retained   node id -> {"rank": int, "provenance": String}
#              Free floors recognised ONCE from an older profile
#              (SharedProgressionMigration). Never paid, never refunded,
#              never removed by a respec. Provenances:
#                "legacy_rerolls"   every pre-schema-4 profile had the three
#                                   universal level-up rerolls
#                "cistern_clear"    a recorded verified Cistern trial clear
#                "thirsting_saint"  the exact historical optional boss id in
#                                   optional_bosses_defeated (it required
#                                   Insight 3)
#   migration  {} for a profile that started on schema 4, otherwise
#              {"from_schema": 1 | 2 | 3}: the retained snapshot was taken.
#
# There are NO loose generic counters per node: everything lives here.
#
# BOUNDS: ledger length 1..MAX_LEDGER per stored node, paid 0..MAX_PAID (the
# economy bound, JSON-exact), retained rank 1..MAX_RANK, MAX_NODES ledgers,
# MAX_RETAINED floors. from_dict() is STRICT: any malformed value rejects the
# section (and with it the file) instead of silently resetting ownership or
# inventing a refund.
#
# COPY / EQUALITY / EMPTINESS (intentional, tested): duplicate_section() is a
# DEEP copy (no shared Array/Dictionary with the original); equals() compares
# every field by value; is_empty() is true only without ledgers, floors and a
# migration marker (a migrated old profile is therefore never "empty").
# ---------------------------------------------------------------------------

const VERSION := 1
const MAX_SECTION_VERSION := 1000000
const MAX_KEY_LENGTH := 64
const MAX_NODES := 32
const MAX_LEDGER := 16
const MAX_RANK := 16
# The economy bound (ProfileEconomy.MAX_VALUE), duplicated so this section
# never depends on another section script.
const MAX_PAID := 1000000000000000
const MAX_RETAINED := 16
const MIGRATION_SCHEMAS := [1, 2, 3]
const RETAINED_LEGACY_REROLLS := "legacy_rerolls"
const RETAINED_CISTERN_CLEAR := "cistern_clear"
const RETAINED_SAINT_INSIGHT := "thirsting_saint"
const RETAINED_PROVENANCES := [RETAINED_LEGACY_REROLLS, RETAINED_CISTERN_CLEAR, RETAINED_SAINT_INSIGHT]

var nodes: Dictionary = {}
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

func paid_ranks(node_id: StringName) -> int:
	var entries: Variant = nodes.get(String(node_id), [])
	return (entries as Array).size() if entries is Array else 0


func ledger(node_id: StringName) -> Array:
	# A deep COPY of one node's paid ledger ([] when none).
	var entries: Variant = nodes.get(String(node_id), [])
	return (entries as Array).duplicate(true) if entries is Array else []


func paid_total(node_id: StringName) -> int:
	var total := 0
	for entry: Variant in ledger(node_id):
		total = mini(MAX_PAID, total + int((entry as Dictionary).get("paid", 0)))
	return total


func retained_rank(node_id: StringName) -> int:
	var entry: Variant = retained.get(String(node_id), {})
	return int((entry as Dictionary).get("rank", 0)) if entry is Dictionary else 0


func retained_provenance(node_id: StringName) -> String:
	var entry: Variant = retained.get(String(node_id), {})
	return String((entry as Dictionary).get("provenance", "")) if entry is Dictionary else ""


func stored_rank(node_id: StringName) -> int:
	# Raw owned rank (retained floor + paid ranks); callers clamp to the
	# catalog maximum (SharedProgressionRules.effective_rank).
	return retained_rank(node_id) + paid_ranks(node_id)


func has_migration() -> bool:
	return not migration.is_empty()


func node_ids() -> Array[StringName]:
	var result: Array[StringName] = []
	var keys: Array = nodes.keys()
	keys.sort()
	for key: Variant in keys:
		result.append(StringName(key))
	return result


func can_append(node_id: StringName, amount: int) -> bool:
	# Whether append_rank() has room (bounded maps and ledgers).
	var key := String(node_id)
	if not is_valid_key(key) or amount < 0 or amount > MAX_PAID:
		return false
	if not nodes.has(key):
		return nodes.size() < MAX_NODES
	return paid_ranks(node_id) < MAX_LEDGER


# ---------------------------------------------------------------- mutators --
# Called only by SharedProgressionRules / SharedProgressionMigration AFTER the
# whole mutation was validated; they still refuse out-of-bound values.

func append_rank(node_id: StringName, payer: StringName, amount: int) -> bool:
	if not can_append(node_id, amount) or not is_valid_key(String(payer)):
		return false
	var key := String(node_id)
	var entries: Array = ledger(node_id)
	entries.append({"payer": String(payer), "paid": amount})
	nodes[key] = entries
	return true


func clear_ledgers(ids: Array) -> void:
	# Removes exactly these node ids' paid ledgers (shared respec of the
	# supported catalog). Unknown node ids that are not listed and every
	# retained floor are never touched.
	for id: Variant in ids:
		nodes.erase(String(id))


func set_retained(node_id: StringName, rank: int, provenance: String) -> bool:
	if not is_valid_key(String(node_id)) or rank < 1 or rank > MAX_RANK \
			or not RETAINED_PROVENANCES.has(provenance):
		return false
	if not retained.has(String(node_id)) and retained.size() >= MAX_RETAINED:
		return false
	retained[String(node_id)] = {"rank": rank, "provenance": provenance}
	return true


# ----------------------------------------------------------------- codec --

func to_dict() -> Dictionary:
	var out_nodes := {}
	for key: Variant in nodes:
		var out_ledger: Array = []
		for entry: Variant in (nodes[key] as Array):
			out_ledger.append({"payer": String((entry as Dictionary).get("payer", "")),
				"paid": int((entry as Dictionary).get("paid", 0))})
		out_nodes[key] = out_ledger
	var out_retained := {}
	for key: Variant in retained:
		var entry: Dictionary = retained[key]
		out_retained[key] = {"rank": int(entry.get("rank", 0)), "provenance": String(entry.get("provenance", ""))}
	return {"version": VERSION, "nodes": out_nodes, "retained": out_retained, "migration": migration.duplicate(true)}


static func from_dict(source: Variant) -> Dictionary:
	# STRICT. Returns {"ok": bool, "section": section or null, "reason": String,
	# "future": bool} (see the header).
	var script: GDScript = load("res://scripts/progression/profiles/profile_shared_progression.gd")
	var result := {"ok": false, "section": null, "reason": "", "future": false}
	if not source is Dictionary:
		result.reason = "shared progression section missing or not an object"
		return result
	var data: Dictionary = source
	var version := _int(data.get("version", null), MAX_SECTION_VERSION)
	if version > VERSION:
		result.future = true
		result.reason = "shared progression section version %d is newer than %d" % [version, VERSION]
		return result
	if version != VERSION:
		result.reason = "unsupported shared progression section version"
		return result
	# Untyped on purpose: this script has no global class name to type it by.
	var section = script.new()
	var raw_nodes: Variant = data.get("nodes", null)
	if not raw_nodes is Dictionary or (raw_nodes as Dictionary).size() > MAX_NODES:
		result.reason = "malformed shared nodes"
		return result
	for key: Variant in raw_nodes:
		var raw_ledger: Variant = (raw_nodes as Dictionary)[key]
		if not key is String or not is_valid_key(String(key)) or not raw_ledger is Array \
				or (raw_ledger as Array).is_empty() or (raw_ledger as Array).size() > MAX_LEDGER:
			result.reason = "malformed shared ledger"
			return result
		var clean: Array = []
		for entry: Variant in (raw_ledger as Array):
			if not entry is Dictionary or (entry as Dictionary).size() != 2:
				result.reason = "malformed shared ledger entry"
				return result
			var payer: Variant = (entry as Dictionary).get("payer", null)
			var paid := _int((entry as Dictionary).get("paid", null), MAX_PAID)
			if not payer is String or not is_valid_key(String(payer)) or paid < 0:
				result.reason = "malformed shared ledger payer or amount"
				return result
			clean.append({"payer": String(payer), "paid": paid})
		section.nodes[String(key)] = clean
	var raw_retained: Variant = data.get("retained", null)
	if not raw_retained is Dictionary or (raw_retained as Dictionary).size() > MAX_RETAINED:
		result.reason = "malformed shared retained floors"
		return result
	for key: Variant in raw_retained:
		var entry: Variant = (raw_retained as Dictionary)[key]
		if not key is String or not is_valid_key(String(key)) or not entry is Dictionary \
				or (entry as Dictionary).size() != 2:
			result.reason = "malformed shared retained floor"
			return result
		var rank := _int((entry as Dictionary).get("rank", null), MAX_RANK)
		var provenance: Variant = (entry as Dictionary).get("provenance", null)
		if rank < 1 or not provenance is String or not RETAINED_PROVENANCES.has(String(provenance)):
			result.reason = "malformed shared retained rank or provenance"
			return result
		section.retained[String(key)] = {"rank": rank, "provenance": String(provenance)}
	var raw_migration: Variant = data.get("migration", null)
	if not raw_migration is Dictionary:
		result.reason = "malformed shared migration marker"
		return result
	if not (raw_migration as Dictionary).is_empty():
		var from_schema := _int((raw_migration as Dictionary).get("from_schema", null), 1000000)
		if (raw_migration as Dictionary).size() != 1 or not MIGRATION_SCHEMAS.has(from_schema):
			result.reason = "unsupported shared migration marker"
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
	copy.nodes = nodes.duplicate(true)
	copy.retained = retained.duplicate(true)
	copy.migration = migration.duplicate(true)
	return copy


func equals(other) -> bool:
	return other != null and other.get_script() == get_script() and other.nodes == nodes \
		and other.retained == retained and other.migration == migration


func is_empty() -> bool:
	return nodes.is_empty() and retained.is_empty() and migration.is_empty()
