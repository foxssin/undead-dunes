extends RefCounted

# ---------------------------------------------------------------------------
# UltimateCombatActivity: the definition of ACTIVE COMBAT TIME and of
# QUALIFIED combat seconds (the time input of the permanent economy,
# scripts/economy/meta_economy_rules.gd), as one pure model shared by the
# Ultimate charge and the economy so both use the same clock.
#
# ACTIVE COMBAT TIME (decided by the caller, UltimateController, per PLAYING
# physics step): RunFlow PLAYING, NOT secured, the run not expired (living
# player) AND at least one living, currently targetable enemy in the current
# area. Pause, choices, results, travel, SECURED and RESULT never advance
# this model (the Arena only steps it in PLAYING physics steps). Enemy
# presence alone fills the Ultimate charge but never qualifies time.
#
# QUALIFIED SECONDS: the share of an active step that lies inside BOTH
# windows of QUALIFY_WINDOW (10) ACTIVE seconds:
#   combat window  since the latest DIRECT weapon hit on a reward-eligible
#                  target (a real bullet/pellet strike or a normal-shape melee
#                  hit; never an Ultimate, burn, bleed, blast, shard, trail,
#                  impact, summoned, optional-boss or debug target)
#   input window   since the latest REAL gameplay input of the Player:
#                  movement input, a changed aim, a dash press, the Ultimate
#                  press or the attack action being HELD (a held trigger is
#                  real play; no fresh key-down per shot is required)
# So a run left alone (no input) stops qualifying at most 10 active seconds
# after the last input even while passive effects or enemies walking into
# old bullets keep landing hits, and standing in combat without hitting
# anything never qualifies. Both windows age only in active time; a long
# frame credits only the overlap (never a whole step at the boundary).
# ---------------------------------------------------------------------------

const QUALIFY_WINDOW := 10.0

var active_seconds: float = 0.0
var qualified_seconds: float = 0.0
var direct_hit_steps: int = 0
var input_steps: int = 0
var _since_direct_hit: float = INF
var _since_input: float = INF
var _pending_hit := false
var _pending_input := false


func note_direct_hit() -> void:
	# A direct weapon hit happened since the last step (applied at the next
	# active step; a hit always implies a targetable enemy existed).
	_pending_hit = true


func note_input() -> void:
	# Real gameplay input happened since the last step (see input window).
	_pending_input = true


func advance(delta: float, active: bool) -> bool:
	# One PLAYING physics step. Returns true when it counted as active.
	if not active or not is_finite(delta) or delta <= 0.0:
		# Input during inactive time (a pause, a choice) is not carried into
		# later active time.
		_pending_input = false
		return false
	if _pending_hit:
		_pending_hit = false
		_since_direct_hit = 0.0
		direct_hit_steps += 1
	if _pending_input:
		_pending_input = false
		_since_input = 0.0
		input_steps += 1
	active_seconds += delta
	# Credit only the overlap with BOTH windows.
	var since := maxf(_since_direct_hit, _since_input)
	qualified_seconds += clampf(QUALIFY_WINDOW - since, 0.0, delta)
	_since_direct_hit += delta
	_since_input += delta
	return true


func qualified_whole_seconds() -> int:
	return int(floorf(qualified_seconds + 0.000001))


func is_qualifying() -> bool:
	return _since_direct_hit < QUALIFY_WINDOW and _since_input < QUALIFY_WINDOW


func snapshot() -> Dictionary:
	return {"active_seconds": active_seconds, "qualified_seconds": qualified_seconds,
		"direct_hit_steps": direct_hit_steps, "input_steps": input_steps}
