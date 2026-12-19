extends RefCounted

# ---------------------------------------------------------------------------
# CarrionSwarmRules: THE numbers and pure helpers of the Carrion Swarm passive
# (docs/ARCHITECTURE.md "Passives", docs/PASSIVES.md "Carrion Swarm").
# Preloaded, no nodes, no autoloads. The PassiveController's swarm effect, the
# view, the level-up card presentation, the selection dialog texts and the
# tests read everything from here. Prototype values (start tuning, not
# user-calibrated).
#
# ORIGIN: the existing local achievement carrion_vultures_defeated_25
#   ("Grounded"): earned = owned, permanently (no respec removes it), for an
#   already earned achievement in an existing save as well as for one earned
#   later. No Skill Points, no tree node. Equipped like every passive (any
#   character, any slot).
#
# BASE FORM (equipped; run rank 0)
#   Every INTERVAL (7) ACTIVE seconds ONE wave is due (the first one INTERVAL
#   after the run's first PLAYING step). A due wave looks for ONE nearby
#   visible enemy GROUP: ONE bounded cylinder query (CANDIDATE_BUDGET) around
#   the player; the valid candidates (alive, damageable now, VISIBLE, on the
#   player's level |dy| <= MAX_VERTICAL_GAP, flat centre distance <= RANGE 9 m)
#   sorted nearest first; at most CLUSTER_SEEDS of them, spread evenly over
#   that order, are scored by how many valid candidates stand within
#   CLUSTER_RADIUS of them (better_cluster: most members, then the nearer
#   seed, then the smaller instance id). The best seeds are tried in that
#   order with at most LOS_RAY_BUDGET clear WORLD lines from the player's eye
#   (enemies never block); the first clear one is THE group. Its members
#   (nearest the seed first) become the birds' primary targets; each extra
#   member needs its own clear line (at most MEMBER_RAY_BUDGET more rays).
#   birds_per_wave(rank) (3) undead vultures are launched: bird i waits
#   bird_delay(i) (BIRD_STAGGER apart), dives DESCENT_SECONDS from the sky
#   onto an ENTRY point LEAD before its primary, approaching along
#   approach_direction(i) (SPREAD_DEGREES apart, a fan centred on the line
#   from the player to the group), then glides at SWOOP_SPEED through the
#   group at aim height and climbs away. The glide is a SWEPT capsule
#   (BIRD_RADIUS) per step: every enemy it crosses may be struck, the
#   earliest along the path first. Each bird strikes at most
#   targets_per_bird(rank) DISTINCT enemies (1) and never the same enemy
#   twice; then it climbs away at once. Its path stops at the first WORLD
#   collider (one ray from the entry), never passing through scenery, and
#   every strike also needs a clear WORLD line from the struck point on that
#   path to the enemy's aim (the capsule is wider than WALL_MARGIN and
#   reaches sideways: no hit through a thin wall ahead or a side wall).
#   Each strike deals DAMAGE (65, x100 enemy health unit) as
#   DamageSource.PASSIVE: player damage, secondary, proc-free, no Ultimate
#   charge; the enemy's own phases, statuses and reductions decide; kills are
#   ordinary kills of the Arena's ONE kill pipeline.
#   A due wave WITHOUT a valid group is CONSUMED: nothing is launched, drawn,
#   struck or heard and the next wave is INTERVAL later (never stored, never
#   a deferred or doubled burst).
# RUN RANKS (level-up card "carrion_swarm", max 3; cumulative)
#   I    RANK_ONE_BIRDS (5) birds per wave
#   II   each bird pierces: up to PIERCE_TARGETS (3) distinct enemies
#   III  a SECOND full wave SECOND_WAVE_DELAY (0.65) active seconds after
#        every launched wave (a fresh group search; dry = consumed). A dry
#        first wave schedules no second wave.
# Several birds may strike the same enemy (an elite in the middle of the
#   group): the per-bird distinct cap applies to every bird independently.
# BUDGETS: per wave launch ONE cylinder query and at most LOS_RAY_BUDGET +
#   MEMBER_RAY_BUDGET + birds rays (the entry clip); per bird ONE ray when its
#   glide starts and ONE capsule query (BIRD_QUERY_BUDGET results) per step
#   while it glides plus at most one contact ray per returned enemy that is
#   still a valid, unstruck candidate (so at most 1 + BIRD_QUERY_BUDGET rays
#   per bird and step); at most MAX_BIRDS birds in flight (two full rank III
#   waves); at most MAX_STEP (1/20 s) per step (no catch-up after a pause);
#   at most one cry per launched wave and one rend sound per step with a hit.
# ---------------------------------------------------------------------------

const ID := &"carrion_swarm"
const CARD_ID := &"carrion_swarm"
const ACHIEVEMENT := &"carrion_vultures_defeated_25"
const MAX_RANK := 3

const INTERVAL := 7.0
const RANGE := 9.0
# x100 enemy-health unit (HealthScale.UNIT 100): 0.65 former zombie HP.
const DAMAGE := 65.0
const BASE_BIRDS := 3
const RANK_ONE_BIRDS := 5
const BASE_TARGETS := 1
const PIERCE_TARGETS := 3
const SECOND_WAVE_DELAY := 0.65

# Group search.
const CANDIDATE_BUDGET := 48
const CLUSTER_SEEDS := 16
const CLUSTER_RADIUS := 2.5
const LOS_RAY_BUDGET := 6
const MEMBER_RAY_BUDGET := 4

# Heights above the floor point: the player's eye (line of sight) and the
# glide / struck point on an enemy (the enemy capsule centre).
const EYE_HEIGHT := 0.9
const AIM_HEIGHT := 0.9
const MAX_VERTICAL_GAP := 1.5

# Flight geometry and timing (metres, active seconds).
const SPREAD_DEGREES := 26.0
const BIRD_STAGGER := 0.06
const SKY_HEIGHT := 4.2
const SKY_BACK := 2.2
const DESCENT_SECONDS := 0.3
const LEAD := 1.8
const TAIL := 2.4
const MAX_STRIKE_LENGTH := 6.7
const SWOOP_SPEED := 14.0
const CLIMB_SECONDS := 0.35
const CLIMB_HEIGHT := 2.6
const CLIMB_FORWARD := 1.6
const BIRD_RADIUS := 0.45
const BIRD_QUERY_BUDGET := 6
const WALL_MARGIN := 0.25
# A struck point closer than this to the enemy's aim needs no contact ray.
const CONTACT_SAME_POINT := 0.001
# Two full rank III waves (5 + 5) may be in flight at once.
const MAX_BIRDS := 10
const MAX_STEP := 0.05
const DUE_EPSILON := 0.000001

# Sound: ONE raspy cry per launched wave (the second wave a little higher)
# and ONE rend per step in which a bird struck (never per bird or per hit).
const CRY_SFX := &"carrion_cry"
const REND_SFX := &"carrion_rend"
const CRY_PITCH := 1.0
const SECOND_CRY_PITCH := 1.14
const REND_PITCH := 1.0

# Bounded diagnostic log of the latest hits.
const HIT_LOG := 48

# Wave kinds (log).
const WAVE_FIRST := 0
const WAVE_SECOND := 1

# Bird phases (effect, view, tests).
const PHASE_IDLE := 0
const PHASE_WAIT := 1
const PHASE_DESCENT := 2
const PHASE_STRIKE := 3
const PHASE_CLIMB := 4


static func clamp_rank(rank: int) -> int:
	return clampi(rank, 0, MAX_RANK)


static func birds_per_wave(rank: int) -> int:
	return RANK_ONE_BIRDS if clamp_rank(rank) >= 1 else BASE_BIRDS


static func targets_per_bird(rank: int) -> int:
	return PIERCE_TARGETS if clamp_rank(rank) >= 2 else BASE_TARGETS


static func waves_per_volley(rank: int) -> int:
	return 2 if clamp_rank(rank) >= 3 else 1


static func bird_delay(index: int) -> float:
	# The launch offset of bird `index` inside its wave.
	return BIRD_STAGGER * float(maxi(index, 0))


static func approach_direction(base: Vector3, index: int, count: int) -> Vector3:
	# The flat glide direction of bird `index` of `count`: a fan SPREAD_DEGREES
	# apart, centred on `base` (the flat direction from the player to the
	# group). A degenerate base uses +X.
	var flat := Vector3(base.x, 0.0, base.z)
	flat = flat.normalized() if flat.length_squared() > 1.0e-8 else Vector3.RIGHT
	var offset := (float(index) - float(maxi(count, 1) - 1) * 0.5) * SPREAD_DEGREES
	return flat.rotated(Vector3.UP, deg_to_rad(offset)).normalized()


static func seed_indices(valid_count: int) -> PackedInt32Array:
	# The candidate indices scored as group seeds: every candidate up to
	# CLUSTER_SEEDS, otherwise CLUSTER_SEEDS evenly spread over the
	# nearest-first order (the nearest always included).
	var result := PackedInt32Array()
	var seeds := mini(maxi(valid_count, 0), CLUSTER_SEEDS)
	for k in range(seeds):
		result.append(floori(float(k * valid_count) / seeds))
	return result


static func nearer_first(a: Dictionary, b: Dictionary) -> bool:
	var da := float(a["distance"])
	var db := float(b["distance"])
	if not is_equal_approx(da, db):
		return da < db
	return int(a["key"]) < int(b["key"])


static func better_cluster(a: Dictionary, b: Dictionary) -> bool:
	# Most members, then the nearer seed (flat), then the smaller instance id.
	if int(a["count"]) != int(b["count"]):
		return int(a["count"]) > int(b["count"])
	return nearer_first(a, b)


static func descent_point(sky: Vector3, entry: Vector3, t: float) -> Vector3:
	# The swoop from the sky point onto the entry point: linear over the
	# ground, the height falling quadratically so the dive levels out at the
	# entry (t in 0..1).
	var k := clampf(t, 0.0, 1.0)
	var flat := Vector3(lerpf(sky.x, entry.x, k), entry.y, lerpf(sky.z, entry.z, k))
	flat.y = entry.y + (sky.y - entry.y) * (1.0 - k) * (1.0 - k)
	return flat


static func climb_point(from: Vector3, direction: Vector3, t: float, walled: bool) -> Vector3:
	# The climb after the glide: forward (never through the wall that stopped
	# the glide) and up, accelerating (t in 0..1).
	var k := clampf(t, 0.0, 1.0)
	var forward := 0.0 if walled else CLIMB_FORWARD * k
	return from + Vector3(direction.x, 0.0, direction.z) * forward + Vector3.UP * (CLIMB_HEIGHT * k * k)


static func rank_effect(rank: int) -> Dictionary:
	# Plain numbers of one run rank (presentation, tests).
	var clamped := clamp_rank(rank)
	return {"rank": clamped, "birds": birds_per_wave(clamped), "targets": targets_per_bird(clamped),
		"waves": waves_per_volley(clamped), "damage": DAMAGE, "interval": INTERVAL, "range": RANGE,
		"delay": SECOND_WAVE_DELAY,
		"volley_hits": birds_per_wave(clamped) * targets_per_bird(clamped) * waves_per_volley(clamped)}
