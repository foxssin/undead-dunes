extends RefCounted

# REWARD PROVENANCE (permanent economy, docs/ARCHITECTURE.md "Meta economy"). Assigned AT
# SPAWN, never guessed on death: SpawnDirector.spawn_definition() stamps
# every enemy with PROVENANCE_META before it enters the tree, from the spawn
# owner's "provenance" modifier (default PROVENANCE_REGULAR: ordinary
# arrivals, scheduled bosses, encounter waves, the rescue carrier). The
# optional boss owner passes PROVENANCE_OPTIONAL_BOSS, debug spawns
# PROVENANCE_DEBUG, the Necromancer's raised Walkers PROVENANCE_SUMMONED
# (scripts/director/necromancer_controller.gd; their deaths are additionally
# reward-free through the Arena's raised-Walker branch). The same
# predicate governs qualified-time hits and kill currency, so farming a
# non-regular target can neither earn kill Coins nor refresh the qualified
# window even when it never dies. An enemy WITHOUT the stamp (a hand-made
# test actor) is not a reward target.
const PROVENANCE_META := &"reward_provenance"
const PROVENANCE_REGULAR := &"regular"
const PROVENANCE_SUMMONED := &"summoned"
const PROVENANCE_OPTIONAL_BOSS := &"optional_boss"
const PROVENANCE_DEBUG := &"debug"


static func is_reward_target(enemy: Node) -> bool:
	return is_instance_valid(enemy) \
		and StringName(enemy.get_meta(PROVENANCE_META, &"")) == PROVENANCE_REGULAR \
		and not enemy.is_in_group(&"summoned_enemies") and not enemy.is_in_group(&"debug_enemies")


static func is_excluded_target(enemy: Node) -> bool:
	# The EXPLICIT exclusion (a non-regular stamp, a summoned or debug group).
	# Governs the Ultimate kill charge and the qualified-time hit window; in
	# production every enemy carries a stamp, so this equals
	# `not is_reward_target`. Only the kill currency additionally requires the
	# positive regular stamp (no stamp, no Coin).
	if not is_instance_valid(enemy):
		return true
	var stamp := StringName(enemy.get_meta(PROVENANCE_META, &""))
	return (stamp != &"" and stamp != PROVENANCE_REGULAR) or enemy.is_in_group(&"summoned_enemies") \
		or enemy.is_in_group(&"debug_enemies")


static func is_player_attributed(kind: int) -> bool:
	# Every accepted PLAYER damage family: direct, secondary (blast, shard,
	# trail, impact), bleed, every Ultimate kind and an equipped passive
	# (PASSIVE). NONE (hazards, debug, plain take_hit) and unknown
	# kinds are not.
	# COMBAT TARGETING NOTE: this is a numeric RANGE kept for the LIVE pipeline
	# only (Arena Coins, DeathContext.is_player_attributed). A kind appended
	# after PASSIVE would fall outside it, but a kind inserted inside it would
	# silently become player-attributed, so no enemy / environment kind may
	# ever be added here (none is; kinds are never renumbered). New policies
	# decide ownership from explicit facts instead: CombatTeam, the
	# HitProvenance source / reward instigator and the explicit
	# HitProvenance.LEGACY_PLAYER_KINDS list (docs/ARCHITECTURE.md "Combat targeting and provenance").
	return kind >= PROJECTILE and kind <= PASSIVE

# ---------------------------------------------------------------------------
# DamageSource: EXPLICIT damage attribution for kills and death procs.
#
# Preloaded (never a global class) by enemy.gd, bullet.gd, player.gd and
# CombatController. Every damaging call that matters for a proc passes one of
# these kinds through Enemy.take_attributed_hit(); the enemy records the kind
# of the hit that killed it (Enemy.death_cause) before `defeated` fires.
# Plain take_hit() calls (hazards, tests, debug tools) stay NONE.
#
#   NONE             unattributed (never triggers a weapon death proc)
#   PROJECTILE       a direct bullet/pellet hit (Pierce and Ricochet included)
#   MELEE            a direct melee (scythe) hit, Whirlwind included
#   PRIMARY_BLEED    a tick of bleed the scythe applied itself (Bleeding Edge)
#   INHERITED_BLEED  a tick of bleed received from a dying enemy (spread)
#   IMPACT           Heavy Impact collision damage (a shoved body)
#   POWDER_BLAST     a Powder Mark death explosion (Gunslinger skill)
#   SHRAPNEL         a Shrapnel Charge ground shard (Scattergunner skill)
#   BLOOD_TRAIL      a Blood Path trail segment (Desert Reaper skill)
#   ULTIMATE         direct damage of an equipped Ultimate (a Sun Lance shot,
#                    a Crossfire crossing-layer hit, a Last Harvest cut, the
#                    AMPLIFIED share of a Titan Scythe swing and every Titan
#                    swing hit outside the normal swing shape). A Crossfire
#                    pellet stays PROJECTILE: it is the weapon's own pellet.
#   ULTIMATE_BURN    a Dragon Breath burn tick (primary or inherited); a
#                    silent periodic tick like bleed, but NEVER weapon bleed
#   ULTIMATE_FIELD   a Gravity Core tick. Exactly an ULTIMATE hit
#                    for every damage, kill and proc rule (is_ultimate,
#                    is_secondary); only the struck enemy's LOCAL feedback
#                    differs: no white hit flash and no hit sound per target
#                    and tick (enemy.gd take_hit), so a pulled cluster does
#                    not strobe. Scoped to this one source: every other hit
#                    keeps its feedback.
#   PASSIVE          an equipped PASSIVE's own damage (docs/ARCHITECTURE.md
#                    "Passives": a Warden Blades cut or a
#                    Sentinel Revolvers shot, alias PASSIVE_WEAPON). SECONDARY and
#                    proc-free like an Ultimate kind: no Soul Harvest, bleed
#                    spread, Powder Mark, Shrapnel, Heavy Impact, crit, pellet
#                    or ricochet logic, never a direct weapon hit (no Ultimate
#                    kill charge, never refreshes the qualified-time combat
#                    window), never an Ultimate kind. Its kills are ordinary
#                    player kills of the ONE Arena kill pipeline (count, shard
#                    XP, drops, the kill Coin of a reward target for the
#                    played character). The struck enemy keeps its white hit
#                    flash but requests no per-target hit sound
#                    (is_quiet_hit): the passive's owner plays ONE restrained
#                    cue behind a shared cooldown instead.
#
# ULTIMATE ATTRIBUTION (scripts/ultimates/, docs/ARCHITECTURE.md
# "Ultimates"): every ultimate kind is SECONDARY. Every proc rule below is a
# whitelist of PROJECTILE / MELEE / PRIMARY_BLEED, so an ultimate kill never
# counts for Soul Harvest, never spreads bleed, never detonates a Powder Mark,
# never drops Shrapnel, never arms Heavy Impact and never recharges an
# Ultimate as a direct weapon kill (is_direct_weapon). The kill itself still
# goes through the ONE Arena kill pipeline (count, shard XP, drops,
# achievements, the permanent kill Coin of a reward target) exactly once.
#
# PROC POLICY (one place, read by CombatController.on_kill_accepted)
#   Soul Harvest counts MELEE and PRIMARY_BLEED kills only.
#   Bleed spread may start from a DIRECT (PROJECTILE/MELEE) or PRIMARY_BLEED
#   death only, and only with remaining PRIMARY bleed. INHERITED_BLEED,
#   IMPACT, POWDER_BLAST, SHRAPNEL and BLOOD_TRAIL kills are secondary: they
#   never start another death proc, so no chain can recurse.
#   A Powder Mark detonates only on a DIRECT weapon death (PROJECTILE/MELEE)
#   or the character's OWN bleed (PRIMARY_BLEED); the game has no burn
#   damage, so there is no burn kind. Every genuine kill, secondary or not,
#   still goes through the ONE arena kill pipeline (single XP/drop/
#   achievement credit).
# ---------------------------------------------------------------------------

const NONE := 0
const PROJECTILE := 1
const MELEE := 2
const PRIMARY_BLEED := 3
const INHERITED_BLEED := 4
const IMPACT := 5
const POWDER_BLAST := 6
const SHRAPNEL := 7
const BLOOD_TRAIL := 8
const ULTIMATE := 9
const ULTIMATE_BURN := 10
const ULTIMATE_FIELD := 11
const PASSIVE := 12
# PASSIVE_WEAPON: the SAME kind under a weapon-passive name. A
# Sentinel Revolvers shot uses it exactly like a Warden Blades cut (secondary,
# proc-free, quiet, never a direct weapon hit, kills through the ONE kill
# pipeline). An alias, not a new kind: every rule above already covers it.
const PASSIVE_WEAPON := PASSIVE


static func is_bleed(kind: int) -> bool:
	return kind == PRIMARY_BLEED or kind == INHERITED_BLEED


static func counts_for_soul_harvest(kind: int) -> bool:
	# Scythe-attributed kills: the swing itself or the scythe's own bleed.
	return kind == MELEE or kind == PRIMARY_BLEED


static func may_spread_bleed(kind: int) -> bool:
	# Direct or primary-bleed deaths only; secondary kills never chain.
	return kind == PROJECTILE or kind == MELEE or kind == PRIMARY_BLEED


static func may_detonate_mark(kind: int) -> bool:
	# Powder Mark: own direct weapon damage or own bleed only. Explosions,
	# shards, trails, Heavy Impact, inherited bleed and unattributed damage
	# (hazards, debug) never detonate a mark, so no explosion chain exists.
	return kind == PROJECTILE or kind == MELEE or kind == PRIMARY_BLEED


static func is_secondary(kind: int) -> bool:
	return kind == INHERITED_BLEED or kind == IMPACT or kind == POWDER_BLAST or kind == SHRAPNEL \
		or kind == BLOOD_TRAIL or is_ultimate(kind) or kind == PASSIVE


static func is_passive(kind: int) -> bool:
	return kind == PASSIVE


static func is_quiet_hit(kind: int) -> bool:
	# A non-lethal hit that keeps the white flash but requests NO per-target
	# hit sound (see PASSIVE). Gravity Core ticks are quieter still
	# (is_quiet_field: no flash either).
	return kind == PASSIVE


static func is_ultimate(kind: int) -> bool:
	return kind == ULTIMATE or kind == ULTIMATE_BURN or kind == ULTIMATE_FIELD


static func is_quiet_field(kind: int) -> bool:
	# A Gravity Core tick: full ULTIMATE damage semantics, no per-target hit
	# flash or hit sound (see ULTIMATE_FIELD). Never periodic bleed / burn.
	return kind == ULTIMATE_FIELD


static func is_periodic(kind: int) -> bool:
	# Silent, proc-free periodic ticks: weapon bleed and ultimate burns. Only
	# the presentation (no hit sound, a tinted pulse) is shared; a burn is
	# never weapon bleed for any proc rule above.
	return is_bleed(kind) or kind == ULTIMATE_BURN


static func is_direct_weapon(kind: int) -> bool:
	# A REGULAR direct weapon kill/hit of the character's own weapon: the only
	# kind that adds Ultimate kill charge and refreshes the qualified-time
	# combat window.
	return kind == PROJECTILE or kind == MELEE
