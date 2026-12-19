@tool
extends "res://scripts/presentation/actors/actor_visual.gd"

## One authored sheet, two regions. The upper body can fire while the feet
## keep their stride. Both regions always use the same facing and outfit.
const CELL := Vector2(64, 56)
const FEET := Vector2(32, 53)
const BELT := 34.0
const OUTFITS := {&"gun_trail": 1, &"gun_hunter": 2, &"gun_sunset": 3}
const SCATTER_OUTFITS := {&"scatter_convoy": 1, &"scatter_cistern": 2, &"scatter_bastion": 3}
const TOP_DOWN := Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
const AIM := 18
const KICK := 19
const SHIFT := 23

@export_group("Footwork")
@export_range(0.1, 1.0) var run_threshold := 0.72
@export_range(0.1, 6.0) var walk_hz := 1.55
@export_range(0.1, 6.0) var run_hz := 2.45
@export_range(0.01, 0.25) var shift_seconds := 0.075
@export_group("Firearm")
@export var shotgun := false
@export_range(0.01, 0.2) var draw_frame_seconds := 0.05
@export_range(0.01, 0.2) var recoil_frame_seconds := 0.05
@export_range(0.0, 1.0) var hold_seconds := 0.32

var facing := 0
var pose := 0
var outfit := 0
var _feet_pose := 0
var _idle := 0.0
var _stride := 0.0
var _moving := false
var _shift_left := 0.0
var _pace := 0.0
var _hold := 0.0
var _draw := 0.0
var _recoil := 0.0

@onready var upper: Sprite3D = $Upper
@onready var lower: Sprite3D = $Lower


static func outfit_row(id: StringName, is_shotgun: bool) -> int:
	return (SCATTER_OUTFITS if is_shotgun else OUTFITS).get(id, 0)


func set_outfit(id: StringName) -> void:
	outfit = outfit_row(id, shotgun)
	_show_pose()


func cell_point(pixel: Vector2) -> Vector3:
	# Billboard coordinates are measured from the centre of the feet, not
	# from the top of either cropped region. Match the actual camera basis.
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	var axes := camera.global_basis.orthonormalized() if camera != null else TOP_DOWN
	var delta := (pixel - FEET) * upper.pixel_size * upper.global_basis.x.length()
	return upper.global_position + axes.x * delta.x - axes.y * delta.y


func _face(direction: Vector3) -> void:
	if direction.length_squared() > 0.001:
		facing = posmod(roundi(atan2(direction.x, direction.z) / (PI * 0.25)), 8)


func snap_shot(aim: Vector3) -> void:
	# Instant triggers (also rapid fire) never wait on anticipation frames.
	_face(aim)
	_draw = 2.0
	_hold = hold_seconds
	_recoil = 2.0 * recoil_frame_seconds
	pose = KICK
	_show_pose()


func holster() -> void:
	_hold = 0.0
	_draw = 0.0
	_recoil = 0.0
	pose = _feet_pose
	_show_pose()


func advance_motion(delta: float, move: Vector3, aim: Vector3, aiming: bool, action: StringName) -> void:
	if action == &"death":
		return
	_hold = hold_seconds if aiming else maxf(0.0, _hold - delta)
	_recoil = maxf(0.0, _recoil - delta)
	var raised := _hold > 0.0 or aiming or action == &"attack" or _recoil > 0.0
	_draw = move_toward(_draw, 2.0 if raised else 0.0, delta / draw_frame_seconds)
	var forward := aim if (raised or _draw > 0.0 or move.is_zero_approx()) and not aim.is_zero_approx() else move
	_face(forward)
	_step_feet(delta, move, forward)
	if _recoil > 0.0:
		pose = KICK if _recoil > recoil_frame_seconds else KICK + 1
	elif _draw >= 2.0:
		pose = AIM
	elif _draw > 0.0:
		pose = (16 if _draw <= 1.0 else 17) if raised else (21 if _draw > 1.0 else 22)
	else:
		pose = _feet_pose
	_show_pose()


func _step_feet(delta: float, move: Vector3, forward: Vector3) -> void:
	var amount := clampf(move.length(), 0.0, 1.0)
	if _moving != (amount > 0.01):
		_moving = amount > 0.01
		_shift_left = shift_seconds
		_stride = 0.0
		_idle = 0.0
	_pace = move_toward(_pace, amount, 3.0 * delta)
	if _shift_left > 0.0:
		_shift_left -= delta
		_feet_pose = SHIFT
	elif _moving:
		var running := _pace >= run_threshold
		var rate := run_hz if running else walk_hz
		var reverse := move.dot(forward) < 0.0
		_stride = fposmod(_stride + delta * rate * (-1.0 if reverse else 1.0), 1.0)
		_feet_pose = (10 if running else 4) + int(_stride * 6.0)
	else:
		_idle = fposmod(_idle + delta * 3.5, 4.0)
		_feet_pose = int(_idle)


func _show_pose() -> void:
	if not is_node_ready():
		return
	var y := (outfit * 8 + facing) * CELL.y
	var feet := _feet_pose if _moving else pose
	upper.region_rect = Rect2(pose * CELL.x, y, CELL.x, BELT)
	lower.region_rect = Rect2(feet * CELL.x, y + BELT, CELL.x, CELL.y - BELT)
