extends SceneTree

# ---------------------------------------------------------------------------
# SKILL TREES VISUAL (docs/ARCHITECTURE.md "Skill trees"): the REAL Character
# Select and its Skill Tree dialog with raw keyboard / controller input, real
# fresh / migrated / paid / read-only / save-failing profiles, EN/DE/PL at
# 1280x720 and 640x480. Layout and behaviour checks also run headless; PNG
# captures need a rendering device (`-- --out=<folder>`).
#
#   dialog    opened by the focusable Skill Tree button (real Enter), focus
#             trapped, background unfocusable, every node / cost / respec
#             button inside the viewport (scrolled as needed), resolved text,
#             real TWO-STEP purchases (purchase dialog: Enter opens the purchase
#             dialog, Right + Enter on the armed button buys), refusals named
#             INSIDE the purchase dialog,
#             the free respec preview + confirmation (Escape closes ONLY the
#             confirmation, then the dialog; Start never plays), restored
#             opener focus, the Loadout summary follows; controller D-pad /
#             south / east navigation; character tabs
#   profiles  a schema-1 veteran (retained Ultimates shown as kept, never
#             charged), a paid profile, a read-only (newer tree section)
#             profile and a failing store (accepted-but-unsaved message)
#
# Summary: "SKILL TREES VISUAL captures=N checks=N failures=0 sections=2/2".
# Run: <godot_console.exe> --path . --audio-driver Dummy \
#          --script res://tests/visual/skill_trees_visual.gd -- --out=<absolute folder>
# All four persistence leases first; in-memory profile stores only; the real
# input/locale/audio/progress files are compared by SHA-256.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const FaultyStore := preload("res://tests/fixtures/faulty_memory_profile_store.gd")
const SELECT := "res://scenes/ui/menus/character_select.tscn"
const TITLE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480)]
const LOCALES := ["en", "de", "pl"]
const SECTION_MINIMUMS := {"dialog": 240, "profiles": 28}

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
var sections_complete := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node


func check(value: bool, label: String) -> void:
	checks += 1
	section_counts[section] = int(section_counts.get(section, 0)) + 1
	if not value:
		failures += 1
		print("FAIL: [", section, "] ", label)


func begin_section(section_name: String) -> void:
	section = section_name
	section_counts[section_name] = 0
	print("SECTION ", section_name)


func end_section() -> void:
	var count := int(section_counts.get(section, 0))
	print("SECTION %s checks=%d" % [section, count])
	if count < int(SECTION_MINIMUMS.get(section, 1)):
		failures += 1
		print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [section, count, int(SECTION_MINIMUMS.get(section, 1))])
	else:
		sections_complete += 1


func _initialize() -> void:
	_run_suite.call_deferred()


func _run_suite() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	Input.use_accumulated_input = false
	begin_section("dialog")
	for dimensions in SIZES:
		for locale: String in LOCALES:
			await _dialog_scenario(dimensions, locale)
	await _controller_scenario()
	end_section()
	begin_section("profiles")
	var veteran_sizes := {"en": SIZES[0], "de": SIZES[1], "pl": SIZES[0]}
	for locale: String in LOCALES:
		await _veteran_scenario(locale, veteran_sizes[locale])
	await _read_only_scenario()
	await _save_failure_scenario()
	end_section()
	change_scene_to_file(TITLE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_ultimates = saved_ultimates
	gl.set_locale_now("en")
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	Input.use_accumulated_input = true
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	print("SKILL TREES VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
		sections_complete, SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and sections_complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func frames(count: int = 4) -> void:
	for index in range(count):
		await process_frame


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
	return control != null and control.is_visible_in_tree() and root.get_visible_rect().grow(1).encloses(control.get_global_rect())


func capture(file_name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(Paths.output_file("skill_trees", file_name + ".png"))
	captures += 1


func set_window(dimensions: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(dimensions)
	root.size = dimensions


func lease_with(store: ProfileStore) -> void:
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})


func fresh_store(points: Dictionary) -> MemoryProfileStore:
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	var profile := ProfileData.create(ProfileOwner.local_owner())
	for key: Variant in points:
		profile.economy.credit_units(StringName(key), int(points[key]) * 1800)
	profile.economy.credit_coins(1234567)
	profile.revision = 1
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(profile)
	return store


func open_select(locale: String, dimensions: Vector2i, character: int = 0) -> Control:
	set_window(dimensions)
	gl.set_locale_now(locale)
	await frames()
	session.selected_character = character
	session.set_ultimate(character, &"")
	change_scene_to_file(SELECT)
	await frames(8)
	return current_scene


func open_tree(select: Control) -> Control:
	# The focusable button through REAL keyboard input (Enter = ui_accept).
	var button: Button = select.skill_tree_button
	button.grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await frames(4)
	return select.skill_tree_modal


func focus_node(dialog: Control, node_id: StringName) -> Button:
	var button: Button = dialog.call("node_button", node_id)
	if button != null:
		button.grab_focus()
	await frames(3)
	return button


func wait_armed(dialog: Control) -> bool:
	# The purchase dialog ignores presses until it armed (two-step purchase).
	var modal: Control = dialog.purchase_modal
	for index in range(60):
		if bool(modal.call("is_armed")):
			return true
		await create_timer(0.05, true, false, true).timeout
	return false


func buy_focused(dialog: Control) -> void:
	# CHANGED CONTRACT (two-step purchase): a purchase is TWO steps with REAL keys.
	# Enter opens the purchase dialog (Cancel focused), Right reaches the
	# purchase button, Enter buys once the dialog armed.
	await tap_key(KEY_ENTER)
	await wait_armed(dialog)
	await tap_key(KEY_RIGHT)
	await tap_key(KEY_ENTER)
	await frames(2)


func modal_status(dialog: Control) -> String:
	return String((dialog.purchase_modal as Control).get("status_label").text)


func text_resolved(dialog: Control) -> bool:
	for label: Label in dialog.find_children("*", "Label", true, false):
		if label.is_visible_in_tree() and (label.text.contains("{") or label.text.contains("}")):
			print("  unresolved: ", label.text)
			return false
	for button: Button in dialog.find_children("*", "Button", true, false):
		if button.is_visible_in_tree() and button.text.contains("{"):
			return false
	return true


func all_nodes_reachable(dialog: Control) -> bool:
	# Every node, its cost line and the footer can be scrolled into view.
	var scroll: ScrollContainer = dialog.tree_scroll
	for id: StringName in dialog.node_order:
		var button: Button = dialog.call("node_button", id)
		scroll.ensure_control_visible(button)
		await frames(2)
		if not inside(button):
			print("  outside: ", id, " ", button.get_global_rect(), " ", root.get_visible_rect())
			return false
	return inside(dialog.respec_button) and inside(dialog.done_button)


# ------------------------------------------------------------------ dialog --

func _dialog_scenario(dimensions: Vector2i, locale: String) -> void:
	var tag := "%s-%dx%d" % [locale, dimensions.x, dimensions.y]
	lease_with(fresh_store({&"gunslinger": 12}))
	var select: Control = await open_select(locale, dimensions)
	var opener: Button = select.skill_tree_button
	check(inside(opener) and opener.focus_mode != Control.FOCUS_NONE, "%s: the Skill Tree button is visible and focusable" % tag)
	check(inside(select.loadout_button) and inside(select.play_button), "%s: Loadout and Play stay visible" % tag)
	var dialog: Control = await open_tree(select)
	check(dialog.visible, "%s: Enter on the button opens the Skill Tree" % tag)
	check(select.cards[0].focus_mode == Control.FOCUS_NONE and opener.focus_mode == Control.FOCUS_NONE,
		"%s: the background takes no focus" % tag)
	var focus := root.gui_get_focus_owner()
	check(focus != null and dialog.is_ancestor_of(focus), "%s: focus starts inside the dialog" % tag)
	check(inside(dialog.panel), "%s: the dialog panel lies inside the viewport (%s)" % [tag, dialog.panel.get_global_rect()])
	# CHANGED CONTRACT (Sentinel Revolvers): the Gunslinger tree also sells Sentinel
	# Revolvers, so it shows six nodes (like the Reaper's Warden Blades tree).
	# CHANGED CONTRACT (character base stats): + the three base-stat nodes (nine in total).
	check(String(dialog.character_id) == "gunslinger" and (dialog.node_order as Array).size() == 9
		and (dialog.node_order as Array).has(&"gunslinger.passive.sentinel_revolvers")
		and (dialog.node_order as Array).has(&"gunslinger.vitality"), "%s: nine Gunslinger nodes" % tag)
	check(text_resolved(dialog), "%s: every visible text is resolved" % tag)
	check(String(dialog.points_label.text).contains("12"), "%s: the 12 available points are shown (%s)" % [tag, dialog.points_label.text])
	check(dialog.find_children("*", "ProgressBar", true, false).is_empty(), "%s: no XP / mastery bar" % tag)
	var damage_text := String(dialog.call("node_text", &"gunslinger.weapon_damage"))
	check(damage_text.contains("0/3") and damage_text.contains("1"), "%s: Weapon Damage shows rank 0/3 and the next cost (%s)" % [tag, damage_text.replace("\n", " | ")])
	var sun_text := String(dialog.call("node_text", &"gunslinger.ultimate.sun_lance"))
	check(sun_text.contains("6"), "%s: Sun Lance shows its cost 6" % tag)
	var shard_text := String(dialog.call("node_text", &"gunslinger.shard_radius"))
	check(shard_text.contains(LocText.translate("Shard Magnet")), "%s: the radius node names Mutation Shards (Shard Magnet)" % tag)
	check(await all_nodes_reachable(dialog), "%s: every node and the footer can be scrolled into view" % tag)
	await capture("tree-fresh-%s" % tag)
	# Refusal first: the Ultimate before its prerequisite. CHANGED CONTRACT
	# (two-step purchase): Enter opens the purchase dialog, which explains the lock
	# in place (purchase disabled, Back focused); nothing outside it.
	await focus_node(dialog, &"gunslinger.ultimate.sun_lance")
	await tap_key(KEY_ENTER)
	check(bool(dialog.call("is_purchase_open")) and modal_status(dialog) == LocText.tr_format("Locked: requires {node} rank {rank}.",
		{"node": LocText.translate("Weapon Damage"), "rank": 1}), "%s: the purchase dialog names the prerequisite" % tag)
	check(bool(dialog.purchase_modal.confirm_button.disabled) and root.gui_get_focus_owner() == dialog.purchase_modal.cancel_button,
		"%s: the purchase button is disabled, Back is focused" % tag)
	check(String(dialog.message_label.text).is_empty(), "%s: no stray refusal message outside the dialog" % tag)
	await tap_key(KEY_ESCAPE)
	check(not bool(dialog.call("is_purchase_open")) and dialog.visible
		and root.gui_get_focus_owner() == dialog.call("node_button", &"gunslinger.ultimate.sun_lance"),
		"%s: Escape closes only the purchase dialog and restores the node's focus" % tag)
	check(int(gp.get_wallet_view(&"gunslinger").points) == 12, "%s: a refusal spends nothing" % tag)
	# Opening alone never buys.
	await focus_node(dialog, &"gunslinger.weapon_damage")
	await tap_key(KEY_ENTER)
	check(bool(dialog.call("is_purchase_open")) and int(gp.get_wallet_view(&"gunslinger").points) == 12
		and root.gui_get_focus_owner() == dialog.purchase_modal.cancel_button, "%s: Enter on a node only opens the dialog (Cancel focused)" % tag)
	await capture("tree-purchase-open-%s" % tag)
	await tap_key(KEY_ESCAPE)
	# Real purchases (two steps with real keys).
	await buy_focused(dialog)
	check(int(gp.get_wallet_view(&"gunslinger").points) == 11 and gp.get_profile().skill_trees.rank(&"gunslinger", &"gunslinger.weapon_damage") == 1,
		"%s: the confirmed dialog bought Weapon Damage rank 1 (12 -> 11)" % tag)
	check(String(dialog.call("node_text", &"gunslinger.weapon_damage")).contains("1/3"), "%s: the node shows rank 1/3" % tag)
	check(String(dialog.points_label.text).contains("11"), "%s: the point readout follows" % tag)
	await buy_focused(dialog)
	await buy_focused(dialog)
	await tap_key(KEY_ENTER)
	check(int(gp.get_wallet_view(&"gunslinger").points) == 6 and modal_status(dialog) == LocText.translate("Highest rank reached. Nothing was changed."),
		"%s: ranks 2-3 cost 2+3; a fourth opening shows the highest rank, not buyable" % tag)
	await tap_key(KEY_ESCAPE)
	await focus_node(dialog, &"gunslinger.ultimate.sun_lance")
	await buy_focused(dialog)
	check(bool(gp.is_ultimate_unlocked(&"sun_lance")) and int(gp.get_wallet_view(&"gunslinger").points) == 0,
		"%s: Sun Lance bought for 6" % tag)
	check(String(dialog.call("node_text", &"gunslinger.ultimate.sun_lance")).contains(LocText.translate("Owned")),
		"%s: the Ultimate node shows Owned" % tag)
	await focus_node(dialog, &"gunslinger.walk_speed")
	await tap_key(KEY_ENTER)
	check(modal_status(dialog) == LocText.tr_format("Not enough Skill Points: you have {points}, this costs {cost}. {missing} missing.",
		{"points": 0, "cost": 1, "missing": 1}), "%s: the insufficient-funds state is in the SAME dialog with exact numbers" % tag)
	check(bool(dialog.purchase_modal.confirm_button.disabled), "%s: the purchase is blocked" % tag)
	await capture("tree-insufficient-%s" % tag)
	await tap_key(KEY_ESCAPE)
	check(text_resolved(dialog), "%s: texts stay resolved after actions" % tag)
	await capture("tree-paid-%s" % tag)
	# Keyboard navigation stays inside and follows the tree.
	await focus_node(dialog, &"gunslinger.weapon_damage")
	await tap_key(KEY_DOWN)
	var below := root.gui_get_focus_owner()
	check(below != null and dialog.is_ancestor_of(below), "%s: Down stays inside the dialog" % tag)
	for index in range(16):
		await tap_key(KEY_TAB)
		var owner := root.gui_get_focus_owner()
		check(owner != null and dialog.is_ancestor_of(owner), "%s: Tab remains trapped (%d)" % [tag, index])
	# Start never plays; the Loadout shortcut waits.
	await tap_key(KEY_M)
	check(not select.loadout_modal.visible and dialog.visible, "%s: M cannot open the Loadout over the Skill Tree" % tag)
	session.set_ultimate(0, &"sun_lance")
	select.call("_play")
	select.call("_back")
	check(current_scene == select and not bool(select.leaving), "%s: Play / Back are guarded while open" % tag)
	# Respec: preview + confirmation, Escape closes the confirmation only.
	dialog.respec_button.grab_focus()
	await frames(2)
	check(inside(dialog.respec_button) and String(dialog.respec_button.text).contains("12"),
		"%s: the respec button names the 12-point refund (%s)" % [tag, dialog.respec_button.text])
	await tap_key(KEY_ENTER)
	check(bool(dialog.call("is_confirming")), "%s: Enter opens the respec confirmation" % tag)
	var confirm_text := String(dialog.confirm_text.text)
	check(confirm_text.contains("12") and confirm_text.contains(LocText.translate("Coins are not affected.")),
		"%s: the confirmation states the exact refund and that Coins stay" % tag)
	check(confirm_text.contains(LocText.translate("Sun Lance")), "%s: the bought Ultimate is named as removed" % tag)
	check(root.gui_get_focus_owner() == dialog.cancel_button, "%s: Cancel is the safe default focus" % tag)
	check(inside(dialog.confirm_button) and inside(dialog.cancel_button), "%s: confirmation buttons inside the viewport" % tag)
	await capture("tree-respec-confirm-%s" % tag)
	await tap_key(KEY_ESCAPE)
	check(not bool(dialog.call("is_confirming")) and dialog.visible, "%s: Escape closes ONLY the confirmation" % tag)
	check(root.gui_get_focus_owner() == dialog.respec_button, "%s: focus returns to the respec button" % tag)
	check(int(gp.get_wallet_view(&"gunslinger").points) == 0, "%s: cancelling refunds nothing" % tag)
	await tap_key(KEY_ENTER)
	await tap_key(KEY_LEFT)
	check(root.gui_get_focus_owner() == dialog.confirm_button, "%s: Left reaches Reset tree" % tag)
	await tap_key(KEY_ENTER)
	check(int(gp.get_wallet_view(&"gunslinger").points) == 12 and int(gp.get_wallet_view(&"gunslinger").coins) == 1234567,
		"%s: the confirmed respec returned 12 points; Coins unchanged" % tag)
	check(session.get_ultimate(0) == &"" and not bool(gp.is_ultimate_unlocked(&"sun_lance")),
		"%s: the selected bought Ultimate is removed and the selection is No Ultimate" % tag)
	check(String(dialog.message_label.text) == LocText.render(LocText.msg("Skill tree reset: {refund} Skill Points returned.",
		{"refund": 12})), "%s: the result message names the refund" % tag)
	check(dialog.respec_button.disabled, "%s: nothing left to reset" % tag)
	# Character tabs: another character's own tree and points.
	var reaper_tab: Button = dialog.tab_buttons[dialog.tab_ids.find(&"desert_reaper")]
	reaper_tab.emit_signal("pressed")
	await frames(3)
	check(String(dialog.character_id) == "desert_reaper" and String(dialog.points_label.text).contains("0")
		and dialog.call("node_button", &"desert_reaper.ultimate.titan_scythe") != null, "%s: the Reaper tab shows the Reaper tree" % tag)
	check(text_resolved(dialog), "%s: the Reaper tree is resolved" % tag)
	# Escape closes the dialog and restores the opener's focus.
	await tap_key(KEY_ESCAPE)
	check(not dialog.visible and current_scene == select, "%s: Escape closes the dialog (no Back leakage)" % tag)
	check(root.gui_get_focus_owner() == opener, "%s: focus returns to the Skill Tree button" % tag)
	check(String(select.wallet_label.text).contains("12") and String(select.wallet_label.text).contains(LocText.translate("No Ultimate")),
		"%s: the Loadout summary reflects the tree changes" % tag)


func _controller_scenario() -> void:
	var tag := "controller"
	lease_with(fresh_store({&"scattergunner": 3}))
	var select: Control = await open_select("en", Vector2i(1280, 720), 2)
	gi._on_pad_activity(7)
	gi.set_prompt_family(&"xbox")
	select.skill_tree_button.grab_focus()
	await frames(2)
	await tap_pad(JOY_BUTTON_A)
	var dialog: Control = select.skill_tree_modal
	check(dialog.visible and String(dialog.character_id) == "scattergunner", "%s: A opens the selected character's tree" % tag)
	await focus_node(dialog, &"scattergunner.weapon_damage")
	await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	check(root.gui_get_focus_owner() == dialog.call("node_button", &"scattergunner.walk_speed"),
		"%s: D-pad Right moves to the next branch" % tag)
	await tap_pad(JOY_BUTTON_A)
	check(bool(dialog.call("is_purchase_open")) and gp.get_profile().skill_trees.rank(&"scattergunner", &"scattergunner.walk_speed") == 0,
		"%s: A opens the purchase dialog, nothing bought yet" % tag)
	check(dialog.purchase_modal.prompts.get_glyphs().size() > 0, "%s: the dialog shows controller prompts" % tag)
	await tap_pad(JOY_BUTTON_A)
	check(gp.get_profile().skill_trees.rank(&"scattergunner", &"scattergunner.walk_speed") == 0,
		"%s: an immediate second A (Cancel focused, not armed) never buys" % tag)
	await tap_pad(JOY_BUTTON_A)
	await wait_armed(dialog)
	await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	await tap_pad(JOY_BUTTON_A)
	check(gp.get_profile().skill_trees.rank(&"scattergunner", &"scattergunner.walk_speed") == 1
		and not bool(dialog.call("is_purchase_open")), "%s: D-pad Right + A on the armed purchase button buys once" % tag)
	check(root.gui_get_focus_owner() == dialog.call("node_button", &"scattergunner.walk_speed"), "%s: focus returns to the node" % tag)
	# CHANGED CONTRACT (Scrap Guardians): Walking Speed now gates TWO tier-1 stride
	# siblings, Dragon Breath and Scrap Guardians (6 SP). D-pad Down follows a
	# connection to one of them; both must be reachable by the controller,
	# the new passive node included, and the Ultimate is still reached.
	var dragon: Control = dialog.call("node_button", &"scattergunner.ultimate.dragon_breath")
	var scrap: Control = dialog.call("node_button", &"scattergunner.passive.scrap_guardians")
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	var landed := root.gui_get_focus_owner()
	check(scrap != null and dragon != null and (landed == dragon or landed == scrap),
		"%s: D-pad Down follows a Walking Speed connection (Dragon Breath / Scrap Guardians)" % tag)
	if landed == dragon:
		await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	check(root.gui_get_focus_owner() == scrap and String(dialog.call("detail_text")).findn("Scrap Guardians") >= 0,
		"%s: the controller reaches the new Scrap Guardians node and its detail" % tag)
	await tap_pad(JOY_BUTTON_DPAD_LEFT)
	check(root.gui_get_focus_owner() == dragon, "%s: D-pad Left from Scrap Guardians reaches Dragon Breath" % tag)
	await tap_pad(JOY_BUTTON_START)
	check(current_scene == select and dialog.visible, "%s: Start cannot launch a run under the dialog" % tag)
	await tap_pad(JOY_BUTTON_B)
	check(not dialog.visible and root.gui_get_focus_owner() == select.skill_tree_button, "%s: B closes and restores focus" % tag)
	await capture("tree-controller-closed")


# ---------------------------------------------------------------- profiles --

func _veteran_scenario(locale: String, dimensions: Vector2i) -> void:
	var tag := "veteran-%s-%dx%d" % [locale, dimensions.x, dimensions.y]
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = JSON.stringify({"format": ProfileCodec.FORMAT, "schema_version": 1,
		"profile_id": "local", "owner": {"kind": "local", "account": ""}, "revision": 3, "grant_sequence": 0,
		"counters": {"mastery_xp.desert_reaper": 3000}, "bests": {}, "sets": {"boss_victory_characters": ["desert_reaper"]},
		"achievements": {}, "unlocks": {}}, "\t", true)
	lease_with(store)
	check(int(gp.get_wallet_view(&"desert_reaper").points) == 15, "%s: the real codec migrated 3000 XP into 15 points" % tag)
	var select: Control = await open_select(locale, dimensions, 1)
	var dialog: Control = await open_tree(select)
	check(dialog.visible and String(dialog.character_id) == "desert_reaper", "%s: the Reaper tree is open" % tag)
	var titan := String(dialog.call("node_text", &"desert_reaper.ultimate.titan_scythe"))
	var harvest := String(dialog.call("node_text", &"desert_reaper.ultimate.last_harvest"))
	# CHANGED CONTRACT (tree node layout): the node shows the short state word; the
	# detail panel carries the full sentence.
	check(titan.contains(LocText.translate("Owned (kept)")) and harvest.contains(LocText.translate("Owned (kept)")),
		"%s: both retained Ultimates show as kept" % tag)
	check(not titan.contains("6"), "%s: a kept Ultimate shows no price" % tag)
	await focus_node(dialog, &"desert_reaper.ultimate.titan_scythe")
	check(String(dialog.call("detail_text")).contains(LocText.translate("Owned: kept from earlier progress")),
		"%s: the detail panel explains the kept Ultimate" % tag)
	await tap_key(KEY_ENTER)
	check(int(gp.get_wallet_view(&"desert_reaper").points) == 15 and modal_status(dialog) == LocText.translate(
		"You already own this Ultimate from earlier progress. Nothing was changed.")
		and bool(dialog.purchase_modal.confirm_button.disabled), "%s: a kept Ultimate is never charged" % tag)
	await tap_key(KEY_ESCAPE)
	# Warden Blades sits beside Last Harvest (both need Walking
	# Speed only; owning Last Harvest never unlocks it and is never required).
	var warden := String(dialog.call("node_text", &"desert_reaper.passive.warden_blades"))
	check(warden.contains(LocText.translate("Warden Blades")) and warden.contains(LocText.tr_format("Locked: {cost} SP", {"cost": 6})),
		"%s: Warden Blades is locked behind Walking Speed (6 SP) although Last Harvest is owned" % tag)
	await focus_node(dialog, &"desert_reaper.shard_radius")
	await buy_focused(dialog)
	dialog.respec_button.grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	var text := String(dialog.confirm_text.text)
	check(text.contains("1") and text.contains(LocText.translate("Titan Scythe")) and text.contains(LocText.translate("Last Harvest")),
		"%s: the confirmation refunds the 1 paid point and lists both kept Ultimates" % tag)
	await capture("tree-%s" % tag)
	await tap_key(KEY_LEFT)
	await tap_key(KEY_ENTER)
	check(int(gp.get_wallet_view(&"desert_reaper").points) == 15 and bool(gp.is_ultimate_unlocked(&"titan_scythe"))
		and bool(gp.is_ultimate_unlocked(&"last_harvest")), "%s: after the respec both kept Ultimates stay; 15 points again" % tag)
	check(text_resolved(dialog) and inside(dialog.panel), "%s: resolved and inside" % tag)
	await tap_key(KEY_ESCAPE)


func _read_only_scenario() -> void:
	var tag := "read-only"
	var profile := ProfileData.create(ProfileOwner.local_owner())
	profile.economy.credit_units(&"gunslinger", 9 * 1800)
	var data: Dictionary = JSON.parse_string(ProfileCodec.encode(profile))
	(data.skill_trees as Dictionary).version = 2
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = JSON.stringify(data, "\t", true)
	lease_with(store)
	var select: Control = await open_select("en", Vector2i(640, 480))
	var dialog: Control = await open_tree(select)
	check(dialog.visible and String(dialog.status_label.text) == LocText.translate("This progress file is read-only. Nothing can be bought or reset."),
		"%s: the read-only status is shown" % tag)
	await focus_node(dialog, &"gunslinger.weapon_damage")
	await tap_key(KEY_ENTER)
	await wait_armed(dialog)
	dialog.call("confirm_purchase")
	check(store.writes == 0 and gp.get_profile().skill_trees.node_count(&"gunslinger") == 0
		and modal_status(dialog) == LocText.translate("This progress file is read-only. Nothing can be bought or reset.")
		and bool(dialog.purchase_modal.confirm_button.disabled),
		"%s: the purchase dialog refuses truthfully (read-only), nothing written" % tag)
	await capture("tree-%s-dialog" % tag)
	await tap_key(KEY_ESCAPE)
	check(dialog.respec_button.disabled, "%s: the respec is unavailable" % tag)
	await capture("tree-%s" % tag)
	await tap_key(KEY_ESCAPE)


func _save_failure_scenario() -> void:
	var tag := "save-failed"
	var store := FaultyStore.new(ProfileOwner.local_owner())
	var profile := ProfileData.create(ProfileOwner.local_owner())
	profile.economy.credit_units(&"gunslinger", 5 * 1800)
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(profile)
	lease_with(store)
	store.fail_writes = true
	var select: Control = await open_select("de", Vector2i(1280, 720))
	var dialog: Control = await open_tree(select)
	await focus_node(dialog, &"gunslinger.walk_speed")
	await buy_focused(dialog)
	var accepted := LocText.render(LocText.msg("Bought {name} rank {rank} for {cost} Skill Points.",
		{"name": LocText.translate("Walking Speed"), "rank": 1, "cost": 1}))
	check(String(dialog.message_label.text).begins_with(accepted) and String(dialog.message_label.text).length() > accepted.length(),
		"%s: the purchase is accepted AND says it is not saved yet (%s)" % [tag, dialog.message_label.text])
	check(String(dialog.status_label.text) == LocText.translate("Progress could not be saved yet. Your changes are kept for this session and the game will try again."),
		"%s: the status names the pending save" % tag)
	check(int(gp.get_wallet_view(&"gunslinger").points) == 4, "%s: the accepted change is kept in memory" % tag)
	var again: Dictionary = dialog.call("open_purchase", &"gunslinger.walk_speed")
	check(int(again.get("target_rank", 0)) == 2 and int(again.get("cost", 0)) == 2,
		"%s: pending save is never sold twice: the next offer is rank 2 for 2" % tag)
	dialog.call("close_purchase")
	await capture("tree-%s" % tag)
	store.fail_writes = false
	check(gp.flush_now(), "%s: the retry saves" % tag)
	await tap_key(KEY_ESCAPE)
