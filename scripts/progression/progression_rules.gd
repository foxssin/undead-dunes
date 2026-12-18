class_name ProgressionRules
extends RefCounted

# ---------------------------------------------------------------------------
# ProgressionRules: deterministic evaluation of achievements and unlock
# grants against one ProfileData and one ProgressionCatalog.
#
#   evaluate()  walks the catalog in order until nothing changes (bounded by
#               the catalog size, so prerequisite chains resolve in one call
#               and a malformed cycle cannot loop). It grants every achievement
#               whose prerequisites are earned and whose metric reached its
#               goal, then records every locked unlock whose required
#               achievements are all earned. Grants are idempotent (the
#               profile stores each id once) and never revoked. Unknown ids
#               already in the profile are kept and ignored.
#   Every achievement, built-in metric or catalog tracker (AchievementTracker),
#   goes through this ONE evaluation; there is no other grant path.
#   progress_of() builds the typed AchievementProgress snapshot.
# The ProgressionService is the only production caller; it decides when to
# notify, mirror and save. Pure model: no autoload identifiers.
# ---------------------------------------------------------------------------


static func metric_kind(metric: StringName, catalog: ProgressionCatalog = null) -> int:
	# ProgressMetrics.Kind of a built-in metric or catalog tracker; -1 = unknown.
	if ProgressMetrics.is_known(metric):
		return ProgressMetrics.kind_of(metric)
	var tracker: AchievementTracker = catalog.get_tracker(metric) if catalog != null else null
	return tracker.kind if tracker != null else -1


static func metric_timing(metric: StringName, catalog: ProgressionCatalog = null) -> int:
	# ProgressMetrics.Timing of a built-in metric or catalog tracker.
	if ProgressMetrics.is_known(metric):
		return ProgressMetrics.timing_of(metric)
	var tracker: AchievementTracker = catalog.get_tracker(metric) if catalog != null else null
	return tracker.timing if tracker != null else ProgressMetrics.Timing.IMMEDIATE


static func metric_kind_value(profile: ProfileData, catalog: ProgressionCatalog, metric: StringName,
		subject: StringName = &"") -> int:
	var kind := metric_kind(metric, catalog)
	return ProgressMetrics.value_of_kind(profile, kind, metric, subject) if kind >= 0 else 0


static func metric_value(profile: ProfileData, definition: AchievementDefinition, catalog: ProgressionCatalog = null) -> int:
	if definition == null:
		return 0
	return metric_kind_value(profile, catalog, definition.metric, definition.subject)


static func prerequisites_met(profile: ProfileData, definition: AchievementDefinition) -> bool:
	for required in definition.prerequisites:
		if profile == null or not profile.has_achievement(required):
			return false
	return true


static func is_achievement_ready(profile: ProfileData, definition: AchievementDefinition,
		catalog: ProgressionCatalog = null) -> bool:
	return definition != null and prerequisites_met(profile, definition) \
		and metric_value(profile, definition, catalog) >= definition.goal


static func progress_of(profile: ProfileData, catalog: ProgressionCatalog, definition: AchievementDefinition) -> AchievementProgress:
	# Typed snapshot of one definition (see AchievementProgress).
	var progress := AchievementProgress.new()
	if definition == null:
		return progress
	progress.id = definition.id
	progress.platform_api_name = definition.platform_api_name
	progress.metric = definition.metric
	progress.subject = definition.subject
	progress.timing = metric_timing(definition.metric, catalog)
	progress.goal = definition.goal
	progress.raw_value = metric_value(profile, definition, catalog)
	progress.earned = profile != null and profile.has_achievement(definition.id)
	progress.prerequisites_met = prerequisites_met(profile, definition)
	progress.value = definition.goal if progress.earned else mini(progress.raw_value, definition.goal)
	return progress


static func evaluate(profile: ProfileData, catalog: ProgressionCatalog) -> Dictionary:
	# Returns {"achievements": Array[StringName], "unlocks": Array[StringName]}
	# with the ids granted by THIS call, in grant order.
	var granted_achievements: Array[StringName] = []
	var granted_unlocks: Array[StringName] = []
	if profile == null or catalog == null:
		return {"achievements": granted_achievements, "unlocks": granted_unlocks}
	for pass_index in range(catalog.achievements.size() + 1):
		var changed := false
		for definition in catalog.achievements:
			if definition == null or profile.has_achievement(definition.id):
				continue
			if is_achievement_ready(profile, definition, catalog) and profile.grant_achievement(definition.id):
				granted_achievements.append(definition.id)
				changed = true
		if not changed:
			break
	for rule in catalog.unlocks:
		if rule == null or rule.default_available or profile.has_unlock(rule.id):
			continue
		if requirements_met(profile, rule) and profile.grant_unlock(rule.id):
			granted_unlocks.append(rule.id)
	return {"achievements": granted_achievements, "unlocks": granted_unlocks}


static func requirements_met(profile: ProfileData, rule: UnlockDefinition) -> bool:
	if rule == null or rule.required_achievements.is_empty():
		return false
	for required in rule.required_achievements:
		if profile == null or not profile.has_achievement(required):
			return false
	return true
