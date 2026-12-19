extends Node3D

# ---------------------------------------------------------------------------
# Arena: the composition root and run loop of ONE run.
#
# The Arena keeps only what every arena shares (see docs/ARCHITECTURE.md):
#   - wiring: it creates the per-run RunState and RunFlow, composes the
#     feature controllers with explicit typed dependencies, binds authored
#     encounters, and owns the shared actor containers and UI nodes
#   - the ONE run-flow state machine (RunFlow) and every flow ENTRY effect
#     (pause, cursor, music duck, disarming, modal exclusivity)
#   - the ONE active clock (elapsed_time) and the fixed per-frame and
#     per-physics-step ORDER in which controllers advance
#   - the generic kill pipeline (kill count, the kill's XP DROPPED as a
#     Mutation Shard, scheduled boss bookkeeping; a genuine scheduled boss
#     defeat reserves its reward chest)
#   - the Survival victory decision, the result (finalized exactly once),
#     pause, Restart/Title and controller-loss handling, run teardown
#   - combining blockers from the generic boss director and every encounter
#     (including the scripted-activity exclusion between encounters,
#     RunEncounter.activity_block_reason, answered for the asking encounter)
# It names no area, map, trial, oasis gift, Insight site or optional boss.
#
# OWNERSHIP (who owns which per-run state; each controller is a child node
# under "Controllers", created in _compose_controllers(), freed with the scene)
#   CombatController        attacks, contact/hazard hit judging
#   UltimateController      the run's FROZEN Ultimate loadout (NONE allowed),
#                           its one charge, its one effect and the shared
#                           active-combat / qualified-time clock (composed right
#                           after combat; scripts/ultimates/)
#   PassiveController       the run's FROZEN equipped passives (Warden Blades,
#                           Sentinel Revolvers, Scrap Guardians;
#                           scripts/passives/), composed right after the
#                           Ultimates
#   CureController          ground cures, drops, rescue cure, heartbeat
#   MutationShardController collectible enemy-kill XP (Mutation Shards):
#                           drop at the death point, proximity pickup,
#                           bounded drain into RunState, area ownership,
#                           one-way-return and finale sweeps
#   ResonanceGlandController the Resonance Gland world drop (own seeded RNG
#                           stream, own cooldown/cap/lifetimes) and its
#                           30 s buff; it hands the shard step a wider
#                           collection radius and pulls usable ground Cures
#                           (through the CureController) and other glands of
#                           the current area (composed right after shards)
#   CoinDropController      COIN REWARDS (scripts/coins/, docs/ARCHITECTURE.md "Coin rewards"):
#                           physical 20-Coin pickups (own seeded RNG stream,
#                           one roll per eligible accepted kill, 5 %), bounded
#                           per-area ledger, proximity pickup with the
#                           gland's radius; every Coin is claimed through the
#                           run's ProgressRun (composed right after resonance)
#   MedkitDropController    MEDKITS (player health, scripts/medkits/): physical
#                           bandage kits healing +25 HP (own seeded RNG
#                           stream, one 0.5 % Luck-relative roll per
#                           Coin-eligible accepted kill, <= 4 per area / 8
#                           areas, 30 s active-play lifetime with a slow blink
#                           in the last 5 s, nearest-kit pickup only below
#                           full health; composed right after coins)
#   LevelUpController      UPGRADE modal, frozen upgrade offer, upgrade rng
#   MutationController      MUTATION modal (RunState.mutations owns identity)
#   OasisController         OASIS modal, the frozen 3-of-12 reward pool offer
#                           (reward RNG stream), the ONE blessing slot; uses
#                           shards/cures/resonance as narrow claim services
#   OptionalBossController  optional boss summon permission and reward
#   DiscoveryController     DISCOVERY modal, Insight sites, interact input
#   TravelController        AREA_TRAVEL sequence, generation-guarded fade
#   TimedEventController    Timed Survival only (RunModePolicy.timed_events):
#                           the authored timeline (its event content lives
#                           in scripts/timed/), its HUD and
#                           the SECURED finale panel; composed just before
#                           the reward chests (it owns no input)
#   RewardRevealController  the REVEAL modal (Reward Presentation): the
#                           actual outcome of an opened chest and permanent
#                           unlock notices (bounded queue); grants nothing;
#                           composed right before the reward chests
#   NecromancerController   only for a world whose MapDefinition has a
#                           necromancer_plan (the Necropolis): caster
#                           arrivals, jade grave warnings and raised Walkers
#                           (scripts/director/necromancer_controller.gd);
#                           advanced right before the SpawnDirector, kept
#                           before the reward chests
#   DemiReaperController    only for a world whose MapDefinition has a
#                           demi_reaper_plan (the Necropolis): Demi-mutated
#                           Reaper arrivals (scripts/director/
#                           demi_reaper_controller.gd); advanced after the
#                           Necromancers, kept before the reward chests
#   NecropolisHordeController  only in Endless for a world whose
#                           MapDefinition has a horde_plan (the Necropolis):
#                           the rare procession horde of ordinary Walkers
#                           (scripts/director/necropolis_horde_controller.gd);
#                           advanced BEFORE the Necromancers, kept before the
#                           reward chests
#   RewardChestController   collectible reward chests (reservation, bounded
#                           placement, explicit interact opening); composed
#                           LAST so it gets the interact press first
#   RunEncounter nodes      authored map/area encounters (Encounters node); an
#                           encounter may own ONE EncounterModal (flow state
#                           ENCOUNTER), registered here like every modal
# Shared nodes authored in the arena scene keep their own contracts:
#   SpawnDirector, HazardField, BossDirector, OasisField, AreaController.
#
# MODULE INTERFACES
#   Controllers receive the RunFlow model (read state, request transitions)
#   and the concrete services they use. They report back with signals:
#     resolved            a modal/travel finished -> _resume_after_modal()
#     changed             presentation changed -> refresh_hud()
#     infection_cleared   -> notify_infection_cleared()
#     hit_accepted        -> _on_hit_accepted() (Oasis Ward, channels, fatal
#                            result)
#   Cross-cutting questions are injected as Callables (clock, blockers,
#   victory check), so no controller holds a reference to the Arena.
#
# INITIALIZATION ORDER (_ready)
#   1. debug hooks (only debug engine + explicit fixture), RunFlow, RunState
#   2. controllers (combat, cures, shards, resonance, level-ups, mutation,
#      optional boss, discovery, oasis, travel, reward reveal, [timed],
#      reward chests); their signals are connected ONCE here
#   3. pause menu, cursor, spawn markers
#   4. AreaController (home area loaded synchronously), SpawnDirector,
#      HazardField, BossDirector
#   5. area context, encounters (bound to one EncounterContext)
#   6. HUD, audio hand-over, GameInput subscriptions and held-input guard
#
# PER-FRAME ORDER (_process, PLAYING only; any other state freezes the clock,
# infection, immunity, cures, blessing, directors, hazards, oasis and travel)
#   pending mutation -> clock -> Survival win (BEFORE the infection clock) ->
#   infection expiry (the countdown's share split at a Steady Pulse's end) ->
#   cure lifetimes/economy -> blessing -> rescue ->
#   scheduled boss (unless an encounter holds it) -> Timed timeline (Survival
#   only) -> encounters -> procession horde, necromancers, demi reapers (a
#   world with a plan only) -> spawn director -> hazards -> oasis field -> travel
#   -> heartbeat -> HUD -> discovery hints -> reward chests -> Resonance
#   Gland (buff tick, ground expiry, cooldown, pull of glands and usable
#   Cures with the step's ACTIVE share, landing on expiry, gland pickup;
#   pulled Cures are still collected only by the physics step's cure
#   pickups) -> Coin pickups (Coin Rewards; the gland's radius of THIS
#   frame, claims through the run) -> Mutation Shards
#   (LAST, with the gland's collection radius of THIS frame: a collection
#   that queues a level-up opens the modal after every other system of this
#   frame ran, exactly like a kill did)
# The SECURED finale phase runs advance_secured() instead (see SECURED FINALE).
# PHYSICS ORDER (_physics_process, PLAYING only; re-checked after each step)
#   cure pickups -> oasis channel -> contact poll -> portal channel ->
#   weapon effects (bounded Bleeding Edge spread queue, then the Character
#   Skill Expansion effects: Powder Mark ageing and at most four blasts,
#   Shrapnel shard queries, Blood Path trail queries) -> Ultimate step
#   (active combat clock, charge, the one running effect) -> passive step
#   (Warden Blades: one bounded query, budgeted cuts, rank III pulse;
#   Sentinel Revolvers; Scrap Guardians shield orbit and recharge) -> hostile
#   projectiles (the Bloated spit pool and the Walker flesh pool, judged against walls,
#   the Scrap Guardian shields of THIS step and the player)
# so a cure or a completed drink reached in the same step is applied before a
# bite is judged, and an accepted hit resets the portal channel before a
# travel could commit. The end of Sand Step protection replays the first
# three steps with zero added time.
#
# RUN MODE POLICY (scripts/run/run_mode_policy.gd)
# _ready() builds one RunModePolicy from RunSession.selected_mode and hands
# its plain flags to the owners, once, before the first frame:
#   UpgradeState.set_excluded_stats   mode-excluded cards (Survival: Insight)
#   OasisController.set_events_enabled / DiscoveryController.events_enabled
#   AreaController.set_travel_enabled no portal, so no other area at all
#   SpawnDirector.set_pacing_scale    the director pacing clock (Survival 2x)
#   BossDirector.apply_mode_policy    Survival: one finale slot at the timer
#                                     (finale lead 0), no optional summon
#   _bind_encounters                  authored encounters are never bound
#   interaction/summon blockers       "Not available in this mode."
#   timed_events                      the TimedEventController (Survival)
#   secured_finale                    the finale kill enters RunFlow SECURED
# No other script compares mode ids. Endless keeps every event and composes
# no TimedEventController.
#
# STARTING WORLDS (docs/ARCHITECTURE.md "Necropolis")
# arena.tscn lists the Desert Dunes and the Necropolis in served_worlds. At
# run entry (_enter_tree) an arena whose `map` was never assigned takes the
# VALIDATED session world from that list (STARTING WORLD ROUTING); an
# assigned `map` pins the arena and a different selection is refused
# (world_not_served). The world's MapDefinition then decides, as plain data:
#   home_area       the AreaController's home (the Necropolis area: bounded,
#                   no portal target, so no quicksand/Cistern travel; no
#                   oasis); the player starts at its arrival point
#   insight_sites   false: no Insight station, quest line, chest offer,
#                   Insight card or optional summon
#   insight_encounters / optional_boss
#                   the world's own Insight quest and optional boss (the
#                   Necropolis Forgotten King, Endless only): the director's
#                   optional event spawns that boss (set BEFORE configure),
#                   the optional-boss reward uses the world profile (one
#                   chest, no milestone) and the HUD shows the permanent
#                   Insight rank with the encounter's objective. Timed modes
#                   bind no encounter, so the rank line stays hidden there.
#   spawn/music     its own spawn stages and music cue
#   encounters      its own authored encounters, added to the Encounters node
#                   before binding (the Necropolis Cursed Sarcophagus, Soul
#                   Altar and Catacombs entrance; Endless only, like every
#                   authored encounter). The Catacombs register their own
#                   bounded area and reach it through scripted travel
#                   (EncounterContext.request_travel), never a portal
#   timelines       its own Timed Survival timelines (the Necropolis Death
#                   March instead of the Desert beats); null keeps the arena's
# Encounters stay bound by their own area_id / map_id (the Abandoned
# Caravan and the Endless Runner ring are surface-only), and the hunter
# only arms on BossEventRules.hunter_map_id (the Desert Dunes). Every world
# hosts Endless, Survive 5 Min and Survive 15 Min.
#
# SURVIVE 15 MIN (RunModePolicy MODE_SURVIVAL_15)
# The SAME owners, configured by explicit policy flags: is_survival is the
# policy's timed_victory (timer AND finale), survival_duration becomes 900,
# the director clock runs at x1, the TimedEventController runs the LIST
# timeline (timed_schedule_15), the BossDirector gets the midboss plan
# (apply_survival_plan: normal midboss at300, escalated midboss at600, latest
# start 13:30) and arms the Gravebound Pursuer as the FINALE. Every frame the
# timeline's live guardian cohort is handed to BossDirector.set_start_hold.
# Midboss kills reserve their chest (1 level + earned Cure, no Insight); the
# finale kill runs _on_finale_hunter_defeated (secure -> ONE finale chest ->
# the verified hunter fact, i.e. the existing Necropolis path). On a world
# without the hunter (the Necropolis) apply_regular_finale fills the SAME
# finale slot with the regular boss (BossDirector REGULAR FINALE): its kill
# is an ordinary scheduled-boss kill through the generic secured-finale path
# (secure -> ONE timed_finale chest), never a hunter chest, fact or text, and
# the HUD objective is REGULAR_FINALE_OBJECTIVE. A finale that can never
# begin ends the run visibly WITHOUT a victory (FINALE_UNAVAILABLE_CAUSE).
# The progress mode is &"survival15".
#
# SURVIVAL VICTORY
# Victory needs BOTH elapsed_time >= survival_duration AND the scheduled
# Survival boss defeated (BossSchedule.survival_requirement_met). Timed
# Survival's finale warning starts exactly at survival_duration, so 300 s
# alone never wins; the clock keeps running (OVERTIME) until the genuine kill.
# _check_survival_victory() is the single decision; it runs at the start of
# every PLAYING frame (before the infection clock), right after a boss or
# optional-boss kill (before a level-up from that XP could open), before a
# pending mutation choice, and before an Insight interaction.
#
# SECURED FINALE (RunModePolicy.secured_finale; Timed Survival)
# The decision does not open the result: _secure_victory() runs ONCE, inside
# the kill call, before any modal callback:
#   1. RunFlow.secure(): PLAYING -> SECURED (a same-frame modal resumes there;
#      PLAYING can never be entered again). Genuine deaths of the SAME frame
#      (one blast) still count; the window closes at the end of the frame
#      (_freeze_after_secure -> RunFlow.close_secure_window)
#   2. at the end of that frame the progress result is committed (victory,
#      real requirement, every accepted kill) exactly once, so a
#      Restart/Title in the reward phase cannot lose the win
#   3. every hostile path stops: timeline closed, boss director shut down,
#      spawning off, hazards cleared and refused, bullets and pending bleed
#      spreads removed, every live enemy frozen (PROCESS_MODE_DISABLED also
#      removes its bodies and contact areas from physics) and then retired a
#      few per frame WITHOUT death (no kill, XP, drop or achievement)
#   4. the finale's earned guaranteed Cure goes into ONE reward chest
#      (request_chest, key "timed_finale:<id>"); no extra level or slot
#   5. MUTATION SHARDS: every remaining run-owned shard (the boss's own kill
#      reward and same-frame kills included) starts a bounded sweep into the
#      player (MutationShardController.begin_finale_sweep); Resonance pull
#      flights of Cures and glands land where they are
#      (ResonanceGlandController.land_flights): nothing pulls or collects
#      them in SECURED and the sweep never includes them
#   6. COIN REWARDS: the finale chest also owes the boss's verified Coins
#      (reserved even without a Cure). The result committed in step 2 keeps
#      a NARROW reward window open for THIS run's Coin claims only
#      (ProgressRun SECURED REWARD WINDOW): ground Coins collected by hand
#      and the opened finale chest are credited and appear in the receipt;
#      nothing else is reopened. RESULT / Restart / Title close it. There is
#      no Coin sweep and no automatic payout.
# SECURED frames (advance_secured) run only: queued level-up/identity choices,
# the shard sweep and its bounded drain, Coin pickups, chest placement/
# opening, enemy retirement, the HUD and the finish hold.
# OUTCOME BOUNDARY: once secured, finish_run() refuses every defeat request
# and _on_hit_accepted() ignores stale hits before any side effect, in every
# state (SECURED, PAUSED, a choice queued in the finale frame); a defeat
# accepted BEFORE the finale kill still ends the run as before.
# The run ends (finish_run(true), the one RESULT) when the chest was opened,
# every shard was collected and paid, and every resulting choice resolved
# (after SECURED_SETTLE_SECONDS), or when the player holds the dash action
# for the labelled finish/skip route. The skip shortens only the VISUAL
# shard sweep: the owed XP is still paid (bounded per frame), its queued
# choices still open, and the run finishes on its own once that settled (no
# second hold). No chest reward is re-paid and no progress fact re-committed.
#
# CONTROLLER DISCONNECT AND HELD INPUT
# GameInput owns the device state machine. A lost ACTIVE controller pauses a
# PLAYING run at once; behind any modal/travel the request is remembered and
# applied the moment the flow returns to PLAYING (same call, no unpaused
# frame). RESULT/TRANSITION ignore it. Every return to PLAYING suppresses
# held gameplay actions until they are released once.
#
# REWARD REVEAL (Reward Presentation; scripts/rewards/reward_reveal_controller.gd)
# RunFlow REVEAL (appended state 11) is an ordinary registered RunModal: the
# same entry effects (disarm, hide other modals, deferred open with pause,
# cursor, music duck, stale-opening protection, result cancellation).
#   chest   the chest controller reserves the reveal right after
#           RewardChestModel.begin_open and BEFORE any payout effect, so the
#           whole payout (slot, levels, Cures, blessing) completes inside
#           REVEAL: notify_infection_cleared() and check_level_up() only
#           record their choices; after Continue the single resume policy
#           opens further reveals, the mutation, then queued level-ups,
#           then PLAYING (SECURED after a secured finale). No combat frame.
#   notice  a permanent unlock recorded and saved by GameProgress for THIS
#           run waits in the reveal's bounded queue and opens at a safe
#           boundary (_try_open_reveal: frame start or the resume policy;
#           never inside the finale frame, never over PAUSED/RESULT).
# RESULT cancels the reveal (unshown notices fall back to the banner, run
# summaries are dropped); a Restart/Title does the same in its _exit_tree.
#
# TEARDOWN
# Restart/Title replace the scene; every controller, model, tween, menu and
# encounter is freed with it. _exit_tree() restores the cursor, stops rumble,
# cancels the travel fade and disconnects the GameInput subscriptions.
#
# META PROGRESSION (GameProgress owns the policy; the Arena reports facts)
#   _enter_tree   run-start gate, BEFORE the Player reads the session: a
#                 locked character or starting map is replaced by the first
#                 available one; only an explicit debug fixture may keep it
#                 (that run is tainted)
#   _ready        begin_run() freezes character id, mode, starting map id and
#                 eligibility (a debug fixture run is tainted and commits
#                 nothing). One ProgressRun per Arena.
#   milestones    encounters' milestone_committed and the optional boss
#                 controller's reward_committed are forwarded unchanged; the
#                 Arena names no milestone content
#   kill tally    every ACCEPTED kill reports its EnemyDefinition.id to the
#                 run's ProgressRun (record_kill); which ids feed which metric
#                 is ProgressMetrics policy, never an Arena branch
#   RESULT entry  the frozen result is committed exactly once
#   _exit_tree    Restart/Title/Reset keep runtime facts but add no completion statistics
# ---------------------------------------------------------------------------

signal debug_navigation_requested(restart: bool)

# The crosshair texture is 32 by 32 pixels; its center is the hotspot.
const CROSSHAIR := preload("res://assets/ui/crosshair.svg")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
# COIN REWARDS (docs/ARCHITECTURE.md "Coin rewards"): the reward eligibility model is LIVE for
# the Coin drop decision only; the physical pickups' owner is composed below.
const RewardEligibility := preload("res://scripts/combat/reward_eligibility.gd")
# Enemy interactions: the frozen death facts handed to the enemy-effect route.
const DeathContext := preload("res://scripts/combat/death_context.gd")
const CoinDropControllerScript := preload("res://scripts/coins/coin_drop_controller.gd")
# Player health: the physical bandage kits (health pickups).
const MedkitDropControllerScript := preload("res://scripts/medkits/medkit_drop_controller.gd")
const NecromancerControllerScript := preload("res://scripts/director/necromancer_controller.gd")
const DemiReaperControllerScript := preload("res://scripts/director/demi_reaper_controller.gd")
const NecropolisHordeControllerScript := preload("res://scripts/director/necropolis_horde_controller.gd")
const RUN_ENTRY_POLICY := preload("res://scripts/progression/unlocks/run_entry_policy.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const DEBUG_HOOKS_SCRIPT := "res://scripts/debug/debug_hooks.gd"
# GAME OVER MUSIC HANDOVER: on defeat the combat loop fades out under the
# short "defeat" stinger and the game-over loop fades in as it rings out.
# See GameAudio.play_music_after(). (Unchanged by the victory theme.)
const DEFEAT_MUSIC_CUE := &"game_over"
const DEFEAT_MUSIC_DELAY := 1.35
const DEFEAT_MUSIC_FADE_IN := 1.6
# VICTORY RESULTS MUSIC ("Dawn Over the Dunes", SoundBank VICTORY RESULTS
# THEME): requested ONCE, at the accepted victory RESULT presentation
# (_show_result), never at SECURED, a boss kill, a chest or 5:00. It replaces
# the old victory SFX stinger at that moment: the stinger's motif opens the
# cue's intro on the Music bus, so the motif is heard once. The intro starts
# at once (no delayed start); the cue's own intro -> loop needs no timer.
# This Arena remembers the GameAudio generation of its request and releases
# only that request on teardown (see _exit_tree).
const VICTORY_MUSIC_CUE := &"victory_results"
const VICTORY_MUSIC_FADE_IN := 0.05
# SECURED FINALE: enemies retired per secured frame, and the pause between the
# last resolved reward and the automatic victory result.
const SECURED_RETIRE_PER_FRAME := 16
const SECURED_SETTLE_SECONDS := 1.5
const FINALE_CHEST_SOURCE := &"timed_finale"
# SCHEDULED BOSS CHEST: every genuine regular scheduled ENDLESS boss chest
# pays ONE ordinary bonus-level upgrade choice next to its existing boss
# Cure (provenance boss_chest). Shared progression: that choice never
# offers an Insight card; Insight is the permanent shared node bound
# at run start (docs/ARCHITECTURE.md "Shared progression"). Every other reward source keeps
# its own rewards.
const SCHEDULED_BOSS_CHEST_LEVELS := 1
# SURVIVE 15 MIN: the result cause of the technical end when the finale can
# never begin (no victory, nothing invented).
const FINALE_UNAVAILABLE_CAUSE := &"finale_unavailable"
# SURVIVE 15 MIN on a world without the hunter: the HUD objective of the
# regular finale (BossDirector REGULAR FINALE) instead of the Pursuer's.
const REGULAR_FINALE_OBJECTIVE := "pursuer.survive_15_min_slay_boss"
# The HUD's Insight rank line in a world whose own encounters use Insight
# (message key; the Desert keeps "hud.dune_sight_rank_max").
const INSIGHT_ENCOUNTER_RANK_FORMAT := "insight.insight_rank_rank_max"
# Player health: the result cause of a run lost because the player's HEALTH reached
# zero. &"infection" (the countdown ran out) and &"hit" (a further infecting
# hit's penalty emptied the countdown) keep their legacy meaning and texts.
const DEFEAT_HEALTH_CAUSE := &"health"
# RECOVERY TRAITS feedback: the existing shard pickup cue (no new audio asset,
# never the infection Cure cue), lowered like the medkit's for a Vampirism
# heal and lower still for a Second Wind rescue.
const TRAIT_HEAL_SOUND := &"shard_pickup"
const TRAIT_HEAL_PITCH := 0.72
const SECOND_WIND_PITCH := 0.5

# Survival requires at least this many active gameplay seconds AND the finale
# boss defeated. The menu advertises five minutes, so keep 300 for builds.
@export var survival_duration: float = 300.0
# The starting world's map (spawn stages, music; the fallback map of every
# area without its own AreaDefinition.map). STARTING WORLD ROUTING: an arena
# whose `map` was never assigned (arena.tscn stores no value) serves the
# validated session world when it is listed in `served_worlds`; ASSIGNING
# `map` (an inherited arena scene storing its own value, or a caller before
# the arena enters the tree) pins this arena to that world, and run entry
# refuses any other selection as world_not_served. See _enter_tree.
@export var map: MapDefinition = preload("res://data/maps/desert_dunes.tres"):
	set(value):
		map = value
		if not _routing_map:
			map_pinned = true
# The starting worlds this arena scene can host (arena.tscn: Desert Dunes and
# Necropolis). Each world brings its own home area (MapDefinition.home_area).
@export var served_worlds: Array[MapDefinition] = []
# Infection, cure and XP tuning; a sanitized copy goes into this run's
# RunState. The shared file is never modified.
@export var run_rules: RunRules = preload("res://data/run/standard_run_rules.tres")
# Seeds: 0 randomizes every run; validation and the debug fixture set fixed
# values to reproduce exact offers, drops, arrivals, bosses, oases and areas.
@export var upgrade_seed: int = 0
@export var loot_seed: int = 0
@export var spawn_seed: int = 0
@export var boss_seed: int = 0
@export var oasis_seed: int = 0
@export var area_seed: int = 0
# Mutation pool offers (MutationState OFFERS): its own stream, independent of
# upgrades, loot and events.
@export var mutation_seed: int = 0
# Cure-economy and oasis-reward tuning (read-only; models use copies).
@export var cure_economy_rules: CureEconomyRules = preload("res://data/run/standard_cure_economy_rules.tres")
@export var oasis_reward_rules: OasisRewardRules = preload("res://data/run/standard_oasis_reward_rules.tres")
# Insight exploration quest tuning (segment distance, corridor, rewards);
# read-only, the quest works on a sanitized copy.
@export var insight_quest_rules: InsightQuestRules = preload("res://data/insight/insight_quest_rules.tres")
# Prints ONE compact economy summary when the run ends (balancing only).
@export var log_economy_summary: bool = false
# Seconds of EACH half of the area-travel fade. Validation may set 0.0.
@export var travel_fade_seconds: float = 0.35
# Debug fixture: only an explicit fixture in a debug engine allocates hooks.
@export var debug_fixture: bool = false
# Debug fixture only: leave the authored encounters unbound and freed.
@export var debug_skip_encounters: bool = false
# The authored Timed Survival timeline (read-only; the controller sanitizes a
# copy). Validation may assign an instance with other times.
@export var timed_schedule: TimedEventSchedule = preload("res://data/run/standard_timed_events.tres")
# Survive 15 Min's LIST timeline (RunModePolicy.timeline = survival15;
# read-only, sanitized copy in the controller).
@export var timed_schedule_15: TimedEventSchedule = preload("res://data/run/survival15_timed_events.tres")

@onready var player: CharacterBody3D = $Player
@onready var camera: Camera3D = $Player/Camera3D
@onready var spawn_points: Node3D = $SpawnPoints
@onready var enemies: Node3D = $Enemies
@onready var bullets: Node3D = $Bullets
@onready var pickups: Node3D = $Pickups
@onready var effects: Node3D = $Effects
@onready var director: SpawnDirector = $SpawnDirector
@onready var hazards: Node3D = $Hazards
@onready var bosses: Node3D = $BossDirector
@onready var oases: Node3D = $Oases
@onready var areas: AreaController = $Areas
@onready var encounter_root: Node = get_node_or_null(^"Encounters")
@onready var game_ui: CanvasLayer = $GameUI
@onready var hud: Control = $GameUI/RunHUD
@onready var game_over: Control = $GameUI/GameOver
@onready var upgrade_menu: Control = $GameUI/UpgradeMenu
@onready var oasis_menu: Control = $GameUI/OasisRewardMenu
@onready var pause_menu: Control = $GameUI/PauseMenu

var flow: RunFlow
# Read-only numeric view of the flow (debug/test contract: 0 = PLAYING).
var flow_state: int:
	get:
		return int(flow.state) if flow != null else int(RunFlow.State.PLAYING)
var run_state: RunState

var combat: CombatController
# The run's Ultimate (see UltimateController); ultimate_loadout is the id
# frozen at run start (&"" = NONE).
var ultimates: UltimateController
var ultimate_loadout: StringName = &""
var cures: CureController
# Collectible enemy-kill XP (see MutationShardController).
var shards: MutationShardController
# The Resonance Gland drop and buff (see ResonanceGlandController).
var resonance: ResonanceGlandController
# Physical Coin pickups (see COIN REWARDS and CoinDropController).
var coins: CoinDropControllerScript
# Physical medkits (see MEDKITS in _compose_controllers; player health).
var medkits: MedkitDropControllerScript
var level_ups: LevelUpController
var mutation: MutationController
var oasis: OasisController
var optional_boss: OptionalBossController
var discovery: DiscoveryController
var travel: TravelController
var reward_chests: RewardChestController
# The REVEAL modal (Reward Presentation): chest summaries and permanent
# unlock notices; presents outcomes, grants nothing (see REWARD REVEAL).
var reward_reveal: RewardRevealController
# Timed Survival only (null in Endless).
var timed_events: TimedEventController
# The world's Necromancer pressure (null unless its map has a plan).
var necromancers: NecromancerControllerScript
# The world's Demi-mutated Reaper arrivals (null unless its map has a plan).
var demi_reapers: DemiReaperControllerScript
# The world's Endless procession horde (null unless its map has a plan and
# the run is Endless).
var horde: NecropolisHordeControllerScript
var encounters: Array[RunEncounter] = []
var encounter_context: EncounterContext
var debug_hooks: RefCounted
# This run's meta-progression record (see META PROGRESSION).
var progress_run: ProgressRun
# ACHIEVEMENT REPORTING: every achievement fact of this Arena (kills, bosses,
# the hunter, milestones, active time) goes through an AchievementReporter
# bound to progress_run (achievements()). Injectable: a non-null value here
# replaces the run's own reporter (tests, tools). Economy, Coin claims and
# the result itself stay on progress_run.
var achievement_reporter: AchievementReporter = null
var _run_reporter: AchievementReporter = null
# PERMANENT SKILL TREE BUILD (docs/ARCHITECTURE.md "Skill trees"): the
# independent, immutable snapshot of the SPAWNED character's permanent stats,
# captured ONCE in _ready (GameProgress.capture_run_build) and handed as plain
# numbers to the Player (walking, weapon damage via UpgradeState) and the
# run's MutationState (Mutation Shard collection radius). A purchase or respec
# afterwards never reaches this run; Restart builds a new Arena and captures
# a fresh snapshot.
const SkillTreeBuild := preload("res://scripts/progression/skill_trees/skill_tree_build.gd")
var meta_build: SkillTreeBuild
# PASSIVES (docs/ARCHITECTURE.md "Passives"): the run's equipped passives FROZEN
# in meta_build (equipped_passives) drive ONE PassiveController, composed
# right after the Ultimates and stepped right after them in the PLAYING
# physics step. UpgradeState.bind_passives() adds the improvement card of
# each equipped passive to this run's pool once.
const PassiveControllerScript := preload("res://scripts/passives/passive_controller.gd")
var passives: Node

# What this run's MODE switches on or off (see RUN MODE POLICY). Rebuilt from
# RunSession.selected_mode by every new Arena (start and Restart).
var mode_policy: RunModePolicy = RunModePolicy.new()

# Run statistics. A reloaded Arena begins with zero time, zero kills, level 1.
var is_survival := false
var elapsed_time: float = 0.0
var kill_count: int = 0
# Diagnostics (tests): accepted kills classified as a regular DIRECT weapon
# kill (Ultimate kill charge); gameplay never reads it.
var direct_weapon_kills: int = 0
# Scheduled-boss kills only (optional bosses are counted by their owner).
var boss_kills: int = 0
# ENEMY INTERACTIONS (_on_enemy_effect_death): kills of a
# player-caused poison chain (also inside kill_count), separate assist credit
# (never inside kill_count), pure enemy kills that earned nothing, and
# refused replayed notices of those routes.
var causal_chain_kills: int = 0
var assist_kills: int = 0
var enemy_effect_kills_unrewarded: int = 0
var enemy_effect_notices_refused: int = 0
# Genuine deaths of Necromancer-raised Walkers (reward-free branch) and
# replayed notices of such a death that were refused.
var raised_minion_deaths: int = 0
var raised_minion_notices_refused: int = 0
# RECOVERY TRAITS (diagnostics; gameplay never reads them): accepted kills fed
# to the Vampirism counter, kill heals that restored health and their HP, and
# Second Wind rescues announced on the HUD.
var trait_credited_kills: int = 0
var trait_kill_heals: int = 0
var trait_kill_heal_hp: float = 0.0
var second_wind_feedbacks: int = 0
# Endless time-based difficulty level from the director (HUD only).
var difficulty_level: int = 1
# Why the run was lost: &"health" (player health: HP reached zero), &"infection"
# (the countdown ran out) or &"hit" (an infecting hit's penalty emptied the
# countdown). Empty for victories.
var defeat_cause: StringName = &""
var controller_pauses: int = 0
# Result screens actually shown (exactly one per finished run).
var results_shown: int = 0
# Victory results music requests made by THIS run (0 or 1; see VICTORY
# RESULTS MUSIC) and the GameAudio generation that owns it (-1 = none).
var victory_music_requests: int = 0
var _victory_music_generation: int = -1

var _result_victory := false
# SECURED FINALE state (see the header).
var victory_secured := false
var finale_chest_id: int = 0
var secured_time: float = 0.0
var secured_retired: int = 0
var _secured_settle: float = -1.0
# The explicit finish hold completed while shard XP or its choices were still
# owed: the run finishes on its own once they settled (no second hold).
var secured_finish_requested := false
# Defeat/hit requests refused after the secured victory (diagnostics).
var stale_outcomes_refused: int = 0
var _progress_committed := false
var _controller_pause_pending := false
var _controller_pause_requested := false
# Modal owners in registration order; entering one hides every other one.
var _modals: Array[RunModal] = []
# Registered encounter modals and the one that requested ENCOUNTER last.
var _encounter_modals: Array[EncounterModal] = []
var _active_encounter_modal: EncounterModal
# Run-start gate (see META PROGRESSION): evaluated once per Arena.
var _start_gate_done := false
var _start_bypass := false
# RUN ENTRY GATE (see _enter_tree): true = this arena refused to start.
var entry_refused := false
var entry_refusal: StringName = &""
# The guaranteed hunter's run-level reward/fact owner (Endless map 1).
var hunter_boss: HunterBossController
# STARTING WORLD ROUTING (see `map`): true once `map` was assigned from
# outside the routing step; _routing_map marks the routing step's own write.
var map_pinned := false
var _routing_map := false
# The starting world's own home area (sanitized MapDefinition.home_area, or
# null for the arena's default home, the Desert surface).
var home_area: AreaDefinition
# False when the starting world has no Insight stations (MapDefinition
# insight_sites): no site, quest line, chest offer, summon or Insight card.
var world_insight := true
# True when the starting world's own encounters use the Insight rank
# (MapDefinition.insight_encounters) in a mode with optional events.
var world_insight_encounters := false
# The HUD objective source text (RunModePolicy.hud_objective, or
# REGULAR_FINALE_OBJECTIVE when the regular boss is the Survive 15 Min finale).
var hud_objective := ""


func _enter_tree() -> void:
	# Children are not ready yet, so the Player still reads the gated choice.
	if _start_gate_done:
		return
	_start_gate_done = true
	# RUN ENTRY GATE (content readiness, lock): the session's selected
	# starting world must be a registered, AVAILABLE and CONTENT-READY world
	# that THIS arena actually serves. A forged or stale selection (an unready
	# world, earned or not) is REFUSED: nothing of the run is composed and
	# the arena returns to the title. It is never silently replaced by Desert
	# Dunes or launched as an empty map. Only a debug fixture may bypass a lock
	# (never readiness), which taints that run as before. The arena's own
	# `map` export keeps its shipped lock fallback (resolve_run_start: the
	# first available READY world); the world it finally serves must then BE
	# the validated selection, otherwise the entry is refused (MISMATCH).
	# Every starting world hosts every run mode.
	var bypass_allowed := debug_fixture and OS.is_debug_build()
	var entry: Dictionary = GameProgress.check_run_entry(RunSession.selected_map_id, &"", bypass_allowed)
	if not bool(entry.get("ok", false)):
		_mark_entry_refused(StringName(entry.get("reason", &"refused")))
		return
	# STARTING WORLD ROUTING: an unpinned arena serves the validated selection
	# when it lists it in served_worlds. A pinned arena (or a selection it does
	# not list) keeps its own `map`, so the served check below refuses it.
	if not map_pinned:
		var routed := served_world(RunSession.selected_map_id)
		if routed != null:
			_routing_map = true
			map = routed
			_routing_map = false
	var start: Dictionary = GameProgress.resolve_run_start(RunSession.selected_character,
		map.id if map != null else &"", bypass_allowed)
	RunSession.selected_character = int(start.character_index)
	_start_bypass = bool(start.bypass)
	var fallback: Variant = start.get("fallback_map", null)
	if not bool(start.map_available) and fallback is MapDefinition:
		map = fallback
	# The world this arena finally serves must BE the validated selection; the
	# central policy answers MISMATCH (world_not_served) otherwise.
	if map == null:
		_mark_entry_refused(RUN_ENTRY_POLICY.MISMATCH)
		return
	var served: Dictionary = GameProgress.check_run_entry(RunSession.selected_map_id, map.id, bypass_allowed)
	if not bool(served.get("ok", false)):
		_mark_entry_refused(StringName(served.get("reason", RUN_ENTRY_POLICY.MISMATCH)))


func served_world(map_id: StringName) -> MapDefinition:
	# The listed starting world with this id, or null (see served_worlds).
	for world in served_worlds:
		if world != null and world.id == map_id:
			return world
	return null


func _mark_entry_refused(reason: StringName) -> void:
	entry_refused = true
	entry_refusal = reason
	RunSession.last_entry_refusal = reason


func _ready() -> void:
	if entry_refused:
		_refuse_entry()
		return
	if debug_fixture and OS.is_debug_build():
		debug_hooks = load(DEBUG_HOOKS_SCRIPT).new(self)
	# STARTING WORLD HOME: a world with its own home area (the Necropolis)
	# begins at that area's arrival point, BEFORE any controller reads the
	# player position. The Desert keeps the scene's start (0, 0.05, 0).
	home_area = map.home_area.sanitized() if map != null and map.home_area != null else null
	world_insight = map == null or map.insight_sites
	if home_area != null and home_area.has_arrival_point:
		player.global_position = home_area.arrival_point + Vector3.UP * AreaController.ARRIVAL_HEIGHT
	flow = RunFlow.new(_on_flow_entered)
	# Player._ready() already applied the persistent character choice. Run
	# statistics, ranks and models are local and reset by a scene reload.
	run_state = RunState.new(run_rules)
	mode_policy = RunModePolicy.for_mode(RunSession.selected_mode)
	world_insight_encounters = map != null and map.insight_encounters and mode_policy.optional_events
	hud_objective = mode_policy.hud_objective
	# The Arena's survival flag means "a timed victory" (timer AND finale):
	# Survive 5 Min and Survive 15 Min. Everything mode-specific below reads
	# explicit policy flags (see RUN MODE POLICY / SURVIVE 15 MIN).
	is_survival = mode_policy.timed_victory
	if mode_policy.survival_seconds > 0.0:
		survival_duration = mode_policy.survival_seconds
	# PERMANENT SKILL TREE BUILD: snapshot BEFORE the run record opens, for
	# the character the Player actually spawned (after the run-start gate).
	meta_build = GameProgress.capture_run_build(player.character.id) as SkillTreeBuild
	if meta_build == null:
		# Defensive fallback: still the spawned character's PLAIN base profile.
		meta_build = SkillTreeBuild.new(player.character.id, 1.0, 1.0, 1.0, {}, {}, [],
			player.character.base_stat_profile())
	player.apply_meta_build(meta_build)
	hud.set_portrait(GameProgress.equipped_portrait(player.character))
	# CHARACTER BASE STATS (docs/ARCHITECTURE.md "Character base
	# stats"): the SAME frozen snapshot binds the run's authoritative maximum
	# HP (base x (1 + Vitality); the run starts full), armour and Luck ONCE,
	# before the first gameplay step and before the Coin / Medkit controllers
	# are composed (they read the bound Luck). The Player already took the
	# base walking speed in apply_meta_build. Restart = new Arena = new capture.
	# CARDLESS TRAITS: the bound maximum is run_max_hp() (the frozen traits'
	# max_hp factor applied once, e.g. Glass Cannon); equal to max_hp() without
	# a trait. The bound armour is run_armour() (Iron Skin's points added once
	# under the same 50 % cap); equal to armour() without a trait. The Player
	# reads this RunState's live hp / max_hp for its trait conditions (Last
	# Stand, Berserker), never the profile. The bound Luck is run_luck()
	# (Gambler's relative Luck points added once like Fortune, clamped); equal
	# to luck() without such a trait.
	run_state.bind_character_stats(meta_build.run_max_hp(), meta_build.run_armour(), meta_build.run_luck())
	player.bind_trait_health(run_state)
	# RECOVERY TRAITS: the SAME frozen trait set binds Soul Collector's run XP
	# bonus and Second Wind's one rescue ONCE (both 0 without those traits, so
	# such a run is unchanged). Travel keeps this RunState and never rebinds.
	var frozen_traits: RefCounted = meta_build.traits()
	run_state.bind_recovery_traits(float(frozen_traits.call("run_xp_bonus")),
		float(frozen_traits.call("rescue_health")), int(frozen_traits.call("rescue_charges")))
	# PURIFIED BLOOD: the same frozen set binds the infected countdown's speed
	# ONCE (1.0 without the trait: unchanged). Travel keeps it; Restart is a
	# new RunState.
	run_state.bind_infection_countdown_rate(float(frozen_traits.call("infection_countdown_rate")))
	run_state.mutations.set_meta_shard_radius_multiplier(meta_build.shard_radius_multiplier())
	# SHARED PROGRESSION (docs/ARCHITECTURE.md "Shared progression"): the SAME
	# frozen snapshot binds the global effects ONCE, before anything can
	# collect, trade or present a Cure: pouch capacity first, then exactly one
	# packed Cure for this new run (not a pickup: no telemetry, recovery,
	# XP or currency), and the permanent Insight rank (the quest ledger stays
	# fresh and empty). The level-up reroll permission is bound right after
	# the controllers exist (_compose_controllers below).
	run_state.bind_meta_supplies(meta_build.cure_capacity(), meta_build.starting_cures())
	run_state.insight.bind_permanent_rank(meta_build.insight_rank())
	_begin_progress_run()
	player.upgrades.allow_disabled_upgrades = debug_hooks != null
	# Mode-excluded cards (Timed Survival: Insight) BEFORE any offer exists. A
	# world without Insight stations excludes the Insight card as well.
	var excluded_stats := PackedStringArray(mode_policy.excluded_upgrade_stats)
	if not world_insight and not excluded_stats.has(RunModePolicy.INSIGHT_STAT):
		excluded_stats.append(RunModePolicy.INSIGHT_STAT)
	player.upgrades.set_excluded_stats(excluded_stats)
	player.upgrades.bind_mutations(run_state.mutations)
	# PASSIVES: only the frozen, valid loadout gets its card into the pool.
	player.upgrades.bind_passives(meta_build.equipped_passives())
	# ULTIMATE LOADOUT: the session's request for THIS character, validated by
	# the one gate (locked, unknown, corrupt or cross-character -> NONE) and
	# frozen for the whole run; an unlock earned during the run never equips.
	ultimate_loadout = GameProgress.resolve_ultimate(player.character.id,
		RunSession.get_ultimate(RunSession.selected_character))
	# Debug fixture only (like the start-gate lock bypass, the run is tainted):
	# a LOCKED request may still equip, but only an Ultimate of THIS character.
	if debug_hooks != null and ultimate_loadout == &"":
		ultimate_loadout = StringName(debug_hooks.call(&"fixture_ultimate", player.character.id,
			RunSession.get_ultimate(RunSession.selected_character)))
	_compose_controllers()
	run_state.mutations.modifiers_changed.connect(_sync_mutation_shard_bonus)
	oasis.set_events_enabled(mode_policy.optional_events)
	discovery.events_enabled = mode_policy.optional_events and world_insight
	reward_chests.insight_offers_enabled = mode_policy.optional_events and world_insight
	pause_menu.toggle_requested.connect(toggle_pause)
	pause_menu.restart_requested.connect(leave_paused_run.bind(true))
	pause_menu.title_requested.connect(leave_paused_run.bind(false))
	player.contact_protection_ended.connect(_on_contact_protection_ended)
	Input.set_custom_mouse_cursor(CROSSHAIR, Input.CURSOR_ARROW, Vector2(16, 16))
	spawn_points.update_positions(camera, player.global_position.y)

	# The home area is loaded synchronously, so its floor exists before the
	# first physics step. It uses this arena's `map` export as fallback; a
	# starting world with its own home area (the Necropolis) begins there.
	areas.configure(player, map, area_seed, home_area)
	areas.set_travel_enabled(mode_policy.optional_events)
	# The director announces every enemy before it enters the tree.
	director.enemy_spawned.connect(_on_enemy_spawned)
	director.configure(player, camera, spawn_points, enemies, areas.get_map(), spawn_seed,
		run_state.rules.rescue_health_multiplier)
	director.set_pacing_scale(mode_policy.director_pacing_scale)
	hazards.ground_reference = player
	# The boss director hands the music back to the CURRENT area's cue after
	# a boss dies.
	var map_cue: StringName = areas.get_music_cue()
	# WORLD REGULAR BOSS: the starting world's own regular boss (MapDefinition.
	# regular_boss, the Necropolis Gravekeeper) replaces the director's default
	# BEFORE configure() sanitizes it; null keeps the Dune Abomination.
	if map != null and map.regular_boss != null:
		bosses.boss_definition = map.regular_boss
	# WORLD OPTIONAL BOSS: the world's own optional boss (the Necropolis
	# Forgotten King) replaces the Saint BEFORE configure() sanitizes it.
	var world_optional := map != null and map.optional_boss != null
	if world_optional:
		bosses.optional_definition = map.optional_boss
	bosses.configure(player, camera, director, hazards, map_cue, is_survival,
		maxf(0.1, survival_duration), boss_seed)
	# WORLD BOSS MUSIC: the regular boss of this world may carry its own theme.
	bosses.set_regular_boss_music_cue(map.regular_boss_music_cue if map != null else &"")
	# The optional summon is reached only through an Insight station, or
	# through the world's own optional-boss encounter.
	bosses.apply_mode_policy(mode_policy.scheduled_boss_events,
		mode_policy.optional_events and (world_insight or world_optional), mode_policy.finale_lead_seconds)
	if world_optional:
		optional_boss.configure_world_boss(map.optional_boss)
	# SURVIVE 15 MIN: the midboss plan BEFORE the hunter is armed as finale.
	if not mode_policy.midboss_times.is_empty():
		bosses.apply_survival_plan(mode_policy.midboss_times, mode_policy.midboss_latest_start,
			mode_policy.finale_relief_seconds, mode_policy.midboss_max_attempts)
		bosses.plan_midboss_skipped.connect(_on_midboss_skipped)
	# The guaranteed hunter (Endless, the map named by BossEventRules; the
	# Survive 15 Min finale on the same map). Every other world's Survive 15
	# Min finale is the regular boss in the SAME finale slot (REGULAR FINALE).
	var map_id: StringName = map.id if map != null else &""
	if not bosses.apply_hunter_policy(mode_policy.hunter_event, map_id) and mode_policy.hunter_finale \
			and bosses.apply_regular_finale(map_id):
		hud_objective = REGULAR_FINALE_OBJECTIVE
	_compose_necromancers()
	_compose_demi_reapers()
	_compose_horde()
	_apply_area_context(false)
	_bind_encounters()
	refresh_hud()

	# GameAudio survives this scene. Cut stingers or enemy sounds left over
	# from a previous run, then start the starting area's music from bar one.
	GameAudio.stop_gameplay_sfx()
	if map_cue != &"":
		GameAudio.play_music(map_cue)
	else:
		GameAudio.stop_music(0.6)
	GameInput.active_controller_lost.connect(_on_active_controller_lost)
	GameInput.aim_source_changed.connect(_on_aim_source_changed)
	# The button that started the run must be released before it can act as
	# Attack/Interact in this new arena.
	GameInput.suppress_held_gameplay_actions()
	_apply_gameplay_cursor()


func _compose_controllers() -> void:
	var root := Node.new()
	root.name = "Controllers"
	add_child(root)
	combat = CombatController.new()
	combat.name = "Combat"
	root.add_child(combat)
	combat.setup(flow, run_state, player, enemies, bullets, effects, hazards, hud)
	combat.hit_accepted.connect(_on_hit_accepted)

	# ULTIMATES (scripts/ultimates/ultimate_controller.gd): composed right
	# after combat. Its SFX sink is the existing voice pool; qualified combat
	# seconds (permanent economy) go to this run's ProgressRun (the
	# authoritative fact emitter).
	ultimates = UltimateController.new()
	ultimates.name = "Ultimates"
	root.add_child(ultimates)
	ultimates.setup(flow, run_state, player, enemies, effects, combat, ultimate_loadout, GameAudio.play_sfx,
		_on_qualified_seconds)
	# OVERDRIVE: the run's frozen trait set binds the charge gain ONCE, before
	# the first step (1.0 without the trait: unchanged).
	if meta_build != null:
		ultimates.bind_charge_gain(float(meta_build.traits().call("ultimate_charge_factor")))
	ultimates.changed.connect(refresh_hud)

	# PASSIVES (scripts/passives/passive_controller.gd): the frozen loadout of
	# this run's build; no input, no Ultimate interaction, its own SFX budget.
	passives = PassiveControllerScript.new()
	passives.name = "Passives"
	root.add_child(passives)
	passives.call("setup", flow, player, meta_build.equipped_passives() if meta_build != null else [],
		GameAudio.play_sfx)
	# Scrap Guardians: an equipped Scrap Guardians effect intercepts hostile
	# projectiles (null otherwise: the pool then never asks for a shield).
	combat.set_projectile_interceptor(passives.call("projectile_interceptor"))

	cures = CureController.new()
	cures.name = "Cures"
	root.add_child(cures)
	cures.setup(flow, run_state, player, pickups, director, areas, hud, cure_economy_rules, loot_seed)
	cures.infection_cleared.connect(notify_infection_cleared)
	cures.changed.connect(refresh_hud)

	# MUTATION SHARDS: enemy-kill XP is dropped by the kill pipeline and paid
	# only on collection (scripts/shards/mutation_shard_controller.gd).
	shards = MutationShardController.new()
	shards.name = "Shards"
	root.add_child(shards)
	shards.setup(flow, run_state, player, camera, areas, check_level_up)
	shards.changed.connect(refresh_hud)

	# RESONANCE GLAND: an ordinary kill may drop one (own RNG stream derived
	# from the loot seed, own gates); walking over it widens the shard
	# collection radius for 30 active seconds and, for the same time and
	# radius, pulls usable ground Cures and other glands of the current area
	# to the player (the cures are a narrow pull service; collection stays
	# CureController.collect_touching)
	# (scripts/resonance/resonance_gland_controller.gd).
	resonance = ResonanceGlandController.new()
	resonance.name = "Resonance"
	root.add_child(resonance)
	resonance.setup(flow, player, areas, loot_seed, cures)
	resonance.changed.connect(refresh_hud)

	# COIN REWARDS: physical Coin pickups (own RNG stream derived from the loot
	# seed, never the XP / Cure / Resonance streams). Its pickup radius is the
	# Resonance Gland's collection radius of the same step (1.75 m, 7.0 m while
	# resonant); every Coin is paid only through THIS run's ProgressRun
	# (scripts/coins/coin_drop_controller.gd).
	coins = CoinDropControllerScript.new()
	coins.name = "Coins"
	root.add_child(coins)
	coins.setup(flow, player, camera, areas, loot_seed, progress_run, resonance.collection_radius)
	# Character base stats: the run's bound character Luck scales the ONE Coin roll.
	coins.bind_luck(run_state.get_luck_bonus())

	# MEDKITS (player health): physical bandage kits that heal HEALTH only (own RNG
	# stream derived from the loot seed, never the XP / Cure / Resonance /
	# Coin / Oasis streams; the Coin drop's frozen eligibility; the same
	# Resonance-consistent pickup radius; scripts/medkits/).
	medkits = MedkitDropControllerScript.new()
	medkits.name = "Medkits"
	root.add_child(medkits)
	medkits.setup(flow, run_state, player, camera, areas, loot_seed, resonance.collection_radius)
	medkits.flash_sink = Callable(hud, &"flash")
	medkits.changed.connect(refresh_hud)

	level_ups = LevelUpController.new()
	level_ups.name = "LevelUps"
	root.add_child(level_ups)
	level_ups.setup(flow, player, run_state, upgrade_menu, upgrade_seed)
	# Shared node shared.rerolls, frozen with this run's build (0 = locked).
	level_ups.bind_reroll_permission(meta_build.rerolls_per_run() if meta_build != null else 0)
	level_ups.resolved.connect(_resume_after_modal)
	level_ups.changed.connect(refresh_hud)

	# Menu creation order defines GameUI order: MutationMenu, then the
	# discovery card (later = receives Escape first, as before).
	mutation = MutationController.new()
	mutation.name = "Mutation"
	root.add_child(mutation)
	mutation.setup(flow, player, run_state, game_ui, mutation_seed)
	mutation.total_shard_bonus = shards.get_xp_bonus_percent
	mutation.resolved.connect(_resume_after_modal)
	mutation.changed.connect(_on_mutations_changed)

	optional_boss = OptionalBossController.new()
	optional_boss.name = "OptionalBoss"
	root.add_child(optional_boss)
	optional_boss.setup(flow, run_state, bosses, areas, cures, hud, get_elapsed_time, _summon_block_reason)
	optional_boss.reward_committed.connect(_on_optional_boss_reward)

	# THE HUNTER (scripts/boss/hunter_boss_controller.gd): its reward chest and
	# its progression fact; the BossDirector owns the event itself.
	hunter_boss = HunterBossController.new()
	hunter_boss.name = "HunterBoss"
	root.add_child(hunter_boss)
	hunter_boss.setup(flow, bosses, hud, get_elapsed_time)
	hunter_boss.victory_committed.connect(_on_hunter_victory)

	discovery = DiscoveryController.new()
	discovery.name = "Discovery"
	root.add_child(discovery)
	discovery.setup(flow, run_state, player, areas, hud, optional_boss, game_ui, area_seed,
		interaction_block_reason, _check_survival_victory)
	discovery.resolved.connect(_resume_after_modal)
	discovery.changed.connect(refresh_hud)
	level_ups.upgrade_applied.connect(discovery.on_upgrade_applied)
	# Insight quest: rewards are collectible Shard deposits; stations keep
	# clear of the other event spaces (never of themselves).
	discovery.shards = shards
	discovery.configure_quest(insight_quest_rules)
	discovery.field.reserved_points_provider = _reserved_points_except_insight

	oasis = OasisController.new()
	oasis.name = "Oasis"
	root.add_child(oasis)
	# The reward pool's world effects reuse the existing owners as narrow
	# services (shard deposit, the oasis ground Cure, the Resonance buff).
	oasis.setup(flow, run_state, player, oases, oasis_menu, hud, oasis_reward_rules, oasis_seed,
		shards, cures, resonance)
	oasis.infection_cleared.connect(notify_infection_cleared)
	oasis.resolved.connect(_resume_after_modal)
	oasis.changed.connect(refresh_hud)

	travel = TravelController.new()
	travel.name = "Travel"
	root.add_child(travel)
	travel.setup(flow, areas, player, camera, spawn_points, director, combat, run_state, hud,
		travel_fade_seconds, travel_block_reason, sealed_portal_caption)
	travel.arrived.connect(_on_area_arrived)
	travel.entered.connect(_on_area_entered)
	travel.resolved.connect(_resume_after_modal)
	travel.changed.connect(_on_presentation_changed)

	# Examining a site interrupts partial channels (portal first, then oasis),
	# so closing the card never activates either under the player.
	discovery.add_channel_interrupt(travel.interrupt_channel)
	discovery.add_channel_interrupt(oasis.interrupt_channel)

	# REWARD REVEAL (Reward Presentation): the REVEAL modal owner, composed
	# right BEFORE the reward chests (which stay the last controller). Its
	# view joins GameUI after every other menu, so it receives Escape first.
	reward_reveal = RewardRevealController.new()
	reward_reveal.name = "RewardReveal"
	root.add_child(reward_reveal)
	reward_reveal.setup(flow, progress_run, game_ui, _reveal_next_step, GameAudio.play_sfx)
	reward_reveal.resolved.connect(_resume_after_modal)

	# Reward chests are composed LAST: of all interact owners this one gets
	# the press first and consumes it only when it opened a chest (see
	# scripts/rewards/reward_chest_controller.gd INTERACTION).
	reward_chests = RewardChestController.new()
	reward_chests.name = "RewardChests"
	root.add_child(reward_chests)
	# An owed chest blessing is paid through the run's ONE blessing owner.
	reward_chests.setup(flow, run_state, player, areas, cures, hud, check_level_up, _reserved_points,
		oasis.grant_blessing, oasis.blessings)
	reward_chests.changed.connect(refresh_hud)
	# OPENING ORDER 1b: the reveal is reserved BEFORE any payout effect and
	# completed with the actual outcome (`opened`), see RewardRevealController.
	reward_chests.begin_presentation = reward_reveal.reserve_chest
	reward_chests.opened.connect(reward_reveal.on_chest_opened)
	# Shared progression: the Cistern chest's Coins / Skill Points are claimed through
	# THIS run's ProgressRun only (verified clear + chest identity, once).
	reward_chests.claim_trial = _claim_trial_reward
	# Coin Rewards: a boss chest's 100 Coins are claimed through THIS run's
	# ProgressRun only (verified boss token + the chest's own key, once).
	reward_chests.claim_boss_coins = _claim_boss_coins
	optional_boss.reward_chests = reward_chests
	hunter_boss.reward_chests = reward_chests
	if mode_policy.timed_events:
		# Timed Survival's authored timeline, placed BEFORE the chests so the
		# chest controller stays the last child (first interact receiver).
		timed_events = TimedEventController.new()
		timed_events.name = "TimedEvents"
		root.add_child(timed_events)
		root.move_child(timed_events, reward_chests.get_index())
		var long_timeline := mode_policy.timeline == RunModePolicy.TIMELINE_SURVIVAL_15
		var schedule_data := timed_schedule_15 if long_timeline else timed_schedule
		# WORLD TIMELINES (MapDefinition): a world with its own timeline (the
		# Necropolis Death March) replaces the shared Desert beats; null keeps them.
		var world_schedule: TimedEventSchedule = null
		if map != null:
			world_schedule = map.timed_schedule_15 if long_timeline else map.timed_schedule
		if world_schedule != null:
			schedule_data = world_schedule
		timed_events.setup(flow, run_state, player, camera, director, bosses, enemies, hud, reward_chests,
			schedule_data, maxf(0.1, survival_duration), spawn_seed)
	_modals = [level_ups, oasis, mutation, discovery, reward_reveal]
	for modal in _modals:
		modal.set_music_ducked = GameAudio.set_music_ducked

	if debug_hooks != null:
		combat.debug_guard = debug_hooks
		discovery.debug_enabled = true
		travel.debug_enabled = true


func _compose_necromancers() -> void:
	# Only a world with a NecromancerPlan gets the controller (every mode). It
	# needs the configured director, so it is composed after it, and placed
	# before the reward chests, which stay the last controller.
	if map == null or map.necromancer_plan == null:
		return
	necromancers = NecromancerControllerScript.new()
	necromancers.name = "Necromancers"
	var root := get_node(^"Controllers")
	root.add_child(necromancers)
	root.move_child(necromancers, reward_chests.get_index())
	necromancers.setup(director, player, enemies, map, get_elapsed_time, _necromancer_pause_reason, spawn_seed)


func _compose_demi_reapers() -> void:
	# Only a world with a DemiReaperPlan gets the controller (every mode),
	# composed after the director and placed before the reward chests. Its
	# arrivals share the Necromancers' pressure windows (boss, due victory,
	# arrival holds, encounter activity).
	if map == null or map.demi_reaper_plan == null:
		return
	demi_reapers = DemiReaperControllerScript.new()
	demi_reapers.name = "DemiReapers"
	var root := get_node(^"Controllers")
	root.add_child(demi_reapers)
	root.move_child(demi_reapers, reward_chests.get_index())
	demi_reapers.setup(director, map, get_elapsed_time, _necromancer_pause_reason)


func _compose_horde() -> void:
	# Only a world with a NecropolisHordePlan, and only in Endless: the Timed
	# modes, the Desert Dunes and the Cistern never get a procession horde.
	# Composed after the director, placed before the reward chests.
	if map == null or map.horde_plan == null or mode_policy.mode != RunModePolicy.MODE_ENDLESS:
		return
	horde = NecropolisHordeControllerScript.new()
	horde.name = "NecropolisHorde"
	var root := get_node(^"Controllers")
	root.add_child(horde)
	root.move_child(horde, reward_chests.get_index())
	horde.setup(director, player, hud, map, get_elapsed_time, _horde_block_reason,
		Callable(bosses, &"next_boss_time"), spawn_seed)


func _horde_block_reason() -> StringName:
	# The windows in which no horde rolls or runs (see NecropolisHordeController
	# WHEN). Like _necromancer_pause_reason, except that the horde's OWN
	# arrival hold never blocks itself. Internal ids, never shown.
	if _boss_blocks():
		return &"boss"
	if is_victory_due():
		return &"victory"
	if director.timeline_hold or director.is_arrival_held_by_other(NecropolisHordeControllerScript.OWNER):
		return &"arrival_hold"
	for encounter in encounters:
		if not encounter.activity_block_reason().is_empty():
			return &"encounter"
	return &""


func _necromancer_pause_reason() -> StringName:
	# Pressure windows in which no caster arrives and no grave is raised (see
	# NecromancerController PRESSURE WINDOWS). Internal ids, never shown.
	if _boss_blocks():
		return &"boss"
	if is_victory_due():
		return &"victory"
	if director.timeline_hold or director.is_arrival_held():
		return &"arrival_hold"
	for encounter in encounters:
		if not encounter.activity_block_reason().is_empty():
			return &"encounter"
	return &""


func _bind_encounters() -> void:
	# Authored encounters (children of the Encounters node) share ONE context.
	# The base arena works without any (alternative arenas and tests).
	encounter_context = EncounterContext.new()
	encounter_context.flow = flow
	encounter_context.run_state = run_state
	encounter_context.player = player
	encounter_context.director = director
	encounter_context.bosses = bosses
	encounter_context.areas = areas
	encounter_context.hud = hud
	encounter_context.cures = cures
	encounter_context.reward_chests = reward_chests
	encounter_context.clock = get_elapsed_time
	encounter_context.request_level_up = check_level_up
	encounter_context.refresh_portal = travel.refresh_portal_visual
	encounter_context.blessings = oasis.blessings
	encounter_context.request_modal = _request_encounter_modal
	encounter_context.grant_blessing = oasis.grant_blessing
	encounter_context.interaction_blocker = interaction_block_reason
	encounter_context.activity_blocker = _encounter_activity_block_reason
	encounter_context.reserved_points = _reserved_points
	encounter_context.interrupt_channels = _interrupt_channels
	encounter_context.request_travel = travel.begin_scripted_travel
	encounter_context.seed_value = area_seed
	encounter_context.spacing = EncounterSpacing.new()
	encounter_context.debug_enabled = debug_hooks != null
	if encounter_root == null:
		return
	# WORLD ENCOUNTERS (MapDefinition.encounters): the starting world's own
	# authored encounters join the Encounters node first, so the same skip,
	# binding and area rules below apply to them.
	if map != null:
		for packed in map.encounters:
			var world_node: Node = packed.instantiate() if packed != null else null
			if world_node is RunEncounter:
				encounter_root.add_child(world_node)
			elif world_node != null:
				world_node.free()
	# A mode without optional events (Timed Survival) never binds authored
	# encounters: they are freed before their first frame, exactly like the
	# debug skip, so no trial, site, marker, prompt or reward can exist.
	var skip_all := not mode_policy.optional_events or (debug_hooks != null and debug_skip_encounters)
	for child in encounter_root.get_children():
		var encounter := child as RunEncounter
		if encounter == null:
			continue
		if skip_all:
			encounter_root.remove_child(encounter)
			encounter.queue_free()
			continue
		encounters.append(encounter)
		encounter.milestone_committed.connect(_on_encounter_milestone)
		encounter.bind_context(encounter_context)
		_register_encounter_modal(encounter.get_modal())


func _register_encounter_modal(modal: EncounterModal) -> void:
	# An encounter's paused choice joins the ordinary modal machinery: the
	# same entry effects, music duck, single resume policy and result
	# cancellation as every controller-owned modal.
	if modal == null or _modals.has(modal):
		return
	modal.flow = flow
	modal.set_music_ducked = GameAudio.set_music_ducked
	modal.resolved.connect(_resume_after_modal)
	modal.changed.connect(refresh_hud)
	_modals.append(modal)
	_encounter_modals.append(modal)


func _request_encounter_modal(modal: EncounterModal) -> bool:
	# EncounterContext.request_modal: only a registered modal, only from a
	# state that may enter ENCOUNTER (PLAYING). A refused request changes
	# nothing.
	if modal == null or not _encounter_modals.has(modal) or not flow.can_enter(RunFlow.State.ENCOUNTER):
		return false
	_active_encounter_modal = modal
	return flow.request(RunFlow.State.ENCOUNTER)


# ------------------------------------------------------------ run flow --

func can_enter_flow(next: RunFlow.State) -> bool:
	return flow.can_enter(next)


func _on_flow_entered(state: int, previous: int) -> void:
	_enter_flow(state, previous)
	# A controller lost behind a modal pauses the run the moment play would
	# resume without it (see CONTROLLER DISCONNECT AND HELD INPUT).
	if (state == RunFlow.State.PLAYING or state == RunFlow.State.SECURED) and int(flow.state) == state \
			and _controller_pause_pending:
		_controller_pause_pending = false
		if GameInput.is_controller_lost():
			_controller_pause_requested = true
			if flow.request(RunFlow.State.PAUSED):
				controller_pauses += 1


func _enter_flow(state: int, previous: int) -> void:
	# Entry effects per state, identical no matter which path led there. Keep
	# them idempotent: PAUSED can be entered from PLAYING or TRANSITION.
	# No rumble may continue under any menu or result.
	if state != RunFlow.State.PLAYING:
		GameInput.stop_rumble()
	match state:
		RunFlow.State.PLAYING:
			pause_menu.hide_menu()
			_hide_modals(null)
			player.combat_enabled = true
			Input.set_custom_mouse_cursor(CROSSHAIR, Input.CURSOR_ARROW, Vector2(16, 16))
			GameAudio.set_music_ducked(false)
			get_tree().paused = false
			# Whatever closed the menu must be released first.
			GameInput.suppress_held_gameplay_actions()
		RunFlow.State.SECURED:
			# The secured finale (see SECURED FINALE): the tree runs so the
			# player can walk and open the chest, but the player is disarmed
			# for good and nothing gated on PLAYING runs.
			pause_menu.hide_menu()
			_hide_modals(null)
			player.combat_enabled = false
			Input.set_custom_mouse_cursor(CROSSHAIR, Input.CURSOR_ARROW, Vector2(16, 16))
			GameAudio.set_music_ducked(false)
			get_tree().paused = false
			GameInput.suppress_held_gameplay_actions()
		RunFlow.State.PAUSED:
			player.combat_enabled = false
			Input.set_custom_mouse_cursor(null)
			get_tree().paused = true
			if previous == RunFlow.State.PLAYING or previous == RunFlow.State.SECURED:
				GameAudio.stop_gameplay_sfx()
				GameAudio.set_music_ducked(true)
			pause_menu.present(_controller_pause_requested)
			_controller_pause_requested = false
		RunFlow.State.TRANSITION:
			# Lock every pause-menu action while Godot replaces the scene.
			pause_menu.set_busy(true)
		RunFlow.State.AREA_TRAVEL:
			player.combat_enabled = false
			# A running Ultimate ends here, without hits or catch-up events;
			# the reached charge progress stays (nothing is refunded).
			ultimates.cancel_for_travel()
			passives.call("cancel_for_travel")
			# Momentum (cardless trait) starts again in the new area.
			player.reset_trait_motion()
			# Flying spits and warnings never cross the fade (hostile projectiles).
			combat.cancel_hostile_for_travel()
			travel.on_travel_entered()
		RunFlow.State.RESULT:
			_enter_result()
		_:
			# A paused choice (UPGRADE, OASIS, MUTATION, DISCOVERY): disarm now,
			# hide every other choice, let the owner open it deferred.
			player.combat_enabled = false
			var owner_modal := _modal_for(state)
			_hide_modals(owner_modal)
			if owner_modal != null:
				owner_modal.enter_modal(previous)
	# Every state shows the cursor except PLAYING with stick aim.
	_apply_gameplay_cursor()


func _modal_for(state: int) -> RunModal:
	# Several encounters may own modals of the shared ENCOUNTER state; the
	# one that requested it is its owner.
	if state == RunFlow.State.ENCOUNTER:
		return _active_encounter_modal
	for modal in _modals:
		if modal.modal_state == state:
			return modal
	return null


func _hide_modals(except: RunModal) -> void:
	for modal in _modals:
		if modal != except:
			modal.hide_modal()


func _enter_result() -> void:
	# Permanently disarm this run's player (a pending pump or volley freezes),
	# cancel every frozen offer, hide live-run widgets and stop the event
	# owners at once (idempotent; repeated in _show_result). A pending travel
	# fade and commit are dropped. The result screen opens deferred, outside
	# the physics callback; only the first accepted outcome reaches this.
	# The frozen run facts are committed first, before any owner shuts down.
	_commit_progress_result()
	player.combat_enabled = false
	# The Ultimate closes for good (effect ended, burns/dashes cleared).
	ultimates.cancel_for_result()
	# Equipped passives stop and hide for good (death, victory, technical end).
	passives.call("cancel_for_result")
	# Every enemy spit and warning ends for good: no hidden hit after RESULT.
	combat.close_hostile_attacks()
	# Gunslinger pixel accents (muzzles, hits, sparks, blasts, foot ring) end.
	combat.clear_attack_presentation()
	for modal in _modals:
		modal.cancel_for_result()
	# No shard is collected or paid after the outcome (a lost run leaves its
	# ground XP uncollected).
	shards.cancel_for_result()
	# The gland ledger closes too: no drop, pickup or buff time after the
	# outcome, and the player's resonance tint is removed.
	resonance.cancel_for_result()
	# COIN REWARDS: no Coin drops or pickups after the outcome; uncollected
	# Coins and unopened chests are never paid automatically.
	coins.cancel_for_result()
	# MEDKITS: no kit drops or heals after the outcome (healing never revives).
	medkits.cancel_for_result()
	reward_chests.cancel_for_result()
	# ...and the secured reward window (if any) closes with the real RESULT:
	# the receipt the result screen reads is final from here on.
	if progress_run != null:
		progress_run.close_reward_window()
	if timed_events != null:
		timed_events.cancel_for_result()
	hud.update_locator(false, Vector2.ZERO)
	hud.hide_event_widgets()
	for encounter in encounters:
		encounter.on_run_result()
	bosses.shutdown()
	travel.cancel_for_result()
	_show_result.call_deferred(_result_victory)


func _resume_after_modal() -> void:
	# THE single resume policy after any paused choice, a reveal or a travel:
	# queued reward reveals first (a chest summary already sits in REVEAL;
	# more entries stay there), then a pending mutation (a due Survival win
	# still wins), then queued level-ups (the tree stays paused, no combat
	# frame in between), else PLAYING (or SECURED after a secured finale:
	# RunFlow.resume_state()).
	if _try_open_reveal():
		return
	if _try_open_mutation():
		return
	if run_state.pending_level_ups > 0:
		if flow.state == RunFlow.State.UPGRADE:
			level_ups.present_next()
		else:
			flow.request(RunFlow.State.UPGRADE)
	else:
		flow.request(flow.resume_state())


func _try_open_reveal() -> bool:
	# REWARD REVEAL: a queued reveal (a permanent unlock notice recorded by
	# GameProgress, or a further entry after the one just closed) opens at a
	# SAFE boundary only: the start of a PLAYING/SECURED frame or this resume
	# policy, never inside the finale frame (RunFlow.is_secure_window_open)
	# and never over PAUSED, RESULT or TRANSITION (can_enter refuses). Inside
	# REVEAL the next entry is shown without leaving it.
	if reward_reveal == null or not reward_reveal.has_pending():
		return false
	if flow.state == RunFlow.State.REVEAL:
		reward_reveal.present_next()
		return true
	if flow.is_secure_window_open() or not flow.can_enter(RunFlow.State.REVEAL):
		return false
	# The same-frame Survival victory keeps its priority (as for mutations).
	if not flow.secured and _check_survival_victory():
		return true
	return flow.request(RunFlow.State.REVEAL)


func _reveal_next_step() -> StringName:
	# What the resume policy opens after the reveals (the Continue label:
	# "Continue to upgrade" only when a level-up choice is truly next).
	if mutation.has_pending_choice():
		return &"mutation"
	if run_state.pending_level_ups > 0:
		return &"upgrade"
	return &"resume"


func _try_open_mutation() -> bool:
	if not mutation.has_pending_choice():
		return false
	if not flow.can_enter(RunFlow.State.MUTATION):
		return false
	# Preserve the existing same-frame Survival victory priority. After a
	# SECURED victory the identity choice still resolves (in SECURED).
	if not flow.secured and _check_survival_victory():
		return true
	return flow.request(RunFlow.State.MUTATION)


func check_level_up() -> void:
	# Only PLAYING (or the SECURED finale phase) may open a level-up. Inside
	# UPGRADE, levels gained by kills in the same frame are queued and handled
	# after each choice.
	if not flow.is_playing() and not flow.is_secured_phase():
		return
	if run_state.pending_level_ups > 0:
		flow.request(RunFlow.State.UPGRADE)


func _on_mutations_changed() -> void:
	# An accepted mutation (stats and the Shard bonus already followed the
	# MutationState signal, see _sync_mutation_shard_bonus).
	refresh_hud()


func _sync_mutation_shard_bonus() -> void:
	# Every ownership/condition change (commit or snapshot restore): Crystal
	# Veins' collected-Shard XP is ONE named source of the central bonus
	# pipeline (additive with an Oasis XP perk, evaluated once per collected
	# record). Idempotent: the same percent is simply set again.
	shards.set_xp_bonus_source(MutationShardController.MUTATION_BONUS_SOURCE, run_state.mutations.shard_xp_percent())


func shard_collection_radius() -> float:
	# This frame's shard radius: Resonance (7 m) or the normal radius widened
	# by Crystal Veins (1.75 + 2 = 3.75 m); never both added (7 m total).
	return run_state.mutations.shard_collection_radius(resonance.collection_radius())


func notify_infection_cleared() -> void:
	# Pickup/oasis/debug heal. Healing within the oasis finishes claiming its
	# gift first; its resume opens the pending identity choice.
	cures.on_infection_cleared()
	if flow.is_playing() or flow.is_secured_phase():
		_try_open_mutation()


# ------------------------------------------------------- pause and scene --

func toggle_pause() -> void:
	# Called by the Always-processing pause overlay. Escape toggles PLAYING
	# (or SECURED) <-> PAUSED only; every other state ignores it, so it can
	# never skip a required choice or revive a finished run.
	if flow.state == RunFlow.State.PLAYING or flow.state == RunFlow.State.SECURED:
		if flow.request(RunFlow.State.PAUSED):
			GameAudio.play_sfx(&"ui_select")
	elif flow.state == RunFlow.State.PAUSED:
		if flow.request(flow.resume_state()):
			GameAudio.play_sfx(&"ui_back")


func leave_paused_run(restart: bool) -> void:
	if flow.state != RunFlow.State.PAUSED or pause_menu.busy:
		return
	if debug_hooks != null:
		debug_navigation_requested.emit(restart)
		return
	flow.request(RunFlow.State.TRANSITION)
	GameAudio.play_sfx(&"ui_confirm" if restart else &"ui_back")
	# The paused flag belongs to SceneTree and survives scene replacement.
	get_tree().paused = false
	var error: Error
	if restart:
		error = get_tree().reload_current_scene()
	else:
		error = get_tree().change_scene_to_file(TITLE_SCENE)
	if error != OK:
		# TRANSITION -> PAUSED re-pauses and re-presents (unlocked) the menu.
		flow.request(RunFlow.State.PAUSED)
		push_error("Could not leave pause menu. Error: %s" % error)
		return
	# Restart requests the same music cue; stop the old instance first so the
	# new run starts from bar one.
	GameAudio.stop_music(0.0)
	GameAudio.set_music_ducked(false)


func _on_active_controller_lost(_device: int) -> void:
	if flow.state == RunFlow.State.PLAYING or flow.state == RunFlow.State.SECURED:
		_controller_pause_requested = true
		if flow.request(RunFlow.State.PAUSED):
			controller_pauses += 1
	elif flow.state != RunFlow.State.RESULT and flow.state != RunFlow.State.TRANSITION:
		_controller_pause_pending = true


func _on_aim_source_changed(_source: int) -> void:
	_apply_gameplay_cursor()


func _apply_gameplay_cursor() -> void:
	# Hidden only while PLAYING with stick aim; every other case shows it.
	if DisplayServer.get_name() == "headless":
		return
	var hide_cursor: bool = (flow.is_playing() or flow.is_secured_phase()) and GameInput.is_stick_aim()
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN if hide_cursor else Input.MOUSE_MODE_VISIBLE


# ------------------------------------------------------------- run loop --

func _physics_process(delta: float) -> void:
	if flow == null or not flow.is_playing():
		return
	cures.collect_touching()
	if flow.is_playing():
		oasis.advance_channel(delta)
	if flow.is_playing():
		combat.poll_contact_hits()
	if flow.is_playing():
		travel.advance_channel(delta)
	if flow.is_playing():
		combat.advance_effects(delta)
	if flow.is_playing():
		ultimates.advance(delta)
	if flow.is_playing():
		passives.call("advance", delta)
	if flow.is_playing():
		combat.advance_hostile(delta)


func _on_qualified_seconds(seconds: int) -> void:
	# UltimateController: whole qualified active combat seconds (economy).
	if progress_run != null:
		progress_run.record_qualified_seconds(seconds)


func _on_contact_protection_ended() -> void:
	# An enemy entered during Sand Step and still overlapping must count now.
	# Keep cures-before-contacts; the oasis channel gets ZERO added time (this
	# step's time was already credited), so nothing is counted twice.
	if not flow.is_playing():
		return
	cures.collect_touching()
	if flow.is_playing():
		oasis.advance_channel(0.0)
	if flow.is_playing():
		combat.poll_contact_hits()


func _process(delta: float) -> void:
	if flow != null and flow.is_secured_phase():
		advance_secured(delta)
		return
	advance_frame(delta)


func advance_frame(delta: float) -> void:
	# One PLAYING frame of the run loop (see PER-FRAME ORDER). The debug
	# fixture's clock jump calls this directly while the tree is paused.
	if flow == null or not flow.is_playing():
		return
	# A reward reveal queued by a grant (REWARD REVEAL) opens at this safe
	# frame start, before anything of this frame advances.
	if _try_open_reveal():
		return
	# A recovery queued behind another modal/travel must not lose its offer.
	if _try_open_mutation():
		return
	elapsed_time += delta
	if is_survival:
		var limit := maxf(0.1, survival_duration)
		if bosses.is_survival_finale_settled():
			# Clamp to the exact limit once the boss fell (or when the mode has
			# no finale at all); otherwise overtime.
			elapsed_time = minf(elapsed_time, limit)
		if _check_survival_victory():
			return
	if progress_run != null:
		achievements().report_elapsed(elapsed_time)
	# The optional fixture hook guards expiry BEFORE the model judges it.
	if debug_hooks != null:
		debug_hooks.guard_clock(delta)
	# Steady Pulse: only the infected countdown's share of this step is
	# scaled, split at the blessing's end BEFORE the blessing ticks below.
	if run_state.advance(delta, oasis.infection_delta(delta)) == RunState.TICK_EXPIRED:
		refresh_hud()
		finish_run(false, &"infection")
		return
	cures.advance(delta)
	oasis.advance_blessing(delta)
	# The rescue gets its slot before the normal schedule spends this frame.
	cures.update_rescue()
	# The boss director first, so this frame's add pressure is known before
	# ordinary arrivals. An encounter may hold a newly due boss until its
	# current wave ends; existing events always advance.
	# SURVIVE 15 MIN: a live guardian cohort of the list timeline holds every
	# NEW boss start (running events always advance; Survive 5 Min's legacy
	# timeline never holds).
	if timed_events != null:
		bosses.set_start_hold(TimedEventController.BOSS_HOLD_OWNER, timed_events.holds_boss_start())
	if _encounters_allow_boss_advance():
		bosses.advance(delta, elapsed_time)
	if mode_policy.hunter_finale and bosses.is_finale_failed():
		# The finale can never happen (attempts exhausted / broken data): a
		# visible technical end WITHOUT victory; earned progress is kept.
		refresh_hud()
		finish_run(false, FINALE_UNAVAILABLE_CAUSE)
		return
	# The Timed timeline after the boss (it sees a finale warning at once) and
	# before ordinary arrivals (a Runner-ring hold applies to this frame).
	if timed_events != null:
		timed_events.advance(delta, elapsed_time)
		if not flow.is_playing():
			return
	if not encounters.is_empty():
		for encounter in encounters:
			encounter.advance(delta)
			if not flow.is_playing():
				return
	# The procession horde first: its hold and reservation of this frame
	# already pause the Necromancers, the Reapers and ordinary arrivals.
	if horde != null:
		horde.advance(delta)
	# The Necromancers right before ordinary arrivals: grave reservations made
	# this frame already count for the director's schedule.
	if necromancers != null:
		necromancers.advance(delta)
	if demi_reapers != null:
		demi_reapers.advance(delta)
	director.advance(delta, elapsed_time)
	hazards.advance(delta)
	oasis.advance_field(delta, elapsed_time)
	travel.advance(delta)
	cures.update_infection_warning(delta)
	difficulty_level = director.get_difficulty_level()
	player.set_status_visuals(run_state.is_infected(), run_state.get_warning_level(),
		run_state.is_immune(), elapsed_time)
	_update_locators()
	refresh_hud()
	discovery.advance(delta)
	reward_chests.advance(delta)
	# The Resonance Gland right before the shards (see PER-FRAME ORDER): its
	# buff tick, ground expiry and pickup decide THIS frame's collection
	# radius; while active it also pulls usable Cures and other glands. It
	# never changes the flow, never collects a Cure and never grants XP.
	if flow.is_playing():
		resonance.advance(delta)
	# COIN REWARDS: physical Coin pickups right after the gland, with the
	# same step's Resonance radius; collection claims through the run only.
	# It never changes the flow and never opens a modal.
	if flow.is_playing():
		coins.advance(delta)
	# MEDKITS (player health): right after the Coins, with the same step's radius;
	# one kit at most, only while the player is below full health. It never
	# changes the flow and never opens a modal.
	if flow.is_playing():
		medkits.advance(delta)
	# Mutation Shards LAST (see PER-FRAME ORDER): proximity pickup within the
	# gland's radius, flights and the bounded drain; a gained level requests
	# the modal itself.
	if flow.is_playing():
		shards.advance(delta, shard_collection_radius())


func advance_secured(delta: float) -> void:
	# One SECURED frame (see SECURED FINALE). Nothing here can damage, spawn,
	# advance the run clock or the infection, or credit a kill.
	if not flow.is_secured_phase() or not is_finite(delta) or delta < 0.0:
		return
	secured_time += delta
	# Queued reveals and choices first (a permanent notice, shard XP, the
	# chest level, an identity choice after the chest Cure healed), exactly
	# like the ordinary resume policy.
	if _try_open_reveal():
		return
	if _try_open_mutation():
		return
	# The finale shard sweep (bounded model time, independent of visuals) and
	# its bounded drain; a gained level requests UPGRADE from in here. SECURED
	# is no combat time: the Resonance Gland is not advanced (its buff stays
	# frozen, nothing is pulled; its flights landed in _secure_victory) and
	# the sweep uses the default radius; it collects every shard by itself
	# anyway and never touches Cures or glands.
	shards.advance(delta)
	if not flow.is_secured_phase():
		return
	if run_state.pending_level_ups > 0:
		flow.request(RunFlow.State.UPGRADE)
		return
	# COIN REWARDS: the reward walk may still collect ground Coins by hand
	# (no sweep, no magnet; the gland is frozen, its radius is read as is).
	coins.advance(delta)
	# MEDKITS (player health): a kit may still be taken by hand in the reward walk; it
	# only heals (no result / achievement commit, no Coin window touched).
	medkits.advance(delta)
	_retire_secured_enemies()
	reward_chests.advance(delta)
	if not flow.is_secured_phase():
		return
	player.set_status_visuals(run_state.is_infected(), run_state.get_warning_level(), run_state.is_immune(), elapsed_time)
	_update_locators()
	refresh_hud()
	var chest_state := finale_chest_state()
	var finish := false
	if timed_events != null:
		finish = timed_events.advance_secured(delta, chest_state)
	if finish and not secured_finish_requested:
		# The explicit finish/skip hold: skip only the VISUAL shard sweep. The
		# owed XP stays owed (paid by the bounded drain above on the next
		# frames, opening its choices); the run then finishes by itself.
		secured_finish_requested = true
		shards.skip_sweep()
	# (An expired RunState can accept no XP at all; it never blocks the end.)
	var shards_done: bool = shards.is_settled() or run_state.expired
	if secured_finish_requested:
		if shards_done:
			finish_run(true)
		return
	# Automatic finish once the finale chest was opened, every shard was
	# collected and paid, and every resulting choice resolved (we are back in
	# SECURED with nothing pending). Late/in-flight shard XP restarts the wait.
	if chest_state == TimedEventController.CHEST_OPENED and shards_done:
		if _secured_settle < 0.0:
			_secured_settle = SECURED_SETTLE_SECONDS
		_secured_settle -= delta
		if _secured_settle <= 0.0:
			finish_run(true)
	else:
		_secured_settle = -1.0


func finale_chest_state() -> int:
	# TimedEventController.CHEST_* for the secured panel and the auto-finish.
	if finale_chest_id <= 0:
		return TimedEventController.CHEST_NONE
	var record := reward_chests.model.get_record(finale_chest_id)
	if record.is_empty() or int(record.state) == RewardChestModel.State.OPENED:
		return TimedEventController.CHEST_OPENED
	if int(record.state) == RewardChestModel.State.READY:
		return TimedEventController.CHEST_READY
	return TimedEventController.CHEST_PENDING


func get_elapsed_time() -> float:
	return elapsed_time


# ----------------------------------------------------------- blockers --

func is_victory_due() -> bool:
	return is_survival and bool(bosses.survival_requirement_met(elapsed_time))


func _boss_blocks() -> bool:
	return bool(bosses.is_event_active()) or bool(bosses.is_boss_alive())


func _encounters_allow_boss_advance() -> bool:
	for encounter in encounters:
		if not encounter.allows_boss_advance():
			return false
	return true


func travel_block_reason() -> StringName:
	# Run-level blockers of every portal (the travel model adds forming,
	# cooldown and failed destinations itself). A boss can never be
	# despawned by travelling; a due Survival win wins.
	if _boss_blocks():
		return AreaTravelModel.BLOCK_BOSS
	if is_victory_due():
		return AreaTravelModel.BLOCK_VICTORY
	for encounter in encounters:
		var reason := encounter.travel_block_reason()
		if reason != AreaTravelModel.BLOCK_NONE:
			return reason
	return AreaTravelModel.BLOCK_NONE


func sealed_portal_caption() -> String:
	# Only a portal sealed BY an encounter shows that encounter's caption.
	if _boss_blocks() or is_victory_due():
		return ""
	for encounter in encounters:
		if encounter.travel_block_reason() != AreaTravelModel.BLOCK_NONE:
			return encounter.sealed_portal_caption()
	# An OPEN return portal of a non-home area names an unopened reward chest
	# left in this area (a hint only; leaving stays possible).
	return reward_chests.portal_caption()


func interaction_block_reason() -> String:
	# Source messages (translated where shown: site hint and toast).
	if not mode_policy.optional_events:
		return LocText.mark("hud.not_available_in_this_mode")
	if _boss_blocks():
		return LocText.mark("insight.finish_boss_first")
	for encounter in encounters:
		var reason := encounter.interaction_block_reason()
		if not reason.is_empty():
			return reason
	return ""


func _encounter_activity_block_reason(asker: Object) -> String:
	# EncounterContext.activity_block_reason: the first scripted activity of
	# ANOTHER encounter (RunEncounter.activity_block_reason), named only
	# through the generic hook. The asker never blocks itself. A running
	# procession horde (muster, warning or rush) blocks every encounter.
	if horde != null and horde.is_active():
		return LocText.mark("pursuer.procession_is_marching_survive_it")
	for encounter in encounters:
		if encounter == asker:
			continue
		var reason := encounter.activity_block_reason()
		if not reason.is_empty():
			return reason
	return ""


func _reserved_points() -> Array[Vector3]:
	# Active event spaces new encounter placements keep clear of: the current
	# portal, a boss warning marker or live boss, the oasis and Insight sites.
	var points: Array[Vector3] = []
	var portal: Variant = areas.get_portal_point()
	if portal is Vector3:
		points.append(portal)
	var boss_point: Variant = bosses.get_locator_point()
	if boss_point is Vector3:
		points.append(boss_point)
	var oasis_point: Variant = oasis.field.get_site_position()
	if oasis_point is Vector3:
		points.append(oasis_point)
	points.append_array(discovery.field.reserved_points())
	points.append_array(reward_chests.reserved_points())
	points.append_array(_encounter_reserved_points())
	return points


func _encounter_reserved_points() -> Array[Vector3]:
	# Event spaces owned by authored encounters (RunEncounter.reserved_points),
	# named only through the generic hook.
	var points: Array[Vector3] = []
	for encounter in encounters:
		points.append_array(encounter.reserved_points())
	return points


func _reserved_points_except_insight() -> Array:
	# The Insight quest's own placements keep clear of every OTHER event
	# space (portal, boss marker, oasis, chests); station spacing is the
	# field's own rule.
	var points: Array = []
	var portal: Variant = areas.get_portal_point()
	if portal is Vector3:
		points.append(portal)
	var boss_point: Variant = bosses.get_locator_point()
	if boss_point is Vector3:
		points.append(boss_point)
	var oasis_point: Variant = oasis.field.get_site_position()
	if oasis_point is Vector3:
		points.append(oasis_point)
	points.append_array(reward_chests.reserved_points())
	points.append_array(_encounter_reserved_points())
	return points


func _interrupt_channels() -> void:
	# A paused encounter choice interrupts partial portal and oasis channels,
	# so closing it never activates either under the player.
	travel.interrupt_channel()
	oasis.interrupt_channel()


func _summon_block_reason() -> String:
	# The run-level part of an optional summon permission after "run over"
	# (see OptionalBossController); the director adds its event rules.
	if not mode_policy.optional_events:
		return LocText.mark("hud.not_available_in_this_mode")
	if is_victory_due():
		return LocText.mark("insight.victory_is_at_hand")
	for encounter in encounters:
		var reason := encounter.summon_block_reason()
		if not reason.is_empty():
			return reason
	return ""


# --------------------------------------------------------- kills / hits --

func _on_enemy_spawned(enemy: Node3D) -> void:
	# Every enemy (ordinary arrivals, scripted spawns, rescue carrier, bosses)
	# reports kills to the ONE kill pipeline, and contacts/hazards to combat.
	enemy.defeated.connect(on_enemy_defeated)
	combat.track_enemy(enemy)


func on_enemy_defeated(enemy: Node3D) -> void:
	# Kills landing in the frame a modal or travel was queued still count
	# (their shard is dropped, drop rules apply, a boss kill may still win
	# Survival). Kills after a result or during a scene transition do not.
	# Removal paths (distance cleanup, cap replacement, thinning, travel
	# clean-up, secured retirement, encounter aborts) never emit `defeated`,
	# so they never reach this pipeline: no kill, shard or XP.
	if not flow.accepts_same_frame_events():
		return
	if optional_boss.rejects_defeat(enemy):
		return
	# Dedupe the accepted enemy identity before XP, counters, drops or boss
	# handling. Removal/replacement never enters this real death pipeline.
	if not is_instance_valid(enemy) or enemy.definition == null or not enemy.is_dead:
		return
	# NECROMANCER: a Walker raised by a caster carries an explicit mark set at
	# spawn (NecromancerController RAISED WALKERS). Its death is world
	# bookkeeping only, whoever killed it: see _on_raised_minion_death.
	if NecromancerControllerScript.is_raised_minion(enemy):
		_on_raised_minion_death(enemy)
		return
	# The AUTHORITATIVE facts of this death (combat lifecycle): a genuine death's
	# frozen DeathContext (killing kind, death point) wins over the mutable
	# legacy death_cause and the live corpse position, so an earlier
	# `defeated` listener rewriting either changes no classification and no
	# drop point. A hand-emitted notice without a context falls back to them.
	var death := CombatController.death_context_of(enemy, int(enemy.death_cause))
	# ENEMY INTERACTIONS (RewardEligibility ARENA
	# PIPELINE ROUTE): ONE route from the FROZEN killing hit and the FROZEN
	# assist fact, decided here, before any listener below can touch the node.
	# Every player-side or legacy death (no killing hit = hand-emitted
	# fixture notice, the legacy bridge incl. legacy NONE, every PLAYER-team
	# source) stays on the standard pipeline below. Only the enemy /
	# environment-sourced deaths of enemy-owned fields take the causal /
	# assist / none branch. Bosses refuse every such source at the receiver
	# (Enemy.refuses_enemy_effects), so a boss death is always the standard
	# pipeline (boss rewards / completion can never come from enemy fields).
	var route: StringName = RewardEligibility.pipeline_route(death.get_killing_hit(), death.player_assist_qualified())
	if route != RewardEligibility.ROUTE_LEGACY and not enemy.is_in_group(&"bosses"):
		_on_enemy_effect_death(enemy, death, route)
		return
	# KILL CLASSIFICATION (Ultimates and the permanent economy), from facts
	# frozen BEFORE the death (spawn provenance, the killing damage kind):
	#   direct   a PROJECTILE/MELEE kill of a non-excluded enemy: Ultimate
	#            kill charge only
	#   economy  12 Skill Point units (Coin rewards: no
	#            automatic kill Coin): a REGULAR-provenance enemy
	#            (DamageSource REWARD PROVENANCE) killed by ANY player damage
	#            family (direct, secondary, bleed, Ultimate), never a boss
	#            (scheduled bosses earn the boss bonus instead), never an
	#            optional boss, summoned, debug or unattributed death
	# Every accepted kill still counts below (XP, drops, achievements once).
	var summoned: bool = DamageSource.is_excluded_target(enemy) \
		or (enemy.is_in_group(&"bosses") and optional_boss.is_optional_kill(enemy))
	var direct: bool = DamageSource.is_direct_weapon(death.cause) and not summoned
	#   economy boss  the +2 point boss bonus and (Coin rewards) the boss's
	#            100-Coin CHEST entitlement: the SAME positive
	#            eligibility (regular provenance, a player damage family, not
	#            excluded) for a scheduled boss. An unattributed, debug or
	#            excluded boss death is still a verified boss victory below
	#            (statistics, achievements, boss-victory evidence) but pays
	#            no currency.
	var paid_death: bool = not summoned and DamageSource.is_reward_target(enemy) \
		and DamageSource.is_player_attributed(death.cause)
	var economy: bool = paid_death and not enemy.is_in_group(&"bosses")
	var economy_boss: bool = paid_death and enemy.is_in_group(&"bosses")
	#   coin drop  COIN REWARDS: the accepted RewardEligibility decision of
	#            this death from its FROZEN killing-hit provenance and the
	#            spawn facts (regular stamp, exclusions, boss). Only a direct or
	#            explicit legacy-bridge PLAYER kill of a regular, non-excluded,
	#            non-boss victim may ROLL for a Coin; enemy / environment,
	#            anonymous player identities, assists and causal chains never
	#            do, and coin_credit stays false (no kill pays Coins directly).
	#            Decided HERE, before any listener below can touch the node.
	var coin_drop: bool = bool(RewardEligibility.decide(death.get_killing_hit(), DamageSource.is_reward_target(enemy),
		summoned, enemy.is_in_group(&"bosses")).get("coin_drop_eligible", false))
	# The accepted kill token (the victim's instance id), kept as a value: the
	# Coin roll and the boss-chest Coins below must not read a freed node.
	var enemy_token: int = enemy.get_instance_id()
	if progress_run != null and not achievements().report_kill(enemy.definition.id, enemy_token, economy):
		return
	kill_count += 1
	if direct:
		direct_weapon_kills += 1
	# VAMPIRISM: this ACCEPTED kill counts once when its frozen killing damage
	# is the player's own (weapon, secondary, bleed, Ultimate, an equipped
	# passive). Hazard / debug / unattributed deaths (NONE) never count;
	# assists, causal enemy-field chains and raised minions never reach this
	# branch. No RNG; nothing at all without a kill_heal trait.
	if DamageSource.is_player_attributed(death.cause):
		_on_trait_credited_kill()
	# Weapon death procs (Soul Harvest, Bleeding Edge spread) for THIS
	# accepted kill, once; the controller decides from the killing kind.
	combat.on_kill_accepted(enemy)
	# Ultimate kill charge (regular direct weapon kills only, never while an
	# effect runs).
	ultimates.on_kill_accepted(enemy, direct, summoned)
	# The Timed timeline credits a guardian ONLY from this accepted kill.
	if timed_events != null:
		timed_events.on_kill_accepted(enemy)
	var reward := 1
	var drop_chance := 0.0
	var carrier := false
	var boss_kill := false
	var optional_kill := false
	var hunter_kill := false
	var fallen_name := ""
	var origin := player.global_position
	if is_instance_valid(enemy):
		# The FROZEN death point of this genuine kill (Enemy DEATH CONTEXT);
		# the live position only for a hand-emitted fixture notice.
		origin = death.position
		carrier = bool(enemy.is_cure_carrier)
		boss_kill = enemy.is_in_group(&"bosses")
		if boss_kill:
			# Decided BEFORE the director is notified (it resets the event).
			optional_kill = optional_boss.is_optional_kill(enemy)
			hunter_kill = hunter_boss.is_hunter_kill(enemy)
			fallen_name = String(bosses.get_event_display_name())
		# The enemy reports its own (director-scaled, bounded) XP and its
		# UNSCALED drop chance. One kill always counts as exactly one kill.
		if enemy.has_method("get_xp_reward"):
			reward = enemy.get_xp_reward()
			drop_chance = enemy.get_cure_drop_chance()
		elif enemy.definition != null:
			reward = enemy.definition.xp_reward
			drop_chance = enemy.definition.cure_drop_chance
	# MUTATION SHARDS: the kill's ACTUAL (director-scaled, bounded) XP budget
	# is dropped as a collectible shard at the death position (merged with a
	# shard lying right there). Nothing is granted here: only collecting it
	# adds XP through RunState.add_xp(), which queues one choice per level.
	# Zero-XP kills (the optional boss) create nothing. Kill counters, cure
	# drops, boss ownership, chest reservation and achievement facts below
	# stay on this genuine kill.
	shards.drop(origin, reward)
	# Boss reward Cures earned by this kill (rolled here, paid by its chest).
	var reward_cures: int = cures.on_enemy_killed(enemy, origin, drop_chance, carrier, boss_kill, optional_kill)
	# RESONANCE GLAND: an ordinary genuine kill rolls the SAME unscaled base
	# chance again, INDEPENDENTLY, on the gland's own RNG stream and gates
	# (never the Cure roll's result, never XP multipliers). Boss, optional
	# boss and rescue-carrier kills never roll; Cure gates never matter.
	resonance.on_enemy_killed(origin, drop_chance, carrier, boss_kill)
	# COIN REWARDS: an eligible death rolls ONCE on the Coin controller's own
	# stream (after the run admitted this kill token); a hit leaves ONE
	# physical 20-Coin pickup at the frozen death point. Nothing is paid here.
	coins.on_enemy_killed(origin, enemy_token, coin_drop)
	# MEDKITS (player health): the SAME frozen eligibility and kill token, ONE roll on
	# the medkit stream (0.5 %, Luck-relative); full health never skips the roll.
	medkits.on_enemy_killed(origin, enemy_token, coin_drop)
	var boss_coin_token := 0
	if optional_kill:
		# Never boss_kills, never the schedule or the Survival requirement.
		optional_boss.on_defeated(enemy, origin, fallen_name)
		if _check_survival_victory():
			return
	elif boss_kill:
		# The scheduled boss's kill is THIS kill. Decide a Survival win BEFORE
		# any level-up could open the modal. Kill, boss and
		# achievement facts stay HERE (genuine defeat); only the transferable
		# Cure moves into the reward chest, opened later by the player.
		# FINALE CHEST (Timed Survival finale): an Endless boss keeps its chest
		# (Cure + one qualifying bonus level, see
		# SCHEDULED BOSS CHEST). The Timed Survival finale (secured_finale) kill
		# does not end the run at once: it
		# SECURES the victory first (RunFlow SECURED, before any modal
		# callback) and the same earned guaranteed Cure goes into ONE finale
		# chest the player can still open. Kill XP is the boss's
		# Mutation Shard, swept into the player by the secured finale; no
		# extra level or slot is invented.
		boss_kills += 1
		if progress_run != null:
			achievements().report_scheduled_boss(enemy_token, economy_boss)
			# COIN REWARDS (BOSS CHEST COINS): the former automatic +100 boss
			# Coins are now a verified entitlement of THIS kill token, owed by
			# this boss's ONE reward chest (generic / midboss, hunter, both
			# secured finales). Only a currency-eligible boss of an untainted
			# run has one; nothing is paid at the kill.
			if progress_run.has_boss_coin_entitlement(enemy_token):
				boss_coin_token = enemy_token
		if hunter_kill and mode_policy.hunter_finale:
			# SURVIVE 15 MIN FINALE: the accepted death of THE finale actor.
			_on_finale_hunter_defeated(enemy, origin, reward_cures, fallen_name, boss_coin_token)
			refresh_hud()
			check_level_up()
			return
		if hunter_kill:
			# THE HUNTER (a scheduled event): its ONE special chest (level +
			# this kill's earned Cure + its boss Coins) and its progression
			# fact, both inside HunterBossController.on_defeated; the generic
			# boss chest is NOT requested (no second Cure). Endless continues.
			hunter_boss.on_defeated(enemy, origin, reward_cures, fallen_name, boss_coin_token)
			refresh_hud()
			check_level_up()
			return
		var accepted: bool = bosses.on_boss_defeated(enemy, elapsed_time)
		var chest_id := 0
		if accepted and is_victory_due() and mode_policy.secured_finale:
			if _secure_victory():
				# The finale chest is reserved for the earned Cure AND/OR the
				# boss Coins (a finale whose Cure roll failed still owes them).
				if reward_cures > 0 or boss_coin_token != 0:
					chest_id = reward_chests.request_chest({"key": "timed_finale:%d" % enemy_token,
						"source": FINALE_CHEST_SOURCE, "origin": origin,
						"reward": _boss_chest_reward({"cures": reward_cures, "cure_source": CureEconomyModel.SOURCE_BOSS},
							boss_coin_token)})
				finale_chest_id = chest_id
			if chest_id > 0:
				hud.show_toast(LocText.msg("combat.boss_has_fallen_victory_secured",
					{"boss": LocText.msg(fallen_name)}))
			else:
				hud.show_toast(LocText.msg("combat.boss_has_fallen_victory_secured_2", {"boss": LocText.msg(fallen_name)}))
			refresh_hud()
			check_level_up()
			return
		# SCHEDULED BOSS CHEST: the regular Endless boss chest owes its Cure
		# PLUS one ordinary bonus level, reserved once under this genuine
		# kill's key (RunModePolicy: Endless 1 level; Survive 5 Min 0,
		# defensive; Survive 15 Min midbosses 1 level + their earned Cure).
		# Shared progression: the level is never Insight-eligible
		# (Insight is the permanent shared node).
		# COIN REWARDS: the chest also carries this boss's verified Coin claim.
		# The bonus level stays tied
		# to its own condition (an earned Cure or a midboss chest), so a boss
		# whose Cure roll failed reserves a Coins-only chest, never a new level.
		var boss_levels: int = mode_policy.scheduled_boss_chest_levels
		var midboss_chest: bool = not mode_policy.midboss_times.is_empty() and boss_levels > 0
		var legacy_chest: bool = reward_cures > 0 or midboss_chest
		if accepted and (legacy_chest or boss_coin_token != 0) and not is_victory_due():
			chest_id = reward_chests.request_chest({"key": "boss:%d" % enemy_token,
				"source": &"scheduled_boss", "origin": origin,
				"reward": _boss_chest_reward({"cures": reward_cures, "cure_source": CureEconomyModel.SOURCE_BOSS,
					"levels": boss_levels if legacy_chest else 0,
					"level_source": RunState.CHOICE_SOURCE_BOSS_CHEST}, boss_coin_token)})
		if chest_id > 0:
			hud.show_toast(LocText.msg("combat.boss_has_fallen_reward_chest", {"boss": LocText.msg(fallen_name)}))
		else:
			hud.show_toast(LocText.msg("toast.boss_has_fallen", {"boss": LocText.msg(fallen_name)}))
		if _check_survival_victory():
			return
	refresh_hud()
	check_level_up()


func _on_raised_minion_death(enemy: Node3D) -> void:
	# A raised Walker's genuine death: no kill count, progress kill fact
	# (mastery, achievements, economy units), XP shard, Cure / Resonance /
	# Coin / medkit roll, Ultimate charge, Timed credit or weapon proc. The
	# once-only proc claim is still consumed as CLEANUP (residual bleed
	# released without a spread, a Powder Mark removed without a blast), so
	# nothing of the corpse lingers. Preclaimed: a replayed notice is refused.
	if bool(enemy.get("enemy_reward_claimed")):
		raised_minion_notices_refused += 1
		return
	enemy.set("enemy_reward_claimed", true)
	raised_minion_deaths += 1
	combat.on_kill_accepted(enemy, false)


func _on_enemy_effect_death(enemy: Node3D, death: DeathContext, route: StringName) -> void:
	# ENEMY INTERACTIONS: the enemy-effect branch of the ONE kill pipeline for a
	# death caused by an opted-in enemy field (see on_enemy_defeated). The
	# accepted RewardEligibility classes decide, never the numeric kind:
	#   ROUTE_CAUSAL  (player-caused poison chain) XP shard, eligible non-Coin
	#                 drops (Cure roll, Resonance roll, the rescue carrier's
	#                 guaranteed Cure), causal KILL credit: ProgressRun.
	#                 record_kill WITHOUT economy units, kill_count, the Timed
	#                 guardian credit
	#   ROUTE_ASSIST  XP shard, eligible non-Coin drops, separate assist
	#                 credit (assist_kills); NO kill credit / record_kill
	#   ROUTE_NONE    world bookkeeping only: no XP, drop, roll, statistic,
	#                 quest credit or currency
	# EVERY route: no Coin roll, no medkit roll (both keep their existing
	# direct-player-only eligibility), no Skill Point kill unit, no Ultimate
	# charge or Ultimate effect forwarding, no weapon proc. The proc refusal is
	# an EXPLICIT permission of this branch (CombatController.on_kill_accepted
	# with procs_permitted = false), never an inference from the numeric
	# killing kind: an enemy / environment-sourced hit may carry ANY kind
	# (MELEE, PROJECTILE, ...) and still fires no Soul Harvest, no bleed spread
	# and no Powder Mark blast. The frozen DeathContext is never rewritten.
	# ONCE-ONLY: the victim's enemy_reward_claimed is PRECLAIMED before any
	# callback, so a replayed / reentrant notice changes nothing; the deferred
	# work of the death (the Bloated's own puddle) was already decided by the
	# chain budget, never here, and never twice.
	if bool(enemy.get("enemy_reward_claimed")):
		enemy_effect_notices_refused += 1
		return
	enemy.set("enemy_reward_claimed", true)
	var token: int = enemy.get_instance_id()
	var carrier: bool = bool(enemy.is_cure_carrier)
	var reward := 1
	var drop_chance := 0.0
	if enemy.has_method("get_xp_reward"):
		reward = enemy.get_xp_reward()
		drop_chance = enemy.get_cure_drop_chance()
	elif enemy.definition != null:
		reward = enemy.definition.xp_reward
		drop_chance = enemy.definition.cure_drop_chance
	# The frozen death point (never the live corpse).
	var origin: Vector3 = death.position
	if route == RewardEligibility.ROUTE_CAUSAL:
		# Causal kill credit: the run's kill tally and dedupe, economy = false.
		if progress_run != null and not achievements().report_kill(enemy.definition.id, token, false):
			return
		kill_count += 1
		causal_chain_kills += 1
	# WORLD BOOKKEEPING: the death's once-only proc claim as CLEANUP ONLY
	# (procs_permitted = false on every route): the claim is consumed, a
	# residual bleed is released without a spread, a Powder Mark is removed
	# without a blast, no Soul Harvest. Never a weapon proc from this branch.
	combat.on_kill_accepted(enemy, false)
	if route == RewardEligibility.ROUTE_NONE:
		enemy_effect_kills_unrewarded += 1
		if carrier and director.has_method("forget_carrier"):
			# The rescue director must forget its carrier (world state); no Cure.
			director.forget_carrier(enemy)
		return
	if route == RewardEligibility.ROUTE_CAUSAL:
		if timed_events != null:
			timed_events.on_kill_accepted(enemy)
	else:
		assist_kills += 1
	shards.drop(origin, reward)
	cures.on_enemy_killed(enemy, origin, drop_chance, carrier, false, false)
	resonance.on_enemy_killed(origin, drop_chance, carrier, false)
	refresh_hud()
	check_level_up()


func _on_hit_accepted(result: StringName, _source: Node3D) -> void:
	# Every ACCEPTED hit interrupts an oasis drink and a portal channel (the
	# shared pipeline); a new infection restarts the heartbeat cadence.
	# After a SECURED victory no hit can be genuine any more (every judge is
	# gated on PLAYING), so a stale/deferred callback is refused BEFORE any
	# channel, heartbeat, HUD or outcome side effect.
	if victory_secured:
		stale_outcomes_refused += 1
		return
	# Oasis Ward first: a protected non-fatal hit (damaged / cured / infected
	# / worsened) gets the ward's immunity (max, never added); lethal, fatal
	# and stale hits consume nothing.
	oasis.on_hit_accepted(result)
	oasis.interrupt_channel()
	travel.interrupt_channel()
	if result == RunState.HIT_INFECTED:
		cures.on_infection_started()
	elif result == RunState.HIT_KILLED:
		# Player health: the health reached zero (the unambiguous cause, even when the
		# infection penalty would also have been fatal; see RunState).
		finish_run(false, DEFEAT_HEALTH_CAUSE)
	elif result == RunState.HIT_FATAL:
		finish_run(false, &"hit")
	# SECOND WIND: THIS hit was lethal and the one rescue left exactly its
	# share of the maximum health. Announced only while the run goes on (an
	# infecting hit whose penalty emptied the countdown is an infection loss).
	if run_state.last_hit_rescued and result != RunState.HIT_FATAL and not run_state.expired:
		_announce_second_wind()
	refresh_hud()


func _on_trait_credited_kill() -> void:
	# VAMPIRISM (see the kill pipeline): one count on the Player's run-scoped
	# trait runtime; a completed count heals through RunState.heal_hp (capped,
	# 0 at full health: the heal is spent, never banked). Feedback only when
	# health was really restored: the warm heal flash and the medkit cue.
	var runtime: RefCounted = player.get("trait_runtime")
	if runtime == null or not bool(runtime.call("has_kill_heal")):
		return
	trait_credited_kills += 1
	var due := float(runtime.call("note_credited_kill"))
	if due <= 0.0:
		return
	var gained := run_state.heal_hp(due)
	if gained <= 0.0:
		return
	trait_kill_heals += 1
	trait_kill_heal_hp += gained
	hud.flash(&"heal")
	GameAudio.play_sfx(TRAIT_HEAL_SOUND, TRAIT_HEAL_PITCH)


func _announce_second_wind() -> void:
	# Visible and audible feedback of a lethal rescue (once per rescue).
	second_wind_feedbacks += 1
	hud.show_toast(LocText.msg("king.second_wind_you_survived_with",
		{"percent": LocText.format_number(run_state.rescue_health_fraction * 100.0, 0, 0)}))
	hud.flash(&"heal")
	GameAudio.play_sfx(TRAIT_HEAL_SOUND, SECOND_WIND_PITCH)
	GameInput.rumble(0.35, 0.5, 0.25)


# ------------------------------------------------------------- results --

func _check_survival_victory() -> bool:
	# THE Survival victory decision. Returns true when it ended the run or
	# (secured_finale) secured the victory; the caller stops this frame.
	if not is_survival:
		return false
	if victory_secured:
		return true
	if not flow.can_enter(RunFlow.State.RESULT):
		return false
	if not bosses.survival_requirement_met(elapsed_time):
		return false
	refresh_hud()
	if mode_policy.secured_finale:
		return _secure_victory()
	finish_run(true)
	return true


func _secure_victory() -> bool:
	# See SECURED FINALE. Exactly once per run; refused after a result.
	if victory_secured or not flow.can_enter(RunFlow.State.RESULT):
		return victory_secured
	victory_secured = true
	_result_victory = true
	flow.secure()
	# 5. Every run-owned Mutation Shard (this kill's reward was dropped just
	#    before) and every same-frame drop sweeps into the player (bounded).
	shards.begin_finale_sweep()
	#    Resonance pull flights (Cures, glands) land where they are: SECURED
	#    never pulls or collects them and the sweep above is shards only.
	resonance.land_flights()
	# 2. The run's result facts are committed at the end of THIS frame
	#    (_freeze_after_secure), after the same-frame window closed.
	# 3. Every hostile producer and actor stops (no kill, XP or drop).
	if timed_events != null:
		timed_events.close_for_victory()
	bosses.shutdown()
	director.spawning_enabled = false
	director.set_timeline_pressure(false, 1.0)
	hazards.accepting = false
	# Pending bleed spreads and every Character Skill Expansion effect
	# (marks, queued blasts, shards, trails) end without damage.
	combat.cancel_pending_effects()
	# No Ultimate may keep running (or start, even in this same frame) after
	# the secured victory: its effect, burns and cutting dashes end now.
	ultimates.cancel_for_result()
	# Equipped passives stop too (no cut after the secured victory).
	passives.call("cancel_for_result")
	GameInput.stop_rumble()
	# The boss loop hands back to the area music for the reward walk.
	var cue: StringName = areas.get_music_cue()
	if cue != &"":
		GameAudio.play_music(cue)
	# The physical clean-up runs OUTSIDE the physics/bullet callback that
	# delivered the kill (bodies must not leave the space while it flushes).
	# Nothing can hurt the player meanwhile: every judge is gated on PLAYING.
	_freeze_after_secure.call_deferred()
	return true


func _freeze_after_secure() -> void:
	# End of the finale frame: later deaths are never credited again, and the
	# run's result facts (victory, real requirement, kills incl. the same
	# frame's) are committed exactly once, so a Restart/Title from the reward
	# phase cannot lose the win; the RESULT entry later commits nothing.
	flow.close_secure_window()
	if victory_secured:
		# COIN REWARDS: the result is committed NOW (unchanged, undelayed) but
		# this run's Coin claims stay open for the secured reward walk only,
		# unless the flow already left it (RESULT / TRANSITION).
		var walk_open := flow.state != RunFlow.State.RESULT and flow.state != RunFlow.State.TRANSITION
		_commit_progress_result(walk_open)
	if not is_inside_tree() or not victory_secured or flow.state == RunFlow.State.TRANSITION:
		return
	if necromancers != null:
		# No grave of the old fight survives into the reward walk.
		necromancers.cancel_all()
	hazards.clear_all()
	for bullet in bullets.get_children():
		bullets.remove_child(bullet)
		bullet.queue_free()
	for enemy in enemies.get_children():
		if not bool(enemy.is_dead):
			# Disabled processing also removes the body and its contact area
			# from physics (CollisionObject3D DISABLE_MODE_REMOVE).
			enemy.process_mode = Node.PROCESS_MODE_DISABLED


func _retire_secured_enemies() -> void:
	# SECURED frames: frozen live enemies leave a few at a time, exactly like
	# distance cleanup (remove_child + queue_free: no defeated signal, no
	# kill, XP, drop, puddle or achievement). Dying bodies finish their own
	# death animation (they were never frozen).
	var removed := 0
	for enemy in enemies.get_children():
		if removed >= SECURED_RETIRE_PER_FRAME:
			break
		if bool(enemy.is_dead) or enemy.process_mode != Node.PROCESS_MODE_DISABLED:
			continue
		enemies.remove_child(enemy)
		enemy.queue_free()
		removed += 1
	secured_retired += removed


func finish_run(victory: bool, cause: StringName = &"") -> void:
	# THE terminal outcome boundary. Only the FIRST accepted outcome enters
	# RESULT; later requests (another contact, a same-frame timeout, a stale
	# callback) are rejected. A SECURED victory is that first outcome even
	# though RESULT waits for the reward phase: from then on every defeat
	# request (fatal hit, infection timeout, deferred/stale call, in SECURED,
	# PAUSED or a choice queued in the finale frame) is refused, and only the
	# victory itself may enter RESULT.
	if (victory_secured or flow.secured) and not victory:
		stale_outcomes_refused += 1
		return
	if not flow.can_enter(RunFlow.State.RESULT):
		return
	_result_victory = victory
	if cause != &"":
		defeat_cause = cause
	flow.request(RunFlow.State.RESULT)


# ---------------------------------------------------- meta progression --

func _begin_progress_run() -> void:
	# Frozen facts of THIS run. Ordinary play counts in any engine build;
	# only an explicit debug fixture (or its bypass) taints the run.
	var taint_reason := ""
	if debug_hooks != null:
		taint_reason = "debug_fixture"
	elif _start_bypass:
		taint_reason = "debug_bypass"
	progress_run = GameProgress.begin_run({
		"character_id": player.character.id,
		# RunModePolicy.progress_mode: endless / survival / survival15 (the new
		# mode is never reported as Endless or as Survive 5 Min).
		"mode": mode_policy.progress_mode,
		"starting_map_id": map.id if map != null else &"",
		"eligible": taint_reason.is_empty(),
		"taint_reason": taint_reason,
	})


func _commit_progress_result(reward_window: bool = false) -> void:
	# Called from the single RESULT entry (or, for a SECURED finale, from
	# _secure_victory, after which the RESULT entry commits nothing again).
	# A Survival win counts only when the real requirement (time AND
	# scheduled boss) is met.
	# `reward_window` (Coin Rewards): only the secured finale passes true, so
	# THIS finished run keeps accepting Coin claims (manually collected Coins,
	# the finale chest's boss Coins) during the real SECURED reward walk; the
	# RESULT entry closes it (see SECURED FINALE).
	if progress_run == null or _progress_committed:
		return
	_progress_committed = true
	progress_run.finish({
		"victory": _result_victory,
		"survival_requirement_met": is_survival and bool(bosses.survival_requirement_met(elapsed_time)),
		"elapsed": elapsed_time,
		"kills": kill_count,
		"bosses_defeated": boss_kills,
	}, reward_window)


func _boss_chest_reward(reward: Dictionary, boss_coin_token: int) -> Dictionary:
	# COIN REWARDS: a boss chest reservation plus its verified Coin claim (the
	# boss kill token only; the run owns the fixed amount). 0 = none owed.
	if boss_coin_token != 0:
		reward["boss_coins"] = boss_coin_token
	return reward


func _claim_boss_coins(event_token: int, chest_key: String) -> Dictionary:
	# RewardChestController OPENING ORDER 4a': THIS run's ProgressRun decides
	# (verified currency-eligible boss token, this chest's key, once, claims
	# still open: ACTIVE or the secured reward window) and the service
	# credits the fixed 100 Coins. No amount is ever passed in.
	if progress_run == null:
		return {"ok": false, "coins": 0}
	return progress_run.claim_boss_coins(event_token, chest_key)


func _claim_trial_reward(trial: StringName, chest_key: String) -> Dictionary:
	# RewardChestController OPENING ORDER 4a: THIS run's ProgressRun decides
	# (verified clear, chest identity, once per run, untainted) and the
	# service credits fixed amounts. No amount is ever passed in.
	if progress_run == null:
		return {"ok": false, "coins": 0, "points": 0}
	return progress_run.claim_trial_reward(trial, chest_key)


func achievements() -> AchievementReporter:
	# See ACHIEVEMENT REPORTING: the injected reporter, else one bound to the
	# CURRENT progress_run (rebuilt if the run changed; refuses all without).
	if achievement_reporter != null:
		return achievement_reporter
	if _run_reporter == null or _run_reporter.run != progress_run:
		_run_reporter = AchievementReporter.new(progress_run)
	return _run_reporter


func _on_encounter_milestone(milestone_id: StringName, subject: StringName = &"") -> void:
	if progress_run != null:
		achievements().report_milestone(milestone_id, subject)


func _on_optional_boss_reward(boss_id: StringName) -> void:
	if progress_run != null:
		achievements().report_optional_boss(boss_id)


func _on_hunter_victory(boss_id: StringName, event_token: int) -> void:
	# The genuine hunter defeat: ProgressRun accepts it only for the SAME
	# accepted scheduled-boss kill token and commits it IMMEDIATELY (the
	# achievement and the Necropolis unlock are saved at the end of this
	# frame, long before any result).
	if progress_run != null:
		achievements().report_hunter_victory(event_token, boss_id)


func _on_finale_hunter_defeated(enemy: Node3D, origin: Vector3, reward_cures: int, fallen_name: String,
		boss_coin_token: int = 0) -> void:
	# SURVIVE 15 MIN FINALE, inside the ONE kill pipeline, in this order:
	#   1. the director accepts the genuine death of THE finale actor (never a
	#      midboss, a copy, a removed or a stale node): HunterBossController.
	#      accept_finale (no special chest, no bonus level)
	#   2. the victory is SECURED before any modal or reward (RunFlow SECURED;
	#      the run result is committed ONCE at the end of this frame)
	#   3. ONE finale chest with the boss's earned Cure (key timed_finale:<id>,
	#      exactly like Survive 5 Min; no level, no slot)
	#   4. the verified hunter fact (ProgressRun.record_hunter_victory, mode
	#      checked): the existing Necropolis achievement/unlock is saved at
	#      the end of this frame; its reveal waits for the next safe boundary
	# COIN REWARDS: the ONE finale chest also owes the hunter's verified boss
	# Coins (`boss_coin_token`); it is reserved even when no Cure was earned.
	if not hunter_boss.accept_finale(enemy):
		return
	var chest_id := 0
	if is_victory_due() and mode_policy.secured_finale and _secure_victory():
		if reward_cures > 0 or boss_coin_token != 0:
			chest_id = reward_chests.request_chest({"key": "timed_finale:%d" % enemy.get_instance_id(),
				"source": FINALE_CHEST_SOURCE, "origin": origin,
				"reward": _boss_chest_reward({"cures": reward_cures, "cure_source": CureEconomyModel.SOURCE_BOSS},
					boss_coin_token)})
		finale_chest_id = chest_id
	if chest_id > 0:
		hud.show_toast(LocText.msg("combat.boss_has_fallen_victory_secured",
			{"boss": LocText.msg(fallen_name)}))
	elif victory_secured:
		hud.show_toast(LocText.msg("combat.boss_has_fallen_victory_secured_2", {"boss": LocText.msg(fallen_name)}))
	else:
		hud.show_toast(LocText.msg("toast.boss_has_fallen", {"boss": LocText.msg(fallen_name)}))
	hunter_boss.commit_finale_fact()


func _on_midboss_skipped(_index: int, reason: StringName) -> void:
	# SURVIVE 15 MIN: a planned midboss that can no longer start (or ran out
	# of attempts) is announced; it pays nothing.
	if flow == null or flow.state == RunFlow.State.RESULT or victory_secured:
		return
	var boss_name := LocText.msg(String(bosses.boss.display_name) if bosses.boss != null else "world.boss")
	if reason == &"attempts":
		hud.show_toast(LocText.msg("pursuer.boss_could_not_rise_no", {"boss": boss_name}))
	else:
		hud.show_toast(LocText.msg("pursuer.boss_sank_back_into_sand", {"boss": boss_name}))


func _refuse_entry() -> void:
	# RUN ENTRY GATE (see _enter_tree): no RunFlow, ProgressRun, controller,
	# music or encounter exists. The scene stops processing, hides its UI and
	# returns to the title on the next frame (never a fallback world).
	process_mode = Node.PROCESS_MODE_DISABLED
	game_ui.visible = false
	push_warning("Arena: run entry refused (%s); returning to the title." % entry_refusal)
	_leave_refused_entry.call_deferred()


func _leave_refused_entry() -> void:
	if not is_inside_tree():
		return
	get_tree().paused = false
	get_tree().change_scene_to_file(TITLE_SCENE)


func get_result_details() -> Dictionary:
	# Frozen run facts for the result screen (and validation).
	return {
		"level": run_state.level,
		"cures_used": run_state.cures_used,
		"hits_taken": run_state.hits_taken,
		"infected": run_state.is_infected(),
		"cause": defeat_cause,
		# Player health: the player's health at the end (informational; the cause
		# above alone decides the defeat text).
		"hp": run_state.hp,
		"max_hp": run_state.max_hp,
		# Scheduled bosses slain, the Survival flag ("survived AND slew the
		# boss") and every claimed oasis gift.
		"bosses_defeated": boss_kills,
		"survival": is_survival,
		"oasis_uses": oasis.get_use_count(),
		# Optional-boss victories, kept OUT of bosses_defeated, and which
		# optional boss this world has (the result names it).
		"optional_bosses_defeated": optional_boss.rewards_granted,
		"optional_boss": String(bosses.optional_boss.id) if bosses.optional_boss != null else "",
		# The hunter (also one of bosses_defeated: a scheduled event).
		"hunter_defeated": hunter_boss.victories > 0,
		# Timed Survival: the finale kill secured the victory (SECURED FINALE).
		"victory_secured": victory_secured,
		# Survive 15 Min: the finale was the Gravebound Pursuer (never the
		# regular finale boss of a world without the hunter).
		"finale_hunter": mode_policy.hunter_finale and not bool(bosses.is_finale_substitute()),
		# The id of this world's regular boss (the Desert's Dune Abomination or
		# the Necropolis Gravekeeper): the result names the boss that was slain.
		"regular_boss": bosses.boss.id if bosses.boss != null else &"",
		# PERMANENT ECONOMY: what GameProgress actually credited for this run
		# (its receipt; zero for a tainted run) and the resulting totals.
		"economy": get_economy_result(),
	}


func get_economy_result() -> Dictionary:
	# Plain data: this run's credited Coins / Skill Points (the service's
	# receipt, never recomputed here) and the wallet after it.
	var earned: Dictionary = GameProgress.get_run_economy(progress_run)
	var character_id: StringName = player.character.id if player != null and player.character != null else &""
	var wallet: Dictionary = GameProgress.get_wallet_view(character_id)
	return {"coins": int(earned.coins), "points": int(earned.points), "coins_total": int(wallet.coins),
		"points_total": int(wallet.points), "character_name": player.character.display_name \
			if player != null and player.character != null else "",
		"eligible": progress_run != null and not progress_run.is_tainted(),
		# Shared progression: the part of the totals above that the Cistern chest paid.
		"trial_coins": int(earned.get("trial_coins", 0)), "trial_points": int(earned.get("trial_points", 0)),
		# Coin Rewards: the shares of collected pickups and opened boss chests
		# (the secured reward walk included).
		"pickup_coins": int(earned.get("pickup_coins", 0)), "boss_coins": int(earned.get("boss_coins", 0))}


func _show_result(victory: bool) -> void:
	# Deferred from the RESULT entry; RESULT is terminal, so this runs once.
	# A queued result must not touch focus, audio or the tree after this
	# arena was detached by a scene replacement.
	if not is_inside_tree() or flow.state != RunFlow.State.RESULT:
		return
	results_shown += 1
	director.spawning_enabled = false
	hazards.accepting = false
	bosses.shutdown()
	oasis.shutdown()
	oasis.hide_modal()
	if log_economy_summary:
		print(CureEconomyModel.format_summary(get_economy_telemetry()))
	Input.set_custom_mouse_cursor(null)
	game_over.show_result(victory, elapsed_time, kill_count, get_result_details())
	# Result navigation returns through the fixture owner, just like Pause.
	if debug_hooks != null:
		game_over.debug_navigation = debug_navigation_requested.emit
	if victory:
		# The victory theme's intro carries the victory motif (no separate
		# stinger); it replaces the area loop at once, on the Music bus.
		_start_victory_music()
	else:
		# One result stinger per run; the arena loop yields to it. (Defeat
		# audio is unchanged: same calls, order, cue, delay and fade.)
		GameAudio.stop_music(0.3)
		GameAudio.play_sfx(&"defeat")
		# Tied to the current music generation: Restart/Title cancel it.
		GameAudio.play_music_after(DEFEAT_MUSIC_CUE, DEFEAT_MUSIC_DELAY, DEFEAT_MUSIC_FADE_IN)
	# GameOver processes Always, so its buttons work over the frozen run.
	get_tree().paused = true


func _start_victory_music() -> void:
	# See VICTORY RESULTS MUSIC. Once per run: a repeated or stale result
	# callback, a language switch, a resize or a redraw never restarts or
	# layers the cue (GameOver re-renders text only). If the cue is still
	# rendering, GameAudio starts it when ready, but only while it is still
	# the wanted cue; nothing is synthesized on this frame.
	if victory_music_requests > 0:
		return
	victory_music_requests += 1
	GameAudio.play_music(VICTORY_MUSIC_CUE, VICTORY_MUSIC_FADE_IN)
	_victory_music_generation = GameAudio.get_music_generation()


# ------------------------------------------------------------------ HUD --

func _on_presentation_changed() -> void:
	_update_locators()
	refresh_hud()


func refresh_hud() -> void:
	# The HUD owns label paths and formatting; the run and its controllers
	# hand over plain data.
	hud.update_run(is_survival, elapsed_time, kill_count, difficulty_level, maxf(0.1, survival_duration),
		mode_policy.scheduled_boss_events, hud_objective)
	hud.update_level(run_state.level, run_state.xp, run_state.xp_to_next_level())
	var build: Dictionary = player.upgrades.get_build_status()
	hud.update_build(int(build.selected), int(build.max), bool(build.complete))
	# The bar and the "/ 27s" suffix use THIS infection's start duration.
	hud.update_condition(run_state.is_infected(), run_state.infection_remaining,
		run_state.get_infection_duration(), run_state.immunity_remaining,
		run_state.get_warning_level(), run_state.cures, run_state.get_capacity(), elapsed_time)
	# Player health: the player's health, straight from the RunState.
	if hud.has_method(&"update_health"):
		hud.update_health(run_state.hp, run_state.max_hp)
	# Identity block: "Human" or "Mutated N/3" + owned names (Plague Core shows
	# whether its infected effects are active). Separate from Skills N/5.
	# Insight: the separate run rank (never a skill) and a SHORT quest line.
	# A world without Desert stations shows it only while its own Insight
	# encounters run (WORLD INSIGHT ENCOUNTERS), under the plain Insight name.
	# Cardless traits add one line each below the identity (Last Stand active /
	# inactive, Momentum's current bonus); nothing without a trait.
	var identity: Array = run_state.mutations.hud_lines()
	identity.append_array(player.trait_hud_lines())
	if world_insight:
		hud.update_character(player.character.display_name, player.weapon.display_name,
			identity, run_state.insight.get_rank(), discovery.objective())
	else:
		hud.update_character(player.character.display_name, player.weapon.display_name,
			identity, run_state.insight.get_rank() if world_insight_encounters else 0,
			_encounter_insight_objective(), INSIGHT_ENCOUNTER_RANK_FORMAT)
	_update_ability_hud()
	_update_event_hud()


func _encounter_insight_objective() -> Variant:
	# The first Insight objective of this world's bound encounters, or null.
	if run_state.expired:
		return null
	for encounter in encounters:
		var objective: Variant = encounter.insight_objective()
		if objective != null:
			return objective
	return null


func _update_event_hud() -> void:
	# Under a result everything event-related stays hidden.
	if flow.state == RunFlow.State.RESULT:
		hud.hide_event_widgets()
		return
	if bosses.schedule != null:
		var boss_state: Dictionary = bosses.get_hud_state(elapsed_time)
		boss_state["secured"] = victory_secured
		hud.update_boss(boss_state, is_survival, elapsed_time, maxf(0.1, survival_duration))
	oasis.refresh_hud()
	travel.refresh_hud()
	hud.update_reward_chests(reward_chests.unopened_in_current_area())
	# The HUD rewrites this line only when its whole second changes.
	hud.update_resonance(resonance.remaining_seconds(), ResonanceGlandModel.BUFF_SECONDS)


func _update_ability_hud() -> void:
	# Ability lines come from stats, not character IDs. The Sand Step line is
	# handed over as a descriptor: the HUD draws {input:dash} as the LIVE dash
	# glyph (RunHUD DASH LINE) instead of a fixed or bracketed key.
	var lines := PackedStringArray()
	var dash_ratio := -1.0
	var dash_message := {}
	# After a secured victory the dash binding means "hold to finish" (the
	# player is disarmed), so the Sand Step line and hint are hidden.
	var dash_shown: bool = player.has_dash() and not victory_secured
	if dash_shown:
		var total: float = maxf(player.get_dash_cooldown_total(), 0.001)
		var remaining: float = player.dash_cooldown_remaining
		if remaining <= 0.0:
			dash_message = LocText.msg("toast.sand_step_dash_ready")
		else:
			dash_message = LocText.msg("toast.sand_step_seconds_s", {"seconds": LocText.number(remaining, 1, 1)})
		dash_ratio = clampf(1.0 - remaining / total, 0.0, 1.0)
	var swings: int = player.get_whirlwind_swings_left()
	if swings == 0:
		lines.append(LocText.translate("toast.whirlwind_next_swing"))
	elif swings > 0:
		lines.append(LocText.tr_format("toast.whirlwind_in_count_swings", {"count": swings + 1}))
	var stats: WeaponStats = player.get_stats()
	if stats.hot_barrel_every > 0:
		if player.get_hot_barrel_shots_left() == 0:
			lines.append(LocText.translate("toast.hot_barrel_ready"))
		else:
			lines.append(LocText.tr_format("toast.hot_barrel_count_max",
				{"count": player.hot_barrel_counter, "max": stats.hot_barrel_every}))
	if stats.soul_harvest_every > 0:
		if player.is_soul_harvest_active():
			lines.append(LocText.tr_format("toast.soul_harvest_percent_percent_walk", {
				"percent": roundi((float(player.soul_buff_multiplier) - 1.0) * 100.0),
				"seconds": LocText.number(float(player.soul_buff_remaining), 1, 1)}))
		else:
			lines.append(LocText.tr_format("toast.soul_harvest_count_max",
				{"count": player.soul_kill_counter, "max": stats.soul_harvest_every}))
	# Character Skill Expansion status lines (only for owned skills).
	if stats.steady_hand_bonus > 0.0:
		if player.is_steady_hand_ready():
			lines.append(LocText.tr_format("skill.steady_hand_ready_percent_percent",
				{"percent": roundi(stats.steady_hand_bonus * 100.0)}))
		else:
			lines.append(LocText.tr_format("skill.steady_hand_percent_percent",
				{"percent": roundi(player.get_steady_hand_progress() * 100.0)}))
	if stats.powder_mark_fraction > 0.0 and combat.powder_marks.mark_count() > 0:
		lines.append(LocText.tr_format("skill.powder_marks_count", {"count": combat.powder_marks.mark_count()}))
	if player.is_backpedal_active():
		lines.append(LocText.tr_format("skill.backpedal_percent_percent_walk",
			{"percent": roundi(float(player.backpedal_bonus) * 100.0)}))
	if stats.harvest_swing_bonus > 0.0 and player.is_harvest_swing_ready():
		lines.append(LocText.tr_format("skill.harvest_swing_ready_percent_percent",
			{"percent": roundi(stats.harvest_swing_bonus * 100.0)}))
	hud.update_abilities("\n".join(lines), dash_ratio, dash_message)
	hud.set_dash_prompt(dash_shown)
	# Ultimate line ({} hides it: NONE equipped, or after the secured victory).
	var ultimate_shown: bool = ultimates.is_equipped() and not victory_secured and not ultimates.closed
	hud.update_ultimate(ultimates.hud_state() if ultimate_shown else {})
	hud.set_ultimate_prompt(ultimate_shown)


func _update_locators() -> void:
	# Edge arrows hide themselves while their target is on screen.
	travel.update_locator()
	var boss_point: Variant = bosses.get_locator_point() if camera.is_inside_tree() else null
	if boss_point is Vector3:
		hud.update_boss_locator(true, camera.unproject_position(boss_point))
	else:
		hud.update_boss_locator(false, Vector2.ZERO)
	oasis.update_locator(camera)
	cures.update_locator(camera)


# -------------------------------------------------------------- areas --

func _apply_area_context(retarget_map: bool) -> void:
	# Tell the long-lived systems about the CURRENT area. Never resets a
	# model: the director keeps its SpawnBudget, the boss director its
	# schedule, the oasis field its model.
	if retarget_map:
		director.set_map(areas.get_map())
	# Solid scenery inside a bounded area's walls (the Necropolis islands,
	# graves, steles, gate beacons): arrivals and boss points avoid it.
	var blocked := areas.get_blocked_zones()
	director.set_area_bounds(areas.get_bounds(), TravelController.AREA_SPAWN_MIN_PLAYER_DISTANCE, blocked)
	bosses.set_area_context(areas.get_music_cue(), areas.get_bounds(), areas.get_current_id(), blocked)
	oasis.set_area_presence(areas.is_oasis_allowed())
	discovery.set_area_context(areas.get_current_id(), areas.get_bounds())
	reward_chests.set_area_context(areas.get_current_id(), areas.get_bounds())
	shards.set_area_context(areas.get_current_id(), areas.get_bounds())
	resonance.set_area_context(areas.get_current_id(), areas.get_bounds())
	coins.set_area_context(areas.get_current_id(), areas.get_bounds())
	medkits.set_area_context(areas.get_current_id(), areas.get_bounds())
	if timed_events != null:
		timed_events.set_area_context(areas.get_bounds(), blocked)
	if necromancers != null:
		necromancers.set_area_context(areas.get_bounds(), blocked, areas.get_map())
	if demi_reapers != null:
		demi_reapers.set_area_context(areas.get_bounds(), areas.get_map())
	if horde != null:
		horde.set_area_context(areas.get_bounds(), blocked, areas.get_map())
	cures.set_area_presence(areas.get_current_id())


func _on_area_arrived(arrival: Vector3) -> void:
	# The area context first: ResonanceGlandController.set_area_context lands
	# every Resonance pull flight of the old area BEFORE the one rescue Cure
	# is explicitly carried (same node, never collected here).
	_apply_area_context(true)
	cures.carry_rescue_pickup(arrival)


func _on_area_entered(area_id: StringName) -> void:
	for encounter in encounters:
		encounter.on_area_entered(area_id)
	# AFTER the encounters (an encounter may retire the way back in its hook,
	# making the area just left one-way): shards of an area the run can no
	# longer reach are carried
	# next to the player and swept in once play resumes after the fade. Their
	# exact XP stays owed in the model meanwhile; nothing is paid during the
	# travel freeze, so no modal can open behind the fade. Only a genuine
	# arrival reaches this (rejected travel and failed loads never do).
	shards.on_area_entered(area_id)


# -------------------------------------------------- inspection contract --
# Plain-data views kept for the debug inspector and validation suites.

func get_area_id() -> StringName:
	return areas.get_current_id()


func get_travel_snapshot() -> Dictionary:
	var data := travel.snapshot()
	data["rescue_pickups_carried"] = cures.rescue_pickups_carried
	return data


func get_economy_telemetry() -> Dictionary:
	# Cure-economy balancing snapshot (plain data). RunState is the single
	# source of truth for infections, cures used and cures collected.
	return {
		"elapsed": elapsed_time,
		"cure": cures.economy.snapshot(),
		"oasis": oasis.rewards.snapshot(),
		"blessing": oasis.blessings.stats_snapshot(),
		"run": {
			"infections": run_state.infection_episode,
			"cures_used": run_state.cures_used,
			"cures_collected": run_state.cures_collected,
			"cures_traded": run_state.cures_traded,
			"cures_carried": run_state.cures,
			"hits_taken": run_state.hits_taken,
		},
	}


func get_encounter_snapshots() -> Dictionary:
	var data := {}
	for encounter in encounters:
		data[String(encounter.name)] = encounter.snapshot()
	return data


# ------------------------------------------------------------- teardown --

func _exit_tree() -> void:
	# Scene changes must not leave the gameplay cursor, rumble, a travel fade
	# or an autoload connection behind (Restart/Title/debug Reset create a
	# fresh arena; every controller is freed with this scene).
	Input.set_custom_mouse_cursor(null)
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	GameInput.stop_rumble()
	# This run's victory music belongs to its result screen: leaving the scene
	# releases ONLY that request (a still-rendering cue then stays cached and
	# silent). A newer request (the next arena, the title) is never touched.
	if _victory_music_generation >= 0:
		GameAudio.stop_music_if_current(_victory_music_generation, 0.0)
		_victory_music_generation = -1
	# Leaving without a result (Restart, Title, debug Reset, quitting) never
	# commits run-end statistics; milestones already committed stay.
	if progress_run != null:
		progress_run.abandon()
	if travel != null:
		travel.cancel_fade()
	if GameInput.active_controller_lost.is_connected(_on_active_controller_lost):
		GameInput.active_controller_lost.disconnect(_on_active_controller_lost)
	if GameInput.aim_source_changed.is_connected(_on_aim_source_changed):
		GameInput.aim_source_changed.disconnect(_on_aim_source_changed)
