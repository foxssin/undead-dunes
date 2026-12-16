extends Resource

# ---------------------------------------------------------------------------
# MeleeAttack: the DATA of one enemy melee profile
# (docs/ARCHITECTURE.md "Enemy melee"). A small attack MODULE referenced by
# EnemyDefinition.melee_attack (walker / runner / tank / scarab .tres) and read
# ONLY by the shared enemy melee path in scripts/enemies/enemy.gd (ENEMY
# MELEE). Preloaded by path (never a global class). There is ONE hit
# algorithm for every profile (scripts/enemies/ai/melee_combo.gd +
# scripts/combat/enemy_melee_service.gd); a profile only differs in these
# numbers, its art id and its cues.
#
# TIMELINE (all ACTIVE play time; pause, choices and travel freeze it)
#   windup_seconds     the telegraph: the body stops, leans back, the ground
#                      sector shows the FIXED aim (captured at the windup start)
#   active_seconds     the strike (AttackPhase ACTIVE). hit_windows are spans
#                      INSIDE it, in seconds from its start (x = from, y = to);
#                      at most MAX_WINDOWS (the Runner's double claw uses two,
#                      every other profile one). Only a span of a REAL window
#                      can ever reach the infection judge.
#   recovery_seconds   after the strike (no voluntary motion, no hit)
#   cooldown_seconds   the further pause before the next start
#   retry_seconds      wait after a REFUSED start (slot budget, line, gates);
#                      the actor adds a small deterministic per-instance
#                      stagger (enemy.gd MELEE_RETRY_STAGGER)
# GEOMETRY (one rule, scripts/upgrades/melee_arc.gd)
#   reach              metres from the attacker's CENTRE (flat XZ) to the
#                      player's capsule SURFACE: MeleeArc gets the player's
#                      real capsule radius as its radius bonus, exactly the
#                      way a wide boss adds get_hit_radius_bonus() for the
#                      player's saber. The ground sector is drawn with this
#                      reach, so "any part of the player inside the drawn
#                      reach" is the radial rule.
#   arc_degrees        full angle of the sector around the fixed aim; the angle
#                      is judged to the player's CENTRE (MeleeArc)
#   max_vertical_gap   the player's feet must be within this height
#   strike_height      height of the world line-of-sight ray above the feet
#   start_margin       a start needs centre distance <= reach + player radius -
#                      start_margin (never below the touching distance of both
#                      solid capsules + MIN_START_SLACK, so an attack is never
#                      started where it can not land)
# PLAYER HIT PROFILE (player health; both EXPLICIT, frozen into the combo's
# AttackContext at the windup start)
#   hp_damage          player HP one ACCEPTED strike deals (the Runner's double
#                      claw: the total of its combo, at most ONE accepted hit).
#                      Script default 0: an unconfigured module deals nothing.
#   infects            true: the accepted strike ALSO reaches the infection
#                      rules (Cures first). false: a pure damage hit (a REAL
#                      hit, never refused for !infects). A module with
#                      hp_damage 0 and infects false is refused by the judge
#                      before any side effect.
#   attack_key         the stable provenance key of the strike (never a
#                      display name). Shipped: walker_melee 25 HP + infects,
#                      runner_double_claw 20 + infects, tank_arm_slam 45 +
#                      infects, scarab_bite 15 (no infection).
# PRESENTATION
#   profile            art id (enemy_melee_art.gd): &"walker", &"runner",
#                      &"tank", &"scarab"
#   windup_sound       ONE cue per started windup (existing SoundBank ids)
#   strike_sound       ONE cue per opened hit window (never per frame)
# STRIKE LUNGE + TRACKING (charge tracking, explicit opt-in; every field defaults to
# DISABLED / zero, so the Walker, Runner and Tank have no lunge)
#   lunge_distance     metres the body moves along its (tracked) aim during
#                      the FIRST lunge_seconds of the ACTIVE strike, at a
#                      constant speed, split truthfully over partial steps;
#                      bounded by HARD_MAX_LUNGE_DISTANCE and never longer
#                      than the strike itself (clamped to active_seconds).
#                      Walls stop / slide it like any move_and_slide; it never
#                      damages or shoves another enemy.
#   tracking_*         ONLY the first tracking_window_fraction of the lunge may
#                      turn the aim towards the player (turn rate per second,
#                      cumulative absolute budget), then the aim is LOCKED;
#                      frozen per strike (scripts/enemies/ai/charge_tracking.gd).
#   Shipped Scarab: active 0.16 s (CHANGED from 0.10 s: the lunge lives inside
#   the strike), hit window 0.06..0.16 s (only the final 0.10 s bites), lunge
#   0.7 m over 0.16 s, tracking 50 % / 120 deg/s / 10 deg. Windup 0.35 s,
#   recovery 0.40 s and the start distance are unchanged.
# sanitized() returns a bounded private copy; the shared resource is never
# written (every actor owns its copy, see enemy.gd ENEMY MELEE).
# ---------------------------------------------------------------------------

const MAX_WINDOWS := 2
# A start range never ends closer than touching distance + this (metres).
const MIN_START_SLACK := 0.12

@export var profile: StringName = &"walker"
@export_range(0.05, 3.0) var windup_seconds: float = 0.55
@export_range(0.02, 1.5) var active_seconds: float = 0.14
@export var hit_windows: PackedVector2Array = PackedVector2Array([Vector2(0.0, 0.14)])
@export_range(0.0, 3.0) var recovery_seconds: float = 0.6
@export_range(0.0, 10.0) var cooldown_seconds: float = 0.65
@export_range(0.05, 1.0) var retry_seconds: float = 0.25
@export_range(0.3, 3.0) var reach: float = 1.15
@export_range(10.0, 180.0) var arc_degrees: float = 75.0
@export_range(0.0, 1.0) var start_margin: float = 0.2
@export_range(0.1, 2.0) var max_vertical_gap: float = 1.0
@export_range(0.3, 1.8) var strike_height: float = 0.9
@export var infects: bool = false
@export_range(0.0, 100.0) var hp_damage: float = 0.0
@export var attack_key: StringName = &""
@export var windup_sound: StringName = &""
@export var strike_sound: StringName = &""
# STRIKE LUNGE + TRACKING (see the header). Disabled by default.
@export_range(0.0, 2.0) var lunge_distance: float = 0.0
@export_range(0.0, 1.5) var lunge_seconds: float = 0.0
@export var tracking_enabled: bool = false
@export_range(0.0, 1.0) var tracking_window_fraction: float = 0.0
@export_range(0.0, 360.0) var tracking_turn_rate_degrees: float = 0.0
@export_range(0.0, 90.0) var tracking_max_turn_degrees: float = 0.0

const HARD_MAX_LUNGE_DISTANCE := 2.0
const MIN_LUNGE_SECONDS := 0.02


func _finite(value: float, low: float, high: float, fallback: float) -> float:
	return clampf(value, low, high) if is_finite(value) else fallback


func sanitized() -> Resource:
	# A bounded copy: every duration and distance clamped, the windows sorted,
	# clipped to the strike and limited to MAX_WINDOWS (an empty or invalid
	# list becomes ONE window over the whole strike).
	var copy: Resource = duplicate()
	var active := _finite(active_seconds, 0.02, 1.5, 0.14)
	copy.set(&"windup_seconds", _finite(windup_seconds, 0.05, 3.0, 0.55))
	copy.set(&"active_seconds", active)
	copy.set(&"recovery_seconds", _finite(recovery_seconds, 0.0, 3.0, 0.6))
	copy.set(&"cooldown_seconds", _finite(cooldown_seconds, 0.0, 10.0, 0.65))
	copy.set(&"retry_seconds", _finite(retry_seconds, 0.05, 1.0, 0.25))
	copy.set(&"reach", _finite(reach, 0.3, 3.0, 1.15))
	copy.set(&"arc_degrees", _finite(arc_degrees, 10.0, 180.0, 75.0))
	copy.set(&"start_margin", _finite(start_margin, 0.0, 1.0, 0.2))
	copy.set(&"max_vertical_gap", _finite(max_vertical_gap, 0.1, 2.0, 1.0))
	copy.set(&"strike_height", _finite(strike_height, 0.3, 1.8, 0.9))
	copy.set(&"hit_windows", sanitized_windows(hit_windows, active))
	# PLAYER HIT PROFILE: an invalid value deals nothing (never a default hit).
	copy.set(&"hp_damage", _finite(hp_damage, 0.0, 100.0, 0.0))
	# STRIKE LUNGE + TRACKING: invalid values disable (no lunge, no turn). A
	# lunge needs a positive distance AND a positive duration inside the strike.
	var lunge := _finite(lunge_distance, 0.0, HARD_MAX_LUNGE_DISTANCE, 0.0)
	var lunge_time := _finite(lunge_seconds, 0.0, active, 0.0)
	if lunge <= 0.0 or lunge_time < MIN_LUNGE_SECONDS:
		lunge = 0.0
		lunge_time = 0.0
	copy.set(&"lunge_distance", lunge)
	copy.set(&"lunge_seconds", lunge_time)
	copy.set(&"tracking_enabled", tracking_enabled == true and lunge > 0.0)
	copy.set(&"tracking_window_fraction", _finite(tracking_window_fraction, 0.0, 1.0, 0.0))
	copy.set(&"tracking_turn_rate_degrees", _finite(tracking_turn_rate_degrees, 0.0, 360.0, 0.0))
	copy.set(&"tracking_max_turn_degrees", _finite(tracking_max_turn_degrees, 0.0, 90.0, 0.0))
	return copy


func has_lunge() -> bool:
	# True on a sanitized copy whose strike moves the body (see the header).
	return lunge_distance > 0.0 and lunge_seconds > 0.0


static func sanitized_windows(source: PackedVector2Array, active: float) -> PackedVector2Array:
	var result := PackedVector2Array()
	for window in source:
		if result.size() >= MAX_WINDOWS:
			break
		if not is_finite(window.x) or not is_finite(window.y):
			continue
		var from := clampf(minf(window.x, window.y), 0.0, active)
		var to := clampf(maxf(window.x, window.y), 0.0, active)
		result.append(Vector2(from, to))
	if result.is_empty():
		result.append(Vector2(0.0, active))
	if result.size() == 2 and result[1].x < result[0].x:
		var first := result[0]
		result[0] = result[1]
		result[1] = first
	return result


func start_distance(attacker_radius: float, target_radius: float) -> float:
	# Centre distance (flat) at which a start is allowed (see GEOMETRY).
	var touching := maxf(attacker_radius, 0.0) + maxf(target_radius, 0.0)
	var limit := reach + maxf(target_radius, 0.0)
	return clampf(limit - start_margin, minf(touching + MIN_START_SLACK, limit), limit)
