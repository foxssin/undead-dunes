class_name ProgressMetrics
extends RefCounted

# ---------------------------------------------------------------------------
# ProgressMetrics: the SUPPORTED, finite vocabulary of meta-progression
# statistics and how committed gameplay facts change them. Achievement
# definitions may only reference metrics listed in KINDS; anything else is a
# catalog validation error, never a loosely interpreted expression.
#
# METRICS (kind, when it changes)
#   runs_completed              COUNTER  run end: an eligible run reached its
#                                        result screen (victory or defeat)
#   enemies_defeated            COUNTER  runtime: genuine accepted kills
#   scheduled_bosses_defeated   COUNTER  runtime: verified scheduled boss kills
#   survival_victories          COUNTER  run end: a verified Survival win
#   survival_victory_characters SET      run end: character ids with a
#                                        verified Survival win
#   completed_run_characters    SET      run end: character ids that reached a
#                                        result screen
#   endless_best_seconds        BEST     runtime: longest active Endless run (whole
#                                        seconds)
#   cistern_trials_cleared      COUNTER  immediately: a verified cistern trial
#                                        completion (milestone)
#   catacombs_trials_cleared    COUNTER  immediately: a verified Catacombs
#                                        survival and return (milestone)
#   optional_boss_victories     COUNTER  immediately: a verified optional boss
#                                        reward commit (milestone)
#   optional_bosses_defeated    SET      immediately: the boss ids of those
#                                        victories (for example
#                                        "thirsting_saint")
#   carrion_vultures_defeated   COUNTER  runtime: genuine Carrion Vulture kills
#   burrowing_scorpions_defeated COUNTER runtime: genuine Burrowing Scorpion kills
#   forgotten_shelter_completions COUNTER immediately: a verified Forgotten
#                                        Shelter reward commit (milestone)
#   forgotten_shelter_identities SET     immediately: the identity of those
#                                        visits ("human" or "mutated")
#   hunter_victories            COUNTER  immediately: a verified hunter defeat
#                                        (Gravebound Pursuer hunter)
#   hunter_bosses_defeated      SET      immediately: the hunter boss ids
#                                        ("gravebound_pursuer")
#   dune_bosses_defeated        COUNTER  runtime: genuine kills of the Desert
#                                        Dunes' own bosses (the Dune Abomination
#                                        and the Gravebound Pursuer). Feeds
#                                        "Abomination Slayer" so another world's
#                                        regular boss (the Necropolis
#                                        Gravekeeper) never earns it, while every
#                                        scheduled boss still feeds
#                                        scheduled_bosses_defeated.
#   survival15_victories        COUNTER  run end: a verified Survive 15 Min win
#                                        (Survive 15 Min; mode "survival15").
#                                        Never feeds survival_victories (the
#                                        Survive 5 Min achievements) nor the
#                                        Endless best time.
# HUNTER VICTORY MODES (HUNTER_VICTORY_MODES): the hunter milestone (and so
# the Necropolis unlock) is accepted only from an Endless or a Survive 15 Min
# run; a Survive 5 Min run (which never spawns the hunter) or any other mode
# is refused by ProgressRun.record_hunter_victory and again by the service.
# VERIFIED-ONLY MILESTONES (VERIFIED_ONLY_MILESTONES): the hunter milestone is
# refused by the generic ProgressRun.record_milestone; only
# ProgressRun.record_hunter_victory may deliver it, and only for an accepted
# scheduled-boss kill token of the same run (no forged fact, no debug
# command, no total-of-three-bosses rule).
# A SET metric used WITH an achievement subject counts 1 when the subject is
# in the set, otherwise 0. Without a subject it counts distinct entries.
#
# PER-ENEMY KILL METRICS (ENEMY_KILL_METRICS)
# A live run reports cumulative "kills_by_enemy" facts. apply_runtime converts
# them to deltas using the active run's watermark. Only registered enemy ids
# feed individual counters; every genuine death feeds the total exactly once.
# To track another enemy: add a COUNTER constant to KINDS and one
# ENEMY_KILL_METRICS entry. No Arena or enemy code changes.
#
# MILESTONES are the verified, immediately committed facts. Their ids are the
# keys of MILESTONES; the value says whether a subject id is required.
# MILESTONE_SUBJECTS optionally restricts a milestone's subject to a closed
# list (the Forgotten Shelter accepts only "human" and "mutated").
# Survival victories count only when the run reports the actual Survival
# requirement (time AND scheduled boss) as met. Endless has no victory.
# TIMING (Timing, timing_of): when a metric can change. IMMEDIATE metrics
# move while an eligible run is ACTIVE (runtime facts, milestones) and are
# kept if the run is later abandoned. RESULT_ONLY metrics (RESULT_ONLY_METRICS)
# move only when the run reaches its result screen. Catalog trackers
# (AchievementTracker) declare their own timing.
# CUSTOM TRACKERS (AchievementTracker, apply_tracker): catalog-registered
# metrics outside KINDS. Their ids may never reuse a built-in metric or a
# RESERVED_KEYS bookkeeping key (is_reserved).
# Pure model: no autoload identifiers.
# ---------------------------------------------------------------------------

enum Kind { COUNTER, SET, BEST }
enum Timing { IMMEDIATE, RESULT_ONLY }

# Ultimate unlock bookkeeping (pure, preloaded; see
# scripts/ultimates/ultimate_rules.gd). Not achievement metrics: no
# achievement definition may reference them.
const UltimateRules := preload("res://scripts/ultimates/ultimate_rules.gd")

const RUNS_COMPLETED := &"runs_completed"
const ENEMIES_DEFEATED := &"enemies_defeated"
const SCHEDULED_BOSSES_DEFEATED := &"scheduled_bosses_defeated"
const SURVIVAL_VICTORIES := &"survival_victories"
const SURVIVAL_VICTORY_CHARACTERS := &"survival_victory_characters"
const COMPLETED_RUN_CHARACTERS := &"completed_run_characters"
const ENDLESS_BEST_SECONDS := &"endless_best_seconds"
const CISTERN_TRIALS_CLEARED := &"cistern_trials_cleared"
const OPTIONAL_BOSS_VICTORIES := &"optional_boss_victories"
const OPTIONAL_BOSSES_DEFEATED := &"optional_bosses_defeated"
const CARRION_VULTURES_DEFEATED := &"carrion_vultures_defeated"
const BURROWING_SCORPIONS_DEFEATED := &"burrowing_scorpions_defeated"
const FORGOTTEN_SHELTER_COMPLETIONS := &"forgotten_shelter_completions"
const FORGOTTEN_SHELTER_IDENTITIES := &"forgotten_shelter_identities"
const HUNTER_VICTORIES := &"hunter_victories"
const HUNTER_BOSSES_DEFEATED := &"hunter_bosses_defeated"
const SURVIVAL15_MAPS := &"cosmetic_victories_15_v1"
const SURVIVAL15_VICTORIES := &"survival15_victories"
const DUNE_BOSSES_DEFEATED := &"dune_bosses_defeated"
const CATACOMBS_TRIALS_CLEARED := &"catacombs_trials_cleared"

const KINDS := {
	RUNS_COMPLETED: Kind.COUNTER,
	ENEMIES_DEFEATED: Kind.COUNTER,
	SCHEDULED_BOSSES_DEFEATED: Kind.COUNTER,
	SURVIVAL_VICTORIES: Kind.COUNTER,
	SURVIVAL_VICTORY_CHARACTERS: Kind.SET,
	COMPLETED_RUN_CHARACTERS: Kind.SET,
	ENDLESS_BEST_SECONDS: Kind.BEST,
	CISTERN_TRIALS_CLEARED: Kind.COUNTER,
	OPTIONAL_BOSS_VICTORIES: Kind.COUNTER,
	OPTIONAL_BOSSES_DEFEATED: Kind.SET,
	CARRION_VULTURES_DEFEATED: Kind.COUNTER,
	BURROWING_SCORPIONS_DEFEATED: Kind.COUNTER,
	FORGOTTEN_SHELTER_COMPLETIONS: Kind.COUNTER,
	FORGOTTEN_SHELTER_IDENTITIES: Kind.SET,
	HUNTER_VICTORIES: Kind.COUNTER,
	HUNTER_BOSSES_DEFEATED: Kind.SET,
	SURVIVAL15_VICTORIES: Kind.COUNTER,
	DUNE_BOSSES_DEFEATED: Kind.COUNTER,
	CATACOMBS_TRIALS_CLEARED: Kind.COUNTER,
}

# See TIMING: every other metric of KINDS is IMMEDIATE.
const RESULT_ONLY_METRICS := {
	RUNS_COMPLETED: true,
	SURVIVAL_VICTORIES: true,
	SURVIVAL_VICTORY_CHARACTERS: true,
	COMPLETED_RUN_CHARACTERS: true,
	SURVIVAL15_VICTORIES: true,
}

# Stable EnemyDefinition.id -> COUNTER metric fed by verified runtime kills
# (see PER-ENEMY KILL METRICS). Every value must be a COUNTER listed in KINDS.
# Several ids may feed one counter (the two Desert bosses share
# DUNE_BOSSES_DEFEATED); each id keeps its own watermark.
const ENEMY_KILL_METRICS := {
	&"carrion_vulture": CARRION_VULTURES_DEFEATED,
	&"burrowing_scorpion": BURROWING_SCORPIONS_DEFEATED,
	&"dune_abomination": DUNE_BOSSES_DEFEATED,
	&"gravebound_pursuer": DUNE_BOSSES_DEFEATED,
}

# Milestone id -> a subject id is required.
const MILESTONE_CISTERN_TRIAL := &"cistern_trial_cleared"
const MILESTONE_OPTIONAL_BOSS := &"optional_boss_defeated"
const MILESTONE_FORGOTTEN_SHELTER := &"forgotten_shelter_completed"
const MILESTONE_HUNTER := &"hunter_boss_defeated"
const MILESTONE_CATACOMBS_TRIAL := &"catacombs_trial_cleared"
const MILESTONES := {
	MILESTONE_CISTERN_TRIAL: false,
	MILESTONE_CATACOMBS_TRIAL: false,
	MILESTONE_OPTIONAL_BOSS: true,
	MILESTONE_FORGOTTEN_SHELTER: true,
	MILESTONE_HUNTER: true,
}
# Milestone id -> the only subjects it accepts (milestones not listed accept
# any valid stable id).
const IDENTITY_HUMAN := &"human"
const IDENTITY_MUTATED := &"mutated"
const HUNTER_GRAVEBOUND_PURSUER := &"gravebound_pursuer"
const MILESTONE_SUBJECTS := {
	MILESTONE_FORGOTTEN_SHELTER: [IDENTITY_HUMAN, IDENTITY_MUTATED],
	MILESTONE_HUNTER: [HUNTER_GRAVEBOUND_PURSUER],
}
# Milestones a run accepts ONCE whatever the subject (ProgressRun dedupes
# them by id alone): the Forgotten Shelter has one reward per run shared by
# both identities, so a second identity in the same run is never counted.
const MILESTONE_ONCE_PER_RUN := {
	MILESTONE_FORGOTTEN_SHELTER: true,
	MILESTONE_HUNTER: true,
}
# See VERIFIED-ONLY MILESTONES.
const VERIFIED_ONLY_MILESTONES := {
	MILESTONE_HUNTER: true,
}

const MODE_ENDLESS := &"endless"
const MODE_SURVIVAL := &"survival"
const MODE_SURVIVAL_15 := &"survival15"
# See HUNTER VICTORY MODES.
const HUNTER_VICTORY_MODES := {
	MODE_ENDLESS: true,
	MODE_SURVIVAL_15: true,
}

# Per-run sanity bounds of reported facts (a broken caller cannot add more).
const MAX_RUN_KILLS := 1000000
const MAX_RUN_BOSSES := 10000
const MAX_RUN_SECONDS := 604800


static func is_known(metric: StringName) -> bool:
	return KINDS.has(metric)


static func kind_of(metric: StringName) -> int:
	return int(KINDS.get(metric, -1))


static func timing_of(metric: StringName) -> int:
	# See TIMING (built-in metrics only; trackers carry their own timing).
	return Timing.RESULT_ONLY if RESULT_ONLY_METRICS.has(metric) else Timing.IMMEDIATE


static func is_reserved(key: StringName) -> bool:
	# Profile keys a custom tracker may never write (built-in metrics and the
	# Ultimate boss-victory bookkeeping set).
	return KINDS.has(key) or key == UltimateRules.BOSS_VICTORY_SET


static func value_of(profile: ProfileData, metric: StringName, subject: StringName = &"") -> int:
	if profile == null or not KINDS.has(metric):
		return 0
	return value_of_kind(profile, int(KINDS[metric]), metric, subject)


static func value_of_kind(profile: ProfileData, kind: int, metric: StringName, subject: StringName = &"") -> int:
	# The stored value of any metric of a known kind (built-in or tracker).
	if profile == null:
		return 0
	match kind:
		Kind.COUNTER:
			return profile.get_counter(metric)
		Kind.BEST:
			return profile.get_best(metric)
		Kind.SET:
			if subject != &"":
				return 1 if profile.set_has(metric, subject) else 0
			return profile.set_size(metric)
	return 0


static func apply_run_result(profile: ProfileData, facts: Dictionary, include_runtime: bool = true) -> bool:
	# facts: "character_id" StringName, "mode" StringName, "victory" bool,
	# "survival_requirement_met" bool, "elapsed" float seconds, "kills" int,
	# "bosses_defeated" int. Values are re-validated and bounded here.
	if profile == null:
		return false
	var character_id := as_id(facts.get("character_id", &""))
	var mode := as_id(facts.get("mode", &""))
	var kills := _bounded(facts.get("kills", 0), MAX_RUN_KILLS)
	var bosses := _bounded(facts.get("bosses_defeated", 0), MAX_RUN_BOSSES)
	var seconds := _bounded_seconds(facts.get("elapsed", 0.0))
	var changed := profile.add_counter(RUNS_COMPLETED, 1)
	if include_runtime:
		changed = profile.add_counter(ENEMIES_DEFEATED, kills) or changed
		changed = profile.add_counter(SCHEDULED_BOSSES_DEFEATED, bosses) or changed
	if character_id != &"":
		changed = profile.add_to_set(COMPLETED_RUN_CHARACTERS, character_id) or changed
	if mode == MODE_ENDLESS and include_runtime:
		changed = profile.raise_best(ENDLESS_BEST_SECONDS, seconds) or changed
	elif mode == MODE_SURVIVAL and bool(facts.get("victory", false)) \
			and bool(facts.get("survival_requirement_met", false)):
		changed = profile.add_counter(SURVIVAL_VICTORIES, 1) or changed
		if character_id != &"":
			changed = profile.add_to_set(SURVIVAL_VICTORY_CHARACTERS, character_id) or changed
	elif mode == MODE_SURVIVAL_15 and bool(facts.get("victory", false)) \
			and bool(facts.get("survival_requirement_met", false)):
		# Survive 15 Min: its OWN counter only (never the Survive 5 Min sets).
		changed = profile.add_counter(SURVIVAL15_VICTORIES, 1) or changed
		var starting_map := as_id(facts.get("starting_map_id", &""))
		if character_id != &"" and starting_map in [&"desert_dunes", &"necropolis"]:
			var key := StringName("%s.%s" % [character_id, starting_map])
			changed = profile.add_to_set(SURVIVAL15_MAPS, key) or changed
	var by_enemy := enemy_kills(facts.get("kills_by_enemy", {}), kills) if include_runtime else {}
	for enemy_id: StringName in ENEMY_KILL_METRICS:
		var count := int(by_enemy.get(String(enemy_id), 0))
		if count > 0:
			changed = profile.add_counter(ENEMY_KILL_METRICS[enemy_id], count) or changed
	return changed


static func enemy_kills(value: Variant, total_kills: int) -> Dictionary:
	# Validated "kills_by_enemy": String id -> bounded count. Keys may arrive
	# as String or StringName; invalid ids, non-integral counts and anything
	# beyond the run's total kills are dropped or clamped (never doubled).
	var result := {}
	if not value is Dictionary:
		return result
	var source: Dictionary = value
	for key: Variant in source:
		var id := as_id(key)
		if id == &"":
			continue
		var count := mini(_bounded(source[key], MAX_RUN_KILLS), maxi(0, total_kills))
		if count > 0:
			result[String(id)] = count
	return result


static func apply_milestone(profile: ProfileData, milestone_id: StringName, subject: StringName = &"") -> bool:
	if profile == null or not is_valid_milestone(milestone_id, subject):
		return false
	match milestone_id:
		MILESTONE_CISTERN_TRIAL:
			return profile.add_counter(CISTERN_TRIALS_CLEARED, 1)
		MILESTONE_CATACOMBS_TRIAL:
			return profile.add_counter(CATACOMBS_TRIALS_CLEARED, 1)
		MILESTONE_OPTIONAL_BOSS:
			var counted := profile.add_counter(OPTIONAL_BOSS_VICTORIES, 1)
			var listed := profile.add_to_set(OPTIONAL_BOSSES_DEFEATED, subject)
			return counted or listed
		MILESTONE_FORGOTTEN_SHELTER:
			var visited := profile.add_counter(FORGOTTEN_SHELTER_COMPLETIONS, 1)
			var identity := profile.add_to_set(FORGOTTEN_SHELTER_IDENTITIES, subject)
			return visited or identity
		MILESTONE_HUNTER:
			var hunted := profile.add_counter(HUNTER_VICTORIES, 1)
			var listed := profile.add_to_set(HUNTER_BOSSES_DEFEATED, subject)
			return hunted or listed
	return false


static func apply_tracker(profile: ProfileData, kind: int, tracker_id: StringName, subject: StringName, amount: int,
		bound: int = MAX_RUN_KILLS) -> bool:
	# One tracker entry the service already validated against its catalog
	# AchievementTracker (see CUSTOM TRACKERS): COUNTER adds the bounded
	# amount, SET adds the subject, BEST raises to the bounded value. A
	# reserved key (a built-in metric) is never written this way.
	if profile == null or is_reserved(tracker_id):
		return false
	var bounded := clampi(amount, 0, clampi(bound, 0, MAX_RUN_KILLS))
	match kind:
		Kind.COUNTER:
			return profile.add_counter(tracker_id, bounded)
		Kind.SET:
			return profile.add_to_set(tracker_id, subject)
		Kind.BEST:
			return profile.raise_best(tracker_id, bounded)
	return false


static func hunter_mode_allowed(mode: StringName) -> bool:
	# See HUNTER VICTORY MODES.
	return HUNTER_VICTORY_MODES.has(mode)


static func is_valid_milestone(milestone_id: StringName, subject: StringName = &"") -> bool:
	if not MILESTONES.has(milestone_id):
		return false
	if bool(MILESTONES[milestone_id]):
		if not ProfileData.is_valid_key(String(subject)):
			return false
		if MILESTONE_SUBJECTS.has(milestone_id):
			return (MILESTONE_SUBJECTS[milestone_id] as Array).has(subject)
		return true
	return subject == &""


static func as_id(value: Variant) -> StringName:
	# Stable ids arrive as String or StringName; anything else is "no id".
	if value is StringName or value is String:
		var text := String(value)
		return StringName(text) if ProfileData.is_valid_key(text) else &""
	return &""


static func _bounded(value: Variant, maximum: int) -> int:
	if value is int:
		return clampi(int(value), 0, maximum)
	if value is float and is_finite(float(value)):
		return int(clampf(float(value), 0.0, float(maximum)))
	return 0


static func _bounded_seconds(value: Variant) -> int:
	if (value is float or value is int) and is_finite(float(value)):
		return int(floorf(clampf(float(value), 0.0, float(MAX_RUN_SECONDS))))
	return 0


static func apply_runtime(profile: ProfileData, facts: Dictionary, watermark: Dictionary) -> bool:
	# Cumulative run facts become positive deltas exactly once. The service
	# owns the watermark for its active run; persisted totals never get replayed
	# at RESULT. No completion or victory metric can be earned from this path.
	if profile == null:
		return false
	var kills := maxi(int(watermark.get("kills", 0)), _bounded(facts.get("kills", 0), MAX_RUN_KILLS))
	var bosses := maxi(int(watermark.get("bosses_defeated", 0)), _bounded(facts.get("bosses_defeated", 0), MAX_RUN_BOSSES))
	var changed := profile.add_counter(ENEMIES_DEFEATED, kills - int(watermark.get("kills", 0)))
	changed = profile.add_counter(SCHEDULED_BOSSES_DEFEATED, bosses - int(watermark.get("bosses_defeated", 0))) or changed
	var before: Dictionary = watermark.get("kills_by_enemy", {})
	var by_enemy := enemy_kills(facts.get("kills_by_enemy", {}), kills)
	for enemy_id: StringName in ENEMY_KILL_METRICS:
		var key := String(enemy_id)
		var current := maxi(int(before.get(key, 0)), int(by_enemy.get(key, 0)))
		changed = profile.add_counter(ENEMY_KILL_METRICS[enemy_id], current - int(before.get(key, 0))) or changed
		before[key] = current
	watermark["kills"] = kills
	watermark["bosses_defeated"] = bosses
	watermark["kills_by_enemy"] = before
	if as_id(facts.get("mode", &"")) == MODE_ENDLESS:
		changed = profile.raise_best(ENDLESS_BEST_SECONDS, _bounded_seconds(facts.get("elapsed", 0.0))) or changed
	# The per-character boss-victory evidence (statistics; also the retained-right
	# evidence of the legacy first-Ultimate bridge). The permanent economy is settled by GameProgress for the run's
	# FROZEN character (MetaEconomyRules), never here.
	changed = UltimateRules.apply_boss_evidence(profile, as_id(facts.get("character_id", &"")), facts) or changed
	return changed
