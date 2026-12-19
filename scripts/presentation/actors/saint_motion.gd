@tool
extends "res://scripts/presentation/actors/boss_motion.gd"

## Both attacks gather their reflections first. The strike preparation
## starts on its own clock, even after a delayed physics step.
func windup(lunge: bool, reflection: bool, progress: float) -> void:
	var start := (18 if lunge else 36) + (0 if reflection else 6)
	sample_span(Vector2i(start, start + 5), progress)


func strike(lunge: bool, progress: float) -> void:
	sample_span(Vector2i(30, 35) if lunge else Vector2i(48, 53), progress)
