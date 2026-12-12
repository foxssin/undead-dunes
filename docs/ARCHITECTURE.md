# Undead Dunes architecture

This document describes the project layout and how one run is composed. It covers:
- who owns which state;
- how the parts talk to each other;
- how to extend the game without growing the Arena.

It is versioned with the code (see [Versioned documents](#versioned-documents)).

Engine: **Godot 4.7.2** standard (GDScript), Jolt Physics, Forward+ (D3D12 on Windows) by default; the Compatibility renderer is also supported.

## 1. Folder layout

### Scenes

| Path | Responsibility |
|---|---|
| `scenes/run/` | `arena.tscn`: one run (composition root, actor containers, GameUI, authored `Encounters`) |
| `scenes/player/` | `player.tscn` |
| `scenes/enemies/` | `enemy.tscn` (base) and inherited variant scenes (jackal, bloated, carrion vulture, burrowing scorpion, bosses) |
| `scenes/combat/` | `bullet.tscn` |
| `scenes/areas/` | area visuals (`surface_area.tscn`, `cistern_area.tscn`) and `desert_tile.tscn` |
| `scenes/ui/menus/` | title, character select and card, pause, game over, upgrade, audio options |
| `scenes/ui/hud/` | `run_hud.tscn` |
| `scenes/ui/progression/` | `progress_screen.tscn` (read-only Progress screen, instanced by Title and Pause) |
| `scenes/debug/` | `debug_arena.tscn` (debug-only fixture; never exported) |

### Scripts

| Path | Responsibility |
|---|---|
| `scripts/run/` | Run core: `arena.gd`, `run_flow.gd`, `run_modal.gd`, `run_encounter.gd`, `encounter_context.gd`, `encounter_modal.gd` (paused choice owned by an encounter), `run_session.gd` (autoload), per-run models (`run_state`, `mutation_state`, `insight_state`, `blessing_state`), `mutation_controller.gd` |
| `scripts/combat/` | `combat_controller.gd`, `bullet.gd`, `melee_slash.gd`, `damage_source.gd`, `impact_context.gd`, `bleed_spread.gd`; Character Skill Expansion effects `powder_marks.gd`, `shrapnel_field.gd`, `shrapnel_context.gd`, `blood_trail.gd` and their bounded query helper `effect_queries.gd`; combat lifecycle primitives (package 4a) `death_context.gd` and `deferred_effect_queue.gd` |
| `scripts/ultimates/` | Unlockable Ultimates: `ultimate_controller.gd` (run-owned controller), pure preloaded models `ultimate_catalog.gd` (the one data table: six options, prototype numbers), `ultimate_charge.gd`, `combat_activity.gd` (active combat time and the economy's qualified seconds: recent direct hit AND recent real input), `ultimate_rules.gd` (ownership on `ProfileData`: retained rights from before the skill trees or a skill tree purchase; the P1 boss bridge is retired), `ultimate_context.gd`, `ultimate_visuals.gd` (retired placeholder meshes; only the shared metadata key remains); `effects/` (one bounded model per Ultimate on the `ultimate_effect.gd` contract). Their pixel presentation is one batched view per equipped run in `scripts/presentation/ultimate_pixel_art.gd` / `ultimate_pixel_fx.gd` (Paket F, see [Ultimate Pixel](ULTIMATE_PIXEL.md)) |
| `scripts/cures/` | `cure_controller.gd`, `cure_pickup.gd`, `cure_art.gd` (procedural Antiserum ampoule pixel art, shared cached quads) |
| `scripts/shards/` | Mutation Shards: `mutation_shard_controller.gd`, `mutation_shard_model.gd` (pure ledger), `mutation_shard_art.gd` (procedural pixel textures) |
| `scripts/resonance/` | Resonance Gland: `resonance_gland_controller.gd`, `resonance_gland_model.gd` (pure ledger: own RNG stream, gates, timers), `resonance_gland_art.gd` (procedural pixel art) |
| `scripts/upgrades/` | `level_up_controller.gd`, catalog, rank state, weapon stats, attack payload, melee arc |
| `scripts/oasis/` | `oasis_controller.gd`, oasis field, site, models (`oasis_model.gd` appearance/channel, `oasis_reward_model.gd` the twelve-option reward pool); tuning in `scripts/definitions/oasis_reward_rules.gd` and `blessing_definition.gd`, the slot in `scripts/run/blessing_state.gd` |
| `scripts/boss/` | `boss_director.gd`, `boss_schedule.gd`, `optional_boss_controller.gd` |
| `scripts/insight/` | `discovery_controller.gd`, discovery field, model, visibility |
| `scripts/areas/` | `area_controller.gd`, `travel_controller.gd`, travel model, portal, area visuals, desert ground |
| `scripts/challenges/` | authored encounters (`cistern_challenge.gd`; `identity_encounter.gd` with its model, modal, pure route model `identity_route_model.gd`, bounded world probe `site_probe.gd` and the procedural wreck placeholder `caravan_wreck.gd`, used by the Abandoned Caravan, internal id `forgotten_shelter`; the recurring Endless Runner ring `runner_ring_encounter.gd` with its pure schedule `runner_ring_schedule.gd` and bounded layout planner `runner_ring_layout.gd`, tuned by `scripts/definitions/runner_ring_rules.gd` / `data/encounters/runner_ring.tres`) |
| `scripts/director/` | spawn director, spawn budget, spawn points, `specialist_attack_budget.gd` (run-owned bound on simultaneous specialist attacks) |
| `scripts/enemies/` | `enemy.gd` (base), `specialist_enemy.gd` (shared specialist layer) and enemy and boss behaviours; `terrain_steering.gd` (per-enemy state of the local boundary following around static scenery, created lazily on the first scenery stall) and `terrain_steering_budget.gd` (run-owned per-physics-tick probe bound, held by the `SpawnDirector` like the specialist attack budget); `ai/` (package 4b, pure actor-owned AI models: `enemy_ai_context.gd`, `range_intent.gd`, `attack_phase.gd`; see [`ENEMY_AI_CORE.md`](ENEMY_AI_CORE.md)) |
| `scripts/player/` | `player.gd` |
| `scripts/characters/` | `character_catalog.gd` (stable character index order) |
| `scripts/economy/` | `cure_economy_model.gd` (in-run Cure economy); `meta_economy_rules.gd` (permanent Coins and Skill Points: approved rates and idempotent settlement, see [`META_ECONOMY.md`](META_ECONOMY.md)) |
| `scripts/hazards/` | hazard field (its request queue is a `DeferredEffectQueue`, package 4a), infectious puddle |
| `scripts/definitions/` | Resource classes (`*Definition`, `*Rules`) used by `data/**/*.tres` |
| `scripts/ui/menus/` | every menu script, including Controls, mutation, oasis gift and Insight discovery |
| `scripts/ui/hud/` | `run_hud.gd`, `cure_locator.gd` |
| `scripts/ui/` | shared UI helpers: prompt glyph and bar, prompt line, `prompt_flow.gd` (a wrapping message with live input glyphs; the HUD's input toasts), menu focus |
| `scripts/ui/progression/` | `progress_screen.gd`, `achievement_icon_slot.gd` (the square, non-focusable artwork frame left of each Achievements row; shows the optional `AchievementDefinition.icon`, empty by default; Content rows have none), `achievement_banner.gd` (non-interactive notice owned by `GameProgress`; it reports its occupied area so the run HUD's centre notifications stay clear of it) |
| `scripts/input/` | `GameInput` autoload, input settings, prompt catalog, keyboard key-label resolver (`KeyLabelResolver`: stable special-key names, dead-key composition rejection, test seam) |
| `scripts/localization/` | `GameLocale` autoload, `LocText` |
| `scripts/audio/` | `GameAudio` autoload, synthesizer, sound bank, `character_skill_audio.gd` (the pure, run-owned router from successful Character Skill / Bleeding Edge events to SFX requests; names no autoload) |
| `scripts/progression/` | `GameProgress` autoload (`progression_service.gd`), `ProgressRun`, `ProgressionRules`, `ProgressionCatalog`; `profiles/` (owner, data, codec, stores, the economy and skill tree sections, the migrations), `achievements/` (definition, metrics), `unlocks/` (definition, policy), `skill_trees/` (the tree catalog, purchase / respec rules and the immutable run snapshot `SkillTreeBuild`; see [`SKILL_TREES.md`](SKILL_TREES.md)), `shared/` (the shared-node catalog and purchase / shared respec / run-effect rules; the `shared_progression` profile section and its one-time migration live in `profiles/`; see [`SHARED_PROGRESSION.md`](SHARED_PROGRESSION.md)) |
| `scripts/platform/` | storefront seam: `PlatformProvider` contract and the offline `NullPlatformProvider`; `steam/` is an empty folder reserved for the future adapter |
| `scripts/debug/` | debug fixture and hooks (debug builds only; never exported) |

### Data, tests and other folders

| Path | Responsibility |
|---|---|
| `data/` | shared read-only tuning resources (`.tres`) |
| `data/progression/` | `progression_catalog.tres` (the registration point), `achievements/*.tres`, `unlocks/*.tres`. Player profiles live in `user://profiles/<id>/`, never in `res://` |
| `tests/` | versioned headless and visual test suites; see [`tests/README.md`](../tests/README.md). Never exported |
| `docs/` | Versioned: this file, `META_PROGRESSION.md`, `COMBAT_AND_IDENTITY.md`, `STEAM_INTEGRATION_PLAN.md`, `ENGINE_UPGRADE_DECISION.md`. All other reports are local only (git-ignored) |
| `addons/` | third-party addons with their licenses (untouched) |

### Meta progression folders

Local meta progression is implemented; the storefront adapter is not. Details, the profile schema and the commit rules are in [`META_PROGRESSION.md`](META_PROGRESSION.md).

| Folder | Content | Rules |
|---|---|---|
| `scripts/progression/` | `GameProgress` autoload: profile load/save, run facts, achievement and unlock policy, save batching, leases, taint handling, optional platform mirror. `ProgressRun` (one run's frozen facts and lifecycle), `ProgressionRules`, `ProgressionCatalog` | Gameplay reports **facts** (run result, trial cleared, optional boss reward). Only this service decides achievements and unlocks. Grants are idempotent per stable ID |
| `scripts/progression/profiles/` | `ProfileOwner`, `ProfileData`, `ProfileCodec`, `ProfileStore`, `MemoryProfileStore` | Pure models; versioned, bounded, validated JSON; atomic temp/backup protocol |
| `scripts/progression/achievements/` | `AchievementDefinition`, `ProgressMetrics` | Only supported metrics; no expressions or scripts in data |
| `scripts/progression/unlocks/` | `UnlockDefinition`, `UnlockPolicy` | Locks are enforced at selection and run start |
| `data/progression/` | Catalog, achievement and unlock resources, optional platform API names | Stable IDs never change; API names are never renamed after publishing |
| `scripts/ui/progression/`, `scenes/ui/progression/` | Progress screen, achievement notice | Read-only views of `GameProgress` |
| `scripts/platform/` | `PlatformProvider` contract, `NullPlatformProvider`; `steam/` reserved for a provider loaded by path | A mirror only. It never grants local rewards (see [`STEAM_INTEGRATION_PLAN.md`](STEAM_INTEGRATION_PLAN.md)) |

## 2. Ownership of one run

`Arena` ([`scripts/run/arena.gd`](../scripts/run/arena.gd)) is the **composition root and run loop**. It names no area, trial, oasis gift, Insight site or optional boss.

### What the Arena owns

| State | Notes |
|---|---|
| `RunFlow` | The one run-flow state machine, plus every **entry effect**: pause, cursor, music duck, rumble stop, disarming, modal exclusivity |
| `elapsed_time` | The one active clock, plus the fixed per-frame and per-physics-step order |
| Kill pipeline | Kill count, the kill's XP dropped as a Mutation Shard, scheduled-boss bookkeeping |
| Run end | Survival victory decision; result finalized exactly once; pause, Restart/Title, controller loss; teardown |
| Blockers | Combines blockers from the boss director and every encounter |

### Controllers

Each controller is a child of the `Controllers` node, created in `_compose_controllers()`.

| Owner | Owns | Reports with |
|---|---|---|
| `CombatController` | attacks (bullets, melee), contact and hazard hit judging, transient actor cleanup; the bounded weapon effects of the Character Skill Expansion: `PowderMarks` (marks, explosion queue), `ShrapnelField` (ground shards), `BloodTrail` (Sand Step contact and trail), plus Harvest Swing counting in `perform_melee`. All of them advance in the PLAYING physics step, are cleared by `clear_transient_actors` (travel) and `cancel_pending_effects` (secured finale), and deal damage through `Enemy.take_attributed_hit` with their own secondary `DamageSource` kinds, so kills use the one kill pipeline. CHARACTER SKILL AUDIO: the models emit signals for successful events only (`mark_applied`, `blast_executed`, `shard_dropped(attack_id)`, `shard_struck`, `trail_activated`); the controller forwards them, one Bleeding Edge application cue per swing with an accepted `Enemy.apply_bleed` and one inherited cue per step with real spread transfers, to its `CharacterSkillAudio` router (per-frame/per-trigger bundling, flow gate, attempted-vs-started counters; sink = `GameAudio.play_sfx`), cleared with the models. No audio queue, no gameplay change | `hit_accepted(result, source)` |
| `UltimateController` (composed right after combat; [`scripts/ultimates/ultimate_controller.gd`](../scripts/ultimates/ultimate_controller.gd)) | the run's FROZEN Ultimate loadout (`GameProgress.resolve_ultimate` at `_ready`; NONE is valid and changes nothing), its ONE charge (`UltimateCharge`), its ONE effect object and the shared active-combat clock (`UltimateCombatActivity`, also the economy's qualified seconds, fed by qualifying direct hits and `Player.input_activity_steps`). Activation arrives as `Player.ultimate_requested`; weapon modifiers see `Player.trigger_fired` (one per regular trigger) and `CombatController.note_direct_hit` (real bullet hits); Last Harvest sees `Player.ultimate_dash_step`. Effects damage only through `Enemy.take_attributed_hit` with `DamageSource.ULTIMATE` / `ULTIMATE_BURN` (secondary kinds: no proc, no charge; a regular enemy killed by them still earns its kill Coin) and use bounded `EffectQueries` with explicit max results. Advanced in the PLAYING physics step after the weapon effects; `cancel_for_travel` (AREA_TRAVEL entry), `cancel_for_result` (secured finale and RESULT entry: closes for good) | `changed`; the Arena calls `advance`, `on_kill_accepted(enemy, direct, summoned)`, `cancel_for_travel`, `cancel_for_result`, `hud_state`; qualified seconds go to the injected sink (`Arena._on_qualified_seconds` -> `ProgressRun.record_qualified_seconds`) |
| `CureController` | ground cures, drops (`CureEconomyModel`, loot rng), rescue cure, infection heartbeat; the oasis reward Cure (`can_place_oasis_cure` / `place_oasis_cure`: source `oasis`, only with free ground capacity, never replacing another pickup, no roll) | `infection_cleared`, `changed` |
| `MutationShardController` (composed right after the cures) | collectible enemy-kill XP: run-owned ledger (`MutationShardModel`: records, spatial buckets, merging, per-area cap with exact aggregation, bounded drain into `RunState.add_xp`), proximity pickup, area ownership, the one-way-return carry and the finale sweep, MultiMesh pixel visuals, the throttled pickup sound. No `_process`: the Arena drives it; `advance` is guarded as a whole step, so a listener re-entering it during `changed` or the level-up request is refused (at most one drain budget per outer frame). Reward deposits (`deposit`: an ordinary collectible bundle, e.g. Scavenge Supplies) and named collection bonus sources (`set_xp_bonus_source`; the model's separate bonus ledger is evaluated at collection, carries fractions and is paid from the SAME drain budget after the base) | `changed`; requests level-ups through `check_level_up`; the Arena calls `drop`, `advance`, `set_area_context`, `on_area_entered`, `begin_finale_sweep`, `skip_sweep`, `is_settled`, `cancel_for_result`; the OasisController calls `deposit`, `can_deposit`, `set_xp_bonus_source` |
| `ResonanceGlandController` (composed right after the shards) | the Resonance Gland world drop and its buff: run-owned ledger (`ResonanceGlandModel`: its OWN RNG stream derived from the loot seed by a salted hash, 30 active-second spawn cooldown, at most 2 ground glands across all areas, 20 s ground lifetime, the 30 s buff that refreshes and never stacks), proximity pickup (0.75 m), a pooled two-slot visual root of its own (never `Pickups`, which the CureController treats as Cure-only), the player's resonance tint. No `_process`: the Arena drives it, PLAYING only, right before the shards, and hands its `collection_radius()` (1.75 m or 7.0 m) to `shards.advance()` in the same frame. RESONANCE PULL (Resonance item pickups patch): it is the ONE driver that, with only the active share of each step (`min(delta, buff left before the tick)`, capped at `MutationShardModel.MAX_STEP`), moves other ground glands (`model.pull`) and asks the CureController (`advance_resonance_pull`, pouch-budgeted) to move usable ground Cures of the current area towards the feet at `ResonanceGlandModel.PULL_SPEED` (shared `pull_point`, no overshoot, own floor height, bounds-clamped); flights land on expiry, area change, SECURED (`land_flights`) and the result. Glands are still taken only by `collect_near`, Cures only by `CureController.collect_touching`. Guarded as a whole step against reentrant `advance`. `grant_reward_buff` (Resonant Water) starts/refreshes the same buff from an intentional reward, only in PLAYING or the OASIS choice, never after the result; it touches no ground gland, roll, cooldown or cap | `changed`; the Arena calls `on_enemy_killed`, `advance`, `collection_radius`, `remaining_seconds`, `set_area_context`, `land_flights`, `cancel_for_result`; the OasisController calls `can_grant_reward_buff`, `grant_reward_buff`; it calls the CureController's `advance_resonance_pull`, `land_resonance_pulls`, `resonance_pull_count` |
| `LevelUpController` (`RunModal`) | UPGRADE modal, frozen offer, upgrade rng | `resolved`, `changed`, `upgrade_applied(id)` |
| `MutationController` (`RunModal`) | MUTATION modal (identity lives in `RunState.mutations`) | `resolved`, `changed` |
| `OasisController` (`RunModal`) | OASIS modal, drinking channel, the reward POOL (`OasisRewardModel`: twelve options from `OasisRewardRules`, availability, the weighted instant/blessing/any draw and shuffle on its own reward RNG stream, the frozen offer, validate-then-apply claims), the ONE blessing slot (`BlessingState`: time- or charge-based, shared with the Forgotten Shelter). Pushes the slot's derived values (Player walk/attack/damage, the shard bonus source); answers `infection_delta` (Steady Pulse) and `on_hit_accepted` (Oasis Ward). Uses shards, cures and resonance as narrow claim services | `infection_cleared`, `resolved`, `changed` |
| `OptionalBossController` | optional-boss summon permission, reward ledger commit | (called by Discovery and the kill pipeline) |
| `DiscoveryController` (`RunModal`) | DISCOVERY modal, Insight sites (field, model, menu), Interact input | `resolved`, `changed` |
| `TravelController` | AREA_TRAVEL sequence, portal channel, generation-guarded fade tween | `arrived`, `entered`, `resolved`, `changed` |
| `TimedEventController` (Timed Survival only; [`scripts/timed/`](../scripts/timed/)) | the authored Timed timeline as explicit run-owned states (`TimedEventModel`: event phases, obelisk hold, guardian ledger; data `TimedEventSchedule`): Runner ring, optional Cursed Obelisk + guardians, Vulture wave, the finale hand-over, timeline pressure on the `SpawnDirector`, its HUD lines/locator and the SECURED finale panel with the finish hold; owns the run's ONE `ObeliskZoneField` (handed to every enemy by the `SpawnDirector`, active exactly while the 4.5 m circle is shown: enemies outside chase 30 % slower, at 70 % of their normal pursuit speed, while the player stands inside) | `changed`; reserves the obelisk chest through `request_chest()`; the Arena calls `advance`, `on_kill_accepted`, `close_for_victory`, `cancel_for_result`, `advance_secured` |
| `RewardChestController` (composed LAST) | collectible reward chests: run-owned ledger (`RewardChestModel`), bounded placement, Interact opening (gets the press before Discovery/encounters), return-portal hint; pays bonus levels, Cures and the run-only second slot through `RunState`/`CureController`, and an OWED BLESSING (ledger field, paid once by the first payout) through the run's one blessing owner (`OasisController.grant_blessing`, handed in by the Arena); the label shows it and, live, the blessing it replaces | `changed`, `opened(id, outcome)`; producers call `request_chest()` (Arena kill pipeline, `OptionalBossController`, `context.reward_chests`) |
| `RunEncounter` nodes | authored map- or area-specific encounters (children of `Encounters` in the arena scene: `CisternTrial`, `ForgottenShelter` = the Abandoned Caravan, `RunnerRing` = the recurring Endless Runner ring on the first map's surface); per-run state, optional `EncounterModal`, optional `reserved_points()`, optional `activity_block_reason()` | answers to blocker queries; `context.request_level_up`, `context.request_modal`, `context.grant_blessing`, `context.reward_chests`, `context.director.spawn_definition` (and the generic admission hooks `reserve_slots` / `set_arrival_hold` / `release_owner`), `context.activity_block_reason(self)`; `milestone_committed(id, subject)` |

### Shared scene nodes

These keep their own contracts: `SpawnDirector`, `HazardField`, `BossDirector`, `OasisField`, `AreaController`.

Autoloads (`RunSession`, `GameAudio`, `GameLocale`, `GameInput`, `GameProgress`) outlive scenes and hold **no** run state, apart from the session choices kept in `RunSession`. `GameProgress` holds the profile and only a reference to the currently active `ProgressRun`; the Arena owns that record.

### Meta-progression facts

| Fact | Reported by | Boundary |
|---|---|---|
| Run start (character id, mode, starting map id, eligibility) | Arena `_ready` → `GameProgress.begin_run()` | After the run-start gate in `_enter_tree` |
| Verified encounter milestone | `RunEncounter.commit_milestone(id, subject)` → Arena forwards (`milestone_committed`) | Right after the encounter's own once-only reward reservation (and, where it grants one, the reward commit) |
| Genuine kill by enemy id | Arena kill pipeline → `ProgressRun.record_kill(definition.id)` | Every accepted kill; committed only with the run result |
| Permanent economy inputs (eligible kills, qualified seconds, verified regular boss victories) | Arena kill pipeline (`record_kill(..., economy)` from spawn provenance + damage family, never a boss; `record_scheduled_boss(token, economy)` with the same positive eligibility for the boss bonus: an unattributed / debug / excluded boss death stays a verified boss victory but is no `economy_bosses` fact) and the `UltimateController` qualified-seconds sink (`record_qualified_seconds`) | Cumulative facts ride the live runtime facts, the result and the abandonment; `GameProgress` settles only the delta over its per-run watermark for the run's frozen character (checkpoint, RESULT reconciliation, Restart/Title never double-award) and writes the run receipt back (`ProgressRun.economy_receipt`, shown by the result screen). A live boss fact records the character's boss victory (no Ultimate is granted since the skill trees). See [`META_ECONOMY.md`](META_ECONOMY.md) |
| Permanent skill tree build | Arena `_ready` → `GameProgress.capture_run_build(spawned character id)` → `Player.apply_meta_build` (walking, weapon damage via `UpgradeState`) and `MutationState.set_meta_shard_radius_multiplier` | Captured ONCE before `begin_run`; immutable for the run; purchases / respecs are refused while the run is active and never reach a running build. Package 3a: the same build freezes the valid passive loadout, which composes the run's ONE `PassiveController` (`Arena._compose_controllers`) and binds the passive cards into the pool (`UpgradeState.bind_passives`). Package 3b: the controller owns at most one effect per equipped passive (Warden Blades, Sentinel Revolvers; both together with Shared Passive Slots II), each with its own view, rank and budgets; the Arena code is unchanged. See [`SKILL_TREES.md`](SKILL_TREES.md), [`PASSIVES.md`](PASSIVES.md) |
| Optional boss victory | `OptionalBossController.reward_committed(boss_id)` → Arena forwards | Only after `commit_optional_reward()` succeeded |
| Run result | Arena `_enter_result()` → `ProgressRun.finish()` | The single RESULT entry; Survival wins only with the real requirement. A Timed Survival secured finale commits once at the end of the finale frame instead (the RESULT entry then commits nothing again) |
| Run abandoned | Arena `_exit_tree()` → `ProgressRun.abandon()` | Restart, Title, debug Reset, exit |

Character level and XP are not progression facts. Shard collection therefore commits nothing; the result screen reads `RunState.level` when it opens, which after a secured finale is after the shard sweep was paid (the progress commit at the end of the finale frame is unchanged and never repeated).

The Arena forwards milestone ids without naming them. A run is tainted (commits nothing) when it is an explicit debug fixture or used a debug lock bypass; a debug engine alone never taints a run.

## 3. Interfaces

- **RunFlow** ([`run_flow.gd`](../scripts/run/run_flow.gd), RefCounted)
  - It is a pure model: the `TRANSITIONS` table, `request(next) -> bool`, `can_enter`, `is_playing`, a bounded history and a rejected-request counter.
  - Exactly **one** entry handler is passed to the constructor, and that handler is the Arena. Controllers get the RunFlow to read the state and request transitions. They never subscribe to entries.
  - A rejected request changes nothing. This is how stale deferred calls and late signals are neutralized.
- **RunModal** ([`run_modal.gd`](../scripts/run/run_modal.gd), Node)
  - Base class for paused choices. `modal_state` names its flow state.
  - When its state is entered, the Arena calls `enter_modal(previous)`. The modal opens **deferred**, and only if it is still in the tree and the flow is still in its state; otherwise it counts as a stale opening. On opening it pauses the tree, hides the custom cursor, ducks music and calls `open_modal()`.
  - `hide_modal()` and `cancel_for_result()` close it.
  - When the choice is complete, the modal emits `resolved`. The Arena then applies the **single resume policy** (`_resume_after_modal`):
    1. a pending mutation, unless a Survival win is due;
    2. otherwise queued level-ups (`present_next()` if UPGRADE is already open);
    3. otherwise `RunFlow.resume_state()`: PLAYING, or SECURED after a secured Timed finale.
- **RunEncounter** ([`run_encounter.gd`](../scripts/run/run_encounter.gd), Node)
  - `area_id` restricts the encounter to one area; empty means every area.
  - Hooks: `bind_context`, `_on_bound`, `advance`, `on_area_entered`, `allows_boss_advance`, `travel_block_reason`, `sealed_portal_caption`, `interaction_block_reason`, `summon_block_reason`, `activity_block_reason` (non-empty while the encounter runs a scripted combat activity; see below), `owns_spawning`, `on_run_result`, `reserved_points` (the encounter's own event spaces; the Arena appends them to the run's reserved points), `snapshot`, `debug_defeat_wave`, `get_modal`.
  - Every default is neutral, so an encounter overrides only what it changes.
  - **Scripted-activity exclusion.** `EncounterContext.activity_block_reason(self)` returns the first non-empty `activity_block_reason()` of every OTHER encounter (the Arena answers it generically, never naming one). An encounter asks it before starting its own scripted fight and DEFERS; nothing is cancelled by it, and it never affects Insight, travel or summons. Shipped: an accepted Abandoned Caravan route and a running Runner ring exclude each other.
  - **Encounter admission on the `SpawnDirector`** (generic, owner-keyed): `reserve_slots(owner, n)` claims n FREE slots of the hard live cap (all or nothing, never evicting; ordinary arrivals and unreserved non-boss spawns treat them as occupied, `spawn_definition(..., {"reservation": owner})` consumes one), `limit_reservation`, `set_arrival_hold(owner, hold)` pauses only the ordinary schedule (bank discarded on every change, so no burst), and `release_owner(owner)` drops both on every exit path. Boss and rescue paths ignore reservations (they always win a contested slot). Independent of `spawning_enabled` and of the Timed timeline pressure.
- **EncounterModal** ([`encounter_modal.gd`](../scripts/run/encounter_modal.gd), RunModal)
  - A paused choice owned by an encounter (flow state `ENCOUNTER`). The encounter creates it in `_on_bound` and returns it from `get_modal()`. The Arena registers it like every modal (flow, music duck, `resolved` → single resume policy, `changed` → HUD, result cancellation) and remembers which encounter modal requested `ENCOUNTER`, so several encounters may own one.
- **EncounterContext** ([`encounter_context.gd`](../scripts/run/encounter_context.gd), RefCounted)
  - Typed service bundle: flow, run state, player, spawn director, boss director, areas, HUD, cures, a read-only `blessings` view, `clock`, `request_level_up`, `refresh_portal`, `request_modal`, `grant_blessing` (the existing BlessingState rules), `interaction_blocker`, `activity_blocker` (`activity_block_reason(asker)`: another encounter's scripted activity), `reserved_points` (active event spaces to keep clear of), `interrupt_channels`, `seed_value` (the run's area seed), `debug_enabled`.
  - Encounters never receive the Arena.
- **Callables instead of back-references.** Controllers receive cross-cutting questions as Callables, so none of them holds the Arena:
  - the clock (`get_elapsed_time`);
  - blockers (`travel_block_reason`, `interaction_block_reason`, `_summon_block_reason`, `sealed_portal_caption`);
  - the victory check (`_check_survival_victory`).
- **No reflective access.** Nothing uses `get()`, `set()` or `call()` with string names on the Arena. Debug hooks and tests use the public controller APIs, for example `arena.level_ups.choose(id)`, `arena.travel.debug_travel_now()` and `arena.finish_run(false, &"hit")`.

## 4. Run-flow state machine and event flow

```
PLAYING -> PAUSED | UPGRADE | RESULT | OASIS | AREA_TRAVEL | MUTATION | DISCOVERY | ENCOUNTER | SECURED
PAUSED -> PLAYING | TRANSITION | SECURED        TRANSITION -> PAUSED (scene change rejected)
UPGRADE -> PLAYING | RESULT | MUTATION | SECURED
OASIS / AREA_TRAVEL -> PLAYING | UPGRADE | RESULT | MUTATION | SECURED
MUTATION -> PLAYING | UPGRADE | RESULT | SECURED
DISCOVERY / ENCOUNTER -> PLAYING | UPGRADE | MUTATION | RESULT | SECURED
SECURED -> PAUSED | UPGRADE | MUTATION | RESULT
RESULT -> (terminal; Restart/Title reload the scene)
```

The numeric values are a debug and test contract (0 = PLAYING … 8 = DISCOVERY, 9 = ENCOUNTER, 10 = SECURED). New states must be **appended**.

**SECURED (Timed Survival finale, fail closed).** `RunFlow.secure()` is a one-way flag: PLAYING can never be entered again, SECURED cannot be entered before it, and every resume (`resume_state()`) goes to SECURED. Because the clock, infection, contact/hazard judging, projectiles, the directors and the timeline are all gated on PLAYING, none of them runs after the victory; `accepts_same_frame_events()` stays true only for the finale frame itself (one blast that killed the boss and its neighbours) and closes at its end. The tree keeps running (the player walks), the player is disarmed, enemies are frozen (`PROCESS_MODE_DISABLED` removes their bodies from physics) and retired a few per frame without death, and only `advance_secured()` runs: queued choices, the Mutation Shard sweep (every remaining shard, the boss's own reward and same-frame drops included, flies in within `SWEEP_SECONDS` + `MAX_SWEEP_STAGGER` of model time, independent of visuals) and its bounded drain, the reward chest (`RunFlow.allows_world_interaction()`), the HUD and the finish hold. Pause, UPGRADE and MUTATION return to SECURED; RESULT follows once the finale chest was opened, every shard was paid and every choice resolved (then `SECURED_SETTLE_SECONDS`), or after the finish hold. The hold skips only the visual sweep (`skip_sweep` moves every shard's XP to the owed queue); the owed XP is still paid in bounded steps, its choices still open, and the run finishes by itself once settled (no second hold, no chest re-payment, no second progress commit).

**Per frame** (`advance_frame`, PLAYING only):

> pending mutation → clock → Survival win → infection expiry (the countdown's share of the step comes from `OasisController.infection_delta`, split exactly at a Steady Pulse's end BEFORE the blessing ticks; immunity and every other timer use the full step) → cures → blessing → rescue → scheduled boss (unless an encounter holds it) → Timed timeline (Timed Survival only) → encounters → spawn director → hazards → oasis field → travel → heartbeat → locators and HUD → discovery hints → reward chests → Resonance Gland (buff tick, ground expiry, cooldown, pull of glands and usable Cures with the step's active share, landing on expiry, proximity pickup) → Mutation Shards (last, with the gland's collection radius of this frame: proximity pickup, flights, bounded drain; a gained level requests UPGRADE like a kill did)

**Shard collection radius.** The Arena's `shard_collection_radius()` is `MutationState.shard_collection_radius(resonance radius)`: the larger of the Resonance radius and the normal radius (+ Crystal Veins), then the run's frozen skill tree multiplier once, bounded by `MAX_PICKUP_RADIUS`. `MutationShardModel.advance(delta, feet, area, radius)` takes the radius explicitly (default 1.75 m, so older callers are unchanged); there is no global mutable radius. The model sanitizes it (non-finite or non-positive → 1.75 m, clamp to `MAX_PICKUP_RADIUS` 8 m) and visits `ceil(radius / CELL_SIZE)` bucket cells in every direction (the default keeps its 3x3 query; 7 m visits 9x9 = 81 cells at most). Merging, aggregation and the exact XP economy do not depend on it; a flight already under way finishes the same way when the radius shrinks.

**Per frame in SECURED** (`advance_secured`): pending mutation → Mutation Shard sweep and bounded drain → queued level-up → enemy retirement → reward chests → status visuals, locators and HUD → finish hold (skips only the visual sweep) → automatic finish after the opened finale chest once every shard was paid. The Resonance Gland is not advanced in SECURED (its buff stays frozen; the sweep uses the default radius and collects everything anyway). `_secure_victory` lands every Resonance pull flight; SECURED never pulls or collects Cures or glands and the shard sweep never includes them.

**Per physics step** (PLAYING only, re-checked after each step):

> cure pickups → oasis channel → contact hits → portal channel → weapon effects (Bleeding Edge spread queue, Powder Mark ageing and at most four explosions, Shrapnel shard queries, Blood Path trail queries) → Ultimate step (active-combat clock, charge, the one running effect)

The Player reads the `ultimate` action inside its own physics step (after the Arena's step, like Sand Step), so an accepted Last Harvest dash moves in that same step. An Ultimate cutting dash and Sand Step share one explicit mutex (`Player.set_ultimate_motion_lock`): only one of them moves the body per step and neither spends the other's cooldown or charge.

A Cure moved by the Resonance pull in `_process` is still collected only here, by the trigger overlap the physics server refreshes in the next physics step.

**Weapon action ids and effect order.** The Player hands every valid trigger, swing and Sand Step dash a unique id from one run-owned counter (`AttackPayload.attack_id`, `Player.current_dash_id`); a Double Blast follow-up keeps its trigger's id. Inside one Player physics step the order is: dash movement (`move_and_slide`) → `dash_step` (Blood Path contact) → attack at the end of the step. Bullets report Powder Mark contacts before their damage, and a selected Shrapnel pellet drops its shard only from its own physics step.

The end of Sand Step protection replays the first three steps with zero added time.

**Kill pipeline** (`on_enemy_defeated`): kills are accepted in PLAYING and in the states that a PLAYING step can enter mid-frame (`RunFlow.accepts_same_frame_events`). The order is:
1. an optional boss lost without a real kill is rejected;
2. count the kill (and tally it by stable `EnemyDefinition.id` in the run's `ProgressRun`, flagged as a VALID DIRECT weapon kill only for a `PROJECTILE`/`MELEE` death of a non-summoned enemy), run the weapon death procs once, then report it to the `UltimateController` (kill charge for regular direct kills only, never while an effect runs);
3. XP: the kill's actual, director-scaled `get_xp_reward()` is **dropped** as a Mutation Shard at the death position in the current area (zero XP drops nothing; nothing is granted here, only collection pays through `RunState.add_xp`);
4. cure drop, then the Resonance Gland roll: an ordinary kill (not a boss, optional boss or rescue carrier, not after a secured victory) rolls the same unscaled `get_cure_drop_chance()` again, independently, on the gland's own RNG stream and gates (the Cure's `loot_rng`, gates and outcome are never read or changed);
5. the Timed timeline's guardian credit (accepted kills only), then optional-boss reward or scheduled-boss bookkeeping; a Timed Survival finale kill secures the victory here (before any modal callback) and reserves the finale chest with the boss's earned Cure;
6. Survival check (before any level-up can open);
7. HUD refresh;
8. level-up check (for levels queued by other sources; the kill itself queues none).

Removal paths (distance cleanup, cap replacement, crowd thinning, travel clean-up, secured retirement, encounter aborts) never emit `defeated`, so they never drop a shard.

**Accepted hits** (`CombatController.hit_accepted` → `Arena._on_hit_accepted`): a stale callback after a secured victory is refused first; then `OasisController.on_hit_accepted(result)` lets an active Oasis Ward turn a NEW cured/infected/worsened hit's immunity into max(running, 4 s) and use one charge (fatal, immune, protected and replayed hits use none; a `RunState.hits_taken` mark refuses replays); then channels are interrupted, a new infection restarts the heartbeat and a fatal hit ends the run. The accepted hit's own immunity is composed once, centrally, in `RunState.get_hit_immunity()`: base + mutation offsets (Scar Armour) + the blessing's pushed addition (Kept Lantern +1 s, `RunState.set_blessing_hit_immunity_add`, pushed by `OasisController._apply_blessing_modifiers`); rejected (immune) contacts never reach it.

**Oasis reward pool** (one claim, inside the paused OASIS choice): the model re-checks the token, the id and the card's live condition, runs at most ONE fallible world service first (`MutationShardController.deposit`, `CureController.place_oasis_cure` or `ResonanceGlandController.grant_reward_buff`), then the `RunState`/`BlessingState` effects that cannot fail, then clears the offer. Bonus levels (Fresh Insight, Offering) and a healed infection continue through the single resume policy (mutation, then queued level-ups).

**Mutation Shards and travel.** Shards belong to the area they fell in; other areas' shards stay in the model, hidden and uncollectable. `_apply_area_context` tells the controller the new area (an attraction interrupted by travel falls back to its ground point). After a genuine arrival, `_on_area_entered` first runs the encounters' `on_area_entered` (a cleared Cistern return retires the home portal there) and then `MutationShardController.on_area_entered`: if no portal of the new area leads back to the departed area (or its load failed for good), that area's shards are carried next to the arrival point during the black fade and swept into the player once play resumes. Nothing is paid during AREA_TRAVEL, so no modal can open behind the fade; rejected travel and failed loads never reach this. A result during the fade cancels the travel before any swap. Resonance Glands also belong to the area they fell in (`set_area_context` from `_apply_area_context`): other areas' glands keep ageing on PLAYING frames and count toward the cap of two, but are never drawn or collected and are never carried; the buff itself is run-wide and frozen during the travel and its fades. A completed area change lands every Resonance pull flight (glands and Cures) before the rescue Cure is carried: old-area items keep their current position and owner and may be pulled again only after a return while still resonant.

**Result:** only the first accepted `finish_run` enters RESULT. The RESULT entry then:
1. commits the frozen run facts to the run's `ProgressRun` (exactly once);
2. disarms the player;
3. cancels every modal and closes the Mutation Shard ledger (nothing is collected or paid after the outcome) and the Resonance Gland ledger (no drop, pickup or buff time; the tint is removed);
4. hides event widgets;
5. notifies the encounters;
6. shuts the boss director down;
7. cancels travel (kills the fade tween; no swap);
8. shows the result screen deferred, exactly once.

## 5. Initialization order and teardown

**`Arena._enter_tree()`** (before any child is ready): the meta-progression run-start gate replaces a locked character or starting world (an explicit debug fixture may keep it and is tainted).

**`Arena._ready()`:**

1. Debug hooks (only `debug_fixture` in a debug engine), `RunFlow`, `RunState`, the run's `ProgressRun` (`GameProgress.begin_run`), player upgrade bindings.
2. `_compose_controllers()` in this order: combat, ultimates (the frozen loadout was resolved just before), cures, shards, resonance (Resonance Gland), level-ups, mutation, optional boss, discovery, oasis, travel, (Timed Survival only: the timeline, moved before the chests), reward chests (last: it receives the Interact press first; the optional boss gets its reference right after).
   - Every signal is connected **once** here.
   - Menu creation order is preserved (MutationMenu before the discovery card).
3. Pause menu signals, contact protection, cursor, spawn markers.
4. `AreaController.configure` (the home area loads synchronously), `SpawnDirector`, `HazardField`, `BossDirector`.
5. Area context, then `_bind_encounters()`: one shared `EncounterContext`. The debug fixture may skip authored encounters and free them.
6. First HUD refresh, audio hand-over, `GameInput` subscriptions, held-input guard, cursor.

**Teardown:**
- Restart, Title and debug Reset replace the scene. Every controller, model, tween, menu and encounter is freed with it.
- `Arena._exit_tree()` restores the cursor, stops rumble, releases its own victory results music request (`GameAudio.stop_music_if_current` with the generation token taken at the request; a newer cue is never touched), abandons the run's `ProgressRun` (no run-end statistics), cancels the travel fade and disconnects the `GameInput` subscriptions.
- **Result audio** is decided once in `Arena._show_result` (the deferred RESULT presentation): a defeat keeps the `defeat` stinger + delayed `game_over` hand-over (`GameAudio.play_music_after`); a victory requests the `victory_results` cue once (`_start_victory_music`, guarded by `victory_music_requests`). That cue is one `AudioStreamWAV` with an intro and a `loop_begin`, so no timer or second player exists; SECURED, boss kills, chests and the 5:00 timer never touch it.
- Encounters free their own UI in `_exit_tree`.
- `RunFlow` and the models are RefCounted and are released with the scene (the `CharacterSkillAudio` router included: it holds no node, and its cues are gameplay SFX that `GameAudio.stop_gameplay_sfx` cuts on pause, Restart and Title).
- The SceneTree `paused` flag is cleared before every scene change (`leave_paused_run`).

## 6. Extension recipes

- **New arena or map**
  1. Make an inherited scene of `scenes/run/arena.tscn`, or a copy.
  2. Set the `map`, rules and seed exports.
  3. Put its own `RunEncounter` nodes under `Encounters`.

  The base Arena works with no encounters, as the composition test shows with an alternative configuration.
- **New area**
  1. Add an `AreaDefinition` in `data/areas/` and its visual scene in `scenes/areas/`.
  2. Register it with the `AreaController`.
  3. Bind area-specific rules as an encounter with `area_id = &"<id>"`, never as Arena code.
- **New encounter**
  1. Write a script that `extends RunEncounter` (see `scripts/challenges/cistern_challenge.gd`).
  2. Set `area_id`.
  3. Override only the hooks it needs.
  4. Add the node under `Encounters` in the arena scene.

  Use `context` for every service. Never reach into the Arena. Rewards go through `context.request_level_up` and the cure controller. Keep per-run state on the node.
- **New paused choice (modal)**
  1. Append a `RunFlow.State` and its transitions.
  2. Write a `RunModal` subclass that owns its menu and offer and emits `resolved`.
  3. Compose it in `_compose_controllers()` and add it to `_modals`.

  The Arena's generic modal branch handles the entry effects. **A choice that belongs to authored content** does not need steps 1 and 3: subclass `EncounterModal`, return it from `RunEncounter.get_modal()` and open it with `context.request_modal` (see `scripts/challenges/identity_encounter.gd`).
- **New character, weapon, upgrade or enemy:** these are data-first; see the README sections. Resource classes are in `scripts/definitions/`.
- **New specialist enemy** (telegraphed attack, untargetable phases): extend `scripts/enemies/specialist_enemy.gd`. It derives `can_take_damage()` / `can_infect()` / `is_touching_player()` from three policy answers, draws the fixed strike marker and uses the run-owned `SpecialistAttackBudget` that the `SpawnDirector` binds before the enemy enters the tree. Tunables go into a `SpecialistAttack` subclass referenced by `EnemyDefinition.special_attack`. No Arena change, no new autoload. Recipe: README *Combat and Identity*.
- **New enemy phase and terrain steering:** the common physics step (`enemy.gd`) asks `_terrain_steering_kind()` whether THIS step's locomotion may be led around static scenery. Ground pursuit answers `KIND_PURSUIT` (the base default), authored non-pursuit locomotion such as circling answers `KIND_AUTHORED`, and every telegraph, committed charge/dash, flight, burrow, recovery and boss attack/relocation answers `KIND_NONE`. Bodies that are not present or pass enemy bodies never steer. Never override `_physics_process` or touch collision bits for this; obstacles only need to be `StaticBody3D` on world layer 1. Shipped answers: Walker, Runner, Tank, Bloated and Scarab `KIND_PURSUIT`; Jackal APPROACH `KIND_PURSUIT`, CIRCLE `KIND_AUTHORED`, TELEGRAPH/CHARGE/RECOVER `KIND_NONE`; Burrowing Scorpion SURFACE `KIND_PURSUIT`, every other phase `KIND_NONE`; Carrion Vulture always `KIND_NONE`; Dune Abomination and Thirsting Saint APPROACH `KIND_PURSUIT`, every other phase `KIND_NONE`. Steering reads only physics bodies (capsule radius, slide contacts), never meshes or sprites, so future 2D sprite art changes nothing.
- **New identity encounter:** an `IdentityEncounterDefinition` resource plus an `identity_encounter.gd` node under `Encounters`. The milestone mapping lives in `ProgressMetrics`.
- **Achievements and unlock rules:** data-first; see the README section *Meta progression* (recipes) and [`META_PROGRESSION.md`](META_PROGRESSION.md). A new verified milestone is committed by its owning encounter or controller at its reward boundary and forwarded by the Arena, never from a debug command or status change.
- **Steam (future):** implement a `PlatformProvider` in `scripts/platform/steam/`, loaded by path, and hand it to `GameProgress`. It mirrors local grants only. See [`STEAM_INTEGRATION_PLAN.md`](STEAM_INTEGRATION_PLAN.md).

## 7. Debug and tests

- **Debug fixture:** `scenes/debug/debug_arena.tscn` builds a real arena with `debug_fixture = true`. In a debug engine the Arena allocates `DebugHooks`, which drive the game only through public controller APIs. `debug_skip_encounters` leaves authored encounters out. Release builds never construct hooks, and the export preset excludes `scenes/debug/*` and `scripts/debug/*`.
- **Tests:** `tests/` (regression, validation, audio, visual, tools, fixtures, support). Fake providers, failure-injecting profile stores and probe encounters live only in `tests/fixtures/`. Every harness that creates gameplay scenes holds a `GameProgress` debug lease first, so no test writes a real profile. Entry points and expected output are in [`tests/README.md`](../tests/README.md).
- **Debug fixture and progression:** fixture runs are tainted and the fixture also holds a `GameProgress` lease for its lifetime.

## 8. Deviations from a strict per-feature grouping

| Choice | Reason |
|---|---|
| All menu scripts in `scripts/ui/menus/`, including Controls, mutation, oasis gift and Insight discovery | One home for menus, so focus, prompt and localization rules are applied consistently |
| `scripts/data/` renamed to `scripts/definitions/` | Avoids confusion with the root `data/` resources. Class names and UIDs are unchanged |
| `mutation_controller.gd` in `scripts/run/` | Kept next to `mutation_state.gd`, which owns the identity |
| `melee_arc.gd` stays in `scripts/upgrades/` | Belongs with the weapon stats that it visualizes |
| `cure_economy_model.gd` stays in `scripts/economy/` | Pure balancing model with no node dependencies |
| `scripts/challenges/` kept | Home for authored encounters; more trials go here |

## 9. Maintaining resource paths

Move a script together with its `.gd.uid` file and update every scene, resource,
preload, autoload and debug entrypoint that refers to it. Keep stable gameplay
IDs and existing UIDs unchanged. Reimport after a path change, then run
`tests/regression/resource_paths.gd` and the relevant gameplay suites.

The resource-path regression scans the current `data/`, `scenes/`, `scripts/`
and `tests/` trees. It checks resource loading, script compilation, unique UID
sidecars and current UID resolution without requiring a historical file list.
Completed folder transitions remain available in Git history.

## Run entry and render preparation

Character Select Play opens `scenes/ui/menus/run_loading.tscn` (`RunLoading`), which runs the bounded, presentation-only `RenderWarmup` (`scripts/presentation/render_warmup.gd`) once per process and renderer configuration, then opens the arena. It stages the first Dune Abomination's shipped visuals (arrival marker, body and glow layers, pixel lane and atlas, slam / pulse hazard views) in its own SubViewport/World3D; the boss scene never enters a tree. Restart reloads the arena directly and reuses the process cache. It owns no run state. Details: [`PERFORMANCE_WARMUP.md`](PERFORMANCE_WARMUP.md).

## Versioned documents

`.gitignore` ignores `docs/*` except `docs/ARCHITECTURE.md`: this file is the ONLY tracked document under `docs/`. Every other document linked from here (for example `META_PROGRESSION.md`, `ULTIMATES.md`, `PASSIVES.md`, `COMBAT_FOUNDATIONS.md`, `ENEMY_AI_CORE.md`, `ENEMY_MELEE.md`, `ZOMBIE_FLESH_THROW.md`) is a local working document kept beside the checkout; the ignore policy is the user's and stays unchanged.

Historical package and handoff reports stay local evidence.


### Ultimate eligibility and cancellation boundaries

See [ULTIMATES.md](ULTIMATES.md) for the complete prototype contract. `CombatController.qualifying_direct_hits` counts hits on targets that are not explicitly excluded, separately from all direct-hit diagnostics. Reward provenance is stamped at spawn (`SpawnDirector.spawn_definition`, the owner's `provenance` modifier: regular by default, `optional_boss`, `debug`, `summoned`); `DamageSource.is_excluded_target` governs the hit count and the Ultimate kill charge, `DamageSource.is_reward_target` (positive regular stamp) the kill currency. `UltimateCombatActivity` credits only the overlap with both of its ten-second windows (direct hit and real input). Gravity Core tracks both selected targets and this step's pending offers, so changing target sets cannot leave a pull after cancellation. Immune Dragon Breath targets still age their burns; skipped ticks never replay. Last Harvest natural completion releases its owned trails as well as the dash mutex.


## Gravebound Pursuer (guaranteed Endless hunter) and future worlds

- **One owner.** The `BossDirector` keeps ONE phase machine with a third event kind `HUNTER` (after `REGULAR` and `OPTIONAL`); warning, HUD state, music, crowd pressure, travel block and relocation are shared. `BossSchedule` holds the pure contract: `enable_hunter()` reserves the nominal 900 s slot for the whole run (`slot_at_or_after` never returns it), `due_kind()` gives the hunter strict priority by ACTIVE time, a pending hunter makes the regular schedule wait, and after it ends the next regular slot is `max(next, slot_at_or_after(t + min_gap))` (no burst). Lost/unspawnable attempts re-arm after `hunter_retry_seconds`, at most `hunter_max_attempts`, then FAILED (never a victory). Numbers: `data/run/standard_boss_rules.tres` (hunter group).
- **Area gate.** `set_area_context(cue, bounds, area_id)`: the hunter starts only in `hunter_area_id` (the surface); the Cistern keeps it pending. Pause, choices and travel never call `advance`.
- **Boss.** `scripts/enemies/gravebound_pursuer.gd` extends the Dune Abomination lifecycle (no copied loop) with three pattern kinds (`CLEAVE`, `FURROW`, `RING`, appended to `BossAttackPattern.Kind`), phase 2 and a bounded combo. Its pieces are `HazardShape` objects (`scripts/hazards/hazard_shape.gd`: sector / lane / arc, wall clip) sent through `Enemy.shaped_hazard_requested` → `CombatController` → `HazardField`; the hazard node answers `contains_point()` with the same shape it draws, and the Arena's ONE contact poll judges it. Tuning: `data/bosses/gravebound_pursuer_tuning.tres` (`PursuerTuning`). `owned_hazard_ids()` lets the director evict exactly its own pieces.
- **Run level.** `HunterBossController` (composed after the optional boss) recognises only the node the director spawned for the hunter event, reserves ONE special chest (`hunter:<id>`, one bonus level + the boss's own Cure; the generic boss chest is not requested) and emits the verified fact; `ProgressRun.record_hunter_victory(token, id)` is the only path to the `hunter_boss_defeated` milestone (it needs the same accepted scheduled-boss kill token), committed immediately.
- **Future worlds.** `MapDefinition.content_ready` separates earning a world (`UnlockDefinition`) from being able to play it. `RunEntryPolicy` (`scripts/progression/unlocks/run_entry_policy.gd`, via `GameProgress.check_run_entry`) is the central run-entry check asked by CharacterSelect Play and by `Arena._enter_tree`: unknown, unready, locked (bypass only for a debug fixture's lock) or not-served selections are REFUSED — the Arena composes nothing and returns to the title; it never substitutes another world. The Necropolis (`data/maps/necropolis.tres`) is registered, locked by `hunter_becomes_hunted`, and not content-ready.

## Late Endless XP saturation


Ordinary drops cap each area at 160 shard records (travel can temporarily
carry additional in-flight records into an area). Close drops still merge using the
existing spatial buckets. When the pool is full and no nearby ground record
exists, the oldest ground shard is reused at the new death position, carrying
its old XP plus the new reward. This makes later kills visibly collectible
where combat continues instead of depositing their XP into a distant old pile.

After relocation, the record moves to the back of the area's reuse order:
repeated distant kills distribute overflow among ground shards instead of
moving the same crystal repeatedly. Nearby merges do not change this order.

The fallback examines the bounded area's records. It changes no spawn/population cap,
reward amount, pickup radius, bonus calculation or progression rule. In-flight
ATTRACT/SWEEP records are never relocated or restarted: if every record is in
flight, the new XP joins the oldest existing flight and arrives with it.

Regression coverage: `tests/regression/endless_xp_saturation.gd` reproduces the
remote saturated pool and verifies local pickup, exact XP and unchanged flight
ownership. `mutation_shards.gd` also checks the real Scattergunner arena after
minute 10, Insight 2, five skills including Shrapnel Charge, and active Crossfire.
`insight_rework.gd` checks that choosing Insight from the second genuine boss
chest still permits subsequent kill XP. The isolated pool failure is not proof
of the live run's exact state; the live run is not inspected or modified.

## Projectile foundation (package 3c)

Status: implemented and independently verified by the coordinator ([`PACKAGE_3C_STATUS.md`](PACKAGE_3C_STATUS.md)).

- **`AttackContext`** ([`attack_context.gd`](../scripts/combat/attack_context.gd), preloaded, RefCounted): the FROZEN metadata of one flight: team (PLAYER / ENEMY), source instance id (never a node reference), attack id, unique flight id, the existing `DamageSource` kind, `infects` (a player contact goes to the existing infection judge) and `interceptable` (Scrap Guardian shields may block it; only ENEMY flights). Every write after creation is refused. It holds no damage formula: player damage stays `AttackPayload.hit_damage` with its crit / execute / falloff and the shared per-trigger budgets. Producers: every bullet / pellet (`bullet.gd`), every Bloated ball (`hostile_projectiles.gd`), and every pooled Sentinel Revolvers shot (fix pass): `_fire` freezes ONE context per shot into the shot's fixed pool slot (team PLAYER, source = the owner actor's instance id, attack id = the firing cadence tick, so the two shots of a rank III tick share it, a fresh global flight id, also for a reused slot, kind PASSIVE, both flags false); the hit passes the context's kind to `take_attributed_hit` (still PASSIVE: credit, procs and damage unchanged), and expiry / wall / hit / travel / close release it. `projectile_records()` exposes the plain context fields. No node, nothing per step; a later rank / build change never touches a context in flight.
- **`ProjectileKernel`** ([`projectile_kernel.gd`](../scripts/combat/projectile_kernel.gd), static, pure): segment length / capping, the bounded ray `sweep()` with a visitor (SKIP / CONTINUE / STOP), the WORLD sphere sweep (`sweep_sphere_world`, `cast_motion` with the real projectile radius; `sphere_overlaps` for a start overlap), the relative sphere TOI (shields), the relative upright-CAPSULE TOI (the player's real capsule with rounded caps), and the ballistic lob (`solve_lob`, `lob_point`, `lob_velocity`). Users: `bullet.gd` (player bullets / pellets, Double Blast follow-ups, Dragon Breath shells, Crossfire's instant resolution), the pooled Sentinel shots by composition (no node or material per shot), the Bloated spit pool and the Scrap Guardians shields. Sun Lance, Gravity Core, melee and hazards are no projectiles and do not use it.
- **`ProjectileAttack3D`** ([`projectile_attack_3d.gd`](../scripts/combat/projectile_attack_3d.gd)): the thin node parent of `bullet.gd` and `spit_projectile.gd`. It owns speed / lifetime / direction (same exports and names as before), the distance cap, the flight clock `age`, the frozen context and THE one `step_flight()`. Motion and reaction are separate hooks: `_motion_pieces` / `_motion_end` / `_motion_complete` (straight by default: one piece, bit-exact with the historical bullet segment; the spit's lob uses 4 pieces per step, `MAX_MOTION_PIECES`) and `_resolve_piece` / `_resolve_segment` / `_on_range_end`. A pool-driven projectile disables its own physics processing, so there is exactly one advance path. No homing / reflect / bounce system exists; they would be another motion or reaction hook.
- **Melee** (follow-up package): `CombatController.perform_melee` + `MeleeArc` stay the PLAYER swing resolver and `melee_slash.gd` stays presentation only. A later `MeleeAttack3D` / `MeleeResolver` base will describe a player swing with the same `AttackContext` (team PLAYER, kind MELEE, attack id = the swing id). 3c changes no melee, contact or ground rule. ENEMY melee strikes (package 4c, "Enemy melee" below) already freeze an `AttackContext` (team ENEMY) per combo and reuse `MeleeArc` for their geometry.

## Combat lifecycle and effect primitives (package 4a)

Status: implemented and independently validated in package 4a (integrated before 4b). No gameplay, balance, timing, cap, art or audio change: the existing death path, the Bloated death puddle and the Powder Mark explosion were moved onto three small shared primitives. Trigger, target selection, gameplay effect and presentation stay separate steps.

The permanent combat decisions (what 4a ships, and the clearly separated NOT-YET-IMPLEMENTED future requirements: status effects, lifecycle vs behaviour phases, weapon-dependent death presentation, shared AI, crowd-blocked zombie attacks, enemy-to-enemy effects, charges, melee / contact) live in [`COMBAT_FOUNDATIONS.md`](COMBAT_FOUNDATIONS.md).

- **`DeathContext`** ([`death_context.gd`](../scripts/combat/death_context.gd), preloaded, RefCounted): the FROZEN facts of one genuine death: victim instance id (never a node), the world position at the lethal hit, the killing `DamageSource` kind and the definition id. `Enemy.take_hit` creates exactly one on the lethal hit, right after `death_cause` and BEFORE `_on_death`, `defeated` and `hazard_requested`; `Enemy.get_death_context()` returns it (null while alive or after a removal). Same freeze pattern as `AttackContext` (writes refused and counted, value-only fields, `describe()` returns a new dictionary). Its proc predicates delegate to `DamageSource`; it adds no rule and no damage formula. The `is_dead` guard keeps it single: several hits in one step, a listener re-hitting the corpse or any callback order produce one context, one `defeated`, one hazard request. `death_cause`, `death_bleed_residue`, `death_procs_claimed`, `defeated(enemy)` and `hazard_requested(definition, position)` are unchanged for existing users.
- **Real death vs removal.** Only the lethal hit creates a context and emits `defeated` / the death hazard request. Distance cleanup, cap replacement (`SpawnDirector._make_room`), crowd thinning, travel clean-up (`CombatController.clear_transient_actors`) and the secured retirement stay silent removals: no context, no kill, no proc, no puddle, no explosion. The Arena keeps its own dedupe (`ProgressRun.record_kill` by instance id) for XP shards, drops, Coins, mastery, achievements and Ultimate charge; none of it moved into a queue. **The frozen facts are authoritative**: `CombatController.death_context_of(enemy, fallback_cause)` returns the enemy's own frozen context whenever it exists, so a `defeated` listener that runs before the Arena and moves the corpse or rewrites the legacy `death_cause` changes nothing for any genuine consumer. The Arena resolves it ONCE at the top of `on_enemy_defeated` and reads its kind for the kill classification (direct weapon kill → Ultimate charge; player attribution → Coins) and its position for shards / Cures (the same value as before in production because the pipeline is synchronous). Only a hand-emitted `defeated` WITHOUT a lethal hit falls back to a snapshot taken now with the legacy `death_cause` (compatibility adapter; it can never override a real context). `PowderMarks.on_kill_accepted(enemy, cause)` follows the same rule.
- **Consumers of the frozen point.** `CombatController.on_kill_accepted` resolves the context once and passes its id / position to the Bleeding Edge spread (`BleedSpread.enqueue`) and to `PowderMarks.on_death(context)` (`on_kill_accepted(enemy, cause)` stays as an adapter). The enemy emits the death hazard request at the context's position. A corpse moved or freed afterwards can never move a spread, an explosion, a puddle or a shard. Dragon Breath's death burst keeps its own snapshot (`UltimateController.on_kill_accepted`; same synchronous point) and was deliberately not migrated.
- **`DeferredEffectQueue`** ([`deferred_effect_queue.gd`](../scripts/combat/deferred_effect_queue.gd), preloaded, RefCounted): the bounded FIFO kernel. `push` (refused at capacity → `PUSH_FULL`, counted in `overflowed`; refused while closed → `PUSH_CLOSED`), entries copied and made read-only, `drain(budget, handler, gate)` (the gate is asked before EVERY entry: pause / modal / result stop at once, no catch-up; the gate is a callback boundary like the handler: a `clear()` / `close()` inside it stops the drain before any pop even when the gate returns true, and work pushed under the new epoch waits for the next drain), `take_all()` for a batch flush (the caller re-checks `epoch()` / closed state between the entries of its detached batch), `any_where` / `remove_where` for owner dedupe and eviction, idempotent `clear()` / `close()` / `reopen()`, copied `snapshot()` and `diagnostics()`. Reentry: a nested `drain` is refused (counted); `clear()` / `close()` from a handler stop the running drain before the next entry while the current entry finishes (a resolved effect is atomic, like one weapon hit); a `push` from a handler joins the tail under the same cap. There is NO central queue; each owner keeps its own instance, caps, budget, order and dedupe:

  | Owner | Instance | Cap | Budget / timing | Dedupe (owner lifecycle) | Close |
  |---|---|---|---|---|---|
  | `PowderMarks` (explosions) | `_queue` | 32 (`MAX_QUEUE`) | at most 4 per PLAYING physics step (`MAX_EXPLOSIONS_PER_STEP`), flow gate per explosion | the mark is consumed by the first death notice | `clear()` on travel and the secured finale; the result simply never advances it |
  | `HazardField` (requests, incl. the Bloated death puddle) | `_requests` | 16 per frame (`MAX_PENDING_REQUESTS`) | ONE deferred end-of-frame batch (`take_all`) | same source + id + position (+ shape) in one frame | `accepting = false` (secured finale, result) closes it and drops same-frame pending requests; `accepting = true` reopens; `clear_all()` on travel. A clear / close (or `evict_kind`) caused by a creation callback DURING the flush invalidates the rest of the detached batch (`requests_invalidated`; queue epoch, `accepting` and tree re-checked before each creation); a reopen or a later deferred flush never revives it |

  A flood of puddle requests therefore never takes a blast slot and vice versa (`tests/regression/death_effects_gameplay.gd`, budgets). No ever-growing id set exists anywhere.
- **Area target selection** (`EffectQueries.area_targets` + `within_flat_reach`, [`effect_queries.gd`](../scripts/combat/effect_queries.gd)): ONE bounded cylinder query on the enemy hit layer (explicit `max_candidates`; a body seen through several colliders/shapes counts once), exclusion of the effect's source id, `usable_target` (alive, damageable, same level within `max_vertical_gap`), planar reach = radius + the target's body radius (inclusive), and ONE world ray per remaining candidate at 0.9 m (scenery blocks, enemies do not). It selects only; the caller deals damage. Users: `PowderMarks._explode` (selection → flat `POWDER_BLAST` damage with a no-query re-check → presentation via its existing rim and `blast_shown` flipbook). The circular `InfectiousPuddle.contains_point` delegates its planar distance test to `within_flat_reach` (bit-identical maths); it stays a player-contact rule with its warning / active / fade semantics and is NOT an enemy explosion. Not migrated on purpose: `HazardShape` sectors / lanes / arcs, Ultimate shapes, Dragon Breath spreads, Bleeding Edge recipient choice, Shrapnel, Blood Path.
- **Extending death effects later (data-driven, no framework shipped).** A new death effect is (1) data on `EnemyDefinition` (as `death_hazard` already is), (2) one consumer of the frozen `DeathContext` in `CombatController.on_kill_accepted` (proc effects) or in `Enemy.take_hit` after `defeated` (enemy-owned requests such as `death_hazard`), (3) its OWN `DeferredEffectQueue` instance with its own cap / budget / gate inside the owner that resolves it, and (4) target selection through `EffectQueries.area_targets` when it hurts enemies in a circle. Presentation stays a separate node / renderer composed by the owner (no forced inheritance). Revival, loot or arbitrary scripted death effects are intentionally not built.
- **Tests**: `tests/regression/combat_lifecycle.gd` (context, queue incl. clear / close inside the gate, HazardField detached batch via the runtime-loaded `tests/fixtures/hazard_field_batch_probe.gd`, death incl. a listener rewriting `death_cause` before the Arena, removal, every DamageSource kind, geometry; Node-derived production scripts are loaded at runtime, never preloaded by the SceneTree main script), `tests/regression/death_effects_gameplay.gd` (real puddle, gates, real explosion, queue freeze / clear / travel / result, separate budgets, 60-death density, Reaper spread point), `tests/visual/death_effects_visual.gd` (puddle WARNING / ACTIVE, blast, combined; 1280x720 and 640x480; Forward+ and Compatibility via `--rendering-method`).

## Enemy AI core (package 4b)

Status: implemented and independently validated in package 4b; the delivery contains the source-bound regression, renderer and installer evidence. Full contract: [`ENEMY_AI_CORE.md`](ENEMY_AI_CORE.md).

- **Three pure, actor-owned models** in `scripts/enemies/ai/` (preloaded `RefCounted`, no global class, no autoload, no node reference, nothing allocated per physics step): `EnemyAIContext` (target id / flat offset / change flag, active age and continuous on-screen time, the recycled blocked-line memory, the service state), `RangeIntent` (APPROACH / HOLD / RETREAT with hysteresis, CHASE / CLOSE_IN pressures, the bounded cornered fallback) and `AttackPhase` (READY / WINDUP / COOLDOWN with one `advance` per active step, the fire EVENT claimed exactly once per windup (zero, repeated or reentrant steps never republish it; only a new windup re-arms it), idempotent `finish` / `abort`, retry, fixture priming). No universal FSM, no behaviour-tree interpreter, no rewrite of other enemies or bosses.
- **Data**: `RangeBand` ([`range_band.gd`](../scripts/definitions/range_band.gd)) on `EnemyDefinition.range_band`, sanitized and copied per actor, fitted inside the attack's own range; shipped Bloated band 4.2..5.8 m, hysteresis 0.3 m.
- **Generic hooks (minimal)**: `Enemy.notify_locomotion_intent_changed()` (wakes a crowd rest, cancels a terrain detour made for the old goal), `TerrainSteering.cancel_detour()` (keeps seal / failure / episode bounds) and `Enemy._terrain_observes_near_player(kind)` (default false; may relax ONLY the near-player distance exclusion of the scenery-contact judge, so the Bloated's retreat can navigate a wall even next to the player; `to_player`, the shared algorithm, budget, bounds, layers and speed are unchanged). A retreat answers `KIND_AUTHORED` from the existing `_terrain_steering_kind()` hook. Nobody else calls or overrides the new hooks, so every other enemy moves exactly as before; the one `Enemy._physics_process` / `move_and_slide` stays the only motion.
- **First user**: the Bloated (below). Extension points for further enemies / bosses are documented in [`ENEMY_AI_CORE.md`](ENEMY_AI_CORE.md); enemy-to-enemy effects remain planned in [`COMBAT_FOUNDATIONS.md`](COMBAT_FOUNDATIONS.md). Enemy melee followed in package 4c and the Walker's crowd-blocked flesh throw in package 4d (both below).

## Enemy melee (package 4c)

Status: released. The coordinator verified 4c independently (73 reports, 8 installer cases), and it has been integrated and pushed; the earlier worker-only NOT RUN note described the implementation stage. Local contract: `docs/ENEMY_MELEE.md` (not versioned).

- **One shared melee core, four data profiles.** `MeleeAttack` data ([`melee_attack.gd`](../scripts/definitions/melee_attack.gd)) on `EnemyDefinition.melee_attack` for Walker (slow grab / bite), Runner (fast double claw), Tank (wide arm slam) and Scarab (pincer bite), copied and sanitized per actor. Each actor owns an `AttackPhase` (4b clock with a STRIKE EXTENSION: `begin_active` on the claimed fire event, ACTIVE spans, RECOVERY, idempotent `interrupt`; the spit's READY / WINDUP / COOLDOWN contract is unchanged) and a pure `MeleeCombo` ([`melee_combo.gd`](../scripts/enemies/ai/melee_combo.gd): fixed aim and target id from the windup start, hit windows, span ledger, ONE accepted hit per combo, `MeleeArc` geometry with the player's real capsule radius as radius bonus). The glue is the ENEMY MELEE section of `enemy.gd`: the clock advances once per physics frame in the ONE `_physics_process` (LIVE service only), committed attacks have zero voluntary velocity and `KIND_NONE` steering while knockback / shove / pull still apply; after `move_and_slide` the warning is re-placed at the real post-move body (placement only: no clock, cue or slot). A bound actor whose service is not LIVE (FROZEN: pause, modal, travel, secured; CLOSED / FREED) takes no voluntary action in any phase (far READY, COOLDOWN, committed): its behaviour hook and every melee clock stand still, FROZEN holds a committed attack, CLOSED / FREED cancels it, impulses still move the body.
- **Run service.** `EnemyMeleeService` ([`enemy_melee_service.gd`](../scripts/combat/enemy_melee_service.gd)) is a child of the `CombatController`, bound to every tracked enemy before it enters the tree: at most 6 bound attacks (released at the end of the strike), 12 pooled warning sprites, at most 4 start rays per step and one ray per real candidate. Travel clears it with the hostile projectiles; the secured finale / RESULT close it. A resolution pass judges only the slots held when it began and stops when a callback's clear / close changed the lifecycle epoch. Bodies queued for deletion are refused at admission, pruning, resolution and the live gate. Travel clear / close is a bounded CANCELLATION TRANSACTION owned by the service: it advances the epoch, closes admission, warning shows and resolution (a depth counter, so a nested clear / close never reopens it), snapshots every holder before releasing anything, frees every slot and hides every part, then cancels the snapshotted holders through weak refs (freed holders skipped, a holder already on a newer combo left alone). Hiding a slot's parts also closes admission, so a `visibility_changed` listener can never re-occupy a slot mid-release; a failed show / follow only hides a slot still free or bound to the same holder and flight. The ground sector skips the depth test (high transparent priority) so a held warning stays readable under a dense crowd; the accent keeps it.
- **One judge, cures first.** Strikes are resolved at the start of `CombatController.poll_contact_hits()`, i.e. in the Arena step after `cures.collect_touching()`; each candidate reaches `_try_contact_hit(source, attack)` with its frozen `AttackContext` (TEAM_ENEMY, `DamageSource.NONE`, explicit `infects`, `interceptable = false`). The judge opens the offer through the strike's live gate (context, hit window, held slot, no accepted hit, live service; the offer is then in flight and reentrant offers are refused) and marks the combo's accepted-hit ledger right after `register_hit` accepted, BEFORE the feedback and `hit_accepted`, so a listener calling the judge again gets no second hit; `infects = false` is refused before any side effect.
- **Migration boundary.** A BOUND melee actor's plain contact never infects (`Enemy.infects_on_contact()`, refused after the protections and before the debug guard / `register_hit`); `can_infect()` is unchanged. A never-bound actor keeps the old chase and contact rule; a closed / freed service is no fallback (no attack, no contact infection, no voluntary motion). The Bloated, specialists, bosses and hazards keep their legacy contact / strike rules; migrating them is an open follow-up.

## Walker flesh throw (package 4d)

Status: independently engine/renderer verified by the coordinator. Source-bound regression and real-renderer evidence is in the 4d delivery; installer transactions and fresh-install runtime are separate final release gates. Local contract and tuning: `docs/ZOMBIE_FLESH_THROW.md` (not versioned).

- **Scope.** ONLY the Walker gains, in addition to its 4c melee, a telegraphed meat-chunk lob when OTHER UNITS keep it from advancing for a sustained time. It is not a ranged enemy and adds no distance AI. The chase, melee, crowd rest and terrain steering are unchanged. Every other enemy and boss has `EnemyDefinition.flesh_throw = null` and never enters the path. Data: [`flesh_throw_attack.gd`](../scripts/definitions/flesh_throw_attack.gd) (sanitized PRIVATE copy per actor; explicit `infects = true`, `interceptable = true` in `walker.tres`, script default `infects = false`).
- **Unit blockade (pure model).** [`unit_blockade.gd`](../scripts/enemies/ai/unit_blockade.gd) holds the evidence as values and ids: blocked active seconds, at most 2 blocker ids and positions, the anchored target and heading, and reason counters. The ACTOR ADAPTER (the WALKER FLESH THROW section of `enemy.gd`) samples ONCE per LIVE step after the body's one `move_and_slide`. It compares the voluntary pursuit intent with the real post-move progress, and only for a stalled body it reads at most `BODY.MAX_SLIDE_SCAN` existing slide contacts: no new cast, no group scan, no node or dictionary per step. Only living, crowd-solid enemy units pressing against the intent qualify. The player, scenery and terrain-owned stalls reset the evidence, and so do impulses, committed attack phases, non-LIVE steps, a free path, a moved or dead blocker, a target change and a teleport. A crowd-rested step reads no (stale) contact. It may only BRIDGE fresh evidence with cheaply revalidated blocker ids and positions for gaps up to 0.12 s, so rest alone never counts but a resting real jam still reaches 1.5 s of active evidence. The crowd rest stays enabled.
- **Clock and arbitration.** The unchanged `AttackPhase` (READY / WINDUP / COOLDOWN) is the ONE local throw clock (`flesh_phase`). It advances at most once per physics frame while the flesh pool is LIVE, and its fire event is claimed once. A committed melee attack blocks every flesh start, and a flesh WINDUP blocks every new melee start. The windup has zero voluntary velocity and `KIND_NONE` steering, while impulses still move the body. The start needs age >= 2 s, continuous on-screen time >= 0.75 s, the player 2.2..6.5 m flat and <= 1 m vertical, and one world ray (max 4 per step run-wide). The player's GROUND point is captured as the FIXED target. The fire event finishes the phase (8 s cooldown) BEFORE the pool launches from the REAL post-knockback body. A flying ball outlives its Walker (frozen source id); an unfired warning never throws. FROZEN holds a windup and stops every clock; CLOSED / FREED cancels it; a never-bound actor keeps the exact old chase and contact fallback. Death, exit, travel, close, a queued body and a failed show are synchronous, idempotent end paths, and a stale caller never cancels a newer flight.
- **Pool.** The `CombatController` owns a SECOND, configured `HostileProjectiles` instance "FleshProjectiles" (`flesh_hostile`: 2 warnings, 6 flights, 4 puffs, 4 start rays per step, pooled warning art). The default "HostileProjectiles" Bloated pool keeps exactly 2 / 12 / 6 and its art. Open run totals: 12 poison + 6 flesh flights. Both pools are stepped by `advance_hostile` after the same passive shield step, share the interceptor, and are cleared / closed together. They share the SAME resolve loop, lob solver, sweeps, tie order and consume-once contract; nothing is copied. A warning reserves its flight. The pooled warning parts follow the 4c CANCELLATION TRANSACTION rules (depth guards, epoch, per-part revalidation, stale-caller and queued-holder rules). Configured pools only (the default poison path is unchanged): a travel clear / close moves the epoch first and closes admission and launches while balls and puffs are dropped; a launch is ONE transaction bound to holder, flight and epoch, revalidated after `end_warning` (whose hide may run a clear) and after the ball's own reveal, so a launch of a dropped epoch creates nothing and leaves no visible part; the Walker's tail after the pool call never touches a newer warning; the pool's step is not reentrant.
- **Judge.** A player contact consumes the ball once (also when it is immune or protected) and then reaches the ONE judge through `judge_flesh_hit` -> `_try_contact_hit(ball)` with the BALL as the source, after the cures of the same step. Its `can_infect()` answers the frozen `infects` flag, so a false flag is refused before `register_hit`, cures and feedback. ONE judgement per flight: the pool opens one generation-bound offer per flight and the ball's `can_infect()` claims it on its first question, before `register_hit`, cures, feedback and `hit_accepted`; a listener that clears the immunity and judges the same ball again is refused, and the release after the judge only touches the same flight (a reused slot's newer flight survives). The Walker's body contact stays migrated, and there is no second `register_hit` path, proc or reward. A Scrap Guardian block spends exactly one charge and never reaches the judge; an earlier world contact spends none. There is no splash, puddle or enemy effect.
- **Art.** [`walker_flesh_art.gd`](../scripts/presentation/walker_flesh_art.gd) provides six cached procedural pixel textures (a red meat chunk, never the green poison glob) selected by the pool's art profile; the chunk is drawn at the ball's physical 0.18 m radius. Only the pooled warning CHARGE skips the depth test (transparent pass, render priority 10) so the held chunk stays readable behind the very units that jam the Walker; the flying ball, hint, marker and poison art keep normal depth (tradeoff documented locally). The windup leans the body back and glows. It reuses the existing SoundBank cues `walker_groan` and `bloated_spit`. Art and audio never decide simulation.
- **Tests (coordinator verified).** `tests/regression/zombie_flesh_throw_core.gd`, `tests/regression/zombie_flesh_throw_gameplay.gd`, `tests/visual/zombie_flesh_throw_visual.gd`; see `tests/README.md`.

## Combat targeting and provenance (package 4e)

Status: independently engine/renderer verified by the coordinator. Installer transactions and full fresh-install runtime are separate final release gates. Local contract: `docs/COMBAT_TARGETING.md` (not versioned). Foundation only: ordinary gameplay/rewards/procs/timing/physics/art are preserved. Queued removal offers are rejected to prevent a false death; no friendly fire, new charge or death chain.

- **Separate dimensions.** These are separate facts, never merged into one enum:
  - team / origin: [`combat_team.gd`](../scripts/combat/combat_team.gd) `UNKNOWN / PLAYER / ENEMY / ENVIRONMENT`, explicitly mapped from `AttackContext.TEAM_*`
  - effect kind: `PUSH / DAMAGE / STATUS`
  - target permission
  - the technical `DamageSource` kind: unchanged, with no kind added or renumbered
  - the reward instigator

  `DamageSource.is_player_attributed` (a numeric range) stays for the live pipeline only. New policies decide ownership from explicit team / instigator facts and the explicit `HitProvenance.LEGACY_PLAYER_KINDS` list.
- **`TargetPolicy`** ([`target_policy.gd`](../scripts/combat/target_policy.gd)): an immutable value with target-team mask, effects on other teams, OPT-IN same-team effects and EXPLICIT self effects (a team mask never enables self damage). `permits()` is pure and fails closed.
  - Compatibility defaults: PLAYER → enemies (push / damage / status); ENEMY → player (damage; infection stays `AttackContext.infects`); ENVIRONMENT → player.
  - Carried by `AttackContext` (optional trailing constructor argument, `get_target_policy()`).
  - Interception stays the Scrap Guardian rule.
- **`HitProvenance`** ([`hit_provenance.gd`](../scripts/combat/hit_provenance.gd)): frozen and value-only. It holds the source team / id, kind, stable `weapon_key` / `attack_key` (`UNKNOWN_KEY` when unknown, never a display name), attack / flight id, reward instigator, `chain_root_id` and `generation`. `derive()` creates new values and moves the instigator only by explicit carry. `legacy(kind)` is the compatibility bridge for unmigrated producers; it invents no team, id or weapon.
  - `AttackContext` freezes one provenance per flight (`get_hit_provenance()`). The Player stamps `AttackPayload.weapon_key` from the weapon resource at the trigger.
  - `describe()` key sets of `AttackContext` / `DeathContext` are unchanged; the new facts have separate accessors.
- **Real integration.** A player bullet hands its frozen provenance to `Enemy.take_provenanced_hit`, which runs the same accepted-hit transaction.
  - Refusals change nothing: null / legacy / unknown provenances, or policies without `DAMAGE` on enemies.
  - A body already queued for deletion refuses the offer: no damage, no last-hit change, no death, notice, proc or reward. Removal is not death. The old `take_hit` / `take_attributed_hit` keep their legacy behaviour.
  - Kind and provenance are staged per `take_hit` depth and restored, never reset. Only accepted damage replaces `get_last_accepted_hit()`; legacy / unattributed hits record the legacy bridge.
  - The lethal hit's provenance is frozen into the ONE `DeathContext` (`get_killing_hit()`) before `_on_death`, `defeated` and `hazard_requested`. It survives a freed shooter and a freed victim. Removal stays no death.
- **Reward eligibility** ([`reward_eligibility.gd`](../scripts/combat/reward_eligibility.gd)): the accepted future rules as a pure decision. Classes: player, legacy player, causal chain, explicit assist, none; spawn exclusions are kept. An unknown reward identity (the PLAYER team with id 0) fails closed to none; the legacy bridge and the explicit assist input keep their documented rules. **Not wired into the live pipeline in 4e**; switching live ownership / rewards over is a separate, deliberate package.
  - **Coin end design:** Coins only from occasional physical collectible Coin drops and Chest rewards. The current automatic kill / time / boss payouts are legacy and migrate in a separate follow-up. That follow-up must audit all old sources, including the Cistern rewards, and prevent duplicate payouts. Drop chance / amount / magnet / despawn / persistence are open. No class ever credits Coins.
- **Bounded chains** ([`chain_ledger.gd`](../scripts/combat/chain_ledger.gd)): per-owner admission with ids only and no queue. Start tuning 4 generations / 32 events per active step / 256 per root (coordinator prototype values for model tests). It validates configs, refuses duplicates, stale epochs and exhausted roots, and never banks paused time or resets on nested calls. Retired roots are kept in a bounded set and never evicted. When the set is full, the ledger saturates and refuses every untracked root until an explicit `clear()` or a new epoch, so a retired root never resurrects. No live chain uses it.
- **Tests (QA_PENDING):** `tests/regression/combat_targeting_core.gd` and `tests/regression/combat_targeting_gameplay.gd`; see `tests/README.md`.

## Bloated poison spit (package 3c, ballistic lob)

Data [`spit_attack.gd`](../scripts/definitions/spit_attack.gd) (`EnemyDefinition.spit_attack`, `data/enemies/bloated.tres`); producer [`bloated_enemy.gd`](../scripts/enemies/bloated_enemy.gd); pool and judge [`hostile_projectiles.gd`](../scripts/combat/hostile_projectiles.gd) (the run's DEFAULT-profile instance, child of the CombatController; package 4d adds a separately configured "FleshProjectiles" instance of the same script, see "Walker flesh throw", without changing this profile); ball [`spit_projectile.gd`](../scripts/combat/spit_projectile.gd); pixel art [`bloated_spit_art.gd`](../scripts/presentation/bloated_spit_art.gd). Values are coordinator prototype tuning.

- **Movement (package 4b)**: with a bound pool the Bloated keeps its distance instead of chasing: APPROACH beyond 6.1 m (the inherited chase), HOLD in 4.2..5.8 m (facing the player), RETREAT below 3.9 m (away at the same `pursuit_speed()`, steered as `KIND_AUTHORED`); a blocked spit line makes it reposition through the normal pursuit steering, off screen it closes in to 4.2 m (it still never spits off screen). A retreat next to the player may steer around a wall behind it. Without a bound pool (sandbox, editor) the old chase is unchanged. With a bound pool that is closed (RESULT, secured finale, teardown, or freed) or not PLAYING, every voluntary AI action stops: no motion, facing, decision, attack or AI clock; knockback, shoves and pulls still move the body. The spit clock is the actor's `AttackPhase`; `spit_state` / `spit_warning_left` / `spit_cooldown` / `spit_retry` / `spit_age` / `spit_visible_time` are delegating legacy properties. See [`ENEMY_AI_CORE.md`](ENEMY_AI_CORE.md).
- **Start gates**: alive and visible, >= 2 s active age, >= 0.75 s continuously on screen, the player on the same level 3..7 m away (flat), a clear WORLD line, cooldown / retry over, a run-wide warning slot (max 2) which also reserves a ball slot (max 12 live balls). A refused start retries after 0.5 s; the body keeps moving by its distance intent.
- **Warning 0.9 s**: the body stops (voluntary motion and steering only; knockback, shoves and pulls still move it); at its START the player's GROUND point is captured (`spit_target`) and never updated. A flat pixel landing marker lies on it, a chevron hint points to it, the belly charge swells. A knockback moves the body, never the target. One warning cue.
- **Real lob** (user extension: "like bombs, arriving from above at a slightly raised angle"): at the end of the warning the pool solves ONE arc from the body's REAL current spawn point (belly front, 0.9 m) to the fixed ground point lifted by the ball radius (0.22 m): flight time = flat distance / `speed` (6 m/s, the horizontal speed), start vy = speed x tan(`launch_angle_degrees`, 35 deg), gravity derived so the arc lands exactly on the target. Apex roughly 0.25..0.9 m above the launch for 3..7 m (a light arc). Bounded: flat distance <= 9 m, time <= 1.5 s, angle 5..60 deg, gravity <= 400 m/s2; an impossible start (e.g. knocked out of reach) is refused and counts as a cancelled attack (cooldown). Every value is frozen in the ball; data changes after the launch change nothing. No homing, no retargeting. One fire cue.
- **Flight and earliest contact**: each step is cut into 4 chords of the frozen arc; every chord is judged on its own time slice: the WORLD sphere sweep with the real ball radius (a grazing wall edge counts; the body -> spawn line is checked with the same sphere and a start overlap), the Scrap Guardian shields interpolated to that slice, and the player's real capsule (feet interpolated to that slice, rounded top). The smallest time wins (ties: world, shield, player). Glob, trail and ground shadow are drawn at the same positions the judge uses, and at the same SIZE: **shared sprite geometry** (`ProjectileKernel.physical_pixel_size`): a sprite that draws a physical body maps its texture's larger dimension (the whole silhouette incl. the one-pixel dark contour; no padding beyond it) onto the diameter 2 x radius. The glob uses the ball's FROZEN radius (0.22 m -> 0.044 m per pixel on the 10 px glob; a radius variant redraws the same pooled sprite at its own size), trail and shadow share the glob's pixel size; the Scrap Guardian shields use `ScrapGuardiansRules.SHIELD_RADIUS` the same way. Only node parameters change (shared textures, nearest filtering, no new node / material per shot or step). Non-physical spit art (charge, hint, marker, puff) keeps `BloatedSpitArt.PIXEL`.
- **Outcomes**: world contact = WALL, or GROUND when descending at the landing height (and the landing at the flight time itself); both end the ball with a short pixel puff (6 pooled puff sprites) and nothing else: no damage, splash, puddle, loot or Ultimate charge. A shield block spends exactly one charge (see [`PASSIVES.md`](PASSIVES.md)) and never reaches the judge. A player contact consumes the ball ONCE and only then goes to the existing judge (`CombatController._try_contact_hit`): Sand Step / Ultimate protection, immunity, cures first, infection / worsening / result exactly like a bite. Other enemies are not in the mask (no friendly fire).
- **Lifecycle**: everything moves in the Arena's PLAYING physics step after the passives (pause / choices freeze, 1/20 s clamp, no catch-up). Death, despawn and travel clean-up never fire later; travel (`clear_for_travel`) and RESULT / teardown (`close`) drop every ball and puff AND tell every warning holder at once (`cancel_spit_warning`: state, charge, marker and hint go immediately, cooldown starts). A ball already thrown keeps flying after its Bloated dies (it holds only the source id). 7 s cooldown after every finished or cancelled attack.
- **Budgets**: 2 warnings, 12 balls, 6 puffs, one shared sphere query / shape; per step at most 12 x 4 world casts (+3 for a launch) and one shield query per chord.
