class_name AttackPayload
extends RefCounted

# ---------------------------------------------------------------------------
# AttackPayload: a frozen SNAPSHOT of everything one attack trigger needs.
#
# WHY A SNAPSHOT
# Player builds one payload at the moment the attack starts and hands it to
# the arena through shot_requested / melee_requested. Bullets keep a
# reference for their whole flight. If the player picks an upgrade while a
# bullet is still flying (the upgrade modal can open between two physics
# steps), that bullet keeps the damage, pierce and ricochet budget it was
# fired with; only the NEXT trigger uses the new stats. Nothing ever writes
# to a payload after Player.emit(), so sharing one instance between the
# five pellets of a shotgun blast is safe.
#
# ONE DAMAGE FORMULA
# hit_damage() is the single place where final damage is decided:
#   base = damage x damage_scale (damage_scale is 1.0 for normal attacks)
#   chain falloff (pierce / ricochet, chain_scale from bullet.gd), applied
#                 only to the part of base ABOVE CHAIN_DAMAGE_FLOOR
#   x crit_multiplier       (if this projectile rolled a critical hit)
#   x execute_damage_mult   (if the target is at or below execute_threshold)
# Execution only MULTIPLIES damage. It never sets health to zero, so a
# boss with a large health pool is damaged, not instantly killed.
#
# WHY FALLOFF STOPS AT 100 DAMAGE (balance decision; x100 enemy-health unit, see
# scripts/combat/health_scale.gd: the base 1.0 x 100)
# Walkers and Runners, most of every wave, have exactly 100 health, and the
# rank-zero basic weapons deal at least 100 per projectile. A plain multiplicative falloff
# (100 x 0.68) would let a "piercing" bullet pass through a row of Walkers
# without killing the second one, which reads as broken. So a chained hit
# keeps min(base, 100) in full and only the BONUS damage above it falls off:
#   pistol 100, any chain          -> 100 (still kills Walkers)
#   Heavy Rounds 5 (250), keep 0.6 -> 100 + 150 x 0.6 = 190 on the 2nd target
# Split Shot and Extra Pellets may produce sub-100 damage: keeping min(base, 100) never
# raises those fractional hits to 100.
# Falloff therefore bounds upgraded damage against Tanks and bosses,
# which is what it exists for.
#
# NO RECURSIVE PROCS
# Payload flags make secondary effects explicit:
#   is_follow_up  this is a Double Blast volley and may not roll another one;
#   is_whirlwind  this swing is the radial Whirlwind (counted as one attack).
#   empowered     a Hot Barrel salvo (make_empowered); never re-empowered,
#                 and its Double Blast follow-up (if any) is never empowered.
# Bleed ticks do not use a payload at all (enemy.gd calls take_hit directly
# with proc-free damage), so bleed can never apply more bleed.
#
# MUTATION POOL (frozen with the snapshot)
# `damage` already contains the unconditional mutation deltas and the Plague
# Core condition at the moment of the trigger. With Predatory Hunger the
# snapshot also carries near_damage / far_damage and near_radius; the caller
# passes the attack ORIGIN (a bullet's own spawn point, a swing's origin at
# swing start) and hit_damage() picks per TARGET by horizontal distance
# (<= near_radius near, otherwise far). Mutation factors are therefore
# applied ONCE to the per-hit budget before chain falloff / crit / execute;
# Split Shot and pellets keep dividing the same budget. Inheritance:
#   pierce / ricochet  the same bullet: same origin, per struck target
#   bleed              the ACTUAL hit amount (near or far) x bleed_fraction
#   Hot Barrel         make_empowered scales damage, near and far alike
#   Double Blast       make_follow_up copies the trigger's frozen factors;
#                      its bullets measure from their own (later) spawn point
#   Heavy Impact       the trigger's distance-neutral budget (WeaponStats)
# A moving player or a later infection change never alters an existing
# payload; nothing rebuilds global stats per target.
#
# THE ONE SHARED MUTABLE PART: `impact`
# Heavy Impact's per-trigger budget (scripts/combat/impact_context.gd) is a
# reference shared on purpose by every pellet, Pierce hit and the Double Blast
# follow-up of ONE trigger, so the "at most 3 impacts per trigger" rule holds
# across all of them. Every numeric field above remains a frozen snapshot.
# Shrapnel Charge's per-trigger pellet selection (`shrapnel`, scripts/combat/
# shrapnel_context.gd) is the second one; it is attached to the trigger's
# primary salvo ONLY and never copied, so a Double Blast follow-up never
# leaves shards.
#
# CHARACTER SKILL EXPANSION (frozen with the snapshot)
#   attack_id         the Player's unique action id of this trigger/swing
#                     (never a physics frame or an object id). A Double Blast
#                     follow-up keeps its trigger's id (one trigger).
#   reference_damage  WeaponStats.reference_volley() at the trigger: the
#                     noncritical normal budget BEFORE temporary overloads.
#                     make_boosted() never changes it, so Hot Barrel, Steady
#                     Hand and Harvest Swing never enter secondary damage.
#   powder_*          the Powder Mark allowance of this trigger (0 = none)
#   steady_bonus      Steady Hand's additive bonus applied to THIS salvo
#   harvest_bonus     Harvest Swing's bonus on this swing's DIRECT damage
#                     (CombatController.perform_melee; never on its bleed)
# ---------------------------------------------------------------------------

const ImpactContext := preload("res://scripts/combat/impact_context.gd")
const ShrapnelContext := preload("res://scripts/combat/shrapnel_context.gd")

# Chained hits never fall below this much damage (see header). x100 health unit:
# the base 1.0 x HealthScale.UNIT (one base Walker's health).
const CHAIN_DAMAGE_FLOOR := 100.0

# Base damage of a single hit (already includes Heavy Rounds, Mastery ...);
# the default is one base point in the x100 enemy-health unit.
var damage: float = 100.0
# Extra multiplier for special volleys. 1.0 for every shipped attack; kept
# so a future "weaker echo" effect needs no new damage path.
var damage_scale: float = 1.0
var crit_multiplier: float = 2.0
var execute_threshold: float = 0.0
var execute_damage_mult: float = 1.0
var knockback: float = 0.0

# Chance that one projectile/swing of this attack is critical. Player rolls
# it per projectile when emitting; the follow-up volley reuses it.
var crit_chance: float = 0.0

# Projectile flight and secondary-hit budgets (ignored by melee).
var projectile_count: int = 1
var spread_degrees: float = 0.0
var projectile_speed: float = 32.0
var projectile_lifetime: float = 2.0
var pierce: int = 0
var pierce_damage_keep: float = 1.0
var ricochet: int = 0
var ricochet_range: float = 0.0
var ricochet_damage_keep: float = 1.0
var is_follow_up := false
# Hot Barrel salvo (see make_empowered and bullet.gd HOT BARREL VISUALS).
var empowered := false
# Heavy Impact trigger budget shared by this trigger's volleys (or null).
var impact: ImpactContext = null

# Melee shape and on-hit effects (ignored by projectiles).
var reach: float = 0.0
var arc_degrees: float = 0.0
var is_whirlwind := false
var bleed_stacks: int = 0
var bleed_fraction: float = 0.0
var bleed_duration: float = 2.0
# Bleeding Edge death spread carried by each applied PRIMARY stack.
var bleed_spread_targets: int = 0
var bleed_spread_radius: float = 0.0
# Predatory Hunger snapshot (see MUTATION POOL); 0 radius = no distance rule.
var near_radius: float = 0.0
# x100 health-unit defaults (one base point = 100), like `damage`.
var near_damage: float = 100.0
var far_damage: float = 100.0
# Character Skill Expansion (see the header).
var attack_id: int = 0
# Stamped independently at each real volley, including Double Blast.
var shooter_eye := Vector3.INF
var reference_damage: float = 0.0
var powder_mark_fraction: float = 0.0
var powder_mark_radius: float = 0.0
var steady_bonus: float = 0.0
var harvest_bonus: float = 0.0
# Shrapnel Charge pellet selection of the primary salvo (or null).
var shrapnel: ShrapnelContext = null
# TITAN SCYTHE (Ultimate; Player._apply_titan_modifier): the enlarged real
# reach/arc and the direct-damage factor of THIS swing. 0 / 0 / 1.0 = a
# normal swing. Never copied (they belong to one swing, like harvest_bonus);
# CombatController.perform_melee keeps the normal shape's semantics and
# attributes the amplified share as DamageSource.ULTIMATE.
var titan_reach: float = 0.0
var titan_arc: float = 0.0
var titan_damage_mult: float = 1.0
# DRAGON BREATH (Ultimate; Player SHOT STYLE): presentation only. Every
# pellet of this trigger (boosted copy and Double Blast follow-up included,
# so it IS copied) wears a flame shell and trail (bullet.gd). It never
# changes damage, budgets or procs.
var incendiary := false
# GUNSLINGER PIXEL STYLE (presentation only; scripts/presentation/
# gunslinger_pixel_art.gd OWNERSHIP): stamped by Player at the trigger from
# its weapon resource and copied with the snapshot, so a bullet keeps the look
# and report style it was fired with. &"" (from_stats, tests, every other
# weapon) keeps the original visuals. Never read by damage, budgets or procs.
var shot_style: StringName = &""
# PROVENANCE (docs/ARCHITECTURE.md "Combat targeting and provenance"): the STABLE key of the
# weapon resource that pulled this trigger (HitProvenance.weapon_key_for, e.g.
# &"pistol"), stamped by Player at the trigger and copied with the snapshot
# (boosted copies and Double Blast follow-ups keep it). Never a display name;
# &"" (from_stats, tests) means UNKNOWN. Metadata only: never read by damage,
# budgets or procs. bullet.gd freezes it into the flight's AttackContext.
var weapon_key: StringName = &""
# CARDLESS TRAITS (docs/ARCHITECTURE.md "Passives", Traits): the equipped
# traits' live weapon-damage factor at the trigger (Player stamps it; 1.0 =
# neutral, the default of every payload built elsewhere). Copied with the
# snapshot (boosted salvos, Double Blast follow-ups), frozen like an infection
# condition. Read ONLY by direct_hit_damage() at the two DIRECT hit sites
# (bullet PROJECTILE strike, CombatController MELEE hit): hit_damage(), bleed
# (from the pre-trait amount), Heavy Impact, reference_damage and every
# Ultimate share never include it, so nothing counts it twice.
var trait_damage_mult: float = 1.0
# CARDLESS TRAITS (Predator): the factor for a direct hit whose ACTUAL target
# at contact is an elite or a boss (is_elite_or_boss), frozen at the trigger
# by Player: the same weapon_damage sum PLUS the elite bonus, clamped once
# (PassiveTraitRuntime.elite_weapon_damage_factor), so it REPLACES
# trait_damage_mult for that hit and never multiplies on top of it. 0.0 (the
# default, every payload without Predator) = none: every target uses
# trait_damage_mult. Copied with the snapshot like trait_damage_mult; read
# only by direct_hit_damage(), so bleed, Heavy Impact, the reference volley,
# Titan ULTIMATE shares and passives never see it.
var trait_elite_damage_mult: float = 0.0
# CARDLESS TRAITS (Executioner): the TARGET-SIDE wounded_target rules as flat
# [whole percent, value] pairs (PassiveTraitSet.wounded_rules), frozen at the
# trigger by Player; empty (the default, every payload without Executioner)
# = none, and direct_hit_damage() then keeps the factor choice above
# bit-exact. At CONTACT, when the ACTUAL target's health BEFORE the hit is
# strictly below a pair's percent (exact cross multiplication), the pair's
# value is ADDED to the frozen player-side sum (trait_damage_sum, incl. Glass
# Cannon, an active Last Stand or Lone Survivor) and, for an elite or a boss
# with Predator, to trait_elite_bonus: ONE clamp, never multiplied on top of
# another factor and never counted twice for an elite boss. Only damage:
# never an instant kill. Copied with the snapshot; read only by
# direct_hit_damage().
var trait_wounded_rules := PackedFloat64Array()
# The live PLAYER-SIDE weapon_damage sum frozen at the trigger (the sum
# behind trait_damage_mult before its clamp) and Predator's elite bonus; read
# only together with trait_wounded_rules.
var trait_damage_sum: float = 0.0
var trait_elite_bonus: float = 0.0

const _TraitSet := preload("res://scripts/progression/passives/passive_trait_set.gd")


static func from_stats(stats: WeaponStats) -> AttackPayload:
	# Copy values, never references: later rank changes rebuild a NEW
	# WeaponStats object, and this payload must not see them anyway.
	var payload := AttackPayload.new()
	payload.damage = stats.damage
	payload.crit_multiplier = stats.crit_multiplier
	payload.execute_threshold = stats.execute_threshold
	payload.execute_damage_mult = stats.execute_damage_mult
	payload.knockback = stats.knockback
	payload.crit_chance = stats.crit_chance
	payload.projectile_count = stats.projectile_count
	payload.spread_degrees = stats.spread_degrees
	payload.projectile_speed = stats.projectile_speed
	payload.projectile_lifetime = stats.projectile_lifetime
	payload.pierce = stats.pierce
	payload.pierce_damage_keep = stats.pierce_damage_keep
	payload.ricochet = stats.ricochet
	payload.ricochet_range = stats.ricochet_range
	payload.ricochet_damage_keep = stats.ricochet_damage_keep
	payload.reach = stats.melee_reach
	payload.arc_degrees = stats.arc_degrees
	payload.bleed_stacks = stats.bleed_stacks
	payload.bleed_fraction = stats.bleed_fraction
	payload.bleed_duration = stats.bleed_duration
	payload.bleed_spread_targets = stats.bleed_spread_targets
	payload.bleed_spread_radius = stats.bleed_spread_radius
	payload.near_radius = stats.near_radius
	payload.near_damage = stats.near_damage if stats.near_radius > 0.0 else stats.damage
	payload.far_damage = stats.far_damage if stats.near_radius > 0.0 else stats.damage
	payload.reference_damage = stats.reference_volley()
	payload.powder_mark_fraction = stats.powder_mark_fraction
	payload.powder_mark_radius = stats.powder_mark_radius
	return payload


# `shrapnel`, `steady_bonus`, `harvest_bonus` and the titan_* fields are deliberately NOT copied:
# they belong to one specific salvo/swing (see the header).
const _COPIED := ["damage", "damage_scale", "crit_multiplier", "execute_threshold", "execute_damage_mult",
	"knockback", "crit_chance", "projectile_count", "spread_degrees",
	"projectile_speed", "projectile_lifetime", "pierce", "pierce_damage_keep", "ricochet",
	"ricochet_range", "ricochet_damage_keep", "reach", "arc_degrees", "is_whirlwind", "bleed_stacks",
	"bleed_fraction", "bleed_duration", "bleed_spread_targets", "bleed_spread_radius", "impact",
	"near_radius", "near_damage", "far_damage", "attack_id", "reference_damage", "powder_mark_fraction",
	"powder_mark_radius", "incendiary", "shot_style", "weapon_key", "trait_damage_mult", "trait_elite_damage_mult",
	"trait_wounded_rules", "trait_damage_sum", "trait_elite_bonus"]


func _copy() -> AttackPayload:
	var copy := AttackPayload.new()
	for property in _COPIED:
		copy.set(property, get(property))
	return copy


func make_follow_up(pellet_fraction: float) -> AttackPayload:
	# A Double Blast volley: the same snapshot (damage, spread, budgets) but
	# only pellet_fraction of the pellets, rounded up, so it is clearly the
	# WEAKER volley at the original per-pellet damage. Flagged
	# so Player never rolls another follow-up from it. It shares the
	# trigger's Heavy Impact budget (same `impact` object) and is never
	# empowered.
	var copy := _copy()
	copy.is_whirlwind = false
	copy.projectile_count = clampi(ceili(float(projectile_count) * clampf(pellet_fraction, 0.0, 1.0)), 1, maxi(1, projectile_count))
	copy.is_follow_up = true
	return copy


func make_empowered(stats: WeaponStats) -> AttackPayload:
	# HOT BARREL: a NEW snapshot for one salvo. Per-projectile damage x
	# hot_damage_mult means the TOTAL salvo budget is multiplied while a Split
	# Shot fan still divides it across its actual projectiles. Speed uses the
	# bounded special allowance and the lifetime keeps the ordinary range.
	# The ordinary payload (and any Double Blast built from it) is untouched.
	return make_boosted(stats, true, 0.0)


func make_boosted(stats: WeaponStats, hot: bool, steady: float) -> AttackPayload:
	# ONE temporary overload of a whole trigger (Hot Barrel and/or Steady
	# Hand). Both surcharges are ADDED to the same normal shot, never
	# multiplied with each other:
	#   factor = 1 + (hot_damage_mult - 1 if hot) + steady
	# e.g. base 1, Hot Barrel +100 % and Steady Hand rank 3 +100 % -> 3 (not
	# 4). The factor scales the per-projectile damage, so the TOTAL budget is
	# scaled BEFORE the existing Split Shot division, and crit / execute /
	# chain falloff still follow in hit_damage(). reference_damage stays the
	# unboosted budget. Only a Hot Barrel salvo gets the hot speed, lifetime
	# and fire trail; Steady Hand changes no spread, speed or crit chance.
	var copy := _copy()
	var use_hot := hot and stats != null and stats.hot_barrel_every > 0
	var extra := clampf(steady, 0.0, WeaponStats.HARD_MAX_STEADY_BONUS) if is_finite(steady) else 0.0
	var factor := 1.0 + extra
	if use_hot:
		factor += stats.hot_damage_mult - 1.0
	copy.damage = damage * factor
	copy.near_damage = near_damage * factor
	copy.far_damage = far_damage * factor
	copy.steady_bonus = extra
	if use_hot:
		copy.projectile_speed = stats.hot_projectile_speed
		copy.projectile_lifetime = stats.hot_projectile_lifetime
		copy.empowered = true
	return copy


func base_damage_for(target: Object, origin: Vector3 = Vector3.INF) -> float:
	# The frozen per-hit damage for THIS target (see MUTATION POOL). Without
	# a distance rule, a finite origin or a positioned target it is `damage`.
	if near_radius <= 0.0 or not origin.is_finite() or not (target is Node3D):
		return damage
	var target_node := target as Node3D
	if not target_node.is_inside_tree():
		return damage
	var offset := target_node.global_position - origin
	offset.y = 0.0
	return near_damage if offset.length() <= near_radius + 0.0001 else far_damage


func is_near(target: Object, origin: Vector3) -> bool:
	# Diagnostics/tests: true when the target falls into the near bucket.
	return near_radius > 0.0 and is_equal_approx(base_damage_for(target, origin), near_damage) \
		and not is_equal_approx(near_damage, far_damage)


func hit_damage(target: Object, critical: bool, chain_scale: float = 1.0, origin: Vector3 = Vector3.INF) -> float:
	# See ONE DAMAGE FORMULA above. `target` only needs get_health_fraction();
	# anything else (a future destructible prop) simply skips Execution.
	# `origin`: the attack origin for Predatory Hunger (see MUTATION POOL).
	var base := base_damage_for(target, origin) * damage_scale
	var result := base
	if chain_scale < 1.0:
		var kept := minf(base, CHAIN_DAMAGE_FLOOR)
		result = kept + (base - kept) * clampf(chain_scale, 0.0, 1.0)
	if critical:
		result *= crit_multiplier
	if execute_threshold > 0.0 and target != null and target.has_method("get_health_fraction"):
		var fraction: float = target.get_health_fraction()
		if fraction <= execute_threshold + 0.0001:
			result *= execute_damage_mult
	return result


func direct_hit_damage(amount: float, target: Object = null) -> float:
	# The DIRECT weapon hit of `amount` (a hit_damage() result) on `target`
	# with ONE trait factor applied once: trait_elite_damage_mult when it is
	# set and the actual target is an elite or a boss (Predator), else
	# trait_damage_mult. With Executioner rules and a target strictly below a
	# threshold BEFORE this hit, the one factor is instead
	# 1 + trait_damage_sum (+ trait_elite_bonus for an elite / boss) + the
	# wounded bonus, clamped once. Bit-exact `amount` when neutral or invalid;
	# a call without a target (default) never takes a target-side factor.
	var scale := trait_damage_mult
	var elite := trait_elite_damage_mult > 0.0 and is_finite(trait_elite_damage_mult) and is_elite_or_boss(target)
	if elite:
		scale = trait_elite_damage_mult
	if not trait_wounded_rules.is_empty():
		var wounded := wounded_bonus_for(target)
		if wounded != 0.0:
			var total := trait_damage_sum + wounded + (trait_elite_bonus if elite else 0.0)
			if total == 0.0 or not is_finite(total):
				scale = 1.0
			else:
				scale = clampf(1.0 + total, _TraitSet.MIN_FACTOR, _TraitSet.MAX_FACTOR)
	if scale == 1.0 or not is_finite(scale) or scale <= 0.0:
		return amount
	return amount * scale


func wounded_bonus_for(target: Object) -> float:
	# Executioner's TARGET-SIDE bonus for `target` NOW (its current health and
	# maximum, read before the hit is applied): the summed values of the frozen
	# rules it is strictly below; 0.0 without rules or for a null, freed or
	# health-less target. Duck-typed (enemy `health` / `max_health`).
	if trait_wounded_rules.is_empty() or target == null or not is_instance_valid(target):
		return 0.0
	if not ("health" in target) or not ("max_health" in target):
		return 0.0
	var health: Variant = target.get("health")
	var top: Variant = target.get("max_health")
	if not (health is float or health is int) or not (top is float or top is int):
		return 0.0
	return _TraitSet.wounded_bonus(trait_wounded_rules, float(health), float(top))


static func is_elite_or_boss(target: Object) -> bool:
	# Predator's target rule, read AT CONTACT (duck-typed, never throws): a
	# director / event elite (enemy.is_elite), a boss (group "bosses", every
	# shipped boss) or an enemy whose EnemyDefinition is marked is_boss. A
	# rescue carrier, an ordinary enemy, a prop or a freed node is not.
	if target == null or not is_instance_valid(target) or not (target is Node):
		return false
	var node := target as Node
	if node.is_in_group(&"bosses"):
		return true
	if "is_elite" in node and bool(node.get("is_elite")):
		return true
	var definition: Variant = node.get("definition") if "definition" in node else null
	if definition is Resource and "is_boss" in (definition as Resource):
		return bool((definition as Resource).get("is_boss"))
	return false
