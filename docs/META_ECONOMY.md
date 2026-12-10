# Meta economy (Coins and Skill Points)

Status: **implemented (package 1, Economy & Mastery Migration).** Every eligible run earns global **Coins** and **Skill Points** for the played character. Since package 2a, Skill Points are spent in that character's [skill tree](SKILL_TREES.md); Coins are not spent yet (the shop and the Cure/Insight permanent nodes are later packages). The retired 15-level character mastery was removed and converted once. Profile schema: **3** (package 2a added the skill tree section; the economy section below is unchanged, version 1).

## Rates (approved, no per-run cap)

| Source | Coins (global wallet) | Skill Points (run's frozen character) |
|---|---|---|
| Eligible regular enemy kill | 1 | 1 per 150 kills (12 units) |
| Qualified combat time | 10 per minute (1 per 6 s) | 1 per 180 s (10 units per second) |
| Verified regular scheduled boss victory | +100 | +2 (3600 units) |

Skill Points are stored exactly in units of 1/1800 point; the 0..1799 remainder per character and the 0..5 s Coin-second remainder carry across runs, defeats, checkpoints and restarts. They are accounting remainders only: there are no levels, no XP table and no progress bar. There is no per-run kill, time or boss cap and no diminishing Endless reward.

Worked examples from an empty profile (every second qualifying): 3 min, 120 kills, no boss = 150 Coins / 1 point (+1440 units kept); 5 min, 300 kills, 1 boss = 450 / 5; 15 min, 1200 kills, 3 bosses = 1650 / 19; 30 min, 3000 kills, 6 bosses = 3900 / 42.

Future shop anchors (planning only, nothing is sold): weapon about 750 Coins, outfit about 1500, character about 6000.

## Eligibility

**Kill currency.** The Arena's one kill pipeline classifies each accepted kill from facts frozen before the death:

- the enemy's **reward provenance**, stamped AT SPAWN by `SpawnDirector.spawn_definition()` (`DamageSource.PROVENANCE_META`): `regular` by default (ordinary arrivals, scheduled bosses, encounter waves, the rescue carrier); the optional-boss owner passes `optional_boss`, debug spawns `debug`, a future summoner `summoned`. An enemy without a stamp earns nothing (provenance is never guessed on death);
- the killing damage kind: every player family counts (`PROJECTILE`, `MELEE`, both bleeds, `IMPACT`, `POWDER_BLAST`, `SHRAPNEL`, `BLOOD_TRAIL`, `ULTIMATE`, `ULTIMATE_BURN`, `ULTIMATE_FIELD`); `NONE` (hazards, debug, plain `take_hit`) does not;
- bosses earn the boss bonus instead of a kill Coin; the optional boss earns neither.

A kill token is accepted once per run (`ProgressRun.record_kill`), so a replayed `defeated` signal or a direct second call pays nothing. Events, challenges and the optional boss grant no extra economy reward; ordinary eligible enemies they spawn still count as kills. **Exception (package 2b, [SHARED_PROGRESSION.md](SHARED_PROGRESSION.md))**: opening the chest a verified Cistern clear reserved pays a FIXED +100 Coins / +2 Skill Points of the run's character once per run, through the dedicated `ProgressRun.claim_trial_reward` claim (verified clear + chest identity, never a tainted run, amounts from `MetaEconomyRules.TRIAL_*`, never from a reward dictionary). It is separate from the kill / time / boss watermarks, keeps the fractional units unchanged, is not blocked by saturated lifetime telemetry and is part of the run receipt (`trial_coins` / `trial_points`).

**Boss bonus.** `ProgressRun.record_scheduled_boss(token, economy)` accepts only a token this run already accepted as a kill, once. The boss bonus needs an EXPLICIT positive eligibility, decided by the Arena at the kill from the same frozen facts as the kill currency: regular spawn provenance, a player damage family, not excluded (`summoned`/`debug`/optional boss). Only then does the separate counter `economy_bosses` grow (token-verified, never `runtime_bosses`, never a caller-supplied result total). An unattributed (`NONE`: hazard, debug, plain `take_hit`), debug or excluded scheduled-boss death is still accepted as a verified boss victory (`runtime_bosses`: statistics, achievements and the first-Ultimate evidence keep their existing policy) but pays no Coins and no points. A caller that states nothing (`economy` defaults to `false`) earns nothing.

**Qualified time** (`UltimateCombatActivity`, stepped by the `UltimateController` in PLAYING physics steps only): a step counts only while BOTH windows of 10 active seconds are open:

- *combat*: a direct weapon hit (real bullet/pellet or normal-shape melee) on a target that is not explicitly excluded (`DamageSource.is_excluded_target`);
- *input*: the Player's real gameplay input counter (`Player.input_activity_steps`): movement input, an aim change of more than about 2 degrees, a dash or Ultimate press, or the attack action HELD (a held trigger is real play; no fresh key-down per shot).

Pause, choices, results, travel, SECURED and inactive time (no targetable enemy) never count. A player who stops providing input stops qualifying at most 10 active seconds later even while old bullets, passive effects or walking enemies keep producing hits. A step crossing a window boundary credits only its overlap. Sub-second residue at the end of a run is not banked.

**Runs.** Debug fixtures and debug bypass runs remain tainted and earn nothing; leases never touch the real profile.

## Settlement and persistence

`ProgressRun` publishes cumulative facts (`economy_kills`, `qualified_seconds`, `economy_bosses`) with every runtime fact (each eligible kill, each new qualified second), the result and the abandonment. `GameProgress` settles them with `MetaEconomyRules.apply_runtime` for the run's FROZEN character (never the payload's id), crediting only the positive delta over its per-run watermark. Repeated checkpoints, stale or reordered facts, the RESULT reconciliation, a duplicate result, a late callback after Restart/Title and a replaced run cannot pay twice. A loss or an abandonment keeps what was earned. The credited amounts are written back to `ProgressRun.economy_receipt` and shown by the result screen, so the readout and the persisted wallet always agree.

Economy-only changes ride the existing runtime checkpoint cadence (`RUNTIME_SAVE_SECONDS`, 2 s real time) and are flushed on RESULT, abandonment and exit; no per-frame file write and no per-frame enemy scan was added. The watermark lives in memory because runs cannot be resumed; the durable state is the atomically saved profile.

### Profile section (schema 2)

```json
"economy": {
	"version": 1,
	"coins": 3502, "coins_earned": 3502, "coin_seconds": 2,
	"characters": {"desert_reaper": {"points": 2, "points_earned": 2, "units": 570}},
	"migration": {"from_schema": 1, "coins": 3350,
		"legacy_mastery_xp": {"desert_reaper": 250, "gunslinger": 3100},
		"ultimates": {"ultimate.gravity_core": "legacy_mastery_level", "ultimate.titan_scythe": "boss_evidence"}}
}
```

`ProfileEconomy` (`scripts/progression/profiles/profile_economy.gd`) validates STRICTLY: integers in 0..`ProfileEconomy.MAX_VALUE` (10^15), `coins <= coins_earned`, `points <= points_earned`, remainders in range, stable ids, at most 32 characters, a receipt whose XP entries are each within the schema-1 counter bound (`MAX_LEGACY_XP`, 1,000,000,000) and sum to its Coins. A malformed section (missing, older, negative or non-integral `version`, bad values) makes the whole file unreadable so the store recovers the newest valid copy instead of resetting a wallet. Unknown character balances are preserved.

**Newer section.** An economy section whose integral `version` is larger than this game knows was written by a newer game: `ProfileCodec` reports `FUTURE_SCHEMA` exactly like a newer root `schema_version` (after the owner check). The profile is read-only; the file is never quarantined, rotated or overwritten, whether it is the primary, the temp or the backup copy (an older valid copy beside it may be shown).

**Bounds.** The economy bound is separate from the generic profile bound (`ProfileData.MAX_VALUE`, 1,000,000,000, unchanged for counters, bests and revisions). It is far above the largest valid migration (3 x 1,000,000,000 legacy XP = 3,000,000,000 Coins, 5,000,000 points per character), so no valid legacy credit is clipped, and below 2^53, so every amount round-trips through JSON exactly.

**Spendable vs lifetime.** Spendable balances (`coins`, `points`) and lifetime totals (`*_earned`) are separate so a later shop can spend without losing monotonic facts. The lifetime totals are telemetry: they saturate at the bound but never limit income. A credit is limited only by the spendable balance's own ceiling, so a profile whose `coins_earned` (or `points_earned`) reached the bound and whose wallet was spent keeps earning normally; the run receipt states the amounts actually credited.

## One-time migration (schema 1 -> 2)

`ProfileCodec.decode` validates a schema-1 file exactly as before (owner first: a foreign file is never interpreted) and then runs `LegacyMasteryMigration.migrate_v1` on that private, freshly decoded object (`scripts/progression/profiles/legacy_mastery_migration.gd`, migration-only, never called in gameplay):

- `mastery_xp.<id>` of the three characters (`gunslinger`, `scattergunner`, `desert_reaper`): 1 XP = 1 global Coin (summed, never copied per character) and 9 point units of the SAME character (200 XP = 1 point; 100 XP = half a point kept). No cap and no clipping: the largest valid file (three counters at the schema-1 bound of 1,000,000,000) converts to exactly 3,000,000,000 Coins and 5,000,000 points per character. Examples per character: 0 XP = 0 / 0; 100 = 100 Coins / 0 points + 900 units; 3000 = 3000 / 15; 54300 = 54300 / 271 + 900 units.
- Ultimate rights are evaluated before the old gate disappears: a recorded `ultimate.<id>` grant stays (`recorded`, including grants made under the retired 985-XP curve); a missing first option is granted from verified per-character evidence (`boss_victory_characters` or `survival_victory_characters`, `boss_evidence`); a missing second option is granted at the current level-5 threshold of 3000 legacy XP (`legacy_mastery_level`). No retired-curve fallback, no grant from the global boss count, no grant without evidence. Imported rights cost nothing and must never become a refundable purchase in the tree package.
- The receipt's `ultimates` map is the authoritative record of every imported right; `UltimateRules.is_owned`/`is_unlocked` consult it next to the generic `ultimate.<id>` record. The migration also writes that generic record when the bounded unlock map (`ProfileData.MAX_RECORDS`, 256) has room. A valid old profile whose unlock map is already full (for example 256 unknown ids) keeps ALL due rights (both options of every character) through the receipt, keeps every unknown id, round-trips unchanged and is never quarantined; `UltimateRules.evaluate` never re-announces an imported right.
- The converted counters leave the generic map; their values are kept in the receipt. A `mastery_xp.<id>` counter of any other id is not credited and stays untouched. Achievements, settings, unknown unlocks, sets and counters are preserved.

Credits and the receipt are written into the same section of the same object and reach disk together with the next earned save (today schema 3: the package-2a tree snapshot follows this step on the same private copy), which is never migrated again. Decoding the same schema-1 copy again yields the identical result; a failed save leaves the schema-1 file intact; recovery chooses the newest valid copy and never adds copies together. A future-schema file (newer root schema or newer economy section) or a foreign file stays read-only and is never written.

**Cure / Insight.** Schema 1 does not prove permanent Cure ownership or an exact permanent Insight rank (both were run-only state), so P1 maps nothing and invents no right. Schema 1 DOES persist recognition evidence that the migration keeps untouched: the verified challenge-completion counter `cistern_trials_cleared` (ProgressMetrics) and the optional boss aggregates `optional_boss_victories` (counter) and `optional_bosses_defeated` (set of boss ids). A later (P2) package may consider them as recognition evidence; P1 converts none of it and grants no permanent node. The tree package must not derive permanent Cure or Insight rights from transient run statistics or XP.

## Ultimates: P1 interim boundary (retired by package 2a)

In package 1 the first option of each character kept its verified first-regular-boss unlock as a bridge and the second option was available only through a recorded right. **Package 2a retired the bridge**: both options are bought in the character's skill tree. Every right that was legitimate under P1 (a grant record, a receipt right, or first-option boss / Survival evidence) is snapshotted once as permanent, non-refundable retained ownership when a schema-1/2 profile is loaded; see [Skill Trees](SKILL_TREES.md). A boss victory keeps paying +100 Coins / +2 Skill Points. No owned or retained right is ever revoked.

**Spending** (package 2a): `ProfileEconomy.spend_points` / `refund_points` change only one character's spendable `points`; `points_earned`, the units, the Coin wallet and its telemetry never change, so spending and refunding can never create income. A refund never lifts `points` above `points_earned` (the strict invariant of this section).

## Presentation

Character Select shows one summary line under the **Loadout** button (`{ultimate} · Coins · Skill Points` of the selected character). The Loadout dialog (M / controller west face button) shows the global Coins and the character's Skill Points as whole numbers with a short explanation (Coins are kept for a later shop; Skill Points are spent in the Skill Tree, opened by its own button in Character Select). The result screen shows `Coins earned: +N (total T)` and `<Character> Skill Points earned: +N (total T)` from the run receipt (a debug run says it earns nothing). The Progress screen shows one wallet line. EN, DE and PL texts ship. No mastery label, level, XP bar, reward carousel or level-up notice remains.

## Code map and tests

| Part | File |
|---|---|
| Rates and settlement | `scripts/economy/meta_economy_rules.gd` |
| Profile section | `scripts/progression/profiles/profile_economy.gd` (via `ProfileData.economy`, `ProfileCodec` schema 2) |
| Migration | `scripts/progression/profiles/legacy_mastery_migration.gd` |
| Run facts | `scripts/progression/progress_run.gd` (`economy_kills`, `economy_bosses`, `qualified_seconds`, `economy_receipt`) |
| Ultimate rights | `scripts/ultimates/ultimate_rules.gd` (`is_owned`: grant record or migration receipt) |
| Service | `scripts/progression/progression_service.gd` (`_settle_economy`, `get_wallet_view`, `get_economy_view`, `get_run_economy`) |
| Provenance | `scripts/combat/damage_source.gd`, `scripts/director/spawn_director.gd`, `scripts/boss/boss_director.gd`, `scripts/debug/debug_hooks.gd` |
| Qualified time | `scripts/ultimates/combat_activity.gd`, `scripts/ultimates/ultimate_controller.gd`, `scripts/player/player.gd` |

Suites: `tests/regression/meta_economy.gd`, `tests/regression/meta_economy_gameplay.gd`, `tests/visual/meta_economy_visual.gd` (see `tests/README.md`).
