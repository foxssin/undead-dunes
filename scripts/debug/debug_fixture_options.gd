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
# ---------------------------------------------------------------------------

const CharacterCatalog := preload("res://scripts/characters/character_catalog.gd")
const UltimateCatalog := preload("res://scripts/ultimates/ultimate_catalog.gd")

const DESERT := &"desert_dunes"
const NECROPOLIS := &"necropolis"
const MAPS: Array[Dictionary] = [
	{"id": DESERT, "label": "Desert Dunes"},
	{"id": NECROPOLIS, "label": "Necropolis"},
]
# RunSession.Mode values (0, 1, 2 never change).
const ENDLESS := 0
const MODES: Array[Dictionary] = [
	{"id": 0, "label": "Endless"},
	{"id": 1, "label": "Survive 5 Min"},
	{"id": 2, "label": "Survive 15 Min"},
]
const AREA_HOME := 0
const AREA_CISTERN := 1
const AREAS: Array[Dictionary] = [
	{"id": AREA_HOME, "label": "Start in the map's home area"},
	{"id": AREA_CISTERN, "label": "Start in the Sunken Cistern (Desert only)"},
]
# The real bosses: the starting world that hosts each, its role and the modes
# in which it can appear (empty = every mode).
const BOSSES: Array[Dictionary] = [
	{"id": &"dune_abomination", "label": "Dune Abomination (Desert regular)", "map": DESERT, "role": &"regular", "modes": []},
	{"id": &"gravebound_pursuer", "label": "Gravebound Pursuer (Desert hunter)", "map": DESERT, "role": &"hunter", "modes": [0, 2]},
	{"id": &"thirsting_saint", "label": "Thirsting Saint (Desert optional)", "map": DESERT, "role": &"optional", "modes": [0]},
	{"id": &"gravekeeper", "label": "Gravekeeper (Necropolis regular)", "map": NECROPOLIS, "role": &"regular", "modes": []},
	{"id": &"forgotten_king", "label": "Forgotten King (Necropolis optional)", "map": NECROPOLIS, "role": &"optional", "modes": [0]},
]
# The Necropolis on-map sites (NecropolisSiteEncounter.site_id; Endless only).
const SITES: Array[Dictionary] = [
	{"id": &"cursed_sarcophagus", "label": "Cursed Sarcophagus"},
	{"id": &"soul_altar", "label": "Soul Altar"},
	{"id": &"catacombs", "label": "Catacombs"},
]
# Enemies whose behaviour belongs to a world controller (spawned through it
# where the run has one; elsewhere only their body exists).
const CONTROLLED_ENEMIES: Array[StringName] = [&"necromancer", &"demi_reaper"]
const MAX_START_CLOCK := 3600.0
const MAX_START_LEVEL := 60


static func has_map(map_id: StringName) -> bool:
	for entry in MAPS:
		if entry.id == map_id:
			return true
	return false


static func map_label(map_id: StringName) -> String:
	for entry in MAPS:
		if entry.id == map_id:
			return String(entry.label)
	return String(map_id)


static func mode_label(mode: int) -> String:
	return String(MODES[mode].label) if mode >= 0 and mode < MODES.size() else "mode %d" % mode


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
	return "No Ultimate" if id == UltimateCatalog.NONE else UltimateCatalog.display_name(id)


static func boss_entry(boss_id: StringName) -> Dictionary:
	for entry in BOSSES:
		if entry.id == boss_id:
			return entry
	return {}


static func site_label(site_id: StringName) -> String:
	for entry in SITES:
		if entry.id == site_id:
			return String(entry.label)
	return ""


static func boss_problem(boss_id: StringName, map_id: StringName, mode: int) -> String:
	# "" when this run's world and mode host the boss; otherwise the fix.
	var entry := boss_entry(boss_id)
	if entry.is_empty():
		return "unknown boss '%s'" % boss_id
	if entry.map != map_id:
		return "%s lives on %s: choose that map and Reset" % [entry.label, map_label(entry.map)]
	var modes: Array = entry.modes
	if not modes.is_empty() and not modes.has(mode):
		var names := PackedStringArray()
		for allowed: int in modes:
			names.append(mode_label(allowed))
		return "%s appears only in %s: choose that mode and Reset" % [entry.label, ", ".join(names)]
	return ""


static func validate(selection: Dictionary) -> String:
	var map_id := StringName(selection.get("map", DESERT))
	if not has_map(map_id):
		return "Unknown map '%s': choose Desert Dunes or Necropolis." % map_id
	var mode := int(selection.get("mode", ENDLESS))
	if mode < 0 or mode >= MODES.size():
		return "Unknown mode: choose Endless, Survive 5 Min or Survive 15 Min."
	var area := int(selection.get("area", AREA_HOME))
	if area != AREA_HOME and area != AREA_CISTERN:
		return "Unknown start area."
	if area == AREA_CISTERN and map_id != DESERT:
		return "The Sunken Cistern belongs to the Desert Dunes: choose Desert Dunes, or start in the home area."
	var character := int(selection.get("character", 0))
	if character < 0 or character >= CharacterCatalog.count():
		return "Unknown character."
	var ultimate := StringName(selection.get("ultimate", UltimateCatalog.NONE))
	if ultimate != UltimateCatalog.NONE:
		if not UltimateCatalog.has(ultimate):
			return "Unknown Ultimate '%s'." % ultimate
		if not ultimate_choices(character).has(ultimate):
			return "%s belongs to another character: pick one of this character's Ultimates or none." \
				% UltimateCatalog.display_name(ultimate)
	var start := float(selection.get("start", 0.0))
	if not is_finite(start) or start < 0.0 or start > MAX_START_CLOCK:
		return "Start clock must be 0..%d seconds." % int(MAX_START_CLOCK)
	var level := int(selection.get("level", 1))
	if level < 1 or level > MAX_START_LEVEL:
		return "Start level must be 1..%d." % MAX_START_LEVEL
	return ""
