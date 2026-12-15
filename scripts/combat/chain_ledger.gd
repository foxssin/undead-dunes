extends RefCounted

# ---------------------------------------------------------------------------
# ChainLedger: BOUNDED admission accounting for causal effect chains
# (docs/ARCHITECTURE.md "Combat targeting and provenance", bounded chains). Preloaded (never a
# global class); ids and counters only, no nodes, no callbacks, no queue.
#
# WHAT IT IS / IS NOT
#   A pure model an OWNER asks "may this chain event happen?" before it does
#   anything (e.g. a future Bloater poison chain asking before it queues a
#   puddle). It runs nothing, schedules nothing and holds no effect payload:
#   when an owner needs deferred work it keeps using its OWN
#   DeferredEffectQueue (scripts/combat/deferred_effect_queue.gd). There is no
#   global ledger and no shared queue; each owner keeps its own instance and
#   budgets, so one effect family can never starve another. NO live chain
#   mechanic uses it: no producer calls this (the live enemy-effect chains use EnemyChainBudget).
#
# BOUNDS (prototype START TUNING for the isolated model tests,
# not user-specified numbers)
#   max_generation      4    deepest admitted generation (root = 0)
#   max_per_step        32   admitted events per ACTIVE step (all roots)
#   max_per_root        256  admitted events per chain root, in total
#   max_roots           32   roots tracked at once (bounded storage)
#   Every bound is validated: a value below 1 (generation below 0) or above
#   its HARD_* ceiling makes the ledger INVALID (it refuses everything,
#   REFUSED_INVALID_CONFIG); nothing is silently clamped into a budget.
#
# ADMISSION (admit / admit_provenance) refuses, in this order:
#   REFUSED_INVALID_CONFIG  the configuration was invalid
#   REFUSED_CLOSED          close() was called (until open())
#   REFUSED_STALE           the event names an older run / area epoch
#   REFUSED_INVALID         root id 0, victim id 0 or a negative generation
#   REFUSED_GENERATION      generation > max_generation
#   REFUSED_RETIRED         the root was retired in this epoch
#   REFUSED_RETIREMENT_SATURATED  a root that is NOT currently tracked, while
#                           the retired set is saturated (see LIFECYCLE)
#   REFUSED_DUPLICATE       this root already admitted this victim
#   REFUSED_ROOT_BUDGET     the root spent max_per_root
#   REFUSED_STEP_BUDGET     this active step spent max_per_step
#   REFUSED_ROOTS_FULL      a NEW root while max_roots roots are tracked
# Admission is iterative and O(1) per event (dictionary lookups); nothing
# here recurses.
#
# STEPS, PAUSE AND REENTRY
#   begin_step(serial) opens a new ACTIVE step only for a strictly larger
#   serial (e.g. the physics frame of a PLAYING step). The same serial again
#   (a nested callback) or an older one changes nothing, so reentry never
#   resets the step budget. Budgets are per step, not per second: a paused
#   game simply calls no begin_step and nothing is banked for later.
#
# LIFECYCLE
#   retire(root)   drops the root's storage and refuses it for the rest of
#                  the epoch. Retired ids are remembered in a bounded set of
#                  at most max_roots ids. A retirement is NEVER evicted
#                  (evicting would let a retired root resume with fresh
#                  dedupe and root budgets). When the set is full, the next
#                  retirement of an id not yet remembered SATURATES the
#                  ledger instead: from then on, for the rest of the epoch,
#                  every root that is not currently tracked is refused
#                  (REFUSED_RETIREMENT_SATURATED). Any forgotten retired root
#                  is untracked, so it can never resurrect; roots still
#                  tracked keep their own dedupe and budgets. FAIL CLOSED,
#                  bounded, and never silently reset.
#   clear()        EXPLICIT owner reset: drops every root, every retired id
#                  and the saturation, keeps the epoch
#   open(epoch)    a NEW run / area epoch (strictly larger): clears (also
#                  the saturation) and accepts again; events of older
#                  epochs are STALE
#   close()        refuses everything until the next open(); idempotent
# Storage is bounded by max_roots x max_per_root victim ids plus at most
# max_roots retired ids; nothing grows without bound. Only clear() and
# open() lift a saturation; no admission or nested callback ever does.
# ---------------------------------------------------------------------------

const HitProvenance := preload("res://scripts/combat/hit_provenance.gd")

const DEFAULT_MAX_GENERATION := 4
const DEFAULT_MAX_PER_STEP := 32
const DEFAULT_MAX_PER_ROOT := 256
const DEFAULT_MAX_ROOTS := 32
const HARD_MAX_GENERATION := 16
const HARD_MAX_PER_STEP := 1024
const HARD_MAX_PER_ROOT := 4096
const HARD_MAX_ROOTS := 256

const ADMITTED := 0
const REFUSED_INVALID_CONFIG := 1
const REFUSED_CLOSED := 2
const REFUSED_STALE := 3
const REFUSED_INVALID := 4
const REFUSED_GENERATION := 5
const REFUSED_RETIRED := 6
const REFUSED_DUPLICATE := 7
const REFUSED_ROOT_BUDGET := 8
const REFUSED_STEP_BUDGET := 9
const REFUSED_ROOTS_FULL := 10
const REFUSED_RETIREMENT_SATURATED := 11

# The bounds are fixed at construction (a write later is refused and counted)
# so a running owner can never widen its own budget. Declared first: true
# only until _init() has validated the bounds.
var _configuring := true
var max_generation: int = DEFAULT_MAX_GENERATION:
	set(value):
		if _configuring:
			max_generation = value
		else:
			config_writes_refused += 1
var max_per_step: int = DEFAULT_MAX_PER_STEP:
	set(value):
		if _configuring:
			max_per_step = value
		else:
			config_writes_refused += 1
var max_per_root: int = DEFAULT_MAX_PER_ROOT:
	set(value):
		if _configuring:
			max_per_root = value
		else:
			config_writes_refused += 1
var max_roots: int = DEFAULT_MAX_ROOTS:
	set(value):
		if _configuring:
			max_roots = value
		else:
			config_writes_refused += 1
var config_writes_refused: int = 0

var _valid := true
var _closed := false
var _epoch: int = 0
var _step_serial: int = -1
var _step_used: int = 0
# root id -> {victim id: true}; at most max_roots roots, each <= max_per_root.
var _roots: Dictionary = {}
# Retired root ids of this epoch ({id: true}), at most max_roots, never
# evicted (see LIFECYCLE).
var _retired: Dictionary = {}
# True once a retirement could not be remembered (see LIFECYCLE).
var _retirement_saturated := false

# Diagnostics (tests; nothing reads them for decisions).
var admitted: int = 0
var refused: int = 0
var refusals_by_code: Dictionary = {}


func _init(generation_limit: int = DEFAULT_MAX_GENERATION, per_step: int = DEFAULT_MAX_PER_STEP,
		per_root: int = DEFAULT_MAX_PER_ROOT, root_limit: int = DEFAULT_MAX_ROOTS) -> void:
	max_generation = generation_limit
	max_per_step = per_step
	max_per_root = per_root
	max_roots = root_limit
	_valid = generation_limit >= 0 and generation_limit <= HARD_MAX_GENERATION \
		and per_step >= 1 and per_step <= HARD_MAX_PER_STEP \
		and per_root >= 1 and per_root <= HARD_MAX_PER_ROOT \
		and root_limit >= 1 and root_limit <= HARD_MAX_ROOTS
	_configuring = false


func is_valid() -> bool:
	return _valid


func is_closed() -> bool:
	return _closed


func epoch() -> int:
	return _epoch


func open(new_epoch: int) -> bool:
	# A NEW run / area epoch: strictly larger than the current one.
	if new_epoch <= _epoch:
		return false
	_epoch = new_epoch
	_closed = false
	_drop_storage()
	_step_serial = -1
	_step_used = 0
	return true


func close() -> void:
	# Idempotent; storage is dropped, nothing runs.
	_closed = true
	_drop_storage()


func clear() -> void:
	# Idempotent; keeps the epoch and the open / closed state.
	_drop_storage()


func begin_step(serial: int) -> bool:
	# See STEPS, PAUSE AND REENTRY: only a strictly newer serial resets.
	if serial <= _step_serial:
		return false
	_step_serial = serial
	_step_used = 0
	return true


func retire(root_id: int) -> void:
	# See LIFECYCLE: never evicts an earlier retirement; saturates instead.
	if root_id == 0:
		return
	_roots.erase(root_id)
	if _retired.has(root_id):
		return
	if _retired.size() >= max_roots:
		_retirement_saturated = true
		return
	_retired[root_id] = true


func is_retirement_saturated() -> bool:
	return _retirement_saturated


func admit(root_id: int, generation: int, victim_id: int, event_epoch: int) -> int:
	var code := _judge(root_id, generation, victim_id, event_epoch)
	if code != ADMITTED:
		refused += 1
		refusals_by_code[code] = int(refusals_by_code.get(code, 0)) + 1
		return code
	if not _roots.has(root_id):
		_roots[root_id] = {}
	var victims: Dictionary = _roots[root_id]
	victims[victim_id] = true
	_step_used += 1
	admitted += 1
	return ADMITTED


func admit_provenance(provenance: HitProvenance, victim_id: int, event_epoch: int) -> int:
	# Convenience: root and generation read from a frozen, valid HitProvenance
	# (a legacy bridge has no chain root and is refused as INVALID).
	if provenance == null or not provenance.is_valid():
		refused += 1
		refusals_by_code[REFUSED_INVALID] = int(refusals_by_code.get(REFUSED_INVALID, 0)) + 1
		return REFUSED_INVALID
	return admit(provenance.chain_root_id, provenance.generation, victim_id, event_epoch)


func _judge(root_id: int, generation: int, victim_id: int, event_epoch: int) -> int:
	if not _valid:
		return REFUSED_INVALID_CONFIG
	if _closed:
		return REFUSED_CLOSED
	if event_epoch != _epoch:
		return REFUSED_STALE
	if root_id == 0 or victim_id == 0 or generation < 0:
		return REFUSED_INVALID
	if generation > max_generation:
		return REFUSED_GENERATION
	if _retired.has(root_id):
		return REFUSED_RETIRED
	var known := _roots.has(root_id)
	if not known and _retirement_saturated:
		return REFUSED_RETIREMENT_SATURATED
	if known:
		var victims: Dictionary = _roots[root_id]
		if victims.has(victim_id):
			return REFUSED_DUPLICATE
		if victims.size() >= max_per_root:
			return REFUSED_ROOT_BUDGET
	if _step_used >= max_per_step:
		return REFUSED_STEP_BUDGET
	if not known and _roots.size() >= max_roots:
		return REFUSED_ROOTS_FULL
	return ADMITTED


func _drop_storage() -> void:
	_roots.clear()
	_retired.clear()
	_retirement_saturated = false


func root_count() -> int:
	return _roots.size()


func root_events(root_id: int) -> int:
	if not _roots.has(root_id):
		return 0
	var victims: Dictionary = _roots[root_id]
	return victims.size()


func step_used() -> int:
	return _step_used


func diagnostics() -> Dictionary:
	# A NEW dictionary of plain values (no inner container is handed out).
	return {"valid": _valid, "closed": _closed, "epoch": _epoch, "step_serial": _step_serial,
		"step_used": _step_used, "roots": _roots.size(), "retired": _retired.size(),
		"retirement_saturated": _retirement_saturated, "admitted": admitted, "refused": refused}
