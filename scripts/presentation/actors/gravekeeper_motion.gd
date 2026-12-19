@tool
extends "res://scripts/presentation/actors/boss_motion.gd"

@export var sweep_ready := Vector2i(18, 23)
@export var sweep := Vector2i(24, 29)
@export var portal_ready := Vector2i(30, 35)
@export var portal := Vector2i(36, 39)
@export var gate_ready := Vector2i(40, 45)
@export var gate := Vector2i(46, 49)
@export var enrage := Vector2i(50, 53)


func action(kind: int, preparing: bool, progress: float) -> void:
	match kind:
		BossAttackPattern.Kind.SHOVEL:
			sample_span(sweep_ready if preparing else sweep, progress)
		BossAttackPattern.Kind.PORTALS:
			sample_span(portal_ready if preparing else portal, progress)
		BossAttackPattern.Kind.GATES:
			sample_span(gate_ready if preparing else gate, progress)
