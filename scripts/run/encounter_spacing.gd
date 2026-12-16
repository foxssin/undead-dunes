class_name EncounterSpacing
extends RefCounted

# ---------------------------------------------------------------------------
# EncounterSpacing: the run-local EVENT SPACING ledger shared by optional
# encounters through EncounterContext.spacing (one instance per run, built by
# the Arena). It keeps optional sites from flooding the run:
#   - at most ONE owner holds the spacing at a time (a revealed site, its
#     fight or its offer); nobody else may appear meanwhile
#   - after the holder releases it, every owner waits gap_seconds of the
#     run's active clock before the next one may claim it
# Owners ask is_free_for() as a timing BLOCKER (EncounterTimer.tick_clock
# then neither rolls nor credits time), claim() on their genuine appearance
# and release() when the site is used up, expires or the run ends. A claim
# by the current holder is idempotent; a release by anyone else changes
# nothing. Pure data: no nodes, no autoloads, no RNG.
# ---------------------------------------------------------------------------

const EPSILON := 0.0001
const DEFAULT_GAP_SECONDS := 45.0
const MAX_GAP_SECONDS := 600.0

var gap_seconds: float = DEFAULT_GAP_SECONDS
var _holder: StringName = &""
var _free_at: float = -INF

# Diagnostics (tests and inspectors; gameplay never reads them).
var claims: int = 0
var releases: int = 0
var refusals: int = 0


func _init(gap: float = DEFAULT_GAP_SECONDS) -> void:
	gap_seconds = clampf(gap, 0.0, MAX_GAP_SECONDS) if is_finite(gap) else DEFAULT_GAP_SECONDS


func holder() -> StringName:
	return _holder


func free_at() -> float:
	# The active time from which a new owner may claim (-INF = at once).
	return _free_at


func is_free_for(owner: StringName, now: float) -> bool:
	# True when `owner` may appear now: it already holds the spacing, or
	# nobody holds it and the gap after the last release has passed.
	if owner == &"":
		return false
	if _holder == owner:
		return true
	return _holder == &"" and is_finite(now) and now + EPSILON >= _free_at


func claim(owner: StringName, now: float) -> bool:
	if not is_free_for(owner, now):
		refusals += 1
		return false
	if _holder != owner:
		claims += 1
	_holder = owner
	return true


func release(owner: StringName, now: float) -> bool:
	# Only the holder releases; the gap counts from this moment.
	if owner == &"" or _holder != owner:
		return false
	_holder = &""
	_free_at = (now if is_finite(now) else 0.0) + gap_seconds
	releases += 1
	return true


func debug_skip_gap() -> bool:
	# Isolated debug fixtures only (callers check EncounterContext.debug_enabled):
	# the waiting gap after the last release ends now. The single holder is
	# never taken over: with a holder this changes nothing and returns false.
	if _holder != &"":
		return false
	_free_at = -INF
	return true


func snapshot() -> Dictionary:
	return {"holder": _holder, "free_at": _free_at, "gap": gap_seconds, "claims": claims, "releases": releases,
		"refusals": refusals}
