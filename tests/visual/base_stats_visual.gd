extends SceneTree

# ---------------------------------------------------------------------------
# BASE STATS VISUAL (docs/ARCHITECTURE.md "Character base stats"):
# REAL rendered captures of the character stat previews in the REAL Character
# Selection and the REAL Skill Tree for all three characters, EN / DE / PL,
# 640x480 / 1280x720 / 1920x1080, keyboard plus Xbox and PlayStation prompt
# modes. Run it once per renderer:
#
#   <godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus \
#       --script res://tests/visual/base_stats_visual.gd -- --out=<folder>/forward
#   <godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility \
#       --script res://tests/visual/base_stats_visual.gd -- --out=<folder>/compat
#
#   selection  every card shows its compact HP / m/s / Armour / Luck summary
#              with the CURRENT purchases (Gunslinger Fortune I -> Luck +20 %,
#              Scattergunner Vitality II + Armour I -> 132 HP / 12 %, Reaper
#              base 110 HP / 8.5 m/s), "(base ...)" only where a purchase
#              changed a value, locale decimal commas, resolved text, the
#              label fits its card, keyboard focus starts on the selected card
#              and arrow navigation stays on cards, Play stays inside the
#              window; keyboard, Xbox and PlayStation prompt captures
#   tree       every character tab: 9 nodes incl. Vitality / Armour / Fortune
#              with their purchased ranks, the "Character stats for your next
#              run" preview (4 lines, base vs effective, exact localized
#              numbers) reachable inside the window and unclipped, a focused
#              base-stat node fills the detail panel
#
# Summary: "BASE STATS VISUAL captures=N checks=N failures=0 sections=2/2".
# Captures need a rendering device (headless runs the checks only).
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Style := preload("res://scripts/ui/menus/skill_tree_style.gd")
const SELECT := "res://scenes/ui/menus/character_select.tscn"
const TITLE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SIZES: Array[Vector2i] = [Vector2i(640, 480), Vector2i(1280, 720), Vector2i(1920, 1080)]
const LOCALES := ["en", "de", "pl"]
const CHARACTER_IDS: Array[StringName] = [&"gunslinger", &"desert_reaper", &"scattergunner"]
const Contract := preload("res://tests/fixtures/passive_contract.gd")
# 9 scenarios (3 sizes x 3 locales): selection 17 checks, tree 19 checks each.
const SECTION_MINIMUMS := {"selection": 153, "tree": 171}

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
	begin_section("selection")
	for dimensions in SIZES:
		for locale: String in LOCALES:
			await _selection_scenario(dimensions, locale)
	end_section()
	begin_section("tree")
	for dimensions in SIZES:
		for locale: String in LOCALES:
			await _tree_scenario(dimensions, locale)
	end_section()
	gi._on_keyboard_mouse_activity()
	gi.set_prompt_family(&"auto")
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
	print("BASE STATS VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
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
	root.get_texture().get_image().save_png(Paths.output_file("base_stats", "%s-%s.png" % [file_name, renderer]))
	captures += 1


func set_window(dimensions: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(dimensions)
	root.size = dimensions


func resolved(control: Control) -> bool:
	for label: Label in control.find_children("*", "Label", true, false):
		if label.is_visible_in_tree() and (label.text.contains("{") or label.text.contains("}")):
			print("  unresolved: ", label.text)
			return false
	return true


func unclipped(label: Label) -> bool:
	if label == null or not label.is_visible_in_tree() or label.text.is_empty():
		return false
	if label.size.y + 1.0 < label.get_minimum_size().y:
		print("  clipped: ", label.text.left(40), " ", label.size, " < ", label.get_minimum_size())
		return false
	return true


func purchased_store() -> ProfileStore:
	# Gunslinger: Shard Magnet I + Fortune I (luck 0.10 + 0.10); Scattergunner:
	# Vitality II + Armour I (120 x 1.10 = 132 HP, 10 + 2 = 12 % armour);
	# Desert Reaper: nothing (base 110 HP / 8.5 m/s).
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	var profile := ProfileData.create(ProfileOwner.local_owner())
	for key: StringName in [&"gunslinger", &"desert_reaper", &"scattergunner"]:
		profile.economy.credit_units(key, 10 * 1800)
	var Rules := load("res://scripts/progression/skill_trees/skill_tree_rules.gd")
	Rules.purchase(profile, &"gunslinger", &"gunslinger.shard_radius")
	Rules.purchase(profile, &"gunslinger", &"gunslinger.fortune")
	Rules.purchase(profile, &"scattergunner", &"scattergunner.vitality")
	Rules.purchase(profile, &"scattergunner", &"scattergunner.vitality")
	Rules.purchase(profile, &"scattergunner", &"scattergunner.armour")
	profile.revision = 1
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(profile)
	return store


func lease_purchased() -> void:
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": purchased_store()})


func open_select(locale: String, dimensions: Vector2i, character: int) -> Control:
	gi._on_keyboard_mouse_activity()
	gi.set_prompt_family(&"auto")
	set_window(dimensions)
	gl.set_locale_now(locale)
	await frames()
	session.selected_character = character
	session.set_ultimate(character, &"")
	change_scene_to_file(SELECT)
	await frames(8)
	return current_scene as Control


func num(value: float) -> String:
	return LocText.format_number(value, 0, 2)


# Expected card first lines / tree first lines with the purchased store.
func expected_card_hp(character_id: StringName) -> String:
	match character_id:
		&"scattergunner":
			return LocText.tr_format("{value} HP (base {base})", {"value": num(132.0), "base": num(120.0)})
		&"desert_reaper":
			return LocText.tr_format("{value} HP", {"value": num(110.0)})
	return LocText.tr_format("{value} HP", {"value": num(100.0)})


func expected_card_walk(character_id: StringName) -> String:
	match character_id:
		&"scattergunner":
			return LocText.tr_format("{value} m/s", {"value": num(7.5)})
		&"desert_reaper":
			return LocText.tr_format("{value} m/s", {"value": num(8.5)})
	return LocText.tr_format("{value} m/s", {"value": num(8.0)})


func expected_tree_lines(character_id: StringName) -> PackedStringArray:
	match character_id:
		&"scattergunner":
			return PackedStringArray([
				LocText.tr_format("Health: {value} HP (base {base} HP)", {"value": num(132.0), "base": num(120.0)}),
				LocText.tr_format("Walking Speed: {value} m/s", {"value": num(7.5)}),
				LocText.tr_format("Armour: {value}% less damage from enemy hits (base {base}%)", {"value": num(12.0), "base": num(10.0)}),
				LocText.tr_format("Luck: +{value}% Coin and Medkit drop chance (relative)", {"value": num(0.0)})])
		&"desert_reaper":
			return PackedStringArray([
				LocText.tr_format("Health: {value} HP", {"value": num(110.0)}),
				LocText.tr_format("Walking Speed: {value} m/s", {"value": num(8.5)}),
				LocText.tr_format("Armour: {value}% less damage from enemy hits", {"value": num(0.0)}),
				LocText.tr_format("Luck: +{value}% Coin and Medkit drop chance (relative)", {"value": num(0.0)})])
	return PackedStringArray([
		LocText.tr_format("Health: {value} HP", {"value": num(100.0)}),
		LocText.tr_format("Walking Speed: {value} m/s", {"value": num(8.0)}),
		LocText.tr_format("Armour: {value}% less damage from enemy hits", {"value": num(0.0)}),
		LocText.tr_format("Luck: +{value}% Coin and Medkit drop chance (relative, base +{base}%)", {"value": num(20.0), "base": num(10.0)})])


func expected_vitality_rank(character_id: StringName) -> int:
	return 2 if character_id == &"scattergunner" else 0


# -------------------------------------------------------------- selection --

func _selection_scenario(dimensions: Vector2i, locale: String) -> void:
	var tag := "%s-%dx%d" % [locale, dimensions.x, dimensions.y]
	lease_purchased()
	var select: Control = await open_select(locale, dimensions, 0)
	var catalog := load("res://scripts/characters/character_catalog.gd")
	check(select != null and (select.stats_labels as Dictionary).size() == 3, "%s: the real selection has three stat labels" % tag)
	for index in range(3):
		var character_id: StringName = catalog.get_definition(index).id
		var who := "%s %s" % [tag, character_id]
		var label: Label = select.stats_labels.get(index, null)
		check(label != null and label.is_visible_in_tree() and not label.text.is_empty() and resolved(label.get_parent() as Control),
			"%s: the card shows a resolved stat summary" % who)
		var lines: PackedStringArray = select.stat_lines(index)
		check(lines.size() == 2 and lines[0].contains(expected_card_hp(character_id)) and lines[0].contains(expected_card_walk(character_id)),
			"%s: '%s' shows the current HP and walking speed" % [who, lines[0] if not lines.is_empty() else ""])
		var card: Control = select.call("_card_for_id", index)
		var label_rect := label.get_global_rect() if label != null else Rect2()
		check(unclipped(label) and card.get_global_rect().grow(1).encloses(label_rect), "%s: the summary fits its card" % who)
	var scatter_lines: PackedStringArray = select.stat_lines(2)
	var reaper_lines: PackedStringArray = select.stat_lines(1)
	check(scatter_lines.size() == 2 and scatter_lines[1].contains(LocText.tr_format("Armour {value}% (base {base}%)",
		{"value": num(12.0), "base": num(10.0)})) and reaper_lines.size() == 2 and not reaper_lines[0].contains("("),
		"%s: base vs effective only where a purchase changed a value" % tag)
	var tooltip := String((select.call("_card_for_id", 2) as Control).tooltip_text)
	check(tooltip.split("\n").size() >= 6 and tooltip.contains(LocText.translate("Character stats for your next run")),
		"%s: the card tooltip explains every stat" % tag)
	var focused := root.gui_get_focus_owner()
	check(focused != null and (select.cards as Array).has(focused) and focused == select.call("_card_for_id", 0),
		"%s: keyboard focus starts on the selected card" % tag)
	await capture("select-keyboard-%s" % tag)
	await tap_key(KEY_RIGHT if dimensions.x >= 1000 else KEY_DOWN)
	await frames(3)
	var moved := root.gui_get_focus_owner()
	check(moved != null and (select.cards as Array).has(moved) and moved != focused, "%s: arrow navigation moves between cards" % tag)
	check(inside(select.play_button) and inside(select.back_button), "%s: Play / Back stay inside the window" % tag)
	gi._on_pad_activity(0)
	gi.set_prompt_family(&"xbox")
	await frames(4)
	check(select.prompt_bar != null and select.prompt_bar.is_visible_in_tree() and resolved(select), "%s: Xbox prompts resolved" % tag)
	await capture("select-xbox-%s" % tag)
	gi.set_prompt_family(&"playstation")
	await frames(4)
	check(select.prompt_bar.is_visible_in_tree() and resolved(select), "%s: PlayStation prompts resolved" % tag)
	await capture("select-playstation-%s" % tag)
	gi._on_keyboard_mouse_activity()
	gi.set_prompt_family(&"auto")
	await frames(2)


# ------------------------------------------------------------------- tree --

func _tree_scenario(dimensions: Vector2i, locale: String) -> void:
	var tag := "%s-%dx%d" % [locale, dimensions.x, dimensions.y]
	lease_purchased()
	var select: Control = await open_select(locale, dimensions, 0)
	select.skill_tree_button.grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await frames(6)
	var dialog: Control = select.skill_tree_modal
	check(dialog != null and dialog.visible, "%s: the real Skill Tree opened from the selection" % tag)
	for character_id in CHARACTER_IDS:
		var who := "%s %s" % [tag, character_id]
		var tab: Button = dialog.tab_buttons[dialog.tab_ids.find(character_id)]
		tab.emit_signal("pressed")
		await frames(4)
		var order: Array = dialog.node_order
		# CHANGED CONTRACT (Phantom Executioner): the Reaper tree lists a tenth
		# node (its second passive); the other two keep exactly nine.
		var node_count := int(Contract.ALL_NODE_COUNTS[character_id])
		check(String(dialog.character_id) == String(character_id) and order.size() == node_count
			and order.has(StringName(String(character_id) + ".vitality")) and order.has(StringName(String(character_id) + ".armour"))
			and order.has(StringName(String(character_id) + ".fortune")),
			"%s: %d nodes incl. Vitality / Armour / Fortune" % [who, node_count])
		var stats_label: Label = dialog.stats_label
		var lines: PackedStringArray = dialog.call("stat_preview_lines")
		check(stats_label != null and stats_label.is_visible_in_tree() and lines.size() == 4 and resolved(dialog.detail_box),
			"%s: the stat preview shows four resolved lines" % who)
		var expected := expected_tree_lines(character_id)
		check(lines == expected and stats_label.text == "\n".join(expected),
			"%s: exact localized values (%s)" % [who, " | ".join(lines)])
		dialog.tree_scroll.ensure_control_visible(stats_label)
		await frames(3)
		check(inside(stats_label) and unclipped(stats_label) and unclipped(dialog.stats_note),
			"%s: the preview is reachable inside the window and unclipped" % who)
		var vitality_id := StringName(String(character_id) + ".vitality")
		var rank_label: Label = (dialog.node_labels[vitality_id] as Array)[1]
		check(rank_label.text == LocText.tr_format("Rank {rank}/{max}", {"rank": expected_vitality_rank(character_id), "max": 3}),
			"%s: the Vitality node shows the purchased rank" % who)
		var vitality_button: Button = dialog.call("node_button", vitality_id)
		vitality_button.grab_focus()
		await frames(3)
		check(vitality_button.has_focus() and dialog.detail_name.text == LocText.translate("Vitality")
			and dialog.detail_label.text == LocText.translate(String((load("res://scripts/progression/skill_trees/skill_tree_catalog.gd")
				.BASE_STAT_TEMPLATES[0] as Dictionary)["description"])), "%s: a focused Vitality node fills the detail panel" % who)
		await capture("tree-%s-%s" % [character_id, tag])
	await tap_key(KEY_ESCAPE)
	await frames(3)
