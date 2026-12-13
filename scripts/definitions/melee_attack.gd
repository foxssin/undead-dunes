extends Resource

# ---------------------------------------------------------------------------
# MeleeAttack: the DATA of one enemy melee profile (package 4c,
# docs/ENEMY_MELEE.md). A small attack MODULE referenced by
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
# PLAYER HIT PROFILE (Step 7; both EXPLICIT, frozen into the combo's
# AttackContext at the windup start)
#   hp_damage          player HP one ACCEPTED strike deals (the Runner's double
#                      claw: the total of its combo, at most ONE accepted hit).
#                      Script default 0: an unconfigured module deals nothing.
#   infects            true: the accepted strike ALSO reaches the infection
#                      rules (Cures first). false: a pure damage hit (CHANGED
#                      CONTRACT: it was refused before Step 7). A module with
#                      hp_damage 0 and infects false is refused by the judge
#                      before any side effect.
#   attack_key         the stable provenance key of the strike (never a
#                      display name). Shipped: walker_melee 15 HP + infects,
#                      runner_double_claw 12 + infects, tank_arm_slam 30 +
#                      infects, scarab_bite 10 (no infection).
# PRESENTATION
#   profile            art id (enemy_melee_art.gd): &"walker", &"runner",
#                      &"tank", &"scarab"
#   windup_sound       ONE cue per started windup (existing SoundBank ids)
#   strike_sound       ONE cue per opened hit window (never per frame)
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
	return copy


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
