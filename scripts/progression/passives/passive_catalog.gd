extends RefCounted

# ---------------------------------------------------------------------------
# PassiveCatalog: THE data table of equipable PASSIVES
# (docs/ARCHITECTURE.md "Passives"). Pure and preloaded (never a global class); names no
# autoload. A passive is OWNED through its ORIGIN (never a second free
# permanent copy, never a stored entitlement): it is owned exactly while its
# origin is satisfied. Once owned it may be EQUIPPED by every character (one
# passive equipment slot per character for free, Shared Passive Slots II/III
# add more). Nothing is equipped automatically after a purchase.
#
# ORIGIN DESCRIPTORS ("origin", plain data; resolved by PassiveOrigins):
#   {"kind": ORIGIN_CHARACTER_NODE, "character": id, "node": full node id}
#       a passive node of that character's tree (SkillTreeCatalog
#       PASSIVE_TEMPLATES), paid with that character's Skill Points; a
#       respec of that tree removes it again.
#   {"kind": ORIGIN_SHARED_NODE, "node": shared node id}
#       rank 1+ of a SharedProgressionCatalog node, paid with the Skill Points
#       of the character being viewed like every shared rank; the shared
#       respec removes it again (character respecs never touch it).
#   {"kind": ORIGIN_ACHIEVEMENT, "achievement": achievement id}
#       an earned local achievement (ProfileData.achievements, existing saves
#       included). Permanent: no respec removes it.
# character_origin() / shared_origin() / achievement_origin() build them.
#
#   id                   origin                                      run card
#   warden_blades        character node                              warden_blades
#                        desert_reaper.passive.warden_blades
#                        (6 Reaper SP, requires Walking Speed 1)
#   sentinel_revolvers   character node                              sentinel_revolvers
#                        gunslinger.passive.sentinel_revolvers
#                        (6 Gunslinger SP, requires
#                        Walking Speed 1; a sibling of Gravity Core)
#   scrap_guardians      character node                              scrap_guardians
#                        scattergunner.passive.scrap_guardians
#                        (6 Scattergunner SP, requires
#                        Walking Speed 1; a sibling of Dragon Breath)
#   thunder_totem        shared node                                 thunder_totem
#                        shared.thunder_totem
#                        (8 SP of the character being viewed, no
#                        prerequisite; the shared respec removes it)
#   phantom_executioner  character node                              phantom_executioner
#                        desert_reaper.passive.phantom_executioner
#                        (8 Reaper SP, requires Weapon Damage 1; the
#                        Reaper's SECOND passive node, a sibling of
#                        the first Ultimate)
#   carrion_swarm        achievement                                 carrion_swarm
#                        carrion_vultures_defeated_25 ("Grounded";
#                        permanent once earned, existing saves
#                        included; no Skill Points, no respec
#                        removes it)
#   glass_cannon         achievement survival_victory                none (trait)
#                        ("Dune Survivor"): +30 % weapon damage,
#                        -25 % maximum health
#   last_stand           achievement endless_ten_minutes             none (trait)
#                        ("Long Night"): +40 % weapon damage while
#                        health is strictly below 30 % of the maximum
#   momentum             achievement first_run_completed             none (trait)
#                        ("First Steps"): up to +15 % walking speed,
#                        linear over 3 s of continuous real walking
#   berserker            achievement enemies_defeated_1000           none (trait)
#                        ("Sand Sweeper"): +3 % basic attack rate per
#                        complete 10 % of missing health (up to +27 %)
#   iron_skin            achievement cistern_trial_cleared           none (trait)
#                        ("Into the Depths"): +15 percentage points
#                        armour (the 50 % cap holds), -8 % walking speed
#   predator             achievement abomination_slain               none (trait)
#                        ("Abomination Slayer"): +25 % direct weapon
#                        damage against elites and bosses only
#   vampirism            achievement thirsting_saint_defeated        none (trait)
#                        ("Mirror Breaker"): every 20 player-credited
#                        kills restore 3 health (capped, never banked)
#   second_wind          achievement survival15_victory              none (trait)
#                        ("Grave Survivor"): once per run, a hit that
#                        would empty the health leaves exactly 30 %
#                        of the maximum instead
#   soul_collector       achievement forgotten_shelter_found         none (trait)
#                        ("Someone Was Here"): +20 % run-level XP only
#   gambler              achievement runs_completed_10               none (trait)
#                        ("Restless Dead"): +0.50 relative Luck (added
#                        like Fortune), -15 % maximum health
#   purified_blood       achievement                                 none (trait)
#                        forgotten_shelter_both_identities ("Two Ways
#                        Home"): the infected countdown runs at 0.70
#                        speed (immunity, penalties, Cures unchanged)
#   overdrive            achievement survival_two_characters         none (trait)
#                        ("Seasoned Survivors"): +25 % Ultimate charge
#                        gain from eligible active time and direct
#                        kills (90 s charge, 30 s kill cap unchanged)
#   executioner          achievement                                 none (trait)
#                        burrowing_scorpions_defeated_25 ("Dug Out"):
#                        +35 % direct weapon damage against a target
#                        (bosses included) strictly below 30 % of its
#                        maximum health before the hit; never a kill
#   lone_survivor        achievement hunter_becomes_hunted           none (trait)
#                        ("The Hunter Becomes the Hunted"): +20 % direct
#                        weapon damage while no living enemy on the
#                        player's level is within 3 m (inclusive)
#   heavyweight          achievement survival_all_characters         none (trait)
#                        ("Full Roster"): +30 % maximum health, -12 %
#                        walking speed
#   Every trait is permanent and retroactive like every achievement origin
#   (an achievement earned before it existed owns it at once).
#
# Catalog order is the stable display order (loadout panel, passive
# selection dialog); entries are only ever APPENDED.
#
# CATEGORY (presentation only, never read by gameplay): the filter group of
# the passive selection dialog. Every passive names exactly one of
# CATEGORIES; a category may be empty (none is today; Momentum was the first
# Utility entry, Soul Collector the second, Gambler and Overdrive the third
# and fourth) and the dialog says so instead of hiding the filter.
#
# KIND (data-driven, never a separate list): every entry is exactly one of
#   KIND_AUTOMATIC  the entry names an "upgrade_id": an automatic passive with
#                   its own level-up card and run ranks (the first six
#                   entries)
#   KIND_TRAIT      the entry has NO "upgrade_id" key: a pure trait. It has no
#                   card, no run ranks and no offers, never takes one of the
#                   five build skill slots and works at full strength from the
#                   start of a run. Its optional "modifiers" dictionary holds
#                   unconditional bonuses per channel, its optional
#                   "condition" dictionary ONE conditional bonus
#                   (PassiveTraitSet CONDITIONS: low_health, momentum,
#                   missing_health, isolation, wounded_target) and its
#                   optional "effect" dictionary ONE
#                   run event rule (PassiveTraitSet EFFECTS: kill_heal,
#                   lethal_rescue).
#   An "upgrade_id" key with an empty or non-id value is MALFORMED (kind &"");
#   PassiveTraits.validate() reports it. Both kinds share the same origins,
#   ownership, slots, loadout rules and display order.
# The *_of(table, ...) helpers run the same rules on any table of entries so
# tests can exercise them on synthetic fixtures; the live helpers pass
# PASSIVES.
#
# A passive needs NO new gameplay input: it works on its own while equipped.
# Ids are stable profile keys (ProfilePassiveLoadouts) and upgrade card ids
# (UpgradeDefinition.passive_id): never rename or reuse them. Texts are
# English SOURCE messages translated at display (localization/*.po).
# ---------------------------------------------------------------------------

const WARDEN_BLADES := &"warden_blades"
const SENTINEL_REVOLVERS := &"sentinel_revolvers"
const SCRAP_GUARDIANS := &"scrap_guardians"
const THUNDER_TOTEM := &"thunder_totem"
const PHANTOM_EXECUTIONER := &"phantom_executioner"
const CARRION_SWARM := &"carrion_swarm"
const GLASS_CANNON := &"glass_cannon"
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
const NONE := &""

# Origin kinds (see ORIGIN DESCRIPTORS). Stable data values: never rename.
const ORIGIN_CHARACTER_NODE := &"character_node"
const ORIGIN_SHARED_NODE := &"shared_node"
const ORIGIN_ACHIEVEMENT := &"achievement"
const ORIGIN_KINDS: Array[StringName] = [ORIGIN_CHARACTER_NODE, ORIGIN_SHARED_NODE, ORIGIN_ACHIEVEMENT]

# Entry kinds (see KIND). Stable data values: never rename.
const KIND_AUTOMATIC := &"automatic"
const KIND_TRAIT := &"trait"
const KINDS: Array[StringName] = [KIND_AUTOMATIC, KIND_TRAIT]

const CATEGORY_OFFENSIVE := &"offensive"
const CATEGORY_DEFENSIVE := &"defensive"
const CATEGORY_UTILITY := &"utility"
# Filter order of the selection dialog (after "All").
const CATEGORIES: Array[StringName] = [CATEGORY_OFFENSIVE, CATEGORY_DEFENSIVE, CATEGORY_UTILITY]
const CATEGORY_NAMES := {
	CATEGORY_OFFENSIVE: "Offensive",
	CATEGORY_DEFENSIVE: "Defensive",
	CATEGORY_UTILITY: "Utility",
}

const PASSIVES := [
	{"id": WARDEN_BLADES,
		"origin": {"kind": ORIGIN_CHARACTER_NODE, "character": &"desert_reaper", "node": &"desert_reaper.passive.warden_blades"},
		"upgrade_id": &"warden_blades", "name": "Warden Blades",
		"description": "Two spectral blades circle you on a wide outer ring and cut enemies they touch. Works for every character once equipped; level-ups can improve it.",
		"icon": &"warden_blades", "category": CATEGORY_OFFENSIVE},
	{"id": SENTINEL_REVOLVERS,
		"origin": {"kind": ORIGIN_CHARACTER_NODE, "character": &"gunslinger", "node": &"gunslinger.passive.sentinel_revolvers"},
		"upgrade_id": &"sentinel_revolvers", "name": "Sentinel Revolvers",
		"description": "Two spectral revolvers float at your shoulders, aim on their own and take turns shooting the nearest visible enemy. Works for every character once equipped; level-ups can improve it.",
		"icon": &"sentinel_revolvers", "category": CATEGORY_OFFENSIVE},
	# Appended (catalog order = display order).
	{"id": SCRAP_GUARDIANS,
		"origin": {"kind": ORIGIN_CHARACTER_NODE, "character": &"scattergunner", "node": &"scattergunner.passive.scrap_guardians"},
		"upgrade_id": &"scrap_guardians", "name": "Scrap Guardians",
		"description": "Two scrap shields circle close around you and block an enemy projectile when charged; they recharge over time and deal no damage. Works for every character once equipped; level-ups can improve it.",
		"icon": &"scrap_guardians", "category": CATEGORY_DEFENSIVE},
	# Appended: the first passive sold by a SHARED skill node.
	{"id": THUNDER_TOTEM,
		"origin": {"kind": ORIGIN_SHARED_NODE, "node": &"shared.thunder_totem"},
		"upgrade_id": &"thunder_totem", "name": "Thunder Totem",
		"description": "Every few seconds a thunder totem rises on open ground near you and strikes nearby visible enemies with chain lightning for a short time. Works for every character once equipped; level-ups can improve it.",
		"icon": &"thunder_totem", "category": CATEGORY_OFFENSIVE},
	# Appended: the Desert Reaper's second tree passive.
	{"id": PHANTOM_EXECUTIONER,
		"origin": {"kind": ORIGIN_CHARACTER_NODE, "character": &"desert_reaper", "node": &"desert_reaper.passive.phantom_executioner"},
		"upgrade_id": &"phantom_executioner", "name": "Phantom Executioner",
		"description": "Every few seconds a hooded phantom appears behind the most wounded visible enemy near you and cuts it with a luminous scythe. Works for every character once equipped; level-ups can improve it.",
		"icon": &"phantom_executioner", "category": CATEGORY_OFFENSIVE},
	# Appended: the first passive granted by an ACHIEVEMENT origin.
	{"id": CARRION_SWARM,
		"origin": {"kind": ORIGIN_ACHIEVEMENT, "achievement": &"carrion_vultures_defeated_25"},
		"upgrade_id": &"carrion_swarm", "name": "Carrion Swarm",
		"description": "Every few seconds a flock of undead vultures dives through a nearby visible group of enemies and rakes them. Works for every character once equipped; level-ups can improve it.",
		"icon": &"carrion_swarm", "category": CATEGORY_OFFENSIVE},
	# Appended: the first shipped cardless TRAITS (no "upgrade_id"), each
	# granted by an existing achievement. Channel and condition keys are the
	# PassiveTraitSet data values (literals here: that script preloads this one).
	{"id": GLASS_CANNON,
		"origin": {"kind": ORIGIN_ACHIEVEMENT, "achievement": &"survival_victory"},
		"name": "Glass Cannon",
		"description": "A risky trait: the direct hits of your normal weapon strike much harder, but your maximum health is lower for the whole run. Works for every character once equipped.",
		"icon": &"glass_cannon", "category": CATEGORY_OFFENSIVE,
		"modifiers": {&"weapon_damage": 0.30, &"max_hp": -0.25}},
	{"id": LAST_STAND,
		"origin": {"kind": ORIGIN_ACHIEVEMENT, "achievement": &"endless_ten_minutes"},
		"name": "Last Stand",
		"description": "A risky trait: while your health is low, the direct hits of your normal weapon strike much harder. Healing above the threshold ends the bonus at once. Works for every character once equipped.",
		"icon": &"last_stand", "category": CATEGORY_OFFENSIVE,
		"condition": {"kind": &"low_health", "channel": &"weapon_damage", "value": 0.40, "below_health": 0.30}},
	{"id": MOMENTUM,
		"origin": {"kind": ORIGIN_ACHIEVEMENT, "achievement": &"first_run_completed"},
		"name": "Momentum",
		"description": "Keep walking to build up speed. Stopping or walking into a wall resets it; dashes, knockback and teleports never build it. Works for every character once equipped.",
		"icon": &"momentum", "category": CATEGORY_UTILITY,
		"condition": {"kind": &"momentum", "channel": &"walk_speed", "value": 0.15, "ramp_seconds": 3.0}},
	# Appended: three combat traits, each granted by an existing achievement.
	{"id": BERSERKER,
		"origin": {"kind": ORIGIN_ACHIEVEMENT, "achievement": &"enemies_defeated_1000"},
		"name": "Berserker",
		"description": "The more health you are missing, the faster your normal weapon attacks. Healing slows it down again at once. Works for every character once equipped.",
		"icon": &"berserker", "category": CATEGORY_OFFENSIVE,
		"condition": {"kind": &"missing_health", "channel": &"attack_rate", "value": 0.03, "step": 0.10}},
	{"id": IRON_SKIN,
		"origin": {"kind": ORIGIN_ACHIEVEMENT, "achievement": &"cistern_trial_cleared"},
		"name": "Iron Skin",
		"description": "Hardened skin turns enemy hits aside for the whole run, but its weight slows your walking a little. The usual armour limit still applies. Works for every character once equipped.",
		"icon": &"iron_skin", "category": CATEGORY_DEFENSIVE,
		"modifiers": {&"armour": 0.15, &"walk_speed": -0.08}},
	{"id": PREDATOR,
		"origin": {"kind": ORIGIN_ACHIEVEMENT, "achievement": &"abomination_slain"},
		"name": "Predator",
		"description": "The direct hits of your normal weapon strike harder against elites and bosses. Ordinary enemies take normal damage. Works for every character once equipped.",
		"icon": &"predator", "category": CATEGORY_OFFENSIVE,
		"modifiers": {&"elite_weapon_damage": 0.25}},
	# Appended: three recovery traits, each granted by an existing achievement.
	# Effect keys are the PassiveTraitSet EFFECTS data values.
	{"id": VAMPIRISM,
		"origin": {"kind": ORIGIN_ACHIEVEMENT, "achievement": &"thirsting_saint_defeated"},
		"name": "Vampirism",
		"description": "Every few kills by you or your own passives restore a little health. Assists and kills by the environment never count, and nothing is stored while your health is full. Works for every character once equipped.",
		"icon": &"vampirism", "category": CATEGORY_DEFENSIVE,
		"effect": {"kind": &"kill_heal", "kills": 20, "heal": 3.0}},
	{"id": SECOND_WIND,
		"origin": {"kind": ORIGIN_ACHIEVEMENT, "achievement": &"survival15_victory"},
		"name": "Second Wind",
		"description": "Once per run, a hit that would take your last health leaves you standing instead. It never cures or stops an infection, and travel never restores it. Works for every character once equipped.",
		"icon": &"second_wind", "category": CATEGORY_DEFENSIVE,
		"effect": {"kind": &"lethal_rescue", "health": 0.30, "charges": 1}},
	{"id": SOUL_COLLECTOR,
		"origin": {"kind": ORIGIN_ACHIEVEMENT, "achievement": &"forgotten_shelter_found"},
		"name": "Soul Collector",
		"description": "You gain more experience for your run level, so level-ups come sooner. It never adds Skill Points, Coins or mutation effects. Works for every character once equipped.",
		"icon": &"soul_collector", "category": CATEGORY_UTILITY,
		"modifiers": {&"run_xp": 0.20}},
	# Appended: three fortune traits, each granted by an existing achievement.
	# luck is an additive POINT channel (the same relative-Luck convention as
	# the Fortune nodes); infection_rate and ultimate_charge are relative
	# rates (PassiveTraitSet NUMERIC CHANNELS).
	{"id": GAMBLER,
		"origin": {"kind": ORIGIN_ACHIEVEMENT, "achievement": &"runs_completed_10"},
		"name": "Gambler",
		"description": "A risky trait: Coins and Medkits drop more often for the whole run, but your maximum health is lower. Rewards, values and guaranteed drops are unchanged. Works for every character once equipped.",
		"icon": &"gambler", "category": CATEGORY_UTILITY,
		"modifiers": {&"max_hp": -0.15, &"luck": 0.50}},
	{"id": PURIFIED_BLOOD,
		"origin": {"kind": ORIGIN_ACHIEVEMENT, "achievement": &"forgotten_shelter_both_identities"},
		"name": "Purified Blood",
		"description": "Your blood resists the infection: an infection counts down more slowly. Extra infecting hits, immunity and Cures work as before. Works for every character once equipped.",
		"icon": &"purified_blood", "category": CATEGORY_DEFENSIVE,
		"modifiers": {&"infection_rate": -0.30}},
	{"id": OVERDRIVE,
		"origin": {"kind": ORIGIN_ACHIEVEMENT, "achievement": &"survival_two_characters"},
		"name": "Overdrive",
		"description": "Your Ultimate charges faster from active combat and from the direct kills of your normal weapon. A full charge and the limit on charge from kills stay the same. Works for every character once equipped.",
		"icon": &"overdrive", "category": CATEGORY_UTILITY,
		"modifiers": {&"ultimate_charge": 0.25}},
	# Appended: three survival traits, each granted by an existing achievement.
	# isolation (player-side, at the trigger) and wounded_target (target-side,
	# at contact) are PassiveTraitSet CONDITIONS on weapon_damage only.
	{"id": EXECUTIONER,
		"origin": {"kind": ORIGIN_ACHIEVEMENT, "achievement": &"burrowing_scorpions_defeated_25"},
		"name": "Executioner",
		"description": "The direct hits of your normal weapon strike harder against badly wounded enemies, bosses included. It only adds damage and never kills outright. Works for every character once equipped.",
		"icon": &"executioner", "category": CATEGORY_OFFENSIVE,
		"condition": {"kind": &"wounded_target", "channel": &"weapon_damage", "value": 0.35, "below_percent": 30}},
	{"id": LONE_SURVIVOR,
		"origin": {"kind": ORIGIN_ACHIEVEMENT, "achievement": &"hunter_becomes_hunted"},
		"name": "Lone Survivor",
		"description": "The direct hits of your normal weapon strike harder while no living enemy is close to you. An enemy stepping near ends the bonus for your next attack. Works for every character once equipped.",
		"icon": &"lone_survivor", "category": CATEGORY_OFFENSIVE,
		"condition": {"kind": &"isolation", "channel": &"weapon_damage", "value": 0.20, "radius": 3.0}},
	{"id": HEAVYWEIGHT,
		"origin": {"kind": ORIGIN_ACHIEVEMENT, "achievement": &"survival_all_characters"},
		"name": "Heavyweight",
		"description": "A heavier frame gives you much more maximum health for the whole run, but you walk more slowly. Dashes are unchanged. Works for every character once equipped.",
		"icon": &"heavyweight", "category": CATEGORY_DEFENSIVE,
		"modifiers": {&"max_hp": 0.30, &"walk_speed": -0.12}},
]


static func ids() -> Array[StringName]:
	return ids_of(PASSIVES)


static func has(passive_id: StringName) -> bool:
	return not entry(passive_id).is_empty()


static func entry(passive_id: StringName) -> Dictionary:
	# A fresh copy of one passive's data ({} when unknown).
	return entry_of(PASSIVES, passive_id)


static func kind(passive_id: StringName) -> StringName:
	# KIND_AUTOMATIC / KIND_TRAIT; &"" for an unknown or malformed passive.
	return kind_of_entry(entry(passive_id))


static func is_trait(passive_id: StringName) -> bool:
	return kind(passive_id) == KIND_TRAIT


static func is_automatic(passive_id: StringName) -> bool:
	return kind(passive_id) == KIND_AUTOMATIC


static func automatic_ids() -> Array[StringName]:
	# Catalog-ordered passives with their own level-up card.
	return ids_of(PASSIVES, KIND_AUTOMATIC)


static func trait_ids() -> Array[StringName]:
	# Catalog-ordered cardless traits.
	return ids_of(PASSIVES, KIND_TRAIT)


# -- table helpers (the same rules on any table; see KIND) -------------------

static func ids_of(table: Array, kind_filter: StringName = NONE) -> Array[StringName]:
	# Catalog-ordered ids of `table`; a kind filter keeps only that kind.
	var result: Array[StringName] = []
	for value: Variant in table:
		if not value is Dictionary:
			continue
		var template: Dictionary = value
		var passive_id := _id(template.get("id", NONE))
		if passive_id == NONE:
			continue
		if kind_filter == NONE or kind_of_entry(template) == kind_filter:
			result.append(passive_id)
	return result


static func entry_of(table: Array, passive_id: StringName) -> Dictionary:
	# A fresh copy of one entry of `table` ({} when unknown or NONE).
	if passive_id == NONE:
		return {}
	for value: Variant in table:
		if value is Dictionary and _id((value as Dictionary).get("id", NONE)) == passive_id:
			return (value as Dictionary).duplicate(true)
	return {}


static func kind_of_entry(template: Dictionary) -> StringName:
	# See KIND: no "upgrade_id" key = trait, a non-empty id = automatic,
	# anything else (empty entry, empty or non-id upgrade_id) = &"".
	if template.is_empty() or _id(template.get("id", NONE)) == NONE:
		return NONE
	if not template.has("upgrade_id"):
		return KIND_TRAIT
	return KIND_AUTOMATIC if _id(template["upgrade_id"]) != NONE else NONE


static func in_category_of(table: Array, category_id: StringName) -> Array[StringName]:
	# Catalog-ordered ids of `table` in one category; &"" = every entry.
	var result: Array[StringName] = []
	for value: Variant in table:
		if not value is Dictionary:
			continue
		var template: Dictionary = value
		var passive_id := _id(template.get("id", NONE))
		if passive_id == NONE:
			continue
		if category_id == NONE or _id(template.get("category", NONE)) == category_id:
			result.append(passive_id)
	return result


static func origin(passive_id: StringName) -> Dictionary:
	# A fresh copy of the passive's origin descriptor ({} when unknown).
	var data: Variant = entry(passive_id).get("origin", {})
	return (data as Dictionary).duplicate(true) if data is Dictionary else {}


static func origin_kind(passive_id: StringName) -> StringName:
	return _id(origin(passive_id).get("kind", NONE))


static func origin_node(passive_id: StringName) -> StringName:
	# The skill node that sells (and owns) this passive: a character tree node
	# or a shared node; &"" for an achievement origin or an unknown passive.
	var data := origin(passive_id)
	if _id(data.get("kind", NONE)) == ORIGIN_ACHIEVEMENT:
		return &""
	return _id(data.get("node", &""))


static func origin_character(passive_id: StringName) -> StringName:
	# The character whose tree sells it; &"" for every other origin kind.
	var data := origin(passive_id)
	if _id(data.get("kind", NONE)) != ORIGIN_CHARACTER_NODE:
		return &""
	return _id(data.get("character", &""))


static func origin_achievement(passive_id: StringName) -> StringName:
	# The achievement that grants it; &"" for every other origin kind.
	var data := origin(passive_id)
	if _id(data.get("kind", NONE)) != ORIGIN_ACHIEVEMENT:
		return &""
	return _id(data.get("achievement", &""))


static func character_origin(character_id: StringName, node_id: StringName) -> Dictionary:
	return {"kind": ORIGIN_CHARACTER_NODE, "character": character_id, "node": node_id}


static func shared_origin(node_id: StringName) -> Dictionary:
	return {"kind": ORIGIN_SHARED_NODE, "node": node_id}


static func achievement_origin(achievement_id: StringName) -> Dictionary:
	return {"kind": ORIGIN_ACHIEVEMENT, "achievement": achievement_id}


static func _id(value: Variant) -> StringName:
	# A string-typed descriptor field, else &"" (malformed data never throws).
	return StringName(value) if value is String or value is StringName else &""


static func passive_of_node(node_id: StringName) -> StringName:
	# The passive a skill node sells; NONE for an unknown node and for the
	# empty id (achievement origins report &"" as their node and must never
	# match it).
	if node_id == &"":
		return NONE
	for passive_id in ids():
		if origin_node(passive_id) == node_id:
			return passive_id
	return NONE


static func display_name(passive_id: StringName) -> String:
	return String(entry(passive_id).get("name", ""))


static func description(passive_id: StringName) -> String:
	return String(entry(passive_id).get("description", ""))


static func upgrade_id(passive_id: StringName) -> StringName:
	# The level-up card id; &"" for a trait (no card) or an unknown passive.
	return _id(entry(passive_id).get("upgrade_id", &""))


static func icon_id(passive_id: StringName) -> StringName:
	# The SkillIconArt pixel icon id (generated locally, no asset file).
	return StringName(entry(passive_id).get("icon", &""))


static func category(passive_id: StringName) -> StringName:
	# The filter category (see CATEGORY); &"" for an unknown passive.
	return StringName(entry(passive_id).get("category", &""))


static func category_name(category_id: StringName) -> String:
	# English source message of a category (translated at display).
	return String(CATEGORY_NAMES.get(category_id, ""))


static func in_category(category_id: StringName) -> Array[StringName]:
	# Catalog-ordered passives of one category; &"" = every passive.
	return in_category_of(PASSIVES, category_id)


static func source_messages() -> PackedStringArray:
	var messages := PackedStringArray()
	for template: Dictionary in PASSIVES:
		messages.append(String(template["name"]))
		messages.append(String(template["description"]))
	for category_id in CATEGORIES:
		messages.append(category_name(category_id))
	return messages
