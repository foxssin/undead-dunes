extends RefCounted

# ---------------------------------------------------------------------------
# EnemyEffectRules: the CONFIRMED Step 9 values and the EXPLICIT opt-in table
# of enemy-owned ground effects that may damage NORMAL enemy units
# (docs/ARCHITECTURE.md "Enemy interactions (Step 9)"). Preloaded (never a
# global class); constants and pure static helpers only: no nodes, no
# autoloads, no scene queries, no state.
#
# OPT-IN ONLY (no global same-team enablement)
#   An effect damages enemies ONLY when its hazard id is listed in OPT_INS AND
#   its producer matches the listed family:
#     PRODUCER_DEATH  the requesting enemy is GENUINELY dead (it has a frozen
#                     DeathContext) and the request is its own
#                     EnemyDefinition.death_hazard (the Bloated death poison)
#     PRODUCER_BOSS   the requesting enemy is a boss (group "bosses") that
#                     exposes the authoritative hazard_attack_serial
#   Everything else (spit, flesh ball, melee, charges, Jackal pushes, unknown
#   ids, a listed id from a foreign producer) never damages an enemy: no entry
#   here, no context, no damage. The Bloated spit, the Walker flesh ball and
#   every melee strike stay player-only.
#
# MODES (confirmed by the user, 13 December 2026)
#   MODE_EXPOSURE    Bloated poison: POISON_DPS enemy HP per ACTIVE exposure
#                    second, at most POISON_CAP_PER_PUDDLE HP per target per
#                    INDIVIDUAL puddle (a lifetime ledger: leaving and
#                    re-entering never resets it). Exposure integrates the
#                    ACTIVE physics steps in which a target is actually
#                    observed inside the ACTIVE field's own geometry WITH
#                    CURRENT clear world sight (one
#                    delta per observed step, see EXPOSURE RECORD below),
#                    independent of how many targets share the field, paid in
#                    whole POISON_QUANTUM_SECONDS quanta (no entry-frame
#                    burst, no catch-up after a pause: paused steps
#                    integrate nothing, unobserved steps are never billed).
#   MODE_DISCRETE    a selected boss effect: BOSS_HIT_DAMAGE per eligible hit,
#                    ONCE per attack and target. All pieces of ONE attack share
#                    one ledger, so overlapping visual pieces never multiply.
#   MODE_PERSISTENT  a selected lingering boss effect (Weeping Pool): at most
#                    BOSS_HIT_DAMAGE once per PERSISTENT_INTERVAL_SECONDS of
#                    active play per attack and target (again shared by every
#                    pool of the volley).
#
# ASSIST (confirmed): ASSIST_WINDOW_SECONDS of ACTIVE PLAYING time since the
# victim's last ACCEPTED positive player-owned HP hit, frozen at death.
#
# CHAINS (confirmed): root generation 0, at most MAX_FOLLOW_UP_GENERATIONS
# follow-up generations, at most MAX_CHAIN_EFFECTS_PER_STEP new chain effects
# per active physics step across all roots, at most MAX_EFFECTS_PER_ROOT
# effects per root (the root included). HazardField's own 16 pending / 12 node
# and per-kind caps stay unchanged and are ADDITIONAL, independent limits.
#
# IMPLEMENTATION BOUNDS (worker start tuning, not user values; see the QA plan)
#   MAX_TRACKED_ROOTS, MAX_TARGETS_PER_LEDGER, MAX_LEDGERS, the per-step target
#   work budgets, the candidate page size, the per-step exposure member
#   check budget and (Fix04) the per-resolve observation slots. They only
#   bound storage / work; a refusal never erases live
#   dedupe, never suppresses a genuine death and never credits unobserved
#   time (an unchecked step is simply not credited).
# ---------------------------------------------------------------------------

const CombatTeam := preload("res://scripts/combat/combat_team.gd")
const TargetPolicy := preload("res://scripts/combat/target_policy.gd")

const MODE_NONE := 0
const MODE_EXPOSURE := 1
const MODE_DISCRETE := 2
const MODE_PERSISTENT := 3

const PRODUCER_DEATH := &"death"
const PRODUCER_BOSS := &"boss"

# ---- confirmed user values (13 December 2026, "Passt so Bruder!") ----
const POISON_DPS := 25.0
const POISON_CAP_PER_PUDDLE := 100.0
const BOSS_HIT_DAMAGE := 100.0
const PERSISTENT_INTERVAL_SECONDS := 1.0
const ASSIST_WINDOW_SECONDS := 5.0
const MAX_FOLLOW_UP_GENERATIONS := 4
const MAX_CHAIN_EFFECTS_PER_STEP := 32
const MAX_EFFECTS_PER_ROOT := 64

# ---- implementation bounds (worker start tuning; documented, not user values) ----
# Exposure is paid in whole quanta of active exposure time (6.25 HP each at
# 25 HP/s): readable feedback (at most 4 flashes per second per puddle and
# target), never a per-frame strobe, never more than the integrated amount.
const POISON_QUANTUM_SECONDS := 0.25
# Simultaneous tracked chain roots (bounded storage; excess roots are refused
# safely: the field is still created exactly as before, it only cannot hurt
# enemies). Released roots are never remembered: a released token is refused
# because tokens are monotonic (see EnemyChainBudget).
const MAX_TRACKED_ROOTS := 32
# Per ledger (one puddle, or one boss attack) at most this many target ids.
# A new target beyond it is refused for that ledger; recorded targets keep
# their dedupe / cap.
const MAX_TARGETS_PER_LEDGER := 256
# Simultaneous ledgers (puddles + boss attacks with pending / live pieces).
const MAX_LEDGERS := 64
# Target work per ACTIVE physics step, across all fields (fair rotation).
# Step 9 Fix01 retune (implementation bounds, not user values; was 16 / 64 /
# 32): one candidate page per field holds 32 bodies and the step checks at
# most 96 candidates, so a 240-actor crowd in ONE puddle is reconfirmed every
# 8 steps and 6 such puddles (the puddle kind's max_concurrent) every
# ~16 steps. Per step cost: at most 96 candidate checks (each at most one
# world ray), one shape query per processed field (HazardField holds at most
# 12 nodes) and at most 32 damage calls. Damage calls stay at 32 (shared by
# the acquisition sweep and the per-step member pass below): when they are
# exhausted, owed whole quanta wait and are paid at a later step in which
# the target is again OBSERVED inside the ACTIVE field; discrete /
# persistent boss ledgers are never written without their damage call.
const MAX_CANDIDATES_PER_FIELD := 32
const MAX_CHECKS_PER_STEP := 96
const MAX_HITS_PER_STEP := 32
# PER-STEP EXPOSURE MEMBER CHECKS (Step 9 Fix02, implementation bound, not a
# user value). The paged acquisition sweep above reaches a crowded target only
# once per sweep, so it cannot see a short exit between two visits. Exposure
# is therefore integrated by a SEPARATE cheap pass that observes every
# already-acquired, uncapped poison member of every ACTIVE current-epoch
# puddle in EVERY physics step: instance lookup, the same eligibility reads
# as a candidate check (alive, damageable, in the tree, not queued, not the
# owner, not a boss, same level), the field's OWN planar geometry with the
# real body radius and (Step 9 Fix03) ONE CURRENT world sight ray, cast only
# for a member that passed the cheaper reads, through the service's reused
# ray query object (no shape query, no allocation per member, no sight fact
# kept across steps or damage calls; see Fix04 below). Observed inside with
# clear sight: exactly this step's delta, and
# only then may owed quanta be paid. Observed outside / ineligible / freed /
# sight BLOCKED: the membership ends at once and NOTHING is credited or paid
# for that step; the occluded step is never paid later. Step 9 Fix05: the
# pass observes every KNOWN uncapped record (not only current members), so a
# known target's return inside with clear sight is credited in that same step
# (no wait for the next acquisition sweep; only a target's FIRST discovery
# needs the paged sweep). At most
# this many member checks, hence at most this many member sight rays, per
# step across all puddles: 6 concurrent puddles (the puddle kind's
# max_concurrent) x 256 recorded targets (MAX_TARGETS_PER_LEDGER), i.e. every
# record of every ACTIVE puddle, so with the shipped data the pass is never
# truncated (240 actors in one puddle = at
# most 240 checks / rays; members stop costing anything once they reach the
# 100 HP cap, i.e. after 4 s of exposure; a known target outside the
# geometry costs reads but no ray). Worst case per step: 1536 member
# rays + MAX_CHECKS_PER_STEP acquisition rays (theoretical: 6 fully
# overlapping puddles of uncapped crowds; the 240 actor cap makes it <= 1440
# member rays). If it were ever exhausted, the unchecked members are simply
# NOT credited for that step (never inferred, never billed later).
# Step 9 Fix04: a member check's sight fact is ONE world ray or the result of
# an IDENTICAL ray (same space, bit-identical from / to) cast earlier in the
# SAME observation generation of the same resolve (EnemyInteractions 3c: the
# generation ends at the resolve's start / end and after every damage call).
# So 1536 is still the bound on member sight FACTS and on member rays;
# co-centred overlapping puddles cast fewer rays, never fewer checks.
const MAX_MEMBER_CHECKS_PER_STEP := 1536
# PER-RESOLVE OBSERVATION SLOTS (Step 9 Fix04, implementation bound, not a user
# value): at most this many distinct target ids keep their field-independent
# facts (eligibility reads, position, body radius, last ray) for reuse inside
# ONE resolve (EnemyInteractions 3c). Preallocated once per service (typed
# packed arrays, no per-target allocation). Distinct ids per resolve are
# bounded by the 240 actor cap plus recorded ids of freed bodies (<= 6 x 256
# records), so 1024 covers every real step; if a resolve ever exceeded it, the
# index is dropped and refilled: only reuse is lost, never a check or a ray.
const MAX_OBSERVATION_MEMO := 1024
# Vertical separation between a field's ground height and a target's feet
# (the Powder Mark rule): a target on another level is never inside.
const MAX_VERTICAL_GAP := 1.5
# Query height of the candidate cylinder (from AREA_QUERY_DROP below the
# field's ground, see EffectQueries) and the widest body radius any normal
# enemy may add to a field's reach when collecting candidates.
const CANDIDATE_BODY_ALLOWANCE := 1.0

# Stable attack keys of the provenances these effects freeze (never display
# names; HitProvenance attack_key).
const ATTACK_KEY_POISON := &"bloated_poison"
const ATTACK_KEY_BOSS_GROUND := &"boss_ground"

# THE opt-in table: hazard id -> [producer family, mode].
const OPT_INS := {
	&"infectious_puddle": [PRODUCER_DEATH, MODE_EXPOSURE],
	&"boss_slam": [PRODUCER_BOSS, MODE_DISCRETE],
	&"boss_pulse": [PRODUCER_BOSS, MODE_DISCRETE],
	&"abomination_quake": [PRODUCER_BOSS, MODE_DISCRETE],
	&"saint_pool": [PRODUCER_BOSS, MODE_PERSISTENT],
	&"pursuer_cleave": [PRODUCER_BOSS, MODE_DISCRETE],
	&"pursuer_furrow": [PRODUCER_BOSS, MODE_DISCRETE],
	&"pursuer_ring": [PRODUCER_BOSS, MODE_DISCRETE],
}

static var _field_policy: RefCounted = null


static func mode_for(hazard_id: StringName, producer: StringName) -> int:
	# The opted-in mode of one request, or MODE_NONE (fails closed for an
	# unknown id, an empty producer or a listed id from a foreign producer).
	if not OPT_INS.has(hazard_id):
		return MODE_NONE
	var entry: Array = OPT_INS[hazard_id]
	if StringName(entry[0]) != producer:
		return MODE_NONE
	return int(entry[1])


static func is_opted_in(hazard_id: StringName) -> bool:
	return OPT_INS.has(hazard_id)


static func field_policy() -> RefCounted:
	# The ONE immutable TargetPolicy of an opted-in enemy field: DAMAGE on the
	# player (unchanged meaning; the player contact still runs through the one
	# player judge with the field's own Step 7 profile, never through this
	# policy) and the EXPLICIT same-team DAMAGE opt-in on enemies. No PUSH, no
	# STATUS and never self (self_effects 0). Boss immunity is a separate
	# receiver rule (Enemy.refuses_enemy_effects), not a team mask.
	if _field_policy == null:
		_field_policy = TargetPolicy.new(CombatTeam.team_bit(CombatTeam.PLAYER) | CombatTeam.team_bit(CombatTeam.ENEMY),
			CombatTeam.EFFECT_DAMAGE, CombatTeam.EFFECT_DAMAGE, 0)
	return _field_policy


static func steps_for_seconds(seconds: float, ticks_per_second: int) -> int:
	# Whole physics steps of a duration at the project's physics rate (the ONE
	# active gameplay clock counts PLAYING physics steps). At least 1.
	return maxi(1, int(round(seconds * float(maxi(ticks_per_second, 1)))))


# ---- EXPOSURE RECORD (Step 9 Fix02): one per puddle and target ----
# A plain Array, so EnemyInteractions.ledger_record can hand out a faithful
# copy:
#   [0] exposure      ACTIVE seconds integrated (sum of observed-inside steps)
#   [1] dealt         HP already paid (whole quanta, <= POISON_CAP_PER_PUDDLE)
#   [2] confirmed_at  active seconds of the last FULL PAGED acquisition
#                     confirmation by the candidate sweep (eligible, inside,
#                     clear sight; 0.0 before the first). Written ONLY by
#                     exposure_confirm, never by the per-step known-record pass
#   [3] member        CURRENT membership (an observation fact): while it holds,
#                     the candidate sweep number in which it (re)started (the
#                     sweep of a full confirmation, or the piece's current sweep
#                     counter when the Fix05 known-record pass observed the
#                     known target inside with clear sight again);
#                     MEMBERSHIP_BROKEN once an outside / blocked / ineligible
#                     observation ended it. A broken membership never makes the
#                     target unknown: the record itself is the KNOWN fact
#   [4] credited      the active step whose delta was credited last (-1 none):
#                     at most ONE delta per physics step, however many
#                     observations that step makes
# Exposure is ONLY ever increased by one step's delta for a step in which the
# target was OBSERVED inside with current clear sight (the service passes
# `inside = false` for an occluded step): never the time between two
# observations, never before the first confirmation, never after the cap.
# KNOWN vs MEMBER (Step 9 Fix05): the existence of the record is the lifetime
# KNOWN fact (it is created only by a full confirmation and lives as long as
# the puddle's ledger); membership is only the CURRENT observation fact. The
# service observes every known uncapped record in every ACTIVE step
# (exposure_awaits_known / exposure_observe_known), so a known target's
# inside + clear steps are credited immediately, also after a short exit or a
# wall. exposure_awaits_observation / exposure_observe keep their member-only
# contract (unchanged helpers; the service's per-step pass no longer uses them).
const MEMBERSHIP_BROKEN := -1
const EXPOSURE_RECORD_SIZE := 5


static func new_exposure_record() -> Array:
	return [0.0, 0.0, 0.0, MEMBERSHIP_BROKEN, -1]


static func is_exposure_record(record: Variant) -> bool:
	return record is Array and (record as Array).size() >= EXPOSURE_RECORD_SIZE


static func exposure_is_member(record: Variant) -> bool:
	return is_exposure_record(record) and int(record[3]) != MEMBERSHIP_BROKEN


static func exposure_confirm(record: Array, step_seconds: float, active_step: int, active_seconds: float,
		sweep: int) -> float:
	# A FULL acquisition confirmation in this step (eligible, inside the field's
	# own geometry, clear sight, field ACTIVE): the target is (again) a member
	# and THIS step is credited once (no entry burst, no backpay of anything
	# before it). Returns the credited seconds (0 when this step was already
	# credited, the delta is invalid or the cap is reached).
	if not is_exposure_record(record):
		return 0.0
	if is_finite(active_seconds):
		record[2] = active_seconds
	record[3] = maxi(sweep, 0)
	return _credit_step(record, step_seconds, active_step)


static func exposure_awaits_observation(record: Variant, active_step: int) -> bool:
	# Step 9 Fix04: does the per-step member pass have to observe this record in
	# `active_step`? Exactly: a MEMBER (exposure_is_member), not capped
	# (dealt not >= POISON_CAP_PER_PUDDLE) and THIS step not credited yet
	# (credited != active_step; a confirmation of this step already observed
	# it). One call for the member pass's hot loop instead of three; the
	# membership test is exposure_is_member's own, inlined. (Contract kept;
	# since Fix05 the service's per-step pass uses exposure_awaits_known,
	# which additionally observes known NON-members.)
	return record is Array and (record as Array).size() >= EXPOSURE_RECORD_SIZE \
		and int(record[3]) != MEMBERSHIP_BROKEN and not (float(record[1]) >= POISON_CAP_PER_PUDDLE) \
		and int(record[4]) != active_step


static func exposure_observe(record: Array, step_seconds: float, active_step: int, inside: bool) -> float:
	# ONE per-step membership observation of an existing member (see
	# MAX_MEMBER_CHECKS_PER_STEP). Inside: this step's delta (once per step).
	# Not inside: the membership ends, nothing is credited. A non-member is
	# never credited by THIS member-only helper (contract kept). `record` is a
	# typed Array, so exposure_is_member reduces to its size and membership
	# test (inlined). Since Fix05 the service's per-step pass uses
	# exposure_observe_known instead, which also credits a KNOWN non-member
	# observed inside with clear sight in that step.
	if record.size() < EXPOSURE_RECORD_SIZE or int(record[3]) == MEMBERSHIP_BROKEN:
		return 0.0
	if not inside:
		record[3] = MEMBERSHIP_BROKEN
		return 0.0
	return _credit_step(record, step_seconds, active_step)


static func exposure_awaits_known(record: Variant, active_step: int) -> bool:
	# Step 9 Fix05 (KNOWN-RECORD PASS): does the per-step pass have to observe
	# this record in `active_step`? Exactly: an exposure record exists (the
	# target is KNOWN to this puddle: it was fully confirmed once), not capped
	# (dealt not >= POISON_CAP_PER_PUDDLE) and THIS step not credited yet. Unlike
	# exposure_awaits_observation it does NOT require a current membership: a
	# known target that was outside / blocked / ineligible in an earlier step is
	# observed again in every step (until the cap, the end of the puddle's
	# ledger or the epoch), so its return inside with clear sight is credited in
	# that very step instead of waiting for the next paged confirmation.
	# KNOWN means confirmed at least once: a membership was started (index 3)
	# or a step was credited (index 4). A fresh, never-confirmed record (the
	# service never stores one, it confirms in the same call) is NOT known:
	# initial discovery stays with the paged sweep.
	return record is Array and (record as Array).size() >= EXPOSURE_RECORD_SIZE \
		and (int(record[4]) >= 0 or int(record[3]) != MEMBERSHIP_BROKEN) \
		and not (float(record[1]) >= POISON_CAP_PER_PUDDLE) and int(record[4]) != active_step


static func exposure_observe_known(record: Array, step_seconds: float, active_step: int, inside: bool,
		sweep: int) -> float:
	# Step 9 Fix05: ONE per-step CURRENT observation of a KNOWN record (member
	# or not). `inside` must be the full current qualification of THIS step
	# (eligible, inside the field's own geometry, clear current world sight,
	# field ACTIVE, current epoch). Not inside: the membership ends (a current
	# observation fact), nothing is credited. Inside: the target is a member
	# again (index 3 keeps the sweep number of a membership that still holds,
	# else takes `sweep`, the piece's current sweep counter) and THIS step's
	# delta is credited once (no entry burst, no backpay of any earlier step,
	# never beyond the cap). Index 2 (confirmed_at) is NEVER written here: it
	# stays the stamp of the last FULL paged acquisition confirmation. Returns
	# the credited seconds. A never-confirmed record is not known (see
	# exposure_awaits_known) and is never credited here.
	if record.size() < EXPOSURE_RECORD_SIZE:
		return 0.0
	if int(record[4]) < 0 and int(record[3]) == MEMBERSHIP_BROKEN:
		return 0.0
	if not inside:
		record[3] = MEMBERSHIP_BROKEN
		return 0.0
	if int(record[3]) == MEMBERSHIP_BROKEN:
		record[3] = maxi(sweep, 0)
	return _credit_step(record, step_seconds, active_step)


static func exposure_break(record: Variant) -> bool:
	# Ends a membership (outside / blocked / ineligible observation). Lifetime
	# exposure and dealt HP are kept (never a reset). True when it was a member.
	if not exposure_is_member(record):
		return false
	record[3] = MEMBERSHIP_BROKEN
	return true


static func _credit_step(record: Array, step_seconds: float, active_step: int) -> float:
	if not (step_seconds > 0.0) or not is_finite(step_seconds) or int(record[4]) == active_step \
			or float(record[1]) >= POISON_CAP_PER_PUDDLE:
		return 0.0
	record[4] = active_step
	record[0] = float(record[0]) + step_seconds
	return step_seconds


static func poison_owed(exposure_seconds: float) -> float:
	# HP owed for an integrated exposure: whole quanta only, capped per puddle.
	# The small epsilon only absorbs float accumulation of fixed physics steps
	# (15 x 1/60 s must count as 0.25 s); it never creates a quantum early by
	# more than a microsecond.
	if not (exposure_seconds > 0.0) or not is_finite(exposure_seconds):
		return 0.0
	var quanta := floorf((exposure_seconds + 0.000001) / POISON_QUANTUM_SECONDS)
	return minf(POISON_CAP_PER_PUDDLE, quanta * POISON_QUANTUM_SECONDS * POISON_DPS)
