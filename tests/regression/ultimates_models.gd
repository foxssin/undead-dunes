extends SceneTree

# ---------------------------------------------------------------------------
# ULTIMATES MODELS: the pure models and services of the Unlockable Ultimates
# patch, without gameplay scenes. Headless.
#
#   catalog      six options, two per character in slot order, unlock rules,
#                the prototype numbers of Umsetzung-v1 (central table), copies
#                never alias the shared table, EN/DE/PL texts present
#   charge       90 active s, +0.25 s per kill up to 30 s per cycle, one
#                charge max, consume starts a new cycle, invalid input ignored
#   mastery      exactly 15 levels, the explicit Mastery Pacing table
#                (L2 100, L5 3000, L15 54300), boundaries, run XP
#                caps (600 kills, 10 minutes, 3 bosses), qualified seconds
#   unlocks      boss evidence (live set) and the Survival-win migration,
#                the aggregate boss counter is NO evidence, level 5 for the
#                second option, cross-character isolation, grants once
#   persistence  codec round trip with counters/sets/unlocks and unknown ids,
#                future schema and foreign owner are refused unchanged,
#                damaged JSON never yields an unlock
#   emitter      ProgressRun direct kills, qualified seconds publish on XP
#                change only, cumulative XP, watermark deltas: repeated
#                runtime facts, the RESULT reconciliation, abandonment and a
#                tainted run never double-award or award at all
#   service      GameProgress under a lease: a live boss fact unlocks at once
#                and saves immediately (not throttled), the notice, the
#                gate resolve_ultimate (NONE, corrupt, unknown, cross-character,
#                locked), nothing is equipped automatically, level 5 unlock
#   input        the "ultimate" action (Q / right stick press), the explicit
#                unbound state for the optional action only, the load-time
#                migration that keeps OLDER saved bindings (v1 and v2 files),
#                swaps, the refusal that never leaves a mandatory action
#                unbound, reset, file round trip
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a section
# below its minimum fails as "FAIL: SECTION INCOMPLETE". The summary is
# "ULTIMATES MODELS checks=N failures=M sections=8/8".
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/ultimates_models.gd
# All four persistence leases are taken first; the real input/locale/audio/
# progress files are compared by SHA-256; fixture files live under
# res://tests/output/ultimates_models/ and are deleted at the end.
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const Charge := preload("res://scripts/ultimates/ultimate_charge.gd")
const Mastery := preload("res://scripts/ultimates/mastery_rules.gd")
const Rules := preload("res://scripts/ultimates/ultimate_rules.gd")
const Activity := preload("res://scripts/ultimates/combat_activity.gd")
const TestPaths := preload("res://tests/support/test_paths.gd")
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"catalog": 65, "charge": 23, "mastery": 33, "unlocks": 26, "persistence": 13,
	"emitter": 21, "service": 27, "input": 35}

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
var output_dir := ""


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
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	output_dir = TestPaths.output_dir("ultimates_models")
	begin_section("catalog")
	_test_catalog()
	end_section()
	begin_section("charge")
	_test_charge()
	end_section()
	begin_section("mastery")
	_test_mastery()
	end_section()
	begin_section("unlocks")
	_test_unlocks()
	end_section()
	begin_section("persistence")
	_test_persistence()
	end_section()
	begin_section("emitter")
	_test_emitter()
	end_section()
	begin_section("service")
	await _test_service()
	end_section()
	begin_section("input")
	_test_input()
	end_section()
	_remove_fixtures()
	session.selected_ultimates = saved_ultimates
	gl.set_locale_now("en")
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.2, true, false, true).timeout
	print("ULTIMATES MODELS checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _same_ids(actual: Array, expected: Array) -> bool:
	# Element-wise id comparison (typed and untyped arrays alike).
	if actual.size() != expected.size():
		return false
	for index in range(actual.size()):
		if StringName(actual[index]) != StringName(expected[index]):
			return false
	return true


# ---------------------------------------------------------------- catalog --

func _test_catalog() -> void:
	var ids: Array[StringName] = Catalog.ids()
	check(ids.size() == 6, "exactly six Ultimates (%d)" % ids.size())
	check(not ids.has(&"breaker_blast") and not ids.has(&"brecherstoss"), "Dragon Breath replaced the breaker blast")
	var expected := {&"gunslinger": [&"sun_lance", &"gravity_core"], &"scattergunner": [&"crossfire", &"dragon_breath"],
		&"desert_reaper": [&"titan_scythe", &"last_harvest"]}
	for character: StringName in expected:
		var options: Array[StringName] = Catalog.for_character(character)
		check(_same_ids(options, expected[character]),
			"%s has exactly its two options in slot order (%s)" % [character, str(options)])
		check(Catalog.unlock_rule(options[0]) == Catalog.UNLOCK_BOSS and Catalog.unlock_rule(options[1]) == Catalog.UNLOCK_MASTERY,
			"%s: first = boss victory, second = mastery" % character)
		check(Catalog.slot_of(options[0]) == 0 and Catalog.slot_of(options[1]) == 1, "%s slot indices" % character)
		for id in options:
			check(Catalog.character_of(id) == character, "%s belongs to %s" % [id, character])
	check(Catalog.for_character(&"nobody").is_empty() and not Catalog.has(&"") and not Catalog.has(&"bogus"),
		"unknown characters/ids have no options")
	check(Catalog.SECOND_UNLOCK_LEVEL == 5, "the second option unlocks at mastery level 5")
	check(Catalog.CHARGE_SECONDS == 90.0 and Catalog.KILL_CHARGE_SECONDS == 0.25 and Catalog.KILL_CHARGE_CAP_SECONDS == 30.0,
		"charge numbers: 90 s, +0.25 s per kill, 30 s cap")
	# The prototype numbers of Umsetzung-v1 (coordinator starting values).
	# CHANGED CONTRACT (Paket F, user-authorised): Sun Lance is a barrage of
	# real shots (12 volleys/s x 5 lances, +-20 degrees, 90 m/s) instead of
	# 0.1 s beam ticks. Still valid and kept: 5 s, 40 D per target, 22 m, and
	# ONE lance line still deals the former 8 D per target and second.
	var sun := Catalog.tuning(&"sun_lance")
	check(sun.duration == 5.0 and sun.target_budget_d == 40.0 and sun.range == 22.0 and sun.volleys_per_second == 12.0
		and sun.lances_per_volley == 5 and sun.fan_half_angle == 20.0 and sun.lance_speed == 90.0,
		"Sun Lance numbers (Paket F: 5 s, 12 x 5 shots/s, +-20 degrees, 90 m/s, 22 m, 40 D per target)")
	check(is_equal_approx(float(sun.target_budget_d) / float(sun.duration), 20.0 / 2.5)
		and is_equal_approx(Catalog.sun_lance_shot_d() * float(sun.volleys_per_second), 8.0),
		"Sun Lance keeps the ORIGINAL damage rate of 8 D per target and second on one lance line (2/3 D per shot)")
	var fan_ok := not sun.has("max_beams") and not sun.has("tick")
	for volley in range(16):
		for lance in range(5):
			var angle := Catalog.sun_lance_angle(volley, lance)
			fan_ok = fan_ok and angle >= -20.0 - 0.0001 and angle <= 20.0 + 0.0001 \
				and is_equal_approx(angle, Catalog.sun_lance_angle(volley + 8, lance))
	check(fan_ok, "the Sun Lance fan is a deterministic pattern inside +-20 degrees; no Split Shot beam count remains")
	var core := Catalog.tuning(&"gravity_core")
	check(core.duration == 7.0 and core.speed == 2.0 and core.radius == 4.0 and core.tick == 0.25 and core.tick_d == 0.5
		and core.max_targets == 16 and core.pull_speed == 3.0 and core.elite_pull_factor == 0.25 and core.boss_pull_factor == 0.0,
		"Gravity Core numbers")
	var cross := Catalog.tuning(&"crossfire")
	# CHANGED CONTRACT (Paket F, user-authorised): the travelling carrier /
	# branch lattice is replaced by instant hitscan volleys (six perpendicular
	# layers, no weapon range). Still valid and kept: 10 s, 0.3 D per target,
	# 12 targets and the 3.6 D budget per trigger.
	# G REVISION 1 (user clarification): the layers form ONE impact cluster of
	# six finite crossing lines around the real aimed impact (12 m miss).
	check(cross.duration == 10.0 and cross.hit_d == 0.3 and cross.max_hits_per_trigger == 12 and cross.cross_layers == 6
		and (cross.line_angles as Array).size() == 6 and (cross.line_offsets as Array).size() == 6
		and float(cross.line_half_length) == 6.0 and float(cross.miss_distance) == 12.0 and cross.max_scan == 240
		and not cross.has("layer_first") and not cross.has("layer_spacing"),
		"Crossfire numbers: 10 s, a 6-line impact cluster (6 m half length, 12 m miss), 0.3 D x 12 targets, one <= 240 enemy pass")
	var offsets_small := true
	for offset: Variant in cross.line_offsets:
		offsets_small = offsets_small and absf(float(offset)) <= 1.0
	check(offsets_small, "every cluster line offset stays within 1 m of the impact")
	check(is_equal_approx(float(cross.trigger_budget_d), float(cross.hit_d) * float(cross.max_hits_per_trigger)),
		"the documented Crossfire trigger budget (3.6 D) equals 12 x 0.3 D")
	check(not cross.has("carrier_range") and not cross.has("branch_range") and is_finite(float(cross.safe_reach))
		and float(cross.safe_reach) >= 1000.0 and float(cross.min_reach) > 28.0,
		"no finite weapon range remains: only a finite float-safety ceiling far beyond the old 16 / 22 / 28 m reaches")
	var dragon := Catalog.tuning(&"dragon_breath")
	check(dragon.duration == 8.0 and dragon.ignites_per_trigger == 3 and dragon.burn_seconds == 3.0 and dragon.burn_tick == 0.5
		and dragon.burn_tick_d == 0.15 and dragon.spread_targets == 2 and dragon.spread_radius == 2.5
		and dragon.inherited_tick_d == 0.075 and dragon.max_burns == 32, "Dragon Breath numbers")
	check(dragon.death_spread_targets == 3 and dragon.death_spread_radius == 3.0 and dragon.max_spread_queue == 24
		and dragon.max_spread_ledger == 256, "Dragon Breath death burst: 3 targets within 3 m, bounded queue/ledgers")
	var titan := Catalog.tuning(&"titan_scythe")
	check(titan.duration == 18.0 and titan.reach_mult == 2.5 and titan.weapon_scale == 2.5 and titan.arc_mult == 1.35
		and titan.arc_cap == 300.0 and titan.damage_mult == 1.25, "Titan Scythe numbers (reach AND model x2.5)")
	var harvest := Catalog.tuning(&"last_harvest")
	# CHANGED CONTRACT (Paket F, user-authorised): NINE dashes of 0.125 s
	# (was three of 0.25 s). Still valid and kept: 8 m, the 0.25 s gap, 2 D
	# per target and dash, 24 targets per dash.
	check(harvest.dashes == 9 and harvest.gap == 0.25 and harvest.dash_distance == 8.0 and harvest.dash_seconds == 0.125
		and harvest.damage_d == 2.0 and harvest.max_targets_per_dash == 24, "Last Harvest numbers (nine 8 m dashes at 64 m/s)")
	check(is_equal_approx(Catalog.duration(&"last_harvest"), 9.0 * 0.125 + 8.0 * 0.25), "Last Harvest sequence length 3.125 s")
	check(is_equal_approx(float(harvest.dashes) * float(harvest.damage_d), 18.0),
		"the changed per-target maximum is explicit: nine dashes x 2 D = 18 D (never divided back down)")
	# The numbers named in player-facing texts agree with TUNING.
	check(Catalog.description(&"sun_lance").contains("5 seconds") and Catalog.description(&"crossfire").contains("10 seconds")
		and Catalog.description(&"dragon_breath").contains("three") and Catalog.description(&"last_harvest").contains("8-metre")
		and Catalog.description(&"last_harvest").begins_with("Nine"),
		"descriptions name the actual duration / counts / dash length")
	# A copy never aliases the shared table.
	sun["duration"] = 99.0
	check(Catalog.tuning(&"sun_lance").duration == 5.0, "tuning() returns a copy")
	# Texts: every name/description is a real source message in EN/DE/PL.
	var catalogs := {}
	for language in ["en", "de", "pl"]:
		catalogs[language] = FileAccess.get_file_as_string("res://localization/%s.po" % language)
	for message in Catalog.source_messages():
		for language: String in catalogs:
			check(String(catalogs[language]).contains("msgid \"%s\"" % message.c_escape()),
				"%s.po has \"%s\"" % [language, message.left(32)])
	check(Catalog.sfx(&"sun_lance") == &"ultimate_sun_lance" and load("res://scripts/audio/sound_bank.gd").has_sfx(&"ultimate_ready"),
		"SFX ids exist in the existing SoundBank")
	var bank: Variant = load("res://scripts/audio/sound_bank.gd")
	for cue: StringName in [&"ultimate_dragon_shot", &"ultimate_burn_burst", &"ultimate_burn"]:
		check(bool(bank.has_sfx(cue)), "%s exists in the SoundBank" % cue)
	var shot_spec: Dictionary = bank.get_sfx_spec(&"ultimate_dragon_shot")
	check(StringName(shot_spec.get("group", &"")) == StringName((bank.get_sfx_spec(&"shotgun_blast") as Dictionary).get("group", &""))
		and int(shot_spec.get("max_voices", 0)) == 2, "the Dragon Breath report shares the shotgun voice group and limit")


# ----------------------------------------------------------------- charge --

func _test_charge() -> void:
	var charge := Charge.new()
	check(charge.ratio() == 0.0 and not charge.is_ready(), "a charge starts at zero")
	check(not charge.add_active_time(-1.0) and not charge.add_active_time(NAN) and charge.progress_seconds() == 0.0,
		"negative and NaN time are ignored")
	check(not charge.add_active_time(45.0) and is_equal_approx(charge.ratio(), 0.5), "45 active s = half")
	for index in range(40):
		charge.add_kill()
	check(is_equal_approx(charge.kill_progress, 10.0) and charge.kills_counted == 40, "40 kills add exactly 10 s")
	check(not charge.is_ready(), "55 s are not a charge")
	var capped := Charge.new()
	for index in range(200):
		capped.add_kill()
	check(is_equal_approx(capped.kill_progress, 30.0) and capped.kills_counted == 120 and capped.kills_over_cap == 80,
		"kill contribution caps at 30 s per cycle (120 kills)")
	check(not capped.is_ready(), "kills alone never fill a charge")
	check(capped.add_active_time(60.0) and capped.is_ready() and capped.charges_completed == 1, "60 s + 30 s kill share = ready")
	check(not capped.add_active_time(100.0) and is_equal_approx(capped.progress_seconds(), 90.0), "nothing banks beyond one charge")
	check(not capped.add_kill(), "a ready charge refuses more kills")
	check(capped.consume() and not capped.is_ready() and capped.ratio() == 0.0 and capped.kill_progress == 0.0,
		"consume spends everything and opens a new cycle")
	check(not capped.consume(), "an empty charge cannot be consumed")
	for index in range(120):
		capped.add_kill()
	check(is_equal_approx(capped.kill_progress, 30.0), "the new cycle has its own 30 s kill allowance")
	var pure_time := Charge.new()
	check(not pure_time.add_active_time(89.99) and pure_time.add_active_time(0.02) and pure_time.is_ready(),
		"90 active seconds alone fill one charge")
	check(pure_time.charges_completed == 1 and pure_time.charges_consumed == 0, "completion counted once")
	check(pure_time.snapshot().ready == true and float(pure_time.snapshot().ratio) == 1.0, "snapshot reports readiness")
	# Activity clock (active time and qualified mastery seconds).
	var activity := Activity.new()
	check(not activity.advance(1.0, false) and activity.active_seconds == 0.0, "inactive time never counts")
	activity.advance(5.0, true)
	check(activity.active_seconds == 5.0 and activity.qualified_seconds == 0.0, "presence alone earns no qualified seconds")
	activity.note_direct_hit()
	activity.advance(1.0, true)
	check(is_equal_approx(activity.qualified_seconds, 1.0) and activity.direct_hit_steps == 1, "a direct hit qualifies the step")
	for index in range(12):
		activity.advance(1.0, true)
	check(is_equal_approx(activity.qualified_seconds, 10.0), "the window closes after 10 active seconds")
	activity.advance(30.0, false)
	check(is_equal_approx(activity.qualified_seconds, 10.0) and not activity.is_qualifying(), "pauses never extend or age the window")
	var partial := Activity.new()
	partial.note_direct_hit()
	partial.advance(9.75, true)
	partial.advance(2.0, true)
	check(is_equal_approx(partial.qualified_seconds, 10.0), "a step crossing the boundary credits only its overlap")
	partial.advance(5.0, true)
	check(is_equal_approx(partial.qualified_seconds, 10.0), "long frames beyond the window add no credit")


# ---------------------------------------------------------------- mastery --

func _test_mastery() -> void:
	check(Mastery.MAX_LEVEL == 15, "exactly 15 mastery levels")
	# Intentionally changed expectation (Mastery Pacing package): the former
	# round(100*(L-1)^1.65) curve (L3 314, L5 985) became the explicit table
	# below (L2 stays 100, L5 3000, L15 54300).
	check(Mastery.threshold(1) == 0 and Mastery.threshold(2) == 100 and Mastery.threshold(3) == 700
		and Mastery.threshold(5) == 3000, "curve values L1 0, L2 100, L3 700, L5 3000")
	var expected_table := [0, 100, 700, 1700, 3000, 4800, 7300, 10500, 14400, 19000, 24400, 30600, 37600, 45500, 54300]
	var previous := -1
	var increasing := true
	for level in range(1, 16):
		var value := Mastery.threshold(level)
		if value <= previous:
			increasing = false
		previous = value
		check(value == int(expected_table[level - 1]), "threshold L%d" % level)
	check(increasing, "thresholds strictly increase")
	check(Mastery.threshold(16) == Mastery.threshold(15) and Mastery.threshold(0) == 0, "levels clamp to 1..15")
	check(Mastery.level_for_xp(0) == 1 and Mastery.level_for_xp(99) == 1 and Mastery.level_for_xp(100) == 2,
		"level boundaries at 100 XP")
	check(Mastery.level_for_xp(2999) == 4 and Mastery.level_for_xp(3000) == 5, "level 5 exactly at 3000 XP")
	check(Mastery.level_for_xp(985) == 3, "the former level-5 total (985 XP) is now level 3")
	check(Mastery.level_for_xp(1000000000) == 15, "level never exceeds 15")
	check(Mastery.run_xp(0, 0, 0) == 0, "an empty run earns nothing")
	check(Mastery.run_xp(250, 0, 0) == 250, "one XP per valid direct kill")
	check(Mastery.run_xp(5000, 0, 0) == 600, "kill XP caps at 600")
	check(Mastery.run_xp(0, 59, 0) == 0 and Mastery.run_xp(0, 60, 0) == 10 and Mastery.run_xp(0, 179, 0) == 20,
		"10 XP per FULL qualified minute")
	check(Mastery.run_xp(0, 100000, 0) == 100, "time XP caps at 10 minutes")
	check(Mastery.run_xp(0, 0, 1) == 100 and Mastery.run_xp(0, 0, 9) == 300, "100 XP per regular boss, at most 3")
	check(Mastery.run_xp(600, 600, 3) == Mastery.MAX_RUN_XP and Mastery.MAX_RUN_XP == 1000, "a run earns at most 1000 XP")
	check(Mastery.run_xp(-5, -10, -1) == 0, "negative inputs earn nothing")
	var view := Mastery.view(400)
	check(int(view.level) == 2 and int(view.level_floor) == 100 and int(view.next_threshold) == 700 and not bool(view.at_max),
		"view of 400 XP: level 2, next at 700")
	var top := Mastery.view(Mastery.threshold(15) + 50)
	check(bool(top.at_max) and int(top.level) == 15, "view at the top level")
	check(Mastery.counter_key(&"gunslinger") == &"mastery_xp.gunslinger" and ProfileData.is_valid_key("mastery_xp.desert_reaper"),
		"mastery counters are valid schema-1 counter keys")


# ---------------------------------------------------------------- unlocks --

func _test_unlocks() -> void:
	var fresh := ProfileData.create(local)
	for id in Catalog.ids():
		check(not Rules.is_unlocked(fresh, id), "%s is locked on a fresh profile" % id)
	check(Rules.evaluate(fresh).is_empty() and fresh.unlocks.is_empty(), "a fresh profile earns no Ultimate")
	# The aggregate counter is NO proof for any character.
	var aggregate := ProfileData.create(local)
	aggregate.add_counter(&"scheduled_bosses_defeated", 50)
	aggregate.add_to_set(&"completed_run_characters", &"gunslinger")
	check(Rules.evaluate(aggregate).is_empty() and not Rules.is_unlocked(aggregate, &"sun_lance"),
		"historical aggregate boss totals and finished runs unlock nothing")
	# Live evidence: the per-character boss-victory set.
	var live := ProfileData.create(local)
	live.add_to_set(Rules.BOSS_VICTORY_SET, &"gunslinger")
	check(Rules.is_unlocked(live, &"sun_lance") and not Rules.is_unlocked(live, &"gravity_core"),
		"a gunslinger boss victory unlocks only Sun Lance")
	check(not Rules.is_unlocked(live, &"crossfire") and not Rules.is_unlocked(live, &"titan_scythe"),
		"another character's evidence unlocks nothing for the others")
	var granted := Rules.evaluate(live)
	check(_same_ids(granted, [&"sun_lance"]) and live.has_unlock(&"ultimate.sun_lance"), "the grant is recorded")
	var sequence := live.grant_sequence
	check(Rules.evaluate(live).is_empty() and live.grant_sequence == sequence, "a second evaluation grants nothing")
	# Migration of EXISTING per-character evidence: a verified Survival win.
	var migrated := ProfileData.create(local)
	migrated.add_to_set(&"survival_victory_characters", &"desert_reaper")
	check(Rules.is_unlocked(migrated, &"titan_scythe") and not Rules.is_unlocked(migrated, &"sun_lance"),
		"a recorded Survival win of the Reaper unlocks Titan Scythe only")
	check(_same_ids(Rules.evaluate(migrated), [&"titan_scythe"]), "the migrated grant is written once")
	# Second option by mastery level 5 (3000 XP since the Mastery Pacing package).
	var mastery := ProfileData.create(local)
	mastery.add_counter(Mastery.counter_key(&"scattergunner"), 2999)
	check(not Rules.is_unlocked(mastery, &"dragon_breath"), "2999 XP (level 4) keeps Dragon Breath locked")
	mastery.add_counter(Mastery.counter_key(&"scattergunner"), 1)
	check(Rules.is_unlocked(mastery, &"dragon_breath") and not Rules.is_unlocked(mastery, &"crossfire"),
		"level 5 unlocks Dragon Breath, not the boss option")
	check(Rules.mastery_level(mastery, &"scattergunner") == 5 and Rules.mastery_level(mastery, &"gunslinger") == 1,
		"mastery is per character")
	# A recorded grant stays even if the data that earned it is gone.
	var recorded := ProfileData.create(local)
	recorded.grant_unlock(&"ultimate.last_harvest")
	check(Rules.is_unlocked(recorded, &"last_harvest") and not Rules.requirement_met(recorded, &"last_harvest"),
		"grants are never revoked")
	check(not Rules.is_unlocked(recorded, &"") and not Rules.is_unlocked(null, &"sun_lance"), "NONE and null are never unlocked")
	# apply_runtime: watermark deltas.
	var profile := ProfileData.create(local)
	var watermark := {}
	check(not Rules.apply_runtime(profile, {"kills": 4, "character_id": &"gunslinger"}, watermark),
		"facts without mastery_xp change nothing (older emitters, model tests)")
	check(Rules.apply_runtime(profile, {"character_id": &"gunslinger", "mastery_xp": 120}, watermark)
		and profile.get_counter(&"mastery_xp.gunslinger") == 120, "first checkpoint adds 120 XP")
	check(not Rules.apply_runtime(profile, {"character_id": &"gunslinger", "mastery_xp": 120}, watermark)
		and profile.get_counter(&"mastery_xp.gunslinger") == 120, "a repeated checkpoint adds nothing")
	Rules.apply_runtime(profile, {"character_id": &"gunslinger", "mastery_xp": 100}, watermark)
	check(profile.get_counter(&"mastery_xp.gunslinger") == 120, "a lower (stale) value never subtracts or re-adds")
	Rules.apply_runtime(profile, {"character_id": &"gunslinger", "mastery_xp": 450, "bosses_defeated": 1}, watermark)
	check(profile.get_counter(&"mastery_xp.gunslinger") == 450 and profile.set_has(Rules.BOSS_VICTORY_SET, &"gunslinger"),
		"only the delta is added; a boss fact records the character")
	Rules.apply_runtime(profile, {"character_id": &"gunslinger", "mastery_xp": 99999}, watermark)
	check(profile.get_counter(&"mastery_xp.gunslinger") == Mastery.MAX_RUN_XP, "a forged run value is bounded to 1000")
	check(not Rules.apply_runtime(profile, {"character_id": "Bad Id", "mastery_xp": 5}, {}), "invalid character ids are refused")


# ------------------------------------------------------------ persistence --

func _test_persistence() -> void:
	var profile := ProfileData.create(local)
	# Intentionally changed expectation (Mastery Pacing): 3234 XP is level 5
	# under the new table (1234 was level 5 under the former curve).
	profile.add_counter(&"mastery_xp.gunslinger", 3234)
	profile.add_counter(&"mastery_xp.desert_reaper", 17)
	profile.add_to_set(Rules.BOSS_VICTORY_SET, &"gunslinger")
	Rules.evaluate(profile)
	profile.grant_unlock(&"ultimate.future_option")
	profile.add_counter(&"retired_metric", 3)
	var text := ProfileCodec.encode(profile)
	var decoded := ProfileCodec.decode(text, local)
	var copy := decoded.profile as ProfileData
	check(int(decoded.status) == ProfileCodec.Status.OK and copy != null and copy.equals(profile),
		"mastery counters, the boss set and Ultimate grants round-trip exactly")
	check(copy.has_unlock(&"ultimate.sun_lance") and copy.has_unlock(&"ultimate.gravity_core"),
		"3234 XP (level 5) plus the boss victory: both Gunslinger grants persisted")
	check(copy.has_unlock(&"ultimate.future_option") and copy.get_counter(&"retired_metric") == 3,
		"unknown ids from other versions are preserved")
	check(int(decoded.version) == ProfileCodec.SCHEMA_VERSION and ProfileCodec.SCHEMA_VERSION == 1,
		"no schema change was needed (version 1)")
	check(Rules.is_unlocked(copy, &"gravity_core") and Rules.mastery_level(copy, &"gunslinger") == 5,
		"the level is derived from the stored counter after loading")
	var future := text.replace("\"schema_version\": 1", "\"schema_version\": 2")
	check(int(ProfileCodec.decode(future, local).status) == ProfileCodec.Status.FUTURE_SCHEMA,
		"a newer schema is refused (read-only in the service)")
	var foreign := ProfileCodec.decode(text, ProfileOwner.for_account("steam", "76561190000000001"))
	check(int(foreign.status) == ProfileCodec.Status.FOREIGN_OWNER, "a foreign owner is refused")
	var damaged := ProfileCodec.decode(text.left(int(text.length() * 0.5)), local)
	check(int(damaged.status) == ProfileCodec.Status.INVALID and damaged.profile == null, "a truncated file yields no profile")
	var tampered := text.replace("\"mastery_xp.gunslinger\": 3234", "\"mastery_xp.gunslinger\": -40")
	check(tampered != text, "the tamper fixture really replaced the stored counter")
	var cleaned := ProfileCodec.decode(tampered, local)
	check(int(cleaned.status) == ProfileCodec.Status.OK and (cleaned.profile as ProfileData).get_counter(&"mastery_xp.gunslinger") == 0
		and int(cleaned.rejected) >= 1, "a negative mastery counter is dropped, not trusted")
	# A store round trip through the real save protocol (in memory).
	var store := MemoryProfileStore.new(local)
	check(store.save_profile(profile) == OK, "the profile saves through the store protocol")
	var loaded := store.load_profile()
	check(int(loaded.status) == ProfileStore.LoadStatus.LOADED and (loaded.profile as ProfileData).has_unlock(&"ultimate.sun_lance"),
		"the stored profile reloads with its grants")
	check(store.save_profile(profile) == OK and store.files.size() >= 2, "a second save rotates a backup copy")
	var backup_text: Variant = null
	for path: String in store.files:
		if path.ends_with("profile.backup.json"):
			backup_text = store.files[path]
	check(backup_text is String and String(backup_text).contains("mastery_xp.gunslinger"), "the backup keeps the mastery counter")


# ---------------------------------------------------------------- emitter --

var _facts: Array[Dictionary] = []


func _sink(_run: ProgressRun, kind: StringName, payload: Dictionary) -> bool:
	_facts.append({"kind": kind, "payload": payload.duplicate(true)})
	return true


func _test_emitter() -> void:
	_facts.clear()
	var run := ProgressRun.new(1, {"character_id": &"scattergunner", "mode": &"endless", "starting_map_id": &"desert_dunes"}, _sink)
	check(run.mastery_xp() == 0, "a new run has no XP")
	check(run.record_kill(&"walker", 11, true) and run.direct_kills == 1, "a direct kill is tallied")
	check(run.record_kill(&"walker", 12, false) and run.direct_kills == 1 and run.runtime_kills == 2,
		"a non-direct kill counts as a kill but not as a direct weapon kill")
	check(not run.record_kill(&"walker", 11, true) and run.direct_kills == 1, "a replayed kill token is refused")
	var last: Dictionary = _facts[_facts.size() - 1].payload
	check(int(last.mastery_xp) == 1 and StringName(last.character_id) == &"scattergunner",
		"runtime facts carry the cumulative XP and the frozen character")
	var before := _facts.size()
	check(run.record_qualified_seconds(30) and _facts.size() == before, "30 qualified seconds change no XP: nothing published")
	check(run.record_qualified_seconds(61) and _facts.size() == before + 1 and int(_facts[_facts.size() - 1].payload.mastery_xp) == 11,
		"the 61st qualified second publishes +10 XP")
	check(not run.record_qualified_seconds(40) and run.qualified_seconds == 61, "qualified seconds never go back")
	run.record_kill(&"tank", 13, true)
	check(run.record_scheduled_boss(13) and int(_facts[_facts.size() - 1].payload.mastery_xp) == 112,
		"a regular boss kill adds 100 XP (2 kills + 10 + 100)")
	# Watermark deltas through ProgressMetrics, exactly as the service applies.
	var profile := ProfileData.create(local)
	var watermark := {}
	for fact: Dictionary in _facts:
		ProgressMetrics.apply_runtime(profile, fact.payload, watermark)
	for fact: Dictionary in _facts:
		ProgressMetrics.apply_runtime(profile, fact.payload, watermark)
	check(profile.get_counter(&"mastery_xp.scattergunner") == 112, "replayed checkpoints add the XP exactly once (112)")
	check(profile.set_has(Rules.BOSS_VICTORY_SET, &"scattergunner"), "the boss fact records the character's boss victory")
	check(run.finish({"victory": false, "kills": 3, "bosses_defeated": 1, "elapsed": 90.0}), "a LOST run finishes")
	var result: Dictionary = _facts[_facts.size() - 1].payload
	check(StringName(_facts[_facts.size() - 1].kind) == ProgressRun.KIND_RESULT and int(result.mastery_xp) == 112,
		"the result carries the same cumulative XP")
	ProgressMetrics.apply_runtime(profile, result, watermark)
	ProgressMetrics.apply_run_result(profile, result, false)
	check(profile.get_counter(&"mastery_xp.scattergunner") == 112, "the result reconciliation adds nothing twice")
	check(not run.finish({}) and not run.abandon(), "a finished run accepts no second result or abandonment")
	check(not run.record_kill(&"walker", 99, true) and run.direct_kills == 2, "no kill after the result")
	# A run abandoned mid-way keeps its checkpointed XP and gains nothing more.
	_facts.clear()
	var abandoned := ProgressRun.new(2, {"character_id": &"gunslinger", "mode": &"survival"}, _sink)
	for token in range(5):
		abandoned.record_kill(&"walker", 100 + token, true)
	check(abandoned.abandon() and abandoned.mastery_xp() == 5, "an abandoned run keeps its live XP")
	check(StringName(_facts[_facts.size() - 1].kind) == ProgressRun.KIND_ABANDON
		and not abandoned.record_qualified_seconds(600), "nothing is recorded after abandonment")
	# Tainted runs publish nothing at all.
	_facts.clear()
	var tainted := ProgressRun.new(3, {"character_id": &"gunslinger", "eligible": false, "taint_reason": "debug_fixture"}, _sink)
	tainted.record_kill(&"walker", 1, true)
	tainted.record_qualified_seconds(600)
	var published := 0
	for fact: Dictionary in _facts:
		if StringName(fact.kind) == ProgressRun.KIND_RUNTIME:
			published += 1
	check(published == 0, "a tainted (debug) run publishes no mastery fact")
	check(Mastery.run_xp(tainted.direct_kills, tainted.qualified_seconds, 0) == 101 and tainted.is_tainted(),
		"its local tally exists (1 kill + 10 minutes) but is never committed")
	check(int(tainted.snapshot().mastery_xp) == 101, "the snapshot reports run XP for diagnostics")


# ---------------------------------------------------------------- service --

func _test_service() -> void:
	# A fresh lease (in-memory store) with notifications so the notice shows.
	var store := MemoryProfileStore.new(local)
	gp.begin_debug_lease({"store": store, "notifications": true})
	var unlocked_ids: Array[StringName] = []
	var listener := func(unlock_id: StringName) -> void: unlocked_ids.append(unlock_id)
	gp.unlock_granted.connect(listener)
	check(not bool(gp.is_ultimate_unlocked(&"sun_lance")), "fresh lease profile: Sun Lance locked")
	check(gp.resolve_ultimate(&"gunslinger", &"sun_lance") == &"", "a locked request resolves to NONE")
	check(gp.resolve_ultimate(&"gunslinger", &"") == &"" and gp.resolve_ultimate(&"gunslinger", null) == &""
		and gp.resolve_ultimate(&"gunslinger", 42) == &"" and gp.resolve_ultimate(&"gunslinger", &"bogus") == &"",
		"NONE, null, corrupt and unknown requests resolve to NONE")
	var views: Array = gp.get_ultimate_views(&"gunslinger")
	check(views.size() == 2 and StringName(views[0].id) == &"sun_lance" and not bool(views[0].unlocked)
		and LocText.is_descriptor(views[0].hint) and int(views[1].slot) == 1, "views list both options with unlock hints")
	var mastery_view: Dictionary = gp.get_mastery_view(&"gunslinger")
	check(int(mastery_view.level) == 1 and int(mastery_view.max_level) == 15 and int(mastery_view.xp) == 0, "mastery level 1 of 15")
	# A live eligible run: a scheduled boss kill unlocks AT ONCE.
	var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes",
		"eligible": true})
	var writes_before: int = store.writes
	run.record_kill(&"dune_abomination", 555, true)
	check(run.record_scheduled_boss(555), "the boss kill is recorded")
	check(bool(gp.is_ultimate_unlocked(&"sun_lance")) and gp.get_profile().has_unlock(&"ultimate.sun_lance"),
		"the first regular boss victory unlocks Sun Lance immediately")
	check(unlocked_ids.has(&"ultimate.sun_lance") and int(gp.ultimates_unlocked) == 1, "unlock_granted announced once")
	await process_frame
	await process_frame
	check(store.writes > writes_before, "the grant is saved at once (not throttled)")
	var banner: Node = gp.banner
	check(banner != null and (banner.get("announced") as Dictionary).has(&"ultimate.sun_lance"), "the notice was queued")
	check(String(banner.call("get_text")).contains("Sun Lance") or (banner.get("queue") as Array).size() > 0,
		"the notice names the Ultimate")
	check(session.get_ultimate(0) == &"", "nothing is equipped automatically after the unlock")
	check(gp.resolve_ultimate(&"gunslinger", &"sun_lance") == &"sun_lance", "the unlocked option resolves")
	check(gp.resolve_ultimate(&"scattergunner", &"sun_lance") == &"" and gp.resolve_ultimate(&"gunslinger", &"crossfire") == &"",
		"cross-character requests resolve to NONE")
	check(gp.resolve_ultimate(&"gunslinger", "sun_lance") == &"sun_lance", "a String request is accepted like a StringName")
	check(not bool(gp.is_ultimate_unlocked(&"crossfire")) and not bool(gp.is_ultimate_unlocked(&"titan_scythe")),
		"no other character gained anything")
	# Mastery through live facts reaches level 5: the second option unlocks.
	for token in range(600):
		run.record_kill(&"walker", 1000 + token, true)
	run.record_qualified_seconds(600)
	check(int(gp.get_mastery_view(&"gunslinger").xp) == 800, "600 kills + 10 minutes + 1 boss = 800 XP checkpointed")
	# Intentionally changed expectation (Mastery Pacing): level 5 needs 3000 XP
	# (formerly 985, reached by 185 kills of a second run).
	check(not bool(gp.is_ultimate_unlocked(&"gravity_core")) and int(gp.get_mastery_view(&"gunslinger").level) == 3,
		"800 XP (level 3) keeps Gravity Core locked")
	run.finish({"victory": false, "kills": run.runtime_kills, "bosses_defeated": 1, "elapsed": 700.0})
	check(int(gp.get_mastery_view(&"gunslinger").xp) == 800, "the result adds nothing twice")
	for run_index in range(2):
		var capped: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "eligible": true})
		for token in range(600):
			capped.record_kill(&"walker", 20000 + token, true)
		capped.record_qualified_seconds(600)
		for boss in range(3):
			capped.record_kill(&"dune_abomination", 30000 + boss, true)
			capped.record_scheduled_boss(30000 + boss)
		check(capped.mastery_xp() == Mastery.MAX_RUN_XP, "capped run %d earns exactly 1000 XP" % (run_index + 2))
		capped.finish({"victory": true, "kills": capped.runtime_kills, "bosses_defeated": 3, "elapsed": 900.0})
	check(int(gp.get_mastery_view(&"gunslinger").xp) == 2800 and not bool(gp.is_ultimate_unlocked(&"gravity_core")),
		"2800 XP after three runs (level 4): still locked, no early grant")
	var second: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "eligible": true})
	for token in range(199):
		second.record_kill(&"walker", 5000 + token, true)
	check(not bool(gp.is_ultimate_unlocked(&"gravity_core")), "2999 XP: one short of level 5")
	second.record_kill(&"walker", 5199, true)
	check(int(gp.get_mastery_view(&"gunslinger").level) == 5 and bool(gp.is_ultimate_unlocked(&"gravity_core")),
		"3000 XP across four runs: level 5 unlocks Gravity Core")
	check(unlocked_ids.count(&"ultimate.gravity_core") == 1, "the second unlock is announced once")
	second.abandon()
	check(int(gp.get_mastery_view(&"gunslinger").xp) == 3000, "abandoning keeps the checkpointed XP and adds nothing")
	# A tainted run never unlocks or earns.
	var tainted: ProgressRun = gp.begin_run({"character_id": &"desert_reaper", "eligible": false, "taint_reason": "debug_fixture"})
	tainted.record_kill(&"dune_abomination", 777, true)
	tainted.record_scheduled_boss(777)
	check(not bool(gp.is_ultimate_unlocked(&"titan_scythe")) and int(gp.get_mastery_view(&"desert_reaper").xp) == 0,
		"a tainted (debug) boss kill grants nothing")
	tainted.abandon()
	# A stale run from before a newer one is refused.
	var old_run: ProgressRun = gp.begin_run({"character_id": &"scattergunner", "eligible": true})
	var newer: ProgressRun = gp.begin_run({"character_id": &"scattergunner", "eligible": true})
	old_run.record_kill(&"dune_abomination", 888, true)
	check(not old_run.record_scheduled_boss(888) and not bool(gp.is_ultimate_unlocked(&"crossfire")),
		"a replaced run cannot unlock anything")
	newer.abandon()
	gp.unlock_granted.disconnect(listener)
	gp.end_debug_lease()
	check(not bool(gp.is_ultimate_unlocked(&"sun_lance")), "ending the lease restores the previous (empty) profile")
	# A read-only (future schema) profile never writes but still reads.
	var future_store := MemoryProfileStore.new(local)
	var future_profile := ProfileData.create(local)
	future_profile.grant_unlock(&"ultimate.crossfire")
	future_store.files[future_store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(future_profile).replace(
		"\"schema_version\": 1", "\"schema_version\": 3")
	gp.begin_debug_lease({"store": future_store})
	check(bool(gp.is_read_only()) and not bool(gp.is_ultimate_unlocked(&"crossfire")),
		"a future-schema file is never interpreted (read-only, fresh view)")
	var writes: int = future_store.writes
	var guarded: ProgressRun = gp.begin_run({"character_id": &"scattergunner", "eligible": true})
	guarded.record_kill(&"dune_abomination", 999, true)
	guarded.record_scheduled_boss(999)
	await process_frame
	check(future_store.writes == writes, "a read-only profile is never written, even after an unlock in memory")
	guarded.abandon()
	gp.end_debug_lease()


# ------------------------------------------------------------------ input --

func _fixture(name: String) -> String:
	return output_dir.path_join(name)


func _write_config(path: String, version: int, bindings: Dictionary) -> void:
	var config := ConfigFile.new()
	config.set_value("meta", "version", version)
	if version == 1:
		config.set_value("input", "rumble", 0.7)
	for key: String in bindings:
		config.set_value("bindings", key, bindings[key])
	config.save(path)


func _load_into_service(path: String) -> void:
	gi.settings.load_from(path)
	gi._resolve_binding_conflicts()
	gi._rebuild_input_map()


func _key_codes(action: StringName) -> Array:
	var codes: Array = []
	for event in InputMap.action_get_events(action):
		if event is InputEventKey:
			codes.append(int((event as InputEventKey).physical_keycode))
	return codes


func _pad_buttons(action: StringName) -> Array:
	var buttons: Array = []
	for event in InputMap.action_get_events(action):
		if event is InputEventJoypadButton:
			buttons.append(int((event as InputEventJoypadButton).button_index))
	return buttons


func _test_input() -> void:
	gi.reset_settings()
	check(InputMap.has_action(&"ultimate"), "the project defines the ultimate action")
	check(InputSettings.KEY_REBINDABLE.has(&"ultimate") and InputSettings.PAD_REBINDABLE.has(&"ultimate"),
		"it is rebindable in both slots")
	check(gi.GAMEPLAY_ACTIONS.has(&"ultimate"), "held-input suppression covers it")
	check(gi.default_binding(&"key", &"ultimate") == {"type": "key", "physical": KEY_Q}, "keyboard default: Q")
	check(gi.default_binding(&"pad", &"ultimate") == {"type": "button", "button": JOY_BUTTON_RIGHT_STICK},
		"controller default: right stick press")
	check(_key_codes(&"ultimate") == [KEY_Q] and _pad_buttons(&"ultimate") == [JOY_BUTTON_RIGHT_STICK], "InputMap defaults")
	var q := InputEventKey.new()
	q.physical_keycode = KEY_Q
	check(InputMap.event_is_action(q, &"ultimate"), "pressing Q maps to the ultimate action")
	# The keyboard label follows the active layout (KeyLabelResolver), so it is
	# compared with the catalog's own label for the physical Q key.
	check(String(gi.get_binding_prompt(&"key", &"ultimate").get("label", "")) == String(PromptCatalog.key_prompt(KEY_Q).label)
		and String(gi.get_binding_prompt(&"key", &"ultimate").get("shape", "")) == "key", "keyboard prompt is the Q key glyph")
	gi.set_prompt_family(&"playstation")
	check(String(gi.get_binding_prompt(&"pad", &"ultimate").get("label", "")) == "R3", "PlayStation prompt R3")
	gi.set_prompt_family(&"xbox")
	check(String(gi.get_binding_prompt(&"pad", &"ultimate").get("label", "")) == "RS", "Xbox prompt RS")
	gi.set_prompt_family(&"auto")
	var controls: Dictionary = load("res://scripts/ui/menus/controls_menu.gd").get_script_constant_map()
	check(String((controls["ACTION_NAMES"] as Dictionary).get(&"ultimate", "")) == "Ultimate", "Controls menu row name")
	# Parsing: "none" only for the optional action.
	check(InputSettings.is_unbound({"type": "none"}) and not InputSettings.is_valid_binding(&"key", {"type": "none"}),
		"the unbound descriptor is never a valid binding")
	var parse_path := _fixture("none_parse.cfg")
	_write_config(parse_path, 2, {"ultimate_key": {"type": "none"}, "dash_key": {"type": "none"}})
	var parsed := InputSettings.new()
	check(parsed.load_from(parse_path), "the fixture loads")
	check(InputSettings.is_unbound(parsed.key_bindings.get(&"ultimate", {})) and not parsed.key_bindings.has(&"dash")
		and parsed.rejected_entries == 1, "only the optional action may be unbound; Sand Step keeps its default")
	# MIGRATION: an OLDER v2 file that already uses Q (Sand Step) and R3 (Interact).
	var old_path := _fixture("old_v2.cfg")
	_write_config(old_path, 2, {"dash_key": {"type": "key", "physical": KEY_Q},
		"interact_pad": {"type": "button", "button": JOY_BUTTON_RIGHT_STICK}})
	var migrations_before: int = gi.binding_migrations
	_load_into_service(old_path)
	check(gi.effective_binding(&"key", &"dash") == {"type": "key", "physical": KEY_Q}, "the saved Sand Step key Q is kept")
	check(gi.effective_binding(&"pad", &"interact") == {"type": "button", "button": JOY_BUTTON_RIGHT_STICK},
		"the saved Interact button R3 is kept")
	check(gi.effective_binding(&"key", &"ultimate").is_empty() and gi.effective_binding(&"pad", &"ultimate").is_empty(),
		"the new action yields: unbound in both slots")
	check(int(gi.binding_migrations) == migrations_before + 2 and gi.settings.rejected_entries == 0,
		"two yields counted, nothing of the player's file rejected")
	check(_key_codes(&"dash").has(KEY_Q) and _key_codes(&"ultimate").is_empty() and _pad_buttons(&"ultimate").is_empty(),
		"the InputMap gives Q only to Sand Step and R3 only to Interact")
	check(String(gi.get_binding_prompt(&"key", &"ultimate").get("shape", "")) == "unbound", "the Controls cell shows Unbound")
	# Binding the unbound action: the displaced Sand Step falls back to its default.
	check(bool(gi.set_binding(&"key", &"ultimate", {"type": "key", "physical": KEY_Q})), "binding Ultimate to Q works")
	check(gi.effective_binding(&"key", &"ultimate") == {"type": "key", "physical": KEY_Q}
		and gi.effective_binding(&"key", &"dash") == {"type": "key", "physical": KEY_SPACE},
		"Sand Step returns to its default Space (never unbound)")
	# A swap between two bound actions keeps both bound.
	check(bool(gi.set_binding(&"key", &"dash", {"type": "key", "physical": KEY_Q})), "binding Sand Step back to Q")
	check(gi.effective_binding(&"key", &"ultimate") == {"type": "key", "physical": KEY_SPACE},
		"the two actions swapped (Ultimate now Space)")
	# Refusal: no free fallback for a mandatory action.
	_load_into_service(old_path)
	check(bool(gi.set_binding(&"key", &"interact", {"type": "key", "physical": KEY_SPACE})), "Interact on Space (Sand Step had Q)")
	var before_refusal: Dictionary = (gi.settings.key_bindings as Dictionary).duplicate(true)
	var refused_before: int = gi.refused_bindings
	check(not bool(gi.set_binding(&"key", &"ultimate", {"type": "key", "physical": KEY_Q})),
		"Ultimate -> Q is refused when Sand Step's default Space is taken too")
	check(gi.settings.key_bindings == before_refusal and int(gi.refused_bindings) == refused_before + 1,
		"a refused rebind changes nothing")
	check(bool(gi.set_binding(&"key", &"ultimate", {"type": "key", "physical": KEY_R})), "a free key binds directly")
	check(_key_codes(&"ultimate") == [KEY_R], "the InputMap follows the new binding")
	# A v1 file (legacy rumble) is migrated the same way.
	var legacy_path := _fixture("old_v1.cfg")
	_write_config(legacy_path, 1, {"interact_key": {"type": "key", "physical": KEY_Q}})
	_load_into_service(legacy_path)
	check(gi.settings.loaded_version == 1 and gi.effective_binding(&"key", &"interact") == {"type": "key", "physical": KEY_Q}
		and gi.effective_binding(&"key", &"ultimate").is_empty(), "a v1 file keeps Interact on Q; Ultimate yields")
	check(gi.effective_binding(&"pad", &"ultimate") == {"type": "button", "button": JOY_BUTTON_RIGHT_STICK},
		"the controller slot without a conflict keeps R3")
	# Round trip of the explicit unbound state.
	var saved_path := _fixture("round_trip.cfg")
	check(gi.settings.save_to(saved_path) == OK, "settings save")
	var reread := InputSettings.new()
	reread.load_from(saved_path)
	check(InputSettings.is_unbound(reread.key_bindings.get(&"ultimate", {})) and reread.loaded_version == InputSettings.VERSION,
		"the unbound state survives a save (file stays version 2)")
	# A clean file (no conflict) keeps the defaults untouched.
	var clean_path := _fixture("clean.cfg")
	_write_config(clean_path, 2, {"dash_key": {"type": "key", "physical": KEY_F}})
	_load_into_service(clean_path)
	check(gi.effective_binding(&"key", &"ultimate") == {"type": "key", "physical": KEY_Q}
		and not (gi.settings.key_bindings as Dictionary).has(&"ultimate"), "without a conflict Q stays the default")
	gi.reset_bindings()
	check(_key_codes(&"ultimate") == [KEY_Q] and _pad_buttons(&"ultimate") == [JOY_BUTTON_RIGHT_STICK]
		and (gi.settings.key_bindings as Dictionary).is_empty(), "Reset restores Q and R3")
	gi.reset_settings()


func _remove_fixtures() -> void:
	for file_name in ["none_parse.cfg", "old_v2.cfg", "old_v1.cfg", "round_trip.cfg", "clean.cfg"]:
		var path := _fixture(file_name)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
