extends SceneTree

# ---------------------------------------------------------------------------
# SCRAP GUARDIANS (docs/ARCHITECTURE.md "Passives"): the pure rules, the
# run-rank card in the level-up pool (alone and with Warden Blades and
# Sentinel Revolvers), its texts in EN/DE/PL, the Skill Tree node, the
# effect's charge / recharge / rank state machine on a bare actor, the fixed
# view pools, the block cue and the icon, and the controller's composition
# of all three passives. Headless, no arena (real-arena behaviour:
# scrap_guardians_gameplay.gd). Import the project in the editor first.
#
#
#   rules         2 shields, 2.2 m orbit at 1.4 m (lobs cross it in reach), 3.2 s per turn, 0.9 m, 0.32 m drawn
#                 radius + the projectile radius, 1 charge / 4 s; I 3 s, II a
#                 third shield, III two charges; bounded budgets
#   pool          the card is in no base pool; bind adds it when equipped;
#                 equipping takes no slot, rank I one slot; max rank 3; with
#                 Warden + Sentinel all three are independent
#   presentation  card rows (I recharge, II shields, III capacity + no free
#                 charge, always the rules + parity lines; row numbers =
#                 Rules), the drawn shield = 2 x SHIELD_RADIUS, the Skill
#                 Tree detail text, EN / DE / PL titles and every source
#                 message in all .po
#   tree          scattergunner.passive.scrap_guardians: stride, tier 1, 6
#                 Scattergunner SP, requires Walking Speed I; Dragon Breath's
#                 path is unchanged; a generated icon
#   effect        a bare actor: orbit geometry, MAX_STEP clamp (no catch-up),
#                 one charge per 4 s of active time, rank I caps a running
#                 countdown (no refill), rank II adds a third shield without a
#                 sweep across the re-arranged orbit, rank III adds an EMPTY
#                 place (3 s), charges one after the other, travel keeps
#                 charges, close stops everything, a new effect starts full
#   view          3 shields + 4 sparks created once; dimmed while empty;
#                 sparks reuse; clear hides everything; every shield sprite
#                 spans 2 x SHIELD_RADIUS, radius variants rescale it
#   assets        the scrap_block cue (own one-voice group, never steals)
#   compose       one controller composes Warden + Sentinel + Scrap once; the
#                 interceptor is the Scrap effect; a result closes it
#
# Summary: "SCRAP GUARDIANS checks=N failures=M sections=K/9"; exit 1 on any
# failure or an incomplete section.
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/scrap_guardians.gd
# ---------------------------------------------------------------------------

const Rules := preload("res://scripts/passives/scrap_guardians_rules.gd")
const ScrapEffect := preload("res://scripts/passives/scrap_guardians_effect.gd")
const ScrapView := preload("res://scripts/passives/scrap_guardians_view.gd")
const WardenRules := preload("res://scripts/passives/warden_blades_rules.gd")
const SentinelRules := preload("res://scripts/passives/sentinel_revolvers_rules.gd")
const PassiveController := preload("res://scripts/passives/passive_controller.gd")
const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const TreeCatalog := preload("res://scripts/progression/skill_trees/skill_tree_catalog.gd")
const UpgradeCatalog := preload("res://scripts/upgrades/upgrade_catalog.gd")
const IconArt := preload("res://scripts/ui/menus/skill_icon_art.gd")
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const SoundBank := preload("res://scripts/audio/sound_bank.gd")
const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
# Loaded at runtime: the modal script names the GameLocale autoload.
const SKILL_TREE_MODAL_PATH := "res://scripts/ui/menus/skill_tree_modal.gd"
const SECTION_MINIMUMS := {"rules": 16, "pool": 14, "presentation": 16, "tree": 8, "effect": 26, "view": 8, "assets": 5,
	"compose": 7}
const CARD := &"scrap_guardians"
const NODE_ID := &"scattergunner.passive.scrap_guardians"

var checks := 0
var failures := 0
var section := ""
var section_counts := {}
var sections_complete := 0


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
	var gl := root.get_node("GameLocale")
	var ga := root.get_node("GameAudio")
	gl.call("begin_debug_lease")
	ga.set("debug_persistence_leases", int(ga.get("debug_persistence_leases")) + 1)
	gl.call("set_locale_now", "en")
	begin_section("rules")
	_test_rules()
	end_section()
	begin_section("pool")
	_test_pool()
	end_section()
	begin_section("presentation")
	_test_presentation()
	end_section()
	begin_section("tree")
	_test_tree()
	end_section()
	begin_section("effect")
	await _test_effect()
	end_section()
	begin_section("view")
	await _test_view()
	end_section()
	begin_section("assets")
	_test_assets()
	end_section()
	begin_section("compose")
	await _test_compose()
	end_section()
	gl.call("set_locale_now", "en")
	ga.call("stop_all_sfx")
	ga.set("debug_persistence_leases", maxi(0, int(ga.get("debug_persistence_leases")) - 1))
	gl.call("end_debug_lease")
	print("SCRAP GUARDIANS checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


func _state(character_index: int) -> UpgradeState:
	return UpgradeState.new(CHARACTERS.get_definition(character_index))


func _row(view: Dictionary, key: StringName) -> Dictionary:
	for row: Dictionary in view.get("rows", []):
		if StringName(row.key) == key:
			return row
	return {}


func _row_keys(view: Dictionary) -> Array:
	var keys: Array = []
	for row: Dictionary in view.get("rows", []):
		keys.append(row.key)
	return keys


# ---------------------------------------------------- message key helpers --
# Stored text is a stable neutral KEY; localization/en.po msgstr is the
# authoritative English. Every check keeps its own independent English literal.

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


func _advance_seconds(effect: ScrapEffect, seconds: float, rank: int) -> void:
	for index in range(int(roundf(seconds / Rules.MAX_STEP))):
		effect.advance(Rules.MAX_STEP, rank)


# ------------------------------------------------------------------ rules --

func _test_rules() -> void:
	check(Rules.ID == PassiveCatalog.SCRAP_GUARDIANS and Rules.CARD_ID == CARD and Rules.MAX_RANK == 3, "stable ids, max rank 3")
	# CHANGED CONTRACT (passive formation): the compact inner ring is 2.2 m
	# (clear of the hero sprite and of both floating revolvers on screen) at
	# 1.4 m, where descending lobs cross a ring of that radius.
	check(Rules.BASE_SHIELDS == 2 and Rules.ORBIT_RADIUS == 2.2 and Rules.REVOLUTION_SECONDS == 3.2 and Rules.HIT_HEIGHT == 1.4,
		"two shields on a 2.2 m orbit, 3.2 s per turn, 1.4 m high")
	# The block function of the wider ring: the shipped lobs (Bloated spit
	# from 0.9 m at 6 m/s / 35 deg, flesh throw from 1.1 m at 7 m/s / 25 deg)
	# cross 2.2 m before their target within the shield's contact reach.
	var lobs_met := true
	for lob: Array in [[0.9, 6.0, 35.0, 0.22], [1.1, 7.0, 25.0, 0.18]]:
		for distance: float in [3.0, 5.0, 7.0, 9.0]:
			var flight := distance / float(lob[1])
			var rise := float(lob[1]) * tan(deg_to_rad(float(lob[2])))
			var gravity := 2.0 * (float(lob[0]) + rise * flight - float(lob[3])) / (flight * flight)
			var at := flight - Rules.ORBIT_RADIUS / float(lob[1])
			var height := float(lob[0]) + rise * at - 0.5 * gravity * at * at
			lobs_met = lobs_met and absf(height - Rules.HIT_HEIGHT) < Rules.contact_radius(float(lob[3])) - 0.1
	check(lobs_met, "every shipped lob from 3 to 9 m crosses the ring within the shield's reach (0.1 m to spare)")
	check(Rules.SHIELD_RADIUS == 0.32 and is_equal_approx(Rules.contact_radius(0.22), 0.54) and Rules.contact_radius(-1.0) == 0.32,
		"drawn 0.32 m + the real projectile radius")
	check(Rules.BASE_CAPACITY == 1 and Rules.BASE_RECHARGE == 4.0, "one shared charge, 4 s")
	check(Rules.recharge_seconds(0) == 4.0 and Rules.recharge_seconds(1) == 3.0 and Rules.recharge_seconds(3) == 3.0,
		"rank I: 3 s (cumulative)")
	check(Rules.shield_count(0) == 2 and Rules.shield_count(1) == 2 and Rules.shield_count(2) == 3 and Rules.shield_count(3) == 3,
		"rank II: a third shield")
	check(Rules.capacity(0) == 1 and Rules.capacity(2) == 1 and Rules.capacity(3) == 2, "rank III: two charges")
	check(Rules.clamp_rank(-4) == 0 and Rules.clamp_rank(9) == 3 and Rules.capacity(99) == 2, "ranks clamp")
	check(is_equal_approx(Rules.angular_speed(), TAU / 3.2), "one revolution per 3.2 s")
	for count: int in [2, 3]:
		var spaced := true
		for index in range(count):
			var offset := Rules.shield_offset(0.4, index, count)
			# Vector3 components are 32-bit floats: compare the height with a
			# vector-geometry tolerance, not against the 64-bit literal.
			spaced = spaced and is_equal_approx(Vector2(offset.x, offset.z).length(), 2.2) and absf(offset.y - 1.4) < 0.0001
			var next := Rules.shield_offset(0.4, (index + 1) % count, count)
			var gap := wrapf(atan2(next.z, next.x) - atan2(offset.z, offset.x), 0.0, TAU)
			spaced = spaced and is_equal_approx(gap, TAU / float(count))
		check(spaced, "%d shields evenly spaced on the orbit at 1.4 m" % count)
	check(Rules.MAX_SHIELDS == 3 and is_equal_approx(Rules.MAX_STEP, 0.05) and Rules.CLAIM_MEMORY >= 12 and Rules.CUE_FLOOR > 0.0,
		"fixed budgets: 3 shields, 1/20 s steps, claim memory, cue floor")
	var effect := Rules.rank_effect(3)
	check(int(effect.shields) == 3 and int(effect.capacity) == 2 and float(effect.recharge) == 3.0 and float(effect.radius) == 2.2,
		"rank_effect(3) states the cumulative numbers")
	check(Rules.BLOCK_SFX == &"scrap_block", "one block cue id")
	check(Rules.rank_effect(0).shield_radius == 0.32 and Rules.rank_effect(0).height == 1.4, "rank_effect names the hit geometry")
	# CHANGED CONTRACT (Thunder Totem appended fourth): Scrap Guardians stays third.
	check(Contract.has_prefix(PassiveCatalog.ids(), [WardenRules.ID, SentinelRules.ID, Rules.ID]) and PassiveCatalog.ids()[2] == Rules.ID
		and PassiveCatalog.ids() == Contract.CATALOG_PASSIVES, "catalog: Scrap Guardians appended third")


# ------------------------------------------------------------------- pool --

func _test_pool() -> void:
	var card := UpgradeCatalog.passive_card(Rules.ID)
	check(card != null and card.id == CARD and card.max_rank == 3 and card.passive_id == Rules.ID and card.is_passive_card()
		and card.rank_values.is_empty(), "one passive card, max rank 3, no weapon stats")
	# CHANGED CONTRACT (Thunder Totem): one passive card per shipped passive (four);
	# the Scrap card stays the third.
	check(UpgradeCatalog.validate().is_empty() and UpgradeCatalog.passive_cards().size() == Contract.AUTOMATIC_COUNT
		and (UpgradeCatalog.passive_cards()[2] as UpgradeDefinition).passive_id == Rules.ID,
		"the catalog validates; one passive card per passive, Scrap Guardians third")
	for index in range(CHARACTERS.count()):
		var definition := CHARACTERS.get_definition(index)
		var ids: Array[StringName] = []
		for upgrade in UpgradeCatalog.for_character(definition.id):
			ids.append(upgrade.id)
		check(not ids.has(CARD) and _state(index).check_rank_up(CARD) == UpgradeState.REASON_NOT_IN_POOL,
			"%s: not in the base pool, never offered unequipped" % definition.id)
	var state := _state(2)
	var size := state.pool.size()
	check(state.bind_passives([Rules.ID, Rules.ID, &"junk"]) and state.pool.size() == size + 1, "binding adds the card once")
	check(state.passive_rank(Rules.ID) == 0 and state.get_selected_count() == 0, "equipped: base form, no build slot")
	var damage_before := state.get_stats().damage
	check(state.apply(CARD) and state.passive_rank(Rules.ID) == 1 and state.get_selected_count() == 1, "rank I takes one slot")
	check(state.apply(CARD) and state.apply(CARD) and state.passive_rank(Rules.ID) == 3 and state.get_selected_count() == 1,
		"ranks II and III take no further slot")
	check(not state.apply(CARD) and state.check_rank_up(CARD) == UpgradeState.REASON_MAXED, "no rank IV")
	check(is_equal_approx(state.get_stats().damage, damage_before), "passive ranks never change weapon stats")
	for index in range(CHARACTERS.count()):
		var all := _state(index)
		var base_size := all.pool.size()
		check(all.bind_passives([WardenRules.ID, SentinelRules.ID, Rules.ID]) and all.pool.size() == base_size + 3
			and all.get_selected_count() == 0, "%d: all three cards join; equipping takes no slot" % index)
		all.apply(CARD)
		all.apply(&"sentinel_revolvers")
		all.apply(&"sentinel_revolvers")
		check(all.passive_rank(Rules.ID) == 1 and all.passive_rank(SentinelRules.ID) == 2 and all.passive_rank(WardenRules.ID) == 0
			and all.get_selected_count() == 2, "%d: independent ranks, one slot per improved family" % index)


# ----------------------------------------------------------- presentation --

func _test_presentation() -> void:
	var state := _state(2)
	state.bind_passives([Rules.ID])
	var first := UpgradePresentation.describe(state, CARD)
	check(_row_keys(first).has(&"scrap_recharge") and _row_keys(first).has(&"scrap_rules") and not _row_keys(first).has(&"scrap_shields"),
		"rank I: the recharge row and the rules line")
	var recharge := _row(first, &"scrap_recharge")
	check(is_equal_approx(float(recharge.before), 4.0) and is_equal_approx(float(recharge.after), 3.0)
		and String(recharge.text).begins_with("Recharge: one charge every"), "rank I: 4 s -> 3 s (%s)" % recharge.text)
	check(String(first.title) == "SCRAP GUARDIANS" and String(first.rank) == "Next rank: 1/3", "title and next rank 1/3")
	state.apply(CARD)
	var second := UpgradePresentation.describe(state, CARD)
	check(String(_row(second, &"scrap_shields").text) == "Shields: 2 -> 3, sharing the same charges", "rank II text")
	state.apply(CARD)
	var third := UpgradePresentation.describe(state, CARD)
	var capacity := _row(third, &"scrap_capacity")
	check(int(capacity.before) == 1 and int(capacity.after) == 2 and String(capacity.text).begins_with("Stored charges: 1 -> 2, still one per"),
		"rank III capacity text: %s" % capacity.text)
	check(String(_row(third, &"scrap_no_refill").text) == "The new charge must recharge first", "rank III: no free charge")
	check(String(_row(third, &"scrap_rules").text) == "Blocks enemy projectiles only; no damage, no reflection", "the rules line")
	# Parity: every rank's card carries the same-for-every-character line.
	var parity_text := "Same for every character: weapon, crit and bleed bonuses do not apply"
	check(String(_row(first, &"scrap_parity").text) == parity_text and String(_row(second, &"scrap_parity").text) == parity_text
		and String(_row(third, &"scrap_parity").text) == parity_text, "every rank states the character parity")
	# The card's numbers are the Rules numbers the effect uses.
	var shields_row := _row(second, &"scrap_shields")
	check(is_equal_approx(float(recharge.before), Rules.recharge_seconds(0)) and is_equal_approx(float(recharge.after), Rules.recharge_seconds(1))
		and int(shields_row.get("before", -1)) == Rules.shield_count(1) and int(shields_row.get("after", -1)) == Rules.shield_count(2)
		and int(capacity.before) == Rules.capacity(2) and int(capacity.after) == Rules.capacity(3),
		"card rows = ScrapGuardiansRules (recharge %s -> %s, shields %s -> %s, charges %s -> %s)"
		% [recharge.before, recharge.after, shields_row.get("before"), shields_row.get("after"), capacity.before, capacity.after])
	# Shared geometry: the drawn shield (the thing the card promises blocks)
	# spans exactly the physical hit diameter of Rules.SHIELD_RADIUS.
	var plate_image: Image = ScrapView.shield_image()
	var drawn := float(maxi(plate_image.get_width(), plate_image.get_height())) * ScrapView.shield_pixel_size()
	check(absf(drawn - 2.0 * Rules.SHIELD_RADIUS) < 0.0001 and absf(float(Rules.rank_effect(0).shield_radius) - Rules.SHIELD_RADIUS) < 0.0001,
		"the drawn shield spans 2 x SHIELD_RADIUS (%.3f m) = the hit sphere the card describes" % drawn)
	state.apply(CARD)
	check(String(UpgradePresentation.describe(state, CARD).rank) == "MAX", "a maxed card says MAX")
	var modal_script := load(SKILL_TREE_MODAL_PATH) as GDScript
	var detail := String(modal_script.call("scrap_numbers_text")) if modal_script != null else ""
	# The orbit radius is Rules.ORBIT_RADIUS (2.2 m): "2.2" / "2,2".
	check(detail.contains("2 scrap shields") and detail.contains("2.2") and detail.contains("4") and detail.contains("3 run ranks"),
		"the Skill Tree detail: %s" % detail)
	var locale := root.get_node("GameLocale")
	locale.call("set_locale_now", "de")
	var german := String(modal_script.call("scrap_numbers_text")) if modal_script != null else ""
	check(german.contains("2,2") and german.contains("Schrottschilde") and not german.contains("{"), "German detail: %s" % german)
	check(String(UpgradePresentation.describe(state, CARD).title) == "SCHROTTWÄCHTER", "German card title")
	locale.call("set_locale_now", "pl")
	var polish := String(modal_script.call("scrap_numbers_text")) if modal_script != null else ""
	check(polish.contains("2,2") and not polish.contains("{"), "Polish detail: %s" % polish)
	check(LocText.translate(PassiveCatalog.display_name(Rules.ID)) == "Złomowi Strażnicy", "Polish passive name")
	locale.call("set_locale_now", "en")
	# The catalog and the card store neutral keys: each is an en.po key that
	# DE / PL carry in the same context with the English placeholders. Each
	# English message is the en.po msgstr of such a key.
	var catalogs := _po_catalogs()
	var card := UpgradeCatalog.passive_card(Rules.ID)
	var source_keys := PackedStringArray([PassiveCatalog.display_name(Rules.ID), PassiveCatalog.description(Rules.ID),
		card.display_name, card.description])
	var sources := PackedStringArray(["Recharge: one charge every {before} -> {after}",
		"Shields: {before} -> {after}, sharing the same charges", "Stored charges: {before} -> {after}, still one per {seconds}",
		"The new charge must recharge first", "Blocks enemy projectiles only; no damage, no reflection", parity_text,
		"Base form: {shields} scrap shields on a {radius} m orbit share {charges} block charge; each block removes one enemy projectile, one charge returns every {seconds} s. No damage or reflection. The same for every character; level-ups add up to {ranks} run ranks."])
	var all_present := true
	for key in source_keys:
		for language: String in catalogs:
			var present := _po_key(catalogs, language, key)
			if not present:
				print("  missing in %s: %s" % [language, key.left(50)])
			all_present = all_present and present
	for message in sources:
		for language: String in catalogs:
			var present := _po_has(catalogs, language, message)
			if not present:
				print("  missing in %s: %s" % [language, message.left(50)])
			all_present = all_present and present
	check(all_present, "EN/DE/PL carry all %d Scrap Guardians source messages" % (source_keys.size() + sources.size()))


# ------------------------------------------------------------------- tree --

func _test_tree() -> void:
	var entry := TreeCatalog.node(NODE_ID)
	check(not entry.is_empty() and TreeCatalog.character_of_node(NODE_ID) == &"scattergunner", "the Scattergunner sells the node")
	check(StringName(entry.get("kind", &"")) == TreeCatalog.KIND_PASSIVE and StringName(entry.get("passive", &"")) == Rules.ID,
		"a PASSIVE node for Scrap Guardians")
	check(StringName(entry.get("branch", &"")) == TreeCatalog.BRANCH_STRIDE and int(entry.get("tier", -1)) == 1
		and TreeCatalog.total_cost(entry) == 6, "stride branch, tier 1, 6 Scattergunner SP")
	check(StringName(entry.get("requires", &"")) == &"scattergunner.walk_speed" and int(entry.get("requires_rank", 0)) == 1
		and int(entry.get("max_rank", 0)) == 1, "one rank; requires Walking Speed I (%s)" % str(entry.get("requires", "")))
	var ids: Array = []
	for item: Dictionary in TreeCatalog.passive_nodes_for(&"scattergunner"):
		ids.append(item.get("id", &""))
	check(ids == [NODE_ID], "the Scattergunner's only passive node")
	# CHANGED CONTRACT (character base stats): the full tree also holds the three base-stat
	# nodes (18 SP): 38 + 18 = 56. The passive part itself is unchanged.
	check(TreeCatalog.tree_cost(&"scattergunner") == 32 and TreeCatalog.full_tree_cost(&"scattergunner") == 56
		and TreeCatalog.full_tree_cost(&"scattergunner") - TreeCatalog.base_stat_tree_cost(&"scattergunner") == 38,
		"the 2a shape (32) is unchanged; the full tree costs 56 (38 + 18 base stats)")
	check(PassiveCatalog.icon_id(Rules.ID) == &"scrap_guardians" and IconArt.MAPS.has(&"scrap_guardians")
		and IconArt.texture(&"scrap_guardians") != IconArt.texture(&"node"), "a generated icon, not the fallback")
	var rows_ok := (IconArt.MAPS[&"scrap_guardians"] as Array).size() == 12
	for row: Variant in IconArt.MAPS[&"scrap_guardians"]:
		rows_ok = rows_ok and String(row).length() == 12
	check(rows_ok, "a 12 x 12 icon")


# ----------------------------------------------------------------- effect --

func _test_effect() -> void:
	var flow := RunFlow.new()
	var actor := Node3D.new()
	root.add_child(actor)
	actor.global_position = Vector3(0, 0, -50)
	await process_frame
	var effect := ScrapEffect.new()
	effect.setup(flow, actor, Callable(), null)
	check(effect.charges == 1 and effect.capacity() == 1 and effect.shield_total == 2 and not effect.is_armed(),
		"full base pool; not armed before the first geometry step")
	effect.advance(1.0, 0)
	check(is_equal_approx(effect.clock, Rules.MAX_STEP) and is_equal_approx(effect.phase, Rules.angular_speed() * Rules.MAX_STEP),
		"one advance moves at most 1/20 s (no catch-up)")
	var spots := effect.shield_positions()
	check(spots.size() == 2 and is_equal_approx(flat_distance(spots[0], actor.global_position), 2.2)
		and is_equal_approx(spots[0].y - actor.global_position.y, 1.4), "two shields at 2.2 m, 1.4 m high")
	check(effect.is_armed() and effect.previous_positions() == spots, "armed; no sweep across the first placement")
	check(effect.claim_block(1, 0, spots[0]) and effect.charges == 0 and is_equal_approx(effect.recharge_left, 4.0),
		"a block spends the charge; 4 s countdown")
	_advance_seconds(effect, 3.9, 0)
	check(effect.charges == 0 and not effect.is_armed(), "still empty after 3.9 s")
	_advance_seconds(effect, 0.15, 0)
	check(effect.charges == 1 and effect.recharges == 1 and effect.recharge_left == 0.0, "one charge back after 4 s; nothing stored")
	_advance_seconds(effect, 10.0, 0)
	check(effect.charges == 1 and effect.recharges == 1, "a full pool stores nothing more")
	# Rank I caps a running countdown at 3 s, never refills it.
	effect.claim_block(2, 1, spots[1])
	_advance_seconds(effect, 0.5, 0)
	check(is_equal_approx(effect.recharge_left, 3.5), "3.5 s left before rank I")
	effect.advance(Rules.MAX_STEP, 1)
	check(effect.rank == 1 and effect.charges == 0 and effect.recharge_left <= 3.0 and effect.recharge_left > 2.9,
		"rank I: the countdown is capped at 3 s; no refill")
	_advance_seconds(effect, 3.0, 1)
	check(effect.charges == 1, "the charge returns within the 3 s interval")
	# Rank II: a third shield, no sweep across the re-arranged orbit.
	effect.advance(Rules.MAX_STEP, 2)
	check(effect.shield_total == 3 and effect.shield_positions().size() == 3 and effect.previous_positions() == effect.shield_positions(),
		"rank II: a third shield; previous = current after the change")
	check(effect.charges == 1 and effect.capacity() == 1, "rank II keeps the same one charge")
	# Rank III from a FULL pool: the new place starts empty (3 s).
	effect.advance(Rules.MAX_STEP, 3)
	check(effect.capacity() == 2 and effect.charges == 1 and effect.recharge_left > 2.9 and effect.recharge_left <= 3.0,
		"rank III: capacity 2, no free charge; the new place takes 3 s (%.2f s left)" % effect.recharge_left)
	_advance_seconds(effect, 2.9, 3)
	check(effect.charges == 1, "still one charge after 2.9 s")
	_advance_seconds(effect, 0.15, 3)
	check(effect.charges == 2 and effect.max_charges == 2, "two stored charges after 3 s")
	var positions := effect.shield_positions()
	check(effect.claim_block(3, 0, positions[0]) and effect.claim_block(4, 1, positions[1]) and effect.charges == 0,
		"two charges: two blocks of two different flights")
	check(not effect.claim_block(5, 2, positions[2]) and effect.claims_refused >= 1, "a third block in the same moment is refused")
	_advance_seconds(effect, 3.05, 3)
	check(effect.charges == 1, "one charge per 3 s ...")
	_advance_seconds(effect, 3.0, 3)
	check(effect.charges == 2, "... one after the other")
	check(effect.cue_requests == 0 and effect.blocks == 4, "no cue without a sink; four blocks counted")
	# Travel keeps charges, countdown, rank; the geometry restarts.
	effect.claim_block(6, 0, positions[0])
	var charges_before := effect.charges
	var left_before := effect.recharge_left
	effect.reset_transient()
	check(not effect.is_armed() and effect.charges == charges_before and effect.recharge_left == left_before and effect.rank == 3,
		"travel: charges, countdown and rank stay; nothing blocks before the new geometry")
	actor.global_position += Vector3(30, 0, 0)
	effect.advance(Rules.MAX_STEP, 3)
	check(effect.is_armed() and effect.previous_positions() == effect.shield_positions(), "after travel: no sweep across the teleport")
	var through := effect.earliest_intercept(actor.global_position + Vector3(-3, 0.9, 0), actor.global_position + Vector3(3, 0.9, 0), 0.22)
	var queried := effect.intercept_queries
	check(effect.transient_resets == 1 and queried >= 1, "travel counted one transient reset")
	check(effect.charges == charges_before and (through.x < 0.0 or int(through.y) >= 0), "queries never spend a charge")
	# Pause / flow outside PLAYING: no recharge, no block.
	flow.request(RunFlow.State.PAUSED)
	check(not effect.is_armed() and not effect.claim_block(7, 0, positions[0]), "outside PLAYING nothing blocks")
	flow.request(RunFlow.State.PLAYING)
	effect.close()
	effect.close()
	var steps_closed := effect.steps
	effect.advance(Rules.MAX_STEP, 3)
	check(effect.closes == 1 and effect.steps == steps_closed and not effect.is_armed(), "close is idempotent; a closed effect never steps")
	var fresh := ScrapEffect.new()
	fresh.setup(RunFlow.new(), actor, Callable(), null)
	check(fresh.charges == Rules.BASE_CAPACITY and fresh.rank == 0, "a new run starts with the full base capacity")
	actor.queue_free()
	await process_frame


func flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


# ------------------------------------------------------------------- view --

func _test_view() -> void:
	var view: Node3D = ScrapView.new()
	root.add_child(view)
	await process_frame
	var children := view.get_child_count()
	check(children == 7 and int(view.call("pool_size")) == 7, "3 shields + 4 sparks, created once")
	var three: Array[Vector3] = [Vector3(1.3, 0.9, 0), Vector3(-0.65, 0.9, 1.1), Vector3(-0.65, 0.9, -1.1)]
	view.call("show_shields", three, true)
	check(int(view.call("visible_shields")) == 3 and (view.get("shields") as Array)[0].modulate == ScrapView.READY_TINT, "bright when ready")
	view.call("show_shields", three, false)
	check((view.get("shields") as Array)[0].modulate == ScrapView.EMPTY_TINT and int(view.call("visible_shields")) == 3,
		"dimmed (still drawn) while empty")
	for index in range(10):
		view.call("spark", Vector3(float(index), 1, 0))
	check(view.get_child_count() == children and int(view.get("sparks_shown")) == 10 and int(view.call("visible_sparks")) == 4,
		"ten sparks reuse the four")
	view.call("advance", 1.0)
	check(int(view.call("visible_sparks")) == 0 and int(view.call("visible_shields")) == 3, "sparks fade; shields stay")
	var two: Array[Vector3] = [Vector3(1.3, 0.9, 0), Vector3(-1.3, 0.9, 0)]
	view.call("show_shields", two, true)
	check(int(view.call("visible_shields")) == 2, "two shields at the base rank")
	view.call("clear")
	check((view.call("visible_nodes") as Array).is_empty() and view.get_child_count() == children, "clear hides everything")
	var plate: Image = ScrapView.shield_image()
	check(plate.get_width() >= 10 and plate.get_height() >= 10, "a generated pixel shield image")
	# SHARED GEOMETRY: every live shield sprite's larger dimension spans the
	# physical diameter; a radius variant rescales the same texture.
	var extent_ok := absf(float(view.call("shield_extent")) - 2.0 * Rules.SHIELD_RADIUS) < 0.0001
	for sprite: Sprite3D in view.get("shields"):
		extent_ok = extent_ok and is_equal_approx(sprite.pixel_size, ScrapView.shield_pixel_size()) \
			and sprite.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST
	check(extent_ok, "every shield sprite is drawn 2 x %.2f m (nearest-filtered pixels)" % Rules.SHIELD_RADIUS)
	var texels := float(maxi(plate.get_width(), plate.get_height()))
	check(absf(texels * ScrapView.shield_pixel_size(0.5) - 1.0) < 0.0001 and absf(texels * ScrapView.shield_pixel_size(0.2) - 0.4) < 0.0001,
		"radius variants 0.5 / 0.2 m: drawn 1.0 / 0.4 m (the picture follows the hit radius)")
	view.queue_free()
	await process_frame


# ----------------------------------------------------------------- assets --

func _test_assets() -> void:
	check(SoundBank.has_sfx(Rules.BLOCK_SFX), "the scrap_block cue exists")
	var spec: Dictionary = SoundBank.get_sfx_spec(Rules.BLOCK_SFX)
	check(int(spec.get("max_voices", 0)) == 1 and StringName(spec.get("group", &"")) == &"scrap_guard", "its own one-voice group")
	check(spec.get("steal_pool", true) == false and not bool(spec.get("steal", true)) and bool(spec.get("gameplay", false)),
		"never steals a voice; a gameplay sound")
	var samples: PackedFloat32Array = SoundBank.render_sfx(Rules.BLOCK_SFX)
	var peak := 0.0
	for value in samples:
		peak = maxf(peak, absf(value))
	check(samples.size() > 0 and samples.size() < 22050 and peak > 0.1 and peak <= 1.0, "a short, audible, unclipped clang")
	check(SoundBank.has_sfx(&"bloated_spit_charge") and SoundBank.has_sfx(&"bloated_spit"), "the spit warning / fire cues exist")


# ---------------------------------------------------------------- compose --

func _test_compose() -> void:
	var actor := Node3D.new()
	root.add_child(actor)
	var controller: Node = PassiveController.new()
	root.add_child(controller)
	check(bool(controller.call("setup", null, actor, [WardenRules.ID, SentinelRules.ID, Rules.ID, Rules.ID], Callable())),
		"one controller composes the frozen list")
	check(controller.warden != null and controller.sentinel != null and controller.scrap != null and controller.get_child_count() == 3,
		"Warden + Sentinel + Scrap: three effects, three views")
	check(controller.call("projectile_interceptor") == controller.scrap, "the interceptor is the Scrap effect")
	var hud: Dictionary = controller.call("hud_state")
	check((hud.passives as Array).size() == 3 and String(hud.line).contains("Scrap Guardians"), "the HUD line names all three")
	check(not bool(controller.call("setup", null, actor, [Rules.ID], Callable())), "a second setup is refused")
	controller.call("cancel_for_result")
	check(bool(controller.closed) and bool((controller.scrap as RefCounted).get("closed")), "a result closes Scrap")
	var only: Node = PassiveController.new()
	root.add_child(only)
	only.call("setup", null, actor, [Rules.ID], Callable())
	check(only.scrap != null and only.warden == null and only.sentinel == null and only.get_child_count() == 1,
		"Scrap alone: one effect, one view")
	for node: Node in [controller, only, actor]:
		node.queue_free()
	await process_frame
