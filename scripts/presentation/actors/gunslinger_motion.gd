@tool
extends "res://scripts/presentation/actors/sheet_motion.gd"

const OUTFITS := {&"gun_trail": 1, &"gun_hunter": 2, &"gun_sunset": 3}
const SCATTER_OUTFITS := {&"scatter_convoy": 1, &"scatter_cistern": 2, &"scatter_bastion": 3}
const AIM := 18
const KICK := 19

@export_group("Firearm")
@export var shotgun := false
@export_range(0.01, 0.2) var draw_frame_seconds := 0.05
@export_range(0.01, 0.2) var recoil_frame_seconds := 0.05
@export_range(0.0, 1.0) var hold_seconds := 0.32

var _hold := 0.0
var _draw := 0.0
var _recoil := 0.0
## Keep the continuous shot heading alongside the eight body rows, including
## a delayed volley that uses a different heading from the current input.
var barrel_aim := Vector3.BACK
var cursor_target := Vector3.INF


static func outfit_row(id: StringName, is_shotgun: bool) -> int:
	return (SCATTER_OUTFITS if is_shotgun else OUTFITS).get(id, 0)


func set_outfit(id: StringName) -> void:
	outfit = outfit_row(id, shotgun)
	_show_pose()


func snap_shot(aim: Vector3) -> void:
	# Instant triggers (also rapid fire) never wait on anticipation frames.
	if not barrel_aim.is_equal_approx(aim):
		cursor_target = Vector3.INF
	barrel_aim = aim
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
	if not forward.is_zero_approx():
		barrel_aim = forward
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
