extends RefCounted

# ---------------------------------------------------------------------------
# PassiveTraitSet: the IMMUTABLE trait set of ONE run (docs/ARCHITECTURE.md
# "Passives", Traits). Built once from the run's FROZEN, owned, equipped
# passive ids (SkillTreeBuild.equipped_passives()) and a catalog table. It
# keeps only TRAIT entries (PassiveCatalog KIND: no "upgrade_id"), each once,
# in loadout order; automatic passives, unknown and malformed ids are
# ignored. Pure and preloaded (never a global class); names no autoload.
#
# NUMERIC CHANNELS (relative bonuses as plain floats; 0.10 = +10 %)
#   max_hp               the run's maximum HP
#   walk_speed           walking speed (never dashes)
#   weapon_damage        direct weapon damage against every target
#   attack_rate          the basic attack rate: the weapon interval is
#                        divided by the factor (Player.get_attack_interval,
#                        under the weapon's interval floor)
#   elite_weapon_damage  direct weapon damage against elites and bosses ONLY:
#                        added into weapon_damage before its one clamp, for a
#                        hit whose actual target is an elite or a boss
#                        (PassiveTraitRuntime.elite_weapon_damage_factor)
#   run_xp               the XP of the run's character LEVEL only (Soul
#                        Collector): bound once into RunState
#                        (bind_recovery_traits) and applied inside
#                        RunState.add_xp with an exact integer remainder;
#                        never Skill Points, Coins, shard bonus percent or
#                        mutation effects. Only a POSITIVE sum is used
#                        (run_xp_bonus(), at most MAX_FACTOR - 1);
#                        validate() reports a negative one.
#   infection_rate       the speed of the INFECTED COUNTDOWN only (Purified
#                        Blood -0.30 = x0.70): bound once into RunState
#                        (bind_infection_countdown_rate) and applied in
#                        RunState.advance to the countdown seconds of a step
#                        AFTER the blessing split; never immunity, extra-hit
#                        penalties, Cures, the run clock or any other timer.
#                        Only a NEGATIVE sum is used
#                        (infection_countdown_rate(), at least MIN_FACTOR);
#                        validate() reports a positive one.
#   ultimate_charge      the Ultimate charge GAIN (Overdrive +0.25 = x1.25):
#                        bound once into UltimateCharge (bind_gain) and
#                        applied to each eligible active-time step and each
#                        counted direct kill (0.25 s -> 0.3125 s); the 90 s
#                        charge, the 30 s kill cap and every busy /
#                        eligibility rule are unchanged. Only a POSITIVE sum
#                        is used (ultimate_charge_factor(), at most
#                        MAX_FACTOR); validate() reports a negative one.
# POINT CHANNELS (POINT_CHANNELS; ADDITIVE fractions, 0.15 = +15 percentage
#   points): armour is ADDED to the run's frozen armour fraction before its
#   existing cap (SkillTreeBuild.run_armour(), RunState.MAX_ARMOUR 0.50).
#   luck is ADDED to the run's RELATIVE Luck bonus exactly like the Fortune
#   nodes (Gambler +0.50: base 0.10 + Fortune 0.30 + 0.50 = 0.90) before the
#   existing MAX_LUCK clamp (SkillTreeBuild.run_luck(); only a positive sum,
#   luck_points()). A point channel is never a factor: factor() is 1.0,
#   apply() adds the sum.
# COMPOSITION: within one channel the values of every trait are ADDED (two
#   +10 % traits = +20 %, never 1.1 x 1.1), in loadout order. The channel
#   factor is 1 + sum, clamped into [MIN_FACTOR, MAX_FACTOR], and multiplies
#   the normal stat exactly ONCE (apply()). The set holds no counters, so
#   asking again never compounds and nothing is ever divided back out.
# SANITIZING: a modifier value that is not a finite int/float is dropped, a
#   finite one is clamped into [MIN_MODIFIER, MAX_MODIFIER]; unknown channel
#   keys are dropped. PassiveTraits.validate() reports such data as a
#   catalog problem; the set itself never throws on it.
# NEUTRAL: an empty set has every factor exactly 1.0, every point sum 0.0
#   and apply() returns the value unchanged (bit-exact), so a run without a
#   trait is unaffected.
#   is_neutral() / factor() / apply() / snapshot() describe the UNCONDITIONAL
#   part only; conditions are reported separately (conditions()).
#
# CONDITIONS (one optional "condition" dictionary per trait; sanitized, a
#   malformed one is dropped and PassiveTraits.validate() reports it):
#   {"kind": low_health, "channel", "value", "below_health": f}
#       adds `value` to the channel while hp < f x max_hp (STRICTLY below;
#       f in (0, 1)); evaluated from the caller's current numbers, so healing
#       above the threshold removes it on the very next query
#   {"kind": momentum, "channel", "value", "ramp_seconds": s}
#       adds value x clamp(moving_seconds / s, 0, 1): linear from 0 to the
#       full value over s seconds of continuous movement (the caller owns and
#       resets the clock: PassiveTraitRuntime)
#   {"kind": missing_health, "channel", "value", "step": f}
#       adds value x n, n = the number of COMPLETE steps of f x max_hp that
#       are missing (missing_steps(): floor((max - hp) / max / f), f in
#       (0, 1)), at most the last step below death (max_missing_steps():
#       9 for f = 0.10). Evaluated from the caller's current numbers like
#       low_health, so healing lowers it on the very next query. A missing
#       share within STEP_EPSILON of a whole step counts as complete, so a
#       fractional maximum never loses a step to float noise.
#   {"kind": isolation, "channel": weapon_damage, "value", "radius": r}
#       PLAYER-SIDE (Lone Survivor): adds `value` while no living enemy on the
#       player's level stands within r metres (horizontal, INCLUSIVE: an enemy
#       at exactly r cancels it). The caller passes the horizontal distance of
#       the nearest such enemy (`isolation_distance`; INF = none at all, the
#       default 0.0 = unknown, never active); the Player scans the CURRENT
#       enemies once per trigger (PassiveTraitRuntime.nearest_enemy_distance)
#       and the result is frozen into that trigger's payload like low_health.
#       r in (0, MAX_ISOLATION_RADIUS]; weapon_damage only.
#   {"kind": wounded_target, "channel": weapon_damage, "value", "below_percent": p}
#       TARGET-SIDE (Executioner): adds `value` for ONE direct hit whose ACTUAL
#       target at contact, BEFORE the hit, has health STRICTLY below p % of its
#       maximum (bosses included). The comparison is the exact integer cross
#       multiplication health x 100 < max x p (is_target_below_percent), so
#       30 of 100 is never "below 30 %" through float noise. p is a whole
#       number in [1, 99]; weapon_damage only. It is NEVER part of live_sum():
#       the trigger freezes its rules (wounded_rules()) and the hit adds them
#       (AttackPayload.direct_hit_damage). Only a damage bonus: never an
#       instant kill.
#   live_sum() / live_factor() ADD every active PLAYER-SIDE condition to the
#   channel's unconditional sum before the one clamp (+30 % and +40 % = x1.70,
#   never x1.82), so the composition rule above holds for conditions too; a
#   target-side condition is added into the same sum at contact, before the
#   same single clamp.
#
# EFFECTS (one optional "effect" dictionary per trait; sanitized like a
#   condition, a malformed one is dropped and PassiveTraits.validate() reports
#   it). An effect is a run EVENT rule, never a channel value:
#   {"kind": kill_heal, "kills": n, "heal": hp}
#       every n-th accepted player-credited kill restores `hp` health
#       (Vampirism; the counter lives in PassiveTraitRuntime, the heal goes
#       through RunState.heal_hp, so it is capped and never revives)
#   {"kind": lethal_rescue, "health": f, "charges": c}
#       c times per run, an accepted hit that would empty the health leaves
#       exactly f x max_hp instead (Second Wind; bound once into RunState,
#       which owns the one atomic hit decision)
#   COMPOSITION (independent of loadout order): every kill_heal rule counts on
#   its own and the heals of one kill are summed into ONE heal; lethal_rescue
#   effects give the LARGEST health fraction and the SUM of charges (at most
#   MAX_RESCUE_CHARGES). Effects add nothing to the channel sums, so
#   is_neutral() / factor() / apply() are unchanged by them.
#
# Fields are private and only readable; every getter returns a copy, so a
# later profile change, equip, purchase or edit of the source arrays never
# reaches a built set. Live consumers (docs/ARCHITECTURE.md "Passives",
# Traits): SkillTreeBuild.run_max_hp() / run_armour() (max_hp, armour; once
# at run start) and the Player's PassiveTraitRuntime (walk_speed every
# walking step, attack_rate at each attack's cooldown, weapon_damage and
# elite_weapon_damage frozen into each direct attack's payload, the kill_heal
# counter); RunState.bind_recovery_traits (run_xp_bonus(), rescue_health(),
# rescue_charges(); once at run start, by the Arena); SkillTreeBuild.run_luck()
# (luck_points()), RunState.bind_infection_countdown_rate
# (infection_countdown_rate()) and UltimateController.bind_charge_gain
# (ultimate_charge_factor()), each once at run start by the Arena. The
# survival traits: Heavyweight is plain max_hp / walk_speed modifiers (the
# consumers above); Lone Survivor's isolation is evaluated by the Player at
# each trigger (PassiveTraitRuntime.nearest_enemy_distance) and Executioner's
# wounded_rules() are frozen into each direct attack's payload and resolved at
# contact (AttackPayload.direct_hit_damage).
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/progression/passives/passive_catalog.gd")

const CHANNEL_MAX_HP := &"max_hp"
const CHANNEL_WALK_SPEED := &"walk_speed"
const CHANNEL_WEAPON_DAMAGE := &"weapon_damage"
const CHANNEL_ARMOUR := &"armour"
const CHANNEL_ATTACK_RATE := &"attack_rate"
const CHANNEL_ELITE_WEAPON_DAMAGE := &"elite_weapon_damage"
const CHANNEL_RUN_XP := &"run_xp"
const CHANNEL_LUCK := &"luck"
const CHANNEL_INFECTION_RATE := &"infection_rate"
const CHANNEL_ULTIMATE_CHARGE := &"ultimate_charge"
# Stable data values and storage order of the channel sums: append only.
const CHANNELS: Array[StringName] = [CHANNEL_MAX_HP, CHANNEL_WALK_SPEED, CHANNEL_WEAPON_DAMAGE, CHANNEL_ARMOUR,
	CHANNEL_ATTACK_RATE, CHANNEL_ELITE_WEAPON_DAMAGE, CHANNEL_RUN_XP, CHANNEL_LUCK, CHANNEL_INFECTION_RATE,
	CHANNEL_ULTIMATE_CHARGE]
# Additive channels (see POINT CHANNELS): armour percentage points and
# relative Luck points.
const POINT_CHANNELS: Array[StringName] = [CHANNEL_ARMOUR, CHANNEL_LUCK]
const MIN_MODIFIER := -0.5
const MAX_MODIFIER := 1.0
const MIN_FACTOR := 0.25
const MAX_FACTOR := 3.0
# Condition kinds (see CONDITIONS). Stable data values: append only.
const CONDITION_LOW_HEALTH := &"low_health"
const CONDITION_MOMENTUM := &"momentum"
const CONDITION_MISSING_HEALTH := &"missing_health"
const CONDITION_ISOLATION := &"isolation"
const CONDITION_WOUNDED_TARGET := &"wounded_target"
const CONDITIONS: Array[StringName] = [CONDITION_LOW_HEALTH, CONDITION_MOMENTUM, CONDITION_MISSING_HEALTH,
	CONDITION_ISOLATION, CONDITION_WOUNDED_TARGET]
# Conditions that only exist for the direct weapon-damage channel.
const WEAPON_ONLY_CONDITIONS: Array[StringName] = [CONDITION_ISOLATION, CONDITION_WOUNDED_TARGET]
const MAX_RAMP_SECONDS := 30.0
# Data bounds of the isolation radius (metres) and the wounded-target percent.
const MAX_ISOLATION_RADIUS := 10.0
const MIN_WOUNDED_PERCENT := 1
const MAX_WOUNDED_PERCENT := 99
# A momentum clock within this of its ramp counts as complete, so float noise
# of summed physics steps never leaves the bonus a hair below its value.
const RAMP_EPSILON := 0.000000001
# A missing-health share within this (in steps) of a whole step counts as
# that complete step (see CONDITIONS, missing_health).
const STEP_EPSILON := 0.000000001
# Effect kinds (see EFFECTS). Stable data values: append only.
const EFFECT_KILL_HEAL := &"kill_heal"
const EFFECT_LETHAL_RESCUE := &"lethal_rescue"
const EFFECTS: Array[StringName] = [EFFECT_KILL_HEAL, EFFECT_LETHAL_RESCUE]
# Data bounds of an effect (sanitize_effect).
const MAX_KILLS_PER_HEAL := 1000
const MAX_EFFECT_HEAL := 100.0
const MAX_RESCUE_CHARGES := 3

var _ids: Array[StringName] = []
# Trait id -> sanitized {channel: float}.
var _modifiers: Dictionary = {}
# One additive sum per CHANNELS index.
var _sums := PackedFloat64Array()
# Sanitized conditions in loadout order, each with its trait id ("id").
var _conditions: Array[Dictionary] = []
# Sanitized effects in loadout order, each with its trait id ("id").
var _effects: Array[Dictionary] = []


func _init(table: Array = [], frozen_ids: Array = []) -> void:
	_sums.resize(CHANNELS.size())
	_sums.fill(0.0)
	for value: Variant in frozen_ids:
		if not (value is StringName or value is String):
			continue
		var passive_id := StringName(value)
		if passive_id == Catalog.NONE or _ids.has(passive_id):
			continue
		var data := Catalog.entry_of(table, passive_id)
		if Catalog.kind_of_entry(data) != Catalog.KIND_TRAIT:
			continue
		var clean := sanitize_modifiers(data.get("modifiers", {}))
		_ids.append(passive_id)
		_modifiers[passive_id] = clean
		for index in range(CHANNELS.size()):
			_sums[index] += float(clean.get(CHANNELS[index], 0.0))
		var condition := sanitize_condition(data.get("condition", {}))
		if not condition.is_empty():
			condition["id"] = passive_id
			_conditions.append(condition)
		var effect := sanitize_effect(data.get("effect", {}))
		if not effect.is_empty():
			effect["id"] = passive_id
			_effects.append(effect)


static func sanitize_effect(value: Variant) -> Dictionary:
	# See EFFECTS: {"kind", "kills", "heal"} (kill_heal) or {"kind", "health",
	# "charges"} (lethal_rescue); {} when anything is missing, unknown,
	# non-finite or out of range. Counts must be whole numbers (an int, or a
	# float without a fraction). String and StringName keys are both accepted.
	if not value is Dictionary:
		return {}
	var source: Dictionary = value
	var kind := _id_of(_field(source, "kind"))
	if kind == EFFECT_KILL_HEAL:
		var kills := _whole(_field(source, "kills"))
		var heal: Variant = _field(source, "heal")
		if kills < 1 or kills > MAX_KILLS_PER_HEAL or not _is_finite_number(heal) \
				or float(heal) <= 0.0 or float(heal) > MAX_EFFECT_HEAL:
			return {}
		return {"kind": kind, "kills": kills, "heal": float(heal)}
	if kind == EFFECT_LETHAL_RESCUE:
		var health: Variant = _field(source, "health")
		var charges := _whole(_field(source, "charges"))
		if not _is_finite_number(health) or float(health) <= 0.0 or float(health) > 1.0 \
				or charges < 1 or charges > MAX_RESCUE_CHARGES:
			return {}
		return {"kind": kind, "health": float(health), "charges": charges}
	return {}


static func _whole(value: Variant) -> int:
	# A whole count (int, or an integral finite float), else -1.
	if value is int:
		return int(value)
	if value is float and is_finite(float(value)) and float(value) == floorf(float(value)) and absf(float(value)) < 1.0e9:
		return int(value)
	return -1


static func sanitize_modifiers(value: Variant) -> Dictionary:
	# {channel: float} with known channels only (see SANITIZING); String and
	# StringName keys are both accepted, the StringName key wins.
	var result := {}
	if not value is Dictionary:
		return result
	var source: Dictionary = value
	for channel in CHANNELS:
		var raw: Variant = null
		if source.has(channel):
			raw = source[channel]
		elif source.has(String(channel)):
			raw = source[String(channel)]
		if not (raw is float or raw is int):
			continue
		var number := float(raw)
		if not is_finite(number):
			continue
		result[channel] = clampf(number, MIN_MODIFIER, MAX_MODIFIER)
	return result


static func sanitize_condition(value: Variant) -> Dictionary:
	# See CONDITIONS: {"kind", "channel", "value"} plus "below_health"
	# (low_health), "ramp_seconds" (momentum) or "step" (missing_health); {}
	# when anything is missing, unknown, non-finite, zero or out of range, and
	# for a point channel (POINT_CHANNELS are unconditional). String and
	# StringName keys are both accepted; the value is clamped like a modifier.
	if not value is Dictionary:
		return {}
	var source: Dictionary = value
	var kind := _id_of(_field(source, "kind"))
	var channel := _id_of(_field(source, "channel"))
	if not CONDITIONS.has(kind) or not CHANNELS.has(channel) or POINT_CHANNELS.has(channel):
		return {}
	if WEAPON_ONLY_CONDITIONS.has(kind) and channel != CHANNEL_WEAPON_DAMAGE:
		return {}
	var amount: Variant = _field(source, "value")
	if not _is_finite_number(amount) or float(amount) == 0.0:
		return {}
	var result := {"kind": kind, "channel": channel, "value": clampf(float(amount), MIN_MODIFIER, MAX_MODIFIER)}
	if kind == CONDITION_ISOLATION:
		var radius: Variant = _field(source, "radius")
		if not _is_finite_number(radius) or float(radius) <= 0.0 or float(radius) > MAX_ISOLATION_RADIUS:
			return {}
		result["radius"] = float(radius)
	elif kind == CONDITION_WOUNDED_TARGET:
		var percent := _whole(_field(source, "below_percent"))
		if percent < MIN_WOUNDED_PERCENT or percent > MAX_WOUNDED_PERCENT:
			return {}
		result["below_percent"] = percent
	elif kind == CONDITION_LOW_HEALTH:
		var below: Variant = _field(source, "below_health")
		if not _is_finite_number(below) or float(below) <= 0.0 or float(below) >= 1.0:
			return {}
		result["below_health"] = float(below)
	elif kind == CONDITION_MISSING_HEALTH:
		var step: Variant = _field(source, "step")
		if not _is_finite_number(step) or float(step) <= 0.0 or float(step) >= 1.0:
			return {}
		result["step"] = float(step)
	else:
		var ramp: Variant = _field(source, "ramp_seconds")
		if not _is_finite_number(ramp) or float(ramp) <= 0.0 or float(ramp) > MAX_RAMP_SECONDS:
			return {}
		result["ramp_seconds"] = float(ramp)
	return result


static func is_below_health(hp: float, max_hp: float, fraction: float) -> bool:
	# STRICTLY below fraction x max_hp; never for a missing / invalid maximum.
	return is_finite(hp) and is_finite(max_hp) and max_hp > 0.0 and hp < max_hp * fraction


static func ramp_progress(moving_seconds: float, duration_seconds: float) -> float:
	# 0..1, linear; exactly 1.0 once the clock reached the ramp (RAMP_EPSILON).
	if not is_finite(moving_seconds) or moving_seconds <= 0.0 or not (duration_seconds > 0.0):
		return 0.0
	if moving_seconds >= duration_seconds - RAMP_EPSILON:
		return 1.0
	return moving_seconds / duration_seconds


static func max_missing_steps(step: float) -> int:
	# The most complete missing-health steps a LIVING character can have: a
	# whole 100 % would be death (0.10 -> 9, 0.25 -> 3, 0.3 -> 3).
	if not is_finite(step) or step <= 0.0 or step >= 1.0:
		return 0
	return maxi(0, ceili(1.0 / step - STEP_EPSILON) - 1)


static func missing_steps(hp: float, max_hp: float, step: float) -> int:
	# The COMPLETE steps of step x max_hp currently missing (see CONDITIONS,
	# missing_health), 0..max_missing_steps(step); 0 for an invalid maximum
	# or step, and at full (or above full) health.
	var top := max_missing_steps(step)
	if top <= 0 or not is_finite(hp) or not is_finite(max_hp) or max_hp <= 0.0 or hp >= max_hp:
		return 0
	var share := (max_hp - hp) / max_hp
	return clampi(floori(share / step + STEP_EPSILON), 0, top)


static func is_isolated(isolation_distance: float, radius: float) -> bool:
	# Lone Survivor's rule: the nearest living enemy is STRICTLY farther than
	# `radius` (an enemy at exactly the radius cancels it; INF = none at all).
	# NaN or a non-positive radius is never isolated.
	return radius > 0.0 and not is_nan(isolation_distance) and isolation_distance > radius


static func is_target_below_percent(health: float, max_health: float, percent: int) -> bool:
	# Executioner's rule at contact: health STRICTLY below `percent` % of the
	# maximum by exact cross multiplication (health x 100 < max x percent), so
	# 30 of 100 and 24.75 of 82.5 are never below 30 %. A dead (health <= 0),
	# invalid or non-finite target, or a percent outside [1, 99], never is.
	if percent < MIN_WOUNDED_PERCENT or percent > MAX_WOUNDED_PERCENT:
		return false
	if not is_finite(health) or not is_finite(max_health) or health <= 0.0 or max_health <= 0.0:
		return false
	return health * 100.0 < max_health * float(percent)


static func condition_bonus(condition: Dictionary, hp: float, max_hp: float, moving_seconds: float,
		isolation_distance: float = 0.0) -> float:
	# The current PLAYER-SIDE contribution of ONE sanitized condition (0.0 =
	# inactive). `isolation_distance`: see CONDITIONS, isolation (0.0 = unknown,
	# never isolated). A wounded_target condition is target-side and always
	# 0.0 here (see wounded_rules()).
	var amount := float(condition.get("value", 0.0))
	match StringName(condition.get("kind", &"")):
		CONDITION_ISOLATION:
			return amount if is_isolated(isolation_distance, float(condition.get("radius", 0.0))) else 0.0
		CONDITION_WOUNDED_TARGET:
			return 0.0
		CONDITION_LOW_HEALTH:
			return amount if is_below_health(hp, max_hp, float(condition.get("below_health", 0.0))) else 0.0
		CONDITION_MOMENTUM:
			var progress := ramp_progress(moving_seconds, float(condition.get("ramp_seconds", 0.0)))
			return amount if progress == 1.0 else amount * progress
		CONDITION_MISSING_HEALTH:
			var steps := missing_steps(hp, max_hp, float(condition.get("step", 0.0)))
			return amount * float(steps) if steps > 0 else 0.0
	return 0.0


static func _field(source: Dictionary, key: String) -> Variant:
	if source.has(StringName(key)):
		return source[StringName(key)]
	return source.get(key, null)


static func _id_of(value: Variant) -> StringName:
	return StringName(value) if value is String or value is StringName else &""


static func _is_finite_number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))


static func channel_index(channel: StringName) -> int:
	return CHANNELS.find(channel)


func ids() -> Array[StringName]:
	# The traits in loadout order (a copy).
	return _ids.duplicate()


func size() -> int:
	return _ids.size()


func is_empty() -> bool:
	return _ids.is_empty()


func has(passive_id: StringName) -> bool:
	return _ids.has(passive_id)


func modifiers(passive_id: StringName) -> Dictionary:
	# One trait's sanitized modifiers (a copy; {} when not in the set).
	return (_modifiers.get(passive_id, {}) as Dictionary).duplicate()


func sum(channel: StringName) -> float:
	# The additive relative bonus of one channel (0.0 = none or unknown).
	var index := channel_index(channel)
	return _sums[index] if index >= 0 else 0.0


func factor(channel: StringName) -> float:
	# 1 + sum, clamped; exactly 1.0 for an untouched or unknown channel and
	# for a point channel (never a factor; see POINT CHANNELS).
	var total := sum(channel)
	if total == 0.0 or POINT_CHANNELS.has(channel):
		return 1.0
	return clampf(1.0 + total, MIN_FACTOR, MAX_FACTOR)


func apply(channel: StringName, value: float) -> float:
	# The normal stat with the channel applied ONCE (see COMPOSITION): a
	# relative channel multiplies by its factor, a point channel ADDS its sum
	# (the caller applies its own cap, e.g. MAX_ARMOUR).
	if POINT_CHANNELS.has(channel):
		var points := sum(channel)
		return value if points == 0.0 else value + points
	var scale := factor(channel)
	return value if scale == 1.0 else value * scale


func is_neutral() -> bool:
	# No unconditional value in any channel (a factor is 1.0 exactly when its
	# sum is 0.0, a point channel adds nothing).
	for index in range(CHANNELS.size()):
		if _sums[index] != 0.0:
			return false
	return true


func snapshot() -> Dictionary:
	# "factors" per relative channel, "points" per point channel (sums).
	var factors := {}
	var points := {}
	for channel in CHANNELS:
		if POINT_CHANNELS.has(channel):
			points[channel] = sum(channel)
		else:
			factors[channel] = factor(channel)
	return {"traits": ids(), "factors": factors, "points": points}


# -- conditions (see CONDITIONS) ---------------------------------------------

func conditions() -> Array[Dictionary]:
	# Every sanitized condition in loadout order (copies, each with its "id").
	var result: Array[Dictionary] = []
	for condition in _conditions:
		result.append(condition.duplicate())
	return result


func condition_of(passive_id: StringName) -> Dictionary:
	# One trait's sanitized condition (a copy; {} when it has none).
	for condition in _conditions:
		if StringName(condition["id"]) == passive_id:
			return condition.duplicate()
	return {}


func has_condition(kind: StringName) -> bool:
	for condition in _conditions:
		if StringName(condition["kind"]) == kind:
			return true
	return false


func ramp_seconds() -> float:
	# The longest momentum ramp (0.0 without a momentum condition): a clock
	# beyond it changes nothing, so the runtime caps it there.
	var longest := 0.0
	for condition in _conditions:
		if StringName(condition["kind"]) == CONDITION_MOMENTUM:
			longest = maxf(longest, float(condition["ramp_seconds"]))
	return longest


func low_health_active(hp: float, max_hp: float) -> bool:
	# true while at least one low_health condition currently applies.
	for condition in _conditions:
		if StringName(condition["kind"]) == CONDITION_LOW_HEALTH \
				and is_below_health(hp, max_hp, float(condition["below_health"])):
			return true
	return false


func live_sum(channel: StringName, hp: float, max_hp: float, moving_seconds: float,
		isolation_distance: float = 0.0) -> float:
	# The unconditional sum plus every currently active PLAYER-SIDE condition
	# of the channel, ADDED (see CONDITIONS); 0.0 for an unknown channel.
	var total := sum(channel)
	for condition in _conditions:
		if StringName(condition["channel"]) == channel:
			total += condition_bonus(condition, hp, max_hp, moving_seconds, isolation_distance)
	return total


func live_factor(channel: StringName, hp: float, max_hp: float, moving_seconds: float,
		isolation_distance: float = 0.0) -> float:
	# 1 + live_sum, clamped ONCE; exactly 1.0 when nothing applies.
	var total := live_sum(channel, hp, max_hp, moving_seconds, isolation_distance)
	if total == 0.0:
		return 1.0
	return clampf(1.0 + total, MIN_FACTOR, MAX_FACTOR)


func isolation_radius() -> float:
	# The SMALLEST isolation radius (0.0 without an isolation condition): an
	# enemy at or inside it cancels every isolation condition, so the Player's
	# scan may stop there (PassiveTraitRuntime.nearest_enemy_distance).
	var smallest := 0.0
	for condition in _conditions:
		if StringName(condition["kind"]) == CONDITION_ISOLATION:
			var radius := float(condition["radius"])
			smallest = radius if smallest == 0.0 else minf(smallest, radius)
	return smallest


func isolation_scan_radius() -> float:
	# The LARGEST isolation radius (0.0 without one): enemies beyond it never
	# change any isolation condition.
	var largest := 0.0
	for condition in _conditions:
		if StringName(condition["kind"]) == CONDITION_ISOLATION:
			largest = maxf(largest, float(condition["radius"]))
	return largest


func wounded_rules() -> PackedFloat64Array:
	# The TARGET-SIDE wounded_target conditions as flat [percent, value] pairs
	# in loadout order (empty without one). A trigger freezes this copy into its
	# payload (AttackPayload.trait_wounded_rules); at contact the values of
	# every pair the target is strictly below are ADDED into the channel sum.
	var result := PackedFloat64Array()
	for condition in _conditions:
		if StringName(condition["kind"]) == CONDITION_WOUNDED_TARGET:
			result.append(float(condition["below_percent"]))
			result.append(float(condition["value"]))
	return result


static func wounded_bonus(rules: PackedFloat64Array, health: float, max_health: float) -> float:
	# The summed value of every [percent, value] pair (wounded_rules()) whose
	# threshold the target is strictly below (is_target_below_percent); 0.0
	# for none, a malformed list or an invalid target.
	var total := 0.0
	for index in range(0, rules.size() - 1, 2):
		var percent := rules[index]
		if percent != floorf(percent) or not is_finite(rules[index + 1]):
			continue
		if is_target_below_percent(health, max_health, int(percent)):
			total += rules[index + 1]
	return total


# -- run XP and effects (see run_xp, EFFECTS) ---------------------------------

func run_xp_bonus() -> float:
	# The relative run-level XP bonus the RunState binds (Soul Collector 0.20):
	# the channel sum under the same upper clamp as factor() (at most
	# MAX_FACTOR - 1), taken directly so 0.20 stays exactly 0.20; 0.0 without
	# one and for a negative sum (the channel never lowers XP).
	return clampf(sum(CHANNEL_RUN_XP), 0.0, MAX_FACTOR - 1.0)


# -- luck, infection countdown and Ultimate charge (see NUMERIC CHANNELS) -----

func luck_points() -> float:
	# The relative Luck points SkillTreeBuild.run_luck() adds (Gambler 0.50);
	# 0.0 without one and for a negative sum (the channel never lowers Luck).
	return maxf(0.0, sum(CHANNEL_LUCK))


func infection_countdown_rate() -> float:
	# The infected countdown's speed the RunState binds (Purified Blood 0.70):
	# factor() of the channel, never above 1.0 (it never speeds the countdown
	# up) and never below MIN_FACTOR; exactly 1.0 without one.
	return minf(1.0, factor(CHANNEL_INFECTION_RATE))


func ultimate_charge_factor() -> float:
	# The Ultimate charge gain the UltimateCharge binds (Overdrive 1.25):
	# factor() of the channel, never below 1.0 (it never slows the charge) and
	# never above MAX_FACTOR; exactly 1.0 without one.
	return maxf(1.0, factor(CHANNEL_ULTIMATE_CHARGE))


func effects() -> Array[Dictionary]:
	# Every sanitized effect in loadout order (copies, each with its "id").
	var result: Array[Dictionary] = []
	for effect in _effects:
		result.append(effect.duplicate())
	return result


func effect_of(passive_id: StringName) -> Dictionary:
	# One trait's sanitized effect (a copy; {} when it has none).
	for effect in _effects:
		if StringName(effect["id"]) == passive_id:
			return effect.duplicate()
	return {}


func kill_heal_rules() -> Array[Dictionary]:
	# The kill_heal effects in loadout order: [{"id", "kills", "heal"}] copies.
	var result: Array[Dictionary] = []
	for effect in _effects:
		if StringName(effect["kind"]) == EFFECT_KILL_HEAL:
			result.append(effect.duplicate())
	return result


func rescue_health() -> float:
	# The LARGEST lethal_rescue health fraction (0.0 without one).
	var best := 0.0
	for effect in _effects:
		if StringName(effect["kind"]) == EFFECT_LETHAL_RESCUE:
			best = maxf(best, float(effect["health"]))
	return best


func rescue_charges() -> int:
	# The SUM of lethal_rescue charges, at most MAX_RESCUE_CHARGES (0 without).
	var total := 0
	for effect in _effects:
		if StringName(effect["kind"]) == EFFECT_LETHAL_RESCUE:
			total += int(effect["charges"])
	return mini(total, MAX_RESCUE_CHARGES)
