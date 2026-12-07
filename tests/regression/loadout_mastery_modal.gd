extends SceneTree

# Real menu, raw input dispatch, isolated persistence leases and optional
# rendered captures. No fabricated modal, rewards or gameplay stat grants.
const Paths := preload("res://tests/support/test_paths.gd")
const SELECT := "res://scenes/ui/menus/character_select.tscn"
const TITLE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg", "user://profiles/local/profile.json"]
var checks := 0
var failures := 0
var captures := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", label)

func _initialize() -> void:
	run.call_deferred()

func frames(count: int = 4) -> void:
	for index in range(count):
		await process_frame

func stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result

func tap_key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.keycode = code
		event.pressed = down
		Input.parse_input_event(event)
		await frames(2)

func tap_pad(code: JoyButton) -> void:
	for down in [true, false]:
		var event := InputEventJoypadButton.new()
		event.device = 7
		event.button_index = code
		event.pressed = down
		Input.parse_input_event(event)
		await frames(2)

func inside(control: Control) -> bool:
	return control.is_visible_in_tree() and root.get_visible_rect().grow(1).encloses(control.get_global_rect())

func capture(name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(Paths.output_file("loadout_mastery", name + ".png"))
	captures += 1

func run() -> void:
	var gi: Node = root.get_node("GameInput")
	var gl: Node = root.get_node("GameLocale")
	var ga: Node = root.get_node("GameAudio")
	var gp: Node = root.get_node("GameProgress")
	var session: Node = root.get_node("RunSession")
	var original := stamps()
	var saved_character: int = session.selected_character
	var saved_ultimates: Dictionary = session.selected_ultimates.duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	Input.use_accumulated_input = false
	for dimensions: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480)]:
		if DisplayServer.get_name() != "headless":
			DisplayServer.window_set_size(dimensions)
		root.size = dimensions
		for locale: String in ["en", "de", "pl"]:
			gl.set_locale_now(locale)
			# Let automatic translation notifications finish on the outgoing
			# scene before replacing its rendered text/containers.
			await frames()
			session.selected_character = 0
			session.set_ultimate(0, &"")
			change_scene_to_file(SELECT)
			await frames(8)
			var menu: Control = current_scene
			var dialog: Control = menu.loadout_modal
			var previous: Control = root.gui_get_focus_owner()
			check(not dialog.visible and inside(menu.play_button), "closed summary leaves Play visible")
			await tap_key(KEY_M)
			check(dialog.visible, "M opens modal")
			check(menu.cards[0].focus_mode == Control.FOCUS_NONE, "background focus blocked")
			check(inside(dialog.panel) and inside(dialog.done_button), "modal and Done inside viewport: panel=%s done=%s viewport=%s" % [dialog.panel.get_global_rect(), dialog.done_button.get_global_rect(), root.get_visible_rect()])
			check(dialog.option_buttons.size() == 3 and dialog.reward_cards.size() == 15, "three options, fifteen rewards")
			check(dialog.bonus_toggle.disabled and not dialog.bonus_toggle.button_pressed, "no invented stat bonuses or active fake setting")
			check(dialog.option_details[2].text.contains("5"), "real level-5 unlock hint retained")
			dialog.option_buttons[2].grab_focus()
			await frames()
			check(dialog.option_details[2].text == dialog.option_buttons[2].tooltip_text,
				"controller focus exposes the full locked ability description")
			dialog.option_buttons[0].grab_focus()
			await frames()
			for button: Button in dialog.option_buttons:
				var icon: Control = button.get_node("Content/Icon")
				check(is_equal_approx(icon.size.x, 68) and is_equal_approx(icon.size.y, 68), "ultimate uses achievement artwork dimensions")
				check(icon.get_node("Art").texture == null, "unfinished artwork stays an honest empty placeholder")
			check(dialog.reward_labels[4].text.contains(LocText.translate("Gravity Core")), "level-5 reward derives from character's Ultimate")
			check(not dialog.mastery_label.text.contains("{"), "mastery text resolved")
			var prior: StringName = menu.selected_ultimate
			dialog.option_buttons[2].emit_signal("pressed")
			check(menu.selected_ultimate == prior, "locked Ultimate refuses equip")
			await tap_pad(JOY_BUTTON_START)
			check(current_scene == menu and dialog.visible, "Start cannot launch under modal")
			menu.call("_play")
			menu.call("_back")
			check(current_scene == menu and not menu.leaving, "direct scene actions also guarded")
			dialog.reward_cards[0].grab_focus()
			await frames()
			for index in range(14):
				await tap_key(KEY_RIGHT)
			check(root.gui_get_focus_owner() == dialog.reward_cards[14] and dialog.rewards.scroll_horizontal > 0,
				"real right navigation reaches level 15 and scrolls it into view")
			check(dialog.rewards.get_global_rect().grow(1).encloses(dialog.reward_cards[14].get_global_rect()),
				"last reward lies inside carousel after focus scroll")
			await capture("%s-%dx%d-level15" % [locale, dimensions.x, dimensions.y])
			dialog.reward_cards[0].grab_focus()
			await frames()
			await capture("%s-%dx%d" % [locale, dimensions.x, dimensions.y])
			for index in range(28):
				await tap_key(KEY_TAB)
				var focus := root.gui_get_focus_owner()
				check(focus != null and dialog.is_ancestor_of(focus), "Tab remains trapped inside modal")
			await tap_key(KEY_ESCAPE)
			check(not dialog.visible and root.gui_get_focus_owner() == previous, "Escape closes and restores previous focus")
	# Device-correct prompts, raw west-button opening and all character rewards.
	var active_menu: Control = current_scene
	for character in range(3):
		active_menu.call("_select_character", character)
		gi._on_pad_activity(7)
		gi.set_prompt_family(&"playstation")
		await tap_pad(JOY_BUTTON_X)
		check(active_menu.loadout_modal.visible, "west face opens for each character")
		check(gi.get_action_prompt(&"menu_loadout", 1).get("symbol") == "square", "PlayStation square prompt")
		gi.set_prompt_family(&"xbox")
		check(gi.get_action_prompt(&"menu_loadout", 1).get("label") == "X", "Xbox X prompt")
		check(active_menu.loadout_modal.reward_labels[4].text.contains(active_menu.call("_ultimate_name", active_menu.ultimate_ids[2])),
			"reward level 5 follows selected character")
		await tap_pad(JOY_BUTTON_B)
		check(not active_menu.loadout_modal.visible, "controller Back closes")
		var character_id: StringName = [&"gunslinger", &"desert_reaper", &"scattergunner"][character]
		gp.get_profile().add_to_set(&"boss_victory_characters", character_id)
		# Intentionally changed expectation (Mastery Pacing): level 5 is 3000 XP
		# (formerly 985).
		gp.get_profile().add_counter(StringName("mastery_xp." + String(character_id)), 3000)
		active_menu.call("_rebuild_ultimates")
		active_menu.call("_open_loadout")
		active_menu.loadout_modal.option_buttons[1].emit_signal("pressed")
		check(session.get_ultimate(character) == active_menu.ultimate_ids[1], "boss-unlocked option equips through real validation")
		active_menu.loadout_modal.option_buttons[2].emit_signal("pressed")
		check(session.get_ultimate(character) == active_menu.ultimate_ids[2], "level-5 option equips through real validation")
		check(int(active_menu.loadout_modal.xp_bar.value) == 3000, "progress bar uses actual profile XP")
		active_menu.loadout_modal.option_buttons[0].emit_signal("pressed")
		check(session.get_ultimate(character) == &"", "No Ultimate stays a valid explicit choice")
		active_menu.call("_close_loadout")
	change_scene_to_file(TITLE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_ultimates = saved_ultimates
	gp.end_debug_lease()
	ga.debug_persistence_leases -= 1
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	Input.use_accumulated_input = true
	check(stamps() == original, "all persistence files unchanged")
	check(checks >= 300, "suite completed every scenario")
	print("LOADOUT MASTERY MODAL checks=%d failures=%d captures=%d" % [checks, failures, captures])
	quit(0 if failures == 0 else 1)
