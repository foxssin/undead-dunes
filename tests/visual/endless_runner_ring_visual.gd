extends SceneTree

# ---------------------------------------------------------------------------
# ENDLESS RUNNER RING VISUAL: permanent rendered fixture over REAL Endless
# arenas (fixed seeds, a chance-1.0 copy of the shipped rules, explicit
# advance_frame steps, all four persistence leases, the real profile stamp
# compared at the end). Every scene runs its assertions headless too; PNG
# captures are written only with a rendering device. Worker-written, NOT RUN
# by the worker.
#
# SWEPT SCENES (en/de/pl at 640x480 and 1280x720, plus the long developer
# pseudo locale en_XA at 640x480 = 7 captures each):
#   warning-*   the 1.5 s warning: frozen ring of spawn marks, the dashed
#               escape lane through the ONE gap, the blinking HUD banner
#   wave-*      the wave in progress right after the release (Runners on
#               their slots, a few frames of real AI), the short objective
#               line
#   caravan-*   a revealed caravan beside a running ring: its label names the
#               ring as the reason, its world glyph is hidden, the refusal
#               toast is plain text (no bracketed button)
# SINGLE CAPTURES (1280x720, en):
#   prompt-keyboard / prompt-playstation: after the ring ended the caravan's
#               live world glyph is back (E / PlayStation Cross)
# Render assertions per scene: marks and lane dashes project on screen (an
# informational count of on-screen marks is printed), the banner/objective
# is visible, unclipped and inside the HUD, every notification region stays
# clear of the reserved side panel / controls hint, the side panel stays
# compact (no new persistent panel), no "{" placeholder or bracketed prompt.
#
#   <godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/endless_runner_ring_visual.gd [-- --out=<folder>]
# Prints "ENDLESS RUNNER RING VISUAL captures=N requests=N checks=N failures=M sections=K/4".
# Expected requests: 3 sweeps x 7 + 2 prompts = 23.
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PROFILE_PATH := "user://profiles/local/profile.json"
const RULES_PATH := "res://data/encounters/runner_ring.tres"
const OUTPUT := "endless_runner_ring_visual"
const SIZES: Array[Vector2i] = [Vector2i(640, 480), Vector2i(1280, 720)]
const LOCALES: Array[String] = ["en", "de", "pl"]
const SEED := 6161
const PAD := 4
const STEP := 1.0 / 60.0
const FLOW_PLAYING := 0
const EXPECTED_CAPTURES := 23
const SECTIONS: Array[String] = ["warning", "wave", "caravan", "prompts"]
# LOAD ORDER: RunnerRingEncounter is NEVER named statically here. It uses the
# GameAudio autoload in its body, and a SceneTree --script fixture compiles
# every class it names BEFORE the autoloads are registered (the compile fails
# and the arena's ring node is left without its script). Literal values are
# used instead and verified against the script loaded at RUNTIME after the
# arena composed (composed()).
const RING_SCRIPT := "res://scripts/challenges/runner_ring_encounter.gd"
const PHASE_IDLE := 0
const PHASE_PLANNING := 1
const PHASE_WARNING := 2
const PHASE_SPAWNING := 3
const PHASE_ACTIVE := 4
const SLOT_WAITING := 0
const SLOT_RETELEGRAPH := 1
const SLOT_SPAWNED := 2
const SLOT_DROPPED := 3
const LANE_DASHES := 4
# to_warning(): frames for the roll and the few-frame planning on top of the
# bounded pending-retry window (see warning_frame_bound()).
const WARNING_MARGIN_FRAMES := 30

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
	await _warning_scenes()
	await _wave_scenes()
	await _caravan_scenes()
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
	print("ENDLESS RUNNER RING VISUAL captures=%d requests=%d checks=%d failures=%d sections=%d/%d" % [captures,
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


func new_arena() -> Node:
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
	var rules := (load(RULES_PATH) as RunnerRingRules).duplicate() as RunnerRingRules
	rules.chance = 1.0
	var node := arena.get_node_or_null("Encounters/RunnerRing")
	if node != null:
		node.set("definition", rules)
	change_scene_to_node(arena)
	await frames(4)
	if arena.get("director") == null or arena.get("player") == null or arena.get("run_state") == null:
		return arena
	arena.director.spawning_enabled = true
	arena.bosses.schedule.next_event_time = 100000.0
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	arena.elapsed_time = 200.0
	root.gui_release_focus()
	return arena


func ring_of(arena: Node) -> Node:
	return arena.get_node_or_null("Encounters/RunnerRing") if arena != null else null


func ring_constants_ok() -> bool:
	# Runtime-only access to RunnerRingEncounter (see LOAD ORDER above).
	var script := load(RING_SCRIPT) as GDScript
	if script == null or not script.can_instantiate():
		return false
	var phase_map: Dictionary = script.Phase
	var slot_map: Dictionary = script.SlotState
	var dashes: int = script.LANE_DASHES
	return int(phase_map.get("IDLE", -1)) == PHASE_IDLE and int(phase_map.get("PLANNING", -1)) == PHASE_PLANNING \
		and int(phase_map.get("WARNING", -1)) == PHASE_WARNING and int(phase_map.get("SPAWNING", -1)) == PHASE_SPAWNING \
		and int(phase_map.get("ACTIVE", -1)) == PHASE_ACTIVE and phase_map.size() == 5 \
		and int(slot_map.get("WAITING", -1)) == SLOT_WAITING and int(slot_map.get("RETELEGRAPH", -1)) == SLOT_RETELEGRAPH \
		and int(slot_map.get("SPAWNED", -1)) == SLOT_SPAWNED and int(slot_map.get("DROPPED", -1)) == SLOT_DROPPED \
		and slot_map.size() == 4 and dashes == LANE_DASHES


func is_ring(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	var attached: Variant = node.get_script()
	return attached is GDScript and (attached as GDScript).resource_path == RING_SCRIPT \
		and (attached as GDScript).can_instantiate()


func bound(arena: Node, node: Node) -> bool:
	# Membership without Array.has(): the typed encounters array rejects a
	# script-less node with an engine error instead of answering false.
	var list: Variant = arena.get("encounters")
	if not (list is Array):
		return false
	for encounter: Variant in (list as Array):
		if is_same(encounter, node):
			return true
	return false


func composed(arena: Node) -> bool:
	# Guards EVERY scene before any ring/HUD member is touched; a failed
	# composition bails without completing the section (fail-visible).
	if arena == null or not is_instance_valid(arena) or arena.get("director") == null or arena.get("player") == null \
			or arena.get("run_state") == null:
		return require(false, "the arena scene was instantiated and composed")
	if not require(ring_constants_ok(),
			"RunnerRingEncounter compiled after the autoloads; the fixture's literal phase/slot values match it"):
		return false
	var ring := ring_of(arena)
	return require(is_ring(ring) and bound(arena, ring) and ring.get("schedule") != null and arena.get("hud") != null
		and arena.get("camera") != null, "the arena composes the Runner ring, HUD and camera")


func step(arena: Node, count: int) -> void:
	paused = true
	for index in range(count):
		if int(arena.flow_state) == FLOW_PLAYING:
			arena.advance_frame(STEP)
	paused = false


func warning_frame_bound(ring: Node) -> int:
	# A bounded, deterministic wait that RESPECTS the deliberately bounded
	# pending retry (production values unchanged): the first try plus every
	# allowed retry, each pending_retry_seconds of stepped frames apart, plus
	# a margin for the roll and the few-frame planning. Beside the wagon a
	# first plan may legitimately fail (one slot without a safe point: the
	# caravan/Insight reserved points and the clearance rules stay as they
	# are); the ring itself retries one second later with a new gap angle.
	# The former 30-frame wait (0.5 s) ended before that first retry.
	var rules: RunnerRingRules = ring.rules
	var per_try: int = ceili(rules.pending_retry_seconds / STEP)
	return WARNING_MARGIN_FRAMES + (rules.max_pending_retries + 1) * per_try


func to_warning(arena: Node, ring: Node, label: String) -> bool:
	if ring.schedule.state == RunnerRingSchedule.State.WAITING:
		ring.schedule.next_roll_at = ring.schedule.clock
	var bound_frames := warning_frame_bound(ring)
	var lapses_before: int = ring.schedule.lapses
	var cancels_before: int = ring.schedule.cancels
	var waited := 0
	for index in range(bound_frames):
		if int(ring.phase) == PHASE_WARNING:
			break
		# A lapsed or cancelled attempt can never become this warning.
		if int(ring.schedule.lapses) != lapses_before or int(ring.schedule.cancels) != cancels_before:
			break
		step(arena, 1)
		waited += 1
	if int(ring.phase) == PHASE_WARNING:
		print("info: %s ring accepted after %d stepped frames (plan failures %d, capacity failures %d)" % [label, waited,
			int(ring.plan_failures), int(ring.capacity_failures)])
		return true
	# Failure diagnostic for the coordinator (only printed on failure).
	print("DIAG %s to_warning frames=%d/%d permission=%s flow=%d spawning=%s snapshot=%s" % [label, waited, bound_frames,
		String(ring.permission_reason()), int(arena.flow_state), str(bool(arena.director.spawning_enabled)),
		str(ring.snapshot())])
	return false


func screen_bounds() -> Rect2:
	# The LOGICAL visible area (see abandoned_caravan_visual.gd).
	return root.get_visible_rect()


func on_screen(arena: Node, point: Vector3) -> bool:
	var camera: Camera3D = arena.camera
	if camera == null or camera.is_position_behind(point):
		return false
	return screen_bounds().has_point(camera.unproject_position(point))


func hud_ok(label: String, hud: Control) -> void:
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


func label_fits(label: Label) -> bool:
	# Visible, every wrapped line shown, inside the HUD.
	if label == null or not label.is_visible_in_tree():
		return false
	return label.get_visible_line_count() >= label.get_line_count()


func no_placeholder(text: String) -> bool:
	return not (text.contains("{") or text.contains("}") or text.contains("[Cross]") or text.contains("[A]")
		or text.contains("[E]"))


func marks_on_screen(arena: Node, ring: Node) -> int:
	var count := 0
	for slot: Dictionary in ring.slots:
		var state := int(slot.state)
		if (state == SLOT_WAITING or state == SLOT_RETELEGRAPH) \
				and on_screen(arena, slot.point):
			count += 1
	return count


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

func _warning_scenes() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var ring := ring_of(arena)
	if not require(await to_warning(arena, ring, "warning"), "warning: the ring is accepted"):
		return
	step(arena, 20)
	if not require(int(ring.phase) == PHASE_WARNING, "warning: still warning after 20 frames"):
		return
	var verify := func(label: String) -> void:
		var marks := marks_on_screen(arena, ring)
		print("info: %s marks on screen %d / %d" % [label, marks, ring.slots.size()])
		check(ring.visible_mark_count() == ring.slots.size() and marks >= int(ceil(ring.slots.size() * 0.5)),
			"%s: the frozen ring of marks is drawn (%d on screen)" % [label, marks])
		var lane := 0
		for dash: MeshInstance3D in ring.get("_lane"):
			if dash.visible and on_screen(arena, dash.global_position):
				lane += 1
		check(ring.visible_lane_count() == LANE_DASHES and lane >= 1,
			"%s: the escape lane through the gap is drawn (%d dashes on screen)" % [label, lane])
		var banner: Label = arena.hud.event_banner
		check(label_fits(banner) and no_placeholder(banner.text) and not banner.text.is_empty(),
			"%s: the warning banner is visible and unclipped (%s)" % [label, banner.text])
		hud_ok(label, arena.hud)
	# The whole sweep runs with the tree paused, so the 1.5 s warning cannot
	# expire between captures (locale changes still re-render the HUD).
	paused = true
	await sweep("warning", verify)
	paused = false
	check(int(ring.phase) == PHASE_WARNING, "warning: the sweep froze the warning")
	done_section("warning")


func _wave_scenes() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var ring := ring_of(arena)
	if not require(await to_warning(arena, ring, "wave"), "wave: the ring is accepted"):
		return
	for index in range(200):
		if int(ring.phase) == PHASE_ACTIVE:
			break
		step(arena, 1)
	if not require(int(ring.phase) == PHASE_ACTIVE and ring.live.size() > 0, "wave: released"):
		return
	# A few real frames of AI so the wave visibly converges.
	await frames(12)
	paused = true
	var verify := func(label: String) -> void:
		var shown := 0
		for enemy: Node3D in ring.live_actors():
			if on_screen(arena, enemy.global_position + Vector3.UP):
				shown += 1
		print("info: %s Runners on screen %d / %d" % [label, shown, ring.live.size()])
		check(shown >= 1 and ring.visible_mark_count() == 0, "%s: Runners on screen, marks gone" % label)
		var line: Label = arena.hud.event_line
		check(label_fits(line) and no_placeholder(line.text), "%s: the short objective line (%s)" % [label, line.text])
		hud_ok(label, arena.hud)
	await sweep("wave", verify)
	paused = false
	done_section("wave")


func _caravan_scenes() -> void:
	var arena: Node = await new_arena()
	if not composed(arena):
		return
	var ring := ring_of(arena)
	var shelter: Node = arena.get_node_or_null("Encounters/ForgottenShelter")
	if not require(shelter != null, "caravan: the caravan is composed"):
		return
	var script := load("res://scripts/challenges/identity_encounter.gd") as GDScript
	shelter.phase = int(script.Phase["DORMANT"])
	shelter.appear_at = arena.elapsed_time
	for attempt in range(12):
		step(arena, 1)
		if int(shelter.phase) == int(script.Phase["REVEALED"]):
			break
	if not require(int(shelter.phase) == int(script.Phase["REVEALED"]), "caravan: revealed"):
		return
	arena.player.global_position = shelter.get_approach_point()
	if not require(await to_warning(arena, ring, "caravan"), "caravan: a ring starts beside the wagon"):
		return
	# The accepted ring is a REAL valid placement beside the wagon: every slot
	# keeps the unchanged player clearance and lies outside the escape gap,
	# and the caravan is still revealed and unaccepted (the ring was allowed).
	var valid_slots := true
	var feet: Vector3 = arena.player.global_position
	var ring_rules: RunnerRingRules = ring.rules
	var ring_layout: RunnerRingLayout = ring.layout
	for slot: Dictionary in ring.slots:
		var point: Vector3 = slot.point
		if Vector2(point.x - feet.x, point.z - feet.z).length() < ring_rules.slot_player_clearance \
				or ring_layout.in_gap(point):
			valid_slots = false
	check(ring_layout.succeeded() and valid_slots and ring.slots.size() == int(ring.planned_count)
		and int(shelter.phase) == int(script.Phase["REVEALED"]),
		"caravan: the ring beside the wagon is a valid accepted placement (%d slots)" % ring.slots.size())
	root.gui_release_focus()
	shelter.try_interaction()
	step(arena, 2)
	var hint: Label3D = shelter.get("_hint_label")
	var verify := func(label: String) -> void:
		# The wagon label re-renders on the caravan's own site update.
		shelter.call("_update_site")
		var reason := LocText.translate("A Runner ring is closing in. Survive it first.")
		check(hint != null and hint.visible and hint.text.contains(reason) and no_placeholder(hint.text),
			"%s: the wagon label names the ring (%s)" % [label, hint.text if hint != null else ""])
		var prompt: Node = shelter.get_prompt()
		check(prompt == null or not prompt.visible, "%s: no actionable glyph while blocked" % label)
		var toast := String(arena.hud.get_toast_text())
		check(no_placeholder(toast), "%s: the refusal toast has no bracketed button (%s)" % [label, toast])
		hud_ok(label, arena.hud)
	paused = true
	await sweep("caravan", verify)
	paused = false
	# The ring ends for real; the caravan's live glyph returns.
	for index in range(200):
		if int(ring.phase) == PHASE_ACTIVE:
			break
		step(arena, 1)
	for enemy: Node3D in ring.live_actors():
		enemy.call("take_hit", float(enemy.get("health")) + 1.0)
	step(arena, 2)
	if require(int(ring.phase) == PHASE_IDLE, "caravan: the ring ended"):
		var families := [["keyboard", "E", ""], ["playstation", "", "cross"]]
		for row: Array in families:
			var family := String(row[0])
			if family == "keyboard":
				gi._on_keyboard_mouse_activity()
			else:
				gi._on_pad_activity(PAD)
				gi.set_prompt_family(StringName(family))
			await frames(3)
			step(arena, 1)
			var prompt: Node = shelter.get_prompt()
			var ok: bool = prompt != null and bool(prompt.get("visible"))
			if ok:
				var bar: Node = prompt.get_node_or_null("PromptViewport/PromptBar")
				var glyphs: Array = bar.get_glyphs() if bar != null else []
				var glyph: PromptGlyph = glyphs[0] if not glyphs.is_empty() else null
				ok = glyph != null and (String(row[1]).is_empty() or glyph.get_label_text() == String(row[1])) \
					and (String(row[2]).is_empty() or glyph.get_symbol() == String(row[2]))
			check(ok, "prompt-%s: the caravan's live glyph is back after the ring" % family)
			check(not String(hint.text).contains("["), "prompt-%s: the label has no textual button" % family)
			await capture("prompt-%s" % family)
		gi.set_prompt_family(&"auto")
		gi._on_keyboard_mouse_activity()
		done_section("prompts")
	done_section("caravan")


func done_section(section: String) -> void:
	completed_sections.append(section)
