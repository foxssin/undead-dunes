extends SceneTree

# ---------------------------------------------------------------------------
# PASSIVE SELECTION VISUAL (docs/ARCHITECTURE.md "Passives", selection
# dialog): REAL rendered captures of the passive selection dialog opened from
# the real Character Select (Loadout dialog, M) and the Skill Tree's Passive
# Loadout page, driven by real keyboard / mouse input, at 1280x720 and
# 640x480 (compact), EN / DE / PL, plus the layout checks that also run
# headless. Run it once per renderer:
#
#   <godot.exe> --path . --audio-driver Dummy --rendering-method forward_plus \
#       --script res://tests/visual/passive_selection_visual.gd -- --out=<folder>/forward
#   <godot.exe> --path . --audio-driver Dummy --rendering-method gl_compatibility \
#       --script res://tests/visual/passive_selection_visual.gd -- --out=<folder>/compat
#
#   states       per size and language: the equipped passive of slot 1
#                (Equipped in this slot), an owned one (Equip enabled), a
#                locked one (price + requirement, Equip off), the duplicate
#                refusal on slot 3; the cardless traits: Glass Cannon owned
#                through Dune Survivor and equipped in slot 3 (marked trait,
#                exact rows, compact text), Last Stand locked by its
#                achievement, the three recovery traits (locked, exact rows,
#                legible), the three fortune traits (locked, exact rows incl.
#                Overdrive's per-kill seconds, legible), and the Utility
#                filter (Momentum, Soul Collector, Gambler, Overdrive, all
#                locked)
#   interaction  change (armed Equip replaces slot 1, the dialog closes, the
#                loadout result line), cancel (Escape restores the slot's
#                focus, nothing changed), the Skill Tree page's own dialog
#   layout       the box, every card (twenty-one), the filters and the buttons
#                lie inside the window; controller D-pad Down reaches
#                Momentum, Predator, Soul Collector, Overdrive and then the
#                last card (Heavyweight) inside the scrolled list (the
#                survival traits have their own full-catalog walk in
#                tests/visual/trait_survival_visual.gd); the detail scrolls
#                to its last line; no label is
#                clipped; every visible text renders at >= MIN_PHYSICAL_FONT
#                physical pixels (compact text growth at 640x480)
#
# Summary: "PASSIVE SELECTION VISUAL captures=N checks=N failures=0
# sections=3/3" (captures=0 headless). Scripts that name autoloads are
# reached through the running scene, never preloaded here.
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
const REAPER := &"desert_reaper"
const WARDEN := &"warden_blades"
const SENTINEL := &"sentinel_revolvers"
const SCRAP := &"scrap_guardians"
const TOTEM := &"thunder_totem"
const PHANTOM := &"phantom_executioner"
const CARRION := &"carrion_swarm"
const GLASS := &"glass_cannon"
const LAST_STAND := &"last_stand"
const MOMENTUM := &"momentum"
const BERSERKER := &"berserker"
const IRON_SKIN := &"iron_skin"
const PREDATOR := &"predator"
const VAMPIRISM := &"vampirism"
const SECOND_WIND := &"second_wind"
const SOUL_COLLECTOR := &"soul_collector"
const GAMBLER := &"gambler"
const PURIFIED_BLOOD := &"purified_blood"
const OVERDRIVE := &"overdrive"
const EXECUTIONER := &"executioner"
const LONE_SURVIVOR := &"lone_survivor"
const HEAVYWEIGHT := &"heavyweight"
# Glass Cannon's origin: the existing achievement Dune Survivor.
const GLASS_ACHIEVEMENT := &"survival_victory"
const MIN_PHYSICAL_FONT := 10.0
const SECTION_MINIMUMS := {"states": 120, "interaction": 24, "layout": 36}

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
	begin_section("states")
	for dimensions in SIZES:
		for locale: String in LOCALES:
			await _states_scenario(dimensions, locale)
	end_section()
	begin_section("interaction")
	for dimensions in SIZES:
		await _interaction_scenario(dimensions)
	end_section()
	begin_section("layout")
	for dimensions in SIZES:
		for locale: String in LOCALES:
			await _layout_scenario(dimensions, locale)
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
	print("PASSIVE SELECTION VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures,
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
	# A real mouse click through Input (hit-tested by the viewport). Input
	# events carry WINDOW coordinates; the project stretches canvas_items
	# (expand), so at 640x480 the logical (viewport) position differs from the
	# window position. Map the control's centre: canvas -> viewport (canvas
	# transform) -> window (final / stretch transform); the viewport applies
	# the inverse when it receives the event.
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
	root.get_texture().get_image().save_png(Paths.output_file("passive_selection", "%s-%s.png" % [file_name, renderer]))
	captures += 1


func set_window(dimensions: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(dimensions)
	root.size = dimensions


func wait_armed(picker: Control) -> bool:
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
	# The smallest rendered remembered font of the visible texts, in PHYSICAL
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


func lease_with(store: ProfileStore) -> void:
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})


func prepare_profile() -> void:
	# Warden Blades and Sentinel Revolvers owned, Scrap Guardians locked;
	# three slots; Sentinel Revolvers in the Gunslinger's slot 1, Warden
	# Blades in slot 2. Dune Survivor earned (Glass Cannon owned, not
	# equipped); Long Night / First Steps not (Last Stand, Momentum locked).
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	var profile := ProfileData.create(ProfileOwner.local_owner())
	profile.economy.credit_units(REAPER, 7 * 1800)
	profile.economy.credit_units(GUN, 23 * 1800)
	profile.economy.credit_coins(9876)
	profile.grant_achievement(GLASS_ACHIEVEMENT)
	profile.revision = 1
	store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(profile)
	lease_with(store)
	gp.purchase_skill_node(REAPER, &"desert_reaper.walk_speed")
	gp.purchase_skill_node(REAPER, &"desert_reaper.passive.warden_blades")
	gp.purchase_skill_node(GUN, &"gunslinger.walk_speed")
	gp.purchase_skill_node(GUN, &"gunslinger.passive.sentinel_revolvers")
	gp.purchase_shared_node(GUN, &"shared.passive_slots")
	gp.purchase_shared_node(GUN, &"shared.passive_slots")
	gp.equip_passive(GUN, 0, SENTINEL)
	gp.equip_passive(GUN, 1, WARDEN)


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


func state_of(picker: Control, passive_id: StringName) -> String:
	var card: Button = picker.call("card_button", passive_id)
	return String((card.find_child("State", true, false) as Label).text)


func focus_card(picker: Control, passive_id: StringName) -> void:
	(picker.call("card_button", passive_id) as Control).grab_focus()
	await frames(4)


# ----------------------------------------------------------------- states --

func _states_scenario(dimensions: Vector2i, locale: String) -> void:
	var tag := "%s-%dx%d" % [locale, dimensions.x, dimensions.y]
	prepare_profile()
	# The equipped trait: Glass Cannon (owned through Dune Survivor) in slot 3.
	check(bool(gp.equip_passive(GUN, 2, GLASS).ok) and gp.get_run_passives(GUN) == [SENTINEL, WARDEN, GLASS],
		"%s: Glass Cannon equipped in slot 3 (a trait takes one of the same slots)" % tag)
	var select: Control = await open_loadout(locale, dimensions)
	check(select.loadout_modal.visible, "%s: the Loadout dialog is open" % tag)
	var picker: Control = await open_slot(select, 0)
	check(picker.visible, "%s: slot 1 opens the selection dialog" % tag)
	check(bool(picker.get("compact")) == (dimensions.x < Style.COMPACT_WINDOW), "%s: compact follows the physical width" % tag)
	# Equipped here (the preselection).
	check(StringName(picker.get("selected")) == SENTINEL, "%s: Sentinel Revolvers preselected" % tag)
	check(state_of(picker, SENTINEL) == LocText.translate("Equipped in this slot"), "%s: Sentinel Equipped in this slot" % tag)
	check(state_of(picker, WARDEN) == LocText.tr_format("Equipped in slot {slot}", {"slot": 2}), "%s: Warden in slot 2" % tag)
	check(state_of(picker, SCRAP) == LocText.tr_format("Locked: {cost} SP in the {character} tree",
		{"cost": 6, "character": LocText.translate("Scattergunner")}), "%s: Scrap Locked with its price and tree" % tag)
	check(state_of(picker, TOTEM) == LocText.tr_format("Locked: {cost} SP for the shared skill {skill}",
		{"cost": 8, "skill": LocText.translate("Thunder Totem")}), "%s: Thunder Totem Locked with its shared skill price" % tag)
	check((picker.get("equip_button") as Button).disabled and not (picker.get("unequip_button") as Button).disabled,
		"%s: own passive: Equip off, Unequip on" % tag)
	check(resolved(picker), "%s: equipped state resolved" % tag)
	check(String(picker.call("detail_text")).contains(LocText.tr_format("Rank {rank}/{max}", {"rank": 3, "max": 3})),
		"%s: the detail lists rank 3/3" % tag)
	await capture("equipped-%s" % tag)
	# Locked (Scrap Guardians).
	await focus_card(picker, SCRAP)
	check(StringName(picker.get("selected")) == SCRAP and (picker.get("equip_button") as Button).disabled,
		"%s: locked selection: Equip off" % tag)
	check(not String((picker.get("status_label") as Label).text).is_empty(), "%s: locked status shown" % tag)
	check(resolved(picker), "%s: locked state resolved" % tag)
	await capture("locked-%s" % tag)
	# Duplicate (Warden Blades already in slot 2) on slot 1.
	await focus_card(picker, WARDEN)
	check((picker.get("equip_button") as Button).disabled
		and String((picker.get("status_label") as Label).text).contains("2"), "%s: duplicate refused, names slot 2" % tag)
	await capture("duplicate-%s" % tag)
	# The equipped trait (Glass Cannon in slot 3): marked as a trait, its exact
	# rows and the direct-hit note, no run ranks; legible and unclipped.
	await focus_card(picker, GLASS)
	var glass_name := String((picker.call("card_button", GLASS).find_child("Name", true, false) as Label).text)
	check(glass_name == LocText.tr_format("{passive} (trait)", {"passive": LocText.translate("Glass Cannon")})
		and state_of(picker, GLASS) == LocText.tr_format("Equipped in slot {slot}", {"slot": 3}),
		"%s: Glass Cannon card marked as a trait, Equipped in slot 3" % tag)
	var glass_detail := String(picker.call("detail_text"))
	check(glass_detail.contains(LocText.tr_format("{value}% maximum health", {"value": "-25"}))
		and glass_detail.contains(LocText.tr_format("{value}% weapon damage", {"value": "+30"}))
		and glass_detail.contains(LocText.translate("Weapon damage means the direct hits of your normal weapon only: never bleed, explosions, shards, passives or Ultimates."))
		and not glass_detail.contains(LocText.tr_format("Rank {rank}/{max}", {"rank": 1, "max": 3})),
		"%s: Glass Cannon detail: -25%% health, +30%% weapon damage, the direct-hit note, no ranks" % tag)
	check((picker.get("equip_button") as Button).disabled
		and String((picker.get("status_label") as Label).text).contains("3") and resolved(picker),
		"%s: the trait equipped in slot 3 is a duplicate for slot 1 (names slot 3)" % tag)
	check(unclipped(picker) and smallest_physical_font(picker) >= MIN_PHYSICAL_FONT,
		"%s: trait detail unclipped, every text >= %d physical px" % [tag, int(MIN_PHYSICAL_FONT)])
	await capture("trait-equipped-%s" % tag)
	# A locked trait (Last Stand, Long Night not earned).
	await focus_card(picker, LAST_STAND)
	check(state_of(picker, LAST_STAND) == LocText.tr_format("Locked: earn the achievement {achievement}",
		{"achievement": LocText.translate("Long Night")}) and (picker.get("equip_button") as Button).disabled,
		"%s: Last Stand locked by Long Night, Equip off" % tag)
	check(String(picker.call("detail_text")).contains(LocText.tr_format(
		"{value}% weapon damage while your health is below {threshold}% of its maximum", {"value": "+40", "threshold": "30"}))
		and resolved(picker) and unclipped(picker), "%s: Last Stand detail: exact +40%% below 30%% row, resolved" % tag)
	await capture("trait-locked-%s" % tag)
	# The three combat traits (locked: their achievements are not earned):
	# exact rows, compact and legible.
	await focus_card(picker, BERSERKER)
	check(state_of(picker, BERSERKER) == LocText.tr_format("Locked: earn the achievement {achievement}",
		{"achievement": LocText.translate("Sand Sweeper")}) and String(picker.call("detail_text")).contains(LocText.tr_format(
		"{value}% attack rate of your normal weapon per full {step}% of missing health, up to {max}%",
		{"value": "+3", "step": "10", "max": "+27"})) and resolved(picker),
		"%s: Berserker locked by Sand Sweeper, its exact +3%% per 10%% row (up to +27%%)" % tag)
	await focus_card(picker, IRON_SKIN)
	var iron_detail := String(picker.call("detail_text"))
	check(state_of(picker, IRON_SKIN) == LocText.tr_format("Locked: earn the achievement {achievement}",
		{"achievement": LocText.translate("Into the Depths")})
		and iron_detail.contains(LocText.tr_format("{value} percentage points armour (total armour still at most 50%)", {"value": "+15"}))
		and iron_detail.contains(LocText.tr_format("{value}% walking speed", {"value": "-8"})) and resolved(picker),
		"%s: Iron Skin locked by Into the Depths, +15 points armour and -8%% walking rows" % tag)
	await focus_card(picker, PREDATOR)
	check(state_of(picker, PREDATOR) == LocText.tr_format("Locked: earn the achievement {achievement}",
		{"achievement": LocText.translate("Abomination Slayer")}) and String(picker.call("detail_text")).contains(
		LocText.tr_format("{value}% weapon damage against elites and bosses only", {"value": "+25"}))
		and unclipped(picker) and smallest_physical_font(picker) >= MIN_PHYSICAL_FONT,
		"%s: Predator locked by Abomination Slayer, its exact +25%% row, legible and unclipped" % tag)
	await capture("trait-combat-%s" % tag)
	# The three recovery traits (locked: their achievements are not earned):
	# exact rows, compact and legible, the long rescue row included.
	await focus_card(picker, VAMPIRISM)
	check(state_of(picker, VAMPIRISM) == LocText.tr_format("Locked: earn the achievement {achievement}",
		{"achievement": LocText.translate("Mirror Breaker")}) and String(picker.call("detail_text")).contains(LocText.tr_format(
		"Every {kills} kills by you or your own passives restore {heal} health (never above the maximum; nothing is stored at full health)",
		{"kills": 20, "heal": "3"})) and resolved(picker),
		"%s: Vampirism locked by Mirror Breaker, its exact 20 kills / 3 health row" % tag)
	await focus_card(picker, SECOND_WIND)
	check(state_of(picker, SECOND_WIND) == LocText.tr_format("Locked: earn the achievement {achievement}",
		{"achievement": LocText.translate("Grave Survivor")}) and String(picker.call("detail_text")).contains(LocText.tr_format(
		"Once per run, a hit that would empty your health leaves you at exactly {percent}% of your maximum health instead. Travel never restores it; the normal hit immunity applies and the infection is unchanged.",
		{"percent": "30"})) and unclipped(picker) and smallest_physical_font(picker) >= MIN_PHYSICAL_FONT,
		"%s: Second Wind locked by Grave Survivor, its exact 30%% rescue row, legible and unclipped" % tag)
	await focus_card(picker, SOUL_COLLECTOR)
	check(state_of(picker, SOUL_COLLECTOR) == LocText.tr_format("Locked: earn the achievement {achievement}",
		{"achievement": LocText.translate("Someone Was Here")}) and String(picker.call("detail_text")).contains(LocText.tr_format(
		"{value}% experience for your run level only (no Skill Points, Coins or mutation effects)", {"value": "+20"}))
		and resolved(picker) and unclipped(picker),
		"%s: Soul Collector locked by Someone Was Here, its exact +20%% run-level XP row" % tag)
	await capture("trait-recovery-%s" % tag)
	# The three fortune traits (locked: their achievements are not earned):
	# exact rows, compact and legible, Overdrive's long charge row included.
	await focus_card(picker, GAMBLER)
	var gambler_detail := String(picker.call("detail_text"))
	check(state_of(picker, GAMBLER) == LocText.tr_format("Locked: earn the achievement {achievement}",
		{"achievement": LocText.translate("Restless Dead")})
		and gambler_detail.contains(LocText.tr_format("{value}% maximum health", {"value": "-15"}))
		and gambler_detail.contains(LocText.tr_format(
			"{value}% Luck (relative Coin and Medkit drop chance, added like Fortune; rewards and guaranteed drops unchanged)",
			{"value": "+50"})) and resolved(picker),
		"%s: Gambler locked by Restless Dead, its exact -15%% health and +50%% Luck rows" % tag)
	await focus_card(picker, PURIFIED_BLOOD)
	check(state_of(picker, PURIFIED_BLOOD) == LocText.tr_format("Locked: earn the achievement {achievement}",
		{"achievement": LocText.translate("Two Ways Home")}) and String(picker.call("detail_text")).contains(LocText.tr_format(
		"{value}% infection countdown speed (extra infecting hits, immunity, Cures and other timers unchanged)",
		{"value": "-30"})) and resolved(picker),
		"%s: Purified Blood locked by Two Ways Home, its exact -30%% countdown row" % tag)
	await focus_card(picker, OVERDRIVE)
	check(state_of(picker, OVERDRIVE) == LocText.tr_format("Locked: earn the achievement {achievement}",
		{"achievement": LocText.translate("Seasoned Survivors")}) and String(picker.call("detail_text")).contains(LocText.tr_format(
		"{value}% Ultimate charge from active combat time and direct weapon kills ({kill} s instead of {base} s per kill); a full charge is still {charge} s, at most {cap} s of it from kills",
		{"value": "+25", "kill": LocText.format_number(0.3125, 0, 4), "base": LocText.format_number(0.25, 0, 4),
			"charge": "90", "cap": "30"}))
		and unclipped(picker) and smallest_physical_font(picker) >= MIN_PHYSICAL_FONT,
		"%s: Overdrive locked by Seasoned Survivors, its exact +25%% / 0.3125 s row, legible and unclipped" % tag)
	await capture("trait-fortune-%s" % tag)
	# Owned and free: empty slot 2 through the real dialog (Unequip, mouse),
	# then reopen it: Warden Blades is owned, unused and ready to equip.
	await tap_key(KEY_ESCAPE)
	check(not picker.visible and root.gui_get_focus_owner() == slot_of(select, 0), "%s: Escape restores slot 1" % tag)
	picker = await open_slot(select, 1)
	check(await wait_armed(picker), "%s: armed" % tag)
	await click(picker.get("unequip_button"))
	await frames(4)
	check(not picker.visible and gp.get_run_passives(GUN) == [SENTINEL, GLASS], "%s: slot 2 emptied by Unequip (slot 3 keeps Glass Cannon)" % tag)
	picker = await open_slot(select, 1)
	check(StringName(picker.get("selected")) == WARDEN and not (picker.get("equip_button") as Button).disabled,
		"%s: owned Warden Blades ready to equip into slot 2" % tag)
	check(state_of(picker, WARDEN) == LocText.translate("Owned"), "%s: Warden Owned" % tag)
	check(resolved(picker), "%s: owned state resolved" % tag)
	await capture("owned-%s" % tag)
	# CHANGED CONTRACT (risk traits): the Utility filter is no longer empty; its
	# first real card is Momentum (locked: First Steps not earned).
	# CHANGED CONTRACT (recovery traits): Soul Collector follows Momentum;
	# Momentum stays first and selected.
	# CHANGED CONTRACT (fortune traits): Gambler and Overdrive follow Soul
	# Collector; Momentum stays first and selected.
	await click(picker.call("filter_button", &"utility"))
	await frames(4)
	check((picker.call("visible_cards") as Array) == [MOMENTUM, SOUL_COLLECTOR, GAMBLER, OVERDRIVE]
		and not (picker.get("empty_label") as Label).is_visible_in_tree()
		and StringName(picker.get("selected")) == MOMENTUM
		and state_of(picker, MOMENTUM) == LocText.tr_format("Locked: earn the achievement {achievement}",
			{"achievement": LocText.translate("First Steps")}),
		"%s: Utility shows Momentum, selected, locked by First Steps (no empty note)" % tag)
	check((picker.get("equip_button") as Button).disabled and resolved(picker)
		and String(picker.call("detail_text")).contains(LocText.tr_format(
			"Up to {value}% walking speed, built up evenly over {seconds} s of continuous walking", {"value": "+15", "seconds": "3"})),
		"%s: Momentum: Equip off, its exact ramp row, resolved" % tag)
	check(unclipped(picker) and smallest_physical_font(picker) >= MIN_PHYSICAL_FONT, "%s: Utility detail legible" % tag)
	await capture("utility-%s" % tag)
	await tap_key(KEY_ESCAPE)
	check(not picker.visible and gp.get_run_passives(GUN) == [SENTINEL, GLASS], "%s: cancel changed nothing" % tag)


# ------------------------------------------------------------ interaction --

func _interaction_scenario(dimensions: Vector2i) -> void:
	var tag := "en-%dx%d" % [dimensions.x, dimensions.y]
	prepare_profile()
	var select: Control = await open_loadout("en", dimensions)
	# Change: Warden Blades sits in slot 2, so it would be a duplicate in
	# slot 1; empty slot 2 first, then put Warden into slot 1 by keyboard.
	var picker: Control = await open_slot(select, 1)
	check(await wait_armed(picker), "%s: armed (slot 2)" % tag)
	(picker.get("unequip_button") as Button).grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	check(gp.get_run_passives(GUN) == [SENTINEL], "%s: slot 2 unequipped with Enter" % tag)
	picker = await open_slot(select, 0)
	await focus_card(picker, WARDEN)
	check(await wait_armed(picker), "%s: armed (slot 1)" % tag)
	await capture("change-before-%s" % tag)
	await tap_key(KEY_ENTER)
	check(root.gui_get_focus_owner() == picker.get("equip_button"), "%s: Enter on the card focuses Equip" % tag)
	await tap_key(KEY_ENTER)
	await frames(4)
	check(gp.get_run_passives(GUN) == [WARDEN], "%s: Warden Blades replaced Sentinel Revolvers in slot 1" % tag)
	check(not picker.visible and root.gui_get_focus_owner() == slot_of(select, 0), "%s: closed, slot 1 focused" % tag)
	var result_label: Label = select.loadout_modal.passive_panel.get("result_label")
	check(result_label.is_visible_in_tree() and result_label.text == "Warden Blades equipped in slot 1. Changes apply to your next run.",
		"%s: the panel reports the change" % tag)
	check(inside(slot_of(select, 0)), "%s: slot 1 visible after the change" % tag)
	await capture("change-after-%s" % tag)
	# Cancel: select another passive, Escape, nothing changed.
	picker = await open_slot(select, 0)
	await focus_card(picker, SENTINEL)
	check(StringName(picker.get("selected")) == SENTINEL, "%s: Sentinel selected (preview)" % tag)
	await tap_key(KEY_ESCAPE)
	check(not picker.visible and gp.get_run_passives(GUN) == [WARDEN], "%s: Escape cancels without a change" % tag)
	check(root.gui_get_focus_owner() == slot_of(select, 0) and select.loadout_modal.visible,
		"%s: focus restored, the Loadout dialog stays" % tag)
	await capture("cancel-after-%s" % tag)
	await tap_key(KEY_ESCAPE)
	check(not select.loadout_modal.visible, "%s: Loadout dialog closed" % tag)
	# The Skill Tree's Passive Loadout page has its own dialog.
	select.skill_tree_button.grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await frames(6)
	var tree: Control = select.skill_tree_modal
	tree.call("show_page", &"loadout")
	await frames(4)
	var tree_slots: Array = tree.passive_panel.get("slot_buttons")
	(tree_slots[0] as Control).grab_focus()
	await frames(2)
	await tap_key(KEY_ENTER)
	await frames(6)
	var tree_picker: Control = tree.passive_panel.get("select_modal")
	check(tree_picker.visible and StringName(tree_picker.get("selected")) == WARDEN, "%s: the tree page opens its dialog" % tag)
	check(inside(tree_picker.get("box")) and resolved(tree_picker), "%s: tree dialog inside and resolved" % tag)
	await capture("tree-page-%s" % tag)
	await tap_key(KEY_ESCAPE)
	check(tree.visible and not tree_picker.visible and root.gui_get_focus_owner() == tree_slots[0],
		"%s: Escape closes only the dialog on the tree page" % tag)
	await tap_key(KEY_ESCAPE)
	check(not tree.visible, "%s: the next Escape closes the tree" % tag)


# ----------------------------------------------------------------- layout --

func _layout_scenario(dimensions: Vector2i, locale: String) -> void:
	var tag := "%s-%dx%d" % [locale, dimensions.x, dimensions.y]
	prepare_profile()
	var select: Control = await open_loadout(locale, dimensions)
	var picker: Control = await open_slot(select, 0)
	await frames(4)
	check(inside(picker.get("box")), "%s: the dialog box lies inside the window" % tag)
	var all_inside := true
	for button: Button in picker.get("filter_buttons"):
		all_inside = all_inside and inside(button)
	for button_name: String in ["back_button", "unequip_button", "equip_button"]:
		all_inside = all_inside and inside(picker.get(button_name))
	check(all_inside, "%s: filters and buttons inside" % tag)
	var scroll: ScrollContainer = picker.get("list_scroll")
	var cards_inside := true
	# CHANGED CONTRACT (Thunder Totem): the longer list (four cards) still
	# scrolls every card fully into view, at 640x480 too.
	# CHANGED CONTRACT (Phantom Executioner): five cards; the appended last
	# card must scroll fully into view as well.
	# CHANGED CONTRACT (Carrion Swarm): six cards; the new last card too.
	# CHANGED CONTRACT (risk traits): nine cards; the three traits too.
	# CHANGED CONTRACT (combat traits): twelve cards; Berserker, Iron Skin and
	# Predator too.
	# CHANGED CONTRACT (recovery traits): fifteen cards; Vampirism, Second Wind
	# and Soul Collector too.
	# CHANGED CONTRACT (fortune traits): eighteen cards; Gambler, Purified
	# Blood and Overdrive too.
	# CHANGED CONTRACT (survival traits): twenty-one cards; Executioner, Lone
	# Survivor and Heavyweight too.
	var all_cards: Array[StringName] = [WARDEN, SENTINEL, SCRAP, TOTEM, PHANTOM, CARRION, GLASS, LAST_STAND, MOMENTUM,
		BERSERKER, IRON_SKIN, PREDATOR, VAMPIRISM, SECOND_WIND, SOUL_COLLECTOR, GAMBLER, PURIFIED_BLOOD, OVERDRIVE,
		EXECUTIONER, LONE_SURVIVOR, HEAVYWEIGHT]
	check((picker.call("visible_cards") as Array) == all_cards, "%s: All lists the twenty-one cards in catalog order" % tag)
	for passive_id: StringName in all_cards:
		var card: Button = picker.call("card_button", passive_id)
		scroll.ensure_control_visible(card)
		await frames(2)
		cards_inside = cards_inside and inside(card) and scroll.get_global_rect().grow(1).encloses(card.get_global_rect())
	check(cards_inside, "%s: every card reachable inside the list" % tag)
	# Controller: D-pad Down from the first card walks the list (focus and
	# preview) past Momentum (after 8 steps), Predator (after 11), Soul
	# Collector (after 14) and Overdrive (after 17, all former last cards) to
	# the new last card Heavyweight (after 20), which the list scrolls fully
	# into view.
	# CHANGED CONTRACT (survival traits): Overdrive is no longer the last card.
	gi._on_pad_activity(7)
	(picker.call("card_button", WARDEN) as Control).grab_focus()
	await frames(2)
	var momentum_card: Control = picker.call("card_button", MOMENTUM)
	for step in range(8):
		await tap_pad(JOY_BUTTON_DPAD_DOWN)
	await frames(4)
	check(root.gui_get_focus_owner() == momentum_card and StringName(picker.get("selected")) == MOMENTUM
		and scroll.get_global_rect().grow(1).encloses(momentum_card.get_global_rect()),
		"%s: D-pad Down x8 reaches Momentum, selected and fully inside the list" % tag)
	var predator_card: Control = picker.call("card_button", PREDATOR)
	for step in range(3):
		await tap_pad(JOY_BUTTON_DPAD_DOWN)
	await frames(4)
	check(root.gui_get_focus_owner() == predator_card and StringName(picker.get("selected")) == PREDATOR
		and scroll.get_global_rect().grow(1).encloses(predator_card.get_global_rect()),
		"%s: D-pad Down x11 reaches Predator, selected and fully inside the list" % tag)
	var soul_card: Control = picker.call("card_button", SOUL_COLLECTOR)
	for step in range(3):
		await tap_pad(JOY_BUTTON_DPAD_DOWN)
	await frames(4)
	check(root.gui_get_focus_owner() == soul_card and StringName(picker.get("selected")) == SOUL_COLLECTOR
		and scroll.get_global_rect().grow(1).encloses(soul_card.get_global_rect()),
		"%s: D-pad Down x14 reaches Soul Collector, selected and fully inside the list" % tag)
	var overdrive_card: Control = picker.call("card_button", OVERDRIVE)
	for step in range(3):
		await tap_pad(JOY_BUTTON_DPAD_DOWN)
	await frames(4)
	check(root.gui_get_focus_owner() == overdrive_card and StringName(picker.get("selected")) == OVERDRIVE
		and scroll.get_global_rect().grow(1).encloses(overdrive_card.get_global_rect()),
		"%s: D-pad Down x17 reaches Overdrive, selected and fully inside the list" % tag)
	var heavyweight_card: Control = picker.call("card_button", HEAVYWEIGHT)
	for step in range(3):
		await tap_pad(JOY_BUTTON_DPAD_DOWN)
	await frames(4)
	check(root.gui_get_focus_owner() == heavyweight_card and StringName(picker.get("selected")) == HEAVYWEIGHT
		and scroll.get_global_rect().grow(1).encloses(heavyweight_card.get_global_rect()),
		"%s: D-pad Down x20 reaches Heavyweight (the last card), selected and fully inside the list" % tag)
	gi._on_keyboard_mouse_activity()
	# The detail scrolls to its last line.
	var detail: ScrollContainer = picker.get("detail_scroll")
	detail.scroll_vertical = 1000000
	await frames(3)
	var origin: Label = picker.get("detail_origin")
	check(detail.get_global_rect().grow(1).encloses(origin.get_global_rect()), "%s: the detail's last line is reachable" % tag)
	check(unclipped(picker), "%s: no label is clipped" % tag)
	check(smallest_physical_font(picker) >= MIN_PHYSICAL_FONT, "%s: every text >= %d physical px (%.1f)" % [tag,
		int(MIN_PHYSICAL_FONT), smallest_physical_font(picker)])
	await capture("layout-%s" % tag)
	await tap_key(KEY_ESCAPE)
	check(not picker.visible, "%s: closed" % tag)
