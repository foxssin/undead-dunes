extends Control

# ---------------------------------------------------------------------------
# OasisRewardMenu: the paused "choose ONE gift" modal of the oasis.
#
# WHO DOES WHAT (same split as upgrade_menu.gd)
# OasisController owns the modal state (RunFlow OASIS), the frozen offer
# (OasisRewardModel) and every rule; the Arena owns pausing and the music
# duck. This modal only DISPLAYS the three options it is given and emits
# (offer token, option kind) for one click. It never draws, rerolls or
# applies anything, so a redraw after a rejected click shows exactly the same
# three gifts. The controller validates the token and kind again; a stale or
# duplicate emission changes nothing.
#
# INPUT SAFETY
#   - process_mode ALWAYS: mouse and keyboard work while gameplay is paused;
#   - ARMING: clicks/Enter within ARMING_DELAY_MSEC of opening are ignored,
#     and if the fire button / accept key (Space and Enter are ui_accept) is
#     still HELD when the modal opens, nothing is accepted until it has been
#     released once. A held shot or dash key can never auto-pick a gift;
#   - selection_submitted blocks double clicks before the run answers;
#   - there is deliberately NO Escape/cancel: the pause menu's Escape request
#     is rejected by the arena while in OASIS, so a gift must be chosen;
#   - keyboard: the first enabled card gets focus, Up/Down/Tab move between
#     cards (disabled cards are skipped), Enter/Space accept.
#
# LANGUAGE AND CONTROLLER
# Option titles/lines arrive as LocText descriptors or source messages (see
# scripts/localization/loc_text.gd) and are rendered in the CURRENT language
# here. A language change re-renders the SAME stored options and token
# (refresh_texts): no reroll, no new arming, no extra present_count. Held
# controller buttons/triggers count as "held" too (GameInput). Up/Down wrap
# between enabled cards only, and PromptBars show the live buttons.
#
# LAYOUT (upgrade readability patch)
# The oasis and the inherited MUTATION menu use the shared readable frame
# (ChoiceModalLayout + ChoiceCard): oasis-cyan heading and selection, a
# PAUSED badge, compact stacked cards with an EMPTY artwork frame, left-
# aligned rows coloured by their TONE, a bounded scroll area so every card
# (also the mutation menu's fourth, Remain Human) stays reachable and the
# focused card is scrolled into view, and the live prompt footer.
# Row tones come from the option's own "tones" array (parallel to "lines";
# OasisRewardModel / MutationState already know which line is a benefit, a
# cost, a condition or context); a missing tone is neutral. card_views keeps
# the last rendered views as the structured test seam.
# The INSIGHT discovery and IDENTITY encounter menus also inherit this script
# but keep their previous plain card layout (_build_plain_cards); this patch
# does not change them.
#
# ARTWORK
# A card's empty left frame can show an optional texture by the option's
# STABLE id: `artwork` (ChoiceArtwork; defaults to
# data/ui/choice_artwork.tres) first, then the definition's own `artwork`
# (BlessingDefinition; MutationDefinition in the mutation menu). Instant
# gifts have no definition: only the table can give them art.
# ---------------------------------------------------------------------------

signal reward_chosen(offer_token: int, kind: StringName)

const ARMING_DELAY_MSEC := 350
const CARD_COUNT := 3
const PANEL_COLOR := Color(0.09, 0.055, 0.04, 1.0)
const PANEL_BORDER := Color(0.85, 0.6, 0.25, 1.0)
const CARD_COLOR := Color(0.18, 0.12, 0.07, 1.0)
const CARD_BORDER := Color(0.55, 0.4, 0.22, 1.0)
const FOCUS_COLOR := Color(0.28, 0.18, 0.09, 1.0)
const FOCUS_BORDER := Color(1.0, 0.8, 0.4, 1.0)
const DISABLED_COLOR := Color(0.12, 0.09, 0.07, 1.0)
const HEADING_COLOR := Color(0.45, 0.95, 1.0)
const INFO_COLOR := Color(1.0, 0.83, 0.49)
const TEXT_COLOR := Color(1.0, 0.94, 0.82)
const DISABLED_TEXT_COLOR := Color(0.58, 0.53, 0.46)

# Optional artwork overrides by stable option id (see ARTWORK).
@export var artwork: ChoiceArtwork

var heading: Label
var info_label: Label
var choices: Array[Button] = []
# The readable frame (null for the plain Insight/identity layout).
var layout: ChoiceModalLayout = null
# The offer currently shown: its token and the option kind per card slot.
var offer_token: int = 0
var offer_kinds: Array[StringName] = []
# The last rendered card views (readable layout only), index = card slot.
var card_views: Array[Dictionary] = []
var selection_submitted := false
# Diagnostics for validation.
var present_count: int = 0
var rejected_unarmed: int = 0
var refresh_count: int = 0
var _armed_after_msec: int = 0
var _waiting_for_release := false
# What is shown, kept for re-rendering in another language.
var heading_source: Variant = LocText.mark("oasis.oasis_offers_gift")
var info_source: Variant = LocText.mark("oasis.choose_one_gift_oasis_dries")
var shown_options: Array = []
var prompt_bar: PromptBar


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Dynamic menus can be children of CanvasLayer (not Control). Anchors
	# alone then leave the root at size zero: cards appear at the top-left,
	# and the dim/click-blocking overlay covers nothing. Fit explicitly and
	# keep this true on resize for the oasis and every inherited menu.
	_fit_viewport()
	get_viewport().size_changed.connect(_on_viewport_resized)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()
	# Rendered text only: the script translates, the labels must not again.
	heading.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	info_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	for button in choices:
		button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	if layout != null:
		# Navigate on the left, Confirm (and Back where offered) on the right;
		# the reserved middle slot stays empty.
		var entries := _prompt_entries()
		layout.set_prompts(entries.slice(0, 1), entries.slice(1))
		prompt_bar = layout.prompt_bar
	else:
		prompt_bar = PromptBar.new()
		prompt_bar.set_entries(_prompt_entries())
		choices[choices.size() - 1].add_sibling(prompt_bar)
	if artwork == null:
		artwork = ChoiceArtwork.load_default()
	_render_static()
	hide()
	GameLocale.locale_changed.connect(_on_locale_changed)
	# Hover/arrow-key blips only (programmatic grab_focus stays silent). The
	# open chime and the accepted-gift sounds are played by the controller.
	GameAudio.connect_ui_sounds(self)


func _exit_tree() -> void:
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)
	var viewport := get_viewport()
	if viewport != null and viewport.size_changed.is_connected(_on_viewport_resized):
		viewport.size_changed.disconnect(_on_viewport_resized)


func _prompt_entries() -> Array:
	# Overridden by menus that also allow Back (Insight discoveries).
	return [[GameInput.PROMPT_NAVIGATE, LocText.mark("prompt.choose")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("prompt.confirm")]]


func _fit_viewport() -> void:
	# Manual viewport sizing uses equal anchors, so Godot will not override
	# size again after _ready(). The children still use full-rect anchors.
	set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	position = Vector2.ZERO
	size = get_viewport_rect().size


func _on_viewport_resized() -> void:
	# Layout only: never re-presents, re-arms, redraws the offer or chooses.
	_fit_viewport()
	if layout != null:
		layout.update_responsive()


func _process(_delta: float) -> void:
	# Release detection for INPUT SAFETY (Always mode: runs while paused).
	if _waiting_for_release and not _confirm_input_held():
		_waiting_for_release = false


func present(options: Array, token: int) -> void:
	# options: OasisRewardModel.options (kind, title, lines, tones, enabled).
	selection_submitted = false
	offer_token = token
	present_count += 1
	shown_options = options.duplicate()
	var first_available := _render_options()
	_render_static()
	show()
	if layout != null:
		layout.update_responsive()
	# Focus links need visible controls (hidden ones are skipped).
	MenuFocus.link_vertical(choices)
	_armed_after_msec = Time.get_ticks_msec() + ARMING_DELAY_MSEC
	_waiting_for_release = _confirm_input_held()
	if first_available != null:
		first_available.grab_focus()


func refresh_texts() -> void:
	# Re-render the SAME stored options in the current language. Never
	# re-arms, never changes the token and never counts as a new present.
	if not visible:
		_render_static()
		return
	refresh_count += 1
	var had_focus: Control = get_viewport().gui_get_focus_owner()
	var first_available := _render_options()
	_render_static()
	if (had_focus == null or not had_focus.is_visible_in_tree()) and first_available != null:
		first_available.grab_focus()


func _on_locale_changed(_locale: String) -> void:
	refresh_texts()


func _render_static() -> void:
	if heading != null:
		heading.text = LocText.render(heading_source)
	if info_label != null:
		info_label.text = LocText.render(info_source)
		if layout != null:
			info_label.visible = not info_label.text.is_empty()
	if layout != null:
		layout.paused_badge.text = LocText.translate("pause.paused")


func _render_options() -> Button:
	offer_kinds.clear()
	card_views.clear()
	var first_available: Button = null
	for index in range(choices.size()):
		var button := choices[index]
		if index >= shown_options.size():
			button.disabled = true
			button.hide()
			continue
		var option: Dictionary = shown_options[index]
		offer_kinds.append(StringName(option.get("kind", &"")))
		button.show()
		# A disabled gift stays visible so the player can read why.
		button.disabled = selection_submitted or not bool(option.get("enabled", false))
		if button is ChoiceCard:
			var card := button as ChoiceCard
			var view := card_view(option, not button.disabled)
			card_views.append(view)
			card.set_view(view)
			card.set_artwork(artwork.texture_for(StringName(option.get("kind", &"")), _definition_artwork(option)))
		else:
			button.text = _card_text(option)
		if first_available == null and not button.disabled:
			first_available = button
	MenuFocus.sync_disabled(choices)
	MenuFocus.link_vertical(choices)
	if layout != null:
		layout.queue_fit()
	return first_available


func card_view(option: Dictionary, enabled: bool) -> Dictionary:
	# The ChoiceCard view of one option, rendered in the current language.
	# Tones come from the option itself (see LAYOUT); the first benefit row is
	# the emphasized primary line.
	var lines: Array = option.get("lines", [])
	var tones: Array = option.get("tones", [])
	var rows: Array = []
	var primary_set := false
	for index in range(lines.size()):
		var tone := StringName(tones[index]) if index < tones.size() else ChoiceCard.TONE_NEUTRAL
		var primary := not primary_set and tone == ChoiceCard.TONE_GOOD
		if primary:
			primary_set = true
		rows.append({"text": LocText.render(lines[index]), "tone": tone, "primary": primary})
	return {"id": StringName(option.get("kind", &"")), "title": LocText.render(option.get("title", "")),
		"badge": LocText.render(option.get("badge", "")), "rank": "", "rows": rows, "enabled": enabled}


func _definition_artwork(option: Dictionary) -> Texture2D:
	# The option's own optional artwork (blessing cards); overridden by the
	# mutation menu. Instant gifts have none.
	var blessing: Variant = option.get("blessing", null)
	if blessing is BlessingDefinition:
		return (blessing as BlessingDefinition).artwork
	return null


func get_panel() -> Control:
	# The panel whose size the layout checks measure.
	if layout != null:
		return layout.get_panel()
	return choices[0].get_parent().get_parent().get_parent()


func is_armed() -> bool:
	return Time.get_ticks_msec() >= _armed_after_msec and not _waiting_for_release


func _card_text(option: Dictionary) -> String:
	var lines := PackedStringArray()
	lines.append(LocText.render(option.get("title", "")))
	for line: Variant in option.get("lines", PackedStringArray()):
		lines.append(LocText.render(line))
	return "\n".join(lines)


func _choose(slot: int) -> void:
	# Guard double clicks before emitting: the controller may close the modal
	# or open the upgrade menu inside this very call.
	if selection_submitted or slot < 0 or slot >= offer_kinds.size() or choices[slot].disabled:
		return
	if not is_armed():
		rejected_unarmed += 1
		return
	selection_submitted = true
	for button in choices:
		button.disabled = true
	reward_chosen.emit(offer_token, offer_kinds[slot])


func _confirm_input_held() -> bool:
	# Mouse button, ui_accept and every gameplay button (attack, dash,
	# interact) on keyboard OR the active controller (see GameInput).
	return GameInput.is_confirm_or_attack_held()


# ------------------------------------------------------------------ build --

func _build() -> void:
	_build_readable(CARD_COUNT, ChoiceModalLayout.OASIS_CYAN)


func _build_readable(card_count: int, accent: Color) -> void:
	# The shared readable frame (see LAYOUT). Card nodes keep the old names.
	var names := PackedStringArray()
	for index in range(card_count):
		names.append("Choice%d" % (index + 1))
	layout = ChoiceModalLayout.build(self, names, accent, "Panel")
	heading = layout.heading
	heading.add_theme_color_override("font_color", accent)
	info_label = layout.info_label
	for index in range(layout.cards.size()):
		var card := layout.cards[index]
		# bind() supplies the card SLOT; _choose() maps it to the offer kind.
		card.pressed.connect(_choose.bind(index))
		choices.append(card)


func _build_plain_cards() -> void:
	# The previous plain layout, kept unchanged for the Insight discovery and
	# identity encounter menus (outside the readability patch).
	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.72)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var center := CenterContainer.new()
	center.name = "CenterContainer"
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.add_theme_stylebox_override("panel", _style(PANEL_COLOR, PANEL_BORDER, 2, 12))
	center.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["margin_left", "margin_right"]:
		margin.add_theme_constant_override(side, 18)
	for side in ["margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 14)
	panel.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	margin.add_child(column)
	heading = Label.new()
	heading.name = "Heading"
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size.x = 500
	heading.add_theme_font_size_override("font_size", 26)
	heading.add_theme_color_override("font_color", HEADING_COLOR)
	column.add_child(heading)
	info_label = Label.new()
	info_label.name = "Info"
	info_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info_label.custom_minimum_size.x = 500
	info_label.add_theme_font_size_override("font_size", 15)
	info_label.add_theme_color_override("font_color", INFO_COLOR)
	column.add_child(info_label)
	for index in range(CARD_COUNT):
		var button := Button.new()
		button.name = "Choice%d" % (index + 1)
		button.custom_minimum_size = Vector2(500, 78)
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		button.add_theme_font_size_override("font_size", 15)
		button.add_theme_color_override("font_color", TEXT_COLOR)
		button.add_theme_color_override("font_focus_color", TEXT_COLOR)
		button.add_theme_color_override("font_hover_color", TEXT_COLOR)
		button.add_theme_color_override("font_pressed_color", TEXT_COLOR)
		button.add_theme_color_override("font_disabled_color", DISABLED_TEXT_COLOR)
		button.add_theme_stylebox_override("normal", _style(CARD_COLOR, CARD_BORDER, 1, 6))
		var focus := _style(FOCUS_COLOR, FOCUS_BORDER, 2, 6)
		button.add_theme_stylebox_override("focus", focus)
		button.add_theme_stylebox_override("hover", focus)
		button.add_theme_stylebox_override("pressed", focus)
		button.add_theme_stylebox_override("disabled", _style(DISABLED_COLOR, CARD_BORDER.darkened(0.4), 1, 6))
		# bind() supplies the card SLOT; _choose() maps it to the offer kind.
		button.pressed.connect(_choose.bind(index))
		column.add_child(button)
		choices.append(button)


static func _style(color: Color, border: Color, width: int, radius: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(radius)
	style.content_margin_left = 10.0
	style.content_margin_right = 10.0
	style.content_margin_top = 6.0
	style.content_margin_bottom = 6.0
	return style
