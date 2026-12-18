extends SceneTree

# ---------------------------------------------------------------------------
# PASSIVE SELECTION MODAL (docs/ARCHITECTURE.md "Passives", selection dialog):
# the REAL Character Select, its Loadout dialog (M) and the passive selection
# dialog of one slot, with raw keyboard / mouse / controller input on
# in-memory profiles. Headless (behaviour); captures live in
# tests/visual/passive_selection_visual.gd. Import the project first.
#
#   model    the dialog's pure model on synthetic loadout views: card states
#            (locked / owned / equipped here / equipped elsewhere), the
#            initial selection, Equip / Unequip availability and reasons
#            (duplicate, unchanged, locked, read-only, active run), the
#            catalog categories and the effect texts (base form + every run
#            rank from the same rows as the level-up card, notes once)
#   open     a locked slot opens nothing; an unlocked slot opens the dialog
#            with the slot's passive preselected and focused; every catalog
#            passive with its real state, price and requirement; filters
#            All / Offensive / Defensive / Utility (15 / 9 / 4 / 2; Utility
#            holds Momentum, then Soul Collector); the nine locked traits
#            reached by keyboard (achievement, exact effect, no ranks)
#   change   held / repeated Confirm never equips; one armed Equip changes
#            exactly one slot and closes; slot 2 / 3; no duplicate; Unequip;
#            an active-run refusal keeps the dialog open with the reason; a
#            respec behind the open dialog turns the passive Locked
#   cancel   Back button, Escape and controller B cancel without a change
#            and restore the slot's focus; Start / M / clicks outside never
#            bleed to the Loadout dialog or Character Select; focus and Tab
#            stay inside; closing the host cancels the dialog for good
#   locale   German and Polish texts resolved (decimal comma in the numbers)
#
# Summary: "PASSIVE SELECTION MODAL checks=N failures=M sections=K/5".
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/passive_selection_modal.gd
# All four persistence leases; in-memory stores; real files compared by
# SHA-256. Scripts that name autoloads (the dialog, the effect texts) are
# loaded at runtime, never preloaded by this SceneTree script.
# ---------------------------------------------------------------------------

const PassiveCatalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const SELECT := "res://scenes/ui/menus/character_select.tscn"
const TITLE := "res://scenes/ui/menus/title_screen.tscn"
const MODAL_SCRIPT := "res://scripts/ui/menus/passive_select_modal.gd"
const EFFECT_SCRIPT := "res://scripts/ui/menus/passive_effect_text.gd"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const GUN := &"gunslinger"
const REAPER := &"desert_reaper"
const WARDEN := &"warden_blades"
const SENTINEL := &"sentinel_revolvers"
const SCRAP := &"scrap_guardians"
const TOTEM := &"thunder_totem"
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const SECTION_MINIMUMS := {"model": 30, "open": 30, "change": 28, "cancel": 22, "locale": 12}
# Independent English card names of the six automatic passives (the catalog
# stores neutral name keys; en.po carries this English).
const AUTOMATIC_NAMES_EN := {WARDEN: "Warden Blades", SENTINEL: "Sentinel Revolvers", SCRAP: "Scrap Guardians",
	TOTEM: "Thunder Totem", &"phantom_executioner": "Phantom Executioner", &"carrion_swarm": "Carrion Swarm"}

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
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	Input.use_accumulated_input = false
	root.size = Vector2i(1280, 720)
	begin_section("model")
	_test_model()
	end_section()
	begin_section("open")
	await _test_open()
	end_section()
	begin_section("change")
	await _test_change()
	end_section()
	begin_section("cancel")
	await _test_cancel()
	end_section()
	begin_section("locale")
	await _test_locale()
	end_section()
	change_scene_to_file(TITLE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_ultimates = saved_ultimates
	gl.set_locale_now("en")
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	Input.use_accumulated_input = true
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	print("PASSIVE SELECTION MODAL checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func frames(count: int = 4) -> void:
	for index in range(count):
		await process_frame


func key_event(code: Key, down: bool, echo: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = down
	event.echo = echo
	Input.parse_input_event(event)


func tap_key(code: Key) -> void:
	for down in [true, false]:
		key_event(code, down)
		await frames(2)


func tap_pad(code: JoyButton) -> void:
	for down in [true, false]:
		var event := InputEventJoypadButton.new()
		event.device = 7
		event.button_index = code
		event.pressed = down
		Input.parse_input_event(event)
		await frames(2)


func click_at(at: Vector2) -> void:
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		event.position = at
		event.global_position = at
		Input.parse_input_event(event)
		await frames(1)


func click(control: Control) -> void:
	await click_at(control.get_global_rect().get_center())


func wait_armed(picker: Control) -> bool:
	for index in range(60):
		if bool(picker.call("is_armed")):
			return true
		await create_timer(0.05, true, false, true).timeout
	return false


func inside(control: Control) -> bool:
	return control != null and control.is_visible_in_tree() and root.get_visible_rect().grow(1).encloses(control.get_global_rect())


func resolved(control: Control) -> bool:
	for label: Label in control.find_children("*", "Label", true, false):
		if label.is_visible_in_tree() and (label.text.contains("{") or label.text.contains("}")):
			print("  unresolved: ", label.text)
			return false
	for button: Button in control.find_children("*", "Button", true, false):
		if button.is_visible_in_tree() and button.text.contains("{"):
			return false
	return true


func lease_with(store: ProfileStore) -> void:
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})


func store_with(grants: Dictionary) -> MemoryProfileStore:
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	var profile := ProfileData.create(ProfileOwner.local_owner())
	for key: Variant in grants:
		profile.economy.credit_units(StringName(key), int(grants[key]) * 1800)
	profile.revision = 1
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(profile)
	return store


func owned_profile(shared_slots: bool) -> void:
	# Warden Blades (Reaper) and Sentinel Revolvers (Gunslinger) owned, Scrap
	# Guardians not; optionally Shared Passive Slots II + III (paid by the
	# Gunslinger). Sentinel Revolvers sits in the Gunslinger's slot 1.
	lease_with(store_with({REAPER: 7, GUN: 23}))
	gp.purchase_skill_node(REAPER, &"desert_reaper.walk_speed")
	gp.purchase_skill_node(REAPER, &"desert_reaper.passive.warden_blades")
	gp.purchase_skill_node(GUN, &"gunslinger.walk_speed")
	gp.purchase_skill_node(GUN, &"gunslinger.passive.sentinel_revolvers")
	if shared_slots:
		gp.purchase_shared_node(GUN, &"shared.passive_slots")
		gp.purchase_shared_node(GUN, &"shared.passive_slots")
	gp.equip_passive(GUN, 0, SENTINEL)


func open_loadout(locale: String = "en") -> Control:
	gl.set_locale_now(locale)
	session.selected_character = 0
	session.set_ultimate(0, &"")
	change_scene_to_file(SELECT)
	await frames(8)
	var select: Control = current_scene
	await tap_key(KEY_M)
	await frames(2)
	return select


func panel_of(select: Control) -> Control:
	return select.loadout_modal.passive_panel


func picker_of(select: Control) -> Control:
	return panel_of(select).get("select_modal")


func slot_button(select: Control, index: int) -> Button:
	return (panel_of(select).get("slot_buttons") as Array)[index]


func open_slot(select: Control, index: int) -> Control:
	var slot := slot_button(select, index)
	slot.grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await frames(2)
	return picker_of(select)


func status_of(picker: Control) -> String:
	return String((picker.get("status_label") as Label).text)


func button_of(picker: Control, property: String) -> Button:
	return picker.get(property)


func focus_inside(picker: Control) -> bool:
	var focus := root.gui_get_focus_owner()
	return focus != null and picker.is_ancestor_of(focus)


func host_scrolls_of(picker: Control) -> Array:
	# The ScrollContainers above the dialog in the scene tree (Loadout host).
	var result: Array = []
	var node := picker.get_parent()
	while node != null:
		if node is ScrollContainer:
			result.append(node)
		node = node.get_parent()
	return result


func card_in_list(picker: Control, passive_id: StringName) -> bool:
	# The card is fully inside the list's visible (clipped) area.
	var list: ScrollContainer = picker.get("list_scroll")
	var card: Control = picker.call("card_button", passive_id)
	return card != null and card.is_visible_in_tree() and list.get_global_rect().grow(1).encloses(card.get_global_rect())


func loadout_text() -> String:
	return ProfileCodec.encode(gp.get_profile())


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


# ------------------------------------------------------------------ model --

func _test_model() -> void:
	var Modal: Script = load(MODAL_SCRIPT)
	var Effect: Script = load(EFFECT_SCRIPT)
	check(Modal != null and Effect != null, "the dialog and effect text scripts load at runtime")
	# Catalog categories (presentation only).
	check(PassiveCatalog.CATEGORIES == [&"offensive", &"defensive", &"utility"], "three filter categories in order")
	check(PassiveCatalog.category(WARDEN) == &"offensive" and PassiveCatalog.category(SENTINEL) == &"offensive"
		and PassiveCatalog.category(SCRAP) == &"defensive", "Warden / Sentinel offensive, Scrap defensive")
	check(PassiveCatalog.category(TOTEM) == &"offensive" and PassiveCatalog.in_category(&"offensive") == Contract.OFFENSIVE
		and PassiveCatalog.in_category(&"defensive") == Contract.DEFENSIVE, "Thunder Totem is offensive (appended to that filter)")
	# CHANGED CONTRACT (Carrion Swarm): Phantom Executioner keeps its place in
	# the Offensive filter; Carrion Swarm is appended last after it.
	check(PassiveCatalog.category(Contract.PHANTOM) == &"offensive" and PassiveCatalog.in_category(&"offensive")[3] == Contract.PHANTOM
		and Contract.has_prefix(PassiveCatalog.in_category(&"offensive"), Contract.OFFENSIVE_BEFORE_CARRION),
		"Phantom Executioner is offensive (fourth in that filter, the earlier order unchanged)")
	# CHANGED CONTRACT (risk traits): Carrion Swarm is no longer last; it keeps
	# its fifth place, the two offensive traits follow it.
	# CHANGED CONTRACT (combat traits): Last Stand keeps its seventh place;
	# Berserker and Predator follow it, Predator is now last.
	# CHANGED CONTRACT (survival traits): Predator keeps its ninth place;
	# Executioner and Lone Survivor follow it, Lone Survivor is now last.
	check(PassiveCatalog.category(Contract.CARRION) == &"offensive" and PassiveCatalog.in_category(&"offensive")[4] == Contract.CARRION
		and PassiveCatalog.in_category(&"offensive")[6] == Contract.LAST_STAND
		and PassiveCatalog.in_category(&"offensive")[8] == Contract.PREDATOR
		and PassiveCatalog.in_category(&"offensive").back() == Contract.LONE_SURVIVOR,
		"Carrion Swarm is offensive (fifth in that filter; Last Stand seventh; Predator ninth; Lone Survivor is now last)")
	# CHANGED CONTRACT (risk traits): All 9 / Offensive 7 / Defensive 1 /
	# Utility 1. Glass Cannon and Last Stand are appended to Offensive after
	# Carrion Swarm; Momentum is the first Utility entry.
	# CHANGED CONTRACT (recovery traits): Soul Collector is appended to Utility
	# after Momentum (Momentum stays first: exact prefix).
	# CHANGED CONTRACT (fortune traits): Gambler and Overdrive are appended to
	# Utility after Soul Collector (the two earlier entries an exact prefix).
	check(PassiveCatalog.in_category(&"") == Contract.CATALOG_PASSIVES and PassiveCatalog.in_category(&"utility") == Contract.UTILITY
		and Contract.UTILITY == [Contract.MOMENTUM, Contract.SOUL_COLLECTOR, Contract.GAMBLER, Contract.OVERDRIVE]
		and Contract.UTILITY_BEFORE_RECOVERY_TRAITS == [Contract.MOMENTUM]
		and Contract.UTILITY_BEFORE_FORTUNE_TRAITS == [Contract.MOMENTUM, Contract.SOUL_COLLECTOR]
		and Contract.has_prefix(PassiveCatalog.in_category(&"utility"), Contract.UTILITY_BEFORE_RECOVERY_TRAITS)
		and Contract.has_prefix(PassiveCatalog.in_category(&"utility"), Contract.UTILITY_BEFORE_FORTUNE_TRAITS),
		"All lists every catalog entry; Utility holds exactly Momentum, Soul Collector, Gambler, Overdrive")
	# CHANGED CONTRACT (combat traits): Berserker and Predator appended to
	# Offensive (the seven earlier entries an exact prefix), Iron Skin to
	# Defensive after Scrap Guardians; Utility unchanged.
	# CHANGED CONTRACT (recovery traits): Vampirism and Second Wind appended to
	# Defensive after Iron Skin (exact prefix); Offensive unchanged.
	# CHANGED CONTRACT (fortune traits): Purified Blood appended to Defensive
	# after Second Wind (exact prefix); Offensive unchanged.
	# CHANGED CONTRACT (survival traits): Executioner and Lone Survivor appended
	# to Offensive after Predator, Heavyweight to Defensive after Purified Blood
	# (the earlier entries exact prefixes); Utility unchanged.
	check(PassiveCatalog.in_category(&"offensive") == [WARDEN, SENTINEL, TOTEM, Contract.PHANTOM, Contract.CARRION, Contract.GLASS,
			Contract.LAST_STAND, Contract.BERSERKER, Contract.PREDATOR, Contract.EXECUTIONER, Contract.LONE_SURVIVOR]
		and Contract.has_prefix(PassiveCatalog.in_category(&"offensive"), Contract.OFFENSIVE_BEFORE_TRAITS)
		and Contract.has_prefix(PassiveCatalog.in_category(&"offensive"), Contract.OFFENSIVE_BEFORE_COMBAT_TRAITS)
		and Contract.has_prefix(PassiveCatalog.in_category(&"offensive"), Contract.OFFENSIVE_BEFORE_SURVIVAL_TRAITS)
		and PassiveCatalog.in_category(&"defensive") == [SCRAP, Contract.IRON_SKIN, Contract.VAMPIRISM, Contract.SECOND_WIND,
			Contract.PURIFIED_BLOOD, Contract.HEAVYWEIGHT]
		and Contract.has_prefix(PassiveCatalog.in_category(&"defensive"), Contract.DEFENSIVE_BEFORE_COMBAT_TRAITS)
		and Contract.has_prefix(PassiveCatalog.in_category(&"defensive"), Contract.DEFENSIVE_BEFORE_RECOVERY_TRAITS)
		and Contract.has_prefix(PassiveCatalog.in_category(&"defensive"), Contract.DEFENSIVE_BEFORE_FORTUNE_TRAITS)
		and Contract.has_prefix(PassiveCatalog.in_category(&"defensive"), Contract.DEFENSIVE_BEFORE_SURVIVAL_TRAITS),
		"Offensive: the nine earlier entries unchanged, then Executioner and Lone Survivor; Defensive: Scrap Guardians, Iron Skin, Vampirism, Second Wind, Purified Blood, Heavyweight")
	var counted := {}
	for target: StringName in [&"", &"offensive", &"defensive", &"utility"]:
		counted[target] = PassiveCatalog.in_category(target).size()
	check(counted == Contract.FILTER_COUNTS and counted == {&"": 21, &"offensive": 11, &"defensive": 6, &"utility": 4}
		and Contract.FILTER_COUNTS_BEFORE_SURVIVAL_TRAITS == {&"": 18, &"offensive": 9, &"defensive": 5, &"utility": 4},
		"filter members 21 / 11 / 6 / 4 (18 / 9 / 5 / 4 before the survival traits)")
	# Source messages are neutral keys: the exact category keys, English via en.po.
	var sources := PassiveCatalog.source_messages()
	check(sources.has("shared.offensive") and _en("shared.offensive") == "Offensive"
		and sources.has("shared.utility") and _en("shared.utility") == "Utility",
		"category names are catalog source messages")
	# Each English message is the en.po msgstr of a neutral key that DE / PL
	# carry in the same context with the same placeholders.
	var catalogs := _po_catalogs()
	for language: String in ["en", "de", "pl"]:
		var present := true
		for message in ["Offensive", "Defensive", "Utility", "All", "Choose a passive for slot {slot}", "Equip {passive} in slot {slot}",
				"Unequip {passive}", "Equipped in this slot", "Equipped in slot {slot}", "Locked: {cost} SP in the {character} tree",
				"No passives in this category yet. More passives will follow in later updates.",
				"Choose another category to see available passives.",
				"Already equipped in slot {slot}. A passive can be equipped only once per character."]:
			present = present and _po_has(catalogs, language, String(message))
		check(present, "%s.po carries the selection dialog messages" % language)
	# A synthetic loadout: capacity 2 of 3, Warden in slot 1, Sentinel owned,
	# Scrap locked.
	var view := {"slots": [
			{"index": 0, "passive": WARDEN, "locked": false},
			{"index": 1, "passive": &"", "locked": false},
			{"index": 2, "passive": &"", "locked": true}],
		"known": [{"id": WARDEN, "owned": true, "cost": 6, "origin_character": REAPER},
			{"id": SENTINEL, "owned": true, "cost": 6, "origin_character": GUN},
			{"id": SCRAP, "owned": false, "cost": 6, "origin_character": &"scattergunner"}],
		"block_reason": &""}
	check(StringName(Modal.call("card_state", view, 0, WARDEN)) == &"equipped_here", "Warden: equipped in this slot")
	check(StringName(Modal.call("card_state", view, 1, WARDEN)) == &"equipped_other", "Warden: equipped in another slot")
	check(StringName(Modal.call("card_state", view, 1, SENTINEL)) == &"owned", "Sentinel: owned")
	check(StringName(Modal.call("card_state", view, 1, SCRAP)) == &"locked", "Scrap: locked")
	check(int(Modal.call("equipped_slot", view, WARDEN)) == 0 and int(Modal.call("equipped_slot", view, SENTINEL)) == -1,
		"equipped_slot finds the slot")
	check(StringName(Modal.call("initial_selection", view, 0)) == WARDEN, "a filled slot preselects its passive")
	check(StringName(Modal.call("initial_selection", view, 1)) == SENTINEL, "an empty slot preselects the first unused owned passive")
	var into_empty: Dictionary = Modal.call("action_state", view, 1, SENTINEL)
	check(bool(into_empty.can_equip) and not bool(into_empty.can_unequip) and StringName(into_empty.reason) == &"",
		"Sentinel into empty slot 2: Equip yes, Unequip no")
	var duplicate: Dictionary = Modal.call("action_state", view, 1, WARDEN)
	check(not bool(duplicate.can_equip) and StringName(duplicate.reason) == &"already_equipped" and int(duplicate.other_slot) == 0,
		"Warden into slot 2: refused as a duplicate of slot 1")
	var same: Dictionary = Modal.call("action_state", view, 0, WARDEN)
	check(not bool(same.can_equip) and bool(same.can_unequip) and StringName(same.reason) == &"unchanged",
		"Warden into its own slot: unchanged, Unequip yes")
	var locked_passive: Dictionary = Modal.call("action_state", view, 1, SCRAP)
	check(not bool(locked_passive.can_equip) and StringName(locked_passive.reason) == &"not_owned", "Scrap: not owned")
	var locked_slot: Dictionary = Modal.call("action_state", view, 2, SENTINEL)
	check(not bool(locked_slot.can_equip) and not bool(locked_slot.can_unequip) and StringName(locked_slot.reason) == &"slot_locked",
		"a locked slot allows nothing")
	var nothing: Dictionary = Modal.call("action_state", view, 1, &"")
	check(not bool(nothing.can_equip) and StringName(nothing.reason) == &"no_selection", "no selection: Equip off")
	var unknown: Dictionary = Modal.call("action_state", view, 1, &"not_a_passive")
	check(not bool(unknown.can_equip) and StringName(unknown.reason) == &"no_selection",
		"an id outside the catalog is never equippable")
	var replace: Dictionary = Modal.call("action_state", view, 0, SENTINEL)
	check(bool(replace.can_equip) and bool(replace.can_unequip) and StringName(replace.reason) == &""
		and int(replace.other_slot) == -1, "Sentinel over Warden in slot 1: a replace (Equip and Unequip both allowed)")
	# A passive stored in a LOCKED slot does not count as equipped anywhere.
	var stale := view.duplicate(true)
	var stale_slot: Dictionary = stale.slots[2]
	stale_slot["passive"] = SENTINEL
	check(int(Modal.call("equipped_slot", stale, SENTINEL)) == -1 and StringName(Modal.call("card_state", stale, 1, SENTINEL)) == &"owned"
		and bool((Modal.call("action_state", stale, 1, SENTINEL) as Dictionary).can_equip),
		"a passive left in a locked slot is not equipped and stays equippable")
	# Every owned passive in use: an empty slot preselects the first owned one
	# (shown as equipped elsewhere, Equip refused as a duplicate).
	var full := view.duplicate(true)
	var full_second: Dictionary = full.slots[1]
	var full_third: Dictionary = full.slots[2]
	full_second["passive"] = SENTINEL
	full_third["locked"] = false
	var into_full: Dictionary = Modal.call("action_state", full, 2, WARDEN)
	check(StringName(Modal.call("initial_selection", full, 2)) == WARDEN and not bool(into_full.can_equip)
		and not bool(into_full.can_unequip) and StringName(into_full.reason) == &"already_equipped" and int(into_full.other_slot) == 0,
		"all owned passives in use: slot 3 preselects Warden, refused as equipped in slot 1")
	for gate: StringName in [&"read_only", &"run_active"]:
		var gated := view.duplicate(true)
		gated["block_reason"] = gate
		var state: Dictionary = Modal.call("action_state", gated, 0, SENTINEL)
		check(not bool(state.can_equip) and not bool(state.can_unequip) and StringName(state.reason) == gate,
			"the %s gate disables Equip and Unequip" % gate)
	gl.set_locale_now("en")
	check(String(Modal.call("reason_text", &"already_equipped", 0)) == "Already equipped in slot 1. A passive can be equipped only once per character.",
		"the duplicate reason names the other slot")
	check(String(Modal.call("reason_text", &"", -1)).is_empty(), "no reason, no status text")
	# Effect texts: the base form equals the Skill Tree detail; every run rank
	# uses the level-up card's rows; shared notes appear once.
	var tree_script: Script = load("res://scripts/ui/menus/skill_tree_modal.gd")
	var presentation: Script = load("res://scripts/upgrades/upgrade_presentation.gd")
	check(String(Effect.call("base_text", SENTINEL)) == String(tree_script.call("sentinel_numbers_text"))
		and String(Effect.call("base_text", WARDEN)) == String(tree_script.call("warden_numbers_text"))
		and String(Effect.call("base_text", SCRAP)) == String(tree_script.call("scrap_numbers_text")),
		"base forms are the Skill Tree's exact texts")
	for passive_id: StringName in [WARDEN, SENTINEL, SCRAP, TOTEM, Contract.PHANTOM, Contract.CARRION]:
		var ranks: Dictionary = Effect.call("upgrade_ranks", passive_id)
		var entries: Array = ranks.get("ranks", [])
		var matches := entries.size() == 3 and int(ranks.max_rank) == 3
		var keys := {}
		for index in range(entries.size()):
			var card_rows: Array = presentation.call("passive_rows", passive_id, index)
			for row: Dictionary in (entries[index] as Dictionary).rows:
				matches = matches and card_rows.any(func(card_row: Dictionary) -> bool: return card_row.text == row.text)
				keys[row.key] = int(keys.get(row.key, 0)) + 1
		for row: Dictionary in ranks.get("general", []):
			keys[row.key] = int(keys.get(row.key, 0)) + 1
		var once := true
		for key: Variant in keys:
			once = once and int(keys[key]) == 1
		check(matches and once and not (ranks.general as Array).is_empty(),
			"%s: three run ranks from the level-up rows, notes listed once" % passive_id)


# ------------------------------------------------------------------- open --

func _test_open() -> void:
	owned_profile(false)
	var select: Control = await open_loadout()
	check(select.loadout_modal.visible, "M opens the Loadout dialog")
	var picker := picker_of(select)
	check(picker != null and not picker.visible, "the selection dialog exists closed")
	var before := loadout_text()
	await open_slot(select, 1)
	check(not picker.visible and loadout_text() == before, "a locked slot opens nothing and changes nothing")
	check(String(panel_of(select).result_label.text) == "Slot 2 is locked. Unlock it with Passive Slots on the Shared page (6 SP).",
		"the locked slot names its unlock")
	check(not bool(panel_of(select).call("open_selection", 2)) and not picker.visible, "slot 3 (locked) opens nothing either")
	# Unlock slots 2 and 3, reopen the Loadout dialog.
	await tap_key(KEY_ESCAPE)
	gp.purchase_shared_node(GUN, &"shared.passive_slots")
	gp.purchase_shared_node(GUN, &"shared.passive_slots")
	await tap_key(KEY_M)
	await frames(2)
	check(int(gp.get_passive_loadout_view(GUN).capacity) == 3, "Shared Passive Slots III: three slots")
	before = loadout_text()
	# The host ScrollContainers above the (top_level) dialog: they must not
	# chase the focus into the dialog's own list while it is open.
	var host_scrolls := host_scrolls_of(picker)
	var host_follow: Array = host_scrolls.map(func(scroll: ScrollContainer) -> bool: return scroll.follow_focus)
	await open_slot(select, 0)
	check(picker.visible and int(panel_of(select).call("selecting_slot")) == 0, "Enter on slot 1 opens its selection dialog")
	check(not host_scrolls.is_empty() and int(picker.call("paused_host_scroll_count")) == host_follow.count(true)
		and host_scrolls.all(func(scroll: ScrollContainer) -> bool: return not scroll.follow_focus)
		and (picker.get("list_scroll") as ScrollContainer).follow_focus,
		"while open only the dialog's list follows the focus (host scrolls paused)")
	check(loadout_text() == before, "opening changes nothing")
	check(String((picker.get("title_label") as Label).text) == "Choose a passive for slot 1", "title names slot 1")
	check(String((picker.get("subtitle_label") as Label).text).contains("Sentinel Revolvers"), "subtitle names the slot's passive")
	check(StringName(picker.get("selected")) == SENTINEL and root.gui_get_focus_owner() == picker.call("card_button", SENTINEL),
		"the slot's passive is preselected and focused")
	check((picker.call("visible_cards") as Array) == PassiveCatalog.ids(), "every catalog passive has a card (All)")
	var states := {}
	for passive_id in PassiveCatalog.ids():
		var card: Button = picker.call("card_button", passive_id)
		states[passive_id] = String((card.find_child("State", true, false) as Label).text)
		# CHANGED CONTRACT (risk traits): a cardless trait's card is marked
		# "(trait)" (independent names from the contract fixture).
		# The catalog stores name keys; the card shows the rendered English
		# (independent literals for the six automatic passives).
		var shown_name := String(AUTOMATIC_NAMES_EN.get(passive_id, ""))
		if Contract.TRAIT_PASSIVES.has(passive_id):
			shown_name = "%s (trait)" % String(Contract.TRAIT_NAMES[passive_id])
		check(not shown_name.is_empty() and String((card.find_child("Name", true, false) as Label).text) == shown_name
			and (card.find_child("Icon", true, false) as TextureRect).texture != null, "%s card: name and pixel icon" % passive_id)
	check(String(states[SENTINEL]) == "Equipped in this slot", "Sentinel: Equipped in this slot")
	check(String(states[WARDEN]) == "Owned", "Warden: Owned")
	check(String(states[SCRAP]) == "Locked: 6 SP in the Scattergunner tree", "Scrap: Locked with its price and origin tree")
	check(String(states[TOTEM]) == "Locked: 8 SP for the shared skill Thunder Totem",
		"Thunder Totem: Locked with its price and the shared skill that sells it")
	check(button_of(picker, "equip_button").disabled and status_of(picker) == "Already equipped in this slot.",
		"Equip is off for the slot's own passive")
	check(not button_of(picker, "unequip_button").disabled and button_of(picker, "unequip_button").text == "Unequip Sentinel Revolvers",
		"Unequip names the slot's passive")
	var detail := String(picker.call("detail_text"))
	var Effect: Script = load(EFFECT_SCRIPT)
	check(detail.contains(String(Effect.call("sentinel_base_text"))), "the detail shows the exact base form")
	check(detail.contains("Rank 1/3") and detail.contains("Rank 2/3") and detail.contains("Rank 3/3")
		and detail.contains("Level-up ranks in a run (up to 3)"), "the detail lists every run rank")
	check(detail.contains("Range: 7.0 m -> 8.5 m") and detail.contains("Shared cadence: one tick every 0.8s -> 0.65s")
		and detail.contains("Shots per tick: 1 -> 2"), "the rank rows carry the real values")
	check(detail.contains("Owned through the Gunslinger tree."), "the detail names the origin tree ownership")
	# Arrow keys, one step at a time (catalog order Warden, Sentinel, Scrap,
	# Thunder Totem; the dialog opens on Sentinel). Every card step moves focus
	# AND the preview; leaving the list for the footer keeps the preview.
	await tap_key(KEY_DOWN)
	check(StringName(picker.get("selected")) == SCRAP and root.gui_get_focus_owner() == picker.call("card_button", SCRAP),
		"Down: Scrap Guardians focused and selected")
	check(card_in_list(picker, SCRAP), "the focused card lies inside the visible list")
	# CHANGED CONTRACT (Thunder Totem): Scrap is no longer the last card; the
	# appended Thunder Totem card comes next.
	await tap_key(KEY_DOWN)
	check(StringName(picker.get("selected")) == TOTEM and root.gui_get_focus_owner() == picker.call("card_button", TOTEM)
		and card_in_list(picker, TOTEM), "Down: Thunder Totem focused, selected and scrolled into the visible list")
	# CHANGED CONTRACT (Phantom Executioner): Thunder Totem is no longer the last
	# card either; the appended Phantom Executioner card comes first, then the
	# footer. The same footer / return checks now run from the new last card.
	await tap_key(KEY_DOWN)
	check(StringName(picker.get("selected")) == Contract.PHANTOM
		and root.gui_get_focus_owner() == picker.call("card_button", Contract.PHANTOM)
		and card_in_list(picker, Contract.PHANTOM), "Down: Phantom Executioner focused, selected and scrolled into the visible list")
	check(String(states[Contract.PHANTOM]) == "Locked: 8 SP in the Desert Reaper tree",
		"Phantom Executioner: Locked with its price and origin tree")
	# CHANGED CONTRACT (Carrion Swarm): Phantom Executioner is no longer the
	# last card; the appended Carrion Swarm card comes first, then the footer.
	# The same footer / return checks now run from the new last card.
	await tap_key(KEY_DOWN)
	check(StringName(picker.get("selected")) == Contract.CARRION
		and root.gui_get_focus_owner() == picker.call("card_button", Contract.CARRION)
		and card_in_list(picker, Contract.CARRION), "Down: Carrion Swarm focused, selected and scrolled into the visible list")
	check(String(states[Contract.CARRION]) == "Locked: earn the achievement Grounded",
		"Carrion Swarm: Locked, naming its achievement (no price)")
	var carrion_detail := String(picker.call("detail_text"))
	check(carrion_detail.contains("Carrion Swarm: earn the achievement Grounded to unlock it for good.")
		and carrion_detail.contains(String(Effect.call("base_text", Contract.CARRION)))
		and carrion_detail.contains("Vultures per wave: 3 -> 5") and carrion_detail.contains("Rank 3/3"),
		"the locked Carrion Swarm names its achievement, base form and run ranks")
	check(button_of(picker, "equip_button").disabled and status_of(picker) == "Locked: earn its achievement first. Nothing was changed.",
		"Equip is off for the locked achievement passive, with its own reason")
	# CHANGED CONTRACT (risk traits): Carrion Swarm is no longer the last card;
	# the three appended traits come next (each locked by its achievement, no
	# rank rows), then the footer.
	# CHANGED CONTRACT (combat traits): Momentum is no longer the last card
	# either; Berserker, Iron Skin and Predator follow it (the same per-trait
	# checks). The footer / return checks now run from Predator, the new last
	# card, and walk back up through every trait to Carrion Swarm.
	# CHANGED CONTRACT (recovery traits): Predator is no longer the last card;
	# Vampirism, Second Wind and Soul Collector follow it (the same per-trait
	# checks); the footer / return checks now run from Soul Collector.
	# CHANGED CONTRACT (fortune traits): Soul Collector is no longer the last
	# card; Gambler, Purified Blood and Overdrive follow it (the same per-trait
	# checks); the footer / return checks now run from Overdrive.
	# CHANGED CONTRACT (survival traits): Overdrive is no longer the last card;
	# Executioner, Lone Survivor and Heavyweight follow it (the same per-trait
	# checks); the footer / return checks now run from Heavyweight.
	check(Contract.TRAIT_PASSIVES.size() == 15 and Contract.TRAIT_PASSIVES.back() == Contract.HEAVYWEIGHT
		and Contract.TRAIT_PASSIVES[5] == Contract.PREDATOR and Contract.TRAIT_PASSIVES[8] == Contract.SOUL_COLLECTOR
		and Contract.TRAIT_PASSIVES[11] == Contract.OVERDRIVE,
		"fifteen traits follow Carrion Swarm (Predator sixth, Soul Collector ninth, Overdrive twelfth); Heavyweight is the last card")
	for trait_id: StringName in Contract.TRAIT_PASSIVES:
		await tap_key(KEY_DOWN)
		var achievement_name := String(Contract.TRAIT_ACHIEVEMENT_NAMES[trait_id])
		var trait_detail := String(picker.call("detail_text"))
		check(StringName(picker.get("selected")) == trait_id and root.gui_get_focus_owner() == picker.call("card_button", trait_id)
			and card_in_list(picker, trait_id) and String(states[trait_id]) == "Locked: earn the achievement %s" % achievement_name,
			"Down: %s focused, selected, scrolled into the list, locked by %s" % [trait_id, achievement_name])
		check(trait_detail.contains("%s: earn the achievement %s to unlock it for good." % [String(Contract.TRAIT_NAMES[trait_id]), achievement_name])
			and trait_detail.contains(String(Effect.call("base_text", trait_id))) and not trait_detail.contains("Rank 1/")
			and not trait_detail.contains("Level-up ranks in a run")
			and button_of(picker, "equip_button").disabled and status_of(picker) == "Locked: earn its achievement first. Nothing was changed.",
			"%s: the locked trait names its achievement and exact effect, no run ranks; Equip off with the reason" % trait_id)
	await tap_key(KEY_DOWN)
	check(root.gui_get_focus_owner() == button_of(picker, "unequip_button") and StringName(picker.get("selected")) == Contract.HEAVYWEIGHT,
		"Down from the last card: the footer's first enabled button (Unequip); Heavyweight stays selected")
	await tap_key(KEY_UP)
	check(root.gui_get_focus_owner() == picker.call("card_button", Contract.HEAVYWEIGHT)
		and StringName(picker.get("selected")) == Contract.HEAVYWEIGHT and card_in_list(picker, Contract.HEAVYWEIGHT),
		"Up from the footer: back on the selected card")
	for trait_id: StringName in [Contract.LONE_SURVIVOR, Contract.EXECUTIONER, Contract.OVERDRIVE,
			Contract.PURIFIED_BLOOD, Contract.GAMBLER, Contract.SOUL_COLLECTOR, Contract.SECOND_WIND,
			Contract.VAMPIRISM, Contract.PREDATOR, Contract.IRON_SKIN, Contract.BERSERKER, Contract.MOMENTUM,
			Contract.LAST_STAND, Contract.GLASS]:
		await tap_key(KEY_UP)
		check(StringName(picker.get("selected")) == trait_id and root.gui_get_focus_owner() == picker.call("card_button", trait_id)
			and card_in_list(picker, trait_id), "Up: %s focused, selected and visible again" % trait_id)
	await tap_key(KEY_UP)
	check(root.gui_get_focus_owner() == picker.call("card_button", Contract.CARRION)
		and StringName(picker.get("selected")) == Contract.CARRION and card_in_list(picker, Contract.CARRION),
		"Up: Carrion Swarm focused, selected and visible again")
	await tap_key(KEY_UP)
	check(root.gui_get_focus_owner() == picker.call("card_button", Contract.PHANTOM)
		and StringName(picker.get("selected")) == Contract.PHANTOM and card_in_list(picker, Contract.PHANTOM),
		"Up: Phantom Executioner focused, selected and visible again")
	var phantom_detail := String(picker.call("detail_text"))
	check(phantom_detail.contains("Phantom Executioner: buy it in the Desert Reaper tree for 8 SP (needs Weapon Damage rank 1).")
		and phantom_detail.contains(String(Effect.call("base_text", Contract.PHANTOM)))
		and phantom_detail.contains("Damage per scythe hit: 150 -> 200") and phantom_detail.contains("Rank 3/3"),
		"the locked Phantom Executioner names its tree, price, requirement, base form and run ranks")
	check(button_of(picker, "equip_button").disabled and status_of(picker) == "Locked: buy it in its origin tree first. Nothing was changed.",
		"Equip is off for the locked tree passive, with the reason")
	await tap_key(KEY_UP)
	check(StringName(picker.get("selected")) == TOTEM and root.gui_get_focus_owner() == picker.call("card_button", TOTEM)
		and card_in_list(picker, TOTEM), "Up: Thunder Totem focused, selected and visible again")
	var totem_detail := String(picker.call("detail_text"))
	check(totem_detail.contains("Thunder Totem: buy the shared skill Thunder Totem for 8 SP, paid by the character you are viewing.")
		and totem_detail.contains("Chain targets: 2 -> 3") and totem_detail.contains("Rank 3/3"),
		"the locked Thunder Totem names its shared skill, price and run ranks")
	check(button_of(picker, "equip_button").disabled and status_of(picker) == "Locked: buy its shared skill first. Nothing was changed.",
		"Equip is off for the locked shared passive, with its own reason")
	await tap_key(KEY_UP)
	check(StringName(picker.get("selected")) == SCRAP and root.gui_get_focus_owner() == picker.call("card_button", SCRAP),
		"Up: Scrap Guardians focused and selected again")
	await tap_key(KEY_UP)
	check(StringName(picker.get("selected")) == SENTINEL and root.gui_get_focus_owner() == picker.call("card_button", SENTINEL),
		"Up: Sentinel Revolvers focused and selected again")
	await tap_key(KEY_UP)
	check(StringName(picker.get("selected")) == WARDEN and root.gui_get_focus_owner() == picker.call("card_button", WARDEN)
		and card_in_list(picker, WARDEN), "Up: Warden Blades focused, selected and visible in the list")
	await tap_key(KEY_DOWN)
	await tap_key(KEY_DOWN)
	check(StringName(picker.get("selected")) == SCRAP and root.gui_get_focus_owner() == picker.call("card_button", SCRAP)
		and card_in_list(picker, SCRAP) and focus_inside(picker), "Down twice from Warden: Scrap Guardians again")
	detail = String(picker.call("detail_text"))
	check(detail.contains("Scrap Guardians: buy it in the Scattergunner tree for 6 SP (needs Walking Speed rank 1)."),
		"a locked passive names its price and requirement")
	check(button_of(picker, "equip_button").disabled and status_of(picker) == "Locked: buy it in its origin tree first. Nothing was changed.",
		"Equip is off for a locked passive, with the reason")
	check(loadout_text() == before, "selecting cards changes nothing")
	# Filters (mouse).
	# CHANGED CONTRACT (Thunder Totem): All 4, Offensive 3 (Defensive / Utility unchanged).
	var expected := {&"": Contract.filter_label("All", Contract.CATALOG_COUNT),
		&"offensive": Contract.filter_label("Offensive", Contract.OFFENSIVE.size()),
		&"defensive": Contract.filter_label("Defensive", Contract.DEFENSIVE.size()),
		&"utility": Contract.filter_label("Utility", Contract.UTILITY.size())}
	# CHANGED CONTRACT (Phantom Executioner): All 5, Offensive 4 (Defensive /
	# Utility unchanged).
	# CHANGED CONTRACT (Carrion Swarm): All 6, Offensive 5 (Defensive /
	# Utility unchanged).
	# CHANGED CONTRACT (risk traits): All 9, Offensive 7, Defensive 1, Utility 1
	# (the first non-empty Utility filter).
	# CHANGED CONTRACT (combat traits): All 12, Offensive 9, Defensive 2,
	# Utility 1 (unchanged: Momentum).
	# CHANGED CONTRACT (recovery traits): All 15, Offensive 9, Defensive 4,
	# Utility 2 (Momentum, then Soul Collector).
	# CHANGED CONTRACT (fortune traits): All 18, Offensive 9, Defensive 5,
	# Utility 4 (Momentum, Soul Collector, Gambler, Overdrive).
	# CHANGED CONTRACT (survival traits): All 21, Offensive 11, Defensive 6,
	# Utility 4 (unchanged).
	check(String(expected[&""]) == "All (21)" and String(expected[&"offensive"]) == "Offensive (11)"
		and String(expected[&"defensive"]) == "Defensive (6)" and String(expected[&"utility"]) == "Utility (4)",
		"the expected filter labels are All (21), Offensive (11), Defensive (6), Utility (4)")
	for target: StringName in [&"", &"offensive", &"defensive", &"utility"]:
		check(String((picker.call("filter_button", target) as Button).text) == String(expected[target]),
			"filter label %s" % expected[target])
	await click(picker.call("filter_button", &"utility"))
	# Runtime copy: indexing the compile-time-empty const directly fails to parse.
	var utility_ids: Array[StringName] = Contract.UTILITY.duplicate()
	if utility_ids.is_empty():
		check((picker.call("visible_cards") as Array).is_empty() and (picker.get("empty_label") as Label).is_visible_in_tree()
			and StringName(picker.get("selected")) == &"" and button_of(picker, "equip_button").disabled,
			"Utility: no cards, an explanatory note, Equip off")
		var empty_note := String((picker.get("empty_label") as Label).text)
		var empty_detail := String(picker.call("detail_text"))
		check(empty_detail.contains("Choose another category to see available passives.") and not empty_detail.contains(empty_note),
			"empty filter: the detail points to another category instead of repeating the list note")
		check(status_of(picker).is_empty() and not button_of(picker, "unequip_button").disabled,
			"empty filter: no impossible status instruction; Unequip stays available for the occupied slot")
		check(resolved(picker) and focus_inside(picker), "empty filter: texts resolved, focus stays inside")
	else:
		# The first Utility entry: the same number of checks, now on its cards.
		var first_utility: StringName = utility_ids[0]
		check((picker.call("visible_cards") as Array) == utility_ids and not (picker.get("empty_label") as Label).is_visible_in_tree()
			and (picker.call("visible_cards") as Array) == [Contract.MOMENTUM, Contract.SOUL_COLLECTOR, Contract.GAMBLER,
				Contract.OVERDRIVE],
			"Utility: exactly the contract's Utility cards (Momentum, Soul Collector, Gambler, Overdrive), no empty-category note")
		# The detail shows the rendered English name (independent contract name).
		var first_name := String(Contract.TRAIT_NAMES.get(first_utility, ""))
		check(StringName(picker.get("selected")) == first_utility and not first_name.is_empty()
			and String(picker.call("detail_text")).contains(first_name)
			and not String(picker.call("detail_text")).contains("Choose another category to see available passives."),
			"Utility: the first card is selected and detailed")
		check(card_in_list(picker, first_utility) and loadout_text() == before,
			"Utility: its card is listed; choosing the filter changed nothing")
		check(resolved(picker) and focus_inside(picker), "Utility: texts resolved, focus stays inside")
	await click(picker.call("filter_button", &"defensive"))
	# CHANGED CONTRACT (combat traits): Iron Skin is appended after Scrap
	# Guardians; Scrap Guardians stays first and selected.
	# CHANGED CONTRACT (recovery traits): Vampirism and Second Wind follow.
	# CHANGED CONTRACT (fortune traits): Purified Blood follows Second Wind.
	# CHANGED CONTRACT (survival traits): Heavyweight follows Purified Blood.
	check((picker.call("visible_cards") as Array) == [SCRAP, Contract.IRON_SKIN, Contract.VAMPIRISM, Contract.SECOND_WIND,
			Contract.PURIFIED_BLOOD, Contract.HEAVYWEIGHT]
		and (picker.call("visible_cards") as Array) == Contract.DEFENSIVE and StringName(picker.get("selected")) == SCRAP,
		"Defensive: Scrap Guardians, Iron Skin, Vampirism, Second Wind, Purified Blood, Heavyweight")
	await click(picker.call("filter_button", &"offensive"))
	# CHANGED CONTRACT (Carrion Swarm): appended to the Offensive list.
	# CHANGED CONTRACT (risk traits): Glass Cannon and Last Stand appended after it.
	# CHANGED CONTRACT (combat traits): Berserker and Predator appended after them.
	# CHANGED CONTRACT (survival traits): Executioner and Lone Survivor after Predator.
	check((picker.call("visible_cards") as Array) == [WARDEN, SENTINEL, TOTEM, Contract.PHANTOM, Contract.CARRION,
			Contract.GLASS, Contract.LAST_STAND, Contract.BERSERKER, Contract.PREDATOR, Contract.EXECUTIONER,
			Contract.LONE_SURVIVOR]
		and (picker.call("visible_cards") as Array) == Contract.OFFENSIVE
		and Contract.has_prefix(picker.call("visible_cards") as Array, Contract.OFFENSIVE_BEFORE_COMBAT_TRAITS)
		and Contract.has_prefix(picker.call("visible_cards") as Array, Contract.OFFENSIVE_BEFORE_SURVIVAL_TRAITS),
		"Offensive: the nine earlier cards unchanged, then Executioner and Lone Survivor")
	await click(picker.call("filter_button", &""))
	check((picker.call("visible_cards") as Array).size() == Contract.CATALOG_COUNT
		and (picker.call("visible_cards") as Array) == Contract.CATALOG_PASSIVES and loadout_text() == before,
		"All again (twenty-one cards in catalog order); filters changed nothing")
	check(inside(picker.get("box")) and inside(button_of(picker, "equip_button")) and inside(button_of(picker, "back_button")),
		"the dialog and its buttons lie inside the window")
	check(resolved(picker), "every text resolved")
	await tap_key(KEY_ESCAPE)
	check(not picker.visible and int(picker.call("paused_host_scroll_count")) == 0
		and host_scrolls.map(func(scroll: ScrollContainer) -> bool: return scroll.follow_focus) == host_follow,
		"closing restores the host scrolls' follow_focus")


# ----------------------------------------------------------------- change --

func _test_change() -> void:
	owned_profile(true)
	var select: Control = await open_loadout()
	var picker: Control = await open_slot(select, 0)
	var warden_card: Button = picker.call("card_button", WARDEN)
	warden_card.grab_focus()
	await frames(2)
	check(StringName(picker.get("selected")) == WARDEN and not button_of(picker, "equip_button").disabled
		and button_of(picker, "equip_button").text == "Equip Warden Blades in slot 1", "Warden selected: Equip names it and slot 1")
	# A held Confirm (and its repeats) never equips. refresh() disarms first,
	# so the check does not depend on how fast the frames ran.
	var before := loadout_text()
	button_of(picker, "equip_button").grab_focus()
	await frames(2)
	picker.call("refresh")
	key_event(KEY_ENTER, true)
	await frames(2)
	key_event(KEY_ENTER, true, true)
	await frames(2)
	await create_timer(0.35, true, false, true).timeout
	check(not bool(picker.call("is_armed")), "a held Confirm keeps the dialog unarmed")
	key_event(KEY_ENTER, false)
	await frames(3)
	check(loadout_text() == before and int(picker.get("early_presses_ignored")) >= 1 and picker.visible,
		"releasing the held Confirm on Equip changes nothing")
	check(gp.get_run_passives(GUN) == [SENTINEL], "slot 1 still holds Sentinel Revolvers")
	check(await wait_armed(picker), "the dialog arms once Confirm is released")
	await tap_key(KEY_ENTER)
	check(gp.get_run_passives(GUN) == [WARDEN], "one armed Equip: Warden Blades replaces Sentinel Revolvers in slot 1")
	check(not picker.visible and root.gui_get_focus_owner() == slot_button(select, 0), "the dialog closes; slot 1 has focus")
	check(String(panel_of(select).result_label.text) == "Warden Blades equipped in slot 1. Changes apply to your next run.",
		"the result line reports the change")
	check(int(picker.get("equip_requests")) == 1, "exactly one equip request")
	# Slot 2: the first unused owned passive is preselected; controller A equips.
	gi._on_pad_activity(7)
	picker = await open_slot(select, 1)
	check(StringName(picker.get("selected")) == SENTINEL, "empty slot 2 preselects the unused Sentinel Revolvers")
	check(await wait_armed(picker), "armed")
	await tap_pad(JOY_BUTTON_A)
	check(root.gui_get_focus_owner() == picker.get("equip_button") and gp.get_run_passives(GUN) == [WARDEN],
		"controller A on the card selects it and moves to Equip; nothing changed yet")
	await tap_pad(JOY_BUTTON_A)
	check(gp.get_run_passives(GUN) == [WARDEN, SENTINEL] and not picker.visible, "controller A on Equip fills slot 2")
	gi._on_keyboard_mouse_activity()
	# Slot 3: both owned passives are in use; no duplicate is possible.
	picker = await open_slot(select, 2)
	check(StringName(picker.get("selected")) == WARDEN, "slot 3 preselects the first owned passive")
	var warden_state := String((picker.call("card_button", WARDEN).find_child("State", true, false) as Label).text)
	var sentinel_state := String((picker.call("card_button", SENTINEL).find_child("State", true, false) as Label).text)
	check(warden_state == "Equipped in slot 1" and sentinel_state == "Equipped in slot 2", "cards name the other slots")
	check(button_of(picker, "equip_button").disabled
		and status_of(picker) == "Already equipped in slot 1. A passive can be equipped only once per character.",
		"no duplicate: Equip off, the status names slot 1")
	check(button_of(picker, "unequip_button").disabled, "an empty slot cannot be unequipped")
	before = loadout_text()
	picker.call("equip_now")
	check(loadout_text() == before and int(picker.get("equip_requests")) == 2, "a forced Equip sends no duplicate request")
	await click(picker.get("back_button"))
	check(not picker.visible and root.gui_get_focus_owner() == slot_button(select, 2), "Back (mouse) closes; slot 3 has focus")
	check(loadout_text() == before, "Back changed nothing")
	# Unequip slot 2 with the keyboard.
	picker = await open_slot(select, 1)
	check(await wait_armed(picker), "armed")
	button_of(picker, "unequip_button").grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	check(gp.get_run_passives(GUN) == [WARDEN] and not picker.visible, "Unequip empties slot 2")
	check(String(panel_of(select).result_label.text) == "Slot 2 is empty now. Changes apply to your next run.",
		"the result line reports the empty slot")
	# An active run refuses the change: the dialog stays with the reason.
	picker = await open_slot(select, 1)
	check(StringName(picker.get("selected")) == SENTINEL and not button_of(picker, "equip_button").disabled, "Sentinel ready")
	var run: Object = gp.begin_run({"character_id": GUN, "mode": &"endless", "starting_map_id": &"desert_dunes",
		"eligible": true})
	before = loadout_text()
	picker.call("equip_now")
	await frames(2)
	check(loadout_text() == before and picker.visible, "the refused Equip changes nothing and keeps the dialog open")
	check(status_of(picker) == "Skill trees can only be changed between runs.", "the dialog names the active-run gate")
	check(button_of(picker, "equip_button").disabled and button_of(picker, "unequip_button").disabled,
		"after the refusal the live state disables both changes")
	run.call("abandon")
	picker.call("refresh")
	check(not button_of(picker, "equip_button").disabled, "between runs Equip is available again")
	# A respec behind the open dialog: Warden Blades is no longer owned.
	var reset: Dictionary = gp.respec_skill_tree(REAPER)
	await frames(2)
	check(bool(reset.ok) and gp.get_run_passives(GUN).is_empty(), "the Reaper respec clears the equipped Warden Blades")
	var locked_text := String((picker.call("card_button", WARDEN).find_child("State", true, false) as Label).text)
	check(locked_text.begins_with("Locked:") and picker.visible, "the open dialog shows Warden Blades as Locked at once")
	await tap_key(KEY_ESCAPE)
	check(not picker.visible and select.loadout_modal.visible, "Escape cancels only the selection dialog")


# ----------------------------------------------------------------- cancel --

func _test_cancel() -> void:
	owned_profile(true)
	var select: Control = await open_loadout()
	var before := loadout_text()
	var picker: Control = await open_slot(select, 0)
	await tap_key(KEY_UP)
	check(StringName(picker.get("selected")) == WARDEN, "a different passive is selected")
	await tap_key(KEY_ESCAPE)
	check(not picker.visible and select.loadout_modal.visible and current_scene == select,
		"Escape cancels the selection only (Loadout dialog and Character Select stay)")
	check(root.gui_get_focus_owner() == slot_button(select, 0) and loadout_text() == before,
		"focus returns to slot 1; nothing changed")
	check(int(panel_of(select).get("selections_cancelled")) >= 1, "counted as a cancel")
	# Controller B.
	gi._on_pad_activity(7)
	picker = await open_slot(select, 0)
	await tap_pad(JOY_BUTTON_B)
	check(not picker.visible and select.loadout_modal.visible and root.gui_get_focus_owner() == slot_button(select, 0),
		"controller B cancels and restores focus")
	# Start and M never bypass the dialog.
	picker = await open_slot(select, 0)
	await tap_pad(JOY_BUTTON_START)
	check(picker.visible and select.loadout_modal.visible and current_scene == select, "Start is swallowed under the dialog")
	gi._on_keyboard_mouse_activity()
	await tap_key(KEY_M)
	check(picker.visible and select.loadout_modal.visible, "M does not close the Loadout dialog under the selection")
	# Clicks outside the box and on the covered Done button do nothing.
	await click_at(Vector2(4, 4))
	check(picker.visible and loadout_text() == before, "a click on the shade changes nothing")
	await click(select.loadout_modal.done_button)
	check(picker.visible and select.loadout_modal.visible, "the covered Done button never receives the click")
	# Focus stays inside (Tab ring and arrows).
	var trapped := true
	for index in range(16):
		await tap_key(KEY_TAB)
		trapped = trapped and focus_inside(picker)
	check(trapped, "Tab cycles inside the selection dialog")
	trapped = true
	for code: Key in [KEY_UP, KEY_UP, KEY_UP, KEY_LEFT, KEY_RIGHT, KEY_DOWN, KEY_DOWN, KEY_DOWN, KEY_DOWN, KEY_RIGHT,
			KEY_LEFT, KEY_UP, KEY_DOWN, KEY_DOWN, KEY_DOWN]:
		await tap_key(code)
		trapped = trapped and focus_inside(picker)
	check(trapped, "arrow keys never leave the selection dialog")
	check(loadout_text() == before, "navigation changed nothing")
	# The detail panel is focusable and scrolls.
	var detail_frame: Control = picker.get("detail_frame")
	detail_frame.grab_focus()
	await frames(2)
	check(root.gui_get_focus_owner() == detail_frame, "the detail panel takes focus (controller-readable)")
	await tap_key(KEY_LEFT)
	check(root.gui_get_focus_owner() == picker.call("card_button", StringName(picker.get("selected"))),
		"Left from the detail returns to the selected card")
	# The Back button (keyboard) cancels.
	button_of(picker, "back_button").grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	check(not picker.visible and root.gui_get_focus_owner() == slot_button(select, 0) and loadout_text() == before,
		"the Back button cancels and restores focus")
	# Closing the host under an open dialog cancels it for good.
	picker = await open_slot(select, 1)
	check(picker.visible, "reopened on slot 2")
	select.call("_close_loadout")
	await frames(2)
	check(not select.loadout_modal.visible and not bool(panel_of(select).call("is_selecting")), "closing the host cancels the dialog")
	await tap_key(KEY_M)
	await frames(2)
	check(select.loadout_modal.visible and not picker.visible, "the reopened Loadout dialog shows no stale selection dialog")
	check(loadout_text() == before, "nothing changed through all cancels")
	await tap_key(KEY_ESCAPE)
	check(not select.loadout_modal.visible and current_scene == select, "Escape then closes the Loadout dialog normally")
	# The Skill Tree page routes Back to the selection dialog first.
	select.skill_tree_button.grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await frames(4)
	var tree: Control = select.skill_tree_modal
	tree.call("show_page", &"loadout")
	await frames(3)
	var tree_panel: Control = tree.passive_panel
	check(bool(tree_panel.call("open_selection", 0)) and bool(tree.call("is_passive_select_open")),
		"the Passive Loadout page opens its own selection dialog")
	tree.call("handle_cancel")
	await frames(2)
	check(tree.visible and not bool(tree.call("is_passive_select_open")), "the tree's Back closes only the selection dialog")
	await tap_key(KEY_ESCAPE)
	check(not tree.visible, "the next Escape closes the tree")


# ----------------------------------------------------------------- locale --

func _test_locale() -> void:
	var expected := {
		# CHANGED CONTRACT (Thunder Totem): All counts four passives.
		# CHANGED CONTRACT (Phantom Executioner): All counts five passives; the
		# new card name is translated as well.
		# CHANGED CONTRACT (Carrion Swarm): All counts six cards; its name is
		# translated too.
		# CHANGED CONTRACT (risk traits): All counts nine cards and Utility one
		# (Momentum). The former empty-Utility note checks now check the first
		# real Utility card: its translated trait name, locked state, exact
		# effect row and the translated locked-achievement status.
		# CHANGED CONTRACT (combat traits): All counts twelve cards; the three
		# combat trait cards carry their translated trait names.
		# CHANGED CONTRACT (recovery traits): All counts fifteen cards and
		# Utility two (Momentum first, then Soul Collector); the three recovery
		# trait cards carry their translated trait names.
		# CHANGED CONTRACT (fortune traits): All counts eighteen cards and
		# Utility four (Momentum, Soul Collector, Gambler, Overdrive); the three
		# fortune trait cards carry their translated trait names.
		# CHANGED CONTRACT (survival traits): All counts twenty-one cards (Utility
		# still four); the three survival trait cards carry their translated trait
		# names, and Executioner is never the Phantom Executioner's name.
		"de": {"title": "Passive für Platz 1 wählen", "all": "Alle (21)", "utility": "Nützlich (4)", "decimal": "0,8",
			"momentum_card": "Schwung (Eigenschaft)", "momentum_state": "Gesperrt: Erreiche den Erfolg Erste Schritte",
			"momentum_row": "Bis zu +15 % Laufgeschwindigkeit, gleichmäßig aufgebaut über 3 s ununterbrochenes Laufen",
			"momentum_status": "Gesperrt: Erreiche zuerst ihren Erfolg. Nichts wurde geändert.", "totem": "Donnertotem",
			"phantom": "Phantomhenker", "carrion": "Aasschwarm",
			"combat_cards": ["Berserker (Eigenschaft)", "Eisenhaut (Eigenschaft)", "Raubtier (Eigenschaft)"],
			"recovery_cards": ["Vampirismus (Eigenschaft)", "Zweiter Atem (Eigenschaft)", "Seelensammler (Eigenschaft)"],
			"fortune_cards": ["Glücksspieler (Eigenschaft)", "Gereinigtes Blut (Eigenschaft)", "Overdrive (Eigenschaft)"],
			"survival_cards": ["Scharfrichter (Eigenschaft)", "Einzelkämpfer (Eigenschaft)", "Schwergewicht (Eigenschaft)"]},
		"pl": {"title": "Wybierz zdolność pasywną dla miejsca 1", "all": "Wszystkie (21)", "utility": "Użytkowe (4)",
			"decimal": "0,8", "momentum_card": "Rozpęd (cecha)", "momentum_state": "Zablokowana: zdobądź osiągnięcie Pierwsze kroki",
			"momentum_row": "Do +15% prędkości ruchu, narastające równomiernie przez 3 s nieprzerwanego chodu",
			"momentum_status": "Zablokowana: najpierw zdobądź jej osiągnięcie. Nic nie zostało zmienione.",
			"totem": "Totem Gromu", "phantom": "Widmowy Kat", "carrion": "Rój Padlinożerców",
			"combat_cards": ["Berserk (cecha)", "Żelazna skóra (cecha)", "Drapieżnik (cecha)"],
			"recovery_cards": ["Wampiryzm (cecha)", "Drugi oddech (cecha)", "Kolekcjoner dusz (cecha)"],
			"fortune_cards": ["Hazardzista (cecha)", "Oczyszczona krew (cecha)", "Przeładowanie (cecha)"],
			"survival_cards": ["Egzekutor (cecha)", "Samotny ocalały (cecha)", "Waga ciężka (cecha)"]},
	}
	for locale: String in ["de", "pl"]:
		owned_profile(true)
		var select: Control = await open_loadout(locale)
		var picker: Control = await open_slot(select, 0)
		var data: Dictionary = expected[locale]
		check(picker.visible, "%s: the dialog opens" % locale)
		check(String((picker.get("title_label") as Label).text) == String(data.title), "%s: title translated" % locale)
		check(String((picker.call("filter_button", &"") as Button).text) == String(data.all)
			and String((picker.call("filter_button", &"utility") as Button).text) == String(data.utility),
			"%s: filters translated with counts" % locale)
		check(String(picker.call("detail_text")).contains(String(data.decimal)), "%s: decimal comma in the base numbers" % locale)
		check(resolved(picker), "%s: every text resolved" % locale)
		var totem_card: Button = picker.call("card_button", TOTEM)
		check(totem_card != null and String((totem_card.find_child("Name", true, false) as Label).text) == String(data.totem),
			"%s: the Thunder Totem card name is translated" % locale)
		var phantom_card: Button = picker.call("card_button", Contract.PHANTOM)
		check(phantom_card != null and String((phantom_card.find_child("Name", true, false) as Label).text) == String(data.phantom),
			"%s: the Phantom Executioner card name is translated" % locale)
		var carrion_card: Button = picker.call("card_button", Contract.CARRION)
		check(carrion_card != null and String((carrion_card.find_child("Name", true, false) as Label).text) == String(data.carrion),
			"%s: the Carrion Swarm card name is translated" % locale)
		var combat_names: Array = []
		for trait_id: StringName in Contract.COMBAT_TRAITS:
			var combat_card: Button = picker.call("card_button", trait_id)
			combat_names.append(String((combat_card.find_child("Name", true, false) as Label).text) if combat_card != null else "")
		check(combat_names == (data.combat_cards as Array), "%s: the three combat trait card names are translated" % locale)
		var recovery_names: Array = []
		for trait_id: StringName in Contract.RECOVERY_TRAITS:
			var recovery_card: Button = picker.call("card_button", trait_id)
			recovery_names.append(String((recovery_card.find_child("Name", true, false) as Label).text) if recovery_card != null else "")
		check(recovery_names == (data.recovery_cards as Array), "%s: the three recovery trait card names are translated" % locale)
		var fortune_names: Array = []
		for trait_id: StringName in Contract.FORTUNE_TRAITS:
			var fortune_card: Button = picker.call("card_button", trait_id)
			fortune_names.append(String((fortune_card.find_child("Name", true, false) as Label).text) if fortune_card != null else "")
		check(fortune_names == (data.fortune_cards as Array), "%s: the three fortune trait card names are translated" % locale)
		var survival_names: Array = []
		for trait_id: StringName in Contract.SURVIVAL_TRAITS:
			var survival_card: Button = picker.call("card_button", trait_id)
			survival_names.append(String((survival_card.find_child("Name", true, false) as Label).text) if survival_card != null else "")
		check(survival_names == (data.survival_cards as Array)
			and not String(survival_names[0]).begins_with(String(data.phantom)),
			"%s: the three survival trait card names are translated; Executioner differs from the Phantom" % locale)
		await click(picker.call("filter_button", &"utility"))
		var momentum_card: Button = picker.call("card_button", Contract.MOMENTUM)
		check(resolved(picker) and not (picker.get("empty_label") as Label).is_visible_in_tree()
			and (picker.call("visible_cards") as Array) == [Contract.MOMENTUM, Contract.SOUL_COLLECTOR, Contract.GAMBLER,
				Contract.OVERDRIVE]
			and String((momentum_card.find_child("Name", true, false) as Label).text) == String(data.momentum_card)
			and String((momentum_card.find_child("State", true, false) as Label).text) == String(data.momentum_state),
			"%s: Utility shows Momentum, its translated trait name and locked achievement state" % locale)
		check(StringName(picker.get("selected")) == Contract.MOMENTUM
			and String(picker.call("detail_text")).contains(String(data.momentum_row))
			and status_of(picker) == String(data.momentum_status) and button_of(picker, "equip_button").disabled,
			"%s: the Momentum detail shows its exact translated effect row; Equip off with the translated reason" % locale)
		await tap_key(KEY_ESCAPE)
		check(not picker.visible and root.gui_get_focus_owner() == slot_button(select, 0), "%s: Escape restores slot 1" % locale)
	gl.set_locale_now("en")
