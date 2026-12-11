# Combat foundations

Permanent, versioned record of the combat architecture decisions. It has two strictly separated parts:

- **Part A — implemented (packages 4a and 4b).** What the code does today. Details and file links: [`ARCHITECTURE.md`](ARCHITECTURE.md), sections "Combat lifecycle and effect primitives (package 4a)" and "Enemy AI core (package 4b)", and [`ENEMY_AI_CORE.md`](ENEMY_AI_CORE.md).
- **Part B — PLANNED, NOT YET IMPLEMENTED.** Requirements the user has stated for later packages. The proposed extensions and shared abstractions in Part B were not implemented by 4a or 4b (except the first slice of B3, now in A5), do not change current gameplay and fix no concrete value; existing systems Part B mentions (for example Bleed, Burn, Immunity, `RunFlow`, `MeleeArc`) remain as they are today. Every number, reward and sequencing decision that is not written here is **undecided**. The order of the later packages is planned package by package with the user.

QA evidence for each package is published by the coordinator with its delivery; this document records architecture, not test results. Local working notes (not versioned, not a QA source): `docs/PACKAGE_4A_STATUS.md`, `docs/PACKAGE_4B_STATUS.md`.

---

## Part A — Implemented in package 4a

4a preserves normal gameplay, balance, timing, caps, art and audio while consolidating the lifecycle and fixing lifecycle edge cases (for example listener / callback cases that could previously re-classify a death or revive invalidated deferred work). It moved the existing death path, the Bloated death puddle and the Powder Mark explosion onto three small shared primitives. Trigger, target selection, gameplay effect and presentation remain separate steps.

### A1. One genuine death, frozen facts

- `DeathContext` (`scripts/combat/death_context.gd`, preloaded RefCounted, no global class): victim instance id (never a node), world position at the lethal hit, killing `DamageSource` kind, definition id. Frozen at creation; later writes are refused and counted.
- `Enemy.take_hit` creates exactly ONE on the lethal hit, after `death_cause` and BEFORE `_on_death`, `defeated` and `hazard_requested`. The `is_dead` guard makes it single under several hits per step, reentrant listener hits and any callback order.
- **The frozen facts are authoritative.** `CombatController.death_context_of(enemy, fallback_cause)` returns the genuine frozen context whenever one exists. A listener that moves the corpse or rewrites the legacy `Enemy.death_cause` cannot change the kill classification (direct weapon kill / Ultimate charge, player attribution / Coins), the procs (Soul Harvest, Bleeding Edge spread, Powder Mark), the drop point or the death hazard point. Only a hand-emitted `defeated` without a lethal hit (fixtures) falls back to a snapshot with the given legacy kind.
- Real death vs removal: distance cleanup, cap replacement, crowd thinning, travel clean-up and secured retirement are silent removals (no context, no `defeated`, no kill, no proc, no puddle, no explosion).
- The Arena keeps its own kill dedupe (`ProgressRun.record_kill`) for XP shards, drops, Coins, mastery, achievements and Ultimate charge, outside any queue. `death_procs_claimed` keeps procs single.
- `DamageSource` policies are unchanged; `DeathContext` predicates only delegate to them.

### A2. Bounded deferred effects, one queue per owner

- `DeferredEffectQueue` (`scripts/combat/deferred_effect_queue.gd`): bounded FIFO kernel; read-only copied entries; `push` refused at capacity or while closed; `drain(budget, handler, gate)`; `take_all()` for batch owners; `remove_where` / `any_where`; idempotent `clear` / `close` / `reopen`; `epoch()`.
- Callback boundaries: the handler AND the gate may clear, close or push. After either, the drain re-checks epoch / closed / emptiness before the next pop; a nested drain is refused; work pushed under a new epoch waits for the next drain; the entry being handled finishes (an effect already resolved is atomic).
- There is NO central queue. Owners: `PowderMarks` (32 queued explosions, at most 4 per PLAYING physics step, flow gate per explosion) and `HazardField` (16 requests per frame, one deferred end-of-frame batch). A flood of puddles can never take a blast slot.
- `HazardField` detached batch: a clear, close or kind eviction caused during the flush invalidates the rest of the batch; a reopen or a stale deferred flush never revives it. Per-kind and node caps and the end-of-frame / upgrade flush timing are unchanged.

### A3. Area target selection

- `EffectQueries.area_targets` / `within_flat_reach` (`scripts/combat/effect_queries.gd`): one bounded cylinder query with an explicit candidate bound, a body seen through several colliders counted once, source exclusion, alive / damageable / vertical-gap check, planar reach = radius + body radius (inclusive), one world line-of-sight ray per candidate. It selects only; the caller deals damage. Users: Powder Mark explosions; the puddle's circle contact test delegates its planar maths.

### A4. Deliberately unchanged in 4a

Body-contact infection, movement / steering / knockback / shove / pull, the Bloated spit (passes through enemies; no friendly fire), Jackal and boss charges, melee resolution (`CombatController.perform_melee` + `MeleeArc`; `melee_slash.gd` is VFX only), player HP, zombie HP and damage scaling, rewards, `DamageSource` kinds and policies, Dragon Breath's own death snapshot.

### A5. Shared enemy AI building blocks and the distance-holding Bloated (package 4b)

The first slice of B3, implemented and independently validated in package 4b. Full contract: [`ENEMY_AI_CORE.md`](ENEMY_AI_CORE.md).

- Three small, typed, actor-owned pure models in `scripts/enemies/ai/`: `EnemyAIContext` (facts as values / ids, written by the owner from real current facts), `RangeIntent` (APPROACH / HOLD / RETREAT with hysteresis, pressures, bounded cornered fallback) and `AttackPhase` (READY / WINDUP / COOLDOWN, fire as a one-time event, one advance per active step, idempotent end paths). This is the "local behaviour phases" layer of B1, kept separate from the actor lifecycle and from `RunFlow`. No universal FSM, no behaviour-tree interpreter.
- First user: the Bloated keeps its distance (decided start tuning: band 4.2..5.8 m, hysteresis 0.3 m) and bombards with the EXISTING telegraphed ballistic spit, whose data, timing, gates, budgets, flight and judge are unchanged. Movement reuses the inherited chase, the existing terrain steering (a retreat is steered as `KIND_AUTHORED` and, through the default-false hook `Enemy._terrain_observes_near_player`, may navigate scenery even next to the player), the crowd rest, knockback, shove and pull; one physical movement loop. A bound but closed / freed / non-PLAYING service stops every voluntary AI action and clock (physical impulses still apply); the spit's fire is a one-time event per windup.
- Deliberately unchanged in 4b: every other enemy and boss, contact infection, HP / damage scaling, stats, rewards, friendly fire, melee, flesh throw, charge tracking, blood art, map selection, the shipped 240 caps.

---

## Part B — PLANNED, NOT YET IMPLEMENTED

Everything below is a future requirement. **The proposed extensions and shared abstractions below were not implemented by 4a; existing systems they mention (e.g. the current Bleed, Burn and Immunity statuses, `RunFlow` phases, `MeleeArc`) remain as they are. No value is decided unless stated as "decided". Rewards / XP / drops for NEW enemy-to-enemy kills are undecided; the current reward rules are unchanged.** Implementing any of it is out of scope for 4a.

### B1. Status effects and the three lifecycle layers (planned)

- Infection, Bleed, Burn and Immunity become ORTHOGONAL status effects that can coexist on one actor, each with its own rules, instead of mutually exclusive states.
- Three separate layers that must not be merged into one state machine:
  1. **Actor lifecycle**: alive → dying → dead (the 4a `DeathContext` marks the dead transition).
  2. **Local behaviour phases** of one enemy (approach, windup, attack, recover, ...).
  3. **Global `RunFlow`** (PLAYING, UPGRADE, PAUSED, RESULT, ...).
- Movement reuses the existing terrain steering, crowd separation, knockback, body shove and Ultimate pull. No all-in-one FSM and no movement rewrite.

### B2. Weapon-dependent death presentation (planned)

- Example: zombies bursting into a mass of blood depending on the weapon that killed them.
- Two distinct concepts: a **visual variant** (same timing, different look) vs a **multi-stage death presentation** (several visual stages over time).
- Logical death, collision disable and rewards stay IMMEDIATE and happen ONCE (as in 4a); presentation runs afterwards and can never delay or repeat them.
- Requires a future extension: weapon / attack ids and tags FROZEN at the hit (in the `AttackContext` / `DeathContext` style). The current `DamageSource.PROJECTILE` cannot distinguish a pistol from a shotgun. The active weapon must NEVER be read later at death or presentation time.
- Presentation alone never grants new damage, procs, XP or rewards.

### B3. Shared enemy / boss AI building blocks (first slice implemented in 4b, rest planned)

- **Implemented (A5):** context / conditions, the distance intent and the attack phase clock, used by the Bloater, which now keeps distance / retreats and bombards with the EXISTING telegraphed ballistic poison spit.
- **Still planned:** adopting the building blocks for further regular enemies and bosses (no per-enemy copy of the same logic), plus any further actions or phases (e.g. RECOVER / ACTIVE strike phases, melee actions) — added only when a real attack needs them. Values undecided.

### B4. Base zombie attacks when blocked by other units (planned)

- Future melee attack for the base zombie, plus a telegraphed flesh throw used only after a SUSTAINED inability to advance that is CAUSED BY OTHER UNITS.
- Detection must compare intended vs actual movement and identify true crowd obstruction over time. It must NOT trigger from an attack windup, a pause, knockback, momentary crowding, or every wall contact.
- Bounded sensing, cooldowns and a run-wide attack budget. All values undecided.

### B5. Enemy-to-enemy influence and friendly fire (planned)

- Explicit, opt-in enemy-to-enemy effects: boss attacks and the Bloated's on-death poison may affect or kill other units.
- Current state (unchanged in 4a and 4b): the Bloated spit passes through enemies, and hazards judge only the player.
- Needs explicit team / target / effect rules and attribution for enemy and environment damage.
- Undecided: rewards, XP, drops, quest credit and mixed player contributions for such kills.
- Must never accidentally credit player procs, Ultimate charge or Coins.
- Bounded poison death chains: bounded events / generations, no runaway recursion.
- Before adding any new `DamageSource` kind, review the RANGE predicates (e.g. `is_player_attributed` is `PROJECTILE <= kind <= PASSIVE`), so a new enemy / environment kind is not silently player-attributed.

### B6. Charges: push vs damage, optional tracking (planned)

- Jackal charges push other units aside WITHOUT damage.
- Boss charges DAMAGE units in their actual path; extra knockback / damage values undecided.
- SOME boss charges may track the player DURING the rush. Per-attack configuration: tracking on/off, turn rate, tracking window, lock-in, and a `PushOnly` vs `Damage` policy.
- Hit detection must sweep the ACTUAL (possibly curved) movement; the telegraph and hit geometry must match.
- Do NOT enable homing on every existing charge.

### B7. Melee / contact, stats and meta (planned)

- A shared melee / contact resolver is planned for later (its place in the package order will be planned after 4a) and builds on the existing `MeleeArc`; `melee_slash.gd` stays VFX only.
- Infection only from attacks explicitly flagged as infecting is future behaviour; the old body-contact infection stays unchanged in 4a.
- Player HP and zombie 100 HP / damage scaling are to be reworked TOGETHER later.
- Other stats, character bonuses and Luck: brainstorm only.
- Boss / challenge chest Coins: planned, values undecided.
- A separate map selection AFTER Play: planned.
