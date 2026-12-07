extends SceneTree

# ---------------------------------------------------------------------------
# MASTERY PACING: the slower character mastery curve (MasteryRules.THRESHOLDS,
# L2 100, L5 3000, L15 54300) and its preservation policy, through the pure
# models, the REAL GameProgress service (in-memory stores under leases), the
# REAL CharacterSelect loadout modal and REAL composed arenas. Headless.
#
#   curve        the documented L1..15 table, strict monotonicity, steps that
#                never shrink, every boundary (T-1 / T), clamping, negative,
#                ProfileData.MAX_VALUE and int64-max totals, the view bands of
#                every level, the retired curve is strictly faster everywhere
#   pacing       sample runs through REAL ProgressRun + UltimateCombatActivity
#                attribution (direct kills, secondary kills, qualified time,
#                scheduled bosses) committed twice through the real watermark
#                path: short failed, 5-minute Survival win, 10/15-minute
#                Endless, capped long run, AFK and Ultimate/secondary-only.
#                Run counts are DERIVED ESTIMATES, not telemetry.
#   policy       pure UltimateRules on profiles as the previous build saved
#                them: recorded grants are never revoked and never duplicated,
#                XP without a grant is judged by the new table only (no 985
#                fallback), exact 2999/3000 boundary, new profiles, huge XP,
#                character separation, codec round trip with unknown ids,
#                future schema / foreign owner refusal, backup recovery
#   service      GameProgress: loading an old-curve profile writes nothing and
#                announces nothing, views/gate, live checkpoints add XP once
#                (runtime, result, abandon), persistence restart keeps XP,
#                grants and the session loadout, the new-curve grant fires once
#                and survives restart quietly, a future-schema store is never
#                written, a corrupt primary recovers from the backup
#   menu         the real loadout modal (EN/DE/PL, 1280x720 and 640x480): the
#                recomputed level/bar band, the kept level-5 grant shown as
#                "Unlocked" below level 5, equip through real validation,
#                controller focus on the reward card, the max-level label
#   arena        real arenas: an old-curve grant equips at run start while the
#                derived level is 3, real pellet kills add direct XP without a
#                second grant or notice, an Ultimate kill earns nothing, the
#                LOST run reconciles once, Title/Restart add nothing, restart of
#                the service keeps everything; a new profile at 2999 XP crosses
#                level 5 through a real direct kill exactly once (never
#                auto-equipped) while 990 XP of another character stays locked
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a section
# below its minimum fails as "FAIL: SECTION INCOMPLETE". The summary is
# "MASTERY PACING checks=N failures=M sections=6/6".
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/mastery_pacing.gd
# All four persistence leases are taken BEFORE any scene is built; the real
# input/locale/audio/progress files are compared by SHA-256; every store is an
# in-memory MemoryProfileStore; autoloads are fetched from /root.
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const Mastery := preload("res://scripts/ultimates/mastery_rules.gd")
const Rules := preload("res://scripts/ultimates/ultimate_rules.gd")
const Activity := preload("res://scripts/ultimates/combat_activity.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const SCATTERGUNNER := 2
const REAPER := 1
const EXPECTED_TABLE := [0, 100, 700, 1700, 3000, 4800, 7300, 10500, 14400, 19000, 24400, 30600, 37600, 45500, 54300]
# Fixture totals: the previous build saved 1200 Scattergunner XP (level 5 on
# the retired curve, 985) TOGETHER with its recorded grant.
const LEGACY_XP := 1200
# Hypothetical hand-made total above the retired 985 WITHOUT a grant (no
# shipped build could save this; it proves there is no old-threshold fallback).
const UNGRANTED_OLD_XP := 990
const SECTION_MINIMUMS := {"curve": 80, "pacing": 50, "policy": 30, "service": 42, "menu": 60, "arena": 24}

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var local: ProfileOwner
var _sample_facts: Array[Dictionary] = []
var _sample_generation := 100


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin_section(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = 0
	print("SECTION ", section_name)


func end_section() -> void:
	var count := int(section_counts.get(section, 0))
	print("SECTION %s checks=%d" % [section, count])
	if count < int(SECTION_MINIMUMS.get(section, 1)):
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section, count, int(SECTION_MINIMUMS.get(section, 1))])
	else:
		sections_complete += 1


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	local = ProfileOwner.local_owner()
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	var saved_size: Vector2i = root.size
	# All four persistence leases BEFORE any scene is constructed.
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	begin_section("curve")
	_test_curve()
	end_section()
	begin_section("pacing")
	_test_pacing()
	end_section()
	begin_section("policy")
	_test_policy()
	end_section()
	begin_section("service")
	await _test_service()
	end_section()
	begin_section("menu")
	await _test_menu()
	end_section()
	begin_section("arena")
	await _test_arena()
	end_section()
	_release_inputs()
	gi._on_keyboard_mouse_activity()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	root.size = saved_size
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
	gl.set_locale_now("en")
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.3, true, false, true).timeout
	print("MASTERY PACING checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _release_inputs() -> void:
	for action: StringName in [&"shoot", &"dash", &"ultimate", &"move_left", &"move_right", &"move_forward", &"move_back"]:
		Input.action_release(action)


func _old_threshold(level: int) -> int:
	# The RETIRED curve, recomputed only for comparison.
	return roundi(100.0 * pow(float(clampi(level, 1, 15) - 1), 1.65))


func _runs_to(total: int, per_run: int) -> int:
	# Whole runs of `per_run` XP needed to reach `total` (-1 = never).
	if per_run <= 0:
		return -1
	return ceili(float(total) / float(per_run))


func _legacy_profile() -> ProfileData:
	# A profile exactly as the PREVIOUS build saved it: the Scattergunner's
	# 1200 XP crossed the retired level-5 total (985) and UltimateRules.evaluate
	# recorded the grant in the same accepted change; a boss victory recorded
	# Crossfire. Unknown ids of other versions ride along.
	var profile := ProfileData.create(local)
	profile.add_counter(Mastery.counter_key(&"scattergunner"), LEGACY_XP)
	profile.add_to_set(Rules.BOSS_VICTORY_SET, &"scattergunner")
	profile.grant_unlock(&"ultimate.crossfire")
	profile.grant_unlock(&"ultimate.dragon_breath")
	profile.add_counter(Mastery.counter_key(&"gunslinger"), UNGRANTED_OLD_XP)
	profile.grant_unlock(&"ultimate.future_option")
	profile.add_counter(&"retired_metric", 7)
	return profile


func _store_with(profile: ProfileData) -> MemoryProfileStore:
	var store := MemoryProfileStore.new(local)
	if profile != null:
		store.save_profile(profile)
	return store


func _xp(character_id: StringName) -> int:
	return int(gp.get_mastery_view(character_id).xp)


func _level(character_id: StringName) -> int:
	return int(gp.get_mastery_view(character_id).level)


func _announced() -> Dictionary:
	var banner: Node = gp.banner
	if banner == null:
		return {}
	return banner.get("announced") as Dictionary


func _ultimate_notices() -> int:
	# Ultimate notices only (runs may also earn achievements/world notices).
	var count := 0
	for key: Variant in _announced():
		if String(key).begins_with("ultimate."):
			count += 1
	return count


func _ultimate_signals(ids: Array) -> int:
	var count := 0
	for id: Variant in ids:
		if String(id).begins_with("ultimate."):
			count += 1
	return count


func _ultimate_grants() -> Dictionary:
	# The recorded Ultimate grants with their original grant sequence numbers
	# (achievements and world unlocks may add other records during a run).
	var result := {}
	var unlocks: Dictionary = gp.get_profile().unlocks
	for key: Variant in unlocks:
		if String(key).begins_with("ultimate."):
			result[String(key)] = int(unlocks[key])
	return result


# ---------------------------------------------------------------- curve --

func _test_curve() -> void:
	check(Mastery.MAX_LEVEL == 15 and Mastery.THRESHOLDS.size() == 15, "exactly 15 levels in the table")
	check(Mastery.MAX_RUN_XP == 1000 and Mastery.KILL_XP_CAP == 600 and Mastery.MINUTE_XP * Mastery.MINUTE_CAP == 100
		and Mastery.BOSS_XP * Mastery.BOSS_CAP == 300, "run XP weights and caps are unchanged (600 + 100 + 300 = 1000)")
	var previous := -1
	var previous_step := -1
	var steps_grow := true
	for level in range(1, 16):
		var value := Mastery.threshold(level)
		check(value == int(EXPECTED_TABLE[level - 1]), "L%d total is %d (%d)" % [level, int(EXPECTED_TABLE[level - 1]), value])
		check(value > previous, "L%d is strictly above L%d" % [level, level - 1])
		if level >= 2:
			var step := value - previous
			if step < previous_step:
				steps_grow = false
			previous_step = step
			check(Mastery.level_for_xp(value - 1) == level - 1 and Mastery.level_for_xp(value) == level,
				"boundary L%d: %d XP is L%d, %d XP is L%d" % [level, value - 1, level - 1, value, level])
			var old_value := _old_threshold(level)
			check(old_value < value or (level == 2 and old_value == value),
				"the retired curve (%d) was faster than the new L%d (%d); only L2 is equal" % [old_value, level, value])
		previous = value
	check(steps_grow, "per-level steps never shrink")
	check(Mastery.threshold(2) == 100 and Mastery.threshold(5) == 3000 and Mastery.threshold(15) == 54300,
		"anchors: L2 100 kept, L5 3000, L15 54300")
	check(_old_threshold(5) == 985 and _old_threshold(2) == 100, "the retired curve really had L5 985 and L2 100")
	check(Mastery.threshold(0) == 0 and Mastery.threshold(-7) == 0 and Mastery.threshold(16) == 54300
		and Mastery.threshold(999) == 54300, "threshold() clamps levels to 1..15")
	check(Mastery.level_for_xp(-1) == 1 and Mastery.level_for_xp(-9223372036854775807) == 1, "negative totals are level 1")
	check(Mastery.level_for_xp(ProfileData.MAX_VALUE) == 15 and Mastery.level_for_xp(9223372036854775807) == 15,
		"MAX_VALUE and int64-max totals are level 15")
	check(Mastery.level_for_xp(985) == 3 and Mastery.level_for_xp(1200) == 3, "old level-5 totals now derive level 3")
	# View bands of every level.
	for level in range(1, 15):
		var low := Mastery.view(Mastery.threshold(level))
		var high := Mastery.view(Mastery.threshold(level + 1) - 1)
		check(int(low.level) == level and int(low.level_floor) == Mastery.threshold(level)
			and int(low.next_threshold) == Mastery.threshold(level + 1) and not bool(low.at_max)
			and int(high.level) == level and int(high.next_threshold) == Mastery.threshold(level + 1),
			"view band of L%d is [%d, %d)" % [level, Mastery.threshold(level), Mastery.threshold(level + 1)])
	var top := Mastery.view(54300)
	check(int(top.level) == 15 and bool(top.at_max) and int(top.next_threshold) == 54300 and int(top.level_floor) == 54300,
		"view at exactly 54300 is the max level")
	var huge := Mastery.view(ProfileData.MAX_VALUE)
	check(int(huge.level) == 15 and bool(huge.at_max) and int(huge.xp) == ProfileData.MAX_VALUE
		and int(huge.next_threshold) == ProfileData.MAX_VALUE, "view of MAX_VALUE stays bounded and at max")
	var negative := Mastery.view(-50)
	check(int(negative.level) == 1 and int(negative.xp) == 0 and int(negative.next_threshold) == 100,
		"a negative total views as 0 XP, level 1, next at 100")
	check(int(huge.max_level) == 15 and int(Mastery.view(0).max_level) == 15, "views report 15 levels")


# --------------------------------------------------------------- pacing --

func _sample_sink(_run: ProgressRun, _kind: StringName, payload: Dictionary) -> bool:
	_sample_facts.append(payload.duplicate(true))
	return true


func _sample_run(spec: Dictionary) -> Dictionary:
	# One run through the REAL attribution models: UltimateCombatActivity
	# decides qualified seconds from direct hits (one every 5 active seconds
	# until `hit_until`), ProgressRun tallies direct vs secondary kills and
	# scheduled bosses and publishes cumulative XP; the facts are committed
	# TWICE through ProgressMetrics.apply_runtime with one watermark.
	_sample_facts.clear()
	_sample_generation += 1
	var run := ProgressRun.new(_sample_generation, {"character_id": &"desert_reaper", "mode": &"endless",
		"starting_map_id": &"desert_dunes"}, _sample_sink)
	var activity := Activity.new()
	var active_seconds := int(spec.get("active", 0))
	var hit_until := int(spec.get("hit_until", 0))
	var combat := bool(spec.get("combat", true))
	for second in range(active_seconds):
		if second < hit_until and second % 5 == 0:
			activity.note_direct_hit()
		activity.advance(1.0, combat)
		run.record_qualified_seconds(activity.qualified_whole_seconds())
	var token := 1
	for index in range(int(spec.get("direct", 0))):
		run.record_kill(&"walker", token, true)
		token += 1
	for index in range(int(spec.get("secondary", 0))):
		run.record_kill(&"walker", token, false)
		token += 1
	for index in range(int(spec.get("bosses", 0))):
		run.record_kill(&"dune_abomination", token, false)
		run.record_scheduled_boss(token)
		token += 1
	run.finish({"victory": bool(spec.get("victory", false)), "elapsed": float(active_seconds)})
	var profile := ProfileData.create(local)
	var watermark := {}
	for fact: Dictionary in _sample_facts:
		ProgressMetrics.apply_runtime(profile, fact, watermark)
	for fact: Dictionary in _sample_facts:
		ProgressMetrics.apply_runtime(profile, fact, watermark)
	return {"run_xp": run.mastery_xp(), "committed": profile.get_counter(Mastery.counter_key(&"desert_reaper")),
		"qualified": run.qualified_seconds, "direct": run.direct_kills, "kills": run.runtime_kills,
		"bosses": run.runtime_bosses}


func _test_pacing() -> void:
	# HYPOTHETICAL sample inputs (design estimates, NOT observed telemetry).
	# Scheduled bosses: Endless slots at 300/600/900 s, the Survival finale
	# at 300 s (data/run/standard_boss_rules.tres, BossSchedule).
	var samples := [
		{"name": "short_failed_2min", "active": 120, "hit_until": 75, "direct": 60, "bosses": 0,
			"expect_qualified": 80, "expect_xp": 70, "expect_l5": 43, "expect_l15": 776},
		{"name": "survival_win_5min", "active": 300, "hit_until": 300, "direct": 280, "bosses": 1, "victory": true,
			"expect_qualified": 300, "expect_xp": 430, "expect_l5": 7, "expect_l15": 127},
		{"name": "endless_10min", "active": 630, "hit_until": 630, "direct": 520, "bosses": 2,
			"expect_qualified": 630, "expect_xp": 820, "expect_l5": 4, "expect_l15": 67},
		{"name": "endless_15min", "active": 900, "hit_until": 900, "direct": 780, "bosses": 2,
			"expect_qualified": 900, "expect_xp": 900, "expect_l5": 4, "expect_l15": 61},
		{"name": "capped_long_run", "active": 1260, "hit_until": 1260, "direct": 1400, "bosses": 3, "victory": true,
			"expect_qualified": 1260, "expect_xp": 1000, "expect_l5": 3, "expect_l15": 55},
		{"name": "afk_near_enemies", "active": 600, "hit_until": 0, "direct": 0, "bosses": 0,
			"expect_qualified": 0, "expect_xp": 0, "expect_l5": -1, "expect_l15": -1},
		{"name": "afk_no_combat", "active": 600, "hit_until": 600, "combat": false, "direct": 0, "bosses": 0,
			"expect_qualified": 0, "expect_xp": 0, "expect_l5": -1, "expect_l15": -1},
		{"name": "ultimate_secondary_only", "active": 600, "hit_until": 0, "direct": 0, "secondary": 350, "bosses": 0,
			"expect_qualified": 0, "expect_xp": 0, "expect_l5": -1, "expect_l15": -1},
	]
	var by_name := {}
	for spec: Dictionary in samples:
		var sample_name := String(spec.name)
		var result := _sample_run(spec)
		by_name[sample_name] = result
		var run_xp := int(result.run_xp)
		var l5 := _runs_to(Mastery.threshold(5), run_xp)
		var l15 := _runs_to(Mastery.threshold(15), run_xp)
		var old_l5 := _runs_to(_old_threshold(5), run_xp)
		print("PACING ESTIMATE %s: direct=%d kills=%d qualified_s=%d bosses=%d run_xp=%d runs_to_L5=%d runs_to_L15=%d (retired curve L5: %d)"
			% [sample_name, int(result.direct), int(result.kills), int(result.qualified), int(result.bosses), run_xp, l5,
				l15, old_l5])
		check(int(result.qualified) == int(spec.expect_qualified), "%s: qualified seconds %d (expected %d)"
			% [sample_name, int(result.qualified), int(spec.expect_qualified)])
		check(run_xp == int(spec.expect_xp), "%s: run XP %d (expected %d)" % [sample_name, run_xp, int(spec.expect_xp)])
		check(run_xp == Mastery.run_xp(int(result.direct), int(result.qualified), int(result.bosses)),
			"%s: the ProgressRun total equals MasteryRules.run_xp of its inputs" % sample_name)
		check(int(result.committed) == run_xp, "%s: replayed checkpoints + result commit it exactly once (%d)"
			% [sample_name, int(result.committed)])
		check(l5 == int(spec.expect_l5) and l15 == int(spec.expect_l15), "%s: estimate %d runs to L5, %d to L15"
			% [sample_name, l5, l15])
		check(run_xp <= Mastery.MAX_RUN_XP, "%s: never above the 1000 XP cap" % sample_name)
	# Pacing goals.
	check(int(by_name.endless_10min.run_xp) > 0 and _runs_to(3000, int(by_name.endless_10min.run_xp)) >= 3
		and _runs_to(3000, int(by_name.endless_10min.run_xp)) <= 5, "a substantial 10-minute Endless run: 3-5 runs to L5")
	check(_runs_to(3000, int(by_name.endless_15min.run_xp)) >= 3 and _runs_to(3000, int(by_name.endless_15min.run_xp)) <= 5,
		"a substantial 15-minute Endless run: 3-5 runs to L5")
	check(_runs_to(3000, Mastery.MAX_RUN_XP) == 3, "even capped runs need three runs for the second Ultimate")
	check(_runs_to(_old_threshold(5), Mastery.MAX_RUN_XP) == 1, "the retired curve granted it after ONE capped run")
	check(_runs_to(54300, Mastery.MAX_RUN_XP) >= 50, "the last level needs at least 50 capped runs")
	check(int(by_name.ultimate_secondary_only.kills) == 350 and int(by_name.ultimate_secondary_only.direct) == 0,
		"Ultimate/secondary kills count as kills but never as direct mastery kills")
	check(int(by_name.capped_long_run.direct) == 1400 and int(by_name.capped_long_run.run_xp) == 1000,
		"1400 direct kills and 3 bosses still earn only the 1000 cap")
	check(int(by_name.short_failed_2min.run_xp) > 0, "a LOST short run still earns its XP")


# --------------------------------------------------------------- policy --

func _test_policy() -> void:
	var legacy := _legacy_profile()
	var sequence := legacy.grant_sequence
	var unlock_count := legacy.unlocks.size()
	check(Rules.mastery_level(legacy, &"scattergunner") == 3, "1200 XP (old level 5) now derives level 3")
	check(not Rules.requirement_met(legacy, &"dragon_breath") and Rules.is_unlocked(legacy, &"dragon_breath"),
		"the live rule is no longer met, the RECORDED grant keeps Dragon Breath unlocked")
	check(Rules.is_unlocked(legacy, &"crossfire"), "the boss grant stays unlocked")
	check(Rules.evaluate(legacy).is_empty() and legacy.grant_sequence == sequence and legacy.unlocks.size() == unlock_count,
		"evaluating the old profile grants, revokes and reorders nothing")
	check(Rules.mastery_level(legacy, &"gunslinger") == 3 and not Rules.is_unlocked(legacy, &"gravity_core"),
		"990 XP without a recorded grant: level 3, Gravity Core locked (no 985 fallback)")
	check(not legacy.has_unlock(&"ultimate.gravity_core"), "no grant was created for the ungranted old total")
	# New XP for the old-curve character: no duplicate grant, no revocation.
	var watermark := {}
	check(Rules.apply_runtime(legacy, {"character_id": &"scattergunner", "mastery_xp": 500}, watermark),
		"a new run adds XP to the old counter")
	check(legacy.get_counter(&"mastery_xp.scattergunner") == 1700 and Rules.mastery_level(legacy, &"scattergunner") == 4,
		"1200 + 500 = 1700 XP: level 4")
	check(Rules.evaluate(legacy).is_empty() and legacy.grant_sequence == sequence, "no second Dragon Breath grant")
	# The ungranted old total is judged by the NEW table only.
	for run_index in range(2):
		var capped := {}
		Rules.apply_runtime(legacy, {"character_id": &"gunslinger", "mastery_xp": 1000}, capped)
	check(legacy.get_counter(&"mastery_xp.gunslinger") == 2990 and Rules.evaluate(legacy).is_empty()
		and not Rules.is_unlocked(legacy, &"gravity_core"), "2990 XP: still locked, nothing granted early")
	var last := {}
	Rules.apply_runtime(legacy, {"character_id": &"gunslinger", "mastery_xp": 9}, last)
	check(legacy.get_counter(&"mastery_xp.gunslinger") == 2999 and not Rules.is_unlocked(legacy, &"gravity_core"),
		"2999 XP: one short")
	Rules.apply_runtime(legacy, {"character_id": &"gunslinger", "mastery_xp": 10}, last)
	check(legacy.get_counter(&"mastery_xp.gunslinger") == 3000, "the watermark added only the 1 XP delta")
	var granted := Rules.evaluate(legacy)
	check(granted.size() == 1 and StringName(granted[0]) == &"gravity_core" and legacy.has_unlock(&"ultimate.gravity_core"),
		"exactly 3000 XP grants Gravity Core once")
	check(Rules.evaluate(legacy).is_empty(), "a repeated evaluation grants nothing")
	check(not Rules.is_unlocked(legacy, &"sun_lance"), "mastery never grants the boss option")
	# A new profile follows the new policy from creation.
	var fresh := ProfileData.create(local)
	check(Rules.mastery_level(fresh, &"desert_reaper") == 1 and Rules.evaluate(fresh).is_empty(), "a new profile is level 1")
	Rules.apply_runtime(fresh, {"character_id": &"desert_reaper", "mastery_xp": 985}, {})
	check(Rules.mastery_level(fresh, &"desert_reaper") == 3 and Rules.evaluate(fresh).is_empty()
		and not Rules.is_unlocked(fresh, &"last_harvest"), "985 new XP on a new profile is level 3 and grants nothing")
	Rules.apply_runtime(fresh, {"character_id": &"desert_reaper", "mastery_xp": 1000}, {})
	Rules.apply_runtime(fresh, {"character_id": &"desert_reaper", "mastery_xp": 1000}, {})
	check(fresh.get_counter(&"mastery_xp.desert_reaper") == 2985 and not Rules.is_unlocked(fresh, &"last_harvest"),
		"2985 XP across three runs: still locked")
	Rules.apply_runtime(fresh, {"character_id": &"desert_reaper", "mastery_xp": 15}, {})
	check(_same(Rules.evaluate(fresh), [&"last_harvest"]), "3000 XP grants Last Harvest once")
	check(not Rules.is_unlocked(fresh, &"gravity_core") and not Rules.is_unlocked(fresh, &"dragon_breath")
		and fresh.get_counter(&"mastery_xp.gunslinger") == 0, "character separation: no other character gained anything")
	# Huge totals.
	var huge := ProfileData.create(local)
	huge.add_counter(Mastery.counter_key(&"scattergunner"), ProfileData.MAX_VALUE)
	check(Rules.apply_runtime(huge, {"character_id": &"scattergunner", "mastery_xp": 1000}, {}) == false
		and huge.get_counter(&"mastery_xp.scattergunner") == ProfileData.MAX_VALUE, "a saturated counter never overflows")
	check(Rules.mastery_level(huge, &"scattergunner") == 15 and _same(Rules.evaluate(huge), [&"dragon_breath"]),
		"a saturated counter is level 15 and grants the mastery option once")
	check(Rules.evaluate(huge).is_empty(), "and never again")
	check(not Rules.apply_runtime(huge, {"character_id": &"scattergunner", "mastery_xp": -5}, {})
		and not Rules.apply_runtime(huge, {"character_id": &"scattergunner", "mastery_xp": "999"}, {})
		and not Rules.apply_runtime(huge, {"character_id": &"scattergunner", "mastery_xp": NAN}, {}),
		"negative, string and NaN run XP add nothing")
	# Codec round trip of the old profile.
	var original := _legacy_profile()
	var text := ProfileCodec.encode(original)
	var decoded := ProfileCodec.decode(text, local)
	var copy := decoded.profile as ProfileData
	check(int(decoded.status) == ProfileCodec.Status.OK and copy != null and copy.equals(original),
		"the old profile round-trips exactly (schema %d)" % ProfileCodec.SCHEMA_VERSION)
	check(copy.get_counter(&"mastery_xp.scattergunner") == LEGACY_XP and copy.has_unlock(&"ultimate.dragon_breath")
		and Rules.is_unlocked(copy, &"dragon_breath") and Rules.mastery_level(copy, &"scattergunner") == 3,
		"after decoding: the XP counter exact, the grant kept, level 3")
	check(copy.has_unlock(&"ultimate.future_option") and copy.get_counter(&"retired_metric") == 7,
		"unknown ids of other versions survive")
	check(ProfileCodec.SCHEMA_VERSION == 1, "no schema change")
	check(int(ProfileCodec.decode(text.replace("\"schema_version\": 1", "\"schema_version\": 2"), local).status)
		== ProfileCodec.Status.FUTURE_SCHEMA, "a future schema is refused")
	check(int(ProfileCodec.decode(text, ProfileOwner.for_account("steam", "76561190000000002")).status)
		== ProfileCodec.Status.FOREIGN_OWNER, "a foreign owner is refused")
	var damaged := ProfileCodec.decode(text.left(int(text.length() * 0.4)), local)
	check(damaged.profile == null and int(damaged.status) == ProfileCodec.Status.INVALID, "a truncated file never yields a grant")
	# Store recovery: a corrupt primary falls back to the backup copy.
	var store := MemoryProfileStore.new(local)
	check(store.save_profile(original) == OK and store.save_profile(original) == OK, "two saves rotate a backup")
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = "{\"format\": broken"
	var loaded := store.load_profile()
	var recovered := loaded.profile as ProfileData
	check(int(loaded.status) == ProfileStore.LoadStatus.RECOVERED and recovered.get_counter(&"mastery_xp.scattergunner") == LEGACY_XP
		and recovered.has_unlock(&"ultimate.dragon_breath"), "the backup restores the XP and the grant")


func _same(actual: Array, expected: Array) -> bool:
	if actual.size() != expected.size():
		return false
	for index in range(actual.size()):
		if StringName(actual[index]) != StringName(expected[index]):
			return false
	return true


# -------------------------------------------------------------- service --

func _test_service() -> void:
	var store := _store_with(_legacy_profile())
	var writes_before_load: int = store.writes
	var announced_before: int = gp.ultimates_unlocked
	gp.begin_debug_lease({"store": store, "notifications": true})
	var unlocked_ids: Array[StringName] = []
	var listener := func(unlock_id: StringName) -> void: unlocked_ids.append(unlock_id)
	gp.unlock_granted.connect(listener)
	await frames(3)
	check(int(gp.load_status) == ProfileStore.LoadStatus.LOADED, "the old-curve profile loads normally")
	check(store.writes == writes_before_load and not bool(gp.dirty), "loading writes nothing (no migration save)")
	check(_announced().is_empty() and int(gp.ultimates_unlocked) == announced_before and unlocked_ids.is_empty(),
		"loading announces no historical grant")
	check(_xp(&"scattergunner") == LEGACY_XP and _level(&"scattergunner") == 3, "the XP counter is exact; the derived level is 3")
	var view: Dictionary = gp.get_mastery_view(&"scattergunner")
	check(int(view.level_floor) == 700 and int(view.next_threshold) == 1700 and not bool(view.at_max),
		"the view band is [700, 1700)")
	check(bool(gp.is_ultimate_unlocked(&"dragon_breath")) and bool(gp.is_ultimate_unlocked(&"crossfire")),
		"both recorded grants stay unlocked")
	check(gp.resolve_ultimate(&"scattergunner", &"dragon_breath") == &"dragon_breath",
		"the loadout gate resolves the kept grant below level 5")
	var views: Array = gp.get_ultimate_views(&"scattergunner")
	check(views.size() == 2 and bool(views[1].unlocked) and StringName(views[1].id) == &"dragon_breath",
		"the ultimate views report the kept grant as unlocked")
	check(not bool(gp.is_ultimate_unlocked(&"gravity_core")) and gp.resolve_ultimate(&"gunslinger", &"gravity_core") == &"",
		"990 XP without a grant stays locked (no old-threshold fallback)")
	check(_level(&"gunslinger") == 3, "990 XP derives level 3")
	session.set_ultimate(SCATTERGUNNER, &"dragon_breath")
	# A live run adds XP exactly once and grants nothing twice.
	var grants := _ultimate_grants()
	check(grants.size() == 3 and grants.has("ultimate.dragon_breath") and grants.has("ultimate.crossfire")
		and grants.has("ultimate.future_option"), "the loaded Ultimate grants are exactly the saved ones")
	var run: ProgressRun = gp.begin_run({"character_id": &"scattergunner", "mode": &"endless",
		"starting_map_id": &"desert_dunes", "eligible": true})
	for token in range(50):
		run.record_kill(&"walker", 100 + token, true)
	run.record_qualified_seconds(125)
	check(_xp(&"scattergunner") == LEGACY_XP + 70, "50 kills + 2 qualified minutes checkpointed (1270)")
	check(_ultimate_grants() == grants and _ultimate_signals(unlocked_ids) == 0 and _ultimate_notices() == 0
		and int(gp.ultimates_unlocked) == announced_before, "no duplicate Ultimate grant or notice from new XP")
	check(run.finish({"victory": false, "kills": run.runtime_kills, "elapsed": 140.0}), "the LOST run finishes")
	check(_xp(&"scattergunner") == LEGACY_XP + 70, "the result reconciliation adds nothing twice")
	await frames(4)
	check(store.writes > writes_before_load, "the accepted result was saved")
	check(bool(gp.flush_now()), "nothing pending")
	# Persistence restart: a new lease on the SAME store reloads from disk.
	gp.unlock_granted.disconnect(listener)
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store, "notifications": true})
	gp.unlock_granted.connect(listener)
	await frames(2)
	check(_xp(&"scattergunner") == LEGACY_XP + 70 and _level(&"scattergunner") == 3, "after restart: 1270 XP, level 3")
	check(_ultimate_grants() == grants, "after restart: the Ultimate grants are kept with their original sequence numbers")
	check(gp.get_profile().has_unlock(&"ultimate.future_option") and gp.get_profile().get_counter(&"retired_metric") == 7,
		"after restart: unknown ids preserved")
	check(gp.resolve_ultimate(&"scattergunner", session.get_ultimate(SCATTERGUNNER)) == &"dragon_breath",
		"after restart: the selected session loadout still resolves")
	unlocked_ids.clear()
	check(_announced().is_empty(), "after restart: no notice of any kind on load")
	var copy := ProfileCodec.decode(ProfileCodec.encode(gp.get_profile()), local).profile as ProfileData
	check(copy != null and Rules.evaluate(copy).is_empty() and Rules.evaluate(copy).is_empty(),
		"repeated evaluation of the reloaded profile grants nothing")
	# The ungranted old total crosses the NEW threshold through live runs.
	for run_index in range(2):
		var capped: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "eligible": true})
		for token in range(600):
			capped.record_kill(&"walker", 1000 + token, true)
		capped.record_qualified_seconds(600)
		for boss in range(3):
			capped.record_kill(&"dune_abomination", 5000 + boss, true)
			capped.record_scheduled_boss(5000 + boss)
		check(capped.mastery_xp() == Mastery.MAX_RUN_XP, "capped run %d earns 1000 XP" % (run_index + 1))
		capped.finish({"victory": true, "kills": capped.runtime_kills, "bosses_defeated": 3, "elapsed": 1000.0})
	check(_xp(&"gunslinger") == 2990 and not bool(gp.is_ultimate_unlocked(&"gravity_core")),
		"990 + 2 x 1000 = 2990 XP: Gravity Core still locked")
	check(unlocked_ids.count(&"ultimate.sun_lance") == 1, "the boss victory granted Sun Lance once")
	var crossing: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "eligible": true})
	for token in range(9):
		crossing.record_kill(&"walker", 7000 + token, true)
	check(_xp(&"gunslinger") == 2999 and not bool(gp.is_ultimate_unlocked(&"gravity_core")), "2999 XP: locked")
	crossing.record_kill(&"walker", 7100, true)
	check(_xp(&"gunslinger") == 3000 and bool(gp.is_ultimate_unlocked(&"gravity_core"))
		and gp.get_profile().has_unlock(&"ultimate.gravity_core"), "3000 XP: Gravity Core granted live")
	check(unlocked_ids.count(&"ultimate.gravity_core") == 1 and _announced().has(&"ultimate.gravity_core"),
		"the new grant is announced once")
	for token in range(20):
		crossing.record_kill(&"walker", 7200 + token, true)
	crossing.finish({"victory": false, "kills": crossing.runtime_kills, "elapsed": 60.0})
	check(unlocked_ids.count(&"ultimate.gravity_core") == 1 and _xp(&"gunslinger") == 3020,
		"more XP and the result: no second grant, XP once")
	check(session.get_ultimate(0) != &"gravity_core", "nothing equipped automatically")
	check(_xp(&"scattergunner") == LEGACY_XP + 70 and _xp(&"desert_reaper") == 0, "other characters unchanged")
	var abandoned: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"survival", "eligible": true})
	for token in range(5):
		abandoned.record_kill(&"walker", 8000 + token, true)
	check(abandoned.abandon() and _xp(&"gunslinger") == 3025, "an abandoned run keeps its checkpointed XP once")
	var tainted: ProgressRun = gp.begin_run({"character_id": &"desert_reaper", "eligible": false, "taint_reason": "debug_fixture"})
	for token in range(50):
		tainted.record_kill(&"walker", 9000 + token, true)
	tainted.abandon()
	check(_xp(&"desert_reaper") == 0, "a tainted run earns nothing")
	await frames(4)
	check(bool(gp.flush_now()), "everything saved")
	gp.unlock_granted.disconnect(listener)
	gp.end_debug_lease()
	unlocked_ids.clear()
	gp.begin_debug_lease({"store": store, "notifications": true})
	gp.unlock_granted.connect(listener)
	await frames(2)
	check(_xp(&"gunslinger") == 3025 and _level(&"gunslinger") == 5 and gp.get_profile().has_unlock(&"ultimate.gravity_core"),
		"after a second restart: 3025 XP, level 5, grant kept")
	check(unlocked_ids.is_empty() and _announced().is_empty(), "no startup notice for the grant earned earlier")
	gp.unlock_granted.disconnect(listener)
	gp.end_debug_lease()
	# A brand-new profile through the service.
	gp.begin_debug_lease({"store": MemoryProfileStore.new(local)})
	check(int(gp.load_status) == ProfileStore.LoadStatus.EMPTY and _level(&"desert_reaper") == 1, "a new profile starts at level 1")
	var first: ProgressRun = gp.begin_run({"character_id": &"desert_reaper", "mode": &"endless", "eligible": true})
	for token in range(100):
		first.record_kill(&"walker", 100 + token, true)
	check(_level(&"desert_reaper") == 2 and _xp(&"desert_reaper") == 100, "100 XP: level 2 as before")
	for token in range(885):
		first.record_kill(&"walker", 1000 + token, true)
	check(_xp(&"desert_reaper") == 600 and _level(&"desert_reaper") == 2, "kill XP caps at 600 per run")
	first.abandon()
	check(not bool(gp.is_ultimate_unlocked(&"last_harvest")), "nothing unlocked at 600 XP")
	gp.end_debug_lease()
	# A future-schema store is read-only and never written.
	var future_store := MemoryProfileStore.new(local)
	future_store.files[future_store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(_legacy_profile()).replace(
		"\"schema_version\": 1", "\"schema_version\": 4")
	var future_text: String = future_store.files[future_store.path_of(ProfileStore.Copy.PRIMARY)]
	gp.begin_debug_lease({"store": future_store})
	check(bool(gp.is_read_only()) and not bool(gp.is_ultimate_unlocked(&"dragon_breath")), "a future schema is read-only, never interpreted")
	var guarded: ProgressRun = gp.begin_run({"character_id": &"scattergunner", "eligible": true})
	for token in range(30):
		guarded.record_kill(&"walker", 100 + token, true)
	guarded.abandon()
	await frames(3)
	check(future_store.writes == 0 and String(future_store.files[future_store.path_of(ProfileStore.Copy.PRIMARY)]) == future_text,
		"the future file is never written")
	gp.end_debug_lease()
	# A corrupt primary recovers from the backup through the service.
	var damaged_store := MemoryProfileStore.new(local)
	damaged_store.save_profile(_legacy_profile())
	damaged_store.save_profile(_legacy_profile())
	damaged_store.files[damaged_store.path_of(ProfileStore.Copy.PRIMARY)] = "not json"
	gp.begin_debug_lease({"store": damaged_store})
	check(int(gp.load_status) == ProfileStore.LoadStatus.RECOVERED and _xp(&"scattergunner") == LEGACY_XP
		and bool(gp.is_ultimate_unlocked(&"dragon_breath")), "the backup restores XP and the kept grant")
	gp.end_debug_lease()


# ----------------------------------------------------------------- menu --

func _test_menu() -> void:
	var store := _store_with(_legacy_profile())
	gp.begin_debug_lease({"store": store})
	var writes_before: int = store.writes
	for dimensions: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
		if DisplayServer.get_name() != "headless":
			DisplayServer.window_set_size(dimensions)
		root.size = dimensions
		for locale: String in ["en", "de", "pl"]:
			gl.set_locale_now(locale)
			await frames()
			session.selected_character = SCATTERGUNNER
			session.set_ultimate(SCATTERGUNNER, &"")
			change_scene_to_file(SELECT_SCENE)
			await frames(8)
			var menu: Control = current_scene
			menu.call("_select_character", SCATTERGUNNER)
			menu.call("_open_loadout")
			await frames(3)
			var dialog: Control = menu.loadout_modal
			var tag := "%s %dx%d" % [locale, dimensions.x, dimensions.y]
			check(dialog.visible, "%s: the modal opens" % tag)
			check(dialog.mastery_label.text == LocText.tr_format("Mastery level {level} / {max}", {"level": 3, "max": 15}),
				"%s: recomputed level 3 / 15 (%s)" % [tag, dialog.mastery_label.text])
			check(is_equal_approx(dialog.xp_bar.min_value, 700.0) and is_equal_approx(dialog.xp_bar.max_value, 1700.0)
				and is_equal_approx(dialog.xp_bar.value, 1200.0), "%s: the bar shows 1200 inside [700, 1700]" % tag)
			check(dialog.xp_label.text == LocText.tr_format("Mastery XP: {xp} / {next}", {"xp": 1200, "next": 1700}),
				"%s: XP label 1200 / 1700" % tag)
			var reward: String = dialog.reward_labels[4].text
			check(reward.contains(String(menu.call("_ultimate_name", &"dragon_breath")))
				and reward.contains(LocText.translate("Unlocked")) and not reward.contains(LocText.translate("Not reached")),
				"%s: level-5 card names Dragon Breath and shows the kept grant as Unlocked" % tag)
			check(dialog.reward_labels[2].text.contains(LocText.translate("Level reached"))
				and dialog.reward_labels[3].text.contains(LocText.translate("Not reached")),
				"%s: level 3 reached, level 4 not reached" % tag)
			check(not bool(menu.call("is_ultimate_locked", &"dragon_breath"))
				and dialog.option_labels[2].text.begins_with(String(menu.call("_ultimate_name", &"dragon_breath")))
				and dialog.option_labels[2].text != LocText.tr_format("{name} (locked)",
					{"name": String(menu.call("_ultimate_name", &"dragon_breath"))}),
				"%s: the option card shows Dragon Breath unlocked" % tag)
			dialog.option_buttons[2].emit_signal("pressed")
			check(session.get_ultimate(SCATTERGUNNER) == &"dragon_breath", "%s: equips through the real gate" % tag)
			var visible_rect := root.get_visible_rect().grow(1)
			check(visible_rect.encloses(dialog.panel.get_global_rect()) and visible_rect.encloses(dialog.done_button.get_global_rect()),
				"%s: panel and Done inside the viewport" % tag)
			dialog.reward_cards[4].grab_focus()
			await frames(2)
			check(root.gui_get_focus_owner() == dialog.reward_cards[4]
				and dialog.reward_cards[4].tooltip_text.contains(LocText.translate("Unlocked")),
				"%s: controller focus reaches the level-5 card with its status" % tag)
			menu.call("_close_loadout")
			check(not dialog.visible, "%s: closes" % tag)
	# The max-level label (another character, same lease).
	gl.set_locale_now("en")
	gp.get_profile().add_counter(Mastery.counter_key(&"desert_reaper"), Mastery.threshold(15) + 77)
	var menu_max: Control = current_scene
	menu_max.call("_select_character", REAPER)
	menu_max.call("_open_loadout")
	await frames(3)
	var max_dialog: Control = menu_max.loadout_modal
	check(max_dialog.mastery_label.text == LocText.tr_format("Mastery level {level} / {max}", {"level": 15, "max": 15}),
		"max: level 15 / 15")
	check(max_dialog.xp_label.text == LocText.tr_format("Mastery XP: {xp} (highest level)", {"xp": 54377}),
		"max: the highest-level XP label")
	check(is_equal_approx(max_dialog.xp_bar.value, max_dialog.xp_bar.max_value), "max: the bar is full")
	check(max_dialog.reward_labels[14].text.contains(LocText.translate("Level reached")), "max: level 15 reached")
	menu_max.call("_close_loadout")
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	check(store.writes == writes_before, "the menu never writes the profile")
	root.size = Vector2i(1280, 720)
	gp.end_debug_lease()


# ---------------------------------------------------------------- arena --

func _new_arena(character_index: int, ultimate_id: StringName) -> Node:
	_release_inputs()
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	session.set_ultimate(character_index, ultimate_id)
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 4141)
	arena.set("upgrade_seed", 4242)
	arena.set("area_seed", 77)
	for property in ["loot_seed", "boss_seed", "oasis_seed", "mutation_seed"]:
		arena.set(property, 4343)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func _spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float = 1.0, xp: int = 0) -> Node3D:
	var hero: Node3D = arena.player
	var enemy: Node3D = arena.director.spawn_definition(load(path), {"health_multiplier": health_multiplier,
		"xp_reward": xp, "elite": false}, hero.global_position + offset)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
	return enemy


func _fire_volley(arena: Node) -> void:
	gi._on_pad_activity(4)
	arena.player.stick_aim_direction = Vector3.RIGHT
	for index in range(5):
		_spawn(arena, WALKER, Vector3(3.0, 0.0, -1.0 + float(index) * 0.5), 1.0, 1)
	# A distant living enemy keeps combat ACTIVE after the walkers fell.
	_spawn(arena, TANK, Vector3(-12.0, 0.0, 0.0), 50.0)
	await physics(2)
	arena.player.shot_cooldown = 0.0
	arena.player._perform_attack(Vector3.RIGHT)
	await physics(20)


func _test_arena() -> void:
	# 1. An old-curve grant in a real run.
	var store := _store_with(_legacy_profile())
	gp.begin_debug_lease({"store": store, "notifications": true})
	var unlocked_ids: Array[StringName] = []
	var listener := func(unlock_id: StringName) -> void: unlocked_ids.append(unlock_id)
	gp.unlock_granted.connect(listener)
	var grants := _ultimate_grants()
	var arena: Node = await _new_arena(SCATTERGUNNER, &"dragon_breath")
	check(StringName(arena.ultimates.loadout) == &"dragon_breath" and bool(arena.ultimates.is_equipped()),
		"the kept grant equips at run start while the derived level is %d" % _level(&"scattergunner"))
	check(_level(&"scattergunner") == 3, "derived level 3 during the run")
	await _fire_volley(arena)
	var direct: int = arena.progress_run.direct_kills
	check(direct >= 1, "real pellets made direct kills (%d)" % direct)
	check(_xp(&"scattergunner") == LEGACY_XP + direct, "the direct kills were checkpointed onto the old counter (%d)"
		% _xp(&"scattergunner"))
	check(_ultimate_signals(unlocked_ids) == 0 and _ultimate_grants() == grants and _ultimate_notices() == 0,
		"no duplicate grant or notice for the kept Ultimate")
	# An Ultimate kill earns no mastery XP.
	var victim := _spawn(arena, WALKER, Vector3(-3.0, 0.0, 0.0), 1.0, 1)
	await physics(2)
	var xp_before := _xp(&"scattergunner")
	var direct_before: int = arena.progress_run.direct_kills
	var kills_before: int = arena.progress_run.runtime_kills
	arena.ultimates.context.strike(victim, 99.0, DamageSource.ULTIMATE)
	var cause: int = victim.get("death_cause")
	await physics(3)
	check(cause == DamageSource.ULTIMATE and int(arena.progress_run.runtime_kills) == kills_before + 1,
		"the Ultimate kill went through the one kill pipeline")
	check(int(arena.progress_run.direct_kills) == direct_before and _xp(&"scattergunner") == xp_before,
		"the Ultimate kill earned no direct mastery XP")
	await physics(steps(2.1))
	var qualified: int = arena.progress_run.qualified_seconds
	check(qualified >= 2, "active seconds after the direct hit qualified (%d)" % qualified)
	arena.finish_run(false, &"hit")
	await frames(6)
	var after_result := _xp(&"scattergunner")
	check(after_result == LEGACY_XP + Mastery.run_xp(direct, int(arena.progress_run.qualified_seconds), 0),
		"the LOST run reconciles once (%d)" % after_result)
	arena.toggle_pause()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(_xp(&"scattergunner") == after_result, "Title adds nothing")
	var again: Node = await _new_arena(SCATTERGUNNER, session.get_ultimate(SCATTERGUNNER))
	check(StringName(again.ultimates.loadout) == &"dragon_breath", "the next run keeps the selected loadout")
	again.toggle_pause()
	again.leave_paused_run(true)
	await frames(8)
	check(_xp(&"scattergunner") == after_result, "Restart adds nothing")
	check(StringName(current_scene.ultimates.loadout) == &"dragon_breath", "the restarted run keeps the loadout")
	current_scene.toggle_pause()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	check(_ultimate_signals(unlocked_ids) == 0 and _ultimate_grants() == grants, "the whole session granted no Ultimate")
	check(bool(gp.flush_now()), "saved")
	gp.unlock_granted.disconnect(listener)
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store, "notifications": true})
	check(_xp(&"scattergunner") == after_result and gp.get_profile().has_unlock(&"ultimate.dragon_breath")
		and gp.resolve_ultimate(&"scattergunner", session.get_ultimate(SCATTERGUNNER)) == &"dragon_breath",
		"service restart: XP, grant and selected loadout survive")
	check(_announced().is_empty(), "service restart: no notice")
	gp.end_debug_lease()
	# 2. A new-curve grant through a real direct kill.
	var fresh := ProfileData.create(local)
	fresh.add_counter(Mastery.counter_key(&"scattergunner"), 2999)
	fresh.add_counter(Mastery.counter_key(&"gunslinger"), UNGRANTED_OLD_XP)
	var fresh_store := _store_with(fresh)
	gp.begin_debug_lease({"store": fresh_store, "notifications": true})
	unlocked_ids.clear()
	gp.unlock_granted.connect(listener)
	check(not bool(gp.is_ultimate_unlocked(&"dragon_breath")) and _level(&"scattergunner") == 4, "2999 XP: level 4, locked")
	var crossing: Node = await _new_arena(SCATTERGUNNER, &"dragon_breath")
	check(StringName(crossing.ultimates.loadout) == &"", "a locked request starts the run with NONE")
	await _fire_volley(crossing)
	var crossing_direct: int = crossing.progress_run.direct_kills
	check(crossing_direct >= 1 and _xp(&"scattergunner") == 2999 + crossing_direct, "real direct kills crossed 3000 XP")
	check(_level(&"scattergunner") == 5 and bool(gp.is_ultimate_unlocked(&"dragon_breath")), "level 5 unlocks Dragon Breath")
	# REWARD PRESENTATION (intentional presentation change): a grant of the
	# live Arena's own run is announced by its rich reveal (queued for the
	# next safe frame, then marked as announced) instead of the banner.
	var revealed: bool = (crossing.reward_reveal.queue as Object).call("has_key", "unlock:ultimate.dragon_breath")
	check(unlocked_ids.count(&"ultimate.dragon_breath") == 1 and (_announced().has(&"ultimate.dragon_breath") or revealed),
		"announced exactly once")
	check(StringName(crossing.ultimates.loadout) == &"", "the frozen run loadout is not changed mid-run")
	crossing.finish_run(false, &"hit")
	await frames(6)
	check(unlocked_ids.count(&"ultimate.dragon_breath") == 1, "the result grants nothing twice")
	check(not bool(gp.is_ultimate_unlocked(&"gravity_core")) and _xp(&"gunslinger") == UNGRANTED_OLD_XP,
		"990 Gunslinger XP stays locked and unchanged")
	crossing.toggle_pause()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(8)
	gp.unlock_granted.disconnect(listener)
	gp.end_debug_lease()
