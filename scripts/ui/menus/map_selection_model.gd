extends RefCounted

# ---------------------------------------------------------------------------
# MapSelectionModel: the pure presentation model of the starting-world screen
# (scripts/ui/menus/map_selection.gd). Preloaded; names no autoload, so it
# compiles before autoloads in CLI suites and can be tested without scenes.
#
# INPUT
#   views    GameProgress.get_starting_map_views(): one Dictionary per
#            registered starting world in catalog order with the keys
#            id, name, available, ready, startable, missing, hint
#   answers  map id -> the central run-entry answer for that id
#            (GameProgress.check_run_entry(id) -> {"ok", "reason", "map_id"})
#
# The model never decides availability or readiness itself. An entry is
# STARTABLE only when BOTH the view says so AND the central RunEntryPolicy
# answer accepts it; any disagreement is treated as not startable, and the
# refusal reason is always the policy's own reason code.
#
# ENTRY (one Dictionary per valid, unique id, catalog order)
#   id, name (English source), available, ready, startable, reason,
#   state (STATE_*), missing (PackedStringArray of source names), hint
#
# HIGHLIGHT (transient, owned by the screen; never written to RunSession)
#   initial_index(entries, remembered)  the remembered world when it is
#       startable, else the first startable world, else the remembered entry
#       when it is listed, else the first entry; -1 for an empty list
#   remembered_notice(entries, remembered)  why the remembered world was not
#       taken as the initial highlight (NOTICE_*); NOTICE_NONE otherwise
# ---------------------------------------------------------------------------

const RunEntryPolicy := preload("res://scripts/progression/unlocks/run_entry_policy.gd")

const STATE_READY := &"ready"
const STATE_LOCKED := &"locked"
const STATE_IN_DEVELOPMENT := &"in_development"
const STATE_LOCKED_IN_DEVELOPMENT := &"locked_in_development"

const NOTICE_NONE := &""
const NOTICE_REMEMBERED_UNAVAILABLE := &"remembered_unavailable"
const NOTICE_EMPTY := &"empty"


static func state_of(available: bool, ready: bool) -> StringName:
	if ready:
		return STATE_READY if available else STATE_LOCKED
	return STATE_IN_DEVELOPMENT if available else STATE_LOCKED_IN_DEVELOPMENT


static func build_entries(views: Array, answers: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var seen := {}
	for item: Variant in views:
		if not (item is Dictionary):
			continue
		var view: Dictionary = item
		var map_id := StringName(view.get("id", &""))
		if String(map_id).is_empty() or seen.has(map_id):
			continue
		seen[map_id] = true
		var answer: Dictionary = {}
		var raw_answer: Variant = answers.get(map_id, {})
		if raw_answer is Dictionary:
			answer = raw_answer
		var available := bool(view.get("available", false))
		var ready := bool(view.get("ready", false))
		var accepted := bool(answer.get("ok", false))
		var startable := bool(view.get("startable", false)) and accepted
		var reason := StringName(answer.get("reason", &""))
		if startable:
			reason = RunEntryPolicy.ACCEPTED
		elif reason == RunEntryPolicy.ACCEPTED or reason == &"":
			# The view and the policy disagree (or no answer was given): never
			# offered as startable; the generic refusal reason is shown.
			reason = RunEntryPolicy.UNKNOWN
		var missing := PackedStringArray()
		var raw_missing: Variant = view.get("missing", PackedStringArray())
		if raw_missing is PackedStringArray or raw_missing is Array:
			missing = PackedStringArray(raw_missing)
		var state := state_of(available, ready)
		result.append({
			"id": map_id,
			"name": String(view.get("name", "")),
			"available": available,
			"ready": ready,
			"startable": startable,
			"reason": reason,
			"state": state,
			"missing": missing,
			"hint": String(view.get("hint", "")),
		})
	return result


static func ids_of(entries: Array[Dictionary]) -> Array[StringName]:
	var result: Array[StringName] = []
	for entry in entries:
		result.append(StringName(entry.get("id", &"")))
	return result


static func index_of(entries: Array[Dictionary], map_id: StringName) -> int:
	if String(map_id).is_empty():
		return -1
	for index in range(entries.size()):
		if StringName(entries[index].get("id", &"")) == map_id:
			return index
	return -1


static func first_startable(entries: Array[Dictionary]) -> int:
	for index in range(entries.size()):
		if bool(entries[index].get("startable", false)):
			return index
	return -1


static func is_startable(entries: Array[Dictionary], map_id: StringName) -> bool:
	var index := index_of(entries, map_id)
	return index >= 0 and bool(entries[index].get("startable", false))


static func initial_index(entries: Array[Dictionary], remembered: StringName) -> int:
	if entries.is_empty():
		return -1
	var remembered_index := index_of(entries, remembered)
	if remembered_index >= 0 and bool(entries[remembered_index].get("startable", false)):
		return remembered_index
	var startable_index := first_startable(entries)
	if startable_index >= 0:
		return startable_index
	return remembered_index if remembered_index >= 0 else 0


static func remembered_notice(entries: Array[Dictionary], remembered: StringName) -> StringName:
	if entries.is_empty():
		return NOTICE_EMPTY
	if is_startable(entries, remembered):
		return NOTICE_NONE
	return NOTICE_REMEMBERED_UNAVAILABLE


static func status_source(state: StringName) -> String:
	# English source message of a card's short status line.
	match state:
		STATE_READY:
			return LocText.mark("world_select.ready_to_play")
		STATE_LOCKED:
			return LocText.mark("world_select.locked")
		STATE_IN_DEVELOPMENT:
			return LocText.mark("pursuer.unlocked_in_development")
	return LocText.mark("world_select.locked_in_development")


static func notice_source(notice: StringName) -> String:
	match notice:
		NOTICE_REMEMBERED_UNAVAILABLE:
			return LocText.mark("world_select.your_previous_world_cannot_be")
		NOTICE_EMPTY:
			return LocText.mark("world_select.no_starting_world_is_available")
	return ""


static func detail_lines(entry: Dictionary) -> PackedStringArray:
	# Translated explanation of one entry (the highlighted card's details):
	# what Confirm does for a startable world, otherwise the lock requirement
	# and the central policy's refusal message, never duplicated.
	var lines := PackedStringArray()
	if entry.is_empty():
		return lines
	if bool(entry.get("startable", false)):
		lines.append(LocText.translate("world_select.confirm_to_choose_your_survivor"))
		return lines
	if not bool(entry.get("available", false)):
		var hint := String(entry.get("hint", ""))
		var missing: PackedStringArray = entry.get("missing", PackedStringArray())
		if not hint.is_empty():
			lines.append(LocText.tr_format("skill.locked_hint", {"hint": LocText.translate(hint)}))
		elif not missing.is_empty():
			var names := PackedStringArray()
			for source in missing:
				names.append(LocText.translate(source))
			lines.append(LocText.tr_format("progress.locked_requires_requirements", {"requirements": ", ".join(names)}))
	var refusal := RunEntryPolicy.message_for(StringName(entry.get("reason", &"")))
	if not refusal.is_empty():
		var translated := LocText.translate(refusal)
		if not lines.has(translated):
			lines.append(translated)
	return lines
