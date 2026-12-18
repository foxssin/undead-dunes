extends SceneTree

# ---------------------------------------------------------------------------
# ACHIEVEMENT FOUNDATION: the shared, injectable achievement reporting API
# (AchievementReporter), catalog trackers (AchievementTracker), the typed
# progress snapshot (AchievementProgress) and ALL 16 existing achievements
# routed through the one ProgressionRules evaluation.
#
#   contract     the 16 ids in order, INDEPENDENTLY pinned platform names,
#                metrics, goals and timing; typed snapshots and lookups; a
#                reporter without a run refuses everything
#   result_only  First Steps, Restless Dead, Dune Survivor, Seasoned
#                Survivors, Full Roster, Grave Survivor: just before and at
#                each threshold, only at RESULT, never from abandonment,
#                duplicates and wrong modes
#   immediate    Sand Sweeper, Grounded, Dug Out, Abomination Slayer (both
#                Desert bosses, not another scheduled boss), Long Night:
#                just before and at each threshold while the run is ACTIVE,
#                token dedupe, kept after abandonment
#   milestones   Into the Depths, Mirror Breaker, Someone Was Here, Two Ways
#                Home: subjects, once per run, separate runs
#   hunter       The Hunter Becomes the Hunted: source validation (kill AND
#                scheduled-boss token, boss id, verified-only, modes), its
#                dependent Necropolis unlock and achievement-owned passives
#   refusal      debug-fixture taint, mid-run taint, stale runs, no grant by
#                id, forged service deliveries
#   trackers     custom KILLS / VICTORIES / REPORTED trackers (counter,
#                distinct ids, best), immediate vs result-only, modes, token
#                dedupe, bounds, validation, typed progress, reload
#   persistence  an old profile (statistics without records, an unknown id),
#                quiet re-derivation, new progress without duplicate credit,
#                reload without replayed notices
#   arena        the REAL Arena: its own reporter, an injected recording
#                reporter, a real enemy death, the real optional boss /
#                hunter / encounter signals, the real clock, Title, reload
#   teardown     leases released, the real user files unchanged (SHA-256)
#
# Every profile is a MemoryProfileStore under a GameProgress lease; input,
# locale and audio persistence are leased too. Autoloads are fetched from
# /root at runtime; scenes are loaded at runtime.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/achievement_foundation.gd
# Prints "SECTION <name> checks=N" and
# "ACHIEVEMENT FOUNDATION checks=N failures=M sections=K/K"; exits 1 on any
# failure or an incomplete section.
# ---------------------------------------------------------------------------

const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const CATALOG_PATH := "res://data/progression/progression_catalog.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const PassiveRules := preload("res://scripts/progression/passives/passive_loadout_rules.gd")

# Timing values, pinned independently of ProgressMetrics.
const NOW := 0
const AT_RESULT := 1
const ENDLESS := &"endless"
const SURVIVAL := &"survival"
const SURVIVAL15 := &"survival15"
const GUN := &"gunslinger"
const SCATTER := &"scattergunner"
const REAPER := &"desert_reaper"
const CHARACTERS: Array = [&"gunslinger", &"scattergunner", &"desert_reaper"]
const PURSUER := &"gravebound_pursuer"
const NECROPOLIS_UNLOCK := &"starting_map.necropolis"

const FIRST := &"first_run_completed"
const SURVIVOR := &"survival_victory"
const SLAYER := &"abomination_slain"
const DEPTHS := &"cistern_trial_cleared"
const MIRROR := &"thirsting_saint_defeated"
const TWO := &"survival_two_characters"
const ROSTER := &"survival_all_characters"
const SWEEPER := &"enemies_defeated_1000"
const RESTLESS := &"runs_completed_10"
const LONG_NIGHT := &"endless_ten_minutes"
const GROUNDED := &"carrion_vultures_defeated_25"
const DUG_OUT := &"burrowing_scorpions_defeated_25"
const FOUND := &"forgotten_shelter_found"
const BOTH := &"forgotten_shelter_both_identities"
const HUNTER := &"hunter_becomes_hunted"
const GRAVE := &"survival15_victory"

# id -> [platform_api_name, metric, goal, timing] in catalog order.
const PINNED := {
	&"first_run_completed": ["ACH_FIRST_STEPS", &"runs_completed", 1, AT_RESULT],
	&"survival_victory": ["ACH_DUNE_SURVIVOR", &"survival_victories", 1, AT_RESULT],
	&"abomination_slain": ["ACH_ABOMINATION_SLAYER", &"dune_bosses_defeated", 1, NOW],
	&"cistern_trial_cleared": ["ACH_INTO_THE_DEPTHS", &"cistern_trials_cleared", 1, NOW],
	&"thirsting_saint_defeated": ["ACH_MIRROR_BREAKER", &"optional_bosses_defeated", 1, NOW],
	&"survival_two_characters": ["ACH_SEASONED_SURVIVORS", &"survival_victory_characters", 2, AT_RESULT],
	&"survival_all_characters": ["ACH_FULL_ROSTER", &"survival_victory_characters", 3, AT_RESULT],
	&"enemies_defeated_1000": ["ACH_SAND_SWEEPER", &"enemies_defeated", 1000, NOW],
	&"runs_completed_10": ["ACH_RESTLESS_DEAD", &"runs_completed", 10, AT_RESULT],
	&"endless_ten_minutes": ["ACH_LONG_NIGHT", &"endless_best_seconds", 600, NOW],
	&"carrion_vultures_defeated_25": ["ACH_GROUNDED", &"carrion_vultures_defeated", 25, NOW],
	&"burrowing_scorpions_defeated_25": ["ACH_DUG_OUT", &"burrowing_scorpions_defeated", 25, NOW],
	&"forgotten_shelter_found": ["ACH_SOMEONE_WAS_HERE", &"forgotten_shelter_completions", 1, NOW],
	&"forgotten_shelter_both_identities": ["ACH_TWO_WAYS_HOME", &"forgotten_shelter_identities", 2, NOW],
	&"hunter_becomes_hunted": ["ACH_HUNTER_BECOMES_HUNTED", &"hunter_bosses_defeated", 1, NOW],
	&"survival15_victory": ["ACH_GRAVE_SURVIVOR", &"survival15_victories", 1, AT_RESULT],
}

# Test-only trackers and achievements (see _tracker_catalog).
const WINS := &"fixture_survival_wins"
const WALKERS := &"fixture_walker_kills"
const TYPES := &"fixture_enemy_types"
const BEST_KILLS := &"fixture_best_run_kills"
const RELICS := &"fixture_relics"
const SHRINES := &"fixture_shrines"
const TWO_WINS := &"fixture_two_wins"
const TEN_WALKERS := &"fixture_ten_walkers"
const THREE_TYPES := &"fixture_three_types"
const BEST_FIVE := &"fixture_best_five"
const THREE_RELICS := &"fixture_three_relics"
const ALTAR := &"fixture_altar_shrine"

const SECTION_MINIMUMS := {
	"contract": 110, "result_only": 14, "immediate": 15, "milestones": 10, "hunter": 25, "refusal": 15,
	"trackers": 40, "persistence": 9, "arena": 11, "teardown": 6,
}


# A reporter that records what a gameplay system reported (injection).
class RecordingReporter extends AchievementReporter:
	var calls: Array = []

	func report_kill(enemy_id: StringName, event_token: int, economy: bool = false) -> bool:
		calls.append([&"kill", enemy_id, event_token])
		return super.report_kill(enemy_id, event_token, economy)

	func report_scheduled_boss(event_token: int, economy: bool = false) -> bool:
		calls.append([&"boss", event_token])
		return super.report_scheduled_boss(event_token, economy)

	func report_hunter_victory(event_token: int, boss_id: StringName) -> bool:
		calls.append([&"hunter", boss_id, event_token])
		return super.report_hunter_victory(event_token, boss_id)

	func report_milestone(milestone_id: StringName, subject: StringName = &"") -> bool:
		calls.append([&"milestone", milestone_id, subject])
		return super.report_milestone(milestone_id, subject)

	func report_elapsed(seconds: float) -> bool:
		calls.append([&"elapsed", seconds])
		return super.report_elapsed(seconds)

	func count_of(kind: StringName) -> int:
		var total := 0
		for entry: Variant in calls:
			if (entry as Array)[0] == kind:
				total += 1
		return total


var checks := 0
var failures := 0
var section := ""
var section_checks: Dictionary = {}
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var shipped: ProgressionCatalog
# achievement id -> achievement_earned emissions.
var earned_signals: Dictionary = {}


func check(value: bool, label: String) -> void:
	checks += 1
	section_checks[section] = int(section_checks.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL [", section, "]: ", label)


func begin(section_name: String) -> void:
	section = section_name
	section_checks[section] = int(section_checks.get(section, 0))
	print("SECTION ", section_name)


func _initialize() -> void:
	run.call_deferred()


# ----------------------------------------------------------------- helpers --

func frames(count: int = 3) -> void:
	for _index in range(count):
		await process_frame


func lease(store: MemoryProfileStore = null, catalog: ProgressionCatalog = null) -> MemoryProfileStore:
	var used := store if store != null else MemoryProfileStore.new(ProfileOwner.local_owner())
	var options := {"store": used}
	if catalog != null:
		options["catalog"] = catalog
	gp.begin_debug_lease(options)
	return used


func stored(counters: Dictionary, sets: Dictionary = {}, achievements: Array = []) -> MemoryProfileStore:
	# A saved profile (as an older build wrote it): raw statistics and records.
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	var data := ProfileData.create(ProfileOwner.local_owner())
	data.revision = 3
	for key: Variant in counters:
		data.counters[String(key)] = int(counters[key])
	for key: Variant in sets:
		for entry: Variant in sets[key]:
			data.add_to_set(StringName(key), StringName(entry))
	for index in range(achievements.size()):
		data.achievements[String(achievements[index])] = index + 1
		data.grant_sequence = index + 1
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(data)
	return store


func reporter_for(mode: StringName, character: StringName = GUN, eligible: bool = true) -> AchievementReporter:
	var facts := {"character_id": character, "mode": mode, "starting_map_id": &"desert_dunes", "eligible": eligible}
	if not eligible:
		facts["taint_reason"] = "debug_fixture"
	var record: ProgressRun = gp.begin_run(facts)
	return AchievementReporter.new(record)


func finish(reporter: AchievementReporter, victory: bool, requirement: bool) -> bool:
	return reporter.run.finish({"victory": victory, "survival_requirement_met": requirement, "elapsed": 60.0, "kills": 0})


func profile() -> ProfileData:
	var current: ProfileData = gp.get_profile()
	return current


func earned(achievement_id: StringName) -> bool:
	return bool(gp.is_achievement_earned(achievement_id))


func counter(metric_id: StringName) -> int:
	return profile().get_counter(metric_id)


func metric(metric_id: StringName, subject: StringName = &"") -> int:
	return int(gp.get_metric_value(metric_id, subject))


func signals_of(achievement_id: StringName) -> int:
	return int(earned_signals.get(achievement_id, 0))


func total_signals() -> int:
	var total := 0
	for value: Variant in earned_signals.values():
		total += int(value)
	return total


func _on_earned(achievement_id: StringName) -> void:
	earned_signals[achievement_id] = signals_of(achievement_id) + 1


func file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		if not FileAccess.file_exists(path):
			result[path] = "absent"
			continue
		var context := HashingContext.new()
		context.start(HashingContext.HASH_SHA256)
		context.update(FileAccess.get_file_as_bytes(path))
		result[path] = context.finish().hex_encode()
	return result


func make_tracker(tracker_id: StringName, kind: int, timing: int, source: int, enemy_ids: Array = [],
		modes: Array = [], max_per_run: int = 1000) -> AchievementTracker:
	var tracker := AchievementTracker.new()
	tracker.id = tracker_id
	tracker.kind = kind
	tracker.timing = timing
	tracker.source = source
	tracker.enemy_ids.assign(enemy_ids)
	tracker.modes.assign(modes)
	tracker.max_per_run = max_per_run
	return tracker


func make_achievement(achievement_id: StringName, metric_id: StringName, goal: int, subject: StringName = &"") -> AchievementDefinition:
	var definition := AchievementDefinition.new()
	definition.id = achievement_id
	definition.display_name = "Fixture " + String(achievement_id)
	definition.description = "Test-only rule on " + String(metric_id)
	definition.metric = metric_id
	definition.subject = subject
	definition.goal = goal
	return definition


func _tracker_catalog() -> ProgressionCatalog:
	# The shipped rules (duplicated) plus worked tracker examples.
	var catalog := ProgressionCatalog.new()
	var list: Array[AchievementDefinition] = []
	for definition in shipped.achievements:
		list.append(definition.duplicate() as AchievementDefinition)
	list.append(make_achievement(TWO_WINS, WINS, 2))
	list.append(make_achievement(TEN_WALKERS, WALKERS, 10))
	list.append(make_achievement(THREE_TYPES, TYPES, 3))
	list.append(make_achievement(BEST_FIVE, BEST_KILLS, 5))
	list.append(make_achievement(THREE_RELICS, RELICS, 3))
	list.append(make_achievement(ALTAR, SHRINES, 1, &"altar"))
	catalog.achievements = list
	catalog.unlocks = shipped.unlocks.duplicate()
	catalog.starting_maps = shipped.starting_maps.duplicate()
	var trackers: Array[AchievementTracker] = [
		# x wins: verified Survive 5 Min wins only.
		make_tracker(WINS, ProgressMetrics.Kind.COUNTER, AT_RESULT, AchievementTracker.Source.VICTORIES, [], [SURVIVAL]),
		# x kills of a specific enemy, live.
		make_tracker(WALKERS, ProgressMetrics.Kind.COUNTER, NOW, AchievementTracker.Source.KILLS, [&"walker"]),
		# distinct ids: enemy types defeated, live.
		make_tracker(TYPES, ProgressMetrics.Kind.SET, NOW, AchievementTracker.Source.KILLS),
		# best: most kills in one run that reached its result.
		make_tracker(BEST_KILLS, ProgressMetrics.Kind.BEST, AT_RESULT, AchievementTracker.Source.KILLS),
		# a gameplay system's own fact, at most 3 per run.
		make_tracker(RELICS, ProgressMetrics.Kind.COUNTER, NOW, AchievementTracker.Source.REPORTED, [], [], 3),
		# distinct reported places, only for runs that reach their result.
		make_tracker(SHRINES, ProgressMetrics.Kind.SET, AT_RESULT, AchievementTracker.Source.REPORTED),
	]
	catalog.trackers = trackers
	return catalog


func _check_ownership(context: String) -> void:
	# Every passive with an achievement origin is owned exactly when its
	# achievement is earned (dependent ownership, no separate grant).
	var compared := 0
	for passive_id: StringName in PassiveCatalog.ids():
		var origin_achievement: StringName = PassiveCatalog.origin_achievement(passive_id)
		if origin_achievement == &"":
			continue
		compared += 1
		check(PassiveRules.is_owned(profile(), passive_id) == profile().has_achievement(origin_achievement),
			"%s: %s owned exactly with %s" % [context, passive_id, origin_achievement])
	check(compared >= 10, "%s: achievement-owned passives compared (%d)" % [context, compared])


# --------------------------------------------------------------------- run --

func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	shipped = load(CATALOG_PATH) as ProgressionCatalog
	var stamps := file_stamps()
	var progress_leases := int(gp.snapshot().leases)
	var audio_leases: int = ga.debug_persistence_leases
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gp.achievement_earned.connect(_on_earned)
	_test_contract()
	_test_result_only()
	_test_immediate()
	_test_milestones()
	_test_hunter()
	_test_refusal()
	await _test_trackers()
	await _test_persistence()
	await _test_arena()
	begin("teardown")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	if gp.achievement_earned.is_connected(_on_earned):
		gp.achievement_earned.disconnect(_on_earned)
	gp.end_debug_lease()
	check(int(gp.snapshot().leases) == progress_leases, "the progression lease is released")
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	check(int(ga.debug_persistence_leases) == audio_leases, "the audio persistence lease is released")
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	var after := file_stamps()
	for path: String in PERSISTED:
		check(String(after[path]) == String(stamps[path]), "real user file unchanged byte-for-byte: %s" % path)
	var complete := 0
	for section_name: String in SECTION_MINIMUMS.keys():
		var count := int(section_checks.get(section_name, 0))
		print("SECTION ", section_name, " checks=", count)
		if count < int(SECTION_MINIMUMS[section_name]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE ", section_name, " (", count, " < ", SECTION_MINIMUMS[section_name], ")")
		else:
			complete += 1
	print("ACHIEVEMENT FOUNDATION checks=%d failures=%d sections=%d/%d" % [checks, failures, complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 else 1)


# ---------------------------------------------------------------- contract --

func _test_contract() -> void:
	begin("contract")
	check(ProgressMetrics.Timing.IMMEDIATE == NOW and ProgressMetrics.Timing.RESULT_ONLY == AT_RESULT, "timing values")
	var ids: Array = []
	for definition in shipped.achievements:
		ids.append(definition.id)
	check(ids == PINNED.keys(), "the 16 existing ids, unchanged, in catalog order")
	lease()
	var list: Array[AchievementProgress] = gp.get_achievement_progress_list()
	check(list.size() == PINNED.size(), "one typed snapshot per achievement (%d)" % list.size())
	for index in range(mini(list.size(), ids.size())):
		var progress := list[index]
		var label := String(progress.id)
		var pin: Array = PINNED.get(progress.id, [])
		check(pin.size() == 4 and progress.id == ids[index], "snapshot in catalog order: %s" % label)
		if pin.size() != 4:
			continue
		var definition := shipped.get_achievement(progress.id)
		check(definition.platform_api_name == String(pin[0]) and progress.platform_api_name == String(pin[0]),
			"platform name kept for a later adapter: %s" % label)
		check(definition.metric == pin[1] and progress.metric == pin[1], "metric: %s" % label)
		check(definition.goal == int(pin[2]) and progress.goal == int(pin[2]), "goal: %s" % label)
		check(progress.timing == int(pin[3]) and progress.is_result_only() == (int(pin[3]) == AT_RESULT),
			"timing (immediate or result-only): %s" % label)
		check(not progress.earned and progress.value == 0 and progress.raw_value == 0 and progress.fraction() == 0.0,
			"fresh profile: 0 of the goal: %s" % label)
		check(definition.validate().is_empty() and definition.has_icon_pair(), "valid, art pair linked: %s" % label)
		var same: AchievementProgress = gp.get_achievement_progress(progress.id)
		check(same != null and same.to_dictionary() == progress.to_dictionary(), "lookup by id equals the list entry: %s" % label)
	check(gp.get_achievement_progress(&"no_such_achievement") == null, "an unknown id has no snapshot")
	check(not list.is_empty() and list[0].to_dictionary().has_all(["id", "platform_api_name", "metric", "subject", "timing",
		"raw_value", "value", "goal", "earned", "prerequisites_met"]), "a plain dictionary form for a platform mirror")
	var roster := shipped.get_achievement(ROSTER)
	var both := shipped.get_achievement(BOTH)
	check(roster.prerequisites.size() == 1 and roster.prerequisites[0] == TWO and both.prerequisites.size() == 1
		and both.prerequisites[0] == FOUND, "prerequisites unchanged")
	check(not gp.get_achievement_progress(ROSTER).prerequisites_met and gp.get_achievement_progress(TWO).prerequisites_met,
		"Full Roster waits for Seasoned Survivors")
	var idle := AchievementReporter.new()
	check(not idle.is_open() and not idle.report_kill(&"walker", 1) and not idle.report_scheduled_boss(1)
		and not idle.report_hunter_victory(1, PURSUER) and not idle.report_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL)
		and not idle.report_optional_boss(&"thirsting_saint") and not idle.report_elapsed(600.0)
		and not idle.report_progress(RELICS), "a reporter without a run refuses everything")
	check(idle.refused == 6, "every refused fact is counted (%d)" % idle.refused)
	for method_name: String in ["grant_achievement", "grant_unlock", "grant", "get_profile", "set_profile", "unlock"]:
		check(not idle.has_method(method_name), "the reporter cannot '%s'" % method_name)
	gp.end_debug_lease()


# ------------------------------------------------------------- result only --

func _test_result_only() -> void:
	begin("result_only")
	lease()
	var left := reporter_for(ENDLESS)
	check(left.report_kill(&"walker", 1), "a live kill of a run that is later left")
	left.run.abandon()
	check(counter(ProgressMetrics.RUNS_COMPLETED) == 0 and not earned(FIRST), "just before: an abandoned run is no completion")
	var first := reporter_for(ENDLESS)
	check(finish(first, false, false) and counter(ProgressMetrics.RUNS_COMPLETED) == 1 and earned(FIRST) and not earned(RESTLESS),
		"First Steps at its first result; Restless Dead not")
	check(not finish(first, false, false) and counter(ProgressMetrics.RUNS_COMPLETED) == 1, "a second result of one run is refused")
	for _index in range(8):
		finish(reporter_for(ENDLESS), false, false)
	var tenth := reporter_for(ENDLESS)
	check(counter(ProgressMetrics.RUNS_COMPLETED) == 9 and not earned(RESTLESS)
		and gp.get_achievement_progress(RESTLESS).value == 9, "just before: 9 results, the tenth run still ACTIVE")
	finish(tenth, false, false)
	check(earned(RESTLESS) and signals_of(FIRST) == 1 and signals_of(RESTLESS) == 1, "Restless Dead at 10; each signal once")
	gp.end_debug_lease()
	lease()
	check(finish(reporter_for(SURVIVAL, GUN), true, false) and counter(ProgressMetrics.SURVIVAL_VICTORIES) == 0
		and not earned(SURVIVOR), "just before: a 'victory' without the Survival requirement is no win")
	var win := reporter_for(SURVIVAL, GUN)
	check(counter(ProgressMetrics.SURVIVAL_VICTORIES) == 0 and not earned(SURVIVOR), "an ACTIVE Survival run is no win yet")
	finish(win, true, true)
	check(earned(SURVIVOR) and not earned(TWO), "Dune Survivor at 1 verified win")
	finish(reporter_for(SURVIVAL, GUN), true, true)
	check(counter(ProgressMetrics.SURVIVAL_VICTORIES) == 2 and profile().set_size(ProgressMetrics.SURVIVAL_VICTORY_CHARACTERS) == 1
		and not earned(TWO), "just before: the same character twice is 1 distinct character")
	finish(reporter_for(SURVIVAL, SCATTER), true, true)
	check(earned(TWO) and not earned(ROSTER), "Seasoned Survivors at 2 characters; Full Roster not")
	finish(reporter_for(SURVIVAL, REAPER), true, true)
	check(earned(ROSTER) and not earned(GRAVE), "Full Roster at 3 characters; Survive 5 Min never feeds Grave Survivor")
	finish(reporter_for(SURVIVAL15, GUN), false, false)
	check(counter(ProgressMetrics.SURVIVAL15_VICTORIES) == 0 and not earned(GRAVE), "just before: a lost Survive 15 Min run")
	finish(reporter_for(SURVIVAL15, GUN), true, true)
	check(earned(GRAVE) and counter(ProgressMetrics.SURVIVAL_VICTORIES) == 4, "Grave Survivor at 1 win; Survive 5 Min counters unchanged")
	finish(reporter_for(ENDLESS, GUN), true, true)
	check(counter(ProgressMetrics.SURVIVAL_VICTORIES) == 4 and counter(ProgressMetrics.SURVIVAL15_VICTORIES) == 1,
		"an Endless result is never a win")
	gp.end_debug_lease()


# --------------------------------------------------------------- immediate --

func _test_immediate() -> void:
	begin("immediate")
	lease(stored({"enemies_defeated": 998, "carrion_vultures_defeated": 23, "burrowing_scorpions_defeated": 23}))
	var live := reporter_for(ENDLESS)
	check(live.report_kill(&"carrion_vulture", 11), "a verified Carrion Vulture kill")
	check(counter(ProgressMetrics.ENEMIES_DEFEATED) == 999 and counter(ProgressMetrics.CARRION_VULTURES_DEFEATED) == 24
		and not earned(SWEEPER) and not earned(GROUNDED), "just before: 999 kills, 24 Vultures")
	check(not live.report_kill(&"carrion_vulture", 11) and counter(ProgressMetrics.CARRION_VULTURES_DEFEATED) == 24,
		"the same kill token never counts twice")
	check(live.report_kill(&"carrion_vulture", 12) and earned(GROUNDED) and earned(SWEEPER) and live.run.is_active(),
		"Grounded at 25 and Sand Sweeper at 1000, mid-run")
	check(live.report_kill(&"burrowing_scorpion", 13) and not earned(DUG_OUT), "just before: 24 Scorpions")
	check(live.report_kill(&"burrowing_scorpion", 14) and earned(DUG_OUT), "Dug Out at 25")
	check(live.report_kill(&"walker", 20) and live.report_scheduled_boss(20) and not live.report_scheduled_boss(20),
		"another scheduled boss, accepted once")
	check(counter(ProgressMetrics.SCHEDULED_BOSSES_DEFEATED) == 1 and counter(ProgressMetrics.DUNE_BOSSES_DEFEATED) == 0
		and not earned(SLAYER), "just before: a scheduled boss that is not a Desert Dunes boss")
	check(live.report_kill(PURSUER, 21) and counter(ProgressMetrics.DUNE_BOSSES_DEFEATED) == 1 and earned(SLAYER),
		"Abomination Slayer from the Gravebound Pursuer, at once")
	check(live.report_elapsed(599.9) and profile().get_best(ProgressMetrics.ENDLESS_BEST_SECONDS) == 599
		and not earned(LONG_NIGHT), "just before: 599 whole seconds")
	check(not live.report_elapsed(599.95), "no new whole second, nothing published")
	check(live.report_elapsed(600.0) and earned(LONG_NIGHT), "Long Night the moment the run timer reaches 10:00")
	check(not live.report_elapsed(30.0) and profile().get_best(ProgressMetrics.ENDLESS_BEST_SECONDS) == 600, "time never rolls back")
	live.run.abandon()
	check(earned(GROUNDED) and earned(SWEEPER) and earned(DUG_OUT) and earned(SLAYER) and earned(LONG_NIGHT)
		and counter(ProgressMetrics.RUNS_COMPLETED) == 0, "abandonment keeps every immediate award and is no completion")
	check(signals_of(GROUNDED) == 1 and signals_of(SLAYER) == 1 and signals_of(LONG_NIGHT) == 1, "each immediate signal once")
	gp.end_debug_lease()
	lease()
	var five := reporter_for(SURVIVAL)
	check(five.report_kill(&"dune_abomination", 31) and earned(SLAYER), "the Dune Abomination earns it too (Survive 5 Min)")
	five.report_elapsed(700.0)
	check(profile().get_best(ProgressMetrics.ENDLESS_BEST_SECONDS) == 0 and not earned(LONG_NIGHT), "Survival time never feeds the Endless best")
	five.run.abandon()
	gp.end_debug_lease()


# -------------------------------------------------------------- milestones --

func _test_milestones() -> void:
	begin("milestones")
	lease()
	var visit := reporter_for(ENDLESS)
	check(not earned(DEPTHS) and counter(ProgressMetrics.CISTERN_TRIALS_CLEARED) == 0, "just before: no trial cleared")
	check(visit.report_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL) and earned(DEPTHS), "Into the Depths at the verified clear")
	check(not visit.report_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL) and counter(ProgressMetrics.CISTERN_TRIALS_CLEARED) == 1,
		"the same clear never counts twice in a run")
	check(visit.report_optional_boss(&"forgotten_king") and counter(ProgressMetrics.OPTIONAL_BOSS_VICTORIES) == 1 and not earned(MIRROR),
		"just before: another optional boss")
	check(visit.report_optional_boss(&"thirsting_saint") and earned(MIRROR), "Mirror Breaker for the Thirsting Saint")
	check(not visit.report_optional_boss(&"thirsting_saint") and counter(ProgressMetrics.OPTIONAL_BOSS_VICTORIES) == 2, "the Saint once per run")
	check(not visit.report_milestone(ProgressMetrics.MILESTONE_FORGOTTEN_SHELTER, &"robot"), "an unknown shelter identity is refused")
	check(visit.report_milestone(ProgressMetrics.MILESTONE_FORGOTTEN_SHELTER, ProgressMetrics.IDENTITY_HUMAN) and earned(FOUND)
		and not earned(BOTH), "Someone Was Here at 1; just before Two Ways Home")
	check(not visit.report_milestone(ProgressMetrics.MILESTONE_FORGOTTEN_SHELTER, ProgressMetrics.IDENTITY_MUTATED)
		and profile().set_size(ProgressMetrics.FORGOTTEN_SHELTER_IDENTITIES) == 1, "one shelter reward per run")
	visit.run.abandon()
	var again := reporter_for(ENDLESS)
	check(again.report_milestone(ProgressMetrics.MILESTONE_FORGOTTEN_SHELTER, ProgressMetrics.IDENTITY_MUTATED) and earned(BOTH),
		"Two Ways Home at both identities, separate runs")
	again.run.abandon()
	check(earned(DEPTHS) and earned(MIRROR) and earned(FOUND) and counter(ProgressMetrics.RUNS_COMPLETED) == 0,
		"milestones stay committed after abandonment")
	gp.end_debug_lease()


# ------------------------------------------------------------------ hunter --

func _test_hunter() -> void:
	begin("hunter")
	lease()
	var hunt := reporter_for(ENDLESS)
	check(not hunt.report_hunter_victory(40, PURSUER), "no hunter fact without an accepted kill")
	check(not hunt.report_milestone(ProgressMetrics.MILESTONE_HUNTER, PURSUER), "the hunter fact is never a generic milestone")
	check(hunt.report_kill(PURSUER, 40), "the genuine Pursuer kill")
	check(not hunt.report_hunter_victory(40, PURSUER) and not earned(HUNTER), "just before: the kill is not yet a verified scheduled boss")
	check(hunt.report_scheduled_boss(40), "the scheduled boss of that token")
	check(not hunt.report_hunter_victory(40, &"dune_abomination") and not hunt.report_hunter_victory(41, PURSUER),
		"a wrong boss id or token is refused")
	check(not earned(HUNTER) and not profile().has_unlock(NECROPOLIS_UNLOCK), "nothing forged reached the profile")
	check(hunt.report_hunter_victory(40, PURSUER) and earned(HUNTER), "The Hunter Becomes the Hunted at the verified victory")
	check(profile().has_unlock(NECROPOLIS_UNLOCK) and bool(gp.is_starting_map_available(&"necropolis")),
		"its dependent unlock: the Necropolis")
	check(not hunt.report_hunter_victory(40, PURSUER) and counter(ProgressMetrics.HUNTER_VICTORIES) == 1 and signals_of(HUNTER) == 1,
		"once per run, one signal")
	hunt.run.abandon()
	_check_ownership("after the hunter")
	gp.end_debug_lease()
	lease()
	var five := reporter_for(SURVIVAL)
	five.report_kill(PURSUER, 50)
	five.report_scheduled_boss(50)
	check(not five.report_hunter_victory(50, PURSUER) and not earned(HUNTER), "Survive 5 Min never earns it")
	five.run.abandon()
	var fifteen := reporter_for(SURVIVAL15)
	fifteen.report_kill(PURSUER, 60)
	fifteen.report_scheduled_boss(60)
	check(fifteen.report_hunter_victory(60, PURSUER) and earned(HUNTER), "Survive 15 Min may earn it")
	fifteen.run.abandon()
	gp.end_debug_lease()


# ----------------------------------------------------------------- refusal --

func _test_refusal() -> void:
	begin("refusal")
	lease()
	var signals_before := total_signals()
	var debug := reporter_for(ENDLESS, GUN, false)
	check(debug.run.is_tainted() and not debug.is_open(), "a debug-fixture run is tainted and closed")
	debug.report_kill(&"carrion_vulture", 1)
	check(not debug.report_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL), "a debug run's milestone is refused")
	check(not debug.report_progress(RELICS, &"", 1, 1), "a debug run's tracker fact is refused")
	debug.report_elapsed(700.0)
	debug.run.finish({"victory": true, "survival_requirement_met": true, "elapsed": 700.0, "kills": 5000})
	check(counter(ProgressMetrics.ENEMIES_DEFEATED) == 0 and counter(ProgressMetrics.RUNS_COMPLETED) == 0
		and counter(ProgressMetrics.CISTERN_TRIALS_CLEARED) == 0 and profile().get_best(ProgressMetrics.ENDLESS_BEST_SECONDS) == 0
		and int(gp.get_earned_count()) == 0, "a debug run commits nothing at all")
	var bypass := reporter_for(ENDLESS)
	bypass.report_kill(&"walker", 2)
	bypass.run.taint(&"debug_bypass")
	bypass.report_kill(&"walker", 3)
	check(counter(ProgressMetrics.ENEMIES_DEFEATED) == 1 and not bypass.is_open(), "facts before a taint stay; after it nothing counts")
	check(not bypass.report_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL) and counter(ProgressMetrics.CISTERN_TRIALS_CLEARED) == 0,
		"a tainted run's milestone is refused")
	var stale := reporter_for(ENDLESS)
	var current := reporter_for(ENDLESS)
	check(not stale.is_open() and not stale.report_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL)
		and counter(ProgressMetrics.CISTERN_TRIALS_CLEARED) == 0, "a replaced run's reporter refuses")
	check(not current.report_progress(HUNTER) and not current.report_milestone(HUNTER) and not earned(HUNTER),
		"an achievement id is never a fact")
	check(not current.report_progress(ProgressMetrics.RUNS_COMPLETED, &"", 10) and counter(ProgressMetrics.RUNS_COMPLETED) == 0,
		"a built-in metric is not a reportable tracker")
	check(not bool(gp._on_run_fact(current.run, ProgressRun.KIND_MILESTONE, {"id": ProgressMetrics.MILESTONE_HUNTER, "subject": PURSUER}))
		and not earned(HUNTER), "a forged hunter delivery is refused by the service")
	check(not bool(gp._on_run_fact(stale.run, ProgressRun.KIND_RESULT, {"victory": true, "survival_requirement_met": true}))
		and counter(ProgressMetrics.RUNS_COMPLETED) == 0, "a stale run's result is refused")
	check(not bool(gp._on_run_fact(current.run, ProgressRun.KIND_TRACKER, {"id": ProgressMetrics.ENEMIES_DEFEATED, "subject": &"",
		"amount": 1000})) and counter(ProgressMetrics.ENEMIES_DEFEATED) == 1, "a forged tracker entry for a built-in metric is refused")
	check(not current.report_progress(&"Not A Valid Id") and not current.report_progress(&""), "malformed tracker ids are refused")
	check(int(gp.get_earned_count()) == 0 and total_signals() == signals_before, "no refused path granted or announced anything")
	var refused_before := current.refused
	current.report_kill(&"walker", 4)
	check(current.refused == refused_before and counter(ProgressMetrics.ENEMIES_DEFEATED) == 2, "the current run still counts genuine kills")
	current.run.abandon()
	gp.end_debug_lease()


# ---------------------------------------------------------------- trackers --

func _test_trackers() -> void:
	begin("trackers")
	var catalog := _tracker_catalog()
	check(catalog.validate(CHARACTERS).is_empty(), "the tracker catalog validates: %s" % "; ".join(catalog.validate(CHARACTERS)))
	var reserved := make_tracker(ProgressMetrics.RUNS_COMPLETED, ProgressMetrics.Kind.COUNTER, NOW, AchievementTracker.Source.REPORTED)
	check(not reserved.validate().is_empty(), "a tracker never reuses a built-in metric")
	var bookkeeping := make_tracker(&"boss_victory_characters", ProgressMetrics.Kind.SET, NOW, AchievementTracker.Source.REPORTED)
	check(not bookkeeping.validate().is_empty(), "nor a reserved bookkeeping key")
	var best_wins := make_tracker(&"fixture_bad_wins", ProgressMetrics.Kind.BEST, AT_RESULT, AchievementTracker.Source.VICTORIES)
	check(not best_wins.validate().is_empty(), "a victory tracker is never BEST")
	var live_wins := make_tracker(&"fixture_live_wins", ProgressMetrics.Kind.COUNTER, NOW, AchievementTracker.Source.VICTORIES)
	check(not live_wins.validate().is_empty(), "a victory tracker is RESULT_ONLY")
	var filtered := make_tracker(&"fixture_filtered", ProgressMetrics.Kind.COUNTER, NOW, AchievementTracker.Source.REPORTED, [&"walker"])
	check(not filtered.validate().is_empty(), "enemy filters belong to KILLS trackers")
	var broken := ProgressionCatalog.new()
	var orphan: Array[AchievementDefinition] = [make_achievement(&"fixture_orphan", &"fixture_unknown", 1)]
	broken.achievements = orphan
	var twins: Array[AchievementTracker] = [make_tracker(RELICS, ProgressMetrics.Kind.COUNTER, NOW, AchievementTracker.Source.REPORTED),
		make_tracker(RELICS, ProgressMetrics.Kind.COUNTER, NOW, AchievementTracker.Source.REPORTED)]
	broken.trackers = twins
	var problems := "; ".join(broken.validate())
	check(problems.contains("tracker fixture_relics: duplicate id") and problems.contains("unsupported metric"),
		"duplicate trackers and unknown metrics are catalog errors")
	var store := lease(null, catalog)
	var hunt := reporter_for(ENDLESS)
	for index in range(9):
		hunt.report_kill(&"walker", 100 + index)
	check(metric(WALKERS) == 9 and not earned(TEN_WALKERS), "just before: 9 Walker kills (KILLS, immediate)")
	hunt.report_kill(&"runner", 200)
	check(metric(WALKERS) == 9 and not hunt.report_kill(&"walker", 100) and metric(WALKERS) == 9,
		"another enemy and a replayed token feed nothing")
	hunt.report_kill(&"walker", 109)
	check(metric(WALKERS) == 10 and earned(TEN_WALKERS) and hunt.run.is_active(), "earned at 10, mid-run")
	check(metric(TYPES) == 2 and not earned(THREE_TYPES), "just before: 2 distinct enemy ids")
	hunt.report_kill(&"runner", 202)
	check(metric(TYPES) == 2 and metric(WALKERS) == 10, "a repeated enemy id is not distinct")
	hunt.report_kill(&"brute", 201)
	check(metric(TYPES) == 3 and earned(THREE_TYPES), "3 distinct enemy ids")
	check(not hunt.report_progress(WALKERS), "a KILLS tracker is never reported directly")
	check(hunt.report_progress(RELICS, &"", 1, 7) and metric(RELICS) == 1, "a reported relic (immediate)")
	check(not hunt.report_progress(RELICS, &"", 1, 7) and metric(RELICS) == 1, "the same event token once per run")
	check(not hunt.report_progress(RELICS, &"altar", 1, 8) and not hunt.report_progress(RELICS, &"", 0, 9),
		"a counter takes no subject and no empty amount")
	check(hunt.report_progress(RELICS, &"", 1, 10) and metric(RELICS) == 2 and not earned(THREE_RELICS), "just before: 2 relics")
	check(hunt.report_progress(RELICS, &"", 50, 11) and metric(RELICS) == 3 and earned(THREE_RELICS),
		"clamped to the per-run bound (3), earned at 3")
	check(not hunt.report_progress(RELICS, &"", 1, 12), "the per-run bound is final")
	check(hunt.report_progress(SHRINES, &"altar") and not hunt.report_progress(SHRINES, &"altar")
		and not hunt.report_progress(SHRINES, &"Bad Id"), "a distinct valid shrine once per run")
	check(metric(SHRINES, &"altar") == 0 and profile().get_best(BEST_KILLS) == 0 and not earned(ALTAR),
		"result-only facts never move mid-run")
	check(not bool(gp._on_run_fact(hunt.run, ProgressRun.KIND_TRACKER, {"id": BEST_KILLS, "subject": &"", "amount": 999}))
		and profile().get_best(BEST_KILLS) == 0, "a RESULT_ONLY tracker never commits as an immediate entry")
	hunt.run.abandon()
	check(metric(SHRINES) == 0 and profile().get_best(BEST_KILLS) == 0 and earned(TEN_WALKERS) and metric(RELICS) == 3,
		"abandonment drops result-only facts and keeps immediate ones")
	var four := reporter_for(ENDLESS)
	for index in range(4):
		four.report_kill(&"crawler", 300 + index)
	four.run.finish({"victory": false, "elapsed": 30.0, "kills": 0,
		"trackers": [{"id": BEST_KILLS, "subject": &"", "amount": 999}, {"id": RELICS, "subject": &"", "amount": 999}]})
	check(profile().get_best(BEST_KILLS) == 4 and not earned(BEST_FIVE) and metric(RELICS) == 3,
		"just before: a best of 4; a caller's own tracker list is ignored")
	var five := reporter_for(ENDLESS)
	for index in range(5):
		five.report_kill(&"crawler", 400 + index)
	check(profile().get_best(BEST_KILLS) == 4, "the next best waits for its result")
	five.run.finish({"victory": false, "elapsed": 30.0, "kills": 0})
	check(profile().get_best(BEST_KILLS) == 5 and earned(BEST_FIVE), "a best of 5 at the result")
	finish(reporter_for(ENDLESS), true, true)
	check(metric(WINS) == 0, "the wins tracker ignores modes it does not list")
	finish(reporter_for(SURVIVAL), true, false)
	check(metric(WINS) == 0, "an unverified win is no win")
	finish(reporter_for(SURVIVAL), true, true)
	check(metric(WINS) == 1 and not earned(TWO_WINS), "just before: 1 verified win")
	finish(reporter_for(SURVIVAL), true, true)
	check(metric(WINS) == 2 and earned(TWO_WINS), "2 wins")
	_check_victory_modes()
	var pilgrim := reporter_for(ENDLESS)
	pilgrim.report_progress(SHRINES, &"altar")
	pilgrim.report_progress(SHRINES, &"well")
	pilgrim.run.finish({"victory": false, "elapsed": 30.0, "kills": 0})
	check(metric(SHRINES) == 2 and metric(SHRINES, &"altar") == 1 and earned(ALTAR), "a result-only set commits at the result")
	var tainted := reporter_for(ENDLESS, GUN, false)
	tainted.report_kill(&"walker", 500)
	check(not tainted.report_progress(RELICS, &"", 1, 1) and metric(WALKERS) == 10 and metric(TYPES) == 4,
		"a tainted run feeds no tracker")
	tainted.run.abandon()
	var wins_progress: AchievementProgress = gp.get_achievement_progress(TWO_WINS)
	check(wins_progress != null and wins_progress.earned and wins_progress.timing == AT_RESULT and wins_progress.metric == WINS
		and wins_progress.raw_value == 2 and wins_progress.value == 2 and wins_progress.goal == 2, "typed progress of a tracker achievement")
	var walker_progress: AchievementProgress = gp.get_achievement_progress(TEN_WALKERS)
	check(walker_progress != null and walker_progress.timing == NOW and is_equal_approx(walker_progress.fraction(), 1.0),
		"an immediate tracker achievement")
	for achievement_id: StringName in [TWO_WINS, TEN_WALKERS, THREE_TYPES, BEST_FIVE, THREE_RELICS, ALTAR]:
		check(signals_of(achievement_id) == 1, "one signal: %s" % achievement_id)
	gp.flush_now()
	gp.end_debug_lease()
	lease(store, catalog)
	check(metric(WALKERS) == 10 and metric(TYPES) == 4 and metric(RELICS) == 3 and metric(WINS) == 2 and metric(SHRINES) == 2
		and profile().get_best(BEST_KILLS) == 5, "tracker values survive a reload")
	check(earned(TWO_WINS) and earned(TEN_WALKERS) and earned(THREE_TYPES) and earned(BEST_FIVE) and earned(THREE_RELICS)
		and earned(ALTAR) and signals_of(TWO_WINS) == 1, "and their grants, without a replayed signal")
	gp.end_debug_lease()
	await frames(1)


func _check_victory_modes() -> void:
	# UNFILTERED VICTORIES trackers (empty modes) on the pure model: only the
	# FROZEN timed modes can win. Endless, an empty or an unknown mode never
	# feeds them, even when the result claims victory AND the requirement.
	var any_wins := make_tracker(&"fixture_any_wins", ProgressMetrics.Kind.COUNTER, AT_RESULT, AchievementTracker.Source.VICTORIES)
	var any_winners := make_tracker(&"fixture_any_winners", ProgressMetrics.Kind.SET, AT_RESULT, AchievementTracker.Source.VICTORIES)
	check(any_wins.validate().is_empty() and any_winners.validate().is_empty() and any_wins.modes.is_empty()
		and any_winners.modes.is_empty() and any_wins.allows_mode(ENDLESS) and any_wins.allows_mode(&""),
		"fixture: unfiltered victory trackers accept every mode by filter")
	var definitions: Array = [any_wins, any_winners]
	var cases := [[ENDLESS, false], [&"", false], [&"sandbox_mode", false], [SURVIVAL, true], [SURVIVAL15, true]]
	for spec: Array in cases:
		var run_mode: StringName = spec[0]
		var winnable: bool = spec[1]
		var label := "'%s'" % run_mode
		var results: Array = []
		var sink := func(_run: ProgressRun, kind: StringName, payload: Dictionary) -> bool:
			if kind == ProgressRun.KIND_RESULT:
				results.append(payload.duplicate(true))
			return true
		var record := ProgressRun.new(1, {"character_id": GUN, "mode": run_mode, "starting_map_id": &"desert_dunes",
			"eligible": true}, sink, definitions)
		check(record.trackers.has_tracker(&"fixture_any_wins") and record.trackers.has_tracker(&"fixture_any_winners"),
			"%s: the unfiltered victory trackers take part" % label)
		check(record.finish({"victory": true, "survival_requirement_met": true, "elapsed": 60.0, "kills": 0,
			"trackers": [{"id": &"fixture_any_wins", "subject": &"", "amount": 7}]}) and results.size() == 1,
			"%s: the result is committed once" % label)
		var entries: Array = (results[0] as Dictionary).get("trackers", []) if results.size() == 1 else []
		var snap: Dictionary = record.trackers.snapshot()
		var wins_total := int((snap.get("fixture_any_wins", {}) as Dictionary).get("total", -1))
		var winners: Array = (snap.get("fixture_any_winners", {}) as Dictionary).get("subjects", [])
		if winnable:
			check(entries.size() == 2 and _has_entry(entries, &"fixture_any_wins", &"", 1)
				and _has_entry(entries, &"fixture_any_winners", GUN, 1),
				"%s: a verified timed win feeds the unfiltered trackers once (%s)" % [label, entries])
			check(wins_total == 1 and winners.size() == 1 and StringName(winners[0]) == GUN,
				"%s: the run ledger counts one win for its character" % label)
		else:
			check(entries.is_empty(), "%s: no victory entry in the result, whatever its flags (%s)" % [label, entries])
			check(wins_total == 0 and winners.is_empty(), "%s: the run ledger counts no win" % label)
	# Each flag alone stays no win, even in a timed mode.
	for flags: Array in [[true, false], [false, true]]:
		var lone := ProgressRun.new(2, {"character_id": GUN, "mode": SURVIVAL15, "starting_map_id": &"desert_dunes",
			"eligible": true}, func(_run: ProgressRun, _kind: StringName, _payload: Dictionary) -> bool: return true, definitions)
		lone.finish({"victory": flags[0], "survival_requirement_met": flags[1], "elapsed": 60.0, "kills": 0})
		check(int((lone.trackers.snapshot().get("fixture_any_wins", {}) as Dictionary).get("total", -1)) == 0,
			"survival15 victory=%s requirement=%s: no win" % flags)


func _has_entry(entries: Array, tracker_id: StringName, subject: StringName, amount: int) -> bool:
	for raw: Variant in entries:
		if not raw is Dictionary:
			continue
		var entry: Dictionary = raw
		if StringName(entry.get("id", &"")) == tracker_id \
				and StringName(entry.get("subject", &"")) == subject and int(entry.get("amount", 0)) == amount:
			return true
	return false


# ------------------------------------------------------------- persistence --

func _test_persistence() -> void:
	begin("persistence")
	# An old profile: statistics past several thresholds, records missing,
	# plus an id this build does not know.
	var old := stored({"runs_completed": 10, "enemies_defeated": 1500},
		{"survival_victory_characters": [GUN, SCATTER]}, ["retired_feat"])
	var signals_before := total_signals()
	gp.begin_debug_lease({"store": old, "notifications": true})
	check(int(gp.load_status) == ProfileStore.LoadStatus.LOADED, "the old profile loads")
	check(earned(FIRST) and earned(RESTLESS) and earned(SWEEPER) and earned(TWO) and not earned(ROSTER) and not earned(SURVIVOR),
		"missing records re-derived exactly from the old statistics")
	check(profile().has_achievement(&"retired_feat"), "an unknown old id is kept")
	check(old.writes == 0 and total_signals() == signals_before, "quietly: no save and no signal on load")
	check(counter(ProgressMetrics.RUNS_COMPLETED) == 10 and counter(ProgressMetrics.ENEMIES_DEFEATED) == 1500, "old statistics unchanged")
	var roster_before := signals_of(ROSTER)
	var first_before := signals_of(FIRST)
	var two_before := signals_of(TWO)
	finish(reporter_for(SURVIVAL, REAPER), true, true)
	check(earned(ROSTER) and earned(SURVIVOR) and counter(ProgressMetrics.RUNS_COMPLETED) == 11
		and signals_of(ROSTER) == roster_before + 1 and signals_of(FIRST) == first_before and signals_of(TWO) == two_before,
		"new progress completes Full Roster once; older grants are not announced again")
	gp.flush_now()
	var text := String(old.files.get(old.path_of(ProfileStore.Copy.PRIMARY), ""))
	check(text.contains("retired_feat") and text.contains(String(ROSTER)), "the save keeps the old id and adds the new record")
	_check_ownership("old profile")
	gp.end_debug_lease()
	var signals_saved := total_signals()
	gp.begin_debug_lease({"store": old, "notifications": true})
	check(earned(ROSTER) and counter(ProgressMetrics.RUNS_COMPLETED) == 11 and total_signals() == signals_saved
		and not bool(gp.banner.is_showing()), "reload: the same values, no replayed notice, no duplicate credit")
	var copy := profile().duplicate_profile()
	check((ProgressionRules.evaluate(copy, gp.get_catalog()).achievements as Array).is_empty(), "evaluation is idempotent after a reload")
	gp.end_debug_lease()
	await frames(1)


# ------------------------------------------------------------------- arena --

func _test_arena() -> void:
	begin("arena")
	var store := lease(stored({"burrowing_scorpions_defeated": 24, "enemies_defeated": 998}))
	var session: Node = root.get_node("RunSession")
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	session.selected_character = 0
	session.selected_mode = 0
	var arena: Node = load(ARENA_SCENE).instantiate()
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	var record: ProgressRun = arena.progress_run
	var own: AchievementReporter = arena.achievements()
	check(record != null and own != null and own.run == record and own.is_open(), "the Arena reports through a reporter bound to its run")
	var recorder := RecordingReporter.new(record)
	arena.achievement_reporter = recorder
	check(arena.achievements() == recorder, "an injected reporter replaces it")
	var enemy: Node = arena.director.spawn_definition(load("res://data/enemies/burrowing_scorpion.tres"), {},
		arena.player.global_position + Vector3(0, 0, -8))
	enemy.set_physics_process(false)
	enemy.take_hit(enemy.health + 1.0)
	check(recorder.count_of(&"kill") == 1 and recorder.refused == 0, "the real death reported ONE verified kill")
	check(earned(DUG_OUT) and counter(ProgressMetrics.BURROWING_SCORPIONS_DEFEATED) == 25 and counter(ProgressMetrics.ENEMIES_DEFEATED) == 999
		and not earned(SWEEPER) and record.is_active(), "Dug Out live at 25; Sand Sweeper just before (999)")
	arena.on_enemy_defeated(enemy)
	check(counter(ProgressMetrics.BURROWING_SCORPIONS_DEFEATED) == 25 and counter(ProgressMetrics.ENEMIES_DEFEATED) == 999,
		"a duplicate death callback adds nothing")
	arena.optional_boss.reward_committed.emit(&"thirsting_saint")
	check(earned(MIRROR) and recorder.count_of(&"milestone") == 1, "the optional boss signal earns Mirror Breaker through the reporter")
	var refused_before := recorder.refused
	arena.optional_boss.reward_committed.emit(&"thirsting_saint")
	check(counter(ProgressMetrics.OPTIONAL_BOSS_VICTORIES) == 1 and recorder.refused == refused_before + 1, "a replayed signal is refused")
	arena.hunter_boss.victory_committed.emit(PURSUER, 987654)
	check(recorder.count_of(&"hunter") == 1 and not earned(HUNTER) and not profile().has_unlock(NECROPOLIS_UNLOCK),
		"a hunter signal without an accepted kill token is refused")
	var encounters: Array = arena.encounters
	if not encounters.is_empty():
		(encounters[0] as Node).emit_signal(&"milestone_committed", ProgressMetrics.MILESTONE_CISTERN_TRIAL, &"")
	check(encounters.is_empty() or earned(DEPTHS), "an encounter milestone signal earns Into the Depths")
	paused = true
	arena.elapsed_time = 599.0
	arena.advance_frame(0.5)
	check(not earned(LONG_NIGHT), "just before: 599.5 s on the real clock")
	arena.advance_frame(0.6)
	check(earned(LONG_NIGHT) and recorder.count_of(&"elapsed") >= 2, "Long Night from the real Arena clock")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	check(counter(ProgressMetrics.RUNS_COMPLETED) == 0 and earned(DUG_OUT) and earned(LONG_NIGHT) and earned(MIRROR),
		"Title keeps the live awards and is no completion")
	gp.flush_now()
	gp.end_debug_lease()
	lease(store)
	check(earned(DUG_OUT) and earned(LONG_NIGHT) and earned(MIRROR) and counter(ProgressMetrics.BURROWING_SCORPIONS_DEFEATED) == 25,
		"real-scene awards survive a reload")
	gp.end_debug_lease()
	session.selected_character = saved_character
	session.selected_mode = saved_mode
