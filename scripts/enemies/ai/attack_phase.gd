extends RefCounted

# ---------------------------------------------------------------------------
# AttackPhase: the local ACTIVE-TIME clock of ONE telegraphed attack of ONE
# actor (package 4b, docs/ENEMY_AI_CORE.md). Pure model: no node, no
# SceneTree, no autoload, no timer; preloaded by path. First user: the
# Bloated's poison spit (scripts/enemies/bloated_enemy.gd), which owns ONE
# instance and keeps its old public spit_state / spit_warning_left /
# spit_cooldown / spit_retry names as delegating properties over it.
#
# PHASES (the spit's three; ACTIVE / RECOVERY: see STRIKE EXTENSION below)
#   READY     may start when retry_left is over (can_start()).
#   WINDUP    the telegraph (the spit's 0.9 s warning). phase_left counts
#             down; the positive advance() on which it reaches 0 publishes
#             the FIRE EVENT (see below).
#   COOLDOWN  after every finished OR cancelled windup (finish()):
#             phase_left counts down, then READY again (same advance call).
# FIRE is a ONE-TIME EVENT, not a phase and not a level. Exactly ONE advance()
# call per windup returns true: the first POSITIVE, finite step on which the
# windup is due. That call CLAIMS the event (_fire_claimed); every later
# advance() of the same windup returns false, whatever its delta (0, a small
# step, a reentrant call from a callback), until a NEW windup begins. The
# owner must act on the claiming call itself: fire (or refuse) and call
# finish() in the same step. A non-positive or non-finite delta never
# creates or republishes the event (no time passed, so nothing became due).
# The claim is reset ONLY by a genuinely new windup: try_start(), or the
# legacy fixture prime_windup(true) entering WINDUP from another phase.
# finish(), abort() and prime_windup(false) end the windup (and its claim).
# RETRY is a short re-check delay inside READY after a REFUSED start (line
# blocked, run budget full): refuse() sets it; it is not a phase.
#
# TIME
# advance(delta) is the ONLY clock: it decrements phase_left and retry_left
# ONCE. The owner calls it once per ACTIVE step (the Bloated: only while the
# run's HostileProjectiles is live, i.e. PLAYING); pause, modals, travel and
# a closed run simply never call it, so nothing catches up later. There are
# no mirrored copies of these clocks anywhere.
#
# TRANSITIONS ARE IDEMPOTENT
#   try_start()  only READY with retry over -> WINDUP; a second call (reentry)
#                returns false and changes nothing.
#   finish()     only WINDUP -> COOLDOWN; returns false otherwise, so a death,
#                a travel cancel and a close in any order start ONE cooldown.
#   abort()      WINDUP -> READY without cooldown (leaving the tree).
# FIXTURE PRIMING (legacy adapters; see the prime_* functions) writes the
# remaining times directly without starting anything. prime_windup_left()
# only rewrites the time of the CURRENT windup: it never re-arms a fire
# event that was already claimed.
#
# EXTENDING (other enemies / bosses): a new telegraphed attack owns its own
# AttackPhase with its own durations. A recovery or an active-strike phase is
# added HERE only when a real attack needs it, with its own transition rule.
#
# STRIKE EXTENSION (package 4c, docs/ENEMY_MELEE.md): the enemy melee attack
# (Walker / Runner / Tank / Scarab, enemy.gd ENEMY MELEE) needs a real hit
# window and a recovery, so two phases were added with their own rules. The
# spit never enters them: READY / WINDUP / COOLDOWN, the fire claim and every
# legacy configure / advance / finish / abort / prime_* answer are unchanged
# for an owner that never calls begin_active().
#   ACTIVE    entered ONLY by begin_active(), on a windup whose fire event was
#             already claimed (the owner acts on the claiming advance, exactly
#             like the spit's launch). Lasts active_seconds of active time.
#             Each ACTIVE advance covers ONE time span [active_span_start,
#             active_elapsed] of the strike timeline and counts active_steps
#             (a serial; begin_active() itself publishes the span [0, 0] as
#             step 1). The owner's hit windows are judged against these spans
#             (scripts/enemies/ai/melee_combo.gd), never against wall time.
#             The span that uses up the last ACTIVE time stays ACTIVE until
#             the NEXT advance, so the final span can still be judged once by
#             the run's resolver before the phase moves on (see ENEMY MELEE
#             CLOCK in docs/ENEMY_MELEE.md); that next advance enters RECOVERY
#             and already spends its delta there (no time is lost or gained).
#   RECOVERY  recovery_seconds after the strike; then COOLDOWN (or READY for a
#             zero cooldown) inside the same advance.
#   interrupt()  WINDUP / ACTIVE / RECOVERY -> COOLDOWN (a cancelled melee:
#             closed service, travel, lost slot). Idempotent like finish().
#   abort()      also ends an ACTIVE strike (leaving the tree), still without
#             a cooldown; RECOVERY / COOLDOWN / READY are left untouched.
# configure_strike() sets the two new durations; a clock that never calls it
# has active_seconds = recovery_seconds = 0 and never leaves WINDUP through
# begin_active() (it refuses: nothing to strike).
# ---------------------------------------------------------------------------

const READY := 0
const WINDUP := 1
const COOLDOWN := 2
const ACTIVE := 3
const RECOVERY := 4

# Bounds of configure() (seconds). Out-of-range or non-finite data is clamped.
const MIN_WINDUP := 0.05
const MAX_WINDUP := 10.0
const MAX_COOLDOWN := 60.0
const MAX_RETRY := 10.0
# Bounds of configure_strike() (seconds).
const MIN_ACTIVE := 0.02
const MAX_ACTIVE := 3.0
const MAX_RECOVERY := 10.0

var phase: int = READY
# Remaining seconds of the CURRENT phase (WINDUP, ACTIVE, RECOVERY or
# COOLDOWN; 0 in READY).
var phase_left: float = 0.0
# Remaining seconds before READY may try again after a refused start.
var retry_left: float = 0.0
var windup_seconds: float = 0.9
var cooldown_seconds: float = 7.0
var retry_seconds: float = 0.5
# FIRE EVENT claim of the CURRENT windup (see the header): true from the
# advance() that published the event until the windup ends or a new one
# begins. Never true outside WINDUP.
var _fire_claimed := false
# Diagnostics (tests, inspector; gameplay never reads them).
var fire_events: int = 0
var starts: int = 0
var finishes: int = 0
var aborts: int = 0
var refusals: int = 0
var rejected_starts: int = 0
# STRIKE EXTENSION (see the header). 0 = no strike configured.
var active_seconds: float = 0.0
var recovery_seconds: float = 0.0
# Strike timeline of the CURRENT ACTIVE phase: the span of the latest ACTIVE
# step is [active_span_start, active_elapsed]; active_steps is its serial
# (1 = the [0, 0] span published by begin_active()). Kept after the strike
# ends (diagnostics); reset by the next begin_active().
var active_elapsed: float = 0.0
var active_span_start: float = 0.0
var active_steps: int = 0
var strikes: int = 0
var recoveries: int = 0
var interrupts: int = 0


func _bounded(value: float, low: float, high: float, fallback: float) -> float:
	return clampf(value, low, high) if is_finite(value) else fallback


func configure(windup: float, cooldown: float, retry: float) -> void:
	# Copies the durations of the owner's (already sanitized) attack data.
	windup_seconds = _bounded(windup, MIN_WINDUP, MAX_WINDUP, 0.9)
	cooldown_seconds = _bounded(cooldown, 0.0, MAX_COOLDOWN, 7.0)
	retry_seconds = _bounded(retry, 0.0, MAX_RETRY, 0.5)


func configure_strike(active: float, recovery: float) -> void:
	# STRIKE EXTENSION: the ACTIVE and RECOVERY durations of a melee owner.
	active_seconds = _bounded(active, MIN_ACTIVE, MAX_ACTIVE, 0.14)
	recovery_seconds = _bounded(recovery, 0.0, MAX_RECOVERY, 0.5)


func can_start() -> bool:
	return phase == READY and retry_left <= 0.0


func try_start() -> bool:
	if not can_start():
		rejected_starts += 1
		return false
	phase = WINDUP
	phase_left = windup_seconds
	# A genuinely new windup: its own (not yet published) fire event.
	_fire_claimed = false
	starts += 1
	return true


func refuse() -> void:
	# A start was refused by something outside this clock (line of sight,
	# budget): wait retry_seconds before the next attempt. READY only.
	if phase != READY:
		return
	retry_left = retry_seconds
	refusals += 1


func advance(delta: float) -> bool:
	# ONE active step. Returns true exactly once per windup: on the first
	# positive step on which it is due (the fire event, claimed here). A
	# non-positive or non-finite delta changes nothing and reports nothing.
	if not is_finite(delta) or delta <= 0.0:
		return false
	retry_left = maxf(0.0, retry_left - delta)
	match phase:
		WINDUP:
			phase_left -= delta
			if phase_left <= 0.0 and not _fire_claimed:
				_fire_claimed = true
				fire_events += 1
				return true
			return false
		ACTIVE:
			if phase_left <= 0.0:
				# The previous step used up the strike: its final span has had
				# its one judgement. This step's time belongs to RECOVERY.
				_enter_recovery(delta)
				return false
			var used := minf(delta, phase_left)
			active_span_start = active_elapsed
			active_elapsed += used
			phase_left -= used
			active_steps += 1
		RECOVERY:
			phase_left = maxf(0.0, phase_left - delta)
			if phase_left <= 0.0:
				_after_recovery()
		COOLDOWN:
			phase_left = maxf(0.0, phase_left - delta)
			if phase_left <= 0.0:
				phase = READY
	return false


func begin_active() -> bool:
	# STRIKE EXTENSION: the owner turns the CLAIMED fire event of the current
	# windup into the strike. Refused (false, nothing changes) outside a
	# claimed windup or without a configured strike; a second call is a no-op.
	if phase != WINDUP or not _fire_claimed or active_seconds <= 0.0:
		return false
	_fire_claimed = false
	phase = ACTIVE
	phase_left = active_seconds
	active_elapsed = 0.0
	active_span_start = 0.0
	active_steps = 1
	strikes += 1
	return true


func _enter_recovery(spent: float) -> void:
	recoveries += 1
	phase = RECOVERY
	phase_left = maxf(0.0, recovery_seconds - spent)
	if phase_left <= 0.0:
		_after_recovery()


func _after_recovery() -> void:
	if cooldown_seconds > 0.0:
		phase = COOLDOWN
		phase_left = cooldown_seconds
	else:
		phase = READY
		phase_left = 0.0


func interrupt() -> bool:
	# STRIKE EXTENSION: a cancelled melee attack (WINDUP, ACTIVE or RECOVERY)
	# ends in its ordinary COOLDOWN. Idempotent: false when none was running.
	if not is_committed():
		return false
	interrupts += 1
	_fire_claimed = false
	_after_recovery()
	return true


func finish() -> bool:
	# The windup ended (fired, refused at launch, or cancelled): COOLDOWN.
	# Idempotent: false (and no second cooldown) when no windup is running.
	if phase != WINDUP:
		return false
	finishes += 1
	_fire_claimed = false
	if cooldown_seconds > 0.0:
		phase = COOLDOWN
		phase_left = cooldown_seconds
	else:
		phase = READY
		phase_left = 0.0
	return true


func abort() -> bool:
	# Leaving the tree: drop a running windup (or, STRIKE EXTENSION, a running
	# ACTIVE strike) WITHOUT a cooldown (the legacy _exit_tree behaviour).
	# False when nothing was running.
	if phase != WINDUP and phase != ACTIVE:
		return false
	aborts += 1
	_fire_claimed = false
	phase = READY
	phase_left = 0.0
	return true


func is_fire_claimed() -> bool:
	# True after the current windup published its fire event (diagnostics and
	# owner reentry guards; see the header).
	return phase == WINDUP and _fire_claimed


func is_winding_up() -> bool:
	return phase == WINDUP


func windup_progress() -> float:
	# 0 at the windup's start, 1 when it is due; 0 outside WINDUP.
	if phase != WINDUP:
		return 0.0
	return clampf(1.0 - phase_left / maxf(windup_seconds, 0.0001), 0.0, 1.0)


func is_committed() -> bool:
	# STRIKE EXTENSION: the attack owns the body's voluntary motion (WINDUP,
	# ACTIVE or RECOVERY).
	return phase == WINDUP or phase == ACTIVE or phase == RECOVERY


func is_striking() -> bool:
	return phase == ACTIVE


func is_recovering() -> bool:
	return phase == RECOVERY


func recovery_progress() -> float:
	# 0 at the recovery's start, 1 at its end; 0 outside RECOVERY.
	if phase != RECOVERY or recovery_seconds <= 0.0:
		return 0.0
	return clampf(1.0 - phase_left / recovery_seconds, 0.0, 1.0)


func cooldown_left() -> float:
	return phase_left if phase == COOLDOWN else 0.0


func windup_left() -> float:
	return phase_left if phase == WINDUP else 0.0


# ------------------------------------------------ legacy / fixture priming --
# These write remaining times directly (the Bloated's old public fields were
# plain variables that tests pre-filled). They never start an attack, never
# fire and never touch a reservation: that stays the owner's business.

func prime_windup(active: bool) -> void:
	# true: enter WINDUP with the full windup (kept when already winding up);
	# false: leave a running WINDUP for READY (a cooldown is kept).
	# Entering WINDUP here is a NEW windup (legacy fixture priming), so its
	# fire event is fresh; re-priming a running windup keeps its claim.
	# A strike owner (ACTIVE / RECOVERY) is never primed back into a windup.
	if active:
		if phase != WINDUP and phase != ACTIVE and phase != RECOVERY:
			phase = WINDUP
			phase_left = windup_seconds
			_fire_claimed = false
	elif phase == WINDUP:
		phase = READY
		phase_left = 0.0
		_fire_claimed = false


func prime_windup_left(seconds: float) -> void:
	# Only meaningful during a windup; ignored otherwise. Rewrites the time of
	# the CURRENT windup only: a fire event it already published stays claimed.
	if phase == WINDUP and is_finite(seconds):
		phase_left = seconds


func prime_cooldown(seconds: float) -> void:
	# > 0: COOLDOWN with that remaining time; <= 0: READY. Ignored during a
	# windup (finish() writes the real cooldown when it ends), and during a
	# STRIKE EXTENSION ACTIVE / RECOVERY phase.
	if phase == WINDUP or phase == ACTIVE or phase == RECOVERY:
		return
	var value := seconds if is_finite(seconds) else 0.0
	if value > 0.0:
		phase = COOLDOWN
		phase_left = minf(value, MAX_COOLDOWN)
	else:
		phase = READY
		phase_left = 0.0


func prime_retry(seconds: float) -> void:
	retry_left = clampf(seconds, 0.0, MAX_RETRY) if is_finite(seconds) else 0.0


func snapshot() -> Dictionary:
	# Diagnostics only (a new dictionary per call; never per physics step).
	return {"phase": phase, "phase_left": phase_left, "retry_left": retry_left, "starts": starts,
		"finishes": finishes, "aborts": aborts, "refusals": refusals, "rejected_starts": rejected_starts,
		"fire_claimed": is_fire_claimed(), "fire_events": fire_events, "strikes": strikes,
		"recoveries": recoveries, "interrupts": interrupts, "active_steps": active_steps,
		"active_elapsed": active_elapsed}
