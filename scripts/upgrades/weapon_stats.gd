class_name WeaponStats
extends RefCounted

# ---------------------------------------------------------------------------
# WeaponStats: the FINAL numbers of one weapon after upgrades and caps.
#
# WHY THIS EXISTS (the "modifier service")
# Upgrades are data (UpgradeDefinition.rank_values). Something has to turn
# "Quickdraw rank 2 + Mastery rank 1" into "attack interval 0.162 s, damage
# 1.1". That is this script, and ONLY this script:
#   1. start every stat at its neutral value (multiply by 1, add 0 ...);
#   2. fold in each owned upgrade's contribution using STAT_RULES;
#   3. apply the weapon's base values;
#   4. clamp to the WeaponDefinition caps AND to the absolute HARD_* limits.
# Player, the upgrade previews and the "does this rank change anything?"
# check all call build(), so they can never disagree with each other.
#
# A NEW UPGRADE KIND
# Numeric variants need only a new .tres file. A new stat needs one entry in
# STAT_RULES, one field below, one line in _apply_modifiers() and, if it
# should appear on cards, one DISPLAY entry. Gameplay code then reads the
# field from the AttackPayload snapshot (scripts/upgrades/attack_payload.gd).
#
# THREAD/OWNERSHIP NOTES
# A WeaponStats is a plain value object, rebuilt whenever ranks change. It is
# never shared with in-flight projectiles: Player copies the numbers into an
# AttackPayload at the moment of attacking (a "snapshot").
# ---------------------------------------------------------------------------

# How several contributions to the same stat combine. Contributions are the
# TOTAL value of one upgrade at its current rank (see UpgradeDefinition).
const RULE_MUL := 0           # product of all values (neutral 1.0)
const RULE_ADD := 1           # sum of all values (neutral 0.0)
const RULE_MAX := 2           # the largest value (neutral 0.0)
const RULE_MIN_POSITIVE := 3  # the smallest value above zero (0.0 = "none")

# Every stat name an UpgradeDefinition may use. The catalog validation
# reports any other name as an error, so a typo cannot silently do nothing.
const STAT_RULES := {
	"insight_rank": RULE_MAX,         # perception only, never attack damage
	"interval_mult": RULE_MUL,        # attack interval multiplier
	"damage_mult": RULE_MUL,          # damage multiplier (also Mastery)
	"extra_projectiles": RULE_ADD,    # added projectiles / pellets
	"crit_chance": RULE_ADD,          # added critical chance (0..1)
	"pierce": RULE_ADD,               # extra targets per projectile
	"pierce_keep": RULE_MAX,          # damage kept per pierce (0..1)
	"ricochet": RULE_ADD,             # redirects to new targets
	"speed_mult": RULE_MUL,           # projectile speed multiplier
	"range_mult": RULE_MUL,           # projectile lifetime multiplier
	"execute_threshold": RULE_MAX,    # health fraction that counts as "low"
	"execute_mult": RULE_MAX,         # damage multiplier against low health
	"spread_mult": RULE_MUL,          # spread angle multiplier
	"knockback_add": RULE_ADD,        # flat knockback added to the base
	"knockback_mult": RULE_MUL,       # knockback multiplier
	"double_blast_chance": RULE_ADD,  # chance of a follow-up volley
	"reach_add": RULE_ADD,            # melee radius added (world units)
	"arc_add": RULE_ADD,              # melee arc added (degrees)
	"bleed_stacks": RULE_ADD,         # max bleed stacks per enemy
	"bleed_fraction": RULE_MAX,       # bleed damage per stack / hit damage
	"whirlwind_every": RULE_MIN_POSITIVE,  # every Nth swing is radial
	"dash_cooldown": RULE_MIN_POSITIVE,    # Sand Step cooldown (0 = no rank)
	"dash_distance": RULE_MAX,             # Sand Step distance
	# Hot Barrel: every Nth valid trigger pull fires ONE empowered salvo.
	"hot_barrel_every": RULE_MIN_POSITIVE,
	"hot_damage_mult": RULE_MAX,           # total salvo damage factor
	"hot_speed_mult": RULE_MAX,            # projectile speed factor (same range)
	# Heavy Impact: share of a REFERENCE pellet a shoved body deals on impact.
	"impact_fraction": RULE_MAX,
	# Soul Harvest: every Nth scythe kill grants a short walking-speed burst.
	"soul_harvest_every": RULE_MIN_POSITIVE,
	"soul_speed_mult": RULE_MAX,
	"soul_seconds": RULE_MAX,
	# Bleeding Edge: recipients of a bleeding kill's remaining bleed.
	"bleed_spread_targets": RULE_MAX,
	# CHARACTER SKILL EXPANSION (one consumer each, see the field comments).
	"steady_bonus": RULE_MAX,           # Steady Hand: additive bonus of the next trigger
	"powder_fraction": RULE_MAX,        # Powder Mark: explosion / reference volley
	"powder_radius": RULE_MAX,          # Powder Mark: explosion radius (m)
	"backpedal_bonus": RULE_MAX,        # Backpedal: additive walking bonus
	"shrapnel_count": RULE_MAX,         # Shrapnel Charge: shards per trigger
	"shrapnel_fraction": RULE_MAX,      # Shrapnel Charge: shared budget / volley
	"blood_path_seconds": RULE_MAX,     # Blood Path: bleed extension (s)
	"blood_path_fraction": RULE_MAX,    # Blood Path: trail damage / scythe hit
	"harvest_bonus": RULE_MAX,          # Harvest Swing: next swing bonus
}

# Absolute safety limits, independent of weapon data. Weapon caps are the
# designer's intended limits; these exist so that a mistyped .tres or a very
# high Mastery rank can still never create unbounded work or speed.
const HARD_MIN_INTERVAL := 0.05
const HARD_MAX_PROJECTILES := 15
const HARD_MAX_CRIT := 0.5
const HARD_MAX_PIERCE := 4
const HARD_MAX_RICOCHET := 4
const HARD_MAX_SPEED := 64.0
const HARD_MAX_RANGE := 100.0
const HARD_MIN_SPREAD := 4.0
const HARD_MAX_KNOCKBACK := 12.0
const HARD_MAX_DOUBLE_BLAST := 0.5
const HARD_MAX_REACH := 6.0
const HARD_MAX_ARC := 300.0
const HARD_MAX_BLEED_STACKS := 5
const HARD_MAX_BLEED_FRACTION := 1.0
const HARD_MIN_WHIRLWIND_EVERY := 2
const HARD_MIN_DASH_COOLDOWN := 1.0
const HARD_MAX_DASH_DISTANCE := 8.0
const HARD_MAX_EXECUTE_THRESHOLD := 0.75
const HARD_MAX_EXECUTE_MULT := 3.0
# SPECIAL SPEED ALLOWANCE (Hot Barrel). An empowered salvo may fly faster
# than the weapon's ORDINARY cap, but never beyond this factor of that cap
# and never beyond HARD_MAX_SPEED (pistol: ordinary 32 -> hot 64). Its
# lifetime shrinks so the range stays the ordinary range.
const HARD_MAX_SPECIAL_SPEED_FACTOR := 2.0
const HARD_MIN_HOT_BARREL_EVERY := 2
const HARD_MAX_HOT_DAMAGE_MULT := 3.0
const HARD_MAX_IMPACT_FRACTION := 1.0
const HARD_MIN_SOUL_HARVEST_EVERY := 2
const HARD_MAX_SOUL_SPEED_MULT := 1.5
const HARD_MAX_SOUL_SECONDS := 3.0
const HARD_MAX_BLEED_SPREAD_TARGETS := 3
const HARD_MAX_BLEED_SPREAD_RADIUS := 6.0
# Character Skill Expansion safety limits (the shipped ranks stay below them).
# Steady Hand never adds more than +100 %, so together with Hot Barrel's
# +100 % one trigger stays within HARD_MAX_HOT_DAMAGE_MULT (3.0).
const HARD_MAX_STEADY_BONUS := 1.0
const HARD_MAX_POWDER_FRACTION := 1.5
const HARD_MAX_POWDER_RADIUS := 3.0
const HARD_MAX_BACKPEDAL_BONUS := 0.5
const HARD_MAX_SHRAPNEL_COUNT := 4
const HARD_MAX_SHRAPNEL_FRACTION := 1.0
const HARD_MAX_BLOOD_PATH_SECONDS := 2.0
const HARD_MAX_BLOOD_PATH_FRACTION := 1.0
const HARD_MAX_HARVEST_BONUS := 1.0
# Character Skill Expansion rules shared by gameplay (Player,
# CombatController) and the card text (UpgradePresentation), so the two can
# never disagree. Approved starting values (rank document, 6 Dec 2026).
const STEADY_CHARGE_SECONDS := 1.0      # stand still this long (active time)
const BACKPEDAL_SECONDS := 0.4          # walking burst after a backing trigger
const BACKPEDAL_LOCK_SECONDS := 0.5     # minimum time between two bursts
const BACKPEDAL_MAX_ANGLE := 60.0       # degrees from the opposite of the aim
const HARVEST_MIN_TARGETS := 3          # distinct direct targets of one swing

# Fields shown on upgrade cards, in display order: [field, label, format].
# Formats: "s" seconds, "f2" two decimals, "i" integer, "deg" degrees,
# "m" world units, "pct" percent, "x" multiplier, "ups" units per second,
# "swing" every N swings. A value of 0 in OFF_WHEN_ZERO prints "off".
const DISPLAY := [
	["insight_rank", "upgrade_menu.insight_stage", "i"],
	["interval", "upgrade_menu.attack_interval", "s"],
	["damage", "upgrade_menu.damage_per_hit", "f2"],
	["projectile_count", "upgrade_menu.projectiles", "i"],
	["spread_degrees", "upgrade_menu.spread", "deg"],
	["projectile_speed", "upgrade_menu.bullet_speed", "ups"],
	["projectile_range", "upgrade_menu.range", "m"],
	["crit_chance", "upgrade_menu.critical_chance", "pct"],
	["pierce", "upgrade_menu.extra_targets_pierced", "i"],
	["pierce_damage_keep", "upgrade_menu.damage_kept_per_pierce", "pct"],
	["ricochet", "upgrade_menu.ricochets", "i"],
	["execute_threshold", "upgrade_menu.execute_below_health", "pct"],
	["execute_damage_mult", "upgrade_menu.execute_damage", "x"],
	["knockback", "upgrade_menu.knockback", "f1"],
	["double_blast_chance", "upgrade_menu.double_blast_chance", "pct"],
	["melee_reach", "upgrade_menu.reach", "m"],
	["arc_degrees", "upgrade_menu.arc", "deg"],
	["bleed_stacks", "upgrade_menu.bleed_stacks", "i"],
	["bleed_fraction", "upgrade_menu.bleed_per_stack", "pct_hit"],
	["whirlwind_every", "upgrade_menu.whirlwind", "swing"],
	["bleed_spread_targets", "upgrade_menu.bleed_spread_targets", "i"],
	["dash_distance", "upgrade_menu.dash_distance", "m"],
	["dash_cooldown", "upgrade_menu.dash_cooldown", "s"],
	["hot_barrel_every", "upgrade_menu.hot_barrel", "shot"],
	["hot_damage_mult", "upgrade_menu.hot_salvo_damage", "x"],
	["hot_projectile_speed", "upgrade_menu.hot_salvo_speed", "ups"],
	["impact_damage", "upgrade_menu.impact_damage", "f2"],
	["soul_harvest_every", "upgrade_menu.soul_harvest", "kill"],
	["soul_speed_mult", "upgrade_menu.harvest_walk_speed", "x"],
	["soul_seconds", "upgrade_menu.harvest_duration", "s"],
	["steady_hand_bonus", "skill.steady_hand_bonus", "pct"],
	["powder_mark_fraction", "skill.powder_mark_blast", "pct"],
	["powder_mark_radius", "skill.powder_mark_radius", "m"],
	["backpedal_speed_bonus", "skill.backpedal_walk_speed", "pct"],
	["shrapnel_count", "skill.shrapnel_per_shot", "i"],
	["shrapnel_fraction", "skill.shrapnel_damage", "pct"],
	["blood_path_seconds", "skill.blood_path_bleed_extension", "s"],
	["blood_path_fraction", "skill.blood_path_trail_damage", "pct"],
	["harvest_swing_bonus", "skill.harvest_swing_bonus", "pct"],
]
const OFF_WHEN_ZERO := ["crit_chance", "pierce", "ricochet", "execute_threshold", "knockback",
	"double_blast_chance", "bleed_stacks", "bleed_fraction", "whirlwind_every", "dash_distance", "dash_cooldown",
	"bleed_spread_targets", "hot_barrel_every", "hot_damage_mult", "hot_projectile_speed", "impact_damage",
	"soul_harvest_every", "soul_speed_mult", "soul_seconds", "steady_hand_bonus", "powder_mark_fraction",
	"powder_mark_radius", "backpedal_speed_bonus", "shrapnel_count", "shrapnel_fraction", "blood_path_seconds",
	"blood_path_fraction", "harvest_swing_bonus"]

# ---------------------------------------------------------------- fields --
# Cadence and damage (all weapons).
var interval: float = 0.5
# Exposed to previews/eligibility; Arena copies the purchased stage into
# RunState.insight. It is intentionally absent from attack payloads.
var insight_rank: int = 0
# x100 enemy-health unit (scripts/combat/health_scale.gd): from_weapon() overwrites it
# with the weapon's damage (Pistol 100); the default is one base point.
var damage: float = 100.0
var crit_chance: float = 0.0
var crit_multiplier: float = 2.0
var execute_threshold: float = 0.0
var execute_damage_mult: float = 1.0
var knockback: float = 0.0
# Projectile weapons.
var projectile_count: int = 0
var spread_degrees: float = 0.0
var projectile_speed: float = 32.0
var projectile_lifetime: float = 1.0
var projectile_range: float = 32.0
var pierce: int = 0
var pierce_damage_keep: float = 1.0
var ricochet: int = 0
var ricochet_range: float = 0.0
var ricochet_damage_keep: float = 1.0
var double_blast_chance: float = 0.0
var double_blast_pellet_fraction: float = 0.6
var double_blast_delay: float = 0.12
# Melee weapons.
var melee_reach: float = 0.0
var arc_degrees: float = 0.0
var bleed_stacks: int = 0
var bleed_fraction: float = 0.0
var bleed_duration: float = 2.0
var whirlwind_every: int = 0
# Bleeding Edge death spread (0 = off; see scripts/combat/bleed_spread.gd).
var bleed_spread_targets: int = 0
var bleed_spread_radius: float = 0.0
# Sand Step dash (0 cooldown = no dash). Weapon base values (Desert Reaper:
# owned from the start) combined with Sand Step ranks.
var dash_distance: float = 0.0
var dash_cooldown: float = 0.0
# HOT BARREL (projectile weapons; 0 = off). Every hot_barrel_every-th valid
# trigger pull fires ONE empowered salvo: hot_damage_mult x the per-projectile
# damage (so a Split Shot fan still shares the doubled budget), flying at
# hot_projectile_speed for hot_projectile_lifetime, i.e. the ordinary range.
var hot_barrel_every: int = 0
var hot_damage_mult: float = 0.0
var hot_projectile_speed: float = 0.0
var hot_projectile_lifetime: float = 0.0
# HEAVY IMPACT (projectile weapons with knockback; 0 = off). Damage a shoved
# enemy deals to the first enemy body it slams into: impact_fraction of a
# REFERENCE pellet = the salvo's noncritical budget after damage upgrades /
# the weapon's BASE projectile count (refresh_derived()).
var impact_fraction: float = 0.0
var impact_damage: float = 0.0
# SOUL HARVEST (0 = off): every soul_harvest_every-th scythe kill multiplies
# WALKING speed by soul_speed_mult for soul_seconds (refresh, never stack).
var soul_harvest_every: int = 0
var soul_speed_mult: float = 0.0
var soul_seconds: float = 0.0
# CHARACTER SKILL EXPANSION (0 = skill not owned). Every secondary amount is
# a FRACTION of reference_volley(): the noncritical normal damage of one
# trigger (projectile weapons: the whole volley budget shared by its bullets
# or pellets; melee: one scythe hit) after ordinary upgrades, mutations and
# the blessing factor, i.e. after the existing damage rule applied them ONCE.
# Temporary overloads (Hot Barrel, Steady Hand, Harvest Swing) and critical
# hits are never part of it. Consumers: Player (Steady Hand, Backpedal,
# Harvest Swing), scripts/combat/powder_marks.gd, shrapnel_field.gd and
# blood_trail.gd.
#   steady_hand_bonus      +x of ONE whole trigger after 1 s standing still
#   powder_mark_fraction   explosion damage / reference volley
#   powder_mark_radius     explosion radius (m)
#   backpedal_speed_bonus  additive walking bonus for 0.4 s after a trigger
#   shrapnel_count         selected pellets per trigger that leave a shard
#   shrapnel_fraction      the shards' SHARED budget / reference volley
#   blood_path_seconds     bleed extension per contacted bleeding enemy
#   blood_path_fraction    trail damage / reference scythe hit
#   harvest_swing_bonus    +x direct damage of the next swing
var steady_hand_bonus: float = 0.0
var powder_mark_fraction: float = 0.0
var powder_mark_radius: float = 0.0
var backpedal_speed_bonus: float = 0.0
var shrapnel_count: int = 0
var shrapnel_fraction: float = 0.0
var blood_path_seconds: float = 0.0
var blood_path_fraction: float = 0.0
var harvest_swing_bonus: float = 0.0
# MUTATION POOL (MutationState.apply_factors; neutral without mutations).
# The combined additive factors applied to THIS build (diagnostics/previews),
# and Predatory Hunger's per-hit damages for targets within / beyond
# near_radius of the attack origin (0 = no distance rule; then both equal
# `damage`). scale_damage() keeps all three in step (Desert Hunter).
var mutation_damage_factor: float = 1.0
var mutation_rate_factor: float = 1.0
var near_radius: float = 0.0
# x100 health-unit defaults (one base point = 100), like `damage`.
var near_damage: float = 100.0
var far_damage: float = 100.0
# CARDLESS TRAITS (presentation only; UpgradeState CARDLESS TRAIT DAMAGE
# PREVIEW): the unconditional trait weapon-damage factor of the run (Glass
# Cannon), 1.0 = none. It is NEVER part of `damage`, reference_volley() or any
# derived value; only shown_damage() and get_field_value("damage") (the card's
# "Damage per hit") include it, so a preview equals a real direct hit.
var trait_damage_factor: float = 1.0


static func build(weapon: WeaponDefinition, ranks: Dictionary, definitions: Array,
		meta_damage_multiplier: float = 1.0) -> WeaponStats:
	# ranks: upgrade id (StringName) -> owned rank (int). definitions: the
	# UpgradeDefinitions that may contribute (normally the character's pool).
	# Unknown IDs in ranks are ignored; zero ranks contribute nothing.
	# meta_damage_multiplier: the run's FROZEN permanent skill tree damage
	# total (SkillTreeBuild, 1.0 = neutral; docs/ARCHITECTURE.md "Skill trees"). It joins the
	# damage_mult product ONCE, next to the run's upgrades, before the weapon
	# rules (Split Shot volley division, pellets, caps) and before the
	# mutation / blessing factors, so every per-hit, bleed, secondary and
	# Ultimate reference (reference_volley) follows it exactly once. A
	# non-finite or below-neutral value is ignored (neutral stays bit-exact).
	var modifiers := neutral_modifiers()
	for definition in definitions:
		var upgrade := definition as UpgradeDefinition
		if upgrade == null:
			continue
		var rank: int = int(ranks.get(upgrade.id, 0))
		if rank <= 0:
			continue
		if not upgrade.is_uncapped():
			rank = mini(rank, upgrade.max_rank)
		for stat in upgrade.get_stat_names():
			if not STAT_RULES.has(stat):
				# Reported by UpgradeCatalog.validate(); never crash a run.
				continue
			modifiers[stat] = _combine(int(STAT_RULES[stat]), float(modifiers[stat]), upgrade.get_value(stat, rank))
	if is_finite(meta_damage_multiplier) and meta_damage_multiplier > 1.0:
		modifiers["damage_mult"] = float(modifiers["damage_mult"]) * meta_damage_multiplier
	var stats := WeaponStats.new()
	stats._apply_modifiers(weapon, modifiers)
	stats.near_damage = stats.damage
	stats.far_damage = stats.damage
	stats.refresh_derived(weapon)
	return stats


func scale_damage(factor: float) -> void:
	# A separate multiplier applied AFTER the mutation factors (the temporary
	# Desert Hunter blessing): scales the distance-neutral and both distance
	# per-hit damages once, so a Predatory Hunger payload stays consistent.
	if not is_finite(factor) or factor < 0.0:
		return
	damage *= factor
	near_damage *= factor
	far_damage *= factor


static func neutral_modifiers() -> Dictionary:
	# Starting value of every stat before any upgrade contributes.
	var modifiers := {}
	for stat in STAT_RULES.keys():
		modifiers[stat] = 1.0 if int(STAT_RULES[stat]) == RULE_MUL else 0.0
	return modifiers


static func _combine(rule: int, current: float, value: float) -> float:
	match rule:
		RULE_MUL:
			return current * value
		RULE_ADD:
			return current + value
		RULE_MAX:
			return maxf(current, value)
		RULE_MIN_POSITIVE:
			if value <= 0.0:
				return current
			return value if current <= 0.0 else minf(current, value)
	return current


func _apply_modifiers(weapon: WeaponDefinition, m: Dictionary) -> void:
	insight_rank = clampi(roundi(float(m["insight_rank"])), 0, 3)
	# Base value -> modified value -> weapon cap -> absolute hard limit.
	# Every line clamps in the direction that would otherwise be unbounded.
	interval = maxf(maxf(weapon.minimum_interval, HARD_MIN_INTERVAL), weapon.base_interval * float(m["interval_mult"]))
	damage = maxf(0.0, weapon.damage * float(m["damage_mult"]))
	crit_multiplier = maxf(1.0, weapon.crit_multiplier)
	crit_chance = clampf(float(m["crit_chance"]), 0.0, minf(weapon.max_crit_chance, HARD_MAX_CRIT))
	execute_threshold = clampf(float(m["execute_threshold"]), 0.0, HARD_MAX_EXECUTE_THRESHOLD)
	execute_damage_mult = clampf(maxf(1.0, float(m["execute_mult"])), 1.0, HARD_MAX_EXECUTE_MULT)
	knockback = clampf((weapon.knockback + float(m["knockback_add"])) * float(m["knockback_mult"]),
		0.0, minf(weapon.max_knockback, HARD_MAX_KNOCKBACK))

	if weapon.attack_style == WeaponDefinition.AttackStyle.PROJECTILE:
		var count_cap := mini(weapon.max_projectiles, HARD_MAX_PROJECTILES)
		projectile_count = clampi(weapon.projectiles + roundi(float(m["extra_projectiles"])), 1, maxi(1, count_cap))
		# Conserve the volley damage budget after all damage upgrades and the
		# final projectile cap. Previews and attack snapshots use this same value.
		if weapon.share_damage_across_projectiles:
			damage /= float(projectile_count)
		spread_degrees = maxf(minf(weapon.min_spread_degrees, weapon.spread_degrees), weapon.spread_degrees * float(m["spread_mult"]))
		spread_degrees = maxf(minf(HARD_MIN_SPREAD, weapon.spread_degrees), spread_degrees)
		projectile_speed = clampf(weapon.projectile_speed * float(m["speed_mult"]), 1.0,
			minf(maxf(weapon.max_projectile_speed, weapon.projectile_speed), HARD_MAX_SPEED))
		projectile_lifetime = maxf(0.05, weapon.projectile_lifetime * float(m["range_mult"]))
		# Range is speed * lifetime. Shorten the lifetime if the cap is hit, so
		# extra speed never turns into unbounded reach.
		var range_cap := minf(maxf(weapon.max_projectile_range, 1.0), HARD_MAX_RANGE)
		if projectile_speed * projectile_lifetime > range_cap:
			projectile_lifetime = range_cap / projectile_speed
		projectile_range = projectile_speed * projectile_lifetime
		# HOT BARREL: the special allowance is at most HARD_MAX_SPECIAL_SPEED_FACTOR
		# x the ORDINARY cap and never above HARD_MAX_SPEED; the lifetime keeps
		# the ordinary range exactly (never more reach, only less flight time).
		var hot_every := roundi(float(m["hot_barrel_every"]))
		if hot_every > 0:
			hot_barrel_every = maxi(hot_every, HARD_MIN_HOT_BARREL_EVERY)
			hot_damage_mult = clampf(maxf(1.0, float(m["hot_damage_mult"])), 1.0, HARD_MAX_HOT_DAMAGE_MULT)
			var ordinary_cap := minf(maxf(weapon.max_projectile_speed, weapon.projectile_speed), HARD_MAX_SPEED)
			var special_cap := minf(ordinary_cap * HARD_MAX_SPECIAL_SPEED_FACTOR, HARD_MAX_SPEED)
			var speed_factor := clampf(maxf(1.0, float(m["hot_speed_mult"])), 1.0, HARD_MAX_SPECIAL_SPEED_FACTOR)
			hot_projectile_speed = clampf(projectile_speed * speed_factor, projectile_speed, maxf(special_cap, projectile_speed))
			hot_projectile_lifetime = maxf(0.02, projectile_range / hot_projectile_speed)
		impact_fraction = clampf(float(m["impact_fraction"]), 0.0, HARD_MAX_IMPACT_FRACTION)
		pierce = clampi(roundi(float(m["pierce"])), 0, mini(weapon.max_pierce, HARD_MAX_PIERCE))
		pierce_damage_keep = clampf(maxf(weapon.pierce_damage_keep, float(m["pierce_keep"])), 0.1, 1.0)
		ricochet = clampi(roundi(float(m["ricochet"])), 0, mini(weapon.max_ricochets, HARD_MAX_RICOCHET))
		ricochet_range = maxf(0.0, weapon.ricochet_range)
		ricochet_damage_keep = clampf(weapon.ricochet_damage_keep, 0.1, 1.0)
		double_blast_chance = clampf(float(m["double_blast_chance"]), 0.0,
			minf(weapon.max_double_blast_chance, HARD_MAX_DOUBLE_BLAST))
		double_blast_pellet_fraction = clampf(weapon.double_blast_pellet_fraction, 0.1, 1.0)
		double_blast_delay = clampf(weapon.double_blast_delay, 0.02, 0.5)
		# Character Skill Expansion (projectile weapons).
		steady_hand_bonus = clampf(float(m["steady_bonus"]), 0.0, HARD_MAX_STEADY_BONUS)
		powder_mark_fraction = clampf(float(m["powder_fraction"]), 0.0, HARD_MAX_POWDER_FRACTION)
		if powder_mark_fraction > 0.0:
			powder_mark_radius = clampf(float(m["powder_radius"]), 0.5, HARD_MAX_POWDER_RADIUS)
		backpedal_speed_bonus = clampf(float(m["backpedal_bonus"]), 0.0, HARD_MAX_BACKPEDAL_BONUS)
		shrapnel_count = clampi(roundi(float(m["shrapnel_count"])), 0, mini(HARD_MAX_SHRAPNEL_COUNT, projectile_count))
		if shrapnel_count > 0:
			shrapnel_fraction = clampf(float(m["shrapnel_fraction"]), 0.0, HARD_MAX_SHRAPNEL_FRACTION)
	else:
		melee_reach = clampf(weapon.melee_reach + float(m["reach_add"]), 0.5,
			minf(maxf(weapon.max_melee_reach, weapon.melee_reach), HARD_MAX_REACH))
		arc_degrees = clampf(weapon.arc_degrees + float(m["arc_add"]), 10.0,
			minf(maxf(weapon.max_arc_degrees, weapon.arc_degrees), HARD_MAX_ARC))
		bleed_stacks = clampi(roundi(float(m["bleed_stacks"])), 0, mini(weapon.max_bleed_stacks, HARD_MAX_BLEED_STACKS))
		bleed_fraction = clampf(float(m["bleed_fraction"]), 0.0, HARD_MAX_BLEED_FRACTION) if bleed_stacks > 0 else 0.0
		bleed_duration = clampf(weapon.bleed_duration, 0.5, 6.0)
		var every := roundi(float(m["whirlwind_every"]))
		whirlwind_every = 0 if every <= 0 else maxi(every, maxi(weapon.min_whirlwind_every, HARD_MIN_WHIRLWIND_EVERY))
		# Spread needs bleed itself; the weapon's own cap and the hard cap bound it.
		if bleed_stacks > 0:
			bleed_spread_targets = clampi(roundi(float(m["bleed_spread_targets"])), 0,
				mini(weapon.max_bleed_spread_targets, HARD_MAX_BLEED_SPREAD_TARGETS))
		if bleed_spread_targets > 0:
			bleed_spread_radius = clampf(weapon.bleed_spread_radius, 0.5, HARD_MAX_BLEED_SPREAD_RADIUS)
		# Harvest Swing (melee): the next swing's direct-damage bonus.
		harvest_swing_bonus = clampf(float(m["harvest_bonus"]), 0.0, HARD_MAX_HARVEST_BONUS)

	# Sand Step is independent of the attack style. The weapon's BASE dash (a
	# free ability, no skill slot) and Sand Step ranks combine with the same
	# rules as two upgrades: the shortest positive cooldown, the longest
	# distance. 0 everywhere = no dash (every other character).
	var cooldown := _combine(RULE_MIN_POSITIVE, maxf(0.0, weapon.base_dash_cooldown), float(m["dash_cooldown"]))
	if cooldown > 0.0:
		dash_cooldown = maxf(cooldown, HARD_MIN_DASH_COOLDOWN)
		dash_distance = clampf(maxf(weapon.base_dash_distance, float(m["dash_distance"])), 1.0, HARD_MAX_DASH_DISTANCE)
	else:
		dash_cooldown = 0.0
		dash_distance = 0.0

	# Blood Path rides on the existing Sand Step dash and on the scythe's own
	# bleed: without both it has nothing to extend (and is never offered as
	# a no-effect rank). Its prerequisite (Bleeding Edge 1) is data.
	if weapon.attack_style != WeaponDefinition.AttackStyle.PROJECTILE and bleed_stacks > 0 and dash_cooldown > 0.0:
		blood_path_seconds = clampf(float(m["blood_path_seconds"]), 0.0, HARD_MAX_BLOOD_PATH_SECONDS)
		if blood_path_seconds > 0.0:
			blood_path_fraction = clampf(float(m["blood_path_fraction"]), 0.0, HARD_MAX_BLOOD_PATH_FRACTION)

	# Soul Harvest is a kill counter, independent of the attack style as well.
	var harvest := roundi(float(m["soul_harvest_every"]))
	if harvest > 0:
		soul_harvest_every = maxi(harvest, HARD_MIN_SOUL_HARVEST_EVERY)
		soul_speed_mult = clampf(maxf(1.0, float(m["soul_speed_mult"])), 1.0, HARD_MAX_SOUL_SPEED_MULT)
		soul_seconds = clampf(float(m["soul_seconds"]), 0.1, HARD_MAX_SOUL_SECONDS)


func refresh_derived(weapon: WeaponDefinition) -> void:
	# Values derived from the FINAL damage. build() calls this, and
	# UpgradeState calls it again after run mutations scaled the damage, so
	# previews, eligibility and attacks always agree. Idempotent.
	# MUTATION POOL: Heavy Impact derives from the DISTANCE-NEUTRAL `damage`
	# (unconditional mutation deltas + the Plague Core condition of this
	# build). It is one per-TRIGGER budget shared by every pellet, Pierce hit
	# and the Double Blast follow-up, so Predatory Hunger's per-target
	# near/far bucket never applies to it (no per-hit context variants, no
	# recalculation of an armed budget).
	impact_damage = 0.0
	if weapon == null or impact_fraction <= 0.0 or knockback <= 0.0 \
			or weapon.attack_style != WeaponDefinition.AttackStyle.PROJECTILE:
		return
	# REFERENCE pellet: the noncritical salvo budget after damage upgrades,
	# divided by the weapon's BASE count, never by the enlarged current count
	# (Extra Pellets neither weakens it nor multiplies how often it can proc).
	var reference_pellet := damage
	if weapon.share_damage_across_projectiles:
		reference_pellet = damage * float(projectile_count) / float(maxi(1, weapon.projectiles))
	impact_damage = maxf(0.0, impact_fraction * reference_pellet)


func has_dash() -> bool:
	return dash_cooldown > 0.0


func reference_volley() -> float:
	# The SHARED reference budget of the Character Skill Expansion: the
	# noncritical normal damage of ONE trigger after ordinary upgrades (and
	# the mutation/blessing factor the existing damage rule already applied
	# once). Projectile weapons: per-projectile damage x the final count, i.e.
	# exactly the volley budget Split Shot / pellets divide. Melee: one hit.
	# Distance-neutral (Predatory Hunger's near/far buckets never apply).
	if projectile_count > 0:
		return maxf(0.0, damage * float(projectile_count))
	return maxf(0.0, damage)


func get_field_value(field: String) -> float:
	# Numeric read access by name for previews, tests and the no-effect check.
	# "damage" is the SHOWN per-hit damage (shown_damage); bit-exact `damage`
	# without a trait.
	if field == "damage":
		return shown_damage()
	return float(get(field))


func shown_damage() -> float:
	# The direct per-hit damage a card shows: `damage` x the unconditional
	# trait factor (see trait_damage_factor); exactly `damage` when neutral.
	if trait_damage_factor == 1.0 or not is_finite(trait_damage_factor) or trait_damage_factor <= 0.0:
		return damage
	return damage * trait_damage_factor


func differs_from(other: WeaponStats) -> bool:
	return not changed_fields(other).is_empty()


func changed_fields(other: WeaponStats) -> PackedStringArray:
	# Every DISPLAY field whose value differs. Every gameplay-relevant stat is
	# listed in DISPLAY, so "no changed field" means "this rank is useless".
	# is_equal_approx ignores float noise such as 0.81 vs 0.8100001.
	var changed := PackedStringArray()
	for entry in DISPLAY:
		var field: String = entry[0]
		if not is_equal_approx(get_field_value(field), other.get_field_value(field)):
			changed.append(field)
	return changed


func describe_changes(after: WeaponStats) -> PackedStringArray:
	# "Label: before -> after" for every changed field, in DISPLAY order.
	# Labels and units are translated at the moment of display
	# (the upgrade menu calls this while drawing). Numbers keep the same
	# precision as before; in English the text is unchanged.
	var lines := PackedStringArray()
	for entry in DISPLAY:
		var field: String = entry[0]
		var before_value := get_field_value(field)
		var after_value := after.get_field_value(field)
		if is_equal_approx(before_value, after_value):
			continue
		lines.append(LocText.tr_format("upgrade_menu.stat_before_after", {
			"stat": LocText.msg(String(entry[1])),
			"before": format_value(field, String(entry[2]), before_value),
			"after": format_value(field, String(entry[2]), after_value)}))
	return lines


static func display_label(field: String) -> String:
	# The English source label of a DISPLAY field ("" when unknown).
	for entry in DISPLAY:
		if String(entry[0]) == field:
			return String(entry[1])
	return ""


static func format_value(field: String, kind: String, value: float) -> String:
	# Unit patterns are source messages so languages can reorder or respace
	# them ("{value} m", "{value}%"); the number itself is preformatted.
	if is_zero_approx(value) and OFF_WHEN_ZERO.has(field):
		return LocText.translate("upgrade_menu.off")
	match kind:
		"s":
			return LocText.tr_format("upgrade_menu.value_s", {"value": "%.2f" % value})
		"f1":
			return "%.1f" % value
		"f2":
			return "%.2f" % value
		"i":
			return "%d" % roundi(value)
		"deg":
			return LocText.tr_format("upgrade_menu.value_deg", {"value": roundi(value)})
		"m":
			return LocText.tr_format("upgrade_menu.value_m", {"value": "%.1f" % value})
		"ups":
			return LocText.tr_format("upgrade_menu.value_s_2", {"value": "%.0f" % value})
		"pct":
			return LocText.tr_format("options.value_percent", {"value": roundi(value * 100.0)})
		"pct_hit":
			return LocText.tr_format("upgrade_menu.value_percent_of_hit", {"value": roundi(value * 100.0)})
		"x":
			return LocText.tr_format("upgrade_menu.x_value", {"value": "%.2f" % value})
		"swing":
			return LocText.tr_format("upgrade_menu.every_count_swings", {"count": roundi(value)})
		"shot":
			return LocText.tr_format("upgrade_menu.every_count_shots", {"count": roundi(value)})
		"kill":
			return LocText.tr_format("upgrade_menu.every_count_kills", {"count": roundi(value)})
	return "%.2f" % value
