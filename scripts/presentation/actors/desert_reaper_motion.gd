@tool
extends "res://scripts/presentation/actors/sheet_motion.gd"

## Shoulder carry, draw, cut and return share one wrist socket per authored
## frame. The cut borrows its exact duration and handedness from the real swing.
const OUTFITS := {&"reaper_linen": 1, &"reaper_twilight": 2, &"reaper_regent": 3}
const SOCKETS := preload("res://data/appearances/weapon_looks/scythe_sockets.tres")
static var _hands := [SOCKETS.grip_s, SOCKETS.grip_se, SOCKETS.grip_e, SOCKETS.grip_ne,
		SOCKETS.grip_n, SOCKETS.grip_nw, SOCKETS.grip_w, SOCKETS.grip_sw]

@export_group("Scythe")
@export_range(0.01, 0.3) var draw_seconds := 0.14
@export_range(0.05, 0.5) var recover_seconds := 0.22
@export_range(0.0, 1.0) var guard_seconds := 0.21
@export_range(0.0, 80.0) var shoulder_degrees := 32.0

var carry_weight := 1.0
var _remaining := 0.0
var _duration := 0.18
var _guard := 0.0
var _reverse := false
var _struck := false
var _direction := Vector3.ZERO


static func outfit_row(id: StringName) -> int:
	return OUTFITS.get(id, 0)


static func grip(sector: int, column: int) -> Vector2:
	return _hands[sector][column]


static func shoulder_left(sector: int) -> bool:
	return sector >= 1 and sector <= 4


func grip_pixel() -> Vector2:
	return grip(facing, pose)


func set_outfit(id: StringName) -> void:
	outfit = outfit_row(id)
	_show_pose()


func snap_cut(aim: Vector3, duration: float, reverse: bool) -> void:
	_direction = aim
	_face(aim)
	_duration = maxf(0.001, duration)
	_remaining = _duration
	_guard = guard_seconds
	_reverse = reverse
	_struck = true
	carry_weight = 0.0
	pose = 20 if reverse else 18
	_show_pose()


func holster() -> void:
	_remaining = 0.0
	_guard = 0.0
	_reverse = false
	_struck = false
	carry_weight = 1.0
	pose = _feet_pose
	_show_pose()


func advance_motion(delta: float, move: Vector3, aim: Vector3, aiming: bool, action: StringName) -> void:
	if action == &"death":
		return
	_remaining = maxf(0.0, _remaining - delta)
	if _remaining <= 0.0:
		_guard = maxf(0.0, _guard - delta)
	var raised := _remaining > 0.0 or _guard > 0.0 or aiming or action == &"attack"
	var forward := _direction if _remaining > 0.0 else aim
	if (not raised and carry_weight >= 1.0 and not move.is_zero_approx()) or forward.is_zero_approx():
		forward = move
	_face(forward)
	_step_feet(delta, move, forward)
	var seconds := draw_seconds if raised else recover_seconds
	carry_weight = move_toward(carry_weight, 0.0 if raised else 1.0, delta / maxf(0.001, seconds))
	if _remaining > 0.0:
		var step := clampi(int((1.0 - _remaining / _duration) * 3.0), 0, 2)
		pose = 20 - step if _reverse else 18 + step
	elif carry_weight >= 1.0:
		_struck = false
		_reverse = false
		pose = _feet_pose
	elif raised and _struck:
		pose = 18 if _reverse else 20
	elif raised or _reverse:
		pose = 16 if carry_weight > 0.5 else 17
	else:
		pose = 22 if carry_weight > 0.5 else 21
	_show_pose()
