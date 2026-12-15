extends RefCounted

# ---------------------------------------------------------------------------
# SentinelRevolversRules: THE numbers and pure helpers of the Sentinel
# Revolvers passive (docs/ARCHITECTURE.md "Passives"). Preloaded, no nodes, no
# autoloads. The PassiveController's Sentinel effect, the level-up card
# presentation, the Skill Tree detail text and the tests read everything
# from here. Prototype values (start tuning, not user-calibrated).
#
# BASE FORM (equipped; run rank 0)
#   EXACTLY 2 visible revolvers, OPPOSITE each other on ONE shared circular
#   orbit around the player: radius 1.1 m, one revolution per 3.2 s. The
#   orbit and the revolver bodies deal NO contact damage. Each revolver
#   points where it last aimed, so its shot direction is readable at it.
#   ONE shared cadence of 0.8 s: every cadence tick fires EXACTLY ONE shot,
#   alternating between the two revolvers. Without a valid target there is
#   no shot and nothing is stored (no salvo after a quiet moment, no
#   catch-up after pause / choices / travel).
#   TARGET: the nearest VISIBLE, damageable enemy whose centre lies within
#   7 m (flat) of the player, on the player's level, with a clear WORLD line
#   from the firing muzzle; the muzzle itself must have a clear line from
#   the player (a revolver orbiting behind a wall never fires). The real
#   distance from the muzzle to the target's body is limited by the
#   projectile's flight distance as well.
#   PROJECTILE: a real, visible shot (no hitscan): 18 m/s, at most 7 m of
#   flight and 0.6 s of lifetime (the 0.6 s would cover 10.8 m, so the
#   flight distance is the binding limit at every rank), 50 damage in the
#   x100 enemy-health unit (the base 0.5 of the 1-HP scale x
#   HealthScale.UNIT), IDENTICAL for all characters. Every physics
#   step SWEEPS the travelled segment with a ray against walls and enemy
#   bodies (no tunnelling); the FIRST valid body ends the shot, a wall stops
#   it. No homing, pierce, ricochet, split, crit, bleed or weapon proc.
#   Damage goes through Enemy.take_attributed_hit(DamageSource.PASSIVE): the
#   enemy's own phase rules / reductions decide; kills are ordinary player
#   kills of the ONE Arena kill pipeline (credited to the played character).
# RUN RANKS (level-up card "sentinel_revolvers", max 3; cumulative)
#   I    range 8.5 m (target reach AND projectile flight distance)
#   II   shared cadence 0.65 s
#   III  each tick fires TWO simultaneous shots, one per revolver, 25
#        damage each (the same 50 per tick: no hidden total damage jump).
#        Different valid targets are preferred; one shared target is allowed.
#   Exactly two revolvers at every rank.
# BUDGETS: at most MAX_PROJECTILES (16) live shots of this passive; target
#   search only on a ready cadence tick (retry at most every SEARCH_RETRY),
#   with at most SEARCH_RINGS bounded cylinder queries of CANDIDATE_BUDGET
#   results (nearest ring first, so a dense crowd is answered by the small
#   inner query) and at most LOS_RAY_BUDGET target rays + one muzzle ray per
#   revolver per tick; MAX_SWEEPS rays per live shot and step; at most
#   MAX_STEP (1/20 s) of motion per step; at most ONE shot sound per tick.
# SEARCH FAIRNESS (no starvation behind walls or in a saturated query): the
#   LOS ray budget alone would be spent on the SAME nearest hidden bodies on
#   every retry, and a FULL (32-result) broadphase query returns the same
#   subset every time. Therefore:
#   - a body whose target line was BLOCKED is REFUSED for REFUSAL_MEMORY
#     (1.5 s): no revolver spends a ray on it in a later search and every
#     candidate query of a later search EXCLUDES it (its RID), so the next
#     search reaches the next bodies / the outer rings. Within the SAME search
#     the other revolver may still test it with its own ray (a line blocked
#     only for one muzzle). Any clear line lifts the refusal at once. The
#     refusal is dropped early when the body moved more than REFUSAL_SLIDE
#     (0.5 m) or the player more than REFUSAL_PLAYER_SLIDE (1 m) since, or when
#     the body is freed / dead / left the tree. Both revolvers share one orbit
#     (1.6 s per half turn), so the muzzle that re-tests after the memory
#     stands near the other muzzle's old position.
#   - a body that a FULL query returned but that is no target (not usable,
#     invisible, beyond the range) is remembered the same way for
#     REJECT_MEMORY (0.5 s), so saturated unusable bodies cannot hide a
#     reachable one either.
#   - within one search, each further ring query excludes the bodies the
#     earlier rings already returned (up to 3 x 32 distinct bodies per search).
#   - a search stops querying further rings once its ray budget is spent.
#   - PAGING: a DRY search (no shot) whose ray budget ran out DEFERS every
#     body it gathered but could not test (no ray left): it is excluded from
#     the queries like a refusal, so every dry, ray-starved search moves the
#     next query past its whole page (up to 32 bodies of a full query, or the
#     whole rest of a ring), not only past the 8 bodies it could test. A
#     search that fires defers nothing.
#   - PENDING QUEUE: a deferred body is NOT a refused one. It has no time
#     limit; it waits, in deferral order (FIFO), until it is TESTED (a clear
#     line lifts it at once, a blocked one turns it into an ordinary 1.5 s
#     refusal), or until it / the player moved (same early drops), it was
#     freed, left the range, or travel / close cleared the memory. Every
#     search with pending bodies spends up to PENDING_RAY_RESERVE (4) of its
#     8 target rays on the OLDEST pending bodies first; then (only while
#     bodies are pending) the last fired targets are re-tested first, then the
#     fresh nearest-first rings, then the rest of the queue; rays a search
#     does not need for its pick also go to the queue. So a target hidden in
#     the SAME saturated page as more than 8 nearer hidden bodies is tested
#     at the next search(es) instead of expiring together with its page.
#     Once the queue head waited PENDING_PATIENCE (1.5 s), a ray-starved
#     search still queries every ring (<= 3 shapes) and queues what it could
#     not test, so an inner ring refilled by expiring refusals cannot hide an
#     outer body either.
#   At most MAX_REFUSALS (384) bodies are remembered (refused, rejected or
#   deferred; beyond the bound an entry is not remembered and the body stays
#   an ordinary, nearest-first candidate); one query excludes at most
#   MAX_QUERY_EXCLUDE (448) RIDs; one search reads at most PENDING_PAGE (32)
#   pending bodies; the memory is pruned at every search (bounded walk) and
#   cleared by travel / close.
#   GUARANTEE (supported density 300 bodies): a dry ray-starved search
#   excludes a full page (32) or the rest of a ring, so a static crowd of N
#   bodies is paged through within ceil(N / 32) + SEARCH_RINGS dry searches
#   (300 -> at most 13 searches = 1.3 s at the 0.1 s retry): a visible target
#   beyond 299 hidden bodies is reached. A pending body with k older pending
#   bodies is tested within ceil((k + 1) / PENDING_RAY_RESERVE) searches
#   (k < 384 -> at most 96 searches; at the 0.1 s dry retry, 16 hidden + 1
#   in one page: <= 3 searches), so every deferred body eventually receives
#   a ray. The memory bound (384) holds the whole supported crowd (no
#   overflow). A removed wall frees refused bodies within the 1.5 s memory
#   and pending ones at their first test.
#   Ordinary scenes (no blocked line, no full query, nothing pending) are
#   unchanged: the nearest visible target is chosen.
# ---------------------------------------------------------------------------

const ID := &"sentinel_revolvers"
const CARD_ID := &"sentinel_revolvers"
const MAX_RANK := 3

const REVOLVERS := 2
const ORBIT_RADIUS := 1.1
const REVOLUTION_SECONDS := 3.2
const BASE_INTERVAL := 0.8
const RANK_TWO_INTERVAL := 0.65
const BASE_RANGE := 7.0
const RANK_ONE_RANGE := 8.5
const PROJECTILE_SPEED := 18.0
const PROJECTILE_LIFETIME := 0.6
# x100 enemy-health unit (HealthScale.UNIT 100): the base 0.5 and 0.25.
const BASE_DAMAGE := 50.0
const RANK_THREE_DAMAGE := 25.0
const MAX_PROJECTILES := 16
# Height of the revolver plane / muzzle above the player's feet and of the
# aim point above the target's feet (the enemy capsule centre is 0.9 m).
const MUZZLE_HEIGHT := 0.9
const AIM_HEIGHT := 0.9
const EYE_HEIGHT := 0.9
const MAX_VERTICAL_GAP := 1.5
# Target search (see BUDGETS).
const CANDIDATE_BUDGET := 32
const INNER_RINGS: Array[float] = [2.5, 4.5]
const SEARCH_RINGS := 3
const LOS_RAY_BUDGET := 8
const SEARCH_RETRY := 0.1
# Refusal memory (see SEARCH FAIRNESS): how long a body whose target line was
# blocked, or that a FULL query returned unusable, is skipped and excluded
# from the candidate queries; how far the body / the player may move before
# the refusal is dropped early; the bound of remembered refusals.
const REFUSAL_MEMORY := 1.5
const REJECT_MEMORY := 0.5
const REFUSAL_SLIDE := 0.5
const REFUSAL_PLAYER_SLIDE := 1.0
const MAX_REFUSALS := 384
# PENDING QUEUE (see SEARCH FAIRNESS): target rays every search reserves for
# the oldest deferred (untested) bodies, how many of them one search reads,
# and how old the queue head must be before a ray-starved search still
# queries every ring (to queue bodies an ever-refilled inner ring would hide).
const PENDING_RAY_RESERVE := 4
const PENDING_PAGE := 32
const PENDING_PATIENCE := 1.5
# The supported enemy density the search memory guarantee covers.
const SUPPORTED_DENSITY := 300
# Bound of the RID exclusion handed to one candidate query: the remembered
# refusals plus the bodies the earlier rings of the same search returned.
const MAX_QUERY_EXCLUDE := MAX_REFUSALS + CANDIDATE_BUDGET * (SEARCH_RINGS - 1)
# Projectile sweep: the bounded re-casts past a dead / undamageable body.
const MAX_SWEEPS := 3
const MAX_STEP := 0.05
# How long a revolver keeps pointing along its last shot before it turns
# back outward (presentation only; the aim of a shot is fixed at firing).
const AIM_HOLD := 0.6
# One restrained report per cadence tick (never per shot / revolver / hit).
const SHOT_SFX := &"sentinel_shot"
const SHOT_SFX_PITCH := 1.0
# Bounded diagnostic log of the latest shots (tests, inspector).
const FIRE_LOG := 32


static func clamp_rank(rank: int) -> int:
	return clampi(rank, 0, MAX_RANK)


static func revolver_count(_rank: int = 0) -> int:
	# Exactly two revolvers at every rank.
	return REVOLVERS


static func shot_range(rank: int) -> float:
	return RANK_ONE_RANGE if clamp_rank(rank) >= 1 else BASE_RANGE


static func interval(rank: int) -> float:
	return RANK_TWO_INTERVAL if clamp_rank(rank) >= 2 else BASE_INTERVAL


static func shots_per_tick(rank: int) -> int:
	return 2 if clamp_rank(rank) >= 3 else 1


static func damage(rank: int) -> float:
	# Damage of ONE shot.
	return RANK_THREE_DAMAGE if clamp_rank(rank) >= 3 else BASE_DAMAGE


static func damage_per_tick(rank: int) -> float:
	return damage(rank) * float(shots_per_tick(rank))


static func flight_distance(rank: int) -> float:
	# The visible projectile reach equals the target range at every rank.
	return shot_range(rank)


static func lifetime(_rank: int = 0) -> float:
	return PROJECTILE_LIFETIME


static func angular_speed() -> float:
	return TAU / REVOLUTION_SECONDS


static func revolver_angle(phase: float, index: int) -> float:
	# Opposite each other on the one shared orbit.
	return wrapf(phase + PI * float(index), 0.0, TAU)


static func revolver_offset(phase: float, index: int) -> Vector3:
	var angle := revolver_angle(phase, index)
	return Vector3(cos(angle) * ORBIT_RADIUS, 0.0, sin(angle) * ORBIT_RADIUS)


static func search_radii(rank: int) -> PackedFloat32Array:
	# Ascending ring radii (inner rings below the range, then the range).
	var reach := shot_range(rank)
	var radii := PackedFloat32Array()
	for value in INNER_RINGS:
		if value < reach:
			radii.append(value)
	radii.append(reach)
	return radii


static func nearer(a: Dictionary, b: Dictionary) -> bool:
	# Target order: smaller flat distance to the player, then the smaller
	# instance id (deterministic). {"distance", "key"}.
	var da := float(a["distance"])
	var db := float(b["distance"])
	if not is_equal_approx(da, db):
		return da < db
	return int(a["key"]) < int(b["key"])


static func reaches(muzzle: Vector3, aim: Vector3, body_radius: float, rank: int) -> bool:
	# The shot can reach the target's body within its flight distance.
	return muzzle.distance_to(aim) - maxf(body_radius, 0.0) <= flight_distance(rank)


static func rank_effect(rank: int) -> Dictionary:
	# Plain numbers of one run rank (presentation, tests).
	var clamped := clamp_rank(rank)
	return {"rank": clamped, "revolvers": revolver_count(clamped), "radius": ORBIT_RADIUS, "range": shot_range(clamped),
		"interval": interval(clamped), "shots": shots_per_tick(clamped), "damage": damage(clamped),
		"damage_per_tick": damage_per_tick(clamped), "speed": PROJECTILE_SPEED, "lifetime": lifetime(clamped),
		"flight": flight_distance(clamped)}
