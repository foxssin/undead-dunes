extends RefCounted

# ---------------------------------------------------------------------------
# RewardNoticeModel: turns the grants of ONE accepted GameProgress change into
# permanent reward notices (Reward Presentation). Pure and preloaded: no node,
# no autoload identifier; it reads the catalog and returns plain data.
#
# WHAT GETS A RICH NOTICE (everything else keeps the compact banner)
#   KIND_WORLD      a newly granted STARTING_MAP unlock (the Necropolis). An
#                   unready world says IN DEVELOPMENT and "Unlocked for a
#                   future update."; it never offers a way to start it.
#   KIND_ULTIMATE   a newly granted Ultimate ("ultimate.<id>"). Nothing equips
#                   it: the text points to Character Select.
#   KIND_CHARACTER  a newly granted CHARACTER unlock (supported for future
#                   catalog data; every shipped character is default-available,
#                   so the shipped game never produces one).
# Ordinary achievements are NOT turned into modal notices.
#
# BUNDLING (related events only)
# An achievement granted in the SAME change that is one of a world/character
# unlock's required_achievements is shown as that notice's smaller "related"
# strip (with its achieved art, AchievementDefinition.display_icon) instead of its own
# banner: "The Hunter Becomes the Hunted" under WORLD UNLOCKED - NECROPOLIS.
# Its id is listed in "bundled" so the service does not announce it twice.
#
# FALLBACK
# Every notice carries "fallback": the exact compact banner announcements the
# service makes without a rich presenter ([id, name key, template key] in the compact
# order: related achievements first, then the unlock). If no rich presenter
# accepts the notice (no live Arena, RESULT, overflow, Title/Restart before it
# was shown) the service announces exactly these, so nothing is lost.
#
# KEYS are "unlock:<grant id>" (grant ids are unique per profile), so a
# replayed or re-derived grant can never be presented twice by the queue.
# ---------------------------------------------------------------------------

const Queue := preload("res://scripts/rewards/reward_presentation_queue.gd")
const UltimateCatalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const CharacterCatalog := preload("res://scripts/characters/character_catalog.gd")

const KEY_PREFIX := "unlock:"
# Message keys of the compact banner sentences around {name}.
const ACHIEVEMENT_TEMPLATE := "progress.achievement_earned_name"
const WORLD_TEMPLATE := "pursuer.new_world_unlocked_name"
const WORLD_DEVELOPMENT_TEMPLATE := "pursuer.new_world_unlocked_name_in"
const ULTIMATE_TEMPLATE := "skill.ultimate_unlocked_name"
const CHARACTER_TEMPLATE := "pursuer.new_character_unlocked_name"
const MAX_RELATED := 3

# Optional authored reason lines by grant id (presentation data; message
# keys translated at display). Without an entry the reason is derived from
# the rule ("pursuer.requirement_met_requirement" + the achievement rule).
const REASON_OVERRIDES := {
	"starting_map.necropolis": "pursuer.gravebound_pursuer_has_fallen",
}


static func notice_key(grant_id: StringName) -> String:
	return KEY_PREFIX + String(grant_id)


static func build(grants: Dictionary, ultimate_ids: Array, catalog: ProgressionCatalog) -> Dictionary:
	# grants: ProgressionRules.evaluate() result; ultimate_ids: UltimateRules.
	# evaluate() result (Ultimate ids). Returns {"notices": Array[Dictionary],
	# "bundled": Array[StringName]} in deterministic grant order.
	var notices: Array[Dictionary] = []
	var bundled: Array[StringName] = []
	var achievements: Array = grants.get("achievements", [])
	var unlocks: Array = grants.get("unlocks", [])
	if catalog != null:
		for raw_id: Variant in unlocks:
			var unlock_id := StringName(raw_id)
			var rule := catalog.get_unlock(unlock_id)
			if rule == null:
				continue
			var related := _related(rule, achievements, catalog)
			var notice := {}
			if rule.target_kind == UnlockDefinition.TargetKind.STARTING_MAP:
				notice = world_notice(rule, catalog.get_starting_map(rule.target_id), related, catalog)
			elif rule.target_kind == UnlockDefinition.TargetKind.CHARACTER:
				notice = character_notice(rule, _character(rule.target_id), related, catalog)
			if notice.is_empty():
				continue
			for entry: Dictionary in related:
				bundled.append(StringName(entry.id))
			notices.append(notice)
	for raw_ultimate: Variant in ultimate_ids:
		var ultimate := ultimate_notice(StringName(raw_ultimate))
		if not ultimate.is_empty():
			notices.append(ultimate)
	return {"notices": notices, "bundled": bundled}


static func world_notice(rule: UnlockDefinition, map: MapDefinition, related: Array[Dictionary],
		catalog: ProgressionCatalog) -> Dictionary:
	if rule == null or map == null:
		return {}
	var fallback: Array = _related_fallback(related)
	fallback.append([rule.id, map.display_name, WORLD_TEMPLATE if map.content_ready else WORLD_DEVELOPMENT_TEMPLATE])
	return {"key": notice_key(rule.id), "scope": Queue.SCOPE_PERMANENT, "kind": Queue.KIND_WORLD,
		"grant_id": rule.id, "target_id": map.id, "name": map.display_name,
		"in_development": not map.content_ready, "reason": reason_for(rule, catalog),
		"related": related, "art_key": StringName("unlock.world." + String(map.id)), "definition_art": null,
		"fallback": fallback}


static func character_notice(rule: UnlockDefinition, character: CharacterDefinition, related: Array[Dictionary],
		catalog: ProgressionCatalog) -> Dictionary:
	if rule == null or character == null:
		return {}
	var fallback: Array = _related_fallback(related)
	fallback.append([rule.id, character.display_name, CHARACTER_TEMPLATE])
	return {"key": notice_key(rule.id), "scope": Queue.SCOPE_PERMANENT, "kind": Queue.KIND_CHARACTER,
		"grant_id": rule.id, "target_id": character.id, "name": character.display_name,
		"in_development": false, "reason": reason_for(rule, catalog), "related": related,
		"art_key": StringName("unlock.character." + String(character.id)), "definition_art": character.portrait,
		"fallback": fallback}


static func ultimate_notice(ultimate_id: StringName) -> Dictionary:
	if not UltimateCatalog.has(ultimate_id):
		return {}
	var grant_id := UltimateCatalog.unlock_id(ultimate_id)
	var character_id := UltimateCatalog.character_of(ultimate_id)
	var character := _character(character_id)
	var character_name := character.display_name if character != null else String(character_id)
	var reason := {}
	if UltimateCatalog.unlock_rule(ultimate_id) == UltimateCatalog.UNLOCK_BOSS:
		reason = LocText.msg("pursuer.first_regular_boss_defeated_with", {"character": LocText.msg(character_name)})
	else:
		# The second option has no live unlock rule (UltimateRules); a
		# grant of it only ever comes from earlier, retained progress.
		reason = LocText.msg("pursuer.kept_from_character_s_earlier", {"character": LocText.msg(character_name)})
	var no_related: Array[Dictionary] = []
	return {"key": notice_key(grant_id), "scope": Queue.SCOPE_PERMANENT, "kind": Queue.KIND_ULTIMATE,
		"grant_id": grant_id, "target_id": ultimate_id, "name": UltimateCatalog.display_name(ultimate_id),
		"character_id": character_id, "character_name": character_name, "in_development": false,
		"reason": reason, "related": no_related,
		"art_key": StringName("unlock.ultimate." + String(ultimate_id)), "definition_art": null,
		"fallback": [[grant_id, UltimateCatalog.display_name(ultimate_id), ULTIMATE_TEMPLATE]]}


static func reason_for(rule: UnlockDefinition, catalog: ProgressionCatalog) -> Variant:
	# A source message or descriptor (translated at display).
	if rule == null:
		return ""
	if REASON_OVERRIDES.has(String(rule.id)):
		return String(REASON_OVERRIDES[String(rule.id)])
	if catalog != null:
		for required: StringName in rule.required_achievements:
			var definition := catalog.get_achievement(required)
			if definition != null and not definition.description.is_empty():
				return LocText.msg("pursuer.requirement_met_requirement", {"requirement": LocText.msg(definition.description)})
	return ""


static func _related(rule: UnlockDefinition, achievements: Array, catalog: ProgressionCatalog) -> Array[Dictionary]:
	# Achievements of THIS change that the rule required (see BUNDLING).
	var related: Array[Dictionary] = []
	for raw_id: Variant in achievements:
		if related.size() >= MAX_RELATED:
			break
		var achievement_id := StringName(raw_id)
		if not rule.required_achievements.has(achievement_id):
			continue
		var definition := catalog.get_achievement(achievement_id)
		if definition == null:
			continue
		# Just earned: the achieved art of the pair (else the one-icon fallback).
		related.append({"id": definition.id, "name": definition.display_name, "icon": definition.display_icon(true)})
	return related


static func _related_fallback(related: Array[Dictionary]) -> Array:
	var fallback: Array = []
	for entry in related:
		fallback.append([StringName(entry.id), String(entry.name), ACHIEVEMENT_TEMPLATE])
	return fallback


static func _character(character_id: StringName) -> CharacterDefinition:
	for definition: CharacterDefinition in CharacterCatalog.DEFINITIONS:
		if definition.id == character_id:
			return definition
	return null


static func source_messages() -> PackedStringArray:
	# Every authored source message of this table (catalog coverage tests).
	var messages := PackedStringArray()
	for value: Variant in REASON_OVERRIDES.values():
		messages.append(String(value))
	messages.append_array([ACHIEVEMENT_TEMPLATE, WORLD_TEMPLATE, WORLD_DEVELOPMENT_TEMPLATE, ULTIMATE_TEMPLATE,
		CHARACTER_TEMPLATE])
	return messages
