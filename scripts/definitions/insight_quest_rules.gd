class_name InsightQuestRules
extends Resource

# ---------------------------------------------------------------------------
# InsightQuestRules: tuning of the connected Insight exploration quest (Lost
# Tracks -> Memory Cache -> Echo Shrine -> Mirrored Oasis). Read-only shared
# data (data/insight/insight_quest_rules.tres); InsightQuestState and the
# InsightDiscoveryField work on a sanitized COPY, like RunRules.
#
# DIRECTIONAL TRAIL (one SEGMENT per follow-up station)
#   segment_distance     metres of NET progress along the frozen heading
#                        (measured from the previous station) before the next
#                        station may appear. START value 12 m (10-15 m range).
#   lead_distance        the next station is placed this far BEYOND the
#                        required distance, so it appears ahead of the player
#                        instead of under their feet (waypoint distance =
#                        segment_distance + lead_distance).
#   lateral_base/slope   the "corridor": a sample only counts while its
#                        sideways offset is <= base + slope x progress, which
#                        is generous enough for cactus detours but rejects
#                        walking somewhere else entirely.
#   max_speed            continuous movement faster than this (m/s, plus
#                        jump_margin per sample) is a DISCONTINUITY (teleport,
#                        reposition, travel arrival): it never adds progress.
# PLACEMENT (bounded per frame; no unbounded search)
#   first_trace_radius   ring radius (min..max) around the player for the
#                        first trace when Insight 1 is first available
#   heading_candidates   headings tried per segment (one frame tries
#                        probes_per_frame of them); after a failed cycle the
#                        start angle rotates and the next cycle waits
#                        retry_seconds of active play
#   station_jitter       rings (metres) tried around a frozen waypoint when
#                        the exact point is obstructed at reveal time
# REWARDS (fractions of the FULL requirement of the current level, frozen at
# genuine completion: ceili(xp_required(level) x fraction), at least 1)
# TIMING (EncounterTimingPolicy, active Insight seconds; see InsightQuestState
# TIMING). A missing policy falls back to the shipped default below.
#   first_trace_timing   from the run start: odds, 120 s earliest, one roll
#                        per 30 eligible s, 30 % +15 points per failure,
#                        guaranteed from 240 s
#   cache_timing         due 45 s after the genuine Lost Tracks completion
#   shrine_timing        due 60 s after the genuine Memory Cache claim
#   mirror_timing        due 90 s after the genuine Echo Shrine claim
# ---------------------------------------------------------------------------

@export_range(4.0, 40.0, 0.5) var segment_distance: float = 12.0
@export_range(0.0, 12.0, 0.5) var lead_distance: float = 5.0
@export_range(1.0, 20.0, 0.5) var lateral_base: float = 6.0
@export_range(0.0, 2.0, 0.05) var lateral_slope: float = 0.5
@export_range(8.0, 80.0, 1.0) var max_speed: float = 40.0
@export_range(0.5, 6.0, 0.1) var jump_margin: float = 1.5
@export_range(4.0, 30.0, 0.5) var first_trace_min_radius: float = 9.0
@export_range(4.0, 30.0, 0.5) var first_trace_max_radius: float = 13.0
@export_range(4, 24) var heading_candidates: int = 12
@export_range(1, 8) var probes_per_frame: int = 3
@export_range(0.1, 10.0, 0.1) var retry_seconds: float = 1.0
@export_range(4.0, 20.0, 0.5) var mirror_radius: float = 7.0
@export var station_jitter: PackedFloat32Array = PackedFloat32Array([0.0, 1.5, 3.0])
@export_range(0.01, 1.0, 0.01) var traces_reward_fraction: float = 0.25
@export_range(0.01, 1.0, 0.01) var cache_reward_fraction: float = 0.5
@export_range(0.01, 1.0, 0.01) var shrine_reward_fraction: float = 1.0
@export var first_trace_timing: EncounterTimingPolicy
@export var cache_timing: EncounterTimingPolicy
@export var shrine_timing: EncounterTimingPolicy
@export var mirror_timing: EncounterTimingPolicy

const HARD_MAX_JITTER_RINGS := 4


func sanitized() -> InsightQuestRules:
	var copy := InsightQuestRules.new()
	copy.segment_distance = _clean(segment_distance, 4.0, 40.0, 12.0)
	copy.lead_distance = _clean(lead_distance, 0.0, 12.0, 5.0)
	copy.lateral_base = _clean(lateral_base, 1.0, 20.0, 6.0)
	copy.lateral_slope = _clean(lateral_slope, 0.0, 2.0, 0.5)
	copy.max_speed = _clean(max_speed, 8.0, 80.0, 40.0)
	copy.jump_margin = _clean(jump_margin, 0.5, 6.0, 1.5)
	copy.first_trace_min_radius = _clean(first_trace_min_radius, 4.0, 30.0, 9.0)
	copy.first_trace_max_radius = maxf(copy.first_trace_min_radius,
		_clean(first_trace_max_radius, 4.0, 30.0, 13.0))
	copy.heading_candidates = clampi(heading_candidates, 4, 24)
	copy.probes_per_frame = clampi(probes_per_frame, 1, 8)
	copy.retry_seconds = _clean(retry_seconds, 0.1, 10.0, 1.0)
	copy.mirror_radius = _clean(mirror_radius, 4.0, 20.0, 7.0)
	var rings := PackedFloat32Array()
	for value in station_jitter:
		if rings.size() >= HARD_MAX_JITTER_RINGS:
			break
		if is_finite(value) and value >= 0.0 and value <= 6.0:
			rings.append(value)
	if rings.is_empty():
		rings = PackedFloat32Array([0.0])
	copy.station_jitter = rings
	copy.traces_reward_fraction = _clean(traces_reward_fraction, 0.01, 1.0, 0.25)
	copy.cache_reward_fraction = _clean(cache_reward_fraction, 0.01, 1.0, 0.5)
	copy.shrine_reward_fraction = _clean(shrine_reward_fraction, 0.01, 1.0, 1.0)
	copy.first_trace_timing = first_trace_timing.sanitized() if first_trace_timing != null \
		else default_timing(&"trace_1")
	copy.cache_timing = cache_timing.sanitized() if cache_timing != null else default_timing(&"memory_cache")
	copy.shrine_timing = shrine_timing.sanitized() if shrine_timing != null else default_timing(&"echo_shrine")
	copy.mirror_timing = mirror_timing.sanitized() if mirror_timing != null else default_timing(&"thirsting_saint")
	return copy


func timing_for(station: StringName) -> EncounterTimingPolicy:
	# The policy of a time-gated station (null for an ungated one). Read it
	# from a sanitized() copy; never write it.
	match station:
		&"trace_1":
			return first_trace_timing if first_trace_timing != null else default_timing(station)
		&"memory_cache":
			return cache_timing if cache_timing != null else default_timing(station)
		&"echo_shrine":
			return shrine_timing if shrine_timing != null else default_timing(station)
		&"thirsting_saint":
			return mirror_timing if mirror_timing != null else default_timing(station)
	return null


static func default_timing(station: StringName) -> EncounterTimingPolicy:
	match station:
		&"trace_1":
			return EncounterTimingPolicy.odds(120.0, 30.0, 0.30, 0.15, 240.0)
		&"memory_cache":
			return EncounterTimingPolicy.due_time(45.0)
		&"echo_shrine":
			return EncounterTimingPolicy.due_time(60.0)
		&"thirsting_saint":
			return EncounterTimingPolicy.due_time(90.0)
	return null


func waypoint_distance() -> float:
	return segment_distance + lead_distance


func lateral_limit(progress: float) -> float:
	return lateral_base + lateral_slope * maxf(0.0, progress)


static func _clean(value: float, low: float, high: float, fallback: float) -> float:
	return clampf(value, low, high) if is_finite(value) else fallback
