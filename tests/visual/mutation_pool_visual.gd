extends SceneTree

# ---------------------------------------------------------------------------
# MUTATION POOL VISUAL: the real mutation modal over REAL paused arenas
# (fixed seeds, all four persistence leases). Every scene also runs its
# assertions headless; PNG captures are only written with a rendering device.
#
#   first-<locale>-<size>    milestone 1 after a real healed infection: three
#                            seeded cards + Remain Human (focus on the last)
#   stacked-<locale>-<size>  milestone 2 of a run that owns Predatory Hunger:
#                            Plague Core (conditional healthy drawback, the
#                            current condition, infected/near/far scenarios),
#                            Infected Arm (stacked near/far previews), Crystal
#                            Veins (radius, Resonance exception, XP) and the
#                            later opt-out "No further mutation"
# Locales en, de, pl and the developer pseudo locale (en_XA); windows 640x480
# (small) and 1280x720 (normal). Checks per capture: the panel, header and
# footer on screen, the expected card count, every card line inside its card
# at full wrapped height, readable physical font size, no unresolved
# placeholder or bracketed button text, the decline card title, every card
# reachable by focus inside the bounded scroll area, and the frozen offer
# (token, IDs, present_count) unchanged by locale/resize/focus.
# Locale and resize robustness: first-show-de-1280x720 (first presentation directly
# in German), repeated 1280x720 <-> 640x480 resizes in DE/PL/en_XA with all
# four focus targets, and every scene's panel keeps the outer margin and is
# centred on the ACTUAL canvas (ChoiceModalLayout.panel_target_position).
#
#   <godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/mutation_pool_visual.gd [-- --out=<folder>]
# Prints "MUTATION POOL VISUAL captures=N checks=N failures=M".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const OUTPUT := "mutation_pool_visual"
const SIZES := [Vector2i(640, 480), Vector2i(1280, 720)]
const LOCALES := ["en", "de", "pl", "en_XA"]
const GUNSLINGER := 0
const REAPER := 1
const FLOW_MUTATION := 7
# Test bootstrap seam: never name the global MutationShardController class in
# this --script entry point (it would compile before the GameAudio autoload
# symbol exists). The documented key is asserted against the composed runtime
# controller's constant instead.
const OASIS_SOURCE_KEY := &"oasis_blessing"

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
	check(bool(gl.call("enable_pseudo_locale")), "the developer pseudo locale is available")
	gl.set_locale_now("en")
	await _first_scene()
	await _stacked_scene()
	set_window(Vector2i(1280, 720))
	gl.set_locale_now("en")
	gl.call("disable_pseudo_locale")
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
	print("MUTATION POOL VISUAL captures=%d checks=%d failures=%d" % [captures, checks, failures])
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


func new_arena(character: int) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 5151)
	change_scene_to_node(arena)
	await frames(4)
	paused = true
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	root.gui_release_focus()
	return arena


func oasis_source(arena: Node) -> StringName:
	var runtime: Variant = null
	if arena.shards != null and arena.shards.get_script() != null:
		var constants: Dictionary = (arena.shards.get_script() as Script).get_script_constant_map()
		for key: Variant in constants.keys():
			if String(key) == "OASIS_BONUS_SOURCE":
				runtime = constants[key]
	check(runtime is StringName and runtime == OASIS_SOURCE_KEY,
		"the literal Oasis bonus key matches the composed Shard controller's constant (%s)" % str(runtime))
	return OASIS_SOURCE_KEY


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


func assert_scene(menu: Control, label: String, expected_cards: int, decline_title: String) -> void:
	var layout: ChoiceModalLayout = menu.layout
	var canvas := Rect2(Vector2.ZERO, menu.get_viewport_rect().size).grow(1.0)
	check(canvas.encloses(menu.get_panel().get_global_rect()) and canvas.encloses(layout.header.get_global_rect())
		and canvas.encloses(layout.footer.get_global_rect()), "%s: panel, header and prompt footer on screen" % label)
	# Canvas-centred layout: the bounded panel keeps the outer margin and is
	# centred on the ACTUAL canvas (never on a stale, larger container box).
	var canvas_size: Vector2 = menu.get_viewport_rect().size
	var panel_rect: Rect2 = menu.get_panel().get_global_rect()
	var inner := Rect2(Vector2.ZERO, canvas_size).grow(1.0 - ChoiceModalLayout.OUTER_MARGIN)
	var centred := ChoiceModalLayout.panel_target_position(canvas_size, panel_rect.size)
	check(inner.encloses(panel_rect) and panel_rect.position.distance_to(centred) <= 1.0,
		"%s: panel centred with the outer margin (%s in %s)" % [label, panel_rect, canvas_size])
	var cards := visible_cards(menu)
	check(cards.size() == expected_cards, "%s: %d cards visible (%d)" % [label, expected_cards, cards.size()])
	var shrink := float(root.size.y) / maxf(menu.get_viewport_rect().size.y, 1.0)
	var lines_ok := true
	var readable := true
	var clean := true
	for card: ChoiceCard in cards:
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
	check(lines_ok, "%s: every card line is inside its card at full wrapped height" % label)
	check(readable, "%s: card text >= 9.5 physical px" % label)
	check(clean, "%s: no placeholder or bracketed button text" % label)
	var last: Dictionary = menu.card_views[menu.card_views.size() - 1]
	if not String(gl.current_locale).begins_with("en_XA"):
		check(String(last.get("title", "")) == LocText.translate(decline_title), "%s: the decline card reads %s" % [label, decline_title])
	var header := String(layout.heading.text) + String(layout.info_label.text)
	check(not header.contains("{") and not header.is_empty(), "%s: header resolved" % label)


func check_reachable(menu: Control, label: String) -> void:
	var ok := true
	for card: ChoiceCard in visible_cards(menu):
		card.grab_focus()
		await frames(3)
		if not menu.layout.scroll.get_global_rect().grow(1.0).encloses(card.get_global_rect()):
			ok = false
	check(ok, "%s: every card (also the decline card) scrolls fully into view when focused" % label)


func sweep(arena: Node, prefix: String, expected_cards: int, decline_title: String) -> void:
	var menu: Control = arena.mutation.menu
	var state: RunState = arena.run_state
	var token: int = state.mutations.offer_token()
	var ids: Array[StringName] = state.mutations.offer_ids()
	var presents: int = menu.present_count
	for size: Vector2i in SIZES:
		set_window(size)
		for locale: String in LOCALES:
			gl.set_locale_now(locale)
			menu.choices[expected_cards - 1].grab_focus()
			await frames(4)
			var label := "%s-%s-%dx%d" % [prefix, locale, size.x, size.y]
			assert_scene(menu, label, expected_cards, decline_title)
			await capture(label)
		await check_reachable(menu, "%s-%dx%d" % [prefix, size.x, size.y])
	# Repeated resizes both ways in the longest locales: the panel must come
	# back fully on screen every time (the original overflow appeared after
	# such re-renders), and all four cards stay reachable afterwards.
	for locale: String in ["de", "pl", "en_XA"]:
		gl.set_locale_now(locale)
		for size: Vector2i in [Vector2i(1280, 720), Vector2i(640, 480), Vector2i(1280, 720), Vector2i(640, 480), Vector2i(1280, 720)]:
			set_window(size)
			await frames(4)
			assert_scene(menu, "%s-resize-%s-%dx%d" % [prefix, locale, size.x, size.y], expected_cards, decline_title)
		await check_reachable(menu, "%s-resize-%s-1280x720" % [prefix, locale])
		assert_scene(menu, "%s-after-focus-%s-1280x720" % [prefix, locale], expected_cards, decline_title)
	await capture("%s-settled-en_XA-1280x720" % prefix)
	gl.set_locale_now("en")
	set_window(Vector2i(1280, 720))
	await frames(3)
	check(state.mutations.offer_token() == token and state.mutations.offer_ids() == ids and menu.present_count == presents
		and state.mutations.has_offer(), "%s: captures never rerolled, re-presented or chose anything" % prefix)
	for index in range(menu.card_views.size()):
		var view: Dictionary = menu.card_views[index]
		var parts := PackedStringArray()
		for row: Dictionary in view.get("rows", []):
			parts.append("%s[%s]" % [row.get("text", ""), row.get("tone", "")])
		print("info: %s card %d %s | %s" % [prefix, index, view.get("title", ""), " / ".join(parts)])


# ------------------------------------------------------------------ scenes --

func _first_scene() -> void:
	# First show directly in German at 1280x720 (the originally clipped case).
	set_window(Vector2i(1280, 720))
	gl.set_locale_now("de")
	var arena: Node = await new_arena(REAPER)
	var state: RunState = arena.run_state
	state.immunity_remaining = 0.0
	state.register_hit()
	state.immunity_remaining = 9999.0
	state.collect_cure()
	arena.notify_infection_cleared()
	await frames(4)
	check(int(arena.flow_state) == FLOW_MUTATION and arena.mutation.menu.visible, "first: the real modal opens after a healed episode")
	check(state.mutations.offer_ids().size() == 3, "first: three seeded cards")
	assert_scene(arena.mutation.menu, "first-show-de-1280x720", 4, "Remain Human")
	await capture("first-show-de-1280x720")
	gl.set_locale_now("en")
	await sweep(arena, "first", 4, "Remain Human")
	await leave()


func _stacked_scene() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var state: RunState = arena.run_state
	# A run that owns Predatory Hunger and reached milestone 2: the frozen
	# offer is restored through the validated snapshot path (fixed IDs so the
	# conditional/stacked rows are always shown).
	state.mutations.restore_snapshot({"version": 2, "owned": ["predatory_hunger"], "resolved": {"0": "predatory_hunger"},
		"last_healed_episode": 3, "offer_serial": 2, "offer_seed": 5151,
		"pending": {"token": 2, "milestone": 1, "ids": ["plague_core", "infected_arm", "crystal_veins"]}})
	arena.shards.set_xp_bonus_source(oasis_source(arena), 25)
	check(bool(arena._try_open_mutation()), "stacked: the pending offer opens the real modal")
	await frames(4)
	check(int(arena.flow_state) == FLOW_MUTATION and arena.mutation.menu.visible, "stacked: modal visible")
	var plague: Dictionary = arena.mutation.menu.card_views[0]
	var plague_text := ""
	for row: Dictionary in plague.get("rows", []):
		plague_text += String(row.get("text", "")) + "\n"
	check(plague_text.contains("While healthy: -10% attack rate") and plague_text.contains("Now: healthy")
		and plague_text.contains("while infected, within 3m"), "stacked: conditional drawback, condition and labelled scenarios")
	await sweep(arena, "stacked", 4, "No further mutation")
	await leave()
