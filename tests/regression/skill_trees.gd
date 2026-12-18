extends SceneTree

# ---------------------------------------------------------------------------
# SKILL TREES (docs/ARCHITECTURE.md "Skill trees"): pure catalog, rules, codec,
# migration, store and service contracts without gameplay scenes. Headless.
#
#   catalog    five implemented nodes per character, stable ids, costs
#              1/2/3 + 1/2/3 + 1/2/3 + 6 + 8 = 32, totals +2/4/6, +1/2/3,
#              +5/10/15 %, first path 7 / second path 9, prerequisite rank 1
#              (never 3), the existing slot-0 / slot-1 Ultimates, EN/DE/PL
#   rules      purchases rank by rank with THAT character's points only,
#              exact paid ledger, refusals (unknown character / node,
#              foreign, maxed, owned, retained, prerequisite, insufficient)
#              change NOTHING (byte-identical encode), lifetime totals,
#              remainders and the Coin wallet unchanged, all three characters
#              isolated, the immutable SkillTreeBuild totals; the real
#              MutationState.options() Crystal Veins card shows the effective
#              radius gain and capped Resonance total at x1.00/1.05/1.10/1.15
#   respec     free full reset: exact paid refund, retained rights refund 0
#              and stay owned, repeated respec refused (no double refund),
#              a changed price uses the PAID ledger, unknown nodes preserved
#              and never refunded, overflow / beyond-earned refunds refused
#              unchanged, other characters untouched
#   codec      schema 3 round trip, strict rejection cases, a NEWER tree
#              section is FUTURE_SCHEMA (owner check first), unknown ids kept
#   migration  schema 2 -> 3: economy values identical, generic grant /
#              mastery-migration receipt / first-option boss evidence (also with a FULL
#              256-id unlock map) retained, second option never from boss
#              evidence, nothing from aggregates; schema 1 directly (migration
#              credits exact, 3 x 1,000,000,000 XP), deterministic and never
#              re-run; fresh schema-3 profiles get no boss gift
#   store      schema-2 primary loads migrated without writing and saves as
#              schema 3; a newer tree section in primary / temp / backup is
#              read-only (never quarantined or overwritten); failed and
#              interrupted saves after a purchase or respec recover all-before
#              or all-after, never charged-without-grant or double refund
#   service    GameProgress gates (read-only, active run), accepted-pending-
#              save results, selection sanitizing, run snapshot isolation,
#              views and Ultimate provenance, no notices, lease restore
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a
# section below its minimum fails as "FAIL: SECTION INCOMPLETE". Summary:
# "SKILL TREES checks=N failures=M sections=7/7".
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/skill_trees.gd
# All four persistence leases first; every store is in memory (or the
# failure-injecting in-memory fixture); the real input/locale/audio/progress
# files are compared by SHA-256.
# ---------------------------------------------------------------------------

const TreeCatalog := preload("res://scripts/progression/skill_trees/skill_tree_catalog.gd")
const TreeRules := preload("res://scripts/progression/skill_trees/skill_tree_rules.gd")
const TreeBuild := preload("res://scripts/progression/skill_trees/skill_tree_build.gd")
const Trees := preload("res://scripts/progression/profiles/profile_skill_trees.gd")
const TreeMigration := preload("res://scripts/progression/profiles/skill_tree_migration.gd")
const Economy := preload("res://scripts/progression/profiles/profile_economy.gd")
const UltimateCatalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const UltimateRules := preload("res://scripts/ultimates/ultimate_rules.gd")
const FaultyStore := preload("res://tests/fixtures/faulty_memory_profile_store.gd")
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
# catalog: its FULL count 78 (73 incl. one check per source message + 5
# PO-parser controls).
const SECTION_MINIMUMS := {"catalog": 78, "rules": 40, "respec": 24, "codec": 22, "migration": 34, "store": 18,
	"service": 30}
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
# GameProgress skill tree gate reasons (SKILL_TREE_READ_ONLY / _RUN_ACTIVE).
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
var session: Node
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
	session = root.get_node("RunSession")
	local = ProfileOwner.local_owner()
	var stamps := _file_stamps()
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	begin_section("catalog")
	_test_catalog()
	end_section()
	begin_section("rules")
	_test_rules()
	_test_crystal_veins_offer_text()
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
	session.selected_ultimates = saved_ultimates
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.2, true, false, true).timeout
	print("SKILL TREES checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _rich(points_by_character: Dictionary) -> ProfileData:
	# A fresh schema-3 profile whose characters earned whole Skill Points.
	var profile := ProfileData.create(local)
	for key: Variant in points_by_character:
		profile.economy.credit_units(StringName(key), int(points_by_character[key]) * Economy.POINT_UNITS)
	return profile


func _id(character_id: StringName, suffix: String) -> StringName:
	return TreeCatalog.node_id(character_id, suffix)


func _decode(text: String) -> ProfileData:
	var decoded := ProfileCodec.decode(text, local)
	return decoded.profile as ProfileData if int(decoded.status) == ProfileCodec.Status.OK else null


func _v1_text(counters: Dictionary, sets: Dictionary = {}, unlocks: Dictionary = {}, revision: int = 4) -> String:
	# A schema-1 file exactly as a pre-economy build wrote it.
	var sequence := 0
	for key: Variant in unlocks:
		sequence = maxi(sequence, int(unlocks[key]))
	return JSON.stringify({"format": ProfileCodec.FORMAT, "schema_version": 1, "profile_id": "local",
		"owner": {"kind": "local", "account": ""}, "revision": revision, "grant_sequence": sequence,
		"counters": counters, "bests": {}, "sets": sets, "achievements": {}, "unlocks": unlocks}, "\t", true)


func _v2_text(profile: ProfileData) -> String:
	# The same profile exactly as the schema-2 (economy, pre-tree) build wrote
	# it: no "skill_trees" section, root schema 2.
	var data: Dictionary = JSON.parse_string(ProfileCodec.encode(profile))
	data.erase("skill_trees")
	data["schema_version"] = 2
	return JSON.stringify(data, "\t", true) + "\n"


func _future_tree_text(profile: ProfileData) -> String:
	# The profile as a NEWER game would write it: a newer tree section.
	var data: Dictionary = JSON.parse_string(ProfileCodec.encode(profile))
	var trees: Dictionary = data.skill_trees
	trees.version = Trees.VERSION + 1
	trees["future_nodes"] = {"gunslinger": ["active.dust_devil"]}
	return JSON.stringify(data, "\t", true) + "\n"


func _economy_json(text: String) -> Dictionary:
	var data: Variant = JSON.parse_string(text)
	return (data as Dictionary).get("economy", {}) if data is Dictionary else {}


func _consistent(profile: ProfileData, character_id: StringName, earned: int) -> bool:
	# All-before or all-after: spendable points + the paid ledger of the
	# supported tree always equal what the character earned (no charge
	# without a grant, no free grant, no double refund).
	return profile != null and profile.economy.points(character_id) + TreeRules.spent_points(profile, character_id) == earned


# ---------------------------------------------------------------- catalog --

func _test_catalog() -> void:
	check(TreeCatalog.characters() == CHARACTER_IDS, "three stable characters in catalog index order (0, 1, 2)")
	var all_ids := {}
	for character_id in CHARACTER_IDS:
		var nodes := TreeCatalog.nodes_for(character_id)
		check(nodes.size() == 5, "%s: exactly five implemented nodes" % character_id)
		check(TreeCatalog.tree_cost(character_id) == 32, "%s: the whole tree costs 32 points" % character_id)
		var damage := TreeCatalog.node(_id(character_id, "weapon_damage"))
		var walk := TreeCatalog.node(_id(character_id, "walk_speed"))
		var radius := TreeCatalog.node(_id(character_id, "shard_radius"))
		check(damage.costs == PackedInt64Array([1, 2, 3]) and walk.costs == PackedInt64Array([1, 2, 3])
			and radius.costs == PackedInt64Array([1, 2, 3]), "%s: incremental stat costs 1 / 2 / 3" % character_id)
		check(is_equal_approx(TreeCatalog.total_bonus(damage, 1), 0.02) and is_equal_approx(TreeCatalog.total_bonus(damage, 3), 0.06)
			and is_equal_approx(TreeCatalog.total_bonus(walk, 2), 0.02) and is_equal_approx(TreeCatalog.total_bonus(radius, 3), 0.15),
			"%s: TOTAL bonuses +2..6 percent damage, +1..3 percent walk, +5..15 percent radius" % character_id)
		var options := UltimateCatalog.for_character(character_id)
		var first := TreeCatalog.node(TreeCatalog.ultimate_node_id(options[0]))
		var second := TreeCatalog.node(TreeCatalog.ultimate_node_id(options[1]))
		check(not first.is_empty() and int(first.max_rank) == 1 and TreeCatalog.total_cost(first) == 6
			and StringName(first.requires) == StringName(damage.id) and int(first.requires_rank) == 1,
			"%s: the first EXISTING Ultimate costs 6 and needs Weapon Damage rank 1 only" % character_id)
		check(not second.is_empty() and TreeCatalog.total_cost(second) == 8 and StringName(second.requires) == StringName(walk.id)
			and int(second.requires_rank) == 1, "%s: the second costs 8 and needs Walking Speed rank 1 only" % character_id)
		check(TreeCatalog.cost_of_rank(damage, 1) + TreeCatalog.total_cost(first) == 7
			and TreeCatalog.cost_of_rank(walk, 1) + TreeCatalog.total_cost(second) == 9,
			"%s: first path 7 points, second path 9 points (no forced stat maxing)" % character_id)
		for entry in nodes:
			check(not all_ids.has(entry.id) and TreeCatalog.character_of_node(StringName(entry.id)) == character_id,
				"%s is unique and owned by %s" % [entry.id, character_id])
			all_ids[entry.id] = true
	check(TreeCatalog.node(&"gunslinger.ultimate.sun_lance").ultimate == &"sun_lance"
		and TreeCatalog.node(&"desert_reaper.ultimate.last_harvest").ultimate == &"last_harvest",
		"Ultimate nodes sell exactly the existing catalog Ultimates")
	# CHANGED CONTRACT (Warden Blades): the Reaper's tree also sells the Warden
	# Blades passive (6 SP, Walking Speed rank 1): 6 nodes / 38 SP in total;
	# the Gunslinger and Scattergunner keep 5 nodes / 32 SP. nodes_for() and
	# tree_cost() keep the core five-node shape for every character.
	var warden := TreeCatalog.node(&"desert_reaper.passive.warden_blades")
	# CHANGED CONTRACT (docs/ARCHITECTURE.md "Character base stats"):
	# every tree also sells the three always-active base-stat nodes Vitality /
	# Armour / Fortune (1 + 2 + 3 SP each = 18 SP). all_nodes_for() is
	# therefore 6 + 3 = 9 nodes and full_tree_cost() 38 + 18 = 56 for EVERY
	# character. The passive-inclusive 38 SP part (passive_nodes_for +
	# nodes_for) is still checked exactly below via the core shape plus the
	# passive price, and nodes_for() / tree_cost() keep the core 5 / 32 shape.
	# CHANGED CONTRACT (Phantom Executioner): the Reaper's tree also sells a
	# SECOND passive, Phantom Executioner (8 SP, Weapon Damage rank 1),
	# appended after the base stats: 10 nodes / 64 SP. Every earlier part is
	# still checked exactly: the pre-step-8 part (core + Warden Blades) is
	# 6 nodes / 38 SP and the passive-inclusive part without base stats 46.
	var phantom := TreeCatalog.node(&"desert_reaper.passive.phantom_executioner")
	check(TreeCatalog.all_nodes_for(&"desert_reaper").size() == 10 and TreeCatalog.full_tree_cost(&"desert_reaper") == 64
		and TreeCatalog.full_tree_cost(&"desert_reaper") - TreeCatalog.total_cost(phantom) == 56,
		"the Reaper: 10 nodes, 64 SP (the former 56 SP + 8 SP Phantom Executioner)")
	check(TreeCatalog.passive_nodes_for(&"desert_reaper").size() == 2
		and StringName(TreeCatalog.passive_nodes_for(&"desert_reaper")[0].id) == &"desert_reaper.passive.warden_blades"
		and StringName(TreeCatalog.passive_nodes_for(&"desert_reaper")[1].id) == &"desert_reaper.passive.phantom_executioner"
		and TreeCatalog.tree_cost(&"desert_reaper") + TreeCatalog.total_cost(warden) == 38,
		"the Reaper's core + Warden Blades part is still 6 nodes / 38 SP; two passive nodes in template order")
	check(not phantom.is_empty() and StringName(phantom.kind) == TreeCatalog.KIND_PASSIVE and TreeCatalog.total_cost(phantom) == 8
		and StringName(phantom.requires) == &"desert_reaper.weapon_damage" and int(phantom.requires_rank) == 1
		and StringName(phantom.branch) == TreeCatalog.BRANCH_WEAPON and int(phantom.tier) == 1
		and StringName(phantom.passive) == &"phantom_executioner"
		and TreeCatalog.cost_of_rank(TreeCatalog.node(&"desert_reaper.weapon_damage"), 1) + TreeCatalog.total_cost(phantom) == 9,
		"Phantom Executioner: 8 SP, needs Weapon Damage rank 1 (9 SP from an empty tree), Weapon tier 1")
	# CHANGED CONTRACT (Sentinel Revolvers): the Gunslinger's tree also sells Sentinel
	# Revolvers (6 SP, Walking Speed rank 1); base stats add 18 SP.
	check(TreeCatalog.all_nodes_for(&"gunslinger").size() == 9 and TreeCatalog.full_tree_cost(&"gunslinger") == 56,
		"the Gunslinger: 9 nodes, 56 SP (package 3b + step 8)")
	# CHANGED CONTRACT (Scrap Guardians): the Scattergunner's tree also sells Scrap
	# Guardians (6 SP, Walking Speed rank 1); base stats add 18 SP.
	check(TreeCatalog.all_nodes_for(&"scattergunner").size() == 9 and TreeCatalog.full_tree_cost(&"scattergunner") == 56,
		"the Scattergunner: 9 nodes, 56 SP (package 3c + step 8)")
	for character_id in CHARACTER_IDS:
		# CHANGED CONTRACT (Phantom Executioner): the later Reaper passive is
		# outside the old 38 SP tree as well; removing it too leaves exactly 38.
		var later_cost := 0
		for entry in TreeCatalog.passive_nodes_for(character_id):
			if bool(entry.get("after_base_stats", false)):
				later_cost += TreeCatalog.total_cost(entry)
		check(TreeCatalog.base_stat_nodes_for(character_id).size() == 3
			and TreeCatalog.full_tree_cost(character_id) - TreeCatalog.base_stat_tree_cost(character_id) - later_cost == 38
			and later_cost == (8 if character_id == &"desert_reaper" else 0),
			"%s: removing the three step-8 base-stat nodes (and a later passive) leaves exactly the old 38 SP tree" % character_id)
	var sentinel := TreeCatalog.node(&"gunslinger.passive.sentinel_revolvers")
	check(not sentinel.is_empty() and StringName(sentinel.kind) == TreeCatalog.KIND_PASSIVE and TreeCatalog.total_cost(sentinel) == 6
		and StringName(sentinel.requires) == &"gunslinger.walk_speed" and int(sentinel.requires_rank) == 1
		and StringName(sentinel.passive) == &"sentinel_revolvers", "Sentinel Revolvers: 6 SP, needs Walking Speed rank 1")
	check(StringName(TreeCatalog.node(&"gunslinger.ultimate.gravity_core").requires) == &"gunslinger.walk_speed",
		"Gravity Core keeps its own prerequisite (Walking Speed), never Sentinel Revolvers")
	check(not warden.is_empty() and StringName(warden.kind) == TreeCatalog.KIND_PASSIVE and TreeCatalog.total_cost(warden) == 6
		and StringName(warden.requires) == &"desert_reaper.walk_speed" and int(warden.requires_rank) == 1
		and StringName(warden.passive) == &"warden_blades", "Warden Blades: 6 SP, needs Walking Speed rank 1")
	check(StringName(TreeCatalog.node(&"desert_reaper.ultimate.last_harvest").requires) == &"desert_reaper.walk_speed",
		"Last Harvest keeps its own prerequisite (Walking Speed), never Warden Blades")
	check(TreeCatalog.node(&"gunslinger.active.dust_devil").is_empty() and TreeCatalog.node(&"").is_empty()
		and TreeCatalog.node(&"nobody.weapon_damage").is_empty(), "unimplemented / unknown nodes do not exist (no paid placeholders)")
	check(TreeCatalog.cost_of_rank(TreeCatalog.node(&"gunslinger.weapon_damage"), 4) == -1
		and TreeCatalog.cost_of_rank(TreeCatalog.node(&"gunslinger.weapon_damage"), 0) == -1, "ranks outside 1..max have no price")
	# PO parsing: exact msgid sets from a real PO parse (canonical gettext double-
	# quoted strings; String.c_escape() wrongly escapes apostrophes).
	_test_po_parser_controls()
	# Every source message is a neutral key: an exact msgid of each catalog,
	# defined in en.po and carried by DE / PL in the same context with the
	# English placeholders (labels show the English).
	var catalogs := {}
	for language in ["en", "de", "pl"]:
		catalogs[language] = _po_msgids(FileAccess.get_file_as_string("res://localization/%s.po" % language))
	var entries := _po_catalogs()
	for message in TreeCatalog.source_messages():
		var present := true
		for language: String in catalogs:
			var ids: Dictionary = catalogs[language]
			present = present and ids.has(message) and _po_key(entries, language, message)
		check(present, "EN/DE/PL have \"%s\"" % LocText.source(message).left(40))


# Canonical gettext PO string parsing. A msgid is one or more adjacent
# double-quoted C-like literals; ONLY backslash, double quote and control
# characters are escaped, an apostrophe stays literal (String.c_escape() would
# write \' and never match). Returns the EXACT set of msgids: msgstr text,
# obsolete "#~" entries and malformed literals never count, and a message only
# matches as a whole (no prefix / substring matching).
func _po_msgids(po_text: String) -> Dictionary:
	var ids := {}
	var current := ""
	var collecting := false
	var valid := false
	for raw_line: String in po_text.split("\n"):
		var line := raw_line.strip_edges()
		if collecting and line.begins_with("\""):
			var part := _po_unquote(line)
			valid = valid and part.size() == 1
			if part.size() == 1:
				current += part[0]
			continue
		if collecting and valid:
			ids[current] = true
		collecting = false
		if line.begins_with("msgid "):
			var first := _po_unquote(line.substr(6).strip_edges())
			collecting = true
			valid = first.size() == 1
			current = first[0] if valid else ""
	if collecting and valid:
		ids[current] = true
	return ids


# One PO double-quoted literal -> [text], or [] when it is malformed (missing
# quotes, an unescaped inner quote, a dangling or unknown escape).
func _po_unquote(literal: String) -> PackedStringArray:
	if literal.length() < 2 or not literal.begins_with("\"") or not literal.ends_with("\""):
		return PackedStringArray()
	var body := literal.substr(1, literal.length() - 2)
	var text := ""
	var index := 0
	while index < body.length():
		var character := body[index]
		if character == "\"":
			return PackedStringArray()
		if character != "\\":
			text += character
			index += 1
			continue
		if index + 1 >= body.length():
			return PackedStringArray()
		var escaped := body[index + 1]
		match escaped:
			"n":
				text += "\n"
			"t":
				text += "\t"
			"r":
				text += "\r"
			"\"":
				text += "\""
			"\\":
				text += "\\"
			_:
				return PackedStringArray()
		index += 2
	return PackedStringArray([text])


# Positive / negative controls of the PO parser on a fixed CRLF fixture (5
# checks, counted in the catalog minimum).
func _test_po_parser_controls() -> void:
	var fixture := "\r\n".join(PackedStringArray([
		"msgid \"\"",
		"msgstr \"\"",
		"\"Language: en\\n\"",
		"",
		"#. An apostrophe stays unescaped in a canonical PO string.",
		"msgid \"Adds to your character's armour.\"",
		"msgstr \"Translated armour text\"",
		"",
		"msgid \"Say \\\"hi\\\" to C:\\\\sand\\\\dune\"",
		"msgstr \"Quoted\"",
		"",
		"msgid \"\"",
		"\"Wrapped \"",
		"\"message\"",
		"msgstr \"Wrapped\"",
		"",
		"#~ msgid \"Obsolete entry\"",
		"#~ msgstr \"Obsolete\"",
		"",
		"msgid \"Unterminated",
		"msgstr \"Broken\"",
		"",
		"msgid \"Dangling escape\\\"",
		"msgstr \"Broken\"",
	]))
	var ids := _po_msgids(fixture)
	check(ids.has("Adds to your character's armour.") and "character's".c_escape() != "character's",
		"PO control: a canonical apostrophe msgid is found (c_escape would have altered it)")
	check(not ids.has("Adds to your character's Luck.") and not ids.has("Adds to your character's")
		and not ids.has("Translated armour text") and not ids.has("Obsolete entry"),
		"PO control: an absent message, a mere prefix, msgstr text and an obsolete #~ entry are NOT msgids")
	check(ids.has("Say \"hi\" to C:\\sand\\dune") and not ids.has("Say \\\"hi\\\" to C:\\\\sand\\\\dune"),
		"PO control: escaped double quotes / backslashes are decoded exactly (raw escaped form never matches)")
	check(ids.has("Wrapped message") and not ids.has("Wrapped "), "PO control: a wrapped msgid joins its continuation lines")
	check(not ids.has("Unterminated") and not ids.has("Dangling escape\\") and not ids.has("Dangling escape")
		and ids.size() == 4, "PO control: malformed literals never yield a msgid (exactly 4 valid ids: header + 3)")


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


# ------------------------------------------------------------------ rules --

func _test_rules() -> void:
	var profile := _rich({&"gunslinger": 40, &"desert_reaper": 3, &"scattergunner": 0})
	profile.economy.credit_coins(1234)
	profile.economy.credit_units(&"gunslinger", 700)
	var earned := profile.economy.points_earned(&"gunslinger")
	var units := profile.economy.units(&"gunslinger")
	var damage := _id(&"gunslinger", "weapon_damage")
	var walk := _id(&"gunslinger", "walk_speed")
	var sun := TreeCatalog.ultimate_node_id(&"sun_lance")
	var gravity := TreeCatalog.ultimate_node_id(&"gravity_core")
	# Refusals change NOTHING (the whole encoded profile is byte-identical).
	var before := ProfileCodec.encode(profile)
	check(StringName(TreeRules.purchase(profile, &"gunslinger", sun).reason) == TreeRules.REASON_PREREQUISITE
		and ProfileCodec.encode(profile) == before, "the first Ultimate before Weapon Damage rank 1: prerequisite, no change")
	check(StringName(TreeRules.purchase(profile, &"gunslinger", &"gunslinger.ultimate.unknown").reason) == TreeRules.REASON_UNKNOWN_NODE
		and ProfileCodec.encode(profile) == before, "an unknown node: refused, no change")
	check(StringName(TreeRules.purchase(profile, &"gunslinger", _id(&"desert_reaper", "weapon_damage")).reason)
		== TreeRules.REASON_FOREIGN_NODE and ProfileCodec.encode(profile) == before, "another character's node: refused, no change")
	check(StringName(TreeRules.purchase(profile, &"future_hero", damage).reason) == TreeRules.REASON_UNKNOWN_CHARACTER
		and ProfileCodec.encode(profile) == before, "an unknown character: refused, no change")
	check(StringName(TreeRules.purchase(null, &"gunslinger", damage).reason) == TreeRules.REASON_UNKNOWN_CHARACTER,
		"no profile: refused")
	# Rank 1 / 2 / 3 at incremental costs 1 / 2 / 3.
	var r1 := TreeRules.purchase(profile, &"gunslinger", damage)
	check(bool(r1.ok) and int(r1.cost) == 1 and int(r1.rank) == 1 and profile.economy.points(&"gunslinger") == 39,
		"Weapon Damage rank 1 costs 1 (40 -> 39)")
	check(profile.skill_trees.rank(&"gunslinger", damage) == 1 and profile.skill_trees.paid(&"gunslinger", damage) == 1,
		"rank and paid ledger recorded together")
	check(profile.economy.points_earned(&"gunslinger") == earned and profile.economy.units(&"gunslinger") == units
		and profile.economy.coins == 1234 and profile.economy.coins_earned == 1234,
		"points_earned, the fractional units and the Coin wallet are untouched")
	var r2 := TreeRules.purchase(profile, &"gunslinger", damage)
	var r3 := TreeRules.purchase(profile, &"gunslinger", damage)
	check(bool(r2.ok) and int(r2.cost) == 2 and bool(r3.ok) and int(r3.cost) == 3 and profile.economy.points(&"gunslinger") == 34,
		"ranks 2 and 3 cost 2 and 3 (total 6)")
	check(profile.skill_trees.paid(&"gunslinger", damage) == 6, "the ledger holds exactly the 6 paid points")
	before = ProfileCodec.encode(profile)
	check(StringName(TreeRules.purchase(profile, &"gunslinger", damage).reason) == TreeRules.REASON_MAXED
		and ProfileCodec.encode(profile) == before, "a fourth rank is refused (maxed), no change")
	# Prerequisite: rank 1 is enough (rank 3 is not required).
	var fresh := _rich({&"gunslinger": 7})
	TreeRules.purchase(fresh, &"gunslinger", damage)
	var bought := TreeRules.purchase(fresh, &"gunslinger", sun)
	check(bool(bought.ok) and int(bought.cost) == 6 and fresh.economy.points(&"gunslinger") == 0
		and StringName(bought.ultimate) == &"sun_lance", "7 points: Weapon Damage 1 + Sun Lance (prerequisite rank 1 suffices)")
	check(UltimateRules.is_owned(fresh, &"sun_lance") and UltimateRules.is_purchased(fresh, &"sun_lance")
		and not UltimateRules.is_retained(fresh, &"sun_lance") and not fresh.has_unlock(&"ultimate.sun_lance"),
		"the bought Ultimate is PURCHASED ownership, never written to the generic grant map")
	check(fresh.economy.migration.is_empty() and fresh.skill_trees.retained.is_empty(),
		"a purchase never writes the migration receipt or the retained map")
	before = ProfileCodec.encode(fresh)
	check(StringName(TreeRules.purchase(fresh, &"gunslinger", sun).reason) == TreeRules.REASON_OWNED
		and ProfileCodec.encode(fresh) == before, "a duplicate Ultimate purchase is refused, no change")
	check(StringName(TreeRules.purchase(fresh, &"gunslinger", walk).reason) == TreeRules.REASON_INSUFFICIENT
		and ProfileCodec.encode(fresh) == before, "0 points: insufficient, no change")
	var second := _rich({&"gunslinger": 9})
	check(StringName(TreeRules.check_purchase(second, &"gunslinger", gravity)) == TreeRules.REASON_PREREQUISITE,
		"Gravity Core needs Walking Speed first")
	TreeRules.purchase(second, &"gunslinger", walk)
	check(bool(TreeRules.purchase(second, &"gunslinger", gravity).ok) and second.economy.points(&"gunslinger") == 0,
		"9 points: Walking Speed 1 + Gravity Core 8")
	check(TreeRules.check_purchase(second, &"gunslinger", sun) == TreeRules.REASON_PREREQUISITE,
		"the other branch keeps its own prerequisite")
	# Exact affordability boundary.
	var edge := _rich({&"gunslinger": 6})
	TreeRules.purchase(edge, &"gunslinger", damage)
	check(TreeRules.check_purchase(edge, &"gunslinger", sun) == TreeRules.REASON_INSUFFICIENT,
		"5 points left: the 6-point Ultimate is unaffordable")
	edge.economy.credit_units(&"gunslinger", Economy.POINT_UNITS)
	check(TreeRules.check_purchase(edge, &"gunslinger", sun) == TreeRules.OK_REASON, "exactly 6 points: affordable")
	# Points belong to ONE character only.
	var poor := _rich({&"gunslinger": 0, &"desert_reaper": 50, &"scattergunner": 50})
	check(TreeRules.check_purchase(poor, &"gunslinger", damage) == TreeRules.REASON_INSUFFICIENT,
		"other characters' points never pay for the Gunslinger (no pooling)")
	poor.economy.credit_coins(1000000)
	check(TreeRules.check_purchase(poor, &"gunslinger", damage) == TreeRules.REASON_INSUFFICIENT,
		"Coins never pay for tree nodes")
	# Maxing the whole tree costs exactly 32.
	var whole := _rich({&"desert_reaper": 32})
	var order: Array[StringName] = [_id(&"desert_reaper", "weapon_damage"), _id(&"desert_reaper", "weapon_damage"),
		_id(&"desert_reaper", "weapon_damage"), _id(&"desert_reaper", "walk_speed"), _id(&"desert_reaper", "walk_speed"),
		_id(&"desert_reaper", "walk_speed"), _id(&"desert_reaper", "shard_radius"), _id(&"desert_reaper", "shard_radius"),
		_id(&"desert_reaper", "shard_radius"), TreeCatalog.ultimate_node_id(&"titan_scythe"),
		TreeCatalog.ultimate_node_id(&"last_harvest")]
	var all_ok := true
	for node_id in order:
		all_ok = all_ok and bool(TreeRules.purchase(whole, &"desert_reaper", node_id).ok)
	check(all_ok and whole.economy.points(&"desert_reaper") == 0 and TreeRules.spent_points(whole, &"desert_reaper") == 32,
		"the whole Reaper tree costs exactly 32 points")
	for node_id in order:
		check(not bool(TreeRules.purchase(whole, &"desert_reaper", node_id).ok), "a maxed tree refuses %s" % node_id)
	# Run snapshot totals (character isolation, never the sum of all three).
	var build: TreeBuild = TreeRules.build_for(whole, &"desert_reaper")
	check(is_equal_approx(build.damage_multiplier(), 1.06) and is_equal_approx(build.walk_multiplier(), 1.03)
		and is_equal_approx(build.shard_radius_multiplier(), 1.15), "the maxed Reaper build: x1.06 damage, x1.03 walk, x1.15 radius")
	var other: TreeBuild = TreeRules.build_for(whole, &"gunslinger")
	check(other.is_neutral() and other.damage_multiplier() == 1.0, "another character of the same profile stays neutral")
	var partial: TreeBuild = TreeRules.build_for(profile, &"gunslinger")
	check(is_equal_approx(partial.damage_multiplier(), 1.06) and partial.walk_multiplier() == 1.0
		and partial.shard_radius_multiplier() == 1.0, "only the owned stat contributes")
	check((TreeBuild.neutral() as TreeBuild).is_neutral() and TreeRules.build_for(null, &"gunslinger").is_neutral()
		and TreeRules.build_for(whole, &"future_hero").is_neutral(), "neutral snapshots for missing profiles / unknown characters")
	# A stored rank beyond the node maximum (e.g. written by a later catalog)
	# never yields more than the shipped total.
	var over := _rich({&"scattergunner": 1})
	over.skill_trees.set_node(&"scattergunner", _id(&"scattergunner", "walk_speed"), 9, 0)
	check(is_equal_approx(TreeRules.build_for(over, &"scattergunner").walk_multiplier(), 1.03),
		"an out-of-catalog stored rank is clamped to the node maximum for stats")
	check(TreeRules.check_purchase(over, &"scattergunner", _id(&"scattergunner", "walk_speed")) == TreeRules.REASON_MAXED,
		"and is never buyable further")
	# The snapshot is an independent copy.
	var snapshot: TreeBuild = TreeRules.build_for(whole, &"desert_reaper")
	var ranks := snapshot.ranks()
	ranks["desert_reaper.weapon_damage"] = 99
	TreeRules.respec(whole, &"desert_reaper")
	check(is_equal_approx(snapshot.damage_multiplier(), 1.06) and int(snapshot.ranks()["desert_reaper.weapon_damage"]) == 3,
		"a captured snapshot ignores later profile changes and caller edits")
	var forged := TreeBuild.new(&"gunslinger", NAN, 0.2, 99.0)
	check(forged.damage_multiplier() == 1.0 and forged.walk_multiplier() == 1.0
		and forged.shard_radius_multiplier() == TreeBuild.MAX_SHARD_RADIUS_MULTIPLIER, "the snapshot sanitizes forged values")
	# Views.
	var views := TreeRules.node_views(fresh, &"gunslinger")
	var states := {}
	for node_view: Dictionary in views:
		states[StringName(node_view.id)] = StringName(node_view.state)
	check(states.get(sun) == TreeRules.STATE_OWNED and states.get(gravity) == TreeRules.STATE_LOCKED
		and states.get(walk) == TreeRules.STATE_UNAFFORDABLE, "views: owned / locked / unaffordable")


func _is_pickup_radius_line(line: Variant) -> bool:
	# A descriptor whose message KEY's English (en.po) is the Crystal Veins
	# pickup radius line; a legacy English msg (an alias) never matches.
	if not LocText.is_descriptor(line):
		return false
	var descriptor: Dictionary = line
	return _en(descriptor[LocText.KEY_MSG], String(descriptor.get(LocText.KEY_CONTEXT, ""))) \
		== "+{meters}m Shard pickup radius (an active Resonance stays {resonance}m in total)"


func _crystal_veins_line(state: MutationState) -> Dictionary:
	# The Crystal Veins effect line of the REAL options() card (empty if absent).
	for option: Dictionary in state.options():
		if StringName(option.kind) != &"crystal_veins":
			continue
		for line: Variant in option.lines:
			if _is_pickup_radius_line(line):
				return line
	return {}


func _test_crystal_veins_offer_text() -> void:
	# The actual Crystal Veins card states the EFFECTIVE normal-radius gain
	# (1.75 -> 3.75 m, both meta-scaled) and the capped Resonance total for
	# every skill tree radius rank; neutral keeps the plain 2 m / 7 m.
	var cases := [[1.0, 2.0, 7.0, "+2m", "stays 7m"], [1.05, 2.1, 7.35, "+2.1m", "stays 7.4m"],
		[1.10, 2.2, 7.7, "+2.2m", "stays 7.7m"], [1.15, 2.3, 8.0, "+2.3m", "stays 8m"]]
	for entry: Array in cases:
		var multiplier := float(entry[0])
		var state := MutationState.new()
		check(state.set_meta_shard_radius_multiplier(multiplier), "x%.2f: the run multiplier is set once" % multiplier)
		state.pending = {"token": 1, "milestone": 0, "episode": 1, "ids": [&"crystal_veins"]}
		var line := _crystal_veins_line(state)
		check(not line.is_empty(), "x%.2f: the options() Crystal Veins card has its pickup radius line" % multiplier)
		if line.is_empty():
			continue
		var params: Dictionary = line[LocText.KEY_PARAMS]
		var meters := float((params.get("meters", {}) as Dictionary).get(LocText.KEY_NUMBER, -1.0))
		var resonance := float((params.get("resonance", {}) as Dictionary).get(LocText.KEY_NUMBER, -1.0))
		var effective := state.meta_scaled_radius(MutationShardModel.PICKUP_RADIUS + 2.0) \
			- state.meta_scaled_radius(MutationShardModel.PICKUP_RADIUS)
		check(is_equal_approx(meters, float(entry[1])) and is_equal_approx(meters, effective),
			"x%.2f: the card's radius gain is the effective %.2f m (got %.4f)" % [multiplier, float(entry[1]), meters])
		check(is_equal_approx(resonance, float(entry[2])),
			"x%.2f: the card's Resonance total stays %.2f m, capped (got %.4f)" % [multiplier, float(entry[2]), resonance])
		var text := LocText.render(line)
		check(text.begins_with(String(entry[3]) + " ") and text.contains(String(entry[4])),
			"x%.2f: EN card text reads %s ... %s (%s)" % [multiplier, entry[3], entry[4], text])
	# Static callers without a run keep the plain definition values.
	var lines: Array = []
	var tones: Array = []
	MutationState.effect_lines(MutationState.get_definition(&"crystal_veins"), lines, tones)
	var plain: Dictionary = {}
	for static_line: Variant in lines:
		if _is_pickup_radius_line(static_line):
			plain = static_line
	check(not plain.is_empty() and is_equal_approx(float(plain[LocText.KEY_PARAMS]["meters"][LocText.KEY_NUMBER]), 2.0)
		and is_equal_approx(float(plain[LocText.KEY_PARAMS]["resonance"][LocText.KEY_NUMBER]), ResonanceGlandModel.BUFF_RADIUS),
		"static effect_lines defaults: +2m and 7m (backward compatible)")


# ------------------------------------------------------------------ respec --

func _test_respec() -> void:
	var profile := _rich({&"gunslinger": 20, &"scattergunner": 5})
	profile.economy.credit_coins(777)
	var earned := profile.economy.points_earned(&"gunslinger")
	for node_id: StringName in [&"gunslinger.weapon_damage", &"gunslinger.weapon_damage", &"gunslinger.walk_speed",
			&"gunslinger.ultimate.sun_lance"]:
		TreeRules.purchase(profile, &"gunslinger", node_id)
	TreeRules.purchase(profile, &"scattergunner", &"scattergunner.shard_radius")
	check(profile.economy.points(&"gunslinger") == 20 - 1 - 2 - 1 - 6, "10 points spent on four ranks")
	var scatter_before: Dictionary = (profile.economy.characters.get("scattergunner", {}) as Dictionary).duplicate()
	var scatter_tree: Dictionary = (profile.skill_trees.characters.get("scattergunner", {}) as Dictionary).duplicate(true)
	var preview := TreeRules.respec_preview(profile, &"gunslinger")
	check(bool(preview.ok) and int(preview.refund) == 10 and (preview.nodes as Array).size() == 3,
		"the preview names the exact refund (10) and the three bought nodes")
	check((preview.ultimates as Array).has(&"sun_lance") and (preview.kept as Array).is_empty(),
		"the bought Sun Lance will be removed; nothing retained")
	var done := TreeRules.respec(profile, &"gunslinger")
	check(bool(done.ok) and profile.economy.points(&"gunslinger") == 20, "the free respec refunds exactly what was paid")
	check(profile.economy.points_earned(&"gunslinger") == earned and profile.economy.coins == 777,
		"lifetime points and the Coin wallet are unchanged (no new income)")
	check(profile.skill_trees.node_count(&"gunslinger") == 0 and not UltimateRules.is_owned(profile, &"sun_lance"),
		"every supported node and the paid-only Ultimate are removed")
	check(profile.economy.characters.get("scattergunner", {}) == scatter_before
		and profile.skill_trees.characters.get("scattergunner", {}) == scatter_tree, "other characters are untouched")
	var repeat := TreeRules.respec(profile, &"gunslinger")
	check(not bool(repeat.ok) and StringName(repeat.reason) == TreeRules.REASON_NOTHING_TO_RESET
		and profile.economy.points(&"gunslinger") == 20, "a repeated respec refunds nothing (no double refund)")
	# Buy again after a respec: full price again, consistent ledger.
	TreeRules.purchase(profile, &"gunslinger", &"gunslinger.weapon_damage")
	check(profile.economy.points(&"gunslinger") == 19 and profile.skill_trees.paid(&"gunslinger", &"gunslinger.weapon_damage") == 1,
		"buying after a respec pays the normal price again")
	check(_consistent(profile, &"gunslinger", earned), "points + ledger == earned at every step")
	# Retained (imported / recorded / bridge) rights: refund 0, kept.
	var veteran := _rich({&"gunslinger": 10})
	veteran.skill_trees.retained["ultimate.sun_lance"] = Trees.RETAINED_BOSS_BRIDGE
	veteran.grant_unlock(&"ultimate.gravity_core")
	check(TreeRules.check_purchase(veteran, &"gunslinger", &"gunslinger.ultimate.sun_lance") == TreeRules.REASON_RETAINED
		and TreeRules.check_purchase(veteran, &"gunslinger", &"gunslinger.ultimate.gravity_core") == TreeRules.REASON_RETAINED,
		"a retained Ultimate is never bought again (both provenances)")
	check(TreeRules.respec_preview(veteran, &"gunslinger").reason == TreeRules.REASON_NOTHING_TO_RESET,
		"retained rights alone give nothing to reset (refund 0)")
	TreeRules.purchase(veteran, &"gunslinger", &"gunslinger.walk_speed")
	var kept := TreeRules.respec(veteran, &"gunslinger")
	check(bool(kept.ok) and int(kept.refund) == 1 and (kept.kept as Array).size() == 2,
		"respec refunds the 1 paid point only and lists the two kept Ultimates")
	check(UltimateRules.is_owned(veteran, &"sun_lance") and UltimateRules.is_owned(veteran, &"gravity_core")
		and veteran.skill_trees.rank(&"gunslinger", &"gunslinger.walk_speed") == 0, "retained rights survive the respec")
	check(veteran.economy.points(&"gunslinger") == 10, "no free points were created from retained rights")
	var imported := _rich({&"desert_reaper": 2})
	imported.economy.migration = {"from_schema": 1, "coins": 0, "legacy_mastery_xp": {}, "ultimates": {"ultimate.last_harvest": "legacy_mastery_level"}}
	check(UltimateRules.is_retained(imported, &"last_harvest")
		and TreeRules.check_purchase(imported, &"desert_reaper", &"desert_reaper.ultimate.last_harvest") == TreeRules.REASON_RETAINED,
		"a P1-imported right is retained and not purchasable")
	check(TreeRules.check_purchase(imported, &"desert_reaper", &"desert_reaper.walk_speed") == TreeRules.OK_REASON
		and imported.skill_trees.rank(&"desert_reaper", &"desert_reaper.walk_speed") == 0,
		"a retained Ultimate grants no free prerequisite rank")
	# Price changes: the refund follows the PAID ledger, never the catalog.
	var ledger := _rich({&"scattergunner": 30})
	ledger.economy.spend_points(&"scattergunner", 5)
	ledger.skill_trees.set_node(&"scattergunner", &"scattergunner.weapon_damage", 1, 5)
	var paid_refund := TreeRules.respec(ledger, &"scattergunner")
	check(bool(paid_refund.ok) and int(paid_refund.refund) == 5 and ledger.economy.points(&"scattergunner") == 30,
		"a node paid 5 under an older price refunds 5 (not today's 1)")
	var cheap := _rich({&"scattergunner": 30})
	cheap.skill_trees.set_node(&"scattergunner", &"scattergunner.weapon_damage", 3, 0)
	check(bool(TreeRules.respec(cheap, &"scattergunner").ok) and cheap.economy.points(&"scattergunner") == 30,
		"a free (unpaid) rank refunds 0, never an invented price")
	# Unknown future nodes are preserved and never refunded.
	var future := _rich({&"gunslinger": 5})
	future.economy.spend_points(&"gunslinger", 1)
	future.skill_trees.set_node(&"gunslinger", &"gunslinger.weapon_damage", 1, 1)
	future.skill_trees.set_node(&"gunslinger", &"gunslinger.active.dust_devil", 2, 3)
	var mixed := TreeRules.respec(future, &"gunslinger")
	check(bool(mixed.ok) and int(mixed.refund) == 1 and future.skill_trees.rank(&"gunslinger", &"gunslinger.active.dust_devil") == 2
		and future.skill_trees.paid(&"gunslinger", &"gunslinger.active.dust_devil") == 3,
		"an unknown node stays exactly as stored and is not refunded")
	# Overflow / beyond-earned refunds are refused unchanged.
	var forged := _rich({&"gunslinger": 3})
	forged.skill_trees.set_node(&"gunslinger", &"gunslinger.walk_speed", 1, 50)
	var forged_text := ProfileCodec.encode(forged)
	var refused := TreeRules.respec(forged, &"gunslinger")
	check(not bool(refused.ok) and StringName(refused.reason) == TreeRules.REASON_REFUND_OVERFLOW
		and ProfileCodec.encode(forged) == forged_text, "a ledger claiming more than was ever earned is refused unchanged")
	var ceiling := ProfileData.create(local)
	ceiling.economy.characters["gunslinger"] = {"points": Economy.MAX_VALUE - 2, "points_earned": Economy.MAX_VALUE, "units": 0}
	ceiling.skill_trees.set_node(&"gunslinger", &"gunslinger.weapon_damage", 1, 3)
	var ceiling_text := ProfileCodec.encode(ceiling)
	check(not bool(TreeRules.respec(ceiling, &"gunslinger").ok) and ProfileCodec.encode(ceiling) == ceiling_text,
		"a refund that would not fit the spendable bound is refused, never clipped")
	var huge := ProfileData.create(local)
	huge.economy.characters["gunslinger"] = {"points": 0, "points_earned": Economy.MAX_VALUE, "units": 0}
	huge.skill_trees.set_node(&"gunslinger", &"gunslinger.weapon_damage", 1, Trees.MAX_PAID)
	huge.skill_trees.set_node(&"gunslinger", &"gunslinger.walk_speed", 1, Trees.MAX_PAID)
	check(StringName(TreeRules.respec_preview(huge, &"gunslinger").reason) == TreeRules.REASON_REFUND_OVERFLOW,
		"a ledger sum beyond the economy bound is refused (finite bounds)")
	check(TreeRules.respec_preview(null, &"gunslinger").reason == TreeRules.REASON_UNKNOWN_CHARACTER
		and TreeRules.respec_preview(forged, &"future_hero").reason == TreeRules.REASON_UNKNOWN_CHARACTER,
		"unknown profiles / characters are refused")
	# Economy primitives keep their invariants.
	var wallet := _rich({&"gunslinger": 2})
	check(not wallet.economy.spend_points(&"gunslinger", 3) and not wallet.economy.spend_points(&"gunslinger", 0)
		and not wallet.economy.spend_points(&"nobody", 1) and wallet.economy.points(&"gunslinger") == 2,
		"spend_points refuses overdraft, zero and unknown characters")
	check(not wallet.economy.refund_points(&"gunslinger", 1) and wallet.economy.refund_points(&"gunslinger", 0),
		"refund_points never lifts points above points_earned")


# ------------------------------------------------------------------- codec --

func _test_codec() -> void:
	var profile := _rich({&"gunslinger": 12, &"future_hero": 2})
	TreeRules.purchase(profile, &"gunslinger", &"gunslinger.weapon_damage")
	TreeRules.purchase(profile, &"gunslinger", &"gunslinger.ultimate.sun_lance")
	profile.skill_trees.set_node(&"future_hero", &"future_hero.weapon_damage", 2, 3)
	profile.skill_trees.retained["ultimate.titan_scythe"] = Trees.RETAINED_IMPORTED
	var text := ProfileCodec.encode(profile)
	var parsed: Dictionary = JSON.parse_string(text)
	# CHANGED CONTRACT (shared progression, then passive loadouts): the root schema is 5 (shared
	# section, then passive loadouts); the skill tree section itself is
	# unchanged (version 1).
	check(int(parsed.schema_version) == 5 and parsed.skill_trees is Dictionary and int(parsed.skill_trees.version) == 1,
		"schema 5 with the unchanged versioned skill tree section")
	check(int(parsed.economy.version) == Economy.VERSION, "the economy section version is unchanged (1)")
	var copy := _decode(text)
	check(copy != null and copy.equals(profile), "the tree round-trips exactly")
	check(copy != null and copy.skill_trees.rank(&"future_hero", &"future_hero.weapon_damage") == 2
		and copy.skill_trees.has_retained(&"ultimate.titan_scythe"), "unknown characters and retained rights survive")
	check(copy != null and UltimateRules.is_purchased(copy, &"sun_lance") and copy.economy.points(&"gunslinger") == 5,
		"the purchase and its debit reload together")
	var bad_cases := {
		"missing section": func(data: Dictionary) -> void: data.erase("skill_trees"),
		"older section version 0": func(data: Dictionary) -> void: data.skill_trees.version = 0,
		"string section version": func(data: Dictionary) -> void: data.skill_trees.version = "1",
		"fractional section version": func(data: Dictionary) -> void: data.skill_trees.version = 1.5,
		"rank 0": func(data: Dictionary) -> void: data.skill_trees.characters.gunslinger["gunslinger.weapon_damage"].rank = 0,
		"rank above the bound": func(data: Dictionary) -> void: data.skill_trees.characters.gunslinger["gunslinger.weapon_damage"].rank = Trees.MAX_RANK + 1,
		"negative paid": func(data: Dictionary) -> void: data.skill_trees.characters.gunslinger["gunslinger.weapon_damage"].paid = -1,
		"fractional paid": func(data: Dictionary) -> void: data.skill_trees.characters.gunslinger["gunslinger.weapon_damage"].paid = 1.5,
		"paid above the economy bound": func(data: Dictionary) -> void: data.skill_trees.characters.gunslinger["gunslinger.weapon_damage"].paid = Trees.MAX_PAID + 1,
		"extra node field": func(data: Dictionary) -> void: data.skill_trees.characters.gunslinger["gunslinger.weapon_damage"]["bonus"] = 9,
		"bad node id": func(data: Dictionary) -> void: data.skill_trees.characters.gunslinger["Bad Node"] = {"rank": 1, "paid": 0},
		"bad character id": func(data: Dictionary) -> void: data.skill_trees.characters["Bad Hero"] = {},
		"bad retained provenance": func(data: Dictionary) -> void: data.skill_trees.retained["ultimate.crossfire"] = "bought",
		"bad migration marker": func(data: Dictionary) -> void: data.skill_trees.migration = {"from_schema": 7},
		"characters not an object": func(data: Dictionary) -> void: data.skill_trees.characters = [],
	}
	for label: String in bad_cases:
		var data: Dictionary = JSON.parse_string(text)
		(bad_cases[label] as Callable).call(data)
		var result := ProfileCodec.decode(JSON.stringify(data), local)
		check(int(result.status) == ProfileCodec.Status.INVALID and result.profile == null,
			"a malformed tree invalidates the file (backup recovery): " + label)
	var future := ProfileCodec.decode(_future_tree_text(profile), local)
	check(int(future.status) == ProfileCodec.Status.FUTURE_SCHEMA and future.profile == null,
		"a NEWER tree section version is FUTURE_SCHEMA (never INVALID, never interpreted)")
	var foreign := ProfileCodec.decode(_future_tree_text(profile).replace("\"kind\": \"local\"", "\"kind\": \"steam\""), local)
	check(int(foreign.status) == ProfileCodec.Status.FOREIGN_OWNER, "the owner check comes first (foreign wins)")
	var both: Dictionary = JSON.parse_string(_future_tree_text(profile))
	both.economy.coins = -5
	check(int(ProfileCodec.decode(JSON.stringify(both), local).status) == ProfileCodec.Status.FUTURE_SCHEMA,
		"a newer tree section is never mistaken for damage of another section")
	# A genuinely NEWER root: built from the parsed current file with
	# SCHEMA_VERSION + 1 (the current writer already emits SCHEMA_VERSION, so
	# a text replace of an older number would leave a current file).
	var root_data: Dictionary = JSON.parse_string(text)
	check(int(root_data.schema_version) == ProfileCodec.SCHEMA_VERSION, "the encoded text is the current root schema")
	root_data.schema_version = ProfileCodec.SCHEMA_VERSION + 1
	var root_future_result := ProfileCodec.decode(JSON.stringify(root_data), local)
	check(int(root_future_result.status) == ProfileCodec.Status.FUTURE_SCHEMA and root_future_result.profile == null,
		"a newer root schema too")
	root_data.economy.coins = -5
	check(int(ProfileCodec.decode(JSON.stringify(root_data), local).status) == ProfileCodec.Status.FUTURE_SCHEMA,
		"a newer root schema is never mistaken for damage of a section")


# --------------------------------------------------------------- migration --

func _test_migration() -> void:
	# A schema-2 profile with economy values, a receipt and unknown data.
	var old := ProfileData.create(local)
	old.economy.credit_coins(3502)
	old.economy.credit_units(&"gunslinger", 15 * Economy.POINT_UNITS + 570)
	old.economy.credit_units(&"future_hero", 900)
	old.economy.credit_coin_seconds(4)
	old.economy.migration = {"from_schema": 1, "coins": 3350, "legacy_mastery_xp": {"gunslinger": 3100, "desert_reaper": 250},
		"ultimates": {"ultimate.gravity_core": "legacy_mastery_level"}}
	old.add_to_set(&"boss_victory_characters", &"scattergunner")
	old.add_to_set(&"survival_victory_characters", &"desert_reaper")
	old.grant_unlock(&"ultimate.dragon_breath")
	old.grant_unlock(&"future.unlock")
	old.add_counter(&"runs_completed", 12)
	var v2 := _v2_text(old)
	check(not v2.contains("skill_trees") and v2.contains("\"schema_version\": 2"), "the fixture is a real schema-2 file")
	var migrated := _decode(v2)
	check(migrated != null, "a schema-2 file decodes")
	if migrated == null:
		return
	check(_economy_json(ProfileCodec.encode(migrated)) == _economy_json(v2),
		"the whole economy section (Coins, points, earned, remainders, receipt) is value-identical")
	check(migrated.economy.coins == 3502 and migrated.economy.points(&"gunslinger") == 15
		and migrated.economy.units(&"gunslinger") == 570 and migrated.economy.coin_seconds == 4,
		"wallet, points and fractions unchanged")
	var retained := migrated.skill_trees.retained
	check(String(retained.get("ultimate.dragon_breath", "")) == Trees.RETAINED_RECORDED, "a recorded grant -> retained (recorded)")
	check(String(retained.get("ultimate.gravity_core", "")) == Trees.RETAINED_IMPORTED, "a P1 receipt right -> retained (imported)")
	check(String(retained.get("ultimate.crossfire", "")) == Trees.RETAINED_BOSS_BRIDGE,
		"verified Scattergunner boss evidence -> the first option retained (boss bridge)")
	check(String(retained.get("ultimate.titan_scythe", "")) == Trees.RETAINED_BOSS_BRIDGE,
		"a verified Reaper Survival win -> Titan Scythe retained")
	check(not retained.has("ultimate.last_harvest") and not retained.has("ultimate.sun_lance"),
		"no evidence, no right (Last Harvest, Sun Lance)")
	check(retained.size() == 4 and int(migrated.skill_trees.migration.from_schema) == 2, "exactly four rights, marked from schema 2")
	for ultimate_id: StringName in [&"dragon_breath", &"gravity_core", &"crossfire", &"titan_scythe"]:
		check(UltimateRules.is_owned(migrated, ultimate_id) and UltimateRules.is_retained(migrated, ultimate_id),
			"%s stays owned as retained after the bridge is retired" % ultimate_id)
	check(not UltimateRules.is_owned(migrated, &"sun_lance") and not UltimateRules.is_owned(migrated, &"last_harvest"),
		"nothing else is owned")
	check(migrated.unlocks.size() == old.unlocks.size() and migrated.has_unlock(&"future.unlock")
		and migrated.get_counter(&"runs_completed") == 12 and migrated.set_has(&"boss_victory_characters", &"scattergunner"),
		"generic data (unlocks, counters, sets) is preserved unchanged")
	check(migrated.skill_trees.characters.is_empty(), "no paid node is invented")
	var again := _decode(v2)
	check(again != null and again.equals(migrated), "decoding the same schema-2 copy twice is identical")
	var resaved := _decode(ProfileCodec.encode(migrated))
	check(resaved != null and resaved.equals(migrated), "the schema-3 save round-trips without a second migration")
	TreeMigration.migrate_to_v3(resaved, 2)
	check(resaved.equals(migrated), "a second migration call changes nothing")
	# Second option: boss evidence alone NEVER retains it.
	var second_only := ProfileData.create(local)
	second_only.add_to_set(&"boss_victory_characters", &"gunslinger")
	var second_migrated := _decode(_v2_text(second_only))
	check(second_migrated != null and second_migrated.skill_trees.has_retained(&"ultimate.sun_lance")
		and not second_migrated.skill_trees.has_retained(&"ultimate.gravity_core"), "boss evidence retains only the first option")
	# Aggregates prove nothing.
	var aggregate := ProfileData.create(local)
	aggregate.add_counter(&"scheduled_bosses_defeated", 40)
	aggregate.economy.credit_coins(999999)
	var aggregate_migrated := _decode(_v2_text(aggregate))
	check(aggregate_migrated != null and aggregate_migrated.skill_trees.retained.is_empty(),
		"the global boss count and Coins retain nothing")
	# Full generic unlock map: the first option via boss evidence still retained.
	var crowded := ProfileData.create(local)
	for index in range(ProfileData.MAX_RECORDS):
		crowded.grant_unlock(StringName("future.unlock_%03d" % index))
	for character_id in CHARACTER_IDS:
		crowded.add_to_set(&"boss_victory_characters", character_id)
	var crowded_migrated := _decode(_v2_text(crowded))
	check(crowded_migrated != null and crowded_migrated.unlocks.size() == ProfileData.MAX_RECORDS
		and crowded_migrated.skill_trees.retained.size() == 3, "a full 256-id map: the three first options retained via the bridge")
	# Schema 1 DIRECTLY: the mastery-migration credit first, then the tree snapshot.
	var v1 := _v1_text({"mastery_xp.gunslinger": 3000, "mastery_xp.scattergunner": 100, "mastery_xp.future_hero": 5},
		{"boss_victory_characters": ["desert_reaper"]})
	var direct := _decode(v1)
	check(direct != null and direct.economy.coins == 3100 and direct.economy.points(&"gunslinger") == 15
		and direct.economy.units(&"scattergunner") == 900, "schema 1: 1 XP = 1 Coin, 200 XP = 1 point of the SAME character")
	check(direct != null and direct.get_counter(&"mastery_xp.future_hero") == 5, "a foreign mastery counter stays untouched")
	check(direct != null and direct.skill_trees.has_retained(&"ultimate.gravity_core")
		and direct.skill_trees.has_retained(&"ultimate.titan_scythe") and int(direct.skill_trees.migration.from_schema) == 1,
		"schema 1: the P1 rights (level 5, boss evidence) are retained, marked from schema 1")
	check(direct != null and not direct.skill_trees.has_retained(&"ultimate.dragon_breath"), "100 XP retains nothing")
	var direct_again := _decode(v1)
	check(direct_again != null and direct_again.equals(direct), "deterministic: the receipt and credits never run twice")
	var direct_saved := _decode(ProfileCodec.encode(direct))
	check(direct_saved != null and direct_saved.equals(direct) and direct_saved.economy.coins == 3100,
		"a saved schema-3 copy reloads without re-crediting")
	# The largest valid legacy file + full unknown map + evidence for all.
	var unknowns := {}
	for index in range(ProfileData.MAX_RECORDS):
		unknowns["future.unlock_%03d" % index] = index + 1
	var big := _decode(_v1_text({"mastery_xp.gunslinger": 3000, "mastery_xp.scattergunner": 3000,
		"mastery_xp.desert_reaper": 3000}, {"boss_victory_characters": ["desert_reaper", "gunslinger", "scattergunner"]}, unknowns))
	check(big != null and big.unlocks == unknowns, "all 256 unknown unlock ids are preserved")
	var six := big != null
	for ultimate_id in UltimateCatalog.ids():
		six = six and big.skill_trees.has_retained(UltimateCatalog.unlock_id(ultimate_id)) and UltimateRules.is_owned(big, ultimate_id)
	check(six, "all six legacy rights are retained (the P1 receipt fallback preserved)")
	var big_copy: ProfileData = _decode(ProfileCodec.encode(big)) if big != null else null
	check(big_copy != null and big_copy.equals(big) and ProfileCodec.encode(big).to_utf8_buffer().size() < ProfileStore.MAX_BYTES,
		"the crowded veteran reloads unchanged inside the file bound")
	var maxed := _decode(_v1_text({"mastery_xp.gunslinger": ProfileData.MAX_VALUE, "mastery_xp.scattergunner": ProfileData.MAX_VALUE,
		"mastery_xp.desert_reaper": ProfileData.MAX_VALUE}))
	check(maxed != null and maxed.economy.coins == 3000000000 and maxed.economy.points(&"desert_reaper") == 5000000,
		"3 x 1,000,000,000 XP = exactly 3,000,000,000 Coins and 5,000,000 points each (no cap, no inflation)")
	check(maxed != null and maxed.skill_trees.retained.size() == 3, "level-5 XP retains the three second options")
	# A fresh schema-3 profile: boss evidence never gifts anything.
	var fresh := ProfileData.create(local)
	fresh.add_to_set(&"boss_victory_characters", &"gunslinger")
	fresh.add_to_set(&"survival_victory_characters", &"desert_reaper")
	var fresh_copy := _decode(ProfileCodec.encode(fresh))
	check(fresh_copy != null and not fresh_copy.skill_trees.has_migration() and fresh_copy.skill_trees.retained.is_empty(),
		"a schema-3 file is never snapshotted again")
	check(fresh_copy != null and not UltimateRules.is_owned(fresh_copy, &"sun_lance")
		and not UltimateRules.is_owned(fresh_copy, &"titan_scythe"), "new boss evidence on schema 3 gifts no Ultimate")
	check(TreeMigration.legacy_ids().size() == 6 and TreeMigration.provenance_for(fresh, &"future_option").is_empty(),
		"the frozen history names exactly the six old Ultimates")


# ------------------------------------------------------------------- store --

func _test_store() -> void:
	var source := _rich({&"gunslinger": 20})
	source.grant_unlock(&"ultimate.sun_lance")
	source.revision = 7
	var store := MemoryProfileStore.new(local)
	var primary := store.path_of(ProfileStore.Copy.PRIMARY)
	var backup := store.path_of(ProfileStore.Copy.BACKUP)
	var temp := store.path_of(ProfileStore.Copy.TEMP)
	store.files[primary] = _v2_text(source)
	var loaded := store.load_profile()
	var profile: ProfileData = loaded.profile
	check(int(loaded.status) == ProfileStore.LoadStatus.LOADED and profile.skill_trees.has_retained(&"ultimate.sun_lance"),
		"a schema-2 primary loads migrated")
	check(store.writes == 0 and String(store.files[primary]).contains("\"schema_version\": 2"), "loading never writes")
	profile.revision += 1
	# CHANGED CONTRACT (shared progression, then passive loadouts): the current writer is schema 5.
	check(store.save_profile(profile) == OK and String(store.files[primary]).contains("\"schema_version\": 5")
		and String(store.files.get(backup, "")).contains("\"schema_version\": 2"), "the next save writes schema 5; schema 2 is the backup")
	check(store.load_profile().profile.equals(profile), "the newest copy wins and equals memory")
	# A newer TREE section in any copy is read-only.
	var older := profile.duplicate_profile()
	older.revision = 3
	var newer_game := profile.duplicate_profile()
	newer_game.revision = 40
	var future_text := _future_tree_text(newer_game)
	for copy: ProfileStore.Copy in [ProfileStore.Copy.PRIMARY, ProfileStore.Copy.TEMP, ProfileStore.Copy.BACKUP]:
		var label: String = ProfileStore.Copy.keys()[copy]
		var guarded := MemoryProfileStore.new(local)
		guarded.files[guarded.path_of(copy)] = future_text
		var older_copy := ProfileStore.Copy.BACKUP if copy != ProfileStore.Copy.BACKUP else ProfileStore.Copy.PRIMARY
		guarded.files[guarded.path_of(older_copy)] = ProfileCodec.encode(older)
		var before_files := guarded.files.duplicate()
		var guarded_load := guarded.load_profile()
		check(int(guarded_load.status) == ProfileStore.LoadStatus.FUTURE_SCHEMA
			and (guarded_load.profile as ProfileData).revision == 3, "%s: a newer tree section makes the profile read-only" % label)
		var attempt := (guarded_load.profile as ProfileData).duplicate_profile()
		attempt.revision = 41
		TreeRules.purchase(attempt, &"gunslinger", &"gunslinger.weapon_damage")
		check(guarded.save_profile(attempt) != OK and guarded.writes == 0 and guarded.files == before_files
			and guarded.quarantined == 0, "%s: never quarantined or overwritten" % label)
	# Failure injection around a purchase: the disk is all-before or all-after.
	var earned := 20
	var faulty := FaultyStore.new(local)
	var base := _rich({&"gunslinger": earned})
	base.revision = 2
	faulty.files[faulty.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(base)
	var memory: ProfileData = faulty.load_profile().profile
	TreeRules.purchase(memory, &"gunslinger", &"gunslinger.weapon_damage")
	TreeRules.purchase(memory, &"gunslinger", &"gunslinger.ultimate.sun_lance")
	faulty.fail_writes = true
	memory.revision += 1
	check(faulty.save_profile(memory) != OK, "an injected write failure fails the save")
	var disk: ProfileData = faulty.load_profile().profile
	check(disk.skill_trees.node_count(&"gunslinger") == 0 and disk.economy.points(&"gunslinger") == earned,
		"after a failed write the disk is ALL-BEFORE (no charge, no node)")
	faulty.fail_writes = false
	faulty.truncate_next_write = true
	memory.revision += 1
	check(faulty.save_profile(memory) != OK and _consistent(faulty.load_profile().profile, &"gunslinger", earned)
		and faulty.load_profile().profile.skill_trees.node_count(&"gunslinger") == 0, "a truncated write never replaces the verified copy")
	# Interrupted promotion: temp holds the verified AFTER state.
	faulty.rename_calls = 0
	faulty.fail_rename_call = 2
	memory.revision += 1
	check(faulty.save_profile(memory) != OK and faulty.files.has(faulty.path_of(ProfileStore.Copy.TEMP)),
		"a failed promotion leaves the verified temp")
	var recovered := faulty.load_profile()
	var after: ProfileData = recovered.profile
	check(int(recovered.status) == ProfileStore.LoadStatus.RECOVERED and after.skill_trees.rank(&"gunslinger", &"gunslinger.ultimate.sun_lance") == 1
		and after.economy.points(&"gunslinger") == earned - 7, "recovery yields ALL-AFTER (node and debit together)")
	check(_consistent(after, &"gunslinger", earned), "points + ledger == earned after recovery")
	faulty.fail_rename_call = -1
	memory.revision += 1
	check(faulty.save_profile(memory) == OK and faulty.load_profile().profile.equals(memory), "the retry promotes the same state once")
	# Respec around failures: never a double refund.
	TreeRules.respec(memory, &"gunslinger")
	faulty.fail_writes = true
	memory.revision += 1
	check(faulty.save_profile(memory) != OK and faulty.load_profile().profile.economy.points(&"gunslinger") == earned - 7,
		"a failed respec save leaves the paid state on disk (all-before)")
	faulty.fail_writes = false
	memory.revision += 1
	check(faulty.save_profile(memory) == OK and faulty.load_profile().profile.economy.points(&"gunslinger") == earned,
		"the retried respec refunds once")
	memory.revision += 1
	check(faulty.save_profile(memory) == OK and faulty.load_profile().profile.economy.points(&"gunslinger") == earned
		and _consistent(faulty.load_profile().profile, &"gunslinger", earned), "saving again never refunds twice")
	store.files.erase(temp)


# ----------------------------------------------------------------- service --

func _test_service() -> void:
	var store := MemoryProfileStore.new(local)
	var seed_profile := _rich({&"gunslinger": 30, &"desert_reaper": 4})
	seed_profile.economy.credit_coins(500)
	seed_profile.revision = 1
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(seed_profile)
	var granted: Array[StringName] = []
	var listener := func(unlock_id: StringName) -> void: granted.append(unlock_id)
	gp.unlock_granted.connect(listener)
	gp.begin_debug_lease({"store": store, "notifications": true})
	check(gp.skill_tree_block_reason() == &"", "between runs: tree actions allowed")
	var view: Dictionary = gp.get_skill_tree_view(&"gunslinger")
	# CHANGED CONTRACT (Sentinel Revolvers): Sentinel Revolvers is a sixth Gunslinger node.
	# CHANGED CONTRACT (character base stats): + Vitality / Armour / Fortune (nine nodes),
	# a fourth branch "Survival" and the truthful full total 56.
	check(int(view.points) == 30 and (view.nodes as Array).size() == 9 and int(view.tree_cost) == 56
		and (view.branches as Array).size() == 4,
		"the view: points, nine nodes (Sentinel Revolvers + three base stats), four branches, total 56")
	var reaper_view: Dictionary = gp.get_skill_tree_view(&"desert_reaper")
	# CHANGED CONTRACT (Phantom Executioner): the Reaper view also lists the
	# second passive node LAST (ten nodes, total 64); the earlier nine keep
	# their exact order.
	var reaper_nodes: Array = reaper_view.nodes
	var reaper_order: Array[StringName] = []
	for item: Variant in reaper_nodes:
		reaper_order.append(StringName((item as Dictionary).get("id", &"")))
	var expected_order: Array[StringName] = []
	for entry in TreeCatalog.all_nodes_for(&"desert_reaper"):
		expected_order.append(StringName(entry.id))
	check(reaper_nodes.size() == 10 and int(reaper_view.tree_cost) == 64 and reaper_order == expected_order
		and reaper_order[5] == &"desert_reaper.passive.warden_blades"
		and reaper_order[9] == &"desert_reaper.passive.phantom_executioner",
		"the Reaper view has ten nodes (both passives and base stats included), Phantom Executioner last, total 64")
	var writes := store.writes
	var bought: Dictionary = gp.purchase_skill_node(&"gunslinger", &"gunslinger.weapon_damage")
	check(bool(bought.ok) and bool(bought.saved) and store.writes > writes, "an accepted purchase is saved at once")
	var ult: Dictionary = gp.purchase_skill_node(&"gunslinger", &"gunslinger.ultimate.sun_lance")
	check(bool(ult.ok) and StringName(ult.ultimate) == &"sun_lance" and bool(gp.is_ultimate_unlocked(&"sun_lance")),
		"the bought Ultimate is owned at once")
	check(gp.resolve_ultimate(&"gunslinger", &"sun_lance") == &"sun_lance", "the loadout gate accepts the purchased option")
	check(gp.resolve_ultimate(&"scattergunner", &"sun_lance") == &"" and gp.resolve_ultimate(&"gunslinger", &"crossfire") == &""
		and gp.resolve_ultimate(&"gunslinger", &"gravity_core") == &"", "cross-character / locked requests stay NONE")
	check(granted.is_empty() and int(gp.ultimates_unlocked) == 0 and not (gp.banner.announced as Dictionary).has(&"ultimate.sun_lance"),
		"a purchase announces no grant notice")
	var views: Array = gp.get_ultimate_views(&"gunslinger")
	check(StringName(views[0].source) == &"purchased" and StringName(views[1].source) == &"" and LocText.is_descriptor(views[1].hint),
		"Ultimate views report provenance and a Skill Tree hint")
	check(int(gp.get_wallet_view(&"gunslinger").coins) == 500 and int(gp.get_wallet_view(&"gunslinger").points) == 23,
		"Coins untouched; 7 points spent")
	var refusal: Dictionary = gp.purchase_skill_node(&"gunslinger", &"gunslinger.ultimate.sun_lance")
	check(not bool(refusal.ok) and StringName(refusal.reason) == TreeRules.REASON_OWNED and not bool(refusal.saved),
		"a refusal is reported as such (nothing saved)")
	# Run snapshot isolation.
	var build: TreeBuild = gp.capture_run_build(&"gunslinger")
	check(is_equal_approx(build.damage_multiplier(), 1.02), "the run snapshot reflects Weapon Damage rank 1")
	gp.purchase_skill_node(&"gunslinger", &"gunslinger.weapon_damage")
	check(is_equal_approx(build.damage_multiplier(), 1.02) and is_equal_approx(gp.capture_run_build(&"gunslinger").damage_multiplier(), 1.04),
		"a later purchase never changes a captured snapshot; a new capture sees it")
	check((gp.capture_run_build(&"desert_reaper") as TreeBuild).is_neutral(), "another character's snapshot stays neutral")
	# Active run gate (playing, paused, choices, travel, SECURED: ACTIVE).
	var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "eligible": true})
	var during := ProfileCodec.encode(gp.get_profile())
	check(gp.skill_tree_block_reason() == RUN_ACTIVE, "an ACTIVE run closes the tree")
	var blocked: Dictionary = gp.purchase_skill_node(&"gunslinger", &"gunslinger.walk_speed")
	var blocked_respec: Dictionary = gp.respec_skill_tree(&"gunslinger")
	check(not bool(blocked.ok) and StringName(blocked.reason) == RUN_ACTIVE and not bool(blocked_respec.ok)
		and ProfileCodec.encode(gp.get_profile()) == during, "purchase and respec are refused during a run (zero mutation)")
	run.finish({"victory": false, "kills": 0, "elapsed": 1.0})
	check(gp.skill_tree_block_reason() == &"", "RESULT ends the run: the tree is open between runs again")
	# Respec + selection sanitizing.
	session.set_ultimate(0, &"sun_lance")
	var preview: Dictionary = gp.preview_skill_tree_respec(&"gunslinger")
	check(bool(preview.ok) and int(preview.refund) == 9, "the respec preview states the exact refund (9)")
	var reset: Dictionary = gp.respec_skill_tree(&"gunslinger")
	check(bool(reset.ok) and int(reset.refund) == 9 and bool(reset.saved) and int(gp.get_wallet_view(&"gunslinger").points) == 30,
		"the free respec refunds 9 and is saved")
	check(session.get_ultimate(0) == &"" and not bool(gp.is_ultimate_unlocked(&"sun_lance")),
		"the paid, selected Sun Lance is removed and the selection becomes NONE (no auto-equip)")
	check(not bool(gp.respec_skill_tree(&"gunslinger").ok) and int(gp.get_wallet_view(&"gunslinger").points) == 30,
		"a repeated respec pays nothing")
	# Retained rights stay selected after a respec.
	gp.get_profile().skill_trees.retained["ultimate.gravity_core"] = Trees.RETAINED_IMPORTED
	gp.purchase_skill_node(&"gunslinger", &"gunslinger.walk_speed")
	session.set_ultimate(0, &"gravity_core")
	gp.respec_skill_tree(&"gunslinger")
	check(session.get_ultimate(0) == &"gravity_core" and bool(gp.is_ultimate_unlocked(&"gravity_core")),
		"a retained selected Ultimate stays selected and owned after a respec")
	var retained_buy: Dictionary = gp.purchase_skill_node(&"gunslinger", &"gunslinger.ultimate.gravity_core")
	check(StringName(retained_buy.reason) == TreeRules.REASON_RETAINED, "and can never be bought again")
	# Reload: every change persisted exactly once.
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})
	check(int(gp.get_wallet_view(&"gunslinger").points) == 30 and int(gp.get_wallet_view(&"gunslinger").coins) == 500
		and gp.get_profile().skill_trees.node_count(&"gunslinger") == 0, "a reload restores the same state")
	gp.end_debug_lease()
	# Accepted-pending-save: a failing store.
	var faulty := FaultyStore.new(local)
	faulty.files[faulty.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(seed_profile)
	gp.begin_debug_lease({"store": faulty})
	faulty.fail_writes = true
	var pending: Dictionary = gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.shard_radius")
	check(bool(pending.ok) and not bool(pending.saved) and int(gp.state) == 2, "accepted but unsaved: SAVE_FAILED, reported")
	check(bool(gp.get_skill_tree_view(&"desert_reaper").save_failed) and int(gp.get_wallet_view(&"desert_reaper").points) == 3,
		"the accepted change stays in memory and the view says it is unsaved")
	check(int(gp.skill_tree_unsaved) >= 1, "counted as unsaved")
	faulty.fail_writes = false
	check(gp.flush_now() and int(gp.state) == 1, "the retry saves the accepted change")
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": faulty})
	check(gp.get_profile().skill_trees.rank(&"desert_reaper", &"desert_reaper.shard_radius") == 1
		and int(gp.get_wallet_view(&"desert_reaper").points) == 3, "the retried save holds node and debit together")
	gp.end_debug_lease()
	# Read-only profiles (newer tree section, foreign owner).
	var future_store := MemoryProfileStore.new(local)
	future_store.files[future_store.path_of(ProfileStore.Copy.PRIMARY)] = _future_tree_text(seed_profile)
	gp.begin_debug_lease({"store": future_store})
	check(bool(gp.is_read_only()) and gp.skill_tree_block_reason() == READ_ONLY, "a newer tree section: read-only")
	var ro: Dictionary = gp.purchase_skill_node(&"gunslinger", &"gunslinger.weapon_damage")
	check(not bool(ro.ok) and StringName(ro.reason) == READ_ONLY and future_store.writes == 0,
		"purchases are refused and nothing is written")
	check(not bool(gp.respec_skill_tree(&"gunslinger").ok) and future_store.writes == 0, "respec too")
	gp.end_debug_lease()
	var foreign_store := MemoryProfileStore.new(local)
	foreign_store.files[foreign_store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(seed_profile).replace(
		"\"kind\": \"local\"", "\"kind\": \"steam\"")
	gp.begin_debug_lease({"store": foreign_store})
	check(not bool(gp.purchase_skill_node(&"gunslinger", &"gunslinger.weapon_damage").ok) and foreign_store.writes == 0,
		"a foreign profile is never changed")
	gp.end_debug_lease()
	gp.unlock_granted.disconnect(listener)
	check(int(gp.get_wallet_view(&"gunslinger").points) == 0, "ending the leases restores the previous (empty) profile")
