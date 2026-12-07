# Unlockable Ultimates

This is a playable prototype. Tuning is provisional, not calibrated against player telemetry. The authoritative values and six stable IDs are in `scripts/ultimates/ultimate_catalog.gd`.

## Selection and input

Each character has two options and an always-valid **No Ultimate** choice. The separate slot consumes neither one of the five skills nor one of the three mutations. Character selection validates availability, and the Arena validates again before freezing the request for that run. Unlocking something never equips it automatically.

The `ultimate` action defaults to Q and the right stick press. Both slots are rebindable. Older saved bindings win collisions with these new defaults: the optional Ultimate action becomes unbound in that slot until the player chooses a binding. Mandatory actions cannot become unbound through a swap. HUD prompts follow device family and remapping.

## Charge and effects

One charge starts empty. It takes 90 active combat seconds, with 0.25 seconds of bonus credit per accepted regular direct weapon kill, capped at 30 seconds per cycle. Active combat means PLAYING, not secured, a living player and at least one living targetable enemy in the current area. There is no banking beyond one charge and no recharge while an effect or its lingering part is busy.

| Character | Boss-victory option | Mastery option |
| --- | --- | --- |
| Gunslinger | Sun Lance: steerable beams; Split Shot divides their total budget | Gravity Core: one moving orb, bounded area ticks and pull |
| Scattergunner | Crossfire: one four-arm pattern per regular trigger | Dragon Breath: limited primary ignitions and one weaker spread generation |
| Desert Reaper | Titan Scythe: compositional reach, arc and damage modifier | Last Harvest: three aimed cutting dashes with a Sand Step mutex |

Damage scale D is the whole normal trigger or swing budget at activation; for the shotgun it is the full volley, not one pellet. Effect damage is snapshotted. Derived Ultimate hits do not recursively trigger ordinary weapon death procs. A genuine Ultimate kill still uses the single accepted kill/XP/drop/achievement pipeline, but does not recharge itself or earn direct-kill mastery XP.

Titan Scythe resolves the ordinary part of a normal-shape hit first, then its amplified share as Ultimate damage. Targets reached only by its enlarged shape take Ultimate damage. Thus a kill that requires the amplification cannot masquerade as an ordinary weapon kill. No Ultimate grants invulnerability.

## Mastery and persistence

There are exactly 15 derived mastery levels per character. Level 1 needs zero XP; level L needs `round(100 * (L - 1)^1.65)` total XP. The first option unlocks on a verified regular boss victory with that character; the second unlocks at level 5 (985 XP). Verified historical Survival victories count as character-specific boss evidence. Unattributed global boss totals do not.

Run XP is capped at 600 valid direct weapon kills, ten qualified combat minutes at 10 XP each, and three regular boss victories at 100 XP each. Lost runs keep earned XP. Qualified time is only the overlap of active time with the ten-second window after a qualifying direct weapon hit; long frames cannot over-credit the boundary.

`DamageSource.is_mastery_target` is shared by hit-time and kill classification. Optional boss and debug spawn owners mark actors with `mastery_excluded`; future summon owners must use that metadata or `summoned_enemies`. `debug_enemies` are excluded too. Such hits cannot refresh the qualified-time window.

The existing profile schema stores counters, evidence sets and idempotent unlock grants. Levels are derived. Runtime facts carry cumulative run XP; the service applies only its positive delta over the current run's watermark. Repeated facts, result reconciliation, Restart and Title cannot award it twice. Unknown fields, backups, profile reset and read-only recovery rules remain owned by the existing profile service. Loadout preferences remain session-only, like character selection. Skins and permanent mastery stat bonuses are separate work.

## Ownership and cleanup

`UltimateController` owns the frozen loadout, charge/activity models and one bounded effect. Arena owns flow transitions. Effects use injected context and the existing spatial queries, motion integration and SFX pool; pure models do not require autoloads during preload.

Pause and modal choices freeze effect time and charge. Travel cancels active effects without a refund while retaining already earned charge progress. Secured finale, result and scene replacement close or free the controller. No stale damage or audio queue is replayed.

Gravity Core offers velocity to the enemy's own next movement step. Each new step revokes unconsumed offers from the previous step, even if an actor did not move. Natural completion or cancellation also revokes outstanding offers, including targets replaced by the latest query. Elites receive reduced pull; bosses refuse displacement. Last Harvest releases its motion lock and owned trails at natural completion as well as cancellation.

Dragon Breath has at most 32 burn records and a bounded one-generation spread queue. Immune phases skip due damage while the burn ages normally. Expired ticks never replay when an enemy becomes targetable again. No deferred burn can hold recharge busy indefinitely through immunity.

## Verification

See `tests/README.md` for native commands. Dedicated suites cover models, actual gameplay, six 240-actor load scenarios and rendered selection/HUD/effects. The load fixture separates ordinary-cadence weapon activity from an explicitly labelled 32-burn admission probe; the latter is boundary stress, not normal-run telemetry. Visual coverage includes 640x480 with five skills, three mutations and an equipped Ultimate. PCM validation includes all `ultimate_*` recipes.

Counts and images establish functional bounds and layout, not final balance or rendered FPS. Current meshes and translations are prototype presentation for later art and playtest refinement.


## Loadout and Mastery dialog

Character Select now opens a separate dialog with M or controller Square/X.
Its fifteen-level reward carousel and artwork slots are documented in
[Loadout and Mastery modal](LOADOUT_MASTERY_MODAL.md). Stat rewards remain
undefined, so their switch is explicitly disabled/OFF. Existing Ultimate
unlocks, mastery XP and the frozen run request keep their rules above.
