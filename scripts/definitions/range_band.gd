extends Resource

# ---------------------------------------------------------------------------
# RangeBand: the preferred DISTANCE BAND of a ranged enemy's locomotion
# (package 4b, docs/ENEMY_AI_CORE.md). Referenced by EnemyDefinition.
# range_band (data/enemies/bloated.tres) and turned into a per-actor
# RangeIntent (scripts/enemies/ai/range_intent.gd). Preloaded by path (never a
# global class), exactly like SpitAttack.
#
# WHAT IT DESCRIBES (movement only)
#   preferred_min .. preferred_max   flat metres to the player in which the
#                                    actor HOLDS its ground
#   hysteresis                       how far outside the band the actor must
#                                    drift before it starts to move again:
#                                    RETREAT starts below preferred_min -
#                                    hysteresis, APPROACH beyond preferred_max
#                                    + hysteresis; each ends on reaching the
#                                    band edge again. No zigzag at an edge.
# The band never replaces an attack's own range gate: the Bloated's spit
# still checks SpitAttack.min_range .. max_range (3..7 m) by itself. The
# default band (4.2..5.8 m, 0.3 m; coordinator start tuning for package 4b)
# lies inside that range including the hysteresis (3.9..6.1 m).
#
# sanitized() returns a finite, bounded COPY; the shared resource is never
# written. Invalid numbers (NaN / INF) fall back to the defaults.
# ---------------------------------------------------------------------------

const DEFAULT_MIN := 4.2
const DEFAULT_MAX := 5.8
const DEFAULT_HYSTERESIS := 0.3
# Bounds of the sanitized copy. A hysteresis below MIN_HYSTERESIS would let
# a body jitter at the band edge, so it is never accepted.
const MIN_HYSTERESIS := 0.05
const MAX_HYSTERESIS := 1.0
const MIN_DISTANCE := 1.0
const MAX_DISTANCE := 20.0

@export_range(1.0, 20.0) var preferred_min: float = DEFAULT_MIN
@export_range(1.0, 20.0) var preferred_max: float = DEFAULT_MAX
@export_range(0.05, 1.0) var hysteresis: float = DEFAULT_HYSTERESIS


func sanitized() -> Resource:
	var copy: Resource = duplicate()
	var low := preferred_min if is_finite(preferred_min) else DEFAULT_MIN
	var high := preferred_max if is_finite(preferred_max) else DEFAULT_MAX
	var margin := hysteresis if is_finite(hysteresis) else DEFAULT_HYSTERESIS
	margin = clampf(margin, MIN_HYSTERESIS, MAX_HYSTERESIS)
	# The retreat threshold (low - margin) stays a positive distance.
	low = clampf(low, MIN_DISTANCE + margin, MAX_DISTANCE)
	high = clampf(high, low, MAX_DISTANCE)
	copy.set(&"preferred_min", low)
	copy.set(&"preferred_max", high)
	copy.set(&"hysteresis", margin)
	return copy
