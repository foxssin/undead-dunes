extends Resource

## Applied only to ordinary arrivals while moving. Authored waves and rescues keep their positions.
@export_range(0.0, 0.8, 0.01) var ahead_chance := 0.40
@export_range(0.0, 10.0, 0.1) var moving_speed := 2.5
@export_group("Boss approach")
@export_range(0.0, 1.0, 0.01) var lead_seconds := 0.38
@export_range(0.0, 6.0, 0.1) var max_lead := 3.0
@export_range(0.0, 6.0, 0.1) var chase_speed := 6.0
@export_group("Cistern")
@export_range(0.0, 12.0, 0.1) var intercept_ahead := 6.5
@export_range(0.0, 6.0, 0.1) var lane_width := 3.2
@export_range(0.0, 6.0, 0.1) var runner_speed := 5.7
@export_range(0.0, 5.0, 0.1) var free_radius := 3.0

func chase_weight(distance: float, threshold: float) -> float:
	return smoothstep(maxf(3.0, threshold * 0.6), threshold + 3.0, distance)

func intercept(to_player: Vector3, heading: Vector3, lane: int, weight: float) -> Vector3:
	var across := Vector3(-heading.z, 0.0, heading.x)
	return to_player + (heading * intercept_ahead + across * (float(lane) * lane_width)) * weight
