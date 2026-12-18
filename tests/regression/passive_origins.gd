extends SceneTree

# ---------------------------------------------------------------------------
# PASSIVE ORIGINS (docs/ARCHITECTURE.md "Passives", "Passive origins"): the
# data-driven origin descriptors of PassiveCatalog and the pure PassiveOrigins
# resolvers, on REAL profile structures. Headless, no scenes; import the
# project in the editor first.
#
#   catalog      the three character passives keep their exact character tree
#                origins (node ids, characters, 6 SP, Walking Speed 1); the
#                appended Thunder Totem is the one shared-node passive
#                (shared.thunder_totem, 8 SP, no prerequisite); the
#                appended Carrion Swarm is the one achievement passive
#                (carrion_vultures_defeated_25); trees list only their own
#   character    the catalog route through PassiveLoadoutRules: buy, equip,
#                no duplicates, the tree respec removes it (reversible)
#   shared       a TEST-ONLY descriptor on an existing shared node: paid by
#                the viewing character, owned once for all, kept by a
#                character respec, lost on the shared respec, codec round trip
#   achievement  a TEST-ONLY descriptor on the existing achievement
#                carrion_vultures_defeated_25 ("Grounded"): earned = owned,
#                an older save (schema 4) included, permanent through both
#                respecs, no stored entitlement
#   negative     unknown kinds, incomplete / malformed / foreign descriptors,
#                later-game shared ids, a null profile: never owned
#   service      GameProgress view fields, shared purchase / respec and an old
#                achievement save through the service with a memory store
#   text         the dialog / loadout hint origin lines for all three kinds,
#                EN / DE / PL, translated source names, catalog entries
#
# Summary: "PASSIVE ORIGINS checks=N failures=M sections=K/7"; exit 1 on any
# failure or an incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/passive_origins.gd
#
# The dialog, the loadout panel and the origin text helper are loaded at
# runtime after startup (never preloaded): they name autoloads / UI classes.
# ---------------------------------------------------------------------------

const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const Origins := preload("res://scripts/progression/passives/passive_origins.gd")
const PassiveRules := preload("res://scripts/progression/passives/passive_loadout_rules.gd")
const TreeCatalog := preload("res://scripts/progression/skill_trees/skill_tree_catalog.gd")
const TreeRules := preload("res://scripts/progression/skill_trees/skill_tree_rules.gd")
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")
const SharedCatalog := preload("res://scripts/progression/shared/shared_progression_catalog.gd")
const TEXT_SCRIPT := "res://scripts/ui/menus/passive_origin_text.gd"
const MODAL_SCRIPT := "res://scripts/ui/menus/passive_select_modal.gd"
const PANEL_SCRIPT := "res://scripts/ui/menus/passive_loadout_panel.gd"
const ACHIEVEMENT_CATALOG := "res://data/progression/progression_catalog.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"catalog": 16, "character": 12, "shared": 17, "achievement": 16, "negative": 18,
	"service": 14, "text": 26}
const GUN := &"gunslinger"
const REAPER := &"desert_reaper"
const SCATTER := &"scattergunner"
const WARDEN := &"warden_blades"
const SENTINEL := &"sentinel_revolvers"
const SCRAP := &"scrap_guardians"
const WARDEN_NODE := &"desert_reaper.passive.warden_blades"
const SENTINEL_NODE := &"gunslinger.passive.sentinel_revolvers"
const SCRAP_NODE := &"scattergunner.passive.scrap_guardians"
const REAPER_WALK := &"desert_reaper.walk_speed"
const SCATTER_WALK := &"scattergunner.walk_speed"
const CURE := &"shared.cure_capacity"
const TOTEM := &"thunder_totem"
const TOTEM_NODE := &"shared.thunder_totem"
# Synthetic shared node id that no catalog registers (negative cases only).
const UNREGISTERED_NODE := &"shared.unregistered_test_probe"
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const GROUNDED := &"carrion_vultures_defeated_25"
const POINT_UNITS := 1800
const NEW_MESSAGES := [
	"Locked: buy its shared skill first. Nothing was changed.",
	"Locked: earn its achievement first. Nothing was changed.",
	"Locked: {cost} SP for the shared skill {skill}",
	"Locked: earn the achievement {achievement}",
	"{passive}: buy the shared skill {skill} for {cost} SP, paid by the character you are viewing. Once bought, every character can equip it.",
	"{passive}: earn the achievement {achievement} to unlock it for good. Once earned, every character can equip it.",
	"Owned through the shared skill {skill}. Every character can equip it; resetting the shared skills removes it again.",
	"Owned through the achievement {achievement}. Every character can equip it; no respec removes it.",
]

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var local: ProfileOwner
var gp: Node
var gl: Node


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
	local = ProfileOwner.local_owner()
	gp = root.get_node("GameProgress")
	gl = root.get_node("GameLocale")
	var stamps := _file_stamps()
	gp.begin_debug_lease()
	begin_section("catalog")
	_test_catalog()
	end_section()
	begin_section("character")
	_test_character()
	end_section()
	begin_section("shared")
	_test_shared()
	end_section()
	begin_section("achievement")
	_test_achievement()
	end_section()
	begin_section("negative")
	_test_negative()
	end_section()
	begin_section("service")
	_test_service()
	end_section()
	begin_section("text")
	_test_text()
	end_section()
	gl.call("set_locale_now", "en")
	gp.end_debug_lease()
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	print("PASSIVE ORIGINS checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func _rich(points: Dictionary) -> ProfileData:
	var profile := ProfileData.create(local)
	for key: Variant in points:
		profile.economy.credit_units(StringName(key), int(points[key]) * POINT_UNITS)
	return profile


func _own_warden(profile: ProfileData) -> bool:
	return bool(TreeRules.purchase(profile, REAPER, REAPER_WALK).ok) and bool(TreeRules.purchase(profile, REAPER, WARDEN_NODE).ok)


func _decode(text: String) -> ProfileData:
	var result := ProfileCodec.decode(text, local)
	return result.profile if int(result.status) == ProfileCodec.Status.OK else null


func _as_schema(profile: ProfileData, schema: int) -> String:
	# The profile exactly as an older build wrote it (schema 4: no loadouts).
	var data: Dictionary = JSON.parse_string(ProfileCodec.encode(profile))
	data.erase("passive_loadouts")
	data["schema_version"] = schema
	return JSON.stringify(data, "\t", true) + "\n"


func _top_keys(text: String) -> Array:
	var data: Variant = JSON.parse_string(text)
	var keys: Array = (data as Dictionary).keys() if data is Dictionary else []
	keys.sort()
	return keys


func _shared_origin() -> Dictionary:
	# TEST-ONLY descriptor: an existing shared node (no shipped passive uses it).
	return PassiveCatalog.shared_origin(CURE)


func _achievement_origin() -> Dictionary:
	# The existing "Grounded" achievement (also Carrion Swarm's shipped origin).
	return PassiveCatalog.achievement_origin(GROUNDED)


func _achievement_name(achievement_id: StringName) -> String:
	# The real catalog's display name message key (runtime load, untyped).
	var catalog: Resource = load(ACHIEVEMENT_CATALOG)
	if catalog == null:
		return ""
	var definition: Variant = catalog.call("get_achievement", achievement_id)
	return String((definition as Resource).get("display_name")) if definition is Resource else ""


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


# ---------------------------------------------------------------- catalog --

func _test_catalog() -> void:
	# CHANGED CONTRACT (Thunder Totem): the three character-tree passives keep
	# their exact order; the first shared-node passive is appended fourth.
	check(Contract.has_prefix(PassiveCatalog.ids(), [WARDEN, SENTINEL, SCRAP]), "the three earlier passives keep their order")
	# CHANGED CONTRACT (Phantom Executioner): appended fifth; the four earlier
	# entries are an exact prefix.
	check(Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_PHANTOM)
		and PassiveCatalog.ids()[4] == Contract.PHANTOM, "the four earlier passives keep their order; Phantom Executioner fifth")
	# CHANGED CONTRACT (Carrion Swarm): appended sixth; the five earlier
	# entries are an exact prefix.
	check(Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_CARRION)
		and PassiveCatalog.ids()[5] == Contract.CARRION, "the five earlier passives keep their order; Carrion Swarm sixth")
	# CHANGED CONTRACT (risk traits): three cardless traits appended after the
	# six automatic passives (exact prefix).
	# CHANGED CONTRACT (combat traits): three more appended after them (the
	# nine earlier entries are an exact prefix), twelve catalog entries.
	# CHANGED CONTRACT (recovery traits): three more appended after them (the
	# twelve earlier entries are an exact prefix), fifteen catalog entries.
	# CHANGED CONTRACT (fortune traits): three more appended after them (the
	# fifteen earlier entries are an exact prefix), eighteen catalog entries.
	# CHANGED CONTRACT (survival traits): three more appended after them (the
	# eighteen earlier entries are an exact prefix), twenty-one catalog entries.
	check(PassiveCatalog.ids() == Contract.CATALOG_PASSIVES and PassiveCatalog.ids().size() == Contract.CATALOG_COUNT
		and Contract.CATALOG_COUNT == 21 and Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_TRAITS)
		and Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_COMBAT_TRAITS)
		and Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_RECOVERY_TRAITS)
		and Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_FORTUNE_TRAITS)
		and Contract.has_prefix(PassiveCatalog.ids(), Contract.PASSIVES_BEFORE_SURVIVAL_TRAITS)
		and PassiveCatalog.ids().slice(9, 12) == [&"berserker", &"iron_skin", &"predator"]
		and PassiveCatalog.ids().slice(12, 15) == [&"vampirism", &"second_wind", &"soul_collector"]
		and PassiveCatalog.ids().slice(15, 18) == [&"gambler", &"purified_blood", &"overdrive"]
		and PassiveCatalog.ids().slice(18) == [&"executioner", &"lone_survivor", &"heavyweight"],
		"exactly the twenty-one shipped catalog entries, stable order (six automatic passives, then the risk, combat, recovery, fortune and survival traits)")
	# The six AUTOMATIC passives (each with its own card) are an independent
	# expectation: a cardless trait grows the catalog, never this list.
	check(PassiveCatalog.automatic_ids() == Contract.AUTOMATIC_PASSIVES and Contract.AUTOMATIC_COUNT == 6
		and PassiveCatalog.automatic_ids() == [WARDEN, SENTINEL, SCRAP, TOTEM, &"phantom_executioner", &"carrion_swarm"]
		and PassiveCatalog.trait_ids() == Contract.TRAIT_PASSIVES and Contract.TRAIT_COUNT == 15
		and PassiveCatalog.trait_ids() == [&"glass_cannon", &"last_stand", &"momentum", &"berserker", &"iron_skin", &"predator",
			&"vampirism", &"second_wind", &"soul_collector", &"gambler", &"purified_blood", &"overdrive", &"executioner",
			&"lone_survivor", &"heavyweight"]
		and Contract.has_prefix(PassiveCatalog.trait_ids(), Contract.TRAITS_BEFORE_RECOVERY_TRAITS)
		and Contract.has_prefix(PassiveCatalog.trait_ids(), Contract.TRAITS_BEFORE_FORTUNE_TRAITS)
		and Contract.has_prefix(PassiveCatalog.trait_ids(), Contract.TRAITS_BEFORE_SURVIVAL_TRAITS),
		"six automatic passives; fifteen shipped traits (the twelve earlier ones, then Executioner, Lone Survivor, Heavyweight)")
	# Origins are independent of the kind: one achievement grant is automatic
	# (Carrion Swarm, with its card), the fifteen traits are cardless grants.
	check(Contract.ACHIEVEMENT_ORIGIN_PASSIVES == [Contract.CARRION, Contract.GLASS, Contract.LAST_STAND, Contract.MOMENTUM,
			Contract.BERSERKER, Contract.IRON_SKIN, Contract.PREDATOR, Contract.VAMPIRISM, Contract.SECOND_WIND,
			Contract.SOUL_COLLECTOR, Contract.GAMBLER, Contract.PURIFIED_BLOOD, Contract.OVERDRIVE, Contract.EXECUTIONER,
			Contract.LONE_SURVIVOR, Contract.HEAVYWEIGHT]
		and Contract.has_prefix(Contract.ACHIEVEMENT_ORIGIN_PASSIVES, Contract.ACHIEVEMENT_ORIGIN_PASSIVES_BEFORE_SURVIVAL_TRAITS)
		and PassiveCatalog.is_trait(Contract.EXECUTIONER) and PassiveCatalog.is_trait(Contract.LONE_SURVIVOR)
		and PassiveCatalog.is_trait(Contract.HEAVYWEIGHT) and not PassiveCatalog.is_automatic(Contract.EXECUTIONER)
		and not PassiveCatalog.is_automatic(Contract.LONE_SURVIVOR) and not PassiveCatalog.is_automatic(Contract.HEAVYWEIGHT)
		and PassiveCatalog.is_trait(Contract.GAMBLER) and PassiveCatalog.is_trait(Contract.PURIFIED_BLOOD)
		and PassiveCatalog.is_trait(Contract.OVERDRIVE) and not PassiveCatalog.is_automatic(Contract.GAMBLER)
		and not PassiveCatalog.is_automatic(Contract.PURIFIED_BLOOD) and not PassiveCatalog.is_automatic(Contract.OVERDRIVE)
		and Contract.ACHIEVEMENT_AUTOMATIC_PASSIVES == [Contract.CARRION] and PassiveCatalog.is_automatic(Contract.CARRION)
		and PassiveCatalog.is_trait(Contract.GLASS) and PassiveCatalog.is_trait(Contract.LAST_STAND)
		and PassiveCatalog.is_trait(Contract.MOMENTUM) and PassiveCatalog.is_trait(Contract.BERSERKER)
		and PassiveCatalog.is_trait(Contract.IRON_SKIN) and PassiveCatalog.is_trait(Contract.PREDATOR)
		and PassiveCatalog.is_trait(Contract.VAMPIRISM) and PassiveCatalog.is_trait(Contract.SECOND_WIND)
		and PassiveCatalog.is_trait(Contract.SOUL_COLLECTOR) and not PassiveCatalog.is_automatic(Contract.VAMPIRISM)
		and not PassiveCatalog.is_automatic(Contract.SECOND_WIND) and not PassiveCatalog.is_automatic(Contract.SOUL_COLLECTOR)
		and PassiveCatalog.kind(&"thorn_aura") == &"" and PassiveCatalog.kind(&"") == &"",
		"Carrion Swarm is the automatic achievement grant, the fifteen traits are cardless grants; unknown ids have no kind")
	check(PassiveCatalog.ORIGIN_KINDS == [&"character_node", &"shared_node", &"achievement"], "three origin kinds")
	var expected := {WARDEN: [REAPER, WARDEN_NODE, "Warden Blades"], SENTINEL: [GUN, SENTINEL_NODE, "Sentinel Revolvers"],
		SCRAP: [SCATTER, SCRAP_NODE, "Scrap Guardians"]}
	var non_character := 0
	for passive_id: StringName in PassiveCatalog.ids():
		if not expected.has(passive_id):
			if PassiveCatalog.origin_kind(passive_id) != PassiveCatalog.ORIGIN_CHARACTER_NODE:
				non_character += 1
			continue
		var pair: Array = expected[passive_id]
		var origin := PassiveCatalog.origin(passive_id)
		check(origin == PassiveCatalog.character_origin(pair[0], pair[1]) and Origins.kind_of(origin) == PassiveCatalog.ORIGIN_CHARACTER_NODE
			and PassiveCatalog.origin_character(passive_id) == pair[0] and PassiveCatalog.origin_node(passive_id) == pair[1]
			and PassiveCatalog.origin_achievement(passive_id) == &"" and PassiveCatalog.passive_of_node(pair[1]) == passive_id,
			"%s: exact complete character tree origin %s" % [passive_id, pair[1]])
		# Names are stored as neutral keys: the exact tree keys, English via en.po.
		var described := Origins.describe(null, origin)
		check(int(described.cost) == 6 and String(described.requires_name) == "skill_tree.walking_speed"
			and _en(described.requires_name) == "Walking Speed" and int(described.requires_rank) == 1
			and StringName(described.lost_on) == Origins.LOST_ON_CHARACTER_RESPEC and not bool(described.owned)
			and String(described.origin_name) == PassiveCatalog.display_name(passive_id)
			and _en(described.origin_name) == String(pair[2]),
			"%s: 6 SP, needs Walking Speed 1, a tree respec removes it" % passive_id)
		# CHANGED CONTRACT (Phantom Executioner): the Reaper's tree lists TWO
		# passive nodes; each earlier passive is still its tree's FIRST passive
		# node and the exact per-tree list is checked.
		var tree_ids: Array[StringName] = []
		for node: Dictionary in TreeCatalog.passive_nodes_for(pair[0]):
			tree_ids.append(StringName(node.id))
		check(tree_ids == Contract.passive_node_ids(pair[0]) and tree_ids[0] == pair[1],
			"%s: listed in its own tree only (first passive node there)" % passive_id)
		if PassiveCatalog.origin_kind(passive_id) != PassiveCatalog.ORIGIN_CHARACTER_NODE:
			non_character += 1
	# CHANGED CONTRACT (Thunder Totem): exactly one shipped passive uses a
	# shared origin.
	# CHANGED CONTRACT (Carrion Swarm): exactly one more uses an achievement
	# origin; the shared count stays exactly one (checked per kind below).
	# CHANGED CONTRACT (risk traits): the three traits add three achievement
	# origins (1 shared + 4 achievement = 5).
	# CHANGED CONTRACT (combat traits): three more achievement origins
	# (1 shared + 7 achievement = 8).
	# CHANGED CONTRACT (recovery traits): three more achievement origins
	# (1 shared + 10 achievement = 11).
	# CHANGED CONTRACT (fortune traits): three more achievement origins
	# (1 shared + 13 achievement = 14).
	# CHANGED CONTRACT (survival traits): three more achievement origins
	# (1 shared + 16 achievement = 17).
	check(non_character == Contract.SHARED_ORIGIN_PASSIVES.size() + Contract.ACHIEVEMENT_ORIGIN_PASSIVES.size()
		and non_character == 17, "exactly seventeen shipped passives use a non-character origin")
	var shared_kind: Array[StringName] = []
	for passive_id in PassiveCatalog.ids():
		if PassiveCatalog.origin_kind(passive_id) == PassiveCatalog.ORIGIN_SHARED_NODE:
			shared_kind.append(passive_id)
	check(shared_kind == Contract.SHARED_ORIGIN_PASSIVES and shared_kind.size() == 1,
		"exactly one shipped passive (Thunder Totem) uses a shared origin")
	var totem_origin := PassiveCatalog.origin(TOTEM)
	check(totem_origin == PassiveCatalog.shared_origin(TOTEM_NODE) and Origins.kind_of(totem_origin) == PassiveCatalog.ORIGIN_SHARED_NODE
		and PassiveCatalog.origin_node(TOTEM) == TOTEM_NODE and PassiveCatalog.origin_character(TOTEM) == &""
		and PassiveCatalog.origin_achievement(TOTEM) == &"" and PassiveCatalog.passive_of_node(TOTEM_NODE) == TOTEM,
		"Thunder Totem: exact complete shared origin shared.thunder_totem")
	var totem_described := Origins.describe(null, totem_origin)
	check(int(totem_described.cost) == Contract.TOTEM_COST and String(totem_described.requires_name) == ""
		and int(totem_described.requires_rank) == 0 and StringName(totem_described.lost_on) == Origins.LOST_ON_SHARED_RESPEC
		and not bool(totem_described.owned) and String(totem_described.origin_name) == "shared.thunder_totem"
		and _en(totem_described.origin_name) == "Thunder Totem",
		"Thunder Totem: 8 SP, no prerequisite, the shared respec removes it")
	# Phantom Executioner: the Reaper's SECOND character-tree origin.
	var phantom_origin := PassiveCatalog.origin(Contract.PHANTOM)
	check(phantom_origin == PassiveCatalog.character_origin(REAPER, Contract.PHANTOM_NODE)
		and Origins.kind_of(phantom_origin) == PassiveCatalog.ORIGIN_CHARACTER_NODE
		and PassiveCatalog.origin_character(Contract.PHANTOM) == REAPER and PassiveCatalog.origin_node(Contract.PHANTOM) == Contract.PHANTOM_NODE
		and PassiveCatalog.origin_achievement(Contract.PHANTOM) == &"" and PassiveCatalog.passive_of_node(Contract.PHANTOM_NODE) == Contract.PHANTOM,
		"Phantom Executioner: exact complete character tree origin %s" % Contract.PHANTOM_NODE)
	var phantom_described := Origins.describe(null, phantom_origin)
	check(int(phantom_described.cost) == Contract.PHANTOM_COST and String(phantom_described.requires_name) == "skill_tree.weapon_damage"
		and _en(phantom_described.requires_name) == "Weapon Damage"
		and int(phantom_described.requires_rank) == 1 and StringName(phantom_described.lost_on) == Origins.LOST_ON_CHARACTER_RESPEC
		and not bool(phantom_described.owned) and _en(phantom_described.origin_name) == "Phantom Executioner",
		"Phantom Executioner: 8 SP, needs Weapon Damage 1, the Reaper respec removes it")
	# CHANGED CONTRACT (Carrion Swarm): exactly ONE shipped passive uses an
	# achievement origin, with its exact data.
	var achievement_kind: Array[StringName] = []
	for passive_id in PassiveCatalog.ids():
		if PassiveCatalog.origin_kind(passive_id) == PassiveCatalog.ORIGIN_ACHIEVEMENT:
			achievement_kind.append(passive_id)
	# CHANGED CONTRACT (risk traits): Carrion Swarm stays the FIRST (and only
	# automatic) achievement passive; the three traits follow in catalog order.
	# CHANGED CONTRACT (combat traits): the three combat traits follow them.
	# CHANGED CONTRACT (recovery traits): the three recovery traits follow
	# those (still achievement grants, never automatic entries).
	# CHANGED CONTRACT (fortune traits): the three fortune traits follow the
	# recovery traits (achievement grants, never automatic entries).
	# CHANGED CONTRACT (survival traits): the three survival traits follow the
	# fortune traits (achievement grants, never automatic entries).
	check(achievement_kind == Contract.ACHIEVEMENT_ORIGIN_PASSIVES and achievement_kind.size() == 16
		and achievement_kind[0] == Contract.CARRION and achievement_kind.slice(1, 4) == Contract.RISK_TRAITS
		and achievement_kind.slice(4, 7) == Contract.COMBAT_TRAITS and achievement_kind.slice(7, 10) == Contract.RECOVERY_TRAITS
		and achievement_kind.slice(10, 13) == Contract.FORTUNE_TRAITS and achievement_kind.slice(13) == Contract.SURVIVAL_TRAITS
		and Contract.RECOVERY_TRAITS == [&"vampirism", &"second_wind", &"soul_collector"]
		and Contract.FORTUNE_TRAITS == [&"gambler", &"purified_blood", &"overdrive"]
		and Contract.SURVIVAL_TRAITS == [&"executioner", &"lone_survivor", &"heavyweight"],
		"exactly sixteen shipped passives use an achievement origin (Carrion Swarm first, then the fifteen traits)")
	for trait_id: StringName in Contract.TRAIT_PASSIVES:
		var trait_achievement := StringName(Contract.TRAIT_ACHIEVEMENTS[trait_id])
		var trait_origin := PassiveCatalog.origin(trait_id)
		var trait_described := Origins.describe(null, trait_origin, _achievement_name(trait_achievement))
		check(trait_origin == PassiveCatalog.achievement_origin(trait_achievement) and Origins.is_complete(trait_origin)
			and PassiveCatalog.origin_node(trait_id) == &"" and PassiveCatalog.origin_character(trait_id) == &""
			and int(trait_described.cost) == 0 and StringName(trait_described.lost_on) == Origins.LOST_ON_NOTHING
			and _en(trait_described.origin_name) == String(Contract.TRAIT_ACHIEVEMENT_NAMES[trait_id]),
			"%s: exact achievement origin %s (%s), no price, nothing removes it" % [trait_id, trait_achievement,
				Contract.TRAIT_ACHIEVEMENT_NAMES[trait_id]])
	var carrion_origin := PassiveCatalog.origin(Contract.CARRION)
	check(carrion_origin == PassiveCatalog.achievement_origin(GROUNDED) and Origins.kind_of(carrion_origin) == PassiveCatalog.ORIGIN_ACHIEVEMENT
		and PassiveCatalog.origin_achievement(Contract.CARRION) == GROUNDED and PassiveCatalog.origin_node(Contract.CARRION) == &""
		and PassiveCatalog.origin_character(Contract.CARRION) == &"" and PassiveCatalog.passive_of_node(&"") == PassiveCatalog.NONE,
		"Carrion Swarm: exact complete achievement origin %s (no node, no character)" % GROUNDED)
	var carrion_described := Origins.describe(null, carrion_origin, _achievement_name(GROUNDED))
	check(int(carrion_described.cost) == 0 and _en(carrion_described.origin_name) == "Grounded"
		and StringName(carrion_described.lost_on) == Origins.LOST_ON_NOTHING and not bool(carrion_described.owned),
		"Carrion Swarm: no price, named Grounded, nothing removes it")
	for character_id: StringName in [GUN, REAPER, SCATTER]:
		var listed := false
		for node: Dictionary in TreeCatalog.passive_nodes_for(character_id):
			listed = listed or StringName(node.get("passive", &"")) == TOTEM
		check(not listed, "%s: its tree never lists the shared Thunder Totem" % character_id)
	var copy := PassiveCatalog.origin(WARDEN)
	copy["node"] = &"desert_reaper.walk_speed"
	check(PassiveCatalog.origin_node(WARDEN) == WARDEN_NODE, "origin() is a copy: callers never change the table")
	check(PassiveCatalog.origin(&"thorn_aura").is_empty() and PassiveCatalog.origin_kind(&"thorn_aura") == &""
		and PassiveCatalog.origin_node(&"") == &"", "an unknown passive has no origin")
	check(PassiveCatalog.passive_of_node(&"desert_reaper.no_such_node") == PassiveCatalog.NONE
		and PassiveCatalog.passive_of_node(&"shared.no_such_node") == PassiveCatalog.NONE
		and PassiveCatalog.passive_of_node(StringName(GROUNDED)) == PassiveCatalog.NONE,
		"an unknown node (or an achievement id) sells no passive")
	check(StringName(TreeCatalog.node(WARDEN_NODE).get("passive", &"")) == WARDEN
		and StringName(TreeCatalog.node(SCRAP_NODE).get("character", &"")) == SCATTER, "the tree nodes still sell their passives")
	var fresh := _rich({})
	check(PassiveRules.slot_capacity(fresh) == 1 and SharedCatalog.BASE_PASSIVE_SLOTS == 1 and SharedCatalog.MAX_PASSIVE_SLOTS == 3,
		"slot counts unchanged: 1 free, at most 3")
	check(PassiveCatalog.shared_origin(CURE) == {"kind": &"shared_node", "node": CURE}
		and PassiveCatalog.achievement_origin(GROUNDED) == {"kind": &"achievement", "achievement": GROUNDED},
		"descriptor builders produce plain data")


# -------------------------------------------------------------- character --

func _test_character() -> void:
	var profile := _rich({REAPER: 20, GUN: 20})
	var origin := PassiveCatalog.origin(WARDEN)
	check(not Origins.owns(profile, origin) and not PassiveRules.is_owned(profile, WARDEN), "a fresh profile owns nothing")
	check(bool(TreeRules.purchase(profile, REAPER, REAPER_WALK).ok) and not Origins.owns(profile, origin),
		"the prerequisite alone never grants the passive")
	check(bool(TreeRules.purchase(profile, REAPER, WARDEN_NODE).ok) and profile.economy.points(REAPER) == 20 - 1 - 6,
		"bought for exactly 6 Reaper SP")
	check(Origins.owns(profile, origin) and Origins.owns_character_node(profile, origin) and PassiveRules.is_owned(profile, WARDEN)
		and PassiveRules.owned_passives(profile) == [WARDEN], "owned through its character node")
	check(not Origins.owns_shared_node(profile, origin) and not Origins.owns_achievement(profile, origin),
		"each resolver answers only for its own kind")
	check(PassiveRules.run_loadout(profile, GUN).is_empty(), "nothing is equipped automatically")
	check(bool(PassiveRules.equip(profile, GUN, 0, WARDEN).ok) and PassiveRules.run_loadout(profile, GUN) == [WARDEN],
		"another character equips it")
	check(bool(SharedRules.purchase(profile, GUN, SharedCatalog.NODE_PASSIVE_SLOTS).ok) and PassiveRules.slot_capacity(profile) == 2
		and PassiveRules.check_equip(profile, GUN, 1, WARDEN) == PassiveRules.REASON_ALREADY_EQUIPPED,
		"never the same passive twice in one loadout")
	var reset := TreeRules.respec(profile, REAPER)
	check(bool(reset.ok) and not Origins.owns(profile, origin) and not PassiveRules.is_owned(profile, WARDEN)
		and profile.economy.points(REAPER) == 20, "the Reaper respec removes it and refunds exactly")
	var cleared := PassiveRules.sanitize(profile)
	check(bool(cleared.changed) and PassiveRules.run_loadout(profile, GUN).is_empty(), "the loadout loses it before the next run")
	check(_own_warden(profile) and Origins.owns(profile, origin), "reversible: buying it again owns it again")
	check(PassiveRules.run_loadout(profile, GUN).is_empty(), "re-owning never re-equips it")


# ----------------------------------------------------------------- shared --

func _test_shared() -> void:
	var origin := _shared_origin()
	var profile := _rich({GUN: 10, REAPER: 10, SCATTER: 10})
	check(Origins.kind_of(origin) == PassiveCatalog.ORIGIN_SHARED_NODE and Origins.is_complete(origin), "an existing shared node is complete")
	check(not Origins.owns(profile, origin) and not Origins.owns_shared_node(profile, origin), "not owned before the purchase")
	var quote := Origins.describe(profile, origin)
	check(StringName(quote.origin_kind) == &"shared_node" and int(quote.cost) == 4 and String(quote.origin_name) == "shared.cure_pouch"
		and _en(quote.origin_name) == "Cure Pouch"
		and StringName(quote.origin_node) == CURE and StringName(quote.origin_character) == &""
		and StringName(quote.lost_on) == Origins.LOST_ON_SHARED_RESPEC and not bool(quote.owned),
		"describe: 4 SP for Cure Pouch, lost on the shared respec")
	var bought := SharedRules.purchase(profile, SCATTER, CURE)
	check(bool(bought.ok) and int(bought.cost) == 4, "the viewing character (Scattergunner) buys rank 1 for 4")
	check(profile.economy.points(SCATTER) == 6 and profile.economy.points(GUN) == 10 and profile.economy.points(REAPER) == 10,
		"only the viewing character pays")
	var ledger := profile.shared_progression.ledger(CURE)
	check(ledger.size() == 1 and String((ledger[0] as Dictionary).get("payer", "")) == String(SCATTER),
		"the shared ledger names the real payer")
	check(Origins.owns(profile, origin) and bool(Origins.describe(profile, origin).owned), "owned once the shared node is owned")
	check(not Origins.owns_character_node(profile, origin) and not Origins.owns_achievement(profile, origin),
		"the other resolvers never claim a shared descriptor")
	var before_keys := _top_keys(ProfileCodec.encode(_rich({})))
	var text := ProfileCodec.encode(profile)
	var probed := Origins.owns(profile, origin) and bool(Origins.describe(profile, origin).owned)
	check(probed and ProfileCodec.encode(profile) == text, "resolving is pure: the profile is unchanged")
	check(_top_keys(text) == before_keys and not text.contains("entitle"), "no extra entitlement state is saved")
	var loaded := _decode(text)
	check(loaded != null and Origins.owns(loaded, origin), "save / load keeps the shared ownership")
	check(bool(TreeRules.purchase(profile, SCATTER, SCATTER_WALK).ok) and bool(TreeRules.respec(profile, SCATTER).ok)
		and Origins.owns(profile, origin), "a character tree respec never touches a shared origin")
	var reset := SharedRules.respec(profile)
	check(bool(reset.ok) and reset.refunds == {"scattergunner": 4}, "the shared respec refunds the 4 to the payer only")
	check(not Origins.owns(profile, origin) and SharedRules.rank_of(profile, CURE) == 0, "the shared respec removes the ownership")
	check(profile.economy.points(SCATTER) == 10, "the payer's points are whole again")
	var reloaded := _decode(ProfileCodec.encode(profile))
	check(reloaded != null and not Origins.owns(reloaded, origin), "save / load after the respec: not owned")
	check(bool(SharedRules.purchase(profile, GUN, CURE).ok) and Origins.owns(profile, origin)
		and profile.economy.points(GUN) == 6, "reversible: another viewer buys it again with its own points")


# ------------------------------------------------------------- achievement --

func _test_achievement() -> void:
	var origin := _achievement_origin()
	var profile := _rich({REAPER: 20, GUN: 10})
	check(Origins.kind_of(origin) == PassiveCatalog.ORIGIN_ACHIEVEMENT, "the Grounded descriptor is complete")
	check(_achievement_name(GROUNDED) == "combat.grounded" and _en(_achievement_name(GROUNDED)) == "Grounded",
		"the real catalog names the achievement Grounded")
	check(not Origins.owns(profile, origin) and not profile.has_achievement(GROUNDED), "not owned before it is earned")
	check(profile.grant_achievement(GROUNDED) and Origins.owns(profile, origin) and Origins.owns_achievement(profile, origin),
		"earning the achievement owns it at once")
	var described := Origins.describe(profile, origin, _achievement_name(GROUNDED))
	check(StringName(described.origin_kind) == &"achievement" and StringName(described.origin_achievement) == GROUNDED
		and _en(described.origin_name) == "Grounded" and int(described.cost) == 0
		and StringName(described.lost_on) == Origins.LOST_ON_NOTHING and bool(described.owned),
		"describe: earned Grounded, no price, permanent")
	check(String(Origins.describe(profile, origin).origin_name) == String(GROUNDED), "without a catalog name the id is shown")
	var text := ProfileCodec.encode(profile)
	check(_top_keys(text) == _top_keys(ProfileCodec.encode(_rich({}))) and not text.contains("entitle"),
		"only the achievement itself is saved (no entitlement record)")
	var loaded := _decode(text)
	check(loaded != null and Origins.owns(loaded, origin), "save / load keeps it")
	# An existing save written before passive loadouts existed (schema 4).
	var old_save := _decode(_as_schema(profile, 4))
	check(old_save != null and old_save.has_achievement(GROUNDED) and Origins.owns(old_save, origin),
		"an existing schema-4 save with the earned achievement owns it with no migration step")
	var unearned_old := _decode(_as_schema(_rich({}), 4))
	check(unearned_old != null and not Origins.owns(unearned_old, origin), "an old save without it owns nothing")
	# Permanent through both respecs.
	check(_own_warden(profile) and bool(SharedRules.purchase(profile, GUN, CURE).ok), "character and shared origins owned too")
	check(bool(TreeRules.respec(profile, REAPER).ok) and Origins.owns(profile, origin)
		and not Origins.owns(profile, PassiveCatalog.origin(WARDEN)), "the tree respec keeps the achievement origin")
	check(bool(SharedRules.respec(profile).ok) and Origins.owns(profile, origin)
		and not Origins.owns(profile, _shared_origin()), "the shared respec keeps the achievement origin")
	check(not profile.grant_achievement(GROUNDED) and Origins.owns(profile, origin), "a second grant changes nothing")
	var other := PassiveCatalog.achievement_origin(&"enemies_defeated_1000")
	check(Origins.is_complete(other) and not Origins.owns(profile, other), "a different, unearned achievement is not owned")
	# CHANGED CONTRACT (Carrion Swarm): Grounded now grants exactly ONE shipped
	# passive (Carrion Swarm) and nothing else; the character / shared origins
	# owned above were removed by the respecs.
	check(PassiveRules.owned_passives(profile) == [Contract.CARRION] and PassiveRules.is_owned(profile, Contract.CARRION),
		"Grounded grants exactly Carrion Swarm, kept through both respecs")


# ---------------------------------------------------------------- negative --

func _test_negative() -> void:
	var profile := _rich({REAPER: 20})
	_own_warden(profile)
	profile.grant_achievement(GROUNDED)
	check(bool(SharedRules.purchase(profile, REAPER, CURE).ok), "every real origin is satisfied on this profile")
	# A truly unregistered shared id (a later game's node). shared.thunder_totem
	# is a REAL registered node now and must never serve as the unknown case.
	check(not SharedCatalog.has_node(UNREGISTERED_NODE) and UNREGISTERED_NODE != TOTEM_NODE
		and SharedCatalog.has_node(TOTEM_NODE), "the synthetic shared id is unregistered (the totem node is registered)")
	var cases := [
		[{}, "an empty descriptor"],
		[{"kind": &"trophy", "achievement": GROUNDED}, "an unknown kind"],
		[{"kind": 7, "achievement": GROUNDED}, "a non-string kind"],
		[{"kind": &"achievement"}, "an achievement without an id"],
		[{"kind": &"achievement", "achievement": "Grounded"}, "an invalid achievement key"],
		[{"kind": &"achievement", "achievement": 25}, "a numeric achievement id"],
		[{"kind": &"shared_node"}, "a shared origin without a node"],
		[{"kind": &"shared_node", "node": UNREGISTERED_NODE}, "a later game's (unregistered) shared node"],
		[{"kind": &"character_node", "node": WARDEN_NODE}, "a character origin without a character"],
		[{"kind": &"character_node", "character": GUN, "node": WARDEN_NODE}, "a foreign character node"],
		[{"kind": &"character_node", "character": &"nobody", "node": &"nobody.passive.x"}, "an unknown character"],
		[{"kind": &"character_node", "character": REAPER, "node": &"desert_reaper."}, "an empty node suffix"],
		[{"kind": &"character_node", "character": REAPER}, "a character origin without a node"],
	]
	for entry: Array in cases:
		var origin: Dictionary = entry[0]
		check(not Origins.is_complete(origin) and not Origins.owns(profile, origin), "never owned: %s" % entry[1])
	# A later game's shared node stored in the profile is preserved, never applied.
	profile.shared_progression.nodes[String(UNREGISTERED_NODE)] = [{"payer": "gunslinger", "paid": 6}]
	check(not Origins.owns(profile, PassiveCatalog.shared_origin(UNREGISTERED_NODE)),
		"a stored ledger of an unknown shared node grants nothing")
	check(not Origins.owns(null, PassiveCatalog.origin(WARDEN)) and not Origins.owns(null, _achievement_origin()),
		"a missing profile owns nothing")
	var incomplete := Origins.describe(profile, {"kind": &"trophy"})
	check(StringName(incomplete.origin_kind) == &"" and not bool(incomplete.owned) and int(incomplete.cost) == 0
		and StringName(incomplete.origin_node) == &"" and StringName(incomplete.lost_on) == &"",
		"an incomplete descriptor describes nothing to buy")
	check(not PassiveRules.is_owned(profile, &"thorn_aura") and PassiveRules.check_equip(profile, REAPER, 0, &"thorn_aura")
		== PassiveRules.REASON_UNKNOWN_PASSIVE, "an unknown passive id is still refused")


# ----------------------------------------------------------------- service --

func _test_service() -> void:
	var store := MemoryProfileStore.new(local)
	var seed_profile := _rich({GUN: 10, REAPER: 10})
	seed_profile.grant_achievement(GROUNDED)
	seed_profile.revision = 1
	# An existing save from before passive loadouts (schema 4) with Grounded earned.
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = _as_schema(seed_profile, 4)
	gp.begin_debug_lease({"store": store})
	var profile: ProfileData = gp.get_profile()
	check(profile != null and bool(gp.is_achievement_earned(GROUNDED)) and Origins.owns(profile, _achievement_origin()),
		"the service's loaded old save owns the achievement origin")
	var view: Dictionary = gp.get_passive_loadout_view(GUN)
	var known: Array = view.known
	var expected := [[WARDEN, REAPER, WARDEN_NODE], [SENTINEL, GUN, SENTINEL_NODE], [SCRAP, SCATTER, SCRAP_NODE]]
	# CHANGED CONTRACT (Thunder Totem): four known passives; the first three
	# keep their exact character origins, the fourth is the shared node.
	# CHANGED CONTRACT (Phantom Executioner): five known passives; the fifth is
	# the Reaper's second tree node (checked exactly below).
	# CHANGED CONTRACT (Carrion Swarm): six known passives; the sixth is the
	# achievement origin, owned through the loaded old save's Grounded.
	# CHANGED CONTRACT (risk traits): nine known passives; the three appended
	# traits are known but not owned (this save earned only Grounded).
	# CHANGED CONTRACT (combat traits): twelve known passives; the six traits
	# (risk, then combat) follow Carrion Swarm, none owned by this save.
	# CHANGED CONTRACT (recovery traits): fifteen known passives; the nine
	# traits follow Carrion Swarm, none owned by this save.
	# CHANGED CONTRACT (fortune traits): eighteen known passives; the twelve
	# traits follow Carrion Swarm, none owned by this save.
	# CHANGED CONTRACT (survival traits): twenty-one known passives; the
	# fifteen traits follow Carrion Swarm, none owned by this save.
	check(known.size() == Contract.CATALOG_COUNT and Contract.CATALOG_COUNT == 21, "twenty-one known passives")
	var traits_known := known.size() == 21 and Contract.TRAIT_PASSIVES.size() == 15
	for offset in range(15):
		var trait_known: Dictionary = known[6 + offset] if known.size() > 6 + offset else {}
		var trait_id: StringName = Contract.TRAIT_PASSIVES[offset]
		traits_known = traits_known and StringName(trait_known.get("id", &"")) == trait_id \
			and StringName(trait_known.get("origin_kind", &"")) == &"achievement" and not bool(trait_known.get("owned", true)) \
			and StringName(trait_known.get("origin_achievement", &"")) == StringName(Contract.TRAIT_ACHIEVEMENTS[trait_id])
	check(traits_known, "the fifteen traits follow Carrion Swarm, exact achievement origins, not owned without their achievements")
	var carrion_known: Dictionary = known[5] if known.size() > 5 else {}
	check(StringName(carrion_known.get("id", &"")) == Contract.CARRION
		and StringName(carrion_known.get("origin_kind", &"")) == &"achievement"
		and StringName(carrion_known.get("origin_achievement", &"")) == GROUNDED
		and String(carrion_known.get("origin_name", "")) == "combat.grounded" and _en(carrion_known.get("origin_name", "")) == "Grounded"
		and int(carrion_known.get("cost", -1)) == 0
		and StringName(carrion_known.get("origin_node", &"x")) == &"" and StringName(carrion_known.get("lost_on", &"x")) == &""
		and bool(carrion_known.get("owned", false)),
		"Carrion Swarm: the view carries its exact achievement origin, owned through the old save")
	var phantom_known: Dictionary = known[4] if known.size() > 4 else {}
	check(StringName(phantom_known.get("id", &"")) == Contract.PHANTOM
		and StringName(phantom_known.get("origin_kind", &"")) == &"character_node"
		and StringName(phantom_known.get("origin_character", &"")) == REAPER
		and StringName(phantom_known.get("origin_node", &"")) == Contract.PHANTOM_NODE
		and int(phantom_known.get("cost", -1)) == Contract.PHANTOM_COST
		and String(phantom_known.get("requires_name", "")) == "skill_tree.weapon_damage"
		and _en(phantom_known.get("requires_name", "")) == "Weapon Damage" and int(phantom_known.get("requires_rank", -1)) == 1
		and StringName(phantom_known.get("lost_on", &"")) == &"character_respec" and not bool(phantom_known.get("owned", true)),
		"Phantom Executioner: the view carries its exact Reaper tree origin data")
	var totem_known: Dictionary = known[3] if known.size() > 3 else {}
	check(StringName(totem_known.get("id", &"")) == TOTEM and StringName(totem_known.get("origin_kind", &"")) == &"shared_node"
		and StringName(totem_known.get("origin_node", &"")) == TOTEM_NODE and StringName(totem_known.get("origin_character", &"x")) == &""
		and int(totem_known.get("cost", -1)) == 8 and String(totem_known.get("origin_name", "")) == "shared.thunder_totem"
		and _en(totem_known.get("origin_name", "")) == "Thunder Totem"
		and StringName(totem_known.get("lost_on", &"")) == &"shared_respec" and not bool(totem_known.get("owned", true)),
		"Thunder Totem: the view carries its exact shared origin data")
	for index in range(mini(known.size(), expected.size())):
		var entry: Dictionary = known[index]
		check(StringName(entry.get("id", &"")) == expected[index][0] and StringName(entry.get("origin_kind", &"")) == &"character_node"
			and StringName(entry.get("origin_character", &"")) == expected[index][1]
			and StringName(entry.get("origin_node", &"")) == expected[index][2] and int(entry.get("cost", -1)) == 6
			and String(entry.get("requires_name", "")) == "skill_tree.walking_speed"
			and _en(entry.get("requires_name", "")) == "Walking Speed" and int(entry.get("requires_rank", -1)) == 1
			and StringName(entry.get("origin_achievement", &"x")) == &""
			and StringName(entry.get("lost_on", &"")) == &"character_respec" and not bool(entry.get("owned", true)),
			"%s: the view carries its exact origin data" % expected[index][0])
	check(int(view.capacity) == 1 and int(view.max_slots) == 3, "the view keeps 1 free slot of 3")
	var quote: Dictionary = gp.get_purchase_quote(&"shared", GUN, CURE)
	check(bool(quote.ok) and int(quote.cost) == 4, "the live shared quote: 4 SP for the viewing Gunslinger")
	var bought: Dictionary = gp.purchase_shared_node(GUN, CURE, int(quote.target_rank), int(quote.cost))
	check(bool(bought.ok) and bool(bought.saved) and Origins.owns(gp.get_profile(), _shared_origin()),
		"purchased through the service and saved")
	var disk := _decode(String(store.files[store.path_of(ProfileStore.Copy.PRIMARY)]))
	check(disk != null and Origins.owns(disk, _shared_origin()) and Origins.owns(disk, _achievement_origin())
		and disk.economy.points(GUN) == 6, "on disk: the shared and achievement origins are both owned")
	check(disk != null and _top_keys(String(store.files[store.path_of(ProfileStore.Copy.PRIMARY)]))
		== _top_keys(ProfileCodec.encode(_rich({}))), "the saved file has no extra entitlement section")
	var reset: Dictionary = gp.respec_shared()
	check(bool(reset.ok) and bool(reset.saved) and not Origins.owns(gp.get_profile(), _shared_origin())
		and Origins.owns(gp.get_profile(), _achievement_origin()), "the shared respec removes only the shared origin")
	disk = _decode(String(store.files[store.path_of(ProfileStore.Copy.PRIMARY)]))
	check(disk != null and not Origins.owns(disk, _shared_origin()) and Origins.owns(disk, _achievement_origin())
		and disk.economy.points(GUN) == 10, "on disk after the respec: refund, shared lost, achievement kept")
	var refused: Dictionary = gp.equip_passive(GUN, 0, WARDEN)
	check(not bool(refused.ok) and StringName(refused.reason) == PassiveRules.REASON_NOT_OWNED,
		"an unowned shipped passive is still refused (no auto-grant)")
	check(gp.get_run_passives(GUN).is_empty() and gp.get_run_passives(REAPER).is_empty(), "nothing is equipped automatically")
	gp.end_debug_lease()


# -------------------------------------------------------------------- text --

func _test_text() -> void:
	var text_script: Script = load(TEXT_SCRIPT)
	var modal_script: Script = load(MODAL_SCRIPT)
	var panel_script: Script = load(PANEL_SCRIPT)
	check(text_script != null and modal_script != null and panel_script != null,
		"the text helper, dialog and panel load at runtime")
	if text_script == null or modal_script == null or panel_script == null:
		return
	gl.call("set_locale_now", "en")
	var profile := _rich({})
	var character_known := {"id": WARDEN, "name": "Warden Blades", "owned": false}
	character_known.merge(Origins.describe(profile, PassiveCatalog.origin(WARDEN)))
	var shared_known := {"id": SENTINEL, "name": "Sentinel Revolvers", "owned": false}
	shared_known.merge(Origins.describe(profile, _shared_origin()))
	var achievement_known := {"id": SCRAP, "name": "Scrap Guardians", "owned": false}
	achievement_known.merge(Origins.describe(profile, _achievement_origin(), _achievement_name(GROUNDED)))
	var reaper_name := String(text_script.call("character_name", REAPER))
	check(not reaper_name.is_empty() and reaper_name != String(REAPER), "the character name is readable, not an id")
	check(String(text_script.call("card_locked_text", character_known)) == "Locked: 6 SP in the %s tree" % reaper_name,
		"character card: unchanged price line")
	check(String(text_script.call("card_locked_text", shared_known)) == "Locked: 4 SP for the shared skill Cure Pouch",
		"shared card: price and shared skill name")
	check(String(text_script.call("card_locked_text", achievement_known)) == "Locked: earn the achievement Grounded",
		"achievement card: the achievement name, no price")
	check(String(text_script.call("locked_detail_text", character_known, "Warden Blades"))
		== "Warden Blades: buy it in the %s tree for 6 SP (needs Walking Speed rank 1). Once bought, every character can equip it." % reaper_name,
		"character detail: unchanged")
	check(String(text_script.call("locked_detail_text", shared_known, "X"))
		== "X: buy the shared skill Cure Pouch for 4 SP, paid by the character you are viewing. Once bought, every character can equip it.",
		"shared detail: who pays")
	check(String(text_script.call("locked_detail_text", achievement_known, "X"))
		== "X: earn the achievement Grounded to unlock it for good. Once earned, every character can equip it.",
		"achievement detail: permanent")
	check(String(text_script.call("owned_detail_text", character_known))
		== "Owned through the %s tree. Every character can equip it; a respec of that tree removes it again." % reaper_name,
		"character owned line unchanged")
	check(String(text_script.call("owned_detail_text", shared_known))
		== "Owned through the shared skill Cure Pouch. Every character can equip it; resetting the shared skills removes it again.",
		"shared owned line names the shared reset")
	check(String(text_script.call("owned_detail_text", achievement_known))
		== "Owned through the achievement Grounded. Every character can equip it; no respec removes it.",
		"achievement owned line: no respec removes it")
	check(String(text_script.call("not_owned_reason", character_known)) == String(modal_script.call("reason_text", &"not_owned", -1)),
		"character refusal = the dialog's existing refusal text")
	check(String(text_script.call("not_owned_reason", shared_known)) == "Locked: buy its shared skill first. Nothing was changed."
		and String(text_script.call("not_owned_reason", achievement_known)) == "Locked: earn its achievement first. Nothing was changed.",
		"shared / achievement refusals name their origin")
	check(String(text_script.call("card_locked_text", {"origin_kind": &""})) == "Locked", "an incomplete origin only says Locked")
	var legacy := {"id": WARDEN, "owned": false, "cost": 6, "origin_character": REAPER}
	check(String(text_script.call("card_locked_text", legacy)) == String(text_script.call("card_locked_text", character_known)),
		"an entry without origin_kind is a character tree origin")
	# The dialog's real state line and the loadout panel's real hint.
	var view := {"slots": [{"index": 0, "passive": &"", "locked": false}], "block_reason": &"",
		"known": [character_known, shared_known, achievement_known]}
	var modal: Control = modal_script.new()
	check(String(modal.call("state_text", view, 0, SENTINEL)) == "Locked: 4 SP for the shared skill Cure Pouch"
		and String(modal.call("state_text", view, 0, SCRAP)) == "Locked: earn the achievement Grounded",
		"the selection dialog's card states use the origin")
	modal.free()
	var panel: Control = panel_script.new()
	panel.set("view", view)
	var hint := String(panel.call("hint_text"))
	check(hint.contains("buy the shared skill Cure Pouch for 4 SP") and hint.contains("earn the achievement Grounded")
		and hint.contains("tree for 6 SP"), "the loadout hint names every locked origin")
	panel.free()
	# German and Polish: translated templates and translated source names.
	gl.call("set_locale_now", "de")
	var de_shared := String(text_script.call("card_locked_text", shared_known))
	var de_achievement := String(text_script.call("card_locked_text", achievement_known))
	check(de_shared == "Gesperrt: 4 FP für die gemeinsame Fertigkeit Heilmitteltasche", "DE shared card")
	check(de_achievement == "Gesperrt: Erreiche den Erfolg Vom Himmel geholt", "DE achievement card")
	check(String(text_script.call("owned_detail_text", achievement_known)).begins_with("Im Besitz über den Erfolg Vom Himmel geholt"),
		"DE achievement owned line")
	gl.call("set_locale_now", "pl")
	check(String(text_script.call("card_locked_text", shared_known)) == "Zablokowana: 4 PU za wspólną umiejętność Sakwa na leki", "PL shared card")
	check(String(text_script.call("card_locked_text", achievement_known)) == "Zablokowana: zdobądź osiągnięcie Sprowadzone na ziemię",
		"PL achievement card")
	check(String(text_script.call("locked_detail_text", shared_known, "X")).contains("Sakwa na leki")
		and not String(text_script.call("locked_detail_text", shared_known, "X")).contains("{"), "PL shared detail resolved")
	gl.call("set_locale_now", "en")
	# Catalog entries: each English message is the en.po msgstr of a neutral
	# key that DE / PL carry in the same context with the same placeholders.
	var catalogs := _po_catalogs()
	for language: String in ["en", "de", "pl"]:
		var present := true
		for message: String in NEW_MESSAGES:
			present = present and _po_has(catalogs, language, message)
		check(present, "%s.po carries every origin message" % language)
