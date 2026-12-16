extends RefCounted

# ---------------------------------------------------------------------------
# RunEntryPolicy: THE central run-entry validation of the selected starting
# world (pure; preloaded by GameProgress; no autoload identifiers, so it
# compiles before autoloads in CLI suites).
#
#   check(catalog, profile, selected_map_id, arena_map_id, bypass_lock)
#     -> {"ok": bool, "reason": StringName, "map_id": StringName}
# The run mode is never part of the answer: every starting world hosts
# Endless, Survive 5 Min and Survive 15 Min.
#
# REFUSAL ORDER (the first matching reason wins)
#   NO_SELECTION  empty or invalid stable id
#   UNKNOWN       not a registered starting world of the catalog (a forged or
#                 stale id, including the Sunken Cistern area map)
#   UNREADY       MapDefinition.content_ready is false: a world whose content
#                 does not exist yet. Refused whether it is locked OR earned;
#                 no debug bypass exists for readiness.
#   LOCKED        UnlockPolicy says unavailable (a debug fixture may bypass a
#                 lock, which taints that run exactly as before)
#   MISMATCH      the arena that would start does not serve this world: it
#                 would launch a DIFFERENT map, so it is refused instead of
#                 silently substituting one
# A catalog without starting worlds (isolated model tests) accepts every
# valid id that matches the arena. The caller enforces the answer at its
# boundary: MapSelection refuses Confirm (and additionally refuses any id it
# does not currently offer), CharacterSelect refuses Play, the Arena refuses
# to compose a run.
# ---------------------------------------------------------------------------

const ACCEPTED := &"ok"
const NO_SELECTION := &"no_selection"
const UNKNOWN := &"unknown_world"
const UNREADY := &"world_in_development"
const LOCKED := &"world_locked"
const MISMATCH := &"world_not_served"


static func check(catalog: ProgressionCatalog, profile: ProfileData, selected_map_id: StringName,
		arena_map_id: StringName = &"", bypass_lock: bool = false) -> Dictionary:
	var selected := String(selected_map_id)
	if selected.is_empty() or not ProfileData.is_valid_key(selected):
		return _result(false, NO_SELECTION, selected_map_id)
	if catalog != null and not catalog.starting_maps.is_empty():
		var map := catalog.get_starting_map(selected_map_id)
		if map == null:
			return _result(false, UNKNOWN, selected_map_id)
		if not map.content_ready:
			return _result(false, UNREADY, selected_map_id)
		if not bypass_lock and not UnlockPolicy.is_available(catalog, profile,
				UnlockDefinition.TargetKind.STARTING_MAP, selected_map_id):
			return _result(false, LOCKED, selected_map_id)
	if arena_map_id != &"" and arena_map_id != selected_map_id:
		return _result(false, MISMATCH, selected_map_id)
	return _result(true, ACCEPTED, selected_map_id)


static func is_ready(catalog: ProgressionCatalog, map_id: StringName) -> bool:
	if catalog == null:
		return false
	var map := catalog.get_starting_map(map_id)
	return map != null and map.content_ready


static func message_for(reason: StringName) -> String:
	# English source sentences (translated where shown).
	match reason:
		UNREADY:
			return LocText.mark("This world is still in development and cannot be started yet.")
		LOCKED:
			return LocText.mark("This world is still locked.")
		UNKNOWN, NO_SELECTION, MISMATCH:
			return LocText.mark("This world cannot be started.")
	return ""


static func _result(accepted: bool, reason: StringName, map_id: StringName) -> Dictionary:
	return {"ok": accepted, "reason": reason, "map_id": map_id}
