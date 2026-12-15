extends SceneTree

# ---------------------------------------------------------------------------
# META ECONOMY: the permanent economy and the one-time mastery migration
# (docs/ARCHITECTURE.md "Meta economy") without
# gameplay scenes. Headless.
#
#   CHANGED CONTRACT (Coin rewards, docs/ARCHITECTURE.md "Coin rewards"): kills, seconds
#                and bosses pay Skill Point units only; every former kill /
#                time / boss Coin expectation is now 0, the legacy Coin
#                remainder is inert, and Coins come from verified claims
#                (MetaEconomyRules.credit_coin_claim). Point expectations,
#                codec, migration and store checks are unchanged.
#   rates        the approved rates and the four worked examples, exact
#                fractions across runs (Coin seconds, point units), mixed
#                migration + runtime fractions, per-character isolation with
#                a GLOBAL Coin sum, no 600-kill / 10-minute / 3-boss cap,
#                a 30-minute and a long Endless run, overflow saturation,
#                malformed / negative / NaN inputs earn nothing; SATURATED
#                lifetime telemetry (coins_earned / points_earned at the
#                bound, wallet spent) never disables later income
#   settlement   MetaEconomyRules.apply_runtime watermark idempotence:
#                repeated, stale, reordered and duplicate facts, the RESULT
#                reconciliation, the frozen character (never the payload's),
#                the run receipt, older facts without economy keys; a
#                verified boss that is NOT currency-eligible pays nothing
#   codec        current-schema (ProfileCodec.SCHEMA_VERSION) round trip, STRICT economy validation (missing,
#                older / negative / fractional / string section version,
#                negative, coins > earned, remainder out of range, points >
#                earned, bad ids, a receipt that does not add up, receipt XP
#                above the schema-1 bound, amounts above the economy bound),
#                a NEWER section version is FUTURE_SCHEMA (not INVALID),
#                3,000,000,000 Coins round-trip exactly, unknown character
#                ids preserved, future root schema (SCHEMA_VERSION + 1),
#                foreign owner (refused BEFORE
#                any migration)
#   migration    schema-1 fixtures 0 / 100 / 3000 / 54300 XP per character,
#                three characters mixed, the global Coin SUM, recorded
#                earlier-curve grants kept, legitimate missing grants
#                restored (boss / Survival evidence, legacy level 5), absent
#                evidence never unlocks (2999 XP, global boss counter),
#                unknown ids and foreign mastery counters preserved,
#                deterministic re-decode, receipt == credits; the LARGEST
#                valid credit (3 x 1,000,000,000 XP = 3,000,000,000 Coins,
#                5,000,000 points each) is exact; a FULL unlock map (256
#                unknown ids) keeps all 6 due rights via the receipt and
#                every unknown id
#   store        the real save protocol (MemoryProfileStore + failure
#                injection): a schema-1 primary migrates once and is saved
#                as the current schema; a retried save after a failure cannot pay
#                twice; backup / temp recovery picks the newest valid copy
#                and never multiplies; a future-schema or foreign file is
#                never written; a newer ECONOMY SECTION in the primary, the
#                temp or the backup is never quarantined or overwritten
#   service      GameProgress under leases: a schema-1 profile loads migrated
#                QUIETLY (no write, no notice), a live run settles once and
#                saves the current schema with the receipt, a reload never re-migrates,
#                tainted / stale / duplicate facts earn nothing, read-only
#                profiles stay unwritten, ending the lease restores everything
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a section
# below its minimum fails as "FAIL: SECTION INCOMPLETE". The summary is
# "META ECONOMY checks=N failures=M sections=6/6".
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/meta_economy.gd
# All four persistence leases are taken first; the real input/locale/audio/
# progress files are compared by SHA-256. Every store is in memory.
# ---------------------------------------------------------------------------

const EconomyRules := preload("res://scripts/economy/meta_economy_rules.gd")
const Economy := preload("res://scripts/progression/profiles/profile_economy.gd")
const Migration := preload("res://scripts/progression/profiles/legacy_mastery_migration.gd")
const Catalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const Rules := preload("res://scripts/ultimates/ultimate_rules.gd")
const FaultyStore := preload("res://tests/fixtures/faulty_memory_profile_store.gd")
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"rates": 32, "settlement": 18, "codec": 28, "migration": 54, "store": 22, "service": 22}
const CHARACTERS: Array[StringName] = [&"gunslinger", &"scattergunner", &"desert_reaper"]

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var local: ProfileOwner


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
	local = ProfileOwner.local_owner()
	var stamps := _file_stamps()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	begin_section("rates")
	_test_rates()
	end_section()
	begin_section("settlement")
	_test_settlement()
	end_section()
	begin_section("codec")
	_test_codec()
	end_section()
	begin_section("migration")
	_test_migration()
	end_section()
	begin_section("store")
	_test_store()
	end_section()
	begin_section("service")
	await _test_service()
	end_section()
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.2, true, false, true).timeout
	print("META ECONOMY checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _v1_text(counters: Dictionary, sets: Dictionary = {}, unlocks: Dictionary = {}, revision: int = 4) -> String:
	# A schema-1 file exactly as a pre-economy build wrote it.
	var sequence := 0
	for key: Variant in unlocks:
		sequence = maxi(sequence, int(unlocks[key]))
	return JSON.stringify({"format": ProfileCodec.FORMAT, "schema_version": 1, "profile_id": "local",
		"owner": {"kind": "local", "account": ""}, "revision": revision, "grant_sequence": sequence,
		"counters": counters, "bests": {}, "sets": sets, "achievements": {}, "unlocks": unlocks}, "\t", true)


func _set_wallet(data: Dictionary, amount: int) -> void:
	# A wallet of `amount` with matching lifetime telemetry (raw JSON data).
	var economy: Dictionary = data.economy
	economy.coins = amount
	economy.coins_earned = amount


func _set_receipt_xp(data: Dictionary, xp: int) -> void:
	# A self-consistent receipt (coins == the XP entry) with a matching wallet.
	_set_wallet(data, xp)
	var economy: Dictionary = data.economy
	economy.migration = {"from_schema": 1, "coins": xp, "legacy_mastery_xp": {"gunslinger": xp}, "ultimates": {}}


func _future_economy_text(profile: ProfileData) -> String:
	# The profile as a NEWER game would write it: the same (current) root
	# schema, but an economy section version this game does not know (with a
	# new field).
	var data: Dictionary = JSON.parse_string(ProfileCodec.encode(profile))
	var economy: Dictionary = data.economy
	economy.version = Economy.VERSION + 1
	economy["future_tree"] = {"nodes": ["alpha"]}
	return JSON.stringify(data, "\t", true) + "\n"


func _future_root_text(profile: ProfileData, ahead: int = 1) -> String:
	# The profile as a NEWER game would write it: a root schema_version
	# above ProfileCodec.SCHEMA_VERSION, built from the parsed current file
	# (a text replace of an older number would leave a CURRENT file).
	var data: Dictionary = JSON.parse_string(ProfileCodec.encode(profile))
	data.schema_version = ProfileCodec.SCHEMA_VERSION + ahead
	return JSON.stringify(data, "\t", true) + "\n"


func _decode(text: String) -> ProfileData:
	var decoded := ProfileCodec.decode(text, local)
	return decoded.profile as ProfileData if int(decoded.status) == ProfileCodec.Status.OK else null


# ------------------------------------------------------------------ rates --

func _test_rates() -> void:
	# CHANGED CONTRACT (Coin rewards, docs/ARCHITECTURE.md "Coin rewards"): kills, qualified
	# seconds and bosses pay Skill Point units ONLY; no automatic Coins. Every
	# point expectation below is unchanged; every Coin expectation is now 0.
	var a := EconomyRules.preview(120, 180, 0)
	check(int(a.coins) == 0 and int(a.points) == 1 and int(a.units) == 1440,
		"3 min, 120 kills, 0 bosses: no automatic Coins, 1 point, 1440/1800 kept")
	var b := EconomyRules.preview(300, 300, 1)
	check(int(b.coins) == 0 and int(b.points) == 5 and int(b.units) == 1200, "5 min, 300 kills, 1 boss: 0 Coins / 5 points")
	var c := EconomyRules.preview(1200, 900, 3)
	check(int(c.coins) == 0 and int(c.points) == 19 and int(c.units) == 0, "15 min, 1200 kills, 3 bosses: 0 Coins / 19 points")
	var d := EconomyRules.preview(3000, 1800, 6)
	check(int(d.coins) == 0 and int(d.points) == 42 and int(d.units) == 0, "30 min, 3000 kills, 6 bosses: 0 Coins / 42 points")
	check(int(EconomyRules.preview(150, 0, 0).points) == 1 and int(EconomyRules.preview(149, 0, 0).points) == 0,
		"one point per 150 kills")
	check(int(EconomyRules.preview(0, 180, 0).points) == 1 and int(EconomyRules.preview(0, 179, 0).points) == 0,
		"one point per 180 qualified seconds")
	check(int(EconomyRules.preview(0, 0, 1).points) == 2 and int(EconomyRules.preview(0, 0, 1).coins) == 0,
		"a verified boss: +2 points, no automatic Coins (its 100 Coins live in its chest)")
	check(int(EconomyRules.preview(0, 59, 0, 5).coins) == 0 and int(EconomyRules.preview(0, 59, 0, 5).coin_seconds) == 5,
		"59 s on a legacy 5 s remainder: no time Coin, the remainder stays inert (5)")
	# Exact fractions across runs (one economy, several runs).
	var economy := Economy.new()
	var total_coins := 0
	for run in range(4):
		total_coins += int(EconomyRules.credit(economy, &"gunslinger", 37, 5, 0).coins)
	check(total_coins == 0 and economy.coin_seconds == 0 and economy.coins == 0,
		"4 runs x 5 s: no time Coins and no remainder is ever written")
	check(economy.points(&"gunslinger") == 1 and economy.units(&"gunslinger") == 4 * (37 * 12 + 50) - 1800,
		"4 x (37 kills + 5 s) = 1976 units = 1 point + 176 units, nothing truncated")
	var halves := Economy.new()
	EconomyRules.credit(halves, &"desert_reaper", 75, 0, 0)
	check(halves.points(&"desert_reaper") == 0 and halves.units(&"desert_reaper") == 900, "75 kills = half a point kept")
	EconomyRules.credit(halves, &"desert_reaper", 75, 0, 0)
	check(halves.points(&"desert_reaper") == 1 and halves.units(&"desert_reaper") == 0, "two halves make one whole point")
	# Mixed migration + runtime fractions: 100 legacy XP (900 units) + 90 s.
	var mixed := _decode(_v1_text({"mastery_xp.scattergunner": 100}))
	check(mixed != null and mixed.economy.units(&"scattergunner") == 900 and mixed.economy.coins == 100,
		"100 legacy XP: 100 Coins and half a point")
	EconomyRules.credit(mixed.economy, &"scattergunner", 0, 90, 0)
	check(mixed.economy.points(&"scattergunner") == 1 and mixed.economy.units(&"scattergunner") == 0
		and mixed.economy.coins == 100, "+90 qualified s (900 units, no Coins) completes the migrated half point")
	# Per-character isolation; Coins are one global sum (of verified claims).
	var shared := Economy.new()
	EconomyRules.credit(shared, &"gunslinger", 150, 0, 0)
	EconomyRules.credit(shared, &"scattergunner", 300, 0, 0)
	check(shared.points(&"gunslinger") == 1 and shared.points(&"scattergunner") == 2 and shared.points(&"desert_reaper") == 0,
		"points belong to the character that earned them")
	var shared_mark := {}
	EconomyRules.credit_coin_claim(shared, EconomyRules.CLAIM_PICKUP, 20, shared_mark)
	EconomyRules.credit_coin_claim(shared, EconomyRules.CLAIM_BOSS_CHEST, 100, {})
	check(shared.coins == 120 and shared.coins_earned == 120,
		"kills pay no Coins; Coins are one global sum of verified claims (20 + 100)")
	# No per-run caps (the retired 600 kills / 10 min / 3 bosses) and no
	# automatic Coins at any size.
	check(int(EconomyRules.preview(5000, 0, 0).coins) == 0, "5000 kills: no automatic Coins")
	check(int(EconomyRules.preview(0, 3600, 0).coins) == 0, "60 qualified minutes: no time Coins")
	check(int(EconomyRules.preview(0, 0, 12).coins) == 0 and int(EconomyRules.preview(0, 0, 12).points) == 24,
		"12 bosses: no automatic Coins, 24 points (no 3-boss cap)")
	var endless := EconomyRules.preview(20000, 7200, 24)
	check(int(endless.coins) == 0 and int(endless.points) == floori((20000 * 12 + 7200 * 10 + 24 * 3600) / 1800.0),
		"a 2-hour Endless run is paid linearly in points, never diminished, and mints no Coins")
	# Bounds, overflow and malformed input.
	check(int(EconomyRules.preview(-5, -10, -1).coins) == 0 and int(EconomyRules.preview(-5, -10, -1).points) == 0,
		"negative inputs earn nothing")
	var full := Economy.new()
	full.credit_coins(Economy.MAX_VALUE - 5)
	check(full.credit_coins(100) == 5 and full.coins == Economy.MAX_VALUE and full.coins_earned == Economy.MAX_VALUE,
		"the wallet saturates at the bound, never wraps")
	check(full.credit_coins(1) == 0 and full.coins >= 0, "a saturated wallet stays bounded and non-negative")
	# Saturated LIFETIME telemetry never disables later income: a valid
	# profile that reached the telemetry bound and spent its wallet down
	# keeps earning (only the spendable wallet has a ceiling).
	var spent := ProfileData.create(local)
	spent.economy.coins_earned = Economy.MAX_VALUE
	spent.economy.characters["gunslinger"] = {"points": 0, "points_earned": Economy.MAX_VALUE, "units": 0}
	var spent_copy := _decode(ProfileCodec.encode(spent))
	check(spent_copy != null and spent_copy.economy.coins == 0 and spent_copy.economy.coins_earned == Economy.MAX_VALUE,
		"a spent wallet with saturated telemetry is a VALID profile (round trip)")
	check(spent_copy != null and spent_copy.economy.credit_coins(10) == 10 and spent_copy.economy.coins == 10
		and spent_copy.economy.coins_earned == Economy.MAX_VALUE, "saturated coins_earned: credit_coins(10) still pays 10")
	check(spent_copy != null and spent_copy.economy.credit_units(&"gunslinger", 1800) == 1
		and spent_copy.economy.points(&"gunslinger") == 1 and spent_copy.economy.units(&"gunslinger") == 0,
		"saturated points_earned: 1800 units still grant 1 spendable point")
	var spent_mark := {}
	var spent_live: Economy = _decode(ProfileCodec.encode(spent)).economy
	EconomyRules.apply_runtime(spent_live, &"gunslinger", {"economy_kills": 150, "qualified_seconds": 6, "economy_bosses": 1}, spent_mark)
	EconomyRules.credit_coin_claim(spent_live, EconomyRules.CLAIM_BOSS_CHEST, 100, spent_mark)
	check(spent_live.coins == 100 and spent_live.points(&"gunslinger") == 3
		and int(EconomyRules.receipt(spent_mark).coins) == 100 and int(EconomyRules.receipt(spent_mark).points) == 3,
		"a live run on saturated telemetry pays its full points and a full verified Coin claim; the receipt states them")
	var huge := Economy.new()
	EconomyRules.credit(huge, &"gunslinger", EconomyRules.MAX_RUN_KILLS * 5, EconomyRules.MAX_RUN_SECONDS * 5, 99999999)
	# Forged per-run amounts can never mint Coins any more (Coin Rewards).
	check(huge.coins == 0 and huge.coin_seconds == 0, "forged per-run amounts mint no Coins (%d)" % huge.coins)
	check(huge.units(&"gunslinger") >= 0 and huge.units(&"gunslinger") < 1800 and huge.points(&"gunslinger") > 0,
		"the remainder always stays inside 0..1799")
	check(Economy.new().credit_units(&"Bad Id", 1800) == 0 and Economy.new().credit_units(&"gunslinger", -5) == 0,
		"invalid ids and negative units credit nothing")
	var crowded := Economy.new()
	for index in range(Economy.MAX_CHARACTERS + 5):
		crowded.credit_units(StringName("hero_%d" % index), 1800)
	check(crowded.characters.size() == Economy.MAX_CHARACTERS, "the per-character map is bounded")
	check(EconomyRules.COIN_SECONDS == 6 and EconomyRules.POINT_UNITS == 1800, "common denominators 6 s and 1800 units")


# ------------------------------------------------------------- settlement --

func _test_settlement() -> void:
	var economy := Economy.new()
	var mark := {}
	# CHANGED CONTRACT (Coin Rewards): settlement pays Skill Point units only;
	# the watermark idempotence is asserted on the units now (Coins stay 0).
	check(not EconomyRules.apply_runtime(economy, &"gunslinger", {"kills": 9}, mark), "facts without economy keys pay nothing")
	check(EconomyRules.apply_runtime(economy, &"gunslinger", {"economy_kills": 10}, mark) and economy.coins == 0
		and economy.units(&"gunslinger") == 120, "the first checkpoint pays its 10 kills as 120 units, no Coins")
	check(not EconomyRules.apply_runtime(economy, &"gunslinger", {"economy_kills": 10}, mark)
		and economy.units(&"gunslinger") == 120, "a repeated checkpoint pays nothing")
	check(not EconomyRules.apply_runtime(economy, &"gunslinger", {"economy_kills": 4}, mark)
		and economy.units(&"gunslinger") == 120, "a stale lower value never subtracts or re-pays")
	EconomyRules.apply_runtime(economy, &"gunslinger", {"economy_kills": 12, "qualified_seconds": 6, "economy_bosses": 1}, mark)
	check(economy.coins == 0 and economy.points(&"gunslinger") == 2 and economy.units(&"gunslinger") == 120 + 24 + 60 + 3600 - 3600,
		"only the delta is paid (2 kills, 6 s, 1 boss = 3684 units), no Coins")
	EconomyRules.apply_runtime(economy, &"gunslinger", {"economy_kills": 12, "qualified_seconds": 3, "economy_bosses": 0}, mark)
	check(economy.coins == 0 and economy.points(&"gunslinger") == 2 and economy.units(&"gunslinger") == 204,
		"out-of-order facts never re-pay")
	var receipt := EconomyRules.receipt(mark)
	check(int(receipt.coins) == 0 and int(receipt.kills) == 12 and int(receipt.seconds) == 6 and int(receipt.bosses) == 1,
		"the receipt records exactly what was settled (no Coins)")
	check(int(receipt.points) == economy.points(&"gunslinger"), "the receipt's points match the credited points")
	check(not EconomyRules.apply_runtime(economy, &"", {"economy_kills": 50}, {}), "no character, no settlement")
	EconomyRules.apply_runtime(economy, &"desert_reaper", {"economy_kills": 150, "character_id": &"gunslinger"}, {})
	check(economy.points(&"desert_reaper") == 1 and economy.points(&"gunslinger") == 2,
		"the frozen run character is credited, never the payload's character id")
	var nan_mark := {}
	check(not EconomyRules.apply_runtime(economy, &"gunslinger", {"economy_kills": NAN, "qualified_seconds": INF,
		"economy_bosses": -4}, nan_mark), "NaN / INF / negative facts settle nothing")
	check(not EconomyRules.apply_runtime(economy, &"gunslinger", {"economy_kills": "500"}, {}), "string facts settle nothing")
	# A full run lifecycle through ProgressRun, replayed in every order.
	var facts: Array[Dictionary] = []
	var sink := func(_run: ProgressRun, kind: StringName, payload: Dictionary) -> bool:
		facts.append({"kind": kind, "payload": payload.duplicate(true)})
		return true
	var run := ProgressRun.new(1, {"character_id": &"scattergunner", "mode": &"endless"}, sink)
	for token in range(30):
		run.record_kill(&"walker", 100 + token, true)
	run.record_qualified_seconds(65)
	run.record_kill(&"dune_abomination", 999, false)
	run.record_scheduled_boss(999, true)
	# A second VERIFIED boss whose death was not currency-eligible (the Arena
	# passes false for an unattributed / debug / excluded death): it counts
	# as a boss victory (bosses_defeated) but never as an economy boss.
	run.record_kill(&"dune_abomination", 1000, false)
	run.record_scheduled_boss(1000)
	check(run.runtime_bosses == 2 and run.economy_bosses == 1, "two verified bosses, one currency-eligible")
	run.finish({"victory": false, "kills": 32, "bosses_defeated": 5, "elapsed": 70.0})
	var final_payload: Dictionary = facts[facts.size() - 1].payload
	check(int(final_payload.bosses_defeated) == 5 and int(final_payload.economy_bosses) == 1,
		"the result's boss totals never feed the economy boss count")
	var forward := Economy.new()
	var forward_mark := {}
	for fact: Dictionary in facts:
		EconomyRules.apply_runtime(forward, run.character_id, fact.payload, forward_mark)
	var backward := Economy.new()
	var backward_mark := {}
	for index in range(facts.size() - 1, -1, -1):
		EconomyRules.apply_runtime(backward, run.character_id, facts[index].payload, backward_mark)
		EconomyRules.apply_runtime(backward, run.character_id, facts[index].payload, backward_mark)
	check(forward.coins == 0 and forward.coin_seconds == 0, "30 kills + 65 s + 1 boss = no automatic Coins, no remainder")
	check(backward.equals(forward), "replaying the facts backwards and twice settles exactly the same economy")
	check(forward.units(&"scattergunner") == (30 * 12 + 650 + 3600) % 1800 and forward.points(&"scattergunner") == 2,
		"4610 units = 2 points + 1010 units")
	check(int(EconomyRules.receipt(forward_mark).coins) == 0 and int(EconomyRules.receipt(forward_mark).points) == 2,
		"the run receipt is 0 Coins, 2 points")


# ------------------------------------------------------------------ codec --

func _test_codec() -> void:
	var profile := ProfileData.create(local)
	EconomyRules.credit(profile.economy, &"gunslinger", 300, 300, 1)
	EconomyRules.credit(profile.economy, &"future_hero", 75, 0, 0)
	profile.add_counter(&"enemies_defeated", 301)
	var text := ProfileCodec.encode(profile)
	var parsed: Dictionary = JSON.parse_string(text)
	# CHANGED CONTRACT (skill trees, then shared progression): the root
	# schema is 5 (passive loadouts); the economy section
	# itself is unchanged (version 1).
	check(int(parsed.schema_version) == ProfileCodec.SCHEMA_VERSION and ProfileCodec.SCHEMA_VERSION == 5
		and parsed.economy is Dictionary and int(parsed.economy.version) == 1,
		"the current root schema (5) with the unchanged versioned economy section")
	check(not (parsed.counters as Dictionary).has("coins") and not String(text).contains("mastery_xp"),
		"the economy never abuses the generic counters")
	var copy := _decode(text)
	check(copy != null and copy.equals(profile), "the economy round-trips exactly")
	check(copy != null and copy.economy.units(&"future_hero") == 900, "unknown character balances are preserved")
	var bad_cases := {
		"missing section": func(data: Dictionary) -> void: data.erase("economy"),
		"older section version 0": func(data: Dictionary) -> void: data.economy.version = 0,
		"negative section version": func(data: Dictionary) -> void: data.economy.version = -2,
		"fractional section version": func(data: Dictionary) -> void: data.economy.version = 1.5,
		"string section version": func(data: Dictionary) -> void: data.economy.version = "2",
		"missing section version": func(data: Dictionary) -> void: data.economy.erase("version"),
		"receipt XP above the schema-1 bound": func(data: Dictionary) -> void: _set_receipt_xp(data, Economy.MAX_LEGACY_XP + 1),
		"coins above the economy bound": func(data: Dictionary) -> void: _set_wallet(data, Economy.MAX_VALUE + 1),
		"negative coins": func(data: Dictionary) -> void: data.economy.coins = -1,
		"coins above earned": func(data: Dictionary) -> void: data.economy.coins = int(data.economy.coins_earned) + 1,
		"fractional coins": func(data: Dictionary) -> void: data.economy.coins = 1.5,
		"remainder 6 s": func(data: Dictionary) -> void: data.economy.coin_seconds = 6,
		"units 1800": func(data: Dictionary) -> void: data.economy.characters.gunslinger.units = 1800,
		"points above earned": func(data: Dictionary) -> void: data.economy.characters.gunslinger.points = 999,
		"bad character id": func(data: Dictionary) -> void: data.economy.characters["Bad Id"] = {"points": 0, "points_earned": 0, "units": 0},
		"receipt does not add up": func(data: Dictionary) -> void: data.economy.migration = {"from_schema": 1, "coins": 5,
			"legacy_mastery_xp": {"gunslinger": 4}, "ultimates": {}},
		"bad receipt provenance": func(data: Dictionary) -> void: data.economy.migration = {"from_schema": 1, "coins": 0,
			"legacy_mastery_xp": {}, "ultimates": {"ultimate.sun_lance": "bought"}},
	}
	for label: String in bad_cases:
		var data: Dictionary = JSON.parse_string(text)
		(bad_cases[label] as Callable).call(data)
		var result := ProfileCodec.decode(JSON.stringify(data), local)
		check(int(result.status) == ProfileCodec.Status.INVALID and result.profile == null,
			"a malformed economy invalidates the file (backup recovery): " + label)
	var future := ProfileCodec.decode(_future_root_text(profile), local)
	check(int(future.status) == ProfileCodec.Status.FUTURE_SCHEMA and future.profile == null,
		"a newer root schema (SCHEMA_VERSION + 1) is never interpreted")
	# CHANGED CONTRACT (forward-version protection): a NEWER economy section version is protected
	# like a newer root schema (FUTURE_SCHEMA, read-only), never "damaged".
	var future_section := ProfileCodec.decode(_future_economy_text(profile), local)
	check(int(future_section.status) == ProfileCodec.Status.FUTURE_SCHEMA and future_section.profile == null,
		"a newer economy section version is FUTURE_SCHEMA (never INVALID, never interpreted)")
	var far_future: Dictionary = JSON.parse_string(text)
	far_future.economy.version = 999
	check(int(ProfileCodec.decode(JSON.stringify(far_future), local).status) == ProfileCodec.Status.FUTURE_SCHEMA,
		"any larger integral section version is FUTURE_SCHEMA")
	var foreign_future := ProfileCodec.decode(_future_economy_text(profile).replace("\"kind\": \"local\"", "\"kind\": \"steam\""), local)
	check(int(foreign_future.status) == ProfileCodec.Status.FOREIGN_OWNER, "the owner check still comes first (foreign wins)")
	# The largest valid amounts survive the JSON round trip EXACTLY.
	var rich := ProfileData.create(local)
	rich.economy.credit_coins(3000000000)
	rich.economy.credit_units(&"gunslinger", 9000000000)
	var rich_text := ProfileCodec.encode(rich)
	var rich_copy := _decode(rich_text)
	check(rich_copy != null and rich_copy.equals(rich) and rich_copy.economy.coins == 3000000000
		and rich_copy.economy.points(&"gunslinger") == 5000000, "3,000,000,000 Coins / 5,000,000 points round-trip exactly")
	var ceiling := ProfileData.create(local)
	ceiling.economy.credit_coins(Economy.MAX_VALUE)
	var ceiling_copy := _decode(ProfileCodec.encode(ceiling))
	check(ceiling_copy != null and ceiling_copy.economy.coins == Economy.MAX_VALUE and Economy.MAX_VALUE < 9007199254740992,
		"the economy bound itself is JSON-exact (below 2^53) and round-trips")
	var foreign_v1 := _v1_text({"mastery_xp.gunslinger": 3000}).replace("\"kind\": \"local\"", "\"kind\": \"steam\"")
	var foreign := ProfileCodec.decode(foreign_v1, local)
	check(int(foreign.status) == ProfileCodec.Status.FOREIGN_OWNER and foreign.profile == null,
		"a foreign schema-1 file is refused before any migration")


# -------------------------------------------------------------- migration --

func _test_migration() -> void:
	# Per-character fixtures 0 / 100 / 3000 / 54300 XP.
	var expected := {0: [0, 0, 0], 100: [100, 0, 900], 3000: [3000, 15, 0], 54300: [54300, 271, 900]}
	for xp: int in expected:
		var counters := {} if xp == 0 else {"mastery_xp.desert_reaper": xp}
		var migrated := _decode(_v1_text(counters))
		var row: Array = expected[xp]
		check(migrated != null and migrated.economy.coins == int(row[0]) and migrated.economy.coins_earned == int(row[0]),
			"%d XP -> %d Coins" % [xp, int(row[0])])
		check(migrated != null and migrated.economy.points(&"desert_reaper") == int(row[1])
			and migrated.economy.units(&"desert_reaper") == int(row[2]),
			"%d XP -> %d points + %d/1800 of the SAME character" % [xp, int(row[1]), int(row[2])])
		check(migrated != null and migrated.economy.points(&"gunslinger") == 0 and migrated.economy.points(&"scattergunner") == 0,
			"%d XP: no other character gains points" % xp)
		check(migrated != null and migrated.economy.has_migration() and int(migrated.economy.migration.coins) == int(row[0])
			and not migrated.counters.has("mastery_xp.desert_reaper"),
			"%d XP: the receipt equals the credit and the live counter is retired" % xp)
	var big := _decode(_v1_text({"mastery_xp.desert_reaper": 54300}))
	check(big != null and big.has_unlock(&"ultimate.last_harvest")
		and String(big.economy.migrated_ultimates().get("ultimate.last_harvest", "")) == Economy.PROVENANCE_LEGACY_LEVEL,
		"54300 XP: the legitimate level-5 Last Harvest right is materialized with provenance (no cap, surplus banked)")
	# Three characters mixed: Coins are SUMMED once, points stay per character.
	var mixed := _decode(_v1_text({"mastery_xp.gunslinger": 100, "mastery_xp.scattergunner": 3000,
		"mastery_xp.desert_reaper": 54300, "mastery_xp.future_hero": 777, "runs_completed": 9}))
	check(mixed != null and mixed.economy.coins == 100 + 3000 + 54300, "the GLOBAL Coin wallet is the sum (57400)")
	check(mixed != null and mixed.economy.points(&"gunslinger") == 0 and mixed.economy.units(&"gunslinger") == 900
		and mixed.economy.points(&"scattergunner") == 15 and mixed.economy.points(&"desert_reaper") == 271,
		"each character keeps exactly its own converted points")
	check(mixed != null and mixed.get_counter(&"mastery_xp.future_hero") == 777 and mixed.economy.points(&"future_hero") == 0,
		"a mastery counter of an unknown id is preserved untouched and credits nothing")
	check(mixed != null and mixed.get_counter(&"runs_completed") == 9, "unrelated counters survive")
	check(mixed != null and (mixed.economy.migration.legacy_mastery_xp as Dictionary).size() == 3,
		"the receipt lists the three converted characters")
	# Ultimate rights: recorded, restored, refused.
	var recorded := _decode(_v1_text({"mastery_xp.gunslinger": 1200}, {}, {"ultimate.gravity_core": 1}))
	check(recorded != null and recorded.has_unlock(&"ultimate.gravity_core")
		and String(recorded.economy.migrated_ultimates().get("ultimate.gravity_core", "")) == Economy.PROVENANCE_RECORDED,
		"a grant recorded under the retired 985-XP curve (1200 XP) is preserved")
	check(recorded != null and Rules.is_unlocked(recorded, &"gravity_core"), "the preserved grant stays equippable")
	var boss := _decode(_v1_text({}, {"boss_victory_characters": ["scattergunner"]}))
	check(boss != null and boss.has_unlock(&"ultimate.crossfire")
		and String(boss.economy.migrated_ultimates().get("ultimate.crossfire", "")) == Economy.PROVENANCE_BOSS,
		"verified per-character boss evidence materializes the missing first grant")
	check(boss != null and not boss.has_unlock(&"ultimate.sun_lance") and not boss.has_unlock(&"ultimate.titan_scythe"),
		"boss evidence never unlocks other characters")
	var survival := _decode(_v1_text({}, {"survival_victory_characters": ["gunslinger"]}))
	check(survival != null and survival.has_unlock(&"ultimate.sun_lance"), "a verified Survival win counts as boss evidence")
	var level5 := _decode(_v1_text({"mastery_xp.scattergunner": 3000}))
	check(level5 != null and level5.has_unlock(&"ultimate.dragon_breath") and not level5.has_unlock(&"ultimate.crossfire"),
		"exactly 3000 XP (current level 5) restores Dragon Breath only")
	var short := _decode(_v1_text({"mastery_xp.scattergunner": 2999}))
	check(short != null and not short.has_unlock(&"ultimate.dragon_breath") and not Rules.is_unlocked(short, &"dragon_breath"),
		"2999 XP: no free unlock (no fallback to the retired 985 curve)")
	var retired_curve := _decode(_v1_text({"mastery_xp.gunslinger": 985}))
	check(retired_curve != null and not retired_curve.has_unlock(&"ultimate.gravity_core"),
		"985 XP without a recorded grant stays locked (no retired-curve fallback)")
	var global := _decode(_v1_text({"scheduled_bosses_defeated": 40, "mastery_xp.gunslinger": 10}))
	check(global != null and global.unlocks.is_empty() and global.economy.migrated_ultimates().is_empty(),
		"the global boss COUNT grants no Ultimate to anybody")
	var unknown := _decode(_v1_text({}, {"retired_set": ["alpha"]}, {"ultimate.future_option": 3, "character.future": 1}))
	check(unknown != null and unknown.has_unlock(&"ultimate.future_option") and unknown.has_unlock(&"character.future")
		and unknown.set_has(&"retired_set", &"alpha"), "unknown unlock ids and sets are preserved")
	check(unknown != null and unknown.grant_sequence >= 3, "the grant sequence stays ahead of every recorded grant")
	# Determinism, idempotence, receipt integrity.
	var source := _v1_text({"mastery_xp.gunslinger": 4321, "mastery_xp.desert_reaper": 3000},
		{"boss_victory_characters": ["gunslinger"]})
	var first := _decode(source)
	var second := _decode(source)
	check(first != null and second != null and first.equals(second), "decoding the same schema-1 copy twice is identical")
	var saved := _decode(ProfileCodec.encode(first))
	check(saved != null and saved.equals(first), "the migrated profile round-trips as the current schema without change")
	Migration.migrate_v1(saved)
	check(saved.equals(first), "a second migration call on a migrated profile changes nothing")
	check(first.economy.coins == 4321 + 3000 and int(first.economy.migration.coins) == first.economy.coins_earned,
		"credits and receipt match exactly: no marker without credits, no credits without marker")
	check(first.has_unlock(&"ultimate.sun_lance") and first.has_unlock(&"ultimate.gravity_core")
		and first.has_unlock(&"ultimate.last_harvest") and not first.has_unlock(&"ultimate.titan_scythe"),
		"rights: boss Sun Lance, level-5 Gravity Core and Last Harvest; Titan Scythe has no evidence")
	check(first.counters.is_empty(), "no live mastery counter survives the migration")
	var empty := _decode(_v1_text({}))
	check(empty != null and empty.economy.has_migration() and empty.economy.coins == 0 and empty.unlocks.is_empty(),
		"a profile without mastery is migrated with an empty receipt and no credit")
	# THE LARGEST VALID schema-1 credit: three counters at the old bound
	# (1,000,000,000 each) convert EXACTLY (1 XP -> 1 Coin, never clipped).
	var old_max := ProfileData.MAX_VALUE
	var maxed := _decode(_v1_text({"mastery_xp.gunslinger": old_max, "mastery_xp.scattergunner": old_max,
		"mastery_xp.desert_reaper": old_max}))
	check(maxed != null and maxed.economy.coins == 3000000000 and maxed.economy.coins_earned == 3000000000
		and int(maxed.economy.migration.coins) == 3000000000, "3 x 1,000,000,000 legacy XP = exactly 3,000,000,000 Coins")
	var maxed_points := true
	for character_id in CHARACTERS:
		maxed_points = maxed_points and maxed != null and maxed.economy.points(character_id) == 5000000 \
			and maxed.economy.units(character_id) == 0 \
			and int((maxed.economy.migration.legacy_mastery_xp as Dictionary).get(String(character_id), -1)) == old_max
	check(maxed_points, "each character: exactly 5,000,000 points, the receipt lists its full XP")
	var maxed_copy: ProfileData = _decode(ProfileCodec.encode(maxed)) if maxed != null else null
	check(maxed_copy != null and maxed_copy.equals(maxed), "the maximal migration survives the current-schema round trip unchanged")
	check(maxed_copy != null and maxed_copy.economy.credit_coins(7) == 7 and maxed_copy.economy.coins == 3000000007,
		"a maximal veteran keeps earning after the migration")
	var over := _decode(_v1_text({"mastery_xp.gunslinger": old_max + 1, "mastery_xp.scattergunner": 5}))
	check(over != null and over.economy.coins == 5 and not (over.economy.migration.legacy_mastery_xp as Dictionary).has("gunslinger"),
		"an out-of-bound legacy counter is rejected by schema-1 validation (unchanged) and never converted")
	# FULL OLD UNLOCK MAP: 256 unknown unlock ids (the generic MAX_RECORDS)
	# plus level-5 XP and boss evidence for ALL three characters. Every due
	# right (6 Ultimates) survives through the receipt; no unknown id is
	# dropped; the file is valid (never quarantined).
	var crowded_unlocks := {}
	for index in range(ProfileData.MAX_RECORDS):
		crowded_unlocks["future.unlock_%03d" % index] = index + 1
	var crowded_text := _v1_text({"mastery_xp.gunslinger": 3000, "mastery_xp.scattergunner": 3000,
		"mastery_xp.desert_reaper": 3000}, {"boss_victory_characters": ["desert_reaper", "gunslinger", "scattergunner"]},
		crowded_unlocks)
	var crowded_decoded := ProfileCodec.decode(crowded_text, local)
	var full_map: ProfileData = crowded_decoded.profile
	check(int(crowded_decoded.status) == ProfileCodec.Status.OK and int(crowded_decoded.rejected) == 0 and full_map != null,
		"a valid old profile with a full unlock map decodes OK (nothing rejected)")
	if full_map == null:
		return
	check(full_map.unlocks.size() == ProfileData.MAX_RECORDS and full_map.unlocks == crowded_unlocks,
		"all 256 unknown unlock ids are preserved, none dropped to make room")
	check(full_map.economy.coins == 9000 and full_map.economy.points(&"gunslinger") == 15 and full_map.counters.is_empty(),
		"the XP is still converted (9000 Coins, 15 points each) and retired")
	var all_rights := true
	for ultimate_id in Catalog.ids():
		all_rights = all_rights and Rules.is_unlocked(full_map, ultimate_id) and Rules.is_owned(full_map, ultimate_id)
	check(all_rights and Catalog.ids().size() == 6, "all 6 due rights are unlocked (incl. Gravity Core, Dragon Breath, Last Harvest)")
	var receipt_rights := full_map.economy.migrated_ultimates()
	check(receipt_rights.size() == 6 and String(receipt_rights.get("ultimate.gravity_core", "")) == Economy.PROVENANCE_LEGACY_LEVEL
		and String(receipt_rights.get("ultimate.dragon_breath", "")) == Economy.PROVENANCE_LEGACY_LEVEL
		and String(receipt_rights.get("ultimate.last_harvest", "")) == Economy.PROVENANCE_LEGACY_LEVEL
		and String(receipt_rights.get("ultimate.sun_lance", "")) == Economy.PROVENANCE_BOSS,
		"the receipt describes every right with its provenance even at storage capacity")
	check(Rules.evaluate(full_map).is_empty() and full_map.unlocks.size() == ProfileData.MAX_RECORDS,
		"evaluate() re-announces nothing and never evicts an unknown id")
	var full_text := ProfileCodec.encode(full_map)
	var full_copy := _decode(full_text)
	var reloaded_rights := full_copy != null
	for ultimate_id in Catalog.ids():
		reloaded_rights = reloaded_rights and Rules.is_unlocked(full_copy, ultimate_id)
	check(full_copy != null and full_copy.equals(full_map) and reloaded_rights,
		"after the current-schema round trip every right and unknown id is still there")
	check(full_text.to_utf8_buffer().size() < ProfileStore.MAX_BYTES, "the crowded profile stays inside the file size bound")
	var without_evidence := _decode(_v1_text({"mastery_xp.gunslinger": 2999}, {}, crowded_unlocks))
	check(without_evidence != null and not Rules.is_unlocked(without_evidence, &"gravity_core")
		and without_evidence.economy.migrated_ultimates().is_empty(), "capacity never invents a right without evidence")


# ------------------------------------------------------------------ store --

func _test_store() -> void:
	var store := MemoryProfileStore.new(local)
	var primary := store.path_of(ProfileStore.Copy.PRIMARY)
	var backup := store.path_of(ProfileStore.Copy.BACKUP)
	var temp := store.path_of(ProfileStore.Copy.TEMP)
	store.files[primary] = _v1_text({"mastery_xp.gunslinger": 3000}, {}, {}, 7)
	var loaded := store.load_profile()
	var profile: ProfileData = loaded.profile
	check(int(loaded.status) == ProfileStore.LoadStatus.LOADED and profile.economy.coins == 3000, "a schema-1 primary loads migrated")
	check(store.writes == 0 and String(store.files[primary]).contains("\"schema_version\": 1"), "loading never writes")
	var reloaded: ProfileData = store.load_profile().profile
	check(reloaded.equals(profile) and reloaded.economy.coins == 3000, "loading again re-derives the same result (no double)")
	profile.revision += 1
	# CHANGED CONTRACT (shared progression): the current writer is ProfileCodec.SCHEMA_VERSION (4).
	check(store.save_profile(profile) == OK
		and int((JSON.parse_string(String(store.files[primary])) as Dictionary).schema_version) == ProfileCodec.SCHEMA_VERSION,
		"the next save writes the current schema (%d) with the migrated economy" % ProfileCodec.SCHEMA_VERSION)
	check(String(store.files.get(backup, "")).contains("\"schema_version\": 1"), "the schema-1 copy is kept as the backup")
	var after: ProfileData = store.load_profile().profile
	check(after.economy.coins == 3000 and after.economy.has_migration() and after.has_unlock(&"ultimate.gravity_core"),
		"the newest (current-schema) copy wins: credited exactly once")
	# Unreadable primary: the schema-1 backup is recovered and migrated once.
	store.files[primary] = "{ truncated"
	var recovered := store.load_profile()
	check(int(recovered.status) == ProfileStore.LoadStatus.RECOVERED and (recovered.profile as ProfileData).economy.coins == 3000,
		"recovering the older schema-1 backup migrates it once (3000, never 6000)")
	# Interrupted promotion: a newer verified temp beside an older primary.
	var newer := after.duplicate_profile()
	newer.revision = after.revision + 5
	newer.economy.credit_coins(50)
	store.files[primary] = ProfileCodec.encode(after)
	store.files[temp] = ProfileCodec.encode(newer)
	var picked := store.load_profile()
	check(int(picked.status) == ProfileStore.LoadStatus.RECOVERED and (picked.profile as ProfileData).economy.coins == 3050,
		"the newest valid copy (temp) wins; nothing is added up across copies")
	store.files.erase(temp)
	# A failed save keeps the old file; a retry pays nothing twice.
	var faulty := FaultyStore.new(local)
	faulty.files[faulty.path_of(ProfileStore.Copy.PRIMARY)] = _v1_text({"mastery_xp.scattergunner": 600}, {}, {}, 2)
	var mem: ProfileData = faulty.load_profile().profile
	faulty.fail_writes = true
	mem.revision += 1
	check(faulty.save_profile(mem) != OK, "an injected write failure fails the save")
	check(String(faulty.files[faulty.path_of(ProfileStore.Copy.PRIMARY)]).contains("\"schema_version\": 1"),
		"the original schema-1 file is untouched after the failure")
	check(faulty.load_profile().profile.economy.coins == 600, "reloading after the failure migrates the same 600 once")
	faulty.fail_writes = false
	mem.revision += 1
	check(faulty.save_profile(mem) == OK and faulty.load_profile().profile.economy.coins == 600,
		"the retried save persists 600 Coins, not 1200")
	faulty.truncate_next_write = true
	mem.revision += 1
	check(faulty.save_profile(mem) != OK and faulty.load_profile().profile.economy.coins == 600,
		"a truncated write never replaces the verified copy")
	# Future schema / foreign owner files are never written.
	var future_store := MemoryProfileStore.new(local)
	future_store.files[future_store.path_of(ProfileStore.Copy.PRIMARY)] = _future_root_text(after, 5)
	future_store.files[future_store.path_of(ProfileStore.Copy.BACKUP)] = _v1_text({"mastery_xp.gunslinger": 50})
	var future_load := future_store.load_profile()
	check(int(future_load.status) == ProfileStore.LoadStatus.FUTURE_SCHEMA, "a newer file makes the profile read-only")
	check(future_store.save_profile(after) != OK and future_store.writes == 0, "a newer file is never overwritten")
	var foreign_store := MemoryProfileStore.new(local)
	foreign_store.files[foreign_store.path_of(ProfileStore.Copy.PRIMARY)] = _v1_text({"mastery_xp.gunslinger": 50}).replace(
		"\"kind\": \"local\"", "\"kind\": \"steam\"")
	check(int(foreign_store.load_profile().status) == ProfileStore.LoadStatus.FOREIGN_OWNER
		and foreign_store.save_profile(after) != OK and foreign_store.writes == 0, "a foreign file is never migrated or written")
	# A NEWER ECONOMY SECTION in ANY copy (primary, temp, backup) is read-only:
	# never quarantined, never rotated, never overwritten. An older valid
	# copy beside it may be shown, but nothing is ever saved.
	var older := after.duplicate_profile()
	older.revision = 3
	var newer_game := after.duplicate_profile()
	newer_game.revision = 40
	var future_text := _future_economy_text(newer_game)
	for copy: ProfileStore.Copy in [ProfileStore.Copy.PRIMARY, ProfileStore.Copy.TEMP, ProfileStore.Copy.BACKUP]:
		var label: String = ProfileStore.Copy.keys()[copy]
		var guarded := MemoryProfileStore.new(local)
		guarded.files[guarded.path_of(copy)] = future_text
		var older_copy := ProfileStore.Copy.BACKUP if copy != ProfileStore.Copy.BACKUP else ProfileStore.Copy.PRIMARY
		guarded.files[guarded.path_of(older_copy)] = ProfileCodec.encode(older)
		var before_files := guarded.files.duplicate()
		var guarded_load := guarded.load_profile()
		check(int(guarded_load.status) == ProfileStore.LoadStatus.FUTURE_SCHEMA
			and (guarded_load.profile as ProfileData).revision == 3,
			"%s: a newer economy section makes the profile read-only (older copy shown)" % label)
		var attempt := (guarded_load.profile as ProfileData).duplicate_profile()
		attempt.revision = 41
		attempt.economy.credit_coins(5)
		check(guarded.save_profile(attempt) != OK and guarded.writes == 0 and guarded.files == before_files
			and String(guarded.files[guarded.path_of(copy)]) == future_text and guarded.quarantined == 0,
			"%s: the newer economy file is never quarantined or overwritten" % label)


# ---------------------------------------------------------------- service --

func _test_service() -> void:
	var store := MemoryProfileStore.new(local)
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = _v1_text({"mastery_xp.gunslinger": 3100,
		"mastery_xp.desert_reaper": 250}, {"boss_victory_characters": ["desert_reaper"]})
	var granted: Array[StringName] = []
	var listener := func(unlock_id: StringName) -> void: granted.append(unlock_id)
	gp.unlock_granted.connect(listener)
	gp.begin_debug_lease({"store": store, "notifications": true})
	var wallet: Dictionary = gp.get_wallet_view(&"gunslinger")
	check(int(wallet.coins) == 3350 and int(wallet.points) == 15, "the schema-1 profile loads migrated (3350 Coins, 15 points)")
	check(int(gp.get_wallet_view(&"desert_reaper").points) == 1, "250 XP of the Reaper: 1 point (+450 units)")
	check(bool(gp.is_ultimate_unlocked(&"gravity_core")) and bool(gp.is_ultimate_unlocked(&"titan_scythe"))
		and not bool(gp.is_ultimate_unlocked(&"last_harvest")), "migrated rights: Gravity Core and Titan Scythe, nothing else")
	await process_frame
	await process_frame
	check(store.writes == 0 and granted.is_empty(), "loading and migrating write nothing and announce nothing")
	var view: Dictionary = gp.get_economy_view()
	check(int(view.coins) == 3350 and (view.characters as Array).size() == 3, "the Progress view lists the wallet and three characters")
	# A live eligible run: settle, save the current schema, receipt.
	var run: ProgressRun = gp.begin_run({"character_id": &"desert_reaper", "mode": &"endless", "eligible": true})
	for token in range(150):
		run.record_kill(&"walker", 10 + token, true)
	run.record_qualified_seconds(12)
	# CHANGED CONTRACT (Coin Rewards): live kills and seconds settle Skill
	# Point units at once but no automatic Coins (the wallet stays 3350).
	check(int(gp.get_wallet_view(&"desert_reaper").coins) == 3350, "live kills and seconds settle at once, without Coins")
	check(int(gp.get_wallet_view(&"desert_reaper").points) == 2 and int(gp.get_profile().economy.units(&"desert_reaper")) == 450 + 120,
		"150 kills add one whole point; the migrated half point is kept")
	run.finish({"victory": false, "kills": 150, "bosses_defeated": 0, "elapsed": 20.0})
	check(int(run.economy_receipt.coins) == 0 and int(gp.get_run_economy(run).points) == 1, "the receipt: +0 Coins, +1 point")
	check(not run.finish({"victory": true}) and int(gp.get_wallet_view(&"desert_reaper").coins) == 3350,
		"a duplicate result is refused and pays nothing")
	await process_frame
	await process_frame
	var primary_text := String(store.files[store.path_of(ProfileStore.Copy.PRIMARY)])
	# CHANGED CONTRACT (shared progression): the current writer is ProfileCodec.SCHEMA_VERSION (4).
	check(store.writes > 0 and int((JSON.parse_string(primary_text) as Dictionary).schema_version) == ProfileCodec.SCHEMA_VERSION
		and primary_text.contains("\"from_schema\": 1"),
		"the result save writes the current schema (%d) with the migration receipt" % ProfileCodec.SCHEMA_VERSION)
	check(not primary_text.contains("mastery_xp.gunslinger"), "no live mastery counter is written")
	# Reload through a new lease on the same store: no re-migration.
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})
	check(int(gp.get_wallet_view(&"gunslinger").coins) == 3350 and int(gp.get_wallet_view(&"gunslinger").points) == 15,
		"a reload restores the same wallet (never re-migrated)")
	# Tainted, stale and late facts earn nothing.
	var gun_units: int = gp.get_profile().economy.units(&"gunslinger")
	var tainted: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "eligible": false, "taint_reason": "debug_fixture"})
	for token in range(50):
		tainted.record_kill(&"walker", 500 + token, true)
	tainted.record_qualified_seconds(600)
	tainted.finish({"victory": true})
	check(int(gp.get_wallet_view(&"gunslinger").coins) == 3350 and int(tainted.economy_receipt.get("coins", 0)) == 0
		and int(gp.get_profile().economy.units(&"gunslinger")) == gun_units, "a tainted (debug) run earns nothing")
	var old_run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "eligible": true})
	var newer_run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "eligible": true})
	check(not old_run.record_kill(&"walker", 900, true) and int(gp.get_profile().economy.units(&"gunslinger")) == gun_units,
		"a replaced (stale) run cannot earn")
	newer_run.record_kill(&"walker", 901, true)
	newer_run.abandon()
	# CHANGED CONTRACT (Coin Rewards): the kill settles its 12 units, no Coin.
	check(int(gp.get_wallet_view(&"gunslinger").coins) == 3350 and int(newer_run.economy_receipt.coins) == 0
		and int(gp.get_profile().economy.units(&"gunslinger")) == gun_units + 12,
		"an abandoned run keeps its settled kill units (no automatic Coin)")
	check(not newer_run.record_kill(&"walker", 902, true) and int(gp.get_profile().economy.units(&"gunslinger")) == gun_units + 12,
		"a late callback after abandonment pays nothing")
	check(not bool(gp.is_ultimate_unlocked(&"last_harvest")) and not bool(gp.is_ultimate_unlocked(&"dragon_breath")),
		"earning never unlocks a second Ultimate in P1")
	gp.end_debug_lease()
	# Read-only (future schema) profile: in-memory only, never written.
	var future_store := MemoryProfileStore.new(local)
	var future_profile := ProfileData.create(local)
	future_store.files[future_store.path_of(ProfileStore.Copy.PRIMARY)] = _future_root_text(future_profile)
	gp.begin_debug_lease({"store": future_store})
	check(bool(gp.is_read_only()), "a future-schema profile is read-only")
	var guarded: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "eligible": true})
	for token in range(10):
		guarded.record_kill(&"walker", 700 + token, true)
	guarded.finish({"victory": false})
	await process_frame
	await process_frame
	check(future_store.writes == 0, "a read-only profile is never written")
	gp.end_debug_lease()
	# A newer ECONOMY SECTION (same root schema) is equally read-only.
	var section_store := MemoryProfileStore.new(local)
	var section_profile := ProfileData.create(local)
	section_profile.economy.credit_coins(77)
	var section_text := _future_economy_text(section_profile)
	section_store.files[section_store.path_of(ProfileStore.Copy.PRIMARY)] = section_text
	gp.begin_debug_lease({"store": section_store})
	check(bool(gp.is_read_only()) and int(gp.get_wallet_view(&"gunslinger").coins) == 0,
		"a newer economy section is read-only and never interpreted")
	var section_run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "eligible": true})
	for token in range(10):
		section_run.record_kill(&"walker", 800 + token, true)
	section_run.finish({"victory": false})
	await process_frame
	await process_frame
	check(section_store.writes == 0 and String(section_store.files[section_store.path_of(ProfileStore.Copy.PRIMARY)]) == section_text,
		"the newer economy file is never replaced by a run")
	gp.end_debug_lease()
	gp.unlock_granted.disconnect(listener)
	check(int(gp.get_wallet_view(&"gunslinger").coins) == 0, "ending the leases restores the previous (empty) profile")
