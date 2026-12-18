extends RefCounted

# ---------------------------------------------------------------------------
# Private helper of LocText (scripts/localization only). Call it through
# LocText.source(), LocText.is_key() and LocText.install_source_aliases().
# It holds NO player-visible wording.
#
# KEYS AND SOURCE TEXT
# Catalog msgids are stable, language-independent keys. The English text of
# a key exists only in localization/en.po (its msgstr), which is also Godot's
# fallback catalog; source() reads it from there.
#
# LEGACY ENGLISH-SOURCE ALIASES (in memory only)
# Before the key migration the English text itself was the msgid. Some text
# still arrives as English source: engine key names translated in the
# "input" context, descriptors frozen before the migration, Node.tr() calls
# in tests. install_aliases() registers on every loaded Translation the
# English text of each key as an extra message with the SAME context and the
# SAME translated text. Existing messages are never overwritten, nothing is
# written to disk and repeated calls add nothing new. Raw
# Translation.get_message_list() therefore also lists these aliases; use
# is_key() (or parse the PO files) to tell keys from aliases.
# ---------------------------------------------------------------------------

const ENGLISH_CATALOG_PATH := "res://localization/en.po"
const CONTEXT_SEPARATOR := "\u0004"

static var _english: Translation = null
static var _aliases_installed := false


static func english() -> Translation:
	if _english == null and ResourceLoader.exists(ENGLISH_CATALOG_PATH):
		var loaded: Resource = load(ENGLISH_CATALOG_PATH)
		if loaded is Translation:
			_english = loaded
	return _english


static func source(key: String, context: String = "") -> String:
	if key.is_empty():
		return ""
	var catalog := english()
	if catalog == null:
		return key
	var text := String(catalog.get_message(StringName(key), StringName(context)))
	return text if not text.is_empty() else key


static func is_key(text: String, context: String = "") -> bool:
	if text.is_empty():
		return false
	var catalog := english()
	if catalog == null:
		return false
	var english_text := String(catalog.get_message(StringName(text), StringName(context)))
	return not english_text.is_empty() and english_text != text


static func ensure_aliases() -> void:
	if not _aliases_installed:
		install_aliases()


static func install_aliases() -> int:
	_aliases_installed = true
	var catalog := english()
	if catalog == null:
		return 0
	var entries: Array = []
	for raw in catalog.get_message_list():
		var key := String(raw)
		var context := ""
		var separator := key.find(CONTEXT_SEPARATOR)
		if separator >= 0:
			context = key.substr(0, separator)
			key = key.substr(separator + 1)
		var text := String(catalog.get_message(StringName(key), StringName(context)))
		# Entries whose text equals their id are aliases (or legacy) already.
		if text.is_empty() or text == key:
			continue
		entries.append([StringName(key), StringName(context), StringName(text)])
	var added := 0
	var seen := {}
	for locale in TranslationServer.get_loaded_locales():
		var translation := TranslationServer.get_translation_object(String(locale))
		if translation == null or seen.has(translation.get_instance_id()):
			continue
		seen[translation.get_instance_id()] = true
		if translation is OptimizedTranslation:
			continue
		for entry: Array in entries:
			var translated: StringName = translation.get_message(entry[0], entry[1])
			if translated == &"" or translation.get_message(entry[2], entry[1]) != &"":
				continue
			translation.add_message(entry[2], translated, entry[1])
			added += 1
	return added
