# Loadout and Mastery modal

Character Select has a compact **Loadout & Mastery** button and a summary of
the equipped Ultimate and character mastery level. Open the dialog with **M**
or the controller's west face button (PlayStation Square / Xbox X). The prompt
follows the active device and controller family; this fixed menu shortcut does
not alter gameplay bindings. Back/Escape, the close button and Done close the
dialog. Start cannot launch a run while it is open.

The left column offers No Ultimate plus the character's two options. Every
card uses the same empty 64-pixel artwork slot as Achievements. Locked cards
remain focusable and explain their unlock condition; keyboard/controller focus
expands their full ability description, also available in the mouse tooltip.
Selection still goes through the existing
GameProgress validation and RunSession request, frozen by the arena at run start.

The right column shows real mastery XP and a horizontal reward carousel with
all 15 levels. Keyboard/controller focus follows cards into view; arrows and
the scrollbar also navigate the strip. Level 5 names the character's actual
second Ultimate. Other unspecified rewards explicitly remain placeholders.
Reaching a level is not presented as an invented reward grant. Level bands and
the bar follow `MasteryRules.THRESHOLDS` (Mastery Pacing: L5 at 3000 XP). A
level-5 Ultimate whose grant was recorded under the retired, faster curve stays
equippable and its level-5 card reads "Unlocked" even when the recomputed level
is below 5 (otherwise "Level reached" / "Not reached").

**Mastery stat bonuses** is shown disabled and OFF with an explanation: no
permanent stat rewards exist yet. This is intentionally not an active setting
that pretends to change stats. Ultimate unlocks and mastery XP remain active.
No new profile fields, rewards, balance values, art assets or gameplay modifiers
are introduced. EN, DE and PL are supported.

The dialog blocks background mouse/focus input, traps navigation inside it and
restores the previous valid focus when closed. Tests exercise actual raw input
dispatch, all three characters, both viewport sizes and device-specific glyphs.
Run `tests/regression/loadout_mastery_modal.gd` with an actual rendering device
and `-- --out=<folder>` to save real-game captures; headless runs omit images.
