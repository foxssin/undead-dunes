extends RefCounted

# ---------------------------------------------------------------------------
# CharacterStatText: player-facing text of the four character stats (base stats,
# docs/ARCHITECTURE.md "Character base stats") for the Character Selection
# cards and the Skill Tree's stat preview. Pure and static; reads ONLY the
# plain stat view of GameProgress.get_character_stat_view() (the same
# snapshot code path a run freezes), never a Resource or the live run.
#
# Units: Health in HP, Walking Speed in m/s, Armour as the percent of enemy
# hit damage prevented, Luck as a RELATIVE "+x%" drop-chance bonus (never
# percentage points, never a guaranteed reward). Every value is the
# EFFECTIVE value with the character's current permanent purchases; when it
# differs from the character's base, "(base ...)" follows, so base vs
# effective is always visible. Numbers use LocText.format_number (decimal
# comma in German / Polish).
# ---------------------------------------------------------------------------

const EPSILON := 0.00001


static func _num(value: float, max_decimals: int) -> String:
	return LocText.format_number(value, 0, max_decimals)


static func _differs(a: float, b: float) -> bool:
	return absf(a - b) > EPSILON


static func _read(stats: Dictionary, key: String, fallback: float) -> float:
	var value: Variant = stats.get(key, fallback)
	if value is float or value is int:
		return float(value)
	return fallback


static func values(stats: Dictionary) -> Dictionary:
	# Effective and base display numbers (HP, m/s, percent, percent).
	return {
		"hp": _read(stats, "max_hp", 100.0), "hp_base": _read(stats, "base_max_hp", 100.0),
		"walk": _read(stats, "walk_effective", _read(stats, "walk_speed", 8.0)),
		"walk_base": _read(stats, "base_walk_speed", 8.0),
		"armour": _read(stats, "armour", 0.0) * 100.0, "armour_base": _read(stats, "base_armour", 0.0) * 100.0,
		"luck": _read(stats, "luck", 0.0) * 100.0, "luck_base": _read(stats, "base_luck", 0.0) * 100.0,
	}


static func lines(stats: Dictionary) -> PackedStringArray:
	# Four full lines (Skill Tree preview, card tooltip).
	var v := values(stats)
	var hp: float = v["hp"]
	var hp_base: float = v["hp_base"]
	var walk: float = v["walk"]
	var walk_base: float = v["walk_base"]
	var armour: float = v["armour"]
	var armour_base: float = v["armour_base"]
	var luck: float = v["luck"]
	var luck_base: float = v["luck_base"]
	var result := PackedStringArray()
	if _differs(hp, hp_base):
		result.append(LocText.tr_format("skill_tree.health_value_hp_base_base", {"value": _num(hp, 1), "base": _num(hp_base, 1)}))
	else:
		result.append(LocText.tr_format("skill_tree.health_value_hp", {"value": _num(hp, 1)}))
	if _differs(walk, walk_base):
		result.append(LocText.tr_format("skill_tree.walking_speed_value_m_s_base",
			{"value": _num(walk, 2), "base": _num(walk_base, 2)}))
	else:
		result.append(LocText.tr_format("skill_tree.walking_speed_value_m_s", {"value": _num(walk, 2)}))
	if _differs(armour, armour_base):
		result.append(LocText.tr_format("skill_tree.armour_value_percent_less_damage_from",
			{"value": _num(armour, 1), "base": _num(armour_base, 1)}))
	else:
		result.append(LocText.tr_format("skill_tree.armour_value_percent_less_damage", {"value": _num(armour, 1)}))
	if _differs(luck, luck_base):
		result.append(LocText.tr_format("skill_tree.luck_value_percent_coin_and_medkit",
			{"value": _num(luck, 1), "base": _num(luck_base, 1)}))
	else:
		result.append(LocText.tr_format("skill_tree.luck_value_percent_coin_and", {"value": _num(luck, 1)}))
	return result


static func compact_lines(stats: Dictionary) -> PackedStringArray:
	# Two short lines for a character card: "HP · m/s" and "Armour · Luck".
	var v := values(stats)
	var hp: float = v["hp"]
	var hp_base: float = v["hp_base"]
	var walk: float = v["walk"]
	var walk_base: float = v["walk_base"]
	var armour: float = v["armour"]
	var armour_base: float = v["armour_base"]
	var luck: float = v["luck"]
	var luck_base: float = v["luck_base"]
	var hp_text := LocText.tr_format("skill_tree.value_hp_base_base", {"value": _num(hp, 1), "base": _num(hp_base, 1)}) \
		if _differs(hp, hp_base) else LocText.tr_format("skill_tree.value_hp", {"value": _num(hp, 1)})
	var walk_text := LocText.tr_format("skill_tree.value_m_s_base_base", {"value": _num(walk, 2), "base": _num(walk_base, 2)}) \
		if _differs(walk, walk_base) else LocText.tr_format("skill_tree.value_m_s", {"value": _num(walk, 2)})
	var armour_text := LocText.tr_format("skill_tree.armour_value_percent_base_base", {"value": _num(armour, 1), "base": _num(armour_base, 1)}) \
		if _differs(armour, armour_base) else LocText.tr_format("skill_tree.armour_value_percent", {"value": _num(armour, 1)})
	var luck_text := LocText.tr_format("skill_tree.luck_value_percent_base_base", {"value": _num(luck, 1), "base": _num(luck_base, 1)}) \
		if _differs(luck, luck_base) else LocText.tr_format("skill_tree.luck_value_percent", {"value": _num(luck, 1)})
	return PackedStringArray([hp_text + " · " + walk_text, armour_text + " · " + luck_text])


static func heading() -> String:
	return LocText.translate("skill_tree.character_stats_for_your_next")


static func explanation() -> String:
	return LocText.translate("skill_tree.base_values_of_this_character")


static func tooltip(stats: Dictionary) -> String:
	return heading() + "\n" + "\n".join(lines(stats)) + "\n" + explanation()
