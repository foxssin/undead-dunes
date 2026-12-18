extends RefCounted

# ---------------------------------------------------------------------------
# PassiveContract: the EXACT shipped passive / shared-node contract the
# regression and visual suites assert, in ONE place (docs/PASSIVES.md,
# docs/SHARED_PROGRESSION.md). Pure constants and tiny helpers; preloadable by
# SceneTree scripts (names no autoload, preloads nothing).
#
# Extending: APPEND a new passive / shared node here (never reorder) and keep
# the per-entry assertions of the earlier entries in their own suites. The
# prefix helpers let a suite assert "the earlier entries are unchanged, in
# order" independently of the full current list.
# ---------------------------------------------------------------------------

const WARDEN := &"warden_blades"
const SENTINEL := &"sentinel_revolvers"
const SCRAP := &"scrap_guardians"
const TOTEM := &"thunder_totem"
const PHANTOM := &"phantom_executioner"
const CARRION := &"carrion_swarm"
const GLASS := &"glass_cannon"
const LAST_STAND := &"last_stand"
const MOMENTUM := &"momentum"
const BERSERKER := &"berserker"
const IRON_SKIN := &"iron_skin"
const PREDATOR := &"predator"
const VAMPIRISM := &"vampirism"
const SECOND_WIND := &"second_wind"
const SOUL_COLLECTOR := &"soul_collector"
const GAMBLER := &"gambler"
const PURIFIED_BLOOD := &"purified_blood"
const OVERDRIVE := &"overdrive"
const EXECUTIONER := &"executioner"
const LONE_SURVIVOR := &"lone_survivor"
const HEAVYWEIGHT := &"heavyweight"
# TWO INDEPENDENT EXPECTATIONS (never derive one from the other):
#   CATALOG_*    every shipped catalog entry in catalog (= display) order,
#                automatic passives and cardless traits alike; it grows when
#                a trait ships (loadout views, the "All" filter, ids())
#   AUTOMATIC_*  the shipped AUTOMATIC passives, each with exactly one
#                level-up card (UpgradeCatalog.passive_cards(), same order);
#                a trait never changes it
#   TRAIT_*      the shipped cardless traits, in catalog order
# CHANGED CONTRACT (Carrion Swarm): appended sixth to both lists.
# CHANGED CONTRACT (risk traits): Glass Cannon, Last Stand and Momentum are
# appended to the CATALOG only (9 entries); the six automatic passives and
# their cards are unchanged.
# CHANGED CONTRACT (combat traits): Berserker, Iron Skin and Predator are
# appended to the CATALOG only (12 entries); the six automatic passives and
# their cards are still unchanged.
# CHANGED CONTRACT (recovery traits): Vampirism, Second Wind and Soul
# Collector are appended to the CATALOG only (15 entries, 9 traits); the six
# automatic passives and their cards are still unchanged.
# CHANGED CONTRACT (fortune traits): Gambler, Purified Blood and Overdrive
# are appended to the CATALOG only (18 entries, 12 traits); the six automatic
# passives and their cards are still unchanged.
# CHANGED CONTRACT (survival traits): Executioner, Lone Survivor and
# Heavyweight are appended to the CATALOG only (21 entries, 15 traits); the
# six automatic passives and their cards are still unchanged.
const CATALOG_PASSIVES: Array[StringName] = [WARDEN, SENTINEL, SCRAP, TOTEM, PHANTOM, CARRION, GLASS, LAST_STAND,
	MOMENTUM, BERSERKER, IRON_SKIN, PREDATOR, VAMPIRISM, SECOND_WIND, SOUL_COLLECTOR, GAMBLER, PURIFIED_BLOOD,
	OVERDRIVE, EXECUTIONER, LONE_SURVIVOR, HEAVYWEIGHT]
const CATALOG_COUNT := 21
const AUTOMATIC_PASSIVES: Array[StringName] = [WARDEN, SENTINEL, SCRAP, TOTEM, PHANTOM, CARRION]
const AUTOMATIC_COUNT := 6
const TRAIT_PASSIVES: Array[StringName] = [GLASS, LAST_STAND, MOMENTUM, BERSERKER, IRON_SKIN, PREDATOR, VAMPIRISM,
	SECOND_WIND, SOUL_COLLECTOR, GAMBLER, PURIFIED_BLOOD, OVERDRIVE, EXECUTIONER, LONE_SURVIVOR, HEAVYWEIGHT]
const TRAIT_COUNT := 15
# The risk group (the first three traits), the combat group, the recovery
# group, the fortune group and the survival group (each appended after the
# previous one).
const RISK_TRAITS: Array[StringName] = [GLASS, LAST_STAND, MOMENTUM]
const COMBAT_TRAITS: Array[StringName] = [BERSERKER, IRON_SKIN, PREDATOR]
const RECOVERY_TRAITS: Array[StringName] = [VAMPIRISM, SECOND_WIND, SOUL_COLLECTOR]
const FORTUNE_TRAITS: Array[StringName] = [GAMBLER, PURIFIED_BLOOD, OVERDRIVE]
const SURVIVAL_TRAITS: Array[StringName] = [EXECUTIONER, LONE_SURVIVOR, HEAVYWEIGHT]
# The catalog before the survival traits (still an exact prefix: eighteen
# entries) and the twelve traits before them.
const PASSIVES_BEFORE_SURVIVAL_TRAITS: Array[StringName] = [WARDEN, SENTINEL, SCRAP, TOTEM, PHANTOM, CARRION, GLASS,
	LAST_STAND, MOMENTUM, BERSERKER, IRON_SKIN, PREDATOR, VAMPIRISM, SECOND_WIND, SOUL_COLLECTOR, GAMBLER,
	PURIFIED_BLOOD, OVERDRIVE]
const TRAITS_BEFORE_SURVIVAL_TRAITS: Array[StringName] = [GLASS, LAST_STAND, MOMENTUM, BERSERKER, IRON_SKIN, PREDATOR,
	VAMPIRISM, SECOND_WIND, SOUL_COLLECTOR, GAMBLER, PURIFIED_BLOOD, OVERDRIVE]
# The catalog before the fortune traits (still an exact prefix: fifteen
# entries) and the nine traits before them.
const PASSIVES_BEFORE_FORTUNE_TRAITS: Array[StringName] = [WARDEN, SENTINEL, SCRAP, TOTEM, PHANTOM, CARRION, GLASS,
	LAST_STAND, MOMENTUM, BERSERKER, IRON_SKIN, PREDATOR, VAMPIRISM, SECOND_WIND, SOUL_COLLECTOR]
const TRAITS_BEFORE_FORTUNE_TRAITS: Array[StringName] = [GLASS, LAST_STAND, MOMENTUM, BERSERKER, IRON_SKIN, PREDATOR,
	VAMPIRISM, SECOND_WIND, SOUL_COLLECTOR]
# The catalog before the combat traits (still an exact prefix: nine entries).
const PASSIVES_BEFORE_COMBAT_TRAITS: Array[StringName] = [WARDEN, SENTINEL, SCRAP, TOTEM, PHANTOM, CARRION, GLASS,
	LAST_STAND, MOMENTUM]
# The catalog before the recovery traits (still an exact prefix: twelve
# entries) and the six traits before them.
const PASSIVES_BEFORE_RECOVERY_TRAITS: Array[StringName] = [WARDEN, SENTINEL, SCRAP, TOTEM, PHANTOM, CARRION, GLASS,
	LAST_STAND, MOMENTUM, BERSERKER, IRON_SKIN, PREDATOR]
const TRAITS_BEFORE_RECOVERY_TRAITS: Array[StringName] = [GLASS, LAST_STAND, MOMENTUM, BERSERKER, IRON_SKIN, PREDATOR]
# The catalog before Phantom Executioner (still an exact prefix).
const PASSIVES_BEFORE_PHANTOM: Array[StringName] = [WARDEN, SENTINEL, SCRAP, TOTEM]
# The catalog before Carrion Swarm (still an exact prefix).
const PASSIVES_BEFORE_CARRION: Array[StringName] = [WARDEN, SENTINEL, SCRAP, TOTEM, PHANTOM]
# The catalog before the first trait (still an exact prefix: the six
# automatic passives in their original order).
const PASSIVES_BEFORE_TRAITS: Array[StringName] = [WARDEN, SENTINEL, SCRAP, TOTEM, PHANTOM, CARRION]
# Filter counts of the selection dialog (All / Offensive / Defensive / Utility).
# CHANGED CONTRACT (Carrion Swarm): Offensive appended (5); the others unchanged.
# CHANGED CONTRACT (risk traits): All 9, Offensive 7 (Glass Cannon and Last
# Stand appended), Defensive 1, Utility 1 (Momentum, its first entry).
# CHANGED CONTRACT (combat traits): All 12, Offensive 9 (Berserker and
# Predator appended), Defensive 2 (Iron Skin appended), Utility 1.
# CHANGED CONTRACT (recovery traits): All 15, Offensive 9 (unchanged),
# Defensive 4 (Vampirism and Second Wind appended), Utility 2 (Soul Collector
# appended after Momentum).
# CHANGED CONTRACT (fortune traits): All 18, Offensive 9 (unchanged),
# Defensive 5 (Purified Blood appended), Utility 4 (Gambler and Overdrive
# appended after Soul Collector).
# CHANGED CONTRACT (survival traits): All 21, Offensive 11 (Executioner and
# Lone Survivor appended), Defensive 6 (Heavyweight appended), Utility 4
# (unchanged).
const OFFENSIVE: Array[StringName] = [WARDEN, SENTINEL, TOTEM, PHANTOM, CARRION, GLASS, LAST_STAND, BERSERKER,
	PREDATOR, EXECUTIONER, LONE_SURVIVOR]
const OFFENSIVE_BEFORE_CARRION: Array[StringName] = [WARDEN, SENTINEL, TOTEM, PHANTOM]
const OFFENSIVE_BEFORE_TRAITS: Array[StringName] = [WARDEN, SENTINEL, TOTEM, PHANTOM, CARRION]
const OFFENSIVE_BEFORE_COMBAT_TRAITS: Array[StringName] = [WARDEN, SENTINEL, TOTEM, PHANTOM, CARRION, GLASS, LAST_STAND]
const OFFENSIVE_BEFORE_SURVIVAL_TRAITS: Array[StringName] = [WARDEN, SENTINEL, TOTEM, PHANTOM, CARRION, GLASS,
	LAST_STAND, BERSERKER, PREDATOR]
const DEFENSIVE: Array[StringName] = [SCRAP, IRON_SKIN, VAMPIRISM, SECOND_WIND, PURIFIED_BLOOD, HEAVYWEIGHT]
const DEFENSIVE_BEFORE_COMBAT_TRAITS: Array[StringName] = [SCRAP]
const DEFENSIVE_BEFORE_RECOVERY_TRAITS: Array[StringName] = [SCRAP, IRON_SKIN]
const DEFENSIVE_BEFORE_FORTUNE_TRAITS: Array[StringName] = [SCRAP, IRON_SKIN, VAMPIRISM, SECOND_WIND]
const DEFENSIVE_BEFORE_SURVIVAL_TRAITS: Array[StringName] = [SCRAP, IRON_SKIN, VAMPIRISM, SECOND_WIND, PURIFIED_BLOOD]
const UTILITY: Array[StringName] = [MOMENTUM, SOUL_COLLECTOR, GAMBLER, OVERDRIVE]
const UTILITY_BEFORE_RECOVERY_TRAITS: Array[StringName] = [MOMENTUM]
const UTILITY_BEFORE_FORTUNE_TRAITS: Array[StringName] = [MOMENTUM, SOUL_COLLECTOR]
const FILTER_COUNTS := {&"": 21, &"offensive": 11, &"defensive": 6, &"utility": 4}
# The filter counts before the recovery traits (an earlier contract kept for
# the suites that assert the step: only Defensive and Utility grew).
const FILTER_COUNTS_BEFORE_RECOVERY_TRAITS := {&"": 12, &"offensive": 9, &"defensive": 2, &"utility": 1}
# The filter counts before the fortune traits (the recovery step's result;
# again only Defensive and Utility grew).
const FILTER_COUNTS_BEFORE_FORTUNE_TRAITS := {&"": 15, &"offensive": 9, &"defensive": 4, &"utility": 2}
# The filter counts before the survival traits (the fortune step's result;
# this time Utility stays and Offensive / Defensive grow).
const FILTER_COUNTS_BEFORE_SURVIVAL_TRAITS := {&"": 18, &"offensive": 9, &"defensive": 5, &"utility": 4}
# Passives sold by a character tree node and by a shared node; passives
# granted by an earned achievement. Origins are independent of the KIND: an
# achievement grant is listed here whether it is automatic or a trait.
const CHARACTER_ORIGIN_PASSIVES: Array[StringName] = [WARDEN, SENTINEL, SCRAP, PHANTOM]
const SHARED_ORIGIN_PASSIVES: Array[StringName] = [TOTEM]
# CHANGED CONTRACT (survival traits): sixteen achievement grants (the three
# survival traits appended).
const ACHIEVEMENT_ORIGIN_PASSIVES: Array[StringName] = [CARRION, GLASS, LAST_STAND, MOMENTUM, BERSERKER, IRON_SKIN,
	PREDATOR, VAMPIRISM, SECOND_WIND, SOUL_COLLECTOR, GAMBLER, PURIFIED_BLOOD, OVERDRIVE, EXECUTIONER, LONE_SURVIVOR,
	HEAVYWEIGHT]
const ACHIEVEMENT_ORIGIN_PASSIVES_BEFORE_SURVIVAL_TRAITS: Array[StringName] = [CARRION, GLASS, LAST_STAND, MOMENTUM,
	BERSERKER, IRON_SKIN, PREDATOR, VAMPIRISM, SECOND_WIND, SOUL_COLLECTOR, GAMBLER, PURIFIED_BLOOD, OVERDRIVE]
# The AUTOMATIC achievement grants only (each with its own card): the
# recovery, fortune and survival traits are achievement grants too, but never
# automatic entries.
const ACHIEVEMENT_AUTOMATIC_PASSIVES: Array[StringName] = [CARRION]
# Carrion Swarm's origin: the existing achievement "Grounded".
const CARRION_ACHIEVEMENT := &"carrion_vultures_defeated_25"
# The traits' origins: existing achievements (English display names).
const TRAIT_ACHIEVEMENTS := {GLASS: &"survival_victory", LAST_STAND: &"endless_ten_minutes",
	MOMENTUM: &"first_run_completed", BERSERKER: &"enemies_defeated_1000", IRON_SKIN: &"cistern_trial_cleared",
	PREDATOR: &"abomination_slain", VAMPIRISM: &"thirsting_saint_defeated", SECOND_WIND: &"survival15_victory",
	SOUL_COLLECTOR: &"forgotten_shelter_found", GAMBLER: &"runs_completed_10",
	PURIFIED_BLOOD: &"forgotten_shelter_both_identities", OVERDRIVE: &"survival_two_characters",
	EXECUTIONER: &"burrowing_scorpions_defeated_25", LONE_SURVIVOR: &"hunter_becomes_hunted",
	HEAVYWEIGHT: &"survival_all_characters"}
const TRAIT_ACHIEVEMENT_NAMES := {GLASS: "Dune Survivor", LAST_STAND: "Long Night", MOMENTUM: "First Steps",
	BERSERKER: "Sand Sweeper", IRON_SKIN: "Into the Depths", PREDATOR: "Abomination Slayer",
	VAMPIRISM: "Mirror Breaker", SECOND_WIND: "Grave Survivor", SOUL_COLLECTOR: "Someone Was Here",
	GAMBLER: "Restless Dead", PURIFIED_BLOOD: "Two Ways Home", OVERDRIVE: "Seasoned Survivors",
	EXECUTIONER: "Dug Out", LONE_SURVIVOR: "The Hunter Becomes the Hunted", HEAVYWEIGHT: "Full Roster"}
const TRAIT_CATEGORIES := {GLASS: &"offensive", LAST_STAND: &"offensive", MOMENTUM: &"utility",
	BERSERKER: &"offensive", IRON_SKIN: &"defensive", PREDATOR: &"offensive", VAMPIRISM: &"defensive",
	SECOND_WIND: &"defensive", SOUL_COLLECTOR: &"utility", GAMBLER: &"utility", PURIFIED_BLOOD: &"defensive",
	OVERDRIVE: &"utility", EXECUTIONER: &"offensive", LONE_SURVIVOR: &"offensive", HEAVYWEIGHT: &"defensive"}
const TRAIT_NAMES := {GLASS: "Glass Cannon", LAST_STAND: "Last Stand", MOMENTUM: "Momentum", BERSERKER: "Berserker",
	IRON_SKIN: "Iron Skin", PREDATOR: "Predator", VAMPIRISM: "Vampirism", SECOND_WIND: "Second Wind",
	SOUL_COLLECTOR: "Soul Collector", GAMBLER: "Gambler", PURIFIED_BLOOD: "Purified Blood", OVERDRIVE: "Overdrive",
	EXECUTIONER: "Executioner", LONE_SURVIVOR: "Lone Survivor", HEAVYWEIGHT: "Heavyweight"}
# Exact trait values (independent literals, never read from the catalog).
const GLASS_DAMAGE := 0.30
const GLASS_MAX_HP := -0.25
const LAST_STAND_DAMAGE := 0.40
const LAST_STAND_BELOW := 0.30
const MOMENTUM_WALK := 0.15
const MOMENTUM_SECONDS := 3.0
# Berserker: +3 % basic attack rate per complete 10 % of missing health, at
# most nine steps (+27 %) while alive.
const BERSERKER_PER_STEP := 0.03
const BERSERKER_STEP := 0.10
const BERSERKER_MAX_STEPS := 9
const BERSERKER_MAX_BONUS := 0.27
# Iron Skin: +15 percentage points armour (the 50 % cap holds), -8 % walking.
const IRON_SKIN_ARMOUR := 0.15
const IRON_SKIN_WALK := -0.08
const ARMOUR_CAP := 0.50
# Predator: +25 % direct weapon damage against elites and bosses only.
const PREDATOR_DAMAGE := 0.25
# Vampirism: every 20 player-credited kills restore 3 health (capped).
const VAMPIRISM_KILLS := 20
const VAMPIRISM_HEAL := 3.0
# Second Wind: one rescue per run at exactly 30 % of the maximum health.
const SECOND_WIND_HEALTH := 0.30
const SECOND_WIND_CHARGES := 1
# Soul Collector: +20 % run-level XP only.
const SOUL_COLLECTOR_XP := 0.20
# Gambler: +0.50 relative Luck (added like Fortune), -15 % maximum health.
const GAMBLER_LUCK := 0.50
const GAMBLER_MAX_HP := -0.15
# Purified Blood: the infected countdown runs at 0.70 speed.
const PURIFIED_BLOOD_RATE := 0.70
# Overdrive: x1.25 Ultimate charge gain; 0.3125 s per counted direct kill.
# The 90 s charge and the 30 s kill share are unchanged.
const OVERDRIVE_GAIN := 1.25
const OVERDRIVE_KILL_SECONDS := 0.3125
const ULTIMATE_CHARGE_SECONDS := 90.0
const ULTIMATE_KILL_SECONDS := 0.25
const ULTIMATE_KILL_CAP_SECONDS := 30.0
# Executioner: +35 % direct weapon damage against a target strictly below
# 30 % (whole percent) of its maximum before the hit, bosses included.
const EXECUTIONER_DAMAGE := 0.35
const EXECUTIONER_BELOW_PERCENT := 30
# Lone Survivor: +20 % direct weapon damage while no living enemy is within
# 3 m (inclusive) horizontally on the player's level.
const LONE_SURVIVOR_DAMAGE := 0.20
const LONE_SURVIVOR_RADIUS := 3.0
# Heavyweight: +30 % maximum health, -12 % walking speed.
const HEAVYWEIGHT_MAX_HP := 0.30
const HEAVYWEIGHT_WALK := -0.12
# The shipped live-enemy cap of both areas (DirectorRules.SHIPPED_MAX_LIVE_ENEMIES).
const SHIPPED_LIVE_ENEMY_CAP := 240
# The Luck clamp (SkillTreeBuild / RunState / LuckRoll MAX_LUCK).
const LUCK_CAP := 4.0
const TOTEM_NODE := &"shared.thunder_totem"
const TOTEM_COST := 8

# Character tree passive nodes. The Desert Reaper sells TWO passives (Warden
# Blades, then Phantom Executioner); every other character exactly one.
const WARDEN_NODE := &"desert_reaper.passive.warden_blades"
const PHANTOM_NODE := &"desert_reaper.passive.phantom_executioner"
const PHANTOM_COST := 8
# Cheapest path from an empty Reaper tree: Weapon Damage I (1) + the node (8).
const PHANTOM_PATH_COST := 9
const PHANTOM_REQUIRES := &"desert_reaper.weapon_damage"
const PASSIVE_NODES := {
	&"desert_reaper": [WARDEN_NODE, PHANTOM_NODE],
	&"gunslinger": [&"gunslinger.passive.sentinel_revolvers"],
	&"scattergunner": [&"scattergunner.passive.scrap_guardians"],
}
# all_nodes_for() sizes and full_tree_cost() (core 32 + passives + base 18).
# Unchanged by Carrion Swarm (an achievement origin adds no tree node).
const ALL_NODE_COUNTS := {&"desert_reaper": 10, &"gunslinger": 9, &"scattergunner": 9}
const FULL_TREE_COSTS := {&"desert_reaper": 64, &"gunslinger": 56, &"scattergunner": 56}
# Core + passive part (without the 18 SP of the base-stat nodes).
const CORE_AND_PASSIVE_COSTS := {&"desert_reaper": 46, &"gunslinger": 38, &"scattergunner": 38}

# Shared skill nodes in catalog order and their purchasable total.
const SHARED_NODES: Array[StringName] = [&"shared.cure_capacity", &"shared.starting_cure", &"shared.insight",
	&"shared.rerolls", &"shared.passive_slots", TOTEM_NODE]
const SHARED_NODE_COUNT := 6
const SHARED_PURCHASABLE_COST := 61
# The total before the Thunder Totem node (still the sum of the five run nodes).
const SHARED_RUN_NODES_COST := 53

# Passive slots: unchanged.
const BASE_SLOTS := 1
const MAX_SLOTS := 3


static func has_prefix(list: Array, prefix: Array) -> bool:
	# true when `list` starts with exactly `prefix` (the earlier entries are
	# unchanged and in order).
	if list.size() < prefix.size():
		return false
	for index in range(prefix.size()):
		if list[index] != prefix[index]:
			return false
	return true


static func passive_node_ids(character_id: StringName) -> Array[StringName]:
	# The exact passive node ids of one character tree, in template order.
	var result: Array[StringName] = []
	for value: Variant in PASSIVE_NODES.get(character_id, []):
		result.append(StringName(value))
	return result


static func filter_label(name: String, count: int) -> String:
	# The English filter button text of the selection dialog ("All (4)").
	return "%s (%d)" % [name, count]
