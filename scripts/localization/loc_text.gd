class_name LocText
extends RefCounted

# ---------------------------------------------------------------------------
# LocText: the ONE formatting/translation helper for player-facing text.
# Stateless and static; it never caches translated strings.
#
# SOURCE MESSAGES (gettext style)
# The English text IS the message id ("Start Game"). Godot's TranslationServer
# looks it up in the loaded catalogs (localization/*.po) and falls back to the
# id itself, so English always works even when no catalog loads. Scenes keep
# readable English text and Godot's automatic Control translation handles
# static labels. The maintained English catalog is localization/en.po.
#
# PLACEHOLDERS
# Values are inserted with NAMED placeholders, never by gluing fragments:
#     LocText.tr_format("Level {level} reached!", {"level": 4})
# A translator may move "{level}" anywhere in the sentence. Rules:
#   {name}          replaced by params["name"] (String/number/descriptor)
#   {input:action}  replaced by the live button prompt of a semantic input
#                   action, e.g. "{input:dash}" -> "[LT]" or "[Space]"
#   {{  and  }}     literal braces
# Formatting is a SINGLE left-to-right pass: text inserted for one
# placeholder is never scanned again, so a value such as a player-visible
# name containing "{xp}" can neither inject another value nor recurse.
# Unknown placeholders stay visible verbatim (so tests and translators can
# spot them) instead of silently disappearing.
#
# DESCRIPTORS (translation at the display boundary)
# Models that FREEZE an offer (oasis gifts, Insight cards, mutations) must not
# store translated strings, otherwise a language change would show stale
# text or force a reroll. They store a descriptor instead:
#     LocText.msg("+{xp} XP (once in this area)", {"xp": 12})
# and the menu calls LocText.render(descriptor) every time it draws. A param
# may itself be a descriptor (a translated blessing name inside a sentence).
#
# MARKERS
# LocText.mark("SLAM INCOMING - leave the marked circles") returns its
# argument unchanged. It documents that a literal is a source message that
# will be translated LATER (at display) and lets the catalog coverage scan in
# tests/validation/ find it. Use tr()/tr_format() when translating immediately.
#
# CONTEXTS
# Short ambiguous ids use a gettext context (msgctxt). Button/key names use
# the "input" context so a one-letter "A" never collides with other text.
#
# NUMBERS (locale-aware, formatted at the display boundary)
# format_number(2.5, 1, 2) gives "2.5" in English and "2,5" in German or
# Polish. number() stores the same request as a frozen PARAMETER, e.g.
#     LocText.msg("Damage per hit {before} -> {after}", {"before": LocText.number(2.0, 1, 2), "after": LocText.number(2.5, 1, 2)})
# (a real catalog message used by MutationState: the coverage scan also
# reads literal calls in comments, so documentation examples must exist)
# so a frozen offer re-renders with the decimal comma after a language
# switch without recalculating anything. Trailing zeros are trimmed down to
# min_decimals ("2.50" -> "2.5", "3.0" stays "3.0" with min_decimals 1).
# Integers of five or more digits are grouped ("12,500" in English,
# "12.500" in German, "12 500" with a no-break space in Polish) so extreme
# XP bundles stay readable. Only the language part of the locale counts.
# ---------------------------------------------------------------------------

const KEY_MSG := "msg"
const KEY_PARAMS := "params"
const KEY_CONTEXT := "ctx"
const KEY_NUMBER := "number"
const INPUT_PREFIX := "input:"
const INPUT_CONTEXT := "input"
# Languages writing a decimal COMMA (the rest use a point).
const COMMA_DECIMAL_LANGUAGES: PackedStringArray = ["de", "pl", "fr", "es", "it", "pt", "nl", "ru", "uk",
	"cs", "sk", "tr", "sv", "da", "fi", "nb", "id"]
# Thousands separators of grouped integers: a dot, a no-break space, else ",".
const GROUP_DOT_LANGUAGES: PackedStringArray = ["de", "es", "it", "pt", "nl", "tr", "da", "id"]
const GROUP_SPACE_LANGUAGES: PackedStringArray = ["pl", "fr", "ru", "uk", "cs", "sk", "sv", "fi", "nb"]
const NO_BREAK_SPACE := " "
const GROUPING_MIN := 10000
const MAX_DECIMALS := 6


static func mark(source: String) -> String:
	# No-op marker for a source message translated later at display time.
	return source


static func msg(source: String, params: Dictionary = {}, context: String = "") -> Dictionary:
	# A frozen, re-renderable message (see DESCRIPTORS). Params are copied so
	# later edits of the caller's dictionary cannot change a stored offer.
	return {KEY_MSG: source, KEY_PARAMS: params.duplicate(true), KEY_CONTEXT: context}


static func is_descriptor(value: Variant) -> bool:
	return value is Dictionary and (value as Dictionary).has(KEY_MSG)


static func translate(source: String, context: String = "") -> String:
	# Static-safe translation (RefCounted/static code has no Node.tr()).
	if source.is_empty():
		return ""
	return String(TranslationServer.translate(StringName(source), StringName(context)))


static func tr_format(source: String, params: Dictionary = {}, context: String = "") -> String:
	# Translate a source message, then fill its named placeholders.
	return format(translate(source, context), params)


static func render(value: Variant) -> String:
	# Display boundary for anything a model or menu stores as text:
	#   String / StringName       a source message (translated, tokens filled)
	#   descriptor Dictionary     see msg()
	#   Array / PackedStringArray one rendered line per element, joined by \n
	# Other values (numbers) are converted with str().
	if value == null:
		return ""
	if value is String or value is StringName:
		return format(translate(String(value)), {})
	if is_descriptor(value):
		var descriptor: Dictionary = value
		var params: Dictionary = descriptor.get(KEY_PARAMS, {})
		return format(translate(String(descriptor.get(KEY_MSG, "")), String(descriptor.get(KEY_CONTEXT, ""))), params)
	if is_number(value):
		return render_param(value)
	if value is Array or value is PackedStringArray:
		var lines := PackedStringArray()
		for line: Variant in value:
			lines.append(render(line))
		return "\n".join(lines)
	return str(value)


static func number(value: float, min_decimals: int = 0, max_decimals: int = 2) -> Dictionary:
	# A frozen, locale-aware number PARAMETER (see NUMBERS).
	return {KEY_NUMBER: value, "min": min_decimals, "max": max_decimals}


static func is_number(value: Variant) -> bool:
	return value is Dictionary and (value as Dictionary).has(KEY_NUMBER)


static func current_language() -> String:
	return TranslationServer.get_locale().get_slice("_", 0).get_slice("-", 0).to_lower()


static func decimal_separator() -> String:
	return "," if COMMA_DECIMAL_LANGUAGES.has(current_language()) else "."


static func group_separator() -> String:
	var language := current_language()
	if GROUP_DOT_LANGUAGES.has(language):
		return "."
	if GROUP_SPACE_LANGUAGES.has(language):
		return NO_BREAK_SPACE
	return ","


static func format_number(value: float, min_decimals: int = 0, max_decimals: int = 2) -> String:
	# See NUMBERS. Rounds half away from zero at max_decimals, trims trailing
	# zeros down to min_decimals and never prints "-0".
	if not is_finite(value):
		return str(value)
	var top := clampi(max_decimals, 0, MAX_DECIMALS)
	var low := clampi(min_decimals, 0, top)
	var factor := 1
	for index in range(top):
		factor *= 10
	var units := int(roundf(absf(value) * float(factor)))
	var remainder := units % factor
	var whole := floori(float(units - remainder) / float(factor))
	var fraction := ""
	if top > 0:
		fraction = str(remainder).pad_zeros(top)
		while fraction.length() > low and fraction.ends_with("0"):
			fraction = fraction.substr(0, fraction.length() - 1)
	var digits := str(whole)
	if whole >= GROUPING_MIN:
		var grouped := ""
		var separator := group_separator()
		while digits.length() > 3:
			grouped = separator + digits.substr(digits.length() - 3) + grouped
			digits = digits.substr(0, digits.length() - 3)
		digits += grouped
	var text := digits if fraction.is_empty() else digits + decimal_separator() + fraction
	return "-" + text if value < 0.0 and units > 0 else text


static func render_param(value: Variant) -> String:
	# Parameters: descriptors are translated recursively; plain strings are
	# inserted VERBATIM (they are usually numbers or already-translated names).
	if is_number(value):
		var spec: Dictionary = value
		return format_number(float(spec.get(KEY_NUMBER, 0.0)), int(spec.get("min", 0)), int(spec.get("max", 2)))
	if is_descriptor(value) or value is Array or value is PackedStringArray:
		return render(value)
	if value is float:
		# Callers normally pre-format floats; avoid long binary tails anyway.
		return String.num(float(value), 2)
	return str(value)


static func format(template: String, params: Dictionary) -> String:
	# Single-pass placeholder substitution (see PLACEHOLDERS).
	var out := ""
	var index := 0
	var length := template.length()
	while index < length:
		var character := template[index]
		if character == "{":
			if index + 1 < length and template[index + 1] == "{":
				out += "{"
				index += 2
				continue
			var close := template.find("}", index + 1)
			if close > index + 1:
				var key := template.substr(index + 1, close - index - 1)
				if _is_placeholder_name(key):
					out += _resolve(key, params)
					index = close + 1
					continue
			out += character
			index += 1
			continue
		if character == "}" and index + 1 < length and template[index + 1] == "}":
			out += "}"
			index += 2
			continue
		out += character
		index += 1
	return out


static func split_inputs(source: String, params: Dictionary = {}, context: String = "") -> Array:
	# Translated sentence split around its {input:action} placeholders, for
	# widgets that DRAW the live glyph instead of printing "[A]" (PromptLine).
	# Returns, in the translator's order, {"text": String} (other placeholders
	# already filled, escapes resolved) and {"action": StringName} segments.
	# Empty text segments are dropped. format() remains the plain-text form.
	var template := translate(source, context)
	var segments: Array = []
	var chunk := ""
	var index := 0
	var length := template.length()
	while index < length:
		var character := template[index]
		if (character == "{" or character == "}") and index + 1 < length and template[index + 1] == character:
			chunk += character + character
			index += 2
			continue
		if character == "{":
			var close := template.find("}", index + 1)
			if close > index + 1:
				var key := template.substr(index + 1, close - index - 1)
				if key.begins_with(INPUT_PREFIX) and _is_placeholder_name(key):
					_append_text(segments, format(chunk, params))
					chunk = ""
					segments.append({"action": StringName(key.trim_prefix(INPUT_PREFIX))})
					index = close + 1
					continue
		chunk += character
		index += 1
	_append_text(segments, format(chunk, params))
	return segments


static func _append_text(segments: Array, text: String) -> void:
	if not text.is_empty():
		segments.append({"text": text})


static func placeholders(template: String) -> PackedStringArray:
	# Sorted, unique placeholder names of a template (escaped braces ignored).
	# Used by the catalog validation to prove translations keep every value.
	var found := PackedStringArray()
	var index := 0
	var length := template.length()
	while index < length:
		if template[index] == "{":
			if index + 1 < length and template[index + 1] == "{":
				index += 2
				continue
			var close := template.find("}", index + 1)
			if close > index + 1:
				var key := template.substr(index + 1, close - index - 1)
				if _is_placeholder_name(key):
					if not found.has(key):
						found.append(key)
					index = close + 1
					continue
		index += 1
	found.sort()
	return found


static func _is_placeholder_name(key: String) -> bool:
	# Letters, digits and underscores, optionally prefixed with "input:".
	var body := key.trim_prefix(INPUT_PREFIX) if key.begins_with(INPUT_PREFIX) else key
	if body.is_empty() or body.length() > 40:
		return false
	for character in body:
		var code := character.unicode_at(0)
		var ok := (code >= 48 and code <= 57) or (code >= 65 and code <= 90) \
			or (code >= 97 and code <= 122) or code == 95
		if not ok:
			return false
	return true


static func _resolve(key: String, params: Dictionary) -> String:
	if params.has(key):
		return render_param(params[key])
	if key.begins_with(INPUT_PREFIX):
		return input_prompt(StringName(key.trim_prefix(INPUT_PREFIX)))
	# Unknown placeholder: keep it visible (never silently drop a value).
	return "{" + key + "}"


static func input_prompt(action: StringName) -> String:
	# The live bracketed prompt of a semantic action from the GameInput
	# autoload. Looked up by node path so this helper also works in contexts
	# where the autoload is absent (it then falls back to the action name).
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		var service := (loop as SceneTree).root.get_node_or_null(^"GameInput")
		if service != null and service.has_method(&"prompt_text"):
			return String(service.call(&"prompt_text", action))
	return "[" + String(action) + "]"
