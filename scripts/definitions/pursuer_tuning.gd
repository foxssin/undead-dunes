class_name PursuerTuning
extends Resource

# ---------------------------------------------------------------------------
# PursuerTuning: the CENTRAL prototype numbers of the Gravebound Pursuer's
# combat (data/bosses/gravebound_pursuer_tuning.tres). Prototype starting
# values, NOT real-player calibrated balance.
#
# WHERE THE OTHER NUMBERS LIVE (one place each, never duplicated)
#   health 900, radius 1.25 m, height 3.8 m, XP, cure drop   EnemyDefinition
#       data/enemies/gravebound_pursuer.tres (spawned at multiplier 1.0, so
#       900 is the effective HP: no stage AND director scaling)
#   approach 3.2 m/s, catch-up 5.2 m/s (<= Enemy.MAX_PURSUIT_SPEED 6),
#   arrival warning 3.5 s, re-emerge warning 1.6 s, emergence >= 9.5 m,
#   relocation, music and cues, pattern ranges/recovery/cooldown
#       BossDefinition data/bosses/gravebound_pursuer.tres
#   the 900 s hunter slot, retries, map/area binding
#       BossEventRules data/run/standard_boss_rules.tres
#   everything that shapes an attack (below)               THIS resource
#
# FAIRNESS FLOORS (sanitized(); independent of the data file)
#   cleave windup >= 1.2 s, furrow warning >= 1.3 s, ring warning >= 1.4 s,
#   recovery >= 1.0 s after every attack (combo included), every burial gap
#   >= 3 m of free chord at the band's INNER edge (the narrowest place),
#   phase-2 speed <= the hard 6 m/s pursuit cap, at most MAX_LIVE_PIECES (24)
#   hazard pieces per attack. Read-only at runtime: the boss works on a copy.
# ---------------------------------------------------------------------------

const HARD_MIN_CLEAVE_WINDUP := 1.2
const HARD_MIN_FURROW_WARNING := 1.3
const HARD_MIN_RING_WARNING := 1.4
const HARD_MIN_RECOVERY := 1.0
const HARD_MIN_GAP := 3.0
const HARD_MAX_SPEED := 6.0
const MAX_LIVE_PIECES := 24
const MAX_FURROW_SEGMENTS := 8
const MAX_RINGS := 4
const MAX_GAPS_PER_RING := 3

@export_group("Interception")
# Bring the shared pursuit curve (speed and heading) into attack range.
@export var catch_up_distance: float = 8.0
# Lead of a single Furrow, additionally limited by the distance to its target.
@export var furrow_lead_seconds: float = 0.45
# Maximum distance ahead of the player for a crossing lane or ring centre.
@export var prediction_limit: float = 10.5

@export_group("Phase 2")
# At or below this health fraction the blade is raised (phase 2).
@export var phase2_health_fraction: float = 0.5
@export var phase2_approach_speed: float = 3.8
# Seconds of harmless blade-raise after the switch before any new windup.
@export var phase2_raise_seconds: float = 1.2
# Phase 2: a Grave Cleave is followed by ONE Death Furrow with its own full
# warning (never shortened, never overlapping an active attack).
@export var phase2_combo: bool = true
# A standalone Furrow also erupts across the target's path in open desert.
@export var phase2_cross_furrow: bool = true

@export_group("Grave Cleave")
@export var cleave_radius: float = 5.0
@export var cleave_arc_degrees: float = 150.0
@export var cleave_windup_seconds: float = 1.2
@export var cleave_active_seconds: float = 0.25

@export_group("Death Furrow")
@export var furrow_length: float = 14.0
@export var furrow_width: float = 1.5
@export var furrow_warning_seconds: float = 1.3
@export var furrow_segments: int = 5
# Seconds between two consecutive bone eruptions along the lane.
@export var furrow_stagger_seconds: float = 0.15
@export var furrow_active_seconds: float = 0.35

@export_group("Burial Ring")
@export var ring_radii: PackedFloat32Array = PackedFloat32Array([5.0, 7.0, 9.0])
@export var ring_band_width: float = 1.0
# Free chord of every gap, measured at the band's INNER edge.
@export var ring_gap_meters: float = 3.6
@export var ring_gaps_per_ring: int = 2
@export var ring_warning_seconds: float = 1.4
@export var ring_stagger_seconds: float = 0.35
@export var ring_active_seconds: float = 0.45

@export_group("Hazard look")
@export var cleave_color: Color = Color(0.95, 0.32, 0.12)
@export var furrow_color: Color = Color(0.86, 0.74, 0.52)
@export var ring_color: Color = Color(0.62, 0.36, 0.95)

# PLAYER HIT PROFILES of the three attacks (player health; per accepted hit of ONE
# piece, the global immunity spaces the pieces). Script defaults are
# harmless; the shipped tuning (gravebound_pursuer_tuning.tres) says 30 HP
# for each (normal boss close / ground attacks: a rusted blade sector, bone
# eruptions), none infecting (blade and bone, no infected flesh / poison).
@export_group("Player hit")
@export_range(0.0, 100.0) var cleave_hp_damage: float = 0.0
@export var cleave_infects: bool = false
@export_range(0.0, 100.0) var furrow_hp_damage: float = 0.0
@export var furrow_infects: bool = false
@export_range(0.0, 100.0) var ring_hp_damage: float = 0.0
@export var ring_infects: bool = false


func sanitized() -> PursuerTuning:
	var copy := PursuerTuning.new()
	copy.catch_up_distance = _clamp(catch_up_distance, 4.0, 15.0, 8.0)
	copy.furrow_lead_seconds = _clamp(furrow_lead_seconds, 0.0, 0.75, 0.45)
	copy.prediction_limit = _clamp(prediction_limit, 0.0, 11.0, 10.5)
	copy.phase2_health_fraction = _clamp(phase2_health_fraction, 0.1, 0.9, 0.5)
	copy.phase2_approach_speed = _clamp(phase2_approach_speed, 0.5, HARD_MAX_SPEED, 3.8)
	copy.phase2_raise_seconds = _clamp(phase2_raise_seconds, 0.5, 4.0, 1.2)
	copy.phase2_combo = phase2_combo
	copy.phase2_cross_furrow = phase2_cross_furrow
	copy.cleave_radius = _clamp(cleave_radius, 2.0, 8.0, 5.0)
	copy.cleave_arc_degrees = _clamp(cleave_arc_degrees, 30.0, 200.0, 150.0)
	copy.cleave_windup_seconds = _clamp(cleave_windup_seconds, HARD_MIN_CLEAVE_WINDUP, 3.0, 1.2)
	copy.cleave_active_seconds = _clamp(cleave_active_seconds, 0.1, 1.0, 0.25)
	copy.furrow_length = _clamp(furrow_length, 4.0, HazardShape.HARD_MAX_EXTENT, 14.0)
	copy.furrow_width = _clamp(furrow_width, 0.5, 3.0, 1.5)
	copy.furrow_warning_seconds = _clamp(furrow_warning_seconds, HARD_MIN_FURROW_WARNING, 3.0, 1.3)
	copy.furrow_segments = clampi(furrow_segments, 1, MAX_FURROW_SEGMENTS)
	copy.furrow_stagger_seconds = _clamp(furrow_stagger_seconds, 0.0, 0.5, 0.15)
	copy.furrow_active_seconds = _clamp(furrow_active_seconds, 0.1, 1.5, 0.35)
	var radii := PackedFloat32Array()
	for value in ring_radii:
		if radii.size() < MAX_RINGS and is_finite(value):
			radii.append(clampf(value, 3.0, 12.0))
	if radii.is_empty():
		radii = PackedFloat32Array([5.0, 7.0, 9.0])
	radii.sort()
	copy.ring_radii = radii
	copy.ring_band_width = _clamp(ring_band_width, 0.4, 2.0, 1.0)
	copy.ring_gap_meters = _clamp(ring_gap_meters, HARD_MIN_GAP, 8.0, 3.6)
	copy.ring_gaps_per_ring = clampi(ring_gaps_per_ring, 1, MAX_GAPS_PER_RING)
	copy.ring_warning_seconds = _clamp(ring_warning_seconds, HARD_MIN_RING_WARNING, 3.0, 1.4)
	copy.ring_stagger_seconds = _clamp(ring_stagger_seconds, 0.0, 0.8, 0.35)
	copy.ring_active_seconds = _clamp(ring_active_seconds, 0.1, 1.5, 0.45)
	copy.cleave_color = cleave_color
	copy.furrow_color = furrow_color
	copy.ring_color = ring_color
	# PLAYER HIT PROFILES: an invalid value deals nothing (never a default hit).
	copy.cleave_hp_damage = _clamp(cleave_hp_damage, 0.0, 100.0, 0.0)
	copy.cleave_infects = cleave_infects
	copy.furrow_hp_damage = _clamp(furrow_hp_damage, 0.0, 100.0, 0.0)
	copy.furrow_infects = furrow_infects
	copy.ring_hp_damage = _clamp(ring_hp_damage, 0.0, 100.0, 0.0)
	copy.ring_infects = ring_infects
	return copy


func ring_pieces() -> int:
	# Arcs per burial ring = gaps per ring (a ring broken by N gaps is N arcs).
	return ring_radii.size() * ring_gaps_per_ring


func furrow_last_eruption() -> float:
	return furrow_stagger_seconds * float(maxi(furrow_segments - 1, 0))


func ring_last_eruption() -> float:
	return ring_stagger_seconds * float(maxi(ring_radii.size() - 1, 0))


func gap_angle(ring_radius: float) -> float:
	# The angular width of one gap so that its chord at the band's INNER edge
	# is ring_gap_meters (the narrowest place a body walks through).
	var inner := maxf(0.5, ring_radius - ring_band_width * 0.5)
	return 2.0 * asin(clampf(ring_gap_meters * 0.5 / inner, 0.0, 1.0))


func snapshot() -> Dictionary:
	return {"catch_up_distance": catch_up_distance, "furrow_lead_seconds": furrow_lead_seconds,
		"prediction_limit": prediction_limit, "phase2_health_fraction": phase2_health_fraction,
		"phase2_approach_speed": phase2_approach_speed, "phase2_raise_seconds": phase2_raise_seconds,
		"phase2_combo": phase2_combo, "phase2_cross_furrow": phase2_cross_furrow,
		"cleave_radius": cleave_radius, "cleave_arc_degrees": cleave_arc_degrees,
		"cleave_windup_seconds": cleave_windup_seconds, "cleave_active_seconds": cleave_active_seconds,
		"furrow_length": furrow_length, "furrow_width": furrow_width, "furrow_warning_seconds": furrow_warning_seconds,
		"furrow_segments": furrow_segments, "furrow_stagger_seconds": furrow_stagger_seconds,
		"furrow_active_seconds": furrow_active_seconds, "ring_radii": ring_radii, "ring_band_width": ring_band_width,
		"ring_gap_meters": ring_gap_meters, "ring_gaps_per_ring": ring_gaps_per_ring,
		"ring_warning_seconds": ring_warning_seconds, "ring_stagger_seconds": ring_stagger_seconds,
		"ring_active_seconds": ring_active_seconds}


static func _clamp(value: float, low: float, high: float, fallback: float) -> float:
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
