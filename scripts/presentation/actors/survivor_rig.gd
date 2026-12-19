@tool
extends "res://scripts/presentation/actors/actor_visual.gd"

# Authored local transforms are the neutral pose. Preserve artist placement
# and add only motion offsets. No bone searches, files or resources per tick.
@export_group("Costume")
@export var ranged := false
@export var sidearm := false
## Either front / quarter / side / back, or all eight headings from S through SE.
@export var heads: Array[Texture2D]
@export var bodies: Array[Texture2D]
@export var boots: Array[Texture2D]
@export_group("Motion")
@export_range(0.1, 5.0) var strides_per_second := 1.9
@export_range(0.0, 0.9) var stride := 0.44
@export_range(0.0, 12.0) var strafe_pixels := 6.0
@export_range(0.0, 16.0) var bounce := 5.0
@export_range(0.0, 1.0) var follow_through := 0.32
@export_group("Hands")
@export_range(10.0, 50.0) var hand_length := 33.0
@export_range(6.0, 52.0) var grip_distance := 30.0
@export_range(0.0, 22.0) var recoil_travel := 9.0
@export var tucked_grip := Vector2(17, -23)
@export var rest_hand := Vector2(26.0, -3.0)
@export_range(0.0, 1.0) var cloth_swing := 0.22

@onready var bones: Skeleton2D = $Rig/Bones
@onready var spine: Bone2D = $Rig/Bones/Spine
@onready var head: Bone2D = $Rig/Bones/Spine/Head
@onready var back: Bone2D = $Rig/Bones/Spine/Back
@onready var loose: Bone2D = $Rig/Bones/Spine/Loose
@onready var arms: Array[Bone2D] = [$Rig/Bones/Spine/FarArm, $Rig/Bones/Spine/NearArm]
@onready var hands: Array[Bone2D] = [$Rig/Bones/Spine/FarArm/Forearm, $Rig/Bones/Spine/NearArm/Forearm]
@onready var legs: Array[Bone2D] = [$Rig/Bones/FarLeg, $Rig/Bones/NearLeg]
@onready var shins: Array[Bone2D] = [$Rig/Bones/FarLeg/Shin, $Rig/Bones/NearLeg/Shin]
@onready var origin := bones.position
@onready var rig_scale: float = absf(bones.scale.x)
@export var rear_shoulder := Vector2(50, -67)
var facing := -1
var _speed := 0.0
var _motion := 0.0
var _clock := 0.0
var _step := 0.0
var _attack := 0.0
var _returning := false
var _side := 0.0
var _backward := false
var _reverse := false
var _strafe := 0.0
var _side_step := 0.0

func _ready() -> void:
	super()
	if Engine.is_editor_hint():
		set_process(false)
		return
	set_rig_motion(Vector3.ZERO, Vector3.BACK)
	_process(0.0)

# Keep the mask, lenses, hair and face on their own palette. The
# weapon lives beside Bones, so each slot can change independently.
func set_outfit_tint(tint: Color) -> void:
	$Rig/Bones/Spine/Art.self_modulate = tint
	back.modulate = tint
	loose.modulate = tint
	for arm in arms:
		arm.modulate = tint
	for leg in legs:
		leg.modulate = tint


func set_rig_motion(move: Vector3, aim: Vector3) -> void:
	_speed = clampf(move.length(), 0.0, 1.0)
	var dir := aim if aim.length_squared() > 0.001 else move
	if dir.length_squared() < 0.001:
		return
	var forward := dir.normalized()
	_strafe = clampf(move.x * forward.z - move.z * forward.x, -1.0, 1.0)
	if _speed > 0.001:
		_reverse = move.dot(forward) < -0.12
	var sector := posmod(roundi(atan2(dir.x, dir.z) / (PI * 0.25)), 8)
	if sector == facing:
		return
	facing = sector
	var angle := mini(sector, 8 - sector)
	_backward = angle >= 3
	_side = 1.0 if angle == 2 else (0.65 if angle % 2 else 0.0)
	bones.scale.x = -rig_scale if sector >= 1 and sector <= 3 else rig_scale
	var cell := mini(angle, 3)
	# Keep pose mirroring independent from anatomical left/right details.
	var reflected := bones.scale.x < 0
	var face := $Rig/Bones/Spine/Head/Art as Sprite2D
	var torso := $Rig/Bones/Spine/Art as Sprite2D
	face.texture = heads[sector if heads.size() == 8 else cell]
	face.flip_h = reflected and heads.size() == 8
	torso.texture = bodies[sector if bodies.size() == 8 else cell]
	torso.flip_h = reflected and bodies.size() == 8
	if sidearm:
		loose.position.x = loose.rest.origin.x * (-1.0 if _backward != reflected else 1.0) * (1.0 - _side * 0.62)
	head.position.x = head.rest.origin.x - 6.0 * _side
	for i in 2:
		var shoe := shins[i].get_node("Art") as Sprite2D
		var lateral := angle in [1, 2, 3]
		shoe.texture = boots[1 if lateral else (2 if _backward else 0)]
		shoe.flip_h = lateral
		shoe.position.x = -6.0 if lateral else 0.0
		legs[i].position.x = legs[i].rest.origin.x * (1.0 - 0.55 * _side)
		arms[i].position.x = arms[i].rest.origin.x * (1.0 - 0.74 * _side)
	back.z_index = 8 if _backward else -6
	back.position.x = back.rest.origin.x + (12.0 if sidearm else (29.0 if ranged else 18.0)) * _side
	loose.z_index = 9 if _backward else (4 if ranged else -5)
	if sidearm and sector in [2, 3]:
		loose.z_index = -5
	arms[0].z_index = 4 if _backward else -4
	hands[0].z_index = 4 if _backward or ranged else -3

func _process(delta: float) -> void:
	_clock = fmod(_clock + delta * 2.8, TAU)
	_motion = move_toward(_motion, _speed, delta * 8.0)
	_side_step = move_toward(_side_step, _strafe, delta * 9.0)
	_step = fmod(_step + delta * TAU * strides_per_second * _motion * (-1.0 if _reverse else 1.0), TAU)
	var stroke := sin(PI * (1.0 - _attack)) if not ranged else _attack * _attack
	var sway := sin(_step) * _motion
	var lift := absf(sway)
	bones.position = origin + (Vector2(sway * 1.7, -bounce * lift) * rig_scale).round()
	spine.position.y = spine.rest.origin.y + sin(_clock) * 1.6
	spine.rotation = -_side * (0.045 + 0.09 * _motion) + sway * 0.023 + stroke * (0.1 if ranged else (follow_through if _returning else -follow_through))
	head.rotation = -spine.rotation * 0.55 + 0.036 * sin(_clock - 0.3)
	back.rotation = (0.035 * sway if ranged else -cloth_swing * (0.25 * sin(_clock) + _side * _motion + 0.45 * sway))
	loose.rotation = -cloth_swing * (0.3 * sin(_clock - 0.6) + _motion * _side + sway * 0.6)
	for i in 2:
		var beat := sway if i == 1 else -sway
		var knee := maxf(0.0, beat)
		var lateral := _side_step * beat
		legs[i].position.x = legs[i].rest.origin.x * (1.0 - 0.55 * _side) + lateral * strafe_pixels * (1.0 - _side)
		legs[i].rotation = beat * stride * (_side + 0.16) * (1.0 - 0.75 * absf(_side_step))
		legs[i].position.y = legs[i].rest.origin.y - knee * 10.0 + lift * bounce
		shins[i].rotation = -knee * 0.50

# The current state and attack clock belong to ActorVisualBinding.
# Both hand targets are computed in canvas pixels. The solver leaves the
# authored bone lengths intact and clamps unreachable targets at full reach.
func hold_weapon(axis: Vector3, axes: Basis, carry: float, returning: bool, state: StringName, weight: float, fold: float) -> void:
	_attack = weight if state == &"attack" else 0.0
	_returning = returning
	var direction := Vector2(axis.dot(axes.x) * signf(bones.scale.x), -axis.dot(axes.y))
	var middle := Vector2(-14.0 * _side, -33.0 + (7.0 if returning else 0.0))
	if ranged:
		if facing == 4:
			middle = Vector2(49, -62) if sidearm else rear_shoulder
		else:
			middle = Vector2(16.0 - (64.0 if sidearm else 48.0) * _side, -41.0)
			if _backward:
				middle.x -= 9.0
		middle -= direction * recoil_travel * _attack * _attack
	else:
		middle += direction * (5.0 + 5.0 * sin(_attack * PI))
	var near_point := middle - direction * grip_distance * 0.5
	var far_point := middle + direction * grip_distance * 0.5
	# On a cross-body cut the hands exchange their screen order. The
	# original grip marker stays attached to the same anatomical hand.
	if ranged:
		near_point = near_point.lerp(tucked_grip, fold)
		far_point = near_point + direction * grip_distance
	if sidearm:
		far_point = near_point + Vector2(3, 5)
	var rest := rest_hand
	if not ranged:
		# Carry the shaft over the same shoulder as the raised wrist.
		rest.x = -absf(rest.x) if _side > 0.0 else absf(rest.x)
		rest.y -= 24.0
	near_point = near_point.lerp(rest, carry)
	far_point = far_point.lerp(Vector2(-28, -6), carry)
	_reach(1, near_point, -1.0)
	_reach(0, far_point, 1.0)
	arms[0].z_index = 4 if not _backward else -4
	hands[0].z_index = 7 if not _backward else -3

func _reach(i: int, target: Vector2, bend: float) -> void:
	var upper := arms[i]
	var fore := hands[i]
	var reach := spine.transform.affine_inverse() * target - upper.position
	var length_a := fore.position.length()
	var length_b := hand_length
	var span := clampf(reach.length(), absf(length_a - length_b) + 0.05, length_a + length_b - 0.05)
	var shoulder := acos(clampf((span*span + length_a*length_a - length_b*length_b)/(2.0*length_a*span), -1.0, 1.0))
	var elbow := acos(clampf((span*span - length_a*length_a - length_b*length_b)/(2.0*length_a*length_b), -1.0, 1.0))
	upper.rotation = atan2(-reach.x, reach.y) + bend * shoulder
	fore.rotation = -bend * elbow
