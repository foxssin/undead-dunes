extends SceneTree

# ---------------------------------------------------------------------------
# ABANDONED CARAVAN VISUAL: permanent rendered fixture over REAL arenas
# (fixed seeds, all four persistence leases, the real profile stamp compared
# at the end). Every scene runs its assertions headless too; PNG captures are
# written only with a rendering device. Worker-written, NOT RUN by the worker.
#
# SWEPT SCENES (en/de/pl at 640x480 and 1280x720, plus the long developer
# pseudo locale en_XA at 640x480 = 7 captures each):
#   human-*    the Human route in progress: half-sunk wagon, LIT lantern, the
#              marked circle with the player inside, telegraphs / Walkers
#              around it and the HUD objective line + bar
#   mutated-*  the Mutated route: one investigated (dried) mark, the current
#              mark with its ring, label and live Investigate prompt
#   chest-*    the completion chest beside the wagon: its label names Kept
#              Lantern and the Oasis blessing it would replace
#   toast-*    the reveal notice toast with the LIVE interact glyph (and the
#              world prompt at the wagon, separately)
#   upgrade-*  the chest's real upgrade choice (empty artwork frames, no
#              Insight card)
# SINGLE CAPTURES (1280x720, en):
#   human-start, mutated-start (the two routes right after Accept)
#   toast-keyboard / toast-playstation / toast-xbox / toast-remapped
#   prompt-keyboard / prompt-playstation / prompt-xbox / prompt-remapped
# Render assertions per scene: the wreck's projected silhouette (union of its
# mesh AABBs on screen) is WIDER than tall and on screen; the lantern glass
# is the lit colour; circle / marks / chest on screen; HUD regions inside the
# viewport and clear of the reserved side panel; the toast draws exactly one
# live glyph of the expected family and NO bracketed button text; prompt
# swaps never restart the toast tween (same tween, same elapsed time); cards
# keep empty artwork frames; no placeholder text.
#
#   <godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/abandoned_caravan_visual.gd [-- --out=<folder>]
# Prints "ABANDONED CARAVAN VISUAL captures=N requests=N checks=N failures=M sections=K/5".
# Expected requests: 5 sweeps x 7 + 2 starts + 4 toasts + 4 prompts = 45.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PROFILE_PATH := "user://profiles/local/profile.json"
const ENCOUNTER_SCRIPT := "res://scripts/challenges/identity_encounter.gd"
const DESERT_HUNTER := "res://data/blessings/desert_hunter.tres"
const OUTPUT := "abandoned_caravan_visual"
const SIZES: Array[Vector2i] = [Vector2i(640, 480), Vector2i(1280, 720)]
const LOCALES: Array[String] = ["en", "de", "pl"]
const SEED := 5151
const PAD := 4
const STEP := 1.0 / 60.0
const FLOW_PLAYING := 0
const FLOW_UPGRADE := 2
const FLOW_MUTATION := 7
const FLOW_ENCOUNTER := 9
const INSIGHT_CARD := &"dune_sight"
const EXPECTED_CAPTURES := 45
const SECTIONS: Array[String] = ["human", "mutated", "chest", "toast", "prompts"]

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
	var saved_accumulated := Input.use_accumulated_input
	Input.use_accumulated_input = false
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	set_window(Vector2i(1280, 720))
	await _human_scenes()
	await _mutated_scenes()
	await _chest_scenes()
	await _toast_scenes()
	await _prompt_scenes()
	set_window(Vector2i(1280, 720))
	gi.reset_bindings()
	gi.set_prompt_family(&"auto")
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	if bool(gl.get("pseudo_enabled")):
		gl.disable_pseudo_locale()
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
	Input.use_accumulated_input = saved_accumulated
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
	print("ABANDONED CARAVAN VISUAL captures=%d requests=%d checks=%d failures=%d sections=%d/%d" % [captures,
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
	# The tree stays PAUSED while a capture is taken (nothing moves or ticks;
	# rendering continues).
	capture_requests += 1
	var was_paused := paused
	paused = true
	await frames(4)
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(Paths.output_file(OUTPUT, file_name + ".png"))
		captures += 1
	paused = was_paused


func phase_of(phase_name: String) -> int:
	return int((load(ENCOUNTER_SCRIPT) as GDScript).Phase[phase_name])


func new_arena(character_index: int = 0) -> Node:
	paused = false
	session.selected_character = character_index
	session.selected_mode = 0
	var scene := load(ARENA_SCENE) as PackedScene
	if scene == null:
		return null
	var arena: Node = scene.instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property: String in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, SEED)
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
	if arena == null or not is_instance_valid(arena):
		return require(false, "the arena scene was instantiated")
	var missing: Array[String] = []
	for property: String in ["run_state", "level_ups", "reward_chests", "upgrade_menu", "hud", "oasis", "player", "camera"]:
		if arena.get(property) == null:
			missing.append(property)
	if missing.is_empty() and arena.get_node_or_null("Encounters/ForgottenShelter") == null:
		missing.append("Encounters/ForgottenShelter")
	return require(missing.is_empty(), "the arena composition is complete (missing: %s)" % str(missing))


func caravan(arena: Node) -> Node:
	return arena.get_node_or_null("Encounters/ForgottenShelter")


func step(arena: Node, count: int) -> void:
	paused = true
	for index in range(count):
		if int(arena.flow_state) == FLOW_PLAYING:
			arena.advance_frame(STEP)
	paused = false


func key_event(physical: int, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = physical as Key
	event.keycode = physical as Key
	event.pressed = pressed
	Input.parse_input_event(event)


func tap_key(physical: int) -> void:
	key_event(physical, true)
	await frames(2)
	key_event(physical, false)
	await frames(2)


func reveal(arena: Node) -> bool:
	var shelter := caravan(arena)
	shelter.phase = phase_of("DORMANT")
	shelter.appear_at = arena.elapsed_time
	paused = true
	for attempt in range(12):
		arena.advance_frame(STEP)
		if int(shelter.phase) == phase_of("REVEALED"):
			break
	paused = false
	await frames(2)
	return int(shelter.phase) == phase_of("REVEALED")


func start_route(arena: Node) -> bool:
	# The real path: E at the wagon opens the card, the real Accept button.
	var shelter := caravan(arena)
	arena.player.global_position = shelter.get_approach_point()
	root.gui_release_focus()
	await frames(1)
	await tap_key(KEY_E)
	if int(arena.flow_state) != FLOW_ENCOUNTER:
		return false
	var menu: Node = shelter.modal.menu
	for attempt in range(40):
		if bool(menu.call("is_armed")):
			break
		await create_timer(0.05, true, false, true).timeout
	var slot: int = (menu.offer_kinds as Array).find(&"accept")
	if slot < 0:
		return false
	(menu.choices[slot] as Button).pressed.emit()
	await frames(2)
	return shelter.route != null


func settle(arena: Node) -> void:
	for attempt in range(60):
		if int(arena.flow_state) == FLOW_PLAYING:
			return
		await frames(2)
		var lu: Node = arena.level_ups
		if int(arena.flow_state) == FLOW_UPGRADE and not lu.current_offer.is_empty():
			for id: StringName in lu.current_offer:
				if id != INSIGHT_CARD:
					lu.choose(id)
					break
		elif int(arena.flow_state) == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.get_offer_token(), MutationState.DECLINE)
	await frames(2)


func kill_route(shelter: Node) -> void:
	if shelter.route == null:
		return
	for id: int in shelter.route.live.keys():
		var enemy: Node3D = (shelter.route.live[id].node as WeakRef).get_ref() as Node3D
		if enemy != null and is_instance_valid(enemy) and not bool(enemy.get("is_dead")):
			enemy.call("take_hit", float(enemy.get("health")) + 1.0)


func screen_bounds() -> Rect2:
	# The LOGICAL visible area of the root viewport (canvas_items / expand
	# stretch): the same space Camera3D.unproject_position() and
	# Control.get_global_rect() report in. root.size is the PHYSICAL window
	# (640x480 shows a 1280x960 logical area), so it must not be used as the
	# screen bound. Read at the moment of every check, never cached.
	return root.get_visible_rect()


func on_screen(arena: Node, point: Vector3) -> bool:
	var camera: Camera3D = arena.camera
	if camera == null or camera.is_position_behind(point):
		return false
	return screen_bounds().has_point(camera.unproject_position(point))


func silhouette(arena: Node, node: Node3D) -> Rect2:
	# Screen-space union of every mesh AABB under `node` (the drawn shape).
	var camera: Camera3D = arena.camera
	var result := Rect2()
	var first := true
	var stack: Array[Node] = [node]
	while not stack.is_empty():
		var current: Node = stack.pop_back()
		for child in current.get_children():
			stack.append(child)
		var mesh := current as MeshInstance3D
		if mesh == null or not mesh.is_visible_in_tree() or String(mesh.name) == "GroundShadow":
			continue
		var box := mesh.global_transform * mesh.get_aabb()
		for corner in range(8):
			var point := box.get_endpoint(corner)
			if camera.is_position_behind(point):
				continue
			var screen := camera.unproject_position(point)
			if first:
				result = Rect2(screen, Vector2.ZERO)
				first = false
			else:
				result = result.expand(screen)
	return result


func hud_ok(label: String, hud: Control) -> void:
	# Every visible notification region on screen and clear of the reserved
	# HUD space (side panel, controls hint, achievement notice).
	hud.refresh_notification_layout()
	var bounds := Rect2(Vector2.ZERO, hud.size).grow(0.5)
	var ok := true
	var regions: Dictionary = hud.get_notification_regions()
	for key: String in regions:
		var rect: Rect2 = regions[key]
		if not bounds.encloses(rect):
			ok = false
		for reserved: Rect2 in hud.get_reserved_hud_rects():
			if rect.intersects(reserved):
				ok = false
	check(ok, "%s: notification regions on screen and clear of reserved HUD space" % label)
	var panel: Control = hud.side_panel
	check(panel.get_global_rect().size.x <= maxf(320.0, hud.size.x * 0.42), "%s: the HUD side panel stays compact" % label)


func no_placeholder(text: String) -> bool:
	return not (text.contains("{") or text.contains("}") or text.contains("[Cross]") or text.contains("[A]")
		or text.contains("[E]") or text.contains("[F]"))


func sweep(prefix: String, verify: Callable) -> void:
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
	set_window(Vector2i(640, 480))
	if pseudo_ok:
		gl.set_locale_now("en_XA")
		await frames(4)
		verify.call("%s-en_XA-640x480" % prefix)
	await capture("%s-en_XA-640x480" % prefix)
	if pseudo_ok:
		gl.disable_pseudo_locale()
	gl.set_locale_now("en")
	set_window(Vector2i(1280, 720))
	await frames(3)


# ------------------------------------------------------------------- scenes --

func _human_scenes() -> void:
	var arena: Node = await new_arena(0)
	if not composed(arena):
		return
	var shelter := caravan(arena)
	if not require(await reveal(arena), "human: revealed") or not require(await start_route(arena), "human: started"):
		return
	arena.player.global_position = shelter.circle_center
	step(arena, 3)
	await capture("human-start")
	for index in range(90):
		step(arena, 1)
	var wreck: Node3D = shelter.get_wreck()
	var verify := func(label: String) -> void:
		# The drawn wreck is fully on screen and substantial; its structure is
		# a low, long wagon (wheels, ribs, canvas, supplies), not a board.
		var shape := silhouette(arena, wreck)
		var report: Dictionary = wreck.call("silhouette_report")
		var screen := screen_bounds()
		var min_area := 0.004 * screen.get_area()
		check(shape.get_area() >= min_area and screen.encloses(shape),
			"%s: the wreck is drawn on screen (%s)" % [label, shape])
		check(float(report.get("length", 0.0)) > float(report.get("height", 9.0)) and int(report.get("wheels", 0)) >= 3
			and int(report.get("ribs", 0)) >= 3 and int(report.get("canvas", 0)) >= 3,
			"%s: a low, long wagon with wheels, ribs and canvas" % label)
		var glass := wreck.find_child("Glass", true, false) as MeshInstance3D
		check(glass != null and (glass.material_override as StandardMaterial3D).shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
			and bool(wreck.call("is_lantern_lit")), "%s: the lantern glass is lit" % label)
		check(shelter.get_circle().visible and on_screen(arena, shelter.circle_center), "%s: the circle is on screen" % label)
		var objective: String = arena.hud.get_timed_text()
		check(not objective.is_empty() and no_placeholder(objective), "%s: the objective line (%s)" % [label, objective])
		hud_ok(label, arena.hud)
	await sweep("human", verify)
	done_section("human")


func _mutated_scenes() -> void:
	var arena: Node = await new_arena(2)
	if not composed(arena):
		return
	var shelter := caravan(arena)
	arena.run_state.mutations.restore_snapshot({"version": 2, "owned": ["infected_arm"]})
	await frames(2)
	if not require(await reveal(arena), "mutated: revealed") or not require(await start_route(arena), "mutated: started"):
		return
	step(arena, 2)
	await capture("mutated-start")
	arena.player.global_position = (shelter.route.waypoints[0] as Vector3) + Vector3(0.6, 0.0, 0.0)
	step(arena, 2)
	root.gui_release_focus()
	await tap_key(KEY_E)
	arena.player.global_position = (shelter.route.waypoints[1] as Vector3) + Vector3(0.8, 0.0, 0.4)
	step(arena, 3)
	var verify := func(label: String) -> void:
		var marks: Array = shelter.get_marks()
		check(marks.size() == 3 and marks[0].visible and marks[1].visible and not marks[2].visible
			and on_screen(arena, shelter.route.waypoints[1]), "%s: one dried mark, the current mark on screen" % label)
		var prompt: Node = shelter.get_mark_prompt()
		check(prompt != null and prompt.visible, "%s: the live Investigate prompt at the mark" % label)
		var mark_label: Label3D = shelter.get("_mark_label")
		check(mark_label != null and mark_label.visible and no_placeholder(mark_label.text), "%s: the mark label" % label)
		hud_ok(label, arena.hud)
	await sweep("mutated", verify)
	done_section("mutated")


func _chest_scenes() -> void:
	var arena: Node = await new_arena(0)
	if not composed(arena):
		return
	var shelter := caravan(arena)
	if not require(await reveal(arena), "chest: revealed") or not require(await start_route(arena), "chest: started"):
		return
	arena.player.global_position = shelter.circle_center
	for index in range(2400):
		if int(shelter.phase) != phase_of("ACTIVE"):
			break
		step(arena, 1)
		kill_route(shelter)
	await settle(arena)
	if not require(int(shelter.phase) == phase_of("CLAIMED") and shelter.chest_id > 0, "chest: the route completed"):
		return
	for index in range(24):
		step(arena, 1)
	var point: Variant = arena.reward_chests.get_chest_point(shelter.chest_id)
	if not require(point is Vector3, "chest: placed"):
		return
	arena.oasis.grant_blessing(load(DESERT_HUNTER))
	arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 2.0)
	step(arena, 2)
	var label_node: Label3D = arena.reward_chests.get_chest_node(shelter.chest_id).get_node("Hint")
	var verify := func(label: String) -> void:
		check(label_node.visible and label_node.text.contains(LocText.translate("Kept Lantern"))
			and no_placeholder(label_node.text), "%s: the chest label names Kept Lantern (%s)" % [label, label_node.text])
		check(label_node.text.contains(LocText.tr_format("Replaces {blessing} ({seconds}s left)",
			{"blessing": LocText.msg("Desert Hunter"), "seconds": 0}).split("(")[0].strip_edges()),
			"%s: and the Oasis blessing it would replace" % label)
		check(on_screen(arena, point), "%s: the chest is on screen" % label)
		hud_ok(label, arena.hud)
	await sweep("chest", verify)
	# Open it for real and sweep the upgrade choice.
	arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 0.3)
	step(arena, 2)
	root.gui_release_focus()
	await tap_key(KEY_E)
	# REWARD PRESENTATION (flow change only): the chest's reveal first (its
	# own captures: tests/visual/reward_presentation_visual.gd); its real
	# Continue opens the same upgrade choice.
	(load("res://tests/support/reward_reveal_fixture.gd") as GDScript).call("settle", arena)
	await frames(3)
	var lu: Node = arena.level_ups
	if require(int(arena.flow_state) == FLOW_UPGRADE and not lu.current_offer.is_empty(), "chest: the real upgrade choice"):
		var cards_verify := func(label: String) -> void:
			var menu: Node = arena.upgrade_menu
			var empty_art := true
			var on := true
			for card: Variant in menu.choices:
				if card is ChoiceCard and (card as ChoiceCard).is_visible_in_tree():
					if (card as ChoiceCard).get_artwork() != null:
						empty_art = false
					if not screen_bounds().grow(1.0).encloses((card as ChoiceCard).get_global_rect()):
						on = false
			check(empty_art and on, "%s: cards on screen with empty artwork frames" % label)
			check(not lu.current_offer.has(INSIGHT_CARD), "%s: the caravan choice offers no Insight" % label)
		await sweep("upgrade", cards_verify)
	await settle(arena)
	done_section("chest")


func _toast_scenes() -> void:
	var arena: Node = await new_arena(0)
	if not composed(arena):
		return
	var _shelter := caravan(arena)
	if not require(await reveal(arena), "toast: revealed"):
		return
	var hud: Control = arena.hud
	if not require(hud.get_toast_region() == hud.toast_prompt, "toast: the reveal notice is an input toast"):
		return
	paused = true
	var tween: Tween = hud.toast_tween
	var elapsed: float = tween.get_total_elapsed_time() if tween != null else -1.0
	var families := [["keyboard", "E", ""], ["playstation", "", "cross"], ["xbox", "A", ""], ["remapped", "F", ""]]
	for row: Array in families:
		var family := String(row[0])
		if family == "keyboard":
			gi._on_keyboard_mouse_activity()
		elif family == "remapped":
			gi.set_prompt_family(&"auto")
			gi.set_binding(&"key", &"interact", {"type": "key", "physical": KEY_F})
			gi._on_keyboard_mouse_activity()
		else:
			gi._on_pad_activity(PAD)
			gi.set_prompt_family(StringName(family))
		await frames(3)
		var glyphs: Array = hud.get_toast_glyphs()
		var glyph: PromptGlyph = glyphs[0] if glyphs.size() == 1 else null
		check(glyph != null and (String(row[1]).is_empty() or glyph.get_label_text() == String(row[1]))
			and (String(row[2]).is_empty() or glyph.get_symbol() == String(row[2])),
			"toast-%s: one live %s glyph" % [family, family])
		check(no_placeholder(hud.get_toast_visible_text()) and not String(hud.get_toast_visible_text()).contains("Cross"),
			"toast-%s: no bracketed button text drawn" % family)
		check(hud.toast_tween == tween and tween.is_valid() and is_equal_approx(tween.get_total_elapsed_time(), elapsed),
			"toast-%s: the timer is unchanged by the swap" % family)
		hud_ok("toast-%s" % family, hud)
		await capture("toast-%s" % family)
	gi.reset_bindings()
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()
	await frames(2)
	var verify := func(label: String) -> void:
		check(hud.toast_prompt.visible and hud.get_toast_glyphs().size() == 1 and no_placeholder(hud.get_toast_visible_text()),
			"%s: the toast keeps one live glyph" % label)
		var region: Rect2 = hud.get_notification_regions().get("toast", Rect2())
		var outer: Rect2 = hud.toast_prompt.get_global_rect().grow(0.5)
		var inside := true
		for word: Label in hud.toast_prompt.get_text_labels():
			inside = inside and outer.encloses(word.get_global_rect())
		check(region.has_area() and inside, "%s: every word inside the wrapped toast (%s)" % [label, region])
		hud_ok(label, hud)
	await sweep("toast", verify)
	paused = false
	done_section("toast")


func _prompt_scenes() -> void:
	var arena: Node = await new_arena(0)
	if not composed(arena):
		return
	var shelter := caravan(arena)
	if not require(await reveal(arena), "prompts: revealed"):
		return
	arena.player.global_position = shelter.get_approach_point()
	step(arena, 2)
	var prompt: Node = shelter.get_prompt()
	if not require(prompt != null and prompt.visible, "prompts: the world prompt shows at the wagon"):
		return
	var bar: Node = prompt.get_node("PromptViewport/PromptBar")
	var families := [["keyboard", "E", ""], ["playstation", "", "cross"], ["xbox", "A", ""], ["remapped", "F", ""]]
	for row: Array in families:
		var family := String(row[0])
		if family == "keyboard":
			gi._on_keyboard_mouse_activity()
		elif family == "remapped":
			gi.set_prompt_family(&"auto")
			gi.set_binding(&"key", &"interact", {"type": "key", "physical": KEY_F})
			gi._on_keyboard_mouse_activity()
		else:
			gi._on_pad_activity(PAD)
			gi.set_prompt_family(StringName(family))
		await frames(3)
		var glyph: PromptGlyph = bar.get_glyphs()[0]
		check((String(row[1]).is_empty() or glyph.get_label_text() == String(row[1]))
			and (String(row[2]).is_empty() or glyph.get_symbol() == String(row[2])), "prompt-%s: the world glyph" % family)
		check(not String(shelter.get("_hint_label").text).contains("["), "prompt-%s: the world label has no textual button" % family)
		await capture("prompt-%s" % family)
	gi.reset_bindings()
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()
	done_section("prompts")


func done_section(section: String) -> void:
	completed_sections.append(section)
