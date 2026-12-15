extends SceneTree

# ---------------------------------------------------------------------------
# OASIS POOL VISUAL: a deterministic rendered fixture over REAL arenas (all
# four persistence leases, fixed seeds, tree paused) for the oasis reward
# pool. Every scene also runs its layout checks headless; captures are only
# written with a rendering device.
#
#   cards-a-<locale>-<size>[-pad]   Scavenge Supplies, Cleansing Spring
#                                   (infected: heal + ground Cure) and Oasis
#                                   Ward replacing a running Desert Hunter
#                                   (charges + the replacement line)
#   cards-b-<locale>-<size>[-pad]   Offering (cost), Steady Pulse and Resonant
#                                   Water refreshing a running Resonance
#   cards-c-<locale>-<size>[-pad]   (Mend Wounds heal card) a WOUNDED run: Mend Wounds, Drink
#                                   Deeply and Scavenge Supplies. 100 HP, Cures
#                                   and immunity cleared, one accepted 40 HP
#                                   infecting hit -> 60 / 100 HP, infected, no
#                                   Cure: Mend shows "+25 ... (60 -> 85 of 100)"
#                                   plus its "infection unchanged" condition,
#                                   Drink shows the cleanse instead. en/de/pl
#                                   only (no en_XA pseudo pass for this set)
#   hud-<locale>-<size>             the side panel with an active Oasis Ward
#                                   ("charges left") AND Resonance, plus a
#                                   reward toast: no overlap, inside the panel
# Locales: en, de, pl (+ the pseudo locale en_XA for the size checks only).
# Sizes: 1280x720, 1920x1080 and 640x480 windows (canvas_items stretch).
# Prompt families: keyboard/mouse, then PlayStation and Xbox (pad suffix).
# Checks: three visible cards, no unresolved {placeholder} or bracketed
# button text, every card inside the menu rect, the panel's minimum size
# within the 1280x720 logical canvas, the live prompt bar present, the HUD
# blessing/Resonance lines visible inside the side panel and the toast clear
# of every reserved HUD rect. SET_C adds: the wounded/infected fixture, the
# real offer holding all three ids, the model's frozen 25 HP heal, the REAL
# Mend ChoiceCard (found by its option id) showing the exact heal line and the
# condition line, and a Drink card that cleanses and shows no heal line.
# Background HUD consistency: SET_C refreshes the real HUD after its model hit and checks that the
# background HUD shows the same localized Health 60 / 100 and the infection.
#
#   <godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/oasis_pool_visual.gd [-- --out=<folder>]
# Prints "OASIS POOL VISUAL captures=N checks=N failures=M".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const RULES := "res://data/run/standard_oasis_reward_rules.tres"
const OUTPUT := "oasis_pool_visual"
const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(640, 480)]
const LIMIT := Vector2(1280, 720)
const PAD := 4
# Oasis catalogue (player health and damage, docs/ARCHITECTURE.md "Medkits"): mend_wounds is part
# of the pool now; listed so a test-only pool zeroes it like every other id.
const ALL_IDS: Array[StringName] = [&"drink", &"supplies", &"fresh_insight", &"resonant_water",
	&"cleansing_spring", &"offering", &"swift_sands", &"suns_fury", &"desert_hunter", &"steady_pulse",
	&"oasis_ward", &"buried_talisman", &"mend_wounds"]
const SET_A := {&"supplies": 100.0, &"cleansing_spring": 100.0, &"oasis_ward": 100.0}
const SET_B := {&"offering": 100.0, &"steady_pulse": 100.0, &"resonant_water": 100.0}
# Mend Wounds: the heal card on a wounded run.
const SET_C := {&"mend_wounds": 100.0, &"drink": 100.0, &"supplies": 100.0}
const SET_C_HIT_HP := 40.0
# The production HUD/card amount formatter (whole numbers without decimals).
const HealthScale := preload("res://scripts/combat/health_scale.gd")
const MEND_HEAL_MSG := "+{heal} health now ({before} -> {after} of {max})"
const MEND_CONDITION_MSG := "Heals wounds only: the infection and your Cures are unchanged"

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
	for size: Vector2i in SIZES:
		set_window(size)
		var suffix := "%dx%d" % [size.x, size.y]
		for locale in ["en", "de", "pl", "en_XA"]:
			gl.set_locale_now(locale)
			await _cards("a", SET_A, locale, suffix, "")
			await _cards("b", SET_B, locale, suffix, "")
			if locale != "en_XA":
				# Mend Wounds: the wounded heal card set, en/de/pl at every size.
				await _cards("c", SET_C, locale, suffix, "")
				await _hud(locale, suffix)
	set_window(Vector2i(1280, 720))
	gi._on_pad_activity(PAD)
	for family in [&"playstation", &"xbox"]:
		gi.set_prompt_family(family)
		for locale in ["en", "de", "pl"]:
			gl.set_locale_now(locale)
			await _cards("a", SET_A, locale, "1280x720", "-" + String(family))
			# Mend Wounds: the wounded heal card set with the pad prompts as well.
			await _cards("c", SET_C, locale, "1280x720", "-" + String(family))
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
	print("OASIS POOL VISUAL captures=%d checks=%d failures=%d" % [captures, checks, failures])
	quit(0 if failures == 0 else 1)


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
	var shipped: OasisRewardRules = load(RULES)
	var rules := OasisRewardRules.new()
	rules.supplies_xp_fraction = shipped.supplies_xp_fraction
	rules.supplies_min_xp = shipped.supplies_min_xp
	rules.drink_immunity_seconds = shipped.drink_immunity_seconds
	# Mend Wounds: the shipped heal (SET_C); no effect on SET_A/SET_B,
	# where its weight is 0.
	rules.mend_hp = shipped.mend_hp
	var blessings: Array[BlessingDefinition] = shipped.blessings.duplicate()
	rules.blessings = blessings
	var all := {}
	for id in ALL_IDS:
		all[id] = 0.0
	for id: Variant in weights.keys():
		all[StringName(id)] = float(weights[id])
	rules.option_weights = all
	return rules


func new_arena(rules: OasisRewardRules) -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 4242)
	arena.set("oasis_reward_rules", rules)
	change_scene_to_node(arena)
	await frames(4)
	paused = true
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	root.gui_release_focus()
	return arena


func open_oasis(arena: Node) -> bool:
	if not bool(arena.oases.debug_spawn_now()):
		return false
	arena.player.global_position = arena.oases.site.global_position + Vector3(0.6, 0.0, 0.0)
	arena.oasis.advance_channel(2.0)
	await frames(4)
	return int(arena.flow_state) == 5 and bool(arena.oasis_menu.visible)


func _cards(set_name: String, weights: Dictionary, locale: String, suffix: String, pad_suffix: String) -> void:
	var arena: Node = await new_arena(pool_rules(weights))
	var state: RunState = arena.run_state
	var rules: OasisRewardRules = arena.oasis.rewards.rules
	if set_name == "a":
		# Infected (Spring heals + drops), a running Desert Hunter (the Ward
		# card names it), level 12 for a realistic Supplies number.
		state.level = 12
		state.immunity_remaining = 0.0
		state.register_hit()
		state.immunity_remaining = 9999.0
		arena.oasis.apply_blessing(rules.get_blessing(&"desert_hunter"))
		arena.oasis.blessings.advance(13.0)
	elif set_name == "b":
		# A carried Cure (Offering), a running Resonance (refresh line) and a
		# running Oasis Ward (charges in the Steady Pulse replacement line).
		state.cures = 1
		arena.resonance.model.buff_remaining = 12.0
		arena.oasis.apply_blessing(rules.get_blessing(&"oasis_ward"))
		arena.oasis.blessings.consume_ward_charge()
	var label := "cards-%s-%s-%s%s" % [set_name, locale, suffix, pad_suffix]
	if set_name == "c":
		# Mend Wounds WOUNDED fixture: Cures and immunity cleared FIRST, then ONE real
		# accepted 40 HP infecting hit through the model: 100 -> 60 HP, infected
		# (no Cure stops it). Immunity is restored afterwards, as in new_arena.
		state.cures = 0
		state.immunity_remaining = 0.0
		var outcome: StringName = state.apply_player_hit(SET_C_HIT_HP, true)
		# Background HUD STAGING: this direct model call bypasses the runtime combat path
		# (hit_accepted -> arena HUD refresh), so the paused fixture's background
		# HUD still showed 100 / 100 and no infection. Refresh the REAL HUD once
		# through the production arena.refresh_hud() (no label edits), with the
		# real post-hit immunity, before the guard immunity is restored and the
		# cards are opened / rendered.
		arena.refresh_hud()
		state.immunity_remaining = 9999.0
		check(outcome == RunState.HIT_INFECTED and is_equal_approx(state.hp, 60.0) and is_equal_approx(state.max_hp, 100.0)
			and state.is_infected() and state.cures == 0 and state.needs_healing(),
			"%s: wounded fixture 60 / 100 HP, infected, no Cure (%s, %.1f HP)" % [label, outcome, state.hp])
	check(await open_oasis(arena), "%s: the real modal opens" % label)
	var menu: Control = arena.oasis_menu
	var visible := 0
	var clean := true
	var inside := true
	var area := Rect2(Vector2.ZERO, menu.size)
	for button: ChoiceCard in menu.choices:
		if not button.visible:
			continue
		visible += 1
		# Upgrade readability patch: ChoiceCard text lives in its labels.
		var text: String = button.get_display_text()
		if text.is_empty() or text.contains("{") or text.contains("}") or text.contains("["):
			clean = false
			print("  card text: ", text)
		if not area.encloses(button.get_global_rect()):
			inside = false
	check(visible == 3, "%s: three cards" % label)
	check(clean, "%s: no empty card, placeholder or bracketed button text" % label)
	check(inside, "%s: every card lies inside the screen" % label)
	# The cards now sit in a bounded scroll column: measure the real panel.
	var panel: Control = menu.get_panel()
	var minimum := panel.get_combined_minimum_size()
	check(minimum.x <= LIMIT.x and minimum.y <= LIMIT.y, "%s: the panel fits 1280x720 logical (%s)" % [label, minimum])
	check(menu.prompt_bar != null and menu.prompt_bar.is_visible_in_tree(), "%s: the live prompt bar is shown" % label)
	if set_name == "a":
		var ward := LocText.render(arena.oasis.rewards.get_option(&"oasis_ward").lines)
		check(ward.contains(LocText.render(LocText.msg("Desert Hunter"))), "%s: the Ward card names the replaced blessing" % label)
	if set_name == "c":
		_check_mend_cards(arena, menu, state, label, locale)
		_check_wounded_hud(arena, state, label, locale)
	if locale != "en_XA":
		await capture(label)
	await _leave(arena)


func _check_mend_cards(arena: Node, menu: Control, state: RunState, label: String, locale: String) -> void:
	# Mend Wounds SET_C: everything below is read from the REAL offer the
	# OasisController drew (OasisRewardModel) and the REAL OasisRewardMenu
	# ChoiceCards it rendered; no text is mocked. Cards are found by option id.
	var rewards: OasisRewardModel = arena.oasis.rewards
	var offered := rewards.option_ids()
	check(offered.size() == 3 and offered.has(&"mend_wounds") and offered.has(&"drink") and offered.has(&"supplies"),
		"%s: the real offer holds Mend Wounds, Drink Deeply and Supplies (%s)" % [label, str(offered)])
	var mend_option := rewards.get_option(&"mend_wounds")
	var heal_amount := float(mend_option.get("heal", -1.0))
	check(is_equal_approx(heal_amount, 25.0) and is_equal_approx(heal_amount, rewards.rules.mend_hp)
		and bool(mend_option.get("enabled", false)),
		"%s: the frozen Mend heal is the shipped 25 HP and the card is enabled (%.1f)" % [label, heal_amount])
	var drink_option := rewards.get_option(&"drink")
	check(StringName(drink_option.get("mode", &"")) == OasisRewardModel.MODE_HEAL,
		"%s: Drink Deeply is in its infected (cleanse) mode" % label)
	var mend_card: ChoiceCard = null
	var drink_card: ChoiceCard = null
	for button: ChoiceCard in menu.choices:
		if not button.visible:
			continue
		var card_id := StringName(button.view.get("id", &""))
		if card_id == &"mend_wounds":
			mend_card = button
		elif card_id == &"drink":
			drink_card = button
	check(mend_card != null and not mend_card.disabled, "%s: the Mend Wounds ChoiceCard is shown and selectable" % label)
	check(drink_card != null, "%s: the Drink Deeply ChoiceCard is shown" % label)
	if mend_card == null or drink_card == null:
		return
	# The expected heal line from the LIVE fixture (current HP, current max HP,
	# the frozen 25), rendered in the current locale through the same catalog.
	var after_hp := minf(state.max_hp, state.hp + heal_amount)
	var heal_line := LocText.render(LocText.msg(MEND_HEAL_MSG, {"heal": HealthScale.display_amount(heal_amount),
		"before": HealthScale.display_amount(state.hp), "after": HealthScale.display_amount(after_hp),
		"max": HealthScale.display_amount(state.max_hp)}))
	var condition_line := LocText.render(LocText.msg(MEND_CONDITION_MSG))
	var mend_rows: Array[Label] = mend_card.get_row_labels()
	var mend_tones: Array[StringName] = mend_card.get_row_tones()
	check(mend_rows.size() == 2 and mend_rows[0].text == heal_line and mend_tones[0] == ChoiceCard.TONE_GOOD,
		"%s: the Mend card's benefit row is the real heal line (%s)" % [label, mend_card.get_display_text()])
	check(mend_rows.size() == 2 and mend_rows[1].text == condition_line and mend_tones[1] == ChoiceCard.TONE_CONDITION,
		"%s: the Mend card shows its uncured-infection condition row" % label)
	check(mend_card.title_label.text == LocText.render(LocText.msg("MEND WOUNDS")) and not mend_card.title_label.text.is_empty(),
		"%s: the Mend card title (%s)" % [label, mend_card.title_label.text])
	if locale == "en":
		check(heal_line == "+25 health now (60 -> 85 of 100)", "%s: English heal line reads 60 -> 85 of 100 (%s)" % [label, heal_line])
	else:
		check(heal_line != "+25 health now (60 -> 85 of 100)" and heal_line.contains("+25") and heal_line.contains("60")
			and heal_line.contains("85") and heal_line.contains("100"),
			"%s: the heal line is translated and keeps 25 / 60 -> 85 / 100 (%s)" % [label, heal_line])
	# Drink Deeply is visibly different: it cleanses and never shows the heal.
	var cleanse_line := LocText.render(LocText.msg("Cleanse the infection now"))
	var drink_text := drink_card.get_display_text()
	var drink_has_cleanse := false
	var drink_has_heal := false
	for row: Label in drink_card.get_row_labels():
		drink_has_cleanse = drink_has_cleanse or row.text == cleanse_line
		drink_has_heal = drink_has_heal or row.text == heal_line or row.text == condition_line
	check(drink_has_cleanse and not drink_has_heal and drink_text != mend_card.get_display_text(),
		"%s: Drink Deeply shows the cleanse and no Mend heal line (%s)" % [label, drink_text])


func _check_wounded_hud(arena: Node, state: RunState, label: String, locale: String) -> void:
	# Background HUD SET_C staging: the background HUD in the capture must match the
	# same wounded / infected RunState as the Mend card (60 -> 85 of 100). Read
	# from the REAL RunHud right before the capture; the expected health line is
	# rendered through the same catalog and amount formatter as the HUD.
	var hud: Control = arena.hud
	var expected := LocText.tr_format("Health: {hp} / {max}",
		{"hp": HealthScale.display_amount(state.hp), "max": HealthScale.display_amount(state.max_hp)})
	var shown: String = hud.get_health_text()
	check(is_equal_approx(state.hp, 60.0) and is_equal_approx(state.max_hp, 100.0) and shown == expected
		and (locale != "en" or shown == "Health: 60 / 100"),
		"%s: the real HUD health line is the localized 60 / 100 (%s)" % [label, shown])
	var infection: Label = hud.infection_label
	var infection_bar: ProgressBar = hud.infection_progress
	check(state.is_infected() and infection.is_visible_in_tree() and not infection.text.is_empty()
		and not infection.text.contains("{") and infection_bar.is_visible_in_tree(),
		"%s: the real HUD shows the infection of the same RunState (%s)" % [label, infection.text])


func _hud(locale: String, suffix: String) -> void:
	var arena: Node = await new_arena(pool_rules(SET_A))
	var rules: OasisRewardRules = arena.oasis.rewards.rules
	arena.oasis.apply_blessing(rules.get_blessing(&"oasis_ward"))
	arena.oasis.blessings.consume_ward_charge()
	check(bool(arena.resonance.grant_reward_buff()), "hud: Resonance granted through its reward entry")
	arena.run_state.immunity_remaining = 0.0
	arena.run_state.register_hit()
	arena.run_state.immunity_remaining = 1.5
	arena.refresh_hud()
	arena.hud.show_toast(LocText.msg("Mutation Shards worth {xp} XP wait at the oasis", {"xp": 1234}))
	await frames(6)
	var hud: Control = arena.hud
	var label := "hud-%s-%s" % [locale, suffix]
	var blessing: Label = hud.blessing_label
	var resonance: Label = hud.resonance_label
	check(blessing.visible and blessing.text.contains("2") and resonance.visible, "%s: blessing (charges) and Resonance lines shown" % label)
	var panel_rect := Rect2()
	var reserved: Array[Rect2] = hud.get_reserved_hud_rects()
	if not reserved.is_empty():
		panel_rect = reserved[0]
	var to_hud := hud.get_global_transform_with_canvas().affine_inverse()
	for line: Control in [blessing, resonance]:
		var rect: Rect2 = to_hud * line.get_global_rect()
		check(panel_rect.grow(1.0).encloses(rect), "%s: %s inside the side panel" % [label, line.name])
	var regions: Dictionary = hud.get_notification_regions()
	var toast_clear := true
	if regions.has("toast"):
		for rect: Rect2 in reserved:
			if (regions["toast"] as Rect2).intersects(rect):
				toast_clear = false
	check(regions.has("toast") and toast_clear, "%s: the toast stays clear of the side panel and hints" % label)
	await capture(label)
	await _leave(arena)


func _leave(arena: Node) -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(4)
	if is_instance_valid(arena):
		await frames(2)
