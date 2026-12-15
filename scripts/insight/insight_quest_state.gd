class_name InsightQuestState
extends RefCounted

# ---------------------------------------------------------------------------
# InsightQuestState: the pure, run-owned state of the connected Insight
# exploration quest. Owned by RunState.insight (InsightState.quest), so a new
# run (Restart/Title) starts fresh and area travel keeps it. No nodes, no
# physics, no audio: the InsightDiscoveryField does every world query and
# hands the results here; DiscoveryController pays rewards.
#
# STATIONS (strict sequence, SURFACE only)
#   trace_1 -> trace_2 -> trace_3      LOST TRACKS   (Insight 1)
#   memory_cache                       MEMORY CACHE  (Insight 2 + all traces)
#   echo_shrine                        ECHO SHRINE   (Insight 3 + cache)
#   thirsting_saint (Mirrored Oasis)   revealed once the shrine is complete
#                                      (Insight 3); its summon stays the
#                                      existing voluntary discovery claim
# A station is COMPLETED only by its genuine claim (complete_station). Rank
# order does not matter: rank 3 early still walks the sequence; quest progress
# made before a rank arrives is kept and continues when it does.
#
# DIRECTIONAL TRAIL (one SEGMENT per follow-up station)
#   Completing station N opens the segment to station N+1 in state HEADING.
#   The field searches a safe heading (bounded probes per frame) and freezes
#   it with freeze_heading(heading, waypoint): WALKING. The waypoint is fixed
#   (previous station + heading x rules.waypoint_distance()); it is never
#   re-rolled around the player's later position.
#   PROGRESS (`best`, metres) only grows by distance actually WALKED along
#   the frozen heading, and never beyond the player's current NET position
#   along the trail (measured from the previous station):
#     best = max(best, min(along, best + max(0, step . heading)))
#   for a sample that
#     - is continuous with the previous sample (moved <= max_speed x delta
#       + jump_margin; teleports, repositions, travel arrivals and the first
#       sample after mark_discontinuity() are DISCONTINUITIES and add 0), and
#     - lies inside the corridor (|sideways offset| <= lateral_limit(along)).
#   Consequences: waiting and standing ahead of the trace add 0 (no step);
#   back-and-forth and circling are capped by the farthest NET point really
#   reached (the min with `along`); a teleport adds 0 and walking on from
#   there adds only the metres walked; walking off sideways out of the
#   corridor adds 0. Rank-ups add nothing. `best` is never reduced (a detour
#   or a Cistern trip keeps it).
#   best >= rules.segment_distance -> ARRIVED: the next station may be placed
#   near the frozen waypoint as soon as its rank gate is met (and, for the
#   cache and the shrine, its timer accepted; see TIMING).
#
# TIMING (run-local EncounterTimers driven by the rules' immutable
# EncounterTimingPolicies; the shared resources hold no run state)
#   The Insight clock counts ACTIVE seconds only: advance_timing() is called
#   by DiscoveryController on PLAYING frames on the surface. Menus, pause,
#   area travel and time below ground never advance it.
#   station          armed at                       policy (shipped)
#   trace_1          the run start                  odds: 120 s earliest, a
#                                                   roll per 30 eligible s,
#                                                   30 % +15 points per
#                                                   failure, guaranteed 240 s
#   memory_cache     genuine trace_3 completion     due 45 s later
#   echo_shrine      genuine Memory Cache claim     due 60 s later
#   thirsting_saint  genuine Echo Shrine claim      due 90 s later
#   ELIGIBLE (this model's existing gates): the station is next in the strict
#   sequence, unplaced, its rank is met and, after trace_1, its walked
#   segment ARRIVED (the directional travel stays a prerequisite). BLOCKED:
#   the caller's run-level interaction blocker (a boss event, a trial) is
#   non-empty. Ineligible or blocked time never rolls and never queues a
#   missed roll; a late eligibility rolls once, then waits a full interval.
#   An ACCEPTED (pending) chance survives later blockers, travel and failed
#   placement attempts and is consumed only by the genuine record_placement.
#   needs_placement() is false while a timed station is not pending or the
#   last tick was blocked. RNG: each timer has its own stream, seeded from the
#   field's area seed and the station; no other stream is read or advanced.
#   Timers never create, reserve or pay a reward.
#
# REWARD LEDGER (exact once per run)
#   lost_tracks   reserved when trace_3 is completed  (traces fraction)
#   memory_cache  reserved when the cache is claimed  (cache fraction)
#   echo_shrine   reserved when the shrine is claimed (shrine fraction)
#   xp = max(1, ceili(full requirement of the CURRENT level x fraction)),
#   frozen at the completion; never recomputed. A reward is RESERVED before
#   any physical spawn and marked paid only once the collectible Shard bundle
#   exists (mark_paid with the shard record id); a reserved-but-unpaid reward
#   is retried, never re-reserved, never duplicated.
#
# SNAPSHOT: plain data (version 1), sanitized on restore. The transient
# sample baseline is not persisted: a restore always starts with a
# discontinuity. The optional "timing" block holds the Insight clock and
# every armed timer; data without it re-arms each due timer from zero (a
# full wait, never an instant station). Legacy InsightState (version 1)
# ledgers are adapted by adapt_legacy_ledger(): see that function.
# ---------------------------------------------------------------------------

signal milestone_changed

const SNAPSHOT_VERSION := 1
const AREA := &"surface"
const STATION_TRACE_1 := &"trace_1"
const STATION_TRACE_2 := &"trace_2"
const STATION_TRACE_3 := &"trace_3"
const STATION_CACHE := &"memory_cache"
const STATION_SHRINE := &"echo_shrine"
const STATION_MIRROR := &"thirsting_saint"
const SEQUENCE: Array[StringName] = [STATION_TRACE_1, STATION_TRACE_2, STATION_TRACE_3, STATION_CACHE, STATION_SHRINE]
const REQUIRED_RANK := {
	STATION_TRACE_1: 1, STATION_TRACE_2: 1, STATION_TRACE_3: 1,
	STATION_CACHE: 2, STATION_SHRINE: 3, STATION_MIRROR: 3,
}
const REWARD_TRACKS := &"lost_tracks"
const REWARD_CACHE := &"memory_cache"
const REWARD_SHRINE := &"echo_shrine"
const REWARD_IDS: Array[StringName] = [REWARD_TRACKS, REWARD_CACHE, REWARD_SHRINE]
# Time-gated stations (see TIMING) and the completed station arming each.
const TIMED_STATIONS: Array[StringName] = [STATION_TRACE_1, STATION_CACHE, STATION_SHRINE, STATION_MIRROR]
const TIMING_ANCHOR := {STATION_CACHE: STATION_TRACE_3, STATION_SHRINE: STATION_CACHE, STATION_MIRROR: STATION_SHRINE}

enum Segment { NONE, HEADING, WALKING, ARRIVED }

var rules: InsightQuestRules = InsightQuestRules.new().sanitized()
var _completed: Dictionary = {}
var _placements: Dictionary = {}
# {"to", "from" (Vector2), "heading" (Vector2), "waypoint" (Vector3),
#  "state" (Segment), "best" (float)}; {} = no open segment.
var _segment: Dictionary = {}
var _rewards: Dictionary = {}
# Transient sample baseline (never persisted).
var _last := Vector2.ZERO
var _has_last := false
var _broken := true
# TIMING: active Insight seconds, station -> EncounterTimer (armed stations
# only), the seed base of their RNG streams and the last tick's blocker.
var _clock := 0.0
var _timers: Dictionary = {}
var _timing_seed := 0
var _timing_hold := false

# Diagnostics (tests and the debug inspector; never read by gameplay).
var discontinuities: int = 0
var corridor_rejections: int = 0
var frontier_rejections: int = 0
var completions: int = 0
var completion_refusals: int = 0
var legacy_adapted := false
var held_ticks: int = 0


func _init() -> void:
	_arm_timer(STATION_TRACE_1)


func configure(source: InsightQuestRules) -> void:
	rules = (source if source != null else InsightQuestRules.new()).sanitized()
	_refresh_timers()


func configure_timing_seed(seed_value: int) -> void:
	# The run's area seed (DiscoveryController, the same value the field's
	# placement RNG uses). Applies to timers that have not ticked yet.
	_timing_seed = seed_value
	_refresh_timers()


# ----------------------------------------------------------------- queries --

static func required_rank(station: StringName) -> int:
	return int(REQUIRED_RANK.get(station, 99))


static func reward_id_for(station: StringName) -> StringName:
	match station:
		STATION_TRACE_3:
			return REWARD_TRACKS
		STATION_CACHE:
			return REWARD_CACHE
		STATION_SHRINE:
			return REWARD_SHRINE
	return &""


static func is_station(station: StringName) -> bool:
	return SEQUENCE.has(station) or station == STATION_MIRROR


func reward_fraction(station: StringName) -> float:
	match station:
		STATION_TRACE_3:
			return rules.traces_reward_fraction
		STATION_CACHE:
			return rules.cache_reward_fraction
		STATION_SHRINE:
			return rules.shrine_reward_fraction
	return 0.0


static func frozen_xp(full_requirement: int, fraction: float) -> int:
	# The documented rounding: ceil(full requirement x fraction), >= 1. The
	# same convention the previous Memory Cache used (ceili of a fraction of
	# the bar), now of the FULL requirement of the current level.
	if fraction <= 0.0 or not is_finite(fraction):
		return 0
	return maxi(1, ceili(float(maxi(1, full_requirement)) * fraction))


func is_completed(station: StringName) -> bool:
	return _completed.has(station)


func completed_count() -> int:
	return _completed.size()


func traces_completed() -> int:
	var count := 0
	for station in [STATION_TRACE_1, STATION_TRACE_2, STATION_TRACE_3]:
		if _completed.has(station):
			count += 1
	return count


func next_station() -> StringName:
	# The next station of the strict sequence (&"" once the shrine is done).
	for station in SEQUENCE:
		if not _completed.has(station):
			return station
	return &""


func mirror_revealed() -> bool:
	return _completed.has(STATION_SHRINE)


func get_placement(station: StringName) -> Variant:
	return _placements.get(station, null)


func has_placement(station: StringName) -> bool:
	return _placements.has(station)


func placements() -> Dictionary:
	return _placements.duplicate()


func segment() -> Dictionary:
	# A copy (Vector values are immutable) for the field/HUD.
	return _segment.duplicate()


func segment_state() -> int:
	return int(_segment.get("state", Segment.NONE))


func segment_progress() -> float:
	return float(_segment.get("best", 0.0))


func segment_remaining() -> float:
	return maxf(0.0, rules.segment_distance - segment_progress())


func needs_placement(station: StringName, rank: int) -> bool:
	# The field asks: should `station` be placed (revealed) now? Eligible
	# (sequence, rank, walked segment) AND its timer accepted (see TIMING).
	return is_placement_eligible(station, rank) and timing_allows(station)


func timing_allows(station: StringName) -> bool:
	# Ungated stations (trace_2, trace_3) always; a timed one only while its
	# timer is PENDING and the last tick was not blocked.
	if not TIMED_STATIONS.has(station):
		return true
	var timer: EncounterTimer = _timers.get(station, null)
	return timer != null and timer.is_pending() and not _timing_hold


func is_placement_eligible(station: StringName, rank: int) -> bool:
	# The existing gates without timing: what the timers call ELIGIBLE.
	if station == &"" or _placements.has(station) or rank < required_rank(station):
		return false
	if station == STATION_MIRROR:
		return mirror_revealed()
	if station != next_station():
		return false
	if station == STATION_TRACE_1:
		return true
	return StringName(_segment.get("to", &"")) == station and segment_state() == Segment.ARRIVED


func is_available(station: StringName, rank: int) -> bool:
	# A placed station whose gates are met (the field shows it and the model
	# may offer it). Completed stations are never available again; the
	# mirror's own one-time summon is recorded in the discovery ledger.
	if not _placements.has(station) or rank < required_rank(station):
		return false
	if station == STATION_MIRROR:
		return mirror_revealed()
	return station == next_station()


func is_visible_station(station: StringName, rank: int) -> bool:
	# Visual presence: the next station, plus completed traces (their
	# footprints keep pointing the way). Never a later station.
	if not _placements.has(station) or rank < required_rank(station):
		return false
	if station == STATION_MIRROR:
		return mirror_revealed()
	if _completed.has(station):
		return station == STATION_TRACE_1 or station == STATION_TRACE_2 or station == STATION_TRACE_3
	return station == next_station()


# -------------------------------------------------------------- placement --

func record_placement(station: StringName, point: Vector3, rank: int) -> bool:
	# Frozen once. Refused unless the station is due now (see needs_placement).
	# The genuine placement is the ONE consumption of a timed station's
	# accepted chance.
	if not point.is_finite() or not needs_placement(station, rank):
		return false
	var timer: EncounterTimer = _timers.get(station, null)
	if timer != null and not timer.consume():
		return false
	_placements[station] = point
	milestone_changed.emit()
	return true


# ------------------------------------------------------------------ timing --

func advance_timing(delta: float, rank: int, block_reason: String = "") -> void:
	# One ACTIVE Insight frame (DiscoveryController: PLAYING, surface). Every
	# armed, waiting timer ticks once with this model's eligibility and the
	# caller's run-level blocker. Never places, completes or pays anything.
	var step := delta if is_finite(delta) and delta > 0.0 else 0.0
	_clock += step
	_timing_hold = not block_reason.is_empty()
	if _timing_hold:
		held_ticks += 1
	for station in TIMED_STATIONS:
		var timer: EncounterTimer = _timers.get(station, null)
		if timer != null and timer.is_waiting():
			timer.tick(step, is_placement_eligible(station, rank), _timing_hold)


func timing_clock() -> float:
	return _clock


func is_timing_held() -> bool:
	return _timing_hold


func is_timing_armed(station: StringName) -> bool:
	return _timers.has(station)


func is_timing_pending(station: StringName) -> bool:
	var timer: EncounterTimer = _timers.get(station, null)
	return timer != null and timer.is_pending()


func timing_wait(station: StringName) -> float:
	# Active seconds until `station`'s acceptance no longer depends on luck
	# (its guarantee or due time); 0 when ungated, unarmed, pending or placed.
	var timer: EncounterTimer = _timers.get(station, null)
	return timer.seconds_until_certain() if timer != null else 0.0


func timer_snapshot(station: StringName) -> Dictionary:
	# A plain copy for tests and inspectors ({} when not armed).
	var timer: EncounterTimer = _timers.get(station, null)
	return timer.snapshot() if timer != null else {}


func _timer_seed(station: StringName) -> int:
	return hash([_timing_seed, "insight_timing", String(station)])


func _arm_timer(station: StringName) -> EncounterTimer:
	# Arms once; an existing timer (and its accepted chance) is never replaced.
	if _timers.has(station):
		return _timers[station]
	var timer := EncounterTimer.new(rules.timing_for(station), _timer_seed(station))
	_timers[station] = timer
	return timer


func _refresh_timers() -> void:
	# New rules/seed reach only timers that have not ticked (setup refuses).
	for station: StringName in _timers:
		(_timers[station] as EncounterTimer).setup(rules.timing_for(station), _timer_seed(station))


func _is_timer_due_to_arm(station: StringName) -> bool:
	if station == STATION_TRACE_1:
		return true
	return TIMING_ANCHOR.has(station) and _completed.has(TIMING_ANCHOR[station])


func _rebuild_timers(saved: Dictionary) -> void:
	# After a restore/adaptation: every station whose prerequisite is done
	# gets a timer; an existing station consumes it; saved timer data is
	# restored (an accepted chance whose station was lost is kept PENDING so
	# it is placed again, never re-rolled); missing data waits from zero.
	_timers = {}
	_timing_hold = false
	for station in TIMED_STATIONS:
		if not _is_timer_due_to_arm(station):
			continue
		var timer := _arm_timer(station)
		if _placements.has(station) or _completed.has(station):
			timer.mark_consumed()
			continue
		var raw: Variant = saved.get(String(station), null)
		if raw is Dictionary:
			var data: Dictionary = (raw as Dictionary).duplicate()
			var raw_status: Variant = data.get("status", EncounterTimer.Status.WAITING)
			if (raw_status is int or raw_status is float) and is_finite(float(raw_status)) \
					and int(raw_status) == EncounterTimer.Status.CONSUMED:
				data["status"] = EncounterTimer.Status.PENDING
			timer.restore_snapshot(data)


func freeze_heading(heading: Vector2, waypoint: Vector3) -> bool:
	if segment_state() != Segment.HEADING or not heading.is_finite() or heading.length_squared() < 0.0001 \
			or not waypoint.is_finite():
		return false
	_segment["heading"] = heading.normalized()
	_segment["waypoint"] = waypoint
	_segment["state"] = Segment.WALKING
	_segment["best"] = 0.0
	# The walk starts from a fresh baseline: nothing before it counts.
	_broken = true
	milestone_changed.emit()
	return true


# --------------------------------------------------------------- progress --

func mark_discontinuity() -> void:
	# Travel, area change, debug teleport, spawn reposition: the NEXT sample
	# is a new baseline and never adds progress.
	_broken = true


func sample(position: Vector3, delta: float) -> bool:
	# One PLAYING surface frame. Returns true when the segment just ARRIVED.
	if not position.is_finite():
		_broken = true
		return false
	var point := Vector2(position.x, position.z)
	var step_limit := rules.max_speed * clampf(delta if is_finite(delta) else 0.0, 0.0, 1.0) + rules.jump_margin
	var previous := _last
	var continuous := _has_last and not _broken and point.distance_to(previous) <= step_limit
	_last = point
	_has_last = true
	_broken = false
	if segment_state() != Segment.WALKING:
		return false
	if not continuous:
		discontinuities += 1
		return false
	var heading: Vector2 = _segment.get("heading", Vector2.RIGHT)
	var forward := (point - previous).dot(heading)
	if forward <= 0.0:
		return false
	var from: Vector2 = _segment.get("from", Vector2.ZERO)
	var relative := point - from
	var along := relative.dot(heading)
	var best := float(_segment.get("best", 0.0))
	if along <= best:
		# Re-walking ground already credited (after backtracking).
		frontier_rejections += 1
		return false
	var lateral := absf(relative.x * heading.y - relative.y * heading.x)
	if lateral > rules.lateral_limit(along):
		corridor_rejections += 1
		return false
	best = minf(minf(along, best + forward), rules.waypoint_distance())
	_segment["best"] = best
	if best >= rules.segment_distance:
		_segment["state"] = Segment.ARRIVED
		milestone_changed.emit()
		return true
	return false


# ------------------------------------------------------------- completion --

func can_complete(station: StringName, rank: int) -> bool:
	return SEQUENCE.has(station) and is_available(station, rank)


func complete_station(station: StringName, rank: int, full_requirement: int) -> Dictionary:
	# The genuine claim of a station (validated by the caller's token,
	# proximity and ledger first). Returns {"ok", "reward", "xp"}; a refused
	# call changes nothing.
	if not can_complete(station, rank):
		completion_refusals += 1
		return {"ok": false}
	_completed[station] = true
	completions += 1
	# TIMING: the genuine completion arms the next timed station's timer
	# (from zero, at this moment of the Insight clock).
	for timed: StringName in TIMING_ANCHOR:
		if TIMING_ANCHOR[timed] == station:
			_arm_timer(timed)
	var reward := reward_id_for(station)
	var xp := 0
	if reward != &"" and not _rewards.has(reward):
		xp = frozen_xp(full_requirement, reward_fraction(station))
		_rewards[reward] = {"xp": xp, "paid": false, "record": 0, "point": _placements.get(station, Vector3.ZERO)}
	# Open the segment towards the next station (its heading is searched by
	# the field). The shrine opens no segment: the mirror is revealed beside it.
	var index := SEQUENCE.find(station)
	if index >= 0 and index + 1 < SEQUENCE.size():
		var origin: Vector3 = _placements.get(station, Vector3.ZERO)
		_segment = {"to": SEQUENCE[index + 1], "from": Vector2(origin.x, origin.z), "heading": Vector2.ZERO,
			"waypoint": origin, "state": Segment.HEADING, "best": 0.0}
	else:
		_segment = {}
	milestone_changed.emit()
	return {"ok": true, "reward": reward, "xp": xp}


# ----------------------------------------------------------------- rewards --

func owed_rewards() -> Array[StringName]:
	var ids: Array[StringName] = []
	for id in REWARD_IDS:
		if _rewards.has(id) and not bool((_rewards[id] as Dictionary).get("paid", false)):
			ids.append(id)
	return ids


func get_reward(id: StringName) -> Dictionary:
	return (_rewards.get(id, {}) as Dictionary).duplicate()


func mark_paid(id: StringName, record: int) -> bool:
	# Exactly once: an unknown, already paid or record-less payout is refused.
	if not _rewards.has(id) or record <= 0:
		return false
	var entry: Dictionary = _rewards[id]
	if bool(entry.get("paid", false)):
		return false
	entry["paid"] = true
	entry["record"] = record
	milestone_changed.emit()
	return true


# ---------------------------------------------------------------- snapshot --

func to_snapshot() -> Dictionary:
	var done: Array = []
	for station in SEQUENCE:
		if _completed.has(station):
			done.append(String(station))
	var placed := {}
	for station: StringName in _placements:
		var point: Vector3 = _placements[station]
		placed[String(station)] = [point.x, point.y, point.z]
	var rewards := {}
	for id: StringName in _rewards:
		var entry: Dictionary = _rewards[id]
		var point: Vector3 = entry.get("point", Vector3.ZERO)
		rewards[String(id)] = {"xp": int(entry.xp), "paid": bool(entry.paid), "record": int(entry.record),
			"point": [point.x, point.y, point.z]}
	var segment_data := {}
	if not _segment.is_empty():
		var from: Vector2 = _segment.get("from", Vector2.ZERO)
		var heading: Vector2 = _segment.get("heading", Vector2.ZERO)
		var waypoint: Vector3 = _segment.get("waypoint", Vector3.ZERO)
		segment_data = {"to": String(_segment.get("to", &"")), "from": [from.x, from.y],
			"heading": [heading.x, heading.y], "waypoint": [waypoint.x, waypoint.y, waypoint.z],
			"state": int(_segment.get("state", Segment.NONE)), "best": float(_segment.get("best", 0.0))}
	var timers := {}
	for station: StringName in _timers:
		timers[String(station)] = (_timers[station] as EncounterTimer).to_snapshot()
	return {"version": SNAPSHOT_VERSION, "completed": done, "placements": placed, "segment": segment_data,
		"rewards": rewards, "legacy": legacy_adapted, "timing": {"clock": _clock, "timers": timers}}


func restore_snapshot(data: Dictionary) -> bool:
	# Sanitized restore; an unsupported version changes nothing.
	if data.get("version", -1) != SNAPSHOT_VERSION:
		return false
	var done := {}
	var raw_done: Variant = data.get("completed", [])
	if raw_done is Array:
		# Strict sequence: only a PREFIX of SEQUENCE is accepted.
		for station in SEQUENCE:
			if (raw_done as Array).has(String(station)) or (raw_done as Array).has(station):
				done[station] = true
			else:
				break
	var placed := {}
	var raw_placed: Variant = data.get("placements", {})
	if raw_placed is Dictionary:
		for key: Variant in raw_placed:
			var station := StringName(str(key))
			var point: Variant = _vector3(raw_placed[key])
			if is_station(station) and point is Vector3:
				placed[station] = point
	var rewards := {}
	var raw_rewards: Variant = data.get("rewards", {})
	if raw_rewards is Dictionary:
		for key: Variant in raw_rewards:
			var id := StringName(str(key))
			var entry: Variant = raw_rewards[key]
			if not REWARD_IDS.has(id) or not (entry is Dictionary):
				continue
			# A reward exists only for a completed station.
			var owner := STATION_TRACE_3 if id == REWARD_TRACKS else id
			if not done.has(owner):
				continue
			var xp: Variant = (entry as Dictionary).get("xp", 0)
			if not (xp is int or xp is float) or not is_finite(float(xp)) or int(xp) < 1:
				continue
			var point: Variant = _vector3((entry as Dictionary).get("point", null))
			rewards[id] = {"xp": int(xp), "paid": (entry as Dictionary).get("paid", false) == true,
				"record": maxi(0, int((entry as Dictionary).get("record", 0))),
				"point": point if point is Vector3 else Vector3.ZERO}
	var restored_segment := {}
	var raw_segment: Variant = data.get("segment", {})
	var expected := &""
	for station in SEQUENCE:
		if not done.has(station):
			expected = station
			break
	if raw_segment is Dictionary and not (raw_segment as Dictionary).is_empty() and expected != &"" \
			and expected != STATION_TRACE_1:
		var segment_data: Dictionary = raw_segment
		var from: Variant = _vector2(segment_data.get("from", null))
		var heading: Variant = _vector2(segment_data.get("heading", null))
		var waypoint: Variant = _vector3(segment_data.get("waypoint", null))
		var raw_state: Variant = segment_data.get("state", null)
		var state: int = Segment.HEADING
		if (raw_state is int or raw_state is float) and is_finite(float(raw_state)):
			state = int(raw_state)
		if StringName(str(segment_data.get("to", ""))) == expected and from is Vector2 and waypoint is Vector3:
			state = clampi(state, Segment.HEADING, Segment.ARRIVED)
			var clean_heading := Vector2.ZERO
			if heading is Vector2 and (heading as Vector2).length_squared() > 0.0001:
				clean_heading = (heading as Vector2).normalized()
			elif state != Segment.HEADING:
				state = Segment.HEADING
			var best: Variant = segment_data.get("best", 0.0)
			var clean_best := clampf(float(best), 0.0, rules.waypoint_distance()) \
				if (best is float or best is int) and is_finite(float(best)) else 0.0
			if state == Segment.HEADING:
				clean_best = 0.0
			elif state == Segment.WALKING and clean_best >= rules.segment_distance:
				state = Segment.ARRIVED
			elif state == Segment.ARRIVED and clean_best < rules.segment_distance:
				state = Segment.WALKING
			restored_segment = {"to": expected, "from": from, "heading": clean_heading, "waypoint": waypoint,
				"state": state, "best": clean_best}
	# A completed station (other than the shrine) always has an open segment
	# towards the next one; rebuild a HEADING segment if the data lost it.
	if restored_segment.is_empty() and expected != &"" and expected != STATION_TRACE_1:
		var previous := SEQUENCE[SEQUENCE.find(expected) - 1]
		var origin: Variant = placed.get(previous, null)
		if origin is Vector3:
			restored_segment = {"to": expected, "from": Vector2((origin as Vector3).x, (origin as Vector3).z),
				"heading": Vector2.ZERO, "waypoint": origin, "state": Segment.HEADING, "best": 0.0}
	var clock := 0.0
	var saved_timers := {}
	var raw_timing: Variant = data.get("timing", {})
	if raw_timing is Dictionary:
		var raw_clock: Variant = (raw_timing as Dictionary).get("clock", 0.0)
		if (raw_clock is float or raw_clock is int) and is_finite(float(raw_clock)):
			clock = clampf(float(raw_clock), 0.0, EncounterTimingPolicy.MAX_SECONDS * 4.0)
		var raw_timers: Variant = (raw_timing as Dictionary).get("timers", {})
		if raw_timers is Dictionary:
			saved_timers = raw_timers
	_completed = done
	_placements = placed
	_rewards = rewards
	_segment = restored_segment
	_has_last = false
	_broken = true
	_clock = clock
	_rebuild_timers(saved_timers)
	legacy_adapted = data.get("legacy", false) == true
	milestone_changed.emit()
	return true


func adapt_legacy_ledger(discovered: Dictionary) -> void:
	# LEGACY RUN-STATE ADAPTER (InsightState snapshot version 1). The old
	# Insight sites had no quest; their claims map CONSERVATIVELY onto the
	# new sequence so a loaded old snapshot never pays a second reward:
	#   insight.echo_shrine claimed (old guaranteed bonus level was paid)
	#       -> every station completed, every reward marked PAID (xp 0 = the
	#          old payout), the mirror revealed
	#   an old Memory Cache claim (surface or cistern)
	#       -> traces + cache completed and PAID; the shrine segment opens
	#   anything else (only old trace sightings)
	#       -> a fresh quest (the old traces paid nothing)
	# Placements are not inherited (old sites lived at other positions); the
	# field places the remaining stations normally. Nothing here can grant.
	_completed = {}
	_placements = {}
	_rewards = {}
	_segment = {}
	_has_last = false
	_broken = true
	var shrine := discovered.has(&"insight.echo_shrine")
	var cache := shrine
	for key: StringName in discovered:
		if String(key).begins_with("insight.") and String(key).ends_with(".memory_cache"):
			cache = true
	if cache:
		for station in [STATION_TRACE_1, STATION_TRACE_2, STATION_TRACE_3, STATION_CACHE]:
			_completed[station] = true
		for id in [REWARD_TRACKS, REWARD_CACHE]:
			_rewards[id] = {"xp": 1, "paid": true, "record": 0, "point": Vector3.ZERO}
	if shrine:
		_completed[STATION_SHRINE] = true
		_rewards[REWARD_SHRINE] = {"xp": 1, "paid": true, "record": 0, "point": Vector3.ZERO}
	legacy_adapted = cache or shrine
	# A cache-only legacy run continues with the shrine; its segment origin
	# is unknown, so the field anchors it at the first surface sample (see
	# InsightDiscoveryField: a HEADING segment without a placed origin).
	if cache and not shrine:
		_segment = {"to": STATION_SHRINE, "from": Vector2.ZERO, "heading": Vector2.ZERO,
			"waypoint": Vector3.ZERO, "state": Segment.HEADING, "best": 0.0, "unanchored": true}
	# The old ledger had no timing: the next timed station waits its full
	# time from now (never an instant station, never a skipped one).
	_rebuild_timers({})
	milestone_changed.emit()


func anchor_segment(origin: Vector3) -> bool:
	# Legacy adapter only: give an unanchored HEADING segment a real origin.
	if not bool(_segment.get("unanchored", false)) or segment_state() != Segment.HEADING or not origin.is_finite():
		return false
	_segment["from"] = Vector2(origin.x, origin.z)
	_segment["waypoint"] = origin
	_segment.erase("unanchored")
	return true


func is_segment_anchored() -> bool:
	return not bool(_segment.get("unanchored", false))


func debug_arrive() -> bool:
	# FIXTURE ONLY (DebugHooks/validation behind an explicit debug fixture):
	# skip the physical walk of the CURRENT frozen segment. Never called by
	# gameplay; the station still needs its rank, placement and real claim.
	if segment_state() != Segment.WALKING:
		return false
	_segment["best"] = rules.segment_distance
	_segment["state"] = Segment.ARRIVED
	milestone_changed.emit()
	return true


func snapshot() -> Dictionary:
	var data := to_snapshot()
	data["next"] = String(next_station())
	data["discontinuities"] = discontinuities
	data["corridor_rejections"] = corridor_rejections
	data["frontier_rejections"] = frontier_rejections
	data["completions"] = completions
	data["completion_refusals"] = completion_refusals
	data["timing_held"] = _timing_hold
	data["held_ticks"] = held_ticks
	return data


static func _vector3(value: Variant) -> Variant:
	if value is Vector3:
		return value if (value as Vector3).is_finite() else null
	if value is Array and (value as Array).size() == 3:
		var parts: Array = value
		for part: Variant in parts:
			if not (part is float or part is int) or not is_finite(float(part)):
				return null
		return Vector3(float(parts[0]), float(parts[1]), float(parts[2]))
	return null


static func _vector2(value: Variant) -> Variant:
	if value is Vector2:
		return value if (value as Vector2).is_finite() else null
	if value is Array and (value as Array).size() == 2:
		var parts: Array = value
		for part: Variant in parts:
			if not (part is float or part is int) or not is_finite(float(part)):
				return null
		return Vector2(float(parts[0]), float(parts[1]))
	return null
