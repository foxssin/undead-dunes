@tool
extends "res://scripts/presentation/actors/actor_visual.gd"
## Eight directions per form. Consecutive banks of 16 rows keep large
## atlases within 4096 pixels. Frame ranges are inclusive.
@export_range(1.0, 12.0) var idle_fps := 3.5
@export_range(1.0, 24.0) var walk_fps := 7.0
@export_range(1, 16) var walk_count := 6
@export var rise_range := Vector2i(33, 35)
@export var recovery_range := Vector2i(30, 32)
@export var death_range := Vector2i(36, 38)

var row := 0
var _body: Sprite3D


func face(direction: Vector3, escalated: bool) -> void:
	if not direction.is_zero_approx():
		row = posmod(roundi(atan2(direction.x, direction.z) / (PI / 4.0)), 8)
	row = row % 8 + (8 if escalated else 0)


func show_cell(column: int) -> void:
	if _body == null:
		_body = $Body
	var width := _body.hframes
	@warning_ignore("integer_division")
	_body.frame_coords = Vector2i(column % width, row + 16 * (column / width))


func approach(seconds: float, walking: bool) -> void:
	show_cell(4 + floori(seconds * walk_fps) % walk_count if walking else floori(seconds * idle_fps) % 4)


func sample_span(span: Vector2i, progress: float) -> void:
	show_cell(clampi(span.x + floori(progress * (span.y - span.x + 1)), span.x, span.y))


func rise(progress: float) -> void:
	sample_span(rise_range, progress)


func recovery(progress: float) -> void:
	sample_span(recovery_range, progress)


func collapse(progress: float) -> void:
	# Leave one beat on the final cell before the actor is freed.
	sample_span(death_range, progress * (1.0 + 1.0 / (death_range.y - death_range.x + 1)))
