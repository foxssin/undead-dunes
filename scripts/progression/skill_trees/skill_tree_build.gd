extends RefCounted

# ---------------------------------------------------------------------------
# SkillTreeBuild: the IMMUTABLE permanent-stat snapshot of ONE run
# (docs/ARCHITECTURE.md "Skill trees"). The Arena captures it once at run start for the
# character it actually spawned (GameProgress.capture_run_build) and hands
# the plain numbers to the Player / UpgradeState / MutationState. A purchase
# or respec afterwards changes the PROFILE only, never this object or the
# running Player; Restart and a new run capture a fresh snapshot.
#
# Values are TOTAL multipliers (1.0 = neutral):
#   damage_multiplier()        weapon damage (applied once in WeaponStats)
#   walk_multiplier()          walking speed (applied once in the Player's
#                              walk composition; never dashes)
#   shard_radius_multiplier()  Mutation Shard collection radius (applied once
#                              in MutationState.shard_collection_radius, then
#                              the existing 8 m cap)
# Every value is sanitized into [1.0, MAX_*]. The fields are private and only
# readable; there is no setter, and no profile or definition Resource is
# referenced, so the snapshot can never drift with later profile changes.
# A Player or test actor that never receives a build stays neutral.
#
# SHARED EFFECTS (docs/ARCHITECTURE.md "Shared progression"): the same snapshot
# also freezes the GLOBAL shared nodes ONCE, captured from the same profile
# at the same moment (plain ints, sanitized):
#   cure_capacity()     carried-Cure capacity target 1..3 (base 1)
#   starting_cures()    Cures packed at the start of a NEW run 0..1
#   insight_rank()      permanent Insight 0..3 (RunState.insight binds it)
#   rerolls_per_run()   level-up rerolls of this run: 0 (locked) or 3
#   passive_slots()     passive equipment capacity 1..3
# The core stat multipliers are unaffected (a neutral shared block keeps them
# bit-exact) and is_neutral() means the core stats only.
#
# PASSIVE LOADOUT (docs/ARCHITECTURE.md "Passives"): equipped_passives() is the
# character's VALID equipped passives at capture time (owned, catalog ids,
# unique, at most passive_slots(), slot order). The Arena composes the run's
# PassiveController from exactly this list; an equip change, purchase or
# respec afterwards never reaches the running build. A build without the
# argument (tests, neutral) has no passive. Automatic passives and cardless
# traits share the slots (PassiveTraits.freeze_loadout); traits() is the
# immutable PassiveTraitSet of exactly this list, built once here (empty and
# neutral without a trait; every call returns the same object).
#
# CHARACTER BASE STATS (docs/ARCHITECTURE.md "Character base
# stats"): the optional `stat_block` freezes, as PLAIN sanitized floats,
#   the spawned character's base profile (CharacterDefinition.
#   base_stat_profile(): base_max_hp, base_walk_speed, base_armour,
#   base_luck) and the purchased totals (vitality, armour_bonus, fortune).
# Derived run values (each computed from the frozen numbers only):
#   max_hp()      base_max_hp x (1 + vitality)
#   walk_speed()  base_walk_speed (m/s). It REPLACES the Player's neutral
#                 movement_speed once; walk_multiplier() and every other
#                 factor still multiply it exactly once (no double base)
#   armour()      clamp(base_armour + armour_bonus, 0, MAX_ARMOUR = 0.50)
#   luck()        clamp(base_luck + fortune, 0, MAX_LUCK) (RELATIVE bonus);
#                 run_luck() adds the frozen traits' Luck points (Gambler)
# Missing keys use the neutral test-actor values (100 HP, 8 m/s, 0, 0);
# a non-finite or out-of-range value fails neutral / is clamped.
# has_character_profile() is true only when a base profile was supplied (a
# genuine selected-character run); a neutral build leaves the Player's
# movement_speed and the RunState rules maximum untouched.
# ---------------------------------------------------------------------------

const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const PassiveTraits := preload("res://scripts/progression/passives/passive_traits.gd")
const PassiveTraitSet := preload("res://scripts/progression/passives/passive_trait_set.gd")

# Base-stat bounds (see CHARACTER BASE STATS).
const NEUTRAL_MAX_HP := 100.0
const NEUTRAL_WALK_SPEED := 8.0
const MIN_BASE_MAX_HP := 1.0
const MAX_BASE_MAX_HP := 10000.0
const MIN_BASE_WALK_SPEED := 0.5
const MAX_BASE_WALK_SPEED := 20.0
const MAX_ARMOUR := 0.5
const MAX_LUCK := 4.0
const MAX_VITALITY := 1.0

const MAX_DAMAGE_MULTIPLIER := 2.0
const MAX_WALK_MULTIPLIER := 1.5
const MAX_SHARD_RADIUS_MULTIPLIER := 2.0
const BASE_CURE_CAPACITY := 1
const MAX_CURE_CAPACITY := 3
const MAX_STARTING_CURES := 1
const MAX_INSIGHT_RANK := 3
const MAX_REROLLS_PER_RUN := 3
const BASE_PASSIVE_SLOTS := 1
const MAX_PASSIVE_SLOTS := 3

var _character_id: StringName = &""
var _damage := 1.0
var _walk := 1.0
var _shard_radius := 1.0
var _ranks: Dictionary = {}
var _cure_capacity := BASE_CURE_CAPACITY
var _starting_cures := 0
var _insight_rank := 0
var _rerolls_per_run := 0
var _passive_slots := BASE_PASSIVE_SLOTS
var _passives: Array[StringName] = []
# PassiveTraitSet of _passives (immutable; empty and neutral without traits).
var _traits: PassiveTraitSet = null
# Base stats (see CHARACTER BASE STATS): plain frozen numbers only.
var _has_profile := false
var _base_max_hp := NEUTRAL_MAX_HP
var _base_walk_speed := NEUTRAL_WALK_SPEED
var _base_armour := 0.0
var _base_luck := 0.0
var _vitality := 0.0
var _armour_bonus := 0.0
var _fortune := 0.0


func _init(owner_id: StringName = &"", damage_value: float = 1.0, walk_value: float = 1.0,
		radius_value: float = 1.0, rank_table: Dictionary = {}, shared: Dictionary = {},
		passive_list: Array = [], stat_block: Dictionary = {}) -> void:
	_character_id = owner_id
	# Base stats: a base profile counts as supplied only with all four base keys.
	_has_profile = stat_block.has("base_max_hp") and stat_block.has("base_walk_speed") \
		and stat_block.has("base_armour") and stat_block.has("base_luck")
	_base_max_hp = _clean_float(stat_block.get("base_max_hp", NEUTRAL_MAX_HP), MIN_BASE_MAX_HP, MAX_BASE_MAX_HP,
		NEUTRAL_MAX_HP)
	_base_walk_speed = _clean_float(stat_block.get("base_walk_speed", NEUTRAL_WALK_SPEED), MIN_BASE_WALK_SPEED,
		MAX_BASE_WALK_SPEED, NEUTRAL_WALK_SPEED)
	_base_armour = _clean_float(stat_block.get("base_armour", 0.0), 0.0, MAX_ARMOUR, 0.0)
	_base_luck = _clean_float(stat_block.get("base_luck", 0.0), 0.0, MAX_LUCK, 0.0)
	_vitality = _clean_float(stat_block.get("vitality", 0.0), 0.0, MAX_VITALITY, 0.0)
	_armour_bonus = _clean_float(stat_block.get("armour_bonus", 0.0), 0.0, MAX_ARMOUR, 0.0)
	_fortune = _clean_float(stat_block.get("fortune", 0.0), 0.0, MAX_LUCK, 0.0)
	_damage = _clean(damage_value, MAX_DAMAGE_MULTIPLIER)
	_walk = _clean(walk_value, MAX_WALK_MULTIPLIER)
	_shard_radius = _clean(radius_value, MAX_SHARD_RADIUS_MULTIPLIER)
	_ranks = rank_table.duplicate(true)
	_cure_capacity = _clean_int(shared.get(&"cure_capacity", BASE_CURE_CAPACITY), BASE_CURE_CAPACITY,
		MAX_CURE_CAPACITY, BASE_CURE_CAPACITY)
	_starting_cures = _clean_int(shared.get(&"starting_cures", 0), 0, MAX_STARTING_CURES, 0)
	_insight_rank = _clean_int(shared.get(&"insight_rank", 0), 0, MAX_INSIGHT_RANK, 0)
	# Rerolls are all-or-nothing: only an EXACT 3 (int, or finite integral
	# float 3.0) unlocks; anything else -- including higher values -- fails
	# closed to 0. The raw value is checked BEFORE any clamping.
	_rerolls_per_run = _clean_rerolls(shared.get(&"rerolls_per_run", 0))
	_passive_slots = _clean_int(shared.get(&"passive_slots", BASE_PASSIVE_SLOTS), BASE_PASSIVE_SLOTS,
		MAX_PASSIVE_SLOTS, BASE_PASSIVE_SLOTS)
	# Known catalog passives only (automatic and trait alike), each once,
	# never more than the slots: the one shared rule (PassiveTraits).
	_passives = PassiveTraits.freeze_loadout(PassiveCatalog.PASSIVES, passive_list, _passive_slots)
	# The run's trait set, frozen from exactly that list (see PASSIVE LOADOUT).
	_traits = PassiveTraits.build_set(PassiveCatalog.PASSIVES, _passives)


static func neutral(owner_id: StringName = &"") -> RefCounted:
	var script: GDScript = load("res://scripts/progression/skill_trees/skill_tree_build.gd")
	return script.new(owner_id)


static func _clean(value: float, maximum: float) -> float:
	if not is_finite(value):
		return 1.0
	return clampf(value, 1.0, maximum)


static func _clean_int(value: Variant, minimum: int, maximum: int, fallback: int) -> int:
	# Integral values only (an int, or a float without a fraction); anything
	# else is the neutral fallback. Clamped into minimum..maximum.
	if value is int:
		return clampi(int(value), minimum, maximum)
	if value is float and is_finite(float(value)) and float(value) == floorf(float(value)):
		return clampi(int(value), minimum, maximum)
	return fallback


static func _clean_float(value: Variant, minimum: float, maximum: float, fallback: float) -> float:
	# Base stats: a finite int/float clamped into minimum..maximum; any other type,
	# NaN or INF is the neutral fallback (never a crash, never a huge value).
	if not (value is float or value is int):
		return fallback
	var number := float(value)
	if not is_finite(number):
		return fallback
	return clampf(number, minimum, maximum)


static func _clean_rerolls(value: Variant) -> int:
	# Exact-match only, no clamping: int 3 or a finite float exactly 3.0.
	# bool, other types, other numbers (0, 1, 2, 4, 99, -1, 3.5, INF, NAN) -> 0.
	if typeof(value) == TYPE_INT:
		return MAX_REROLLS_PER_RUN if int(value) == MAX_REROLLS_PER_RUN else 0
	if typeof(value) == TYPE_FLOAT:
		var number: float = float(value)
		if is_finite(number) and number == float(MAX_REROLLS_PER_RUN):
			return MAX_REROLLS_PER_RUN
	return 0


func character_id() -> StringName:
	return _character_id


func damage_multiplier() -> float:
	return _damage


func walk_multiplier() -> float:
	return _walk


func shard_radius_multiplier() -> float:
	return _shard_radius


func is_neutral() -> bool:
	return _damage == 1.0 and _walk == 1.0 and _shard_radius == 1.0


func ranks() -> Dictionary:
	# A COPY of the effective stat ranks that produced this snapshot (node id
	# -> rank), for diagnostics and tests only.
	return _ranks.duplicate(true)


func cure_capacity() -> int:
	return _cure_capacity


func starting_cures() -> int:
	return _starting_cures


func insight_rank() -> int:
	return _insight_rank


func rerolls_per_run() -> int:
	return _rerolls_per_run


func rerolls_allowed() -> bool:
	return _rerolls_per_run > 0


func passive_slots() -> int:
	return _passive_slots


func equipped_passives() -> Array[StringName]:
	# A COPY of the frozen, valid passive loadout (slot order).
	return _passives.duplicate()


func traits() -> PassiveTraitSet:
	# The run's immutable PassiveTraitSet (see PASSIVE LOADOUT); the SAME
	# object on every call, so a consumer can never build a second copy.
	return _traits


func has_passive(passive_id: StringName) -> bool:
	return _passives.has(passive_id)


func shared_effects() -> Dictionary:
	# A COPY of the frozen shared block (plain ints).
	return {&"cure_capacity": _cure_capacity, &"starting_cures": _starting_cures, &"insight_rank": _insight_rank,
		&"rerolls_per_run": _rerolls_per_run, &"passive_slots": _passive_slots}


func is_shared_neutral() -> bool:
	return _cure_capacity == BASE_CURE_CAPACITY and _starting_cures == 0 and _insight_rank == 0 \
		and _rerolls_per_run == 0 and _passive_slots == BASE_PASSIVE_SLOTS


# ------------------------------------------------- base character stats --
# See CHARACTER BASE STATS. Read-only; every value is a frozen plain number.

func has_character_profile() -> bool:
	return _has_profile


func base_max_hp() -> float:
	return _base_max_hp


func base_walk_speed() -> float:
	return _base_walk_speed


func base_armour() -> float:
	return _base_armour


func base_luck() -> float:
	return _base_luck


func vitality_bonus() -> float:
	return _vitality


func armour_bonus() -> float:
	return _armour_bonus


func fortune_bonus() -> float:
	return _fortune


func max_hp() -> float:
	# Base HP x (1 + Vitality total), e.g. 120 x 1.15 = 138.
	return _base_max_hp * (1.0 + _vitality)


func run_max_hp() -> float:
	# The run's maximum HP: max_hp() multiplied ONCE by the frozen traits'
	# max_hp factor (Glass Cannon -25 %: 120 -> 90); exactly max_hp() without
	# a trait. The Arena binds THIS value (RunState.bind_character_stats).
	return _traits.apply(PassiveTraitSet.CHANNEL_MAX_HP, max_hp())


func walk_speed() -> float:
	# The character's base walking speed (m/s). Skill-tree Walking Speed,
	# identity, blessings and mutations multiply it ONCE in the Player.
	return _base_walk_speed


func armour() -> float:
	# Total armour fraction, clamped to [0, MAX_ARMOUR].
	return clampf(_base_armour + _armour_bonus, 0.0, MAX_ARMOUR)


func run_armour() -> float:
	# The run's armour: the base + purchased armour plus the frozen traits'
	# armour POINTS (Iron Skin +0.15), clamped ONCE to [0, MAX_ARMOUR] (the
	# same 50 % cap; 0.40 + 0.15 -> 0.50); exactly armour() without a trait.
	# The Arena binds THIS value (RunState.bind_character_stats).
	var points := _traits.sum(PassiveTraitSet.CHANNEL_ARMOUR)
	if points == 0.0:
		return armour()
	return clampf(_base_armour + _armour_bonus + points, 0.0, MAX_ARMOUR)


func run_walk_effective() -> float:
	# The permanent walking speed a run starts with: base x the Walking Speed
	# nodes x the frozen traits' UNCONDITIONAL walking factor (Iron Skin -8 %;
	# Momentum is live and stays out). Exactly base x nodes without a trait.
	return _traits.apply(PassiveTraitSet.CHANNEL_WALK_SPEED, _base_walk_speed * _walk)


func luck() -> float:
	# Total RELATIVE drop-chance bonus, clamped to [0, MAX_LUCK].
	return clampf(_base_luck + _fortune, 0.0, MAX_LUCK)


func run_luck() -> float:
	# The run's Luck: base + Fortune plus the frozen traits' relative Luck
	# POINTS (Gambler +0.50, the same additive convention as Fortune), clamped
	# ONCE to [0, MAX_LUCK]; exactly luck() without such a trait. The Arena
	# binds THIS value (RunState.bind_character_stats).
	var points := _traits.luck_points()
	if points == 0.0:
		return luck()
	return clampf(_base_luck + _fortune + points, 0.0, MAX_LUCK)


func is_base_stat_neutral() -> bool:
	# No purchased Vitality / Armour / Fortune (the base profile may differ).
	return _vitality == 0.0 and _armour_bonus == 0.0 and _fortune == 0.0


func character_stats() -> Dictionary:
	# A COPY of the frozen stat block plus the derived run values.
	# "walk_effective" is the permanent walking speed a run would start with
	# (base x the Walking Speed nodes), the same value as the Player's
	# get_base_walk_speed() after apply_meta_build (menu previews only),
	# with the equipped traits' unconditional walking factor (Iron Skin;
	# run_walk_effective()); "walk_tree" the value before it.
	# "max_hp" is the maximum a run starts with: run_max_hp(), i.e. with the
	# equipped traits (Glass Cannon) of this snapshot; "max_hp_tree" the
	# value before them (equal without a trait). "armour" likewise is
	# run_armour() (Iron Skin, capped), "armour_tree" armour(); "luck" is
	# run_luck() (Gambler's points added once, clamped), "luck_tree" luck().
	return {"has_profile": _has_profile, "base_max_hp": _base_max_hp, "base_walk_speed": _base_walk_speed,
		"base_armour": _base_armour, "base_luck": _base_luck, "vitality": _vitality,
		"armour_bonus": _armour_bonus, "fortune": _fortune, "max_hp": run_max_hp(), "max_hp_tree": max_hp(),
		"walk_speed": walk_speed(), "walk_effective": run_walk_effective(), "walk_tree": _base_walk_speed * _walk,
		"armour": run_armour(), "armour_tree": armour(), "luck": run_luck(), "luck_tree": luck()}


func snapshot() -> Dictionary:
	return {"character_id": _character_id, "damage": _damage, "walk": _walk, "shard_radius": _shard_radius,
		"ranks": _ranks.duplicate(true), "shared": shared_effects(), "passives": _passives.duplicate(),
		"stats": character_stats()}
