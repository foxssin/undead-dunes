extends RefCounted

# ---------------------------------------------------------------------------
# DeferredEffectQueue: the shared, BOUNDED FIFO kernel of deferred combat
# effects (package 4a, docs/ARCHITECTURE.md "Combat lifecycle and effect
# primitives"). Preloaded (never a global class); plain data only.
#
# USERS (each owns its OWN instance: own capacity, own budget, own order)
#   PowderMarks   queued Powder Mark explosions (capacity 32; drained at most
#                 4 per PLAYING physics step with a flow gate)
#   HazardField   queued hazard requests, the Bloated death puddle included
#                 (capacity 16 per frame; taken as one batch by the field's
#                 deferred end-of-frame flush)
# There is deliberately NO central queue: a burst of puddles can never push
# out a player proc, and every owner keeps its own caps, dedupe rules and
# diagnostics. Dedupe stays with the owner's lifecycle (PowderMarks: the mark
# is consumed once per victim; HazardField: same source + id + position in
# one frame), so this kernel never keeps an ever-growing id set.
#
# GUARANTEES
#   - push() refuses at capacity (PUSH_FULL, counted in overflowed) and while
#     closed (PUSH_CLOSED, counted in refused_closed); a refused entry is
#     never queued later. Entries already queued are never replaced.
#   - Entries are COPIED and made read-only on push; handlers and predicates
#     receive that read-only copy and nothing here hands out the inner array
#     (snapshot() returns new copies). Owners store values, ids and shared
#     read-only data resources only, never a node.
#   - drain(budget, handler, gate) pops at most `budget` entries in FIFO
#     order. `gate` (optional) is asked BEFORE every entry: a pause, a modal or
#     a result opened by the previous entry stops the drain at once (no
#     catch-up later: the rest simply waits for the next drain call). The
#     gate is a callback boundary: a clear()/close() from inside the gate
#     (even when it returns true) stops the drain before any pop, and entries
#     pushed after that clear belong to the next drain.
#   - REENTRY: a drain() started from inside a handler is refused (counted in
#     reentrant_drains). clear()/close() from inside a handler (a kill that
#     ends the area or secures the finale) stops the running drain before
#     the next entry; the entry being handled finishes (an effect that already
#     resolved is atomic, like one weapon hit). push() from a handler appends
#     to the tail and obeys the same capacity.
#   - clear() and close() are idempotent; close() also refuses later pushes
#     until reopen(). Nothing runs on clear or close: dropped entries are
#     counted, never executed.
# ---------------------------------------------------------------------------

const PUSH_OK := 0
const PUSH_FULL := 1
const PUSH_CLOSED := 2

var _capacity: int = 1
var _entries: Array[Dictionary] = []
var _closed := false
var _draining := false
# Bumped by every clear()/close(): a running drain notices and stops.
var _epoch: int = 0

# Diagnostics (tests and load fixtures; gameplay never reads them).
var pushed: int = 0
var overflowed: int = 0
var refused_closed: int = 0
var drained: int = 0
var dropped: int = 0
var clears: int = 0
var reentrant_drains: int = 0
var max_seen: int = 0


func _init(max_entries: int = 1) -> void:
	_capacity = maxi(1, max_entries)


func capacity() -> int:
	return _capacity


func size() -> int:
	return _entries.size()


func is_empty() -> bool:
	return _entries.is_empty()


func is_closed() -> bool:
	return _closed


func is_draining() -> bool:
	return _draining


func epoch() -> int:
	# Bumped by every clear()/close(). An owner that detached a batch with
	# take_all() compares it between entries: a changed epoch means the owner
	# was cleared or closed meanwhile, so the rest of that batch is stale and
	# must be dropped (a reopen never revives it: the epoch only grows).
	return _epoch


func push(entry: Dictionary) -> int:
	if _closed:
		refused_closed += 1
		return PUSH_CLOSED
	if _entries.size() >= _capacity:
		overflowed += 1
		return PUSH_FULL
	var owned := entry.duplicate()
	owned.make_read_only()
	_entries.append(owned)
	pushed += 1
	max_seen = maxi(max_seen, _entries.size())
	return PUSH_OK


func drain(budget: int, handler: Callable, gate: Callable = Callable()) -> int:
	# See GUARANTEES. Returns the number of entries handed to `handler`.
	if _draining:
		reentrant_drains += 1
		return 0
	if budget <= 0 or not handler.is_valid() or _entries.is_empty():
		return 0
	_draining = true
	var drain_epoch := _epoch
	var done := 0
	while done < budget and not _entries.is_empty() and drain_epoch == _epoch and not _closed:
		if gate.is_valid() and not bool(gate.call()):
			break
		# The gate is a callback boundary like the handler: it may have
		# cleared, closed or cleared-then-refilled this queue. Re-check BEFORE
		# popping; work pushed under a new epoch waits for the next drain.
		if drain_epoch != _epoch or _closed or _entries.is_empty():
			break
		var entry: Dictionary = _entries.pop_front()
		done += 1
		drained += 1
		handler.call(entry)
	_draining = false
	return done


func take_all() -> Array[Dictionary]:
	# The whole FIFO as one batch (HazardField's end-of-frame flush). Entries
	# pushed while the caller works on the batch belong to the next batch.
	# The detached batch is the caller's: it must re-check epoch()/is_closed()
	# between entries (each entry's work is a callback boundary).
	var batch := _entries
	_entries = []
	drained += batch.size()
	return batch


func any_where(predicate: Callable) -> bool:
	for entry in _entries:
		if bool(predicate.call(entry)):
			return true
	return false


func remove_where(predicate: Callable) -> int:
	# Drops (never executes) every entry the predicate selects; FIFO order of
	# the kept ones is unchanged. Returns the number dropped.
	var kept: Array[Dictionary] = []
	for entry in _entries:
		if not bool(predicate.call(entry)):
			kept.append(entry)
	var removed := _entries.size() - kept.size()
	_entries = kept
	dropped += removed
	return removed


func clear() -> int:
	# Idempotent: drops every queued entry without running it.
	var count := _entries.size()
	_entries.clear()
	dropped += count
	clears += 1
	_epoch += 1
	return count


func close() -> int:
	# Idempotent: clear() and refuse every later push until reopen().
	var count := clear()
	_closed = true
	return count


func reopen() -> void:
	_closed = false


func snapshot() -> Array[Dictionary]:
	# NEW copies of the queued entries, oldest first (tests, debug).
	var result: Array[Dictionary] = []
	for entry in _entries:
		result.append(entry.duplicate())
	return result


func diagnostics() -> Dictionary:
	return {"size": _entries.size(), "capacity": _capacity, "closed": _closed, "pushed": pushed,
		"overflowed": overflowed, "refused_closed": refused_closed, "drained": drained, "dropped": dropped,
		"clears": clears, "reentrant_drains": reentrant_drains, "max_seen": max_seen}
