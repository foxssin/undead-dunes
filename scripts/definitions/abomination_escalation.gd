class_name AbominationEscalation
extends Resource

# ---------------------------------------------------------------------------
# AbominationEscalation: the CENTRAL prototype numbers of the Dune
# Abomination's repeat-appearance escalation
# (data/bosses/dune_abomination_escalation.tres). Prototype starting values,
# NOT real-player calibrated balance.
#
# WHEN IT APPLIES (all of these, decided ONCE at spawn; see
# DuneAbomination.configure_stage_escalation and BossDirector)
#   - a REGULAR scheduled BossDirector event of an ENDLESS run (never Timed
#     Survival, never the optional Thirsting Saint, never the hunter);
#   - stage >= first_stage (2: the nominal 600 s appearance) and every later
#     regular Abomination appearance (1200 s is stage 4) at the SAME bounded
#     upgrade: the multiplier never compounds per stage;
#   - the node's script IS scripts/enemies/dune_abomination.gd (the Saint and
#     the Pursuer EXTEND it and are refused by identity, at any stage) and its
#     boss/enemy id is boss_id.
#
# WHAT IT CHANGES (on the node's own sanitized BossDefinition COPY)
#   approach  x speed_multiplier (2.8 -> 3.22 m/s), hard capped at max_speed
#   catch-up  x speed_multiplier (5.0 -> 5.75 m/s), hard capped at max_speed
#             (<= BossDefinition.HARD_MAX_SPEED = Enemy.MAX_PURSUIT_SPEED 6)
#   + ONE pattern: quake_pattern (BossAttackPattern.Kind.QUAKE)
#   + ESCALATION PHASE 2 (approved addition; script defaults DISABLED, the
#     shipped .tres opts in; no health-based phase is involved):
#     charge_tracking_*  the escalated Burrowing Charge tracks during the
#                        first 50 % of its nominal sprint at <= 60 deg/s and
#                        <= 30 deg cumulative absolute correction (replacing
#                        the normal 35 % / 45 deg/s / 18 deg for THIS
#                        identity only), frozen per attack; then locked
#     slam_orbit_*       the six OUTER boss_pulse columns of each slam orbit
#                        the slam's fixed snapshotted centre at the existing
#                        5.5 m ring radius, 30 deg/s for an ACTIVE phase of
#                        1.5 s (45 deg); the 1.7 s pulse warning, the central
#                        column, damage and counts are unchanged; direction
#                        alternates per admitted slam; the boss stays planted
#                        until every column's ACTIVE phase ended, bounded by
#                        slam_orbit_cleanup_grace_seconds
# It NEVER changes: charge speed/distance, existing windups, slam / pulse
# counts, health / XP / recovery scaling (BossDefinition STAGES). The boss's
# ordinary turn rate is not scaled either. The ONE turn-related exception is
# the opted-in ESCALATION PHASE 2 profile above: when the shipped .tres enables
# charge_tracking_*, the escalated identity's Burrowing Charge uses that
# tracking window / turn rate / cumulative turn cap (frozen per attack)
# instead of the normal 35 % / 45 deg/s / 18 deg profile. With the script
# defaults (disabled) nothing about turning changes.
#
# GRAVE QUAKE (the new move; geometry read by the boss script)
#   The boss plants its club arms and pounds the sand: three concentric ARC
#   bands around the centre SNAPSHOTTED on windup entry (the planted boss),
#   radii quake_radii (3 / 6 / 9 m), quake_band_width (1 m) thick. Every ring
#   is broken by TWO opposite gaps whose free chord at the band's INNER edge
#   (the narrowest place) is >= quake_gap_meters (3.6 m). Gaps of every ring
#   share the same two bearings, so two straight radial corridors lead out
#   from the centre. The gap axis points from the boss at the PLAYER'S
#   snapshot position (+ quake_gap_offset_degrees, 0 by default): walking
#   straight away from the boss always leaves through a gap. Rings burst
#   outwards: the first after quake_first_warning_seconds (1.4 s), each next
#   quake_stagger_seconds (0.5 s) later, each ACTIVE for only
#   quake_active_seconds (0.35 s; < stagger, so never two bands at once and
#   never a full carpet). 3 rings x 2 arcs = 6 pieces (MAX_PIECES).
#
# FAIRNESS FLOORS (sanitized(); independent of the data file)
#   first warning >= 1.3 s, stagger >= 0.4 s, active in [0.2, stagger - 0.1]
#   (<= 0.5 s), every gap >= 3.6 m at the inner edge, bands >= 1 m apart
#   (free annuli between rings), speed multiplier <= 1.3 and the 6 m/s cap,
#   first_stage >= 2, at most MAX_RINGS rings and MAX_PIECES pieces.
# Pure data model: no nodes, no autoload identifiers; safe to preload early.
# Read-only at runtime: the boss works on a sanitized COPY.
# ---------------------------------------------------------------------------

const HARD_MIN_STAGE := 2
const HARD_MAX_STAGE := 99
const HARD_MAX_SPEED := 6.0
const HARD_MAX_SPEED_MULTIPLIER := 1.3
const HARD_MIN_QUAKE_WARNING := 1.3
const HARD_MIN_STAGGER := 0.4
const HARD_MIN_ACTIVE := 0.2
const HARD_MAX_ACTIVE := 0.5
const HARD_MIN_GAP := 3.6
const HARD_MAX_GAP := 4.5
const HARD_MIN_RADIUS := 3.0
const HARD_MAX_RADIUS := 12.0
# A free annulus of at least this many metres separates two bands.
const MIN_FREE_ANNULUS := 1.0
const MAX_RINGS := 3
const GAPS_PER_RING := 2
const MAX_PIECES := MAX_RINGS * GAPS_PER_RING
const QUAKE_HAZARD_ID := &"abomination_quake"
const DEFAULT_RADII := [3.0, 6.0, 9.0]
# ESCALATION PHASE 2 bounds (see the header).
const HARD_MAX_TRACKING_RATE := 360.0
const HARD_MAX_TRACKING_TURN := 90.0
const HARD_MAX_ORBIT_RATE := 60.0
const HARD_MIN_ORBIT_ACTIVE := 0.5
const HARD_MAX_ORBIT_ACTIVE := 2.0
const HARD_MIN_ORBIT_GRACE := 0.05
const HARD_MAX_ORBIT_GRACE := 1.0

@export var enabled: bool = true
# The boss/enemy id the escalation belongs to (identity gate).
@export var boss_id: StringName = &"dune_abomination"
# First REGULAR stage that escalates (2 = the nominal 600 s appearance).
@export var first_stage: int = 2

@export_group("Movement")
@export var speed_multiplier: float = 1.15
@export var max_speed: float = 6.0

# These tactics also apply to the first encounter. Zero lead leaves the
# original lane and pulse orientation. Zero delay disables charge finishers.
@export_group("Interception and charge finishers")
@export_range(0.0, 0.8) var intercept_seconds := 0.0
@export_range(0.0, 4.0) var intercept_limit := 0.0
@export_range(0.0, 1.0) var finisher_delay := 0.0
@export_range(0.0, 30.0) var finisher_gap_degrees := 0.0
@export_range(0.5, 1.0) var chase_distance_factor := 1.0

@export_group("Grave Quake")
# The pattern ADDED to the escalated boss (kind QUAKE); ranges, weight,
# recovery, cooldown and the tell cue live there.
@export var quake_pattern: BossAttackPattern
@export var quake_radii: PackedFloat32Array = PackedFloat32Array([3.0, 6.0, 9.0])
@export var quake_band_width: float = 1.0
@export var quake_gap_meters: float = 3.6
@export var quake_gap_offset_degrees: float = 0.0
@export var quake_first_warning_seconds: float = 1.4
@export var quake_stagger_seconds: float = 0.5
@export var quake_active_seconds: float = 0.35
@export var quake_fade_seconds: float = 0.3
# The boss stays planted until the field reports every band resolved; this
# grace bounds the wait so a stuck or missing field can never lock the fight.
@export var quake_resolve_grace_seconds: float = 1.5
# After this many decisions in a row where the quake fitted but another move
# was chosen, the quake is chosen (reliably seen; anti-repeat still applies).
@export var quake_max_skips: int = 2
@export var quake_strike_sound: StringName = &"abomination_quake_strike"
# PLAYER HIT PROFILE of every quake band (player health). Script defaults are
# harmless; the shipped tuning (dune_abomination_escalation.tres) says 40 HP
# (a heavy slam), no infection (earth and stone), abomination_grave_quake.
@export_range(0.0, 100.0) var quake_hp_damage: float = 0.0
@export var quake_infects: bool = false
@export var quake_attack_key: StringName = &""

@export_group("Escalated charge and slam orbit")
# Escalated Burrowing Charge tracking (see the header). Disabled by default.
@export var charge_tracking_enabled: bool = false
@export_range(0.0, 1.0) var charge_tracking_window_fraction: float = 0.0
@export_range(0.0, 360.0) var charge_tracking_turn_rate_degrees: float = 0.0
@export_range(0.0, 90.0) var charge_tracking_max_turn_degrees: float = 0.0
# Escalated slam orbit of the outer columns (see the header). Disabled by default.
@export var slam_orbit_enabled: bool = false
@export_range(0.0, 60.0) var slam_orbit_rate_degrees: float = 0.0
@export_range(0.5, 2.0) var slam_orbit_active_seconds: float = 0.5
@export_range(0.05, 1.0) var slam_orbit_cleanup_grace_seconds: float = 0.25

@export_group("Look")
@export var skin_tint: Color = Color(0.46, 0.43, 0.36)
@export var accent_color: Color = Color(0.7, 1.0, 0.32)
@export var accent_hot_color: Color = Color(0.92, 1.0, 0.62)
@export var eye_color: Color = Color(0.85, 1.0, 0.55)
@export var quake_color: Color = Color(0.55, 0.78, 0.3)
@export var quake_glow: Color = Color(0.55, 1.0, 0.25)


func sanitized() -> AbominationEscalation:
	# A clamped COPY (NaN/INF safe). The pattern is a sanitized copy as well;
	# a pattern of another kind is forced to QUAKE.
	var copy := AbominationEscalation.new()
	copy.enabled = enabled
	copy.boss_id = boss_id if boss_id != &"" else &"dune_abomination"
	copy.first_stage = clampi(first_stage, HARD_MIN_STAGE, HARD_MAX_STAGE)
	copy.intercept_seconds = _clamp(intercept_seconds, 0.0, 0.8, 0.0)
	copy.intercept_limit = _clamp(intercept_limit, 0.0, 4.0, 0.0)
	copy.finisher_delay = _clamp(finisher_delay, 0.0, 1.0, 0.0)
	copy.finisher_gap_degrees = _clamp(finisher_gap_degrees, 0.0, 30.0, 0.0)
	copy.chase_distance_factor = _clamp(chase_distance_factor, 0.5, 1.0, 1.0)
	copy.speed_multiplier = _clamp(speed_multiplier, 1.0, HARD_MAX_SPEED_MULTIPLIER, 1.15)
	copy.max_speed = _clamp(max_speed, 0.5, HARD_MAX_SPEED, HARD_MAX_SPEED)
	copy.quake_pattern = null
	if quake_pattern != null:
		copy.quake_pattern = quake_pattern.sanitized()
		copy.quake_pattern.kind = BossAttackPattern.Kind.QUAKE
		# The windup IS the first band's warning (marker == hurt timing).
		copy.quake_pattern.telegraph_seconds = maxf(copy.quake_pattern.telegraph_seconds, HARD_MIN_QUAKE_WARNING)
		# The bands speak for themselves (one strike cue per ring).
		copy.quake_pattern.attack_sound = &""
	copy.quake_band_width = _clamp(quake_band_width, 0.6, 1.5, 1.0)
	copy.quake_radii = _sanitized_radii(quake_radii, copy.quake_band_width)
	copy.quake_gap_meters = _clamp(quake_gap_meters, HARD_MIN_GAP, HARD_MAX_GAP, 3.6)
	copy.quake_gap_offset_degrees = _clamp(quake_gap_offset_degrees, 0.0, 90.0, 0.0)
	copy.quake_first_warning_seconds = _clamp(quake_first_warning_seconds, HARD_MIN_QUAKE_WARNING, 3.0, 1.4)
	copy.quake_stagger_seconds = _clamp(quake_stagger_seconds, HARD_MIN_STAGGER, 1.0, 0.5)
	copy.quake_active_seconds = _clamp(quake_active_seconds, HARD_MIN_ACTIVE,
		minf(HARD_MAX_ACTIVE, copy.quake_stagger_seconds - 0.1), 0.35)
	copy.quake_fade_seconds = _clamp(quake_fade_seconds, 0.1, 1.0, 0.3)
	copy.quake_resolve_grace_seconds = _clamp(quake_resolve_grace_seconds, 0.25, 4.0, 1.5)
	copy.quake_max_skips = clampi(quake_max_skips, 1, 6)
	copy.quake_strike_sound = quake_strike_sound
	copy.quake_hp_damage = _clamp(quake_hp_damage, 0.0, 100.0, 0.0)
	copy.quake_infects = quake_infects
	copy.quake_attack_key = quake_attack_key
	# ESCALATION PHASE 2: only a genuine bool true with usable numbers opts in.
	copy.charge_tracking_window_fraction = _clamp(charge_tracking_window_fraction, 0.0, 1.0, 0.0)
	copy.charge_tracking_turn_rate_degrees = _clamp(charge_tracking_turn_rate_degrees, 0.0, HARD_MAX_TRACKING_RATE, 0.0)
	copy.charge_tracking_max_turn_degrees = _clamp(charge_tracking_max_turn_degrees, 0.0, HARD_MAX_TRACKING_TURN, 0.0)
	copy.charge_tracking_enabled = charge_tracking_enabled == true and copy.charge_tracking_window_fraction > 0.0 \
		and copy.charge_tracking_turn_rate_degrees > 0.0 and copy.charge_tracking_max_turn_degrees > 0.0
	copy.slam_orbit_rate_degrees = _clamp(slam_orbit_rate_degrees, 0.0, HARD_MAX_ORBIT_RATE, 0.0)
	copy.slam_orbit_active_seconds = _clamp(slam_orbit_active_seconds, HARD_MIN_ORBIT_ACTIVE, HARD_MAX_ORBIT_ACTIVE, 0.5)
	copy.slam_orbit_cleanup_grace_seconds = _clamp(slam_orbit_cleanup_grace_seconds, HARD_MIN_ORBIT_GRACE,
		HARD_MAX_ORBIT_GRACE, 0.25)
	copy.slam_orbit_enabled = slam_orbit_enabled == true and copy.slam_orbit_rate_degrees > 0.0
	copy.skin_tint = skin_tint
	copy.accent_color = accent_color
	copy.accent_hot_color = accent_hot_color
	copy.eye_color = eye_color
	copy.quake_color = quake_color
	copy.quake_glow = quake_glow
	return copy


static func _sanitized_radii(source: PackedFloat32Array, band_width: float) -> PackedFloat32Array:
	# Up to MAX_RINGS finite radii, sorted, each band separated from the next
	# by a free annulus; anything else falls back to the default 3 / 6 / 9 m.
	var radii := PackedFloat32Array()
	for value in source:
		if radii.size() < MAX_RINGS and is_finite(value):
			radii.append(clampf(value, HARD_MIN_RADIUS, HARD_MAX_RADIUS))
	radii.sort()
	var spaced := radii.size() > 0
	for index in range(1, radii.size()):
		if radii[index] - radii[index - 1] < band_width + MIN_FREE_ANNULUS - 0.0001:
			spaced = false
	if not spaced:
		radii = PackedFloat32Array(DEFAULT_RADII)
	return radii


# ------------------------------------------------------------------ queries --

func applies_to_stage(stage: int) -> bool:
	# The stage gate only (identity and event kind are checked by the boss /
	# director). Every stage from first_stage on gets the SAME upgrade.
	return enabled and stage >= first_stage


func scaled_speed(base_speed: float) -> float:
	# One bounded factor, never compounded per stage.
	if not is_finite(base_speed):
		return 0.5
	return clampf(base_speed * speed_multiplier, 0.0, minf(max_speed, HARD_MAX_SPEED))


func ring_count() -> int:
	return quake_radii.size()


func piece_count() -> int:
	return mini(ring_count() * GAPS_PER_RING, MAX_PIECES)


func inner_radius(ring_index: int) -> float:
	return float(quake_radii[ring_index]) - quake_band_width * 0.5


func outer_radius(ring_index: int) -> float:
	return float(quake_radii[ring_index]) + quake_band_width * 0.5


func gap_angle(ring_index: int) -> float:
	# Angular width of one gap so that its chord at the band's INNER edge is
	# quake_gap_meters (the narrowest place a body walks through).
	var inner := maxf(0.5, inner_radius(ring_index))
	return 2.0 * asin(clampf(quake_gap_meters * 0.5 / inner, 0.0, 1.0))


func gap_chord(ring_index: int) -> float:
	# The free chord actually left at the inner edge (tests / report).
	return 2.0 * inner_radius(ring_index) * sin(gap_angle(ring_index) * 0.5)


func ring_warning(ring_index: int) -> float:
	# Seconds from the windup start until ring ring_index turns harmful.
	return quake_first_warning_seconds + quake_stagger_seconds * float(ring_index)


func last_ring_end() -> float:
	# Seconds from the windup start until the LAST band stops hurting.
	return ring_warning(maxi(ring_count() - 1, 0)) + quake_active_seconds


func attack_hold_seconds() -> float:
	# Nominal planted ATTACK time: from the first burst to the last band's end.
	return quake_stagger_seconds * float(maxi(ring_count() - 1, 0)) + quake_active_seconds


func gap_axis(aim_bearing: float) -> float:
	# The gap axis (atan2(z, x) space) from the snapshotted aim bearing (boss ->
	# player): one gap faces the player, the other faces away.
	var bearing := aim_bearing if is_finite(aim_bearing) else 0.0
	return wrapf(bearing + deg_to_rad(quake_gap_offset_degrees), -PI, PI)


func plan_quake(center: Vector2, aim_bearing: float, clip: Rect2) -> Array[HazardShape]:
	# THE Grave Quake geometry (the boss script calls exactly this on windup
	# entry; the regression suites test exactly this). Pure and bounded: at most
	# MAX_PIECES fresh HazardShape ARC pieces, ring by ring (inner first), the
	# first arc of every ring starting just after the gap that faces the player.
	var pieces: Array[HazardShape] = []
	if not center.is_finite():
		return pieces
	var axis := gap_axis(aim_bearing)
	var share := TAU / float(GAPS_PER_RING)
	for ring_index in range(ring_count()):
		var gap := gap_angle(ring_index)
		var sweep := maxf(share - gap, 0.05)
		for gap_index in range(GAPS_PER_RING):
			if pieces.size() >= MAX_PIECES:
				return pieces
			var gap_center := axis + share * float(gap_index)
			var piece := HazardShape.arc(center, inner_radius(ring_index), outer_radius(ring_index), gap_center + gap * 0.5, sweep)
			piece.style = HazardShape.Style.QUAKE
			piece.clip = clip
			piece.extra_warning = quake_stagger_seconds * float(ring_index)
			piece.active_override = quake_active_seconds
			pieces.append(piece)
	return pieces


func slam_orbit_total_degrees() -> float:
	# ESCALATION PHASE 2: one outer column's whole sweep (30 deg/s x 1.5 s = 45).
	return slam_orbit_rate_degrees * slam_orbit_active_seconds if slam_orbit_enabled else 0.0


func ring_of_piece(piece_index: int) -> int:
	# plan_quake() order: GAPS_PER_RING pieces per ring, inner ring first.
	if piece_index < 0:
		return -1
	return floori(float(piece_index) / float(GAPS_PER_RING))


func snapshot() -> Dictionary:
	return {"enabled": enabled, "boss_id": boss_id, "first_stage": first_stage, "speed_multiplier": speed_multiplier,
		"max_speed": max_speed, "quake_radii": quake_radii, "quake_band_width": quake_band_width,
		"quake_gap_meters": quake_gap_meters, "quake_gap_offset_degrees": quake_gap_offset_degrees,
		"quake_first_warning_seconds": quake_first_warning_seconds, "quake_stagger_seconds": quake_stagger_seconds,
		"quake_active_seconds": quake_active_seconds, "quake_fade_seconds": quake_fade_seconds,
		"quake_resolve_grace_seconds": quake_resolve_grace_seconds, "quake_max_skips": quake_max_skips,
		"pieces": piece_count(), "charge_tracking_enabled": charge_tracking_enabled,
		"charge_tracking_window_fraction": charge_tracking_window_fraction,
		"charge_tracking_turn_rate_degrees": charge_tracking_turn_rate_degrees,
		"charge_tracking_max_turn_degrees": charge_tracking_max_turn_degrees, "slam_orbit_enabled": slam_orbit_enabled,
		"slam_orbit_rate_degrees": slam_orbit_rate_degrees, "slam_orbit_active_seconds": slam_orbit_active_seconds,
		"slam_orbit_cleanup_grace_seconds": slam_orbit_cleanup_grace_seconds}


static func _clamp(value: float, low: float, high: float, fallback: float) -> float:
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
