@tool
extends "res://scripts/presentation/actors/actor_visual.gd"

# One sprite per crowd member. Opposite views have independent artwork.
# The body and death atlas share the same variant ordering.
@export_group("Timing")
@export_range(0.5, 24.0) var idle_fps := 3.0
@export_range(0.5, 24.0) var walk_fps := 7.5
@export_range(0.5, 30.0) var run_fps := 14.0
## Preview speed. Live attacks follow the enemy's combat clock.
@export_range(0.5, 30.0) var attack_fps := 12.0
@export_group("Size")
@export_range(0.001, 0.1, 0.0001) var walker_pixel_size := WorldPixel.SIZE
@export_range(0.001, 0.1, 0.0001) var runner_pixel_size := WorldPixel.SIZE
@export_group("Frames")
@export var idle_frames := PackedInt32Array([0, 1, 2, 3])
@export var move_frames := PackedInt32Array([4, 5, 6, 7, 8, 9, 10, 11])
@export var attack_frames := PackedInt32Array([12, 13, 14, 15, 16, 17, 18, 19])
@export var moving_attack_frames := PackedInt32Array([20, 21, 22, 23, 24, 25, 26, 27])
## S/N, SE/NW, E/W, NE/SW. Opposite headings occupy the lower half.
@export var direction_sheets: Array[Texture2D]
var facing := -1
var _base_sheet: Texture2D
var row := 0
var state := 0
var time := 0.0
var body: Sprite3D
var _attack_pose := -1
var _runner := false

func configure_variant(index: int) -> void:
	body = $Body
	if _base_sheet == null:
		_base_sheet = body.texture
	body.texture = _base_sheet
	body.flip_h = false
	facing = 0
	row = clampi(index, 0, floori(body.vframes * 0.5) - 1)
	_runner = row >= floori(body.vframes * 0.25)
	body.pixel_size = runner_pixel_size if _runner else walker_pixel_size
	state = 0
	_attack_pose = -1
	time = float(row % 4)
	_process(0.0)

func set_motion(motion: Vector3, attacking: bool) -> void:
	set_combat_motion(motion, attacking, Vector3.ZERO)

func set_combat_motion(motion: Vector3, attacking: bool, aim: Vector3, pose: int = -1) -> void:
	if body == null:
		return
	var changed := false
	var look := aim if attacking and aim.length_squared() > 0.001 else motion
	var moving := motion.x * motion.x + motion.z * motion.z > 0.01
	if look.x * look.x + look.z * look.z > 0.001:
		var sector := posmod(roundi(atan2(look.x, look.z) / (PI * 0.25)), 8)
		if facing != sector:
			facing = sector
			var pair := sector % 4
			var sheet: Texture2D = direction_sheets[pair] if pair < direction_sheets.size() else null
			body.texture = sheet if sheet != null else _base_sheet
			changed = true
	var next := (3 if moving else 2) if attacking else (1 if moving else 0)
	if next != state:
		# Entering or leaving a lunge does not restart the upper-body strike.
		if next < 2 or state < 2:
			time = 0.0
		state = next
		changed = true
	var target_pose := pose if attacking else -1
	if changed or _attack_pose != target_pose:
		_attack_pose = target_pose
		_sample(0.0)

func _pose_row() -> int:
	return row + (floori(body.vframes * 0.5) if facing >= 4 else 0)


func _process(delta: float) -> void:
	if body != null and _attack_pose < 0:
		_sample(delta)


func _sample(delta: float) -> void:
	var sequence := idle_frames if state == 0 else (attack_frames if state == 2 else move_frames)
	if state == 3:
		sequence = moving_attack_frames
	if sequence.is_empty():
		return
	if _attack_pose >= 0:
		time = float(mini(_attack_pose, sequence.size() - 1))
	else:
		var speed := idle_fps if state == 0 else (attack_fps if state >= 2 else (run_fps if _runner else walk_fps))
		time = fmod(time + delta * speed, float(sequence.size()))
	var target := Vector2i(clampi(sequence[int(time)], 0, body.hframes - 1), _pose_row())
	if body.frame_coords != target:
		body.frame_coords = target
