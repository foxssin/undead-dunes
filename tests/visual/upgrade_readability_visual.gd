extends SceneTree

# ---------------------------------------------------------------------------
# UPGRADE READABILITY VISUAL: a bounded rendered fixture of the readable
# level-up, oasis and mutation cards over REAL paused arenas (fixed seeds,
# all four persistence leases). Every scene also runs its assertions
# headless; PNG captures are only written with a rendering device.
#
#   reaper-<locale>-<size>     the approved concept: SOUL HARVEST, LONG REACH
#                              (focused = selected) and SHARPENED EDGE, all NEW
#   gunslinger-<locale>-<size> HOT BARREL (special), SPLIT SHOT with Heavy
#                              Rounds owned (shared volley), DEADEYE
#   shotgun-<locale>-<size>    EXTRA PELLETS, HEAVY IMPACT rank 2 and BUCKSHOT
#                              (derived impact damage)
#   oasis-<locale>-<size>      Offering (cost), Oasis Ward replacing a running
#                              Desert Hunter, Resonant Water beside it
#   pouch-<locale>-<size>      a full healthy pouch: no Drink, the Spring's
#                              ground Cure, a large grouped Supplies bundle
#   mutation-<locale>-<size>   the three mutations plus Remain Human (four)
#   *-playstation / *-xbox     controller prompt families at 1280x720
#   reaper-art-1280x720        an Inspector-style TEST texture on Long Reach
#                              (the shipped frames stay empty everywhere else)
# Locales en, de, pl; windows 640x480, 1280x720, 1920x1080 (canvas_items
# stretch). Checks per scene: the panel at about 80 percent of the canvas
# width, the expected number of visible cards, every
# card line inside its card at full height, the panel/header/footer on
# screen, a readable physical font size, square EMPTY artwork frames (except
# the test texture), exactly one selected card (marker), the hidden reroll
# slot, live prompt glyphs (no bracketed button text) and no unresolved
# placeholder.
#
#   <godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/upgrade_readability_visual.gd [-- --out=<folder>]
# Prints "UPGRADE READABILITY VISUAL captures=N checks=N failures=M".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const OASIS_RULES := "res://data/run/standard_oasis_reward_rules.tres"
const OUTPUT := "upgrade_readability_visual"
const SIZES := [Vector2i(640, 480), Vector2i(1280, 720), Vector2i(1920, 1080)]
const LOCALES := ["en", "de", "pl"]
const PAD := 4
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
# Oasis catalogue (player health and damage, docs/ARCHITECTURE.md "Medkits"): mend_wounds is part
# of the pool now; listed so a test-only pool zeroes it like every other id.
const OASIS_IDS: Array[StringName] = [&"drink", &"supplies", &"fresh_insight", &"resonant_water",
	&"cleansing_spring", &"offering", &"swift_sands", &"suns_fury", &"desert_hunter", &"steady_pulse",
	&"oasis_ward", &"buried_talisman", &"mend_wounds"]

var checks := 0
var failures := 0
var captures := 0
var session: Node
var gi: Node
var gl: Node


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	var ga: Node = root.get_node("GameAudio")
	var gp: Node = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	var reaper_offer: Array[StringName] = [&"heavy_slash", &"long_reach", &"sharpened_edge"]
	var reaper_owned: Array[StringName] = []
	var gun_offer: Array[StringName] = [&"long_barrel", &"split_shot", &"deadeye"]
	var gun_owned: Array[StringName] = [&"heavy_rounds"]
	var shotgun_offer: Array[StringName] = [&"extra_pellets", &"stopping_power", &"buckshot"]
	var shotgun_owned: Array[StringName] = [&"stopping_power"]
	# The concept selects LONG REACH (slot 1).
	await _upgrade_scene("reaper", REAPER, reaper_offer, reaper_owned, 1)
	await _upgrade_scene("gunslinger", GUNSLINGER, gun_offer, gun_owned, 0)
	await _upgrade_scene("shotgun", SCATTERGUNNER, shotgun_offer, shotgun_owned, 0)
	await _oasis_scene("oasis")
	await _oasis_scene("pouch")
	await _mutation_scene()
	await _artwork_scene()
	set_window(Vector2i(1280, 720))
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	print("UPGRADE READABILITY VISUAL captures=%d checks=%d failures=%d" % [captures, checks, failures])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------------ helpers --

func set_window(size: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(size)
	root.size = size


func capture(file_name: String) -> void:
	await frames(4)
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(Paths.output_file(OUTPUT, file_name + ".png"))
	captures += 1


func pool_rules(weights: Dictionary) -> OasisRewardRules:
	# TEST-ONLY rules where only the given options can be drawn.
	var shipped: OasisRewardRules = load(OASIS_RULES)
	var rules := OasisRewardRules.new()
	rules.supplies_xp_fraction = shipped.supplies_xp_fraction
	rules.supplies_min_xp = shipped.supplies_min_xp
	rules.drink_immunity_seconds = shipped.drink_immunity_seconds
	var blessings: Array[BlessingDefinition] = shipped.blessings.duplicate()
	rules.blessings = blessings
	var all := {}
	for id in OASIS_IDS:
		all[id] = 0.0
	for id: Variant in weights.keys():
		all[StringName(id)] = float(weights[id])
	rules.option_weights = all
	return rules


func new_arena(character: int, rules: OasisRewardRules = null) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 4343)
	if rules != null:
		arena.set("oasis_reward_rules", rules)
	change_scene_to_node(arena)
	await frames(4)
	paused = true
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	root.gui_release_focus()
	return arena


func leave() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func visible_cards(menu: Control) -> Array:
	var result: Array = []
	for card: Variant in menu.choices:
		if card is ChoiceCard and (card as ChoiceCard).visible:
			result.append(card)
	return result


func assert_scene(menu: Control, label: String, expected_cards: int, art_expected: StringName = &"") -> void:
	var layout: ChoiceModalLayout = menu.layout
	var canvas := Rect2(Vector2.ZERO, menu.get_viewport_rect().size).grow(1.0)
	check(canvas.encloses(menu.get_panel().get_global_rect()) and canvas.encloses(layout.header.get_global_rect())
		and canvas.encloses(layout.footer.get_global_rect()), "%s: panel, header and prompt footer on screen" % label)
	# The approved mockup: about 80 percent of the logical canvas width
	# (responsive min/max limits in ChoiceModalLayout.card_width_for).
	var panel_width: float = menu.get_panel().get_global_rect().size.x
	var canvas_width: float = menu.get_viewport_rect().size.x
	check(panel_width >= canvas_width * 0.72 and panel_width <= canvas_width * 0.9,
		"%s: the panel uses about 80 percent of the canvas width (%.0f of %.0f px)" % [label, panel_width, canvas_width])
	var cards := visible_cards(menu)
	check(cards.size() == expected_cards, "%s: %d cards visible (%d)" % [label, expected_cards, cards.size()])
	var shrink := float(root.size.y) / maxf(menu.get_viewport_rect().size.y, 1.0)
	var lines_ok := true
	var readable := true
	var frames_ok := true
	var clean := true
	var selected := 0
	for card: ChoiceCard in cards:
		if card.is_selected_card():
			selected += 1
		var card_rect := card.get_global_rect().grow(1.0)
		for text_control: Label in card.get_text_controls():
			var rect := text_control.get_global_rect()
			if text_control.text.is_empty() or not card_rect.encloses(rect) \
					or rect.size.y + 1.0 < text_control.get_combined_minimum_size().y:
				lines_ok = false
				print("  %s clipped: %s" % [label, text_control.text])
			if float(text_control.get_theme_font_size("font_size")) * shrink < 9.5:
				readable = false
		var text := card.get_display_text()
		if text.contains("{") or text.contains("}") or text.contains("[Cross]") or text.contains("[A]") or text.contains("[Enter]"):
			clean = false
			print("  %s text: %s" % [label, text])
		var frame := card.art_frame.get_global_rect()
		var wants_art := card.artwork_key == art_expected and art_expected != &""
		if frame.size.x < 20.0 or not is_equal_approx(frame.size.x, frame.size.y) or ((card.get_artwork() != null) != wants_art):
			frames_ok = false
	check(lines_ok, "%s: every card line is inside its card at full wrapped height" % label)
	check(readable, "%s: card text >= 9.5 physical px" % label)
	check(clean, "%s: no placeholder or bracketed button text" % label)
	check(frames_ok, "%s: square artwork frames, empty unless a test texture is bound by id" % label)
	check(selected == 1, "%s: exactly one selected card with the marker (%d)" % [label, selected])
	# Level-up rerolls patch: only the level-up menu shows its RerollButton.
	if "reroll_button" in menu and menu.get("reroll_button") != null:
		var reroll_button: Button = menu.get("reroll_button")
		check(layout.reroll_slot.visible and layout.reroll_slot.focus_mode == Control.FOCUS_NONE
			and reroll_button.is_visible_in_tree() and canvas.encloses(reroll_button.get_global_rect())
			and not reroll_button.text.contains("{"), "%s: the level-up reroll button is shown in the reserved slot" % label)
	else:
		check(not layout.reroll_slot.visible and layout.reroll_slot.focus_mode == Control.FOCUS_NONE, "%s: reroll slot reserved, hidden" % label)
	var glyphs: Array = layout.prompt_bar.get_glyphs()
	glyphs.append_array(layout.confirm_bar.get_glyphs())
	var glyphs_ok := glyphs.size() >= 2
	for glyph: PromptGlyph in glyphs:
		if glyph.prompt.is_empty() or not glyph.is_visible_in_tree():
			glyphs_ok = false
	check(glyphs_ok, "%s: live navigate/confirm glyphs drawn" % label)
	var header := String(layout.heading.text) + String(layout.context_label.text) + String(layout.info_label.text)
	check(not header.contains("{") and not header.contains("[Cross]"), "%s: header resolved" % label)


func sweep(menu: Control, prefix: String, expected_cards: int, focus_slot: int) -> void:
	# Every locale at every size, keyboard prompts; the same frozen offer.
	gi._on_keyboard_mouse_activity()
	for size: Vector2i in SIZES:
		set_window(size)
		for locale: String in LOCALES:
			gl.set_locale_now(locale)
			menu.choices[focus_slot].grab_focus()
			await frames(4)
			var label := "%s-%s-%dx%d" % [prefix, locale, size.x, size.y]
			assert_scene(menu, label, expected_cards)
			await capture(label)
	set_window(Vector2i(1280, 720))
	gi._on_pad_activity(PAD)
	for family: StringName in [&"playstation", &"xbox"]:
		gi.set_prompt_family(family)
		for locale: String in LOCALES:
			gl.set_locale_now(locale)
			menu.choices[focus_slot].grab_focus()
			await frames(4)
			var label := "%s-%s-1280x720-%s" % [prefix, locale, family]
			assert_scene(menu, label, expected_cards)
			var confirm: PromptGlyph = menu.layout.confirm_bar.get_glyphs()[0]
			if family == &"playstation":
				check(confirm.get_symbol() == "cross", "%s: the Cross glyph confirms" % label)
			else:
				check(confirm.get_label_text() == "A", "%s: A confirms" % label)
			await capture(label)
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")


# ------------------------------------------------------------------ scenes --

func _upgrade_scene(prefix: String, character: int, offer: Array[StringName], owned: Array[StringName], focus_slot: int) -> void:
	var arena: Node = await new_arena(character)
	for id in owned:
		check(bool(arena.player.apply_upgrade(id)), "%s: fixture rank %s" % [prefix, id])
	var state: RunState = arena.run_state
	arena.level_ups.current_offer = offer.duplicate()
	# The deliberate bonus level legitimately awards the rest of the XP bar;
	# check that grant explicitly, then take the capture-invariant baseline
	# AFTER the modal opened (see the end of this scene).
	var xp_before_grant: int = state.total_xp
	var granted: int = state.grant_bonus_level()
	check(granted >= 1 and state.total_xp == xp_before_grant + granted, "%s: the bonus level awarded +%d XP once" % [prefix, granted])
	arena.check_level_up()
	await frames(4)
	var menu: Control = arena.upgrade_menu
	check(int(arena.flow_state) == 2 and menu.visible and menu.offer_ids == offer, "%s: the real modal shows the offer" % prefix)
	var ranks: Dictionary = arena.player.upgrades.ranks.duplicate()
	var xp: int = state.total_xp
	var pending: int = state.pending_level_ups
	var rng_state: int = arena.level_ups.rng.state
	var armed_at: int = menu._armed_after_msec
	var presents: int = menu.present_count
	await sweep(menu, prefix, offer.size(), focus_slot)
	check(menu.offer_ids == offer and arena.level_ups.current_offer == offer and menu.present_count == presents
		and menu._armed_after_msec == armed_at and arena.player.upgrades.ranks == ranks and int(state.total_xp) == xp
		and int(state.pending_level_ups) == pending and arena.level_ups.rng.state == rng_state,
		"%s: captures never rerolled, re-presented, re-armed or applied anything" % prefix)
	for index in range(offer.size()):
		var view: Dictionary = menu.get_card_view(index)
		print("info: %s card %d %s | %s" % [prefix, index, view.get("title", ""), UpgradePresentation.rows_text(view).replace("\n", " / ")])
	await leave()


func _oasis_scene(prefix: String) -> void:
	var weights := {&"offering": 100.0, &"oasis_ward": 100.0, &"resonant_water": 100.0}
	if prefix == "pouch":
		weights = {&"drink": 100.0, &"cleansing_spring": 100.0, &"supplies": 100.0}
	var arena: Node = await new_arena(GUNSLINGER, pool_rules(weights))
	var state: RunState = arena.run_state
	state.cures = state.get_capacity()
	if prefix == "oasis":
		arena.oasis.apply_blessing(arena.oasis.rewards.rules.get_blessing(&"desert_hunter"))
		arena.oasis.blessings.advance(13.0)
	else:
		state.level = 400
	if not bool(arena.oases.debug_spawn_now()):
		check(false, "%s: an oasis site was placed" % prefix)
		await leave()
		return
	arena.player.global_position = arena.oases.site.global_position + Vector3(0.6, 0.0, 0.0)
	arena.oasis.advance_channel(2.0)
	await frames(4)
	var menu: Control = arena.oasis_menu
	check(int(arena.flow_state) == 5 and menu.visible, "%s: the real oasis modal opens" % prefix)
	var token: int = arena.oasis.rewards.token
	var ids: Array[StringName] = arena.oasis.rewards.option_ids()
	await sweep(menu, prefix, ids.size(), 0)
	check(arena.oasis.rewards.token == token and arena.oasis.rewards.option_ids() == ids, "%s: the frozen offer survived every capture" % prefix)
	for index in range(ids.size()):
		var view: Dictionary = menu.card_views[index]
		var line := PackedStringArray()
		for row: Dictionary in view.get("rows", []):
			line.append("%s[%s]" % [row.get("text", ""), row.get("tone", "")])
		print("info: %s card %d %s | %s" % [prefix, index, view.get("title", ""), " / ".join(line)])
	await leave()


func _mutation_scene() -> void:
	var arena: Node = await new_arena(REAPER)
	var state: RunState = arena.run_state
	state.immunity_remaining = 0.0
	state.register_hit()
	state.immunity_remaining = 9999.0
	state.collect_cure()
	arena.notify_infection_cleared()
	await frames(4)
	var menu: Control = arena.mutation.menu
	check(int(arena.flow_state) == 7 and menu.visible, "mutation: the real identity choice opens")
	# Remain Human (the fourth card) is the focused one in every capture.
	await sweep(menu, "mutation", 4, 3)
	check(state.mutations.has_pending_choice(), "mutation: captures never chose anything")
	await leave()


func _artwork_scene() -> void:
	# An Inspector-style TEST texture bound by the stable id &"long_reach".
	var arena: Node = await new_arena(REAPER)
	var offer: Array[StringName] = [&"heavy_slash", &"long_reach", &"sharpened_edge"]
	arena.level_ups.current_offer = offer.duplicate()
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(4)
	var menu: Control = arena.upgrade_menu
	var image := Image.create(48, 32, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.85, 0.55, 0.25))
	for x in range(48):
		image.set_pixel(x, 16, Color(0.2, 0.1, 0.05))
	var table := ChoiceArtwork.new()
	table.by_id[&"long_reach"] = ImageTexture.create_from_image(image)
	var empty_size: Vector2 = menu.choices[1].art_frame.size
	menu.artwork = table
	set_window(Vector2i(1280, 720))
	gl.set_locale_now("de")
	gl.set_locale_now("en")
	menu.choices[1].grab_focus()
	await frames(4)
	assert_scene(menu, "reaper-art-1280x720", 3, &"long_reach")
	check(menu.choices[1].art_frame.size == empty_size, "reaper-art: the frame keeps its geometry with a texture")
	await capture("reaper-art-1280x720")
	await leave()
