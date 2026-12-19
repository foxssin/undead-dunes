@tool
extends "res://scripts/presentation/actors/actor_visual.gd"

## Rows face S, SE, E, NE, N, NW, W, SW. The first 30 poses are shared.
## Scorpion and Vulture append six descending and six rising poses.
## Jackal appends an eight-frame gallop instead.
## No shared material or texture edits.
@export_range(0.5, 12.0, 0.1) var idle_fps := 2.2
@export_range(0.5, 24.0, 0.1) var walk_fps := 5.0
## The Jackal plays the launch once, then loops the gallop at this rate.
@export_range(1.0, 48.0, 0.1) var gallop_fps := 24.0
## The Bloated's release and follow-through start only on a successful launch.
@export_range(0.05, 0.5, 0.01) var release_seconds := 0.15
@export_range(0.1, 1.0, 0.01) var recover_seconds := 0.45

const WINDUP := 12
const IMPACT := 18
const RECOVER := 21
const DEATH := 26
const GALLOP := 30
const DESCENT := 30
const ASCENT := 36

var body: Sprite3D
var facing := 0
var pose := 0
var _moving := false
var _reverse := false
var _cycle := 0.0
var _spit_time := -1.0
var _spit_aim := Vector3.ZERO


func _ready() -> void:
	super()
	body = $Body
	if not Engine.is_editor_hint():
		_show_pose(pose)


func set_motion(motion: Vector3, aim: Vector3, fixed_pose := -1) -> void:
	var moving := motion.x * motion.x + motion.z * motion.z > 0.01
	var look := aim if aim.x * aim.x + aim.z * aim.z > 0.001 else motion
	if look.x * look.x + look.z * look.z > 0.001:
		facing = posmod(roundi(atan2(look.x, look.z) / (PI * 0.25)), 8)
	if moving != _moving or (fixed_pose < 0 and pose >= WINDUP):
		_cycle = 0.0
	_moving = moving
	# A retreating Bloated keeps facing the player and backpedals.
	_reverse = motion.x * look.x + motion.z * look.z < 0.0
	_show_pose(fixed_pose if fixed_pose >= 0 else _stride())


func set_combat_motion(motion: Vector3, aim: Vector3, action: StringName, progress: float) -> void:
	var frame := -1
	match action:
		&"windup":
			frame = WINDUP + _index(progress, IMPACT - WINDUP)
		&"attack":
			frame = IMPACT + _index(progress, RECOVER - IMPACT)
		&"recover":
			frame = RECOVER + _index(progress, DEATH - RECOVER)
		&"burrow", &"dive":
			frame = DESCENT + _index(progress, ASCENT - DESCENT)
		&"emerge", &"ascend":
			frame = ASCENT + _index(progress, 6)
	set_motion(motion, aim, frame)


func set_charge_motion(aim: Vector3, elapsed: float) -> void:
	var step := int(elapsed * gallop_fps)
	var launch_frames := RECOVER - IMPACT
	var frame := IMPACT + step if step < launch_frames else GALLOP + (step - launch_frames) % 8
	set_motion(Vector3.ZERO, aim, frame)


# The charging glow belongs to the painted throat. Billboard offsets use
# sprite pixels, independent of the camera pitch and the physical lob height.
func place_charge(glow: Sprite3D, aim: Vector3, swell: float) -> void:
	var direction := roundi(atan2(aim.x, aim.z) / (PI * 0.25)) * PI * 0.25
	glow.global_position = global_position + Vector3.BACK * (0.05 * cos(direction))
	glow.offset = Vector2(roundf(9.0 * sin(direction)), 31.0) / swell


func begin_spit(aim: Vector3) -> void:
	_spit_aim = aim
	_spit_time = 0.0


func advance_spit(delta: float, motion: Vector3, aim: Vector3, warning: bool, progress: float) -> StringName:
	var action := &""
	if warning:
		_spit_time = -1.0
		action = &"windup"
	elif _spit_time >= 0.0:
		if _spit_time < release_seconds:
			action = &"attack"
			progress = _spit_time / release_seconds
		else:
			action = &"recover"
			progress = (_spit_time - release_seconds) / recover_seconds
		aim = _spit_aim
		_spit_time += delta
		if _spit_time >= release_seconds + recover_seconds:
			_spit_time = -1.0
	set_combat_motion(motion, aim, action, progress)
	return action


func set_death_progress(progress: float) -> void:
	_show_pose(DEATH + _index(progress, 4))


func _process(delta: float) -> void:
	if Engine.is_editor_hint() or pose >= WINDUP:
		return
	_cycle = fmod(_cycle + delta * (walk_fps if _moving else idle_fps), 8.0 if _moving else 4.0)
	_show_pose(_stride())


func _stride() -> int:
	if not _moving:
		return int(_cycle)
	return 4 + (posmod(-int(_cycle), 8) if _reverse else int(_cycle))


func _show_pose(index: int) -> void:
	if body == null:
		body = $Body
	pose = index
	var frame := facing * body.hframes + pose
	if body.frame != frame:
		body.frame = frame


static func _index(progress: float, count: int) -> int:
	return clampi(int(progress * count), 0, count - 1)
