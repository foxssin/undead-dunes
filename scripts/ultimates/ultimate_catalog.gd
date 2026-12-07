extends RefCounted

# ---------------------------------------------------------------------------
# UltimateCatalog: THE central, data-driven table of the six Ultimates and
# their prototype numbers. Pure, preloaded (never a global class), names no
# autoload, so it compiles before any autoload exists.
#
# STATUS OF THE NUMBERS
# Every value in TUNING is a COORDINATOR STARTING VALUE for a testable
# prototype (Umsetzung-v1). None of them was calibrated against real player
# runs; balancing, native tests and stress evidence are still required.
#
# D (the reference damage)
# Every damage value is a multiple of D, the character's NORMAL weapon
# budget frozen at activation: WeaponStats.reference_volley(), i.e. the
# noncritical damage of ONE trigger/swing after ordinary upgrades and the
# existing mutation/blessing factor. For the Shotgun and a Split Shot pistol
# this is the TOTAL trigger budget (per-pellet damage x pellets), never the
# per-pellet value: an Ultimate budget is never multiplied by pellets.
#
# SLOTS AND UNLOCKS (exactly two per character, no third option)
#   first   unlocked by the character's first verified REGULAR boss victory
#   second  unlocked at character mastery level SECOND_UNLOCK_LEVEL (5)
# Unlock records are stored as profile unlock grants "ultimate.<id>".
#
# TEXTS
# name / description / hint are English SOURCE messages translated at the
# display boundary (localization/*.po); they never contain numbers that
# could drift from TUNING except where the text names the duration.
# ---------------------------------------------------------------------------

const NONE := &""
const SUN_LANCE := &"sun_lance"
const GRAVITY_CORE := &"gravity_core"
const CROSSFIRE := &"crossfire"
const DRAGON_BREATH := &"dragon_breath"
const TITAN_SCYTHE := &"titan_scythe"
const LAST_HARVEST := &"last_harvest"

const UNLOCK_BOSS := &"boss_victory"
const UNLOCK_MASTERY := &"mastery_level"
const SECOND_UNLOCK_LEVEL := 5
const UNLOCK_PREFIX := "ultimate."

# Charge (Umsetzung-v1 System): 90 active combat seconds fill one charge;
# every accepted regular DIRECT weapon kill adds 0.25 s, at most 30 s of kill
# contribution per charge cycle. One charge at most, never stacked.
const CHARGE_SECONDS := 90.0
const KILL_CHARGE_SECONDS := 0.25
const KILL_CHARGE_CAP_SECONDS := 30.0

# Ordered: index 0 = first slot, index 1 = second slot.
const BY_CHARACTER := {
	&"gunslinger": [SUN_LANCE, GRAVITY_CORE],
	&"scattergunner": [CROSSFIRE, DRAGON_BREATH],
	&"desert_reaper": [TITAN_SCYTHE, LAST_HARVEST],
}

const DEFINITIONS := {
	SUN_LANCE: {
		"character": &"gunslinger", "unlock": UNLOCK_BOSS, "sfx": &"ultimate_sun_lance",
		"name": "Sun Lance",
		"description": "For 2.5 seconds your pistol becomes a steerable beam of desert sunlight. Split Shot divides the beam; walls stop it.",
	},
	GRAVITY_CORE: {
		"character": &"gunslinger", "unlock": UNLOCK_MASTERY, "sfx": &"ultimate_gravity_core",
		"name": "Gravity Core",
		"description": "Launch one slow, heavy core that drags nearby undead in and grinds them down for 7 seconds. Bosses do not budge.",
	},
	CROSSFIRE: {
		"character": &"scattergunner", "unlock": UNLOCK_BOSS, "sfx": &"ultimate_crossfire",
		"name": "Crossfire",
		"description": "For 10 seconds every shot also fires four side arms, a wide cross-shaped wall of pellets.",
	},
	DRAGON_BREATH: {
		"character": &"scattergunner", "unlock": UNLOCK_MASTERY, "sfx": &"ultimate_dragon_breath",
		"name": "Dragon Breath",
		"description": "For 8 seconds each shot sets up to three struck enemies on fire. The flames leap once to nearby enemies.",
	},
	TITAN_SCYTHE: {
		"character": &"desert_reaper", "unlock": UNLOCK_BOSS, "sfx": &"ultimate_titan_scythe",
		"name": "Titan Scythe",
		"description": "For 18 seconds your scythe grows to giant size: longer reach, a wider arc and heavier swings.",
	},
	LAST_HARVEST: {
		"character": &"desert_reaper", "unlock": UNLOCK_MASTERY, "sfx": &"ultimate_last_harvest",
		"name": "Last Harvest",
		"description": "Three aimed cutting dashes in a row, each carving a spectral lane through the horde. Aim between the dashes.",
	},
}

# Prototype numbers (see STATUS OF THE NUMBERS). Units: seconds, world units
# (metres), multiples of D, degrees.
const TUNING := {
	SUN_LANCE: {
		"duration": 2.5, "tick": 0.1,
		# At most 20 D per target over the whole effect, split evenly over
		# 1 + Split Shot beams (each beam deals at most 20 D / beams per target).
		"target_budget_d": 20.0, "range": 22.0, "max_beams": 7, "beam_radius": 0.45,
		"max_targets_per_beam": 24, "max_ledger": 256,
	},
	GRAVITY_CORE: {
		"duration": 7.0, "speed": 2.0, "radius": 4.0, "tick": 0.25, "tick_d": 0.5,
		"max_targets": 16, "pull_speed": 3.0, "elite_pull_factor": 0.25, "boss_pull_factor": 0.0,
		"launch_offset": 1.2, "core_height": 1.0,
	},
	CROSSFIRE: {
		"duration": 10.0,
		# ONE extra pattern per accepted regular trigger (never per pellet,
		# never for a Double Blast follow-up): four side arms of ONE bounded
		# projectile each, together 1 D of extra budget (0.25 D per arm).
		"trigger_budget_d": 1.0, "arm_angles": [-90.0, -45.0, 45.0, 90.0], "arm_speed": 26.0,
		"arm_range": 12.0, "max_live_arms": 48, "max_spawns_per_step": 8,
	},
	DRAGON_BREATH: {
		"duration": 8.0, "ignites_per_trigger": 3, "burn_seconds": 3.0, "burn_tick": 0.5,
		"burn_tick_d": 0.15, "spread_targets": 2, "spread_radius": 2.5, "inherited_tick_d": 0.075,
		"max_burns": 32, "max_spread_queue": 16, "max_spread_queries_per_step": 4,
		"spread_query_results": 8, "max_trigger_ledger": 8,
	},
	TITAN_SCYTHE: {
		"duration": 18.0, "reach_mult": 1.8, "arc_mult": 1.35, "arc_cap": 300.0, "damage_mult": 1.25,
		"weapon_scale": 1.8,
	},
	LAST_HARVEST: {
		"dashes": 3, "gap": 0.25, "dash_distance": 4.0, "dash_seconds": 0.2, "damage_d": 2.0,
		"max_targets_per_dash": 24, "cut_radius": 0.9,
	},
}


static func ids() -> Array[StringName]:
	var result: Array[StringName] = []
	for character: StringName in BY_CHARACTER:
		for id: StringName in BY_CHARACTER[character]:
			result.append(id)
	return result


static func has(id: StringName) -> bool:
	return id != NONE and DEFINITIONS.has(id)


static func definition(id: StringName) -> Dictionary:
	return (DEFINITIONS[id] as Dictionary).duplicate(true) if has(id) else {}


static func tuning(id: StringName) -> Dictionary:
	# A COPY: an effect may never change the shared table.
	return (TUNING[id] as Dictionary).duplicate(true) if TUNING.has(id) else {}


static func for_character(character_id: StringName) -> Array[StringName]:
	var result: Array[StringName] = []
	for id: StringName in BY_CHARACTER.get(character_id, []):
		result.append(id)
	return result


static func character_of(id: StringName) -> StringName:
	return StringName((DEFINITIONS[id] as Dictionary)["character"]) if has(id) else NONE


static func slot_of(id: StringName) -> int:
	# 0 = first (boss victory), 1 = second (mastery), -1 = unknown.
	var character := character_of(id)
	if character == NONE:
		return -1
	return (BY_CHARACTER[character] as Array).find(id)


static func unlock_rule(id: StringName) -> StringName:
	return StringName((DEFINITIONS[id] as Dictionary)["unlock"]) if has(id) else NONE


static func unlock_id(id: StringName) -> StringName:
	return StringName(UNLOCK_PREFIX + String(id))


static func display_name(id: StringName) -> String:
	return String((DEFINITIONS[id] as Dictionary)["name"]) if has(id) else ""


static func description(id: StringName) -> String:
	return String((DEFINITIONS[id] as Dictionary)["description"]) if has(id) else ""


static func sfx(id: StringName) -> StringName:
	return StringName((DEFINITIONS[id] as Dictionary)["sfx"]) if has(id) else &""


static func duration(id: StringName) -> float:
	# The effect's nominal active window (Last Harvest: its dash sequence).
	var values := tuning(id)
	if values.has("duration"):
		return float(values["duration"])
	if id == LAST_HARVEST:
		return float(values["dashes"]) * float(values["dash_seconds"]) + float(int(values["dashes"]) - 1) * float(values["gap"])
	return 0.0


static func source_messages() -> PackedStringArray:
	# Every player-facing source message of this table (catalog coverage).
	var messages := PackedStringArray()
	for id: StringName in DEFINITIONS:
		messages.append(display_name(id))
		messages.append(description(id))
	return messages
