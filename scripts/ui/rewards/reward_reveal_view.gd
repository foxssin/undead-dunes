class_name RewardRevealView
extends Control

# ---------------------------------------------------------------------------
# RewardRevealView: the paused reward reveal (Reward Presentation). It only
# DISPLAYS a view model (RewardPresentationModel.chest_view / unlock_view) and
# reports two inputs; RewardRevealController owns the flow, the queue, the
# timeline, the cues and every decision. Nothing here grants anything.
#
#   Dim       the real, frozen gameplay behind, darkened (no blur chain)
#   Panel     dark basalt/charcoal-brown, thin aged-bronze STEPPED frame with
#             small carved corner ornaments and a warm gold top highlight
#             (RevealPanel._draw: a handful of rects, no textures)
#     Eyebrow   small context ("BOSS REWARD", "WORLD UNLOCKED")
#     Title     large gold title ("RELIC UNCOVERED", "NECROPOLIS")
#     Badge     "IN DEVELOPMENT" (only for an unready world)
#     Hero      the ONE large reserved art slot (RewardArtSlot; empty frame
#               while no Texture2D is assigned) with a bounded glow + motes
#     Subtitle  the reason ("The Gravebound Pursuer has fallen.")
#     Notes     short factual lines ("Unlocked for a future update.")
#     Cards     reward cards (chest) in a bounded, reflowing, scrolling area:
#               NOT buttons, never focusable, never hoverable
#     Related   the bundled achievement strip (small art slot + line)
#     Hint      "More rewards remain in this chest. Open it again."
#     Footer    ONE large Continue button + the live prompt bar
#
# INPUT (see RewardRevealController for the semantics)
#   primary_pressed  the Continue button (mouse, Enter/Space, pad A on the
#                    focused button) or a fresh `interact` press (E)
#   cancel_pressed   Escape / pad B / pad Start (Skip while revealing; ignored
#                    afterwards). Consumed in _input before the pause overlay,
#                    which would refuse the toggle in REVEAL anyway.
# ARMING: nothing is accepted within ARMING_DELAY_MSEC of present()/rearm()
# and, if a confirm/attack/interact/mouse button is HELD at that moment, not
# before it was released once (GameInput.is_confirm_or_attack_held). Echoes
# never count. The press that opened the chest therefore can neither Skip
# nor Continue, and the press that skipped cannot also Continue.
#
# LAYOUT (adaptive, every resize and content change)
# text_scale like ChoiceModalLayout (1.0 on 1280x720/1920x1080, up to 1.35 on a
# 640x480 window's 1280x960 canvas). The panel is centred and never leaves the
# logical canvas minus OUTER_MARGIN: when content is tall the hero slot
# shrinks first (down to HERO_MIN), then the card area scrolls (bounded).
# The hero slot keeps its reserved square size with or without a texture.
# ---------------------------------------------------------------------------

signal primary_pressed
signal cancel_pressed

const Model := preload("res://scripts/rewards/reward_presentation_model.gd")
const Queue := preload("res://scripts/rewards/reward_presentation_queue.gd")

const ARMING_DELAY_MSEC := 300
const REARM_DELAY_MSEC := 200
const OUTER_MARGIN := 12.0
const PANEL_WIDTH := 760.0
const HERO_CHEST := 168.0
const HERO_UNLOCK := 176.0
const HERO_MIN := 96.0
const CARD_ICON := 52.0
const RELATED_ICON := 44.0
const CARD_MIN_WIDTH := 300.0
const CARD_GAP := 12.0
const MIN_SCROLL := 84.0
const MAX_TEXT_SCALE := 1.35
const SCROLL_STEP := 48.0

const EYEBROW_SIZE := 15
const TITLE_SIZE := 38
const BADGE_SIZE := 14
const SUBTITLE_SIZE := 17
const NOTE_SIZE := 15
const CARD_TITLE_SIZE := 18
const CARD_LINE_SIZE := 15
const HINT_SIZE := 15
const BUTTON_SIZE := 22
const PROMPT_SIZE := 15
const PROMPT_GLYPH := 24.0

const DIM_COLOR := Color(0.0, 0.0, 0.0, 0.66)
const PANEL_COLOR := Color(0.085, 0.07, 0.06, 0.98)
const BRONZE := Color(0.55, 0.4, 0.22, 1.0)
const BRONZE_DARK := Color(0.28, 0.2, 0.12, 1.0)
const GOLD := Color(1.0, 0.82, 0.46, 1.0)
const EYEBROW_COLOR := Color(0.82, 0.66, 0.42, 1.0)
const TEXT_COLOR := Color(1.0, 0.94, 0.82, 1.0)
const NOTE_COLOR := Color(0.88, 0.8, 0.66, 1.0)
const GOOD_COLOR := Color(0.62, 0.95, 0.5, 1.0)
const WARN_COLOR := Color(1.0, 0.66, 0.4, 1.0)
const CARD_COLOR := Color(0.13, 0.1, 0.075, 1.0)
const CARD_BORDER := Color(0.42, 0.3, 0.17, 1.0)
const BADGE_COLOR := Color(0.2, 0.14, 0.09, 1.0)
const BUTTON_COLOR := Color(0.22, 0.15, 0.08, 1.0)
const BUTTON_FOCUS := Color(0.34, 0.22, 0.1, 1.0)


class RevealPanel extends PanelContainer:
	# The basalt panel with its stepped bronze frame and corner ornaments,
	# drawn over the flat background and under the content (no texture).
	var step: float = 4.0

	func _draw() -> void:
		var area := Rect2(Vector2.ZERO, size)
		var s := step
		# Outer stepped frame: two offset bands give pixel-stepped corners.
		draw_rect(Rect2(Vector2(s, 0.0), Vector2(area.size.x - 2.0 * s, 2.0)), BRONZE)
		draw_rect(Rect2(Vector2(s, area.size.y - 2.0), Vector2(area.size.x - 2.0 * s, 2.0)), BRONZE_DARK)
		draw_rect(Rect2(Vector2(0.0, s), Vector2(2.0, area.size.y - 2.0 * s)), BRONZE)
		draw_rect(Rect2(Vector2(area.size.x - 2.0, s), Vector2(2.0, area.size.y - 2.0 * s)), BRONZE_DARK)
		for corner in [Vector2(0.0, 0.0), Vector2(area.size.x - s, 0.0), Vector2(0.0, area.size.y - s),
				Vector2(area.size.x - s, area.size.y - s)]:
			draw_rect(Rect2(corner + Vector2(s * 0.5 - 1.0, s * 0.5 - 1.0), Vector2(2.0, 2.0)), BRONZE)
		# Inner hairline and a warm top highlight.
		draw_rect(Rect2(Vector2(s + 2.0, s + 2.0), area.size - Vector2(2.0 * s + 4.0, 2.0 * s + 4.0)), Color(BRONZE, 0.35), false, 1.0)
		draw_rect(Rect2(Vector2(2.0 * s, 2.0), Vector2(area.size.x - 4.0 * s, 1.0)), Color(GOLD, 0.45))
		# Restrained carved corner ornaments: a small stepped L with a gold pip.
		var arm := s * 4.0
		for corner_index in range(4):
			var flip_x := corner_index % 2 == 1
			var flip_y := corner_index >= 2
			var origin := Vector2(area.size.x - s * 2.0 if flip_x else s * 2.0, area.size.y - s * 2.0 if flip_y else s * 2.0)
			var dir := Vector2(-1.0 if flip_x else 1.0, -1.0 if flip_y else 1.0)
			draw_rect(_span(origin, Vector2(dir.x * arm, dir.y * 2.0)), BRONZE)
			draw_rect(_span(origin, Vector2(dir.x * 2.0, dir.y * arm)), BRONZE)
			draw_rect(_span(origin + dir * s, Vector2(dir.x * arm * 0.5, dir.y * 2.0)), BRONZE_DARK)
			draw_rect(_span(origin + dir * s, Vector2(dir.x * 2.0, dir.y * arm * 0.5)), BRONZE_DARK)
			draw_rect(_span(origin + dir * (s * 2.0), Vector2(dir.x * 3.0, dir.y * 3.0)), GOLD)

	static func _span(origin: Vector2, extent: Vector2) -> Rect2:
		return Rect2(origin, extent).abs()


class RewardCard extends PanelContainer:
	# One reward card: icon slot + title + lines. NOT a button: no focus, no
	# hover, no click.
	var icon_slot: RewardArtSlot
	var title_label: Label
	var lines_box: VBoxContainer

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		focus_mode = Control.FOCUS_NONE
		var style := StyleBoxFlat.new()
		style.bg_color = CARD_COLOR
		style.border_color = CARD_BORDER
		style.set_border_width_all(1)
		style.set_corner_radius_all(2)
		style.content_margin_left = 10.0
		style.content_margin_right = 10.0
		style.content_margin_top = 8.0
		style.content_margin_bottom = 8.0
		add_theme_stylebox_override("panel", style)
		var row := HBoxContainer.new()
		row.name = "Row"
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_theme_constant_override("separation", 10)
		add_child(row)
		icon_slot = RewardArtSlot.new()
		icon_slot.name = "Icon"
		row.add_child(icon_slot)
		var column := VBoxContainer.new()
		column.name = "Text"
		column.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		column.alignment = BoxContainer.ALIGNMENT_CENTER
		column.add_theme_constant_override("separation", 2)
		row.add_child(column)
		title_label = RewardRevealView.make_label("Title", GOLD)
		column.add_child(title_label)
		lines_box = VBoxContainer.new()
		lines_box.name = "Lines"
		lines_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lines_box.add_theme_constant_override("separation", 1)
		column.add_child(lines_box)


var dim: ColorRect
var panel: PanelContainer
var margin: MarginContainer
var column: VBoxContainer
var eyebrow: Label
var title: Label
var badge_row: CenterContainer
var badge: Label
var hero_row: CenterContainer
var hero: RewardArtSlot
var subtitle: Label
var notes: Label
var scroll: ScrollContainer
var cards_box: HFlowContainer
var cards: Array[RewardCard] = []
var related_row: HBoxContainer
var related_icon: RewardArtSlot
var related_label: Label
var hint: Label
var footer: VBoxContainer
var continue_button: Button
var prompt_bar: PromptBar

var artwork: RewardArtwork
var text_scale: float = 1.0
var card_width: float = CARD_MIN_WIDTH
var hero_side: float = HERO_CHEST
# The view model currently shown (re-rendered on a language change).
var view: Dictionary = {}
var revealing := false
var card_times := PackedFloat32Array()
# Diagnostics for validation.
var present_count: int = 0
var refresh_count: int = 0
var rejected_unarmed: int = 0
var echo_refusals: int = 0
var fit_count: int = 0
var _armed_after_msec: int = 0
var _waiting_for_release := false
var _raw_held_actions: Dictionary = {}
var _fit_queued := false


func _ready() -> void:
	name = "RewardRevealView"
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	_fit_viewport()
	get_viewport().size_changed.connect(_on_viewport_resized)
	if artwork == null:
		artwork = RewardArtwork.load_default()
	_build()
	hide()
	GameLocale.locale_changed.connect(_on_locale_changed)
	GameInput.active_controller_lost.connect(_on_controller_lost)
	GameAudio.connect_ui_sounds(self)


func _exit_tree() -> void:
	if GameInput.active_controller_lost.is_connected(_on_controller_lost):
		GameInput.active_controller_lost.disconnect(_on_controller_lost)
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)
	var viewport := get_viewport()
	if viewport != null and viewport.size_changed.is_connected(_on_viewport_resized):
		viewport.size_changed.disconnect(_on_viewport_resized)


# ------------------------------------------------------------------ public --

func present(model: Dictionary) -> void:
	# Show a NEW view model (one queue entry). Arms the input gate.
	view = model.duplicate()
	revealing = true
	present_count += 1
	_render()
	show()
	update_responsive()
	fit_now()
	apply_time(0.0)
	_link_focus()
	continue_button.grab_focus()
	arm(ARMING_DELAY_MSEC)


func set_artwork(table: RewardArtwork) -> void:
	# Swap the art table (validation: an in-memory table with test textures;
	# null restores the shared default). Re-renders the SAME entry: no new
	# present, no re-arm, no cue. The shared resource is never modified.
	artwork = table if table != null else RewardArtwork.load_default()
	if not view.is_empty():
		_render()
		queue_fit()


func set_continue_label(source: String) -> void:
	# The controller re-evaluates "Continue" / "Continue to upgrade" live.
	if String(view.get("continue", "")) == source:
		return
	view["continue"] = source
	_render_footer()


func finish_reveal() -> void:
	# The reveal is complete (natural end or Skip): the button becomes
	# Continue. The controller then applies its final time (all faded in).
	revealing = false
	_render_footer()


func rearm() -> void:
	arm(REARM_DELAY_MSEC)


func arm(delay_msec: int) -> void:
	_armed_after_msec = Time.get_ticks_msec() + maxi(0, delay_msec)
	_waiting_for_release = _has_held_action()


func is_armed() -> bool:
	return Time.get_ticks_msec() >= _armed_after_msec and not _waiting_for_release


func is_waiting_for_release() -> bool:
	return _waiting_for_release


func close() -> void:
	# Hide and drop every texture reference of the shown entry.
	view = {}
	revealing = false
	if hero != null:
		hero.set_texture(null)
		hero.set_light(0.0)
	if related_icon != null:
		related_icon.set_texture(null)
	for card in cards:
		card.icon_slot.set_texture(null)
	hide()


func apply_time(seconds: float) -> void:
	# The modal-owned timeline (RewardPresentationModel TIMING): fades and
	# the hero light. Called only by the controller while it owns the flow.
	if view.is_empty():
		return
	var buildup := float(view.get("buildup", Model.CHEST_BUILDUP_SECONDS))
	panel.modulate.a = clampf(seconds / Model.INTRO_SECONDS, 0.0, 1.0)
	hero.set_light(Model.light_at(seconds, buildup))
	hero.set_time(seconds)
	for index in range(cards.size()):
		var card := cards[index]
		if not card.visible:
			continue
		var start := card_times[index] if index < card_times.size() else 0.0
		card.modulate.a = clampf((seconds - start) / Model.CARD_FADE_SECONDS, 0.0, 1.0)
	var late := clampf((seconds - buildup) / 0.3, 0.0, 1.0)
	for control: Control in [subtitle, notes, related_row, hint]:
		control.modulate.a = late


func get_panel() -> PanelContainer:
	return panel


func visible_cards() -> Array[RewardCard]:
	var result: Array[RewardCard] = []
	for card in cards:
		if card.visible:
			result.append(card)
	return result


func rendered_text() -> String:
	# Every visible text in reading order (validation; the HUD toast's role).
	var parts := PackedStringArray()
	for label: Label in [eyebrow, title, badge, subtitle, notes]:
		if label.visible and not label.text.is_empty():
			parts.append(label.text)
	for card in visible_cards():
		parts.append(card.title_label.text)
		for child in card.lines_box.get_children():
			var line := child as Label
			if line != null and line.visible:
				parts.append(line.text)
	for label: Label in [related_label, hint]:
		if label.is_visible_in_tree() and not label.text.is_empty():
			parts.append(label.text)
	parts.append(continue_button.text)
	return "\n".join(parts)


func is_scrolling() -> bool:
	return scroll.custom_minimum_size.y + 0.5 < cards_box.get_combined_minimum_size().y


# ------------------------------------------------------------------- input --

func _process(_delta: float) -> void:
	if _waiting_for_release and not _has_held_action():
		_waiting_for_release = false


func _has_held_action() -> bool:
	return not _raw_held_actions.is_empty() or GameInput.is_confirm_or_attack_held()


func _observe_release_gate(event: InputEvent) -> void:
	# Device-mode changes rebuild InputMap during this very press and can
	# clear its action state. Retain the physical press until its release,
	# including the opening event observed while this view is still hidden.
	var key := ""
	if event is InputEventKey:
		var button := event as InputEventKey
		key = "key:%d" % (button.physical_keycode if button.physical_keycode != 0 else button.keycode)
	elif event is InputEventJoypadButton:
		key = "pad:%d:%d" % [event.device, (event as InputEventJoypadButton).button_index]
	elif event is InputEventMouseButton:
		key = "mouse:%d" % (event as InputEventMouseButton).button_index
	if key.is_empty():
		return
	if not event.is_pressed():
		_raw_held_actions.erase(key)
		return
	var relevant := event.is_action(&"ui_accept")
	for action: StringName in GameInput.GAMEPLAY_ACTIONS:
		relevant = relevant or event.is_action(action)
	if relevant and not event.is_echo() and _raw_held_actions.size() < 32:
		_raw_held_actions[key] = true


func _on_controller_lost(device: int) -> void:
	for key: String in _raw_held_actions.keys():
		if key.begins_with("pad:%d:" % device):
			_raw_held_actions.erase(key)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_raw_held_actions.clear()


func _input(event: InputEvent) -> void:
	_observe_release_gate(event)
	# Escape / B / Start (see INPUT) and card-area scrolling, before the pause
	# overlay and the GUI focus navigation.
	if not visible or view.is_empty():
		return
	var cancel := event.is_action_pressed(&"ui_cancel") or event.is_action_pressed(GameInput.PAUSE_ACTION)
	if cancel:
		GameInput.observe_input(event)
		get_viewport().set_input_as_handled()
		if event.is_echo():
			echo_refusals += 1
			return
		cancel_pressed.emit()
		return
	if is_scrolling():
		var up := event.is_action_pressed(&"ui_up", true)
		var down := event.is_action_pressed(&"ui_down", true)
		if up or down:
			scroll.scroll_vertical += int(roundf(SCROLL_STEP * text_scale)) * (-1 if up else 1)
			get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	# `interact` (E by default) also confirms, after a release (see ARMING).
	# Pad A reaches the focused button as ui_accept first.
	if not visible or view.is_empty() or not event.is_action_pressed(&"interact", true):
		return
	get_viewport().set_input_as_handled()
	if event.is_echo():
		echo_refusals += 1
		return
	_primary()


func _on_button_pressed() -> void:
	_primary()


func _primary() -> void:
	if not is_armed():
		rejected_unarmed += 1
		return
	primary_pressed.emit()


# ------------------------------------------------------------------ render --

func _on_locale_changed(_locale: String) -> void:
	# Re-render the SAME view (no new present, no re-arm, no replayed cue).
	if view.is_empty():
		return
	refresh_count += 1
	_render()
	queue_fit()


func _render() -> void:
	eyebrow.text = LocText.render(view.get("eyebrow", ""))
	var heading := LocText.render(view.get("title", ""))
	title.text = heading.to_upper()
	var badge_text := LocText.render(view.get("badge", ""))
	badge.text = badge_text
	badge_row.visible = not badge_text.is_empty()
	var hero_texture := artwork.texture_for(StringName(view.get("hero_art_key", &"")), _texture(view.get("hero_definition_art", null)))
	hero.set_texture(hero_texture)
	hero.set_motes(true)
	var subtitle_text := LocText.render(view.get("subtitle", ""))
	subtitle.text = subtitle_text
	subtitle.visible = not subtitle_text.is_empty()
	var notes_text := LocText.render(view.get("notes", []))
	notes.text = notes_text
	notes.visible = not notes_text.is_empty()
	_render_cards()
	var related: Array = view.get("related", [])
	related_row.visible = not related.is_empty()
	if not related.is_empty():
		var item: Dictionary = related[0]
		related_icon.set_texture(artwork.texture_for(StringName(item.get("art_key", &"")), _texture(item.get("icon", null))))
		var lines := PackedStringArray()
		for raw: Variant in related:
			lines.append(LocText.render(Model.related_line(raw as Dictionary)))
		related_label.text = "\n".join(lines)
	else:
		related_icon.set_texture(null)
		related_label.text = ""
	var hint_text := LocText.render(view.get("hint", ""))
	hint.text = hint_text
	hint.visible = not hint_text.is_empty()
	_render_footer()


func _render_cards() -> void:
	var models: Array = view.get("cards", [])
	while cards.size() < models.size():
		var card := RewardCard.new()
		card.name = "Card%d" % (cards.size() + 1)
		cards_box.add_child(card)
		cards.append(card)
	for index in range(cards.size()):
		var card := cards[index]
		if index >= models.size():
			card.visible = false
			card.icon_slot.set_texture(null)
			continue
		var model: Dictionary = models[index]
		card.visible = true
		card.title_label.text = LocText.render(model.get("title", ""))
		var lines: Array = model.get("lines", [])
		var labels := card.lines_box.get_children()
		for line_index in range(maxi(lines.size(), labels.size())):
			var label: Label = null
			if line_index < labels.size():
				label = labels[line_index] as Label
			else:
				label = make_label("Line%d" % (line_index + 1), TEXT_COLOR)
				card.lines_box.add_child(label)
			if line_index >= lines.size():
				label.visible = false
				continue
			label.visible = true
			label.text = LocText.render(lines[line_index])
			var tone := StringName(model.get("tone", Model.TONE_INFO))
			var color := TEXT_COLOR
			if line_index == lines.size() - 1 and tone == Model.TONE_WARN:
				color = WARN_COLOR
			elif line_index == 0 and tone == Model.TONE_GOOD:
				color = GOOD_COLOR
			label.add_theme_color_override("font_color", color)
		card.icon_slot.set_texture(artwork.texture_for(StringName(model.get("art_key", &"")), _texture(model.get("definition_art", null))))
	card_times = Model.card_times(models.size(), float(view.get("buildup", Model.CHEST_BUILDUP_SECONDS)))
	scroll.visible = not models.is_empty()
	_size_cards()


func _render_footer() -> void:
	if continue_button == null:
		return
	var verb := LocText.mark("pursuer.skip") if revealing else String(view.get("continue", LocText.mark("prompt.continue")))
	continue_button.text = LocText.translate(verb)
	prompt_bar.set_entries([[GameInput.PROMPT_CONFIRM, verb]])


static func _texture(value: Variant) -> Texture2D:
	return value as Texture2D if value is Texture2D else null


# ------------------------------------------------------------------ layout --

func _fit_viewport() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	position = Vector2.ZERO
	size = get_viewport_rect().size


func _on_viewport_resized() -> void:
	# Layout only: never re-presents, re-arms or restarts the timeline.
	_fit_viewport()
	update_responsive()


func update_responsive() -> void:
	if panel == null or not is_inside_tree():
		return
	var logical := get_viewport_rect().size
	var viewport := get_viewport()
	var physical := logical
	if viewport is Window:
		physical = Vector2((viewport as Window).size)
	var shrink := physical.y / maxf(logical.y, 1.0) if physical.y > 0.0 else 1.0
	text_scale = clampf(minf(1.0 / maxf(shrink, 0.01), logical.y / 720.0), 1.0, MAX_TEXT_SCALE)
	var s := text_scale
	var side := int(roundf(28.0 * s))
	var top := int(roundf(20.0 * s))
	margin.add_theme_constant_override("margin_left", side)
	margin.add_theme_constant_override("margin_right", side)
	margin.add_theme_constant_override("margin_top", top)
	margin.add_theme_constant_override("margin_bottom", top)
	column.add_theme_constant_override("separation", int(roundf(8.0 * s)))
	(panel as RevealPanel).step = roundf(4.0 * s)
	_font(eyebrow, EYEBROW_SIZE)
	_font(title, TITLE_SIZE)
	_font(badge, BADGE_SIZE)
	_font(subtitle, SUBTITLE_SIZE)
	_font(notes, NOTE_SIZE)
	_font(related_label, NOTE_SIZE)
	_font(hint, HINT_SIZE)
	continue_button.add_theme_font_size_override("font_size", roundi(BUTTON_SIZE * s))
	continue_button.custom_minimum_size = Vector2(roundf(260.0 * s), roundf(46.0 * s))
	if prompt_bar.font_size != roundi(PROMPT_SIZE * s):
		prompt_bar.font_size = roundi(PROMPT_SIZE * s)
		prompt_bar.glyph_height = roundf(PROMPT_GLYPH * s)
		prompt_bar.set_entries(prompt_bar.entries)
	related_icon.set_side(roundf(RELATED_ICON * s))
	var panel_width := minf(roundf(PANEL_WIDTH * s), logical.x - 2.0 * OUTER_MARGIN)
	var content := panel_width - 2.0 * float(side)
	for label: Label in [eyebrow, title, subtitle, notes, hint]:
		label.custom_minimum_size.x = content
	related_label.custom_minimum_size.x = maxf(1.0, content - related_icon.outer_size() - 12.0 * s)
	var columns := 2 if content >= 2.0 * CARD_MIN_WIDTH * s + CARD_GAP * s else 1
	card_width = floorf((content - CARD_GAP * s * float(columns - 1) - (16.0 * s if columns > 1 else 0.0)) / float(columns))
	cards_box.add_theme_constant_override("h_separation", int(roundf(CARD_GAP * s)))
	cards_box.add_theme_constant_override("v_separation", int(roundf(CARD_GAP * s * 0.75)))
	scroll.custom_minimum_size.x = content
	_size_cards()
	queue_fit()


func _font(label: Label, base: int) -> void:
	label.add_theme_font_size_override("font_size", roundi(float(base) * text_scale))


func _size_cards() -> void:
	var s := text_scale
	var text_width := maxf(1.0, card_width - roundf(CARD_ICON * s) - 2.0 * RewardArtSlot.BORDER - 20.0 - 10.0)
	for card in cards:
		card.custom_minimum_size.x = card_width
		card.icon_slot.set_side(roundf(CARD_ICON * s))
		card.title_label.add_theme_font_size_override("font_size", roundi(CARD_TITLE_SIZE * s))
		card.title_label.custom_minimum_size.x = text_width
		ChoiceCard.prime_wrap_width(card.title_label, text_width)
		for child in card.lines_box.get_children():
			var label := child as Label
			label.add_theme_font_size_override("font_size", roundi(CARD_LINE_SIZE * s))
			label.custom_minimum_size.x = text_width
			ChoiceCard.prime_wrap_width(label, text_width)


func queue_fit() -> void:
	if _fit_queued:
		return
	_fit_queued = true
	_fit.call_deferred()


func fit_now() -> void:
	_fit_queued = true
	_fit()


func _fit() -> void:
	# See LAYOUT: hero first, then the bounded card scroll; then centre.
	_fit_queued = false
	if panel == null or not is_inside_tree():
		return
	fit_count += 1
	var logical := get_viewport_rect().size
	var s := text_scale
	var limit := logical.y - 2.0 * OUTER_MARGIN
	var full_hero := (HERO_CHEST if StringName(view.get("kind", &"")) == Queue.KIND_CHEST else HERO_UNLOCK) * s
	hero.set_side(full_hero)
	var cards_height := cards_box.get_combined_minimum_size().y
	scroll.custom_minimum_size.y = ceilf(cards_height) if scroll.visible else 0.0
	var need := panel.get_combined_minimum_size().y
	if need > limit:
		hero.set_side(maxf(HERO_MIN * s, full_hero - (need - limit)))
		need = panel.get_combined_minimum_size().y
	if need > limit and scroll.visible:
		var excess := need - limit
		scroll.custom_minimum_size.y = ceilf(maxf(minf(MIN_SCROLL * s, cards_height), cards_height - excess))
	hero_side = hero.side
	panel.size = panel.get_combined_minimum_size()
	panel.position = Vector2(maxf(0.0, floorf((logical.x - panel.size.x) * 0.5)),
		maxf(0.0, floorf((logical.y - panel.size.y) * 0.5)))


# ------------------------------------------------------------------- build --

func _build() -> void:
	dim = ColorRect.new()
	dim.name = "Dim"
	dim.color = DIM_COLOR
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var reveal_panel := RevealPanel.new()
	panel = reveal_panel
	panel.name = "Panel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL_COLOR
	style.set_border_width_all(0)
	style.set_corner_radius_all(0)
	panel.add_theme_stylebox_override("panel", style)
	add_child(panel)
	margin = MarginContainer.new()
	margin.name = "Margin"
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(margin)
	column = VBoxContainer.new()
	column.name = "Column"
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	margin.add_child(column)
	eyebrow = make_label("Eyebrow", EYEBROW_COLOR, true)
	column.add_child(eyebrow)
	title = make_label("Title", GOLD, true)
	column.add_child(title)
	badge_row = CenterContainer.new()
	badge_row.name = "BadgeRow"
	badge_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(badge_row)
	badge = make_label("Badge", TEXT_COLOR)
	badge.autowrap_mode = TextServer.AUTOWRAP_OFF
	var badge_style := StyleBoxFlat.new()
	badge_style.bg_color = BADGE_COLOR
	badge_style.border_color = BRONZE
	badge_style.set_border_width_all(1)
	badge_style.content_margin_left = 8.0
	badge_style.content_margin_right = 8.0
	badge_style.content_margin_top = 2.0
	badge_style.content_margin_bottom = 2.0
	badge.add_theme_stylebox_override("normal", badge_style)
	badge_row.add_child(badge)
	hero_row = CenterContainer.new()
	hero_row.name = "HeroRow"
	hero_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(hero_row)
	hero = RewardArtSlot.new()
	hero.name = "Hero"
	hero.seed_value = 7
	hero_row.add_child(hero)
	subtitle = make_label("Subtitle", TEXT_COLOR, true)
	column.add_child(subtitle)
	notes = make_label("Notes", NOTE_COLOR, true)
	column.add_child(notes)
	scroll = ScrollContainer.new()
	scroll.name = "CardScroll"
	scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	scroll.focus_mode = Control.FOCUS_NONE
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.follow_focus = false
	scroll.get_v_scroll_bar().focus_mode = Control.FOCUS_NONE
	scroll.get_h_scroll_bar().focus_mode = Control.FOCUS_NONE
	column.add_child(scroll)
	cards_box = HFlowContainer.new()
	cards_box.name = "Cards"
	cards_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cards_box.alignment = FlowContainer.ALIGNMENT_CENTER
	cards_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(cards_box)
	related_row = HBoxContainer.new()
	related_row.name = "Related"
	related_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	related_row.alignment = BoxContainer.ALIGNMENT_CENTER
	related_row.add_theme_constant_override("separation", 12)
	column.add_child(related_row)
	related_icon = RewardArtSlot.new()
	related_icon.name = "RelatedIcon"
	related_row.add_child(related_icon)
	related_label = make_label("RelatedText", GOLD)
	related_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	related_row.add_child(related_label)
	hint = make_label("Hint", NOTE_COLOR, true)
	column.add_child(hint)
	footer = VBoxContainer.new()
	footer.name = "Footer"
	footer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	footer.alignment = BoxContainer.ALIGNMENT_CENTER
	footer.add_theme_constant_override("separation", 4)
	column.add_child(footer)
	continue_button = Button.new()
	continue_button.name = "ContinueButton"
	continue_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	continue_button.focus_mode = Control.FOCUS_ALL
	continue_button.mouse_filter = Control.MOUSE_FILTER_STOP
	continue_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	continue_button.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	continue_button.add_theme_stylebox_override("normal", _button_style(BUTTON_COLOR, BRONZE, 2))
	continue_button.add_theme_stylebox_override("hover", _button_style(BUTTON_COLOR.lightened(0.06), GOLD, 2))
	var focused := _button_style(BUTTON_FOCUS, GOLD, 3)
	continue_button.add_theme_stylebox_override("focus", focused)
	continue_button.add_theme_stylebox_override("pressed", focused)
	continue_button.add_theme_stylebox_override("hover_pressed", focused)
	for key in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color", "font_hover_pressed_color"]:
		continue_button.add_theme_color_override(key, TEXT_COLOR)
	continue_button.pressed.connect(_on_button_pressed)
	footer.add_child(continue_button)
	prompt_bar = PromptBar.new()
	prompt_bar.name = "PromptBar"
	footer.add_child(prompt_bar)
	for control: Control in [margin, column, footer]:
		control.minimum_size_changed.connect(queue_fit)
	cards_box.minimum_size_changed.connect(queue_fit)


func _link_focus() -> void:
	# The Continue button is the ONE focus target: every direction stays on
	# it, so a D-pad press can never fall under the modal.
	var path := continue_button.get_path_to(continue_button)
	for side_index in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		continue_button.set_focus_neighbor(side_index, path)
	continue_button.focus_next = path
	continue_button.focus_previous = path


static func _button_style(color: Color, border: Color, width: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(0)
	style.content_margin_left = 24.0
	style.content_margin_right = 24.0
	style.content_margin_top = 6.0
	style.content_margin_bottom = 6.0
	return style


static func make_label(node_name: String, color: Color, centered: bool = false) -> Label:
	var label := Label.new()
	label.name = node_name
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.focus_mode = Control.FOCUS_NONE
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_color_override("font_color", color)
	if centered:
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return label
