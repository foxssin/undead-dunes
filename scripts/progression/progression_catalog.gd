class_name ProgressionCatalog
extends Resource

# ---------------------------------------------------------------------------
# ProgressionCatalog: the registered meta-progression content.
# The shipped instance is data/progression/progression_catalog.tres. A new
# achievement or unlock rule only takes effect after it is APPENDED to the
# matching array there (Inspector or text). Array order is display and
# evaluation order; ids, not positions, are what profiles store.
#
#   achievements    AchievementDefinition resources
#   unlocks         UnlockDefinition resources (default availability of the
#                   shipped content plus any future locks)
#   starting_maps   MapDefinition resources of the STARTING WORLDS a run can
#                   begin in: the Desert Dunes (available by default) and the
#                   Necropolis (content-ready, unlocked by "The Hunter Becomes
#                   the Hunted"; Endless and Survive 5 Min only). The
#                   Sunken Cistern map belongs to an area reached during a run
#                   and is deliberately NOT listed. The first available AND
#                   ready entry is the fallback when a starting world is locked.
#   trackers        AchievementTracker resources: CUSTOM metrics an
#                   achievement may use as `metric` (empty in the shipped
#                   catalog; see docs/ARCHITECTURE.md "Achievement foundation")
#
# validate() reports every authoring mistake (English developer text):
# duplicate ids, unsupported metrics, unknown prerequisites and
# requirements, prerequisite cycles, duplicate API names, rules for unknown
# characters or non-starting maps, and content that could never be
# available. Shared and read-only at runtime: lookups scan the arrays and
# nothing is cached on this resource.
# ---------------------------------------------------------------------------

@export var achievements: Array[AchievementDefinition] = []
@export var unlocks: Array[UnlockDefinition] = []
@export var starting_maps: Array[MapDefinition] = []
@export var trackers: Array[AchievementTracker] = []


func get_tracker(tracker_id: StringName) -> AchievementTracker:
	for tracker in trackers:
		if tracker != null and tracker.id == tracker_id:
			return tracker
	return null


func tracker_kinds() -> Dictionary:
	# Tracker id -> ProgressMetrics.Kind (for definition validation).
	var kinds := {}
	for tracker in trackers:
		if tracker != null and not kinds.has(tracker.id):
			kinds[tracker.id] = tracker.kind
	return kinds


func get_achievement(achievement_id: StringName) -> AchievementDefinition:
	for definition in achievements:
		if definition != null and definition.id == achievement_id:
			return definition
	return null


func get_unlock(unlock_id: StringName) -> UnlockDefinition:
	for rule in unlocks:
		if rule != null and rule.id == unlock_id:
			return rule
	return null


func find_unlock(kind: UnlockDefinition.TargetKind, target: StringName) -> UnlockDefinition:
	for rule in unlocks:
		if rule != null and rule.target_kind == kind and rule.target_id == target:
			return rule
	return null


func get_starting_map(map_id: StringName) -> MapDefinition:
	for map in starting_maps:
		if map != null and map.id == map_id:
			return map
	return null


func validate(known_character_ids: Array = []) -> PackedStringArray:
	# known_character_ids: CharacterDefinition ids the game ships (empty =
	# skip the character target check, used by isolated model tests).
	var problems := PackedStringArray()
	var tracker_ids := {}
	for tracker in trackers:
		if tracker == null:
			problems.append("catalog: empty tracker slot")
			continue
		problems.append_array(tracker.validate())
		if tracker_ids.has(tracker.id):
			problems.append("tracker %s: duplicate id" % tracker.id)
		tracker_ids[tracker.id] = true
	var custom_kinds := tracker_kinds()
	var achievement_ids := {}
	var api_names := {}
	for definition in achievements:
		if definition == null:
			problems.append("catalog: empty achievement slot")
			continue
		problems.append_array(definition.validate(custom_kinds))
		if achievement_ids.has(definition.id):
			problems.append("achievement %s: duplicate id" % definition.id)
		achievement_ids[definition.id] = definition
		if not definition.platform_api_name.is_empty():
			if api_names.has(definition.platform_api_name):
				problems.append("achievement %s: duplicate platform_api_name" % definition.id)
			api_names[definition.platform_api_name] = true
	for definition in achievements:
		if definition == null:
			continue
		for required in definition.prerequisites:
			if required == definition.id:
				problems.append("achievement %s: lists itself as a prerequisite" % definition.id)
			elif not achievement_ids.has(required):
				problems.append("achievement %s: unknown prerequisite %s" % [definition.id, required])
	problems.append_array(_cycle_problems(achievement_ids))
	var map_ids := {}
	for map in starting_maps:
		if map == null or not ProfileData.is_valid_key(String(map.id)):
			problems.append("catalog: every starting map needs a stable MapDefinition.id")
			continue
		if map_ids.has(map.id):
			problems.append("starting map %s: listed twice" % map.id)
		map_ids[map.id] = true
	var unlock_ids := {}
	var targets := {}
	for rule in unlocks:
		if rule == null:
			problems.append("catalog: empty unlock slot")
			continue
		problems.append_array(rule.validate())
		if unlock_ids.has(rule.id):
			problems.append("unlock %s: duplicate id" % rule.id)
		unlock_ids[rule.id] = true
		if targets.has(rule.target_key()):
			problems.append("unlock %s: another rule already targets %s" % [rule.id, rule.target_id])
		targets[rule.target_key()] = true
		for required in rule.required_achievements:
			if not achievement_ids.has(required):
				problems.append("unlock %s: unknown required achievement %s" % [rule.id, required])
		if rule.target_kind == UnlockDefinition.TargetKind.STARTING_MAP and not map_ids.has(rule.target_id):
			problems.append("unlock %s: %s is not a listed starting map" % [rule.id, rule.target_id])
		if rule.target_kind == UnlockDefinition.TargetKind.CHARACTER and not known_character_ids.is_empty() \
				and not known_character_ids.has(rule.target_id):
			problems.append("unlock %s: unknown character %s" % [rule.id, rule.target_id])
	if not known_character_ids.is_empty() and not _any_default(UnlockDefinition.TargetKind.CHARACTER, known_character_ids):
		problems.append("catalog: at least one character must be available by default")
	if not starting_maps.is_empty() and not _any_default(UnlockDefinition.TargetKind.STARTING_MAP, map_ids.keys()):
		problems.append("catalog: at least one starting map must be available by default")
	# CONTENT READINESS (MapDefinition.content_ready): a future world may be
	# earned, but it can never be the default/fallback world.
	var ready_default := false
	for map in starting_maps:
		if map == null:
			continue
		var rule := find_unlock(UnlockDefinition.TargetKind.STARTING_MAP, map.id)
		var by_default := rule == null or rule.default_available
		if by_default and not map.content_ready:
			problems.append("starting map %s: available by default but its content is not ready" % map.id)
		if by_default and map.content_ready:
			ready_default = true
	if not starting_maps.is_empty() and not ready_default:
		problems.append("catalog: at least one READY starting map must be available by default")
	return problems


func _any_default(kind: UnlockDefinition.TargetKind, target_ids: Array) -> bool:
	for target: Variant in target_ids:
		var rule := find_unlock(kind, StringName(target))
		if rule == null or rule.default_available:
			return true
	return false


func _cycle_problems(by_id: Dictionary) -> PackedStringArray:
	# Depth-first search with three colours; every cycle is reported once
	# through the achievement where it was detected.
	var problems := PackedStringArray()
	var colour := {}
	for start: Variant in by_id:
		if int(colour.get(start, 0)) != 0:
			continue
		var stack: Array = [[start, 0]]
		colour[start] = 1
		while not stack.is_empty():
			var frame: Array = stack[stack.size() - 1]
			var node: StringName = frame[0]
			var definition: AchievementDefinition = by_id[node]
			var next_index: int = frame[1]
			if next_index >= definition.prerequisites.size():
				colour[node] = 2
				stack.pop_back()
				continue
			frame[1] = next_index + 1
			var required: StringName = definition.prerequisites[next_index]
			if not by_id.has(required) or required == node:
				continue
			var state := int(colour.get(required, 0))
			if state == 1:
				problems.append("achievement %s: prerequisite cycle through %s" % [node, required])
			elif state == 0:
				colour[required] = 1
				stack.append([required, 0])
	return problems
