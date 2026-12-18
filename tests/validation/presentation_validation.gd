extends SceneTree

# ---------------------------------------------------------------------------
# Presentation validation: localization pipeline, controller/keyboard input,
# prompts, menus, the Scythe and Insight interaction (versioned test suite -
# never shipped, excluded from the export preset). It drives the REAL
# production scenes, autoloads and run controllers.
#
# Run (native console build, from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/validation/presentation_validation.gd
# Prints "PRESENTATION VALIDATION passed=N failed=M" and exits 1 on failure.
#
# PARSE ORDER NOTE: SceneTree --script entry points are parsed before
# autoload identifiers exist, so this file never names GameInput/GameLocale/
# GameAudio/RunSession; it fetches them from /root.
#
# ISOLATION: the harness holds the debug persistence leases of GameAudio,
# GameInput and GameLocale for its whole run, so no user settings file is
# written (asserted via save counters). Persistence is tested against a
# temporary fixture file under tests/output/ that is deleted afterwards. All
# simulated input is synthetic InputEvents; this is NOT a physical
# controller test. The detailed rumble/Controls-menu checks live in
# tests/validation/controls_rumble_validation.gd.
# ---------------------------------------------------------------------------

const SEP := "\u0004"
const OUTPUT_DIR := "res://tests/output"
const TEMP_INPUT_FILE := "res://tests/output/presentation_validation_input.cfg"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const CHARACTER_SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const PAD := 4
const PAD_B := 6
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_DISCOVERY := 8
const MODE_KBM := 0
const MODE_CONTROLLER := 1
const MODE_LOST := 2
# Scene texts that scripts always replace or hide (editor placeholders).
const SCENE_PLACEHOLDERS := ["0%", "Selected: Gunslinger / Pistol",
	"Arrows + Enter to select  |  Tab to navigate  |  Mouse + click to attack",
	"Time survived: 00:00\\nZombies defeated: 0", "Esc to continue", "Gunslinger / Pistol",
	"Time: 00:00", "Zombies defeated: 0", "Difficulty: 1", "Level 1", "XP: 0 / 20",
	"Cures: 0 / 2", "INFECTED: 30.0s", "Sand Step [Space]: READY",
	"Arrow keys to navigate  |  Enter to select", "UPGRADE",
	"Level 2 reached!\nChoose one upgrade. The run is paused."]
# Untranslated startup signet: the signet is fixed English branding that never follows the
# locale. Its scene stores genuine message keys (no literal, no coverage
# exemption: both raw TSCN tokens pass the normal catalog check), keeps
# Node.AUTO_TRANSLATE_MODE_DISABLED, and its root resolves each key to the
# en.po msgstr at NOTIFICATION_SCENE_INSTANTIATED (tests/regression/startup_intro.gd
# asserts that mode and both instantiated texts). The English below is pinned
# here independently of the catalog; _is_fixed_signet verifies the narrow
# contract on a real instance.
const SIGNET_SCENE := "res://scenes/ui/menus/startup_intro.tscn"
# Raw TSCN key -> [authorized label path, independently pinned English msgstr].
const SIGNET_KEYS := {
	"title.coil_project": ["Center/Signet/ProjectName", "COIL PROJECT"],
	"title.team_10": ["Center/Signet/TeamName", "TEAM 10"],
}
# Player-facing messages removed with the simplified Controls menu. They must
# not linger in any catalog (or in code) once unreferenced.
const OBSOLETE_MESSAGES := ["Movement deadzone", "Aim deadzone", "Aim smoothing", "Instant", "Off",
	"Start or Escape cancels.",
	"Press a controller button or trigger for {action}. Start or Escape cancels."]

var passed := 0
var failed := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var catalog: Dictionary = {}
var catalog_entries: Array = []
var neutral_id_pattern := RegEx.create_from_string("^[a-z0-9_]+(\\.[a-z0-9_]+)+$")
var original_accumulated_input := true


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		print("FAIL: ", label)


func frames(count: int) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(count):
		await physics_frame


func seconds(value: float) -> void:
	await create_timer(value, true, false, true).timeout


# ------------------------------------------------------------ input events --

func key_event(physical: int, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = physical as Key
	event.keycode = physical as Key
	event.pressed = pressed
	Input.parse_input_event(event)


func tap_key(physical: int) -> void:
	key_event(physical, true)
	await frames(2)
	key_event(physical, false)
	await frames(2)


func pad_button(device: int, button: int, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.device = device
	event.button_index = button as JoyButton
	event.pressed = pressed
	Input.parse_input_event(event)


func tap_pad(device: int, button: int) -> void:
	pad_button(device, button, true)
	await frames(2)
	pad_button(device, button, false)
	await frames(2)


func pad_axis(device: int, axis: int, value: float) -> void:
	var event := InputEventJoypadMotion.new()
	event.device = device
	event.axis = axis as JoyAxis
	event.axis_value = value
	Input.parse_input_event(event)


func mouse_motion(distance: float) -> void:
	var event := InputEventMouseMotion.new()
	event.relative = Vector2(distance, 0.0)
	event.screen_relative = Vector2(distance, 0.0)
	event.position = Vector2(640, 360)
	Input.parse_input_event(event)


func to_keyboard_mode() -> void:
	await tap_key(KEY_F9)


# ------------------------------------------------------------------- run --

func _run() -> void:
	# Script-injected mouse motions must be dispatched individually, rather
	# than merged with the desktop window's native events in rendered runs.
	original_accumulated_input = Input.use_accumulated_input
	Input.use_accumulated_input = false
	gi = root.get_node_or_null("/root/GameInput")
	gl = root.get_node_or_null("/root/GameLocale")
	ga = root.get_node_or_null("/root/GameAudio")
	session = root.get_node_or_null("/root/RunSession")
	check(gi != null and gl != null and ga != null and session != null, "autoloads present (GameInput, GameLocale)")
	if gi == null or gl == null or ga == null or session == null:
		await _finish()
		return
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.call("begin_debug_lease")
	gl.call("begin_debug_lease")
	ga.debug_persistence_leases += 1
	# Real title/selection/arena scenes below report to a temporary profile.
	gp = root.get_node_or_null("/root/GameProgress")
	check(gp != null, "GameProgress autoload present")
	if gp != null:
		gp.call("begin_debug_lease")
	var input_saves: int = gi.save_count
	var locale_saves: int = gl.save_count
	gi.call("reset_settings")
	gl.call("set_locale_now", "en")

	_load_catalog()
	_test_catalog_integrity()
	_test_catalog_coverage()
	_test_formatter()
	await _test_locales()
	_test_input_settings_persistence()
	await _test_device_state_machine()
	_test_prompt_families()
	await _test_rebinding_and_deadzones()
	await _test_title_and_options()
	await _test_character_select()
	await _test_controller_gameplay()
	await _test_disconnect_flows()
	await _test_menus_live_language()
	await _test_scythe()
	await _test_interact_and_discovery()
	await _test_layout_budget()

	check(gi.save_count == input_saves, "no input settings were written during validation")
	check(gl.save_count == locale_saves, "no language settings were written during validation")
	check(not gi.call("save_settings"), "input save refused while a lease is held")
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	await _finish()


func _finish() -> void:
	if gp != null and bool(gp.call("has_debug_lease")):
		gp.call("end_debug_lease")
	if gl != null:
		gl.call("disable_pseudo_locale")
		gl.call("end_debug_lease")
	if gi != null:
		gi.call("end_debug_lease")
	if ga != null:
		ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
		ga.call("stop_music", 0.0)
		ga.call("stop_all_sfx")
	paused = false
	if current_scene != null and not current_scene.scene_file_path.ends_with("title_screen.tscn"):
		change_scene_to_file(TITLE_SCENE)
		await frames(4)
	# Title._ready() starts its theme after the deferred scene transition.
	# Stop AFTER that transition, then let the audio mixer release its voice.
	if ga != null:
		ga.call("stop_music", 0.0)
		ga.call("stop_all_sfx")
	await create_timer(0.3, true, false, true).timeout
	print("PRESENTATION VALIDATION passed=%d failed=%d" % [passed, failed])
	Input.use_accumulated_input = original_accumulated_input
	quit(1 if failed > 0 else 0)


# ===================================================== localization data ==

func _load_catalog() -> void:
	catalog.clear()
	catalog_entries.clear()
	check(FileAccess.file_exists("res://localization/en.po"), "en.po readable")
	catalog_entries.append_array(_read_po("res://localization/en.po"))


func _read_po(path: String) -> Array:
	# Minimal PO reader: an entry is complete once its msgstr was read; the
	# next msgctxt/msgid starts a new one. Continuation lines append. Returns
	# {"ctx", "id", "str"} entries; the header (empty msgid) is skipped.
	var entries: Array = []
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return entries
	var entry := {}
	var field := ""
	var lines := file.get_as_text().split("\n")
	for raw in lines:
		var line := String(raw).strip_edges()
		if line.begins_with("#") or line.is_empty():
			continue
		if line.begins_with("msgctxt ") or line.begins_with("msgid "):
			if entry.has("str"):
				_store_entry(entries, String(entry.get("ctx", "")), String(entry.get("id", "")), String(entry["str"]))
				entry = {}
			field = "ctx" if line.begins_with("msgctxt ") else "id"
			entry[field] = _po_string(line.substr(line.find(" ") + 1))
		elif line.begins_with("msgstr "):
			field = "str"
			entry[field] = _po_string(line.trim_prefix("msgstr "))
		elif line.begins_with("\"") and not field.is_empty():
			entry[field] = String(entry.get(field, "")) + _po_string(line)
	if entry.has("str"):
		_store_entry(entries, String(entry.get("ctx", "")), String(entry.get("id", "")), String(entry["str"]))
	return entries


func _po_string(token: String) -> String:
	var text := token.strip_edges()
	if text.begins_with("\"") and text.ends_with("\"") and text.length() >= 2:
		text = text.substr(1, text.length() - 2)
	return text.c_unescape()


func _store_entry(entries: Array, context: String, msgid: String, msgstr: String) -> void:
	if msgid.is_empty():
		return
	entries.append({"ctx": context, "id": msgid, "str": msgstr})


func _is_neutral_id(msgid: String) -> bool:
	# Stable language-neutral key: lowercase dotted segments ("title.endless").
	return neutral_id_pattern.search(msgid) != null


func _has(source: String, context: String = "") -> bool:
	return catalog.has(context + SEP + source)


func _test_catalog_integrity() -> void:
	var duplicates := 0
	var placeholder_mismatch := 0
	var empty := 0
	var not_neutral := PackedStringArray()
	for entry in catalog_entries:
		var key: String = String(entry.ctx) + SEP + String(entry.id)
		if catalog.has(key):
			duplicates += 1
			print("  duplicate msgid: ", entry.id)
		catalog[key] = entry.str
		if String(entry["str"]).is_empty():
			empty += 1
		if not _is_neutral_id(String(entry.id)):
			not_neutral.append(String(entry.id))
		# A neutral key carries no placeholders; the English msgstr is the
		# authoritative placeholder set every translation must keep.
		if not LocText.placeholders(String(entry.id)).is_empty():
			placeholder_mismatch += 1
			print("  placeholder in msgid: ", entry.id)
	check(catalog_entries.size() > 300, "English catalog has the full source set (%d entries)" % catalog_entries.size())
	check(duplicates == 0, "no duplicate msgid/msgctxt pairs")
	check(empty == 0, "every English msgstr is filled")
	check(not_neutral.is_empty(), "every en.po msgid is a stable language-neutral key %s" % str(not_neutral))
	# Every locale: the same msgctxt/msgid set as en.po, every msgstr filled,
	# exactly the placeholders of the English msgstr.
	for locale in ["de", "pl"]:
		var path := "res://localization/%s.po" % locale
		var entries := _read_po(path)
		var seen := {}
		var locale_duplicates := 0
		var extra := PackedStringArray()
		for entry in entries:
			var key: String = String(entry.ctx) + SEP + String(entry.id)
			if seen.has(key):
				locale_duplicates += 1
			seen[key] = String(entry["str"])
			if not catalog.has(key):
				extra.append(String(entry.id))
		var absent := PackedStringArray()
		var untranslated := PackedStringArray()
		for entry in catalog_entries:
			var key: String = String(entry.ctx) + SEP + String(entry.id)
			if not seen.has(key):
				absent.append(String(entry.id))
				continue
			var target := String(seen[key])
			if target.is_empty():
				untranslated.append(String(entry.id))
			elif LocText.placeholders(target) != LocText.placeholders(String(entry["str"])):
				placeholder_mismatch += 1
				print("  placeholder mismatch (%s): %s" % [locale, entry.id])
		check(entries.size() == catalog_entries.size() and locale_duplicates == 0,
			"%s.po has exactly the en.po entries (%d / %d)" % [locale, entries.size(), catalog_entries.size()])
		check(absent.is_empty() and extra.is_empty(),
			"%s.po matches every en.po key and context (missing %s, extra %s)" % [locale, str(absent), str(extra)])
		check(untranslated.is_empty(), "every %s msgstr is filled %s" % [locale, str(untranslated)])
	check(placeholder_mismatch == 0, "every msgstr keeps exactly the placeholders of the English msgstr")
	var loaded: Resource = load("res://localization/en.po")
	check(loaded is Translation and (loaded as Translation).locale.begins_with("en"), "en.po loads directly as an English Translation")
	var registered: PackedStringArray = ProjectSettings.get_setting("internationalization/locale/translations", PackedStringArray())
	check(registered.has("res://localization/en.po"), "en.po registered in project settings")


func _test_catalog_coverage() -> void:
	# 1. Literals in production scripts wrapped by a translation helper.
	var regex := RegEx.create_from_string('(?:\\btr|LocText\\.(?:mark|msg|tr_format|translate))\\(\\s*"((?:[^"\\\\]|\\\\.)*)"')
	var missing := PackedStringArray()
	var scanned := 0
	var obsolete_in_code := PackedStringArray()
	for path in _files("res://scripts", ".gd"):
		if path.begins_with("res://scripts/debug/"):
			continue
		var source := FileAccess.get_file_as_string(path)
		for found in regex.search_all(source):
			var literal := found.get_string(1).c_unescape()
			scanned += 1
			if literal.is_empty():
				continue
			# Obsolete wording either as a literal or behind a key's English text.
			if OBSOLETE_MESSAGES.has(literal) or OBSOLETE_MESSAGES.has(String(catalog.get(SEP + literal, ""))):
				obsolete_in_code.append("%s: %s" % [path.get_file(), literal])
			if not _has(literal):
				missing.append("%s: %s" % [path.get_file(), literal])
	check(scanned > 150, "coverage scan found the wrapped literals (%d)" % scanned)
	check(obsolete_in_code.is_empty(), "no script still uses a removed Controls message %s" % str(obsolete_in_code))
	# 2. Player-facing resource fields (shared .tres data).
	for path in _files("res://data", ".tres"):
		var resource: Resource = load(path)
		if resource == null:
			continue
		for property in ["display_name", "description", "card_title", "style_text", "human_text",
				"mutated_text", "flavor", "portal_label"]:
			if not (property in resource):
				continue
			var value := String(resource.get(property))
			if not value.is_empty() and not _has(value):
				missing.append("%s.%s: %s" % [path.get_file(), property, value])
		if resource is BlessingDefinition:
			# The uppercase card title is its own key (title_name); its English
			# text is the uppercase English name.
			var blessing := resource as BlessingDefinition
			var expected_title := String(catalog.get(SEP + blessing.display_name, "")).to_upper()
			if blessing.title_name.is_empty() or not _has(blessing.title_name) or expected_title.is_empty() \
					or String(catalog.get(SEP + blessing.title_name, "")) != expected_title:
				missing.append("blessing title: %s (%s)" % [blessing.title_name, expected_title])
		if "patterns" in resource:
			for pattern in resource.get("patterns"):
				if pattern != null and not _has(String(pattern.display_name)):
					missing.append("pattern: " + String(pattern.display_name))
	# 3. Tables of source messages declared as constants.
	for entry in WeaponStats.DISPLAY:
		if not _has(String(entry[1])):
			missing.append("stat label: " + String(entry[1]))
	var controls: Dictionary = load("res://scripts/ui/menus/controls_menu.gd").get_script_constant_map()
	for table_name in ["ACTION_NAMES", "FAMILY_NAMES"]:
		for value in (controls[table_name] as Dictionary).values():
			if not _has(String(value)):
				missing.append("controls: " + String(value))
	var rumble_context := String(controls["RUMBLE_CONTEXT"])
	for table_name in ["RUMBLE_STATE_NAMES", "RUMBLE_LEVEL_NAMES"]:
		for value in controls[table_name]:
			if not _has(String(value), rumble_context):
				missing.append("controls (%s): %s" % [rumble_context, String(value)])
	check((controls["RUMBLE_LEVEL_NAMES"] as Array).size() == InputSettings.RUMBLE_FACTORS.size(),
		"one rumble level name per intensity factor")
	for family in PromptCatalog.PAD_BUTTONS:
		var table: Dictionary = PromptCatalog.PAD_BUTTONS[family]
		for button in table:
			var spoken := String(table[button][1])
			if String(table[button][0]).is_empty() and not _has(spoken, "input"):
				missing.append("input name: " + spoken)
	for description in PromptCatalog.SYSTEM_DESCRIPTIONS.values():
		if not _has(String(description), "input"):
			missing.append("input description: " + String(description))
	for value in PromptCatalog.DPAD.values():
		if not _has(String(value), "input"):
			missing.append("input name: " + String(value))
	for value in PromptCatalog.MOUSE_NAMES.values():
		if not _has(String(value[1]), "input"):
			missing.append("input name: " + String(value[1]))
	# Fixed input words: stable "input" keys with their independent English text.
	var input_words := {"input.left_stick": "Left Stick", "input.right_stick": "Right Stick", "input.d_pad": "D-pad",
		"input.mouse": "Mouse", "input.arrows": "Arrows", "input.unbound": "Unbound", "input.cross": "Cross"}
	for word: String in input_words:
		if not _has(word, "input") or String(catalog.get("input" + SEP + word, "")) != String(input_words[word]):
			missing.append("input name: %s (%s)" % [word, input_words[word]])
	# 4. Static scene texts.
	# Untranslated startup signet: the REAL startup intro, instantiated outside the tree (its root
	# already resolved the keys at NOTIFICATION_SCENE_INSTANTIATED; no _ready;
	# freed below), verifies the fixed-English signet contract.
	var signet_packed := load(SIGNET_SCENE) as PackedScene
	var signet_root: Node = signet_packed.instantiate() if signet_packed != null else null
	check(signet_root != null, "the startup intro instantiates for the signet check")
	_check_signet_predicate(signet_packed, signet_root)
	var signet_raw := PackedStringArray()
	var signet_verified := PackedStringArray()
	var scene_regex := RegEx.create_from_string('(?m)^text = "((?:[^"\\\\]|\\\\.)*)"')
	for path in _files("res://scenes", ".tscn"):
		if path.begins_with("res://scenes/debug/"):
			continue
		for found in scene_regex.search_all(FileAccess.get_file_as_string(path)):
			var raw := found.get_string(1).replace("\r", "")
			if SCENE_PLACEHOLDERS.has(raw) or not RegEx.create_from_string("[A-Za-z]").search(raw):
				continue
			# No exemption: signet tokens also pass the catalog check below.
			if path == SIGNET_SCENE:
				signet_raw.append(raw)
				if _is_fixed_signet(path, raw, signet_root):
					signet_verified.append(raw)
			if not _has(raw.c_unescape()):
				missing.append("%s: %s" % [path.get_file(), raw])
	signet_raw.sort()
	signet_verified.sort()
	var signet_expected := PackedStringArray(SIGNET_KEYS.keys())
	signet_expected.sort()
	check(signet_raw == signet_expected,
		"the signet scene stores exactly the two signet keys as raw text %s" % str(signet_raw))
	check(signet_verified == signet_expected,
		"both raw signet keys show their pinned English once each on the instantiated signet %s" % str(signet_verified))
	if signet_root != null:
		signet_root.free()
	for item in missing:
		print("  missing from en.po: ", item)
	check(missing.is_empty(), "every player-facing source message is in the English catalog")
	# 5. Removed Controls messages are gone from every catalog.
	var lingering := PackedStringArray()
	for path in ["res://localization/en.po", "res://localization/de.po", "res://localization/pl.po"]:
		var text := FileAccess.get_file_as_string(path)
		for message: String in OBSOLETE_MESSAGES:
			if text.contains("msgid \"%s\"" % message.c_escape()):
				lingering.append("%s: %s" % [path.get_file(), message])
	# With neutral keys the English wording lives in the en.po msgstr only.
	for entry in catalog_entries:
		if OBSOLETE_MESSAGES.has(String(entry["str"])):
			lingering.append("en.po: %s = %s" % [entry.id, entry["str"]])
	check(lingering.is_empty(), "obsolete deadzone/smoothing/percentage messages removed from catalogs %s" % str(lingering))


func _is_fixed_signet(path: String, raw: String, scene_root: Node) -> bool:
	# Untranslated startup signet: NARROW fixed-English signet contract. True ONLY when:
	#   - the raw TSCN token comes from SIGNET_SCENE and is one of the two SIGNET_KEYS,
	#   - it is a genuine neutral key whose en.po msgstr equals the pinned English,
	#   - the given INSTANTIATED scene has a translation-DISABLED root,
	#   - exactly ONE node in it shows that English, at the authorized label path,
	#     and no node still shows the unresolved key,
	#   - that label and every ancestor below the root INHERIT (none re-enables).
	# It grants no coverage exemption: the raw keys are catalog-checked anyway.
	if path != SIGNET_SCENE or not SIGNET_KEYS.has(raw) or scene_root == null:
		return false
	var english := String(SIGNET_KEYS[raw][1])
	if not _is_neutral_id(raw) or not _has(raw) or String(catalog.get(SEP + raw, "")) != english:
		return false
	if scene_root.auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED:
		return false
	var carriers: Array[Node] = []
	_collect_text_nodes(scene_root, english, carriers)
	var key_carriers: Array[Node] = []
	_collect_text_nodes(scene_root, raw, key_carriers)
	var label := scene_root.get_node_or_null(NodePath(String(SIGNET_KEYS[raw][0]))) as Label
	if label == null or label.text != english or carriers.size() != 1 or carriers[0] != label \
			or not key_carriers.is_empty():
		return false
	var node: Node = label
	while node != scene_root:
		if node == null or node.auto_translate_mode != Node.AUTO_TRANSLATE_MODE_INHERIT:
			return false
		node = node.get_parent()
	return true


func _collect_text_nodes(node: Node, text: String, into: Array[Node]) -> void:
	if "text" in node and str(node.get("text")) == text:
		into.append(node)
	for child in node.get_children():
		_collect_text_nodes(child, text, into)


func _check_signet_predicate(packed: PackedScene, real_root: Node) -> void:
	# Untranslated startup signet: positive and negative controls of the fixed-English signet
	# contract. Every probe is a fresh instance outside the tree, freed right after.
	for key: String in SIGNET_KEYS:
		check(_is_neutral_id(key) and _has(key) and String(catalog.get(SEP + key, "")) == String(SIGNET_KEYS[key][1]),
			"signet: %s is a genuine key with the pinned English msgstr" % key)
	check(real_root != null and real_root.auto_translate_mode == Node.AUTO_TRANSLATE_MODE_DISABLED
		and _is_fixed_signet(SIGNET_SCENE, "title.coil_project", real_root)
		and _is_fixed_signet(SIGNET_SCENE, "title.team_10", real_root),
		"signet: the instantiated translation-disabled signet shows both pinned English lines")
	check(not _is_fixed_signet("res://scenes/ui/menus/title_screen.tscn", "title.coil_project", real_root)
		and not _is_fixed_signet("res://scenes/ui/menus/startup_intro_copy.tscn", "title.team_10", real_root),
		"signet: the same keys in another scene are refused")
	check(not _is_fixed_signet(SIGNET_SCENE, "PLAY", real_root)
		and not _is_fixed_signet(SIGNET_SCENE, "COIL PROJECT", real_root)
		and not _is_fixed_signet(SIGNET_SCENE, "TEAM 10", real_root)
		and not _is_fixed_signet(SIGNET_SCENE, "title.coil_project_team_10", real_root)
		and not _is_fixed_signet(SIGNET_SCENE, "title.team_1", real_root)
		and not _is_fixed_signet(SIGNET_SCENE, "", real_root),
		"signet: literals, unrelated or altered tokens in the signet scene are refused")
	check(not _is_fixed_signet(SIGNET_SCENE, "title.coil_project", null),
		"signet: no verified scene instance, no acceptance")
	# Catalog drift: an English msgstr other than the pinned text is refused.
	var drift_key := SEP + "title.team_10"
	var had_drift_key := catalog.has(drift_key)
	var saved_drift: Variant = catalog.get(drift_key)
	catalog[drift_key] = "TEAM 11"
	check(not _is_fixed_signet(SIGNET_SCENE, "title.team_10", real_root),
		"signet: a catalog msgstr that differs from the pinned English is refused")
	if had_drift_key:
		catalog[drift_key] = saved_drift
	else:
		catalog.erase(drift_key)
	if packed == null:
		check(false, "signet: the startup intro scene loads for the negative probes")
		return
	# Translation-enabled branding: the root re-enabled (ALWAYS / INHERIT).
	for mode in [Node.AUTO_TRANSLATE_MODE_ALWAYS, Node.AUTO_TRANSLATE_MODE_INHERIT]:
		var enabled := packed.instantiate()
		enabled.auto_translate_mode = mode
		check(not _is_fixed_signet(SIGNET_SCENE, "title.coil_project", enabled)
			and not _is_fixed_signet(SIGNET_SCENE, "title.team_10", enabled),
			"signet: a translation-enabled root (mode %d) is refused" % mode)
		enabled.free()
	# A re-enabled ancestor or label below the disabled root is refused too.
	for relative in ["Center", "Center/Signet", "Center/Signet/ProjectName"]:
		var reenabled := packed.instantiate()
		var node := reenabled.get_node_or_null(NodePath(relative))
		if node != null:
			node.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_ALWAYS
		check(node != null and not _is_fixed_signet(SIGNET_SCENE, "title.coil_project", reenabled),
			"signet: %s re-enabling translation is refused" % relative)
		reenabled.free()
	# The same words on a second, translatable node of the scene are refused.
	var duplicated := packed.instantiate()
	var extra := Label.new()
	extra.text = "TEAM 10"
	duplicated.add_child(extra)
	check(not _is_fixed_signet(SIGNET_SCENE, "title.team_10", duplicated),
		"signet: a second node carrying the signet text is refused")
	duplicated.free()
	# An unresolved key still shown on the label (instantiation hook missing) is refused.
	var unresolved := packed.instantiate()
	var team_label := unresolved.get_node_or_null(NodePath(String(SIGNET_KEYS["title.team_10"][0]))) as Label
	if team_label != null:
		team_label.text = "title.team_10"
	check(team_label != null and not _is_fixed_signet(SIGNET_SCENE, "title.team_10", unresolved),
		"signet: a label still showing its raw key is refused")
	unresolved.free()


func _files(root_path: String, suffix: String) -> PackedStringArray:
	var result := PackedStringArray()
	for directory in DirAccess.get_directories_at(root_path):
		result.append_array(_files(root_path.path_join(directory), suffix))
	for file_name in DirAccess.get_files_at(root_path):
		if file_name.ends_with(suffix):
			result.append(root_path.path_join(file_name))
	return result


func _test_formatter() -> void:
	check(LocText.format("A {x} B", {"x": "{y}", "y": "Z"}) == "A {y} B", "formatter is single-pass (no injection/recursion)")
	check(LocText.format("{{x}} {x}", {"x": 1}) == "{x} 1", "escaped braces stay literal")
	check(LocText.format("{missing} ok", {}) == "{missing} ok", "unknown placeholder stays visible")
	check(LocText.render(LocText.msg("Level {level} reached!", {"level": 7})) == "Level 7 reached!", "descriptor renders")
	check(LocText.render(LocText.msg("{boss} has fallen!", {"boss": LocText.msg("THE THIRSTING SAINT")})) \
		== "THE THIRSTING SAINT has fallen!", "nested descriptor parameter renders")
	var token := LocText.format("{input:dash}", {})
	check(token.begins_with("[") and token.ends_with("]") and token.length() > 2, "{input:dash} resolves to a live prompt")
	check(LocText.placeholders("{a} {{b}} {input:c} {a}") == PackedStringArray(["a", "input:c"]), "placeholder extraction")
	var source_params := {"xp": 3}
	var stored := LocText.msg("Supplies found: +{xp} XP", source_params)
	source_params["xp"] = 999
	check(LocText.render(stored) == "Supplies found: +3 XP", "descriptor params are copied when frozen")


func _test_locales() -> void:
	var supported: PackedStringArray = gl.call("get_supported_locales")
	check(supported.has("en") and not supported.has("en_XA"), "language list = real catalogs only")
	check(String(gl.call("get_locale_display_name", "en")) == "English", "English display name from catalog")
	check(bool(gl.call("enable_pseudo_locale")), "pseudo locale builds in a debug build")
	supported = gl.call("get_supported_locales")
	check(not supported.has("en_XA"), "pseudo locale stays hidden from the player list")
	var english: Translation = TranslationServer.get_translation_object("en")
	var broken := 0
	for source in english.get_message_list():
		var text := String(english.get_message(source))
		var pseudo := String(gl.call("pseudo_transform", text))
		if LocText.placeholders(pseudo) != LocText.placeholders(text):
			broken += 1
	check(broken == 0, "pseudo transform preserves every placeholder")
	check(bool(gl.call("set_locale_now", "en_XA")), "switch to pseudo locale")
	await frames(1)
	var start := LocText.translate("Start Game")
	check(start != "Start Game" and start.begins_with("[") and start.length() >= int("Start Game".length() * 1.3), "pseudo text is marked and expanded")
	var formatted := LocText.tr_format("Supplies found: +{xp} XP", {"xp": 42})
	check(formatted.contains("42") and not formatted.contains("{"), "parameters survive translation")
	# Untranslated fallback: a partial fixture catalog for a fake locale.
	var fixture := Translation.new()
	fixture.locale = "xx"
	fixture.add_message("Start Game", "XX-START")
	TranslationServer.add_translation(fixture)
	check(bool(gl.call("set_locale_now", "xx")), "fixture locale selectable while registered")
	check(LocText.translate("Start Game") == "XX-START", "fixture translation used")
	check(LocText.translate("Quit") == "Quit", "missing message falls back to English")
	TranslationServer.remove_translation(fixture)
	gl.call("set_locale_now", "en")
	check(LocText.translate("Start Game") == "Start Game", "back to English")


# ============================================================ input model ==

func _test_input_settings_persistence() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT_DIR))
	var settings := InputSettings.new()
	settings.prompt_family = InputSettings.FAMILY_PLAYSTATION
	settings.move_deadzone = 0.33
	settings.aim_deadzone = 0.41
	settings.aim_response = 0.5
	settings.rumble_enabled = false
	settings.rumble_level = InputSettings.RumbleLevel.LOW
	settings.confirm_button = InputSettings.CONFIRM_EAST
	settings.key_bindings[&"dash"] = {"type": "key", "physical": KEY_F}
	settings.pad_bindings[&"shoot"] = {"type": "button", "button": JOY_BUTTON_RIGHT_SHOULDER}
	check(settings.save_to(TEMP_INPUT_FILE) == OK, "temporary input settings saved")
	var loaded := InputSettings.new()
	check(loaded.load_from(TEMP_INPUT_FILE), "input settings reload")
	check(loaded.loaded_version == InputSettings.VERSION, "saved file uses the current settings version")
	check(loaded.prompt_family == InputSettings.FAMILY_PLAYSTATION and is_equal_approx(loaded.move_deadzone, 0.33) \
		and is_equal_approx(loaded.aim_deadzone, 0.41) and is_equal_approx(loaded.aim_response, 0.5) \
		and not loaded.rumble_enabled and loaded.rumble_level == InputSettings.RumbleLevel.LOW \
		and loaded.rumble == 0.0 and loaded.confirm_button == InputSettings.CONFIRM_EAST, "values round-trip")
	check(int(loaded.key_bindings[&"dash"].physical) == KEY_F and int(loaded.pad_bindings[&"shoot"].button) == JOY_BUTTON_RIGHT_SHOULDER, "bindings round-trip")
	var config := ConfigFile.new()
	config.set_value("meta", "version", 1)
	config.set_value("input", "move_deadzone", "wide")
	config.set_value("input", "rumble", 9.0)
	config.set_value("input", "prompt_family", "sega")
	config.set_value("bindings", "dash_key", {"type": "key", "physical": KEY_ESCAPE})
	config.set_value("bindings", "shoot_pad", {"type": "button", "button": JOY_BUTTON_START})
	config.save(TEMP_INPUT_FILE)
	loaded = InputSettings.new()
	loaded.load_from(TEMP_INPUT_FILE)
	check(is_equal_approx(loaded.move_deadzone, InputSettings.DEFAULT_MOVE_DEADZONE) and loaded.rumble == 1.0 \
		and loaded.rumble_enabled and loaded.rumble_level == InputSettings.RumbleLevel.MAXIMUM \
		and loaded.prompt_family == InputSettings.FAMILY_AUTO, "malformed values fall back / clamp")
	check(loaded.key_bindings.is_empty() and loaded.pad_bindings.is_empty() and loaded.rejected_entries >= 4, "reserved bindings rejected on load")
	config = ConfigFile.new()
	config.set_value("meta", "version", 99)
	config.set_value("input", "rumble", 0.1)
	config.save(TEMP_INPUT_FILE)
	loaded = InputSettings.new()
	check(not loaded.load_from(TEMP_INPUT_FILE) and loaded.rumble_enabled \
		and loaded.rumble_level == InputSettings.DEFAULT_RUMBLE_LEVEL, "newer file version ignored safely")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEMP_INPUT_FILE))


func _test_device_state_machine() -> void:
	for action in [&"shoot", &"dash", &"interact", &"pause", &"aim_left", &"aim_right", &"aim_up", &"aim_down"]:
		check(InputMap.has_action(action), "semantic action exists: %s" % action)
	await to_keyboard_mode()
	check(int(gi.device_mode) == MODE_KBM, "starts in keyboard/mouse mode")
	pad_axis(PAD, JOY_AXIS_LEFT_X, 0.3)
	await frames(2)
	check(int(gi.device_mode) == MODE_KBM, "analog drift below activation does not switch")
	pad_axis(PAD, JOY_AXIS_LEFT_X, 0.0)
	await tap_pad(PAD, JOY_BUTTON_X)
	check(int(gi.device_mode) == MODE_CONTROLLER and int(gi.active_device) == PAD, "pad press -> controller mode, active pad")
	check(_pad_devices(&"ui_accept") == [PAD] and _pad_devices(&"shoot") == [PAD], "joypad events scoped to the active pad")
	var consumed: int = gi.consumed_switch_events
	await tap_pad(PAD_B, JOY_BUTTON_X)
	check(int(gi.active_device) == PAD_B and int(gi.consumed_switch_events) == consumed + 1, "second pad takes over; its first press is consumed")
	check(_pad_devices(&"ui_accept") == [PAD_B], "menus now listen only to the new active pad")
	var lost := [0]
	var on_lost := func(_device: int) -> void: lost[0] += 1
	gi.connect("active_controller_lost", on_lost)
	gi.call("notify_joy_connection", PAD, false)
	check(int(gi.device_mode) == MODE_CONTROLLER and lost[0] == 0, "disconnect of an inactive pad changes nothing")
	gi.call("notify_joy_connection", PAD_B, false)
	check(int(gi.device_mode) == MODE_LOST and lost[0] == 1, "active pad disconnect -> CONTROLLER_LOST")
	check(_pad_devices(&"ui_accept") == [-1], "lost mode listens to every pad")
	gi.call("notify_joy_connection", PAD_B, true)
	check(int(gi.device_mode) == MODE_CONTROLLER, "reconnect restores controller mode")
	gi.disconnect("active_controller_lost", on_lost)
	mouse_motion(80.0)
	await frames(2)
	check(int(gi.device_mode) == MODE_CONTROLLER, "mouse movement right after pad input keeps controller prompts (grace)")
	check(int(gi.call("get_aim_source")) == 0, "but mouse movement takes over the AIM")
	await seconds(0.7)
	mouse_motion(80.0)
	await frames(2)
	check(int(gi.device_mode) == MODE_KBM, "long mouse movement later switches prompts to keyboard/mouse")
	check(int(gi.rejected_mode_transitions) == 0, "no illegal device-mode transition was requested")


func _pad_devices(action: StringName) -> Array:
	var devices := []
	for event in InputMap.action_get_events(action):
		if event is InputEventJoypadButton or event is InputEventJoypadMotion:
			if not devices.has(event.device):
				devices.append(event.device)
	return devices


func _test_prompt_families() -> void:
	check(PromptCatalog.detect_family("Xbox Series X Controller", {}) == InputSettings.FAMILY_XBOX, "detect Xbox")
	check(PromptCatalog.detect_family("PS5 Controller", {}) == InputSettings.FAMILY_PLAYSTATION, "detect PlayStation")
	check(PromptCatalog.detect_family("Wireless Controller", {"vendor_id": 0x054C}) == InputSettings.FAMILY_PLAYSTATION, "detect Sony by vendor")
	check(PromptCatalog.detect_family("Nintendo Switch Pro Controller", {}) == InputSettings.FAMILY_NINTENDO, "detect Nintendo")
	check(PromptCatalog.detect_family("Steam Deck", {}) == InputSettings.FAMILY_STEAM, "explicit Steam Deck name -> Steam art")
	check(PromptCatalog.detect_family("Steam Virtual Gamepad", {}) == InputSettings.FAMILY_XBOX, "Steam virtual pad -> Xbox (documented limit)")
	check(PromptCatalog.detect_family("USB Gamepad 8BitDo-ish", {}) == InputSettings.FAMILY_GENERIC, "unknown -> generic")
	var expected := {&"xbox": ["RT", "A"], &"playstation": ["R2", ""], &"nintendo": ["ZR", "B"],
		&"steam": ["R2", "A"], &"generic": ["R2", ""]}
	for family in expected:
		gi.call("set_prompt_family", family)
		var shoot: Dictionary = gi.call("get_action_prompt", &"shoot", 1)
		var interact: Dictionary = gi.call("get_action_prompt", &"interact", 1)
		check(String(shoot.label) == String(expected[family][0]), "%s attack prompt %s" % [family, shoot.label])
		check(String(interact.label) == String(expected[family][1]), "%s interact prompt" % family)
		check(String(interact.position) == "south", "%s interact is the bottom face button" % family)
	gi.call("set_prompt_family", &"playstation")
	var cross: Dictionary = gi.call("get_action_prompt", &"interact", 1)
	check(String(cross.symbol) == "cross" and PromptCatalog.bracket_text(cross) == "[Cross]", "PlayStation symbol + readable name")
	gi.call("set_prompt_family", &"xbox")
	var keyboard: Dictionary = gi.call("get_action_prompt", &"dash", 0)
	check(String(keyboard.device) == "keyboard" and String(keyboard.shape) == "key", "keyboard prompt for dash")
	gi.call("set_confirm_button", InputSettings.CONFIRM_EAST)
	var confirm: Dictionary = gi.call("get_action_prompt", &"menu_confirm", 1)
	check(String(confirm.label) == "B", "confirm swap is reflected by prompts (derived from bindings)")
	var accept_buttons := []
	for event in InputMap.action_get_events(&"ui_accept"):
		if event is InputEventJoypadButton:
			accept_buttons.append(int(event.button_index))
	check(accept_buttons == [JOY_BUTTON_B], "confirm swap rebinds ui_accept to the right face button")
	gi.call("set_confirm_button", InputSettings.CONFIRM_SOUTH)
	gi.call("set_prompt_family", InputSettings.FAMILY_AUTO)


func _test_rebinding_and_deadzones() -> void:
	gi.call("reset_bindings")
	check(bool(gi.call("set_binding", &"key", &"dash", {"type": "key", "physical": KEY_F})), "rebind dash to F")
	check(_has_key(&"dash", KEY_F) and not _has_key(&"dash", KEY_SPACE), "InputMap follows the binding")
	check(bool(gi.call("set_binding", &"key", &"interact", {"type": "key", "physical": KEY_F})), "rebind interact to F")
	check(_has_key(&"interact", KEY_F) and _has_key(&"dash", KEY_E), "conflict swaps (dash gets E)")
	check(not gi.call("set_binding", &"key", &"dash", {"type": "key", "physical": KEY_ESCAPE}), "Escape stays reserved")
	check(not gi.call("set_binding", &"pad", &"shoot", {"type": "button", "button": JOY_BUTTON_START}), "Start stays reserved")
	check(not gi.call("set_binding", &"pad", &"shoot", {"type": "button", "button": JOY_BUTTON_DPAD_UP}), "D-pad stays reserved")
	check(_has_key(&"move_left", KEY_LEFT), "arrow-key fallback is never removed")
	check(bool(gi.call("set_binding", &"pad", &"dash", {"type": "button", "button": JOY_BUTTON_LEFT_SHOULDER})), "pad rebind dash to LB")
	gi.call("reset_bindings")
	check(_has_key(&"dash", KEY_SPACE) and _has_key(&"interact", KEY_E), "reset restores defaults")
	# Deadzones (radial, internal settings; no longer in the Controls menu).
	await tap_pad(PAD, JOY_BUTTON_X)
	gi.call("set_move_deadzone", 0.5)
	pad_axis(PAD, JOY_AXIS_LEFT_X, 0.4)
	await frames(2)
	var inside: Vector2 = gi.call("get_move_vector")
	check(inside.length() == 0.0, "stick inside the move deadzone does not move")
	pad_axis(PAD, JOY_AXIS_LEFT_X, 0.9)
	await frames(2)
	var outside: Vector2 = gi.call("get_move_vector")
	check(outside.x > 0.5, "stick outside the move deadzone moves")
	pad_axis(PAD, JOY_AXIS_LEFT_X, 0.0)
	gi.call("set_aim_deadzone", 0.6)
	pad_axis(PAD, JOY_AXIS_RIGHT_X, 0.5)
	await frames(2)
	var aim_inside: Vector2 = gi.call("get_aim_vector")
	check(aim_inside.length() == 0.0, "independent aim deadzone")
	pad_axis(PAD, JOY_AXIS_RIGHT_X, 0.0)
	gi.call("reset_settings")
	check(is_equal_approx(float(gi.settings.move_deadzone), InputSettings.DEFAULT_MOVE_DEADZONE) \
		and is_equal_approx(float(gi.settings.aim_deadzone), InputSettings.DEFAULT_AIM_DEADZONE) \
		and is_equal_approx(float(gi.settings.aim_response), InputSettings.DEFAULT_AIM_RESPONSE),
		"reset restores the internal stick defaults")
	# Held-input suppression.
	Input.action_press(&"shoot")
	gi.call("suppress_held_gameplay_actions")
	check(not gi.call("gameplay_pressed", &"shoot"), "held attack is suppressed after a menu")
	Input.action_release(&"shoot")
	await frames(2)
	Input.action_press(&"shoot")
	check(bool(gi.call("gameplay_pressed", &"shoot")), "a fresh press works after release")
	Input.action_release(&"shoot")
	await to_keyboard_mode()


func _has_key(action: StringName, physical: int) -> bool:
	for event in InputMap.action_get_events(action):
		if event is InputEventKey and int(event.physical_keycode) == physical:
			return true
	return false


# ================================================================= menus ==

func _test_title_and_options() -> void:
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	var title := current_scene
	# The item stores the stable key (never a translated string); en.po gives
	# its English text.
	var mode_key := String(title.mode_selector.get_item_text(0))
	check(mode_key == "title.endless" and LocText.is_key(mode_key) and String(catalog.get(SEP + mode_key, "")) == "Endless",
		"mode labels stay stable source text")
	check(title.mode_selector.get_node(title.mode_selector.focus_neighbor_bottom) == title.start_button, "mode -> start")
	check(title.quit_button.get_node(title.quit_button.focus_neighbor_bottom) == title.mode_selector, "quit wraps to mode")
	title._open_options()
	await frames(2)
	check(title.start_button.focus_mode == Control.FOCUS_NONE, "menu behind Options cannot take focus")
	check(title.audio_options.music_slider.has_focus(), "Options focuses its first slider")
	title.audio_options._open_controls()
	await frames(2)
	var controls: Control = title.audio_options.controls_menu
	check(controls.visible and controls.family_selector.has_focus(), "Controls opens with focus")
	check(not ("move_slider" in controls) and not ("aim_slider" in controls) and not ("response_slider" in controls) \
		and not ("rumble_slider" in controls), "advanced sliders are gone from the Controls menu")
	controls._begin_capture(&"dash", &"key", controls.key_buttons[&"dash"])
	await seconds(0.3)
	key_event(KEY_G, true)
	await frames(2)
	key_event(KEY_G, false)
	await frames(2)
	check(_has_key(&"dash", KEY_G) and int(controls.capture_state) == 0, "capture binds the next key and returns to IDLE")
	controls._begin_capture(&"interact", &"key", controls.key_buttons[&"interact"])
	controls._capture_started_msec -= 7000
	await frames(2)
	check(int(controls.capture_state) == 0 and int(controls.captures_cancelled) >= 1, "capture times out (no focus trap)")
	controls._begin_capture(&"interact", &"key", controls.key_buttons[&"interact"])
	await seconds(0.3)
	await tap_key(KEY_ESCAPE)
	check(int(controls.capture_state) == 0 and _has_key(&"interact", KEY_E), "Escape cancels a capture without binding")
	await tap_key(KEY_ESCAPE)
	check(not controls.visible and title.audio_options.visible, "Back closes only Controls")
	check(title.audio_options.controls_button.has_focus(), "focus returns to the Controls button")
	await tap_key(KEY_ESCAPE)
	check(not title.audio_options.visible and title.options_button.has_focus(), "Back closes Options, focus restored")
	check(title.start_button.focus_mode == Control.FOCUS_ALL, "menu focus restored")
	gi.call("reset_bindings")


func _test_character_select() -> void:
	session.selected_mode = 0
	change_scene_to_file(CHARACTER_SELECT_SCENE)
	await frames(4)
	await tap_key(KEY_ESCAPE)
	await frames(3)
	# Menu flow: Back from the character selection returns to the starting-world
	# selection (Title -> MapSelection -> CharacterSelect).
	check(current_scene.scene_file_path.ends_with("map_selection.tscn"), "Back/Escape leaves character select for the world selection")
	await tap_key(KEY_ESCAPE)
	await frames(3)
	check(current_scene.scene_file_path.ends_with("title_screen.tscn"), "Back/Escape on the world selection returns to the title")
	change_scene_to_file(CHARACTER_SELECT_SCENE)
	await frames(4)
	var select := current_scene
	var first: Button = select.cards[0]
	# The compact loadout entry replaces the inline Ultimate row. Opening
	# its modal and trapping/restoring focus are covered by loadout_mastery_modal.
	var option: Node = select.loadout_button
	var below: Node = option if int(select.cards_grid.columns) > 1 else select.cards[1]
	check(first.get_node(first.focus_neighbor_bottom) == below, "card focus follows the grid down to the loadout row")
	check(option.get_node(option.focus_neighbor_bottom) == select.play_button, "the loadout row leads down to Play")
	check(select.play_button.get_node(select.play_button.focus_neighbor_left) == select.back_button, "Play <-> Back")
	session.selected_character = 0
	await tap_pad(PAD, JOY_BUTTON_START)
	await frames(4)
	check(current_scene.scene_file_path.ends_with("arena.tscn"), "Start plays from character select")
	await to_keyboard_mode()


# ====================================================== gameplay (arena) ==

func _new_arena(character: int) -> Node:
	session.selected_character = character
	session.selected_mode = 0
	paused = false
	change_scene_to_file(ARENA_SCENE)
	await frames(4)
	var arena := current_scene
	arena.director.spawning_enabled = false
	return arena


func _test_controller_gameplay() -> void:
	var arena: Node = await _new_arena(0)
	var player: Node = arena.player
	gi.call("reset_settings")
	await to_keyboard_mode()
	# No mouse aim for longer than GameInput.MIXED_AIM_GRACE_MSEC (1.5 s).
	await seconds(1.6)
	await tap_pad(PAD, JOY_BUTTON_X)
	check(bool(gi.call("is_stick_aim")), "controller mode aims with the stick by default")
	var camera: Camera3D = arena.camera
	var right := camera.global_basis.x
	right.y = 0.0
	right = right.normalized()
	pad_axis(PAD, JOY_AXIS_RIGHT_X, 1.0)
	await physics(3)
	var aim: Vector3 = player.current_aim_direction
	check(aim.distance_to(right) < 0.05, "right stick -> camera-right on the XZ plane")
	check(arena.bullets.get_child_count() == 0, "holding the aim stick does not fire")
	pad_axis(PAD, JOY_AXIS_RIGHT_X, 0.0)
	await physics(3)
	var resting: Vector3 = player.current_aim_direction
	check(resting.distance_to(right) < 0.05, "aim retained when the stick rests")
	pad_axis(PAD, JOY_AXIS_RIGHT_Y, -1.0)
	await physics(3)
	var up := camera.global_basis.y
	up.y = 0.0
	var upward: Vector3 = player.current_aim_direction
	check(upward.distance_to(up.normalized()) < 0.05, "stick up -> away from the camera")
	check(player.aim_indicator.visible, "stick aim arrow visible")
	pad_axis(PAD, JOY_AXIS_RIGHT_Y, 0.0)
	pad_axis(PAD, JOY_AXIS_TRIGGER_RIGHT, 1.0)
	await physics(4)
	check(arena.bullets.get_child_count() > 0, "right trigger attacks")
	pad_axis(PAD, JOY_AXIS_TRIGGER_RIGHT, 0.0)
	await physics(2)
	# Held attack across a pause must not fire after Continue.
	for bullet in arena.bullets.get_children():
		bullet.queue_free()
	await frames(2)
	pad_axis(PAD, JOY_AXIS_TRIGGER_RIGHT, 1.0)
	await physics(2)
	arena.toggle_pause()
	check(int(arena.flow_state) == FLOW_PAUSED, "paused")
	arena.toggle_pause()
	for bullet in arena.bullets.get_children():
		bullet.queue_free()
	# Wait beyond the actual weapon cooldown: suppression must hold even
	# after the slower pistol is ready to attack again.
	await physics(ceili(float(player.get_attack_interval()) * float(Engine.physics_ticks_per_second)) + 2)
	check(arena.bullets.get_child_count() == 0, "attack held through a menu stays suppressed after Continue")
	pad_axis(PAD, JOY_AXIS_TRIGGER_RIGHT, 0.0)
	await frames(2)
	pad_axis(PAD, JOY_AXIS_TRIGGER_RIGHT, 1.0)
	await physics(4)
	check(arena.bullets.get_child_count() > 0, "a new trigger pull fires again")
	pad_axis(PAD, JOY_AXIS_TRIGGER_RIGHT, 0.0)
	# Gunslinger default presentation: the capsule body with a separate animated
	# pistol (uses_scene_sprite off); Jean-Luc's sprite node and frames are kept.
	var sprite := player.get_node("AnimatedSprite3D") as AnimatedSprite3D
	var box := player.weapon_mesh.get_node_or_null("Box") as Node3D
	check(not sprite.visible and player.body_sprite == null and player.body_mesh.visible and player.visual_binding == null
		and not player.character.uses_scene_sprite and box != null and not box.is_visible_in_tree()
		and player.weapon_mesh.visible and player.weapon_look_view != null and player.weapon_look_view.is_visible_in_tree(),
		"Gunslinger default: capsule body, scene sprite hidden, code-built box hidden, animated pistol look shown")
	check(sprite.sprite_frames != null and sprite.sprite_frames.has_animation(&"walk_right"),
		"Gunslinger: Jean-Luc's original sprite frames are retained on the scene sprite")
	# LEGACY ART: Jean-Luc's sprite through an explicit, scoped opt-in
	# (uses_scene_sprite set before the Player's _ready, restored right after).
	var legacy_stage := Node3D.new()
	root.add_child(legacy_stage)
	var gun_definition: CharacterDefinition = player.character
	var saved_scene_sprite := gun_definition.uses_scene_sprite
	gun_definition.uses_scene_sprite = true
	var legacy: Node = (load("res://scenes/player/player.tscn") as PackedScene).instantiate()
	legacy_stage.add_child(legacy)
	gun_definition.uses_scene_sprite = saved_scene_sprite
	legacy.set_physics_process(false)
	var legacy_sprite := legacy.get_node("AnimatedSprite3D") as AnimatedSprite3D
	var legacy_box := legacy.weapon_mesh.get_node_or_null("Box") as Node3D
	check(legacy_sprite.visible and legacy.body_sprite == legacy_sprite and legacy_box != null
		and not legacy_box.is_visible_in_tree() and legacy.weapon_look_view != null
		and legacy.weapon_look_view.is_visible_in_tree() and not legacy.body_mesh.visible
		and not gun_definition.uses_scene_sprite,
		"Gunslinger opt-in keeps sprite art (code-built box hidden, animated pistol look shown); the opt-in is restored")
	# No frame ran in between: the extra Player never took a physics/process step.
	root.remove_child(legacy_stage)
	legacy_stage.queue_free()
	mouse_motion(120.0)
	await physics(2)
	if gi.call("is_stick_aim"):
		print("AIM DIAGNOSTIC stick=", gi.get_aim_vector(), " mouse_accum=", gi._mouse_accum,
			" since_mouse=", Time.get_ticks_msec() - int(gi._last_mouse_aim_msec))
	check(not gi.call("is_stick_aim"), "mouse movement returns to mouse aim")
	# Mixed use: a trigger press right after mouse aim keeps mouse aim.
	await to_keyboard_mode()
	mouse_motion(60.0)
	await frames(1)
	await tap_pad(PAD, JOY_BUTTON_X)
	check(int(gi.device_mode) == MODE_CONTROLLER and not gi.call("is_stick_aim"), "recent mouse aim survives a controller press (trackpad + trigger)")
	await to_keyboard_mode()


func _test_disconnect_flows() -> void:
	var arena: Node = await _new_arena(0)
	await tap_pad(PAD, JOY_BUTTON_X)
	gi.call("notify_joy_connection", PAD, false)
	await frames(2)
	check(int(arena.flow_state) == FLOW_PAUSED and paused, "losing the active pad pauses the run")
	check(arena.pause_menu.notice_label.visible, "pause menu explains the disconnect")
	var elapsed: float = arena.elapsed_time
	gi.call("notify_joy_connection", PAD, true)
	await frames(4)
	check(int(arena.flow_state) == FLOW_PAUSED and is_equal_approx(arena.elapsed_time, elapsed), "reconnect does not resume by itself")
	arena.toggle_pause()
	check(int(arena.flow_state) == FLOW_PLAYING, "explicit Continue resumes")
	# Behind a modal: no overwrite, pause when play would resume.
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(3)
	check(int(arena.flow_state) == FLOW_UPGRADE, "upgrade modal open")
	gi.call("notify_joy_connection", PAD, false)
	await frames(2)
	check(int(arena.flow_state) == FLOW_UPGRADE, "disconnect never replaces the upgrade modal")
	await seconds(0.4)
	var pauses: int = arena.controller_pauses
	arena.level_ups.choose(arena.level_ups.current_offer[0])
	await frames(2)
	check(int(arena.flow_state) == FLOW_PAUSED and int(arena.controller_pauses) == pauses + 1, "run pauses instead of resuming without a controller")
	await tap_key(KEY_F9)
	arena.toggle_pause()
	await frames(2)
	check(int(arena.flow_state) == FLOW_PLAYING, "keyboard resumes (no softlock, no re-pause)")
	await tap_pad(PAD, JOY_BUTTON_X)
	arena.finish_run(false)
	await frames(3)
	gi.call("notify_joy_connection", PAD, false)
	await frames(2)
	check(int(arena.flow_state) == FLOW_RESULT and arena.game_over.visible, "results are never overwritten by a disconnect pause")
	gi.call("notify_joy_connection", PAD, true)
	await to_keyboard_mode()


func _test_menus_live_language() -> void:
	var arena: Node = await _new_arena(1)
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(3)
	var menu: Control = arena.upgrade_menu
	var offer: Array = menu.offer_ids.duplicate()
	var presents: int = menu.present_count
	# Upgrade readability patch: cards are ChoiceCards whose visible text
	# lives in child labels; get_display_text() returns all of it (the old
	# Button.text is intentionally empty). Same language/no-reroll checks.
	var card_text: String = menu.choices[0].get_display_text()
	check(not card_text.is_empty() and menu.choices[0].text.is_empty(), "upgrade card text lives in the card's labels")
	gl.call("set_locale_now", "en_XA")
	await frames(2)
	check(menu.choices[0].get_display_text() != card_text and menu.choices[0].get_display_text().contains("["),
		"upgrade card re-rendered in the new language")
	check(menu.offer_ids == offer and menu.present_count == presents, "language change neither rerolls nor re-presents the offer")
	check(menu.prompt_bar.get_verb_labels()[0].begins_with("["), "prompt verbs refresh live")
	gl.call("set_locale_now", "en")
	await frames(2)
	check(menu.choices[0].get_display_text() == card_text, "switching back restores identical English text")
	# Held confirm on opening: no accidental choice.
	Input.action_press(&"ui_accept")
	menu.present(arena.player, arena.level_ups.current_offer, 2, 0)
	await seconds(0.4)
	menu._choose(0)
	check(int(arena.flow_state) == FLOW_UPGRADE and int(menu.rejected_unarmed) >= 1, "held confirm cannot pick a card")
	Input.action_release(&"ui_accept")
	await frames(2)
	menu._choose(0)
	await frames(2)
	check(int(arena.flow_state) == FLOW_PLAYING, "released confirm picks normally")
	# Oasis menu: stored descriptors re-render without reroll.
	var model := OasisRewardModel.new(null, 77)
	var token := model.create_offer(arena.run_state, arena.oasis.blessings, {"interval": 0.65, "interval_floor": 0.35, "walk_speed": 8.0})
	var oasis: Control = arena.oasis_menu
	oasis.present(model.options, token)
	var oasis_text: String = oasis.choices[2].get_display_text()
	var refreshes: int = oasis.refresh_count
	gl.call("set_locale_now", "en_XA")
	await frames(2)
	check(oasis.choices[2].get_display_text() != oasis_text and int(oasis.refresh_count) == refreshes + 1, "oasis gift re-rendered")
	check(int(oasis.offer_token) == token and model.token == token and int(model.offers_created) == 1, "same frozen oasis offer (no reroll)")
	gl.call("set_locale_now", "en")
	await frames(1)
	check(oasis.choices[2].get_display_text() == oasis_text, "oasis English text restored")
	oasis.hide()
	# Toast and result screen.
	arena.hud.show_toast(LocText.msg("Supplies found: +{xp} XP", {"xp": 5}))
	check(arena.hud.get_toast_text() == "Supplies found: +5 XP", "toast renders")
	gl.call("set_locale_now", "en_XA")
	await frames(1)
	check(arena.hud.get_toast_text() != "Supplies found: +5 XP" and arena.hud.get_toast_text().contains("5"), "toast re-rendered with its value")
	gl.call("set_locale_now", "en")
	arena.finish_run(true)
	await frames(3)
	var message: String = arena.game_over.message.text
	gl.call("set_locale_now", "en_XA")
	await frames(1)
	check(arena.game_over.message.text != message, "result text refreshes live")
	gl.call("set_locale_now", "en")
	await frames(1)


func _test_scythe() -> void:
	var arena: Node = await _new_arena(1)
	var player: Node = arena.player
	var weapon: WeaponDefinition = player.weapon
	check(String(player.character.id) == "desert_reaper" and weapon.resource_path.ends_with("saber.tres"), "stable ID and resource path kept")
	check(weapon.display_name == "character.scythe" and String(catalog.get(SEP + weapon.display_name, "")) == "Scythe"
		and weapon.attack_sound == &"scythe_swing", "Scythe name and sound")
	check(weapon.model_kind == WeaponDefinition.ModelKind.SCYTHE, "scythe model selected by data")
	var stats: WeaponStats = player.get_stats()
	# x100 enemy-health unit contract (docs/ARCHITECTURE.md, "Enemy health unit x100"): scythe damage is
	# x100 at the source (saber.tres 2.0 -> 200.0); reach, arc and interval unchanged.
	check(is_equal_approx(stats.melee_reach, 3.0) and is_equal_approx(stats.arc_degrees, 120.0) \
		and is_equal_approx(stats.interval, 0.65) and is_equal_approx(stats.damage, 200.0), "documented scythe tuning")
	check(player.weapon_mesh.visible and player.weapon_mesh.get_node_or_null("Scythe/Head/Blade") != null
		and player.weapon_look_view != null and player.weapon_look_view.is_visible_in_tree()
		and not player.character.hide_weapon_with_sprite,
		"scythe visible (never hidden with sprite art; the animated scythe look is shown)")
	var reaper_binding: Object = player.visual_binding
	check(not (player.get_node("AnimatedSprite3D") as AnimatedSprite3D).visible and not player.body_mesh.visible
		and player.body_sprite == null and player.character.uses_custom_visual() and reaper_binding != null
		and bool(reaper_binding.call(&"is_bound")) and reaper_binding.get("model") != null
		and is_instance_valid(reaper_binding.get("model")),
		"Reaper shows its own rig visual (capsule and scene sprite hidden)")
	# The scythe follows the rigged hand (presentation only; the swing and hit
	# tests below keep their actor-space origins).
	var hand_anchor: Node3D = reaper_binding.call(&"anchor_node", &"weapon") if reaper_binding != null else null
	var hand_grip: Variant = hand_anchor.call(&"weapon_grip_world") \
		if hand_anchor != null and hand_anchor.has_method(&"weapon_grip_world") else null
	check(hand_grip is Vector3 and (player.weapon_mesh as Node3D).global_position.distance_to(hand_grip) < 0.08
		and is_equal_approx(player.weapon_pivot.position.y, 0.95),
		"Reaper scythe sits on the rigged hand's grip; the swing pivot stays at 0.95 m")
	var center: Vector3 = player.global_position
	var aim := Vector3.RIGHT
	var tank: EnemyDefinition = load("res://data/enemies/tank.tres")
	var cases := [[2.9, 0.0, true], [3.2, 0.0, false], [2.0, 55.0, true], [2.0, 65.0, false], [1.0, 180.0, false]]
	var actors := []
	for entry in cases:
		var where := center + aim.rotated(Vector3.UP, deg_to_rad(float(entry[1]))) * float(entry[0])
		where.y = center.y
		var enemy: Node3D = arena.director.spawn_definition(tank, {}, where)
		actors.append(enemy)
	var healths := []
	for enemy in actors:
		healths.append(float(enemy.health))
	var payload := AttackPayload.from_stats(player.get_stats())
	arena.combat.perform_melee(center + Vector3.UP * 0.9, aim, payload, false)
	for index in range(cases.size()):
		var hit: bool = float(actors[index].health) < float(healths[index])
		var geometry := MeleeArc.contains(center, aim, actors[index].global_position, 3.0, 120.0,
			float(actors[index].get_hit_radius_bonus()))
		check(hit == bool(cases[index][2]) and geometry == hit, "real scythe hit matches arc/reach case %s" % str(cases[index]))
	var slash: Node = arena.effects.get_child(arena.effects.get_child_count() - 1)
	check(is_equal_approx(float(slash.reach_drawn), 3.0) and is_equal_approx(float(slash.arc_drawn), 120.0), "drawn sector = hit sector")
	# Bleed on survivors (Bleeding Edge needs Sharpened Edge 1 first).
	check(bool(player.apply_upgrade(&"sharpened_edge")), "Sharpened Edge applies")
	check(bool(player.apply_upgrade(&"bleeding_edge")), "Bleeding Edge still applies")
	payload = AttackPayload.from_stats(player.get_stats())
	arena.combat.perform_melee(center + Vector3.UP * 0.9, aim, payload, false)
	check((actors[0].bleed_stacks as Array).size() > 0, "surviving target bleeds")
	# Swing animation sweeps the real arc.
	player.shot_cooldown = 0.0
	var swings_before := int(ga.sfx_counts.get(&"scythe_swing", 0))
	player._perform_attack(aim)
	check(is_equal_approx(player.weapon_mesh.rotation.y, deg_to_rad(60.0)), "swing starts at +arc/2")
	check(int(ga.sfx_counts.get(&"scythe_swing", 0)) == swings_before + 1, "one scythe sound per swing")
	# Upgrade caps keep every Long Reach / Wide Sweep rank effective.
	var upgrades := UpgradeState.new(player.character)
	for rank in range(5):
		check(upgrades.apply(&"long_reach"), "Long Reach rank %d effective" % (rank + 1))
	check(is_equal_approx(upgrades.stats.melee_reach, 4.5) and upgrades.stats.melee_reach <= weapon.max_melee_reach, "Long Reach 5 = 4.5 m within cap")
	for rank in range(3):
		check(upgrades.apply(&"wide_sweep"), "Wide Sweep rank %d effective" % (rank + 1))
	check(is_equal_approx(upgrades.stats.arc_degrees, 195.0), "Wide Sweep 3 = 195 degrees")
	check(upgrades.is_eligible(&"whirlwind") or upgrades.get_rank(&"whirlwind") > 0, "Whirlwind still offered")
	# Sand Step via the real dash action.
	check(bool(player.apply_upgrade(&"sand_step")), "Sand Step applies")
	# Press INSIDE a physics step so "just pressed" belongs to that step.
	await physics_frame
	Input.action_press(&"dash")
	await physics_frame
	await physics_frame
	Input.action_release(&"dash")
	check(int(player.dash_count) == 1, "dash action triggers Sand Step")
	# Boss hit radii (surface reach) are unchanged.
	for path in ["res://data/enemies/dune_abomination.tres", "res://data/enemies/thirsting_saint.tres"]:
		var definition: EnemyDefinition = load(path)
		var bonus := maxf(0.0, definition.radius - 0.45)
		check(bonus > 0.2, "%s has a surface bonus" % path.get_file())
		check(MeleeArc.contains(center, aim, center + aim * (3.0 + bonus - 0.02), 3.0, 120.0, bonus) \
			and not MeleeArc.contains(center, aim, center + aim * (3.0 + bonus + 0.02), 3.0, 120.0, bonus), "%s reach ends at its surface" % path.get_file())
	var boss_scene: PackedScene = load("res://scenes/enemies/dune_abomination.tscn")
	var boss: Node = boss_scene.instantiate()
	boss.definition = load("res://data/enemies/dune_abomination.tres")
	check(is_equal_approx(float(boss.get_hit_radius_bonus()), maxf(0.0, float(boss.definition.radius) - 0.45)), "boss hook unchanged")
	boss.free()
	# Three distinct characters.
	var styles := {}
	for index in range(3):
		var definition: CharacterDefinition = load("res://scripts/characters/character_catalog.gd").get_definition(index)
		styles[String(definition.weapon.display_name)] = [definition.weapon.attack_style, definition.weapon.base_interval]
	check(styles.size() == 3 and styles.has("character.scythe") and LocText.source("character.scythe") == "Scythe",
		"three distinct weapons")


func _test_interact_and_discovery() -> void:
	var arena: Node = await _new_arena(0)
	arena.run_state.insight.set_rank(2)
	# Insight quest: the first interactable station is the first Lost Trace
	# (placed by the field's bounded per-frame search on PLAYING frames).
	await frames(10)
	# Drive the regular 120-240 s window to a real placement on shipped timing.
	for step in range(15000):
		if arena.run_state.insight.quest.has_placement(&"trace_1"):
			break
		arena.discovery.advance(1.0 / 60.0)
	arena.discovery.field.ensure_sites()
	var point: Variant = arena.discovery.field.get_point(&"trace_1")
	if not (point is Vector3):
		check(false,"Lost Trace placement is required for this independent test")
		return
	arena.player.global_position = (point as Vector3) + Vector3(0, 0, 1.2)
	await physics(2)
	key_event(KEY_E, true)
	await frames(3)
	check(int(arena.flow_state) == FLOW_DISCOVERY, "interact action (E) opens the site")
	await seconds(0.45)
	await tap_key(KEY_ESCAPE)
	check(int(arena.flow_state) == FLOW_DISCOVERY, "held interact blocks Back until released")
	key_event(KEY_E, false)
	await frames(2)
	await tap_key(KEY_ESCAPE)
	await frames(2)
	check(int(arena.flow_state) == FLOW_PLAYING, "Back = Leave closes the discovery")
	await tap_key(KEY_E)
	await frames(2)
	check(int(arena.flow_state) == FLOW_DISCOVERY, "interact reopens (Leave consumed nothing)")


func _test_layout_budget() -> void:
	# Pseudo locale (+35 %) must still fit the smallest 16:9 virtual canvas
	# (1280x720). A 640x480 window maps to a 1280x960 canvas with this
	# project's canvas_items/expand stretch, so 1280x720 is the tighter case.
	gl.call("set_locale_now", "en_XA")
	var original_window: Vector2i = root.size
	var arena: Node = await _new_arena(1)
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(4)
	var limit := Vector2(1280, 720)
	var upgrade_panel: Control = arena.upgrade_menu.get_node("CenterContainer/PanelContainer")
	_check_fits(upgrade_panel, limit, "upgrade menu")
	# Upgrade readability patch: the oasis and mutation cards now sit in a
	# bounded scroll column, so the panel is reached through get_panel()
	# (the old fixed parent chain would stop at the column).
	# These two menus are still HIDDEN and never opened here. Containers do
	# not sort hidden children, so this measures the initial layout: the
	# shared ChoiceModalLayout primes its wrap widths (ChoiceCard
	# set_content_width / prime_wrap_width), and the hidden minimum must stay
	# bounded too (it once ran away to 3987 / 1917 px: one character per
	# line at width 0). The REAL populated visible menus are measured below.
	_check_fits(arena.mutation.menu.get_panel(), limit, "mutation menu (hidden, never opened)")
	_check_fits(arena.oasis_menu.get_panel(), limit, "oasis menu (hidden, never opened)")
	var pause_panel: Control = arena.pause_menu.get_node("Center/Panel")
	_check_fits(pause_panel, limit, "pause menu")
	var options: Control = arena.pause_menu.options
	_check_fits(options.get_node("Center/Panel"), limit, "options")
	var controls: Control = options.controls_menu
	_check_fits(controls.scroll.get_parent().get_parent().get_parent(), limit, "controls")
	# Settled, visible, populated readable menus (pseudo locale): the open
	# level-up modal of this arena, then a real mutation choice and a real
	# oasis gift in their own arenas.
	await _check_stable_choice_layout(arena.upgrade_menu, "upgrade menu", -1)
	var mutation_arena: Node = await _new_choice_arena(1)
	var mutation_open := await _open_mutation_modal(mutation_arena)
	check(mutation_open, "pseudo locale: the real mutation modal opens")
	if mutation_open:
		await _check_stable_choice_layout(mutation_arena.mutation.menu, "mutation menu", 4)
	var oasis_arena: Node = await _new_choice_arena(0)
	var oasis_open := await _open_oasis_modal(oasis_arena)
	check(oasis_open, "pseudo locale: the real oasis modal opens")
	if oasis_open:
		await _check_stable_choice_layout(oasis_arena.oasis_menu, "oasis menu", oasis_arena.oasis.rewards.option_ids().size())
	_set_window(original_window)
	paused = false
	gl.call("set_locale_now", "en")
	await frames(1)


func _check_fits(panel: Control, limit: Vector2, label: String) -> void:
	var minimum := panel.get_combined_minimum_size()
	check(minimum.x <= limit.x and minimum.y <= limit.y, "%s fits 1280x720 in pseudo locale (%s)" % [label, minimum])


# ------------------------------------------------- stable readable layouts --
# A readable choice modal (ChoiceModalLayout) is measured only once it is
# VISIBLE, POPULATED and SETTLED: its panel minimum size must be identical on
# SETTLE_STABLE_FRAMES consecutive frames within SETTLE_MAX_FRAMES. Then, at
# 1280x720 and 640x480 (a 1280x960 canvas): the panel minimum fits 1280x720
# (and the canvas), panel/header/footer are on screen, the card column is
# bounded, every visible card keeps every row of its view (no dropped text)
# at full wrapped height inside the card, and every enabled card scrolls
# fully into view when focused. Repeated redraws (language round trips) and
# repeated resizes must reproduce the exact same minimum size and line
# counts (stable wrapping, no minimum-size runaway).

const SETTLE_STABLE_FRAMES := 3
const SETTLE_MAX_FRAMES := 30
const STABLE_SIZES := [Vector2i(1280, 720), Vector2i(640, 480)]
const FLOW_OASIS := 5
const FLOW_MUTATION := 7


func _set_window(size: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(size)
	root.size = size


func _new_choice_arena(character: int) -> Node:
	# A paused, fixed-seed arena (no spawns) for opening a modal through the
	# real controllers.
	paused = false
	session.selected_character = character
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 4343)
	change_scene_to_node(arena)
	await frames(4)
	paused = true
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	root.gui_release_focus()
	return arena


func _open_mutation_modal(arena: Node) -> bool:
	var state: RunState = arena.run_state
	state.immunity_remaining = 0.0
	if state.register_hit() != RunState.HIT_INFECTED:
		return false
	state.immunity_remaining = 9999.0
	state.collect_cure()
	arena.notify_infection_cleared()
	await frames(4)
	return int(arena.flow_state) == FLOW_MUTATION and bool(arena.mutation.menu.visible)


func _open_oasis_modal(arena: Node) -> bool:
	if int(arena.flow_state) != FLOW_PLAYING:
		return false
	if not is_instance_valid(arena.oases.site) and not bool(arena.oases.debug_spawn_now()):
		return false
	arena.player.global_position = arena.oases.site.global_position + Vector3(0.6, 0.0, 0.0)
	arena.oasis.advance_channel(2.0)
	await frames(4)
	return int(arena.flow_state) == FLOW_OASIS and bool(arena.oasis_menu.visible)


func _settle(menu: Control) -> Dictionary:
	var panel: Control = menu.get_panel()
	var last := Vector2(-1.0, -1.0)
	var stable := 0
	var waited := 0
	while waited < SETTLE_MAX_FRAMES:
		await process_frame
		waited += 1
		var now := panel.get_combined_minimum_size()
		stable = stable + 1 if now.is_equal_approx(last) else 0
		last = now
		if stable >= SETTLE_STABLE_FRAMES:
			return {"settled": true, "frames": waited, "minimum": now}
	return {"settled": false, "frames": waited, "minimum": last}


func _choice_cards(menu: Control) -> Array[ChoiceCard]:
	var result: Array[ChoiceCard] = []
	for card: Variant in menu.choices:
		if card is ChoiceCard and (card as ChoiceCard).visible:
			result.append(card as ChoiceCard)
	return result


func _layout_snapshot(menu: Control) -> Dictionary:
	# Minimum size, bounded column height and per-label wrapped line counts.
	var layout: ChoiceModalLayout = menu.layout
	var lines: Array = [layout.info_label.get_line_count(), layout.context_label.get_line_count()]
	for card in _choice_cards(menu):
		for label: Label in card.get_text_controls():
			lines.append(label.get_line_count())
	return {"minimum": menu.get_panel().get_combined_minimum_size(), "scroll": layout.scroll.custom_minimum_size,
		"lines": lines}


func _same_layout(a: Dictionary, b: Dictionary) -> bool:
	return (a["minimum"] as Vector2).is_equal_approx(b["minimum"]) and (a["scroll"] as Vector2).is_equal_approx(b["scroll"]) \
		and a["lines"] == b["lines"]


func _check_visible_choice_layout(menu: Control, tag: String, expected_cards: int) -> void:
	var layout: ChoiceModalLayout = menu.layout
	var canvas_size: Vector2 = menu.get_viewport_rect().size
	var canvas := Rect2(Vector2.ZERO, canvas_size).grow(1.0)
	var panel: Control = menu.get_panel()
	var minimum := panel.get_combined_minimum_size()
	# The 1280x720 pseudo-locale limit of this suite holds at EVERY window
	# size (a 640x480 window has a taller 1280x960 canvas; the panel is
	# capped at the 720 px reference height and scrolls instead).
	var limit := Vector2(minf(canvas_size.x, 1280.0), minf(canvas_size.y, 720.0))
	check(menu.visible and minimum.x <= limit.x and minimum.y <= limit.y,
		"%s: the visible populated panel minimum fits 1280x720 and the canvas (%s in %s)" % [tag, minimum, limit])
	check(canvas.encloses(panel.get_global_rect()) and canvas.encloses(layout.header.get_global_rect())
		and canvas.encloses(layout.footer.get_global_rect()), "%s: panel, header and prompt footer on screen" % tag)
	check(layout.scroll.size.y <= canvas_size.y and layout.scroll.custom_minimum_size.y <= canvas_size.y
		and canvas.encloses(layout.scroll.get_global_rect()), "%s: the card column is bounded (%.0f px)" % [tag, layout.scroll.size.y])
	var cards := _choice_cards(menu)
	if expected_cards > 0:
		check(cards.size() == expected_cards, "%s: %d visible cards (%d)" % [tag, expected_cards, cards.size()])
	else:
		check(cards.size() >= 1, "%s: at least one visible card (%d)" % [tag, cards.size()])
	var complete := true
	var full_height := true
	for card in cards:
		var rows: Array = card.view.get("rows", [])
		var labels := card.get_row_labels()
		if labels.size() != rows.size() or card.title_label.text.is_empty():
			complete = false
		for index in range(mini(labels.size(), rows.size())):
			if labels[index].text != String((rows[index] as Dictionary).get("text", "")) or labels[index].text.is_empty():
				complete = false
		var card_rect := card.get_global_rect().grow(1.0)
		for label: Label in card.get_text_controls():
			var rect := label.get_global_rect()
			if not card_rect.encloses(rect) or rect.size.y + 1.0 < label.get_combined_minimum_size().y:
				full_height = false
				print("  %s clipped: %s %s in %s" % [tag, label.text, rect, card_rect])
	check(complete, "%s: every card shows its title and every row of its view (no dropped text)" % tag)
	check(full_height, "%s: every card line keeps its full wrapped height inside its card" % tag)


func _check_cards_reachable(menu: Control, tag: String) -> void:
	var layout: ChoiceModalLayout = menu.layout
	var reachable := true
	var focused := 0
	for card in _choice_cards(menu):
		if card.disabled:
			continue
		card.grab_focus()
		await frames(3)
		focused += 1
		if not layout.scroll.get_global_rect().grow(1.0).encloses(card.get_global_rect()) or not card.has_focus():
			reachable = false
			print("  %s unreachable: %s %s in %s" % [tag, card.name, card.get_global_rect(), layout.scroll.get_global_rect()])
	check(reachable and focused >= 1, "%s: every enabled card (%d) scrolls fully into view when focused" % [tag, focused])


func _check_stable_choice_layout(menu: Control, label: String, expected_cards: int) -> void:
	var baselines := {}
	for size: Vector2i in STABLE_SIZES:
		_set_window(size)
		var settled: Dictionary = await _settle(menu)
		var tag := "%s pseudo %dx%d" % [label, size.x, size.y]
		check(bool(settled["settled"]), "%s: the layout settles (minimum %s after %d frames)"
			% [tag, settled["minimum"], int(settled["frames"])])
		_check_visible_choice_layout(menu, tag, expected_cards)
		await _check_cards_reachable(menu, tag)
		baselines[size] = _layout_snapshot(menu)
	# Repeated redraw: language round trips re-render the same choices.
	for size: Vector2i in STABLE_SIZES:
		_set_window(size)
		await _settle(menu)
		var redraw_stable := true
		for round_index in range(3):
			gl.call("set_locale_now", "en")
			await frames(2)
			gl.call("set_locale_now", "en_XA")
			await _settle(menu)
			if not _same_layout(_layout_snapshot(menu), baselines[size]):
				redraw_stable = false
				print("  %s redraw %d: %s vs %s" % [label, round_index, _layout_snapshot(menu), baselines[size]])
		check(redraw_stable, "%s pseudo %dx%d: repeated redraws keep the same size and wrapping" % [label, size.x, size.y])
	# Repeated resize between the two windows.
	var resize_stable := true
	for round_index in range(3):
		for size: Vector2i in STABLE_SIZES:
			_set_window(size)
			await _settle(menu)
			if not _same_layout(_layout_snapshot(menu), baselines[size]):
				resize_stable = false
				print("  %s resize %d %s: %s vs %s" % [label, round_index, size, _layout_snapshot(menu), baselines[size]])
	check(resize_stable, "%s pseudo: repeated 1280x720 / 640x480 resizes reproduce the same layout (no runaway)" % label)
	_check_visible_choice_layout(menu, "%s pseudo after resizes" % label, expected_cards)
