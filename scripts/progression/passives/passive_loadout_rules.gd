extends RefCounted

# ---------------------------------------------------------------------------
# PassiveLoadoutRules: ownership, slot capacity, equipping and the run-start
# loadout of equipable PASSIVES on ONE ProfileData
# (docs/ARCHITECTURE.md "Passives"). Pure and preloaded; GameProgress is the only production
# caller (it adds the read-only / active-run gates and the save).
#
# OWNERSHIP: a passive is owned exactly while its ORIGIN descriptor is
#   satisfied (PassiveCatalog.origin, resolved by PassiveOrigins.owns): a
#   character tree node (e.g. desert_reaper.passive.warden_blades; that
#   tree's respec removes it), a shared node (the shared respec removes it)
#   or an earned achievement (permanent). Nothing is stored for ownership;
#   when an origin is lost, every character's loadout loses the passive
#   before the next run (sanitize, called inside both respecs).
# CAPACITY: SharedProgressionRules.passive_slot_capacity (1 free slot, 2 / 3
#   with Shared Passive Slots II / III), the same for every character.
# EQUIP (check_equip / equip): one slot of one character at a time:
#     unknown_character  not one of the three stable characters
#     slot_locked        the slot index is outside the current capacity
#     unknown_passive    not a catalog passive (passive id &"" = UNEQUIP)
#     not_owned          the passive's origin is not satisfied
#     already_equipped   the same passive sits in ANOTHER slot of this
#                        character (never the same passive twice)
#     unchanged          the slot already holds exactly this (or is empty)
#     invalid_state      a bound of the profile section would be exceeded
#   A refusal changes nothing. Other characters' loadouts are untouched; the
#   SAME passive may be equipped by each of the three characters.
#   Nothing is ever equipped automatically (not after a purchase either).
# RUN LOADOUT (run_loadout): the VALID equipped passives in slot order
#   (owned, catalog, inside capacity, unique). A run freezes this list at
#   its start (SkillTreeBuild); later changes never reach a running build.
# SANITIZE (sanitize): clears every stored KNOWN passive that is no longer
#   owned or sits in a slot beyond the capacity, for every character (after a
#   respec). Unknown ids written by a newer game are preserved untouched.
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")
const SharedCatalog := preload("res://scripts/progression/shared/shared_progression_catalog.gd")
const Loadouts := preload("res://scripts/progression/profiles/profile_passive_loadouts.gd")
const Origins := preload("res://scripts/progression/passives/passive_origins.gd")

const OK_REASON := &""
const REASON_UNKNOWN_CHARACTER := &"unknown_character"
const REASON_SLOT_LOCKED := &"slot_locked"
const REASON_UNKNOWN_PASSIVE := &"unknown_passive"
const REASON_NOT_OWNED := &"not_owned"
const REASON_ALREADY_EQUIPPED := &"already_equipped"
const REASON_UNCHANGED := &"unchanged"
const REASON_INVALID_STATE := &"invalid_state"


static func is_owned(profile: ProfileData, passive_id: StringName) -> bool:
	if profile == null or not Catalog.has(passive_id):
		return false
	return Origins.owns(profile, Catalog.origin(passive_id))


static func owned_passives(profile: ProfileData) -> Array[StringName]:
	var result: Array[StringName] = []
	for passive_id in Catalog.ids():
		if is_owned(profile, passive_id):
			result.append(passive_id)
	return result


static func slot_capacity(profile: ProfileData) -> int:
	return clampi(SharedRules.passive_slot_capacity(profile), SharedCatalog.BASE_PASSIVE_SLOTS,
		SharedCatalog.MAX_PASSIVE_SLOTS)


static func stored_slots(profile: ProfileData, character_id: StringName) -> Array[StringName]:
	if profile == null:
		var none: Array[StringName] = []
		return none
	return profile.passive_loadouts.slots(character_id)


static func effective_slots(profile: ProfileData, character_id: StringName) -> Array[StringName]:
	# Exactly `capacity` entries: the stored passive when it is valid now
	# (catalog, owned, first occurrence), else &"" (empty).
	var result: Array[StringName] = []
	var capacity := slot_capacity(profile)
	var stored := stored_slots(profile, character_id)
	var seen := {}
	for index in range(capacity):
		var value: StringName = stored[index] if index < stored.size() else Catalog.NONE
		if value != Catalog.NONE and Catalog.has(value) and is_owned(profile, value) and not seen.has(value):
			seen[value] = true
			result.append(value)
		else:
			result.append(Catalog.NONE)
	return result


static func run_loadout(profile: ProfileData, character_id: StringName) -> Array[StringName]:
	# The valid equipped passives in slot order (no empties).
	var result: Array[StringName] = []
	if profile == null or not SharedCatalog.has_character(character_id):
		return result
	for value in effective_slots(profile, character_id):
		if value != Catalog.NONE:
			result.append(value)
	return result


static func check_equip(profile: ProfileData, character_id: StringName, slot_index: int,
		passive_id: StringName) -> StringName:
	if profile == null or not SharedCatalog.has_character(character_id):
		return REASON_UNKNOWN_CHARACTER
	if slot_index < 0 or slot_index >= slot_capacity(profile):
		return REASON_SLOT_LOCKED
	var stored := stored_slots(profile, character_id)
	var current: StringName = stored[slot_index] if slot_index < stored.size() else Catalog.NONE
	if passive_id == Catalog.NONE:
		# Unequip: an empty slot (or one whose content is not valid any more
		# and therefore already counts as empty) has nothing to change.
		if current == Catalog.NONE:
			return REASON_UNCHANGED
	else:
		if not Catalog.has(passive_id):
			return REASON_UNKNOWN_PASSIVE
		if not is_owned(profile, passive_id):
			return REASON_NOT_OWNED
		if current == passive_id:
			return REASON_UNCHANGED
		for index in range(stored.size()):
			if index != slot_index and stored[index] == passive_id and index < slot_capacity(profile):
				return REASON_ALREADY_EQUIPPED
	var entries := _with(stored, slot_index, passive_id)
	if not profile.passive_loadouts.can_store(character_id, entries):
		return REASON_INVALID_STATE
	return OK_REASON


static func equip(profile: ProfileData, character_id: StringName, slot_index: int, passive_id: StringName) -> Dictionary:
	# {"ok", "reason", "character", "slot", "passive", "previous"}. Validate-then-apply.
	var result := {"ok": false, "reason": OK_REASON, "character": character_id, "slot": slot_index,
		"passive": passive_id, "previous": Catalog.NONE}
	var reason := check_equip(profile, character_id, slot_index, passive_id)
	if reason != OK_REASON:
		result.reason = reason
		return result
	var stored := stored_slots(profile, character_id)
	result.previous = stored[slot_index] if slot_index < stored.size() else Catalog.NONE
	var entries := _with(stored, slot_index, passive_id)
	if not profile.passive_loadouts.set_slots(character_id, entries):
		result.reason = REASON_INVALID_STATE
		return result
	result.ok = true
	return result


static func _with(stored: Array[StringName], slot_index: int, passive_id: StringName) -> Array:
	var entries: Array = []
	for value in stored:
		entries.append(String(value))
	while entries.size() <= slot_index:
		entries.append("")
	entries[slot_index] = String(passive_id)
	# A stale copy of the same passive beyond the capacity would make the list
	# a duplicate: it is not usable anyway, so it is cleared with this change.
	if passive_id != Catalog.NONE:
		for index in range(entries.size()):
			if index != slot_index and String(entries[index]) == String(passive_id):
				entries[index] = ""
	return entries


static func sanitize(profile: ProfileData) -> Dictionary:
	# {"changed": bool, "cleared": {character: [passive ids]}} (see SANITIZE).
	var result := {"changed": false, "cleared": {}}
	if profile == null:
		return result
	var capacity := slot_capacity(profile)
	for character_id in profile.passive_loadouts.character_ids():
		var stored := profile.passive_loadouts.slots(character_id)
		var entries: Array = []
		var cleared: Array[StringName] = []
		for index in range(stored.size()):
			var value := stored[index]
			if value != Catalog.NONE and Catalog.has(value) and (index >= capacity or not is_owned(profile, value)):
				cleared.append(value)
				entries.append("")
			else:
				entries.append(String(value))
		if cleared.is_empty():
			continue
		if profile.passive_loadouts.set_slots(character_id, entries):
			result.changed = true
			(result.cleared as Dictionary)[character_id] = cleared
	return result


static func equipped_by(profile: ProfileData, passive_id: StringName) -> Array[StringName]:
	# The characters whose CURRENT effective loadout holds this passive.
	var result: Array[StringName] = []
	for character_id in SharedCatalog.characters():
		if effective_slots(profile, character_id).has(passive_id):
			result.append(character_id)
	return result
