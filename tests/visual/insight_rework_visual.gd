extends SceneTree

# ---------------------------------------------------------------------------
# INSIGHT REWORK VISUAL: permanent rendered fixture over REAL arenas for the
# Insight quest and choice sources (fixed seeds 4343, all four persistence
# leases, real profile stamp compared at the end; nothing irreversible is
# written). Every scene runs its assertions headless too; PNG captures are
# written only with a rendering device.
#
# CHANGED CONTRACT (shared progression, docs/ARCHITECTURE.md "Shared progression"): Insight is the
# permanent shared node; the chest Insight card and Sharpened Sight are
# retired. The two first scenes now capture their REPLACEMENT; rank-gated
# scenes raise the rank through the gated set_rank fixture path. The
# per-scene check counts in EXPECTED below predate shared progression (the capture
# count is unchanged).
#
# SWEPT SCENES (en/de/pl at 640x480 and 1280x720, plus the long developer
# pseudo locale en_XA at 640x480 = 7 captures each):
#   chest-ordinary-*  a reward chest from the LEGACY Cistern spec (real chest
#                     ledger, real opening): no Insight / slot label line and
#                     an ordinary three-card level-up without Insight
#   oasis-inspiration-*  a real Oasis offer where a legacy Sharpened Sight
#                     weight is present but never drawn: FRESH INSPIRATION
#                     (an ordinary bonus level), a blessing and Drink Deeply
#   mirror-human-*    the Mirrored Oasis summon card (real quest + real
#   mirror-mutated-*  interaction) with the Human / Mutated description
#   hud-*             the HUD: "Dune Sight: 1 / 3" + ONE short quest line in
#                     the character block, "Skills: 1 / 5" on its own line
# SINGLE CAPTURES (1280x720, en):
#   trail-1/2/3       three directional trace segments: the investigated
#                     trace's footprints + chevron along the frozen heading,
#                     the ground chevron ahead of the player, all on screen
#   cache-locked / cache-unlocked / shrine-locked / shrine-unlocked
#                     the rank gates: nothing placed, the HUD names the
#                     missing rank; then the station, its prompt and label
#   prompt-keyboard / prompt-playstation / prompt-xbox / prompt-remapped
#                     the station's REAL world prompt: E, Cross, A, then F
#                     after remapping interact
# Modal checks per swept capture: panel on screen; the expected cards
# visible; every card line inside its card at full wrapped height (plain
# cards: inside the panel at full height); empty artwork frames; no
# placeholder or bracketed button name; plus the scene's own strings in the
# current language.
#
# EXPECTED (passing run): captures=46 (0 headless), requests=46, checks=347,
# failures=0, sections=5/5. Per scene: chest 75, oasis 67, mirror 120,
# hud 38, trail+gates+prompts 45, final 2.
#
#   <godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/insight_rework_visual.gd [-- --out=<folder>]
# Prints "INSIGHT REWORK VISUAL captures=N requests=N checks=N failures=M sections=K/5".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const InsightQuestDriver := preload("res://tests/support/insight_quest_driver.gd")
const RevealFixture := preload("res://tests/support/reward_reveal_fixture.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PROFILE_PATH := "user://profiles/local/profile.json"
const OASIS_RULES := "res://data/run/standard_oasis_reward_rules.tres"
const SAINT_SITE := "res://data/insight/thirsting_saint.tres"
const CACHE_SITE := "res://data/insight/memory_cache.tres"
const SHRINE_SITE := "res://data/insight/echo_shrine.tres"
const OUTPUT := "insight_rework_visual"
const SIZES: Array[Vector2i] = [Vector2i(640, 480), Vector2i(1280, 720)]
const LOCALES: Array[String] = ["en", "de", "pl"]
const SEED := 4343
const PAD := 4
const STEP := 1.0 / 60.0
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_OASIS := 5
const FLOW_MUTATION := 7
const FLOW_DISCOVERY := 8
const WALKING := 2
const INSIGHT_CARD := &"dune_sight"
const CISTERN_REWARD := {"levels": 1, "cures": 1, "cure_slot": true, "cure_source": &"challenge",
	"level_source": &"cistern_chest", "insight_eligible": true}
const EXPECTED_CAPTURES := 46
const SECTIONS: Array[String] = ["chest", "oasis", "mirror", "hud", "world"]

var checks := 0
var failures := 0
var captures := 0
var capture_requests := 0
var completed_sections: Array[String] = []
var session: Node
var gi: Node
var gl: Node


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func require(value: bool, label: String) -> bool:
	check(value, "REQUIRED: " + label)
	return value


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
	var stamp := _profile_stamp()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	set_window(Vector2i(1280, 720))
	await _chest_scene()
	await _oasis_scene()
	await _mirror_scenes()
	await _hud_scene()
	await _world_scenes()
	set_window(Vector2i(1280, 720))
	gi.set_prompt_family(&"auto")
	gi.reset_settings()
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
	check(_profile_stamp() == stamp, "the real progress profile was never touched")
	var incomplete: Array[String] = []
	for section in SECTIONS:
		if not completed_sections.has(section):
			incomplete.append(section)
	check(capture_requests == EXPECTED_CAPTURES and incomplete.is_empty(),
		"every scene ran to its end with %d capture points (%d; incomplete: %s)" % [EXPECTED_CAPTURES, capture_requests,
		str(incomplete)])
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	print("INSIGHT REWORK VISUAL captures=%d requests=%d checks=%d failures=%d sections=%d/%d" % [captures,
		capture_requests, checks, failures, completed_sections.size(), SECTIONS.size()])
	quit(0 if failures == 0 else 1)


func _profile_stamp() -> String:
	if not FileAccess.file_exists(PROFILE_PATH):
		return "absent"
	return str(FileAccess.get_modified_time(PROFILE_PATH))


# ------------------------------------------------------------------ helpers --

func set_window(size: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(size)
	root.size = size


func capture(file_name: String) -> void:
	capture_requests += 1
	await frames(4)
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(Paths.output_file(OUTPUT, file_name + ".png"))
	captures += 1


func new_arena(oasis_rules: OasisRewardRules = null) -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	var scene := load(ARENA_SCENE) as PackedScene
	if scene == null:
		return null
	var arena: Node = scene.instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property: String in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, SEED)
	if oasis_rules != null:
		arena.set("oasis_reward_rules", oasis_rules)
	change_scene_to_node(arena)
	await frames(4)
	if arena.get("director") == null or arena.get("player") == null or arena.get("run_state") == null:
		return arena
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	root.gui_release_focus()
	return arena


func composed(arena: Node) -> bool:
	# Exactly ONE check: the arena pieces these scenes use exist (a missing
	# piece fails visibly instead of continuing with Nil).
	if arena == null or not is_instance_valid(arena):
		return require(false, "the arena scene was instantiated")
	var missing: Array[String] = []
	for property: String in ["run_state", "level_ups", "reward_chests", "discovery", "upgrade_menu", "oasis_menu", "hud",
			"oasis", "oases", "player", "camera"]:
		if arena.get(property) == null:
			missing.append(property)
	if missing.is_empty() and arena.discovery.get("field") == null:
		missing.append("discovery.field")
	return require(missing.is_empty(), "the arena composition is complete (missing: %s)" % str(missing))


func leave() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func advance(arena: Node, count: int) -> void:
	# Stepped PLAYING frames (the tree stays paused: exact, frame-rate free).
	paused = true
	for index in range(count):
		if int(arena.flow_state) == FLOW_PLAYING:
			arena.advance_frame(STEP)
	paused = false


func advance_settled(arena: Node, count: int) -> void:
	# Stepped frames; a choice opened by a collected Shard bundle is resolved
	# and the remaining frames run afterwards (bounded).
	for attempt in range(4):
		advance(arena, count)
		if int(arena.flow_state) == FLOW_PLAYING:
			return
		await settle(arena)


func settle(arena: Node) -> void:
	# Resolves choices a collected Shard bundle may have opened (ordinary
	# cards, Remain Human); no checks, no captures.
	for attempt in range(60):
		if int(arena.flow_state) == FLOW_PLAYING:
			return
		await frames(2)
		var lu: Node = arena.level_ups
		if int(arena.flow_state) == FLOW_UPGRADE and not lu.current_offer.is_empty():
			var pick: StringName = lu.current_offer[0]
			for id: StringName in lu.current_offer:
				if id != INSIGHT_CARD:
					pick = id
					break
			lu.choose(pick)
		elif int(arena.flow_state) == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
	await frames(2)


func placeholder(text: String) -> bool:
	return text.contains("{") or text.contains("}") or text.contains("[Cross]") or text.contains("[A]") \
		or text.contains("[E]") or text.contains("[Enter]")


func rows_text(view: Dictionary) -> String:
	var parts := PackedStringArray()
	for row: Variant in view.get("rows", []):
		if row is Dictionary:
			parts.append(String((row as Dictionary).get("text", "")))
	return "\n".join(parts)


func card_view_by_id(views: Array, id: StringName) -> Dictionary:
	for view: Variant in views:
		if view is Dictionary and StringName((view as Dictionary).get("id", &"")) == id:
			return view
	return {}


func on_screen(arena: Node, point: Vector3) -> bool:
	var camera: Camera3D = arena.camera
	if camera == null or camera.is_position_behind(point):
		return false
	return Rect2(Vector2.ZERO, Vector2(root.size)).has_point(camera.unproject_position(point))


func assert_modal(label: String, panel: Control, cards: Array, expected_visible: int) -> void:
	# Exactly FIVE checks (see the header).
	var canvas := Rect2()
	var panel_rect := Rect2()
	if panel != null:
		canvas = Rect2(Vector2.ZERO, panel.get_viewport_rect().size).grow(1.0)
		panel_rect = panel.get_global_rect()
	check(panel != null and panel.is_visible_in_tree() and canvas.encloses(panel_rect),
		"%s: the modal panel is fully on screen (%s)" % [label, panel_rect])
	var shown: Array[Control] = []
	for card: Variant in cards:
		if card is Control and (card as Control).is_visible_in_tree():
			shown.append(card as Control)
	check(shown.size() == expected_visible, "%s: %d cards visible (%d)" % [label, expected_visible, shown.size()])
	var lines_ok := not shown.is_empty()
	var art_empty := true
	var clean := true
	for control in shown:
		var text := ""
		if control is ChoiceCard:
			var card := control as ChoiceCard
			var card_rect := card.get_global_rect().grow(1.0)
			for text_control: Label in card.get_text_controls():
				var line_rect := text_control.get_global_rect()
				if text_control.text.is_empty() or not card_rect.encloses(line_rect) \
						or line_rect.size.y + 1.0 < text_control.get_combined_minimum_size().y:
					lines_ok = false
					print("  %s clipped: %s" % [label, text_control.text])
			if card.get_artwork() != null:
				art_empty = false
			text = card.get_display_text()
		else:
			var plain_rect := control.get_global_rect()
			if not panel_rect.grow(1.0).encloses(plain_rect) or not canvas.encloses(plain_rect) \
					or plain_rect.size.y + 1.0 < control.get_combined_minimum_size().y:
				lines_ok = false
				print("  %s plain card outside/clipped: %s" % [label, plain_rect])
			if control is Button:
				text = (control as Button).text
			if text.is_empty():
				lines_ok = false
		if placeholder(text):
			clean = false
			print("  %s text: %s" % [label, text])
	check(lines_ok, "%s: every card line is inside its card at full height" % label)
	check(art_empty, "%s: artwork frames stay empty" % label)
	check(clean, "%s: no placeholder or bracketed button name" % label)


func sweep(prefix: String, verify: Callable) -> void:
	# 6 verified captures (2 sizes x 3 locales) + the pseudo check + 1
	# verified pseudo capture. Captures never choose, reroll or claim.
	for size: Vector2i in SIZES:
		set_window(size)
		for locale: String in LOCALES:
			gl.set_locale_now(locale)
			await frames(4)
			var label := "%s-%s-%dx%d" % [prefix, locale, size.x, size.y]
			verify.call(label)
			await capture(label)
	var pseudo_ok: bool = gl.enable_pseudo_locale()
	check(pseudo_ok, "%s: the long pseudo locale is available" % prefix)
	if pseudo_ok:
		set_window(Vector2i(640, 480))
		gl.set_locale_now("en_XA")
		await frames(4)
		verify.call("%s-pseudo-640x480" % prefix)
		await capture("%s-pseudo-640x480" % prefix)
	gl.set_locale_now("en")
	set_window(Vector2i(1280, 720))
	await frames(3)


func force_chest(arena: Node, point: Vector3, reward: Dictionary, key: String) -> int:
	# A READY chest through the real ledger (the reservation validates the
	# reward and its explicit provenance) and node builder, at an exact point.
	var chests: Node = arena.reward_chests
	var id: int = chests.model.reserve(key, &"test", arena.get_area_id(), point, reward)
	if id > 0 and chests.model.mark_placed(id, point):
		chests._build_node(id, point)
	return id


func oasis_pool(weights: Dictionary) -> OasisRewardRules:
	# TEST-ONLY copy of the shipped Oasis rules (only `weights` can be drawn).
	var shipped: OasisRewardRules = load(OASIS_RULES)
	var rules := OasisRewardRules.new()
	rules.supplies_xp_fraction = shipped.supplies_xp_fraction
	rules.supplies_min_xp = shipped.supplies_min_xp
	rules.drink_immunity_seconds = shipped.drink_immunity_seconds
	var blessings: Array[BlessingDefinition] = shipped.blessings.duplicate()
	rules.blessings = blessings
	var all := {}
	for id in shipped.option_ids():
		all[id] = 0.0
	for id: Variant in weights.keys():
		all[StringName(id)] = float(weights[id])
	rules.option_weights = all
	return rules


func menu_facts(arena: Node) -> Dictionary:
	var lu: Node = arena.level_ups
	return {"offer": lu.current_offer.duplicate(), "version": lu.offer_version, "left": lu.rerolls_left,
		"pending": arena.run_state.pending_level_ups, "rank": arena.run_state.insight.get_rank()}


# ------------------------------------------------------- chest Insight card --

func _chest_scene() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var lu: Node = arena.level_ups
	var base: Vector3 = arena.player.global_position
	var point := base + Vector3(2.0, 0.0, 0.0)
	# CHANGED CONTRACT (shared progression): a chest built
	# from the LEGACY Cistern spec no longer announces or offers Insight; its
	# choice is an ordinary level-up (captures: chest-ordinary-*).
	var chest := force_chest(arena, point, CISTERN_REWARD, "visual:cistern")
	await frames(3)
	var node: Node3D = arena.reward_chests.get_chest_node(chest)
	var hint: Label3D = null
	if node != null:
		hint = node.get_node_or_null("Hint") as Label3D
	check(hint != null and hint.visible and not hint.text.contains("Insight")
		and not hint.text.contains(LocText.translate("Second Cure slot for this run")),
		"chest: the world label announces neither Insight nor a run Cure slot")
	arena.player.global_position = point + Vector3(0.0, 0.0, 1.2)
	root.gui_release_focus()
	var opened: bool = arena.reward_chests.try_open()
	# REWARD PRESENTATION (flow change only): the chest's reveal first; its
	# real Continue opens the menu.
	RevealFixture.settle(arena)
	await frames(4)
	if not require(opened and int(arena.flow_state) == FLOW_UPGRADE and not bool(lu.offer_context.get("insight", true)),
			"chest: the legacy chest opened an ordinary real menu"):
		return
	var before := menu_facts(arena)
	await sweep("chest-ordinary", _verify_chest.bind(arena))
	check(menu_facts(arena) == before, "chest: captures never chose, rerolled or spent anything")
	await leave()
	completed_sections.append("chest")


func _verify_chest(label: String, arena: Node) -> void:
	# Exactly TEN checks.
	var menu: Control = arena.upgrade_menu
	assert_modal(label, menu.get_panel(), menu.choices, 3)
	var no_insight := true
	for index in range(3):
		if bool(menu.get_card_view(index).get("insight", false)):
			no_insight = false
	check(no_insight and not arena.level_ups.current_offer.has(INSIGHT_CARD), "%s: no Insight card is shown" % label)
	check(bool(menu.get_card_view(0).get("enabled", false)) and not String(menu.get_card_view(0).get("title", "")).is_empty(),
		"%s: ordinary, selectable cards" % label)
	check(not String(menu.get_header_text()).contains(LocText.translate(
		"Reward chest choice: may also offer +1 Insight (separate from skills).")), "%s: no Insight chest line" % label)
	check(not placeholder(String(menu.get_header_text())), "%s: the header has no placeholder" % label)


# ------------------------------------------------------- oasis Insight card --

func _oasis_scene() -> void:
	# The legacy Sharpened Sight weight stays in this test pool on purpose (it
	# must never be drawn); Drink Deeply fills the third card.
	var arena: Node = await new_arena(oasis_pool({&"sharpened_sight": 100.0, &"fresh_insight": 100.0, &"swift_sands": 100.0,
		&"drink": 100.0}))
	if not composed(arena):
		return
	paused = true
	var opened := false
	if is_instance_valid(arena.oases.site) or bool(arena.oases.debug_spawn_now()):
		var site: Vector3 = arena.oases.site.global_position
		arena.player.global_position = site + Vector3(0.6, 0.0, 0.0)
		arena.oasis.advance_channel(2.0)
		await frames(3)
		opened = int(arena.flow_state) == FLOW_OASIS and bool(arena.oasis_menu.visible)
	if not require(opened, "oasis: the real oasis offer opened"):
		paused = false
		return
	await sweep("oasis-inspiration", _verify_oasis.bind(arena))
	check(int(arena.oasis.claims) == 0 and arena.run_state.insight.get_rank() == 0
		and arena.run_state.pending_level_ups == 0, "oasis: captures claimed nothing")
	await leave()
	completed_sections.append("oasis")


func _verify_oasis(label: String, arena: Node) -> void:
	# Exactly NINE checks.
	# CHANGED CONTRACT (shared progression): Sharpened Sight is removed (even with a
	# weight in this test pool); Fresh Insight is shown as FRESH INSPIRATION.
	var menu: Control = arena.oasis_menu
	assert_modal(label, menu.get_panel(), menu.choices, 3)
	var sharpened := card_view_by_id(menu.card_views, &"sharpened_sight")
	var fresh := card_view_by_id(menu.card_views, &"fresh_insight")
	check(sharpened.is_empty(), "%s: SHARPENED SIGHT is never offered" % label)
	check(String(fresh.get("title", "")) == LocText.translate("FRESH INSPIRATION"),
		"%s: the bonus level is titled FRESH INSPIRATION (%s)" % [label, String(fresh.get("title", ""))])
	check(rows_text(fresh).contains(LocText.translate("+1 level now, with a normal upgrade choice")),
		"%s: FRESH INSPIRATION stays an ordinary bonus level" % label)
	check(not String(menu.heading.text).is_empty(), "%s: the heading is shown" % label)


# ----------------------------------------------------- mirror human/mutated --

func open_mirror(arena: Node) -> bool:
	arena.discovery.field.ensure_sites()
	var point: Variant = arena.discovery.field.get_point(&"thirsting_saint")
	if not (point is Vector3):
		return false
	paused = false
	arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.4)
	arena.discovery.field.mark_discontinuity()
	root.gui_release_focus()
	if not bool(arena.discovery.try_interaction(&"thirsting_saint")):
		return false
	await frames(4)
	return int(arena.flow_state) == FLOW_DISCOVERY and bool(arena.discovery.menu.visible)


func _mirror_scenes() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	# CHANGED CONTRACT (shared progression): the gated fixture path stands in for the
	# permanent shared Insight 3 (no live grant source exists any more).
	state.insight.set_rank(3)
	var reached: String = InsightQuestDriver.reach(arena, &"thirsting_saint", root)
	if not require(reached.is_empty(), "mirror: the real quest revealed the Mirrored Oasis " + reached):
		return
	await settle(arena)
	var site: Resource = load(SAINT_SITE)
	var opened: bool = await open_mirror(arena)
	if not require(opened, "mirror: the real mirror card opens (Human)"):
		return
	await sweep("mirror-human", _verify_mirror.bind(arena, String(site.get("human_text"))))
	var ledger := int((state.insight.to_snapshot().discoveries as Array).size())
	arena.discovery.choose(arena.discovery.model.token, &"leave")
	await frames(3)
	check(int(arena.flow_state) == FLOW_PLAYING and int((state.insight.to_snapshot().discoveries as Array).size()) == ledger
		and not bool(arena.bosses.is_optional_event_active()), "mirror: Leave consumed nothing (Human)")
	state.mutations.restore_snapshot({"version": 2, "owned": ["fevered_body"]})
	var reopened := false
	if not state.mutations.is_human():
		reopened = await open_mirror(arena)
	if not require(reopened, "mirror: the card reopens for a Mutated run"):
		return
	await sweep("mirror-mutated", _verify_mirror.bind(arena, String(site.get("mutated_text"))))
	arena.discovery.choose(arena.discovery.model.token, &"leave")
	await frames(3)
	check(int(arena.flow_state) == FLOW_PLAYING and int((state.insight.to_snapshot().discoveries as Array).size()) == ledger
		and not bool(arena.bosses.is_optional_event_active()), "mirror: Leave consumed nothing (Mutated)")
	await leave()
	completed_sections.append("mirror")


func _verify_mirror(label: String, arena: Node, description: String) -> void:
	# Exactly EIGHT checks.
	var menu: Control = arena.discovery.menu
	assert_modal(label, menu.get_panel(), menu.choices, 2)
	check(String(menu.info_label.text).contains(LocText.translate(description)),
		"%s: the identity description is shown" % label)
	check((menu.choices[0] as Button).text.contains(LocText.translate("Summon the Thirsting Saint")),
		"%s: the optional summon card" % label)
	check((menu.choices[1] as Button).text.contains(LocText.translate("Leave the water still")),
		"%s: Leave is always offered" % label)


# --------------------------------------------------------------------- HUD --

func _hud_scene() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var state: RunState = arena.run_state
	state.insight.set_rank(1)
	var upgrades: UpgradeState = arena.player.upgrades
	var eligible := upgrades.get_eligible_ids()
	if not eligible.is_empty():
		arena.player.apply_upgrade(eligible[0])
	# INSIGHT TIMING (updated fixture): the first trace's scheduled wait
	# passes through the real Insight tick before the stepped frames.
	InsightQuestDriver.elapse_wait(arena, &"trace_1")
	advance(arena, 16)
	paused = true
	if not require(state.insight.quest.has_placement(&"trace_1") and upgrades.get_selected_count() == 1,
			"hud: Insight 1 placed the first trace; one skill selected"):
		paused = false
		return
	await sweep("hud", _verify_hud.bind(arena))
	paused = false
	await leave()
	completed_sections.append("hud")


func _verify_hud(label: String, arena: Node) -> void:
	# Exactly FIVE checks.
	arena.refresh_hud()
	var hud: Control = arena.hud
	var character: Label = hud.character_label
	var build: Label = hud.build_label
	var canvas := Rect2(Vector2.ZERO, hud.get_viewport_rect().size).grow(1.0)
	var rank_line := LocText.tr_format("Dune Sight: {rank} / {max}", {"rank": 1, "max": 3})
	var objective_value: Variant = arena.discovery.objective()
	var objective := ""
	if objective_value != null:
		objective = LocText.render(objective_value)
	var skills_line := LocText.tr_format("Skills: {count} / {max}", {"count": 1, "max": 5})
	check(character.is_visible_in_tree() and canvas.encloses(character.get_global_rect()),
		"%s: the character block is on screen" % label)
	check(character.text.contains(rank_line), "%s: the separate rank line '%s'" % [label, rank_line])
	check(not objective.is_empty() and character.text.contains(objective) and character.text.split("\n").size() <= 6,
		"%s: ONE short quest objective line (%s)" % [label, objective])
	check(build != null and build.is_visible_in_tree() and build.text.contains(skills_line)
		and not character.text.contains(skills_line), "%s: Skills stay on their own line" % label)
	check(not placeholder(character.text) and build != null and not placeholder(build.text),
		"%s: no placeholder or bracketed button name" % label)


# ------------------------------------------------- trail, gates and prompts --

func _world_scenes() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	set_window(Vector2i(1280, 720))
	gl.set_locale_now("en")
	var state: RunState = arena.run_state
	var quest: InsightQuestState = state.insight.quest
	var field: Node = arena.discovery.field
	state.insight.set_rank(1)
	# INSIGHT TIMING (updated fixture): each timed station's scheduled wait
	# passes through the real Insight tick (InsightQuestDriver.elapse_wait).
	InsightQuestDriver.elapse_wait(arena, &"trace_1")
	advance(arena, 16)
	# Three directional trace segments.
	var traces: Array[StringName] = [&"trace_1", &"trace_2", &"trace_3"]
	for index in range(traces.size()):
		var station: StringName = traces[index]
		if index > 0:
			# Test tool: skip the physical walk (covered by the regression).
			quest.debug_arrive()
			await advance_settled(arena, 16)
		if not require(InsightQuestDriver.claim(arena, station, root), "trail: %s claimed through the real interaction" % station):
			return
		await advance_settled(arena, 16)
		if not require(quest.segment_state() == WALKING, "trail: the heading after %s froze" % station):
			return
		var heading: Vector2 = quest.segment().heading
		var at: Vector3 = quest.get_placement(station)
		arena.player.global_position = at - Vector3(heading.x, 0.0, heading.y) * 2.0
		field.mark_discontinuity()
		await frames(4)
		await settle(arena)
		_verify_trail("trail-%d" % (index + 1), arena, station, at, heading)
		await capture("trail-%d" % (index + 1))
	# Gates: the Memory Cache needs Insight 2, the Echo Shrine Insight 3.
	if not require(quest.debug_arrive(), "gates: the cache segment arrived (walk covered by the regression)"):
		return
	await advance_settled(arena, 16)
	await frames(2)
	_verify_locked("cache-locked", arena, &"memory_cache", 2)
	await capture("cache-locked")
	state.insight.set_rank(2)
	InsightQuestDriver.elapse_wait(arena, &"memory_cache")
	await advance_settled(arena, 16)
	var cache_point: Variant = quest.get_placement(&"memory_cache")
	if not require(cache_point is Vector3, "gates: Insight 2 reveals the cache"):
		return
	arena.player.global_position = (cache_point as Vector3) + Vector3(0.0, 0.0, 1.4)
	field.mark_discontinuity()
	await frames(4)
	_verify_unlocked("cache-unlocked", arena, &"memory_cache", CACHE_SITE)
	await capture("cache-unlocked")
	if not require(InsightQuestDriver.claim(arena, &"memory_cache", root), "gates: the cache is claimed for real"):
		return
	await advance_settled(arena, 16)
	if not require(quest.debug_arrive(), "gates: the shrine segment arrived"):
		return
	await advance_settled(arena, 16)
	await frames(2)
	_verify_locked("shrine-locked", arena, &"echo_shrine", 3)
	await capture("shrine-locked")
	state.insight.set_rank(3)
	InsightQuestDriver.elapse_wait(arena, &"echo_shrine")
	await advance_settled(arena, 16)
	var shrine_point: Variant = quest.get_placement(&"echo_shrine")
	if not require(shrine_point is Vector3, "gates: Insight 3 reveals the shrine"):
		return
	arena.player.global_position = (shrine_point as Vector3) + Vector3(0.0, 0.0, 1.4)
	field.mark_discontinuity()
	await frames(4)
	await settle(arena)
	_verify_unlocked("shrine-unlocked", arena, &"echo_shrine", SHRINE_SITE)
	await capture("shrine-unlocked")
	# The shrine's REAL world prompt: keyboard, PlayStation, Xbox, remapped.
	var prompt: Node = field.sites[&"echo_shrine"].get_node("InteractionPrompt") if field.sites.has(&"echo_shrine") else null
	if not require(prompt != null and bool(prompt.visible), "prompts: the shrine shows its live world prompt"):
		return
	var bar: Node = prompt.get_node("PromptViewport/PromptBar")
	var glyph: PromptGlyph = bar.get_glyphs()[0]
	var verb := LocText.translate("Examine")
	gi._on_keyboard_mouse_activity()
	await frames(3)
	check(glyph.action == &"interact" and glyph.get_label_text() == "E", "prompt-keyboard: the live E key glyph (%s)"
		% glyph.get_label_text())
	check(bar.get_verb_labels().size() == 1 and bar.get_verb_labels()[0] == verb, "prompt-keyboard: the verb '%s'" % verb)
	await capture("prompt-keyboard")
	gi._on_pad_activity(PAD)
	gi.set_prompt_family(&"playstation")
	await frames(3)
	check(glyph.get_symbol() == "cross", "prompt-playstation: the Cross glyph")
	check(bar.get_verb_labels()[0] == verb, "prompt-playstation: the verb stays")
	await capture("prompt-playstation")
	gi.set_prompt_family(&"xbox")
	await frames(3)
	check(glyph.get_label_text() == "A", "prompt-xbox: the A glyph")
	check(bar.get_verb_labels()[0] == verb, "prompt-xbox: the verb stays")
	await capture("prompt-xbox")
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()
	gi.set_binding(&"key", &"interact", {"type": "key", "physical": KEY_F})
	await frames(3)
	check(glyph.get_label_text() == "F", "prompt-remapped: interact rebound to F (%s)" % glyph.get_label_text())
	check(bar.get_verb_labels()[0] == verb, "prompt-remapped: the verb stays")
	await capture("prompt-remapped")
	gi.reset_settings()
	await leave()
	completed_sections.append("world")


func _verify_trail(label: String, arena: Node, station: StringName, at: Vector3, heading: Vector2) -> void:
	# Exactly FOUR checks.
	var field: Node = arena.discovery.field
	var node: Node3D = field.sites.get(station, null)
	var trail: Node3D = null
	if node != null:
		trail = node.get_node_or_null("Trail") as Node3D
	check(trail != null and trail.is_visible_in_tree() and trail.get_child_count() >= 7,
		"%s: the investigated %s shows footprints + a chevron" % [label, station])
	var expected_yaw := atan2(heading.x, heading.y)
	check(trail != null and absf(wrapf(trail.rotation.y - expected_yaw, -PI, PI)) < 0.01,
		"%s: the trail points along the frozen heading" % label)
	var compass: Node3D = field.get("_compass")
	var feet: Vector3 = arena.player.global_position
	var ahead := Vector2.ZERO
	if compass != null:
		ahead = Vector2(compass.global_position.x - feet.x, compass.global_position.z - feet.z).normalized()
	check(compass != null and compass.visible and ahead.dot(heading) > 0.95,
		"%s: the ground chevron leads ahead along the heading" % label)
	check(on_screen(arena, at) and on_screen(arena, at + Vector3(heading.x, 0.0, heading.y) * 4.0),
		"%s: the station and its trail are on screen" % label)


func _verify_locked(label: String, arena: Node, station: StringName, rank: int) -> void:
	# Exactly THREE checks.
	var field: Node = arena.discovery.field
	var quest: InsightQuestState = arena.run_state.insight.quest
	check(not quest.has_placement(station) and field.get_point(station) == null and not field.sites.has(station),
		"%s: nothing is placed or usable below Insight %d" % [label, rank])
	arena.refresh_hud()
	var needed := LocText.tr_format("Insight {rank} needed to see where the trail leads", {"rank": rank})
	check(String(arena.hud.character_label.text).contains(needed), "%s: the HUD names the missing rank (%s)" % [label, needed])
	check(field.nearest() == &"", "%s: no station can be examined" % label)


func _verify_unlocked(label: String, arena: Node, station: StringName, site_path: String) -> void:
	# Exactly THREE checks.
	var field: Node = arena.discovery.field
	var node: Node3D = field.sites.get(station, null)
	check(node != null and node.is_visible_in_tree() and on_screen(arena, node.global_position),
		"%s: the unlocked station stands on screen" % label)
	var prompt: Node3D = null
	var hint: Label3D = null
	if node != null:
		prompt = node.get_node_or_null("InteractionPrompt") as Node3D
		hint = node.get_node_or_null("Hint") as Label3D
	check(prompt != null and prompt.visible, "%s: its live world prompt is shown in reach" % label)
	var site: Resource = load(site_path)
	check(hint != null and hint.visible and hint.text.contains(LocText.translate(String(site.get("display_name")))),
		"%s: its name label is shown" % label)
