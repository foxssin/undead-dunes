extends RefCounted

# ---------------------------------------------------------------------------
# EnemyChainBudget: BOUNDED admission accounting of the enemy-interaction effect
# chains (Bloated poison chains, boss ground attacks as roots). Preloaded
# (never a global class); integer tokens and counters only: no nodes, no
# callbacks, no queue, no recursion. The deferred work itself stays in the
# owner's existing queue (HazardField's own DeferredEffectQueue).
#
# WHY NOT ChainLedger (scripts/combat/chain_ledger.gd)
#   ChainLedger remembers retired roots and SATURATES once its retired set is
#   full ("refuse every untracked root until clear()"). For a live mechanic
#   that would mean "after 32 chains no puddle ever hurts an enemy again in
#   this area", which the user explicitly rejected. This budget keeps the same
#   admission ideas (generation bound, per-step and per-root budgets, bounded
#   simultaneous roots, epochs, fail closed) but identifies roots by
#   MONOTONIC tokens that are never reused for the lifetime of the owner:
#     - a released root needs no stored retirement: every token below
#       next_token() that is not currently tracked is RELEASED and refused
#       forever (a retired callback can never reopen it, whatever epoch);
#     - storage is bounded by max_roots tracked roots, nothing else grows;
#     - a full table refuses NEW roots only until a tracked root is released
#       (no permanent saturation).
#   ChainLedger itself keeps its own saturating combat-targeting contract.
#
# ROOTS AND EFFECTS
#   open_root(serial)        admits ONE new root effect (generation 0) and
#                            returns its token (> 0), or 0 when refused
#   admit(token, generation, serial)  admits ONE more effect of a tracked
#                            root: a further piece of the same boss attack
#                            (generation 0) or a follow-up descendant
#                            (generation >= 1)
#   effects_of(token)        effects admitted for the root so far (the root
#                            itself included); never decremented, so a long
#                            chain cannot refill its own budget
#   retain_only(referenced)  RELEASES every tracked root whose token is not in
#                            `referenced` (the owner passes the roots that
#                            still have a pending or live field); the
#                            bookkeeping of a finished chain is dropped
# REFUSAL ORDER (first match wins; counted per code)
#   REFUSED_INVALID_CONFIG  a bound below its minimum or above its ceiling
#   REFUSED_CLOSED          close() until reopen()
#   REFUSED_INVALID         token <= 0 or a negative generation
#   REFUSED_RELEASED        a token that is not tracked (released, cleared, or
#                           never issued): never resurrected
#   REFUSED_GENERATION      generation > max_generation
#   REFUSED_ROOT_BUDGET     the root already admitted max_per_root effects
#   REFUSED_STEP_BUDGET     max_per_step effects were admitted in this ACTIVE
#                           step (all roots together; roots included)
#   REFUSED_ROOTS_FULL      a NEW root while max_roots roots are tracked
# STEPS
#   The caller passes the physics step serial of the event. A strictly newer
#   serial starts a new step budget; the same serial (nested callbacks of one
#   step) never resets it, and a paused game admits nothing, so nothing is
#   banked.
# EPOCHS
#   clear() drops every tracked root and bumps the epoch (travel, area swap).
#   Tokens keep increasing, so a root of an older epoch stays REFUSED_RELEASED.
#   close() refuses everything (secured finale, result) and also drops the
#   roots; reopen() accepts again (a new epoch).
# ---------------------------------------------------------------------------

const ADMITTED := 0
const REFUSED_INVALID_CONFIG := 1
const REFUSED_CLOSED := 2
const REFUSED_INVALID := 3
const REFUSED_RELEASED := 4
const REFUSED_GENERATION := 5
const REFUSED_ROOT_BUDGET := 6
const REFUSED_STEP_BUDGET := 7
const REFUSED_ROOTS_FULL := 8

const HARD_MAX_GENERATION := 16
const HARD_MAX_PER_STEP := 1024
const HARD_MAX_PER_ROOT := 4096
const HARD_MAX_ROOTS := 256

var max_generation: int = 4
var max_per_step: int = 32
var max_per_root: int = 64
var max_roots: int = 32

var _valid := true
var _closed := false
var _epoch: int = 1
var _next_token: int = 1
var _step_serial: int = -1
var _step_used: int = 0
# token -> effects admitted for that root (root included). At most max_roots.
var _roots: Dictionary = {}

# Diagnostics (tests; nothing reads them for decisions).
var admitted: int = 0
var refused: int = 0
var roots_opened: int = 0
var roots_released: int = 0
var refusals_by_code: Dictionary = {}
var last_code: int = ADMITTED
var max_roots_seen: int = 0


func _init(generation_limit: int = 4, per_step: int = 32, per_root: int = 64, root_limit: int = 32) -> void:
	max_generation = generation_limit
	max_per_step = per_step
	max_per_root = per_root
	max_roots = root_limit
	_valid = generation_limit >= 0 and generation_limit <= HARD_MAX_GENERATION \
		and per_step >= 1 and per_step <= HARD_MAX_PER_STEP \
		and per_root >= 1 and per_root <= HARD_MAX_PER_ROOT \
		and root_limit >= 1 and root_limit <= HARD_MAX_ROOTS


func is_valid() -> bool:
	return _valid


func is_closed() -> bool:
	return _closed


func epoch() -> int:
	return _epoch


func next_token() -> int:
	return _next_token


func is_tracked(token: int) -> bool:
	return _roots.has(token)


func root_count() -> int:
	return _roots.size()


func effects_of(token: int) -> int:
	return int(_roots.get(token, 0))


func step_used() -> int:
	return _step_used


func open_root(serial: int) -> int:
	# See ROOTS AND EFFECTS. Returns the new token, or 0 (last_code says why).
	var code := ADMITTED
	if not _valid:
		code = REFUSED_INVALID_CONFIG
	elif _closed:
		code = REFUSED_CLOSED
	else:
		_begin_step(serial)
		if _step_used >= max_per_step:
			code = REFUSED_STEP_BUDGET
		elif _roots.size() >= max_roots:
			code = REFUSED_ROOTS_FULL
	if code != ADMITTED:
		_refuse(code)
		return 0
	var token := _next_token
	_next_token += 1
	_roots[token] = 1
	_step_used += 1
	admitted += 1
	roots_opened += 1
	max_roots_seen = maxi(max_roots_seen, _roots.size())
	last_code = ADMITTED
	return token


func admit(token: int, generation: int, serial: int) -> int:
	# One more effect of a TRACKED root (see REFUSAL ORDER).
	var code := ADMITTED
	if not _valid:
		code = REFUSED_INVALID_CONFIG
	elif _closed:
		code = REFUSED_CLOSED
	elif token <= 0 or generation < 0:
		code = REFUSED_INVALID
	elif not _roots.has(token):
		code = REFUSED_RELEASED
	elif generation > max_generation:
		code = REFUSED_GENERATION
	elif int(_roots[token]) >= max_per_root:
		code = REFUSED_ROOT_BUDGET
	else:
		_begin_step(serial)
		if _step_used >= max_per_step:
			code = REFUSED_STEP_BUDGET
	if code != ADMITTED:
		_refuse(code)
		return code
	_roots[token] = int(_roots[token]) + 1
	_step_used += 1
	admitted += 1
	last_code = ADMITTED
	return ADMITTED


func retain_only(referenced: Dictionary) -> int:
	# Releases every tracked root NOT named in `referenced` ({token: true}).
	# Returns the number released. Bounded by max_roots.
	var released := 0
	for token: int in _roots.keys():
		if not referenced.has(token) and _roots.erase(token):
			released += 1
	roots_released += released
	return released


func release(token: int) -> void:
	if _roots.erase(token):
		roots_released += 1


func clear() -> void:
	# New epoch (travel / area swap): every tracked root is dropped. Tokens keep
	# increasing, so no earlier root can ever be admitted again.
	roots_released += _roots.size()
	_roots.clear()
	_epoch += 1


func close() -> void:
	# Secured finale / result: refuses everything until reopen(). Idempotent.
	if _closed:
		return
	clear()
	_closed = true


func reopen() -> void:
	if not _closed:
		return
	_closed = false
	_epoch += 1


func _begin_step(serial: int) -> void:
	if serial > _step_serial:
		_step_serial = serial
		_step_used = 0


func _refuse(code: int) -> void:
	refused += 1
	last_code = code
	refusals_by_code[code] = int(refusals_by_code.get(code, 0)) + 1


func diagnostics() -> Dictionary:
	# A NEW dictionary of plain values.
	return {"valid": _valid, "closed": _closed, "epoch": _epoch, "next_token": _next_token,
		"roots": _roots.size(), "step_serial": _step_serial, "step_used": _step_used, "admitted": admitted,
		"refused": refused, "roots_opened": roots_opened, "roots_released": roots_released,
		"max_roots_seen": max_roots_seen, "refusals_by_code": refusals_by_code.duplicate()}
