extends RefCounted

# ---------------------------------------------------------------------------
# WardenBladesRules: THE numbers and pure helpers of the Warden Blades
# passive (docs/ARCHITECTURE.md "Passives"). Preloaded, no nodes, no autoloads.
# The PassiveController's Warden effect, the level-up card presentation and
# the tests read everything from here.
#
# BASE FORM (equipped; run rank 0)
#   2 blades, evenly spaced on ONE shared circular orbit around the player,
#   radius 3.1 m, one revolution per 2.4 s, 50 damage per blade hit (x100 health
#   unit, scripts/combat/health_scale.gd: the user-approved base 0.5
#   against Pistol 1 damage / Walker 1 HP, now 100 / 100) and a
#   small knockback impulse (strength 1.5 through Enemy.apply_knockback, so
#   every knockback resistance / immunity rule of the enemy applies).
#   Damage is IDENTICAL for all characters: no weapon damage, crit, bleed,
#   pellet, ricochet, Ultimate or skill-tree stat ever scales it.
# FORMATION (PassiveFormation): the wider OUTER ring, at least 0.9 m outside
#   the Scrap Guardians' 2.2 m inner ring (so on screen no blade or its
#   short stepped trail ever touches a shield, the revolvers or the hero).
#   The rank I step keeps its former +0.3 m.
# SHARED HIT LOCKOUT: one enemy can be cut at most once every 0.6 s by ALL
#   blades together (one ledger, not one per blade).
# RUN RANKS (level-up card "warden_blades", max 3; each includes the last)
#   I    orbit radius 3.4 m
#   II   3 blades, each hit deals 2/3 of the base damage (100/3, kept as an
#        exact float: never silently rounded); the SAME 0.6 s lockout
#   III  after 12 CONFIRMED blade hits (accepted, nonzero damage) a pure
#        knockback PULSE (strength 4.0, no damage) pushes at most 8 enemies
#        inside the visible 3.4 m orbit (walls and resistances respected);
#        at least 4 s between pulses. During that cooldown the charge is
#        CAPPED at 12 (never a stored salvo); the emitted pulse resets it.
# BUDGETS (dense crowds): one shared spatial query per physics step with at
#   most CANDIDATE_BUDGET (64) results, at most HIT_BUDGET (16) blade hits per
#   step for the whole passive, one wall ray per ACCEPTED hit candidate, at
#   most PULSE_TARGETS rays per pulse, at most MAX_STEP (1/20 s) of motion per
#   step (no catch-up after a pause or hitch).
# CANDIDATE PAGING (no permanent starvation in saturated crowds): a capped
#   broadphase query returns the SAME subset step after step, so a fuller
#   reach would starve the rest forever. Therefore, when a step's query is
#   FULL (CANDIDATE_BUDGET raw results), the next step's query EXCLUDES the
#   bodies of that page (their RIDs, query `exclude`) and so returns the next
#   page; the first step whose query is NOT full (or whose exclusion would
#   exceed MAX_EXCLUDED) ends the cycle and the next step starts again with no
#   exclusion. One cycle therefore visits up to CANDIDATE_PAGES x 64 = 320
#   distinct bodies (every supported crowd: the director cap is 240, the QA
#   crowd fixture 300), with still ONE query per step, at most 64 candidates
#   and at most MAX_EXCLUDED (256) excluded RIDs. Freed / dead bodies are
#   pruned from the page list every step; area travel clears it.
# FAIR TARGET ORDER: when more blade contacts exist than the step budget,
#   targets are ordered by (1) the oldest last cut first (never cut = oldest),
#   (2) the smallest distance to the blade's swept segment, (3) the smaller
#   instance id. So every touching enemy is reached within a few steps; no
#   enemy is starved by a closer neighbour.
# ---------------------------------------------------------------------------

const ID := &"warden_blades"
const CARD_ID := &"warden_blades"
const MAX_RANK := 3

const BASE_BLADES := 2
const RANK_TWO_BLADES := 3
const BASE_RADIUS := 3.1
const RANK_ONE_RADIUS := 3.4
const REVOLUTION_SECONDS := 2.4
# x100 enemy-health unit (HealthScale.UNIT 100): the base 0.5 and 1/3.
const BASE_DAMAGE := 50.0
# Rank II: 2/3 of the base damage per hit, the exact float 100/3 (33.333...).
const RANK_TWO_DAMAGE := 100.0 / 3.0
const HIT_COOLDOWN := 0.6
const KNOCKBACK := 1.5
const PULSE_HITS := 12
const PULSE_COOLDOWN := 4.0
const PULSE_TARGETS := 8
const PULSE_KNOCKBACK := 4.0
# Blade size for hit tests (flat radius around the blade's swept segment).
const BLADE_RADIUS := 0.32
# Height of the blade plane above the player's feet (the drawn blades and
# their cut sparks; the cut test itself is flat). FORMATION: the same height
# as the Scrap Guardians' ring, so both rings share one screen centre and the
# 0.9 m between them stays clear at the front and the back alike.
const BLADE_HEIGHT := 1.4
const HIT_BUDGET := 16
const CANDIDATE_BUDGET := 64
# Candidate paging (see CANDIDATE PAGING): pages per cycle and the bound of
# the exclusion list handed to the one query.
const CANDIDATE_PAGES := 5
const MAX_EXCLUDED := CANDIDATE_BUDGET * (CANDIDATE_PAGES - 1)
const MAX_STEP := 0.05
const MAX_VERTICAL_GAP := 1.5
const EYE_HEIGHT := 0.9
# One restrained cue for many cuts (shared cooldown, not per hit / per blade).
const HIT_SFX := &"saber_swing"
const HIT_SFX_PITCH := 1.6
const HIT_SFX_COOLDOWN := 0.25
const PULSE_SFX := &"whirlwind"
const PULSE_SFX_PITCH := 1.25


static func clamp_rank(rank: int) -> int:
	return clampi(rank, 0, MAX_RANK)


static func blade_count(rank: int) -> int:
	return RANK_TWO_BLADES if clamp_rank(rank) >= 2 else BASE_BLADES


static func radius(rank: int) -> float:
	return RANK_ONE_RADIUS if clamp_rank(rank) >= 1 else BASE_RADIUS


static func damage(rank: int) -> float:
	return RANK_TWO_DAMAGE if clamp_rank(rank) >= 2 else BASE_DAMAGE


static func has_pulse(rank: int) -> bool:
	return clamp_rank(rank) >= 3


static func angular_speed() -> float:
	return TAU / REVOLUTION_SECONDS


static func blade_angle(phase: float, index: int, count: int) -> float:
	# Evenly spaced on the one shared orbit.
	return wrapf(phase + TAU * float(index) / float(maxi(1, count)), 0.0, TAU)


static func blade_offset(phase: float, index: int, count: int, orbit_radius: float) -> Vector3:
	var angle := blade_angle(phase, index, count)
	return Vector3(cos(angle) * orbit_radius, 0.0, sin(angle) * orbit_radius)


static func continue_paging(raw_results: int, excluded: int) -> bool:
	# See CANDIDATE PAGING. true: the query that returned `raw_results` while
	# `excluded` RIDs were excluded was FULL and its page still fits into the
	# bounded exclusion, so the next step excludes it as well. false: the
	# cycle ends (everything not excluded was returned, or the bound is
	# reached) and the next step queries without exclusion.
	return raw_results >= CANDIDATE_BUDGET and excluded + raw_results <= MAX_EXCLUDED


static func fair_before(a: Dictionary, b: Dictionary) -> bool:
	# See FAIR TARGET ORDER: {"last": seconds of the last cut (-INF = never),
	# "distance": to the swept segment, "key": instance id}.
	var la := float(a["last"])
	var lb := float(b["last"])
	if la != lb:
		return la < lb
	var da := float(a["distance"])
	var db := float(b["distance"])
	if not is_equal_approx(da, db):
		return da < db
	return int(a["key"]) < int(b["key"])


static func rank_effect(rank: int) -> Dictionary:
	# Plain numbers of one run rank (presentation, tests).
	var clamped := clamp_rank(rank)
	return {"rank": clamped, "blades": blade_count(clamped), "radius": radius(clamped), "damage": damage(clamped),
		"cooldown": HIT_COOLDOWN, "pulse": has_pulse(clamped), "pulse_hits": PULSE_HITS,
		"pulse_cooldown": PULSE_COOLDOWN, "pulse_targets": PULSE_TARGETS}
