extends SceneTree

# ---------------------------------------------------------------------------
# TEXT CATALOG: permanent, independent guard for the neutral-key text catalogs
# (localization/en.po, de.po, pl.po) and against literal English in player-
# visible UI. Versioned test suite, never installed or exported with the game.
#
# Run (native console build, from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/validation/text_catalog.gd
# Prints "SECTION <name> checks=N" lines, then
# "TEXT CATALOG checks=N failures=M"; exits 1 on any failure.
#
# INDEPENDENCE. The PO files are parsed HERE by a strict reader of their own.
# Translation.get_message_list() is never used to enumerate keys: LocText
# installs in-memory legacy English aliases on every loaded catalog (see
# scripts/localization/source_catalog.gd), so that list mixes keys and
# aliases. Every oracle comes from the parsed files (or from fixed test
# inputs); this file holds no translation table.
#
# SECTIONS
#   catalog    syntax, header, neutral keys, contexts, key parity, non-empty
#              messages, named {placeholder} and printf (%s %d %.2f %%)
#              parity, raw keys used as translations, minimum key coverage,
#              Debug Arena terminology against the main catalogs, the
#              language registry
#   controls   positive and negative controls of every detector below
#   resolve    English key resolution (LocText.source / is_key)
#   scan       literal English or unknown keys in UI calls of production
#              scripts (res://scripts, Debug Arena included), in scene texts
#              (res://scenes) and in data text fields (res://data)
#   live       per locale EN -> DE -> PL after a live language change: every
#              native key at runtime, LocText formatting (named placeholders,
#              decimal comma, grouping), input prompt names, character /
#              weapon / Ultimate / achievement / world texts, the Debug Arena
#              option texts with their % placeholders, and the real title
#              screen and Options menu as shown on screen
#   isolation  no settings written, language choice restored
#
# NOT TRANSLATED BY DESIGN (never flagged): technical ids, StringName /
# NodePath literals, Node names, logs (push_warning/push_error/print),
# configuration errors, SDK names, chord names, separators, symbols and
# developer diagnostics. The scan only judges literals that reach a UI call.
#
# ISOLATION. GameInput, GameLocale, GameAudio and GameProgress leases are held
# for the whole run, so no preference or profile is written; the real input,
# locale and audio settings files are compared by SHA-256 before and after.
# Autoloads are fetched from /root at runtime and scene-dependent scripts are
# loaded at runtime, never preloaded.
# ---------------------------------------------------------------------------

const LOCALES: PackedStringArray = ["en", "de", "pl"]
const CATALOG_DIR := "res://localization"
const LANGUAGE_REGISTRY := "res://localization/languages.json"
const SCRIPT_ROOT := "res://scripts"
const DEBUG_SCRIPT_ROOT := "res://scripts/debug/"
const RESOURCE_ROOTS: PackedStringArray = ["res://scenes", "res://data"]
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const DEBUG_OPTIONS_SCRIPT := "res://scripts/debug/debug_fixture_options.gd"
const PROMPT_CATALOG_SCRIPT := "res://scripts/input/prompt_catalog.gd"
const CHARACTER_CATALOG_SCRIPT := "res://scripts/characters/character_catalog.gd"
const ULTIMATE_CATALOG_SCRIPT := "res://scripts/ultimates/ultimate_catalog.gd"
const PROGRESSION_CATALOG := "res://data/progression/progression_catalog.tres"
const SETTINGS_FILES: PackedStringArray = ["user://locale_settings.cfg", "user://input_settings.cfg",
	"user://audio_settings.cfg"]
const CONTEXT_SEPARATOR := "\u0004"
const INPUT_CONTEXT := "input"
const NO_SUCH_KEY := "title.no_such_key_for_guard"

# Minimum current coverage. Floors: adding keys never fails, losing them does.
const MIN_KEYS := 1904
const MIN_CONTEXT_KEYS := 73
const MIN_KEYS_BY_PREFIX := {"debug.": 276, "input.": 62, "title.": 11, "prompt.": 14, "options.": 6,
	"pause.": 5, "character.": 18, "progress.": 43, "controls.": 68, "language.": 24}
const MIN_TRANSLATION_CALL_LITERALS := 1000
const MIN_RESOURCE_TEXT_FIELDS := 200

# Debug Arena entries that name the same thing as a main-catalog entry. When
# the English texts are identical, every translation must be identical too.
const TERM_PAIRS: Array = [
	["debug.ultimate.none", "skill.no_ultimate"],
	["debug.mode.endless", "title.endless"],
	["debug.mode.survive_5", "title.survive_5_min"],
	["debug.mode.survive_15", "pursuer.survive_15_min"],
	["debug.map.desert_dunes", "world.desert_dunes_2"],
	["debug.map.necropolis", "pursuer.necropolis"],
	["debug.site.cursed_sarcophagus", "gravekeeper.cursed_sarcophagus"],
	["debug.site.soul_altar", "gravekeeper.soul_altar"],
]

var checks := 0
var failures := 0
var _section := ""
var _section_start := 0

var catalogs := {} # locale -> parse_po() result
var en_contexts := {} # en msgid -> PackedStringArray of its msgctxt values
var en_texts := {} # English msgstr -> true
var locale_texts := {} # locale -> {msgstr: true}

var re_named: RegEx
var re_printf: RegEx
var re_cap_word: RegEx
var re_two_words: RegEx
var re_letters: RegEx
var re_key_shape: RegEx
var re_po_key: RegEx
var re_tr_call: RegEx
var re_debug_tr_call: RegEx
var re_debug_key_arg: RegEx
var re_display: RegEx
var re_dict_text: RegEx
var re_dict_name: RegEx
var re_else: RegEx
var re_plus_after: RegEx
var re_context_ident: RegEx
var re_resource_line: RegEx
var re_text_field: RegEx


# ------------------------------------------------------------------ runner --

func _initialize() -> void:
	run.call_deferred()


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func check_all(label: String, problems: PackedStringArray, limit: int = 15) -> void:
	# One check for a whole family; the first offenders are listed.
	check(problems.is_empty(), label if problems.is_empty() else "%s (%d problems)" % [label, problems.size()])
	for index in range(mini(limit, problems.size())):
		print("    ", problems[index])


func begin_section(section_name: String) -> void:
	_section = section_name
	_section_start = checks


func end_section() -> void:
	print("SECTION %s checks=%d" % [_section, checks - _section_start])


func frames(count: int = 4) -> void:
	for index in range(count):
		await process_frame


func run() -> void:
	compile_patterns()
	var gi: Node = root.get_node_or_null(^"GameInput")
	var gl: Node = root.get_node_or_null(^"GameLocale")
	var ga: Node = root.get_node_or_null(^"GameAudio")
	var gp: Node = root.get_node_or_null(^"GameProgress")
	check(gi != null and gl != null and ga != null and gp != null, "autoloads are present at runtime")
	if gi == null or gl == null or ga == null or gp == null:
		finish()
		return
	var hashes_before := settings_hashes()
	var choice_before := String(gl.choice)
	var locale_before := String(gl.current_locale)
	var saves_before := int(gl.save_count)
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()

	begin_section("catalog")
	var catalogs_ok := section_catalog()
	end_section()
	if catalogs_ok:
		begin_section("controls")
		section_controls()
		end_section()
		begin_section("resolve")
		section_resolve()
		end_section()
		begin_section("scan")
		section_scan()
		end_section()
		begin_section("live")
		await section_live(gl)
		end_section()

	begin_section("isolation")
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases -= 1
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3).timeout
	check(not bool(gl.has_debug_lease()), "the language lease is released")
	check(String(gl.choice) == choice_before, "the language choice is restored after the lease")
	check(String(gl.current_locale) == locale_before, "the applied locale is restored after the lease")
	check(int(gl.save_count) == saves_before, "no language preference was saved during the run")
	check(settings_hashes() == hashes_before, "real input, locale and audio settings files are unchanged (SHA-256)")
	end_section()
	finish()


func finish() -> void:
	print("TEXT CATALOG checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)


func settings_hashes() -> PackedStringArray:
	# "" for a missing file, so a newly created file is a difference too.
	var result := PackedStringArray()
	for path in SETTINGS_FILES:
		result.append(FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "")
	return result


func compile_patterns() -> void:
	# Named placeholders exactly as LocText reads them ({{ and }} are escapes).
	re_named = RegEx.create_from_string("\\{\\{|\\}\\}|\\{((?:input:)?[A-Za-z0-9_]{1,40})\\}")
	# printf conversions of the debug templates (no space flag: "50% speed"
	# is not a conversion).
	re_printf = RegEx.create_from_string("%(?:%|[-+0]*[0-9]*(?:\\.[0-9]+)?[scdoxXfv])")
	re_cap_word = RegEx.create_from_string("(?<![A-Za-z])[A-Z][a-z]{2,}")
	re_two_words = RegEx.create_from_string("[A-Za-z]{2,}[ \\t]+[A-Za-z]{2,}")
	re_letters = RegEx.create_from_string("[A-Za-z]{2,}")
	# A literal that LOOKS like a message key (dotted, last part has a letter).
	re_key_shape = RegEx.create_from_string("^[a-z][a-z0-9_]*(?:\\.[a-z0-9_]+)*\\.[a-z0-9_]*[a-z][a-z0-9_]*$")
	# The shape every catalog msgid must have.
	re_po_key = RegEx.create_from_string("^[a-z0-9_]+(?:\\.[a-z0-9_]+)+$")
	# Code BEFORE a literal that makes it the message argument of a call.
	re_tr_call = RegEx.create_from_string(
		"(?:\\bLocText\\.(?:translate|tr_format|msg|mark|split_inputs)|(?<!\\w)a?tr)\\s*\\(\\s*$")
	re_debug_tr_call = RegEx.create_from_string(
		"(?:\\bOptions\\.text|(?<![\\w.])text|(?<!\\w)(?:_ok|refuse))\\s*\\(\\s*$")
	re_debug_key_arg = RegEx.create_from_string(
		"(?<![\\w.])_(?:label|button|bind_text|tab)\\s*\\(\\s*[A-Za-z_][\\w.]*\\s*,\\s*$")
	# Code BEFORE a literal that writes it to a visible UI property or item.
	re_display = RegEx.create_from_string(
		"(?:\\.(?:text|tooltip_text|placeholder_text|dialog_text|title)\\s*\\+?="
		+ "|^\\s*(?:text|tooltip_text|placeholder_text)\\s*\\+?="
		+ "|\\b(?:set_text|add_item|add_check_item|add_radio_check_item|append_text|add_text|set_tooltip_text"
		+ "|add_tab|set_placeholder)\\s*\\("
		+ "|\\b(?:set_item_text|set_tab_title|set_item_tooltip|add_icon_item)\\s*\\([^,()]*,)\\s*$")
	re_dict_text = RegEx.create_from_string(
		"\"(?:label|title|description|text|display_name|hint|tooltip|flavor|message|notice|caption|summary)\"\\s*:\\s*$")
	re_dict_name = RegEx.create_from_string("\"name\"\\s*:\\s*$")
	re_else = RegEx.create_from_string("^\\s+if\\b.*\\belse\\s*$")
	re_plus_after = RegEx.create_from_string("^\\s*\\+")
	re_context_ident = RegEx.create_from_string("\\b[A-Z_]*CONTEXT\\b")
	re_resource_line = RegEx.create_from_string("^([A-Za-z0-9_/]+) = \"(.*)\"\\s*$")
	# Scene / data properties that are shown to the player.
	re_text_field = RegEx.create_from_string(
		"^(?:text|tooltip_text|placeholder_text|title|display_name|title_name|card_title|style_text|description"
		+ "|flavor|portal_label|arrival_banner|locked_hint|loading_message|reveal_notice"
		+ "|(?:human|mutated|leave)_[a-z_]+)$")


# -------------------------------------------------------------- PO reader --

static func entry_key(context: String, id: String) -> String:
	return id if context.is_empty() else context + CONTEXT_SEPARATOR + id


static func describe(context: String, id: String) -> String:
	return id if context.is_empty() else "[%s] %s" % [context, id]


func parse_po(text: String) -> Dictionary:
	# Strict reader for the subset this project uses: comments, msgctxt,
	# msgid, msgstr and continuation lines. Plural forms are rejected.
	var result := {"entries": {}, "order": PackedStringArray(), "errors": PackedStringArray(),
		"header": "", "has_header": false}
	var current := {}
	var field := ""
	var number := 0
	for raw_line in text.split("\n"):
		number += 1
		var line := String(raw_line).strip_edges()
		if line.is_empty():
			po_flush(result, current, number)
			current = {}
			field = ""
			continue
		if line.begins_with("#"):
			if current.has("msgstr"):
				po_flush(result, current, number)
				current = {}
				field = ""
			continue
		if line.begins_with("\""):
			var piece := po_string(line)
			if field.is_empty() or not bool(piece["ok"]):
				po_error(result, "line %d: stray or malformed string" % number)
				continue
			current[field] = String(current[field]) + String(piece["text"])
			continue
		var keyword := line.get_slice(" ", 0)
		if keyword == "msgctxt" or keyword == "msgid" or keyword == "msgstr":
			if keyword != "msgstr" and current.has("msgstr"):
				po_flush(result, current, number)
				current = {}
			if current.has(keyword) or (keyword == "msgctxt" and current.has("msgid")) \
					or (keyword == "msgstr" and not current.has("msgid")):
				po_error(result, "line %d: unexpected %s" % [number, keyword])
				field = ""
				continue
			var value := po_string(line.substr(keyword.length()).strip_edges())
			if not bool(value["ok"]):
				po_error(result, "line %d: malformed %s string" % [number, keyword])
				field = ""
				continue
			current[keyword] = String(value["text"])
			field = keyword
			continue
		po_error(result, "line %d: unsupported keyword '%s'" % [number, keyword])
		field = ""
	po_flush(result, current, number)
	return result


func po_error(result: Dictionary, message: String) -> void:
	var errors: PackedStringArray = result["errors"]
	errors.append(message)
	result["errors"] = errors


func po_flush(result: Dictionary, current: Dictionary, number: int) -> void:
	if current.is_empty():
		return
	if not current.has("msgid") or not current.has("msgstr"):
		po_error(result, "entry ending near line %d is incomplete" % number)
		return
	var context := String(current.get("msgctxt", ""))
	var id := String(current["msgid"])
	var translated := String(current["msgstr"])
	if id.is_empty() and context.is_empty():
		if bool(result["has_header"]):
			po_error(result, "duplicate header near line %d" % number)
		result["has_header"] = true
		result["header"] = translated
		return
	var key := entry_key(context, id)
	var entries: Dictionary = result["entries"]
	if entries.has(key):
		po_error(result, "duplicate entry %s near line %d" % [describe(context, id), number])
		return
	entries[key] = {"ctx": context, "id": id, "text": translated}
	var order: PackedStringArray = result["order"]
	order.append(key)
	result["order"] = order


func po_string(token: String) -> Dictionary:
	# One quoted PO string with the escapes \n \t \r \" \\ (anything else fails).
	if token.length() < 2 or not token.begins_with("\"") or not token.ends_with("\""):
		return {"ok": false, "text": ""}
	var inner := token.substr(1, token.length() - 2)
	if not inner.contains("\\") and not inner.contains("\""):
		return {"ok": true, "text": inner}
	var out := ""
	var index := 0
	while index < inner.length():
		var character := inner[index]
		if character == "\\":
			if index + 1 >= inner.length():
				return {"ok": false, "text": ""}
			var next := inner[index + 1]
			match next:
				"n":
					out += "\n"
				"t":
					out += "\t"
				"r":
					out += "\r"
				"\"":
					out += "\""
				"\\":
					out += "\\"
				_:
					return {"ok": false, "text": ""}
			index += 2
			continue
		if character == "\"":
			return {"ok": false, "text": ""}
		out += character
		index += 1
	return {"ok": true, "text": out}


# ------------------------------------------------------- text predicates --

func named_placeholders(text: String) -> PackedStringArray:
	var found := PackedStringArray()
	for match_result in re_named.search_all(text):
		var placeholder := match_result.get_string(1)
		if not placeholder.is_empty() and not found.has(placeholder):
			found.append(placeholder)
	found.sort()
	return found


func printf_tokens(text: String) -> PackedStringArray:
	# In order: printf arguments are positional.
	var found := PackedStringArray()
	for match_result in re_printf.search_all(text):
		found.append(match_result.get_string())
	return found


func is_printf_template(text: String) -> bool:
	for token in printf_tokens(text):
		if token != "%%":
			return true
	return false


func has_stray_percent(text: String) -> bool:
	return re_printf.sub(text, "", true).contains("%")


func printf_safe(template: String, argument_count: int) -> bool:
	# The template can be formatted with exactly this many arguments.
	var conversions := 0
	for token in printf_tokens(template):
		if token != "%%":
			conversions += 1
	return not has_stray_percent(template) and conversions == argument_count


func printf_sample(tokens: PackedStringArray) -> Array:
	var values: Array = []
	for token in tokens:
		if token == "%%":
			continue
		match token.right(1):
			"s":
				values.append("S")
			"c":
				values.append("C")
			"f":
				values.append(1.5)
			"v":
				values.append(Vector2(1, 2))
			_:
				values.append(7)
	return values


func english_like(text: String) -> bool:
	# Prose: a capitalised word of 3+ letters or two words. Keys, symbols,
	# separators, hardware letters ("RT", "L2") and single lower-case ids pass.
	var stripped := text.replace("\\n", " ").replace("\\t", " ")
	stripped = re_named.sub(stripped, " ", true)
	stripped = re_printf.sub(stripped, " ", true)
	return re_cap_word.search(stripped) != null or re_two_words.search(stripped) != null


func is_key_shaped(text: String) -> bool:
	return re_key_shape.search(text) != null


func has_context(id: String, context: String) -> bool:
	return en_contexts.has(id) and (en_contexts[id] as PackedStringArray).has(context)


func any_id_starts_with(prefix: String) -> bool:
	for id: String in en_contexts:
		if id.begins_with(prefix) and id != prefix:
			return true
	return false


func msg(locale: String, id: String, context: String = "") -> String:
	var parsed: Dictionary = catalogs.get(locale, {})
	var entries: Dictionary = parsed.get("entries", {})
	var entry: Dictionary = entries.get(entry_key(context, id), {})
	return String(entry.get("text", ""))


func fill(template: String, params: Dictionary) -> String:
	var out := template
	for placeholder: String in params:
		out = out.replace("{" + placeholder + "}", String(params[placeholder]))
	return out


func english_only(text: String, locale: String) -> bool:
	# English prose of en.po that is NOT a text of this locale's catalog.
	var texts: Dictionary = locale_texts.get(locale, {})
	return english_like(text) and en_texts.has(text) and not texts.has(text)


# ----------------------------------------------------------------- catalog --

func compare_catalog(english: Dictionary, translated: Dictionary, locale: String) -> PackedStringArray:
	# Key parity (contexts are part of the key), non-empty messages,
	# placeholder parity and printf parity of one catalog against en.po.
	var problems := PackedStringArray()
	for key: String in english:
		var source: Dictionary = english[key]
		var where := describe(String(source["ctx"]), String(source["id"]))
		if not translated.has(key):
			problems.append("%s: missing %s" % [locale, where])
			continue
		var source_text := String(source["text"])
		var text := String((translated[key] as Dictionary)["text"])
		if text.strip_edges().is_empty():
			problems.append("%s: empty message %s" % [locale, where])
		if named_placeholders(text) != named_placeholders(source_text):
			problems.append("%s: placeholders differ in %s: %s vs %s" % [locale, where,
				named_placeholders(text), named_placeholders(source_text)])
		if printf_tokens(text) != printf_tokens(source_text):
			problems.append("%s: printf tokens differ in %s: %s vs %s" % [locale, where,
				printf_tokens(text), printf_tokens(source_text)])
		if is_printf_template(source_text) and has_stray_percent(text):
			problems.append("%s: stray %% in printf template %s" % [locale, where])
	for key: String in translated:
		if not english.has(key):
			var extra: Dictionary = translated[key]
			problems.append("%s: extra %s (not in en.po)" % [locale, describe(String(extra["ctx"]), String(extra["id"]))])
	return problems


func build_indexes() -> void:
	en_contexts.clear()
	en_texts.clear()
	locale_texts.clear()
	var english: Dictionary = (catalogs["en"] as Dictionary)["entries"]
	for key: String in english:
		var entry: Dictionary = english[key]
		var id := String(entry["id"])
		var contexts: PackedStringArray = en_contexts.get(id, PackedStringArray())
		contexts.append(String(entry["ctx"]))
		en_contexts[id] = contexts
		en_texts[String(entry["text"])] = true
	for locale in LOCALES:
		var texts := {}
		var entries: Dictionary = (catalogs[locale] as Dictionary)["entries"]
		for key: String in entries:
			texts[String((entries[key] as Dictionary)["text"])] = true
		locale_texts[locale] = texts


func section_catalog() -> bool:
	for locale in LOCALES:
		var path := CATALOG_DIR.path_join(locale + ".po")
		var exists := FileAccess.file_exists(path)
		check(exists, "catalog file exists: " + path)
		var parsed := parse_po(FileAccess.get_file_as_string(path) if exists else "")
		catalogs[locale] = parsed
		check_all("%s.po parses with the strict PO reader" % locale, parsed["errors"])
		check(bool(parsed["has_header"]), "%s.po has a header entry" % locale)
		var header := String(parsed["header"])
		check(header.contains("Language: %s\n" % locale), "%s.po header declares Language: %s" % [locale, locale])
		check(header.contains("charset=UTF-8"), "%s.po header declares UTF-8" % locale)
	var english: Dictionary = (catalogs["en"] as Dictionary)["entries"]
	check(not english.is_empty(), "en.po has entries")
	if english.is_empty():
		return false
	build_indexes()

	# Neutral keys: every msgid is a key, never the English text itself.
	var bad_ids := PackedStringArray()
	var english_ids := PackedStringArray()
	var empty := PackedStringArray()
	var context_rules := PackedStringArray()
	var helper_mismatch := PackedStringArray()
	var context_keys := 0
	for key: String in english:
		var entry: Dictionary = english[key]
		var id := String(entry["id"])
		var context := String(entry["ctx"])
		var text := String(entry["text"])
		if re_po_key.search(id) == null:
			bad_ids.append(describe(context, id))
		if text == id:
			english_ids.append(describe(context, id))
		if text.strip_edges().is_empty():
			empty.append(describe(context, id))
		if not context.is_empty():
			context_keys += 1
		if id.begins_with("input.") != (context == INPUT_CONTEXT):
			context_rules.append(describe(context, id) + " (input.* keys use exactly msgctxt \"input\")")
		if id.begins_with("debug.") and not context.is_empty():
			context_rules.append(describe(context, id) + " (debug.* keys have no msgctxt)")
		if LocText.placeholders(text) != named_placeholders(text):
			helper_mismatch.append(describe(context, id))
	check_all("every en.po msgid is a neutral dotted key", bad_ids)
	check_all("no en.po msgid equals its English text (legacy English-id entry)", english_ids)
	check_all("no empty English message", empty)
	check_all("context conventions (input.* in \"input\", debug.* without context)", context_rules)
	check_all("this reader and LocText.placeholders() agree on every English message", helper_mismatch)

	# Parity, placeholders, printf, raw keys as translations.
	for locale in LOCALES:
		if locale == "en":
			continue
		var translated: Dictionary = (catalogs[locale] as Dictionary)["entries"]
		check(translated.size() == english.size(), "%s.po has as many entries as en.po (%d / %d)" % [locale,
			translated.size(), english.size()])
		check_all("%s.po matches en.po keys, contexts, placeholders and printf tokens" % locale,
			compare_catalog(english, translated, locale))
	var raw_keys := PackedStringArray()
	var unformattable := PackedStringArray()
	for locale in LOCALES:
		var entries: Dictionary = (catalogs[locale] as Dictionary)["entries"]
		for key: String in entries:
			var entry: Dictionary = entries[key]
			var text := String(entry["text"])
			if en_contexts.has(text):
				raw_keys.append("%s: %s translates to the key %s" % [locale, describe(String(entry["ctx"]),
					String(entry["id"])), text])
			if is_printf_template(text) and not has_stray_percent(text):
				var tokens := printf_tokens(text)
				var rendered: String = text % printf_sample(tokens)
				if rendered.count("%") != tokens.count("%%"):
					unformattable.append("%s: %s -> %s" % [locale, String(entry["id"]), rendered])
	check_all("no translation is a raw message key", raw_keys)
	check_all("every printf template formats with its own arguments in every locale", unformattable)

	# Minimum current coverage.
	check(english.size() >= MIN_KEYS, "at least %d English keys (found %d)" % [MIN_KEYS, english.size()])
	check(context_keys >= MIN_CONTEXT_KEYS, "at least %d keys with msgctxt (found %d)" % [MIN_CONTEXT_KEYS, context_keys])
	for prefix: String in MIN_KEYS_BY_PREFIX:
		var count := 0
		for id: String in en_contexts:
			if id.begins_with(prefix):
				count += 1
		check(count >= int(MIN_KEYS_BY_PREFIX[prefix]), "at least %d %s* keys (found %d)" % [
			int(MIN_KEYS_BY_PREFIX[prefix]), prefix, count])

	# Debug Arena terminology: same English phrase -> same translation.
	for pair: Array in TERM_PAIRS:
		var debug_id := String(pair[0])
		var main_id := String(pair[1])
		check(msg("en", debug_id) != "" and msg("en", debug_id) == msg("en", main_id),
			"terminology pair %s / %s has the same English text" % [debug_id, main_id])
		for locale in LOCALES:
			check(msg(locale, debug_id) == msg(locale, main_id), "%s: %s uses the main-catalog wording of %s ('%s' vs '%s')" % [
				locale, debug_id, main_id, msg(locale, debug_id), msg(locale, main_id)])

	# Language registry: every planned row is named by a real key.
	var registry: Variant = JSON.parse_string(FileAccess.get_file_as_string(LANGUAGE_REGISTRY))
	check(registry is Dictionary, "languages.json parses")
	if registry is Dictionary:
		var codes := PackedStringArray()
		var unnamed := PackedStringArray()
		for row: Variant in (registry as Dictionary).get("languages", []):
			if not row is Dictionary:
				unnamed.append(str(row))
				continue
			codes.append(String((row as Dictionary).get("locale", "")))
			var row_name := String((row as Dictionary).get("name", ""))
			if not has_context(row_name, ""):
				unnamed.append(row_name)
		check_all("every language registry name is an en.po key", unnamed)
		for locale in LOCALES:
			check(codes.has(locale), "language registry lists " + locale)
	return true


# ---------------------------------------------------------------- controls --

func section_controls() -> void:
	# PO reader: positive control.
	var good_po := "\n".join(PackedStringArray([
		"msgid \"\"", "msgstr \"\"", "\"Language: xx\\n\"", "",
		"#. note", "msgctxt \"input\"", "msgid \"input.a\"", "msgstr \"A \\\"quoted\\\" \\\\ \"", "\"next\\nline\"", "",
		"msgid \"b.c\"", "msgstr \"{x} %d%%\"", ""]))
	var good := parse_po(good_po)
	var good_entries: Dictionary = good["entries"]
	check((good["errors"] as PackedStringArray).is_empty(), "control: a valid PO sample parses without errors")
	check(good_entries.size() == 2 and String(good["header"]).contains("Language: xx\n"),
		"control: valid sample has 2 entries and its header")
	check(String((good_entries.get(entry_key("input", "input.a"), {}) as Dictionary).get("text", ""))
		== "A \"quoted\" \\ next\nline", "control: contexts, escapes and continuation lines are read")
	# PO reader: negative control.
	var bad_po := "\n".join(PackedStringArray([
		"msgid \"a.b\"", "msgstr \"one\"", "", "msgid \"a.b\"", "msgstr \"two\"", "",
		"msgid \"c.d\"", "", "msgid \"e.f\"", "msgid_plural \"e.fs\"", "msgstr[0] \"x\"", "",
		"msgid \"g.h\"", "msgstr \"broken", "", "oops \"x\""]))
	var bad := parse_po(bad_po)
	check((bad["errors"] as PackedStringArray).size() >= 5,
		"control: duplicate, incomplete, plural, unterminated and unknown entries are reported (%d)" % (
		bad["errors"] as PackedStringArray).size())
	check(String(((bad["entries"] as Dictionary).get("a.b", {}) as Dictionary).get("text", "")) == "one",
		"control: a duplicate never replaces the first entry")

	# Catalog comparison.
	var english := {
		"a.x": {"ctx": "", "id": "a.x", "text": "Hello {name}, %d left"},
		entry_key("input", "input.y"): {"ctx": "input", "id": "input.y", "text": "Y"},
		"a.z": {"ctx": "", "id": "a.z", "text": "%s %d%%"},
		"a.e": {"ctx": "", "id": "a.e", "text": "Text"},
	}
	var faithful := {
		"a.x": {"ctx": "", "id": "a.x", "text": "Hallo {name}, noch %d"},
		entry_key("input", "input.y"): {"ctx": "input", "id": "input.y", "text": "Y"},
		"a.z": {"ctx": "", "id": "a.z", "text": "%s %d%%"},
		"a.e": {"ctx": "", "id": "a.e", "text": "Text"},
	}
	check(compare_catalog(english, faithful, "xx").is_empty(), "control: a faithful translation passes")
	var broken := {
		"a.x": {"ctx": "", "id": "a.x", "text": "Hallo, noch %s"},
		"input.y": {"ctx": "", "id": "input.y", "text": "Y"},
		"a.z": {"ctx": "", "id": "a.z", "text": "%s %d %"},
		"a.e": {"ctx": "", "id": "a.e", "text": " "},
		"a.q": {"ctx": "", "id": "a.q", "text": "Extra"},
	}
	var report := "\n".join(compare_catalog(english, broken, "xx"))
	for needle in ["placeholders differ", "printf tokens differ", "missing [input] input.y", "extra input.y",
			"stray %", "empty message", "extra a.q"]:
		check(report.contains(needle), "control: a broken translation reports '%s'" % needle)

	# English prose detector.
	for text in ["Game Over", "Try again", "Ready", "GAME OVER", "Deals more damage"]:
		check(english_like(text), "control: '%s' is English prose" % text)
	for text in ["title.start_game", "0%", "RT", "L2", "[%s]", "%s / %s", "x%.2f", "", "\\n", "cures", "{value}%"]:
		check(not english_like(text), "control: '%s' is not English prose" % text)

	# Script scanner.
	var clean_lines: Array = [
		["\tlabel.text = \"title.options\"", false],
		["\tlabel.text = \"%s / %s\" % [a, b]", false],
		["\tpush_warning(\"Could not save language settings. Error: %s\" % error)", false],
		["\tvar node := get_node(\"MarginContainer/Title Label\")", false],
		["\treturn LocText.translate(\"input.space\", LocText.INPUT_CONTEXT)", false],
		["\t_label.text = \"world.quicksand\" if quick else \"world.return\"", false],
		["\t# label.text = \"Hello world\"", false],
		["\toption.add_item(\"RT\")", false],
		["\tif label.text == \"Game Over\":", false],
		["\t_button(world, \"debug.ui.drop_cure_\" + String(source), callback)", true],
		["\t_number(world, \"cures\", \"debug.ui.site_reveal_west\", 0, 1, 0)", true],
		["\treturn Options.text(\"debug.common.true\" if value else \"debug.common.false\")", true],
	]
	for row: Array in clean_lines:
		var result := scan_code_line(String(row[0]), bool(row[1]), false)
		check((result["issues"] as PackedStringArray).is_empty(), "control: clean line passes the scan: %s %s" % [
			String(row[0]).strip_edges(), result["issues"]])
	var dirty_lines: Array = [
		["\tlabel.text = \"Game Over\"", false],
		["\tlabel.text = \"title.options\" if won else \"Try again\"", false],
		["\toption.add_item(\"Start game\")", false],
		["\ttabs.set_tab_title(0, \"Settings\")", false],
		["\tlabel.text = LocText.translate(\"Options\")", false],
		["\tLocText.tr_format(\"" + NO_SUCH_KEY + "\", {})", false],
		["\treturn LocText.translate(\"input.space\")", false],
		["\tvar row := {\"description\": \"Deals more damage\"}", false],
		["\t# LocText.mark(\"" + NO_SUCH_KEY + "\") documents a message", false],
		["\t_button(box, \"Spawn boss\", callback)", true],
		["\treturn refuse(\"debug.reply.no_such_reply_for_guard\")", true],
		["\tlabel.text += \"Ready\"", false],
		["\tvar keys := [\"debug.ui.no_such_button_for_guard\"]", true],
		["\tvar prompt := _prompt(\"pad\", family, \"system\", \"input.no_such_glyph\", \"\", \"\", \"\")", false],
	]
	for row: Array in dirty_lines:
		var result := scan_code_line(String(row[0]), bool(row[1]), false)
		check(not (result["issues"] as PackedStringArray).is_empty(), "control: the scan flags: " + String(row[0]).strip_edges())
	var opened := scan_code_line("\tconst SHADER := \"\"\"", false, false)
	var inside := scan_code_line("label.text = \"Game Over\"", false, bool(opened["triple"]))
	var closed := scan_code_line("\"\"\"", false, bool(inside["triple"]))
	check(bool(opened["triple"]) and bool(inside["triple"]) and (inside["issues"] as PackedStringArray).is_empty()
		and not bool(closed["triple"]), "control: triple-quoted shader source is skipped")

	# Scene / data scanner.
	for line in ["text = \"title.quit\"", "text = \"0%\"", "resource_name = \"CisternColumn\"",
			"display_name = \"world.walker\"", "script = ExtResource(\"1_x\")",
			"scene_path = \"res://scenes/run/arena.tscn\"", "platform_api_name = \"ACH_FIRST_STEPS\"",
			"[node name=\"Title Label\" type=\"Label\" parent=\".\"]"]:
		check(String(scan_resource_line(line)["issue"]).is_empty(), "control: clean resource line passes: " + line)
	for line in ["text = \"Start Game\"", "display_name = \"Walker\"", "flavor = \"old charm\"",
			"display_name = \"world.no_such_name_for_guard\"", "hint_label = \"Press any key\"", "tooltip_text = \"Back\""]:
		check(not String(scan_resource_line(line)["issue"]).is_empty(), "control: the resource scan flags: " + line)


# ----------------------------------------------------------------- resolve --

func section_resolve() -> void:
	var english: Dictionary = (catalogs["en"] as Dictionary)["entries"]
	var wrong_source := PackedStringArray()
	var not_key := PackedStringArray()
	var text_is_key := PackedStringArray()
	for key: String in english:
		var entry: Dictionary = english[key]
		var id := String(entry["id"])
		var context := String(entry["ctx"])
		var text := String(entry["text"])
		if LocText.source(id, context) != text:
			wrong_source.append(describe(context, id))
		if not LocText.is_key(id, context):
			not_key.append(describe(context, id))
		if LocText.is_key(text, context):
			text_is_key.append(describe(context, id))
	check_all("LocText.source() returns the en.po text of every key", wrong_source)
	check_all("LocText.is_key() accepts every en.po key", not_key)
	check_all("LocText.is_key() rejects every English text (aliases are not keys)", text_is_key)
	check(LocText.source(NO_SUCH_KEY) == NO_SUCH_KEY and not LocText.is_key(NO_SUCH_KEY),
		"control: an unknown key resolves to itself and is not a key")
	check(not LocText.is_key(msg("en", "title.start_game")), "control: English source text is not a key")


# -------------------------------------------------------------------- scan --

func collect(folder: String, extensions: PackedStringArray, out: PackedStringArray) -> void:
	for directory in DirAccess.get_directories_at(folder):
		if not directory.begins_with("."):
			collect(folder.path_join(directory), extensions, out)
	for file in DirAccess.get_files_at(folder):
		if extensions.has(file.get_extension()):
			out.append(folder.path_join(file))


func tokenize(line: String, in_triple: bool, stop_at_hash: bool = true) -> Dictionary:
	# String literals of one GDScript line: text (escapes kept), start/end
	# offsets and a "&" / "^" marker for StringName / NodePath literals.
	var literals: Array[Dictionary] = []
	var length := line.length()
	var index := 0
	if in_triple:
		var close := line.find("\"\"\"")
		if close < 0:
			return {"literals": literals, "comment_at": -1, "triple": true}
		index = close + 3
	while index < length:
		var character := line[index]
		if character == "#" and stop_at_hash:
			return {"literals": literals, "comment_at": index, "triple": false}
		if line.substr(index, 3) == "\"\"\"":
			var close_triple := line.find("\"\"\"", index + 3)
			if close_triple < 0:
				return {"literals": literals, "comment_at": -1, "triple": true}
			index = close_triple + 3
			continue
		if character == "\"" or character == "'":
			var cursor := index + 1
			var inner := ""
			while cursor < length:
				var current := line[cursor]
				if current == "\\" and cursor + 1 < length:
					inner += current + line[cursor + 1]
					cursor += 2
					continue
				if current == character:
					break
				inner += current
				cursor += 1
			var marker := ""
			if index > 0 and (line[index - 1] == "&" or line[index - 1] == "^"):
				marker = line[index - 1]
			literals.append({"text": inner, "start": index, "end": mini(cursor + 1, length), "marker": marker})
			index = cursor + 1
			continue
		index += 1
	return {"literals": literals, "comment_at": -1, "triple": false}


func sink_kind(before: String, debug_file: bool) -> String:
	if re_tr_call.search(before) != null:
		return "tr"
	if debug_file and (re_debug_tr_call.search(before) != null or re_debug_key_arg.search(before) != null):
		return "tr"
	if re_display.search(before) != null or re_dict_text.search(before) != null:
		return "display"
	if re_dict_name.search(before) != null:
		return "name"
	return ""


func translation_issue(text: String, after: String, is_prefix: bool) -> String:
	if text.is_empty():
		return ""
	if is_prefix:
		return "" if any_id_starts_with(text) else "dynamic key prefix '%s' matches no en.po key" % text
	if not en_contexts.has(text):
		return "translation call with '%s', which is not an en.po key" % text
	var contexts: PackedStringArray = en_contexts[text]
	if contexts.has(""):
		return ""
	if re_context_ident.search(after) != null:
		return ""
	for context in contexts:
		if after.contains("\"" + context + "\""):
			return ""
	return "'%s' exists only with msgctxt %s, but no context is passed" % [text, contexts]


func scan_code_line(line: String, debug_file: bool, in_triple: bool) -> Dictionary:
	var issues := PackedStringArray()
	var translation_literals := 0
	var tokens := tokenize(line, in_triple)
	var comment_at := int(tokens["comment_at"])
	var code := line if comment_at < 0 else line.substr(0, comment_at)
	var last_sink_end := -1
	var last_kind := ""
	for literal: Dictionary in tokens["literals"]:
		var start := int(literal["start"])
		var finish := int(literal["end"])
		var text := String(literal["text"])
		if not String(literal["marker"]).is_empty():
			continue
		var kind := sink_kind(code.substr(0, start), debug_file)
		if kind.is_empty() and last_sink_end >= 0 \
				and re_else.search(code.substr(last_sink_end, start - last_sink_end)) != null:
			kind = last_kind
		if not kind.is_empty():
			last_sink_end = finish
			last_kind = kind
		var after := code.substr(finish)
		var is_prefix := re_plus_after.search(after) != null
		match kind:
			"tr":
				translation_literals += 1
				var issue := translation_issue(text, after, is_prefix)
				if not issue.is_empty():
					issues.append(issue)
			"display":
				if is_key_shaped(text):
					if not en_contexts.has(text) and not (is_prefix and any_id_starts_with(text)):
						issues.append("UI text '%s' looks like a key but is not in en.po" % text)
				elif english_like(text):
					issues.append("literal English '%s' in a UI call" % text)
			"name":
				if is_key_shaped(text) and not en_contexts.has(text):
					issues.append("display name '%s' is not an en.po key" % text)
		# Keys of the input and debug namespaces must resolve wherever they are
		# written (prompt tables, Debug Arena lists, button rows).
		if not is_prefix and is_key_shaped(text):
			if text.begins_with("input.") and not has_context(text, INPUT_CONTEXT):
				issues.append("'%s' is not an en.po key in msgctxt \"input\"" % text)
			elif text.begins_with("debug.") and not has_context(text, ""):
				issues.append("'%s' is not an en.po key" % text)
	if comment_at >= 0:
		# Documentation examples of translation calls must name real keys.
		var comment := line.substr(comment_at + 1)
		for literal: Dictionary in tokenize(comment, false, false)["literals"]:
			if re_tr_call.search(comment.substr(0, int(literal["start"]))) != null:
				translation_literals += 1
				var issue := translation_issue(String(literal["text"]), comment.substr(int(literal["end"])), false)
				if not issue.is_empty():
					issues.append("comment example: " + issue)
	return {"issues": issues, "triple": bool(tokens["triple"]), "tr": translation_literals}


func scan_resource_line(line: String) -> Dictionary:
	var found := re_resource_line.search(line)
	if found == null:
		return {"issue": "", "field": false}
	var property := found.get_string(1).get_file()
	var value := found.get_string(2)
	if property == "resource_name" or property == "editor_description" or value.contains("://"):
		return {"issue": "", "field": false}
	if re_text_field.search(property) != null:
		if value.is_empty() or re_letters.search(value) == null or has_context(value, ""):
			return {"issue": "", "field": true}
		return {"issue": "text field %s holds '%s', not an en.po key" % [property, value], "field": true}
	if english_like(value):
		return {"issue": "literal English '%s' in %s" % [value, property], "field": false}
	return {"issue": "", "field": false}


func section_scan() -> void:
	var scripts := PackedStringArray()
	collect(SCRIPT_ROOT, PackedStringArray(["gd"]), scripts)
	scripts.sort()
	check(scripts.size() >= 100, "production scripts found (%d)" % scripts.size())
	var issues := PackedStringArray()
	var translation_literals := 0
	for path in scripts:
		var debug_file := path.begins_with(DEBUG_SCRIPT_ROOT)
		var triple := false
		var lines := FileAccess.get_file_as_string(path).split("\n")
		for index in lines.size():
			var result := scan_code_line(lines[index].trim_suffix("\r"), debug_file, triple)
			triple = bool(result["triple"])
			translation_literals += int(result["tr"])
			for issue in (result["issues"] as PackedStringArray):
				issues.append("%s:%d: %s" % [path, index + 1, issue])
	check_all("production scripts: no literal English or unknown key in UI and translation calls", issues, 40)
	check(translation_literals >= MIN_TRANSLATION_CALL_LITERALS, "translation calls with literal keys recognised: %d (minimum %d)" % [
		translation_literals, MIN_TRANSLATION_CALL_LITERALS])
	var resources := PackedStringArray()
	for folder in RESOURCE_ROOTS:
		collect(folder, PackedStringArray(["tscn", "tres"]), resources)
	resources.sort()
	check(resources.size() >= 50, "scenes and data resources found (%d)" % resources.size())
	var resource_issues := PackedStringArray()
	var text_fields := 0
	for path in resources:
		var lines := FileAccess.get_file_as_string(path).split("\n")
		for index in lines.size():
			var result := scan_resource_line(lines[index].trim_suffix("\r"))
			if bool(result["field"]):
				text_fields += 1
			if not String(result["issue"]).is_empty():
				resource_issues.append("%s:%d: %s" % [path, index + 1, result["issue"]])
	check_all("scenes and data: every shown text field is an en.po key, no literal English", resource_issues, 40)
	check(text_fields >= MIN_RESOURCE_TEXT_FIELDS, "scene and data text fields checked: %d (minimum %d)" % [
		text_fields, MIN_RESOURCE_TEXT_FIELDS])


# -------------------------------------------------------------------- live --

func section_live(gl: Node) -> void:
	var debug_options: Script = load(DEBUG_OPTIONS_SCRIPT)
	var prompts: Script = load(PROMPT_CATALOG_SCRIPT)
	var characters: Script = load(CHARACTER_CATALOG_SCRIPT)
	var ultimates: Script = load(ULTIMATE_CATALOG_SCRIPT)
	var progression: Resource = load(PROGRESSION_CATALOG)
	check(debug_options != null and prompts != null and characters != null and ultimates != null
		and progression != null, "debug options, prompt, character, Ultimate and progression catalogs load")
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	var title: Node = current_scene
	var title_ok := title != null and title.scene_file_path == TITLE_SCENE
	check(title_ok, "the real title screen is running")
	var shown_by_locale := {}
	for locale in LOCALES:
		check(bool(gl.set_choice(locale)), "GameLocale switches live to " + locale)
		await frames(4)
		check(String(gl.current_locale) == locale and TranslationServer.get_locale().begins_with(locale),
			"%s is the applied locale" % locale)
		live_catalog(locale)
		live_formats(locale)
		if prompts != null:
			live_input(locale, prompts)
		if characters != null and ultimates != null and progression != null:
			live_data(locale, characters, ultimates, progression)
		if debug_options != null:
			live_debug(locale, debug_options)
		if title_ok:
			shown_by_locale[locale] = await live_screens(locale, title)
		if locale == "de":
			await live_screen_controls(locale)
	if title_ok:
		var english_shown: Dictionary = shown_by_locale.get("en", {})
		for locale in ["de", "pl"]:
			var shown: Dictionary = shown_by_locale.get(locale, {})
			var changed := 0
			for path: String in english_shown:
				if shown.has(path) and shown[path] != english_shown[path]:
					changed += 1
			check(changed >= 4, "the live switch EN -> %s changed the shown title/Options texts (%d)" % [locale, changed])
	unload_current_scene()
	await frames(3)


func live_catalog(locale: String) -> void:
	# Every native key at runtime equals the parsed PO text (no alias involved).
	var translation := TranslationServer.get_translation_object(locale)
	check(translation != null and translation.locale == locale, "%s catalog is registered" % locale)
	var native_wrong := PackedStringArray()
	var loctext_wrong := PackedStringArray()
	var entries: Dictionary = (catalogs[locale] as Dictionary)["entries"]
	for key: String in entries:
		var entry: Dictionary = entries[key]
		var id := String(entry["id"])
		var context := String(entry["ctx"])
		var text := String(entry["text"])
		if translation != null and String(translation.get_message(StringName(id), StringName(context))) != text:
			native_wrong.append(describe(context, id))
		if LocText.translate(id, context) != text:
			loctext_wrong.append(describe(context, id))
	check_all("%s: the registered catalog holds the PO text of every key" % locale, native_wrong)
	check_all("%s: LocText.translate() resolves every key to the PO text" % locale, loctext_wrong)


func live_formats(locale: String) -> void:
	check(LocText.tr_format("options.value_percent", {"value": 80}) == fill(msg(locale, "options.value_percent"),
		{"value": "80"}), "%s: named placeholder formatting" % locale)
	# Number oracles of the shipped languages (a new locale adds its own row).
	var decimals := {"en": ".", "de": ",", "pl": ","}
	var grouped := {"en": "12,500", "de": "12.500", "pl": "12 500"}
	check(decimals.has(locale) and grouped.has(locale), "%s: number-format oracle present in this guard" % locale)
	if not decimals.has(locale) or not grouped.has(locale):
		return
	var decimal := String(decimals[locale])
	var offer := LocText.msg("oasis.damage_per_hit_before_after", {"before": LocText.number(2.0, 1, 2),
		"after": LocText.number(2.5, 1, 2)})
	check(LocText.render(offer) == fill(msg(locale, "oasis.damage_per_hit_before_after"),
		{"before": "2" + decimal + "0", "after": "2" + decimal + "5"}),
		"%s: frozen descriptor re-renders with the locale decimal separator" % locale)
	check(LocText.format_number(12500.0, 0, 0) == String(grouped[locale]), "%s: grouped integer" % locale)


func live_input(locale: String, prompts: Script) -> void:
	var space: Dictionary = prompts.call(&"logical_key_prompt", KEY_SPACE)
	check(String(prompts.call(&"translate_name", space)) == msg(locale, "input.space", INPUT_CONTEXT),
		"%s: the Space key name comes from input.space" % locale)
	var escape: Dictionary = prompts.call(&"logical_key_prompt", KEY_ESCAPE)
	check(String(prompts.call(&"translate_name", escape)) == msg(locale, "input.escape", INPUT_CONTEXT),
		"%s: the Escape key name comes from input.escape" % locale)
	var numbered: Dictionary = prompts.call(&"pad_button_prompt", &"generic", 99)
	check(String(prompts.call(&"translate_name", numbered)) == fill(msg(locale, "input.button_number", INPUT_CONTEXT),
		{"number": "99"}), "%s: numbered pad button name with its {number}" % locale)
	var unbound: Dictionary = prompts.call(&"unbound_prompt")
	check(String(prompts.call(&"translate_name", unbound)) == msg(locale, "input.unbound", INPUT_CONTEXT),
		"%s: unbound prompt name" % locale)


func data_text(problems: PackedStringArray, label: String, key: String, locale: String) -> void:
	if not has_context(key, ""):
		problems.append("%s: '%s' is not an en.po key" % [label, key])
	elif LocText.translate(key) != msg(locale, key):
		problems.append("%s: '%s' shows '%s'" % [label, key, LocText.translate(key)])


func live_data(locale: String, characters: Script, ultimates: Script, progression: Resource) -> void:
	var problems := PackedStringArray()
	var character_count := int(characters.call(&"count"))
	check(character_count >= 3, "at least three characters (%d)" % character_count)
	for index in range(character_count):
		var definition: Resource = characters.call(&"get_definition", index)
		for field in ["display_name", "card_title", "style_text"]:
			data_text(problems, "character %d %s" % [index, field], String(definition.get(field)), locale)
		var weapon: Resource = definition.get(&"weapon")
		if weapon != null:
			data_text(problems, "character %d weapon" % index, String(weapon.get(&"display_name")), locale)
	var ids: Array = ultimates.call(&"ids")
	check(ids.size() >= 6, "at least six Ultimates (%d)" % ids.size())
	for id: Variant in ids:
		data_text(problems, "Ultimate %s name" % id, String(ultimates.call(&"display_name", StringName(id))), locale)
		data_text(problems, "Ultimate %s description" % id, String(ultimates.call(&"description", StringName(id))), locale)
	var achievements: Array = progression.get(&"achievements")
	check(achievements.size() >= 16, "at least 16 achievements (%d)" % achievements.size())
	for achievement: Resource in achievements:
		data_text(problems, "achievement %s name" % achievement.get(&"id"), String(achievement.get(&"display_name")), locale)
		data_text(problems, "achievement %s description" % achievement.get(&"id"), String(achievement.get(&"description")), locale)
	var maps: Array = progression.get(&"starting_maps")
	check(maps.size() >= 2, "at least two starting worlds (%d)" % maps.size())
	for world: Resource in maps:
		data_text(problems, "world %s name" % world.get(&"id"), String(world.get(&"display_name")), locale)
		var hint := String(world.get(&"locked_hint"))
		if not hint.is_empty():
			data_text(problems, "world %s locked hint" % world.get(&"id"), hint, locale)
	check_all("%s: character, weapon, Ultimate, achievement and world texts" % locale, problems)


func debug_case(locale: String, label: String, key: String, actual_call: Callable, values: Array) -> void:
	# The production text against the PO template formatted here. Never calls
	# production code with a template that could not be formatted.
	var template := msg(locale, key)
	if not printf_safe(template, values.size()):
		check(false, "%s: %s template '%s' takes %d printf arguments" % [locale, key, template, values.size()])
		return
	var expected: String = template % values
	var actual := String(actual_call.call())
	check(actual == expected, "%s: Debug Arena %s: '%s' (expected '%s')" % [locale, label, actual, expected])
	check(not actual.contains("debug.") and re_printf.search(actual.replace("%%", "")) == null
		and named_placeholders(actual).is_empty(), "%s: Debug Arena %s has no raw key or placeholder" % [locale, label])


func live_debug(locale: String, options: Script) -> void:
	var constants: Dictionary = options.get_script_constant_map()
	var desert := StringName(constants.get("DESERT", &"desert_dunes"))
	var necropolis := StringName(constants.get("NECROPOLIS", &"necropolis"))
	for entry: Dictionary in constants.get("MAPS", []):
		check(String(options.call(&"map_label", StringName(entry["id"]))) == msg(locale, String(entry["label"])),
			"%s: map label %s" % [locale, entry["label"]])
	var modes: Array = constants.get("MODES", [])
	for index in range(modes.size()):
		check(String(options.call(&"mode_label", index)) == msg(locale, String((modes[index] as Dictionary)["label"])),
			"%s: mode label %d" % [locale, index])
	for entry: Dictionary in constants.get("SITES", []):
		check(String(options.call(&"site_label", StringName(entry["id"]))) == msg(locale, String(entry["label"])),
			"%s: site label %s" % [locale, entry["label"]])
	check(String(options.call(&"ultimate_label", &"")) == msg(locale, "debug.ultimate.none"), "%s: no-Ultimate label" % locale)
	check(String(options.call(&"mode_label", 9)) == fill(msg(locale, "debug.mode.unknown"), {"mode": "9"}),
		"%s: unknown mode keeps its named {mode} value" % locale)
	check(String(options.call(&"validate", {})) == "", "%s: the default fixture selection is valid" % locale)
	var map_names := [msg(locale, "debug.map.desert_dunes"), msg(locale, "debug.map.necropolis")]
	var mode_names := [msg(locale, "debug.mode.endless"), msg(locale, "debug.mode.survive_5"),
		msg(locale, "debug.mode.survive_15")]
	debug_case(locale, "unknown map", "debug.options.unknown_map",
		options.call.bind(&"validate", {"map": &"atlantis"}), ["atlantis", map_names[0], map_names[1]])
	debug_case(locale, "unknown mode", "debug.options.unknown_mode",
		options.call.bind(&"validate", {"mode": 7}), mode_names)
	debug_case(locale, "Cistern outside the Desert", "debug.options.cistern_desert_only",
		options.call.bind(&"validate", {"area": 1, "map": necropolis}), [map_names[0], map_names[0]])
	debug_case(locale, "start clock range", "debug.options.start_clock_range",
		options.call.bind(&"validate", {"start": 99999.0}), [3600])
	debug_case(locale, "start level range", "debug.options.start_level_range",
		options.call.bind(&"validate", {"level": 0}), [60])
	debug_case(locale, "boss on the other map", "debug.options.boss_other_map",
		options.call.bind(&"boss_problem", &"gravekeeper", desert, 0),
		[msg(locale, "debug.boss.gravekeeper"), map_names[1]])
	debug_case(locale, "boss in another mode", "debug.options.boss_other_mode",
		options.call.bind(&"boss_problem", &"thirsting_saint", desert, 1),
		[msg(locale, "debug.boss.thirsting_saint"), mode_names[0]])
	debug_case(locale, "unknown boss", "debug.options.unknown_boss",
		options.call.bind(&"boss_problem", &"nobody", desert, 0), ["nobody"])
	debug_case(locale, "site button", "debug.ui.site_reveal_west",
		options.call.bind(&"text", "debug.ui.site_reveal_west", ["debug.site.soul_altar"]),
		[msg(locale, "debug.site.soul_altar")])
	debug_case(locale, "Ultimate charge line", "debug.live.ultimate_charge",
		options.call.bind(&"text", "debug.live.ultimate_charge", ["skill.sun_lance", 42]),
		[msg(locale, "skill.sun_lance"), 42])
	debug_case(locale, "spawn rate reply", "debug.reply.spawn_rate",
		options.call.bind(&"text", "debug.reply.spawn_rate", [1.5, 0.25, 4.0]), [1.5, 0.25, 4.0])
	debug_case(locale, "cleared reply", "debug.reply.cleared",
		options.call.bind(&"text", "debug.reply.cleared", [3, 12]), [3, 12])
	# The three dynamically named cure buttons ("debug.ui.drop_cure_" + source).
	for source: String in ["normal", "boss", "rescue"]:
		var key := "debug.ui.drop_cure_" + source
		check(has_context(key, ""), "dynamic debug key exists: " + key)
		var shown := String(options.call(&"text", key))
		check(shown == msg(locale, key) and shown != key, "%s: %s shows its catalog text" % [locale, key])


func shown_text(control: Control, raw: String) -> String:
	# What the control draws: Godot translates text only when automatic
	# translation applies to the control.
	return control.atr(raw) if control.can_auto_translate() else raw


func screen_problems(control: Control, raw: String, text: String, locale: String) -> PackedStringArray:
	var out := PackedStringArray()
	if is_key_shaped(raw):
		if not en_contexts.has(raw):
			out.append("unknown key shown raw")
		elif not control.can_auto_translate():
			out.append("key shown raw (automatic translation is off)")
		elif has_context(raw, "") and text != msg(locale, raw):
			out.append("shows '%s' but %s.po says '%s'" % [text, locale, msg(locale, raw)])
	if en_contexts.has(text):
		out.append("a message key is on screen")
	if not named_placeholders(text).is_empty():
		out.append("unresolved named placeholder")
	if re_printf.search(text) != null:
		out.append("unformatted printf token")
	if locale != "en":
		if english_only(raw, locale):
			out.append("English source text '%s' (shown through an in-memory alias or verbatim)" % raw)
		elif english_only(text, locale):
			out.append("English text '%s' on a %s screen" % [text, locale])
	return out


func audit_tree(top: Node, locale: String) -> Dictionary:
	# Every visible Label / Button / RichTextLabel text and every tooltip.
	var problems := PackedStringArray()
	var shown := {}
	var count := 0
	var stack: Array[Node] = [top]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for child in node.get_children():
			stack.append(child)
		if not (node is Control) or not (node as Control).is_visible_in_tree():
			continue
		var control := node as Control
		var raws := PackedStringArray()
		if control is Label or control is Button or control is RichTextLabel:
			raws.append(String(control.get(&"text")))
		raws.append(control.tooltip_text)
		for slot in raws.size():
			var raw := raws[slot]
			if raw.strip_edges().is_empty():
				continue
			count += 1
			var text := shown_text(control, raw)
			var path := "%s#%d" % [top.get_path_to(control), slot]
			shown[path] = text
			for problem in screen_problems(control, raw, text, locale):
				problems.append("%s '%s': %s" % [path, raw, problem])
	return {"count": count, "problems": problems, "shown": shown}


func live_screens(locale: String, title: Node) -> Dictionary:
	var shown := {}
	var title_audit := audit_tree(title, locale)
	check(int(title_audit["count"]) >= 5, "%s: title screen texts audited (%d)" % [locale, int(title_audit["count"])])
	check_all("%s: title screen shows catalog texts only" % locale, title_audit["problems"])
	shown.merge(title_audit["shown"] as Dictionary)
	var options_button := title.get(&"options_button") as Button
	check(options_button != null and shown_text(options_button, options_button.text) == msg(locale, "title.options"),
		"%s: the Options button shows title.options" % locale)
	var bar: Node = title.get(&"prompt_bar")
	if bar != null and bar.has_method(&"get_verb_labels"):
		check(bar.call(&"get_verb_labels") == PackedStringArray([msg(locale, "prompt.navigate"), msg(locale, "prompt.select")]),
			"%s: title prompt bar verbs re-rendered" % locale)
	title.call(&"_open_options")
	await frames(4)
	var options := title.get(&"audio_options") as Control
	check(options != null and options.visible, "%s: Options opens over the title" % locale)
	if options != null:
		var options_audit := audit_tree(options, locale)
		check(int(options_audit["count"]) >= 5, "%s: Options texts audited (%d)" % [locale, int(options_audit["count"])])
		check_all("%s: Options shows catalog texts only" % locale, options_audit["problems"])
		var options_shown: Dictionary = options_audit["shown"]
		for path: String in options_shown:
			shown["options/" + path] = options_shown[path]
		var value := options.get(&"music_value") as Label
		var slider := options.get(&"music_slider") as Range
		if value != null and slider != null:
			check(value.text == fill(msg(locale, "options.value_percent"), {"value": str(roundi(slider.value))}),
				"%s: Options volume uses its {value} placeholder" % locale)
	title.call(&"_close_options")
	await frames(3)
	return shown


func live_screen_controls(locale: String) -> void:
	# Positive and negative controls of the on-screen detector (German).
	var english := msg("en", "title.start_game")
	var texts: Dictionary = locale_texts.get(locale, {})
	check(english != msg(locale, "title.start_game") and not texts.has(english),
		"control precondition: the English Start Game text is not a %s text" % locale)
	var cases: Array = [
		["title.options", true, false],
		[english, true, true],
		[english, false, true],
		[NO_SUCH_KEY, true, true],
		["title.options", false, true],
		["Stufe {level}", false, true],
		["Wert: %d", false, true],
		[msg(locale, "title.undead_dunes"), false, false],
		["42 %", false, false],
	]
	var box := VBoxContainer.new()
	root.add_child(box)
	var labels: Array[Label] = []
	for row: Array in cases:
		var label := Label.new()
		label.text = String(row[0])
		if not bool(row[1]):
			label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(label)
		labels.append(label)
	await frames(2)
	var expected_flags := 0
	for index in range(cases.size()):
		var label := labels[index]
		var flagged := not screen_problems(label, label.text, shown_text(label, label.text), locale).is_empty()
		check(flagged == bool(cases[index][2]), "control: on-screen '%s' (auto translation %s) is %s" % [
			label.text, "on" if bool(cases[index][1]) else "off", "flagged" if bool(cases[index][2]) else "accepted"])
		if bool(cases[index][2]):
			expected_flags += 1
	var audit := audit_tree(box, locale)
	check((audit["problems"] as PackedStringArray).size() >= expected_flags, "control: the tree audit reports every flagged label")
	box.queue_free()
	await frames(1)
