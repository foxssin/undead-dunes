# Undead Dunes

A **Bullet Heaven** (survivor-like) game made as a university team project in Godot 4. You fight waves of desert zombies on an endless sand plain. The world is top-down 3D: the player and enemies are `CharacterBody3D` nodes on the X/Z plane, viewed from a tilted camera.

- **Modes:** *Endless* with recurring boss events and every optional event, *Survive 5 Min* (Timed Survival), and *Survive 15 Min* (see [Survive 15 Min](#survive-15-min)). The five-minute Timed Survival has its own authored timeline instead of the Endless optional events (no Cistern/quicksand, no oasis, no Insight sites or Insight (Dune Sight) upgrades, no Forgotten Shelter, no optional summon): a Runner ring at 1:30, an optional Cursed Obelisk at 2:30, a Carrion Vulture wave at 3:45 and the Dune Abomination finale at 5:00. Only the genuine finale kill wins (never the timer alone); it secures the victory and lets you open the finale reward chest before the result. See [Timed Survival events and finale](#timed-survival-events-and-finale). Its ordinary spawn stages, income and mixture advance on a director pacing clock at twice the active time: 60 s of Survival spawns like 120 s of Endless, from the same initial rate. Enemy health, elites, XP and the run clock keep real time. One `RunModePolicy` (`scripts/run/run_mode_policy.gd`) holds these rules.
- **Characters**, in menu order: Gunslinger (Pistol), Scattergunner (Shotgun), Desert Reaper (Scythe).
- **Input and language:** keyboard/mouse and PC gamepads (Xbox, PlayStation, Nintendo, Steam-style or generic button prompts), rebindable controls, and English, German and Polish text catalogs built on language-neutral message keys, prepared for more languages. See [Controllers and input](#controllers-and-input) and [Localization](#localization).
- **Health and infection (two separate dimensions):** every character starts a run at full health (Gunslinger **100**, Desert Reaper **110**, Scattergunner **120**, more with the Vitality skill; no regeneration). Each enemy attack has an explicit profile: HP damage (Walker 25, Runner double claw 20 per combo, Tank 45, Scarab 15, flesh throw / Bloated spit / death poison 15, Jackal charge 35, Demi-mutated Reaper lunge 35, Vulture dive / Scorpion eruption 30, boss attacks 30..40) and whether it **infects** (zombie flesh and poison do; Scarabs, Jackals, Vultures, Scorpions and boss attacks do not). Plain body contact never hurts: only a real attack does. The first infecting hit starts a 30 s countdown. Each later infection in the same run starts 3 s shorter, down to 5 s. Another infecting hit while infected removes 5 s; non-infecting hits only cost health. Every accepted hit gives 2 s of immunity (for health and infection together). You can carry **1 Cure**: a carried Cure is used automatically by the hit that would START an infection (the hit's health damage still applies) and is never used by a hit that kills. Picking one up while infected heals the infection at once (never health). The run is lost when health reaches 0 or the countdown runs out. **Bandage kits** (2 % of eligible ordinary kills, +25 health on pickup, left lying at full health) and the oasis card **Mend Wounds** (+25, offered only when wounded) restore health. Enemy health and all player damage use a x100 unit (a Walker has 100 health, a Pistol shot deals 100).
- **Progression:** every kill drops its XP as a small **Mutation Shard** where the enemy fell; walk within 1.75 m and it flies into you (no button). A rare **Resonance Gland** drop widens that to 7 m for 30 seconds and also pulls usable Cures and other glands to you. See [Mutation Shards](#mutation-shards) and [Resonance Gland](#resonance-gland). Each level up offers a choice of up to 3 upgrade cards. A run builds at most **five** skills; once they are maxed the HUD shows `MAX LEVEL` and further level-ups offer the endless *Dune Mastery* reward.
- **Quicksand and Sunken Cistern:** after 90 s on the surface, a quicksand portal appears. Stand in its ring to sink into a closed cistern room. The Return is sealed until you clear a 3-wave trial. Clearing it once per run leaves a **reward chest** with one bonus level (a real upgrade choice), a Cure, **100 Coins and 2 Skill Points** for the run's character (paid once, when you open it). More Cure slots, a packed starting Cure, Insight and level-up rerolls are permanent **Shared Skills** (see below and [Shared progression](docs/ARCHITECTURE.md#shared-progression)).
- **Reward chests:** boss victories, the cistern trial and the Timed Survival obelisk guardians leave a collectible chest (the Memory Cache placeholder model in amber) near where they were won. Open it with **Interact** (E / A / Cross, rebindable) within 2.6 m; walking over it never collects it. See [Reward chests](#reward-chests).
- **Also in the game:** rescue carriers (a marked Tank that always drops a Cure if you are infected with none in hand), rare oases offering three random rewards from a pool of twelve (see [Oasis reward pool](#oasis-reward-pool)), elites, and the Bloated Zombie's infectious death puddles.
- **Endless Runner ring:** from 3:00 on the first map's surface, a seeded 15 % chance every 30 active seconds announces a ring of 24/32/40 Runners (1.5 s warning, one escape gap, 120 s cooldown after it ends). See [Endless recurring Runner ring](#endless-recurring-runner-ring).
- **Combat and Identity:** two specialist enemies on the desert surface, the **Carrion Vulture** (untouchable in the air, dives onto a marked circle, then is stuck on the ground) and the **Burrowing Scorpion** (digs in, travels under a visible sand trace, erupts under a marked circle). Also the optional **Abandoned Caravan** (formerly the Forgotten Shelter), a rare wrecked wagon with a short identity route: a Human defends the lantern circle, a mutated survivor follows a blood trail into an ambush; success leaves a reward chest. See [Combat and Identity](#combat-and-identity).
- **Meta progression (local, offline):** achievements and a Progress screen (Title and Pause) backed by one versioned local profile. Unlock rules for characters and starting worlds exist; every shipped character and the Desert Dunes stay available, and the second world, the **Necropolis**, unlocks with "The Hunter Becomes the Hunted" (see [Menu flow and starting worlds](#menu-flow-and-starting-worlds)). Runs earn global **Coins** (golden pickups some kills drop, collected by walking over them, plus the Coins in boss and Cistern reward chests) and per-character **Skill Points** (shown in Character Select, the Loadout dialog, the result and the Progress screen); Skill Points are spent in each character's small **Skill Tree** (Character Select: permanent weapon damage, walking speed and Mutation Shard collection radius, plus the character's two Ultimates; free full respec between runs); Coins are kept for a later shop. See [Meta progression](#meta-progression), [Meta economy](docs/ARCHITECTURE.md#meta-economy) and [Skill trees](docs/ARCHITECTURE.md#skill-trees).
- **Unlockable Ultimates (prototype):** each character has two Ultimates, chosen (or **No Ultimate**, the default) in character selection before a run and fixed for that run. Both are bought in that character's Skill Tree (6 and 8 Skill Points after rank 1 of Weapon Damage / Walking Speed); Ultimates a profile already owned before the trees (recorded grants, migrated rights, or a first option earned by a boss victory under the retired boss-victory rule) are kept for free and never refunded. Activate with **Q** / right stick press (rebindable) when the HUD shows READY. All numbers are prototype starting values. See [Unlockable Ultimates](#unlockable-ultimates).

## Contents

[Setup](#setup) · [Controls](#controls) · [Controllers and input](#controllers-and-input) · [Localization](#localization) · [Menu flow and starting worlds](#menu-flow-and-starting-worlds) · [Project layout](#project-layout) · [Edit the Sunken Cistern](#edit-the-sunken-cistern) · [Change actor looks (models and sprites)](#change-actor-looks-models-and-sprites) · [Add or edit a character](#add-or-edit-a-character) · [Weapons and abilities](#weapons-and-abilities) · [Upgrades](#upgrades) · [Enemies](#enemies) · [Combat and Identity](#combat-and-identity) · [Unlockable Ultimates](#unlockable-ultimates) · [Meta progression](#meta-progression) · [Steam build (optional)](#steam-build-optional) · [Debug arena](#debug-arena) · [Audio](#audio) · [Windows export](#windows-export) · [Git and team practice](#git-and-team-practice) · [Current limitations](#current-limitations)

## Setup

1. `git clone https://github.com/foxssin/coil-project-team-10.git`
2. Install **Godot 4.8-stable, the standard build (GDScript, not .NET)**; the targeted build is `4.8.stable.official.6b1d9928d`. `project.godot` declares the `4.8` feature, so don't open the project with 4.7 or older any more: those editors would warn about the newer version, and files saved by 4.8 must never be reopened in 4.7. The engine migration itself is summarized at the top of [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).
   - **Fullscreen shortcut:** Godot 4.8 adds a built-in window shortcut that toggles fullscreen (Alt+Enter). The project switches it off (`display/window/size/enable_toggle_fullscreen_shortcut=false`), so keyboard behaviour stays as on 4.7.2. No input action is added, removed or rebound for it.
3. In the Project Manager, choose **Import** and pick `project.godot`. The first import takes a while. Wait until the progress bar at the bottom finishes before running anything.
4. Press **F5** to run the main scene, [`scenes/ui/menus/startup_intro.tscn`](scenes/ui/menus/startup_intro.tscn): a two-second signet on black (skippable with any key, mouse click or controller button), then [`scenes/ui/menus/title_screen.tscn`](scenes/ui/menus/title_screen.tscn). It plays once per launch; returning to the Title never replays it.

Notes:
- **Rendering:** the project uses the default Forward+ renderer (Direct3D 12 on Windows) and Jolt Physics, which is built into Godot. No extra install is needed. If your GPU has trouble, try starting with `--rendering-method gl_compatibility` on the command line. That has worked locally as a fallback and doesn't change the project. Don't commit a renderer change to `project.godot` without agreeing on it with the team.
- **Aseprite Wizard** (`addons/AsepriteWizard`, v9.8.0) is bundled and enabled. It is an optional pipeline for editing assets. You only need the Aseprite executable (set its path in the plugin settings) when you import or export `.aseprite` files. Running the game doesn't need it.

Terminal examples below assume the Godot executable is available as `godot` on your PATH. Otherwise use its full path; in PowerShell, put `&` before a quoted executable path. Run commands from the repository root.

## Controls

Default bindings. Labels on the controller follow the active prompt family (the table shows Xbox / PlayStation names).

| Action | Keyboard and mouse | Controller |
|---|---|---|
| Move | WASD (rebindable) or arrow keys | Left stick or D-pad |
| Aim | Mouse (crosshair cursor) | Right stick (keeps the last direction when released) |
| Attack | **Hold** left mouse button (rebindable) | **Hold** right trigger RT / R2 (rebindable) |
| Sand Step dash | Space (rebindable). Desert Reaper with *Sand Step* only | Left trigger LT / L2 (rebindable) |
| Ultimate (only with an equipped Ultimate and a full charge) | Q (rebindable) | Right stick press RS / R3 (rebindable) |
| Examine (Insight discovery, Abandoned Caravan, its trail marks) | E within 3 m of a revealed site (rebindable) | A / Cross (rebindable) |
| Open a reward chest | E within 2.6 m (same Interact binding) | A / Cross (same Interact binding) |
| Pause (Continue / Options / Progress / Restart / Title) | Esc | Menu / Options (Start); the prompt shows the button's icon |
| Menus | Mouse, or arrows + Enter; Esc = Back | D-pad or left stick, A / Cross = confirm, B / Circle = back |

Holding the aim stick never attacks on its own. Upgrade, oasis and mutation choices are mandatory (no Back); the Insight discovery and Abandoned Caravan cards treat Back as **Leave**. Options, Controls and Progress are reachable from the title screen and from the pause menu; Back closes only the screen on top, and a paused run stays paused.

Input actions (`move_*`, `shoot`, `dash`, `interact`, `ultimate`, `pause`, `aim_*`) are defined in [`project.godot`](project.godot) under *Project Settings → Input Map*. The first keyboard/mouse event and the first joypad event of a rebindable action are its defaults; further events (arrow keys, D-pad) are fixed fallbacks.

## Controllers and input

**Owner:** the [`GameInput`](scripts/input/input_service.gd) autoload. It is narrowly scoped to input presentation and preferences: it owns no run state and no game flow. [`InputSettings`](scripts/input/input_settings.gd) holds the validated preferences, [`PromptCatalog`](scripts/input/prompt_catalog.gd) names and draws buttons per family, [`PromptGlyph`](scripts/ui/prompt_glyph.gd) and [`PromptBar`](scripts/ui/prompt_bar.gd) display them, and the [Controls menu](scripts/ui/menus/controls_menu.gd) edits everything.

**Device mode (explicit state machine).** `KEYBOARD_MOUSE`, `CONTROLLER` and `CONTROLLER_LOST`. A controller button press, or a stick/trigger beyond half travel, selects the controller; a key press, a mouse click or a long mouse movement selects keyboard/mouse. Analog noise below the threshold never switches anything, so drifting sticks cannot make prompts flicker. A mouse movement within 0.6 s of controller input keeps controller prompts. This covers mixed use such as a Steam trackpad acting as a mouse.

**One active controller.** In controller mode every joypad event in the InputMap, including the built-in `ui_*` menu actions, belongs to the active controller only. A second connected controller cannot move the player or press menu buttons twice. Its first meaningful press makes it the active controller, and that one press is consumed. Device IDs are never hard-coded to 0. Keyboard and mouse always keep working.

**Aiming.** The last meaningful *aiming* input decides: mouse movement uses the original mouse ray; the right stick is mapped through the camera onto the ground plane (stick up = away from the camera). When the stick rests, the last direction is kept; before any stick input, the player attacks in the movement direction. A small ground arrow shows the stick direction, and the mouse cursor hides while the stick aims.

**Held buttons.** When any menu returns to play, Attack, Dash, Interact and Ultimate are ignored until they have been released once. The button that closed a menu therefore cannot fire, dash or reopen a site. Menus themselves wait until Confirm/Attack is released before accepting a choice.

**Controller disconnected.** If the active controller disconnects during play, the run enters the normal pause menu at once. Infection, boss phases and timers are frozen, and the menu says what happened. If an upgrade, oasis, mutation, discovery or travel screen is open, it is not replaced; the pause happens the moment play would resume without a controller. Result screens are never replaced. Reconnecting never resumes automatically: choose *Continue* with the controller, the keyboard or the mouse.

**Options › Controls** (applied live, saved when the menu closes):
- *Button prompts*: Automatic, Xbox, PlayStation, Nintendo, Steam, Generic.
- *Menu confirm button*: bottom face button (default: Xbox A, PlayStation Cross, Nintendo B) or right face button (Nintendo A, Circle). Back uses the other one. The prompts follow the choice automatically.
- *Rumble*: Enabled (default) or Disabled. While it is Enabled, a *Rumble intensity* row appears below it: Low, Medium, High (default) or Maximum. Disabling hides that row, stops any vibration at once and remembers the intensity for when you enable it again. Rumble plays only on the active controller (hits, cure saves) and stops under every menu. Changing the setting with a controller plays a short preview.
- *Bindings*: one keyboard/mouse slot for Move up/down/left/right, Attack, Sand Step, Interact and Ultimate; one controller slot for Attack, Sand Step, Interact and Ultimate. Select a slot, then press the new input. **Ultimate and older saved bindings:** if your saved file (from before the Ultimate action existed) already uses Q or the right stick press for another action, that binding is kept and the Ultimate slot starts *Unbound* in that column until you bind it (Ultimate is the only action that may be unbound; binding it never leaves another action without an input, and a change that would do so is refused). Escape cancels a keyboard capture; the controller's pause button (Menu, Options, +, Start) or Escape cancels a controller capture, and the capture also gives up after 6 s. While listening, the hint bar shows the real cancel buttons. Taking an input used by another action **swaps** the two. Reserved, never rebindable: Escape, Start/Menu, the Guide button, the D-pad, both sticks and all menu navigation. *Reset to defaults* restores everything.

Every row works with the mouse, the keyboard (arrows, Enter, Esc) and a controller (D-pad or left stick, confirm/back). Left/Right cycles a dropdown without opening it. The menu also works while a run is paused and never resumes it.

Stick deadzones (movement 0.20, aim 0.25, radial) and aim smoothing (off) are internal defaults with no menu row. They are still validated and kept in the settings file, and *Reset to defaults* restores them.

**Delete Savegame** (red, at the bottom of the Controls page, opened from the Title only; never from the Pause menu): after two confirmations it permanently deletes the local progress on this computer (records, unlocked characters and worlds, Coins, Skill Points, skill trees and loadouts, Ultimates, local achievements and statistics) and the game starts fresh at once. Settings (controls, audio, language) are kept, and achievements on a gaming platform are not touched. Details: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md#delete-savegame).

Preferences live in `user://input_settings.cfg` (versioned; every value is type- and range-checked; a broken file falls back to defaults per entry). This file is separate from audio, language and any run data. **Format version 2** stores `rumble_enabled` and `rumble_intensity` (`low`, `medium`, `high`, `maximum` = strength factors 0.25, 0.50, 0.75, 1.00; players only see the names). A version 1 file is migrated when loaded: `rumble` 0 (or less) becomes Disabled with High remembered; a positive value becomes Enabled with the nearest level, where an exact midpoint (0.375, 0.625, 0.875) picks the stronger level, so the old default 0.7 becomes High. An invalid or missing value falls back to Enabled + High; every other preference and binding is kept. The file is rewritten as version 2 the next time the Controls menu closes. A file from a newer version is ignored (defaults).

**Automatic prompt detection: limits.** Godot only reports a controller name, a GUID and sometimes vendor/product IDs, so *Automatic* is a best-effort guess. **Steam Input usually presents a virtual Xbox controller**, so under Steam a PlayStation or Nintendo pad may show Xbox labels; pick the family manually in Controls. The *Steam* family is an explicit art choice (A/B/X/Y with L1/R1/L2/R2). It is chosen automatically only when the device name says "Steam Deck" or "Steam Controller"; it does not read Steam Input action origins, and no Steam SDK is used. Unknown controllers use the *Generic* family (positional symbols).

**Button prompt glyphs.** Glyphs are drawn in code, so no image files are needed. Text on a glyph is centred from the measured outline of the actual font (with a font-metrics fallback), identically for every family. The Xbox **Menu** button and the PlayStation **Options** button are drawn as simple vector versions of their real icons (a round button with three lines; a slanted DualSense capsule with three lines) wherever the pause button appears: the pause prompt bar, the Controls *Pause / back* row and the rebinding cancel hints. Their tooltips use a localized name ("Menu button"), and sentences still read "[Menu]" / "[Options]". Other system buttons keep their text labels.

**Keyboard key names.** Key glyphs follow the player's layout (AZERTY shows Z for the physical W position, German shows Ö), via [`KeyLabelResolver`](scripts/input/key_label_resolver.gd). Special keys (Space, Escape, Enter, Tab, arrows, modifiers, F-keys, keypad) always use their stable names and never ask the OS. For printable keys the OS's *typed character* is checked against the layout's own key code: a result that is only a dead-key composition (a pending `^` turning A into "Â" or D into "AsciiCircum") is rejected in favour of the last trustworthy name of that key on the same layout, or the layout key code. Genuine accent and punctuation keys (`^`, `´`, Ö, Ä) and non-Latin layouts keep their own names. Physical bindings are never changed by naming.

**Live glyphs in the world and the HUD.** Actionable hints draw the real button instead of "[Cross]" text: Insight sites, reward chests, the Abandoned Caravan and its trail marks use a world-space prompt (`WorldPrompt`: interact glyph + verb, with the name label above it), and the HUD's "Sand Step {input:dash}: READY" line is a [`PromptLine`](scripts/ui/prompt_line.gd) that draws the live dash glyph (Space, L2, LT, or a remapped input) in the translator's word order. **HUD toasts with an input placeholder** (the Abandoned Caravan's "Approach and press {input:interact}." notice, the Insight reveal notice) are drawn by a wrapping [`PromptFlow`](scripts/ui/prompt_flow.gd): words plus the LIVE glyph (E, PlayStation Cross, Xbox A, Nintendo/Generic, remaps); a device, family, remap or language change updates the visible toast without restarting its timer. Other toasts stay plain labels. Bracketed names such as "[Cross]" remain only in explanatory plain-text sentences (upgrade descriptions, the pause notice and Controls status lines), never as the actionable prompt itself.

**Add a controller family:** add a `FAMILY_*` constant to `InputSettings.FAMILIES`, a label table to `PromptCatalog.PAD_BUTTONS`/`TRIGGERS`, a detection rule in `PromptCatalog.detect_family()` and a name in `ControlsMenu.FAMILY_NAMES`. For a button that should show an icon, add a `PromptCatalog.SYSTEM_SYMBOLS` entry, a `SYSTEM_DESCRIPTIONS` name (in every catalog with `msgctxt "input"`) and a drawing branch in `PromptGlyph._draw_system_symbol()`.

**Add a gameplay action:** add it to the Input Map with its keyboard event first and its controller event next. Read it through `GameInput.gameplay_pressed()` / `gameplay_just_pressed()` so held-button suppression applies. To make it rebindable, append it to `InputSettings.KEY_REBINDABLE` / `PAD_REBINDABLE` and to `ControlsMenu.ACTION_NAMES`, and add the name to the catalog. Use `{input:action_name}` in any translatable text to show its live button.

## Localization

**Pipeline.** Godot's own translation system with gettext PO catalogs, no external packages or network services. Code, scenes and data name every player-visible text by a stable, language-neutral **message key** (`title.start_game`, `options.music`, `input.space`, `debug.reply.spawn_rate`), never by its English wording. [`localization/en.po`](localization/en.po) is the authoritative **English catalog**: its `msgstr` is the English text of each key. [`de.po`](localization/de.po) and [`pl.po`](localization/pl.po) translate exactly the same keys with the same `msgctxt` values (1904 entries each today). PO files are loaded directly by Godot, with no import step, and are registered in *Project Settings → Localization → Translations*. English is the fallback, so a key missing from another catalog shows its English text, never an empty string.

**Language choice.** Options > Language offers English, Deutsch and Polski, plus Automatic (system language). English is the default for fresh settings; existing saved preferences are preserved. German and Polish are complete initial translations for native proofreading. Planned languages remain visible as disabled **TODO** rows; controller cycling skips them. Choices apply live and persist in the existing versioned `user://locale_settings.cfg`, separate from input, audio and run state. The [`GameLocale`](scripts/localization/locale_service.gd) autoload owns this preference. Frozen upgrade/discovery/oasis offers are never rerolled by a language switch.

**Writing translatable code** ([`LocText`](scripts/localization/loc_text.gd)):
- Static text in a `.tscn` (`text`, `tooltip_text`): write the key, for example `text = "title.options"`. Godot's automatic Control translation shows its text and refreshes it on a live language change.
- Immediate text: `LocText.tr_format("upgrade_menu.level_level_reached", {"level": 4})`, `LocText.translate("title.options")` or `tr("title.options")` on a node.
- Text a model stores and a menu draws later: `LocText.msg("insight.plus_xp_xp_once_in", {"xp": 12})`, rendered with `LocText.render()` at every draw, so a frozen offer follows a language switch without a reroll.
- A literal translated later elsewhere: `LocText.mark("world.slam_incoming_leave_marked_circles")`.
- Numbers: `LocText.number()` / `LocText.format_number()` give the decimal comma and digit grouping of German and Polish.
- `LocText.source(key)` returns the English text of a key; `LocText.is_key(text)` tells a key from any other text.
- Placeholders are **named** (`{level}`). Translators may move them but must keep them. `{input:dash}` inserts the live button prompt, and `{{` / `}}` are literal braces. Formatting is one safe pass: inserted values are never re-parsed. Never glue sentence fragments: write one complete sentence per case (see the result screen messages). Avoid plurals by phrasing (`Upgrades left to offer: {count}`); if a language needs plural forms later, PO plural entries with `tr_n` are supported by Godot.
- Contexts (`msgctxt`): every `input.*` key (button and key names) uses `"input"`; the rumble levels use `"rumble"`, the compact skill-node labels `"compact skill node"` and the language's own name `"language name"`. Pass the same context when translating, for example `LocText.translate(key, LocText.INPUT_CONTEXT)`.
- Data resources in `data/**/*.tres` (`display_name`, `description`, `card_title`, `style_text`, `flavor`, `locked_hint`, encounter texts, ...) store keys that are translated at display. Resources are never modified at runtime.
- **Debug Arena:** its labels, lists, status lines and command replies are `debug.*` keys shown through `DebugFixtureOptions.text(key, args)`, which translates the key and then fills its printf placeholders (`%s`, `%d`, `%.2f`, `%%` for a literal percent sign) **in order**. Translators must keep these tokens and their order. Three cure buttons use dynamically built keys (`"debug.ui.drop_cure_" + source` for `normal`, `boss` and `rescue`).
- **Not translated:** stable IDs, stat keys, save/config keys, node names and paths, enum names, input action names, recipe IDs, reason codes, SDK and storefront names, chord names, separators and symbols, developer logs, the cistern `configuration_error` and other developer diagnostics.

**Legacy English aliases (in memory only).** Before the key migration the English text itself was the msgid. Some text still arrives in English: engine key names such as `Space`, translated in the `"input"` context; descriptors frozen before the migration; and `Node.tr()` calls in older test suites. [`source_catalog.gd`](scripts/localization/source_catalog.gd) therefore registers, in memory only, the English text of every key as an extra message with the same context and the same translation, on every loaded catalog. Nothing is written to disk, no PO file repeats a translation, and existing messages are never overwritten. New code must always use keys and never rely on an alias. Because raw `Translation.get_message_list()` also lists the aliases, tools that enumerate keys parse the PO files or use `LocText.is_key()`.

**Add or change a text:**
1. Choose a key `<area>.<name>` (lower case, digits and `_`, at least one dot), for example `options.music`. A key is a permanent id: never reuse it for a different meaning.
2. Add `msgid "<key>"` / `msgstr "<English text>"` to `en.po` (with the right `msgctxt`, if any), and the same entry with its translation to `de.po` and `pl.po`. Keep every `{placeholder}` and printf token.
3. Use the key in code, scene or data. Never write English text in a UI call, a scene text or a data text field.
4. To change English wording, edit only the `msgstr` in `en.po`; the key and the code stay as they are. Then review the German and Polish texts for the same meaning.
5. Run the text guard (below).

**Add a language** (no script edits):
1. Copy `localization/en.po` to `localization/<locale>.po`, for example `fr.po`. Set `"Language: fr\n"` and a suitable `Plural-Forms` in the header. Keep every `msgid` and `msgctxt` unchanged.
2. Translate every `msgstr`, keeping every `{placeholder}` and printf token in order. Translate `msgctxt "language name"` / `msgid "language.native_name"` into the language's own name (`Français`); this is what the language list shows.
3. Add the file to *Project Settings → Localization → Translations*. The planned row in `localization/languages.json` becomes selectable (a locale without a row is appended). An untranslated entry falls back to English. The Windows export preset already includes every `localization/*.po`.
4. Number formats: the decimal-comma and digit-grouping lists at the top of `LocText` already cover most European languages; check that the new language is listed correctly.
5. Add the locale to `LOCALES` and to the number-format oracle in `tests/validation/text_catalog.gd`, then run the guard.
6. Check layouts in the game, especially at 640×480. A new script, for example CJK or Arabic, may need a font with those glyphs. Godot falls back to installed system fonts where it can; otherwise assign a font with the needed coverage to the UI theme. Coverage for every script and system is **not** guaranteed.
7. CSV catalogs also work in Godot (one `keys` column plus locale columns, imported as `.translation`), but the shipped baseline is PO.

**Text guard.** [`tests/validation/text_catalog.gd`](tests/validation/text_catalog.gd) reads the PO files itself (never the in-memory aliases) and fails on: PO syntax errors, msgids that are not neutral keys, key or context differences between catalogs, empty messages, named-placeholder or printf differences, raw keys used as translations, lost key coverage, Debug Arena terms that drift from the main catalog wording, literal English or unknown keys in UI calls, scene texts and data text fields, and wrong text on the live title screen and Options menu in English, German and Polish (Debug Arena texts and input prompt names included). It writes no settings. Run it from the project root:
```
godot --headless --path . --audio-driver Dummy --script res://tests/validation/text_catalog.gd
```
It prints `TEXT CATALOG checks=N failures=M` and exits with 1 on any failure.

**Limitations.** The literal-English scan is a heuristic: it judges string literals that reach a known UI call, property or text field, and treats a capitalised word or two words as prose. It does not detect a single lower-case English word, text assembled over several lines or concatenated after the first literal, or English that is also a valid translation (for example `Options`, the PlayStation button name kept in German and Polish). The on-screen check covers the title screen and Options; other menus rely on the static scan and their own suites. Debug Arena printf placeholders are positional, so translators cannot reorder them, and `%.2f` values always use a decimal point.

**Developer pseudo locale.** `godot --path . -- --pseudo-locale` (debug builds only) builds an accented, bracketed and about 35 % longer copy of the English catalog in memory (`en_XA`). It reveals untranslated text, clipped layouts and broken placeholders. It is never listed for players and never saved.

## Menu flow and starting worlds

**Flow.** Title (choose the mode, then **Start Game**) → **Choose your world** → **Choose your survivor** (character, Loadout, Skill Tree) → Play. Back / Escape / B returns one screen: from the character selection to the world selection, from the world selection to the Title. The mode, the character, the Loadout choices and the confirmed world are kept while you go back and forth.

**Choose your world** ([`scenes/ui/menus/map_selection.tscn`](scenes/ui/menus/map_selection.tscn)) lists every registered starting world as a card. Moving the focus (arrows, D-pad, stick, Tab) shows a card's details without choosing it; Confirm (Enter / A / Cross, or a click on the card) chooses the focused world; the **Confirm** button does the same for the highlighted card. Only a world that can start right now can be confirmed:

| World | Card | Can be confirmed |
|---|---|---|
| Desert Dunes | Ready to play | yes (the default) |
| Necropolis | Locked, with its unlock hint; after "The Hunter Becomes the Hunted": Ready to play | yes once earned, in Endless, Survive 5 Min and Survive 15 Min |

**The Necropolis** is a closed twilight necropolis of 96 x 86 m: you start in the southern graveyard at (0, 20), two raised burial islands at x +-15 are ringed by two wide loops (the outer roads at x +-29, the central lane and the cross roads at z +-20) that meet in the open star plaza at (0, -20) with its sun and moon shrine. It uses the existing enemies (no sand-burrowing Scorpions), the regular boss schedule with its own regular boss, the Gravekeeper, and, in Survive 5 Min, its own timed events and the Gravekeeper finale. In both timed modes the Desert's Runner rings, Cursed Obelisks and Carrion flocks are replaced by the **Death March**: a ranked formation of Walkers sweeps straight past you from one side (at 1:30 and 3:45, and at 7:30 in Survive 15 Min). Standards, a bell, a banner naming the side and a glowing escape lane on the floor warn you first, so step into the lane. In Endless two optional sites may appear on the loops (one each per run, never at the same time, never during a boss): the **Cursed Sarcophagus** (open it to awaken a marked elite guardian; slay it for one reward chest) and the **Soul Altar** (free to inspect; pay 20 HP, never your last, for 45 seconds of +25 % damage or 25 % less damage taken). With the shared **Insight** skill (rank 1 or more), Endless also hides the optional quest of **the Forgotten King**: Insight reveals three royal tombs one at a time, at least 90 seconds apart (on the west loop, the east loop and the central yard; a gold beam, HUD line and edge arrow lead the way). Break each seal in person. After the third, the King's seal rises in the central yard. Press Interact twice to awaken a floating crowned ruler who fights to the Gravekeeper's theme. His Royal Judgement expands in rings around him, so step into the bright safe wedge. His Golden Seals converge on where you stood, so leave through the bright open path. Below half health both grow stronger. Defeating him fills one reward chest (one bonus level and one Cure). An ignored tomb fades and returns later without losing progress, and if the King cannot rise his seal simply waits for you again. In Survive 15 Min it keeps the 15-minute plan with both (Gravekeeper) midbosses, and its 15:00 finale is the regular Gravekeeper (escalated, stage 3) instead of the Desert's Gravebound Pursuer: slaying it wins the run and fills one finale chest, but it is never a hunter victory. It has no quicksand / Cistern, oasis, Desert Insight sites or Thirsting Saint, Abandoned Caravan, Endless Runner ring or Gravebound Pursuer. Small decor (candles, urns, bones, moss) varies per run; collision never does. The scene is [`scenes/areas/necropolis_area.tscn`](scenes/areas/necropolis_area.tscn): every prop on the floor has a same-named box under `Physics/Solids` that must match its footprint, or the game refuses the scene (see [Necropolis](docs/ARCHITECTURE.md#necropolis)).

The Sunken Cistern is reached by quicksand during a run and is never offered here. Confirming a refused world explains why and changes nothing. If the remembered world cannot be started (for example after the data changed), the screen highlights a playable world and says so; it never chooses it for you. The character selection shows the confirmed world as one read-only line ("World: Desert Dunes"); to change it, go Back.

Design, ownership and the extension contract: [Menu flow and starting-world selection](docs/ARCHITECTURE.md#menu-flow-and-starting-world-selection).

## Project layout

| Path | Contents |
|---|---|
| [`project.godot`](project.godot) | Engine settings, input map, translations, autoloads `RunSession`, `GameAudio`, `GameLocale` (language choice), `GameInput` (input devices, bindings, prompts) and `GameProgress` (local meta progression) |
| `localization/` | `en.po` (the English text of every message key; also the fallback), `de.po`, `pl.po` and `languages.json` (planned language rows); further `<locale>.po` files go here |
| [`export_presets.cfg`](export_presets.cfg) | Portable Windows Desktop export preset (see [Windows export](#windows-export)) |
| `scenes/` | `run/` ([`arena.tscn`](scenes/run/arena.tscn), one run), `ui/menus/` (title, character select, pause, game over, upgrade, options), `ui/progression/` (Progress screen), `ui/hud/`, `player/`, `enemies/` (base and variants), `combat/`, `areas/`, `debug/` |
| `scripts/` | All GDScript, grouped by responsibility. `run/` (Arena, RunFlow, run models, encounter contract), one folder per feature controller (`combat/`, `cures/` (incl. the ampoule pixel art), `shards/` (Mutation Shards), `resonance/` (Resonance Gland), `upgrades/`, `oasis/`, `boss/`, `insight/`, `areas/`), `challenges/` (authored encounters), `definitions/` (Resource classes `*Definition`, `*Rules`), `progression/` (meta progression: `profiles/`, `achievements/`, `unlocks/`), `ui/menus/`, `ui/progression/`, `ui/hud/`, `input/`, `localization/`, `audio/`, `platform/` (storefront seam, offline only), `debug/` and others |
| `data/` | Tuning resources (`.tres`): `characters/`, `weapons/`, `upgrades/`, `enemies/`, `bosses/`, `hazards/`, `maps/`, `areas/`, `blessings/`, `encounters/` (identity encounters such as the Forgotten Shelter), `run/`, `progression/` (catalog, `achievements/`, `unlocks/`) |
| `tests/` | Versioned test suites (never exported). See [`tests/README.md`](tests/README.md) |
| `docs/` | Versioned: [`ARCHITECTURE.md`](docs/ARCHITECTURE.md) only; every other file under `docs/` is a local working note and is not part of the repository |
| `assets/` | Tiles, shaders, UI crosshair; `environments/cistern/` holds the Sunken Cistern's floor texture, materials and environment (see [Edit the Sunken Cistern](#edit-the-sunken-cistern)) |
| `addons/AsepriteWizard/` | Third-party editor plugin (keep its LICENSE) |

[`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) explains each folder, who owns what in a run and how to add arenas, areas, encounters and modals; its [Meta progression folders](docs/ARCHITECTURE.md#meta-progression-folders) table and the [Meta progression](#meta-progression) section below cover profiles, achievements and unlocks.

**Ownership and persistence rules**
- Everything in `data/` is **shared and read-only at runtime**. Godot caches each `.tres` once, so never modify a loaded definition from code. Changing values in the Inspector is fine.
- Per-run state lives in objects that the [`Arena`](scripts/run/arena.gd) and its feature controllers create fresh for each run: weapon ranks in `UpgradeState`, level, XP, cures and infection in `RunState`, uncollected kill XP in `MutationShardModel`, plus several other models. Restart or going back to Title throws them all away. Area travel keeps the **same** Arena; the `AreaController` only swaps the visual scene inside `Areas/AreaRoot`.
- The `RunSession` autoload holds the selected mode, character index and a one-shot debug-entry flag, in memory.
- The game saves music/SFX preferences from Options to `user://audio_settings.cfg`, the language to `user://locale_settings.cfg` and controls to `user://input_settings.cfg`. These are three separate files, each written when its menu closes.
- Meta progression (statistics, achievements, unlock records) lives in `user://profiles/local/profile.json`, owned by the `GameProgress` autoload. It is written only after progress was earned (batched, once per frame at most), never on startup and never for debug-fixture runs. It is separate from the three preference files. There is no save game of an in-progress run; engine caches and logs are separate from player progress.

## Edit the Sunken Cistern

The Cistern room is a normal saved scene: [`scenes/areas/cistern_area.tscn`](scenes/areas/cistern_area.tscn). Open it from the FileSystem dock (double-click). It is authored around the scene origin; the game places it at its world position by itself, so never move the `CisternArea` root.

**What you may change freely (cosmetic).** Everything under `Art` and `Lighting`, and every material:

| You want to | Do this |
|---|---|
| Recolour or retexture the floor | Select `Art/Floor`, then in the Inspector *Geometry > Material Override* either edit the shared material [`assets/environments/cistern/cistern_stone_floor.tres`](assets/environments/cistern/cistern_stone_floor.tres) (changes every use) or choose *Make Unique* / load another material (this scene only). The default texture is [`stone_floor.png`](assets/environments/cistern/stone_floor.png) (32 x 32, one tile per 4 m via *UV1 > Scale* (24, 18, 1), nearest filtering). Keep the UV scale when you swap the texture, or tiles change size. |
| Change wall, column, stair, water, rift or lamp colours | Edit `cistern_wall.tres`, `cistern_column.tres`, `cistern_stairs.tres`, `cistern_water.tres`, `cistern_rift.tres` or `cistern_lamp.tres` in `assets/environments/cistern/`. The water alpha (0.5) and rift energy (1.6) are the centres of their animation. |
| Change mood light or fog | Select `Lighting/CisternEnvironment` (its `cistern_environment.tres`), `Lighting/CisternLight` or a lamp light. |
| Swap one column | Note its *Transform > Position* (e.g. `Art/Columns/ColumnWest1` is at (-40, 0, -26)), delete it, right-click `Art/Columns` > *Instantiate Child Scene...*, pick `scenes/areas/cistern/cistern_column_stump.tscn` or your own model scene, give it the old name and position. The prefab root is the column's foot on the floor. |
| Change all columns | Edit [`scenes/areas/cistern/cistern_column.tscn`](scenes/areas/cistern/cistern_column.tscn) (the seven full columns) or `cistern_column_stump.tscn` (the three stumps), e.g. replace its `Mesh` with your model. |
| Change wall looks | Edit [`scenes/areas/cistern/cistern_wall.tscn`](scenes/areas/cistern/cistern_wall.tscn) (a 1 m block; each instance's *Scale* is its visible size) or replace an `Art/Walls/*` instance. |
| Change the return landmark | Edit [`scenes/areas/cistern/cistern_stairs.tscn`](scenes/areas/cistern/cistern_stairs.tscn) (steps, rift arch, sign). Keep `Art/ReturnStairs` on the portal marker. |
| Add animated water or glow | Put a mesh into the group `cistern_water` (alpha shimmer) or `cistern_rift_glow` (emission pulse) in the Node dock > Groups. Strength and speed are the `Animation` exports on the `CisternArea` root. |

Save with **Ctrl+S**. Reopen the scene or start a run: your materials, textures, UV and models are used exactly as saved; nothing is rebuilt at startup.

**Imported models must stay cosmetic.** Art may contain meshes only. If an imported model brings its own collision (StaticBody3D, Area3D, CSG with *Use Collision*, a GridMap on a collision layer), remove it: the game refuses a Cistern with extra collision and the travel rolls back to the desert.

**What is coupled to gameplay (physical).** `Physics/Floor`, `Physics/Walls/*` (blue collision boxes in the editor) and `Markers/PortalMarker` / `Markers/ArrivalMarker` (magenta and green discs; editor guides, invisible in the game) must match [`data/areas/cistern.tres`](data/areas/cistern.tres): room bounds 96 x 72 m (inner wall faces at x +-48, z +-36 around the scene origin), floor top at y 0, portal at (0, 0, -26), arrival at (0, 0, 6). If you change one, change the others in the same commit, together with a programmer: spawns, arrivals and the trial use the definition. When they disagree, the `CisternArea` root shows a yellow warning triangle in the Scene dock that explains what differs, and the game refuses the room (travel safely stays in the desert) instead of guessing. Moving `Art` never causes a warning, except two hints: the visible floor away from y 0 and the return stairs away from the portal marker.

Technical contract: [Editable Sunken Cistern](docs/ARCHITECTURE.md#editable-sunken-cistern). Tests: `tests/regression/cistern_authoring.gd` and `tests/visual/cistern_authoring_visual.gd` ([`tests/README.md`](tests/README.md)).

## Change actor looks (models and sprites)

Every player character and every enemy, specialist and boss has a look resource: [`data/appearances/<id>.tres`](data/appearances) ([`ActorAppearance`](scripts/presentation/actors/actor_appearance.gd)), referenced by the `appearance` field of its definition (`data/characters/*.tres` *Presentation* group, `data/enemies/*.tres` *Appearance* group). The player defaults are the Gunslinger capsule, the Desert Reaper rig and the Scattergunner rig. Enemies retain their built-in looks. Changing a look never needs a script edit.

**The original looks as saved scenes.** Each look resource also points at its actor's ORIGINAL look stored as a real scene, *Original look > Default Visual*: [`scenes/actors/visuals/defaults/<id>_visual.tscn`](scenes/actors/visuals/defaults) (all 14: `walker`, `runner`, `tank`, `bloated`, `jackal`, `scarab`, `carrion_vulture`, `burrowing_scorpion`, `dune_abomination`, `gravebound_pursuer`, `thirsting_saint`, `gunslinger`, `desert_reaper`, `scattergunner`). They hold the exact meshes, materials, positions and part names the game shows (for example `CanineBody`, `VultureBody/WingLeft`, `ScorpionBody/Tail`, `PursuerBody/BladePivot/GraveBlade`; the player originals reuse the player capsule and the Gunslinger's [`gunslinger_frames.tres`](assets/sprites/gunslinger_frames.tres)). Click the scene in the Inspector and choose *Edit* (or double-click it in the FileSystem dock) to inspect it; the appearance preview shows it. In the game the actor script still builds this same body and animates its named parts (wing beats, tail, claws, blade and arm swings), so editing the original file does NOT change the game: duplicate it, edit the copy and assign the copy to *Body > Visual Scene*. A replacement always uses the custom-look path described below (whole-body facing, lean, lift, sink and squash plus your own animations; the code-driven part motions of the built-in body do not apply to it).

| You want to | Do this |
|---|---|
| Give an enemy a 3D model | Import your `.glb` / `.gltf`, open `data/appearances/walker.tres` (or the enemy's file) and drag the model file onto *Body > Visual Scene*. Save. |
| Use your own sprite animation | Create a SpriteFrames resource (animations `idle`, `move`, `attack`, `hit`, `death`, optionally with `_up`/`_down`/`_left`/`_right`) and drag it onto *Body > Sprite Frames* (leave *Visual Scene* empty). The stored [`animated_sprite3d_visual.tscn`](scenes/actors/visuals/templates/animated_sprite3d_visual.tscn) shows it. |
| Give the Gunslinger new frames | Drag the SpriteFrames onto *Sprite Frames* of `data/appearances/gunslinger.tres`: the player keeps its directional `walk_*` animation and status tints. |
| Give the Reaper or Scattergunner a model | *Visual Scene* in `data/appearances/desert_reaper.tres` / `scattergunner.tres`; the animated weapon look stays (tick *Weapon > Hide Weapon* to hide it, or set *Weapon > Weapon Scene* to your own weapon model, which wins over the look). |
| Swap a weapon's art | See *Weapon art and Ultimate skin accents* below. |
| Move, scale or turn the art | *Placement*: *Foot Offset* (the actor's floor point; the model origin belongs between the feet), *Visual Scale*, *Yaw Offset Degrees* (actors look along -Z; use 180 for a model that faces +Z). |
| Recolour without new art | *Body > Material Override* (3D) or *Tint* (sprites). |
| Start from the original look | Duplicate `scenes/actors/visuals/defaults/<id>_visual.tscn` (for example `jackal_visual.tscn` → `my_jackal_visual.tscn`), edit the copy (materials, meshes, extra parts) and drag it onto *Body > Visual Scene*. |
| Go back to the built-in look | Clear *Visual Scene* and *Sprite Frames* (leave *Original look > Default Visual* as it is). |

Ready-made starting points: [`scenes/actors/visuals/templates/`](scenes/actors/visuals/templates) (`imported_model_visual.tscn`: a placeholder model with every animation and the three anchors; `sprite3d_visual.tscn`: one Sprite3D; `animated_sprite3d_visual.tscn`: a directional AnimatedSprite3D) and the examples [`data/appearances/examples/`](data/appearances/examples) (model, SpriteFrames, and [`walker_capsule_visual.tscn`](scenes/actors/visuals/examples/walker_capsule_visual.tscn), the default Walker capsule as a saved scene). For your own model, duplicate the imported-model template and replace its `Model` children with an instance of your `.glb`, or use the `.glb` directly.

**Preview without playing.** Open [`scenes/actors/appearance_preview.tscn`](scenes/actors/appearance_preview.tscn), select `Preview` and assign a definition (or just an appearance). The viewport shows your visual next to the translucent collision capsule; a definition that keeps its built-in look shows its saved original (rest pose) instead of a placeholder; *Preview State* plays idle / move / windup / attack / recover / special / hit / death / status. Problems appear as the yellow warning triangle. Nothing of the game runs in this scene.

**Size, foot point and collision.** What you see and what is hit are separate. The capsule that is hit, blocks and infects stays the definition's `radius` / `height` (enemies) or the player scene's 0.45 x 1.8 m capsule, whatever the art. *Visual Scale* changes only the picture. Keep the art roughly inside the capsule so hits look fair; to change the real body size, ask a programmer (it changes gameplay).

**Visual anchors are not attack points.** Add Marker3D nodes named `WeaponAnchor` (hands), `EffectAnchor` (body centre) and `OverheadAnchor` (above the head), or point *Anchors* at your own nodes. They place cosmetic effects only. Shots, pellets, swings, spit, flesh throws, melee reach and every hit test keep their fixed actor-space origins, so a model without anchors (or with oddly placed ones) never changes where an attack comes from or goes. Missing anchors use the *fallback heights*.

**Animations.** Name them `idle`, `move`, `windup`, `attack`, `recover`, `special` (flight, burrowing, emerging), `hit`, `death`, `status` (infected player, elite enemy), or type your own names into *Facing and animation*. Missing ones are never fatal: windup falls back to attack, move / recover / special / status to idle; hit and death simply keep the current animation. Turn off *Procedural Pose* if your animations already lean, squash and collapse; otherwise the game adds its code poses on top. Enemies are still removed 0.08 s after a kill (bosses keep their 1.1 s collapse): a long death animation is cut off.

**Sprites.** Import pixel art with *Filter* off, use *Billboard* enabled and a *Pixel Size* such that the sprite is about as tall as the capsule (the Gunslinger: 64 px frames at 0.035 m). Directional names use the screen direction (`_down` faces the camera).

**Models must stay purely visual.** A visual scene may contain meshes, sprites, AnimationPlayer / AnimationTree, lights, particles and Marker3D nodes only. Collision (a `.glb` imported with generated collision or `-col` / `-colonly` names), areas, physics bodies, cameras, audio players, timers, groups or scripts other than `ActorVisual` make the game REFUSE the look and keep the built-in one, with a warning that names the node. Fix it in the model's import settings.

**Death effects.** Ordinary Walkers killed by the pistol, shotgun or scythe get weapon-specific pixel deaths. They draw the built-in red body pieces ONLY over the built-in capsule; with your own look (*Death > Death Art* AUTO) the game draws the blood effects and your body plays its own death pose. *Death Art* REGULAR_POSE turns the blood effects off; AUTHORED uses an [`ActorDeathArt`](scripts/presentation/actors/actor_death_art.gd) sheet whose regions you paint yourself (body collapse, shotgun stump, scythe halves, fragments). Nothing cuts your sprite sheet automatically. A look change applies to enemies spawned afterwards; effects already on screen keep the look they died with.

**Weapon art and Ultimate skin accents.** The pistol, shotgun and scythe are drawn by a *weapon look* ([`WeaponLook`](scripts/presentation/actors/weapon_look.gd)): [`data/appearances/weapon_looks/pistol_look.tres`](data/appearances/weapon_looks), `shotgun_look.tres` and `scythe_look.tres`, assigned to *Weapon > Weapon Look* of the character's appearance. To swap the art:

1. Draw a sheet of equal cells side by side, the weapon pointing RIGHT, and import it with *Filter* off.
2. Make a SpriteFrames with an `idle` animation (one resting cell) and an `attack` animation (one trigger or swing, ending on the resting cell; no loop). The shipped [`assets/sprites/weapons/*_frames.tres`](assets/sprites/weapons) are examples (eight 96 x 56 cells).
3. Duplicate a look file and set *Sprite Frames*, *Grip* (the texel held in the hands, counted from a cell's upper-left corner), *Pixel Size* (metres per texel; the shipped looks use 0.024 / 0.026 / 0.029) and, if needed, *Anchor* (a small offset of the hands: x = right of the aim, y = up, -z = along the aim). For a scythe-like weapon set *Head Texels* to the texels from the grip to the blade root (the Titan Scythe crescent attaches there).
4. Assign the file to *Weapon > Weapon Look*. Missing frames, a missing `idle` / `attack` or a zero pixel size keep the code-built weapon and print a warning.

The art turns with the real aim, mirrors firearms when aiming left, keeps the scythe blade on the leading side, follows every swing, Whirlwind and the Titan Scythe size, and plays `attack` once per trigger or swing (never per pellet). It is presentation only: shots, pellets, reach, timing and sounds never read it. *Hand Cover* is only for a body sheet that already draws a small weapon: in the listed cells of exactly that sheet the grip is placed on the drawn hand so the new weapon covers the old one (the legacy Gunslinger sheet still supports it when explicitly enabled).

*Ultimate Accent* is an optional cosmetic tint of the character's Ultimate art while one is shown: *Ultimate Accent* tints both Ultimates, *Ultimate Accents* (Ultimate id, for example `titan_scythe`, to a colour) overrides it per Ultimate. White (the shipped value) keeps the original palette. Positions, sizes and every boundary or telegraph stay exactly the same. For QA, tinted placeholders can be tried without touching any file: give one Player an in-memory copy (`player.set_weapon_look_override(look.duplicate())` with new accent colours); the shared files stay unchanged.

Technical contract: [Actor presentation](docs/ARCHITECTURE.md#actor-presentation), [Weapon looks and skin accents](docs/ARCHITECTURE.md#weapon-looks-and-skin-accents). Tests: `tests/regression/weapon_looks.gd`, `tests/regression/actor_presentation_core.gd`, `tests/regression/actor_presentation_gameplay.gd`, `tests/regression/actor_default_visuals.gd`, `tests/visual/actor_presentation_visual.gd` ([`tests/README.md`](tests/README.md)).

## Add or edit a character

Characters: [`data/characters/*.tres`](data/characters) ([`CharacterDefinition`](scripts/definitions/character_definition.gd)), listed in [`scripts/characters/character_catalog.gd`](scripts/characters/character_catalog.gd).

To edit an existing character, open its `.tres` in the FileSystem dock and change its Inspector fields. To add one:

1. In the FileSystem dock, duplicate an existing file, for example `gunslinger.tres` → `dust_ranger.tres`.
2. In the Inspector, set:
   - `id`: a new, stable `StringName`, for example `dust_ranger`. Upgrades refer to this.
   - `display_name`, `card_title`: message keys, for example `character.dust_ranger` and `character.dust_ranger_rifle` (the card title's English text has two lines, name and weapon: `Dust Ranger\nRifle`).
   - `style_text`: the message key of the strength and weakness lines.
   - `body_color`, `menu_order`, `weapon`.
   - *Presentation*: leave `uses_scene_sprite` off to use the coloured capsule and the visible weapon model. Assign your own `sprite_frames` (with `walk_up/down/left/right`) for sprite art; `hide_weapon_with_sprite` hides the code-built weapon when the art draws one (a weapon look or weapon scene stays visible). Only the Gunslinger uses the shared scene's sprite sheet today. For a model or new frames, give the character its own `appearance` (duplicate a file in `data/appearances/`; see [Change actor looks](#change-actor-looks-models-and-sprites)).
   - Add the new keys with their English text to `localization/en.po` and with translations to `de.po` and `pl.po` (see [Localization](#localization)).
3. **Append** a `preload(...)` line to the end of `CharacterCatalog.DEFINITIONS`. Never insert in the middle or reorder. The array index is the gameplay ID stored in `RunSession.selected_character` (0 Gunslinger, 1 Desert Reaper, 2 Scattergunner).
4. On-screen order comes from `menu_order` (`get_menu_order()` currently returns `[0, 2, 1]`); ties retain catalog order.
5. Give the character upgrades (see [Upgrades](#upgrades)). Cards are filtered by character `id`, not by weapon. A new character with no tagged cards only gets the shared *Dune Mastery* card.
6. **Debug fixture:** its character dropdown uses the same catalog, card titles and `menu_order` automatically. Appending a character needs no extra debug-UI entry; dropdown positions remain separate from stable gameplay IDs.
7. **Availability:** a character without an unlock rule is available to everyone. To lock it behind achievements, add an unlock rule (see [Add a character or starting-world unlock rule](#add-a-character-or-starting-world-unlock-rule)). Rules match the stable `id`, never the catalog index or the display name.

The selection screen builds one card per catalog entry automatically. The portrait comes from the `portraits` array on the `CharacterSelect` root node in [`scenes/ui/menus/character_select.tscn`](scenes/ui/menus/character_select.tscn), indexed by catalog ID. If that slot is empty, it falls back to `CharacterDefinition.portrait`. If both are empty, the frame stays empty. No portraits are assigned yet, and putting an image in `assets/` does not make it appear on its own.

## Weapons and abilities

Weapons: [`data/weapons/*.tres`](data/weapons) ([`WeaponDefinition`](scripts/definitions/weapon_definition.gd)). **Numeric variants need no code.** Duplicate `pistol.tres`, `shotgun.tres` or `saber.tres`, change the values, and point a character's `weapon` at the new file.

**The Desert Reaper's Scythe.** It replaces the old saber placeholder and keeps the stable character ID `desert_reaper`, catalog index 1, the melee pipeline and all Reaper upgrades (ten since the Character Skill Expansion) plus Dune Mastery. The file keeps its historical path **`data/weapons/saber.tres`**, so no scene, catalog or save reference changes; only its content is the Scythe. Tuning (small, deliberate): reach **2.8 → 3.0 m**, cap **4.4 → 4.6 m** so all five *Long Reach* ranks stay effective (max 4.5 m). Arc 120° (*Wide Sweep* to 195°), interval 0.65 s, damage 2, bleed, Whirlwind and Sand Step are unchanged. The Reaper stays the slow close-range sweeper next to the precise Gunslinger and the bursty Scattergunner. The model is built in code (`model_kind = SCYTHE`: wooden shaft, metal collar, curved blade). Its swing rotates from +arc/2 to −arc/2 around the hands in `swing_seconds` (0.18 s). The ground sector, with a bright rim at the reach, shows exactly the reach and arc of the one hit test ([`MeleeArc`](scripts/upgrades/melee_arc.gd)). Wide bosses still add their surface bonus: Dune Abomination +0.65 m, Thirsting Saint +0.45 m. The swing plays the new `scythe_swing` sound; `saber_swing` remains in the SoundBank for compatibility.

- `attack_style`: `PROJECTILE` uses the Cadence, Damage and Projectiles groups. `MELEE_ARC` uses the Melee group: `melee_reach`, `arc_degrees`, bleed and whirlwind.
- Every `max_*` / `min_*` field is a **cap** that upgrades can't pass. [`WeaponStats`](scripts/upgrades/weapon_stats.gd) also applies absolute `HARD_*` limits.
- `spread_mode`: `FAN_STEP` widens the fan as projectiles are added (pistol). `FIXED_TOTAL` keeps the total angle and fills it in (shotgun).
- `share_damage_across_projectiles`: when true, the modified weapon damage is one volley budget divided across the final capped projectile count. Enabled for the pistol, disabled for independent shotgun pellets. Upgrade previews and emitted bullets use the same fractional per-projectile damage.
- The presentation fields build a code model: `model_kind` BOX (`model_size`/`model_color` block) or SCYTHE (shaft length = `model_size.z`). `swing_seconds` is the melee swing duration. The sound fields take SoundBank IDs (see [Audio](#audio)).

A **genuinely new attack behavior**, such as a ground nova or a beam, needs code. You would need to:
- add an enum value to `WeaponDefinition.AttackStyle`;
- add a branch in `Player._perform_attack()` ([`scripts/player/player.gd`](scripts/player/player.gd)) that emits a request signal, as `shot_requested` and `melee_requested` do;
- connect and resolve it in [`CombatController`](scripts/combat/combat_controller.gd), as `spawn_bullet` and `perform_melee` do.

Also extend `WeaponStats._apply_modifiers()`: it currently treats every non-`PROJECTILE` style as melee. If the new behavior needs new numbers, add them to `AttackPayload`. Arbitrary new skills can't be added through data alone.

## Upgrades

Upgrades: [`data/upgrades/*.tres`](data/upgrades) ([`UpgradeDefinition`](scripts/definitions/upgrade_definition.gd)), listed in [`scripts/upgrades/upgrade_catalog.gd`](scripts/upgrades/upgrade_catalog.gd).

Edit an existing card's `.tres` to tune it; keep its stable `id`. To add a card:

1. Duplicate a similar file and give it a **new unique `id`**. Treat the `id` like a database key and never rename it later.
2. Set the fields:
   - `display_name`, `description`.
   - `category`: `OFFENSE`, `UTILITY` or `MASTERY`.
   - `character_tags`: exact `CharacterDefinition.id` values, or `*` for every character.
   - `max_rank`: **5** for numeric upgrades, **3** for strong mechanical ones, 1 for a binary unlock, **0** for uncapped Mastery.
   - `weight`: relative chance of being drawn.
   - `prerequisites`: `{ "other_id": min_rank }`.
3. In `rank_values`, map each stat key to an array with **exactly `max_rank` entries**. Each entry is the upgrade's **total** contribution at that rank, not the step added on top of the previous rank.
4. **Append** a `preload(...)` line to `UpgradeCatalog.DEFINITIONS`. Appending keeps the existing draw order stable.

Example for the `dust_ranger` character above, Quickdraw-style:

```ini
[gd_resource type="Resource" script_class="UpgradeDefinition" format=3]

[ext_resource type="Script" path="res://scripts/definitions/upgrade_definition.gd" id="1_upgrade"]

[resource]
script = ExtResource("1_upgrade")
id = &"steady_trigger"
display_name = "STEADY TRIGGER"
description = "Shorter pause between shots."
category = 0
character_tags = PackedStringArray("dust_ranger")
max_rank = 5
weight = 1.0
rank_values = {
"interval_mult": PackedFloat32Array(0.92, 0.85, 0.78, 0.72, 0.66)
}
```

Valid stat keys are the entries of `WeaponStats.STAT_RULES`. Each key also has a rule for combining several upgrades. Some examples:

| Key | Combine rule | Meaning |
|---|---|---|
| `interval_mult` / `damage_mult` | multiply | attack interval / damage factor |
| `extra_projectiles`, `crit_chance`, `reach_add` | add | extra pellets, crit chance (0–1), melee radius |
| `pierce_keep` | max | damage kept per pierce |
| `whirlwind_every`, `dash_cooldown` | smallest value above zero | every Nth swing becomes a whirlwind / dash cooldown in seconds |

**Things to know about offers**
- A rank is offered only if it **changes at least one final stat after the weapon caps**. For example, `crit_chance` on a weapon with `max_crit_chance = 0` is never offered.
- An offer has up to 3 **distinct**, weighted cards and includes at least one OFFENSE card when one is eligible. The offer is frozen until you make a valid choice or use a reroll. Late in a run you may see fewer cards.
- **Level-up rerolls (three per run, a Shared Skill).** The level-up modal's footer has a **Reroll (n)** button (`Neu würfeln (n)`, `Losuj ponownie (n)`). Rerolls are unlocked by the shared node **Level-up Rerolls** (4 Skill Points, owned once for all characters; profiles saved before the shared skills existed (profile schema 3 or older) keep them for free). Without it the button reads **Reroll (locked)** and names the Shared Skill Tree. With it every run gets **three successful rerolls in total**. All ordinary level-up choices share them, including bonus levels from reward chests. The count survives queued levels, travel and the Cistern; Restart or a new run resets it. A reroll replaces the whole offer with a new one that has at least one card outside the current offer. When enough alternatives exist, every card is new. Card weights and the offense guarantee still apply, and a small pool keeps only the overlap it needs. A reroll never costs XP, a level, a rank or a skill slot; choosing a card afterwards is still the only rank. The button is visibly disabled, with a reason line, when the budget is spent or no other card can be offered (for example *Dune Mastery* alone at MAX LEVEL). Oasis, mutation, Insight discovery and Shelter choices have no reroll. Details: `LevelUpController` (budget, offer version, own reroll RNG stream) and `UpgradeState.generate_reroll()`.
- **Five-skill builds (every mode and character).** A run selects at most **five** distinct finite skills (`UpgradeState.MAX_SELECTED_SKILLS`); every finite card counts, including Sand Step and Dune Sight. Further ranks of a selected skill take no slot. Once five are selected, only their ranks are offered, and a sixth skill is refused at the `apply()` boundary as well (`build_full`), so stale cards and crafted IDs cannot add one. Bonus levels, the second Cure slot and challenge XP are not skill picks.
- **MAX LEVEL.** When every selected skill is maxed, or *effectively* maxed (its next rank would change no final stat; shown as `[MAX]`), the HUD and the level-up card show `MAX LEVEL`. Character levels and XP keep counting.
- *Dune Mastery* (`max_rank 0`, `uncapped_stats`, `requires_exhausted_pool`) is the separate endless reward. It appears from the next level-up after the selected build is exhausted, not after the whole catalog, and it never takes a build slot. It stays uncapped with its unchanged `1 + 0.1 * sqrt(rank)` damage curve. Weapon caps can make a rank ineffective before its nominal maximum. If a later stat change gives such a rank an effect again, the rank is offered again and Mastery waits behind it; nothing is latched.
- **Timed Survival** excludes every card whose stats include `insight_rank` (Dune Sight) through `RunModePolicy`, not through ID checks.
- `UpgradeCatalog.validate()` returns a list of data mistakes: duplicate IDs, unknown stats, wrong array lengths, bad prerequisites. Nothing in the repo calls it automatically.

**Readable level-up cards.** The level-up, oasis and mutation modals share one compact layout ([`ChoiceModalLayout`](scripts/ui/menus/choice_modal_layout.gd) + [`ChoiceCard`](scripts/ui/menus/choice_card.gd)): an empty artwork frame on the left, then the title, a `NEW` badge for an unowned skill, `Next rank: 1/3` and a few plain-language rows in green (benefit), orange-red (drawback or cost), sand (condition) or ivory (context). The level-up rows come from [`UpgradePresentation`](scripts/upgrades/upgrade_presentation.gd), which compares the real `UpgradeState.stats` with `stats_after(id)`; it never computes balance itself, so caps, mutations, blessings and shared volley damage are always shown as the game applies them (for example `+11% attack rate` / `0.45s -> 0.405s between attacks`, `+0.3 m reach` / `3.0 m -> 3.3 m`). German and Polish use the decimal comma.

**Card artwork (optional, none shipped).** Assign a `Texture2D` to an upgrade's, blessing's or mutation's `artwork` field in the Inspector, or add an entry keyed by the stable id to [`data/ui/choice_artwork.tres`](data/ui/choice_artwork.tres) (the only place for the six instant oasis gifts and the mutation decline card, stable id `decline`). Without a texture the frame stays empty, like the character portraits.

### Character Skill Expansion

Every character has **ten** own skills (formerly eight); a run still selects at most **five** (`UpgradeState.MAX_SELECTED_SKILLS`). The six new cards are appended to the catalog, take one slot like every finite card, have three ranks, no meta unlock and an empty artwork frame. Values are the approved starting values of the rank document (6 Dec 2026); the timing rules live in `WeaponStats` (`STEADY_CHARGE_SECONDS`, `BACKPEDAL_*`, `HARVEST_MIN_TARGETS`) so gameplay and card text share them.

| Character | Skill (id) | Ranks | Rule |
|---|---|---|---|
| Gunslinger | STEADY HAND (`steady_hand`) | +50 / +75 / +100 % | 1 s of active stillness (no move input, no Sand Step phase) empowers the next regular trigger. Firing while charging keeps the charge; moving or dashing discards charge and readiness. The bonus is **added** to a Hot Barrel surcharge of the same trigger (base 1, Hot Barrel +100 %, rank 3 = 3x, not 4x) before the Split Shot division; crit and chain falloff follow as before. |
| Gunslinger | POWDER MARK (`powder_mark`) | 60 / 90 / 120 % of the shot, 1.5 / 1.75 / 2 m | Direct pistol contacts (Pierce and Ricochet included) count once per target and trigger; the contact of the third different trigger marks the target for 4 active seconds (later contacts renew, never multiply). A marked target killed by direct weapon damage or the character's own bleed explodes once (flat damage, no crit, no wall penetration). Blasts, shards, trails, Heavy Impact, inherited bleed and unattributed damage never detonate a mark. |
| Scattergunner | BACKPEDAL (`backpedal`) | +20 / +30 / +40 % walking | A regular trigger (never the Double Blast follow-up) while the desired movement is within 60° of the opposite of the aim starts a 0.4 s walking bonus, at most once per 0.5 s; any step that does not back away ends it. Additive with Soul Harvest inside the existing 1.5 walk cap; no collision change, no dodge, no invulnerability. |
| Scattergunner | SHRAPNEL CHARGE (`shrapnel_charge`) | 2 / 3 / 4 shards, 30 / 45 / 60 % of the volley | Evenly selected real pellets of a regular trigger drop one ground shard at their first enemy contact or range end (never at a wall, on scene exit or travel); the budget is split equally among the selected pellets and never moved. A shard hits one enemy once (flat), lives 2.5 active seconds; at most 32. |
| Desert Reaper | BLOOD PATH (`blood_path`, needs Bleeding Edge 1) | +1 / +1.5 / +2 s bleed, trail 30 / 45 / 60 % of a scythe hit | Sand Step contact with an enemy that is already bleeding (its own primary bleed, or inherited bleed from a Bleeding Edge spread) extends that bleed once per dash (same tick strength, at most normal duration + 2 s; inherited bleed stays inherited and proc-free) and activates a 0.9 m trail for the rest of the dash, from the contact on. The trail follows the real dash path (wall slides included); each enemy takes trail damage once per dash, never through a wall; the trail lives 2 active seconds (12 segments per dash, rolling, 24 alive). Sand Step still phases through bodies and never walls. |
| Desert Reaper | HARVEST SWING (`harvest_swing`) | +40 / +60 / +80 % | A regular swing (Whirlwind included, one attack) with at least three distinct direct targets stores ONE charge; the next swing consumes it, hit or miss, and adds the bonus to its direct damage only (bleed uses the unboosted hit). An empowered swing never recharges itself. |

Secondary amounts use `WeaponStats.reference_volley()`: the noncritical normal damage of one trigger after ordinary upgrades (the mutation and blessing factor applied once by the existing rule), before temporary overloads. Marks, queued blasts, shards and trails are run-owned and bounded ([`powder_marks.gd`](scripts/combat/powder_marks.gd), [`shrapnel_field.gd`](scripts/combat/shrapnel_field.gd), [`blood_trail.gd`](scripts/combat/blood_trail.gd), owned by the `CombatController`), age only in PLAYING physics steps, and are cleared by travel, the secured finale and Restart. Their kills go through the Arena's one kill pipeline with their own secondary `DamageSource` kinds. Steady Hand readiness, a stored Harvest Swing charge and a running Backpedal burst end on travel. Their sounds are described under [Audio](#audio) (Character Skill Audio); audio never changes any number above.

**A new stat** needs code. Add it to:
- `STAT_RULES`;
- a field and a line in `_apply_modifiers()`, plus a `DISPLAY` entry, all in `weapon_stats.gd` (and, for a plain-language card row, a group in `UpgradePresentation`; otherwise the card shows the generic `Stat: a -> b` line);
- if it belongs to an attack snapshot, a field and a copy in `AttackPayload.from_stats()`. Utility values used directly by Player do not need an attack-payload field.

It also needs a **consumer** in Player, a run controller, bullet or enemy code that actually uses the value. Only naming a property does nothing.

## Enemies

Enemies: [`data/enemies/*.tres`](data/enemies) ([`EnemyDefinition`](scripts/definitions/enemy_definition.gd)). Duplicate the `.tres` (e.g. `walker.tres`), not the scene.

For an existing enemy, edit that resource's Inspector fields. To introduce a new variant:

1. Give it a unique `id` and set the stats: `movement_speed`, `max_health`, `radius`, `height`, `color`. `max_health` uses the x100 unit ([`health_scale.gd`](scripts/combat/health_scale.gd)): 100 = one Pistol shot, a base Walker. Keep `height` above about 1.0, because bullets fly at Y = 0.9.
   A new enemy hurts the player ONLY through an explicitly configured attack module (`melee_attack`, `charge_attack`, `special_attack`, `spit_attack`, `flesh_throw`, `death_hazard`) with `hp_damage` (player HP, never x100), `infects` and a stable `attack_key`; the script defaults are harmless (0 HP, no infection) and plain body contact never hurts.
2. Set the rewards: `xp_reward` (dropped as a Mutation Shard on a real kill; 0 = no shard), and `cure_drop_chance` (default 0, so no drops).
3. Set the director fields: `spawn_cost` and `max_alive` (0 = only the global cap). Leave `is_boss` false for ordinary enemies; set it true for boss assets, which require BossDirector setup. Add sound IDs if you want sounds.
4. Add it to the spawn stages ([`EnemySpawnStage`](scripts/definitions/enemy_spawn_stage.gd)) of **both** maps. Each map is edited separately:
   - [`data/maps/desert_dunes.tres`](data/maps/desert_dunes.tres): the surface, through the `map` export on the Arena node.
   - [`data/maps/sunken_cistern.tres`](data/maps/sunken_cistern.tres): through [`data/areas/cistern.tres`](data/areas/cistern.tres).
5. In each stage, `enemies` and `weights` are parallel arrays. A missing weight counts as 1.0.
   - Only the **latest** stage whose `start_time` is at or before the current time is active. So add the enemy to every later stage too, or it disappears when the next stage starts.
   - Weights only set the **mix**. How often enemies arrive comes from the director's points budget ([`data/run/standard_director_rules.tres`](data/run/standard_director_rules.tres)) and each enemy's `spawn_cost`.

The debug arena's manual spawn list scans `data/enemies/` automatically, so you can test a new file right away. The regular director schedule requires a map-stage reference; scripted boss, rescue and trial spawns use their own configuration.

**Special behavior.** Make an inherited scene of `scenes/enemies/enemy.tscn`, as in [`scenes/enemies/jackal.tscn`](scenes/enemies/jackal.tscn), whose root script `extends "res://scripts/enemies/enemy.gd"`. Override the hooks:
- `_behavior_velocity`, `_after_move`, `_build_body_visual`, `_base_glow`, `_on_death`, `_is_despawn_exempt`, `get_hit_radius_bonus`.

Then assign the scene to `EnemyDefinition.scene`.
- Only a real death emits `defeated`, which drops the kill's XP as a Mutation Shard, rolls drops and spawns `death_hazard`. Distance cleanup frees the enemy silently (no shard, no XP).
- Reusable modules: `death_hazard` ([`HazardDefinition`](scripts/definitions/hazard_definition.gd)) works for any enemy. `charge_attack` is only read by [`jackal_enemy.gd`](scripts/enemies/jackal_enemy.gd). `special_attack` ([`SpecialistAttack`](scripts/definitions/specialist_attack.gd) subclasses) is read by the matching specialist script (see [Combat and Identity](#combat-and-identity)).
- **Untargetable phases** follow one policy: while `can_take_damage()` is false, `enemy.gd` rejects hits, new bleed and knockback, and **suspends** existing bleed (stacks keep their remaining ticks; nothing is dropped or saved up). Bullets skip such a body without spending pierce, ricochets and the Scythe ignore it.
- **Terrain steering (going around cacti and walls).** Ground enemies no longer stay pinned against a cactus or wall. When a step of real ground locomotion stalls against *static scenery* (a `StaticBody3D` on world layer 1: cacti, cistern walls), the enemy follows the obstacle's boundary on a committed side until the way to its goal is clear, then resumes its normal behaviour at the same speed ([`terrain_steering.gd`](scripts/enemies/terrain_steering.gd)). A detour waits behind ordinary crowd bodies like any pursuer. If the body in its way is itself held by scenery and is not walking the same way, the detour yields after 1.2 s and takes the other side. So two enemies that meet head-on along one obstacle, or wedge in a narrow gap, separate instead of waiting for each other. Enemy bodies, knockback, shoves, attack telegraphs, charges, dives, burrows and boss attacks are never steered. A variant decides per phase in the hook `_terrain_steering_kind()` (`KIND_NONE`, `KIND_PURSUIT`, `KIND_AUTHORED`); a new ground chaser inherits `KIND_PURSUIT`, and a new attack or flight phase must answer `KIND_NONE`. Probes are budgeted per run ([`terrain_steering_budget.gd`](scripts/enemies/terrain_steering_budget.gd), at most 24 sphere casts per physics tick, owned by the `SpawnDirector`). The debug inspector shows the counters under `terrain_steering`. The rules, bounds and failure handling are documented in the header of `terrain_steering.gd`; the per-phase eligibility of every enemy is in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md#6-extension-recipes) (extension recipes) and tested by `tests/regression/enemy_obstacle_avoidance.gd`.

**Cistern trial waves** are hard-coded in `WAVES` in [`scripts/challenges/cistern_challenge.gd`](scripts/challenges/cistern_challenge.gd). The trial is an authored `RunEncounter`: the `Encounters/CisternTrial` node in [`scenes/run/arena.tscn`](scenes/run/arena.tscn), with `area_id = cistern`. The Arena itself has no cistern code (see [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)). Each recipe `id` is the **file name** under `data/enemies/`. The waves don't read map stages, so edit them separately.

Keep recipe filenames valid when renaming enemy assets. The trial validates the entire plan on arrival and rechecks upcoming enemies. Missing/wrong-type files, boss recipes or invalid counts abort the trial without its reward, restore ordinary arrivals and unlock Return. Partial wave cleanup grants no kill XP. Details appear as `configuration_error` in the debug snapshot. Fix the data and start/reset a fresh run to retry; an aborted trial stays aborted for the current run. During a valid trial, normal arrivals are suspended until completion, so changing a map stage does not change its waves.

Bosses must go through BossDirector. Both the debug list and direct spawn commands use `EnemyDefinition.is_boss`; the active `BossDefinition.enemy` also protects legacy untagged boss data. Filenames no longer decide enemy roles.

**Boss.** The boss is configured in several places:
- [`data/bosses/dune_abomination.tres`](data/bosses/dune_abomination.tres) ([`BossDefinition`](scripts/definitions/boss_definition.gd)) holds the movement settings, stage scaling, music and `patterns`.
- The patterns are [`BossAttackPattern`](scripts/definitions/boss_attack_pattern.gd) entries with kinds CHARGE and SLAM. A new kind needs a branch in [`scripts/enemies/dune_abomination.gd`](scripts/enemies/dune_abomination.gd).
- The boss references its own `EnemyDefinition`, [`data/enemies/dune_abomination.tres`](data/enemies/dune_abomination.tres), with `is_boss = true`.
- The schedule is in [`data/run/standard_boss_rules.tres`](data/run/standard_boss_rules.tres) ([`BossEventRules`](scripts/definitions/boss_event_rules.gd)). [`BossSchedule`](scripts/boss/boss_schedule.gd) owns the slots, deadlines, retries, skips and hunter / finale priority; whether a regular event is due is answered by the shared deterministic due gate of the encounter timing primitives (no extra clock, no random draw; see [`docs/ARCHITECTURE.md` "Encounter timing"](docs/ARCHITECTURE.md#encounter-timing)).
- The BossDirector node in `arena.tscn` has a single `boss_definition`.

## Combat and Identity

Two ordinary specialist enemies for the desert surface and one optional identity encounter. The rules are below; the shared specialist layer and the extension recipes are in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md#6-extension-recipes).

### Carrion Vulture

An infected scavenger bird. It circles out of reach, marks a landing zone, dives, and then sits dazed on the ground.

| Phase | What you see | Hittable | Harmful |
|---|---|---|---|
| Approach / circle | Bird high above its dark ground shadow | No | No |
| Warning (1.1 s) | Hovers; a faint lane from the shadow and an orange circle fill. A screech plays once | No | No |
| Dive (about 0.6 s) | Drops along the lane; the shadow slides and shrinks | No | No |
| Strike (0.18 s) | Lands on the marked point | Yes | Only inside the circle (1.6 m + 0.2 m) |
| Recovery (1.9 s) | On the ground, wings spread, gold glow | **Yes** | No |
| Lift-off (0.5 s) | Rises again, then circles; next dive after a 3.2 s cooldown | No | No |

The landing point is fixed when the warning starts: the player's position then, at most 9 m away. It never follows you, and pause, menus and travel freeze every timer. A dive starts only after 0.4 s on screen, within 11 m, and with a free attack slot (one vulture dives at a time). Its body never pushes or infects you; only the landing hurts, through the normal contact rules (2 s immunity, Sand Step, cures first). Recovery fits about four Pistol shots, two Shotgun blasts or two Scythe swings at base cadence. Health 4, XP 4, spawn cost 4, at most 2 alive.

**Airborne invulnerability is honest.** Only the bird model rises (3 m); its collision capsule stays on the ground inside the shared Y = 0.9 weapon plane. While it is airborne, `can_take_damage()` is false, so shots pass through it to targets behind, bleed pauses and knockback is ignored.

### Burrowing Scorpion

An armoured scorpion that tunnels to where you stood.

| Phase | What you see | Hittable | Harmful |
|---|---|---|---|
| Surface | Walks towards you | Yes | Body contact, like any zombie |
| Burrow (0.5 s) | Sinks; the yellow strike circle appears **at once** where you stood | No | No |
| Tunnel (up to about 1.4 s) | A sand mound travels to the circle, leaving a dust trail | No | No |
| Warning (1.0 s) | The mound trembles under the filling circle; a rumble plays | No | No |
| Emerge (0.4 s) | Rises out of the sand | Yes | **No** |
| Windup (0.45 s) | Tail cocked, chitin rattle | Yes | No |
| Strike (0.2 s) | Sting | Yes | Only inside the circle (1.7 m + 0.2 m) |
| Recovery (1.8 s) | Tail down, gold glow; next burrow after 4 s | Yes | No |

It digs in only between 3.5 m and 11 m from you, after 0.5 s on screen, with a free attack slot. The buried part is hard-bounded (`max_hidden_seconds`); if that bound were ever reached, it surfaces in place and skips its strike. It can never stay hidden or hold up the run. Health 5, knockback resistance 0.3, XP 4, spawn cost 3.5, at most 3 alive.

**Shared attack budget.** At most two committed specialist attacks (warning to strike) run at once in a run, and at most one per type up to its `max_concurrent` (vulture 1, scorpion 2). The budget belongs to the run's `SpawnDirector`. Slots are released when the attack ends, on death, and on any despawn, travel clean-up or teardown.

**Spawn tuning (surface only; the cistern pool and the scripted trial waves are unchanged).** Weights were *moved* from existing enemies, so every stage still sums to 1 and income, live cap and density are untouched:

| Stage | Burrowing Scorpion | Carrion Vulture | Reduced |
|---|---|---|---|
| 2:00 | 0.06 | none | Tank 0.14→0.13, Jackal 0.15→0.14, Runner 0.26→0.24, Walker 0.45→0.43 |
| 2:45 | 0.06 | 0.05 | Bloated 0.11→0.10, Tank 0.12→0.11, Jackal 0.15→0.13, Runner 0.24→0.22, Walker 0.38→0.33 |
| 4:00+ | 0.07 | 0.06 | Bloated 0.15→0.14, Tank 0.14→0.13, Jackal 0.19→0.16, Runner 0.22→0.19, Walker 0.30→0.25 |

So the scorpion joins before the 4:00 Survival boss, and the vulture joins at 2:45.

### The Abandoned Caravan

A rare, optional place on the desert surface (EN *The Abandoned Caravan*, DE *Das verlassene Karawanenwrack*, PL *Porzucony wrak karawany*; formerly the Forgotten Shelter: the node `Encounters/ForgottenShelter`, `data/encounters/forgotten_shelter.tres`, the content id, the `forgotten_shelter_completed` milestone and both achievements keep their stable ids). No Insight is needed. One seeded roll per run decides whether it exists (45 %) and when it appears (70–200 s of active play). The appearance is **deferred, never rerolled**, while a boss warning, fight, due boss or due Survival win owns the moment, while a mutation choice is pending, or while no safe spot exists. It stands 11–15 m from you, at least 7 m from portals, boss markers, the oasis, Insight sites and chests, on clear ground: the wreck footprint, the WHOLE defend circle and every trail mark are probed against real cacti and walls (bounded per frame), the circle has open exits and the trail is walkable mark to mark. A toast (with the live interact glyph) and a label announce it. Walk within 3 m and press **Interact**.

The placeholder is a code-built, half-sunk **covered wagon** (wheels, one torn off, a snapped axle, the load bed nose-down in the sand, torn canvas on its ribs, a lantern post, scattered crates, a barrel and sacks) with the shared pixel shadow ([`caravan_wreck.gd`](scripts/challenges/caravan_wreck.gd); tuning exported; final art goes into `IdentityEncounterDefinition.site_scene`). Only the wagon body is solid (one obstacle box on world layer 1): enemies steer around it, spawns and chests avoid it, and it is switched off in other areas.

- **One place, one choice, two routes.** The card follows your *actual* identity (Human until a mutation is really accepted; a PENDING mutation choice defers the card until it is decided) and describes the task and the final rewards, including the running Oasis blessing that the chest would replace. **Leave** costs nothing. **Accept starts the route and grants nothing yet**; the identity is frozen for that route even if you mutate later.
- **Human – The Last Light.** The lantern is lit and a circle beside the wagon is marked. Stay inside for **20 active seconds**; stepping out pauses the count (never resets it); the circle gives no healing or protection. Two small waves of ordinary Walkers attack: **6 at the start, 8 at 10 credited seconds**, each telegraphed briefly on a safe ring around the circle (never at your feet, never inside the wagon or a cactus).
- **Mutated – The Returning Trail.** Three blood/tissue marks lead away from the wagon, one revealed at a time. Investigate each with the real **Interact** press at the mark (order enforced; investigated marks persist through travel). The third mark triggers a telegraphed ambush of **10 Runners**.
- **Success** needs the objective AND every enemy of the route's waves genuinely killed (despawns, cap replacement, travel clean-up or deletion requeue the enemy; they never count). Admission is bounded (2 per frame) and waits at the live cap without evicting anyone; the ordinary director keeps running. A boss warning or fight **suspends** the route (no credit, no spawns, no investigation) and it resumes afterwards; the boss schedule itself is never held. Pause, menus, travel and results freeze everything.
- **One scripted fight at a time.** While an Endless Runner ring is warning or running, the card neither opens nor accepts (the wagon's label and a toast say "A Runner ring is closing in. Survive it first."); the wreck stays and nothing is consumed. An accepted route in turn keeps new rings from starting. A revealed but unaccepted wreck blocks nothing.
- **Completion and chest.** Success reserves the ONE shared completion and commits the identity milestone/achievement at once; then ONE reward chest appears (by the wagon for the Human, at the last mark for the mutated survivor): **one bonus level** (a normal three-card choice, explicitly never an Insight source) **+ one Cure** (normal Cure policy; a full pouch leaves it on the ground) **+ the identity blessing**, which is applied only when you open the chest. The chest label names the blessing and, live, the blessing it replaces.
- **Blessings (45 active seconds, the shared Oasis blessing slot, no stacking, Resonance independent).** *Kept Lantern* (Human): **+1 s hit immunity after each accepted hit**, added once to the centrally composed immunity (2 s base, +1 s with Scar Armour), only for hits that really land; infection and hit penalties still apply. *Hunter's Scent* (Mutated): **+20 % weapon hit damage**, the same once-per-attack composition as the Oasis *Desert Hunter* (pellet/split shares and derived payloads follow it once; hazards are never boosted).

**Debug (debug arena).** *Combat → Specialists: attack at next legal moment* skips only cooldowns and circling delays (on-screen, range and budget gates still apply). Spawn `carrion_vulture.tres` / `burrowing_scorpion.tres` from the enemy list. *World → Reveal caravan now* and *Visit caravan* use the real placement, blockers and card; the route itself is played for real (no completion shortcut). Inspect shows `specialists` (state, targetability, slot, strike centre, bleed), `specialist_budget` and the `ForgottenShelter` encounter snapshot (phase, route ledger, chest, probes, configuration error). Fixture runs are tainted and leased, so nothing counts.

### Add another specialist enemy

1. Write a script that `extends "res://scripts/enemies/specialist_enemy.gd"`. Give it one state enum, a `_set_state()` boundary and the policy answers `is_targetable()`, `is_striking()`, `is_body_harmful()` (optionally `accepts_knockback()`). The base derives `can_take_damage()`, `can_infect()` and `is_touching_player()` from these. Snapshot `strike_center` when the warning starts and call `show_marker()` / `update_marker()` / `flash_marker()`. Call `reserve_attack_slot()` last in the start gate and `release_attack_slot()` when the attack ends. Override `_default_attack()` to return your module type.
2. Add a `SpecialistAttack` subclass in `scripts/definitions/` for its tunables, clamped in `_sanitize_into()`.
3. Make an inherited scene of `scenes/enemies/enemy.tscn` with your script, then a `data/enemies/<id>.tres` with `scene`, `special_attack`, `spawn_cost`, `max_alive`, sounds and stats (`height` ≥ 1.0).
4. Move weight into map stages (keep each stage's sum) of the areas where it is readable.
5. Add sound recipes to `SoundBank.SFX` (shared enemy groups for voices/hits/deaths, `specialist_tell` / `specialist_attack` for cues).
6. Give `display_name` a message key and add it to all three catalogs. Add a kill achievement if you like (see below).

### Add another identity encounter

1. Create `data/encounters/<id>.tres` ([`IdentityEncounterDefinition`](scripts/definitions/identity_encounter_definition.gd)): texts and task per identity, two `BlessingDefinition`s with a real effect, the route tuning (defend seconds/radius/waves/enemy, trail marks/steps/ambush, spawn ring, telegraph, chest), appearance window/chance, placement distances and a `milestone_id`. Invalid route data keeps the encounter absent (`configuration_error`).
2. Add a node with [`identity_encounter.gd`](scripts/challenges/identity_encounter.gd) under `Encounters` in `scenes/run/arena.tscn` (append it after the existing ones), set `area_id` and `definition`.
3. Add the milestone id to `ProgressMetrics.MILESTONES` (subject required). Restrict its subjects in `MILESTONE_SUBJECTS`, list it in `MILESTONE_ONCE_PER_RUN` (one shared reward per run), and map it in `apply_milestone()` to a counter (and optionally an identity set) in `KINDS`.
4. Give every text a message key and add it to `en.po`, `de.po` and `pl.po` (including the upper-case blessing titles).

For a different kind of paused choice, write your own `EncounterModal` subclass and return it from `RunEncounter.get_modal()`. The Arena registers it generically (flow state `ENCOUNTER`), and you open it with `context.request_modal`.

### Achievements for new content

- **Kill goals for an enemy:** add a COUNTER constant to `ProgressMetrics.KINDS` and one `ProgressMetrics.ENEMY_KILL_METRICS` entry (`&"<enemy id>": &"<metric>"`). Then add an achievement `.tres` on that metric. Genuine kills are tallied per run by stable `EnemyDefinition.id` (`ProgressRun.record_kill`, called by the Arena's kill pipeline) and committed only with an eligible finished result. Despawns never count, and the total `enemies_defeated` is never doubled.
- **Encounter goals:** a milestone as above; a set metric with `goal = 2` gives "both identities" achievements.

## Mutations and Human identity

**Mutation pool (V2).** Healing an infection that really started (episode 1,
3 and 6 of the run) pauses the run for a mutation offer. A carried Cure that
prevents an infection, further hits inside one infection and simply touching
an enemy never count. Each offer shows up to three random mutations you do not
own yet (own seeded stream, frozen: language, resize and focus never reroll;
no rerolls here) plus a fourth card: **Remain Human** while Human, **No further
mutation** once mutated. Declining skips only that offer; later offers still
come. You can own at most three, permanently until the run ends (Cures never
remove them, Restart starts Human, area travel keeps them). They cost no XP,
no skill slot and no reroll.

| Mutation | Benefit | Cost |
|---|---|---|
| Infected Arm | +30% weapon damage | -15% attack rate |
| Mutated Legs | +25% walking speed | New infection timers 20% shorter |
| Fevered Body | +25% attack rate (existing floor applies) | -15% weapon damage |
| Crystal Veins | +2 m normal Shard radius (1.75 -> 3.75 m; Resonance stays 7 m total), +10% collected Shard XP | -10% walking speed |
| Scar Armour | +1 s hit immunity (health and infection), infecting follow-up hits while infected cost 2 s less | -15% walking speed |
| Unstable Metabolism | New infection timers 40% longer (may exceed 30 s) | Infecting follow-up hits while infected cost 3 s more |
| Predatory Hunger | +30% weapon damage against targets within 3 m | -15% against targets beyond 3 m |
| Plague Core | While infected: +25% weapon damage, +15% walking speed | While healthy: -10% attack rate |

Percentages of the SAME field ADD (neutral 1 + sum): Legs + Crystal walk at
x1.15, Arm + Fever deal x1.15. Oasis blessings multiply afterwards (1.15 x 1.25
= 1.4375). New infection timers: base x (1 + sum), e.g. Legs + Metabolism
30 s -> 36 s; a running timer is never rewritten. Follow-up hit loss: 5 s plus
the offsets (Armour + Metabolism = 6 s). Every attack snapshots its factors
when fired; Predatory Hunger measures each struck target from the attack
origin (a bullet's spawn point, a swing's origin), Plague Core's condition
changes only future attacks. A card whose only benefit is attack rate is not
offered when the weapon's durable floor makes it useless (a temporary blessing
never counts). Pending XP choices follow without a gameplay frame between
menus. The HUD shows "Mutated N/3" and the names, separate from Skills N/5.

Edit [`data/mutations/`](data/mutations/) resources using
[`MutationDefinition`](scripts/definitions/mutation_definition.gd) (additive
deltas) and register them in `MutationState.DEFINITIONS`.
[`MutationState`](scripts/run/mutation_state.gd) owns ownership, milestones
and offers; encounters keep querying `is_human()` / `get_id()` (Human until the
first accepted mutation). Snapshots carry a versioned pool block; the former
single-choice block is adapted (its Remain Human declines only the first
milestone). Test markers: [`tests/README.md`](tests/README.md#mutation-pool-regression-v2).

To test in the debug arena: set Cures to 0, simulate infection, then clear it.
The real mutation menu opens. Inspect includes its pool state; Reset clears it.

## Insight discoveries

> **Insight rank.**
> Insight is a SEPARATE per-run rank 0-3 (HUD "Dune Sight: N / 3"), outside
> the five skill slots and the three mutation slots; it never affects build
> fullness, MAX LEVEL or Mastery. **Shared Skill:** Insight is the permanent
> Shared Skill **Insight** (3 / 5 / 7 Skill Points for ranks 1 / 2 / 3, owned
> once for all characters) and is set at the start of every run; nothing in a
> run raises it (there is no chest Insight choice and no Oasis Insight gift;
> the oasis card `fresh_insight` is shown as **Fresh
> Inspiration**, an ordinary bonus level). Every run starts its quest fresh.
> The surface-only quest: **Lost Tracks** (Insight 1, three traces; after each
> trace you must WALK about 12 m in the direction it points before the next
> appears; the third pays Shards worth 25% of the current level's full
> requirement) -> **Memory Cache** (Insight 2, 50%) -> **Echo Shrine**
> (Insight 3, 100% as Shards; it
> reveals the **Mirrored Oasis**). The Saint stays a voluntary summon.

| Insight | Station | Reward |
|---|---|---|
| 1 | Lost Tracks (three traces, walk where each points) | the third trace pays Mutation Shards worth 25% of the current level's full requirement |
| 2 | Memory Cache | Mutation Shards worth 50% of the current level's full requirement |
| 3 | Echo Shrine | Mutation Shards worth 100% of the current level's full requirement; reveals the Mirrored Oasis |
| 3 | Mirrored Oasis (surface only) | An **optional** boss summon, the Thirsting Saint (see below). Victory: a reward chest with one bonus level + one Cure, once per run |

**Timing.** Insight time counts only active play on the surface (pause, menus,
area travel and time below ground do not count). The first trace can appear
from **120 s**: a roll every 30 s of eligible time at 30 %, +15 percentage
points after each miss, guaranteed from **240 s** once your rank and a safe
spot allow. The Memory Cache appears at least **45 s** after the Lost Tracks
are completed, the Echo Shrine **60 s** after the cache is claimed, and the
Mirrored Oasis **90 s** after the shrine is claimed; the walk in the direction
the trail points is still required. While a boss fight or an unfinished trial
blocks interaction, nothing is rolled or placed; a station that was already
due appears once the block ends. The Saint cannot be summoned while another
boss fight is underway (Leave keeps the mirror for later). Tuning lives in
[`data/insight/insight_quest_rules.tres`](data/insight/insight_quest_rules.tres)
(`EncounterTimingPolicy` sub-resources; see
[`docs/ARCHITECTURE.md` "Encounter timing"](docs/ARCHITECTURE.md#encounter-timing)).

Approach within **3 m** and press **Interact** (E / A / Cross by default) to examine a cache/shrine. A paused,
quietened menu shows the exact reward and offers **Accept the memory** or
**Leave undisturbed**. Leaving consumes nothing; returning later creates a new
offer token. A cache freezes its XP amount when opened (rounded up, capped at
the standard 10,000 XP grant limit); its card shows the actual amount. The shrine
fills exactly one XP bar even at late Endless levels above that cap.

Claims use stable IDs in `RunState.insight`; duplicates, revisits and area swaps
cannot repeat rewards. Caches have separate surface/cistern IDs; both shrines
share one global ID. No Cure, infection reset or permanent stat bonus is added.
Human/mutated text differs, while rewards stay equal. Boss events and unfinished
cistern trials block interaction. Existing victory/result priority, same-frame
kill XP and queued upgrade choices remain intact. The Echo Shrine is unchanged
by the optional boss: it stays a separate reward site.

Sites are placed safely near the player when their tier is first unlocked in
an area and stay fixed for that run. Only the current area's sites have nodes;
there are at most four. No site has collision, AI or damage. There are no new
map-wide arrows or vision-obscuring screen effects. Early visuals are code-built
placeholders intended for later art replacement.

**Content data:** [`data/insight/`](data/insight/) contains the three
[`InsightDiscoveryDefinition`](scripts/definitions/insight_discovery_definition.gd)
resources. Edit tier, area availability, global/per-area claim scope, flavor
text and reward kind there. Append new definitions to
`InsightDiscoveryField.DEFINITIONS`; use new stable IDs and keep IDs unchanged
when renaming display text. A `visual_scene` can replace the fallback meshes,
but must be a **cosmetic Node3D**, without collisions, hazards, AI or reward code.

**Rules/services:** [`InsightState`](scripts/run/insight_state.gd) owns stages,
capabilities (`traces`, `memories`, `veiled_encounters`) and the 256-entry ledger.
Unknown gates fail closed. `try_discover()` only records an ID; future callers
must award nothing when it returns false, including when the ledger is full.
[`InsightDiscoveryModel`](scripts/insight/insight_discovery_model.gd) validates
frozen offer tokens, proximity, area, rank, identity, terminal state and ledger
capacity before granting a reward.
[`DiscoveryController`](scripts/insight/discovery_controller.gd) owns the
discovery modal, Interact input and the menu; the Arena owns the run flow,
pause and audio entry effects.
[`InsightDiscoveryField`](scripts/insight/insight_discovery_field.gd) owns current
visuals and remembered positions. It does not own reward claims.

[`InsightVisibility`](scripts/insight/insight_visibility.gd) remains reusable:

```gdscript
branch.bind(arena.run_state.insight, arena.run_state.mutations)
```

Configure `required_rank`, `required_identity` (`any`/`human`/`mutated`) and
optional `hide_after_discovery`. It reacts to model signals and reconnects on
re-entry. Call `refresh()` after editing its requirements at runtime.
**Visibility never disables physics or rewards**; future gameplay must validate
access separately. The current content uses cosmetic branches only.

Travel preserves the live ledger and site positions. Restart/fixture Reset
clear both. RunState snapshot version 4 already includes claim IDs and Insight;
versions 1-3 remain supported with no Insight. Positions and a paused offer are
live arena state, not a disk-save format. No full save system is added.

**Debug:** in World, set Insight stage 0-3, then use **Visit memory cache** or
**Visit echo shrine**. These move to an existing unlocked site and run the real
proximity/offer pipeline; they cannot bypass a boss, trial or previous claim.
Inspect includes site positions, claim ledger and pending offer. Reset clears
all three. The earlier visibility probes remain noninteractive developer
samples. New retro reveal/open/claim cues use the existing bounded audio pool.

## Optional boss: the Thirsting Saint

**Playing.** With Dune Sight rank 3, a **Mirrored Oasis** appears on the desert
surface (never in the cistern): a still pool with a kneeling reflection. Walk
within 3 m and press **Interact** (E / A). The run pauses and offers **Summon the Thirsting
Saint** or **Leave the water still**. Leaving changes nothing; you can come back.
Nothing ever forces this fight, and refusing it has no penalty.

After **Summon**, the same marked arrival warning as the normal boss appears
(3.5 s banner, ground marker, edge arrow), then the Saint rises at least 9 m away.
It has two attacks, and each one shows a harmless cyan **reflection** first,
followed by the real telegraph:

| Attack | Early tell (harmless) | Real telegraph | Hurt |
|---|---|---|---|
| Mirror Lunge | A reflection kneels at the lane's end (0.6 s) | Orange lane (0.9 s) | The body sprinting along the committed lane |
| Weeping Pools | Reflections rise on you and beside you (0.7 s) | Blue circles fill (1.2 s) | The circles, briefly. Stepping back (away from the Saint) always escapes |

The reflections can't hurt you and can't be hit. The Mirror Lunge sprint deals
40 health, a Weeping Pool 30; neither infects, and the Saint's body is harmless
outside the sprint. Hits use the normal rules: the 2 s immunity and Sand Step
protection. The Saint
attacks only after it has been on screen for a moment. If you run far away, it
sinks and rises near you again after a new marked warning. Portals stay sealed
during the fight, as with any boss.

**Reward**: one genuine kill leaves a **reward chest** holding **one bonus
level** (the normal three-card upgrade choice) and **one Cure**, paid when you
open it. The victory milestone/achievement is recorded at the kill itself.
Carried cure capacity stays 1.
Its kill gives no XP of its own and counts neither as "the" boss nor toward
Survival. The scheduled Dune Abomination is still required. The encounter
happens **at most once per run**. A summon that cannot spawn (broken data)
aborts after 10 s of active play, and a Saint lost without a kill gives nothing.

**Exclusivity.** The fight belongs to the same `BossDirector` as scheduled
bosses, so the two never overlap. Summon is refused while a boss warning or
fight is active, while a scheduled boss is due, while an unfinished cistern
trial runs, and when a Survival win is due. The card shows the reason, and
Leave always works. A scheduled boss that becomes due during the optional
fight waits and starts right after it. Slots, stages and Survival timing aren't
consumed or reset.

**Editing data.**
- [`data/insight/thirsting_saint.tres`](data/insight/thirsting_saint.tres): the
  site. It uses `reward_kind = "summon"`, `visual_kind = "mirror"`, rank 3,
  surface only and a global claim. A summon must be `global_claim`.
- [`data/bosses/thirsting_saint.tres`](data/bosses/thirsting_saint.tres): the
  `BossDefinition` (name, movement, warnings, music, `optional_health_scale_cap`)
  and its two `BossAttackPattern`s. `reflection_seconds`/`reflection_sound` set
  the early tell. `VOLLEY` (`kind = 2`) places `pulse_count` discs (at most 4)
  of `pulse_hazard`, at `pulse_ring_radius` from the player's position.
- [`data/enemies/thirsting_saint.tres`](data/enemies/thirsting_saint.tres): the
  body (`is_boss = true`, health 15000 in the x100 unit, radius 0.9). Keep `xp_reward 0` and
  `cure_drop_chance 0`, because the reward comes from the ledger commit.
- [`data/hazards/saint_pool.tres`](data/hazards/saint_pool.tres): the pool disc.
- The boss behaviour is in
  [`scripts/enemies/thirsting_saint.gd`](scripts/enemies/thirsting_saint.gd). It
  extends the Dune Abomination's tested state machine and adds a small
  REFLECTION -> STRIKE tell stage.

The Insight ledger records `insight.thirsting_saint` when you summon (this
hides the mirror) and `insight.thirsting_saint.victory` when the reward is paid.
Both are in RunState snapshots. One ledger slot is reserved at summon, so the
victory can always be recorded. Summon needs room for two entries.

**Debug (World tab).** Set Insight stage 3, then use:
- *Visit mirrored oasis*: opens the real Summon/Leave modal.
- *Summon Saint*: visits, then submits the real Summon.
- *Saint: next legal attack = …*: picks the next attack. The on-screen and
  range gates still apply.
- *Defeat current boss*: a real kill with the real reward.
- *Lose Saint without a kill*: removes the actor. Status becomes LOST, with no
  reward.
- *Reset encounter*: a fresh seeded fixture run. A ledger entry is never edited.

Inspect shows `optional_boss` (source ledger id, status, waiting regular boss,
reservation, counters) and `optional_rewards`.

**Audio.** The fight plays the original loop **"Mirage Litany"**
(`thirsting_saint`), rendered in code and appended last to
`SoundBank.MUSIC_CUES`, with `saint_*` cues for warning, reflection, both
telegraphs and attacks, pool burst, hit, death, emerge and burrow. These share
the existing boss voice groups and throttles. Music/SFX volumes, pause and
upgrade ducking, area music restoration after the fight and result-music
priority work as for the normal boss.

## Unlockable Ultimates

**Status: playable prototype.** Every number below is a prototype starting value or a user-approved revision, not balance calibrated against real player runs. All of them live in ONE table, [`scripts/ultimates/ultimate_catalog.gd`](scripts/ultimates/ultimate_catalog.gd) (`TUNING`). Ownership, eligibility, attribution and cancellation rules: [Ultimates](docs/ARCHITECTURE.md#ultimates); native test commands are in [`tests/README.md`](tests/README.md#unlockable-ultimates).

**Choosing.** Open **Loadout** from Character Select with **M** or the controller west face button (**Square / X**). The compact summary shows the equipped option, the global Coins and the character's Skill Points. The dialog offers **No Ultimate** (default) and the character's two options with square artwork slots, plus the wallet readout. Locked options explain their condition and reveal their full description on focus. Start cannot launch a run while the dialog is open; Done or Back closes it and restores focus. The choice remains fixed for the run, and unlocks never equip themselves. The dialog's right column also holds the character's passive slots (see [Passives](docs/ARCHITECTURE.md#passives)).

**Using.** One charge at a time: 90 seconds of active combat (playing, not secured, alive, at least one living targetable enemy in the area) fill it; every regular direct weapon kill adds 0.25 s, at most 30 s per charge. Pauses, choices, travel and the secured finale charge nothing. Press **Ultimate** (Q / right stick press, rebindable) when the HUD line says READY. While an effect runs nothing recharges. Travel ends a running effect (the charge is not refunded). The secured finale and the result end it for good.

| Character | First (Skill Tree: 6 points after Weapon Damage 1) | Second (Skill Tree: 8 points after Walking Speed 1) |
|---|---|---|
| Gunslinger | **Sun Lance**: a 5 s steerable barrage of real sun lances (12 volleys/s x 5 lances in a +-20 degree fan, 90 m/s, 22 m; 2/3 D per shot, at most 40 D per target), independent of Split Shot, walls stop the lances, the normal trigger pauses | **Gravity Core**: one orb, 7 s, 2 m/s forward, radius 4 m, 0.5 D per 0.25 s to at most 16 targets, pull 3 m/s (elites 25 %, bosses never) |
| Scattergunner | **Crossfire**: 10 s; every pellet strikes at once with no weapon range (an unobstructed aimed enemy is always hit), and each regular trigger that strikes its aimed body adds one impact cluster of six finite crossing lines around that impact (a miss shows them 12 m ahead without damage), 0.3 D per hit on the other targets, each target once per trigger, at most 12 targets (3.6 D) per trigger, walls stop pellets and lines | **Dragon Breath**: 8 s; incendiary report and flaming pellets; each trigger ignites up to 3 struck enemies (3 s, 0.15 D per 0.5 s), immediate spread of 2 weaker burns within 2.5 m, plus a once-only death burst of 3 weaker burns within 3 m (fresh targets first), at most 32 burns |
| Desert Reaper | **Titan Scythe**: 18 s; reach and model x2.5, arc x1.35 (max 300 degrees), swing damage x1.25 | **Last Harvest**: nine aimed 8 m cutting dashes (0.125 s each), 2 D per target and dash (up to 18 D on one target), immune to every hit for the whole sequence |

D is the character's normal weapon budget of one trigger or swing at activation (Shotgun: the whole volley, never per pellet).

**Look and sound.** All six Ultimates are drawn as pixel art by one batched view per run ([`ultimate_pixel_fx.gd`](scripts/presentation/ultimate_pixel_fx.gd), [`ultimate_pixel_art.gd`](scripts/presentation/ultimate_pixel_art.gd)) and use the existing synthesized cues (no dedicated cue id). The Sun Lance, Crossfire and Last Harvest mechanics above are user-approved; the Sun Lance rate is a prototype default. Presentation never changes a gameplay number; see [Ultimates](docs/ARCHITECTURE.md#ultimates).

**Coins and Skill Points.** A legacy 15-level character mastery in older profiles is converted once into the permanent economy. Global Coins: an eligible kill has a 5 % chance to drop ONE golden 20-Coin pickup where the enemy fell (about 1 Coin per kill on average); it is credited only when you walk within 1.75 m of it (7 m while a Resonance Gland is active) and never expires during the run. A verified regular boss's reward chest holds its 100 Coins (paid when you open it, also during a Timed Survival finale's reward walk); the Cistern chest pays 100 Coins + 2 Skill Points. Kills, time and boss kills pay no Coins by themselves, and uncollected pickups or unopened chests are never paid automatically. Skill Points for the played character: 1 per 150 kills, 1 per 180 qualified seconds, +2 per boss, with exact fractions kept across runs and no per-run cap. Qualified time needs a recent direct weapon hit AND recent real input (held fire counts). Lost runs keep their earnings; facts are checkpointed live and never counted twice. Details: [Meta economy](docs/ARCHITECTURE.md#meta-economy) and [Coin rewards](docs/ARCHITECTURE.md#coin-rewards).

**Skill Trees.** The **Skill Tree** button next to Loadout in Character Select opens one small tree per character (tabs for all three). Each tree's core has five nodes: Weapon Damage (+2/+4/+6 %), Walking Speed (+1/+2/+3 %) and Shard Magnet (+5/+10/+15 % Mutation Shard collection radius, also with Resonance, at most 8 m), each for 1/2/3 Skill Points per rank, and the character's two Ultimates (6 and 8 points, each needing rank 1 of its branch). Only that character's points are spent; Coins never. Bonuses apply from the next run and never change a run in progress. **Free Respec** returns exactly the points paid (after a confirmation that names the refund); Ultimates kept from earlier progress stay. Each tree also sells one equipable passive and three character-stat nodes (Vitality, Armour, Fortune). Details: [Skill trees](docs/ARCHITECTURE.md#skill-trees).

**Ultimate kills.** They are real kills (count, XP shard, drops, achievements, the kill Skill Point units and the Coin drop roll of a regular enemy, once), but never charge an Ultimate and never trigger Soul Harvest, Bleeding Edge spread, Powder Mark blasts, Shrapnel or Heavy Impact.

**Tests.** `tests/regression/ultimates_models.gd`, `ultimates_gameplay.gd`, `ultimates_load.gd`, the visual fixture `tests/visual/ultimates_visual.gd` and the pixel-presentation suites `tests/regression/ultimate_pixel.gd`, `tests/visual/ultimate_pixel_visual.gd` and `tests/audio/ultimate_pixel_audio.gd`; see [`tests/README.md`](tests/README.md).

## Meta progression

**Playing.** Open **Progress** on the title screen or in the pause menu. The **Achievements** tab lists every achievement with its artwork on the left (the earned or the locked image, shown as authored), its exact rule, `value / goal` progress and any achievement it still needs. The **Content** tab lists each character and starting world: available from the start, unlocked, or locked with its requirements. A short notice in the top-right corner announces a newly earned achievement; it never takes focus or pauses anything. Today every character and the Desert Dunes are available from the start; the only permanent stat bonuses are the ones bought in the character Skill Trees.

**What counts.** A run counts as completed when it reaches its result screen (victory or defeat); Restart, Back to Title and quitting mid-run never add a completed run or a win. Genuine kills (in total, Carrion Vultures, Burrowing Scorpions, the Desert Dunes bosses) and the active Endless time count immediately while you play and stay counted if you leave the run. Three verified milestones count at once and stay counted even if you then leave the run: clearing the cistern trial, defeating the summoned Thirsting Saint (its real reward commit), and accepting the Forgotten Shelter's blessing (with the identity you had). Five-minute Survival wins require 5:00 and the genuine Dune Abomination finale kill. Survive 15 Min has a separate victory metric: 15:00 and its genuine finale kill (the Pursuer on the Desert Dunes, the regular Gravekeeper in the Necropolis). The verified Pursuer victory also commits its existing achievement and Necropolis unlock immediately in either allowed mode; the Necropolis' regular finale never does. Endless has no run victory. Runs started from the debug arena never count. Ordinary F5/F6 play in the editor does count.

**Owner and files.** The [`GameProgress`](scripts/progression/progression_service.gd) autoload owns the profile in `user://profiles/local/profile.json` (versioned JSON with a backup copy and recovery); an opted-in Steam build uses `user://profiles/steam_<SteamID64>/profile.json` instead (see [Steam build (optional)](#steam-build-optional)). Gameplay only reports facts. The ownership, fact boundaries and commit rules are in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md#meta-progression-facts); the profile sections and their migrations are summarized in [Meta economy](docs/ARCHITECTURE.md#meta-economy), [Skill trees](docs/ARCHITECTURE.md#skill-trees), [Shared progression](docs/ARCHITECTURE.md#shared-progression) and [Passives](docs/ARCHITECTURE.md#passives).

| Shipped achievement | Rule |
|---|---|
| First Steps | Reach the result screen of any run, win or lose. Leaving through Restart or the title screen does not count. |
| Dune Survivor | Win a Survive 5 Min run: survive 5:00 and slay the Dune Abomination. |
| Abomination Slayer | Slay a Desert Dunes boss, the Dune Abomination or the Gravebound Pursuer, in any mode. The kill counts immediately. |
| Into the Depths | Clear all waves of the cistern trial in the Sunken Cistern. |
| Mirror Breaker | Summon the Thirsting Saint at the Mirrored Oasis and defeat it. |
| Seasoned Survivors | Win Survive 5 Min runs with 2 different characters. |
| Full Roster | Win Survive 5 Min runs with 3 different characters (after Seasoned Survivors). |
| Sand Sweeper | Defeat 1000 zombies in total. Each kill counts immediately, even if you leave the run early. |
| Restless Dead | Reach the result screen of 10 runs, win or lose. |
| Long Night | Survive 10:00 in a single Endless run. It is earned the moment the run timer reaches 10:00. |
| Grounded | Defeat 25 Carrion Vultures in total. Each kill counts immediately, even if you leave the run early. |
| Dug Out | Defeat 25 Burrowing Scorpions in total. Each kill counts immediately, even if you leave the run early. |
| Someone Was Here | Accept the blessing of the Forgotten Shelter, a rare place on the desert surface. |
| Two Ways Home | Accept the Forgotten Shelter's blessing once as a Human and once after mutating, in separate runs (after Someone Was Here). |
| The Hunter Becomes the Hunted | Defeat the Gravebound Pursuer on Desert Dunes in Endless or Survive 15 Min; unlocks the Necropolis. |
| Grave Survivor | Win Survive 15 Min: reach 15:00 active time and genuinely defeat its Pursuer finale. |

### Add an achievement

Achievements are data. A new achievement on an **existing metric** needs no code.

1. **Pick a metric** from the supported list (`ProgressMetrics.KINDS` in [`scripts/progression/achievements/progress_metrics.gd`](scripts/progression/achievements/progress_metrics.gd)):

   | Metric | Kind | Changes when |
   |---|---|---|
   | `runs_completed` | counter | a run reaches its result screen |
   | `enemies_defeated` | counter | immediately: each verified kill |
   | `scheduled_bosses_defeated` | counter | immediately: each verified scheduled boss kill |
   | `dune_bosses_defeated` | counter | immediately: Dune Abomination or Gravebound Pursuer kills |
   | `survival_victories` | counter | run end: a verified Survival win |
   | `survival_victory_characters` | set of character ids | run end: verified Survival win |
   | `completed_run_characters` | set of character ids | run end: any finished run |
   | `endless_best_seconds` | best | immediately: longest active Endless time in whole seconds |
   | `cistern_trials_cleared` | counter | immediately: verified trial clear |
   | `optional_boss_victories` | counter | immediately: verified optional boss reward |
   | `optional_bosses_defeated` | set of boss ids | immediately: same (`thirsting_saint`) |
   | `carrion_vultures_defeated` | counter | immediately: each genuine Carrion Vulture kill |
   | `burrowing_scorpions_defeated` | counter | immediately: each genuine Burrowing Scorpion kill |
   | `forgotten_shelter_completions` | counter | immediately: verified Forgotten Shelter reward |
   | `forgotten_shelter_identities` | set of identities | immediately: same (`human`, `mutated`) |

   A counter or best reaches `goal`. A set counts distinct entries, or, with a `subject`, counts 1 when that entry is present (then `goal` must be 1). For a statistic that is not listed (x wins, x kills of one enemy, distinct ids, a best per run), register a data-only `AchievementTracker` in the catalog's **Trackers** array and use its id as the metric; worked examples are in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md#achievement-foundation).
2. **Create the resource** `data/progression/achievements/reaper_survivor.tres` (FileSystem dock: duplicate an existing achievement and edit it in the Inspector, or write it as text):

   ```ini
   [gd_resource type="Resource" script_class="AchievementDefinition" format=3]

   [ext_resource type="Script" path="res://scripts/progression/achievements/achievement_definition.gd" id="1_achievement"]

   [resource]
   script = ExtResource("1_achievement")
   id = &"reaper_survivor"
   display_name = "Harvest Moon"
   description = "Win a Survive 5 Min run as the Desert Reaper."
   metric = &"survival_victory_characters"
   subject = &"desert_reaper"
   goal = 1
   prerequisites = Array[StringName]([&"survival_victory"])
   platform_api_name = "ACH_HARVEST_MOON"
   ```

   - `id`: a new stable lowercase id. It is the key in every player profile: never rename or reuse it once released. To retire an achievement, remove it from the catalog; profiles keep the old id untouched.
   - `description`: state the **exact** rule the player must meet.
   - `prerequisites`: optional achievement ids that must be earned first (no cycles).
   - `platform_api_name`: optional UPPER_SNAKE_CASE storefront name starting with `ACH_` (the Steam API name). Only an opted-in Steam build uses it; with `goal` above 1 that build also writes the progress stat `STAT_` + the name without `ACH_`, which must be published too (see [Steam build (optional)](#steam-build-optional)). A published name must never be renamed. Leave it empty for local-only achievements.
3. **Register it**: open [`data/progression/progression_catalog.tres`](data/progression/progression_catalog.tres) and append the file to the **Achievements** array (Inspector: add an element, drag the `.tres` in). In text form that is one `[ext_resource ...]` line plus one `ExtResource("...")` entry at the end of `achievements = Array[ExtResource("2_achievement")]([...])`. Array order is the display and evaluation order.
4. **Translate**: set `display_name` and `description` to message keys (for example `progress.first_steps`). Add each key with its English text as a `msgid`/`msgstr` pair (no `msgctxt`) to [`localization/en.po`](localization/en.po), and with its translation under the same `msgid` to `de.po` and `pl.po`. Keep any `{placeholder}` unchanged. `tests/validation/text_catalog.gd` fails if a data text field is not an `en.po` key or if `de.po`/`pl.po` miss an entry.
5. **Test** it in a suite (pure models, no files written):

   ```gdscript
   var catalog := load("res://data/progression/progression_catalog.tres") as ProgressionCatalog
   check(catalog.validate([&"gunslinger", &"scattergunner", &"desert_reaper"]).is_empty(), "catalog is valid")
   var profile := ProfileData.create(ProfileOwner.local_owner())
   ProgressMetrics.apply_run_result(profile, {"character_id": &"desert_reaper", "mode": &"survival",
   	"victory": true, "survival_requirement_met": true, "elapsed": 300.0, "kills": 90, "bosses_defeated": 1})
   var grants := ProgressionRules.evaluate(profile, catalog)
   check(grants.achievements.has(&"reaper_survivor"), "the new achievement is earned by its rule")
   ```

   Then run `tests/regression/progression_profiles.gd` (it validates the shipped catalog) and `tests/validation/presentation_validation.gd` (catalog coverage).
6. **Check the UI**: F5, open **Progress**: the new row shows its locked artwork (an empty frame until step 7), `Progress: 0 / 1` and its rule. Earn it in an ordinary run (the debug arena never counts); the notice appears once and the row turns to **Earned**. An existing profile that already meets the rule earns it quietly on the next start.
7. **Artwork (optional, any time later)**: put the reviewed pair at `assets/ui/achievements/<platform_api_name>_ACHIEVED.png` and `_UNACHIEVED.png` and drag them onto **Achieved Icon** and **Unachieved Icon** (set both or neither). The Progress row's 64 px frame shows the image of the row's state exactly as authored (aspect kept, nearest filtering, never dimmed); the reward reveal's related strip shows the achieved image. Without a pair, the single **Icon** field is a fallback that is dimmed while unearned; leaving everything empty is valid. Artwork never changes the stable id or the `platform_api_name`.

**Automatic:** evaluation, idempotent grants across reloads, the Progress row, the notice, saving, debug-run exclusion and the optional platform mirror. **Data only:** a catalog `AchievementTracker` (verified kills, verified wins, or a fact a system reports through its `AchievementReporter`). **Needs code:** a brand-new metric (an entry in `ProgressMetrics.KINDS` plus how a fact changes it) or a brand-new fact. A kill counter for another enemy is the smallest case: one `KINDS` entry plus one `ENEMY_KILL_METRICS` entry (see [Achievements for new content](#achievements-for-new-content)). New counters and sets are additive: old profiles load unchanged, with no schema migration. A new verified milestone is reported by its owner: a `RunEncounter` calls `commit_milestone(&"<id>")` right after its own once-only reward reservation (as `CisternChallenge` does), the id is added to `ProgressMetrics.MILESTONES`, and `ProgressMetrics.apply_milestone` maps it to a metric. Never report a milestone from a debug command, a failed or aborted outcome, or a status change.

### Add a character or starting-world unlock rule

Unlock rules lock **selectable content** behind achievements. They are enforced at the selection and run-start boundaries: Character Select disables a locked character's card, refuses Play and replaces a remembered locked character; the world selection shows a locked starting world with its explanation and refuses to confirm it (a remembered one is never replaced silently); the Arena's start gate replaces a locked character before the run begins and refuses a starting world that cannot start or that it does not serve. Only the explicit debug fixture can bypass a lock (never content readiness), and that run then counts for nothing.

**Lock a character** (the character must already exist; see [Add or edit a character](#add-or-edit-a-character)):

1. Create `data/progression/unlocks/character_dust_ranger.tres`:

   ```ini
   [gd_resource type="Resource" script_class="UnlockDefinition" format=3]

   [ext_resource type="Script" path="res://scripts/progression/unlocks/unlock_definition.gd" id="1_unlock"]

   [resource]
   script = ExtResource("1_unlock")
   id = &"character.dust_ranger"
   target_kind = 0
   target_id = &"dust_ranger"
   default_available = false
   required_achievements = Array[StringName]([&"survival_victory"])
   ```

   - `target_kind`: `0` = CHARACTER (`target_id` is the `CharacterDefinition.id`), `1` = STARTING_MAP (`target_id` is a `MapDefinition.id`).
   - `default_available = true` with no requirements means available from the start (the shipped rules in `data/progression/unlocks/` are like that). A locked rule needs at least one existing achievement; once all are earned, the unlock is recorded under `id` and never revoked.
   - `id`: stable, `character.<id>` or `starting_map.<id>` by convention; never reuse it.
2. **Register it**: append it to the **Unlocks** array of [`data/progression/progression_catalog.tres`](data/progression/progression_catalog.tres) (one rule per target).
3. **Translations**: none needed. The Content row uses the character's own `display_name` and the requirement names come from the achievements.
4. **Check the UI**: on a fresh profile the Character Select card is disabled and reads "Locked. Requires: Dune Survivor"; **Progress > Content** shows the same. After earning the requirement in an ordinary run, the card becomes selectable.

**Lock a starting world.** A starting world is a map a run can **begin** in. Today the only one is the Desert Dunes (`data/maps/desert_dunes.tres`, `id = &"desert_dunes"`), the Arena's home map. The Sunken Cistern map (`id = &"sunken_cistern"`) is an area reached by quicksand during a run, not a starting world; never add it to `starting_maps` or lock it (the validator refuses that), or the Cistern route could break. `MapDefinition.id` is also different from `AreaDefinition.id` (`surface`, `cistern`).

1. Give the new map a stable `id` in its `MapDefinition`, and append it to the **Starting Maps** array of the catalog.
2. Add an `UnlockDefinition` with `target_kind = 1` and `target_id` = that map id, then register it as above.
3. It appears in the world selection automatically, with its lock or in-development state (set `content_ready = false` while its content does not exist; it is then never startable, even when earned). A confirmed world can start only through an arena whose `map` export is that `MapDefinition`; any other arena refuses the run as "not served" and returns to the Title, so wiring the new world to its own arena scene is a separate content step. See [Menu flow and starting worlds](#menu-flow-and-starting-worlds).

**Test example** (test-only future content, never listed by the real menus):

```gdscript
var catalog := ProgressionCatalog.new()
catalog.achievements = (load("res://data/progression/progression_catalog.tres") as ProgressionCatalog).achievements.duplicate()
var rule := UnlockDefinition.new()
rule.id = &"character.dust_ranger"
rule.target_kind = UnlockDefinition.TargetKind.CHARACTER
rule.target_id = &"dust_ranger"
rule.default_available = false
rule.required_achievements.append(&"survival_victory")
var rules: Array[UnlockDefinition] = [rule]
catalog.unlocks = rules
var profile := ProfileData.create(ProfileOwner.local_owner())
check(not UnlockPolicy.is_available(catalog, profile, UnlockDefinition.TargetKind.CHARACTER, &"dust_ranger"), "locked")
ProgressMetrics.apply_run_result(profile, {"character_id": &"gunslinger", "mode": &"survival", "victory": true,
	"survival_requirement_met": true, "elapsed": 300.0, "kills": 50, "bosses_defeated": 1})
ProgressionRules.evaluate(profile, catalog)
check(profile.has_unlock(&"character.dust_ranger"), "unlocked once by the real rule")
```

To exercise real scenes with a lock, hold a lease with a test catalog before creating any scene: `root.get_node("GameProgress").begin_debug_lease({"catalog": catalog})` (see `tests/regression/progression_wiring.gd`).

**Automatic:** the card lock, Play refusal, safe fallback, the world card and its Confirm refusal, run-start gate, Progress row and requirement text. **Needs real content:** the character itself (definition, catalog append, art) or the starting world (map, area wiring, the arena that serves it).

### Debug and tests

Test suites and the debug arena hold `GameProgress.begin_debug_lease()`: a temporary in-memory profile replaces the real one until `end_debug_lease()`, and nothing reaches `user://profiles/`. Notices are off under a lease unless it passes `{"notifications": true}`. A lease never sends anything to Steam. See [`tests/README.md`](tests/README.md).

## Steam build (optional)

Every build is **offline by default**. The optional Steam mirror in [`scripts/platform/steam/`](scripts/platform/steam/) uploads local achievements and eight progress stats, and keeps one profile per Steam account for Steam Auto-Cloud. It is **disabled** unless a build opts in. The repository contains no Steamworks SDK, no GodotSteam binaries, no app id file and no app id. It has been verified only against a scripted fake backend; **no live Steam test has been done**. The full guide, including the partner-site checklist, is in [`docs/STEAM_INTEGRATION_PLAN.md`](docs/STEAM_INTEGRATION_PLAN.md).

**Enabling it**
1. Install the GodotSteam 4.x GDExtension yourself into `addons/godotsteam/` (a reviewed, pinned release; see the guide). In GodotSteam's own project settings, leave automatic initialization and embedded callbacks **off** and its app id at 0: the game initializes Steam itself and pumps the callbacks from `GameProgress`, every frame and also while paused.
2. Set the two game settings, ideally only for a Steam export preset through feature-tag overrides (for example `undead_dunes/steam/enabled.steam=true` with a custom feature `steam`):

   | Project setting | Default | Meaning |
   |---|---|---|
   | `undead_dunes/steam/enabled` | `false` | `true` loads the Steam adapter at startup |
   | `undead_dunes/steam/app_id` | `0` | your real Steam app id (positive 32-bit; 0, 480 and non-integers are refused) |
3. Start the game with the Steam client running and signed in. No command-line flag, environment variable or app id file is used.

If anything is missing (setting off, no or invalid app id, extension not installed, Steam not running, initialization refused, another app or account reported), the game runs offline on `user://profiles/local/` for the whole session.

**What it does**
- **Profile:** with a verified account, the game uses `user://profiles/steam_<SteamID64>/profile.json` before anything is loaded. The local profile is never uploaded, merged or migrated, and a running session never switches to another account. A file of another account in that folder is shown read-only and nothing is sent.
- **Achievements:** a local grant calls `setAchievement` immediately; one `storeStats` follows at the next frame for all unlocks of that frame. An unlock counts as confirmed only after Steam's matching "stats stored: OK" callback. Failed or missing answers are retried with a bounded backoff (2 s up to 5 min, pausing after 6 failures). Locally earned achievements from older profiles are uploaded once after startup.
- **Progress stats:** each achievement with a goal above 1 writes the INT stat `STAT_` + its API name without `ACH_`. The value is absolute and only rises, and it is held at goal - 1 until the achievement is earned locally (Steam would otherwise unlock it by itself). Stat-only changes are stored at most every 120 s, at run results, milestones, when leaving a run and at exit.

  | Stat | Achievement | Range |
  |---|---|---|
  | `STAT_SEASONED_SURVIVORS` | `ACH_SEASONED_SURVIVORS` | 0..2 |
  | `STAT_FULL_ROSTER` | `ACH_FULL_ROSTER` | 0..3 |
  | `STAT_SAND_SWEEPER` | `ACH_SAND_SWEEPER` | 0..1000 |
  | `STAT_RESTLESS_DEAD` | `ACH_RESTLESS_DEAD` | 0..10 |
  | `STAT_LONG_NIGHT` | `ACH_LONG_NIGHT` | 0..600 |
  | `STAT_GROUNDED` | `ACH_GROUNDED` | 0..25 |
  | `STAT_DUG_OUT` | `ACH_DUG_OUT` | 0..25 |
  | `STAT_TWO_WAYS_HOME` | `ACH_TWO_WAYS_HOME` | 0..2 |

  The other eight achievements (`ACH_FIRST_STEPS`, `ACH_DUNE_SURVIVOR`, `ACH_ABOMINATION_SLAYER`, `ACH_INTO_THE_DEPTHS`, `ACH_MIRROR_BREAKER`, `ACH_SOMEONE_WAS_HERE`, `ACH_HUNTER_BECOMES_HUNTED`, `ACH_GRAVE_SURVIVOR`) have no stat.
- **Never:** nothing is imported from Steam into the profile (a Steam-only unlock grants nothing locally). No writes come from debug sessions, debug fixtures or tainted runs. Delete Savegame removes only the account's own profile files and does not reset Steam.

**Valve setup (partner site, to verify in a private beta branch)**
- *Stats & Achievements:* the 16 API names above with the reviewed icon pairs, the eight INT stats (set by Client, increment only, min 0, max = the goal) each linked as its achievement's progress stat; publish.
- *Steam Cloud, Auto-Cloud:* root `WinAppDataRoaming`, subdirectory `Godot/app_userdata/Undead Dunes/profiles/steam_{64BitSteamID}`, pattern exactly `profile.json`, not recursive. Root overrides: Linux/Steam Deck `LinuxXdgDataHome` with `godot/app_userdata/...` (lowercase), macOS `MacAppSupport`. Quota: e.g. 1 MiB and 4 files.
- The resulting folders are `%APPDATA%\Godot\app_userdata\Undead Dunes\profiles\steam_<id>\` on Windows, `~/.local/share/godot/app_userdata/Undead Dunes/profiles/steam_<id>/` on Linux/Steam Deck and `~/Library/Application Support/Godot/app_userdata/Undead Dunes/profiles/steam_<id>/` on macOS. Backups, temporary and deletion files and the settings files are deliberately not synced.
- Verify with two machines that a conflict prompt appears after offline play on both (the game does not merge copies; the copy not chosen is replaced) and that Delete Savegame also removes the cloud copy.

**Limitations:** no live verification yet; GodotSteam method and signal names follow version 4.x research and must be checked against the installed version; no `restartAppIfNecessary`, overlay pause, Steam Input glyphs or rich presence; Steam unavailable at startup means offline until the next launch.

**Testing:** `tests/regression/steam_progress.gd` (adapter and real `GameProgress` paths against `tests/fixtures/fake_steam_api.gd`) and `tests/regression/platform_seam.gd`; no network, no SDK. See [`tests/README.md`](tests/README.md).

## Debug arena

**How to start it:**
- In the editor, open [`scenes/debug/debug_arena.tscn`](scenes/debug/debug_arena.tscn) and press **F6** (Run Current Scene).
- Or from the command line: `godot --path . -- --debug-arena`. This is honored only in debug builds and only once per process. The Title screen forwards to the fixture.

**What resets:**
- *Reset fixture* applies the Fixture fields and rebuilds a fresh arena. Map, mode, start area, character and that character's Ultimate are validated together first. An impossible combination (the Sunken Cistern on the Necropolis, another character's Ultimate) changes nothing, and the status line names the fix.
- The default seeds are fixed (101, 202 …), so runs are repeatable. Set a seed to 0 to make it random. The combat crit/proc stream is derived from the upgrade seed.
- Every reset starts with both **Godmode switches** ("no new damage", "no fatal infection") **OFF** and **normal enemy spawning OFF**.

**Tabs:**

| Tab | Use it for |
|---|---|
| Fixture | Map (Desert Dunes or Necropolis, locked or not), mode (Endless, Survive 5 Min, Survive 15 Min), start area, character, that character's Ultimate (locked ones too), seeds, start clock, start level, slow motion (0.1–1.0×), *Clock +10 s / +60 s / +300 s*, *Continue clock* |
| Combat | Godmode, normal spawning, spawn rate (0.25–3×) and live enemy limit (1–240), spawn 1–12 enemies off-screen or at the next floor click (every ordinary enemy file, including the specialists, the Scarab, the Necromancer and the Demi-mutated Reaper), specialists attack at the next legal moment, safe clear of ordinary enemies, boss events by stage (start, relocate, defeat), grant XP or the next level, apply a specific upgrade rank |
| Bosses | Start a real boss of the current world: Dune Abomination, Gravebound Pursuer, Thirsting Saint (Desert), Gravekeeper, Forgotten King (Necropolis). Bring the boss to 45 % (phase 2 / enrage) or 10 % with a real hit, relocate, defeat (real kill) or remove (lost, no reward) |
| Hero | Charge, trigger and reset the equipped Ultimate through the run's real controller, refresh dash and attack cooldowns, raise the level (real choices) |
| World | Desert content: set cures, drop normal/boss/rescue cures, simulate or clear infection, set the countdown and episode counter, oasis and blessings, defeat the current cistern wave, discover/open/travel quicksand, force a failed area load, Insight sites and the optional Thirsting Saint (visit/summon/attack choice/defeat/lose/reset), the Forgotten Shelter (reveal now, visit), start a Runner ring now, step the clock to the next timed event |
| Necropolis | Reveal the Cursed Sarcophagus, Soul Altar or Catacombs stairs on the west or east loop and use them; finish the Catacombs trial (real clear and return); summon the procession horde from above or below; reveal a royal tomb (west, east, central), open it, or start a quick Forgotten King fight; step the clock to the next Death March |
| Inspect | Read-only JSON snapshot of the live models (5 Hz); `live` lists enemies and cap, reservations, summons, spacing, timeline, Ultimate and ability state |

**Things to know:**
- Commands go through the real game systems. *Grant XP* is a direct debug grant (not a Mutation Shard) and opens the real upgrade modal, and all caps still apply. Spawned enemies that you kill drop real shards. Most commands need active play and are refused while a menu is open.
- Hovering the panel/top bar blocks firing and dashing. A focused panel control also blocks movement, so typing or keyboard navigation does not move the character. Click the game world to release GUI focus.
- Clock jumps advance **only the run clocks**, in 0.1 s steps (up to 20 s of run time per rendered frame). They are not a full physics simulation. They stop at mandatory events (boss warnings and fights, menus, travel, results); resolve the event, then press *Continue clock*.
- World shortcuts skip only time gates (rolls, the shared 45 s event spacing gap, boss relief and look-ahead). One Necropolis site owns the event spacing at a time: use it or let it expire before revealing another. Content that the current map or mode does not host is refused with the fix ("choose that map and Reset").
- Leaving the fixture restores the previous mode, character, starting map, Ultimate choices, time scale and audio levels. Audio, language and input settings are never saved while the fixture runs. Input and language changes made inside the fixture are reverted on exit, through the leases of `GameInput` and `GameLocale`. Inspect also shows the input device state and the locale.
- Fixture runs never count for meta progression: every fixture run is tainted (no statistics, achievements, unlocks or platform requests), and the fixture additionally holds a `GameProgress` lease, so the real profile is untouched. A locked character, starting map or Ultimate chosen in the fixture is allowed there (debug bypass) for the same reason; the fixture never falls back to another world.
- Mouse-only blocks (the panel and the top bar) do not block stick aim.
- Release builds never construct it: the code checks `OS.is_debug_build()` at runtime. The committed Windows preset also excludes `scenes/debug/*` and `scripts/debug/*` (see [Windows export](#windows-export)).

**Manual smoke test for new content:** F6 the fixture, pick the character, spawn the enemy or apply the upgrade rank, and watch the Inspect tab and the Output panel for errors.

## Audio

All sound is **synthesized in code**. There are no audio files.
- [`scripts/audio/sound_bank.gd`](scripts/audio/sound_bank.gd) holds every SFX recipe (the `SFX` dictionary) and the music compositions. [`retro_synth.gd`](scripts/audio/retro_synth.gd) renders them, and the `GameAudio` autoload plays them.
- Resources refer to sounds by ID: weapon `attack_sound`, enemy `spawn_sound` and `death_sound`, boss cues. To add an SFX, copy an `SFX` entry under a new ID and reference that ID. An unknown ID plays nothing and logs a warning once.
- Music comes from `MapDefinition.music_cue` (`desert_combat`, `cistern_depths`, `necropolis`). A non-empty `AreaDefinition.music_cue` overrides it, and `BossDefinition.music_cue` plays during fights (`boss_battle`; the optional Thirsting Saint uses `thirsting_saint`). A world may replace the cue of its regular boss with `MapDefinition.regular_boss_music_cue`: the Necropolis plays `gravekeeper` for every regular boss fight, including Survive 15 Min midbosses and the finale.
- A world may name its own regular boss with `MapDefinition.regular_boss` (assigned to `BossDirector.boss_definition` before `configure()`; empty keeps the Dune Abomination). The Necropolis fights the Gravekeeper (`data/bosses/gravekeeper.tres`, `scripts/enemies/gravekeeper.gd`, tuning in `data/bosses/gravekeeper_tuning.tres`): a locked shovel fan, staged grave portals under recent player positions and a short wall of ghost gates with a guaranteed gap, plus an enrage at half health. See [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md#the-gravekeeper-necropolis-regular-boss).
- Valid music cues are listed in `SoundBank.MUSIC_CUES`. A brand-new track needs a composition, a branch in `render_music()`, and its exact sample-frame length in `get_music_loop_frames()`. Append its cue to the list to preserve the existing background-prefetch priority. A track with a one-shot intro also returns the intro's frame count from `get_music_loop_begin()`; GameAudio then builds one stream that plays the intro once and loops the rest (`get_music_total_frames()` = intro + loop).
- **Result music.** A defeat plays the short `defeat` stinger, then the game-over loop "Bleached Bones" fades in 1.35 s later. A victory result plays the original theme **"Dawn Over the Dunes"** (`victory_results`, D major with a borrowed dark bVI/bVII and minor iv): a 7.18 s intro that opens with the familiar victory motif, then a quieter, seamless 28.73 s loop for reading the results. It starts once, only when the victory result screen is actually shown (never at 5:00, at SECURED, at a boss kill or a chest), plays on the Music bus (Music and Master volume and mute apply), keeps playing under the paused result screen, and stops on Restart or Title. The `victory` SFX stinger is kept for compatibility but no longer played at the result, so the motif is heard once.
- Combat and Identity adds `vulture_*`, `scorpion_*` and `shelter_*` cues. Voices, hits and deaths share the existing enemy groups; warnings use a small `specialist_tell` group (weapon priority, so a crowd never drops a warning); attack events use `specialist_attack`; the Shelter uses its own one-voice groups. Each event plays one cue, never a per-frame loop.
- **Character Skill Audio.** The six character skills and Bleeding Edge have original cues that follow SUCCESSFUL gameplay events only: `blood_path_rush` (Blood Path activation, once per dash), `powder_mark_set` (a target first becomes marked; renewals are silent), `powder_blast` (an explosion is actually resolved; enqueue and overflow are silent), `shrapnel_scatter` (the first shard of one trigger lands; the rest of that trigger's shards are bundled, wall/refused drops are silent), `shrapnel_sting` (a shard really hits), `bleed_rend` (a swing with at least one accepted, effective bleed application: one cue per swing, never per target), `bleed_rend_inherited` (a quieter cue when a death spread really transfers bleed), `steady_ready` (Steady Hand false → true only), `steady_shot` (the consumed trigger's ONE stronger report; with Hot Barrel it plays once at the hot pitch instead of the hot `gun_shot`), `harvest_charge` (a stored charge) and `harvest_swing` (the consuming swing's ONE heavy swing sound, hit or miss, Whirlwind included). Backpedal keeps the ordinary shotgun blast. **Bleed ticks are silent** (the old `bleed_tick` recipe stays callable but is no longer requested). The decorative cues have priority 0, small own groups and `steal_pool = false`: they only take a free voice and can never evict a weapon, UI or warning voice; `steady_shot`/`harvest_swing` keep the weapon's group and priority. Event routing lives in [`character_skill_audio.gd`](scripts/audio/character_skill_audio.gd) (owned by the `CombatController`); the pure effect models only emit signals and never name `GameAudio`. Tests and the listening export: [`tests/README.md`](tests/README.md#character-skill-audio).
- Route playback through `GameAudio`, rather than creating another music owner. SFX recipes define `volume_db`, voice groups and throttling; follow a similar existing entry to avoid overlapping enemy sounds. After editing recipes, stop and relaunch the game (F8, then F5/F6) to rebuild the cached audio; in-game Restart keeps the autoload alive. Title-screen Options changes the live Music/SFX bus volumes. When the game quits, `GameAudio` cancels pending music requests, stops its players and releases its cached streams before joining any music render, so the engine shuts down cleanly.

## Windows export

[`export_presets.cfg`](export_presets.cfg) contains one portable **Windows Desktop** preset. It has no local paths, no signing identity and no secrets, so set the output path in the Export dialog. It exports all resources (including the progression catalog, achievement and unlock resources under `data/progression/` and the Progress screen) and always includes `localization/*.po` and `localization/*.json`. It **excludes** `tests/*`, `docs/*`, `scenes/debug/*`, `scripts/debug/*` and `addons/*`. The `addons/*` exclusion keeps the editor-only Aseprite Wizard plugin out of the packaged game (no game resource uses addon code); the plugin stays enabled in `project.godot` and its files remain in the repository for editing. Player profiles live in `user://` and are never part of an export. Because of these exclusions, the `--debug-arena` route cannot work in an export made from this preset; run the debug arena from the editor (F6). Matching export templates for the exact engine version must be installed in the editor: the official **4.8-stable** templates (`4.8.stable` folder) for the standard, non-.NET build. Templates from 4.7.2 or a 4.8 pre-release don't match. Opening the Export dialog may add default option keys; that is expected. After an export, smoke-test the packaged build with all three characters. The preset does not claim Steam Deck compatibility.

Command line (after installing templates): `godot --headless --path . --export-release "Windows Desktop" <output.exe>`.

## Git and team practice

- `.gitignore` excludes `.godot/` (the editor cache), `/android/`, `/tests/output/` and every local note in `docs/`. Only `docs/ARCHITECTURE.md` is versioned. Never commit generated screenshots or profile fixtures (they stay in `tests/output/`).
- **Do commit:** `.tscn`, `.tres`, `.gd` **with their `.gd.uid` files**, `.gdshader.uid`, `*.import` metadata (e.g. `icon.svg.import`, `*.png.import`), `localization/*.po` and `export_presets.cfg`. **Don't commit** `.godot/` or exported builds.
- Move and rename files **inside the Godot FileSystem dock** so references and UIDs stay valid.
- After tuning a resource, start a fresh run or reset the debug fixture; existing actors and cached weapon stats may still contain their previous snapshots.
- Line endings are normalized to LF by `.gitattributes`.
- Keep commits small, with Conventional Commit messages and code comments in English. For example: `feat(enemies): add sand wraith`, `fix(upgrades): correct long_reach ranks`, `docs: update README`.
- **Tests:** headless and visual suites live in [`tests/`](tests/README.md); there is no CI yet. Import first (`godot --headless --path . --editor --import --quit`), then run, for example, `godot --headless --path . --audio-driver Dummy --script res://tests/regression/core_regression.gd`. Every entry point, its expected summary line and the strict-warning procedure are listed in [`tests/README.md`](tests/README.md). Then do the manual F6 smoke test above.
- Presentation smoke tests: run with `-- --pseudo-locale` to find untranslated or clipped text. Try the game at 640×480, with a controller (connect, disconnect mid-run, a second controller) and with keyboard/mouse.
- New player-facing text gets a message key in `en.po`, `de.po` and `pl.po` (see [Localization](#localization)). To change English wording, edit only its `msgstr` in `en.po`: keys never change with the wording, so code, scenes, data and translations keep matching. Run `tests/validation/text_catalog.gd` before committing text changes.

## Current limitations

- The Gunslinger uses a placeholder capsule. The other two characters have initial rigs. All three have animated weapon sprites. Portrait frames are empty and the UI is a prototype. Desert textures are already included. Aseprite Wizard is installed but no shipped content currently needs Aseprite source-file imports.
- Meta progression is local and offline by default: one profile per session (`local`, or `steam_<SteamID64>` in an opted-in Steam build), achievements, unlock rules and the Progress screen. There is no in-progress run save or resume and no profile selector. The Desert Dunes are available from the start; the Necropolis is playable once earned (Endless, Survive 5 Min and Survive 15 Min). Run statistics need the result screen. See [Meta progression](#meta-progression).
- **Steam:** an optional GodotSteam adapter (achievements, eight progress stats, per-account profile folder for Auto-Cloud) exists but is disabled by default. The project ships no SDK, extension, app id or app id file. It has been tested only against a fake backend, never against a real Steam client, partner site, Linux or Steam Deck. See [Steam build (optional)](#steam-build-optional).
- **Controllers:** behaviour was validated with simulated input events only. No physical Xbox, PlayStation, Nintendo, Steam Deck or generic controller, no Steam Input configuration and no hotplug on real hardware have been tested. This is not a Steam Deck Verified claim. Automatic prompt detection has the limits described in [Controllers and input](#controllers-and-input). Steam action-origin glyphs are not read (the optional Steam adapter covers achievements, stats and profiles only).
- **Localization:** English, German and Polish ship; the two new translations await native proofreading. Other language rows are disabled TODO placeholders. The pseudo locale is a developer tool, not a language. Decimal separators and digit grouping follow the language (German and Polish use a decimal comma); Debug Arena numbers (`%.2f`) always use a decimal point. Engine key names still reach the catalogs as English source text through in-memory aliases (see [Localization](#localization)). Font coverage for non-Latin scripts depends on the OS fallback or a replacement font.
- **Export:** no final standalone Windows EXE is published yet; it is deliberately deferred until user feedback, fixes and remaining assets are integrated, and it requires the matching Godot 4.8-stable export templates.
- The game has two areas, one scheduled boss and one optional Insight boss (the Thirsting Saint). Cistern trial recipes and the debug area choices are still defined in code; debug character choices come from the character catalog.
- Insight tracks, memory caches, the Echo Shrine and the optional Thirsting Saint are implemented. The Forgotten Shelter is the first identity-specific encounter; its reward is identical for both identities by design. The Saint's, the specialists' and the Shelter's visuals are code-built placeholders.
- The Carrion Vulture and Burrowing Scorpion are surface-only; the Sunken Cistern pool and the cistern trial waves are unchanged. The Forgotten Shelter is placed once per run near the player and stays put. In the endless desert you may leave it far behind (there is no edge arrow for it). An oasis or Insight site that appears *later* may be placed near it. When two interaction prompts overlap, a reward chest is opened first, then the Insight site is examined, then the Shelter; one press acts on exactly one of them.
- Reward chests reuse the Memory Cache placeholder model (amber tint) and the existing world prompt; there is no final chest artwork yet. A cistern chest left unopened stays below when you return (the return portal and a toast warn first). The Timed Survival finale chest is collected in the SECURED reward phase (see [Timed Survival events and finale](#timed-survival-events-and-finale)).
- Mutation Shards use a small procedural pixel texture per value tier (four shapes), not final hand-painted art. Their 1.75 m pickup radius and the merge/cap tuning are an initial, conservative choice ahead of the next balance pass; there is no pickup-radius upgrade, only the temporary Resonance Gland (7 m for 30 s).
- The Cure ampoule and the Resonance Gland are procedural pixel art made in code, not final hand-painted art. Glands lying in another area are never carried along; they simply expire there. The gland's rarity follows the ordinary Cure base chances and has not had a dedicated balance pass yet.

- Timed Survival events reuse existing enemies, sounds and code-built placeholder markers (the obelisk is a dark prism inside a purple ring); there is no final event art. The desert's random cacti may still appear inside an obelisk circle after the ground tiles recycle; the circle stays usable. The obelisk zone's pursuit slow (enemies outside the circle chase 30 % slower, i.e. at 70 % of their normal pursuit speed, while you stand inside) has no extra on-screen text or effect beyond the existing ring (no new HUD wording or art was added). Jackal and Vulture orbits are authored circling, not chasing, so they are not slowed. The finish/skip hold reuses the dash binding because no new input action was added.
- **Terrain steering** is local boundary following, not path finding. It routes around single cacti, cactus clusters, finite walls and reachable U-shaped pockets, but it does not back out of dead-end slots narrower than the body plus about 0.7 m (such a "pinched" body waits, then retries), and a target behind an endless or closed barrier is given up for a growing cooldown (1, 2, 4 s) instead of being searched for. The airborne Carrion Vulture is deliberately excluded (flight keeps its rules); its grounded collision capsule can still meet a cactus on the approach.
- The oasis keeps its current code-built site art (final oasis scenery is authored separately). The reward weights (common 100, Fresh Insight and Cleansing Spring 25) and the new blessing values are a first tuning ahead of a balance pass; see [Oasis reward pool](#oasis-reward-pool).

### Planned languages and proofreading

The display order and English planning names live in `localization/languages.json`. Availability comes from actual registered catalogs, never from that metadata. Registering a complete PO for a planned locale enables its existing row automatically. The Windows export preset includes every PO catalog and this JSON registry.

Current TODO entries cover French, Spanish (Spain and Latin America), Italian, Portuguese (Brazil and Portugal), Russian, Ukrainian, Czech, Dutch, Turkish, Chinese (Simplified and Traditional), Japanese, Korean and Arabic. These entries cannot be selected or saved until real translations exist. Complex scripts require font, shaping and layout review before activation.

To proofread, edit only `msgstr` in `localization/de.po` or `localization/pl.po`. Keep `msgid` (the message key), `msgctxt`, named placeholders, printf tokens in their order and stable internal IDs unchanged. Project and controller-brand names intentionally retain their original names. Where a Debug Arena entry names the same thing as a player-facing entry (modes, worlds, Necropolis sites, "No Ultimate"), use the same wording; the text guard checks these pairs. Changes apply through Godot's normal resource reload; reopen or change the language to refresh the display. English developer documentation, logs and diagnostics remain intentionally untranslated; the Debug Arena UI is translated through its `debug.*` keys.

### Discovery and cistern readability

Fading Tracks and Memory Caches are surface-only. The Echo Shrine keeps its existing area permissions. Nearby usable discovery sites show the live interaction glyph, including drawn controller symbols; blocked sites show the reason instead. Reveal notices direct players to the site without spelling out controller button names. Cosmetic cistern water draws before transparent player billboards, while retaining ordinary depth testing against walls.

The shipped live cap is **240 enemies in both areas** (`DirectorRules.SHIPPED_MAX_LIVE_ENEMIES`), including bosses and rescue carriers: the Overworld SpawnDirector default and the Cistern's top pressure tier. 240 is the user-authorized shipped value (300 exceeded the rendering budget in profiling); 300 remains only as an explicit research value (`CANDIDATE_MAX_LIVE_ENEMIES`). A 500-actor technical guard exists only for isolated research harnesses; no gameplay mode, default or data file reaches 300 or 500 (data is clamped to 240). Spawn income and enemy health scale independently. Future surface horde events require a separately authored event budget.

The Progress screen lists earned achievements first, with a gold completion card, a checkmark and a full progress bar. Unfinished achievements retain their counters and show a partial bar. Live refresh preserves the focused achievement when ordering changes, and a language or profile refresh also keeps the scroll position.

Each achievement row reserves a square artwork frame on its left (64 logical px). Every shipped achievement links its reviewed 256x256 pair (`achieved_icon` / `unachieved_icon`, `assets/ui/achievements/<platform_api_name>_ACHIEVED.png` and `_UNACHIEVED.png`): earned rows show the achieved image, locked rows the unachieved image, both exactly as authored. The optional one-icon `icon` fallback (dimmed while unearned) and empty frames remain valid for custom content; the text column sits at the same place with or without art. The frame never takes focus or clicks. The 64 px size is an in-game layout choice, not a Steam requirement; each achievement's stable id and optional `platform_api_name` live in its resource under `data/progression/achievements/`.

### Pixel ground shadows

Player characters, enemies and bosses use the shared two-band, nearest-filtered ground-shadow texture from `scripts/presentation/pixel_shadows.gd`. The surface Sun retains lighting but does not cast soft realtime shadows; cactus artwork keeps its baked pixel shadow. Oasis decoration and the Forgotten Shelter use matching ground shadows. Vulture shadows retain their altitude-dependent size/opacity; buried scorpions and hidden bosses hide their body shadows. These are cosmetic ground-contact shadows, not physically projected silhouettes, and they add no collision or infection sources. Ground shadows draw above cosmetic water and below actor sprites with normal depth testing.

### Lava columns and poison bubbles (pixel hazards)

The Plague Slam (`boss_slam` centre, six `boss_pulse` discs) and the Bloated Zombie's puddle (`infectious_puddle`) are drawn as original, code-generated pixel art in the drop style (`scripts/hazards/hazard_pixel_art.gd`, `hazard_pixel_view.gd`): a 0.10 m cell ground disc with a complete two-cell rim on the real radius (warning plate growing in five steps and a blinking rim; a fully molten or toxic disc while active; a cooled, dull disc while fading), upright 0.055 m-per-texel billboards with tinted outlines (a 2.4 m slam geyser plus five low floor vents, a 1.1 m column per pulse, two to four 4/6/8-texel poison bubbles that grow, pop and splash). The slam geyser stands front-right of the planted boss so its body cannot hide it; every billboard and the ground it covers stay inside its own disc, so the safe ring between centre and pulses stays readable. All frames follow the hazard's own phase clock (12 frames per second), so they freeze with the run, and the first dangerous frame already shows the full eruption. This is presentation only: ids, timings, radii, contact margins, caps, eviction and cue routing are unchanged; other hazards (Saint pools, Pursuer and Grave Quake pieces) keep their previous look. The windup, slam, pulse, puddle hiss and bubble cues were re-voiced with the existing synthesizer; one bubble pop is shown only when the field-wide ambient bubble cue was actually played. The art and sounds are a first pass awaiting visual and listening review.

### Gunslinger attack pixel art

The Gunslinger's attacks are drawn as original, code-generated pixel art in the drop style (`scripts/presentation/gunslinger_pixel_art.gd`, one shared atlas, 0.055 m per texel, tinted outlines, exact eight-direction drawings): a small directed muzzle star per accepted trigger (one widened fan for a whole Split Shot, Hot Barrel's own larger hot star, a stronger star when a stored Steady Hand bonus is spent), a compact steel slug per bullet (hot slugs with a short ember trail; crit adds rose jag tips, a real ricochet turns the rim gold, all three combine), a 7x7 hit accent per real contact (smaller when the bullet pierces on, a jagged rose star on crits), gold sparks at a real ricochet, a flat reticle over a Powder-marked enemy and, at a real Powder explosion, a 24x24 blast with a short dark remnant inside an exact pixel ring of the real radius, plus a discreet foot ring while Steady Hand is ready. Everything is drawn by one bounded, pooled renderer (`gunslinger_pixel_fx.gd`, one draw call, hard budgets; extra decoration is dropped, never a hit) that follows the gameplay clock, freezes with pause and menus and is cleared on travel, the secured finale and the result. The style is frozen into each shot when it is fired from the Gunslinger's pistol, so other characters' shots, Dragon Breath pellets and every gameplay rule are unchanged. A Hot Barrel shot now plays its own hot report (`gun_shot_hot`) instead of the ordinary one; `gun_shot` and `powder_blast` were re-voiced with the existing synthesizer. First pass awaiting visual and listening review.

### Scattergunner attack pixel art

The Scattergunner's attacks use the same drop-style pixel art (`scripts/presentation/scattergunner_pixel_art.gd`, its own shared atlas, 0.055 m per texel, tinted outlines, eight directions) and their own bounded renderer (`scattergunner_pixel_fx.gd`, one draw call, hard budgets, gameplay clock, cleared on travel, the secured finale and the result). Each accepted volley gets one broad amber muzzle star; the real delayed Double Blast volley gets its own smaller star. Every pellet is a compact sprite, and real contacts show small sparks (a reduced fleck when a Breach Shot pellet passes through, at most six new sparks per frame). A confirmed Heavy Impact body collision raises a sand puff with two or three stone chips. Shrapnel Charge shards are small steel sprites with a dark pixel shadow that glint briefly and flash when they really strike. A real Backpedal kicks up a small slip of dust. The style is frozen into each shot fired from the shotgun, so Dragon Breath pellets, other characters and every gameplay rule are unchanged. `shotgun_blast`, `shotgun_pump`, `double_blast`, `shrapnel_scatter` and `shrapnel_sting` were re-voiced, and a quiet `heavy_impact_collision` thump marks confirmed impacts. This is a first pass awaiting visual and listening review.

### Desert Reaper attack pixel art

The Desert Reaper's normal attacks and skills use drop-style pixel art too (`scripts/presentation/reaper_pixel_art.gd` / `reaper_pixel_fx.gd`, bounded and on the gameplay clock, cleared on travel, the secured finale and the result). Each scythe swing draws its exact hit sector (real reach, arc and aim, including Long Reach and Wide Sweep) as 0.1 m ground cells: a pale cutting rim on the real reach, then a short crescent with dark trailing cells. The Whirlwind draws a full cell ring with two sickle accents. A consumed Harvest Swing gets a stronger edge and a short inset afterimage, and a stored charge shows a small steel crescent. Accepted Bleeding Edge applications throw two or three dark-red drops, and a real bleed transfer sends small beads to the recipient. Sand Step kicks up sand at its real start and end, with a few marks along the path it really travelled. Blood Path is a dark-red cell band with stamped drops at its real width and segments, and Soul Harvest shows a short pale wisp at the feet. Titan Scythe, Last Harvest, the hit rules and every gameplay number are unchanged. `scythe_swing`, `whirlwind`, `bleed_rend`, `bleed_rend_inherited`, `sand_step`, `sand_step_ready`, `blood_path_rush`, `harvest_charge` and `harvest_swing` were re-voiced (layers only); bleed ticks stay silent. This is a first pass awaiting visual and listening review.

### Jackal, Vulture and Scorpion attack pixel art

The attack warnings of the Infected Jackal, Carrion Vulture and Burrowing Scorpion are drawn in the drop style too (`scripts/presentation/enemy_specialist_pixel_art.gd` / `enemy_specialist_pixel_fx.gd`; each of these enemies owns one small bounded renderer that runs on its own gameplay clock, freezes with pause and is cleared on death, travel, the secured finale and the result). Ground warnings are 0.1 m cells that always contain the full real lane or circle (at most one cell larger, never smaller), with a dark outline, a bright rim and a fill that counts down the real warning time. The Jackal's lane follows its exact snapshotted direction and lights up fully while it really sprints, and small sand scratches mark the path it actually travelled (walls included). The Vulture shows its fixed circle and its committed approach lane; the circle is active only for the real strike, its landing throws one small sand burst, and the recovery leaves only a harmless sand remnant. The Scorpion's circle is fixed from the moment it digs in, a pixel sand mound and a few pebbles follow its real tunnel, coarse chips mark the harmless emergence and a small sting cut appears only on the real strike (the hidden-time safety exit surfaces without any strike art or sting sound). Bodies, shadows, timings, contact rules, budgets and caps are unchanged; other specialists and bosses keep their markers (the shared marker style is opt-in). `jackal_growl`, `jackal_lunge`, `vulture_warning`, `vulture_dive`, `vulture_impact`, `scorpion_burrow`, `scorpion_warning`, `scorpion_emerge`, `scorpion_rattle` and `scorpion_sting` were re-voiced (layers only). This is a first pass awaiting visual and listening review.

### Dune Abomination charge and Grave Quake pixel art

The Dune Abomination's charge, relocation and Grave Quake are drawn in the drop style too (`scripts/presentation/abomination_pixel_art.gd`, `abomination_pixel_fx.gd` and `abomination_quake_view.gd`; bounded, on gameplay clocks, frozen by pause, cleared on death, travel, the secured finale and the result). Only the Abomination itself opts in, at stage 1 and when escalated; the Thirsting Saint (which has its own presentation, see below) and the Gravebound Pursuer extend its script but never get this one. The charge lane is made of 0.1 m cells and always covers the exact rectangle the sprint can hit. It appears on the first windup frame and fills up as the windup counts down. It lights up fully while the boss really sprints, and coarse sand puffs mark the path the boss actually travelled (walls and the player can stop it early). A small dust kick marks the real start of the sprint. Burrowing shows sand chips sinking into a funnel until the boss is hidden, and every emergence throws chips up. Each Grave Quake piece draws cracks, a rim and a heaved active band only inside its exact arc and the room's walls, so the safe gaps stay completely clear. Small earth slabs and stone chips burst up only while a band is active and collapse into harmless rubble when it fades. An evicted piece disappears at once. Timings, contact, caps, priorities, pattern choice and escalation rules are unchanged. `boss_burrow`, `boss_charge`, `boss_emerge`, `abomination_quake_tell` (still three accelerating drum pounds) and `abomination_quake_strike` were re-voiced (layers only). This is a first pass awaiting visual and listening review.

### Thirsting Saint pixel art

The Thirsting Saint's reflections, Mirror Lunge, Weeping Pools and relocation are drawn in the drop style too (`scripts/presentation/saint_pixel_art.gd`, `saint_pixel_fx.gd` and `saint_pool_view.gd`; bounded, on gameplay clocks, frozen by pause, cleared on death, travel, the secured finale and the result). Only the real Saint opts in (its own script and ids). During the harmless early tell a cyan pixel pilgrim rises from a mirror ripple at every committed point, over a dashed spot that shows the full danger size; when the real telegraph starts it cracks and shatters while the spot stays as a dim footprint. The lunge lane is the exact rectangle the sprint can hit (0.1 m cells, never smaller), drawn from the first tick of the real telegraph with its real fill, and lit while the Saint really sprints. Cyan pilgrim afterimages appear only along the path the body actually travelled, and one small sand skid marks the real end of the sprint (a death before the sprint shows nothing). Each Weeping Pool shows its full danger disc (radius plus contact margin) from its first warning frame with a cyan rim and a growing plate; upright splashes and pointed teardrops appear only while the pool is really active, it settles into harmless damp sand when it fades and disappears at once when evicted. Burrowing shows sand closing over a draining pool; every emergence opens with a cyan ripple. Body, halo, timings, contact, caps, pattern choice and rewards are unchanged. `saint_warning`, `saint_emerge`, `saint_burrow`, `saint_reflection`, `saint_lunge_tell`, `saint_lunge`, `saint_pools_tell` and `saint_pool_burst` were re-voiced (layers only: glass pings, an airy lunge, a bright liquid burst unlike the poison cues, restrained sand). This is a first pass awaiting visual and listening review.

### Gravebound Pursuer pixel art

The Gravebound Pursuer's Grave Cleave, Death Furrow and Burial Ring are drawn in the drop style too (`scripts/presentation/pursuer_pixel_art.gd` and `pursuer_hazard_view.gd`; one small view per hazard piece, built with the piece and freed with it). Only the three exact Pursuer pieces opt in (`pursuer_cleave` sector blade, `pursuer_furrow` bone lane, `pursuer_ring` bone arc); every other hazard keeps its look. Each piece's ground is drawn only inside its exact hit shape and the room's walls, using 0.1 m colour cells cut at the real edge, so ring gaps, the free rings between bands, lane sides and anything past a wall stay completely clear. A piece shows its full footprint from its first warning frame (dark outline, lilac rim, faint violet tint and a motif that grows over the warning: a sweep from the cleave's apex, a crack along the furrow, broken bone dashes along each ring band). It turns saturated violet with a bright rim only while that piece is really active. Bone sickles sweep across the cleave, bone spikes rise in each furrow segment on its own staggered clock, and ribs rise in two drawn steps in each arc ring by ring. A natural fade leaves only a harmless cut remnant or bone-dust rubble; an evicted piece disappears at once. Uprights never stand outside their own piece as seen by the camera; extra decoration beyond the fixed budget (at most six uprights per piece) is dropped and counted, never the ground. Everything follows the HazardField's own phase clock, so it freezes with pause and menus and never runs ahead of the hit model. Timings, shapes, contact, caps, priorities, pattern choice, the phase-2 combo and rewards are unchanged. `pursuer_warning`, `pursuer_emerge`, `pursuer_burrow`, `pursuer_cleave_tell`, `pursuer_cleave`, `pursuer_furrow_tell`, `pursuer_furrow_erupt`, `pursuer_ring_tell`, `pursuer_ring_erupt` and `pursuer_phase2` were re-voiced (layers only: funeral tolls, dry bone knocks, thin blade metal, grave sand; the ring tell has a rising knock-toll rhythm unlike the furrow's crackle); `pursuer_death` is unchanged. This is a first pass awaiting visual and listening review.

### Gunslinger balance pass

The starting pistol fires every **0.45 s** (previously 0.20 s), with **18 m** straight-flight range (previously 64 m). Bullet speed stays 32 m/s; lifetime is 0.5625 s. Quickdraw 5 gives 0.27 s, with a 0.25 s floor for combined rate effects. Long Barrel was later replaced by Hot Barrel (see "Character balance pass"); ordinary shots keep 32 m/s and 18 m. Ricochet keeps its existing bounded hop/lifetime rules; 27 m remains the data straight-flight cap, not a new total chain-distance cap.

Split Shot changes coverage, not the primary volley damage budget: 1 damage is shared as 3 x 1/3, 5 x 1/5 or 7 x 1/7. Heavy Rounds and Mastery increase the budget before division; critical hits, Execution and existing chain rules operate on each fractional hit afterwards. A split bullet is never rounded up to 1 damage. Lower damage per target is intentional; a split fan can require multiple hits to defeat a basic zombie. Scythe tuning is unchanged. The later Shotgun volley-sharing policy is documented below. These values are the first feedback-driven tuning pass and need player feedback before further adjustments.

### Character balance pass

Stable upgrade IDs are kept (no save/test migration); only names, data and descriptions changed.

- **Hot Barrel** (`long_barrel`, Gunslinger, 3 ranks): every 12/10/8 valid trigger pulls fire ONE hot salvo with twice the total damage (Split Shot still shares it across its projectiles) and twice the bullet speed (32 -> 64 m/s, bounded to 2x the ordinary cap and the 64 m/s hard limit) over the same 18 m range. Only real, enabled, unpaused attacks count; projectiles, ricochets and Double Blast never do. The HUD shows the counter and READY; hot shots have a fire trail and a deeper report. Ordinary shots no longer gain speed or range.
- **Pierce then Ricochet**: unchanged order (every pierce first). A bullet that really redirected gets a gold ring and a gold trail (a hot shot keeps its fire trail; a crit keeps its orange core).
- **Heavy Impact** (`stopping_power`, Scattergunner, 3 ranks): knockback 4/6.5/9 as before; a pellet-shoved survivor hurts the FIRST enemy body it slams into for 50/75/100% of a reference pellet (the salvo budget after damage upgrades / 5 base pellets: 1.0 normally, 1.6 with Extra Pellets 3). Per trigger (including Double Blast): at most 3 impacts, once per source, once per target. No recursion, knockback or procs from impact damage.
- **Soul Harvest** (`heavy_slash`, Desert Reaper, 3 ranks): every 8/6/4 scythe kills (direct or the scythe's own bleed) give +25% walking speed for 1.5 active seconds (refresh, not stack; total walk multiplier capped at 1.5 with blessings; dash unaffected). Heavy Slash's knockback bonus is gone; the scythe keeps knockback 6.
- **Sand Step**: the Desert Reaper owns it from the start (3.2 s, 4.5 m, no skill slot). The card improves it to 3.0/2.4/1.8 s and 4.5/5.0/5.5 m and takes a slot when chosen.
- **Bleeding Edge**: a bleeding kill splits its remaining scythe bleed among the 1/2/3 nearest enemies within 3 m (conserved, same tick times; inherited bleed never spreads or counts as a scythe kill). Processing is bounded: 32 pending requests, 2 sources and 6 transfers per physics step.


### Cistern Challenge and escalating swarms

Only Fast Zombies (Runners) and Scarabs inhabit the Cistern. The trial has
three waves: 20 Scarabs + 12 Runners; 20 Scarabs + 6 Runners; 22 Scarabs +
2 Runners + 1 elite Runner. Total: 62 Scarabs / 21 Runners / 83 enemies.
Ordinary pre-clear Cistern scheduling is suspended by the trial; the map's
fallback spawn pool and even its rescue carrier use Runners only. Surface
spawns retain their existing variety with the shipped 240 live cap.

Scarab base stats: 3 HP, 6.5 m/s (7.2 m/s as a Cistern flanker), 20%
knockback resistance, 3 XP, 0.4% cure roll under normal economy gates. It
skitters in quick, irregular zigzags while pursuing, its six legs scuttle
faster the faster it runs, it is always vulnerable and infectious on contact,
and it uses the common pixel shadow. Cistern flankers add short sprints
(+15% for about a third of a second, then at least 2.2 s of recovery) only
while circling to your side or rear, never during a bite.

After clearing the trial, remaining underground refills the Runner/Scarab
population every 7 active seconds TO 30, 60, 120 and 240 (exactly four tiers),
then back to 240 every 7 seconds. Each refill queues only the gap to its tier,
so lost actors are replaced and a full room queues nothing; live plus pending
actors (including a Runner rescue carrier) never exceed the reached tier.
Types alternate and at most eight actors spawn per frame. Existing boss events
suspend pressure. Pause, upgrade modals and travel freeze it; returning to the
surface restores the normal 240 cap/schedule. After returning to the surface,
the quicksand disappears for the rest of the run, preventing a second visit;
travel clears pending spawns. No extra completion rewards.

Trial completion leaves one reward chest beside you holding a bonus level, a
Cure and 100 Coins + 2 Skill Points for the run's character, all
paid when you open it (a full pouch leaves the Cure on the ground as usual;
extra Cure capacity comes only from the permanent Cure Pouch
Shared Skill). The clear
milestone/achievement, the unlocked Return and the post-clear pressure start
immediately; the chest stays available while the pressure runs. The Coins and
Skill Points are paid once per run and only for a genuine (non-debug) run.

### Mutation Shards

Enemy-kill XP is collected, not instant. `scripts/shards/` holds the
run-owned ledger (`MutationShardModel`), the controller
(`MutationShardController`, composed right after the cures) and the original
procedural pixel art (`MutationShardArt`).

- **Drop:** a genuine kill (the enemy's `defeated` signal, accepted by the
  Arena's kill pipeline) drops its actual, director-scaled XP
  (`Enemy.get_xp_reward()`: elites and time scaling included) as one shard at
  the death position, on the floor of the current area. Zero-XP kills (the
  optional boss) drop nothing. Distance cleanup, cap replacement, crowd
  thinning, travel clean-up, secured retirement and replayed callbacks never
  drop or pay anything. Kill counters, Cure drops, the Resonance Gland roll,
  boss bookkeeping, chests and achievements stay on the kill.
- **Pickup:** automatic within **1.75 m** (horizontal) of your feet: the shard
  brightens and flies into you in 0.28 s, then its XP is added. No button,
  click or new binding; no magnet upgrade. A picked-up
  [Resonance Gland](#resonance-gland) widens the radius to 7 m for 30 active
  seconds. One soft pickup tick per frame at most, throttled again by its
  sound group.
- **Look:** four nearest-filtered pixel silhouettes by value, so value reads
  from shape and size: sliver (1-3 XP), shard (4-14), cluster (15-59), mass
  (60+, e.g. bosses or merged crowds). Infected violet tissue/crystal, never
  Cure green. Drawn as one MultiMesh per tier plus one shadow MultiMesh: no
  node, light, physics body or tween per shard.
- **Merging and bounds:** a drop within 1.2 m of a shard adds its XP to it. At
  most 160 shards exist per area; further drops are added exactly to the
  nearest shard (or the area's oldest). XP is never lost, never expires and
  is never granted for dropping.
- **Large values:** a big shard is paid through `RunState.add_xp` in chunks of
  at most 10,000 XP, at most 16 chunks per frame; every queued level opens
  the normal upgrade choice.
- **Freeze:** pause, every choice, travel and results freeze attraction and
  collection; no XP arrives behind a modal. After a result nothing is
  collected (a lost run leaves its shards on the ground).
- **Areas:** shards belong to the area they fell in and are hidden and
  uncollectable elsewhere. Entering the Cistern keeps surface shards where
  they are. When a successful return leaves the Cistern for good (cleared
  trial, home portal retired), its remaining shards are carried next to you
  during the fade and swept into you once play resumes. A failed or rejected
  travel changes nothing.
- **Timed finale:** see [Timed Survival events and finale](#timed-survival-events-and-finale).

### Resonance Gland

A rare world drop: an infected organ with a luminous crystal core that draws
Mutation Shards, usable Cures and other glands in (German *Resonanzdrüse*,
Polish *Gruczoł rezonansu*).
`scripts/resonance/` holds the pure ledger (`ResonanceGlandModel`), the
controller (`ResonanceGlandController`, composed right after the shards) and
the procedural pixel art (`ResonanceGlandArt`).

- **Effect:** walk within **0.75 m** (the Cure trigger footprint; automatic,
  no button) and the Mutation Shard collection radius becomes **7.0 m** for
  **30 active seconds**. A second gland **refreshes** the time to 30 s; it
  never adds time or stacks the radius. It grants no XP itself: only the
  shards it pulls in pay, through the normal bounded drain. When it expires
  the radius returns to 1.75 m; shards already flying still arrive and owed
  XP is still paid.
- **Item pull (same buff, same 7 m, same 30 s):** while Resonance is active,
  ground **Cures** (ordinary, rescue and reward Cures) and other ground
  **Resonance Glands** of your current area also fly to you, visibly, at
  18 m/s along the ground (pixel art and shadow move with them). Nothing is
  granted at 7 m: a Cure is collected only when its normal pickup trigger
  touches you (same heal/store result, sounds, statistics and achievements
  as walking over it), a gland only when it reaches its normal 0.75 m
  pickup reach (it refreshes the buff to 30 s). Only **usable** Cures fly:
  as many as your pouch can use right now (a heal while infected, plus free
  slots). With a full pouch while healthy, Cures stay where they are with
  their normal lifetime; a freed slot or an infection lets them fly on the
  next step. A Cure that becomes unusable in flight stops where it is.
  Chests, Insight sites, the oasis, the Shelter, portals, enemies and
  projectiles are never pulled or opened. Without Resonance nothing is
  pulled (the first gland is still picked up at 0.75 m). When the buff
  expires, items in flight stop where they are (the step is split exactly
  at the expiry) and keep their normal lifetime. Travel cancels every
  flight; items stay in their own area and may be pulled again only if you
  return while still resonant. The carried rescue Cure keeps its usual
  carry. The Timed Survival SECURED phase and the result pull nothing.
- **Drop chance and its own economy:** a genuine ordinary kill (not a boss,
  optional boss or rescue carrier) rolls the enemy's **unscaled**
  `get_cure_drop_chance()`, the same base chance an ordinary Cure roll uses,
  but **independently**: on its own random stream (seeded from the run's loot
  seed through a salted hash, so the Cure's random sequence is never touched),
  never using the Cure roll's result or XP/difficulty multipliers. Its own
  gates, checked before rolling: a **30 active-second** spawn cooldown (ready
  at run start, starting only once a gland really lies on the ground) and at
  most **2 ground glands** across all areas. A full Cure pouch, the Cure
  cooldown and the Cure caps never matter, and glands never suppress or
  replace a Cure (guaranteed and rescue Cures included). The same base chance
  therefore does **not** mean the same number of glands and Cures: each has
  its own gates and its own random sequence. Boss, trial, Insight, chest and
  rescue rewards stay Cures and never include a gland. Despawns, distance
  cleanup, cap replacement, secured retirement, replayed callbacks and
  zero-chance kills never drop one.
- **Ground life:** a gland lies for **20 active seconds** and blinks during
  its last 4 seconds, like other pickups. It belongs to the area it fell in:
  glands of another area keep ageing and count toward the cap but are never
  shown or collected there (they are not carried), so they usually expire.
- **Time:** only PLAYING time counts. Pause, every choice (upgrade, mutation,
  oasis, discovery, encounter), travel and its fades, the Timed Survival
  SECURED reward phase and the result freeze the buff, the ground lifetimes
  and the cooldown. The SECURED finale sweep collects every shard by itself.
  A new run, Restart and Title start without any buff; nothing is saved.
- **Look and HUD:** a wide, fleshy coral organ with a glowing violet-white
  core and a faint flat glow pool on the ground (no light source); clearly
  different from the violet shard crystals and the Cure ampoule. While
  active, the player gets a subtle violet-pink tint (below the Sand Step,
  infection and Soul Harvest cues; immunity blinking is kept) and the side
  panel shows "Resonance Gland: 27s" with a thin bar. The text is rebuilt
  only when the whole second changes. No toast and no locator.
- **Oasis reward:** the oasis card *Resonant Water* starts or refreshes the
  very same buff (same model, radius, item pull, HUD line, tint and freeze) through a
  narrow reward entry point; it never creates, rolls or counts a gland and
  never touches the gland cooldown or cap.

### Oasis reward pool

Stand in an oasis ring for 1.5 s: the run pauses and offers **three random,
distinct, available cards** out of a pool of twelve. Choose one; the oasis
dries up. The oasis appears only on the Endless surface (never in Timed
Survival, never in the Cistern), with its unchanged appearance rules.

| Card (German) | Kind | Effect |
|---|---|---|
| DRINK DEEPLY (Tief trinken) | instant | Infected: cured (the real recovery; the identity choice may follow) with hit immunity max(running, 4 s). Healthy: +1 stored Cure if the pouch has room (no immunity). Never offered while healthy with a full pouch. |
| SCAVENGE SUPPLIES (Vorräte bergen) | instant | A real Mutation Shard bundle at the oasis worth max(1, floor(50 % of the current level's full requirement)), fixed when the card appears. Nothing is paid until you walk over it; large bundles are paid in the normal bounded chunks. |
| FRESH INSIGHT (Klare Erkenntnis) | instant, rare | Exactly one bonus level with the normal upgrade choice (five-skill rules, Dune Mastery for a maxed build). |
| RESONANT WATER (Resonanzwasser) | instant | The existing Resonance: 7 m shard pickup radius and the pull of usable Cures and other glands for 30 active seconds; refreshes, never stacks. |
| CLEANSING SPRING (Reinigende Quelle) | instant, rare | Infected: cured with the normal Cure immunity. Always: ONE physical Cure appears at the oasis (also with a full pouch; it waits on the ground). Only offered when the ground has room for it under the usual Cure cap; it never removes another Cure. |
| OFFERING (Opfergabe) | instant | Give up one carried Cure for exactly one bonus level. Only with a carried Cure. Not a use or a heal. |
| FLOWING SANDS (Fließender Sand) | blessing | +20 % walk speed for 45 s (Sand Step unchanged). |
| SUN'S FURY (Sonnenzorn) | blessing | +20 % attack rate for 45 s, from your real upgraded interval and never below the weapon's floor; not offered when it could not help. |
| DESERT HUNTER (Wüstenjäger) | blessing | +25 % weapon hit damage for 45 s, applied once (pellets and split shots share it as usual; bleed and Heavy Impact follow). |
| STEADY PULSE (Ruhiger Puls) | blessing | The infection countdown runs at 60 % speed for 60 s (also for an infection that starts later). No time is given back; further infected hits still cost their seconds; every other timer runs normally. |
| OASIS WARD (Schutz der Oase) | blessing | Your next 3 accepted hits give 4 s hit immunity instead of 2 s (infection and penalties still apply; a fatal hit stays fatal). No time limit; the HUD shows the charges left. |
| BURIED TALISMAN (Vergrabener Talisman) | blessing | +25 % XP from Mutation Shards collected in the next 60 s (fractions add up across pickups). Chests, Insight and bonus levels are not multiplied. |

- **The draw:** one card from the available instant cards, one from the
  available blessings, a third from everything left, then the positions are
  shuffled. Weights are relative (common 100, Fresh Insight and Cleansing
  Spring 25), data in
  [`data/run/standard_oasis_reward_rules.tres`](data/run/standard_oasis_reward_rules.tres)
  (`option_weights`, `supplies_xp_fraction`, `drink_immunity_seconds`, the
  `blessings` list). The draw uses the oasis's own seeded reward stream; the
  offer, its numbers and its order are fixed when the channel completes, so
  reopening, focus changes and language switches never change it.
- **One blessing slot:** there is one desert blessing at a time, shared with
  the Forgotten Shelter. The same blessing refreshes (time, or the ward's
  charges); a different one replaces the old one completely, and its card
  names what it replaces and how much is left. Instant cards and Resonance
  never touch the slot. Blessing time counts only during play (pause, menus,
  travel and results freeze it); travel keeps it; a new run starts without.
- **Claims are checked again:** a card that no longer fits (for example the
  Cure you meant to trade is gone) is greyed out and nothing happens; the
  other cards stay. Double clicks, stale clicks and a result never pay twice.
- **Blessing data:** [`data/blessings/`](data/blessings/)
  (`BlessingDefinition`: kinds move speed, attack rate, weapon damage,
  infection countdown slow, ward (charges, `immunity_seconds`), shard XP).
  `swift_sands.tres` keeps its stable id and now carries Flowing Sands.

**Debug (World tab).** *Spawn oasis*, then *Visit oasis / open real rewards*
draws a real offer; six buttons apply each pool blessing through the real
slot rules. Inspect shows `blessing` (the slot snapshot) and `oasis_rewards`
(offer ids, token, per-option draws and claims).

### Cure pickups

Ground Cures are drawn as an original procedural **Antiserum ampoule**
(`scripts/cures/cure_art.gd`, 12 x 16 art pixels): dark outline, sand stopper,
glass highlight, turquoise-green fluid and a small cream label with a green
cross. One cached, nearest-filtered, camera-facing quad per variant; the
rescue carrier's Cure uses a brighter variant at the familiar 1.35x size. A
common pixel shadow marks the ground. Only the look changed: pickup trigger,
lifetimes, expiry blink, sources, area presence and the cure/heal/store rules
are exactly as before, for every origin (ordinary kills, rescue carriers and
reward chests whose Cure stays on the ground because the pouch is full).

### Reward chests

`scripts/rewards/` holds a run-owned chest ledger (`RewardChestModel`) and its
controller (`RewardChestController`, composed last under `Controllers`).

| Producer | Recorded at the defeat/clear | Paid when the chest opens |
|---|---|---|
| Scheduled boss (Dune Abomination, Endless) | kill, kill XP (dropped as its Mutation Shard), boss counter, schedule, achievement | its guaranteed Cure + one ordinary bonus level (never an Insight choice) |
| Optional Thirsting Saint | kill, ledger completion, milestone/achievement | one bonus level + one Cure |
| Cistern trial | clear, milestone/achievement, Return unlock, pressure | one bonus level, one Cure, 100 Coins + 2 Skill Points of the run character (verified claim, once per run) |
| Timed Survival finale (Dune Abomination) | kill, kill XP (its shard, swept into you), boss counter, achievement, the secured victory (committed once) | its guaranteed Cure, in the SECURED reward phase |
| Timed Survival Cursed Obelisk guardians | each genuine guardian kill (ordinary kill + its shard) | one bonus level + one Cure |

Chest bonus levels are paid directly by the chest (`RunState.grant_bonus_level`);
they are not enemy XP and never become shards.

- **Opening:** press Interact within 2.6 m; the world prompt shows the live
  glyph of your binding and family. One press opens one chest (the nearest;
  ties go to the oldest) and never also triggers an Insight site or the
  Forgotten Shelter. Opening is impossible while paused, in a menu, during
  travel or after the result; it works in normal play and in the Timed
  Survival SECURED reward phase.
- **Cures** follow the normal pickup rule: infected heals, room stores,
  healthy with a full pouch leaves the Cure as a normal ground pickup (the
  toast says "full"). Bonus levels open the normal upgrade choice, including
  Dune Mastery once five skills are maxed.
- **Placement** is bounded (one chest and at most 12 candidate spots per
  frame) and every placed chest is safe: inside the room, on the floor, clear
  of cacti/walls, not on you and never within reach of the portal ring. It
  first keeps its distance from other event spaces; if that fails it looks
  right around you without that cosmetic spacing. If no safe spot exists
  (e.g. you stand in a tight spot or in the portal), the reward stays
  reserved, is counted in the HUD and is placed after you move (retries wait
  1 s of play). Several pending chests take turns. Chests have no collision,
  belong to their area and travel with the run; Restart clears them.
- **Overflow:** at most 12 unopened chests exist per area. Further rewards
  are added exactly to the oldest unopened chest of that area (levels, Cures
  per source and the slot); nothing is clamped or dropped. One interaction
  pays at most one bonus level, one Cure and the slot; every shipped reward
  (Endless boss level + Cure, Saint level + Cure, Cistern slot + level + Cure) is one
  interaction. A chest that still holds more says so and is opened again.
- **Once only:** a completion reserves its reward under a unique key; each
  payout is taken out of the chest before any effect, so duplicate kills,
  input spam, deferred calls, travel, menus or the result never pay twice or
  lose what is still owed.

Extra Pellets shares a growing Shotgun volley budget: ranks 0/1/2/3 have
5/7/9/11 pellets and 5/6/7/8 total base damage respectively. Per-pellet damage
is 1, 6/7, 7/9 and 8/11 before Mastery/mutations. Fractional hits are retained;
individual upgraded pellets may require multiple hits against a 1-HP zombie.
Double Blast keeps the snapshotted per-pellet damage with fewer pellets.
Every Shotgun volley, including Double Blast, gets a settings-aware 90 ms
controller pulse; pellets and pump sounds do not add pulses.

Quicksand discovery uses active surface time: no chance before 90 seconds,
then one roll every 30 seconds at 10%, 15%, 20%, ... capped at 40% per roll.
There is no forced/pity spawn. Discovery RNG is separate from placement RNG.
A successful roll retries unsafe placement without another probability roll.
A retired entrance cannot be recreated, even by the deterministic debug hook;
a fresh run gets a fresh discovery model. Failed travel does not retire it.
The schedule runs on the shared encounter timing primitives (as do the
regular oasis opportunities and the Abandoned Caravan's appearance), with
the values and behaviour above unchanged; see
[`docs/ARCHITECTURE.md` "Encounter timing"](docs/ARCHITECTURE.md#encounter-timing).

### Timed Survival events and finale

*Survive 5 Min* has its own authored timeline (`scripts/timed/`, data in
`data/run/standard_timed_events.tres`) and a real finale. All times are active
play seconds; pause, menus and choices freeze every event. Endless has none
of this timeline (its own, separate recurring ring is described in
[Endless recurring Runner ring](#endless-recurring-runner-ring)). Timed still
has no Cistern, oasis, Insight sites/Dune Sight, Saint summon or Forgotten
Shelter, and never gets the Endless ring.

| Time | Event | Rules |
|---|---|---|
| 0-90 s | warm-up | ordinary arrivals at the Timed 2x pacing clock |
| 90 s | **Runner ring** | 2 s warning (shriek, a ground ring around you, banner) while ordinary arrivals pause; then 18 weak Runners (1 HP, base XP) emerge on a closed 11 m ring in three batches of six within about 0.3 s and close in. Every character breaks out by killing one or two Runners with a normal hit and walking through; no dash is needed. Slots inside obstacles, on other enemies or beyond the live cap are skipped, never moved closer. |
| 150 s | **Cursed Obelisk** (optional) | A marked circle of 4.5 m radius about 12 m away (edge arrow "OBELISK"), placed only where the whole circle is free of scenery. Stand inside for 12 continuous seconds (leaving resets the charge) to summon three guardian elites (two Tanks, one Infected Jackal). **Obelisk zone:** while the circle is shown and you stand inside it, enemies outside the circle chase you 30 % slower, at 70 % of their normal pursuit speed (enemies already inside keep full speed); only ordinary chasing is slowed, never telegraphs, charges, dives, burrows, orbits, attack timers, knockback or the boss. The slow ends the moment you step out, the circle closes (guardians summoned) or it sinks. Defeating all three for real leaves ONE reward chest: one bonus level + one Cure (Dune Mastery for a maxed build). Standing alone pays nothing; ordinary kills never count; a guardian that vanishes without a kill is replaced at most three times. Ignoring it changes nothing else; an uncharged obelisk sinks when the finale starts. |
| 225 s | **Carrion Vulture wave** | 2.5 s warning, then four subwaves of two Vultures every 6 s, never more than six Vultures alive (ordinary ones included). Ordinary income is halved for 30 s. Each bird keeps its normal marked dive, and the run's shared attack budget still allows only one Vulture dive at a time. |
| 300 s | **Finale** | The Dune Abomination's normal arrival warning starts exactly at 5:00. The timer alone never wins: the clock keeps running (OVERTIME) until the boss is genuinely killed. A boss that disappears without a kill returns after a 5 s warning. |

**Secured victory.** The finale kill secures the win at once (a new run-flow
state, SECURED): every enemy freezes and then crumbles away (no kills, XP or
drops), nothing can hurt you any more, the infection clock stops and no
enemy spawns. You can still walk. Every Mutation Shard still on the ground
(the boss's own included) is swept into you within about 1.4 s. The boss's
guaranteed Cure lies in a reward chest nearby. Open it with Interact; its
Cure, the swept shard XP and any queued level-up or identity choice resolve
first, then the victory result appears once. To finish without the chest (or
while it is still being placed) hold the Sand Step/dash button for one
second; the panel shows its live glyph (Space, LT, L2 or your remapped key).
The hold skips only the shard animation: their XP and its upgrade choices
still come, and the run then ends by itself. Interact never finishes the run. The pause menu still
works; the win is recorded once at the end of the finale frame, so Restart
from the reward phase keeps it.

### Survive 15 Min

A separate authored mode on the Desert Dunes (mode id 2, `RunModePolicy.MODE_SURVIVAL_15`); Endless and *Survive 5 Min* keep their own identities and saved ids. Select it on the Title; Restart keeps the choice. The clock counts active gameplay only (pause, upgrade / mutation choices and reward reveals freeze it).

| Active time | Event |
|---|---|
| 2:00 | Runner ring I, 18 weak Runners with warning |
| 3:15 | Optional obelisk I; an unresolved circle closes at 4:40 |
| 5:00 | Dune Abomination, normal first encounter (midboss) |
| 6:30 | First staggered Vulture wave |
| 8:00 | Optional obelisk II; an unresolved circle closes at 9:30 |
| 10:00 | Escalated Abomination with Grave Quake (midboss) |
| 11:30 | Runner ring II, 24 Runners when a full safe reservation is available |
| 13:00 | Second staggered Vulture wave |
| 14:30 | Finale announcement (names the finale boss) |
| 15:00 | Finale warning becomes due: the Gravebound Pursuer on the Desert Dunes, the regular Gravekeeper (escalated, stage 3) in the Necropolis |

The table is the Desert Dunes timeline. The Necropolis keeps the same midbosses, announcement and finale, but its own events are Death Marches at 1:30, 3:45 and 7:30 instead of the rings, obelisks and Vulture waves.

- **Finale.** The finale warning is due at 900 s; a running fight or an accepted guardian cohort can delay it, and the finale gets 20 active seconds of relief after such a hold. The run continues in OVERTIME until the real finale actor dies: time alone never wins. The genuine kill secures the victory and leads into the normal secured chest / choice / finish flow.
- **Schedule rules.** Running fights are never removed to force the schedule; events defer or visibly skip. A pending second midboss that cannot start by 13:30 is skipped without a reward. Lost actors never count as kills; a bounded finale failure ends the run visibly without a victory.
- **Rules.** Director pacing is x1; health, elite and XP curves use real active time; the shared 240-enemy cap and the spawn / rescue budgets apply. Infection, identities, five skills, rerolls, the equipped Ultimate and Dune Mastery keep their normal rules. No Cistern / quicksand, oasis, Insight / Dune Sight / quest, Saint, Caravan or random Endless ring.
- **Rewards.** Each completed obelisk owes its own once-only chest (one bonus level + one Cure). Each genuine midboss owes one bonus level and its earned boss Cure (never an Insight offer). The finale owes its earned Cure only (no extra hunter chest or level). Payout happens when a chest is opened, by the normal pouch / ground / source rules.
- **Progress.** The genuine Pursuer kill grants the Hunter achievement and the Necropolis unlock in Endless or Survive 15 Min (the Necropolis itself is played in every mode; its regular finale kill never counts as a hunter victory). The Grave Survivor achievement uses its own `survival15` victory metric on either world. Five-minute victories and the Endless best time never receive this mode's facts.
- Pacing and the optional-event rewards are prototype tuning for later player feedback. Tests: [`tests/README.md`](tests/README.md).

### Endless recurring Runner ring

On the first map's desert surface in **Endless** only (never in Timed
Survival, the Cistern or another map), a ring of Runners may close in from
time to time. It is an authored encounter, `Encounters/RunnerRing`
([`scripts/challenges/runner_ring_encounter.gd`](scripts/challenges/runner_ring_encounter.gd)),
tuned in [`data/encounters/runner_ring.tres`](data/encounters/runner_ring.tres)
(`RunnerRingRules`); the Arena never names it.

| Rule | Value |
|---|---|
| First chance | after 3:00 of active surface play (pause, menus, travel and the Cistern do not count) |
| Later chances | every 30 active seconds, one seeded 15 % roll each (its own RNG stream); a chance that falls during a boss event, a due boss or an accepted caravan route waits and is rolled once afterwards, never several at once |
| Cooldown | 120 active seconds after a ring **ends** (every Runner of it dead or gone) |
| Size | 24 Runners; 32 from 6:00; 40 from 10:00 (frozen when the ring is accepted) |
| Warning | 1.5 s: the Runner shriek, a "RUNNER RING ... Run for the gap!" banner, one ground mark per Runner and a dashed lane through the ring's single 45 degree gap. The ring stays where it was announced; it never follows you |
| Release | at most 4 Runners per frame; ordinary arrivals pause only for this short batch |
| Rewards | ordinary Runners: normal XP Shards, Cure/gland chances, kill statistics; no extra chest or achievement |

The ring needs room: it reserves its slots of the 240 live-enemy cap before
the warning (never removing an enemy for it) and needs an open escape lane
through its gap; without room or a safe layout it retries a few times and
then waits for the next chance. A boss always wins: a boss warning cancels
the Runners not yet created (the ones already there stay and pay normally).
While a ring is running the Abandoned Caravan's card does not open (its label
says why); while a caravan route runs, no ring starts. A mark you step onto
is not spawned on you: it is moved and announced again, or dropped. Details,
tuning and limits: the headers of `runner_ring_encounter.gd`,
`runner_ring_schedule.gd`, `runner_ring_layout.gd` and `runner_ring_rules.gd`;
tests: [`tests/README.md`](tests/README.md#endless-recurring-runner-ring).


### Immediate local achievements

Genuine enemy and specialist kills, scheduled boss kills and whole active
Endless seconds update Progress during the run. Eligible threshold crossings
award and notify immediately, with one deferred profile save for a same-frame
burst. Ordinary statistics checkpoint every two real seconds; abandoning the
run, results and clean exit flush pending accepted progress. Save failures keep
progress in memory for retry. A crash before a statistics checkpoint can lose
those last unawarded statistics; earned grants request the next-frame save.

Death, Title and Restart retain earned achievements and accepted runtime facts.
Run-completion and verified Survival-victory achievements still require their
actual result conditions. Duplicate enemy identities, stale runs and late
callbacks cannot replay XP, counters, notices or rewards. Debug fixtures/bypasses
are excluded; facts earned before later debug taint remain earned. (Immediate
achievements need no schema change of their own; the profile schema is 5, and
older profiles migrate once on load: see [Meta economy](docs/ARCHITECTURE.md#meta-economy),
[Skill trees](docs/ARCHITECTURE.md#skill-trees), [Shared progression](docs/ARCHITECTURE.md#shared-progression) and [Passives](docs/ARCHITECTURE.md#passives).) Stable locally saved achievement IDs remain
the boundary for the optional Steam synchronization ([Steam build (optional)](#steam-build-optional)).

Scarabs now move at 6.5 m/s (Cistern flankers 7.2 m/s; Runner: 3.5), with a
stronger alternating weave at 7 radians/s, a per-spawn irregular skitter
tempo and a per-spawn seeded phase. After the Cistern trial, hidden
pressure refills every 7 active seconds to 30/60/120/240 and then 240, with at
most eight arrivals per frame; live plus queued actors never exceed the reached
tier. Overworld live cap is the shipped 240 (300 failed native profiling), with
its income curve and per-tick spawn rate unchanged.
The completion banner briefly confirms the unlocked return, then disappears.
It never exposes the next swarm timer or population limit.

See [Artwork and 2D character rigs](docs/ARCHITECTURE.md#artwork-and-2d-character-rigs) before adding or replacing visual assets.
