extends SceneTree

# ---------------------------------------------------------------------------
# SHARED PROGRESSION (docs/ARCHITECTURE.md "Shared progression"): pure catalog,
# rules, profile section, codec, one-time migration, store and service
# contracts plus the frozen run-build / RunState / InsightState / chest
# ledger seams, without gameplay scenes. Headless; import the project in the
# editor first.
#
#   catalog    five stable run-effect ids, costs 4/8, 6, 3/5/7, 4 (37) and
#              Passive Slots 6/10 (16; 53 for the five), plus the appended
#              Thunder Totem passive node (8; 61 purchasable in total,
#              nothing planned, no run effect), totals 1/2/3 Cures, 0/1 packed Cure,
#              Insight 0..3, 0/3 rerolls, 1/2/3 passive slots; character trees
#              still 32 each; EN/DE/PL carry every source message
#   purchase   one owner for all three characters, mixed payers per rank,
#              exact paid ledger with payer; refusals (unknown / malformed /
#              foreign / planned / maxed / insufficient / over-max) change
#              NOTHING (byte-identical encode); Coins, earned totals, units
#              and the per-character trees unchanged
#   respec     separate free full shared respec: refunds go to the ORIGINAL
#              payers from the ledger (not today's price, not the shown
#              character), retained floors stay and refund 0, unknown ids
#              preserved, overflow / unknown payer refused atomically,
#              repeat refused (no minting), per-character respec leaves the
#              shared section alone and vice versa
#   codec      schema 4 round trip, deep copy / equality / emptiness, strict
#              rejections, newer section or root = FUTURE_SCHEMA, owner check
#              first, unknown ids preserved
#   migration  schema 1 / 2 / 3 -> 4: universal rerolls retained, Cistern
#              counter -> pouch rank 1 only, the exact Saint id -> Insight 3,
#              false evidence grants nothing, per-character trees / wallets /
#              receipt / 3 billion Coins / a full 256-id unlock map preserved, deterministic,
#              never re-run on schema 4, fresh schema 4 gets nothing
#   store      schema-3 primary loads migrated without writing, saves 4; a
#              newer shared section in PRIMARY / TEMP / BACKUP is read-only;
#              failed / interrupted saves after a shared purchase or respec
#              recover all-before or all-after; retry never double-charges
#   service    GameProgress gates (read-only, active run), accepted-pending-
#              save, views, frozen capture, the Cistern chest claim (verified
#              clear + identity, once, tainted refused, fixed amounts,
#              telemetry saturation does not block, watermarks untouched)
#   build      SkillTreeBuild shared block sanitization and per-character tree bit-exactness;
#              RunState pouch/packed-Cure binding and snapshot policy;
#              InsightState permanent binding; chest ledger trial claims
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a
# section below its minimum fails as "FAIL: SECTION INCOMPLETE". Summary:
# "SHARED PROGRESSION checks=N failures=M sections=K/8". Exit 1 on any failure
# or incomplete section.
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/shared_progression.gd
# All four persistence leases first; every store is in memory (or the
# failure-injecting in-memory fixture); the real input/locale/audio/progress
# files are compared by SHA-256.
# ---------------------------------------------------------------------------

const SharedCatalog := preload("res://scripts/progression/shared/shared_progression_catalog.gd")
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")
const Shared := preload("res://scripts/progression/profiles/profile_shared_progression.gd")
const SharedMigration := preload("res://scripts/progression/profiles/shared_progression_migration.gd")
const TreeCatalog := preload("res://scripts/progression/skill_trees/skill_tree_catalog.gd")
const TreeRules := preload("res://scripts/progression/skill_trees/skill_tree_rules.gd")
const TreeBuild := preload("res://scripts/progression/skill_trees/skill_tree_build.gd")
const Economy := preload("res://scripts/progression/profiles/profile_economy.gd")
const EconomyRules := preload("res://scripts/economy/meta_economy_rules.gd")
const FaultyStore := preload("res://tests/fixtures/faulty_memory_profile_store.gd")
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"catalog": 50, "purchase": 30, "respec": 20, "codec": 24, "migration": 22, "store": 20,
	"service": 30, "build": 38}
const GUN := &"gunslinger"
const REAPER := &"desert_reaper"
const SCATTER := &"scattergunner"
const CAPACITY := &"shared.cure_capacity"
const START := &"shared.starting_cure"
const INSIGHT := &"shared.insight"
const REROLLS := &"shared.rerolls"
const PASSIVE := &"shared.passive_slots"
const TOTEM := &"shared.thunder_totem"
const READ_ONLY := &"read_only"
const RUN_ACTIVE := &"run_active"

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
	gl.set_locale_now("en")
	begin_section("catalog")
	_test_catalog()
	end_section()
	begin_section("purchase")
	_test_purchase()
	end_section()
	begin_section("respec")
	_test_respec()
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
	_test_service()
	end_section()
	begin_section("build")
	_test_build()
	end_section()
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.2, true, false, true).timeout
	print("SHARED PROGRESSION checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _rich(points_by_character: Dictionary) -> ProfileData:
	# A fresh schema-4 profile whose characters earned whole Skill Points.
	var profile := ProfileData.create(local)
	for key: Variant in points_by_character:
		profile.economy.credit_units(StringName(key), int(points_by_character[key]) * Economy.POINT_UNITS)
	return profile


func _decode(text: String) -> ProfileData:
	var decoded := ProfileCodec.decode(text, local)
	return decoded.profile as ProfileData if int(decoded.status) == ProfileCodec.Status.OK else null


func _status(text: String) -> int:
	return int(ProfileCodec.decode(text, local).status)


func _as_schema(profile: ProfileData, schema: int) -> String:
	# The profile exactly as an OLDER build wrote it (sections it lacked
	# removed, root schema lowered).
	var data: Dictionary = JSON.parse_string(ProfileCodec.encode(profile))
	# Passive loadouts: no pre-5 build wrote the passive loadout section.
	data.erase("passive_loadouts")
	data.erase("shared_progression")
	if schema < 3:
		data.erase("skill_trees")
	if schema < 2:
		data.erase("economy")
	data["schema_version"] = schema
	return JSON.stringify(data, "\t", true) + "\n"


func _patched_shared(profile: ProfileData, damage: String) -> String:
	# The profile's file with its shared section altered by `damage`.
	var data: Dictionary = JSON.parse_string(ProfileCodec.encode(profile))
	var section_data: Dictionary = data["shared_progression"]
	var nodes: Dictionary = section_data["nodes"]
	var retained: Dictionary = section_data["retained"]
	match damage:
		"missing section":
			data.erase("shared_progression")
		"version 0":
			section_data["version"] = 0
		"version string":
			section_data["version"] = "1"
		"ledger not an array":
			nodes[String(CAPACITY)] = {"paid": 4}
		"empty ledger":
			nodes[String(CAPACITY)] = []
		"extra ledger key":
			nodes[String(CAPACITY)] = [{"payer": "gunslinger", "paid": 4, "x": 1}]
		"negative paid":
			nodes[String(CAPACITY)] = [{"payer": "gunslinger", "paid": -4}]
		"fractional paid":
			nodes[String(CAPACITY)] = [{"payer": "gunslinger", "paid": 4.5}]
		"bad payer":
			nodes[String(CAPACITY)] = [{"payer": "Gun Slinger", "paid": 4}]
		"bad provenance":
			retained[String(REROLLS)] = {"rank": 1, "provenance": "gift"}
		"retained rank 0":
			retained[String(REROLLS)] = {"rank": 0, "provenance": "legacy_rerolls"}
		"marker schema 4":
			section_data["migration"] = {"from_schema": 4}
		"marker not an object":
			section_data["migration"] = []
		"future":
			section_data["version"] = Shared.VERSION + 1
			section_data["future_loadout"] = ["passive.sand_veil"]
	return JSON.stringify(data, "\t", true) + "\n"


func _plant_false_evidence(profile: ProfileData, label: String) -> void:
	match label:
		"generic optional boss counter":
			profile.add_counter(&"optional_boss_victories", 4)
		"unknown optional boss id":
			profile.add_to_set(&"optional_bosses_defeated", &"thirsting_saint_echo")
		"boss totals and time":
			profile.add_counter(&"bosses_defeated", 40)
			profile.raise_best(&"endless_best_seconds", 5000)
		"Forgotten Shelter counters":
			profile.add_counter(&"forgotten_shelter_completed", 3)
		"Saint id in another set":
			profile.add_to_set(&"boss_victory_characters", &"thirsting_saint")


func _v1_text(counters: Dictionary, sets: Dictionary = {}, unlocks: Dictionary = {}) -> String:
	var sequence := 0
	for key: Variant in unlocks:
		sequence = maxi(sequence, int(unlocks[key]))
	return JSON.stringify({"format": ProfileCodec.FORMAT, "schema_version": 1, "profile_id": "local",
		"owner": {"kind": "local", "account": ""}, "revision": 4, "grant_sequence": sequence,
		"counters": counters, "bests": {}, "sets": sets, "achievements": {}, "unlocks": unlocks}, "\t", true)


func _consistent(profile: ProfileData, character_id: StringName, earned: int) -> bool:
	# All-before or all-after: spendable + per-character tree ledger + shared ledger of
	# this payer == what the character earned.
	return profile != null and profile.economy.points(character_id) + TreeRules.spent_points(profile, character_id) \
		+ SharedRules.spent_by(profile, character_id) == earned


func _wallet_facts(profile: ProfileData) -> Array:
	var facts: Array = [profile.economy.coins, profile.economy.coins_earned, profile.economy.coin_seconds]
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		facts.append([profile.economy.points_earned(character_id), profile.economy.units(character_id)])
	return facts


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
	# CHANGED CONTRACT (Thunder Totem): the five earlier ids keep their exact
	# order; the shared passive node is appended sixth.
	check(Contract.has_prefix(SharedCatalog.node_ids(), [CAPACITY, START, INSIGHT, REROLLS, PASSIVE]),
		"the five earlier stable shared node ids keep their order")
	check(SharedCatalog.node_ids() == Contract.SHARED_NODES and SharedCatalog.node_ids().size() == Contract.SHARED_NODE_COUNT
		and SharedCatalog.node_ids()[5] == TOTEM, "six stable shared node ids in order (Thunder Totem appended)")
	var expected := {
		CAPACITY: [[4, 8], [1, 2, 3], false],
		START: [[6], [0, 1], false],
		INSIGHT: [[3, 5, 7], [0, 1, 2, 3], false],
		REROLLS: [[4], [0, 3], false],
		# CHANGED CONTRACT (passive loadouts): Passive Slots is purchasable now.
		PASSIVE: [[6, 10], [1, 2, 3], false],
		TOTEM: [[8], [0, 1], false],
	}
	for id: StringName in expected:
		var entry := SharedCatalog.node(id)
		var data: Array = expected[id]
		check(Array(entry.costs) == data[0], "%s: incremental costs %s" % [id, str(data[0])])
		check(Array(entry.values) == data[1], "%s: TOTAL values per rank %s" % [id, str(data[1])])
		check(bool(entry.future) == bool(data[2]), "%s: planned flag %s" % [id, str(data[2])])
		check(int(entry.max_rank) == (data[0] as Array).size(), "%s: max rank %d" % [id, (data[0] as Array).size()])
	check(SharedCatalog.total_cost(SharedCatalog.node(CAPACITY)) == 12 and SharedCatalog.total_cost(SharedCatalog.node(START)) == 6
		and SharedCatalog.total_cost(SharedCatalog.node(INSIGHT)) == 15 and SharedCatalog.total_cost(SharedCatalog.node(REROLLS)) == 4,
		"useful node totals 12 + 6 + 15 + 4")
	check(SharedCatalog.total_cost(SharedCatalog.node(PASSIVE)) == 16, "Passive Slots II + III cost 6 + 10")
	var run_nodes := 0
	for id: StringName in [CAPACITY, START, INSIGHT, REROLLS, PASSIVE]:
		run_nodes += SharedCatalog.total_cost(SharedCatalog.node(id))
		check(not SharedCatalog.is_passive_node(SharedCatalog.node(id)) and SharedCatalog.passive_of(id) == &"",
			"%s stays a run-effect node (sells no passive)" % id)
	check(run_nodes == Contract.SHARED_RUN_NODES_COST and run_nodes == 53,
		"the five run-effect nodes still cost 37 + the 16 Passive Slot points (53)")
	check(SharedCatalog.total_cost(SharedCatalog.node(TOTEM)) == Contract.TOTEM_COST
		and SharedCatalog.is_passive_node(SharedCatalog.node(TOTEM)) and SharedCatalog.passive_of(TOTEM) == &"thunder_totem"
		and StringName(SharedCatalog.node(TOTEM).requires) == &"" and StringName(SharedCatalog.node(TOTEM).branch) == &"equipment",
		"Thunder Totem: one 8 SP rank, a passive node in Equipment, no prerequisite")
	# CHANGED CONTRACT (Thunder Totem): 53 + 8 = 61 purchasable; still nothing planned.
	check(SharedCatalog.purchasable_cost() == Contract.SHARED_PURCHASABLE_COST and SharedCatalog.purchasable_cost() == 61
		and SharedCatalog.planned_cost() == 0, "53 + the 8 Thunder Totem points are purchasable (61); nothing is planned")
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		check(TreeCatalog.tree_cost(character_id) == 32, "%s: the 2a tree still costs 32" % character_id)
	# effect_text() returns the line's neutral key; its English comes from en.po.
	check(SharedCatalog.effect_text(SharedCatalog.node(INSIGHT), 3) == "shared.insight_3_also_see_veiled"
		and _en(SharedCatalog.effect_text(SharedCatalog.node(INSIGHT), 3)) == "Insight 3: also see veiled encounters"
		and SharedCatalog.effect_text(SharedCatalog.node(INSIGHT), 9) == "shared.insight_3_also_see_veiled",
		"effect text clamps to the maximum rank")
	check(SharedCatalog.value_at(SharedCatalog.node(CAPACITY), 0) == 1 and SharedCatalog.value_at(SharedCatalog.node(CAPACITY), 2) == 3,
		"base pouch 1, rank 2 carries 3")
	check(SharedCatalog.node(&"gunslinger.weapon_damage").is_empty() and SharedCatalog.node(&"").is_empty(),
		"a character node or an empty id is not a shared node")
	# Every source message is a neutral key of en.po that DE / PL carry in the
	# same context with the English placeholders (labels show the English).
	var catalogs := _po_catalogs()
	for message in SharedCatalog.source_messages():
		var present := true
		for language: String in catalogs:
			present = present and _po_key(catalogs, language, message)
		check(present, "EN/DE/PL have \"%s\"" % LocText.source(message).left(40))


# --------------------------------------------------------------- purchase --

func _test_purchase() -> void:
	var profile := _rich({GUN: 20, REAPER: 20, SCATTER: 20})
	var effects := SharedRules.effects(profile)
	check(int(effects[&"cure_capacity"]) == 1 and int(effects[&"starting_cures"]) == 0 and int(effects[&"insight_rank"]) == 0
		and int(effects[&"rerolls_per_run"]) == 0 and int(effects[&"passive_slots"]) == 1,
		"a fresh profile: pouch 1, no packed Cure, Insight 0, rerolls locked, 1 passive slot")
	var facts := _wallet_facts(profile)
	var trees_before := profile.skill_trees.to_dict()
	var bought := SharedRules.purchase(profile, GUN, CAPACITY)
	check(bool(bought.ok) and int(bought.cost) == 4 and int(bought.rank) == 1 and profile.economy.points(GUN) == 16,
		"Gunslinger buys Cure Pouch rank 1 for 4 of ITS points")
	var second := SharedRules.purchase(profile, REAPER, CAPACITY)
	check(bool(second.ok) and int(second.cost) == 8 and int(second.rank) == 2 and profile.economy.points(REAPER) == 12,
		"the Desert Reaper buys rank 2 of the SAME node for 8")
	check(profile.shared_progression.ledger(CAPACITY) == [{"payer": "gunslinger", "paid": 4}, {"payer": "desert_reaper", "paid": 8}],
		"the ledger records each rank's payer and actual cost")
	check(profile.economy.points(SCATTER) == 20, "the third character paid nothing (owned once, never charged thrice)")
	var text := ProfileCodec.encode(profile)
	check(SharedRules.purchase(profile, SCATTER, CAPACITY).reason == SharedRules.REASON_MAXED
		and ProfileCodec.encode(profile) == text, "a maxed node is refused byte-identically")
	for payer: StringName in [SCATTER, GUN, REAPER]:
		var result := SharedRules.purchase(profile, payer, INSIGHT)
		check(bool(result.ok), "%s buys one Insight rank" % payer)
	check(SharedRules.insight_rank(profile) == 3 and profile.economy.points(SCATTER) == 17 and profile.economy.points(GUN) == 11
		and profile.economy.points(REAPER) == 5, "Insight 1/2/3 cost 3 / 5 / 7 to three different payers")
	check(bool(SharedRules.purchase(profile, GUN, REROLLS).ok) and SharedRules.rerolls_per_run(profile) == 3
		and profile.economy.points(GUN) == 7, "Level-up Rerolls for 4: three rerolls per run")
	check(bool(SharedRules.purchase(profile, SCATTER, START).ok) and SharedRules.starting_cures(profile) == 1
		and profile.economy.points(SCATTER) == 11, "Packed Cure for 6, independent of the pouch")
	check(SharedRules.spent_total(profile) == 37, "all four useful nodes: 37 points spent in total")
	check(SharedRules.spent_by(profile, GUN) == 4 + 5 + 4 and SharedRules.spent_by(profile, REAPER) == 8 + 7
		and SharedRules.spent_by(profile, SCATTER) == 3 + 6, "spent per payer follows the ledger")
	check(_wallet_facts(profile) == facts, "Coins, Coin remainder, lifetime earned points and units never change")
	check(profile.skill_trees.to_dict() == trees_before, "the per-character trees are untouched by shared purchases")
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		check(_consistent(profile, character_id, 20), "%s: points + ledgers == earned" % character_id)
	# Refusals, each byte-identical.
	text = ProfileCodec.encode(profile)
	var refusals := [
		[&"shared.nope", GUN, SharedRules.REASON_UNKNOWN_NODE, "an unknown shared id"],
		[&"gunslinger.weapon_damage", GUN, SharedRules.REASON_UNKNOWN_NODE, "a per-character node id"],
		[&"", GUN, SharedRules.REASON_UNKNOWN_NODE, "an empty id"],
		[INSIGHT, &"ghost", SharedRules.REASON_UNKNOWN_CHARACTER, "an unknown payer"],
		[INSIGHT, &"", SharedRules.REASON_UNKNOWN_CHARACTER, "an empty payer"],
		[REROLLS, REAPER, SharedRules.REASON_MAXED, "an owned one-rank node"],
	]
	for refusal: Array in refusals:
		var result := SharedRules.purchase(profile, StringName(refusal[1]), StringName(refusal[0]))
		check(not bool(result.ok) and StringName(result.reason) == StringName(refusal[2]) and ProfileCodec.encode(profile) == text,
			"refused with %s, nothing changed: %s" % [refusal[2], refusal[3]])
	# CHANGED CONTRACT (passive loadouts): Passive Slots II (6) then III (10);
	# III needs II (the previous rank of the same node); different payers.
	var slots := _rich({GUN: 6, REAPER: 10})
	check(SharedRules.passive_slot_capacity(slots) == 1, "one free passive slot before any purchase")
	var slot_two := SharedRules.purchase(slots, GUN, PASSIVE)
	check(bool(slot_two.ok) and int(slot_two.cost) == 6 and int(slot_two.rank) == 1
		and SharedRules.passive_slot_capacity(slots) == 2 and slots.economy.points(GUN) == 0,
		"Passive Slots II costs 6 and opens slot 2")
	var slot_three := SharedRules.purchase(slots, REAPER, PASSIVE)
	check(bool(slot_three.ok) and int(slot_three.cost) == 10 and SharedRules.passive_slot_capacity(slots) == 3
		and slots.economy.points(REAPER) == 0, "Passive Slots III costs 10 (another payer) and opens slot 3")
	check(SharedRules.purchase(slots, GUN, PASSIVE).reason == SharedRules.REASON_MAXED, "a fourth slot does not exist")
	var only_three := _rich({GUN: 10})
	check(SharedRules.check_purchase(only_three, GUN, PASSIVE) == SharedRules.OK_REASON
		and int(SharedRules.purchase(only_three, GUN, PASSIVE).cost) == 6,
		"10 points never skip rank II: the first purchase is always rank II for 6")
	var poor := _rich({GUN: 3})
	var poor_text := ProfileCodec.encode(poor)
	check(SharedRules.purchase(poor, GUN, CAPACITY).reason == SharedRules.REASON_INSUFFICIENT and ProfileCodec.encode(poor) == poor_text,
		"3 points cannot buy a 4-point rank; nothing changed")
	check(SharedRules.purchase(poor, REAPER, INSIGHT).reason == SharedRules.REASON_INSUFFICIENT,
		"a character without a wallet entry cannot pay")
	# A crafted stored rank above the maximum (retained floor 5 on a one-rank
	# node) is clamped to maxed, never a phantom rank 6.
	var crafted := _rich({GUN: 10})
	crafted.shared_progression.retained[String(REROLLS)] = {"rank": 5, "provenance": Shared.RETAINED_LEGACY_REROLLS}
	check(SharedRules.rank_of(crafted, REROLLS) == 1 and SharedRules.purchase(crafted, GUN, REROLLS).reason == SharedRules.REASON_MAXED,
		"an over-max stored rank is clamped and refused")
	# A full ledger bound refuses with invalid_state (bounded map).
	var bounded := _rich({GUN: 20})
	for index in range(Shared.MAX_NODES):
		bounded.shared_progression.nodes["future.node_%d" % index] = [{"payer": "gunslinger", "paid": 0}]
	var bounded_text := ProfileCodec.encode(bounded)
	check(SharedRules.purchase(bounded, GUN, CAPACITY).reason == SharedRules.REASON_INVALID_STATE
		and ProfileCodec.encode(bounded) == bounded_text, "a full node map refuses without a debit")
	# The per-character trees keep working beside the shared section.
	var tree := TreeRules.purchase(profile, GUN, &"gunslinger.weapon_damage")
	check(bool(tree.ok) and SharedRules.spent_by(profile, GUN) == 13 and profile.shared_progression.paid_ranks(CAPACITY) == 2,
		"a 2a purchase is unaffected and leaves the shared ledger alone")


# ----------------------------------------------------------------- respec --

func _test_respec() -> void:
	var profile := _rich({GUN: 20, REAPER: 20, SCATTER: 20})
	SharedRules.purchase(profile, GUN, CAPACITY)
	SharedRules.purchase(profile, REAPER, CAPACITY)
	SharedRules.purchase(profile, SCATTER, INSIGHT)
	SharedRules.purchase(profile, GUN, INSIGHT)
	SharedRules.purchase(profile, REAPER, REROLLS)
	TreeRules.purchase(profile, GUN, &"gunslinger.weapon_damage")
	var facts := _wallet_facts(profile)
	var trees_before := profile.skill_trees.to_dict()
	var preview := SharedRules.respec_preview(profile)
	check(bool(preview.ok) and int(preview.total) == 4 + 8 + 3 + 5 + 4, "the preview totals the actual ledger (24)")
	check(preview.refunds == {"gunslinger": 9, "desert_reaper": 12, "scattergunner": 3},
		"refunds per ORIGINAL payer: Gunslinger 4+5, Reaper 8+4, Scattergunner 3")
	var result := SharedRules.respec(profile)
	check(bool(result.ok) and profile.economy.points(GUN) == 20 - 1 and profile.economy.points(REAPER) == 20
		and profile.economy.points(SCATTER) == 20, "every payer gets exactly its own points back (Gunslinger keeps its 2a rank)")
	check(SharedRules.rank_of(profile, CAPACITY) == 0 and SharedRules.rank_of(profile, INSIGHT) == 0
		and SharedRules.rank_of(profile, REROLLS) == 0 and profile.shared_progression.nodes.is_empty(), "every paid shared rank is removed")
	check(_wallet_facts(profile) == facts, "Coins, lifetime earned points and units are untouched by the respec")
	check(profile.skill_trees.to_dict() == trees_before and TreeRules.spent_points(profile, GUN) == 1,
		"the per-character tree (and its 2a rank) is untouched")
	var text := ProfileCodec.encode(profile)
	check(SharedRules.respec(profile).reason == SharedRules.REASON_NOTHING_TO_RESET and ProfileCodec.encode(profile) == text,
		"a repeated respec is refused: nothing can be minted")
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		check(_consistent(profile, character_id, 20), "%s: points + ledgers == earned after the respec" % character_id)
	# Retained floors stay and refund nothing; paid ranks above them go.
	var old := _rich({REAPER: 20})
	old.shared_progression.set_retained(CAPACITY, 1, Shared.RETAINED_CISTERN_CLEAR)
	old.shared_progression.set_retained(INSIGHT, 3, Shared.RETAINED_SAINT_INSIGHT)
	old.shared_progression.set_retained(REROLLS, 1, Shared.RETAINED_LEGACY_REROLLS)
	check(SharedRules.purchase(old, REAPER, INSIGHT).reason == SharedRules.REASON_MAXED
		and SharedRules.purchase(old, REAPER, REROLLS).reason == SharedRules.REASON_MAXED,
		"retained Insight 3 and retained rerolls cannot be bought again")
	var above := SharedRules.purchase(old, REAPER, CAPACITY)
	check(bool(above.ok) and int(above.rank) == 2 and int(above.cost) == 8 and SharedRules.cure_capacity(old) == 3,
		"rank 2 above a retained rank 1 costs 8 (the rank-2 price) and carries 3")
	var old_preview := SharedRules.respec_preview(old)
	check(bool(old_preview.ok) and old_preview.refunds == {"desert_reaper": 8} and (old_preview.kept as Array).size() == 3,
		"the preview refunds only the paid rank and lists the three kept floors")
	SharedRules.respec(old)
	check(old.economy.points(REAPER) == 20 and SharedRules.rank_of(old, CAPACITY) == 1 and SharedRules.rank_of(old, INSIGHT) == 3
		and SharedRules.rank_of(old, REROLLS) == 1, "floors stay owned after the respec; the paid rank refunded 8")
	check(SharedRules.respec(old).reason == SharedRules.REASON_NOTHING_TO_RESET, "floors alone are nothing to reset")
	# The ledger wins over today's price; unknown ids are preserved.
	var priced := _rich({GUN: 10})
	priced.economy.spend_points(GUN, 2)
	priced.shared_progression.append_rank(INSIGHT, GUN, 2)
	priced.shared_progression.nodes["shared.future_relic"] = [{"payer": "gunslinger", "paid": 0}]
	var priced_result := SharedRules.respec(priced)
	check(bool(priced_result.ok) and priced.economy.points(GUN) == 10 and int(priced_result.total) == 2,
		"a rank paid 2 refunds 2, never today's price of 3")
	check(priced.shared_progression.nodes.has("shared.future_relic") and priced.shared_progression.nodes.size() == 1,
		"an unknown (future) node id is preserved and never refunded")
	# Atomic overflow refusals.
	var overflow := _rich({GUN: 20, REAPER: 20})
	SharedRules.purchase(overflow, REAPER, CAPACITY)
	overflow.shared_progression.append_rank(INSIGHT, GUN, 50)
	var overflow_text := ProfileCodec.encode(overflow)
	var refused := SharedRules.respec(overflow)
	check(not bool(refused.ok) and StringName(refused.reason) == SharedRules.REASON_REFUND_OVERFLOW
		and ProfileCodec.encode(overflow) == overflow_text,
		"a refund beyond a payer's earned points refuses the WHOLE respec (the valid Reaper refund included)")
	var ghost := _rich({GUN: 20})
	SharedRules.purchase(ghost, GUN, CAPACITY)
	ghost.shared_progression.append_rank(INSIGHT, &"ghost_payer", 3)
	var ghost_text := ProfileCodec.encode(ghost)
	check(SharedRules.respec(ghost).reason == SharedRules.REASON_REFUND_OVERFLOW and ProfileCodec.encode(ghost) == ghost_text,
		"an unknown payer (no wallet) refuses the whole respec unchanged")
	# Separation of the two respecs.
	var both := _rich({GUN: 20})
	SharedRules.purchase(both, GUN, CAPACITY)
	TreeRules.purchase(both, GUN, &"gunslinger.walk_speed")
	var shared_before := both.shared_progression.to_dict()
	check(bool(TreeRules.respec(both, GUN).ok) and both.shared_progression.to_dict() == shared_before,
		"the per-character respec leaves the shared section alone")
	check(TreeRules.respec_preview(both, GUN).reason == TreeRules.REASON_NOTHING_TO_RESET
		and bool(SharedRules.respec(both).ok) and both.economy.points(GUN) == 20, "the shared respec is a separate action")


# ------------------------------------------------------------------ codec --

func _test_codec() -> void:
	var profile := _rich({GUN: 20, REAPER: 20})
	SharedRules.purchase(profile, GUN, CAPACITY)
	SharedRules.purchase(profile, REAPER, INSIGHT)
	profile.shared_progression.set_retained(REROLLS, 1, Shared.RETAINED_LEGACY_REROLLS)
	profile.shared_progression.nodes["shared.future_relic"] = [{"payer": "future_hero", "paid": 7}]
	profile.shared_progression.retained["shared.future_floor"] = {"rank": 2, "provenance": Shared.RETAINED_CISTERN_CLEAR}
	var text := ProfileCodec.encode(profile)
	var parsed: Dictionary = JSON.parse_string(text)
	# CHANGED CONTRACT (passive loadouts): the current writer is schema 5 (passive
	# loadouts); the shared section itself is unchanged.
	check(int(parsed.schema_version) == ProfileCodec.SCHEMA_VERSION and ProfileCodec.SCHEMA_VERSION == 5
		and parsed.shared_progression is Dictionary and int(parsed.shared_progression.version) == Shared.VERSION,
		"schema 5 with the unchanged versioned shared section")
	check(int(parsed.economy.version) == Economy.VERSION and int(parsed.skill_trees.version) == 1,
		"the economy and skill tree section versions are unchanged")
	var copy := _decode(text)
	check(copy != null and copy.equals(profile) and ProfileCodec.encode(copy) == text, "a schema-4 round trip is exact")
	check(copy != null and copy.shared_progression.nodes.has("shared.future_relic")
		and copy.shared_progression.retained.has("shared.future_floor"), "unknown shared ids survive the round trip")
	# Deep copy / equality / emptiness.
	var dup := profile.duplicate_profile()
	check(dup.equals(profile), "a duplicate equals the original")
	dup.shared_progression.append_rank(INSIGHT, GUN, 5)
	(dup.shared_progression.nodes[String(CAPACITY)] as Array)[0]["paid"] = 99
	check(not dup.equals(profile) and profile.shared_progression.paid_total(CAPACITY) == 4
		and profile.shared_progression.paid_ranks(INSIGHT) == 1, "the duplicate is DEEP: editing it never reaches the original")
	check(Shared.new().is_empty() and ProfileData.create(local).is_empty_progress(), "a fresh section / profile is empty")
	var marked := Shared.new()
	marked.migration = {"from_schema": 3}
	check(not marked.is_empty(), "a migration marker alone is not empty (an imported profile)")
	check(not Shared.new().equals(marked) and marked.equals(marked.duplicate_section()), "equality compares every field")
	# Strict rejection: each damaged section makes the file INVALID.
	for label: String in ["missing section", "version 0", "version string", "ledger not an array", "empty ledger",
			"extra ledger key", "negative paid", "fractional paid", "bad payer", "bad provenance", "retained rank 0",
			"marker schema 4", "marker not an object"]:
		check(_status(_patched_shared(profile, label)) == ProfileCodec.Status.INVALID,
			"a malformed shared section is INVALID (%s)" % label)
	var future := _patched_shared(profile, "future")
	check(_status(future) == ProfileCodec.Status.FUTURE_SCHEMA, "a NEWER shared section is FUTURE_SCHEMA (read-only)")
	var foreign := future.replace("\"account\": \"\"", "\"account\": \"someone_else\"").replace("\"kind\": \"local\"", "\"kind\": \"steam\"")
	check(_status(foreign) == ProfileCodec.Status.FOREIGN_OWNER, "the owner check comes before the future-section verdict")
	var root_future := text.replace("\"schema_version\": %d" % ProfileCodec.SCHEMA_VERSION,
		"\"schema_version\": %d" % (ProfileCodec.SCHEMA_VERSION + 1))
	check(_status(root_future) == ProfileCodec.Status.FUTURE_SCHEMA, "a newer root schema is FUTURE_SCHEMA")


# -------------------------------------------------------------- migration --

func _test_migration() -> void:
	# Schema 3, otherwise empty: the universal rerolls are retained for free.
	var empty := ProfileData.create(local)
	var migrated := _decode(_as_schema(empty, 3))
	check(migrated != null and SharedRules.rank_of(migrated, REROLLS) == 1
		and migrated.shared_progression.retained_provenance(REROLLS) == Shared.RETAINED_LEGACY_REROLLS,
		"an empty pre-4 profile keeps the universal three rerolls as a FREE retained right")
	check(migrated != null and migrated.shared_progression.migration == {"from_schema": 3}
		and migrated.shared_progression.nodes.is_empty() and SharedRules.cure_capacity(migrated) == 1
		and SharedRules.insight_rank(migrated) == 0 and SharedRules.starting_cures(migrated) == 0,
		"nothing else without evidence; the marker records schema 3; no paid rank is invented")
	check(migrated != null and SharedRules.respec_preview(migrated).reason == SharedRules.REASON_NOTHING_TO_RESET,
		"a retained right is never refundable")
	# The Cistern counter.
	for count in [1, 5]:
		var cleared := ProfileData.create(local)
		cleared.add_counter(&"cistern_trials_cleared", count)
		var result := _decode(_as_schema(cleared, 3))
		check(result != null and SharedRules.rank_of(result, CAPACITY) == 1 and SharedRules.cure_capacity(result) == 2
			and result.shared_progression.retained_provenance(CAPACITY) == Shared.RETAINED_CISTERN_CLEAR
			and SharedRules.starting_cures(result) == 0,
			"%d recorded Cistern clear(s): pouch rank 1 (2 Cures) only, never rank 2 or a packed Cure" % count)
	# The exact Saint id.
	var saint := ProfileData.create(local)
	saint.add_to_set(&"optional_bosses_defeated", &"thirsting_saint")
	var saint_result := _decode(_as_schema(saint, 3))
	check(saint_result != null and SharedRules.insight_rank(saint_result) == 3
		and saint_result.shared_progression.retained_provenance(INSIGHT) == Shared.RETAINED_SAINT_INSIGHT,
		"the exact historical Thirsting Saint id: free retained Insight 3")
	# Conservative false evidence: never an Insight rank.
	for label: String in ["generic optional boss counter", "unknown optional boss id", "boss totals and time",
			"Forgotten Shelter counters", "Saint id in another set"]:
		var candidate := ProfileData.create(local)
		_plant_false_evidence(candidate, label)
		var decoded := _decode(_as_schema(candidate, 3))
		check(decoded != null and SharedRules.insight_rank(decoded) == 0 and SharedRules.cure_capacity(decoded) == 1,
			"no shared right from %s" % label)
	# Per-character tree data of a schema-3 profile is retained exactly.
	var rich := _rich({GUN: 30, SCATTER: 12})
	TreeRules.purchase(rich, GUN, &"gunslinger.weapon_damage")
	TreeRules.purchase(rich, GUN, &"gunslinger.ultimate.sun_lance")
	rich.skill_trees.retained["ultimate.crossfire"] = "boss_bridge"
	rich.skill_trees.migration = {"from_schema": 2}
	rich.add_counter(&"cistern_trials_cleared", 2)
	var rich_result := _decode(_as_schema(rich, 3))
	check(rich_result != null and rich_result.skill_trees.equals(rich.skill_trees) and rich_result.economy.equals(rich.economy),
		"schema 3: every per-character ledger, retained Ultimate and wallet is retained exactly")
	check(rich_result != null and rich_result.counters == rich.counters and rich_result.unlocks == rich.unlocks,
		"generic counters and unlocks stay byte-equivalent in value")
	# Schema 2: wallets exact, existing Ultimate rights retained, then shared.
	var v2 := _rich({REAPER: 9})
	v2.grant_unlock(&"ultimate.titan_scythe")
	v2.add_to_set(&"optional_bosses_defeated", &"thirsting_saint")
	var v2_result := _decode(_as_schema(v2, 2))
	check(v2_result != null and v2_result.economy.equals(v2.economy) and v2_result.skill_trees.has_retained(&"ultimate.titan_scythe"),
		"schema 2: wallets exact and the recorded Ultimate retained by the 2a snapshot")
	check(v2_result != null and SharedRules.insight_rank(v2_result) == 3 and SharedRules.rank_of(v2_result, REROLLS) == 1
		and v2_result.shared_progression.migration == {"from_schema": 2}, "schema 2: then the shared floors (marker 2)")
	# Schema 1 directly: the exact legacy economy once, 3 billion Coins, a full map.
	var unlocks := {}
	for index in range(ProfileData.MAX_RECORDS):
		unlocks["legacy.unknown_%03d" % index] = index + 1
	var v1_text := _v1_text({"mastery_xp.gunslinger": 1000000000, "mastery_xp.desert_reaper": 1000000000,
		"mastery_xp.scattergunner": 1000000000, "cistern_trials_cleared": 1}, {}, unlocks)
	var v1 := _decode(v1_text)
	check(v1 != null and v1.economy.coins == 3000000000 and v1.economy.points(GUN) == 5000000
		and v1.economy.points(SCATTER) == 5000000, "schema 1: the legacy economy pays 3,000,000,000 Coins and 5,000,000 points each, exactly")
	check(v1 != null and v1.unlocks.size() == ProfileData.MAX_RECORDS and v1.unlocks.has("legacy.unknown_255"),
		"the full 256-id unknown unlock map is preserved")
	check(v1 != null and SharedRules.cure_capacity(v1) == 2 and SharedRules.rank_of(v1, REROLLS) == 1
		and v1.shared_progression.migration == {"from_schema": 1}, "schema 1: then the shared floors (marker 1)")
	var v1_again := _decode(v1_text)
	check(v1 != null and v1_again != null and v1_again.equals(v1) and ProfileCodec.encode(v1_again) == ProfileCodec.encode(v1),
		"decoding the same schema-1 copy again yields the identical profile (no double payout)")
	# Schema 4 is never snapshotted again; a fresh schema 4 gets no gifts.
	var saved := ProfileCodec.encode(v1)
	var reloaded := _decode(saved)
	check(reloaded != null and reloaded.equals(v1) and reloaded.economy.coins == 3000000000,
		"the migrated profile saved as schema 4 decodes identically (no second legacy payout)")
	var fresh := ProfileData.create(local)
	fresh.add_counter(&"cistern_trials_cleared", 3)
	fresh.add_to_set(&"optional_bosses_defeated", &"thirsting_saint")
	var fresh_result := _decode(ProfileCodec.encode(fresh))
	check(fresh_result != null and SharedRules.cure_capacity(fresh_result) == 1 and SharedRules.insight_rank(fresh_result) == 0
		and SharedRules.rerolls_per_run(fresh_result) == 0 and fresh_result.shared_progression.is_empty(),
		"a fresh schema-4 profile gets NOTHING from later Cistern clears or Saint kills (purchase only)")
	var marked := ProfileData.create(local)
	marked.shared_progression.migration = {"from_schema": 3}
	SharedMigration.migrate_to_v4(marked, 2)
	check(marked.shared_progression.retained.is_empty() and marked.shared_progression.migration == {"from_schema": 3},
		"an existing marker is never migrated again")
	check(SharedMigration.SAINT_ID == &"thirsting_saint" and SharedMigration.SAINT_INSIGHT_RANK == 3
		and SharedMigration.CISTERN_CAPACITY_RANK == 1 and SharedMigration.REROLLS_RANK == 1,
		"the recognised history is frozen in constants")
	check(not SharedMigration.recognized(saint).has(START) and not SharedMigration.recognized(saint).has(PASSIVE),
		"old profiles never get a free packed Cure or passive slots")


# ------------------------------------------------------------------ store --

func _test_store() -> void:
	var source := _rich({GUN: 20})
	source.add_counter(&"cistern_trials_cleared", 1)
	source.revision = 7
	var store := MemoryProfileStore.new(local)
	var primary := store.path_of(ProfileStore.Copy.PRIMARY)
	var backup := store.path_of(ProfileStore.Copy.BACKUP)
	store.files[primary] = _as_schema(source, 3)
	var loaded := store.load_profile()
	var profile: ProfileData = loaded.profile
	check(int(loaded.status) == ProfileStore.LoadStatus.LOADED and SharedRules.cure_capacity(profile) == 2,
		"a schema-3 primary loads migrated")
	check(store.writes == 0 and String(store.files[primary]).contains("\"schema_version\": 3"), "loading never writes")
	profile.revision += 1
	check(store.save_profile(profile) == OK and String(store.files[primary]).contains("\"schema_version\": %d" % ProfileCodec.SCHEMA_VERSION)
		and String(store.files.get(backup, "")).contains("\"schema_version\": 3"),
		"the next save writes the current schema (5 since package 3a); schema 3 is the backup")
	check(store.load_profile().profile.equals(profile), "the newest copy wins and equals memory")
	# A newer shared section in any copy is read-only.
	var newer := profile.duplicate_profile()
	newer.revision = 40
	var future_text := _patched_shared(newer, "future")
	for copy: ProfileStore.Copy in [ProfileStore.Copy.PRIMARY, ProfileStore.Copy.TEMP, ProfileStore.Copy.BACKUP]:
		var label: String = ProfileStore.Copy.keys()[copy]
		var guarded := MemoryProfileStore.new(local)
		guarded.files[guarded.path_of(copy)] = future_text
		var older_copy := ProfileStore.Copy.BACKUP if copy != ProfileStore.Copy.BACKUP else ProfileStore.Copy.PRIMARY
		guarded.files[guarded.path_of(older_copy)] = ProfileCodec.encode(profile)
		var before_files := guarded.files.duplicate()
		var guarded_load := guarded.load_profile()
		check(int(guarded_load.status) == ProfileStore.LoadStatus.FUTURE_SCHEMA, "%s: a newer shared section is read-only" % label)
		check(guarded.files == before_files and guarded.writes == 0, "%s: nothing quarantined or overwritten" % label)
	# Failed and interrupted saves after a shared purchase.
	var faulty := FaultyStore.new(local)
	var memory := _rich({GUN: 20})
	check(faulty.save_profile(memory) == OK, "a baseline profile is saved")
	check(bool(SharedRules.purchase(memory, GUN, INSIGHT).ok), "a shared purchase is accepted in memory")
	faulty.fail_writes = true
	memory.revision += 1
	check(faulty.save_profile(memory) != OK, "the write fails")
	var before_copy: ProfileData = faulty.load_profile().profile
	check(SharedRules.rank_of(before_copy, INSIGHT) == 0 and _consistent(before_copy, GUN, 20),
		"disk is ALL-BEFORE: no debit without the rank")
	faulty.fail_writes = false
	faulty.rename_calls = 0
	faulty.fail_rename_call = 2
	memory.revision += 1
	check(faulty.save_profile(memory) != OK and faulty.files.has(faulty.path_of(ProfileStore.Copy.TEMP)),
		"an interrupted promotion leaves the verified temp")
	var recovered: ProfileData = faulty.load_profile().profile
	check(SharedRules.rank_of(recovered, INSIGHT) == 1 and recovered.economy.points(GUN) == 17 and _consistent(recovered, GUN, 20),
		"recovery is ALL-AFTER: rank and debit together")
	faulty.fail_rename_call = -1
	memory.revision += 1
	check(faulty.save_profile(memory) == OK and faulty.load_profile().profile.equals(memory), "the retry promotes the same state once")
	# A shared respec around a failure: never a double refund.
	SharedRules.respec(memory)
	faulty.fail_writes = true
	memory.revision += 1
	check(faulty.save_profile(memory) != OK, "the respec write fails")
	var still: ProfileData = faulty.load_profile().profile
	check(SharedRules.rank_of(still, INSIGHT) == 1 and _consistent(still, GUN, 20), "disk keeps the paid rank (all-before)")
	faulty.fail_writes = false
	memory.revision += 1
	check(faulty.save_profile(memory) == OK and _consistent(faulty.load_profile().profile, GUN, 20)
		and faulty.load_profile().profile.economy.points(GUN) == 20, "the retry refunds exactly once")
	check(SharedRules.respec(memory).reason == SharedRules.REASON_NOTHING_TO_RESET, "a retried respec cannot refund again")


# ---------------------------------------------------------------- service --

func _lease(store: ProfileStore = null) -> void:
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store if store != null else MemoryProfileStore.new(local)})


func _credit(character_id: StringName, points: int) -> void:
	gp.get_profile().economy.credit_units(character_id, points * Economy.POINT_UNITS)


func _test_service() -> void:
	_lease()
	_credit(GUN, 20)
	_credit(REAPER, 20)
	var view: Dictionary = gp.get_shared_view(GUN)
	# CHANGED CONTRACT (Thunder Totem): six nodes, 61 purchasable.
	check(int(view.points) == 20 and (view.nodes as Array).size() == Contract.SHARED_NODE_COUNT
		and StringName(view.block_reason) == &"" and int(view.purchasable_cost) == Contract.SHARED_PURCHASABLE_COST,
		"the shared view: payer points, six nodes, 61 purchasable, open gate")
	var totem_view: Dictionary = (view.nodes as Array)[5]
	check(StringName(totem_view.id) == TOTEM and StringName(totem_view.passive) == &"thunder_totem"
		and StringName(totem_view.state) == SharedRules.STATE_AVAILABLE and int(totem_view.next_cost) == 8,
		"the sixth view is the Thunder Totem passive node (available for 8)")
	check(not (view.effects as Dictionary).has(&"passive") and (view.effects as Dictionary).size() == 5,
		"the view's run effects carry no passive-node key (five run effects)")
	var slots_view: Dictionary = (view.nodes as Array)[4]
	check(StringName(slots_view.id) == PASSIVE and StringName(slots_view.state) == SharedRules.STATE_AVAILABLE
		and not bool(slots_view.future) and int(slots_view.next_cost) == 6,
		"package 3a: Passive Slots is an available node (rank II for 6)")
	var bought: Dictionary = gp.purchase_shared_node(GUN, CAPACITY)
	check(bool(bought.ok) and bool(bought.saved) and int(gp.shared_mutations) >= 1, "an accepted purchase is saved at once")
	var reaper_view: Dictionary = gp.get_shared_view(REAPER)
	check(int((reaper_view.nodes as Array)[0].rank) == 1 and int(reaper_view.points) == 20,
		"the Reaper tab sees the SAME owned rank and pays with its own points")
	check(int((reaper_view.wallets as Dictionary)[GUN]) == 16, "wallets of every payer are shown")
	# CHANGED CONTRACT (passive loadouts): the public purchase sells Passive Slots;
	# a quoted purchase whose quote no longer matches is refused as "stale".
	var slot_quote: Dictionary = gp.get_purchase_quote(&"shared", REAPER, PASSIVE)
	check(bool(slot_quote.ok) and int(slot_quote.target_rank) == 1 and int(slot_quote.cost) == 6
		and int(slot_quote.points_before) == 20 and int(slot_quote.points_after) == 14, "the live quote: rank II for 6, 20 -> 14")
	var slot_buy: Dictionary = gp.purchase_shared_node(REAPER, PASSIVE, int(slot_quote.target_rank), int(slot_quote.cost))
	check(bool(slot_buy.ok) and gp.get_profile().economy.points(REAPER) == 14 and gp.get_profile().economy.points(GUN) == 16,
		"the Reaper pays Passive Slots II; the Gunslinger pays nothing")
	var stale_buy: Dictionary = gp.purchase_shared_node(REAPER, PASSIVE, int(slot_quote.target_rank), int(slot_quote.cost))
	check(not bool(stale_buy.ok) and StringName(stale_buy.reason) == &"stale" and gp.get_profile().economy.points(REAPER) == 14
		and SharedRules.passive_slot_capacity(gp.get_profile()) == 2, "replaying the old quote is stale: no second debit, no rank III")
	# Frozen capture.
	var build := gp.capture_run_build(GUN) as TreeBuild
	check(build.cure_capacity() == 2 and build.rerolls_per_run() == 0, "the capture freezes pouch 2, rerolls locked")
	gp.purchase_shared_node(REAPER, CAPACITY)
	gp.purchase_shared_node(REAPER, REROLLS)
	check(build.cure_capacity() == 2 and build.rerolls_per_run() == 0 and not build.rerolls_allowed(),
		"later purchases never reach an existing capture")
	var later := gp.capture_run_build(SCATTER) as TreeBuild
	check(later.cure_capacity() == 3 and later.rerolls_per_run() == 3, "a new capture sees the new global effects (any character)")
	# Active run gate (playing, paused, any choice, travel, SECURED).
	var run: ProgressRun = gp.begin_run({"character_id": GUN, "mode": &"endless", "starting_map_id": &"desert_dunes",
		"eligible": true})
	var text := ProfileCodec.encode(gp.get_profile())
	var blocked: Dictionary = gp.purchase_shared_node(GUN, INSIGHT)
	var blocked_respec: Dictionary = gp.respec_shared()
	check(StringName(blocked.reason) == RUN_ACTIVE and StringName(blocked_respec.reason) == RUN_ACTIVE
		and ProfileCodec.encode(gp.get_profile()) == text, "purchase and respec are refused during an active run")
	check(StringName(gp.get_shared_view(GUN).block_reason) == RUN_ACTIVE, "the view names the gate")
	# The Cistern chest claim on that run.
	var earned_before: int = gp.get_profile().economy.points_earned(GUN)
	var units_before: int = gp.get_profile().economy.units(GUN)
	var coins_before: int = gp.get_profile().economy.coins
	var early := run.claim_trial_reward(&"cistern_trial", "encounter:cistern_trial_cleared")
	check(not bool(early.ok) and StringName(early.reason) == &"unverified" and gp.get_profile().economy.coins == coins_before,
		"no claim before the verified clear")
	check(run.record_milestone(&"cistern_trial_cleared"), "the verified clear is committed")
	var forged := run.claim_trial_reward(&"cistern_trial", "boss:12345")
	check(not bool(forged.ok) and StringName(forged.reason) == &"unverified", "a foreign chest identity is refused")
	var unknown := run.claim_trial_reward(&"other_trial", "encounter:cistern_trial_cleared")
	check(not bool(unknown.ok) and StringName(unknown.reason) == &"unknown_trial", "an unknown trial is refused")
	check(gp.get_profile().economy.coins == coins_before, "refused claims credit nothing")
	var paid := run.claim_trial_reward(&"cistern_trial", "encounter:cistern_trial_cleared")
	check(bool(paid.ok) and int(paid.coins) == 100 and int(paid.points) == 2, "the genuine claim credits the fixed 100 Coins and 2 points")
	check(gp.get_profile().economy.coins == coins_before + 100 and gp.get_profile().economy.points_earned(GUN) == earned_before + 2
		and gp.get_profile().economy.units(GUN) == units_before, "to the run character; the fractional units are unchanged")
	var receipt: Dictionary = gp.get_run_economy(run)
	check(int(receipt.trial_coins) == 100 and int(receipt.trial_points) == 2 and int(receipt.coins) == 100,
		"the run receipt names the trial share")
	check(int(EconomyRules.receipt(gp._runtime_watermark).kills) == 0 and int(EconomyRules.receipt(gp._runtime_watermark).bosses) == 0,
		"the kill / time / boss watermarks are untouched")
	var replay := run.claim_trial_reward(&"cistern_trial", "encounter:cistern_trial_cleared")
	check(not bool(replay.ok) and StringName(replay.reason) == &"claimed" and gp.get_profile().economy.coins == coins_before + 100,
		"a replay pays nothing")
	run.abandon()
	var after_abandon := run.claim_trial_reward(&"cistern_trial", "encounter:cistern_trial_cleared")
	check(not bool(after_abandon.ok) and StringName(after_abandon.reason) == &"ineligible", "an abandoned run cannot claim")
	check(bool(gp.purchase_shared_node(GUN, INSIGHT).ok), "the gate reopens after the run")
	# Tainted run and telemetry saturation.
	var tainted: ProgressRun = gp.begin_run({"character_id": GUN, "mode": &"endless", "eligible": false,
		"taint_reason": "debug_fixture"})
	tainted.record_milestone(&"cistern_trial_cleared")
	var coins_mid: int = gp.get_profile().economy.coins
	var tainted_claim := tainted.claim_trial_reward(&"cistern_trial", "encounter:cistern_trial_cleared")
	check(not bool(tainted_claim.ok) and gp.get_profile().economy.coins == coins_mid, "a tainted (debug) run never pays")
	tainted.abandon()
	var saturated: ProgressRun = gp.begin_run({"character_id": SCATTER, "mode": &"endless", "eligible": true})
	saturated.record_milestone(&"cistern_trial_cleared")
	var economy: Economy = gp.get_profile().economy
	economy.coins_earned = Economy.MAX_VALUE
	economy.characters["scattergunner"] = {"points": 0, "points_earned": Economy.MAX_VALUE, "units": 0}
	var sat_claim := saturated.claim_trial_reward(&"cistern_trial", "encounter:cistern_trial_cleared")
	check(bool(sat_claim.ok) and gp.get_profile().economy.points(SCATTER) == 2 and gp.get_profile().economy.coins == coins_mid + 100,
		"saturated lifetime telemetry never blocks legitimate new income")
	saturated.abandon()
	# Read-only profile: refused, nothing changed.
	var guarded := MemoryProfileStore.new(local)
	var newer := _rich({GUN: 9})
	guarded.files[guarded.path_of(ProfileStore.Copy.PRIMARY)] = _patched_shared(newer, "future")
	_lease(guarded)
	check(bool(gp.is_read_only()), "a newer shared section opens read-only")
	var ro_buy: Dictionary = gp.purchase_shared_node(GUN, INSIGHT)
	var ro_respec: Dictionary = gp.respec_shared()
	check(StringName(ro_buy.reason) == READ_ONLY and StringName(ro_respec.reason) == READ_ONLY and guarded.writes == 0,
		"purchase and respec are refused on a read-only profile; nothing written")
	# Accepted-pending-save.
	var faulty := FaultyStore.new(local)
	_lease(faulty)
	_credit(GUN, 20)
	faulty.fail_writes = true
	var unsaved: Dictionary = gp.purchase_shared_node(GUN, INSIGHT)
	check(bool(unsaved.ok) and not bool(unsaved.saved) and int(gp.state) == 2 and SharedRules.insight_rank(gp.get_profile()) == 1,
		"a failed save keeps the purchase ACCEPTED in memory (SAVE_FAILED)")
	check(StringName(gp.get_shared_view(GUN).block_reason) == &"" and bool(gp.get_shared_view(GUN).save_failed),
		"the view tells accepted-but-unsaved apart from a refusal")
	faulty.fail_writes = false
	check(bool(gp.flush_now()) and faulty.load_profile().profile.equals(gp.get_profile()), "the retry saves the same state once")
	var respec_result: Dictionary = gp.respec_shared()
	check(bool(respec_result.ok) and bool(respec_result.saved) and gp.get_profile().economy.points(GUN) == 20
		and int((respec_result.refunds as Dictionary).get("gunslinger", 0)) == 3, "the shared respec refunds through the service")
	_lease()


# ------------------------------------------------------------------ build --

func _test_build() -> void:
	var neutral := TreeBuild.new(GUN) as TreeBuild
	check(neutral.is_neutral() and neutral.is_shared_neutral() and neutral.cure_capacity() == 1 and neutral.starting_cures() == 0
		and neutral.insight_rank() == 0 and neutral.rerolls_per_run() == 0 and neutral.passive_slots() == 1,
		"a build without a shared block is neutral (pouch 1, nothing else)")
	var sanitized := [
		[{&"cure_capacity": 9}, "cure_capacity", 3], [{&"cure_capacity": 0}, "cure_capacity", 1],
		[{&"cure_capacity": 1.5}, "cure_capacity", 1], [{&"cure_capacity": "2"}, "cure_capacity", 1],
		[{&"starting_cures": 5}, "starting_cures", 1], [{&"insight_rank": -1}, "insight_rank", 0],
		[{&"insight_rank": 7}, "insight_rank", 3], [{&"rerolls_per_run": 2}, "rerolls_per_run", 0],
		[{&"rerolls_per_run": 3}, "rerolls_per_run", 3], [{&"passive_slots": 7}, "passive_slots", 3],
		[{&"cure_capacity": INF}, "cure_capacity", 1],
	]
	for case: Array in sanitized:
		var build := TreeBuild.new(GUN, 1.0, 1.0, 1.0, {}, case[0]) as TreeBuild
		check(int(build.call(String(case[1]))) == int(case[2]), "shared %s %s -> %d" % [case[1], str(case[0]), int(case[2])])
	# Rerolls are EXACT-match, never clamped: only int 3 or a finite float 3.0
	# unlock; higher, lower, fractional, non-finite or non-numeric values
	# (including bool) fail closed to the locked 0.
	var reroll_cases: Array = [
		[3, 3], [3.0, 3], [0, 0], [1, 0], [2, 0], [4, 0], [99, 0], [-1, 0], [3.5, 0], [4.0, 0], [99.0, 0],
		[-3, 0], [-3.0, 0], [INF, 0], [-INF, 0], [NAN, 0], [true, 0], [false, 0], ["3", 0], [&"3", 0], [null, 0],
		[[3], 0], [{"value": 3}, 0],
	]
	for reroll_case: Array in reroll_cases:
		var raw: Variant = reroll_case[0]
		var expected: int = int(reroll_case[1])
		var reroll_build := TreeBuild.new(GUN, 1.0, 1.0, 1.0, {}, {&"rerolls_per_run": raw}) as TreeBuild
		var frozen_effects: Dictionary = reroll_build.shared_effects()
		check(reroll_build.rerolls_per_run() == expected and reroll_build.rerolls_allowed() == (expected == 3)
			and int(frozen_effects.get(&"rerolls_per_run", -1)) == expected
			and reroll_build.is_shared_neutral() == (expected == 0),
			"shared rerolls_per_run %s (type %d) -> %d (exact 3 only, never clamped)" % [str(raw), typeof(raw), expected])
	# Per-character tree multipliers stay bit-exact with a full shared block.
	var plain := _rich({GUN: 40})
	TreeRules.purchase(plain, GUN, &"gunslinger.weapon_damage")
	TreeRules.purchase(plain, GUN, &"gunslinger.walk_speed")
	var stats_only := TreeRules.build_for(plain, GUN) as TreeBuild
	SharedRules.purchase(plain, GUN, CAPACITY)
	SharedRules.purchase(plain, GUN, INSIGHT)
	var with_shared := TreeRules.build_for(plain, GUN) as TreeBuild
	check(with_shared.damage_multiplier() == stats_only.damage_multiplier() and with_shared.walk_multiplier() == stats_only.walk_multiplier()
		and with_shared.shard_radius_multiplier() == stats_only.shard_radius_multiplier() and with_shared.ranks() == stats_only.ranks(),
		"the 2a damage / walk / radius values are bit-exact beside the shared block")
	check(with_shared.cure_capacity() == 2 and with_shared.insight_rank() == 1 and with_shared.character_id() == GUN,
		"the same capture carries the shared effects")
	var snap := with_shared.snapshot()
	(snap.shared as Dictionary)[&"cure_capacity"] = 3
	check(with_shared.cure_capacity() == 2, "snapshot() hands out a copy")
	# RunState pouch and packed Cure.
	var state := RunState.new()
	check(state.get_capacity() == 1 and state.cures == 0 and not state.is_meta_bound(), "an unbound run: the rules pouch (1)")
	check(state.bind_meta_supplies(2, 1) and state.get_capacity() == 2 and state.cures == 1 and state.starting_cures_granted == 1,
		"pouch 2 bound FIRST, then exactly one packed Cure")
	check(state.cures_collected == 0 and state.cures_used == 0 and state.total_xp == 0 and not state.is_infected(),
		"the packed Cure is no pickup, use, recovery or XP")
	check(not state.bind_meta_supplies(3, 1) and state.get_capacity() == 2 and state.cures == 1, "a second bind is refused (no refill)")
	state.register_hit()
	check(state.cures == 0 and state.cures_used == 1, "the packed Cure is consumed normally")
	var data := state.to_snapshot()
	# SNAPSHOT CONTRACT (player health): old RunState snapshot
	# version 7 -> new version 8 (adds the player vitality "hp"/"max_hp").
	# The frozen Cure policy ("meta_supplies".starting_granted == 1) is carried
	# unchanged. Exact version, never ">=": a later bump must revisit this test.
	# register_hit() is the legacy 0-HP infecting hit, so the vitality is full.
	check(int(data.version) == 8 and (data.meta_supplies as Dictionary).get("starting_granted") == 1
		and float(data.get("hp", -1.0)) == 100.0 and float(data.get("max_hp", -1.0)) == 100.0,
		"snapshot v7 carries the frozen Cure policy")
	var restored := RunState.new()
	check(restored.restore_snapshot(data) and not restored.is_meta_bound() and restored.get_capacity() == 1 and restored.cures == 0,
		"a restore never binds, raises capacity or packs a Cure")
	var full := data.duplicate(true)
	full.cures = 3
	var bound := RunState.new()
	bound.bind_meta_supplies(2, 0)
	check(bound.restore_snapshot(full) and bound.cures == 2 and bound.get_capacity() == 2, "restored Cures clamp to the live pouch")
	var start_only := RunState.new()
	check(start_only.bind_meta_supplies(1, 1) and start_only.get_capacity() == 1 and start_only.cures == 1,
		"the base pouch holds the packed Cure (independent of the pouch node)")
	var fixture_rules := RunRules.new()
	fixture_rules.cure_capacity = 4
	var high := RunState.new(fixture_rules)
	check(high.bind_meta_supplies(2, 0) and high.get_capacity() == maxi(high.rules.cure_capacity, 2),
		"a higher explicit rules capacity is never reduced")
	var stocked := RunState.new()
	stocked.cures = 1
	stocked.bind_meta_supplies(3, 1)
	check(stocked.cures == 1 and stocked.starting_cures_granted == 0, "a non-empty pouch is never topped up (+1 never applies)")
	var ended := RunState.new()
	ended.expired = true
	check(not ended.bind_meta_supplies(3, 1) and ended.cures == 0, "a finished run binds nothing")
	check(not state.unlock_cistern_cure_slot() and not state.cistern_cure_slot_unlocked, "the retired run slot is always refused")
	# InsightState permanent binding.
	var insight := InsightState.new()
	check(insight.bind_permanent_rank(2) and insight.get_rank() == 2 and insight.get_permanent_rank() == 2,
		"Insight binds the permanent rank once")
	check(not insight.bind_permanent_rank(3) and insight.get_rank() == 2, "a second bind is refused")
	check(not insight.grant_rank(InsightState.SOURCE_CHEST_CHOICE) and not insight.grant_rank(InsightState.SOURCE_OASIS)
		and insight.get_rank() == 2, "no live source raises it")
	check(insight.restore_snapshot({"version": 2, "rank": 3, "discoveries": []}) and insight.get_rank() == 2
		and insight.snapshot_ranks_ignored == 1, "a snapshot rank never overrides the frozen entitlement")
	check(insight.restore_snapshot({"version": 2, "rank": 0, "discoveries": []}) and insight.get_rank() == 2,
		"nor lowers it")
	var quest_fresh := InsightState.new()
	quest_fresh.bind_permanent_rank(3)
	check(quest_fresh.quest.placements().is_empty() and quest_fresh.to_snapshot().discoveries == [],
		"Insight 3 starts with an EMPTY quest ledger (nothing pre-completed)")
	# Chest ledger trial claims.
	var ledger := RewardChestModel.new()
	check(ledger.reserve("bad", &"x", &"cistern", Vector3.ZERO, {"levels": 1, "trial_claim": "cistern_trial"}) == 0
		and ledger.reserve("bad2", &"x", &"cistern", Vector3.ZERO, {"levels": 1, "trial_claim": &"gold_rush"}) == 0,
		"a non-StringName or unknown trial claim refuses the reservation")
	check(ledger.reserve("slot", &"x", &"cistern", Vector3.ZERO, {"cure_slot": true}) == 0,
		"a slot-only legacy reward is refused (no benefit left)")
	var chest := ledger.reserve("encounter:cistern_trial_cleared", &"cistern_trial", &"cistern", Vector3.ZERO,
		{"levels": 1, "cures": 1, "trial_claim": &"cistern_trial"})
	check(chest > 0 and ledger.trial_claims_of(chest) == [{"trial": &"cistern_trial", "key": "encounter:cistern_trial_cleared"}],
		"the claim is owed with the producer's own key")
	ledger.mark_placed(chest, Vector3.ZERO)
	var payout := ledger.begin_open(chest)
	check((payout.trial_claims as Array).size() == 1 and ledger.trial_claims_paid == 1 and not bool(payout.cure_slot),
		"the first payout hands the claim out exactly once")
	check(ledger.begin_open(chest).is_empty(), "an opened chest pays nothing again")
	var merged := RewardChestModel.new()
	for index in range(RewardChestModel.MAX_LIVE_PER_AREA):
		merged.reserve("f%d" % index, &"x", &"cistern", Vector3.ZERO, {"cures": 1})
	var target := merged.reserve("encounter:cistern_trial_cleared", &"cistern_trial", &"cistern", Vector3.ZERO,
		{"levels": 1, "cures": 1, "trial_claim": &"cistern_trial"})
	check(target > 0 and merged.trial_claims_of(target) == [{"trial": &"cistern_trial", "key": "encounter:cistern_trial_cleared"}],
		"a merge keeps the claim with its authoritative identity")
