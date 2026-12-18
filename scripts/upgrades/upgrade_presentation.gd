class_name UpgradePresentation
extends RefCounted

# ---------------------------------------------------------------------------
# UpgradePresentation: the player-facing VIEW of one level-up card.
#
# ONE AUTHORITATIVE CALCULATION
# Nothing here computes a balance number. Every value is read from the two
# WeaponStats objects UpgradeState already builds for eligibility and the
# old previews:
#     before = upgrades.stats              (live: ranks + mutation + blessing)
#     after  = upgrades.stats_after(id)    (the same build with rank + 1)
# and only the DISPLAY fields that really differ (WeaponStats.changed_fields)
# are described. Caps, mutations, an active Desert Hunter blessing, Split
# Shot / pellet damage sharing and the Heavy Impact reference therefore can
# never disagree with gameplay: a capped rank shows its real, smaller change
# and a field that does not change is not mentioned at all.
#
# WHAT A ROW SAYS (semantic translation of technical fields)
#   interval            rate gain = before / after - 1 ("+11% attack rate"),
#                       plus "0.45s -> 0.41s between attacks"; a SHORTER
#                       interval is a benefit, never shown as a loss
#   damage              relative change "+12% damage" plus "2.5 -> 2.8 per hit"
#   projectile_count    "+2 bullets/pellets per shot" AND the shared budget:
#                       "+20% total volley damage" or "Same total damage,
#                       shared by 3 bullets", then the per-bullet/pellet value
#                       as a drawback when it drops (no free multiplier)
#   crit_chance         percentage POINTS ("+6% critical hit chance")
#   pierce / ricochet   whole extra targets / bounces with their damage keep
#   reach / arc / range metres, degrees ("+0.3 m reach", "3.0 m -> 3.3 m")
#   every-N procs       fewer kills/shots/swings/pulls per proc is better
#   abilities (Hot Barrel, Soul Harvest, Bleeding Edge, Whirlwind, Sand Step,
#   Execution, Heavy Impact, Double Blast): when NEW, plain effect text with
#   trigger, duration and limits (never "off -> x1.25" rows); when owned,
#   only the effects that actually change
#   insight_rank        what the next Dune Sight stage reveals
#   Character Skill Expansion (Steady Hand, Powder Mark, Backpedal, Shrapnel
#   Charge, Blood Path, Harvest Swing): when NEW, the trigger as a condition
#   row, the benefit as the primary row ("Stand still 1s: next shot +50%
#   damage") and its limit/context; when owned, only the changed values as
#   "+50% -> +75%" pairs. Absolute numbers (explosion, shard and trail damage)
#   come from WeaponStats.reference_volley() of the same before/after stats.
# Any other changed field falls back to the existing "{stat}: a -> b" line,
# so a future stat is never silently hidden.
#
# ROW ORDER, TONES AND ROUNDING
# Groups touching the card's OWN stats come first, derived side effects
# (e.g. Heavy Impact following a damage rank) after them. Tones: green
# benefit, orange-red drawback, warm condition/limit, ivory context (see
# ChoiceCard). Every row's text carries its sign or wording too.
# Percentages: whole numbers from 10 %, one decimal from 1 %, two below;
# a valid tiny gain never prints "+0%" (more precision, then "<0.0001%").
# Attack intervals keep up to three decimals ("0.45s -> 0.405s").
# Decimals use LocText.format_number (decimal comma in German/Polish).
# Before/after pairs gain precision until the two sides differ.
#
# OUTPUT (describe): a plain Dictionary, rendered in the CURRENT language:
#   id, title, badge ("NEW" when rank 0), is_new, rank ("Next rank: 1/3"),
#   current_rank, next_rank, max_rank (0 = uncapped Mastery), enabled,
#   reason (UpgradeState reason code), artwork (definition's optional
#   Texture2D), rows: [{key, tone, text, primary, before, after}]
# The menu re-runs describe() on every redraw/language change; it is pure
# (reads UpgradeState, never changes it, never touches RNG or offers).
# ---------------------------------------------------------------------------

const ImpactContextScript := preload("res://scripts/combat/impact_context.gd")
const PowderMarksScript := preload("res://scripts/combat/powder_marks.gd")
const ShrapnelFieldScript := preload("res://scripts/combat/shrapnel_field.gd")
const BloodTrailScript := preload("res://scripts/combat/blood_trail.gd")
const WardenRules := preload("res://scripts/passives/warden_blades_rules.gd")
const SentinelRules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const ScrapRules := preload("res://scripts/passives/scrap_guardians_rules.gd")
const TotemRules := preload("res://scripts/passives/thunder_totem_rules.gd")
const PhantomRules := preload("res://scripts/passives/phantom_executioner_rules.gd")
const SwarmRules := preload("res://scripts/passives/carrion_swarm_rules.gd")

const GOOD := ChoiceCard.TONE_GOOD
const BAD := ChoiceCard.TONE_BAD
const NEUTRAL := ChoiceCard.TONE_NEUTRAL
const CONDITION := ChoiceCard.TONE_CONDITION
const UNAVAILABLE := ChoiceCard.TONE_UNAVAILABLE

# Upgrade stat name -> the WeaponStats DISPLAY fields it drives ("own" fields).
const STAT_FIELDS := {
	"insight_rank": ["insight_rank"], "interval_mult": ["interval"], "damage_mult": ["damage"],
	"extra_projectiles": ["projectile_count"], "crit_chance": ["crit_chance"], "pierce": ["pierce"],
	"pierce_keep": ["pierce_damage_keep"], "ricochet": ["ricochet"], "speed_mult": ["projectile_speed"],
	"range_mult": ["projectile_range"], "execute_threshold": ["execute_threshold"],
	"execute_mult": ["execute_damage_mult"], "spread_mult": ["spread_degrees"],
	"knockback_add": ["knockback"], "knockback_mult": ["knockback"],
	"double_blast_chance": ["double_blast_chance"], "reach_add": ["melee_reach"], "arc_add": ["arc_degrees"],
	"bleed_stacks": ["bleed_stacks"], "bleed_fraction": ["bleed_fraction"],
	"bleed_spread_targets": ["bleed_spread_targets"], "whirlwind_every": ["whirlwind_every"],
	"dash_cooldown": ["dash_cooldown"], "dash_distance": ["dash_distance"],
	"hot_barrel_every": ["hot_barrel_every"], "hot_damage_mult": ["hot_damage_mult"],
	"hot_speed_mult": ["hot_projectile_speed"], "impact_fraction": ["impact_damage"],
	"soul_harvest_every": ["soul_harvest_every"], "soul_speed_mult": ["soul_speed_mult"],
	"soul_seconds": ["soul_seconds"],
	"steady_bonus": ["steady_hand_bonus"], "powder_fraction": ["powder_mark_fraction"],
	"powder_radius": ["powder_mark_radius"], "backpedal_bonus": ["backpedal_speed_bonus"],
	"shrapnel_count": ["shrapnel_count"], "shrapnel_fraction": ["shrapnel_fraction"],
	"blood_path_seconds": ["blood_path_seconds"], "blood_path_fraction": ["blood_path_fraction"],
	"harvest_bonus": ["harvest_swing_bonus"],
}
# Row groups in display order: [name, fields]. A group is described once if
# ANY of its fields changed.
const GROUPS := [
	[&"insight", ["insight_rank"]],
	[&"soul", ["soul_harvest_every", "soul_speed_mult", "soul_seconds"]],
	[&"hot", ["hot_barrel_every", "hot_damage_mult", "hot_projectile_speed"]],
	[&"steady", ["steady_hand_bonus"]],
	[&"powder", ["powder_mark_fraction", "powder_mark_radius"]],
	[&"backpedal", ["backpedal_speed_bonus"]],
	[&"shrapnel", ["shrapnel_count", "shrapnel_fraction"]],
	[&"blood_path", ["blood_path_seconds", "blood_path_fraction"]],
	[&"harvest", ["harvest_swing_bonus"]],
	[&"projectiles", ["projectile_count"]],
	[&"interval", ["interval"]],
	[&"damage", ["damage"]],
	[&"crit", ["crit_chance"]],
	[&"pierce", ["pierce", "pierce_damage_keep"]],
	[&"ricochet", ["ricochet"]],
	[&"execute", ["execute_threshold", "execute_damage_mult"]],
	[&"impact", ["knockback", "impact_damage"]],
	[&"spread", ["spread_degrees"]],
	[&"range", ["projectile_range"]],
	[&"speed", ["projectile_speed"]],
	[&"double", ["double_blast_chance"]],
	[&"reach", ["melee_reach"]],
	[&"arc", ["arc_degrees"]],
	[&"bleed", ["bleed_stacks", "bleed_fraction", "bleed_spread_targets"]],
	[&"whirlwind", ["whirlwind_every"]],
	[&"dash", ["dash_cooldown", "dash_distance"]],
]
# What each Insight rank opens in the exploration quest (InsightQuestState).
const INSIGHT_STAGES := {
	1: "Insight 1: follow the Lost Tracks of a vanished caravan",
	2: "Insight 2: open the Memory Cache the tracks lead to",
	3: "Insight 3: wake the Echo Shrine and reveal the Mirrored Oasis",
}
# Unavailable reasons (UpgradeState reason codes) -> source message.
const REASONS := {
	&"maxed": "Already at its highest rank",
	&"build_full": "Build full: only ranks of your skills can be chosen",
	&"prerequisite": "Needs another skill first",
	&"no_effect": "No effect at the current limits",
	&"mode_excluded": "Not available in this mode",
	&"pool_not_exhausted": "Available once your build is maxed",
	&"source_required": "Only from a boss or Cistern reward chest choice",
	&"insight_maxed": "Insight is already at its highest rank",
}


static func describe(upgrades: UpgradeState, id: StringName, context: Dictionary = {}) -> Dictionary:
	# `context`: the shown choice's provenance (LevelUpController
	# CHOICE PROVENANCE). Only the Insight card reads it.
	var definition: UpgradeDefinition = null
	if upgrades != null:
		definition = upgrades.get_definition(id)
	if definition == null:
		return {"id": id, "title": String(id), "badge": "", "is_new": false, "rank": "", "current_rank": 0,
			"next_rank": 0, "max_rank": 0, "enabled": false, "reason": UpgradeState.REASON_UNKNOWN,
			"artwork": null, "rows": [_row(&"unavailable", UNAVAILABLE, LocText.translate("Not available"))]}
	if UpgradeState.is_insight_card(definition):
		return describe_insight(upgrades, definition, context)
	if UpgradeState.is_passive_card(definition):
		return describe_passive(upgrades, definition)
	var rank := upgrades.get_rank(id)
	var reason := upgrades.check_rank_up(id)
	var view := {
		"id": id,
		"title": LocText.translate(definition.display_name),
		"is_new": rank <= 0,
		"badge": LocText.translate("NEW") if rank <= 0 else "",
		"current_rank": rank,
		"next_rank": rank + 1,
		"max_rank": 0 if definition.is_uncapped() else definition.max_rank,
		"enabled": reason == UpgradeState.OK_REASON,
		"reason": reason,
		"artwork": definition.artwork,
	}
	if definition.is_uncapped():
		view["rank"] = LocText.tr_format("Next rank: {rank}", {"rank": rank + 1})
	elif rank >= definition.max_rank:
		view["rank"] = LocText.translate("MAX")
	else:
		view["rank"] = LocText.tr_format("Next rank: {rank}/{max}", {"rank": rank + 1, "max": definition.max_rank})
	var rows: Array = []
	if reason != UpgradeState.OK_REASON:
		rows.append(_row(&"unavailable", UNAVAILABLE, LocText.translate(String(REASONS.get(reason, "Not available")))))
	if reason != UpgradeState.REASON_MAXED:
		rows.append_array(effect_rows(upgrades, definition))
	view["rows"] = rows
	return view


static func describe_insight(upgrades: UpgradeState, definition: UpgradeDefinition, context: Dictionary) -> Dictionary:
	# The Insight card (UpgradeState INSIGHT CARD): its rank is the run's
	# separate Insight rank (context.insight_rank), never an UpgradeState rank
	# or a skill slot, and it is enabled only for a qualifying choice.
	var raw_rank: Variant = context.get("insight_rank", 0)
	var rank := clampi(int(raw_rank) if raw_rank is int else 0, 0, InsightState.MAX_RANK)
	var reason := upgrades.check_insight_offer(definition.id, context)
	var view := {
		"id": definition.id,
		"title": LocText.translate(definition.display_name),
		"is_new": rank <= 0,
		"badge": LocText.translate("INSIGHT"),
		"current_rank": rank,
		"next_rank": mini(rank + 1, InsightState.MAX_RANK),
		"max_rank": InsightState.MAX_RANK,
		"enabled": reason == UpgradeState.OK_REASON,
		"reason": reason,
		"artwork": definition.artwork,
		"insight": true,
	}
	if rank >= InsightState.MAX_RANK:
		view["rank"] = LocText.translate("MAX")
	else:
		view["rank"] = LocText.tr_format("Insight rank: {rank}/{max}", {"rank": rank + 1, "max": InsightState.MAX_RANK})
	var rows: Array = []
	if reason != UpgradeState.OK_REASON:
		rows.append(_row(&"unavailable", UNAVAILABLE, LocText.translate(String(REASONS.get(reason, "Not available")))))
	var stage := String(INSIGHT_STAGES.get(rank + 1, ""))
	if not stage.is_empty():
		rows.append(_row(&"insight", GOOD, LocText.translate(stage), rank, rank + 1, true))
	rows.append(_row(&"insight_separate", NEUTRAL, LocText.translate("Separate Insight rank: no skill slot, no combat stats")))
	rows.append(_row(&"insight_cost", CONDITION, LocText.translate("Takes this chest's level-up choice")))
	view["rows"] = rows
	return view


static func describe_passive(upgrades: UpgradeState, definition: UpgradeDefinition) -> Dictionary:
	# A PASSIVE CARD (UpgradeState PASSIVE CARDS): the next run
	# rank of an equipped passive, from WardenBladesRules (the same numbers
	# the PassiveController uses). Weapon stats never change.
	var rank := upgrades.get_rank(definition.id)
	var reason := upgrades.check_rank_up(definition.id)
	var view := {
		"id": definition.id,
		"title": LocText.translate(definition.display_name),
		"is_new": rank <= 0,
		"badge": LocText.translate("NEW") if rank <= 0 else "",
		"current_rank": rank,
		"next_rank": rank + 1,
		"max_rank": definition.max_rank,
		"enabled": reason == UpgradeState.OK_REASON,
		"reason": reason,
		"artwork": definition.artwork,
		"passive": definition.passive_id,
	}
	view["rank"] = LocText.translate("MAX") if rank >= definition.max_rank \
		else LocText.tr_format("Next rank: {rank}/{max}", {"rank": rank + 1, "max": definition.max_rank})
	var rows: Array = []
	if reason != UpgradeState.OK_REASON:
		rows.append(_row(&"unavailable", UNAVAILABLE, LocText.translate(String(REASONS.get(reason, "Not available")))))
	if rank < definition.max_rank:
		rows.append_array(passive_rows(definition.passive_id, rank))
	view["rows"] = rows
	return view


static func passive_rows(passive_id: StringName, rank: int) -> Array:
	# What the NEXT run rank of the passive changes (Warden Blades, Sentinel
	# Revolvers, Scrap Guardians, Thunder Totem, Phantom Executioner, Carrion
	# Swarm).
	var rows: Array = []
	if passive_id == SwarmRules.ID:
		return swarm_rows(rank)
	if passive_id == SentinelRules.ID:
		return sentinel_rows(rank)
	if passive_id == ScrapRules.ID:
		return scrap_rows(rank)
	if passive_id == TotemRules.ID:
		return totem_rows(rank)
	if passive_id == PhantomRules.ID:
		return phantom_rows(rank)
	if passive_id != WardenRules.ID:
		return rows
	var before := WardenRules.rank_effect(rank)
	var after := WardenRules.rank_effect(rank + 1)
	match rank + 1:
		1:
			var radii := pair_text(float(before.radius), float(after.radius), 1, 2)
			rows.append(_row(&"warden_radius", GOOD, LocText.tr_format("Wider orbit: {before} m -> {after} m",
				{"before": radii[0], "after": radii[1]}), before.radius, after.radius, true))
		2:
			rows.append(_row(&"warden_blades", GOOD, LocText.tr_format("Blades: {before} -> {after}",
				{"before": int(before.blades), "after": int(after.blades)}), before.blades, after.blades, true))
			var damages := pair_text(float(before.damage), float(after.damage), 0, 2)
			rows.append(_row(&"warden_damage", BAD, LocText.tr_format("Damage per blade hit: {before} -> {after}",
				{"before": damages[0], "after": damages[1]}), before.damage, after.damage))
			rows.append(_row(&"warden_lockout", CONDITION, LocText.tr_format("Each enemy is still cut at most once every {seconds} by all blades",
				{"seconds": seconds_text(WardenRules.HIT_COOLDOWN, 1)})))
		3:
			rows.append(_row(&"warden_pulse", GOOD, LocText.tr_format("Warding pulse: after {hits} blade hits, push up to {targets} enemies out of the orbit (no damage)",
				{"hits": WardenRules.PULSE_HITS, "targets": WardenRules.PULSE_TARGETS}), 0, 1, true))
			rows.append(_row(&"warden_pulse_limit", CONDITION, LocText.tr_format("At most once every {seconds}; no stored pulses",
				{"seconds": seconds_text(WardenRules.PULSE_COOLDOWN)})))
	rows.append(_row(&"warden_parity", NEUTRAL, LocText.translate("Same for every character: weapon, crit and bleed bonuses do not apply")))
	return rows


static func sentinel_rows(rank: int) -> Array:
	# The NEXT Sentinel Revolvers run rank, from SentinelRevolversRules (the
	# same numbers the PassiveController uses). Cumulative ranks.
	var rows: Array = []
	var before := SentinelRules.rank_effect(rank)
	var after := SentinelRules.rank_effect(rank + 1)
	match rank + 1:
		1:
			var ranges := pair_text(float(before["range"]), float(after["range"]), 1, 2)
			rows.append(_row(&"sentinel_range", GOOD, LocText.tr_format("Range: {before} m -> {after} m",
				{"before": ranges[0], "after": ranges[1]}), before["range"], after["range"], true))
		2:
			rows.append(_row(&"sentinel_interval", GOOD, LocText.tr_format("Shared cadence: one tick every {before} -> {after}",
				{"before": seconds_text(float(before["interval"]), 1), "after": seconds_text(float(after["interval"]), 1)}),
				before["interval"], after["interval"], true))
		3:
			rows.append(_row(&"sentinel_shots", GOOD, LocText.tr_format("Shots per tick: {before} -> {after}, one from each revolver",
				{"before": int(before["shots"]), "after": int(after["shots"])}), before["shots"], after["shots"], true))
			var damages := pair_text(float(before["damage"]), float(after["damage"]), 0, 2)
			rows.append(_row(&"sentinel_damage", BAD, LocText.tr_format("Damage per shot: {before} -> {after}",
				{"before": damages[0], "after": damages[1]}), before["damage"], after["damage"]))
			rows.append(_row(&"sentinel_targets", CONDITION, LocText.translate("Same total damage per tick; prefers two different targets")))
	rows.append(_row(&"sentinel_rules", CONDITION, LocText.translate("No homing, pierce or ricochet; walls stop the shots")))
	rows.append(_row(&"sentinel_parity", NEUTRAL, LocText.translate("Same for every character: weapon, crit and bleed bonuses do not apply")))
	return rows


static func scrap_rows(rank: int) -> Array:
	# The NEXT Scrap Guardians run rank, from ScrapGuardiansRules (the same
	# numbers the PassiveController uses). Cumulative ranks.
	var rows: Array = []
	var before := ScrapRules.rank_effect(rank)
	var after := ScrapRules.rank_effect(rank + 1)
	match rank + 1:
		1:
			rows.append(_row(&"scrap_recharge", GOOD, LocText.tr_format("Recharge: one charge every {before} -> {after}",
				{"before": seconds_text(float(before["recharge"])), "after": seconds_text(float(after["recharge"]))}),
				before["recharge"], after["recharge"], true))
		2:
			rows.append(_row(&"scrap_shields", GOOD, LocText.tr_format("Shields: {before} -> {after}, sharing the same charges",
				{"before": int(before["shields"]), "after": int(after["shields"])}), before["shields"], after["shields"], true))
		3:
			rows.append(_row(&"scrap_capacity", GOOD, LocText.tr_format("Stored charges: {before} -> {after}, still one per {seconds}",
				{"before": int(before["capacity"]), "after": int(after["capacity"]),
					"seconds": seconds_text(float(after["recharge"]))}), before["capacity"], after["capacity"], true))
			rows.append(_row(&"scrap_no_refill", CONDITION, LocText.translate("The new charge must recharge first")))
	rows.append(_row(&"scrap_rules", CONDITION, LocText.translate("Blocks enemy projectiles only; no damage, no reflection")))
	rows.append(_row(&"scrap_parity", NEUTRAL, LocText.translate("Same for every character: weapon, crit and bleed bonuses do not apply")))
	return rows


static func totem_rows(rank: int) -> Array:
	# The NEXT Thunder Totem run rank, from ThunderTotemRules (the same
	# numbers the PassiveController uses). Cumulative ranks.
	var rows: Array = []
	var before := TotemRules.rank_effect(rank)
	var after := TotemRules.rank_effect(rank + 1)
	match rank + 1:
		1:
			rows.append(_row(&"totem_targets", GOOD, LocText.tr_format("Chain targets: {before} -> {after}",
				{"before": int(before["targets"]), "after": int(after["targets"])}), before["targets"], after["targets"], true))
		2:
			rows.append(_row(&"totem_interval", GOOD, LocText.tr_format("A new totem every {before} -> {after}",
				{"before": seconds_text(float(before["interval"])), "after": seconds_text(float(after["interval"]))}),
				before["interval"], after["interval"], true))
		3:
			rows.append(_row(&"totem_count", GOOD, LocText.tr_format("Totems at once: {before} -> {after}, at different spots",
				{"before": int(before["totems"]), "after": int(after["totems"])}), before["totems"], after["totems"], true))
	rows.append(_row(&"totem_rules", CONDITION, LocText.translate("Visible enemies on your level only; walls stop the lightning")))
	rows.append(_row(&"totem_parity", NEUTRAL, LocText.translate("Same for every character: weapon, crit and bleed bonuses do not apply")))
	return rows


static func phantom_rows(rank: int) -> Array:
	# The NEXT Phantom Executioner run rank, from PhantomExecutionerRules (the
	# same numbers the PassiveController uses). Cumulative ranks.
	var rows: Array = []
	var before := PhantomRules.rank_effect(rank)
	var after := PhantomRules.rank_effect(rank + 1)
	match rank + 1:
		1:
			var damages := pair_text(float(before["damage"]), float(after["damage"]), 0, 2)
			rows.append(_row(&"phantom_damage", GOOD, LocText.tr_format("Damage per scythe hit: {before} -> {after}",
				{"before": damages[0], "after": damages[1]}), before["damage"], after["damage"], true))
		2:
			rows.append(_row(&"phantom_hits", GOOD, LocText.tr_format("Scythe hits per strike: {before} -> {after}, the second {seconds} later",
				{"before": int(before["hits"]), "after": int(after["hits"]), "seconds": seconds_text(PhantomRules.SECOND_HIT_DELAY, 2)}),
				before["hits"], after["hits"], true))
			rows.append(_row(&"phantom_same_target", CONDITION, LocText.translate("Only while the same enemy is still alive, visible and in reach")))
		3:
			rows.append(_row(&"phantom_execute", GOOD, LocText.tr_format("Executes regular enemies below {percent}% health on contact",
				{"percent": roundi(PhantomRules.EXECUTE_THRESHOLD * 100.0)}), 0, 1, true))
			rows.append(_row(&"phantom_boss", CONDITION, LocText.tr_format("Bosses are never executed: below {percent}% they take +{damage} damage per hit instead",
				{"percent": roundi(PhantomRules.EXECUTE_THRESHOLD * 100.0),
					"damage": LocText.format_number(PhantomRules.BOSS_BONUS_DAMAGE, 0, 2)})))
	rows.append(_row(&"phantom_rules", CONDITION, LocText.translate("Wounded visible enemies on your level only; walls stop the phantom")))
	rows.append(_row(&"phantom_parity", NEUTRAL, LocText.translate("Same for every character: weapon, crit and bleed bonuses do not apply")))
	return rows


static func swarm_rows(rank: int) -> Array:
	# The NEXT Carrion Swarm run rank, from CarrionSwarmRules (the same numbers
	# the PassiveController uses). Cumulative ranks.
	var rows: Array = []
	var before := SwarmRules.rank_effect(rank)
	var after := SwarmRules.rank_effect(rank + 1)
	match rank + 1:
		1:
			rows.append(_row(&"swarm_birds", GOOD, LocText.tr_format("Vultures per wave: {before} -> {after}",
				{"before": int(before["birds"]), "after": int(after["birds"])}), before["birds"], after["birds"], true))
		2:
			rows.append(_row(&"swarm_pierce", GOOD, LocText.tr_format("Enemies each vulture rakes: {before} -> {after}, never the same one twice",
				{"before": int(before["targets"]), "after": int(after["targets"])}), before["targets"], after["targets"], true))
		3:
			rows.append(_row(&"swarm_waves", GOOD, LocText.tr_format("Waves per swoop: {before} -> {after}, the second {seconds} later",
				{"before": int(before["waves"]), "after": int(after["waves"]), "seconds": seconds_text(SwarmRules.SECOND_WAVE_DELAY, 2)}),
				before["waves"], after["waves"], true))
			rows.append(_row(&"swarm_second_search", CONDITION, LocText.translate("The second wave searches again; no group, no wave")))
	rows.append(_row(&"swarm_rules", CONDITION, LocText.translate("Visible enemies on your level only; walls stop the vultures")))
	rows.append(_row(&"swarm_parity", NEUTRAL, LocText.translate("Same for every character: weapon, crit and bleed bonuses do not apply")))
	return rows


static func effect_rows(upgrades: UpgradeState, definition: UpgradeDefinition) -> Array:
	# The rows describing "this card's next rank", from the real stats.
	var before: WeaponStats = upgrades.stats
	var after: WeaponStats = upgrades.stats_after(definition.id)
	var changed := before.changed_fields(after)
	if changed.is_empty():
		return []
	var own := {}
	for stat in definition.get_stat_names():
		for field: String in STAT_FIELDS.get(stat, []):
			own[field] = true
	var context := {"weapon": upgrades.weapon, "consumed": {}}
	var first: Array = []
	var derived: Array = []
	for entry: Array in GROUPS:
		var group: StringName = entry[0]
		var fields: Array = entry[1]
		var touched := false
		var is_own := false
		for field: String in fields:
			if changed.has(field) and not (context["consumed"] as Dictionary).has(field):
				touched = true
				if own.has(field):
					is_own = true
		if not touched:
			continue
		var group_rows := _group_rows(group, before, after, context)
		for field: String in fields:
			(context["consumed"] as Dictionary)[field] = true
		if is_own:
			first.append_array(group_rows)
		else:
			derived.append_array(group_rows)
	# Never hide a change: anything not covered above uses the generic line.
	for field in changed:
		if (context["consumed"] as Dictionary).has(field):
			continue
		derived.append(_generic(field, before, after))
	var ordered: Array = first
	ordered.append_array(derived)
	# Exactly one primary row (the first benefit), so the hierarchy is stable.
	var marked := false
	for row: Dictionary in ordered:
		if not marked and bool(row.get("primary", false)):
			marked = true
		elif bool(row.get("primary", false)):
			row["primary"] = false
	if not marked:
		for row: Dictionary in ordered:
			if StringName(row.get("tone", NEUTRAL)) == GOOD:
				row["primary"] = true
				break
	return ordered


static func rows_text(view: Dictionary) -> String:
	# Every rendered row, one per line (tests, diagnostics).
	var lines := PackedStringArray()
	for row: Dictionary in view.get("rows", []):
		lines.append(String(row.get("text", "")))
	return "\n".join(lines)


# ------------------------------------------------------------------ groups --

static func _group_rows(group: StringName, b: WeaponStats, a: WeaponStats, context: Dictionary) -> Array:
	var weapon: WeaponDefinition = context.get("weapon", null)
	var rows: Array = []
	match group:
		&"insight":
			var stage := a.insight_rank
			var source := String(INSIGHT_STAGES.get(stage, ""))
			if source.is_empty():
				rows.append(_generic("insight_rank", b, a))
			else:
				rows.append(_row(&"insight", GOOD, LocText.translate(source), b.insight_rank, stage, true))
		&"soul":
			if b.soul_harvest_every <= 0:
				rows.append(_row(&"soul_trigger", CONDITION,
					LocText.tr_format("After {count} scythe kills", {"count": a.soul_harvest_every}), 0, a.soul_harvest_every))
				rows.append(_row(&"soul_speed", GOOD, LocText.tr_format("+{percent}% walking speed",
					{"percent": percent_text((a.soul_speed_mult - 1.0) * 100.0)}), 1.0, a.soul_speed_mult, true))
				rows.append(_row(&"soul_seconds", NEUTRAL, LocText.tr_format("for {seconds}",
					{"seconds": seconds_text(a.soul_seconds, 0)}), 0.0, a.soul_seconds))
			else:
				if a.soul_harvest_every != b.soul_harvest_every:
					rows.append(_row(&"soul_trigger", _fewer_is_better(b.soul_harvest_every, a.soul_harvest_every),
						LocText.tr_format("Triggers after {after} kills instead of {before}",
						{"before": b.soul_harvest_every, "after": a.soul_harvest_every}),
						b.soul_harvest_every, a.soul_harvest_every, true))
				if not is_equal_approx(a.soul_speed_mult, b.soul_speed_mult):
					rows.append(_row(&"soul_speed", _more_is_better(b.soul_speed_mult, a.soul_speed_mult),
						LocText.tr_format("Harvest walking speed: +{before}% -> +{after}%", {
							"before": percent_text((b.soul_speed_mult - 1.0) * 100.0),
							"after": percent_text((a.soul_speed_mult - 1.0) * 100.0)}), b.soul_speed_mult, a.soul_speed_mult))
				if not is_equal_approx(a.soul_seconds, b.soul_seconds):
					var pair := pair_text(b.soul_seconds, a.soul_seconds, 0, 2)
					rows.append(_row(&"soul_seconds", _more_is_better(b.soul_seconds, a.soul_seconds),
						LocText.tr_format("Harvest duration: {before} -> {after}", {
							"before": LocText.tr_format("{value}s", {"value": pair[0]}),
							"after": LocText.tr_format("{value}s", {"value": pair[1]})}), b.soul_seconds, a.soul_seconds))
		&"hot":
			if b.hot_barrel_every <= 0:
				rows.append(_row(&"hot_trigger", CONDITION,
					LocText.tr_format("Every {count} trigger pulls", {"count": a.hot_barrel_every}), 0, a.hot_barrel_every))
				rows.append(_row(&"hot_damage", GOOD, LocText.tr_format("One hot salvo: +{percent}% total damage",
					{"percent": percent_text((a.hot_damage_mult - 1.0) * 100.0)}), 1.0, a.hot_damage_mult, true))
				if a.projectile_speed > 0.0 and a.hot_projectile_speed > a.projectile_speed:
					rows.append(_row(&"hot_speed", GOOD, LocText.tr_format("+{percent}% bullet speed, same range",
						{"percent": percent_text((a.hot_projectile_speed / a.projectile_speed - 1.0) * 100.0)}),
						a.projectile_speed, a.hot_projectile_speed))
			else:
				if a.hot_barrel_every != b.hot_barrel_every:
					rows.append(_row(&"hot_trigger", _fewer_is_better(b.hot_barrel_every, a.hot_barrel_every),
						LocText.tr_format("Hot salvo every {after} trigger pulls instead of {before}",
						{"before": b.hot_barrel_every, "after": a.hot_barrel_every}), b.hot_barrel_every, a.hot_barrel_every, true))
				if not is_equal_approx(a.hot_damage_mult, b.hot_damage_mult):
					rows.append(_row(&"hot_damage", _more_is_better(b.hot_damage_mult, a.hot_damage_mult),
						LocText.tr_format("Hot salvo damage: +{before}% -> +{after}%", {
							"before": percent_text((b.hot_damage_mult - 1.0) * 100.0),
							"after": percent_text((a.hot_damage_mult - 1.0) * 100.0)}), b.hot_damage_mult, a.hot_damage_mult))
				if not is_equal_approx(a.hot_projectile_speed, b.hot_projectile_speed):
					rows.append(_speed_pair_row(&"hot_speed", b.hot_projectile_speed, a.hot_projectile_speed))
		&"steady", &"powder", &"backpedal", &"shrapnel", &"blood_path", &"harvest":
			rows.append_array(_skill_expansion_rows(group, b, a))
		&"projectiles":
			var gained := a.projectile_count - b.projectile_count
			var pellets := weapon != null and weapon.projectiles > 1
			var key := "+{count} pellets per shot" if pellets else "+{count} bullets per shot"
			if gained < 0:
				key = "{count} pellets per shot" if pellets else "{count} bullets per shot"
			rows.append(_row(&"projectiles", GOOD if gained > 0 else BAD, LocText.tr_format(key, {"count": gained}),
				b.projectile_count, a.projectile_count, gained > 0))
			if weapon != null and weapon.share_damage_across_projectiles:
				(context["consumed"] as Dictionary)["damage"] = true
				var volley_before := b.damage * float(b.projectile_count)
				var volley_after := a.damage * float(a.projectile_count)
				if is_equal_approx(volley_before, volley_after):
					var same := "Same total damage, shared by {count} pellets" if pellets \
						else "Same total damage, shared by {count} bullets"
					rows.append(_row(&"volley", CONDITION, LocText.tr_format(same, {"count": a.projectile_count}),
						volley_before, volley_after))
				elif volley_before > 0.0:
					rows.append(_relative_row(&"volley", volley_before, volley_after,
						"+{percent}% total volley damage", "-{percent}% total volley damage", false))
				if not is_equal_approx(a.damage, b.damage):
					# Shown per-hit numbers include an unconditional trait factor
					# (WeaponStats.shown_damage; equal to `damage` without one).
					var pair := pair_text(b.shown_damage(), a.shown_damage(), 1, 2)
					var each := "{before} -> {after} damage per pellet" if pellets else "{before} -> {after} damage per bullet"
					rows.append(_row(&"damage", BAD if a.damage < b.damage else GOOD,
						LocText.tr_format(each, {"before": pair[0], "after": pair[1]}), b.shown_damage(), a.shown_damage()))
		&"interval":
			if b.interval > 0.0 and a.interval > 0.0:
				var gain := (b.interval / a.interval - 1.0) * 100.0
				var source := "+{percent}% attack rate" if gain > 0.0 else "-{percent}% attack rate"
				rows.append(_row(&"attack_rate", GOOD if gain > 0.0 else BAD,
					LocText.tr_format(source, {"percent": percent_text(gain)}), b.interval, a.interval, gain > 0.0))
			var pair := pair_text(b.interval, a.interval, 1, 3)
			rows.append(_row(&"interval", NEUTRAL, LocText.tr_format("{before}s -> {after}s between attacks",
				{"before": pair[0], "after": pair[1]}), b.interval, a.interval))
		&"damage":
			rows.append(_relative_row(&"damage_percent", b.damage, a.damage, "+{percent}% damage", "-{percent}% damage", true))
			var pair := pair_text(b.shown_damage(), a.shown_damage(), 1, 2)
			rows.append(_row(&"damage", NEUTRAL, LocText.tr_format("{before} -> {after} per hit",
				{"before": pair[0], "after": pair[1]}), b.shown_damage(), a.shown_damage()))
		&"crit":
			var points := (a.crit_chance - b.crit_chance) * 100.0
			var crit_source := "+{points}% critical hit chance" if points > 0.0 else "-{points}% critical hit chance"
			rows.append(_row(&"crit", GOOD if points > 0.0 else BAD, LocText.tr_format(crit_source,
				{"points": percent_text(points)}), b.crit_chance, a.crit_chance, points > 0.0))
			rows.append(_row(&"crit_detail", NEUTRAL, LocText.tr_format("{before}% -> {after}% chance; critical hits deal +{bonus}% damage", {
				"before": percent_text(b.crit_chance * 100.0), "after": percent_text(a.crit_chance * 100.0),
				"bonus": percent_text((a.crit_multiplier - 1.0) * 100.0)}), b.crit_chance, a.crit_chance))
		&"pierce":
			if a.pierce != b.pierce:
				rows.append(_row(&"pierce", _more_is_better(b.pierce, a.pierce),
					LocText.tr_format("Pierce +{count}: hits up to {total} enemies in a line",
					{"count": a.pierce - b.pierce, "total": a.pierce + 1}), b.pierce, a.pierce, a.pierce > b.pierce))
			if b.pierce <= 0 and a.pierce > 0:
				rows.append(_row(&"pierce_keep", CONDITION, LocText.tr_format("Keeps {percent}% damage after each pierce",
					{"percent": percent_text(a.pierce_damage_keep * 100.0)}), b.pierce_damage_keep, a.pierce_damage_keep))
				if weapon != null and weapon.max_ricochets > 0:
					rows.append(_row(&"pierce_order", CONDITION, LocText.translate("Every pierce is used before any ricochet")))
			elif not is_equal_approx(a.pierce_damage_keep, b.pierce_damage_keep):
				rows.append(_row(&"pierce_keep", _more_is_better(b.pierce_damage_keep, a.pierce_damage_keep),
					LocText.tr_format("Damage kept per pierce: {before}% -> {after}%", {
						"before": percent_text(b.pierce_damage_keep * 100.0),
						"after": percent_text(a.pierce_damage_keep * 100.0)}), b.pierce_damage_keep, a.pierce_damage_keep,
					a.pierce == b.pierce))
		&"ricochet":
			if b.ricochet <= 0:
				rows.append(_row(&"ricochet", GOOD, LocText.tr_format("Ricochet +{count}: bounces to a new enemy within {distance}", {
					"count": a.ricochet, "distance": metres_text(a.ricochet_range)}), b.ricochet, a.ricochet, true))
				rows.append(_row(&"ricochet_rule", CONDITION, LocText.tr_format("After every pierce is used; keeps {percent}% damage per bounce",
					{"percent": percent_text(a.ricochet_damage_keep * 100.0)})))
			else:
				rows.append(_row(&"ricochet", _more_is_better(b.ricochet, a.ricochet),
					LocText.tr_format("Ricochet +{count}: up to {total} bounces", {"count": a.ricochet - b.ricochet,
					"total": a.ricochet}), b.ricochet, a.ricochet, true))
		&"execute":
			if b.execute_threshold <= 0.0 or b.execute_damage_mult <= 1.0:
				rows.append(_row(&"execute", GOOD, LocText.tr_format("+{percent}% damage to enemies below {threshold}% health", {
					"percent": percent_text((a.execute_damage_mult - 1.0) * 100.0),
					"threshold": percent_text(a.execute_threshold * 100.0)}), b.execute_damage_mult, a.execute_damage_mult, true))
				rows.append(_row(&"execute_rule", CONDITION, LocText.translate("Never an instant kill")))
			else:
				if not is_equal_approx(a.execute_damage_mult, b.execute_damage_mult):
					rows.append(_row(&"execute", _more_is_better(b.execute_damage_mult, a.execute_damage_mult),
						LocText.tr_format("Wounded bonus: +{before}% -> +{after}% damage", {
							"before": percent_text((b.execute_damage_mult - 1.0) * 100.0),
							"after": percent_text((a.execute_damage_mult - 1.0) * 100.0)}),
						b.execute_damage_mult, a.execute_damage_mult, true))
				if not is_equal_approx(a.execute_threshold, b.execute_threshold):
					rows.append(_row(&"execute_threshold", _more_is_better(b.execute_threshold, a.execute_threshold),
						LocText.tr_format("Counts as wounded below {before}% -> {after}% health", {
							"before": percent_text(b.execute_threshold * 100.0),
							"after": percent_text(a.execute_threshold * 100.0)}), b.execute_threshold, a.execute_threshold))
		&"impact":
			var new_impact := b.impact_damage <= 0.0 and a.impact_damage > 0.0
			if not is_equal_approx(a.knockback, b.knockback):
				var shove := pair_text(b.knockback, a.knockback, 1, 1)
				var gain := LocText.format_number(absf(a.knockback - b.knockback), 1, 2)
				if new_impact:
					rows.append(_row(&"knockback", GOOD, LocText.tr_format("Shoves survivors back: +{value} knockback",
						{"value": gain}), b.knockback, a.knockback, true))
				else:
					rows.append(_row(&"knockback", _more_is_better(b.knockback, a.knockback),
						LocText.tr_format("Knockback {before} -> {after}", {"before": shove[0], "after": shove[1]}),
						b.knockback, a.knockback, true))
			if new_impact:
				rows.append(_row(&"impact", GOOD, LocText.tr_format("A shoved enemy deals {damage} damage to the first enemy it hits",
					{"damage": LocText.format_number(a.impact_damage, 1, 2)}), 0.0, a.impact_damage))
				rows.append(_row(&"impact_limit", CONDITION, LocText.tr_format("At most {count} impacts per shot",
					{"count": ImpactContextScript.MAX_PROCS})))
			elif not is_equal_approx(a.impact_damage, b.impact_damage):
				var pair := pair_text(b.impact_damage, a.impact_damage, 1, 2)
				rows.append(_row(&"impact", _more_is_better(b.impact_damage, a.impact_damage),
					LocText.tr_format("Impact damage {before} -> {after}", {"before": pair[0], "after": pair[1]}),
					b.impact_damage, a.impact_damage))
		&"spread":
			if b.spread_degrees > 0.0:
				var narrower := (1.0 - a.spread_degrees / b.spread_degrees) * 100.0
				var spread_source := "{percent}% tighter spread: more pellets on one target" if narrower > 0.0 \
					else "{percent}% wider spread"
				rows.append(_row(&"spread", GOOD if narrower > 0.0 else BAD, LocText.tr_format(spread_source,
					{"percent": percent_text(narrower)}), b.spread_degrees, a.spread_degrees, true))
			var pair := pair_text(b.spread_degrees, a.spread_degrees, 0, 1)
			rows.append(_row(&"spread_degrees", NEUTRAL, LocText.tr_format("{before} -> {after}", {
				"before": LocText.tr_format("{value} deg", {"value": pair[0]}),
				"after": LocText.tr_format("{value} deg", {"value": pair[1]})}), b.spread_degrees, a.spread_degrees))
		&"range":
			rows.append_array(_distance_rows(&"range", b.projectile_range, a.projectile_range, "+{distance} range",
				"-{distance} range"))
		&"speed":
			rows.append(_speed_pair_row(&"speed", b.projectile_speed, a.projectile_speed))
		&"double":
			var points := (a.double_blast_chance - b.double_blast_chance) * 100.0
			rows.append(_row(&"double_blast", GOOD if points > 0.0 else BAD,
				LocText.tr_format("+{points}% chance of a follow-up volley", {"points": percent_text(points)}),
				b.double_blast_chance, a.double_blast_chance, true))
			if b.double_blast_chance <= 0.0:
				rows.append(_row(&"double_rule", CONDITION, LocText.tr_format("The follow-up fires {percent}% of the pellets",
					{"percent": percent_text(a.double_blast_pellet_fraction * 100.0)})))
			else:
				rows.append(_row(&"double_detail", NEUTRAL, LocText.tr_format("{before}% -> {after}% chance", {
					"before": percent_text(b.double_blast_chance * 100.0),
					"after": percent_text(a.double_blast_chance * 100.0)}), b.double_blast_chance, a.double_blast_chance))
		&"reach":
			rows.append_array(_distance_rows(&"reach", b.melee_reach, a.melee_reach, "+{distance} reach", "-{distance} reach"))
		&"arc":
			var gained := a.arc_degrees - b.arc_degrees
			var arc_source := "+{angle} wider sweep" if gained > 0.0 else "-{angle} narrower sweep"
			rows.append(_row(&"arc", GOOD if gained > 0.0 else BAD, LocText.tr_format(arc_source, {
				"angle": LocText.tr_format("{value} deg", {"value": LocText.format_number(absf(gained), 0, 1)})}),
				b.arc_degrees, a.arc_degrees, true))
			var pair := pair_text(b.arc_degrees, a.arc_degrees, 0, 1)
			rows.append(_row(&"arc_degrees", NEUTRAL, LocText.tr_format("{before} -> {after}", {
				"before": LocText.tr_format("{value} deg", {"value": pair[0]}),
				"after": LocText.tr_format("{value} deg", {"value": pair[1]})}), b.arc_degrees, a.arc_degrees))
		&"bleed":
			if b.bleed_stacks <= 0 and a.bleed_stacks > 0:
				rows.append(_row(&"bleed", GOOD, LocText.tr_format("Survivors bleed {percent}% of the hit over {seconds}", {
					"percent": percent_text(a.bleed_fraction * 100.0), "seconds": seconds_text(a.bleed_duration, 0)}),
					0.0, a.bleed_fraction, true))
				rows.append(_row(&"bleed_stacks", CONDITION, LocText.tr_format("Bleed stack limit: {count}",
					{"count": a.bleed_stacks}), 0, a.bleed_stacks))
				if a.bleed_spread_targets > 0:
					rows.append(_row(&"bleed_spread", GOOD, LocText.tr_format(
						"A bleeding kill passes its remaining bleed to nearby enemies (up to {count}, within {distance})",
						{"count": a.bleed_spread_targets, "distance": metres_text(a.bleed_spread_radius)}), 0, a.bleed_spread_targets))
			else:
				if a.bleed_stacks != b.bleed_stacks:
					rows.append(_row(&"bleed_stacks", _more_is_better(b.bleed_stacks, a.bleed_stacks),
						LocText.tr_format("Bleed stack limit: {before} -> {after}", {"before": b.bleed_stacks,
						"after": a.bleed_stacks}), b.bleed_stacks, a.bleed_stacks, true))
				if not is_equal_approx(a.bleed_fraction, b.bleed_fraction):
					rows.append(_row(&"bleed", _more_is_better(b.bleed_fraction, a.bleed_fraction),
						LocText.tr_format("Bleed per stack: {before}% -> {after}% of the hit", {
							"before": percent_text(b.bleed_fraction * 100.0),
							"after": percent_text(a.bleed_fraction * 100.0)}), b.bleed_fraction, a.bleed_fraction))
				if a.bleed_spread_targets != b.bleed_spread_targets:
					rows.append(_row(&"bleed_spread", _more_is_better(b.bleed_spread_targets, a.bleed_spread_targets),
						LocText.tr_format("A bleeding kill passes its bleed to up to {after} enemies (was {before})", {
							"before": b.bleed_spread_targets, "after": a.bleed_spread_targets}),
						b.bleed_spread_targets, a.bleed_spread_targets))
		&"whirlwind":
			if b.whirlwind_every <= 0:
				rows.append(_row(&"whirlwind", GOOD, LocText.tr_format("Every {count} swings, one swing hits all around you",
					{"count": a.whirlwind_every}), 0, a.whirlwind_every, true))
			else:
				rows.append(_row(&"whirlwind", _fewer_is_better(b.whirlwind_every, a.whirlwind_every),
					LocText.tr_format("Whirlwind every {after} swings instead of {before}", {"before": b.whirlwind_every,
					"after": a.whirlwind_every}), b.whirlwind_every, a.whirlwind_every, true))
		&"dash":
			if b.dash_cooldown <= 0.0 and a.dash_cooldown > 0.0:
				rows.append(_row(&"dash", GOOD, LocText.tr_format("Unlocks Sand Step: a {distance} dash every {seconds}", {
					"distance": metres_text(a.dash_distance), "seconds": seconds_text(a.dash_cooldown, 0)}),
					0.0, a.dash_cooldown, true))
			else:
				if not is_equal_approx(a.dash_cooldown, b.dash_cooldown):
					var faster := b.dash_cooldown - a.dash_cooldown
					var cooldown_source := "Sand Step recharges {seconds} faster" if faster > 0.0 \
						else "Sand Step recharges {seconds} slower"
					rows.append(_row(&"dash_cooldown", GOOD if faster > 0.0 else BAD, LocText.tr_format(cooldown_source,
						{"seconds": seconds_text(absf(faster), 0)}), b.dash_cooldown, a.dash_cooldown, true))
					var pair := pair_text(b.dash_cooldown, a.dash_cooldown, 1, 2)
					rows.append(_row(&"dash_cooldown_pair", NEUTRAL, LocText.tr_format("Cooldown {before}s -> {after}s",
						{"before": pair[0], "after": pair[1]}), b.dash_cooldown, a.dash_cooldown))
				if not is_equal_approx(a.dash_distance, b.dash_distance):
					rows.append_array(_distance_rows(&"dash_distance", b.dash_distance, a.dash_distance,
						"+{distance} Sand Step distance", "-{distance} Sand Step distance"))
	return rows


static func _skill_expansion_rows(group: StringName, b: WeaponStats, a: WeaponStats) -> Array:
	# The six Character Skill Expansion cards (see WHAT A ROW SAYS). Every
	# number comes from the before/after stats or the shared rule constants.
	var rows: Array = []
	match group:
		&"steady":
			if b.steady_hand_bonus <= 0.0:
				rows.append(_row(&"steady", GOOD, LocText.tr_format("Stand still {seconds}: next shot +{percent}% damage", {
					"seconds": seconds_text(WeaponStats.STEADY_CHARGE_SECONDS, 0),
					"percent": percent_text(a.steady_hand_bonus * 100.0)}), 0.0, a.steady_hand_bonus, true))
				rows.append(_row(&"steady_rule", CONDITION, LocText.translate("Moving or dashing cancels the charge")))
				rows.append(_row(&"steady_stack", NEUTRAL,
					LocText.translate("Adds to a Hot Barrel salvo; no guaranteed critical hit")))
			else:
				rows.append(_row(&"steady", _more_is_better(b.steady_hand_bonus, a.steady_hand_bonus),
					LocText.tr_format("Steady shot: +{before}% -> +{after}% damage", {
						"before": percent_text(b.steady_hand_bonus * 100.0),
						"after": percent_text(a.steady_hand_bonus * 100.0)}), b.steady_hand_bonus, a.steady_hand_bonus, true))
		&"powder":
			if b.powder_mark_fraction <= 0.0:
				rows.append(_row(&"powder_trigger", CONDITION,
					LocText.tr_format("{count} hits from different shots mark an enemy for {seconds}", {
						"count": PowderMarksScript.MARK_HITS, "seconds": seconds_text(PowderMarksScript.MARK_SECONDS, 0)})))
				rows.append(_row(&"powder", GOOD, LocText.tr_format("Marked enemy killed: explosion for {percent}% of shot damage",
					{"percent": percent_text(a.powder_mark_fraction * 100.0)}), 0.0, a.powder_mark_fraction, true))
				rows.append(_row(&"powder_radius", NEUTRAL, LocText.tr_format("{damage} damage within {distance}", {
					"damage": LocText.format_number(a.powder_mark_fraction * a.reference_volley(), 1, 2),
					"distance": metres_text(a.powder_mark_radius)}), 0.0, a.powder_mark_radius))
			else:
				if not is_equal_approx(a.powder_mark_fraction, b.powder_mark_fraction):
					rows.append(_row(&"powder", _more_is_better(b.powder_mark_fraction, a.powder_mark_fraction),
						LocText.tr_format("Explosion: {before}% -> {after}% of shot damage", {
							"before": percent_text(b.powder_mark_fraction * 100.0),
							"after": percent_text(a.powder_mark_fraction * 100.0)}),
						b.powder_mark_fraction, a.powder_mark_fraction, true))
				if not is_equal_approx(a.powder_mark_radius, b.powder_mark_radius):
					rows.append(_row(&"powder_radius", _more_is_better(b.powder_mark_radius, a.powder_mark_radius),
						LocText.tr_format("Explosion radius: {before} -> {after}", {
							"before": metres_text(b.powder_mark_radius), "after": metres_text(a.powder_mark_radius)}),
						b.powder_mark_radius, a.powder_mark_radius))
		&"backpedal":
			if b.backpedal_speed_bonus <= 0.0:
				rows.append(_row(&"backpedal", GOOD,
					LocText.tr_format("Shoot while backing away: +{percent}% walking speed for {seconds}", {
						"percent": percent_text(a.backpedal_speed_bonus * 100.0),
						"seconds": seconds_text(WeaponStats.BACKPEDAL_SECONDS, 1)}), 0.0, a.backpedal_speed_bonus, true))
				rows.append(_row(&"backpedal_rule", CONDITION,
					LocText.tr_format("Backing away: moving within {angle} of the opposite of your aim; walking forward ends it", {
						"angle": LocText.tr_format("{value} deg", {"value": roundi(WeaponStats.BACKPEDAL_MAX_ANGLE)})})))
				rows.append(_row(&"backpedal_lock", NEUTRAL, LocText.tr_format("At most once every {seconds}; no dodge or invulnerability",
					{"seconds": seconds_text(WeaponStats.BACKPEDAL_LOCK_SECONDS, 1)})))
			else:
				rows.append(_row(&"backpedal", _more_is_better(b.backpedal_speed_bonus, a.backpedal_speed_bonus),
					LocText.tr_format("Backpedal walking speed: +{before}% -> +{after}%", {
						"before": percent_text(b.backpedal_speed_bonus * 100.0),
						"after": percent_text(a.backpedal_speed_bonus * 100.0)}), b.backpedal_speed_bonus, a.backpedal_speed_bonus, true))
		&"shrapnel":
			if b.shrapnel_count <= 0 or b.shrapnel_fraction <= 0.0:
				rows.append(_row(&"shrapnel", GOOD, LocText.tr_format("{count} ground shards: together up to +{percent}% volley damage", {
					"count": a.shrapnel_count, "percent": percent_text(a.shrapnel_fraction * 100.0)}),
					0.0, a.shrapnel_fraction, true))
				var share := a.shrapnel_fraction * a.reference_volley() / float(maxi(1, a.shrapnel_count))
				rows.append(_row(&"shrapnel_detail", NEUTRAL, LocText.tr_format("{damage} damage per shard; each hits one enemy once",
					{"damage": LocText.format_number(share, 1, 2)}), 0.0, share))
				rows.append(_row(&"shrapnel_rule", CONDITION, LocText.tr_format("Left at a pellet's first hit or range end; lasts {seconds}",
					{"seconds": seconds_text(ShrapnelFieldScript.LIFETIME, 1)})))
			else:
				if a.shrapnel_count != b.shrapnel_count:
					rows.append(_row(&"shrapnel_count", _more_is_better(b.shrapnel_count, a.shrapnel_count),
						LocText.tr_format("Shards per shot: {before} -> {after}", {"before": b.shrapnel_count,
						"after": a.shrapnel_count}), b.shrapnel_count, a.shrapnel_count, true))
				if not is_equal_approx(a.shrapnel_fraction, b.shrapnel_fraction):
					rows.append(_row(&"shrapnel", _more_is_better(b.shrapnel_fraction, a.shrapnel_fraction),
						LocText.tr_format("Shared shard damage: +{before}% -> +{after}% of the volley", {
							"before": percent_text(b.shrapnel_fraction * 100.0),
							"after": percent_text(a.shrapnel_fraction * 100.0)}), b.shrapnel_fraction, a.shrapnel_fraction, true))
		&"blood_path":
			if b.blood_path_seconds <= 0.0:
				rows.append(_row(&"blood_path_trigger", CONDITION,
					LocText.translate("Sand Step past an enemy that is already bleeding")))
				rows.append(_row(&"blood_path", GOOD, LocText.tr_format("Bleed +{seconds} and a damaging trail for the rest of the dash",
					{"seconds": seconds_text(a.blood_path_seconds, 0)}), 0.0, a.blood_path_seconds, true))
				rows.append(_row(&"blood_path_damage", NEUTRAL,
					LocText.tr_format("Trail: {percent}% of a scythe hit ({damage}), once per enemy and dash", {
						"percent": percent_text(a.blood_path_fraction * 100.0),
						"damage": LocText.format_number(a.blood_path_fraction * a.reference_volley(), 1, 2)}),
					0.0, a.blood_path_fraction))
				rows.append(_row(&"blood_path_limit", CONDITION,
					LocText.tr_format("Bleed lasts at most {seconds} longer than normal; no new bleed",
					{"seconds": seconds_text(BloodTrailScript.MAX_EXTRA_SECONDS, 0)})))
			else:
				if not is_equal_approx(a.blood_path_seconds, b.blood_path_seconds):
					rows.append(_row(&"blood_path", _more_is_better(b.blood_path_seconds, a.blood_path_seconds),
						LocText.tr_format("Bleed extension: +{before} -> +{after}", {
							"before": seconds_text(b.blood_path_seconds, 0), "after": seconds_text(a.blood_path_seconds, 0)}),
						b.blood_path_seconds, a.blood_path_seconds, true))
				if not is_equal_approx(a.blood_path_fraction, b.blood_path_fraction):
					rows.append(_row(&"blood_path_damage", _more_is_better(b.blood_path_fraction, a.blood_path_fraction),
						LocText.tr_format("Trail damage: {before}% -> {after}% of a scythe hit", {
							"before": percent_text(b.blood_path_fraction * 100.0),
							"after": percent_text(a.blood_path_fraction * 100.0)}), b.blood_path_fraction, a.blood_path_fraction))
		&"harvest":
			if b.harvest_swing_bonus <= 0.0:
				rows.append(_row(&"harvest_trigger", CONDITION, LocText.tr_format("Hit {count} enemies with one swing",
					{"count": WeaponStats.HARVEST_MIN_TARGETS})))
				rows.append(_row(&"harvest", GOOD, LocText.tr_format("Next swing: +{percent}% damage",
					{"percent": percent_text(a.harvest_swing_bonus * 100.0)}), 0.0, a.harvest_swing_bonus, true))
				rows.append(_row(&"harvest_rule", NEUTRAL,
					LocText.translate("One stored charge, used by the next swing even on a miss; bleed unchanged")))
			else:
				rows.append(_row(&"harvest", _more_is_better(b.harvest_swing_bonus, a.harvest_swing_bonus),
					LocText.tr_format("Empowered swing: +{before}% -> +{after}% damage", {
						"before": percent_text(b.harvest_swing_bonus * 100.0),
						"after": percent_text(a.harvest_swing_bonus * 100.0)}), b.harvest_swing_bonus, a.harvest_swing_bonus, true))
	return rows


# ---------------------------------------------------------------- helpers --

static func _row(key: StringName, tone: StringName, text: String, before: Variant = null, after: Variant = null,
		primary: bool = false) -> Dictionary:
	return {"key": key, "tone": tone, "text": text, "primary": primary,
		"before": float(before) if before != null else NAN, "after": float(after) if after != null else NAN}


static func _relative_row(key: StringName, before: float, after: float, up_source: String, down_source: String,
		primary: bool) -> Dictionary:
	if before <= 0.0:
		return _row(key, NEUTRAL, LocText.tr_format("{before} -> {after}", {
			"before": LocText.format_number(before, 1, 2), "after": LocText.format_number(after, 1, 2)}), before, after)
	var change := (after / before - 1.0) * 100.0
	return _row(key, GOOD if change > 0.0 else BAD, LocText.tr_format(up_source if change > 0.0 else down_source,
		{"percent": percent_text(change)}), before, after, primary)


static func _distance_rows(key: StringName, before: float, after: float, up_source: String, down_source: String) -> Array:
	var gained := after - before
	var rows: Array = []
	rows.append(_row(key, GOOD if gained > 0.0 else BAD, LocText.tr_format(up_source if gained > 0.0 else down_source,
		{"distance": metres_text(absf(gained))}), before, after, true))
	var pair := pair_text(before, after, 1, 2)
	rows.append(_row(StringName(String(key) + "_pair"), NEUTRAL, LocText.tr_format("{before} -> {after}", {
		"before": LocText.tr_format("{value} m", {"value": pair[0]}),
		"after": LocText.tr_format("{value} m", {"value": pair[1]})}), before, after))
	return rows


static func _speed_pair_row(key: StringName, before: float, after: float) -> Dictionary:
	if before <= 0.0:
		return _row(key, GOOD, LocText.tr_format("{before} -> {after}", {
			"before": LocText.tr_format("{value}/s", {"value": LocText.format_number(before, 0, 1)}),
			"after": LocText.tr_format("{value}/s", {"value": LocText.format_number(after, 0, 1)})}), before, after)
	return _relative_row(key, before, after, "+{percent}% bullet speed", "-{percent}% bullet speed", true)


static func _generic(field: String, b: WeaponStats, a: WeaponStats) -> Dictionary:
	# The pre-existing technical line, for a field no group explains yet.
	var kind := "f2"
	for entry in WeaponStats.DISPLAY:
		if String(entry[0]) == field:
			kind = String(entry[2])
	var before := b.get_field_value(field)
	var after := a.get_field_value(field)
	var row := _row(StringName(field), NEUTRAL, LocText.tr_format("{stat}: {before} -> {after}", {
		"stat": LocText.msg(WeaponStats.display_label(field)),
		"before": WeaponStats.format_value(field, kind, before),
		"after": WeaponStats.format_value(field, kind, after)}), before, after)
	# Marked so tests can prove no shipped card falls back to this line.
	row["generic"] = true
	return row


static func _more_is_better(before: float, after: float) -> StringName:
	return GOOD if after > before else BAD


static func _fewer_is_better(before: float, after: float) -> StringName:
	# "every N kills/shots/swings": a smaller N procs more often.
	return GOOD if after < before else BAD


static func percent_text(value: float) -> String:
	# Unsigned percentage number (the sign lives in the message). See header.
	var magnitude := absf(value)
	var decimals := 0 if magnitude >= 9.95 else (1 if magnitude >= 0.95 else 2)
	var text := LocText.format_number(magnitude, 0, decimals)
	while magnitude > 0.0 and _is_zero_text(text) and decimals < 4:
		decimals += 1
		text = LocText.format_number(magnitude, 0, decimals)
	if magnitude > 0.0 and _is_zero_text(text):
		return "<" + LocText.format_number(0.0001, 0, 4)
	return text


static func _is_zero_text(text: String) -> bool:
	for character in text:
		if character != "0" and character != "." and character != ",":
			return false
	return true


static func pair_text(before: float, after: float, min_decimals: int, max_decimals: int) -> PackedStringArray:
	# Two numbers with enough precision to differ when they really differ.
	var decimals := max_decimals
	var first := LocText.format_number(before, min_decimals, decimals)
	var second := LocText.format_number(after, min_decimals, decimals)
	while first == second and not is_equal_approx(before, after) and decimals < 4:
		decimals += 1
		first = LocText.format_number(before, min_decimals, decimals)
		second = LocText.format_number(after, min_decimals, decimals)
	return PackedStringArray([first, second])


static func metres_text(value: float) -> String:
	return LocText.tr_format("{value} m", {"value": LocText.format_number(value, 1, 2)})


static func seconds_text(value: float, min_decimals: int = 0) -> String:
	return LocText.tr_format("{value}s", {"value": LocText.format_number(value, min_decimals, 2)})
