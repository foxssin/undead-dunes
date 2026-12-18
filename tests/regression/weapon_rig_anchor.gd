extends SceneTree

# ---------------------------------------------------------------------------
# Regression: WeaponRigAnchor (optional 2D rig -> Sprite3D weapon anchor).
#   godot --headless --path game --script res://tests/regression/weapon_rig_anchor.gd
# Real nodes only (SubViewport, Sprite3D, Skeleton2D / Bone2D / Marker2D,
# Camera3D, an in-memory PackedScene); nothing is saved or loaded besides the
# scripts. Exit code 1 on any failure.
# ---------------------------------------------------------------------------

const AnchorScript := preload("res://scripts/presentation/actors/weapon_rig_anchor.gd")
const Audit := preload("res://scripts/presentation/actors/actor_visual_audit.gd")
const VIEW := Vector2i(200, 100)
const PIXEL := 0.01
const EPS := 1e-4
const HAND_PATH := ^"../Rig/Skeleton/Arm/Hand/Grip"
const NAMES: Array[StringName] = [&"right", &"down_right", &"down", &"down_left", &"left", &"up_left", &"up",
	&"up_right"]

var _checks := 0
var _failures := 0
var _world: Node3D
var _camera: Camera3D
var _actor: Node3D
var _visual: Node3D
var _sprite: Sprite3D
var _rig: SubViewport
var _skeleton: Skeleton2D
var _arm: Bone2D
var _hand: Bone2D
var _grip: Marker2D
var _anchor: AnchorScript


func _initialize() -> void:
	# SceneTree._initialize runs BEFORE root enters the tree: nodes added here
	# would not be inside it. Run deferred, after the first frame.
	_run.call_deferred()


func _run() -> void:
	await process_frame
	if not root.is_inside_tree():
		_check(false, "the root viewport is inside the scene tree before the tests")
		_finish()
		return
	var baseline := root.get_child_count()
	_build()
	# One frame so the rig, camera and ViewportTexture settle in the tree.
	await process_frame
	_check(_anchor.is_inside_tree() and _grip.is_inside_tree() and _sprite.is_inside_tree(),
		"the fixture is inside the scene tree")
	_check(_rig.render_target_update_mode == SubViewport.UPDATE_ALWAYS, "the fixture rig renders every frame")
	_check(_sprite.texture is ViewportTexture and _sprite.texture == _rig.get_texture(),
		"the fixture sprite shows the rig's ViewportTexture")
	_test_audit()
	_test_pinned_pixels()
	_test_rig_transform()
	_test_eight_directions(false)
	_test_eight_directions(true)
	_test_mirror()
	_test_movement()
	_test_billboard()
	_test_rejections()
	_test_expiry()
	_test_fallback()
	_test_no_mutation()
	await _test_authored_scene()
	_teardown(baseline)
	_finish()


func _finish() -> void:
	print("weapon_rig_anchor: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


# ----------------------------------------------------------------- setup --

func _build() -> void:
	_world = _node3d("WeaponRigAnchorTest", root)
	_camera = Camera3D.new()
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.size = 12.0
	_camera.position = Vector3(2.0, 9.0, 7.0)
	_camera.rotation = Vector3(deg_to_rad(-52.0), deg_to_rad(18.0), 0.0)
	_world.add_child(_camera)
	_camera.make_current()
	_actor = _node3d("Actor", _world)
	_visual = _node3d("Visual", _actor)
	_rig = SubViewport.new()
	_rig.name = "Rig"
	_rig.transparent_bg = true
	_rig.disable_3d = true
	_rig.size = VIEW
	_rig.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_visual.add_child(_rig)
	_skeleton = Skeleton2D.new()
	_skeleton.name = "Skeleton"
	_rig.add_child(_skeleton)
	_arm = _bone("Arm", _skeleton)
	_hand = _bone("Hand", _arm)
	_grip = _marker(_hand)
	_sprite = Sprite3D.new()
	_sprite.name = "Body"
	_visual.add_child(_sprite)
	_anchor = AnchorScript.new()
	_anchor.name = "WeaponAnchor"
	_anchor.sprite_path = ^"../Body"
	_anchor.hand_path = HAND_PATH
	_visual.add_child(_anchor)
	_reset()


func _reset() -> void:
	# Baseline: identity 3D chain, plain centred sprite, grip at pixel (150, 20).
	_actor.transform = Transform3D.IDENTITY
	_visual.transform = Transform3D.IDENTITY
	_sprite.transform = Transform3D.IDENTITY
	_sprite.texture = _rig.get_texture()
	_sprite.pixel_size = PIXEL
	_sprite.centered = true
	_sprite.offset = Vector2.ZERO
	_sprite.flip_h = false
	_sprite.flip_v = false
	_sprite.axis = Vector3.AXIS_Z
	_sprite.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	_sprite.fixed_size = false
	_sprite.region_enabled = false
	_sprite.hframes = 1
	_sprite.vframes = 1
	_sprite.material_override = null
	_rig.size = VIEW
	_rig.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_rig.canvas_transform = Transform2D.IDENTITY
	_skeleton.transform = Transform2D.IDENTITY
	_arm.transform = Transform2D(0.0, Vector2(150.0, 20.0))
	_hand.transform = Transform2D.IDENTITY
	_grip.transform = Transform2D.IDENTITY
	_anchor.position = Vector3(0.0, 0.5, 0.0)
	_anchor.max_grip_distance = 4.0
	_camera.make_current()


# ----------------------------------------------------------------- tests --

func _test_audit() -> void:
	var report := Audit.audit_instance(_visual)
	_check((report["errors"] as PackedStringArray).is_empty(), "the rig visual passes ActorVisualAudit: %s" % [report["errors"]])
	_check(Audit.is_visual_script(AnchorScript), "the bridge script is an ActorVisual script")


func _test_pinned_pixels() -> void:
	# Literal values pin the Sprite3D convention (200x100 px at 0.01 m).
	_reset()
	_near(_now(), Vector3(0.5, 0.3, 0.0), "centred: pixel (150, 20)")
	_sprite.flip_h = true
	_near(_now(), Vector3(-0.5, 0.3, 0.0), "flip_h mirrors around the sprite centre")
	_sprite.flip_h = false
	_sprite.flip_v = true
	_near(_now(), Vector3(0.5, -0.3, 0.0), "flip_v mirrors vertically")
	_sprite.flip_v = false
	_sprite.offset = Vector2(10.0, -20.0)
	_near(_now(), Vector3(0.6, 0.1, 0.0), "centred with offset (offset +Y is up)")
	_sprite.centered = false
	_near(_now(), Vector3(1.6, 0.6, 0.0), "non-centred: the bottom-left corner sits at the offset")


func _test_rig_transform() -> void:
	_reset()
	_rig.canvas_transform = Transform2D(0.0, Vector2(-4.0, 3.0))
	_skeleton.transform = Transform2D(0.2, Vector2(100.0, 50.0))
	_arm.transform = Transform2D(0.4, Vector2(1.2, 1.2), 0.0, Vector2(5.0, -6.0))
	_hand.transform = Transform2D(-0.3, Vector2(25.0, 0.0))
	_grip.position = Vector2(6.0, 2.0)
	var pixel := _rig.canvas_transform * (_skeleton.transform * _arm.transform * _hand.transform * _grip.transform).origin
	_check(pixel.distance_to(_grip.get_global_transform_with_canvas().origin) < EPS, "engine canvas transform matches the bone chain")
	_near(_now(), _chain(_sprite) * _expected_local(pixel), "transformed Bone2D chain + canvas transform")


func _test_eight_directions(billboard: bool) -> void:
	_reset()
	var mode := "billboard" if billboard else "plain"
	_sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED if billboard else BaseMaterial3D.BILLBOARD_DISABLED
	_skeleton.position = Vector2(100.0, 50.0)
	_arm.transform = Transform2D.IDENTITY
	var centre: Variant = _now()
	_near(centre, _chain(_sprite).origin, "%s: the viewport centre is the sprite origin" % mode)
	if not (centre is Vector3):
		return
	_hand.position = Vector2(30.0, 0.0)
	var axes := _view_basis() if billboard else Basis.IDENTITY
	for k in range(8):
		var angle := k * PI / 4.0
		_arm.rotation = angle
		var step := Vector2(cos(angle), sin(angle)) * 30.0 * PIXEL
		var grip: Variant = _now()
		_near(grip, (centre as Vector3) + axes * Vector3(step.x, -step.y, 0.0), "%s: hand moved %s" % [mode, NAMES[k]])
		if grip is Vector3:
			var screen := axes.inverse() * ((grip as Vector3) - (centre as Vector3))
			_check(AnchorScript.facing_8(Vector3(screen.x, 0.0, -screen.y), 0.0) == NAMES[k],
				"%s: facing_8 of the hand motion is %s" % [mode, NAMES[k]])
		_check(AnchorScript.facing_8(Vector3(cos(angle), 0.0, sin(angle))) == NAMES[k], "facing_8 world motion %s" % NAMES[k])
	_check(AnchorScript.facing_8(Vector3(0.05, 0.0, 0.0)) == &"", "facing_8 dead zone")
	_check(AnchorScript.facing_8(Vector3(NAN, 0.0, 1.0)) == &"", "facing_8 rejects non-finite motion")


func _test_mirror() -> void:
	_reset()
	_skeleton.transform = Transform2D(0.0, Vector2(-1.0, 1.0), 0.0, Vector2(200.0, 0.0))
	_near(_now(), Vector3(-0.5, 0.3, 0.0), "a mirrored 2D rig (scale.x = -1) puts the grip at pixel (50, 20)")
	_sprite.flip_h = true
	_near(_now(), Vector3(0.5, 0.3, 0.0), "mirrored rig + flip_h restore the side")


func _test_movement() -> void:
	_reset()
	_actor.position = Vector3(3.0, 0.0, -2.0)
	_visual.transform = Transform3D(Basis(Vector3.UP, 0.6).scaled(Vector3.ONE * 1.5), Vector3(0.0, 0.2, 0.0))
	_sprite.position = Vector3(0.0, 1.0, 0.0)
	var expected := _chain(_sprite) * _expected_local(Vector2(150.0, 20.0))
	_near(_now(), expected, "plain quad follows actor, rotated / scaled visual and sprite transforms")
	_actor.position += Vector3(1.0, 0.0, 1.0)
	_near(_now(), expected + Vector3(1.0, 0.0, 1.0), "moving the actor moves the grip in the same frame")
	_arm.position = Vector2(160.0, 20.0)
	_near(_now(), _chain(_sprite) * _expected_local(Vector2(160.0, 20.0)), "moving the hand moves the grip at once")


func _test_billboard() -> void:
	_reset()
	_sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_actor.position = Vector3(-1.0, 0.0, 2.0)
	_visual.transform = Transform3D(Basis(Vector3.UP, 0.6).scaled(Vector3.ONE * 1.5), Vector3.ZERO)
	_sprite.position = Vector3(0.0, 1.0, 0.0)
	var local := _expected_local(Vector2(150.0, 20.0))
	var view := _view_basis()
	_near(_now(), _chain(_sprite).origin + view * (local * 1.5), "billboard: camera basis, global scale kept")
	_visual.rotation.y = -1.1
	var origin := _chain(_sprite).origin
	var grip: Variant = _now()
	_near(grip, origin + view * (local * 1.5), "billboard ignores the visual yaw")
	if grip is Vector3:
		var offset := (grip as Vector3) - origin
		_check(absf(offset.dot(view.z)) < EPS and absf(offset.dot(view.x) - local.x * 1.5) < EPS
			and absf(offset.dot(view.y) - local.y * 1.5) < EPS, "billboard: the grip lies on the camera plane at the rig offset")
	_camera.clear_current(false)
	_rejects("Camera3D", "billboard without a current camera")
	_camera.make_current()
	_valid("billboard with the camera current again")


func _test_rejections() -> void:
	_reset()
	_valid("baseline")
	var other := SubViewport.new()
	other.name = "OtherRig"
	other.size = VIEW
	other.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_world.add_child(other)
	_sprite.texture = other.get_texture()
	_rejects("texture", "a Sprite3D showing another SubViewport")
	_sprite.texture = null
	_rejects("texture", "a Sprite3D without a texture")
	_reset()
	_rig.size = Vector2i(4096, 8)
	_rejects("size", "an oversized SubViewport")
	_reset()
	_rig.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_rejects("UPDATE_DISABLED", "a frozen SubViewport (render_target_update_mode = UPDATE_DISABLED)")
	_rig.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_valid("a SubViewport updated when visible")
	_reset()
	_arm.position = Vector2(260.0, 20.0)
	_rejects("outside", "a hand outside the viewport")
	_reset()
	_grip.position = Vector2(INF, 0.0)
	_rejects("hand transform is not finite", "a non-finite hand")
	_reset()
	# Collapse the LEAF marker, not a parent bone: a zero scale on a Node2D is
	# turned into an epsilon by the setter, and a truly singular parent makes the
	# engine log affine_invert errors. det = 1e-11 < MIN_DETERMINANT (1e-10).
	_grip.transform = Transform2D(0.0, Vector2(0.00000000001, 1.0), 0.0, Vector2.ZERO)
	_rejects("hand transform is singular", "a collapsed hand marker")
	_reset()
	_sprite.pixel_size = NAN
	_rejects("pixel_size", "a NaN pixel_size")
	_reset()
	# Tiny but non-zero scale on the leaf Sprite3D: det = 1e-11 < MIN_DETERMINANT.
	_sprite.transform = Transform3D(Basis.from_scale(Vector3(1.0, 0.00000000001, 1.0)), Vector3.ZERO)
	_rejects("Sprite3D global basis", "a singular sprite")
	_reset()
	_sprite.scale = Vector3(-1.0, 1.0, 1.0)
	_rejects("Sprite3D global basis", "a negative-scale sprite")
	_reset()
	_sprite.axis = Vector3.AXIS_Y
	_rejects("axis", "a Y-axis sprite")
	_reset()
	_sprite.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	_rejects("billboard", "a Y-billboard sprite")
	_reset()
	_sprite.fixed_size = true
	_rejects("fixed_size", "a fixed-size sprite")
	_reset()
	_sprite.region_enabled = true
	_rejects("full texture", "a region sprite")
	_reset()
	_sprite.hframes = 2
	_rejects("full texture", "a sprite-sheet sprite")
	_reset()
	_sprite.material_override = StandardMaterial3D.new()
	_rejects("material_override", "a sprite with a material override")
	_reset()
	_anchor.max_grip_distance = 0.1
	_rejects("max_grip_distance", "a grip too far from the anchor")
	_reset()
	_anchor.sprite_path = ^"../Rig"
	_rejects("Sprite3D", "sprite_path to a non-Sprite3D")
	_anchor.sprite_path = ^"../Body"
	var stray := Node2D.new()
	stray.name = "Stray"
	_visual.add_child(stray)
	_anchor.hand_path = ^"../Stray"
	_rejects("SubViewport", "a hand outside any SubViewport")
	_anchor.hand_path = HAND_PATH
	_valid("valid again after every rejection")


func _test_expiry() -> void:
	_reset()
	_valid("before expiry")
	_grip.free()
	_rejects("hand_path", "a freed hand marker")
	_grip = _marker(_hand)
	_anchor.refresh_rig()
	_valid("refresh_rig picks up the replacement marker")
	_sprite.free()
	_rejects("sprite_path", "a freed Sprite3D")
	_sprite = Sprite3D.new()
	_sprite.name = "Body"
	_visual.add_child(_sprite)
	_anchor.refresh_rig()
	_reset()
	_valid("refresh_rig picks up the replacement sprite")
	_visual.remove_child(_anchor)
	_rejects("scene tree", "a detached anchor")
	_check(_anchor.weapon_grip_or_fallback() == _anchor.position, "a detached anchor falls back to its local position")
	_visual.add_child(_anchor)
	_valid("re-entering the tree resolves again")


func _test_fallback() -> void:
	_reset()
	var marker := Marker3D.new()
	marker.name = "PlainAnchor"
	marker.position = Vector3(0.2, 0.9, 0.0)
	_visual.add_child(marker)
	_near(AnchorScript.resolve_grip(marker), marker.global_position, "an ordinary Marker3D resolves to its global_position")
	_check(typeof(AnchorScript.resolve_grip(null)) == TYPE_NIL, "no anchor resolves to null")
	var bare: AnchorScript = AnchorScript.new()
	bare.name = "BareAnchor"
	bare.position = Vector3(0.0, 0.8, 0.1)
	_visual.add_child(bare)
	_check(typeof(bare.weapon_grip_world()) == TYPE_NIL and bare.rig_problem().contains("sprite_path and hand_path"),
		"an unconfigured bridge returns null")
	_near(bare.weapon_grip_or_fallback(), bare.global_position, "an unconfigured bridge falls back to global_position")
	_near(AnchorScript.resolve_grip(bare), bare.global_position, "resolve_grip falls back for an unconfigured bridge")
	var grip: Variant = _now()
	_near(AnchorScript.resolve_grip(_anchor), grip if grip is Vector3 else Vector3.INF, "resolve_grip uses a valid bridge")
	_sprite.axis = Vector3.AXIS_X
	_near(AnchorScript.resolve_grip(_anchor), _anchor.global_position, "resolve_grip falls back for a rejected rig")


func _test_no_mutation() -> void:
	_reset()
	_skeleton.transform = Transform2D(0.3, Vector2.ZERO)
	var before := [_anchor.transform, _sprite.transform, _visual.transform, _skeleton.transform, _arm.transform,
		_grip.transform, _rig.size, _rig.canvas_transform, _rig.render_target_update_mode, _sprite.texture]
	var first: Variant = _now()
	var second: Variant = _now()
	var fallback := _anchor.weapon_grip_or_fallback()
	_check(first is Vector3 and second is Vector3 and first == second and fallback == first, "repeated calls agree")
	var after := [_anchor.transform, _sprite.transform, _visual.transform, _skeleton.transform, _arm.transform,
		_grip.transform, _rig.size, _rig.canvas_transform, _rig.render_target_update_mode, _sprite.texture]
	_check(before == after, "the call writes no node")


func _test_authored_scene() -> void:
	# The artist path: a ViewportTexture with viewport_path inside a scene.
	var source := Node3D.new()
	source.name = "AuthoredVisual"
	var rig := SubViewport.new()
	rig.name = "Rig"
	rig.size = VIEW
	rig.transparent_bg = true
	rig.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	source.add_child(rig)
	rig.owner = source
	var grip := Marker2D.new()
	grip.name = "Grip"
	grip.position = Vector2(150.0, 20.0)
	rig.add_child(grip)
	grip.owner = source
	var body := Sprite3D.new()
	body.name = "Body"
	body.pixel_size = PIXEL
	var texture := ViewportTexture.new()
	# As the editor authors it: local to scene, so each instance gets its own
	# copy whose get_local_scene() is the instance root.
	texture.resource_local_to_scene = true
	texture.viewport_path = ^"Rig"
	body.texture = texture
	source.add_child(body)
	body.owner = source
	var anchor: AnchorScript = AnchorScript.new()
	anchor.name = "WeaponAnchor"
	anchor.position = Vector3(0.0, 0.5, 0.0)
	anchor.sprite_path = ^"../Body"
	anchor.hand_path = ^"../Rig/Grip"
	source.add_child(anchor)
	anchor.owner = source
	var packed := PackedScene.new()
	var packed_ok := packed.pack(source) == OK
	source.free()
	_check(packed_ok, "the authored rig packs in memory")
	if not packed_ok:
		return
	var instance := packed.instantiate() as Node3D
	_check(instance != null, "the authored rig instantiates")
	if instance == null:
		return
	var report := Audit.audit_instance(instance)
	_check((report["errors"] as PackedStringArray).is_empty(), "the authored rig passes ActorVisualAudit: %s" % [report["errors"]])
	instance.position = Vector3(-5.0, 0.0, 0.0)
	_world.add_child(instance)
	# The ViewportTexture binds to its viewport once the instance is ready; let a frame pass.
	await process_frame
	var placed := instance.get_node_or_null(^"WeaponAnchor") as AnchorScript
	_check(placed != null, "the authored anchor keeps its script")
	var placed_body := instance.get_node_or_null(^"Body") as Sprite3D
	var placed_texture: ViewportTexture = null
	if placed_body != null:
		placed_texture = placed_body.texture as ViewportTexture
	_check(placed_texture != null and placed_texture.get_local_scene() == instance
		and instance.get_node_or_null(placed_texture.viewport_path) == instance.get_node_or_null(^"Rig"),
		"the instance owns a local ViewportTexture pointing at its own Rig")
	if placed != null:
		_near(placed.weapon_grip_world(), Vector3(-4.5, 0.3, 0.0), "a scene ViewportTexture is accepted ('%s')" % placed.rig_problem())


func _teardown(baseline: int) -> void:
	var anchor := _anchor
	var sprite := _sprite
	var rig := _rig
	_world.free()
	_check(not is_instance_valid(anchor) and not is_instance_valid(sprite) and not is_instance_valid(rig),
		"teardown frees the whole rig")
	_check(typeof(AnchorScript.resolve_grip(anchor)) == TYPE_NIL, "a freed anchor resolves to null")
	_check(root.get_child_count() == baseline, "no node is left in the tree")


# --------------------------------------------------------------- helpers --

func _now() -> Variant:
	return _anchor.weapon_grip_world()


func _expected_local(pixel: Vector2) -> Vector3:
	# Sprite3D quad point of a texture pixel, from the engine's own item rect.
	var rect := _sprite.get_item_rect()
	var u := rect.size.x - pixel.x if _sprite.flip_h else pixel.x
	var v := rect.size.y - pixel.y if _sprite.flip_v else pixel.y
	return Vector3(rect.position.x + u, rect.position.y + rect.size.y - v, 0.0) * _sprite.pixel_size


func _chain(node: Node3D) -> Transform3D:
	# Global transform composed from local transforms (independent of the cache).
	var result := node.transform
	var parent := node.get_parent()
	while parent is Node3D:
		result = (parent as Node3D).transform * result
		parent = parent.get_parent()
	return result


func _view_basis() -> Basis:
	return Basis.from_euler(_camera.rotation)


func _node3d(node_name: String, parent: Node) -> Node3D:
	var node := Node3D.new()
	node.name = node_name
	parent.add_child(node)
	return node


func _bone(node_name: String, parent: Node) -> Bone2D:
	var bone := Bone2D.new()
	bone.name = node_name
	bone.set_autocalculate_length_and_angle(false)
	bone.set_length(16.0)
	bone.rest = Transform2D.IDENTITY
	parent.add_child(bone)
	return bone


func _marker(parent: Node) -> Marker2D:
	var marker := Marker2D.new()
	marker.name = "Grip"
	parent.add_child(marker)
	return marker


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAIL weapon_rig_anchor: ", label)


func _near(value: Variant, expected: Vector3, label: String) -> void:
	var ok := value is Vector3 and (value as Vector3).distance_to(expected) < EPS
	_check(ok, "%s: got %s, expected %s" % [label, value, expected])


func _valid(label: String) -> void:
	var grip: Variant = _now()
	_check(grip is Vector3 and _anchor.rig_problem() == "", "%s: got %s ('%s')" % [label, grip, _anchor.rig_problem()])


func _rejects(keyword: String, label: String) -> void:
	var grip: Variant = _anchor.weapon_grip_world()
	var problem := _anchor.rig_problem()
	_check(typeof(grip) == TYPE_NIL and problem.contains(keyword),
		"%s is rejected ('%s'): got %s, problem '%s'" % [label, keyword, grip, problem])
	if _anchor.is_inside_tree():
		_near(_anchor.weapon_grip_or_fallback(), _anchor.global_position, label + " falls back to global_position")
