# Performance Warm-up (first Dune Abomination render preparation)

This document describes the architecture, coverage and limits of the run-entry render warm-up. Final, hardware-specific A/B results (first-use frame times, warm-up cost, pipeline counters) live in the coordinator release QA report for the shipped build, not here.

## Why

Profiling at baseline `5cef166` found process-local first-use stalls. When the real first boss was staged in three fresh Endless arenas in one process, the first arena showed:

- one 1205 ms frame at the boss's first WINDUP. The Surface pipeline counter went 37→38 and Specialization 10→12, with about 2.4 cores busy.
- about 199 ms around the spawn.

The two later arenas peaked below 20 ms. Natural 330 s runs had isolated gaps of 109–135 ms around early first use and boss spawns. That is evidence of first-use renderer work. It is **not** proof of a GPU/CPU root cause, of a specific engine bug, or of the earlier 11 s hitch or Jolt warning. This package does not address the 11 s hitch or Jolt.

Likely contributors visible in code (hypotheses, not measured):

- **Boss skin glow.** The boss skin is a `StandardMaterial3D` duplicated from `enemy.tscn`. Entering WINDUP turns on its telegraph glow (`enemy.gd _apply_base_emission`, `emission_enabled = true`), which is a different material shader variant. In the staged fixture nobody hit an enemy beforehand, so that variant was first needed at WINDUP.
- **Custom shaders.** The Abomination pixel lane is a custom ground `Shader`. The upright atlas records use another `Shader`.
- **Slam and pulse hazards.** Their pixel views use textured unshaded materials and billboard `Sprite3D`s.
- **Shader lifetime.** Godot frees a `BaseMaterial3D` feature-variant shader, and with it that shader's pipelines, when the **last** material using that feature key is freed. Without a lasting holder, a variant compiled once can be compiled again later.

## What changed (files)

| File | Change |
|---|---|
| `scripts/presentation/render_warmup.gd` (new, + `.uid`) | Bounded, presentation-only staging session and the process-lifetime cache |
| `scripts/ui/menus/run_loading.gd` (new, + `.uid`), `scenes/ui/menus/run_loading.tscn` (new) | The one run-entry loading phase: feedback, cancel, then the arena |
| `scripts/ui/menus/character_select.gd` | Play opens `run_loading.tscn` instead of the arena (`LOADING_PATH`); `ARENA_PATH` is kept |
| `scripts/enemies/enemy.gd` | `build_presentation_preview()`: the shipped `_configure_variant()` on an out-of-tree instance (preview configuration only; no tree traversal or node moves) |
| `scripts/enemies/dune_abomination.gd` | `preview_presentation_state(state)`: the shipped `_base_glow()` emission layer on such a shell (refused inside a tree) |
| `scripts/boss/boss_director.gd` | `build_arrival_marker_preview()`: the shipped `_build_marker()` on an unconfigured director (refused once configured) |
| `localization/en.po`, `de.po`, `pl.po` | `Preparing the dunes...` / `Die Dünen werden vorbereitet ...` / `Przygotowywanie wydm...` |
| `tests/regression/render_warmup.gd`, `tests/visual/render_warmup_visual.gd`, `tests/visual/render_warmup_compare.gd` (new, + `.uid`) | Coverage and the A/B harness (below) |
| `tests/README.md`, `docs/ARCHITECTURE.md`, `.gitignore` | Entry points, a short architecture note, and this document versioned |

Nothing else changed: no gameplay, combat, damage, proc, animation or tell timing, attack range or count, enemy cap, physics or job settings, graphics quality, VFX shape, Ultimate, reward, economy, Mastery, wallet, tree, Cure or Insight rule, loadout or shop.

## Lifecycle

Character Select Play opens `RunLoading`, which opens the arena once the warm-up reports `finished`. Back during preparation returns to Character Select. Restart from pause or the result screen reloads the arena directly, without the loading scene. A later Play in the same process passes through `RunLoading` as `REUSED` and stages nothing.

- **Hook.** `character_select.gd _play()` is the one production run entry. Restart reloads the arena directly, and the debug arena and test fixtures create arenas directly. None of these changed.
- **Outcomes** of `RenderWarmup.start(root)`. `finished(report)` is emitted exactly once, deferred.
  - `REUSED`: the cache key matches. Nothing is staged and no feedback is shown.
  - `UNSUPPORTED`: headless display or the dummy renderer. Nothing is staged and the run continues at once.
  - `PREPARED`: every state was staged and drawn. The cache is marked and the staged materials are retained.
  - `CANCELLED`: Back during preparation, or the loading scene leaving the tree. The staging is freed and the cache is left unmarked.
  - `TIMED_OUT`: more than 600 frames or 30 s of wall time. The run still starts, the cache stays unmarked, and the report keeps the cost.
  - `FAILED`: the boss data is missing. The run still starts.
- **Feedback.** The loading scene shows "Preparing the dunes..." and a Back prompt only while a real preparation runs. Title, intro and menu UX are otherwise unchanged. When preparation runs, its cost moves into this loading phase. The cost is reported (`RenderWarmup.last_report`), not hidden.
- **Cache (process lifetime, static).**
  - The key is: `CONTENT_VERSION`, rendering method, driver, adapter name, and the root viewport's MSAA, screen-space AA, TAA, debanding, HDR 2D and 3D scaling mode.
  - Another key (for example a changed AA setting) prepares again. `invalidate()` drops the cache, which is used only by tests.
  - A completed session retains every material it staged, including the boss skin in **both** emission layers. The staging also holds a no-glow copy, because the staged skin switches to the glow variant at WINDUP. Retaining keeps those shader variants, and their pipelines, alive for the process.
- **Exactly once.** The staging `SubViewport` and the out-of-tree boss shell are freed once, whether the session completes, is cancelled, times out, or its owner leaves the tree. A second `start()` is refused.

## Preparation coverage (what is staged)

This is all inside a dedicated `SubViewport` with its **own World3D**. It has an orthographic camera framed like the run camera, a copy of the shipped surface Sun, and the host viewport's AA, HDR and scaling settings. The Sun's properties are read from the `surface_area.tscn` PackedScene state; the area is never instanced. Each state is held until `RenderingServer.frame_post_draw` has fired at least twice after it was applied. The staging viewport's own render info (objects, primitives, draw calls) and the pipeline counter deltas are recorded per state.

| State | Real content (shipped builders) |
|---|---|
| `arrival` | BossDirector arrival marker: ring, growing disc, beam (unshaded alpha materials) |
| `emerge` | Boss body from `_configure_variant()` / `_build_body_visual()`: skin with no glow, bones, eyes, pustules, pixel ground shadow. `AbominationPixelFx` RISE chips |
| `windup_charge` | Skin with the WINDUP telegraph glow (`_base_glow`). Pixel lane in WARNING with progress (custom ground shader, the boss's real half width and lane length) |
| `windup_slam` | `HazardPixelView` for the boss's own `boss_slam` and two `boss_pulse` hazards in WARNING (plate, blinking rim, bulge column). These are sanitized copies, as `infectious_puddle.gd` makes them |
| `attack` | Skin in ATTACK glow. Lane COMMITTED. STOMP plus PUFF atlas records (MultiMesh with custom data). Slam and pulses ACTIVE (lava column, floor vents) |
| `recovery` | Skin in RECOVERY glow (same material variant as the telegraph glow, different colour). SINK chips (BURROW). Hazards FADING |

**Side effects: none by construction, and covered by tests.**

- The boss scene is instanced but **never enters a tree**: no `_ready()`, no spawn or emerge sound, no `randf()`, no physics body in any space, no `enemies` or `bosses` group in a live tree. Its physics nodes stay on the shell and are freed with it.
- **Split of responsibilities.** Preview configuration stays in `BaseEnemy` (`build_presentation_preview()` runs only `_configure_variant()` on the out-of-tree shell). The cold transfer lives in `RenderWarmup` (`_transfer_visuals()`, `_clear_transferred_owners()`): it moves the shell's visual children into the staging body, skips physics nodes, and clears owners that point outside the moved subtree. The generic actor source therefore keeps no child traversal.
- The hazard *views* are used, not hazard nodes, so there is no `hazards` group and no contact.
- The director preview is an unconfigured node: no schedule, player, music or RNG.
- Nothing plays audio, draws from any RNG, advances any clock, changes selections, settings or the profile, or grants anything.

## Limitations

- **Hardware-specific results.** Frame-time and pipeline effects depend on the renderer, driver and adapter. See the coordinator release QA report for measured A/B results.
- **Pipeline variants may still differ.** Pipelines are keyed by the render pass and specialization state. The staging copies the AA, HDR, scaling and Sun settings and uses no environment, like the arena. If a needed variant still differs from the run's root viewport, the A/B harness shows surface compilations during active play.
- **Only the first stage-1 Abomination** and its CHARGE and SLAM telegraphs are covered. Not covered: the escalated Abomination (Grave Quake, stage ≥ 2), the Thirsting Saint, the Gravebound Pursuer, specialist enemies, Ultimates, oasis and cistern content, HUD canvas work and other early-run first uses (for example the ~94 s and ~130 s natural gaps).
- **Generic emission variant.** Retaining the emission-enabled skin key also keeps the matching hit-flash variant of every enemy built from `enemy.tscn` alive. This is a plausible side benefit, but not claimed or measured.
- **Blocking compiles.** One blocking compile inside a single frame cannot be interrupted. Back takes effect on the next frame. The loading phase can therefore itself contain a long frame, which is the intended move of cost out of active play.
- **Uncovered run entries.** Runs started by tests, the debug arena or direct `change_scene_to_file(arena)` are not prepared unless they call the session.
- **Compatibility renderer.** The staging is the same, but the pipeline monitors report 0. Only frame times are meaningful there.
- **Process lifetime only.** The cache does not survive a restart of the game process. The engine's own on-disk shader and pipeline caches are not relied on.
- **Not addressed:** the old 11 s hitch, the Jolt job-capacity warning, AI and collision cost.

## Entry points

Run from the project root. Run a reimport first (`--import`), because new `.gd.uid` sidecars must be registered before `tests/regression/resource_paths.gd`.

```
# Headless lifecycle / entry / isolation / side effects
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/render_warmup.gd
# Real renderer: preparation reaches the renderer, live boss material identity, reuse, cancel, invalidation
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/render_warmup_visual.gd
<godot_console.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility --script res://tests/visual/render_warmup_visual.gd
# A/B first-use comparison: ONE FRESH PROCESS PER MODE, no --fixed-fps, no time scale, no PNG
<godot.exe> --path . --audio-driver Dummy --script res://tests/visual/render_warmup_compare.gd -- --mode=baseline --out=<abs folder>
<godot.exe> --path . --audio-driver Dummy --script res://tests/visual/render_warmup_compare.gd -- --mode=candidate --out=<abs folder>
```

Expected summary lines:

- `RENDER WARMUP checks=N failures=0 sections=5/5`
- `RENDER WARMUP VISUAL checks=N failures=0 sections=4/4`
- `RENDER WARMUP COMPARE mode=<m> case=<i> max_ms=.. spawn_gap_ms=.. windup_gap_ms=.. over50=.. surface_active=.. specialization_active=..`, plus `<out>/render-warmup-<mode>.json`.

The harness disables preparation **only** through its own `--mode=baseline` entry. Production has no switch. In candidate mode, the warm-up's wall time, frames, worst loading frame and pipeline deltas are recorded separately from the active gameplay rows.

**What to measure:**

1. Case 0, baseline against candidate: `windup_gap_ms`, `spawn_gap_ms`, `surface_active` and `specialization_active`. Cases 1–2 are the reuse control.
2. The candidate's warm-up cost (`warmup.wall_ms`, `loading_max_frame_ms`) on Forward+ D3D12, and on Compatibility if relevant.
3. Repeat each mode in at least three fresh processes. Single runs vary.
4. Optionally, natural 330 s runs entered through Character Select Play, to see whether any early or boss-spawn gaps change. Natural gaps not related to the boss are out of scope.

## Changed expectations elsewhere (risk)

- `tests/regression/core_regression.gd` and `tests/regression/progression_wiring.gd` call `CharacterSelect._play()` and expect the arena after 3–5 frames. Headless, the loading scene forwards at once (`UNSUPPORTED`), adding about one frame.
- Run with a real renderer in a process that has not prepared yet, they would wait for the preparation and could fail their frame budget.
