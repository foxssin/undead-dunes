class_name RunnerRingRules
extends Resource

# ---------------------------------------------------------------------------
# RunnerRingRules: tuning of the RECURRING Endless Runner ring on the first
# map's surface (data/encounters/runner_ring.tres, read by
# RunnerRingEncounter through sanitized(); never written at runtime). Timed
# Survival's fixed 1:30 ring keeps its own TimedEventSchedule and is not
# affected by anything here.
#
# SCHEDULE (RunnerRingSchedule; the ring's OWN eligible clock: PLAYING frames
# on the bound area/map only)
#   first_roll_seconds   first roll opportunity (180)
#   roll_interval_seconds  later opportunities, measured from the previous
#                        roll (30); ONE roll per opportunity, never a catch-up
#   chance               independent seeded chance per roll (0.15)
#   cooldown_seconds     after a ring ENDS (its own actors all dead or
#                        removed), no attempt for this long (120)
#   size_from_seconds / size_counts  parallel tables: the requested ring size
#                        by the run's active time at the accepted start
#                        (0 s: 24, 360 s: 32, 600 s: 40); frozen per event
#   pending_retry_seconds / max_pending_retries  a successful roll whose
#                        capacity or placement is blocked stays ONE pending
#                        attempt, re-tried every retry interval at most this
#                        many times, then lapses (no reroll storm)
#
# GEOMETRY (RunnerRingLayout; see its header for the exact rules)
#   ring_radius          nominal radius around the frozen centre (11 m, the
#                        Timed ring's radius, well outside contact range)
#   max_radius           the radius grows (never shrinks) until neighbouring
#                        slots are min_slot_spacing apart, up to this bound
#   min_slot_spacing     arc spacing between neighbouring Runners (1.5 m:
#                        about 0.85 m of free sand between two 0.32 m bodies)
#   gap_degrees          ONE deliberate opening of the ring; no slot is ever
#                        planned inside it (45 deg = an 8.4 m chord at 11 m)
#   escape_margin        the escape lane is probed from the centre through
#                        the gap to ring radius + this margin
#   escape_probe_radius  player-sized sphere for that lane (0.45 m)
#   slot_probe_radius    scenery clearance of each slot (0.6 m)
#   slot_alternates      extra candidates per slot on its own spoke (radius
#                        +1.8 m, radius -1.8 m, then half a step further at
#                        +3.6 m; see RunnerRingLayout SLOTS); 0 = nominal only
#   reserved_clearance   metres kept from reserved event spaces (Insight
#                        stations, caravan wreck/circle/marks, oasis, portal,
#                        boss marker, chests)
#   slot_player_clearance  at actual spawn a slot closer than this to the
#                        player is invalid (re-planned and re-telegraphed)
#
# TELEGRAPH / ADMISSION
#   warning_seconds      telegraph before the batch (1.5 s; credited at most
#                        MAX_STEP per frame, so a hitch never skips it)
#   retelegraph_seconds  warning of a re-planned slot before it may spawn
#   spawns_per_frame     batch ceiling per frame (4)
#   plan_queries_per_frame  physics queries the planner may spend per frame
#   max_plan_drift       the planning centre is frozen when planning starts;
#                        if the player moved farther before the warning, the
#                        plan (and its reservation) is discarded (one retry
#                        consumed)
#   admission_wait_seconds  a reserved slot that cannot be admitted (the
#                        hard cap is taken by a boss/rescue) waits this long,
#                        then every unspawned slot is dropped
#   objective_seconds    the short HUD line after the release
#   enemy                the Runner EnemyDefinition (ordinary, never a boss)
# ---------------------------------------------------------------------------

const MAX_RING_COUNT := 48
const MAX_SIZE_STEPS := 6

@export_group("Schedule")
@export var first_roll_seconds: float = 180.0
@export var roll_interval_seconds: float = 30.0
@export_range(0.0, 1.0, 0.01) var chance: float = 0.15
@export var cooldown_seconds: float = 120.0
@export var size_from_seconds: PackedFloat32Array = PackedFloat32Array([0.0, 360.0, 600.0])
@export var size_counts: PackedInt32Array = PackedInt32Array([24, 32, 40])
@export var pending_retry_seconds: float = 1.0
@export var max_pending_retries: int = 12

@export_group("Geometry")
@export var ring_radius: float = 11.0
@export var max_radius: float = 15.0
@export var min_slot_spacing: float = 1.5
@export var gap_degrees: float = 45.0
@export var escape_margin: float = 3.0
@export var escape_probe_radius: float = 0.45
@export var slot_probe_radius: float = 0.6
@export var slot_alternates: int = 3
@export var reserved_clearance: float = 2.5
@export var slot_player_clearance: float = 4.0

@export_group("Telegraph and admission")
@export var warning_seconds: float = 1.5
@export var retelegraph_seconds: float = 0.75
@export var spawns_per_frame: int = 4
@export var plan_queries_per_frame: int = 48
@export var max_plan_drift: float = 2.0
@export var admission_wait_seconds: float = 2.0
@export var objective_seconds: float = 5.0
@export var enemy: EnemyDefinition


func sanitized() -> RunnerRingRules:
	# A clamped COPY; the shared resource stays read-only.
	var copy := RunnerRingRules.new()
	copy.first_roll_seconds = _finite_clamp(first_roll_seconds, 0.0, 7200.0, 180.0)
	copy.roll_interval_seconds = _finite_clamp(roll_interval_seconds, 1.0, 600.0, 30.0)
	copy.chance = clampf(chance, 0.0, 1.0) if is_finite(chance) else 0.0
	copy.cooldown_seconds = _finite_clamp(cooldown_seconds, 0.0, 3600.0, 120.0)
	var times := PackedFloat32Array()
	var counts := PackedInt32Array()
	var last_time := -1.0
	for index in range(mini(size_counts.size(), MAX_SIZE_STEPS)):
		var at := float(size_from_seconds[index]) if index < size_from_seconds.size() else 0.0
		at = maxf(_finite_clamp(at, 0.0, 36000.0, 0.0), last_time)
		last_time = at
		times.append(at)
		counts.append(clampi(size_counts[index], 1, MAX_RING_COUNT))
	if counts.is_empty():
		times.append(0.0)
		counts.append(24)
	copy.size_from_seconds = times
	copy.size_counts = counts
	copy.pending_retry_seconds = _finite_clamp(pending_retry_seconds, 0.1, 10.0, 1.0)
	copy.max_pending_retries = clampi(max_pending_retries, 0, 60)
	copy.ring_radius = _finite_clamp(ring_radius, 6.0, 16.0, 11.0)
	copy.max_radius = _finite_clamp(max_radius, copy.ring_radius, 20.0, copy.ring_radius)
	copy.min_slot_spacing = _finite_clamp(min_slot_spacing, 0.9, 4.0, 1.5)
	copy.gap_degrees = _finite_clamp(gap_degrees, 20.0, 120.0, 45.0)
	copy.escape_margin = _finite_clamp(escape_margin, 1.0, 8.0, 3.0)
	copy.escape_probe_radius = _finite_clamp(escape_probe_radius, 0.3, 1.0, 0.45)
	copy.slot_probe_radius = _finite_clamp(slot_probe_radius, 0.3, 1.2, 0.6)
	copy.slot_alternates = clampi(slot_alternates, 0, 3)
	copy.reserved_clearance = _finite_clamp(reserved_clearance, 0.0, 10.0, 2.5)
	copy.slot_player_clearance = _finite_clamp(slot_player_clearance, 2.0, 8.0, 4.0)
	copy.warning_seconds = _finite_clamp(warning_seconds, 0.5, 5.0, 1.5)
	copy.retelegraph_seconds = _finite_clamp(retelegraph_seconds, 0.3, 3.0, 0.75)
	copy.spawns_per_frame = clampi(spawns_per_frame, 1, 8)
	copy.plan_queries_per_frame = clampi(plan_queries_per_frame, 8, 128)
	copy.max_plan_drift = _finite_clamp(max_plan_drift, 0.5, 6.0, 2.0)
	copy.admission_wait_seconds = _finite_clamp(admission_wait_seconds, 0.25, 10.0, 2.0)
	copy.objective_seconds = _finite_clamp(objective_seconds, 0.0, 20.0, 5.0)
	copy.enemy = enemy
	return copy


func is_valid() -> bool:
	return problem().is_empty()


func problem() -> String:
	# Developer-facing reason (English, debug snapshot only) or "".
	if enemy == null:
		return "The Runner ring needs an enemy definition."
	if enemy.is_boss_definition():
		return "A boss cannot join the Runner ring."
	return ""


func count_for(run_seconds: float) -> int:
	# The requested size at this ACTIVE run time (the latest step reached).
	var count := size_counts[0] if not size_counts.is_empty() else 24
	if not is_finite(run_seconds):
		return count
	for index in range(size_counts.size()):
		var at := float(size_from_seconds[index]) if index < size_from_seconds.size() else 0.0
		if run_seconds + 0.0001 >= at:
			count = size_counts[index]
	return count


static func _finite_clamp(value: float, low: float, high: float, fallback: float) -> float:
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
