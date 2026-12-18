class_name CharacterDefinition
extends Resource

# ---------------------------------------------------------------------------
# CharacterDefinition: everything the selection menu and Player need to know
# about one playable survivor.
#
# OWNERSHIP
# Instances live in res://data/characters/*.tres and are listed by
# scripts/characters/character_catalog.gd. The catalog INDEX is the gameplay ID that
# RunSession.selected_character stores (0 = Gunslinger, 1 = Desert Reaper,
# 2 = Scattergunner). Player resolves that index back to this Resource when a
# fresh arena starts. Like WeaponDefinition, this is shared read-only data.
#
# MENU ORDER IS SEPARATE FROM THE ID
# Cards are shown sorted by menu_order (Gunslinger, Scattergunner, Desert
# Reaper), so designers can rearrange the menu without changing what a
# remembered ID means.
#
# ADDING A CHARACTER
# 1. Duplicate an existing .tres in data/characters/.
# 2. Change the texts, colors and menu_order, and assign a WeaponDefinition.
# 3. Append the new file to CharacterCatalog.DEFINITIONS.
# The selection screen creates one card per catalog entry automatically.
# ---------------------------------------------------------------------------

# Stable identifier for logs/tests and the card node name.
@export var id: StringName = &"survivor"
# Message key of the short name used in the HUD and the "Selected: ..." line.
@export var display_name: String = "character.survivor"
# Message key of the two-line card heading: character name, then weapon, e.g.
# "character.gunslinger_pistol" (no difficulty label). When empty, the card
# shows display_name and the weapon's display_name instead.
@export_multiline var card_title: String = ""
# Lower values appear first on the selection screen. Ties keep catalog order.
@export var menu_order: int = 0
# Albedo color applied to the Player capsule (a private material copy).
@export var body_color: Color = Color.WHITE
# Optional card artwork. Empty keeps the framed placeholder empty. The
# CharacterSelect node's "portraits" Inspector array can still override it.
@export var portrait: Texture2D
# Strength/weakness lines shown on the card. \n separates the lines.
@export_multiline var style_text: String = ""
@export var weapon: WeaponDefinition

# ---------------------------------------------------------------------------
# PRESENTATION (generalizes the earlier single-character sprite selector)
# The shared scenes/player/player.tscn contains ONE AnimatedSprite3D with the
# Gunslinger sheet. Each character decides here whether it uses sprite art:
#   uses_scene_sprite      true: show the scene's AnimatedSprite3D (the
#                          Gunslinger's artwork) instead of the coloured
#                          fallback capsule
#   sprite_frames          optional OWN SpriteFrames for a future character;
#                          when set it replaces the scene's frames for this
#                          character only (needs walk_up/down/left/right)
#   hide_weapon_with_sprite  hide the code-built weapon while sprite art is
#                          active (the art already draws the weapon); an
#                          appearance weapon scene or weapon look is a
#                          replacement and stays visible with the sprite
# Characters without art (Desert Reaper, Scattergunner) keep their coloured
# body AND their visible weapon model. Text fields above are neutral message
# keys translated at display (see README "Localization").
#
# appearance (ActorAppearance, docs/ARCHITECTURE.md "Actor presentation") is
# the replaceable look on top of these compatible fields:
#   visual_scene    a custom model / sprite scene REPLACES the capsule and
#                   the scene sprite (the weapon follows hide_weapon_with_sprite
#                   for sprite visuals and the appearance's hide_weapon)
#   sprite_frames   new frames for the player scene's own AnimatedSprite3D
#                   (the same directional walk_* path as sprite_frames here;
#                   the appearance wins when both are set)
#   weapon_scene    an optional weapon model on the weapon swing node
#   weapon_look     the animated weapon sprite (WeaponLook; the shipped
#                   pistol / scythe / shotgun art) and its cosmetic accent
# Empty fields keep the behaviour above exactly. Shots, pellets and swings
# keep their actor-space origins whatever is drawn.
# ---------------------------------------------------------------------------
@export_group("Presentation")
@export var uses_scene_sprite: bool = false
@export var sprite_frames: SpriteFrames
@export var hide_weapon_with_sprite: bool = true
@export var appearance: ActorAppearance

# ---------------------------------------------------------------------------
# BASE STATS (docs/ARCHITECTURE.md "Character base stats")
# The character's OWN starting profile before any permanent purchase:
#   base_max_hp      maximum (and starting) health in HP
#   base_walk_speed  walking speed in m/s (replaces the Player's neutral
#                    movement_speed ONCE through the run's frozen snapshot)
#   base_armour      fraction of hostile HP damage prevented (0.10 = 10 %)
#   base_luck        RELATIVE bonus to the random Coin / Medkit drop chance
#                    (0.10 = the chances are multiplied by 1.10)
# These values are DATA only. Gameplay never reads them from this shared
# Resource during a run: GameProgress.capture_run_build() copies
# base_stat_profile() (plain numbers) into the run's immutable SkillTreeBuild
# together with the purchased Vitality / Armour / Fortune ranks, and the
# Player / RunState / drop controllers read that snapshot only. The defaults
# are the neutral test-actor values (100 HP, 8 m/s, no armour, no luck).
# ---------------------------------------------------------------------------
@export_group("Base stats")
@export var base_max_hp: float = 100.0
@export var base_walk_speed: float = 8.0
@export_range(0.0, 0.5, 0.01) var base_armour: float = 0.0
@export_range(0.0, 1.0, 0.01) var base_luck: float = 0.0


func base_stat_profile() -> Dictionary:
	# A PLAIN copy of the base stats (no reference to this Resource). The
	# snapshot (SkillTreeBuild) sanitizes every value again.
	return {"base_max_hp": base_max_hp, "base_walk_speed": base_walk_speed, "base_armour": base_armour,
		"base_luck": base_luck}


func uses_sprite_art() -> bool:
	return uses_scene_sprite or sprite_frames != null or (appearance != null and appearance.visual_scene == null \
		and appearance.sprite_frames != null)


func effective_sprite_frames() -> SpriteFrames:
	# The frames for the player scene's AnimatedSprite3D: the appearance's
	# (when it has no visual scene of its own), else the legacy field.
	if appearance != null and appearance.visual_scene == null and appearance.sprite_frames != null:
		return appearance.sprite_frames
	return sprite_frames


func uses_custom_visual() -> bool:
	# A custom visual scene replaces the capsule and the scene sprite.
	return appearance != null and appearance.visual_scene != null


func get_card_title() -> String:
	# card_title is a message key (Labels translate it automatically). Without
	# one, two separately translated LINES are returned in the CURRENT
	# language (keys are never glued into one untranslatable string).
	if card_title != "":
		return card_title
	if weapon == null:
		return display_name
	return LocText.translate(display_name) + "\n" + LocText.translate(weapon.display_name)
