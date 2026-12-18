extends RefCounted

# ---------------------------------------------------------------------------
# PassiveOriginText: the translated player-facing ORIGIN lines of one passive
# (docs/ARCHITECTURE.md "Passives"): where it is bought or earned, its price,
# what removes it again. Pure presentation, preloaded by the passive selection
# dialog and the loadout panel; reads ONE "known" entry of
# GameProgress.get_passive_loadout_view (PassiveOrigins.describe fields). An
# entry without "origin_kind" (older or synthetic views) is a character tree
# origin, exactly as before origins had kinds.
#
#   kind            card (locked)            detail / hint (locked, owned)
#   character_node  {cost} SP in the         buy it in the {character} tree;
#                   {character} tree         a respec of that tree removes it
#   shared_node     {cost} SP for the        buy {skill} in the shared skills
#                   shared skill {skill}     with the viewed character's SP;
#                                            a shared reset removes it
#   achievement     earn {achievement}       earn {achievement}; permanent
#   (incomplete)    Locked                   Locked
# Names are translated: the character, the shared node and the achievement
# are English source messages in localization/*.po.
# ---------------------------------------------------------------------------

const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")


static func kind(known: Dictionary) -> StringName:
	var value: Variant = known.get("origin_kind", PassiveCatalog.ORIGIN_CHARACTER_NODE)
	return StringName(value) if value is String or value is StringName else &""


static func source_name(known: Dictionary) -> String:
	# The translated readable name of the origin: the character (tree), the
	# shared skill or the achievement.
	var origin_kind := kind(known)
	if origin_kind == PassiveCatalog.ORIGIN_CHARACTER_NODE:
		return character_name(StringName(known.get("origin_character", &"")))
	var source := String(known.get("origin_name", ""))
	return LocText.translate(source) if not source.is_empty() else ""


static func card_locked_text(known: Dictionary) -> String:
	# The short state line of a locked card.
	var origin_kind := kind(known)
	var cost := int(known.get("cost", 0))
	if origin_kind == PassiveCatalog.ORIGIN_CHARACTER_NODE:
		return LocText.tr_format("Locked: {cost} SP in the {character} tree", {"cost": cost,
			"character": source_name(known)})
	if origin_kind == PassiveCatalog.ORIGIN_SHARED_NODE:
		return LocText.tr_format("Locked: {cost} SP for the shared skill {skill}", {"cost": cost,
			"skill": source_name(known)})
	if origin_kind == PassiveCatalog.ORIGIN_ACHIEVEMENT:
		return LocText.tr_format("Locked: earn the achievement {achievement}", {"achievement": source_name(known)})
	return LocText.translate("Locked")


static func locked_detail_text(known: Dictionary, passive_text: String) -> String:
	# Where and how a locked passive is obtained (detail panel, loadout hint).
	# `passive_text` is the already translated passive name.
	var origin_kind := kind(known)
	if origin_kind == PassiveCatalog.ORIGIN_CHARACTER_NODE:
		return LocText.tr_format("{passive}: buy it in the {character} tree for {cost} SP (needs {node} rank {rank}). Once bought, every character can equip it.",
			{"passive": passive_text, "character": source_name(known), "cost": int(known.get("cost", 0)),
				"node": LocText.translate(String(known.get("requires_name", ""))),
				"rank": int(known.get("requires_rank", 1))})
	if origin_kind == PassiveCatalog.ORIGIN_SHARED_NODE:
		return LocText.tr_format("{passive}: buy the shared skill {skill} for {cost} SP, paid by the character you are viewing. Once bought, every character can equip it.",
			{"passive": passive_text, "skill": source_name(known), "cost": int(known.get("cost", 0))})
	if origin_kind == PassiveCatalog.ORIGIN_ACHIEVEMENT:
		return LocText.tr_format("{passive}: earn the achievement {achievement} to unlock it for good. Once earned, every character can equip it.",
			{"passive": passive_text, "achievement": source_name(known)})
	return LocText.translate("Locked")


static func owned_detail_text(known: Dictionary) -> String:
	# Through what an owned passive is owned and what removes it again.
	var origin_kind := kind(known)
	if origin_kind == PassiveCatalog.ORIGIN_SHARED_NODE:
		return LocText.tr_format("Owned through the shared skill {skill}. Every character can equip it; resetting the shared skills removes it again.",
			{"skill": source_name(known)})
	if origin_kind == PassiveCatalog.ORIGIN_ACHIEVEMENT:
		return LocText.tr_format("Owned through the achievement {achievement}. Every character can equip it; no respec removes it.",
			{"achievement": source_name(known)})
	return LocText.tr_format("Owned through the {character} tree. Every character can equip it; a respec of that tree removes it again.",
		{"character": source_name(known)})


static func not_owned_reason(known: Dictionary) -> String:
	# The status line when Equip is refused because the passive is locked.
	var origin_kind := kind(known)
	if origin_kind == PassiveCatalog.ORIGIN_SHARED_NODE:
		return LocText.translate("Locked: buy its shared skill first. Nothing was changed.")
	if origin_kind == PassiveCatalog.ORIGIN_ACHIEVEMENT:
		return LocText.translate("Locked: earn its achievement first. Nothing was changed.")
	return LocText.translate("Locked: buy it in its origin tree first. Nothing was changed.")


static func character_name(character_id: StringName) -> String:
	for index in range(CHARACTERS.count()):
		var definition := CHARACTERS.get_definition(index)
		if definition.id == character_id:
			return LocText.translate(definition.display_name)
	return String(character_id)
