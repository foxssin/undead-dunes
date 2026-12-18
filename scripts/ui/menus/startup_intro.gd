extends Control

# Startup signet shown on black before the Title screen.
#
# ONCE PER LAUNCH: this scene is project.godot's run/main_scene and nothing
# else loads it. Every Return-to-Title path (Arena, Game Over, Character
# Select, debug fixture) loads title_screen.tscn directly, so the intro never
# replays and no persistent flag is needed.
#
# TIMING: fade-in 0.4 s, hold 1.2 s, fade-out 0.4 s (2.0 s), then the Title.
# Per-frame time is clamped so a long boot frame cannot swallow the fade-in.
#
# SKIP: a fresh non-echo key press (modifier keys alone excluded), a left,
# right or middle mouse button press, or any joypad button press. Releases,
# echoes, pointer movement, wheel and stick/trigger motion never skip.
# Accepted input is consumed, so the Title never sees the skip press. The
# signet then fades out quickly and the Title opens once the skip input is
# released; the wait is bounded and focus loss ends it early, so a lost
# release can never hang the startup.
#
# No sound and no music: the Title starts its theme in its own _ready().
# The developer --debug-arena route is forwarded to the Title immediately;
# the Title alone checks and consumes RunSession.debug_cli_consumed.
#
# BRANDING: the scene stores the message keys title.coil_project and
# title.team_10 (the wording stays external, in localization/en.po), but the
# whole signet keeps auto translation DISABLED, so it reads the same in every
# language including pseudo. At NOTIFICATION_SCENE_INSTANTIATED (all children
# exist; not yet in the tree, before _ready) the root replaces each stored key
# with its fixed English catalog text via LocText.source(). Nothing translates
# it later.

signal finished(reason: StringName)

const TITLE_PATH := "res://scenes/ui/menus/title_screen.tscn"

const FADE_IN_SECONDS := 0.4
const HOLD_SECONDS := 1.2
const FADE_OUT_SECONDS := 0.4
const TOTAL_SECONDS := FADE_IN_SECONDS + HOLD_SECONDS + FADE_OUT_SECONDS
# Longest frame step the intro accepts; a boot hitch only delays it.
const MAX_FRAME_STEP := 0.1
const SKIP_FADE_SECONDS := 0.15
# Upper bound, measured from the skip press, for waiting on its release.
const RELEASE_WAIT_MAX_SECONDS := 0.6

const REASON_TIMEOUT := &"timeout"
const REASON_SKIP := &"skip"
const REASON_DEBUG_ROUTE := &"debug_route"

const MODIFIER_KEYS: Array[Key] = [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]
const SKIP_MOUSE_BUTTONS: Array[MouseButton] = [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]
# Signet labels whose stored message key is resolved once at instantiation.
const SIGNET_LABELS: Array[NodePath] = [^"Center/Signet/ProjectName", ^"Center/Signet/TeamName"]

enum Phase { PLAYING, SKIPPING, LEAVING }

# Read at instantiation; a fixture may replace it before the node enters the tree.
var launch_args: PackedStringArray = OS.get_cmdline_user_args()

var phase: Phase = Phase.PLAYING
var elapsed := 0.0
var finish_reason: StringName = &""
# &"key", &"mouse" or &"joypad" once a skip was accepted.
var skip_device: StringName = &""

var _skip_event: InputEvent = null
var _skip_elapsed := 0.0
var _skip_start_alpha := 1.0
var _skip_released := false

@onready var signet: Control = $Center/Signet


func _ready() -> void:
	signet.modulate.a = 0.0
	if OS.is_debug_build() and not RunSession.debug_cli_consumed and launch_args.has("--debug-arena"):
		_leave(REASON_DEBUG_ROUTE)


func _process(delta: float) -> void:
	var step := clampf(delta, 0.0, MAX_FRAME_STEP)
	match phase:
		Phase.PLAYING:
			elapsed += step
			signet.modulate.a = playing_alpha(elapsed)
			if elapsed >= TOTAL_SECONDS:
				_leave(REASON_TIMEOUT)
		Phase.SKIPPING:
			_skip_elapsed += step
			var progress := clampf(_skip_elapsed / SKIP_FADE_SECONDS, 0.0, 1.0)
			signet.modulate.a = lerpf(_skip_start_alpha, 0.0, progress)
			if not _skip_released and not _is_skip_input_held():
				_skip_released = true
			if progress >= 1.0 and (_skip_released or _skip_elapsed >= RELEASE_WAIT_MAX_SECONDS):
				_leave(REASON_SKIP)


func _input(event: InputEvent) -> void:
	# Only discrete buttons are owned here. Motion events (mouse, sticks,
	# triggers) pass through untouched and never skip.
	if not (event is InputEventKey or event is InputEventMouseButton or event is InputEventJoypadButton):
		return
	# Consumed events never reach GameInput's own _input, so report them to
	# its device-mode boundary first (a controller skip switches prompts).
	GameInput.observe_input(event)
	get_viewport().set_input_as_handled()
	match phase:
		Phase.PLAYING:
			if is_skip_event(event):
				_begin_skip(event)
		Phase.SKIPPING:
			if _is_skip_release(event):
				_skip_released = true


func _notification(what: int) -> void:
	if what == NOTIFICATION_SCENE_INSTANTIATED:
		_resolve_signet_keys()
		return
	# A release can be lost while the window is unfocused; stop waiting.
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		if phase == Phase.SKIPPING:
			_skip_released = true


func _resolve_signet_keys() -> void:
	# Stored key -> fixed English catalog text (en.po msgstr). The labels keep
	# auto translation disabled, so the drawn text never changes with the locale.
	for path in SIGNET_LABELS:
		var label := get_node_or_null(path) as Label
		if label != null and LocText.is_key(label.text):
			label.text = LocText.source(label.text)


static func playing_alpha(time: float) -> float:
	if time < FADE_IN_SECONDS:
		return clampf(time / FADE_IN_SECONDS, 0.0, 1.0)
	if time < FADE_IN_SECONDS + HOLD_SECONDS:
		return 1.0
	return clampf((TOTAL_SECONDS - time) / FADE_OUT_SECONDS, 0.0, 1.0)


static func is_skip_event(event: InputEvent) -> bool:
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return false
		return not (key.keycode in MODIFIER_KEYS or key.physical_keycode in MODIFIER_KEYS)
	if event is InputEventMouseButton:
		var click := event as InputEventMouseButton
		return click.pressed and click.button_index in SKIP_MOUSE_BUTTONS
	if event is InputEventJoypadButton:
		return (event as InputEventJoypadButton).pressed
	return false


func _begin_skip(event: InputEvent) -> void:
	phase = Phase.SKIPPING
	_skip_event = event.duplicate() as InputEvent
	_skip_elapsed = 0.0
	_skip_start_alpha = signet.modulate.a
	_skip_released = false
	if event is InputEventKey:
		skip_device = &"key"
	elif event is InputEventMouseButton:
		skip_device = &"mouse"
	else:
		skip_device = &"joypad"


func _is_skip_input_held() -> bool:
	if _skip_event is InputEventKey:
		var key := _skip_event as InputEventKey
		if key.physical_keycode != KEY_NONE:
			return Input.is_physical_key_pressed(key.physical_keycode)
		return Input.is_key_pressed(key.keycode)
	if _skip_event is InputEventMouseButton:
		return Input.is_mouse_button_pressed((_skip_event as InputEventMouseButton).button_index)
	if _skip_event is InputEventJoypadButton:
		var pad := _skip_event as InputEventJoypadButton
		return Input.is_joy_button_pressed(pad.device, pad.button_index)
	return false


func _is_skip_release(event: InputEvent) -> bool:
	if event.is_pressed():
		return false
	if _skip_event is InputEventKey and event is InputEventKey:
		var held := _skip_event as InputEventKey
		var key := event as InputEventKey
		if held.physical_keycode != KEY_NONE:
			return key.physical_keycode == held.physical_keycode
		return key.keycode == held.keycode
	if _skip_event is InputEventMouseButton and event is InputEventMouseButton:
		return (event as InputEventMouseButton).button_index == (_skip_event as InputEventMouseButton).button_index
	if _skip_event is InputEventJoypadButton and event is InputEventJoypadButton:
		var held_pad := _skip_event as InputEventJoypadButton
		var pad := event as InputEventJoypadButton
		return pad.device == held_pad.device and pad.button_index == held_pad.button_index
	return false


func _leave(reason: StringName) -> void:
	# The single exit: a skip and a timeout on the same frame load the Title once.
	if phase == Phase.LEAVING:
		return
	phase = Phase.LEAVING
	finish_reason = reason
	signet.modulate.a = 0.0
	set_process(false)
	finished.emit(reason)
	_open_title.call_deferred()


func _open_title() -> void:
	# Never replace a scene this intro no longer owns.
	if not is_inside_tree() or get_tree().current_scene != self:
		return
	var error := get_tree().change_scene_to_file(TITLE_PATH)
	if error != OK:
		push_error("Startup intro could not open the title screen. Error: %s" % error)
