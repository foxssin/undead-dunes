@tool
extends "res://scripts/presentation/actors/actor_visual.gd"
## Columns are shared by all eight headings and both scheduled encounters.
## Sample the boss clocks directly so pause, wall stops and interrupts never
## leave an attack playing after the corresponding hazard has finished.

@export_range(1.0, 12.0) var idle_fps := 3.5
@export_range(1.0, 24.0) var walk_fps := 7.0
@export_range(1.0, 30.0) var rush_fps := 14.0
@export_range(0.05, 0.6) var impact_seconds := 0.24

var row := 0
var _body: Sprite3D


func face(direction: Vector3, escalated: bool) -> void:
	if not direction.is_zero_approx():
		row = posmod(roundi(atan2(direction.x, direction.z) / (PI / 4.0)), 8)
	row = row % 8 + (8 if escalated else 0)


func show_cell(column: int) -> void:
	if _body == null:
		_body = $Body
	_body.frame_coords = Vector2i(column, row)


func approach(seconds: float, walking: bool) -> void:
	show_cell(4 + floori(seconds * walk_fps) % 6 if walking else floori(seconds * idle_fps) % 4)


func rise(progress: float) -> void:
	show_cell(33 + clampi(floori(progress * 3.0), 0, 2))


func windup(kind: int, progress: float) -> void:
	var step := clampi(floori(progress * 3.0), 0, 2)
	match kind:
		BossAttackPattern.Kind.CHARGE:
			show_cell(10 + step)
		BossAttackPattern.Kind.SLAM:
			show_cell(17 + clampi(floori(progress * 4.0), 0, 3))
		BossAttackPattern.Kind.QUAKE:
			show_cell(24 + step)


func strike(kind: int, seconds: float, tune: AbominationEscalation) -> void:
	match kind:
		BossAttackPattern.Kind.CHARGE:
			show_cell(13 + floori(seconds * rush_fps) % 4)
		BossAttackPattern.Kind.SLAM:
			show_cell(21 + mini(floori(seconds * 3.0 / impact_seconds), 2))
		BossAttackPattern.Kind.QUAKE:
			var beat := mini(floori(seconds / tune.quake_stagger_seconds), tune.ring_count() - 1)
			var local := seconds - beat * tune.quake_stagger_seconds
			if beat < tune.ring_count() - 1 and local >= tune.quake_active_seconds:
				show_cell(26)
			else:
				show_cell(27 + mini(floori(local * 3.0 / impact_seconds), 2))


func recovery(progress: float) -> void:
	show_cell(30 + clampi(floori(progress * 3.0), 0, 2))


func collapse(progress: float) -> void:
	show_cell(36 + clampi(floori(progress * 4.0), 0, 2))
