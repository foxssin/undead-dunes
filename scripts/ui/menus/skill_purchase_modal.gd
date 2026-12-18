extends Control

# ---------------------------------------------------------------------------
# SkillPurchaseModal: THE purchase confirmation of the Skill Tree dialog
# (docs/ARCHITECTURE.md "Skill trees", purchase dialog). One instance, a child
# of the Skill Tree dialog, shared by EVERY character-tree and shared-skill
# purchase and rank-up. A node press never buys: it opens this dialog.
#
# CONTENT (one fixed layout; only values and the enabled state change)
#   icon + name + target ("Rank 2 of 3" / "Unlock")
#   Effect    what the purchase gives (the next rank's effect)
#   Cost      "{cost} Skill Points"
#   Paid by   the paying character (the shown tab; on the Shared page it is
#             stated explicitly)
#   Balance   "{before} -> {after}" (or, when short, "{before}, {missing}
#             missing")
#   Status    empty when buyable; otherwise the localized reason in the SAME
#             place: not enough points (have, cost, missing), a locked
#             prerequisite, maxed / owned, read-only, between runs only, or
#             "the offer changed"
#   [Cancel / Back]  [Unlock for {cost} SP | Unlock rank {rank} for {cost} SP]
#   (an owned one-rank node says "Already owned", a maxed one "Highest rank
#   reached"; both keep the purchase button disabled)
# COMPACT: set_compact() scales every text (SkillTreeStyle COMPACT) and the
#   dialog then uses the whole width of the virtual canvas; the content sits
#   in a ScrollContainer, so it is never clipped.
# The purchase button is DISABLED (never hidden) whenever the live quote is
# not buyable; Cancel/Back always works.
#
# INPUT SAFETY
#   - Cancel is the initial focus. Opening ARMS the dialog only after
#     ARM_SECONDS and once no Confirm / mouse button is held any more, so the
#     press that opened it, a held Confirm (key repeat) or a double click can
#     never buy. Until armed, the purchase button ignores presses.
#   - The owner (Skill Tree dialog) routes Back here first (top layer only)
#     and restores focus to the node that opened it.
#   - The purchase itself is done by the owner with the quote's STABLE node
#     id, target rank, cost and payer (GameProgress re-validates them live;
#     a mismatch is refused as "stale" and this dialog shows the new quote).
# Presentation only: never writes the profile.
# ---------------------------------------------------------------------------

signal purchase_requested(quote: Dictionary)
signal cancelled

const IconArt := preload("res://scripts/ui/menus/skill_icon_art.gd")
const PassiveEffectText := preload("res://scripts/ui/menus/passive_effect_text.gd")
const Style := preload("res://scripts/ui/menus/skill_tree_style.gd")
const ARM_SECONDS := 0.25
const GOLD := Color(0.9, 0.74, 0.46)
const INK := Color(0.95, 0.88, 0.74)
const GOOD := Color(0.62, 0.92, 0.55)
const WARN := Color(1.0, 0.62, 0.42)
const MUTED := Color(0.66, 0.6, 0.52)
const BRONZE := Color(0.6, 0.42, 0.22)
const PANEL := Color(0.085, 0.07, 0.06)

var box: PanelContainer
var scroll: ScrollContainer
var icon: TextureRect
var title_label: Label
var target_label: Label
var effect_caption: Label
var effect_label: Label
var cost_caption: Label
var cost_label: Label
var payer_caption: Label
var payer_label: Label
var balance_caption: Label
var balance_label: Label
var status_label: Label
var cancel_button: Button
var confirm_button: Button
var prompts: PromptBar
var quote: Dictionary = {}
var accent := Color(0.38, 0.96, 0.86)
var compact := false
var _opened_at: int = 0
var _armed := false
# Diagnostics (tests).
var opened_count: int = 0
var early_presses_ignored: int = 0
var purchase_requests: int = 0


func _ready() -> void:
	name = "PurchaseModal"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.62)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	box = PanelContainer.new()
	box.name = "Box"
	box.add_theme_stylebox_override("panel", _style(BRONZE, PANEL, 3))
	add_child(box)
	scroll = ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	box.add_child(scroll)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 10)
	scroll.add_child(column)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	column.add_child(head)
	icon = IconArt.icon_rect(&"node", 48)
	icon.name = "Icon"
	head.add_child(icon)
	var names := VBoxContainer.new()
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(names)
	title_label = _label(22, GOLD)
	title_label.name = "Title"
	names.add_child(title_label)
	target_label = _label(16, INK)
	target_label.name = "Target"
	names.add_child(target_label)
	var grid := GridContainer.new()
	grid.name = "Rows"
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 6)
	column.add_child(grid)
	# Caption keys; _render() writes their current-language text.
	effect_caption = _caption(grid, "shared.effect")
	effect_label = _value(grid, "EffectValue")
	cost_caption = _caption(grid, "shared.cost")
	cost_label = _value(grid, "CostValue")
	payer_caption = _caption(grid, "shared.paid_by")
	payer_label = _value(grid, "PayerValue")
	balance_caption = _caption(grid, "shared.balance")
	balance_label = _value(grid, "BalanceValue")
	status_label = _label(16, WARN)
	status_label.name = "Status"
	# Always present (an empty line when buyable) so both states share ONE layout.
	status_label.custom_minimum_size.y = 24
	column.add_child(status_label)
	var row := HBoxContainer.new()
	row.name = "Buttons"
	row.add_theme_constant_override("separation", 12)
	column.add_child(row)
	cancel_button = _button(LocText.mark("prompt.cancel"))
	cancel_button.name = "CancelPurchase"
	cancel_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	cancel_button.pressed.connect(_on_cancel)
	row.add_child(cancel_button)
	confirm_button = _button("")
	confirm_button.name = "ConfirmPurchase"
	confirm_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	confirm_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	confirm_button.pressed.connect(_on_confirm)
	row.add_child(confirm_button)
	prompts = PromptBar.new()
	prompts.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("prompt.navigate")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("prompt.select")], [GameInput.PROMPT_BACK, LocText.mark("prompt.cancel")]])
	column.add_child(prompts)
	MenuFocus.link_row([cancel_button, confirm_button])
	for button: Button in [cancel_button, confirm_button]:
		MenuFocus.link_pair(button, SIDE_TOP, button)
		MenuFocus.link_pair(button, SIDE_BOTTOM, button)
	resized.connect(_layout)
	box.minimum_size_changed.connect(_layout.call_deferred)
	hide()


func _process(_delta: float) -> void:
	if not visible or _armed:
		return
	if Time.get_ticks_msec() - _opened_at < int(ARM_SECONDS * 1000.0):
		return
	if Input.is_action_pressed(&"ui_accept") or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		return
	_armed = true


func is_open() -> bool:
	return visible


func is_armed() -> bool:
	return _armed


func set_compact(enabled: bool) -> void:
	# See SkillTreeStyle COMPACT: larger text on small physical windows.
	compact = enabled
	Style.apply_font_scale(self, Style.COMPACT_SCALE if enabled else 1.0)
	if icon != null:
		icon.custom_minimum_size = Vector2.ONE * (72.0 if enabled else 48.0)
	for button: Button in [cancel_button, confirm_button]:
		if button != null:
			button.custom_minimum_size.y = 64 if enabled else 44
	_layout.call_deferred()


func open_with(live_quote: Dictionary, payer_name: String, shared_page: bool, accent_color: Color) -> void:
	accent = accent_color
	opened_count += 1
	_opened_at = Time.get_ticks_msec()
	_armed = false
	show()
	render(live_quote, payer_name, shared_page, "")
	cancel_button.grab_focus()


func render(live_quote: Dictionary, payer_name: String, shared_page: bool, note: String) -> void:
	# Fill the ONE layout from a live quote (GameProgress.get_purchase_quote).
	quote = live_quote.duplicate(true)
	var kind := StringName(quote.get("kind", &""))
	var current := int(quote.get("current_rank", 0))
	var target := int(quote.get("target_rank", 0))
	var maximum := int(quote.get("max_rank", 0))
	var cost := int(quote.get("cost", 0))
	var before := int(quote.get("points_before", 0))
	var maxed := current >= maximum and maximum > 0
	box.add_theme_stylebox_override("panel", _style(accent.lerp(BRONZE, 0.55), PANEL, 3))
	for button: Button in [cancel_button, confirm_button]:
		button.add_theme_stylebox_override("focus", _style(accent, Color(0, 0, 0, 0), 3))
	icon.texture = IconArt.texture(_icon_id())
	title_label.text = LocText.translate(String(quote.get("name", "")))
	if kind == &"ultimate":
		title_label.text = LocText.tr_format("skill_tree.ultimate_name", {"name": title_label.text})
	if maxed and maximum <= 1:
		target_label.text = LocText.translate("shared.already_owned")
	elif maxed:
		target_label.text = LocText.translate("skill_tree.highest_rank_reached")
	elif maximum <= 1:
		target_label.text = LocText.translate("shared.one_time_unlock")
	else:
		target_label.text = LocText.tr_format("shared.rank_from_rank_of_max", {"from": current, "rank": target, "max": maximum})
	effect_caption.text = LocText.translate("shared.effect")
	effect_label.text = effect_text(quote)
	cost_caption.text = LocText.translate("shared.cost")
	cost_label.text = LocText.tr_format("shared.cost_skill_points", {"cost": cost}) if not maxed else "-"
	payer_caption.text = LocText.translate("shared.paid_by")
	payer_label.text = LocText.tr_format("shared.character_shared_skill_for_all", {"character": payer_name}) \
		if shared_page else payer_name
	balance_caption.text = LocText.translate("shared.balance")
	var short := int(quote.get("shortfall", 0))
	if maxed:
		balance_label.text = LocText.tr_format("shared.points_skill_points", {"points": before})
	elif short > 0:
		balance_label.text = LocText.tr_format("shared.before_skill_points_missing_missing", {"before": before, "missing": short})
	else:
		balance_label.text = LocText.tr_format("shared.before_after_skill_points", {"before": before,
			"after": int(quote.get("points_after", before - cost))})
	var buyable := bool(quote.get("ok", false)) and not maxed
	status_label.text = note if not note.is_empty() else (status_text(quote) if not buyable else "")
	status_label.add_theme_color_override("font_color", WARN)
	balance_label.add_theme_color_override("font_color", WARN if short > 0 and not maxed else INK)
	if maximum <= 1:
		confirm_button.text = LocText.tr_format("shared.unlock_for_cost_sp", {"cost": cost})
	else:
		confirm_button.text = LocText.tr_format("shared.unlock_rank_rank_for_cost", {"rank": target, "cost": cost})
	if maxed:
		confirm_button.text = LocText.translate("shared.already_owned") if maximum <= 1 \
			else LocText.translate("skill_tree.highest_rank_reached")
	confirm_button.disabled = not buyable
	cancel_button.text = LocText.translate("prompt.cancel") if buyable else LocText.translate("prompt.back")
	MenuFocus.sync_disabled([confirm_button])
	if visible and confirm_button.disabled and is_inside_tree():
		# A refusal re-render never leaves focus on the disabled button.
		cancel_button.grab_focus()
	_layout.call_deferred()


static func effect_text(live_quote: Dictionary) -> String:
	# The player-facing effect of the purchase (next rank / unlock).
	var kind := StringName(live_quote.get("kind", &""))
	var current := int(live_quote.get("current_rank", 0))
	var maximum := int(live_quote.get("max_rank", 0))
	if kind == &"shared":
		var next := String(live_quote.get("effect_next", ""))
		var text := LocText.tr_format("skill_tree.now_effect", {"effect": LocText.translate(String(live_quote.get("effect_now", "")))}) \
			if next.is_empty() else LocText.translate(next)
		var sold := StringName(live_quote.get("passive", &""))
		if sold != &"":
			# A shared PASSIVE NODE: what the passive does once equipped.
			text += "\n" + PassiveEffectText.base_text(sold)
		return text
	if kind == &"stat":
		var effect := String(live_quote.get("effect_now", ""))
		if current >= maximum:
			return LocText.tr_format(effect, {"percent": int(live_quote.get("percent_now", 0))})
		return LocText.tr_format(effect, {"percent": int(live_quote.get("percent_next", 0))})
	return LocText.translate(String(live_quote.get("description", "")))


static func status_text(live_quote: Dictionary) -> String:
	# The localized reason a quote is not buyable (empty when it is).
	var reason := StringName(live_quote.get("reason", &""))
	match reason:
		&"":
			return ""
		&"insufficient_points":
			return LocText.tr_format("shared.not_enough_skill_points_you",
				{"points": int(live_quote.get("points_before", 0)), "cost": int(live_quote.get("cost", 0)),
					"missing": int(live_quote.get("shortfall", 0))})
		&"prerequisite":
			return LocText.tr_format("skill_tree.locked_requires_node_rank_rank",
				{"node": LocText.translate(String(live_quote.get("requires_name", ""))),
					"rank": int(live_quote.get("requires_rank", 1))})
		&"maxed":
			return LocText.translate("skill_tree.highest_rank_reached_nothing_was")
		&"owned":
			return LocText.translate("shared.you_already_own_this_nothing")
		&"retained":
			return LocText.translate("skill_tree.you_already_own_this_ultimate_from")
		&"read_only":
			return LocText.translate("skill_tree.this_progress_file_is_read")
		&"run_active":
			return LocText.translate("skill_tree.skill_trees_can_only_be")
		&"future_content":
			return LocText.translate("shared.not_available_yet_passive_equipment")
		&"stale":
			return LocText.translate("shared.offer_changed_check_new_price")
	return LocText.translate("skill_tree.this_choice_is_not_available")


func close() -> void:
	if not visible:
		return
	hide()
	quote = {}
	_armed = false


func _on_cancel() -> void:
	cancelled.emit()


func _on_confirm() -> void:
	if not visible or confirm_button.disabled or quote.is_empty():
		return
	if not _armed:
		# The opening press, a held Confirm or a double click: never a purchase.
		early_presses_ignored += 1
		return
	purchase_requests += 1
	# One request per press: disarm until the owner re-renders or closes.
	_armed = false
	_opened_at = Time.get_ticks_msec()
	purchase_requested.emit(quote.duplicate(true))


func confirm_now() -> void:
	# Tests / accessibility: the same boundary as pressing the button once the
	# dialog is armed (arming time is skipped, the held-input rule is not).
	if not Input.is_action_pressed(&"ui_accept"):
		_armed = true
	_on_confirm()


func _icon_id() -> StringName:
	var kind := StringName(quote.get("kind", &""))
	if kind == &"shared":
		return IconArt.for_shared_node(StringName(quote.get("node", &"")))
	var node_id := String(quote.get("node", ""))
	var stat := StringName(node_id.substr(node_id.find(".") + 1)) if node_id.contains(".") else &""
	return IconArt.for_tree_node(kind, stat, StringName(quote.get("passive", &"")))


func _layout() -> void:
	if box == null:
		return
	var width := (size.x - 48.0) if compact else minf(660.0, size.x - 32.0)
	box.custom_minimum_size = Vector2(width, 0)
	var column := scroll.get_child(0) as Control
	var wanted := column.get_combined_minimum_size().y + 4.0
	scroll.custom_minimum_size = Vector2(width - 28.0, minf(wanted, maxf(160.0, size.y - 72.0)))
	box.reset_size()
	box.size.x = width
	box.position = ((size - box.size) * 0.5).floor()


func _caption(parent: Control, source: String) -> Label:
	# Auto-translation is off: show the key's text at once (never a raw key);
	# _render() rewrites it in the current language.
	var label := _label(15, MUTED, LocText.translate(source))
	label.custom_minimum_size.x = 110
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	parent.add_child(label)
	return label


func _value(parent: Control, node_name: String) -> Label:
	var label := _label(17, INK)
	label.name = node_name
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(label)
	return label


func _label(font_size: int, color: Color, source: String = "") -> Label:
	var label := Label.new()
	label.text = source
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	Style.remember_font(label, font_size)
	label.add_theme_color_override("font_color", color)
	return label


func _button(source: String) -> Button:
	var button := Button.new()
	button.text = source
	button.custom_minimum_size.y = 44
	button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	Style.remember_font(button, 17)
	button.add_theme_stylebox_override("normal", _style(BRONZE, Color(0.16, 0.11, 0.07), 2))
	button.add_theme_stylebox_override("hover", _style(GOLD, Color(0.22, 0.15, 0.09), 2))
	button.add_theme_stylebox_override("focus", _style(accent, Color(0, 0, 0, 0), 3))
	button.add_theme_stylebox_override("pressed", _style(GOLD, Color(0.27, 0.18, 0.1), 2))
	button.add_theme_stylebox_override("disabled", _style(Color(0.32, 0.25, 0.18), Color(0.1, 0.08, 0.07), 2))
	button.add_theme_color_override("font_disabled_color", MUTED)
	return button


static func _style(border: Color, fill: Color, width: int) -> StyleBoxFlat:
	# Pixel look: square corners, a solid border, no anti-aliasing.
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(0)
	style.anti_aliasing = false
	style.content_margin_left = 14
	style.content_margin_right = 14
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	return style
