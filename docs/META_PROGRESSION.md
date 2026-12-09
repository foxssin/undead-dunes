# Meta progression

Status: **implemented, local and offline.** One local profile per owner, declarative achievements, character and starting-world unlock rules, Ultimate unlocks (see [Unlockable Ultimates](#unlockable-ultimates)), the permanent economy of global Coins and per-character Skill Points ([Meta economy](META_ECONOMY.md); nothing can be bought yet), and a read-only Progress screen (Title and Pause). The former 15-level character mastery was removed and converted once (profile schema 2). There is no Steam integration, no Cloud sync, no shop, no permanent stat bonus and no run resume. Engine: Godot 4.7.2 standard (GDScript).

This document covers ownership, the profile format and recovery, the fact and commit rules, eligibility, the debug and test leases, the extension interfaces and the known limits. Step-by-step recipes for adding an achievement or an unlock rule are in the README section [Meta progression](../README.md#meta-progression). The future storefront adapter is described in [`STEAM_INTEGRATION_PLAN.md`](STEAM_INTEGRATION_PLAN.md).

## Ownership

| Owner | Responsibility | Never does |
|---|---|---|
| `GameProgress` autoload ([`progression_service.gd`](../scripts/progression/progression_service.gd)) | Loads and saves the profile, accepts run facts, evaluates achievements and unlocks, batches saves, notifies, holds leases, mirrors to an optional platform provider | Own run state, call gameplay code, trust a platform confirmation |
| `Arena` ([`arena.gd`](../scripts/run/arena.gd)) | Run-start gate, frozen run facts (`begin_run`), the single result commit, forwards milestones, abandons on teardown | Decide what a fact is worth, name any milestone content |
| `CisternChallenge` ([`cistern_challenge.gd`](../scripts/challenges/cistern_challenge.gd)) | Commits the `cistern_trial_cleared` milestone right after its own once-only reward reservation | Commit for an aborted, unfinished or replayed trial |
| `OptionalBossController` ([`optional_boss_controller.gd`](../scripts/boss/optional_boss_controller.gd)) | Emits `reward_committed(boss_id)` only after `commit_optional_reward()` succeeded | Emit for a lost, aborted or replayed optional boss |
| `IdentityEncounter` ([`identity_encounter.gd`](../scripts/challenges/identity_encounter.gd), the Forgotten Shelter) | Commits `forgotten_shelter_completed` with the rewarded identity (`human`/`mutated`) after its single reservation and a valid blessing grant | Commit on reveal, Leave, a refused or stale confirmation, a result, travel or a debug fixture |
| Arena kill pipeline | Tallies every accepted kill by stable `EnemyDefinition.id` (`ProgressRun.record_kill`) | Name an enemy id or decide which ids count |
| `CharacterSelect` | Disables locked cards, refuses locked selection and Play, falls back from a locked remembered choice | Unlock anything |
| Progress screen ([`progress_screen.gd`](../scripts/ui/progression/progress_screen.gd)) | Read-only view of plain data from `GameProgress` | Apply progression |
| `AchievementIconSlot` ([`achievement_icon_slot.gd`](../scripts/ui/progression/achievement_icon_slot.gd)) | The square, non-interactive artwork frame of one Achievements row; draws the definition's optional `icon` | Take focus or clicks, read rules, decide earned state |

Pure models (no autoload identifiers, safe for `SceneTree` test scripts):

| Model | File |
|---|---|
| `ProfileOwner` (owner identity, profile folder seam) | [`scripts/progression/profiles/profile_owner.gd`](../scripts/progression/profiles/profile_owner.gd) |
| `ProfileData` (aggregates and grants) | [`scripts/progression/profiles/profile_data.gd`](../scripts/progression/profiles/profile_data.gd) |
| `ProfileCodec` (versioned JSON, validation, migration chain) | [`scripts/progression/profiles/profile_codec.gd`](../scripts/progression/profiles/profile_codec.gd) |
| `ProfileStore`, `MemoryProfileStore` (crash-tolerant persistence) | [`scripts/progression/profiles/`](../scripts/progression/profiles/) |
| `ProgressMetrics` (supported metrics and milestones) | [`scripts/progression/achievements/progress_metrics.gd`](../scripts/progression/achievements/progress_metrics.gd) |
| `AchievementDefinition` (Resource) | [`scripts/progression/achievements/achievement_definition.gd`](../scripts/progression/achievements/achievement_definition.gd) |
| `UnlockDefinition` (Resource), `UnlockPolicy` | [`scripts/progression/unlocks/`](../scripts/progression/unlocks/) |
| `ProgressionCatalog` (Resource), `ProgressionRules`, `ProgressRun` | [`scripts/progression/`](../scripts/progression/) |

```mermaid
flowchart TD
	Arena["Arena: start gate, begin_run, result, abandon"] -->|frozen facts| Run["ProgressRun"]
	Trial["CisternChallenge: milestone after reward reservation"] -->|milestone_committed| Arena
	Optional["OptionalBossController: reward_committed"] -->|boss id| Arena
	Run -->|accepted facts| Service["GameProgress"]
	Service --> Rules["ProgressMetrics and ProgressionRules"]
	Service --> Store["ProfileStore: user://profiles/local/"]
	Service --> Banner["AchievementBanner: non-interactive"]
	Service -.->|only when READY| Provider["PlatformProvider: offline default"]
	Screen["Progress screen and CharacterSelect"] -->|read-only queries| Service
```

## Profile

### Identity and location

`ProfileOwner.local_owner()` is the only owner today: kind `local`, profile id `local`, folder `user://profiles/local/`. A future platform adapter calls `ProfileOwner.for_account(kind, account_id)` with the account number it read from the platform, which yields an isolated folder such as `user://profiles/<kind>_<digits>/`. Nothing in this project queries a platform or invents an account id. Every file records its owner. A file whose owner or profile id differs from the expected owner is `FOREIGN_OWNER`: it is never used and never overwritten.

Profile folders are validated (`ProfileStore.is_safe_root`): only `user://profiles/<id>[/<id>]` or an isolated test folder below `res://tests/output/`, and every segment must be a plain lowercase id. Input, audio and language preferences stay in their own `user://*.cfg` files and are never part of a profile.

### Schema version 3

Plain UTF-8 JSON, keys sorted when written, at most 256 KiB. No Resource, script or Variant object decoding. Schema 3 (package 2a) adds the typed `skill_trees` section ([Skill Trees](SKILL_TREES.md): bought nodes with their paid ledger, retained Ultimate rights, the one-time snapshot marker) next to the unchanged `economy` section; the example below shows the shared fields.

```json
{
	"achievements": {"first_run_completed": 1, "survival_victory": 2},
	"bests": {"endless_best_seconds": 421},
	"counters": {"enemies_defeated": 812, "runs_completed": 7, "survival_victories": 1},
	"economy": {"characters": {}, "coin_seconds": 0, "coins": 0, "coins_earned": 0, "migration": {}, "version": 1},
	"format": "undead_dunes.profile",
	"grant_sequence": 2,
	"owner": {"account": "", "kind": "local"},
	"profile_id": "local",
	"revision": 9,
	"schema_version": 3,
	"sets": {"survival_victory_characters": ["gunslinger"]},
	"skill_trees": {"characters": {}, "migration": {}, "retained": {}, "version": 1},
	"unlocks": {}
}
```

`economy` is the typed, strictly validated section of [Meta economy](META_ECONOMY.md) (wallet, per-character Skill Points and remainders, the one-time migration receipt). A missing or malformed section in a schema-2 file makes that copy unreadable, so recovery uses the newest valid copy. A section with a NEWER `version` than this game knows is treated like a newer `schema_version` (read-only, never quarantined or overwritten). Economy amounts use their own JSON-exact bound (`ProfileEconomy.MAX_VALUE`, 10^15); the generic 1,000,000,000 bound below is unchanged.

| Field | Meaning | Validation |
|---|---|---|
| `format`, `schema_version` | Marker and format version | Required; a wrong marker is unreadable; a newer version is `FUTURE_SCHEMA` |
| `profile_id`, `owner` | Owner identity | Must match the expected owner |
| `revision` | Incremented by every save attempt; the newest valid copy wins on recovery | Integer 0..1,000,000,000 |
| `counters` | Metric to growing total | Up to 128 entries |
| `bests` | Metric to best value | Up to 64 entries |
| `sets` | Metric to distinct stable ids | Up to 32 sets of 64 entries |
| `achievements`, `unlocks` | Id to grant order (1, 2, 3 ...) | Up to 256 each; never revoked |
| `grant_sequence` | Next grant order | Repaired to stay ahead of every recorded grant |

Every number must be a finite, non-negative integer inside the bound; every key a stable lowercase id (`a-z` first, then `a-z`, `0-9`, `_`, `.`; at most 64 characters). A damaged entry is dropped and counted, so one bad counter cannot cost every achievement. Unknown achievement, unlock, counter and set ids (from a newer game or removed content) are preserved through load and save. The profile stores aggregates only: there is no ledger of individual runs or events.

### Saving

`GameProgress` marks the profile dirty when a fact changes it and coalesces pending requests with `call_deferred`. Menu redraws, startup and tainted runs do not request writes; a queued save from a legitimate fact may complete while a result or pause screen is visible. There is no periodic per-frame disk write. `ProfileStore.save_profile` then:

1. preserves a valid recovered/newer temp as the primary copy before reusing its filename, so a second failed write cannot erase the only latest copy;
2. writes the whole JSON to `profile.json.tmp`, flushes and closes it, then verifies a complete decoded value match with no rejected entries; a short or altered write fails without replacing the preserved copy;
3. moves a valid `profile.json` to `profile.backup.json` (an unreadable old backup is kept aside first), or keeps an unreadable primary aside instead of rotating it;
4. renames the temp file to `profile.json`.

A failure at any step returns an error. The service then enters `SAVE_FAILED`, keeps everything in memory, shows a short localized status line on the Progress screen and retries at the next save request and on application exit. Godot's rename may delete the target before moving on some platforms, so every intermediate state still contains a valid copy (see below).

### Loading and recovery

Loading is lazy (first query or first run) and never creates, renames or deletes a file. Primary, temp and backup are classified independently, and the valid copy with the highest revision wins (ties: primary, temp, backup).

| Situation on disk | Result | Player-visible status |
|---|---|---|
| No file | `EMPTY`: fresh profile, nothing written until progress is earned | "Progress is saved on this computer." |
| Valid primary | `LOADED` | same |
| Interrupted rotation: old primary and newer verified temp | `RECOVERED` from temp | "Progress was restored from a backup copy." |
| Interrupted promotion: no primary, backup and newer temp | `RECOVERED` from temp | same |
| Truncated, oversized, wrong-type or unparsable primary with a valid backup | `RECOVERED` from backup; the damaged file is moved to `profile.unreadable.N.json` by the next save | same |
| Only unreadable files | `UNREADABLE`: fresh profile; damaged files kept aside by the next save | "The progress file could not be read. A new profile was started and the old file was kept." |
| Any copy from a newer schema | `FUTURE_SCHEMA`: `READ_ONLY`, never written; the newest older valid copy is shown | "This progress file is from a newer version of the game. It is shown read-only and will not be changed." |
| Any copy owned by someone else | `FOREIGN_OWNER`: `READ_ONLY`, fresh view, never written | "This progress file belongs to a different profile. It will not be changed." |

At most three unreadable files are kept (`profile.unreadable.1.json` to `.3.json`); further unreadable primaries are removed when a save replaces them. Status lines never contain paths or error text; developer details go to `push_warning` outside leases.

### Versioning and migration

`ProfileCodec.SCHEMA_VERSION` is 3. A schema-1 file is validated exactly as before (owner first) and then migrated once on the private decoded object (`LegacyMasteryMigration`: retired mastery XP becomes Coins and Skill Points, legitimate Ultimate rights are materialized, the receipt is stored in the same section); a schema-1 or schema-2 file then gets the one-time skill tree snapshot (`SkillTreeMigration`: every Ultimate right that was legitimate before the trees becomes retained ownership; economy values and generic data are unchanged). The next earned save writes schema 3, which is never migrated again, and decoding the same older copy again gives the identical result. Earned achievements and unlocks are never dropped. A file from a newer game, or with a newer economy or skill tree section, is never interpreted and never overwritten.

New counters and sets (for example the Combat and Identity metrics) are **additive**: a schema-1 profile written before them loads unchanged and gains the keys on its next earned save. No reset or migration is needed; unknown ids and grants from other versions are still preserved.

### Unlockable Ultimates

| Data | Key | Kind | Written when |
|---|---|---|---|
| Verified regular boss victory per character | `boss_victory_characters` | set | a live runtime fact of an eligible run with a scheduled boss kill (`ProgressRun.record_scheduled_boss`) |
| Ultimate unlocks (historical) | `ultimate.<id>` | unlock grant (idempotent, never revoked) | written only by the one-time schema-1 migration (quiet) and by older versions; no live rule writes it any more |
| Retained / purchased Ultimates | `skill_trees.retained`, `skill_trees.characters` | typed section | the one-time schema-1/2 snapshot (quiet); a skill tree purchase or respec |

Rules (`scripts/ultimates/ultimate_rules.gd`, pure; CHANGED by the skill trees, package 2a): both options are bought in the character's skill tree. An Ultimate is owned when it is RETAINED (a recorded grant, a migration receipt right, or the schema-3 snapshot of first-option boss / Survival evidence that existed under P1) or PURCHASED (its tree node). Boss evidence recorded from now on (`boss_victory_characters`) is statistics only and grants nothing; the aggregate `scheduled_bosses_defeated` counter never named a character. A retained right is never revoked or refunded; a purchased one is removed (and refunded) by a free respec. Nothing is equipped automatically: the loadout is a session choice (`RunSession.selected_ultimates`) that `GameProgress.resolve_ultimate` validates at character selection, Play and run start (unknown, corrupt, cross-character and locked requests resolve to NONE). Tainted runs, stale runs, read-only (future schema / foreign owner) profiles and leases behave exactly as for every other fact: nothing is earned, written or announced outside the rules above. No run id list is stored.

## Service state machine

```mermaid
stateDiagram-v2
	[*] --> UNLOADED
	UNLOADED --> READY: first query or run
	UNLOADED --> READ_ONLY: newer schema or foreign owner
	READY --> SAVE_FAILED: save error
	SAVE_FAILED --> READY: retry succeeded
	READ_ONLY --> READ_ONLY: progress kept in memory only
```

A lease swaps the store, so its own load can enter any of these states; ending the lease restores the previous store, profile and state untouched.

## Runs and facts

### Lifecycle

The Arena creates one `ProgressRun` per scene instance in `_ready` through `GameProgress.begin_run()`. It freezes the generation (a process-unique run number), the spawned `CharacterDefinition.id`, the mode (`endless` or `survival`), the starting map id and eligibility.

```mermaid
stateDiagram-v2
	[*] --> ACTIVE: begin_run
	ACTIVE --> ACTIVE: verified milestone (once per id)
	ACTIVE --> FINISHED: RESULT entered (finish)
	ACTIVE --> ABANDONED: Restart, Title, debug Reset, newer run, exit
	FINISHED --> [*]
	ABANDONED --> [*]
```

Only the run that is currently active in the service may report. A record from a replaced Arena, from before a lease boundary or after its terminal state is rejected and counted (`rejected_facts`, `rejected_calls`).

### What commits when

| Fact | Owner and boundary | Commits | Metric |
|---|---|---|---|
| Run result | Arena RESULT entry (`finish_run` accepts only the first outcome) | Once, at the result screen | `runs_completed`, `enemies_defeated`, `scheduled_bosses_defeated`, `completed_run_characters`, Endless `endless_best_seconds` |
| Survival win | Same, only when the run is Survival, the outcome is a victory **and** `BossSchedule.survival_requirement_met` is true | Once | `survival_victories`, `survival_victory_characters` |
| Cistern trial cleared | `CisternChallenge._complete()` right after `reward_claims = 1` | Immediately | `cistern_trials_cleared` |
| Optional boss defeated | `OptionalBossController` after `commit_optional_reward()` returned true | Immediately | `optional_boss_victories`, `optional_bosses_defeated` (boss id) |
| Forgotten Shelter completed | `IdentityEncounter` after its once-per-run reservation and a valid blessing grant | Immediately | `forgotten_shelter_completions`, `forgotten_shelter_identities` (`human` / `mutated`) |
| Specialist kills | Arena kill pipeline (`ProgressRun.record_kill`), frozen into the result as `kills_by_enemy` | Once, at the result screen | `carrion_vultures_defeated`, `burrowing_scorpions_defeated` (via `ProgressMetrics.ENEMY_KILL_METRICS`) |

Milestones stay committed when the player later restarts or returns to the title; run-end statistics of a run that never reached its result are not committed. Endless has no victory: a victory flag in Endless counts only as a finished run. The optional boss never counts as the scheduled boss and the other way round.

Idempotence: the Arena commits the result only from the single RESULT entry; `ProgressRun.finish` accepts once; each milestone `(id, subject)` is accepted once per run; grants are keyed by stable id in the profile and never repeated across reloads. Locale changes, focus changes and screen redraws read views only. The Forgotten Shelter additionally holds ONE reservation shared by both identities, so only one `(forgotten_shelter_completed, identity)` pair is ever sent per run. As defence in depth, `ProgressMetrics.MILESTONE_ONCE_PER_RUN` makes `ProgressRun` accept that milestone once per run whatever its subject.

**Per-enemy kill tally.** `ProgressRun.record_kill(enemy_id)` keeps a bounded map (at most 64 ids) of genuine kills while the run is ACTIVE; `finish()` adds it to the frozen result as `kills_by_enemy`. `ProgressMetrics.apply_run_result` feeds only the ids listed in `ENEMY_KILL_METRICS`, each bounded by the run's total `kills` (which still feeds `enemies_defeated` exactly once). Abandoned, stale and tainted runs commit nothing; distance cleanup, cap replacement and travel clean-up never reach the tally.

### Eligibility and taint

A run is **tainted** (commits nothing, earns nothing, never reaches a platform provider) when:

- it is an explicit debug fixture: `Arena.debug_fixture` in a debug engine, which also allocates `DebugHooks` (the F6 debug arena, `--debug-arena`, test fixtures);
- it started with a debug bypass of a locked character or starting world.

`OS.is_debug_build()` alone is **not** an exclusion: ordinary F5 play of the title screen or F6 of `arena.tscn` in a debug engine counts. Changing character, mode or identity through normal gameplay never taints a run.

## Achievements

Definitions live in [`data/progression/achievements/`](../data/progression/achievements/) and are registered in [`data/progression/progression_catalog.tres`](../data/progression/progression_catalog.tres). Evaluation: an achievement is earned when its metric value reaches `goal` and every prerequisite is earned. Evaluation runs in catalog order until nothing changes, so chains resolve in one call.

| Id | Name | Exact rule (player text) | Metric, goal | Platform API name (metadata) |
|---|---|---|---|---|
| `first_run_completed` | First Steps | Reach the result screen of any run, win or lose. Leaving through Restart or the title screen does not count. | `runs_completed` ≥ 1 | `ACH_FIRST_STEPS` |
| `survival_victory` | Dune Survivor | Win a Survive 5 Min run: survive 5:00 and slay the Dune Abomination. | `survival_victories` ≥ 1 | `ACH_DUNE_SURVIVOR` |
| `abomination_slain` | Abomination Slayer | Slay the Dune Abomination in any mode. The kill counts when that run reaches its result screen. | `scheduled_bosses_defeated` ≥ 1 | `ACH_ABOMINATION_SLAYER` |
| `cistern_trial_cleared` | Into the Depths | Clear all waves of the cistern trial in the Sunken Cistern. | `cistern_trials_cleared` ≥ 1 | `ACH_INTO_THE_DEPTHS` |
| `thirsting_saint_defeated` | Mirror Breaker | Summon the Thirsting Saint at the Mirrored Oasis and defeat it. | `optional_bosses_defeated` contains `thirsting_saint` | `ACH_MIRROR_BREAKER` |
| `survival_two_characters` | Seasoned Survivors | Win Survive 5 Min runs with 2 different characters. | `survival_victory_characters` ≥ 2 | `ACH_SEASONED_SURVIVORS` |
| `survival_all_characters` | Full Roster | Win Survive 5 Min runs with 3 different characters. | `survival_victory_characters` ≥ 3, requires Seasoned Survivors | `ACH_FULL_ROSTER` |
| `enemies_defeated_1000` | Sand Sweeper | Defeat 1000 zombies in total. Kills count when their run reaches its result screen. | `enemies_defeated` ≥ 1000 | `ACH_SAND_SWEEPER` |
| `runs_completed_10` | Restless Dead | Reach the result screen of 10 runs, win or lose. | `runs_completed` ≥ 10 | `ACH_RESTLESS_DEAD` |
| `endless_ten_minutes` | Long Night | Survive 10:00 in a single Endless run. The time counts when the run reaches its result screen. | `endless_best_seconds` ≥ 600 | `ACH_LONG_NIGHT` |
| `carrion_vultures_defeated_25` | Grounded | Defeat 25 Carrion Vultures in total. Kills count when their run reaches its result screen. | `carrion_vultures_defeated` ≥ 25 | `ACH_GROUNDED` |
| `burrowing_scorpions_defeated_25` | Dug Out | Defeat 25 Burrowing Scorpions in total. Kills count when their run reaches its result screen. | `burrowing_scorpions_defeated` ≥ 25 | `ACH_DUG_OUT` |
| `forgotten_shelter_found` | Someone Was Here | Accept the blessing of the Forgotten Shelter, a rare place on the desert surface. | `forgotten_shelter_completions` ≥ 1 | `ACH_SOMEONE_WAS_HERE` |
| `forgotten_shelter_both_identities` | Two Ways Home | Accept the Forgotten Shelter's blessing once as a Human and once after mutating, in separate runs. | `forgotten_shelter_identities` ≥ 2, requires Someone Was Here | `ACH_TWO_WAYS_HOME` |

The four Combat and Identity achievements are appended after the original ten; ids, order and API names of the original ten are unchanged.

**Survival15 package.** `survival15_victory` ("Grave Survivor", `ACH_GRAVE_SURVIVOR`, metric `survival15_victories` ≥ 1, empty artwork binding) is APPENDED last; every earlier id, order and API name is unchanged. A verified Survive 15 Min win (time AND the genuine Pursuer finale kill, progress mode `survival15`) feeds only this counter: never `survival_victories`/`survival_victory_characters` (Survive 5 Min) and never `endless_best_seconds`. Mode-neutral genuine facts (kills, scheduled boss kills, completed runs, Coins and Skill Points) count as before. `hunter_becomes_hunted` keeps its id, metric, subject and API name; its rule text now reads "Defeat the Gravebound Pursuer on the Desert Dunes in Endless or Survive 15 Min." (EN/DE/PL).

Supported metrics are listed in `ProgressMetrics.KINDS` (COUNTER, SET, BEST). There is no expression language and no script in data. `ProgressionCatalog.validate()` reports duplicate ids, unsupported metrics, goals outside 1..1,000,000, a subject on a non-set metric, unknown or self prerequisites, prerequisite cycles, malformed or duplicate API names, and every unlock mistake listed below. `GameProgress` validates the shipped catalog at startup in debug builds and the regression suites assert that it is clean.

## Unlocks

Definitions live in [`data/progression/unlocks/`](../data/progression/unlocks/). Content without a rule is available. Default-access rules make the shipped content explicit:

| Rule | Target | Availability |
|---|---|---|
| `character.gunslinger` | Character `gunslinger` | Available from the start |
| `character.scattergunner` | Character `scattergunner` | Available from the start |
| `character.desert_reaper` | Character `desert_reaper` | Available from the start |
| `starting_map.desert_dunes` | Starting world `desert_dunes` | Available from the start |
| `starting_map.necropolis` | Starting world `necropolis` (FUTURE, `content_ready = false`) | Unlocked by `hunter_becomes_hunted`; never startable until its content exists |

**Earned versus ready (Gravebound Pursuer package).** `MapDefinition.content_ready` is separate from availability. `RunEntryPolicy` (`GameProgress.check_run_entry`) is the central run-entry check of the selected world (`RunSession.selected_map_id`), asked by CharacterSelect Play and by `Arena._enter_tree`: an unknown, unready (locked or earned), locked (debug fixture may bypass only a lock) or not-served world is refused — the Arena composes nothing and returns to the title. A default or fallback world must be ready (validation), and `first_available_starting_map()` only returns ready worlds. The achievement `hunter_becomes_hunted` reads the SET metric `hunter_bosses_defeated`, fed only by the VERIFIED-ONLY milestone `hunter_boss_defeated` that `ProgressRun.record_hunter_victory(token, boss_id)` delivers for an accepted scheduled-boss kill of the same run (the generic `record_milestone` refuses it). Since the Survival15 package that fact is accepted only when the run's frozen mode is in `ProgressMetrics.HUNTER_VICTORY_MODES` (`endless`, `survival15`); `ProgressRun` and the service both refuse a Survive 5 Min or mode-less run. A Survive 15 Min run delivers it from the accepted death of THE finale actor (the same existing unlock path and ids; no new unlock list). A new world unlock is announced once by the banner ("New world unlocked: {name} (in development)").

A locked rule (`default_available = false`) lists required achievements; once all are earned the unlock is recorded under its id and never revoked, even if the data later changes. A locked rule without requirements, default content with requirements, unknown targets, duplicate targets and unknown required achievements are validation errors; at least one character and one starting world must stay available by default.

**Characters** are matched by `CharacterDefinition.id`, never by catalog index or display name. `CharacterCatalog` order and `RunSession.selected_character` indices are unchanged.

**Starting worlds versus areas.** `MapDefinition.id` (`desert_dunes`, `sunken_cistern`) names spawn-rule resources; `AreaDefinition.id` (`surface`, `cistern`) names areas of a live run. Only maps listed in `ProgressionCatalog.starting_maps` are starting worlds, and today that is only the Desert Dunes, the Arena's home map. The Sunken Cistern is reached by quicksand during a run; it is not a starting world, has no unlock rule, and the validator refuses a starting-world rule for it. There is no starting-world selection screen yet: unlock rules for starting worlds work and are enforced at run start, but choosing among several worlds is future work.

**Enforcement.** Locks are enforced at the boundaries, not only in the UI:

- `CharacterSelect` disables a locked card (no focus, skipped by focus links), refuses selecting it and Play, and replaces a remembered locked choice with the first available character in menu order.
- `Arena._enter_tree` asks `GameProgress.resolve_run_start` before the Player is ready. A locked character is replaced by the first available one; a locked starting world by the first available entry of `starting_maps`. Only an explicit debug fixture may keep a locked choice, and that bypass taints the run.
- `UnlockPolicy.pick_random_available` only ever returns available content (no random pick UI exists today).

## Notifications and the Progress screen

New achievements are announced once per session by a small top-right banner owned by `GameProgress` (`AchievementBanner`). It never takes focus, ignores the mouse, never pauses and never opens a modal; at most eight notices wait. A language switch re-renders the current text without replaying it. Notices are never shown for tainted runs and are off under leases unless a lease enables them.

The Progress screen (`Title > Progress`, `Pause > Progress`) has two tabs: **Achievements** (a square artwork frame on the left of each row, then earned, progress `value / goal`, missing prerequisites and the exact rule) and **Content** (default access, unlocked, or locked with its requirements; no artwork frame). Up/Down move tab, rows, Back (wrapping); Left/Right switch tabs; Confirm shows a tab; Back or Escape closes only this screen, and a paused run stays paused. It follows the `MenuFocus`, `PromptBar` and `PromptGlyph` rules and re-links focus after every rebuild. A language or profile change re-renders the rows but keeps the focused row (by stable id) and the scroll offset; opening the screen or switching tabs starts at the top.

## Achievement icons

**What the game shows.** Every Achievements row reserves a square frame on its LEFT ([`AchievementIconSlot`](../scripts/ui/progression/achievement_icon_slot.gd)). Without artwork the frame stays **empty** (dark fill and border), the same principle as the character portraits and the choice-card artwork; there is no question mark, placeholder text or generated icon. **No artwork ships today**: `icon` is null for every achievement, and that is a valid, finished state.

**Size (in-game layout choice, not a Steam rule).** The artwork area is **64 x 64 logical UI pixels** (the 1280x720 canvas), with the 2 px frame border drawn around it (68 px outer). The canvas uses `canvas_items` / `expand`, so it is never narrower than 1280 logical pixels and every supported window (640x480 up to 1920x1080 and above) shows 64 px. If a row is ever laid out narrower, `AchievementIconSlot.side_for_width()` shrinks the frame (12 % of the row's content width, at least 40 px). The frame has the same size with and without a texture, so the text column never moves when art is added.

**Fit and filter.** The texture is shown whole, scaled uniformly and centred (keep aspect: letterboxed, never cropped, never stretched) with **nearest** filtering, so pixel art stays crisp. A 64 x 64 master is drawn 1:1 on the 1280x720 canvas; other window sizes scale the whole canvas (a 1920x1080 window draws it at 1.5x, which nearest filtering keeps sharp but not perfectly even). Non-square textures work but are letterboxed; they are **not** Steam-ready (Steam requires square icons).

**Status.** Earned rows draw a gold frame and the art in full colour; unearned rows a neutral frame and the art dimmed (multiplied by 0.6). The status is always also in the row's TEXT ("✓ Earned" or "Progress: value / goal" plus the bar and any "Requires: ..." line), never only in colour. There is no grayscale shader (optional, not needed for readability) and no stars or invented completion marks.

**Hidden achievements.** None exist and no secret rules are added. The view seam is ready: if a future view sets `"hidden": true`, the frame stays empty even when art is assigned, so an icon cannot spoil a concealed achievement.

**What it never touches.** `icon` is presentation only. It is not read by `validate()`, `ProgressionCatalog.validate()`, `ProgressionRules`, `ProgressMetrics`, the profile codec or the platform mirror. Missing art never blocks earning, unlocks or saving; the profile schema is unchanged (version 1). `GameProgress.get_achievement_views()` merely passes the texture along as `"icon"` for display.

### How to assign artwork (Inspector)

1. Import the PNG into the project, for example `assets/ui/achievements/ach_dune_survivor.png` (any folder works; no path is required by code). In the Import dock keep **Compress > Mode: Lossless**, leave **Mipmaps** off and click *Reimport*. Nearest filtering is applied by the frame itself.
2. In the FileSystem dock open the achievement's resource, for example `data/progression/achievements/survival_victory.tres`.
3. In the Inspector, drag the PNG onto the **Icon** field (or *Quick Load* it). Save. Do **not** change `id`, `goal`, `metric`, `prerequisites` or `platform_api_name`.
4. Run the game and open Title > Progress. Clearing the field (*Clear*) returns to the empty frame.

The saved resource then gains one line, which is the only change:

```ini
[ext_resource type="Texture2D" path="res://assets/ui/achievements/ach_dune_survivor.png" id="2_icon"]
...
platform_api_name = "ACH_DUNE_SURVIVOR"
icon = ExtResource("2_icon")
```

### Mapping: stable id -> resource -> platform API name

The `id` is the profile key and the `platform_api_name` is the future storefront name; neither is renamed for artwork. Name image files after the API name so the later Steam export needs no lookup.

| Stable id | Resource (assign `icon` here) | `platform_api_name` | Suggested Steam files (later) |
|---|---|---|---|
| `first_run_completed` | `data/progression/achievements/first_run_completed.tres` | `ACH_FIRST_STEPS` | `ACH_FIRST_STEPS_ACHIEVED.png` |
| `survival_victory` | `data/progression/achievements/survival_victory.tres` | `ACH_DUNE_SURVIVOR` | `ACH_DUNE_SURVIVOR_ACHIEVED.png` |
| `abomination_slain` | `data/progression/achievements/abomination_slain.tres` | `ACH_ABOMINATION_SLAYER` | `ACH_ABOMINATION_SLAYER_ACHIEVED.png` |
| `cistern_trial_cleared` | `data/progression/achievements/cistern_trial_cleared.tres` | `ACH_INTO_THE_DEPTHS` | `ACH_INTO_THE_DEPTHS_ACHIEVED.png` |
| `thirsting_saint_defeated` | `data/progression/achievements/thirsting_saint_defeated.tres` | `ACH_MIRROR_BREAKER` | `ACH_MIRROR_BREAKER_ACHIEVED.png` |
| `survival_two_characters` | `data/progression/achievements/survival_two_characters.tres` | `ACH_SEASONED_SURVIVORS` | `ACH_SEASONED_SURVIVORS_ACHIEVED.png` |
| `survival_all_characters` | `data/progression/achievements/survival_all_characters.tres` | `ACH_FULL_ROSTER` | `ACH_FULL_ROSTER_ACHIEVED.png` |
| `enemies_defeated_1000` | `data/progression/achievements/enemies_defeated_1000.tres` | `ACH_SAND_SWEEPER` | `ACH_SAND_SWEEPER_ACHIEVED.png` |
| `runs_completed_10` | `data/progression/achievements/runs_completed_10.tres` | `ACH_RESTLESS_DEAD` | `ACH_RESTLESS_DEAD_ACHIEVED.png` |
| `endless_ten_minutes` | `data/progression/achievements/endless_ten_minutes.tres` | `ACH_LONG_NIGHT` | `ACH_LONG_NIGHT_ACHIEVED.png` |
| `carrion_vultures_defeated_25` | `data/progression/achievements/carrion_vultures_defeated_25.tres` | `ACH_GROUNDED` | `ACH_GROUNDED_ACHIEVED.png` |
| `burrowing_scorpions_defeated_25` | `data/progression/achievements/burrowing_scorpions_defeated_25.tres` | `ACH_DUG_OUT` | `ACH_DUG_OUT_ACHIEVED.png` |
| `forgotten_shelter_found` | `data/progression/achievements/forgotten_shelter_found.tres` | `ACH_SOMEONE_WAS_HERE` | `ACH_SOMEONE_WAS_HERE_ACHIEVED.png` |
| `forgotten_shelter_both_identities` | `data/progression/achievements/forgotten_shelter_both_identities.tres` | `ACH_TWO_WAYS_HOME` | `ACH_TWO_WAYS_HOME_ACHIEVED.png` |

### Art brief (project recommendation)

- One clearly readable **square** pixel motif per achievement; avoid text and numbers (the icon is small and the game is multilingual).
- Recommended master: **64 x 64 px**, which is also the in-game size. For Steam, export the same motif exactly **4x with nearest neighbour to 256 x 256 PNG**. Alternatively paint directly at 256 x 256 on a deliberate pixel grid. No soft interpolated edges and no details that only read at full resolution.
- Draw **no frame** into the motif: the game draws its own frame, and Steam shows the icon without one.
- Steam background (Steamworks achievement guide, Icons and Bulk Import/Export sections, checked 5 Dec 2026 by the project): icons must be square; 256 x 256 PNG is Valve's recommendation (64 x 64 is accepted, larger icons are scaled down, JPG is accepted too). Valve suggests colour for achieved and grayscale for unachieved; Steam can generate the grayscale version, so a second motif is optional. Bulk import names files `API_NAME_ACHIEVED.png` and optionally `API_NAME_UNACHIEVED.png` with the real API name (see the table above).
- The in-game 64 px frame is the project's own layout choice; it is not a Steam requirement. Actual Steam upload, bulk export and Steamworks configuration are later tasks; no Steam API is called for the local display.

## Debug and test leases

`GameProgress.begin_debug_lease(options)` pushes the current store, catalog, provider, profile, state and notification setting, and activates:

| Option | Default | Purpose |
|---|---|---|
| `store` | a new `MemoryProfileStore` | Temporary profile; tests may pass a failure-injecting store or an isolated `res://tests/output/` folder |
| `catalog` | the shipped catalog | Test-only rules (for example a locked shipped character or a future character) |
| `provider` | `NullPlatformProvider` | Test double from `tests/fixtures/` |
| `notifications` | `false` | Explicitly isolated notice tests only |

`end_debug_lease()` detaches any run of the lease and restores everything untouched. Leases nest. The real profile is never written while a lease is held (the exit flush is skipped too). The debug arena holds a lease for its lifetime in addition to tainting its runs. Every test harness that creates gameplay scenes takes a lease first; see [`tests/README.md`](../tests/README.md).

## Platform mirror

When an achievement is granted and has a `platform_api_name`, the service calls `provider.queue_achievement()` only if the provider is `READY`. The shipped `NullPlatformProvider` stays `UNAVAILABLE`, so the request is skipped and counted. The local grant is final before any platform call: a platform failure, refusal or missing confirmation never delays, revokes or grants anything locally. There is no retry queue, flush schedule, reconciliation or Cloud sync yet; those belong to the future platform adapter.

## Extension interfaces

| To add | Change | Automatic | Needs code |
|---|---|---|---|
| An achievement on an existing metric | `.tres` in `data/progression/achievements/`, append to the catalog, three PO entries | Evaluation, Progress screen (with an empty artwork frame), notice, retroactive grant on the next load | Nothing |
| Achievement artwork | Assign a `Texture2D` to the definition's `icon` field (see [Achievement icons](#achievement-icons)) | The Progress row's frame shows it (keep aspect, nearest, dimmed while unearned) | Nothing |
| A new metric | `ProgressMetrics.KINDS` plus how a fact changes it | Validation accepts it | A new or extended fact |
| A new milestone fact | `ProgressMetrics.MILESTONES` and `apply_milestone`, then `commit_milestone(id[, subject])` from the owning `RunEncounter`, or a signal the Arena forwards; optionally restrict subjects in `MILESTONE_SUBJECTS` | Dedupe per run, taint, save batching | The owner's verified commit point |
| A kill counter for another enemy | A COUNTER in `ProgressMetrics.KINDS` and one `ENEMY_KILL_METRICS` entry (`enemy id -> metric`) | Per-run tally, bounded commit at the result, taint/abandon exclusion | Nothing else (no Arena or enemy code) |
| A locked future character | `UnlockDefinition` (`CHARACTER`, its `id`), append to the catalog | Card lock, Play refusal, run-start gate, Progress row | The character itself (definition, catalog append, art) |
| A locked starting world | Add its `MapDefinition` with an `id` to `starting_maps` and an `UnlockDefinition` (`STARTING_MAP`) | Run-start gate and fallback, Progress row | A way to start a run in it (starting-world selection) |
| A schema change | `SCHEMA_VERSION` and a step in `ProfileCodec._migrate()` | Old files upgrade on load | Migration and tests |

## Known limits

- One offline profile (`local`). The owner seam exists; account switching, a profile selector and a reset button do not.
- Run-end statistics need the result screen; quitting or restarting mid-run keeps only verified milestones.
- `endless_best_seconds` measures active run time (pause and menus excluded), like the HUD clock.
- No starting-world selection screen; the Desert Dunes is the only starting world.
- No in-progress run resume, Cloud sync, platform retry queue or reconciliation.
- Requirement lists are joined with ", " in every language.
- No achievement artwork ships yet (every frame is empty); there is no grayscale shader for unearned icons, no hidden/secret achievement view and no Steam icon export.
- German and Polish texts are initial translations awaiting native proofreading.
- Native results for the new suites are recorded by the coordinator; nothing here claims a native run.
