extends Resource

# ---------------------------------------------------------------------------
# SpitAttack: the data of the Bloated Zombie's telegraphed poison spit
# (package 3c, docs/ARCHITECTURE.md "Bloated poison spit"). A small attack
# MODULE referenced by EnemyDefinition.spit_attack (data/enemies/bloated.tres)
# and read ONLY by scripts/enemies/bloated_enemy.gd. Preloaded by path (never
# a global class). Coordinator prototype values (package 3c start tuning).
#
# START (all must hold, checked in the Bloated's PLAYING physics step)
#   alive, visible, on screen CONTINUOUSLY for min_visible_seconds, at least
#   min_age_seconds of ACTIVE time since spawn, the player on the same level
#   (max_vertical_gap) between min_range and max_range metres (flat), a clear
#   WORLD line, the own cooldown and retry over, a free run-wide warning slot
#   and a free projectile slot (both owned by the run's HostileProjectiles).
# WARNING warning_seconds: the body stops, the charge glows at the belly and
#   the player's GROUND point captured at the START is marked on the floor
#   (a bounded landing marker plus a directional hint). The marker never
#   follows the player; a knocked-back Bloated keeps the same target.
# SHOT (a real ballistic LOB, user extension of package 3c) one ball leaves
#   the belly at shot_height and flies a light arc (ProjectileKernel.solve_lob)
#   to the FIXED target, its centre landing radius metres above the ground
#   point: `speed` is the HORIZONTAL speed (6 m/s: the original straight-spit
#   speed, kept as the horizontal component), launch_angle_degrees the
#   positive launch angle (start vy = speed x tan(angle); 35 deg = a light
#   arc, apex roughly 0.25 .. 0.9 m above the launch height for 3 .. 7 m), the
#   gravity is derived so the arc lands on the target. Flight time = flat
#   distance / speed, at most `lifetime` seconds and max_distance metres of
#   FLAT distance (1.5 s / 9 m); a start outside those bounds is refused and
#   counts as a cancelled attack (cooldown). Every value is frozen into the
#   flying ball at launch. radius is used for every contact test (world
#   sphere sweep, shields, the player's capsule). No homing, no retargeting,
#   no splash, no puddle; passes through enemies; ground / wall contacts end
#   it with a short pixel puff and nothing else.
# PLAYER HIT PROFILE (Step 7) hp_damage, infects, interceptable and the stable
#   attack_key are EXPLICIT data (script defaults 0 HP / no infection: an
#   unconfigured module never invents an attack; the shipped Bloated says
#   10 HP + infects, interceptable, attack_key bloated_spit). The pool freezes
#   them into the ball's AttackContext at LAUNCH (HostileProjectiles).
# COOLDOWN cooldown_seconds after every finished or cancelled attack; a
#   refused start (budget, line, pool) waits retry_seconds instead.
# Every time here is ACTIVE play time (paused, choices and travel freeze it).
# sanitized() returns a bounded copy; the shared resource is never written.
# ---------------------------------------------------------------------------

@export_range(0.1, 3.0) var warning_seconds: float = 0.9
@export_range(0.5, 30.0) var cooldown_seconds: float = 7.0
@export_range(0.0, 5.0) var min_visible_seconds: float = 0.75
@export_range(0.0, 10.0) var min_age_seconds: float = 2.0
@export_range(0.5, 10.0) var min_range: float = 3.0
@export_range(1.0, 15.0) var max_range: float = 7.0
@export_range(0.1, 3.0) var max_vertical_gap: float = 1.0
# HORIZONTAL speed of the lob (m/s).
@export_range(1.0, 20.0) var speed: float = 6.0
# Positive launch angle above the horizon (degrees; a light arc, not artillery).
@export_range(5.0, 60.0) var launch_angle_degrees: float = 35.0
# Longest FLAT flight distance (metres) and longest flight time (seconds).
@export_range(1.0, 20.0) var max_distance: float = 9.0
@export_range(0.2, 4.0) var lifetime: float = 1.5
@export_range(0.05, 0.5) var radius: float = 0.22
# Launch height above the Bloated's feet (the belly / mouth; also the height
# of the start line-of-sight ray, the player's capsule centre 0.9 m).
@export_range(0.3, 1.8) var shot_height: float = 0.9
@export_range(0.05, 2.0) var retry_seconds: float = 0.5
# Pixels kept from the viewport edge for the "on screen" test.
@export_range(0.0, 200.0) var screen_margin: float = 48.0
@export var warning_sound: StringName = &"bloated_spit_charge"
@export var fire_sound: StringName = &"bloated_spit"
# PLAYER HIT PROFILE (see the header).
@export_range(0.0, 100.0) var hp_damage: float = 0.0
@export var infects: bool = false
@export var interceptable: bool = true
@export var attack_key: StringName = &""


func sanitized() -> Resource:
	var copy: Resource = duplicate()
	copy.set(&"warning_seconds", clampf(warning_seconds, 0.1, 3.0))
	copy.set(&"cooldown_seconds", clampf(cooldown_seconds, 0.5, 30.0))
	copy.set(&"min_visible_seconds", clampf(min_visible_seconds, 0.0, 5.0))
	copy.set(&"min_age_seconds", clampf(min_age_seconds, 0.0, 10.0))
	var low := clampf(min_range, 0.5, 10.0)
	copy.set(&"min_range", low)
	copy.set(&"max_range", clampf(max_range, low + 0.5, 15.0))
	copy.set(&"max_vertical_gap", clampf(max_vertical_gap, 0.1, 3.0))
	copy.set(&"speed", clampf(speed, 1.0, 20.0) if is_finite(speed) else 6.0)
	copy.set(&"launch_angle_degrees", clampf(launch_angle_degrees, 5.0, 60.0) if is_finite(launch_angle_degrees) else 35.0)
	copy.set(&"max_distance", clampf(max_distance, 1.0, 20.0))
	copy.set(&"lifetime", clampf(lifetime, 0.2, 4.0))
	copy.set(&"radius", clampf(radius, 0.05, 0.5))
	copy.set(&"shot_height", clampf(shot_height, 0.3, 1.8))
	copy.set(&"retry_seconds", clampf(retry_seconds, 0.05, 2.0))
	copy.set(&"screen_margin", clampf(screen_margin, 0.0, 200.0))
	copy.set(&"hp_damage", clampf(hp_damage, 0.0, 100.0) if is_finite(hp_damage) else 0.0)
	return copy
