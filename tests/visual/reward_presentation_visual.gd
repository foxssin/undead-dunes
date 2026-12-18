extends SceneTree

# ---------------------------------------------------------------------------
# REWARD PRESENTATION VISUAL: captures of the ACTUAL reveal in the real Arena
# (the frozen gameplay behind, darkened) and layout checks that also run
# headless (captures need a rendering device; headless prints captures=0).
#
#   chest     a real reserved chest (level + Cure, 2/2; the legacy second-slot
#             flag is dropped with shared progression, so no slot card) opened
#             through the production path: mid-reveal (the light burst) and
#             the ready state in EN/DE/PL at 1280x720 and 640x480, every art
#             slot EMPTY (reserved frames only); then an in-memory test
#             Texture2D table (never saved, never the shared resource) shows
#             assigned art in the SAME frames with identical geometry, and the
#             default table restores the empty state
#   necropolis  WORLD UNLOCKED / NECROPOLIS (IN DEVELOPMENT, the reason, the
#             bundled achievement strip with its achieved art) in EN/DE/PL at
#             both sizes, switching language and window size LIVE on the same
#             notice (no re-present)
#   ultimate  ULTIMATE UNLOCKED in EN/DE/PL at both sizes
#   scroll    a bounded 12-card stress bundle on a standalone view at 640x480
#             and 1280x720: the card area scrolls (controller Down scrolls
#             it), header and Continue stay on screen. The bundle is an
#             EXPLICIT standalone presentation outcome (never granted by any
#             run): its currency fields (coins/points) replace the retired
#             slot flag, so it shows the currency card and never a slot card
# Every state checks: the panel inside the LOGICAL visible rect, every visible
# label fully shown (no clipped line) inside the panel, every card inside the
# panel (or the scroll area), the Continue button inside with untrimmed text,
# the reserved square hero slot, the readable text scale.
#
# Captures (tests/output/reward_presentation_visual/ or -- --out=<folder>):
#   chest-mid-en-1280x720, chest-ready-<en|de|pl>-<1280x720|640x480> (6),
#   chest-assigned-en-1280x720, necropolis-<loc>-<size> (6),
#   ultimate-<loc>-<size> (6), scroll-many-en-640x480 = 21 captures
#
# Run (rendering device required for PNGs):
#   <godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/reward_presentation_visual.gd [-- --out=<folder>]
# Headless (checks only):
#   <godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/visual/reward_presentation_visual.gd
# Prints "CAPTURE <name> ..." lines and "REWARD PRESENTATION VISUAL captures=N
# checks=N failures=M sections=K/K"; exits 1 on any failure or incomplete
# section (captures=0 is expected headless).
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const Fixture := preload("res://tests/support/reward_reveal_fixture.gd")
const Notices := preload("res://scripts/rewards/reward_notice_model.gd")
const UnreadyWorld := preload("res://tests/support/unready_world_fixture.gd")
const Model := preload("res://scripts/rewards/reward_presentation_model.gd")
const Queue := preload("res://scripts/rewards/reward_presentation_queue.gd")
const OUTPUT := "reward_presentation_visual"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_MUTATION := 7
const FLOW_REVEAL := 11
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(640, 480)]
const LOCALES: Array[String] = ["en", "de", "pl"]
const SECTION_MINIMUMS := {"chest": 110, "necropolis": 90, "ultimate": 80, "scroll": 30}

var checks := 0
var failures := 0
var captures := 0
var section := ""
var section_counts := {}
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


func begin(name_value: String) -> void:
	section = name_value
	section_counts[name_value] = int(section_counts.get(name_value, 0))
	print("SECTION ", name_value)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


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
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease({"store": MemoryProfileStore.new(ProfileOwner.local_owner()), "notifications": true})
	gl.set_locale_now("en")
	set_window(SIZES[0])
	var arena: Node = await new_arena()
	await _test_chest(arena)
	await _test_notice(arena, "necropolis", _world_notice())
	await _test_notice(arena, "ultimate", _ultimate_notice(&"crossfire"))
	await _test_scroll()
	set_window(SIZES[0])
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
	section = "teardown"
	check(_file_stamps() == stamps, "the real input/locale/audio/progress files are byte-identical (SHA-256)")
	var complete := 0
	for name_value: String in SECTION_MINIMUMS:
		var count := int(section_counts.get(name_value, 0))
		print("SECTION %s checks=%d" % [name_value, count])
		if count < int(SECTION_MINIMUMS[name_value]):
			failures += 1
			print("FAIL: SECTION INCOMPLETE %s (%d < %d)" % [name_value, count, int(SECTION_MINIMUMS[name_value])])
		else:
			complete += 1
	print("REWARD PRESENTATION VISUAL captures=%d checks=%d failures=%d sections=%d/%d" % [captures, checks, failures, complete,
		SECTION_MINIMUMS.size()])
	quit(0 if failures == 0 and complete == SECTION_MINIMUMS.size() else 1)


# ---------------------------------------------------------------- helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		result[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"
	return result


func set_window(value: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(value)
	root.size = value


func capture(file_name: String, view: Object) -> void:
	await frames(4)
	print("CAPTURE %s logical=%s scale=%.2f hero=%d cards=%d" % [file_name, str((view as Control).get_viewport_rect().size),
		float(view.get("text_scale")), int(float((view.get("hero") as Object).get("side"))),
		(view.call("visible_cards") as Array).size()])
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(Paths.output_file(OUTPUT, file_name + ".png"))
	captures += 1


func new_arena() -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	session.selected_map_id = &"desert_dunes"
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed", "mutation_seed"]:
		arena.set(property, 5151)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 1.0e6
	root.gui_release_focus()
	return arena


func resolve_modals(arena: Node) -> void:
	for attempt in range(40):
		var state := int(arena.flow_state)
		if state == FLOW_PLAYING:
			return
		if state == FLOW_REVEAL:
			Fixture.settle(arena)
		elif state == FLOW_UPGRADE and not (arena.level_ups.current_offer as Array).is_empty():
			arena.level_ups.choose(arena.level_ups.current_offer[0])
		elif state == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
		await frames(2)


func _world_notice() -> Dictionary:
	# The IN DEVELOPMENT layout uses an UNREADY fixture copy of the Necropolis.
	var built: Dictionary = Notices.build({"achievements": [&"hunter_becomes_hunted"], "unlocks": [&"starting_map.necropolis"]},
		[], UnreadyWorld.catalog_with_unready(gp.get_catalog()))
	return (built.notices as Array)[0]


func _ultimate_notice(id: StringName) -> Dictionary:
	return (Notices.build({}, [id], gp.get_catalog()).notices as Array)[0]


func _test_texture(width: int, height: int, color: Color) -> Texture2D:
	var image := Image.create(width, height, false, Image.FORMAT_RGBA8)
	image.fill(color)
	for x in range(width):
		image.set_pixel(x, 0, Color.WHITE)
	return ImageTexture.create_from_image(image)


func _label_ok(label: Label, panel_rect: Rect2) -> bool:
	if not label.is_visible_in_tree() or label.text.is_empty():
		return true
	return label.get_visible_line_count() >= label.get_line_count() and panel_rect.grow(1.0).encloses(label.get_global_rect())


func check_layout(view: Object, tag: String) -> void:
	# The shared per-state layout contract (see header).
	var control := view as Control
	var logical := control.get_viewport_rect().size
	var panel: Control = view.get("panel")
	var panel_rect := panel.get_global_rect()
	var scale := float(view.get("text_scale"))
	check(Rect2(Vector2.ZERO, logical).grow(0.5).encloses(panel_rect), "%s: the panel lies inside the logical canvas %s" % [tag, str(logical)])
	for node_name in ["eyebrow", "title", "subtitle", "notes", "hint", "related_label", "badge"]:
		check(_label_ok(view.get(node_name) as Label, panel_rect), "%s: %s fully shown inside the panel" % [tag, node_name])
	var title: Label = view.get("title")
	check(title.get_theme_font_size("font_size") >= roundi(38.0 * scale) - 1, "%s: the title is large and readable" % tag)
	var scroll: ScrollContainer = view.get("scroll")
	var scrolling := bool(view.call("is_scrolling"))
	var cards_ok := true
	for card: Variant in view.call("visible_cards"):
		var card_control := card as Control
		if not scrolling:
			cards_ok = cards_ok and panel_rect.grow(1.0).encloses(card_control.get_global_rect())
		var title_label: Label = card_control.get("title_label")
		cards_ok = cards_ok and title_label.get_visible_line_count() >= title_label.get_line_count()
		for child in (card_control.get("lines_box") as Node).get_children():
			var line := child as Label
			if line.visible:
				cards_ok = cards_ok and line.get_visible_line_count() >= line.get_line_count()
	check(cards_ok, "%s: every card and line fully shown (%s)" % [tag, "scrolling" if scrolling else "static"])
	if scrolling:
		check(panel_rect.grow(1.0).encloses(scroll.get_global_rect()), "%s: the scroll area stays inside the panel" % tag)
	var button: Button = view.get("continue_button")
	check(button.is_visible_in_tree() and panel_rect.grow(1.0).encloses(button.get_global_rect())
		and button.size.x + 0.5 >= button.get_combined_minimum_size().x, "%s: one untrimmed Continue inside the panel" % tag)
	var hero: Control = view.get("hero")
	check(is_equal_approx(hero.custom_minimum_size.x, hero.custom_minimum_size.y)
		and float(hero.get("side")) >= 96.0 * scale - 1.0, "%s: the reserved square hero slot (>= its minimum)" % tag)
	if logical.y > 900.0:
		check(scale > 1.2, "%s: the small 4:3 window gets the larger text scale (%.2f)" % [tag, scale])
	else:
		check(is_equal_approx(scale, 1.0), "%s: 1280x720 uses scale 1.0" % tag)


# ------------------------------------------------------------------ chest --

func _test_chest(arena: Node) -> void:
	begin("chest")
	var reveal: Object = arena.reward_reveal
	var view: Object = reveal.get("view")
	var chests: Node = arena.reward_chests
	# CHANGED CONTRACT (shared progression, docs/ARCHITECTURE.md "Shared progression"): no chest grants
	# a run Cure slot any more (a legacy flag is dropped). The 2/2 storage
	# card is kept through an explicit 2-slot fixture on THIS run's private
	# sanitized rules copy (as the shared Cure Pouch would give); the summary
	# now holds the two actual benefit cards: level and Cure.
	arena.run_state.rules.cure_capacity = 2
	arena.run_state.cures = 1
	var point: Vector3 = arena.player.global_position + Vector3(1.6, 0.0, 0.0)
	var id: int = chests.model.reserve("visual:chest", &"cistern_trial", arena.get_area_id(), point,
		{"levels": 1, "cures": 1, "cure_slot": true, "cure_source": &"boss"})
	if id > 0 and chests.model.mark_placed(id, point):
		chests._build_node(id, point)
	await frames(2)
	root.gui_release_focus()
	check(chests.try_open() and int(arena.flow_state) == FLOW_REVEAL, "the real chest opened into REVEAL")
	await frames(3)
	check(bool(view.visible) and paused, "the reveal is shown over the frozen, darkened run")
	# Mid-reveal: the light burst (modal-owned time set by the fixture).
	reveal.set("elapsed", Model.CHEST_BUILDUP_SECONDS + 0.07)
	view.call("apply_time", Model.CHEST_BUILDUP_SECONDS + 0.07)
	var hero: Object = view.get("hero")
	check(float(hero.get("light")) > 0.8 and int(hero.call("mote_count")) == RewardArtSlot.MAX_MOTES, "the light burst and bounded motes")
	check(not bool(hero.call("has_artwork")), "the hero slot is EMPTY: no generated chest art")
	await capture("chest-mid-en-1280x720", view)
	check(reveal.call("skip_reveal"), "skip to the ready state")
	var presents: int = view.present_count
	var empty_side := float(hero.get("side"))
	for locale in LOCALES:
		gl.set_locale_now(locale)
		for size in SIZES:
			set_window(size)
			await frames(4)
			var tag := "chest %s %dx%d" % [locale, size.x, size.y]
			check_layout(view, tag)
			var text: String = view.call("rendered_text")
			var expected := {"en": "Cure stored (2/2)", "de": "Heilmittel eingesteckt (2/2)", "pl": "Lek schowany (2/2)"}
			check(text.contains(String(expected[locale])), "%s: the actual Cure result in the language" % tag)
			check((view.call("visible_cards") as Array).size() == 2 and not text.contains("Second Cure slot"),
				"%s: two actual benefit cards (no slot card)" % tag)
			var empty_slots := true
			for card: Variant in view.call("visible_cards"):
				empty_slots = empty_slots and not bool(((card as Object).get("icon_slot") as Object).call("has_artwork"))
			check(empty_slots, "%s: every card icon slot is empty (placeholder frames)" % tag)
			await capture("chest-ready-%s-%dx%d" % [locale, size.x, size.y], view)
	check(int(view.present_count) == presents, "language and window changes never re-presented the summary")
	# Assigned art in the SAME slots (an in-memory table; shared data untouched).
	gl.set_locale_now("en")
	set_window(SIZES[0])
	await frames(4)
	var side_before := float(hero.get("side"))
	var table := RewardArtwork.new()
	var hero_texture := _test_texture(48, 32, Color(0.3, 0.5, 0.7))
	var card_texture := _test_texture(16, 16, Color(0.7, 0.4, 0.2))
	table.by_id = {&"chest.reward": hero_texture, &"card.level": card_texture, &"card.cure_stored": card_texture}
	view.call("set_artwork", table)
	await frames(4)
	check(hero.call("get_texture") == hero_texture, "the assigned hero texture is shown")
	var art: TextureRect = hero.get("art")
	check(art.stretch_mode == TextureRect.STRETCH_KEEP_ASPECT_CENTERED and art.expand_mode == TextureRect.EXPAND_IGNORE_SIZE
		and art.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST, "keep-aspect, ignore-size, nearest filtering")
	check(is_equal_approx(float(hero.get("side")), side_before), "identical slot geometry with and without art")
	var assigned := 0
	for card: Variant in view.call("visible_cards"):
		if ((card as Object).get("icon_slot") as Object).call("get_texture") == card_texture:
			assigned += 1
	check(assigned == 2, "the assigned card textures are shown by stable id")
	check(RewardArtwork.load_default().by_id.is_empty(), "the shared table is untouched")
	check_layout(view, "chest assigned")
	await capture("chest-assigned-en-1280x720", view)
	view.call("set_artwork", null)
	await frames(2)
	check(hero.call("get_texture") == null and is_equal_approx(float(hero.get("side")), empty_side), "the default table restores the empty slots")
	check(int(view.present_count) == presents, "art swaps never re-presented")
	reveal.call("resolve_current")
	await resolve_modals(arena)
	check(int(arena.flow_state) == FLOW_PLAYING, "back to PLAYING")


# ----------------------------------------------------------------- notice --

func _test_notice(arena: Node, kind: String, notice: Dictionary) -> void:
	begin(kind)
	var reveal: Object = arena.reward_reveal
	var view: Object = reveal.get("view")
	gl.set_locale_now("en")
	set_window(SIZES[0])
	await frames(2)
	paused = true
	check(bool(reveal.call("offer_notice", notice)), "%s notice accepted" % kind)
	arena.advance_frame(0.016)
	await frames(3)
	check(int(arena.flow_state) == FLOW_REVEAL and bool(view.visible), "%s reveal shown" % kind)
	check(reveal.call("skip_reveal"), "ready state")
	var presents: int = view.present_count
	var expected_title := {"necropolis": {"en": "NECROPOLIS", "de": "NEKROPOLE", "pl": "NEKROPOLIA"},
		"ultimate": {"en": "CROSSFIRE", "de": "", "pl": ""}}
	for locale in LOCALES:
		gl.set_locale_now(locale)
		for size in SIZES:
			set_window(size)
			await frames(4)
			var tag := "%s %s %dx%d" % [kind, locale, size.x, size.y]
			check_layout(view, tag)
			var text: String = view.call("rendered_text")
			var title := String((expected_title[kind] as Dictionary).get(locale, ""))
			if not title.is_empty():
				check(text.contains(title), "%s: the content name %s" % [tag, title])
			if kind == "necropolis":
				check((view.get("badge_row") as Control).visible and (view.get("related_row") as Control).visible,
					"%s: IN DEVELOPMENT badge and the related achievement strip" % tag)
				check(bool((view.get("related_icon") as Object).call("has_artwork")), "%s: the strip shows the achieved art" % tag)
			else:
				check(not (view.get("badge_row") as Control).visible and not (view.get("related_row") as Control).visible,
					"%s: no badge, no strip" % tag)
			check((view.call("visible_cards") as Array).is_empty() and not bool((view.get("hero") as Object).call("has_artwork")),
				"%s: no reward cards, empty hero slot" % tag)
			await capture("%s-%s-%dx%d" % [kind, locale, size.x, size.y], view)
	check(int(view.present_count) == presents, "%s: live language/window changes never re-presented" % kind)
	gl.set_locale_now("en")
	set_window(SIZES[0])
	await frames(2)
	reveal.call("resolve_current")
	await resolve_modals(arena)
	check(int(arena.flow_state) == FLOW_PLAYING, "%s: back to PLAYING" % kind)
	paused = false


# ----------------------------------------------------------------- scroll --

func _test_scroll() -> void:
	begin("scroll")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	var host := Control.new()
	host.name = "ScrollHost"
	root.add_child(host)
	# Loaded at runtime: the view script names autoloads (see tests/README).
	var view: Control = (load("res://scripts/ui/rewards/reward_reveal_view.gd") as GDScript).new()
	host.add_child(view)
	var cards: Array[Dictionary] = []
	var swift: BlessingDefinition = load("res://data/blessings/swift_sands.tres")
	# CHANGED CONTRACT (shared progression): the retired slot flag built no card any
	# more; this EXPLICIT standalone presentation stress outcome (never a run
	# grant) carries the supported currency fields instead, so the bundle
	# again holds 12 cards (level, healed, stored, full, currency, blessing).
	var outcome := {"coins": 100, "points": 2, "levels": 3, "xp": 120,
		"cure_details": [{"result": &"healed", "cures": 0, "capacity": 2},
		{"result": &"stored", "cures": 1, "capacity": 2}, {"result": &"full", "cures": 2, "capacity": 2}],
		"blessing_definition": swift, "blessing_result": &"replaced", "blessing_replaced": "Sun's Fury", "remaining": true,
		"source": &"scheduled_boss"}
	cards = Model.chest_cards(outcome)
	check(cards.size() == 6, "the stress outcome yields six actual benefit cards (%d)" % cards.size())
	var currency_cards := 0
	var slot_cards := 0
	for card: Dictionary in cards:
		var art_key := StringName(card.get("art_key", &""))
		if art_key == Model.ART_CARD_CURE_SLOT:
			slot_cards += 1
		if art_key == Model.ART_CARD_CURRENCY:
			currency_cards += 1
			var title: Variant = card.get("title")
			var lines: Array = card.get("lines", [])
			# Descriptors carry stable keys; their English text comes from en.po.
			check(LocText.is_descriptor(title) and String((title as Dictionary)[LocText.KEY_MSG]) == "shared.cistern_spoils"
				and LocText.source("shared.cistern_spoils") == "Cistern Spoils",
				"the currency card title is the production source descriptor")
			var line: Variant = lines[0] if lines.size() == 1 else null
			check(LocText.is_descriptor(line)
				and String((line as Dictionary)[LocText.KEY_MSG]) == "shared.plus_coins_coins_points_skill"
				and LocText.source("shared.plus_coins_coins_points_skill") == "+{coins} Coins, +{points} Skill Points"
				and int(((line as Dictionary)[LocText.KEY_PARAMS] as Dictionary).get("coins", -1)) == 100
				and int(((line as Dictionary)[LocText.KEY_PARAMS] as Dictionary).get("points", -1)) == 2,
				"the currency card line carries the outcome's coins 100 / points 2")
			check(StringName(card.get("tone", &"")) == Model.TONE_GOOD, "the currency card uses the good tone")
	check(currency_cards == 1, "exactly one currency card (stable art id %s)" % String(Model.ART_CARD_CURRENCY))
	check(slot_cards == 0, "no retired slot card (%s) exists" % String(Model.ART_CARD_CURE_SLOT))
	for index in range(5):
		cards.append_array(Model.chest_cards({"levels": 1, "xp": 7 + index}))
	cards.append_array(Model.chest_cards({"cure_details": [{"result": &"stored", "cures": 2, "capacity": 2}]}))
	check(cards.size() == 12, "a bounded 12-card stress bundle (%d; one real payout holds at most 4)" % cards.size())
	var bundle_slots := 0
	for card: Dictionary in cards:
		if StringName(card.get("art_key", &"")) == Model.ART_CARD_CURE_SLOT:
			bundle_slots += 1
	check(bundle_slots == 0, "the whole stress bundle holds no slot card")
	var model := Model.chest_view({"kind": Queue.KIND_CHEST, "outcome": outcome}, Model.NEXT_UPGRADE)
	model["cards"] = cards
	for size in SIZES:
		set_window(size)
		await frames(2)
		view.call("present", model)
		view.call("finish_reveal")
		view.call("apply_time", 2.0)
		await frames(5)
		var tag := "scroll %dx%d" % [size.x, size.y]
		check_layout(view, tag)
		check((view.call("visible_cards") as Array).size() == 12, "%s: all twelve cards exist" % tag)
		var rendered: String = view.call("rendered_text")
		check(rendered.contains("Cistern Spoils") and not rendered.contains("Second Cure slot"),
			"%s: the currency card is rendered, no slot card" % tag)
		check(bool(view.call("is_scrolling")), "%s: the bounded card area scrolls instead of overflowing" % tag)
		if bool(view.call("is_scrolling")):
			var scroll: ScrollContainer = view.get("scroll")
			var before := scroll.scroll_vertical
			var down := InputEventAction.new()
			down.action = &"ui_down"
			down.pressed = true
			Input.parse_input_event(down)
			await frames(2)
			var release := InputEventAction.new()
			release.action = &"ui_down"
			release.pressed = false
			Input.parse_input_event(release)
			await frames(2)
			check(scroll.scroll_vertical > before, "%s: controller Down scrolls the cards" % tag)
		check(root.gui_get_focus_owner() == view.get("continue_button"), "%s: the focus stays on Continue" % tag)
		if size == Vector2i(640, 480):
			await capture("scroll-many-en-640x480", view)
	view.call("close")
	host.queue_free()
	await frames(2)
	set_window(SIZES[0])
