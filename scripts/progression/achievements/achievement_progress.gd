class_name AchievementProgress
extends RefCounted

# ---------------------------------------------------------------------------
# AchievementProgress: a typed, read-only snapshot of ONE catalog achievement
# for the current profile, built by ProgressionRules.progress_of() and served
# by GameProgress.get_achievement_progress() / get_achievement_progress_list().
# A later platform adapter can mirror earned state and progress indication
# from it (platform_api_name, value / goal) without reading the profile.
# Changing it never changes the profile; it is rebuilt on every lookup.
#
#   id                 stable achievement id (the profile key)
#   platform_api_name  storefront schema name ("" = none)
#   metric / subject   the rule's metric (built-in or tracker) and subject
#   timing             ProgressMetrics.Timing: IMMEDIATE or RESULT_ONLY
#   raw_value          the stored metric value (unclamped)
#   value              progress shown: goal when earned, else min(raw, goal)
#   goal               the rule's goal
#   earned             granted in this profile
#   prerequisites_met  every prerequisite achievement is earned
# Pure model: no autoload identifiers.
# ---------------------------------------------------------------------------

var id: StringName = &""
var platform_api_name: String = ""
var metric: StringName = &""
var subject: StringName = &""
var timing: int = ProgressMetrics.Timing.IMMEDIATE
var raw_value: int = 0
var value: int = 0
var goal: int = 1
var earned := false
var prerequisites_met := true


func fraction() -> float:
	return clampf(float(value) / float(maxi(1, goal)), 0.0, 1.0)


func is_result_only() -> bool:
	return timing == ProgressMetrics.Timing.RESULT_ONLY


func to_dictionary() -> Dictionary:
	return {"id": id, "platform_api_name": platform_api_name, "metric": metric, "subject": subject,
		"timing": timing, "raw_value": raw_value, "value": value, "goal": goal, "earned": earned,
		"prerequisites_met": prerequisites_met}
