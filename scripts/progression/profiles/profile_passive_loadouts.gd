extends RefCounted

# ---------------------------------------------------------------------------
# ProfilePassiveLoadouts: the typed, bounded PASSIVE LOADOUT section of a
# ProfileData (profile schema 5, package 3a, docs/PASSIVES.md). Pure,
# preloaded by ProfileData (never a global class), no autoload identifiers,
# no file access.
#
# It stores each character's EQUIPPED passives (a player preference). It is
# never an ownership record: ownership follows the passive's origin tree
# node (PassiveCatalog / PassiveLoadoutRules), and a run freezes the VALID
# part of the loadout at its start (SkillTreeBuild.equipped_passives).
#
# FIELDS (JSON object "passive_loadouts" of the profile file)
#   version     section version. Exactly VERSION (1) is read. A LARGER integer
#               was written by a newer game: from_dict() reports "future" and
#               the codec treats the whole file as FUTURE_SCHEMA (read-only,
#               never quarantined or overwritten), exactly like the other
#               sections. A missing, smaller, negative or non-integral version
#               is malformed (the file is unreadable; backup recovery).
#   characters  character id -> [slot 0, slot 1, ...]: one entry per stored
#               slot, a passive id or "" (empty). At most MAX_SLOTS entries,
#               never the same passive twice. Unknown passive ids (a later
#               game's content) and unknown character ids with valid values
#               are PRESERVED unchanged and simply not applied.
#   migration   {} for a profile that started on schema 5, otherwise
#               {"from_schema": 1 | 2 | 3 | 4}: the empty section was created
#               once by the migration (nothing was equipped before 3a).
#
# BOUNDS: MAX_CHARACTERS characters, MAX_SLOTS entries per character. A
# character whose entries are all empty is not stored. from_dict() is
# STRICT: any malformed value rejects the section (and with it the file).
# ---------------------------------------------------------------------------

const VERSION := 1
const MAX_SECTION_VERSION := 1000000
const MAX_KEY_LENGTH := 64
const MAX_CHARACTERS := 32
const MAX_SLOTS := 8
const MIGRATION_SCHEMAS := [1, 2, 3, 4]

var characters: Dictionary = {}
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

func slots(character_id: StringName) -> Array[StringName]:
	# A COPY of the stored slot entries of one character (&"" = empty).
	var result: Array[StringName] = []
	var raw: Variant = characters.get(String(character_id), [])
	if raw is Array:
		for value: Variant in (raw as Array):
			result.append(StringName(value))
	return result


func slot(character_id: StringName, index: int) -> StringName:
	var stored := slots(character_id)
	return stored[index] if index >= 0 and index < stored.size() else &""


func has_migration() -> bool:
	return not migration.is_empty()


func character_ids() -> Array[StringName]:
	var keys: Array = characters.keys()
	keys.sort()
	var result: Array[StringName] = []
	for key: Variant in keys:
		result.append(StringName(key))
	return result


func can_store(character_id: StringName, entries: Array) -> bool:
	# Whether set_slots() accepts this exact entry list.
	if not is_valid_key(String(character_id)) or entries.size() > MAX_SLOTS:
		return false
	var seen := {}
	for value: Variant in entries:
		if not (value is String or value is StringName):
			return false
		var text := String(value)
		if text.is_empty():
			continue
		if not is_valid_key(text) or seen.has(text):
			return false
		seen[text] = true
	if not characters.has(String(character_id)) and characters.size() >= MAX_CHARACTERS and not seen.is_empty():
		return false
	return true


# ---------------------------------------------------------------- mutators --
# Called only by PassiveLoadoutRules after it validated the change.

func set_slots(character_id: StringName, entries: Array) -> bool:
	if not can_store(character_id, entries):
		return false
	var clean: Array = []
	var any := false
	for value: Variant in entries:
		clean.append(String(value))
		any = any or not String(value).is_empty()
	# Trailing empty entries carry no information.
	while not clean.is_empty() and String(clean[clean.size() - 1]).is_empty():
		clean.pop_back()
	if not any:
		characters.erase(String(character_id))
	else:
		characters[String(character_id)] = clean
	return true


# ----------------------------------------------------------------- codec --

func to_dict() -> Dictionary:
	var out := {}
	for key: Variant in characters:
		var entries: Array = []
		for value: Variant in (characters[key] as Array):
			entries.append(String(value))
		out[key] = entries
	return {"version": VERSION, "characters": out, "migration": migration.duplicate(true)}


static func from_dict(source: Variant) -> Dictionary:
	# STRICT. Returns {"ok", "section", "reason", "future"} (see the header).
	var script: GDScript = load("res://scripts/progression/profiles/profile_passive_loadouts.gd")
	var result := {"ok": false, "section": null, "reason": "", "future": false}
	if not source is Dictionary:
		result.reason = "passive loadout section missing or not an object"
		return result
	var data: Dictionary = source
	var version := _int(data.get("version", null), MAX_SECTION_VERSION)
	if version > VERSION:
		result.future = true
		result.reason = "passive loadout section version %d is newer than %d" % [version, VERSION]
		return result
	if version != VERSION:
		result.reason = "unsupported passive loadout section version"
		return result
	var section = script.new()
	var raw_characters: Variant = data.get("characters", null)
	if not raw_characters is Dictionary or (raw_characters as Dictionary).size() > MAX_CHARACTERS:
		result.reason = "malformed passive loadout characters"
		return result
	for key: Variant in raw_characters:
		var entries: Variant = (raw_characters as Dictionary)[key]
		if not key is String or not is_valid_key(String(key)) or not entries is Array \
				or (entries as Array).size() > MAX_SLOTS:
			result.reason = "malformed passive loadout entry"
			return result
		var seen := {}
		var clean: Array = []
		for value: Variant in (entries as Array):
			if not value is String:
				result.reason = "malformed passive loadout slot"
				return result
			var text := String(value)
			if not text.is_empty() and (not is_valid_key(text) or seen.has(text)):
				result.reason = "malformed or duplicate passive in a loadout"
				return result
			if not text.is_empty():
				seen[text] = true
			clean.append(text)
		if not seen.is_empty():
			while not clean.is_empty() and String(clean[clean.size() - 1]).is_empty():
				clean.pop_back()
			section.characters[String(key)] = clean
	var raw_migration: Variant = data.get("migration", null)
	if not raw_migration is Dictionary:
		result.reason = "malformed passive loadout migration marker"
		return result
	if not (raw_migration as Dictionary).is_empty():
		var from_schema := _int((raw_migration as Dictionary).get("from_schema", null), 1000000)
		if (raw_migration as Dictionary).size() != 1 or not MIGRATION_SCHEMAS.has(from_schema):
			result.reason = "unsupported passive loadout migration marker"
			return result
		section.migration = {"from_schema": from_schema}
	result.ok = true
	result.section = section
	return result


static func migrated(from_schema: int) -> RefCounted:
	# The one-time schema 1..4 -> 5 step: an EMPTY loadout with its marker
	# (nothing could be equipped before package 3a; nothing is invented).
	var script: GDScript = load("res://scripts/progression/profiles/profile_passive_loadouts.gd")
	var section = script.new()
	if MIGRATION_SCHEMAS.has(from_schema):
		section.migration = {"from_schema": from_schema}
	return section


static func _int(value: Variant, maximum: int) -> int:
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
	copy.migration = migration.duplicate(true)
	return copy


func equals(other) -> bool:
	return other != null and other.get_script() == get_script() and other.characters == characters \
		and other.migration == migration


func is_empty() -> bool:
	return characters.is_empty() and migration.is_empty()
