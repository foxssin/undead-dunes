extends RefCounted

# ---------------------------------------------------------------------------
# RewardPresentationQueue: the ONE bounded queue of reward reveals of one
# Arena (Reward Presentation). Pure model: no nodes, timers, audio or autoload
# identifiers, so every ordering/dedupe/overflow rule is testable headlessly.
# It never grants anything; an entry only DESCRIBES an outcome that its owner
# already paid (a chest payout) or recorded (a GameProgress grant).
#
# OWNERSHIP (explicit, per entry "scope")
#   SCOPE_RUN        run-local chest summaries. They belong to ONE Arena and
#                    its `epoch`; an entry offered with another epoch is STALE
#                    and refused. discard_run() drops them (result, scene
#                    exit): a run summary is never shown in another run.
#   SCOPE_PERMANENT  permanent unlock notices. They belong to the accepted
#                    grant fact (already saved by GameProgress). They are
#                    never dropped silently: drain_permanent() hands every
#                    unshown one back so the owner can use the compact
#                    fallback (GameProgress.release_notices -> banner).
#
# ORDER (deterministic)
#   Run entries first, in the order they were offered (a chest opening
#   enters REVEAL at once, so its summary is always shown before any notice
#   that was waiting), then permanent entries in acceptance order.
#
# DEDUPE
#   Every entry has a stable string key ("chest:<epoch>:<chest id>:<payout>",
#   "unlock:<grant id>"). A key that is queued or was accepted before (ring of
#   KEY_HISTORY keys) is refused as DUPLICATE: a replayed grant, a duplicate
#   signal or a re-render can never show the same notice twice.
#
# BOUNDS AND OVERFLOW
#   At most MAX_RUN_ENTRIES run entries, MAX_PERMANENT_ENTRIES permanent
#   entries and MAX_ENTRIES in total wait at once. An entry beyond a bound is
#   refused as OVERFLOW and the CALLER uses its existing compact fallback
#   (chest: the HUD toast it always built; notice: the achievement banner),
#   so an earned notice is never lost.
#
# PENDING RUN ENTRIES
#   A chest reservation is offered BEFORE its payout effects run ("pending":
#   true) and completed with the actual outcome in the same call stack
#   (complete()). A pending entry is never presented; cancel() removes a
#   reservation whose flow request was refused.
# ---------------------------------------------------------------------------

const SCOPE_RUN := &"run"
const SCOPE_PERMANENT := &"permanent"

const KIND_CHEST := &"chest"
const KIND_WORLD := &"world"
const KIND_ULTIMATE := &"ultimate"
const KIND_CHARACTER := &"character"
const KINDS: Array[StringName] = [KIND_CHEST, KIND_WORLD, KIND_ULTIMATE, KIND_CHARACTER]

const OFFER_ACCEPTED := &"accepted"
const OFFER_DUPLICATE := &"duplicate"
const OFFER_OVERFLOW := &"overflow"
const OFFER_STALE := &"stale"
const OFFER_CLOSED := &"closed"
const OFFER_INVALID := &"invalid"

const MAX_ENTRIES := 6
const MAX_RUN_ENTRIES := 2
const MAX_PERMANENT_ENTRIES := 4
const KEY_HISTORY := 64
const MAX_KEY_LENGTH := 96
# Completion fills presentation data, never the reservation's identity.
const IDENTITY_FIELDS: Array[String] = ["key", "scope", "kind", "epoch", "sequence", "pending", "chest_id"]

var epoch: int = 0
var closed := false

var _entries: Array[Dictionary] = []
var _key_ring: Array[String] = []
var _sequence: int = 0

# Diagnostics (tests and the debug inspector; never read by gameplay).
var accepted_count: int = 0
var duplicate_count: int = 0
var overflow_count: int = 0
var stale_count: int = 0
var invalid_count: int = 0
var closed_refusals: int = 0
var shown_count: int = 0
var cancelled_count: int = 0
var discarded_run_count: int = 0
var released_permanent_count: int = 0
var peak_size: int = 0


func _init(run_epoch: int = 0) -> void:
	epoch = run_epoch


static func is_valid_entry(entry: Dictionary) -> bool:
	var key: Variant = entry.get("key", "")
	var scope: Variant = entry.get("scope", &"")
	var kind: Variant = entry.get("kind", &"")
	if not (key is String) or String(key).is_empty() or String(key).length() > MAX_KEY_LENGTH:
		return false
	if not (scope is StringName or scope is String) or not (kind is StringName or kind is String):
		return false
	var clean_scope := StringName(scope)
	var clean_kind := StringName(kind)
	if clean_scope != SCOPE_RUN and clean_scope != SCOPE_PERMANENT:
		return false
	if not KINDS.has(clean_kind):
		return false
	# A chest summary is always run-local; an unlock notice always permanent.
	return (clean_kind == KIND_CHEST) == (clean_scope == SCOPE_RUN)


func offer(entry: Dictionary) -> StringName:
	# Snapshot nested containers. Dictionary deep duplication retains Object
	# references (textures/definitions), while isolating mutable outcome data.
	if closed:
		closed_refusals += 1
		return OFFER_CLOSED
	if not is_valid_entry(entry):
		invalid_count += 1
		return OFFER_INVALID
	var scope := StringName(entry.get("scope", &""))
	if scope == SCOPE_RUN and int(entry.get("epoch", -1)) != epoch:
		stale_count += 1
		return OFFER_STALE
	var key := String(entry.get("key", ""))
	if has_key(key):
		duplicate_count += 1
		return OFFER_DUPLICATE
	if _entries.size() >= MAX_ENTRIES or count(scope) >= (MAX_RUN_ENTRIES if scope == SCOPE_RUN else MAX_PERMANENT_ENTRIES):
		overflow_count += 1
		return OFFER_OVERFLOW
	var copy := entry.duplicate(true)
	copy["scope"] = scope
	copy["kind"] = StringName(entry.get("kind", &""))
	copy["sequence"] = _sequence
	_sequence += 1
	if scope == SCOPE_RUN:
		# Run entries precede every permanent entry (see ORDER).
		var index := 0
		while index < _entries.size() and StringName(_entries[index].scope) == SCOPE_RUN:
			index += 1
		_entries.insert(index, copy)
	else:
		_entries.append(copy)
	_remember(key)
	accepted_count += 1
	peak_size = maxi(peak_size, _entries.size())
	return OFFER_ACCEPTED


func has_key(key: String) -> bool:
	if _key_ring.has(key):
		return true
	for entry in _entries:
		if String(entry.key) == key:
			return true
	return false


func complete(key: String, data: Dictionary) -> bool:
	# Fills a pending run entry with its actual outcome (see PENDING RUN
	# ENTRIES). Only the first completion counts.
	for entry in _entries:
		if String(entry.key) == key:
			if not bool(entry.get("pending", false)):
				return false
			var completion_data := data.duplicate(true)
			for field: Variant in completion_data:
				if IDENTITY_FIELDS.has(String(field)):
					continue
				entry[field] = completion_data[field]
			entry["pending"] = false
			return true
	return false


func cancel(key: String) -> bool:
	# Removes a still pending reservation (its flow request was refused).
	for index in range(_entries.size()):
		if String(_entries[index].key) == key and bool(_entries[index].get("pending", false)):
			_entries.remove_at(index)
			cancelled_count += 1
			return true
	return false


func current() -> Dictionary:
	# The head entry if it is ready to present, else {}.
	if _entries.is_empty() or bool(_entries[0].get("pending", false)):
		return {}
	return _entries[0].duplicate(true)


func has_ready() -> bool:
	return not current().is_empty()


func pop_current() -> Dictionary:
	# The shown head entry is finished (Continue).
	if not has_ready():
		return {}
	shown_count += 1
	return _entries.pop_front()


func drop_head_if_pending() -> bool:
	# Defensive: a reservation whose outcome never arrived is never shown.
	if not _entries.is_empty() and bool(_entries[0].get("pending", false)):
		_entries.pop_front()
		cancelled_count += 1
		return true
	return false


func drain_permanent() -> Array[Dictionary]:
	# Every unshown permanent entry, in order, removed from the queue (see
	# OWNERSHIP). Keys stay remembered, so they are never offered again here.
	var released: Array[Dictionary] = []
	var kept: Array[Dictionary] = []
	for entry in _entries:
		if StringName(entry.scope) == SCOPE_PERMANENT:
			released.append(entry)
		else:
			kept.append(entry)
	_entries = kept
	released_permanent_count += released.size()
	return released


func discard_run() -> int:
	# Drops every run-local summary (result, scene exit, epoch change).
	var kept: Array[Dictionary] = []
	var dropped := 0
	for entry in _entries:
		if StringName(entry.scope) == SCOPE_RUN:
			dropped += 1
		else:
			kept.append(entry)
	_entries = kept
	discarded_run_count += dropped
	return dropped


func advance_epoch() -> int:
	# A new run epoch: older run entries become stale and are dropped.
	epoch += 1
	return discard_run()


func close() -> void:
	# Terminal: nothing is accepted any more (result, teardown).
	closed = true


func count(scope: StringName = &"") -> int:
	if scope == &"":
		return _entries.size()
	var total := 0
	for entry in _entries:
		if StringName(entry.scope) == scope:
			total += 1
	return total


func size() -> int:
	return _entries.size()


func is_empty() -> bool:
	return _entries.is_empty()


func keys() -> PackedStringArray:
	var result := PackedStringArray()
	for entry in _entries:
		result.append(String(entry.key))
	return result


func remembered_keys() -> int:
	return _key_ring.size()


func snapshot() -> Dictionary:
	return {"epoch": epoch, "closed": closed, "keys": keys(), "size": _entries.size(),
		"run": count(SCOPE_RUN), "permanent": count(SCOPE_PERMANENT), "accepted": accepted_count,
		"duplicates": duplicate_count, "overflow": overflow_count, "stale": stale_count, "invalid": invalid_count,
		"closed_refusals": closed_refusals, "shown": shown_count, "cancelled": cancelled_count,
		"discarded_run": discarded_run_count, "released_permanent": released_permanent_count,
		"remembered": _key_ring.size(), "peak": peak_size}


func _remember(key: String) -> void:
	_key_ring.append(key)
	if _key_ring.size() > KEY_HISTORY:
		_key_ring.remove_at(0)
