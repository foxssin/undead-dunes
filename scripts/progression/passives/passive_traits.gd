extends RefCounted

# ---------------------------------------------------------------------------
# PassiveTraits: the pure rules of cardless TRAIT passives and the loadout
# rules both passive kinds share (docs/ARCHITECTURE.md "Passives", Traits).
# Pure and preloaded (never a global class); names no autoload. Every rule
# takes a catalog TABLE (PassiveCatalog.PASSIVES in the game) so tests run
# the very same code on synthetic fixtures.
#
# A TRAIT (PassiveCatalog KIND_TRAIT) is a true passive of the catalog with
# no "upgrade_id": owned through the same origins (character node, shared
# node, achievement), equipped into the same passive slots (one slot each),
# frozen into the run build with the automatic passives, but
#   - it has no level-up card and no run ranks, so it is never offered and
#     never takes one of the five build skill slots (UpgradeState only binds
#     passives that HAVE a card);
#   - it works at full strength from the start of a run;
#   - its numeric bonuses compose per channel (PassiveTraitSet), its one
#     optional condition (low health, momentum, missing health, isolation,
#     wounded target) adds into
#     the same channel (isolation at the trigger, wounded_target at the
#     contact of each direct hit), and its one optional effect (kill_heal,
#     lethal_rescue) is a run event rule (PassiveTraitSet EFFECTS).
# Live consumers: SkillTreeBuild.run_max_hp() / run_armour(), the Player's
# PassiveTraitRuntime (walking speed, basic attack rate, direct weapon damage
# incl. the elite-and-boss part, the kill_heal counter) and
# RunState.bind_recovery_traits (run-level XP, the lethal rescue),
# SkillTreeBuild.run_luck() (relative Luck points),
# RunState.bind_infection_countdown_rate (the infected countdown's speed) and
# UltimateController.bind_charge_gain (the Ultimate charge gain).
#
#   freeze_loadout(table, requested, capacity)  the run's frozen loadout:
#       known well-formed ids only, each once, slot order, at most
#       min(capacity, MAX_LOADOUT_SLOTS); both kinds share the slots
#   build_set(table, frozen) / run_set(frozen)  the immutable trait set
#   hud_entry(table, id, closed)               the HUD data of one trait
#       (no "rank" key: a trait has no rank to show)
#   validate(table)                            data problems ([] = sane)
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const TraitSet := preload("res://scripts/progression/passives/passive_trait_set.gd")

# The shared passive slot maximum (SkillTreeBuild.MAX_PASSIVE_SLOTS,
# SharedProgressionCatalog.MAX_PASSIVE_SLOTS): traits never add a slot.
const MAX_LOADOUT_SLOTS := 3


static func freeze_loadout(table: Array, requested: Array, capacity: int) -> Array[StringName]:
	var limit := clampi(capacity, 0, MAX_LOADOUT_SLOTS)
	var result: Array[StringName] = []
	for value: Variant in requested:
		if result.size() >= limit:
			break
		if not (value is StringName or value is String):
			continue
		var passive_id := StringName(value)
		if passive_id == Catalog.NONE or result.has(passive_id):
			continue
		if Catalog.kind_of_entry(Catalog.entry_of(table, passive_id)) == Catalog.NONE:
			continue
		result.append(passive_id)
	return result


static func build_set(table: Array, frozen_ids: Array) -> TraitSet:
	return TraitSet.new(table, frozen_ids)


static func run_set(frozen_ids: Array) -> TraitSet:
	# The live catalog's trait set of a frozen loadout.
	return TraitSet.new(Catalog.PASSIVES, frozen_ids)


static func hud_entry(table: Array, passive_id: StringName, closed: bool) -> Dictionary:
	# {} unless passive_id is a trait of `table`. English source name
	# (translated at display), sanitized modifiers, NO rank.
	var data := Catalog.entry_of(table, passive_id)
	if Catalog.kind_of_entry(data) != Catalog.KIND_TRAIT:
		return {}
	return {"id": passive_id, "name": String(data.get("name", "")), "kind": Catalog.KIND_TRAIT,
		"modifiers": TraitSet.sanitize_modifiers(data.get("modifiers", {})), "closed": closed}


static func validate(table: Array) -> PackedStringArray:
	var problems := PackedStringArray()
	var seen := {}
	for index in range(table.size()):
		var value: Variant = table[index]
		if not value is Dictionary:
			problems.append("Entry %d is not a dictionary." % index)
			continue
		var data: Dictionary = value
		var passive_id := _id_of(data.get("id", Catalog.NONE))
		if passive_id == Catalog.NONE:
			problems.append("Entry %d has no id." % index)
			continue
		var label := String(passive_id)
		if seen.has(passive_id):
			problems.append("%s: duplicate id." % label)
		seen[passive_id] = true
		var entry_kind := Catalog.kind_of_entry(data)
		if entry_kind == Catalog.NONE:
			problems.append("%s: upgrade_id must be a non-empty id, or absent for a trait." % label)
		if entry_kind == Catalog.KIND_AUTOMATIC and data.has("modifiers"):
			problems.append("%s: an automatic passive has no trait modifiers." % label)
		if entry_kind == Catalog.KIND_AUTOMATIC and data.has("condition"):
			problems.append("%s: an automatic passive has no trait condition." % label)
		if entry_kind == Catalog.KIND_AUTOMATIC and data.has("effect"):
			problems.append("%s: an automatic passive has no trait effect." % label)
		if entry_kind == Catalog.KIND_TRAIT:
			problems.append_array(_modifier_problems(label, data.get("modifiers", {})))
			if data.has("condition") and TraitSet.sanitize_condition(data["condition"]).is_empty():
				problems.append("%s: malformed condition (kind, a non-point channel, a non-zero value and its below_health in (0, 1), ramp_seconds in (0, %s], step in (0, 1), radius in (0, %s] or whole below_percent in [%d, %d]; isolation and wounded_target on weapon_damage only)." % [
					label, str(TraitSet.MAX_RAMP_SECONDS), str(TraitSet.MAX_ISOLATION_RADIUS), TraitSet.MIN_WOUNDED_PERCENT,
					TraitSet.MAX_WOUNDED_PERCENT])
			if data.has("effect") and TraitSet.sanitize_effect(data["effect"]).is_empty():
				problems.append("%s: malformed effect (kill_heal: whole kills in [1, %d] and heal in (0, %s]; lethal_rescue: health in (0, 1] and whole charges in [1, %d])." % [
					label, TraitSet.MAX_KILLS_PER_HEAL, str(TraitSet.MAX_EFFECT_HEAL), TraitSet.MAX_RESCUE_CHARGES])
		if not Catalog.CATEGORIES.has(_id_of(data.get("category", Catalog.NONE))):
			problems.append("%s: unknown category." % label)
		var origin_kind := Catalog.NONE
		var origin_data: Variant = data.get("origin", {})
		if origin_data is Dictionary:
			origin_kind = _id_of((origin_data as Dictionary).get("kind", Catalog.NONE))
		if not Catalog.ORIGIN_KINDS.has(origin_kind):
			problems.append("%s: unknown origin kind." % label)
		for key: String in ["name", "description"]:
			var text: Variant = data.get(key, null)
			if not (text is String) or String(text).strip_edges().is_empty():
				problems.append("%s: missing %s." % [label, key])
		if _id_of(data.get("icon", Catalog.NONE)) == Catalog.NONE:
			problems.append("%s: missing icon." % label)
	return problems


static func _id_of(value: Variant) -> StringName:
	# A string-typed data field, else &"" (malformed data never throws).
	return StringName(value) if value is String or value is StringName else Catalog.NONE


static func _modifier_problems(label: String, value: Variant) -> PackedStringArray:
	var problems := PackedStringArray()
	if not value is Dictionary:
		problems.append("%s: modifiers must be a dictionary." % label)
		return problems
	var source: Dictionary = value
	for key: Variant in source:
		var channel := _id_of(key)
		if not TraitSet.CHANNELS.has(channel):
			problems.append("%s: unknown modifier channel %s." % [label, str(key)])
			continue
		var raw: Variant = source[key]
		if not (raw is float or raw is int) or not is_finite(float(raw)):
			problems.append("%s: modifier %s is not a finite number." % [label, String(channel)])
			continue
		var number := float(raw)
		if number == 0.0 or number < TraitSet.MIN_MODIFIER or number > TraitSet.MAX_MODIFIER:
			problems.append("%s: modifier %s must be non-zero within [%s, %s]." % [label, String(channel),
				str(TraitSet.MIN_MODIFIER), str(TraitSet.MAX_MODIFIER)])
		elif channel == TraitSet.CHANNEL_RUN_XP and number < 0.0:
			problems.append("%s: modifier run_xp must be positive (it never lowers XP)." % label)
		elif channel == TraitSet.CHANNEL_LUCK and number < 0.0:
			problems.append("%s: modifier luck must be positive (it never lowers Luck)." % label)
		elif channel == TraitSet.CHANNEL_INFECTION_RATE and number > 0.0:
			problems.append("%s: modifier infection_rate must be negative (it never speeds the countdown up)." % label)
		elif channel == TraitSet.CHANNEL_ULTIMATE_CHARGE and number < 0.0:
			problems.append("%s: modifier ultimate_charge must be positive (it never slows the charge)." % label)
	return problems
