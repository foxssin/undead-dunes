# Loadout dialog

(The file keeps its historical name. The character mastery it once
described was removed by the Economy & Mastery Migration package; see
[Meta economy](META_ECONOMY.md).)

Character Select has a compact **Loadout** button and one summary line with
the equipped Ultimate, the global Coins and the selected character's Skill
Points. Open the dialog with **M** or the controller's west face button
(PlayStation Square / Xbox X). The prompt follows the active device and
controller family; this fixed menu shortcut does not alter gameplay bindings.
Back/Escape, the close button and Done close the dialog. Start cannot launch a
run while it is open.

The left column offers No Ultimate plus the character's two options. Every
card uses the same empty 64-pixel artwork slot as Achievements. Locked cards
remain focusable and explain their unlock condition; keyboard/controller focus
expands their full ability description, also available in the mouse tooltip.
A locked option's hint names its Skill Tree price and prerequisite (first
option: 6 Skill Points after Weapon Damage rank 1; second: 8 after Walking
Speed rank 1). Options owned through retained rights or bought in the tree are
equippable (see [Skill Trees](SKILL_TREES.md)).
Selection still goes through the existing GameProgress validation and
RunSession request, frozen by the arena at run start.

The right column (**PROGRESS**) shows the real global Coin wallet and the
shown character's spendable Skill Points as whole numbers, plus one sentence
explaining that Coins are shared and kept for a later shop, and that Skill
Points belong to the character and are spent in the Skill Tree. There is no
level, no XP bar, no reward carousel and no stat-bonus switch. Nothing can be
bought here: the separate Skill Tree dialog (its own button next to Loadout in
Character Select) sells tree nodes. Right from an option leads to Done. EN, DE
and PL are supported.

The dialog blocks background mouse/focus input, traps navigation inside it and
restores the previous valid focus when closed. Tests exercise actual raw input
dispatch, all three characters, both viewport sizes and device-specific glyphs.
Run `tests/regression/loadout_mastery_modal.gd` with an actual rendering device
and `-- --out=<folder>` to save real-game captures; headless runs omit images.
