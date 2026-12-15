extends RefCounted

# ---------------------------------------------------------------------------
# HealthScale: THE named unit of enemy health and player-dealt damage (health scaling,
# docs/ARCHITECTURE.md "Enemy health unit x100"). Preloaded by path (never a
# global class); static and pure.
#
# WHAT CHANGED
# Enemy health and EVERY damage the player deals were multiplied by UNIT
# (100) at their SOURCE, once: a base Walker has 100 HP instead of 1, a Pistol
# hit deals 100 instead of 1.0, a Warden blade 50 instead of 0.5, a rank II
# blade 100/3 instead of 1/3. Fractions are kept internally; the HUD may round.
# Because health and damage moved together, the number of hits, ticks and the
# time to kill of every action are unchanged.
#
# WHERE THE UNIT LIVES (the complete list of absolute values expressed in
# this unit; this list is the authoritative table)
#   data          EnemyDefinition.max_health of every enemy / elite / boss /
#                 rescue base (data/enemies/*.tres) and WeaponDefinition.damage
#                 (data/weapons/*.tres)
#   defaults      EnemyDefinition.max_health, WeaponDefinition.damage,
#                 Enemy.max_health / health, Enemy.take_hit's default amount,
#                 bullet.gd damage, AttackPayload / WeaponStats damage,
#                 near_damage, far_damage
#   floors/eps    AttackPayload.CHAIN_DAMAGE_FLOOR (the chained-hit floor of
#                 one legacy point = one base Walker) and Enemy.DEATH_EPSILON
#                 (the death boundary; LEGACY_DEATH_EPSILON x UNIT, so a
#                 boundary hit kills in exactly the same case as before)
#   fixed damage  Warden Blades and Sentinel Revolvers base / rank damage
# DERIVED, therefore NOT multiplied again (never double-scaled): every
# multiplier, chance, percentage threshold (Execution, phase 2, health
# fractions), the director / elite / stage / rescue / optional-boss health
# multipliers, bleed and burn fractions, Powder Mark / Shrapnel / Blood Path /
# Heavy Impact fractions of the reference volley, Ultimate damage (multiples
# of the reference damage D), pierce / ricochet keeps, knockback, ranges.
#
# WHAT IS NOT IN THIS UNIT
# The PLAYER's own health (RunRules.player_max_hp = 100) and the hostile
# attack profiles (hp_damage 10..40) are a SEPARATE unit, defined directly in
# player HP; they are never multiplied by UNIT.
# ---------------------------------------------------------------------------

# Enemy health / player damage points per legacy point.
const UNIT := 100.0
# Enemy death threshold (enemy.gd): legacy-point value and the same threshold in the scaled unit.
const LEGACY_DEATH_EPSILON := 0.001
const DEATH_EPSILON := 0.1


static func from_legacy(points: float) -> float:
	# A legacy health / damage amount in the current unit (tests, parity
	# tables). Non-finite input stays non-finite; callers sanitize.
	return points * UNIT


static func to_legacy(value: float) -> float:
	# The inverse (diagnostics and parity proofs only).
	return value / UNIT


static func display_amount(value: float) -> String:
	# A health / damage amount for the HUD: whole numbers without decimals
	# ("75"), otherwise one decimal ("33.3"). Display only; the model keeps
	# every fraction.
	if not is_finite(value):
		return "0"
	var rounded := snappedf(value, 0.1)
	if is_equal_approx(rounded, roundf(rounded)):
		return "%d" % roundi(rounded)
	return "%.1f" % rounded
