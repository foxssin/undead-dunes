class_name RunState
extends RefCounted

# ---------------------------------------------------------------------------
# RunState: everything ONE run knows about the character's condition and
# progress that is not a weapon rank: infection, hit immunity, carried cures
# and the endless character level / XP.
#
# OWNERSHIP AND LIFETIME
# The Arena owns one RunState created in _ready() (RunState.new(run_rules));
# its services act on that same instance. Restart and Back to Title replace
# the arena scene, so the next run starts from a fresh state. No run progress
# is stored in RunSession, which holds menu choices and a one-shot debug-entry
# flag. Weapon ranks stay in the Player's UpgradeState: "character
# level" (this file) and "weapon investment" (UpgradeState) are different
# things. Each level grants one upgrade CHOICE; the rank itself is bought
# through UpgradeState as before.
#
# WHY A PLAIN OBJECT (no node, no timers, no audio)
# The model is advanced explicitly by the Arena with advance(delta), and the
# Arena only does that while its flow state is PLAYING. Pausing, the upgrade
# modal, result screens and scene transitions therefore freeze infection and
# immunity automatically, and the rules can be tested headlessly by calling
# methods in any order. Area travel retains this same live model; snapshots
# support inspection/validation and possible future persistence instead.
#
# PLAYER VITALITY (docs/ARCHITECTURE.md "Player health and the
# hostile hit profile")
# A run starts at rules.player_max_hp (100) HP unless CHARACTER STATS binds the character maximum. HP and the
# infection are TWO separate dimensions of the ONE accepted hit:
#   apply_player_hit(hp_damage, infects)   the ONLY runtime entry. One atomic
#       decision per accepted hit, in this order (nothing is changed when the
#       hit is refused, so there is never a partial hit):
#         1. ended run -> HIT_ENDED; a no-op profile (0 HP, infects false) ->
#            HIT_NONE; running global immunity -> HIT_IMMUNE (counted)
#         2. ACCEPTED: hits_taken, the ONE global immunity (get_hit_immunity,
#            the ACCEPTED-HIT IMMUNITY ORDER below) for HP AND
#            infection together
#         3. HP damage (through the armour mitigation, see CHARACTER STATS).
#            HP <= 0 -> HIT_KILLED: the run is lost by HEALTH. A lethal hit
#            consumes no carried Cure, starts no infection / episode and
#            applies no hit penalty (HP death is the unambiguous cause, even
#            when the infection penalty would also have been fatal)
#            LETHAL RESCUE (Second Wind, bound by bind_recovery_traits):
#            while a rescue charge is left, HP <= 0 instead spends ONE
#            charge and sets hp to EXACTLY rescue_health x max_hp
#            (last_hit_rescued, rescues_used). The hit is then an ordinary
#            NON-lethal hit and continues with steps 4 / 5: its normal
#            immunity (already set in step 2, never extended), and for an
#            infecting hit the normal infection rules (a carried Cure is
#            used, a new infection starts, a running one loses its penalty;
#            nothing is cured or reset). If that penalty empties the
#            countdown the run is lost by the infection (HIT_FATAL,
#            DEFEAT_HIT): the rescue never masks an infection loss. The
#            countdown's natural expiry (advance) is never touched.
#         4. infects false -> HIT_DAMAGED (the infection, its timer, episode
#            and the carried Cures are untouched)
#         5. infects true -> exactly the legacy infection rules below
#            (HIT_CURED / HIT_INFECTED / HIT_WORSENED / HIT_FATAL)
#   heal_hp(amount)   physical medkits and the Oasis "Mend Wounds" card:
#       +amount capped at max_hp, returns the HP really gained (0 at full HP,
#       after the result or at 0 HP: healing never revives). It never touches
#       the infection, the Cures or the immunity.
#   There is NO passive regeneration anywhere.
#   pay_hp(amount)   a deliberate HP PAYMENT (the Necropolis Soul Altar): no
#       hit, no immunity, no infection, no damage statistics. STRICTLY
#       NONLETHAL: refused (nothing changes) unless at least
#       MIN_HP_AFTER_PAYMENT remains afterwards (can_pay_hp).
#   set_temporary_damage_reduction(fraction)   a temporary owner's (the Soul
#       Pact's) extra reduction of accepted hit HP damage, applied once after
#       the armour: dealt = damage x (1 - armour) x (1 - fraction), fraction
#       in [0, MAX_TEMPORARY_REDUCTION]. The owner sets an ABSOLUTE value and
#       resets it to 0 on expiry; nothing ever multiplies onto it.
# LEGACY register_hit() is kept ONLY as a pure-model / fixture compatibility
# helper: it is apply_player_hit(0.0, true), i.e. exactly the old infection
# rule with no HP damage. No runtime contact path calls it (CombatController
# judges every hit through apply_player_hit with an explicit frozen profile).
# CHARACTER STATS (docs/ARCHITECTURE.md "Character base stats"):
#   bind_character_stats(max_hp, armour, luck) is called ONCE by the Arena
#   with the values of the run's frozen SkillTreeBuild, before the first
#   gameplay step (refused after any hit, heal or result, and a second time).
#   It sets max_hp AND hp to the character maximum (base x (1 + Vitality)),
#   so every run starts at full health. RunState is the AUTHORITATIVE owner
#   of the run's max_hp, armour and luck afterwards; a state that is never
#   bound (fixtures, neutral actors) keeps rules.player_max_hp, armour 0 and
#   luck 0. Restart is a new RunState and binds fresh values.
#   ARMOUR: _mitigate_hp_damage() reduces an ACCEPTED hit's sanitized HP
#   damage exactly once: dealt = damage x (1 - armour), after immunity and
#   before the subtraction / lethal check / signals (30 at 10 % -> 27). The
#   attack's own hp_damage (AttackContext, pooled specs) is never changed:
#   the caller passes a plain float. last_hit_incoming_hp / last_hit_dealt_hp
#   and hp_damage_prevented report the raw and reduced amounts. Infection,
#   immunity, Cures and the result codes are unchanged; positive damage
#   stays positive (armour <= 0.50), death only at actual zero.
#   LUCK: get_luck_bonus() is read by the Coin and Medkit drop controllers
#   (LuckRoll); RunState itself rolls nothing.
# RECOVERY TRAITS (docs/ARCHITECTURE.md "Passives", Traits):
#   bind_recovery_traits(xp_bonus, rescue_health, rescue_charges) is called
#   ONCE by the Arena right after bind_character_stats, with the values of the
#   run's frozen PassiveTraitSet (run_xp_bonus(), rescue_health(),
#   rescue_charges()); a state that is never bound has neither effect, so a
#   run without these traits is bit-exact. Restart is a new RunState; travel
#   keeps this one and never refills a used charge; no profile is read.
#   SOUL COLLECTOR (xp_bonus, e.g. 0.20): every add_xp() grant gains
#   floor((grant x bonus + carry)), computed in exact integer basis points;
#   the fractional rest is CARRIED to the next grant (_xp_bonus_carry), so
#   many small grants lose nothing (five 1-XP grants at +20 % give 6 XP).
#   Only run-level XP: trait_bonus_xp counts the share separately and
#   granted_xp_total() excludes it (the Mutation Shard drain settles its
#   ledger against that, never against the bonus). grant_bonus_level() is
#   untouched: a bonus level is still exactly ONE level.
#   SECOND WIND (rescue_health, e.g. 0.30, rescue_charges 1): see step 3 of
#   apply_player_hit below.
# INFECTION COUNTDOWN RATE (Purified Blood, docs/ARCHITECTURE.md "Passives"):
#   bind_infection_countdown_rate(rate) is called ONCE by the Arena right
#   after bind_recovery_traits with the frozen PassiveTraitSet's
#   infection_countdown_rate() (0.70; 1.0 without the trait). advance()
#   multiplies ONLY the infected countdown's seconds of a step by it, AFTER
#   the optional blessing split (Steady Pulse x Purified Blood compose
#   multiplicatively, the split point unchanged). Immunity, the extra-hit
#   penalty, episode durations, Cures, healing, XP and every other clock are
#   untouched, and the HUD keeps reading infection_remaining /
#   get_infection_duration(), so its seconds and bar stay consistent. An
#   unbound state uses exactly 1.0 and skips the multiplication (bit-exact).
#
# RESULT CODES
# Infection and pickup methods return StringName outcome codes for sound/HUD
# feedback. XP helpers instead report level counts or the awarded bonus XP.
#   apply_player_hit() / register_hit()
#                    HIT_NONE      ignored: the profile does nothing (0 HP and
#                                  no infection); nothing changes
#                    HIT_IMMUNE    ignored: inside the post-hit immunity
#                    HIT_ENDED     ignored: the run is already lost
#                    HIT_DAMAGED   HP damage only (a non-infecting attack)
#                    HIT_KILLED    the HP damage emptied the health (defeat)
#                    HIT_CURED     a carried cure was used up automatically
#                    HIT_INFECTED  a new infection countdown started
#                    HIT_WORSENED  the running countdown lost penalty seconds
#                    HIT_FATAL     the penalty emptied the countdown (defeat)
#   advance()        TICK_NONE / TICK_EXPIRED (countdown reached zero now)
#   collect_cure()   PICKUP_HEALED  infected: cured on the spot (and immune
#                                   for the normal post-hit time)
#                    PICKUP_STORED  healthy: added to the inventory
#                    PICKUP_FULL    inventory full: the pickup stays on the ground
#                    PICKUP_ENDED   the run is already lost: nothing happens
#
# INVARIANTS (checked by the validation script)
#   - 0 <= cures <= capacity
#   - infected implies cures == 0 (a carried cure is used at once; a cure
#     picked up while infected heals instead of being stored)
#   - once expired, nothing changes any more (terminal, like RESULT)
#   - 0 <= hp <= max_hp; hp > 0 while not expired; hp == 0 exactly for a
#     DEFEAT_HEALTH loss (player health)
#   - level >= 1, 0 <= xp < xp_required(level), pending_level_ups >= 0
#   - once an infection has started, minimum_infection_seconds <=
#     infection_duration <= get_max_infection_duration() (infection_seconds
#     without mutations; a longer-timer mutation may exceed it, see
#     SHRINKING COUNTDOWN), and while infected
#     0 <= infection_remaining <= infection_duration
#
# MUTATION POOL HOOKS (scripts/run/mutation_state.gd)
#   - collect_cure() healing an episode reports it ONCE
#     (mutations.note_episode_healed); episodes 1, 3 and 6 are milestones.
#   - every real infection-state change is pushed to mutations.set_infected()
#     (Plague Core rebuilds FUTURE attacks/walking/rate; running timers and
#     fired payloads are never rewritten).
#   - ACCEPTED-HIT IMMUNITY ORDER (exactly once per accepted hit):
#       1. the hit's base value: rules.hit_immunity_seconds, or an Oasis /
#          identity Ward's replacement value (extend_hit_immunity, clamped to
#          MAX_REWARD_IMMUNITY) when a ward protects that same hit;
#       2. + the owned mutations' hit_immunity_add (Scar Armour +1 s), once;
#       2b. + the active blessing's hit-immunity addition (Kept Lantern +1 s,
#          pushed by the blessing owner: set_blessing_hit_immunity_add), once;
#       3. immunity = max(running, result). It is SET per hit, never added to
#          a running immunity, so repeated hits cannot stack it.
#     Example: 2 s + Scar Armour 1 s + Kept Lantern 1 s = 4 s.
#     Heal immunity (collect_cure) and arrival protection are not hits and
#     are unchanged.
#   - follow-up hit loss = max(0, rules.extra_hit_penalty_seconds + sum of
#     the owned offsets): 5 - 2 (Scar Armour) + 3 (Unstable Metabolism) = 6.
# ---------------------------------------------------------------------------

const HIT_NONE := &"none"
const HIT_IMMUNE := &"immune"
const HIT_ENDED := &"ended"
const HIT_DAMAGED := &"damaged"
const HIT_KILLED := &"killed"
const HIT_CURED := &"cured"
const HIT_INFECTED := &"infected"
const HIT_WORSENED := &"worsened"
const HIT_FATAL := &"fatal"

# Why the run was lost (defeat_reason; empty while alive). HEALTH is the
# player-health HP death; INFECTION the countdown running out; HIT the legacy
# "a further infecting hit's penalty emptied the countdown".
const DEFEAT_NONE := &""
const DEFEAT_HEALTH := &"health"
const DEFEAT_INFECTION := &"infection"
const DEFEAT_HIT := &"hit"
# PLAYER HP DEATH BOUNDARY: the player dies at ACTUAL zero HP (hp <= 0.0;
# damage clamps at 0.0, so an exactly lethal hit lands on 0.0). Any positive
# remainder, however small (e.g. 0.0001 HP), is alive. This is deliberately
# NOT the enemy rule (Enemy.DEATH_EPSILON = legacy 0.001 x 100), which keeps
# the legacy hit-count parity of the x100 scale and is unrelated.
# FULL_HP_EPSILON is only the "already at full health" tolerance of heals
# (needs_healing): a float remainder below it is no reason to spend a medkit
# or offer Mend Wounds. It never decides life or death.
const FULL_HP_EPSILON := 0.0001
# Upper bound of ONE hit's HP damage and ONE heal (data safety; the approved
# profiles are at most 45 HP per hit, the heals 25 HP).
const MAX_HIT_HP_DAMAGE := 1000.0
const MAX_HEAL_HP := 1000.0
# HP PAYMENT (pay_hp): the HP that must remain after a payment, and the
# bound of the temporary damage reduction (set_temporary_damage_reduction).
const MIN_HP_AFTER_PAYMENT := 1.0
const MAX_TEMPORARY_REDUCTION := 0.5
# CHARACTER STATS bounds (SkillTreeBuild sanitizes the same way).
const MAX_ARMOUR := 0.5
const MAX_LUCK := 4.0
const MIN_CHARACTER_MAX_HP := 1.0
const MAX_CHARACTER_MAX_HP := 20000.0
# RECOVERY TRAITS bounds: the run XP bonus (PassiveTraitSet.MAX_FACTOR - 1),
# its exact integer scale (basis points) and the rescue charges.
const MAX_TRAIT_XP_BONUS := 2.0
const XP_BONUS_SCALE := 10000
const MAX_RESCUE_CHARGES := 3
# INFECTION COUNTDOWN RATE bounds (PassiveTraitSet.MIN_FACTOR; never above 1).
const MIN_INFECTION_COUNTDOWN_RATE := 0.25

const TICK_NONE := &""
const TICK_EXPIRED := &"expired"

const PICKUP_HEALED := &"healed"
const PICKUP_STORED := &"stored"
const PICKUP_FULL := &"full"
const PICKUP_ENDED := &"ended"

# Snapshot version 8 (player health) adds the player VITALITY: "hp", "max_hp"
# (informational: the live maximum always comes from the rules and is never
# raised by a snapshot), "hp_damage_taken", "hp_healed", "hp_heals" and
# "defeat_reason". MIGRATION: a valid snapshot of versions 1..7 has no HP and
# restores HEALTHY at the full live max_hp (an old lost run stays lost, with
# the infection as its reason). A version-8 "hp" that is not a finite number
# REJECTS the whole restore (nothing changes, like an unsupported nested
# format); a finite value above the maximum is CLAMPED; a live (not expired)
# state with 0 HP is contradictory and is rejected too.
# Version 7 (shared progression) adds "meta_supplies" (the run's frozen
# shared Cure policy, informational: see SHARED SUPPLIES) and ignores the
# retired "cistern_cure_slot_unlocked" flag of versions 5/6.
# Version 6 added the per-choice provenance queue ("choice_queue",
# see CHOICE PROVENANCE). Version 5 added the Cistern Cure slot. Version 4
# added Insight and its discovery ledger. Version 3 added
# the permanent mutation decision. Version 2 added
# the current infection's start duration. Versions 1/2 restore as Human;
# version 1 derives the missing duration from its episode count. The nested
# "mutation" block carries its OWN version (MutationState.SNAPSHOT_VERSION 2:
# the pool); a version-1 block (one decision) is adapted by MutationState.
# The nested "insight" block is version 1 (adapted) or 2 (with the quest).
const SNAPSHOT_VERSION := 8

# SHARED SUPPLIES (docs/ARCHITECTURE.md "Shared progression")
# bind_meta_supplies(capacity, starting) is called ONCE by the Arena at run
# start with the values its frozen SkillTreeBuild captured (Cure pouch 1..3,
# packed Cure 0..1). The capacity is bound FIRST; get_capacity() is then
# max(rules.cure_capacity, bound capacity), so a higher explicit fixture /
# rules capacity is never reduced and the shared RunRules resource is never
# modified. Then a packed Cure sets the carried Cures to EXACTLY one at the
# start of this NEW run (never +1 on an arbitrary amount, never all slots):
# it is not a pickup, not a recovery and not a use (cures_collected /
# cures_used / mutation recovery unchanged), grants no immunity, healing,
# XP or currency. A second bind is refused: pause, choices, travel, area
# re-entry and snapshot restore never refill or duplicate it; Restart is a
# new RunState (a new run) and binds again. Ordinary consumption, Offering
# trades, rescue carriers and full-pouch drops follow the normal rules.
# The per-run Cistern slot reward is RETIRED: cistern_cure_slot_unlocked is a
# read-only compatibility view that is always false.

# CHOICE PROVENANCE (choice sources)
# Every pending level-up choice carries the provenance FROZEN when it was
# granted, in a FIFO parallel to the level order (get_choice_level):
#   {"source": StringName, "insight": bool}
# add_xp() (collected Mutation Shards, oasis Supplies, quest Shard bundles)
# queues CHOICE_SOURCE_XP; grant_bonus_level() queues its caller's source,
# by default CHOICE_SOURCE_BONUS. Shared progression: Insight is
# a PERMANENT shared node, so no level-up choice qualifies for an
# Insight card any more: INSIGHT_CHOICE_SOURCES is EMPTY and "insight" is
# always false (a legacy insight_eligible flag, a v6 snapshot row or a
# generic chest flag can never make it true). The source labels below stay
# as plain provenance (boss chest, Cistern chest) for diagnostics.
# The queue is stored as run-length entries {"source", "insight", "count"}
# (bounded by the number of grants, not levels). pending_level_ups is a
# synchronized VIEW of it: an external write (fixtures, legacy tools) pops
# the oldest choices or appends CHOICE_SOURCE_LEGACY unqualified ones, so the
# two can never disagree. choice_serial() identifies the head choice; every
# consumption raises it, so an offer bound to an older head is stale.
const CHOICE_SOURCE_XP := &"xp"
const CHOICE_SOURCE_BONUS := &"bonus"
const CHOICE_SOURCE_LEGACY := &"legacy"
const CHOICE_SOURCE_BOSS_CHEST := &"boss_chest"
const CHOICE_SOURCE_CISTERN_CHEST := &"cistern_chest"
const INSIGHT_CHOICE_SOURCES: Array[StringName] = []
# SHARED SUPPLIES bounds (SkillTreeBuild sanitizes the same way).
const MAX_META_CURE_CAPACITY := 3
const MAX_META_STARTING_CURES := 1
const MAX_SOURCE_LENGTH := 32
const OLDEST_SUPPORTED_SNAPSHOT := 1

# NUMERICAL BOUNDS (endless levels without overflow or endless loops)
# - XP is an integer, so there is no float precision drift however long a
#   run lasts. One grant is clamped to MAX_XP_PER_GRANT.
# - The requirement formula grows until LEVEL_CURVE_CAP and stays flat after
#   it: requirement(10,000) = 50,090,010 XP with the standard rules, far below
#   the 64-bit integer range. Reaching that level would need about 1.7e11 XP
#   (millions of hours of play), so the plateau is never seen in practice;
#   it only guarantees the arithmetic stays bounded. Levels keep counting.
# - RunRules.sanitized() keeps every requirement >= 5 XP, so one grant can
#   cross at most MAX_XP_PER_GRANT / 5 = 2,000 levels; MAX_LEVELS_PER_GRANT
#   is an extra guard for the loop in add_xp().
const MAX_XP_PER_GRANT := 10000
const LEVEL_CURVE_CAP := 10000
const MAX_LEVELS_PER_GRANT := 10000
# Remaining time at or below this counts as zero (float safety).
const TIME_EPSILON := 0.0001
# Upper bound of grant_arrival_protection() (area travel).
const MAX_ARRIVAL_PROTECTION := 5.0
# Upper bound of a reward's healing immunity (collect_cure override) and of a
# ward's per-hit immunity (extend_hit_immunity), see OASIS REWARD HOOKS.
const MAX_REWARD_IMMUNITY := 6.0
# Upper bound of the blessing's accepted-hit immunity addition (step 2b).
const MAX_BLESSING_IMMUNITY_ADD := 2.0

var rules: RunRules
# ACCEPTED-HIT IMMUNITY ORDER step 2b: a DERIVED value pushed by the blessing
# owner (OasisController) whenever the slot changes; 0 without a blessing.
# Never stored in snapshots (the slot itself is the source of truth).
var blessing_hit_immunity_add: float = 0.0
# Identity survives healing and area travel, but belongs to this run only.
var mutations := MutationState.new()
# Persistent perception/ledger within this run, not a second death timer.
var insight := InsightState.new()

# ----------------------------------------------------------------- vitality
# See PLAYER VITALITY. max_hp comes from the sanitized rules (the neutral
# maximum of an unbound state); hp is this run's own state: Restart / Title
# build a new RunState (full HP), travel / pause / choices keep this object.
# Character base stats: bind_character_stats() replaces the rules maximum once per run with
# the character's frozen maximum (see CHARACTER STATS).
var max_hp: float = 100.0
var hp: float = 100.0
# Why the run was lost (DEFEAT_*); DEFEAT_NONE while it is alive.
var defeat_reason: StringName = DEFEAT_NONE
# Statistics (never read by gameplay rules).
var hp_damage_taken: float = 0.0
var hp_healed: float = 0.0
var hp_heals: int = 0
var damage_hits: int = 0
# CHARACTER STATS (bound once; see the header). armour is a fraction
# in [0, MAX_ARMOUR]; luck_bonus a RELATIVE drop-chance bonus >= 0.
var armour: float = 0.0
var luck_bonus: float = 0.0
var _character_bound := false
# RECOVERY TRAITS (see above): bound once; the XP bonus in basis points and
# its carried remainder (< XP_BONUS_SCALE), the total trait share, the rescue.
var _recovery_bound := false
var _xp_bonus_bp: int = 0
var _xp_bonus_carry: int = 0
var trait_bonus_xp: int = 0
var rescue_health_fraction: float = 0.0
var rescue_charges: int = 0
var rescues_used: int = 0
var rescue_hp_restored: float = 0.0
# true while the LAST accepted hit was rescued (reset by the next accepted hit).
var last_hit_rescued := false
# INFECTION COUNTDOWN RATE (see above): bound once; 1.0 = the normal speed.
var _infection_rate_bound := false
var infection_countdown_rate: float = 1.0
# Raw vs reduced HP of the LAST accepted damaging hit, and the total HP armour
# prevented (statistics / feedback; never read by gameplay rules).
var last_hit_incoming_hp: float = 0.0
var last_hit_dealt_hp: float = 0.0
var hp_damage_prevented: float = 0.0
# HP PAYMENT: the temporary reduction (0 = none) and the HP paid so far
# (statistics; never a hit or damage).
var temporary_damage_reduction: float = 0.0
var hp_paid: float = 0.0

# ---------------------------------------------------------------- infection
var infected := false
# Seconds of active play left before the infection ends the run.
var infection_remaining: float = 0.0
# Seconds of active play during which further hits are ignored.
var immunity_remaining: float = 0.0
# True once the countdown has run out (by time or by a hit penalty).
var expired := false
# Counts infections that actually started (a hit cured instantly by a
# carried cure does not start one). Identifies the current "episode", and
# it is also THE counter behind the shrinking countdown
# (episode_duration()): healing never lowers it, only a new run does.
var infection_episode: int = 0
# The countdown length the CURRENT (or last) infection started with, e.g.
# 24 s for the third infection. The HUD bar and get_infection_ratio() use it,
# so a shortened infection still starts at a full bar.
var infection_duration: float = 0.0
# The episode that already received its rescue carrier (0 = none yet).
var rescue_episode: int = 0

# -------------------------------------------------------------------- cures
var cures: int = 0
# RETIRED (shared progression): the per-run Cistern slot does not exist. Kept as a
# read-only compatibility view for older callers and snapshots: always
# false, writes are ignored (see SHARED SUPPLIES).
var cistern_cure_slot_unlocked: bool:
	get:
		return false
	set(_value):
		legacy_slot_writes_ignored += 1
var legacy_slot_writes_ignored: int = 0
# SHARED SUPPLIES (bound once; 0 = not bound: the rules capacity alone).
var _meta_cure_capacity: int = 0
var _meta_starting_cures: int = 0
var _meta_bound := false
# Packed Cures actually placed in the pouch by bind_meta_supplies (0 or 1).
var starting_cures_granted: int = 0

# --------------------------------------------------------------- experience
var level: int = 1
# XP collected towards the NEXT level (always below xp_required(level)).
var xp: int = 0
# Every XP point earned this run (statistics only).
var total_xp: int = 0
# Level-ups whose upgrade choice has not been made yet. The Arena resolves
# them one at a time (consume_level_up) without unpausing in between.
# A synchronized view of the provenance queue (see CHOICE PROVENANCE).
var pending_level_ups: int:
	get:
		return _pending
	set(value):
		_set_pending_external(value)
var _pending: int = 0
var _choice_runs: Array[Dictionary] = []
var _head_serial: int = 1
# Diagnostics: external pending_level_ups writes adapted (fixtures/tools).
var external_pending_edits: int = 0

# --------------------------------------------------------------- statistics
var hits_taken: int = 0
var hits_ignored: int = 0
var cures_collected: int = 0
var cures_used: int = 0
# Stored Cures given up at an oasis Offering (trade_stored_cure). Neither a
# use nor a recovery: kept apart from cures_used / cures_collected.
var cures_traded: int = 0


func _init(source_rules: RunRules = null) -> void:
	# Always work on a sanitized copy (see RunRules.sanitized()).
	rules = (source_rules if source_rules != null else RunRules.new()).sanitized()
	# A new run starts healthy at the full maximum (see PLAYER VITALITY).
	max_hp = rules.player_max_hp
	hp = max_hp


# ------------------------------------------------------------------ queries --

func is_infected() -> bool:
	return infected and not expired


func is_alive() -> bool:
	# Not lost (by health or infection) and above zero HP.
	return not expired and hp > 0.0


func needs_healing() -> bool:
	# A heal would gain something NOW (medkit pickup / Mend Wounds card). Never
	# true at 0 HP or after the result: healing cannot revive.
	return is_alive() and hp < max_hp - FULL_HP_EPSILON


func get_hp_ratio() -> float:
	return clampf(hp / maxf(max_hp, 0.001), 0.0, 1.0)


func is_health_defeat() -> bool:
	return expired and defeat_reason == DEFEAT_HEALTH


func is_immune() -> bool:
	return immunity_remaining > 0.0


func can_be_hit() -> bool:
	# True when a contact right now would count as an accepted hit.
	return not expired and immunity_remaining <= 0.0


func get_capacity() -> int:
	# See SHARED SUPPLIES: never below the rules capacity.
	return maxi(rules.cure_capacity, _meta_cure_capacity)


func unlock_cistern_cure_slot() -> bool:
	# RETIRED (shared progression): the Cistern grants no run slot. Always
	# refused, nothing changes (fail closed for stale callers).
	return false


func bind_meta_supplies(capacity: int, starting_cures: int) -> bool:
	# See SHARED SUPPLIES. ONCE per RunState; returns false (nothing changes)
	# for a second bind or after the result.
	if _meta_bound or expired:
		return false
	_meta_bound = true
	_meta_cure_capacity = clampi(capacity, 1, MAX_META_CURE_CAPACITY)
	_meta_starting_cures = clampi(starting_cures, 0, MAX_META_STARTING_CURES)
	# Capacity first, then exactly one packed Cure (not +1, never a refill).
	if _meta_starting_cures > 0 and not infected and cures < 1 and get_capacity() >= 1:
		cures = 1
		starting_cures_granted = 1
	return true


func is_meta_bound() -> bool:
	return _meta_bound


func bind_character_stats(character_max_hp: float, armour_fraction: float, luck_value: float) -> bool:
	# See CHARACTER STATS. ONCE per RunState and only while the run is still
	# untouched (no accepted hit, no damage, no heal, not expired); returns
	# false and changes nothing otherwise. Invalid values fail neutral: a
	# non-finite maximum keeps the rules maximum, armour / luck fall to 0.
	if _character_bound or expired or hits_taken > 0 or hp_damage_taken > 0.0 or hp_heals > 0:
		return false
	_character_bound = true
	if is_finite(character_max_hp) and character_max_hp > 0.0:
		max_hp = clampf(character_max_hp, MIN_CHARACTER_MAX_HP, MAX_CHARACTER_MAX_HP)
	hp = max_hp
	armour = clampf(armour_fraction, 0.0, MAX_ARMOUR) if is_finite(armour_fraction) else 0.0
	luck_bonus = clampf(luck_value, 0.0, MAX_LUCK) if is_finite(luck_value) else 0.0
	return true


func is_character_bound() -> bool:
	return _character_bound


func bind_recovery_traits(xp_bonus: float, rescue_health: float, charges: int) -> bool:
	# See RECOVERY TRAITS. ONCE per RunState and only while the run is still
	# untouched (no accepted hit, no XP, not expired); returns false and
	# changes nothing otherwise. Invalid values fail neutral (no bonus, no
	# rescue); a rescue needs BOTH a health fraction in (0, 1] and a charge.
	if _recovery_bound or expired or hits_taken > 0 or total_xp > 0:
		return false
	_recovery_bound = true
	var bonus := clampf(xp_bonus, 0.0, MAX_TRAIT_XP_BONUS) if is_finite(xp_bonus) else 0.0
	_xp_bonus_bp = roundi(bonus * float(XP_BONUS_SCALE))
	if is_finite(rescue_health) and rescue_health > 0.0 and charges > 0:
		rescue_health_fraction = minf(rescue_health, 1.0)
		rescue_charges = mini(charges, MAX_RESCUE_CHARGES)
	return true


func is_recovery_bound() -> bool:
	return _recovery_bound


func bind_infection_countdown_rate(rate: float) -> bool:
	# See INFECTION COUNTDOWN RATE. ONCE per RunState and only before any
	# infection, accepted hit or expiry; returns false and changes nothing
	# otherwise. An invalid rate is neutral (1.0); a valid one is clamped into
	# [MIN_INFECTION_COUNTDOWN_RATE, 1.0] (it never speeds the countdown up).
	if _infection_rate_bound or expired or infected or infection_episode > 0 or hits_taken > 0:
		return false
	_infection_rate_bound = true
	if is_finite(rate):
		infection_countdown_rate = clampf(rate, MIN_INFECTION_COUNTDOWN_RATE, 1.0)
	return true


func is_infection_rate_bound() -> bool:
	return _infection_rate_bound


func trait_xp_bonus() -> float:
	# The bound run XP bonus as a fraction (0.20 = +20 %; 0.0 when unbound).
	return float(_xp_bonus_bp) / float(XP_BONUS_SCALE)


func trait_xp_carry() -> int:
	# The carried remainder in 1 / XP_BONUS_SCALE XP (diagnostics / tests).
	return _xp_bonus_carry


func granted_xp_total() -> int:
	# total_xp WITHOUT the Soul Collector share: what grants themselves added.
	return total_xp - trait_bonus_xp


func _trait_xp_share(base: int) -> int:
	# SOUL COLLECTOR: the whole XP of base x bonus plus the carried rest; the
	# new rest is carried again (exact, no float rounding).
	if _xp_bonus_bp <= 0 or base <= 0:
		return 0
	var scaled := base * _xp_bonus_bp + _xp_bonus_carry
	@warning_ignore("integer_division")
	var share := scaled / XP_BONUS_SCALE
	_xp_bonus_carry = scaled % XP_BONUS_SCALE
	trait_bonus_xp += share
	return share


func _try_lethal_rescue() -> bool:
	# SECOND WIND (see LETHAL RESCUE): spends one charge and leaves EXACTLY
	# rescue_health_fraction x max_hp. false (nothing changes) without one.
	if rescue_charges <= 0 or rescue_health_fraction <= 0.0:
		return false
	rescue_charges -= 1
	rescues_used += 1
	hp = clampf(max_hp * rescue_health_fraction, 0.0, max_hp)
	rescue_hp_restored += hp
	last_hit_rescued = true
	return true


func get_armour() -> float:
	return armour


func get_luck_bonus() -> float:
	return luck_bonus


func get_character_stats() -> Dictionary:
	# Plain data (snapshot / HUD / tests): the run's authoritative values.
	return {"bound": _character_bound, "max_hp": max_hp, "armour": armour, "luck": luck_bonus}


static func mitigated_hp_damage(damage: float, armour_fraction: float) -> float:
	# THE armour formula (pure; previews and tests use the same code):
	# damage x (1 - armour), armour sanitized into [0, MAX_ARMOUR]. Invalid
	# damage deals nothing; invalid armour is neutral (full damage).
	var clean := sanitized_hp_damage(damage)
	var reduction := clampf(armour_fraction, 0.0, MAX_ARMOUR) if is_finite(armour_fraction) else 0.0
	return clean * (1.0 - reduction)


func get_meta_supplies() -> Dictionary:
	# The run's frozen shared Cure policy (plain data; snapshot/HUD/tests).
	return {"bound": _meta_bound, "capacity": _meta_cure_capacity, "starting_cures": _meta_starting_cures,
		"starting_granted": starting_cures_granted}


func can_collect_cure() -> bool:
	# Healing always works while infected; otherwise there must be room.
	if expired:
		return false
	return infected or cures < get_capacity()


func needs_rescue() -> bool:
	# An infected player without a carried cure who has not had a rescue
	# carrier during THIS infection. One rescue per infection episode, so a
	# player cannot farm carriers by staying infected.
	return is_infected() and cures == 0 and rescue_episode != infection_episode


func get_infection_ratio() -> float:
	# 1.0 = just infected, 0.0 = expired; 0.0 while healthy. Relative to THIS
	# infection's start duration (see SHRINKING COUNTDOWN).
	if not infected:
		return 0.0
	return clampf(infection_remaining / maxf(get_infection_duration(), 0.001), 0.0, 1.0)


# ------------------------------------------------------- shrinking countdown --
# User request: the more often a run actually becomes infected,
# the shorter each new countdown is:
#   duration(n) = max(minimum_infection_seconds,
#                     infection_seconds - infection_reduction_per_episode x (n - 1))
# for the n-th infection that STARTS in this run. Standard: 30, 27, 24, 21,
# 18, 15, 12, 9, 6, then 5, 5, 5 ... seconds (10th infection onwards). A 5 s
# infection starts directly in the critical warning phase (threshold 5 s);
# the warning cadence and its sound throttle are unchanged, so the cue still
# plays at most twice per second. infection_episode is the only counter: a carried
# cure that stops a hit does not start an episode, a worsening hit inside an
# episode does not start one either, and healing keeps the count. A new
# RunState (new run, Restart) starts again at 30 s.

func base_episode_duration(episode: int) -> float:
	# The shrinking start duration WITHOUT mutations (30, 27, 24 ... 5).
	var index := maxi(1, episode) - 1
	# float(index) is at most a few thousand in any real run; the clamp
	# keeps even absurd counts finite and at the floor.
	var value := rules.infection_seconds - rules.infection_reduction_per_episode * float(index)
	return clampf(value, rules.minimum_infection_seconds, rules.infection_seconds)


func episode_duration(episode: int) -> float:
	# Start duration of the given infection number (1 = first of the run):
	# base x (1 + sum of the owned duration deltas), never below the minimum.
	# Mutated Legs -20% + Unstable Metabolism +40% -> 30 s x 1.2 = 36 s; a
	# longer timer may exceed infection_seconds (get_max_infection_duration).
	var value := base_episode_duration(episode) * mutations.multiplier(&"infection_duration_multiplier")
	return clampf(value, rules.minimum_infection_seconds, get_max_infection_duration())


func get_max_infection_duration() -> float:
	# Upper bound of any start duration (the mutation factor's own bound).
	return rules.infection_seconds * MutationState.MAX_FACTOR


func get_infection_duration() -> float:
	# Start duration of the current infection, or of the last one while
	# healthy (rules.infection_seconds before the first infection).
	if infection_duration > 0.0:
		return infection_duration
	return rules.infection_seconds


func get_next_infection_duration() -> float:
	# What the NEXT infection would start with (the HUD hint while healthy).
	return episode_duration(infection_episode + 1)


func get_warning_level() -> int:
	# 0 = calm (healthy or plenty of time), 1 = urgent, 2 = critical.
	if not is_infected():
		return 0
	if infection_remaining <= rules.critical_warning_seconds:
		return 2
	if infection_remaining <= rules.urgent_warning_seconds:
		return 1
	return 0


# ------------------------------------------------------- infection actions --

func register_hit() -> StringName:
	# LEGACY PURE-MODEL HELPER (see PLAYER VITALITY): an infecting hit with no
	# HP damage, i.e. the infection-only compatibility rule. Kept for fixtures
	# and model tests only; no runtime contact path calls it.
	return apply_player_hit(0.0, true)


static func sanitized_hp_damage(value: float) -> float:
	# A hit's HP damage as used by the model: finite, 0..MAX_HIT_HP_DAMAGE.
	# Invalid values (NaN, INF, negative) deal nothing: they never heal and
	# never invent damage.
	if not is_finite(value) or value <= 0.0:
		return 0.0
	return minf(value, MAX_HIT_HP_DAMAGE)


func apply_player_hit(hp_damage: float, infects: bool) -> StringName:
	# THE accepted-hit decision of one hostile attack that reached the player
	# (the CombatController has already checked the attack window, geometry,
	# Sand Step / Ultimate / debug protection). See PLAYER VITALITY for the
	# order; everything a listener may observe is final when this returns.
	if expired:
		return HIT_ENDED
	var damage := sanitized_hp_damage(hp_damage)
	if damage <= 0.0 and not infects:
		# A profile that does nothing is no hit: no immunity, no statistic.
		return HIT_NONE
	if immunity_remaining > 0.0:
		hits_ignored += 1
		return HIT_IMMUNE
	hits_taken += 1
	last_hit_rescued = false
	# Every accepted hit grants the same global immunity, whatever happened
	# (plus Scar Armour's offset once; see ACCEPTED-HIT IMMUNITY ORDER). It
	# covers HP AND infection: there is no second timer.
	immunity_remaining = get_hit_immunity()
	var dealt := _mitigate_hp_damage(damage)
	if dealt > 0.0:
		var before := hp
		hp = maxf(0.0, hp - dealt)
		hp_damage_taken += before - hp
		damage_hits += 1
		if hp <= 0.0 and not _try_lethal_rescue():
			# HP DEATH (actual zero, see PLAYER HP DEATH BOUNDARY) first: no
			# Cure, no new infection / episode, no penalty. A LETHAL RESCUE
			# (above) instead continues as an ordinary non-lethal hit.
			hp = 0.0
			_expire(DEFEAT_HEALTH)
			return HIT_KILLED
	if not infects:
		return HIT_DAMAGED
	return _apply_infection()


func _mitigate_hp_damage(damage: float) -> float:
	# ARMOUR (see CHARACTER STATS): the accepted hit's HP damage after
	# the run's armour, applied exactly once (the only caller is
	# apply_player_hit, after immunity and before the subtraction). Records
	# the raw and reduced amounts; never changes the attack itself.
	var dealt := mitigated_hp_damage(damage, armour)
	if temporary_damage_reduction > 0.0:
		dealt *= 1.0 - temporary_damage_reduction
	if damage > 0.0:
		last_hit_incoming_hp = damage
		last_hit_dealt_hp = dealt
		hp_damage_prevented += maxf(0.0, damage - dealt)
	return dealt


func _apply_infection() -> StringName:
	# The legacy infection rule of an ACCEPTED infecting hit (immunity and
	# hits_taken were already handled by the caller).
	if infected:
		infection_remaining = maxf(0.0, infection_remaining - get_extra_hit_penalty())
		if infection_remaining <= TIME_EPSILON:
			_expire(DEFEAT_HIT)
			return HIT_FATAL
		return HIT_WORSENED
	if cures > 0:
		# The infection would start now, but a carried cure stops it at once.
		cures -= 1
		cures_used += 1
		return HIT_CURED
	infected = true
	infection_episode += 1
	# Each started infection is shorter than the previous one (floored).
	infection_duration = episode_duration(infection_episode)
	infection_remaining = infection_duration
	# Duration first, condition second: the new timer uses the factors in
	# force BEFORE this hit (Plague Core changes no duration anyway).
	mutations.set_infected(true)
	return HIT_INFECTED


func advance(delta: float, infection_delta: float = -1.0) -> StringName:
	# Called by the Arena once per frame, ONLY while the run is PLAYING.
	# Negative or non-finite deltas are ignored rather than adding time.
	# `infection_delta` (optional) is the seconds the INFECTED COUNTDOWN loses
	# in this step when a blessing slows it (Steady Pulse, already split at
	# the blessing's end by BlessingState.infection_delta). Only the
	# countdown uses it; immunity always loses the full `delta`. A missing,
	# invalid or out-of-range value (not finite, negative or above `delta`)
	# falls back to `delta`: a slow-down can never refill time or speed the
	# countdown up. The bound INFECTION COUNTDOWN RATE (Purified Blood) then
	# scales only those countdown seconds; 1.0 leaves them bit-exact.
	if expired or not is_finite(delta) or delta <= 0.0:
		return TICK_NONE
	var countdown := delta
	if is_finite(infection_delta) and infection_delta >= 0.0 and infection_delta <= delta:
		countdown = infection_delta
	if infection_countdown_rate != 1.0:
		countdown *= infection_countdown_rate
	immunity_remaining = maxf(0.0, immunity_remaining - delta)
	if infected:
		infection_remaining = maxf(0.0, infection_remaining - countdown)
		if infection_remaining <= TIME_EPSILON:
			# The natural countdown end stays an INFECTION death.
			_expire(DEFEAT_INFECTION)
			return TICK_EXPIRED
	return TICK_NONE


func get_extra_hit_penalty() -> float:
	# Owned mutation offsets ADD to the local rules (5 - 2 + 3 = 6); shared
	# RunRules data is never edited. Never negative.
	return maxf(0.0, rules.extra_hit_penalty_seconds + mutations.hit_penalty_add())


func get_hit_immunity() -> float:
	# The normal accepted-hit immunity: rules + Scar Armour + Kept Lantern
	# (2 + 1 + 1 = 4 s; see ACCEPTED-HIT IMMUNITY ORDER).
	return maxf(0.0, rules.hit_immunity_seconds + hit_immunity_offset())


func get_unblessed_hit_immunity() -> float:
	# The same composition without the blessing (card previews: "before").
	return maxf(0.0, rules.hit_immunity_seconds + mutations.hit_immunity_bonus())


func hit_immunity_offset() -> float:
	# Steps 2 and 2b of the ACCEPTED-HIT IMMUNITY ORDER, each added once.
	return mutations.hit_immunity_bonus() + blessing_hit_immunity_add


func set_blessing_hit_immunity_add(seconds: float) -> void:
	# Pushed by the blessing owner (OasisController._apply_blessing_modifiers);
	# invalid values are neutral. A running immunity is never rewritten.
	blessing_hit_immunity_add = clampf(seconds, 0.0, MAX_BLESSING_IMMUNITY_ADD) if is_finite(seconds) else 0.0


func collect_cure(heal_immunity_seconds: float = -1.0) -> StringName:
	# The player touched a cure pickup. Only HEALED/STORED consume the pickup;
	# FULL leaves it on the ground for later.
	# `heal_immunity_seconds` (optional, OASIS REWARD HOOKS): the immunity a
	# HEAL grants instead of the normal post-hit value (Drink Deeply: 4 s),
	# still as max(running, value), never added; clamped to
	# 0..MAX_REWARD_IMMUNITY. Negative/invalid = the normal value. Storing
	# ignores it.
	if expired:
		return PICKUP_ENDED
	if infected:
		infected = false
		infection_remaining = 0.0
		# THIS genuinely entered episode was healed (counted once; episodes
		# 1, 3 and 6 make a mutation milestone due). A stored Cure that
		# prevented an infection never reaches this branch.
		mutations.set_infected(false)
		mutations.note_episode_healed(infection_episode)
		cures_collected += 1
		cures_used += 1
		# Healing grants the normal post-hit immunity (the larger of the
		# running and the full value, never added up). Without it, a player
		# who grabs a cure while still pressed against a zombie would be
		# re-infected in the very same physics step and the cure would feel
		# wasted. Storing a cure while healthy does NOT touch the immunity.
		var granted := rules.hit_immunity_seconds
		if is_finite(heal_immunity_seconds) and heal_immunity_seconds >= 0.0:
			granted = clampf(heal_immunity_seconds, 0.0, MAX_REWARD_IMMUNITY)
		immunity_remaining = maxf(immunity_remaining, granted)
		return PICKUP_HEALED
	if cures >= get_capacity():
		return PICKUP_FULL
	cures += 1
	cures_collected += 1
	return PICKUP_STORED


func grant_arrival_protection(seconds: float) -> float:
	# Area travel: contact protection after arriving in another
	# area, as immunity_remaining = max(existing, seconds). It NEVER cures,
	# never touches the infection countdown, the episode or the cures, and
	# never shortens a longer running immunity. Clamped to 0..5 s; ignored
	# once the run is lost. Returns the resulting immunity.
	if expired or not is_finite(seconds):
		return immunity_remaining
	immunity_remaining = maxf(immunity_remaining, clampf(seconds, 0.0, MAX_ARRIVAL_PROTECTION))
	return immunity_remaining


# ------------------------------------------------------- oasis reward hooks --
# OASIS REWARD HOOKS: narrow entry points for oasis rewards; none of them is
# reachable from ordinary pickups or hits.
#   collect_cure(seconds)     Drink Deeply's heal immunity (see above)
#   extend_hit_immunity(s)    Oasis Ward: immunity = max(running, s) right
#                             after an ACCEPTED hit set the normal value; it
#                             replaces the normal immunity, never adds to it
#   trade_stored_cure()       Offering: one carried Cure leaves the pouch
#                             (never a use, a heal or a recovery)
#   advance(delta, scaled)    Steady Pulse: the infected countdown's share

func extend_hit_immunity(seconds: float) -> float:
	# Returns the resulting immunity. Ignored once the run is lost or for an
	# invalid value; never shortens a longer running immunity. The ward value
	# REPLACES the hit's base value; Scar Armour's offset is added to it once
	# (ACCEPTED-HIT IMMUNITY ORDER): ward 4 s + 1 s = 5 s, never 2 + 1 + 4.
	if expired or not is_finite(seconds) or seconds <= 0.0:
		return immunity_remaining
	# The blessing's addition is 0 here in practice: a ward and the Kept
	# Lantern share the ONE blessing slot and can never be active together.
	var granted := clampf(seconds, 0.0, MAX_REWARD_IMMUNITY) + hit_immunity_offset()
	immunity_remaining = maxf(immunity_remaining, granted)
	return immunity_remaining


func trade_stored_cure() -> bool:
	# One carried Cure is given away (Offering). Refused (false, nothing
	# changes) without a carried Cure or after the result. It is not counted
	# as used or collected, cannot heal and never notes a mutation recovery.
	if expired or cures <= 0:
		return false
	cures -= 1
	cures_traded += 1
	return true


func mark_rescue_granted() -> void:
	# The Arena spawned (or otherwise provided) this episode's rescue.
	rescue_episode = infection_episode


func heal_hp(amount: float) -> float:
	# A medkit pickup or the Oasis "Mend Wounds" card (see PLAYER VITALITY).
	# Returns the HP really gained: 0 (nothing changes) for an invalid amount,
	# at full HP, at 0 HP or after the result. Healing NEVER revives, never
	# cures the infection, never touches Cures or immunity.
	if not needs_healing() or not is_finite(amount) or amount <= 0.0:
		return 0.0
	var gained := minf(minf(amount, MAX_HEAL_HP), max_hp - hp)
	if gained <= 0.0:
		return 0.0
	hp = minf(max_hp, hp + gained)
	hp_healed += gained
	hp_heals += 1
	return gained


func can_pay_hp(amount: float) -> bool:
	# See HP PAYMENT: a finite positive amount that leaves at least
	# MIN_HP_AFTER_PAYMENT HP in a running, living run.
	if expired or not is_finite(amount) or amount <= 0.0 or amount > MAX_HIT_HP_DAMAGE:
		return false
	return hp - amount >= MIN_HP_AFTER_PAYMENT


func pay_hp(amount: float) -> bool:
	# See HP PAYMENT. All or nothing; never lethal, never a hit.
	if not can_pay_hp(amount):
		return false
	hp -= amount
	hp_paid += amount
	return true


func set_temporary_damage_reduction(fraction: float) -> void:
	# See HP PAYMENT: an absolute value (0 restores full damage).
	temporary_damage_reduction = clampf(fraction, 0.0, MAX_TEMPORARY_REDUCTION) if is_finite(fraction) else 0.0


func _expire(reason: StringName = DEFEAT_INFECTION) -> void:
	# Terminal: the run is lost. `reason` is DEFEAT_HEALTH, DEFEAT_INFECTION
	# or DEFEAT_HIT; the first terminal reason is kept.
	if not expired:
		defeat_reason = reason
	expired = true
	infection_remaining = 0.0
	# Immunity no longer matters; clear it so displays do not show it.
	immunity_remaining = 0.0


# --------------------------------------------------------------- experience --

func xp_required(for_level: int) -> int:
	# XP needed to go from `for_level` to `for_level + 1` (see RunRules).
	var n := clampi(for_level, 1, LEVEL_CURVE_CAP) - 1
	var quadratic := floori(rules.xp_quadratic * float(n) * float(n))
	return maxi(1, rules.xp_first_level + rules.xp_linear_step * n + quadratic)


func xp_to_next_level() -> int:
	return xp_required(level)


func add_xp(amount: int) -> int:
	# Adds XP from one grant and returns how many levels were gained. Enemy
	# kills reach this only through collected Mutation Shards, whose drain
	# chunks larger totals into grants of at most MAX_XP_PER_GRANT (see
	# scripts/shards/mutation_shard_model.gd); Oasis Supplies and the Insight
	# quest's station rewards are collectible Shard deposits too. Every level
	# gained here queues an UNQUALIFIED CHOICE_SOURCE_XP choice. Large
	# grants may cross several levels at once: each one is counted exactly
	# once in pending_level_ups, in order, so no choice is lost or doubled.
	# Kills are only rewarded while the run can still use them.
	# SOUL COLLECTOR (RECOVERY TRAITS): the clamped grant gains its exact
	# trait share once, here (0 when unbound, so the grant is unchanged).
	if expired or amount <= 0:
		return 0
	amount = mini(amount, MAX_XP_PER_GRANT)
	amount += _trait_xp_share(amount)
	xp += amount
	total_xp += amount
	var gained := 0
	var required := xp_required(level)
	while xp >= required and gained < MAX_LEVELS_PER_GRANT:
		xp -= required
		level += 1
		gained += 1
		required = xp_required(level)
	# Collected XP is never an Insight source (see CHOICE PROVENANCE).
	_push_choice(CHOICE_SOURCE_XP, false, gained)
	return gained


func grant_bonus_level(source: StringName = CHOICE_SOURCE_BONUS, insight_eligible: bool = false) -> int:
	# A one-time encounter reward fills exactly the current XP bar. This is
	# deliberately separate from a single kill grant's 10,000 XP cap: even a
	# very late Endless level gets ONE level/offer in constant time, without
	# thousands of artificial kill grants or losing the pending choice.
	# The queued choice's provenance is frozen NOW (see CHOICE PROVENANCE):
	# without explicit arguments it is an ordinary, unqualified bonus level.
	if expired:
		return 0
	var earned := maxi(1, xp_required(level) - xp)
	total_xp += earned
	xp = 0
	level += 1
	var clean := _clean_source(source)
	_push_choice(clean, insight_eligible and INSIGHT_CHOICE_SOURCES.has(clean), 1)
	return earned


func consume_level_up() -> bool:
	# One pending choice was resolved (an upgrade was accepted, or the
	# defensive "no eligible card" fallback skipped it). Pops the head
	# provenance with it (the two never disagree).
	return not _pop_choice().is_empty()


func peek_choice() -> Dictionary:
	# The HEAD choice (the one the next/current offer belongs to):
	# {"source", "insight", "serial"}, or {} when nothing is pending.
	if _pending <= 0 or _choice_runs.is_empty():
		return {}
	var head: Dictionary = _choice_runs[0]
	return {"source": head.source, "insight": bool(head.insight), "serial": _head_serial}


func choice_serial() -> int:
	return _head_serial


func choice_queue() -> Array:
	# Plain copy of the run-length queue (inspection/snapshot).
	var rows: Array = []
	for run in _choice_runs:
		rows.append({"source": String(run.source), "insight": bool(run.insight), "count": int(run.count)})
	return rows


func qualifying_choices() -> int:
	var count := 0
	for run in _choice_runs:
		if bool(run.insight):
			count += int(run.count)
	return count


func _push_choice(source: StringName, qualifies: bool, count: int) -> void:
	if count <= 0:
		return
	if not _choice_runs.is_empty():
		var last: Dictionary = _choice_runs[_choice_runs.size() - 1]
		if StringName(last.source) == source and bool(last.insight) == qualifies:
			last.count = int(last.count) + count
			_pending += count
			return
	_choice_runs.append({"source": source, "insight": qualifies, "count": count})
	_pending += count


func _pop_choice() -> Dictionary:
	if _pending <= 0 or _choice_runs.is_empty():
		_pending = 0
		_choice_runs.clear()
		return {}
	var head: Dictionary = _choice_runs[0]
	var popped := {"source": head.source, "insight": bool(head.insight), "serial": _head_serial}
	head.count = int(head.count) - 1
	if int(head.count) <= 0:
		_choice_runs.remove_at(0)
	_pending -= 1
	_head_serial += 1
	return popped


func _set_pending_external(value: int) -> void:
	# See CHOICE PROVENANCE: an external counter write keeps the queue in
	# sync. Lowering drops the OLDEST choices (as if resolved); raising adds
	# unqualified CHOICE_SOURCE_LEGACY choices (never Insight).
	var target := maxi(0, value)
	if target == _pending:
		return
	external_pending_edits += 1
	while _pending > target:
		_pop_choice()
	if target > _pending:
		_push_choice(CHOICE_SOURCE_LEGACY, false, target - _pending)


static func _clean_source(source: StringName) -> StringName:
	var text := String(source).strip_edges()
	if text.is_empty() or text.length() > MAX_SOURCE_LENGTH:
		return CHOICE_SOURCE_BONUS
	return StringName(text)


func get_choice_level() -> int:
	# The level whose choice is resolved next. With level 7 and 2 pending
	# choices, the next modal belongs to level 6, then level 7.
	return maxi(2, level - pending_level_ups + 1)


func get_xp_ratio() -> float:
	return clampf(float(xp) / float(maxi(1, xp_required(level))), 0.0, 1.0)


# ----------------------------------------------------------------- snapshot --

func to_snapshot() -> Dictionary:
	# Plain data (no objects) for inspection and possible future persistence.
	# Current area travel keeps this model alive rather than using a snapshot.
	# World objects (cure pickups on the ground, the rescue carrier) are NOT
	# part of it: they belong to the arena that spawned them.
	return {
		"version": SNAPSHOT_VERSION,
		"mutation": mutations.to_snapshot(),
		"insight": insight.to_snapshot(),
		# Version 8: the player vitality (see the SNAPSHOT_VERSION note).
		"max_hp": max_hp,
		"hp": hp,
		"hp_damage_taken": hp_damage_taken,
		"hp_healed": hp_healed,
		"hp_heals": hp_heals,
		# Character stats (additive, informational like "max_hp"): the bound character
		# stats. Restore never re-binds, raises or lowers them from here.
		"character_stats": get_character_stats(),
		"hp_damage_prevented": hp_damage_prevented,
		"defeat_reason": String(defeat_reason),
		"infected": infected,
		"infection_remaining": infection_remaining,
		"infection_duration": infection_duration,
		"immunity_remaining": immunity_remaining,
		"expired": expired,
		"infection_episode": infection_episode,
		"rescue_episode": rescue_episode,
		"cures": cures,
		# Version 7: the frozen shared Cure policy of this run (informational;
		# restore never re-binds, raises or refills from it).
		"meta_supplies": get_meta_supplies(),
		"level": level,
		"xp": xp,
		"total_xp": total_xp,
		"pending_level_ups": pending_level_ups,
		# Version 6: the provenance of every pending choice (run-length).
		"choice_queue": choice_queue(),
		"hits_taken": hits_taken,
		"hits_ignored": hits_ignored,
		"cures_collected": cures_collected,
		"cures_used": cures_used,
		# Statistic only; additive key (older version 5 data restores 0).
		"cures_traded": cures_traded,
	}


func restore_snapshot(data: Dictionary) -> bool:
	# Restores a snapshot made by to_snapshot(). Returns false (and changes
	# nothing) for an unsupported version. Out-of-range values are CLAMPED to
	# the rules of THIS state, so a snapshot can never break the invariants.
	# Shared progression: the carried Cures are clamped to THIS run's live capacity
	# (rules + the shared pouch bound at its start). Neither the retired
	# "cistern_cure_slot_unlocked" flag (versions 5/6) nor the informational
	# "meta_supplies" block (version 7) can raise the capacity, re-bind the
	# frozen entitlement or pack another Cure.
	# Version 1 snapshots carry no infection_duration; it is then
	# derived from the episode count, exactly as register_hit() would have.
	var version := int(data.get("version", -1))
	if version < OLDEST_SUPPORTED_SNAPSHOT or version > SNAPSHOT_VERSION:
		return false
	# Nested unsupported formats reject the whole restore before any fields
	# or signals change. Older outer versions carry no Insight state.
	if version >= 4 and data.get("insight", {}) is Dictionary:
		if not InsightState.is_supported_version(data.get("insight", {}) as Dictionary):
			return false
	# VITALITY (version 8, see the SNAPSHOT_VERSION note): validated BEFORE any
	# field changes. Older versions restore healthy at the live maximum.
	var restored_hp := max_hp
	var restored_reason := DEFEAT_NONE
	var snapshot_expired := bool(data.get("expired", false))
	if version >= 8:
		var raw_hp: Variant = data.get("hp", null)
		if not (raw_hp is float or raw_hp is int) or not is_finite(float(raw_hp)):
			return false
		restored_hp = clampf(float(raw_hp), 0.0, max_hp)
		if restored_hp <= 0.0 and not snapshot_expired:
			# Alive with no health is contradictory: refuse, change nothing.
			return false
		var raw_reason := StringName(str(data.get("defeat_reason", "")))
		if raw_reason in [DEFEAT_HEALTH, DEFEAT_INFECTION, DEFEAT_HIT]:
			restored_reason = raw_reason
	if snapshot_expired and restored_reason == DEFEAT_NONE:
		# A lost legacy run (or a v8 run without a valid reason) was an
		# infection death: the only defeat a pre-health (version < 8) snapshot can hold.
		restored_reason = DEFEAT_INFECTION
	if not snapshot_expired:
		restored_reason = DEFEAT_NONE
	if restored_reason == DEFEAT_HEALTH:
		restored_hp = 0.0
	hp = restored_hp
	defeat_reason = restored_reason
	hp_damage_taken = _clean_float(data.get("hp_damage_taken", 0.0), 0.0, 1.0e12) if version >= 8 else 0.0
	hp_healed = _clean_float(data.get("hp_healed", 0.0), 0.0, 1.0e12) if version >= 8 else 0.0
	var raw_heals: Variant = data.get("hp_heals", 0)
	hp_heals = maxi(0, int(raw_heals)) if version >= 8 and (raw_heals is int or (raw_heals is float and is_finite(raw_heals))) else 0
	# Old snapshots represent Human runs with no mutation offer consumed.
	mutations.restore_snapshot(data.get("mutation", {}) if version >= 3 and data.get("mutation", {}) is Dictionary else {})
	insight.restore_snapshot(data.get("insight", {}) if version >= 4 and data.get("insight", {}) is Dictionary else {})
	expired = bool(data.get("expired", false))
	infected = bool(data.get("infected", false))
	immunity_remaining = _clean_float(data.get("immunity_remaining", 0.0), 0.0, get_hit_immunity())
	infection_episode = maxi(0, int(data.get("infection_episode", 0)))
	if infected and not expired and infection_episode <= 0:
		# An infection always belongs to an episode: count it as the first.
		infection_episode = 1
	# The start duration must lie between the floor and the first duration;
	# a missing (version 1) or broken value falls back to the formula.
	infection_duration = 0.0
	if infection_episode > 0:
		var raw: Variant = data.get("infection_duration", null)
		var duration := episode_duration(infection_episode)
		if version >= 2 and (raw is float or raw is int) and is_finite(float(raw)):
			duration = float(raw)
		infection_duration = clampf(duration, rules.minimum_infection_seconds, get_max_infection_duration())
	infection_remaining = _clean_float(data.get("infection_remaining", 0.0), 0.0, get_infection_duration())
	rescue_episode = clampi(int(data.get("rescue_episode", 0)), 0, infection_episode)
	cures = clampi(int(data.get("cures", 0)), 0, get_capacity())
	level = maxi(1, int(data.get("level", 1)))
	xp = clampi(int(data.get("xp", 0)), 0, xp_required(level) - 1)
	total_xp = maxi(0, int(data.get("total_xp", 0)))
	_restore_choice_queue(maxi(0, int(data.get("pending_level_ups", 0))),
		data.get("choice_queue", null) if version >= 6 else null)
	hits_taken = maxi(0, int(data.get("hits_taken", 0)))
	hits_ignored = maxi(0, int(data.get("hits_ignored", 0)))
	cures_collected = maxi(0, int(data.get("cures_collected", 0)))
	cures_used = maxi(0, int(data.get("cures_used", 0)))
	var traded: Variant = data.get("cures_traded", 0)
	cures_traded = maxi(0, int(traded)) if (traded is int or (traded is float and is_finite(traded))) else 0
	if expired:
		infection_remaining = 0.0
		immunity_remaining = 0.0
	elif infected and infection_remaining <= TIME_EPSILON:
		# A live infection with no time left is contradictory; treat it as
		# a fresh infection rather than an instant, unexplained defeat.
		infection_remaining = get_infection_duration()
	if not infected:
		infection_remaining = 0.0
	elif cures > 0 and not expired:
		# Keep the invariant "infected implies no carried cure": the carried
		# cure is used immediately, exactly as register_hit() would have.
		cures -= 1
		cures_used += 1
		infected = false
		infection_remaining = 0.0
	# The mutation condition mirrors the restored, validated infection state.
	mutations.set_infected(infected and not expired)
	return true


func _restore_choice_queue(pending: int, raw: Variant) -> void:
	# LEGACY ADAPTER: snapshots before version 6 (and a malformed or
	# inconsistent queue) restore every pending choice as ONE unqualified
	# CHOICE_SOURCE_LEGACY run: an old pending choice is never relabelled as a
	# chest choice. A valid version-6 queue must sum to pending_level_ups;
	# its "insight" flag survives only for an INSIGHT_CHOICE_SOURCES source.
	_choice_runs.clear()
	_pending = 0
	_head_serial += 1
	if raw is Array:
		var rows: Array[Dictionary] = []
		var total := 0
		var valid := true
		for entry: Variant in raw:
			if not (entry is Dictionary):
				valid = false
				break
			var count: Variant = (entry as Dictionary).get("count", 0)
			var source: Variant = (entry as Dictionary).get("source", "")
			if not (count is int or count is float) or not is_finite(float(count)) or int(count) <= 0 \
					or not (source is String or source is StringName):
				valid = false
				break
			var clean := _clean_source(StringName(source))
			var row_qualifies: bool = (entry as Dictionary).get("insight", false) == true \
					and INSIGHT_CHOICE_SOURCES.has(clean)
			rows.append({"source": clean, "insight": row_qualifies, "count": int(count)})
			total += int(count)
			if total > pending:
				valid = false
				break
		if valid and total == pending:
			for row in rows:
				_push_choice(row.source, row.insight, row.count)
			return
	_push_choice(CHOICE_SOURCE_LEGACY, false, pending)


static func _clean_float(value: Variant, low: float, high: float) -> float:
	if not (value is float or value is int):
		return low
	var number := float(value)
	if not is_finite(number):
		return low
	return clampf(number, low, high)
