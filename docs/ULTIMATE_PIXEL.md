# Ultimate Pixel

This document covers how the six Ultimates are drawn: architecture, contracts and limits. Gameplay rules, tuning and unlocks are in [Ultimates](ULTIMATES.md). Native test commands are in `tests/README.md`.

## Architecture

- **Art.** `scripts/presentation/ultimate_pixel_art.gd` generates every cell in code. The cells are rasterized once per process into one shared, nearest-filtered atlas (103 cells) with six stepped family palettes. There is no PNG and no shader `TIME`. Every texel is fully opaque or fully transparent, and every painted edge carries the family's tinted outline. Each texel is 0.055 m. New cells are only ever appended, so existing cells keep their images and atlas rects.
- **Renderer.** `scripts/presentation/ultimate_pixel_fx.gd` (`UltimatePixelFx`) is one node per run with an equipped Ultimate. It is a child of the `UltimateController`, and a run without an Ultimate creates none.
  - Everything except the Titan blade and echoes and the Last Harvest afterimages goes through one `MultiMeshInstance3D`: one draw call, one shared quad and one shared alpha-scissor material.
  - Depth testing and depth writes stay on. Nothing is always-on-top, and no global shader or material rule is changed.
- **Presentation only.** The renderer never decides contact, damage, timing, caps or audio, and it plays no sound.

## Clock and lifecycle

- `advance(delta)` is the only clock. `UltimateController.advance` calls it once per playing physics step, so pause, level-up modals, results, travel and the secured finale freeze every frame.
- A long step shows the correct later frame or ends a flipbook; nothing is caught up.
- There is no tween, timer, `TIME` or RNG. Every "random" placement is a hash of a serial number.
- `_process` only copies positions and the camera basis into the buffer.
- Travel, the secured finale, a result, Restart and Title clear or free everything at once (`clear()`).

## Layers and budgets

| Layer | Contents | Bound |
| --- | --- | --- |
| Live | Rebuilt each step from the effect's real records: Sun shots, the Gravity Core, Dragon body fire, guard rims | `MAX_LIVE` 288 (32 burning bodies × 9 quads); extra items are refused and counted |
| Transient | One-shot flipbooks with per-kind budgets (`BUDGETS`) | `MAX_TRANSIENT` 160; a full kind evicts its oldest entry, which is only ever decoration |
| Ribbons | Last Harvest dash ribbons | 4 × 10 segments |
| Dragon shots | Live incendiary pellets | 48 × (1 head + 2 embers) |
| Total | | `MAX_INSTANCES` 632 |

Each written quad grows a local bounding box. The view is re-anchored on the player every sync, so there is never a huge always-visible box.

## Contracts per Ultimate

### Sun Lance

- Every lance in a volley starts at one muzzle point: eye + aim × `MUZZLE_FORWARD` (0.5 m), the same point as the muzzle flash.
- HEAD mode crops the quad and its UV from the tail side, so a shot is never drawn behind its real origin.

### Gravity Core

- A dark core, a hairline outline of the true radius, and dust motes on inward spirals, all stepped at 12 fps on the effect clock.

### Crossfire

- One hairline tracer per real straight leg of each pellet that struck something. A pellet that hit nothing is drawn only up to 12 m.
- Each impact cluster draws its wall-clipped crossing lines plus glints where they cross. A miss shows the same lines 12 m ahead, and they fizzle out.
- Tracers fade in 0.25 s and are capped at 72 live.

### Dragon Breath

- **Muzzle.** Per trigger: a white-hot wedge, a gold spark fan (9 streaks), embers and two smoke puffs.
- **Pellets.**
  - Every real incendiary pellet is drawn as a slim projectile at its live position. HEAD mode means it is never drawn behind its spawn point.
  - The bullet hides its own sphere, flame shell and particle trail (`bullet.gd hand_over_presentation`), so nothing is drawn twice.
  - Shot heads are written before any decorative ember, so under pressure the embers are dropped first.
- **Shot headroom.** This comes from the shipped data:
  - The shotgun can fire at most every 0.45 s (`minimum_interval`), and a pellet lives at most 13.5 / 32 = 0.422 s.
  - So at most one trigger's pellets are alive at once: 11, plus a Double Blast follow-up of 7 = 18 concurrent pellets.
  - A configured, non-legal payload beyond 48 pellets keeps its ordinary visible look (counted in `dragon_shots_refused`).
- **Body fire.** Every live burn is drawn engulfing its body's complete model:
  - **Tongues.** The core `FLAME` plus `BLAZE_TONGUES` (8) stepped `BLAZE` tongues, laid out by `blaze_slot()` / `blaze_tongue()` in the body's **screen silhouette**: its real capsule (radius and height from its definition) as seen by the live camera (`view_upright()`):
    - two foot tongues standing on the silhouette's lowest screen point;
    - two stacked tongues straddling each silhouette edge, from the flank to just above the head;
    - a compact crown: two tongues plus the core flame on the axis, sunk half a tongue into the head.
  - **Why screen space.** The gameplay camera is orthographic and tilted 55°, so an upright body shows only 0.574 of its height on screen while a camera-facing tongue shows its full size. The first layout used world lifts: tall detached "candles" floated above the head, the feet stayed bare, and the centred core flame covered the torso.
  - **Size.** The smallest tongue class whose two stacked edge tongues span the silhouette's edge: walkers S, tanks M, bosses L.
  - **Tone.** Primary burns are orange with deep-red tips; inherited burns are paler gold.
  - **Placement.** Each quad is shifted sideways along the camera's right axis and onto the plane that touches the capsule's camera side at its own lift (a shift along the view axis, so its screen position is unchanged). The core flame sits slightly in front of the crown tongues.
  - **What stays visible.** A torso window (±0.35 r, 50–74 % of the silhouette height) is never covered by any cell, so the model stays recognizable; walls and nearer bodies still occlude the fire.
  - **Cap.** 9 quads per body, 32 burns at most.
- **Death bursts.** Drawn in front of the snapshotted corpse capsule, plus embers on the real death radius.

### Titan Scythe

- One spectral blade on the real scythe head and at most 2 echoes.
- A cut arc plus four rings of connected stepped strokes fill the real swept band (`SWEEP_RINGS`). They are revealed as the blade passes and fade over 0.3 s.

### Last Harvest

- At most 4 shadow ribbons along the real dash path.
- At most 4 silhouettes of the player's actual body.
- A tight protective guard rim.

## Verification

- `tests/regression/ultimate_pixel.gd`: art, budgets and lifecycle.
- `tests/regression/g_revision1.gd`: the G revision 1 corrections, including body fire and shot capacity.
- `tests/visual/ultimate_pixel_visual.gd` and `tests/visual/g_revision1_visual.gd`: rendered pixel proofs at 1280x720 and 640x480.
