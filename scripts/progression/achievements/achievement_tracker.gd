class_name AchievementTracker
extends Resource

# ---------------------------------------------------------------------------
# AchievementTracker: one CUSTOM achievement metric registered in
# ProgressionCatalog.trackers (shared, read-only data). An achievement uses it
# like a built-in metric: AchievementDefinition.metric = the tracker id.
# See docs/ARCHITECTURE.md "Achievement foundation" for worked examples.
#
# FIELDS
#   id            stable lowercase profile key ("necropolis_wardens_defeated").
#                 Never a built-in ProgressMetrics metric or reserved key;
#                 never rename it after release (profiles store it).
#   kind          COUNTER (sum), SET (distinct subject ids) or BEST (highest
#                 single-run value), the ProgressMetrics.Kind values
#   timing        IMMEDIATE: committed while the eligible run is ACTIVE and
#                 kept on abandonment. RESULT_ONLY: held by the run and
#                 committed only when it reaches its result screen.
#   source        where facts come from (never a caller-chosen total):
#                   REPORTED   AchievementReporter.report_progress() by a
#                              gameplay system (optional event_token dedupe)
#                   KILLS      every verified kill ProgressRun.record_kill
#                              accepts; enemy_ids filters (empty = any).
#                              COUNTER +1 per kill, SET the enemy id, BEST
#                              the run's matching kill total
#                   VICTORIES  a verified win at RESULT (victory AND the mode's
#                              requirement met). COUNTER +1, SET the frozen
#                              character id. RESULT_ONLY, never BEST
#   enemy_ids     KILLS filter (stable EnemyDefinition ids)
#   modes         run modes that may feed it (empty = every mode)
#   max_per_run   per-run bound of a COUNTER total and a BEST value
# Resources are never modified at runtime. Pure model: no autoloads.
# ---------------------------------------------------------------------------

enum Source { REPORTED, KILLS, VICTORIES }

const MAX_FILTER_IDS := 16

@export var id: StringName = &""
@export_enum("Counter", "Set", "Best") var kind: int = ProgressMetrics.Kind.COUNTER
@export_enum("Immediate", "Result only") var timing: int = ProgressMetrics.Timing.IMMEDIATE
@export_enum("Reported", "Kills", "Victories") var source: int = Source.REPORTED
@export var enemy_ids: Array[StringName] = []
@export var modes: Array[StringName] = []
@export var max_per_run: int = 1000


func validate() -> PackedStringArray:
	# Field-level problems (English developer text). Duplicates are checked by
	# ProgressionCatalog.validate().
	var problems := PackedStringArray()
	var label := String(id) if id != &"" else "<no id>"
	if not ProfileData.is_valid_key(String(id)):
		problems.append("tracker %s: id must be a stable lowercase id" % label)
	elif ProgressMetrics.is_reserved(id):
		problems.append("tracker %s: id is a built-in metric or reserved key" % label)
	if kind < ProgressMetrics.Kind.COUNTER or kind > ProgressMetrics.Kind.BEST:
		problems.append("tracker %s: unknown kind" % label)
	if timing < ProgressMetrics.Timing.IMMEDIATE or timing > ProgressMetrics.Timing.RESULT_ONLY:
		problems.append("tracker %s: unknown timing" % label)
	if source < Source.REPORTED or source > Source.VICTORIES:
		problems.append("tracker %s: unknown source" % label)
	if source == Source.VICTORIES and (timing != ProgressMetrics.Timing.RESULT_ONLY or kind == ProgressMetrics.Kind.BEST):
		problems.append("tracker %s: a victory tracker is RESULT_ONLY and never BEST" % label)
	if source != Source.KILLS and not enemy_ids.is_empty():
		problems.append("tracker %s: enemy_ids filter only a KILLS tracker" % label)
	if max_per_run < 1 or max_per_run > ProgressMetrics.MAX_RUN_KILLS:
		problems.append("tracker %s: max_per_run must be 1..%d" % [label, ProgressMetrics.MAX_RUN_KILLS])
	if enemy_ids.size() > MAX_FILTER_IDS or modes.size() > MAX_FILTER_IDS:
		problems.append("tracker %s: at most %d filter ids" % [label, MAX_FILTER_IDS])
	for value in enemy_ids + modes:
		if not ProfileData.is_valid_key(String(value)):
			problems.append("tracker %s: invalid filter id" % label)
			break
	return problems


func allows_mode(mode: StringName) -> bool:
	return modes.is_empty() or modes.has(mode)


func counts_enemy(enemy_id: StringName) -> bool:
	return source == Source.KILLS and (enemy_ids.is_empty() or enemy_ids.has(enemy_id))
