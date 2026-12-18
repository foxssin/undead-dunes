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
	1: "insight.insight_1_follow_lost_tracks",
	2: "insight.insight_2_open_memory_cache",
	3: "insight.insight_3_wake_echo_shrine",
}
# Unavailable reasons (UpgradeState reason codes) -> source message.
const REASONS := {
	&"maxed": "card.already_at_its_highest_rank",
	&"build_full": "card.build_full_only_ranks_of",
	&"prerequisite": "card.needs_another_skill_first",
	&"no_effect": "card.no_effect_at_current_limits",
	&"mode_excluded": "card.not_available_in_this_mode",
	&"pool_not_exhausted": "card.available_once_your_build_is",
	&"source_required": "insight.only_from_boss_or_cistern",
	&"insight_maxed": "insight.insight_is_already_at_its",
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
			"artwork": null, "rows": [_row(&"unavailable", UNAVAILABLE, LocText.translate("card.not_available"))]}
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
		"badge": LocText.translate("card.new") if rank <= 0 else "",
		"current_rank": rank,
		"next_rank": rank + 1,
		"max_rank": 0 if definition.is_uncapped() else definition.max_rank,
		"enabled": reason == UpgradeState.OK_REASON,
		"reason": reason,
		"artwork": definition.artwork,
	}
	if definition.is_uncapped():
		view["rank"] = LocText.tr_format("card.next_rank_rank", {"rank": rank + 1})
	elif rank >= definition.max_rank:
		view["rank"] = LocText.translate("card.max")
	else:
		view["rank"] = LocText.tr_format("card.next_rank_rank_max", {"rank": rank + 1, "max": definition.max_rank})
	var rows: Array = []
	if reason != UpgradeState.OK_REASON:
		rows.append(_row(&"unavailable", UNAVAILABLE, LocText.translate(String(REASONS.get(reason, "card.not_available")))))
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
		"badge": LocText.translate("insight.insight"),
		"current_rank": rank,
		"next_rank": mini(rank + 1, InsightState.MAX_RANK),
		"max_rank": InsightState.MAX_RANK,
		"enabled": reason == UpgradeState.OK_REASON,
		"reason": reason,
		"artwork": definition.artwork,
		"insight": true,
	}
	if rank >= InsightState.MAX_RANK:
		view["rank"] = LocText.translate("card.max")
	else:
		view["rank"] = LocText.tr_format("insight.insight_rank_rank_max", {"rank": rank + 1, "max": InsightState.MAX_RANK})
	var rows: Array = []
	if reason != UpgradeState.OK_REASON:
		rows.append(_row(&"unavailable", UNAVAILABLE, LocText.translate(String(REASONS.get(reason, "card.not_available")))))
	var stage := String(INSIGHT_STAGES.get(rank + 1, ""))
	if not stage.is_empty():
		rows.append(_row(&"insight", GOOD, LocText.translate(stage), rank, rank + 1, true))
	rows.append(_row(&"insight_separate", NEUTRAL, LocText.translate("insight.separate_insight_rank_no_skill")))
	rows.append(_row(&"insight_cost", CONDITION, LocText.translate("insight.takes_this_chests_level_up")))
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
		"badge": LocText.translate("card.new") if rank <= 0 else "",
		"current_rank": rank,
		"next_rank": rank + 1,
		"max_rank": definition.max_rank,
		"enabled": reason == UpgradeState.OK_REASON,
		"reason": reason,
		"artwork": definition.artwork,
		"passive": definition.passive_id,
	}
	view["rank"] = LocText.translate("card.max") if rank >= definition.max_rank \
		else LocText.tr_format("card.next_rank_rank_max", {"rank": rank + 1, "max": definition.max_rank})
	var rows: Array = []
	if reason != UpgradeState.OK_REASON:
		rows.append(_row(&"unavailable", UNAVAILABLE, LocText.translate(String(REASONS.get(reason, "card.not_available")))))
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
			rows.append(_row(&"warden_radius", GOOD, LocText.tr_format("shared.wider_orbit_before_m_after",
				{"before": radii[0], "after": radii[1]}), before.radius, after.radius, true))
		2:
			rows.append(_row(&"warden_blades", GOOD, LocText.tr_format("shared.blades_before_after",
				{"before": int(before.blades), "after": int(after.blades)}), before.blades, after.blades, true))
			var damages := pair_text(float(before.damage), float(after.damage), 0, 2)
			rows.append(_row(&"warden_damage", BAD, LocText.tr_format("shared.damage_per_blade_hit_before",
				{"before": damages[0], "after": damages[1]}), before.damage, after.damage))
			rows.append(_row(&"warden_lockout", CONDITION, LocText.tr_format("shared.each_enemy_is_still_cut",
				{"seconds": seconds_text(WardenRules.HIT_COOLDOWN, 1)})))
		3:
			rows.append(_row(&"warden_pulse", GOOD, LocText.tr_format("shared.warding_pulse_after_hits_blade",
				{"hits": WardenRules.PULSE_HITS, "targets": WardenRules.PULSE_TARGETS}), 0, 1, true))
			rows.append(_row(&"warden_pulse_limit", CONDITION, LocText.tr_format("shared.at_most_once_every_seconds",
				{"seconds": seconds_text(WardenRules.PULSE_COOLDOWN)})))
	rows.append(_row(&"warden_parity", NEUTRAL, LocText.translate("shared.same_for_every_character_weapon")))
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
			rows.append(_row(&"sentinel_range", GOOD, LocText.tr_format("shared.range_before_m_after_m",
				{"before": ranges[0], "after": ranges[1]}), before["range"], after["range"], true))
		2:
			rows.append(_row(&"sentinel_interval", GOOD, LocText.tr_format("shared.shared_cadence_one_tick_every",
				{"before": seconds_text(float(before["interval"]), 1), "after": seconds_text(float(after["interval"]), 1)}),
				before["interval"], after["interval"], true))
		3:
			rows.append(_row(&"sentinel_shots", GOOD, LocText.tr_format("shared.shots_per_tick_before_after",
				{"before": int(before["shots"]), "after": int(after["shots"])}), before["shots"], after["shots"], true))
			var damages := pair_text(float(before["damage"]), float(after["damage"]), 0, 2)
			rows.append(_row(&"sentinel_damage", BAD, LocText.tr_format("shared.damage_per_shot_before_after",
				{"before": damages[0], "after": damages[1]}), before["damage"], after["damage"]))
			rows.append(_row(&"sentinel_targets", CONDITION, LocText.translate("shared.same_total_damage_per_tick")))
	rows.append(_row(&"sentinel_rules", CONDITION, LocText.translate("shared.no_homing_pierce_or_ricochet")))
	rows.append(_row(&"sentinel_parity", NEUTRAL, LocText.translate("shared.same_for_every_character_weapon")))
	return rows


static func scrap_rows(rank: int) -> Array:
	# The NEXT Scrap Guardians run rank, from ScrapGuardiansRules (the same
	# numbers the PassiveController uses). Cumulative ranks.
	var rows: Array = []
	var before := ScrapRules.rank_effect(rank)
	var after := ScrapRules.rank_effect(rank + 1)
	match rank + 1:
		1:
			rows.append(_row(&"scrap_recharge", GOOD, LocText.tr_format("shared.recharge_one_charge_every_before",
				{"before": seconds_text(float(before["recharge"])), "after": seconds_text(float(after["recharge"]))}),
				before["recharge"], after["recharge"], true))
		2:
			rows.append(_row(&"scrap_shields", GOOD, LocText.tr_format("shared.shields_before_after_sharing_same",
				{"before": int(before["shields"]), "after": int(after["shields"])}), before["shields"], after["shields"], true))
		3:
			rows.append(_row(&"scrap_capacity", GOOD, LocText.tr_format("shared.stored_charges_before_after_still",
				{"before": int(before["capacity"]), "after": int(after["capacity"]),
					"seconds": seconds_text(float(after["recharge"]))}), before["capacity"], after["capacity"], true))
			rows.append(_row(&"scrap_no_refill", CONDITION, LocText.translate("shared.new_charge_must_recharge_first")))
	rows.append(_row(&"scrap_rules", CONDITION, LocText.translate("shared.blocks_enemy_projectiles_only_no")))
	rows.append(_row(&"scrap_parity", NEUTRAL, LocText.translate("shared.same_for_every_character_weapon")))
	return rows


static func totem_rows(rank: int) -> Array:
	# The NEXT Thunder Totem run rank, from ThunderTotemRules (the same
	# numbers the PassiveController uses). Cumulative ranks.
	var rows: Array = []
	var before := TotemRules.rank_effect(rank)
	var after := TotemRules.rank_effect(rank + 1)
	match rank + 1:
		1:
			rows.append(_row(&"totem_targets", GOOD, LocText.tr_format("shared.chain_targets_before_after",
				{"before": int(before["targets"]), "after": int(after["targets"])}), before["targets"], after["targets"], true))
		2:
			rows.append(_row(&"totem_interval", GOOD, LocText.tr_format("shared.new_totem_every_before_after",
				{"before": seconds_text(float(before["interval"])), "after": seconds_text(float(after["interval"]))}),
				before["interval"], after["interval"], true))
		3:
			rows.append(_row(&"totem_count", GOOD, LocText.tr_format("shared.totems_at_once_before_after",
				{"before": int(before["totems"]), "after": int(after["totems"])}), before["totems"], after["totems"], true))
	rows.append(_row(&"totem_rules", CONDITION, LocText.translate("shared.visible_enemies_on_your_level")))
	rows.append(_row(&"totem_parity", NEUTRAL, LocText.translate("shared.same_for_every_character_weapon")))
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
			rows.append(_row(&"phantom_damage", GOOD, LocText.tr_format("shared.damage_per_scythe_hit_before",
				{"before": damages[0], "after": damages[1]}), before["damage"], after["damage"], true))
		2:
			rows.append(_row(&"phantom_hits", GOOD, LocText.tr_format("shared.scythe_hits_per_strike_before",
				{"before": int(before["hits"]), "after": int(after["hits"]), "seconds": seconds_text(PhantomRules.SECOND_HIT_DELAY, 2)}),
				before["hits"], after["hits"], true))
			rows.append(_row(&"phantom_same_target", CONDITION, LocText.translate("shared.only_while_same_enemy_is")))
		3:
			rows.append(_row(&"phantom_execute", GOOD, LocText.tr_format("shared.executes_regular_enemies_below_percent",
				{"percent": roundi(PhantomRules.EXECUTE_THRESHOLD * 100.0)}), 0, 1, true))
			rows.append(_row(&"phantom_boss", CONDITION, LocText.tr_format("shared.bosses_are_never_executed_below",
				{"percent": roundi(PhantomRules.EXECUTE_THRESHOLD * 100.0),
					"damage": LocText.format_number(PhantomRules.BOSS_BONUS_DAMAGE, 0, 2)})))
	rows.append(_row(&"phantom_rules", CONDITION, LocText.translate("shared.wounded_visible_enemies_on_your")))
	rows.append(_row(&"phantom_parity", NEUTRAL, LocText.translate("shared.same_for_every_character_weapon")))
	return rows


static func swarm_rows(rank: int) -> Array:
	# The NEXT Carrion Swarm run rank, from CarrionSwarmRules (the same numbers
	# the PassiveController uses). Cumulative ranks.
	var rows: Array = []
	var before := SwarmRules.rank_effect(rank)
	var after := SwarmRules.rank_effect(rank + 1)
	match rank + 1:
		1:
			rows.append(_row(&"swarm_birds", GOOD, LocText.tr_format("king.vultures_per_wave_before_after",
				{"before": int(before["birds"]), "after": int(after["birds"])}), before["birds"], after["birds"], true))
		2:
			rows.append(_row(&"swarm_pierce", GOOD, LocText.tr_format("king.enemies_each_vulture_rakes_before",
				{"before": int(before["targets"]), "after": int(after["targets"])}), before["targets"], after["targets"], true))
		3:
			rows.append(_row(&"swarm_waves", GOOD, LocText.tr_format("king.waves_per_swoop_before_after",
				{"before": int(before["waves"]), "after": int(after["waves"]), "seconds": seconds_text(SwarmRules.SECOND_WAVE_DELAY, 2)}),
				before["waves"], after["waves"], true))
			rows.append(_row(&"swarm_second_search", CONDITION, LocText.translate("king.second_wave_searches_again_no")))
	rows.append(_row(&"swarm_rules", CONDITION, LocText.translate("king.visible_enemies_on_your_level")))
	rows.append(_row(&"swarm_parity", NEUTRAL, LocText.translate("shared.same_for_every_character_weapon")))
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
					LocText.tr_format("card.after_count_scythe_kills", {"count": a.soul_harvest_every}), 0, a.soul_harvest_every))
				rows.append(_row(&"soul_speed", GOOD, LocText.tr_format("card.plus_percent_percent_walking_speed",
					{"percent": percent_text((a.soul_speed_mult - 1.0) * 100.0)}), 1.0, a.soul_speed_mult, true))
				rows.append(_row(&"soul_seconds", NEUTRAL, LocText.tr_format("card.for_seconds",
					{"seconds": seconds_text(a.soul_seconds, 0)}), 0.0, a.soul_seconds))
			else:
				if a.soul_harvest_every != b.soul_harvest_every:
					rows.append(_row(&"soul_trigger", _fewer_is_better(b.soul_harvest_every, a.soul_harvest_every),
						LocText.tr_format("card.triggers_after_after_kills_instead",
						{"before": b.soul_harvest_every, "after": a.soul_harvest_every}),
						b.soul_harvest_every, a.soul_harvest_every, true))
				if not is_equal_approx(a.soul_speed_mult, b.soul_speed_mult):
					rows.append(_row(&"soul_speed", _more_is_better(b.soul_speed_mult, a.soul_speed_mult),
						LocText.tr_format("card.harvest_walking_speed_before_percent", {
							"before": percent_text((b.soul_speed_mult - 1.0) * 100.0),
							"after": percent_text((a.soul_speed_mult - 1.0) * 100.0)}), b.soul_speed_mult, a.soul_speed_mult))
				if not is_equal_approx(a.soul_seconds, b.soul_seconds):
					var pair := pair_text(b.soul_seconds, a.soul_seconds, 0, 2)
					rows.append(_row(&"soul_seconds", _more_is_better(b.soul_seconds, a.soul_seconds),
						LocText.tr_format("card.harvest_duration_before_after", {
							"before": LocText.tr_format("upgrade_menu.value_s", {"value": pair[0]}),
							"after": LocText.tr_format("upgrade_menu.value_s", {"value": pair[1]})}), b.soul_seconds, a.soul_seconds))
		&"hot":
			if b.hot_barrel_every <= 0:
				rows.append(_row(&"hot_trigger", CONDITION,
					LocText.tr_format("card.every_count_trigger_pulls", {"count": a.hot_barrel_every}), 0, a.hot_barrel_every))
				rows.append(_row(&"hot_damage", GOOD, LocText.tr_format("card.one_hot_salvo_percent_percent",
					{"percent": percent_text((a.hot_damage_mult - 1.0) * 100.0)}), 1.0, a.hot_damage_mult, true))
				if a.projectile_speed > 0.0 and a.hot_projectile_speed > a.projectile_speed:
					rows.append(_row(&"hot_speed", GOOD, LocText.tr_format("card.plus_percent_percent_bullet_speed",
						{"percent": percent_text((a.hot_projectile_speed / a.projectile_speed - 1.0) * 100.0)}),
						a.projectile_speed, a.hot_projectile_speed))
			else:
				if a.hot_barrel_every != b.hot_barrel_every:
					rows.append(_row(&"hot_trigger", _fewer_is_better(b.hot_barrel_every, a.hot_barrel_every),
						LocText.tr_format("card.hot_salvo_every_after_trigger",
						{"before": b.hot_barrel_every, "after": a.hot_barrel_every}), b.hot_barrel_every, a.hot_barrel_every, true))
				if not is_equal_approx(a.hot_damage_mult, b.hot_damage_mult):
					rows.append(_row(&"hot_damage", _more_is_better(b.hot_damage_mult, a.hot_damage_mult),
						LocText.tr_format("card.hot_salvo_damage_before_percent", {
							"before": percent_text((b.hot_damage_mult - 1.0) * 100.0),
							"after": percent_text((a.hot_damage_mult - 1.0) * 100.0)}), b.hot_damage_mult, a.hot_damage_mult))
				if not is_equal_approx(a.hot_projectile_speed, b.hot_projectile_speed):
					rows.append(_speed_pair_row(&"hot_speed", b.hot_projectile_speed, a.hot_projectile_speed))
		&"steady", &"powder", &"backpedal", &"shrapnel", &"blood_path", &"harvest":
			rows.append_array(_skill_expansion_rows(group, b, a))
		&"projectiles":
			var gained := a.projectile_count - b.projectile_count
			var pellets := weapon != null and weapon.projectiles > 1
			var key := "card.plus_count_pellets_per_shot" if pellets else "card.plus_count_bullets_per_shot"
			if gained < 0:
				key = "card.count_pellets_per_shot" if pellets else "card.count_bullets_per_shot"
			rows.append(_row(&"projectiles", GOOD if gained > 0 else BAD, LocText.tr_format(key, {"count": gained}),
				b.projectile_count, a.projectile_count, gained > 0))
			if weapon != null and weapon.share_damage_across_projectiles:
				(context["consumed"] as Dictionary)["damage"] = true
				var volley_before := b.damage * float(b.projectile_count)
				var volley_after := a.damage * float(a.projectile_count)
				if is_equal_approx(volley_before, volley_after):
					var same := "card.same_total_damage_shared_by" if pellets \
						else "card.same_total_damage_shared_by_count"
					rows.append(_row(&"volley", CONDITION, LocText.tr_format(same, {"count": a.projectile_count}),
						volley_before, volley_after))
				elif volley_before > 0.0:
					rows.append(_relative_row(&"volley", volley_before, volley_after,
						"card.plus_percent_percent_total_volley", "card.percent_percent_total_volley_damage", false))
				if not is_equal_approx(a.damage, b.damage):
					# Shown per-hit numbers include an unconditional trait factor
					# (WeaponStats.shown_damage; equal to `damage` without one).
					var pair := pair_text(b.shown_damage(), a.shown_damage(), 1, 2)
					var each := "card.before_after_damage_per_pellet" if pellets else "card.before_after_damage_per_bullet"
					rows.append(_row(&"damage", BAD if a.damage < b.damage else GOOD,
						LocText.tr_format(each, {"before": pair[0], "after": pair[1]}), b.shown_damage(), a.shown_damage()))
		&"interval":
			if b.interval > 0.0 and a.interval > 0.0:
				var gain := (b.interval / a.interval - 1.0) * 100.0
				var source := "oasis.plus_percent_percent_attack_rate_2" if gain > 0.0 else "card.percent_percent_attack_rate"
				rows.append(_row(&"attack_rate", GOOD if gain > 0.0 else BAD,
					LocText.tr_format(source, {"percent": percent_text(gain)}), b.interval, a.interval, gain > 0.0))
			var pair := pair_text(b.interval, a.interval, 1, 3)
			rows.append(_row(&"interval", NEUTRAL, LocText.tr_format("card.before_s_after_s_between",
				{"before": pair[0], "after": pair[1]}), b.interval, a.interval))
		&"damage":
			rows.append(_relative_row(&"damage_percent", b.damage, a.damage, "card.plus_percent_percent_damage",
				"card.percent_percent_damage", true))
			var pair := pair_text(b.shown_damage(), a.shown_damage(), 1, 2)
			rows.append(_row(&"damage", NEUTRAL, LocText.tr_format("card.before_after_per_hit",
				{"before": pair[0], "after": pair[1]}), b.shown_damage(), a.shown_damage()))
		&"crit":
			var points := (a.crit_chance - b.crit_chance) * 100.0
			var crit_source := "card.plus_points_percent_critical_hit" if points > 0.0 \
				else "card.points_percent_critical_hit_chance"
			rows.append(_row(&"crit", GOOD if points > 0.0 else BAD, LocText.tr_format(crit_source,
				{"points": percent_text(points)}), b.crit_chance, a.crit_chance, points > 0.0))
			rows.append(_row(&"crit_detail", NEUTRAL, LocText.tr_format("card.before_percent_after_percent_chance", {
				"before": percent_text(b.crit_chance * 100.0), "after": percent_text(a.crit_chance * 100.0),
				"bonus": percent_text((a.crit_multiplier - 1.0) * 100.0)}), b.crit_chance, a.crit_chance))
		&"pierce":
			if a.pierce != b.pierce:
				rows.append(_row(&"pierce", _more_is_better(b.pierce, a.pierce),
					LocText.tr_format("card.pierce_count_hits_up_to",
					{"count": a.pierce - b.pierce, "total": a.pierce + 1}), b.pierce, a.pierce, a.pierce > b.pierce))
			if b.pierce <= 0 and a.pierce > 0:
				rows.append(_row(&"pierce_keep", CONDITION, LocText.tr_format("card.keeps_percent_percent_damage_after",
					{"percent": percent_text(a.pierce_damage_keep * 100.0)}), b.pierce_damage_keep, a.pierce_damage_keep))
				if weapon != null and weapon.max_ricochets > 0:
					rows.append(_row(&"pierce_order", CONDITION, LocText.translate("card.every_pierce_is_used_before")))
			elif not is_equal_approx(a.pierce_damage_keep, b.pierce_damage_keep):
				rows.append(_row(&"pierce_keep", _more_is_better(b.pierce_damage_keep, a.pierce_damage_keep),
					LocText.tr_format("card.damage_kept_per_pierce_before", {
						"before": percent_text(b.pierce_damage_keep * 100.0),
						"after": percent_text(a.pierce_damage_keep * 100.0)}), b.pierce_damage_keep, a.pierce_damage_keep,
					a.pierce == b.pierce))
		&"ricochet":
			if b.ricochet <= 0:
				rows.append(_row(&"ricochet", GOOD, LocText.tr_format("card.ricochet_count_bounces_to_new", {
					"count": a.ricochet, "distance": metres_text(a.ricochet_range)}), b.ricochet, a.ricochet, true))
				rows.append(_row(&"ricochet_rule", CONDITION, LocText.tr_format("card.after_every_pierce_is_used",
					{"percent": percent_text(a.ricochet_damage_keep * 100.0)})))
			else:
				rows.append(_row(&"ricochet", _more_is_better(b.ricochet, a.ricochet),
					LocText.tr_format("card.ricochet_count_up_to_total", {"count": a.ricochet - b.ricochet,
					"total": a.ricochet}), b.ricochet, a.ricochet, true))
		&"execute":
			if b.execute_threshold <= 0.0 or b.execute_damage_mult <= 1.0:
				rows.append(_row(&"execute", GOOD, LocText.tr_format("card.plus_percent_percent_damage_to", {
					"percent": percent_text((a.execute_damage_mult - 1.0) * 100.0),
					"threshold": percent_text(a.execute_threshold * 100.0)}), b.execute_damage_mult, a.execute_damage_mult, true))
				rows.append(_row(&"execute_rule", CONDITION, LocText.translate("card.never_instant_kill")))
			else:
				if not is_equal_approx(a.execute_damage_mult, b.execute_damage_mult):
					rows.append(_row(&"execute", _more_is_better(b.execute_damage_mult, a.execute_damage_mult),
						LocText.tr_format("card.wounded_bonus_before_percent_after", {
							"before": percent_text((b.execute_damage_mult - 1.0) * 100.0),
							"after": percent_text((a.execute_damage_mult - 1.0) * 100.0)}),
						b.execute_damage_mult, a.execute_damage_mult, true))
				if not is_equal_approx(a.execute_threshold, b.execute_threshold):
					rows.append(_row(&"execute_threshold", _more_is_better(b.execute_threshold, a.execute_threshold),
						LocText.tr_format("card.counts_as_wounded_below_before", {
							"before": percent_text(b.execute_threshold * 100.0),
							"after": percent_text(a.execute_threshold * 100.0)}), b.execute_threshold, a.execute_threshold))
		&"impact":
			var new_impact := b.impact_damage <= 0.0 and a.impact_damage > 0.0
			if not is_equal_approx(a.knockback, b.knockback):
				var shove := pair_text(b.knockback, a.knockback, 1, 1)
				var gain := LocText.format_number(absf(a.knockback - b.knockback), 1, 2)
				if new_impact:
					rows.append(_row(&"knockback", GOOD, LocText.tr_format("card.shoves_survivors_back_value_knockback",
						{"value": gain}), b.knockback, a.knockback, true))
				else:
					rows.append(_row(&"knockback", _more_is_better(b.knockback, a.knockback),
						LocText.tr_format("card.knockback_before_after", {"before": shove[0], "after": shove[1]}),
						b.knockback, a.knockback, true))
			if new_impact:
				rows.append(_row(&"impact", GOOD, LocText.tr_format("card.shoved_enemy_deals_damage_damage",
					{"damage": LocText.format_number(a.impact_damage, 1, 2)}), 0.0, a.impact_damage))
				rows.append(_row(&"impact_limit", CONDITION, LocText.tr_format("card.at_most_count_impacts_per",
					{"count": ImpactContextScript.MAX_PROCS})))
			elif not is_equal_approx(a.impact_damage, b.impact_damage):
				var pair := pair_text(b.impact_damage, a.impact_damage, 1, 2)
				rows.append(_row(&"impact", _more_is_better(b.impact_damage, a.impact_damage),
					LocText.tr_format("card.impact_damage_before_after", {"before": pair[0], "after": pair[1]}),
					b.impact_damage, a.impact_damage))
		&"spread":
			if b.spread_degrees > 0.0:
				var narrower := (1.0 - a.spread_degrees / b.spread_degrees) * 100.0
				var spread_source := "card.percent_percent_tighter_spread_more" if narrower > 0.0 \
					else "card.percent_percent_wider_spread"
				rows.append(_row(&"spread", GOOD if narrower > 0.0 else BAD, LocText.tr_format(spread_source,
					{"percent": percent_text(narrower)}), b.spread_degrees, a.spread_degrees, true))
			var pair := pair_text(b.spread_degrees, a.spread_degrees, 0, 1)
			rows.append(_row(&"spread_degrees", NEUTRAL, LocText.tr_format("card.before_after", {
				"before": LocText.tr_format("upgrade_menu.value_deg", {"value": pair[0]}),
				"after": LocText.tr_format("upgrade_menu.value_deg", {"value": pair[1]})}), b.spread_degrees, a.spread_degrees))
		&"range":
			rows.append_array(_distance_rows(&"range", b.projectile_range, a.projectile_range, "card.plus_distance_range",
				"card.distance_range"))
		&"speed":
			rows.append(_speed_pair_row(&"speed", b.projectile_speed, a.projectile_speed))
		&"double":
			var points := (a.double_blast_chance - b.double_blast_chance) * 100.0
			rows.append(_row(&"double_blast", GOOD if points > 0.0 else BAD,
				LocText.tr_format("card.plus_points_percent_chance_of", {"points": percent_text(points)}),
				b.double_blast_chance, a.double_blast_chance, true))
			if b.double_blast_chance <= 0.0:
				rows.append(_row(&"double_rule", CONDITION, LocText.tr_format("card.follow_up_fires_percent_percent",
					{"percent": percent_text(a.double_blast_pellet_fraction * 100.0)})))
			else:
				rows.append(_row(&"double_detail", NEUTRAL, LocText.tr_format("card.before_percent_after_percent_chance_2", {
					"before": percent_text(b.double_blast_chance * 100.0),
					"after": percent_text(a.double_blast_chance * 100.0)}), b.double_blast_chance, a.double_blast_chance))
		&"reach":
			rows.append_array(_distance_rows(&"reach", b.melee_reach, a.melee_reach, "card.plus_distance_reach",
				"card.distance_reach"))
		&"arc":
			var gained := a.arc_degrees - b.arc_degrees
			var arc_source := "card.plus_angle_wider_sweep" if gained > 0.0 else "card.angle_narrower_sweep"
			rows.append(_row(&"arc", GOOD if gained > 0.0 else BAD, LocText.tr_format(arc_source, {
				"angle": LocText.tr_format("upgrade_menu.value_deg", {"value": LocText.format_number(absf(gained), 0, 1)})}),
				b.arc_degrees, a.arc_degrees, true))
			var pair := pair_text(b.arc_degrees, a.arc_degrees, 0, 1)
			rows.append(_row(&"arc_degrees", NEUTRAL, LocText.tr_format("card.before_after", {
				"before": LocText.tr_format("upgrade_menu.value_deg", {"value": pair[0]}),
				"after": LocText.tr_format("upgrade_menu.value_deg", {"value": pair[1]})}), b.arc_degrees, a.arc_degrees))
		&"bleed":
			if b.bleed_stacks <= 0 and a.bleed_stacks > 0:
				rows.append(_row(&"bleed", GOOD, LocText.tr_format("card.survivors_bleed_percent_percent_of", {
					"percent": percent_text(a.bleed_fraction * 100.0), "seconds": seconds_text(a.bleed_duration, 0)}),
					0.0, a.bleed_fraction, true))
				rows.append(_row(&"bleed_stacks", CONDITION, LocText.tr_format("card.bleed_stack_limit_count",
					{"count": a.bleed_stacks}), 0, a.bleed_stacks))
				if a.bleed_spread_targets > 0:
					rows.append(_row(&"bleed_spread", GOOD, LocText.tr_format(
						"card.bleeding_kill_passes_its_remaining",
						{"count": a.bleed_spread_targets, "distance": metres_text(a.bleed_spread_radius)}), 0, a.bleed_spread_targets))
			else:
				if a.bleed_stacks != b.bleed_stacks:
					rows.append(_row(&"bleed_stacks", _more_is_better(b.bleed_stacks, a.bleed_stacks),
						LocText.tr_format("card.bleed_stack_limit_before_after", {"before": b.bleed_stacks,
						"after": a.bleed_stacks}), b.bleed_stacks, a.bleed_stacks, true))
				if not is_equal_approx(a.bleed_fraction, b.bleed_fraction):
					rows.append(_row(&"bleed", _more_is_better(b.bleed_fraction, a.bleed_fraction),
						LocText.tr_format("card.bleed_per_stack_before_percent", {
							"before": percent_text(b.bleed_fraction * 100.0),
							"after": percent_text(a.bleed_fraction * 100.0)}), b.bleed_fraction, a.bleed_fraction))
				if a.bleed_spread_targets != b.bleed_spread_targets:
					rows.append(_row(&"bleed_spread", _more_is_better(b.bleed_spread_targets, a.bleed_spread_targets),
						LocText.tr_format("card.bleeding_kill_passes_its_bleed", {
							"before": b.bleed_spread_targets, "after": a.bleed_spread_targets}),
						b.bleed_spread_targets, a.bleed_spread_targets))
		&"whirlwind":
			if b.whirlwind_every <= 0:
				rows.append(_row(&"whirlwind", GOOD, LocText.tr_format("card.every_count_swings_one_swing",
					{"count": a.whirlwind_every}), 0, a.whirlwind_every, true))
			else:
				rows.append(_row(&"whirlwind", _fewer_is_better(b.whirlwind_every, a.whirlwind_every),
					LocText.tr_format("card.whirlwind_every_after_swings_instead", {"before": b.whirlwind_every,
					"after": a.whirlwind_every}), b.whirlwind_every, a.whirlwind_every, true))
		&"dash":
			if b.dash_cooldown <= 0.0 and a.dash_cooldown > 0.0:
				rows.append(_row(&"dash", GOOD, LocText.tr_format("card.unlocks_sand_step_distance_dash", {
					"distance": metres_text(a.dash_distance), "seconds": seconds_text(a.dash_cooldown, 0)}),
					0.0, a.dash_cooldown, true))
			else:
				if not is_equal_approx(a.dash_cooldown, b.dash_cooldown):
					var faster := b.dash_cooldown - a.dash_cooldown
					var cooldown_source := "card.sand_step_recharges_seconds_faster" if faster > 0.0 \
						else "card.sand_step_recharges_seconds_slower"
					rows.append(_row(&"dash_cooldown", GOOD if faster > 0.0 else BAD, LocText.tr_format(cooldown_source,
						{"seconds": seconds_text(absf(faster), 0)}), b.dash_cooldown, a.dash_cooldown, true))
					var pair := pair_text(b.dash_cooldown, a.dash_cooldown, 1, 2)
					rows.append(_row(&"dash_cooldown_pair", NEUTRAL, LocText.tr_format("card.cooldown_before_s_after_s",
						{"before": pair[0], "after": pair[1]}), b.dash_cooldown, a.dash_cooldown))
				if not is_equal_approx(a.dash_distance, b.dash_distance):
					rows.append_array(_distance_rows(&"dash_distance", b.dash_distance, a.dash_distance,
						"card.plus_distance_sand_step_distance", "card.distance_sand_step_distance"))
	return rows


static func _skill_expansion_rows(group: StringName, b: WeaponStats, a: WeaponStats) -> Array:
	# The six Character Skill Expansion cards (see WHAT A ROW SAYS). Every
	# number comes from the before/after stats or the shared rule constants.
	var rows: Array = []
	match group:
		&"steady":
			if b.steady_hand_bonus <= 0.0:
				rows.append(_row(&"steady", GOOD, LocText.tr_format("skill.stand_still_seconds_next_shot", {
					"seconds": seconds_text(WeaponStats.STEADY_CHARGE_SECONDS, 0),
					"percent": percent_text(a.steady_hand_bonus * 100.0)}), 0.0, a.steady_hand_bonus, true))
				rows.append(_row(&"steady_rule", CONDITION, LocText.translate("skill.moving_or_dashing_cancels_charge")))
				rows.append(_row(&"steady_stack", NEUTRAL,
					LocText.translate("skill.adds_to_hot_barrel_salvo")))
			else:
				rows.append(_row(&"steady", _more_is_better(b.steady_hand_bonus, a.steady_hand_bonus),
					LocText.tr_format("skill.steady_shot_before_percent_after", {
						"before": percent_text(b.steady_hand_bonus * 100.0),
						"after": percent_text(a.steady_hand_bonus * 100.0)}), b.steady_hand_bonus, a.steady_hand_bonus, true))
		&"powder":
			if b.powder_mark_fraction <= 0.0:
				rows.append(_row(&"powder_trigger", CONDITION,
					LocText.tr_format("skill.count_hits_from_different_shots", {
						"count": PowderMarksScript.MARK_HITS, "seconds": seconds_text(PowderMarksScript.MARK_SECONDS, 0)})))
				rows.append(_row(&"powder", GOOD, LocText.tr_format("skill.marked_enemy_killed_explosion_for",
					{"percent": percent_text(a.powder_mark_fraction * 100.0)}), 0.0, a.powder_mark_fraction, true))
				rows.append(_row(&"powder_radius", NEUTRAL, LocText.tr_format("skill.damage_damage_within_distance", {
					"damage": LocText.format_number(a.powder_mark_fraction * a.reference_volley(), 1, 2),
					"distance": metres_text(a.powder_mark_radius)}), 0.0, a.powder_mark_radius))
			else:
				if not is_equal_approx(a.powder_mark_fraction, b.powder_mark_fraction):
					rows.append(_row(&"powder", _more_is_better(b.powder_mark_fraction, a.powder_mark_fraction),
						LocText.tr_format("skill.explosion_before_percent_after_percent", {
							"before": percent_text(b.powder_mark_fraction * 100.0),
							"after": percent_text(a.powder_mark_fraction * 100.0)}),
						b.powder_mark_fraction, a.powder_mark_fraction, true))
				if not is_equal_approx(a.powder_mark_radius, b.powder_mark_radius):
					rows.append(_row(&"powder_radius", _more_is_better(b.powder_mark_radius, a.powder_mark_radius),
						LocText.tr_format("skill.explosion_radius_before_after", {
							"before": metres_text(b.powder_mark_radius), "after": metres_text(a.powder_mark_radius)}),
						b.powder_mark_radius, a.powder_mark_radius))
		&"backpedal":
			if b.backpedal_speed_bonus <= 0.0:
				rows.append(_row(&"backpedal", GOOD,
					LocText.tr_format("skill.shoot_while_backing_away_percent", {
						"percent": percent_text(a.backpedal_speed_bonus * 100.0),
						"seconds": seconds_text(WeaponStats.BACKPEDAL_SECONDS, 1)}), 0.0, a.backpedal_speed_bonus, true))
				rows.append(_row(&"backpedal_rule", CONDITION,
					LocText.tr_format("skill.backing_away_moving_within_angle", {
						"angle": LocText.tr_format("upgrade_menu.value_deg", {"value": roundi(WeaponStats.BACKPEDAL_MAX_ANGLE)})})))
				rows.append(_row(&"backpedal_lock", NEUTRAL, LocText.tr_format("skill.at_most_once_every_seconds",
					{"seconds": seconds_text(WeaponStats.BACKPEDAL_LOCK_SECONDS, 1)})))
			else:
				rows.append(_row(&"backpedal", _more_is_better(b.backpedal_speed_bonus, a.backpedal_speed_bonus),
					LocText.tr_format("skill.backpedal_walking_speed_before_percent", {
						"before": percent_text(b.backpedal_speed_bonus * 100.0),
						"after": percent_text(a.backpedal_speed_bonus * 100.0)}), b.backpedal_speed_bonus, a.backpedal_speed_bonus, true))
		&"shrapnel":
			if b.shrapnel_count <= 0 or b.shrapnel_fraction <= 0.0:
				rows.append(_row(&"shrapnel", GOOD, LocText.tr_format("skill.count_ground_shards_together_up", {
					"count": a.shrapnel_count, "percent": percent_text(a.shrapnel_fraction * 100.0)}),
					0.0, a.shrapnel_fraction, true))
				var share := a.shrapnel_fraction * a.reference_volley() / float(maxi(1, a.shrapnel_count))
				rows.append(_row(&"shrapnel_detail", NEUTRAL, LocText.tr_format("skill.damage_damage_per_shard_each",
					{"damage": LocText.format_number(share, 1, 2)}), 0.0, share))
				rows.append(_row(&"shrapnel_rule", CONDITION, LocText.tr_format("skill.left_at_pellets_first_hit",
					{"seconds": seconds_text(ShrapnelFieldScript.LIFETIME, 1)})))
			else:
				if a.shrapnel_count != b.shrapnel_count:
					rows.append(_row(&"shrapnel_count", _more_is_better(b.shrapnel_count, a.shrapnel_count),
						LocText.tr_format("skill.shards_per_shot_before_after", {"before": b.shrapnel_count,
						"after": a.shrapnel_count}), b.shrapnel_count, a.shrapnel_count, true))
				if not is_equal_approx(a.shrapnel_fraction, b.shrapnel_fraction):
					rows.append(_row(&"shrapnel", _more_is_better(b.shrapnel_fraction, a.shrapnel_fraction),
						LocText.tr_format("skill.shared_shard_damage_before_percent", {
							"before": percent_text(b.shrapnel_fraction * 100.0),
							"after": percent_text(a.shrapnel_fraction * 100.0)}), b.shrapnel_fraction, a.shrapnel_fraction, true))
		&"blood_path":
			if b.blood_path_seconds <= 0.0:
				rows.append(_row(&"blood_path_trigger", CONDITION,
					LocText.translate("skill.sand_step_past_enemy_that")))
				rows.append(_row(&"blood_path", GOOD, LocText.tr_format("skill.bleed_seconds_and_damaging_trail",
					{"seconds": seconds_text(a.blood_path_seconds, 0)}), 0.0, a.blood_path_seconds, true))
				rows.append(_row(&"blood_path_damage", NEUTRAL,
					LocText.tr_format("skill.trail_percent_percent_of_scythe", {
						"percent": percent_text(a.blood_path_fraction * 100.0),
						"damage": LocText.format_number(a.blood_path_fraction * a.reference_volley(), 1, 2)}),
					0.0, a.blood_path_fraction))
				rows.append(_row(&"blood_path_limit", CONDITION,
					LocText.tr_format("skill.bleed_lasts_at_most_seconds",
					{"seconds": seconds_text(BloodTrailScript.MAX_EXTRA_SECONDS, 0)})))
			else:
				if not is_equal_approx(a.blood_path_seconds, b.blood_path_seconds):
					rows.append(_row(&"blood_path", _more_is_better(b.blood_path_seconds, a.blood_path_seconds),
						LocText.tr_format("skill.bleed_extension_before_after", {
							"before": seconds_text(b.blood_path_seconds, 0), "after": seconds_text(a.blood_path_seconds, 0)}),
						b.blood_path_seconds, a.blood_path_seconds, true))
				if not is_equal_approx(a.blood_path_fraction, b.blood_path_fraction):
					rows.append(_row(&"blood_path_damage", _more_is_better(b.blood_path_fraction, a.blood_path_fraction),
						LocText.tr_format("skill.trail_damage_before_percent_after", {
							"before": percent_text(b.blood_path_fraction * 100.0),
							"after": percent_text(a.blood_path_fraction * 100.0)}), b.blood_path_fraction, a.blood_path_fraction))
		&"harvest":
			if b.harvest_swing_bonus <= 0.0:
				rows.append(_row(&"harvest_trigger", CONDITION, LocText.tr_format("skill.hit_count_enemies_with_one",
					{"count": WeaponStats.HARVEST_MIN_TARGETS})))
				rows.append(_row(&"harvest", GOOD, LocText.tr_format("skill.next_swing_percent_percent_damage",
					{"percent": percent_text(a.harvest_swing_bonus * 100.0)}), 0.0, a.harvest_swing_bonus, true))
				rows.append(_row(&"harvest_rule", NEUTRAL,
					LocText.translate("skill.one_stored_charge_used_by")))
			else:
				rows.append(_row(&"harvest", _more_is_better(b.harvest_swing_bonus, a.harvest_swing_bonus),
					LocText.tr_format("skill.empowered_swing_before_percent_after", {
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
		return _row(key, NEUTRAL, LocText.tr_format("card.before_after", {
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
	rows.append(_row(StringName(String(key) + "_pair"), NEUTRAL, LocText.tr_format("card.before_after", {
		"before": LocText.tr_format("upgrade_menu.value_m", {"value": pair[0]}),
		"after": LocText.tr_format("upgrade_menu.value_m", {"value": pair[1]})}), before, after))
	return rows


static func _speed_pair_row(key: StringName, before: float, after: float) -> Dictionary:
	if before <= 0.0:
		return _row(key, GOOD, LocText.tr_format("card.before_after", {
			"before": LocText.tr_format("upgrade_menu.value_s_2", {"value": LocText.format_number(before, 0, 1)}),
			"after": LocText.tr_format("upgrade_menu.value_s_2", {"value": LocText.format_number(after, 0, 1)})}), before, after)
	return _relative_row(key, before, after, "card.plus_percent_percent_bullet_speed_2",
		"card.percent_percent_bullet_speed", true)


static func _generic(field: String, b: WeaponStats, a: WeaponStats) -> Dictionary:
	# The pre-existing technical line, for a field no group explains yet.
	var kind := "f2"
	for entry in WeaponStats.DISPLAY:
		if String(entry[0]) == field:
			kind = String(entry[2])
	var before := b.get_field_value(field)
	var after := a.get_field_value(field)
	var row := _row(StringName(field), NEUTRAL, LocText.tr_format("upgrade_menu.stat_before_after", {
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
	return LocText.tr_format("upgrade_menu.value_m", {"value": LocText.format_number(value, 1, 2)})


static func seconds_text(value: float, min_decimals: int = 0) -> String:
	return LocText.tr_format("upgrade_menu.value_s", {"value": LocText.format_number(value, min_decimals, 2)})
