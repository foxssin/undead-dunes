class_name AchievementReporter
extends RefCounted

# ---------------------------------------------------------------------------
# AchievementReporter: the small typed API gameplay systems use to report
# achievement-relevant FACTS of their run. It is bound to ONE ProgressRun and
# only forwards to it, so every rule stays in one place: ProgressRun checks
# state, eligibility (taint), per-run dedupe and source tokens; the
# ProgressionService checks the run identity again, commits statistics and
# evaluates ALL achievements through ProgressionRules.
#
# WHAT IT CANNOT DO (by design)
#   - grant an achievement or unlock by id (there is no such method)
#   - name a total, a profile or another run's token
#   - touch the profile or a platform provider
# A reporter with no run (AchievementReporter.new()) refuses everything, so a
# system can hold one unconditionally.
#
# INJECTION
# The Arena builds one for its run (Arena.achievement_reporter overrides it,
# for tests or a tool). Another gameplay system receives the reporter instead
# of the run. A subclass may observe calls; it must call super to report.
#
# EVENTS
#   report_kill(enemy_id, token, economy)   verified kill (unique token)
#   report_scheduled_boss(token, economy)   needs that accepted kill token
#   report_hunter_victory(token, boss_id)   needs the same kill AND boss token
#   report_milestone(id, subject)           ProgressMetrics.MILESTONES (never
#                                           the verified-only hunter fact)
#   report_optional_boss(boss_id)           the optional boss milestone
#   report_elapsed(seconds)                 active run time (Endless best)
#   report_progress(tracker, subject, amount, token)
#                                           a REPORTED catalog tracker
# Every method returns true only when the run accepted the fact.
# Pure model: no autoload identifiers.
# ---------------------------------------------------------------------------

var run: ProgressRun = null
# Calls the run refused (diagnostics only).
var refused := 0


func _init(target: ProgressRun = null) -> void:
	run = target


func is_open() -> bool:
	# True while the bound run can still accept achievement facts.
	return run != null and run.is_active() and not run.is_tainted()


func report_kill(enemy_id: StringName, event_token: int, economy: bool = false) -> bool:
	return _result(run != null and run.record_kill(enemy_id, event_token, economy))


func report_scheduled_boss(event_token: int, economy: bool = false) -> bool:
	return _result(run != null and run.record_scheduled_boss(event_token, economy))


func report_hunter_victory(event_token: int, boss_id: StringName) -> bool:
	return _result(run != null and run.record_hunter_victory(event_token, boss_id))


func report_milestone(milestone_id: StringName, subject: StringName = &"") -> bool:
	return _result(run != null and run.record_milestone(milestone_id, subject))


func report_optional_boss(boss_id: StringName) -> bool:
	return report_milestone(ProgressMetrics.MILESTONE_OPTIONAL_BOSS, boss_id)


func report_elapsed(seconds: float) -> bool:
	# A non-increasing time is not a refusal (time is published per second).
	return run != null and run.record_elapsed(seconds)


func report_progress(tracker_id: StringName, subject: StringName = &"", amount: int = 1, event_token: int = 0) -> bool:
	return _result(run != null and run.record_progress(tracker_id, subject, amount, event_token))


func _result(accepted: bool) -> bool:
	if not accepted:
		refused += 1
	return accepted
