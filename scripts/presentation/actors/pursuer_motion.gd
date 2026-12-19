@tool
extends "res://scripts/presentation/actors/boss_motion.gd"
## Align the first contact with hazard activation, including the follow-up
## after Cleave. The last two frames of the overhead swing precede impact.

func windup(kind: int, elapsed: float, duration: float) -> void:
	var progress := elapsed / maxf(duration, 0.001)
	match kind:
		BossAttackPattern.Kind.CLEAVE:
			sample_span(Vector2i(18, 22), progress)
		BossAttackPattern.Kind.FURROW:
			var remaining := duration - elapsed
			if remaining <= 0.1:
				show_cell(36 if remaining <= 0.05 else 35)
			else:
				sample_span(Vector2i(30, 34), elapsed / (duration - 0.1))
		BossAttackPattern.Kind.RING:
			sample_span(Vector2i(40, 44), progress)


func strike(kind: int, seconds: float, tune: PursuerTuning) -> void:
	match kind:
		BossAttackPattern.Kind.CLEAVE:
			sample_span(Vector2i(23, 29), seconds / tune.cleave_active_seconds)
		BossAttackPattern.Kind.FURROW:
			sample_span(Vector2i(37, 39), seconds / tune.furrow_active_seconds)
		BossAttackPattern.Kind.RING:
			var interval := tune.ring_stagger_seconds
			var beat := 0
			if interval > 0.0:
				beat = mini(floori((seconds + 0.00001) / interval), tune.ring_radii.size() - 1)
			var start := 45 + 3 * (beat % 3)
			var length := minf(interval, tune.ring_active_seconds) if interval > 0.0 else tune.ring_active_seconds
			sample_span(Vector2i(start, start + 2), (seconds - interval * beat) / length)
