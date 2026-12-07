extends RefCounted

# ---------------------------------------------------------------------------
# UltimateCombatActivity: the definition of ACTIVE COMBAT TIME and of
# QUALIFIED mastery seconds, as one pure model (shared by the Ultimate charge
# and mastery so both use the same clock).
#
# ACTIVE COMBAT TIME (decided by the caller, UltimateController, per PLAYING
# physics step): RunFlow PLAYING, NOT secured, the run not expired (living
# player) AND at least one living, currently targetable enemy in the current
# area. Pause, choices, travel, SECURED and RESULT never advance this model
# (the Arena only steps it in PLAYING physics steps). Enemy presence alone is
# no AFK protection: it fills the Ultimate charge, but mastery time needs
# weapon work (below).
#
# QUALIFIED SECONDS: active seconds that lie within QUALIFY_WINDOW ACTIVE
# seconds after the latest DIRECT weapon hit (a real bullet/pellet strike or
# a normal-shape melee hit; never an Ultimate, burn, bleed, blast, shard,
# trail or impact). The window only ages in active time.
# ---------------------------------------------------------------------------

const Mastery := preload("res://scripts/ultimates/mastery_rules.gd")

var active_seconds: float = 0.0
var qualified_seconds: float = 0.0
var direct_hit_steps: int = 0
var _since_direct_hit: float = INF
var _pending_hit := false


func note_direct_hit() -> void:
	# A direct weapon hit happened since the last step (applied at the next
	# active step; a hit always implies a targetable enemy existed).
	_pending_hit = true


func advance(delta: float, active: bool) -> bool:
	# One PLAYING physics step. Returns true when it counted as active.
	if not active or not is_finite(delta) or delta <= 0.0:
		return false
	if _pending_hit:
		_pending_hit = false
		_since_direct_hit = 0.0
		direct_hit_steps += 1
	active_seconds += delta
	# Credit only the overlap with the qualification window. A whole step at
	# exactly the boundary must not add another second (or a whole long frame).
	qualified_seconds += clampf(Mastery.QUALIFY_WINDOW - _since_direct_hit, 0.0, delta)
	_since_direct_hit += delta
	return true


func qualified_whole_seconds() -> int:
	return int(floorf(qualified_seconds + 0.000001))


func is_qualifying() -> bool:
	return _since_direct_hit < Mastery.QUALIFY_WINDOW


func snapshot() -> Dictionary:
	return {"active_seconds": active_seconds, "qualified_seconds": qualified_seconds,
		"direct_hit_steps": direct_hit_steps}
