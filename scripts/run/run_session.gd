extends Node

# Registered as the RunSession autoload in project.godot. An autoload
# stays in the SceneTree when the title screen or arena is replaced.
# Keep menu choices and the one-shot debug-entry flag here. Statistics belong
# to each Arena instance, so elapsed time and kills reset when restarting.
# SURVIVAL_15 ("Survive 15 Min") is APPENDED: the existing ids 0 and 1 never
# change (RunModePolicy mirrors all three values).
enum Mode { ENDLESS, SURVIVAL, SURVIVAL_15 }

# The title stores the choice before opening the arena. Restart preserves
# it, and the title preselects it when returning. F6 on arena.tscn in a
# fresh process defaults to Endless because no menu choice was made yet.
var selected_mode: Mode = Mode.ENDLESS

# Persist the chosen character as well as the game mode across scene
# changes. Weapon ranks still live on each fresh Player and never persist.
# The value is an index into CharacterCatalog.DEFINITIONS (catalog order,
# not menu display order); 0 is the default Gunslinger.
var selected_character: int = 0

# ULTIMATE LOADOUT CHOICE (session only, like the character): catalog index
# -> Ultimate id chosen in CharacterSelect. Missing = NONE (the default; a
# newly unlocked Ultimate is NEVER equipped automatically). The value is only
# a request: GameProgress.resolve_ultimate() validates it (unknown, corrupt,
# cross-character and locked ids resolve to NONE) and the Arena freezes the
# result for the whole run. Restart keeps the choice.
var selected_ultimates: Dictionary = {}

# STARTING WORLD (session only): the MapDefinition.id of the starting world
# CONFIRMED in MapSelection (scripts/ui/menus/map_selection.gd). Only that
# screen's accepted Confirm writes it; browsing its cards never does. Only a
# registered, available AND content-ready world may start, in any mode
# (GameProgress.check_run_entry, asked by MapSelection Confirm,
# CharacterSelect Play and again by the Arena's run entry gate): the Desert
# Dunes (also the default of a fresh process) and, once earned, the
# Necropolis (Endless, Survive 5 Min and Survive 15 Min). A forged/stale or
# refused selection is refused, never replaced by another world.
const DEFAULT_MAP_ID := &"desert_dunes"
var selected_map_id: StringName = DEFAULT_MAP_ID
# Reason code of the last refused run entry (&"" = none); shown by the title.
var last_entry_refusal: StringName = &""

# The developer command-line route is consumed once per process. Returning to
# Title from a debug fixture must not immediately launch it again.
var debug_cli_consumed := false


func get_ultimate(character_index: int) -> StringName:
	var value: Variant = selected_ultimates.get(character_index, &"")
	return StringName(value) if value is StringName or value is String else &""


func set_ultimate(character_index: int, ultimate_id: StringName) -> void:
	if ultimate_id == &"":
		selected_ultimates.erase(character_index)
	else:
		selected_ultimates[character_index] = ultimate_id


func reset_choices() -> void:
	# DELETE SAVEGAME (GameProgress.erase_local_progress): the menu choices of
	# a fresh process, so nothing chosen with the deleted progress (an earned
	# world, character or Ultimate) survives into the fresh session.
	# debug_cli_consumed stays: it guards a developer route, not a choice.
	selected_mode = Mode.ENDLESS
	selected_character = 0
	selected_ultimates = {}
	selected_map_id = DEFAULT_MAP_ID
	last_entry_refusal = &""


func format_time(total_seconds: int) -> String:
	# Share one MM:SS formatter between HUD and result screen. Clamp below
	# zero so countdowns cannot go negative; keep minutes unbounded so
	# Endless runs lasting more than an hour still display correctly.
	var seconds := maxi(0, total_seconds)
	var minutes := floori(float(seconds) / 60.0)
	var remainder := seconds % 60
	return "%02d:%02d" % [minutes, remainder]
