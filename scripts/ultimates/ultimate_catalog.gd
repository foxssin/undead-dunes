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
# CHANGED CONTRACT (skill trees, package 2a, docs/SKILL_TREES.md): BOTH
# options are bought in the character's skill tree (SkillTreeCatalog: slot 0
# for 6 Skill Points after Weapon Damage rank 1, slot 1 for 8 after Walking
# Speed rank 1). The "unlock" field below is HISTORY only: UNLOCK_BOSS marks
# the option the retired P1 bridge unlocked with the first regular boss
# victory, UNLOCK_RETAINED the option that only a recorded right could hold.
# Rights from before the trees are kept as retained ownership (UltimateRules);
# historical grant records "ultimate.<id>" are never written by a purchase.
#
# TEXTS
# name / description / hint are English SOURCE messages translated at the
# display boundary (localization/*.po); they never contain numbers that
# could drift from TUNING except where the text names the duration, a
# per-trigger target count or the Last Harvest dash length (the permanent
# model suite compares those numbers with TUNING).
#
# PLAYTEST REWORK 2026-12-07 (user-authorised; supersedes the older
# Umsetzung-v1 values where they differ, including the former "no new
# invulnerability" rule of Last Harvest):
#   Sun Lance     5.0 s at the UNCHANGED damage rate (8 D per target and
#                 second over all beams): the per-target budget doubles from
#                 20 D to 40 D; the per-beam tick stays 0.8 D / beams
#   Gravity Core  unchanged
#   Crossfire     an advancing LATTICE per accepted regular trigger (see
#                 crossfire_effect.gd), at most 12 targets x 0.3 D = 3.6 D
#                 of extra budget per trigger
#   Dragon Breath 3 primary ignitions per trigger, the immediate spread to 2
#                 kept, PLUS a once-only death burst to 3 (fresh targets
#                 first); secondary burns never spread
#   Titan Scythe  reach AND model scale x2.5 (was x1.8)
#   Last Harvest  3 dashes of 8 m (was 4 m) in 0.25 s each, Ultimate-owned
#                 contact immunity for the WHOLE sequence
#
# PAKET F / ULTIMATE PIXEL 2026-12-08 (user-authorised mechanic revisions;
# they SUPERSEDE the playtest values above where they differ; everything
# else, including Gravity Core, Dragon Breath and Titan Scythe, is unchanged;
# full contract: docs/ULTIMATE_PIXEL.md)
#   Sun Lance     a 5 s steerable BARRAGE of real swept shots, independent of
#                 Split Shot: 12 volleys/s x 5 lances = 60 shots/s in a +-20
#                 degree fan, 90 m/s, 22 m. COORDINATOR PROTOTYPE DEFAULTS, not
#                 user-calibrated. Per shot 40 D / (12 x 5 s) = 2/3 D; the
#                 per-target ledger still caps the activation at 40 D
#   Crossfire     the window makes every pellet of the weapon resolve at once
#                 with no weapon range limit (PROJECTILE attribution kept),
#                 and every accepted regular trigger adds ONE supplemental
#                 hitscan volley of perpendicular crossing layers (at most
#                 12 targets x 0.3 D = 3.6 D, each target once per trigger)
#   Last Harvest  NINE dashes (was 3) of 8 m in 0.125 s each (was 0.25 s;
#                 64 m/s), still 2 D per target and dash: a target cut by all
#                 nine dashes takes up to 18 D (was 6 D)
#
# G REVISION 1 (2026-12-09, user playtest; supersedes Paket F for Crossfire)
#   Crossfire     the supplemental volley is an IMPACT CLUSTER of six finite
#                 crossing lines around the real aimed impact (miss: shown 12 m
#                 ahead, no damage); the same 12 x 0.3 D per-trigger budget
#   Sun Lance, Dragon Breath, Titan Scythe: presentation corrections only;
#                 no number in this table changed for them
# ---------------------------------------------------------------------------

const NONE := &""
const SUN_LANCE := &"sun_lance"
const GRAVITY_CORE := &"gravity_core"
const CROSSFIRE := &"crossfire"
const DRAGON_BREATH := &"dragon_breath"
const TITAN_SCYTHE := &"titan_scythe"
const LAST_HARVEST := &"last_harvest"

const UNLOCK_BOSS := &"boss_victory"
# The second option has no live unlock rule in P1 (see SLOTS AND UNLOCKS).
const UNLOCK_RETAINED := &"retained_grant"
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
		"description": "For 5 seconds your pistol pours out a steerable barrage of sun lances in a wide fan. Split Shot does not change it; walls stop the lances.",
	},
	GRAVITY_CORE: {
		"character": &"gunslinger", "unlock": UNLOCK_RETAINED, "sfx": &"ultimate_gravity_core",
		"name": "Gravity Core",
		"description": "Launch one slow, heavy core that drags nearby undead in and grinds them down for 7 seconds. Bosses do not budge.",
	},
	CROSSFIRE: {
		"character": &"scattergunner", "unlock": UNLOCK_BOSS, "sfx": &"ultimate_crossfire",
		"name": "Crossfire",
		"description": "For 10 seconds your shots strike instantly at any distance. Where an aimed shot hits, crossing shots burst through the crowd around it; a miss fizzles out. Walls stop them.",
	},
	DRAGON_BREATH: {
		"character": &"scattergunner", "unlock": UNLOCK_RETAINED, "sfx": &"ultimate_dragon_breath",
		"name": "Dragon Breath",
		"description": "For 8 seconds your shells burn: each shot sets up to three struck enemies on fire and the flames leap to two neighbours. A burning enemy that dies bursts, igniting up to three more.",
	},
	TITAN_SCYTHE: {
		"character": &"desert_reaper", "unlock": UNLOCK_BOSS, "sfx": &"ultimate_titan_scythe",
		"name": "Titan Scythe",
		"description": "For 18 seconds your scythe grows to giant size: longer reach, a wider arc and heavier swings.",
	},
	LAST_HARVEST: {
		"character": &"desert_reaper", "unlock": UNLOCK_RETAINED, "sfx": &"ultimate_last_harvest",
		"name": "Last Harvest",
		"description": "Nine aimed 8-metre cutting dashes in a row, each carving a spectral lane through the horde. Nothing can hurt you until the last dash ends. Aim between the dashes.",
	},
}

# Prototype numbers (see STATUS OF THE NUMBERS). Units: seconds, world units
# (metres), multiples of D, degrees.
const TUNING := {
	SUN_LANCE: {
		# BARRAGE (Paket F; coordinator prototype defaults, NOT user-calibrated):
		# volleys_per_second x lances_per_volley REAL swept shots per second in
		# a fan of +-fan_half_angle degrees around the live aim, each flying
		# lance_speed m/s for at most `range` metres. Independent of Split Shot.
		# FAN PATTERN (deterministic, no RNG): lance j of volley v leaves at
		#   -fan_half_angle + (j + fan_phases[v % size]) x (2 x half / lances)
		# so consecutive volleys fill the fan instead of redrawing 5 fixed lines.
		# DAMAGE: sun_lance_shot_d() = target_budget_d / (volleys_per_second x
		# duration) = 2/3 D PER SHOT. target_budget_d (40 D) is the preserved
		# PER-TARGET CEILING: the per-target ledger clamps every target there
		# however many lines cross it. It is not a promised result: the fan
		# phase shifts every volley's angles, so a target is not hit by every
		# volley (one hit per volley would be the theoretical 8 D per second).
		# Never multiplied by the lance count or by Split Shot.
		# BOUNDS: at most max_live_shots records (expected ~15 at 90 m/s over
		# 22 m), max_volleys_per_step catch-up volleys per physics step (a
		# longer stall DROPS volleys, counted), max_hits_per_shot pierced
		# targets per shot, max_candidates_per_shot per sweep query.
		# cadence_cue_every: one throttled barrage report per N volleys (6 / s).
		"duration": 5.0, "volleys_per_second": 12.0, "lances_per_volley": 5, "fan_half_angle": 20.0,
		"fan_phases": [0.5, 0.125, 0.75, 0.375, 0.875, 0.25, 0.625, 0.0],
		"lance_speed": 90.0, "range": 22.0, "target_budget_d": 40.0, "lance_radius": 0.3,
		"max_hits_per_shot": 6, "max_candidates_per_shot": 10, "max_live_shots": 48,
		"max_volleys_per_step": 3, "max_ledger": 256, "cadence_cue_every": 2,
	},
	GRAVITY_CORE: {
		"duration": 7.0, "speed": 2.0, "radius": 4.0, "tick": 0.25, "tick_d": 0.5,
		"max_targets": 16, "pull_speed": 3.0, "elite_pull_factor": 0.25, "boss_pull_factor": 0.0,
		"launch_offset": 1.2, "core_height": 1.0,
	},
	CROSSFIRE: {
		"duration": 10.0,
		# G REVISION 1 (user clarification 2026-12-09; supersedes Paket F's
		# screen-wide perpendicular ladder; see crossfire_effect.gd).
		# PRIMARY: every pellet resolves at once with no weapon range (normal
		# PROJECTILE damage and procs, never doubled); if the aimed body (the
		# aim's first obstruction, snapshotted before any pellet damage) took no
		# pellet, the nearest pellet that struck nothing hands it its unused hit
		# (budget-neutral, never an extra shot). Pellet ray
		# length: the farthest live target + reach_margin, at least min_reach,
		# at most the float-safety safe_reach (not a gameplay range).
		# IMPACT CLUSTER (one per accepted regular trigger whose aimed body was
		# really struck): cross_layers finite lines around the REAL impact,
		# line k along the aim turned by line_angles[k] degrees, shifted
		# line_offsets[k] m sideways (<= 1 m), line_half_length m to each side,
		# wall clipped. Damage hit_d x D per OTHER target (the aimed body is
		# excluded), each target ONCE per trigger, nearest the impact first,
		# at most max_hits_per_trigger: 12 x 0.3 D = 3.6 D per trigger.
		# MISS: the same lines are shown miss_distance m ahead (a wall on the
		# aim clips it) and fizzle without damage.
		# BOUNDS: max_scan enemies per pass, max_occlusion_rays line-of-sight
		# rays per cluster. PRESENTATION caps: max_forward_tracers per trigger,
		# max_live_tracers / max_live_sparks in total (oldest decoration dropped).
		"trigger_budget_d": 3.6, "hit_d": 0.3, "max_hits_per_trigger": 12,
		"cross_layers": 6, "line_angles": [0.0, 90.0, 30.0, -30.0, 60.0, -60.0],
		"line_offsets": [0.0, 0.0, 0.5, -0.5, 0.9, -0.9], "line_half_length": 6.0, "miss_distance": 12.0,
		"tracer_radius": 0.35, "max_occlusion_rays": 16,
		"min_reach": 48.0, "reach_margin": 4.0, "safe_reach": 4096.0, "max_scan": 240,
		"shot_height": 0.9, "max_forward_tracers": 12, "max_live_tracers": 72, "max_live_sparks": 28,
	},
	DRAGON_BREATH: {
		"duration": 8.0, "ignites_per_trigger": 3, "burn_seconds": 3.0, "burn_tick": 0.5,
		"burn_tick_d": 0.15, "spread_targets": 2, "spread_radius": 2.5, "inherited_tick_d": 0.075,
		# DEATH BURST (playtest rework): a PRIMARY burning target (or a lethal
		# first ignition) whose death the Arena accepted ignites up to
		# death_spread_targets others within death_spread_radius once, fresh
		# (unburned) targets first, with the inherited strength.
		"death_spread_targets": 3, "death_spread_radius": 3.0, "death_query_results": 12,
		"max_burns": 32, "max_spread_queue": 24, "max_spread_queries_per_step": 4,
		"spread_query_results": 8, "max_trigger_ledger": 8, "max_spread_ledger": 256,
		"max_death_snapshots": 64, "max_bursts": 12,
	},
	TITAN_SCYTHE: {
		"duration": 18.0, "reach_mult": 2.5, "arc_mult": 1.35, "arc_cap": 300.0, "damage_mult": 1.25,
		"weapon_scale": 2.5,
		# Paket F (audio only): the pitch of the swing's ONE report while the
		# modifier is set (a heavier, deeper swing; never a second cue).
		"swing_pitch": 0.72,
	},
	LAST_HARVEST: {
		# Paket F: NINE dashes of 8 m in 0.125 s each (64 m/s; was 3 x 0.25 s),
		# the aim gap unchanged. damage_d stays 2 D per target and dash, so a
		# target cut once by every dash takes up to dashes x damage_d = 18 D.
		"dashes": 9, "gap": 0.25, "dash_distance": 8.0, "dash_seconds": 0.125, "damage_d": 2.0,
		"max_targets_per_dash": 24, "cut_radius": 0.9,
	},
}

# AUDIO (Paket F): NO new cue id. Besides its activation cue
#   Sun Lance     requests the pistol's OWN report (WeaponDefinition.
#                 attack_sound) once per cadence_cue_every volleys at
#                 SUN_BARRAGE_PITCH, through that cue's existing "gun" group
#                 policy: a throttled cadence, never a voice per shot
#   Crossfire     keeps the normal shotgun report as its only per-trigger cue
#   Titan Scythe  lowers the pitch of the swing's ONE report (swing_pitch in
#                 the melee modifier); never a second cue
#   Last Harvest  one cut cue per dash that really started
const SUN_BARRAGE_PITCH := 1.25
const SUN_BARRAGE_FALLBACK_SFX := &"gun_shot"


static func sun_lance_shot_d() -> float:
	# Damage of ONE Sun Lance shot in multiples of D (see TUNING[SUN_LANCE]).
	var values: Dictionary = TUNING[SUN_LANCE]
	return float(values["target_budget_d"]) / (float(values["volleys_per_second"]) * float(values["duration"]))


static func sun_lance_angle(volley: int, lance: int) -> float:
	# The deterministic fan angle (degrees, relative to the aim) of one lance.
	var values: Dictionary = TUNING[SUN_LANCE]
	var half := float(values["fan_half_angle"])
	var lances := maxi(1, int(values["lances_per_volley"]))
	var phases: Array = values["fan_phases"]
	var phase := float(phases[posmod(volley, phases.size())]) if not phases.is_empty() else 0.5
	return -half + (float(clampi(lance, 0, lances - 1)) + phase) * (2.0 * half / float(lances))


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
	# 0 = first (boss victory), 1 = second (retained grant), -1 = unknown.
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
