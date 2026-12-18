extends SceneTree

# ---------------------------------------------------------------------------
# BASE STATS CORE: character base stats WITHOUT gameplay scenes
# (docs/ARCHITECTURE.md "Character base stats"). Headless.
#
#
#   profiles  the three shipped CharacterDefinition profiles (exact HP, m/s,
#             armour, luck), stable IDs and menu order unchanged, the plain
#             base_stat_profile() copy, neutral script defaults
#   catalog   three base-stat nodes per character: ids, kind, branch, tier,
#             incremental costs, rank TOTALS, prerequisites, the Survival
#             branch, 56 SP full tree (38 + 18), unchanged five-node core shape / order
#   rules     purchase order and refusals (prerequisite, maxed, foreign,
#             insufficient), other characters' points untouched, full tree
#             to 56 SP, exact respec refund, old-save codec preservation,
#             abusive rank sanitizing
#   snapshot  build_for with the real base profile: exact max HP / walking /
#             armour / luck for every character and rank, the cap, the plain
#             immutable snapshot (later profile / definition / dictionary
#             edits never change it), sanitizing of invalid values, neutral
#   runstate  bind_character_stats (once, full HP, refused after a hit), the
#             ONE armour mitigation (30 at 10 % -> 27, the 50 % cap, invalid
#             armour neutral, fractions never kill early, infection / Cure /
#             immunity unchanged), fixed 25 HP heals capped at the new max
#   luck      LuckRoll: chance formula, luck 0 = the EXACT legacy integer
#             draw, positive luck = ONE randf on the same stream (seeded
#             duplicate generator decides the expected answer), threshold
#             boundaries, cap at 1, invalid luck neutral, both channels'
#             roll_hits wrappers, the Medkit's fractional 0.5 % (one randf,
#             never truncated; 0.7 % at the 40 % maximum) next to whole-number
#             overrides that keep the legacy draw
#   texts     every new source message is an exact msgid of EN / DE / PL
#             (real PO parse with canonical double-quoted escaping, five
#             parser controls); the stat text shows base vs effective
#             values with locale decimal commas
#
# Each section prints "SECTION <name>" and "SECTION <name> checks=N"; a section
# below its minimum fails as "FAIL: SECTION INCOMPLETE". Summary:
# "BASE STATS CORE checks=N failures=M sections=K/7".
#
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/base_stats_core.gd
# The persistence leases are taken first; the real input / locale / audio /
# progress files are compared by SHA-256.
# ---------------------------------------------------------------------------

const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const TreeCatalog := preload("res://scripts/progression/skill_trees/skill_tree_catalog.gd")
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const TreeRules := preload("res://scripts/progression/skill_trees/skill_tree_rules.gd")
const TreeBuild := preload("res://scripts/progression/skill_trees/skill_tree_build.gd")
const Economy := preload("res://scripts/progression/profiles/profile_economy.gd")
const LuckRoll := preload("res://scripts/characters/luck_roll.gd")
const StatText := preload("res://scripts/ui/menus/character_stat_text.gd")
const MEDKIT_CONTROLLER := "res://scripts/medkits/medkit_drop_controller.gd"
const COIN_CONTROLLER := "res://scripts/coins/coin_drop_controller.gd"
const RUN_RULES := "res://data/run/standard_run_rules.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
# The binding base-stat table (docs/ARCHITECTURE.md "Character base stats"): id -> [index, max HP, walk m/s, armour, luck].
const PROFILES := {
	&"gunslinger": [0, 100.0, 8.0, 0.0, 0.10],
	&"desert_reaper": [1, 110.0, 8.5, 0.0, 0.0],
	&"scattergunner": [2, 120.0, 7.5, 0.10, 0.0],
}
# Every minimum is the section's FULL unconditional check count (counted from
# the code below; never lowered).
const SECTION_MINIMUMS := {"profiles": 32, "catalog": 45, "rules": 38, "snapshot": 42, "runstate": 38, "luck": 34,
	"texts": 17}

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


func near(a: float, b: float, tolerance: float = 0.000001) -> bool:
	return absf(a - b) <= tolerance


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
	gp.begin_debug_lease({"store": MemoryProfileStore.new(local)})
	gl.set_locale_now("en")
	begin_section("profiles")
	_test_profiles()
	end_section()
	begin_section("catalog")
	_test_catalog()
	end_section()
	begin_section("rules")
	_test_rules()
	end_section()
	begin_section("snapshot")
	_test_snapshot()
	end_section()
	begin_section("runstate")
	_test_runstate()
	end_section()
	begin_section("luck")
	_test_luck()
	end_section()
	begin_section("texts")
	_test_texts()
	end_section()
	gl.set_locale_now("en")
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	await create_timer(0.2, true, false, true).timeout
	print("BASE STATS CORE checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _rich(points_by_character: Dictionary) -> ProfileData:
	var profile := ProfileData.create(local)
	for key: Variant in points_by_character:
		profile.economy.credit_units(StringName(key), int(points_by_character[key]) * Economy.POINT_UNITS)
	return profile


func _id(character_id: StringName, suffix: String) -> StringName:
	return TreeCatalog.node_id(character_id, suffix)


func _base_of(character_id: StringName) -> Dictionary:
	var row: Array = PROFILES[character_id]
	return CHARACTERS.get_definition(int(row[0])).base_stat_profile()


func _buy(profile: ProfileData, character_id: StringName, suffix: String, times: int) -> bool:
	var ok := true
	for index in range(times):
		ok = bool(TreeRules.purchase(profile, character_id, _id(character_id, suffix)).ok) and ok
	return ok


func fresh() -> RunState:
	return RunState.new(load(RUN_RULES) as RunRules)


# --------------------------------------------------------------- profiles --

func _test_profiles() -> void:
	check(CHARACTERS.count() == 3, "three playable characters")
	check(CHARACTERS.get_menu_order() == [0, 2, 1], "menu order unchanged: Gunslinger, Scattergunner, Desert Reaper")
	for character_id: StringName in PROFILES:
		var row: Array = PROFILES[character_id]
		var definition: CharacterDefinition = CHARACTERS.get_definition(int(row[0]))
		check(definition.id == character_id, "%s keeps stable ID %d" % [character_id, int(row[0])])
		check(near(definition.base_max_hp, float(row[1])) and near(definition.base_walk_speed, float(row[2])),
			"%s: %d HP, %.1f m/s" % [character_id, int(row[1]), float(row[2])])
		check(near(definition.base_armour, float(row[3])) and near(definition.base_luck, float(row[4])),
			"%s: armour %.2f, luck %.2f" % [character_id, float(row[3]), float(row[4])])
		var plain := definition.base_stat_profile()
		check(plain.keys().size() == 4 and near(float(plain["base_max_hp"]), float(row[1]))
			and near(float(plain["base_walk_speed"]), float(row[2])) and near(float(plain["base_armour"]), float(row[3]))
			and near(float(plain["base_luck"]), float(row[4])), "%s: base_stat_profile() is the plain four-key copy" % character_id)
		plain["base_max_hp"] = 9999.0
		check(near(definition.base_max_hp, float(row[1])), "%s: editing the copy never changes the shared Resource" % character_id)
		for value: Variant in plain.values():
			check(value is float, "%s: the copy holds plain floats only" % character_id)
	# Exact final speeds (user corrections): Scatter 7.5, Reaper 8.5, Gunslinger 8.0.
	check(near(CHARACTERS.get_definition(2).base_walk_speed, 7.5) and near(CHARACTERS.get_definition(1).base_walk_speed, 8.5)
		and near(CHARACTERS.get_definition(0).base_walk_speed, 8.0), "final speeds 7.5 / 8.5 / 8.0")
	var neutral := CharacterDefinition.new()
	check(near(neutral.base_max_hp, 100.0) and near(neutral.base_walk_speed, 8.0) and near(neutral.base_armour, 0.0)
		and near(neutral.base_luck, 0.0), "script defaults are the neutral test actor (100 HP, 8 m/s, 0, 0)")
	check(gp.call("character_base_profile", &"nobody").is_empty(), "an unknown character id has no base profile")


# ---------------------------------------------------------------- catalog --

func _test_catalog() -> void:
	check(TreeCatalog.BRANCHES.size() == 4 and StringName(TreeCatalog.BRANCHES[3]["id"]) == TreeCatalog.BRANCH_SURVIVAL
		and TreeCatalog.branch_name(TreeCatalog.BRANCH_SURVIVAL) == "skill_tree.survival"
		and _en(TreeCatalog.branch_name(TreeCatalog.BRANCH_SURVIVAL)) == "Survival", "a fourth branch Survival, appended")
	for character_id in CHARACTER_IDS:
		var stats := TreeCatalog.base_stat_nodes_for(character_id)
		check(stats.size() == 3, "%s: three base-stat nodes" % character_id)
		var vitality := TreeCatalog.node(_id(character_id, "vitality"))
		var armour := TreeCatalog.node(_id(character_id, "armour"))
		var fortune := TreeCatalog.node(_id(character_id, "fortune"))
		check(not vitality.is_empty() and not armour.is_empty() and not fortune.is_empty(),
			"%s: vitality / armour / fortune are real catalog nodes" % character_id)
		check(StringName(vitality.kind) == TreeCatalog.KIND_STAT and TreeCatalog.is_base_stat(vitality)
			and TreeCatalog.is_base_stat(armour) and TreeCatalog.is_base_stat(fortune),
			"%s: kind stat with the base_stat flag (never a passive)" % character_id)
		check(vitality.costs == PackedInt64Array([1, 2, 3]) and armour.costs == PackedInt64Array([1, 2, 3])
			and fortune.costs == PackedInt64Array([1, 2, 3]), "%s: incremental costs 1 / 2 / 3" % character_id)
		check(near(TreeCatalog.total_bonus(vitality, 1), 0.05) and near(TreeCatalog.total_bonus(vitality, 2), 0.10)
			and near(TreeCatalog.total_bonus(vitality, 3), 0.15), "%s: Vitality TOTALS 5 / 10 / 15 %%" % character_id)
		check(near(TreeCatalog.total_bonus(armour, 1), 0.02) and near(TreeCatalog.total_bonus(armour, 2), 0.04)
			and near(TreeCatalog.total_bonus(armour, 3), 0.06), "%s: Armour TOTALS 2 / 4 / 6 points" % character_id)
		check(near(TreeCatalog.total_bonus(fortune, 1), 0.10) and near(TreeCatalog.total_bonus(fortune, 2), 0.20)
			and near(TreeCatalog.total_bonus(fortune, 3), 0.30), "%s: Fortune TOTALS 10 / 20 / 30 %%" % character_id)
		check(StringName(vitality.branch) == TreeCatalog.BRANCH_SURVIVAL and StringName(vitality.requires) == &""
			and int(vitality.tier) == 0, "%s: Vitality is the Survival entry" % character_id)
		check(StringName(armour.branch) == TreeCatalog.BRANCH_SURVIVAL and StringName(armour.requires) == _id(character_id, "vitality")
			and int(armour.requires_rank) == 1, "%s: Armour needs Vitality I" % character_id)
		check(StringName(fortune.branch) == TreeCatalog.BRANCH_HARVEST and StringName(fortune.requires) == _id(character_id, "shard_radius")
			and int(fortune.requires_rank) == 1, "%s: Fortune (Harvest) needs Shard Magnet I" % character_id)
		# CHANGED CONTRACT (Phantom Executioner): the Reaper's tree sells a second
		# passive (8 SP), so its full tree is 64 SP; the other two keep 56. The
		# base-stat part stays 18 SP for everyone.
		check(TreeCatalog.full_tree_cost(character_id) == int(Contract.FULL_TREE_COSTS[character_id])
			and TreeCatalog.base_stat_tree_cost(character_id) == 18
			and TreeCatalog.full_tree_cost(character_id) - TreeCatalog.base_stat_tree_cost(character_id)
				== int(Contract.CORE_AND_PASSIVE_COSTS[character_id]),
			"%s: full tree %d SP (base stats 18)" % [character_id, int(Contract.FULL_TREE_COSTS[character_id])])
		var passive_ids: Array[StringName] = []
		for entry in TreeCatalog.passive_nodes_for(character_id):
			passive_ids.append(StringName(entry.id))
		check(TreeCatalog.nodes_for(character_id).size() == 5 and TreeCatalog.tree_cost(character_id) == 32
			and passive_ids == Contract.passive_node_ids(character_id), "%s: the core five-node shape and the exact passive nodes" % character_id)
		var all := TreeCatalog.all_nodes_for(character_id)
		var order: Array[StringName] = []
		for entry in all:
			order.append(StringName(entry.id))
		# The base stats still follow the six older nodes at indices 6..8; a later
		# passive node (Reaper only) is appended after them (index 9).
		var later: Array[StringName] = []
		for id in Contract.passive_node_ids(character_id).slice(1):
			later.append(id)
		check(all.size() == int(Contract.ALL_NODE_COUNTS[character_id]) and order.slice(6, 9) == [_id(character_id, "vitality"),
			_id(character_id, "armour"), _id(character_id, "fortune")] and order.slice(9) == later
			and order[5] == Contract.passive_node_ids(character_id)[0],
			"%s: base stats APPENDED after the six older nodes, later passives after them" % character_id)
		check(TreeCatalog.character_of_node(_id(character_id, "fortune")) == character_id
			and TreeCatalog.cost_of_rank(armour, 4) == -1 and TreeCatalog.cost_of_rank(armour, 0) == -1,
			"%s: owner lookup and no price outside 1..3" % character_id)
	check(TreeCatalog.base_stat_nodes_for(&"nobody").is_empty() and TreeCatalog.node(&"nobody.vitality").is_empty(),
		"unknown characters have no base-stat nodes")
	# Source messages are neutral keys; their English (en.po) is compared.
	var messages := _en_list(TreeCatalog.source_messages())
	check(messages.has("Survival") and messages.has("Vitality") and messages.has("Armour") and messages.has("Fortune")
		and messages.has("+{percent} percentage points armour"), "the new names / effects are catalog source messages")


# ------------------------------------------------------------------ rules --

func _test_rules() -> void:
	var profile := _rich({&"gunslinger": 60, &"desert_reaper": 5, &"scattergunner": 0})
	var gun := &"gunslinger"
	check(TreeRules.check_purchase(profile, gun, _id(gun, "armour")) == TreeRules.REASON_PREREQUISITE,
		"Armour before Vitality I: prerequisite")
	check(TreeRules.check_purchase(profile, gun, _id(gun, "fortune")) == TreeRules.REASON_PREREQUISITE,
		"Fortune before Shard Magnet I: prerequisite")
	check(TreeRules.check_purchase(profile, gun, _id(&"desert_reaper", "vitality")) == TreeRules.REASON_FOREIGN_NODE,
		"another character's Vitality is foreign")
	var first := TreeRules.purchase(profile, gun, _id(gun, "vitality"))
	check(bool(first.ok) and int(first.cost) == 1 and int(first.rank) == 1, "Vitality I costs 1")
	check(profile.economy.points(gun) == 59 and profile.economy.points(&"desert_reaper") == 5,
		"only the Gunslinger paid")
	check(TreeRules.check_purchase(profile, gun, _id(gun, "armour")) == TreeRules.OK_REASON, "Armour unlocked by Vitality I")
	var second := TreeRules.purchase(profile, gun, _id(gun, "vitality"))
	var third := TreeRules.purchase(profile, gun, _id(gun, "vitality"))
	check(int(second.cost) == 2 and int(third.cost) == 3 and int(third.rank) == 3, "Vitality II / III cost 2 / 3")
	check(TreeRules.check_purchase(profile, gun, _id(gun, "vitality")) == TreeRules.REASON_MAXED, "Vitality IV: maxed")
	check(_buy(profile, gun, "armour", 3), "Armour I..III")
	check(TreeRules.purchase(profile, gun, _id(gun, "shard_radius")).ok and _buy(profile, gun, "fortune", 3),
		"Shard Magnet I then Fortune I..III")
	check(profile.economy.points(gun) == 60 - 18 - 1, "6 + 6 + 6 + 1 SP spent")
	# The rest of the tree: the whole 56 SP.
	for suffix in ["weapon_damage", "weapon_damage", "weapon_damage", "walk_speed", "walk_speed", "walk_speed",
			"shard_radius", "shard_radius", "ultimate.sun_lance", "ultimate.gravity_core", "passive.sentinel_revolvers"]:
		TreeRules.purchase(profile, gun, _id(gun, suffix))
	check(TreeRules.spent_points(profile, gun) == 56 and profile.economy.points(gun) == 4,
		"the full tree records exactly 56 paid SP")
	var views := TreeRules.node_views(profile, gun)
	var stat_states := []
	for node_view: Dictionary in views:
		if bool(node_view.get("base_stat", false)):
			stat_states.append(node_view.state)
	check(views.size() == 9 and stat_states == [TreeRules.STATE_MAXED, TreeRules.STATE_MAXED, TreeRules.STATE_MAXED],
		"nine views, the three base stats maxed")
	var armour_view: Dictionary = views[7]
	check(StringName(armour_view.id) == _id(gun, "armour") and int(armour_view.total_percent) == 6,
		"the Armour view reports 6 percentage points")
	var poor := _rich({&"desert_reaper": 2})
	check(bool(TreeRules.purchase(poor, &"desert_reaper", _id(&"desert_reaper", "vitality")).ok)
		and TreeRules.check_purchase(poor, &"desert_reaper", _id(&"desert_reaper", "vitality")) == TreeRules.REASON_INSUFFICIENT,
		"Vitality II with 1 SP left: insufficient")
	# Respec: exact refund of the paid ledger, only this character.
	var preview := TreeRules.respec_preview(profile, gun)
	check(bool(preview.ok) and int(preview.refund) == 56 and (preview.nodes as Array).has(_id(gun, "armour")),
		"respec preview refunds 56 incl. the base stats")
	var reaper_points := profile.economy.points(&"desert_reaper")
	var done := TreeRules.respec(profile, gun)
	check(bool(done.ok) and profile.economy.points(gun) == 60 and TreeRules.spent_points(profile, gun) == 0,
		"respec: all 60 earned points spendable again")
	check(profile.economy.points(&"desert_reaper") == reaper_points and TreeRules.stored_rank(profile, gun, _id(gun, "vitality")) == 0,
		"respec: Vitality cleared, the Reaper untouched")
	check(not bool(TreeRules.respec(profile, gun).ok), "a second respec pays nothing")
	# Old-save preservation: a profile without base-stat purchases round-trips.
	var old := _rich({&"scattergunner": 20})
	TreeRules.purchase(old, &"scattergunner", _id(&"scattergunner", "walk_speed"))
	TreeRules.purchase(old, &"scattergunner", _id(&"scattergunner", "passive.scrap_guardians"))
	var decoded := ProfileCodec.decode(ProfileCodec.encode(old), local)
	var restored := decoded.profile as ProfileData if int(decoded.status) == ProfileCodec.Status.OK else null
	check(restored != null, "an old-shape profile decodes")
	if restored != null:
		check(restored.economy.points(&"scattergunner") == 13 and TreeRules.spent_points(restored, &"scattergunner") == 7,
			"its points and ledger are preserved")
		check(TreeRules.stored_rank(restored, &"scattergunner", _id(&"scattergunner", "vitality")) == 0
			and TreeRules.stored_rank(restored, &"scattergunner", _id(&"scattergunner", "armour")) == 0,
			"the new nodes start at rank 0")
	else:
		check(false, "points preserved (decode failed)")
		check(false, "new nodes rank 0 (decode failed)")
	var bought := _rich({&"desert_reaper": 10})
	_buy(bought, &"desert_reaper", "vitality", 2)
	var round_trip := ProfileCodec.decode(ProfileCodec.encode(bought), local)
	var again := round_trip.profile as ProfileData if int(round_trip.status) == ProfileCodec.Status.OK else null
	check(again != null and TreeRules.stored_rank(again, &"desert_reaper", _id(&"desert_reaper", "vitality")) == 2
		and again.skill_trees.paid(&"desert_reaper", _id(&"desert_reaper", "vitality")) == 3, "purchased base stats save and load")
	# Abuse: a stored rank 99 counts as rank 3 (clamped like the core tree nodes).
	var abused := _rich({})
	abused.skill_trees.set_node(&"scattergunner", _id(&"scattergunner", "armour"), 99, 0)
	abused.skill_trees.set_node(&"scattergunner", _id(&"scattergunner", "vitality"), 99, 0)
	var bonuses := TreeRules.base_stat_bonuses(abused, &"scattergunner")
	check(near(float(bonuses.armour_bonus), 0.06) and near(float(bonuses.vitality), 0.15), "abusive ranks clamp to rank 3")
	check(TreeRules.check_purchase(abused, &"scattergunner", _id(&"scattergunner", "armour")) == TreeRules.REASON_MAXED,
		"an abusive rank can never buy beyond the maximum")
	var neutral_bonus := TreeRules.base_stat_bonuses(null, &"gunslinger")
	check(near(float(neutral_bonus.vitality), 0.0) and near(float(neutral_bonus.armour_bonus), 0.0)
		and near(float(neutral_bonus.fortune), 0.0), "no profile: no bonus")
	check(TreeRules.base_stat_bonuses(_rich({}), &"nobody").ranks.is_empty(), "unknown character: no bonus")
	# Gunslinger / Reaper / Scattergunner points stay separate.
	var trio := _rich({&"gunslinger": 3, &"desert_reaper": 3, &"scattergunner": 3})
	TreeRules.purchase(trio, &"scattergunner", _id(&"scattergunner", "vitality"))
	check(trio.economy.points(&"scattergunner") == 2 and trio.economy.points(&"gunslinger") == 3
		and trio.economy.points(&"desert_reaper") == 3, "a purchase spends only its own character's SP")
	check(TreeRules.check_purchase(trio, &"gunslinger", _id(&"gunslinger", "armour")) == TreeRules.REASON_PREREQUISITE,
		"another character's Vitality never satisfies the Gunslinger's prerequisite")
	# Prerequisite uses the stored rank: removing Vitality would lock Armour.
	var lock := _rich({&"desert_reaper": 3})
	TreeRules.purchase(lock, &"desert_reaper", _id(&"desert_reaper", "vitality"))
	check(bool(TreeRules.purchase(lock, &"desert_reaper", _id(&"desert_reaper", "armour")).ok), "Armour I after Vitality I")
	check(lock.economy.points(&"desert_reaper") == 1, "1 + 1 SP spent")
	check(TreeRules.check_purchase(lock, &"desert_reaper", _id(&"desert_reaper", "armour")) == TreeRules.REASON_INSUFFICIENT,
		"Armour II (2 SP) with 1 SP: insufficient")
	check(int(TreeRules.respec_preview(lock, &"desert_reaper").refund) == 2, "respec refunds exactly 1 + 1")
	check(TreeRules.purchase(lock, &"nobody", _id(&"desert_reaper", "armour")).reason == TreeRules.REASON_UNKNOWN_CHARACTER,
		"an unknown payer is refused")
	check(TreeRules.purchase(lock, &"desert_reaper", &"desert_reaper.luck").reason == TreeRules.REASON_UNKNOWN_NODE,
		"an invented node id is refused")
	check(TreeRules.check_purchase(null, &"desert_reaper", _id(&"desert_reaper", "vitality")) == TreeRules.REASON_UNKNOWN_CHARACTER,
		"no profile: refused")
	var view: Dictionary = gp.get_skill_tree_view(&"scattergunner")
	check(int(view.tree_cost) == 56 and (view.branches as Array).size() == 4 and (view.stats as Dictionary).has("max_hp"),
		"the service view: 56 SP, four branches, a stat preview")
	check(near(float((view.stats as Dictionary).max_hp), 120.0) and near(float((view.stats as Dictionary).armour), 0.10),
		"the service stat preview of a fresh Scattergunner: 120 HP, 10 % armour")


# --------------------------------------------------------------- snapshot --

func _test_snapshot() -> void:
	var empty := _rich({})
	for character_id: StringName in PROFILES:
		var row: Array = PROFILES[character_id]
		var build := TreeRules.build_for(empty, character_id, _base_of(character_id)) as TreeBuild
		check(build.has_character_profile(), "%s: a real profile was frozen" % character_id)
		check(near(build.max_hp(), float(row[1])) and near(build.walk_speed(), float(row[2])),
			"%s: unpurchased %d HP, %.1f m/s" % [character_id, int(row[1]), float(row[2])])
		check(near(build.armour(), float(row[3])) and near(build.luck(), float(row[4])),
			"%s: unpurchased armour / luck" % character_id)
		check(build.is_neutral() and build.is_base_stat_neutral(), "%s: no purchase -> neutral 2a / base-stat bonuses" % character_id)
	# Every rank of every node, exact (Scattergunner: 120 HP, 10 % armour).
	var scatter := _rich({&"scattergunner": 60})
	var expected_hp := [120.0, 126.0, 132.0, 138.0]
	var expected_armour := [0.10, 0.12, 0.14, 0.16]
	for rank in range(4):
		if rank > 0:
			TreeRules.purchase(scatter, &"scattergunner", _id(&"scattergunner", "vitality"))
			TreeRules.purchase(scatter, &"scattergunner", _id(&"scattergunner", "armour"))
		var build := TreeRules.build_for(scatter, &"scattergunner", _base_of(&"scattergunner")) as TreeBuild
		check(near(build.max_hp(), expected_hp[rank]) and near(build.armour(), expected_armour[rank]),
			"Scattergunner rank %d: %.0f HP, armour %.2f" % [rank, expected_hp[rank], expected_armour[rank]])
	var gun := _rich({&"gunslinger": 60})
	TreeRules.purchase(gun, &"gunslinger", _id(&"gunslinger", "shard_radius"))
	var expected_luck := [0.10, 0.20, 0.30, 0.40]
	for rank in range(4):
		if rank > 0:
			TreeRules.purchase(gun, &"gunslinger", _id(&"gunslinger", "fortune"))
		var build := TreeRules.build_for(gun, &"gunslinger", _base_of(&"gunslinger")) as TreeBuild
		check(near(build.luck(), expected_luck[rank]) and near(build.fortune_bonus(), expected_luck[rank] - 0.10),
			"Gunslinger Fortune rank %d: luck %.2f" % [rank, expected_luck[rank]])
	var reaper := _rich({&"desert_reaper": 60})
	_buy(reaper, &"desert_reaper", "vitality", 3)
	_buy(reaper, &"desert_reaper", "walk_speed", 3)
	var reaper_build := TreeRules.build_for(reaper, &"desert_reaper", _base_of(&"desert_reaper")) as TreeBuild
	check(near(reaper_build.max_hp(), 126.5), "Reaper Vitality III: 110 x 1.15 = 126.5 HP (fractional, not rounded)")
	check(near(reaper_build.walk_speed(), 8.5) and near(reaper_build.walk_multiplier(), 1.03),
		"walking: the base 8.5 and the Walking Speed multiplier stay SEPARATE (no double base)")
	check(near(float(reaper_build.character_stats().walk_effective), 8.755), "the preview's effective walking 8.5 x 1.03")
	check(reaper_build.ranks().has(String(_id(&"desert_reaper", "vitality"))), "the base-stat rank is in the diagnostics table")
	# IMMUTABLE PLAIN SNAPSHOT: later purchases / respec / definition edits never reach it.
	var frozen := TreeRules.build_for(scatter, &"scattergunner", _base_of(&"scattergunner")) as TreeBuild
	var before := frozen.snapshot()
	TreeRules.respec(scatter, &"scattergunner")
	check(frozen.snapshot() == before and near(frozen.max_hp(), 138.0), "a respec after capture never changes the snapshot")
	var definition: CharacterDefinition = CHARACTERS.get_definition(2)
	var original_hp := definition.base_max_hp
	definition.base_max_hp = 999.0
	check(near(frozen.max_hp(), 138.0) and near(frozen.base_max_hp(), 120.0), "a definition edit never reaches the snapshot")
	definition.base_max_hp = original_hp
	check(near(definition.base_max_hp, 120.0), "the shared definition is restored (fixture hygiene)")
	var copy := frozen.character_stats()
	copy["max_hp"] = 1.0
	copy["armour"] = 0.5
	check(near(frozen.max_hp(), 138.0) and near(frozen.armour(), 0.16), "edited copies never reach the snapshot")
	var block := {"base_max_hp": 100.0, "base_walk_speed": 8.0, "base_armour": 0.1, "base_luck": 0.0}
	var from_block := TreeBuild.new(&"scattergunner", 1.0, 1.0, 1.0, {}, {}, [], block)
	block["base_armour"] = 0.5
	check(near(from_block.armour(), 0.1), "the caller's dictionary is copied, not referenced")
	var holds_resource := false
	for property: Dictionary in from_block.get_property_list():
		var property_name := String(property.name)
		if property_name == "script":
			continue
		var value: Variant = from_block.get(property_name)
		if value is Resource or value is Node:
			holds_resource = true
	check(not holds_resource, "the snapshot retains no Resource / Node (plain values only)")
	check(not from_block.has_method(&"set_max_hp") and not from_block.has_method(&"set_armour"), "no setter exists")
	# The armour cap and invalid values.
	var capped := TreeBuild.new(&"x", 1.0, 1.0, 1.0, {}, {}, [], {"base_max_hp": 100.0, "base_walk_speed": 8.0,
		"base_armour": 0.45, "base_luck": 0.0, "armour_bonus": 0.06})
	check(near(capped.armour(), 0.5), "armour 0.45 + 0.06 clamps to 0.50")
	var invalid := TreeBuild.new(&"x", 1.0, 1.0, 1.0, {}, {}, [], {"base_max_hp": NAN, "base_walk_speed": INF,
		"base_armour": -1.0, "base_luck": "lots", "vitality": NAN, "armour_bonus": INF, "fortune": -0.3})
	check(near(invalid.max_hp(), 100.0) and near(invalid.walk_speed(), 8.0), "NaN / INF base HP and speed fail neutral")
	check(near(invalid.armour(), 0.0) and near(invalid.luck(), 0.0), "negative / non-number armour and luck fail neutral")
	check(near(invalid.vitality_bonus(), 0.0) and near(invalid.armour_bonus(), 0.0) and near(invalid.fortune_bonus(), 0.0),
		"NaN vitality, INF armour bonus and negative fortune all fail neutral (0)")
	var huge := TreeBuild.new(&"x", 1.0, 1.0, 1.0, {}, {}, [], {"base_max_hp": 1.0e12, "base_walk_speed": 500.0,
		"base_armour": 0.0, "base_luck": 99.0})
	check(near(huge.base_max_hp(), TreeBuild.MAX_BASE_MAX_HP) and near(huge.walk_speed(), TreeBuild.MAX_BASE_WALK_SPEED)
		and near(huge.luck(), TreeBuild.MAX_LUCK), "huge values clamp to the documented bounds")
	var neutral := TreeBuild.new(&"gunslinger")
	check(not neutral.has_character_profile() and near(neutral.max_hp(), 100.0) and near(neutral.walk_speed(), 8.0)
		and near(neutral.armour(), 0.0) and near(neutral.luck(), 0.0), "a build without a profile is the neutral actor")
	var partial := TreeBuild.new(&"x", 1.0, 1.0, 1.0, {}, {}, [], {"base_max_hp": 150.0})
	check(not partial.has_character_profile() and near(partial.max_hp(), 150.0), "a partial block is no character profile")
	var service: RefCounted = gp.capture_run_build(&"desert_reaper")
	check(service != null and bool(service.call("has_character_profile")) and near(float(service.call("max_hp")), 110.0)
		and near(float(service.call("walk_speed")), 8.5), "GameProgress.capture_run_build freezes the real Reaper profile")
	check(near(float(gp.get_character_stat_view(&"gunslinger").luck), 0.10)
		and near(float(gp.get_character_stat_view(&"gunslinger").max_hp), 100.0), "the stat view of a fresh Gunslinger")
	check(gp.get_character_stat_view(&"nobody").get("has_profile", true) == false, "an unknown id previews neutral")
	var snap := frozen.snapshot()
	check((snap.stats as Dictionary).has("armour") and (snap.stats as Dictionary).has("max_hp"), "snapshot() carries the stats block")


# --------------------------------------------------------------- runstate --

func _test_runstate() -> void:
	var state := fresh()
	check(near(state.max_hp, 100.0) and not state.is_character_bound() and near(state.armour, 0.0)
		and near(state.luck_bonus, 0.0), "an unbound state is the neutral 100 HP actor")
	check(state.bind_character_stats(120.0, 0.10, 0.0), "the first bind is accepted")
	check(near(state.max_hp, 120.0) and near(state.hp, 120.0) and not state.needs_healing(), "the run starts FULL at 120 HP")
	check(not state.bind_character_stats(200.0, 0.5, 1.0) and near(state.max_hp, 120.0) and near(state.armour, 0.10),
		"a second bind is refused, nothing changes")
	var result := state.apply_player_hit(30.0, false)
	check(result == RunState.HIT_DAMAGED and near(state.hp, 93.0), "30 HP at 10 % armour deals 27 (120 -> 93)")
	check(near(state.last_hit_incoming_hp, 30.0) and near(state.last_hit_dealt_hp, 27.0) and near(state.hp_damage_prevented, 3.0),
		"raw 30 vs reduced 27 are both reported")
	check(near(state.hp_damage_taken, 27.0) and state.damage_hits == 1, "the statistic counts the REDUCED damage once")
	check(not state.is_infected() and state.infection_episode == 0, "a damage-only hit never infects")
	state.immunity_remaining = 0.0
	state.cures = 1
	result = state.apply_player_hit(20.0, true)
	check(result == RunState.HIT_CURED and near(state.hp, 75.0) and state.cures == 0,
		"an infecting 20 HP hit: 18 HP after armour AND the Cure stops the infection")
	state.immunity_remaining = 0.0
	result = state.apply_player_hit(10.0, true)
	check(result == RunState.HIT_INFECTED and near(state.hp, 66.0) and state.infection_episode == 1,
		"armour never blocks the infection itself")
	var remaining := state.infection_remaining
	state.immunity_remaining = 0.0
	result = state.apply_player_hit(10.0, true)
	check(result == RunState.HIT_WORSENED and near(state.infection_remaining, remaining - state.get_extra_hit_penalty()),
		"the infection time penalty is unchanged by armour")
	var hits := state.hits_taken
	result = state.apply_player_hit(50.0, false)
	check(result == RunState.HIT_IMMUNE and state.hits_taken == hits and near(state.hp, 57.0),
		"immunity still refuses before any mitigation")
	check(state.get_hit_immunity() > 0.0 and near(state.immunity_remaining, state.get_hit_immunity()),
		"one accepted hit, one immunity")
	check(state.apply_player_hit(0.0, false) == RunState.HIT_NONE, "a no-op profile stays HIT_NONE")
	# Heals: fixed 25 HP capped at the ACTUAL maximum.
	var healer := fresh()
	healer.bind_character_stats(138.0, 0.0, 0.0)
	healer.apply_player_hit(10.0, false)
	check(near(healer.heal_hp(25.0), 10.0) and near(healer.hp, 138.0), "a 25 HP heal at 128 / 138 caps at 138")
	healer.immunity_remaining = 0.0
	healer.apply_player_hit(40.0, false)
	check(near(healer.heal_hp(25.0), 25.0) and near(healer.hp, 123.0), "a wounded 98 / 138 heals exactly 25")
	check(not healer.bind_character_stats(100.0, 0.0, 0.0), "binding after damage / heals is refused")
	# Cap and invalid armour.
	var cap := fresh()
	cap.bind_character_stats(100.0, 0.9, 0.0)
	check(near(cap.armour, 0.5), "armour clamps to 0.50")
	cap.apply_player_hit(40.0, false)
	check(near(cap.hp, 80.0), "40 HP at the 50 % cap deals 20")
	var bad := fresh()
	bad.bind_character_stats(NAN, NAN, INF)
	check(near(bad.max_hp, 100.0) and near(bad.armour, 0.0) and near(bad.luck_bonus, 0.0), "NaN / INF bind fails neutral")
	bad.apply_player_hit(30.0, false)
	check(near(bad.hp, 70.0), "invalid armour deals the full damage")
	check(near(RunState.mitigated_hp_damage(30.0, 0.1), 27.0) and near(RunState.mitigated_hp_damage(NAN, 0.1), 0.0)
		and near(RunState.mitigated_hp_damage(-5.0, 0.1), 0.0) and near(RunState.mitigated_hp_damage(30.0, -1.0), 30.0),
		"the pure formula: 27, invalid damage 0, negative armour neutral")
	# Fractional damage never kills early; death only at actual zero.
	var edge := fresh()
	edge.bind_character_stats(10.0, 0.1, 0.0)
	edge.apply_player_hit(11.0, false)
	check(edge.is_alive() and near(edge.hp, 0.1, 0.00001), "11 at 10 % leaves 0.1 HP: alive")
	edge.immunity_remaining = 0.0
	check(edge.apply_player_hit(0.1, false) == RunState.HIT_DAMAGED and edge.is_alive() and edge.hp > 0.0,
		"0.1 at 10 % deals 0.09: a positive remainder is alive")
	edge.immunity_remaining = 0.0
	check(edge.apply_player_hit(0.01, false) == RunState.HIT_DAMAGED and edge.hp > 0.0, "a tiny positive hit still damages")
	edge.immunity_remaining = 0.0
	var lethal := edge.apply_player_hit(30.0, true)
	check(lethal == RunState.HIT_KILLED and near(edge.hp, 0.0) and edge.is_health_defeat() and edge.infection_episode == 0,
		"a lethal reduced hit kills at actual zero, no infection starts")
	check(not edge.bind_character_stats(100.0, 0.0, 0.0), "binding after the result is refused")
	var exact := fresh()
	exact.bind_character_stats(27.0, 0.1, 0.0)
	check(exact.apply_player_hit(30.0, false) == RunState.HIT_KILLED, "27 HP and a reduced 27 damage: exactly zero kills")
	var survive := fresh()
	survive.bind_character_stats(27.0, 0.1, 0.0)
	check(survive.apply_player_hit(29.99, false) == RunState.HIT_DAMAGED and survive.hp > 0.0,
		"29.99 at 10 % (26.991) leaves a remainder")
	# Snapshot: informational stats, restore never re-binds.
	var snap := state.to_snapshot()
	check((snap.character_stats as Dictionary).get("bound", false) == true and near(float(snap.character_stats.armour), 0.10),
		"to_snapshot carries the bound stats")
	var other := fresh()
	other.bind_character_stats(120.0, 0.1, 0.0)
	check(other.restore_snapshot(snap) and near(other.max_hp, 120.0) and near(other.hp, state.hp),
		"restore keeps the live maximum and the stored HP")
	var neutral_restore := fresh()
	var forged := snap.duplicate(true)
	(forged.character_stats as Dictionary)["armour"] = 0.5
	check(neutral_restore.restore_snapshot(forged) and near(neutral_restore.armour, 0.0) and near(neutral_restore.max_hp, 100.0),
		"a snapshot can never raise armour or the maximum")
	check(near(neutral_restore.hp, minf(state.hp, 100.0)), "the stored HP clamps to the live maximum")
	check(fresh().bind_character_stats(0.0, 0.0, 0.0) and true, "a zero maximum keeps the rules maximum (accepted, neutral)")
	var zero := fresh()
	zero.bind_character_stats(0.0, 0.0, 0.0)
	check(near(zero.max_hp, 100.0) and near(zero.hp, 100.0), "zero / negative maximum fails neutral to 100")
	var luck := fresh()
	luck.bind_character_stats(100.0, 0.0, 9.0)
	check(near(luck.get_luck_bonus(), RunState.MAX_LUCK), "luck clamps to MAX_LUCK")
	check(fresh().get_character_stats().bound == false, "an unbound state reports bound false")
	check(near(state.get_armour(), 0.10) and near(state.get_luck_bonus(), 0.0), "getters report the bound values")


# ------------------------------------------------------------------- luck --

func _same_rng(seed_value: int) -> Array:
	var a := RandomNumberGenerator.new()
	a.seed = seed_value
	var b := RandomNumberGenerator.new()
	b.seed = seed_value
	return [a, b]


func _test_luck() -> void:
	check(near(LuckRoll.chance(5.0, 0.0), 0.05) and near(LuckRoll.chance(0.5, 0.0), 0.005), "base chances 5 % / 0.5 %")
	check(near(LuckRoll.chance(5.0, 0.10), 0.055) and near(LuckRoll.chance(0.5, 0.10), 0.0055), "Gunslinger luck: 5.5 % / 0.55 %")
	check(near(LuckRoll.chance(5.0, 0.40), 0.07) and near(LuckRoll.chance(0.5, 0.40), 0.007),
		"luck 0.40 (current maximum): 7 % / 0.7 %")
	# A whole-number base keeps its old relative scaling (legacy overrides).
	check(near(LuckRoll.chance(2.0, 0.0), 0.02) and near(LuckRoll.chance(2.0, 0.40), 0.028), "a whole 2 % override: 2 % / 2.8 %")
	check(LuckRoll.is_whole_percent(0.0) and LuckRoll.is_whole_percent(100.0) and LuckRoll.is_whole_percent(2.0)
		and not LuckRoll.is_whole_percent(0.5) and not LuckRoll.is_whole_percent(NAN) and not LuckRoll.is_whole_percent(-1.0)
		and not LuckRoll.is_whole_percent(101.0), "only finite whole 0..100 percents take the legacy integer draw")
	check(near(LuckRoll.chance(60.0, 1.0), 1.0) and near(LuckRoll.chance(100.0, 0.5), 1.0), "the chance caps at 1")
	check(near(LuckRoll.chance(0.0, 1.0), 0.0) and near(LuckRoll.chance(NAN, 1.0), 0.0), "no base chance stays 0")
	check(near(LuckRoll.sanitized_luck(NAN), 0.0) and near(LuckRoll.sanitized_luck(-1.0), 0.0)
		and near(LuckRoll.sanitized_luck(INF), 0.0) and near(LuckRoll.sanitized_luck(99.0), LuckRoll.MAX_LUCK),
		"invalid luck is neutral, huge luck clamps")
	# Luck 0: the EXACT legacy integer draw (same answers AND same stream state).
	var identical := true
	var states_equal := true
	for seed_value in [1, 7272, 424242, 99]:
		var pair := _same_rng(seed_value)
		var lucky: RandomNumberGenerator = pair[0]
		var legacy: RandomNumberGenerator = pair[1]
		for index in range(400):
			var got := LuckRoll.roll(lucky, 5, 0.0)
			var want := legacy.randi_range(1, 100) <= 5
			identical = identical and got == want
			states_equal = states_equal and lucky.state == legacy.state
	check(identical, "luck 0: 1600 Coin rolls equal the legacy randi_range(1, 100) <= 5")
	check(states_equal, "luck 0: the stream state advances exactly like the legacy draw")
	var invalid_same := true
	var pair_invalid := _same_rng(31)
	for index in range(200):
		invalid_same = invalid_same and LuckRoll.roll(pair_invalid[0], 2, NAN) == ((pair_invalid[1] as RandomNumberGenerator).randi_range(1, 100) <= 2)
	check(invalid_same, "invalid luck uses the exact legacy draw too")
	# Positive luck: ONE randf on the same stream; the expected answer comes from
	# a duplicate generator with the same seed / state (deterministic, no rates).
	var match_count := 0
	var one_draw := true
	var hits := 0
	var pair2 := _same_rng(5150)
	for index in range(600):
		var expected := (pair2[1] as RandomNumberGenerator).randf() < 0.055
		var got := LuckRoll.roll(pair2[0], 5, 0.10)
		if got == expected:
			match_count += 1
		hits += 1 if got else 0
		one_draw = one_draw and (pair2[0] as RandomNumberGenerator).state == (pair2[1] as RandomNumberGenerator).state
	check(match_count == 600, "luck 0.10: every roll equals randf() < 0.055 on the duplicate stream")
	check(one_draw, "luck 0.10: exactly ONE draw per roll (states stay equal)")
	check(hits > 0 and hits < 600, "the seeded sequence contains hits and misses (non-vacuous)")
	# Threshold boundaries with a controlled draw: find a seed whose first randf
	# lies in [0.0501, 0.055): a hit at luck 0.10 (chance 0.055), a miss at
	# luck 0.0001 (chance 0.050005).
	var boundary_seed := -1
	var boundary_value := 0.0
	for candidate in range(1, 400000):
		var probe := RandomNumberGenerator.new()
		probe.seed = candidate
		var value := probe.randf()
		if value >= 0.0501 and value < 0.055:
			boundary_seed = candidate
			boundary_value = value
			break
	check(boundary_seed > 0, "a seed with a first draw in [0.05, 0.055) exists (deterministic search)")
	if boundary_seed > 0:
		var at_ten := RandomNumberGenerator.new()
		at_ten.seed = boundary_seed
		var at_tiny := RandomNumberGenerator.new()
		at_tiny.seed = boundary_seed
		check(LuckRoll.roll(at_ten, 5, 0.10), "draw %.5f < 0.055: luck 0.10 hits" % boundary_value)
		check(not LuckRoll.roll(at_tiny, 5, 0.0001), "the same draw >= 0.050005: luck 0.0001 misses")
	else:
		check(false, "boundary hit (no seed)")
		check(false, "boundary miss (no seed)")
	var full := RandomNumberGenerator.new()
	full.seed = 3
	var always := true
	for index in range(100):
		always = always and LuckRoll.roll(full, 50, 1.0)
	check(always, "chance 1 (50 % x 2) always hits")
	var never := RandomNumberGenerator.new()
	never.seed = 3
	var none := true
	for index in range(100):
		none = none and not LuckRoll.roll(never, 0, 1.0)
	check(none, "a 0 % channel never hits, whatever the luck")
	# The channels' wrappers forward exactly (same seeds, same answers).
	var coin_script: GDScript = load(COIN_CONTROLLER)
	var medkit_script: GDScript = load(MEDKIT_CONTROLLER)
	var coin_pair := _same_rng(808)
	var coin_same := true
	for index in range(300):
		coin_same = coin_same and bool(coin_script.call("roll_hits", coin_pair[0], 0.1)) == LuckRoll.roll(coin_pair[1], 5, 0.1)
	check(coin_same, "CoinDropController.roll_hits(rng, luck) = LuckRoll 5 %")
	var coin_legacy := _same_rng(808)
	var coin_legacy_same := true
	for index in range(300):
		coin_legacy_same = coin_legacy_same and bool(coin_script.call("roll_hits", coin_legacy[0])) \
			== ((coin_legacy[1] as RandomNumberGenerator).randi_range(1, 100) <= 5)
	check(coin_legacy_same, "the Coin roll without luck is the legacy draw")
	var med_pair := _same_rng(909)
	var med_same := true
	for index in range(300):
		med_same = med_same and bool(medkit_script.call("roll_hits", med_pair[0], 2, 0.4)) == LuckRoll.roll(med_pair[1], 2, 0.4)
	check(med_same, "MedkitDropController.roll_hits(rng, 2, luck) = LuckRoll 2 %")
	var med_legacy := _same_rng(909)
	var med_legacy_same := true
	for index in range(300):
		med_legacy_same = med_legacy_same and bool(medkit_script.call("roll_hits", med_legacy[0], 2)) \
			== ((med_legacy[1] as RandomNumberGenerator).randi_range(1, 100) <= 2)
	check(med_legacy_same, "a whole-number Medkit override without luck is the legacy draw")
	# The shipped fractional base: ONE randf() against 0.5 % x (1 + luck), never
	# the integer draw (which would truncate 0.5 to 0).
	var med_fraction := _same_rng(919)
	var med_fraction_same := true
	var med_fraction_states := true
	for index in range(300):
		var want := (med_fraction[1] as RandomNumberGenerator).randf() < 0.007
		med_fraction_same = med_fraction_same and bool(medkit_script.call("roll_hits", med_fraction[0], 0.5, 0.4)) == want
		med_fraction_states = med_fraction_states \
			and (med_fraction[0] as RandomNumberGenerator).state == (med_fraction[1] as RandomNumberGenerator).state
	check(med_fraction_same and med_fraction_states, "MedkitDropController.roll_hits(rng, 0.5, 0.4) = ONE randf() < 0.7 %")
	var med_plain := _same_rng(929)
	var med_plain_same := true
	for index in range(300):
		med_plain_same = med_plain_same and bool(medkit_script.call("roll_hits", med_plain[0], 0.5)) \
			== ((med_plain[1] as RandomNumberGenerator).randf() < 0.005)
	check(med_plain_same and (med_plain[0] as RandomNumberGenerator).state == (med_plain[1] as RandomNumberGenerator).state,
		"the 0.5 % Medkit roll without luck is ONE randf() < 0.005")
	# Controller bindings (no tree needed): medkit reads the RunState, coin binds once.
	var medkits: Node = medkit_script.new()
	var bound := fresh()
	bound.bind_character_stats(100.0, 0.0, 0.3)
	medkits.call("setup", null, bound, null, null, null, 0)
	check(near(float(medkits.get("luck_bonus")), 0.3) and near(float(medkits.call("snapshot").chance), 0.0065)
		and near(float(medkits.get("drop_percent")), 0.5), "the medkit controller takes the bound luck (0.5 % -> 0.65 %)")
	var max_luck_kits: Node = medkit_script.new()
	var max_luck_state := fresh()
	max_luck_state.bind_character_stats(100.0, 0.0, 0.4)
	max_luck_kits.call("setup", null, max_luck_state, null, null, null, 0)
	check(near(float(max_luck_kits.call("snapshot").chance), 0.007), "the current 40 % maximum Luck: 0.7 %")
	max_luck_kits.free()
	check(near(float(medkits.call("snapshot").heal), 25.0), "luck never changes the 25 HP heal")
	medkits.free()
	var unbound_kits: Node = medkit_script.new()
	unbound_kits.call("setup", null, fresh(), null, null, null, 0)
	check(near(float(unbound_kits.get("luck_bonus")), 0.0), "an unbound state: luck 0 (legacy roll)")
	unbound_kits.free()
	var coins: Node = coin_script.new()
	check(bool(coins.call("bind_luck", 0.1)) and near(float(coins.get("luck_bonus")), 0.1), "the coin controller binds luck once")
	check(not bool(coins.call("bind_luck", 4.0)) and near(float(coins.get("luck_bonus")), 0.1), "a second bind is refused")
	check(near(float(coins.call("snapshot").chance), 0.055), "the coin snapshot reports the 5.5 % chance")
	coins.free()
	var coins_after_roll: Node = coin_script.new()
	coins_after_roll.set("rolls", 1)
	check(not bool(coins_after_roll.call("bind_luck", 0.5)), "a bind after a roll is refused")
	coins_after_roll.free()
	var coins_nan: Node = coin_script.new()
	coins_nan.call("bind_luck", NAN)
	check(near(float(coins_nan.get("luck_bonus")), 0.0), "a NaN bind is neutral")
	coins_nan.free()


# ------------------------------------------------------------------ texts --

func _test_texts() -> void:
	var messages := PackedStringArray(["Survival", "Vitality", "Armour", "Fortune", "+{percent}% maximum health",
		"+{percent} percentage points armour", "+{percent}% Luck", "Character stats for your next run",
		"Health: {value} HP", "Health: {value} HP (base {base} HP)", "Walking Speed: {value} m/s",
		"Walking Speed: {value} m/s (base {base} m/s)", "Armour: {value}% less damage from enemy hits",
		"Armour: {value}% less damage from enemy hits (base {base}%)",
		"Luck: +{value}% Coin and Medkit drop chance (relative)",
		"Luck: +{value}% Coin and Medkit drop chance (relative, base +{base}%)", "{value} HP", "{value} HP (base {base})",
		"{value} m/s", "{value} m/s (base {base})", "Armour {value}%", "Armour {value}% (base {base}%)", "Luck +{value}%",
		"Luck +{value}% (base +{base}%)", StatText.explanation()])
	# The catalog stores the base-stat descriptions as neutral keys.
	var description_keys := PackedStringArray()
	for template in TreeCatalog.BASE_STAT_TEMPLATES:
		description_keys.append(String(template["description"]))
	# PO parsing: exact msgid sets from a real PO parse (canonical gettext double-
	# quoted strings; String.c_escape() wrongly escapes apostrophes).
	_test_po_parser_controls()
	var catalogs := {}
	for language in ["en", "de", "pl"]:
		catalogs[language] = _po_msgids(FileAccess.get_file_as_string("res://localization/%s.po" % language))
	# Each English message is the en.po msgstr of a neutral key that every
	# catalog carries in the same context with the English placeholders; each
	# description key is an exact msgid of every catalog.
	var entries := _po_catalogs()
	for language: String in catalogs:
		var ids: Dictionary = catalogs[language]
		var missing := PackedStringArray()
		for message in messages:
			if not _po_has(entries, language, message):
				missing.append(message.left(40))
		for key in description_keys:
			if not ids.has(key) or not _po_key(entries, language, key):
				missing.append(key.left(40))
		check(missing.is_empty(), "%s.po has every Step 8 message (missing: %s)" % [language, ", ".join(missing)])
	var stats := {"max_hp": 126.5, "base_max_hp": 110.0, "walk_effective": 8.84, "base_walk_speed": 8.5,
		"armour": 0.04, "base_armour": 0.0, "luck": 0.4, "base_luck": 0.1}
	var lines := StatText.lines(stats)
	check(lines.size() == 4 and lines[0] == "Health: 126.5 HP (base 110 HP)", "EN health line with base")
	check(lines[1] == "Walking Speed: 8.84 m/s (base 8.5 m/s)", "EN walking line (two decimals)")
	check(lines[2] == "Armour: 4% less damage from enemy hits (base 0%)", "EN armour as a reduction percent")
	check(lines[3] == "Luck: +40% Coin and Medkit drop chance (relative, base +10%)", "EN luck as a RELATIVE bonus")
	var base_only := StatText.lines({"max_hp": 120.0, "base_max_hp": 120.0, "walk_effective": 7.5, "base_walk_speed": 7.5,
		"armour": 0.1, "base_armour": 0.1, "luck": 0.0, "base_luck": 0.0})
	check(base_only[0] == "Health: 120 HP" and base_only[2] == "Armour: 10% less damage from enemy hits",
		"no purchase: no (base ...) suffix")
	check(StatText.compact_lines(stats).size() == 2 and StatText.compact_lines(stats)[0].contains("126.5"),
		"two compact card lines")
	gl.set_locale_now("de")
	var german := StatText.lines(stats)
	check(german[0] == "Leben: 126,5 LP (Basis 110 LP)" and german[1].contains("8,84"), "DE: decimal commas")
	gl.set_locale_now("pl")
	var polish := StatText.lines(stats)
	check(polish[0].contains("126,5") and polish[3].contains("+40%"), "PL: decimal comma, relative luck")
	gl.set_locale_now("en")
	check(not StatText.tooltip(stats).is_empty() and StatText.tooltip(stats).contains("relatively"),
		"the tooltip explains Luck as relative")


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
# checks, counted in the texts minimum).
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


func _en_list(texts: Variant) -> PackedStringArray:
	# The English source of every stored key, in order ("" marks a non-key).
	var result := PackedStringArray()
	if texts is Array or texts is PackedStringArray:
		for text: Variant in texts:
			result.append(_en(text))
	return result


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


func _po_has(catalogs: Dictionary, language: String, english: String, context: String = "", translated: bool = false) -> bool:
	# true when en.po holds at least one neutral key (in `context`) whose msgstr
	# is exactly `english`, and `language` carries EVERY such key in the same
	# context with a non-empty msgstr keeping the English placeholders
	# (`translated`: DE / PL must also differ from the English text).
	var english_catalog: Dictionary = catalogs.get("en", {})
	var catalog: Dictionary = catalogs.get(language, {})
	var found := false
	for slot: String in english_catalog:
		var key := slot.get_slice("\u0004", 1)
		if slot.get_slice("\u0004", 0) != context or String(english_catalog[slot]) != english or key == english \
				or not LocText.is_key(key, context):
			continue
		found = true
		var text := String(catalog.get(slot, ""))
		if text.is_empty() or LocText.placeholders(text) != LocText.placeholders(english) \
				or (translated and language != "en" and text == english):
			return false
	return found


func _po_key(catalogs: Dictionary, language: String, key: String, context: String = "") -> bool:
	# true when `key` is a genuine neutral key of en.po (in `context`) and
	# `language` carries it with a non-empty msgstr keeping its placeholders.
	var slot := context + "\u0004" + key
	var english := String((catalogs.get("en", {}) as Dictionary).get(slot, ""))
	var text := String((catalogs.get(language, {}) as Dictionary).get(slot, ""))
	return LocText.is_key(key, context) and not english.is_empty() and english != key and not text.is_empty() \
		and LocText.placeholders(text) == LocText.placeholders(english)
