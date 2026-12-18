extends SceneTree

# ---------------------------------------------------------------------------
# ULTIMATES MODELS: the pure models and services of the Unlockable Ultimates
# patch, without gameplay scenes. Headless.
#
#   catalog      six options, two per character in slot order, unlock rules,
#                the prototype numbers (central table), copies
#                never alias the shared table, EN/DE/PL texts present
#   charge       90 active s, +0.25 s per kill up to 30 s per cycle, one
#                charge max, consume starts a new cycle, invalid input ignored
#   bridge       CHANGED CONTRACT (meta economy, one-time mastery migration): the
#                retired character mastery is gone; the second option has
#                no live rule (a legacy mastery counter unlocks nothing on a
#                schema-2 profile), the permanent economy rates are covered
#                in depth by regression/meta_economy.gd
#   unlocks      CHANGED CONTRACT (skill trees): live boss /
#                Survival evidence is recorded but unlocks NOTHING (the legacy
#                boss-victory bridge is retired; older profiles are snapshotted by
#                regression/skill_trees.gd), a bought tree node is PURCHASED
#                ownership, the aggregate boss counter is NO evidence, the
#                second option through a recorded grant, cross-character
#                isolation, live boss evidence from facts
#   persistence  codec round trip with counters/sets/unlocks/economy and
#                unknown ids, future schema and foreign owner are refused
#                unchanged, damaged JSON never yields an unlock
#   emitter      ProgressRun economy kills, qualified seconds publish per
#                whole second, cumulative facts, watermark deltas: repeated
#                runtime facts, the RESULT reconciliation, abandonment and a
#                tainted run never double-award or award at all
#   service      GameProgress under a lease: CHANGED CONTRACT (skill trees) a
#                live boss fact records the victory but gifts no Ultimate and
#                announces nothing; with an explicit recorded grant the
#                gate resolve_ultimate (NONE, corrupt, unknown, cross-character,
#                locked), nothing is equipped automatically, no live second
#                unlock however much is earned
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
const Rules := preload("res://scripts/ultimates/ultimate_rules.gd")
const Activity := preload("res://scripts/ultimates/combat_activity.gd")
const EconomyRules := preload("res://scripts/economy/meta_economy_rules.gd")
const TestPaths := preload("res://tests/support/test_paths.gd")
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
# CHANGED CONTRACT (Economy & Mastery Migration): "mastery" (33) became
# "bridge"; unlocks/persistence/emitter/service keep their minimums with the
# mastery checks replaced by economy / retained-grant checks.
const SECTION_MINIMUMS := {"catalog": 64, "charge": 25, "bridge": 16, "unlocks": 24, "persistence": 15,
	"emitter": 22, "service": 25, "input": 35}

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
	begin_section("bridge")
	_test_bridge()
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


# ---------------------------------------------------- message key helpers --
# Stored text is a stable neutral KEY; localization/en.po msgstr is the
# authoritative English. Every check keeps its own independent English literal.

func _en(text: Variant, context: String = "") -> String:
	# English source of a genuine key; "" for anything else, so a legacy
	# English literal (an in-memory alias) never passes as a stored key.
	var key := String(text)
	return LocText.source(key, context) if LocText.is_key(key, context) else ""


func _po_entries(language: String) -> Dictionary:
	# One shipped PO file as written on disk: "context\u0004key" -> msgstr
	# (header skipped). Parsed from the file, so the in-memory legacy English
	# aliases never count as catalog entries.
	var result := {}
	var entry := {}
	var field := ""
	var lines := FileAccess.get_file_as_string("res://localization/%s.po" % language).split("\n")
	lines.append("")
	for raw_line: String in lines:
		var line := raw_line.strip_edges()
		if line.begins_with("#"):
			continue
		if line.is_empty() or ((line.begins_with("msgctxt ") or line.begins_with("msgid ")) and entry.has("msgstr")):
			if entry.has("msgstr") and not String(entry.get("msgid", "")).is_empty():
				result[String(entry.get("msgctxt", "")) + "\u0004" + String(entry["msgid"])] = String(entry["msgstr"])
			entry = {}
			field = ""
			if line.is_empty():
				continue
		for field_name: String in ["msgctxt", "msgid", "msgstr"]:
			if line.begins_with(field_name + " "):
				field = field_name
				entry[field] = ""
				line = line.substr(field_name.length() + 1).strip_edges()
				break
		if not field.is_empty() and line.length() >= 2 and line.begins_with("\"") and line.ends_with("\""):
			entry[field] = String(entry[field]) + line.substr(1, line.length() - 2).c_unescape()
	return result


func _po_catalogs() -> Dictionary:
	# en / de / pl entries as written on disk.
	var catalogs := {}
	for language: String in ["en", "de", "pl"]:
		catalogs[language] = _po_entries(language)
	return catalogs


func _po_key(catalogs: Dictionary, language: String, key: String, context: String = "") -> bool:
	# true when `key` is a genuine neutral key of en.po (in `context`) and
	# `language` carries it with a non-empty msgstr keeping its placeholders.
	var slot := context + "\u0004" + key
	var english := String((catalogs.get("en", {}) as Dictionary).get(slot, ""))
	var text := String((catalogs.get(language, {}) as Dictionary).get(slot, ""))
	return LocText.is_key(key, context) and not english.is_empty() and english != key and not text.is_empty() \
		and LocText.placeholders(text) == LocText.placeholders(english)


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
		# CHANGED CONTRACT: the second option's rule is the retained grant.
		check(Catalog.unlock_rule(options[0]) == Catalog.UNLOCK_BOSS and Catalog.unlock_rule(options[1]) == Catalog.UNLOCK_RETAINED,
			"%s: first = boss victory, second = retained grant" % character)
		check(Catalog.slot_of(options[0]) == 0 and Catalog.slot_of(options[1]) == 1, "%s slot indices" % character)
		for id in options:
			check(Catalog.character_of(id) == character, "%s belongs to %s" % [id, character])
	check(Catalog.for_character(&"nobody").is_empty() and not Catalog.has(&"") and not Catalog.has(&"bogus"),
		"unknown characters/ids have no options")
	check(Catalog.CHARGE_SECONDS == 90.0 and Catalog.KILL_CHARGE_SECONDS == 0.25 and Catalog.KILL_CHARGE_CAP_SECONDS == 30.0,
		"charge numbers: 90 s, +0.25 s per kill, 30 s cap")
	# The prototype numbers (implementation start tuning).
	# CHANGED CONTRACT (Ultimate pixel-art pass, user-authorised): Sun Lance is a barrage of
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
	# CHANGED CONTRACT (Ultimate pixel-art pass, user-authorised): the travelling carrier /
	# branch lattice is replaced by instant hitscan volleys (six perpendicular
	# layers, no weapon range). Still valid and kept: 10 s, 0.3 D per target,
	# 12 targets and the 3.6 D budget per trigger.
	# Crossfire impact cluster (user-specified): the layers form ONE cluster of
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
	# CHANGED CONTRACT (Ultimate pixel-art pass, user-authorised): NINE dashes of 0.125 s
	# (was three of 0.25 s). Still valid and kept: 8 m, the 0.25 s gap, 2 D
	# per target and dash, 24 targets per dash.
	check(harvest.dashes == 9 and harvest.gap == 0.25 and harvest.dash_distance == 8.0 and harvest.dash_seconds == 0.125
		and harvest.damage_d == 2.0 and harvest.max_targets_per_dash == 24, "Last Harvest numbers (nine 8 m dashes at 64 m/s)")
	check(is_equal_approx(Catalog.duration(&"last_harvest"), 9.0 * 0.125 + 8.0 * 0.25), "Last Harvest sequence length 3.125 s")
	check(is_equal_approx(float(harvest.dashes) * float(harvest.damage_d), 18.0),
		"the changed per-target maximum is explicit: nine dashes x 2 D = 18 D (never divided back down)")
	# The numbers named in player-facing texts agree with TUNING (the catalog
	# stores description keys; their en.po English is checked).
	check(_en(Catalog.description(&"sun_lance")).contains("5 seconds") and _en(Catalog.description(&"crossfire")).contains("10 seconds")
		and _en(Catalog.description(&"dragon_breath")).contains("three") and _en(Catalog.description(&"last_harvest")).contains("8-metre")
		and _en(Catalog.description(&"last_harvest")).begins_with("Nine"),
		"descriptions name the actual duration / counts / dash length")
	# A copy never aliases the shared table.
	sun["duration"] = 99.0
	check(Catalog.tuning(&"sun_lance").duration == 5.0, "tuning() returns a copy")
	# Texts: every name/description is a neutral en.po key that EN/DE/PL carry
	# in the same context with the English placeholders (labels show English).
	var catalogs := _po_catalogs()
	for message in Catalog.source_messages():
		for language: String in catalogs:
			check(_po_key(catalogs, language, message),
				"%s.po has \"%s\"" % [language, LocText.source(message).left(32)])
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
	# Activity clock (active time and qualified combat seconds). CHANGED
	# CONTRACT (Economy & Mastery Migration): a qualified second needs BOTH a
	# recent direct hit AND recent real input (anti-AFK input window).
	var activity := Activity.new()
	check(not activity.advance(1.0, false) and activity.active_seconds == 0.0, "inactive time never counts")
	activity.advance(5.0, true)
	check(activity.active_seconds == 5.0 and activity.qualified_seconds == 0.0, "presence alone earns no qualified seconds")
	activity.note_direct_hit()
	activity.advance(1.0, true)
	check(is_equal_approx(activity.qualified_seconds, 0.0) and activity.direct_hit_steps == 1,
		"a direct hit WITHOUT any real input qualifies nothing")
	activity.note_direct_hit()
	activity.note_input()
	activity.advance(1.0, true)
	check(is_equal_approx(activity.qualified_seconds, 1.0) and activity.input_steps == 1, "a direct hit plus input qualifies the step")
	for index in range(12):
		activity.advance(1.0, true)
	check(is_equal_approx(activity.qualified_seconds, 10.0), "the window closes after 10 active seconds")
	activity.advance(30.0, false)
	check(is_equal_approx(activity.qualified_seconds, 10.0) and not activity.is_qualifying(), "pauses never extend or age the window")
	var partial := Activity.new()
	partial.note_direct_hit()
	partial.note_input()
	partial.advance(9.75, true)
	partial.advance(2.0, true)
	check(is_equal_approx(partial.qualified_seconds, 10.0), "a step crossing the boundary credits only its overlap")
	partial.advance(5.0, true)
	check(is_equal_approx(partial.qualified_seconds, 10.0), "long frames beyond the window add no credit")
	var idle := Activity.new()
	idle.note_input()
	idle.advance(1.0, true)
	for index in range(30):
		idle.note_direct_hit()
		idle.advance(1.0, true)
	# The input was applied at the start of the first (hitless) second, so
	# seconds 2..10 of its window qualify (9 s) and nothing after it.
	check(is_equal_approx(idle.qualified_seconds, 9.0),
		"AFK: hits keep landing but qualification ends 10 s after the last input (%.2f)" % idle.qualified_seconds)


# ----------------------------------------------------------------- bridge --

func _test_bridge() -> void:
	# CHANGED CONTRACT (meta economy, one-time mastery migration): the 15-level mastery
	# (MasteryRules, deleted) no longer exists. The second option has no live
	# rule; the first keeps its verified-boss bridge rule until skill trees replace it.
	check(not ResourceLoader.exists("res://scripts/ultimates/mastery_rules.gd"),
		"the retired mastery rules script is gone")
	for character: StringName in [&"gunslinger", &"scattergunner", &"desert_reaper"]:
		var second: StringName = Catalog.for_character(character)[1]
		var veteran := ProfileData.create(local)
		# A schema-2 profile carrying a stray legacy counter (never live data).
		veteran.add_counter(StringName("mastery_xp." + String(character)), 54300)
		check(not Rules.requirement_met(veteran, second) and not Rules.is_unlocked(veteran, second),
			"%s: legacy mastery XP on a live profile unlocks nothing" % character)
		check(Rules.evaluate(veteran).is_empty(), "%s: evaluation grants nothing from legacy XP" % character)
		veteran.grant_unlock(Catalog.unlock_id(second))
		check(Rules.is_unlocked(veteran, second), "%s: a recorded grant keeps the second option" % character)
	# CHANGED CONTRACT (Coin rewards, docs/ARCHITECTURE.md "Coin rewards"): the automatic
	# 1 / 10 per minute / 100 Coin rates are retired; Coins come from 5 % x 20
	# physical pickups and the 100-Coin boss chest. Point rates unchanged.
	check(EconomyRules.COIN_DROP_PERCENT == 5 and EconomyRules.COIN_DROP_VALUE == 20
		and EconomyRules.BOSS_CHEST_COINS == 100, "approved Coin sources: 5 % x 20 pickups, 100 per boss chest")
	check(EconomyRules.POINT_UNITS == 1800 and EconomyRules.UNITS_PER_KILL * 150 == 1800
		and EconomyRules.UNITS_PER_SECOND * 180 == 1800 and EconomyRules.UNITS_PER_BOSS == 3600,
		"approved Skill Point rates: 150 kills, 180 s, 2 per boss")
	var preview := EconomyRules.preview(300, 300, 1)
	check(int(preview.coins) == 0 and int(preview.points) == 5, "5 min, 300 kills, 1 boss = no automatic Coins / 5 points")
	check(int(EconomyRules.preview(5000, 0, 0).coins) == 0 and int(EconomyRules.preview(5000, 0, 0).points) == 33,
		"5000 kills: no automatic Coins, 33 points (no 600-kill cap)")
	check(int(EconomyRules.preview(0, 3600, 0).coins) == 0 and int(EconomyRules.preview(0, 3600, 0).points) == 20,
		"60 qualified minutes: no time Coins, 20 points (no 10-minute cap)")
	check(int(EconomyRules.preview(0, 0, 9).coins) == 0 and int(EconomyRules.preview(0, 0, 9).points) == 18,
		"9 bosses: no automatic Coins, 18 points (no 3-boss cap)")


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
	# CHANGED CONTRACT (skill trees): the legacy boss-victory bridge is retired
	# on a live schema-3 profile. Boss evidence is recorded (history) but no
	# longer unlocks or grants anything; the snapshot of OLDER profiles is
	# covered by regression/skill_trees.gd (migration section).
	var live := ProfileData.create(local)
	live.add_to_set(Rules.BOSS_VICTORY_SET, &"gunslinger")
	check(not Rules.is_unlocked(live, &"sun_lance") and not Rules.is_unlocked(live, &"gravity_core"),
		"a live gunslinger boss victory no longer unlocks Sun Lance (bought in the tree instead)")
	check(not Rules.is_unlocked(live, &"crossfire") and not Rules.is_unlocked(live, &"titan_scythe"),
		"another character's evidence unlocks nothing for the others")
	var granted := Rules.evaluate(live)
	check(granted.is_empty() and not live.has_unlock(&"ultimate.sun_lance"), "evaluation records no grant from boss evidence")
	var sequence := live.grant_sequence
	check(Rules.evaluate(live).is_empty() and live.grant_sequence == sequence, "a second evaluation grants nothing")
	# A purchased tree node owns the option (paid, refundable provenance).
	live.skill_trees.set_node(&"gunslinger", &"gunslinger.ultimate.sun_lance", 1, 6)
	check(Rules.is_unlocked(live, &"sun_lance") and Rules.is_purchased(live, &"sun_lance")
		and not Rules.is_retained(live, &"sun_lance") and not live.has_unlock(&"ultimate.sun_lance"),
		"a bought Sun Lance is owned as PURCHASED, never as a generic grant record")
	# A live Survival win of the Reaper is no proof on a schema-3 profile either.
	var migrated := ProfileData.create(local)
	migrated.add_to_set(&"survival_victory_characters", &"desert_reaper")
	check(not Rules.is_unlocked(migrated, &"titan_scythe") and not Rules.is_unlocked(migrated, &"sun_lance"),
		"a live Survival win of the Reaper unlocks nothing (no bridge)")
	check(Rules.evaluate(migrated).is_empty(), "and nothing is written")
	# CHANGED CONTRACT: the second option only through a recorded grant.
	var retained := ProfileData.create(local)
	retained.grant_unlock(&"ultimate.dragon_breath")
	check(Rules.is_unlocked(retained, &"dragon_breath") and not Rules.is_unlocked(retained, &"crossfire"),
		"a retained Dragon Breath grant unlocks only Dragon Breath, not the boss option")
	check(not Rules.is_unlocked(retained, &"gravity_core") and not Rules.is_unlocked(retained, &"last_harvest"),
		"retained grants are per character")
	# A recorded grant stays even if the data that earned it is gone.
	var recorded := ProfileData.create(local)
	recorded.grant_unlock(&"ultimate.last_harvest")
	check(Rules.is_unlocked(recorded, &"last_harvest") and not Rules.requirement_met(recorded, &"last_harvest"),
		"grants are never revoked")
	check(not Rules.is_unlocked(recorded, &"") and not Rules.is_unlocked(null, &"sun_lance"), "NONE and null are never unlocked")
	# apply_boss_evidence: the live first-option evidence.
	var profile := ProfileData.create(local)
	check(not Rules.apply_boss_evidence(profile, &"gunslinger", {"kills": 4}),
		"facts without a boss record nothing")
	check(Rules.apply_boss_evidence(profile, &"gunslinger", {"bosses_defeated": 1})
		and profile.set_has(Rules.BOSS_VICTORY_SET, &"gunslinger"), "a boss fact records the character")
	check(not Rules.apply_boss_evidence(profile, &"gunslinger", {"bosses_defeated": 2}), "a repeated boss fact adds nothing")
	check(not Rules.apply_boss_evidence(profile, &"scattergunner", {"bosses_defeated": -3})
		and not Rules.apply_boss_evidence(profile, &"scattergunner", {"bosses_defeated": NAN}),
		"negative or non-finite boss counts record nothing")
	check(not Rules.apply_boss_evidence(profile, &"Bad Id", {"bosses_defeated": 1}), "invalid character ids are refused")
	check(profile.counters.is_empty(), "no mastery counter is ever written")


# ------------------------------------------------------------ persistence --

func _test_persistence() -> void:
	# CHANGED CONTRACT (Economy & Mastery Migration): schema 2 with the typed
	# economy section; the retained Gravity Core grant replaces level-5 XP.
	var profile := ProfileData.create(local)
	profile.economy.credit_coins(3234)
	profile.economy.credit_units(&"gunslinger", 3234 * 9)
	profile.add_to_set(Rules.BOSS_VICTORY_SET, &"gunslinger")
	Rules.evaluate(profile)
	# CHANGED CONTRACT (skill trees): the boss set no longer grants Sun Lance;
	# the explicit grant fixture stands for an older recorded right.
	profile.grant_unlock(&"ultimate.sun_lance")
	profile.grant_unlock(&"ultimate.gravity_core")
	profile.grant_unlock(&"ultimate.future_option")
	profile.add_counter(&"retired_metric", 3)
	var text := ProfileCodec.encode(profile)
	var decoded := ProfileCodec.decode(text, local)
	var copy := decoded.profile as ProfileData
	check(int(decoded.status) == ProfileCodec.Status.OK and copy != null and copy.equals(profile),
		"the economy, the boss set and Ultimate grants round-trip exactly")
	check(copy.has_unlock(&"ultimate.sun_lance") and copy.has_unlock(&"ultimate.gravity_core"),
		"both recorded Gunslinger grants persisted")
	check(copy.has_unlock(&"ultimate.future_option") and copy.get_counter(&"retired_metric") == 3,
		"unknown ids from other versions are preserved")
	check(int(decoded.version) == ProfileCodec.SCHEMA_VERSION and ProfileCodec.SCHEMA_VERSION == 5,
		"the file is schema version 5 (CHANGED CONTRACT: skill trees 3, shared progression 4, passive loadouts 5)")
	check(Rules.is_unlocked(copy, &"gravity_core") and copy.economy.coins == 3234 and copy.economy.points(&"gunslinger") == 16
		and copy.economy.units(&"gunslinger") == 306, "3234 Coins and 16 Skill Points + 306/1800 (3234 x 9) after loading")
	var future := text.replace("\"schema_version\": %d" % ProfileCodec.SCHEMA_VERSION,
		"\"schema_version\": %d" % (ProfileCodec.SCHEMA_VERSION + 1))
	check(int(ProfileCodec.decode(future, local).status) == ProfileCodec.Status.FUTURE_SCHEMA,
		"a newer schema is refused (read-only in the service)")
	var foreign := ProfileCodec.decode(text, ProfileOwner.for_account("steam", "76561190000000001"))
	check(int(foreign.status) == ProfileCodec.Status.FOREIGN_OWNER, "a foreign owner is refused")
	var damaged := ProfileCodec.decode(text.left(int(text.length() * 0.5)), local)
	check(int(damaged.status) == ProfileCodec.Status.INVALID and damaged.profile == null, "a truncated file yields no profile")
	var tampered := text.replace("\"retired_metric\": 3", "\"retired_metric\": -40")
	check(tampered != text, "the tamper fixture really replaced the stored counter")
	var cleaned := ProfileCodec.decode(tampered, local)
	check(int(cleaned.status) == ProfileCodec.Status.OK and (cleaned.profile as ProfileData).get_counter(&"retired_metric") == 0
		and int(cleaned.rejected) >= 1, "a negative counter is dropped, not trusted")
	var forged := text.replace("\"coins\": 3234", "\"coins\": -40")
	check(forged != text and int(ProfileCodec.decode(forged, local).status) == ProfileCodec.Status.INVALID,
		"a negative wallet is never trusted: the whole file is unreadable (backup recovery)")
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
	check(backup_text is String and String(backup_text).contains("\"coins_earned\": 3234"), "the backup keeps the wallet")


# ---------------------------------------------------------------- emitter --

var _facts: Array[Dictionary] = []


func _sink(_run: ProgressRun, kind: StringName, payload: Dictionary) -> bool:
	_facts.append({"kind": kind, "payload": payload.duplicate(true)})
	return true


func _test_emitter() -> void:
	_facts.clear()
	# CHANGED CONTRACT (Economy & Mastery Migration): cumulative ECONOMY facts
	# replace the cumulative mastery XP; settlement is MetaEconomyRules.
	var run := ProgressRun.new(1, {"character_id": &"scattergunner", "mode": &"endless", "starting_map_id": &"desert_dunes"}, _sink)
	check(run.economy_kills == 0 and run.qualified_seconds == 0, "a new run has no economy facts")
	check(run.record_kill(&"walker", 11, true) and run.economy_kills == 1, "an eligible kill is tallied")
	check(run.record_kill(&"walker", 12, false) and run.economy_kills == 1 and run.runtime_kills == 2,
		"an ineligible kill counts as a kill but earns no kill currency")
	check(not run.record_kill(&"walker", 11, true) and run.economy_kills == 1, "a replayed kill token is refused")
	var last: Dictionary = _facts[_facts.size() - 1].payload
	check(int(last.economy_kills) == 1 and StringName(last.character_id) == &"scattergunner",
		"runtime facts carry the cumulative economy kills and the frozen character")
	var before := _facts.size()
	check(run.record_qualified_seconds(30) and _facts.size() == before + 1 and int(_facts[_facts.size() - 1].payload.qualified_seconds) == 30,
		"new qualified seconds are published")
	check(run.record_qualified_seconds(61) and int(_facts[_facts.size() - 1].payload.qualified_seconds) == 61,
		"the cumulative qualified seconds grow")
	check(not run.record_qualified_seconds(40) and run.qualified_seconds == 61, "qualified seconds never go back")
	run.record_kill(&"tank", 13, false)
	check(run.record_scheduled_boss(13, true) and int(_facts[_facts.size() - 1].payload.economy_bosses) == 1,
		"a verified, currency-eligible regular boss kill is an economy boss")
	# A verified boss whose death was NOT currency-eligible (unattributed,
	# debug, excluded: the Arena passes false) stays a verified boss victory
	# (bosses_defeated) but never an economy boss. Separate run, no sink (its
	# facts must not enter the replay below).
	var unpaid := ProgressRun.new(9, {"character_id": &"scattergunner", "mode": &"endless"}, Callable())
	unpaid.record_kill(&"dune_abomination", 31, false)
	check(unpaid.record_scheduled_boss(31) and unpaid.runtime_bosses == 1 and unpaid.economy_bosses == 0
		and int(unpaid.economy_facts().economy_bosses) == 0,
		"an unflagged boss death is a verified boss victory but no economy boss")
	unpaid.record_kill(&"dune_abomination", 32, false)
	check(unpaid.record_scheduled_boss(32, true) and unpaid.runtime_bosses == 2 and unpaid.economy_bosses == 1,
		"only the eligible boss of the same run counts as an economy boss")
	# Watermark deltas exactly as the service applies them (economy for the
	# frozen character, aggregates through ProgressMetrics), replayed twice.
	var profile := ProfileData.create(local)
	var watermark := {}
	for pass_index in range(2):
		for fact: Dictionary in _facts:
			EconomyRules.apply_runtime(profile.economy, run.character_id, fact.payload, watermark)
			ProgressMetrics.apply_runtime(profile, fact.payload, watermark)
	# CHANGED CONTRACT (Coin Rewards): 1 kill + 61 s + 1 boss pay NO automatic
	# Coins (formerly 111) and write no remainder;
	# 12 + 610 + 3600 = 4222 units = 2 points + 622 units.
	check(profile.economy.coins == 0 and profile.economy.coin_seconds == 0,
		"replayed checkpoints mint no Coins and no remainder")
	check(profile.economy.points(&"scattergunner") == 2 and profile.economy.units(&"scattergunner") == 622,
		"2 Skill Points + 622/1800 for the Scattergunner only")
	check(profile.set_has(Rules.BOSS_VICTORY_SET, &"scattergunner"), "the boss fact records the character's boss victory")
	check(run.finish({"victory": false, "kills": 3, "bosses_defeated": 1, "elapsed": 90.0}), "a LOST run finishes")
	var result: Dictionary = _facts[_facts.size() - 1].payload
	check(StringName(_facts[_facts.size() - 1].kind) == ProgressRun.KIND_RESULT and int(result.economy_kills) == 1
		and int(result.qualified_seconds) == 61 and int(result.economy_bosses) == 1, "the result carries the same cumulative facts")
	EconomyRules.apply_runtime(profile.economy, run.character_id, result, watermark)
	ProgressMetrics.apply_runtime(profile, result, watermark)
	ProgressMetrics.apply_run_result(profile, result, false)
	check(profile.economy.coins == 0 and profile.economy.points(&"scattergunner") == 2,
		"the result reconciliation adds nothing twice")
	check(not run.finish({}) and not run.abandon(), "a finished run accepts no second result or abandonment")
	check(not run.record_kill(&"walker", 99, true) and run.economy_kills == 1, "no kill after the result")
	# A run abandoned mid-way delivers its facts once and gains nothing more.
	_facts.clear()
	var abandoned := ProgressRun.new(2, {"character_id": &"gunslinger", "mode": &"survival"}, _sink)
	for token in range(5):
		abandoned.record_kill(&"walker", 100 + token, true)
	check(abandoned.abandon() and int((_facts[_facts.size() - 1].payload as Dictionary).get("economy_kills", 0)) == 5,
		"an abandoned run hands its live economy facts to the settlement")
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
	check(published == 0, "a tainted (debug) run publishes no economy fact")
	check(tainted.economy_kills == 1 and tainted.qualified_seconds == 600 and tainted.is_tainted(),
		"its local tally exists (1 kill + 10 minutes) but is never committed")
	tainted.abandon()
	check(_facts.size() == 1 and (_facts[0].payload as Dictionary).is_empty(), "a tainted abandonment carries no economy facts")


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
	var wallet: Dictionary = gp.get_wallet_view(&"gunslinger")
	check(int(wallet.coins) == 0 and int(wallet.points) == 0, "a fresh wallet: 0 Coins, 0 Skill Points")
	# CHANGED CONTRACT (skill trees): a live scheduled boss kill
	# still records the verified boss victory, but NO Ultimate is gifted any
	# more; both options are bought in the character's skill tree.
	var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes",
		"eligible": true})
	var writes_before: int = store.writes
	# A boss kill is never a kill-currency kill (the Arena flags it false).
	run.record_kill(&"dune_abomination", 555, false)
	check(run.record_scheduled_boss(555, true), "the boss kill is recorded")
	check(not bool(gp.is_ultimate_unlocked(&"sun_lance")) and not gp.get_profile().has_unlock(&"ultimate.sun_lance")
		and gp.get_profile().set_has(Rules.BOSS_VICTORY_SET, &"gunslinger"),
		"the first regular boss victory is recorded but gifts no Sun Lance")
	check(not unlocked_ids.has(&"ultimate.sun_lance") and int(gp.ultimates_unlocked) == 0, "no unlock is announced")
	await process_frame
	await process_frame
	check(gp.flush_now() and store.writes > writes_before, "the boss evidence is saved (runtime checkpoint flush)")
	var banner: Node = gp.banner
	check(banner != null and not (banner.get("announced") as Dictionary).has(&"ultimate.sun_lance"), "no Ultimate notice was queued")
	# The explicit grant fixture stands for an owned right from here on.
	gp.get_profile().grant_unlock(&"ultimate.sun_lance")
	check(bool(gp.is_ultimate_unlocked(&"sun_lance")), "an explicit recorded grant is authoritative")
	check(session.get_ultimate(0) == &"", "nothing is equipped automatically after the unlock")
	check(gp.resolve_ultimate(&"gunslinger", &"sun_lance") == &"sun_lance", "the unlocked option resolves")
	check(gp.resolve_ultimate(&"scattergunner", &"sun_lance") == &"" and gp.resolve_ultimate(&"gunslinger", &"crossfire") == &"",
		"cross-character requests resolve to NONE")
	check(gp.resolve_ultimate(&"gunslinger", "sun_lance") == &"sun_lance", "a String request is accepted like a StringName")
	check(not bool(gp.is_ultimate_unlocked(&"crossfire")) and not bool(gp.is_ultimate_unlocked(&"titan_scythe")),
		"no other character gained anything")
	# CHANGED CONTRACT (Economy & Mastery Migration): live facts earn Skill
	# Points without any cap, and NO amount unlocks the second option.
	# CHANGED CONTRACT (Coin Rewards): they earn NO automatic Coins any more
	# (formerly 800 / 3900 / 8600 / 8607); the point expectations are unchanged.
	for token in range(600):
		run.record_kill(&"walker", 1000 + token, true)
	run.record_qualified_seconds(600)
	# 600 kills + 600 s + 1 boss: no automatic Coins;
	# 7200 + 6000 + 3600 = 16800 units = 9 points + 600 units.
	check(int(gp.get_wallet_view(&"gunslinger").coins) == 0 and int(gp.get_wallet_view(&"gunslinger").points) == 9,
		"600 kills + 10 minutes + 1 boss = 0 Coins / 9 points checkpointed")
	check(not bool(gp.is_ultimate_unlocked(&"gravity_core")), "earning keeps Gravity Core locked (no live second unlock)")
	run.finish({"victory": false, "kills": run.runtime_kills, "bosses_defeated": 1, "elapsed": 700.0})
	check(int(gp.get_wallet_view(&"gunslinger").coins) == 0 and int(run.economy_receipt.coins) == 0
		and int(run.economy_receipt.points) == 9, "the result adds nothing twice and the receipt matches")
	for run_index in range(2):
		var big: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "eligible": true})
		for token in range(3000):
			big.record_kill(&"walker", 20000 + run_index * 10000 + token, true)
		big.record_qualified_seconds(1800)
		for boss in range(6):
			big.record_kill(&"dune_abomination", 60000 + run_index * 100 + boss, false)
			big.record_scheduled_boss(60000 + run_index * 100 + boss, true)
		big.finish({"victory": true, "kills": big.runtime_kills, "bosses_defeated": 6, "elapsed": 1800.0})
		check(int(big.economy_receipt.coins) == 0 and int(big.economy_receipt.points) == 42,
			"30-minute run %d earns 42 points and no automatic Coins (no cap)" % (run_index + 2))
	check(int(gp.get_wallet_view(&"gunslinger").coins) == 0 and int(gp.get_wallet_view(&"gunslinger").points) == 93
		and not bool(gp.is_ultimate_unlocked(&"gravity_core")), "93 points and no Coins after three runs: still no second Ultimate")
	var second: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "eligible": true})
	for token in range(7):
		second.record_kill(&"walker", 5000 + token, true)
	second.abandon()
	check(int(gp.get_wallet_view(&"gunslinger").coins) == 0 and int(second.economy_receipt.coins) == 0
		and int(gp.get_profile().economy.units(&"gunslinger")) == 600 + 7 * 12,
		"abandoning keeps the checkpointed kill units and adds nothing twice")
	check(unlocked_ids.count(&"ultimate.gravity_core") == 0, "no second unlock was ever announced")
	# A tainted run never unlocks or earns.
	var tainted: ProgressRun = gp.begin_run({"character_id": &"desert_reaper", "eligible": false, "taint_reason": "debug_fixture"})
	tainted.record_kill(&"dune_abomination", 777, true)
	tainted.record_scheduled_boss(777, true)
	check(not bool(gp.is_ultimate_unlocked(&"titan_scythe")) and int(gp.get_wallet_view(&"desert_reaper").points) == 0
		and int(gp.get_wallet_view(&"desert_reaper").coins) == 0 and not tainted.has_boss_coin_entitlement(777),
		"a tainted (debug) boss kill grants nothing (no points, no boss-chest Coin entitlement)")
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
		"\"schema_version\": %d" % ProfileCodec.SCHEMA_VERSION, "\"schema_version\": %d" % (ProfileCodec.SCHEMA_VERSION + 1))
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
	# The row stores the exact neutral key; its en.po English is the row name.
	var ultimate_row := String((controls["ACTION_NAMES"] as Dictionary).get(&"ultimate", ""))
	check(ultimate_row == "skill.ultimate" and _en(ultimate_row) == "Ultimate", "Controls menu row name")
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
