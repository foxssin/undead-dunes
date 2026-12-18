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
#
# Fields are private and only readable; every getter returns a copy, so a
# later profile change, equip, purchase or edit of the source arrays never
# reaches a built set. Live stat consumers are wired by the follow-ups that
# ship the first trait; until then nothing in a run reads these factors.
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

var _ids: Array[StringName] = []
# Trait id -> sanitized {channel: float}.
var _modifiers: Dictionary = {}
# One additive sum per CHANNELS index.
var _sums := PackedFloat64Array()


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
