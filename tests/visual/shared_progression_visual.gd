extends SceneTree

# ---------------------------------------------------------------------------
# SHARED PROGRESSION VISUAL (docs/ARCHITECTURE.md "Shared progression"): the REAL
# Character Select -> Skill Tree dialog's Shared page and the REAL level-up
# modal's reroll button, with raw keyboard / controller input, EN/DE/PL at
# 1280x720 and 640x480. Layout and behaviour checks also run headless; PNG
# captures need a rendering device (`-- --out=<folder>`) and an editor import
# of the project first.
#
#   menu      the Shared page reached from a character tab by raw Up/Right/
#             Enter (and the controller D-pad / south), mixed ownership (two
#             payers on one node, a kept legacy right, a planned preview),
#             every node and the footer reachable inside the viewport, the
#             payer switch through the tabs (every wallet shown), a real
#             purchase, the SHARED respec confirmation (exact refund per
#             payer, kept rights, Cancel is the default focus, Escape closes
#             only the confirmation, then the dialog, the opener's focus is
#             restored) and the separate per-character respec confirmation
#   profiles  read-only (newer shared section) and an accepted-but-unsaved
#             purchase (failing in-memory store), both on the Shared page
#   reroll    the real level-up modal: LOCKED (fresh profile) in EN/DE/PL at
#             both sizes, and OWNED "Reroll (3)" for comparison
#
# Captures (file names carry scene, locale and size; nothing is overwritten):
#   shared-<locale>-<WxH>.png, shared-respec-<locale>-<WxH>.png,
#   char-respec-en-1280x720.png, shared-readonly-en-1280x720.png,
#   shared-unsaved-de-640x480.png, reroll-locked-<locale>-<WxH>.png,
#   reroll-owned-en-1280x720.png
# Summary: "SHARED PROGRESSION VISUAL captures=N checks=N failures=M sections=K/3".
# Run: <godot_console.exe> --path . --audio-driver Dummy \
#          --script res://tests/visual/shared_progression_visual.gd -- --out=<absolute folder>
# All four persistence leases first; in-memory profile stores only; the real
# input/locale/audio/progress files are compared by SHA-256.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const FaultyStore := preload("res://tests/fixtures/faulty_memory_profile_store.gd")
const Shared := preload("res://scripts/progression/profiles/profile_shared_progression.gd")
const SharedRules := preload("res://scripts/progression/shared/shared_progression_rules.gd")
const SELECT := "res://scenes/ui/menus/character_select.tscn"
const TITLE := "res://scenes/ui/menus/title_screen.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const OUTPUT := "shared_progression"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480)]
const LOCALES := ["en", "de", "pl"]
const SECTION_MINIMUMS := {"menu": 150, "profiles": 8, "reroll": 30}
const CAPACITY := &"shared.cure_capacity"
const INSIGHT := &"shared.insight"
const REROLLS := &"shared.rerolls"
const PASSIVE := &"shared.passive_slots"
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const LOCKED_LABEL := {"en": "Reroll (locked)", "de": "Neu würfeln (gesperrt)", "pl": "Losuj ponownie (zablokowane)"}
const FLOW_UPGRADE := 2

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


func require(value: bool, label: String) -> bool:
	check(value, "REQUIRED: " + label)
	return value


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
	var saved_mode: int = session.selected_mode
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	Input.use_accumulated_input = false
	begin_section("menu")
	for dimensions in SIZES:
		for locale: String in LOCALES:
			await _menu_scenario(dimensions, locale)
	await _controller_scenario()
	end_section()
	begin_section("profiles")
	await _read_only_scenario()
	await _unsaved_scenario()
	end_section()
	begin_section("reroll")
	for dimensions in SIZES:
		for locale: String in LOCALES:
			await _locked_reroll_scenario(dimensions, locale)
	await _owned_reroll_scenario()
	end_section()
	paused = false
	change_scene_to_file(TITLE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	session.selected_ultimates = saved_ultimates
	gl.set_locale_now("en")
	set_window(SIZES[0])
	gi.reset_settings()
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
	print("SHARED PROGRESSION VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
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
	root.get_texture().get_image().save_png(Paths.output_file(OUTPUT, file_name + ".png"))
	captures += 1


func set_window(dimensions: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(dimensions)
	root.size = dimensions


func size_tag(dimensions: Vector2i) -> String:
	return "%dx%d" % [dimensions.x, dimensions.y]


func lease_with(store: ProfileStore) -> void:
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})


func mixed_profile() -> ProfileData:
	# Two payers on the pouch, a kept legacy reroll right, one paid Insight
	# rank, wallets 20 / 12 / 9 after spending, a planned (unbought) node.
	var profile := ProfileData.create(ProfileOwner.local_owner())
	profile.economy.credit_units(&"gunslinger", 24 * 1800)
	profile.economy.credit_units(&"desert_reaper", 20 * 1800)
	profile.economy.credit_units(&"scattergunner", 12 * 1800)
	SharedRules.purchase(profile, &"gunslinger", CAPACITY)
	SharedRules.purchase(profile, &"desert_reaper", CAPACITY)
	SharedRules.purchase(profile, &"scattergunner", INSIGHT)
	profile.shared_progression.set_retained(REROLLS, 1, Shared.RETAINED_LEGACY_REROLLS)
	profile.shared_progression.migration = {"from_schema": 3}
	profile.revision = 1
	return profile


func store_of(profile: ProfileData) -> MemoryProfileStore:
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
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
	var button: Button = select.skill_tree_button
	button.grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await frames(4)
	return select.skill_tree_modal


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
	var scroll: ScrollContainer = dialog.tree_scroll
	for id: StringName in dialog.node_order:
		var button: Button = dialog.call("node_button", id)
		scroll.ensure_control_visible(button)
		await frames(2)
		if not inside(button):
			print("  outside: ", id, " ", button.get_global_rect(), " ", root.get_visible_rect())
			return false
	return inside(dialog.respec_button) and inside(dialog.done_button) and inside(dialog.page_button(&"shared"))


func wait_armed(dialog: Control) -> bool:
	# The purchase dialog ignores presses until it armed (two-step purchase).
	var modal: Control = dialog.purchase_modal
	for index in range(60):
		if bool(modal.call("is_armed")):
			return true
		await create_timer(0.05, true, false, true).timeout
	return false


func buy_focused(dialog: Control) -> void:
	# CHANGED CONTRACT (two-step purchase): Enter opens the purchase dialog (Cancel
	# focused); Right + Enter on the armed purchase button buys.
	await tap_key(KEY_ENTER)
	await wait_armed(dialog)
	await tap_key(KEY_RIGHT)
	await tap_key(KEY_ENTER)
	await frames(2)


func modal_status(dialog: Control) -> String:
	return String((dialog.purchase_modal as Control).get("status_label").text)


func to_shared_page(dialog: Control) -> bool:
	# RAW keyboard: from the first node Up reaches the selected (character)
	# page button, Right the Shared page button, Enter opens it.
	var first: Button = dialog.call("node_button", dialog.node_order[0])
	first.grab_focus()
	await frames(2)
	await tap_key(KEY_UP)
	var ok: bool = root.gui_get_focus_owner() == dialog.page_button(&"character")
	await tap_key(KEY_RIGHT)
	ok = ok and root.gui_get_focus_owner() == dialog.page_button(&"shared")
	await tap_key(KEY_ENTER)
	await frames(3)
	return ok and bool(dialog.call("is_shared_page"))


# ------------------------------------------------------------------- menu --

func _menu_scenario(dimensions: Vector2i, locale: String) -> void:
	var tag := "%s %s" % [locale, size_tag(dimensions)]
	lease_with(store_of(mixed_profile()))
	var select: Control = await open_select(locale, dimensions, 0)
	var opener: Button = select.skill_tree_button
	var dialog: Control = await open_tree(select)
	if not require(dialog != null and dialog.visible, "%s: the Skill Tree dialog opened" % tag):
		return
	check(await to_shared_page(dialog), "%s: raw Up / Right / Enter reach the Shared page from a character tab" % tag)
	# CHANGED CONTRACT (Thunder Totem): the shared passive node is appended sixth;
	# the five earlier nodes keep their order.
	check(dialog.node_order.size() == Contract.SHARED_NODE_COUNT and dialog.node_order[0] == CAPACITY
		and dialog.node_order[4] == PASSIVE and dialog.node_order[5] == Contract.TOTEM_NODE,
		"%s: all six shared nodes are shown (Thunder Totem last)" % tag)
	check(String(dialog.heading.text) == LocText.translate("Shared Skills: owned once for all characters"),
		"%s: the heading says the skills are owned once for all" % tag)
	check(String(dialog.points_label.text).contains(LocText.translate("Gunslinger")) and String(dialog.points_label.text).contains("20"),
		"%s: the payer (Gunslinger) and its points are shown" % tag)
	# CHANGED CONTRACT (tree node layout): each node shows name, rank and a short
	# state word; the focused node's detail panel carries effects and payers.
	var pouch := String(dialog.call("node_text", CAPACITY))
	check(pouch.contains(LocText.tr_format("Rank {rank}/{max}", {"rank": 2, "max": 2})) and pouch.contains(LocText.translate("Max")),
		"%s: the pouch shows rank 2/2, maxed" % tag)
	(dialog.call("node_button", CAPACITY) as Button).grab_focus()
	await frames(2)
	var pouch_detail := String(dialog.call("detail_text"))
	check(pouch_detail.contains(LocText.translate("Carry up to 3 Cures")) and pouch_detail.contains(LocText.translate("Highest rank reached")),
		"%s: the pouch detail names its current effect and the highest rank" % tag)
	(dialog.call("node_button", REROLLS) as Button).grab_focus()
	await frames(2)
	var rerolls := String(dialog.call("detail_text"))
	check(rerolls.contains(LocText.tr_format("Rank {rank} is kept for free from your earlier progress and is never refunded.", {"rank": 1}))
		and rerolls.contains(LocText.translate("3 level-up rerolls per run")), "%s: the reroll right is shown as kept" % tag)
	var insight := String(dialog.call("node_text", INSIGHT))
	check(insight.contains(LocText.tr_format("Available: {cost} SP", {"cost": 5})), "%s: Insight shows its next cost (5)" % tag)
	(dialog.call("node_button", INSIGHT) as Button).grab_focus()
	await frames(2)
	check(String(dialog.call("detail_text")).contains(LocText.translate("Insight 2: also see buried memories")),
		"%s: the Insight detail names the next effect" % tag)
	var slots_text := String(dialog.call("node_text", PASSIVE))
	check(slots_text.contains(LocText.tr_format("Available: {cost} SP", {"cost": 6})),
		"%s: Passive Slots is purchasable (rank II for 6, package 3a)" % tag)
	check(text_resolved(dialog), "%s: every text is resolved" % tag)
	check(await all_nodes_reachable(dialog), "%s: every node and the footer can be reached inside the window" % tag)
	var holder: Control = root.gui_get_focus_owner()
	check(holder != null and holder != opener and dialog.is_ancestor_of(holder), "%s: focus is trapped in the dialog" % tag)
	await capture("shared-%s-%s" % [locale, size_tag(dimensions)])
	# CHANGED CONTRACT (passive loadouts): Enter on Passive Slots opens the purchase
	# dialog naming the PAYER; cancelling changes nothing.
	var before := ProfileCodec.encode(gp.get_profile())
	var slots_button: Button = dialog.call("node_button", PASSIVE)
	slots_button.grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	var modal: Control = dialog.purchase_modal
	check(bool(dialog.call("is_purchase_open")) and String(modal.get("payer_label").text) == LocText.tr_format(
		"{character} (shared skill for all characters)", {"character": LocText.translate("Gunslinger")})
		and String(modal.get("balance_label").text) == LocText.tr_format("{before} -> {after} Skill Points", {"before": 20, "after": 14}),
		"%s: the shared purchase dialog names the payer and the balance 20 -> 14" % tag)
	await capture("shared-purchase-%s-%s" % [locale, size_tag(dimensions)])
	await tap_key(KEY_ESCAPE)
	check(ProfileCodec.encode(gp.get_profile()) == before and not bool(dialog.call("is_purchase_open")) and dialog.visible,
		"%s: cancelling the dialog changes nothing; the Skill Tree stays open" % tag)
	# Switch the payer through the tabs: the Reaper pays the next Insight rank.
	var reaper_tab: Button = dialog.tab_buttons[dialog.tab_ids.find(&"desert_reaper")]
	reaper_tab.emit_signal("pressed")
	await frames(3)
	check(bool(dialog.call("is_shared_page")) and String(dialog.character_id) == "desert_reaper"
		and String(dialog.points_label.text).contains(LocText.translate("Desert Reaper")),
		"%s: the Reaper tab keeps the Shared page and makes the Reaper the payer" % tag)
	var insight_button: Button = dialog.call("node_button", INSIGHT)
	insight_button.grab_focus()
	await frames(2)
	var reaper_before: int = int(gp.get_wallet_view(&"desert_reaper").points)
	var gun_before: int = int(gp.get_wallet_view(&"gunslinger").points)
	await buy_focused(dialog)
	check(int(gp.get_wallet_view(&"desert_reaper").points) == reaper_before - 5 and int(gp.get_wallet_view(&"gunslinger").points) == gun_before
		and SharedRules.insight_rank(gp.get_profile()) == 2, "%s: the confirmed dialog buys Insight 2 with the Reaper's points only" % tag)
	check(String(dialog.detail_label.text).contains(LocText.translate("Desert Reaper")),
		"%s: the focused node's detail names its payers" % tag)
	# The SHARED respec confirmation.
	dialog.respec_button.grab_focus()
	await frames(2)
	check(String(dialog.respec_button.text) == LocText.tr_format("Shared Respec: return {refund} Skill Points to their payers",
		{"refund": 4 + 13 + 3}), "%s: the shared respec button names the exact total refund (4 + 13 + 3)" % tag)
	await tap_key(KEY_ENTER)
	check(bool(dialog.call("is_confirming")) and root.gui_get_focus_owner() == dialog.cancel_button,
		"%s: the shared respec confirmation opens with Cancel focused" % tag)
	var confirm := String(dialog.confirm_text.text)
	check(confirm.contains(LocText.tr_format("{character}: +{points} Skill Points",
		{"character": LocText.translate("Gunslinger"), "points": 4}))
		and confirm.contains(LocText.tr_format("{character}: +{points} Skill Points",
		{"character": LocText.translate("Desert Reaper"), "points": 13}))
		and confirm.contains(LocText.tr_format("{character}: +{points} Skill Points",
		{"character": LocText.translate("Scattergunner"), "points": 3})),
		"%s: the exact refund per ORIGINAL payer (Gunslinger 4, Reaper 8+5, Scattergunner 3)" % tag)
	check(confirm.contains(LocText.translate("Level-up Rerolls")) and confirm.contains(
		LocText.translate("Character skill trees, Ultimates and Coins are not affected.")),
		"%s: the kept right and the untouched trees / Coins are named" % tag)
	check(String(dialog.confirm_title.text) == LocText.translate("Shared Respec")
		and String(dialog.confirm_button.text) == LocText.translate("Reset shared skills"), "%s: a clearly labeled separate respec" % tag)
	check(inside(dialog.confirm_button) and inside(dialog.cancel_button), "%s: both confirmation buttons are on screen" % tag)
	await capture("shared-respec-%s-%s" % [locale, size_tag(dimensions)])
	await tap_key(KEY_ESCAPE)
	check(not bool(dialog.call("is_confirming")) and dialog.visible, "%s: Escape closes ONLY the confirmation" % tag)
	check(SharedRules.insight_rank(gp.get_profile()) == 2, "%s: cancelling refunds nothing" % tag)
	await tap_key(KEY_ENTER)
	await tap_key(KEY_LEFT)
	await tap_key(KEY_ENTER)
	check(SharedRules.rank_of(gp.get_profile(), CAPACITY) == 0 and SharedRules.rank_of(gp.get_profile(), REROLLS) == 1
		and int(gp.get_wallet_view(&"desert_reaper").points) == reaper_before + 8,
		"%s: the confirmed shared respec refunds every payer; the kept right stays" % tag)
	if locale == "en" and dimensions == SIZES[0]:
		# The separate per-character respec names that shared skills stay.
		dialog.call("show_page", &"character")
		await frames(3)
		var reaper_tree: Dictionary = gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.weapon_damage")
		dialog.call("show_page", &"shared")
		dialog.call("show_page", &"character")
		await frames(3)
		dialog.call("open_respec_confirmation")
		await frames(2)
		check(bool(reaper_tree.ok) and bool(dialog.call("is_confirming"))
			and String(dialog.confirm_text.text).contains(LocText.translate("Shared skills are not affected."))
			and String(dialog.confirm_title.text) == LocText.translate("Free Respec"),
			"%s: the per-character respec is separate and says shared skills stay" % tag)
		await capture("char-respec-en-1280x720")
		await tap_key(KEY_ESCAPE)
	await tap_key(KEY_ESCAPE)
	check(not dialog.visible and current_scene == select, "%s: Escape closes the dialog (no Back leakage)" % tag)
	check(root.gui_get_focus_owner() == opener, "%s: focus returns to the Skill Tree button" % tag)


func _controller_scenario() -> void:
	var tag := "controller"
	lease_with(store_of(mixed_profile()))
	var select: Control = await open_select("en", SIZES[0], 1)
	gi._on_pad_activity(7)
	gi.set_prompt_family(&"xbox")
	select.skill_tree_button.grab_focus()
	await frames(2)
	await tap_pad(JOY_BUTTON_A)
	var dialog: Control = select.skill_tree_modal
	if not require(dialog.visible, "%s: A opens the dialog" % tag):
		return
	var first: Button = dialog.call("node_button", dialog.node_order[0])
	first.grab_focus()
	await frames(2)
	await tap_pad(JOY_BUTTON_DPAD_UP)
	await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	check(root.gui_get_focus_owner() == dialog.page_button(&"shared"), "%s: D-pad reaches the Shared page button" % tag)
	await tap_pad(JOY_BUTTON_A)
	await frames(2)
	check(bool(dialog.call("is_shared_page")), "%s: A opens the Shared page" % tag)
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	check(root.gui_get_focus_owner() == dialog.call("node_button", CAPACITY), "%s: Down reaches the first shared node" % tag)
	await tap_pad(JOY_BUTTON_START)
	check(dialog.visible and current_scene == select, "%s: Start never starts a run from the dialog" % tag)
	await tap_pad(JOY_BUTTON_B)
	check(not dialog.visible and root.gui_get_focus_owner() == select.skill_tree_button, "%s: B closes and restores focus" % tag)
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()


# --------------------------------------------------------------- profiles --

func _read_only_scenario() -> void:
	var tag := "read-only"
	var store := store_of(mixed_profile())
	var data: Dictionary = JSON.parse_string(String(store.files[store.path_of(ProfileStore.Copy.PRIMARY)]))
	(data["shared_progression"] as Dictionary)["version"] = Shared.VERSION + 1
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = JSON.stringify(data, "\t", true)
	lease_with(store)
	var select: Control = await open_select("en", SIZES[0], 0)
	var dialog: Control = await open_tree(select)
	if not require(dialog.visible and await to_shared_page(dialog), "%s: the Shared page opens" % tag):
		return
	check(String(dialog.status_label.text) == LocText.translate("This progress file is read-only. Nothing can be bought or reset."),
		"%s: the read-only status is shown" % tag)
	var focused: Button = dialog.call("node_button", INSIGHT)
	focused.grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	check(store.writes == 0 and bool(dialog.respec_button.disabled) and modal_status(dialog) == LocText.translate(
		"This progress file is read-only. Nothing can be bought or reset."), "%s: nothing is bought or written; respec disabled" % tag)
	await capture("shared-readonly-en-1280x720")
	await tap_key(KEY_ESCAPE)
	check(not bool(dialog.call("is_purchase_open")) and dialog.visible, "%s: Escape closes the purchase dialog first" % tag)
	await tap_key(KEY_ESCAPE)
	check(not dialog.visible, "%s: Escape closes" % tag)


func _unsaved_scenario() -> void:
	var tag := "unsaved"
	var faulty := FaultyStore.new(ProfileOwner.local_owner())
	faulty.files[faulty.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(mixed_profile())
	lease_with(faulty)
	faulty.fail_writes = true
	var select: Control = await open_select("de", SIZES[1], 2)
	var dialog: Control = await open_tree(select)
	if not require(dialog.visible and await to_shared_page(dialog), "%s: the Shared page opens" % tag):
		return
	var start: Button = dialog.call("node_button", &"shared.starting_cure")
	start.grab_focus()
	await frames(2)
	await buy_focused(dialog)
	var result: Dictionary = dialog.last_result
	check(bool(result.get("ok", false)) and not bool(result.get("saved", true)), "%s: accepted, not saved" % tag)
	check(String(dialog.message_label.text).contains(LocText.render(LocText.msg(
		"{message} It could not be saved yet; it is kept for this session and the game will try again.", {"message": ""})).strip_edges()),
		"%s: the message says accepted-but-unsaved truthfully" % tag)
	check(text_resolved(dialog) and inside(dialog.message_label), "%s: resolved and on screen (640x480, DE)" % tag)
	await capture("shared-unsaved-de-640x480")
	faulty.fail_writes = false
	await tap_key(KEY_ESCAPE)
	gl.set_locale_now("en")


# ----------------------------------------------------------------- reroll --

func new_arena(owned: bool) -> Node:
	lease_with(MemoryProfileStore.new(ProfileOwner.local_owner()))
	if owned:
		gp.get_profile().shared_progression.set_retained(REROLLS, 1, Shared.RETAINED_LEGACY_REROLLS)
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("upgrade_seed", 6262)
	change_scene_to_node(arena)
	await frames(5)
	if arena.get("run_state") == null:
		return null
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	root.gui_release_focus()
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(6)
	return arena


func _locked_reroll_scenario(dimensions: Vector2i, locale: String) -> void:
	var tag := "locked %s %s" % [locale, size_tag(dimensions)]
	set_window(dimensions)
	gl.set_locale_now(locale)
	var arena: Node = await new_arena(false)
	if not require(arena != null and int(arena.flow_state) == FLOW_UPGRADE, "%s: the real level-up modal opened" % tag):
		return
	var menu: Node = arena.upgrade_menu
	check(String(menu.reroll_button.text) == String(LOCKED_LABEL[locale]) and bool(menu.reroll_button.disabled),
		"%s: the button reads '%s' and is disabled" % [tag, LOCKED_LABEL[locale]])
	check(String(menu.get_header_text()).contains(LocText.translate("Rerolls are locked: unlock them in the Shared Skill Tree.")),
		"%s: the header names where to unlock it" % tag)
	check(String(menu.reroll_button.tooltip_text) == LocText.translate("Unlock level-up rerolls in the Shared Skill Tree."),
		"%s: the tooltip says the same" % tag)
	check(inside(menu.reroll_button) and not MenuFocus.can_focus(menu.reroll_button), "%s: visible, never focusable" % tag)
	var version: int = arena.level_ups.offer_version
	await tap_key(KEY_DOWN)
	await tap_key(KEY_DOWN)
	await tap_key(KEY_DOWN)
	check(root.gui_get_focus_owner() != menu.reroll_button and int(arena.level_ups.offer_version) == version,
		"%s: raw navigation never lands on (or triggers) the locked button" % tag)
	await capture("reroll-locked-%s-%s" % [locale, size_tag(dimensions)])
	paused = false
	change_scene_to_file(TITLE)
	await frames(4)


func _owned_reroll_scenario() -> void:
	set_window(SIZES[0])
	gl.set_locale_now("en")
	var arena: Node = await new_arena(true)
	if not require(arena != null and int(arena.flow_state) == FLOW_UPGRADE, "owned: the real level-up modal opened"):
		return
	var menu: Node = arena.upgrade_menu
	check(String(menu.reroll_button.text) == "Reroll (3)" and not bool(menu.reroll_button.disabled)
		and not String(menu.get_header_text()).contains("locked"), "owned (kept legacy right): 'Reroll (3)', enabled, no locked line")
	await capture("reroll-owned-en-1280x720")
	paused = false
	change_scene_to_file(TITLE)
	await frames(4)
