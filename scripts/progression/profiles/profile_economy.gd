extends RefCounted

# ---------------------------------------------------------------------------
# ProfileEconomy: the typed, bounded ECONOMY section of a ProfileData
# (profile schema 2, docs/META_ECONOMY.md). Pure, preloaded by ProfileData
# (never a global class), no autoload identifiers, no file access.
#
# FIELDS (JSON object "economy" of the profile file)
#   version        section version. Exactly VERSION (1) is read. A LARGER
#                  integer was written by a newer game: from_dict() reports
#                  "future" and the codec treats the whole file as
#                  FUTURE_SCHEMA (read-only, never quarantined or replaced),
#                  exactly like a newer root schema_version. A missing,
#                  smaller, negative or non-integral version is malformed
#                  (the file is unreadable; the store recovers a backup)
#   coins          the GLOBAL spendable wallet (shared by every character)
#   coins_earned   lifetime credited Coins (monotonic TELEMETRY; coins <=
#                  coins_earned). It saturates at MAX_VALUE but never limits
#                  income: only the WALLET ceiling does (see credit_coins)
#   coin_seconds   LEGACY, INERT (Coin Rewards): the qualified-second
#                  remainder of the retired time Coins (0 .. COIN_SECONDS - 1).
#                  Still read, validated and written unchanged, but no
#                  production path credits from it any more, so an old
#                  remainder can never mint a Coin (MetaEconomyRules LEGACY
#                  COIN REMAINDER)
#   characters     character id -> {"points": spendable Skill Points,
#                  "points_earned": lifetime credited points (points <=
#                  points_earned), "units": fractional point remainder in
#                  1/POINT_UNITS of a point (0 .. POINT_UNITS - 1)}
#   migration      {} for a profile that started on schema 2, otherwise the
#                  ONE-TIME schema-1 migration receipt (provenance):
#                    "from_schema"        1
#                    "coins"              Coins credited by the migration
#                    "legacy_mastery_xp"  character id -> retired mastery XP
#                                         that was converted
#                    "ultimates"          "ultimate.<id>" -> provenance:
#                                         "recorded"            the grant existed
#                                         "boss_evidence"       restored from a
#                                                               verified boss win
#                                         "legacy_mastery_level" restored from
#                                                               legacy level 5
#                  The "ultimates" map is the AUTHORITATIVE record of every
#                  imported right. The migration also tries to write the
#                  generic "ultimate.<id>" unlock record, but that map is
#                  bounded (ProfileData.MAX_RECORDS); a valid old profile
#                  whose unlock map is already full keeps the right through
#                  this receipt alone (UltimateRules.is_unlocked consults
#                  it). Each "legacy_mastery_xp" entry is bounded by
#                  MAX_LEGACY_XP (the schema-1 counter bound).
#                  Imported rights are NOT refundable purchases: a later
#                  skill-tree package must never turn them into a free respec
#                  refund (they cost no points or Coins), and no live Mastery
#                  rule exists behind them.
#
# The receipt and the credits it describes live in the SAME section of the
# SAME file, so they are always written (and recovered) together: there is
# no migration marker without its credits and no credits without the marker.
#
# BOUNDS: every amount is a finite integer in 0 .. MAX_VALUE. MAX_VALUE is
# the ECONOMY bound, deliberately separate from (and far above) the generic
# ProfileData.MAX_VALUE counter bound: the largest valid schema-1 migration
# (3 characters x 1,000,000,000 legacy XP = 3,000,000,000 Coins and
# 5,000,000 points per character) fits EXACTLY and is never clipped.
# MAX_VALUE stays below 2^53, so every amount survives the JSON (double)
# round trip exactly. Lifetime telemetry (coins_earned, points_earned)
# saturates but never stops later wallet income; only the spendable
# wallet's own ceiling does. Keys are stable lowercase ids, the character
# map and the receipt maps are bounded. from_dict() is STRICT: any malformed value
# rejects the section (and with it the file) instead of silently resetting
# a wallet; unknown character ids with valid values are preserved.
# ---------------------------------------------------------------------------

const VERSION := 1
# Economy amount bound (see BOUNDS): 10^15 < 2^53 (JSON-exact).
const MAX_VALUE := 1000000000000000
# One schema-1 counter's bound (ProfileData.MAX_VALUE of schema 1): the
# largest retired mastery XP a valid legacy file can hold per character.
const MAX_LEGACY_XP := 1000000000
const MAX_SECTION_VERSION := 1000000
const MAX_KEY_LENGTH := 64
const POINT_UNITS := 1800
const COIN_SECONDS := 6
const MAX_CHARACTERS := 32
const MAX_RECEIPT_ENTRIES := 32
const MIGRATION_FROM_SCHEMA := 1
const PROVENANCE_RECORDED := "recorded"
const PROVENANCE_BOSS := "boss_evidence"
const PROVENANCE_LEGACY_LEVEL := "legacy_mastery_level"
const PROVENANCES := [PROVENANCE_RECORDED, PROVENANCE_BOSS, PROVENANCE_LEGACY_LEVEL]

var coins: int = 0
var coins_earned: int = 0
var coin_seconds: int = 0
var characters: Dictionary = {}
var migration: Dictionary = {}


static func is_valid_key(key: String) -> bool:
	# Same stable-id rule as ProfileData.is_valid_key (duplicated so this
	# section never depends on the class that preloads it).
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


static func saturating_add(current: int, amount: int) -> int:
	# 0 .. MAX_VALUE, never negative, never wrapping.
	return clampi(clampi(current, 0, MAX_VALUE) + clampi(amount, 0, MAX_VALUE), 0, MAX_VALUE)


# ------------------------------------------------------------------ queries --

func points(character_id: StringName) -> int:
	return int(_entry(character_id).get("points", 0))


func points_earned(character_id: StringName) -> int:
	return int(_entry(character_id).get("points_earned", 0))


func units(character_id: StringName) -> int:
	return int(_entry(character_id).get("units", 0))


func has_migration() -> bool:
	return not migration.is_empty()


func migrated_ultimates() -> Dictionary:
	var source: Variant = migration.get("ultimates", {})
	return (source as Dictionary).duplicate() if source is Dictionary else {}


func has_imported_right(unlock_id: StringName) -> bool:
	# True when the one-time migration receipt records this right (with any
	# provenance), whether or not the generic unlock map had room for it.
	var source: Variant = migration.get("ultimates", {})
	return source is Dictionary and (source as Dictionary).has(String(unlock_id))


func _entry(character_id: StringName) -> Dictionary:
	var value: Variant = characters.get(String(character_id), {})
	return value if value is Dictionary else {}


# ---------------------------------------------------------------- mutators --

func credit_coins(amount: int) -> int:
	# Returns the Coins actually added to the WALLET. Only the wallet's own
	# ceiling limits income; the lifetime telemetry saturates independently
	# (a saturated coins_earned never blocks a wallet that was spent down).
	# Invariant kept: coins <= coins_earned (both grow by `added`, clamped).
	if amount <= 0:
		return 0
	var wallet := clampi(coins, 0, MAX_VALUE)
	var added := mini(clampi(amount, 0, MAX_VALUE), MAX_VALUE - wallet)
	if added <= 0:
		return 0
	coins = wallet + added
	coins_earned = maxi(saturating_add(coins_earned, added), coins)
	return added


func credit_coin_seconds(seconds: int) -> int:
	# LEGACY section helper (Coin Rewards): qualified seconds -> whole time
	# Coins with a carried remainder. NO production caller since the Coin
	# Rewards package (time never pays Coins); kept only so older fixtures can
	# still build a profile with a legacy remainder. Never call it from a
	# rule, a run or the service.
	if seconds <= 0:
		return 0
	var total := clampi(coin_seconds, 0, COIN_SECONDS - 1) + clampi(seconds, 0, MAX_VALUE)
	coin_seconds = total % COIN_SECONDS
	@warning_ignore("integer_division")
	var whole: int = total / COIN_SECONDS
	return credit_coins(whole)


func credit_units(character_id: StringName, amount: int) -> int:
	# Adds point units to ONE character; returns the whole points crossed.
	var key := String(character_id)
	if amount <= 0 or not is_valid_key(key):
		return 0
	if not characters.has(key) and characters.size() >= MAX_CHARACTERS:
		return 0
	var entry := _entry(character_id).duplicate()
	var total: int = clampi(int(entry.get("units", 0)), 0, POINT_UNITS - 1) + clampi(amount, 0, MAX_VALUE * 9)
	@warning_ignore("integer_division")
	var whole: int = total / POINT_UNITS
	# Same rule as credit_coins: only the spendable balance's ceiling limits
	# income; the lifetime telemetry saturates independently.
	var spendable := clampi(int(entry.get("points", 0)), 0, MAX_VALUE)
	var added := mini(whole, MAX_VALUE - spendable)
	entry["points"] = spendable + added
	entry["points_earned"] = maxi(saturating_add(int(entry.get("points_earned", 0)), added), spendable + added)
	entry["units"] = total % POINT_UNITS
	characters[key] = entry
	return added


# SKILL TREE SPENDING (package 2a, docs/SKILL_TREES.md). Only the SPENDABLE
# balance of ONE character changes: points_earned (lifetime telemetry), the
# fractional units, every other character and the Coin wallet are never
# touched, so spending and refunding can never create lifetime income. The
# section format is unchanged (economy version 1). SkillTreeRules validates
# the whole mutation first; these still refuse anything out of bounds.

func can_spend_points(character_id: StringName, amount: int) -> bool:
	return amount > 0 and characters.has(String(character_id)) and points(character_id) >= amount


func spend_points(character_id: StringName, amount: int) -> bool:
	if not can_spend_points(character_id, amount):
		return false
	var entry := _entry(character_id).duplicate()
	entry["points"] = int(entry.get("points", 0)) - amount
	characters[String(character_id)] = entry
	return true


func can_refund_points(character_id: StringName, amount: int) -> bool:
	# A refund must fit the spendable ceiling AND keep points <= points_earned
	# (the strict section invariant): a ledger claiming more than was ever
	# earned is refused, never clipped.
	if amount == 0:
		return true
	if amount < 0 or amount > MAX_VALUE or not characters.has(String(character_id)):
		return false
	var current := points(character_id)
	return current <= MAX_VALUE - amount and current + amount <= points_earned(character_id)


func refund_points(character_id: StringName, amount: int) -> bool:
	if not can_refund_points(character_id, amount):
		return false
	if amount == 0:
		return true
	var entry := _entry(character_id).duplicate()
	entry["points"] = int(entry.get("points", 0)) + amount
	characters[String(character_id)] = entry
	return true


# ----------------------------------------------------------------- codec --

func to_dict() -> Dictionary:
	var out_characters := {}
	for key: Variant in characters:
		var entry: Dictionary = characters[key]
		out_characters[key] = {"points": int(entry.get("points", 0)), "points_earned": int(entry.get("points_earned", 0)),
			"units": int(entry.get("units", 0))}
	return {"version": VERSION, "coins": coins, "coins_earned": coins_earned, "coin_seconds": coin_seconds,
		"characters": out_characters, "migration": migration.duplicate(true)}


static func from_dict(source: Variant) -> Dictionary:
	# STRICT. Returns {"ok": bool, "economy": section or null, "reason": String,
	# "future": bool}. "future" = the section was written by a NEWER game
	# (an integral version > VERSION): never interpreted, never treated as
	# damage (the codec reports FUTURE_SCHEMA, the store keeps it read-only).
	var script: GDScript = load("res://scripts/progression/profiles/profile_economy.gd")
	var result := {"ok": false, "economy": null, "reason": "", "future": false}
	if not source is Dictionary:
		result.reason = "economy section missing or not an object"
		return result
	var data: Dictionary = source
	var version := _int(data.get("version", null), MAX_SECTION_VERSION)
	if version > VERSION:
		result.future = true
		result.reason = "economy section version %d is newer than %d" % [version, VERSION]
		return result
	if version != VERSION:
		result.reason = "unsupported economy section version"
		return result
	# Untyped on purpose: this script has no global class name to type it by.
	var section = script.new()
	section.coins = _int(data.get("coins", null), MAX_VALUE)
	section.coins_earned = _int(data.get("coins_earned", null), MAX_VALUE)
	section.coin_seconds = _int(data.get("coin_seconds", null), COIN_SECONDS - 1)
	if section.coins < 0 or section.coins_earned < 0 or section.coin_seconds < 0 or section.coins > section.coins_earned:
		result.reason = "malformed wallet"
		return result
	var raw_characters: Variant = data.get("characters", null)
	if not raw_characters is Dictionary or (raw_characters as Dictionary).size() > MAX_CHARACTERS:
		result.reason = "malformed character balances"
		return result
	for key: Variant in raw_characters:
		var entry: Variant = (raw_characters as Dictionary)[key]
		if not key is String or not is_valid_key(String(key)) or not entry is Dictionary:
			result.reason = "malformed character balance id"
			return result
		var fields: Dictionary = entry
		var spendable := _int(fields.get("points", null), MAX_VALUE)
		var earned := _int(fields.get("points_earned", null), MAX_VALUE)
		var remainder := _int(fields.get("units", null), POINT_UNITS - 1)
		if spendable < 0 or earned < 0 or remainder < 0 or spendable > earned:
			result.reason = "malformed character balance"
			return result
		section.characters[String(key)] = {"points": spendable, "points_earned": earned, "units": remainder}
	var receipt := _read_migration(data.get("migration", null))
	if not bool(receipt.ok):
		result.reason = String(receipt.reason)
		return result
	section.migration = receipt.migration
	if section.has_migration() and int(section.migration.coins) > section.coins_earned:
		result.reason = "migration receipt exceeds the credited Coins"
		return result
	result.ok = true
	result.economy = section
	return result


static func _read_migration(source: Variant) -> Dictionary:
	var result := {"ok": false, "migration": {}, "reason": ""}
	if not source is Dictionary:
		result.reason = "malformed migration receipt"
		return result
	var data: Dictionary = source
	if data.is_empty():
		result.ok = true
		return result
	if _int(data.get("from_schema", null), 1000000) != MIGRATION_FROM_SCHEMA:
		result.reason = "unsupported migration receipt"
		return result
	var coins_value := _int(data.get("coins", null), MAX_VALUE)
	var xp_source: Variant = data.get("legacy_mastery_xp", null)
	var ultimate_source: Variant = data.get("ultimates", null)
	if coins_value < 0 or not xp_source is Dictionary or not ultimate_source is Dictionary \
			or (xp_source as Dictionary).size() > MAX_RECEIPT_ENTRIES \
			or (ultimate_source as Dictionary).size() > MAX_RECEIPT_ENTRIES:
		result.reason = "malformed migration receipt"
		return result
	var xp := {}
	var total := 0
	for key: Variant in xp_source:
		var amount := _int((xp_source as Dictionary)[key], MAX_LEGACY_XP)
		if not key is String or not is_valid_key(String(key)) or amount < 0:
			result.reason = "malformed migration XP entry"
			return result
		xp[String(key)] = amount
		total = saturating_add(total, amount)
	if total != coins_value:
		# The receipt must describe exactly the Coins it credited.
		result.reason = "migration receipt does not add up"
		return result
	var ultimates := {}
	for key: Variant in ultimate_source:
		var value: Variant = (ultimate_source as Dictionary)[key]
		if not key is String or not is_valid_key(String(key)) or not value is String or not PROVENANCES.has(String(value)):
			result.reason = "malformed migration Ultimate entry"
			return result
		ultimates[String(key)] = String(value)
	result.migration = {"from_schema": MIGRATION_FROM_SCHEMA, "coins": coins_value, "legacy_mastery_xp": xp,
		"ultimates": ultimates}
	result.ok = true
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

func duplicate_economy() -> RefCounted:
	var copy = (get_script() as GDScript).new()
	copy.coins = coins
	copy.coins_earned = coins_earned
	copy.coin_seconds = coin_seconds
	copy.characters = characters.duplicate(true)
	copy.migration = migration.duplicate(true)
	return copy


func equals(other) -> bool:
	return other != null and other.get_script() == get_script() and other.coins == coins and other.coins_earned == coins_earned \
		and other.coin_seconds == coin_seconds and other.characters == characters and other.migration == migration


func is_empty() -> bool:
	return coins_earned == 0 and coin_seconds == 0 and characters.is_empty() and migration.is_empty()


func snapshot() -> Dictionary:
	return to_dict()
