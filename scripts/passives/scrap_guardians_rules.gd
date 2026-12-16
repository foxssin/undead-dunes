extends RefCounted

# ---------------------------------------------------------------------------
# ScrapGuardiansRules: THE numbers and pure helpers of the Scrap Guardians
# passive (docs/ARCHITECTURE.md "Passives"). Preloaded, no nodes, no autoloads.
# The PassiveController's Scrap effect, the level-up card presentation, the
# Skill Tree detail text and the tests read everything from here.
# Prototype values (start tuning, not user-calibrated).
#
# BASE FORM (equipped; run rank 0)
#   EXACTLY 2 visible scrap shields, evenly spaced on ONE circular orbit
#   around the player: radius 2.2 m, one revolution per 3.2 s, hit height
#   1.4 m. They deal NO damage, knockback or reward of any kind.
#   FORMATION (PassiveFormation): the compact INNER ring. 2.2 m is the
#   smallest radius whose shields stay clear on screen of the whole hero
#   sprite frame (front / back) and of both Sentinel Revolvers (sides); the
#   Warden Blades' outer ring stays at least 0.9 m outside it at the same
#   height. The 1.4 m hit height keeps the block function of the wider ring:
#   a descending lob (Bloated spit from 0.9 m, flesh throw from 1.1 m, 3 to
#   9 m away) crosses 2.2 m from its target at about 1.3 to 1.7 m, within
#   SHIELD_RADIUS + its own radius of the shield centre.
#   ONE shared pool of block charges: capacity 1, one charge regained per 4 s
#   of ACTIVE play while below capacity. Each real block spends exactly one
#   charge and removes exactly that ENEMY, interceptable projectile (an
#   AttackContext that may_be_intercepted()). While the pool is empty every
#   shield is visibly dimmed and functionally inactive.
#   HIT AREA: each drawn shield is a sphere of SHIELD_RADIUS (0.32 m) around
#   its drawn centre; a projectile counts with its own real radius on top.
#   The test is a RELATIVE sweep (previous -> current shield centre against
#   the projectile's step segment), so fast shots and a moving player never
#   tunnel. The projectile pool asks; the shields never scan anything.
# RUN RANKS (level-up card "scrap_guardians", max 3; cumulative)
#   I    recharge 3 s per charge
#   II   a THIRD visible shield (still the SAME shared pool)
#   III  capacity 2 charges, still ONE charge per 3 s, one after the other
#   Raising the capacity grants no free charge: the charges and a running
#   countdown are kept; a pool that was FULL starts the 3 s countdown for the
#   new place. A shorter recharge (rank I) caps a running countdown at the
#   new interval (never refills it). New runs start with the full BASE
#   capacity (1 charge); travel and restoring the same run refill nothing.
# BUDGETS: at most MAX_SHIELDS (3) geometry entries; at most MAX_STEP (1/20 s)
#   per step (no catch-up); one block cue (scrap_block) at most every
#   CUE_FLOOR seconds (the SoundBank group throttles too); at most
#   CLAIM_MEMORY recent flight ids remembered against a double claim.
# ---------------------------------------------------------------------------

const ID := &"scrap_guardians"
const CARD_ID := &"scrap_guardians"
const MAX_RANK := 3

const BASE_SHIELDS := 2
const RANK_TWO_SHIELDS := 3
const MAX_SHIELDS := 3
const ORBIT_RADIUS := 2.2
const REVOLUTION_SECONDS := 3.2
const HIT_HEIGHT := 1.4
const SHIELD_RADIUS := 0.32
const BASE_RECHARGE := 4.0
const RANK_ONE_RECHARGE := 3.0
const BASE_CAPACITY := 1
const RANK_THREE_CAPACITY := 2
const MAX_STEP := 0.05
const CLAIM_MEMORY := 32
const BLOCK_SFX := &"scrap_block"
const BLOCK_SFX_PITCH := 1.0
const CUE_FLOOR := 0.08
const SPARK_SECONDS := 0.18


static func clamp_rank(rank: int) -> int:
	return clampi(rank, 0, MAX_RANK)


static func shield_count(rank: int) -> int:
	return RANK_TWO_SHIELDS if clamp_rank(rank) >= 2 else BASE_SHIELDS


static func recharge_seconds(rank: int) -> float:
	return RANK_ONE_RECHARGE if clamp_rank(rank) >= 1 else BASE_RECHARGE


static func capacity(rank: int) -> int:
	return RANK_THREE_CAPACITY if clamp_rank(rank) >= 3 else BASE_CAPACITY


static func angular_speed() -> float:
	return TAU / REVOLUTION_SECONDS


static func shield_angle(phase: float, index: int, count: int) -> float:
	# Evenly spaced on the one shared orbit.
	return wrapf(phase + TAU * float(index) / float(maxi(count, 1)), 0.0, TAU)


static func shield_offset(phase: float, index: int, count: int) -> Vector3:
	var angle := shield_angle(phase, index, count)
	return Vector3(cos(angle) * ORBIT_RADIUS, HIT_HEIGHT, sin(angle) * ORBIT_RADIUS)


static func contact_radius(projectile_radius: float) -> float:
	# The drawn shield plus the projectile's real radius.
	return SHIELD_RADIUS + maxf(projectile_radius, 0.0)


static func rank_effect(rank: int) -> Dictionary:
	# Plain numbers of one run rank (presentation, tests).
	var clamped := clamp_rank(rank)
	return {"rank": clamped, "shields": shield_count(clamped), "radius": ORBIT_RADIUS, "recharge": recharge_seconds(clamped),
		"capacity": capacity(clamped), "height": HIT_HEIGHT, "shield_radius": SHIELD_RADIUS,
		"revolution": REVOLUTION_SECONDS}
