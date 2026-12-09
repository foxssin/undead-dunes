# Unlockable Ultimates

This is a playable prototype. Tuning is provisional, not calibrated against player telemetry. The authoritative values and six stable IDs are in `scripts/ultimates/ultimate_catalog.gd`.

## Selection and input

Each character has two options and an always-valid **No Ultimate** choice. The separate slot consumes neither one of the five skills nor one of the three mutations. Character selection validates availability, and the Arena validates again before freezing the request for that run. Unlocking something never equips it automatically.

The `ultimate` action defaults to Q and the right stick press. Both slots are rebindable. Older saved bindings win collisions with these new defaults: the optional Ultimate action becomes unbound in that slot until the player chooses a binding. Mandatory actions cannot become unbound through a swap. HUD prompts follow device family and remapping.

## Charge and effects

One charge starts empty. It takes 90 active combat seconds, with 0.25 seconds of bonus credit per accepted regular direct weapon kill, capped at 30 seconds per cycle. Active combat means PLAYING, not secured, a living player and at least one living targetable enemy in the current area. There is no banking beyond one charge and no recharge while an effect or its lingering part is busy.

| Character | First option (Skill Tree, 6 points) | Second option (Skill Tree, 8 points) |
| --- | --- | --- |
| Gunslinger | Sun Lance: a 5 s steerable barrage of real shots (12 volleys/s x 5 lances, +-20 degrees, 90 m/s, 22 m), 2/3 D per shot, at most 40 D per target; independent of Split Shot | Gravity Core: one moving orb, bounded area ticks and pull (unchanged) |
| Scattergunner | Crossfire: for 10 s every pellet resolves at once without a weapon range and the aimed enemy is hit immediately; at the real impact six finite crossing lines (12 m long, wall clipped) hit up to 12 OTHER targets x 0.3 D per trigger; a miss shows the lines 12 m ahead and fizzles without damage | Dragon Breath: 3 primary ignitions per trigger, immediate spread to 2, once-only death burst to 3 (fresh targets first); secondary burns never spread |
| Desert Reaper | Titan Scythe: reach and model x2.5, arc x1.35, damage x1.25 | Last Harvest: nine aimed 8 m cutting dashes of 0.125 s (2 D per target and dash, up to 18 D on one target) with a Sand Step mutex and Ultimate-owned immunity for the whole sequence |

The playtest rework of 2026-12-07 (user-authorised) set the earlier values; see
`docs/ULTIMATE-PLAYTEST-REWORK-REPORT.md`. Paket F (2026-12-08, user-authorised)
revised Sun Lance, Crossfire and Last Harvest as shown above and replaced the
placeholder visuals of all six Ultimates with pixel art; every number, the
range definition, the caps, the audio events and the changed files are in
[Ultimate Pixel](ULTIMATE_PIXEL.md). The Sun Lance rate is a coordinator
prototype default, not user-calibrated balance.

Damage scale D is the whole normal trigger or swing budget at activation; for the shotgun it is the full volley, not one pellet. Effect damage is snapshotted. Derived Ultimate hits do not recursively trigger ordinary weapon death procs. A genuine Ultimate kill still uses the single accepted kill/XP/drop/achievement pipeline (and earns the ordinary kill Coin of a regular enemy), but does not recharge itself.

Titan Scythe resolves the ordinary part of a normal-shape hit first, then its amplified share as Ultimate damage. Targets reached only by its enlarged shape take Ultimate damage. Thus a kill that requires the amplification cannot masquerade as an ordinary weapon kill.

Last Harvest is the only Ultimate that grants protection (user-authorised playtest rework, superseding the earlier "no invulnerability" rule). It holds an owner-keyed Ultimate protection on the Player from activation, before the first movement, through every dash, aim gap and the final gap. Contacts and hazards, which all reach the player through `CombatController._try_contact_hit`, are refused and postponed while it is held. Completion and every cancellation release only that owner; Sand Step protection and RunState hit immunity are separate and untouched.

## Unlocks and persistence (Skill Trees, package 2a)

The 15-level character mastery (`MasteryRules`, mastery XP, run XP caps) is **removed**. Its stored XP was converted once into Coins and Skill Points and its legitimate Ultimate rights were materialized; see [Meta economy](META_ECONOMY.md).

**Both options are bought in the character's Skill Tree** ([Skill Trees](SKILL_TREES.md)): the first for 6 Skill Points after Weapon Damage rank 1, the second for 8 after Walking Speed rank 1. The P1 bridge (the first regular boss victory unlocked the first option for free) is **retired**: a boss victory still pays its +100 Coins / +2 Skill Points, still records the verified per-character boss evidence and still drives achievements and map progression, but grants no Ultimate.

Ownership has two provenances (`UltimateRules`):
- **Retained** (permanent, free, never refundable, untouched by a respec): a recorded generic `ultimate.<id>` grant, a right in the schema-1 migration receipt, or the schema-3 snapshot `skill_trees.retained`. When a schema-1 or schema-2 profile is loaded, every right that was legitimate under P1 (a grant record, a receipt right, or first-option boss / Survival evidence of that character, also when the bounded grant map was full) is snapshotted ONCE as retained ownership before the bridge disappears. A retained Ultimate is never sold again and grants no free prerequisite rank.
- **Purchased**: the tree node has rank 1. Purchases never write the generic grant map or the receipt, so a free respec removes paid-only ownership and refunds its paid cost; an equipped bought Ultimate then becomes No Ultimate (never another option).

`UltimateRules.evaluate()` grants nothing any more, so no Ultimate notice can appear twice. NONE, unknown, corrupt, cross-character and unowned requests resolve to NONE as before.

Reward provenance (`DamageSource.PROVENANCE_META`) is stamped at spawn: optional bosses, debug spawns and future summons are excluded from kill currency and from the qualified-time hit window (`DamageSource.is_excluded_target`, `is_reward_target`). The `UltimateCombatActivity` clock that fills the charge also measures the economy's qualified seconds (a recent direct hit AND recent real input, see [Meta economy](META_ECONOMY.md)).

The profile stores evidence sets and idempotent unlock grants; the economy and the skill trees live in their own typed sections (profile schema 3). Loadout preferences remain session-only, like character selection. Weapon Damage bought in the tree scales D exactly once, through the normal weapon damage rebuild (never a second Ultimate multiplier).

## Ownership and cleanup

`UltimateController` owns the frozen loadout, charge/activity models and one bounded effect. Arena owns flow transitions. Effects use injected context and the existing spatial queries, motion integration and SFX pool; pure models do not require autoloads during preload.

Pause and modal choices freeze effect time and charge. Travel cancels active effects without a refund while retaining already earned charge progress. Secured finale, result and scene replacement close or free the controller. No stale damage or audio queue is replayed.

Gravity Core offers velocity to the enemy's own next movement step. Each new step revokes unconsumed offers from the previous step, even if an actor did not move. Natural completion or cancellation also revokes outstanding offers, including targets replaced by the latest query. Elites receive reduced pull; bosses refuse displacement. Gravity Core ticks carry the kind `ULTIMATE_FIELD` (every `ULTIMATE` rule; no per-target hit flash or hit sound). Last Harvest releases its motion lock and owned trails at natural completion as well as cancellation.

Dragon Breath has at most 32 burn records and one bounded spread queue (24 entries, 4 resolved per step) shared by the immediate spread and the death burst. Each has its own once-only ledger. Death bursts hang off the Arena's accepted-kill pipeline (`UltimateController.on_kill_accepted`), so burn kills, kills by any other source and same-step lethal first hits all count, while removed or rejected deaths never burst. Inherited burns never spread again. During the window every trigger plays one `ultimate_dragon_shot` report instead of `shotgun_blast`, and its pellets are drawn as slim pixel incendiary projectiles (G revision 1; the old sphere / shell is hidden, never drawn twice). Both revert when the window ends. Crossfire resolves each trigger inside its own firing call and keeps nothing in flight: the trigger's pellets are held until its `trigger_fired` notice in the same call (`Player._fire_trigger_volley`); then one aim ray along the trigger's own aim (at most 8 sweeps) snapshots the aimed body and the real impact point before any damage; the held pellet nearest the aim (the centre pellet of every legal odd-count fan) flies first along that aim ray, so an unobstructed aimed body always takes one pellet even when every side pellet would strike flanking enemies; the other pellets then resolve normally (budget-neutral, PROJECTILE, no added shot); then one impact cluster follows (at most 18 line rays, 16 line-of-sight rays and one pass over the at most 240 live enemies). Its tracers are bounded decoration (72 live).

### G revision 1 (2026-12-09, user playtest corrections)

- Sun Lance: every lance of a volley starts at the one muzzle point (eye + aim x 0.5 m, the muzzle flash's point) and is drawn only along the part it has really travelled; the lance body and trail no longer hang 1.5 to 2.4 m behind each head through the player. Rate, fan, range, damage, 40 D cap and wall rules are unchanged.
- Crossfire: the supplemental volley is an impact cluster around the real aimed hit (tuning above; `line_angles` 0 / 90 / +-30 / +-60 degrees, `line_offsets` 0 / 0 / +-0.5 / +-0.9 m, `line_half_length` 6 m, `miss_distance` 12 m). The aimed body itself never takes cluster damage; a body touched by several lines is hit once. The screen edge plays no role.
- Crossfire guarantee: aiming at an unobstructed damageable enemy and pulling the trigger hits it in that call, even in a crowd (the aim carrier above); walls and nearer bodies on the aim stay the first obstruction. A pellet spawned outside a trigger (configured fixtures only) resolves at once as before.
- Dragon Breath: a golden spark fan joins the muzzle flash and the pellets are slim glowing projectiles with trailing embers. Burning enemies are engulfed over their complete model (user request): besides the core flame, eight stepped gold / orange tongues are laid out in the body's real on-screen silhouette (foot tongues on its lowest point, two stacked tongues along each edge, a compact crown with the core flame sunk into the head; sizes from the silhouette). A torso window stays free, so the body's middle stays visible and everything stays depth tested. Death bursts, ignition, spread, damage, durations and audio are unchanged. Legal builds keep at most 18 incendiary pellets alive (48 tracked slots).
- Titan Scythe: four rings of connected stepped strokes fill the real swept band during each swing (visual only; reach, arc, damage and timing unchanged, at most two blade echoes).
- Sound is unchanged. Immune phases skip due damage while the burn ages normally. Expired ticks never replay when an enemy becomes targetable again. No deferred burn can hold recharge busy indefinitely through immunity.

## Verification

See `tests/README.md` for native commands. Dedicated suites cover models, actual gameplay, six 240-actor load scenarios and rendered selection/HUD/effects. The load fixture separates ordinary-cadence weapon activity from an explicitly labelled 32-burn admission probe; the latter is boundary stress, not normal-run telemetry. Visual coverage includes 640x480 with five skills, three mutations and an equipped Ultimate. PCM validation includes all `ultimate_*` recipes.

Counts and images establish functional bounds and layout, not final balance or rendered FPS. The pixel presentation of the six Ultimates (one batched atlas view per equipped run) is described in [Ultimate Pixel](ULTIMATE_PIXEL.md); translations remain prototype text for later refinement.


## Loadout dialog

Character Select opens a separate dialog with M or controller Square/X. Its
option cards and the wallet column (global Coins, the character's Skill
Points) are documented in [Loadout dialog](LOADOUT_MASTERY_MODAL.md).
Existing Ultimate unlocks and the frozen run request keep their rules above.
