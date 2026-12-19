extends AnimatedSprite3D

# ---------------------------------------------------------------------------
# WeaponLookView: shows one WeaponLook for one Player (docs/ARCHITECTURE.md
# "Weapon looks and skin accents"). Created by Player._attach_weapon_look() as
# a child of the weapon swing node (WeaponPivot/WeaponModel) and freed with it.
# Presentation only: nothing reads this node back for gameplay.
#
# POSE (sync_pose, every frame and right before drawing)
#   The sprite is top_level, so its pose is COMPOSED once from the swing node:
#   swing.global_transform * (art plane, anchor). Aim (WeaponPivot.look_at),
#   the swing / Whirlwind rotation and the Titan scale therefore apply exactly
#   once, never twice. The art lies flat in the swing node's horizontal plane
#   with its +X along the aim, so on screen it points where the shot goes, and
#   it never turns edge-on to the tilted camera. When the aim points to the
#   left of the screen the art is mirrored with flip_v plus a matching offset
#   (never a negative scale, which some renderers cull), so the grip stays in
#   the hands and the weapon is never upside down. A small deadband keeps the
#   choice while aiming straight up / down the screen. The origin is then
#   moved camera_nudge metres along the view axis (screen position unchanged
#   for the orthographic gameplay camera) to stay in front of the body.
#   HAND COVER: on a body sheet cell listed by the look (WeaponLook.hand_texel)
#   the grip is placed on that cell's drawn hand instead.
#
# ANIMATION
#   play_attack()  one call per REAL trigger / swing (Player._perform_attack),
#                  restarting from frame 0 (a retrigger never continues a half
#                  played attack)
#   rest()         the idle resting frame (attack end, combat disabled, travel)
#   The node inherits the Player's pause mode, so a paused tree freezes the
#   frames; nothing here uses a timer or a tween.
# ---------------------------------------------------------------------------

# Weapon-space plane of the art: texture +X along the aim (-Z), texture +Y to
# the left of the aim (-X), the face pointing up.
const ART_BASIS := Basis(Vector3(0.0, 0.0, -1.0), Vector3(-1.0, 0.0, 0.0), Vector3(0.0, 1.0, 0.0))
# |screen-side| of the aim below which the current mirror choice is kept.
const FLIP_DEADBAND := 0.08
# Camera axes used without a camera (a straight top-down view).
const TOP_DOWN := Basis(Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.0, -1.0), Vector3(0.0, 1.0, 0.0))

var look: WeaponLook = null
var swing_node: Node3D = null
var aim_node: Node3D = null
var body: AnimatedSprite3D = null
const RigAnchor := preload("res://scripts/presentation/actors/weapon_rig_anchor.gd")
var grip_anchor: Node3D
var flipped := false
# Diagnostics (tests; gameplay never reads them).
var attacks_started: int = 0
var rests: int = 0
var syncs: int = 0
var covered := false


func setup(weapon_look: WeaponLook, swing: Node3D, aim: Node3D, body_sprite: AnimatedSprite3D) -> void:
	# Call once before add_child. `swing` = WeaponModel, `aim` = WeaponPivot.
	look = weapon_look
	swing_node = swing
	aim_node = aim
	body = body_sprite
	name = "WeaponLookSprite"
	top_level = true
	sprite_frames = look.sprite_frames
	pixel_size = look.pixel_size
	centered = true
	billboard = BaseMaterial3D.BILLBOARD_DISABLED
	texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	shaded = false
	double_sided = true
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	animation = look.idle_animation
	frame = 0
	offset = look.sprite_offset(false)
	animation_finished.connect(_on_animation_finished)


func _enter_tree() -> void:
	if not RenderingServer.frame_pre_draw.is_connected(sync_pose):
		RenderingServer.frame_pre_draw.connect(sync_pose)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and is_instance_valid(held):
		held.visible = is_visible_in_tree()


func _exit_tree() -> void:
	if is_instance_valid(held):
		held.visible = false
	if RenderingServer.frame_pre_draw.is_connected(sync_pose):
		RenderingServer.frame_pre_draw.disconnect(sync_pose)


func _ready() -> void:
	sync_pose()


# Shoulder carry is a visual blend. The real attack axis is the swing basis.
# The binding owns animation priority and state. No input polling here.
const Binding := preload("res://scripts/presentation/actors/actor_visual_binding.gd")
const ReaperMotion := preload("res://scripts/presentation/actors/desert_reaper_motion.gd")
var _reaper: ReaperMotion
var _haft: Sprite3D
var binding: Binding
var hand_solver := Callable()
var held: Sprite2D
var grip_marker: Marker2D
var projected_tip := Vector2.ZERO
const Sidearms := preload("res://scripts/presentation/actors/sidearm_art.gd")
const Shotguns := preload("res://scripts/presentation/actors/shotgun_art.gd")
const FirearmMotion := preload("res://scripts/presentation/actors/gunslinger_motion.gd")
var is_shotgun := false
var sidearm_index := 0
var allow_sidearm := true
var sidearm_sprite: Sprite3D
var barrel_axis := Vector3.ZERO
var sight_target := Vector3.INF


## One snapshot per volley. Fade the hand offset by actual travel to the
## sight plane so the centre shot stays on the barrel line up to the cursor.
## Without a forward target, retain the short join to the swept physics ray.
class Launch:
	var offset: Vector3
	var origin: Vector3
	var progress := Vector3.ZERO

	func _init(start: Vector3, tip: Vector3, heading: Vector3, target: Vector3) -> void:
		offset = tip - start
		origin = start
		if target.is_finite():
			var distance := (target - start).dot(heading)
			if distance > 0.001:
				progress = heading / distance

	func remaining(at: Vector3, age: float) -> float:
		if progress == Vector3.ZERO:
			return 1.0 - age / 0.065
		return 1.0 - (at - origin).dot(progress)


## The eight weapon FX cells are drawn in world-row order, while legacy
## effects use screen octants starting at east. Rotate just the remainder.
static func effect_axes(axes: Basis, direction: Vector3, cell: int, weapon_row: bool) -> Basis:
	var draw := Vector2(direction.dot(axes.x), direction.dot(axes.y))
	var reference := (cell - 2 if weapon_row else cell) * (PI / 4.0)
	return axes.rotated(axes.z, draw.angle() - reference)


func _bind_sidearm() -> void:
	# Keep the original animation clock for overrides, diagnostics and the
	# shared attack lifecycle. Only the directional layer is visible.
	modulate.a = 0.0
	sidearm_sprite = Sprite3D.new()
	sidearm_sprite.name = "Sidearm"
	sidearm_sprite.pixel_size = Sidearms.PIXEL_SIZE
	sidearm_sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	sidearm_sprite.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	sidearm_sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sidearm_sprite.texture = Shotguns.ATLAS if is_shotgun else Sidearms.ATLAS
	sidearm_sprite.region_enabled = true
	sidearm_sprite.visible = false
	sidearm_sprite.top_level = true
	# A Sprite3D directly parented to an AnimatedSprite3D inherits its
	# modulation, including the hidden legacy sprite's zero alpha.
	var socket := Node3D.new()
	socket.name = "HandSocket"
	add_child(socket)
	socket.add_child(sidearm_sprite)


func _sync_sidearm(axes: Basis) -> void:
	var model := binding.model
	var pose: int = model.get("pose")
	sidearm_sprite.visible = is_shotgun or (pose >= 16 and pose <= 22)
	if not sidearm_sprite.visible:
		return
	var facing: int = model.get("facing")
	var grip := Shotguns.grip(facing, pose) if is_shotgun else Sidearms.grip(facing, pose)
	var hand: Vector3 = model.call(&"cell_point", grip)
	var depth := -0.035 if facing in [3, 4, 5] else 0.035
	var breech: Vector2
	if is_shotgun:
		breech = Shotguns.SOCKETS.breech
		sidearm_sprite.region_rect = Shotguns.cell(sidearm_index, facing, Shotguns.phase(pose))
		projected_tip = Shotguns.tip(sidearm_index, facing, pose) * Shotguns.PIXEL_SIZE
	else:
		breech = Sidearms.SOCKETS.breech
		sidearm_sprite.region_rect = Sidearms.cell(sidearm_index, facing, Sidearms.phase(pose))
		projected_tip = Sidearms.tip(sidearm_index, facing, pose) * Sidearms.PIXEL_SIZE
	barrel_axis = Vector3.ZERO
	sight_target = Vector3.INF
	var motion := model as FirearmMotion
	if motion != null and pose >= 17 and pose <= 21:
		# The painted barrel has perspective and recoil. Rotate around the
		# trigger hand using the bore, never the diagonal from grip to tip.
		var bore := projected_tip - breech * sidearm_sprite.pixel_size
		var aim := motion.barrel_aim
		var draw := Vector2(aim.dot(axes.x), -aim.dot(axes.y))
		var turn := bore.angle_to(draw)
		if motion.cursor_target.is_finite():
			# Solve for the rotated bore line passing through the cursor.
			# Close targets inside the barrel retain the shot heading.
			var delta := motion.cursor_target - hand
			var target := Vector2(delta.dot(axes.x), -delta.dot(axes.y))
			if target.length_squared() > projected_tip.length_squared() and target.dot(draw) > 0.0:
				sight_target = motion.cursor_target
				var lateral := bore.normalized().cross(projected_tip)
				turn = bore.angle_to(target) - asin(clampf(lateral / target.length(), -1.0, 1.0))
		axes = axes.rotated(axes.z, -turn)
		projected_tip = projected_tip.rotated(turn)
		barrel_axis = (axes.x * bore.x - axes.y * bore.y).normalized()
	sidearm_sprite.global_transform = Transform3D(axes, hand + axes.z * depth)


# During the roll into a backhand, the blade plane can face exactly
# edge-on. Reuse the shaft strip perpendicular to that plane so the thin
# handle keeps its thickness without moving the wrist, edge or trail.
func _bind_haft() -> void:
	var cell := sprite_frames.get_frame_texture(look.idle_animation, 0) as AtlasTexture
	if cell == null or cell.atlas != preload("res://assets/sprites/weapons/scythes.png"):
		return
	_haft = Sprite3D.new()
	_haft.name = "HaftProfile"
	_haft.texture = cell.atlas
	_haft.region_enabled = true
	_haft.region_rect = Rect2(cell.region.position + Vector2(0, 8), Vector2(48, 3))
	_haft.offset = Vector2(24 - look.grip.x, 0)
	_haft.pixel_size = pixel_size
	_haft.rotation.x = PI * 0.5
	_haft.texture_filter = texture_filter
	_haft.alpha_cut = alpha_cut
	_haft.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_haft.visible = false
	add_child(_haft)


func bind_rig(value: Binding) -> void:
	binding = value
	_reaper = value.model as ReaperMotion
	if _reaper != null:
		carry = _reaper.carry_weight if look.shoulder_carry else 0.0
		_bind_haft()
		return
	if allow_sidearm and is_instance_valid(value.model) and value.model.has_method(&"cell_point"):
		_bind_sidearm()
		return
	if is_instance_valid(value.model) and value.model.has_method(&"hold_weapon"):
		hand_solver = Callable(value.model, &"hold_weapon")
		if look.angle_atlas != null and look.angle_grips.size() == 4 and look.angle_muzzles.size() == 4 and look.angle_sizes.size() == 4:
			held = value.model.get_node_or_null("Rig/Held") as Sprite2D
			grip_marker = value.model.get_node_or_null("Rig/Bones/Spine/NearArm/Forearm/Grip") as Marker2D

func _draw_held(aim: Vector3, axes: Basis) -> void:
	# The canvas is shared with the forearms. One texel on either layer has the same size.
	var side := aim.dot(axes.x)
	var forward := Vector3.UP.cross(axes.x).normalized()
	var sector := roundi(atan2(absf(side), aim.dot(forward)) / (PI * 0.25))
	var grip := look.grip
	var tip := look.muzzle
	held.region_enabled = sector != 2
	if sector == 2:
		held.texture = sprite_frames.get_frame_texture(animation, frame)
		if animation == look.attack_animation and frame < look.attack_muzzles.size():
			tip = look.attack_muzzles[frame]
	else:
		var cell := sector if sector < 2 else sector - 1
		held.texture = look.angle_atlas
		held.region_rect = Rect2(Vector2(cell, look.angle_row) * 64, look.angle_sizes[cell])
		grip = look.angle_grips[cell]
		tip = look.angle_muzzles[cell]
	var mirror := -1.0 if side < -0.001 else 1.0
	var draw := Vector2(side, -aim.dot(axes.y))
	var barrel := (tip - grip) * Vector2(mirror, 1)
	var reference := Vector2(mirror, 0) if sector == 2 else barrel
	var turn := reference.angle_to(draw) if draw.length_squared() > 0.001 else 0.0
	if sector == 2 and wall_fold <= 0.01:
		turn = clampf(turn, -0.28, 0.28)
	held.transform = Transform2D(turn, Vector2(mirror, 1), 0.0, grip_marker.global_position.round())
	held.offset = -grip
	held.z_index = 5 if sector <= 1 else 6
	held.visible = is_visible_in_tree()
	projected_tip = barrel.rotated(turn) * pixel_size
	modulate.a = 0.0

func muzzle_point(direction: Vector3, fallback: Vector3) -> Vector3:
	# A lingering flash must not jump to a different aim on a quick turn.
	if sidearm_sprite != null and is_instance_valid(binding.model):
		if Sidearms.sector(direction) != binding.model.get("facing"):
			return fallback
		var plane := camera_axes()
		_sync_sidearm(plane)
		if not sidearm_sprite.visible:
			return fallback
		return sidearm_sprite.global_position + plane.x * projected_tip.x - plane.y * projected_tip.y
	if look.muzzle == Vector2.ZERO or (-aim_node.global_basis.z).normalized().dot(direction.normalized()) < 0.999:
		return fallback
	if is_instance_valid(held) and held.visible:
		var axes := camera_axes()
		return swing_node.global_position + axes.x * projected_tip.x - axes.y * projected_tip.y
	var texel := look.muzzle
	if animation == look.attack_animation and frame < look.attack_muzzles.size():
		texel = look.attack_muzzles[frame]
	var relative := (texel - look.grip) * pixel_size
	return global_transform * Vector3(relative.x, relative.y if flip_v else -relative.y, 0)

var next_backhand := false
var backhand := false
var carry := 0.0
var wall_fold := 0.0
var _guard_age := 0.0
var _breath := 0.0

func take_guard(next: bool, reverse: bool) -> void:
	next_backhand = next
	backhand = reverse
	_guard_age = 0.0
	if _reaper != null:
		# Even an immediate trigger starts on the resolved attack axis.
		carry = 0.0

func reset_guard() -> void:
	take_guard(false, false)
	carry = 0.0

func _advance_carry(delta: float) -> void:
	if not look.shoulder_carry or binding == null:
		return
	_breath = fmod(_breath + delta * 2.8, TAU)
	_guard_age += delta
	var titan := swing_node.scale.x > 1.01
	if titan:
		carry = 0.0
	if _guard_age >= look.chain_seconds:
		next_backhand = false
		backhand = false
	if _reaper != null:
		carry = 0.0 if titan else _reaper.carry_weight
		if carry >= 1.0 and _guard_age >= look.chain_seconds:
			swing_node.rotation = Vector3.ZERO
		return
	var resting := _guard_age >= look.chain_seconds and not titan and binding.current_action() == &""
	carry = move_toward(carry, 1.0 if resting else 0.0, delta / maxf(0.01, look.stow_seconds if resting else look.draw_seconds))
	if resting and carry >= 1.0:
		swing_node.rotation = Vector3.ZERO

func _shoulder_pose(axes: Basis, left: bool) -> Transform3D:
	# Sheet breathing is already baked into the wrist coordinates.
	var angle := deg_to_rad(_reaper.shoulder_degrees if _reaper != null else look.carry_degrees + 1.4 * sin(_breath))
	if left:
		angle = PI - angle
	var shaft := axes.x * cos(angle) + axes.y * sin(angle)
	var across := axes.y * cos(angle) - axes.x * sin(angle)
	var feet := binding.root.global_position
	var point := feet + axes.x * look.carry_offset.x + axes.y * (look.carry_offset.y + 0.012 * sin(_breath))
	# Roll the double-sided blade through the blend. A UV flip halfway
	# through the draw would jump the cutting edge to the opposite side.
	if left:
		across = -across
	return Transform3D(Basis(shaft, across, shaft.cross(across)), point - axes.z * 0.12)

func _process(delta: float) -> void:
	_advance_carry(delta)
	sync_pose()


func play_attack() -> void:
	if look == null or sprite_frames == null or not sprite_frames.has_animation(look.attack_animation):
		return
	play(look.attack_animation)
	set_frame_and_progress(0, 0.0)
	attacks_started += 1


func rest() -> void:
	if look == null or is_resting():
		return
	stop()
	animation = look.idle_animation
	frame = 0
	rests += 1


func is_resting() -> bool:
	return look != null and animation == look.idle_animation and frame == 0 and not is_playing()


func _on_animation_finished() -> void:
	if look != null and animation == look.attack_animation:
		rest()


static func screen_flip(aim: Vector3, screen_right: Vector3, previous: bool) -> bool:
	# true = mirror the art (the aim points to the LEFT of the screen).
	var flat_aim := Vector3(aim.x, 0.0, aim.z)
	var flat_right := Vector3(screen_right.x, 0.0, screen_right.z)
	if flat_aim.length_squared() < 0.000001 or flat_right.length_squared() < 0.000001:
		return previous
	var side := flat_aim.normalized().dot(flat_right.normalized())
	if side < -FLIP_DEADBAND:
		return true
	if side > FLIP_DEADBAND:
		return false
	return previous


func camera_axes() -> Basis:
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	return camera.global_basis.orthonormalized() if camera != null else TOP_DOWN


func sync_pose() -> void:
	if look == null or not is_inside_tree() or swing_node == null or not is_instance_valid(swing_node) \
			or not swing_node.is_inside_tree():
		return
	syncs += 1
	var axes := camera_axes()
	var aim := -(aim_node.global_basis.z if aim_node != null and is_instance_valid(aim_node) else swing_node.global_basis.z)
	# The scythe must keep its leading edge throughout a swing, including a full turn.
	var mirror := look.head_texels <= 0.0 and screen_flip(aim, axes.x, flipped)
	if mirror != flipped or flip_v != mirror:
		flipped = mirror
		flip_v = mirror
		offset = look.sprite_offset(mirror)
	# Only the visual swing origin follows the hand. WeaponPivot and attack
	# origins remain independent of poses, art offsets and character scale.
	var hold_basis := swing_node.global_basis
	if wall_fold > 0.0 and look.muzzle != Vector2.ZERO:
		# Fold the actual art around the grip. Keep the shot axis independent.
		hold_basis = hold_basis * Basis(Vector3.RIGHT, deg_to_rad(look.tuck_degrees * sqrt(wall_fold)))
	if hand_solver.is_valid():
		hand_solver.call(-hold_basis.z.normalized(), axes, carry, backhand,
			binding.requested_state(), binding.action_weight(), wall_fold)
	var grip: Variant = RigAnchor.resolve_grip(grip_anchor)
	if grip is Vector3 and (grip as Vector3).is_finite():
		swing_node.global_position = grip
	else:
		var forward := look.fallback_grip if body == null and binding == null else 0.0
		swing_node.position = Vector3.FORWARD * forward * (1.0 - wall_fold)
	var pose := Transform3D(hold_basis, swing_node.global_position) * Transform3D(ART_BASIS, look.anchor)
	var hand: Variant = _hand_point(axes)
	covered = hand is Vector3
	if covered:
		pose.origin = hand
	# When facing away the stock passes behind the shoulder and backpack.
	var depth := look.camera_nudge
	if _reaper != null and look.shoulder_carry:
		# The shaft crosses the billboard during a sweep. Depth follows the
		# blade, including the rear half of a Whirlwind, independently of aim.
		var blade_depth := -hold_basis.z.normalized().dot(axes.z)
		depth = lerpf(-0.31, 0.31, smoothstep(-0.2, 0.2, blade_depth))
	elif binding != null and look.rear_depth != 0.0:
		depth = lerpf(depth, look.rear_depth, smoothstep(0.32, 0.72, aim.normalized().dot(axes.y)))
	# The physical Titan crescent is mounted on the head in the swing plane.
	# Keep the enlarged steel edge one texel behind the spectral inlay.
	if look.head_texels > 0.0 and swing_node.scale.x > 1.01:
		depth = -pixel_size
	pose.origin += axes.z * depth
	if carry > 0.0 and binding != null and is_instance_valid(binding.root) and swing_node.scale.x < 1.01:
		# Follow the same octant boundary as the rig, also after aiming west.
		var left := ReaperMotion.shoulder_left(_reaper.facing) if _reaper != null else aim.dot(axes.x) < -sin(PI / 8.0)
		pose = pose.interpolate_with(_shoulder_pose(axes, left), smoothstep(0.0, 1.0, carry))
		# Carry rotates about the wrist. Translating toward a second pivot detaches the shaft.
		if grip is Vector3:
			pose.origin = grip + axes.z * lerpf(depth, -0.12, carry)
	if is_instance_valid(held) and is_instance_valid(grip_marker):
		_draw_held(-hold_basis.z.normalized(), axes)
	global_transform = pose
	if _haft != null:
		_haft.visible = absf(pose.basis.z.normalized().dot(axes.z)) < 0.36
	if sidearm_sprite != null and is_instance_valid(binding.model):
		_sync_sidearm(axes)


func _hand_point(axes: Basis) -> Variant:
	# HAND COVER: the world point of the drawn hand of the body's CURRENT frame
	# (see WeaponLook.hand_texel), or null.
	if body == null or not is_instance_valid(body) or not body.is_visible_in_tree() or body.sprite_frames == null:
		return null
	if not body.sprite_frames.has_animation(body.animation):
		return null
	var texture := body.sprite_frames.get_frame_texture(body.animation, body.frame)
	var texel: Variant = look.hand_texel(texture)
	if not texel is Vector2:
		return null
	var size := texture.get_size()
	var corner := body.offset - (size * 0.5 if body.centered else Vector2.ZERO)
	var column: float = (size.x - (texel as Vector2).x) if body.flip_h else (texel as Vector2).x
	var row: float = (texel as Vector2).y if body.flip_v else size.y - (texel as Vector2).y
	var plane := axes if body.billboard != BaseMaterial3D.BILLBOARD_DISABLED else body.global_basis.orthonormalized()
	return body.global_position + (plane.x * (corner.x + column) + plane.y * (corner.y + row)) * body.pixel_size
