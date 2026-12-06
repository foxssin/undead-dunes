class_name PromptFlow
extends VBoxContainer

# ---------------------------------------------------------------------------
# PromptFlow: a localized, WORD-WRAPPING message (one or several lines) whose
# {input:action} placeholders are drawn as live PromptGlyphs instead of
# bracketed text, e.g. the HUD toast
#   An abandoned caravan lies half-buried nearby. Approach and press (Cross).
# It is the wrapping sibling of PromptLine (one short line): the same
# LocText.split_inputs() pipeline, so the translator's word order decides
# where the glyph sits and every other placeholder is filled in one pass.
#
# STRUCTURE
#   one HFlowContainer per message line (centred), holding one item per word:
#   a Label, a PromptGlyph, or a small HBox that glues a glyph to adjacent
#   punctuation/words written without a space ("(E)." stays together). Words
#   are separated by the flow's h_separation (the width of a space), so a
#   line wraps between words exactly like a word-smart Label would.
# LIVE UPDATES
#   PromptGlyph follows its action's CURRENT binding, device and family by
#   itself (GameInput.prompts_changed); this widget re-renders its words on a
#   language change (GameLocale.locale_changed). Neither touches any timer,
#   tween or visibility of its owner. Only a different word/glyph STRUCTURE
#   rebuilds nodes; changed word texts are written in place.
# MEASUREMENT
#   measure(width) predicts the size the flow takes at `width` with the same
#   greedy rule as FlowContainer (a child that does not fit after the current
#   offset starts a new line), from the children's real minimum sizes, so a
#   layout pass can place it like a wrapped Label (RunHUD NOTIFICATION
#   LAYOUT). width < 0 measures every message line unwrapped.
# Every child ignores the mouse (HUD use). get_plain_text() is the bracketed
# accessible form (tooltips, validation), never drawn.
# ---------------------------------------------------------------------------

@export var font_size: int = 22
@export var glyph_height: float = 28.0
@export var line_separation: int = 2

var text_color: Color = Color(1.0, 0.92, 0.7)
var outline_color: Color = Color(0.05, 0.02, 0.0, 0.95)
var outline_size: int = 6
# Diagnostics: node rebuilds and in-place word updates (validation).
var rebuilds: int = 0
var renders: int = 0

var _message: Variant = null
var _layout: Array = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", line_separation)
	var locale := get_node_or_null(^"/root/GameLocale")
	if locale != null:
		locale.connect(&"locale_changed", _on_locale_changed)
	_render()


func _exit_tree() -> void:
	var locale := get_node_or_null(^"/root/GameLocale")
	if locale != null and locale.is_connected(&"locale_changed", _on_locale_changed):
		locale.disconnect(&"locale_changed", _on_locale_changed)


static func has_input(message: Variant) -> bool:
	# Does the CURRENT translation of this message (a source string, a LocText
	# descriptor or an Array of them) contain an {input:action} placeholder?
	if message is String or message is StringName:
		return _template_has_input(LocText.translate(String(message)))
	if LocText.is_descriptor(message):
		var descriptor: Dictionary = message
		return _template_has_input(LocText.translate(String(descriptor.get(LocText.KEY_MSG, "")),
			String(descriptor.get(LocText.KEY_CONTEXT, ""))))
	if message is Array or message is PackedStringArray:
		for line: Variant in message:
			if has_input(line):
				return true
	return false


static func _template_has_input(template: String) -> bool:
	for key in LocText.placeholders(template):
		if key.begins_with(LocText.INPUT_PREFIX):
			return true
	return false


func set_message(message: Variant) -> void:
	_message = message.duplicate(true) if (message is Dictionary or message is Array) else message
	if is_inside_tree():
		_render()


func get_message() -> Variant:
	return _message


func clear() -> void:
	_message = null
	_render()


func refresh() -> void:
	# Re-render the words in the current language (glyphs refresh themselves).
	if is_inside_tree():
		_render()


func get_plain_text() -> String:
	# Bracketed accessible form ("... press [Cross]."); never drawn.
	return LocText.render(_message) if _message != null else ""


func get_visible_text() -> String:
	# The words actually DRAWN as text (glyphs excluded), line by line.
	var lines := PackedStringArray()
	for line_flow in get_line_flows():
		var words := PackedStringArray()
		for label in _labels_in(line_flow):
			words.append(label.text)
		lines.append(" ".join(words))
	return "\n".join(lines)


func get_glyphs() -> Array[PromptGlyph]:
	var result: Array[PromptGlyph] = []
	for line_flow in get_line_flows():
		for item in line_flow.get_children():
			if item is PromptGlyph:
				result.append(item)
			elif item is HBoxContainer:
				for part in item.get_children():
					if part is PromptGlyph:
						result.append(part)
	return result


func get_text_labels() -> Array[Label]:
	var result: Array[Label] = []
	for line_flow in get_line_flows():
		result.append_array(_labels_in(line_flow))
	return result


func get_line_flows() -> Array[HFlowContainer]:
	var result: Array[HFlowContainer] = []
	for child in get_children():
		if child is HFlowContainer and not (child as Node).is_queued_for_deletion():
			result.append(child)
	return result


func measure(width: float) -> Vector2:
	# See MEASUREMENT. Returns (widest line, total height).
	var total := Vector2.ZERO
	var flows := get_line_flows()
	for index in range(flows.size()):
		var size_of_line := _measure_flow(flows[index], width)
		total.x = maxf(total.x, size_of_line.x)
		total.y += size_of_line.y
		if index > 0:
			total.y += float(line_separation)
	return Vector2(ceilf(total.x), ceilf(total.y))


func _measure_flow(line_flow: HFlowContainer, width: float) -> Vector2:
	var separation := float(line_flow.get_theme_constant(&"h_separation"))
	var v_separation := float(line_flow.get_theme_constant(&"v_separation"))
	var lines_height := 0.0
	var widest := 0.0
	var offset := 0.0
	var line_width := 0.0
	var line_height := 0.0
	var lines := 0
	for child in line_flow.get_children():
		var item := child as Control
		if item == null or not item.visible:
			continue
		var minimum := item.get_combined_minimum_size()
		if width > 0.0 and offset > 0.0 and offset + minimum.x > width:
			widest = maxf(widest, line_width)
			lines_height += line_height
			lines += 1
			offset = 0.0
			line_width = 0.0
			line_height = 0.0
		line_width = offset + minimum.x
		offset += minimum.x + separation
		line_height = maxf(line_height, minimum.y)
	if line_width > 0.0 or line_height > 0.0:
		widest = maxf(widest, line_width)
		lines_height += line_height
		lines += 1
	if lines > 1:
		lines_height += v_separation * float(lines - 1)
	return Vector2(widest, lines_height)


func _on_locale_changed(_locale: String) -> void:
	_render()


func _render() -> void:
	renders += 1
	var structure: Array = []
	for line: Variant in _message_lines():
		structure.append(_items_of(line))
	var layout: Array = []
	for items: Array in structure:
		var row: Array = []
		for item: Array in items:
			var kinds: Array = []
			for part: Variant in item:
				kinds.append(part if part is StringName else &"")
			row.append(kinds)
		layout.append(row)
	if layout != _layout or get_line_flows().size() != structure.size():
		_rebuild(structure)
		_layout = layout
		return
	# Same structure: write the (re-translated) words in place.
	var flows := get_line_flows()
	for line_index in range(structure.size()):
		var items: Array = structure[line_index]
		var children := flows[line_index].get_children()
		for item_index in range(mini(items.size(), children.size())):
			_update_item(children[item_index], items[item_index])


func _message_lines() -> Array:
	if _message == null:
		return []
	if _message is Array or _message is PackedStringArray:
		var lines: Array = []
		for line: Variant in _message:
			lines.append(line)
		return lines
	return [_message]


func _items_of(line: Variant) -> Array:
	# One message line -> items; each item is an Array of parts: a String word
	# or a StringName action (a glyph). See STRUCTURE for the glue rule.
	var source := ""
	var params: Dictionary = {}
	var context := ""
	if LocText.is_descriptor(line):
		var descriptor: Dictionary = line
		source = String(descriptor.get(LocText.KEY_MSG, ""))
		var raw_params: Variant = descriptor.get(LocText.KEY_PARAMS, {})
		if raw_params is Dictionary:
			params = raw_params
		context = String(descriptor.get(LocText.KEY_CONTEXT, ""))
	elif line is String or line is StringName:
		source = String(line)
	else:
		source = LocText.render(line)
	var items: Array = []
	var glue_next := false
	for segment: Dictionary in LocText.split_inputs(source, params, context):
		if segment.has("action"):
			var action := StringName(segment.action)
			if glue_next and not items.is_empty():
				(items[items.size() - 1] as Array).append(action)
			else:
				items.append([action])
			glue_next = true
			continue
		var text := String(segment.get("text", ""))
		var starts_with_space := not text.is_empty() and text[0] in [" ", "\t", "\n"]
		var ends_with_space := not text.is_empty() and text[text.length() - 1] in [" ", "\t", "\n"]
		var words := text.split(" ", false)
		for index in range(words.size()):
			var word := words[index].strip_edges()
			if word.is_empty():
				continue
			if index == 0 and glue_next and not starts_with_space and not items.is_empty():
				(items[items.size() - 1] as Array).append(word)
			else:
				items.append([word])
		# A glyph right after this text joins its last word when no space
		# separates them ("(" + glyph).
		glue_next = not ends_with_space and not words.is_empty()
	return items


func _rebuild(structure: Array) -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	rebuilds += 1
	var font := get_theme_default_font()
	var space := 6.0
	if font != null:
		space = maxf(2.0, font.get_string_size(" ", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	for line_index in range(structure.size()):
		var line_flow := HFlowContainer.new()
		line_flow.name = "Line%d" % line_index
		line_flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line_flow.alignment = FlowContainer.ALIGNMENT_CENTER
		line_flow.add_theme_constant_override("h_separation", roundi(space))
		line_flow.add_theme_constant_override("v_separation", line_separation)
		add_child(line_flow)
		for item: Array in structure[line_index]:
			line_flow.add_child(_make_item(item))


func _make_item(item: Array) -> Control:
	if item.size() == 1:
		return _make_part(item[0])
	var box := HBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 1)
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	for part: Variant in item:
		box.add_child(_make_part(part))
	return box


func _make_part(part: Variant) -> Control:
	if part is StringName:
		var glyph := PromptGlyph.new()
		glyph.action = part
		glyph.glyph_height = glyph_height
		glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		return glyph
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.text = String(part)
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", text_color)
	label.add_theme_color_override("font_outline_color", outline_color)
	label.add_theme_constant_override("outline_size", outline_size)
	return label


func _update_item(node: Node, item: Array) -> void:
	if item.size() == 1:
		_update_part(node, item[0])
		return
	var parts := node.get_children()
	for index in range(mini(parts.size(), item.size())):
		_update_part(parts[index], item[index])


func _update_part(node: Node, part: Variant) -> void:
	if node is Label and not (part is StringName):
		var label := node as Label
		if label.text != String(part):
			label.text = String(part)


func _labels_in(line_flow: HFlowContainer) -> Array[Label]:
	var result: Array[Label] = []
	for item in line_flow.get_children():
		if item is Label:
			result.append(item)
		elif item is HBoxContainer:
			for part in item.get_children():
				if part is Label:
					result.append(part)
	return result
