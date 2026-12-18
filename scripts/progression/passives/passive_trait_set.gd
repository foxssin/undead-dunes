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
#   max_hp         the run's maximum HP
#   walk_speed     walking speed (never dashes)
#   weapon_damage  weapon damage
# COMPOSITION: within one channel the values of every trait are ADDED (two
#   +10 % traits = +20 %, never 1.1 x 1.1), in loadout order. The channel
#   factor is 1 + sum, clamped into [MIN_FACTOR, MAX_FACTOR], and multiplies
#   the normal stat exactly ONCE (apply()). The set holds no counters, so
#   asking again never compounds and nothing is ever divided back out.
# SANITIZING: a modifier value that is not a finite int/float is dropped, a
#   finite one is clamped into [MIN_MODIFIER, MAX_MODIFIER]; unknown channel
#   keys are dropped. PassiveTraits.validate() reports such data as a
#   catalog problem; the set itself never throws on it.
# NEUTRAL: an empty set has every factor exactly 1.0 and apply() returns the
#   value unchanged (bit-exact), so a run without a trait is unaffected.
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
#   live_sum() / live_factor() ADD every active condition to the channel's
#   unconditional sum before the one clamp (+30 % and +40 % = x1.70, never
#   x1.82), so the composition rule above holds for conditions too.
#
# Fields are private and only readable; every getter returns a copy, so a
# later profile change, equip, purchase or edit of the source arrays never
# reaches a built set. Live consumers (docs/ARCHITECTURE.md "Passives",
# Traits): SkillTreeBuild.run_max_hp() (max_hp, once at run start) and the
# Player's PassiveTraitRuntime (walk_speed every walking step, weapon_damage
# frozen into each direct attack's payload).
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/progression/passives/passive_catalog.gd")

const CHANNEL_MAX_HP := &"max_hp"
const CHANNEL_WALK_SPEED := &"walk_speed"
const CHANNEL_WEAPON_DAMAGE := &"weapon_damage"
# Stable data values and storage order of the channel sums: append only.
const CHANNELS: Array[StringName] = [CHANNEL_MAX_HP, CHANNEL_WALK_SPEED, CHANNEL_WEAPON_DAMAGE]
const MIN_MODIFIER := -0.5
const MAX_MODIFIER := 1.0
const MIN_FACTOR := 0.25
const MAX_FACTOR := 3.0
# Condition kinds (see CONDITIONS). Stable data values: append only.
const CONDITION_LOW_HEALTH := &"low_health"
const CONDITION_MOMENTUM := &"momentum"
const CONDITIONS: Array[StringName] = [CONDITION_LOW_HEALTH, CONDITION_MOMENTUM]
const MAX_RAMP_SECONDS := 30.0
# A momentum clock within this of its ramp counts as complete, so float noise
# of summed physics steps never leaves the bonus a hair below its value.
const RAMP_EPSILON := 0.000000001

var _ids: Array[StringName] = []
# Trait id -> sanitized {channel: float}.
var _modifiers: Dictionary = {}
# One additive sum per CHANNELS index.
var _sums := PackedFloat64Array()
# Sanitized conditions in loadout order, each with its trait id ("id").
var _conditions: Array[Dictionary] = []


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
	# (low_health) or "ramp_seconds" (momentum); {} when anything is missing,
	# unknown, non-finite, zero or out of range. String and StringName keys
	# are both accepted; the value is clamped like a modifier.
	if not value is Dictionary:
		return {}
	var source: Dictionary = value
	var kind := _id_of(_field(source, "kind"))
	var channel := _id_of(_field(source, "channel"))
	if not CONDITIONS.has(kind) or not CHANNELS.has(channel):
		return {}
	var amount: Variant = _field(source, "value")
	if not _is_finite_number(amount) or float(amount) == 0.0:
		return {}
	var result := {"kind": kind, "channel": channel, "value": clampf(float(amount), MIN_MODIFIER, MAX_MODIFIER)}
	if kind == CONDITION_LOW_HEALTH:
		var below: Variant = _field(source, "below_health")
		if not _is_finite_number(below) or float(below) <= 0.0 or float(below) >= 1.0:
			return {}
		result["below_health"] = float(below)
	else:
		var ramp: Variant = _field(source, "ramp_seconds")
		if not _is_finite_number(ramp) or float(ramp) <= 0.0 or float(ramp) > MAX_RAMP_SECONDS:
			return {}
		result["ramp_seconds"] = float(ramp)
	return result


static func is_below_health(hp: float, max_hp: float, fraction: float) -> bool:
	# STRICTLY below fraction x max_hp; never for a missing / invalid maximum.
	return is_finite(hp) and is_finite(max_hp) and max_hp > 0.0 and hp < max_hp * fraction


static func ramp_progress(moving_seconds: float, ramp_seconds: float) -> float:
	# 0..1, linear; exactly 1.0 once the clock reached the ramp (RAMP_EPSILON).
	if not is_finite(moving_seconds) or moving_seconds <= 0.0 or not (ramp_seconds > 0.0):
		return 0.0
	if moving_seconds >= ramp_seconds - RAMP_EPSILON:
		return 1.0
	return moving_seconds / ramp_seconds


static func condition_bonus(condition: Dictionary, hp: float, max_hp: float, moving_seconds: float) -> float:
	# The current contribution of ONE sanitized condition (0.0 = inactive).
	var amount := float(condition.get("value", 0.0))
	match StringName(condition.get("kind", &"")):
		CONDITION_LOW_HEALTH:
			return amount if is_below_health(hp, max_hp, float(condition.get("below_health", 0.0))) else 0.0
		CONDITION_MOMENTUM:
			var progress := ramp_progress(moving_seconds, float(condition.get("ramp_seconds", 0.0)))
			return amount if progress == 1.0 else amount * progress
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
	# 1 + sum, clamped; exactly 1.0 for an untouched or unknown channel.
	var total := sum(channel)
	if total == 0.0:
		return 1.0
	return clampf(1.0 + total, MIN_FACTOR, MAX_FACTOR)


func apply(channel: StringName, value: float) -> float:
	# The normal stat multiplied ONCE by the channel factor (see COMPOSITION).
	var scale := factor(channel)
	return value if scale == 1.0 else value * scale


func is_neutral() -> bool:
	for channel in CHANNELS:
		if factor(channel) != 1.0:
			return false
	return true


func snapshot() -> Dictionary:
	var factors := {}
	for channel in CHANNELS:
		factors[channel] = factor(channel)
	return {"traits": ids(), "factors": factors}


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


func live_sum(channel: StringName, hp: float, max_hp: float, moving_seconds: float) -> float:
	# The unconditional sum plus every currently active condition of the
	# channel, ADDED (see CONDITIONS); 0.0 for an unknown channel.
	var total := sum(channel)
	for condition in _conditions:
		if StringName(condition["channel"]) == channel:
			total += condition_bonus(condition, hp, max_hp, moving_seconds)
	return total


func live_factor(channel: StringName, hp: float, max_hp: float, moving_seconds: float) -> float:
	# 1 + live_sum, clamped ONCE; exactly 1.0 when nothing applies.
	var total := live_sum(channel, hp, max_hp, moving_seconds)
	if total == 0.0:
		return 1.0
	return clampf(1.0 + total, MIN_FACTOR, MAX_FACTOR)
