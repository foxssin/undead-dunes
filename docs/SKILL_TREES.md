# Skill Trees (package 2a: core)

Status: **implemented (package 2a, Skill Trees Core).** Each of the three characters has a small permanent skill tree bought with that character's own Skill Points between runs. Profile schema: **3** (now **4**: package 2b added the shared section, see [SHARED_PROGRESSION.md](SHARED_PROGRESSION.md); this tree, its section version and its ledger are unchanged). Coins are not spent here (they stay saved for a later shop). The global Cure / Insight / reroll nodes and the planned passive slots are package 2b ([SHARED_PROGRESSION.md](SHARED_PROGRESSION.md)): a separate Shared page and a separate Shared Respec in the same dialog; the per-character respec below never touches them. Not part of 2a/2b: new actives, passives, modifiers, skins and the shop.

## The tree (identical shape for every character)

| Branch | Node (stable id `<character>.<suffix>`) | Ranks | TOTAL bonus per rank | Incremental cost | Requires |
|---|---|---|---|---|---|
| Weapon | Weapon Damage (`weapon_damage`) | 3 | +2 / +4 / +6 % weapon damage | 1 / 2 / 3 | - |
| Weapon | first EXISTING Ultimate (`ultimate.<id>`, catalog slot 0) | 1 | the Ultimate | 6 | Weapon Damage rank 1 |
| Stride | Walking Speed (`walk_speed`) | 3 | +1 / +2 / +3 % walking speed | 1 / 2 / 3 | - |
| Stride | second EXISTING Ultimate (`ultimate.<id>`, slot 1) | 1 | the Ultimate | 8 | Walking Speed rank 1 |
| Harvest | Shard Magnet (`shard_radius`) | 3 | +5 / +10 / +15 % Mutation Shard collection radius | 1 / 2 / 3 | - |

A whole tree costs 32 points; the cheapest path to the first Ultimate is 7, to the second 9. Stat ranks never have to be maxed for an Ultimate. Ids, costs, totals and texts are data in [`scripts/progression/skill_trees/skill_tree_catalog.gd`](../scripts/progression/skill_trees/skill_tree_catalog.gd) (never UI positions). Ultimates: Gunslinger Sun Lance / Gravity Core, Desert Reaper Titan Scythe / Last Harvest, Scattergunner Crossfire / Dragon Breath. Character ids and catalog indices are unchanged (0 `gunslinger`, 1 `desert_reaper`, 2 `scattergunner`).

## Purchases and the free respec

`SkillTreeRules` ([`skill_tree_rules.gd`](../scripts/progression/skill_trees/skill_tree_rules.gd)) on one profile; `GameProgress` adds the gates and the save.

- **Purchase**: one rank at a time with Skill Points of THAT character only (no Coins, no other character's points). Refused with zero mutation: unknown character or node, another character's node, a retained Ultimate, an owned Ultimate, a maxed stat, a missing prerequisite (rank 1), insufficient points, or a bound that would be exceeded. An accepted purchase debits the points, raises the rank and adds the paid cost to the node's **paid ledger** together. `points_earned`, the fractional point units, the Coin wallet, its earned total and remainders and every other character never change.
- **Free respec**: a FULL reset of one character's supported tree. Every catalog node of that character is removed and exactly its recorded paid cost is refunded (the ledger, never today's price, so a price change cannot fabricate or lose a refund). Retained Ultimates refund nothing and stay owned. Unknown (later-game) node ids are preserved and never refunded. A refund that would not fit the spendable balance, or would lift the points above the character's lifetime earned points (which a genuine ledger never does), is refused unchanged instead of silently losing points. Nothing to reset is a refusal, so repeated respecs never pay twice. A respec that removes a bought Ultimate that is selected for the next run resets that selection to No Ultimate; another option is never equipped automatically.
- **Between runs only**: purchases and respecs are refused (no change) while a run is ACTIVE (`begin_run` until RESULT or abandonment: playing, paused, every choice, travel, SECURED) and while the profile is read-only. The menu exists only in Character Select. A finished run's build is a frozen snapshot anyway.

## Save contract: accepted-pending-save

Every mutation is validated on the in-memory profile first; a refusal changes nothing. An accepted mutation is applied as one consistent state (wallet + rank + ledger) and flushed immediately. If that save fails, the change stays **accepted** in memory (`SAVE_FAILED`) and the next save request or the exit retries it, exactly like earned progress. `ProfileStore` writes whole profiles and may legitimately leave a verified temp copy holding the new state after an interrupted promotion; recovery then picks the newest valid copy. Therefore every copy on disk is either all-before or all-after: never charged without a grant, never a free grant, never a double refund. No disk rollback is pretended. The service result reports `ok` (accepted or refused, with a reason) and `saved` separately; the dialog shows "accepted, not saved yet; the game will try again" for an accepted change whose save failed.

## Profile section (schema 3)

```json
"skill_trees": {
	"version": 1,
	"characters": {"gunslinger": {"gunslinger.weapon_damage": {"rank": 2, "paid": 3},
		"gunslinger.ultimate.sun_lance": {"rank": 1, "paid": 6}}},
	"retained": {"ultimate.crossfire": "boss_bridge", "ultimate.gravity_core": "imported"},
	"migration": {"from_schema": 2}
}
```

`ProfileSkillTrees` ([`profile_skill_trees.gd`](../scripts/progression/profiles/profile_skill_trees.gd)) validates STRICTLY: ranks 1..100, paid 0..10^15 (the economy bound, JSON-exact), node objects with exactly `rank` and `paid`, stable ids, at most 32 characters, 64 nodes per character and 32 retained entries, retained provenances `recorded` / `imported` / `boss_bridge`, a migration marker `{}` or `{"from_schema": 1|2}`. A malformed section makes the file unreadable (backup recovery). A section whose integral `version` is newer is `FUTURE_SCHEMA` exactly like a newer root schema or a newer economy section: read-only in the primary, the temp and the backup, never quarantined or overwritten (the owner check still comes first). Unknown characters and node ids with valid values are preserved. The economy section (version 1) is unchanged.

## Migration (schema 1 and 2 -> 3)

`ProfileCodec.decode` keeps the P1 step unchanged and then runs [`SkillTreeMigration`](../scripts/progression/profiles/skill_tree_migration.gd) on the private, freshly decoded copy:

- **Schema 1** directly: the one-time P1 economy migration (1 XP = 1 global Coin, 200 XP = 1 point of the SAME character, uncapped, the receipt with its full-map fallback) runs first, exactly once; then the tree snapshot.
- **Schema 2**: the economy section is read as before; every value (Coins, points, earned totals, fractions, the receipt and its rights) and all generic data stay identical.
- **The snapshot**, before the P1 bridge is retired: for each of the six frozen legacy Ultimates (ids, owners and slots are frozen in the migration, so future content can never be granted by it) a right is RETAINED when the generic grant record exists (`recorded`), the P1 receipt holds it (`imported`), or, for the FIRST option only, the character has verified per-character evidence in `boss_victory_characters` or `survival_victory_characters` (`boss_bridge`; also when the full generic map had prevented a record). The second option never follows from boss evidence; global aggregates, XP, Coins and points never create a right. Nothing is written to the generic unlock map, and no paid node is invented. The marker lives in the same section, the next save writes schema 3, and a schema-3 file is never snapshotted again; decoding the same older copy again yields the identical result.
- **Fresh schema-3 profiles**: no boss gift. Both options require a purchase (or a valid retained right).

## Run snapshot and actual stats

At run start the Arena captures `GameProgress.capture_run_build(spawned character id)`: an independent, immutable `SkillTreeBuild` ([`skill_tree_build.gd`](../scripts/progression/skill_trees/skill_tree_build.gd)) with three TOTAL multipliers (effective rank clamped to the node maximum). It hands plain numbers over ONCE (a second hand-over is refused); later purchases or respecs never reach the running Player, and Restart or a new run captures a fresh snapshot. A Player, UpgradeState or MutationState that never receives a build stays neutral and bit-exact. Permanent bonuses are not upgrade ranks: no build slot, no card, no RunXP.

- **Weapon damage**: `WeaponStats.build(..., meta_damage_multiplier)` multiplies the `damage_mult` product once, next to the run's upgrades, before the weapon rules (Split Shot divides the boosted volley budget, pellets keep their count, caps unchanged) and before the mutation / blessing factors. Every rebuild uses it (live stats, `stats_after` previews, the no-effect rule, mutation and oasis previews), so eligibility and previews match the actual stats. Bleed, secondary skills and the Ultimate reference `reference_volley()` follow it exactly once; no Ultimate or pellet gets a second multiplier. No shared `.tres` definition is ever modified.
- **Walking speed**: `Player.walk_multiplier_for` multiplies its base (blessing x identity x tree) once, under the existing cap rule. Sand Step and Ultimate dashes keep their own distance and speed. `Player.get_base_walk_speed()` is the permanent "before" of oasis, mutation and Abandoned Caravan previews.
- **Mutation Shard collection radius**: `MutationState.shard_collection_radius` scales the existing effective radius (normal 1.75 m, Crystal Veins 3.75 m, or the active Resonance 7 m) once and then applies the existing `MutationShardModel.MAX_PICKUP_RADIUS` (8 m): 2.01 m / 4.31 m / 8 m at rank 3. The Arena hands it to the existing bounded spatial-bucket query; no new scan or physics area. The mutation card previews use the same scaling. Cures, chests, Insight sites, hazards, body contact and the Resonance pull of glands and Cures are unaffected.

## Menu

Character Select has a focusable **Skill Tree** button next to Loadout (no new gameplay input or rebinding). The dialog shows tabs for the three characters (menu order), the shown character's points and what this tree has spent, the three branches with their connections ("Needs rank 1"), every node's rank, current TOTAL bonus, next effect and cost, owned / kept / maxed / locked / not-enough states, the focused node's description, the last action's result and a gate line (read-only, between runs only, save pending). Confirm buys one rank of the focused node; the **Free Respec** button opens a confirmation with the exact refund, the bought Ultimates it removes and the kept ones (Cancel is the default focus). Back closes the top layer only (the confirmation, then the dialog), Start / Back / the Loadout shortcut never leak to Character Select, and the opener's focus is restored. Usable at 640x480 and 1280x720 (narrow windows stack the branches; the tree scrolls). EN, DE and PL ship. The Loadout dialog keeps its Ultimate picker (No Ultimate valid, one slot); a locked option names its tree price and prerequisite.

## Code map and tests

| Part | File |
|---|---|
| Catalog (data) | `scripts/progression/skill_trees/skill_tree_catalog.gd` |
| Rules, views, run snapshot | `scripts/progression/skill_trees/skill_tree_rules.gd`, `skill_tree_build.gd` |
| Profile section, migration | `scripts/progression/profiles/profile_skill_trees.gd`, `skill_tree_migration.gd` (via `ProfileData.skill_trees`, `ProfileCodec` schema 3) |
| Spending primitives | `scripts/progression/profiles/profile_economy.gd` (`spend_points`, `refund_points`) |
| Ultimate provenance | `scripts/ultimates/ultimate_rules.gd` (`is_retained`, `is_purchased`, `is_owned`) |
| Service | `scripts/progression/progression_service.gd` (`purchase_skill_node`, `respec_skill_tree`, `get_skill_tree_view`, `capture_run_build`, `skill_tree_block_reason`) |
| Stats | `scripts/upgrades/weapon_stats.gd`, `upgrade_state.gd`, `scripts/player/player.gd`, `scripts/run/mutation_state.gd`, `scripts/run/arena.gd` |
| Menu | `scripts/ui/menus/skill_tree_modal.gd`, `scripts/ui/menus/character_select.gd` |

Suites: `tests/regression/skill_trees.gd`, `tests/regression/skill_trees_gameplay.gd`, `tests/visual/skill_trees_visual.gd` (see `tests/README.md`).
