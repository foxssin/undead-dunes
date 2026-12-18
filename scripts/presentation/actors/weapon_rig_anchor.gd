@tool
extends "res://scripts/presentation/actors/actor_visual.gd"

# ---------------------------------------------------------------------------
# WeaponRigAnchor: OPTIONAL WeaponAnchor for an actor visual whose body is a
# 2D rig rendered into a SubViewport and shown by ONE Sprite3D. It extends
# ActorVisual only so ActorVisualAudit accepts the script; it has no signal,
# no process callback, no global state and never writes a node. An ordinary
# Marker3D stays a valid WeaponAnchor; this node is a drop-in replacement.
#
# RIG SCENE (example names; the visual scene the ActorAppearance points at)
#   Visual               Node3D (ActorVisual optional), origin = foot point
#     Body               Sprite3D, texture = ViewportTexture -> "Rig"
#     Rig                SubViewport (transparent_bg, <= 2048 px a side,
#                        render_target_update_mode = UPDATE_ALWAYS)
#       Skeleton2D
#         Arm            Bone2D (any transforms, animated)
#           Hand         Bone2D
#             Grip       Marker2D                      <- hand_path
#       AnimationPlayer  animates the bones (the binding finds and drives it)
#     WeaponAnchor       Node3D + this script: sprite_path = ^"../Body",
#                        hand_path = ^"../Rig/Skeleton2D/Arm/Hand/Grip".
#                        Place it at the hand's rest pose: its own
#                        global_position is the fallback.
#     EffectAnchor / OverheadAnchor   Marker3D
#   ActorVisualAudit covers the rig too: no other scripts, no groups, no
#   collision / audio / Timer / Camera3D nodes. Camera2D / CanvasLayer inside
#   the rig are fine (get_global_transform_with_canvas includes them).
#
# SUPPORTED (anything else: weapon_grip_world() returns null)
#   Sprite3D     full texture (no region, hframes = vframes = 1), axis Z,
#                billboard DISABLED (quad in the sprite's local XY plane,
#                follows every parent transform) or ENABLED (camera-facing;
#                like the built-in sprite material it keeps the global scale
#                and drops the rotation), centered or not, finite offset,
#                flip_h / flip_v, 0 < pixel_size <= 1, no fixed_size, no
#                material_override, a POSITIVE global scale (mirror with
#                flip_h or inside the 2D rig, never with a -1 scale)
#   SubViewport  1..2048 px a side, render_target_update_mode not
#                UPDATE_DISABLED (a frozen rig), shown by THAT Sprite3D
#                (Viewport.get_texture(), or a scene ViewportTexture whose
#                viewport_path resolves to it)
#   hand         a Node2D inside that SubViewport (2D mirroring by negative
#                scale is fine), finite non-singular canvas transform, inside
#                the viewport rectangle
#   grip         within max_grip_distance of this node (in its local units)
#
# ASSUMPTIONS
#   - Called synchronously after the rig animation of the frame. The texture
#     shows the last RENDERED frame, so the grip may lead the picture by one
#     frame.
#   - Billboard uses the current Camera3D of the sprite's viewport (exact for
#     orthographic and perspective: the material ignores the projection).
#   - Nodes are resolved once and cached (missing nodes too). An expired node
#     is resolved once more; entering / leaving the tree and path changes
#     reset the cache; refresh_rig() forces it (e.g. after swapping the rig).
#   - facing_8: world +X is screen right, +Z is screen down (the binding's
#     4-way rule).
#
# PLAYER (cosmetic path only; never feeds gameplay)
#   const WeaponRigAnchor := preload("res://scripts/presentation/actors/weapon_rig_anchor.gd")
#   var grip: Variant = WeaponRigAnchor.resolve_grip(visual_binding.anchor_node(&"weapon"))
#   # Vector3 (this bridge's grip, else any anchor's global_position) or null
# ---------------------------------------------------------------------------

const MAX_VIEWPORT_SIDE := 2048
const MAX_PIXEL_SIZE := 1.0
const MIN_DETERMINANT := 1e-10
const EDGE_TOLERANCE_PX := 0.5
const FACING_8: Array[StringName] = [&"right", &"down_right", &"down", &"down_left", &"left", &"up_left", &"up",
	&"up_right"]

## The Sprite3D that shows the full SubViewport texture (relative to this node).
@export var sprite_path: NodePath:
	set(value):
		sprite_path = value
		refresh_rig()
## The Node2D (usually a Marker2D on the hand Bone2D) inside that SubViewport.
@export var hand_path: NodePath:
	set(value):
		hand_path = value
		refresh_rig()
## Grips farther than this from this node (its local units) are rejected; 0 disables the check.
@export_range(0.0, 50.0, 0.01) var max_grip_distance: float = 4.0

var _resolved := false
var _resolve_problem := ""
var _sprite: Sprite3D = null
var _hand: Node2D = null
var _viewport: SubViewport = null
var _texture_id := 0


func _ready() -> void:
	# Replaces ActorVisual._ready on purpose: no editor foot marker on an anchor.
	if Engine.is_editor_hint():
		update_configuration_warnings()


func _notification(what: int) -> void:
	if what == NOTIFICATION_ENTER_TREE or what == NOTIFICATION_EXIT_TREE:
		refresh_rig()


func _get_configuration_warnings() -> PackedStringArray:
	# Structural checks only (the editor has no game camera).
	var problem := _check_rig()
	if problem == "":
		return PackedStringArray()
	return PackedStringArray(["%s: the weapon uses this node's own position" % problem])


# ------------------------------------------------------------------- API --

func weapon_grip_world() -> Variant:
	# The rig's hand point in world space (Vector3), or null when the rig is
	# missing, unsupported or unsafe. Pure reads.
	var result: Variant = _evaluate()
	return result if result is Vector3 else null


func weapon_grip_or_fallback() -> Vector3:
	var result: Variant = _evaluate()
	if result is Vector3:
		return result
	return global_position if is_inside_tree() else position


func rig_problem() -> String:
	# Why weapon_grip_world() returns null ("" when it does not).
	var result: Variant = _evaluate()
	return result if result is String else ""


func refresh_rig() -> void:
	_resolved = false
	_resolve_problem = ""
	_sprite = null
	_hand = null
	_viewport = null
	_texture_id = 0


static func resolve_grip(anchor: Variant) -> Variant:
	# Any weapon anchor: this bridge's grip when valid, else the anchor's own
	# global_position (an ordinary Marker3D); null without a usable anchor.
	if not is_instance_valid(anchor) or not (anchor is Node3D) or not (anchor as Node3D).is_inside_tree():
		return null
	if (anchor as Node3D).has_method(&"weapon_grip_world"):
		var grip: Variant = (anchor as Node3D).call(&"weapon_grip_world")
		if grip is Vector3:
			return grip
	return (anchor as Node3D).global_position


static func facing_8(motion: Vector3, dead_zone: float = 0.1) -> StringName:
	# Eight screen directions of a world movement (animation names such as
	# walk_down_left); &"" when below the dead zone or not finite.
	var flat := Vector2(motion.x, motion.z)
	var limit := dead_zone if is_finite(dead_zone) and dead_zone > 0.0 else 0.0
	if not flat.is_finite() or flat.length() <= limit:
		return &""
	return FACING_8[wrapi(roundi(flat.angle() / (PI / 4.0)), 0, 8)]


# ------------------------------------------------------------ evaluation --

func _evaluate() -> Variant:
	# Vector3 world grip, or a String naming the problem.
	var problem := _check_rig()
	if problem != "":
		return problem
	var size := Vector2(_viewport.size)
	var canvas := _hand.get_global_transform_with_canvas()
	var screen := _viewport.get_final_transform()
	if not canvas.is_finite() or not screen.is_finite():
		return "the hand transform is not finite"
	if absf(canvas.determinant()) < MIN_DETERMINANT or absf(screen.determinant()) < MIN_DETERMINANT:
		return "the hand transform is singular (a zero scale in the rig)"
	var pixel := screen * canvas.origin
	if pixel.x < -EDGE_TOLERANCE_PX or pixel.y < -EDGE_TOLERANCE_PX \
			or pixel.x > size.x + EDGE_TOLERANCE_PX or pixel.y > size.y + EDGE_TOLERANCE_PX:
		return "the hand %s is outside the %s viewport" % [pixel, _viewport.size]
	# Sprite3D quad: texture column u at x = corner.x + u (mirrored by flip_h);
	# the texture's top row is the quad's top edge (+Y).
	var u := size.x - pixel.x if _sprite.flip_h else pixel.x
	var v := size.y - pixel.y if _sprite.flip_v else pixel.y
	var corner := _sprite.offset - (size * 0.5 if _sprite.centered else Vector2.ZERO)
	var local := Vector3(corner.x + u, corner.y + size.y - v, 0.0) * _sprite.pixel_size
	var model := _sprite.global_transform
	if not model.is_finite() or model.basis.determinant() < MIN_DETERMINANT:
		return "the Sprite3D global basis is singular, mirrored or not finite"
	var world: Vector3
	if _sprite.billboard == BaseMaterial3D.BILLBOARD_DISABLED:
		world = model * local
	else:
		var camera := _sprite.get_viewport().get_camera_3d()
		if camera == null:
			return "billboard mode needs a current Camera3D"
		var view := camera.get_camera_transform().basis
		if not view.is_finite() or absf(view.determinant()) < MIN_DETERMINANT:
			return "the Camera3D basis is singular or not finite"
		var keep := Vector3(model.basis.x.length(), model.basis.y.length(), model.basis.z.length())
		world = model.origin + view * (local * keep)
	if not world.is_finite():
		return "the grip is not finite"
	if max_grip_distance > 0.0:
		var own := global_transform
		if not own.is_finite() or absf(own.basis.determinant()) < MIN_DETERMINANT:
			return "the anchor transform is singular or not finite"
		if (own.affine_inverse() * world).length() > max_grip_distance:
			return "the grip is farther than max_grip_distance from the anchor"
	return world


func _check_rig() -> String:
	# Resolution, expiry and the supported-mode checks (cheap property reads).
	if not is_inside_tree():
		return "the anchor is not inside the scene tree"
	if _resolved and _resolve_problem == "" \
			and not (is_instance_valid(_sprite) and is_instance_valid(_hand) and is_instance_valid(_viewport)):
		refresh_rig()
	if not _resolved:
		_resolve()
	if _resolve_problem != "":
		return _resolve_problem
	if not _sprite.is_inside_tree() or not _hand.is_inside_tree() or _hand.get_viewport() != _viewport:
		refresh_rig()
		return "the sprite or hand left the rig (resolved again on the next call)"
	var vp_size := _viewport.size
	if vp_size.x < 1 or vp_size.y < 1 or vp_size.x > MAX_VIEWPORT_SIDE or vp_size.y > MAX_VIEWPORT_SIDE:
		return "the SubViewport size %s is outside 1..%d" % [vp_size, MAX_VIEWPORT_SIDE]
	if _viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED:
		return "the SubViewport render_target_update_mode is UPDATE_DISABLED (a frozen rig: the picture never follows the hand)"
	var texture := _sprite.texture
	if texture == null:
		return "the Sprite3D has no texture"
	if texture.get_instance_id() != _texture_id:
		if not _shows_viewport(texture):
			return "the Sprite3D texture does not show the hand's SubViewport"
		_texture_id = texture.get_instance_id()
	if _sprite.axis != Vector3.AXIS_Z:
		return "the Sprite3D axis must be Z"
	if _sprite.billboard != BaseMaterial3D.BILLBOARD_DISABLED and _sprite.billboard != BaseMaterial3D.BILLBOARD_ENABLED:
		return "the Sprite3D billboard must be disabled or enabled (not Y-billboard)"
	if _sprite.fixed_size:
		return "the Sprite3D fixed_size is not supported"
	if _sprite.region_enabled or _sprite.hframes != 1 or _sprite.vframes != 1:
		return "the Sprite3D must show the full texture (no region, no frames)"
	if _sprite.material_override != null:
		return "the Sprite3D material_override is not supported (it may move vertices)"
	if not is_finite(_sprite.pixel_size) or _sprite.pixel_size <= 0.0 or _sprite.pixel_size > MAX_PIXEL_SIZE:
		return "the Sprite3D pixel_size must be in (0, %s]" % MAX_PIXEL_SIZE
	if not _sprite.offset.is_finite():
		return "the Sprite3D offset is not finite"
	return ""


func _resolve() -> void:
	refresh_rig()
	_resolved = true
	if sprite_path.is_empty() or hand_path.is_empty():
		_resolve_problem = "sprite_path and hand_path are not both set"
		return
	var sprite := get_node_or_null(sprite_path) as Sprite3D
	var hand := get_node_or_null(hand_path) as Node2D
	if sprite == null:
		_resolve_problem = "sprite_path '%s' finds no Sprite3D" % sprite_path
		return
	if hand == null or not hand.is_inside_tree():
		_resolve_problem = "hand_path '%s' finds no Node2D in the tree" % hand_path
		return
	var viewport := hand.get_viewport() as SubViewport
	if viewport == null or viewport == sprite.get_viewport():
		_resolve_problem = "the hand is not inside a SubViewport of its own"
		return
	_sprite = sprite
	_hand = hand
	_viewport = viewport


func _shows_viewport(texture: Texture2D) -> bool:
	# Identity, not size: the runtime texture of the viewport, or a scene
	# ViewportTexture whose viewport_path (relative to its local scene)
	# resolves to it.
	if texture == _viewport.get_texture():
		return true
	var authored := texture as ViewportTexture
	if authored == null or authored.viewport_path.is_empty():
		return false
	var scene := authored.get_local_scene()
	return scene != null and scene.get_node_or_null(authored.viewport_path) == _viewport
