extends Control

# This UI processes while the arena is paused. Scene changes unpause
# the tree first so the new arena or title screen can run normally.
# The root node's Process Mode is Always in game_over.tscn; the script
# relies on that scene setting for button input while gameplay is paused.
# res:// starts at the Godot project root, independent of install location.
const TITLE_PATH := "res://scenes/ui/menus/title_screen.tscn"

# @onready caches these references once the child nodes are available.
# Both paths start at the GameOver root and follow its UI containers.
@onready var restart_button: Button = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/RestartButton
@onready var title_button: Button = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/TitleButton

# Reuse the same modal layout for defeat and victory instead of maintaining
# two scenes with identical restart/title buttons. Cache its text fields
# once the scene's children are available, just like the button references.
@onready var heading: Label = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/Heading
@onready var message: Label = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/Message
@onready var summary: Label = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/Summary

# The frozen result is remembered so a language change can
# re-render the same text (the statistics are never recomputed here).
var _result: Dictionary = {}
var prompt_bar: PromptBar


func _ready() -> void:
	# Register callbacks for the pressed signals. Connecting does not call
	# these methods immediately; a mouse or keyboard activation does.
	restart_button.pressed.connect(_restart)
	title_button.pressed.connect(_back_to_title)
	# These labels show script-rendered (already translated) text.
	for label: Label in [heading, message, summary]:
		label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	message.custom_minimum_size.x = 420.0
	prompt_bar = PromptBar.new()
	prompt_bar.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("Navigate")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("Select")]])
	title_button.add_sibling(prompt_bar)
	GameLocale.locale_changed.connect(_on_locale_changed)
	# Hover and arrow-key focus blips. GameAudio processes Always, like this
	# modal, so they work while the arena below is paused. The victory or
	# defeat stinger is played by the Arena, which decides the outcome.
	GameAudio.connect_ui_sounds(self)


func _exit_tree() -> void:
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)


func show_result(victory: bool, elapsed: float, kills: int, details: Dictionary = {}) -> void:
	# The arena passes frozen statistics after deciding the outcome.
	# Change both text and heading color so success is easy to distinguish
	# from defeat without altering the shared scene-change behavior.
	# details (optional so older callers keep working):
	#   "level" character level reached, "cures_used" cures consumed,
	#   "infected" still infected at the end, "cause" &"health" when the
	#   player's HP reached zero (player health), &"infection" when the countdown ran
	#   out or &"hit" when an infecting hit's penalty emptied it. The legacy
	#   texts of &"infection" / &"hit" / a missing cause are unchanged.
	_result = {"victory": victory, "elapsed": elapsed, "kills": kills, "details": details.duplicate()}
	_render()
	var heading_color := Color(1.0, 0.83, 0.49) if victory else Color(1.0, 0.5, 0.35)
	heading.add_theme_color_override("font_color", heading_color)
	show()
	# This root processes Always, including while the arena is paused.
	# Focus after show() so keyboard activation immediately works.
	MenuFocus.link_vertical([restart_button, title_button])
	restart_button.grab_focus()


func _render() -> void:
	if _result.is_empty():
		return
	var victory := bool(_result.get("victory", false))
	var details: Dictionary = _result.get("details", {})
	heading.text = LocText.translate("VICTORY") if victory else LocText.translate("GAME OVER")
	var cause := StringName(details.get("cause", &""))
	# Whole sentences per case: translators never receive a
	# fragment such as " and slew the Dune Abomination" to glue elsewhere.
	if victory and bool(details.get("finale_hunter", false)):
		# Survive 15 Min: the Gravebound Pursuer was the finale.
		if bool(details.get("infected", false)):
			message.text = LocText.translate("You survived fifteen minutes and slew the Gravebound Pursuer, still infected!")
		else:
			message.text = LocText.translate("You survived fifteen minutes and slew the Gravebound Pursuer!")
	elif not victory and cause == &"finale_unavailable":
		# Survive 15 Min technical end: the finale could never begin.
		heading.text = LocText.translate("RUN ENDED")
		message.text = LocText.translate("The finale could not begin. The run ended without a victory.")
	elif victory:
		var slew := int(details.get("bosses_defeated", 0)) > 0
		var infected := bool(details.get("infected", false))
		# The Necropolis regular boss is the Gravekeeper (its own sentences).
		var keeper := StringName(details.get("regular_boss", &"")) == &"gravekeeper"
		if slew and keeper and infected:
			message.text = LocText.translate("You survived the Necropolis and slew the Gravekeeper, still infected!")
		elif slew and keeper:
			message.text = LocText.translate("You survived the Necropolis and slew the Gravekeeper!")
		elif slew and infected:
			message.text = LocText.translate("You survived the dunes and slew the Dune Abomination, still infected!")
		elif slew:
			message.text = LocText.translate("You survived the dunes and slew the Dune Abomination!")
		elif infected:
			message.text = LocText.translate("You survived the dunes, still infected!")
		else:
			message.text = LocText.translate("You survived the dunes!")
	elif cause == &"health":
		# Player health: the HEALTH reached zero. Its own sentence: an HP death is
		# never reported as an infection death (and vice versa).
		message.text = LocText.translate("Your health ran out. The dunes claimed you. Try again?")
	elif cause == &"hit":
		message.text = LocText.translate("One bite too many. The infection took you. Try again?")
	elif details.has("cause"):
		message.text = LocText.translate("The infection took you. Try again?")
	else:
		message.text = LocText.translate("The undead caught you. Try again?")

	# Use the same formatter as the HUD. Only complete elapsed seconds
	# are displayed; the arena clamps a Survival victory to exactly 300
	# when the boss fell earlier (a boss killed in overtime wins at the
	# moment of the kill, so the time can be above 05:00).
	var lines := PackedStringArray()
	lines.append(LocText.tr_format("Time survived: {time}",
		{"time": RunSession.format_time(floori(float(_result.get("elapsed", 0.0))))}))
	lines.append(LocText.tr_format("Zombies defeated: {count}", {"count": int(_result.get("kills", 0))}))
	if details.has("level"):
		lines.append(LocText.tr_format("Level reached: {level}", {"level": int(details.get("level", 1))}))
		lines.append(LocText.tr_format("Cures used: {count}", {"count": int(details.get("cures_used", 0))}))
	# Bosses slain (only shown once one was fought down).
	if int(details.get("bosses_defeated", 0)) > 0:
		lines.append(LocText.tr_format("Bosses slain: {count}", {"count": int(details.get("bosses_defeated", 0))}))
	# The optional Insight boss is listed separately; it never
	# counts as the required boss in the lines above.
	if int(details.get("optional_bosses_defeated", 0)) > 0:
		if String(details.get("optional_boss", "")) == "forgotten_king":
			lines.append(LocText.translate("The Forgotten King awoke and fell"))
		else:
			lines.append(LocText.translate("The Thirsting Saint answered and fell"))
	lines.append_array(economy_lines(details.get("economy", {})))
	summary.text = "\n".join(lines)


static func economy_lines(value: Variant) -> PackedStringArray:
	# PERMANENT ECONOMY readout: what this run actually earned (the service's
	# receipt) and the totals after it. Whole Coins and Skill Points only.
	var lines := PackedStringArray()
	if not value is Dictionary or (value as Dictionary).is_empty():
		return lines
	var economy: Dictionary = value
	if not bool(economy.get("eligible", true)):
		lines.append(LocText.translate("Practice run: no Coins or Skill Points are earned."))
		return lines
	lines.append(LocText.tr_format("Coins earned: +{coins} (total {total})",
		{"coins": int(economy.get("coins", 0)), "total": int(economy.get("coins_total", 0))}))
	lines.append(LocText.tr_format("{character} Skill Points earned: +{points} (total {total})",
		{"character": LocText.translate(String(economy.get("character_name", ""))),
			"points": int(economy.get("points", 0)), "total": int(economy.get("points_total", 0))}))
	# Shared progression: the opened Cistern chest's share of the amounts above (only
	# when it was actually paid; refused claims show nothing).
	var trial_coins := int(economy.get("trial_coins", 0))
	var trial_points := int(economy.get("trial_points", 0))
	if trial_coins > 0 or trial_points > 0:
		lines.append(LocText.tr_format("Including the Cistern chest: +{coins} Coins, +{points} Skill Points",
			{"coins": trial_coins, "points": trial_points}))
	# Coin Rewards: the opened boss chests' share (the former automatic boss
	# Coins), only when actually paid; collected ground Coins are the rest.
	var boss_coins := int(economy.get("boss_coins", 0))
	if boss_coins > 0:
		lines.append(LocText.tr_format("Including boss chests: +{coins} Coins", {"coins": boss_coins}))
	return lines


func _on_locale_changed(_locale: String) -> void:
	_render()


func _restart() -> void:
	# Use the shared transition method, requesting a fresh current scene.
	# UI sounds are not "gameplay" sounds, so the new arena's cleanup
	# (GameAudio.stop_gameplay_sfx) lets this click finish.
	GameAudio.play_sfx(&"ui_confirm")
	_change_scene(true)


func _back_to_title() -> void:
	# The false argument selects the title screen instead of a reload.
	GameAudio.play_sfx(&"ui_back")
	_change_scene(false)


# Only the explicitly authorized fixture assigns this callback. The default
# empty Callable retains ordinary scene navigation without debug dependencies.
var debug_navigation: Callable


func _change_scene(restart: bool) -> void:
	if debug_navigation.is_valid():
		debug_navigation.call(restart)
		return
	# Disable both buttons while the scene change is being requested.
	restart_button.disabled = true
	title_button.disabled = true

	# Pausing belongs to the SceneTree, not to the current scene. Without
	# clearing it here, a replacement scene would inherit the paused tree.
	get_tree().paused = false

	# Godot scene-change methods return an Error code, not the new scene.
	# Both branches assign the result for the shared failure handling below.
	var error: Error
	if restart:
		# Recreate the arena from its saved scene. This discards existing
		# enemies/bullets and resets the player's position and spawn timers.
		error = get_tree().reload_current_scene()
	else:
		# Replace the entire arena with the existing title-screen scene.
		error = get_tree().change_scene_to_file(TITLE_PATH)
	if error != OK:
		# If loading fails, the old scene remains. Restore the paused modal
		# and enabled buttons so the player is not left in a broken state.
		get_tree().paused = true
		restart_button.disabled = false
		title_button.disabled = false
		restart_button.grab_focus()
		# Report the numeric code in Godot's debugger for troubleshooting.
		push_error("Could not change scene. Error: %s" % error)
