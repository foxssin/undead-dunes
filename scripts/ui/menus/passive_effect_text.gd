extends RefCounted

# ---------------------------------------------------------------------------
# PassiveEffectText: the player-facing EFFECT texts of an equipable passive
# (docs/ARCHITECTURE.md "Passives", selection dialog). Presentation only;
# preloaded (no global class); computes no balance number of its own.
#
#   base_text(id)       the base form with its exact numbers, read from the
#                       passive's *_rules.gd constants (the same text the
#                       Skill Tree detail shows; SkillTreeModal delegates here)
#   upgrade_ranks(id)   every run rank a level-up can add (1..MAX_RANK), each
#                       with the rows UpgradePresentation.passive_rows builds
#                       from the rules' rank_effect() (the same rows the
#                       level-up card shows). Rows repeated by EVERY rank
#                       (rules / parity notes) are returned once as
#                       "general" so the dialog never prints them three times.
#                       A trait has no card: max_rank 0, no rank rows.
#   trait_text(mods)    a cardless TRAIT (PassiveCatalog KIND_TRAIT): the
#                       full-strength note, then one signed percentage line
#                       per sanitized modifier channel (PassiveTraitSet order);
#                       base_text() of a catalog trait delegates here. The
#                       ultimate_charge row also names the exact seconds per
#                       counted kill and the unchanged charge / kill-share
#                       limits (ultimate_params, from UltimateCatalog)
#   trait_text(mods, condition)  the same plus ONE line for the trait's
#                       sanitized condition (exact value, threshold / ramp /
#                       missing-health step and its largest total /
#                       isolation radius / target health threshold) and,
#                       when any weapon-damage value (incl. the elite-and-
#                       boss channel) is involved, the
#                       direct-hit scope note (never secondary, passive or
#                       Ultimate damage)
#   trait_text(mods, condition, effect)  the same plus ONE line for the
#                       trait's sanitized effect (effect_row: Vampirism's kill
#                       count and heal, Second Wind's exact health share)
# Decimals use LocText.format_number (decimal comma in German / Polish).
# ---------------------------------------------------------------------------

const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const TraitSet := preload("res://scripts/progression/passives/passive_trait_set.gd")
const TRAIT_NOTE := "Trait: active at full strength from the start of every run. It has no level-up card or run ranks and never takes one of the five build skill slots."
# One English source message per PassiveTraitSet channel ({value} = "+10").
# Armour is a point channel: "+15 percentage points" (never a relative +15 %).
const TRAIT_CHANNEL_MESSAGES := {
	TraitSet.CHANNEL_MAX_HP: "{value}% maximum health",
	TraitSet.CHANNEL_WALK_SPEED: "{value}% walking speed",
	TraitSet.CHANNEL_WEAPON_DAMAGE: "{value}% weapon damage",
	TraitSet.CHANNEL_ARMOUR: "{value} percentage points armour (total armour still at most 50%)",
	TraitSet.CHANNEL_ATTACK_RATE: "{value}% attack rate",
	TraitSet.CHANNEL_ELITE_WEAPON_DAMAGE: "{value}% weapon damage against elites and bosses only",
	TraitSet.CHANNEL_RUN_XP: "{value}% experience for your run level only (no Skill Points, Coins or mutation effects)",
	# Luck is a point channel added to the RELATIVE Luck bonus like Fortune.
	TraitSet.CHANNEL_LUCK: "{value}% Luck (relative Coin and Medkit drop chance, added like Fortune; rewards and guaranteed drops unchanged)",
	TraitSet.CHANNEL_INFECTION_RATE: "{value}% infection countdown speed (extra infecting hits, immunity, Cures and other timers unchanged)",
	# Extra keys (ultimate_params): the exact seconds per kill and the limits.
	TraitSet.CHANNEL_ULTIMATE_CHARGE: "{value}% Ultimate charge from active combat time and direct weapon kills ({kill} s instead of {base} s per kill); a full charge is still {charge} s, at most {cap} s of it from kills",
}
const UltimateCatalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
# One English source message per effect kind (see effect_row).
const KILL_HEAL_MESSAGE := "Every {kills} kills by you or your own passives restore {heal} health (never above the maximum; nothing is stored at full health)"
const RESCUE_MESSAGE := "Once per run, a hit that would empty your health leaves you at exactly {percent}% of your maximum health instead. Travel never restores it; the normal hit immunity applies and the infection is unchanged."
const RESCUE_CHARGES_MESSAGE := "{charges} times per run, a hit that would empty your health leaves you at exactly {percent}% of your maximum health instead. Travel never restores it; the normal hit immunity applies and the infection is unchanged."
# One English source message per condition kind ({value} = "+40").
const LOW_HEALTH_MESSAGE := "{value}% weapon damage while your health is below {threshold}% of its maximum"
const MOMENTUM_MESSAGE := "Up to {value}% walking speed, built up evenly over {seconds} s of continuous walking"
const DIRECT_HIT_NOTE := "Weapon damage means the direct hits of your normal weapon only: never bleed, explosions, shards, passives or Ultimates."
# missing_health on attack_rate ({value} = "+3", {step} = "10", {max} = "+27").
const MISSING_HEALTH_MESSAGE := "{value}% attack rate of your normal weapon per full {step}% of missing health, up to {max}%"
# isolation ({value} = "+20", {radius} = "3") and wounded_target ({value} =
# "+35", {threshold} = "30").
const ISOLATION_MESSAGE := "{value}% weapon damage while no living enemy on your level is within {radius} m of you (checked as each attack starts)"
const WOUNDED_TARGET_MESSAGE := "{value}% weapon damage against an enemy below {threshold}% of its maximum health before the hit, bosses included; never an instant kill"
const WardenRules := preload("res://scripts/passives/warden_blades_rules.gd")
const SentinelRules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const ScrapRules := preload("res://scripts/passives/scrap_guardians_rules.gd")
const TotemRules := preload("res://scripts/passives/thunder_totem_rules.gd")
const PhantomRules := preload("res://scripts/passives/phantom_executioner_rules.gd")
const SwarmRules := preload("res://scripts/passives/carrion_swarm_rules.gd")


static func base_text(passive_id: StringName) -> String:
	match passive_id:
		SwarmRules.ID:
			return swarm_base_text()
		WardenRules.ID:
			return warden_base_text()
		SentinelRules.ID:
			return sentinel_base_text()
		ScrapRules.ID:
			return scrap_base_text()
		TotemRules.ID:
			return totem_base_text()
		PhantomRules.ID:
			return phantom_base_text()
	if PassiveCatalog.is_trait(passive_id):
		var data := PassiveCatalog.entry(passive_id)
		return trait_text(data.get("modifiers", {}), data.get("condition", {}), data.get("effect", {}))
	return ""


static func trait_text(modifiers: Variant, condition: Variant = {}, effect: Variant = {}) -> String:
	# See trait_text(mods) above; the same text for every character.
	var lines := PackedStringArray([LocText.translate(TRAIT_NOTE)])
	lines.append_array(trait_rows(modifiers))
	var clean_condition := TraitSet.sanitize_condition(condition)
	var row := condition_row(clean_condition)
	if not row.is_empty():
		lines.append(row)
	var event_row := effect_row(effect)
	if not event_row.is_empty():
		lines.append(event_row)
	var clean_modifiers := TraitSet.sanitize_modifiers(modifiers)
	if clean_modifiers.has(TraitSet.CHANNEL_WEAPON_DAMAGE) or clean_modifiers.has(TraitSet.CHANNEL_ELITE_WEAPON_DAMAGE) \
			or StringName(clean_condition.get("channel", &"")) == TraitSet.CHANNEL_WEAPON_DAMAGE:
		lines.append(LocText.translate(DIRECT_HIT_NOTE))
	return "\n".join(lines)


static func condition_row(condition: Variant) -> String:
	# The one line of a sanitized condition ("" when malformed / none).
	var clean := TraitSet.sanitize_condition(condition)
	if clean.is_empty():
		return ""
	var value := float(clean["value"])
	var signed := ("+" if value > 0.0 else "-") + LocText.format_number(absf(value) * 100.0, 0, 1)
	if StringName(clean["kind"]) == TraitSet.CONDITION_LOW_HEALTH:
		return LocText.tr_format(LOW_HEALTH_MESSAGE, {"value": signed,
			"threshold": LocText.format_number(float(clean["below_health"]) * 100.0, 0, 1)})
	if StringName(clean["kind"]) == TraitSet.CONDITION_MISSING_HEALTH:
		# The exact per-step value, step and largest total (the last complete
		# step before death: 9 x 3 % = 27 %).
		var step := float(clean["step"])
		var top := value * float(TraitSet.max_missing_steps(step))
		return LocText.tr_format(MISSING_HEALTH_MESSAGE, {"value": signed,
			"step": LocText.format_number(step * 100.0, 0, 1),
			"max": ("+" if top > 0.0 else "-") + LocText.format_number(absf(top) * 100.0, 0, 1)})
	if StringName(clean["kind"]) == TraitSet.CONDITION_ISOLATION:
		return LocText.tr_format(ISOLATION_MESSAGE, {"value": signed,
			"radius": LocText.format_number(float(clean["radius"]), 0, 2)})
	if StringName(clean["kind"]) == TraitSet.CONDITION_WOUNDED_TARGET:
		return LocText.tr_format(WOUNDED_TARGET_MESSAGE, {"value": signed, "threshold": int(clean["below_percent"])})
	return LocText.tr_format(MOMENTUM_MESSAGE, {"value": signed,
		"seconds": LocText.format_number(float(clean["ramp_seconds"]), 0, 2)})


static func effect_row(effect: Variant) -> String:
	# The one line of a sanitized effect ("" when malformed / none): its exact
	# numbers (kills and heal; the health share and, above one, the charges).
	var clean := TraitSet.sanitize_effect(effect)
	if clean.is_empty():
		return ""
	if StringName(clean["kind"]) == TraitSet.EFFECT_KILL_HEAL:
		return LocText.tr_format(KILL_HEAL_MESSAGE, {"kills": int(clean["kills"]),
			"heal": LocText.format_number(float(clean["heal"]), 0, 1)})
	var percent := LocText.format_number(float(clean["health"]) * 100.0, 0, 1)
	if int(clean["charges"]) == 1:
		return LocText.tr_format(RESCUE_MESSAGE, {"percent": percent})
	return LocText.tr_format(RESCUE_CHARGES_MESSAGE, {"percent": percent, "charges": int(clean["charges"])})


static func effect_source_messages() -> PackedStringArray:
	# The English effect messages (localization/*.po hold EN / DE / PL).
	return PackedStringArray([KILL_HEAL_MESSAGE, RESCUE_MESSAGE, RESCUE_CHARGES_MESSAGE])


static func condition_source_messages() -> PackedStringArray:
	# The English condition messages (localization/*.po hold EN / DE / PL).
	return PackedStringArray([LOW_HEALTH_MESSAGE, MOMENTUM_MESSAGE, DIRECT_HIT_NOTE, MISSING_HEALTH_MESSAGE,
		ISOLATION_MESSAGE, WOUNDED_TARGET_MESSAGE])


static func trait_rows(modifiers: Variant) -> PackedStringArray:
	# "+10% maximum health" per sanitized channel, in PassiveTraitSet order.
	var rows := PackedStringArray()
	var clean := TraitSet.sanitize_modifiers(modifiers)
	for channel in TraitSet.CHANNELS:
		if not clean.has(channel) or float(clean[channel]) == 0.0:
			continue
		var value := float(clean[channel])
		var signed := ("+" if value > 0.0 else "-") + LocText.format_number(absf(value) * 100.0, 0, 1)
		var params := {"value": signed}
		if channel == TraitSet.CHANNEL_ULTIMATE_CHARGE:
			params.merge(ultimate_params(value))
		rows.append(LocText.tr_format(String(TRAIT_CHANNEL_MESSAGES[channel]), params))
	return rows


static func ultimate_params(value: float) -> Dictionary:
	# The exact numbers of an ultimate_charge row, from UltimateCatalog: the
	# seconds one counted kill adds with the bonus (0.25 x 1.25 = 0.3125) and
	# without it, the full charge (90) and the kill share cap (30).
	var gain := clampf(1.0 + value, 1.0, TraitSet.MAX_FACTOR)
	return {"kill": LocText.format_number(UltimateCatalog.KILL_CHARGE_SECONDS * gain, 0, 4),
		"base": LocText.format_number(UltimateCatalog.KILL_CHARGE_SECONDS, 0, 4),
		"charge": LocText.format_number(UltimateCatalog.CHARGE_SECONDS, 0, 1),
		"cap": LocText.format_number(UltimateCatalog.KILL_CHARGE_CAP_SECONDS, 0, 1)}


static func source_messages() -> PackedStringArray:
	# The English trait messages (localization/*.po hold EN / DE / PL).
	var messages := PackedStringArray([TRAIT_NOTE])
	for channel in TraitSet.CHANNELS:
		messages.append(String(TRAIT_CHANNEL_MESSAGES[channel]))
	return messages


static func max_rank(passive_id: StringName) -> int:
	match passive_id:
		WardenRules.ID:
			return WardenRules.MAX_RANK
		SentinelRules.ID:
			return SentinelRules.MAX_RANK
		ScrapRules.ID:
			return ScrapRules.MAX_RANK
		TotemRules.ID:
			return TotemRules.MAX_RANK
		PhantomRules.ID:
			return PhantomRules.MAX_RANK
		SwarmRules.ID:
			return SwarmRules.MAX_RANK
	return 0


static func swarm_base_text() -> String:
	# The base form's exact numbers (CarrionSwarmRules), localized decimals.
	return LocText.tr_format("Base form: every {interval} s {birds} vultures dive through the largest visible group of enemies within {range} m, each raking {targets} enemy for {damage} damage; walls stop them. The same for every character; level-ups add up to {ranks} run ranks.",
		{"interval": LocText.format_number(SwarmRules.INTERVAL, 0, 1), "birds": SwarmRules.BASE_BIRDS,
			"range": LocText.format_number(SwarmRules.RANGE, 0, 1), "targets": SwarmRules.BASE_TARGETS,
			"damage": LocText.format_number(SwarmRules.DAMAGE, 0, 2), "ranks": SwarmRules.MAX_RANK})


static func phantom_base_text() -> String:
	# The base form's exact numbers (PhantomExecutionerRules), localized decimals.
	return LocText.tr_format("Base form: every {interval} s a phantom strikes the most wounded visible enemy within {range} m (lowest health share first, then the nearest) for {damage} damage; enemies at full health are ignored and walls block it. The same for every character; level-ups add up to {ranks} run ranks.",
		{"interval": LocText.format_number(PhantomRules.INTERVAL, 0, 1),
			"range": LocText.format_number(PhantomRules.RANGE, 0, 1),
			"damage": LocText.format_number(PhantomRules.BASE_DAMAGE, 0, 2), "ranks": PhantomRules.MAX_RANK})


static func totem_base_text() -> String:
	# The base form's exact numbers (ThunderTotemRules), localized decimals.
	return LocText.tr_format("Base form: a totem every {interval} s near you for {lifetime} s; it pulses every {period} s, and each chain strikes up to {targets} visible enemies ({range} m reach, {jump} m jumps, no enemy twice), {damage} damage each; walls block it. The same for every character; level-ups add up to {ranks} run ranks.",
		{"interval": LocText.format_number(TotemRules.SPAWN_INTERVAL, 0, 1),
			"lifetime": LocText.format_number(TotemRules.LIFETIME, 0, 1),
			"period": LocText.format_number(TotemRules.PULSE_PERIOD, 0, 1), "targets": TotemRules.BASE_TARGETS,
			"range": LocText.format_number(TotemRules.INITIAL_RANGE, 0, 1),
			"jump": LocText.format_number(TotemRules.JUMP_RANGE, 0, 1),
			"damage": LocText.format_number(TotemRules.DAMAGE, 0, 2), "ranks": TotemRules.MAX_RANK})


static func upgrade_ranks(passive_id: StringName) -> Dictionary:
	# {"max_rank", "ranks": [{"rank", "rows"}], "general": rows}. A row is an
	# UpgradePresentation row ({key, tone, text, before, after, primary}).
	var top := max_rank(passive_id)
	var per_rank: Array = []
	var seen := {}
	for rank in range(top):
		var rows: Array = UpgradePresentation.passive_rows(passive_id, rank)
		per_rank.append(rows)
		for row: Dictionary in rows:
			var key := StringName(row.get("key", &""))
			seen[key] = int(seen.get(key, 0)) + 1
	var general: Array = []
	var ranks: Array = []
	for index in range(per_rank.size()):
		var own: Array = []
		for row: Dictionary in per_rank[index]:
			var shared := top > 1 and int(seen.get(StringName(row.get("key", &"")), 0)) >= top
			if not shared:
				own.append(row)
			elif index == 0:
				general.append(row)
		ranks.append({"rank": index + 1, "rows": own})
	return {"max_rank": top, "ranks": ranks, "general": general}


static func scrap_base_text() -> String:
	# The base form's exact numbers (ScrapGuardiansRules), localized decimals.
	return LocText.tr_format("Base form: {shields} scrap shields on a {radius} m orbit share {charges} block charge; each block removes one enemy projectile, one charge returns every {seconds} s. No damage or reflection. The same for every character; level-ups add up to {ranks} run ranks.",
		{"shields": ScrapRules.BASE_SHIELDS, "radius": LocText.format_number(ScrapRules.ORBIT_RADIUS, 1, 1),
			"charges": ScrapRules.BASE_CAPACITY, "seconds": LocText.format_number(ScrapRules.BASE_RECHARGE, 0, 1),
			"ranks": ScrapRules.MAX_RANK})


static func sentinel_base_text() -> String:
	# The base form's exact numbers (SentinelRevolversRules), localized decimals.
	return LocText.tr_format("Base form: {revolvers} revolvers on a {radius} m orbit share one shot every {seconds} s at the nearest visible enemy within {range} m, {damage} damage per hit; walls block them. The same for every character; level-ups add up to {ranks} run ranks.",
		{"revolvers": SentinelRules.REVOLVERS, "radius": LocText.format_number(SentinelRules.ORBIT_RADIUS, 1, 1),
			"seconds": LocText.format_number(SentinelRules.BASE_INTERVAL, 1, 2),
			"range": LocText.format_number(SentinelRules.BASE_RANGE, 0, 1),
			"damage": LocText.format_number(SentinelRules.BASE_DAMAGE, 1, 2), "ranks": SentinelRules.MAX_RANK})


static func warden_base_text() -> String:
	# The base form's exact numbers (WardenBladesRules), localized decimals.
	return LocText.tr_format("Base form: {blades} blades on a {radius} m orbit, {damage} damage per hit, each enemy at most once every {seconds} s. The same for every character; level-ups add up to {ranks} run ranks.",
		{"blades": WardenRules.BASE_BLADES, "radius": LocText.format_number(WardenRules.BASE_RADIUS, 1, 1),
			"damage": LocText.format_number(WardenRules.BASE_DAMAGE, 1, 2),
			"seconds": LocText.format_number(WardenRules.HIT_COOLDOWN, 1, 1), "ranks": WardenRules.MAX_RANK})
