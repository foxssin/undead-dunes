class_name OasisRewardRules
extends Resource

# ---------------------------------------------------------------------------
# OasisRewardRules: tuning of the OASIS REWARD POOL.
#
# THE POOL (twelve independently selectable instant / blessing options;
# stable option ids)
# A finished drinking channel opens a paused modal with exactly three
# DISTINCT, AVAILABLE options drawn from the pool (see OasisRewardModel):
#   INSTANT (applied at the claim; never touch the blessing slot)
#     drink             infected: heal (real recovery, immunity max(current,
#                       drink_immunity_seconds)); healthy: +1 stored Cure if
#                       the pouch has room (no immunity)
#     supplies          a collectible Mutation Shard bundle at the oasis worth
#                       max(supplies_min_xp, floor(supplies_xp_fraction x the
#                       FULL requirement of the current level)), frozen when
#                       the offer is created
#     fresh_insight     exactly one bonus level (RunState.grant_bonus_level);
#                       shown as "Fresh Inspiration" (shared progression): it is an
#                       ordinary level, never perception. Stable id unchanged
#     resonant_water    the existing Resonance effect (7 m radius for shards,
#                       usable Cures and other glands for
#                       ResonanceGlandModel.BUFF_SECONDS), refreshed
#     cleansing_spring  heal an active infection (normal Cure immunity) AND
#                       one physical Cure on the ground at the oasis
#     offering          one stored Cure -> one bonus level
#     mend_wounds       player health: +mend_hp (25) HEALTH, capped at the maximum.
#                       Offered only while the player is below full health;
#                       never cures the infection, never touches Cures or
#                       immunity. APPENDED to the instant options (the pool is
#                       twelve instant/blessing options plus the
#                       retired id), so a full-health draw equals the pool without it
#     (sharpened_sight  REMOVED (shared progression): Insight is the permanent
#                       shared node now. The id is listed in REMOVED_OPTIONS:
#                       never in the pool, never drawn, a stale / legacy
#                       claim for it is refused; a "sharpened_sight" weight
#                       in data is ignored. Every draw still offers three
#                       distinct valid cards from the remaining pool.)
#   BLESSINGS (the ONE shared blessing slot; ids = `blessings` ids)
#     swift_sands (Flowing Sands), suns_fury, desert_hunter, steady_pulse,
#     oasis_ward, buried_talisman
# Option ids are stable keys (tests, weights, telemetry). The blessing
# options are data: every BlessingDefinition in `blessings` is one option.
#
# WEIGHTS (relative, NOT probabilities)
# `option_weights` maps an option id to its relative weight; a missing id
# uses DEFAULT_WEIGHT (100), the two rare options default to RARE_WEIGHT
# (25). 0 removes an option from the draw. Values are clamped to
# 0..MAX_WEIGHT; non-finite or non-numeric values fall back to the default.
#
# OWNERSHIP
# Read-only shared file (data/run/standard_oasis_reward_rules.tres) assigned
# to the Arena's `oasis_reward_rules` export; OasisRewardModel works on a
# sanitized copy. An empty or broken blessing list falls back to the built-in
# default blessings (default_blessings(), matching data/blessings/).
# ---------------------------------------------------------------------------

const OPTION_DRINK := &"drink"
const OPTION_SUPPLIES := &"supplies"
const OPTION_FRESH_INSIGHT := &"fresh_insight"
const OPTION_RESONANT_WATER := &"resonant_water"
const OPTION_CLEANSING_SPRING := &"cleansing_spring"
const OPTION_OFFERING := &"offering"
# Player health (see THE POOL): the HP heal card.
const OPTION_MEND_WOUNDS := &"mend_wounds"
# Retired option id (shared progression): never part of the pool (see THE POOL).
const OPTION_SHARPENED_SIGHT := &"sharpened_sight"
const REMOVED_OPTIONS: Array[StringName] = [OPTION_SHARPENED_SIGHT]
# Instant options in their stable draw order (Mend Wounds APPENDED last, so the
# order and weights of every other option are stable).
const INSTANT_OPTIONS: Array[StringName] = [OPTION_DRINK, OPTION_SUPPLIES, OPTION_FRESH_INSIGHT,
	OPTION_RESONANT_WATER, OPTION_CLEANSING_SPRING, OPTION_OFFERING, OPTION_MEND_WOUNDS]
const RARE_OPTIONS: Array[StringName] = [OPTION_FRESH_INSIGHT, OPTION_CLEANSING_SPRING]
const DEFAULT_WEIGHT := 100.0
const RARE_WEIGHT := 25.0
const MAX_WEIGHT := 10000.0

# SUPPLIES: fraction of the current level's full XP requirement.
@export_range(0.0, 1.0, 0.01) var supplies_xp_fraction: float = 0.5
@export_range(1, 1000) var supplies_min_xp: int = 1
# DRINK DEEPLY: immunity after healing, as max(existing, this).
@export_range(0.0, 6.0, 0.5) var drink_immunity_seconds: float = 4.0
# MEND WOUNDS (player health): player HP restored by the card (user-approved 25).
@export_range(1.0, 100.0) var mend_hp: float = 25.0
# Relative draw weights per option id (see WEIGHTS).
@export var option_weights: Dictionary = {}
# The blessing options (one per definition).
@export var blessings: Array[BlessingDefinition] = []

const HARD_MAX_BLESSINGS := 16
const HARD_MAX_DRINK_IMMUNITY := 6.0


func sanitized() -> OasisRewardRules:
	var copy := OasisRewardRules.new()
	copy.supplies_xp_fraction = clampf(supplies_xp_fraction, 0.0, 1.0) if is_finite(supplies_xp_fraction) else 0.5
	copy.supplies_min_xp = clampi(supplies_min_xp, 1, 1000)
	copy.drink_immunity_seconds = clampf(drink_immunity_seconds, 0.0, HARD_MAX_DRINK_IMMUNITY) \
		if is_finite(drink_immunity_seconds) else 4.0
	copy.mend_hp = clampf(mend_hp, 1.0, 100.0) if is_finite(mend_hp) else 25.0
	var pool: Array[BlessingDefinition] = []
	var seen := {}
	for definition in blessings:
		if definition == null or pool.size() >= HARD_MAX_BLESSINGS:
			continue
		var clean := definition.sanitized()
		# One option per id: a duplicate id would be two cards of one choice.
		if seen.has(clean.id) or INSTANT_OPTIONS.has(clean.id) or REMOVED_OPTIONS.has(clean.id):
			continue
		seen[clean.id] = true
		pool.append(clean)
	if pool.is_empty():
		pool = default_blessings()
	copy.blessings = pool
	var weights := {}
	for option in copy.option_ids():
		weights[option] = _clean_weight(option_weights.get(option, option_weights.get(String(option), null)), option)
	copy.option_weights = weights
	return copy


func option_ids() -> Array[StringName]:
	# Every option id of this (sanitized) pool, in the stable draw order.
	var ids: Array[StringName] = INSTANT_OPTIONS.duplicate()
	for definition in blessings:
		if definition != null:
			ids.append(definition.id)
	return ids


func blessing_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for definition in blessings:
		if definition != null:
			ids.append(definition.id)
	return ids


func get_blessing(option: StringName) -> BlessingDefinition:
	for definition in blessings:
		if definition != null and definition.id == option:
			return definition
	return null


func weight_of(option: StringName) -> float:
	return float(option_weights.get(option, 0.0))


static func default_weight(option: StringName) -> float:
	return RARE_WEIGHT if RARE_OPTIONS.has(option) else DEFAULT_WEIGHT


static func _clean_weight(raw: Variant, option: StringName) -> float:
	if raw is int or raw is float:
		var value := float(raw)
		if is_finite(value):
			return clampf(value, 0.0, MAX_WEIGHT)
	return default_weight(option)


static func default_blessings() -> Array[BlessingDefinition]:
	# Built-in fallback that matches the shipped data/blessings files.
	# Names are message keys: [display name, upper-case card title].
	var pool: Array[BlessingDefinition] = [
		_make(&"swift_sands", ["oasis.flowing_sands", "oasis.flowing_sands_caps"],
			BlessingDefinition.KIND_MOVE_SPEED, 0.20, 45.0),
		_make(&"suns_fury", ["oasis.suns_fury", "oasis.suns_fury_caps"],
			BlessingDefinition.KIND_ATTACK_RATE, 0.20, 45.0),
		_make(&"desert_hunter", ["oasis.desert_hunter", "oasis.desert_hunter_caps"],
			BlessingDefinition.KIND_WEAPON_DAMAGE, 0.25, 45.0),
		_make(&"steady_pulse", ["oasis.steady_pulse", "oasis.steady_pulse_caps"],
			BlessingDefinition.KIND_INFECTION_SLOW, 0.40, 60.0),
		_make(&"oasis_ward", ["oasis.oasis_ward", "oasis.oasis_ward_caps"],
			BlessingDefinition.KIND_WARD, 0.0, 30.0, 3, 4.0),
		_make(&"buried_talisman", ["oasis.buried_talisman", "oasis.buried_talisman_caps"],
			BlessingDefinition.KIND_SHARD_XP, 0.25, 60.0),
	]
	return pool


static func _make(id: StringName, names: Array, kind: int, bonus: float, seconds: float, charges: int = 0,
		immunity: float = 0.0) -> BlessingDefinition:
	var definition := BlessingDefinition.new()
	definition.id = id
	definition.display_name = String(names[0])
	definition.title_name = String(names[1])
	definition.kind = kind
	definition.bonus = bonus
	definition.duration_seconds = seconds
	definition.charges = charges
	definition.immunity_seconds = immunity
	return definition.sanitized()
