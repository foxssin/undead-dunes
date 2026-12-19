extends CharacterBody3D

# Ordinary chasers use enemy.tscn; specialists use scenes extending this script.
# The SpawnDirector assigns an EnemyDefinition
# (data/enemies/*.tres) before add_child(), letting _ready() configure
# independent stats, geometry, materials and sounds. The former Kind enum
# and its match statement became data, so a new variant needs no edit here.
# A scene placed by hand (or an F6 test) without a definition becomes a Walker.
#
# DAMAGE PRECISION
# Health and damage are floats in the x100 enemy-health unit (scripts/combat/
# health_scale.gd: x100 of the base points). A Heavy Rounds pistol deals
# 125, so a base 600-health Tank needs five hits at rank 1 but four at rank 2
# (150 each) - exactly the legacy 1.25 / 6 / 1.5 hit counts.
# Fractional damage from bleed and pierce falloff accumulates instead of being
# rounded away. Double Blast is weaker by pellet COUNT, not damage per pellet.
# Death uses a small epsilon so whole-damage hits still kill at the boundary;
# it is the legacy 0.001 x HealthScale.UNIT, so the boundary cases are the
# same as before the unit change.
#
# BLEED (Desert Reaper's Bleeding Edge)
# apply_bleed() adds a stack that deals its total damage in equal ticks over
# its duration. Stacks are capped per enemy (the weapon's cap, and at most
# MAX_BLEED_STACKS); a new stack at the cap REPLACES the oldest one, which
# refreshes the bleed without growing it. Ticks call take_hit() with
# from_bleed = true: no hit sound spam, no knockback, and no new bleed or
# other proc, so on-hit effects can never recurse.
# Those stacks are PRIMARY bleed (bleed_stacks; the scythe applied them). A
# bleeding kill may hand its remaining primary budget to nearby enemies
# (CombatController + scripts/combat/bleed_spread.gd); recipients store it as
# INHERITED bleed (inherited_bleed: at most MAX_INHERITED_BLEED entries, each
# an exact per-tick schedule with its own tick timer, so the remaining tick
# count and timing are conserved). Inherited ticks are attributed
# INHERITED_BLEED: they never spread again and never count as a scythe kill.
# Blood Path (scripts/combat/blood_trail.gd) activates on ANY active bleed
# (has_active_bleed) and may append whole ticks to the PRIMARY stacks
# (extend_primary_bleed) and to INHERITED entries (extend_inherited_bleed):
# same tick damage, no restart, remaining time capped at the normal duration
# + 2 s. An inherited entry stays inherited (INHERITED_BLEED, no spread).
#
# DAMAGE ATTRIBUTION (scripts/combat/damage_source.gd)
# take_attributed_hit(damage, kind) is take_hit() plus an explicit source
# kind; the kind of the killing hit is stored in death_cause BEFORE `defeated`
# fires, and a death that may spread snapshots its remaining primary bleed in
# death_bleed_residue. The run consumes both exactly once
# (CombatController.on_kill_accepted, guarded by death_procs_claimed).
#
# DEATH CONTEXT (combat lifecycle; scripts/combat/death_context.gd)
# The lethal hit also freezes ONE DeathContext (get_death_context()): this
# enemy's instance id, its world position AT the lethal hit, the killing kind
# (== death_cause) and the definition id. It is created right after
# death_cause, BEFORE _on_death(), `defeated` and `hazard_requested`, so every
# consumer (Arena drops, Bleeding Edge spread, Powder Mark explosion, the
# death hazard) reads the SAME frozen point even if the corpse is moved or
# freed later. The is_dead guard means at most one context per enemy: a
# reentrant or repeated lethal call returns false before reaching it.
# Removal paths (distance cleanup, cap replacement, thinning, travel and
# secured clean-up) never create one: get_death_context() stays null.
#
# HIT TRANSACTION AND PROVENANCE (docs/ARCHITECTURE.md "Combat targeting and provenance")
# take_provenanced_hit(damage, provenance) is the provenanced receiver adapter for an
# attack that carries a frozen HitProvenance (today: every player bullet /
# pellet, bullet.gd). It refuses, with NO damage and NO metadata change, a
# null / invalid / legacy provenance and a provenance whose TargetPolicy does
# not permit DAMAGE on this ENEMY (so no enemy friendly fire can enter here).
# A permitted offer is the SAME take_attributed_hit transaction with the
# provenance's kind (same damage, feedback, death and procs as before). A body
# already queued for deletion (a removal in progress) REFUSES the offer
# outright: no damage, no feedback, no last-hit update, no death, no
# `defeated`, no procs and no rewards (counted in provenance_queued_refused).
# Removal is not death, so a retirement can never be turned into a genuine
# death through this adapter. (The OLD take_hit / take_attributed_hit keep
# their historical behaviour on such a body unchanged; that compatibility
# boundary belongs to the unmigrated producers, see HitProvenance LEGACY.)
# The kind / provenance of a call are STAGED for exactly the take_hit depth
# they were staged for (_staged_depth vs _hit_depth) and RESTORED afterwards,
# never reset to NONE: a nested call on the same enemy (a callback re-hitting
# it) restores the outer transaction, and a DIRECT take_hit() nested inside
# an attributed one is unattributed (it never inherits the outer kind or
# provenance). Outside nesting this is exactly the old NONE reset.
# ONLY an ACCEPTED hit (alive, damageable, finite damage > 0) replaces the
# last accepted hit (get_last_accepted_hit()). Every accepted hit replaces
# it, a legacy one with the explicit HitProvenance.legacy(kind) bridge
# (identity UNKNOWN), so unattributed damage never inherits an earlier
# player's provenance. The lethal hit's provenance is frozen into the ONE
# DeathContext (DeathContext.get_killing_hit()) before _on_death, `defeated`
# and `hazard_requested`. Legacy producers (melee, passives, Ultimates,
# bleed, secondary skills, hazards, debug) keep take_hit /
# take_attributed_hit unchanged (see HitProvenance LEGACY).
#
# ENEMY INTERACTIONS (docs/ARCHITECTURE.md "Enemy interactions")
# Opted-in enemy ground effects (the Bloated death poison, selected boss
# ground attacks) reach normal units ONLY through take_provenanced_hit with
# their frozen ENEMY provenance and explicit same-team DAMAGE policy. A boss
# REFUSES every non-PLAYER-source provenance (refuses_enemy_effects(); no
# damage, no feedback, no last-hit update), so no boss can be hurt or farmed
# by these sources. ASSIST: bind_interaction_clock() hands in the run's ONE
# active gameplay clock; every ACCEPTED positive hit of an honest player-owned
# source (a migrated player attack with a known id, or the explicit legacy
# player family) stamps its step, and the lethal hit freezes "the last such
# hit is at most 5 active PLAYING seconds old" into the DeathContext
# (player_assist_qualified()). Enemy / chain / unknown hits never refresh it.
# enemy_reward_claimed is the Arena's once-only preclaim of a NEW
# enemy-effect death route (direct / legacy deaths keep record_kill dedupe).
#
# HEAVY IMPACT (scripts/combat/impact_context.gd)
# A pellet that hits this enemy while it SURVIVES and accepts real knockback
# arms it (arm_impact). While it still carries that knockback, the first
# eligible enemy body among its own slide contacts (the same loop that offers
# the harmless neighbour nudge) takes the trigger's impact damage, once per
# source and target, at most 3 per trigger. It disarms on proc, when the
# knockback has decayed, on death and on leaving the tree. After a successful
# impact's damage call (only then) the context gets ONE presentation notice
# with the contact's floor point (ImpactContext.note_collision; Scattergunner pixel effects).
#
# UNTARGETABLE PHASES (one shared policy: can_take_damage())
# While can_take_damage() is false (dead, a burrowed boss, an airborne Carrion
# Vulture, a buried Burrowing Scorpion) this base rejects take_hit(),
# apply_bleed() and apply_knockback(), and _update_bleed() SUSPENDS: earned
# stacks keep their remaining ticks and the shared tick timer stands still,
# so nothing is dropped and no hidden burst accumulates. Ticks resume when the
# enemy is targetable again. For ordinary enemies can_take_damage() is simply
# "not dead", so these guards change nothing for them.
#
# SIGNALS WITH CONTEXT
# player_touched and defeated pass this enemy as their argument. The
# arena reads get_xp_reward() / cure_drop_chance and the death position
# from it, so every kill is rewarded exactly once through ONE signal (there
# is no second "reward" event to keep in sync): its XP becomes one Mutation
# Shard at that position, paid on collection. Distance cleanup still frees
# the enemy without emitting defeated: no shard, no XP, no drop.
#
# RESCUE CARRIER
# The run may turn ONE Tank into the cure-carrying rescue elite by calling
# configure_cure_carrier() before add_child(). Nothing about its movement or
# AI changes: it is a Tank with a finite health multiplier, a green glow and
# a floating cross beacon. It is exempt from distance cleanup while marked,
# so the rescue cannot silently vanish. release_cure_carrier() turns it back
# into an ordinary (but still tougher) Tank when the player is cured some
# other way; see CureController, RESCUE CARRIER, for the full rules.
#
# DIRECTOR MODIFIERS
# The SpawnDirector calls configure_spawn() before add_child() with this
# instance's difficulty: a health multiplier (time curve, stochastic steps,
# elite factor), the elite flag (gold glow) and the XP this kill is worth.
# They are stored HERE, per instance; the shared EnemyDefinition stays
# read-only. The arena asks get_xp_reward() / get_cure_drop_chance() instead
# of reading the definition, so the reward policy has one home (SpawnBudget).
# Pursuit speed is clamped to the variant's _max_pursuit_speed() whatever the
# data says: MAX_PURSUIT_SPEED (6 m/s) for every chaser except the Scarab,
# whose own cap is FlankRole.HARD_MAX_SPEED (7.2 m/s).
#
# BEHAVIOR AND BODY HOOKS
# Variants with different behavior use their own scene whose script EXTENDS
# this one (EnemyDefinition.scene), and override small hooks instead of
# copying the physics step:
#   _behavior_velocity(delta, to_player)  desired horizontal velocity
#   _move_body(before, requested, impulse, delta)  the step's native motion
#                                          query (default: one move_and_slide;
#                                          only the Scarab's MOTION GUARD wraps it)
#   _after_move(delta)                     bookkeeping after move_and_slide
#   _build_body_visual(radius, height, color)  extra/alternative geometry
#   _base_glow()                           persistent emission (telegraphs)
#   _on_death()                            cleanup when killed
#   _is_despawn_exempt()                   skip distance cleanup (bosses)
#   get_hit_radius_bonus()                 wider melee target (wide bodies)
#   is_grounded()                          physically on the sand right now
#   _passes_enemy_bodies()                 committed charge: pass other enemies
#   is_hit_layer_enabled()                 capsule visible to bullet rays
#   accepts_body_shove()                   may a walking push move it now?
#   _terrain_steering_kind()               may THIS step's locomotion steer
#                                          around scenery? (TERRAIN STEERING)
#   _terrain_observes_near_player(kind)    may scenery contacts be judged
#                                          even next to the player? (default
#                                          false; TERRAIN STEERING)
#   _pursuit_field_exempt()                never slowed by the obelisk zone
#                                          (OBELISK ZONE PURSUIT; bosses)
# and may CALL notify_locomotion_intent_changed() (enemy AI core) when their own
# movement intent changes (approach / hold / retreat): it wakes a crowd rest
# and cancels a terrain detour chosen for the old goal. A RETREAT that must be
# steered by its OWN direction (not towards the player) answers
# KIND_AUTHORED from _terrain_steering_kind(); the real player offset used
# for contact, infection and the near-player rules is never replaced.
# Knockback, bleed, body collisions and shoves, the Sand Step phasing,
# distance cleanup, hit flash and the death squash stay here, so they work
# for every variant. The boss (scripts/enemies/dune_abomination.gd) is such a
# variant; it also overrides can_infect()/can_take_damage() while underground.
#
# BODY COLLISIONS (rules and layers: scripts/physics/body_contacts.gd)
# The ONE capsule is both bullet target and solid body. Every physics step
# _update_body_collision() derives its layer/mask bits from the hooks above:
#   present  = alive and is_grounded()   layer ENEMY_PRESENT (16): blocks and
#              is blocked by the player, even during a committed charge
#   solid    = present and not _passes_enemy_bodies()   layer/mask ENEMY_BODY
#              (8): blocks other enemies and is blocked by them
# An airborne Vulture, a buried Scorpion and an emerging/burrowed boss are
# not present: they never block the player or other bodies, while their
# damage phases (can_take_damage/can_infect) are unchanged. Death clears every
# bit at once. Walking pushes arrive through receive_body_shove() as a
# bounded pending velocity consumed by THIS body's own move_and_slide (so it
# only moves when it has room) and are never passed on; only weapon
# knockback is offered, weakly and bounded, to the enemies it bumps into.
# Variants override the hooks, never this physics step.
#
# CROWD MOTION REST (performance; shared by every rest-capable variant)
# In a jammed crowd most distant pursuers press into a neighbour every step
# and move nowhere, yet each move_and_slide costs several native queries.
# Such a body RESTS its motion query only:
#   - eligible: _allows_crowd_rest() (ordinary chasers; specialists and
#     bosses return false and never rest), solid (is_body_active), on the
#     floor, at least CROWD_REST_MIN_PLAYER_DISTANCE from the player, no
#     knockback, no pending shove and no pending overlap release;
#   - a rest begins after CROWD_REST_STALL_STEPS consecutive resolved steps
#     that touched a wall/body (is_on_wall) and made less than
#     CROWD_REST_PROGRESS of the requested progress. A reduced solver
#     already confirms contact on two successive queries. It can rest on
#     the second contact if a live neighbour is still blocking the body.
#     _begin_crowd_rest()
#     records every anchor first (origin, heading to the player, up to
#     CROWD_REST_MAX_BLOCKERS blocking enemies by INSTANCE ID); pressing on
#     the player never rests;
#   - while resting: _behavior_velocity() (AI, phase and attack clocks),
#     bleed ticks, the body bits, _after_move() and the ContactArea run
#     every step; velocity is zero and NO motion is banked (a retry is one
#     ordinary step, never a catch-up teleport). The tick rate is unchanged;
#   - it wakes at the latest after CROWD_REST_MAX_SECONDS (<= 100 ms, the
#     retries are staggered per instance) and immediately (next step) when it
#     stops being eligible, a weapon hit, knockback or an accepted shove
#     arrives (wake_crowd_motion), it was moved, the player's direction
#     turned by about 20 degrees, or a recorded blocker died, left, started
#     phasing or moved away. Then the full native solver (and its
#     depenetration) runs again. Nothing scans the crowd; nothing is pooled.
#   - a stall that TERRAIN STEERING owns (pressing static scenery, see below)
#     never counts towards a rest; crowd (body) stalls and SEALED scenery
#     stalls still rest exactly as before.
#
# TERRAIN STEERING (scripts/enemies/terrain_steering.gd; budget:
# scripts/enemies/terrain_steering_budget.gd, owned by the run's SpawnDirector)
# A locomotion correction around blocking STATIC scenery (cacti, walls). The
# steps are: _behavior_velocity() -> _terrain.steer() (may redirect the
# desired velocity while a detour is active; same speed) -> shove/knockback
# added unchanged -> move_and_slide -> _observe_terrain() (reads this step's
# slide contacts). Which steps may steer is answered per step by the hook
# _terrain_steering_kind() (KIND_NONE / KIND_PURSUIT / KIND_AUTHORED) and is
# always NONE while the body is not present or passes enemy bodies (charges).
# Contacts are only judged on the floor, without knockback, shove or a pending
# overlap release, and never next to the player (within body radius +
# TERRAIN_PLAYER_RADIUS + TERRAIN_NEAR_PLAYER): pursuit there is combat.
# The ONE exception is the hook _terrain_observes_near_player(kind) (enemy
# AI core, default false, so every other enemy keeps the standard rule): a
# variant whose locomotion has its OWN goal away from the player (the
# Bloated's RETREAT, KIND_AUTHORED) may answer true, so a wall behind it can
# be navigated even close to the player. It relaxes only that distance
# exclusion: to_player stays the REAL offset for every rule, pressing the
# player is still never a detour, and the algorithm, budget and bounds are
# shared and unchanged. The state object is created
# lazily on the first real scenery stall and released on death/exit.
#
# OBELISK ZONE PURSUIT (Timed Survival; scripts/timed/obelisk_zone_field.gd)
# The SpawnDirector binds the run's ONE ObeliskZoneField before add_child
# (bind_pursuit_field; null in Endless, hand-placed scenes and plain tests).
# pursuit_speed() = movement_speed (already capped at _max_pursuit_speed()) x
# pursuit_factor(); the factor is recomputed on every call from the CURRENT
# player and body positions (two squared horizontal distances): exactly 0.7
# while the circle is shown, the flow is PLAYING, the player stands inside and
# this body stands outside; otherwise exactly 1.0. movement_speed itself is
# never written, nothing is stored per body, so nothing compounds or lingers.
# Only ORDINARY CHASE branches call pursuit_speed(): the shared straight
# chase (Walker, Runner, Tank, Bloated), the Scarab weave (the shape is
# normalized first, then scaled), Jackal APPROACH, Vulture APPROACH (flight)
# and Scorpion SURFACE walking. Orbits (Jackal/Vulture CIRCLE), telegraphs,
# charges, dives, tunnels, strikes, recoveries, knockback, body shoves and
# every clock keep their own speeds. Bosses are exempt (_pursuit_field_exempt).
# The slowed vector then follows the usual order: terrain steer (keeps its
# length) -> shove/knockback added unchanged -> move_and_slide.
#
# HAZARD REQUESTS
# hazard_requested(definition, position) asks the run for a ground hazard
# (HazardField resolves it outside the physics callback). Every enemy emits
# it once for EnemyDefinition.death_hazard on a REAL death (take_hit), at the
# DeathContext's frozen death point; a future boss attack module can emit the
# same signal at any time. Distance cleanup and cap replacement never emit it.
#
# ENEMY MELEE (docs/ARCHITECTURE.md "Enemy melee")
# ONE shared melee path for every actor whose EnemyDefinition carries a
# MeleeAttack module (shipped: Walker slow grab / bite, Runner fast double
# claw, Tank heavy wide ARM SLAM, Scarab short pincer bite; each only its own
# data numbers, art id and cues). There is no per-profile hit algorithm and no
# second physics loop. Pieces and OWNERSHIP:
#   melee          this actor's PRIVATE sanitized copy of the module (the
#                  shared resource is never written)
#   melee_phase    its AttackPhase clock (READY / WINDUP / ACTIVE / RECOVERY /
#                  COOLDOWN, scripts/enemies/ai/attack_phase.gd STRIKE EXTENSION)
#   melee_combo    its MeleeCombo (fixed aim, target id, hit windows, span and
#                  accepted-hit ledgers, MeleeArc geometry; melee_combo.gd)
#   melee_context  the FROZEN AttackContext of the current combo: TEAM_ENEMY,
#                  source = this instance id, DamageSource.NONE (no player
#                  damage kind, no reward proc), infects / hp_damage /
#                  attack_key = the module's EXPLICIT player hit profile,
#                  interceptable = false (Scrap Guardians only block
#                  projectiles; there is no melee block)
#   melee_service  the run's EnemyMeleeService (CombatController.track_enemy ->
#                  bind_enemy_melee, before add_child): slot budget, pooled
#                  warnings, the hit resolver (scripts/combat/
#                  enemy_melee_service.gd)
# CLOCK: melee_phase.advance() runs at most ONCE per physics frame
# (_melee_frame stamp: reentry, a second call or a crowd-rested step can never
# advance it twice) and only while the service is LIVE (PLAYING): pause,
# modals and travel freeze it (no catch-up); it runs in this ONE
# _physics_process right after _behavior_velocity() (whose own bookkeeping,
# e.g. the Scarab weave clock, keeps running while LIVE), also while the
# crowd rest parks the motion query.
# NOT LIVE (bound actor, service FROZEN, CLOSED or FREED): the state is read
# FIRST in every step, before the behaviour hook and for every phase (far
# READY, COOLDOWN, committed). Then NO voluntary action at all: the behaviour
# hook is not asked (its clocks stand still), the intent is zero, the terrain
# kind is NONE, no melee clock (phase, retry, spawn stagger, cooldown)
# advances and nothing starts. FROZEN holds a committed attack; CLOSED /
# FREED cancels it. Knockback, shoves and pulls are still applied by the same
# loop (no early return from _physics_process).
# MOTION: while committed (WINDUP / ACTIVE / RECOVERY) the voluntary velocity
# is ZERO and _terrain_kind_now() answers KIND_NONE (a detour is cancelled);
# knockback, body shoves and Ultimate pulls are still added by the same loop,
# so a struck or pulled attacker really moves and its swing ORIGIN follows
# its real body (the aim stays fixed). After move_and_slide the warning is
# placed again at the real POST-MOVE body (_follow_melee_warning: placement
# only, no clock, cue or slot), so the ground sector always shows the
# geometry the resolver judges next. Start and end of an attack call
# notify_locomotion_intent_changed(), so no old crowd rest or detour direction
# survives; before and after an attack the ordinary chase (and the Scarab
# weave, same shape and speed) is unchanged. No lunge, teleport or speed-up.
# START (READY, retry over, service LIVE): present on the floor, the player
# within the module's start distance (MeleeAttack.start_distance: real reach +
# the player's real capsule radius - margin, never closer than touching) and
# max_vertical_gap, a free run slot (cheap check first), ONE world ray
# (service cap per step), then the slot is taken, the WINDUP starts and the
# aim is FIXED to the player's current flat direction (zero distance: the
# last heading, else a deterministic per-instance direction). A refused start
# waits retry_seconds + MELEE_RETRY_STAGGER x (seed % 4); a fresh actor also
# waits a deterministic spawn stagger. A warning that cannot be shown cancels
# the attack (an unseen attack never strikes).
# STRIKE: the windup's one-time fire event becomes ACTIVE (begin_active); the
# slot is released when ACTIVE ends (RECOVERY), recovery and cooldown are
# this actor's own. Hits are NOT judged here: the Arena's PLAYING step asks
# the service AFTER the cure pickups (cures first), the service asks
# melee_strike_candidate() (one span claim, real positions) and hands the
# frozen context to CombatController's ONE judge. The judge opens the offer
# with begin_melee_judgement() (the live gate is_melee_strike_live(): context,
# window, slot, ledger, live service, not queued for deletion; then the offer
# is IN FLIGHT and every reentrant offer is refused) and closes it with
# end_melee_judgement(): an accepted hit marks the combo's ledger right after
# register_hit, BEFORE any cure / HUD / audio / signal callback. At most ONE
# accepted hit per combo, also against a callback calling the public judge.
# CONTACT RULE (enemy melee and player health): no enemy body ever harms or
# infects by plain contact (current_player_attack() is null for the base body,
# infects_on_contact() is false; the body stays solid, collision masks
# unchanged): the contact poll and judge_contact() on it are harmless outside
# a real attack. The strike carries its module's explicit hp_damage / infects
# / attack_key, frozen at the windup start. A NEVER-bound actor (editor scene,
# bare sandbox, plain test) keeps the old chase but NO contact infection any
# more (there is no legacy contact fallback); the data
# module alone starts nothing. A bound service that is later CLOSED or
# FREED is no fallback: a running attack is cancelled, nothing new starts,
# contact stays harmless and there is no voluntary motion (see NOT LIVE).
# END PATHS (all synchronous and idempotent): death (take_hit, before
# _on_death), leaving the tree (_exit_tree: abort, no cooldown), the service's
# travel clear / close (cancel_melee_attack), a closed service seen in the
# step, a lost slot or a failed warning. Each ends the combo (no later span
# can be claimed), releases the slot (hides every warning part) and resets
# the owned pose at once. A body QUEUED FOR DELETION is no attacker any more:
# it starts nothing, its warning fails revalidation, the service prunes its
# slot and the live gate refuses its strike before the deferred removal.
# Every other enemy (no module) never enters this path.
#
# WALKER FLESH THROW (docs/ARCHITECTURE.md "Walker flesh throw")
# ONLY an actor whose EnemyDefinition carries a FleshThrowAttack module (the
# shipped Walker) may, IN ADDITION to its enemy melee, lob a telegraphed meat
# chunk when OTHER UNITS keep it from advancing for a sustained time. It is no
# ranged enemy and no distance AI: the chase, the melee and the crowd rest are
# unchanged; Runner / Tank / Scarab / Bloated / bosses have no module and never
# enter this path. Pieces and OWNERSHIP (all private to this actor):
#   flesh           the sanitized PRIVATE copy of the module
#   flesh_phase     an AttackPhase (READY / WINDUP / COOLDOWN only): the ONE
#                   local throw clock; no second FSM, no mirrored timers
#   flesh_blockade  a UnitBlockade (scripts/enemies/ai/unit_blockade.gd): the
#                   pure evidence model (values / ids only)
#   flesh_ai        an EnemyAIContext: active age and CONTINUOUS on-screen time
#   _flesh_context  the FROZEN AttackContext of the running warning (TEAM_ENEMY,
#                   source = this id, DamageSource.NONE, the module's EXPLICIT
#                   infects / interceptable flags), handed to the launch
#   flesh_service   the run's flesh HostileProjectiles instance (budgets, pooled
#                   warning sets, start rays, the shared ballistics / resolve /
#                   judge path; CombatController.track_enemy binds it)
# SAMPLING (the adapter; after THIS body's one move_and_slide, LIVE only):
#   the INTENT is the step's voluntary velocity after the melee / flesh gates
#   and BEFORE terrain steering, impulses or gravity; the PROGRESS is the real
#   post-move displacement along it. The slide contacts of THIS resolved step
#   (at most BODY.MAX_SLIDE_SCAN, already computed by the solver: no new cast,
#   no group scan) are read ONLY when the step stalled against something
#   (is_on_wall, serious intent, low progress). A contact is
#     floor / ceiling (|normal.y| >= 0.5)        ignored
#     the player                                 PLAYER (resets: never a blocker)
#     an enemy body (has is_body_active)         a UNIT blocker only while it is
#                                                alive, solid, in the tree, not
#                                                queued and its horizontal normal
#                                                presses against the intent;
#                                                otherwise neutral
#     anything else pressing against the intent  WORLD (resets: a unit jam
#                                                beside a wall never counts)
#   A terrain-owned stall (_observe_terrain) or an active detour is WORLD too.
#   Impulse steps (knockback, shove, pull), steps off the floor, a pending
#   overlap release, any committed attack phase (melee WINDUP / ACTIVE /
#   RECOVERY, the flesh WINDUP) and every non-LIVE step reset the evidence:
#   none of them can ever add progress towards a throw.
# REST GAPS: a crowd-rested step reads NO slide contact (they are stale). It
#   may only BRIDGE fresh evidence: the stored blocker ids are revalidated
#   (alive, solid, in the tree, not queued, moved <= CROWD_REST_BLOCKER_DRIFT),
#   the body has not moved (<= CROWD_REST_WAKE_DRIFT) and the player's
#   direction has not turned; the gap since the last REAL qualifying sample
#   must stay <= the module's rest_gap_seconds (0.12 s > the 0.1 s rest
#   bound). A rested jam therefore still reaches the threshold in bounded
#   ACTIVE time; the crowd rest is NOT disabled for Walkers.
# COST: the clock / age / screen check per LIVE step (the screen projection
#   only within max_range + FLESH_SCREEN_MARGIN), the contact read only for a
#   stalled body within max_range + FLESH_SAMPLE_MARGIN, at most two cheap id
#   lookups per rested step; no node, material, texture or large dictionary
#   per step (the ball and warning art are the pool's fixed nodes).
# CLOCK AND ARBITRATION: flesh_phase.advance() runs at most ONCE per physics
#   frame (_flesh_frame stamp) and only while the flesh service is LIVE; its
#   one-time fire event can not be republished by a zero delta, a second call
#   or a callback. Melee has priority: a committed melee attack blocks every
#   flesh start, and a running flesh WINDUP blocks every new melee start, so
#   the two are never committed together. During the windup the voluntary
#   velocity is ZERO and steering is KIND_NONE; knockback, shoves and pulls
#   still move the body in the same loop.
# START (post-move, READY, retry over): jammed evidence (UnitBlockade.
#   is_jammed), the player 2.2 .. 6.5 m flat and <= 1 m vertical, active age
#   >= 2 s, continuously on screen >= 0.75 s, present on the floor, not queued,
#   no melee committed, a free warning (cheap pool query first), ONE world ray
#   (the pool caps them at 4 per step), then the warning slot (which reserves a
#   flight) and the clock. The target is the player's GROUND point at that
#   moment: FIXED, never updated. A refused start waits retry_seconds +
#   FLESH_RETRY_STAGGER x (seed % 4) (no RNG draw).
# FIRE: the windup's one fire event. The throw origin is the REAL current body
#   (after any knockback) at shot_height, aimed at the FIXED target. The phase
#   is FINISHED (cooldown) and the running state cleared BEFORE the pool is
#   called, so no callback inside the launch can cancel, cue or launch twice.
#   The pool binds the launch to the warning's flight and to its epoch: a
#   travel clear / close run by a listener of the warning hide or of the ball's
#   reveal makes the launch refuse (nothing flies, counted as a cancel). The
#   tail after the pool call never releases a set or resets the pose of a
#   NEWER warning a callback armed meanwhile.
#   ONE fire cue only for a real launch. A ball already flying keeps flying
#   after this body dies (its context keeps only the frozen source id); a
#   warning that has not fired never does.
# NOT LIVE: bound with the service FROZEN (pause, modal, travel) holds a
#   windup and stops every flesh clock; CLOSED / FREED cancels it. Either one
#   stops all voluntary motion (as the melee rule). A NEVER-bound actor (bare
#   sandbox, editor) samples nothing, starts nothing and keeps the exact old
#   chase and contact fallback.
# END PATHS (synchronous, idempotent): death (take_hit, before hooks and
#   signals), leaving the tree (abort, no cooldown), the pool's travel clear /
#   close (cancel_flesh_warning), a closed service seen in the step, a queued
#   body, a failed show / follow. A stale caller (an older flight) never
#   cancels a newer warning (_cancel_flesh_flight).
#
# WEAPON DEATH PRESENTATION (docs/ARCHITECTURE.md "Weapon-dependent
# death presentation")
# A presentation-only consumer of the frozen death facts; no rule above
# changes. VISUAL ATTRIBUTION: take_provenanced_hit(damage, provenance,
# visual) and take_attributed_visual_hit(damage, kind, visual) stage an
# optional frozen DeathVisualHint for exactly the take_hit depth they stage
# the kind / provenance for (saved and restored the same way). Every ACCEPTED
# hit replaces _last_accepted_visual (with the staged hint only when it
# matches the accepted kind, otherwise null), so an earlier pistol hit never
# decorates a later bleed / Ultimate / enemy / unknown kill; a refused,
# immune, queued or non-positive hit changes nothing. The lethal hit freezes
# it into the ONE DeathContext (get_visual_hint) with the killing provenance.
# ADMISSION: after is_dead, the collision bits and the frozen context, but
# BEFORE every reentrant cleanup (_cancel_melee and its warning
# visibility_changed, _end_flesh, the _on_death hook), the death sound,
# `defeated` and the death hazard request, the pure WeaponDeathProfiles
# selector reads that frozen context plus weapon_death_body() (the ORIGINAL
# lethal scope fact: the ordinary base Walker only, read before any callback
# can flip is_elite / carrier). A cleanup callback that clears the renderer
# (a run-epoch change) removes the already-admitted effect; it can never be
# admitted afterwards. A selected profile hands a VALUE-only request to the run's renderer
# (bind_weapon_death, CombatController.track_enemy, before add_child). Only an
# ADMITTED death hides this body's capsule and shadow in the lethal feedback
# instead of the white squash, with the SAME LETHAL_FEEDBACK_SECONDS removal;
# a fallback (unknown, indirect, enemy, environment, out-of-scope, refused or
# never-bound) keeps the existing flash + squash exactly. Removal paths never
# reach this code (no context, no admission). Nothing here moves a body,
# changes collision, damage, procs, rewards, loot RNG or the free timing.
#
# EMISSION LAYERS (one material, one owner)
# hit_material shows, in priority order: the short hit/bleed flash (tween),
# then the persistent glow from _base_glow() (attack telegraph, including the
# Walker's flesh windup > rescue carrier > elite), else nothing. refresh_base_emission() re-applies the
# glow after a state change but never interrupts a running flash; the flash
# tween re-applies it when it ends. Nothing else writes emission, so the
# carrier marker, elite glow, Jackal telegraph and hit flash never fight.
const DEFAULT_DEFINITION := preload("res://data/enemies/walker.tres")
const BODY := preload("res://scripts/physics/body_contacts.gd")
# Bounded cache of IMMUTABLE render meshes shared by equal enemy parts (see
# scripts/presentation/shared_geometry.gd). Variants inherit this constant.
# Never resize a mesh obtained from it; materials stay private per enemy.
const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const DeathContext := preload("res://scripts/combat/death_context.gd")
const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")
const CombatTeam := preload("res://scripts/combat/combat_team.gd")
const ImpactContext := preload("res://scripts/combat/impact_context.gd")
const DeathVisualHint := preload("res://scripts/combat/death_visual_hint.gd")
const WeaponDeathProfiles := preload("res://scripts/presentation/weapon_death_profiles.gd")
const TerrainSteering := preload("res://scripts/enemies/terrain_steering.gd")
const TerrainSteeringBudget := preload("res://scripts/enemies/terrain_steering_budget.gd")
# TERRAIN STEERING: no scenery stall is judged this close to the player
# (metres beyond the touching distance of both bodies): that is combat.
const TERRAIN_NEAR_PLAYER := 0.35
# Player capsule radius used for that distance (player.tscn).
const TERRAIN_PLAYER_RADIUS := 0.45
# = HealthScale.DEATH_EPSILON (legacy 0.001 x UNIT 100; see DAMAGE PRECISION).
const DEATH_EPSILON := 0.1
const MAX_BLEED_STACKS := 5
const BLEED_TICK_INTERVAL := 0.5
# Inherited (spread) bleed entries one enemy may hold at once. A full enemy is
# simply not an eligible recipient, so no budget is ever overwritten.
const MAX_INHERITED_BLEED := 3
# Longest inherited schedule accepted (ticks): bounded memory per entry.
const MAX_INHERITED_TICKS := 12
# The lethal feedback's duration before the body is freed (the white squash;
# the same removal timing when a weapon death presentation took over).
const LETHAL_FEEDBACK_SECONDS := 0.08
const BLEED_FLASH := Color(0.9, 0.05, 0.05)
const CARRIER_GLOW := Color(0.3, 1.0, 0.35)
const CARRIER_GLOW_ENERGY := 0.9
const MAX_CARRIER_HEALTH_MULTIPLIER := 10.0
const ELITE_GLOW := Color(1.0, 0.76, 0.22)
const ELITE_GLOW_ENERGY := 0.6
# Reaction-critical bound: no data file can make a chaser faster than this
# (the player runs at 8 m/s). Charges have their own bound in ChargeAttack.
# Variants read their cap through _max_pursuit_speed() (only the Scarab
# overrides it).
const MAX_PURSUIT_SPEED := 6.0
# Numeric overflow guard only (see SpawnBudget.MAX_HEALTH_MULTIPLIER).
const MAX_DIFFICULTY_HEALTH_MULTIPLIER := 1000000.0
signal player_touched(enemy: Node3D)
signal defeated(enemy: Node3D)
signal hazard_requested(definition: HazardDefinition, position: Vector3)
# A NON-CIRCULAR ground hazard (HazardShape: sector / lane / arc) through the
# same HazardField and contact poll (Gravebound Pursuer). Routed by the
# CombatController exactly like hazard_requested; no enemy emits it by default.
@warning_ignore("unused_signal")
signal shaped_hazard_requested(definition: HazardDefinition, hazard_shape: HazardShape)

@export var definition: EnemyDefinition
@export var despawn_distance: float = 70.0

# Stats belong to this instance and are filled from its variant at startup.
# The player reference is assigned by the arena before adding the enemy.
var movement_speed: float = 2.0
# x100 enemy-health unit (HealthScale): a base Walker's 100 before _configure_variant().
var max_health: float = 100.0
var health: float = 100.0
var player: Node3D
var is_dead := false

# Saber hits can temporarily push a surviving enemy away. Keeping this
# separate from pursuit lets it decay smoothly without changing base speed.
var knockback_velocity := Vector3.ZERO
# ULTIMATE PULL (Gravity Core; scripts/ultimates/effects/gravity_core_effect.gd):
# a PENDING horizontal velocity consumed by THIS body's own next
# move_and_slide, exactly like a body shove: one motion per physics step,
# walls and bodies resolved by the normal integration (no tunnelling, no
# second competing move). Replaced (never accumulated) by each offer, capped
# at MAX_ULTIMATE_PULL_SPEED, refused for bosses (no boss displacement), for
# the dead and whenever accepts_body_shove() refuses (committed attack
# phases, airborne/buried bodies). Elites receive a reduced offer from the
# effect itself.
const MAX_ULTIMATE_PULL_SPEED := 3.0
var ultimate_pull_velocity := Vector3.ZERO
# CHARGE SHOVE (charge tracking) (see receive_charge_shove): the running shove of a
# charge that ran over this body, its remaining seconds and diagnostics.
const CHARGE_SHOVE_MAX_DISTANCE := 3.0
const CHARGE_SHOVE_MIN_SECONDS := 0.05
const CHARGE_SHOVE_MAX_SECONDS := 1.0
var _charge_shove_velocity := Vector3.ZERO
var _charge_shove_left: float = 0.0
var charge_shoves_received: int = 0
var charge_shove_accepted: float = 0.0
var ultimate_pulls_received: int = 0
# Dragon Breath burn damage received (ULTIMATE_BURN ticks; never bleed).
var burn_damage_taken: float = 0.0
const BURN_FLASH := Color(1.0, 0.45, 0.08)
# Pending BODY shove (see BODY COLLISIONS): set by receive_body_shove(),
# consumed and cleared by the next physics step. Never weapon knockback.
var body_shove_velocity := Vector3.ZERO
# Diagnostics for validation (never read by gameplay).
var body_shoves_received: int = 0
var knockback_transfers: int = 0
# Temporary exceptions with a player this body became solid inside of.
var _body_release: BODY.OverlapRelease = BODY.OverlapRelease.new()
var _body_present_last := false

# CROWD MOTION REST (see the header section of the same name).
# Longest time between two motion queries of a resting body (<= 100 ms).
const CROWD_REST_MAX_SECONDS := 0.1
# Nearby combat never rests (metres, planar).
const CROWD_REST_MIN_PLAYER_DISTANCE := 3.0
# Consecutive blocked, no-progress steps before a rest begins.
const CROWD_REST_STALL_STEPS := 2
# "No progress": planar displacement below this share of the request.
const CROWD_REST_PROGRESS := 0.2
const CROWD_PRESS_PROGRESS := 0.5
# Wake when the direction to the player turned by more than ~20 degrees.
const CROWD_REST_WAKE_HEADING_DOT := 0.94
# Wake when something moved THIS body (teleport, relocation), metres.
const CROWD_REST_WAKE_DRIFT := 0.1
# Wake when a recorded blocker moved this far (metres), died or left.
const CROWD_REST_BLOCKER_DRIFT := 0.15
const CROWD_REST_MAX_BLOCKERS := 2
# Slide iterations for rest-capable (ordinary) bodies. Jammed bodies spend
# every iteration; specialists and bosses keep the engine default.
const CROWD_MAX_SLIDES := 4
# Remaining skipped steps of the ACTIVE rest; 0 = awake (every wake check is
# gated on this, so no anchor is ever read before a rest initialised it).
var _crowd_retry := 0
var _crowd_stalled := 0
var _crowd_rest_ticks := 5
var _blocked_slides := CROWD_MAX_SLIDES
var _crowd_rest_origin := Vector3.ZERO
var _crowd_rest_heading := Vector3.ZERO
var _crowd_blocker_ids: Array[int] = []
var _crowd_blocker_spots: Array[Vector3] = []
# Diagnostics (benchmarks/validation; never read by gameplay).
var crowd_motion_queries := 0
var crowd_rest_steps := 0
var crowd_rests_started := 0
var crowd_wakes := 0

# TERRAIN STEERING (see the header section of the same name). The budget is
# the run's (SpawnDirector.bind_terrain_budget); null = a private bound.
var terrain_budget: TerrainSteeringBudget = null
var _terrain: TerrainSteering = null

# OBELISK ZONE PURSUIT (see the header section of the same name).
var pursuit_field: ObeliskZoneField = null

# ENEMY MELEE (see the header section of the same name). Names are prefixed
# so no variant constant / member can collide with them.
const MeleeAttackData := preload("res://scripts/definitions/melee_attack.gd")
const MeleePhaseModel := preload("res://scripts/enemies/ai/attack_phase.gd")
const MeleeComboModel := preload("res://scripts/enemies/ai/melee_combo.gd")
const MeleeAttackContext := preload("res://scripts/combat/attack_context.gd")
const MELEE_SERVICE_NONE := 0
const MELEE_SERVICE_LIVE := 1
const MELEE_SERVICE_FROZEN := 2
const MELEE_SERVICE_CLOSED := 3
# Per-instance retry stagger (seconds x seed % 4) and spawn stagger (same).
const MELEE_RETRY_STAGGER := 0.05
const MELEE_SPAWN_STAGGER := 0.05
# Body pose (presentation only, radians of pitch): lean back in the windup,
# forward on the strike, back to upright through the recovery.
const MELEE_WINDUP_LEAN := 0.28
const MELEE_STRIKE_LEAN := -0.38
var melee: Resource = null
var melee_phase: MeleePhaseModel = null
var melee_combo: MeleeComboModel = null
var melee_service: Node = null
var melee_context: MeleeAttackContext = null
# True once a real service was bound (a later freed service is CLOSED, never
# the never-bound legacy fallback).
var _melee_bound := false
var _melee_frame: int = -1
var _melee_start_distance: float = 0.0
var _melee_heading := Vector3.ZERO
var _melee_posed := false
var _melee_pose_base := Vector3.ZERO
# True for this step when the actor is BOUND and its service is FROZEN or
# CLOSED (set at the top of _physics_process; read by _terrain_kind_now).
var _melee_nonlive := false
# The frozen context currently INSIDE the judge (see begin_melee_judgement):
# while set, the live gate refuses every other offer (reentrant callbacks).
var _melee_offer: RefCounted = null
# Diagnostics (tests, inspector; gameplay never reads them).
var melee_starts: int = 0
var melee_refusals: int = 0
var melee_los_blocked: int = 0
var melee_cancels: int = 0
var melee_strikes: int = 0
var melee_hits_accepted: int = 0
var melee_windup_cues: int = 0
var melee_strike_cues: int = 0
var melee_frozen_steps: int = 0
var melee_advances: int = 0
# Charge-tracking STRIKE LUNGE + TRACKING (opted-in modules only, the Scarab; see
# _begin_lunge). melee_tracking exists only for a module with a lunge.
const ChargeTrackingModel := preload("res://scripts/enemies/ai/charge_tracking.gd")
var melee_tracking: ChargeTrackingModel = null
# Frozen per combo at the windup start: the tracking profile and the lunge.
var _lunge_profile: RefCounted = null
var _lunge_distance: float = 0.0
var _lunge_seconds: float = 0.0
var _lunge_travelled: float = 0.0
var _lunge_velocity := Vector3.ZERO
# The body position BEFORE this step's lunge move (INF: no lunge move this
# step); the strike judge also tests the span's start (see melee_strike_candidate).
var _lunge_from := Vector3.INF
var lunge_steps: int = 0
var lunges_started: int = 0

# WALKER FLESH THROW (see the header section of the same name). Every name is
# prefixed (flesh / Flesh) so no variant constant or member can collide.
const FleshAttackData := preload("res://scripts/definitions/flesh_throw_attack.gd")
const FleshBlockadeModel := preload("res://scripts/enemies/ai/unit_blockade.gd")
const FleshAIContextModel := preload("res://scripts/enemies/ai/enemy_ai_context.gd")
const FleshArtScript := preload("res://scripts/presentation/walker_flesh_art.gd")
# Per-instance retry stagger (seconds x seed % 4; deterministic, no RNG draw).
const FLESH_RETRY_STAGGER := 0.05
# Contacts are only read for a stalled body this close (max_range + margin).
const FLESH_SAMPLE_MARGIN := 1.0
# The on-screen projection is only computed this close (max_range + margin);
# farther bodies count as off screen (their continuous time restarts).
const FLESH_SCREEN_MARGIN := 2.0
# The held chunk sits this far above the release height (presentation).
const FLESH_CHARGE_LIFT := 0.15
# Spawn clearance of the ball in front of the body (metres).
const FLESH_SPAWN_CLEARANCE := 0.05
# Pose and glow of the windup (presentation only): lean back to throw.
const FLESH_WINDUP_LEAN := 0.34
const FLESH_GLOW_ENERGY := 0.7
var flesh: Resource = null
var flesh_phase: MeleePhaseModel = null
var flesh_blockade: FleshBlockadeModel = null
var flesh_ai: FleshAIContextModel = null
var flesh_service: Node = null
# Test hook: -1 uses the real camera, 0 forces "off screen", 1 "on screen".
var flesh_screen_override: int = -1
var _flesh_bound := false
var _flesh_frame: int = -1
var _flesh_nonlive := false
var _flesh_context: MeleeAttackContext = null
# The player's GROUND point captured at the warning start (FIXED) and the
# flat aim of that moment (the fallback when the target lies under the body).
var _flesh_target := Vector3.INF
var _flesh_aim := Vector3.ZERO
# Diagnostics (tests, inspector; gameplay never reads them).
var flesh_starts: int = 0
var flesh_launches: int = 0
var flesh_cancels: int = 0
var flesh_refusals: int = 0
var flesh_los_blocked: int = 0
var flesh_warning_cues: int = 0
var flesh_fire_cues: int = 0
var flesh_frozen_steps: int = 0
var flesh_advances: int = 0
var flesh_samples: int = 0
var flesh_contact_reads: int = 0
var flesh_rest_steps: int = 0

# The contact Area3D, resolved once. The contact judge polls
# is_touching_player() on every live enemy every physics step while the player
# can be hit (240 x 60 Hz); this avoids a NodePath lookup per poll. Same node,
# same overlaps_body() answer.
@onready var _contact_area: Area3D = $ContactArea


# Active PRIMARY bleed stacks: each entry is {"per_tick": float,
# "ticks_left": int} plus an optional "spread": int (the recipients its
# payload allows on death). All stacks share one tick timer, so the cost per
# enemy is one countdown.
var bleed_stacks: Array[Dictionary] = []
var bleed_tick_timer: float = 0.0
# Total bleed damage this enemy has received (diagnostics for validation).
var bleed_damage_taken: float = 0.0
# INHERITED bleed (see BLEED): {"schedule": PackedFloat64Array (damage per
# remaining tick, next first), "index": int, "timer": float}.
var inherited_bleed: Array[Dictionary] = []
var inherited_bleed_taken: float = 0.0

# DAMAGE ATTRIBUTION (see header). _incoming_cause is only set for the
# duration of one take_attributed_hit() call.
var _incoming_cause: int = DamageSource.NONE
# HIT TRANSACTION AND PROVENANCE (see header): the staged provenance of the
# current call, the take_hit depth it was staged for, the current take_hit
# depth, and the last ACCEPTED hit (frozen value; never a node).
var _incoming_provenance: HitProvenance = null
var _staged_depth: int = 0
var _hit_depth: int = 0
var _last_accepted_hit: HitProvenance = null
# WEAPON DEATH PRESENTATION: the staged / last accepted visual hint,
# the run renderer's admission sink and two diagnostics of the lethal hit.
var _incoming_visual: DeathVisualHint = null
var _last_accepted_visual: DeathVisualHint = null
var _weapon_death_sink: Callable = Callable()
var weapon_death_profile: int = WeaponDeathProfiles.NONE
var weapon_death_presented := false
# Diagnostics (tests; gameplay never reads them).
var provenance_hits_accepted: int = 0
var provenance_offers_refused: int = 0
var provenance_queued_refused: int = 0
var death_cause: int = DamageSource.NONE
# {"schedule": PackedFloat64Array, "timer": float, "spread": int,
# "radius": float} or empty; consumed once by take_bleed_residue().
var death_bleed_residue: Dictionary = {}
# Set by the run when it consumed this death's procs (duplicate guard).
var death_procs_claimed := false
# DEATH CONTEXT (see header): null until the lethal hit, then frozen.
var _death_context: DeathContext = null
# ENEMY INTERACTIONS (see header): the run's ONE active gameplay
# clock (EnemyInteractions, bound by CombatController.track_enemy before the
# enemy enters the tree; null for never-bound sandbox actors, which therefore
# never qualify an assist), the clock step of the last ACCEPTED positive
# PLAYER-OWNED hit (-1 = none), the Arena's once-only reward preclaim of a
# NEW enemy-effect death route, and diagnostics.
var _interaction_clock: RefCounted = null
var _player_hit_step: int = -1
var enemy_reward_claimed := false
var enemy_effects_refused: int = 0

# HEAVY IMPACT (see header): the armed trigger context, or null.
var _impact_context: ImpactContext = null
# Diagnostics (validation; never read by gameplay).
var impact_procs_dealt: int = 0
var impact_arms: int = 0

# Rescue carrier state (see RESCUE CARRIER above). health_multiplier is set
# by configure_cure_carrier() before _ready() and applied once there.
var is_cure_carrier := false
var health_multiplier: float = 1.0
var carrier_beacon: Node3D
var beacon_tween: Tween

# Director modifiers (see DIRECTOR MODIFIERS). Set by configure_spawn()
# before _ready(); the defaults describe an unscaled, ordinary enemy.
var difficulty_health_multiplier: float = 1.0
var is_elite := false
# XP this kill is worth; -1 = the definition's xp_reward.
var xp_reward_override: int = -1
# A REQUIRED event actor (set by its producer before add_child, never by the
# director): exempt from distance cleanup, cap replacement and crowd thinning,
# exactly like the marked rescue carrier. Its kill stays an ordinary kill.
var is_event_protected := false
# DEATH MARCH (scripts/timed/death_march_controller.gd): a formation member,
# set by its producer before add_child, walks march_velocity in a straight
# line instead of its behaviour's chase. Its melee strike stays live (walking
# into the ranks is the danger), its Walker flesh throw never starts (the
# escape lane stays fair) and it never takes a crowd rest (ranks keep pace).
# Knockback, shoves, pulls, damage and death are unchanged.
var march_active := false
var march_velocity := Vector3.ZERO
# Seed for behavior randomness (Jackal circling time/direction), so seeded
# validation runs are reproducible. 0 = randomize.
const PURSUIT_PROFILE := preload("res://data/run/pursuit_profile.tres")
var _runner_heading: RefCounted
var _runner_lane := 0
var behavior_seed: int = 0

# A private material prevents one enemy's flash recoloring the whole crowd.
# Replace the feedback tween on each hit so old callbacks cannot interfere.
@onready var mesh: MeshInstance3D = $MeshInstance3D
var hit_material: StandardMaterial3D
var hit_tween: Tween
# The node squashed by the death animation. The capsule mesh by default; a
# variant that builds its own body (the Jackal) points this at that body.
var visual_root: Node3D
var ground_shadow: MeshInstance3D

# ACTOR PRESENTATION (docs/ARCHITECTURE.md "Actor presentation"). The
# definition's ActorAppearance (shared, read-only) and, when it replaces the
# built-in body, the binding of the custom visual (null = built-in body, the
# unchanged code above and in the variants). With a binding, visual_root is
# the binding's ActorVisual node: the variant hooks (_bind_custom_visual)
# point their own root (CanineBody, ScorpionBody, ...) at it, so lean, lift,
# sink, facing and the death squash drive the custom art, while built-in
# sub-parts (tails, wings, arms) simply do not exist. Physical size, hit
# tests, attack origins and geometry never read the visual.
const ActorVisualBindingScript := preload("res://scripts/presentation/actors/actor_visual_binding.gd")
var appearance: ActorAppearance = null
var visual_binding: ActorVisualBindingScript = null
var appearance_problems := PackedStringArray()
var _shadow_enabled := true
# The death art resolved ONCE when the appearance is bound (spawn time) and
# the registered sheet key (WeaponDeathProfiles DEATH ART). The lethal hit only
# READS these frozen values (no callback, no lookup, no instancing).
var _death_art_mode: int = WeaponDeathProfiles.ART_BUILT_IN
var _death_art_key: int = 0
# Diagnostics of the lethal hit (tests).
var weapon_death_art: int = WeaponDeathProfiles.ART_BUILT_IN
var weapon_death_hides_body := false

# Startup's ZombieRoster registers the two shared profiles. Only a regular
# base-script Walker / Runner of the exact shipped definition with its
# original appearance binds the shared profile (the
# shared variant scene + the shared authored death sheet, face_movement and
# procedural_pose off). zombie_variant_index (read-only for callers) is the
# chosen variant, -1 when the shared profile does not apply:
#   0..17 Walker, 18..35 Runner = base + ZombieVariant.mix(seed) % 18, seed =
#   behavior_seed from configure_spawn (instance id when 0). No RNG draw.
# Presentation only: stats, damage, timing, hit windows, collision, drops and
# rewards never read it. The variant model gets configure_variant(index) once
# at binding and the motion, facing and attack pose every live physics step.
const ZombieVariant := preload("res://scripts/presentation/actors/zombie_variant.gd")
const HeavyEnemyMotion := preload("res://scripts/presentation/actors/heavy_enemy_motion.gd")
var _heavy_motion: HeavyEnemyMotion
var zombie_rig_trial := false
var zombie_variant_index: int = ZombieVariant.NONE
var _zombie_motion_model: Node3D = null
var _variant_pose := Callable()
var _timed_variant_pose := false
var _attack_facing := Vector3.ZERO


func configure_spawn(health_multiplier_value: float, elite: bool, xp_reward: int, seed_value: int = 0) -> void:
	# Called by SpawnDirector BEFORE add_child(); _ready() applies it once.
	# Non-finite or too small multipliers fall back to 1.0 (never healing,
	# never zero health); huge ones hit the numeric overflow guard.
	if is_finite(health_multiplier_value):
		difficulty_health_multiplier = clampf(health_multiplier_value, 1.0, MAX_DIFFICULTY_HEALTH_MULTIPLIER)
	else:
		difficulty_health_multiplier = 1.0
	is_elite = elite
	xp_reward_override = xp_reward
	behavior_seed = seed_value
	_runner_heading = null
	_runner_lane = 0


func get_xp_reward() -> int:
	# The XP this kill awards (SpawnBudget policy; the definition by default).
	if xp_reward_override >= 0:
		return xp_reward_override
	return definition.xp_reward if definition != null else 1


func get_cure_drop_chance() -> float:
	# Deliberately NOT scaled by difficulty or elite status (no loot farming);
	# see DirectorRules "XP / KILL / DROP POLICY".
	return definition.cure_drop_chance if definition != null else 0.0


func can_infect() -> bool:
	# Whether a contact with this enemy may count as a hit right now. The
	# run's contact judge asks every infection source the same question
	# (enemies and HazardField hazards alike). Enemy melee keeps this: a
	# migrated melee actor is still a live hostile source (protection
	# diagnostics keep counting it); whether its PLAYER CONTACT may infect is
	# the separate question infects_on_contact() below.
	return not is_dead


func infects_on_contact() -> bool:
	# CONTACT CONTRACT (player health, every hostile source): plain CONTACT with
	# ANY enemy body never harms or infects, bound or never bound, with or
	# without a melee module. Kept as a legacy query for older callers; the
	# player judge asks current_player_attack() instead.
	return false


func current_player_attack() -> MeleeAttackContext:
	# (MeleeAttackContext is this file's preload of the ONE AttackContext
	# script; the name is historical, every hostile attack uses it.)
	# PLAYER HIT JUDGE question (player health, CombatController._source_attack): the
	# frozen AttackContext of THIS body's attack that is LIVE right now and may
	# still land, else null. The base body has none: idle, walking, crowd
	# resting, recovering, dead or never-bound bodies are harmless; a melee
	# strike reaches the judge through the melee service instead. Variants
	# with a body-borne attack (Jackal CHARGE, Vulture / Scorpion STRIKE, the
	# bosses' CHARGE sweep) override this.
	return null


func commit_player_hit(_attack: MeleeAttackContext) -> void:
	# Called by the player judge right after it ACCEPTED a hit of
	# current_player_attack(), BEFORE any feedback or signal: the variant marks
	# its once-per-attack ledger here (see Jackal, specialists, bosses).
	pass


func _ready() -> void:
	_configure_variant()
	# The area selects player layer 2; the callback checks body identity too.
	$ContactArea.body_entered.connect(_on_body_entered)
	# Initial body bits from the hooks (an airborne Vulture or an emerging
	# boss starts non-solid). Overlap release waits for the first physics
	# step: the director sets the spawn position after add_child().
	_refresh_body_collision()
	# CROWD MOTION REST budget from the real tick rate: at most
	# CROWD_REST_MAX_SECONDS between two motion queries (5 skipped steps at 60 Hz).
	_crowd_rest_ticks = maxi(1, int(floorf(CROWD_REST_MAX_SECONDS * float(Engine.physics_ticks_per_second) + 0.0001)) - 1)
	if _allows_crowd_rest():
		max_slides = CROWD_MAX_SLIDES
		if definition != null:
			_blocked_slides = clampi(definition.blocked_slide_limit, 2, CROWD_MAX_SLIDES)
	# ENEMY MELEE: private module copy and models (nothing without a module).
	_setup_melee()
	# WALKER FLESH THROW: private module copy and models (Walker only).
	_setup_flesh()
	# Announce the arrival. The chance keeps common Walkers from groaning on
	# every spawn; GameAudio additionally throttles the shared voice group.
	if randf() < definition.spawn_sound_chance:
		GameAudio.play_sfx(definition.spawn_sound)


func _configure_variant() -> void:
	# Match visible and collision sizes. Roots remain at floor level.
	# All capsules intersect the player's horizontal firing plane at Y=0.9.
	# The values come from the shared, read-only EnemyDefinition resource.
	if definition == null:
		definition = DEFAULT_DEFINITION
	# Pursuit speed is reaction-critical and therefore hard bounded (the
	# variant's own cap, MAX_PURSUIT_SPEED for every chaser but the Scarab).
	movement_speed = clampf(definition.movement_speed, 0.0, _max_pursuit_speed())
	# The carrier multiplier is 1.0 for every ordinary enemy; only the rescue
	# carrier raises it, and it is clamped so it always stays finite. The
	# difficulty multiplier comes from the director (configure_spawn) and is
	# 1.0 for unscaled enemies; both scale this instance only.
	max_health = float(maxi(1, definition.max_health)) * clampf(health_multiplier, 1.0, MAX_CARRIER_HEALTH_MULTIPLIER) \
		* clampf(difficulty_health_multiplier, 1.0, MAX_DIFFICULTY_HEALTH_MULTIPLIER)
	var radius := definition.radius
	var height := definition.height
	var color := definition.color
	health = max_health

	# PackedScene instances can share mesh/shape resources. Never resize the
	# scene's own capsule (a new Tank would resize existing Walkers). The
	# RENDER capsule is immutable after sizing, so every enemy with the same
	# (scene capsule, radius, height) gets ONE cached, pre-sized duplicate;
	# its surface material is overridden per enemy below. The COLLISION shapes
	# stay private duplicates per enemy (physics is outside this pass).
	mesh.mesh = SharedGeometry.capsule_from(mesh.mesh as CapsuleMesh, radius, height)
	mesh.position.y = height * 0.5
	var body_shape := $CollisionShape3D.shape.duplicate() as CapsuleShape3D
	body_shape.radius = radius
	body_shape.height = height
	$CollisionShape3D.shape = body_shape
	$CollisionShape3D.position.y = height * 0.5
	var contact_shape := $ContactArea/CollisionShape3D.shape.duplicate() as CapsuleShape3D
	contact_shape.radius = radius + 0.05
	contact_shape.height = height + 0.1
	$ContactArea/CollisionShape3D.shape = contact_shape
	$ContactArea/CollisionShape3D.position.y = height * 0.5

	# Preserve the existing emission flash and give each type a base color.
	# Fall back safely if a future scene revision removes the material.
	# Duplicate material once, so that only the hit enemy blinks
	var source := mesh.get_active_material(0) as StandardMaterial3D
	hit_material = source.duplicate() if source != null else StandardMaterial3D.new()
	hit_material.albedo_color = color
	mesh.set_surface_override_material(0, hit_material)
	visual_root = mesh
	# ACTOR PRESENTATION: a valid custom visual replaces the built-in body; a
	# rejected or absent one keeps it (see the header section).
	_bind_appearance()
	if visual_binding == null:
		# Variants may add or replace geometry here; they reuse hit_material so
		# the white hit flash still covers their whole body.
		_build_body_visual(radius, height, color)
	else:
		_bind_custom_visual(visual_binding.root, radius, height)
	ground_shadow = get_node_or_null("GroundShadow") as MeshInstance3D
	if ground_shadow == null:
		var shadow_size := Vector2(radius * 2.6, radius * 1.7)
		if appearance != null and appearance.shadow_size.x > 0.0 and appearance.shadow_size.y > 0.0:
			shadow_size = appearance.shadow_size
		ground_shadow = PixelShadows.add_to(self, shadow_size)
	if not _shadow_enabled:
		ground_shadow.visible = false
	if is_cure_carrier:
		_build_carrier_beacon(height)
	refresh_base_emission()


func _build_body_visual(_radius: float, _height: float, _color: Color) -> void:
	# Hook (see BEHAVIOR AND BODY HOOKS). The shared chaser keeps its capsule.
	pass


# ---------------------------------------------------------- actor presentation --

func _bind_appearance() -> void:
	# Spawn time (from _configure_variant, also for the out-of-tree render
	# warm-up shell). Instancing and validation happen HERE, never at a death.
	appearance = definition.appearance if definition != null else null
	visual_binding = null
	appearance_problems = PackedStringArray()
	zombie_variant_index = ZombieVariant.NONE
	_zombie_motion_model = null
	_heavy_motion = null
	_variant_pose = Callable()
	_timed_variant_pose = false
	_attack_facing = Vector3.ZERO
	if _bind_zombie_variant():
		# ZOMBIE VARIANTS: the authored shared sheet (registered once).
		_resolve_death_art(true)
		return
	_shadow_enabled = appearance == null or appearance.shadow_visible
	var custom := false
	if appearance != null and appearance.uses_custom_body():
		var binding := ActorVisualBindingScript.new()
		if binding.bind(self, appearance):
			visual_binding = binding
			_heavy_motion = binding.model as HeavyEnemyMotion
			custom = true
			mesh.visible = false
			visual_root = binding.root
		else:
			appearance_problems = binding.problems
			push_warning("Enemy %s: the appearance visual was rejected (%s); the built-in body is kept."
				% [definition.id, "; ".join(binding.problems)])
	_resolve_death_art(custom)


func _bind_zombie_variant() -> bool:
	# ZOMBIE VARIANTS (see its section). true = bound; false changes
	# nothing (the default path below runs exactly as before).
	if appearance == null or not ZombieVariant.enabled(zombie_rig_trial):
		return false
	var kind := ZombieVariant.scope_kind(self)
	if kind == ZombieVariant.NONE or not ZombieVariant.original_appearance(kind, appearance):
		return false
	var trial := ZombieVariant.variant_appearance(appearance) as ActorAppearance
	if trial == null:
		return false
	var binding := ActorVisualBindingScript.new()
	if not binding.bind(self, trial):
		push_warning("Enemy %s: the zombie variant visual was rejected (%s); the shipped look is kept."
			% [definition.id, "; ".join(binding.problems)])
		return false
	zombie_variant_index = ZombieVariant.index_for(kind, _zombie_variant_seed())
	appearance = trial
	visual_binding = binding
	_shadow_enabled = trial.shadow_visible
	mesh.visible = false
	visual_root = binding.root
	if binding.model != null:
		if binding.model.has_method(&"configure_variant"):
			binding.model.call(&"configure_variant", zombie_variant_index)
		if binding.model.has_method(&"set_motion"):
			_zombie_motion_model = binding.model
		if binding.model.has_method(&"set_combat_motion"):
			_variant_pose = Callable(binding.model, &"set_combat_motion")
			_timed_variant_pose = _variant_pose.get_argument_count() >= 4
	return true


func _zombie_variant_seed() -> int:
	return behavior_seed if behavior_seed != 0 else get_instance_id()


func zombie_variant_attacking() -> bool:
	# The variant model's `attacking` input: a committed melee attack
	# (windup / strike / recovery) or a Walker flesh-throw windup.
	return (melee_phase != null and melee_phase.is_committed()) \
		or (flesh_phase != null and flesh_phase.is_winding_up())


func _zombie_attack_pose() -> int:
	# Consume the same time spans as the melee judge. Stop at each impact
	# through its entire active window, including the Runner's second claw.
	if melee_phase != null and melee_phase.is_committed():
		if melee_phase.is_winding_up():
			return mini(2, int(melee_phase.windup_progress() * 3.0))
		if melee_phase.is_striking():
			var window := melee_combo.window_at(melee_phase.active_span_start, melee_phase.active_elapsed)
			if window >= 0:
				return 3 if window == 0 else 5
			return 4 if melee_phase.active_elapsed < melee_combo.windows[-1].x else 6
		var first := 6 if melee_combo.windows.size() > 1 else 4
		return mini(7, first + int(melee_phase.recovery_progress() * (8 - first)))
	if flesh_phase != null and flesh_phase.is_winding_up():
		return mini(3, int(flesh_phase.windup_progress() * 3.3))
	return -1


func zombie_variant_body() -> bool:
	# Lethal-hit scope fact of the trial (re-checked, like weapon_death_body):
	# a bound variant whose authored shared sheet is registered.
	return ZombieVariant.is_index(zombie_variant_index) and _death_art_mode == WeaponDeathProfiles.ART_AUTHORED \
		and _death_art_key > 0 and ZombieVariant.scope_kind(self) == ZombieVariant.kind_of_index(zombie_variant_index)


func _resolve_death_art(custom: bool) -> void:
	# WeaponDeathProfiles DEATH ART, resolved once and frozen for the lethal hit.
	var mode := WeaponDeathProfiles.APPEARANCE_AUTO
	var authored: ActorDeathArt = null
	if appearance != null:
		mode = int(appearance.death_art)
		authored = appearance.authored_death_art
	var usable := authored != null and authored.is_usable()
	_death_art_mode = WeaponDeathProfiles.resolve_art(mode, custom, usable)
	_death_art_key = 0
	if _death_art_mode == WeaponDeathProfiles.ART_AUTHORED:
		_death_art_key = _register_death_art(authored)
		if _death_art_key <= 0:
			_death_art_mode = WeaponDeathProfiles.ART_BLOOD_ONLY if custom else WeaponDeathProfiles.ART_BUILT_IN


func _register_death_art(art: ActorDeathArt) -> int:
	# The run renderer copies the sheet ONCE (WeaponDeathFx.register_death_art).
	if not _weapon_death_sink.is_valid():
		return 0
	var target := _weapon_death_sink.get_object()
	if target == null or not target.has_method(&"register_death_art"):
		return 0
	return int(target.call(&"register_death_art", art))


func death_art_mode() -> int:
	return _death_art_mode


func _bind_custom_visual(_root: Node3D, _radius: float, _height: float) -> void:
	# Hook: a variant points its own body root at the custom visual root (and
	# rebuilds purely visual helpers such as its shadow). The shared chaser has
	# nothing to point.
	pass


func _custom_visual_faces_itself() -> bool:
	# Hook: true when the variant already turns its body root (Jackal, Scarab,
	# specialists, Bloated, bosses); the shared chaser lets the binding face
	# the movement direction.
	return false


func uses_custom_visual() -> bool:
	return visual_binding != null


func _present_action(state: StringName) -> void:
	# Animation request of a custom visual (windup / attack / recover /
	# special; &"" = locomotion). A no-op for built-in bodies. Presentation
	# only: no gameplay state is read back.
	if visual_binding != null and not is_dead:
		visual_binding.set_action(state)


func get_visual_anchor_position(anchor: StringName) -> Vector3:
	# A COSMETIC anchor (weapon / effect / overhead) for effects: the custom
	# visual's anchor node, else the appearance's actor-space fallback height.
	# Never an attack origin, range or hit test.
	var node: Node3D = null
	if visual_binding != null:
		node = visual_binding.anchor_node(anchor)
	if node != null and node.is_inside_tree():
		return node.global_position
	var height := appearance.fallback_height(anchor) if appearance != null else 0.9
	return (global_position if is_inside_tree() else position) + Vector3.UP * height


func _mirror_custom_status() -> void:
	# The emission layer (EMISSION LAYERS) onto the custom visual's own
	# per-instance overlay / sprite modulate.
	if visual_binding == null or hit_material == null:
		return
	visual_binding.apply_status(hit_material.emission_enabled, hit_material.emission,
		hit_material.emission_energy_multiplier)
	visual_binding.set_status_active(is_elite or is_cure_carrier)


func _set_flash_energy(value: float) -> void:
	# The hit flash fade of a custom visual (one value, two owners in sync).
	if hit_material == null:
		return
	hit_material.emission_energy_multiplier = value
	_mirror_custom_status()


func build_presentation_preview() -> bool:
	# RENDER WARM-UP ONLY (docs/ARCHITECTURE.md "Run entry and render preparation"; presentation only).
	# Builds this enemy's visual exactly as _ready() would (_configure_variant:
	# the scene's render capsule and duplicated hit_material, the variant's
	# _build_body_visual() and the pixel ground shadow) on an instance that
	# NEVER enters the tree. Moving the visuals into a staging tree is the
	# caller's job (scripts/presentation/render_warmup.gd), which also frees
	# this shell. No _ready(), sound, RNG draw, signal, physics space or live
	# group membership. Refused (nothing built) once inside a tree.
	if is_inside_tree():
		return false
	if mesh == null:
		mesh = get_node_or_null("MeshInstance3D") as MeshInstance3D
	if mesh == null:
		return false
	_configure_variant()
	return true


func _physics_process(delta: float) -> void:
	if is_dead:
		return
	# Bleed ticks even without a player reference (editor/headless tests).
	# Physics processing stops while the tree is paused, so bleed freezes
	# under the upgrade and pause menus exactly like movement does.
	_update_bleed(delta)
	if is_dead or not is_instance_valid(player):
		return
	# Recalculate horizontal pursuit each physics step; gravity handles Y.
	var to_player := player.global_position - global_position
	to_player.y = 0.0
	if to_player.length_squared() > despawn_distance * despawn_distance and not _is_despawn_exempt():
		# Distance cleanup does not emit defeated and therefore awards no kill,
		# no XP and no cure drop (and requests no death hazard). A marked
		# rescue carrier is exempt: it keeps walking towards the player, so
		# the one rescue per infection cannot disappear just because the
		# player ran the other way. (Bosses are exempt as well, see
		# _is_despawn_exempt(); they relocate near the player instead.)
		queue_free()
		return
	# ENEMY MELEE: the service state is read ONCE per step, BEFORE the
	# behaviour. A BOUND melee actor whose service is not LIVE (paused flow,
	# modal, travel, secured, closed or freed) takes NO voluntary action at
	# all: its behaviour hook (and every clock inside it, e.g. the Scarab
	# weave) is not asked, its intent is zero, its terrain kind is NONE. The
	# common physics below still runs, so knockback, shoves and Ultimate pulls
	# move it. Never-bound actors (state NONE) keep the exact old chase.
	var melee_state: int = MELEE_SERVICE_NONE
	if melee_phase != null:
		melee_state = _melee_service_state()
	_melee_nonlive = melee_state == MELEE_SERVICE_FROZEN or melee_state == MELEE_SERVICE_CLOSED
	# WALKER FLESH THROW: the flesh pool's state, read ONCE per step with the
	# same meaning (NONE = never bound: nothing changes for this body).
	var flesh_state: int = MELEE_SERVICE_NONE
	if flesh_phase != null and not march_active:
		flesh_state = _flesh_service_state()
	_flesh_nonlive = flesh_state == MELEE_SERVICE_FROZEN or flesh_state == MELEE_SERVICE_CLOSED
	# The behavior decides where to go; knockback is added on top for every
	# variant, so Heavy Impact pellets and the scythe push Jackals and Bloated too.
	# A DEATH MARCH member walks its fixed march velocity instead.
	var desired := Vector3.ZERO
	if not _melee_nonlive and not _flesh_nonlive:
		desired = march_velocity if march_active else _behavior_velocity(delta, to_player)
	# ENEMY MELEE: the attack clock (once per frame, LIVE only) and, while an
	# attack is committed, ZERO voluntary velocity. Impulses are added below.
	if melee_state != MELEE_SERVICE_NONE:
		desired = _melee_velocity(delta, to_player, desired, melee_state)
	# WALKER FLESH THROW: the throw clock (once per frame, LIVE only) and,
	# during its windup, ZERO voluntary velocity. Impulses are added below.
	if flesh_state != MELEE_SERVICE_NONE:
		desired = _flesh_velocity(delta, to_player, desired, flesh_state)
	# TERRAIN STEERING: the behaviour's intent is kept for the contact judge;
	# an active detour only redirects it (same speed). Knockback and shoves are
	# added below, unchanged.
	# Bodies without a steering state (never stalled on scenery) pay nothing
	# here; their phase hook is only asked when they touch a wall.
	var intended := desired
	var steer_kind := -1
	if _terrain != null:
		steer_kind = _terrain_kind_now()
		desired = _terrain.steer(self, desired, to_player, steer_kind, delta, _crowd_retry <= 0)
	# A pending body shove (BODY COLLISIONS). The part of the pursuit that
	# presses back into the pusher is dropped for this step: the pusher's body
	# would block it anyway, and keeping it would cancel the shove.
	# CHARGE SHOVE (charge tracking): this step's share of a running charge shove joins
	# the walking shove (same rules; zero for every body that was never run
	# over, so their step is unchanged).
	# Most bodies receive no impulse. Avoid probing shove eligibility or
	# group membership when the corresponding accumulator is already empty.
	var shove := Vector3.ZERO
	if body_shove_velocity != Vector3.ZERO:
		shove = _consume_body_shove()
	if _charge_shove_left > 0.0:
		shove += _consume_charge_shove(delta)
	if shove != Vector3.ZERO:
		var away := shove.normalized()
		var pressing := desired.dot(away)
		if pressing < 0.0:
			desired -= away * pressing
	var knock := knockback_velocity
	# A pending Ultimate pull is added like the shove (see ULTIMATE PULL).
	var pull := _consume_ultimate_pull() if ultimate_pull_velocity != Vector3.ZERO else Vector3.ZERO
	velocity.x = desired.x + knock.x + shove.x + pull.x
	velocity.z = desired.z + knock.z + shove.z + pull.z
	if knock != Vector3.ZERO:
		knockback_velocity = knock.move_toward(Vector3.ZERO, 18.0 * delta)
	_update_body_collision(delta)
	if not is_on_floor():
		velocity += get_gravity() * delta
	# CROWD MOTION REST: only the native motion query of a blocked, distant
	# pursuer is deferred; the behavior step above, bleed, phases and the
	# contact area ran normally this step.
	# (before / terrain_owned are also read by the flesh sampling after the move.)
	var before := global_position
	var terrain_owned := false
	var resolved := _resolve_motion_now(to_player, knock, shove)
	if resolved:
		var requested := Vector2(velocity.x, velocity.z).length() * delta
		# Use a shorter slide chain only for a distant walking zombie already
		# pressing against a wall. Keep the full solver for combat, recovery
		# from overlap, terrain detours, forced movement and special actors.
		var impulse := knock + shove + pull
		if _blocked_slides < CROWD_MAX_SLIDES:
			var jammed := is_on_wall() and _terrain == null and impulse == Vector3.ZERO \
				and _crowd_rest_eligible(to_player, knock, shove)
			var budget := _blocked_slides if jammed else CROWD_MAX_SLIDES
			if max_slides != budget:
				max_slides = budget
		_move_body(before, requested, impulse, delta)
		crowd_motion_queries += 1
		if _terrain != null or is_on_wall():
			terrain_owned = _observe_terrain(steer_kind, intended, to_player, knock, shove, before, delta)
		_record_crowd_motion(to_player, knock, shove, before, requested, terrain_owned or pull != Vector3.ZERO)
		# Only weapon knockback, never a received shove, can nudge a neighbour
		# (and, when armed, deal one Heavy Impact).
		if knock != Vector3.ZERO:
			_transfer_knockback_contacts(knock)
		if _impact_context != null and (is_dead or knockback_velocity.length() < BODY.KNOCKBACK_TRANSFER_MIN_SPEED):
			# The shove is over (or the body died from an impact elsewhere).
			_impact_context = null
	else:
		# Resting: the body stays exactly where it is and NOTHING is banked
		# (the skipped step's motion is simply not requested). The zero
		# velocity is the truth for visuals reading it (it is not moving).
		crowd_rest_steps += 1
		velocity = Vector3.ZERO
	_after_move(delta)
	if flesh_state == MELEE_SERVICE_LIVE:
		# WALKER FLESH THROW: the blockade sample of THIS step (real contacts of
		# a resolved step, or a revalidated bridge of a rested one), the
		# post-move warning placement and a possible start (see the header).
		_flesh_after_move(delta, intended, knock + shove + pull, before, resolved, terrain_owned)
	if melee_phase != null or flesh_phase != null:
		# The warning follows the REAL post-move body (knockback, shove, pull)
		# in the same step: placement only, no clock, cue or slot change.
		if melee_context != null and melee_phase != null and melee_state == MELEE_SERVICE_LIVE:
			_follow_melee_warning()
		# Presentation only, AFTER the variant's own facing (_after_move).
		_update_melee_pose()
	if ground_shadow != null:
		ground_shadow.visible = _ground_shadow_visible() and _shadow_enabled
	if visual_binding != null:
		# ACTOR PRESENTATION: idle / move and (shared chasers) the movement
		# facing of a custom visual; reads velocity, writes the visual only.
		var facing := _attack_facing if _melee_posed else Vector3.ZERO
		visual_binding.update_locomotion(velocity, delta, not _custom_visual_faces_itself() and not _melee_posed, facing)
		if _heavy_motion != null:
			_update_heavy_motion(delta, facing)
		elif _zombie_motion_model != null and is_instance_valid(_zombie_motion_model):
			# ZOMBIE VARIANTS: presentation feed only (nothing read back).
			var state := visual_binding.requested_state()
			var attacking := state == &"attack" or zombie_variant_attacking()
			if _variant_pose.is_valid():
				if attacking and _timed_variant_pose:
					_variant_pose.call(velocity, true, facing, _zombie_attack_pose())
				else:
					_variant_pose.call(velocity, attacking, facing)
			else:
				_zombie_motion_model.call(&"set_motion", velocity, attacking)


func _update_heavy_motion(_delta: float, facing: Vector3) -> void:
	# The Tank follows the actual attack clock, including modified durations.
	# The Bloated supplies its own warning and release through this hook.
	if melee_phase == null or not melee_phase.is_committed():
		_heavy_motion.set_motion(velocity, facing)
	elif melee_phase.is_winding_up():
		_heavy_motion.set_combat_motion(velocity, facing, &"windup", melee_phase.windup_progress())
	elif melee_phase.is_striking():
		var progress := melee_phase.active_elapsed / maxf(melee_phase.active_seconds, 0.0001)
		_heavy_motion.set_combat_motion(velocity, facing, &"attack", progress)
	else:
		_heavy_motion.set_combat_motion(velocity, facing, &"recover", melee_phase.recovery_progress())


# ------------------------------------------------------ crowd motion rest --

func _allows_crowd_rest() -> bool:
	# Hook: specialists and bosses return false, so their phase and committed
	# motions (charges, dives, burrows) always resolve at full rate. A DEATH
	# MARCH member keeps pace with its rank.
	return not march_active


func is_crowd_resting() -> bool:
	return _crowd_retry > 0


func wake_crowd_motion() -> void:
	# Ends an active rest at once: the NEXT physics step resolves motion.
	# Called for weapon hits, knockback and accepted shoves; harmless when
	# awake. Only resets counters (safe inside physics/bullet callbacks).
	if _crowd_retry > 0:
		crowd_wakes += 1
	_crowd_retry = 0
	_crowd_stalled = 0


func _crowd_rest_eligible(to_player: Vector3, knock: Vector3, shove: Vector3) -> bool:
	# May this body rest at all right now? Nearby combat, impulses, phases,
	# falling and pending overlap releases always resolve immediately.
	return _allows_crowd_rest() and is_body_active() and is_on_floor() \
		and to_player.length_squared() >= CROWD_REST_MIN_PLAYER_DISTANCE * CROWD_REST_MIN_PLAYER_DISTANCE \
		and knock.length_squared() <= 0.0001 and shove.length_squared() <= 0.0001 \
		and _body_release.is_empty() and not zombie_variant_attacking()


func _resolve_motion_now(to_player: Vector3, knock: Vector3, shove: Vector3) -> bool:
	# Awake bodies always resolve. Wake checks run ONLY inside an active rest,
	# whose anchors (origin, heading, blockers) _begin_crowd_rest() set.
	if _crowd_retry <= 0:
		return true
	if not _crowd_rest_eligible(to_player, knock, shove) or _crowd_rest_disturbed(to_player):
		wake_crowd_motion()
		return true
	_crowd_retry -= 1
	return false


func _crowd_rest_disturbed(to_player: Vector3) -> bool:
	# Something changed since the rest began: we were moved, the player is
	# now in another direction, or a recorded blocker died, left, started
	# phasing (charge, take-off, burrow) or moved away (a gap may be open).
	if global_position.distance_squared_to(_crowd_rest_origin) > CROWD_REST_WAKE_DRIFT * CROWD_REST_WAKE_DRIFT:
		return true
	if BODY.flat_direction(to_player).dot(_crowd_rest_heading) < CROWD_REST_WAKE_HEADING_DOT:
		return true
	for index in range(_crowd_blocker_ids.size()):
		var blocker := instance_from_id(_crowd_blocker_ids[index]) as Node3D
		if blocker == null or not blocker.is_inside_tree() or not bool(blocker.call(&"is_body_active")):
			return true
		if blocker.global_position.distance_squared_to(_crowd_blocker_spots[index]) \
				> CROWD_REST_BLOCKER_DRIFT * CROWD_REST_BLOCKER_DRIFT:
			return true
	return false


func _record_crowd_motion(to_player: Vector3, knock: Vector3, shove: Vector3, before: Vector3, requested: float,
		terrain_owned: bool = false) -> void:
	# After a resolved step: count consecutive blocked, no-progress steps.
	# is_on_wall() covers body and wall contacts without allocating
	# collision objects; those are only read when a rest actually begins.
	# A stall owned by TERRAIN STEERING (scenery, a detour being chosen or
	# followed) is not a crowd stall and never starts a rest.
	if terrain_owned or requested < 0.001 or not is_on_wall() or not _crowd_rest_eligible(to_player, knock, shove):
		_crowd_stalled = 0
		return
	var moved := global_position - before
	# Only the reduced solver tolerates a little more contact jitter.
	var threshold := requested * (CROWD_PRESS_PROGRESS if max_slides < CROWD_MAX_SLIDES else CROWD_REST_PROGRESS)
	if moved.x * moved.x + moved.z * moved.z >= threshold * threshold:
		_crowd_stalled = 0
		return
	_crowd_stalled += 1
	# Reduced slides require a wall on the preceding query. If the new
	# contact is another unit, track it immediately instead of waiting
	# for a third expensive solve. Scenery keeps the regular threshold.
	var confirmed := _crowd_stalled >= CROWD_REST_STALL_STEPS
	if confirmed or max_slides < CROWD_MAX_SLIDES:
		_begin_crowd_rest(to_player, not confirmed)


func _begin_crowd_rest(to_player: Vector3, require_blocker: bool) -> void:
	# Initialise EVERY anchor before the rest becomes active.
	_crowd_blocker_ids.clear()
	_crowd_blocker_spots.clear()
	for index in range(mini(get_slide_collision_count(), BODY.MAX_SLIDE_SCAN)):
		if _crowd_blocker_ids.size() >= CROWD_REST_MAX_BLOCKERS:
			break
		var contact := get_slide_collision(index)
		if absf(contact.get_normal().y) >= 0.5:
			continue
		var other := contact.get_collider() as Node3D
		if other == null or other == self:
			continue
		if other == player:
			# Pressing on the player is combat, never a rest.
			_crowd_stalled = 0
			return
		if other.has_method(&"is_body_active"):
			_crowd_blocker_ids.append(other.get_instance_id())
			_crowd_blocker_spots.append(other.global_position)
	if require_blocker and _crowd_blocker_ids.is_empty():
		return
	_crowd_rest_origin = global_position
	_crowd_rest_heading = BODY.flat_direction(to_player)
	# Stagger the retry (by instance) so a jammed ring never wakes in one
	# burst; the gap between two queries is at most _crowd_rest_ticks + 1.
	_crowd_retry = maxi(1, _crowd_rest_ticks - posmod(get_instance_id(), mini(3, _crowd_rest_ticks)))
	crowd_rests_started += 1


# ------------------------------------------------------- terrain steering --

func _terrain_steering_kind() -> int:
	# Hook (see TERRAIN STEERING): may THIS step's locomotion steer around
	# static scenery? The shared chaser (Walker, Runner, Tank, Bloated,
	# Scarab) always pursues on the ground. Variants answer per phase.
	return TerrainSteering.KIND_PURSUIT


func _terrain_kind_now() -> int:
	# Never while not present (airborne, buried, emerging, dead) or while a
	# committed charge passes enemy bodies; otherwise the variant decides.
	if is_dead or not is_body_present() or _passes_enemy_bodies():
		return TerrainSteering.KIND_NONE
	# ENEMY MELEE: a committed attack is no locomotion; neither is a bound
	# melee actor whose service is not live (no voluntary motion at all).
	if melee_phase != null and (_melee_nonlive or melee_phase.is_committed()):
		return TerrainSteering.KIND_NONE
	# WALKER FLESH THROW: a windup is no locomotion either; nor is a bound flesh
	# actor whose pool is not live.
	if flesh_phase != null and (_flesh_nonlive or flesh_phase.is_winding_up()):
		return TerrainSteering.KIND_NONE
	return _terrain_steering_kind()


func _terrain_observes_near_player(_kind: int) -> bool:
	# Hook (see TERRAIN STEERING): may THIS step's scenery contacts be judged
	# although the body is next to the player? Default false: near-player
	# pursuit is combat, never a detour (the standard rule for every
	# enemy). Only a variant with an authored goal AWAY from the player (the
	# Bloated's retreat) answers true, and only for that locomotion. The
	# answer never changes to_player, layers, speed or the steering budget.
	return false


func bind_terrain_budget(budget: TerrainSteeringBudget) -> void:
	# Called by SpawnDirector BEFORE add_child(): one probe budget per run.
	terrain_budget = budget


func _observe_terrain(steer_kind: int, intended: Vector3, to_player: Vector3, knock: Vector3, shove: Vector3,
		before: Vector3, delta: float) -> bool:
	# After a resolved step. Contacts are locomotion evidence only on the
	# floor, without knockback, shove or overlap release, and away from the
	# player. Returns true when the step's stall belongs to terrain steering.
	# steer_kind < 0: not asked yet this step (no state existed).
	var kind := steer_kind if steer_kind >= 0 else _terrain_kind_now()
	var reach := get_body_radius() + TERRAIN_PLAYER_RADIUS + TERRAIN_NEAR_PLAYER
	var can_observe := kind != TerrainSteering.KIND_NONE and is_on_floor() \
		and knock.length_squared() <= 0.0001 and shove.length_squared() <= 0.0001 \
		and _body_release.is_empty() \
		and (to_player.length_squared() > reach * reach or _terrain_observes_near_player(kind))
	var requested := Vector2(intended.x, intended.z).length() * delta
	var displacement := global_position - before
	if _terrain == null:
		# Lazy: most enemies never touch scenery and never allocate a state.
		if not can_observe or not is_on_wall():
			return false
		if TerrainSteering.stall_normal(self, player, kind, intended, to_player, displacement, requested) == Vector3.ZERO:
			return false
		_terrain = TerrainSteering.new(terrain_budget, get_body_radius(),
			definition.height if definition != null else 1.8)
	return _terrain.observe(self, player, kind, intended, to_player, displacement, requested, delta, can_observe)


func reset_terrain_steering() -> void:
	# Relocation/travel: forget every local detour decision of this body.
	if _terrain != null:
		_terrain.reset()


func notify_locomotion_intent_changed() -> void:
	# Generic hook for variants that own a movement INTENT (enemy AI core; the
	# Bloated's APPROACH / HOLD / RETREAT, docs/ARCHITECTURE.md "Enemy AI core"). Call it from
	# _behavior_velocity() on the step the intent changes: an active CROWD
	# MOTION REST ends (wake_crowd_motion: the next motion query runs) and a
	# TERRAIN STEERING side choice / detour made for the old goal is cancelled
	# (TerrainSteering.cancel_detour keeps its seal / failure bounds). Nothing
	# else changes: speed, layers, knockback, shoves and pulls are untouched.
	# The shared chase never calls it, so every other enemy moves exactly as
	# before.
	if is_dead:
		return
	wake_crowd_motion()
	if _terrain != null:
		_terrain.cancel_detour()


func get_terrain_steering() -> TerrainSteering:
	# Diagnostics (tests, debug inspector); null until the first scenery stall.
	return _terrain


func is_terrain_detouring() -> bool:
	return _terrain != null and _terrain.is_detouring()


func _ground_shadow_visible() -> bool:
	return true


func _is_despawn_exempt() -> bool:
	# Hook: true keeps this enemy alive however far away it is.
	# The marked rescue carrier and a REQUIRED event actor (is_event_protected,
	# e.g. a Timed Survival obelisk guardian) are exempt here; the boss script
	# overrides it.
	return is_cure_carrier or is_event_protected


func get_hit_radius_bonus() -> float:
	# Hook: extra metres added to MELEE reach against this enemy,
	# because the melee resolver measures reach to the target's centre.
	# Ordinary enemies (radius about 0.45 m) add nothing; a much wider body
	# (the boss) returns its extra radius so the saber reaches its surface,
	# not its core.
	return 0.0


func bind_cistern_runner(heading: RefCounted, lane: int) -> void:
	# CisternChallenge owns the selection of eligible runners and lanes.
	_runner_heading = heading
	_runner_lane = clampi(lane, -1, 1)


func _behavior_velocity(_delta: float, to_player: Vector3) -> Vector3:
	# Hook: desired horizontal velocity. The shared chaser walks straight at
	# the player (a zero vector normalizes to zero, so standing on top of the
	# player is safe). Ordinary chase: OBELISK ZONE PURSUIT applies.
	# Two of every five Cistern Runners intercept. Only the free chase
	# changes. Close reach, committed lunges and collision steering stay native.
	if _runner_heading != null and _runner_heading.still_time < 0.2 and _runner_heading.moving_updates > 0:
		var distance := to_player.length()
		var weight := smoothstep(PURSUIT_PROFILE.free_radius, PURSUIT_PROFILE.free_radius + 5.0, distance)
		var heading: Vector3 = _runner_heading.heading
		var point := PURSUIT_PROFILE.intercept(to_player, heading, _runner_lane, weight)
		var speed := lerpf(movement_speed, minf(MAX_PURSUIT_SPEED, PURSUIT_PROFILE.runner_speed), weight)
		return point.normalized() * speed * pursuit_factor()
	return to_player.normalized() * pursuit_speed()


# --------------------------------------------------- obelisk zone pursuit --

func bind_pursuit_field(field: ObeliskZoneField) -> void:
	# Called by SpawnDirector BEFORE add_child() (Timed Survival only).
	pursuit_field = field


func pursuit_speed() -> float:
	# The ordinary chase speed of THIS step (see OBELISK ZONE PURSUIT).
	return movement_speed * pursuit_factor()


func _max_pursuit_speed() -> float:
	# Hook: this variant's hard pursuit cap. Every chaser keeps
	# MAX_PURSUIT_SPEED; only the Scarab raises it (scarab_enemy.gd SPEED).
	return MAX_PURSUIT_SPEED


func pursuit_factor() -> float:
	# Exactly 1.0 or ObeliskZoneField.SLOW_FACTOR, from current positions.
	if pursuit_field == null or _pursuit_field_exempt():
		return 1.0
	return pursuit_field.pursuit_factor_at(global_position)


func _pursuit_field_exempt() -> bool:
	# Hook: true for bodies the obelisk zone must never slow (bosses).
	return false


func _move_body(_before: Vector3, _requested: float, _impulse: Vector3, _delta: float) -> void:
	# Hook: THE native motion query of a resolved step (see BEHAVIOR AND BODY
	# HOOKS). `_before` is the step's start position, `_requested` the planar
	# length of the assembled velocity x delta (voluntary + impulses) and
	# `_impulse` this step's knockback + shoves + pull. Every actor moves with
	# exactly one move_and_slide(); only the Scarab overrides it
	# (scarab_enemy.gd MOTION GUARD) and still resolves through this one.
	move_and_slide()


func _after_move(_delta: float) -> void:
	# Hook: runs after move_and_slide() (walls, travelled distance, facing).
	pass


# ------------------------------------------------------------ enemy melee --
# See the header section ENEMY MELEE. Everything below is a no-op for an
# enemy without a MeleeAttack module (melee_phase stays null).

func bind_enemy_melee(service: Node) -> void:
	# CombatController.track_enemy, BEFORE the body enters the tree. Every
	# tracked enemy is offered the service; only a melee module uses it.
	melee_service = service
	_melee_bound = service != null


func uses_melee_attacks() -> bool:
	# The migrated path: a melee module AND a bound service (bound stays true
	# when the service is later closed or freed).
	return melee != null and _melee_bound


func _setup_melee() -> void:
	var source: Resource = definition.melee_attack if definition != null else null
	if source == null or source.get_script() != MeleeAttackData:
		return
	melee = source.call(&"sanitized")
	melee_phase = MeleePhaseModel.new()
	melee_combo = MeleeComboModel.new()
	# Charge tracking: only a module whose strike really moves the body owns a tracker.
	if bool(melee.call(&"has_lunge")):
		melee_tracking = ChargeTrackingModel.new()
	_sync_melee_models()
	# Deterministic SPAWN STAGGER: a wave spawned together never starts its
	# first attacks on the same frame (0 .. 0.15 s by instance seed).
	melee_phase.prime_retry(MELEE_SPAWN_STAGGER * float(posmod(_melee_seed(), 4)))


func _melee_seed() -> int:
	return behavior_seed if behavior_seed != 0 else get_instance_id()


func _sync_melee_models() -> void:
	# The clock, combo and start distance come from THIS actor's own module
	# copy (a test or a future modifier may edit the copy; the shared resource
	# never changes). Called at setup and before every start.
	var stagger := MELEE_RETRY_STAGGER * float(posmod(_melee_seed(), 4))
	melee_phase.configure(float(melee.get(&"windup_seconds")), float(melee.get(&"cooldown_seconds")),
		float(melee.get(&"retry_seconds")) + stagger)
	melee_phase.configure_strike(float(melee.get(&"active_seconds")), float(melee.get(&"recovery_seconds")))
	melee_combo.configure(melee.get(&"hit_windows"), float(melee.get(&"reach")), float(melee.get(&"arc_degrees")),
		float(melee.get(&"max_vertical_gap")))
	_melee_start_distance = float(melee.call(&"start_distance", get_body_radius(), _melee_player_radius()))


func _melee_player_radius() -> float:
	if melee_service != null and is_instance_valid(melee_service):
		return float(melee_service.get(&"player_radius"))
	return TERRAIN_PLAYER_RADIUS


func melee_strike_height() -> float:
	# Height of the attacker's line-of-sight ray (never above its own body).
	var top := maxf(0.3, (definition.height if definition != null else 1.8) - 0.1)
	return clampf(float(melee.get(&"strike_height")) if melee != null else 0.9, 0.3, top)


func _melee_service_state() -> int:
	if not _melee_bound:
		return MELEE_SERVICE_NONE
	if melee_service == null or not is_instance_valid(melee_service) or bool(melee_service.get(&"closed")):
		return MELEE_SERVICE_CLOSED
	if bool(melee_service.is_live()):
		return MELEE_SERVICE_LIVE
	return MELEE_SERVICE_FROZEN


func _melee_velocity(delta: float, to_player: Vector3, desired: Vector3, state: int) -> Vector3:
	# Called once per physics step of a BOUND melee actor (see CLOCK / MOTION)
	# with the service state read at the top of the step. The state is checked
	# FIRST, for every phase (far READY, COOLDOWN, committed alike): only a
	# LIVE service lets the actor act.
	if state == MELEE_SERVICE_CLOSED:
		# A closed (or freed) service is no fallback: a running attack ends
		# now (its pose resets at once), nothing new starts, no clock (phase,
		# retry, spawn stagger, cooldown) advances and there is NO voluntary
		# motion; only impulses (knockback, shove, pull) still move the body.
		if melee_phase.is_committed():
			_cancel_melee()
		return Vector3.ZERO
	if state != MELEE_SERVICE_LIVE:
		# FROZEN (not PLAYING: pause, modal, travel, secured): no clock, no
		# start, no voluntary motion; a committed attack holds its pose.
		melee_frozen_steps += 1
		return Vector3.ZERO
	if desired.length_squared() > 0.0001:
		_melee_heading = desired
	# Cheap exit for the crowd: an idle actor out of start range has no clock
	# to advance and nothing to start (no further service query, no allocation).
	if melee_phase.phase == MeleePhaseModel.READY and melee_phase.retry_left <= 0.0 \
			and to_player.length_squared() > _melee_start_distance * _melee_start_distance:
		return desired
	var frame := Engine.get_physics_frames()
	if frame != _melee_frame:
		_melee_frame = frame
		_tick_melee(delta, to_player)
	if melee_phase.is_committed():
		# Charge tracking: an opted-in strike LUNGE is the one voluntary motion of a
		# committed attack (this frame's share, computed once by _tick_melee);
		# every other committed step and every other module stay at zero.
		return _lunge_velocity if melee_phase.is_striking() else Vector3.ZERO
	return desired


func _tick_melee(delta: float, to_player: Vector3) -> void:
	# The ONE active advance of this frame and its consequences.
	var before := melee_phase.phase
	var due := melee_phase.advance(delta)
	melee_advances += 1
	var now := melee_phase.phase
	# Charge tracking: this frame's lunge share is decided below (zero unless striking).
	_lunge_velocity = Vector3.ZERO
	_lunge_from = Vector3.INF
	if before == MeleePhaseModel.ACTIVE and now != MeleePhaseModel.ACTIVE:
		# END OF THE STRIKE: the combo can claim no more spans and the slot
		# (with its warning) is released; recovery / cooldown stay ours.
		_end_melee_combo()
	if now == MeleePhaseModel.WINDUP:
		if due:
			_begin_melee_strike()
		else:
			var flight := melee_flight()
			if not _show_melee_warning():
				_cancel_melee_flight(flight)
		return
	if now == MeleePhaseModel.ACTIVE:
		_advance_lunge(delta)
		_present_melee_strike()
		return
	if now == MeleePhaseModel.RECOVERY:
		return
	if before == MeleePhaseModel.ACTIVE or before == MeleePhaseModel.RECOVERY:
		# The attack is over: the ordinary pursuit is free again.
		notify_locomotion_intent_changed()
	if melee_phase.can_start():
		_try_begin_melee(to_player)


func _try_begin_melee(to_player: Vector3) -> void:
	# See START. Every refusal waits the staggered retry. A body already
	# queued for deletion (cleanup, cap replacement) never starts an attack.
	if player == null or not is_instance_valid(player) or not is_body_present() or is_queued_for_deletion():
		return
	# WALKER FLESH THROW arbitration: a running flesh windup blocks every new
	# melee start (no refusal is counted: the melee simply waits for the throw).
	if flesh_phase != null and flesh_phase.is_winding_up():
		return
	_sync_melee_models()
	if Vector2(to_player.x, to_player.z).length() > _melee_start_distance:
		return
	if absf(player.global_position.y - global_position.y) > float(melee.get(&"max_vertical_gap")):
		return
	if not bool(melee_service.call(&"has_free_slot")):
		melee_refusals += 1
		melee_phase.refuse()
		return
	var line := int(melee_service.call(&"start_line_clear", self, melee_strike_height()))
	if line != 1:
		if line == 0:
			melee_los_blocked += 1
		else:
			melee_refusals += 1
		melee_phase.refuse()
		return
	# PLAYER HIT PROFILE (player health): the module's explicit hp_damage / infects
	# and its stable attack key are frozen into this combo's context NOW.
	var context := MeleeAttackContext.new(MeleeAttackContext.TEAM_ENEMY, get_instance_id(), melee_starts + 1,
		DamageSource.NONE, bool(melee.get(&"infects")), false, &"", StringName(melee.get(&"attack_key")), null,
		float(melee.get(&"hp_damage")))
	if int(melee_service.call(&"try_begin", self, context.flight_id)) < 0:
		melee_refusals += 1
		melee_phase.refuse()
		return
	if not melee_phase.try_start():
		# Unreachable after can_start(); never keep a slot without an attack.
		melee_service.call(&"end_attack", self)
		return
	melee_context = context
	melee_starts += 1
	var fallback := _melee_heading if _melee_heading != Vector3.ZERO else MeleeComboModel.seeded_direction(_melee_seed())
	melee_combo.begin(context.flight_id, player.get_instance_id(), MeleeComboModel.flat_unit(to_player, fallback))
	_freeze_lunge()
	notify_locomotion_intent_changed()
	if not _show_melee_warning():
		# Not shown (or ended inside a callback): no attack, no cue. Only THIS
		# combo is cancelled; a newer one a callback started keeps running.
		_cancel_melee_flight(context.flight_id)
		return
	melee_windup_cues += 1
	_play_melee_sound(StringName(melee.get(&"windup_sound")))


func _begin_melee_strike() -> void:
	# The windup's ONE fire event (claimed by this frame's advance) becomes
	# the strike.
	if not melee_phase.begin_active():
		_cancel_melee()
		return
	melee_strikes += 1
	_begin_lunge()
	_present_melee_strike()


# ----------------------------------- charge-tracking strike lunge + tracking --
# STRIKE LUNGE (opted-in MeleeAttack modules only: the Scarab, melee_attack.gd
# STRIKE LUNGE + TRACKING). Inside the ACTIVE strike the body moves
# lunge_distance along the combo's aim at a constant speed during the first
# lunge_seconds of the strike timeline. Each ACTIVE step publishes its span
# [active_span_start, active_elapsed] (AttackPhase); the lunge share of THIS
# step is exactly speed x (the span's part inside [0, lunge_seconds]), so
# partial steps and 30 / 60 / 120 Hz add up to the same nominal distance,
# never more (bounded by the remaining lunge). The share becomes this step's
# voluntary velocity (share / delta) and is resolved by the ONE
# move_and_slide: walls stop / slide it, other bodies block it, knockback and
# shoves still add. KIND_NONE terrain steering (a committed attack) keeps it
# on its aim. TRACKING: before the share moves, the frozen ChargeTracking
# model may turn the aim towards the player's CURRENT position for the span's
# part inside the tracking window only (rate x time, cumulative absolute
# budget), then the aim is locked; MeleeCombo.track_aim() carries the turned
# aim into the strike geometry, the warning and the pose. Pause, modals,
# travel and the secured / closed service never tick the melee clock, so the
# lunge freezes or ends with it. The lunge never damages, shoves or claims
# anything of another enemy (no enemy sweep for a melee lunge).

func _freeze_lunge() -> void:
	# The windup start freezes the lunge and its tracking profile for THIS
	# combo (a later edit of the module copy changes nothing until the next one).
	if melee_tracking == null:
		return
	_lunge_distance = float(melee.get(&"lunge_distance"))
	_lunge_seconds = float(melee.get(&"lunge_seconds"))
	_lunge_profile = ChargeTrackingModel.make_profile(melee.get(&"tracking_enabled"),
		float(melee.get(&"tracking_window_fraction")), float(melee.get(&"tracking_turn_rate_degrees")),
		float(melee.get(&"tracking_max_turn_degrees")))
	_lunge_travelled = 0.0
	melee_tracking.end()


func _begin_lunge() -> void:
	# The strike's first (zero-length) span: the tracker starts on the windup's
	# fixed aim with the frozen path and speed.
	if melee_tracking == null or melee_context == null or _lunge_seconds <= 0.0 or _lunge_distance <= 0.0:
		return
	melee_tracking.begin(melee_context.flight_id, melee_combo.aim, _lunge_distance, _lunge_distance / _lunge_seconds,
		_lunge_profile as ChargeTrackingModel.Profile)
	_lunge_travelled = 0.0
	lunges_started += 1


func _advance_lunge(delta: float) -> void:
	# This ACTIVE step's lunge share and tracked aim (see STRIKE LUNGE).
	if melee_tracking == null or not melee_tracking.active or not is_finite(delta) or delta <= 0.0:
		return
	var speed := _lunge_distance / maxf(_lunge_seconds, 0.0001)
	var from := minf(melee_phase.active_span_start, _lunge_seconds)
	var to := minf(melee_phase.active_elapsed, _lunge_seconds)
	var share := minf(maxf(0.0, (to - from) * speed), maxf(0.0, _lunge_distance - _lunge_travelled))
	if share <= 0.0:
		return
	var desired := Vector3.ZERO
	if player != null and is_instance_valid(player) and player.get_instance_id() == melee_combo.target_id:
		desired = player.global_position - global_position
	melee_tracking.advance(share, desired)
	if melee_tracking.cumulative > 0.0:
		melee_combo.track_aim(melee_tracking.heading)
	_lunge_travelled += share
	_lunge_from = global_position
	_lunge_velocity = melee_combo.aim * (share / delta)
	lunge_steps += 1


func _lunge_warning_extra() -> Vector2:
	# The SUPERSET the warning must show (x = extra reach in metres, y = extra
	# FULL arc in degrees), quantized to three stages so the cached zone
	# textures stay bounded (EnemyMeleeArt ZONE_CACHE_MAX):
	#   possible  windup, and the strike while the aim may still turn: the
	#             whole lunge ahead plus twice the largest possible correction
	#   locked    the aim is fixed: at most the locked part of the lunge ahead
	#   done      the lunge is over: the exact module sector
	# A sector of reach + d and arc + 2 x turn contains every sector the body
	# can still bite from (see docs/ARCHITECTURE.md "Charge tracking").
	if melee_tracking == null or _lunge_distance <= 0.0:
		return Vector2.ZERO
	var profile := _lunge_profile as ChargeTrackingModel.Profile
	var speed := _lunge_distance / maxf(_lunge_seconds, 0.0001)
	var possible := Vector2(_lunge_distance,
		2.0 * rad_to_deg(ChargeTrackingModel.max_possible_turn(profile, _lunge_distance, speed)))
	if melee_phase.phase == MeleePhaseModel.WINDUP:
		return possible
	if not melee_phase.is_striking() or not melee_tracking.active:
		return Vector2.ZERO
	if melee_tracking.correction_permitted():
		return possible
	if _lunge_travelled < _lunge_distance - 0.0001:
		var fraction := profile.window_fraction if profile != null and profile.enabled else 0.0
		return Vector2(_lunge_distance * (1.0 - fraction), 0.0)
	return Vector2.ZERO


func lunge_snapshot() -> Dictionary:
	# Diagnostics (tests, inspector; a new dictionary per call).
	return {"enabled": melee_tracking != null, "distance": _lunge_distance, "seconds": _lunge_seconds,
		"travelled": _lunge_travelled, "velocity": _lunge_velocity, "from": _lunge_from, "steps": lunge_steps,
		"started": lunges_started, "aim": melee_combo.aim if melee_combo != null else Vector3.ZERO,
		"warning_extra": _lunge_warning_extra(),
		"tracking": melee_tracking.snapshot() if melee_tracking != null else {}}


func _present_melee_strike() -> void:
	# Warning of the strike (bright sector, accent while a window is open;
	# the Runner's second claw mirrored) and ONE cue per opened window.
	var from := melee_phase.active_span_start
	var to := melee_phase.active_elapsed
	var window := melee_combo.window_at(from, to)
	var flight := melee_flight()
	if not _show_melee_warning(window >= 0, window == 1):
		_cancel_melee_flight(flight)
		return
	if melee_combo.take_window_cue(from, to) >= 0:
		melee_strike_cues += 1
		_play_melee_sound(StringName(melee.get(&"strike_sound")))


func _show_melee_warning(striking: bool = false, mirrored: bool = false) -> bool:
	if melee_context == null or melee_service == null or not is_instance_valid(melee_service):
		return false
	# Charge tracking: a lunge module shows the staged superset (_lunge_warning_extra:
	# never a falsely small fixed sector while the body can still move / turn).
	var extra := _lunge_warning_extra()
	return bool(melee_service.call(&"show_warning", self, melee_context.flight_id, StringName(melee.get(&"profile")),
		float(melee.get(&"reach")) + extra.x, float(melee.get(&"arc_degrees")) + extra.y, melee_combo.aim,
		melee_phase.windup_progress(), striking, mirrored, get_body_radius()))


func _cancel_melee() -> void:
	# A synchronous, idempotent end of a running attack (death, closed
	# service, travel / close, lost slot, failed warning): COOLDOWN, combo
	# ended, slot and warning released. The owned pose (pitch / roll) resets
	# NOW, so a cancel followed by a pause or a death never keeps the lean.
	var ended := melee_phase.interrupt()
	if ended:
		melee_cancels += 1
	_end_melee_combo()
	_restore_melee_pose()
	if ended and not is_dead:
		notify_locomotion_intent_changed()


func _end_melee_combo() -> void:
	# The combo claims no more spans; the frozen context can never match a
	# live gate again (an offer still inside the judge is dropped too); the
	# slot (and every warning part) is released.
	if melee_combo != null:
		melee_combo.end()
	# Charge tracking: no lunge share or tracked turn survives its combo.
	_lunge_velocity = Vector3.ZERO
	if melee_tracking != null:
		melee_tracking.end()
	melee_context = null
	_melee_offer = null
	if melee_service != null and is_instance_valid(melee_service):
		melee_service.call(&"end_attack", self)


func _follow_melee_warning() -> void:
	# POST-MOVE placement (see MOTION): after move_and_slide the warning of a
	# running windup / strike is moved to the body's REAL position along the
	# FIXED aim. No clock, cue, slot claim or visibility change; a warning that
	# is no longer valid (lost slot, missing part, an end path inside a
	# callback) cancels the attack exactly like a failed show.
	if melee_context == null or is_dead or melee_service == null or not is_instance_valid(melee_service):
		return
	var flight := melee_context.flight_id
	if not is_melee_attack_running(flight):
		return
	if _melee_service_state() != MELEE_SERVICE_LIVE:
		return
	if not bool(melee_service.call(&"follow_warning", self, flight, melee_combo.aim,
			float(melee.get(&"reach")) + _lunge_warning_extra().x, get_body_radius())):
		_cancel_melee_flight(flight)


func _cancel_melee_flight(flight: int) -> void:
	# The cancel of a caller that validated combo `flight` (a failed show /
	# follow). A visibility callback may already have ended that combo AND
	# started a newer one; the stale caller then leaves the newer combo (its
	# slot, warning and clock) alone. No combo, or the same one: cancel.
	var current := melee_flight()
	if current != 0 and current != flight:
		return
	_cancel_melee()


func melee_flight() -> int:
	# The flight id of the running combo's frozen context (0 = none). The
	# service's travel clear / close uses it to leave a NEWER combo alone.
	return melee_context.flight_id if melee_context != null else 0


func cancel_melee_attack() -> void:
	# The service's travel clear / close (see END PATHS). Idempotent.
	if melee_phase == null:
		return
	_cancel_melee()


func is_melee_attack_running(flight: int) -> bool:
	# The service's warning revalidation: THIS combo is in its windup or strike
	# (a body queued for deletion runs nothing any more).
	return not is_dead and not is_queued_for_deletion() and melee_phase != null and melee_context != null \
		and melee_context.flight_id == flight \
		and (melee_phase.phase == MeleePhaseModel.WINDUP or melee_phase.phase == MeleePhaseModel.ACTIVE)


func melee_strike_candidate(target_feet: Vector3, target_radius: float, target_id: int) -> RefCounted:
	# The service's ONE claim of this frame's strike span (see MeleeCombo SPAN
	# LEDGER) plus the geometry from this body's REAL current position.
	# Returns the frozen context when the player is a real candidate (the
	# line of sight and the judge follow), else null. The span is consumed in
	# every case.
	if is_dead or is_queued_for_deletion() or melee_phase == null or melee_context == null \
			or not melee_phase.is_striking():
		return null
	if melee_combo.claim_span(melee_phase.active_steps, melee_phase.active_span_start, melee_phase.active_elapsed) < 0:
		return null
	if target_id != melee_combo.target_id:
		return null
	if not melee_combo.reaches(global_position, target_feet, target_radius):
		# Charge-tracking STRIKE LUNGE SWEEP: a span whose step moved the body is judged
		# from BOTH ends of that step's actual (wall-clipped) displacement with
		# the current tracked aim: the step's start (_lunge_from) and its end
		# (the current position). The lunge moves <= 0.15 m per 30 Hz step,
		# far below the reach, so the two sectors cover the swept arc.
		if not _lunge_from.is_finite() or not melee_combo.reaches(_lunge_from, target_feet, target_radius):
			return null
	return melee_context


func is_melee_strike_live(attack: RefCounted) -> bool:
	# The judge's LIVE GATE (CombatController._try_contact_hit with an
	# explicit context): a living bound actor not queued for deletion, this
	# exact frozen context, no other offer of it inside the judge right now,
	# a running strike whose CURRENT span lies in a hit window, no accepted
	# hit in this combo, the run slot still held for this flight and a live
	# service. A stale context (ended combo, released slot, closed window) or a
	# duplicate offer (already accepted, or reentrant) is refused.
	# The service must also have its admission OPEN: while it hides a slot or
	# runs a travel clear / close sweep (admission_closed(), the CANCELLATION
	# TRANSACTION) a holder whose later slot is not yet released still "holds"
	# it, and the service stays is_live(). A visibility callback of an earlier
	# slot could otherwise judge that holder through the PUBLIC judge
	# (CombatController.judge_melee_hit) and land a hit inside the cancellation,
	# bypassing resolve()'s own _cancel_depth guard. This gate is shared by
	# resolve() and the public judge, so both are refused alike.
	if is_dead or is_queued_for_deletion() or not uses_melee_attacks() or attack == null or attack != melee_context:
		return false
	if _melee_offer != null:
		return false
	if not melee_phase.is_striking() or not melee_combo.may_hit(melee_context.flight_id):
		return false
	if melee_combo.window_at(melee_phase.active_span_start, melee_phase.active_elapsed) < 0:
		return false
	if _melee_service_state() != MELEE_SERVICE_LIVE:
		return false
	if bool(melee_service.call(&"admission_closed")):
		return false
	return bool(melee_service.call(&"holds", self, melee_context.flight_id))


func begin_melee_judgement(attack: RefCounted) -> bool:
	# The judge OPENS an offer of `attack` (after its frozen flags, before
	# protection / debug guard / register_hit). Passes the live gate, then
	# marks the offer IN FLIGHT: until end_melee_judgement() every other judge
	# call for this actor (a reentrant callback, a second public call) is
	# refused by the live gate. Returns false when the offer is refused.
	if not is_melee_strike_live(attack):
		return false
	_melee_offer = attack
	return true


func end_melee_judgement(attack: RefCounted, accepted: bool) -> void:
	# The judge CLOSES the offer it opened. Accepted: the combo's ledger is
	# marked HERE, inside the judge, right after register_hit accepted and
	# BEFORE any cure / HUD / audio / hit_accepted callback can run, so no
	# callback can obtain a second hit from this combo. Refused (protected,
	# immune, guard, ended run): nothing is marked. An offer that was dropped
	# meanwhile (cancel, death, travel inside a callback) marks nothing, and a
	# NEW combo's context never matches the old offer. Idempotent.
	if attack == null or _melee_offer != attack:
		return
	_melee_offer = null
	if accepted:
		note_melee_hit_accepted(attack)


func note_melee_hit_accepted(attack: RefCounted) -> void:
	# The combo's accepted-hit ledger: only this exact running context, once.
	if attack != null and attack == melee_context and melee_combo.note_accepted(melee_context.flight_id):
		melee_hits_accepted += 1


func _play_melee_sound(id: StringName) -> void:
	if id != &"":
		GameAudio.play_sfx(id)


func _update_melee_pose() -> void:
	# Presentation only (never read by the simulation): the visual root leans
	# back in the windup, lunges on the strike and straightens through the
	# recovery, facing the FIXED aim. Rotation only (the death squash owns
	# the scale, the hit flash the material). WALKER FLESH THROW shares this ONE
	# owned pose: a committed melee attack wins; otherwise a flesh windup leans
	# the body back (the throw) facing the flesh aim. A melee actor that is not
	# throwing behaves exactly as before.
	var root := visual_root
	if root == null or not is_instance_valid(root):
		return
	var melee_committed := melee_phase != null and melee_phase.is_committed()
	var flesh_windup := flesh_phase != null and flesh_phase.is_winding_up() and _flesh_context != null
	if not melee_committed and not flesh_windup:
		if _melee_posed:
			_restore_melee_pose()
		return
	if not _melee_posed:
		_melee_posed = true
		_melee_pose_base = root.rotation
	var pitch := MELEE_STRIKE_LEAN
	var aim := Vector3.ZERO
	var action := &"attack"
	if melee_committed:
		if melee_phase.phase == MeleePhaseModel.WINDUP:
			pitch = MELEE_WINDUP_LEAN * melee_phase.windup_progress()
			action = &"windup"
		elif melee_phase.phase == MeleePhaseModel.RECOVERY:
			pitch = MELEE_STRIKE_LEAN * (1.0 - melee_phase.recovery_progress())
			action = &"recover"
		aim = melee_combo.aim
	else:
		pitch = FLESH_WINDUP_LEAN * flesh_phase.windup_progress()
		aim = _flesh_aim_now()
		action = &"windup"
	if visual_binding != null:
		# ACTOR PRESENTATION: the custom visual's own attack animation; the
		# procedural lean only when the appearance keeps it.
		visual_binding.set_action(action)
		if not visual_binding.procedural_pose:
			pitch = 0.0
	_attack_facing = aim
	root.rotation = Vector3(_melee_pose_base.x + pitch, atan2(-aim.x, -aim.z), _melee_pose_base.z)


func _restore_melee_pose() -> void:
	# Gives back the OWNED part of the pose (pitch and roll of visual_root)
	# exactly once. Yaw is left alone (the variant's own facing, e.g. the
	# Scarab's turn with its weave, takes it back on its next move); scale
	# (death squash) and material (hit flash) are never touched here.
	if not _melee_posed:
		return
	_melee_posed = false
	if visual_binding != null:
		visual_binding.set_action(&"")
	var root := visual_root
	if root == null or not is_instance_valid(root):
		return
	root.rotation = Vector3(_melee_pose_base.x, root.rotation.y, _melee_pose_base.z)


func melee_snapshot() -> Dictionary:
	# Diagnostics (tests, inspector; a new dictionary per call).
	return {"enabled": melee != null, "bound": _melee_bound, "uses": uses_melee_attacks(),
		"phase": melee_phase.phase if melee_phase != null else -1,
		"profile": StringName(melee.get(&"profile")) if melee != null else &"",
		"flight": melee_context.flight_id if melee_context != null else 0, "starts": melee_starts,
		"refusals": melee_refusals, "los_blocked": melee_los_blocked, "cancels": melee_cancels,
		"strikes": melee_strikes, "hits_accepted": melee_hits_accepted, "windup_cues": melee_windup_cues,
		"strike_cues": melee_strike_cues, "frozen_steps": melee_frozen_steps, "advances": melee_advances,
		"start_distance": _melee_start_distance,
		"clock": melee_phase.snapshot() if melee_phase != null else {},
		"combo": melee_combo.snapshot() if melee_combo != null else {}}


# ----------------------------------------------------- walker flesh throw --
# See the header section WALKER FLESH THROW. Everything below is a no-op for an
# enemy without a FleshThrowAttack module (flesh_phase stays null).

func bind_flesh_projectiles(service: Node) -> void:
	# CombatController.track_enemy, BEFORE the body enters the tree. Every
	# tracked enemy is offered the flesh pool; only a flesh module uses it.
	flesh_service = service
	_flesh_bound = service != null


func uses_flesh_throw() -> bool:
	# A flesh module AND a bound pool (bound stays true when the pool is later
	# closed or freed: that is CLOSED, never the never-bound fallback).
	return flesh != null and _flesh_bound


func _setup_flesh() -> void:
	var source: Resource = definition.flesh_throw if definition != null else null
	if source == null or source.get_script() != FleshAttackData:
		return
	flesh = source.call(&"sanitized")
	flesh_phase = MeleePhaseModel.new()
	flesh_blockade = FleshBlockadeModel.new()
	flesh_ai = FleshAIContextModel.new(_melee_seed())
	_sync_flesh_models()


func _sync_flesh_models() -> void:
	# Clock and evidence thresholds from THIS actor's own module copy (a test
	# or a future modifier may edit the copy; the shared resource never changes).
	var stagger := FLESH_RETRY_STAGGER * float(posmod(_melee_seed(), 4))
	flesh_phase.configure(float(flesh.get(&"warning_seconds")), float(flesh.get(&"cooldown_seconds")),
		float(flesh.get(&"retry_seconds")) + stagger)
	flesh_blockade.configure(float(flesh.get(&"min_blocked_seconds")), float(flesh.get(&"max_progress_ratio")),
		float(flesh.get(&"min_intent_speed")), float(flesh.get(&"rest_gap_seconds")))


func _flesh_service_state() -> int:
	# The same four states as the melee service (MELEE_SERVICE_*).
	if not _flesh_bound:
		return MELEE_SERVICE_NONE
	if flesh_service == null or not is_instance_valid(flesh_service) or bool(flesh_service.get(&"closed")):
		return MELEE_SERVICE_CLOSED
	if bool(flesh_service.is_live()):
		return MELEE_SERVICE_LIVE
	return MELEE_SERVICE_FROZEN


func _flesh_velocity(delta: float, to_player: Vector3, desired: Vector3, state: int) -> Vector3:
	# Called once per physics step of a BOUND flesh actor with the state read at
	# the top of the step (see NOT LIVE / CLOCK AND ARBITRATION).
	if state == MELEE_SERVICE_CLOSED:
		# A closed (or freed) pool is no fallback: a running windup ends now, no
		# clock advances, the evidence is dropped, no voluntary motion.
		if flesh_phase.is_winding_up():
			_end_flesh(false)
		flesh_blockade.reset(FleshBlockadeModel.REASON_CONTEXT)
		return Vector3.ZERO
	if state != MELEE_SERVICE_LIVE:
		# FROZEN (pause, modal, travel, secured): a windup holds; no clock, no
		# start, no evidence (none survives a context change), no motion.
		flesh_frozen_steps += 1
		flesh_blockade.reset(FleshBlockadeModel.REASON_CONTEXT)
		return Vector3.ZERO
	if is_queued_for_deletion():
		# A body queued for deletion is no attacker any more.
		if flesh_phase.is_winding_up():
			_end_flesh(false)
		return desired
	var frame := Engine.get_physics_frames()
	if frame != _flesh_frame:
		_flesh_frame = frame
		_tick_flesh(delta, to_player)
	return Vector3.ZERO if flesh_phase.is_winding_up() else desired


func _tick_flesh(delta: float, to_player: Vector3) -> void:
	# The ONE active advance of this frame (clock, age, continuous screen time)
	# and its consequences for a running windup. Starts happen post-move.
	flesh_ai.advance_active(delta, _flesh_on_screen(to_player))
	var due := flesh_phase.advance(delta)
	flesh_advances += 1
	if not flesh_phase.is_winding_up():
		return
	if due:
		_fire_flesh()
		return
	var flight := flesh_flight()
	if not _show_flesh_warning():
		_cancel_flesh_flight(flight)


func _flesh_on_screen(to_player: Vector3) -> bool:
	# The body's centre projects inside the viewport (screen_margin px from the
	# edge) in front of the camera. Only computed near the player (see COST).
	if flesh_screen_override >= 0:
		return flesh_screen_override == 1
	var reach := float(flesh.get(&"max_range")) + FLESH_SCREEN_MARGIN
	if Vector2(to_player.x, to_player.z).length_squared() > reach * reach or not is_inside_tree():
		return false
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_inside_tree():
		return false
	var point := global_position + Vector3.UP * 0.9
	if camera.is_position_behind(point):
		return false
	var rect := get_viewport().get_visible_rect().grow(-float(flesh.get(&"screen_margin")))
	return rect.has_point(camera.unproject_position(point))


func _flesh_after_move(delta: float, intended: Vector3, impulse: Vector3, before: Vector3, resolved: bool,
		terrain_owned: bool) -> void:
	# LIVE steps only, after _after_move (see SAMPLING / REST GAPS / START).
	if is_dead or flesh_phase == null or is_queued_for_deletion():
		return
	if flesh_phase.is_winding_up():
		# An attack phase is never "stuck": no evidence; the warning follows the
		# REAL post-move body (placement only).
		flesh_blockade.reset(FleshBlockadeModel.REASON_PHASE)
		_follow_flesh_warning()
		return
	if melee_phase != null and melee_phase.is_committed():
		flesh_blockade.reset(FleshBlockadeModel.REASON_PHASE)
		return
	if player == null or not is_instance_valid(player):
		flesh_blockade.reset(FleshBlockadeModel.REASON_CONTEXT)
		return
	var to_target := player.global_position - global_position
	to_target.y = 0.0
	var reach := float(flesh.get(&"max_range")) + FLESH_SAMPLE_MARGIN
	if to_target.length_squared() > reach * reach:
		# Bounded cost: far bodies never read contacts (and keep no evidence).
		flesh_blockade.reset(FleshBlockadeModel.REASON_RANGE)
		return
	if resolved:
		_sample_flesh_blockade(delta, intended, impulse, before, terrain_owned)
	else:
		_bridge_flesh_blockade(delta, to_target)
	if flesh_blockade.is_jammed() and flesh_phase.can_start():
		_try_begin_flesh(to_target)


func _sample_flesh_blockade(delta: float, intended: Vector3, impulse: Vector3, before: Vector3, terrain_owned: bool) -> void:
	# ONE real resolved step (see SAMPLING). Never casts; reads at most
	# BODY.MAX_SLIDE_SCAN contacts and only for a stalled body.
	flesh_samples += 1
	var model := flesh_blockade
	if Vector2(impulse.x, impulse.z).length_squared() > 0.0001:
		model.reset(FleshBlockadeModel.REASON_IMPULSE)
		return
	if not is_on_floor() or not _body_release.is_empty() or not is_body_active():
		model.reset(FleshBlockadeModel.REASON_CONTEXT)
		return
	if terrain_owned or is_terrain_detouring():
		model.reset(FleshBlockadeModel.REASON_WORLD)
		return
	var intent_speed := Vector2(intended.x, intended.z).length()
	var direction := FleshBlockadeModel.flat_unit(intended)
	var requested := intent_speed * delta
	var progress := FleshBlockadeModel.progress_along(global_position - before, direction)
	var world_blocked := false
	var player_contact := false
	model.begin_sample()
	if is_on_wall() and intent_speed >= model.min_intent_speed and progress < model.progress_ratio * requested:
		flesh_contact_reads += 1
		for index in range(mini(get_slide_collision_count(), BODY.MAX_SLIDE_SCAN)):
			var contact := get_slide_collision(index)
			var normal := contact.get_normal()
			if absf(normal.y) >= 0.5:
				continue
			var other := contact.get_collider() as Node3D
			if other == null or other == self:
				continue
			if other == player:
				player_contact = true
				continue
			if other.has_method(&"is_body_active"):
				# An enemy body: a UNIT blocker only while alive, solid and pressing;
				# a phasing / dead / queued body is neutral (never world, never unit).
				if _is_flesh_unit_blocker(other) and FleshBlockadeModel.pressing(normal, direction):
					model.offer_blocker(other.get_instance_id(), other.global_position)
				continue
			if FleshBlockadeModel.pressing(normal, direction):
				world_blocked = true
	model.commit(delta, intent_speed, requested, progress, world_blocked, player_contact, global_position,
		player.get_instance_id(), player.global_position)


func _is_flesh_unit_blocker(other: Node3D) -> bool:
	return is_instance_valid(other) and other.is_inside_tree() and not other.is_queued_for_deletion() \
		and other.get(&"is_dead") != true and bool(other.call(&"is_body_active"))


func _bridge_flesh_blockade(delta: float, to_target: Vector3) -> void:
	# ONE crowd-rested step (see REST GAPS): no slide contact is read; stored
	# blocker ids and positions, our own position and the heading are
	# revalidated cheaply (at most MAX_BLOCKERS id lookups).
	flesh_rest_steps += 1
	var model := flesh_blockade
	var valid := model.has_evidence and model.last_position.is_finite() \
		and global_position.distance_to(model.last_position) <= CROWD_REST_WAKE_DRIFT \
		and FleshBlockadeModel.flat_unit(to_target).dot(model.heading) >= FleshBlockadeModel.HEADING_DOT
	if valid:
		for index in range(model.blocker_count):
			var blocker := instance_from_id(model.stored_blocker_id(index)) as Node3D
			if blocker == null or not _is_flesh_unit_blocker(blocker) \
					or blocker.global_position.distance_to(model.stored_blocker_spot(index)) > CROWD_REST_BLOCKER_DRIFT:
				valid = false
				break
	model.bridge(delta, valid)


func _try_begin_flesh(to_target: Vector3) -> void:
	# See START. Cheap gates first, then the pool's non-reserving capacity
	# query, ONE budgeted world ray, the reservation and the clock.
	if player == null or not is_instance_valid(player) or not is_body_present() or is_queued_for_deletion() \
			or not is_on_floor():
		return
	if melee_phase != null and melee_phase.is_committed():
		return
	var distance := Vector2(to_target.x, to_target.z).length()
	if distance < float(flesh.get(&"min_range")) or distance > float(flesh.get(&"max_range")):
		return
	if absf(player.global_position.y - global_position.y) > float(flesh.get(&"max_vertical_gap")):
		return
	if flesh_ai.active_age < float(flesh.get(&"min_age_seconds")) \
			or flesh_ai.visible_time < float(flesh.get(&"min_visible_seconds")):
		return
	# The clock durations come from the CURRENT private copy (before any query).
	_sync_flesh_models()
	if flesh_service == null or not is_instance_valid(flesh_service) \
			or not bool(flesh_service.call(&"has_warning_capacity")):
		flesh_refusals += 1
		flesh_phase.refuse()
		return
	var lift := Vector3.UP * float(flesh.get(&"shot_height"))
	var line := int(flesh_service.call(&"start_line_clear", global_position + lift, player.global_position + lift))
	if line != 1:
		if line == 0:
			flesh_los_blocked += 1
		else:
			flesh_refusals += 1
		flesh_phase.refuse()
		return
	# PLAYER HIT PROFILE (player health): frozen at the warning start, handed to the
	# launch; the flying ball keeps exactly this profile.
	var context := MeleeAttackContext.new(MeleeAttackContext.TEAM_ENEMY, get_instance_id(), flesh_starts + 1,
		DamageSource.NONE, bool(flesh.get(&"infects")), bool(flesh.get(&"interceptable")), &"",
		StringName(flesh.get(&"attack_key")), null, float(flesh.get(&"hp_damage")))
	if not bool(flesh_service.call(&"try_begin_warning", self, context.flight_id)):
		flesh_refusals += 1
		flesh_phase.refuse()
		return
	if not flesh_phase.try_start():
		# Unreachable after can_start(); never keep a reservation without a windup.
		flesh_service.call(&"end_warning", self)
		return
	_flesh_context = context
	# FIXED target: the player's ground point NOW (never updated afterwards).
	_flesh_target = player.global_position
	var fallback := _flesh_aim if _flesh_aim != Vector3.ZERO else MeleeComboModel.seeded_direction(_melee_seed())
	_flesh_aim = MeleeComboModel.flat_unit(to_target, fallback)
	flesh_starts += 1
	# The jam that caused this throw is consumed (a new one must be proved).
	flesh_blockade.reset(FleshBlockadeModel.REASON_FIRED)
	notify_locomotion_intent_changed()
	if not _show_flesh_warning():
		# Not shown (or ended inside a callback): no throw, no cue. Only THIS
		# flight is cancelled; a newer one a callback started keeps running.
		_cancel_flesh_flight(context.flight_id)
		return
	flesh_warning_cues += 1
	_play_melee_sound(StringName(flesh.get(&"warning_sound")))
	refresh_base_emission()


func _flesh_aim_now() -> Vector3:
	# The flat direction from the body's CURRENT position to the FIXED target
	# (the start aim when the target lies right under the body).
	if not _flesh_target.is_finite():
		return _flesh_aim
	var flat_offset := Vector3(_flesh_target.x - global_position.x, 0.0, _flesh_target.z - global_position.z)
	return flat_offset.normalized() if flat_offset.length_squared() > 0.0001 else _flesh_aim


func _flesh_charge_point(aim: Vector3) -> Vector3:
	return global_position + Vector3.UP * (float(flesh.get(&"shot_height")) + FLESH_CHARGE_LIFT) \
		+ aim * (get_body_radius() * 0.95)


func _flesh_warning_active() -> bool:
	return is_flesh_warning_running(flesh_flight())


func _show_flesh_warning() -> bool:
	# Places and reveals the pooled warning set for THIS windup step (the pool
	# revalidates after each part). false = no longer shown: no throw.
	if _flesh_context == null or flesh_service == null or not is_instance_valid(flesh_service):
		return false
	if not _flesh_warning_active():
		return false
	var aim := _flesh_aim_now()
	return bool(flesh_service.call(&"show_warning", self, _flesh_context.flight_id, _flesh_charge_point(aim), aim,
		_flesh_target, flesh_phase.windup_progress(), get_body_radius()))


func _follow_flesh_warning() -> void:
	# POST-MOVE placement of a shown warning (no clock, cue, reveal or slot).
	if _flesh_context == null or is_dead or flesh_service == null or not is_instance_valid(flesh_service):
		return
	var flight := _flesh_context.flight_id
	if not is_flesh_warning_running(flight):
		return
	var aim := _flesh_aim_now()
	if not bool(flesh_service.call(&"follow_warning", self, flight, _flesh_charge_point(aim), aim, _flesh_target,
			flesh_phase.windup_progress(), get_body_radius())):
		_cancel_flesh_flight(flight)


func _fire_flesh() -> void:
	# The FIRE event claimed by this frame's advance (see FIRE).
	if not flesh_phase.is_winding_up():
		return
	if is_dead or is_queued_for_deletion():
		_end_flesh(false)
		return
	var context := _flesh_context
	var target := _flesh_target
	var aim := _flesh_aim_now()
	var body_point := global_position + Vector3.UP * float(flesh.get(&"shot_height"))
	var spawn_point := body_point + aim * (get_body_radius() + float(flesh.get(&"radius")) + FLESH_SPAWN_CLEARANCE)
	# FINISH FIRST: the cooldown starts and the running state is gone before
	# the pool (and every callback inside it) runs.
	var finished := flesh_phase.finish()
	_flesh_context = null
	_flesh_target = Vector3.INF
	var fired := finished and context != null and target.is_finite() and flesh_service != null \
		and is_instance_valid(flesh_service) \
		and bool(flesh_service.call(&"launch", self, body_point, spawn_point, target, flesh, context))
	# CALLBACK BOUNDARY: the launch hides / reveals pooled parts, so listeners
	# (a travel clear, a close) may have run. The pool refuses a launch of a
	# dropped epoch itself (fired = false, nothing flies). A NEWER warning a
	# callback armed meanwhile owns the set and the pose: this stale tail
	# leaves both alone.
	var rearmed := flesh_flight() != 0
	if fired:
		flesh_launches += 1
		flesh_fire_cues += 1
		_play_melee_sound(StringName(flesh.get(&"fire_sound")))
	elif finished:
		flesh_cancels += 1
	if not rearmed:
		_release_flesh_warning()
		_restore_melee_pose()
	if not is_dead:
		notify_locomotion_intent_changed()
		refresh_base_emission()


func _end_flesh(fired: bool) -> void:
	# A synchronous, idempotent end of a running windup (death, closed pool,
	# travel / close, queued body, failed show): ONE cooldown (finish() is
	# idempotent), the reservation and pooled art released, evidence dropped,
	# the owned pose reset NOW.
	if flesh_phase == null:
		return
	var ended := flesh_phase.finish()
	if ended and not fired:
		flesh_cancels += 1
	_flesh_context = null
	_flesh_target = Vector3.INF
	_release_flesh_warning()
	if ended:
		flesh_blockade.reset(FleshBlockadeModel.REASON_PHASE)
		if melee_phase == null or not melee_phase.is_committed():
			_restore_melee_pose()
		if not is_dead:
			notify_locomotion_intent_changed()
			refresh_base_emission()


func _release_flesh_warning() -> void:
	# Idempotent: the pool's end_warning returns false for a holder it no
	# longer knows (and hides nothing more).
	if flesh_service != null and is_instance_valid(flesh_service):
		flesh_service.call(&"end_warning", self)


func _cancel_flesh_flight(flight: int) -> void:
	# The cancel of a caller that validated flight `flight`: a callback may
	# already have ended it AND started a newer one, which is left alone.
	var current := flesh_flight()
	if current != 0 and current != flight:
		return
	_end_flesh(false)


func flesh_flight() -> int:
	# The flight id of the running warning's frozen context (0 = none).
	return _flesh_context.flight_id if _flesh_context != null else 0


func is_flesh_warning_running(flight: int) -> bool:
	# The pool's revalidation: THIS warning is in its windup (a dead or queued
	# body runs nothing any more).
	return not is_dead and not is_queued_for_deletion() and flesh_phase != null and _flesh_context != null \
		and _flesh_context.flight_id == flight and flesh_phase.is_winding_up()


func cancel_flesh_warning() -> void:
	# The pool's travel clear / close: a running warning ends NOW (no throw,
	# cooldown started); otherwise only the (idempotent) release. Never throws.
	if flesh_phase == null:
		return
	if flesh_phase.is_winding_up():
		_end_flesh(false)
	else:
		_release_flesh_warning()
	flesh_blockade.reset(FleshBlockadeModel.REASON_CONTEXT)


func flesh_target() -> Vector3:
	# Diagnostics: the FIXED ground point of the running warning (INF: none).
	return _flesh_target


func flesh_snapshot() -> Dictionary:
	# Diagnostics (tests, inspector; a new dictionary per call, never read by
	# the AI).
	var service := MELEE_SERVICE_NONE
	if flesh_phase != null:
		service = _flesh_service_state()
	return {"enabled": flesh != null, "bound": _flesh_bound, "uses": uses_flesh_throw(), "service": service,
		"phase": flesh_phase.phase if flesh_phase != null else -1,
		"blocked_active_seconds": flesh_blockade.blocked_seconds if flesh_blockade != null else 0.0,
		"jammed": flesh_blockade.is_jammed() if flesh_blockade != null else false,
		"samples": flesh_samples, "contact_reads": flesh_contact_reads, "rest_steps": flesh_rest_steps,
		"starts": flesh_starts, "launches": flesh_launches, "cancels": flesh_cancels, "refusals": flesh_refusals,
		"los_blocked": flesh_los_blocked, "warning_cues": flesh_warning_cues, "fire_cues": flesh_fire_cues,
		"frozen_steps": flesh_frozen_steps, "advances": flesh_advances, "flight": flesh_flight(),
		"target": _flesh_target, "aim": _flesh_aim,
		"age": flesh_ai.active_age if flesh_ai != null else 0.0,
		"visible_time": flesh_ai.visible_time if flesh_ai != null else 0.0,
		"clock": flesh_phase.snapshot() if flesh_phase != null else {},
		"blockade": flesh_blockade.snapshot() if flesh_blockade != null else {}}


# ------------------------------------------------------- body collisions --

func is_grounded() -> bool:
	# Hook: is the body physically on the sand right now? Airborne, buried
	# and emerging/burrowed phases return false (variants override).
	return true


func is_body_present() -> bool:
	# Alive and grounded: blocks the player and is blocked by it.
	return not is_dead and is_grounded()


func _passes_enemy_bodies() -> bool:
	# Hook: true during a COMMITTED motion that must follow its telegraphed
	# lane through a crowd (Jackal and boss charges). Walls and the player
	# still stop it; other enemies neither block it nor are pushed by it.
	return false


func is_body_active() -> bool:
	# Solid in the crowd: blocks other enemies and is blocked by them.
	return is_body_present() and not _passes_enemy_bodies()


func is_hit_layer_enabled() -> bool:
	# Hook: whether bullet rays (layer value 4) see this capsule. Untargetable
	# phases keep it and are skipped through can_take_damage(); only a boss
	# underground removes it.
	return true


func accepts_body_shove() -> bool:
	# Hook: may a walking push (player or knocked neighbour) move this body
	# now? Committed attack phases refuse it so telegraphs stay honest.
	return is_body_active()


func get_body_radius() -> float:
	return definition.radius if definition != null else 0.45


func get_body_shove_resistance() -> float:
	return clampf(definition.body_shove_resistance, 0.0, 1.0) if definition != null else 0.5


func get_body_shove_max_speed() -> float:
	return clampf(definition.body_shove_max_speed, 0.0, BODY.MAX_SHOVE_SPEED) if definition != null else 3.5


func get_body_mass() -> float:
	return clampf(definition.body_mass, 0.1, 50.0) if definition != null else 1.0


func receive_body_shove(push: Vector3, _source: Node = null) -> float:
	# A walking body offers `push` (m/s). Resistance scales it, the data cap
	# bounds it, and the result is PENDING until this body's own next
	# move_and_slide, which moves it only if there is room. Returns the speed
	# accepted (0 = refused: dead, airborne, buried, attacking or immovable).
	# This is never knockback: no damage, bleed, stagger or proc follows.
	if is_dead or not accepts_body_shove():
		return 0.0
	push.y = 0.0
	var speed := push.length()
	if not is_finite(speed) or speed < 0.0001:
		return 0.0
	var resistance := get_body_shove_resistance()
	var cap := get_body_shove_max_speed()
	if resistance >= 1.0 or cap <= 0.0:
		return 0.0
	var accepted := minf(speed * (1.0 - resistance), cap)
	body_shove_velocity = (body_shove_velocity + push / speed * accepted).limit_length(cap)
	body_shoves_received += 1
	# A pending shove is resolved by the very next step, never by a rest.
	wake_crowd_motion()
	return accepted


func _consume_body_shove() -> Vector3:
	var shove := body_shove_velocity
	body_shove_velocity = Vector3.ZERO
	if not accepts_body_shove():
		return Vector3.ZERO
	shove.y = 0.0
	return shove


func receive_charge_shove(direction: Vector3, distance: float, seconds: float) -> float:
	# CHARGE SHOVE (charge tracking): a charging Jackal / boss ran over THIS normal unit
	# (scripts/combat/charge_impacts.gd selects it once per charge). ONE brief
	# forward shove of up to `distance` metres spread evenly over `seconds` of
	# this body's own physics steps, attenuated by the EXISTING
	# body_shove_resistance (1 = immovable) and clipped by terrain because it
	# is resolved by this body's one move_and_slide like every shove. Refused
	# (0) for a dead / queued / leaving body, a boss and every phase that
	# refuses walking shoves (committed attacks, airborne, buried). A newer
	# charge shove REPLACES a running one (never stacks into a launch). It is
	# never knockback: no damage, stagger, proc, Heavy Impact or transfer to a
	# neighbour (only knockback_velocity is ever transferred), so a pushed
	# body never becomes a damage projectile. Returns the accepted distance.
	if is_dead or is_queued_for_deletion() or not is_inside_tree() or is_in_group(&"bosses"):
		return 0.0
	if not accepts_body_shove():
		return 0.0
	var flat := Vector3(direction.x, 0.0, direction.z)
	if not flat.is_finite() or flat.length_squared() < 0.0001 or not is_finite(distance) or not is_finite(seconds):
		return 0.0
	var span := clampf(seconds, CHARGE_SHOVE_MIN_SECONDS, CHARGE_SHOVE_MAX_SECONDS)
	var accepted := clampf(distance, 0.0, CHARGE_SHOVE_MAX_DISTANCE) * (1.0 - get_body_shove_resistance())
	if accepted <= 0.0001:
		return 0.0
	_charge_shove_velocity = flat.normalized() * (accepted / span)
	_charge_shove_left = span
	charge_shoves_received += 1
	charge_shove_accepted += accepted
	# Resolved by the very next step, never by a crowd rest.
	wake_crowd_motion()
	return accepted


func _consume_charge_shove(delta: float) -> Vector3:
	# This step's share of a running charge shove (see receive_charge_shove):
	# exactly velocity x min(delta, time left) of displacement, so partial
	# steps and any physics rate add up to the accepted distance (when there
	# is room) and nothing is banked across a pause (no step = no share).
	if _charge_shove_left <= 0.0:
		return Vector3.ZERO
	if not is_finite(delta) or delta <= 0.0:
		return Vector3.ZERO
	if not accepts_body_shove():
		# A phase that refuses shoves ends the running one (never resumed later).
		_charge_shove_left = 0.0
		_charge_shove_velocity = Vector3.ZERO
		return Vector3.ZERO
	var used := minf(delta, _charge_shove_left)
	_charge_shove_left -= used
	var share := _charge_shove_velocity * (used / delta)
	if _charge_shove_left <= 0.0:
		_charge_shove_left = 0.0
		_charge_shove_velocity = Vector3.ZERO
	return share


func charge_shove_remaining() -> float:
	# Seconds of a running charge shove still ahead (diagnostics, tests).
	return _charge_shove_left


func receive_ultimate_pull(pull: Vector3) -> float:
	# See ULTIMATE PULL. Returns the accepted speed (0 = refused).
	if is_dead or is_in_group(&"bosses") or not accepts_body_shove():
		return 0.0
	pull.y = 0.0
	var speed := pull.length()
	if not is_finite(speed) or speed < 0.0001:
		return 0.0
	var accepted := minf(speed, MAX_ULTIMATE_PULL_SPEED)
	ultimate_pull_velocity = pull / speed * accepted
	ultimate_pulls_received += 1
	# Resolved by the very next step, never by a crowd rest.
	wake_crowd_motion()
	return accepted


func _consume_ultimate_pull() -> Vector3:
	var pull := ultimate_pull_velocity
	ultimate_pull_velocity = Vector3.ZERO
	if is_in_group(&"bosses") or not accepts_body_shove():
		return Vector3.ZERO
	pull.y = 0.0
	return pull


func _transfer_knockback_contacts(knock: Vector3) -> void:
	# A weapon-knocked enemy that bumps into other enemies offers each of
	# at most MAX_KNOCKBACK_CONTACTS a small, capped BODY shove (never
	# knockback). Neighbours only accept it through their own resistance and
	# room; they never pass it on. Cheap: only its own slide contacts.
	var planar := Vector3(knock.x, 0.0, knock.z)
	if planar.length() < BODY.KNOCKBACK_TRANSFER_MIN_SPEED:
		return
	var count := mini(get_slide_collision_count(), BODY.MAX_SLIDE_SCAN)
	var handled := 0
	for index in range(count):
		if handled >= BODY.MAX_KNOCKBACK_CONTACTS:
			break
		var collision := get_slide_collision(index)
		var other := collision.get_collider() as Node
		if other == null or other == self or other == player or not other.has_method("receive_body_shove"):
			continue
		var normal := BODY.flat_direction(collision.get_normal())
		if normal == Vector3.ZERO:
			continue
		var into := -planar.dot(normal)
		if into <= 0.0:
			continue
		handled += 1
		if _impact_context != null:
			_try_impact(other, collision.get_position(), planar)
		var offer := minf(into * BODY.KNOCKBACK_TRANSFER_FRACTION, BODY.KNOCKBACK_TRANSFER_MAX_SPEED) \
			* BODY.mass_factor(get_body_mass(), float(other.get_body_mass()))
		if float(other.receive_body_shove(-normal * offer, self)) > 0.0:
			knockback_transfers += 1


# ---------------------------------------------------------- heavy impact --

func arm_impact(context: ImpactContext) -> bool:
	# Called by a pellet right after it knocked this SURVIVOR back. Only real,
	# accepted knockback arms (a telegraphing boss or an untargetable phase
	# refuses knockback and therefore stays unarmed). A newer trigger's
	# context replaces an older one; one source procs once per trigger.
	if context == null or is_dead or not can_take_damage():
		return false
	if knockback_velocity.length() < BODY.KNOCKBACK_TRANSFER_MIN_SPEED:
		return false
	if not context.can_arm(get_instance_id()):
		return false
	# Several pellets of a close salvo may strike this survivor during
	# one step. The pending impact belongs to the trigger only once.
	if _impact_context == context:
		return true
	_impact_context = context
	impact_arms += 1
	return true


func is_impact_armed() -> bool:
	return _impact_context != null


func _try_impact(other: Node, contact: Vector3 = Vector3.INF, push: Vector3 = Vector3.ZERO) -> void:
	# `other` is a slide contact this knocked body pressed into (a wall or the
	# player never reaches here). Eligible: a live, damageable enemy body.
	# `contact` / `push` (the slide contact point and this body's knock) are
	# only handed to the context's presentation notice below.
	if not other.has_method("take_attributed_hit") or not other.has_method("can_take_damage"):
		return
	if bool(other.get("is_dead")) or not bool(other.call("can_take_damage")):
		return
	var context := _impact_context
	var result := context.claim(get_instance_id(), other.get_instance_id())
	if result == ImpactContext.CLAIM_TARGET_USED or result == ImpactContext.CLAIM_SELF:
		# Not eligible for THIS trigger; a later contact may still be.
		return
	_impact_context = null
	if result != ImpactContext.CLAIM_OK:
		return
	impact_procs_dealt += 1
	# The floor point of this collision, captured BEFORE the damage (a kill may
	# free nothing yet, but the value must not depend on what happens next).
	var spot := contact
	if not spot.is_finite():
		var other_body := other as Node3D
		spot = (global_position + other_body.global_position) * 0.5 if other_body != null else global_position
	spot.y = global_position.y
	# Flat damage only: no knockback, bleed, crit or proc of any kind.
	other.call("take_attributed_hit", context.damage, DamageSource.IMPACT)
	# Presentation only, AFTER the damage and the ordinary kill pipeline it may
	# have run (ImpactContext PRESENTATION): a styled context draws its puff.
	context.note_collision(spot, push)


func _update_body_collision(delta: float) -> void:
	# One physics-step entry point for every variant (see BODY COLLISIONS).
	var present := is_body_present()
	if present and not _body_present_last:
		# Became solid (spawned, landed, surfaced, risen): never pop a player
		# standing inside us; phase through them until separated.
		_release_player_overlap()
	elif not present and _body_present_last:
		_body_release.clear()
	_body_present_last = present
	if not _body_release.is_empty():
		_body_release.update(self, get_body_radius(), delta)
	_apply_body_collision(present)


func _release_player_overlap() -> void:
	if not is_instance_valid(player) or not (player is CollisionObject3D) or not player.is_inside_tree():
		return
	var reach := get_body_radius() + BODY.body_radius_of(player) - BODY.OverlapRelease.SEPARATION_TOLERANCE
	if BODY.planar_distance(global_position, player.global_position) < reach:
		_body_release.add(self, player as CollisionObject3D)


func _refresh_body_collision() -> void:
	_apply_body_collision(is_body_present())


func _apply_body_collision(present: bool) -> void:
	# Layer/mask bits from the hooks; written only when they change.
	if is_dead:
		return
	var solid := present and not _passes_enemy_bodies()
	var layer := 0
	if is_hit_layer_enabled():
		layer |= BODY.ENEMY_HIT
	if present:
		layer |= BODY.ENEMY_PRESENT
	if solid:
		layer |= BODY.ENEMY_BODY
	var mask := BODY.WORLD
	if solid:
		mask |= BODY.ENEMY_BODY
	if present and _collides_with_player_now():
		mask |= BODY.PLAYER
	if collision_layer != layer:
		collision_layer = layer
	if collision_mask != mask:
		collision_mask = mask


func _collides_with_player_now() -> bool:
	# Sand Step (dash + grace) phases through every enemy body: during contact
	# protection this body ignores the player (and the player ignores layer
	# ENEMY_PRESENT), so the zombie is neither shoved along by the dash nor left
	# blocking. ContactArea still monitors the player throughout. Hit
	# immunity is NOT contact protection: an immune player still bumps.
	if not is_instance_valid(player):
		return false
	if player.has_method(&"is_contact_protected") and player.is_contact_protected():
		return false
	# An Ultimate cutting dash also phases through bodies (WITHOUT contact
	# protection: ContactArea contacts are judged as when walking).
	if player.has_method(&"phases_enemy_bodies") and bool(player.phases_enemy_bodies()):
		return false
	return true


func get_body_release_count() -> int:
	return _body_release.size()


func _update_player_collision() -> void:
	# Older name, kept for existing callers: the bits now follow every hook.
	_refresh_body_collision()


func _exit_tree() -> void:
	# Despawn, cap replacement, area clean-up and teardown: drop temporary
	# exceptions while both RIDs are still valid. Variants call super().
	# An armed Heavy Impact never survives leaving the arena.
	_body_release.clear()
	_impact_context = null
	# Charge tracking: a leaving body never carries a charge shove into another area.
	_charge_shove_velocity = Vector3.ZERO
	_charge_shove_left = 0.0
	if _terrain != null:
		_terrain.release()
	# ENEMY MELEE: a leaving body never keeps a slot, a warning or a strike.
	if melee_phase != null:
		if melee_phase.abort():
			melee_cancels += 1
		_end_melee_combo()
		_restore_melee_pose()
	# WALKER FLESH THROW: a leaving body keeps no warning, reservation or
	# evidence; a running windup is dropped WITHOUT a cooldown (abort).
	if flesh_phase != null:
		if flesh_phase.abort():
			flesh_cancels += 1
		_flesh_context = null
		_flesh_target = Vector3.INF
		_release_flesh_warning()
		flesh_blockade.reset(FleshBlockadeModel.REASON_CONTEXT)
		_restore_melee_pose()


func can_take_damage() -> bool:
	# Physics queries may still see a body during the same step it died.
	# Projectiles use this immediate guard to skip it without wasting a shot.
	return not is_dead


func get_health_fraction() -> float:
	# 1.0 = untouched, 0.0 = dead. AttackPayload uses this for Execution.
	return clampf(health / maxf(max_health, 0.001), 0.0, 1.0)


func apply_knockback(direction: Vector3, strength: float) -> void:
	# A dead enemy only plays its existing flash. Ignore pushes then, and
	# keep impulses horizontal so they cannot launch capsules off the floor.
	# EnemyDefinition.knockback_resistance reduces the impulse only when
	# nonzero: 0 keeps the full push, while 0.85 keeps just 15 percent.
	# The impulse REPLACES the previous one instead of adding to it, so
	# eleven pellets landing together push no further than a single pellet.
	if not can_take_damage():
		return
	direction.y = 0.0
	if direction.length_squared() < 0.0001:
		return
	var resistance := clampf(definition.knockback_resistance, 0.0, 0.95)
	knockback_velocity = direction.normalized() * clampf(strength * (1.0 - resistance), 0.0, 12.0)
	# Knockback is resolved by the very next step (CROWD MOTION REST).
	wake_crowd_motion()


func is_touching_player() -> bool:
	# True while this live enemy's contact area overlaps the player. The
	# contact judge asks this every physics step while the player can
	# be hit (and right when Sand Step protection ends): an enemy that keeps
	# overlapping counts again after the hit immunity, because body_entered
	# would not fire a second time for it.
	if is_dead or not is_instance_valid(player):
		return false
	var area := _contact_area if _contact_area != null else get_node_or_null(^"ContactArea") as Area3D
	return area != null and area.overlaps_body(player)


func take_hit(damage: float = 100.0, from_bleed: bool = false) -> bool:
	# Returns true only when THIS hit killed the enemy. Callers use that to
	# skip knockback/bleed on corpses. Reject invalid damage rather than
	# healing or producing a false hit. The default (one legacy point in the
	# x100 enemy-health unit: 100, a base Walker's health) also keeps simple take_hit()
	# calls useful in editor tests.
	# HIT TRANSACTION (combat targeting, see header): the staged kind / provenance
	# belong to THIS depth only; a direct call (nothing staged for it) is
	# unattributed (NONE, legacy bridge) exactly as before.
	_hit_depth += 1
	var staged := _staged_depth == _hit_depth
	var cause := _incoming_cause if staged else DamageSource.NONE
	var provenance: HitProvenance = _incoming_provenance if staged else null
	# Weapon death presentation: the visual hint belongs to the SAME staged depth (a direct
	# take_hit nested inside a decorated one carries none).
	var visual: DeathVisualHint = _incoming_visual if staged else null
	var killed := _resolve_hit(damage, from_bleed, cause, provenance, visual)
	_hit_depth -= 1
	return killed


func _resolve_hit(damage: float, from_bleed: bool, cause: int, provenance: HitProvenance,
		visual: DeathVisualHint = null) -> bool:
	# The unchanged body of take_hit(), reading the transaction's own kind.
	if is_dead or not can_take_damage() or not (damage > 0.0) or not is_finite(damage):
		return false
	health = maxf(0.0, health - damage)
	# ACCEPTED: only now may the last accepted hit change (see header). A
	# legacy / unattributed hit records the explicit legacy bridge.
	var accepted_hit: HitProvenance = provenance if provenance != null else (HitProvenance.legacy(cause) as HitProvenance)
	_last_accepted_hit = accepted_hit
	# WEAPON DEATH VISUAL ATTRIBUTION (see WEAPON DEATH PRESENTATION): EVERY accepted
	# hit replaces it; only a frozen hint of THIS transaction's kind is kept.
	var accepted_visual: DeathVisualHint = visual if DeathVisualHint.matches(visual, cause) else null
	_last_accepted_visual = accepted_visual
	# ASSIST CLOCK (enemy interactions, see header): ONLY an accepted positive hit of an
	# HONEST player-owned source stamps the active clock: a migrated player
	# attack with a known id, or the explicit legacy player family (melee,
	# bleed, secondary skills, passives, Ultimates). Enemy / environment /
	# chain damage, unknown and legacy NONE hits never refresh it.
	if _interaction_clock != null and (accepted_hit.is_player_source() or accepted_hit.legacy_player_family):
		_player_hit_step = int(_interaction_clock.call(&"active_step"))
	if provenance != null:
		provenance_hits_accepted += 1
	var burn_tick := from_bleed and cause == DamageSource.ULTIMATE_BURN
	if burn_tick:
		burn_damage_taken += damage
	elif from_bleed:
		bleed_damage_taken += damage
	else:
		# A weapon hit is nearby combat: resolve motion on the next step.
		wake_crowd_motion()
	if health > DEATH_EPSILON:
		if from_bleed:
			# A dark red pulse only. Periodic bleed ticks are SILENT (Character
			# Skill Audio): the audible Bleeding Edge feedback is the
			# application cue (CombatController, bleed_rend), never a tick.
			# A Dragon Breath burn tick pulses orange instead (also silent).
			_play_hit_feedback(false, BURN_FLASH if burn_tick else BLEED_FLASH)
			return false
		if DamageSource.is_quiet_field(cause):
			# A Gravity Core tick (DamageSource.ULTIMATE_FIELD): the damage is a
			# full ULTIMATE hit, but up to 16 pulled targets would flash white and
			# request their hit sound four times a second. The core's own art
			# shows the effect; this one source gives no per-target feedback.
			return false
		_play_hit_feedback(false)
		if DamageSource.is_quiet_hit(cause):
			# An equipped passive's cut (DamageSource.PASSIVE): the
			# flash stays, the passive's owner plays one shared, cooled-down cue.
			return false
		# Audible confirmation that a Tank absorbed the hit. Several pellets
		# landing in one frame are merged by GameAudio's per-group throttle.
		GameAudio.play_sfx(definition.hit_sound)
		return false
	health = 0.0
	# DAMAGE ATTRIBUTION: record the killing kind and, for a death that may
	# spread, the remaining PRIMARY bleed, BEFORE `defeated` fires.
	death_cause = cause
	# DEATH CONTEXT: frozen here, before any hook or signal (see header),
	# with THIS lethal hit's provenance (combat targeting; the local copy, so no
	# callback can swap it in between).
	_death_context = DeathContext.new(get_instance_id(), global_position if is_inside_tree() else position,
		death_cause, definition.id if definition != null else &"", accepted_hit, _assist_qualified_now(), accepted_visual)
	if DamageSource.may_spread_bleed(death_cause):
		death_bleed_residue = _primary_bleed_residue()
	bleed_stacks.clear()
	inherited_bleed.clear()
	_impact_context = null

	# Guard immediately, before listeners react and before animation ends.
	# Disable body collisions now so the corpse does not block more shots,
	# the player or other enemies (BODY COLLISIONS), and drop any pending
	# shove or temporary exception.
	is_dead = true
	velocity = Vector3.ZERO
	body_shove_velocity = Vector3.ZERO
	ultimate_pull_velocity = Vector3.ZERO
	_charge_shove_velocity = Vector3.ZERO
	_charge_shove_left = 0.0
	collision_layer = 0
	collision_mask = 0
	_body_present_last = false
	_body_release.clear()
	if _terrain != null:
		_terrain.release()
	# Monitoring changes must be deferred if physics is flushing queries.
	# Contact callbacks are also protected by is_dead in the meantime.
	$ContactArea.set_deferred("monitoring", false)
	# WEAPON DEATH PRESENTATION: chosen and admitted (or not) HERE, from
	# the frozen context and the ORIGINAL lethal scope fact, after is_dead, the
	# collision bits and the context but BEFORE the first reentrant cleanup
	# below (the melee warning's visibility_changed, the flesh art release,
	# _on_death) and before `defeated`. A callback in that cleanup therefore can
	# neither change the chosen profile (e.g. by flipping is_elite) nor revive
	# an effect after a run-epoch clear: a clear it performs removes the
	# already-admitted effect like any other. Presentation only (see header).
	_present_weapon_death()
	# ENEMY MELEE: a real death ends any attack now (no later span, slot and
	# warning released), before any variant hook or signal.
	if melee_phase != null:
		_cancel_melee()
	# WALKER FLESH THROW: an unfired warning NEVER fires after a death (its
	# reservation and pooled art are released now); a ball already flying
	# keeps flying (it only knows the frozen source id).
	if flesh_phase != null:
		_end_flesh(false)
	# Variant cleanup (the Jackal hides its lane and frees its attack slot).
	_on_death()
	# The is_dead guard above means each enemy requests its death sound once.
	# A shotgun kill of five Walkers is still limited by the death group cap.
	GameAudio.play_sfx(definition.death_sound)
	# The enemy itself travels with the signal: the arena reads its XP value
	# (dropped as a Mutation Shard here), its carrier flag and the position
	# where a cure may drop.
	defeated.emit(self)
	# A real death may leave a hazard (the Bloated Zombie's puddle). The
	# is_dead guard makes this exactly ONE request per enemy; HazardField
	# creates the node later, outside this physics/bullet callback. Its point
	# is the frozen death point (a `defeated` listener moving the corpse can
	# never move the puddle).
	if definition.death_hazard != null:
		hazard_requested.emit(definition.death_hazard, _death_context.position)
	# Short visual hit feedback before removal
	_play_hit_feedback(true)
	return true


func _on_death() -> void:
	# Hook (see BEHAVIOR AND BODY HOOKS). Runs once, right after is_dead.
	pass


func take_attributed_hit(damage: float, kind: int) -> bool:
	# take_hit() with an explicit DamageSource kind (see DAMAGE ATTRIBUTION).
	# Goes through the (possibly overridden) take_hit, so every phase rule of
	# a variant still decides. Bleed kinds are proc-free bleed damage.
	# A legacy producer: its accepted hit records the legacy bridge.
	return _staged_hit(damage, kind, null)


func take_attributed_visual_hit(damage: float, kind: int, visual: DeathVisualHint) -> bool:
	# Weapon death presentation: EXACTLY take_attributed_hit (the same legacy transaction, legacy
	# bridge, procs and rewards) plus a frozen presentation hint staged for the
	# same depth (the scythe swing, CombatController.perform_melee). The hint is
	# presentation metadata only and never names an identity (see
	# DeathVisualHint).
	return _staged_hit(damage, kind, null, visual)


func take_provenanced_hit(damage: float, provenance: HitProvenance, visual: DeathVisualHint = null) -> bool:
	# The provenanced receiver adapter (see HIT TRANSACTION AND PROVENANCE).
	# Refusals change nothing: no damage, no feedback, no last-hit update.
	# Weapon death presentation: `visual` (optional, a real bullet's frozen hint) is staged with
	# the provenance; a refused offer never reaches the staging.
	if provenance == null or not provenance.is_valid() or provenance.legacy_bridge \
			or not provenance.permits(CombatTeam.ENEMY, get_instance_id(), CombatTeam.EFFECT_DAMAGE):
		provenance_offers_refused += 1
		return false
	if provenance.source_team != CombatTeam.PLAYER and refuses_enemy_effects():
		# BOSS IMMUNITY (enemy interactions): a boss never takes damage from an enemy- or
		# environment-owned effect (another boss's, its own, a poison field),
		# whatever the effect's policy says. Refused like a policy refusal:
		# no damage, no feedback, no last-hit update.
		enemy_effects_refused += 1
		return false
	if is_queued_for_deletion():
		# A removal in progress is not a death (see header): refuse the offer
		# without damage or any metadata change. Never falls back to the
		# legacy path, so no death, notice, proc or reward can be manufactured.
		provenance_queued_refused += 1
		return false
	return _staged_hit(damage, provenance.damage_kind, provenance, visual)


func _staged_hit(damage: float, kind: int, provenance: HitProvenance, visual: DeathVisualHint = null) -> bool:
	# Stage the kind / provenance (and the weapon death visual hint) for exactly the
	# NEXT take_hit depth, run the (possibly overridden) take_hit, then RESTORE
	# what was staged before, so a nested call never resets an outer
	# transaction (see header).
	var saved_cause := _incoming_cause
	var saved_provenance := _incoming_provenance
	var saved_visual := _incoming_visual
	var saved_depth := _staged_depth
	_incoming_cause = kind
	_incoming_provenance = provenance
	_incoming_visual = visual
	_staged_depth = _hit_depth + 1
	# Periodic proc-free ticks (weapon bleed, Ultimate burns) are silent.
	var killed := take_hit(damage, DamageSource.is_periodic(kind))
	_incoming_cause = saved_cause
	_incoming_provenance = saved_provenance
	_incoming_visual = saved_visual
	_staged_depth = saved_depth
	return killed


func get_last_accepted_hit() -> HitProvenance:
	# The frozen provenance of the last ACCEPTED hit (null before the first).
	# A legacy / unattributed hit answers the HitProvenance.legacy bridge.
	return _last_accepted_hit


func get_death_context() -> DeathContext:
	# The frozen facts of this enemy's genuine death, or null (alive, or
	# removed without dying). Immutable; safe to keep after the node is gone.
	return _death_context


# --------------------------------------------- weapon death presentation --

func bind_weapon_death(sink: Callable) -> void:
	# CombatController.track_enemy, before add_child: the run renderer's
	# admission (WeaponDeathFx.admit). Never bound = always the fallback.
	_weapon_death_sink = sink


func get_last_accepted_visual() -> DeathVisualHint:
	# The frozen visual hint of the last ACCEPTED hit (null when that hit had
	# none). Diagnostics; the death reads its own frozen copy.
	return _last_accepted_visual


func weapon_death_body() -> bool:
	# The FROZEN scope fact (see WEAPON DEATH PRESENTATION): true ONLY for the
	# ordinary base Walker: definition id walker from the shipped walker.tres,
	# this base script itself (every specialist / boss is a variant script),
	# neither elite nor a rescue carrier, never a boss. Read once at the lethal
	# hit; Runner / Tank share this script but not the definition.
	if definition == null or definition.id != WeaponDeathProfiles.WALKER_ID \
			or definition.resource_path != WeaponDeathProfiles.WALKER_DEFINITION_PATH:
		return false
	var own_script := get_script() as Script
	if own_script == null or own_script.resource_path != WeaponDeathProfiles.BASE_ENEMY_SCRIPT_PATH:
		return false
	return not is_elite and not is_cure_carrier and not is_in_group(&"bosses")


func _present_weapon_death() -> void:
	# Called once from the lethal transaction (see WEAPON DEATH PRESENTATION).
	# The profile is chosen from the FROZEN context only; the request holds
	# plain values. A refused admission keeps the fallback squash.
	# ACTOR PRESENTATION: the death art was resolved and frozen when the
	# appearance was bound (_resolve_death_art); this reads two ints only and
	# calls nothing but the sink. The shipped built-in look keeps the
	# one-argument admission exactly.
	weapon_death_presented = false
	weapon_death_hides_body = false
	weapon_death_art = _death_art_mode
	# ZOMBIE VARIANTS: only an opt-in Runner variant with its registered
	# authored sheet widens the scope (false for every default body).
	var trial_runner := zombie_variant_index >= ZombieVariant.RUNNER_FIRST and zombie_variant_body()
	weapon_death_profile = WeaponDeathProfiles.select(_death_context, weapon_death_body(), trial_runner)
	if weapon_death_profile == WeaponDeathProfiles.NONE or not _weapon_death_sink.is_valid():
		return
	if _death_art_mode == WeaponDeathProfiles.ART_REGULAR_POSE:
		# This look keeps its regular death pose: no weapon pieces at all.
		weapon_death_profile = WeaponDeathProfiles.NONE
		return
	var request := WeaponDeathProfiles.make_request(_death_context, weapon_death_profile)
	if not request.is_empty() and zombie_variant_body():
		# The variant's row of the shared authored sheet (validated by the renderer).
		request["variant_row"] = zombie_variant_index
	if _death_art_mode == WeaponDeathProfiles.ART_BUILT_IN:
		weapon_death_presented = bool(_weapon_death_sink.call(request))
	else:
		weapon_death_presented = bool(_weapon_death_sink.call(request, _death_art_mode, _death_art_key))
	weapon_death_hides_body = weapon_death_presented and WeaponDeathProfiles.hides_body(_death_art_mode)


# ------------------------------------- charge impacts (charge tracking) --
# Shared by the Jackal charge and the boss CHARGE (jackal_enemy.gd,
# dune_abomination.gd; docs/ARCHITECTURE.md "Charge tracking"). MIGRATION
# BOUNDARY (like ENEMY MELEE): tracking, the swept contact and the enemy
# impacts apply ONLY to an attacker BOUND to a run (CombatController
# .track_enemy -> bind_enemy_melee); a never-bound actor (sandbox, editor
# fixture) keeps the exact legacy straight charge and its ContactArea poll.
# Enemy impacts additionally need the run LIVE (PLAYING, not closed).

const ChargeImpactsModel := preload("res://scripts/combat/charge_impacts.gd")
const ChargeTargetPolicy := preload("res://scripts/combat/target_policy.gd")
# The ContactArea margin (see _configure_variant): the swept contact uses the
# same body reach the polled overlap used.
const CHARGE_CONTACT_MARGIN := 0.05
const CHARGE_VERTICAL_GAP := 1.5
# Diagnostics (tests, inspector; gameplay never reads them).
var charge_enemy_hits: int = 0
var charge_enemy_kills: int = 0
var charge_enemy_shoves: int = 0
var charge_enemy_refusals: int = 0
var charge_impact_stops: int = 0


func is_run_bound() -> bool:
	# Bound to a run's combat services (see MIGRATION BOUNDARY above).
	return _melee_bound


func is_run_live() -> bool:
	# Bound AND the run is PLAYING with open services right now.
	return _melee_bound and _melee_service_state() == MELEE_SERVICE_LIVE


func charge_contact_radius() -> float:
	# The body reach of a charge sweep (body radius + the ContactArea margin).
	return get_body_radius() + CHARGE_CONTACT_MARGIN


func make_charge_provenance(attack_key: StringName, flight: int, damages_enemies: bool) -> HitProvenance:
	# The FROZEN enemy-owned provenance of ONE charge's enemy impacts: source
	# and REWARD INSTIGATOR are this enemy (never the player: a charge is no
	# player causal root), DamageSource.NONE, the stable attack key, an
	# explicit policy: DAMAGE on the player (the hit itself goes through the
	# player judge with the AttackContext profile), PUSH on other enemies and
	# DAMAGE on them only when the charge deals enemy damage; never self.
	var same := CombatTeam.EFFECT_PUSH | (CombatTeam.EFFECT_DAMAGE if damages_enemies else CombatTeam.EFFECT_NONE)
	var policy := ChargeTargetPolicy.new(CombatTeam.team_bit(CombatTeam.PLAYER) | CombatTeam.team_bit(CombatTeam.ENEMY),
		CombatTeam.EFFECT_DAMAGE, same, CombatTeam.EFFECT_NONE)
	return HitProvenance.new(CombatTeam.ENEMY, get_instance_id(), DamageSource.NONE, &"", attack_key, flight, flight,
		CombatTeam.ENEMY, get_instance_id(), 0, 0, policy, false)


func _sweep_charge_player(impacts: ChargeImpactsModel, a0: Vector3, a1: Vector3, p0: Vector3, p1: Vector3) -> bool:
	# The player's swept contact of this attacker step (ChargeImpacts PLAYER).
	if impacts == null or player == null or not is_instance_valid(player) or not player.is_inside_tree():
		return false
	var reach := charge_contact_radius() + BODY.body_radius_of(player)
	return impacts.sweep_player(get_world_3d().direct_space_state, a0, a1, p0, p1, reach, CHARGE_VERTICAL_GAP)


func _charge_attack_running(_flight: int) -> bool:
	# Hook: is the charge `flight` still this attacker's live attack? (Jackal
	# CHARGE / boss ATTACK + CHARGE). The base body never charges.
	return false


func _apply_charge_impacts(impacts: ChargeImpactsModel, a0: Vector3, a1: Vector3, provenance: HitProvenance,
		damage: float, shove_distance: float, shove_seconds: float, heading: Vector3, flight: int) -> int:
	# This step's ENEMY impacts (ChargeImpacts ENEMIES selects and records,
	# path order): per newly swept normal unit ONE damage call through the
	# receiver's own provenance gate (take_provenanced_hit: boss immunity,
	# policy, queued bodies) and, while it still lives, ONE charge shove
	# (receive_charge_shove: resistance, terrain). SAME-STEP COVERAGE: the
	# batch holds only targets fully judged against THIS step's swept segment
	# (geometry, eligibility, height, current world line) and is applied now;
	# nothing is carried to a later step or paid at the natural end. Every
	# call runs foreign code (death, the kill pipeline, a modal, travel, a
	# clear): the run, this body and this exact charge are re-checked before
	# EACH target and before its shove, and the step stops at once when any
	# of them ended (the remaining batch is dropped, never paid later).
	# Returns the targets acted on.
	if impacts == null or provenance == null or (damage <= 0.0 and shove_distance <= 0.0):
		return 0
	if is_dead or not is_inside_tree() or not is_run_live() or not _charge_attack_running(flight):
		return 0
	var targets: Array[Node3D] = impacts.sweep_enemies(get_world_3d().direct_space_state, self, a0, a1,
		charge_contact_radius())
	return _act_on_charge_targets(targets, provenance, damage, shove_distance, shove_seconds, heading, flight)


func _act_on_charge_targets(targets: Array[Node3D], provenance: HitProvenance, damage: float,
		shove_distance: float, shove_seconds: float, heading: Vector3, flight: int) -> int:
	# Per admitted target (already in the ledger) ONE damage call and ONE shove,
	# re-checking the run, this body and this exact charge before EACH target.
	var acted := 0
	for target in targets:
		if is_dead or not is_inside_tree() or not is_run_live() or not _charge_attack_running(flight):
			charge_impact_stops += 1
			break
		if not is_instance_valid(target) or not target.is_inside_tree() or target.is_queued_for_deletion() \
				or bool(target.get(&"is_dead")):
			continue
		var target_id := target.get_instance_id()
		acted += 1
		if damage > 0.0:
			var before := float(target.get(&"health"))
			var killed := bool(target.call(&"take_provenanced_hit", damage, provenance))
			if killed:
				charge_enemy_kills += 1
			if killed or (is_instance_valid(target) and float(target.get(&"health")) < before):
				charge_enemy_hits += 1
			else:
				charge_enemy_refusals += 1
		if shove_distance <= 0.0 or not is_instance_valid(target) or bool(target.get(&"is_dead")):
			continue
		if is_dead or not is_run_live() or not _charge_attack_running(flight):
			charge_impact_stops += 1
			break
		if not provenance.permits(CombatTeam.ENEMY, target_id, CombatTeam.EFFECT_PUSH):
			charge_enemy_refusals += 1
			continue
		if float(target.call(&"receive_charge_shove", heading, shove_distance, shove_seconds)) > 0.0:
			charge_enemy_shoves += 1
	return acted


func charge_impact_snapshot() -> Dictionary:
	# Diagnostics (tests, inspector; a new dictionary per call).
	return {"hits": charge_enemy_hits, "kills": charge_enemy_kills, "shoves": charge_enemy_shoves,
		"refusals": charge_enemy_refusals, "stops": charge_impact_stops}


# ---------------------------------------------------- enemy interactions --

func bind_interaction_clock(clock: RefCounted) -> void:
	# The run's EnemyInteractions (the ONE active gameplay clock), bound before
	# the enemy enters the tree. Only its active_step() / assist_window_steps()
	# are ever asked; the enemy never advances it.
	_interaction_clock = clock


func refuses_enemy_effects() -> bool:
	# BOSS IMMUNITY: every boss (the Abomination, the Saint, the Pursuer, the
	# optional and hunter bosses) refuses enemy- / environment-owned damage,
	# its own and other bosses' included. Normal units (summoned and debug
	# ones too) accept it; their reward exclusions stay spawn facts.
	return is_in_group(&"bosses")


func last_player_hit_step() -> int:
	# The clock step of the last ACCEPTED positive player-owned hit (-1: none).
	return _player_hit_step


func _assist_qualified_now() -> bool:
	# ASSIST (frozen at death): an accepted player-owned hit at most
	# ASSIST_WINDOW active PLAYING steps ago (EnemyEffectRules: 5 s; the bound
	# is inclusive). Only the run clock's PLAYING steps count, so pauses,
	# modals and travel never age it; an unbound actor never qualifies.
	if _interaction_clock == null or _player_hit_step < 0:
		return false
	var age := int(_interaction_clock.call(&"active_step")) - _player_hit_step
	return age >= 0 and age <= int(_interaction_clock.call(&"assist_window_steps"))


func take_bleed_residue() -> Dictionary:
	# The run consumes the death's remaining primary bleed exactly once.
	var residue := death_bleed_residue
	death_bleed_residue = {}
	return residue


func _primary_bleed_residue() -> Dictionary:
	# Remaining PRIMARY bleed as one exact schedule: entry i is the damage of
	# the (i+1)-th future tick, `timer` the seconds until the first of them
	# (the shared tick timer). Stacks never applied with a spread allowance
	# (spread 0) do not spread. Inherited bleed is never part of it.
	var spread := 0
	var longest := 0
	for stack in bleed_stacks:
		spread = maxi(spread, int(stack.get("spread", 0)))
		longest = maxi(longest, int(stack["ticks_left"]))
	if spread <= 0 or longest <= 0:
		return {}
	var schedule := PackedFloat64Array()
	schedule.resize(mini(longest, MAX_INHERITED_TICKS))
	schedule.fill(0.0)
	var radius := 0.0
	for stack in bleed_stacks:
		radius = maxf(radius, float(stack.get("radius", 0.0)))
		for index in range(mini(int(stack["ticks_left"]), schedule.size())):
			schedule[index] += float(stack["per_tick"])
	return {"schedule": schedule, "timer": clampf(bleed_tick_timer, 0.0, BLEED_TICK_INTERVAL),
		"spread": spread, "radius": radius}


func apply_bleed(total_damage: float, duration: float, max_stacks: int, spread_targets: int = 0,
		spread_radius: float = 0.0) -> bool:
	# Called by CombatController for a SURVIVING enemy hit by a Bleeding Edge
	# slash. total_damage is spread over ticks every BLEED_TICK_INTERVAL
	# seconds. max_stacks comes from the attack snapshot and is clamped again
	# here, so neither data nor a bug can grow an unbounded stack list.
	# spread_targets/radius: the snapshot's death-spread allowance (0 = none).
	# Returns true for an ACCEPTED, EFFECTIVE application (Character Skill
	# Audio feedback only; the stack logic below is unchanged):
	#   - a NEW stack below the cap, or
	#   - a replacement at the cap whose new stack owes MORE damage or lasts
	#     MORE ticks than every stack it replaced (an effective refresh).
	# false: rejected (untargetable, invalid damage, no stack allowance), a
	# dead target, or a no-effect refresh that only swapped an equal-or-
	# stronger stack for an equal-or-weaker one.
	if not can_take_damage() or not (total_damage > 0.0) or max_stacks <= 0:
		return false
	var cap := mini(max_stacks, MAX_BLEED_STACKS)
	var ticks := maxi(1, roundi(maxf(duration, BLEED_TICK_INTERVAL) / BLEED_TICK_INTERVAL))
	var effective := bleed_stacks.size() < cap
	var replaced_damage := 0.0
	var replaced_ticks := 0
	while bleed_stacks.size() >= cap:
		# At the cap, the oldest stack is replaced: refresh, not growth.
		var oldest: Dictionary = bleed_stacks[0]
		replaced_damage = maxf(replaced_damage, float(oldest["per_tick"]) * float(oldest["ticks_left"]))
		replaced_ticks = maxi(replaced_ticks, int(oldest["ticks_left"]))
		bleed_stacks.remove_at(0)
	if not effective:
		effective = total_damage > replaced_damage + 0.000001 or ticks > replaced_ticks
	if bleed_stacks.is_empty():
		# First stack: the first tick lands one interval after the slash.
		bleed_tick_timer = BLEED_TICK_INTERVAL
	var stack := {"per_tick": total_damage / float(ticks), "ticks_left": ticks}
	if spread_targets > 0:
		stack["spread"] = clampi(spread_targets, 0, 3)
		stack["radius"] = maxf(0.0, spread_radius)
	bleed_stacks.append(stack)
	return effective and not is_dead


func can_receive_inherited_bleed() -> bool:
	return not is_dead and can_take_damage() and inherited_bleed.size() < MAX_INHERITED_BLEED


func receive_inherited_bleed(schedule: PackedFloat64Array, timer: float) -> bool:
	# One spread transfer (CombatController / bleed_spread.gd). The schedule
	# is kept EXACTLY (no rounding, no extra tick, no compression): entry i
	# lands at timer + i * BLEED_TICK_INTERVAL from now. Refused (false) when
	# untargetable or full, so the caller can pick another recipient.
	if not can_receive_inherited_bleed() or schedule.is_empty():
		return false
	var kept := schedule.slice(0, MAX_INHERITED_TICKS)
	inherited_bleed.append({"schedule": kept, "index": 0,
		"timer": clampf(timer, 0.0001, BLEED_TICK_INTERVAL) if is_finite(timer) else BLEED_TICK_INTERVAL})
	return true


func get_inherited_bleed_remaining() -> float:
	# Damage still owed by inherited entries (validation reads it).
	var total := 0.0
	for entry in inherited_bleed:
		var schedule: PackedFloat64Array = entry["schedule"]
		for index in range(int(entry["index"]), schedule.size()):
			total += schedule[index]
	return total


func flash_bleed_transfer() -> void:
	# A short dark-red pulse on THIS enemy's private material (no sound).
	if not is_dead and hit_material != null:
		_play_hit_feedback(false, BLEED_FLASH)


func get_bleed_stack_count() -> int:
	return bleed_stacks.size()


func has_primary_bleed() -> bool:
	# Active PRIMARY stacks (the scythe's own bleed). Blood Path asks
	# has_active_bleed(), which also accepts inherited spread bleed.
	return not is_dead and not bleed_stacks.is_empty()


func get_primary_bleed_remaining() -> float:
	# Seconds until the LAST primary tick lands (0 without primary bleed).
	var longest := 0
	for stack in bleed_stacks:
		longest = maxi(longest, int(stack["ticks_left"]))
	if longest <= 0:
		return 0.0
	return clampf(bleed_tick_timer, 0.0, BLEED_TICK_INTERVAL) + float(longest - 1) * BLEED_TICK_INTERVAL


func extend_primary_bleed(seconds: float, max_remaining: float) -> bool:
	# BLOOD PATH (scripts/combat/blood_trail.gd): lengthen the EXISTING
	# primary bleed by whole ticks at the SAME per-tick damage (normal tick
	# strength, no restart, the shared tick timer is untouched). Every stack's
	# remaining time is capped at max_remaining (normal duration + 2 s), and a
	# stack is never shortened, so repeated dashes cannot add bleed without
	# end. Returns true when at least one stack gained a tick. Refused while
	# untargetable (bleed is suspended then) or without primary bleed.
	if is_dead or not can_take_damage() or bleed_stacks.is_empty():
		return false
	if not is_finite(seconds) or seconds <= 0.0 or not is_finite(max_remaining):
		return false
	var extra := roundi(seconds / BLEED_TICK_INTERVAL)
	if extra <= 0:
		return false
	var timer := clampf(bleed_tick_timer, 0.0, BLEED_TICK_INTERVAL)
	var cap := 1 + floori((max_remaining - timer) / BLEED_TICK_INTERVAL + 0.0001)
	var changed := false
	for stack in bleed_stacks:
		var ticks := int(stack["ticks_left"])
		var target := mini(ticks + extra, maxi(ticks, mini(cap, MAX_INHERITED_TICKS)))
		if target > ticks:
			stack["ticks_left"] = target
			changed = true
	return changed


func has_inherited_bleed() -> bool:
	# INHERITED (spread) bleed with at least one tick still owed.
	if is_dead:
		return false
	for entry in inherited_bleed:
		if int(entry["index"]) < (entry["schedule"] as PackedFloat64Array).size():
			return true
	return false


func has_active_bleed() -> bool:
	# Blood Path's "already bleeding": PRIMARY stacks OR inherited spread
	# bleed that still owes ticks. Which kind it is never changes here.
	return has_primary_bleed() or has_inherited_bleed()


func get_inherited_bleed_seconds() -> float:
	# Seconds until the LAST inherited tick lands (0 without inherited bleed).
	var longest := 0.0
	for entry in inherited_bleed:
		var left := (entry["schedule"] as PackedFloat64Array).size() - int(entry["index"])
		if left > 0:
			longest = maxf(longest, clampf(float(entry["timer"]), 0.0, BLEED_TICK_INTERVAL)
				+ float(left - 1) * BLEED_TICK_INTERVAL)
	return longest


func extend_inherited_bleed(seconds: float, max_remaining: float) -> bool:
	# BLOOD PATH on an enemy that bleeds from a Bleeding Edge SPREAD: every
	# inherited entry gets whole extra ticks at the damage of its LAST owed
	# tick (same tick strength, its own timer untouched). Its remaining time
	# is capped at max_remaining (normal duration + 2 s) and at
	# MAX_INHERITED_TICKS, and never shortened. The entry stays INHERITED: it
	# deals INHERITED_BLEED (secondary, no proc), never becomes a PRIMARY
	# stack, never gains a spread allowance and never adds an entry. The
	# already dealt prefix is dropped, so memory stays bounded.
	if is_dead or not can_take_damage() or inherited_bleed.is_empty():
		return false
	if not is_finite(seconds) or seconds <= 0.0 or not is_finite(max_remaining):
		return false
	var extra := roundi(seconds / BLEED_TICK_INTERVAL)
	if extra <= 0:
		return false
	var changed := false
	for entry in inherited_bleed:
		var schedule: PackedFloat64Array = entry["schedule"]
		var index := int(entry["index"])
		var left := schedule.size() - index
		if left <= 0:
			continue
		var timer := clampf(float(entry["timer"]), 0.0, BLEED_TICK_INTERVAL)
		var cap := mini(1 + floori((max_remaining - timer) / BLEED_TICK_INTERVAL + 0.0001), MAX_INHERITED_TICKS)
		var target := mini(left + extra, maxi(left, cap))
		if target <= left:
			continue
		var tick := schedule[schedule.size() - 1]
		var kept := schedule.slice(index)
		for _added in range(target - left):
			kept.append(tick)
		entry["schedule"] = kept
		entry["index"] = 0
		changed = true
	return changed


func _update_bleed(delta: float) -> void:
	# Suspended (not dropped) while untargetable; see UNTARGETABLE PHASES.
	if (bleed_stacks.is_empty() and inherited_bleed.is_empty()) or not can_take_damage():
		return
	if not bleed_stacks.is_empty():
		bleed_tick_timer -= delta
	# A very long frame may owe several ticks; the loop is bounded by the
	# largest possible tick count so it can never spin.
	var guard := 0
	while bleed_tick_timer <= 0.0 and not bleed_stacks.is_empty() and guard < 16:
		guard += 1
		bleed_tick_timer += BLEED_TICK_INTERVAL
		var tick_damage := 0.0
		for stack in bleed_stacks:
			tick_damage += float(stack["per_tick"])
			stack["ticks_left"] = int(stack["ticks_left"]) - 1
		# Remove finished stacks before dealing damage, so a kill below
		# (which clears the list) cannot be followed by stale entries.
		var remaining: Array[Dictionary] = []
		for stack in bleed_stacks:
			if int(stack["ticks_left"]) > 0:
				remaining.append(stack)
		bleed_stacks = remaining
		take_attributed_hit(tick_damage, DamageSource.PRIMARY_BLEED)
		if is_dead:
			return
	if not inherited_bleed.is_empty():
		_update_inherited_bleed(delta)


func _update_inherited_bleed(delta: float) -> void:
	# Each inherited entry keeps its own timer (exact timing of the dead
	# source). All ticks due this step are dealt as ONE proc-free hit.
	var due := 0.0
	for entry in inherited_bleed:
		var schedule: PackedFloat64Array = entry["schedule"]
		var timer := float(entry["timer"]) - delta
		var index := int(entry["index"])
		var guard := 0
		while timer <= 0.0 and index < schedule.size() and guard < 16:
			guard += 1
			due += schedule[index]
			index += 1
			timer += BLEED_TICK_INTERVAL
		entry["timer"] = timer
		entry["index"] = index
	var remaining: Array[Dictionary] = []
	for entry in inherited_bleed:
		if int(entry["index"]) < (entry["schedule"] as PackedFloat64Array).size():
			remaining.append(entry)
	inherited_bleed = remaining
	if due > 0.0:
		inherited_bleed_taken += due
		take_attributed_hit(due, DamageSource.INHERITED_BLEED)


func _play_hit_feedback(lethal: bool, flash_color: Color = Color.WHITE) -> void:
	# Keep the user's white flash and lethal squash. Nonlethal Tank hits
	# flash too, then fade back to the normal material without disappearing.
	# Bleed ticks pass a dark red flash_color instead of white.
	if hit_tween != null and hit_tween.is_valid():
		hit_tween.kill()
	if lethal and weapon_death_presented and weapon_death_hides_body:
		# Weapon death presentation: the run's WeaponDeathFx draws THIS death (burst / collapse /
		# fragments / split), so the capsule and its shadow are hidden instead
		# of squashed (never drawn twice) and the body is freed after the SAME
		# LETHAL_FEEDBACK_SECONDS as before. Nothing else changes.
		var body_node: Node3D = visual_root if visual_root != null else mesh
		if body_node != null:
			body_node.visible = false
		if ground_shadow != null:
			ground_shadow.visible = false
		hit_tween = create_tween()
		hit_tween.tween_interval(LETHAL_FEEDBACK_SECONDS)
		hit_tween.tween_callback(queue_free)
		return
	if visual_binding != null:
		_play_custom_hit_feedback(lethal, flash_color)
		return
	hit_material.emission_enabled = true
	hit_material.emission = flash_color
	hit_material.emission_energy_multiplier = 4.0
	hit_tween = create_tween()
	if lethal:
		# Upset (compress) it until it is short and wide/flat, while it is
		# glowing white-hot.tet
		# (visual_root is the capsule mesh, or a variant's own body node.)
		hit_tween.tween_property(visual_root if visual_root != null else mesh, "scale", Vector3(1.35, 0.5, 1.35),
			LETHAL_FEEDBACK_SECONDS)
		hit_tween.tween_callback(queue_free)
	else:
		hit_tween.tween_property(hit_material, "emission_energy_multiplier", 0.0, 0.1)
		# Back to the persistent glow (carrier green, elite gold, a Jackal's
		# telegraph), or to no glow at all; see EMISSION LAYERS.
		hit_tween.tween_callback(_apply_base_emission)
	# Node-bound tweens pause with gameplay and are destroyed with the enemy.
	# An upgrade may freeze the flash safely until a card has been chosen.


func _play_custom_hit_feedback(lethal: bool, flash_color: Color) -> void:
	# ACTOR PRESENTATION: the same flash, timing and removal for a custom
	# visual. The flash is written to hit_material (the emission layer's one
	# owner) and mirrored to the visual's per-instance overlay / modulate. A
	# lethal hit plays the visual's death pose (or the squash) and frees the
	# body after the SAME LETHAL_FEEDBACK_SECONDS: no actor waits for art.
	hit_material.emission_enabled = true
	hit_material.emission = flash_color
	hit_material.emission_energy_multiplier = 4.0
	_mirror_custom_status()
	hit_tween = create_tween()
	if lethal:
		visual_binding.play_death()
		var target: Node3D = visual_root if visual_root != null else visual_binding.root
		if _heavy_motion != null:
			# The collapse is already drawn. Keep its silhouette and reveal the
			# underlying colours as the first frame ends, on the same death timer.
			_heavy_motion.set_death_progress(0.0)
			hit_tween.tween_method(_heavy_motion.set_death_progress, 0.0, 1.0, LETHAL_FEEDBACK_SECONDS)
			hit_tween.parallel().tween_method(_set_flash_energy, 4.0, 0.0, LETHAL_FEEDBACK_SECONDS * 0.25)
		elif visual_binding.procedural_pose and target != null:
			hit_tween.tween_property(target, "scale", Vector3(1.35, 0.5, 1.35), LETHAL_FEEDBACK_SECONDS)
		else:
			hit_tween.tween_interval(LETHAL_FEEDBACK_SECONDS)
		hit_tween.tween_callback(queue_free)
		return
	visual_binding.play_hit()
	hit_tween.tween_method(_set_flash_energy, 4.0, 0.0, 0.1)
	hit_tween.tween_callback(_apply_base_emission)


func _on_body_entered(body: Node3D) -> void:
	# Report of a NEW overlap. The run judges hits by polling
	# is_touching_player() every physics step while the player can be hit
	# (body_entered never repeats for a zombie that simply stays put, and it
	# arrives before the run's cure pickups are checked); this signal is
	# kept for diagnostics and for any future listener.
	if not is_dead and body == player:
		player_touched.emit(self)


# --------------------------------------------------------- rescue carrier --

func configure_cure_carrier(multiplier: float) -> void:
	# Call BEFORE add_child(): _ready() applies the health multiplier and
	# builds the beacon. Clamped so the elite is always finite.
	is_cure_carrier = true
	health_multiplier = clampf(multiplier, 1.0, MAX_CARRIER_HEALTH_MULTIPLIER)


func release_cure_carrier() -> void:
	# The player was cured another way: this Tank no longer carries the
	# guaranteed cure. It keeps its current health (no free kill) but loses
	# the marker, the despawn exemption and the guaranteed drop; from now on
	# it rolls the ordinary Tank drop chance like any other Tank.
	if not is_cure_carrier:
		return
	is_cure_carrier = false
	if beacon_tween != null and beacon_tween.is_valid():
		beacon_tween.kill()
	if is_instance_valid(carrier_beacon):
		carrier_beacon.queue_free()
	carrier_beacon = null
	# Drop the green glow (an elite would keep its gold one).
	refresh_base_emission()


func _base_glow() -> Dictionary:
	# Hook: the persistent emission of this enemy, {"color", "energy"}, or an
	# empty dictionary for none. Variants call super() as their fallback.
	# WALKER FLESH THROW: the windup's telegraph glow comes first.
	if not is_dead and flesh_phase != null and flesh_phase.is_winding_up() and _flesh_context != null:
		return {"color": FleshArtScript.GLOW, "energy": FLESH_GLOW_ENERGY}
	if is_cure_carrier:
		return {"color": CARRIER_GLOW, "energy": CARRIER_GLOW_ENERGY}
	if is_elite:
		return {"color": ELITE_GLOW, "energy": ELITE_GLOW_ENERGY}
	return {}


func refresh_base_emission() -> void:
	# Re-apply the persistent glow after a state change. A running hit flash
	# is left alone: its tween calls _apply_base_emission() when it ends.
	if hit_tween != null and hit_tween.is_valid() and hit_tween.is_running():
		return
	_apply_base_emission()


func _apply_base_emission() -> void:
	if is_dead or hit_material == null:
		return
	var glow := _base_glow()
	if glow.is_empty():
		hit_material.emission_enabled = false
		_mirror_custom_status()
		return
	hit_material.emission_enabled = true
	hit_material.emission = glow["color"]
	hit_material.emission_energy_multiplier = float(glow["energy"])
	_mirror_custom_status()


func _restore_base_emission() -> void:
	# Older name, kept for existing callers/tests.
	refresh_base_emission()


func _build_carrier_beacon(height: float) -> void:
	# A floating green cross above the head, unshaded so it reads in any
	# light. It slowly spins with a node-bound looping tween, which pauses
	# with the game and dies with this enemy.
	carrier_beacon = Node3D.new()
	carrier_beacon.name = "CureBeacon"
	add_child(carrier_beacon)
	carrier_beacon.position = Vector3(0.0, height + 0.8, 0.0)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = CARRIER_GLOW
	for size in [Vector3(0.9, 0.28, 0.28), Vector3(0.28, 0.9, 0.28)]:
		var bar := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = size
		box.material = material
		bar.mesh = box
		bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		carrier_beacon.add_child(bar)
	beacon_tween = create_tween().set_loops()
	beacon_tween.tween_property(carrier_beacon, "rotation:y", TAU, 1.6).from(0.0)
