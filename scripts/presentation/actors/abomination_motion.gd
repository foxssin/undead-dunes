@tool
extends "res://scripts/presentation/actors/boss_motion.gd"

@export_range(1.0, 30.0) var rush_fps := 14.0
@export_range(0.05, 0.6) var impact_seconds := 0.24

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
