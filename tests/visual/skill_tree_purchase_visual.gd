extends SceneTree

# ---------------------------------------------------------------------------
# SKILL TREE PURCHASE VISUAL (docs/ARCHITECTURE.md "Skill trees", purchase dialog):
# REAL rendered captures of the reworked Skill Tree (graph, detail panel,
# pages, character accents) and the shared purchase dialog for all three
# characters, EN / DE / PL, 1280x720 and 640x480, plus the layout checks that
# also run headless (no clipped modal, no tiny required text, everything
# reachable). Run it once per renderer (Forward+ and Compatibility):
#
#   <godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus \
#       --script res://tests/visual/skill_tree_purchase_visual.gd -- --out=<folder>/forward
#   <godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility \
#       --script res://tests/visual/skill_tree_purchase_visual.gd -- --out=<folder>/compat
#
#   trees     every character tab, Character + Shared + Passive Loadout pages,
#             fresh and partly bought profiles; the graph connectors follow
#             ONLY real prerequisites; every node / footer inside the window
#   dialog    buyable rank-up, one-time unlock (Warden Blades), insufficient
#             funds, locked prerequisite, owned / maxed, stale offer,
#             shared payer, accepted-pending-save, success message, respec
#   layout    at 640x480 (compact) every visible required text renders at
#             >= MIN_PHYSICAL_FONT physical pixels, the purchase dialog box
#             and its buttons lie inside the window, no label is clipped
#
# Summary: "SKILL TREE PURCHASE VISUAL captures=N checks=N failures=0
# sections=3/3". Captures need a rendering device (headless runs the checks).
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const FaultyStore := preload("res://tests/fixtures/faulty_memory_profile_store.gd")
const Style := preload("res://scripts/ui/menus/skill_tree_style.gd")
const SELECT := "res://scenes/ui/menus/character_select.tscn"
const TITLE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480)]
const LOCALES := ["en", "de", "pl"]
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const Contract := preload("res://tests/fixtures/passive_contract.gd")
const MIN_PHYSICAL_FONT := 10.0
const SECTION_MINIMUMS := {"trees": 120, "dialog": 90, "layout": 30}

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
	print("RENDERER ", RenderingServer.get_current_rendering_method(), " display=", DisplayServer.get_name())
	begin_section("trees")
	for dimensions in SIZES:
		for locale: String in LOCALES:
			await _trees_scenario(dimensions, locale)
	end_section()
	begin_section("dialog")
	for dimensions in SIZES:
		for locale: String in LOCALES:
			await _dialog_scenario(dimensions, locale)
	end_section()
	begin_section("layout")
	for locale: String in LOCALES:
		await _layout_scenario(locale)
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
	print("SKILL TREE PURCHASE VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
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


func inside(control: Control) -> bool:
	return control != null and control.is_visible_in_tree() and root.get_visible_rect().grow(1).encloses(control.get_global_rect())


func capture(file_name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var renderer := String(RenderingServer.get_current_rendering_method())
	root.get_texture().get_image().save_png(Paths.output_file("skill_tree_purchase", "%s-%s.png" % [file_name, renderer]))
	captures += 1


func set_window(dimensions: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(dimensions)
	root.size = dimensions


func lease_with(store: ProfileStore) -> void:
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})


func store_with(points: Dictionary, edit: Callable = Callable()) -> ProfileStore:
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	var profile := ProfileData.create(ProfileOwner.local_owner())
	for key: Variant in points:
		profile.economy.credit_units(StringName(key), int(points[key]) * 1800)
	profile.economy.credit_coins(9876)
	if edit.is_valid():
		edit.call(profile)
	profile.revision = 1
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(profile)
	return store


func open_tree(locale: String, dimensions: Vector2i, character: int) -> Control:
	set_window(dimensions)
	gl.set_locale_now(locale)
	await frames()
	session.selected_character = character
	session.set_ultimate(character, &"")
	change_scene_to_file(SELECT)
	await frames(8)
	var select: Control = current_scene
	select.skill_tree_button.grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await frames(6)
	return select.skill_tree_modal


func wait_armed(dialog: Control) -> bool:
	for index in range(60):
		if bool(dialog.purchase_modal.call("is_armed")):
			return true
		await create_timer(0.05, true, false, true).timeout
	return false


func resolved(control: Control) -> bool:
	for label: Label in control.find_children("*", "Label", true, false):
		if label.is_visible_in_tree() and (label.text.contains("{") or label.text.contains("}")):
			print("  unresolved: ", label.text)
			return false
	for button: Button in control.find_children("*", "Button", true, false):
		if button.is_visible_in_tree() and button.text.contains("{"):
			return false
	return true


func reachable(dialog: Control) -> bool:
	var scroll: ScrollContainer = dialog.tree_scroll
	for id: StringName in dialog.node_order:
		var button: Button = dialog.call("node_button", id)
		scroll.ensure_control_visible(button)
		await frames(2)
		if not inside(button):
			print("  outside: ", id, " ", button.get_global_rect(), " ", root.get_visible_rect())
			return false
	return inside(dialog.respec_button) and inside(dialog.done_button)


func smallest_physical_font(control: Control) -> float:
	# The smallest rendered font of the visible remembered texts, in PHYSICAL
	# pixels (canvas_items stretch: virtual size x window / viewport scale).
	var scale := minf(float(root.size.x) / 1280.0, float(root.size.y) / 720.0)
	var smallest := INF
	for node: Node in control.find_children("*", "Control", true, false):
		var item := node as Control
		if item == null or not item.is_visible_in_tree() or not item.has_meta(Style.FONT_META):
			continue
		if item is Label and (item as Label).text.is_empty():
			continue
		smallest = minf(smallest, float(item.get_theme_font_size("font_size")) * scale)
	return smallest


func unclipped(control: Control) -> bool:
	# Wrapped labels must be at least as tall as their text needs.
	for label: Label in control.find_children("*", "Label", true, false):
		if not label.is_visible_in_tree() or label.text.is_empty() or label.clip_text:
			continue
		if label.size.y + 1.0 < label.get_minimum_size().y:
			print("  clipped: ", label.text.left(40), " ", label.size, " < ", label.get_minimum_size())
			return false
	return true


# ------------------------------------------------------------------ trees --

func _trees_scenario(dimensions: Vector2i, locale: String) -> void:
	var tag := "%s-%dx%d" % [locale, dimensions.x, dimensions.y]
	lease_with(store_with({&"gunslinger": 9, &"desert_reaper": 14, &"scattergunner": 2}, func(profile: ProfileData) -> void:
		var Rules := load("res://scripts/progression/skill_trees/skill_tree_rules.gd")
		Rules.purchase(profile, &"gunslinger", &"gunslinger.weapon_damage")
		Rules.purchase(profile, &"desert_reaper", &"desert_reaper.walk_speed")
		Rules.purchase(profile, &"desert_reaper", &"desert_reaper.passive.warden_blades")))
	var dialog: Control = await open_tree(locale, dimensions, 0)
	check(dialog != null and dialog.visible, "%s: the Skill Tree opened" % tag)
	check(bool(dialog.compact) == (dimensions.x < Style.COMPACT_WINDOW), "%s: compact mode follows the physical width" % tag)
	for character_id in CHARACTER_IDS:
		var tab: Button = dialog.tab_buttons[dialog.tab_ids.find(character_id)]
		tab.emit_signal("pressed")
		await frames(4)
		var who := "%s %s" % [tag, character_id]
		check(String(dialog.character_id) == String(character_id), "%s: the tab shows its tree" % who)
		# CHANGED CONTRACT (passives: Sentinel Revolvers on the Gunslinger
		# tree; Scrap Guardians on the Scattergunner tree): every
		# tree now sells one passive, so all three show 6 nodes / 3 connectors
		# (the passive's own Walking Speed I prerequisite is the third edge).
		# CHANGED CONTRACT (character base stats): + Vitality, Armour (needs Vitality I) and
		# Fortune (needs Shard Magnet I): 9 nodes and 3 + 2 = 5 real connectors.
		# CHANGED CONTRACT (Phantom Executioner): the Reaper tree has a tenth node
		# (its second passive, needs Weapon Damage I: a sixth real connector);
		# the other two keep exactly 9 nodes / 5 connectors.
		var node_count := int(Contract.ALL_NODE_COUNTS[character_id])
		var edge_count := 6 if character_id == &"desert_reaper" else 5
		check((dialog.node_order as Array).size() == node_count, "%s: %d nodes" % [who, node_count])
		check((dialog._edges as Array).size() == edge_count, "%s: connectors only for real prerequisites" % who)
		if character_id == &"desert_reaper":
			var phantom_edge := false
			for edge: Array in dialog._edges:
				phantom_edge = phantom_edge or (String(edge[0]) == "desert_reaper.weapon_damage"
					and String(edge[1]) == String(Contract.PHANTOM_NODE))
			check(phantom_edge and (dialog.node_order as Array).back() == Contract.PHANTOM_NODE,
				"%s: the Phantom Executioner node is drawn last, gated only by Weapon Damage I" % who)
		if character_id == &"scattergunner":
			var order_ids: Array[String] = []
			for item: Variant in dialog.node_order:
				order_ids.append(String(item))
			var scrap_edge := false
			for edge: Array in dialog._edges:
				scrap_edge = scrap_edge or (String(edge[0]) == "scattergunner.walk_speed"
					and String(edge[1]) == "scattergunner.passive.scrap_guardians")
			check(order_ids.has("scattergunner.passive.scrap_guardians") and scrap_edge,
				"%s: the Scrap Guardians node is drawn, gated only by Walking Speed I" % who)
		var reaper_edges_ok := true
		for edge: Array in dialog._edges:
			reaper_edges_ok = reaper_edges_ok and not String(edge[0]).contains("ultimate") and not String(edge[0]).contains("passive")
		check(reaper_edges_ok, "%s: no Ultimate or passive is a prerequisite (Last Harvest never gates Warden Blades)" % who)
		check(String(dialog.points_label.text).contains(LocText.translate(_name_of(character_id))), "%s: the wallet names the character" % who)
		check(resolved(dialog) and inside(dialog.panel), "%s: resolved and inside the window" % who)
		check(await reachable(dialog), "%s: every node and the footer can be reached" % who)
		await capture("tree-%s-%s" % [character_id, tag])
		dialog.call("show_page", &"shared")
		await frames(4)
		# CHANGED CONTRACT (Thunder Totem): six shared nodes (the passive node appended).
		check(bool(dialog.call("is_shared_page")) and (dialog.node_order as Array).size() == 6
			and (dialog.node_order as Array)[5] == &"shared.thunder_totem" and (dialog._edges as Array).is_empty(),
			"%s: the Shared page (6 nodes incl. Thunder Totem, no invented connectors)" % who)
		check(String(dialog.points_label.text).contains(LocText.translate(_name_of(character_id))), "%s: the payer is named" % who)
		check(resolved(dialog) and await reachable(dialog), "%s: shared page resolved and reachable" % who)
		await capture("shared-%s-%s" % [character_id, tag])
		dialog.call("show_page", &"loadout")
		await frames(4)
		check(bool(dialog.call("is_loadout_page")) and dialog.passive_panel.is_visible_in_tree(), "%s: the Passive Loadout page" % who)
		check(resolved(dialog) and inside(dialog.passive_panel.get("slot_buttons")[0]), "%s: loadout resolved, slot 1 visible" % who)
		await capture("loadout-%s-%s" % [character_id, tag])
		dialog.call("show_page", &"character")
		await frames(3)
	await tap_key(KEY_ESCAPE)


func _name_of(character_id: StringName) -> String:
	var catalog := load("res://scripts/characters/character_catalog.gd")
	for index in range(int(catalog.count())):
		var definition: CharacterDefinition = catalog.get_definition(index)
		if definition.id == character_id:
			return definition.display_name
	return String(character_id)


# ----------------------------------------------------------------- dialog --

func _dialog_scenario(dimensions: Vector2i, locale: String) -> void:
	var tag := "%s-%dx%d" % [locale, dimensions.x, dimensions.y]
	lease_with(store_with({&"desert_reaper": 9, &"gunslinger": 4}))
	var dialog: Control = await open_tree(locale, dimensions, 1)
	var modal: Control = dialog.purchase_modal
	var states := [
		[&"desert_reaper.walk_speed", "rankup", true],
		[&"desert_reaper.passive.warden_blades", "locked", false],
		[&"desert_reaper.ultimate.titan_scythe", "locked-ultimate", false],
	]
	for item: Array in states:
		var node_id := StringName(item[0])
		(dialog.call("node_button", node_id) as Button).grab_focus()
		await frames(2)
		await tap_key(KEY_ENTER)
		check(bool(dialog.call("is_purchase_open")), "%s %s: the dialog opened" % [tag, item[1]])
		check(not bool((modal.confirm_button as Button).disabled) == bool(item[2]), "%s %s: buyable state %s" % [tag, item[1], item[2]])
		check(inside(modal.box) and inside(modal.cancel_button) and inside(modal.confirm_button),
			"%s %s: the dialog and both buttons are inside the window" % [tag, item[1]])
		check(resolved(modal) and unclipped(modal), "%s %s: resolved, nothing clipped" % [tag, item[1]])
		await capture("dialog-%s-%s" % [item[1], tag])
		await tap_key(KEY_ESCAPE)
	# Buy Walking Speed, then Warden Blades (one-time unlock).
	for node_id: StringName in [&"desert_reaper.walk_speed", &"desert_reaper.passive.warden_blades"]:
		(dialog.call("node_button", node_id) as Button).grab_focus()
		await frames(2)
		await tap_key(KEY_ENTER)
		if node_id == &"desert_reaper.passive.warden_blades":
			check(String(modal.confirm_button.text) == LocText.tr_format("Unlock for {cost} SP", {"cost": 6}),
				"%s: the one-time unlock button" % tag)
			await capture("dialog-warden-%s" % tag)
		await wait_armed(dialog)
		await tap_key(KEY_RIGHT)
		await tap_key(KEY_ENTER)
	check(int(gp.get_wallet_view(&"desert_reaper").points) == 2, "%s: 1 + 6 paid" % tag)
	check(String(dialog.message_label.text).length() > 0 and inside(dialog.message_label), "%s: the success message is visible" % tag)
	await capture("tree-after-warden-%s" % tag)
	# Insufficient funds (rank 2 of Walking Speed costs 2; 2 left -> rank 3 costs 3).
	(dialog.call("node_button", &"desert_reaper.walk_speed") as Button).grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await wait_armed(dialog)
	await tap_key(KEY_RIGHT)
	await tap_key(KEY_ENTER)
	await tap_key(KEY_ENTER)
	check(int((modal.quote as Dictionary).shortfall) == 3 and bool(modal.confirm_button.disabled), "%s: insufficient funds" % tag)
	check(inside(modal.status_label) and unclipped(modal), "%s: the shortfall text is fully visible" % tag)
	await capture("dialog-insufficient-%s" % tag)
	await tap_key(KEY_ESCAPE)
	# A stale offer: the dialog shows a buyable rank 1, then the same rank is
	# bought behind it.
	gp.get_profile().economy.credit_units(&"desert_reaper", 2 * 1800)
	dialog.call("_render")
	(dialog.call("node_button", &"desert_reaper.shard_radius") as Button).grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await wait_armed(dialog)
	gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.shard_radius")
	dialog.call("confirm_purchase")
	check(StringName(dialog.last_result.reason) == &"stale" and String(modal.status_label.text)
		== LocText.translate("The offer changed. Check the new price and confirm again."), "%s: the stale note" % tag)
	await capture("dialog-stale-%s" % tag)
	await tap_key(KEY_ESCAPE)
	# The shared payer.
	dialog.call("show_page", &"shared")
	await frames(3)
	(dialog.call("node_button", &"shared.passive_slots") as Button).grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	check(String(modal.payer_label.text).contains(LocText.translate("Desert Reaper")), "%s: the shared payer" % tag)
	check(inside(modal.box) and unclipped(modal), "%s: the shared dialog fits" % tag)
	await capture("dialog-shared-%s" % tag)
	await tap_key(KEY_ESCAPE)
	await tap_key(KEY_ESCAPE)
	# Accepted-pending-save (one locale per size keeps the run short).
	if locale == "de":
		var faulty := FaultyStore.new(ProfileOwner.local_owner())
		var profile := ProfileData.create(ProfileOwner.local_owner())
		profile.economy.credit_units(&"scattergunner", 5 * 1800)
		faulty.files[faulty.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(profile)
		lease_with(faulty)
		faulty.fail_writes = true
		var pending: Control = await open_tree(locale, dimensions, 2)
		(pending.call("node_button", &"scattergunner.walk_speed") as Button).grab_focus()
		await frames(2)
		await tap_key(KEY_ENTER)
		await wait_armed(pending)
		await tap_key(KEY_RIGHT)
		await tap_key(KEY_ENTER)
		check(bool(pending.last_result.ok) and not bool(pending.last_result.saved) and inside(pending.status_label),
			"%s: accepted-pending-save is shown" % tag)
		await capture("tree-pending-save-%s" % tag)
		faulty.fail_writes = false
		gp.flush_now()
		await tap_key(KEY_ESCAPE)


# ----------------------------------------------------------------- layout --

func _layout_scenario(locale: String) -> void:
	var tag := "compact-%s" % locale
	lease_with(store_with({&"desert_reaper": 3}))
	var dialog: Control = await open_tree(locale, Vector2i(640, 480), 1)
	check(bool(dialog.compact), "%s: 640x480 is compact" % tag)
	check(bool(dialog.main_box.vertical), "%s: the detail panel moves below the graph" % tag)
	check(smallest_physical_font(dialog.panel) >= MIN_PHYSICAL_FONT,
		"%s: no tiny required text in the tree (%.1f px)" % [tag, smallest_physical_font(dialog.panel)])
	check(inside(dialog.panel) and unclipped(dialog.panel), "%s: the tree panel fits, nothing clipped" % tag)
	# No node title is split inside a word (e.g. DE "Laufgeschwindigkeit"):
	# a title never has more lines than words.
	var split_titles := PackedStringArray()
	for node_id: StringName in dialog.node_order:
		var title: Label = (dialog.node_labels[node_id] as Array)[0]
		if title.get_line_count() > title.text.split(" ", false).size():
			split_titles.append(title.text)
	check(split_titles.is_empty(), "%s: no compact node title breaks inside a word %s" % [tag, split_titles])
	(dialog.call("node_button", &"desert_reaper.ultimate.titan_scythe") as Button).grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	var modal: Control = dialog.purchase_modal
	check(bool(modal.compact) and smallest_physical_font(modal) >= MIN_PHYSICAL_FONT,
		"%s: no tiny text in the purchase dialog (%.1f px)" % [tag, smallest_physical_font(modal)])
	check(inside(modal.box) and inside(modal.cancel_button) and inside(modal.confirm_button) and unclipped(modal),
		"%s: the purchase dialog is not clipped" % tag)
	await capture("compact-dialog-%s" % locale)
	await tap_key(KEY_ESCAPE)
	# Nothing is bought yet, so Respec is disabled (unfocusable): move to the
	# Loadout page through its own page button. Respec is focused only below,
	# after a node has been bought and it is enabled.
	var loadout_page: Button = dialog.call("page_button", &"loadout")
	check(loadout_page != null and MenuFocus.can_focus(loadout_page), "%s: the Loadout page button is focusable" % tag)
	if loadout_page != null and MenuFocus.can_focus(loadout_page):
		loadout_page.grab_focus()
	dialog.call("show_page", &"loadout")
	await frames(3)
	check(smallest_physical_font(dialog.passive_panel) >= MIN_PHYSICAL_FONT, "%s: the loadout page text is readable" % tag)
	check(inside(dialog.passive_panel.get("slot_buttons")[0]), "%s: slot 1 visible" % tag)
	dialog.call("show_page", &"character")
	await frames(3)
	gp.purchase_skill_node(&"desert_reaper", &"desert_reaper.shard_radius")
	dialog.call("_render")
	await frames(1)
	check(not bool(dialog.respec_button.disabled) and MenuFocus.can_focus(dialog.respec_button),
		"%s: after a purchase Respec is enabled and focusable" % tag)
	dialog.respec_button.grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	check(bool(dialog.call("is_confirming")) and inside(dialog.confirm_button) and inside(dialog.cancel_button),
		"%s: the respec confirmation fits" % tag)
	check(smallest_physical_font(dialog.confirm_layer) >= MIN_PHYSICAL_FONT, "%s: the respec text is readable" % tag)
	await capture("compact-respec-%s" % locale)
	await tap_key(KEY_ESCAPE)
	check(resolved(dialog), "%s: resolved" % tag)
	await tap_key(KEY_ESCAPE)
