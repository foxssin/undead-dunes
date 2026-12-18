extends RefCounted

# ---------------------------------------------------------------------------
# DebugFixtureOptions: the data-driven rosters of the developer Debug Arena
# and the validation of a fixture selection. Pure: no node, no autoload, so
# SceneTree suites may preload it. The Debug Arena UI builds its lists from
# these tables and the DebugHooks commands check the same tables, so a hidden
# menu entry is never the only guard.
#
# Characters and Ultimates come from their own catalogs (CharacterCatalog,
# UltimateCatalog): a new character or Ultimate appears without an edit here.
# Maps, modes, start areas, bosses and Necropolis sites are listed below with
# the world (and modes) that host them, so an impossible combination is
# refused with a reason that names the fix.
#
# A selection is a Dictionary: "map" (MapDefinition id), "mode"
# (RunSession.Mode value), "area" (AREA_HOME / AREA_CISTERN), "character"
# (CharacterCatalog index), "ultimate" (UltimateCatalog id, &"" = none),
# "start" (clock seconds) and "level" (start level). validate() returns "" or
# the reason.
#
# TEXT: every "label" below is a neutral debug.* message key, resolved at
# display time. text() is the debug UI's one translation wrapper: it
# translates a key, then fills the template's %-placeholders in order, so the
# formatting behaviour of the former literals stays identical. Keys and
# descriptors passed as values (authored display names) are resolved first.
# ---------------------------------------------------------------------------

const CharacterCatalog := preload("res://scripts/characters/character_catalog.gd")
const UltimateCatalog := preload("res://scripts/ultimates/ultimate_catalog.gd")

const DESERT := &"desert_dunes"
const NECROPOLIS := &"necropolis"
const MAPS: Array[Dictionary] = [
	{"id": DESERT, "label": "debug.map.desert_dunes"},
	{"id": NECROPOLIS, "label": "debug.map.necropolis"},
]
# RunSession.Mode values (0, 1, 2 never change).
const ENDLESS := 0
const MODES: Array[Dictionary] = [
	{"id": 0, "label": "debug.mode.endless"},
	{"id": 1, "label": "debug.mode.survive_5"},
	{"id": 2, "label": "debug.mode.survive_15"},
]
const AREA_HOME := 0
const AREA_CISTERN := 1
const AREAS: Array[Dictionary] = [
	{"id": AREA_HOME, "label": "debug.area.home"},
	{"id": AREA_CISTERN, "label": "debug.area.cistern"},
]
# The real bosses: the starting world that hosts each, its role and the modes
# in which it can appear (empty = every mode).
const BOSSES: Array[Dictionary] = [
	{"id": &"dune_abomination", "label": "debug.boss.dune_abomination", "map": DESERT, "role": &"regular", "modes": []},
	{"id": &"gravebound_pursuer", "label": "debug.boss.gravebound_pursuer", "map": DESERT, "role": &"hunter", "modes": [0, 2]},
	{"id": &"thirsting_saint", "label": "debug.boss.thirsting_saint", "map": DESERT, "role": &"optional", "modes": [0]},
	{"id": &"gravekeeper", "label": "debug.boss.gravekeeper", "map": NECROPOLIS, "role": &"regular", "modes": []},
	{"id": &"forgotten_king", "label": "debug.boss.forgotten_king", "map": NECROPOLIS, "role": &"optional", "modes": [0]},
]
# The Necropolis on-map sites (NecropolisSiteEncounter.site_id; Endless only).
const SITES: Array[Dictionary] = [
	{"id": &"cursed_sarcophagus", "label": "debug.site.cursed_sarcophagus"},
	{"id": &"soul_altar", "label": "debug.site.soul_altar"},
	{"id": &"catacombs", "label": "debug.site.catacombs"},
]
# Enemies whose behaviour belongs to a world controller (spawned through it
# where the run has one; elsewhere only their body exists).
const CONTROLLED_ENEMIES: Array[StringName] = [&"necromancer", &"demi_reaper"]
const MAX_START_CLOCK := 3600.0
const MAX_START_LEVEL := 60


static func text(key: String, args: Array = []) -> String:
	# Translate a debug.* key, then fill its %-placeholders in their order.
	var template := LocText.translate(key)
	if args.is_empty() or not template.contains("%"):
		return template
	var values: Array = []
	for value: Variant in args:
		values.append(display(value))
	return template % values


static func display(value: Variant) -> Variant:
	# A key or descriptor (authored display name) becomes its current text;
	# other strings stay verbatim, numbers stay numbers for %d / %f.
	if value is String or value is StringName or LocText.is_descriptor(value) or LocText.is_number(value):
		return LocText.render_param(value)
	return value


static func has_map(map_id: StringName) -> bool:
	for entry in MAPS:
		if entry.id == map_id:
			return true
	return false


static func map_label_id(map_id: StringName) -> String:
	# The label key of a known map, else the raw id (shown verbatim).
	for entry in MAPS:
		if entry.id == map_id:
			return String(entry.label)
	return String(map_id)


static func map_label(map_id: StringName) -> String:
	return String(display(map_label_id(map_id)))


static func mode_label_id(mode: int) -> Variant:
	# The label key of a known mode, else a descriptor naming the raw value.
	if mode >= 0 and mode < MODES.size():
		return String(MODES[mode].label)
	return LocText.msg("debug.mode.unknown", {"mode": mode})


static func mode_label(mode: int) -> String:
	return String(display(mode_label_id(mode)))


static func default_map(session_map: StringName) -> StringName:
	# The fixture opens on the session's world when it is a known one.
	return session_map if has_map(session_map) else DESERT


static func ultimate_choices(character_index: int) -> Array[StringName]:
	# NONE first, then the character's own Ultimates in slot order.
	var result: Array[StringName] = [UltimateCatalog.NONE]
	if character_index >= 0 and character_index < CharacterCatalog.count():
		result.append_array(UltimateCatalog.for_character(CharacterCatalog.get_definition(character_index).id))
	return result


static func ultimate_label(id: StringName) -> String:
	if id == UltimateCatalog.NONE:
		return text("debug.ultimate.none")
	return String(display(UltimateCatalog.display_name(id)))


static func boss_entry(boss_id: StringName) -> Dictionary:
	for entry in BOSSES:
		if entry.id == boss_id:
			return entry
	return {}


static func site_label(site_id: StringName) -> String:
	# The shown name of a known site; "" for an unknown id.
	for entry in SITES:
		if entry.id == site_id:
			return String(display(entry.label))
	return ""


static func boss_problem(boss_id: StringName, map_id: StringName, mode: int) -> String:
	# "" when this run's world and mode host the boss; otherwise the fix.
	var entry := boss_entry(boss_id)
	if entry.is_empty():
		return text("debug.options.unknown_boss", [String(boss_id)])
	if entry.map != map_id:
		return text("debug.options.boss_other_map", [entry.label, map_label_id(entry.map)])
	var modes: Array = entry.modes
	if not modes.is_empty() and not modes.has(mode):
		var names := PackedStringArray()
		for allowed: int in modes:
			names.append(mode_label(allowed))
		return text("debug.options.boss_other_mode", [entry.label, ", ".join(names)])
	return ""


static func validate(selection: Dictionary) -> String:
	var map_id := StringName(selection.get("map", DESERT))
	if not has_map(map_id):
		return text("debug.options.unknown_map", [String(map_id), map_label_id(DESERT), map_label_id(NECROPOLIS)])
	var mode := int(selection.get("mode", ENDLESS))
	if mode < 0 or mode >= MODES.size():
		return text("debug.options.unknown_mode", [mode_label_id(0), mode_label_id(1), mode_label_id(2)])
	var area := int(selection.get("area", AREA_HOME))
	if area != AREA_HOME and area != AREA_CISTERN:
		return text("debug.options.unknown_area")
	if area == AREA_CISTERN and map_id != DESERT:
		return text("debug.options.cistern_desert_only", [map_label_id(DESERT), map_label_id(DESERT)])
	var character := int(selection.get("character", 0))
	if character < 0 or character >= CharacterCatalog.count():
		return text("debug.options.unknown_character")
	var ultimate := StringName(selection.get("ultimate", UltimateCatalog.NONE))
	if ultimate != UltimateCatalog.NONE:
		if not UltimateCatalog.has(ultimate):
			return text("debug.options.unknown_ultimate", [String(ultimate)])
		if not ultimate_choices(character).has(ultimate):
			return text("debug.options.foreign_ultimate", [UltimateCatalog.display_name(ultimate)])
	var start := float(selection.get("start", 0.0))
	if not is_finite(start) or start < 0.0 or start > MAX_START_CLOCK:
		return text("debug.options.start_clock_range", [int(MAX_START_CLOCK)])
	var level := int(selection.get("level", 1))
	if level < 1 or level > MAX_START_LEVEL:
		return text("debug.options.start_level_range", [MAX_START_LEVEL])
	return ""
