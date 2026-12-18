extends SceneTree

# ---------------------------------------------------------------------------
# TRAIT SURVIVAL VISUAL (docs/ARCHITECTURE.md "Passives", selection dialog;
# docs/PASSIVES.md "Survival traits"): REAL rendered captures of the passive
# selection dialog with the full 21-entry catalog, opened from the real
# Character Select (Loadout dialog, M) and driven by real controller, keyboard
# and mouse input at 1280x720 and 640x480 (compact), EN / DE / PL. The layout
# checks also run headless. Run it once per renderer:
#
#   <godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus \
#       --script res://tests/visual/trait_survival_visual.gd -- --out=<folder>/forward
#   <godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility \
#       --script res://tests/visual/trait_survival_visual.gd -- --out=<folder>/compat
#
#   catalog   per size and language: the four filter labels (21 / 11 / 6 / 4),
#             controller D-pad Down from the first card through EVERY card in
#             catalog order (each focused, selected and fully inside the
#             scrolled list) to the last card Heavyweight, the footer, back up
#             and D-pad Up through every card to the first one
#   survival  the three survival cards locked by their achievements: exact
#             translated names (Executioner never the Phantom Executioner's
#             name), states, effect rows, no label clipped, every text at
#             least MIN_PHYSICAL_FONT physical pixels
#   equip     all three owned: each equipped into its own slot through the
#             real dialog after the real wall-clock arming delay; the result
#             line; the slot states; a shared respec keeps slot 1 and empties
#             the bought slots; a character respec keeps it
#   filters   Offensive (eleven cards, D-pad to Lone Survivor), Defensive (six,
#             D-pad to Heavyweight), Utility (its four cards, no empty note),
#             All again
#
# Summary: "TRAIT SURVIVAL VISUAL captures=N checks=N failures=0 sections=4/4"
# (captures=0 headless). Scripts that name autoloads are reached through the
# running scene, never preloaded here; every expected text is a literal.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Style := preload("res://scripts/ui/menus/skill_tree_style.gd")
const SELECT := "res://scenes/ui/menus/character_select.tscn"
const TITLE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480)]
const LOCALES := ["en", "de", "pl"]
const GUN := &"gunslinger"
const SLOTS := &"shared.passive_slots"
const WARDEN := &"warden_blades"
const PHANTOM := &"phantom_executioner"
const MOMENTUM := &"momentum"
const EXEC := &"executioner"
const LONE := &"lone_survivor"
const HEAVY := &"heavyweight"
const SURVIVAL: Array[StringName] = [EXEC, LONE, HEAVY]
const ACHIEVEMENTS := [&"burrowing_scorpions_defeated_25", &"hunter_becomes_hunted", &"survival_all_characters"]
# The full catalog in display order (an independent literal).
const CATALOG: Array[StringName] = [&"warden_blades", &"sentinel_revolvers", &"scrap_guardians", &"thunder_totem",
	&"phantom_executioner", &"carrion_swarm", &"glass_cannon", &"last_stand", &"momentum", &"berserker", &"iron_skin",
	&"predator", &"vampirism", &"second_wind", &"soul_collector", &"gambler", &"purified_blood", &"overdrive",
	&"executioner", &"lone_survivor", &"heavyweight"]
const OFFENSIVE: Array[StringName] = [&"warden_blades", &"sentinel_revolvers", &"thunder_totem", &"phantom_executioner",
	&"carrion_swarm", &"glass_cannon", &"last_stand", &"berserker", &"predator", &"executioner", &"lone_survivor"]
const DEFENSIVE: Array[StringName] = [&"scrap_guardians", &"iron_skin", &"vampirism", &"second_wind", &"purified_blood",
	&"heavyweight"]
const UTILITY: Array[StringName] = [&"momentum", &"soul_collector", &"gambler", &"overdrive"]
const FILTERS := {
	"en": {&"": "All (21)", &"offensive": "Offensive (11)", &"defensive": "Defensive (6)", &"utility": "Utility (4)"},
	"de": {&"": "Alle (21)", &"offensive": "Offensiv (11)", &"defensive": "Defensiv (6)", &"utility": "Nützlich (4)"},
	"pl": {&"": "Wszystkie (21)", &"offensive": "Ofensywne (11)", &"defensive": "Defensywne (6)", &"utility": "Użytkowe (4)"},
}
const CARD_NAMES := {
	"en": ["Executioner (trait)", "Lone Survivor (trait)", "Heavyweight (trait)", "Phantom Executioner"],
	"de": ["Scharfrichter (Eigenschaft)", "Einzelkämpfer (Eigenschaft)", "Schwergewicht (Eigenschaft)", "Phantomhenker"],
	"pl": ["Egzekutor (cecha)", "Samotny ocalały (cecha)", "Waga ciężka (cecha)", "Widmowy Kat"],
}
const LOCKED := {
	"en": ["Locked: earn the achievement Dug Out", "Locked: earn the achievement The Hunter Becomes the Hunted",
		"Locked: earn the achievement Full Roster"],
	"de": ["Gesperrt: Erreiche den Erfolg Ausgegraben", "Gesperrt: Erreiche den Erfolg Der Jäger wird zum Gejagten",
		"Gesperrt: Erreiche den Erfolg Volle Besetzung"],
	"pl": ["Zablokowana: zdobądź osiągnięcie Wykopane", "Zablokowana: zdobądź osiągnięcie Łowca staje się zwierzyną",
		"Zablokowana: zdobądź osiągnięcie Pełny skład"],
}
const ROWS := {
	"en": ["+35% weapon damage against an enemy below 30% of its maximum health before the hit, bosses included; never an instant kill",
		"+20% weapon damage while no living enemy on your level is within 3 m of you (checked as each attack starts)",
		"+30% maximum health", "-12% walking speed"],
	"de": ["+35 % Waffenschaden gegen einen Gegner unter 30 % seines maximalen Lebens vor dem Treffer, Bosse eingeschlossen; nie ein Sofort-Tod",
		"+20 % Waffenschaden, solange kein lebender Gegner auf deiner Ebene innerhalb von 3 m um dich steht (geprüft bei jedem Angriffsbeginn)",
		"+30 % maximales Leben", "-12 % Laufgeschwindigkeit"],
	"pl": ["+35% obrażeń broni przeciw wrogowi poniżej 30% maksymalnego zdrowia przed trafieniem, także bossom; nigdy natychmiastowe zabójstwo",
		"+20% obrażeń broni, gdy żaden żywy wróg na twoim poziomie nie jest w promieniu 3 m od ciebie (sprawdzane na początku każdego ataku)",
		"+30% maksymalnego zdrowia", "-12% prędkości ruchu"],
}
const EQUIPPED_STATE := {"en": "Equipped in this slot", "de": "In diesem Platz ausgerüstet", "pl": "Założona w tym miejscu"}
const RESULT_LINES := {
	"en": "Heavyweight equipped in slot 3. Changes apply to your next run.",
	"de": "Schwergewicht in Platz 3 ausgerüstet. Änderungen gelten ab deinem nächsten Lauf.",
	"pl": "Waga ciężka założono w miejscu 3. Zmiany obowiązują od następnej rozgrywki.",
}
const MIN_PHYSICAL_FONT := 10.0
const SECTION_MINIMUMS := {"catalog": 66, "survival": 72, "equip": 120, "filters": 72}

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
	gi._on_keyboard_mouse_activity()
	Input.use_accumulated_input = false
	print("RENDERER ", RenderingServer.get_current_rendering_method(), " display=", DisplayServer.get_name())
	begin_section("catalog")
	for dimensions in SIZES:
		for locale: String in LOCALES:
			await _catalog_scenario(dimensions, locale)
	end_section()
	begin_section("survival")
	for dimensions in SIZES:
		for locale: String in LOCALES:
			await _survival_scenario(dimensions, locale)
	end_section()
	begin_section("equip")
	for dimensions in SIZES:
		for locale: String in LOCALES:
			await _equip_scenario(dimensions, locale)
	end_section()
	begin_section("filters")
	for dimensions in SIZES:
		for locale: String in LOCALES:
			await _filters_scenario(dimensions, locale)
	end_section()
	change_scene_to_file(TITLE)
	await frames(6)
	set_window(Vector2i(1280, 720))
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
	print("TRAIT SURVIVAL VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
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


func click(control: Control) -> void:
	# A real mouse click through Input, mapped canvas -> viewport -> window
	# (the project stretches canvas_items; see passive_selection_visual.gd).
	var logical := control.get_global_transform_with_canvas() * (control.size * 0.5)
	var at := root.get_final_transform() * logical
	check(control.is_visible_in_tree() and inside(control) and Rect2(Vector2.ZERO, Vector2(root.size)).grow(1).has_point(at),
		"click target %s is visible inside the window at %dx%d" % [control.name, root.size.x, root.size.y])
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		event.position = at
		event.global_position = at
		Input.parse_input_event(event)
		await frames(1)


func inside(control: Control) -> bool:
	return control != null and control.is_visible_in_tree() and root.get_visible_rect().grow(1).encloses(control.get_global_rect())


func capture(file_name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var renderer := String(RenderingServer.get_current_rendering_method())
	root.get_texture().get_image().save_png(Paths.output_file("trait_survival", "%s-%s.png" % [file_name, renderer]))
	captures += 1


func set_window(dimensions: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(dimensions)
	root.size = dimensions


func wait_armed(picker: Control) -> bool:
	# The dialog arms on REAL elapsed time: wait on wall-clock timers (process
	# always, ignoring the time scale), never on counted simulation ticks.
	for index in range(60):
		if bool(picker.call("is_armed")):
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


func smallest_physical_font(control: Control) -> float:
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
	for label: Label in control.find_children("*", "Label", true, false):
		if not label.is_visible_in_tree() or label.text.is_empty() or label.clip_text:
			continue
		if label.size.y + 1.0 < label.get_minimum_size().y:
			print("  clipped: ", label.text.left(40), " ", label.size, " < ", label.get_minimum_size())
			return false
	return true


func legible(picker: Control) -> bool:
	return resolved(picker) and unclipped(picker) and smallest_physical_font(picker) >= MIN_PHYSICAL_FONT


func prepare_profile(owned: bool) -> void:
	# Three passive slots bought by the Gunslinger, nothing equipped; the
	# survival achievements earned only when `owned`.
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	var profile := ProfileData.create(ProfileOwner.local_owner())
	profile.economy.credit_units(GUN, 23 * 1800)
	if owned:
		for achievement: Variant in ACHIEVEMENTS:
			profile.grant_achievement(StringName(achievement))
	profile.revision = 1
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(profile)
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})
	gp.purchase_shared_node(GUN, SLOTS)
	gp.purchase_shared_node(GUN, SLOTS)


func open_loadout(locale: String, dimensions: Vector2i) -> Control:
	set_window(dimensions)
	gl.set_locale_now(locale)
	await frames()
	session.selected_character = 0
	session.set_ultimate(0, &"")
	change_scene_to_file(SELECT)
	await frames(8)
	var select: Control = current_scene
	await tap_key(KEY_M)
	await frames(4)
	return select


func slot_of(select: Control, index: int) -> Button:
	return (select.loadout_modal.passive_panel.get("slot_buttons") as Array)[index]


func open_slot(select: Control, index: int) -> Control:
	var slot := slot_of(select, index)
	slot.grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await frames(6)
	return select.loadout_modal.passive_panel.get("select_modal")


func card_of(picker: Control, passive_id: StringName) -> Button:
	return picker.call("card_button", passive_id)


func in_list(picker: Control, passive_id: StringName) -> bool:
	var scroll: ScrollContainer = picker.get("list_scroll")
	var card := card_of(picker, passive_id)
	return card != null and card.is_visible_in_tree() and scroll.get_global_rect().grow(1).encloses(card.get_global_rect())


func on_card(picker: Control, passive_id: StringName) -> bool:
	return root.gui_get_focus_owner() == card_of(picker, passive_id) and StringName(picker.get("selected")) == passive_id \
		and in_list(picker, passive_id)


func pad_walk(picker: Control, ids: Array, button: JoyButton) -> String:
	# One controller press per id; each must focus, select and fully show that
	# card. Returns "" on success, else the first id that failed.
	for passive_id: Variant in ids:
		await tap_pad(button)
		await frames(2)
		if not on_card(picker, StringName(passive_id)):
			return String(passive_id)
	return ""


func state_of(picker: Control, passive_id: StringName) -> String:
	var card := card_of(picker, passive_id)
	return String((card.find_child("State", true, false) as Label).text) if card != null else ""


func name_of(picker: Control, passive_id: StringName) -> String:
	var card := card_of(picker, passive_id)
	return String((card.find_child("Name", true, false) as Label).text) if card != null else ""


func focus_card(picker: Control, passive_id: StringName) -> void:
	(card_of(picker, passive_id) as Control).grab_focus()
	await frames(4)


# ---------------------------------------------------------------- catalog --

func _catalog_scenario(dimensions: Vector2i, locale: String) -> void:
	var tag := "%s-%dx%d" % [locale, dimensions.x, dimensions.y]
	prepare_profile(false)
	var select: Control = await open_loadout(locale, dimensions)
	var picker: Control = await open_slot(select, 0)
	check(picker != null and picker.visible and (picker.call("visible_cards") as Array) == CATALOG,
		"%s: the dialog lists the twenty-one cards in catalog order" % tag)
	var labels: Dictionary = FILTERS[locale]
	var labels_ok := true
	for target: Variant in labels:
		labels_ok = labels_ok and String((picker.call("filter_button", StringName(target)) as Button).text) == String(labels[target])
	check(labels_ok, "%s: filter labels All 21 / Offensive 11 / Defensive 6 / Utility 4" % tag)
	gi._on_pad_activity(7)
	await focus_card(picker, WARDEN)
	check(on_card(picker, WARDEN), "%s: the first card Warden Blades focused and selected" % tag)
	var down_failed: String = await pad_walk(picker, CATALOG.slice(1), JOY_BUTTON_DPAD_DOWN)
	check(down_failed.is_empty(), "%s: D-pad Down x20 walks every card in order (first failure: '%s')" % [tag, down_failed])
	check(on_card(picker, HEAVY), "%s: the last card Heavyweight is focused, selected and fully inside the list" % tag)
	await capture("catalog-last-%s" % tag)
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	await frames(2)
	var footer: Control = root.gui_get_focus_owner()
	# A card carries a "Name" label; a footer button does not.
	check(footer is Button and picker.is_ancestor_of(footer) and footer.find_child("Name", true, false) == null
		and StringName(picker.get("selected")) == HEAVY,
		"%s: Down from the last card reaches the footer; Heavyweight stays selected" % tag)
	await tap_pad(JOY_BUTTON_DPAD_UP)
	await frames(2)
	check(on_card(picker, HEAVY), "%s: Up from the footer returns to Heavyweight" % tag)
	var upward: Array = CATALOG.slice(0, 20)
	upward.reverse()
	var up_failed: String = await pad_walk(picker, upward, JOY_BUTTON_DPAD_UP)
	check(up_failed.is_empty(), "%s: D-pad Up x20 walks every card back in order (first failure: '%s')" % [tag, up_failed])
	check(on_card(picker, WARDEN), "%s: back on the first card, scrolled into view" % tag)
	check(legible(picker) and inside(picker.get("box")), "%s: the dialog lies inside the window, resolved, unclipped, legible" % tag)
	await capture("catalog-first-%s" % tag)
	await tap_key(KEY_ESCAPE)
	check(not picker.visible and gp.get_run_passives(GUN).is_empty(), "%s: Escape closes it; nothing changed" % tag)


# --------------------------------------------------------------- survival --

func _survival_scenario(dimensions: Vector2i, locale: String) -> void:
	var tag := "%s-%dx%d" % [locale, dimensions.x, dimensions.y]
	prepare_profile(false)
	var select: Control = await open_loadout(locale, dimensions)
	var picker: Control = await open_slot(select, 0)
	var names: Array = CARD_NAMES[locale]
	var locked: Array = LOCKED[locale]
	var rows: Array = ROWS[locale]
	check(name_of(picker, PHANTOM) == String(names[3]) and name_of(picker, EXEC) != name_of(picker, PHANTOM)
		and not name_of(picker, EXEC).begins_with(String(names[3])),
		"%s: Executioner's card name is never the Phantom Executioner's" % tag)
	for index in range(SURVIVAL.size()):
		var trait_id: StringName = SURVIVAL[index]
		await focus_card(picker, trait_id)
		var detail := String(picker.call("detail_text"))
		check(name_of(picker, trait_id) == String(names[index]) and state_of(picker, trait_id) == String(locked[index])
			and StringName(picker.get("selected")) == trait_id and in_list(picker, trait_id),
			"%s: %s card: translated name, locked by its achievement, selected and in view" % [tag, trait_id])
		var rows_ok := detail.contains(String(rows[index])) if index < 2 else (detail.contains(String(rows[2])) and detail.contains(String(rows[3])))
		check(rows_ok and not detail.contains("Rank 1/") and (picker.get("equip_button") as Button).disabled,
			"%s: %s detail: the exact translated rows, no run ranks, Equip off" % [tag, trait_id])
		check(legible(picker), "%s: %s: no label clipped, every text at least %d physical px" % [tag, trait_id, int(MIN_PHYSICAL_FONT)])
		await capture("survival-%s-%s" % [trait_id, tag])
	var detail_scroll: ScrollContainer = picker.get("detail_scroll")
	detail_scroll.scroll_vertical = 1000000
	await frames(3)
	var origin: Label = picker.get("detail_origin")
	check(detail_scroll.get_global_rect().grow(1).encloses(origin.get_global_rect()), "%s: the detail's last line is reachable" % tag)
	await tap_key(KEY_ESCAPE)
	check(not picker.visible, "%s: closed" % tag)


# ------------------------------------------------------------------ equip --

func _equip_scenario(dimensions: Vector2i, locale: String) -> void:
	var tag := "%s-%dx%d" % [locale, dimensions.x, dimensions.y]
	prepare_profile(true)
	var select: Control = await open_loadout(locale, dimensions)
	var expected: Array[StringName] = []
	for index in range(SURVIVAL.size()):
		var trait_id: StringName = SURVIVAL[index]
		var picker: Control = await open_slot(select, index)
		check(picker.visible, "%s: slot %d opens its dialog" % [tag, index + 1])
		await focus_card(picker, trait_id)
		check(await wait_armed(picker), "%s: slot %d armed after the real delay" % [tag, index + 1])
		check(not (picker.get("equip_button") as Button).disabled, "%s: %s owned: Equip enabled" % [tag, trait_id])
		await tap_key(KEY_ENTER)
		check(root.gui_get_focus_owner() == picker.get("equip_button"), "%s: Enter on the card focuses Equip" % tag)
		await tap_key(KEY_ENTER)
		await frames(4)
		expected.append(trait_id)
		check(gp.get_run_passives(GUN) == expected and not picker.visible,
			"%s: %s equipped into slot %d; the dialog closed" % [tag, trait_id, index + 1])
	var result_label: Label = select.loadout_modal.passive_panel.get("result_label")
	check(result_label.is_visible_in_tree() and result_label.text == String(RESULT_LINES[locale]),
		"%s: the panel reports the last change" % tag)
	await capture("equip-%s" % tag)
	var reopened: Control = await open_slot(select, 0)
	check(state_of(reopened, EXEC) == String(EQUIPPED_STATE[locale]) and StringName(reopened.get("selected")) == EXEC
		and legible(reopened), "%s: slot 1 reopens on Executioner, Equipped in this slot" % tag)
	await tap_key(KEY_ESCAPE)
	check(bool(gp.respec_shared().get("ok", false)) and gp.get_run_passives(GUN) == [EXEC],
		"%s: a shared respec empties the bought slots 2 and 3; slot 1 keeps Executioner" % tag)
	# A real tree purchase first, so the character respec really refunds.
	check(bool(gp.purchase_skill_node(GUN, &"gunslinger.walk_speed").get("ok", false))
		and bool(gp.respec_skill_tree(GUN).get("ok", false)),
		"%s: a real Gunslinger tree purchase and its accepted respec" % tag)
	check(gp.get_run_passives(GUN) == [EXEC], "%s: Executioner still equipped after both respecs" % tag)
	await tap_key(KEY_ESCAPE)


# ---------------------------------------------------------------- filters --

func _filters_scenario(dimensions: Vector2i, locale: String) -> void:
	var tag := "%s-%dx%d" % [locale, dimensions.x, dimensions.y]
	prepare_profile(false)
	var select: Control = await open_loadout(locale, dimensions)
	var picker: Control = await open_slot(select, 0)
	gi._on_keyboard_mouse_activity()
	await click(picker.call("filter_button", &"offensive"))
	await frames(4)
	check((picker.call("visible_cards") as Array) == OFFENSIVE, "%s: Offensive lists its eleven cards in order" % tag)
	gi._on_pad_activity(7)
	await focus_card(picker, OFFENSIVE[0])
	var offensive_failed: String = await pad_walk(picker, OFFENSIVE.slice(1), JOY_BUTTON_DPAD_DOWN)
	check(offensive_failed.is_empty() and on_card(picker, LONE),
		"%s: D-pad walks Offensive to its last card Lone Survivor (failure: '%s')" % [tag, offensive_failed])
	await capture("offensive-%s" % tag)
	gi._on_keyboard_mouse_activity()
	await click(picker.call("filter_button", &"defensive"))
	await frames(4)
	check((picker.call("visible_cards") as Array) == DEFENSIVE, "%s: Defensive lists its six cards in order" % tag)
	gi._on_pad_activity(7)
	await focus_card(picker, DEFENSIVE[0])
	var defensive_failed: String = await pad_walk(picker, DEFENSIVE.slice(1), JOY_BUTTON_DPAD_DOWN)
	check(defensive_failed.is_empty() and on_card(picker, HEAVY),
		"%s: D-pad walks Defensive to its last card Heavyweight (failure: '%s')" % [tag, defensive_failed])
	await capture("defensive-%s" % tag)
	gi._on_keyboard_mouse_activity()
	await click(picker.call("filter_button", &"utility"))
	await frames(4)
	check((picker.call("visible_cards") as Array) == UTILITY and not (picker.get("empty_label") as Label).is_visible_in_tree()
		and StringName(picker.get("selected")) == MOMENTUM,
		"%s: Utility shows its four cards (Momentum first and selected), no empty-category note" % tag)
	check(legible(picker), "%s: Utility legible" % tag)
	await click(picker.call("filter_button", &""))
	await frames(4)
	check((picker.call("visible_cards") as Array) == CATALOG and gp.get_run_passives(GUN).is_empty(),
		"%s: All again lists twenty-one cards; filters changed nothing" % tag)
	await tap_key(KEY_ESCAPE)
	check(not picker.visible, "%s: closed" % tag)
