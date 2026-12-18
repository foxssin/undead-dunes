extends SceneTree

# ---------------------------------------------------------------------------
# TRAIT CORE (docs/ARCHITECTURE.md "Passives", Traits): the reusable support
# for cardless TRAIT passives, on a SYNTHETIC catalog table that mixes two
# real automatic entries (Warden Blades, Carrion Swarm, copied from the live
# catalog) with four cardless fixture traits, plus the REAL live catalog,
# SkillTreeBuild, UpgradeState, PassiveController, PassiveEffectText and
# PassiveSelectModal helpers. Expectations are independent literals below,
# never production output. Headless; import the project first.
#
#   kinds         data-driven kind (no upgrade_id = trait), ids / kind
#                 filters, category filters incl. a first non-empty Utility,
#                 copies, malformed entries; the live catalog: six automatic
#                 entries each with exactly one card, the six shipped
#                 cardless traits (gameplay: trait_risk.gd and
#                 trait_combat.gd), no fixture id;
#                 validate() on live, fixture and bad tables
#   ownership     fixture traits reuse the real origin descriptors; the
#                 achievement grant owns one on a real ProfileData
#   freeze        the shared slot rule on mixed loadouts (a trait takes one
#                 of the same three slots), capacity clamps, junk; the real
#                 SkillTreeBuild: unchanged automatic freeze, one cached
#                 neutral trait set, fixture ids never reach a live build
#   composition   additive per channel, one multiplication, no stacking
#                 drift, automatic entries never contribute, each trait
#                 once, sanitizing and factor clamps, immutability, exact
#                 bit-neutral empty set
#   offers        real UpgradeState for every character: a bound trait adds
#                 no card, takes no build slot and leaves seeded offers,
#                 picks and build counts identical
#   presentation  no rank rows for a cardless id, exact trait effect lines
#                 in EN / DE / PL, .po entries, modal helpers unchanged for
#                 automatic passives
#   hud           trait HUD data without a rank, no numeral in the HUD line,
#                 a real controller ignores ids outside the live catalog
#
# Summary: "TRAIT CORE checks=N failures=M sections=K/7"; exit 1 on any
# failure or an incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/trait_core.gd
#
# The PassiveController, PassiveEffectText, PassiveSelectModal and
# UpgradeState scripts are loaded at RUNTIME after startup (never preloaded
# or used as annotations): they name autoload-backed helpers.
# ---------------------------------------------------------------------------

const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const PassiveTraits := preload("res://scripts/progression/passives/passive_traits.gd")
const TraitSet := preload("res://scripts/progression/passives/passive_trait_set.gd")
const Origins := preload("res://scripts/progression/passives/passive_origins.gd")
const TreeBuild := preload("res://scripts/progression/skill_trees/skill_tree_build.gd")
const UpgradeCatalog := preload("res://scripts/upgrades/upgrade_catalog.gd")
const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const CONTROLLER_SCRIPT := "res://scripts/passives/passive_controller.gd"
const EFFECT_TEXT_SCRIPT := "res://scripts/ui/menus/passive_effect_text.gd"
const MODAL_SCRIPT := "res://scripts/ui/menus/passive_select_modal.gd"
const UPGRADE_STATE_SCRIPT := "res://scripts/upgrades/upgrade_state.gd"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SECTION_MINIMUMS := {"kinds": 33, "ownership": 7, "freeze": 16, "composition": 26, "offers": 17,
	"presentation": 16, "hud": 7}

const WARDEN := &"warden_blades"
const CARRION := &"carrion_swarm"
const REAPER := &"desert_reaper"
const GROUNDED := &"carrion_vultures_defeated_25"
const CURE_NODE := &"shared.cure_capacity"
const EDGE_NODE := &"desert_reaper.fixture_trait_edge"
# Cardless fixture traits (never shipped, never in the live catalog).
const VIGOR := &"fixture_trait_vigor"
const STRIDE := &"fixture_trait_stride"
const EDGE := &"fixture_trait_edge"
const HOOK := &"fixture_trait_hook"
const HP := &"max_hp"
const WALK := &"walk_speed"
const DAMAGE := &"weapon_damage"
const ARMOUR := &"armour"
const RATE := &"attack_rate"
const ELITE := &"elite_weapon_damage"

# INDEPENDENT EXPECTATIONS of the fixture table (see _fixture_table()).
const FIXTURE_IDS: Array[StringName] = [WARDEN, VIGOR, CARRION, STRIDE, EDGE, HOOK]
const FIXTURE_AUTOMATIC: Array[StringName] = [WARDEN, CARRION]
const FIXTURE_TRAITS: Array[StringName] = [VIGOR, STRIDE, EDGE, HOOK]
const FIXTURE_OFFENSIVE: Array[StringName] = [WARDEN, CARRION, EDGE]
const FIXTURE_DEFENSIVE: Array[StringName] = [STRIDE]
const FIXTURE_UTILITY: Array[StringName] = [VIGOR, HOOK]
# VIGOR + STRIDE + EDGE: hp 0.10 + 0.20, walk 0.05 + 0.10, damage -0.05 + 0.20.
const MIXED_HP_FACTOR := 1.30
const MIXED_WALK_FACTOR := 1.15
const MIXED_DAMAGE_FACTOR := 1.15
# What compounding the same HP bonuses would wrongly give (1.1 x 1.2).
const COMPOUNDED_HP_FACTOR := 1.32
const NOTE_EN := "Trait: active at full strength from the start of every run. It has no level-up card or run ranks and never takes one of the five build skill slots."
const NOTE_DE := "Eigenschaft: wirkt ab dem Start jedes Laufs mit voller Stärke. Sie hat keine Stufenaufstiegskarte und keine Ränge im Lauf und belegt nie einen der fünf Fähigkeitsplätze des Builds."
const NOTE_PL := "Cecha: działa z pełną siłą od początku każdej rozgrywki. Nie ma karty awansu ani rang w rozgrywce i nigdy nie zajmuje żadnego z pięciu miejsc umiejętności zestawu."
const TRAIT_MESSAGES := ["Category: {category} (trait)", "{passive} (trait)", NOTE_EN, "{value}% maximum health",
	"{value}% walking speed", "{value}% weapon damage"]

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var locale: Node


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
	var stamps := _file_stamps()
	locale = root.get_node("GameLocale")
	locale.call("set_locale_now", "en")
	begin_section("kinds")
	_test_kinds()
	end_section()
	begin_section("ownership")
	_test_ownership()
	end_section()
	begin_section("freeze")
	_test_freeze()
	end_section()
	begin_section("composition")
	_test_composition()
	end_section()
	begin_section("offers")
	_test_offers()
	end_section()
	begin_section("presentation")
	_test_presentation()
	end_section()
	begin_section("hud")
	_test_hud()
	end_section()
	locale.call("set_locale_now", "en")
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	print("TRAIT CORE checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func near(a: float, b: float) -> bool:
	return absf(a - b) <= 1e-9


func _trait_entry(passive_id: StringName, display: String, category_id: StringName, origin: Dictionary,
		modifiers: Variant) -> Dictionary:
	# A cardless fixture trait: NO "upgrade_id" key.
	return {"id": passive_id, "origin": origin, "name": display,
		"description": "A synthetic trait of the trait core suite.", "icon": &"passive_slots",
		"category": category_id, "modifiers": modifiers}


func _fixture_table() -> Array:
	# Two REAL automatic entries mixed with four cardless traits (fresh copy).
	# EDGE uses String channel keys on purpose; HOOK has no numbers at all.
	return [PassiveCatalog.entry(WARDEN),
		_trait_entry(VIGOR, "Fixture Vigor", PassiveCatalog.CATEGORY_UTILITY, PassiveCatalog.achievement_origin(GROUNDED),
			{HP: 0.10, WALK: 0.05}),
		PassiveCatalog.entry(CARRION),
		_trait_entry(STRIDE, "Fixture Stride", PassiveCatalog.CATEGORY_DEFENSIVE, PassiveCatalog.shared_origin(CURE_NODE),
			{WALK: 0.10, DAMAGE: -0.05}),
		_trait_entry(EDGE, "Fixture Edge", PassiveCatalog.CATEGORY_OFFENSIVE, PassiveCatalog.character_origin(REAPER, EDGE_NODE),
			{"weapon_damage": 0.20, "max_hp": 0.20}),
		_trait_entry(HOOK, "Fixture Hook", PassiveCatalog.CATEGORY_UTILITY, PassiveCatalog.achievement_origin(GROUNDED), {}),
	]


func _origin_in(table: Array, passive_id: StringName) -> Dictionary:
	var data: Variant = PassiveCatalog.entry_of(table, passive_id).get("origin", {})
	return data if data is Dictionary else {}


func _row(table: Array, index: int) -> Dictionary:
	# A table row by reference (fixture edits).
	return table[index]


func _single_problem(table: Array, fragment: String) -> bool:
	var problems := PassiveTraits.validate(table)
	return problems.size() == 1 and problems[0].contains(fragment)


func _new_state(index: int) -> RefCounted:
	var script: GDScript = load(UPGRADE_STATE_SCRIPT)
	return script.new(CHARACTERS.get_definition(index))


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


# ------------------------------------------------------------------ kinds --

func _test_kinds() -> void:
	var table := _fixture_table()
	check(PassiveCatalog.KINDS == [&"automatic", &"trait"] and PassiveCatalog.KIND_TRAIT == &"trait", "two stable kinds")
	check(PassiveCatalog.ids_of(table) == FIXTURE_IDS, "mixed table: every id in table order")
	check(PassiveCatalog.ids_of(table, &"automatic") == FIXTURE_AUTOMATIC, "kind filter: automatic entries only")
	check(PassiveCatalog.ids_of(table, &"trait") == FIXTURE_TRAITS, "kind filter: cardless traits only")
	for passive_id: StringName in FIXTURE_IDS:
		var expected := &"automatic" if FIXTURE_AUTOMATIC.has(passive_id) else &"trait"
		check(PassiveCatalog.kind_of_entry(PassiveCatalog.entry_of(table, passive_id)) == expected,
			"%s is %s (decided by the upgrade_id key alone)" % [passive_id, expected])
	check(PassiveCatalog.in_category_of(table, &"offensive") == FIXTURE_OFFENSIVE
		and PassiveCatalog.in_category_of(table, &"defensive") == FIXTURE_DEFENSIVE,
		"category filters mix both kinds in table order")
	check(PassiveCatalog.in_category_of(table, &"utility") == FIXTURE_UTILITY and not FIXTURE_UTILITY.is_empty(),
		"the first non-empty Utility filter lists its traits in order")
	check(PassiveCatalog.in_category_of(table, &"") == FIXTURE_IDS and PassiveCatalog.in_category_of(table, &"nope").is_empty(),
		"All = every entry; an unknown category is empty")
	var copy := PassiveCatalog.entry_of(table, VIGOR)
	var copy_mods: Dictionary = copy["modifiers"]
	copy_mods[HP] = 0.9
	var table_mods: Dictionary = _row(table, 1)["modifiers"]
	check(float(table_mods[HP]) == 0.10 and PassiveCatalog.entry_of(table, &"").is_empty()
		and PassiveCatalog.entry_of(table, &"nope").is_empty(), "entry_of returns a deep copy; NONE / unknown = {}")
	check(PassiveCatalog.kind_of_entry({"id": &"x", "upgrade_id": &""}) == &""
		and PassiveCatalog.kind_of_entry({"id": &"x", "upgrade_id": 7}) == &""
		and PassiveCatalog.kind_of_entry({"upgrade_id": &"x"}) == &"" and PassiveCatalog.kind_of_entry({}) == &"",
		"malformed: empty / non-id upgrade_id, missing id, empty entry have no kind")
	check(PassiveCatalog.ids_of([7, "junk", {"name": "no id"}, {"id": VIGOR}]) == [VIGOR], "non-dictionary and id-less rows are skipped")
	# The live catalog: independent contract lists.
	# CHANGED CONTRACT (risk traits): the first three shipped traits; the six
	# automatic passives are unchanged and every trait is still cardless.
	# CHANGED CONTRACT (combat traits): three more shipped traits appended;
	# the first three keep their order (exact prefix).
	# CHANGED CONTRACT (recovery traits): three more appended after the six
	# (exact prefix); still six automatic passives.
	# CHANGED CONTRACT (fortune traits): three more appended after the nine
	# (exact prefix); still six automatic passives.
	# CHANGED CONTRACT (survival traits): three more appended after the twelve
	# (exact prefix); still six automatic passives.
	check(PassiveCatalog.automatic_ids() == Contract.AUTOMATIC_PASSIVES and PassiveCatalog.trait_ids() == Contract.TRAIT_PASSIVES
		and PassiveCatalog.trait_ids() == [&"glass_cannon", &"last_stand", &"momentum", &"berserker", &"iron_skin", &"predator",
			&"vampirism", &"second_wind", &"soul_collector", &"gambler", &"purified_blood", &"overdrive", &"executioner",
			&"lone_survivor", &"heavyweight"]
		and Contract.has_prefix(PassiveCatalog.trait_ids(), [&"glass_cannon", &"last_stand", &"momentum", &"berserker",
			&"iron_skin", &"predator", &"vampirism", &"second_wind", &"soul_collector", &"gambler", &"purified_blood",
			&"overdrive"])
		and Contract.has_prefix(PassiveCatalog.trait_ids(), [&"glass_cannon", &"last_stand", &"momentum", &"berserker",
			&"iron_skin", &"predator", &"vampirism", &"second_wind", &"soul_collector"])
		and Contract.has_prefix(PassiveCatalog.trait_ids(), [&"glass_cannon", &"last_stand", &"momentum", &"berserker",
			&"iron_skin", &"predator"])
		and Contract.has_prefix(PassiveCatalog.trait_ids(), [&"glass_cannon", &"last_stand", &"momentum"])
		and PassiveCatalog.automatic_ids().size() == 6,
		"live: the six automatic passives, then fifteen shipped traits (risk, combat, recovery, fortune, survival groups in order)")
	# CHANGED CONTRACT (recovery traits): Soul Collector appended to Utility
	# after Momentum (Momentum stays first).
	# CHANGED CONTRACT (fortune traits): Gambler and Overdrive appended after
	# Soul Collector (exact prefix).
	check(PassiveCatalog.ids() == Contract.CATALOG_PASSIVES and PassiveCatalog.in_category(&"utility") == Contract.UTILITY
		and PassiveCatalog.in_category(&"utility") == [&"momentum", &"soul_collector", &"gambler", &"overdrive"]
		and Contract.has_prefix(PassiveCatalog.in_category(&"utility"), [&"momentum", &"soul_collector"])
		and Contract.has_prefix(PassiveCatalog.in_category(&"utility"), [&"momentum"]),
		"live: catalog order; Utility holds exactly Momentum, Soul Collector, Gambler, Overdrive")
	var live_cardless := true
	for passive_id: StringName in Contract.TRAIT_PASSIVES:
		live_cardless = live_cardless and PassiveCatalog.upgrade_id(passive_id) == &"" \
			and UpgradeCatalog.passive_card(passive_id) == null and UpgradeCatalog.get_definition(passive_id) == null
	check(live_cardless, "live traits: no upgrade id, no passive card, no card definition")
	var cards_match := true
	for passive_id in PassiveCatalog.automatic_ids():
		var card := UpgradeCatalog.passive_card(passive_id)
		cards_match = cards_match and card != null and card.passive_id == passive_id and card.id == PassiveCatalog.upgrade_id(passive_id)
	check(cards_match, "live: every automatic passive has exactly its own card")
	var card_owners: Array[StringName] = []
	for definition: Variant in UpgradeCatalog.passive_cards():
		card_owners.append((definition as UpgradeDefinition).passive_id)
	check(card_owners == Contract.AUTOMATIC_PASSIVES and card_owners.size() == Contract.AUTOMATIC_COUNT,
		"live: one card per automatic passive, same order (traits never add one)")
	var fixture_leak := false
	for passive_id: StringName in FIXTURE_TRAITS:
		fixture_leak = fixture_leak or PassiveCatalog.has(passive_id) or UpgradeCatalog.passive_card(passive_id) != null \
			or UpgradeCatalog.get_definition(passive_id) != null
	check(not fixture_leak and PassiveCatalog.upgrade_id(VIGOR) == &"", "no fixture id in the live catalog or the card catalog")
	# Validation.
	check(PassiveTraits.validate(PassiveCatalog.PASSIVES).is_empty(), "the live catalog validates")
	check(PassiveTraits.validate(table).is_empty(), "the mixed fixture table validates")
	var duplicate := _fixture_table()
	duplicate.append(PassiveCatalog.entry(WARDEN))
	check(_single_problem(duplicate, "duplicate id"), "a duplicate id is reported")
	var empty_card := PassiveCatalog.entry(WARDEN)
	empty_card["upgrade_id"] = &""
	check(_single_problem([empty_card], "upgrade_id must be"), "an empty upgrade_id is malformed")
	var automatic_mods := PassiveCatalog.entry(WARDEN)
	automatic_mods["modifiers"] = {HP: 0.1}
	check(_single_problem([automatic_mods], "automatic passive has no trait modifiers"), "an automatic entry with modifiers is reported")
	var origin := PassiveCatalog.achievement_origin(GROUNDED)
	# CHANGED CONTRACT (fortune traits): `luck` is a shipped channel now, so the
	# unknown-channel example uses a channel that still does not exist.
	check(_single_problem([_trait_entry(VIGOR, "V", &"utility", origin, {&"mana": 0.1})], "unknown modifier channel"),
		"an unknown channel is reported")
	check(_single_problem([_trait_entry(VIGOR, "V", &"utility", origin, {HP: NAN})], "not a finite number"),
		"a non-finite value is reported")
	check(_single_problem([_trait_entry(VIGOR, "V", &"utility", origin, {HP: 0.0})], "non-zero"), "a zero value is reported")
	check(_single_problem([_trait_entry(VIGOR, "V", &"utility", origin, {WALK: 1.5})], "within"), "an out-of-range value is reported")
	check(_single_problem([_trait_entry(VIGOR, "V", &"utility", origin, [0.1])], "must be a dictionary"),
		"non-dictionary modifiers are reported")
	check(_single_problem([_trait_entry(VIGOR, "V", &"support", origin, {})], "unknown category"), "an unknown category is reported")
	check(_single_problem([_trait_entry(VIGOR, "V", &"utility", {"kind": &"gift"}, {})], "unknown origin kind"),
		"an unknown origin kind is reported")
	check(_single_problem([_trait_entry(VIGOR, "  ", &"utility", origin, {})], "missing name"), "a blank name is reported")
	check(_single_problem([7], "not a dictionary"), "a non-dictionary row is reported")


# -------------------------------------------------------------- ownership --

func _test_ownership() -> void:
	var table := _fixture_table()
	check(Origins.kind_of(_origin_in(table,VIGOR)) == &"achievement"
		and Origins.kind_of(_origin_in(table,STRIDE)) == &"shared_node"
		and Origins.kind_of(_origin_in(table,EDGE)) == &"character_node",
		"fixture traits use the three real origin kinds")
	var profile := ProfileData.create(ProfileOwner.local_owner())
	var grant := _origin_in(table,VIGOR)
	check(not Origins.owns(profile, grant) and not Origins.owns(profile, _origin_in(table,EDGE))
		and not Origins.owns(profile, _origin_in(table,STRIDE)), "a fresh profile owns no fixture trait")
	check(profile.grant_achievement(GROUNDED) and Origins.owns(profile, grant) and Origins.owns_achievement(profile, grant),
		"the achievement grant owns the trait at once (the same rule as Carrion Swarm)")
	check(Origins.owns(profile, PassiveCatalog.origin(CARRION)) and Origins.owns(profile, _origin_in(table,HOOK)),
		"the same achievement owns the automatic grant and the hook-only trait alike")
	check(not profile.grant_achievement(GROUNDED) and Origins.owns(profile, grant), "a second grant changes nothing")
	var described := Origins.describe(profile, grant, "Grounded")
	check(int(described.cost) == 0 and StringName(described.lost_on) == Origins.LOST_ON_NOTHING and bool(described.owned),
		"an achievement trait: no price, nothing removes it")
	check(not Origins.owns(profile, _origin_in(table,EDGE))
		and not Origins.owns(profile, _origin_in(table,STRIDE)),
		"the grant owns nothing of another origin")


# ----------------------------------------------------------------- freeze --

func _test_freeze() -> void:
	var table := _fixture_table()
	check(PassiveTraits.MAX_LOADOUT_SLOTS == Contract.MAX_SLOTS and TreeBuild.MAX_PASSIVE_SLOTS == Contract.MAX_SLOTS,
		"one shared slot maximum (3)")
	var request: Array = [VIGOR, WARDEN, STRIDE, CARRION]
	check(PassiveTraits.freeze_loadout(table, request, 3) == [VIGOR, WARDEN, STRIDE],
		"a trait takes one of the same three slots; the fourth entry is cut")
	check(request == [VIGOR, WARDEN, STRIDE, CARRION], "the request is never modified")
	check(PassiveTraits.freeze_loadout(table, request, 1) == [VIGOR] and PassiveTraits.freeze_loadout(table, request, 2) == [VIGOR, WARDEN],
		"capacity 1 / 2 keep the slot order")
	check(PassiveTraits.freeze_loadout(table, [WARDEN, &"", &"nope", WARDEN, 7, null, EDGE, HOOK], 2) == [WARDEN, EDGE],
		"empty, unknown, repeated and non-id values never take a slot")
	check(PassiveTraits.freeze_loadout(table, FIXTURE_IDS, 9) == [WARDEN, VIGOR, CARRION], "capacity clamps to three")
	check(PassiveTraits.freeze_loadout(table, FIXTURE_IDS, 0).is_empty() and PassiveTraits.freeze_loadout(table, FIXTURE_IDS, -2).is_empty(),
		"no capacity, no passive")
	var typed := PassiveTraits.freeze_loadout(table, ["fixture_trait_vigor"], 3)
	check(typed == [VIGOR] and typeof(typed[0]) == TYPE_STRING_NAME, "String ids become StringNames")
	var malformed := _fixture_table()
	var malformed_row := _row(malformed, 1)
	malformed_row["upgrade_id"] = &""
	check(PassiveTraits.freeze_loadout(malformed, [VIGOR, STRIDE], 3) == [STRIDE], "a malformed entry is never frozen")
	# The real SkillTreeBuild (live catalog).
	var four: Array = [WARDEN, &"sentinel_revolvers", &"scrap_guardians", &"thunder_totem"]
	var full := TreeBuild.new(REAPER, 1.0, 1.0, 1.0, {}, {&"passive_slots": 3}, four)
	check(full.equipped_passives() == [WARDEN, &"sentinel_revolvers", &"scrap_guardians"], "live build: three automatic slots, unchanged")
	var single := TreeBuild.new(REAPER, 1.0, 1.0, 1.0, {}, {}, four)
	check(single.equipped_passives() == [WARDEN], "live build: the free slot holds one")
	var run_traits: TraitSet = full.traits()
	check(run_traits != null and full.traits() == run_traits, "one cached trait set per build")
	check(run_traits.is_empty() and run_traits.is_neutral() and run_traits.ids().is_empty(), "no trait equipped: empty, neutral set")
	var leaked := TreeBuild.new(REAPER, 1.0, 1.0, 1.0, {}, {&"passive_slots": 3}, [VIGOR, WARDEN, EDGE])
	check(leaked.equipped_passives() == [WARDEN] and leaked.traits().is_empty(), "fixture ids never reach a live build")
	var listed := full.equipped_passives()
	listed.append(CARRION)
	check(full.equipped_passives().size() == 3 and full.traits().size() == 0, "the build's lists are copies")
	var neutral := TreeBuild.neutral(REAPER) as TreeBuild
	check(neutral.equipped_passives().is_empty() and neutral.traits().is_neutral(), "a neutral build: no passive, neutral traits")


# ------------------------------------------------------------ composition --

func _test_composition() -> void:
	var table := _fixture_table()
	var mixed := PassiveTraits.build_set(table, [VIGOR, STRIDE, EDGE])
	check(mixed.ids() == [VIGOR, STRIDE, EDGE] and mixed.size() == 3, "three traits in loadout order")
	check(near(mixed.factor(HP), MIXED_HP_FACTOR) and near(mixed.sum(HP), 0.30), "HP: 0.10 + 0.20 added -> x1.30")
	check(not near(mixed.factor(HP), COMPOUNDED_HP_FACTOR), "HP never compounds to x1.32 (no stacking drift)")
	check(near(mixed.factor(WALK), MIXED_WALK_FACTOR) and near(mixed.factor(DAMAGE), MIXED_DAMAGE_FACTOR),
		"walk 0.05 + 0.10, damage -0.05 + 0.20 (String keys accepted)")
	check(near(mixed.apply(HP, 200.0), 260.0) and near(mixed.apply(WALK, 8.0), 9.2) and near(mixed.apply(DAMAGE, 40.0), 46.0),
		"the normal stat is multiplied once by its channel factor")
	var first := mixed.apply(HP, 200.0)
	var again := mixed.apply(HP, 200.0)
	check(first == again and near(mixed.factor(HP), MIXED_HP_FACTOR), "asking again never compounds (no counters)")
	check(not near(mixed.apply(HP, mixed.apply(HP, 200.0)), 260.0), "control: applying the result again WOULD change it")
	# CHANGED CONTRACT (fortune traits): the unknown-channel example is `mana`
	# (`luck` ships now).
	check(near(mixed.factor(&"mana"), 1.0) and mixed.factor(&"mana") == 1.0 and mixed.sum(&"mana") == 0.0
		and mixed.apply(&"mana", 7.25) == 7.25, "an unknown channel is neutral")
	# Mixed with automatic entries: they never contribute.
	var with_auto := PassiveTraits.build_set(table, [WARDEN, VIGOR, CARRION])
	check(with_auto.ids() == [VIGOR] and near(with_auto.factor(HP), 1.10) and near(with_auto.factor(WALK), 1.05)
		and with_auto.factor(DAMAGE) == 1.0, "automatic entries are ignored by the trait set")
	var bad_auto := _fixture_table()
	var bad_row := _row(bad_auto, 0)
	bad_row["modifiers"] = {HP: 0.5}
	check(PassiveTraits.build_set(bad_auto, [WARDEN]).is_empty() and PassiveTraits.build_set(bad_auto, [WARDEN]).factor(HP) == 1.0,
		"even an automatic entry carrying modifiers adds nothing")
	# Each trait once.
	var doubled := PassiveTraits.build_set(table, [VIGOR, VIGOR, "fixture_trait_vigor"])
	check(doubled.size() == 1 and near(doubled.factor(HP), 1.10), "a repeated id counts once (x1.10, never x1.20)")
	var twin := PassiveTraits.build_set(table, [VIGOR, STRIDE, EDGE])
	check(twin.snapshot() == mixed.snapshot(), "the same frozen list builds the same set")
	check(PassiveTraits.build_set(table, [&"nope", &"", 7, null]).is_empty(), "unknown and junk ids build an empty set")
	# Hook-only trait: present, numerically neutral.
	var hook := PassiveTraits.build_set(table, [HOOK])
	check(hook.has(HOOK) and hook.size() == 1 and hook.is_neutral() and hook.modifiers(HOOK).is_empty(),
		"a trait without numbers is in the set yet neutral")
	# Sanitizing and clamps.
	check(TraitSet.sanitize_modifiers({HP: 5.0, WALK: -3.0, DAMAGE: 0.2}) == {HP: 1.0, WALK: -0.5, DAMAGE: 0.2},
		"values clamp into [-0.5, 1.0]")
	# CHANGED CONTRACT (fortune traits): the unknown channel is `mana` (`luck` ships).
	check(TraitSet.sanitize_modifiers({HP: NAN, WALK: INF, DAMAGE: "0.2", &"mana": 0.3}).is_empty()
		and TraitSet.sanitize_modifiers({HP: true}).is_empty() and TraitSet.sanitize_modifiers([0.1]).is_empty(),
		"non-finite, non-number, unknown-channel and non-dictionary data are dropped")
	check(TraitSet.sanitize_modifiers({"walk_speed": 0.2}) == {WALK: 0.2}, "a String channel key is accepted")
	var strong: Array = []
	var weak: Array = []
	for index in range(3):
		strong.append(_trait_entry(StringName("strong_%d" % index), "S", &"utility", PassiveCatalog.achievement_origin(GROUNDED), {HP: 1.0}))
		weak.append(_trait_entry(StringName("weak_%d" % index), "W", &"utility", PassiveCatalog.achievement_origin(GROUNDED), {HP: -0.5}))
	check(PassiveTraits.build_set(strong, PassiveCatalog.ids_of(strong)).factor(HP) == TraitSet.MAX_FACTOR and TraitSet.MAX_FACTOR == 3.0,
		"three +100 % traits clamp to x3.0")
	check(PassiveTraits.build_set(weak, PassiveCatalog.ids_of(weak)).factor(HP) == TraitSet.MIN_FACTOR and TraitSet.MIN_FACTOR == 0.25,
		"three -50 % traits clamp to x0.25")
	# Immutability.
	var source: Array = [VIGOR]
	var mutable_table := _fixture_table()
	var frozen := PassiveTraits.build_set(mutable_table, source)
	source.append(EDGE)
	var live_mods: Dictionary = _row(mutable_table, 1)["modifiers"]
	live_mods[HP] = 0.9
	check(frozen.ids() == [VIGOR] and near(frozen.factor(HP), 1.10), "later edits of the list or the table never reach the set")
	var ids_copy := frozen.ids()
	ids_copy.append(EDGE)
	var mods_copy := frozen.modifiers(VIGOR)
	mods_copy[HP] = 0.9
	check(frozen.ids() == [VIGOR] and near(frozen.modifiers(VIGOR)[HP], 0.10), "getters return copies")
	check(not frozen.has_method(&"set_factor") and not frozen.has_method(&"add") and not frozen.has_method(&"clear"),
		"no mutator exists")
	# Bit-exact neutrality of the empty set.
	var empty := TraitSet.new()
	var neutral_ok := empty.is_empty() and empty.is_neutral()
	for value: float in [0.1 + 0.2, 123.456, 1e-300, -7.0, 0.0, 8.0]:
		for channel: StringName in TraitSet.CHANNELS:
			neutral_ok = neutral_ok and empty.apply(channel, value) == value and empty.factor(channel) == 1.0
	check(neutral_ok, "no trait: every factor exactly 1.0 and apply() returns the value bit-exact")
	# CHANGED CONTRACT (combat traits): three channels appended after the
	# first three (exact prefix); armour is an additive POINT channel, so the
	# neutral snapshot lists it under "points" with 0.0, never as a factor.
	# CHANGED CONTRACT (recovery traits): the run-level XP channel is appended
	# seventh; the six earlier channels are an exact prefix and it is a
	# relative factor (1.0 in the neutral snapshot), never points.
	# CHANGED CONTRACT (fortune traits): luck (an additive POINT channel like
	# armour), infection_rate and ultimate_charge (relative factors) are
	# appended eighth to tenth; the seven earlier channels are an exact prefix.
	check(TraitSet.CHANNELS == [HP, WALK, DAMAGE, ARMOUR, RATE, ELITE, &"run_xp", &"luck", &"infection_rate", &"ultimate_charge"]
		and Contract.has_prefix(TraitSet.CHANNELS, [HP, WALK, DAMAGE, ARMOUR, RATE, ELITE, &"run_xp"])
		and Contract.has_prefix(TraitSet.CHANNELS, [HP, WALK, DAMAGE, ARMOUR, RATE, ELITE])
		and Contract.has_prefix(TraitSet.CHANNELS, [HP, WALK, DAMAGE])
		and TraitSet.POINT_CHANNELS == [ARMOUR, &"luck"],
		"ten numeric channels in a stable order (the first seven unchanged); armour and luck are points")
	check(empty.snapshot() == {"traits": [], "factors": {HP: 1.0, WALK: 1.0, DAMAGE: 1.0, RATE: 1.0, ELITE: 1.0, &"run_xp": 1.0,
			&"infection_rate": 1.0, &"ultimate_charge": 1.0},
		"points": {ARMOUR: 0.0, &"luck": 0.0}} and empty.run_xp_bonus() == 0.0 and empty.effects().is_empty()
		and empty.rescue_charges() == 0 and empty.rescue_health() == 0.0 and empty.kill_heal_rules().is_empty()
		and empty.luck_points() == 0.0 and empty.infection_countdown_rate() == 1.0 and empty.ultimate_charge_factor() == 1.0,
		"neutral snapshot; no XP bonus, effect, rescue, kill heal, Luck points, countdown or charge change")
	check(PassiveTraits.run_set([WARDEN, &"sentinel_revolvers"]).is_neutral() and PassiveTraits.run_set([VIGOR]).is_empty(),
		"the live run set of automatic passives (or fixture ids) is neutral")


# ----------------------------------------------------------------- offers --

func _test_offers() -> void:
	for passive_id: StringName in FIXTURE_TRAITS:
		check(UpgradeCatalog.passive_card(passive_id) == null, "%s: no level-up card exists" % passive_id)
	for index in range(CHARACTERS.count()):
		var character_id := CHARACTERS.get_definition(index).id
		var plain := _new_state(index)
		var with_traits := _new_state(index)
		var base_pool := (plain.get("pool") as Array).size()
		plain.call("bind_passives", [WARDEN])
		with_traits.call("bind_passives", [VIGOR, WARDEN, EDGE])
		check((with_traits.get("pool") as Array).size() == base_pool + 1 and (plain.get("pool") as Array).size() == base_pool + 1
			and (with_traits.get("equipped_passives") as Array) == [WARDEN],
			"%s: a bound trait adds no card; only Warden's card joins" % character_id)
		var rng_plain := RandomNumberGenerator.new()
		var rng_traits := RandomNumberGenerator.new()
		rng_plain.seed = 7100 + index
		rng_traits.seed = 7100 + index
		var same := true
		var never_trait := true
		var draws := 0
		for step in range(14):
			var offers_plain: Array = plain.call("generate_offers", rng_plain, 3)
			var offers_traits: Array = with_traits.call("generate_offers", rng_traits, 3)
			same = same and offers_plain == offers_traits
			for offered: Variant in offers_traits:
				never_trait = never_trait and not FIXTURE_TRAITS.has(StringName(offered))
			if offers_plain.is_empty():
				break
			draws += 1
			plain.call("apply", offers_plain[0])
			with_traits.call("apply", offers_traits[0])
		check(same and never_trait and draws >= 5, "%s: seeded offers and picks are identical; never a trait" % character_id)
		check(int(with_traits.call("get_selected_count")) == int(plain.call("get_selected_count"))
			and (with_traits.get("history") as Array) == (plain.get("history") as Array),
			"%s: traits take no build slot" % character_id)
		check(StringName(with_traits.call("check_rank_up", VIGOR)) == &"unknown"
			and int(with_traits.call("passive_rank", VIGOR)) == 0 and not bool(with_traits.call("has_passive", VIGOR)),
			"%s: a trait has no card rank to raise" % character_id)
		# Only traits bound: the exact unbound pool and offers.
		var unbound := _new_state(index)
		var only_traits := _new_state(index)
		only_traits.call("bind_passives", [VIGOR, STRIDE, HOOK])
		var rng_a := RandomNumberGenerator.new()
		var rng_b := RandomNumberGenerator.new()
		rng_a.seed = 9300 + index
		rng_b.seed = 9300 + index
		var unchanged := (only_traits.get("pool") as Array).size() == (unbound.get("pool") as Array).size() \
			and (only_traits.get("equipped_passives") as Array).is_empty()
		for step in range(8):
			unchanged = unchanged and (unbound.call("generate_offers", rng_a, 3) as Array) == (only_traits.call("generate_offers", rng_b, 3) as Array)
		check(unchanged, "%s: a traits-only loadout keeps the exact unbound pool and offers" % character_id)


# ----------------------------------------------------------- presentation --

func _test_presentation() -> void:
	var Effect: Script = load(EFFECT_TEXT_SCRIPT)
	var Modal: Script = load(MODAL_SCRIPT)
	check(Effect != null and Modal != null, "the effect text and dialog scripts load at runtime")
	check(int(Effect.call("max_rank", VIGOR)) == 0
		and (Effect.call("upgrade_ranks", VIGOR) as Dictionary) == {"max_rank": 0, "ranks": [], "general": []},
		"a cardless id: max rank 0, no rank rows, no general rows")
	var ranked := true
	for passive_id in Contract.AUTOMATIC_PASSIVES:
		ranked = ranked and int(Effect.call("max_rank", passive_id)) > 0
	check(ranked, "every automatic passive still has run ranks")
	check(String(Effect.call("base_text", VIGOR)).is_empty(), "no text for an id outside the live catalog")
	check(Effect.call("trait_rows", {HP: 0.10, WALK: 0.05}) == PackedStringArray(["+10% maximum health", "+5% walking speed"]),
		"EN rows in channel order")
	# CHANGED CONTRACT (fortune traits): the junk channel is `mana` (`luck` ships).
	check(Effect.call("trait_rows", {DAMAGE: -0.05, WALK: 0.125, &"mana": 0.3, HP: NAN})
		== PackedStringArray(["+12.5% walking speed", "-5% weapon damage"]), "EN: signed, one decimal, junk dropped")
	check(String(Effect.call("trait_text", {HP: 0.10, WALK: 0.05})) == NOTE_EN + "\n+10% maximum health\n+5% walking speed",
		"EN: the full-strength note, then the rows")
	check(String(Effect.call("trait_text", {})) == NOTE_EN, "a trait without numbers shows only the note")
	# CHANGED CONTRACT (combat traits): one message per appended channel,
	# after the first four (exact prefix).
	# CHANGED CONTRACT (recovery traits): the run-level XP message appended
	# after the seven earlier messages (exact prefix).
	var earlier_messages := PackedStringArray([NOTE_EN, "{value}% maximum health", "{value}% walking speed",
		"{value}% weapon damage", "{value} percentage points armour (total armour still at most 50%)", "{value}% attack rate",
		"{value}% weapon damage against elites and bosses only"])
	# CHANGED CONTRACT (fortune traits): the Luck, countdown and Ultimate
	# charge messages appended after the eight earlier messages (exact prefix).
	# The source messages are neutral keys; their English (en.po) is compared.
	var trait_sources: PackedStringArray = Effect.call("source_messages")
	var trait_english := _en_list(trait_sources)
	check(trait_sources.size() == 11 and trait_english.size() == 11 and trait_english.slice(0, 7) == earlier_messages
		and trait_english[7] == "{value}% experience for your run level only (no Skill Points, Coins or mutation effects)"
		and trait_english[8] == "{value}% Luck (relative Coin and Medkit drop chance, added like Fortune; rewards and guaranteed drops unchanged)"
		and trait_english[9] == "{value}% infection countdown speed (extra infecting hits, immunity, Cures and other timers unchanged)"
		and trait_english[10] == "{value}% Ultimate charge from active combat time and direct weapon kills ({kill} s instead of {base} s per kill); a full charge is still {charge} s, at most {cap} s of it from kills",
		"the trait source messages")
	locale.call("set_locale_now", "de")
	check(Effect.call("trait_rows", {WALK: 0.125, DAMAGE: -0.05}) == PackedStringArray(["+12,5 % Laufgeschwindigkeit", "-5 % Waffenschaden"])
		and String(Effect.call("trait_text", {})) == NOTE_DE, "DE: decimal comma, translated rows and note")
	locale.call("set_locale_now", "pl")
	check(Effect.call("trait_rows", {HP: 0.10, DAMAGE: 0.20}) == PackedStringArray(["+10% maksymalnego zdrowia", "+20% obrażeń broni"])
		and String(Effect.call("trait_text", {})) == NOTE_PL, "PL: translated rows and note")
	locale.call("set_locale_now", "en")
	# Catalog entries: each English message is the en.po msgstr of a neutral
	# key that DE / PL carry in the same context with the same placeholders.
	var catalogs := _po_catalogs()
	for language: String in ["en", "de", "pl"]:
		var present := true
		for message: String in TRAIT_MESSAGES:
			present = present and _po_has(catalogs, language, message)
		check(present, "%s.po carries every trait message" % language)
	check(String(Modal.call("card_name", WARDEN)) == "Warden Blades" and String(Modal.call("card_name", VIGOR)) == "",
		"an automatic card name is unmarked; a non-catalog id has no name")
	# category_message() returns the line's key (rendered by the dialog).
	check(String(Modal.call("category_message", WARDEN)) == "shared.category_category"
		and _en(Modal.call("category_message", WARDEN)) == "Category: {category}"
		and String(Modal.call("category_message", VIGOR)) == "shared.category_category",
		"the automatic category line is unchanged; only a live trait is marked")
	check(String(Modal.call("category_message", &"momentum")) == "shared.category_category_trait"
		and _en(Modal.call("category_message", &"momentum")) == "Category: {category} (trait)"
		and String(Modal.call("card_name", &"glass_cannon")) == "Glass Cannon (trait)",
		"a shipped trait is marked on its card and category line")


# -------------------------------------------------------------------- hud --

func _test_hud() -> void:
	var table := _fixture_table()
	var Controller: Script = load(CONTROLLER_SCRIPT)
	var vigor := PassiveTraits.hud_entry(table, VIGOR, false)
	check(vigor.size() == 5 and not vigor.has("rank") and StringName(vigor.get("id", &"")) == VIGOR
		and StringName(vigor.get("kind", &"")) == &"trait" and String(vigor.get("name", "")) == "Fixture Vigor"
		and not bool(vigor.get("closed", true)), "trait HUD data: id, name, kind, modifiers, closed; NO rank")
	check(vigor.get("modifiers", {}) == {HP: 0.10, WALK: 0.05}, "trait HUD data carries its sanitized modifiers")
	check(PassiveTraits.hud_entry(table, WARDEN, false).is_empty() and PassiveTraits.hud_entry(table, &"nope", false).is_empty(),
		"automatic and unknown ids get no trait HUD entry")
	var injected := vigor.duplicate()
	injected["rank"] = 3
	var entries: Array[Dictionary] = [{"id": WARDEN, "name": "Warden Blades", "rank": 2}, injected]
	check(String(Controller.call("hud_line", entries)) == "Passives: Warden Blades II, Fixture Vigor",
		"the HUD line ranks the automatic passive and never numbers a trait")
	var only: Array[Dictionary] = [PassiveTraits.hud_entry(table, HOOK, true)]
	check(String(Controller.call("hud_line", only)) == "Passives: Fixture Hook", "a trait-only line has no numeral")
	var controller: Node = Controller.new()
	var accepted := bool(controller.call("setup", null, null, [VIGOR, EDGE, &"thorn_aura"], Callable()))
	check(accepted and (controller.get("equipped") as Array).is_empty() and (controller.call("hud_state") as Dictionary).is_empty(),
		"a real controller ignores ids outside the live catalog: nothing equipped, empty HUD")
	check(not bool(controller.call("setup", null, null, [WARDEN], Callable())) and int(controller.get("setups_refused")) == 1
		and controller.get_child_count() == 0, "a second setup is refused; no effect or view was composed")
	controller.free()
