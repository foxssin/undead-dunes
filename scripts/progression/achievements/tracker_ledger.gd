extends RefCounted

# ---------------------------------------------------------------------------
# TrackerLedger: ONE run's accounting of the catalog's AchievementTrackers,
# owned by ProgressRun (preloaded there; never shared between runs).
#
# The trackers are frozen when the run starts: only valid definitions whose
# `modes` allow the run's frozen mode take part. Every accepted fact becomes
# an ENTRY {"id", "subject", "amount"}:
#   COUNTER  amount = the increment (the run total never exceeds max_per_run)
#   SET      subject = a new distinct id for THIS run (amount 1)
#   BEST     amount = the new, strictly higher run value (<= max_per_run)
# Within one run nothing is counted twice: a SET subject once, a REPORTED
# event_token once, KILLS only for kills ProgressRun already deduplicated.
# ProgressRun delivers IMMEDIATE entries at once; RESULT_ONLY entries stay
# here and are listed by result_entries() for the run's ONE result.
# Pure model: no autoload identifiers.
# ---------------------------------------------------------------------------

const MAX_TOKENS := 4096

var mode: StringName = &""
# StringName -> AchievementTracker.
var _specs: Dictionary = {}
# id -> int: COUNTER run total or BEST run value.
var _totals: Dictionary = {}
# id -> Dictionary(subject -> true).
var _subjects: Dictionary = {}
# id -> matching verified kills this run (the BEST of a KILLS tracker).
var _kills: Dictionary = {}
# "id|token" -> true (REPORTED dedupe).
var _tokens: Dictionary = {}


func _init(trackers: Array = [], run_mode: StringName = &"") -> void:
	mode = run_mode
	for raw: Variant in trackers:
		var tracker := raw as AchievementTracker
		if tracker == null or _specs.has(tracker.id) or not tracker.validate().is_empty() \
				or not tracker.allows_mode(mode):
			continue
		_specs[tracker.id] = tracker


func has_tracker(tracker_id: StringName) -> bool:
	return _specs.has(tracker_id)


func get_tracker(tracker_id: StringName) -> AchievementTracker:
	return _specs.get(tracker_id, null) as AchievementTracker


func is_immediate(tracker_id: StringName) -> bool:
	var tracker := get_tracker(tracker_id)
	return tracker != null and tracker.timing == ProgressMetrics.Timing.IMMEDIATE


func report(tracker_id: StringName, subject: StringName, amount: int, event_token: int = 0) -> Dictionary:
	# A REPORTED fact from a gameplay system. {} = refused (unknown tracker,
	# another source, replayed token, bound reached, invalid subject).
	var tracker := get_tracker(tracker_id)
	if tracker == null or tracker.source != AchievementTracker.Source.REPORTED:
		return {}
	var key := "%s|%d" % [tracker_id, event_token]
	if event_token != 0 and (_tokens.has(key) or _tokens.size() >= MAX_TOKENS):
		return {}
	var entry := _accept(tracker, subject, amount)
	if not entry.is_empty() and event_token != 0:
		_tokens[key] = true
	return entry


func on_kill(enemy_id: StringName) -> Array[Dictionary]:
	# One kill ProgressRun.record_kill already accepted (and deduplicated).
	var entries: Array[Dictionary] = []
	for raw: Variant in _specs.values():
		var tracker := raw as AchievementTracker
		if not tracker.counts_enemy(enemy_id):
			continue
		var entry := {}
		if tracker.kind == ProgressMetrics.Kind.SET:
			entry = _accept(tracker, enemy_id, 1)
		elif tracker.kind == ProgressMetrics.Kind.BEST:
			var count := int(_kills.get(tracker.id, 0)) + 1
			_kills[tracker.id] = count
			entry = _accept(tracker, &"", count)
		else:
			entry = _accept(tracker, &"", 1)
		if not entry.is_empty():
			entries.append(entry)
	return entries


func on_victory(character_id: StringName) -> Array[Dictionary]:
	# The run's verified win, once, at its result.
	var entries: Array[Dictionary] = []
	for raw: Variant in _specs.values():
		var tracker := raw as AchievementTracker
		if tracker.source != AchievementTracker.Source.VICTORIES:
			continue
		var entry := {}
		if tracker.kind == ProgressMetrics.Kind.SET:
			entry = _accept(tracker, character_id, 1)
		else:
			entry = _accept(tracker, &"", 1)
		if not entry.is_empty():
			entries.append(entry)
	return entries


func result_entries() -> Array[Dictionary]:
	# The accumulated RESULT_ONLY facts: a COUNTER total, a BEST value, every
	# SET subject of this run.
	var entries: Array[Dictionary] = []
	for raw: Variant in _specs.values():
		var tracker := raw as AchievementTracker
		if tracker.timing != ProgressMetrics.Timing.RESULT_ONLY:
			continue
		if tracker.kind == ProgressMetrics.Kind.SET:
			var seen: Dictionary = _subjects.get(tracker.id, {})
			for subject: Variant in seen.keys():
				entries.append({"id": tracker.id, "subject": StringName(subject), "amount": 1})
		else:
			var value := int(_totals.get(tracker.id, 0))
			if value > 0:
				entries.append({"id": tracker.id, "subject": &"", "amount": value})
	return entries


func snapshot() -> Dictionary:
	# Plain diagnostics: id -> {"total", "subjects"} of this run.
	var result := {}
	for tracker_id: Variant in _specs.keys():
		var seen: Dictionary = _subjects.get(tracker_id, {})
		result[String(tracker_id)] = {"total": int(_totals.get(tracker_id, 0)), "subjects": seen.keys()}
	return result


func _accept(tracker: AchievementTracker, subject: StringName, amount: int) -> Dictionary:
	if tracker.kind == ProgressMetrics.Kind.COUNTER:
		var total := int(_totals.get(tracker.id, 0))
		var added := mini(amount, tracker.max_per_run - total)
		if subject != &"" or added <= 0:
			return {}
		_totals[tracker.id] = total + added
		return {"id": tracker.id, "subject": &"", "amount": added}
	if tracker.kind == ProgressMetrics.Kind.SET:
		var seen: Dictionary = _subjects.get(tracker.id, {})
		if not ProfileData.is_valid_key(String(subject)) or seen.has(subject) \
				or seen.size() >= ProfileData.MAX_SET_ENTRIES:
			return {}
		seen[subject] = true
		_subjects[tracker.id] = seen
		return {"id": tracker.id, "subject": subject, "amount": 1}
	if tracker.kind == ProgressMetrics.Kind.BEST:
		var value := mini(amount, tracker.max_per_run)
		if subject != &"" or value <= int(_totals.get(tracker.id, 0)):
			return {}
		_totals[tracker.id] = value
		return {"id": tracker.id, "subject": &"", "amount": value}
	return {}
