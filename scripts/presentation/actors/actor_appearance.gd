@tool
class_name ActorAppearance
extends Resource

# ---------------------------------------------------------------------------
# ActorAppearance: the Inspector-facing, PURELY VISUAL profile of one actor
# (docs/ARCHITECTURE.md "Actor presentation"). Every CharacterDefinition and
# EnemyDefinition references one through its `appearance` property; the
# shipped defaults live in res://data/appearances/<id>.tres.
#
# WHAT IT OWNS (presentation only)
#   original    default_visual: the actor's ORIGINAL look stored as a saved,
#               purely visual scene (res://scenes/actors/visuals/defaults/
#               <id>_visual.tscn): the exact meshes, materials, transforms and
#               part names the actor shows by default. Inspect it with Edit
#               Scene, see it in the appearance preview, or duplicate it as the
#               starting point of a replacement. It is NOT a custom input:
#               while visual_scene and sprite_frames are empty the actor keeps
#               its compatible built-in body (below), whose code-driven poses
#               animate the same named parts.
#   body        visual_scene (any Node3D scene: an imported .glb/.gltf, a
#               Sprite3D scene, an AnimatedSprite3D scene) or sprite_frames
#               alone (the stored AnimatedSprite3D template is used). Both
#               empty = the actor's compatible BUILT-IN body (the coloured
#               capsule, the code-built specialist / boss body, the player's
#               legacy sprite settings), exactly as before.
#   placement   foot offset, uniform scale and yaw correction of the visual
#               against the actor's foot point (the actor root on the floor)
#   animation   names for idle / move / windup / attack / recover / special /
#               hit / death / status, directional sprite suffixes, procedural
#               lean / squash on or off
#   materials   an optional material_override and a sprite tint; status and
#               hit flash use a PER-INSTANCE overlay (3D) or modulate (sprites)
#               and never write these shared resources
#   anchors     weapon / effect / overhead visual anchors (node paths inside
#               the visual scene) with actor-space fallback heights
#   shadow      the pixel ground shadow on/off and its size
#   weapon      an optional weapon appearance scene for player characters, or
#               a data-driven WeaponLook (animated weapon sprite plus an
#               optional cosmetic Ultimate accent); the scene wins over the look
#   death      how a weapon-dependent Walker death is drawn for this look
#
# WHAT IT NEVER OWNS
# The gameplay root, collision shapes, radius, height, hit detection, attack
# geometry, ranges, origins, damage, infection, timers, AI, stats, rewards and
# progression stay on the actor and its definition. A visual scene that
# contains physics or gameplay nodes is REJECTED (ActorVisualAudit) and the
# actor keeps its built-in body; replacing art can never add physics.
#
# READ-ONLY AT RUNTIME
# Like every definition resource this is shared data: the runtime binding
# (scripts/presentation/actors/actor_visual_binding.gd) reads it and never
# writes it. Nothing here touches an autoload, so editor previews and tests
# can load it freely.
# ---------------------------------------------------------------------------

# How a weapon-dependent Walker death is drawn for this appearance
# (WeaponDeathProfiles.resolve_art):
#   AUTO             built-in body: the built-in Walker pixel pieces; a custom
#                    visual: art-free blood effects (BLOOD_ONLY)
#   BUILT_IN_WALKER  the built-in Walker pixel pieces, only while the built-in
#                    body is shown (a custom visual falls back to BLOOD_ONLY)
#   BLOOD_ONLY       bursts, drops, pools, streaks and the slash; no body or
#                    fragment pieces; the body plays its regular death pose
#   REGULAR_POSE     no weapon-dependent pieces at all; the regular death pose
#   AUTHORED         body / fragment pieces from authored_death_art (regions of
#                    an artist-made sheet); unusable or missing data falls back
#                    like AUTO
enum DeathArt { AUTO, BUILT_IN_WALKER, BLOOD_ONLY, REGULAR_POSE, AUTHORED }

# The animation states a binding may request (see animation_for).
const STATES: Array[StringName] = [&"idle", &"move", &"windup", &"attack", &"recover", &"special", &"hit",
	&"death", &"status"]

@export_group("Original look")
# The stored original look (see the header). Shipped profiles point at
# res://scenes/actors/visuals/defaults/<id>_visual.tscn. Changing it does not
# replace the in-game body; assign a scene to visual_scene for that.
@export var default_visual: PackedScene

@export_group("Body")
# Optional visual scene. Purely visual nodes only (see the header).
@export var visual_scene: PackedScene
# Optional SpriteFrames. With visual_scene empty, the stored AnimatedSprite3D
# template shows these frames; with a visual scene, they replace the frames of
# its first AnimatedSprite3D. Player characters apply them to the player
# scene's own AnimatedSprite3D (the Gunslinger's directional sprite path).
@export var sprite_frames: SpriteFrames
# Optional material for every mesh of the visual (shared, never written).
@export var material_override: Material
# Sprite colour multiplier (Sprite3D / AnimatedSprite3D modulate).
@export var tint: Color = Color.WHITE

@export_group("Placement")
# Moves the visual relative to the actor's foot point (the actor root sits on
# the floor). Use it when a model's origin is not between its feet.
@export var foot_offset: Vector3 = Vector3.ZERO
# Uniform visual scale. It never changes the collision capsule.
@export_range(0.05, 20.0, 0.01) var visual_scale: float = 1.0
# Rotation that turns the model's own front to the actor's front (-Z).
@export_range(-180.0, 180.0, 1.0) var yaw_offset_degrees: float = 0.0
# Sprite pixel size override in metres per texel (0 keeps the scene's value).
@export_range(0.0, 0.5, 0.001) var sprite_pixel_size: float = 0.0

@export_group("Facing and animation")
# Turn a 3D visual towards the movement direction when the actor has no
# facing of its own (ordinary chasers, player characters).
@export var face_movement: bool = true
# AnimatedSprite3D: try "<name>_up/_down/_left/_right" before "<name>".
@export var directional_sprites: bool = true
# Keep the code-driven lean, sink, lift and death squash on the visual. Turn
# it off when the model's own animations already show those poses.
@export var procedural_pose: bool = true
# AnimationPlayer inside the visual (empty = the first one found).
@export var animation_player_path: NodePath
@export var idle_animation: StringName = &"idle"
@export var move_animation: StringName = &"move"
@export var windup_animation: StringName = &"windup"
@export var attack_animation: StringName = &"attack"
@export var recover_animation: StringName = &"recover"
# Variant-specific motion (flight, burrow, emergence).
@export var special_animation: StringName = &"special"
@export var hit_animation: StringName = &"hit"
@export var death_animation: StringName = &"death"
# Played instead of idle while a persistent status is shown (infection,
# elite, carrier). Empty or missing = idle.
@export var status_animation: StringName = &"status"

@export_group("Anchors")
# Visual anchors inside the visual scene (Node3D / Marker3D). They place
# cosmetic effects only; attack origins and hit tests never read them.
@export var weapon_anchor: NodePath = ^"WeaponAnchor"
@export var effect_anchor: NodePath = ^"EffectAnchor"
@export var overhead_anchor: NodePath = ^"OverheadAnchor"
# Actor-space fallback heights (metres above the foot point) used when an
# anchor is missing or the built-in body is shown.
@export_range(0.0, 20.0, 0.01) var fallback_weapon_height: float = 0.95
@export_range(0.0, 20.0, 0.01) var fallback_effect_height: float = 0.9
@export_range(0.0, 30.0, 0.01) var fallback_overhead_height: float = 2.6

@export_group("Shadow")
@export var shadow_visible: bool = true
# Ground shadow size in metres (x across, y along); zero = from the body radius.
@export var shadow_size: Vector2 = Vector2.ZERO

@export_group("Weapon")
# Player characters: optional weapon appearance. It is placed on the weapon
# swing node, so it turns with the real aim and swing; projectile, pellet and
# swing origins stay the actor-space values of the player.
@export var weapon_scene: PackedScene
# Hide the code-built weapon model (also when no weapon_scene is set). It
# hides a weapon_scene / weapon_look as well.
@export var hide_weapon: bool = false
# Player characters: the animated standard weapon sprite (WeaponLook). Used
# when weapon_scene is empty; missing or invalid data keeps the code-built
# weapon. Its ultimate accent is purely cosmetic (white = shipped palette).
@export var weapon_look: WeaponLook

@export_group("Death")
@export var death_art: DeathArt = DeathArt.AUTO
# Artist-made death silhouettes / fragments (death_art AUTHORED).
@export var authored_death_art: ActorDeathArt


func uses_custom_body() -> bool:
	# true when a visual scene or SpriteFrames replace the built-in body.
	return visual_scene != null or sprite_frames != null


func has_default_visual() -> bool:
	# true when the stored original look is available as a scene. Independent
	# of uses_custom_body(): the original never replaces the built-in body.
	return default_visual != null and default_visual.can_instantiate()


func animation_for(state: StringName) -> StringName:
	# The configured animation name of a state (&"" when the state is unknown
	# or left empty).
	match state:
		&"idle":
			return idle_animation
		&"move":
			return move_animation
		&"windup":
			return windup_animation
		&"attack":
			return attack_animation
		&"recover":
			return recover_animation
		&"special":
			return special_animation
		&"hit":
			return hit_animation
		&"death":
			return death_animation
		&"status":
			return status_animation
	return &""


func fallback_height(anchor: StringName) -> float:
	match anchor:
		&"weapon":
			return fallback_weapon_height
		&"effect":
			return fallback_effect_height
		&"overhead":
			return fallback_overhead_height
	return 0.0


func anchor_path(anchor: StringName) -> NodePath:
	match anchor:
		&"weapon":
			return weapon_anchor
		&"effect":
			return effect_anchor
		&"overhead":
			return overhead_anchor
	return NodePath()


func describe() -> Dictionary:
	# Plain diagnostics (a new dictionary; no resource reference).
	return {"custom_body": uses_custom_body(), "visual_scene": visual_scene.resource_path if visual_scene != null else "",
		"default_visual": default_visual.resource_path if default_visual != null else "",
		"sprite_frames": sprite_frames != null, "procedural_pose": procedural_pose, "death_art": int(death_art),
		"authored_death_art": authored_death_art != null, "weapon_scene": weapon_scene != null,
		"hide_weapon": hide_weapon, "weapon_look": weapon_look.resource_path if weapon_look != null else ""}
