extends RefCounted

# ---------------------------------------------------------------------------
# ThunderTotemRules: THE numbers and pure helpers of the Thunder Totem
# passive (docs/ARCHITECTURE.md "Passives", docs/PASSIVES.md). Preloaded, no
# nodes, no autoloads. The PassiveController's totem effect, the level-up card
# presentation, the Skill Tree / selection dialog texts and the tests read
# everything from here. Prototype values (start tuning, not user-calibrated).
#
# ORIGIN: the SHARED skill node shared.thunder_totem (8 SP, one rank, no
#   prerequisite), paid by the character being viewed; the shared respec
#   removes it again. Equipped like every passive (any character, one slot).
#
# BASE FORM (equipped; run rank 0)
#   A STATIONARY pixel totem is planted on open ground near the player at the
#   first PLAYING step of the run and then every SPAWN_INTERVAL (10) ACTIVE
#   seconds. It stands for LIFETIME (6) s; it never follows or orbits the
#   player. It PULSES every PULSE_PERIOD (1) s starting at its spawn: exactly
#   PULSES (6) pulses per totem (ages 0, 1, 2, 3, 4, 5 s).
#   One pulse = one CHAIN: from the totem's tip to the nearest valid enemy
#   within INITIAL_RANGE (6 m, flat, centre distance), then from that enemy to
#   the nearest other valid enemy within JUMP_RANGE (3 m), up to
#   chain_targets(rank) distinct enemies (base 2). DAMAGE (45, x100 enemy
#   health unit) per struck enemy; one chain never strikes an enemy twice.
#   A valid enemy is alive, damageable, VISIBLE, on the totem's level
#   (|dy| <= MAX_VERTICAL_GAP) and has a clear WORLD line for THE SEGMENT that
#   reaches it (tip -> first, previous -> next; enemies never block). No
#   damage through walls.
#   A pulse without a valid first target does nothing and is consumed: no
#   stored, deferred or repeated burst (the next pulse is the next second).
# PLACEMENT ("open ground"): up to SPAWN_PROBES fixed directions around the
#   player at SPAWN_DISTANCE, screen-right first (spawn_directions). A probe
#   is accepted when (1) a downward ray finds walkable floor within
#   FLOOR_TOLERANCE of the player's floor, (2) the line from the player's eye
#   to the totem's eye is clear of WORLD colliders and (3) no WORLD collider
#   overlaps a CLEARANCE_RADIUS cylinder at the spot. Rank III plants two
#   totems at distinct spots at least MIN_SPACING apart. No spot: nothing is
#   planted, the spawn stays due and retries every SPAWN_RETRY (never a stored
#   or doubled wave).
# RUN RANKS (level-up card "thunder_totem", max 3; cumulative)
#   I    +1 chain target (3)
#   II   a totem every RANK_TWO_INTERVAL (8) active seconds (a running
#        countdown is capped, never refilled)
#   III  TWO simultaneous totems per wave at distinct ground positions, each
#        with its own pulses and chains
# BUDGETS: at most MAX_TOTEMS (2) live totems (a pooled, fixed count); per
#   pulse and totem at most chain_targets(rank) bounded cylinder queries of
#   CANDIDATE_BUDGET results and at most LOS_RAY_BUDGET world rays; per spawn
#   at most SPAWN_PROBES x (1 floor ray + 1 line ray + 1 clearance query); at
#   most MAX_STEP (1/20 s) of time per step (no catch-up after a pause); at
#   most ONE crackle (CRACKLE_SFX) per pulse step for all totems together.
# ---------------------------------------------------------------------------

const ID := &"thunder_totem"
const CARD_ID := &"thunder_totem"
const SHARED_NODE := &"shared.thunder_totem"
const MAX_RANK := 3

const SPAWN_INTERVAL := 10.0
const RANK_TWO_INTERVAL := 8.0
const LIFETIME := 6.0
const PULSE_PERIOD := 1.0
const PULSES := 6
const BASE_TARGETS := 2
const RANK_ONE_TARGETS := 3
const INITIAL_RANGE := 6.0
const JUMP_RANGE := 3.0
# x100 enemy-health unit (HealthScale.UNIT 100): 0.45 of a former zombie HP.
const DAMAGE := 45.0
const BASE_TOTEMS := 1
const RANK_THREE_TOTEMS := 2
const MAX_TOTEMS := 2
# Placement (see PLACEMENT).
const SPAWN_DISTANCE := 2.4
const SPAWN_PROBES := 8
const SPAWN_RETRY := 0.5
const MIN_SPACING := 1.6
const CLEARANCE_RADIUS := 0.45
const FLOOR_TOLERANCE := 0.6
# Heights above the totem's floor point: its drawn tip (the chain origin, the
# top of the copper rod in the 14 x 29 art at TOTEM_PIXEL per texel) and the
# eye used for the placement line. AIM_HEIGHT: the struck point on an enemy
# (the enemy capsule centre).
const TOTEM_PIXEL := WorldPixel.SIZE
const TOTEM_TEXELS_HIGH := 29
# The contact sits halfway between the two bright copper rows (1 and 2).
const TIP_TEXEL_ROW := 1.5
# Gameplay origin is independent of sprite resolution.
const TIP_HEIGHT := 1.35
const EYE_HEIGHT := 0.9
const AIM_HEIGHT := 0.9
const MAX_VERTICAL_GAP := 1.5
# Bounded chain search.
const CANDIDATE_BUDGET := 32
const LOS_RAY_BUDGET := 8
const MAX_STEP := 0.05
const DUE_EPSILON := 0.000001
# One short electric crackle per pulse step that struck (never per hit or
# per totem).
const CRACKLE_SFX := &"thunder_crackle"
const CRACKLE_SFX_PITCH := 1.0
# Bounded diagnostic log of the latest chains (tests, inspector).
const CHAIN_LOG := 32


static func clamp_rank(rank: int) -> int:
	return clampi(rank, 0, MAX_RANK)


static func chain_targets(rank: int) -> int:
	return RANK_ONE_TARGETS if clamp_rank(rank) >= 1 else BASE_TARGETS


static func spawn_interval(rank: int) -> float:
	return RANK_TWO_INTERVAL if clamp_rank(rank) >= 2 else SPAWN_INTERVAL


static func totems_per_wave(rank: int) -> int:
	return RANK_THREE_TOTEMS if clamp_rank(rank) >= 3 else BASE_TOTEMS


static func max_chain_damage(rank: int) -> float:
	# The most one chain can deal (every target struck once).
	return DAMAGE * float(chain_targets(rank))


static func pulse_due(age: float, pulses_done: int) -> bool:
	# Pulse k (0-based) is due at age k x PULSE_PERIOD; there are exactly PULSES.
	return pulses_done < PULSES and age + DUE_EPSILON >= float(pulses_done) * PULSE_PERIOD


static func spawn_directions(side: Vector3) -> Array[Vector3]:
	# Flat probe directions in a fixed order: screen-right, screen-left, then
	# the diagonals and the axes (back = away from the camera, up on screen).
	var right := Vector3(side.x, 0.0, side.z)
	right = right.normalized() if right.length_squared() > 1.0e-6 else Vector3.RIGHT
	var back := Vector3.UP.cross(right).normalized()
	var result: Array[Vector3] = [right, -right, (right + back).normalized(), (-right + back).normalized(),
		(right - back).normalized(), (-right - back).normalized(), back, -back]
	return result


static func nearer(a: Dictionary, b: Dictionary) -> bool:
	# Chain order: smaller flat distance, then the smaller instance id.
	var da := float(a["distance"])
	var db := float(b["distance"])
	if not is_equal_approx(da, db):
		return da < db
	return int(a["key"]) < int(b["key"])


static func rank_effect(rank: int) -> Dictionary:
	# Plain numbers of one run rank (presentation, tests).
	var clamped := clamp_rank(rank)
	return {"rank": clamped, "targets": chain_targets(clamped), "interval": spawn_interval(clamped),
		"totems": totems_per_wave(clamped), "lifetime": LIFETIME, "pulses": PULSES, "period": PULSE_PERIOD,
		"range": INITIAL_RANGE, "jump": JUMP_RANGE, "damage": DAMAGE, "chain_damage": max_chain_damage(clamped)}
