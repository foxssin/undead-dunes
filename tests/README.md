# Tests

## Desert scenery and arena load

- Run `tests/regression/desert_scenery.gd` headless to check the original cactus sequence, all eight field rock footprints, and retirement at event sites. Use `tests/visual/field_rocks.gd` on a real renderer with `-- --out=<existing absolute directory>` for the shadow comparison.
- Run `tests/visual/arena_stress.gd` with `--disable-vsync --resolution 1280x720 -- --out=<absolute directory> 120 dense`. Pass the output directory first, then the population (60 to 240), followed by `dense`, `spread` or `mixed`. Omitting both optional arguments retains the 240-body dense test. The mixed test uses Runners and Scarabs in the surface arena. Use `tests/regression/scarab_challenge.gd` separately to test the Cistern director and pressure tiers.
- Compare runs of the same renderer and build type in isolation. Keep the physics clock real and the renderer uncapped. The sample covers at least 300 simulated ticks, with 50 scripted lethal hits and replacements. On slow machines a render may contain several ticks. Report the frame count and elapsed wall time alongside FPS and percentiles. A successful exit checks the workload, without imposing a performance threshold.
- The shipped export excludes tests. For release profiling use a disposable copy with a dedicated benchmark entry scene and isolated profile folders. The startup scene, autoloads, arena and game resources must remain available. Confirm `release=true` in the output and keep benchmark entry points out of distribution builds.

## Debug Arena

| Suite | Command | Declared section minima |
|---|---|---|
| `tests/regression/debug_arena_plus.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/debug_arena_plus.gd` | `DEBUG ARENA PLUS checks=N failures=M sections=12/12`: guard 6, refusals 11, layout 30, heroes 48, input 6, sites 10, catacombs 6, king 9, bosses 12, clock 6, restore 6, production 8 (+1 teardown SHA-256 check) |

The real fixture scene (`scenes/debug/debug_arena.tscn`) through `apply_selection`, `run_command`, its panel controls (OptionButtons, Reset fixture, Tools) and the real Pause menu. Its own clean lease keeps the Necropolis locked, so the guard proves that the fixture still starts it and never falls back to the Desert. The suite also covers: refusals with the fix; both maps x three modes x three characters x their Ultimates (charge, real activation, busy/not-ready refusals, reset, ability refresh); single-site spacing ownership with west/east reveals; the horde from a chosen side; controller-owned Necromancer spawns; the Catacombs descent, trial skip and real return; a chosen royal tomb, the quick King fight, enrage and kill; the Gravekeeper's enrage and loss; the Desert Pursuer; spawn rate/limit bounds; a clock jump stopped by the boss and continued; the Death March by clock; session restore on exit. Production: a normal earned arena has no hooks, every debug entry point refuses, and a locked Ultimate request stays NONE. Reimport first so `debug_fixture_options.gd.uid` and the suite's `.gd.uid` are registered.

## Necropolis (second starting world)

Design: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#necropolis). Reimport first (`--import`) so the new `.gd.uid` sidecars (`scripts/areas/necropolis_area.gd`, `tests/support/unready_world_fixture.gd` and the three suites) are registered for `regression/resource_paths.gd`. Same lease / SHA-256 / section / exit-code conventions as the suites below.

| Suite | Command | Declared section minima |
|---|---|---|
| `tests/regression/necropolis_layout.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/necropolis_layout.gd` | `NECROPOLIS LAYOUT checks=N failures=M sections=11/11`: contract 6, floor 5, walls 7, props 12, loops 9, physics 7, lighting 5, refusals 6, variation 8, controller 8, bounds 7 |
| `tests/regression/necropolis_run.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/necropolis_run.gd` | `NECROPOLIS RUN checks=N failures=M sections=11/11`: entry 9, world 17, physics 4, spawns 4, combat 2, boss 6, timed 7, survival15 18, retry 6, restart 6, desert 14 (+1 teardown SHA-256 check); every regular slot (Endless, Survive 5 Min finale, both midbosses, the regular finale) spawns the Gravekeeper, the Desert keeps the Dune Abomination; only the world's own sites (incl. the royal tombs) are bound in the Necropolis and none joins the Desert; the Necropolis optional event is the Forgotten King with its own reward profile, the Desert keeps the Saint's |
| `tests/regression/forgotten_king.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/forgotten_king.gd` | `FORGOTTEN KING checks=N failures=M sections=9/9`: model 16, isolation 9, progression 22, gates 10, awaken 19, fight 24, reward 14, result 7, strings 3 (+1 teardown SHA-256 check); the Necropolis Endless Insight quest on the earned map with Insight bought through the real service: the pure quest model (spacing, odds, guarantee, unique tombs, fades, retry), isolation (Insight 0, timed modes, Desert), three separate in-person tomb openings with guidance, the 90 s minimum spacing at Insight 3 while the shared 45 s gap frees other events, an ignored tomb fading, every sighting gate, the deliberate awakening, the seal and cracked tombs hidden for every fight and restored on each retry (after the victory only the tombs), blocked-spawn and removed-King retries, the real fight (visual, judgement wedge, seal corridor, fallback, wrath, waiting regular slot), ONE chest without milestone, music restore, death and Restart |
| `tests/regression/necropolis_encounters.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/necropolis_encounters.gd` | `NECROPOLIS ENCOUNTERS checks=N failures=M sections=12/12`: models 14, sites 14, sarcophagus 17, despawn 5, reward 7, window 17, altar 24, ward 5, march5 26, march15 9, desert 9, strings 3 (+1 teardown SHA-256 check); the Cursed Sarcophagus and Soul Altar (spacing, placement, guardian point with the player on the casket, the 85 s boss opening window before and after a boss, cap, reward safety, nonlethal payment, expiry) and the Death March in both timed modes on the earned Necropolis |
| `tests/regression/gravekeeper_boss.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/gravekeeper_boss.gd` | `GRAVEKEEPER BOSS checks=N failures=M sections=12/12`: data 16, visual 9, shovel 13, walls 4, portals 11, gates 14, enrage 10, relocation 6, cleanup 9, modes 8, progression 5, desert 5 (+1 teardown SHA-256 check); the real in-world Necropolis boss: data binding and fairness floors, the supplied visual (yaw 180, pivots, shadow), the locked shovel fan (warning harmless, one hit in front, never behind, never through a solid footprint), staged grave portals under recent positions, the ghost-gate wall (walkable gap, timed temporary denial, no collision, fallback), enrage at half health, relocation on open floor, cleanup on death and result, three modes with the win flow, Abomination Slayer never earned by the Gravekeeper, Desert unchanged |
| `tests/regression/necropolis_music_pcm.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/necropolis_music_pcm.gd` | `NECROPOLIS MUSIC PCM checks=N failures=M sections=6/6`: catalog 5, lengths 7, score 8, pcm 12, seam 6, stream 4 (no gameplay scene; renders `necropolis` and `gravekeeper` on the main thread, folds the unrolled mix to prove the seamless loop) |
| `tests/regression/necropolis_music.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/necropolis_music.gd` | `NECROPOLIS MUSIC checks=N failures=M sections=7/7`: world 8, pause 5, restart 3, result 4, timed 3, survival15 7, desert 6 (+1 teardown SHA-256 check); real arenas: world loop, Gravekeeper on every regular boss emergence, the optional Forgotten King on its own gravekeeper cue (independent of the regular cue), the hunter on its own, restore on the next PLAYING frame, no restore behind a result, Desert/Cistern unchanged |
| `tests/regression/necropolis_menu.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/necropolis_menu.gd` | `NECROPOLIS MENU checks=N failures=M sections=4/4`: locked 6, unlocked 5, play 6, mode 8 (+1 teardown SHA-256 check) |
| `tests/regression/necropolis_necromancer.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/necropolis_necromancer.gd` | `NECROPOLIS NECROMANCER checks=N failures=M sections=7/7`: data 20, gating 10, raise 24, caps 12, cancel 14, rewards 19, reset 10 (+1 teardown SHA-256 check) |
| `tests/regression/necropolis_demi_reaper.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/necropolis_demi_reaper.gd` | `NECROPOLIS DEMI REAPER checks=N failures=M sections=5/5`: data 20, gating 17, pressure 6, rewards 8, reset 7 (+1 teardown SHA-256 check) |
| `tests/regression/necropolis_demi_reaper_lunge.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/necropolis_demi_reaper_lunge.gd` | `NECROPOLIS DEMI REAPER LUNGE checks=N failures=M sections=7/7`: plant 9, sidestep 6, hit 6, wall 10, room 6, counter 12, natural 8 (+1 teardown SHA-256 check) |
| `tests/regression/necropolis_horde.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/necropolis_horde.gd` | `NECROPOLIS HORDE checks=N failures=M sections=6/6`: data 17, gating 11, timing 10, exclusivity 7, wave 30, reset 9 (+1 teardown SHA-256 check); needs the imported `procession_bell.wav` |
| `tests/regression/necropolis_horde_capacity.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/necropolis_horde_capacity.gd` | `NECROPOLIS HORDE CAPACITY checks=N failures=M sections=3/3`: capacity 21, placement 13, interruptions 12 (+1 teardown SHA-256 check) |

- **Demi-mutated Reaper** (real arena; both suites load the controller and enemy scripts only at run time and reach them through the Node boundary). Arrivals: the plan on the Necropolis only, 180 s of real time (a doubled pacing clock does not open it), at most three, `spawning_enabled`, arrival holds and the boss window, regular rewards, clear-up and Restart. Lunge (physics at 60 Hz): a 0.7 s plant with the exact pixel lane, a straight 4 m lunge, a 1 s recovery even after a miss, a side-step that is never hit, exactly one 35 HP hit with the immunity reopened every step, a thin WORLD wall and the real Necropolis wall clipping the lunge and lane, a pinned Reaper that never telegraphs, stagger / cancel / death mid-lunge, off-screen and full-slot gating, and the natural plant towards the player.

- **Layout** (scene only): the definition and `validate_area`; the single 96 x 86 paving floor; 92 inward-facing wall segments on the bounds; islands at x +-15 with matching 12 x 20 colliders, raised props at y 0.36, 48 exact solid footprints, 12 southern graves beside the roads, 20 gate beacons; a 0.5 m walkability grid (every free cell reachable from the start; central lane, outer roads, cross roads, star plaza and a ring around each island open); real ray queries (floor, walls, islands, open sight lines); twilight lighting; refusals (moved solid, phantom collider, walk-through floor prop, raised prop off its island, a portal, a wrong start marker); deterministic decor variation (own RNG, no collision change); the AreaController home override (its script is loaded by path at run time and driven through the Node boundary, because `area_controller.gd` names the GameAudio autoload and this suite compiles before autoloads exist); the AreaBounds footprint helpers.
- **Run** (real arena): locked / pinned-arena / unready-fixture refusals and the routed Endless, Survive 5 Min and Survive 15 Min entries; the world (bounded home area, start (0, 20), no travel / oasis / Desert Insight / surface encounters / hunter, the Forgotten King as the only optional boss, spawn mix, music, footprints); player-body physics; bounded arrivals off the solids and a safe rescue point; a Walker kill; a regular boss warning, emergence, kill and chest; the Survive 5 Min finale kill securing the victory; Survive 15 Min with both midbosses (one chest each), no win before 15:00 and the REGULAR finale (escalated stage-3 Abomination, never the hunter) whose genuine kill secures the victory with ONE `timed_finale:` chest and the `survival15` victory, never a hunter chest, fact, toast, HUD or result; a lost regular finale's retry and the visible `finale_unavailable` end; Restart into the Necropolis (also Survive 15 Min); the Desert regression incl. its Pursuer finale.
- **Menu** (real scenes): the locked card and its refusals, the live unlock (EN/DE/PL), Confirm → CharacterSelect → Play into the real arena, and Survive 15 Min: Ready card, the regular-finale goal, Play into the real Survive 15 Min arena (regular finale armed, objective without the Pursuer), the Desert's Pursuer goal unchanged.

Intentionally changed expectations elsewhere (the shipped Necropolis is now content-ready; every in-development negative case is kept with a genuinely unready fixture copy, `tests/support/unready_world_fixture.gd`):

| Suite | Changed expectation |
|---|---|
| `regression/map_selection_core.gd` | catalog: the Necropolis is ready, with its home area and no mode ban; policy: the `world_in_development` checks use the unready fixture, plus the shipped `world_locked` / accepted / `world_not_served` order and no mode refusal; model: no mode card state; service: the earned shipped Necropolis is startable (also with Survive 15 Min chosen) and the earned unready fixture stays in development; localization: the new messages |
| `regression/map_selection_menu.gd` | browse, necropolis, forged, arena and live lease the unready fixture catalog (assertions unchanged) |
| `regression/gravebound_pursuer_models.gd` | entry_policy: a locked shipped Necropolis is `world_locked`, an earned one starts; the readiness refusals use the fixture; catalog: the unready-default validation uses the fixture, the shipped Necropolis has content |
| `regression/gravebound_pursuer_progression.gd` | genuine / profiles: the earned Necropolis is ready and startable (every mode); menu and entry lease the unready fixture, plus a shipped summary check |
| `regression/reward_presentation_models.gd`, `regression/reward_presentation_unlocks.gd` "genuine", `visual/reward_presentation_visual.gd`, `visual/gravebound_pursuer_visual.gd` "necropolis" | the IN DEVELOPMENT notice / card captures are built from the unready fixture; the shipped Necropolis uses the plain world banner |
| `regression/progression_profiles.gd`, `regression/survival15_models.gd`, `regression/survival15_gameplay.gd` | the Necropolis is content-ready for every mode; the Grave Survivor text names "the finale boss" (any world's Survive 15 Min finale) |

## Starting-world selection (menu flow)

Design: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#menu-flow-and-starting-world-selection). Menu flow Title → MapSelection → CharacterSelect → RunLoading → Arena. Reimport first (`--import`) so the new `.gd.uid` sidecars (`scripts/ui/menus/map_selection.gd`, `scripts/ui/menus/map_selection_model.gd` and the three suites) are registered for `regression/resource_paths.gd`. Same lease / SHA-256 / section / exit-code conventions as the Gravebound Pursuer suites; every minimum is the section's full unconditional count.

| Suite | Command | Declared section minima |
|---|---|---|
| `tests/regression/map_selection_core.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/map_selection_core.gd` | `MAP SELECTION CORE checks=N failures=M sections=5/5`: catalog 10, policy 20, model 38, service 12, localization 5 (+1 teardown SHA-256 check; the Necropolis update adds checks above these minima) |
| `tests/regression/map_selection_menu.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/map_selection_menu.gd` | `MAP SELECTION MENU checks=N failures=M sections=11/11`: title 12, browse 18, confirm 18, necropolis 14, forged 41, repeat 19, arena 6, empty 9, live 17, devices 17, teardown 6 (+1 final SHA-256 check) |
| `tests/visual/map_selection_visual.gd` | `--path . --audio-driver Dummy --rendering-method forward_plus --script res://tests/visual/map_selection_visual.gd -- --out=<absolute folder OUTSIDE the project>`, again with `--rendering-method gl_compatibility` and another `--out` | `MAP SELECTION VISUAL captures=N checks=N failures=M sections=3/3` per renderer: layout 32, pixels 12, devices 6 (+1 teardown); 44 captures per renderer at native 640x480 and 1280x720. Headless prints UNSUPPORTED and fails |

Section contracts (each suite's header has the full list):

- **Core** (no menu scene). `catalog`: the shipped `starting_maps` are exactly Desert Dunes (ready, default) and Necropolis (registered, content-ready, the existing `hunter_becomes_hunted` rule, its hint, its home area, no mode ban); the in-development cases below use the unready fixture copy; the Sunken Cistern is neither listed nor locked; the catalog validates. `policy`: `RunEntryPolicy` order and reasons with real profiles (fresh and with the rule-derived unlock): `no_selection` (empty / invalid key, before a served arena), `unknown_world` (Cistern, forged; before a matching arena), `world_in_development` (locked, earned, with a debug bypass, before a mismatch), `world_locked` (a test-only ready locked world; only a lock is bypassable; before a mismatch), `world_not_served`, the isolated empty-catalog acceptance, `message_for`. `model`: `MapSelectionModel` entries (catalog order, duplicate / empty / malformed views skipped, startable only when view AND central answer agree, the policy's reason kept), the four card states, initial highlight and remembered notices (startable, unstartable, Cistern / forged / empty ids, nothing startable, empty catalog), status / notice sources, detail lines without duplicates. `service`: under a memory lease, every view key, `check_run_entry` == `RunEntryPolicy.check` for five ids, the earned-but-unready Necropolis, and queries that start no run, request no save and write nothing. `localization`: every new and reused message in en / de / pl, filled, placeholders kept; German and Polish really translated.
- **Menu** (real scenes, real keyboard / controller / mouse events). `title`: direct Title Play with a keyboard-chosen mode, the mode shown, two cards and no Cistern, Desert Dunes highlighted and focused, the prompt verbs, Escape back to the Title with Start focused and the mode kept. `browse`: keyboard / D-pad / Tab highlights, Necropolis details (hint, then the in-development reason), Confirm disabled and Down leading to Back, a mouse hover that does not move the highlight, a refused click with its visible reason, and a full snapshot (session world, mode, character, Ultimate requests, runs, saves, store writes, Coins, Skill Points, encoded profile, `CharacterBody3D` count, active run) unchanged by browsing and leaving. `confirm`: Enter → CharacterSelect with the read-only summary and the remembered character focused, Back → the world screen on the confirmed world, a mouse click on Confirm, pad Start → a real Desert Dunes run with its starting-map fact and the Title's mode, Title focus and mode restored afterwards. `necropolis`: locked and earned-but-unready (earned live while the screen is open), Confirm disabled, every confirm path refused with `world_in_development`, nothing committed, focus kept through the live update. `forged`: remembered Cistern / unknown / empty / Necropolis ids give a non-committed fallback highlight with a notice, the forged id is refused with the policy reason, only an explicit Confirm commits; CharacterSelect with a forged world keeps it, explains it at once and refuses Play. `repeat`: three activations → one transition with every action disabled and one CharacterSelect; a failed scene change restores the previous world, controls, focus and explains itself; a failed Back stays usable; a confirmed test world the arena does not serve passes Play but is refused at real Arena entry (`world_not_served`, no run, no actor, Title notice). `arena`: another served world and an earned unready selection refused directly at Arena entry. `empty`: no card, explanation, Back focused and working, Confirm refused as `unknown_world`. `live`: catalog swap to none and back while open (cards removed / rebuilt, highlight and focus restored), DE / PL / pseudo texts, focus and readiness kept, no clipped card label. `devices`: Xbox / PlayStation / Nintendo / Steam / generic and keyboard prompts, key repeat never confirms, 640x480 one-column D-pad navigation with scrolling and reachable controls, resize back to two columns. `teardown`: no callback of the freed screen remains on GameLocale, GameProgress, the root viewport or the SceneTree.
- **Visual** (real renderer; native windows; per size x locale): `ready-*` (keyboard), `locked-*` (refused Necropolis, Xbox), `remembered-*` (forged Cistern id, PlayStation) and `character-summary-*`; per size `pixels-*` (A/B: the focused card's fill is the focus colour and the other card's the normal colour, swapped when the focus moves; the refusal notice drawn in its warning colour; two consecutive frames byte-identical; the logical view mapped onto the PNG through `root.get_stretch_transform()`) and `prompts-<nintendo|steam|generic>-*`.

Intentionally changed expectations elsewhere (each place carries a comment; no unrelated assertion was relaxed):

| Suite | Changed expectation |
|---|---|
| `regression/core_regression.gd` | Title Play opens the world selection; the Desert Dunes are confirmed before CharacterSelect Play |
| `regression/progression_wiring.gd` "result" | the same extra Confirm step before the character selection |
| `regression/presentation_independent.gd` | controller A walks Title → world selection → CharacterSelect and B walks back through the world selection to the Title (both confirm conventions) |
| `validation/presentation_validation.gd` | Escape in CharacterSelect returns to the world selection; a second Escape returns to the Title |
| `regression/startup_intro.gd` | the scene opened by the Title's Start (keyboard, mouse, controller) is the world selection, whose Back returns to the Title; the Return-to-Title owner list names `map_selection.gd` `TITLE_PATH` instead of `character_select.gd` |
| `regression/gravebound_pursuer_progression.gd` "menu", `visual/gravebound_pursuer_visual.gd` "necropolis" | CharacterSelect shows the confirmed-world summary ("World: Desert Dunes"); the Necropolis unlock lines stay absent and the refusal label stays hidden in normal selection; menu minimum 22 → 28 for the six added summary checks |

## Actor presentation (replaceable actor looks: models, SpriteFrames, death art)

Design: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#actor-presentation). Reimport first (`--import`) so the new `.gd.uid` sidecars (`scripts/presentation/actors/*.gd` and the four suites) and the global classes `ActorAppearance`, `ActorDeathArt`, `ActorVisual`, `ActorAppearancePreview` are registered. Same lease / SHA-256 / section / exit-code conventions as the weapon death suites; every minimum is the section's full count.

| Suite | Command | Declared section minima |
|---|---|---|
| `tests/regression/actor_presentation_core.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/actor_presentation_core.gd` | `ACTOR PRESENTATION CORE ... sections=6/6`: catalog 42, audit 19, binding 31, rejection 6, preview 9, death_art 32 |
| `tests/regression/actor_presentation_gameplay.gd` | `--headless --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/regression/actor_presentation_gameplay.gd` | `ACTOR PRESENTATION GAMEPLAY ... sections=10/10`: defaults 22, swap 32, rejection 5, fallbacks 5, status 7, parity 7, poses 14, death 11, bounded 4, warmup 6 (+1 teardown) |
| `tests/regression/actor_default_visuals.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/actor_default_visuals.gd` | `ACTOR DEFAULT VISUALS ... sections=4/4`: stored 53, parity 36, preview 30, swap 17 (stored originals `scenes/actors/visuals/defaults/*_visual.tscn`: visual-only + source SHA-256 of the 11 enemy originals; runtime `build_presentation_preview()` parity per enemy and the player scene capsule / sprite; preview shows the real original; custom path separate) |
| `tests/visual/actor_presentation_visual.gd` | `--path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/visual/actor_presentation_visual.gd -- --out=<absolute folder OUTSIDE the project>`, again with `--rendering-method gl_compatibility` | `ACTOR PRESENTATION VISUAL ... sections=2/2` per renderer; minima summed over 1280x720 + 640x480: looks 14, feedback 12 (+1 teardown); 26 captures per renderer (per size: default, plain / model / sprite each with a `-hidden` companion, flash-before, flash, flash-faded, pause-a, pause-b, death). Headless prints UNSUPPORTED and fails |

Custom looks are applied by temporarily assigning an `ActorAppearance` to the cached shipped definition and restored per section (teardown asserts the originals). Effect on other suites: none with the shipped data (every default appearance keeps the built-in body; the one-argument weapon death admission, node names, materials and shared geometry are unchanged).

## Weapon looks (animated standard weapons, skin accent hook)

Design: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#weapon-looks-and-skin-accents). Reimport first (`--import`) so the global class `WeaponLook` and the new `.gd.uid` sidecars are registered. Same lease / SHA-256 / section / exit-code conventions as the actor presentation suites; every minimum is the section's full count.

| Suite | Command | Declared section minima |
|---|---|---|
| `tests/regression/weapon_looks.gd` | `--headless --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/regression/weapon_looks.gd` | `WEAPON LOOKS ... sections=11/11`: data 14, instances 2, weapons 10, aim 9, animation 7, scythe 4, titan 5, cover 12, overrides 6, accents 19, lifetime 3 (+1 teardown). The `cover` section prints `info:` lines (metal-grey pixel boxes near each Gunslinger hand texel) for visual calibration; it loads `gunslinger/preview.png` read-only with `Image.load_from_file` (an engine WARNING about export is expected, not an ERROR) |

Updated expectations in other suites (weapon looks are now the shipped default): `actor_presentation_gameplay.gd` defaults / swap, `ultimate_pixel.gd` preserved / lifecycle (Titan), `validation/presentation_validation.gd`, `visual/merge_sprite_check.gd`, `visual/ultimate_pixel_visual.gd`. Check counts of those sections are unchanged.

## Weapon death presentation (pistol burst + collapse, shotgun burst + fragments, scythe slash + split for ordinary base Walkers)

Design: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#weapon-dependent-death-presentation). Reimport first (`--import`) so every `.gd.uid` sidecar (`death_visual_hint.gd`, `weapon_death_art.gd`, `weapon_death_profiles.gd`, `weapon_death_fx.gd` and the three suites) is registered for `regression/resource_paths.gd`. Same lease / SHA-256 / section / exit-code conventions as the enemy-interaction and charge-tracking suites; Node production scripts are reached at runtime only (the core suite loads `weapon_death_fx.gd` with `load()`).

| Suite | Command | Declared section minima (each minimum is the section's FULL unconditional count) |
|---|---|---|
| `tests/regression/weapon_death_core.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/weapon_death_core.gd` | `WEAPON DEATH CORE checks=N failures=M sections=8/8`: hint 19, context 12, eligibility 35, request 18, profiles 12, motion 31, art 21, bounds 28 (expected total 176) |
| `tests/regression/weapon_death_gameplay.gd` | `--headless --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/regression/weapon_death_gameplay.gd` | `WEAPON DEATH GAMEPLAY checks=N failures=M sections=11/11`: pistol 18, shotgun 7, scythe 11, attribution 13, callbacks 12, boundary 14, credit 9, scope 27, lifecycle 21, removal 6, density240 12 (expected total 150 + 1 teardown SHA-256 check = 151) |
| `tests/visual/weapon_death_visual.gd` | `--path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/visual/weapon_death_visual.gd -- --out=<absolute folder OUTSIDE the project>`, again with `--rendering-method gl_compatibility` and another `--out` | `WEAPON DEATH VISUAL captures=N checks=N failures=M sections=7/7` per renderer; minima summed over 1280x720 + 640x480: pistol 44, shotgun 26, scythe 28, lifecycle 42, overlap 18, overflow 16, fallback 16 (expected 190 + 1 teardown checks, 52 PNGs: 28 REQUIRED poses + 24 A/B companions). Headless prints UNSUPPORTED and fails (a real renderer is required) |

Section contracts (each suite's header has the full list):

- **Core** (pure models; the renderer node without an arena). `hint`: `DeathVisualHint` frozen values, flat-unit / non-finite / vertical / huge-centre sanitizing, refused writes, the bullet and scythe factories, the legacy bridge refused, `matches()`. `context`: the trailing hint kept only for the killing kind, frozen, EXACT golden `describe()` / `describe_provenance()` keys, `describe_visual()`, freed source, the enemy-interaction assist and `derive_death_effect` kept. `eligibility`: positives pistol / shotgun / follow-up / scythe swing / Whirlwind; negatives for scope, missing context / killing hit / hint, kind and identity (flight, weapon, attack key) mismatches, enemy / anonymous / legacy projectile sources, unknown weapon keys, enemy melee, and EVERY indirect kind (NONE, both bleeds, impact, Powder blast, shrapnel, trail, Ultimate, burn, field, passive) with a FORGED same-kind pistol hint. `request`: value-only requests, scythe direction from the frozen swing centre (and both fallbacks), deterministic 31-bit seeds, `sanitize_request` on every malformed input. `profiles`: 32 / 256 / 12 / 1.0 s, read-only table, both bounds can saturate, deterministic noise, scope names, stable keys from the weapon resources (`saber` kept). `motion`: lifetime window, per-death quota, every drawn cell exists, the FADE window, purity, pistol recoil (bounded, flat, visual only) and heap, burst octants and shortness, sides, shotgun fragments land / stay / follow the shot, the second spray, scythe split / slash / cut-line streak, flat decals on the ground point, body depth ending near the ground, invalid inputs. `art`: one cached atlas, crisp alpha, FADE copies, Walker red, the stronger shotgun burst, DIRECTED bursts (never a centred filled disc), bright slash, distinct fragments, split halves, body / heap / bursting holes, mirrors, the shared nearest alpha-scissor shader, no external asset. `bounds`: quotas, oldest eviction by records and by pieces, peaks, lifetime retirement, the clock (zero / negative / NaN / INF / long step), the flow gate (PAUSED / UPGRADE / AREA_TRAVEL / secured / RESULT), close, invalid requests, accounting, no camera, one view node, teardown, no static leak.
- **Gameplay** (real arenas and real triggers). `pistol`: the frozen killing hit and the SAME bullet's hint, PISTOL admitted BEFORE `defeated` (a listener sees `is_dead`, collision bits 0 and the record live), golden keys, capsule hidden never squashed, one kill / proc / direct kill, record outlives the freed body, value-only records, pieces drawn by the real camera, retirement. `shotgun`: three pellets in contact, ONE admission from the lethal pellet. `scythe`: the legacy MELEE bridge kept, the swing's frozen hint, direction centre -> body, Soul Harvest once, a real Whirlwind kill BEHIND the player. `attribution`: non-lethal pistol then legacy NONE / real bleed tick / PASSIVE / ULTIMATE / ULTIMATE_BURN all fall back; zero / negative / NaN / refused offers never overwrite; the next lethal bullet decides with its own flight; a queued body refuses; a weapon swap mid-flight keeps PISTOL. `callbacks`: a hostile `defeated` listener (weapon swap, corpse moved 10 m, two re-hits, a replayed notice) -> one record at the frozen point; a freed substitute shooter (provenance staging); a freed victim; a nested lethal hit on another Walker. `boundary` (admission order): a real Walker in its NATURAL melee windup (its own AI, the run's EnemyMeleeService, the real warning sprite) is killed by a real pistol bullet, and a listener on the warning's real `visibility_changed` runs INSIDE the death's `_cancel_melee` (before `_on_death` / `defeated`). Positive: PISTOL is already admitted there (collision bits off, record live), one record survives. A clear there moves the epoch and removes the admitted record for good (no admission / revival afterwards). A normal Walker flipped elite there KEEPS its PISTOL effect; an elite flipped normal there stays the fallback (no offer, squash kept). Four kills / proc claims, every listener disconnected. Polling predicates in this suite hold instance IDs only (`until_dead`, `until_visual`, the freed / gone checks), never a node the real engine frees. `credit`: enemy-interaction assist / causal / pure-enemy poison kills keep their counters and fall back. `scope`: Runner, Tank, Bloated, Scarab, Jackal, Vulture, Scorpion, elite Walker, cure-carrier Walker, Dune Abomination, Thirsting Saint, Gravebound Pursuer never reach the renderer, with two PISTOL positive controls using the same accepted lethal transaction (a body that never becomes targetable is reported as `info:` and still checked for no admission). `lifecycle`: pause / upgrade freeze, no catch-up, a clear inside `defeated`, travel entry clears and AREA_TRAVEL refuses, a new kill after arrival, RESULT and SECURED clear + close, a death after RESULT refused, teardown. `removal`: distance cleanup, area clean-up, a fake `defeated`. `density240`: 6 x 40 real Walkers killed by four real swings in their spawn frame; 240 kills, 240 proc claims, 240 admissions, bounds held, oldest eviction, accounting, renderer CPU printed as information only (no FPS claim).
- **Visual** (real renderer; per size): `before`, `pistol-burst`, `pistol-collapse`, `shotgun-burst`, `shotgun-fragments`, `scythe-slash`, `scythe-split`, `settled-fade`, `pause-a` / `pause-b` (the REAL pause menu; the death is staged left of its centred panel), `clear`, `overlap-near-player`, `overflow` (40 real deaths in one frame, 32 drawn), `fallback-runner`, plus `-hidden` / `-subject-hidden` A/B companions. Proofs: MultiMesh read-back decoded to atlas cells, uncovered texels (enemy capsules, the player's billboard and OTHER effect texels excluded exactly along the camera ray) sampled at their native pixel (`root.get_stretch_transform()`, mapping asserted per PNG) with >= 70 % colour matches and >= 12 samples; A/B with only the effect hidden (>= 75 % of the proved pixels change); subject A/B for the live Walker and the out-of-scope Runner's ORIGINAL squash; pause-a == pause-b at every effect texel and the effect still drawn under the menu dim; clear absence (<= 10 % of former texels keep their colour); overlap: heap texels really behind the player's billboard and >= 95 % of the player's opaque sprite texels (>= 20 required) unchanged by the effect (never concealed; no priority / opacity change). Those texels come from the CURRENT SpriteFrames frame: its underlying atlas image is copied and decompressed FIRST, then the frame region is extracted at its margin offset (`AtlasTexture.get_image()` would blit from the still-compressed atlas and fail). The suite changes no texture resource, import setting or art.

Effect on other suites: a Walker killed by a REAL player bullet / pellet / scythe swing shows the weapon pieces instead of the white squash (same 0.08 s removal timing); fixture kills through `take_attributed_hit` / `take_hit` keep the squash. Judge stills that include real-trigger Walker kills (e.g. Ultimates / Crossfire, character skill expansion, gunslinger sequence) with that in mind.

## Charge Tracking (limited early charge / lunge tracking, swept impacts, escalated slam orbit, Cistern Scarab flanker)

Design: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#charge-tracking). Expected totals if every case runs: core 206 checks, gameplay 373 checks, visual 291 checks and 54 captures per renderer. The `density` / `density240` wall times are CPU-only measurements, not a frame-time or FPS guarantee.

| Suite | Command | Declared section minima |
|---|---|---|
| `tests/regression/charge_tracking_core.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/charge_tracking_core.gd` | `CHARGE TRACKING CORE ... sections=15/15`: defaults 10, sanitize 14, profiles 16, window 14, cumulative 10, frozen 8, geometry 12, ledger 11, gates 10, fan 8, retirement 12, escalation 10, orbit 27, flank 14, coordination 14 |
| `tests/regression/charge_tracking_gameplay.gd` | `--headless --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/regression/charge_tracking_gameplay.gd` | `CHARGE TRACKING GAMEPLAY ... sections=15/15`: jackal 22, contact 16, shove 12, scarab 18, bosses 22, rewards 12, lifecycle 16, density 10, retirement 10, density240 26, escalated 30, orbit 58, cistern 20, coordination 12, accent 18 |
| `tests/visual/charge_tracking_visual.gd` | `--path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/visual/charge_tracking_visual.gd -- --out=<absolute folder OUTSIDE the project>`, again with `--rendering-method gl_compatibility` and another `--out` | `CHARGE TRACKING VISUAL captures=N ... sections=6/6` per renderer; minima summed over 1280x720 + 640x480: scarab 40, jackal 24, bosses 20, impacts 14, orbit 22, cistern 44. Headless prints UNSUPPORTED and fails (a real renderer is required) |

Section contracts are listed in each suite's header. Highlights:

- **Core** (pure models, no arena). `ledger` / `retirement`: ChargeImpacts ATTACK EPOCHS (begin / close / begin(same) stays closed, an older id never replaces a newer running ledger, a second retired epoch stays closed, later ids open fresh; a seven-step begin / close sequence end to end) and the bounds (ledger >= the 240 live cap; SAME-STEP: 256 candidate slots = 256 rays = 256 admissions per step; NEGATIVE: no pending queue exists, the compatibility drain of an open attack pays and ledgers nothing). `escalation`: the shipped 50 % / 60 deg/s / 30 deg profile and the 30 deg/s / 1.5 s (45 deg) orbit, disabled script defaults, sanitizing, exactly 30 deg at 30 / 60 / 120 Hz, the shared charge and `boss_pulse` data untouched. `orbit`: HazardOrbit angle function, swept-arc positives vs a static footprint and one-step tunnelling negatives, the missing-request retirement guards (live-column `FakeOrbitColumn` doubles: only missing requests retire, `requested` kept, idempotent, late columns counted as live, the complete orbit retires nothing), registry, the OrbitSweepView cover superset. `flank`: FlankRole values, only the Scarab carries it (bare 6.5 kept), FlankHeading smoothing / jitter / retain-then-look / abrupt 180 deg turn / invalid input, the tie-break alternation, the route modes. `coordination`: FlankHeading SIDE COORDINATION fed through its ONE actor interface (`flank_sample()`) by a plain test double: thresholds / sanitizing, an actual occupant keeps its side, 8 vs 2 occupants send four newcomers to the other side (and the reverse after the occupants are pruned), a batch into a newly empty side balances (immediate reservations), tie-break without imbalance, the 1 s hold, the OWN reservation excluded (exactly one switch where including it would give two), the 0.5 s period, no oscillation over 10 s, committed / occupant bodies never re-decided (positive control once uncommitted), gone / freed / released pruning with immediate loads, the 240 bound, reset, no clock on a zero / invalid delta, stable serials, the actor's own override.
- **Gameplay** (real composed arena, real director spawns bound to the run). `contact` / `scarab` park unrelated bystander Walkers through the public `AttackPhase.prime_cooldown` (`passive_bystander`) so the accepted hit and the melee slot count measure the subject alone; `shove` / `bosses` check from the test's OWN geometry that a later segment of the SAME attack that sweeps an admitted unit again leaves its HP and shove count unchanged, and that a genuinely LATER attack acts once more. `density`: never more rays than candidates per step, no refusal, nothing carried over. `retirement`: real Jackal / boss owners (stale begin and stale impact calls refused, later genuine charges work). `density240`: the REAL authored 240 cap (1 boss + 219 stacked on the path, all exactly 100 HP once; 20 beside it, 0 HP) at 60 and 30 Hz; SAME-STEP: one step debits more than 32 targets, a per-step oracle (bodies with physics off) requires every Walker a step strictly reached to be debited IN that step and no debit outside its own step's segment, no budget refusal, nothing carried over; ESCAPE control: 237 stacked + a mover and a stayer further along the same path, the still unjudged mover leaves for a point 7 m behind the origin when the stack is first debited and never loses HP nor enters the ledger (NEGATIVE), the stayer and the stack lose exactly 100 HP (POSITIVE); bounded work, wall time printed. `escalated`: real stage-2 regular boss, the side-step happens only after the real sprint began, exactly 30 deg towards it at 30 / 60 / 120 Hz, locked at 6.5 m; normal 18 deg control; stage-1, non-regular and Saint gates. `orbit`: real escalated slams (fixed in WARNING, 45 deg in 1.5 s ACTIVE, fixed radius, planted boss, frozen FADING, CW / CCW alternation, pause, freed source), swept positives (Tank, player 30 HP once) vs already-swept-footprint and WORLD-wall negatives, a later slam's new ledger, eviction without a lock, the static stage-1 control; three queue-capacity cases (0 / 16 / 13 same-frame `boss_pulse` fillers in the REAL 16-entry queue: 6 / 0 / 2 registered columns) prove that only missing requests retire, exactly at the ONE grace expiry, that live columns keep the boss planted, that nothing lands late and that a natural later attack follows. `cistern`: bare 6.5 vs the trial's own binding hook (7.2, alternating sides, Runners untouched), both-side flanking to the rear at 30 / 60 / 120 Hz with a straight Runner control and rear-half bite starts, abrupt 180 deg turn, pause, knockback, a real-wall direct fallback, one shared heading update per frame for 200 actors. `coordination` (the REAL Cistern after real travel, trial isolated by its per-run `wave_plan` control, player disarmed and still on a -Z heading): one population pass per active frame on the heading's frames; 10 real stationary Scarabs (physics off) keep their side and count 8 / 2 occupants; four newcomers 11 m ahead all take the less occupied side and really walk round it; no switch / flip a second later; a real death releases at once; freed bodies leave the registry; the reversed occupancy reverses the choice; pause runs no pass; a COMMITTED front bite (walking speed held at 0, the suite's `spawn()` control) keeps its side through windup / strike / recovery under a fresh 7 vs 0 imbalance and switches exactly once right after it (positive control); travelling out resets the registry. `accent` (player disarmed): the profile gate; the real Scarab bite shows its ground sector in the windup and on EVERY active sample and never an accent, keeps its cue, slot and ONE judge (no cancel, no failed show, counted `accents_suppressed`); a stale accent forced visible on its slot is hidden by the next striking show while the strike goes on and ends normally; a `visibility_changed` listener that cancels the attack during that hide leaves no slot / visible part; REPLACEMENT: a listener of that hide that cancels the Scarab AND starts a parked Walker's genuine windup in the SAME slot (public cooldown and retry cleared, its real start path) leaves the stale Scarab show refused and released while the Walker keeps slot, windup and visible sector with exactly the position, texture and tone recorded at callback exit; Walker (in the very slot the Scarab used), Runner and Tank still show their own accent art; no leak, the 12-part pool unchanged.
- **Visual**: per window size the Scarab pre / lunge / locked bite / recovery, the `scarab-bite-sector` (open hit window: the ground sector is the ONLY visible part; hiding only the sector changes its projected box) and `walker-strike-accent` (positive control: the same measurement sees the Walker's accent; after the Walker's natural committed windup the disarmed player sidesteps by REAL held `move_right` input so the player's model never depth-occludes the accent), Jackal telegraph fan / turning / locked / curved travel, Abomination and Saint fans, shove, wall stop, presentation clear, death, escalated orbit warning / turn / late active / fading, and the Cistern front / swarm (open escape lane) / rear-closing stills in the real Cistern area (real travel, the trial isolated by its per-run `wave_plan` control, the player walking by held simulated input; `cistern-rear-closing` first separates the cohort at full walk speed so the closing is measured from OUTSIDE bite range). Fan and footprint positives judge distributed DRAWN outline cells rebuilt from the views' own CPU cover models (`ChargeFanView.cell_covered`, `OrbitSweepView.cell_covered`) and require >= 6 judged outside samples. Slot-hidden difference proofs for every fan and orbit footprint (draws its reachable boundary, nothing beyond it; cleared fans leave no pixel); logical-to-native mapping (`root.get_stretch_transform()`) asserted per PNG.

Fixture rules (also listed in the suites' headers):
- Visual fan / footprint proofs: each drawn outline cell is classified with the shaders' 4-neighbour rule and judged on the pixels whose centres lie inside its projected 0.1 m footprint (never wider); it changes when at least half of its stable pixels change; MIN_JUDGED 6, >= 60 %, the A / hidden / restored-B difference, HUD exclusion and the 0.8 m outside negatives.
- Visual `cistern`: a well-spaced 24-Scarab FRONT cohort bound through `_bind_spawn_role` starts entirely ahead; `cistern-swarm` requires both bound groups >= 6 of 12 on their OWN flanks while the moving player's forward lane is open, then a real advance >= 3 m through it in 0.75 s; `cistern-rear-closing` separates the cohort at full walk speed first (all behind, mean >= 7.5 m, nearest >= 4.5 m, none committed; bounded 180 steps, a miss FAILS), then walks slowly (>= 3 of each group within 4.5 m behind, trailing mean distance down >= 1 m, the walk >= 3 m inside the east wall). The move input is released on every exit and at teardown. Nothing is teleported.
- Strict warnings: `FlankHeadingScript.bearing_of` / `route_target` are called as the STATIC functions they are; unused parameters carry the `_` prefix; no shadowing locals; typed declarations over the runtime `Node` boundary. No warning is suppressed.

Suites that stage an ESCALATED Abomination slam see orbiting outer columns and a longer planted ATTACK (Phase 2 only); stage-1 slams are static.

Related contract in other suites: `enemy_melee_gameplay.gd` `profiles` expects NO Scarab strike accent (plus the ground sector on every ACTIVE sample); Walker / Runner / Tank require the accent. `tests/visual/enemy_melee_visual.gd` follows the same contract: its `ACCENTLESS` list (`["scarab"]`, mirroring the service's `ACCENTLESS_PROFILES` gate) makes `_profile` check, at both window sizes and on both renderers, that the Scarab's ACTIVE ground sector is visible and really drawn (A/B pixel proof) while the pincer accent is hidden and hiding it changes zero pixels in the box where it would be drawn. Walker / Runner / Tank keep the mandatory "bright sector + strike accent" check and the accent A/B pixel proof.

## Enemy Interactions (opted-in enemy fields damage normal units; causal / assist / none reward routes)

Design: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#enemy-interactions).

| Suite | Command | Expected summary line (section minima) |
|---|---|---|
| `tests/regression/enemy_interactions_core.gd` | `--headless --path . --audio-driver Dummy --script res://tests/regression/enemy_interactions_core.gd` | `ENEMY INTERACTIONS CORE checks=183 failures=0 sections=6/6` (minima rules 26, budget 30, route 24, context 10, freeze 34, clock 7) |
| `tests/regression/enemy_interactions_gameplay.gd` | `--headless --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/regression/enemy_interactions_gameplay.gd` | `ENEMY INTERACTIONS GAMEPLAY checks=258 failures=0 sections=7/7` (minima gates 20, exposure 14, bosses 24, chain 16, rewards 20, assist 14, budgets 14) |
| `tests/visual/enemy_interactions_visual.gd` | `--path . --audio-driver Dummy --fixed-fps 60 --script res://tests/visual/enemy_interactions_visual.gd [-- --out=<folder>]`, again with `--rendering-method gl_compatibility` | `ENEMY INTERACTIONS VISUAL captures=12 checks=131 failures=0 sections=3/3` per renderer (6 scenes x 2 window sizes) (captures=0 headless; minima poison 28, boss 16, chain 22) |

The core suite's `freeze` section uses TEST-ONLY runtime producer stubs for the freezing decisions only; every reward, damage and death assertion runs through the real arena in the gameplay suite. Other suites whose fixtures leave a Bloated puddle or a boss ground field overlapping LIVING normal units may observe enemy damage.

Section contracts (each suite's header has the full list):
- **Core `rules`**: the `EnemyEffectRules` EXPOSURE RECORD helpers the service uses (a confirmation credits only its own step; at most one delta per step; outside observations end the membership; no backpay; invalid deltas, the cap and malformed records rejected), the known-record helpers (a known non-member is credited in the step it is inside again; index 2 written only by a full paged confirmation; outside / capped / invalid / never-confirmed records never credited), the member pre-filter on 18 record / step cases, the observation-slot generation mechanics, and step timelines against an independent inside-step oracle (stationary 25 HP/s whether the sweep reaches the target every step or every 8th step, the paged cap, the one-step short-exit adversary, a real exit / re-entry, the initial-discovery lag).
- **Gameplay `exposure`**: 64 and 240 real stationary Walkers in ONE real Bloated puddle each lose exactly 100 HP over the ACTIVE time (member pass never truncated); a short-exit control (a mover 4 cm in / 4 cm out for ONE step after each confirmation: no outside step credited, every inside step credited, damage within 25 HP/s of the inside time +- one quantum); a MOVING-SIGHT control run with 2 and with 1 occluded step after each confirmation (a real thin WORLD-layer wall; the test's own three-height physics rays classify every step: no occluded credit or damage, every clear step credited, full rate once the wall is removed); a SHARED-SIGHT control (PART 1: the real service methods with real Walkers, a real Bloated context, a real wall and a test-only `enemy.gd` subclass whose `_play_hit_feedback` hook moves the target or raises / removes a wall inside a REAL damage call, after which exactly one NEW ray is cast and agrees with a fresh physics ray; PART 2: 120 real PLAYING steps with two co-centred puddles and one other centre: no credit through the wall, every clear step credited by both co-centred puddles, at least 60 identical rays shared, no slot overflow); a co-centred 48-Walker density control (exactly 200 HP per Walker, 100 per puddle).
- **Gameplay `rewards` / `bosses` / `budgets`**: the enemy-owned MELEE (no Soul Harvest, bleed spread or Powder Mark blast; claim consumed once) and PLAYER MELEE (all three) proc controls on a marked, bleeding victim; genuine self refusal vs different-source receiver immunity (`enemy_effects_refused`); only live survivors after a reentrant clear, exactly one death. Helpers `health` / `alive` take an untyped argument so a freed instance is answered instead of raising a script error; the proc-boundary fixture reaches the combat controller through a `Node`-typed local (a `CombatController` annotation in a SceneTree main script would compile it before the `GameAudio` autoload exists).
- **Visual**: logical viewport coordinates (canvas_items / expand stretch: 1280 x 960 logical for a 640 x 480 window) are converted to the captured image's physical pixels for every sample and readability radius, with three controls per capture (uniform mapping, a flat synthetic frame never passes, one white pixel at the converted field centre is sampled); threshold > 0.04.
- Printed CPU timings of the density cases are service measurements only, not full-frame or FPS guarantees.

Diagnostics snapshot keys asserted by the suites: `sight_checks`, `sight_rays_cast`, `sight_rays_shared`, `observations_made`, `observations_reused`, `observation_damage_resets`, `observation_overflows`, `observation_slots`, `member_sight_rays`, `member_sight_blocked`, `known_checks`, `known_reentries`, `known_reentry_steps`, `known_freed_skips`.

Lower-rate tolerances used by the exposure controls: exposure >= inside (clear) time; dealt >= inside (clear) time x 25 HP/s - one quantum - 0.02; index 2 changes <= real sweeps + 2; after the wall is removed >= 60 steps x 25 HP/s - one quantum.

## Character Base Stats (three character profiles, Vitality / Armour / Fortune nodes, armour mitigation, relative Luck)

Design: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#character-base-stats). Reimport first (`--import`) so the `.gd.uid` sidecars (`scripts/characters/luck_roll.gd`, `scripts/ui/menus/character_stat_text.gd` and the three suites) are registered. Randomness is deterministic: probe / duplicate copies of each channel's own stream decide the expected roll; there is no rate assertion.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/base_stats_core.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/regression/base_stats_gameplay.gd
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/visual/base_stats_visual.gd -- --out=<absolute folder>
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --rendering-method gl_compatibility --script res://tests/visual/base_stats_visual.gd -- --out=<other absolute folder>
```

| Suite | Sections (minimum checks = full count) | Expected summary |
|---|---|---|
| `regression/base_stats_core.gd` | profiles 32, catalog 45, rules 38, snapshot 42, runstate 38, luck 34, texts 17 (+1 teardown) | `BASE STATS CORE checks=247 failures=0 sections=7/7` |
| `regression/base_stats_gameplay.gd` | spawn 39, lifecycle 21, damage 27, economy 25 (+1 teardown) | `BASE STATS GAMEPLAY checks=113 failures=0 sections=4/4` |
| `visual/base_stats_visual.gd` (per renderer) | selection 153, tree 171 (3 sizes x EN/DE/PL; per scenario 3 selection captures keyboard / Xbox / PlayStation + 3 tree captures) (+1 teardown) | `BASE STATS VISUAL captures=54 checks=325 failures=0 sections=2/2` (Forward+ and Compatibility) |

**PO controls (`texts` section).** Every character-stat source message must be an EXACT msgid of `en.po`, `de.po` and `pl.po` (3 checks), found by a real gettext PO parse: adjacent double-quoted literals are joined, only backslash, double quote and `\n` / `\t` / `\r` are unescaped, an apostrophe stays literal (`String.c_escape()` would write `\'` and never match), and only whole msgids match (no prefix / substring, no msgstr text, no obsolete `#~` entry). Five parser controls on a fixed CRLF fixture prove this. Positive: a canonical apostrophe msgid is found; escaped quotes / backslashes decode exactly; a wrapped msgid joins its continuation lines. Negative: an absent message, a mere prefix, msgstr text and an obsolete entry are not msgids; malformed literals (unterminated, dangling escape) yield nothing (exactly 4 valid ids). The remaining 9 `texts` checks cover the EN / DE / PL stat lines (base vs effective, locale decimal commas, relative Luck tooltip). `regression/skill_trees.gd` uses the same parser: its `catalog` minimum is the full 78 (one check per source message + 5 PO-parser controls).

**Content-aware card fitting.** Character Selection cards are sized to their wrapped content at the current width, never below the 310 px scene floor, and return to the floor when text gets shorter. Passes are coalesced and bounded per frame, and they never move focus or run during teardown (see [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#character-base-stats)).

Cross-suite expectations that depend on the base stats (marked with a contract comment in each suite):
- **Tree size 56 SP / 9 nodes / 4 branches:** `skill_trees` (catalog, service view; 287 checks), `skill_tree_purchase_modal` (Reaper graph 9 nodes; Warden Blades "50.0 damage per hit" in the x100 unit; 238 checks), `passive_loadouts`, `scrap_guardians`, `sentinel_revolvers_transactions`, `visual/skill_trees_visual`, `visual/skill_tree_purchase_visual` (9 nodes, 5 connectors). The core shape (`nodes_for` 5 / `tree_cost` 32) and the passive part (38 SP) stay asserted exactly.
- **Gunslinger Luck in real-arena stream fixtures:** `coin_rewards_gameplay.force_roll`, `health_damage_gameplay.force_medkit` and its Coin probe, `visual/coin_rewards_visual.force_hit`, `visual/health_damage_visual.position_stream` predict with the channel's own `roll_hits(rng, â€¦, luck)` (one `randf` at the Gunslinger's +10 %, the integer draw at luck 0 for the Coin's whole 5 %; the medkit's fractional 0.5 % is always one `randf`). The positioned outcome (hit / miss) and every count stay deterministic.

## Health and Damage (player HP, the x100 enemy-health unit, explicit hostile profiles, medkits, Mend Wounds)

Design: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#player-health-and-damage). Coverage includes the one-judgement-per-flight rule for BOTH hostile pools: each flight generation has ONE judge offer that `current_player_attack()` claims atomically before the model; a reentrant listener that clears the immunity gets no second hit, and the post-judge release never touches a newer flight a callback launched into the same slot. The player dies only at actual zero HP (a 0.0001 HP remainder is alive). Reimport first (`--import`) so the `.gd.uid` sidecars (`scripts/combat/health_scale.gd`, `scripts/medkits/*.gd`, `tests/fixtures/explicit_attack_source.gd` and the three suites) are registered. Lease / SHA-256 / exit-code conventions are as in the Coin suites. Every section minimum equals its full number of checks. Randomness is deterministic: a probe copy of the run's own medkit stream positions the next hit or miss, with no Monte Carlo assertion.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/health_damage_core.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/enemy_player_damage.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/regression/health_damage_gameplay.gd
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/visual/health_damage_visual.gd -- --out=<absolute folder>
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --rendering-method gl_compatibility --script res://tests/visual/health_damage_visual.gd -- --out=<other absolute folder>
```

| Suite | Sections (minimum checks = full count) | Expected summary |
|---|---|---|
| `regression/health_damage_core.gd` | vitality 44, heal 14, immunity 11, snapshot 19, scale 63, profiles 42, medkit 29, oasis 15, texts 14 | `HEALTH DAMAGE CORE checks=252 failures=0 sections=9/9` |
| `regression/enemy_player_damage.gd` (headless, no gameplay scene) | profiles 35, preserved 17, frozen 12, actual 77, lethal 22 (+1 teardown) | `ENEMY PLAYER DAMAGE checks=164 failures=0 sections=5/5` |
| `regression/health_damage_gameplay.gd` | profiles 53, contact 25, rules 60, flow 21, medkit 21, oasis 6 (+1 teardown) | `HEALTH DAMAGE GAMEPLAY checks=187 failures=0 sections=6/6` (canonical `--fixed-fps 60`) |
| `visual/health_damage_visual.gd` (per renderer) | mapping 12, medkit 39, states 57, hud 69 (3 window sizes: 1280x720, 640x480, 1920x1080; per size 4/13/19/23) (+1 teardown) | `HEALTH DAMAGE VISUAL captures=24 checks=178 failures=0 sections=4/4` (Forward+ and Compatibility) |
| `regression/medkit_balance.gd` (headless; `--fixed-fps 60`) | rate 18, lifetime 36, controller 23, arena 6 (+1 teardown) | `MEDKIT BALANCE checks=84 failures=0 sections=4/4` |

**Medkit balance.** `medkit_balance.gd` pins the 0.5 % float drop rate (0.55 % at the Gunslinger's Luck, 0.7 % at the current 40 % maximum; one `randf()`, never truncated; whole-number overrides 0 / 2 / 100 keep the legacy integer draw; the Coin roll unchanged), the 4-kit area cap with slots released on expiry, the exact 29.75 / 30 s lifetime boundaries in every area, and the slow blink (0.5 s drawn / 0.5 s hidden in the last 5 s) on the real controller's kit and shadow MultiMeshes. It also checks the freeze in PAUSED / UPGRADE / AREA_TRAVEL / RESULT and in a paused real Arena. Changed expectations elsewhere: `health_damage_core` (shipped 0.5 %, four kits per area, two fractional-roll checks: medkit minimum 27 -> 29), `health_damage_gameplay` (0.5 %, 4-kit cap, longer bounded `force_medkit` search), `base_stats_core` (0.5 / 0.55 / 0.7 % chances, `roll_fraction` wrappers, the 40 % maximum: luck minimum 29 -> 34), `base_stats_gameplay` (Luck-only medkit window [0.00501, 0.0055), 4-kit cap), `visual/health_damage_visual.position_stream` (float percent through `LuckRoll.roll_fraction`, longer bounded search).

The visual suite maps every projected point and HUD rect through ONE viewport â†’ capture-image mapping (`root.get_visible_rect()` â†’ capture size). On Windows, a 640x480 window may report a 1280x960 visible rect; the mapping is calibrated with known-inside and known-outside camera probes. Every capture (8 per size, 24 per renderer) must be exactly its window size; a 1920x1080 window that cannot settle fails its window and capture-size checks rather than skipping them. A headless run prints UNSUPPORTED and fails.

Cross-suite expectations that depend on player health and the x100 unit (marked with a contract comment in each suite):
- **x100 unit:** absolute enemy health and player damage expectations are base points x 100 in `character_balance`, `character_skill_audio`, `character_skill_expansion`, `mutation_pool`, `mutation_shards`, `scarab_challenge`, `scrap_guardians_gameplay`, `sentinel_revolvers(_gameplay)`, `specialist_enemies`, `timed_survival_events`, `ultimate_playtest_rework`, `upgrade_readability`, `warden_blades`, `gravebound_pursuer_models/_gameplay`, `abomination_escalation_gameplay`, `gunslinger_balance`, `combat_lifecycle`, `death_effects_gameplay`, `ultimates_gameplay`, `validation/presentation_validation` and `visual/death_effects_visual`. Overkill values are scaled too, so negative controls keep their strength. Hit, tick and death counts equal the base-point design.
- **Attack profiles:** `enemy_melee_core` / `enemy_melee_gameplay` name each melee profile's `hp_damage` / `infects`. The Scarab bite (15 HP, no infection) keeps the carried Cure. `enemy_player_damage` pins every ordinary enemy profile (Walker melee 25 / flesh throw 15, Runner 20, Tank 45, Scarab 15, Bloated spit and death poison 15, Jackal 35, Demi-mutated Reaper 35, Vulture / Scorpion 30) from the data through the frozen context to the debit at 0 % and 10 % armour, with and without a Cure, the two second immunity and hits-to-kill; the same values are expected by `health_damage_core` / `_gameplay`, `charge_tracking_core` / `_gameplay`, `base_stats_gameplay` (10 % armour: 40.5 / 13.5 / 22.5; the graze and lethal Scarab boundaries start at 14 / 13.5 HP), `projectile_foundation`, `necropolis_demi_reaper_lunge` and `visual/health_damage_visual` (pulse 30 + poison 15 + kit 25: 70 -> 55 -> 80 / 100). The `enemy_melee_gameplay` `infected` section's infection producer is a real Walker.
- **Body contact / player judge:** never-bound actors and plain bodies are harmless (`enemy_melee_core`, `enemy_melee_gameplay`, `zombie_flesh_throw_core`, `ultimate_pixel`). Judge-level probes use `tests/fixtures/explicit_attack_source.gd` (`oasis_pool`, `ultimate_pixel`, `ultimate_playtest_rework`).
- **infects=false:** a damaging non-infecting flight or strike is a real hit. The "refused" fixtures in `enemy_melee_gameplay` / `zombie_flesh_throw_gameplay` use the no-op profile (0 HP, no infection).
- **Boss hazards:** the Grave Quake (`abomination_escalation_gameplay`) and the Grave Cleave (`gravebound_pursuer_gameplay`) do not infect and keep the carried Cure.
- **Oasis catalog:** `mend_wounds` is appended: 13 option ids, 7 instant options, filtered out at full health (`oasis_pool`, `resonance_item_pickups`, `upgrade_readability`, `oasis_pool_visual`, `upgrade_readability_visual`).
- **Composition:** 17 controllers in Endless and 18 in Timed (`arena_composition`, `timed_survival_events`; the MedkitDropController after the Coins).
- **Further x100 / explicit-profile values:** `character_balance` (Heavy Impact 50/75/100, Extra Pellets 3 impact 160), `character_skill_expansion` (shard 75, previews "60.0" / "75.0" / "75,0"), `ultimates_gameplay` (D 100 / 500, lethal burn tick 500 on the 100 HP Walker), `ultimate_playtest_rework` (forced external killing blows 9999900 on 180000 HP Tanks), `projectile_foundation` (the positive ENEMY/infects/interceptable flight uses an explicit authored 15 HP `bloated_spit` profile; `SpitAttack.new()` stays neutral), `sentinel_revolvers_gameplay` (50 / 25 / tick 50 / Walker 50 HP left / Warden 100/3), `warden_blades_gameplay` (cut 50, Walker 50 HP left, rank II exactly 100/3), `oasis_pool` (Mend Wounds positive draw coverage from a WOUNDED fixture with full-HP no-Mend and seed parity; Desert Hunter preview "100.0 -> 125.0" with `LocText.format_number(v, 1, 2)`) and `scarab_challenge` (volley budget 500/600/700/800). `oasis_pool_visual` includes the wounded SET_C (`cards-c-*`).

## Coin Rewards (physical Coin pickups, boss chest Coins, the SECURED reward window)

Contract: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#coin-rewards). Expected totals: core 148 checks, gameplay 121 checks, visual 67 checks and 8 captures per renderer; the combat-targeting suites and their frozen golden oracles (15 movement + 94 lifecycle) must stay at 0 failures. Reimport first (`--import`) so the `.gd.uid` sidecars (`scripts/coins/coin_art.gd`, `coin_drop_model.gd`, `coin_drop_controller.gd` and the three suites) are registered for `regression/resource_paths.gd`. Lease / SHA-256 / section-minimum / exit-code conventions as the combat-targeting suites; each section minimum equals its full number of checks, so a gated scenario can never pass short. Randomness is deterministic: a probe copy of the run's own Coin stream positions the next hit or miss (no Monte Carlo assertion).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/coin_rewards_core.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/coin_rewards_gameplay.gd
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/visual/coin_rewards_visual.gd -- --out=<absolute folder>
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --rendering-method gl_compatibility --script res://tests/visual/coin_rewards_visual.gd -- --out=<other absolute folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/coin_rewards_core.gd` (headless) | rules 20, rng 13, ledger 32, entitlement 32, service 35, chest 15. No automatic Coins (points unchanged), inert `coin_seconds`, fixed claim amounts, invalid sources / amounts, wallet ceiling, receipt shares, unchanged Cistern claim; independent salted stream, exactly one draw per roll, refusals draw nothing; `CoinDropModel` merge / floors / 128 cap aggregation at the target's position / 8 areas / erase-first / radii / no expiry / step bound / closed ledger; `ProgressRun` entitlements, forged keys, one-shot serials, the reward window, a refusing sink; `GameProgress` leases: forged / foreign / stale / closed / tainted pay 0, window closes at begin_run and lease boundaries, accepted-pending-save, save failure retry, read-only; chest claims (Coins-only chests, merges keep identities, handed out once) | `COIN REWARDS CORE checks=N failures=M sections=K/6` |
| `regression/coin_rewards_gameplay.gd` (headless) | pipeline 20, collect 10, lifecycle 21, bosses 19, secured 42, cistern 8. Real arenas: the frozen death point, miss, exact merge, XP shard unchanged, unattributed / stamps / spawn mutations / anonymous identity / replay / removal / tainted never roll; no magnet / expiry, floors, 1.9 vs 1.5 m, re-entrant listener, Resonance 7 m; PAUSED, UPGRADE, AREA_TRAVEL freeze, foreign areas, RESULT, Restart, Title; a real Endless boss chest pays 100 once (reveal, receipt, legend), unattributed boss owes nothing, the Endless hunter's chest; Survive 5 and Survive 15 finales: result committed once at the finale frame, ground Coin + finale chest credited in the reward window and shown on the result screen, RESULT and Restart close it; a genuine Cistern clear pays exactly 100 + 2 | `COIN REWARDS GAMEPLAY checks=N failures=M sections=K/6` |
| `visual/coin_rewards_visual.gd` (**real renderer required**; headless prints `UNSUPPORTED` and fails) | readability 30, batches 16, labels 12, collect 8 (+1 teardown) = 67 checks per renderer (readability includes two viewport-to-capture calibration checks per window size, one positive, one negative). 1280x720 and 640x480 per renderer: three value tiers made by genuine kills, every Coin on screen in capture-image coordinates (`viewport_to_image`, no clamping), >= 1 capture pixel per art pixel, nearest / alpha-scissor / unshaded materials, A/B proof with gold pixels; one MultiMesh per tier + one shadow batch, no node per Coin; the boss chest label names its owed 100 Coins, reveal cards only for credited Coins; collected Coins leave their batch. `manifest.json` | `COIN REWARDS VISUAL captures=N checks=N failures=M sections=K/4` |

Intentionally changed expectations of Coin Rewards (each place carries a `CHANGED CONTRACT (Coin Rewards)` comment; Skill Point, save, Cistern, input, renderer and combat assertions are unchanged). These follow the user-approved Coin contract (no automatic kill / time / boss Coins, Skill Point units unchanged, Coins only from collected pickups and verified chest claims); no section minimum, threshold or tolerance was lowered and no check was skipped:

| Suite | Changed expectation |
|---|---|
| `regression/meta_economy.gd` | kill / time / boss Coin expectations are 0 (points unchanged); the 59 s case checks an inert legacy remainder; the global-sum and saturated-telemetry checks use verified Coin claims; settlement idempotence is asserted on the units; the service run earns units, no Coins |
| `regression/meta_economy_gameplay.gd` | each eligible family ROLLS once and pays no automatic Coin; ineligible deaths do not roll; the boss owes its 100 in its chest (no Coins at the kill); the input / lifecycle checks use the kill units and the collected Coins |
| `regression/ultimates_models.gd` | `COINS_PER_*` constants replaced by `COIN_DROP_PERCENT` / `COIN_DROP_VALUE` / `BOSS_CHEST_COINS`; previews and replays expect 0 Coins with unchanged points |
| `regression/ultimates_gameplay.gd` | the wallet equals the collected pickups (no kill / time Coins) |
| `visual/meta_economy_visual.gd` | the lost run's readout is +0 on 57,400 (formerly +7 / 57,407) |
| `regression/combat_targeting_core.gd` | `RewardEligibility` is live in the Arena ONLY for `coin_drop_eligible` (one `decide(` call; no other answer, including `coin_credit`, is wired; still not in the combat controller). The `sources` section now runs 14 checks (its minimum stays 13); suite total `checks=223 failures=0 sections=7/7` |
| `regression/arena_composition.gd`, `regression/timed_survival_events.gd` | one more controller (`CoinDropController`, right after the gland); current totals in the composition note below |

Arena composition: the current total is 17 controllers in Endless and 18 in Timed (see "Health and Damage"). The changed-expectation notes in other sections name only the controller each feature adds and where it sits in the order; `arena_composition` and `timed_survival_events` assert the full current list.

## Combat Targeting and Provenance (target policy, frozen hit / death provenance, reward eligibility, bounded chains)

Contract and boundaries: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#combat-targeting-and-provenance). Reimport first (`--import`) so the `.gd.uid` sidecars (`combat_team.gd`, `target_policy.gd`, `hit_provenance.gd`, `reward_eligibility.gd`, `chain_ledger.gd` and the two suites) are registered for `regression/resource_paths.gd`. The core suite is pure: it takes no lease and touches no autoload state. The gameplay suite follows the enemy-melee / flesh-throw lease, SHA-256, section and exit-code conventions, and it loads production Node scripts at runtime only. There is no visual suite (the feature adds no art). Coin Rewards deliberately changed one `sources` check of `combat_targeting_core.gd` (see the Coin Rewards table above).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/combat_targeting_core.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/combat_targeting_gameplay.gd
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/combat_targeting_core.gd` (headless, pure) | teams 12, policy 32, provenance 38, context 25, reward 42, chain 60, sources 13 (14 checks run since Coin Rewards; minimum unchanged). `CombatTeam` vocabularies and their explicit mapping. `TargetPolicy` has frozen compatibility defaults (no friendly fire, no self damage); same-team permission is opt-in and self is explicit; PUSH / DAMAGE / STATUS are separate; unknown values fail closed. `HitProvenance` is frozen and value-only, with explicit UNKNOWN keys and weapon keys taken from the resource. The legacy bridge uses an explicit kind list. Derivation never mutates and carries the instigator only on request. `AttackContext` / `DeathContext` keep their EXACT golden `describe()` keys. `RewardEligibility` covers player, legacy, enemy, environment, assist, causal chain, pure enemy chain, boss targeting and spawn exclusions; Coins are never credited; an unknown reward identity (PLAYER team, id 0) fails closed. `ChainLedger` covers the 4 / 32 / 256 start tuning, invalid configs, every bound, duplicates, retire / clear / close / open epochs, retirement saturation (never evicted, never resurrected, repeated stale work refused), stale work, nested `begin_step` and the pause rule. Sources: DamageSource is unchanged and the new models are pure; since Coin Rewards the Arena reads exactly ONE `RewardEligibility` answer live, `coin_drop_eligible` (one `decide(` call), every other answer (XP, credit, procs, charge, `coin_credit`) stays unwired, the combat controller never reads the policy and no live chain mechanic uses the ledger | `COMBAT TARGETING CORE checks=N failures=M sections=K/7` |
| `regression/combat_targeting_gameplay.gd` (headless) | projectile 21, freed 9, rejected 22, unattributed 15, nested 18, removal 12, rewards 18. Real arenas and director spawns. A real `Player._perform_attack` bullet kills a Walker: the ONE frozen `DeathContext` holds the shooter id, `pistol`, `primary_shot`, the trigger id and the flight root, already inside `defeated`. The live pipeline is unchanged and agrees with the model, and the snapshot survives freeing the victim. A temporary substitute shooter (not the original Player) freed in flight is still named. Bad damage, ENEMY / null / legacy / unknown provenances, dead and buried-Scorpion targets never record. A nonlethal player hit followed by an unattributed / legacy MELEE kill never inherits. A runtime reentry subclass covers nested transactions and corpse listeners. A queued body refuses even a lethal provenance offer (no damage, last hit unchanged, no death / notice / kill), and travel clean-up is no death. Corpses are only read before the next await. Debug exclusion vs live; an explicit test-only causal chain from a real Bloated death through a `ChainLedger` and an opt-in policy; the default enemy policy still refuses; a pure enemy chain earns nothing | `COMBAT TARGETING GAMEPLAY checks=N failures=M sections=K/7` |

## Zombie Flesh Throw (the Walker's lob on a real unit jam)

Contract, start tuning, budgets and the unit-vs-world rules: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#walker-flesh-throw). Coverage beyond the section table: core covers every blockade / phase case (hand counts 48 / 14; minimums 45 / 12), pool regressions for one judgement per flight (nested judge, reentrant advance, slot reuse), a clear during the fire and inside the ball's reveal, the charge-only overlay; sources read executable code only and the real RangeBand fields; the sandbox wall is staged in the sandbox with a positive obstruction proof. Gameplay includes a REAL `hit_accepted` listener re-judging the same ball (one hit) and a REAL Walker's fire with a charge hide listener running a travel clear (nothing flies). Reimport first (`--import`) so the `.gd.uid` sidecars (`flesh_throw_attack.gd`, `unit_blockade.gd`, `walker_flesh_art.gd`, `tests/fixtures/flesh_holder.gd` and the three suites) are registered for `regression/resource_paths.gd`. The lease, SHA-256, section and exit-code conventions match the enemy-melee suites. Production Node scripts are loaded at runtime only. The broad enemy-melee / Bloated / shield / projectile / body / terrain / lifecycle / death / economy / status regressions are expected to stay unchanged by this feature.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/zombie_flesh_throw_core.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/zombie_flesh_throw_gameplay.gd
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/visual/zombie_flesh_throw_visual.gd -- --out=<absolute folder>
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --rendering-method gl_compatibility --script res://tests/visual/zombie_flesh_throw_visual.gd -- --out=<other absolute folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/zombie_flesh_throw_core.gd` (headless) | data 30, blockade 45, phase 12, art 14, pool 45, sources 16, sandbox 45. Shipped start tuning, explicit flags, private sanitized copies, every other enemy without a module, the lob over the whole range. `UnitBlockade`: threshold, every reset reason, rest alone never counts, bounded rested jam, blocker slots. `AttackPhase` as the flesh clock. Six cached meat-red textures. Default pool unchanged (12 / 2 / 6, poison); configured flesh pool (6 / 2 / 4, 4 rays, pooled sets): reservation, ray cap, frozen context, real launch / flight / judge with the BALL as source, false flag, admission blocked in a hide listener, stale sweep, dead / queued holders, nested close. Source contracts (one `move_and_slide`, frame-stamped clock, no cast / RNG / node in the flesh section, both pools after the passives, one judge, no hazard). Real-physics sandbox: unit jam -> warning -> ball; free chase, wall and never-bound negatives; closed / paused / modal / freed | `ZOMBIE FLESH THROW CORE checks=N failures=M sections=K/7` |
| `regression/zombie_flesh_throw_gameplay.gd` (headless) | jam 34, judge 24, negatives 30, gates 14, arbitration 13, budget 14, lifecycle 40, shield 10, load 14, infected 4. Real arenas, director spawns, a wall of parked immovable Tanks. **jam**: fresh contacts and bridged rests -> one warning on the FIXED point -> 0.65 s windup without motion -> real ball (player stepped aside: ground, no judge) -> 8 s cooldown -> judged once. **judge**: cures FIRST in the same step, immunity / Ultimate protection consume once, `infects = false` refused before side effects, no XP / hazard / enemy damage. **negatives**: free chase, short contact, blocker death, wall, pocket, unit jam behind a wall (LOS), pressing the player, knockback, far rest, target change. **gates**: age, visibility (forced off, real camera far), range, `min_range`. **arbitration**: windup blocks melee, knockback mid-windup (real origin, fixed aim). **budget**: four Walkers (<= 2 warnings, <= 6 flights, refusals, no starvation, 8 s cooldown, stagger, Bloated not starved). **lifecycle**: death, source death in flight, queued, travel, pause, secured, exit, RESULT, Restart, hide-listener admission, nested close. **shield**: real block (one charge, no judge), wall first (no charge). **load**: 240 Walkers bounded, 300 isolated, 240 restored. **infected**: one real INFECTION | `ZOMBIE FLESH THROW GAMEPLAY checks=N failures=M sections=K/10` |
| `visual/zombie_flesh_throw_visual.gd` (**real renderer required**; headless prints `UNSUPPORTED` and fails) | warning 26, flight 20, impact 8, shield 14, density 28, cancel 6. 1280x720 and 640x480 on Forward+ and Compatibility: warning (chunk, hint, marker; the real camera path where a lane projects on screen), flight (drawn at the frozen lob point with the physical diameter, ends on the marker), impact spatter, shield, density (both held warnings proved in a crowd), cancel. State asserted before each PNG, real PNG size, A/B proofs with only the subject hidden (0.06 / 6 pixels), red-dominant meat pixels; `manifest.json` | `ZOMBIE FLESH THROW VISUAL captures=N checks=N failures=M sections=K/6` |

## Enemy Melee (Walker / Runner / Tank / Scarab strikes, explicit infecting attacks)

Contract, tuning, caps and the migration boundary: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#enemy-melee). Reimport first (`--import`): the `.gd.uid` sidecars (`melee_attack.gd`, `melee_combo.gd`, `enemy_melee_service.gd`, `enemy_melee_art.gd` and the three suites) must be registered for `regression/resource_paths.gd`. Same lease / SHA-256 / section / exit-code conventions as the enemy AI core suites; production Node scripts are loaded at runtime only (autoloads first).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/enemy_melee_core.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/enemy_melee_gameplay.gd
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/visual/enemy_melee_visual.gd -- --out=<absolute folder>
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --rendering-method gl_compatibility --script res://tests/visual/enemy_melee_visual.gd -- --out=<other absolute folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/enemy_melee_core.gd` (headless) | data 26, phase 40, combo 30, timeline 10, art 12, sources 15, fallback 60. MeleeAttack sanitizing and the shipped tuning; AttackPhase enemy-AI-core contract + STRIKE EXTENSION (spans, lazy final span, recovery / cooldown time, interrupt / abort from every phase); MeleeCombo aim / windows / span, accepted and cue ledgers / MeleeArc geometry (surface reach, arc, behind, side, height, zero distance); a 60 Hz timeline per profile (ONE accepted hit, Runner two cues); cached bounded art; source contracts (one `move_and_slide`, cures before the poll, spawns announced before `add_child`, ledger marked before any judge feedback); never-bound fallback, a freed (CLOSED) service, and a real live service made non-live by close / RunFlow PAUSED / free with far READY, idle near and committed actors (no voluntary drift, frozen clocks, knockback still moves) | `ENEMY MELEE CORE checks=N failures=M sections=K/7` |
| `regression/enemy_melee_gameplay.gd` (headless) | profiles 80, judge 18, runner 20, evade 28, lifecycle 32, budget 12, infected 4, load 12. Real arenas, real director spawns and judge: per-profile timeline / motion / slot / cues; cures FIRST in the same step (pouch kept full, emptied on the strike step: STORED then HIT_CURED); immune span consumed; Sand Step protection; plain contact harmless; a 0 HP non-infecting (`infects = false`) NO-OP profile refused before any side effect (`infects = false` with positive HP damage is a valid damage-only hit, e.g. the 15 HP Scarab bite: HIT_DAMAGED, carried Cure kept; infecting profiles: HIT_CURED, Cure used); Runner ONE accepted hit with the immunity cleared on purpose, a hit_accepted listener re-calling the public judge (refused) and travel-clearing (pass stopped, next combo fresh); out of range / side / behind / wall; knockback (post-move sector) and pull during the warning; another height, zero distance, target change; death / queued for deletion vs alive control / travel / pause / secured call / RESULT / closed vs never-bound / exit / Restart; travel clear as a CANCELLATION TRANSACTION (a held sector's real `visibility_changed` listener runs another Runner's real start during `clear_for_travel` in a PLAYING flow: refused, 0 held / 0 visible after the clear, then the same start admitted as positive control; nested clear and nested close inside the listener); genuine 6-slot saturation, real refusals, fairness, no invisible attack, missing warning part, reentrant visibility cancel; one real INFECTION; 240 Runners + Scarabs (info timing) and an explicit 300 stress with the 240 cap restored | `ENEMY MELEE GAMEPLAY checks=N failures=M sections=K/8` |
| `visual/enemy_melee_visual.gd` (**real renderer required**; headless prints `UNSUPPORTED` and fails) | profiles 100, density 16, cancel 6. 1280x720 and 640x480, every profile WARNING / STRIKE / RECOVERY, density (12 attackers, <= 6 warnings; an A/B pixel proof for EVERY held ground sector of the unchanged dense still, one sector hidden at a time, threshold 0.06 / minimum 6 pixels, plus a coverage check that every held sector was proved), cancel remnants; state asserted before each PNG, real PNG size, A/B difference proofs with only the subject part hidden; `manifest.json` | `ENEMY MELEE VISUAL captures=N checks=N failures=M sections=K/3` |

Scarab side coordination (user-authorized, see Charge Tracking above): `enemy_melee_gameplay` `profiles` and `visual/enemy_melee_visual.gd` `_profile` (via its `ACCENTLESS` list) expect NO strike accent for the Scarab (its pincer billboard was removed; its ground sector must show on every ACTIVE sample, and the visual suite proves by pixels both the drawn sector and the absent pincer); Walker / Runner / Tank still require the accent.

Changed existing expectations (each marked with a `CHANGED CONTRACT` comment; no tolerance loosened): `regression/body_collisions.gd` (a blocked Walker's contact alone is refused; its real strike infects), `regression/enemy_obstacle_avoidance.gd` (the routed Walker: same, the immunity check unchanged), `regression/scarab_challenge.gd` (Scarab contact harmless; only its real pincer attack hits: a 15 HP non-infecting bite; added: the real Cistern crowd is bound, eight real Cistern actors attack through the service with <= 6 held, the 12-part pool, immune refusals and a travel clear), `regression/oasis_pool.gd` (the ward / immunity / cure judge checks use an infecting explicit-attack source judged by the unchanged production judge, never a plain body contact; every assertion unchanged), `regression/obelisk_zone.gd` (the two forced steps behind the pause menu / upgrade choice no longer expect a 2.0 m/s chase from the now BOUND melee Walker: each is split into "the circle's slow factor is exactly 1.0" and "the forced step has zero voluntary speed"; every surrounding 1.4 / 2.0 m/s, position, clock / RNG / budget assertion and tolerance unchanged). Never-bound sandbox suites keep the old chase and contact rule unchanged. Numeric checks are not a visual or listening approval.

## Render Warm-up (run-entry first-boss render preparation)

Contract, coverage and limits: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#run-entry-and-render-preparation). Reimport first (`--import`): the `.gd.uid` sidecars must be registered for `regression/resource_paths.gd`. Same lease / SHA-256 / section / exit-code conventions as the Pursuer suites.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/render_warmup.gd
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/render_warmup_visual.gd
<godot_console.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility --script res://tests/visual/render_warmup_visual.gd
<godot.exe> --path . --audio-driver Dummy --script res://tests/visual/render_warmup_compare.gd -- --mode=baseline --out=<abs folder>
<godot.exe> --path . --audio-driver Dummy --script res://tests/visual/render_warmup_compare.gd -- --mode=candidate --out=<abs folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/render_warmup.gd` (headless only) | support 7, entry 9, lifecycle 18, isolation 7, effects 8 (+1 teardown). Unsupported dummy renderer, cache key; Play -> loading -> arena exactly once, Restart without loading; exactly-once finished / cleanup on completion, cancel, freed owner; no enemy / boss / hazard node or physics body while staging; global RNG (with an idle control), sfx / music counters, RunSession, pause, time scale unchanged. Lifecycle uses the session's test seam `allow_without_renderer` (never marks the cache) | `RENDER WARMUP checks=N failures=0 sections=5/5` |
| `visual/render_warmup_visual.gd` (**real renderer required**; headless prints `UNSUPPORTED`, exit 2) | prepare 13, reuse 8, cancel 8, invalidate 3 (+1 teardown). Every staged state reached the staging viewport (draws, objects, draw calls); retained shader and both skin emission layers; the real first boss reaches WINDUP and its lane Shader / glowing skin key are retained ones; REUSED entry; Restart; Back cancels; AA change invalidates. Pipeline deltas printed as `info:` | `RENDER WARMUP VISUAL checks=N failures=0 sections=4/4` |
| `visual/render_warmup_compare.gd` (audit harness; one fresh process per `--mode`) | baseline (preparation disabled by this entry only) vs candidate (production session first, measured separately); `--cases` fresh Endless arenas, real first boss via `debug_force_event`, spawning off, fixture immunity, XP 0, no attacks; per-frame wall ms + five pipeline counters; no fixed fps, time scale or PNG | `RENDER WARMUP COMPARE mode=.. case=..` lines, `render-warmup-<mode>.json`; exit 0 when every case saw spawn and WINDUP |

Changed expectations: none edited. `core_regression.gd` / `progression_wiring.gd` call `CharacterSelect._play()`, which now passes the loading scene (headless: forwarded at once, about one extra frame).

## Ultimate refinements (Sun Lance origin, Crossfire impact cluster + guaranteed aim, Dragon projectiles + engulfing body fire, Titan swept band)

The suite files keep their historical names `g_revision1*.gd`. Design: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#ultimates). `regression/g_revision1.gd` (headless; sections sun 11, crossfire 31, dragon 18, titan 6; prints `G REVISION 1 checks=N failures=0 sections=4/4`) proves the records. Section minimums equal the checks each section contains. Crossfire adds a straddled centre with a flanker on EVERY pellet ray (configured 4-pellet payload through the real `Player._fire_trigger_volley`) and a legal 5-pellet trigger into a crowd. Dragon adds engulfing body fire on a walker, a tank, an inherited walker and a real boss (staged with its FSM frozen, burn via `apply_burn`) at early / mid / late burn, pause, cleanup, a 32-burn worst case, a real legal max build at the interval floor (shot headroom) and a labelled NON-LEGAL 60-pellet probe. `visual/g_revision1_visual.gd` (real renderer, 1280x720 and 640x480, gameplay AND isolated frames, MultiMesh read-back texels and rendered changed pixels cast back onto the effect plane; body fire sampled per body in bottom / middle / top bands against the same frame with the Ultimate view hidden; prints `G REVISION 1 VISUAL captures=N checks=N failures=0`). Related expectations for the expanded body fire: atlas 103 cells, buffer 632 instances, and the Ultimate Pixel dragon-burn legibility limit 80 %. Recognizability is proven per body by the visual suite. Staging: `tests/support/ultimate_pixel_fixture.gd` (`cluster_crowd` places 15 bodies on the catalog's cluster lines between the shotgun's pellet rays). The Crossfire assertions of the Ultimate Pixel / playtest / gameplay / load / model / audio-staging suites follow the user-clarified impact-cluster contract.

Measurement rules:
- *Timing.* A `physics_frame` signal fires BEFORE its step's nodes process, so `await physics(N)` covers only N - 1 steps. The body-fire cast waits for its PHYSICAL condition (walker and tank primary from the real pellets after ~3 m of flight, the heir inherited from the real spread; bounded at 60 steps; regression and visual). The `ultimates_gameplay` Crossfire window end is read from the effect's own clock (live with one step left, then `finish()`, no cancel). That section also has a separate cleanup check and a proof that the real pellets fly afterwards: 18 checks against its minimum of 17.
- *Crossfire stills.* `ultimate_playtest_visual` crossfire stills count only REVEALED tracers as drawable. Cluster lines are revealed in stepped waves, so at "near" 4 of 11 still wait. The drawn count must equal the revealed items exactly, and no line may still be waiting by "mid".
- *Sun pixels.* `g_revision1_visual` sun attributes every changed pixel and texel to the real live shot or flash that owns it, with a slack of one measured pixel footprint. Older volleys fired two aims earlier (90° away) have a ±20° fan that crosses the perpendicular 15 to 21 m out, so only the wide 1280 frame shows them; they are attributed to their own shots, and their count and worst metres are printed. A young-emission still is included.
- *Body fire.* The read-back box is the body's real screen silhouette plus a stated envelope (0.45 m beside, 0.05 m below, 0.6 m above), checked per OWN body, core flames included. Each body's chest on its axis must stay unchanged in every stage.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/g_revision1.gd
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/visual/g_revision1_visual.gd -- --out=<absolute folder>
```

## Ultimate Pixel (all six Ultimate VFX + SFX, Sun Lance / Crossfire / Last Harvest refinements)

Counts are hand-counted from the source. Three suites cover `scripts/presentation/ultimate_pixel_art.gd`, `ultimate_pixel_fx.gd`, the six effects in `scripts/ultimates/effects/`, the narrow hooks (`bullet.gd` `resolve_instant`, `CombatController.ultimate_shot_sink` / `titan_swing_sink`, `DamageSource.ULTIMATE_FIELD`, `Player.set_ultimate_weapon_overlay`) and the four retuned cue layer lists. Shared staging lives in `tests/support/ultimate_pixel_fixture.gd`: the real arena with ONE Ultimate equipped through the real unlock evidence and the Arena's own resolve gate, spawning off, enemies from the SpawnDirector standing still, the pad aim pinned, the charge filled through its model, the activation pressed as the real input action; long-range Crossfire proofs pick an aim bearing whose lines contain no cactus (independent world rays). Same lease, SHA-256, section and exit-code conventions as the specialist and boss pixel suites. `--out` must be an absolute folder outside the project. Contracts and caps: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#ultimates).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/ultimate_pixel.gd
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/visual/ultimate_pixel_visual.gd -- --out=<absolute folder>
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --rendering-method gl_compatibility --script res://tests/visual/ultimate_pixel_visual.gd -- --out=<other absolute folder>
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/audio/ultimate_pixel_audio.gd -- --out=<absolute folder>
```

Headless functional / audio runs use `--max-fps 60` ONLY; the GPU visual run keeps `--fixed-fps 60 --max-fps 60` for its step audit.

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/ultimate_pixel.gd` (headless-safe; CPU state only) | art 9, sun 15, crossfire 24, harvest 15, preserved 16, lifecycle 13, ab 5, budgets 8 (+1 teardown). `crossfire` includes the legal real-trigger path check (one straight leg per pellet; the shipped shotgun cannot ricochet) and a labelled SUPPLEMENTAL configured-payload probe (not a legal build) of the resolver's real ricochet legs, corner, walls, tracer cap and clearing. `ab` samples CPU-submitted instance counts every tick (shown > 0, hidden == 0; no GPU read-back) under the A/B-only after-physics `Arena.advance_frame` driver, with ticks / advances / simulated time audited equal | `ULTIMATE PIXEL checks=N failures=0 sections=8/8` |
| `visual/ultimate_pixel_visual.gd` (**real renderer required**; headless prints `UNSUPPORTED` and fails) | sun 14, gravity 12, crossfire 12, dragon 12, titan 12, harvest 12, sequence 12, farorigin 4, load 12 (+ size / mapping checks per capture, + the eye probe). Step audit on the presentation's physics clock and `Arena.elapsed_time` with the activation press inside a measured step. Subject-hidden A/B pixel proofs: read-back instances decoded to atlas cells, only texels the subject really changed are judged (real depth), hairlines in a 3 x 3 neighbourhood, real HUD masks; legibility of actors and a ground hazard; 15 stills per window size, six 12 fps sequences of six frames, far origin, six sequential 240-actor load runs (timings information only) | `ULTIMATE PIXEL VISUAL captures=N checks=N failures=0 sections=9/9` |
| `audio/ultimate_pixel_audio.gd` | catalog 17, pcm 47, arena 16, pool 3, export 23 (+2 teardown). Exactly 10 one-shots + 3 mixes + `manifest.json`, written only to `--out`; the unscaled mix sums must peak below 0.99 | `ULTIMATE PIXEL AUDIO files=13 CHECKS=N FAILURES=0 sections=5/5` |

Existing Ultimate suites adapted to the pixel effects (each place carries a `CHANGED CONTRACT` comment; every other check is kept):

| Suite | Changed expectation |
|---|---|
| `regression/ultimates_models.gd` | catalog numbers: the Sun Lance barrage keys (12 x 5, +-20 degrees, 90 m/s, 2/3 D per shot, the fan pattern), the Crossfire hitscan keys (six layers, no finite range), nine Last Harvest dashes of 0.125 s and the explicit 18 D maximum |
| `regression/ultimates_gameplay.gd` | `sun_lance` (real shots, Split Shot independence instead of "beams divide"), `crossfire` (instant pellet and crossing hits instead of the carrier lattice), `harvest` (nine dashes, timing, one cue per dash), the batched-view checks in `dragon` and `lifecycle` |
| `regression/ultimate_playtest_rework.gd` | `sun_lance` (60 volleys / 300 shots, half-time lower bound), `crossfire` (geometry, pause, band budget, walls, travel for the hitscan volleys), `harvest` (nine dashes, alternating aim), the Crossfire result case in `cleanup` |
| `regression/ultimates_load.gd` | the Sun Lance and Crossfire per-step budgets and completion counts; nine dashes |
| `visual/ultimate_playtest_visual.gd`, `visual/ultimates_visual.gd` | the batched pixel view, the attached Titan crescent and the cut arc replace the placeholder mesh nodes |

The specialist / boss pixel, weapon, boss, hazard and progression suites keep their expectations. Numeric checks are not a listening or visual approval.

## Pursuer Pixel (Gravebound Pursuer Grave Cleave / Death Furrow / Burial Ring VFX + SFX)

Three suites cover `scripts/presentation/pursuer_pixel_art.gd`, `pursuer_hazard_view.gd`, the exact id + kind + style opt-in in `scripts/hazards/infectious_puddle.gd` (`pursuer_cleave` + SECTOR + BLADE, `pursuer_furrow` + LANE + BONES, `pursuer_ring` + ARC + BONES only) and the re-layered cues `pursuer_warning`, `pursuer_emerge`, `pursuer_burrow`, `pursuer_cleave_tell`, `pursuer_cleave`, `pursuer_furrow_tell`, `pursuer_furrow_erupt`, `pursuer_ring_tell`, `pursuer_ring_erupt`, `pursuer_phase2` (`pursuer_death` untouched). Shared staging lives in `tests/support/pursuer_fixture.gd`: the real BossDirector hunter slot of Desert Dunes Endless (schedule clock moved to just before 900 s, real warning and spawn), `debug_next_pattern` at legal ranges with the screen gate forced on, the cooldown zeroed and the on-screen clock aligned, phase 2 by one real attributed hit, a bounded room through the boss's own `set_arena_bounds()`. Same lease, SHA-256, section and exit-code conventions as the Abomination / Saint pixel suites. `--out` must be an absolute folder outside the project.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/pursuer_pixel.gd
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/visual/pursuer_pixel_visual.gd -- --out=<absolute folder>
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --rendering-method gl_compatibility --script res://tests/visual/pursuer_pixel_visual.gd -- --out=<other absolute folder>
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/audio/pursuer_pixel_audio.gd -- --out=<absolute folder>
```

Headless functional / audio runs use `--max-fps 60` ONLY (`--fixed-fps` disables real-time sync and breaks GameAudio's wall-clock cue admission); the GPU visual run keeps `--fixed-fps 60 --max-fps 60` for its step audit.

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/pursuer_pixel.gd` (headless-safe; CPU state only) | art 11, identity 3, cleave 9, furrow 9, ring 9, phase2 5, lifecycle 12, ab 4, stress 6 (+1 teardown) | `PURSUER PIXEL checks=N failures=0 sections=9/9` |
| `visual/pursuer_pixel_visual.gd` (**real renderer required**; headless prints `UNSUPPORTED` and fails) | cleave 20, furrow 28, ring 22, combo 10, combined 10, sequence 4, farorigin 9, load 6 (+ size / mapping checks per capture, + the second check of every proof). Step audit on the hunter's physics clock (`fight_time`), `Arena.elapsed_time` AND every live piece's HazardField `age`. Slot-hidden ground proofs per piece (rim cells from the CPU depth mirror changed into a violet danger tone, or not in the harmless fade; every changed pixel inside the EXACT piece incl. its clip rect), gap-corridor / free-annulus proof with every ring ground hidden, wall proof past a bounded room, read-back atlas proofs (sickle / spike / rib) with depth-aware actor occlusion and real HUD masks, far origin via a real leash relocation, 30 s load staging one real cleave, furrow and ring, phase 2 and one real combo | `PURSUER PIXEL VISUAL captures=N checks=N failures=0 sections=8/8` |
| `audio/pursuer_pixel_audio.gd` | catalog 22, pcm 77, arena 14, pool 2, export 18 (+2 teardown). Exactly 10 one-shots + 2 mixes + `manifest.json`, written only to `--out` | `PURSUER PIXEL AUDIO files=12 CHECKS=N FAILURES=0 sections=5/5` |

No existing test expectation depends on the Pursuer pixel view. Overflow diagnostics: `PursuerHazardView.anchors_dropped()` counts planned anchors beyond the kind's cap before the clamp (lane / arc) plus anchors refused by the clearance probes; placement and visuals are unchanged. Numeric checks are not a listening or visual approval.

## Saint Pixel (Thirsting Saint reflections / Mirror Lunge / Weeping Pools VFX + SFX)

Three suites cover `scripts/presentation/saint_pixel_art.gd`, `saint_pixel_fx.gd`, `saint_pool_view.gd`, the identity-gated hooks in `scripts/enemies/thirsting_saint.gd`, the `saint_pool`-only opt-in in `scripts/hazards/infectious_puddle.gd`, the group clear in `combat_controller.gd` and the re-layered cues `saint_warning`, `saint_emerge`, `saint_burrow`, `saint_reflection`, `saint_lunge_tell`, `saint_lunge`, `saint_pools_tell`, `saint_pool_burst`. Shared staging lives in `tests/support/saint_fixture.gd`: an arena with `debug_fixture = true`, the accepted debug entries `insight 3` + `saint_summon` (real offer / claim, real BossDirector spawn) and `saint_attack` (`debug_next_pattern`, legal ranges only). Same lease, SHA-256, section and exit-code conventions as the Abomination pixel suites. `--out` must be an absolute folder outside the project.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/saint_pixel.gd
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/visual/saint_pixel_visual.gd -- --out=<absolute folder>
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --rendering-method gl_compatibility --script res://tests/visual/saint_pixel_visual.gd -- --out=<other absolute folder>
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/audio/saint_pixel_audio.gd -- --out=<absolute folder>
```

Headless functional / audio runs use `--max-fps 60` ONLY (`--fixed-fps` disables real-time sync and breaks GameAudio's wall-clock cue admission); the GPU visual run keeps `--fixed-fps 60 --max-fps 60` for its step audit.

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/saint_pixel.gd` (headless-safe; CPU state only) | art 12, identity 9, lunge 17, pools 16, relocate 5, lifecycle 10, ab 4, stress 8 (+1 teardown) | `SAINT PIXEL checks=N failures=0 sections=8/8` |
| `visual/saint_pixel_visual.gd` (**real renderer required**; headless prints `UNSUPPORTED` and fails) | lunge 38, relocate 12, pools 30, combined 8, sequence 4, farorigin 9, load 6 (+ size / mapping checks per capture). Slot-hidden ground proofs (lane / reflection spot / pool disc, cover bound = reach + one cell diagonal), escape-half proof, read-back atlas proofs with depth-aware occlusion, far origin via a real leash relocation, 20 s load staging one real lunge and one real volley | `SAINT PIXEL VISUAL captures=N checks=N failures=0 sections=7/7` |
| `audio/saint_pixel_audio.gd` | catalog 19, pcm 63, arena 12, pool 2, export 16 (+2 teardown) | `SAINT PIXEL AUDIO files=10 CHECKS=N FAILURES=0 sections=5/5` |

Changed existing expectations (topology only, check counts unchanged): `regression/abomination_pixel.gd` identity no longer expects the director-style Saint to keep the box lane; the same single check asserts it never gets the Abomination renderer and that its lane is its own Saint pixel slot. `regression/lava_poison_pixel.gd` isolation no longer expects `saint_pool` to keep the smooth Disc / Ring; the same single check asserts it never gets the lava / poison view and has its own Saint pool view. `regression/enemy_geometry.gd` is unchanged: it spawns the Saint without `configure_boss`, so the identity gate keeps the original lane / reflections there. Numeric checks are not a listening or visual approval.

## Abomination Pixel (Dune Abomination charge / relocation / Grave Quake VFX + SFX)

Three suites cover `scripts/presentation/abomination_pixel_art.gd`, `abomination_pixel_fx.gd`, `abomination_quake_view.gd`, the identity-gated hooks in `scripts/enemies/dune_abomination.gd`, the quake-only opt-in in `scripts/hazards/infectious_puddle.gd`, the group clear in `combat_controller.gd` and the re-layered cues `boss_burrow`, `boss_charge`, `boss_emerge`, `abomination_quake_tell`, `abomination_quake_strike`. Bosses come from the real BossDirector (regular stage 1 / escalated stage 2; stage 3 = the real Pursuer). Same lease, SHA-256, section and exit-code conventions as the specialist pixel suites. `--out` must be an absolute folder outside the project.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/abomination_pixel.gd
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/visual/abomination_pixel_visual.gd -- --out=<absolute folder>
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --rendering-method gl_compatibility --script res://tests/visual/abomination_pixel_visual.gd -- --out=<other absolute folder>
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/audio/abomination_pixel_audio.gd -- --out=<absolute folder>
```

The headless functional / audio runs use `--max-fps 60` ONLY: `--fixed-fps` disables real-time synchronization, so GameAudio's wall-clock `min_interval` would drop otherwise valid cues. The GPU visual sequence keeps `--fixed-fps 60 --max-fps 60` (its step audit needs it).

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/abomination_pixel.gd` (headless-safe; CPU state only) | art 11, identity 9, charge 21, relocate 9, quake 17, lifecycle 9, ab 9, stress 10 (+1 teardown) | `ABOMINATION PIXEL checks=N failures=0 sections=8/8` |
| `visual/abomination_pixel_visual.gd` (**real renderer required**; headless prints `UNSUPPORTED` and fails) | charge 28, relocate 12, quake 26, combined 12, sequence 5, farorigin 11, load 6 (+ size / mapping checks per capture). Samples under real painted HUD rects count as `ui` (never judged); quake stills reframe the immune player beside the snapshotted centre; the load stages one real quake and one real charge (range / skip rule only) | `ABOMINATION PIXEL VISUAL captures=N checks=N failures=0 sections=7/7` |
| `audio/abomination_pixel_audio.gd` | catalog 12, pcm 44, arena 11, pool 2, export 13 (+2 teardown) | `ABOMINATION PIXEL AUDIO files=7 CHECKS=N FAILURES=0 sections=5/5` |

Changed existing expectations: none. `regression/enemy_geometry.gd` spawns the Abomination through the SpawnDirector without `configure_boss`, so its BossDefinition has no enemy and the identity gate keeps the original box lane; its mesh counts and lane checks stay valid unchanged (the pixel path is covered by the pixel suites with real director spawns). Numeric checks are not a listening or visual approval.

### A/B clock (`regression/abomination_pixel.gd`, section `ab`)

**Why.** `HazardField.advance()` runs only from `Arena._process()` → `advance_frame()`, the idle frame with its variable process delta. The boss state machine and the A/B trace run on physics ticks. The trace samples `has_unresolved_kind(&"abomination_quake")` on every physics tick, and the boss's quake ATTACK → RECOVERY exit reads the same query. The data also puts the boss's hold end and the last ring's ACTIVE end at the same nominal instant: 1.4 + 1.35 = 1.4 + 1.0 + 0.35 = 2.75 s. Under CPU load, Godot can run two physics steps with no idle frame between them, or one long idle frame. Without a common clock, which side of that tie a sample lands on depends on the wall clock and not on the renderer (visible as an early first A/B difference under parallel load). An oracle that mixes two clocks cannot be made stable by retrying.

**Lockstep pump (test-only, inside `_scenario` only).** Right after `make_arena()` returns, and before the boss is spawned, `_scenario` does two things:

1. It calls `Arena.set_process(false)`, which switches off only the Arena's own idle `_process`.
2. It adds a test-owned `LockstepPump` node under `root`. The node is `PROCESS_MODE_PAUSABLE` with `process_physics_priority = 100000`. No game node sets a physics priority, so the pump runs after every default-priority `_physics_process` of the step: boss, player, and the Arena contact poll.

Each physics step, the pump does, in this order:

1. **`HazardField.flush_now()`.** The boss emits its quake pieces (`shaped_hazard_requested` → `CombatController` → `request_hazard`) inside its own physics step when WINDUP is entered. They are created here, before this step's field advance. In production, under 1:1 lockstep, the deferred end-of-step flush creates them before the idle frame advances the field, so this is the same phase. With the pump, the phase is fixed rather than scheduler-dependent.
2. **Exactly what the disabled `Arena._process` would do, with the physics delta.** `advance_secured()` if the flow is SECURED, otherwise the real `advance_frame()`. The real `HazardField.advance` → `InfectiousPuddle.advance` path is unchanged, and so is `BossDirector.advance`, the whole run loop and GameAudio.
3. **`HazardField.flush_now()` again.** Any request emitted during the advance is created before the next advance. No field advance can happen between this flush and the next one, so it is equivalent to the deferred end-of-frame flush.

The queue is the field's own bounded `DeferredEffectQueue`. `flush_now()` is the same `_flush_pending()` path, and its `take_all()` empties the queue. The engine's still-queued deferred `_flush_pending` then finds an empty batch, so nothing is created twice.

**Resulting phase.** Within step *n*, the boss reads the field exactly as the pump left it after step *n − 1*. The trace sample at the `physics_frame` of step *n + 1* sees boss and field after the same *n* steps. Both runs get the identical sequence of identical deltas in the same order, so the 2.75 s tie resolves the same way in both. The renderer stays the only A/B variable.

**Lifetime and restoration.** The pump does not run while the tree is paused (`spawn_regular_stage` pauses), exactly like the pausable Arena. Both return paths of `_scenario` call `_remove_pump()`: the normal one and the `boss == null` abort. `_remove_pump()` removes the pump and `free()`s it immediately, then restores `Arena.set_process()` to its original value.

**Production.** Unchanged. The game still advances hazards on the idle frame (`hazard_field.gd` TIME). Moving `HazardField.advance` to the physics step would change pause, audio and hazard timing game-wide. That is a design decision, not a test repair.

**Compared state.**
- The trace windows: 150 charge samples and 260 quake samples, 410 in total.
- The four `ab` state checks, with exact equality of every sample's state, snapped position, boss RNG state and unresolved query.
- All other sections and checks.

There is no tolerance, no index window, no retry and no counter-only comparison. The run command uses `--max-fps 60` only, never `--fixed-fps`, so GameAudio keeps its wall-clock `min_interval`.

**Counters.** The counter comparison also includes the boss's `quake_resolution_waits` and `quake_grace_expiries` and the field's `stale_activation_skips`. These are the values a field-clock phase shift would move.

**Five guard checks** (with the four state checks, `ab` minimum 9; suite total 96). Each guard check covers both runs:
1. **Clock.** For every consecutive sample inside both windows:
   - the engine physics frame advances by exactly +1, and so does the pump step count;
   - `elapsed_time` advances by exactly +delta, an exact float compare, which proves exactly one real `advance_frame` per step.

   Across the whole span, including the gap between the windows, the number of pump steps equals the number of engine physics steps. The pump saw exactly one distinct delta, equal to one physics step. Its stepped-while-paused and stepped-with-`Arena._process`-enabled counts are both 0, its mode is pausable, and its priority is late.
2. **Field.** Over the span:
   - every piece that was alive across a pump advance aged by exactly that delta, not 0 and not 2× (`InfectiousPuddle.age`);
   - no piece aged between pump steps, and none was first seen already aged, over the pump's whole lifetime;
   - no request was left pending at the end of any step;
   - no SECURED step occurred;
   - piece advances were really observed, so the check is not vacuous.
3. **Creation.** Over the span, every hazard created came from the pump's flushes: pre-advance plus post-advance equals created, with 0 created between steps. The pre-advance flush created at least as many pieces as the boss requested in the span, and more than zero.
4. **Identical clocks.** The two runs have identical per-sample `elapsed_time`, the same delta, the same number of span steps, and the same number of pre-advance creations.
5. **Restoration.** In each run, the Arena was processing before, is processing again after, and the pump is freed. No `LockstepPump` node is left anywhere under `root`, checked after each run and again after both.

**Engine assumption the creation guard relies on.** Godot flushes deferred calls from main-thread nodes after all physics callbacks of the step. If that is wrong, guard 3 reports pieces created between steps, but guards 1, 2 and 4 still show that no field advance happened between creation and the pump.

## Enemy Specialists Pixel (Jackal / Vulture / Scorpion attack VFX + SFX)

Three suites cover `scripts/presentation/enemy_specialist_pixel_art.gd` / `enemy_specialist_pixel_fx.gd`, the opt-in pixel marker of `specialist_enemy.gd`, the presentation hooks in `jackal_enemy.gd`, `carrion_vulture.gd`, `burrowing_scorpion.gd`, the group clear in `combat_controller.gd` and the retuned cues `jackal_growl`, `jackal_lunge`, `vulture_warning`, `vulture_dive`, `vulture_impact`, `scorpion_burrow`, `scorpion_warning`, `scorpion_emerge`, `scorpion_rattle`, `scorpion_sting`. Same lease, SHA-256, section and exit-code conventions as the Reaper suites. `--max-fps 60` keeps GameAudio's wall-clock `min_interval` in step with the physics ticks for the cue-count checks.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/enemy_specialists_pixel.gd
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/visual/enemy_specialists_pixel_visual.gd -- --out=<absolute folder>
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --rendering-method gl_compatibility --script res://tests/visual/enemy_specialists_pixel_visual.gd -- --out=<other absolute folder>
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/audio/enemy_specialists_pixel_audio.gd -- --out=<absolute folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/enemy_specialists_pixel.gd` (headless-safe; CPU state only: material uniforms, renderer records; real director spawns and real physics ticks: atlas/palette/outline/no TIME identifier in comment-stripped shader code, COVER RULE containment (closed cells, 10 Âµm float32 tolerance shared with the shader; closed-edge samples printed) and bound; Jackal snapshot lane, progressive fill, one growl / lunge, scratches on the travelled polyline, stagger, wall stop, death, group refusal, off screen; Vulture exact circle / lane, ACTIVE on exactly the STRIKE ticks, one burst, harmless remnant, pause, long step; Scorpion full chain, mound / pebbles / chips / sting, harmless emergence, forced safety exit (real BURROW / TUNNEL admission asserted first) without strike art or cue; lifecycle: death, despawn, clear, disabled, result; behavior_rng replay and global RNG; seeded A/B with rendering detached; per-enemy budgets) | art 10, jackal 19, vulture 14, scorpion 20, lifecycle 8, rng 4, ab 4, stress 6 (+1 teardown) | `ENEMY SPECIALISTS PIXEL checks=N failures=0 sections=8/8` |
| `visual/enemy_specialists_pixel_visual.gd` (**real renderer required**; real arena, tree paused, audited `step(n)`; 1280x720 + 640x480 windowed; Jackal warning / start / midcharge / recovery after a wall stop; Vulture warning / mid dive / strike / recover; Scorpion burrow / tunnel / warning / emerge / windup / strike / recover / safety exit; combined: active slam + pulses + poison, Cure, Shard, player with live Jackal / Vulture / Scorpion warnings at one instant staged from the real data durations; state / centre / radius / phase asserted before every PNG; slot-hidden DIFFERENCE ground proofs (reference PNG with only the subject slot hidden, restoration asserted, no changed pixel beyond the bound) and read-back atlas proofs with depth-aware occlusion against the real body parts and nearer FX texels; pre-subject warmup audited separately, every operational step measured; 12 fps sequence; far origin Â± with read-back corners; fixed 20 s load at the data caps as `info:`; `manifest.json`). Headless it prints `UNSUPPORTED` and fails | jackal 26, vulture 26, scorpion 40, combined 10, sequence 4, farorigin 9, load 6 (headless-reachable; + size / mapping checks per capture) | `ENEMY SPECIALISTS PIXEL VISUAL captures=N checks=N failures=0 sections=7/7` |
| `audio/enemy_specialists_pixel_audio.gd` (kept playback fields, 133 SFX, layer rules, PCM shape/headroom with onset and tail envelopes (no universal jump cap), window fit and character comparisons (burrow darker than emergence by whole-cue FFT centroid and > 2 kHz share, ZCR agreeing), one cue per real transition incl. stagger / safety exit / death / pause / result, warnings admitted on a saturated 16-voice pool, 10 one-shots + 2 mixes + manifest; music and voices stopped before quit) | catalog 21, pcm 87, arena 12, pool 2, export 17 (+2 teardown) | `ENEMY SPECIALISTS PIXEL AUDIO files=12 CHECKS=N FAILURES=0 sections=5/5` |

Changed existing expectations: `regression/enemy_geometry.gd` only. Its mesh counts (Jackal 17 -> 16, Vulture 26 -> 25, Scorpion 44 -> 34) and three isolation checks now read the pixel lane / circle slots and the renderer records instead of the removed lane-fill box, private Vulture lane box and Scorpion dust discs; the pixel planes are the shared unit plane (no longer private). Numeric checks are not a listening or visual approval.

## Reaper Pixel (attack VFX + cue routing)

Three suites cover `scripts/presentation/reaper_pixel_art.gd` / `reaper_pixel_fx.gd`, the hooks in `combat_controller.gd` (swing / accepted bleed / transfer / dash notices), `player.gd` (swing style stamp), `bleed_spread.gd` (`transfer_observer`), `blood_trail.gd` (stage band materials) and the cues `scythe_swing`, `whirlwind`, `bleed_rend`, `bleed_rend_inherited`, `sand_step`, `sand_step_ready`, `blood_path_rush`, `harvest_charge`, `harvest_swing`. Same lease, SHA-256, section and exit-code conventions as the Scattergunner pixel suites. Gameplay rules stay covered by `character_balance`, `character_skill_expansion`, `character_skill_audio` and `presentation_validation` (unchanged; their swings built with `AttackPayload.from_stats` keep the original MeleeSlash).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/regression/reaper_pixel.gd
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/visual/reaper_pixel_visual.gd -- --out=<absolute folder>
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --rendering-method gl_compatibility --script res://tests/visual/reaper_pixel_visual.gd -- --out=<other absolute folder>
<godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/audio/reaper_pixel_audio.gd -- --out=<absolute folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/reaper_pixel.gd` (headless-safe; CPU atlas copy and material uniforms, no GPU readbacks: atlas cells/shapes/palette, shared shaders without TIME; ownership; base / Long Reach / Wide Sweep / Whirlwind real swings with exact slot uniforms, MeleeArc agreement per probe, frames, no lingering hits, unstyled A/B damage; Harvest charge glyph / consumed swing / inset afterimage; accepted vs refused / out-of-height bleed; real transfer with conservation and no re-spread; Sand Step dust / marks on actual segments incl. a wall; Blood Path stage materials, caps, once-per-dash damage, bend; Soul Harvest; lifecycle; crowded Whirlwind A/B saturation; Titan / Gunslinger / Scattergunner boundaries, RNG) | art 25, ownership 7, swings 46, harvest 10, bleed 8, transfer 9, dash 14, bloodpath 9, soul 5, lifecycle 7, saturation 9, boundaries 8 (+1 teardown) | `REAPER PIXEL CHECKS=N FAILURES=0 sections=12/12` |
| `visual/reaper_pixel_visual.gd` (**real renderer required**; real arena, tree paused, audited `step(n)`; 1280x720 + 640x480 windowed; swing base f0/f2, Long Reach, Wide Sweep, Whirlwind f0/f2 + art-detail, Harvest charge / consumed, bleed drops, transfer, Sand Step start / wall end with bent Blood Path, Soul Harvest, combined case with active lava/poison/player/Cure/Mutation Shards; rendered-pixel proofs for sector rims, band cells and read-back atlas instances; 12 fps sequence; far origin Â± with read-back quad corners; fixed 20 s load as `info:` with machine info; `manifest.json`). Headless it prints `UNSUPPORTED` and fails | swings 26, skills 30, combined 12, sequence 4, farorigin 10, load 6 (headless-reachable; +1 size check per capture) | `REAPER PIXEL VISUAL captures=N checks=N failures=0 sections=6/6` |
| `audio/reaper_pixel_audio.gd` (kept playback fields, layer rules, PCM shape/headroom with onset and tail envelopes (no universal jump cap), cue character comparisons, real-arena routing (one report per swing / dash / charge, silent ticks, pause and result), real 16-voice pool admission, 9 one-shots + 2 mixes + manifest; music and voices stopped before quit) | catalog 19, pcm 78, arena 12, pool 5, export 18 (+2 teardown) | `REAPER PIXEL AUDIO files=11 CHECKS=N FAILURES=0 sections=5/5` |

Changed existing expectations: none. Owned Reaper swings no longer add a MeleeSlash node under the effect root (the pooled sector slots draw them); the only existing reader of that node (`validation/presentation_validation.gd`) builds its payload with `from_stats`, so it still gets the unchanged MeleeSlash. Real transfers report through `BleedSpread.transfer_observer` instead of the old streak node (no existing test read it). Numeric checks are not a listening or visual approval.

## Scattergunner Pixel (attack VFX + cue routing)

Three suites cover `scripts/presentation/scattergunner_pixel_art.gd` / `scattergunner_pixel_fx.gd`, the hooks in `bullet.gd`, `combat_controller.gd`, `player.gd` (`follow_up_fired`), `impact_context.gd`, `enemy.gd` (`_try_impact` notice), `shrapnel_field.gd` and the cues `shotgun_blast`, `shotgun_pump`, `double_blast`, `shrapnel_scatter`, `shrapnel_sting`, `heavy_impact_collision`. They follow the same lease, SHA-256, section and exit-code conventions as the Gunslinger pixel suites. Gameplay balance stays covered by `character_balance`, `character_skill_expansion`, `character_skill_audio` and `dragon_breath_damage` (unchanged).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/regression/scattergunner_pixel.gd
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/visual/scattergunner_pixel_visual.gd -- --out=<absolute folder>
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --rendering-method gl_compatibility --script res://tests/visual/scattergunner_pixel_visual.gd -- --out=<other absolute folder>
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/scattergunner_pixel_audio.gd -- --out=<absolute folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/scattergunner_pixel.gd` (headless-safe; CPU atlas copy, no GPU readbacks: atlas cells/sizes/palette/shadow; ownership incl. Dragon Breath and a mid-flight loadout change; one muzzle per real volley, real Double Blast follow-up muzzle, partial/refused cap with no ghost muzzle, unchanged RNG use; real contacts incl. Breach Shot and styled-vs-unstyled damage; Heavy Impact puff only after a confirmed collision (live puff, contact point and knock read on the collision's own physics frame; bounded camera-depth lift: projected anchor kept, both touching bodies cleared, a body in front still hides it), MAX 3, refused claim, wall, legacy and incendiary contexts, killing impact; shrapnel drop/strike/pause/expiry/wall/32-cap/clear; Backpedal; lifecycle; combined high-rate saturation; Gunslinger/Reaper isolation) | art 30, ownership 12, volley 18, hits 6, impact 18, shrapnel 13, backpedal 4, lifecycle 7, saturation 9, gunslinger 4 (+1 teardown) | `SCATTERGUNNER PIXEL CHECKS=N FAILURES=0 sections=10/10` |
| `visual/scattergunner_pixel_visual.gd` (**real renderer required**; real arena, tree paused, audited `step(n)`; 1280x720 + 640x480 windowed; base, Double Blast primary/follow, impact f0/f1 + art-detail (each with a per-texel pixel proof sampled from the saved frame), shrapnel drop/strike, Backpedal, combined case with active lava/poison/player/Cure/Mutation Shards/shrapnel; 12 fps sequence; far origin Â±, MultiMesh quad-corner readbacks; ~20 s load as `info:` only; `manifest.json`). Headless it prints `UNSUPPORTED` and fails | shots 12, skills 20, heavy 20, sequence 5, farorigin 12, load 6 (headless-reachable; +1 size check per capture) | `SCATTERGUNNER PIXEL VISUAL captures=N checks=N failures=0 sections=6/6` |
| `audio/scattergunner_pixel_audio.gd` (kept playback fields, decorative impact cue, PCM shape/headroom, ramped attack/tail boundaries and no discontinuity beyond what the declared layers allow, real-arena routing per volley/drop/strike/collision, real GameAudio throttle and saturation, 6 one-shots + 2 mixes + manifest; music and voices stopped before quit) | catalog 10, pcm 38, arena 10, pool 6, export 15 (+2 teardown) | `SCATTERGUNNER PIXEL AUDIO files=8 CHECKS=N FAILURES=0 sections=5/5` |

Changed existing expectations (presentation only): `regression/gunslinger_pixel.gd` isolation no longer expects shotgun pellets to keep the legacy sphere/trail; the same single check now asserts they are never Gunslinger-styled and belong to the Scattergunner renderer (check count unchanged). Shrapnel shard nodes now carry the shared pixel-shadow plane (`ShrapnelField.shared_shard_mesh()`), so the existing ownership/naming/footprint checks in `character_skill_expansion(_visual).gd` apply unchanged. `regression/arena_composition.gd`: the single "Ultimate controller follows combat" check now expects exactly one UltimateController and one CombatController `trigger_fired` listener (no duplicates) and no Ultimate listener on `follow_up_fired`, instead of one connection in total. Numeric checks are not a listening or visual approval.

## Gunslinger Pixel (attack VFX + report routing)

Three suites cover `scripts/presentation/gunslinger_pixel_art.gd` / `gunslinger_pixel_fx.gd`, the hooks in `bullet.gd`, `combat_controller.gd`, `player.gd`, `attack_payload.gd`, `powder_marks.gd`, `arena.gd` and the cues `gun_shot`, `gun_shot_hot`, `powder_blast`. Same lease/SHA-256/section/exit-code conventions as the lava suites (autoloads from `/root`, no autoload-bound static types). Gameplay balance stays covered by `gunslinger_balance`, `character_balance` and `character_skill_expansion`; these suites assert the presentation boundary and that it changes no gameplay fact.

```
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/regression/gunslinger_pixel.gd
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/gunslinger_pixel_visual.gd -- --out=<absolute folder>
<godot_console.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility --script res://tests/visual/gunslinger_pixel_visual.gd -- --out=<other absolute folder>
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/gunslinger_pixel_audio.gd -- --out=<absolute folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/gunslinger_pixel.gd` (atlas cells, sizes, octants, palette channels, ground cell rule, caches; ownership stamp; real triggers: one muzzle/report per Split Shot, hot muzzle + report, Hot+Crit+Pierce+Ricochet on one real bullet, mid-flight loadout change incl. Dragon Breath; real Powder mark/blast; Steady ring; Scattergunner/Reaper isolation; pause, dense-volley budget overflow with every contact accepted, huge step, travel, secured, result, Restart; far origin at home, +5216 and -6304: custom_aabb encloses every live owned projectile and every drawn quad corner read back from the MultiMesh, same real damage everywhere). **Real renderer required, no `--headless`**: the quad corners are GPU-side MultiMesh buffer readbacks, and the headless/dummy server returns identity transforms for every instance, so all 12 corner checks would fail falsely. Launched headless, it prints `GUNSLINGER PIXEL UNSUPPORTED ...` and a failing summary and exits 2 before any lease, setting or scene change. Mandatory gate: Forward+ (the default renderer), `--fixed-fps 60` recommended | art 35, ownership 8, arena 26, powder 11, steady 9, isolation 7, lifecycle 13, farorigin 26 (+1 teardown) | `GUNSLINGER PIXEL CHECKS=N FAILURES=0 sections=8/8` |
| `visual/gunslinger_pixel_visual.gd` (real arena; tree paused, time only via real physics steps or `CombatController.advance_effects`; 1280x720 + 640x480 windowed; 15 named stills per size, a 12 fps sequence and `manifest.json`; ~20 s load case as `info:` only) | shots 14, powder 8, steady 4, heavy 8, sequence 3, load 6 | `GUNSLINGER PIXEL VISUAL captures=N checks=N failures=0 sections=6/6` (captures=0 headless) |
| `audio/gunslinger_pixel_audio.gd` (routing, PCM shape/headroom, real-arena report per trigger, real GameAudio throttles and saturation priority, 8 one-shots + 2 mixes + manifest) | - | `GUNSLINGER PIXEL AUDIO files=10 CHECKS=N FAILURES=0` |

Changed existing expectation (presentation only): `regression/character_skill_audio.gd` now expects a hot-only Gunslinger trigger to play ONE `gun_shot_hot` instead of `gun_shot` at 0.78; its steady + hot "exactly one report" check also counts `gun_shot_hot`. Numeric checks are not a listening or visual approval.

## Lava Columns + Poison Bubbles (pixel art for boss_slam / boss_pulse / infectious_puddle)

Three suites cover the presentation pass (`scripts/hazards/hazard_pixel_art.gd`, `scripts/hazards/hazard_pixel_view.gd`; the hook in `infectious_puddle.gd`, the stale-cue guard and accepted-cue pop sync in `hazard_field.gd`, five reworked SoundBank cues). Same lease/SHA-256/section/exit-code conventions as the Pursuer suites: all four persistence leases, autoloads fetched from `/root`, production scripts loaded at runtime (no autoload-bound static types), `SECTION <name> checks=N` totals, `FAIL: SECTION INCOMPLETE` below a minimum, exit 1 on any failure. Gameplay contracts are asserted against the shipped data (ids, times, radius + contact margin, caps, cue routing), never against the new art constants.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/lava_poison_pixel.gd
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/lava_poison_pixel_visual.gd -- --out=<absolute folder> [--with-1152]
<godot_console.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility --script res://tests/visual/lava_poison_pixel_visual.gd -- --out=<other absolute folder>
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/lava_poison_pixel_audio.gd -- --out=<absolute folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/lava_poison_pixel.gd` (atlases/ground cache; a bare HazardField per target id at every WARNING/ACTIVE/FADING boundary incl. look, foot anchoring, hidden-ground footprint, bubbles inside the disc, large delta without stale cue, eviction + node cap, non-target/shaped isolation; the REAL Plague Slam: styles, 0.6 s beat, one slam cue, six pulses -> one cue, safe ring never touched or hidden, pause freeze, boss death eviction without later cue; REAL Bloated deaths: cap 6, hiss, 1.6 s ambient, one featured pop per ACCEPTED cue) | art 30, field 120, slam 16, bloated 10 | `LAVA POISON PIXEL CHECKS=N FAILURES=0 sections=4/4` |
| `visual/lava_poison_pixel_visual.gd` (real boss slam + real Bloated deaths + a real Cure/Shards in the safe ring; tree paused, field clock stepped to named offsets; 1280x720 and 640x480 (+1152x648 with `--with-1152`); 12 fps clip frames and `manifest.json` at 1280x720; ~20 s load case with frame-time percentiles / draw calls as `info:` only) | slam 40, poison 4, dense 6, load 5; 11 captures per size + 19 clip frames | `LAVA POISON PIXEL VISUAL captures=N checks=N failures=0 sections=4/4` (captures=0 headless) |
| `audio/lava_poison_pixel_audio.gd` (routing + data wiring, PCM bounds/shape, the real GameAudio throttle, 6 one-shots + 2 mixes + manifest for listening) | - | `LAVA POISON PIXEL AUDIO files=8 CHECKS=N FAILURES=0` |

Notes: the visual suite freezes the boss in its windup pose while it steps the HazardField; the manifest says so. Offline audio mixes copy GameAudio's group throttle/voice limits but not pitch jitter, the 16-voice pool or the bus limiter (an over-ceiling mix is scaled and the gain recorded). Numeric checks are not a listening or visual approval. No existing suite referenced the replaced smooth disc/ring/sphere nodes of these three ids, so no existing expectation was changed; `saint_pool`, the Pursuer pieces and the Grave Quake keep the original visuals.

## Startup Intro (signet before the Title, once per launch)

Two suites cover the startup intro (`scenes/ui/menus/startup_intro.tscn`, the application `main_scene`, routing to `title_screen.tscn`). Same lease/SHA-256/section/exit-code conventions as the Pursuer suites: all four persistence leases before the first scene, autoloads fetched from `/root`, `SECTION <name>` markers with `SECTION <name> checks=N` totals, a section below its minimum fails as `FAIL: SECTION INCOMPLETE`, exit 1 unless every section completed with zero failures. Timing in the regression suite is engine time (sum of process deltas), so it also holds with `--fixed-fps`. Neither suite is started with `--debug-arena`; the debug section injects it through the intro's `launch_args`. The regression suite sets the root view to 1280x720 before the first scene (headless otherwise starts with an undefined size), parks every synthetic pointer event at (1272, 712) in the bottom-right margin, and restores the original root/window size at the end. Title buttons grab focus on `mouse_entered`, and until the first container sort they all sit at the Title's origin, so a top-left park would hover them. The suite asserts the real pointer (`root.get_mouse_position()`, strictly when headless), the viewport's hovered control, the pre-layout menu rects and the recorded hover/focus history. It prints `DIAG title pre-layout ...` once and a `DIAG hover|focus ...` line for every Title hover and every focus move away from Start. If focus is not on Start, the fresh Enter/A is recorded as a failure and not sent, so Quit cannot end the run before the summary. If Quit is activated anyway, `STARTUP INTRO ABORTED ...` is printed. The visual suite sets windowed mode and re-verifies the window/root size before every capture, including after the intro -> Title change. Each PNG must have exactly the requested pixel size. A wrong-sized frame fails and is saved only as `<name>.INVALID-<W>x<H>.png`.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/startup_intro.gd
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/startup_intro_visual.gd -- --out=<absolute folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/startup_intro.gd` (real intro and Title scenes; `Input.parse_input_event` skips by Enter/Space, left/right/middle mouse and pad Start/A; ignored releases, echoes, modifiers, pointer, wheel, drift, trigger and stick; held Space/A across the bounded release handoff; focus loss; skip-first and timeout-first same-frame races; external replacement; `--debug-arena` forwarding; direct and character-select returns without a replay) | config 30, timeout 20, keyboard 20, mouse 16, joypad 17, ignored 20, race 9, focus 6, debug_route 10, lifecycle 7 | `STARTUP INTRO checks=N failures=0 sections=10/10` |
| `visual/startup_intro_visual.gd` (intro captured during its hold at full signet opacity, then the Title it opens, at 1280x720, 1152x648 and 640x480; layout checks also headless, pixel checks only with a rendering device) | intro 51, title 30; 6 captures `intro-<size>`, `title-<size>` | `STARTUP INTRO VISUAL captures=6 checks=N failures=0 sections=2/2` (captures=0 headless) |

Intentional change elsewhere: the Title's `COIL PROJECT / TEAM 10` heading (`Eyebrow`) was removed; no existing suite referenced it. Its `.po` entries are left untouched (unused).

## Desert Dunes Balance (pacing and combination review; fixtures only)

Four suites measure Desert Dunes pacing and enemy / hazard combinations. Same lease/SHA-256/section/exit-code conventions as the Pursuer suites. They measure and pin contracts. They are NOT a balance verdict and tune nothing. Measurement lines (`CLOCK`, `PAIR`, `LATE`, `MIX`, `BUDGET`, `HAZARD`, `GRAVITY`, `MATRIX`, `LOAD`) are information for balance review and are never asserted.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/desert_dunes_balance_models.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/regression/desert_dunes_balance_gameplay.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/regression/desert_dunes_balance_load.gd
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/desert_dunes_balance_visual.gd -- --out=<folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/desert_dunes_balance_models.gd` (pure: pacing vs real clock per mode, paired introductions, late-mix shares, seeded mix with a SYNTHETIC attrition hypothesis, concurrency/hazard limits, purity scan) | clocks 50, pairs 13, late_mix 26, mix 28, limits 17, purity 7 | `DESERT DUNES BALANCE MODELS checks=N failures=0 sections=6/6` |
| `regression/desert_dunes_balance_gameplay.gd` (real arenas: clocks in 3 modes, Tank+Scorpion / Bloated+Vulture, shared budget + Jackals + Survive 5 Min ring, clustered Bloated deaths vs boss markers / Pursuer ring / Gravity Core, 3 characters x NONE/slot 1/slot 2 + timed-mode rows) | clocks 43, pairs 13, budget 14, hazards 27, matrix 89 | `DESERT DUNES BALANCE GAMEPLAY checks=N failures=0 sections=5/5` |
| `regression/desert_dunes_balance_load.gd` (one bounded 30 s scenario: a 232-actor late-mix crowd + 8-Bloated bursts; wall time and engine busy time per step, NOT CPU time, not a full-run benchmark) | load 12 | `DESERT DUNES BALANCE LOAD checks=N failures=0 sections=1/1` |
| `visual/desert_dunes_balance_visual.gd` (real scenes; PNGs only with a rendering device) | captures 15; 10 captures | `DESERT DUNES BALANCE VISUAL captures=10 checks=N failures=0 sections=1/1` (captures=0 headless) |

## Survive 15 Min (mode id 2, list timeline, two midbosses, Pursuer finale)

Two suites cover the mode (design: [`README.md` "Survive 15 Min"](../README.md#survive-15-min)). Same lease/SHA-256/section/exit-code conventions as the Pursuer suites: all four persistence leases before the first scene, every progress lease a `MemoryProfileStore`, autoloads fetched from `/root`, `SECTION <name>` markers with `SECTION <name> checks=N` totals, a section below its minimum fails as `FAIL: SECTION INCOMPLETE`, exit 1 unless every section completed with zero failures. The models suite is pure (no scene, no autoload identifier; checked by a source scan).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/survival15_models.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/survival15_gameplay.gd
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/survival15_models.gd` (pure: RunModePolicy, BossSchedule SURVIVAL PLAN, list TimedEventSchedule/TimedEventModel, per-obelisk reward ledger, ProgressRun/ProgressMetrics facts, shipped catalog, purity scan) | policy 24, plan 26, skips 18, loss_retry 18, relief 10, survival5 12, timeline 40, obelisk 12, facts 22, catalog 18, purity 7 | `SURVIVAL15 MODELS checks=N failures=0 sections=11/11` |
| `regression/survival15_gameplay.gd` (real non-fixture arenas through the ONE kill pipeline: composition, midboss chests, the secured Pursuer finale with the saved Necropolis unlock, spoof/taint/Survive 5 Min refusals, ring reservation / deferral / cohort hold, Survive 5 Min + Endless compatibility, 3 characters x NoUltimate/Ultimate, EN/DE/PL + 640x480 + technical end) | composition 20, midbosses 19, finale 34, spoof 16, timeline 26, compat 20, characters 30, presentation 50 | `SURVIVAL15 GAMEPLAY checks=N failures=0 sections=8/8` |

The gameplay suite places the pure active clock right before a boundary and then drives real `Arena.advance_frame` / director / timeline steps (the convention of the boss suites); every kill is a real `Enemy.take_attributed_hit` death. It asserts functional contracts only; it is not a balance, pacing or load measurement and prints none.

A load adapter runs the Gravebound Pursuer load measurement in this mode (fixture-advanced boundaries, a scripted bot; not a player run or a balance guarantee):

```
<godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/regression/survival15_load.gd
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/survival15_load.gd` (extends `gravebound_pursuer_load.gd` in mode 2: a full 240-actor crowd around the attacking finale hunter on every physics step; three bot fights against the genuine 90000 HP Pursuer with 28800 HP planned stage-2 Abomination baselines; prints `STRESS`/`FIGHT` lines) | stress 12, fights 18 | `GRAVEBOUND PURSUER LOAD checks=N failures=0 sections=2/2` |

Stress accounting (header of the suite): the crowd measured right after each step's top-up (POST, the crowd that physics tick simulates, counted exactly as the shipped cap counts it) must be exactly 240 on every step and never above it. Every actor that enters or leaves the Enemies container is recorded as it happens: detached by the director (must equal its thinning / replacement counters), freed after a genuine death, or freed alive (distance cleanup). The count before the top-up (PRE) must equal the previous POST minus the recorded exits plus the game's own entries, the top-up must place exactly the shortfall, and every recorded death must have left the container or still be a dying body. PRE, its minimum and the living / dying split are printed, not bounded: real kills legitimately take more than a few actors per step. The fight expectations use the x100 enemy-health unit (Pursuer 90000, stage-2 Abomination 18000 x 1.6 = 28800).

Intentionally changed expectations elsewhere (commented in the suites): `regression/achievement_icon_slots.gd` (16 shipped achievements, `survival15_victory` appended with `ACH_GRAVE_SURVIVOR`), `regression/progression_profiles.gd` (the appended achievement id).

## Reward Presentation (chest reveal + permanent unlock notices, RunFlow REVEAL = 11)

Seven suites cover the reward reveal. The six main suites follow the Pursuer lease/SHA-256/section/exit-code conventions: all four persistence leases before the first scene, every progress lease a `MemoryProfileStore`, autoloads (and autoload-dependent classes) reached at runtime, `SECTION <name>` markers with `SECTION <name> checks=N` totals, a section below its minimum fails as `FAIL: SECTION INCOMPLETE`, exit 1 unless every section completed with zero failures. The additional edge suite uses four persistence leases and a nonzero exit on any failed or incomplete check. The models suite is pure (no scene; the three models are preloaded scripts without autoload identifiers, checked by a source scan).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/reward_presentation_models.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/reward_presentation_edges.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/reward_presentation_gameplay.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/reward_presentation_unlocks.gd
<godot_console.exe> --path . --audio-driver Dummy --fixed-fps 60 --max-fps 60 --script res://tests/regression/reward_presentation_load.gd
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/reward_presentation_visual.gd -- --out=<folder>
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/reward_presentation_audio.gd -- --out=<absolute folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/reward_presentation_edges.gd` (edge counterexamples: nested offer/getter/completion snapshots, shared Texture2D identity, immutable reservation ownership, token-owned compact-banner suspension and remaining-time preservation) | 28 checks minimum | `REWARD PRESENTATION EDGES checks=N failures=0` |
| `regression/reward_presentation_models.gd` (pure: bounded queue, notice builder, chest/unlock views, timing/cue plan, artwork binding, purity scan, EN/DE/PL catalog coverage) | queue 44, notices 32, chest 42, unlock 20, timing 38, art 12, purity 10, strings 40 | `REWARD PRESENTATION MODELS checks=N failures=0 sections=8/8` |
| `regression/reward_presentation_gameplay.gd` (real Arena: real E / controller A on real reserved chests, exactly-once payouts through reveal/Skip/Continue/input spam, chest variants, modal exclusion, freeze, Escape, controller disconnect, Timed SECURED finale, Result/Title/Restart lifecycle, cues) | transaction 34, pad 10, variants 31, exclusion 24, freeze 9, escape 7, disconnect 5, secured 13, lifecycle 16, audio 12 | `REWARD PRESENTATION GAMEPLAY checks=N failures=0 sections=10/10` |
| `regression/reward_presentation_unlocks.gd` (the genuine hunter defeat: Sun Lance + hunter achievement + Necropolis persisted before Continue, revealed once in order, no banner duplicate, language switch, unready guard, duplicates/reload/restart quiet, ineligible/debug/load quiet, same-frame result fallback, overflow fallback, compact achievement + HUD geometry) | genuine 44, restart 6, quiet 10, fallback 8, overflow 6, compact 7 | `REWARD PRESENTATION UNLOCKS checks=N failures=0 sections=6/6` |
| `regression/reward_presentation_load.gd` (20,000-operation queue churn, 40 real chest reveals with interleaved notices in one arena, six Restart cycles; functional bounds, wall clock only as `info:`) | churn 12, chests 12, restarts 14 | `REWARD PRESENTATION LOAD checks=N failures=0 sections=3/3` |
| `visual/reward_presentation_visual.gd` (real scenes; PNGs only with a rendering device: empty-art chest mid/ready, assigned in-memory test art, Necropolis and Ultimate notices, a 12-card scroll stress, EN/DE/PL at 1280x720 and 640x480 with live language/window changes) | chest 110, necropolis 90, ultimate 80, scroll 30; 21 captures | `REWARD PRESENTATION VISUAL captures=21 checks=N failures=0 sections=4/4` (captures=0 headless) |
| `audio/reward_presentation_audio.gd` (PCM checks of the four cues, the real GameAudio pool rules, audition one-shots/references/mixes + manifest) | pcm 36, pool 12, audition 10 | `REWARD PRESENTATION AUDIO files=11 checks=N failures=0 sections=3/3` |

The lifecycle load suite requires a real rendering device and exits 2 under `--headless`. Godot 4.7.2's dummy backend crashes during repeated upgrade-menu layout; the native crash also occurs with the upgrade UI alone, without the reveal. Run the full 40-chest/six-unlock/six-Restart assertions with the rendered command above. Pure models, input, transactions, persistence and audio retain their separate headless suites.

Intentionally changed expectations elsewhere (commented in the suites; no payout, provenance, save or safety assertion was relaxed): an opened chest now enters `RunFlow.REVEAL` (11) and shows its actual outcome in the reveal instead of the HUD toast. The new support script `tests/support/reward_reveal_fixture.gd` presses the reveal's real Continue (`settle`) and reads the shown text (`text`). Touched: `regression/reward_chests.gd`, `regression/timed_survival_events.gd` and `regression/arena_composition.gd` (the `RewardRevealController` right before the chests, registered as a RunModal), `regression/gravebound_pursuer_progression.gd` (the Necropolis + hunter achievement are ONE rich notice, not two banners), `regression/mastery_pacing.gd` (a live Ultimate grant of the arena's own run is announced by the reveal), `regression/insight_rework.gd`, `regression/mutation_shards.gd`, `regression/victory_music.gd`, `regression/level_up_rerolls.gd`, `regression/scarab_challenge.gd`, `regression/abandoned_caravan.gd`, `regression/input_prompts.gd`, `visual/insight_rework_visual.gd`, `visual/abandoned_caravan_visual.gd`.

## Abomination Escalation (stage >= 2 Dune Abomination: x1.15 walk + Grave Quake)

Five suites cover the escalated Dune Abomination (Grave Quake presentation: [`README.md`](../README.md#dune-abomination-charge-and-grave-quake-pixel-art); the Phase 2 slam orbit: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#escalated-slam-orbit)). Same lease/SHA-256/section/exit-code conventions as the Pursuer suites: all four persistence leases before the first scene, autoloads fetched from `/root`, `SECTION <name>` markers with `SECTION <name> checks=N` totals, a section below its minimum fails as `FAIL: SECTION INCOMPLETE`, exit 1 unless every section completed with zero failures. The models suite is pure (no scene, no autoload identifier).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/abomination_escalation_models.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/regression/abomination_escalation_gameplay.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/regression/abomination_escalation_load.gd
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/abomination_escalation_visual.gd -- --out=<folder>
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/abomination_escalation_audio.gd -- --out=<absolute folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/abomination_escalation_models.gd` (pure: `AbominationEscalation.plan_quake()`, `HazardShape`, patterns, shared data) | tuning 40, stage_gate 16, geometry 30, timeline 10, corridors 14, wall_clip 10, shape_override 10, enums_data 14, shared 14 | `ABOMINATION ESCALATION MODELS checks=N failures=0 sections=9/9` |
| `regression/abomination_escalation_gameplay.gd` (real arenas: 300/600/900/1200 schedule with kills, Survival retry, Saint/Pursuer identity, selection, a real quake on the field's clocks, real walk-outs for all three characters, wall clip, cleanup, pause/choice/travel/relocation, cures-first, Sand Step, weapons/bleed/six Ultimates, Last Harvest) | schedule 30, survival 7, identity 16, selection 14, quake 32, corridors 15, wall_clip 6, cleanup 14, flow 15, judge 6, damage 20 | `ABOMINATION ESCALATION GAMEPLAY checks=N failures=0 sections=11/11` |
| `regression/abomination_escalation_load.gd` (constant 240 actors around a quaking stage-2 boss; functional per-step budgets; wall-clock samples only as `info:`) | stress 16, lifecycle 6, timing 2 | `ABOMINATION ESCALATION LOAD checks=N failures=0 sections=3/3` |
| `visual/abomination_escalation_visual.gd` (real scenes; PNGs only with a rendering device) | bodies 10, quake 14, hud 24; 13 captures | `ABOMINATION ESCALATION VISUAL captures=13 checks=N failures=0 sections=3/3` (captures=0 headless) |
| `audio/abomination_escalation_audio.gd` (listening fixture: 2 one-shots, 6 references, 4 mixes + manifest; PCM and routing checks) | - | `ABOMINATION ESCALATION AUDIO files=12 failed=0 checks=N` |

Intended semantic change elsewhere (no assertion edited): `regression/gravebound_pursuer_load.gd` fights "the actual stage-2 (600 s) Dune Abomination" as its comparison baseline; that boss is now the ESCALATED one, so the printed baseline `FIGHT` numbers change. Its only baseline assertion is the boss's health, now 28800 HP in the x100 enemy-health unit (`docs/HEALTH_DAMAGE.md`).

## Gravebound Pursuer (guaranteed Endless hunter, Necropolis unlock)

Six suites cover the Gravebound Pursuer (design: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#gravebound-pursuer-guaranteed-endless-hunter-and-future-worlds)). The same lease/SHA-256/section/exit-code conventions as the Ultimates suites below apply.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/gravebound_pursuer_models.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/gravebound_pursuer_gameplay.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/gravebound_pursuer_progression.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --fixed-fps 60 --script res://tests/regression/gravebound_pursuer_load.gd
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/gravebound_pursuer_visual.gd -- --out=<folder>
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/gravebound_pursuer_audio.gd -- --out=<absolute folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/gravebound_pursuer_models.gd` (pure; no scene) | boundaries 22, pending 14, clock_jumps 8, loss_retry 16, survival 8, rules 16, shapes 30, ring_gaps 10, entry_policy 14, facts 16, catalog 8 | `GRAVEBOUND PURSUER MODELS checks=N failures=0 sections=11/11` |
| `regression/gravebound_pursuer_gameplay.gd` (real arenas; schedule, arrival, pending, all attacks, phase 2, displacement, pause/cleanup, lost/retry, damage by all characters and Ultimates, Survival) | schedule 14, arrival 14, pending 14, attacks 34, phase2 10, no_push 8, pause_clean 12, lost_retry 16, damage 22, survival 8 | `GRAVEBOUND PURSUER GAMEPLAY checks=N failures=0 sections=10/10` |
| `regression/gravebound_pursuer_progression.gd` (real non-fixture arena, memory profile stores; reward/unlock once, provenance, profiles, menu, entry gate) | genuine 26, restart 6, spoof 14, profiles 14, menu 28, entry 10 | `GRAVEBOUND PURSUER PROGRESSION checks=N failures=0 sections=6/6` |
| `regression/gravebound_pursuer_load.gd` (Endless: a full 240-actor crowd around the attacking hunter on every physics step; three bot-driven fights against the genuine 90000 HP Pursuer with 28800 HP stage-2 Abomination baselines; prints `STRESS`/`FIGHT` lines) | stress 12, fights 18 | `GRAVEBOUND PURSUER LOAD checks=N failures=0 sections=2/2` |
| `visual/gravebound_pursuer_visual.gd` (real scenes; PNGs only with a rendering device) | fight 14, necropolis 10 (normal Character Select EN/DE/PL + EN 640x480, before and after the unlock, with the confirmed-world summary and WITHOUT Necropolis unlock lines; a refused forged Necropolis Play with its reason); 17 captures | `GRAVEBOUND PURSUER VISUAL captures=17 checks=N failures=0 sections=2/2` |
| `audio/gravebound_pursuer_audio.gd` (listening fixture: 11 one-shots, 4 references, 3 mixes + manifest) | - | `GRAVEBOUND PURSUER AUDIO files=18 failed=0 checks=N` |

The load suite's stress accounting follows the same rules as `regression/survival15_load.gd` (see its header and the Survival15 section above). The crowd measured right after each step's top-up (POST) must be exactly 240 on every step and never above it. Every exit from or entry into the Enemies container is recorded: detached by the director (must equal its thinning / replacement counters), freed after a genuine death, or freed alive. PRE, the count before the top-up, must equal the previous POST minus the recorded exits plus the game's own entries. The top-up must place exactly the shortfall, and every recorded death must have left the container or still be a dying body. PRE (`live_min` / `pre_min`) is printed, not floored, because real kills plus the event thinning legitimately remove more than a few actors in one step. The fight expectations use the x100 enemy-health unit (Pursuer 90000, stage-2 Abomination 28800).

Intentionally changed expectations elsewhere (commented in the suites): `regression/arena_composition.gd` and `regression/timed_survival_events.gd` (the `HunterBossController` after the optional boss), `regression/achievement_icon_slots.gd` (15 achievements, a fifth locked Necropolis Content row), `regression/progression_wiring.gd` (Content `4 / 5`), `regression/progression_profiles.gd` (the appended achievement and the registered, unready Necropolis).

## Unlockable Ultimates

These suites cover the Ultimates (design: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#ultimates); player view: [`README.md`](../README.md#unlockable-ultimates)). All take the four persistence leases (`GameInput`, `GameLocale`, `GameAudio.debug_persistence_leases`, `GameProgress`) before the first scene, compare the real input/locale/audio/progress files by SHA-256 at the end, fetch autoloads from `/root` at runtime, print `SECTION <name>` markers with `SECTION <name> checks=N` totals, fail a section below its minimum as `FAIL: SECTION INCOMPLETE`, and exit 1 unless every section completed with zero failures.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/ultimates_models.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/ultimates_gameplay.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/ultimates_load.gd
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/ultimates_visual.gd -- --out=<folder>
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/ultimate_playtest_rework.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/dragon_breath_damage.gd
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/ultimate_playtest_visual.gd -- --out=<folder>
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/ultimate_playtest_audition.gd -- --out=<absolute folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/ultimates_models.gd` (no gameplay scenes; input fixtures under `tests/output/ultimates_models/`, deleted at the end) | catalog 64, charge 25, bridge 16, unlocks 24, persistence 15, emitter 22, service 25, input 35 (economy: see Meta Economy) | `ULTIMATES MODELS checks=N failures=0 sections=8/8` |
| `regression/ultimates_gameplay.gd` (real arenas, the real `ultimate` action) | loadout 21, charge 14, sun_lance 18, gravity_core 22, crossfire 17, dragon 23, titan 18, harvest 21, attribution 11, lifecycle 32, economy 20 | `ULTIMATES GAMEPLAY checks=N failures=0 sections=11/11` |
| `regression/ultimates_load.gd` (one scenario per Ultimate, a constant crowd of 240 living enemies at the shipped cap, every physics step sampled against declared nonzero budgets; `info:` lines are informational wall-clock timings, never asserted) | sun_lance 15, gravity_core 15, crossfire 18, dragon_breath 20, titan_scythe 15, last_harvest 17 | `ULTIMATES LOAD checks=N failures=0 scenarios=6/6` |
| `regression/ultimate_playtest_rework.gd` (playtest rework: real triggers, collisions, accepted deaths, the production contact judge, GameAudio's voice pool) | sun_lance 9, crossfire 20, dragon_ignition 10, dragon_death 30, dragon_audio 16, cast_audio 6, harvest 24, cleanup 12, stress 9 | `ULTIMATE PLAYTEST REWORK checks=N failures=0 sections=9/9` |
| `regression/dragon_breath_damage.gd` (deterministic NONE-vs-Dragon measurement in the real Arena; five scenarios; reports `DAMAGE ...` and `COMPARE ...` lines, asserts only identical setups, real burn damage in the clustered survivor case and the bounds) | five scenario pairs | `DRAGON DAMAGE FIXTURE scenarios=5 checks=N failures=0` |
| `visual/ultimate_playtest_visual.gd` (Ultimate Pixel contracts: Crossfire tracers at three colour frames and in a crowd, Dragon shells/burns/death burst, Titan normal vs the attached giant crescent with the measured tip and cut arc, the Sun Lance barrage at 1 s and 4.8 s) | crossfire 12, dragon 10, titan 6, sun_lance 5; 23 captures | `ULTIMATE PLAYTEST VISUAL captures=23 checks=N failures=0 sections=4/4` |
| `audio/ultimate_playtest_audition.gd` (listening fixture: 9 one-shots, 2 references, 5 mixes + manifest) | - | `ULTIMATE PLAYTEST AUDITION files=16 failed=0` |
| `visual/ultimates_visual.gd` (real CharacterSelect, HUD and arenas; captures only with a rendering device, checks also headless) | select 84, hud 24, effects 30; 16 captures: `select-<en/de/pl>-<1280x720/640x480>`, `hud-ready-<keyboard/playstation>`, two `hud-full-<keyboard/playstation>-640x480` builds (five skills + three mutations), `effect-<id>` for all six | `ULTIMATES VISUAL captures=16 checks=N failures=0 sections=3/3` |

Intentionally changed expectations elsewhere (commented in the suites): `regression/arena_composition.gd` expects the `UltimateController` right after combat (wired once, NONE on a fresh profile), and `validation/presentation_validation.gd` expects a character card's Down neighbour to be the selected loadout option, which leads down to Play.

## Meta Economy (Coins, Skill Points, one-time mastery migration)

Contract: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#meta-economy). Reimport first (`--import`): the scripts need their `.gd.uid` sidecars. The retired mastery rules (`scripts/ultimates/mastery_rules.gd`) and their `regression/mastery_pacing.gd` suite no longer exist (the `bridge` section of `ultimates_models.gd` asserts the script is gone); their migration coverage lives in `meta_economy.gd`. Same lease / SHA-256 / section / exit-code conventions as the Ultimates suites; every profile store is an in-memory `MemoryProfileStore` (or the failure-injecting fixture).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/meta_economy.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/meta_economy_gameplay.gd
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/meta_economy_visual.gd -- --out=<absolute folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/meta_economy.gd` (pure models, codec, store, service; no gameplay scene) | **Current contract (Coin Rewards):** kills, seconds and bosses settle Skill Point units only; every former kill / time / boss Coin expectation is 0, the legacy Coin-second remainder is inert, and Coins come only from verified claims (`MetaEconomyRules.credit_coin_claim`); point, codec, migration and store expectations are unchanged. rates 32 (the four worked examples, cross-run Coin-second (inert since Coin Rewards) and point-unit fractions, mixed migration + runtime fractions, per-character isolation with a global Coin sum, no 600-kill / 10-min / 3-boss cap, a 2-hour Endless run, saturation, negative / forged / bounded inputs, SATURATED lifetime telemetry with a spent wallet still credits verified Coin claims and earns points and the run receipt states them), settlement 18 (watermark idempotence: repeated, stale, reordered and replayed facts, receipt, frozen character, NaN / INF / string facts, a verified boss without currency eligibility pays nothing and result boss totals never feed `economy_bosses`), codec 28 (schema 2 round trip, seventeen strict-rejection cases incl. older / negative / fractional / string / missing section version, receipt XP above the schema-1 bound and amounts above the economy bound, a NEWER section version is FUTURE_SCHEMA, foreign still wins, 3,000,000,000 Coins and the bound itself round-trip exactly, future schema, foreign owner before migration), migration 54 (0 / 100 / 3000 / 54300 XP per character, three characters mixed, recorded earlier-curve grant kept, boss / Survival / level-5 rights restored, 2999 / 985 XP / global boss count never unlock, unknown ids, determinism, receipt == credits, 3 x 1,000,000,000 XP = exactly 3,000,000,000 Coins / 5,000,000 points each and keeps earning, a FULL 256-id unlock map keeps all 6 rights via the receipt plus every unknown id across the round trip), store 22 (schema-1 primary migrated once, saved as schema 2, unreadable primary -> backup migrated once, newer temp wins without adding copies, failed / truncated save and retry never pay twice, future / foreign never written, a newer economy section in the primary / temp / backup is read-only, never quarantined or overwritten), service 22 (quiet migrated load, live settlement + receipt + schema-2 save, reload never re-migrates, tainted / stale / duplicate / late facts, read-only incl. a newer economy section, lease restore) | `META ECONOMY checks=N failures=0 sections=6/6` |
| `regression/meta_economy_gameplay.gd` (real composed arenas through the ONE kill pipeline) | families 22 (eleven player damage families = one Coin ROLL each and no automatic Coin (Coin Rewards), unattributed / summoned / optional-boss / debug provenance never roll, a replayed death rolls only once, 12 units per kill), boss 14 (a REAL BossDirector scheduled boss: +2 points at the kill, no Coins at the kill, its reward chest owes exactly one 100-Coin claim (Coin Rewards), no extra kill Coin, no Sun Lance unlock (skill trees sell Ultimates), no second Ultimate; bleed and Ultimate boss kills pay +2 once and owe their 100 Coins in the chest; an unattributed `NONE` or debug-excluded boss death is a verified boss victory but pays nothing), input 6 (real HELD fire on regular enemies qualifies time, exact live settlement, bounded settlement work, the wallet holds only collected pickups, global Coins / per-character points), lifecycle 13 (runtime checkpoint save, result readout = receipt, duplicate result / Title / Restart add nothing, reload of the same store, lost run keeps its kill units (no kill Coin), debug fixture earns nothing and rolls no Coin) | `META ECONOMY GAMEPLAY checks=N failures=0 sections=4/4` |
| `visual/meta_economy_visual.gd` (real CharacterSelect + Loadout dialog, real Arena result, real Progress screen; a schema-1 veteran fixture migrated by the real codec; EN/DE/PL at 1280x720 and 640x480; layout checks also headless, PNGs only with a rendering device: `select-*`, `select-*-loadout`, `result-*`, `progress-*`) | select 48, result 30, progress 18 (+1 size check per capture) | `META ECONOMY VISUAL captures=N checks=N failures=0 sections=3/3` (captures=0 headless) |

Intentionally changed expectations (each place carries a `CHANGED CONTRACT` comment; no unrelated assertion was relaxed):

| Suite | Changed expectation |
|---|---|
| `regression/ultimates_models.gd` | `mastery` section replaced by `bridge` (no live second rule, legacy XP unlocks nothing, rates); catalog second rule `UNLOCK_RETAINED` (minus the removed level-5 constant check); charge: a qualified second needs a direct hit AND input (+2 checks incl. AFK); unlocks: retained grant and `apply_boss_evidence` replace the level-5 / XP-watermark checks; persistence: schema 2 economy round trip (+1 negative-wallet check); emitter / service: cumulative economy facts, Coins and points instead of XP, no capped runs, no live second unlock |
| `regression/ultimates_gameplay.gd` | `mastery` section renamed `economy` (20): provenance stamps instead of `mastery_excluded`, real held fire, an AFK check, Coins / points / receipt instead of XP; `direct_kills` reads `Arena.direct_weapon_kills` |
| `regression/ultimate_pixel.gd` | `direct_kills` reads `Arena.direct_weapon_kills` (same classification) |
| `regression/loadout_mastery_modal.gd` | wallet readout instead of mastery level / XP bar / 15 reward cards / stat-bonus switch; the second option via a recorded grant |
| `visual/ultimates_visual.gd` | 420 Coins / 3 Skill Points readout and the not-available-yet hint instead of mastery level 2 / 15 and the level-5 hint |
| `regression/reward_presentation_models.gd` | the second option's notice reason is retained progress, not a mastery level |
| `regression/progression_profiles.gd`, `regression/combat_identity_progression.gd`, `regression/gravebound_pursuer_progression.gd` | schema version 2 (economy section; future-schema fixtures patch version 2) |
| `regression/gravebound_pursuer_gameplay.gd` | `is_reward_target` instead of `is_mastery_target` |
| level-5 fixtures (`abomination_escalation_gameplay`, `desert_dunes_balance_gameplay`, `dragon_breath_damage`, `gravebound_pursuer_gameplay`, `survival15_gameplay`, `ultimate_playtest_rework`, `ultimates_load`, `support/ultimate_pixel_fixture`, `visual/desert_dunes_balance_visual`, `visual/ultimate_playtest_visual`, `visual/ultimates_visual`) | the second option is seeded by its recorded `ultimate.<id>` grant (its only retained-grant path) instead of 3000 mastery XP |

## Skill Trees

Contract: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#skill-trees). Reimport first (`--import`); the scripts ship hand-written `.gd.uid` sidecars (replace them with importer-generated ones if the resource-path suite rejects them). Same lease / SHA-256 / section / exit-code conventions as the Meta Economy suites; every profile store is an in-memory `MemoryProfileStore` or the failure-injecting `fixtures/faulty_memory_profile_store.gd`.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/skill_trees.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/skill_trees_gameplay.gd
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/skill_trees_visual.gd -- --out=<absolute folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/skill_trees.gd` (pure models, codec, migration, store, service; no gameplay scene) | catalog 30 (five nodes per character, stable ids, costs 1/2/3 x3 + 6 + 8 = 32, totals, paths 7 / 9, prerequisite rank 1, the existing slot-0/1 Ultimates, no placeholders, EN/DE/PL texts), rules 40 (rank-by-rank purchases with that character's points only, exact ledger, byte-identical refusals: prerequisite / unknown / foreign / unknown character / maxed / owned / insufficient, Coins and other characters never pay, telemetry and remainders untouched, a full tree = 32, isolated immutable snapshots, clamped out-of-catalog ranks, views), respec 24 (exact paid refund, lifetime and Coins unchanged, repeated respec refused, retained rights refund 0 and stay, no free prerequisite, paid-ledger price change, unknown nodes preserved, beyond-earned / bound overflow refused unchanged, spend/refund primitives), codec 22 (schema 3 round trip, fifteen strict rejections, a newer tree section is FUTURE_SCHEMA, foreign first, a future section is never called damage), migration 34 (schema 2: economy section value-identical, recorded / imported / boss-bridge / Survival rights, second option never from boss evidence, aggregates nothing, full 256-id map, determinism, no re-run; schema 1 directly incl. 3 x 1,000,000,000 XP and the 256 unknowns + all six rights; fresh schema 3 gets no boss gift), store 18 (schema-2 primary migrated without writing and saved as 3, a newer tree section in primary / temp / backup read-only, failed / truncated / interrupted saves after a purchase and a respec are all-before or all-after, never double-refunded), service 30 (gates: active run, read-only newer section, foreign owner; accepted-pending-save with a failing store and retry; selection sanitizing; retained selection kept; snapshot isolation; Ultimate provenance views; no notices; reload; lease restore) | `SKILL TREES checks=N failures=0 sections=7/7` |
| `regression/skill_trees_gameplay.gd` (real composed arenas, purchases through the real service between runs) | damage 30 (all three characters: REAL attacks x1.06, reference volley once, unchanged count / cadence / bleed fraction / crit, eligibility and previews equal the live stats, no build slot, cross-character isolation, pellets never multiplied, Split Shot divides the boosted budget, neutral bit-exact), walk 8 (real HELD input walks x1.03, Sand Step distance / cooldown / speed unchanged, preview bases), shards 14 (just inside / outside 1.75 x 1.15, Crystal Veins, Resonance capped at 8 m, Cures never pulled, set once), frozen 14 (PLAYING / PAUSED refusals, a mid-run profile write never reaches the Player, second hand-over refused, no RunXP / slot, Restart captures fresh ranks, neutral standalone actors), ultimate 12 (bought Ultimate resolves and freezes, reference D once, respec -> NONE next run, retained selection survives, never sold again, cross-character NONE, no notice) | `SKILL TREES GAMEPLAY checks=N failures=0 sections=5/5` |
| `visual/skill_trees_visual.gd` (real Character Select + Skill Tree dialog; EN/DE/PL at 1280x720 and 640x480; raw keyboard and controller input; layout checks also headless, PNGs only with a rendering device: `tree-fresh-*`, `tree-paid-*`, `tree-respec-confirm-*`, `tree-controller-closed`, `tree-veteran-*`, `tree-read-only`, `tree-save-failed`) | dialog 240 (open by Enter on the focusable button, trapped focus, everything inside / scrollable, resolved texts, real purchases and named refusals, Start / Back / M swallowed, respec confirmation with Cancel default and Escape closing only the top layer, restored opener focus, summary line, tabs, controller A / D-pad / Start / B), profiles 28 (schema-1 veteran: kept Ultimates never charged, respec keeps them; read-only newer section; failing store: accepted-but-unsaved message and retry) | `SKILL TREES VISUAL captures=N checks=N failures=0 sections=2/2` (captures=0 headless) |

Intentionally changed expectations of the skill trees (each place carries a `CHANGED CONTRACT` comment; no unrelated assertion was relaxed):

| Suite | Changed expectation |
|---|---|
| `regression/meta_economy.gd` | schema 3 literals (current schema 3, future fixtures 4 / 5 / 9); the economy assertions themselves are unchanged |
| `regression/progression_profiles.gd`, `regression/combat_identity_progression.gd` | schema version 3 and the `skill_trees` section |
| `regression/ultimates_models.gd` | unlocks: live boss / Survival evidence no longer unlocks (purchase provenance added); persistence: schema 3, Sun Lance seeded by an explicit recorded grant; service: a live boss fact gifts and announces nothing (evidence recorded and saved), then an explicit grant fixture for the gate checks |
| `regression/meta_economy_gameplay.gd` | the real scheduled boss records evidence but does not unlock Sun Lance; with Coin Rewards it pays +2 at the kill and its reward chest owes the 100 Coins |
| `regression/reward_presentation_unlocks.gd` | the genuine hunter kill queues ONE rich notice (the world); no ULTIMATE UNLOCKED notice, no Sun Lance record (all six sections keep their minimums) |
| `regression/loadout_mastery_modal.gd`, `visual/ultimates_visual.gd` | the locked hint names the Skill Tree price (8) and prerequisite; both options of each character via recorded grants |
| boss-evidence fixtures (`abomination_escalation_gameplay`, `desert_dunes_balance_gameplay`, `gravebound_pursuer_gameplay`, `mutation_shards`, `survival15_gameplay`, `ultimate_playtest_rework`, `ultimates_gameplay`, `ultimates_load`, `support/ultimate_pixel_fixture`, `visual/desert_dunes_balance_visual`, `visual/ultimate_playtest_visual`, `visual/ultimates_visual`) | the first option is seeded by an explicit recorded `ultimate.<id>` grant instead of `boss_victory_characters` (the bridge is retired) |

## Shared Progression

Contract: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#shared-progression). Reimport first (`--import`); the scripts ship hand-written `.gd.uid` sidecars. Same lease / SHA-256 / section-minimum / exit-code conventions as the Skill Tree suites; every profile store is an in-memory `MemoryProfileStore` or `fixtures/faulty_memory_profile_store.gd`. Each suite exits 1 on any failure or an incomplete section (a missing arena piece is a `REQUIRED` failure and its section returns early).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/shared_progression.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/shared_progression_gameplay.gd
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/shared_progression_visual.gd -- --out=<absolute folder>
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/shared_progression.gd` (pure models, codec, migration, store, service, build seams) | catalog 50 (ids, costs 4/8, 6, 3/5/7, 4 = 37 + planned 6/10 = 16, values, planned flag, character trees still 32, EN/DE/PL coverage), purchase 30 (mixed payers on one node, payer ledger, owned once, byte-identical refusals: planned / unknown / character node / empty / unknown payer / maxed / insufficient / over-max / full map, Coins / earned / units / character trees unchanged), respec 20 (refund to ORIGINAL payers from the ledger, floors kept and never refunded, rank above a floor, price change, unknown ids preserved, atomic overflow and unknown-payer refusals, repeat refused, both respecs separate), codec 24 (schema 4 round trip, deep copy / equality / emptiness, thirteen strict rejections, newer section / root FUTURE_SCHEMA, owner first), migration 22 (schema 3 / 2 / 1 -> 4: rerolls always, Cistern counter -> pouch rank 1, exact Saint id -> Insight 3, five false-evidence cases, skill tree data exact, 3,000,000,000 Coins + a full 256-id unlock map, deterministic, never re-run, fresh schema 4 gets nothing, frozen constants), store 20 (schema-3 primary migrated without writing, saved as 4, newer section read-only in PRIMARY / TEMP / BACKUP, failed / interrupted saves after a shared purchase and respec all-before or all-after), service 30 (views, planned refusal, frozen capture, active-run and read-only gates, the Cistern chest claim: before the clear / forged key / unknown trial / replay / abandoned / tainted refused, fixed 100 + 2 once, units and watermarks untouched, saturated telemetry still pays, accepted-pending-save and retry), build 38 (build sanitization, skill tree stats bit-exact, RunState pouch / packed Cure binding and snapshot policy, InsightState binding, chest trial claims) | `SHARED PROGRESSION checks=N failures=0 sections=8/8` |
| `regression/shared_progression_gameplay.gd` (real composed arenas) | supplies 60 (3 characters x Endless / Survive 5 / Survive 15 with pouch 3 + Packed Cure bought by different payers; capacity / packed combinations and the retained Cistern floor; pause, level-up, travel, snapshot, second bind never refill; consumption / collection / full pouch / Offering unchanged; buy / respec refused while active and paused; Restart packs one again), insight 22 (Insight 0..3 bound with an empty quest, no Saint; legacy chest level and a forced card grant nothing; snapshot cannot lower it; Survive 5 / 15 stay without optional events at Insight 3; a mid-run profile change reaches only the next run), rerolls 40 (locked on all three characters: button text / header / direct call / button emission / menu request / disabled path change no RNG, offer, version, budget, XP or choice and play no select sound; owned: exactly three across level-ups and a chest level, exhausted not locked, travel keeps, Restart refills; retained legacy right shown kept; no hot-swap; respec + new run relocks), cistern 26 (genuine clear + opening: 100 Coins / 2 points once to the run character, receipt, reveal, result line, no slot / Insight, reopen / replay / forged refused, 1/1 overflow vs a bought pouch storing 2/3, Restart before opening pays nothing, a debug run pays and announces nothing) | `SHARED PROGRESSION GAMEPLAY checks=N failures=0 sections=4/4` |
| `visual/shared_progression_visual.gd` (real Character Select + Skill Tree Shared page and the real level-up modal; EN/DE/PL at 1280x720 and 640x480; raw keyboard and controller; PNGs only with a rendering device: `shared-<locale>-<WxH>`, `shared-respec-<locale>-<WxH>`, `char-respec-en-1280x720`, `shared-readonly-en-1280x720`, `shared-unsaved-de-640x480`, `reroll-locked-<locale>-<WxH>`, `reroll-owned-en-1280x720`) | menu 150 (raw Up / Right / Enter and D-pad / A reach the Shared page from a tab, mixed ownership / kept / planned shown, everything reachable, focus trapped, planned refusal message, payer switch, real purchase with the Reaper's points only, shared respec confirmation with the exact per-payer refund, Cancel default, Escape layers, separate per-character respec, restored opener focus, Start never plays), profiles 8 (read-only, accepted-but-unsaved), reroll 30 (locked label / header / tooltip per locale, never focusable or triggered by raw navigation; owned "Reroll (3)") | `SHARED PROGRESSION VISUAL captures=N checks=N failures=0 sections=3/3` (captures=0 headless) |

Intentionally changed expectations of shared progression (each place carries a `CHANGED CONTRACT` comment; budget / RNG / stale / flow assertions were not weakened; old intentions use explicit owned or retained fixtures, `support/shared_progression_fixture.gd`):

| Suite | Changed expectation |
|---|---|
| `regression/level_up_rerolls.gd`, `visual/level_up_rerolls_visual.gd`, `regression/character_skill_expansion.gd`, `regression/abandoned_caravan.gd` (route + insight-queue leases) | rerolls are the shared node: the leased profile owns them through the explicit legacy-right fixture |
| `regression/insight_rework.gd`, `visual/insight_rework_visual.gd` | no level-up head qualifies for Insight, the Insight card is never offered / rerolled / accepted, Sharpened Sight is removed (stale claim refused), legacy chest specs drop the run slot, the genuine Cistern chest pays level + Cure + 100 / 2 once, snapshot v7, old snapshot ranks ignored; rank-gated quest checks use the gated `set_rank` fixture; the chest / Oasis scenes capture the replacement (`chest-ordinary-*`, `oasis-inspiration-*`) |
| `regression/upgrade_readability.gd` | a legacy "qualifying" boss chest level is queued unqualified and no chest / Oasis grant raises the rank; the Insight card's presentation per rank is kept with an explicit presentation context |
| `regression/oasis_pool.gd` | twelve option ids (six instant), Sharpened Sight absent and weightless |
| `regression/reward_chests.gd`, `regression/scarab_challenge.gd`, `regression/reward_presentation_gameplay.gd`, `regression/reward_presentation_models.gd`, `visual/reward_presentation_visual.gd` | no run Cure slot (legacy flag dropped; a full 1/1 pouch keeps its ground overflow), the boss chest level is ordinary, the currency card replaces the slot card |
| `regression/resonance_item_pickups.gd`, `visual/resonance_item_pickups_visual.gd` | the two-slot pouch fixture sets the run's private rules copy instead of the retired Cistern slot |
| `regression/skill_trees.gd`, `regression/meta_economy.gd`, `regression/progression_profiles.gd`, `regression/combat_identity_progression.gd`, `regression/ultimates_models.gd` | root schema 4 (new `shared_progression` section; economy / skill tree section versions unchanged) |

## Warden Blades, Passive Loadouts and the Tree UI

Contracts: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#passives) and [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#skill-trees). Reimport first (`--import`): these scripts ship WITHOUT `.gd.uid` sidecars (the importer generates them). Same lease / SHA-256 / section-minimum / exit-code conventions as the Skill Tree / Shared Progression suites.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/warden_blades.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/passive_loadouts.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/warden_blades_gameplay.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/skill_tree_purchase_modal.gd
<godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus --script res://tests/visual/warden_blades_visual.gd -- --out=<folder>/forward
<godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility --script res://tests/visual/warden_blades_visual.gd -- --out=<folder>/compat
<godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus --script res://tests/visual/skill_tree_purchase_visual.gd -- --out=<folder>/forward
<godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility --script res://tests/visual/skill_tree_purchase_visual.gd -- --out=<folder>/compat
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/warden_blades.gd` (pure) | rules 30 (0.5 per hit, rank II exactly 1/3, blades / radius / pulse / budgets, even spacing, fair order, candidate paging), pool 18 (not in any base pool, bound once, no slot until the first rank, max 3, a full build keeps the base form), presentation 12 (0.5 -> 0.33 rows, EN/DE/PL), attribution 10 (PASSIVE proc-free, quiet, never direct / Ultimate), pools 12 (3 blades / 6 sparks / 1 ring, one effect, second setup refused) | `WARDEN BLADES checks=N failures=0 sections=5/5` |
| `regression/passive_loadouts.gd` (pure + service) | ownership 12, equip 22, respec 16, codec 26 (schema 5, strict section, FUTURE_SCHEMA, schema 4 / 3 migration), store 8, service 20 (quotes, stale, gates, pending save), build 10 | `PASSIVE LOADOUTS checks=N failures=0 sections=7/7` |
| `regression/warden_blades_gameplay.gd` (real arenas) | equip 14, cuts 18 (0.5 per cut, 0.6 s lockout, Walker kill via PASSIVE, no direct hits, identical for all characters), walls 4, ranks 14 (3.4 m, three blades at 1/3, pulses >= 4 s apart, charge <= 12, <= 8 targets, no pulse damage), lifecycle 18 (pause / choice freeze without catch-up, travel, Restart, result, Title), density 16 (exactly 300 real enemies via an explicit, restored director cap override to the 300 research candidate + 96 saturated static targets on the blade circle that must ALL be cut (candidate paging, bounded exclusion, pruning) + 240 walled pocket: one query per step, <= 64 candidates, <= 16 hits, bounded ledger / rays / cues; prints `DENSITY crowd300 ...`, `DENSITY saturated96 ...` and `DENSITY pocket240 ...` with measured microseconds) | `WARDEN BLADES GAMEPLAY checks=N failures=0 sections=6/6` |
| `regression/skill_tree_purchase_modal.gd` (real Character Select) | every 60 (every node of every tree and the Shared page opens the ONE dialog; Cancel first; Back restores focus), input 22 (opening press, held Confirm, echo, double click never buy; one armed press = one rank; Back stack; M / Play guarded; controller), states 16 (locked, insufficient in the same layout, retained, read-only, active run), live 10 (stale quote, foreign payer / node), save 8 (saved vs pending vs refused; never paid twice), warden 22 (buy via dialog, no auto-equip, Passive Loadout page, Passive Slots II / III; a tree tab never changes the selected character: the Reaper summary stays, then the Gunslinger is selected explicitly and its summary / Loadout dialog follow), respec 6 | `SKILL TREE PURCHASE MODAL checks=N failures=0 sections=7/7` |
| `visual/warden_blades_visual.gd` (both renderers) | ranks 48 (3 characters x base + ranks I-III: visible blades on the true orbit, evenly spaced, pooled; pulse ring at 3.4 m), lifecycle 8 (crowd, blades hidden in every AREA_TRAVEL frame and back after PLAYING resumes, Restart) | `WARDEN BLADES VISUAL captures=N checks=N failures=0 sections=2/2` |
| `visual/skill_tree_purchase_visual.gd` (both renderers) | trees 120 (3 characters x Character / Shared / Loadout pages, EN/DE/PL, 1280x720 + 640x480, connectors only for real prerequisites, reachable), dialog 90 (rank-up, locked, Warden unlock, insufficient, stale, shared payer, pending save), layout 30 (compact 640x480: >= 10 physical px text, no clipped dialog / label) | `SKILL TREE PURCHASE VISUAL captures=N checks=N failures=0 sections=3/3` |

Intentionally changed expectations of Warden Blades (each place carries a `CHANGED CONTRACT` comment; no unrelated assertion was relaxed):

| Suite | Changed expectation |
|---|---|
| `regression/skill_trees.gd` | the Reaper tree is 6 nodes / 38 SP (Warden Blades, 6 SP, Walking Speed 1), the others stay 5 / 32; `nodes_for` / `tree_cost` keep the core shape; root schema 5 |
| `regression/shared_progression.gd` | Passive Slots is purchasable (6 / 10, 53 in total, nothing planned); its refusal row became a purchase check (II then III, never skipping II); the service view / purchase use the live quote and a stale replay; root schema 5; the schema-3 fixture also drops `passive_loadouts` |
| `regression/meta_economy.gd`, `regression/progression_profiles.gd`, `regression/combat_identity_progression.gd`, `regression/ultimates_models.gd` | root schema 5 (new `passive_loadouts` section; every older section version unchanged) |
| `visual/skill_trees_visual.gd`, `visual/shared_progression_visual.gd` | purchases are TWO steps (Enter opens the purchase dialog, Right + Enter on the armed button buys); refusals are read from the purchase dialog's status instead of the tree's message line; nodes show a short state word ("Owned (kept)", "Max", "Available: N SP") and the detail panel carries the long texts; the planned Passive Slots preview became a purchasable node |
| `regression/loadout_mastery_modal.gd` | Right from an Ultimate option now reaches passive slot 1; Down from the last slot reaches Done |

## Passive selection dialog

Contract: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#passives) "Passives", selection dialog (`scripts/ui/menus/passive_select_modal.gd`, effect texts `scripts/ui/menus/passive_effect_text.gd`). These scripts ship WITH `.gd.uid` sidecars; reimport first (`--import`). Same lease / SHA-256 / section-minimum / exit-code conventions as the Skill Tree suites. The dialog and the effect texts name autoloads, so the SceneTree scripts load them at runtime (or reach them through the running Character Select), never preload them.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/passive_selection_modal.gd
<godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus --script res://tests/visual/passive_selection_visual.gd -- --out=<folder>/forward
<godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility --script res://tests/visual/passive_selection_visual.gd -- --out=<folder>/compat
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/passive_selection_modal.gd` (real Character Select + Loadout dialog, raw keyboard / mouse / controller) | model 30 (card states locked / owned / equipped here / elsewhere, initial selection, Equip / Unequip availability: duplicate, unchanged, not owned, locked slot, read-only, active run; categories; base form = Skill Tree text; three run ranks from the level-up rows, notes once; EN/DE/PL catalog entries), open 30 (a locked slot opens nothing; slot passive preselected and focused; every card with name, pixel icon, state, price; exact rank values; filters with counts 9 / 7 / 1 / 1, the three locked traits reached by keyboard, the first Utility card Momentum), change 28 (held / repeated Confirm never equips; one armed Equip by keyboard and controller; no duplicate; Unequip; active-run refusal keeps the dialog with the reason; respec under the open dialog), cancel 22 (Escape / controller B / Back button restore the slot focus without a change; Start / M / outside clicks never bleed; Tab and arrows stay inside; closing the host cancels it; the Skill Tree's Back closes only the dialog), locale 12 (DE / PL texts, decimal comma) | `PASSIVE SELECTION MODAL checks=N failures=0 sections=5/5` |
| `visual/passive_selection_visual.gd` (both renderers) | states 120 (EN/DE/PL x 1280x720 / 640x480: equipped, locked, duplicate, owned, Glass Cannon equipped in slot 3 and Last Stand locked (trait rows, legible compact text), the Utility filter with Momentum), interaction 24 (keyboard change, Escape cancel with restored focus, the Skill Tree page's own dialog), layout 36 (box / cards / filters / buttons inside, detail scrolls to its end, no clipped label, >= 10 physical px text) | `PASSIVE SELECTION VISUAL captures=N checks=N failures=0 sections=3/3` (captures=0 headless) |

Intentionally changed expectations (each place carries a `CHANGED CONTRACT` comment; no minimum was lowered and no check removed):

| Suite | Change |
|---|---|
| `regression/skill_tree_purchase_modal.gd` | warden: a slot press no longer cycles the slot. Enter on slot 1 opens the selection dialog (nothing equipped), Warden Blades is preselected and focused, Confirm on the card moves focus to Equip and the armed Equip equips it; the dialog closes and slot 1 has focus again. A locked slot opens no dialog. The duplicate check (formerly `cycle_slot`) now asserts Equip is disabled with the slot named, and a forced Equip sends no request. Escape first cancels only the dialog (focus back on slot 2). In the Loadout dialog the slot press opens the dialog and a real mouse click on Unequip empties the slot (the section only gained checks; its minimum of 22 is unchanged) |

## Sentinel Revolvers

Contracts: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#passives) and [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#skill-trees). These scripts ship WITH `.gd.uid` sidecars; reimport first (`--import`) anyway. Same lease / SHA-256 / section-minimum / exit-code conventions as the Warden Blades suites. The shot cue is synthesized by `SoundBank` at startup (`sentinel_shot`): no WAV asset and no generator script exist.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/sentinel_revolvers.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/sentinel_revolvers_transactions.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/sentinel_revolvers_gameplay.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/sentinel_revolvers_search.gd
<godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus --script res://tests/visual/sentinel_revolvers_visual.gd -- --out=<folder>/forward
<godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility --script res://tests/visual/sentinel_revolvers_visual.gd -- --out=<folder>/compat
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/sentinel_revolvers.gd` (pure) | rules 36 (2 opposite revolvers, 1.1 m, 3.2 s, 0.8 / 0.65 s, 7 / 8.5 m, 18 m/s, 0.6 s, flight = range, 0.5 / 0.25 x 2 = 0.5 per tick, budgets, nearest order, muzzle reach), pool 24 (no base pool, bind once, no slot until rank I, max 3; with Warden Blades two independent cards / slots; a full build offers neither), presentation 20 (rank rows, Warden rows unchanged, Skill Tree detail EN/DE/PL via the modal script loaded at runtime after the autoloads, EN/DE/PL sources), attribution 9 (PASSIVE_WEAPON = PASSIVE), pools 22 (2 / 16 / 2 / 6 sprites, aim axis, art, ONE Sentinel, both passives, second setup refused, MAX_STEP clamp, result closes), assets 8 (`sentinel_shot` group / throttle / no stealing / render; icon) | `SENTINEL REVOLVERS checks=N failures=0 sections=6/6` |
| `regression/sentinel_revolvers_transactions.gd` (pure + service) | ownership 14 (6 Gunslinger SP, Walking Speed 1, Gravity Core independent, no pooling, refusals byte-identical), equip 16 (all characters, both in Slots II, never twice, unknown ids kept, shared respec trims slot 2), respec 14 (actual paid ledger, only the origin passive leaves every loadout, 38 SP tree), codec 10 (exact round trip, duplicate INVALID, FUTURE_SCHEMA, schema 4, a malformed slot beside Sentinel INVALID as a whole, a stale stored Sentinel preserved but never applied and sanitized alone, an unknown future id ahead of Sentinel preserved across a round trip), service 20 (quotes, stale price, gates, pending save all-before / all-after, read-only), build 10 (both frozen in slot order, capacity) | `SENTINEL REVOLVERS TRANSACTIONS checks=N failures=0 sections=6/6` |
| `regression/sentinel_revolvers_gameplay.gd` (real arenas) | equip 14, cadence 14 (0.8 s, alternating, one shot / sound per tick, no target = no shot and no salvo), projectile 12 (0.3 m per 1/60 s step, fixed direction, <= 7 m / 0.6 s, out of range, muzzle reach), kills 12 (0.5 per hit for all characters with a maxed Weapon Damage tree, Walker kill via PASSIVE, played character's economy kill, no direct hits), walls 12 (target behind a wall, muzzle behind a wall, wall stops a shot in flight, invisible body takes the hit: no pierce; fixture `tests/fixtures/sentinel_blocker.gd`), ranks 16 (8.5 m, 0.65 s, rank III two 0.25 shots per tick at different targets / shared single target, a rank-II shot in flight at the rank-up keeps its FIRE damage 0.5 and resolves before the pure 0.25 per hit window, two revolvers, no rank IV), combo 16 (Warden + Sentinel for all three characters, independent ranks / damage, Warden-only unchanged), lifecycle 16 (pause / choice freeze, travel removes shots, Restart, a result removes the shot in flight: no hidden hit, Title), density 16 (exactly 300 real enemies with BOTH passives at rank III via the restored 300 research cap + a 240 walled pocket; prints `DENSITY crowd300 ...` / `DENSITY pocket240 ...` with measured microseconds) | `SENTINEL REVOLVERS GAMEPLAY checks=N failures=0 sections=9/9` |
| `regression/sentinel_revolvers_search.gd` (the REAL effect in a small real physics world, explicit 0.05 s advances; fixture `tests/fixtures/sentinel_target.gd`) | starvation 12 (wall at (1.7, 1, 0), 16 hidden targets behind it, one visible at (0, 0, 4): shot within 0.6 s, kept being shot for 12 s, nothing hidden hit; the memory / excluding queries / visible progress are the evidence, since excluded bodies never reach the ray stage), supported300 16 (the supported density: 299 hidden + 1 visible = 300 bodies; shot within the documented paging bound ceil(300 / 32) + 3 searches < the 1.5 s memory, still shot in the second 6 s (no refusal cycle), no entry dropped, the pending queue receives rays and shrinks, then wall removal recovery and a 1.2 m player move pruning every entry), innerpage 16 (same-page starvation: 16 hidden + the visible target INSIDE the same first ring query, 17 candidates > 8 rays in every search; target at (0, 0, 2.4) and sorted last at (0, 0, 2.9): the deferred target is TESTED from the pending queue and shot within 3 searches, kept being shot for 12 s, nothing hidden hit; without the pending queue it would get 0 shots), inner300 10 (299 hidden + 1 visible inside the saturated ring-1 pages: shot within the pending-queue bound (ceil(300 / 32) + 3 + ceil(299 / 4)) x 0.1 s, kept being shot, nothing dropped), saturated 12 (96 hidden = full queries + one visible beyond in ring 3: shot within the 1.5 s memory), recovery 9 (a refused target walking into the open, a removed wall, a 1.2 m player move), ordinary 9 (nearest visible target, alternation, no reject memory without a full query, rank III distinct targets), paging 9 (150 undamageable bodies saturate every ring; the one valid target is reached), lifecycle 5 (travel / close clear the memory, snapshot keys); every section asserts <= 3 shape queries and <= 10 rays per search and the memory bounds | `SENTINEL REVOLVERS SEARCH checks=N failures=0 sections=9/9` |
| `visual/sentinel_revolvers_visual.gd` (both renderers) | ranks 60 (3 characters x base + ranks I-III: two revolver sprites floating 1.3 m left / right at shoulder height, equal to the fire points, pointing along the last shot, tracers at the live shot positions, pooled), combo 10 (Warden rank II + Sentinel, revolvers well inside the blade ring, distinct colours), lifecycle 8 (wall scene, hidden during AREA_TRAVEL, Restart) | `SENTINEL REVOLVERS VISUAL captures=N checks=N failures=0 sections=3/3` |

Intentionally changed expectations of Sentinel Revolvers (each place carries a `CHANGED CONTRACT` comment; no unrelated assertion was relaxed):

| Suite | Changed expectation |
|---|---|
| `regression/skill_trees.gd` | the Gunslinger tree is 6 nodes / 38 SP (Sentinel Revolvers, 6 SP, Walking Speed 1) like the Reaper's; only the Scattergunner stays 5 / 32; the Gunslinger service view lists six nodes, total 38 |
| `regression/passive_loadouts.gd` | the catalog lists two passives (Warden Blades first); the loadout view's `known` list has two entries |
| `visual/skill_trees_visual.gd` | the Gunslinger dialog shows six nodes |
| `visual/skill_tree_purchase_visual.gd` | the Gunslinger tree shows 6 nodes / 3 connectors like the Reaper's; only the Scattergunner keeps 5 / 2 |
| `regression/gravebound_pursuer_progression.gd` "menu" | the NORMAL Character Select shows no Necropolis "Locked. ..." / "Unlocked - In development" lines (EN/DE/PL, 1280x720 and 640x480: refusal label hidden, texts absent); since the dedicated world selection it summarises the confirmed world once ("World: Desert Dunes" / "Welt: Wüstendünen" / "Świat: Pustynne wydmy", read-only, inside the view; see [Starting-world selection](#starting-world-selection-menu-flow)); the unchanged unlock rule / hint / in-development state is asserted on `GameProgress.get_starting_map_views()`; focus order, the no-focus status and the refused forged Necropolis Play WITH its visible reason are kept |
| `visual/gravebound_pursuer_visual.gd` "necropolis" | the `necropolis-locked-*` / `necropolis-unlocked-*` captures became `character-select-*` / `character-select-unlocked-*` (normal selection without Necropolis unlock lines, with the confirmed-world summary; Play / Loadout / Skill Tree focusable with valid links) plus `character-select-refused-en` (17 captures) |

## Scrap Guardians, Bloated lob and projectile foundation

Contracts: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#projectile-foundation) "Projectile foundation", [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#bloated-poison-spit) "Bloated poison spit" and [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#passives) "Passives". These scripts ship WITH `.gd.uid` sidecars; reimport first (`--import`). Same lease / SHA-256 / section-minimum / exit-code conventions as the Sentinel Revolvers suites. Fixtures: `tests/fixtures/projectile_target.gd` (static enemy-layer target), `tests/fixtures/spit_holder.gd` (a bare warning holder for pool-level launches). The gameplay suites PRIME their test Bloateds (age / on-screen time pre-filled, `screen_check_override = 1`, standing still) except in the start-gate section, and disarm the player's weapon; the Scrap gameplay / visual suites set the shield orbit PHASE once after a launch so that a known shield meets the ball (`align_shield`), everything else is production.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/projectile_foundation.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/bloated_spit_gameplay.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/scrap_guardians.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/scrap_guardians_gameplay.gd
<godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus --script res://tests/visual/scrap_guardians_visual.gd -- --out=<folder>/forward
<godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility --script res://tests/visual/scrap_guardians_visual.gd -- --out=<folder>/compat
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/projectile_foundation.gd` (no arena; real pool / spit / bullet nodes in an isolated corner of the root world) | context 10, kernel 22 (sphere TOI, capsule TOI incl. the ROUNDED top at 0.3 / 0.6 / 0.66 m beside the axis, bottom cap, moving capsule), lob 34 (3 / 5 / 7 m exact landing, positive start vy, apex, falling landing, light arc, speed / angle variants, every invalid start, SpitAttack sanitizing, shipped numbers), flight 34 (4 pieces per step, positions = the frozen arc, glob / shadow, ground landing + one puff, no homing, snapshot vs resource change, variants, 2 warnings / 12 balls, travel / close cancel holders AT ONCE, refusals), world 12 (grazing edge: ray misses, sphere hits; start overlap; body -> spawn wall; high wall stops, low wall flown over, grazing wall in flight, real floor = ground), straight 20 (bullet one bit-exact straight piece, PLAYER context, target hit kind PROJECTILE, wall stop, lifetime end, Sentinel composes the kernel; the REAL Sentinel producer: one frozen context per shot, owner id + tick id, distinct flight ids for two simultaneous rank III shots and for a reused slot, PASSIVE hits, kept across a rank change, retired on hit / close), slices 12; flight additionally proves the drawn glob = 2 x the frozen radius (also a 0.35 m variant) (shield interpolation per piece time slice, atomic claims) | `PROJECTILE FOUNDATION checks=N failures=0 sections=7/7` |
| `regression/bloated_spit_gameplay.gd` (real arenas) | gates 10, lob 30 (3.3 / 5 / 6.8 m), target 12 (fixed target vs player movement, real knockback, out of reach = cancel + cooldown), data 8, walls 12, player 12 (real capsule top, immune consumed once, infection, cure first), budgets 10, lifecycle 18 (death, orphan ball, pause, travel / RESULT cancel AT ONCE, Title) | `BLOATED SPIT GAMEPLAY checks=N failures=0 sections=8/8` |
| `regression/scrap_guardians.gd` (pure + bare actor) | rules 16, pool 14, presentation 16 (EN/DE/PL), tree 8, effect 26 (charges, recharge, ranks I-III without free charges, travel, close), view 8, assets 5, compose 7 | `SCRAP GUARDIANS checks=N failures=0 sections=8/8` |
| `regression/scrap_guardians_gameplay.gd` (real arenas) | equip 12, block 16 (descending lob blocked by a drawn shield, spark / cue, no judge / cure / immunity, dimmed empty, next ball hits, 4 s recharge), order 10 (wall before shield, two balls on the last charge, player bullets never intercepted), ranks 8, triple 12 (Warden + Sentinel + Scrap, Shared Passive Slots III, all characters), lifecycle 14, density 12 (300 enemies incl. primed Bloateds with all three passives at rank III + 240 walled pocket; prints `DENSITY scrap_crowd300 ...` / `DENSITY scrap_pocket240 ...`) | `SCRAP GUARDIANS GAMEPLAY checks=N failures=0 sections=7/7` |
| `visual/scrap_guardians_visual.gd` (both renderers) | shields 30 (3 characters, 1280x720 / 640x480: base, empty + spark, recharged, rank II), spit 30 (both sizes: warning with marker, rise, apex, descent from the game AND a side camera, ground puff, shield block), combo 5 | `SCRAP GUARDIANS VISUAL captures=N checks=N failures=0 sections=3/3` |

Intentionally changed expectations of Scrap Guardians (each place carries a `CHANGED COUNT` / `CHANGED CONTRACT` comment): `regression/sentinel_revolvers.gd` (three passive cards; catalog order Warden, Sentinel, Scrap), `regression/passive_loadouts.gd` (three catalog passives), `regression/skill_trees.gd` (the Scattergunner tree is 6 nodes / 38 SP like the others), `visual/skill_tree_purchase_visual.gd` (every tree draws 6 nodes / 3 connectors; the Scrap Guardians node and its Walking Speed edge are named), `visual/skill_trees_visual.gd` (controller: D-pad Down from Walking Speed reaches one of the two tier-1 stride siblings, the new Scrap Guardians node is focused with its detail, D-pad Left reaches Dragon Breath). Shared geometry: `regression/scrap_guardians.gd` presentation / view and `visual/scrap_guardians_visual.gd` shields assert every shield sprite spans 2 x `SHIELD_RADIUS`; the spit suites assert the glob spans 2 x its frozen radius.

## Thunder Totem (shared-node passive)

Contracts: [`docs/PASSIVES.md`](../docs/PASSIVES.md#thunder-totem) "Thunder Totem", [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#passives) "Passives" and "Shared progression" (passive nodes). These scripts ship WITH `.gd.uid` sidecars; reimport first (`--import`). Same lease / SHA-256 / section-minimum / exit-code conventions as the Sentinel Revolvers suites. Fixtures: `tests/fixtures/thunder_totem_target.gd` (static, killable enemy-layer target; records kinds; `shielded`; `on_hit` lets the model end the run from inside a chain) and `tests/fixtures/passive_contract.gd` (the exact shipped passive / shared-node lists, counts and costs plus `has_prefix` / `filter_label` helpers: APPEND future passives there and keep the earlier entries asserted individually). The PassiveController, the effect, the effect-text / icon / SoundBank / UpgradePresentation scripts are loaded at runtime (never preloaded by the SceneTree scripts); Thunder Totem is always bought the genuine way (the shared node through GameProgress / SharedProgressionRules).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/thunder_totem.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/thunder_totem_gameplay.gd
<godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus --script res://tests/visual/thunder_totem_visual.gd -- --out=<folder>/forward
<godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility --script res://tests/visual/thunder_totem_visual.gd -- --out=<folder>/compat
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/thunder_totem.gd` (pure + service + the REAL controller on a bare physics stage) | rules 22, catalog 24 (shared origin, 8 SP passive node, card, icon, cue, EN/DE/PL), progression 34 (viewing character pays, no run effect from buying, refusals byte-identical / stale, any slot / character, no duplicates, max 3 slots, character respec keeps, shared respec refunds the original payer and clears EVERY loadout, repeatable purchase, frozen build), cards 16 (equipped only, 3 cumulative ranks, one of five families, build-full refusal, rows), model 48 (first wave at once, pulses at ages 0..5 s, 6 pulses, 10 / 8 s waves, 2 / 3 distinct targets, no repeats, WORLD line per segment, level / visibility / range / jump limits, kills, PASSIVE kind, shielded, arcs exactly on chain points, one crackle per striking step, rank III spaced pair, crowded / blocked / no-floor placement with retry, budgets), lifecycle 20 (pause, no catch-up, dry pulse consumed, travel, RESULT, a run-ending strike stops the chain) | `THUNDER TOTEM checks=N failures=0 sections=6/6` |
| `regression/thunder_totem_gameplay.gd` (real arenas) | equip 16 (owned-but-unequipped = no totem, base form from the start for every character, card only when equipped, HUD line), chains 16 (identical 45 per strike, no direct hits / qualified time, one kill credit, PASSIVE death cause, no Ultimate kill charge, no strike at a corpse, arcs on the struck enemy), walls 6, ranks 10, lifecycle 16 (pause, level-up choice, travel, Restart, RESULT, Title), density 8 (300 real enemies, capped queries / rays, prints `DENSITY totem_crowd300 ...`) | `THUNDER TOTEM GAMEPLAY checks=N failures=0 sections=6/6` |
| `visual/thunder_totem_visual.gd` (both renderers) | ranks 60 (3 characters + compact, base and max: totem sprites on the floor points with the rod tip at the chain origin, arcs exactly on chain points, pooled; with a display: the renderer is Forward+ / GL Compatibility and the frame differs from the same frame without the totem view at the projected totem and arc), lifecycle 10 (travel, Restart, RESULT) | `THUNDER TOTEM VISUAL captures=N checks=N failures=0 sections=2/2` (captures=0 headless) |

Intentionally changed expectations of Thunder Totem (each place carries a `CHANGED CONTRACT` / `CHANGED COUNT` comment; no minimum was lowered, no check removed; the earlier entries keep their own exact checks via `PassiveContract.has_prefix`): `regression/shared_progression.gd` (six node ids, the five run-effect nodes still 53, 61 purchasable, the sixth view is the passive node, five run effects), `regression/passive_origins.gd` (four passives, exactly one shared origin with its exact data, no achievement origin, trees never list it; four known entries in the service view), `regression/passive_loadouts.gd` (four catalog passives; four known entries, the fourth the 8 SP shared origin), `regression/sentinel_revolvers.gd` / `regression/scrap_guardians.gd` (four passive cards and catalog entries, their own positions unchanged), `regression/passive_selection_modal.gd` (All (4) / Offensive (3); Down from Scrap reaches the Thunder Totem card, then the footer; the locked shared card, its detail and reason; DE/PL All counts and the translated card name; four run-rank effect texts), `visual/passive_selection_visual.gd` (the locked Thunder Totem card state; every one of four cards scrolls into view), `visual/shared_progression_visual.gd` / `visual/skill_tree_purchase_visual.gd` (six shared nodes, Thunder Totem last).

## Phantom Executioner (the Desert Reaper's second tree passive)

Contracts: [`docs/PASSIVES.md`](../docs/PASSIVES.md#phantom-executioner) "Phantom Executioner", [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#passives) "Passives" (several passives per tree), [`docs/SKILL_TREES.md`](../docs/SKILL_TREES.md). These scripts ship WITH `.gd.uid` sidecars; reimport first (`--import`). Same lease / SHA-256 / section-minimum / exit-code conventions as the Thunder Totem suites. Fixtures: `tests/fixtures/phantom_executioner_target.gd` (static, killable enemy-layer target with health / max_health; records kinds and amounts; `shielded`; `gated` = a boss phase gate; boss by group or by definition; `on_hit` lets the model end the run from inside a hit) and `tests/fixtures/passive_contract.gd` (now five passives; the Reaper's two passive nodes; per-character node counts and full tree costs 64 / 56 / 56). The PassiveController, the effect and the effect-text / icon / SoundBank / UpgradePresentation scripts are loaded at runtime; Phantom Executioner is always bought the genuine way (Weapon Damage I + the tree node through GameProgress / SkillTreeRules).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/phantom_executioner.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/phantom_executioner_gameplay.gd
<godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus --script res://tests/visual/phantom_executioner_visual.gd -- --out=<folder>/forward
<godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility --script res://tests/visual/phantom_executioner_visual.gd -- --out=<folder>/compat
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/phantom_executioner.gd` (pure + service + the REAL controller on a bare physics stage + the real Skill Tree) | rules 26 (numbers, threshold strictly below 20 %, boss bonus, target order, behind point, pools, code-generated frames), catalog 28 (Reaper origin, two Reaper passive nodes, 10 nodes / 64 SP, others 9 / 56, sibling of Titan Scythe, card, icon, cue, EN/DE/PL), progression 36 (Weapon Damage I first, 9 SP from an empty tree, byte-identical refusals, foreign payer, equip any character / slot, three slots with Warden + Totem, no duplicates, exact respec refund and unequip everywhere, re-purchase, codec round trip, older save, service quote / stale / frozen build), cards 16, model 46 (no idle follower, exact timing at 20 / 30 / 60 / 120 Hz, weakened-only targeting, range / level / visibility / WORLD line, ray budget, follow-up on the same live instance and its negatives incl. a freed body replaced at the same spot, execution strictly below 20 %, bosses by group / definition, phase gates), lifecycle 20 (pause, dry strike consumed, travel drops the follow-up, RESULT, a run-ending hit), tree_ui 22 (Right from Titan Scythe, states, detail, purchase with real keys after the real arming delay, respec, no overlap at 1280x720 and 640x480) | `PHANTOM EXECUTIONER checks=N failures=0 sections=7/7` |
| `regression/phantom_executioner_gameplay.gd` (real arenas) | equip 14 (no idle follower), strikes 18 (identical 150 for every character, exact 4 s cadence, lowest fraction first, full health ignored, no direct hits / Ultimate charge, PASSIVE death cause, one kill credit, phantom behind / facing, slash on target), walls 5, ranks 14 (follow-up 0.25 s, execution, 20 % not executed, boss-tagged enemy +100), lifecycle 14 (pause, level-up choice, travel drops the follow-up, Restart, RESULT, Title), density 7 (the SHIPPED 240 cap, one query / at most 6 rays per strike; prints `DENSITY phantom_executioner ...`) | `PHANTOM EXECUTIONER GAMEPLAY checks=N failures=0 sections=6/6` |
| `visual/phantom_executioner_visual.gd` (both renderers) | ranks 60 (3 characters + compact, base and max: phantom on the behind point facing its enemy, slash on the aim point, backhand follow-up, execution skull, pooled; with a display the renderer is asserted and the frame differs without the phantom view), tree 16 (the Reaper tree at 1280x720 and 640x480: ten nodes, no overlap, keyboard reach, icon pixels), lifecycle 7 (travel, Restart, RESULT) | `PHANTOM EXECUTIONER VISUAL captures=N checks=N failures=0 sections=3/3` (captures=0 headless) |

Intentionally changed expectations of Phantom Executioner (each place carries a `CHANGED CONTRACT` comment; no minimum was lowered, no check removed; earlier entries keep their own exact checks): `fixtures/passive_contract.gd` (five passives, Offensive 4, character origins 4, per-character passive nodes / node counts / tree costs), `regression/skill_trees.gd` (Reaper 10 nodes / 64 SP, two passive nodes in order, the old 38 SP part still exact, the Reaper view lists ten nodes in catalog order), `regression/base_stats_core.gd` (per-character full tree cost and node count; base stats still at indices 6..8, later passives after them), `regression/passive_loadouts.gd` (two Reaper passive nodes, Warden Blades keeps index 5; a fifth known entry), `regression/passive_origins.gd` (five passives, each tree's exact passive node list, the new origin's exact data, five known entries), `regression/passive_selection_modal.gd` (All (5) / Offensive (4); Down passes Thunder Totem to the new last card, then the footer; its locked state, detail and reason; DE/PL counts and name; five run-rank effect texts), `regression/skill_tree_purchase_modal.gd` (the Reaper graph has ten nodes, every earlier one in place), `visual/base_stats_visual.gd` / `visual/skill_tree_purchase_visual.gd` (ten Reaper nodes, a sixth connector from Weapon Damage), `visual/passive_selection_visual.gd` (five cards scroll into view).

## Carrion Swarm (the achievement passive)

Contracts: [`docs/PASSIVES.md`](../docs/PASSIVES.md#carrion-swarm) "Carrion Swarm", [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#passives) "Passives" (achievement origins). These scripts ship WITH `.gd.uid` sidecars; reimport first (`--import`). Same lease / SHA-256 / section-minimum / exit-code conventions as the Phantom Executioner suites. Fixtures: `tests/fixtures/carrion_swarm_target.gd` (static, killable enemy-layer target with health / max_health; records kinds and amounts; `shielded`; `gated` = a boss phase gate; `on_hit` lets the model end the run from inside a hit; the model widens its box for broad bodies) and `tests/fixtures/passive_contract.gd` (six passives, Offensive 5, exactly one achievement origin; tree node counts and costs unchanged). The PassiveController, the effect and the effect-text / icon / SoundBank / UpgradePresentation scripts are loaded at runtime; Carrion Swarm is always owned the genuine way (Grounded earned by real finished runs with 25 Carrion Vulture kills through GameProgress, or an existing save that already holds it).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/carrion_swarm.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/carrion_swarm_gameplay.gd
<godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus --script res://tests/visual/carrion_swarm_visual.gd -- --out=<folder>/forward
<godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility --script res://tests/visual/carrion_swarm_visual.gd -- --out=<folder>/compat
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/carrion_swarm.gd` (pure + service + the REAL controller on a bare physics stage) | rules 27 (numbers, rank helpers, approach fan, bounded seeds, dive / climb, capsule wider than the wall margin, pools, code-generated frames), catalog 22 (achievement origin, the empty node id maps to no passive, trees unchanged, card, icon, cues, EN/DE/PL), progression 20 (24 kills not enough, the 25th earns it, equip any character / slot, three slots, no duplicates, both respecs refund exactly and keep it, frozen build, an existing save, codec round trip), cards 16, model 31 (wave / second-wave boundaries at 30 / 60 / 120 Hz, group choice, spread angles, offset times, range / level / visibility / WORLD line / phase gate, shared elite, pierce, refused hit, kill once, sound), walls 24 (THIN WALL at 30 / 60 / 120 Hz: the protected enemy the capsule reaches behind a 0.1 m wall is never struck while the front one takes all ten strikes; SIDE WALL; no bird beyond the wall; every struck point has a clear WORLD line by the test's own rays; drawn birds and shadows on the swept positions every step; budgets incl. at most 1 + 6 rays per bird and step), lifecycle 18 (pause, no catch-up, dry wave consumed without a second wave, travel drops birds and the pending second wave, RESULT, a run-ending strike, HUD, snapshot) | `CARRION SWARM checks=N failures=0 sections=7/7` |
| `regression/carrion_swarm_gameplay.gd` (real arenas) | equip 18 (not owned / owned only / equipped for every character, no idle follower), strikes 20 (first wave exactly at 7 s, identical 65 for every character, no direct hits / Ultimate charge, PASSIVE death cause, one kill credit, no strike at a corpse), walls 5 (a real thin wall at rank III), ranks 10 (HUD numbers, two waves of five, the 0.65 s boundary, 7 s volleys, cry), lifecycle 18 (pause, level-up choice, travel drops the birds and the second wave, Restart, RESULT, Title), density 8 (the SHIPPED 240 cap, launch and step budgets; prints `DENSITY carrion_swarm ...`) | `CARRION SWARM GAMEPLAY checks=N failures=0 sections=6/6` |
| `visual/carrion_swarm_visual.gd` (both renderers) | ranks 72 (3 characters + compact, base and max: drawn vultures and shadows on the effect's swept positions, feathers on the struck enemy, two waves of five at max, pooled; with a display the renderer is asserted and each of birds / shadows / feathers alone changes the pixels), selection 40 (the real selection dialog at 1280x720 and 640x480, EN / DE / PL: keyboard Down reaches and scrolls to the card, locked names Grounded with Equip off, owned with its origin detail, Equip after the real arming delay), lifecycle 6 (travel, Restart, RESULT) | `CARRION SWARM VISUAL captures=N checks=N failures=0 sections=3/3` (captures=0 headless) |

Intentionally changed expectations of Carrion Swarm (each place carries a `CHANGED CONTRACT` comment; no minimum was lowered, no check removed; earlier entries keep their own exact checks via `PassiveContract.has_prefix`): `fixtures/passive_contract.gd` (six passives, Offensive 5, one achievement origin), `regression/passive_origins.gd` (six passives, exactly one achievement origin with its exact data, Grounded grants exactly Carrion Swarm through both respecs, six known entries; an unknown node or an achievement id sells no passive), `regression/passive_selection_modal.gd` (All (6) / Offensive (5); Down passes Phantom Executioner to the new last card, then the footer; DE/PL counts and name), `regression/phantom_executioner.gd` (its card stays fifth, Carrion Swarm appended), `visual/passive_selection_visual.gd` (six cards scroll into view).

Intentionally changed expectations of the risk traits (same rules: `CHANGED CONTRACT` comments, no minimum lowered, no check removed): `fixtures/passive_contract.gd` (catalog 9 with the six automatic passives as an exact prefix, automatic list and cards unchanged at 6, traits 3, Offensive 7, Utility 1, four achievement origins of which only Carrion Swarm is automatic), `regression/passive_origins.gd` (nine passives, five non-character origins, four achievement origins with exact data, nine known entries), `regression/passive_loadouts.gd` (known entries 7-9 are the traits), `regression/carrion_swarm.gd` (six cards against nine catalog entries; the only automatic achievement grant), `regression/trait_core.gd` (three shipped traits, Utility exactly Momentum, the live marks), `regression/passive_selection_modal.gd` (All (9) / Offensive (7) / Defensive (1) / Utility (1); trait cards marked; Down passes Carrion Swarm and the three locked traits to Momentum, then the footer; the empty-Utility checks became first-Utility-card checks in EN / DE / PL), `visual/passive_selection_visual.gd` (Glass Cannon equipped in slot 3, Last Stand locked, the Utility filter shows Momentum, nine cards scroll into view, D-pad reaches the last card).

Intentionally changed expectations of the combat traits (same rules: `CHANGED CONTRACT` comments, no minimum lowered, no check removed; the earlier expectations stay as exact prefixes): `fixtures/passive_contract.gd` (catalog 12 with the nine earlier entries as an exact prefix, automatic list and cards still 6, traits 6 split into risk and combat groups, Offensive 9, Defensive 2, Utility 1, seven achievement origins of which only Carrion Swarm is automatic, exact Berserker / Iron Skin / Predator values), `regression/passive_origins.gd` (twelve passives, eight non-character origins, seven achievement origins, twelve known entries with exact achievement ids), `regression/passive_loadouts.gd` (known entries 7-12 are the traits), `regression/carrion_swarm.gd` (six cards against twelve catalog entries), `regression/passive_selection_modal.gd` (filters 12 / 9 / 2 / 1, Defensive lists Iron Skin after Scrap Guardians, the keyboard walk reaches Predator as the last card and back, DE / PL card names of the combat traits), `regression/trait_core.gd` (six channels with the first three as a prefix, armour as a point channel, the neutral snapshot, the channel source messages), `regression/trait_risk.gd` (the risk traits as catalog entries 7-9, the condition source messages with Berserker's appended) and `visual/passive_selection_visual.gd` (twelve cards scroll into view, D-pad reaches Momentum and then Predator, the combat trait rows legible).

Intentionally changed expectations of the recovery traits (same rules: `CHANGED CONTRACT` comments, no minimum lowered, no check removed; the earlier expectations stay as exact prefixes): `fixtures/passive_contract.gd` (catalog 15 with the twelve earlier entries as an exact prefix `PASSIVES_BEFORE_RECOVERY_TRAITS`, automatic list and cards still 6, traits 9 with the recovery group appended, Offensive 9, Defensive 4, Utility 2 with the earlier Defensive / Utility / filter counts kept as `*_BEFORE_RECOVERY_TRAITS`, ten achievement origins of which only Carrion Swarm is automatic, exact Vampirism / Second Wind / Soul Collector values), `regression/passive_origins.gd` (fifteen passives, eleven non-character origins, ten achievement origins, fifteen known entries), `regression/passive_loadouts.gd` (known entries 7-15 are the traits), `regression/carrion_swarm.gd` (six cards against fifteen catalog entries), `regression/passive_selection_modal.gd` (filters 15 / 9 / 4 / 2, Defensive adds Vampirism and Second Wind, Utility shows Momentum then Soul Collector, the keyboard walk reaches Soul Collector as the last card and back, DE / PL card names of the recovery traits), `regression/trait_core.gd` (nine shipped traits, the run-XP channel appended seventh with the six earlier channels as a prefix, the neutral snapshot, the source messages), `regression/trait_combat.gd` (the combat traits as entries 10-12 of 15, Defensive / Utility as prefixes, six factors in Iron Skin's snapshot) and `visual/passive_selection_visual.gd` (fifteen cards scroll into view, D-pad reaches Momentum, Predator and then Soul Collector, the recovery trait rows legible, Utility shows two cards).

Intentionally changed expectations of the fortune traits (same rules: `CHANGED CONTRACT` comments, no minimum lowered, no check removed; the earlier expectations stay as exact prefixes): `fixtures/passive_contract.gd` (catalog 18 with the fifteen earlier entries as an exact prefix `PASSIVES_BEFORE_FORTUNE_TRAITS`, automatic list and cards still 6, traits 12 with `FORTUNE_TRAITS` appended and `TRAITS_BEFORE_FORTUNE_TRAITS`, Offensive unchanged, Defensive 5 with Purified Blood appended, Utility 4 with Gambler and Overdrive appended, `FILTER_COUNTS` 18 / 9 / 5 / 4 and `FILTER_COUNTS_BEFORE_FORTUNE_TRAITS` 15 / 9 / 4 / 2, thirteen achievement origins with Carrion Swarm still the only automatic one, the exact values), `regression/passive_origins.gd` (18 entries, 12 traits, fourteen non-character origins, the fortune group after the recovery group), `regression/passive_loadouts.gd` (known 16-18), `regression/carrion_swarm.gd` (six cards against eighteen entries), `regression/passive_selection_modal.gd` (All (18) / Defensive (5) / Utility (4), the keyboard walk reaches Overdrive as the last card and back through every trait, DE / PL card names of the fortune traits), `regression/trait_core.gd` (twelve traits; the luck, infection_rate and ultimate_charge channels appended eighth to tenth with the seven earlier channels as a prefix; luck a second point channel; the neutral snapshot), `regression/trait_combat.gd` (entries 10-12 of 18, eight factors and two point channels in Iron Skin's snapshot), `regression/trait_recovery.gd` (entries 13-15 of 18, Defensive / Utility as prefixes) and `visual/passive_selection_visual.gd` (eighteen cards scroll into view, D-pad reaches Momentum, Predator, Soul Collector and then Overdrive, the fortune trait rows legible, Utility shows four cards).

Intentionally changed expectations of the survival traits (same rules: `CHANGED CONTRACT` comments, no minimum lowered, no check removed; the earlier expectations stay as exact prefixes): `fixtures/passive_contract.gd` (catalog 21 with the eighteen earlier entries as an exact prefix `PASSIVES_BEFORE_SURVIVAL_TRAITS`, automatic list and cards still 6, traits 15 with `SURVIVAL_TRAITS` appended and `TRAITS_BEFORE_SURVIVAL_TRAITS`, Offensive 11 with Executioner and Lone Survivor appended, Defensive 6 with Heavyweight appended, Utility unchanged, `FILTER_COUNTS` 21 / 11 / 6 / 4 and `FILTER_COUNTS_BEFORE_SURVIVAL_TRAITS` 18 / 9 / 5 / 4, sixteen achievement origins with Carrion Swarm still the only automatic one, the exact values and the shipped 240 cap), `regression/passive_origins.gd` (21 entries, 15 traits, seventeen non-character origins, the survival group after the fortune group), `regression/passive_loadouts.gd` (known 19-21), `regression/carrion_swarm.gd` (six cards against twenty-one entries), `regression/passive_selection_modal.gd` (All (21) / Offensive (11) / Defensive (6), the keyboard walk reaches Heavyweight as the last card and back through every trait, DE / PL card names of the survival traits, Executioner never the Phantom's name), `regression/trait_core.gd` (fifteen traits with the twelve earlier as a prefix), `regression/trait_risk.gd` (the condition source messages with the isolation and wounded-target messages appended), `regression/trait_combat.gd` (entries 10-12 of 21, Offensive 9 before the survival traits as an exact prefix), `regression/trait_recovery.gd` (entries 13-15 of 21, filters 21 / 11 / 6 / 4 with both earlier steps kept), `regression/trait_fortune.gd` (entries 16-18 of 21, Defensive with Purified Blood fifth) and `visual/passive_selection_visual.gd` (twenty-one cards scroll into view, D-pad reaches Overdrive and then Heavyweight).

## Passive formation

Contract: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#passive-formation) "Passive formation" (`scripts/passives/passive_formation.gd`). These scripts ship WITH `.gd.uid` sidecars; reimport first (`--import`). Same lease / SHA-256 / section-minimum / exit-code conventions as the Sentinel Revolvers suites. Shared helper: `tests/support/formation_screen.gd` (pure) rasterizes every OPAQUE texel of a sprite, projected with the camera basis, into 1 px cells at the reference resolution (720 px over the 18 m camera: 40 px/m); two footprints are separated when at least `MIN_GAP_PIXELS` (2) empty pixels lie between them. Effects, views, fixtures and profile classes are loaded at runtime (never preloaded by the SceneTree scripts).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/passive_formation.gd
<godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus --script res://tests/visual/passive_formation_visual.gd -- --out=<folder>/forward
<godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility --script res://tests/visual/passive_formation_visual.gd -- --out=<folder>/compat
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/passive_formation.gd` (no arena; bare actor, real physics space, `tests/fixtures/sentinel_target.gd`) | layout 12 (shipped camera = default basis, hero frame / silhouette, ring order, shield ring clears the whole hero frame, revolvers clear the hero and stay inside the shield ring at any aim, exact projected pivot offset (1.3 m sideways, BACK_OFFSET lift above the shoulder line), rank independence, teleport threshold, screen helpers), loop 9 (drawn revolvers at rest sit >= 14 px above the hero centre line; six distinct geometries covering all 64 rank combinations incl. 3 + 3 + 2, full 9.6 s loop every 0.05 s, both revolvers sweeping every 22.5 deg sector at maximum recoil: hero (union of every frame), revolvers, shields, blades incl. trail pairwise >= 2 px apart), muzzle 30 (8 directions: shot origin = logged muzzle = drawn barrel tip <= 0.5 px, gun along the actual shot, no recoil at the firing step; flash on the tip, recoil, aim hold, rest pose, grip-down flip, alternation, rank III double tip), collision 12 (no shot through a wall between a pivot and its barrel tip, clear pivot -> tip lines afterwards, unchanged search budgets, cut spark on the blade's swept segment and drawn there, Warden / Scrap teleports never sweep, drawn shields = block centres), cleanup 8 | `PASSIVE FORMATION checks=N failures=0 sections=5/5` |
| `visual/passive_formation_visual.gd` (both renderers; real arena, all three passives on Shared Passive Slots III, live targets, hero holds fire) | base 60 and max 64 (Gunslinger at 1280x720 and 640x480, Desert Reaper, Scattergunner; four moments each at different phases / aims: hero body + 6 / 8 formation sprites pairwise >= 2 px apart under the LIVE camera, drawn = fire pivots / block centres / cut sweeps, the revolvers were shooting; max asserts rank III everywhere), muzzle 21 (>= 6 real rank III shots: barrel tip = shot origin in reference AND window pixels, tracer starts there, gun along the shot; Warden cut sparks on the 3.4 m ring), lifecycle 6 (nothing shows during travel, the same clear formation returns, Restart builds a fresh clear base formation) | `PASSIVE FORMATION VISUAL captures=N checks=N failures=0 sections=4/4` (captures=0 headless) |

Intentionally changed expectations (each place carries a `CHANGED CONTRACT` comment; no minimum was lowered and no check removed; every replaced geometry check became an equally exact one):

| Suite | Change |
|---|---|
| `regression/sentinel_revolvers.gd` | rules: the orbit checks (1.1 m, 3.2 s, opposite angles) became side-pivot / hover / rest pose / bounded turn / muzzle-on-line / barrel length / recoil checks (12 -> 16 checks); presentation: the Skill Tree detail names "1.3 m to your left and right" (DE "links und rechts", "1,3"; PL "1,3"), the Warden row reads "Wider orbit: 3.1 m -> 3.4 m"; pools: camera-facing revolvers (barrel tip in the camera plane, grip-down flip, recoil on the firing gun only), art 13 x 7 with the muzzle column at the barrel tip, the bare-actor orbit phase became exact side pivots, rest pose and a teleport |
| `regression/sentinel_revolvers_gameplay.gd` | projectile: the shot starts at the logged barrel tip of a revolver 1.3 m beside the player, on its pivot line; walls b): the wall now stands between the player and the fixed LEFT revolver, the target lies on the open right |
| `regression/scrap_guardians.gd` | 2.2 m inner ring at 1.4 m (rules, rank_effect, bare actor); rules additionally prove every shipped lob (3 to 9 m) crosses the ring within the shield's reach |
| `regression/warden_blades.gd` | 3.1 / 3.4 m outer ring (rules, rank_effect, rank I row and text); pools additionally assert the trailed sprite (unchanged 16 x 8 blade art + stepped trail, blade-centring offset) |
| `regression/warden_blades_gameplay.gd` | ranks: the fixture Tank between the base and the rank I reach moved out with the ring (2.55 -> 4.25 m, same margins) |
| `visual/sentinel_revolvers_visual.gd` | revolvers checked at their side pivots (both sides, drawn at the fire pivots within the recoil) and pointing along the shot ON SCREEN; the combo asserts the revolvers sit well inside the 3.4 m blade ring |
| `visual/scrap_guardians_visual.gd` | shields on the 2.2 m ring at 1.4 m; the combo asserts the shield ring lies clearly outside the 1.3 m revolvers |
| `visual/warden_blades_visual.gd` | label only: the pulse ring radius is printed from the rules |

## Passive origins

Contract: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#passives) "Passive origins" (descriptors in `scripts/progression/passives/passive_catalog.gd`, resolvers `passive_origins.gd`, texts `scripts/ui/menus/passive_origin_text.gd`). Ships WITH a `.gd.uid` sidecar; reimport first (`--import`). Same lease / SHA-256 / section-minimum / exit-code conventions as the Passive Loadouts suite. The shared-node and achievement routes use TEST-ONLY descriptors on existing content (`shared.cure_capacity`, `carrion_vultures_defeated_25`); the shipped shared-node passive (Thunder Totem, `shared.thunder_totem`) is asserted by its exact origin data here and covered end to end by the Thunder Totem suites. The text helper, the selection dialog and the loadout panel are loaded at runtime, never preloaded.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/passive_origins.gd
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/passive_origins.gd` (pure + service) | catalog 16 (three exact character tree origins, 6 SP / Walking Speed 1, own tree only; CHANGED CONTRACT: exactly one shipped shared-node passive, Thunder Totem with its exact origin, no achievement passive shipped, slot counts), character 12 (buy, equip, no duplicate, tree respec removes, reversible), shared 17 (viewing character pays, ledger payer, pure resolve, no extra save state, codec, character respec keeps, shared respec refunds and removes), achievement 16 (earned = owned, schema-4 save, permanent through both respecs, no entitlement record), negative 18 (unknown kind, incomplete / malformed / foreign descriptors, later-game shared ledger, null profile), service 14 (view origin fields, shared purchase / respec through GameProgress on a memory store, old achievement save), text 26 (card / detail / owned / refusal lines for all three kinds, dialog card state, loadout hint, EN/DE/PL with translated names, catalog entries) | `PASSIVE ORIGINS checks=N failures=0 sections=7/7` |

## Trait core

Contract: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#passives) "Traits (cardless passives)" (kinds in `scripts/progression/passives/passive_catalog.gd`, rules `passive_traits.gd`, run set `passive_trait_set.gd`). Ships WITH a `.gd.uid` sidecar; reimport first (`--import`). Same SHA-256 / section-minimum / exit-code conventions as the Passive Loadouts suite. It runs on a SYNTHETIC table: two real automatic entries (Warden Blades, Carrion Swarm) mixed with four cardless fixture traits that never enter the live catalog. The expected lists and factors are independent literals. The live automatic and full-catalog lists come from `tests/fixtures/passive_contract.gd` (`AUTOMATIC_*` and `CATALOG_*` are separate expectations; a shipped trait grows only `CATALOG_*` and `TRAIT_*`). The controller, effect text, dialog and `UpgradeState` scripts are loaded at runtime, never preloaded.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/trait_core.gd
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/trait_core.gd` (pure + real build / UpgradeState / controller helpers) | kinds 33 (kind by the `upgrade_id` key alone, kind and category filters incl. a first non-empty Utility, deep copies, malformed rows; live: six automatic entries with one card each in order, then the twelve shipped cardless traits (no upgrade id, no card; the risk, combat and recovery groups exact prefixes), Utility Momentum, Soul Collector, Gambler, Overdrive, no fixture leak; `validate` on live, fixture and twelve bad tables), ownership 7 (fixture traits on the three real origin kinds; the achievement grant owns one on a real ProfileData, permanently), freeze 16 (a trait takes one of the same three slots, capacity clamps, junk, malformed entries; the real SkillTreeBuild keeps its automatic freeze, caches one neutral trait set and never freezes a fixture id), composition 26 (additive per channel x1.30 not x1.32, one multiplication, no compounding on repeat, automatic entries never contribute, each trait once, sanitizing and [0.25, 3.0] clamps, immutability, a bit-exact neutral empty set), offers 17 (every character: a bound trait adds no card, takes no build slot and leaves 14 seeded offer / pick rounds identical; a traits-only loadout keeps the exact unbound pool and offers), presentation 16 (no rank rows for a cardless id, exact EN / DE / PL trait lines and note, `.po` entries, unchanged automatic modal helpers, a shipped trait marked on its card and category line), hud 7 (trait HUD data without a rank, no numeral in the line, a real controller ignores non-catalog ids) | `TRAIT CORE checks=N failures=0 sections=7/7` |

## Risk, combat, recovery, fortune and survival traits

The combat traits (Berserker, Iron Skin, Predator) have their own suite, `tests/regression/trait_combat.gd` (row below), with the same conventions; it also ships with a `.gd.uid` sidecar. The recovery traits (Vampirism, Second Wind, Soul Collector) likewise: `tests/regression/trait_recovery.gd` (with its `.gd.uid`), the fortune traits (Gambler, Purified Blood, Overdrive): `tests/regression/trait_fortune.gd` (with its `.gd.uid`), and the survival traits (Executioner, Lone Survivor, Heavyweight): `tests/regression/trait_survival.gd` plus the rendered `tests/visual/trait_survival_visual.gd` (both with `.gd.uid` sidecars). The survival suite places enemies on exact grid offsets (whole metres and 1/1024 m) for the inclusive 3 m boundary, sets sturdy targets to an exact 1,000,000 maximum for the 30 percent boundary (300,000 / 299,999 / 300,001), proves the contact-time rule while a real bullet is still in flight, and fills the SHIPPED 240 live-enemy cap (the 241st spawn is refused) for the bounded isolation scan. The fortune suite steps the infected countdown through the Arena's own `advance_frame` and the Ultimate charge through the real `UltimateController.advance`, both in exact whole 60 Hz ticks (expiry at tick 2572 vs. 1800; a full charge at tick 4320 vs. 5400). Its hostile hits come from `tests/fixtures/explicit_attack_source.gd` through the production `CombatController` judge; timing boundaries (hit immunity, infection expiry) are stepped as exact whole frames of 1 / physics-ticks-per-second through the Arena's own `advance_frame`; the assist and causal enemy-field routes hand a real death to the Arena's enemy-effect branch. Real Predator hits use a sturdy ordinary Walker, a director elite Walker and a real Dune Abomination in its emergence (stationary, hittable); the other four boss types are spawned for the contact rule only.

Contract: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#passives) "Traits (cardless passives)" and [`docs/PASSIVES.md`](../docs/PASSIVES.md) "Risk traits" (data in `passive_catalog.gd`, conditions in `passive_trait_set.gd`, the per-run clock in `passive_trait_runtime.gd`). Ships WITH a `.gd.uid` sidecar; reimport first (`--import`). Same lease / SHA-256 / section-minimum / exit-code conventions as the Carrion Swarm gameplay suite. Every number is an independent literal (the suite's constants and `tests/fixtures/passive_contract.gd`). Momentum boundaries are counted in whole physics ticks (the runtime's own step counter; 180 at 60 Hz). The real runs use the shipped Arena with spawning off; attacks go through the Player's own trigger at sturdy Walkers spawned on clear axes.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/trait_risk.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/trait_survival.gd
<godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus --script res://tests/visual/trait_survival_visual.gd -- --out=<folder>/forward
<godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility --script res://tests/visual/trait_survival_visual.gd -- --out=<folder>/compat
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/trait_combat.gd` (pure + real Arena; contract: [`docs/PASSIVES.md`](../docs/PASSIVES.md) "Combat traits") | catalog 28 (Berserker / Iron Skin / Predator after the nine earlier entries as entries 10-12 of 18, achievement origins, Offensive 9 with Defensive / Utility as exact prefixes, distinct icons, cardless, exact values, exact EN texts, DE / PL rows, `.po`), rules 34 (Berserker's nine complete-step thresholds on fractional and odd maxima incl. both sides and the death cap; armour points under the 50 % cap at the SkillTreeBuild boundary; Momentum + Iron Skin x1.07 on the exact 3 s tick; Predator added into the weapon channel x1.25 / x1.55 / x1.95 in all six orders, never x1.625; payload copies and the contact rule; malformed missing-health conditions), ownership 15, neutral 24 (owned but unequipped, all three characters: plain interval, armour, walking, elite hits), berserker 45 (all three characters with Glass Cannon: nine thresholds each side, weapon floor under a x1.5 blessing, a real trigger's cooldown in whole physics ticks, healing reverses it, HUD EN / DE), ironskin 22 (bound armour, exact hit mitigation vs. the plain run, walking and previews), predator 38 (real shot / swing / pellet volley vs. an ordinary Walker, a real elite and a real Dune Abomination; Glass Cannon + Predator x1.30 / x1.55; all five boss types at contact; the enemy met first decides; bleed, reference volley, card preview and combat RNG untouched; the 240 live-enemy cap), lifecycle 17 (HUD entries, no visuals, never offered, pause freezes the cooldown, travel keeps armour and factors, Restart without stacking, RESULT freeze) | `TRAIT COMBAT checks=N failures=0 sections=8/8` |
| `regression/trait_recovery.gd` (pure + real Arena; contract: [`docs/PASSIVES.md`](../docs/PASSIVES.md) "Recovery traits") | catalog 28 (Vampirism / Second Wind / Soul Collector after the twelve earlier entries as entries 13-15 of 18, still six cards, achievement origins, filters 18 / 9 / 5 / 4 with 15 / 9 / 4 / 2 before the fortune traits and Utility starting Momentum, Soul Collector, distinct icons, exact values, exact EN texts, DE / PL rows, `.po`), rules 30 (effect sanitizing at every bound, `validate` reports, order-independent composition: largest share, summed charges capped at 3, summed heals of one kill, the run-XP clamp; the kill counter at 19 / 20 / 21 / 40; HUD entry kinds), xp 22 (the real `RunState.add_xp`: five 1-XP grants give 6, a level reached by the carried rest, an eleven-grant sequence without rounding loss against an independent level model, the per-grant clamp, exactly one bonus level, nothing after a loss, binding once; the rescue at exactly 0 HP and a hair above), ownership 11, vampirism 22 (real kills of every player family incl. passives count, hazard / debug, replayed, assist and causal kills never; exact +3 at the 20th, capped, spent at full health; identical reward RNG streams and seeded level-up offer vs. the unequipped run; HUD EN / DE), secondwind 40 (every character rescued to exactly 30 % through the production judge, toast / flash / HUD, the normal 2 s immunity in whole ticks, simultaneous lethal infecting hits, a carried Cure used, a fatal penalty stays an infection loss, the countdown's expiry in whole ticks, travel never refills, the unequipped control), soul 16 (real shards through the drain: ledger conserved, +20 % with carry, HUD XP bar, one bonus level, a level reached by the share, the result's level, nothing after the result), lifecycle 18 (all three in three slots in both orders, HUD, no card / slot / visual, never offered, pause, travel, Restart fresh) | `TRAIT RECOVERY checks=N failures=0 sections=8/8` |
| `regression/trait_fortune.gd` (pure + real Arena; contract: [`docs/PASSIVES.md`](../docs/PASSIVES.md) "Fortune traits") | catalog 28 (Gambler / Purified Blood / Overdrive after the fifteen earlier entries as entries 16-18, still six cards, achievement origins, filters 18 / 9 / 5 / 4, distinct icons, exact values, exact EN texts incl. Overdrive's 0.3125 s row, DE / PL rows, `.po`), rules 44 (luck points vs. rate channels in either order, Glass Cannon + Gambler x0.60, clamps and sign rules, `validate` reports, HUD entry kinds; `run_luck` with Fortune III and the 4.0 cap; one draw per Luck roll; the real UltimateCharge: bind once, 95 / 96 / 97 and 119 / 120 / 121 kills, 4319 / 4320 and 5399 / 5400 ticks, 96 kills + 2880 ticks, nothing banked while ready, consume keeps the gain; the real RunState: bind once, the supplied split, the 5 s penalty, bit-exact without the trait, the ten-tick expiry), ownership 15 (retroactive, decoded save, permanence, no auto-equip, every character, Gambler's stat preview and EN stat text, frozen build), gambler 25 (all three characters' bound maximum and Luck incl. Coin / Medkit controllers, identical RNG streams and roll counts vs. the unequipped run, Glass Cannon in both orders, HUD EN / DE), purified 32 (expiry at tick 2572 vs. 1800 with 2571 / 1799 alive, immunity and clock at full speed, HUD seconds and bar, the 5 s penalty, Steady Pulse 1.26 s vs. 1.8 s, a Cure, the next 27 s episode, Second Wind together, the unequipped control), overdrive 36 (no charge without a living enemy, 4320 vs. 5400 ticks, 96 vs. 120 kills, non-direct kills, nothing banked while ready, the busy rule, a new cycle keeps x1.25, no Ultimate = no charge, Soul Collector together), lifecycle 24 (three slots in both orders, HUD EN / DE / PL, no card / slot / visual, never offered, pause, travel, Restart without stacking, RESULT freeze) | `TRAIT FORTUNE checks=N failures=0 sections=7/7` |
| `regression/trait_survival.gd` (pure + real Arena; contract: [`docs/PASSIVES.md`](../docs/PASSIVES.md) "Survival traits") | catalog 36 (Executioner / Lone Survivor / Heavyweight after the eighteen earlier entries as entries 19-21, still six automatic entries and six cards, sixteen achievement grants with Carrion Swarm the only automatic one, filters 21 / 11 / 6 / 4, distinct 12 x 12 icons, exact values, exact EN texts, DE / PL rows and names, Executioner never named like the Phantom Executioner (full or compact), `.po`), rules 30 (the exact cross-multiplied 30 percent incl. 24.75 of 82.5, the inclusive 3 m radius, 14 malformed conditions dropped and reported, order-independent composition of three triples, the payload contact rule incl. Glass Cannon x1.65, Predator x1.60 never x1.6875, an elite boss once, the one clamp, copies, the current target health, the bounded scan over real Node3D lifetimes and levels, HUD kinds), ownership 18 (retroactive, decoded save, permanence, no auto-equip, every character, Heavyweight's preview 130 / 143 / 156 HP and 7.04 / 7.48 / 6.6 m/s, EN stat text, frozen build, Glass Cannon / Gambler / Iron Skin in the preview), neutral 12 (owned but unequipped: plain factors, payload defaults, no scan, plain per-hit references), executioner 38 (identical seeded combat RNG with all three equipped, 30 percent exactly / below / above with real shots, never a kill, the target's health at contact while the bullet flies, a real wounded Dune Abomination and all five boss types, real Reaper swings and the plain bleed basis, Last Stand x1.75, Predator x1.60 on a real elite and a real boss, a real elite boss once, Glass Cannon + Predator x1.90, HUD EN / DE / PL), lone 46 (the 3.0 m boundary both sides and on both axes, the 1.5 m level rule, dead / queued / removed / fresh / moved enemies, one scan per trigger, real shots isolated x1.20 and crowded x1.0, the frozen trigger snapshot both ways while the bullet flies, the 240 cap with the 241st refused and a scan bounded by the group, the melee negative control, Glass Cannon x1.50 never x1.56, Executioner x1.55, Last Stand x1.60, HUD), heavyweight 30 (all three characters: bound maximum, full start, walking live / permanent / real velocity, capped heal, armour; Glass Cannon 105, Iron Skin 6.4 m/s, Gambler 115 HP, Momentum x1.03 after 180 whole ticks), lifecycle 22 (three slots in both orders, the controller's HUD entry, no visual / card / build slot, HUD EN / DE / PL, the debug snapshot, pause, never offered, travel, Restart without stacking, RESULT) | `TRAIT SURVIVAL checks=N failures=0 sections=8/8` |
| `visual/trait_survival_visual.gd` (both renderers; 1280x720 and 640x480, EN / DE / PL) | catalog 66 (filter labels 21 / 11 / 6 / 4, D-pad Down through all 21 cards in order to Heavyweight, the footer, back and D-pad Up through all 21), survival 72 (translated names, never the Phantom's, locked states, exact rows, no ranks, legibility, the detail's last line), equip 120 (all three equipped through the real dialog after the wall-clock arming delay, the result line, the slot state, shared and character respecs), filters 72 (Offensive to Lone Survivor, Defensive to Heavyweight, Utility's four cards, All again) | `TRAIT SURVIVAL VISUAL captures=N checks=N failures=0 sections=4/4` (captures=0 headless) |
| `regression/trait_risk.gd` (pure + real Arena) | catalog 26 (ids, achievement origins, categories, distinct icons, cardless, exact values, exact EN texts, DE / PL rows, `.po`), rules 34 (x1.30 / x0.75, Last Stand strictly below 30 %, x1.70 added in either order, the tick-exact momentum ramp and reset, the walking predicate incl. wall push / slide / knockback / teleport / dash, malformed conditions dropped and reported), ownership 18 (retroactive grants, decoded save, the genuine First Steps run, every character, no auto-equip, permanence, frozen build vs. later loadout change, stat preview), neutral 10 (owned but unequipped: exactly the plain run), damage 15 (Glass Cannon: 75 HP, a real shot and a real swing exactly x1.30, plain stats / reference volley / bleed / enemy hits, card preview), health 16 (Last Stand boundaries in real runs, x1.70 shot, healing ends it on the next shot, HUD EN / DE), momentum 16 (exactly x1.15 on the 3 s tick, real velocity, stop / wall / teleport / dash never build it, HUD), lifecycle 16 (trait HUD entries, no visuals, pause / choice freeze, travel reset with held input, Restart without stacking, RESULT freeze) | `TRAIT RISK checks=N failures=0 sections=8/8` |

## Combat lifecycle and death effects

Contract: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#combat-lifecycle-and-effect-primitives) "Combat lifecycle and effect primitives". These scripts ship WITH `.gd.uid` sidecars; reimport first (`--import`). Same lease / SHA-256 / section-minimum / exit-code conventions as the Scrap Guardians suites. Test enemies are spawned through the real `SpawnDirector` and pinned in place (`player = null` skips their motion step; physics, collisions and the kill pipeline stay real); a `defeated` listener connected BEFORE the Arena's moves corpses to prove the frozen death point.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/combat_lifecycle.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/death_effects_gameplay.gd
<godot.exe> --path . --audio-driver Dummy --fixed-fps 60 --rendering-method forward_plus --script res://tests/visual/death_effects_visual.gd -- --out=<folder>/forward
<godot.exe> --path . --audio-driver Dummy --fixed-fps 60 --rendering-method gl_compatibility --script res://tests/visual/death_effects_visual.gd -- --out=<folder>/compat
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/combat_lifecycle.gd` (models + real arenas; Node-derived production scripts and the fixture `tests/fixtures/hazard_field_batch_probe.gd` are LOADED at runtime, never preloaded by the SceneTree main script, because they reference autoloads) | context 25 (frozen fields, refused writes, every DamageSource kind), queue 40 (cap / FIFO / overflow, read-only entries, gate, reentrant drain, clear / close during a drain, idempotent clear / close / reopen, separate instances; regression: clear / close / clear+push INSIDE the gate), batch 15 (regression: HazardField detached flush batch with clear_all / close / close+reopen / clear+push / evict_kind after the first creation, push and nested flush), death 28 (one context before `defeated`, 5 hits + reentrant listener = one notice / kill / shard, moved and freed corpse, shard at the frozen point; regression: a listener before the Arena moving the corpse and rewriting `death_cause` changes no blast, direct-kill class or drop point), removal 16 (distance cleanup, cap replacement, thinning, travel), sources 40 (real death per kind: blast and Soul Harvest permissions), geometry 17 (radius + body radius, height gap, wall, double collider, exclusion, candidate bound, puddle circle = shared primitive) | `COMBAT LIFECYCLE checks=N failures=0 sections=7/7` |
| `regression/death_effects_gameplay.gd` (real arenas) | puddle 15 (one real Bloated puddle at the frozen point, WARNING -> ACTIVE, contact boundary, no enemy damage), gates 16 (same-frame UPGRADE, pause, travel clean-up, closed field, result), powder 11 (real marked blast at the frozen point, wall, chain ban, counts), queue 15 (pause / modal freeze, clear during a drain, travel, result), budgets 7 (32 blasts vs 20 puddle requests in one frame; only 32 marks exist before the burst because `MAX_MARKS` = 32 evicts the oldest, the 33rd walker is marked after the first 32 deaths in the same burst and overflows the blast queue), density 11 (60 simultaneous deaths; prints the burst time as information), reaper 4 (MELEE death: Soul Harvest once, spread from the frozen point) | `DEATH EFFECTS GAMEPLAY checks=N failures=0 sections=7/7` |
| `visual/death_effects_visual.gd` (both renderers, 1280x720 / 640x480) | puddle 18 (real Bloated puddle WARNING and ACTIVE), powder 12 (real resolved blast next to a surviving tank), combined 14 (ACTIVE puddle + blast) | `DEATH EFFECTS VISUAL captures=N checks=N failures=0 sections=3/3` |

Existing assertions: one legacy Bloated steering-hook assertion was narrowly corrected and commented; every other existing assertion stayed intact.

## Enemy AI core and the distance-holding Bloated

Contract: [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#enemy-ai-core) "Enemy AI core". These scripts ship WITH `.gd.uid` sidecars; reimport first (`--import`). Same lease / SHA-256 / section-minimum / exit-code conventions as the combat lifecycle suites. Production Node scripts are LOADED at runtime, never preloaded by a SceneTree main script (enemy.gd references autoloads); the pure AI models are preloaded. Fixture: `tests/fixtures/hostile_service_stub.gd` (a bare stand-in for the run's HostileProjectiles: `grant` / `launch_result` / `live` / `close()`), used only by `enemy_ai_core.gd`. Unlike the Bloated spit suites, these gameplay and visual Bloateds MOVE at their shipped 1 m/s unless a section pins them.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/enemy_ai_core.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --max-fps 60 --script res://tests/regression/bloated_ranged_gameplay.gd
<godot.exe> --path . --audio-driver Dummy --fixed-fps 60 --rendering-method forward_plus --script res://tests/visual/bloated_ranged_visual.gd -- --out=<folder>/forward
<godot.exe> --path . --audio-driver Dummy --fixed-fps 60 --rendering-method gl_compatibility --script res://tests/visual/bloated_ranged_visual.gd -- --out=<folder>/compat
```

| Suite | Sections (minimum checks) | Summary |
|---|---|---|
| `regression/enemy_ai_core.gd` (pure models + a REAL Bloated in a bare physics sandbox) | band 12 (RangeBand sanitizing, NaN / INF, inverted, zero hysteresis, fit into 3..7 m), intent 30 (classification, every hysteresis transition, no zigzag under +-0.1 m jitter, creeping retreat, zero / NaN / INF, CHASE / CLOSE_IN, cornered fallback 0.6 s / 1.5 s, reset), phase 50 (READY -> WINDUP -> fire event -> COOLDOWN, one advance, retry, idempotent finish / abort, reentrant start, priming; the fire event is published ONCE per windup: `advance(0.0)`, further steps and invalid deltas before `finish()` never repeat it, only a new windup or a legacy `prime_windup(true)` re-arms it), context 20 (target id / jump change, away direction at zero distance, active / visible time, line memory, service states), composition 60 (source contracts, legacy chase without a service, ranged APPROACH / HOLD / RETREAT with exact velocities and steering kinds, legacy property adapters, reentrant cancel / close, closed / frozen service, zero distance, target change, death during a windup; a MOVING body with a closed / freed / frozen service: no motion, no decision, frozen clocks, knockback still moves it; a retreat 1.35 m from the player into a finite rear wall navigates around it), cost 2 (prints `info: ai_core_update_usec=...`) | `ENEMY AI CORE checks=N failures=0 sections=6/6` |
| `regression/bloated_ranged_gameplay.gd` (real arenas) | approach 10 (9 m -> HOLD at ~5.8 m, never faster, off screen closes in to ~4.2 m without spitting), hold 10 (warning from the band, no voluntary motion, knockback moves it, fixed target, one shot, facing back to the player), retreat 10 (2.2 m -> ~4.2 m, never faster, no zigzag, knockback / Ultimate pull still move it), walls 22 (finite wall, cactus cylinder, sealed U-pocket, and a finite rear wall 1.35 m from the real player: no tunnel, never faster, escapes around finite walls even next to the player, bounded fallback only in the sealed pocket, bounded probes, no endless side flipping), sight 8 (blocked line -> reposition -> spit, line checks retry-bounded), crowd 6 (blocked by a ring of bodies, no overlap, crowd rest still enabled), pocket 6 (240 enemies incl. 8 Bloateds in a walled pocket; prints `info: DENSITY bloated_pocket240 ...` as information only), lifecycle 22 (pause without catch-up, travel cancel idempotent, death asserted synchronously and then only by instance id / pool counters (the corpse may be freed by its death squash), RESULT closes, a closed service starts nothing, a moving Bloated stops every voluntary action after RESULT while knockback still moves it), reentry 24 (a real Bloated with physics disabled; a cancel fired synchronously from the warning art's first `child_entered_tree` and then from the reused charge's `visibility_changed`: charge, hint and marker EACH hidden, READY, no slot, no shot, the art set reused; after the cooldown a valid warning shows all three parts and fires exactly once) | `BLOATED RANGED GAMEPLAY checks=N failures=0 sections=9/9` |
| `visual/bloated_ranged_visual.gd` (both renderers, 1280x720 / 640x480) | stance 16 (approach, hold, retreat with facing), warning 8 (marker on the player's feet while holding), sight 6 (repositioning behind a visible test wall) | `BLOATED RANGED VISUAL captures=N checks=N failures=0 sections=3/3` |

Existing assertions of other suites are unchanged by the enemy AI core. `regression/enemy_ai_core.gd` asserts the one-time fire-event contract (a due windup does NOT keep reporting until `finish()`). The Bloated spit suites pin their Bloateds (`movement_speed = 0`), and the sandbox suites (`enemy_obstacle_avoidance.gd`, `obelisk_zone.gd`, `body_collisions.gd`) bind no HostileProjectiles, so their Bloateds keep the legacy chase; the source contract of `enemy_obstacle_avoidance.gd` (`spit_state == SPIT_WARNING` -> `KIND_NONE`, else `super()`) still holds. Run those suites to confirm it.

Persistence recovery edge cases are covered by
`tests/regression/progression_recovery_edges.gd`: after an interrupted save,
a second failed or altered write must retain the latest verified temporary
copy. Run it with the same headless arguments as the other regression suites.
It prints `PROGRESSION RECOVERY EDGES checks=N failures=M`.

These are versioned test suites for Undead Dunes (Godot **4.7.2**, standard GDScript). They are plain `SceneTree` scripts with no third-party test framework.

`tests/*` is excluded from every export (`export_presets.cfg`), so nothing here ships.

## Layout

| Folder | Contents |
|---|---|
| `regression/` | Headless gameplay and architecture regressions: core rules, the optional boss, presentation, **arena composition**, **platform seam**, **resource paths and script UIDs**, **meta progression** (profiles/store/rules and scene wiring) |
| `validation/` | Headless validation of presentation, controls and rumble, languages, and the text catalogs (`text_catalog.gd`) |
| `audio/` | Headless PCM checks of synthesized music and SFX recipes |
| `visual/` | Screenshot captures. They need a rendering device (not `--headless`), except where noted |
| `tools/` | Developer tools: parse scan, strict-warning setup, input-map dump |
| `fixtures/` | Test-only doubles: `probe_encounter.gd` (alternative `RunEncounter`), `fake_platform_provider.gd`, `faulty_profile_store.gd` (disk-backed, failure injection inside `tests/output/`), `faulty_memory_profile_store.gd` (in-memory, failure injection). Never referenced by production code |
| `support/` | `test_paths.gd`: output folder resolution (`--out=` or `res://tests/output/<suite>/`) |
| `output/` | Generated files (git-ignored, created on demand) |

## Preconditions

1. Use **Godot 4.7.2**, preferably the console executable on Windows (`Godot_v4.7.2-stable_win64_console.exe`), so output and exit codes reach the terminal. Below it is written as `<godot_console.exe>`.
2. Run every command from the project root. No path in any suite is absolute. The suites resolve everything through `res://` and use `--path .`.
3. Import the project first:
   ```
   <godot_console.exe> --headless --path . --editor --import --quit
   ```
   Import after adding, moving or removing resources so the class and UID caches match the current checkout.
4. Every suite exits with code **0** on success and **1** on failure, and prints one summary line.

## Headless entry points

All of these use `--headless --audio-driver Dummy`:

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/core_regression.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/arena_composition.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/platform_seam.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/steam_progress.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/resource_paths.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/saint_independent.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/presentation_independent.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/progression_profiles.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/progression_wiring.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/achievement_icon_slots.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/achievement_foundation.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/specialist_enemies.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/identity_encounter.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/combat_identity_progression.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/body_collisions.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/mutation_shards.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/mutation_shards_load.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/cure_resonance.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/cure_resonance_load.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/oasis_pool.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/enemy_obstacle_avoidance.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/resonance_item_pickups.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/upgrade_readability.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/level_up_rerolls.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/obelisk_zone.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/mutation_pool.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/character_skill_expansion.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/character_skill_expansion_load.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/validation/combat_identity_validation.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/validation/presentation_validation.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/validation/controls_rumble_validation.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/validation/language_validation.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/validation/text_catalog.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/audio_recipes.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/scythe_saint_audio.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/victory_music.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/victory_music.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/character_skill_audio.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/character_skill_audio.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/cistern_authoring.gd
<godot_console.exe> --headless --path . --script res://tests/visual/merge_sprite_check.gd
<godot_console.exe> --headless --path . --script res://tests/tools/scan_scripts.gd
<godot_console.exe> --headless --path . --script res://tests/tools/input_dump.gd
```

| Suite | Summary line |
|---|---|
| `regression/core_regression.gd` | `COORDINATOR REGRESSION PASS checks=N` (stops at the first failure) |
| `regression/arena_composition.gd` | `ARENA COMPOSITION checks=N failures=M` |
| `regression/platform_seam.gd` | `PLATFORM SEAM checks=N failures=M` |
| `regression/steam_progress.gd` (optional Steam adapter and real `GameProgress` paths against the fake GodotSteam backend; per-section minimums) | `SECTION <name>` markers and `SECTION <name> checks=N` totals, then `STEAM PROGRESS checks=N failures=M sections=9/9` |
| `regression/resource_paths.gd` | `RESOURCE PATHS checks=N failures=M` |
| `regression/saint_independent.gd` | `SECTION <name> checks=N` lines, then `INDEPENDENT SAINT checks=N failures=M` |
| `regression/presentation_independent.gd` | `PRESENTATION INDEPENDENT checks=N failures=M` |
| `regression/progression_profiles.gd` | `PROGRESSION PROFILES checks=N failures=M` |
| `regression/profile_erase_store.gd` (Delete Savegame store transaction and service reset; real disk fixtures below `tests/output/` and `MemoryProfileStore`; marker authority and "marker lost" negatives; minimum 400 checks) | `PROFILE ERASE STORE checks=N failures=M` |
| `regression/delete_savegame_menu.gd` (Delete Savegame button and dialog: Title only, keyboard / controller / mouse, failures, EN/DE/PL, layout; fixture leases only; minimum 110 checks) | `DELETE SAVEGAME MENU checks=N failures=M` |
| `regression/progression_wiring.gd` | `PROGRESSION WIRING checks=N failures=M` |
| `regression/achievement_icon_slots.gd` (empty and one-icon frames on a pair-free fixture copy; `real_pairs`: all 16 reviewed pairs locked / earned / mixed in the real Progress menu) | `SECTION <name>` markers and `SECTION <name> checks=N` totals, then `ACHIEVEMENT ICON SLOTS checks=N failures=M sections=13/13` |
| `regression/achievement_foundation.gd` (AchievementReporter, catalog trackers, typed AchievementProgress; all 16 achievements just before / at their thresholds, result-only vs immediate, dedupe, taint and debug refusal, hunter source validation, dependent unlock and passive ownership, old profile, reload, the real Arena with an injected reporter and real signals) | `SECTION <name>` markers and `SECTION <name> checks=N` totals, then `ACHIEVEMENT FOUNDATION checks=N failures=M sections=10/10` |
| `regression/specialist_enemies.gd` | `SPECIALIST ENEMIES checks=N failures=M` |
| `regression/identity_encounter.gd` | `IDENTITY ENCOUNTER checks=N failures=M` |
| `regression/combat_identity_progression.gd` | `COMBAT IDENTITY PROGRESSION checks=N failures=M` |
| `regression/body_collisions.gd` | `BODY COLLISIONS checks=N failures=M` |
| `regression/mutation_shards.gd` | `MUTATION SHARDS checks=N failures=M` |
| `regression/mutation_shards_load.gd` | `MUTATION SHARDS LOAD checks=N failures=M` (plus informational `info:` timing lines) |
| `regression/cure_resonance.gd` | `CURE RESONANCE checks=N failures=M` |
| `regression/cure_resonance_load.gd` | `CURE RESONANCE LOAD checks=N failures=M` (plus informational `info:` timing lines) |
| `regression/oasis_pool.gd` | `OASIS POOL checks=N failures=M` |
| `regression/enemy_obstacle_avoidance.gd` | `ENEMY OBSTACLE AVOIDANCE checks=N failures=M` (plus informational `root cause`, `eligibility`, `sealed`, `head-on`, `stress` (closed ring, ring with gaps, saturated) and `cistern crowd` lines) |
| `regression/resonance_item_pickups.gd` | `RESONANCE ITEM PICKUPS checks=N failures=M` |
| `regression/upgrade_readability.gd` | `UPGRADE READABILITY checks=N failures=M` |
| `regression/level_up_rerolls.gd` | `LEVEL-UP REROLLS checks=N failures=M` |
| `regression/obelisk_zone.gd` | `OBELISK ZONE checks=N failures=M` |
| `regression/mutation_pool.gd` | `MUTATION POOL checks=N failures=M` |
| `regression/character_skill_expansion.gd` | `SECTION <name>` markers and `SECTION <name> checks=N` totals, then `CHARACTER SKILL EXPANSION checks=N failures=M sections=10/10` |
| `regression/character_skill_expansion_load.gd` | `SECTION <scenario>` markers, `info:` frame/crowd/bounds/query lines, then `CHARACTER SKILL EXPANSION LOAD checks=N failures=M scenarios=6/6` |
| `validation/combat_identity_validation.gd` | `COMBAT IDENTITY VALIDATION checks=N failures=M` |
| `validation/presentation_validation.gd` | `PRESENTATION VALIDATION passed=N failed=M` |
| `validation/controls_rumble_validation.gd` | `CONTROLS RUMBLE VALIDATION passed=N failed=M` |
| `validation/language_validation.gd` | `LANGUAGE VALIDATION checks=N failures=M` |
| `validation/text_catalog.gd` (neutral-key catalog and literal UI text guard; see [Text catalog guard](#text-catalog-guard)) | `SECTION <name> checks=N` lines (catalog, controls, resolve, scan, live, isolation), then `TEXT CATALOG checks=N failures=M` |
| `audio/audio_recipes.gd`, `audio/scythe_saint_audio.gd` | `AUDIO PCM checked=N failed=M` |
| `audio/victory_music.gd` | `SECTION <name> checks=N` lines, then `VICTORY MUSIC PCM checks=N failures=M` |
| `regression/victory_music.gd` | `SECTION <name> checks=N` lines, then `VICTORY MUSIC checks=N failures=M` |
| `audio/victory_music_audition.gd` | `WROTE <path> ...` lines, then `VICTORY MUSIC AUDITION files=N failed=M` (listening fixture) |
| `audio/character_skill_audio.gd` | `SECTION <name>` markers, `info: pcm <id> ...` lines, `SECTION <name> checks=N` totals, then `CHARACTER SKILL AUDIO PCM checks=N failures=M sections=5/5` |
| `regression/character_skill_audio.gd` | `SECTION <name>` markers and `SECTION <name> checks=N` totals, `info: stress ...` lines, then `CHARACTER SKILL AUDIO checks=N failures=M sections=9/9` |
| `audio/character_skill_audio_audition.gd` | `WROTE <path> ...` lines, `MANIFEST <path>`, then `CHARACTER SKILL AUDIO AUDITION files=N failed=M` (listening fixture) |
| `regression/cistern_authoring.gd` | `SECTION <name>` markers and `SECTION <name> checks=N` totals, then `CISTERN AUTHORING checks=N failures=M sections=14/14` (see [Cistern authoring](#cistern-authoring)) |
| `visual/merge_sprite_check.gd` | `MERGE SPRITES checks=N failures=M` |
| `tools/scan_scripts.gd` | `COORDINATOR PARSER checked=N failed=M` |
| `tools/input_dump.gd` | Input map listing (informational; no pass or fail) |

### Interpreting counts

Check counts reflect assertions, not separate hardware scenarios. Counts can
grow as resources, scripts or regression cases are added. `scan_scripts` counts
every `.gd` under `res://scripts`; `resource_paths` discovers the current tree.

Record the summary and any failures for the exact checkout being reviewed.

### What the suites cover

- **`resource_paths.gd`**
  - Loads authored production resources and scenes, compiles first-party scripts,
    and checks that every script has a valid, unique, registered UID resolving to
    its current path. Generated test output and third-party addon scripts are
    excluded. No historical move list or network connection is required.

- **`arena_composition.gd`**
  - Composition: the full controller list under `Controllers` (current total: see the composition note under Coin Rewards) (the Mutation Shard controller right after the cures, the Resonance Gland controller right after the shards, the `CoinDropController` right after the gland, the `MedkitDropController` after the Coins, the reward-chest controller last), one shared `RunFlow`, every signal connected exactly once, the default authored encounter bound, no debug hooks in a normal run, GameUI menu order.
  - Two runs: Restart and Title free the old arena with its controllers, menus and models; the second run starts clean; GameInput subscriptions and the pause flag are released.
  - Exclusivity: one paused choice at a time; Escape and travel cannot skip it; redraws never reroll; a result replaces it exactly once; late clicks are ignored.
  - Stale deferred openings after a same-frame result, and resume order (mutation before queued level-up, without an unpaused frame).
  - Configurations: an alternative arena bound to the `probe_encounter` fixture; the debug fixture with `debug_skip_encounters`; a source scan proving that the base Arena names no concrete area or encounter.
  - A result during the travel fade: the tween is killed, nothing is swapped, and the result is shown once.
  - Meta progression wiring: one eligible `ProgressRun` per arena with frozen character, mode and starting map, milestone signals wired once, Restart abandons the old record without a result, a stale result is rejected, the explicit debug fixture is tainted.
  - The authored encounter list is counted from the scene (the cistern trial first, then the Forgotten Shelter); the Shelter's `EncounterModal` is registered once; the base Arena also names no `shelter`, `vulture` or `scorpion`.
- **`specialist_enemies.gd`** (Combat and Identity, real arena, manual fixed-step enemies)
  - Every Carrion Vulture and Burrowing Scorpion phase transition in order; landing/emerge point fixed at the warning start and never following the player; full warning before any strike; harmless airborne, buried and emerging phases; strikes infect only inside the marked circle through the ordinary contact judge; hittable, harmless recovery of at least 1.4 s; pause freezes the warning; no attack starts off screen; bounded hiding surfaces without a strike.
  - Real Pistol, Shotgun and Scythe paths: untargetable phases take no damage or bleed and do not spend pierce (the shot hits a zombie behind); preexisting bleed pauses with its remaining ticks and resumes; knockback only in accepting phases; the vulnerable phase is hit.
  - The run-owned attack budget (at most two committed specialist attacks, one vulture); slots released on death, despawn, area clean-up and distance cleanup, which reward nothing; genuine kills are tallied by enemy id.
  - Spawn tables: weights moved (each stage still sums to 1), both specialists before 4:00 on the surface, none in the cistern pool, unchanged trial waves, income and live cap; a seeded SpawnBudget simulation respects `max_alive`.
- **`identity_encounter.gd`** (the Forgotten Shelter with real scenes, flow, BlessingState and GameProgress leases)
  - Data, equal power budget of both identity blessings, catalogs; the seeded appearance roll; safe placement; pause and boss events delay it.
  - Human, Mutated and undecided-mutation (still Human) paths; Leave/cancel and retry; one shared reward reservation against repeated confirmation, replayed milestones, mutating later, travel and re-entry; an identity change while the card is open (signal and silent paths).
  - Blockers at open and confirmation (due boss, boss warning, due Survival win), travel and pause cannot skip the card, a result preempts it, the Survival schedule is untouched and a due boss starts right after; debug fixture taint; an abandoned run keeps its milestone.
- **`combat_identity_progression.gd`** (models, GameProgress under a lease, one real arena)
  - New metrics, per-enemy kill metrics bounded by the run's kills (never double-counted), tampered and legacy facts, the shelter milestone's identity subjects, the bounded ProgressRun tally, an old schema-1 profile without the new keys (unknown ids kept, round trip, reload repeats nothing), the new achievement rules, stale/tainted/abandoned runs, and genuine kills committed at a lost result.
- **`combat_identity_validation.gd`** (real input events)
  - Keyboard (E, Escape = Leave, Enter on Accept), mouse and synthetic controller (A, D-pad, B) from gameplay through the Shelter card and back; held input safety; live German/Polish switch without reroll; the longest card fits 1280x720 in the pseudo locale, German and Polish.
- **`platform_seam.gd`**
  - The readiness state machine of `PlatformProvider` with `NullPlatformProvider` and the test-only fake: refusal before READY, duplicate collapse, confirmation only after flush, terminal SHUT_DOWN, retry from FAILED; the null provider verifies no account and accepts no progress.
  - No storefront autoload; `undead_dunes/steam/enabled=false` and `app_id=0` pinned in `project.godot`; no enabled `steam/...` engine/extension setting; no `steam_appid.txt`.
  - Steam SDK call names appear only in `scripts/platform/steam/` (exactly the bootstrap and the adapter), only dynamically (no `Steam.<member>`), the engine singleton lookup only in the bootstrap, `steamInitEx(app_id, false)` without an embedded pump; the real `GameProgress` stays offline and local.
  - It says nothing about Steam itself.
- **`steam_progress.gd`** (no network, no SDK: `tests/fixtures/fake_steam_api.gd` has the GodotSteam method and signal names, memory vs stored state, increment-only stats that auto-unlock at their maximum, scripted failures)
  - `names`: all 16 API names and the eight `STAT_*` names pinned independently; schema hygiene; app id validation (0, 480, out of range refused).
  - `config` / `lifecycle`: settings off by default, bootstrap refusals, a disabled `GameProgress` never touches an injected backend; explicit init, app and account checks, bounded readiness probes, missing methods, exactly-once shutdown.
  - `achievements` / `stats`: immediate set, coalesced store, confirmation only by a matching OK callback, earlier unlocks, false results, failed / missing / late / foreign callbacks, in-flight changes, bounded backoff and parking; capped absolute stats, no redundant writes, higher remote counts kept, 120 s batching, flush, direct awards at the stat maximum.
  - `service`: a fresh instance of the real `progression_service.gd` bound through `boot_platform()` before loading; reconciliation of an old profile; every partial path through real runs (kills, best time, distinct identities and characters, results); no import from Steam; tainted runs.
  - `guards` / `cloud`: debug leases, Delete Savegame, a foreign file (READ_ONLY), account and app switch, boot failures, pause pump, exit flush; `steam_<SteamID64>` folders and the exact `profile.json` Auto-Cloud pattern. Teardown checks that the real user files are unchanged (SHA-256). Passing it says nothing about Steam itself.
- **`progression_profiles.gd`** (no gameplay scenes)
  - Owner ids and safe profile folders; codec round trip, deterministic output, preserved unknown ids; empty, truncated, oversized, wrong-type, non-integral and infinite input; future schema and foreign owner.
  - Disk store in isolated `tests/output/progression_profiles/` folders: loading creates nothing, backup rotation, recovery from backup and temp, quarantine of unreadable files (bounded), protected newer and foreign files, interrupted rotation and promotion, truncated and failed writes. The folders are deleted at the end.
  - Metrics from run facts and milestones (Survival only with the real requirement, Endless without victory, optional and scheduled bosses separate), deterministic evaluation with prerequisite chains, idempotence across reloads.
  - Catalog validation of every authoring mistake, the shipped catalog (default access for every character and the Desert Dunes, no Cistern lock), test-only future character and starting-world locks, random selection of available content only.
  - `ProgressRun` lifecycle and taint; `GameProgress` under a lease: one batched save per frame, mirror only to a READY fake provider, stale and tainted runs ignored, save failure kept in memory and retried, read-only newer profile, unreadable profile, lease restore.
- **`progression_wiring.gd`** (real scenes, synthetic controller and keyboard input)
  - Title and Pause Progress screen: focus order, D-pad/stick, Confirm, Back/Escape close only the screen, mouse, a paused run stays paused, the pause button is ignored behind it.
  - A finished run commits once (duplicates, stale commits, Restart, Title and reload add nothing); a genuine Survival win and a forged one; a real cistern trial clear and an aborted trial; a real Thirsting Saint victory, replays, a late status and a lost Saint.
  - Debug fixture taint and its nested lease; a locked shipped character in a TEST catalog: disabled card, fallback, refused Play, run-start gate, starting-world fallback, debug bypass taint, unlock by the real rule.
  - Live German and Polish re-rendering without awards; the non-focus, deduplicated notice; layout budget at 1280x720 in pseudo, German and Polish.
  - Intentionally changed expectation (Achievement Icon Slots, commented in the suite): the earned row's `AchievementProgress` bar is reached through `get_row_text_box(0)`, because an achievement row's child 0 is now the icon + text `Layout`. Same bar, same assertion.
- **`achievement_icon_slots.gd`** (the real Progress scene over the title, all four persistence leases, the real input/locale/audio/profile files and every shipped achievement `.tres` compared by SHA-256)
  - `data`: the 14 shipped definitions keep order, ids, rules and `platform_api_name`; every `icon` is null and no `.tres` references a texture; the exported Inspector field; validation, rule evaluation and the encoded profile are identical with icons.
  - `empty_rows`: every shipped row has exactly one EMPTY square frame (64 px art area + 2 px border) on its left and the same text-column anchor; frame and art ignore focus and mouse; no text inside the frame; the row is the one focus target.
  - `textures`/`status`: deterministic in-memory checker textures (square, 3:1, 1:3, 8x8, 256x256, 50x30) assigned to the SHARED definitions (populated, then mixed) and restored: the texture is shown with nearest filtering and keep-aspect fit (an independent fit calculation stays inside the art area, keeps the aspect, fills the long side, centred), frame/row/text geometry, status text and progress bar unchanged; earned rows have a gold frame and full colour, unearned a neutral frame and dimmed art, and the TEXT always states the status.
  - `concealed`: a `"hidden"` view keeps its frame empty with identical size. `responsive`: `side_for_width` bounds (64 down to 40) and a deliberately narrowed panel (stress fixture) shrinking every frame consistently.
  - `navigation`/`content_tab`: D-pad through every row (focus never on the frame, the row scrolls into view), keyboard Up, a mouse click on the empty frame focuses its ROW, tabs, controller Back and Escape; Content rows keep their text-only layout (no frame, child 0 is the text VBox) and texts.
  - `rerender`: the focused row id and the scroll offset survive DE/PL/pseudo/EN switches, a live award that reorders rows and an art change (exact geometry); device and prompt-family switches rebuild nothing; tab switches still start at the top. `no_grants`: opening, rendering, art changes and closing grant, save and change nothing.
  - `layout`: a TEST catalog (duplicated shipped definitions plus a long earned and a long locked entry, mixed art) in EN/DE/PL/pseudo at 1280x720, 640x480 and 1920x1080: every row scrolled into view with every wrapped line visible inside its text column, frame and text inside the row, the list clear of Back and the prompt footer, the panel inside the LOGICAL visible rect. Headless may not apply window sizes; the suite prints the applied size and checks against the actual logical rect.
  - Section minimums: data 90, empty_rows 200, textures 300, status 28, concealed 8, responsive 20, navigation 40, content_tab 20, rerender 25, no_grants 8, layout 1500, teardown 10. A section below its minimum fails as `FAIL: SECTION INCOMPLETE`.

## Visual entry points (rendering device required)

Run these without `--headless`. Captures go to `res://tests/output/<suite>/` (git-ignored) unless `-- --out=<folder>` is given:

```
<godot_console.exe> --path . --script res://tests/visual/saint_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --script res://tests/visual/presentation_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/delete_savegame_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --script res://tests/visual/language_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --script res://tests/visual/prompt_glyph_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --script res://tests/visual/merge_sprite_check.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/progression_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/achievement_icon_slots_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/combat_identity_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/hud_layout_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/mutation_shards_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/cure_resonance_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/oasis_pool_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/enemy_obstacle_avoidance_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/resonance_item_pickups_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/upgrade_readability_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/level_up_rerolls_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/obelisk_zone_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/mutation_pool_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/cistern_authoring_visual.gd [-- --out=<folder>]
```

`mutation_pool_visual.gd` renders the real mutation modal over paused arenas (fixed seeds) in English, German, Polish and the pseudo locale (`en_XA`) at 640x480 and 1280x720: `first-*` (milestone 1 after a real healed infection: three seeded cards + Remain Human) and `stacked-*` (a run owning Predatory Hunger at milestone 2: Plague Core with its healthy drawback, current condition and infected/near/far scenarios, Infected Arm with stacked near/far previews, Crystal Veins with the Resonance exception and the composed XP bonus, and No further mutation). Resize coverage: `first-show-de-1280x720` (the modal's very first show in German, the case most prone to clipping), `*-resize-<locale>-<size>` checks for DE/PL/`en_XA` across repeated 1280x720 <-> 640x480 resizes plus focus of all four cards, and `*-settled-en_XA-1280x720` captures; every scene additionally checks that the panel keeps the outer margin and is centred on the actual canvas. Headless it runs only its checks (cards on screen and inside their cards at full height, readable size, no placeholder, decline title, every card reachable by focus, frozen offer). It prints `MUTATION POOL VISUAL captures=N checks=N failures=M`.

`obelisk_zone_visual.gd` renders the 4.5 m Cursed Obelisk circle over real, paused Timed Survival arenas (fixed seeds, explicit `advance_frame` steps only) in English, German, Polish and the long developer pseudo locale (`en_XA`) at 1280x720, 1920x1080 and 640x480 (24 captures): `inside-<locale>-<size>` (the Desert Reaper inside the circle with a 6.0 / 12 s hold, two Walkers inside and a Walker, a Scarab and a Jackal outside on clear sand) and `outside-<locale>-<size>` (the player stepped out: reset toast, distance objective, OBELISK arrow). Each capture checks the 4.5 m ring and disc, the marker on the ground ray hit, the active zone and every placed enemy's pursuit factor (0.7 outside only while the player is inside), and that the objective line, the hold bar and the toast are visible, inside the viewport and not truncated; an informational line counts ring samples on screen. HUD checks run on a settled layout (after the engine's deferred minimum-size/container pass, as before every drawn frame; the pre-layout line state is printed for reference only): every wrapped objective line fits (`get_visible_line_count() >= get_line_count()`), the label is as tall as its combined minimum size, an independent `TextParagraph` shaping of the same text at the label's content width fits the allocated height, the label lies inside the side panel, and every other visible side-panel row ends above or starts below it. It prints `OBELISK ZONE VISUAL captures=N issues=M` and exits 1 when an issue was found.

`resonance_item_pickups_visual.gd` captures, over real paused arenas with fixed seeds and explicitly placed items (no combat or loot RNG): Resonance with three Mutation Shards, an ordinary Cure, a reward (boss-source) Cure and a gland at 4.5 - 6.5 m before, during (three fixed steps: every item mid-flight with its pixel shadow) and after the pull (`mixed_before.png`, `mixed_during.png`, `mixed_after.png`, everything collected through the normal paths); a full healthy pouch where shards and the gland fly but both Cures stay (`full_before.png`, `full_during.png`, `full_after.png`); a flight frozen behind the pause menu (`paused.png`) and the buff expiring mid-flight (`expired.png`). Every capture prints its real counters (`info:` lines) and every claim is asserted, headless too. It prints `RESONANCE ITEM PICKUPS VISUAL captures=N checks=N failures=M`.

`enemy_obstacle_avoidance_visual.gd` renders a deterministic routing scene (real cacti, a pair of touching cacti leaving a single-file gap to the single cactus, a finite wall and a U-shaped pocket; two Walkers, two Runners and two Scarabs with fixed seeds, all solid bodies) with each actor's REAL travelled path drawn as a line and a counter overlay, and captures `before.png`, `detour.png` (the first frame with three actors detouring) and `recovered.png` (the settled end, with one route line per actor). The tree is paused while each capture is taken, so the route history misses no physics step. The routing checks judge every actor's ROUTE HISTORY, not an instantaneous contact count. Enemies do not shove each other, so pursuers arriving from one side correctly queue behind the first ones instead of all touching the player. The checks are:

- every actor completes its route within 20 s (in the approach zone of 3 m, with no scenery collider, inflated by its body radius, left on its straight line to the player);
- no actor ends held by scenery;
- every stopped actor that is not at the player is queued on a closer enemy body and is clear of scenery;
- at least three actors touch the player;
- no detour waits out the 12 s cap;
- there is no collider crossing and no over-speed step.

Per-actor `route #i` lines print the history. A second scene renders 240 Walkers/Runners against a ring of walls with four gaps for 360 frames and prints the RENDERED frame times (average, 95th percentile, worst; machine dependent, informational, never asserted) plus `crowd.png`. Headless it runs only its checks. It prints `ENEMY OBSTACLE AVOIDANCE VISUAL captures=N checks=N failures=M`.

`oasis_pool_visual.gd` captures, over real paused arenas with fixed seeds, two representative three-card oasis offers (`cards-a-*`: Scavenge Supplies, an infected Cleansing Spring and an Oasis Ward replacing a running Desert Hunter; `cards-b-*`: Offering, Steady Pulse replacing a running Ward with its charges and Resonant Water refreshing a running Resonance) in English, German and Polish at 1280x720, 1920x1080 and 640x480 with keyboard prompts, plus PlayStation and Xbox prompt families at 1280x720 (`-playstation`, `-xbox`), and the HUD side panel with an active Oasis Ward ("charges left"), active Resonance and a reward toast (`hud-*`). Headless (and for the pseudo locale) it runs only its checks: three visible cards, no unresolved placeholder or bracketed button text, every card on screen, the panel within the 1280x720 logical canvas, the live prompt bar, the HUD lines inside the side panel and the toast clear of the reserved HUD rects. A third, WOUNDED set (`cards-c-<locale>-<size>[-playstation|-xbox]`: Mend Wounds, Drink Deeply and Scavenge Supplies) in English, German and Polish at all three sizes and with both pad families at 1280x720 (no `en_XA` pass for this set) is also captured. Its fixture clears the Cures and immunity, then applies ONE real accepted 40 HP infecting hit through `RunState.apply_player_hit` (100 -> 60 HP, infected). The checks read the REAL offer (`OasisController` -> `OasisRewardModel`) and the REAL `OasisRewardMenu` ChoiceCards found by option id: all three ids are offered; the frozen heal is the shipped 25 HP; Drink is in its cleanse mode; the Mend card is shown and enabled; its benefit row equals the catalog line rendered from the live HP / max HP / 25 (English exactly "+25 health now (60 -> 85 of 100)", German/Polish translated and keeping 25 / 60 / 85 / 100); its condition row says the infection and Cures are unchanged; its title is rendered; and the Drink card shows the cleanse and no Mend line. The placeholder, bracket, on-screen, panel-size and prompt-bar checks run for SET_C too. Expected with a renderer: `OASIS POOL VISUAL captures=48 checks=528 failures=0` on Forward+ and on Compatibility (the 48 captures include 9 keyboard and 6 pad `cards-c` scenes). It prints `OASIS POOL VISUAL captures=N checks=N failures=M`.

`cure_resonance_visual.gd` captures, over real paused arenas with fixed seeds: the normal and rescue Cure ampoules, a Resonance Gland and the four shard tiers side by side (`lineup.png`), a Cure's expiry blink in its drawn and hidden phase (`blink_on.png`, `blink_off.png`; the pixel shadow stays), a gland in its own expiry window (`gland_blink.png`), active Resonance with the tinted player and a 6.5 m shard ring flying in (`resonance.png`) and the HUD line in English, German and Polish (`hud_en.png`, `hud_de.png`, `hud_pl.png`). Headless it runs its checks without captures. It prints `CURE RESONANCE VISUAL captures=N checks=N failures=M`.

`mutation_shards_visual.gd` captures the Mutation Shards over real arenas (fixed seeds, paused tree, fixed steps): the four value tiers beside a Cure pickup (`tiers.png`), twelve neighbouring kills merged into one 60 XP mass (`merged.png`), a proximity pickup in flight (`attract.png`), the surface before travel (`surface.png`), the Cistern after travel drawing only its own shard (`cistern.png`) and the secured Timed finale sweep in flight (`finale.png`). Headless it runs its checks without captures. It prints `MUTATION SHARDS VISUAL captures=N checks=N failures=M`.

`hud_layout_visual.gd` captures the HUD notification layout over a real, paused Timed Survival arena (the 4.5 m obelisk circle itself is rendered by `obelisk_zone_visual.gd`): the obelisk toast beside the Desert Reaper's panel, the finale toast with the SECURED panel (keyboard and PlayStation glyphs), and a stress stack (boss bar, relocation banner, ring banner, multiline chest toast and an achievement notice) in English, German and Polish at 1280x720, 1920x1080 and 640x480. It prints `HUD LAYOUT VISUAL captures=N`.

`combat_identity_visual.gd` captures the Carrion Vulture (airborne, warning lane and circle, dive, strike, grounded recovery), the Burrowing Scorpion (surface, tunnel trace and marker, warning, emerge, windup, strike, recovery), the Forgotten Shelter in the world, and both identity cards in English, German, Polish and the pseudo locale at 1280x720 and 640x480. It prints `COMBAT IDENTITY VISUAL captures=N`.

The audio suite `audio/audio_recipes.gd` also renders every `vulture_*`, `scorpion_*` and `shelter_*` recipe.

`progression_visual.gd` captures the Progress screen (achievements and content, earned, in-progress, default-access and locked states) in English, German, Polish and the pseudo locale at 1280x720 and 640x480, a locked test-only character card, Progress nested over a paused run, and the achievement notice over a result screen. It prints `PROGRESSION VISUAL captures=N`. Its Achievements captures show each row's linked art (earned or unearned image).

`achievement_icon_slots_visual.gd` renders the real Progress screen with a TEST catalog (the shipped definitions duplicated, so shared resources are untouched, plus a long earned and a long locked entry) and a seeded profile (earned and unearned rows) in four art states, `real` (the shipped reviewed pairs: achieved art on earned rows, unachieved art on locked rows), `empty`, `mixed` (every other entry) and `populated` (square, 3:1, 1:3, 8x8, 256x256 and 50x30 in-memory one-icon checker textures; the copies' pairs removed), in English, German, Polish and the pseudo locale at 640x480 (1280x960 logical), 1280x720 and 1920x1080: `<state>-top-<locale>-<W>x<H>.png` (48) plus `mixed-long-<locale>-<W>x<H>.png` scrolled to the long locked entry (12), 60 captures in `tests/output/achievement_icon_slots/`. Every capture checks the actual rectangles (panel inside the logical visible rect, list clear of Back and the prompt footer, square 64 px frame left of one shared text anchor, every wrapped line visible inside its column, the texture of the row's state or none, keep-aspect fit; pair rows: exact art, never dimmed or tinted). With a rendering device it also samples the capture: an empty frame's centre is the frame fill, a one-icon textured centre is not, a pair's pixels match the texture's own texels (undimmed), the letterbox of a non-square texture is the frame fill (no stretching) and the 8x8 texture's texel boundary is crisp (nearest filtering). Headless it runs the same rectangle checks with `captures=0`. Each capture prints `CAPTURE <name> rows=N textured=N empty=N earned=N unearned=N pairs=N`; the summary is `ACHIEVEMENT ICON SLOTS VISUAL captures=60 checks=N failures=0 sections=6/6` (minimums: setup 4, real 300, empty 300, mixed 500, populated 300, teardown 6).

Add `--rendering-method gl_compatibility` to check the Compatibility renderer as well as the default Forward+ (D3D12) path.

## Text catalog guard

`validation/text_catalog.gd` is the permanent regression guard for the neutral-key catalogs (`localization/en.po`, `de.po`, `pl.po`) and for literal English in player-visible UI. It reads the PO files with its own strict parser and never enumerates keys through `Translation.get_message_list()`, which also lists `LocText`'s in-memory legacy English aliases. Its oracles come from the parsed files or fixed test inputs; it holds no translation table.

- **`catalog`:** PO syntax and headers; every msgid is a neutral dotted key, never its English text; `input.*` keys use exactly `msgctxt "input"` and `debug.*` keys no context; the same keys and contexts in all three catalogs; no empty message; the same named placeholders and the same printf tokens in the same order (`%s`, `%d`, `%.2f`, `%%`), with no stray `%`; every printf template formats in every locale; no translation is a raw key; minimum coverage (1904 keys, 73 with a context, and per-area floors such as 276 `debug.*` and 62 `input.*`); Debug Arena terms (modes, worlds, Necropolis sites, "No Ultimate") use the main-catalog wording in every language; every language registry name is a key.
- **`controls`:** positive and negative controls for the PO reader, the catalog comparison, the prose detector and the script and resource scanners.
- **`resolve`:** `LocText.source()` and `LocText.is_key()` for every key; English text is never a key.
- **`scan`:** every `.gd` under `res://scripts` (Debug Arena included): literals passed to `LocText` / `tr()`, Debug Arena text and reply helpers, UI properties and item calls (`text`, `tooltip_text`, `add_item`, `set_tab_title`, ...) and dictionary text fields must be real keys (with their context) or contain no English prose; `input.*` and `debug.*` literals must exist; documentation examples of translation calls in comments must name real keys. Every `.tscn` / `.tres` under `res://scenes` and `res://data`: shown text fields (`text`, `tooltip_text`, `display_name`, `description`, `card_title`, `style_text`, `flavor`, ...) hold keys, and no other string property holds English prose. Logs, technical ids, StringName/NodePath literals, node names, symbols and diagnostics are not judged.
- **`live`:** for English, then German, then Polish after a live `GameLocale` switch: every native key of the registered catalog and `LocText.translate()` equal the PO text; named placeholders, the decimal comma and grouping; input prompt names (`Space`, `Escape`, a numbered pad button, unbound); character, weapon, Ultimate, achievement and starting-world texts; Debug Arena labels and `%`-formatted validation, boss, site, Ultimate-charge, spawn-rate and dynamically named cure texts; the real title screen and Options menu as shown on screen (catalog text for every key, no raw key, no unresolved placeholder, no English source text on a German or Polish screen, re-rendered prompt verbs). On-screen detector controls run in German.
- **`isolation`:** the `GameInput`, `GameLocale`, `GameAudio` and `GameProgress` leases are held for the whole run, the language choice and applied locale are restored, no preference save happens and the real input, locale and audio settings files are unchanged (SHA-256). The suite writes no file.

Limits: the prose detector treats a capitalised word or two words as English. It does not catch a single lower-case word, text concatenated after the first literal or assembled over several lines, or English that is also a valid translation (for example `Options`, the PlayStation button name). The Debug Arena scene itself is not opened: its texts are checked through `DebugFixtureOptions` and the script scan. When a language is added, add it to `LOCALES` and to the number-format oracle in the suite.

## Isolation rules

- **Real preferences are never written.** Suites that open menus or change settings take the `GameInput`, `GameLocale` and `GameAudio` leases, which block writes to `user://input_settings.cfg`, `locale_settings.cfg` and `audio_settings.cfg`.
- **The real progress profile is never touched.** Every suite that creates a gameplay scene (title, character select, arena, player, debug fixture) calls `root.get_node("GameProgress").begin_debug_lease()` **before** the first scene and `end_debug_lease()` at the end. The lease swaps in a temporary in-memory profile (or a test store/catalog/provider passed in its options) and restores the previous state untouched, so no fake progress remains in the autoload. Notices stay off unless a lease passes `{"notifications": true}`. The progression suites also compare the existence and modification time of `user://profiles/local/profile.json` before and after.
- **Temporary settings files** used to test migration and parsing are explicit fixtures under `res://tests/output/`. The suite deletes them before it exits.
- **Seeds are fixed** wherever a suite compares offers, drops or arrivals, so those results are reproducible.
- **Fakes stay here.** Fake providers and probe encounters live only in `tests/fixtures/`.
- **Autoloads are looked up at runtime.** `SceneTree --script` entry points are parsed before autoload names exist, so suites fetch autoloads from `/root/<Name>` at runtime instead of naming them as globals.

## Strict-warning procedure

`setup_strict.gd` rewrites `project.godot`, so run it **only on a disposable copy**:

```
<godot_console.exe> --headless --path <copy> --script res://tests/tools/setup_strict.gd
<godot_console.exe> --headless --path <copy> --editor --import --quit
<godot_console.exe> --headless --path <copy> --script res://tests/tools/scan_scripts.gd
```

The scan must report `failed=0`. Then run the headless suites against the same copy.

## Status

Record native results for each reviewed change. Physical controllers are not covered by any suite: input is simulated. The platform seam and Steam progress suites use an offline provider, test doubles and a scripted fake GodotSteam backend; they do not verify a real Steam client, partner-site schema or Cloud sync.

## Cistern presentation regression

`tests/regression/cistern_presentation.gd` checks surface-only tracks and memory caches, preserved placement across real area travel, live world-space interaction glyphs (PlayStation, Xbox, keyboard), locale refresh, boss blocking and water transparency ordering. It takes all four persistence leases. Run headless for assertions, or with a rendering device and `-- --out=<folder>` for cache-glyph and Gunslinger-in-water screenshots.

Expected summary: `CISTERN PRESENTATION checks=N failures=0`.

## Cistern authoring

`tests/regression/cistern_authoring.gd` (headless, real physics, real arena travel; all four persistence leases) covers the stored, editor-authored Sunken Cistern (`scenes/areas/cistern_area.tscn`, contract in [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md#editable-sunken-cistern)). Every expected number is written out in the suite, independently of the scene.

| Section | Minimum | What it proves |
|---|---|---|
| `stored` | 52 | the PackedScene's SceneState holds `Lighting`, `Art`, `Physics`, `Markers`, 15 prefab instances (7 columns, 3 stumps, 4 walls, the stairs) and the external floor material; an instance BEFORE `_ready` already holds the whole room; `_ready` adds, renames or moves nothing and keeps the authored floor material |
| `texture` | 12 | `stone_floor.png` uses a small opaque palette at 160 x 160 (40 texels/m), no mipmaps, not VRAM-compressed; floor material UV (24, 18, 1), nearest, roughness 0.9 |
| `fidelity` | 120 | floor collider 104 x 0.4 x 80 at y -0.2, walls 2 m thick and 4 m tall with inner faces +-48 / +-36, exactly five bodies on layer 1, visible wall heights 4 / 0.6 / 2.4, the column loop (x +-40, 12 m, every third a stump), water, stairs, lamps, lights, environment, markers |
| `binding` | 20 | bound once, before tree entry, to world (0, 0, -2400); faces, markers and floor in world space; a second bind never moves it; a moved definition moves the room; no definition keeps the preview |
| `refusal` | 26 | wider / shorter bounds, moved portal or arrival, unbounded, missing fixed portal or arrival, missing / moved / rotated / too low walls, raised floor, collision inside Art, a second floor, an Area3D, a wall off layer 1 and a missing marker are refused with a reason; cosmetic edits are accepted; the AreaController returns null and counts a layout refusal |
| `warnings` | 24 | `@tool`, no autoload names in the editor-side scripts, no file writes or code-built nodes; configuration warnings for physical edits only (with the coupled-change text), cosmetic hints, the root hint, a missing reference definition; the editor poll changes nothing; the running preview stays at the origin |
| `instances` | 16 | one per-instance material copy per authored material, never shared between instances or with the `.tres`; alpha = 0.5 + 0.08 sin(1.7 t), energy = 1.6 + 0.5 sin(2.3 t); an artist-tuned material and amplitudes are kept |
| `pause` | 6 | the clock, water alpha and rift energy freeze with the tree and resume |
| `physics` | 21 | real rays land on the one floor at y 0 and stop at each inner wall face; collision ends at 4 m; columns, stumps, stairs, lamps and water never collide; one floor body under the centre; a CharacterBody3D stops at the wall and stands on the floor |
| `artist` | 24 | a tinted floor material (same texture and UV), a prefab swap and a custom model column survive pack / save / reload and the real controller + bind + `_ready`; physics unchanged; the fixture file is deleted |
| `travel` | 22 | real travel down: the stored scene bound once, one floor and four walls, the player on the arrival marker, the ONE controller portal on the portal marker, markers hidden; return travel frees it |
| `rollback` | 17 | a mismatched definition is refused BEFORE the surface is touched: same visual instance (not queued for deletion), player position, music cue, live enemy, travel model and bounds; one failed travel, no Cistern node added |
| `freeze` | 14 | `cistern.tres` values, Scarab 7.2 m/s flank speed (6.5 m/s base), trial pressure cap 240 and tiers, trial reward 100 Coins + 2 Skill Points, arrival margin and height, portal radius, Cistern music cue |
| `teardown` | 6 | sandbox freed, fixture deleted, leases released, shared materials untouched, user files byte-identical |

A section below its minimum fails as `FAIL: SECTION INCOMPLETE`. The refusal, rollback and double-bind cases print the expected `AreaController: scene ... refused` and `bind_area() called again` warnings. Expected summary: `CISTERN AUTHORING checks=N failures=0 sections=14/14`.

`tests/visual/cistern_authoring_visual.gd` renders the bound room through the real arena camera after a real travel: `arrival-1280x720`, `arrival-640x480`, `stairs-1280x720`, `stairs-640x480`, `guides-hidden-1280x720` and `guides-1280x720` (Markers made visible for that capture only). With a renderer it samples the stone floor (teal, not the background), the water channel (differs from the stone) and the arrival guide (visible only in the guide capture). Headless it runs only its projection checks. It prints `CISTERN AUTHORING VISUAL captures=N checks=N failures=M sections=5/5` (captures=6 with a rendering device).

The actual Godot editor open / edit / save / reopen round trip of the scene is a separate manual or plugin-driven check on a disposable copy of the project; these suites prove the stored data, the runtime binding and the pack / save / reload path.

## Pixel shadow policy

`tests/visual/pixel_shadows.gd` is a headless-compatible regression and optional screenshot fixture. It checks all three player characters, the nine enemy/boss definitions, discrete opacity bands, nearest filtering, shared textures, depth policy, surface light shadow policy, buried visibility and the vulture height cue. It acquires settings/progress leases before real scenes. With a rendering device it captures three character/enemy/cactus comparisons; `-- --out=<folder>` overrides the output location.

Expected summary: `PIXEL SHADOWS checks=N failures=0`.

## Gunslinger balance regression

`tests/regression/gunslinger_balance.gd` checks base cadence/range, Split Shot budget conservation at all ranks with Heavy Rounds, critical and chain damage, Mastery, final projectile caps, meaningful Quickdraw and Hot Barrel (stable id `long_barrel`) ranks with the bounded 64 m/s hot speed over the unchanged 18 m range, accurate upgrade previews, unchanged Shotgun/Scythe tuning, and real emitted bullets dealing fractional damage through Enemy.take_hit. It also checks in-flight snapshots and Execution. All real scenes use settings/progress leases.

Expected summary: `GUNSLINGER BALANCE checks=N failures=0`.

## Character balance regression

`tests/regression/character_balance.gd` covers the character balance pass with real arenas and real physics frames: Hot Barrel 12/10/8 valid-trigger periodicity (disabled and paused attempts never count, no catch-up after a rank change), doubled split budget conservation, 64 m/s / 18 m real flight, in-flight snapshots and shared immutable trail/crit resources; Pierce-before-Ricochet with gold redirect visuals layered over hot and crit; Heavy Impact reference damage (1.0 / 1.6 with Extra Pellets), 3 impacts per trigger shared with Double Blast, once per source/target, walls, airborne Vultures, a Tank without a shove train, no recursion and single rewards; Soul Harvest 8/6/4 attribution (melee and primary bleed only, duplicate callbacks ignored), refresh, 1.5 s active duration frozen by pause/modal, the 1.5 walk cap and an unaffected dash; the Reaper's free base Sand Step and its 3 slot-taking ranks; conserved Bleeding Edge spread to the 1/2/3 nearest, tick timing, phased/full recipients, inherited/impact kills never spreading, queue bounds, active-time aging and travel cancellation; travel/Restart lifecycle; and 240-actor bleed-wave and impact-salvo stress (headless functional coverage, not rendered FPS). The SpawnDirector and enemy scenes are only reached at runtime through the arena.

Expected summary: `CHARACTER BALANCE checks=N failures=0`.

`regression/scarab_challenge.gd`: exclusive wave authoring, real weapons/contact/XP, full three-wave completion, missing-actor replacement, modal freeze and once-only reward (the clear reserves one reward chest; the second slot, bonus level and Cure are asserted after opening it); shotgun volley and Double Blast rumble gating.

`regression/scarab_speed_crawl.gd` (headless, real arenas, the Cistern trial's own binding hook; runtime loads only):

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/scarab_speed_crawl.gd
```

| Section | Minimum | What it proves |
|---|---|---|
| `data` | 11 | 6.5 m/s base, 7.2 m/s Cistern role, bursts x1.15 / 0.32 s / 2.2 s recovery and their sanitized bounds (<= x1.2, <= 0.5 s, recovery >= 2.1 s); the 15 HP bite, timing, lunge, tracking and spawn data unchanged; the deterministic per-actor first-burst stagger; rest and mirrored tripod crawl layouts |
| `cap` | 6 | only the Scarab exceeds 6 m/s (bare 6.5, role 7.2, a 20 m/s copy capped at 7.2); a 9 m/s Walker copy still runs at 6; the Runner unchanged |
| `weave` | 6 | the skitter weave through the real hook: exact pursuit length, <= 11.5 deg per 60 Hz step, more direction changes than the former weave, irregular half swings, deterministic for pinned clocks |
| `crawl` | 14 | a real running Scarab flips ONE MeshInstance3D between three shared meshes (~14 flips/s at 6.5 m/s, faster at burst speed, <= 20/s), no node or cache growth; clean reset when standing still, frozen while paused, rest frame on death, later spawns share the meshes |
| `bursts` | 16 | first burst at the stagger, exactly 20 boosted steps at 7.2 x 1.15, 2.2 s recovery, slows multiply the burst, the rear close cuts it and never bursts, bare Scarabs never burst |
| `crowd` | 12 | 240 real role-bound Scarabs for 4 s: bursts only in the flank modes and never while committed, <= 20 steps, recovery >= 2.1 s, staggered starts, no teleport step (native recovery bounded by the Scarab MOTION GUARD), no split move at 60 Hz (one motion query per resolved step), three shared meshes, no geometry growth, <= 20 flips/s |
| `bite` | 6 | a real bite after a burst: the windup keeps 20..23 steps, no burst or boost while committed, the 15 HP bite and the frozen route |
| `tunnel` | 6 | a bursting role Scarab and a bare Scarab never pass a real wall at 60 and 30 Hz; the first open-floor steps keep 6.5 m/s per tick with no split or trim; pressing the wall splits moves only at 30 Hz, never at 60 Hz |

It prints an informational crowd wall time (no FPS claim) and the crowd's largest step and MOTION GUARD trims. Expected summary: `SCARAB SPEED CRAWL checks=N failures=0 sections=8/8`.

The Scarab fixture also runs the current 83-actor Cistern trial, shared Shotgun
volley damage and the post-clear pressure: no tick, queue or spawn before the
verified clear; exactly four refill tiers (30, 60, 120, 240, then 240 every
7 active seconds) that queue only the gap to the tier; a full room queues
nothing (no additive bank); removed actors are refilled by exactly the gap;
live + pending never exceed the reached tier, even when other arrivals take
slots; at most eight spawns per frame; Runner rescue at the 240 tier; a paused
clock; the technical 500 guard only as an explicit research clamp that the
next pressure frame replaces with the tier; surface restoration of the shipped
240 cap (the same cap in both areas); seeded discovery odds and once-only
portal retirement. Physics load is
a smoke check, not a frame-rate benchmark.

`regression/runtime_achievements.gd`: live threshold crossings, cumulative-delta deduplication, real enemy callbacks, non-completion on abandonment, taint/stale exclusion, batched saves, save failure/retry and persisted reload. Its world-cap fixture instantiates the shipped Overworld cap of 240 real actors and rejects the 241st.

## Body collisions regression

`tests/regression/body_collisions.gd` drives real physics frames (never
`_physics_process` or `move_and_slide` directly) in an isolated sandbox scene
(floor, wall boxes, the real `player.tscn` and enemy scenes) and in the real
arena. It checks: Tank, Bloated and both bosses block the walking player and
are never moved; Walker, Runner and Scarab yield with real resistance bounded
by their data; Jackal and a surfaced Scorpion yield only slightly, a grounded
Vulture lightly, and a telegraphing Jackal not at all; a crowded line stops the
player (no train), walls and a 2.2 m corridor stop a pushed body; overlapping
spawns separate; a weapon-knocked enemy nudges a light neighbour a bounded
little without knockback, damage, bleed or recursion, and never moves a Tank;
airborne Vultures, buried Scorpions and emerging/burrowed bosses never block
anyone while their damage phases stay intact, and landing/surfacing on the
player never pops it; Sand Step phases through bodies but never walls and
restores blocking (ending inside a body is excepted until separated while the
ContactArea still sees it); a dead enemy stops blocking in the same step;
surrounding crowds never move the player, pushing out is slowed and Sand Step
escapes; a Jackal charge follows its lane through a crowd; a charging Jackal
or boss keeps the player-facing presence bit 16 (a MOVING player never walks
through it, it stops the charge) while dropping crowd bit 8 (it phases through
a Walker in its lane), bullets still use bit 4, and the Sand Step restore query
finds a bit-16-only body; a blocked distant pursuer rests its motion queries
(really fewer native queries, bleed and AI clocks still tick, no rest longer
than 100 ms, a removed blocker or wall opens the path within 100 ms, a shove
or knockback wakes it for the next step, no banked motion), while chasers near
the player and specialists never rest; a blocked zombie still infects through
the real contact poll and a real bullet kill rewards once; and 240 real actors
(the shipped cap, never the 300 research candidate or the technical 500
guard) run through real
physics frames with the rest engaging (wall-clock time per frame is printed for
information only). Movement uses
`Input.action_press/release` on the real move actions. It takes all four
persistence leases and compares the real profile stamp before and after.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/body_collisions.gd
```

Expected summary: `BODY COLLISIONS checks=N failures=0`.

## Timed Survival regression

`tests/regression/timed_survival.gd` (headless, real arenas, all four
persistence leases, real profile stamp compared) checks the RunModePolicy:
Timed Survival binds no encounter, never discovers a portal, places no oasis,
builds no Insight site and refuses travel, Insight interaction and the optional
summon (including the debug entry points) after long active-time advancement;
its only scheduled boss is the 5:00 finale (no boss event before it) and 5:00
alone does not win; Insight cards
are absent for every character across seeded offers, queued level-ups and a
restart, while Endless still offers them and keeps its portal, oasis, encounters
and boss schedule; the director pacing clock runs at 2x (stage, income and mixture
at 60 s equal Endless at 120 s, the initial income is unchanged) while health,
elite chance, XP and the HUD difficulty keep real time; pause freezes the
pacing clock; live and per-tick arrivals stay within the shipped cap.

Intentionally changed expectations (Timed Survival events and finale, commented
in the suite): the policy holds one scheduled finale slot, the HUD objective is
"SURVIVE 5 MIN + SLAY THE BOSS", the former "a forced scheduled boss is
refused" check is replaced by "no boss event before the 5:00 finale", and
5:00 starts the finale instead of winning. `progression_wiring.gd`'s Survival
test now kills the real finale boss (win recorded once, Abomination Slayer
earned) instead of winning by time.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/timed_survival.gd
```

Expected summary: `TIMED SURVIVAL checks=N failures=0`.

## Timed Survival events regression

`tests/regression/timed_survival_events.gd` (headless, real arenas, all four
persistence leases; the real input, locale, audio and progress files are
compared by SHA-256 before and after) covers the authored Timed timeline and
the finale: RunFlow SECURED (appended state 10, PLAYING refused once secured,
pause/choices resume in SECURED, the finale frame's own genuine deaths still
count, later ones never); the policy flags; the BossSchedule finale lead (5:00
exactly, time alone never meets the requirement, a lost finale retries); the
TimedEventModel (one start per frame, late events MISSED, events at or after
the finale never start, the continuous hold with reset, a 0.25 s per-frame
credit cap and once-only completion, the guardian ledger with genuine kills,
bounded refills, abandonment and a once-only reward); composition (Timed
composes TimedEvents before the chests, Endless composes nothing new); the
Runner ring (warning, held arrivals, three batches of at most six, 18 weak
Runners on the 11 m ring, nothing on/near the player or overlapping, no burst
after the hold, at most the free slots at 240 live, and a real escape for all
three characters: one base-weapon hit per Runner, then walking out without a
dash or a hit); the Cursed Obelisk (placement, HUD and locator, 11.9 s is not
enough, leaving resets, pause and an upgrade choice freeze, one long frame
adds at most 0.25 s, one protected elite guardian per frame, exemptions from
distance cleanup and thinning, ordinary kills/deletions/replays never count,
bounded refills, abandonment, spawn give-up, reserved slots at 240 live, ONE
chest of exactly 1 level + 1 Cure opened explicitly, Dune Mastery for a MAX
build); the Vulture wave (warning, at most one bird per frame and six alive
including ordinary ones, income x0.5, unchanged telegraphs and attack budget,
live physics with at most one committed dive); large deltas; the finale (no
win at 5:00 or 100 s later, overtime HUD, a deleted boss is no victory and
retries, the genuine kill secures and commits once); the SECURED phase
(contact, poll, hazard, projectile, melee, forced late death, infection clock,
spawns and rescue all closed; enemies frozen then retired without credit;
pause; walking without dash/attack; queued choices first; same-frame modal
kill; chest Cure stored / pouch full / heal + identity choice; one result;
keyboard Space, PlayStation L2 and remapped finish holds; interact never
finishes; an unplaceable chest; Restart keeps the single committed win;
EN/DE/PL panel text with live glyphs and no bracketed button text); the
outcome boundary after the victory (stale accepted-hit callbacks and direct
or deferred defeat requests are refused in SECURED, behind a finale-frame
upgrade choice and behind the pause menu, while the finish hold, the chest
flow and `finish_run(true)` still end in one victory, and a defeat before the
finale kill or in Endless still defeats); and an ignored obelisk still
winning with every character. The ring escape walks for a fixed number of
physics steps (2.4 s of simulated time), not a wall-clock window; the wall
clock only bounds a hung engine.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/timed_survival_events.gd
```

Expected summary: `TIMED SURVIVAL EVENTS checks=N failures=0`.

## Obelisk zone regression

`tests/regression/obelisk_zone.gd` (headless, all four persistence leases,
SHA-256 comparison of the real input/locale/audio/progress files) covers the
4.5 m Cursed Obelisk circle and its pursuit slow (`ObeliskZoneField`,
`scripts/timed/obelisk_zone_field.gd`): the authoritative radius (shipped
data, script default, non-finite fallback, unchanged 6 m bound) with the hold,
guardians, refills, distance and start unchanged; the exact 0.7 factor;
horizontal, boundary-inclusive inclusion (diagonal, height ignored); the field
model (player and enemy just inside / on the boundary / just outside, 1000
repeated queries never compound, five enemies independently, every
non-PLAYING flow state, SECURED and RESULT, deactivate/reactivate, dispose, a
freed player); a source scan (the field owns no node, timer, Area3D, scan or
RNG; `movement_speed` is written in one place; bosses never read the slowed
speed); REAL enemies in a sandbox (real floor, player and physics): exact
boundaries, several walkers over many steps, an enemy crossing into the
circle, the player leaving and re-entering, pause freezing bodies with the
first resumed step reading the current state, elite/data-cap/Runner/Tank/
Bloated composition, the Scarab weave shape, Jackal APPROACH slowed while its
orbit, telegraph clock and charge match a field-less twin, Vulture APPROACH
slowed while orbit, warning and committed dive match a twin, Scorpion SURFACE,
knockback and body shoves added unchanged, a real cactus detour at the slowed
speed (never faster), Dune Abomination and Thirsting Saint exempt; and real
Timed arenas: one field bound to every spawn (none in Endless, cap 240), the
field active exactly while the marker shows, 4.5 m ring/disc/cylinder
clearance probe, the marker on the ground, a real cactus 0.1 m inside the
circle blocks placement and 0.2 m outside does not, real walkers inside (2.0)
and outside (1.4), pause menu and upgrade choice grant nothing and resume
correctly, no RNG draw and no new node, area context change and far
teleport, hold at 4.4 m charges and 4.6 m resets, hold/zone boundary
agreement, 11.9 s is not enough, the zone closes in the completion frame (no
invisible protection), unslowed guardians and exactly ONE chest, and a
defeat, the finale (boss exempt even under an active field) and Restart
(old field disposed) leave nothing behind.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/obelisk_zone.gd
```

Expected summary: `OBELISK ZONE checks=N failures=0`.

## Character Skill Expansion

`tests/regression/character_skill_expansion.gd` (headless, real arenas and real
physics frames, all four persistence leases, the real input/locale/audio/
progress files compared by SHA-256 and the shared upgrade/weapon resources
compared by value) covers the six new skills in ten sections: `data` (ten own
skills per character, ranks and values of the approved rank document, empty
artwork, translations, 40 random builds per character proving no hidden
change to the earlier cards), `pool` (Blood Path never offered or rerolled
before Bleeding Edge 1 in 300 seeded offers and rerolls and in the real
level-up modal with its real reroll, a crafted card refused, offers keep
min(3, candidates) cards, five slots with new skills, ranks after the limit,
the earlier endless fallback), `steady`, `powder`, `backpedal`, `shrapnel`,
`blood_path`, `harvest` (real triggers, swings, dashes and bullets; budgets,
counting, bounds, no recursion, kills/XP/drops once, pause, choice, travel),
`previews` (every rank, the approved preview lines, German/Polish decimal
comma, pseudo locale) and `lifecycle` (secured-finale cancellation, result,
Restart). The powder section prints `info: powder <stage>` diagnostics
(target, live bullets, mark, flow) around the real killing shot; Blood Path
also covers inherited bleed from a real spread, a real wall-slide dash (the
enemy beside the slide leg is spawned after the dash beside the recorded leg,
with its free space, footprint distance and world line asserted and printed
as `info: curve ...`) and the per-segment broadphase / rolling cap at model
level. Effect visuals are
checked through the models' owned nodes and ownership metadata, never node
names. Section minimums: data 90, pool 45, steady 22, powder 38,
backpedal 18, shrapnel 21, blood_path 52, harvest 15, previews 80,
lifecycle 11.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/character_skill_expansion.gd
```

Expected summary: `CHARACTER SKILL EXPANSION checks=N failures=0 sections=10/10`.

`tests/regression/character_skill_expansion_load.gd` keeps a CONSTANT living
crowd (refilled every step) of 300 enemies on the Overworld (an explicit
research clamp; the shipped cap stays 240) and 240 in the Cistern (reached by
real travel) while each character fires, swings and dashes with both new
skills at rank 3. The director gets 64 extra slots only for bodies still in
their death squash; the living count after every refill must equal the
target. It asserts a composed arena, all measured steps in PLAYING, the
constant living crowd, every effect bound per step (marks, queued blasts,
blasts and blast queries per step, shards, shard queries per step, trail
segments and trail queries per step, the live-bullet bound read from the
composed CombatController at runtime), that every new effect really ran and
that every kill reached the death-proc hook once. The fixture is the SOLE
crowd owner: ordinary scheduling is disabled before and again after travel and
must stay off every step; before travel the Cistern trial is isolated through
its per-run recipe copy (`wave_plan` emptied, so its own arrival validation
takes the ABORTED exit: no waves, pressure, seal or reward) and must stay
quiet; every enemy entering the enemy root must come from the refill
(`info: owner ... foreign=0`). Minimum checks per scenario: 19 (Overworld),
23 (Cistern). An aborted or incomplete
scenario is a hard failure and the run exits non-zero unless
`scenarios=6/6`. Frame and step times are printed as `info:` lines only for a
valid measurement (machine dependent, never asserted).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/character_skill_expansion_load.gd
```

Expected summary: `CHARACTER SKILL EXPANSION LOAD checks=N failures=0 scenarios=6/6`.

`tests/visual/character_skill_expansion_visual.gd` (rendering device for PNGs;
headless runs the same checks with `captures=0`) renders the real level-up
modal with the new cards per character at a low and a high rank in English,
German, Polish and the pseudo locale at 640x480 and 1280x720 with keyboard and
PlayStation prompts (plus Xbox at 1280x720), the HUD ability lines, and the
placeholder combat effects (`effects-marks`, `effects-blast`, `effects-shards`,
`effects-trail`).

```
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/character_skill_expansion_visual.gd [-- --out=<folder>]
```

Expected summary: `CHARACTER SKILL EXPANSION VISUAL captures=130 checks=N failures=0`.

Intentionally changed expectation (Character Skill Expansion, commented in the
suite): `upgrade_readability.gd` walks ten own combat cards per character (30
in total, formerly eight / 24) and meets prerequisites recursively (Blood Path
needs Bleeding Edge, which needs Sharpened Edge).

## Five-skill build regression

`tests/regression/five_skill_builds.gd` (headless, all four persistence leases)
checks the five-skill limit for every character in both modes with
deterministic seeded offers and exact upgrade IDs: rank-ups of a selected skill
take no slot; a sixth skill is refused at the apply() boundary and by the real
level-up controller (stale cards included); prerequisites and no-effect ranks
never leave an empty modal; "MAX LEVEL" appears in the HUD and the level-up card
once the build is exhausted; Dune Mastery is offered from the next level-up
while other catalog cards stay unowned, remains uncapped and keeps its exact
damage curve; queued level-ups, restart reset and area-travel retention.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/five_skill_builds.gd
```

Expected summary: `FIVE SKILL BUILDS checks=N failures=0`.

## Reward chests regression

`tests/regression/reward_chests.gd` (headless, real arenas, all four
persistence leases, real profile stamp compared) checks the collectible reward
chests (`scripts/rewards/`): the run-owned ledger (unique keys, per-chest
snapshots, once-only payouts, pruning, bounded key history, invalid requests
refused rather than clamped); OVERFLOW conservation: 24 one-Cure boss
completions in one area keep all 24 Cures in 12 chests, 20 merged levels are
all kept, source tags survive merges, the drain pays at most one level and one
Cure per opening and every accepted unit exactly once; in a real arena the
merged chest is drained by separate interactions while an upgrade choice,
repeated/same-frame calls and the result neither pay nor drop the owed
remainder, and a partly paid chest keeps its remainder across Cistern travel;
PENDING -> READY -> OPENED with the HUD count and label; no
walking-over pickup; range, other-area hiding and the deterministic nearest /
lowest-id target; one real E press opens one chest and never also the
Forgotten Shelter card; E, pad A, the PlayStation Cross / Xbox A world glyph,
live locale and a remapped Interact key; LABEL LAYOUT: for a 2-line boss
chest and a 4-line Cistern chest in English, German and Polish with
keyboard, PlayStation and Xbox glyphs, the shaped label quads (from
`generate_triangle_mesh()`, not the orientation-padded AABB) lie entirely
above the prompt quad at the shared anchor, glyph and verb fit the prompt
viewport, and the whole label projects on screen; repeated keys, input spam, deferred
and post-result calls; a bonus level opening the deferred upgrade modal and
queued levels resolving into Dune Mastery at five MAX skills; stored, full
(explicit toast, one ground Cure) and infected (heal, mutation choice, then
the level) Cures; SAFE PLACEMENT: obstacle avoidance; the exhausted-search
reproducer (reserved points exhaust the preferred search and a solid box
stands on the former fallback spot) ends in a relaxed, grounded,
obstacle-free spot; a fully caged player keeps three rewards reserved with at
most 12 samples per frame, a wait between cycles and turns for every pending
chest, then all three are placed safely and apart once the cage is removed; a
player standing in the portal keeps the reward waiting until they move away;
no floor means no placement until the ground exists; one placement per frame;
pause/modal/result freeze of
placement, opening and animation; the unchanged Memory Cache (same geometry,
its own card and XP) and shared immutable chest resources; the scheduled boss
migration (kill XP dropped as the boss's Mutation Shard at the defeat,
counters and achievement at the defeat, the Cure only in the chest, replayed
callbacks and deletion reserve and drop nothing); the Cistern
clear (immediate facts, chest inside the room while the 30-tier pressure
runs, return caption and one approach hint, slot before Cure on a full pouch,
travel keeps/hides chests, leaving unopened pays nothing, Restart resets);
Timed Survival reserves no chest during its first 20 s (its finale and
obelisk chests are covered by `timed_survival_events.gd`).

Intentionally changed expectations in older suites (reward timing only):
`arena_composition.gd` includes the chest controller; `saint_independent.gd` and
`scarab_challenge.gd` assert the bonus level, Cure and second slot after
opening the reserved chest instead of at the defeat/clear. Within
`reward_chests.gd` oversized data is refused (not clamped), and the former immediate
fallback assertion by the safe-or-retry placement checks above.

`saint_independent.gd` fixture update (test-only, after the Insight Rework):
the Mirrored Oasis is offered only at Insight 3 AND after the Echo Shrine is
completed and the mirror placed, so `set_rank(3)` alone no longer receives
an offer. Its model sections now claim every prerequisite station through the
real `InsightDiscoveryModel` (only each frozen trail walk is skipped with
`InsightQuestState.debug_arrive`). They place the mirror and fill the ledger
to an exact number of free slots, because the five station claims use five
ledger slots. New negatives cover rank 3 with a fresh quest, with an open
shrine, and with an unplaced mirror. The suite now holds all four persistence
leases (taken before the first scene, released after the fixture has left the
tree). It compares the four user files by SHA-256 after a settle wait and
prints `SECTION <name> checks=N` lines with minimums. Expected: 74 section
checks + 4 SHA checks = `INDEPENDENT SAINT checks=78 failures=0` (formerly
57). The arena kill, travel and reward checks are unchanged.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/reward_chests.gd
```

Expected summary: `REWARD CHESTS checks=N failures=0`.

## Input prompts regression

`tests/regression/input_prompts.gd` (headless, real Controls menu and arenas,
all four persistence leases, the real input/locale/audio/profile files compared
byte-for-byte) covers three prompt defects:

- **Keyboard labels**: `KeyLabelResolver` policy with an INJECTED engine
  (`set_engine_override`, a fake German layout): a pending `^`/`Â´` dead key
  (composed "Ã‚"/"ÃŠ", bare "^" for D/Space/Escape, the reported Controls
  pattern), lower-case compositions, AZERTY, Cyrillic, Turkish dotless i,
  empty/unprintable answers, the per-layout trusted-label memory, and named
  keys never querying the engine. In the real Controls menu: defaults
  W/S/A/D/Space/E + Escape under the erroneous engine, repeated refresh/focus/
  reopen, device and family switches, EN/DE/PL, genuine `^`/`Â´`/Ã– rebinds, a
  real captured rebind, Reset to defaults, no spontaneous rebinding, and
  unchanged movement/dash/interact behaviour. The real Windows dead-key state
  is NOT reproduced here; the erroneous OS output is fed deterministically.
- **HUD Sand Step**: the dash line draws the live dash glyph (Space,
  PlayStation L2, Xbox LT, Nintendo ZL, remapped pad/key) between localized
  texts, with rendered geometry (no overlap, centred, inside the panel, above
  the other ability lines and the bar) in EN/DE/PL, at 640x480 and 1920x1080,
  cooldown text and bar without per-frame rebuilds, pause, result, Soul
  Harvest, and the Gunslinger without a dash.
- **Forgotten Shelter**: the actionable hint is a `WorldPrompt` (Cross symbol,
  Xbox A, the real key, remaps, locale), the label has no textual button and
  sits above the prompt, range/blocker visibility, no auto-open, one E opens a
  neighbouring chest only, the next opens the card once, Leave and a claim.

Intentionally changed expectations in older suites: `character_balance.gd`
reads the Sand Step line through `RunHUD.get_ability_text()`/`dash_line`
instead of `ability_label.text`, and `combat_identity_validation.gd` checks the
shelter's `WorldPrompt` instead of "Examine" inside the Label3D text.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/input_prompts.gd
```

Expected summary: `INPUT PROMPTS checks=N failures=0`.

## Enemy geometry regression (crowd optimization)

`tests/regression/enemy_geometry.gd` (headless) spawns two copies of all ten
enemy types through the real director and checks the shared immutable render
geometry (`scripts/presentation/shared_geometry.gd`): equal parts share one
cached mesh, different dimensions never do, resized telegraph lanes stay
private, the merged Scarab body equals its nine former BoxMesh parts, hit
flash / squash / phases / lanes / Vulture shadow fade stay per instance, no
shared mesh property changes, collision shapes stay private, and the bounded
cache falls back to private meshes when full. It takes all four persistence
leases.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/enemy_geometry.gd
```

Expected summary: `ENEMY GEOMETRY checks=N failures=0`.

## HUD notification layout regression

`tests/regression/hud_layout.gd` (headless, the real `run_hud.tscn` inside a
sized host Control, all four persistence leases, the real input, locale,
audio and progress files compared by SHA-256) checks the RunHUD
NOTIFICATION LAYOUT: the toast, the boss/event banners, the boss bar and the
SECURED panel never intersect the MEASURED side panel, the controls hint or
a shown achievement notice, for a minimal and a fully grown panel in
English, German, Polish and the pseudo locale at 1280x720, 1920x1080 and
1280x960 (the logical size of a 640x480 window); every wrapped line stays
visible; a short message stays centred and the long English obelisk toast
slides beside the panel on one line; all four top regions shown together
never overlap and keep their order, and realistic combinations end above the
screen centre; a host resize, a growing or shrinking panel, a language
switch while paused and a prompt-family switch re-flow the regions through
the HUD's own signals while the toast keeps its tween, stays frozen while
paused and hides on its own timer; the SECURED panel keeps its bottom edge,
its live interact/dash glyphs (keyboard, PlayStation, Xbox) fit inside it in
EN/DE/PL; the allocator keeps fixed-size panels at full width against
synthetic reserved rects (next free row below/above, gaps on all four
sides, split rows); the 560 px boss bar, the achievement notice and a grown
panel shown together (also the visual fixture's full stack and the SECURED
finale with the hint row) stay pairwise apart, on screen, gap-clear and
readable in EN/DE/PL at every size and through a resize round trip; a
result leaves no region.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/hud_layout.gd
```

Expected summary: `HUD LAYOUT checks=N failures=0`.

## Mutation Shards regression

`tests/regression/mutation_shards.gd` (headless, real arenas, all four
persistence leases, the real input/locale/audio/progress files compared by
SHA-256) covers collectible enemy-kill XP (`scripts/shards/`):

- **Model:** merge radius (nearest wins, areas never merge), zero/negative XP
  and non-finite points refused; value tiers and the procedural pixel art
  (larger silhouettes with more pixels per tier, crisp alpha, shared
  textures, not Cure green); the 1.75 m radius boundary; other-area frames
  never move or collect; bounded attraction, capped hitch steps, no double
  collection; a multi-level collection equals a reference `RunState`;
  250,000 XP paid as 16 + 9 chunks of `MAX_XP_PER_GRANT`, a 1e12 XP record
  draining in exact bounded steps, the documented `MAX_DROP_XP` input bound,
  an expired run that accepts nothing; 400 drops against the 160 record cap
  (exact aggregation, the far-drop fallback to the oldest shard, per-area
  caps); interrupted attraction on travel, carry + sweep bounded wherever the
  player stands, the destination's own shards untouched; the finale sweep of
  every area with a late drop; the closed ledger.
- **Real arena:** composition (after the cures, chests last, wired once, one
  MultiMesh per tier plus shadows, nearest/alpha-scissor/unshaded, no light,
  Area3D or body, nothing under `Pickups`); death position vs player
  position, director-scaled and elite XP, replayed/deferred callbacks,
  zero-XP kills, five same-frame kills, adjacent merges; distance cleanup,
  plain removal and travel clean-up drop nothing; pickup radius, bounded
  attraction, exact XP and one coalesced sound for a crowd; pause and upgrade
  freeze; a multi-level shard opening the real modal; locale, prompt family
  and window size switches; 250,000 XP chunked per frame with a reentrant
  `changed` listener; one outer frame with a listener re-entering
  `advance()` pays at most one 160,000 XP budget (total delta measured after
  the frame, 90,000 left owed, paid exactly once on the next frame); the
  chest's direct bonus level (no shard); no
  collection after a lost RESULT; Restart frees the old ledger and visuals.
- **Travel:** rejected travel behind a choice and a failed area load change
  nothing; a real Cistern trial cleared by genuine wave kills, then the
  one-way return: during the fade (AREA_TRAVEL) the Cistern's shards are
  carried and sweeping with nothing paid, then exactly their XP is paid on
  the surface while the surface shards stay where they fell.
- **Timed finale:** the genuine kill secures without XP; the boss's shard and
  a same-frame kill sweep; a later death and a replayed callback drop nothing;
  pause freezes the sweep; bounded SECURED frames pay everything and resolve
  every choice before any result; the chest still opens and the automatic
  finish follows once; the 1.5 s auto-finish starts only after the last
  in-flight shard was paid; the finish hold with shards in flight skips only
  the visual sweep (exact XP, one result, no chest payment, one recorded
  win); with queued choices the hold still resolves every choice first.

`tests/regression/mutation_shards_load.gd` is the deterministic bounded-load
diagnostic: 120,000 seeded model drops over 3,000 frames (cap, merges,
aggregation, bounded flights and grants, conservation, bounded final sweep and
drain) and the real Endless arena at the shipped 240 live enemies with 30
genuine kills per frame for 150 frames (live <= 240, records <= cap, no visual
node growth, conserved ledger). Its `info:` timing lines are informational
only (headless, no frame-rate promise).

Intentionally changed expectations in older suites (Mutation Shards,
commented in each suite): `arena_composition.gd` and
`timed_survival_events.gd` include the shard controller; kill-XP checks now
assert ONE shard holding the kill's exact XP at the kill and the XP on
collection (`body_collisions.gd`, `character_balance.gd`,
`specialist_enemies.gd`, `scarab_challenge.gd`, `runtime_achievements.gd`,
`reward_chests.gd` boss migration, `timed_survival_events.gd` ring Runner);
`timed_survival_events.gd`'s `secure_finale` helper and three finale tests
step the bounded SECURED shard sweep (`settle_secured`) where they formerly
relied on the boss XP queuing choices inside the kill; `scarab_challenge.gd`
sweeps the wave shards before opening the Cistern chest.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/mutation_shards.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/mutation_shards_load.gd
```

Expected summaries: `MUTATION SHARDS checks=N failures=0` and
`MUTATION SHARDS LOAD checks=N failures=0`.

## Cure & Resonance regression

`tests/regression/cure_resonance.gd` (headless, real arenas, all four
persistence leases, the real input/locale/audio/progress files compared by
SHA-256) covers the Cure ampoule art and the Resonance Gland
(`scripts/cures/cure_art.gd`, `scripts/resonance/`):

- **Shard radius (model):** the default keeps the 3x3 query and the 1.75 m
  boundary; 7 m reaches OUTER buckets on positive and negative cell
  coordinates (the exact reach edge, diagonals), never another area; NaN,
  infinite and non-positive radii fall back; huge ones are clamped; merge
  radius and cell size unchanged; a flight started at 7 m still finishes after
  the return to 1.75 m; exact XP.
- **Gland model:** salted seed derivation and repeatability; gate order with
  no random draw when suppressed (no chance, bad point, cooldown, cap of two
  across areas); the cooldown starting only at a real drop; 20 s ground
  lifetime (also off-area); 0.75 m reach; exact 30 s expiry; refresh without
  stacking; two glands at once; invalid deltas; the closed ledger.
- **Art:** the 12x16 ampoule (crisp, cached per variant, billboard, cross
  label, turquoise fluid, rescue 1.35x) and the 14x12 gland (crisp, wider
  than tall, luminous core, flat additive glow pool); neither uses the
  shards' violet; three distinct silhouettes.
- **Real arena:** composition (right after the shards, chests last, wired
  once, two pooled slots, no light/Area3D/body, nothing under `Pickups`, its
  own RNG stream); the real controller's `advance(NaN / +INF / -1)` next to
  an uncollected gland rejects the whole step (no pickup, buff, radius,
  cooldown or ground-age change, no sound/tint/`changed`, counted once each)
  and the next finite step collects it exactly once; cure ampoules (shared quads, pixel shadow, unchanged
  trigger, lifetimes, sources, the expiry blink, area presence, the real
  physics collection, a reward chest's full-pouch overflow as a boss-source
  ground ampoule); genuine kills (one gland opportunity each; the Cure RNG
  advances exactly once per Cure roll; one kill rolls both; a full pouch still
  allows a gland; the gland cap never suppresses a Cure; rescue carrier, boss,
  zero chance, replayed callbacks and removal paths drop no gland); the buff
  (pickup and the SAME frame's 7 m shard step, exact XP, one sound, the tint,
  EN/DE/PL HUD line without per-frame rewrites or brackets, refresh, a
  whole-step reentrant listener refused, expiry keeping a flight, the return
  to 1.75 m); a level-up queued by collected shards (one tick, then frozen
  behind the choice and the pause); the result (closed, hidden, no stale
  callbacks) and Restart; travel (the buff counts only PLAYING time, surface
  glands hidden and uncollectable underground while ageing, the cap across
  areas); the Timed finale (no gland from the boss or same-frame SECURED
  kills, the buff frozen through SECURED, exact sweep XP, retirement without
  a kill); every character in both modes.
- A gate check drives the controller under every non-PLAYING flow state
  (pause, upgrade, oasis, travel, mutation, discovery, encounter, SECURED,
  result, transition).

`tests/regression/cure_resonance_load.gd` is the bounded diagnostic of the
expanded radius: the 7 m bucket query at the 160-record cap matches a
brute-force distance test from 24 player positions (cell boundaries and
negative coordinates included), and the real Endless arena at the shipped 240
live enemies with 160 shard records and Resonance active runs 100 frames with
20 genuine kills each (live <= 240, records bounded, at most two glands, no
node growth, the 4-cell reach every frame, one gland opportunity per kill,
conserved ledger). Its `info:` timing lines are informational only.

Intentionally changed expectations in older suites (Cure & Resonance,
commented in each suite): `arena_composition.gd` checks the Resonance
controller right after the shards; `timed_survival_events.gd` includes it in
both modes.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/cure_resonance.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/cure_resonance_load.gd
```

Expected summaries: `CURE RESONANCE checks=N failures=0` and
`CURE RESONANCE LOAD checks=N failures=0`.

## Resonance item pickups regression

`tests/regression/resonance_item_pickups.gd` (headless, pure rules first,
then real arenas under all four persistence leases; the real
input/locale/audio/progress files are compared by SHA-256) covers the
Resonance pull of usable ground Cures and other ground glands: the shared
motion rule (no overshoot, own floor height, the `MutationShardModel.MAX_STEP`
cap) and the inclusive 7 m range; no pull without Resonance and the first
gland's unchanged 0.75 m acquisition; a bounded chain (a new buff pulls from
the next step); 6.99 m vs 7.01 m; a pulled Cure stored only by the physics
overlap after arrival, exactly once (pouch, statistics, `changed`, one
voice); full pouch, freed slot, infection heal vs store, rescue and reward
Cures; eligibility lost mid-flight, revalidation at arrival, no orbit and no
stuck Cure; gland refreshes once per arrival; invalid/zero steps and
whole-step reentrancy; the step cap, a step straddling the buff expiry
(active share only) and expiry beating collection; pause; travel (flights
cancelled, no off-area pull/collection, the carried rescue Cure, a Cistern
gland pulled, the return); SECURED and the result; Restart; unchanged Cure
and gland streams and caps; Resonant Water through the real oasis claim
(EN/DE/PL card line); exact shard XP during the pull.

Intentionally changed expectation (Resonance item pickups, commented
in the suite): `cure_resonance.gd` `_test_area_presence` drops its Cistern
gland 9 m (was 2.5 m) from the still-resonant player, so it stays outside
the 7 m pull and keeps testing off-area ageing, the cross-area cap and
expiry; the pulled case is covered by the new suite.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/resonance_item_pickups.gd
```

Expected summary: `RESONANCE ITEM PICKUPS checks=N failures=0`.

## Oasis reward pool regression

`tests/regression/oasis_pool.gd` (headless, pure models first, then real
composed arenas under all four persistence leases; the real
input/locale/audio/progress files are compared by SHA-256) covers the
twelve-option oasis reward pool (`scripts/oasis/oasis_reward_model.gd`,
`scripts/definitions/oasis_reward_rules.gd`, `scripts/run/blessing_state.gd`):

- **Data:** twelve unique option ids (six instant, six blessings), the
  relative weights (common 100, Fresh Insight / Cleansing Spring 25), every
  approved number, sanitizing of broken weights and duplicate ids, the
  built-in fallback, the Shelter's Kept Lantern / Hunter's Scent unchanged and
  outside the pool, the mutation values and the 240 live cap unchanged.
- **Draw (600 seeds, no exact frequencies):** exactly three distinct cards,
  one instant and one blessing whenever both exist, shuffled positions,
  fixed-seed reproducibility, rare options rarer than every common instant,
  zero/huge weights, empty categories filled; a pending offer never redraws,
  recalculates or consumes the reward RNG.
- **Availability:** healthy full pouch (no Drink), no Cure (no Offering),
  ground cap, closed shard/Resonance ledgers, no site, the weapon floor (also
  with a running Sun's Fury), an expired run.
- **Claims (pure):** stale/unknown/foreign/double/disabled claims and a
  refusing world service change nothing; the live re-check greys a card
  instead of swapping it; every instant effect and the blessing slot with
  exact numbers (4 s heal immunity as a max, never added; frozen Supplies
  XP; one bonus level; the Spring's ground Cure before the normal heal;
  the Offering trade that is never a use or a recovery).
- **Slot, RunState, shard ledger:** kinds and neutral values, refresh vs
  replace, ward charges without a timer, the Steady Pulse boundary split and
  invalid deltas, snapshots v1/v2 and every malformed input refused without a
  ghost modifier, the countdown share/heal immunity/ward immunity/trade hooks,
  the quarter-XP carry over split and merged pickups, the bonus frozen at
  collection, base and bonus from ONE 16 x 10,000 XP budget, a 6.27M bundle in
  40 bounded drains.
- **Real arenas:** composition and RNG isolation (Cure, gland, appearance,
  placement, upgrade and combat streams untouched); the real modal (three
  readable cards, reopen and EN/DE/PL switches without redraw, stale/unknown/
  double clicks, a result cancelling the offer, the arming delay, a slot
  click, keyboard Enter, controller D-pad + A); Drink for all three
  characters (heal + identity choice, store, full pouch filtered); Supplies'
  physical bundle at the oasis (no XP at the claim, exact XP on pickup, a
  late-Endless bundle paid in bounded frames); Fresh Insight for all three
  characters and the Dune Mastery fallback of a maxed build; Resonant Water on
  the Resonance owner (30 s at 7 m, tint, HUD, modal freeze, refresh to 30 s,
  expiry, unchanged gland RNG/ground/cooldown, refused after the result);
  Flowing Sands and Sun's Fury for all three characters (Sand Step speed
  unchanged, previews, expiry) and the floor filter; Desert Hunter for all
  three characters (per hit, split shot, Heavy Impact once, payloads, a real
  emitted bullet and its in-flight snapshot, exact restoration, no drift);
  Steady Pulse (60 % countdown, normal immunity/clock/Cure lifetimes, 5 s
  extra hits, the 2 s step ending after 0.5 s, NaN/INF/negative steps, a later
  infection); Oasis Ward (CURED, INFECTED and WORSENED hits at 4 s, immune,
  arrival-protected, Sand Step-protected and replayed hits use nothing, the
  last charge ends it, refresh to 3, a fatal hit uses nothing); Cleansing
  Spring (heal + oasis-source Cure clear of the feet, no gland/Cure roll, the
  physical pickup, full pouch, the ground cap filter, the cap reached while
  the card is open, the rescue Cure untouched); Buried Talisman (4 x 1 XP and
  a merged 4 XP each pay +1, a deposit qualifies, a bonus level does not,
  250,000 XP owed across frames with a reentrant listener and expiry keeping
  the earned 62,500, a level-up from bonus XP); Offering (no Cure no card,
  the cost line, the trade + level, a vanished Cure refused atomically);
  the shared slot with Resonance in parallel and the Shelter's Kept Lantern
  replacing it; travel to the Cistern keeping the blessing; Restart; Timed
  Survival and the Cistern never placing an oasis.

Intentionally changed expectations in older suites (Oasis reward pool,
commented in the suite): `identity_encounter.gd` keeps its assertion that
the Shelter's blessings are not oasis pool options but no longer calls the
pool "unchanged" (it grew from two to six blessings). No other suite asserted
the former fixed three cards or the former Supplies 25 % / Swift Sands 10 %
/ Sun's Fury 15 % / 30 s values.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/oasis_pool.gd
```

Expected summary: `OASIS POOL checks=N failures=0`.

## Upgrade readability regression

`tests/regression/upgrade_readability.gd` (headless; pure presentation
models first, then real composed arenas under all four persistence leases;
the real input/locale/audio/progress files are compared by SHA-256) covers
the readable level-up, oasis and mutation cards
(`scripts/ui/menus/choice_card.gd`, `choice_modal_layout.gd`,
`scripts/upgrades/upgrade_presentation.gd`, `scripts/definitions/choice_artwork.gd`):

- **Numbers:** locale-aware `LocText.format_number` (decimal comma in German
  and Polish, grouping from five digits, trimmed zeros, no `-0`) and the
  adaptive percent precision that never prints a false `+0%`.
- **Whole catalog:** every shipped rank of exactly the eight own combat cards
  of the Gunslinger, Scattergunner and Desert Reaper (24, asserted by id) plus
  Dune Mastery (rank 1 and rank 10,001) is described from the real `stats` /
  `stats_after` values; the Insight card is covered separately at Insight
  rank 0/1/2/MAX through a real `RunState` qualifying `boss_chest` head and
  `InsightState.grant_rank` (never an ordinary rank or skill slot): a
  benefit row, exactly one primary row, no stat keys, `off`, raw `x1.25`
  multipliers, placeholders or generic fallback lines; NEW and
  `Next rank: r/max` correct; a smaller interval/cooldown/N is a benefit;
  German and Polish rows use the decimal comma.
- **Examples:** the approved Soul Harvest / Long Reach / Sharpened Edge cards
  (also `2.5 -> 2.8 per hit` with Infected Arm), the relative next-rank
  percentage (`+11%`, not the cumulative 24%), the Quickdraw rate gain, a
  capped Quickdraw rank under Fevered Body, Split Shot / Extra Pellets volley
  sharing, Heavy Impact new and derived from Buckshot, Deadeye points, Hot
  Barrel, Sand Step over the free base dash, Bleeding Edge, Execution,
  Pierce, Ricochet, Breach Shot, Double Blast, Tight Choke, Long Shells,
  Whirlwind, Dune Sight and a Desert Hunter-blessed card; `describe()` changes
  no rank, stats object or RNG.
- **Artwork:** every stable id has no texture by default; a test texture is
  found by id only (the table overrides the definition's own field); upgrade,
  oasis and mutation ids never collide.
- **Characters:** card titles without `(Easy)` / `(Medium)` / `(Hard)` in
  EN/DE/PL, the two-line heading, ids and menu order unchanged.
- **Oasis and mutation models:** Offering cost and benefit tones, a
  replacement (cost) versus a refresh (condition), Resonant Water beside a
  running blessing, the full-pouch Spring, a grouped late Supplies bundle with
  the frozen integer unchanged, German previews; mutation gains green and
  costs red with real before/after values, a partly capped Fevered Body,
  Remain Human neutral, unchanged mutation values.
- **Real modals:** the level-up modal (header, whole-card input, empty
  frames, one marker, hidden reroll slot, keyboard / PlayStation Cross / Xbox
  A glyphs, EN/DE/PL at 640x480, 1280x720 and 1920x1080 without reroll,
  re-arming or choice, bounded layout with every card reachable, a test
  texture by id, one deliberate choice applying the previewed 3.3 m); input
  safety (a held shot, a rapid triple click, the queued next level re-armed,
  a held confirm, XP and level unchanged); the intentional bonus level is
  checked explicitly (it awards exactly the rest of the XP bar) and the
  locale/resize/focus invariants (RNG, pending choices, XP, ranks, clock,
  offer, present_count, arming) are baselined AFTER the modal opened; at
  1280x720 the panel uses about 80 percent of the canvas and the primary
  benefit is larger than the title and body rows; edge layouts (a disabled
  card with its reason, two cards without a dead focus target, MAX LEVEL with
  an ELIGIBLE rank-400 Mastery showing its tiny real gain, and a separate
  rank-250,000 Mastery that the existing approximate stat comparison
  classifies `no_effect`, shown disabled with its reason and no invented
  gain, both at three sizes); the oasis modal (cost/replacement
  rows, frozen token across languages and sizes, held confirm, the Offering
  trading exactly one Cure for one level); the full pouch with two cards and
  the same-blessing refresh; the mutation modal (four reachable cards incl.
  Remain Human, downsides never smaller than gains, a confirm held from
  before the modal and a confirm held across the mutation into the queued
  level-up both pick nothing); Remain Human by keyboard at 640x480.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/upgrade_readability.gd
```

Expected summary: `UPGRADE READABILITY checks=N failures=0`.

`tests/visual/upgrade_readability_visual.gd` (rendering device for PNGs; its
checks also run headless) captures the approved Reaper cards, Gunslinger
Hot Barrel / Split Shot / Deadeye, Shotgun Extra Pellets / Heavy Impact /
Buckshot, the oasis (Offering, Ward replacing Desert Hunter, Resonant Water),
a full pouch, the four mutation cards and one Inspector-style test texture
in EN/DE/PL at 640x480, 1280x720 and 1920x1080 with keyboard prompts plus
PlayStation and Xbox at 1280x720, checking the panel at about 80 percent of
the canvas width in every scene; the level-up scenes verify the intentional
bonus-level XP grant explicitly and baseline their capture invariants after
the modal opened. It prints `info:` lines with every card's
rows and `UPGRADE READABILITY VISUAL captures=N checks=N failures=M`.

```
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/upgrade_readability_visual.gd [-- --out=<folder>]
```

Intentionally changed expectations in older suites (upgrade readability,
commented in each suite): the cards are `ChoiceCard`s whose text
lives in child labels, so `presentation_validation.gd`, `oasis_pool.gd` and
`oasis_pool_visual.gd` read `get_display_text()` instead of `Button.text`
(same re-render / no-reroll / readable-card assertions), and the oasis and
mutation panels are measured through `get_panel()` because the cards now sit
in a bounded scroll column; `five_skill_builds.gd` reads `MAX LEVEL` through
`upgrade_menu.get_header_text()` (it is now the header status badge).
`presentation_validation.gd` `_test_layout_budget` keeps its 1280x720
pseudo-locale (+35 %) limits for every panel (including the hidden, never
opened mutation/oasis menus, whose initial minimum is now bounded by the
layout's wrap-width priming) and ADDS settled, visible, populated coverage of
the level-up, a real mutation (four cards) and a real oasis modal at
1280x720 and 640x480: settling within 30 frames, the canvas bound, the
bounded card column, no dropped rows, full wrapped heights, every enabled
card reachable, and identical minimum size / line counts after three
language round trips and three 1280x720 / 640x480 resize cycles.

Level-up rerolls: `check_layout` (regression) and `assert_scene`
(visual) now expect the level-up menu's footer slot to hold its visible
`RerollButton` (focusable only while enabled); every other menu family keeps
the old "empty, hidden, unfocusable" assertion unchanged.

## Level-up rerolls regression

`tests/regression/level_up_rerolls.gd` (headless; pure `UpgradeState` models
with hand-made pools and the shipped catalog first, then real composed arenas
under all four persistence leases; the real input/locale/audio/progress files
are compared by SHA-256) covers the three free level-up rerolls per run
(`scripts/upgrades/level_up_controller.gd`, `upgrade_state.gd`
`generate_reroll`, `scripts/ui/menus/upgrade_menu.gd`, `choice_modal_layout.gd`):

- **Model:** all-new cards when enough alternatives exist (200 seeds), the
  minimal overlap in a four-card pool, the offense guarantee taking exactly ONE
  kept offensive card when all alternatives are utility, the count-1 "new card
  wins" rule, no alternative / empty pool / maxed card without any RNG draw,
  weights (9:1 about 90 %), seed reproducibility independent of the global RNG,
  earlier cards may come back, purity; every shipped character in Endless and
  Timed Survival (120 rerolls each: size, distinct, eligible, minimal overlap,
  offense); Dune Sight still appears in Endless rerolls and never in Survival;
  a full build never rerolls into a sixth skill; MAX LEVEL has no alternative.
- **Budget:** three successful rerolls through the real button (`Reroll (3)`
  -> `(0)`), each a new offer identity presented once from the controller's
  own reroll stream, with XP, level, pending levels, ranks, skill slots, the
  normal offer stream and the combat RNG unchanged; the disabled button and
  a direct fourth controller call are refused (`exhausted`) without any state
  change; focus moves to the first card and Down cannot stop on the disabled
  button; one choice afterwards applies exactly one rank; nothing is refunded.
- **Versioned callbacks:** a four-candidate pool keeps two IDs across a
  reroll; all old card callbacks (including the retained ID's), the old
  reroll callback, an `(id, old_version)` emission, an unversioned emission and
  a stale controller reroll are refused; the CURRENT callback of the retained
  card applies one rank.
- **No alternative / MAX LEVEL:** a three-candidate offer and the Mastery-only
  offer show a visible disabled button with the reason line; no budget, no RNG.
- **Input safety:** PLAYING and after-result requests, a held shot at opening,
  a same-frame double press (one reroll), an instant reroll/pick on the
  re-armed offer, a confirm held across a reroll (no auto-pick of a new card).
- **Navigation and languages:** keyboard Down/Up through the cards and the
  button with wrap and locked sides, Enter rerolls and keeps focus; controller
  D-pad and A; PlayStation Cross / Xbox A glyphs and no bracketed button text;
  EN/DE/PL button text without re-presenting; a real mouse click (pushed
  through the viewport's GUI input) spends the last reroll and the focus drops
  to a card; translated exhausted reasons.
- **Run scope:** three queued levels share the budget and each gets a new
  identity; a reward chest's bonus level shows and spends the SAME budget;
  travel to the Cistern keeps the controller and the spent budget; a fresh
  run starts with three again.
- **Families:** exactly one `RerollButton` (the level-up menu's); every other
  `RerollSlot` stays empty, hidden and unfocusable; oasis, mutation and
  discovery menus expose no reroll request.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/level_up_rerolls.gd
```

Expected summary: `LEVEL-UP REROLLS checks=N failures=0`.

`tests/visual/level_up_rerolls_visual.gd` (rendering device for PNGs; its
checks also run headless) captures the button enabled and focused (Reaper
offer), exhausted after three real rerolls, and disabled at MAX LEVEL (no
alternative), in EN/DE/PL at 640x480, 1280x720 and 1920x1080 with keyboard
prompts, PlayStation and Xbox for the enabled state at 1280x720, and the long
pseudo locale at 640x480. Every scene checks the button inside the footer and
on screen, no overlap with the prompt bars, full text size, the localized
count, enabled <=> focusable, exactly one focus target, the reason line and
that captures never change the offer, version, budget or RNG. It prints
`LEVEL-UP REROLLS VISUAL captures=N checks=N failures=M`.

```
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/level_up_rerolls_visual.gd [-- --out=<folder>]
```

## Enemy obstacle avoidance regression

`tests/regression/enemy_obstacle_avoidance.gd` (headless, real physics
frames, all four persistence leases, the real input/locale/audio/progress
files compared by SHA-256) covers terrain steering
(`scripts/enemies/terrain_steering.gd`, `terrain_steering_budget.gd`,
`enemy.gd` TERRAIN STEERING):

- **Architecture:** one hook in the common physics step; the steering scripts
  use no RNG, no node/tree scans, create no nodes, never move a body or change
  a collision bit; exactly one native query call site (the budget's
  `cast_motion`). These source checks read EXECUTABLE code only: whole-line and
  trailing comments are stripped, so header prose can neither fail nor satisfy
  them, and a self-check covers the stripper. Every phase-dependent variant
  answers the hook, others
  inherit it; the hard bounds; the director binds its run budget. The real
  budget's FAIR scheduling on real physics ticks: waiting agents served in
  order within ceil(demand / capacity) ticks, no late overtaking, never more
  than the capacity per tick.
- **Root cause control:** a test-only runtime subclass with steering disabled
  shows a head-on Walker staying pinned at a real cactus (and resting there).
- **Routes (real `cactus.tscn` colliders and wall boxes):** mirrored single
  cactus (the shorter side), head-on tie, Runner (unchanged open speed, never
  faster), one side blocked (both mirrors: the other side), starting in
  contact, a three-cactus cluster, Tank and Bloated, a body-traversable gap
  used directly and an impassable gap gone around, a finite wall rounded at
  an end, a reachable U-shaped pocket left AWAY from the player (Runner and
  Walker), the player walking around a wall, a wall removed and a cactus
  recycled mid-detour (the detour ends within 2 s), a sealed enclosure and an
  endless boundary wall (never crossed, bounded switches and probes, SEALED,
  resting again), a walkable ramp (no detour). Every route samples every
  physics step: zero collider crossings (8 cm solver tolerance), no step
  longer than the speed allows, bounded side switches, no despawn (test actors
  are protected).
- **Archetypes:** the Scarab weave in open space (no steering state at all)
  and again after a detour; Jackal approach, circling past a cactus on its
  orbit, and a committed charge never redirected; the Scorpion's surface walk
  routed, its burrow cancelling a detour, a straight tunnel and emergence at
  the FIXED point; the airborne Vulture never steering; the Dune Abomination's
  approach routed and its committed charge never redirected; the Thirsting
  Saint's approach; the full per-phase eligibility table read from the real
  scripts in their real states (printed as `eligibility` lines).
- **Crowds and impulses:** a pure body jam creates no steering state and still
  rests; mixed body/scenery contact (Tanks never pushed); knockback stored and
  applied unchanged during a detour and never starting one; a knock or shove
  into a cactus is not mistaken for blocked pursuit; Heavy Impact procs
  exactly once with the flat damage. Two Walkers whose side probes both commit
  towards the middle of one wall meet head-on. Both queue (resting) until one
  yields after the body-yield time and turns round; the other may follow it.
  Both complete the route round the wall into the player's 3 m zone within
  14 s, with no 12 s timeout and no SEALED wait. In contrast, a detour behind an ordinary body (an immovable Tank, not
  held by scenery) keeps queueing and resting and never yields.
- **Stress (240, the shipped cap):** a CLOSED ring of walls (every actor
  blocked by scenery): never more than 24 probes per tick, fair admission
  within ceil(480 / 24) + 6 ticks, no crossing, bounded states, resting kept;
  its rear ranks wait on bodies, so it does not saturate the budget. That is
  why a SATURATION case puts 240 Walkers at 240 separate real cacti, each
  blocked by scenery alone. The peak must reach the 24-probe cap without
  exceeding it, with real deferrals and saturated ticks. All 240 must be
  admitted (one state, at least one own probe and one detour each) within
  ceil(480 / 24) + 2 ticks. The budget's cast count must equal the agents'
  probe sum, and there must be no state growth and no crossing. The suite also
  runs a ring with gaps (progress through the gaps) and 240 Runners/Scarabs in the
  real Cistern room geometry (no wall crossing, almost no detours). Timing
  lines are headless wall clock, informational only.
- **Real arena:** real generated cacti (cylinder colliders on layer 1), a
  director-spawned Walker routed around one sharing the director's budget,
  no director RNG consumed; pause freezes position, detour clock and probes
  and resumes without a burst; the real DesertGround recycling routine empties
  the tile under a detour (it ends, pursuit resumes); travel releases every
  steering state; Restart owns a fresh budget; a routed zombie infects once
  through the real contact poll and the hit immunity still applies.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/enemy_obstacle_avoidance.gd
```

Expected summary: `ENEMY OBSTACLE AVOIDANCE checks=N failures=0`.

No older suite needed a changed expectation: `body_collisions.gd`'s crowd-rest
fixtures (a body blocker, and a 1.1 m corridor whose end wall leaves no
sideways room, which terrain steering treats as PINCHED and hands back to the
crowd rest) keep their assertions unchanged.

## Mutation pool regression (V2)

`tests/regression/mutation_pool.gd` (headless, real arenas, all four
persistence leases, the real input/locale/audio/progress files compared by
SHA-256) covers the mutation pool (`scripts/run/mutation_state.gd`,
`scripts/run/mutation_controller.gd`): every definition's approved values,
EN/DE/PL names and a visible cost; each definition alone (healthy and
infected) and all 92 bounded sets of 1..3 against an independent additive sum;
weapon factors for all three characters (interval division with the floor,
Desert Hunter afterwards without drift, split/pellet budgets, Hot Barrel and
Double Blast copies, Heavy Impact from the neutral factor); 36 s / 6 s / 42 s,
the Scar Armour immunity order with the Ward, unchanged running timers and
Plague Core signals; the 1/3/6 milestone state machine (prophylaxis, worsened
hits, decline then later choice, mutated decline, stale tokens, retained IDs,
duplicates, shorter pools, no useful option without a lock, the cap,
commit-time usefulness without reroll, global RNG untouched); the
durable-floor usefulness rule with a test-only weapon copy; snapshot v2 and
the v1 adapter; Shard fractional carry, Talisman composition and a 250,000 XP
claim; and real arenas: the whole modal flow (arming, held input,
locale/resize without reroll, HUD, Skills/rerolls/upgrade RNG untouched),
travel and Restart, and real hits for the Gunslinger (near/far, a moving
player, pierce, Plague snapshot in flight), Scattergunner (pellet budget,
Heavy Impact) and Desert Reaper (multi-target swing, bleed inheritance), the
walking/cooldown-floor blessing interplay and Crystal Veins in the arena.

Additional coverage:

- **Bootstrap seam.** Neither `mutation_pool.gd` nor
  `visual/mutation_pool_visual.gd` names the global `MutationShardController`
  class (as a compile-time dependency of a `--script` entry point it compiled
  before the `GameAudio` autoload symbol existed and broke Arena
  composition). They use the documented literal `&"oasis_blessing"` and assert
  it equals the composed runtime controller's `OASIS_BONUS_SOURCE`
  (`Script.get_script_constant_map()`), once per use, AFTER composition.
- **Modal layout.** The real modal after the first show, every locale switch,
  repeated 640x480 <-> 1280x720 resizes (DE and PL) and focusing all four
  cards: the whole panel inside the canvas with the outer margin, centred on
  the canvas (`ChoiceModalLayout.panel_target_position`), header/footer on
  screen, every row at full wrapped height and readable size.
- **Truthful previews.** Real Desert Hunter (Reaper 2.5 -> 3.25 for Infected
  Arm, the permanent 2.0 -> 2.6 only in the labelled
  "After the temporary bonuses end:" row), Swift Sands replacing it, real
  expiry, a real Soul Harvest burst under the walking cap (with and without
  Swift Sands), Sun's Fury at the cooldown floor (current 0.25 -> 0.25,
  permanent 0.27 -> 0.25 labelled, card still enabled), owned Predatory
  Hunger near/far and Plague Core's infected scenario; every shown value is
  compared with the live value or the same-pipeline hypothetical build, the
  accepted mutation's real values equal the previewed "after", and
  `MutationController.refresh_previews()` redraws keep token, IDs, arming,
  present count, ownership, buffs and all RNG untouched.

Intentionally changed expectations in older suites (mutation pool, commented
in each suite): the approved values (Infected Arm +30% instead of +25%:
`gunslinger_balance.gd` 2.5 x 1.3, in the x100 enemy-health unit 250 x 1.3, `upgrade_readability.gd` Sharpened Edge
2.6 -> 2.91 per hit, the rewritten mutation option rows; `oasis_pool.gd`
eight definitions with deltas); offers are seeded draws, so
`arena_composition.gd` and `upgrade_readability.gd` pick the offer's own first
card with the offer's own token instead of a hardcoded `infected_arm`/token 1;
fixtures that need one specific mutation own it through the validated snapshot
adapter (`oasis_pool.gd`, `upgrade_readability.gd`, `identity_encounter.gd`
silent path, `combat_identity_validation.gd`, `combat_identity_visual.gd`);
every resolve helper declines with `MutationState.DECLINE` and
`MutationController.get_offer_token()` (`cure_resonance.gd`,
`mutation_shards.gd`, `oasis_pool.gd`, `obelisk_zone.gd`,
`resonance_item_pickups.gd`, `reward_chests.gd`, `timed_survival_events.gd`);
`core_regression.gd` accepts the first frozen offer after episodes 1/3/6.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/mutation_pool.gd
```

Expected summary: `MUTATION POOL checks=N failures=0`.

## Abandoned Caravan regression

`tests/regression/abandoned_caravan.gd` (headless; pure models first, then
REAL composed arenas under all four persistence leases; the real
input/locale/audio/progress files are compared by SHA-256) covers the
expanded identity encounter (internal id `forgotten_shelter`; see
[`README.md` "The Abandoned Caravan"](../README.md#the-abandoned-caravan)). Eleven sections, each ending with `done()`;
the summary fails unless all eleven completed:

- `definition`: shipped tuning, explicit bounds, invalid authoring refused,
  the START vs ONE completion model.
- `route_model`: credit only inside (0.25 s per call, never reset), waves
  once at 0/10 s, requeue vs genuine kill and ledger conservation, ordered
  marks, the third mark alone never finishes.
- `chest_ledger`: the OWED BLESSING paid once by the first payout, malformed
  refused, merge policy at the per-area bound.
- `immunity`: Kept Lantern +1 s in RunState's central composition (2 -> 3,
  Scar Armour 4), accepted hits only, heal/arrival unchanged, penalties kept,
  45 s expiry, pause freeze, ward <-> lantern replacement.
- `damage`: Hunter's Scent x1.2 for all three characters, every weapon stat
  equal to a Desert-Hunter-kind twin, replacement both ways, Resonance
  independent, 45 active-second expiry.
- `human_route` / `mutated_route`: the real Arena -> reveal -> E -> card ->
  Leave -> Accept -> telegraphed real Walkers / real trail marks by real E ->
  freezes (outside, pause, boss, travel), deletion requeued, cap-full wait
  without eviction -> genuine take_hit kills -> milestone and achievement ->
  chest beside the wagon / at the last mark -> label with the replaced Oasis
  blessing -> real E opening -> unqualified level + Cure + blessing -> real
  upgrade choice without Insight; Two Ways Home over both routes.
- `insight_queue`: the caravan source behind a qualifying boss head and ahead
  of ordinary XP in the REAL LevelUpController; shared rerolls.
- `placement`: real cactus colliders (a blocked ring defers without reroll),
  chest spacing, wreck/circle/marks clear of every cactus, the obstacle on
  layer 1 and a free circle centre.
- `lifecycle`: pending mutation defers, stale/duplicate callbacks, identity
  change after the start, travel freeze and requeue, RESULT cancels pending
  spawns/telegraphs, late kills count nothing, Restart, invalid data ABSENT.
- `toast`: the reveal notice draws one LIVE glyph (E -> PlayStation Cross ->
  Xbox A -> remapped F), EN/DE/PL, no bracketed text, the same tween and
  elapsed time, layout clear of the side panel, the world prompt separately,
  plain toasts unchanged.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/abandoned_caravan.gd
```

Expected summary: `ABANDONED CARAVAN checks=N failures=0 sections=11/11`.

`tests/visual/abandoned_caravan_visual.gd` (rendering device for PNGs; its
checks also run headless) captures the Human route in progress, the
Mutated trail, the chest label, the reveal toast and the chest's upgrade
choice in EN/DE/PL at 640x480 and 1280x720 plus the pseudo locale, the two
route starts, and the toast / world prompt for keyboard E, PlayStation
Cross, Xbox A and a remapped F (45 capture points).

```
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/abandoned_caravan_visual.gd [-- --out=<folder>]
```

Expected summary: `ABANDONED CARAVAN VISUAL captures=45 requests=45 checks=N
failures=0 sections=5/5` (headless: `captures=0`, the same checks).

"On screen" in this fixture means the root viewport's LOGICAL visible rect
(`screen_bounds()` = `root.get_visible_rect()`), the same space that
`Camera3D.unproject_position()` and `Control.get_global_rect()` report in.
The project stretches `canvas_items` / `expand` from 1280x720, so a 640x480
window shows a 1280x960 logical area. Comparing against `root.size` (the
physical window) would be a test-only coordinate mistake: every 640x480
wreck, circle, chest and upgrade-card enclosure would fail even though the
captures are correct. The wreck's minimum projected
area (0.4 % of the screen) uses the same logical area. The bounds are read at
the moment of each check, after the sweep's four settle frames, so they always
match the projection the camera just used. The toast's outer rect is
explicitly typed `Rect2` (`hud` is a plain `Control`, so the chain is a
Variant), which `resource_paths.gd` needs to load the script.

Intentionally changed expectations in older suites (commented "ABANDONED
CARAVAN" in each): Accept now STARTS a route and grants nothing
(`identity_encounter.gd`, `input_prompts.gd`,
`combat_identity_validation.gd`); the reveal may take a few bounded probe
frames and the player stands at `get_approach_point()` because the wreck is
solid (`identity_encounter.gd`, `input_prompts.gd`, `reward_chests.gd`,
`combat_identity_validation.gd`, `visual/combat_identity_visual.gd`); a
pending mutation choice defers the card (`identity_encounter.gd`); the
identity details hang under `Site/Oriented/IdentityDetails`; the run's
reserved points include the encounter's own (`identity_encounter.gd`
appearance spacing); the visible name is Abandoned Caravan
(`combat_identity_validation.gd` DE/PL headings); Kept Lantern / Hunter's
Scent have the new approved effects (`oasis_pool.gd`,
`identity_encounter.gd`); `hud_layout.gd` hides and measures the toast region
through `get_toast_region()` and asserts the input toast's live glyph.

## Insight Rework regression

`tests/regression/insight_rework.gd` (headless, real arenas, four persistence
leases, the real profile stamp compared) covers the Insight quest and choice
sources (see [`README.md` "Insight discoveries"](../README.md#insight-discoveries)): the RunState per-choice provenance queue (FIFO,
external counter edits, snapshot v6, legacy v5 adapter, spoofed/inconsistent
queues), the UpgradeState candidate seam (Dune Sight never an ordinary rank or
build skill, qualifying context only, rank cap, Timed exclusion, weight 0.65,
offense guarantee, reroll alternatives), RewardChestModel level provenance
(explicit flags, refusal of malformed flags, exact merge and payout), the Oasis
Sharpened Sight card, the pure quest model (walk vs wait/circle/back-and-forth/
teleport/corridor, cactus detour, rank gates, 25/50/100 % frozen rewards,
snapshots, legacy ledger) and real arenas:
- GENUINE producers: a real scheduled Endless boss kill reserves its chest (1
  qualifying `boss_chest` level + the existing Cure), the chest is placed by
  the real search and opened with the real E key; the real menu buttons
  (versioned callbacks) resolve an XP head, then the boss head (old-version
  callback refused), three shared rerolls through the real footer button keep
  source/serial/filter, exact-once reopen/replay/key guards and XP/level/Cure/
  rank accounting; a second real boss chest with a maxed build shows Mastery
  + Insight with the budget still spent. A FULL Cistern trial (the shipped
  three waves, every enemy killed through the real kill pipeline) reserves
  its chest, which opens with E into slot + Cure + one qualifying choice,
  never paying twice. Real Oasis Sharpened Sight / Fresh Insight claims, a
  real Lost Tracks bundle collection and a real Saint summon/kill/chest show
  every queue head keeping its own unqualified provenance.
- Supplemental same-spec ledger chests: Insight accepted only on a qualifying
  head (one choice consumed, no slot), stale/spoofed cards, rerolls, MAX
  LEVEL Mastery + Insight.
- Trail: a real walk with real E/Escape input; in the arena waiting,
  circling, back-and-forth, a teleport and a Cistern round trip never unlock,
  an obstacle detour inside the corridor does; Insight 3 early places only
  the first trace; rank-gated cache placement; the 25/50/100 % bundles are
  frozen, deposited once and collected physically once (bonus once);
  surface-only presence, Timed Survival exclusion, Restart reset and the HUD
  lines in EN/DE/PL.
- Insight timing (fixed seeds only): the shipped policies (first trace 120 s,
  30 s cadence, 30 % +15 points, guaranteed 240 s; cache/shrine/mirror due
  45/60/90 s after the genuine previous claim), the shared resource never
  written, exact roll times 120/150/180/210 s, odds over 2000 fixed seeds,
  one roll per tick (no missed-slot burst), late rank/eligibility, no roll
  and no RNG advance while blocked, the guaranteed fallback, an accepted but
  unplaced chance retried and consumed once, the walked segment still
  required, snapshots and data without timing (full wait), the global random
  stream untouched; in real arenas pause and Cistern travel never advance the
  Insight clock (an accepted trace survives the trip and is placed once on
  return), a real scheduled boss holds the first trace without any roll until
  it dies, the real claim chain trace -> cache -> shrine -> mirror at the
  exact due times with each reward paid once, and the Saint refused under
  another boss while its offer stays open.
`tests/support/insight_quest_driver.gd` brings a real quest to a station
through the production claims (only the segment walks are skipped; a timed
station's remaining wait passes in one real Insight tick,
`DiscoveryController.advance`, so blockers still hold it) and reports a
refused claim as a failure; it is also used by the updated older suites
(`elapse_wait` is the same tick for suites that walk the quest themselves).
Every section ends with `done()`; the summary fails unless all 25 sections
completed, so a script error or a missing arena piece can never end in a
misleading `failures=0`.

Intentionally changed expectations in older suites (commented "INSIGHT
REWORK" in each): Dune Sight left the five-skill pool (`five_skill_builds.gd`,
`level_up_rerolls.gd`, `timed_survival.gd`, `core_regression.gd`,
`upgrade_readability.gd`); the Memory Cache / Echo Shrine are quest stations
reached through the real quest (`cistern_presentation.gd`,
`reward_chests.gd`, `presentation_validation.gd`, `language_validation.gd`,
`progression_wiring.gd`, `visual/saint_visual.gd`); the Oasis pool has
thirteen options (`oasis_pool.gd`; test pools zero the new option like every
other unlisted one, also in `upgrade_readability.gd`); the regular Endless
boss chest now pays one qualifying bonus level next to its Cure
(`reward_chests.gd` `_test_scheduled_boss_migration`).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/insight_rework.gd
```

Intentionally changed expectations for Insight timing (commented "INSIGHT
TIMING" in each): the first trace, cache, shrine and mirror are no longer
instant, so fixtures pass the scheduled wait through the real tick or the
model's own `advance_timing` before a placement (`insight_rework.gd`,
`visual/insight_rework_visual.gd`, `saint_independent.gd`,
`validation/language_validation.gd`, `support/insight_quest_driver.gd`; the
debug fixture's `insight_quest` / `saint_summon` commands do the same).

Expected summary: `INSIGHT REWORK checks=N failures=0 sections=25/25`.

### Insight Rework visual

`tests/visual/insight_rework_visual.gd` (real arenas, fixed seeds, four
leases, profile stamp compared): qualifying chest Insight card, Oasis
Sharpened Sight next to Fresh Insight, Mirrored Oasis Human/Mutated card and
the HUD rank/objective lines in en/de/pl at 640x480 and 1280x720 plus the
long pseudo locale; three directional trace segments, cache/shrine locked and
unlocked gates and the station world prompt with keyboard / PlayStation /
Xbox / remapped glyphs. Modal checks: panel on screen, expected cards, every
line inside its card at full height, empty artwork frames, no placeholder or
bracketed button names, the scene's own strings in the current language.

```
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/insight_rework_visual.gd [-- --out=<folder>]
```

Expected summary (rendering device): `INSIGHT REWORK VISUAL captures=46
requests=46 checks=347 failures=0 sections=5/5` (headless: `captures=0`, the
same checks).

## Encounter timing parity

Design: [`docs/ARCHITECTURE.md` "Encounter timing"](../docs/ARCHITECTURE.md#encounter-timing).
`tests/regression/encounter_timing_parity.gd` (headless; fixed seeds only;
the real arena section takes the GameInput / GameLocale / GameAudio /
GameProgress leases with a memory profile store and compares the real
profile stamp). Reimport first (`--import`) so its `.gd.uid` sidecar is
registered for `regression/resource_paths.gd`.

The parity sections drive the PRODUCTION model and a verbatim copy of the
pre-migration arithmetic (`Legacy*` inner classes in the suite) with the
same calls, frame by frame, over fixed seeds and three frame patterns
(steady 60 Hz; a hostile mix of jitter, 30 Hz, zero and NaN deltas and
0.3-2.5 s hitches; coarse 0.1-0.6 s steps), and require bit-identical
events, clocks, counters, chances and RNG stream states:
- `policy`: the shipped oasis (60 s, 10 s, 0 + 0.12 %/s, cap 50 %, 0.25 s
  credit cap), quicksand (90 s, 30 s, 10 % +5 points, cap 40 %, no
  guarantee, 1e-6 tolerance) and caravan (45 %, 70-200 s, exact due time,
  no draw) values in their derived policies; default policies, factories
  and the shipped Insight policies use no shape option; shape sanitizing.
- `insight`: the default-shaped `tick()` equals the historical tick on the
  shipped Insight policies and edge policies (returns, status, failures,
  rolls, RNG state, the snapshot dictionary and its exact key set); rolls at
  120 / 150 / 180 / 210 s.
- `hooks`: `adopt_rng` (no reseed, refused after start), `force_accept`,
  `decline`, `rearm`, a non-finite caller clock, the credit cap, both
  tolerances, a shaped snapshot round trip that continues identically.
- `oasis`: four rule sets (shipped, fast, never, always) x 12 seeds x 3
  patterns with presence changes, skipped Arena frames, declined and
  accepted placements, uses, expiries and cooldowns; plus the shipped first
  roll, the 1 s hitch credit and no Cistern accrual or draw.
- `quicksand`: four rule sets x 12 seeds x 3 patterns with surface / Cistern
  switches, declined placements (no re-roll), debug forcing, placement,
  retirement and disabled travel; plus the shipped 90 / 120 / 150 s surface
  roll times and no guarantee.
- `caravan`: 40 seeds x 3 patterns: the appearance timer vs `elapsed >=
  appear_at` with thresholds on, just after and just before frame clocks,
  area changes, blockers and failed placements; one consumption, no draw.
- `boss`: the due gate (blocker first, ineligible waits past its deadline,
  the 1e-6 tolerance, NaN clocks and infinite deadlines, 5000 sweeps against
  `elapsed + TIME_EPSILON >= deadline`); 30 seeded runs in which a
  `DUE_TIME` timer on the boss policy and a shipped Endless `BossSchedule`
  accept on the same tick (same blockers, no roll, no draw, some inside the
  tolerance); then `BossSchedule` against `LegacyBossSchedule` (a subclass
  restoring the pre-migration bodies of `is_regular_due`, `due_midboss`,
  `update_plan` and `_superseded`) over 9 scenarios x 5 seeds x 3 patterns:
  Endless (shipped, with the hunter, with a configuration-failed hunter,
  fast 45 / 30 s slots with a reserved slot), Survive 5 Min (lead 60 and 0)
  and planned Survival schedules (the shipped 300 / 600 plan with its 900 s
  finale, a dense plan that supersedes and expires midbosses, a late plan
  whose pending midboss meets the finale). Frames land on, inside and just
  outside the tolerance of each deadline; due events are sometimes held;
  fights of random length (long ones skip slots) end in kills or losses.
  Every frame compares due kinds, starts and role stages, skips, snapshots,
  start history, `seconds_until_next`, `next_boss_time` and boundary probes
  around `next_event_time` and the next pending row; plus the shipped Endless
  slot rule (a fight to 820 s skips 600 and the reserved 900).
- `wiring` (real arena, seed 77): the production owners hold their timers on
  their shipped streams, a present caravan is armed at its seeded time,
  writing `appear_at` re-arms, pause never ticks, a real reveal consumes once,
  and 105 s of real frames keep the oasis and discovery mirrors equal to
  their timers. A fresh Endless arena (seed 78, tree paused) drives the real
  `BossDirector.advance` across the first slot: the regular boss starts at
  exactly the clock the historical rule names (inside the tolerance), as one
  stage-1 regular event, with exactly one placement draw and the Thirsting
  Saint's stream, status and counters untouched.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/encounter_timing_parity.gd
```

Expected summary: `ENCOUNTER TIMING PARITY checks=N failures=0 sections=8/8`
(exits 1 on any failure or an incomplete section). The existing caravan,
oasis, quicksand and boss suites (`abandoned_caravan.gd`,
`identity_encounter.gd`, `oasis_pool.gd`, `scarab_challenge.gd`,
`timed_survival.gd`, `survival15_models.gd`, `gravebound_pursuer_models.gd`,
...) run unchanged; no expectation was changed.

## Endless recurring Runner ring

`tests/regression/endless_runner_ring.gd` (headless; pure models first, then
real composed Endless arenas under all four persistence leases; real input,
locale, audio and progress files compared by SHA-256) covers
`RunnerRingEncounter`, `RunnerRingSchedule`, `RunnerRingLayout`,
`RunnerRingRules` and the generic hooks they use (`SpawnDirector`
reservation/arrival hold, `RunEncounter.activity_block_reason`). Twelve
sections: `rules` (shipped 180/30/15 %/120 and 24/32/40, clamping, invalid
data, the shared Timed ring torus/material unchanged), `schedule` (no roll
before 180 s, a forbidden due opportunity draws nothing however long, one roll
per opportunity and no catch-up after a 500 s delta, 4000 rolls equal an
independent RNG with the same seed and land near 15 %, cooldown from the real
end, frozen counts, stale/duplicate calls, invalid deltas, bounded pending
retries and cancellation), `rng_streams` (one draw of the ring's own stream;
loot/Cure, gland, upgrade, reroll, Oasis, caravan, director, boss and area
streams unchanged), `threshold` (a real arena's first roll at 180 eligible
seconds), `full_cycle` (real warning -> batch -> Runners -> genuine take_hit
deaths and normal removals -> end -> 120 s cooldown -> a frozen 32-Runner
repeat; marks, escape lane, HUD banner, hold only during the batch, at most 4
per frame, exact-once ordinary rewards, no requeue), `cap` (240 with ordinary
actors: one pending attempt, bounded retries and lapse without eviction,
reservation against concurrent spawns, creation AT the cap, hard-cap
contention waits then drops), `boss_priority` (warning and partial batch
cancelled, hold/reservation released, live Runners kept without extra kills,
pending attempt cancelled, due boss blocks, one roll after the boss),
`caravan` (localized refusal EN/DE while a ring runs, an accepted route blocks
rings and cancels a pending attempt), `placement` (real cacti, a cactus band,
a real wall ring with one narrow opening and a closed wall), `telegraph_safety`
(player on a mark, scenery on a mark re-planned and re-telegraphed),
`lifecycle` (pause/upgrade freeze, travel cancels and the Cistern is excluded
and frozen, travel during a live ring, RESULT mid-batch, Restart/Title, another
map, invalid data) and `timed_unchanged` (no Endless ring in Timed; its fixed
1:30 ring warns at 90 s with its own hold and text). Some arena sections use a
chance-1.0 copy of the shipped rules and make the next opportunity due at once
(`schedule.next_roll_at = clock`); the real timing and chance are covered
without any seam in `schedule` and `threshold`. Completion is never forced.

Fixture rules:
- `new_arena()` awaits real, unpaused PLAYING frames while the scene composes,
  and the ring clock legitimately counts them. `threshold` therefore measures
  that baseline (it must be >= 0, never above the run's own `elapsed_time`,
  with no roll and the first opportunity at 180 s) and steps the paused tree
  EXACTLY to 179.5 / 179.75 / 180.0 eligible seconds from it (no widened
  tolerance, production clock unchanged). Restart keeps the tree paused while
  it waits for the old ring to be freed and asserts a NEW schedule object that
  counted only the new run's own active time, with no roll, token, end or
  moved opportunity; `schedule` asserts the pure model's zero initialization.
- Kill rewards are GROUND Mutation Shards: `full_cycle` checks the drop delta
  on `MutationShardModel.dropped_total` / `pending_xp()` / `drops` (12 drops,
  exactly the kills' XP), that `collected_total`, `total_owed()` (COLLECTED,
  ungranted XP) and the RunState XP/level do not move before collection, the
  ledger invariant (`is_conserved()`), and that a replayed `defeated` signal
  drops no second Shard.
- The Cistern trial is never fought in `lifecycle`: before the first descent
  its private recipe copy gets invalid data, so the GENUINE pipeline captures
  the surface's spawning flag on arrival, aborts without reward and restores
  it. (Forcing `phase = COMPLETE` would skip that capture; the post-clear
  pressure would then restore the default `false` and block the surface ring
  with `spawning_disabled`.) The section asserts the abort, that the return restores
  ordinary spawning with an empty ring permission, and then still runs travel
  with a live ring and RESULT mid-batch.
- `to_warning()` (main and visual suites) waits a bounded, deterministic
  number of stepped frames derived from the shipped rules: 30 + (1 +
  max_pending_retries) x ceil(pending_retry_seconds / step), about 810
  frames (13.5 s of stepped time) with the shipped 1 s / 12 retries. It
  returns as soon as the warning starts, stops early when the attempt lapsed
  or was cancelled, and prints a `DIAG ... snapshot=` line (permission, flow,
  spawning, the ring's `snapshot()`) only on failure. Beside the caravan
  wagon a first plan may legitimately fail (one slot without a safe point);
  the ring retries after its 1 s interval with a new gap angle, which a
  30-frame (0.5 s) wait would never reach. The wait changes no retry interval,
  clearance rule or reserved point.

`tests/regression/endless_runner_ring_load.gd` (headless stress, real process
and physics frames): a 24-Runner ring created AT the cap beside 216 chasing
actors, a full cap that defers without eviction or placement queries, and a
40-Runner ring beside 200 actors killed for real 8 per frame. Its `info:`
lines (frame times, admissions, queries, terrain steering counters) are
headless wall-clock data, NOT a frame rate, and never asserted.

`tests/visual/endless_runner_ring_visual.gd` (real arenas, fixed seeds, four
leases, profile stamp compared) renders the warning (frozen marks, the dashed
escape lane through the gap, the banner), the wave in progress (objective
line) and a revealed caravan refusing during a ring (label reason, no glyph,
plain toast) in en/de/pl at 640x480 and 1280x720 plus `en_XA` at 640x480,
then the caravan's live world glyph after the ring (keyboard E, PlayStation
Cross). It checks marks/lane on screen, banner/objective visible and
unclipped, notification regions clear of the reserved HUD space, a compact
side panel and no placeholder or bracketed prompt.

Load order: none of the three suites names `RunnerRingEncounter` (or, in the
main suite, `TimedEventController`) statically. Both use the `GameAudio`
autoload in their bodies, and a `SceneTree --script` entry point compiles every
class it names before the autoloads exist (the compile fails and the arena's
ring node is left without its script). The suites use literal phase/slot
values and verify them against the script loaded at runtime after the arena
composed; `composed()` also requires the ring node to carry the compiled
script and be bound in `arena.encounters` (membership by `is_same`, never the
typed `Array.has`), and guards every arena section before any member access.

Intentionally changed expectations in older suites (commented "ENDLESS RUNNER
RING"): Endless binds three authored encounters (`timed_survival.gd`,
`timed_survival_events.gd`); `arena_composition.gd`'s source scan also
refuses `caravan`, `runner_ring`, `runnerring` and `encirclement` in
`arena.gd`.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/endless_runner_ring.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/endless_runner_ring_load.gd
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/endless_runner_ring_visual.gd [-- --out=<folder>]
```

Expected summaries: `ENDLESS RUNNER RING checks=N failures=0 sections=12/12`,
`ENDLESS RUNNER RING LOAD checks=N failures=0 sections=3/3` and
`ENDLESS RUNNER RING VISUAL captures=23 requests=23 checks=N failures=0
sections=4/4` (headless: `captures=0`, the same checks). Counted by hand
from the source: main suite 223 checks (including the lifecycle checks behind
the REQUIRED steps), visual 123 checks (including the caravan placement
check). The visual suite prints one `info: <scene> ring accepted after N stepped frames`
line per scene; `DIAG` lines appear only on a failure.

## Victory results music

The victory result screen plays the original loop "Dawn Over the Dunes"
(`&"victory_results"`, `SoundBank` VICTORY RESULTS THEME): one stream with a
3-bar intro (158,400 frames, 7.184 s, opening with the old victory stinger's
motif) and a 12-bar loop (633,600 frames, 28.735 s; `loop_begin` = 158,400,
`loop_end` = 792,000). The Arena requests it once, at the accepted victory
RESULT (`Arena._show_result`), on the Music bus; it no longer fires the
`victory` SFX stinger (the entry stays callable). Defeat audio is unchanged.

`tests/audio/victory_music.gd` (headless, no gameplay scene; audio and profile
files compared by SHA-256) checks the PCM natively in seven sections, each
with a minimum check count (`SECTION INCOMPLETE` fails visibly): `catalog`
(appended after the older cues, only the Necropolis cues follow, older prefetch order unchanged), `lengths` (exact frames,
whole bars, 5-8 s intro / 24-32 s loop, older cues unchanged), `pcm`
(finite, peak exactly 0.5, no 16-bit clipping, no DC, no dropout, the loop
quieter than the fanfare, one shared gain), `seam` (only the shared
turnaround's events cross a segment end, identical for intro and loop; the
intro's last 256 samples equal the loop's; the junction is an ordinary
sample step; wrap-around folds exactly the unrolled tails), `motif` (D4 F#4
A4 -> held D5 on steps 0-3; the `victory` SFX recipe unchanged and still
rendering), `stream` (`make_stream` with and without a loop begin) and
`runtime` (GameAudio's prefetched stream equals the render byte for byte;
older cached cues still loop from 0). The `runtime` section waits (bounded,
240 s) for the background prefetch, which renders this cue LAST.

`tests/regression/victory_music.gd` (headless, real arenas, all four
persistence leases, the real input/locale/audio/progress files compared by
SHA-256) checks the playback contract in eight sections (`constants`,
`ready`, `timed_victory`, `rapid`, `pending_render`, `negatives`, `defeat`,
`teardown`; minimum check counts as above): a genuine Timed run where 5:00
alone, the finale kill (SECURED), the shard sweep, the finale chest and its
choices start NO results music and the automatic RESULT starts the intro
exactly once (no stinger, no delayed start, not ducked, Music bus, playback
advancing over the paused tree); repeated `_show_result` calls, EN/DE/PL
switches and a resize keep the same playback (same generation, no new
start); live Music 0 / Music level / SFX 0 / Master mute; Restart from the
result screen, result -> Title -> new run, and a result accepted in the same
frame as a scene change never resurrect the cue; two private `GameAudio`
instances (test-only, their own prefetch disabled) prove that a pending
victory render made stale by another cue, or released by the owner's token
(`stop_music_if_current`, the Arena's teardown path), completes cached and
silent, and that an old token never stops newer music; an Endless scheduled
boss kill and an optional Thirsting Saint kill start nothing; the defeat
stinger, the 1.35 s / 1.6 s game-over hand-over and its cue are unchanged.
No production class is named statically (runtime constants are verified
after real composition). The "playback advances while paused" check relies
on the Dummy audio driver mixing, as it does headless.

`tests/audio/victory_music_audition.gd` is a LISTENING fixture, not a test:
it writes `dawn_over_the_dunes_preview.wav` (intro + two loops, so the loop
seam is heard once; `-- --loops=1..4`) and `dawn_over_the_dunes_seam.wav`
(the last 3 s of the loop followed by its first 3 s) as 16-bit mono
22,050 Hz WAV into the git-ignored `tests/output/victory_music/` (or
`-- --out=<folder>`), with a `.gdignore` so the editor never imports them.
Never commit the generated WAVs.

No older suite asserted the victory stinger or victory-result music, so no
older expectation changes. `audio_recipes.gd` and `scythe_saint_audio.gd` are
untouched (they render the Saint and SFX only).

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/victory_music.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/victory_music.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/victory_music_audition.gd [-- --loops=2 --out=<folder>]
```

Expected summaries: `VICTORY MUSIC PCM checks=N failures=0` (minimum 47
section checks plus 2 persistence checks), `VICTORY MUSIC checks=N
failures=0` (minimum 81 section checks plus 4 persistence checks) and
`VICTORY MUSIC AUDITION files=2 failed=0`. Counts are hand-counted from the
source.

## Character Skill Audio

Original SoundBank cues for the six character skills and Bleeding Edge
(`blood_path_rush`, `powder_mark_set`, `powder_blast`, `shrapnel_scatter`,
`shrapnel_sting`, `bleed_rend`, `bleed_rend_inherited`, `steady_ready`,
`steady_shot`, `harvest_charge`, `harvest_swing`). They follow SUCCESSFUL
gameplay events only, routed by the pure run-owned router
`scripts/audio/character_skill_audio.gd` (owned by the `CombatController`;
the effect models only emit signals) or played by the Player for the
weapon-role replacements and readiness. Bleed ticks are silent. Decorative
cues use `steal_pool = false` (they never evict a voice).

`tests/audio/character_skill_audio.gd` (headless, no gameplay scene, all four
leases, real files compared by SHA-256) has five sections with minimum check
counts: `catalog` (IDs, router constants, decorative priority/steal/group
rules, the bleed group's <= 2 voices / >= 0.1 s, inherited >= 4 dB quieter,
weapon-role cues keep the replaced sound's group/limits/priority and are at
most 3 dB louder, the retired `bleed_tick` recipe unchanged), `pcm` (per cue:
deterministic render, exact frames, finite, peak exactly 0.8, no 16-bit
clipping, silent first/last sample and tail, ramped first millisecond,
adjacent-sample jumps <= 1.2 overall and <= 0.5 in the first 2 ms, small DC,
<= 0.6 s, mix peak <= an -8 dB one-shot; one `info: pcm` line per cue),
`router` (per-frame and per-trigger bundling, bounded trigger ring, flow gate
for PAUSED/RESULT/secured, same-frame UPGRADE accepted, attempted vs started,
`clear()`), `pool` (a private test-only GameAudio with its music prefetch
disabled: group interval and voice limits, a full pool refuses decorative cues
without evicting anything, weapon/UI/warning requests are admitted on a pool
saturated by decorative + enemy voices and take only priority-0 voices,
weapon-role cues steal inside their weapon group, `stop_gameplay_sfx` cuts the
new cues but not a UI blip, every voice on the SFX bus) and `runtime` (the
real GameAudio cached every new cue byte for byte).

`tests/regression/character_skill_audio.gd` (headless, real arenas, all four
leases, real files compared by SHA-256) separates attempted events (router
counters, Player counters) from started voices (`GameAudio.sfx_counts`) in
nine sections: `steady`, `powder`, `shrapnel`, `bleed`, `blood_path`,
`harvest`, `lifecycle` (pause/no backlog, result gate, secured-finale
cancellation, SFX 0 / Master mute with exact restoration, Restart frees the
old router, Title cut), `stress` and `teardown`. `stress` keeps CONSTANT living
crowds with the fixture as the sole crowd owner (the same isolation and
refill rules as `character_skill_expansion_load.gd`): overworld 300 (research
clamp) for each character and Cistern 240 (shipped cap) for the Reaper; it
prints `info: stress` lines (per-cue events/gated/bundled/requested/started,
GameAudio stat deltas, sampled group maxima) only for a VALID constant-crowd
measurement and `INVALID` otherwise.

`harvest` swings at the LEGAL cadence (the Player's own cooldown, never
forced, except one documented rapid miss). It counts Harvest stores and
`harvest_charge` starts separately, with a baseline per stage.
`skill_harvest_charge` is 1 voice, 0.3 s, non-stealing, so a re-charge is
expected to START only after max(interval, cue length) + 150 ms of real time.
A real store inside the interval must be STORED but throttled (exactly
`throttled` +1, `started` +0), and the next swing must still consume it. The
`info: harvest <stage> ...` lines print the store/start/refusal deltas.

`tests/audio/character_skill_audio_audition.gd` is a LISTENING fixture, not a
test: it writes ISOLATED one-shots (`one_shot_<id>.wav`) and references
(`reference_<id>.wav`) at their configured mix gains, five short deterministic
REPRESENTATIVE MIXES (`mix_steady_hot`, `mix_blood_dash_bleed`,
`mix_harvest_swing`, `mix_shards_shotgun`, `mix_clustered_marks_blasts`; the
GameAudio group rules applied offline) and `manifest.json` (file, kind, IDs,
gains, pitches, duration, frames, peak, events and results) into the
git-ignored `tests/output/character_skill_audio/` or `-- --out=<absolute
folder>`, with a `.gdignore`. Never commit the generated WAVs. Numeric checks
are not a listening approval.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/character_skill_audio.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/character_skill_audio.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/character_skill_audio_audition.gd -- --out=<absolute folder>
```

Expected summaries: `CHARACTER SKILL AUDIO PCM checks=N failures=0
sections=5/5` (283 section checks expected: catalog 72, pcm 143, router 26,
pool 31, runtime 11; enforced minimums 60/143/24/31/11; plus 1 persistence
check),
`CHARACTER SKILL AUDIO checks=N failures=0 sections=9/9` (minimum 225 checks:
steady 18, powder 20, shrapnel 14, bleed 25, blood_path 18, harvest 20,
lifecycle 28, stress 81, teardown 1) and `CHARACTER SKILL AUDIO AUDITION
files=22 failed=0`. Counts are hand-counted from the source.
