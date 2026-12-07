class_name TimedEventModel
extends RefCounted

# ---------------------------------------------------------------------------
# TimedEventModel: the pure, run-owned STATE of the Timed Survival timeline.
# No nodes, physics, audio or HUD: TimedEventController (the node) asks it and
# reports facts back, so every rule here is testable headlessly.
#
# EVENT STATES (one explicit phase per authored event, never re-entered)
#   PENDING  -> WARNING -> ACTIVE -> DONE        normal life
#   PENDING  -> MISSED                           > late_grace overdue, or the
#                                                finale/victory closed it
#   WARNING/ACTIVE -> DONE                       finished or closed
# next_start(elapsed) returns at most ONE event per call (deterministic time
# order); the controller calls it once per PLAYING frame, so a long hitch or
# a closed modal never starts several events in one frame, and an event that
# is grossly late is MISSED instead of caught up.
#
# OBELISK HOLD (advance_hold)
# Charge grows only while the controller reports "inside" on a PLAYING frame
# (pause and every modal simply do not call it). Leaving the circle resets it
# to zero. Each call credits at most MAX_HOLD_STEP seconds, so one long frame
# can never complete the 12 s hold. Completion is reported ONCE.
#
# GUARDIAN COHORT LEDGER
#   slots      cohort_size required guardians, slot 0..n-1
#   members    instance id -> slot of the node currently filling that slot
#   kill       record_kill(id): ONLY the Arena's accepted kill pipeline calls
#              the controller for a genuine death; a slot is DEFEATED once
#   loss       record_loss(id): the node left WITHOUT that accepted kill
#              (deletion, cleanup, a refused kill): the slot is free again and
#              needs a replacement, bounded by replacements_left
#   cleared    every slot DEFEATED -> claim_reward() returns true ONCE
#   failed     a loss without replacement budget (or a spawn that never finds
#              a fair point) abandons the cohort: no reward, nothing blocks
#
# LIST TIMELINE (Survival15 package; TimedEventSchedule.is_list())
# The events come from the schedule's entries (unique ids, explicit kinds,
# repeated kinds allowed). next_start(elapsed, context) additionally obeys:
#   boss_busy / resume_at  a combat event due while a boss event runs waits
#                          (DEFERRED) until resume_at (boss end + delay); its
#                          late grace then counts from resume_at. An event
#                          that is already beyond its grace when first seen
#                          (a clock jump) is MISSED, never deferred.
#   next_boss              a combat event never starts within
#                          boss_guard_seconds of the next boss: MISSED
#                          (reason "boss_guard") instead of stacked unwarned
#   kind_busy              an event whose kind is still running (an earlier
#                          obelisk's cohort) waits within its grace, else
#                          MISSED (reason "kind_busy")
#   ANNOUNCE events ignore boss_busy and the guard (no combat).
# Every list-mode miss is appended to recent_missed (drained by the
# controller for its visible notice). The legacy three-event timeline
# ignores the context (exactly as shipped). reset_obelisk() starts a fresh
# hold/cohort ledger for the NEXT obelisk once the previous one is settled;
# claimed reward keys are remembered for the whole run (never paid twice).
# ---------------------------------------------------------------------------

enum Phase { PENDING, WARNING, ACTIVE, DONE, MISSED }
enum Cohort { NONE, SUMMONING, FIGHTING, CLEARED, FAILED }

const EVENT_RING := &"runner_ring"
const EVENT_OBELISK := &"cursed_obelisk"
const EVENT_VULTURES := &"vulture_wave"
const TIME_EPSILON := 0.000001
# Largest credit one frame may add to the hold charge (seconds).
const MAX_HOLD_STEP := 0.25
const MISS_LATE := &"late"
const MISS_BOSS_GUARD := &"boss_guard"
const MISS_KIND_BUSY := &"kind_busy"
const MISS_FINALE := &"finale"
const MISS_NO_ROOM := &"no_room"
const RECENT_MISSED_LIMIT := 16

var schedule: TimedEventSchedule
var finale_time: float = 300.0
# [{"id", "kind", "time", "close", "phase", "started_at", "deferred", "reason"}]
# sorted by time (3 legacy events or the list entries).
var events: Array[Dictionary] = []
var list_mode := false
# LIST TIMELINE: ids missed since the controller last drained them.
var recent_missed: Array[StringName] = []
var _claimed_keys: Dictionary = {}

var hold_charge: float = 0.0
var hold_complete := false
var hold_resets: int = 0

var cohort_state: Cohort = Cohort.NONE
var cohort_size: int = 0
var replacements_left: int = 0
var reward_claimed := false
# slot -> true once that slot's guardian was genuinely defeated.
var _defeated_slots: Dictionary = {}
# instance id -> slot of the live node filling it.
var _members: Dictionary = {}

# Diagnostics (validation; never read by gameplay).
var starts: int = 0
var missed: int = 0
var kills_credited: int = 0
var kills_ignored: int = 0
var losses: int = 0
var replacements_used: int = 0


func _init(source: TimedEventSchedule = null, finale_seconds: float = 300.0) -> void:
	schedule = (source if source != null else TimedEventSchedule.new()).sanitized()
	finale_time = maxf(1.0, finale_seconds if is_finite(finale_seconds) else 300.0)
	list_mode = schedule.is_list()
	var rows: Array = []
	if list_mode:
		for entry in schedule.entries:
			rows.append([entry.id, entry.time, int(entry.kind), entry.close_seconds])
	else:
		rows = [[EVENT_RING, schedule.ring_seconds, TimedEventEntry.Kind.RING, -1.0],
			[EVENT_OBELISK, schedule.obelisk_seconds, TimedEventEntry.Kind.OBELISK, -1.0],
			[EVENT_VULTURES, schedule.vulture_seconds, TimedEventEntry.Kind.VULTURES, -1.0]]
		rows.sort_custom(func(a: Array, b: Array) -> bool: return float(a[1]) < float(b[1]))
	for row: Array in rows:
		var phase := Phase.PENDING
		var reason := &""
		# An event at or after the finale never starts (no invented variant).
		if float(row[1]) + TIME_EPSILON >= finale_time:
			phase = Phase.MISSED
			reason = MISS_FINALE
			missed += 1
		events.append({"id": StringName(row[0]), "kind": int(row[2]), "time": float(row[1]), "close": float(row[3]),
			"phase": phase, "started_at": -1.0, "deferred": false, "reason": reason})


# ----------------------------------------------------------------- timeline --

func next_start(elapsed: float, context: Dictionary = {}) -> StringName:
	# The ONE event that may start now, or &"". Overdue events beyond the
	# grace window become MISSED (never caught up). LIST TIMELINE rules use
	# `context` (see the header); the legacy timeline ignores it.
	if not is_finite(elapsed):
		return &""
	if list_mode:
		return _next_list_start(elapsed, context)
	for event in events:
		if int(event.phase) != Phase.PENDING:
			continue
		if elapsed + TIME_EPSILON < float(event.time):
			return &""
		if elapsed > float(event.time) + schedule.late_grace_seconds:
			event.phase = Phase.MISSED
			missed += 1
			continue
		return StringName(event.id)
	return &""


func _next_list_start(elapsed: float, context: Dictionary) -> StringName:
	var busy := bool(context.get("boss_busy", false))
	var resume_at := float(context.get("resume_at", 0.0))
	var next_boss := float(context.get("next_boss", INF))
	var kind_busy: Dictionary = context.get("kind_busy", {})
	for event in events:
		if int(event.phase) != Phase.PENDING:
			continue
		var time := float(event.time)
		if elapsed + TIME_EPSILON < time:
			return &""
		var kind := int(event.kind)
		if kind == TimedEventEntry.Kind.ANNOUNCE:
			if elapsed > time + schedule.late_grace_seconds:
				_miss(event, MISS_LATE)
				continue
			return StringName(event.id)
		if not bool(event.deferred) and elapsed > time + schedule.late_grace_seconds:
			# Already stale BEFORE any deferral (a clock jump past its grace): it
			# is MISSED, never resurrected later as a catch-up start.
			_miss(event, MISS_LATE)
			continue
		if busy or elapsed + TIME_EPSILON < resume_at:
			# Deferred behind a boss event; never missed WHILE the boss runs.
			event.deferred = true
			continue
		var grace_origin := maxf(time, resume_at) if bool(event.deferred) else time
		var overdue := elapsed > grace_origin + schedule.late_grace_seconds
		if kind_busy.has(kind):
			# An earlier event of the same kind still runs: wait within grace.
			if overdue:
				_miss(event, MISS_KIND_BUSY)
			continue
		if overdue:
			_miss(event, MISS_LATE)
			continue
		if is_finite(next_boss) and elapsed + schedule.boss_guard_seconds + TIME_EPSILON >= next_boss:
			_miss(event, MISS_BOSS_GUARD)
			continue
		return StringName(event.id)
	return &""


func _miss(event: Dictionary, reason: StringName) -> void:
	event.phase = Phase.MISSED
	event.reason = reason
	missed += 1
	if list_mode and recent_missed.size() < RECENT_MISSED_LIMIT:
		recent_missed.append(StringName(event.id))


func mark_missed(id: StringName, reason: StringName) -> bool:
	# A PENDING event the controller cannot start (a ring without a full
	# reservation after its bounded wait): MISSED, visibly (list mode).
	var event := _event(id)
	if event.is_empty() or int(event.phase) != Phase.PENDING:
		return false
	_miss(event, reason)
	return true


func drain_missed() -> Array[StringName]:
	var result: Array[StringName] = []
	for id in recent_missed:
		result.append(id)
	recent_missed.clear()
	return result


func kind_of(id: StringName) -> int:
	var event := _event(id)
	return int(event.kind) if not event.is_empty() else -1


func close_time_of(id: StringName) -> float:
	var event := _event(id)
	return float(event.close) if not event.is_empty() else -1.0


func reason_of(id: StringName) -> StringName:
	var event := _event(id)
	return StringName(event.reason) if not event.is_empty() else &""


func event_ids() -> Array[StringName]:
	var result: Array[StringName] = []
	for event in events:
		result.append(StringName(event.id))
	return result


func mark_started(id: StringName, elapsed: float) -> bool:
	var event := _event(id)
	if event.is_empty() or int(event.phase) != Phase.PENDING:
		return false
	event.phase = Phase.WARNING
	event.started_at = elapsed
	starts += 1
	return true


func set_phase(id: StringName, phase: Phase) -> bool:
	# Forward-only (DONE/MISSED are terminal).
	var event := _event(id)
	if event.is_empty():
		return false
	var current := int(event.phase)
	if current == Phase.DONE or current == Phase.MISSED or phase <= current:
		return false
	event.phase = phase
	return true


func phase_of(id: StringName) -> Phase:
	var event := _event(id)
	return int(event.phase) as Phase if not event.is_empty() else Phase.MISSED


func close_pending() -> int:
	# The finale (or the victory) closes every event that has not started.
	var closed := 0
	for event in events:
		if int(event.phase) == Phase.PENDING:
			event.phase = Phase.MISSED
			event.reason = MISS_FINALE
			missed += 1
			closed += 1
	return closed


func time_of(id: StringName) -> float:
	var event := _event(id)
	return float(event.time) if not event.is_empty() else INF


# ------------------------------------------------------------- obelisk hold --

func advance_hold(inside: bool, step: float) -> bool:
	# See OBELISK HOLD. Returns true exactly once, on completion.
	if hold_complete or not is_finite(step) or step <= 0.0:
		return false
	if not inside:
		if hold_charge > 0.0:
			hold_resets += 1
		hold_charge = 0.0
		return false
	hold_charge = minf(schedule.obelisk_hold_seconds, hold_charge + minf(step, MAX_HOLD_STEP))
	if hold_charge + TIME_EPSILON >= schedule.obelisk_hold_seconds:
		hold_charge = schedule.obelisk_hold_seconds
		hold_complete = true
		return true
	return false


func hold_ratio() -> float:
	return clampf(hold_charge / maxf(schedule.obelisk_hold_seconds, 0.001), 0.0, 1.0)


# ------------------------------------------------------------------- cohort --

func begin_cohort(size: int) -> bool:
	if cohort_state != Cohort.NONE or size <= 0:
		return false
	cohort_size = size
	replacements_left = schedule.obelisk_replacements
	cohort_state = Cohort.SUMMONING
	return true


func open_slots() -> Array[int]:
	# Slots that are neither defeated nor filled by a live member (ascending).
	var result: Array[int] = []
	if cohort_state != Cohort.SUMMONING and cohort_state != Cohort.FIGHTING:
		return result
	var filled := {}
	for id: int in _members:
		filled[int(_members[id])] = true
	for slot in range(cohort_size):
		if not _defeated_slots.has(slot) and not filled.has(slot):
			result.append(slot)
	return result


func register_member(slot: int, instance_id: int) -> bool:
	if not open_slots().has(slot) or instance_id == 0 or _members.has(instance_id):
		return false
	_members[instance_id] = slot
	if open_slots().is_empty():
		cohort_state = Cohort.FIGHTING
	return true


func is_member(instance_id: int) -> bool:
	return _members.has(instance_id)


func record_kill(instance_id: int) -> bool:
	# A GENUINE accepted death of a live member. Anything else is ignored.
	if not _members.has(instance_id) or (cohort_state != Cohort.FIGHTING and cohort_state != Cohort.SUMMONING):
		kills_ignored += 1
		return false
	var slot := int(_members[instance_id])
	_members.erase(instance_id)
	_defeated_slots[slot] = true
	kills_credited += 1
	if _defeated_slots.size() >= cohort_size:
		cohort_state = Cohort.CLEARED
	return true


func record_loss(instance_id: int) -> bool:
	# The member left without an accepted kill. Returns true when its slot
	# may be refilled (replacement budget left); false abandons the cohort.
	if not _members.has(instance_id):
		return false
	_members.erase(instance_id)
	losses += 1
	if cohort_state != Cohort.SUMMONING and cohort_state != Cohort.FIGHTING:
		return false
	if replacements_left <= 0:
		fail_cohort()
		return false
	replacements_left -= 1
	replacements_used += 1
	cohort_state = Cohort.SUMMONING
	return true


func fail_cohort() -> void:
	if cohort_state == Cohort.CLEARED or cohort_state == Cohort.NONE:
		return
	cohort_state = Cohort.FAILED
	_members.clear()


func cancel_cohort() -> void:
	# The victory/result closes a cohort that is still fighting: no reward.
	if cohort_state == Cohort.SUMMONING or cohort_state == Cohort.FIGHTING:
		cohort_state = Cohort.FAILED
		_members.clear()


func claim_reward(key: String = "") -> bool:
	# THE once-only reward boundary of the obelisk. LIST TIMELINE: the key is
	# remembered for the whole run, so a reset ledger can never re-pay it.
	if cohort_state != Cohort.CLEARED or reward_claimed:
		return false
	if not key.is_empty():
		if _claimed_keys.has(key):
			return false
		_claimed_keys[key] = true
	reward_claimed = true
	return true


func is_cohort_live() -> bool:
	return cohort_state == Cohort.SUMMONING or cohort_state == Cohort.FIGHTING


func reset_obelisk() -> bool:
	# LIST TIMELINE: a fresh hold/cohort ledger for the next obelisk. Refused
	# while a cohort is still alive (never abandons an accepted fight).
	if is_cohort_live():
		return false
	hold_charge = 0.0
	hold_complete = false
	cohort_state = Cohort.NONE
	cohort_size = 0
	replacements_left = 0
	reward_claimed = false
	_defeated_slots.clear()
	_members.clear()
	return true


func defeated_count() -> int:
	return _defeated_slots.size()


func live_member_ids() -> Array[int]:
	var result: Array[int] = []
	for id: int in _members:
		result.append(id)
	return result


func snapshot() -> Dictionary:
	var rows: Array = []
	for event in events:
		rows.append({"id": event.id, "time": event.time, "phase": Phase.keys()[int(event.phase)],
			"started_at": event.started_at, "kind": TimedEventEntry.Kind.keys()[int(event.kind)],
			"deferred": event.deferred, "reason": event.reason})
	return {"events": rows, "finale_time": finale_time, "hold_charge": hold_charge,
		"hold_complete": hold_complete, "hold_resets": hold_resets,
		"cohort": Cohort.keys()[cohort_state], "cohort_size": cohort_size, "defeated": _defeated_slots.size(),
		"members": _members.size(), "replacements_left": replacements_left, "reward_claimed": reward_claimed,
		"starts": starts, "missed": missed, "kills_credited": kills_credited, "kills_ignored": kills_ignored,
		"losses": losses, "replacements_used": replacements_used, "list_mode": list_mode,
		"claimed_keys": _claimed_keys.keys()}


func _event(id: StringName) -> Dictionary:
	for event in events:
		if StringName(event.id) == id:
			return event
	return {}
