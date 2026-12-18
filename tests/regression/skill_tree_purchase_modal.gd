extends SceneTree

# ---------------------------------------------------------------------------
# SKILL TREE PURCHASE MODAL (docs/ARCHITECTURE.md "Skill trees", purchase
# dialog): the REAL Character Select, its Skill Tree dialog and the ONE
# shared purchase dialog with raw keyboard / mouse / controller input on
# in-memory profiles. Headless (layout + behaviour); captures live in
# tests/visual/skill_tree_purchase_visual.gd. Import the project in the
# editor first.
#
#   every      every node of all three trees and the Shared page opens the
#              SAME dialog with name, target rank, cost, payer and balance;
#              a press never buys; Cancel is the initial focus
#   input      the opening press / a held Confirm / key echo / a double click
#              never buy; one armed press buys exactly one rank; Back closes
#              only the top layer and restores the node's focus; no Back /
#              Start / M leaks to Character Select
#   states     insufficient funds (have, cost, missing; purchase disabled, Back
#              active) and a locked prerequisite in the SAME layout; owned /
#              maxed / retained; read-only and active-run gates
#   live       a stale quote (the profile changed under the open dialog) is
#              refused and re-rendered, never a different transaction; a
#              foreign payer / node is refused without any purchase call
#   save       accepted-and-saved vs accepted-pending-save vs refused are
#              distinguished; a pending save is never paid twice
#   warden     the Reaper buys Warden Blades through the dialog (6 SP after
#              Walking Speed 1; Last Harvest never required), nothing is
#              equipped automatically, the Passive Loadout page and the
#              Loadout dialog equip / unequip it through the passive
#              selection dialog (slot press opens it, only its armed Equip /
#              Unequip changes the slot), the Character Select summary follows;
#              Passive Slots II / III through the Shared page
#   respec     the separate respec confirmations still work
#
# Summary: "SKILL TREE PURCHASE MODAL checks=N failures=M sections=K/7".
# Run: <godot_console.exe> --headless --path . --audio-driver Dummy \
#          --script res://tests/regression/skill_tree_purchase_modal.gd
# All four persistence leases; in-memory stores; real files compared by SHA-256.
# ---------------------------------------------------------------------------

const FaultyStore := preload("res://tests/fixtures/faulty_memory_profile_store.gd")
const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const TreeCatalog := preload("res://scripts/progression/skill_trees/skill_tree_catalog.gd")
const SharedCatalog := preload("res://scripts/progression/shared/shared_progression_catalog.gd")
const WardenRules := preload("res://scripts/passives/warden_blades_rules.gd")
const SELECT := "res://scenes/ui/menus/character_select.tscn"
const TITLE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const SECTION_MINIMUMS := {"every": 60, "input": 22, "states": 16, "live": 10, "save": 8, "warden": 22, "respec": 6}

var checks := 0
var failures := 0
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
	var saved_ultimates: Dictionary = (session.selected_ultimates as Dictionary).duplicate()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	Input.use_accumulated_input = false
	root.size = Vector2i(1280, 720)
	begin_section("every")
	await _test_every()
	end_section()
	begin_section("input")
	await _test_input()
	end_section()
	begin_section("states")
	await _test_states()
	end_section()
	begin_section("live")
	await _test_live()
	end_section()
	begin_section("save")
	await _test_save()
	end_section()
	begin_section("warden")
	await _test_warden()
	end_section()
	begin_section("respec")
	await _test_respec()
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
	print("SKILL TREE PURCHASE MODAL checks=%d failures=%d sections=%d/%d" % [checks, failures, sections_complete,
		SECTION_MINIMUMS.size()])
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


func key_event(code: Key, down: bool, echo: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = down
	event.echo = echo
	Input.parse_input_event(event)


func tap_key(code: Key) -> void:
	for down in [true, false]:
		key_event(code, down)
		await frames(2)


func tap_pad(code: JoyButton) -> void:
	for down in [true, false]:
		var event := InputEventJoypadButton.new()
		event.device = 7
		event.button_index = code
		event.pressed = down
		Input.parse_input_event(event)
		await frames(2)


func click(control: Control, double: bool = false) -> void:
	var at := control.get_global_rect().get_center()
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		event.double_click = double and down
		event.position = at
		event.global_position = at
		Input.parse_input_event(event)
		await frames(1)


func wait_armed(dialog: Control) -> bool:
	var purchase: Control = dialog.purchase_modal
	for index in range(60):
		if bool(purchase.call("is_armed")):
			return true
		await create_timer(0.05, true, false, true).timeout
	return false


func wait_picker_armed(picker: Control) -> bool:
	for index in range(60):
		if bool(picker.call("is_armed")):
			return true
		await create_timer(0.05, true, false, true).timeout
	return false


func lease_with(store: ProfileStore) -> void:
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})


func store_with(grants: Dictionary, edit: Callable = Callable()) -> MemoryProfileStore:
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	var profile := ProfileData.create(ProfileOwner.local_owner())
	for key: Variant in grants:
		profile.economy.credit_units(StringName(key), int(grants[key]) * 1800)
	profile.economy.credit_coins(4321)
	if edit.is_valid():
		edit.call(profile)
	profile.revision = 1
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(profile)
	return store


func open_select(character: int = 0, locale: String = "en") -> Control:
	gl.set_locale_now(locale)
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


func focus_node(dialog: Control, node_id: StringName) -> Button:
	var button: Button = dialog.call("node_button", node_id)
	if button != null:
		button.grab_focus()
	await frames(2)
	return button


func modal(dialog: Control) -> Control:
	return dialog.purchase_modal


func status_of(dialog: Control) -> String:
	return String(modal(dialog).get("status_label").text)


func points(character_id: StringName) -> int:
	return int(gp.get_wallet_view(character_id).points)


func buy_with_keys(dialog: Control) -> void:
	await tap_key(KEY_ENTER)
	await wait_armed(dialog)
	await tap_key(KEY_RIGHT)
	await tap_key(KEY_ENTER)
	await frames(2)


func resolved(control: Control) -> bool:
	for label: Label in control.find_children("*", "Label", true, false):
		if label.is_visible_in_tree() and (label.text.contains("{") or label.text.contains("}")):
			print("  unresolved: ", label.text)
			return false
	for button: Button in control.find_children("*", "Button", true, false):
		if button.is_visible_in_tree() and button.text.contains("{"):
			return false
	return true


# ------------------------------------------------------------------ every --

func _test_every() -> void:
	lease_with(store_with({&"gunslinger": 50, &"desert_reaper": 50, &"scattergunner": 50}))
	var select: Control = await open_select(0)
	var dialog: Control = await open_tree(select)
	if not require(dialog != null and dialog.visible, "the Skill Tree opened"):
		return
	for character_id in CHARACTER_IDS:
		var tab: Button = dialog.tab_buttons[dialog.tab_ids.find(character_id)]
		tab.emit_signal("pressed")
		await frames(3)
		var expected := TreeCatalog.all_nodes_for(character_id).size()
		check((dialog.node_order as Array).size() == expected, "%s: %d nodes in the graph" % [character_id, expected])
		for node_id: StringName in (dialog.node_order as Array).duplicate():
			var before := points(character_id)
			await focus_node(dialog, node_id)
			await tap_key(KEY_ENTER)
			var quote: Dictionary = modal(dialog).get("quote")
			var entry := TreeCatalog.node(node_id)
			check(bool(dialog.call("is_purchase_open")) and StringName(quote.get("node", &"")) == node_id
				and points(character_id) == before, "%s: a press opens the dialog, never buys" % node_id)
			check(root.gui_get_focus_owner() == modal(dialog).get("cancel_button"), "%s: Cancel is the initial focus" % node_id)
			var title := String(modal(dialog).get("title_label").text)
			check(title.contains(LocText.translate(String(entry.get("name", "")))), "%s: the dialog names the node (%s)" % [node_id, title])
			check(String(modal(dialog).get("payer_label").text) == LocText.translate(_name_of(character_id)),
				"%s: the payer is the shown character" % node_id)
			await tap_key(KEY_ESCAPE)
			check(not bool(dialog.call("is_purchase_open")) and root.gui_get_focus_owner() == dialog.call("node_button", node_id),
				"%s: Back closes the dialog and restores the node's focus" % node_id)
	# The Shared page: the payer is stated explicitly.
	dialog.call("show_page", &"shared")
	await frames(3)
	check((dialog.node_order as Array).size() == SharedCatalog.nodes().size(), "the Shared page shows every shared node")
	for node_id: StringName in (dialog.node_order as Array).duplicate():
		await focus_node(dialog, node_id)
		await tap_key(KEY_ENTER)
		check(bool(dialog.call("is_purchase_open")) and String(modal(dialog).get("payer_label").text) == LocText.tr_format(
			"{character} (shared skill for all characters)", {"character": LocText.translate(_name_of(dialog.character_id))}),
			"%s: the shared dialog names the paying character" % node_id)
		await tap_key(KEY_ESCAPE)
	await tap_key(KEY_ESCAPE)
	check(not dialog.visible and current_scene == select, "Escape closes the tree; Character Select stays")


func _name_of(character_id: StringName) -> String:
	# The source display name of a character (translated by the caller).
	for index in range(CHARACTERS.count()):
		var definition := CHARACTERS.get_definition(index)
		if definition.id == character_id:
			return definition.display_name
	return String(character_id)


# ------------------------------------------------------------------ input --

func _test_input() -> void:
	lease_with(store_with({&"gunslinger": 20}))
	var select: Control = await open_select(0)
	var dialog: Control = await open_tree(select)
	var node := &"gunslinger.weapon_damage"
	# The opening press (key down + up on the node) only opens the dialog.
	await focus_node(dialog, node)
	key_event(KEY_ENTER, true)
	await frames(2)
	key_event(KEY_ENTER, false)
	await frames(2)
	check(bool(dialog.call("is_purchase_open")), "the purchase dialog opened")
	check(not bool(modal(dialog).call("is_armed")), "it is not armed right after opening")
	# Held Confirm (the action state stays pressed): the dialog never arms.
	Input.action_press(&"ui_accept")
	await create_timer(0.5, true, false, true).timeout
	check(not bool(modal(dialog).call("is_armed")), "while Confirm is held the dialog stays disarmed")
	for index in range(5):
		key_event(KEY_ENTER, true, true)
		await frames(1)
	check(points(&"gunslinger") == 20 and bool(dialog.call("is_purchase_open")), "held Confirm / key repeat never buys")
	Input.action_release(&"ui_accept")
	await frames(2)
	check(await wait_armed(dialog), "released: the dialog arms")
	check(points(&"gunslinger") == 20 and bool(dialog.call("is_purchase_open")), "releasing the opener did not buy either")
	# Echo on the armed purchase button is swallowed.
	(modal(dialog).get("confirm_button") as Button).grab_focus()
	await frames(2)
	key_event(KEY_ENTER, true, true)
	await frames(2)
	key_event(KEY_ENTER, false)
	await frames(2)
	check(points(&"gunslinger") == 20, "a key-repeat echo on the purchase button never buys")
	# One fresh press buys exactly one rank and closes the dialog.
	await tap_key(KEY_ENTER)
	check(points(&"gunslinger") == 19 and not bool(dialog.call("is_purchase_open")), "one armed press buys exactly one rank")
	check(root.gui_get_focus_owner() == dialog.call("node_button", node), "focus returns to the node")
	check(int(dialog.purchases_accepted) == 1 and int(modal(dialog).get("purchase_requests")) == 1, "exactly one request")
	# Double click: the second click lands on the not yet armed dialog.
	var button: Button = dialog.call("node_button", node)
	await click(button)
	check(bool(dialog.call("is_purchase_open")), "a click on the node opens the dialog")
	var confirm: Button = modal(dialog).get("confirm_button")
	await frames(1)
	await click(confirm, true)
	check(points(&"gunslinger") == 19 and bool(dialog.call("is_purchase_open")), "a double click never buys")
	check(int(modal(dialog).get("early_presses_ignored")) >= 1, "the early press is counted as ignored")
	await wait_armed(dialog)
	await click(confirm)
	check(points(&"gunslinger") == 17 and not bool(dialog.call("is_purchase_open")), "a deliberate click on the armed button buys rank 2")
	# Back stack and leak guards.
	await focus_node(dialog, node)
	await tap_key(KEY_ENTER)
	await tap_key(KEY_M)
	check(not select.loadout_modal.visible and bool(dialog.call("is_purchase_open")), "M cannot open the Loadout over the dialog")
	select.call("_play")
	check(current_scene == select and not bool(select.leaving), "Play is guarded under the dialog")
	await tap_key(KEY_ESCAPE)
	check(not bool(dialog.call("is_purchase_open")) and dialog.visible, "Back closes only the purchase dialog")
	await tap_key(KEY_ESCAPE)
	check(not dialog.visible and current_scene == select and root.gui_get_focus_owner() == select.skill_tree_button,
		"the next Back closes the tree and restores the opener (no leak to the title)")
	# Controller: A opens, B closes, D-pad + A buys once armed.
	gi._on_pad_activity(7)
	gi.set_prompt_family(&"xbox")
	select.skill_tree_button.grab_focus()
	await frames(2)
	await tap_pad(JOY_BUTTON_A)
	await focus_node(dialog, node)
	await tap_pad(JOY_BUTTON_A)
	check(bool(dialog.call("is_purchase_open")), "controller A opens the dialog")
	check(not (modal(dialog).get("prompts") as PromptBar).get_glyphs().is_empty(), "the dialog shows controller prompts")
	await tap_pad(JOY_BUTTON_B)
	check(not bool(dialog.call("is_purchase_open")) and dialog.visible, "controller B closes only the dialog")
	await tap_pad(JOY_BUTTON_A)
	await wait_armed(dialog)
	await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	await tap_pad(JOY_BUTTON_A)
	check(points(&"gunslinger") == 14, "D-pad Right + A buys rank 3 (17 -> 14)")
	await tap_pad(JOY_BUTTON_B)
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()


# ----------------------------------------------------------------- states --

func _test_states() -> void:
	lease_with(store_with({&"gunslinger": 3, &"scattergunner": 0}, func(profile: ProfileData) -> void:
		profile.skill_trees.retained["ultimate.crossfire"] = "imported"))
	var select: Control = await open_select(0)
	var dialog: Control = await open_tree(select)
	# Locked prerequisite.
	await focus_node(dialog, &"gunslinger.ultimate.sun_lance")
	await tap_key(KEY_ENTER)
	check(status_of(dialog) == LocText.tr_format("Locked: requires {node} rank {rank}.", {"node": "Weapon Damage", "rank": 1})
		and bool((modal(dialog).get("confirm_button") as Button).disabled), "a locked prerequisite is explained; purchase disabled")
	check(String((modal(dialog).get("cancel_button") as Button).text) == "Back", "the refusal offers Back")
	await tap_key(KEY_ESCAPE)
	# Insufficient funds: same layout.
	await focus_node(dialog, &"gunslinger.weapon_damage")
	await buy_with_keys(dialog)
	await buy_with_keys(dialog)
	check(points(&"gunslinger") == 0, "1 + 2 spent; 0 left")
	await tap_key(KEY_ENTER)
	var short: Dictionary = modal(dialog).get("quote")
	check(int(short.shortfall) == 3 and int(short.cost) == 3 and int(short.points_before) == 0, "the quote: cost 3, have 0, missing 3")
	check(status_of(dialog) == "Not enough Skill Points: you have 0, this costs 3. 3 missing.", "the shortfall text is exact")
	check(String(modal(dialog).get("balance_label").text) == "0 Skill Points, 3 missing", "the balance row shows the shortfall")
	check(bool((modal(dialog).get("confirm_button") as Button).disabled) and root.gui_get_focus_owner() == modal(dialog).get("cancel_button"),
		"purchase disabled, Back focused")
	check(String((modal(dialog).get("confirm_button") as Button).text) == "Unlock rank 3 for 3 SP", "the button names the target rank")
	check(String(dialog.message_label.text).is_empty(), "no stray refusal message outside the dialog")
	var forced: Dictionary = dialog.call("confirm_purchase")
	check(forced.is_empty() and points(&"gunslinger") == 0, "the disabled purchase button sends no request at all")
	var direct: Dictionary = gp.purchase_skill_node(&"gunslinger", &"gunslinger.weapon_damage", 3, 3)
	check(not bool(direct.ok) and StringName(direct.reason) == &"insufficient_points" and points(&"gunslinger") == 0,
		"and GameProgress refuses the same transaction live (insufficient points)")
	await tap_key(KEY_ESCAPE)
	check(not bool(dialog.call("is_purchase_open")) and root.gui_get_focus_owner() == dialog.call("node_button", &"gunslinger.weapon_damage")
		and gp.get_profile().skill_trees.rank(&"gunslinger", &"gunslinger.weapon_damage") == 2 and String(dialog.message_label.text).is_empty(),
		"Back from the refusal: node focused, still rank 2, no refusal text leaked behind the dialog")
	# Retained Ultimate (Scattergunner).
	var tab: Button = dialog.tab_buttons[dialog.tab_ids.find(&"scattergunner")]
	tab.emit_signal("pressed")
	await frames(3)
	await focus_node(dialog, &"scattergunner.ultimate.crossfire")
	await tap_key(KEY_ENTER)
	check(status_of(dialog) == "You already own this Ultimate from earlier progress. Nothing was changed."
		and bool((modal(dialog).get("confirm_button") as Button).disabled), "a retained Ultimate is never sold")
	await tap_key(KEY_ESCAPE)
	await tap_key(KEY_ESCAPE)
	# Read-only.
	var data: Dictionary = JSON.parse_string(ProfileCodec.encode(ProfileData.create(ProfileOwner.local_owner())))
	(data.passive_loadouts as Dictionary).version = 99
	var guarded := MemoryProfileStore.new(ProfileOwner.local_owner())
	guarded.files[guarded.path_of(ProfileStore.Copy.PRIMARY)] = JSON.stringify(data, "\t", true)
	lease_with(guarded)
	select = await open_select(0)
	dialog = await open_tree(select)
	await focus_node(dialog, &"gunslinger.weapon_damage")
	await tap_key(KEY_ENTER)
	check(status_of(dialog) == "This progress file is read-only. Nothing can be bought or reset." and guarded.writes == 0,
		"a newer loadout section makes the dialog read-only")
	await tap_key(KEY_ESCAPE)
	await tap_key(KEY_ESCAPE)
	# Active run.
	lease_with(store_with({&"gunslinger": 5}))
	select = await open_select(0)
	dialog = await open_tree(select)
	var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes",
		"eligible": true})
	await focus_node(dialog, &"gunslinger.walk_speed")
	await tap_key(KEY_ENTER)
	check(status_of(dialog) == "Skill trees can only be changed between runs." and points(&"gunslinger") == 5,
		"an active run gates the dialog")
	run.abandon()
	await tap_key(KEY_ESCAPE)
	await tap_key(KEY_ESCAPE)
	check(resolved(select), "every visible text stays resolved")


# ------------------------------------------------------------------- live --

func _test_live() -> void:
	lease_with(store_with({&"gunslinger": 10, &"desert_reaper": 10}))
	var select: Control = await open_select(0)
	var dialog: Control = await open_tree(select)
	var node := &"gunslinger.walk_speed"
	await focus_node(dialog, node)
	await tap_key(KEY_ENTER)
	await wait_armed(dialog)
	# The profile changes under the open dialog (another path bought rank 1).
	check(bool(gp.purchase_skill_node(&"gunslinger", node).ok) and points(&"gunslinger") == 9, "rank 1 bought behind the dialog")
	var stale_before: int = int(gp.stale_purchases)
	var result: Dictionary = dialog.call("confirm_purchase")
	check(not bool(result.ok) and StringName(result.reason) == &"stale" and points(&"gunslinger") == 9,
		"the stale dialog is refused: no second rank, no charge")
	check(int(gp.stale_purchases) == stale_before + 1 and int(dialog.stale_refusals) == 1, "counted as stale")
	check(bool(dialog.call("is_purchase_open")) and int((modal(dialog).get("quote") as Dictionary).target_rank) == 2
		and status_of(dialog) == "The offer changed. Check the new price and confirm again.",
		"the dialog shows the NEW quote (rank 2) with the stale note")
	var renewed: Dictionary = modal(dialog).get("quote")
	check(int(renewed.cost) == 2 and int(renewed.points_before) == 9 and String(modal(dialog).get("balance_label").text) == "9 -> 7 Skill Points",
		"the new quote states the new price (2) and balance (9 -> 7)")
	check(String(dialog.message_label.text).is_empty() and gp.get_profile().skill_trees.rank(&"gunslinger", node) == 1,
		"the stale refusal stays inside the dialog; the rank is still 1")
	await wait_armed(dialog)
	result = dialog.call("confirm_purchase")
	check(bool(result.ok) and int(result.rank) == 2 and points(&"gunslinger") == 7, "confirming the new quote buys rank 2 for 2")
	# A quote naming another payer / node is refused without any purchase.
	await focus_node(dialog, node)
	await tap_key(KEY_ENTER)
	var forged: Dictionary = (modal(dialog).get("quote") as Dictionary).duplicate()
	forged["payer"] = &"desert_reaper"
	var requests: int = int(gp.skill_tree_mutations)
	dialog.call("_on_purchase_requested", forged)
	check(StringName(dialog.last_result.reason) == &"stale" and int(gp.skill_tree_mutations) == requests
		and points(&"desert_reaper") == 10 and points(&"gunslinger") == 7, "a foreign payer never executes a transaction")
	var other: Dictionary = (modal(dialog).get("quote") as Dictionary).duplicate()
	other["node"] = &"gunslinger.weapon_damage"
	dialog.call("_on_purchase_requested", other)
	check(StringName(dialog.last_result.reason) == &"stale" and gp.get_profile().skill_trees.rank(&"gunslinger",
		&"gunslinger.weapon_damage") == 0, "another node id never executes either")
	check(bool(dialog.call("is_purchase_open")) and gp.get_profile().skill_trees.rank(&"gunslinger", node) == 2
		and int(gp.skill_tree_mutations) == requests, "after both forgeries the dialog stays open and nothing changed")
	await tap_key(KEY_ESCAPE)
	check(dialog.call("confirm_purchase") == {} and points(&"gunslinger") == 7, "a closed dialog cannot be confirmed")
	await tap_key(KEY_ESCAPE)


# ------------------------------------------------------------------- save --

func _test_save() -> void:
	var faulty := FaultyStore.new(ProfileOwner.local_owner())
	var profile := ProfileData.create(ProfileOwner.local_owner())
	profile.economy.credit_units(&"gunslinger", 10 * 1800)
	faulty.files[faulty.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(profile)
	lease_with(faulty)
	var select: Control = await open_select(0, "de")
	var dialog: Control = await open_tree(select)
	await focus_node(dialog, &"gunslinger.weapon_damage")
	await buy_with_keys(dialog)
	check(String(dialog.message_label.text).begins_with(LocText.render(LocText.msg("Bought {name} rank {rank} for {cost} Skill Points.",
		{"name": LocText.msg("Weapon Damage"), "rank": 1, "cost": 1}))) and bool(dialog.last_result.saved),
		"accepted AND saved: the plain success message")
	faulty.fail_writes = true
	await buy_with_keys(dialog)
	var pending := String(dialog.message_label.text)
	check(bool(dialog.last_result.ok) and not bool(dialog.last_result.saved) and pending.length() > 0
		and pending != LocText.render(LocText.msg("Bought {name} rank {rank} for {cost} Skill Points.",
			{"name": LocText.msg("Weapon Damage"), "rank": 2, "cost": 2})), "accepted but NOT saved: the message says so")
	check(String(dialog.status_label.text) == LocText.translate("Progress could not be saved yet. Your changes are kept for this session and the game will try again."),
		"the status names the pending save")
	check(points(&"gunslinger") == 7 and int(dialog.purchases_unsaved) == 1, "the pending purchase is kept in memory once")
	await tap_key(KEY_ENTER)
	var next: Dictionary = modal(dialog).get("quote")
	check(int(next.target_rank) == 3 and int(next.cost) == 3, "the next offer is rank 3: a pending save is never sold twice")
	await tap_key(KEY_ESCAPE)
	faulty.fail_writes = false
	check(bool(gp.flush_now()), "the retry saves")
	var disk: ProfileData = faulty.load_profile().profile
	check(disk.skill_trees.rank(&"gunslinger", &"gunslinger.weapon_damage") == 2 and disk.economy.points(&"gunslinger") == 7,
		"disk: two ranks, 3 points paid, never double")
	check(resolved(dialog), "German texts are resolved")
	await tap_key(KEY_ESCAPE)
	gl.set_locale_now("en")


# ----------------------------------------------------------------- warden --

func _test_warden() -> void:
	lease_with(store_with({&"desert_reaper": 7, &"gunslinger": 16}, func(profile: ProfileData) -> void:
		profile.skill_trees.retained["ultimate.last_harvest"] = "imported"))
	var select: Control = await open_select(1)
	var dialog: Control = await open_tree(select)
	# CHANGED CONTRACT (character base stats): the Reaper tree gained the three
	# base-stat nodes Vitality / Armour / Fortune, so the graph has exactly 9
	# nodes (was 6). The six legacy nodes stay listed explicitly.
	# CHANGED CONTRACT (Phantom Executioner): the Reaper tree also sells a second
	# passive, so the graph has exactly 10 nodes; the nine earlier nodes stay
	# listed explicitly and keep their order, Phantom Executioner comes last.
	check(String(dialog.character_id) == "desert_reaper" and (dialog.node_order as Array).size() == 10,
		"the Reaper tree has exactly ten nodes (six legacy + three base-stat nodes + Phantom Executioner)")
	var shown_ids := {}
	for shown_id: StringName in dialog.node_order:
		shown_ids[String(shown_id)] = true
	var expected_ids := PackedStringArray(["desert_reaper.weapon_damage", "desert_reaper.walk_speed",
		"desert_reaper.shard_radius", "desert_reaper.ultimate.titan_scythe", "desert_reaper.ultimate.last_harvest",
		"desert_reaper.passive.warden_blades", "desert_reaper.vitality", "desert_reaper.armour", "desert_reaper.fortune",
		"desert_reaper.passive.phantom_executioner"])
	var missing_ids := PackedStringArray()
	for expected_id in expected_ids:
		if not shown_ids.has(expected_id):
			missing_ids.append(expected_id)
	check(missing_ids.is_empty() and shown_ids.size() == expected_ids.size(),
		"the Reaper graph shows the legacy stats / both Ultimates / both passives plus Vitality / Armour / Fortune (missing: %s)"
		% ", ".join(missing_ids))
	var ordered := PackedStringArray()
	for shown_id: StringName in dialog.node_order:
		ordered.append(String(shown_id))
	check(ordered == expected_ids, "the Reaper graph keeps every earlier node in place; Phantom Executioner is appended")
	var warden_node := &"desert_reaper.passive.warden_blades"
	await focus_node(dialog, warden_node)
	await tap_key(KEY_ENTER)
	check(status_of(dialog) == "Locked: requires Walking Speed rank 1.", "Warden Blades needs Walking Speed 1 (Last Harvest owned is not enough)")
	await tap_key(KEY_ESCAPE)
	await focus_node(dialog, &"desert_reaper.walk_speed")
	await buy_with_keys(dialog)
	check(points(&"desert_reaper") == 6, "Walking Speed 1 for 1")
	await focus_node(dialog, &"desert_reaper.walk_speed")
	await tap_key(KEY_DOWN)
	var below := root.gui_get_focus_owner()
	check(below == dialog.call("node_button", &"desert_reaper.ultimate.last_harvest") or below == dialog.call("node_button", warden_node),
		"Down from Walking Speed reaches its tier-1 children")
	await focus_node(dialog, warden_node)
	await tap_key(KEY_ENTER)
	check(String(modal(dialog).get("confirm_button").text) == "Unlock for 6 SP" and String(modal(dialog).get("balance_label").text)
		== "6 -> 0 Skill Points", "the dialog: Unlock for 6 SP, balance 6 -> 0")
	check(String(modal(dialog).get("effect_label").text).contains("Two spectral blades"), "the effect names the passive")
	await wait_armed(dialog)
	await tap_key(KEY_RIGHT)
	await tap_key(KEY_ENTER)
	check(gp.get_profile().skill_trees.rank(&"desert_reaper", warden_node) == 1 and points(&"desert_reaper") == 0,
		"Warden Blades bought for 6 Reaper SP")
	check(gp.get_run_passives(&"desert_reaper").is_empty() and gp.get_run_passives(&"gunslinger").is_empty(),
		"nothing is equipped automatically")
	check(String(dialog.message_label.text) == LocText.render(LocText.msg("Unlocked {name} for {cost} Skill Points. Every character can equip it on the Passive Loadout page; nothing was equipped automatically.",
		{"name": LocText.msg("Warden Blades"), "cost": 6})), "the success message points to the Passive Loadout page")
	check(String(dialog.call("node_text", warden_node)).contains("Owned"), "the node shows Owned")
	# CHANGED CONTRACT (x100 enemy-health unit): the approved x100 health unit
	# made WardenBladesRules.BASE_DAMAGE 50 (legacy 0.5); a "0.5"
	# expectation would be stale. The detail must show the EXACT
	# formatted damage-per-hit clause, not just any "50" (e.g. the armour cap).
	check(is_equal_approx(WardenRules.BASE_DAMAGE, 50.0) and LocText.format_number(WardenRules.BASE_DAMAGE, 1, 2) == "50.0",
		"WardenBladesRules.BASE_DAMAGE is exactly 50 (EN format 50.0)")
	check(String(dialog.call("detail_text")).contains(", 50.0 damage per hit, "),
		"the detail states the exact base damage: 50.0 damage per hit")
	# The Passive Loadout page equips it for the Gunslinger.
	var gun_tab: Button = dialog.tab_buttons[dialog.tab_ids.find(&"gunslinger")]
	gun_tab.emit_signal("pressed")
	await frames(3)
	dialog.call("show_page", &"loadout")
	await frames(3)
	check(bool(dialog.call("is_loadout_page")) and dialog.passive_panel.is_visible_in_tree(), "the Passive Loadout page is shown")
	var slots: Array = dialog.passive_panel.get("slot_buttons")
	check(root.gui_get_focus_owner() == slots[0], "focus starts on slot 1")
	# CHANGED CONTRACT (passive selection dialog): a slot press no longer
	# cycles the slot; it opens the selection dialog and only its armed,
	# explicit Equip changes the slot (checked here step by step).
	await tap_key(KEY_ENTER)
	var picker: Control = dialog.passive_panel.get("select_modal")
	check(picker != null and picker.visible and gp.get_run_passives(&"gunslinger").is_empty(),
		"Enter on slot 1 opens the passive selection dialog; nothing is equipped by the press")
	check(StringName(picker.get("selected")) == &"warden_blades"
		and root.gui_get_focus_owner() == picker.call("card_button", &"warden_blades"),
		"the owned Warden Blades is preselected and focused")
	check(await wait_picker_armed(picker), "the selection dialog arms")
	await tap_key(KEY_ENTER)
	check(root.gui_get_focus_owner() == picker.get("equip_button") and gp.get_run_passives(&"gunslinger").is_empty(),
		"Confirm on the card only selects it and moves focus to Equip")
	await tap_key(KEY_ENTER)
	check(gp.get_run_passives(&"gunslinger") == [&"warden_blades"], "Equip equips Warden Blades for the Gunslinger")
	check(not picker.visible and root.gui_get_focus_owner() == slots[0], "the dialog closes and slot 1 has focus again")
	# The tree tab only changes the SHOWN tree; Character Select keeps the
	# selected Reaper (and its own, still empty, passive summary).
	check(int(session.selected_character) == 1 and gp.get_run_passives(&"desert_reaper").is_empty()
		and String(select.wallet_label.text).contains(LocText.translate("Passives: none equipped")),
		"a tree tab never switches the selected character; the Reaper summary stays truthful")
	await tap_key(KEY_DOWN)
	await tap_key(KEY_ENTER)
	check(gp.get_run_passives(&"gunslinger") == [&"warden_blades"]
		and String(dialog.passive_panel.result_label.text) == "Slot 2 is locked. Unlock it with Passive Slots on the Shared page (6 SP).",
		"slot 2 is locked and explains its unlock (Passive Slots, 6 SP)")
	check(not picker.visible, "a locked slot opens no selection dialog")
	# Passive Slots II through the Shared page (Gunslinger pays 6), then III (10).
	dialog.call("show_page", &"shared")
	await frames(3)
	await focus_node(dialog, &"shared.passive_slots")
	await buy_with_keys(dialog)
	check(points(&"gunslinger") == 10 and int(gp.get_passive_loadout_view(&"gunslinger").capacity) == 2, "Passive Slots II for 6")
	await buy_with_keys(dialog)
	check(points(&"gunslinger") == 0 and int(gp.get_passive_loadout_view(&"gunslinger").capacity) == 3, "Passive Slots III for 10")
	dialog.call("show_page", &"loadout")
	await frames(3)
	# CHANGED CONTRACT (passive selection dialog): the duplicate refusal is
	# now visible BEFORE any request (Equip disabled with the reason) and a
	# forced Equip is still refused without a change.
	check(bool(dialog.passive_panel.call("open_selection", 1)) and picker.visible, "slot 2 opens the selection dialog")
	check(StringName(picker.get("selected")) == &"warden_blades" and (picker.get("equip_button") as Button).disabled
		and String((picker.get("status_label") as Label).text).contains("slot 1"),
		"Warden Blades (already in slot 1) cannot be equipped twice; the status names slot 1")
	# equip_requests counts the dialog's lifetime: exactly the one accepted
	# Equip of slot 1 above; the forced duplicate must not add a request.
	var requests_before := int(picker.get("equip_requests"))
	var accepted_before := int(dialog.passive_panel.get("equips_accepted"))
	picker.call("equip_now")
	check(requests_before == 1 and gp.get_run_passives(&"gunslinger") == [&"warden_blades"]
		and int(picker.get("equip_requests")) == requests_before
		and int(dialog.passive_panel.get("equips_accepted")) == accepted_before and picker.visible,
		"the same passive is never equipped twice (no new request; only the earlier slot 1 Equip counted)")
	await tap_key(KEY_ESCAPE)
	check(dialog.visible and not picker.visible and root.gui_get_focus_owner() == slots[1],
		"Escape cancels only the selection dialog; the tree stays and slot 2 has focus again")
	await tap_key(KEY_ESCAPE)
	check(not dialog.visible, "Escape closes the tree")
	check(int(session.selected_character) == 1 and String(select.wallet_label.text).contains(LocText.translate("Passives: none equipped")),
		"after closing the tree the Reaper is still selected and has no passive equipped")
	# Explicitly select the Gunslinger: now the summary shows ITS loadout.
	select.call("_on_card_pressed", 0)
	await frames(3)
	check(int(session.selected_character) == 0 and String(select.wallet_label.text).contains("Warden Blades"),
		"selecting the Gunslinger: the Character Select summary shows its Warden Blades")
	check(gp.get_run_passives(&"desert_reaper").is_empty(), "the Reaper loadout was never touched")
	# The Loadout dialog (M) of the selected Gunslinger carries the same slots.
	await tap_key(KEY_M)
	check(select.loadout_modal.visible and select.loadout_modal.passive_panel.is_visible_in_tree(), "the Loadout dialog shows the passive slots")
	var loadout_slots: Array = select.loadout_modal.passive_panel.get("slot_buttons")
	(loadout_slots[0] as Button).grab_focus()
	await frames(2)
	# CHANGED CONTRACT (passive selection dialog): the slot press opens the
	# dialog; its Unequip button (a real mouse click once armed) empties it.
	await tap_key(KEY_ENTER)
	var loadout_picker: Control = select.loadout_modal.passive_panel.get("select_modal")
	check(loadout_picker.visible and gp.get_run_passives(&"gunslinger") == [&"warden_blades"],
		"pressing the slot in the Loadout dialog opens the selection dialog without a change")
	check(await wait_picker_armed(loadout_picker), "the Loadout selection dialog arms")
	await click(loadout_picker.get("unequip_button"))
	await frames(2)
	check(gp.get_run_passives(&"gunslinger").is_empty() and String(select.wallet_label.text).contains(LocText.translate("Passives: none equipped")),
		"Unequip in the Loadout dialog empties the slot; the summary follows")
	check(not loadout_picker.visible and select.loadout_modal.visible and root.gui_get_focus_owner() == loadout_slots[0],
		"the selection dialog closes; the Loadout dialog stays with slot 1 focused")
	await tap_key(KEY_ESCAPE)
	check(not select.loadout_modal.visible and current_scene == select, "Escape closes the Loadout dialog")


# ----------------------------------------------------------------- respec --

func _test_respec() -> void:
	lease_with(store_with({&"desert_reaper": 7, &"gunslinger": 0}))
	gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.walk_speed")
	gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.passive.warden_blades")
	gp.equip_passive(&"gunslinger", 0, &"warden_blades")
	var select: Control = await open_select(1)
	var dialog: Control = await open_tree(select)
	dialog.respec_button.grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	check(bool(dialog.call("is_confirming")) and root.gui_get_focus_owner() == dialog.cancel_button, "the respec confirmation opens (Cancel)")
	check(String(dialog.confirm_text.text).contains("Warden Blades") and String(dialog.confirm_text.text).contains("7"),
		"it names the 7-point refund and the removed passive")
	await tap_key(KEY_LEFT)
	await tap_key(KEY_ENTER)
	check(points(&"desert_reaper") == 7 and gp.get_run_passives(&"gunslinger").is_empty(), "refund 7; every loadout cleared")
	check(String(dialog.message_label.text).contains(LocText.translate("Passives that are no longer available were unequipped."))
		or String(dialog.message_label.text).contains("unequipped"), "the result names the cleared loadouts")
	check(not bool(dialog.call("is_purchase_open")), "the respec never opened a purchase dialog")
	await tap_key(KEY_ESCAPE)
	check(not dialog.visible and current_scene == select, "closed")
