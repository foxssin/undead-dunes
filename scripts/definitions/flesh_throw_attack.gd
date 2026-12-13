extends Resource

# ---------------------------------------------------------------------------
# FleshThrowAttack: the DATA of the Walker's telegraphed flesh throw (package
# 4d, docs/ZOMBIE_FLESH_THROW.md, docs/ARCHITECTURE.md "Walker flesh throw").
# An OPTIONAL attack module referenced by EnemyDefinition.flesh_throw. Only
# data/enemies/walker.tres carries one; every other definition leaves it null
# and never enters the flesh path. Read ONLY by the shared actor path in
# scripts/enemies/enemy.gd (WALKER FLESH THROW). Preloaded by path (never a
# global class). The numbers below are COORDINATOR START TUNING for this slice,
# not historical user values.
#
# WHEN (all must hold, judged in the actor's ONE physics step, ACTIVE time)
#   unit jam         at least min_blocked_seconds of continuous evidence that
#                    OTHER living, crowd-solid enemy units block this body's
#                    real pursuit (scripts/enemies/ai/unit_blockade.gd): the
#                    voluntary pursuit intent is at least min_intent_speed, the
#                    real post-move progress along it stays below
#                    max_progress_ratio of the requested distance, and a
#                    pressing unit contact is present. World / scenery, the
#                    player, impulses, attack phases and rest alone never count.
#                    Crowd-rest gaps of at most rest_gap_seconds may be bridged
#                    only with fresh evidence and revalidated blocker ids.
#   target           the player on the same level (max_vertical_gap), between
#                    min_range and max_range metres (flat)
#   actor            >= min_age_seconds active age, CONTINUOUSLY on screen for
#                    >= min_visible_seconds (no off-screen bombardment), ready
#                    (cooldown / retry over), no melee attack committed
#   world            ONE world line-of-sight ray before the start (the run's
#                    flesh pool caps these per physics step), then a run-wide
#                    warning slot that also reserves the flight slot
# WARNING warning_seconds: the body stops (physical impulses still move it),
#   leans back with a meat chunk in its hand, and the player's GROUND point
#   captured at the START is marked on the floor. That point never follows the
#   player; a knocked-back Walker throws from its REAL position to the SAME
#   point.
# SHOT one ballistic lob through the shared ProjectileKernel.solve_lob: `speed`
#   is the HORIZONTAL speed, launch_angle_degrees the positive start angle,
#   radius the ONE contact radius (drawing, world sphere sweep, shields, the
#   player's capsule), shot_height the release height above the feet. A start
#   whose flat flight exceeds max_distance or lifetime is refused and counts as
#   a cancelled attack. No homing, no splash, no puddle, no enemy effect.
# PLAYER HIT PROFILE (Step 7) hp_damage and infects are EXPLICIT (script
#   defaults 0 / false; the shipped Walker says 10 HP + infects, attack_key
#   walker_flesh_throw) and frozen at the warning start. hp_damage > 0 with
#   infects false is a real damaging hit; 0 HP and false consumes the ball on
#   contact but is refused by the judge before any side effect. interceptable
#   (shipped true) lets a Scrap Guardian shield block it (exactly one charge),
#   whatever its infection flag.
# COOLDOWN cooldown_seconds after every fired OR cancelled warning; a refused
#   start (line, budget, gates) waits retry_seconds plus the actor's small
#   deterministic per-instance stagger (no RNG draw).
# sanitized() returns a bounded PRIVATE copy; the shared resource is never
# written (every actor owns its copy).
# ---------------------------------------------------------------------------

@export_range(0.2, 10.0) var min_blocked_seconds: float = 1.5
# Progress along the intent below this share of the requested distance is a
# stall (0.2 = less than 20 percent).
@export_range(0.01, 0.9) var max_progress_ratio: float = 0.2
# A "serious" voluntary pursuit (m/s); slower intents never collect evidence.
@export_range(0.05, 6.0) var min_intent_speed: float = 0.5
# Longest crowd-rest gap (active seconds) bridged by revalidated evidence.
@export_range(0.0, 0.5) var rest_gap_seconds: float = 0.12
@export_range(0.5, 10.0) var min_range: float = 2.2
@export_range(1.0, 15.0) var max_range: float = 6.5
@export_range(0.1, 3.0) var max_vertical_gap: float = 1.0
@export_range(0.0, 10.0) var min_age_seconds: float = 2.0
@export_range(0.0, 5.0) var min_visible_seconds: float = 0.75
@export_range(0.1, 3.0) var warning_seconds: float = 0.65
@export_range(0.5, 30.0) var cooldown_seconds: float = 8.0
@export_range(0.05, 2.0) var retry_seconds: float = 0.5
# HORIZONTAL speed of the lob (m/s) and its positive launch angle (degrees).
@export_range(1.0, 20.0) var speed: float = 7.0
@export_range(5.0, 60.0) var launch_angle_degrees: float = 25.0
@export_range(0.05, 0.5) var radius: float = 0.18
# Release height above the feet (also the height of the start LOS ray).
@export_range(0.3, 1.8) var shot_height: float = 1.1
# Longest FLAT flight distance (metres) and longest flight time (seconds).
@export_range(1.0, 20.0) var max_distance: float = 8.0
@export_range(0.2, 4.0) var lifetime: float = 1.5
# Pixels kept from the viewport edge for the "on screen" test.
@export_range(0.0, 200.0) var screen_margin: float = 48.0
@export var infects: bool = false
@export var interceptable: bool = true
@export_range(0.0, 100.0) var hp_damage: float = 0.0
@export var attack_key: StringName = &""
# Existing SoundBank cues (no new audio): ONE per started warning, ONE per
# really launched ball.
@export var warning_sound: StringName = &""
@export var fire_sound: StringName = &""


func _finite(value: float, low: float, high: float, fallback: float) -> float:
	return clampf(value, low, high) if is_finite(value) else fallback


func sanitized() -> Resource:
	# A bounded copy: every duration, distance and ratio clamped; NaN / INF fall
	# back to the start tuning; max_range always lies above min_range.
	var copy: Resource = duplicate()
	copy.set(&"min_blocked_seconds", _finite(min_blocked_seconds, 0.2, 10.0, 1.5))
	copy.set(&"max_progress_ratio", _finite(max_progress_ratio, 0.01, 0.9, 0.2))
	copy.set(&"min_intent_speed", _finite(min_intent_speed, 0.05, 6.0, 0.5))
	copy.set(&"rest_gap_seconds", _finite(rest_gap_seconds, 0.0, 0.5, 0.12))
	var low := _finite(min_range, 0.5, 10.0, 2.2)
	copy.set(&"min_range", low)
	copy.set(&"max_range", _finite(max_range, low + 0.5, 15.0, maxf(6.5, low + 0.5)))
	copy.set(&"max_vertical_gap", _finite(max_vertical_gap, 0.1, 3.0, 1.0))
	copy.set(&"min_age_seconds", _finite(min_age_seconds, 0.0, 10.0, 2.0))
	copy.set(&"min_visible_seconds", _finite(min_visible_seconds, 0.0, 5.0, 0.75))
	copy.set(&"warning_seconds", _finite(warning_seconds, 0.1, 3.0, 0.65))
	copy.set(&"cooldown_seconds", _finite(cooldown_seconds, 0.5, 30.0, 8.0))
	copy.set(&"retry_seconds", _finite(retry_seconds, 0.05, 2.0, 0.5))
	copy.set(&"speed", _finite(speed, 1.0, 20.0, 7.0))
	copy.set(&"launch_angle_degrees", _finite(launch_angle_degrees, 5.0, 60.0, 25.0))
	copy.set(&"radius", _finite(radius, 0.05, 0.5, 0.18))
	copy.set(&"shot_height", _finite(shot_height, 0.3, 1.8, 1.1))
	copy.set(&"max_distance", _finite(max_distance, 1.0, 20.0, 8.0))
	copy.set(&"lifetime", _finite(lifetime, 0.2, 4.0, 1.5))
	copy.set(&"screen_margin", _finite(screen_margin, 0.0, 200.0, 48.0))
	# PLAYER HIT PROFILE: an invalid value deals nothing (never a default hit).
	copy.set(&"hp_damage", _finite(hp_damage, 0.0, 100.0, 0.0))
	return copy
