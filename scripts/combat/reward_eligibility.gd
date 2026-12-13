extends RefCounted

# ---------------------------------------------------------------------------
# RewardEligibility: the ACCEPTED future reward rules as a PURE decision
# (package 4e, docs/COMBAT_TARGETING.md "Reward eligibility"). Preloaded
# (never a global class); static functions over plain values only.
#
# LIVE SCOPE (CHANGED CONTRACT, Coin Rewards; was "not live" in 4e)
#   Exactly ONE answer is live: the Arena's ONE kill pipeline (arena.gd
#   on_enemy_defeated) reads `coin_drop_eligible` of every accepted death
#   (frozen killing hit, spawn facts) to decide whether that death may ROLL
#   for a physical Coin pickup (docs/COIN_REWARDS.md). Every other answer
#   (XP, kill credit, procs, Ultimate charge) is still NOT live:
#   CombatController.on_kill_accepted, the Ultimate charge and Skill Point
#   units keep their current rules unchanged. This model never credits
#   anything, never touches an autoload and never reads a node.
#   Step 9 (CHANGED CONTRACT): pipeline_route() is LIVE too. It sends ONLY
#   the new enemy / environment-sourced deaths (Step 9 enemy fields) into the
#   causal / assist / none branches; every death that existed before keeps
#   ROUTE_LEGACY, i.e. the unchanged pipeline (see ARENA PIPELINE ROUTE).
#
# INPUTS (all explicit)
#   killing_hit    the victim's frozen killing HitProvenance (DeathContext.
#                  get_killing_hit()), or null
#   reward_target  DamageSource.is_reward_target(victim) at death (REGULAR
#                  spawn stamp, not summoned / debug)
#   excluded       DamageSource.is_excluded_target(victim), or an optional
#                  boss kill (spawn exclusions: debug / summoned / optional)
#   boss           the victim is a boss
#   player_assist  an EXPLICIT assist qualification decided by the caller.
#                  This package invents no wall-clock window and keeps no
#                  damage-contributor dictionary.
#
# KILL CLASSES (exactly one)
#   CLASS_PLAYER         the PLAYER's own attack (source and instigator
#                        PLAYER). Current proc rules by the technical kind:
#                        DamageSource whitelists decide Soul Harvest / bleed
#                        spread / Powder Mark, Ultimate charge only for a
#                        direct weapon kind; nothing is broadened.
#   CLASS_LEGACY_PLAYER  an UNMIGRATED producer whose legacy kind is an
#                        existing player family (HitProvenance LEGACY bridge):
#                        exactly the same answers as CLASS_PLAYER, so melee,
#                        passives, Ultimates and bleed keep today's rules.
#   CLASS_CAUSAL_CHAIN   an ENEMY / ENVIRONMENT damage source whose reward
#                        instigator is the PLAYER through an EXPLICIT
#                        derivation (e.g. a player-triggered Bloater chain):
#                        XP / drops and player kill credit; the damage stays
#                        enemy-owned, so no weapon proc and no Ultimate charge
#   CLASS_ASSIST         no player kill, but player_assist is true: XP / drops
#                        and assist credit, no kill credit, procs or charge
#   CLASS_NONE           pure enemy / environment kills, unknown identities
#                        and legacy unattributed (NONE) deaths: nothing.
#                        UNKNOWN REWARD IDENTITY fails closed: a non-legacy
#                        hit naming the PLAYER team as source or instigator
#                        with id 0 (HitProvenance.has_anonymous_player_
#                        identity) is CLASS_NONE, never a player / causal
#                        kill. Ids are compared only, never dereferenced.
#                        The LEGACY bridge (identity explicitly unknown by
#                        design, see HitProvenance LEGACY) and the caller-
#                        qualified assist input keep their documented rules.
#
# COINS (CRITICAL end design)
#   Coins will ONLY come from occasional PHYSICAL collectible Coin drops and
#   from Chest rewards. coin_credit is therefore ALWAYS false: no class ever
#   deposits currency directly. coin_drop_eligible may be true ONLY for a
#   direct player kill (CLASS_PLAYER / CLASS_LEGACY_PLAYER) of a REGULAR,
#   non-excluded, non-boss victim; assists and causal chains are excluded.
#   Coin Rewards decided the rest: 5 % chance of ONE 20-Coin pickup, the
#   normal 1.75 m pickup radius (Resonance-consistent), no magnet, no
#   despawn, kept per area until the run ends; the automatic kill / time /
#   boss payouts are retired (the boss's 100 Coins moved into its chest; the
#   Cistern chest keeps its own 100 / +2 claim and is never paid twice).
#
# SPAWN EXCLUSIONS are never erased by attribution: an excluded victim gives
# no Ultimate charge and no Coin drop whatever the class (XP / drops follow
# the class exactly like the current pipeline, which also drops the shard of
# an excluded kill; the optional boss is worth 0 XP by data).
# ---------------------------------------------------------------------------

const DamageSource := preload("res://scripts/combat/damage_source.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")

const CLASS_NONE := &"none"
const CLASS_PLAYER := &"player"
const CLASS_LEGACY_PLAYER := &"legacy_player"
const CLASS_CAUSAL_CHAIN := &"causal_chain"
const CLASS_ASSIST := &"assist"

# ---------------------------------------------------------------------------
# ARENA PIPELINE ROUTE (Step 9, CHANGED CONTRACT; docs/ARCHITECTURE.md
# "Enemy interactions"). Which branch of the Arena's ONE kill pipeline a
# genuine death takes, decided ONCE from the frozen killing hit and the
# frozen assist fact, BEFORE any mutable callback:
#   ROUTE_LEGACY  the UNCHANGED current pipeline (every rule, order, RNG
#                 draw and counter exactly as before): no frozen killing hit
#                 (a hand-emitted historical fixture notice: compatibility
#                 snapshot), the LEGACY bridge (melee, bleed, skills,
#                 passives, Ultimates, plain take_hit / hazards / debug:
#                 their current rules, including legacy NONE), and every
#                 PLAYER-team source (migrated player attacks, the anonymous
#                 test bullet included: the player's own path is unchanged)
#   ROUTE_CAUSAL  a NEW enemy / environment-sourced kill whose explicit
#                 reward instigator is the PLAYER with a known id
#                 (CLASS_CAUSAL_CHAIN): XP, eligible non-Coin drops, causal
#                 kill credit; no Coin, no economy kill units, no weapon
#                 proc, no Ultimate charge or forwarding
#   ROUTE_ASSIST  a NEW enemy / environment-sourced kill without player
#                 credit but with the frozen 5 s assist (CLASS_ASSIST): XP,
#                 eligible non-Coin drops, separate assist credit; NO kill
#                 credit, no Coin, no economy units, no proc, no charge
#   ROUTE_NONE    a NEW pure enemy / environment kill (or an unknown /
#                 anonymous instigator, which fails closed): world death
#                 bookkeeping only, no player reward of any kind
# Only Step 9 enemy-owned fields produce enemy / environment-sourced killing
# hits on enemies, so ROUTE_CAUSAL / ASSIST / NONE are reachable only by the
# NEW deaths; nothing that was rewarded before changes route.
# ---------------------------------------------------------------------------
const ROUTE_LEGACY := &"legacy"
const ROUTE_CAUSAL := &"causal"
const ROUTE_ASSIST := &"assist"
const ROUTE_NONE := &"none"


static func pipeline_route(killing_hit: HitProvenance, player_assist: bool = false) -> StringName:
	# See ARENA PIPELINE ROUTE. Pure; fails closed for the new routes.
	if killing_hit == null or not killing_hit.frozen or killing_hit.legacy_bridge:
		return ROUTE_LEGACY
	if killing_hit.source_team == CombatTeam.PLAYER:
		return ROUTE_LEGACY
	match kill_class(killing_hit, player_assist):
		CLASS_CAUSAL_CHAIN:
			return ROUTE_CAUSAL
		CLASS_ASSIST:
			return ROUTE_ASSIST
	return ROUTE_NONE


static func kill_class(killing_hit: HitProvenance, player_assist: bool = false) -> StringName:
	# The class of one death (see KILL CLASSES). Fails closed.
	var player_kill := CLASS_NONE
	if killing_hit != null and killing_hit.is_valid():
		if killing_hit.legacy_bridge:
			if killing_hit.legacy_player_family:
				player_kill = CLASS_LEGACY_PLAYER
		elif killing_hit.has_anonymous_player_identity():
			# UNKNOWN reward identity (PLAYER team, id 0): fails closed. Only the
			# explicit assist input below can still qualify.
			player_kill = CLASS_NONE
		elif killing_hit.is_player_instigated():
			player_kill = CLASS_PLAYER if killing_hit.is_player_source() else CLASS_CAUSAL_CHAIN
	if player_kill == CLASS_NONE and player_assist:
		return CLASS_ASSIST
	return player_kill


static func decide(killing_hit: HitProvenance, reward_target: bool, excluded: bool, boss: bool,
		player_assist: bool = false) -> Dictionary:
	# A NEW dictionary of plain values per call. Keys:
	#   kill_class, xp_and_drops, kill_credit, assist_credit, weapon_procs,
	#   soul_harvest, bleed_spread, powder_mark, ultimate_charge,
	#   coin_drop_eligible, coin_credit (always false), instigator_id
	var klass := kill_class(killing_hit, player_assist)
	var kind := killing_hit.damage_kind if killing_hit != null else DamageSource.NONE
	var direct_class := klass == CLASS_PLAYER or klass == CLASS_LEGACY_PLAYER
	var rewarded := direct_class or klass == CLASS_CAUSAL_CHAIN or klass == CLASS_ASSIST
	# Weapon death procs: ONLY the player's own (or legacy player) damage, and
	# only through the existing DamageSource whitelists (never broadened).
	var soul := direct_class and DamageSource.counts_for_soul_harvest(kind)
	var spread := direct_class and DamageSource.may_spread_bleed(kind)
	var mark := direct_class and DamageSource.may_detonate_mark(kind)
	return {
		"kill_class": klass,
		"xp_and_drops": rewarded,
		"kill_credit": direct_class or klass == CLASS_CAUSAL_CHAIN,
		"assist_credit": klass == CLASS_ASSIST,
		"weapon_procs": soul or spread or mark,
		"soul_harvest": soul,
		"bleed_spread": spread,
		"powder_mark": mark,
		# Current rule: a regular DIRECT weapon kill of a non-excluded victim.
		"ultimate_charge": direct_class and DamageSource.is_direct_weapon(kind) and not excluded,
		"coin_drop_eligible": direct_class and reward_target and not excluded and not boss,
		"coin_credit": false,
		"instigator_id": killing_hit.instigator_id if killing_hit != null and rewarded and klass != CLASS_ASSIST else 0,
	}
