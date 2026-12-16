extends Control

# ---------------------------------------------------------------------------
# DeleteSaveModal: the two-step confirmation of "Delete Savegame" (Title >
# Options > Controls only; see ControlsMenu DELETE SAVEGAME and
# docs/ARCHITECTURE.md "Delete savegame"). Presentation only: it never
# touches a file. The owner performs the deletion on erase_confirmed and
# hands the outcome back through show_result().
#
# STEPS
#   WARN    what is deleted permanently (local progress, characters and
#           worlds, Coins and Skill Points, skill trees and loadouts,
#           Ultimates, local achievements and statistics) and what is kept
#           (settings: controls, audio, language; platform achievements).
#           [Cancel]  [Continue to deletion]
#   FINAL   "This cannot be undone."  [Cancel]  [Delete permanently]
#   RESULT  the outcome (deleted, deleted with cleanup pending, or the real
#           reason nothing was deleted).  [Close]
# A refusal known when opening (read-only profile, run in progress) goes
# straight to RESULT: nothing can be confirmed that would not happen.
#
# INPUT SAFETY
#   - Cancel is the initial focus of every step.
#   - Each confirming step ARMS only after ARM_SECONDS AND once no Confirm
#     and no mouse button is held. Until then the red button is disabled and
#     ignores presses, so the press that opened the dialog, a held Confirm
#     (key repeat), a double click or a fast double tap can never confirm,
#     and WARN -> FINAL re-arms (one press can never pass both steps).
#     A disabled button cannot take focus, so an early Right + Confirm can
#     only press Cancel (the dialog closes, nothing is deleted). Arming
#     relinks Left/Right (keyboard and controller D-pad) to reach the red
#     button; focus stays on Cancel until the player moves it.
#   - FINAL emits erase_confirmed exactly once, then disables itself.
#   - Back/Escape (ui_cancel, keyboard or controller) cancels from any step;
#     closed is emitted and the owner restores focus to its button.
#   - The full-screen root stops the mouse (no click-through), focus is
#     trapped on the two buttons, Up/Down scroll the text (mouse wheel too).
# There is no switch that skips a step or the arming delay.
# ---------------------------------------------------------------------------

signal erase_confirmed
signal closed

enum Step { CLOSED, WARN, FINAL, RESULT }

const ARM_SECONDS := 0.45
const SCROLL_STEP := 48
const PANEL_COLOR := Color(0.1, 0.04, 0.035, 1.0)
const DANGER_BORDER := Color(0.92, 0.26, 0.2, 1.0)
const DANGER_FILL := Color(0.62, 0.1, 0.08, 1.0)
const DANGER_HOVER := Color(0.76, 0.15, 0.11, 1.0)
const HEADING_COLOR := Color(1.0, 0.5, 0.42)
const TEXT_COLOR := Color(1.0, 0.94, 0.82)
const MUTED_COLOR := Color(0.75, 0.68, 0.58)
const GOOD_COLOR := Color(0.62, 0.92, 0.55)

# Source messages of the WARN list, in display order.
const DELETED_ITEMS: Array[String] = [
	"All local progress and run records",
	"Unlocked characters and worlds",
	"All Coins and Skill Points",
	"Skill trees, shared skills and passive loadouts",
	"Earned Ultimates",
	"Local achievements and statistics",
]

var step: Step = Step.CLOSED
var title_label: Label
var scroll: ScrollContainer
var body_label: Label
var list_label: Label
var kept_label: Label
var result_label: Label
var cancel_button: Button
var confirm_button: Button
var prompt_bar: PromptBar
var result_code: StringName = &""
var _opened_msec: int = 0
var _armed := false
var _requested := false
# Diagnostics (tests).
var opened_count: int = 0
var confirm_requests: int = 0
var early_presses_ignored: int = 0
var cancels: int = 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# The full-screen root swallows every click outside the panel.
	mouse_filter = Control.MOUSE_FILTER_STOP
	_fit_viewport()
	get_viewport().size_changed.connect(_fit_viewport)
	_build()
	hide()
	GameLocale.locale_changed.connect(_on_locale_changed)
	GameAudio.connect_ui_sounds(self)


func _exit_tree() -> void:
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)


func _fit_viewport() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	position = Vector2.ZERO
	size = get_viewport_rect().size


func is_open() -> bool:
	return visible and step != Step.CLOSED


func is_armed() -> bool:
	return _armed


func present(refusal: StringName = &"") -> void:
	if is_open():
		return
	opened_count += 1
	_requested = false
	result_code = &""
	show()
	if refusal != &"":
		show_result(refusal)
		return
	_enter(Step.WARN)


func show_result(code: StringName) -> void:
	# The owner's outcome (GameProgress ERASE_* code).
	result_code = code
	_requested = false
	_enter(Step.RESULT)


func is_success(code: StringName) -> bool:
	return code == &"erased" or code == &"erased_pending"


func dismiss() -> void:
	# Closed by the owner (its menu closes): same as Cancel, no sound.
	if not is_open():
		return
	_close()


func _enter(next: Step) -> void:
	step = next
	_armed = false
	_opened_msec = Time.get_ticks_msec()
	_render()
	scroll.scroll_vertical = 0
	cancel_button.grab_focus()


func _process(_delta: float) -> void:
	if not is_open() or _armed or _requested or step == Step.RESULT:
		return
	if Time.get_ticks_msec() - _opened_msec < int(ARM_SECONDS * 1000.0):
		return
	if Input.is_action_pressed(&"ui_accept") or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) \
			or Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		return
	_armed = true
	confirm_button.disabled = false
	# Relink now that the red button is focusable (keyboard and controller).
	_link_focus()


func _input(event: InputEvent) -> void:
	if not is_open():
		return
	if event.is_action_pressed(&"ui_cancel") and not event.is_echo():
		get_viewport().set_input_as_handled()
		_on_cancel()
		return
	# The buttons share one row: Up/Down scroll the text instead.
	if event.is_action_pressed(&"ui_up", true):
		get_viewport().set_input_as_handled()
		scroll.scroll_vertical -= SCROLL_STEP
	elif event.is_action_pressed(&"ui_down", true):
		get_viewport().set_input_as_handled()
		scroll.scroll_vertical += SCROLL_STEP


func _on_cancel() -> void:
	if not is_open():
		return
	if step != Step.RESULT:
		cancels += 1
	GameAudio.play_sfx(&"ui_back")
	_close()


func _close() -> void:
	step = Step.CLOSED
	_armed = false
	_requested = false
	hide()
	closed.emit()


func _on_confirm() -> void:
	if not is_open() or step == Step.RESULT:
		return
	if not _armed or _requested:
		# The opening press, a held Confirm, a double click: never a step.
		early_presses_ignored += 1
		return
	if step == Step.WARN:
		GameAudio.play_sfx(&"ui_select")
		_enter(Step.FINAL)
		return
	_requested = true
	_armed = false
	confirm_button.disabled = true
	_link_focus()
	confirm_requests += 1
	GameAudio.play_sfx(&"ui_confirm")
	erase_confirmed.emit()


# ----------------------------------------------------------------- render --

func _on_locale_changed(_locale: String) -> void:
	if is_open():
		_render()


func _render() -> void:
	var deleted_lines := PackedStringArray()
	for item in DELETED_ITEMS:
		deleted_lines.append("- " + LocText.translate(item))
	list_label.text = "\n".join(deleted_lines)
	kept_label.text = LocText.translate("Kept: your settings (controls, audio and language). Achievements unlocked on a gaming platform are not affected.")
	result_label.text = ""
	match step:
		Step.WARN:
			title_label.text = LocText.translate("DELETE SAVEGAME?")
			body_label.text = LocText.translate("This permanently deletes the following from this computer:")
			confirm_button.text = LocText.translate("Continue to deletion")
		Step.FINAL:
			title_label.text = LocText.translate("ARE YOU SURE?")
			body_label.text = LocText.translate("This cannot be undone. Your progress will be deleted permanently and the game starts fresh.")
			confirm_button.text = LocText.translate("Delete permanently")
		Step.RESULT:
			var success := is_success(result_code)
			title_label.text = LocText.translate("SAVEGAME DELETED" if success else "SAVEGAME NOT DELETED")
			body_label.text = ""
			result_label.text = LocText.translate(message_for(result_code))
			result_label.add_theme_color_override("font_color", GOOD_COLOR if success else HEADING_COLOR)
	var confirming := step == Step.WARN or step == Step.FINAL
	list_label.visible = confirming
	kept_label.visible = confirming
	body_label.visible = not body_label.text.is_empty()
	result_label.visible = step == Step.RESULT
	confirm_button.visible = confirming
	confirm_button.disabled = not _armed
	cancel_button.text = LocText.translate("Cancel" if confirming else "Close")
	_link_focus()
	prompt_bar.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("Navigate")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("Select")],
		[GameInput.PROMPT_BACK, LocText.mark("Cancel") if confirming else LocText.mark("Close")]])


func _link_focus() -> void:
	# MenuFocus.link_row skips DISABLED buttons, so this runs again whenever
	# the red button arms or disarms: while disarmed Left/Right stay on
	# Cancel, once armed they reach the red button (wrapping). Focus itself is
	# never moved here (Cancel keeps it; no focus stealing).
	var confirming := step == Step.WARN or step == Step.FINAL
	MenuFocus.link_row([cancel_button, confirm_button] if confirming else [cancel_button], true)
	for button: Button in [cancel_button, confirm_button]:
		MenuFocus.link_pair(button, SIDE_TOP, button)
		MenuFocus.link_pair(button, SIDE_BOTTOM, button)
	if not confirming or confirm_button.disabled:
		MenuFocus.link_pair(cancel_button, SIDE_LEFT, cancel_button)
		MenuFocus.link_pair(cancel_button, SIDE_RIGHT, cancel_button)


static func message_for(code: StringName) -> String:
	# Source message for a GameProgress ERASE_* code (never a file path).
	match code:
		&"erased":
			return LocText.mark("Your savegame was deleted. The game now starts fresh.")
		&"erased_pending":
			return LocText.mark("Your savegame was deleted. Some leftover files will be removed the next time the game starts.")
		&"refused_context":
			return LocText.mark("The savegame can only be deleted from the title screen. Nothing was changed.")
		&"refused_read_only":
			return LocText.mark("This savegame is read-only and cannot be deleted here. Nothing was changed.")
		&"refused_protected":
			return LocText.mark("A savegame from a newer game version or another profile was found. It is protected and was not deleted. Nothing was changed.")
		&"refused_scope":
			return LocText.mark("The savegame location could not be verified, so nothing was deleted.")
	return LocText.mark("The savegame could not be deleted. Nothing was changed.")


# ------------------------------------------------------------------ build --

func _build() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0.0, 0.0, 0.0, 0.72)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.custom_minimum_size = Vector2(600, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL_COLOR
	style.border_color = DANGER_BORDER
	style.set_border_width_all(3)
	style.set_corner_radius_all(12)
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["margin_left", "margin_right"]:
		margin.add_theme_constant_override(side, 24)
	for side in ["margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 18)
	panel.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	margin.add_child(column)

	title_label = _label(28, HEADING_COLOR)
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(title_label)

	# Long translations or a pseudo locale scroll instead of growing the panel.
	scroll = ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.custom_minimum_size = Vector2(0, 230)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	var text_column := VBoxContainer.new()
	text_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_column.add_theme_constant_override("separation", 10)
	scroll.add_child(text_column)
	body_label = _label(17, TEXT_COLOR)
	text_column.add_child(body_label)
	list_label = _label(17, TEXT_COLOR)
	list_label.name = "DeletedList"
	text_column.add_child(list_label)
	kept_label = _label(15, MUTED_COLOR)
	kept_label.name = "KeptNote"
	text_column.add_child(kept_label)
	result_label = _label(17, HEADING_COLOR)
	result_label.name = "Result"
	text_column.add_child(result_label)

	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", 18)
	column.add_child(actions)
	cancel_button = Button.new()
	cancel_button.name = "CancelButton"
	cancel_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	cancel_button.custom_minimum_size = Vector2(200, 46)
	cancel_button.pressed.connect(_on_cancel)
	actions.add_child(cancel_button)
	confirm_button = Button.new()
	confirm_button.name = "ConfirmButton"
	confirm_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	confirm_button.custom_minimum_size = Vector2(260, 46)
	apply_danger_style(confirm_button)
	confirm_button.pressed.connect(_on_confirm)
	actions.add_child(confirm_button)

	prompt_bar = PromptBar.new()
	column.add_child(prompt_bar)


func _label(font_size: int, color: Color) -> Label:
	# Script-rendered text: already translated, so no automatic translation.
	var label := Label.new()
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(540, 0)
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label


static func apply_danger_style(button: Button) -> void:
	# The distinct red look of destructive buttons (also the Controls page's
	# Delete Savegame button). Focus is a bright outline, never color alone.
	var states := {"normal": DANGER_FILL, "hover": DANGER_HOVER, "pressed": DANGER_BORDER,
		"focus": DANGER_HOVER, "disabled": Color(0.32, 0.12, 0.1, 1.0)}
	for state: String in states:
		var box := StyleBoxFlat.new()
		box.bg_color = states[state]
		# Godot draws "focus" over the state box: an outline only.
		box.draw_center = state != "focus"
		box.border_color = Color(1.0, 0.86, 0.6) if state == "focus" else DANGER_BORDER
		box.set_border_width_all(4 if state == "focus" else 2)
		box.set_corner_radius_all(8)
		button.add_theme_stylebox_override(state, box)
	for color_name in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		button.add_theme_color_override(color_name, Color(1.0, 0.97, 0.92))
	button.add_theme_color_override("font_disabled_color", Color(0.72, 0.58, 0.52))
