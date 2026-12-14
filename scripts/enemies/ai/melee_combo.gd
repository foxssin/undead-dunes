extends RefCounted

# ---------------------------------------------------------------------------
# MeleeCombo: the TARGET LOCK, HIT WINDOWS, SPAN LEDGER, ACCEPTED-HIT LEDGER
# and GEOMETRY of ONE actor's melee attack (package 4c, docs/ENEMY_MELEE.md).
# Pure model: no scene node, no tree, no autoload, no world query, no RNG;
# preloaded by path. One instance per melee actor (enemy.gd ENEMY MELEE),
# created with it and never shared. The CLOCK is not here: it is the actor's
# AttackPhase (WINDUP / ACTIVE / RECOVERY, advanced once per active step by
# the actor); this object only reads the spans that clock publishes.
#
# TARGET LOCK (begin)
#   At the WINDUP start the owner fixes: the combo's flight id (its frozen
#   AttackContext), the target's instance id and the flat AIM direction. The
#   aim is never turned afterwards (no tracking, no lock-on): a target that
#   steps out of the sector, behind the body or behind a wall is missed. The
#   ORIGIN is NOT stored: every judgement uses the attacker's REAL current
#   position (a knocked-back body swings from where it really is).
# HIT WINDOWS
#   Spans of the strike timeline in seconds from the ACTIVE start (data,
#   melee_attack.gd hit_windows; at most two). A strike span [a, b] (the
#   AttackPhase ACTIVE step) overlaps window [w0, w1] when b >= w0 and
#   a <= w1; begin_active() publishes [0, 0], which opens a window at 0.
# SPAN LEDGER (claim_span)
#   Each ACTIVE step has a serial (AttackPhase.active_steps). The run's
#   resolver claims a serial ONCE: a second poll in the same physics step
#   (contact-protection end, a reentrant judge, a test calling twice) finds it
#   claimed and judges nothing. A span that was refused (protection, immunity,
#   out of reach, blocked line) is NOT kept for later: the next span is a new,
#   independent judgement of the real current situation (no queued hits).
# ACCEPTED-HIT LEDGER
#   At most ONE accepted player hit per COMPLETE combo: after note_accepted()
#   no later span of the same flight (the Runner's second claw included) can
#   become a candidate, even if the player's immunity is cleared meanwhile.
#   A refused judgement never marks the ledger. begin() of the next combo (a
#   NEW flight id) starts a fresh ledger.
# CUE LEDGER (take_window_cue)
#   One strike cue per opened window per combo (presentation; never read by
#   the simulation).
# GEOMETRY (reaches)
#   Height: |target feet - attacker feet| <= max_vertical_gap. Then the ONE
#   MeleeArc sector test (scripts/upgrades/melee_arc.gd) from the attacker's
#   real centre along the fixed aim with reach and arc, the target's radius
#   as MeleeArc's radius bonus (reach ends at the player's capsule SURFACE),
#   the angle judged to the target's centre, a target at (almost) the exact
#   centre always inside (MeleeArc CENTRE_EPSILON_SQ). World line of sight is
#   the resolver's job (one ray per real candidate).
# ---------------------------------------------------------------------------

const MeleeArcScript := preload("res://scripts/upgrades/melee_arc.gd")

# Bound of the window list (mirrors MeleeAttack.MAX_WINDOWS).
const MAX_WINDOWS := 2

var windows: PackedVector2Array = PackedVector2Array([Vector2(0.0, 0.14)])
var reach: float = 1.15
var arc_degrees: float = 75.0
var max_vertical_gap: float = 1.0
# Current combo (see TARGET LOCK). running: between begin() and end().
var running := false
var flight_id: int = 0
var target_id: int = 0
var aim := Vector3.FORWARD
# Ledgers of the CURRENT combo.
var judged_step: int = 0
var accepted := false
var _cued_windows: int = 0
# Diagnostics (tests, inspector; gameplay never reads them).
var combos: int = 0
var spans_claimed: int = 0
var spans_rejected: int = 0
var accepted_hits: int = 0
var cues: int = 0
# Step 10: accepted track_aim() calls (opted-in lunge modules only).
var aim_tracks: int = 0


func configure(window_list: PackedVector2Array, reach_value: float, arc_value: float, gap: float) -> void:
	# Copies the owner's (already sanitized) data; bounded again here.
	windows = PackedVector2Array()
	for window in window_list:
		if windows.size() >= MAX_WINDOWS:
			break
		windows.append(window)
	if windows.is_empty():
		windows.append(Vector2(0.0, 0.0))
	reach = clampf(reach_value, 0.0, 10.0) if is_finite(reach_value) else 1.15
	arc_degrees = clampf(arc_value, 0.0, 360.0) if is_finite(arc_value) else 75.0
	max_vertical_gap = clampf(gap, 0.0, 10.0) if is_finite(gap) else 1.0


func begin(flight: int, target: int, aim_direction: Vector3) -> void:
	# A NEW combo (windup start): fresh ledgers, fixed aim (see TARGET LOCK).
	running = true
	flight_id = flight
	target_id = target
	aim = flat_unit(aim_direction, Vector3.FORWARD)
	judged_step = 0
	accepted = false
	_cued_windows = 0
	combos += 1


func end() -> void:
	# The combo is over (recovery reached, cancelled, dead). Idempotent. The
	# flight id is kept for diagnostics but nothing can be claimed any more.
	running = false


func track_aim(direction: Vector3) -> bool:
	# Step 10 (CHANGED CONTRACT for opted-in lunge modules only, the Scarab):
	# the owner's ChargeTracking model may turn the aim of the RUNNING combo
	# during the early part of its strike lunge (bounded rate and budget, then
	# locked; scripts/enemies/ai/charge_tracking.gd). Every module without a
	# lunge never calls this, so its aim stays fixed exactly as described in
	# TARGET LOCK. Refused (false) for a combo that is not running.
	if not running:
		return false
	aim = flat_unit(direction, aim)
	aim_tracks += 1
	return true


func window_at(span_start: float, span_end: float) -> int:
	# Index of the first window the span overlaps, -1 for none.
	for index in range(windows.size()):
		var window := windows[index]
		if span_end >= window.x and span_start <= window.y:
			return index
	return -1


func claim_span(step: int, span_start: float, span_end: float) -> int:
	# The resolver's ONE judgement of an ACTIVE step (see SPAN LEDGER).
	# Returns the window index this span may be judged for, else -1. The step
	# is consumed in every case (claimed or rejected), so it is never judged
	# twice and never kept for later.
	if not running or step <= judged_step:
		return -1
	judged_step = step
	if accepted:
		spans_rejected += 1
		return -1
	var index := window_at(span_start, span_end)
	if index < 0:
		spans_rejected += 1
		return -1
	spans_claimed += 1
	return index


func note_accepted(flight: int) -> bool:
	# The infection judge ACCEPTED this combo's hit (see ACCEPTED-HIT LEDGER).
	# Only the CURRENT running combo can be marked; once only.
	if not running or flight != flight_id or accepted:
		return false
	accepted = true
	accepted_hits += 1
	return true


func may_hit(flight: int) -> bool:
	# The judge's live gate for this model: the combo of `flight` is running
	# and has no accepted hit yet.
	return running and flight == flight_id and not accepted


func take_window_cue(span_start: float, span_end: float) -> int:
	# A window that opens in this span and was not cued yet in this combo:
	# its index (play ONE strike cue), else -1.
	if not running:
		return -1
	for index in range(windows.size()):
		var window := windows[index]
		if span_end >= window.x and span_start <= window.y and (_cued_windows & (1 << index)) == 0:
			_cued_windows |= 1 << index
			cues += 1
			return index
	return -1


func reaches(origin: Vector3, target: Vector3, target_radius: float) -> bool:
	# See GEOMETRY. origin / target are FEET positions (the attacker's real
	# current position and the player's real current position).
	if not origin.is_finite() or not target.is_finite():
		return false
	if absf(target.y - origin.y) > max_vertical_gap:
		return false
	var bonus := maxf(target_radius, 0.0) if is_finite(target_radius) else 0.0
	return MeleeArcScript.contains(origin, aim, target, reach, arc_degrees, bonus)


static func flat_unit(direction: Vector3, fallback: Vector3) -> Vector3:
	var flat := Vector3(direction.x, 0.0, direction.z)
	if not flat.is_finite() or flat.length_squared() <= 0.000001:
		var safe := Vector3(fallback.x, 0.0, fallback.z)
		return safe.normalized() if safe.length_squared() > 0.000001 else Vector3.FORWARD
	return flat.normalized()


static func seeded_direction(seed_value: int) -> Vector3:
	# A deterministic flat direction per instance (no RNG stream consumed),
	# used when the target sits exactly on the attacker and no previous
	# heading is known.
	var angle := TAU * float(posmod(seed_value, 360)) / 360.0
	return Vector3(cos(angle), 0.0, sin(angle))


func snapshot() -> Dictionary:
	# Diagnostics only (a new dictionary per call; never per physics step).
	return {"running": running, "flight_id": flight_id, "target_id": target_id, "aim": aim,
		"judged_step": judged_step, "accepted": accepted, "combos": combos, "spans_claimed": spans_claimed,
		"spans_rejected": spans_rejected, "accepted_hits": accepted_hits, "cues": cues,
		"windows": windows, "reach": reach, "arc_degrees": arc_degrees}
