extends RefCounted

# ---------------------------------------------------------------------------
# PhantomExecutionerRules: THE numbers and pure helpers of the Phantom
# Executioner passive (docs/ARCHITECTURE.md "Passives", docs/PASSIVES.md).
# Preloaded, no nodes, no autoloads. The PassiveController's phantom effect,
# the level-up card presentation, the Skill Tree / selection dialog texts and
# the tests read everything from here. Prototype values (start tuning, not
# user-calibrated).
#
# ORIGIN: the Desert Reaper's SECOND tree passive node
#   desert_reaper.passive.phantom_executioner (8 Reaper SP, one rank,
#   requires Weapon Damage rank 1; 9 SP from an empty tree). The Reaper's
#   respec refunds it and removes it. Equipped like every passive (any
#   character, any slot).
#
# BASE FORM (equipped; run rank 0)
#   Every INTERVAL (4) ACTIVE seconds ONE strike is due (the first one INTERVAL
#   after the run's first PLAYING step). A due strike picks ONE target among
#   the valid WEAKENED enemies within RANGE (8 m, flat, centre distance) of the
#   player: health strictly below its maximum, alive, damageable now, VISIBLE,
#   on the player's level (|dy| <= MAX_VERTICAL_GAP) and with a clear WORLD
#   line from the player's eye to its aim point (enemies never block).
#   Preference (better_target): the LOWEST health fraction, then the
#   NEAREST, then the smaller instance id (deterministic).
#   The strike deals hit_damage(rank) (150, x100 enemy health unit) as
#   DamageSource.PASSIVE: player damage, secondary, proc-free, no Ultimate
#   charge; the enemy's own phases, statuses and reductions decide; kills are
#   ordinary kills of the Arena's ONE kill pipeline.
#   A due strike WITHOUT a valid target is CONSUMED: nothing is drawn, struck
#   or heard and the next strike is INTERVAL later (never stored, never a
#   deferred or doubled burst).
# RUN RANKS (level-up card "phantom_executioner", max 3; cumulative)
#   I    +RANK_ONE_BONUS (50) damage per hit (200)
#   II   a SECOND scythe hit SECOND_HIT_DELAY (0.25) active seconds later on
#        the SAME target, only while it is still valid (alive, the same live
#        instance, visible, in range, same level, clear line). Never
#        retargeted; an invalid target drops the follow-up silently.
#   III  EXECUTION: a regular (non-boss) enemy whose health fraction is
#        strictly below EXECUTE_THRESHOLD (20 %) at contact is executed by
#        that hit (it deals at least the target's remaining health). A BOSS
#        (group "bosses" or EnemyDefinition.is_boss) is NEVER executed; while
#        below the threshold it instead takes +BOSS_BONUS_DAMAGE (100) per hit.
#        Boss phase gates (e.g. underground) still refuse every hit.
# BUDGETS: per strike attempt ONE bounded cylinder query of CANDIDATE_BUDGET
#   results and at most LOS_RAY_BUDGET world rays; a follow-up hit 1 ray and
#   no query; at most MAX_STEP (1/20 s) of time per step (no catch-up after a
#   pause); at most ONE pending follow-up (PENDING_SLOTS); at most one slash
#   sound (SLASH_SFX) per resolved hit.
# ---------------------------------------------------------------------------

const ID := &"phantom_executioner"
const CARD_ID := &"phantom_executioner"
const NODE := &"desert_reaper.passive.phantom_executioner"
const MAX_RANK := 3

const INTERVAL := 4.0
const RANGE := 8.0
# x100 enemy-health unit (HealthScale.UNIT 100): 1.5 former zombie HP.
const BASE_DAMAGE := 150.0
const RANK_ONE_BONUS := 50.0
const SECOND_HIT_DELAY := 0.25
const EXECUTE_THRESHOLD := 0.2
const BOSS_BONUS_DAMAGE := 100.0
# An execution deals at least the target's remaining health plus this margin.
const EXECUTE_MARGIN := 1.0
# Heights above the floor point: the player's eye (line of sight) and the
# struck point on an enemy (the enemy capsule centre).
const EYE_HEIGHT := 0.9
const AIM_HEIGHT := 0.9
const MAX_VERTICAL_GAP := 1.5
# Where the phantom appears: BEHIND_DISTANCE beyond the target, on the far
# side from the player (flat).
const BEHIND_DISTANCE := 0.75
# Bounded search.
const CANDIDATE_BUDGET := 48
const LOS_RAY_BUDGET := 6
const PENDING_SLOTS := 1
const MAX_STEP := 0.05
const DUE_EPSILON := 0.000001
# Sound: one spectral slash per resolved hit; the follow-up and an
# execution use their own pitch.
const SLASH_SFX := &"phantom_slash"
const SLASH_PITCH := 1.0
const FOLLOW_UP_PITCH := 1.12
const EXECUTE_PITCH := 0.82
# Bounded diagnostic log of the latest hits.
const HIT_LOG := 32

# Hit kinds (log, view).
const HIT_FIRST := 0
const HIT_FOLLOW_UP := 1


static func clamp_rank(rank: int) -> int:
	return clampi(rank, 0, MAX_RANK)


static func hit_damage(rank: int) -> float:
	return BASE_DAMAGE + (RANK_ONE_BONUS if clamp_rank(rank) >= 1 else 0.0)


static func hits_per_strike(rank: int) -> int:
	return 2 if clamp_rank(rank) >= 2 else 1


static func executes(rank: int) -> bool:
	return clamp_rank(rank) >= 3


static func is_weakened(health: float, max_health: float) -> bool:
	# Strictly below the maximum (a full-health enemy is never chosen).
	return is_finite(health) and is_finite(max_health) and max_health > 0.0 and health > 0.0 and health < max_health


static func below_threshold(fraction: float) -> bool:
	# STRICTLY below EXECUTE_THRESHOLD (exactly 20 % is not executed).
	return fraction < EXECUTE_THRESHOLD


static func damage_for(rank: int, boss: bool, fraction: float, health: float) -> float:
	# The damage of ONE hit at contact. Rank III: a regular enemy strictly
	# below the threshold receives at least its remaining health (+ margin);
	# a boss below it receives BOSS_BONUS_DAMAGE more and is never executed.
	var damage := hit_damage(rank)
	if not executes(rank) or not below_threshold(fraction):
		return damage
	if boss:
		return damage + BOSS_BONUS_DAMAGE
	return maxf(damage, health + EXECUTE_MARGIN)


static func is_execution(rank: int, boss: bool, fraction: float) -> bool:
	return executes(rank) and not boss and below_threshold(fraction)


static func better_target(a: Dictionary, b: Dictionary) -> bool:
	# Lowest health fraction, then nearest (flat), then the smaller instance id.
	var fa := float(a["fraction"])
	var fb := float(b["fraction"])
	if not is_equal_approx(fa, fb):
		return fa < fb
	var da := float(a["distance"])
	var db := float(b["distance"])
	if not is_equal_approx(da, db):
		return da < db
	return int(a["key"]) < int(b["key"])


static func behind_point(player_position: Vector3, target_position: Vector3) -> Vector3:
	# The phantom's floor point: BEHIND_DISTANCE beyond the target, away from
	# the player (flat); a target exactly on the player uses +X.
	var away := Vector3(target_position.x - player_position.x, 0.0, target_position.z - player_position.z)
	away = away.normalized() if away.length_squared() > 1.0e-6 else Vector3.RIGHT
	return Vector3(target_position.x, target_position.y, target_position.z) + away * BEHIND_DISTANCE


static func rank_effect(rank: int) -> Dictionary:
	# Plain numbers of one run rank (presentation, tests).
	var clamped := clamp_rank(rank)
	return {"rank": clamped, "damage": hit_damage(clamped), "hits": hits_per_strike(clamped),
		"execute": executes(clamped), "interval": INTERVAL, "range": RANGE, "delay": SECOND_HIT_DELAY,
		"threshold": EXECUTE_THRESHOLD, "boss_bonus": BOSS_BONUS_DAMAGE,
		"strike_damage": hit_damage(clamped) * float(hits_per_strike(clamped))}
