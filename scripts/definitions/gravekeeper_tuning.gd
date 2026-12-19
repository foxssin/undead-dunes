class_name GravekeeperTuning
extends Resource

# ---------------------------------------------------------------------------
# GravekeeperTuning: the central combat numbers of the Gravekeeper, the
# Necropolis regular boss (data/bosses/gravekeeper_tuning.tres). Prototype
# starting values, not real-player calibrated balance.
#
# WHERE THE OTHER NUMBERS LIVE (one place each, never duplicated)
#   health, radius 1.25 m, height 3.7 m, XP, cure drop   EnemyDefinition
#       data/enemies/gravekeeper.tres (stage-scaled by the BossDirector)
#   approach / catch-up speed, warnings, relocation, stage health / XP /
#   recovery scaling, music and cues, pattern ranges / recovery / cooldown
#       BossDefinition data/bosses/gravekeeper.tres
#   everything that shapes an attack, the enrage and the stage escalation
#       THIS resource
#
# THE THREE ATTACKS (scripts/enemies/gravekeeper.gd)
#   SHOVEL FAN    one SECTOR (shovel_radius, shovel_arc_degrees) from the boss
#                 along the direction LOCKED on windup entry; marked for
#                 shovel_windup_seconds, hurts for shovel_active_seconds, sight
#                 checked (never through a wall).
#   GRAVE PORTALS discs (portal_radius) under the player's position at the
#                 lock and the recorded recent positions, staged by
#                 portal_stagger_seconds; every disc is marked for at least
#                 portal_warning_seconds before turquoise souls burst up.
#   GHOST GATES   gate_count pieces (gate_width wide, 2 x gate_depth deep) on a
#                 line ACROSS the boss -> player route at gate_route_fraction,
#                 one piece always left open as the gap; marked for
#                 gate_warning_seconds, then hurting for gate_active_seconds
#                 (timed denial: soft block, no collision, never permanent).
#
# ENRAGE (health <= enrage_health_fraction of max)
#   Approach speed x enrage_speed_scale, the cooldown after a recovery
#   x enrage_cooldown_scale (brisker cadence), enrage_portal_bonus more portals
#   in a SECOND wave, enrage_gate_bonus more gates. Warnings, recovery floors
#   and gaps never change. The locked fan, first bonus grave and gate wall
#   can anticipate movement in open space.
#
# STAGE ESCALATION (a regular scheduled event at stage >= escalation_first_stage)
#   approach x escalation_speed_scale and escalation_portal_bonus more portals.
#   One fixed, modest upgrade; never compounded.
#
# FAIRNESS FLOORS (sanitized(); independent of the data file)
#   shovel windup >= 1.0 s, portal warning >= 1.2 s, gate warning >= 1.3 s,
#   recovery >= 1.0 s after every attack, the gate gap >= HARD_MIN_GAP (1.6 m),
#   the gate hurt time <= 4 s, every speed <= the 6 m/s pursuit cap, at most
#   MAX_PORTALS / MAX_GATES pieces per attack. Read-only at runtime: the boss
#   works on a copy.
# ---------------------------------------------------------------------------

const HARD_MIN_SHOVEL_WINDUP := 1.0
const HARD_MIN_PORTAL_WARNING := 1.2
const HARD_MIN_GATE_WARNING := 1.3
const HARD_MIN_RECOVERY := 1.0
const HARD_MIN_GAP := 1.6
const HARD_MAX_GATE_ACTIVE := 4.0
const HARD_MAX_SPEED := 6.0
const MAX_PORTALS := 8
const MAX_GATES := 9
const MIN_GATES := 3

@export_group("Enrage")
# At or below this health fraction the Gravekeeper enrages (once).
@export var enrage_health_fraction: float = 0.5
@export var enrage_speed_scale: float = 1.15
# Multiplies the cooldown after each recovery (brisker cadence).
@export var enrage_cooldown_scale: float = 0.7
# Seconds of harmless roar after the switch before any new windup.
@export var enrage_pause_seconds: float = 1.2
@export var enrage_portal_bonus: int = 2
@export var enrage_gate_bonus: int = 2

@export_group("Enraged pursuit")
## Initial lead only. The projected fan never turns after its warning appears.
@export_range(0.0, 0.6, 0.01) var shovel_lead_seconds := 0.3
## Maximum distance ahead for the first bonus grave. Zero disables it.
@export_range(0.0, 20.0, 0.5) var portal_lead_limit := 18.0
## Aim for the runner to cross the wall this long after it becomes active.
@export_range(0.0, 0.5, 0.01) var gate_crossing_delay := 0.18

@export_group("Stage escalation")
@export var escalation_first_stage: int = 2
@export var escalation_speed_scale: float = 1.06
@export var escalation_portal_bonus: int = 1

@export_group("Shovel fan")
@export var shovel_radius: float = 5.2
@export var shovel_arc_degrees: float = 120.0
@export var shovel_windup_seconds: float = 1.1
@export var shovel_active_seconds: float = 0.25
@export var shovel_hp_damage: float = 30.0

@export_group("Grave portals")
@export var portal_count: int = 3
@export var portal_radius: float = 1.5
@export var portal_warning_seconds: float = 1.3
# Seconds between two staged eruptions of one wave.
@export var portal_stagger_seconds: float = 0.3
# Extra delay of the enraged SECOND wave after the first wave's start.
@export var portal_wave_delay_seconds: float = 0.9
@export var portal_active_seconds: float = 0.45
# Recent player positions are sampled this often and kept this long.
@export var portal_history_step_seconds: float = 0.3
@export var portal_history_seconds: float = 2.4
# Portal centres keep at least this distance from each other.
@export var portal_min_spacing: float = 1.8
@export var portal_hp_damage: float = 25.0

@export_group("Ghost gates")
@export var gate_count: int = 5
# Width of one gate along the wall and half its depth across the route.
@export var gate_width: float = 1.8
@export var gate_depth: float = 0.6
# Where the wall stands along the boss -> player route (0 boss, 1 player).
@export var gate_route_fraction: float = 0.55
@export var gate_warning_seconds: float = 1.4
@export var gate_active_seconds: float = 3.0
@export var gate_hp_damage: float = 20.0

@export_group("Hazard look")
@export var shovel_color: Color = Color(1.0, 0.72, 0.22)
@export var portal_color: Color = Color(0.14, 0.92, 0.65)
@export var gate_color: Color = Color(0.36, 0.98, 0.86)


func sanitized() -> GravekeeperTuning:
	# A clamped COPY (NaN/INF safe); see FAIRNESS FLOORS.
	var copy := GravekeeperTuning.new()
	copy.enrage_health_fraction = _clamp(enrage_health_fraction, 0.1, 0.9, 0.5)
	copy.enrage_speed_scale = _clamp(enrage_speed_scale, 1.0, 1.5, 1.15)
	copy.enrage_cooldown_scale = _clamp(enrage_cooldown_scale, 0.4, 1.0, 0.7)
	copy.enrage_pause_seconds = _clamp(enrage_pause_seconds, 0.5, 3.0, 1.2)
	copy.enrage_portal_bonus = clampi(enrage_portal_bonus, 0, 4)
	copy.enrage_gate_bonus = clampi(enrage_gate_bonus, 0, 4)
	copy.shovel_lead_seconds = _clamp(shovel_lead_seconds, 0.0, 0.6, 0.3)
	copy.portal_lead_limit = _clamp(portal_lead_limit, 0.0, 20.0, 18.0)
	copy.gate_crossing_delay = _clamp(gate_crossing_delay, 0.0, 0.5, 0.18)
	copy.escalation_first_stage = clampi(escalation_first_stage, 2, 99)
	copy.escalation_speed_scale = _clamp(escalation_speed_scale, 1.0, 1.2, 1.06)
	copy.escalation_portal_bonus = clampi(escalation_portal_bonus, 0, 2)
	copy.shovel_radius = _clamp(shovel_radius, 2.0, 8.0, 5.2)
	copy.shovel_arc_degrees = _clamp(shovel_arc_degrees, 30.0, 180.0, 120.0)
	copy.shovel_windup_seconds = _clamp(shovel_windup_seconds, HARD_MIN_SHOVEL_WINDUP, 3.0, 1.1)
	copy.shovel_active_seconds = _clamp(shovel_active_seconds, 0.2, 0.6, 0.25)
	copy.shovel_hp_damage = _clamp(shovel_hp_damage, 0.0, 100.0, 30.0)
	copy.portal_count = clampi(portal_count, 1, MAX_PORTALS)
	copy.portal_radius = _clamp(portal_radius, 0.8, 2.5, 1.5)
	copy.portal_warning_seconds = _clamp(portal_warning_seconds, HARD_MIN_PORTAL_WARNING, 3.0, 1.3)
	copy.portal_stagger_seconds = _clamp(portal_stagger_seconds, 0.1, 0.6, 0.3)
	copy.portal_wave_delay_seconds = _clamp(portal_wave_delay_seconds, 0.3, 1.2, 0.9)
	copy.portal_active_seconds = _clamp(portal_active_seconds, 0.3, 1.0, 0.45)
	copy.portal_history_step_seconds = _clamp(portal_history_step_seconds, 0.1, 1.0, 0.3)
	copy.portal_history_seconds = _clamp(portal_history_seconds, copy.portal_history_step_seconds, 5.0, 2.4)
	copy.portal_min_spacing = _clamp(portal_min_spacing, 0.5, 5.0, 1.8)
	copy.portal_hp_damage = _clamp(portal_hp_damage, 0.0, 100.0, 25.0)
	copy.gate_count = clampi(gate_count, MIN_GATES, MAX_GATES)
	copy.gate_width = _clamp(gate_width, HARD_MIN_GAP, 3.0, 1.8)
	copy.gate_depth = _clamp(gate_depth, 0.3, 1.2, 0.6)
	copy.gate_route_fraction = _clamp(gate_route_fraction, 0.2, 0.8, 0.55)
	copy.gate_warning_seconds = _clamp(gate_warning_seconds, HARD_MIN_GATE_WARNING, 3.0, 1.4)
	copy.gate_active_seconds = _clamp(gate_active_seconds, 0.5, HARD_MAX_GATE_ACTIVE, 3.0)
	copy.gate_hp_damage = _clamp(gate_hp_damage, 0.0, 100.0, 20.0)
	copy.shovel_color = shovel_color
	copy.portal_color = portal_color
	copy.gate_color = gate_color
	return copy


func portal_total(enraged: bool, escalated: bool) -> int:
	# Portals of one attack (both waves), bounded by MAX_PORTALS.
	var total := portal_count
	if enraged:
		total += enrage_portal_bonus
	if escalated:
		total += escalation_portal_bonus
	return clampi(total, 1, MAX_PORTALS)


func first_wave_size(enraged: bool, escalated: bool) -> int:
	# The enrage bonus forms the SECOND wave; everything else is wave one.
	var total := portal_total(enraged, escalated)
	if not enraged:
		return total
	return clampi(total - enrage_portal_bonus, 1, total)


func portal_extra_warning(index: int, enraged: bool, escalated: bool) -> float:
	# Seconds added to portal `index`'s own warning (staged eruptions). Bounded
	# by HazardShape.HARD_MAX_EXTRA_WARNING (2 s).
	var first := first_wave_size(enraged, escalated)
	var extra := portal_stagger_seconds * float(index)
	if index >= first:
		extra = portal_wave_delay_seconds + portal_stagger_seconds * float(index - first)
	return clampf(extra, 0.0, 2.0)


func portal_hold_seconds(enraged: bool, escalated: bool) -> float:
	# From the first eruption until the LAST portal's active time ended.
	var last := 0.0
	for index in range(portal_total(enraged, escalated)):
		last = maxf(last, portal_extra_warning(index, enraged, escalated))
	return last + portal_active_seconds


func gate_total(enraged: bool) -> int:
	# Gate slots on the wall INCLUDING the one open gap.
	return clampi(gate_count + (enrage_gate_bonus if enraged else 0), MIN_GATES, MAX_GATES)


func speed_scale(enraged: bool, escalated: bool) -> float:
	var scale := 1.0
	if escalated:
		scale *= escalation_speed_scale
	if enraged:
		scale *= enrage_speed_scale
	return scale


static func _clamp(value: float, low: float, high: float, fallback: float) -> float:
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
