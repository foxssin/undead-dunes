extends SceneTree

# ---------------------------------------------------------------------------
# LEVEL-UP REROLLS VISUAL: a bounded rendered fixture of the level-up modal's
# footer RerollButton over REAL paused arenas (fixed seeds, all four
# persistence leases). Every scene also runs its assertions headless; PNG
# captures are only written with a rendering device.
#
#   enabled-<locale>-<size>            "Reroll (3)" enabled and FOCUSED (gold
#                                      outline), the three Reaper cards
#   enabled-<locale>-1280x720-<family> the same with PlayStation / Xbox
#                                      footer glyphs (controller mode)
#   exhausted-<locale>-<size>          after three real rerolls: "Reroll (0)"
#                                      disabled, the reason line, a focused card
#   noalt-<locale>-<size>              MAX LEVEL (Dune Mastery alone): disabled,
#                                      budget untouched, the reason line
#   pseudo-enabled/-exhausted-640x480  the long developer pseudo locale (en_XA)
# Locales en, de, pl; windows 640x480, 1280x720, 1920x1080. Checks per scene:
# panel, header, footer and the button on screen; the button inside the
# footer, not overlapping either prompt bar, at least its minimum size (text
# not clipped); the localized "Reroll (n)" text without placeholders or
# bracketed button names; enabled <=> focusable; exactly ONE focus target
# (the button or one selected card); the reason line for a disabled button;
# empty artwork frames; live glyphs; captures never change the offer,
# version, budget or RNG.
#
#   <godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/level_up_rerolls_visual.gd [-- --out=<folder>]
# Prints "LEVEL-UP REROLLS VISUAL captures=N checks=N failures=M".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const SharedFixture := preload("res://tests/support/shared_progression_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const OUTPUT := "level_up_rerolls_visual"
const SIZES := [Vector2i(640, 480), Vector2i(1280, 720), Vector2i(1920, 1080)]
const LOCALES := ["en", "de", "pl"]
const PAD := 4
const GUNSLINGER := 0
const REAPER := 1
const LABELS := {"en": "Reroll (%d)", "de": "Neu würfeln (%d)", "pl": "Losuj ponownie (%d)"}
const EXHAUSTED := {"en": "No free rerolls left this run.", "de": "Keine freien Neuwürfe mehr in diesem Lauf.",
	"pl": "W tym podejściu nie ma już darmowych ponownych losowań."}
const NO_ALTERNATIVE := {"en": "Reroll unavailable: no other upgrade can be offered.",
	"de": "Neu würfeln nicht möglich: Keine andere Verbesserung kann angeboten werden.",
	"pl": "Ponowne losowanie niedostępne: nie można zaproponować innego ulepszenia."}
const FIVE: Array[StringName] = [&"quickdraw", &"heavy_rounds", &"deadeye", &"split_shot", &"piercing_rounds"]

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
	# CHANGED CONTRACT (shared progression, docs/ARCHITECTURE.md "Shared progression"): rerolls are
	# the shared node; these captures keep the owned-reroll states through an
	# explicit fixture (the locked state is captured by
	# tests/visual/shared_progression_visual.gd).
	check(SharedFixture.own_legacy_rerolls(gp), "fixture: the leased profile owns the shared reroll node")
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	await _enabled_and_exhausted_scenes()
	await _no_alternative_scene()
	set_window(Vector2i(1280, 720))
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	if bool(gl.pseudo_enabled):
		gl.disable_pseudo_locale()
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
	print("LEVEL-UP REROLLS VISUAL captures=%d checks=%d failures=%d" % [captures, checks, failures])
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
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 4343)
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


func open_level_up(arena: Node, offer: Array[StringName]) -> bool:
	if not offer.is_empty():
		arena.level_ups.current_offer = offer.duplicate()
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(4)
	return int(arena.flow_state) == 2 and bool(arena.upgrade_menu.visible)


func facts(arena: Node) -> Dictionary:
	var lu: Node = arena.level_ups
	return {"offer": lu.current_offer.duplicate(), "version": lu.offer_version, "left": lu.rerolls_left,
		"reroll_rng": lu.reroll_rng.state, "offer_rng": lu.rng.state, "ranks": arena.player.upgrades.ranks.duplicate(),
		"pending": arena.run_state.pending_level_ups}


func assert_scene(menu: Control, label: String, remaining: int, enabled: bool, button_focused: bool, reason: String) -> void:
	var layout: ChoiceModalLayout = menu.layout
	var button: Button = menu.reroll_button
	var canvas := Rect2(Vector2.ZERO, menu.get_viewport_rect().size).grow(1.0)
	var footer := layout.footer.get_global_rect().grow(1.0)
	var rect := button.get_global_rect()
	check(canvas.encloses(menu.get_panel().get_global_rect()) and canvas.encloses(layout.header.get_global_rect())
		and canvas.encloses(layout.footer.get_global_rect()), "%s: panel, header and footer on screen" % label)
	check(button.is_visible_in_tree() and layout.reroll_slot.visible and canvas.encloses(rect) and footer.encloses(rect),
		"%s: the reroll button is inside the footer and on screen (%s)" % [label, rect])
	var minimum := button.get_combined_minimum_size()
	check(rect.size.x + 0.5 >= minimum.x and rect.size.y + 0.5 >= minimum.y, "%s: the button keeps its full text size" % label)
	var left := layout.prompt_bar.get_global_rect()
	var right := layout.confirm_bar.get_global_rect()
	check(not rect.grow(-1.0).intersects(left) and not rect.grow(-1.0).intersects(right),
		"%s: the button overlaps neither prompt bar" % label)
	var locale := String(gl.current_locale)
	if LABELS.has(locale):
		check(button.text == String(LABELS[locale]) % remaining, "%s: '%s' (%s)" % [label, String(LABELS[locale]) % remaining, button.text])
	else:
		check(button.text.contains(str(remaining)), "%s: the long text keeps the count (%s)" % [label, button.text])
	for text in [button.text, button.tooltip_text, layout.info_label.text]:
		check(not String(text).contains("{") and not String(text).contains("[Cross]") and not String(text).contains("[A]")
			and not String(text).contains("[Enter]"), "%s: no placeholder or bracketed button name" % label)
	check(button.disabled != enabled and (button.focus_mode == Control.FOCUS_ALL) == enabled,
		"%s: %s and %s" % [label, "enabled" if enabled else "disabled", "focusable" if enabled else "unfocusable"])
	var selected := 0
	for card: Variant in menu.choices:
		var choice := card as ChoiceCard
		if choice != null and choice.visible and choice.is_selected_card():
			selected += 1
		if choice != null and choice.visible and choice.get_artwork() != null:
			check(false, "%s: artwork frames stay empty" % label)
	if button_focused:
		check(button.has_focus() and selected == 0, "%s: the button is the one focus target" % label)
	else:
		check(not button.has_focus() and selected == 1, "%s: exactly one selected card, the button not focused" % label)
	if reason.is_empty():
		check(layout.info_label.text.is_empty() or not layout.info_label.text.contains("Reroll unavailable"),
			"%s: no disabled reason while enabled" % label)
	else:
		check(layout.info_label.visible and layout.info_label.text.contains(reason)
			and canvas.encloses(layout.info_label.get_global_rect()), "%s: the reason line is shown (%s)" % [label, reason])
	var glyphs: Array = layout.prompt_bar.get_glyphs()
	glyphs.append_array(layout.confirm_bar.get_glyphs())
	var glyphs_ok := glyphs.size() >= 2
	for glyph: PromptGlyph in glyphs:
		if glyph.prompt.is_empty() or not glyph.is_visible_in_tree():
			glyphs_ok = false
	check(glyphs_ok, "%s: live navigate/confirm glyphs drawn" % label)


func sweep(arena: Node, menu: Control, prefix: String, remaining: int, enabled: bool, reasons: Dictionary,
		families: bool) -> void:
	var baseline := facts(arena)
	gi._on_keyboard_mouse_activity()
	for size: Vector2i in SIZES:
		set_window(size)
		for locale: String in LOCALES:
			gl.set_locale_now(locale)
			_focus(menu, enabled)
			await frames(4)
			var label := "%s-%s-%dx%d" % [prefix, locale, size.x, size.y]
			assert_scene(menu, label, remaining, enabled, enabled, String(reasons.get(locale, "")))
			await capture(label)
	if families:
		set_window(Vector2i(1280, 720))
		gi._on_pad_activity(PAD)
		for family: StringName in [&"playstation", &"xbox"]:
			gi.set_prompt_family(family)
			for locale: String in LOCALES:
				gl.set_locale_now(locale)
				_focus(menu, enabled)
				await frames(4)
				var label := "%s-%s-1280x720-%s" % [prefix, locale, family]
				assert_scene(menu, label, remaining, enabled, enabled, String(reasons.get(locale, "")))
				var confirm: PromptGlyph = menu.layout.confirm_bar.get_glyphs()[0]
				if family == &"playstation":
					check(confirm.get_symbol() == "cross", "%s: the Cross glyph confirms" % label)
				else:
					check(confirm.get_label_text() == "A", "%s: A confirms" % label)
				await capture(label)
		gi.set_prompt_family(&"auto")
		gi._on_keyboard_mouse_activity()
	# Long pseudo text at the smallest window.
	if gl.enable_pseudo_locale():
		set_window(Vector2i(640, 480))
		gl.set_locale_now("en_XA")
		_focus(menu, enabled)
		await frames(4)
		var pseudo_reason := ""
		if not String(reasons.get("en", "")).is_empty():
			pseudo_reason = LocText.translate(String(reasons.get("en", "")))
		assert_scene(menu, "pseudo-%s-640x480" % prefix, remaining, enabled, enabled, pseudo_reason)
		await capture("pseudo-%s-640x480" % prefix)
		gl.set_locale_now("en")
	set_window(Vector2i(1280, 720))
	gl.set_locale_now("en")
	await frames(3)
	check(facts(arena) == baseline, "%s: captures never rerolled, chose or spent anything" % prefix)


func _focus(menu: Control, button: bool) -> void:
	if button:
		(menu.reroll_button as Button).grab_focus()
	else:
		(menu.choices[0] as Control).grab_focus()


# ------------------------------------------------------------------ scenes --

func _enabled_and_exhausted_scenes() -> void:
	var arena: Node = await new_arena(REAPER)
	var offer: Array[StringName] = [&"heavy_slash", &"long_reach", &"sharpened_edge"]
	check(await open_level_up(arena, offer), "enabled: the real modal opens")
	var menu: Control = arena.upgrade_menu
	await sweep(arena, menu, "enabled", 3, true, {}, true)
	# Three REAL controller rerolls (the menu path is covered by the
	# regression suite), then the exhausted look.
	var lu: Node = arena.level_ups
	for step in range(3):
		check(bool(lu.reroll(int(lu.offer_version))), "exhausted: reroll %d committed" % (step + 1))
	await frames(3)
	check(int(lu.rerolls_left) == 0, "exhausted: the budget is spent")
	await sweep(arena, menu, "exhausted", 0, false, EXHAUSTED, false)
	await leave()


func _no_alternative_scene() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var upgrades: UpgradeState = arena.player.upgrades
	for id in FIVE:
		upgrades.ranks[id] = upgrades.get_definition(id).max_rank
		upgrades.history.append(id)
	upgrades.refresh_stats()
	var none: Array[StringName] = []
	check(await open_level_up(arena, none), "noalt: the MAX LEVEL modal opens")
	var menu: Control = arena.upgrade_menu
	check(arena.level_ups.current_offer.size() == 1 and int(arena.level_ups.rerolls_left) == 3, "noalt: Dune Mastery alone, budget 3")
	await sweep(arena, menu, "noalt", 3, false, NO_ALTERNATIVE, false)
	await leave()
